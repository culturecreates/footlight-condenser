module Distillator
  class RefreshCycle < ApplicationRecord
    self.table_name = "distillator_refresh_cycles"
    OPEN = %w[building running blocked ready exporting failed].freeze
    belongs_to :website
    has_many :tasks, class_name: "Distillator::RefreshTask", foreign_key: :cycle_id, dependent: :delete_all
    RefreshFailed = Class.new(StandardError)

    def self.schedule!(website:, root_url:)
      cycle = website.with_lock do
        next if where(website: website, status: OPEN).exists?
        value = create!(website: website, root_url: root_url)
        website.update!(last_refresh: Time.current)
        value
      end
      return unless cycle
      cycle.queue_roots!
      cycle
    end

    def queue_roots!
      self.class.with_connection do |connection|
        key = "hashtextextended(#{connection.quote("distillator.refresh_roots:#{id}")}, 0)"
        acquired = connection.select_value("SELECT pg_try_advisory_lock(#{key})")
        raise ArgumentError, "Root scheduling is already running" unless acquired
        begin
          raise ArgumentError, "Root refresh work was already queued" if reload.queue_completed_at
          begin
            Pacing::Context.with_cycle(id) do
              EventLifecycle::ScheduledMaintenance.enqueue!(website)
              BatchJobsController.new.refresh_upcoming_events_jobs(website.seedurl)
              BatchJobsController.new.check_for_new_webpages_jobs(website.seedurl, scheduled: true)
            end
            update!(status: "running", queue_completed_at: Time.current)
            reconcile!
          rescue StandardError => error
            update!(status: "blocked", error_message: "Refresh work could not be fully queued (#{error.class})")
            raise
          end
        ensure
          connection.select_value("SELECT pg_advisory_unlock(#{key})")
        end
      end
    end

    def reconcile!
      publish = with_lock do
        next false if queue_completed_at.nil? || status.in?(%w[building exporting exported failed])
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
        return false unless status == "ready" && queue_completed_at && tasks.where.not(status: "succeeded").none?
        update!(status: "exporting")
        true
      end
    end
  end
end
