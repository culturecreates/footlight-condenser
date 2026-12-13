# Saved-evidence census only. Run under the existing offline network guard.
raise 'Disposable content-review QA database required' unless Rails.env.development? &&
  ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_review_work'
raise 'Offline guard required' unless defined?(BilingualAcceptance::NetworkGuard) && BilingualAcceptance::NetworkGuard.attempts
require 'json'
require 'time'
as_of = Time.iso8601(ENV.fetch('REVIEW_AS_OF', '2026-12-11T15:30:00Z'))
report = { source: ENV.fetch('REVIEW_SOURCE'), as_of: as_of.iso8601, scope: 'Recovered reduced November staging snapshot; not December 11 staging', websites: [] }
ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  ActiveRecord::Base.connection.execute('SET TRANSACTION READ ONLY')
  Website.where(seedurl: %w[dansedanse-ca placedesarts-com amphitheatrecogeco-com]).order(:id).each do |site|
    evidence = Health::Evidence.new(website: site, as_of: as_of)
    counts = evidence.groups.transform_values { |members| members.map(&:language).uniq.sort }
    missing = evidence.current_requirements.select { |_, issues| issues.any? }
    data = { website_id: site.id, seedurl: site.seedurl, default_language: site.default_language,
      pages: evidence.total_pages, inspected: evidence.pages.size, identities: evidence.groups.size,
      current: evidence.current_resolved.size, historical: evidence.historical.size, temporal: evidence.temporal_resolution,
      bilingual_identities: counts.count { |_, langs| langs.include?('fr') && langs.include?('en') },
      current_missing_requirements: missing.transform_values { |issues| issues.map { |item| item[:field] }.uniq },
      selected_sources: site.sources.where(selected: true).joins(:property).order(:id).pluck(:id, 'properties.label', :language), events: [] }
    evidence.groups.each do |identity, pages|
      captures = pages.map do |page|
        doc = Distillator::CachedDocumentResolver.call(website: site, url: page.url, wringer: nil, local_only: true)
        { id: page.id, language: page.language, url: page.url, record_present: doc.present?, available: !!(doc && doc.content.is_a?(String) && doc.content.present? && doc.content.bytesize <= EventReviews::Evidence::MAX_BYTES),
          http_status: doc&.http_response_code, observed_at: doc&.successful_refresh, provider: doc&.provenance&.dig(:provider),
          fingerprint: doc&.fingerprint }
      end
      data[:events] << { identity: identity, current: evidence.current_resolved.key?(identity), captures: captures }
    end
    data[:cache_records] = data[:events].sum { |event| event[:captures].count { |capture| capture[:record_present] } }
    data[:available_captures] = data[:events].sum { |event| event[:captures].count { |capture| capture[:available] } }
    report[:websites] << data
  end
end
raise 'Unexpected network attempt' if BilingualAcceptance::NetworkGuard.attempts.any?
report[:network_attempts] = 0
puts JSON.pretty_generate(report)
