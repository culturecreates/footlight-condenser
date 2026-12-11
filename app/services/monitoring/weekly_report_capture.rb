module Monitoring
  # Successful saved-evidence captures only. No mailbox, network or worker.
  class WeeklyReportCapture
    def self.call
      now = Time.current
      local = now.in_time_zone(MonitoringWeeklyReport::TIME_ZONE)
      scope = Health::PortfolioScope.select(Website.where(monitorable: true).order(:id))
      issues = MonitoringIssue.open_issues.order(last_seen_at: :desc, id: :desc)
      snapshot = { 'schema_version' => 1, 'captured_at' => now.iso8601(6), 'basis' => 'saved_evidence',
        'scope' => { 'monitored_websites' => scope.count, 'issues' => 'all saved open MonitoringIssues' },
        'open_issues' => issues.pluck(:id, :seedurl, :source_id, :kind, :last_seen_at).map { |id, seed, source, kind, seen| { 'id' => id, 'seedurl' => seed, 'source_id' => source, 'kind' => kind, 'last_seen_at' => seen&.iso8601(6) } },
        'operational' => Health::PortfolioOperations.call(websites: scope.to_a, as_of: now),
        'maintenance' => { 'status' => 'not_assessed' } }
      census = begin
        Health::PlaceQuality.call(as_of: now)
      rescue StandardError => error
        { error_class: error.class.name }
      end
      MonitoringWeeklyReport.transaction(requires_new: true) do
        row = MonitoringWeeklyReport.create_or_find_by!(week_on: local.to_date.beginning_of_week(:monday)) do |report|
          report.captured_at = now
        end
        row.with_lock do
          raise 'Capture crossed a reporting-week boundary; retry' unless row.week_on == MonitoringWeeklyReport.current_week
          next if row.captured_at > now
          snapshot['maintenance'] = census[:error_class] ? { status: 'failed', error_class: census[:error_class] } : PlaceMaintenance.capture(census: census, now: now)
          snapshot['maintenance'] = snapshot['maintenance'].deep_stringify_keys
          row.update!(captured_at: now, observations: row.observations.merge(local.to_date.iso8601 => snapshot))
        end
        row
      end
    end
  end
end
