require_relative '../../config/boot'
require_relative '../support/bilingual_acceptance/network_guard'
BilingualAcceptance::NetworkGuard.install!
require_relative '../../config/environment'
raise 'Disposable operations target required' unless ActiveRecord::Base.connection.select_value('SELECT current_database()') == 'footlight_condenser_native_operations_qa'
raise 'Quarantine required' if Website.where.not(schedule_every_days: nil).or(Website.where.not(schedule_time: nil)).or(Website.where(monitorable: true)).exists?
ActiveRecord::Base.logger = Logger.new(File::NULL)
Rails.logger.level = Logger::FATAL
ActiveJob::Base.queue_adapter = :test
site = Website.find(114)
name = 'Mission Independent Synthetic Venue'
created = EntityLinking::PlaceWriter.create(website: site, request_key: '00112233-4455-4677-8899-aabbccddeeff', fields: { 'Name' => name },
  metadata_source: 'https://publisher.example/mission-venue', independent_verified: true, allow_incomplete: true)
venue = site.webpages.find_by!(rdf_uri: created.resource_uri)
page = site.webpages.find_by(url: 'https://publisher.example/mission-native-event')
Statement.transaction(requires_new: true) do
  page ||= site.webpages.create!(url: 'https://publisher.example/mission-native-event', rdf_uri: 'footlight:mission-native-controlled-event',
    rdfs_class: RdfsClass.find_by!(name: 'Event'), language: 'fr')
  raise 'Controlled fixture identity conflict' unless page.rdf_uri == 'footlight:mission-native-controlled-event'
  { 'Title' => 'Synthetic mission Event', 'Dates' => '["2027-12-20T19:00:00-05:00"]', 'Location' => [name, 'Place'].to_json }.each do |label, cache|
    source = site.sources.joins(property: :rdfs_class).where(selected: true, properties: { label: label }, rdfs_classes: { name: 'Event' })
      .where(language: label == 'Title' ? ['fr', ''] : ['']).order(:id).first!
    next if page.statements.joins(source: :property).where(properties: { label: label }).exists?
    row = page.statements.create!(source: source, cache: cache, selected_individual: true, manual: label != 'Location', status: 'ok')
    row.update!(status: label == 'Location' ? 'missing' : 'ok', status_origin: 'Mission fixture setup')
  end
end
row = page.statements.joins(source: :property).find_by!(properties: { label: 'Location' })
puts JSON.generate(website_id: site.id, statement_id: row.id, webpage_id: page.id, place_page_id: venue.id, place_uri: venue.rdf_uri,
  place_name: name, before_location_state: row.attributes.slice(*EntityLinking::LinkEdit::STATE).as_json)
