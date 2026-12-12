# Compare every original row/original column using the existing integrated QA
# algorithm. Only isolated local databases are admitted; both reads are pinned.
require 'pg'
require 'json'
source = PG.connect(host: '127.0.0.1', port: Integer(ENV.fetch('PGPORT', '5548')), user: ENV.fetch('PGUSER', 'agent'), dbname: 'footlight_condenser_review_original', options: '-c default_transaction_read_only=on')
target = PG.connect(host: '127.0.0.1', port: Integer(ENV.fetch('PGPORT', '5548')), user: ENV.fetch('PGUSER', 'agent'), dbname: 'footlight_condenser_review_work', options: '-c default_transaction_read_only=on')
[source, target].each { |connection| connection.exec("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY; SET LOCAL timezone='UTC'") }
result = { source: ENV.fetch('REVIEW_SOURCE'), status: 'PASS', tables: {}, intentional_metadata: 'ar_internal_metadata schema_sha1 reflects the authorized additive migrations; no content exception' }
source.exec("SELECT tablename FROM pg_tables WHERE schemaname='public' ORDER BY tablename").column_values(0).each do |table|
  columns = source.exec_params("SELECT column_name FROM information_schema.columns WHERE table_schema='public' AND table_name=$1 ORDER BY ordinal_position", [table]).column_values(0)
  key = columns.include?('id') ? 'id' : columns.include?('key') ? 'key' : 'version'
  keys = source.exec("SELECT #{source.quote_ident(key)} FROM #{source.quote_ident(table)}").column_values(0)
  keys -= ['schema_sha1'] if table == 'ar_internal_metadata'
  where = keys.empty? ? 'WHERE FALSE' : "WHERE #{source.quote_ident(key)} IN (#{keys.map { |value| source.escape_literal(value) }.join(',')})"
  sql = "SELECT count(*) AS count,md5(COALESCE(string_agg(digest,'' ORDER BY digest),'')) AS fingerprint FROM (SELECT md5(row_to_json(t)::text) AS digest FROM (SELECT #{columns.map { |column| source.quote_ident(column) }.join(',')} FROM #{source.quote_ident(table)} #{where}) t) h"
  before, after = source.exec(sql).first, target.exec(sql).first
  result[:tables][table] = { before: before, after: after, preserved: before == after, extra_rows: target.exec("SELECT count(*) FROM #{target.quote_ident(table)}").getvalue(0, 0).to_i - source.exec("SELECT count(*) FROM #{source.quote_ident(table)}").getvalue(0, 0).to_i }
  result[:status] = 'FAIL' unless before == after
end
result[:invalid_constraints] = target.exec('SELECT count(*) FROM pg_constraint WHERE NOT convalidated').getvalue(0, 0).to_i
result[:scheduled_or_monitorable_sites] = target.exec('SELECT count(*) FROM websites WHERE schedule_every_days IS NOT NULL OR schedule_time IS NOT NULL OR monitorable').getvalue(0, 0).to_i
result[:status] = 'FAIL' unless result[:invalid_constraints].zero? && result[:scheduled_or_monitorable_sites].zero?
[source, target].each { |connection| connection.exec('ROLLBACK'); connection.close }
puts JSON.pretty_generate(result)
exit(result[:status] == 'PASS' ? 0 : 1)
