# Explicit synthetic acceptance fixture, never an operational database.
raise 'Disposable review test database required' unless Rails.env.test? &&
  ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_event_review_ui_test'

site = Website.create!(name: 'PdA-style review — synthetic evidence', seedurl: "review-browser-#{SecureRandom.hex(3)}", default_language: 'fr', city: 'Montréal', province: 'QC')
event = RdfsClass.find_or_create_by!(name: 'Event')
properties = { 'Title' => ['name', 'xsd:string'], 'Dates' => ['startDate', 'xsd:dateTime'],
  'Location' => ['location', 'xsd:anyURI'], 'Price' => ['price', 'xsd:decimal'], 'Description' => ['description', 'xsd:string'] }.to_h do |label, (predicate, datatype)|
  [label, Property.find_or_create_by!(rdfs_class: event, label: label, uri: "http://schema.org/#{predicate}") { |row| row.value_datatype = datatype }]
end
sources = properties.transform_values do |property|
  site.sources.create!(property: property, selected: true, language: property.label == 'Title' ? 'fr' : '', algorithm_value: "xpath=//main//p[@data-field='#{property.label}']")
end
en_title = site.sources.create!(property: properties.fetch('Title'), selected: true, language: 'en', algorithm_value: 'xpath=//h1')
place_class = RdfsClass.find_or_create_by!(name: 'Place')
venue = site.webpages.create!(url: "footlight:#{site.seedurl}_venue", rdf_uri: "footlight:#{site.seedurl}_venue", language: 'fr', rdfs_class: place_class)
{ 'Name' => 'Place des Arts', 'Address Locality' => 'Montréal', 'Address Region' => 'QC' }.each do |label, value|
  prop = Property.find_or_create_by!(rdfs_class: place_class, label: label, uri: "http://schema.org/#{label.delete(' ')}")
  source = site.sources.create!(property: prop, selected: true, language: '', algorithm_value: 'manual=independent fixture')
  venue.statements.create!(source: source, cache: value, manual: true, selected_individual: true, status: 'ok')
end

targets = []
14.times do |index|
  title = ['Concert du solstice', 'La scène autrement', 'Une soirée de découvertes', 'Festival des lumières'][index % 4] + " #{index + 1}"
  dates = Array.new(index == 11 ? 12 : index == 4 ? 0 : index.odd? ? 2 : 1) { |n| "2027-01-#{(n + 10).to_s.rjust(2, '0')}T20:00:00-05:00" }
  %w[fr en].each do |language|
    page = site.webpages.create!(url: "https://publisher.example/#{language}/performance-#{index}", rdf_uri: "footlight:#{site.seedurl}_event-#{index}", rdfs_class: event, language: language)
    values = { 'Title' => language == 'fr' ? title : "Discovery concert #{index + 1}", 'Dates' => dates.to_json,
      'Location' => ['Place des Arts', 'Place', ['Place des Arts · Montréal', venue.rdf_uri]].to_json,
      'Price' => index == 3 ? '35' : '45', 'Description' => 'Une programmation fictive destinée à vérifier les outils de révision.' }
    values.each do |label, value|
      source = label == 'Title' && language == 'en' ? en_title : sources.fetch(label)
      row = page.statements.create!(source: source, cache: value, status: 'ok', selected_individual: true, cache_refreshed: Time.current)
      row.update_columns(status: label == 'Dates' && dates.empty? ? 'missing' : index == 3 && label == 'Price' ? 'updated' : 'ok')
      targets << row.id if language == 'fr' && label == 'Dates'
    end
    json = index == 4 ? '{"startDate":' : { '@type' => 'Event', name: title, startDate: dates.first }.to_json
    html = "<html><body><main><h1>#{ERB::Util.html_escape(title)}</h1><p>Venue: Place des Arts · Montréal, Québec.</p><p>#{dates.empty? ? 'Dates to be announced by the publisher.' : dates.join(' · ')}</p><p>Price: #{values['Price']} CAD</p><script type='application/ld+json'>#{json}</script></main></body></html>"
    key = Distillator::WringerUrlKey.call(page.url)
    Distillator::FetchCache.create!(uri_key: key.uri_key, normalized_url: page.url, body: html, html: html,
      http_response_code: 200, successful_refresh: 2.hours.ago, scrape_date: 2.hours.ago, final_url: page.url)
  end
end
require_relative 'fixture_fingerprints'
puts JSON.generate(website_id: site.id, date_property_id: properties.fetch('Dates').id, targets: targets,
  before: EventReviewFixtureFingerprints.call(site),
  source: `git rev-parse HEAD`.strip, fixture: 'synthetic_bilingual_publisher_evidence')
