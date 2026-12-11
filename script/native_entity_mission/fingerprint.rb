# Read-only fingerprints. Run with the installed Ruby directly, not Rails.
require 'pg'
require 'json'
name = ENV.fetch('MISSION_DATABASE')
raise 'Unapproved mission database' unless %w[footlight_condenser_acceptance_pr31_original footlight_condenser_native_mission_work].include?(name)
c = PG.connect(host: '127.0.0.1', port: 55449, dbname: name, options: '-c default_transaction_read_only=on')
c.exec('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY')
fields = {
 'webpages' => %w[id website_id url rdf_uri language rdfs_class_id archive_date],
 'sources' => %w[id website_id property_id language algorithm_value selected],
 'statements' => %w[id webpage_id source_id cache manual selected_individual status],
 'distillator_fetch_caches' => %w[id uri_key body html http_response_code scrape_date successful_refresh]
}
result = { database: name, schema: c.exec('SELECT MAX(version) FROM schema_migrations').getvalue(0,0), tables: {} }
fields.each do |table, columns|
 expr = columns.map { |column| c.quote_ident(column) }.join(',')
 sql = "SELECT COUNT(*) AS count,md5(COALESCE(string_agg(md5(ROW(#{expr})::text),'' ORDER BY id),'')) AS fingerprint FROM #{c.quote_ident(table)}"
 result[:tables][table] = c.exec(sql).first
end
result[:properties] = c.exec('SELECT COUNT(*) AS count FROM properties').first
result[:quarantine] = c.exec('SELECT COUNT(*) AS websites,COUNT(*) FILTER(WHERE schedule_every_days IS NOT NULL OR schedule_time IS NOT NULL) AS scheduled,COUNT(*) FILTER(WHERE monitorable) AS monitorable FROM websites').first
puts JSON.pretty_generate(result)
c.exec('ROLLBACK')
c.finish
