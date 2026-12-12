# Explicit two/three-page acceptance fixture, isolated from the real snapshot.
raise 'Disposable review UI database required' unless Rails.env.test? && ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_event_review_ui_test'
site = Website.create!(name: 'Multi-document correspondence fixture', seedurl: "review-inputs-#{SecureRandom.hex(4)}", default_language: 'fr')
event = RdfsClass.find_or_create_by!(name: 'Event')
page = site.webpages.create!(rdfs_class: event, language: 'fr', url: "https://publisher.example/#{site.seedurl}/event", rdf_uri: "footlight:#{site.seedurl}_event")
cache_for = ->(url, body) { key = Distillator::WringerUrlKey.call(url); Distillator::FetchCache.create!(uri_key: key.uri_key, normalized_url: url, body: body, html: body, http_response_code: 200, successful_refresh: 1.hour.ago, scrape_date: 1.hour.ago) }
primary = cache_for.call(page.url, '<h1>Concert</h1><a href="https://tickets.example/">Tickets</a><p>32,00 $</p>')
inputs = %w[selection performance].map { |kind| cache_for.call("https://tickets.example/#{site.seedurl}/#{kind}", '<main><h1>Concert tickets</h1><p class="price">32,00 $</p><p class="price">99,00 $</p><script>throw "never execute"</script><a href="https://forbidden.example">inert</a></main>') }
receipt = ->(cache) { { 'identity' => Digest::SHA256.hexdigest(cache.normalized_url), 'fingerprint' => Digest::SHA256.hexdigest(cache.body), 'cache_id' => cache.id, 'http_status' => 200, 'source_fetched_at' => cache.successful_refresh.iso8601(6), 'backend' => 'native' } }
proof = { 'saved' => { 'primary' => receipt.call(primary), 'dependencies' => inputs.map(&receipt) } }
rows = ['Price', 'Event type'].map do |label|
  property = Property.find_or_create_by!(rdfs_class: event, label: label) { |p| p.uri = "http://schema.org/#{label == 'Price' ? 'price' : 'additionalType'}" }
  algorithm = label == 'Price' ? 'xpath=//p;renderjs_url=$array.first;xpath=//a/@href;renderjs_url=$array.first;ruby=raise "never execute";xpath=//p[@class="price"]' : 'ruby=$array << "C3R NoEventTypeFound";renderjs_url=$array.first;xpath=//div[@class="tuxCmsEdit__webEventSelection--category"]/span'
  source = site.sources.create!(property: property, selected: true, language: '', algorithm_value: algorithm)
  page.statements.create!(source: source, selected_individual: true, status: 'updated', cache: label == 'Price' ? '["32.00"]' : '[[]]', fetch_provenance: proof)
end
fingerprints = -> { { statements: page.statements.order(:id).map(&:attributes), webpages: [page.attributes], sources: site.sources.order(:id).map(&:attributes), caches: ([primary] + inputs).map { |c| c.reload.attributes } }.transform_values { |values| Digest::SHA256.hexdigest(JSON.generate(values.as_json)) } }
puts JSON.generate(source: ENV.fetch('REVIEW_SOURCE'), source_tree: ENV.fetch('REVIEW_TREE'), working_tree_clean: true, fixture: 'controlled_recorded_three_document_chain',
  multipage_case: { website_id: site.id, webpage_id: page.id, price_id: rows[0].id, type_id: rows[1].id, cache_ids: ([primary] + inputs).map(&:id), before: fingerprints.call })
