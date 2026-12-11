require 'pg'
require 'json'
# Inspect only this mission's writable disposable clone, through a read-only connection.
c = PG.connect(host: '127.0.0.1', port: 55449, dbname: 'footlight_condenser_native_operations_qa', options: '-c default_transaction_read_only=on')
c.exec('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY')
queries = {
  event_pages: "SELECT w.id,w.rdf_uri,w.url,w.language,w.archive_date,w.resource_list_identity_pending FROM webpages w JOIN rdfs_classes r ON r.id=w.rdfs_class_id WHERE r.name='Event'",
  event_statements: "SELECT s.id,s.source_id,s.webpage_id,s.cache,s.status,s.status_origin,s.manual,s.selected_individual,s.cache_changed,s.cache_refreshed,s.fetch_provenance FROM statements s JOIN webpages w ON w.id=s.webpage_id JOIN rdfs_classes r ON r.id=w.rdfs_class_id WHERE r.name='Event'",
  event_sources: "SELECT s.id,s.website_id,s.property_id,s.language,s.algorithm_value,s.selected FROM sources s JOIN properties p ON p.id=s.property_id JOIN rdfs_classes r ON r.id=p.rdfs_class_id WHERE r.name='Event'"
}
result = { database: 'footlight_condenser_native_operations_qa', protected: {} }
queries.each do |label, sql|
  result[:protected][label] = c.exec("SELECT COUNT(*) AS count,md5(COALESCE(string_agg(md5(row_to_json(t)::text),'' ORDER BY id),'')) AS fingerprint FROM (#{sql}) t").first
end
result[:counts] = %w[webpages statements sources entity_review_operations entity_external_identifiers].to_h do |table|
  [table, c.exec("SELECT COUNT(*) FROM #{table}").getvalue(0,0).to_i]
end
puts JSON.pretty_generate(result)
c.exec('ROLLBACK')
