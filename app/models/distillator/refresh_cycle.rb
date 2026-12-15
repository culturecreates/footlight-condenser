module Distillator
  class RefreshCycle < ApplicationRecord
    self.table_name = "distillator_refresh_cycles"
    OPEN = %w[building running blocked ready exporting failed].freeze
    belongs_to :website
    has_many :tasks, class_name: "Distillator::RefreshTask", foreign_key: :cycle_id, dependent: :delete_all
    RefreshFailed = Class.new(StandardError)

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

    # An explicit active-site publication is an identified, single-use
    # obligation. It must not adopt or release an unrelated incomplete cycle.
    def self.request_publication!(website:, root_url:)
      cycle = website.with_lock do
        PublicationPolicy.authorize!(website)
        if where(website: website, status: OPEN).exists?
          raise PublicationPolicy::Denied.new(:open_cycle, "Inspect the outstanding refresh cycle before requesting publication")
        end
        create!(website: website, root_url: root_url, status: "ready", queue_completed_at: Time.current)
      end
      ExportToArtsdataJob.perform_later(website.seedurl, root_url, cycle.id)
      cycle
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

    def scheduled_work_allowed?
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
              BatchJobsController.new.refresh_upcoming_events_jobs(website.seedurl)
              BatchJobsController.new.check_for_new_webpages_jobs(website.seedurl, scheduled: true)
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
      publish = with_lock do
        next false unless scheduled_work_allowed?
        next false if queue_completed_at.nil? || status.in?(%w[building exporting exported failed cancelled completed_without_publication])
        states = tasks.pluck(:status)
        if states.any? { |state| state.in?(%w[failed suspended]) }
          update!(status: "blocked")
          false
        elsif states.all? { |state| state == "succeeded" }
          update!(status: "ready", error_message: nil)
          true
        else
          update!(status: "running")
          false
        end
      end
      ExportToArtsdataJob.perform_later(website.seedurl, root_url, id) if publish
    end

    def claim_export!
      with_lock do
        return false unless scheduled_work_allowed?
        return false unless status == "ready" && queue_completed_at && tasks.where.not(status: "succeeded").none?
        update!(status: "exporting")
        true
      end
    end

    private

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
          tasks.where.not(status: "succeeded").update_all(status: "cancelled", retry_at: nil, completed_at: now, updated_at: now)
          FetchDeferredJob.where(active_job_id: tasks.select(:active_job_id)).where.not(status: "completed")
            .update_all(status: "cancelled", retry_at: nil, updated_at: now)
        ensure
          held.reverse_each { |key| connection.select_value("SELECT pg_advisory_unlock(#{key})") }
        end
      end
    end
  end
end
