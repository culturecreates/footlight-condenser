require 'pg'
require 'json'
original = PG.connect(host: '127.0.0.1', port: 55449, dbname: 'footlight_condenser_acceptance_pr31_original', options: '-c default_transaction_read_only=on')
working = PG.connect(host: '127.0.0.1', port: 55449, dbname: 'footlight_condenser_native_operations_qa', options: '-c default_transaction_read_only=on')
fields = {
  webpages: %w[id website_id url rdf_uri language rdfs_class_id archive_date],
  sources: %w[id website_id property_id language algorithm_value selected],
  statements: %w[id webpage_id source_id cache manual selected_individual status status_origin cache_changed cache_refreshed],
  distillator_fetch_caches: %w[id uri_key body html http_response_code scrape_date successful_refresh]
}
result = { tables: {}, all_original_records_preserved: true }
fields.each do |table, columns|
  ids = original.exec("SELECT id FROM #{table} ORDER BY id").map { |row| row['id'] }
  sql = "SELECT COUNT(*) AS count,md5(COALESCE(string_agg(md5(ROW(#{columns.join(',')})::text),'' ORDER BY id),'')) AS fingerprint FROM #{table} WHERE id=ANY($1::bigint[])"
  baseline = original.exec_params(sql, ["{#{ids.join(',')}}"]).first
  actual = working.exec_params(sql, ["{#{ids.join(',')}}"]).first
  result[:tables][table] = { before: baseline, after: actual, preserved: baseline == actual,
    new_rows: working.exec("SELECT COUNT(*) FROM #{table}").getvalue(0,0).to_i - ids.size }
  result[:all_original_records_preserved] &&= baseline == actual
end
info = JSON.parse(File.read(ENV.fetch('MISSION_FIXTURE_INFO')))
statement_id = Integer(info.fetch('statement_id'))
# Exact operation state includes six-digit timestamps; compare through SQL JSON
# plus Rails in the companion runtime inspection rather than rounding times here.
result[:operations] = working.exec("SELECT kind,COUNT(*) FROM entity_review_operations GROUP BY kind ORDER BY kind").to_a
result[:fixture_location_cache] = working.exec_params('SELECT cache,manual,status FROM statements WHERE id=$1', [statement_id]).first
puts JSON.pretty_generate(result)
