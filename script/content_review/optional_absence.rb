# Verify two real saved-input failure mechanisms on existing QA-only copies.
raise 'Disposable review work database required' unless Rails.env.development? && ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_review_work'
raise 'Offline guard required' unless defined?(BilingualAcceptance::NetworkGuard) && BilingualAcceptance::NetworkGuard.attempts
require 'json'
input = File.read(ENV.fetch('REVIEW_OPTIONAL_BEFORE'))
before = JSON.parse(input[input.index('{')..])
site = Website.find(before.fetch('website'))
raise 'Danse QA copy required' unless site.test_copy_of_website&.seedurl == 'dansedanse-ca'
page = site.webpages.find(before.fetch('webpage'))
report = { source: ENV.fetch('REVIEW_SOURCE'), baseline_source: before.fetch('source'), website: site.id, cases: [] }
old_virtual = nil
before.fetch('cases').each do |item|
  source = site.sources.find(item.fetch('qa_source'))
  statement = page.statements.find(item.fetch('qa_statement'))
  raise 'Source changed since diagnosis' unless source.algorithm_value == item.fetch('algorithm')
  if item.fetch('original_source') == 1133
    old_virtual = source.algorithm_value
    source.update!(algorithm_value: old_virtual + ';ruby=$array == "" ? [] : $array')
  end
  statement.reload
  attributes = statement.attributes.slice('cache', 'cache_changed', 'status', 'status_origin', 'manual', 'selected_individual', 'webpage_id', 'source_id')
  doc = Distillator::CachedDocumentResolver.call(website: site, url: page.url, wringer: nil, local_only: true)
  raise 'Pinned capture changed' unless doc.fingerprint == item.fetch('fingerprint')
  fetch = { status: :ok, body: doc.content, http_code: doc.http_response_code, headers: {},
    wringer: { cache_hit: true, backend: 'qa_saved_capture_replay', source_fetched_at: doc.successful_refresh.iso8601(6), source_timestamp_basis: 'retained_capture' } }
  fetch[:fetch_provenance] = Statements::FetchProvenance.document(page.url, fetch)
  pinned = Statements::PageFetch.new(render_js: false, scrape_options: {}); pinned.call { fetch }
  result = ApplicationController.helpers.refresh_statement_helper(statement, page_fetch: pinned)
  raise 'Expected empty check did not recover' unless result[:saved] && result[:errors].empty?
  raise 'Review state or value changed' unless attributes == statement.reload.attributes.slice(*attributes.keys)
  raise 'Empty check was not recorded truthfully' unless statement.fetch_provenance.dig('attempt', 'result') == 'empty'
  report[:cases] << { original_source: item.fetch('original_source'), qa_source: source.id, statement: statement.id, fingerprint: doc.fingerprint,
    raw: result[:data], saved: result[:saved], status_preserved: statement.status, review_value_ownership_preserved: true,
    empty_observation_recorded: true, patch: item.fetch('original_source') == 1133 ? 'Explicit QA Source normalization of empty string to empty array; no generic blank-string admission' : 'Case-insensitive comparison of existing optional Property labels',
    original_algorithm_digest: Digest::SHA256.hexdigest(item.fetch('algorithm')), current_algorithm_digest: Digest::SHA256.hexdigest(source.algorithm_value) }
end
raise 'Virtual Source not found' unless old_virtual
runner = Dsl::Core::AlgorithmRunner
normalized = old_virtual + ';ruby=$array == "" ? [] : $array'
report[:controlled_virtual_examples] = [
  ['physical', '<span itemprop="name address">Théâtre Maisonneuve</span>', []],
  ['virtual', '<span itemprop="name address">En ligne</span>', page.url],
  ['hybrid', '<span itemprop="name address">Théâtre Maisonneuve</span><span itemprop="name address">En ligne</span>', page.url]
].map do |kind, html, expected|
  values = [old_virtual, normalized].map do |algorithm|
    expansion = Dsl::LibraryExpander.call(algorithm)
    receipt = EventLifecycle::NoFetchSandbox.call do
      _, result = SourceTests::CachedRun.execute_snapshot(runner_class: runner, expansion: expansion, html: html, url: page.url, render_js: false, options: { seedurl: site.seedurl })
      result
    end
    receipt.fetch('result').fetch('value')
  end
  raise 'Normalization changed a supported positive result' unless values.last == expected && (kind == 'physical' || values.first == values.last)
  { kind: kind, input: 'Controlled fragment, not a real publisher document', before: values.first, after: values.last, fingerprint: Digest::SHA256.hexdigest(html) }
end
raise 'Network attempted' if BilingualAcceptance::NetworkGuard.attempts.any?
report[:status] = 'PASS_QA_OPTIONAL_RECOVERY'
report[:qualification] = 'Physical saved capture on QA copy plus declared synthetic positive/hybrid examples; original Sources and Statements untouched. No assertion that every staging failure had these causes.'
puts JSON.pretty_generate(report)
