# Explicit synthetic acceptance fixture, never an operational database.
raise 'Disposable review test database required' unless Rails.env.test? &&
  ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_event_review_ui_test'

site = Website.create!(name: 'PdA-style review — synthetic evidence', seedurl: "review-browser-#{SecureRandom.hex(3)}", default_language: 'fr', city: 'Montréal', province: 'QC')
event = RdfsClass.find_or_create_by!(name: 'Event')
properties = { 'Title' => ['name', 'xsd:string'], 'Dates' => ['startDate', 'xsd:dateTime'],
  'Location' => ['location', 'xsd:anyURI'], 'Price' => ['price', 'xsd:decimal'], 'Description' => ['description', 'xsd:string'], 'Photo' => ['image', 'xsd:anyURI'] }.to_h do |label, (predicate, datatype)|
  [label, Property.find_or_create_by!(rdfs_class: event, label: label, uri: "http://schema.org/#{predicate}") { |row| row.value_datatype = datatype }]
end
sources = properties.transform_values do |property|
  algorithm = property.label == 'Title' ? 'xpath=//h1' : property.label == 'Photo' ? 'xpath=//meta[@property="og:image"]/@content' : "xpath=//main//p[@data-field='#{property.label}']"
  site.sources.create!(property: property, selected: true, language: property.label.in?(%w[Title Description]) ? 'fr' : '', algorithm_value: algorithm)
end
en_title = site.sources.create!(property: properties.fetch('Title'), selected: true, language: 'en', algorithm_value: 'xpath=//h1')
en_description = site.sources.create!(property: properties.fetch('Description'), selected: true, language: 'en', algorithm_value: 'xpath=//p[@data-field="Description"]')
place_class = RdfsClass.find_or_create_by!(name: 'Place')
venue = site.webpages.create!(url: "footlight:#{site.seedurl}_venue", rdf_uri: "footlight:#{site.seedurl}_venue", language: 'fr', rdfs_class: place_class)
{ 'Name' => 'Place des Arts', 'Address Locality' => 'Montréal', 'Address Region' => 'QC' }.each do |label, value|
  prop = Property.find_or_create_by!(rdfs_class: place_class, label: label, uri: "http://schema.org/#{label.delete(' ')}")
  source = site.sources.create!(property: prop, selected: true, language: '', algorithm_value: 'manual=independent fixture')
  venue.statements.create!(source: source, cache: value, manual: true, selected_individual: true, status: 'ok')
end

targets = []
language_pages = {}
14.times do |index|
  title = ['Concert du solstice', 'La scène autrement', 'Une soirée de découvertes', 'Festival des lumières'][index % 4] + " #{index + 1}"
  dates = Array.new(index == 11 ? 12 : index == 4 ? 0 : index.odd? ? 2 : 1) { |n| "2027-01-#{(n + 10).to_s.rjust(2, '0')}T20:00:00-05:00" }
  %w[fr en].each do |language|
    page = site.webpages.create!(url: "https://publisher.example/#{site.seedurl}/#{language}/performance-#{index}", rdf_uri: "footlight:#{site.seedurl}_event-#{index}", rdfs_class: event, language: language)
    language_pages[language] = page.id if index.zero?
    values = { 'Title' => language == 'fr' ? title : "Discovery concert #{index + 1}", 'Dates' => dates.to_json,
      'Location' => ['Place des Arts', 'Place', ['Place des Arts · Montréal', venue.rdf_uri]].to_json,
      'Price' => index == 3 ? '35' : '45', 'Description' => language == 'fr' ? 'Une programmation fictive destinée à vérifier les outils de révision.' : 'A fictional program for checking review tools.', 'Photo' => 'https://publisher.example/photo.jpg' }
    values.each do |label, value|
      source = language == 'en' && label == 'Title' ? en_title : language == 'en' && label == 'Description' ? en_description : sources.fetch(label)
      row = page.statements.create!(source: source, cache: value, status: 'ok', selected_individual: true, cache_refreshed: Time.current)
      row.update_columns(status: label == 'Dates' && dates.empty? ? 'missing' : index == 3 && label == 'Price' ? 'updated' : 'ok')
      targets << row.id if language == 'fr' && label == 'Dates'
    end
    json = index == 4 ? '{"startDate":' : { '@type' => 'Event', name: title, startDate: dates.first }.to_json
    html = "<html><head><meta property='og:image' content='https://publisher.example/photo.jpg'><style>body{font-family:system-ui;padding:24px;line-height:1.6}p{padding:12px;margin:20px 0}h1{font-size:28px}</style></head><body><main><h1>#{ERB::Util.html_escape(values['Title'])}</h1><p data-field='Location'>Place des Arts</p><address>Montréal, Québec.</address><p data-field='Dates'>#{dates.empty? ? 'Dates to be announced by the publisher.' : dates.join(' · ')}</p><p data-field='Price'>Price: #{values['Price']} CAD</p><p data-field='Description'>#{values['Description']}</p><script type='application/ld+json'>#{json}</script></main></body></html>"
    key = Distillator::WringerUrlKey.call(page.url)
    Distillator::FetchCache.create!(uri_key: key.uri_key, normalized_url: page.url, body: html, html: html,
      http_response_code: 200, successful_refresh: 2.hours.ago, scrape_date: 2.hours.ago, final_url: page.url)
  end
end
require_relative 'fixture_fingerprints'
puts JSON.generate(website_id: site.id, date_property_id: properties.fetch('Dates').id, targets: targets,
  before: EventReviewFixtureFingerprints.call(site),
  default_page_id: language_pages.fetch('fr'), english_page_id: language_pages.fetch('en'),
  source: ENV.fetch('REVIEW_SOURCE') { `git rev-parse HEAD`.strip },
  source_tree: ENV.fetch('REVIEW_TREE') { `git rev-parse HEAD^{tree}`.strip },
  working_tree_clean: ENV.fetch('REVIEW_WORKING_TREE_CLEAN') { `git status --porcelain`.strip.empty?.to_s } == 'true',
  fixture: 'synthetic_bilingual_publisher_evidence')
