# Read-only ergonomics census. No fetch, extraction, assessment or repair.
raise 'Disposable review database required' unless Rails.env.development? && ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_review_work'
raise 'Offline guard required' unless defined?(BilingualAcceptance::NetworkGuard)
site = Website.find_by!(seedurl: ENV.fetch('REVIEW_SITE', 'dansedanse-ca'))
report = { source: ENV.fetch('REVIEW_SOURCE'), tree: ENV.fetch('REVIEW_TREE'), seedurl: site.seedurl, as_of: '2026-12-11T15:30:00Z' }
ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  ActiveRecord::Base.connection.execute('SET TRANSACTION READ ONLY')
  q = EventReviews::IndexQuery.new(website: site, cohort: 'all', per_page: 50, as_of: Time.iso8601(report[:as_of])).call
  report.merge!(identities: q.total_events, displayed: q.rows.size, selected_values: q.rows.sum { |r| r[:targets].size },
    old_combined_attention: q.rows.first&.key?(:attention) ? q.rows.sum { |r| r[:attention] } : nil,
    operational: q.rows.sum { |r| Array(r[:operational]).size }, changed_content: q.rows.sum { |r| Array(r[:changes]).size },
    anomalies: q.rows.sum { |r| r[:oddities].size }, human_findings: q.rows.sum { |r| r[:human_findings].size },
    cohorts: q.patterns[:cohorts], observations: q.patterns[:observations],
    event_counts: q.respond_to?(:signal_totals) ? q.signal_totals : nil,
    rows: q.rows.map { |r| { identity: r[:identity], target_ids: r[:targets].map(&:id), operational: r[:operational], changes: Array(r[:changes]).map(&:id),
      anomalies: r[:oddities].map { |row, reason| { statement_id: row.id, property: row.source.property.label, reason: reason } } } })
end
raise 'Unexpected network attempt' if BilingualAcceptance::NetworkGuard.attempts.any?
report[:network_attempts] = 0
puts JSON.pretty_generate(report)
