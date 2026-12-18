module Distillator
  class RefreshCycle < ApplicationRecord
    self.table_name = "distillator_refresh_cycles"
    OPEN = %w[building running blocked ready exporting failed].freeze
    belongs_to :website
    has_many :tasks, class_name: "Distillator::RefreshTask", foreign_key: :cycle_id, dependent: :delete_all
    has_many :acquisition_receipts, class_name: "Distillator::AcquisitionReceipt", foreign_key: :refresh_cycle_id
    has_one :acquisition_execution, class_name: "Distillator::AcquisitionExecution", foreign_key: :refresh_cycle_id
    RefreshFailed = Class.new(StandardError)
    validates :operation_kind, inclusion: { in: %w[publish refresh_only] }
    attr_readonly :operation_kind

    def self.schedule!(website:, root_url:)
      cycle = website.with_lock do
        next unless OperationalActivity.scheduled_allowed?(website)
        next if where(website: website, status: OPEN).exists?
        value = create!(website: website, root_url: root_url)
        website.update!(last_refresh: Time.current)
        value
      end
      return unless cycle
      cycle.queue_roots!
      cycle
    end

    # Manual internal refresh has its own durable identity and never adopts an
    # existing publication obligation. Retire obsolete work explicitly first.
    def self.request_refresh_only!(website:, root_url:, population: false)
      cycle = website.with_lock do
        if population && !Health::PortfolioScope.eligible?(website)
          raise ArgumentError, "Website no longer belongs to the operational population"
        end
        if where(website: website, status: OPEN).exists?
          raise ArgumentError, "Inspect and resolve the outstanding refresh cycle before refreshing"
        end
        create!(website: website, root_url: root_url, operation_kind: "refresh_only", refresh_stage: "discovery")
      end
      yield cycle if block_given?
      cycle.queue_roots!
      cycle
    end

    def refresh_only?
      operation_kind == "refresh_only"
    end

    # An explicit manual publication is an identified, single-use
    # obligation. It must not adopt or release an unrelated incomplete cycle.
    def self.request_publication!(website:, root_url:, override_inactive: false, actor: nil, reason: nil)
      job = nil
      cycle = website.with_lock do
        receipt = {}
        if override_inactive == true
          PublicationPolicy.authorize_environment_and_site!(website)
          unless website.operational_status == "inactive" && actor.to_s.strip.present? && reason.to_s.strip.present? &&
              actor.to_s.length <= 200 && reason.to_s.length <= 1000
            raise PublicationPolicy::Denied.new(:override, "Inactive override requires an inactive Website, authenticated actor and reason")
          end
          now = Time.current
          receipt = { "kind" => "inactive_override", "actor" => actor.to_s.strip, "reason" => reason.to_s.strip,
            "seedurl" => website.seedurl, "requested_at" => now.iso8601(6), "expires_at" => (now + 24.hours).iso8601(6) }
        else
          PublicationPolicy.authorize!(website)
        end
        if where(website: website, status: OPEN).exists?
          raise PublicationPolicy::Denied.new(:open_cycle, "Inspect the outstanding refresh cycle before requesting publication")
        end
        operation = create!(website: website, root_url: root_url, status: "ready", queue_completed_at: Time.current,
          publication_authorization: receipt)
        job = ExportToArtsdataJob.new(website.seedurl, root_url, operation.id)
        if operation.inactive_override?
          operation.update!(publication_authorization: receipt.merge("authorized_job_id" => job.job_id))
        end
        operation
      end
      begin
        raise RefreshFailed, "Queue did not accept publication" unless job.enqueue
      rescue StandardError
        cycle.with_lock do
          cycle.update!(status: "failed", error_message: "Publication could not be queued; review required") if cycle.status == "ready"
        end
        raise
      end
      cycle
    end

    def inactive_override?
      !refresh_only? && publication_authorization["kind"] == "inactive_override"
    end

    # Explicitly retire an obsolete publication obligation. This is never a
    # successful refresh and never retries tasks or queues external delivery.
    # A caller must first inspect a snapshot, then supply that exact timestamp.
    def retire_without_publication!(actor:, reason:, expected_updated_at:)
      raise ArgumentError, "Actor and reason are required" if actor.to_s.strip.empty? || reason.to_s.strip.empty?
      expected = expected_updated_at.respond_to?(:iso8601) ? expected_updated_at : Time.iso8601(expected_updated_at.to_s)
      with_lock do
        raise ArgumentError, "Cycle changed since inspection" unless updated_at.iso8601(6) == expected.iso8601(6)
        raise ArgumentError, "Only blocked or failed cycles can be retired" unless status.in?(%w[blocked failed])
        cancel_with_execution_leases!(receipt: {
          action: "retired_without_publication", actor: actor.to_s.strip, reason: reason.to_s.strip
        })
      end
      self
    end

    # The Website transition owns the outer transaction and locks the Website
    # before cycles. Existing work cannot be silently stopped mid-execution.
    def retire_for_activity_change!(from:, to:)
      with_lock do
        return unless status.in?(OPEN)
        raise OperationalActivity::TransitionBusy, "Publication is in progress; inspect its outcome before changing activity" if status == "exporting"
        cancel_with_execution_leases!(receipt: {
          action: "retired_for_activity_change", from: from, to: to
        }, busy_error: OperationalActivity::TransitionBusy)
      end
    end

    # Existing task/deferred-job consumers use this admission method. Explicit
    # internal refresh is allowed for inactive and QA Websites, but only while
    # its own cycle is open for work; activity transitions still retire it.
    def scheduled_work_allowed?
      return status.in?(%w[building running blocked]) if refresh_only?
      status != "cancelled" && OperationalActivity.scheduled_allowed?(website.reload)
    end


    def queue_roots!
      self.class.with_connection do |connection|
        key = "hashtextextended(#{connection.quote("distillator.refresh_roots:#{id}")}, 0)"
        acquired = connection.select_value("SELECT pg_try_advisory_lock(#{key})")
        raise ArgumentError, "Root scheduling is already running" unless acquired
        begin
          with_lock do
            raise ArgumentError, "Scheduled refresh is no longer authorized" unless scheduled_work_allowed?
            raise ArgumentError, "Root refresh work was already queued" if queue_completed_at
          end
          begin
            Pacing::Context.with_cycle(id) do
              EventLifecycle::ScheduledMaintenance.enqueue!(website)
              batch = BatchJobsController.new
              if refresh_only?
                # Discovery, historical maintenance and every tracked descendant
                # finish before the remaining operational webpages are queued.
                batch.check_for_new_webpages_jobs(website.seedurl, scheduled: false)
              else
                batch.refresh_upcoming_events_jobs(website.seedurl)
                batch.check_for_new_webpages_jobs(website.seedurl, scheduled: true)
              end
            end
            update!(status: "running", queue_completed_at: Time.current)
            reconcile!
          rescue StandardError => error
            update!(status: "blocked", error_message: "Refresh work could not be fully queued (#{error.class})") unless reload.status == "cancelled"
            raise
          end
        ensure
          connection.select_value("SELECT pg_advisory_unlock(#{key})")
        end
      end
    end

    def reconcile!
      action = with_lock do
        # Override publication is explicitly queued once, not adopted by the
        # scheduler. Reconciliation must not clear its authorization receipt.
        if inactive_override?
          expire_inactive_override! if status == "ready"
          next false
        end
        next false unless scheduled_work_allowed?
        next false if queue_completed_at.nil? || status.in?(%w[building exporting exported failed cancelled completed_without_publication])
        states = tasks.pluck(:status)
        if states.any? { |state| state.in?(%w[failed suspended]) }
          update!(status: "blocked")
          false
        elsif states.all? { |state| RefreshTask::COMPLETED.include?(state) }
          if refresh_only?
            if refresh_stage == "discovery"
              # Reserve a tracked continuation atomically with the stage change.
              # An interrupted or rejected enqueue cannot look like completion.
              job = RefreshOnlyWebpagesJob.new(id)
              job.refresh_cycle_id = id
              update!(status: "running", refresh_stage: "webpages", error_message: nil)
              RefreshTask.register!(job)
              job
            elsif refresh_stage == "webpages"
              update!(status: "completed_without_publication", completed_at: Time.current, error_message: nil)
              false
            else
              update!(status: "blocked", error_message: "Unknown refresh-only stage; review required")
              false
            end
          else
            update!(status: "ready", error_message: nil)
            true
          end
        else
          update!(status: "running")
          false
        end
      end
      if action == true
        ExportToArtsdataJob.perform_later(website.seedurl, root_url, id)
      elsif action.is_a?(RefreshOnlyWebpagesJob)
        # Reconcile may be called inside the finishing task's transaction.
        # Do not hand the reserved continuation to a worker before it commits.
        ActiveRecord.after_all_transactions_commit do
          begin
            raise RefreshFailed, "Queue did not accept webpage-stage work" unless action.enqueue
          rescue StandardError => error
            tasks.find_by!(active_job_id: action.job_id).finish!("failed", error: error)
          end
        end
      end
    end

    def claim_export!(job_id: nil)
      with_lock do
        return false if refresh_only?
        return false unless status == "ready" && queue_completed_at && tasks.where.not(status: RefreshTask::COMPLETED).none?
        if inactive_override?
          return false if expire_inactive_override!
          return false unless job_id.present? && publication_authorization["authorized_job_id"] == job_id &&
            tasks.none? && website.reload.operational_status == "inactive" &&
            publication_authorization["claimed_at"].blank? && publication_authorization["seedurl"] == website.seedurl
          begin
            PublicationPolicy.authorize_environment_and_site!(website)
          rescue PublicationPolicy::Denied => error
            update!(status: "cancelled", completed_at: Time.current, error_message: error.message)
            return false
          end
          update!(status: "exporting", publication_authorization: publication_authorization.merge(
            "claimed_job_id" => job_id, "claimed_at" => Time.current.iso8601(6)))
        else
          return false unless scheduled_work_allowed?
          update!(status: "exporting")
        end
        true
      end
    end

    private

    def expire_inactive_override!
      expires_at = Time.iso8601(publication_authorization.fetch("expires_at"))
      return false if expires_at > Time.current

      update!(status: "cancelled", completed_at: Time.current, error_message: "Inactive publication authorization expired")
      true
    end

    def cancel_with_execution_leases!(receipt:, busy_error: ArgumentError)
      self.class.with_connection do |connection|
        held = []
        keys = ["distillator.refresh_roots:#{id}"] + tasks.order(:id).pluck(:id).map { |task_id| "distillator.refresh_task:#{task_id}" }
        begin
          keys.each do |name|
            key = "hashtextextended(#{connection.quote(name)}, 0)"
            raise busy_error, "Refresh work is still running; no activity change was made" unless connection.select_value("SELECT pg_try_advisory_lock(#{key})")
            held << key
          end
          now = Time.current
          receipt = receipt.merge(retired_at: now.iso8601(6), previous_status: status, previous_error_message: error_message)
          update!(status: "cancelled", error_message: JSON.generate(receipt), completed_at: now)
          tasks.where.not(status: RefreshTask::COMPLETED).update_all(status: "cancelled", retry_at: nil, completed_at: now, updated_at: now)
          FetchDeferredJob.where(active_job_id: tasks.select(:active_job_id)).where.not(status: "completed")
            .update_all(status: "cancelled", retry_at: nil, updated_at: now)
        ensure
          held.reverse_each { |key| connection.select_value("SELECT pg_advisory_unlock(#{key})") }
        end
      end
    end
  end
end
