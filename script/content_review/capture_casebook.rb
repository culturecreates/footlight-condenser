# Explicit offline diagnostics through the existing bounded snapshot executor.
raise 'Disposable review work database required' unless Rails.env.development? && ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_review_work'
raise 'Offline guard required' unless defined?(BilingualAcceptance::NetworkGuard) && BilingualAcceptance::NetworkGuard.attempts
require 'json'
ActiveRecord::Base.logger = Logger.new(File::NULL)
report = { source: ENV.fetch('REVIEW_SOURCE'), scope: 'Real retained Danse Danse captures; current retained inputs, not invented historical execution', events: [] }
site = Website.find_by!(seedurl: 'dansedanse-ca')
evidence = Health::Evidence.new(website: site, as_of: Time.iso8601('2026-12-11T15:30:00Z'))
sources = site.sources.where(selected: true).joins(:property).where(properties: { label: ['Dates', 'Location', 'VirtualLocation', 'Event status'] }).includes(:property).order(:id).to_a
excluded = sources.reject { |source| SourceTests::CachedRun.sample_scope(source).where(id: evidence.pages.map(&:id)).exists? }
report[:not_applicable_sources] = excluded.map { |source| { id: source.id, resource_class: source.property.rdfs_class.name, reason: 'No compatible Event webpage; not an extraction failure' } }
sources -= excluded
report[:sources] = sources.map { |source| { id: source.id, property: source.property.label, language: source.language, algorithm_sha256: Digest::SHA256.hexdigest(source.algorithm_value) } }
ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  ActiveRecord::Base.connection.execute('SET TRANSACTION READ ONLY')
  evidence.groups.each do |identity, pages|
    event = { identity: identity, current: evidence.current_resolved.key?(identity), representations: [] }
    pages.each do |page|
      document = Distillator::CachedDocumentResolver.call(website: site, url: page.url, wringer: nil, local_only: true)
      selected = page.statements.where(source_id: sources.map(&:id)).index_by(&:source_id)
      parsed = document && Nokogiri::HTML.parse(document.content, nil, nil, Nokogiri::XML::ParseOptions::NONET | Nokogiri::XML::ParseOptions::RECOVER)
      fact = { webpage_id: page.id, language: page.language, url: page.url, document_fingerprint: document&.fingerprint,
        observed_at: document&.successful_refresh, status: document&.http_response_code,
        html_parser_messages: parsed&.errors&.size, heading: parsed&.css('h1')&.map { |node| node.text.squish.truncate(300) },
        venue_sections: parsed&.css('[class*="location"], [class*="venue"], address')&.first(8)&.map { |node| node.text.squish.truncate(700) },
        jsonld: parsed&.css('script[type="application/ld+json"]')&.first(3)&.map { |node| node.text.truncate(4000) }, sources: [] }
      sources.each do |source|
        row = selected[source.id]
        result = { id: source.id, statement_id: row&.id, selected: row&.selected_individual?, property: source.property.label, saved: row&.cache, saved_status: row&.status, manual: row&.manual, extraction_at: row&.cache_refreshed,
          recorded_attempt: row&.fetch_provenance&.dig('attempt')&.slice('result', 'recorded_at') }
        begin
          receipt = SourceTests::CachedRun.call(source: source, webpage: page, expected_fingerprint: document&.fingerprint)
          result[:diagnostic] = receipt.slice('outcome', 'result', 'document_fingerprint', 'planned_steps', 'document_mode', 'recorded_at')
        rescue SourceTests::CachedRun::Unavailable => error
          result[:diagnostic] = { outcome: 'INCONCLUSIVE', reason: error.message }
        end
        fact[:sources] << result
      end
      event[:representations] << fact
    end
    report[:events] << event
  end
end
raise 'Network was attempted' if BilingualAcceptance::NetworkGuard.attempts.any?
report[:network_attempts] = 0
puts JSON.pretty_generate(report)
