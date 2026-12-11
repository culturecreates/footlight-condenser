# Offline, explicit QA fixture reduction; never a production historical classifier.
require 'pg'
require 'json'
require 'digest'
require 'time'

mode, path = ARGV
abort 'Usage: reduce_pda_qa.rb plan|apply|verify|preserve PRIVATE_MANIFEST.json' unless %w[plan apply verify preserve].include?(mode) && path
database = ENV.fetch('MISSION_DATABASE')
allowed = %w[verify preserve].include?(mode) ? %w[footlight_condenser_native_reduced_qa] : %w[footlight_condenser_native_reduction_stage_qa]
abort 'Disposable target database required' unless allowed.include?(database)
port = Integer(ENV.fetch('PGPORT'))
abort 'Only the isolated reduction ports are allowed' unless [55449, 55450].include?(port)
abort 'Refusing to replace an evidence file' if %w[plan apply].include?(mode) && File.exist?(path)
c = PG.connect(host: '127.0.0.1', port: port, dbname: database, user: ENV.fetch('PGUSER', 'agent'),
  options: "-c default_transaction_read_only=#{mode == 'apply' ? 'off' : 'on'}")
q = ->(name) { c.quote_ident(name) }
ids_sql = ->(ids) { ids.empty? ? 'NULL' : ids.map { |id| Integer(id) }.join(',') }
tables = c.exec("SELECT tablename FROM pg_tables WHERE schemaname='public' ORDER BY tablename").column_values(0)
columns = tables.to_h { |t| [t, c.exec_params("SELECT column_name FROM information_schema.columns WHERE table_schema='public' AND table_name=$1 ORDER BY ordinal_position", [t]).column_values(0)] }
snapshot = lambda do |deleted = {}, nullified = {}, retained_ids = {}|
  tables.to_h do |t|
    fields = columns[t].map do |col|
      affected = nullified.fetch(t, {}).fetch(col, [])
      affected.empty? ? q.call(col) : "CASE WHEN id IN (#{ids_sql.call(affected)}) THEN NULL ELSE #{q.call(col)} END AS #{q.call(col)}"
    end.join(',')
    where = if retained_ids.key?(t)
      "WHERE id IN (#{ids_sql.call(retained_ids[t])})"
    else
      deleted.fetch(t, []).empty? ? '' : "WHERE id NOT IN (#{ids_sql.call(deleted[t])})"
    end
    row = c.exec("SELECT count(*)::bigint AS count,md5(COALESCE(string_agg(digest,'' ORDER BY digest),'')) AS rows_md5 FROM (SELECT md5(row_to_json(t)::text) AS digest FROM (SELECT #{fields} FROM #{q.call(t)} #{where}) t) hashes").first
    [t, { 'count' => row['count'].to_i, 'rows_md5' => row['rows_md5'] }]
  end
end
integrity = lambda do
  parents = { 'webpage_id' => 'webpages', 'statement_id' => 'statements', 'source_id' => 'sources',
    'website_id' => 'websites', 'rdfs_class_id' => 'rdfs_classes', 'jsonld_output_id' => 'jsonld_outputs',
    'preprocessing_policy_id' => 'preprocessing_policies' }
  checks = {}
  columns.each do |t, cols|
    cols.each do |col|
      parent = parents[col]
      next unless parent
      checks["#{t}.#{col}"] = c.exec("SELECT count(*) FROM #{q.call(t)} child WHERE #{q.call(col)} IS NOT NULL AND NOT EXISTS (SELECT 1 FROM #{q.call(parent)} parent WHERE parent.id=child.#{q.call(col)})").getvalue(0, 0).to_i
    end
  end
  c.exec("SELECT con.oid,con.conrelid::regclass::text AS child,con.confrelid::regclass::text AS parent,con.conkey::text,con.confkey::text FROM pg_constraint con JOIN pg_namespace n ON n.oid=con.connamespace WHERE con.contype='f' AND n.nspname='public'").each do |fk|
    names = lambda do |table, nums|
      nums.delete('{}').split(',').map { |num| c.exec_params('SELECT attname FROM pg_attribute WHERE attrelid=$1::regclass AND attnum=$2', [table, num]).getvalue(0, 0) }
    end
    child_cols, parent_cols = names.call(fk['child'], fk['conkey']), names.call(fk['parent'], fk['confkey'])
    present = child_cols.map { |col| "child.#{q.call(col)} IS NOT NULL" }.join(' AND ')
    joins = child_cols.zip(parent_cols).map { |a, b| "child.#{q.call(a)}=parent.#{q.call(b)}" }.join(' AND ')
    checks["fk:#{fk['child']}:#{child_cols.join(',')}"] = c.exec("SELECT count(*) FROM #{q.call(fk['child'])} child WHERE #{present} AND NOT EXISTS (SELECT 1 FROM #{q.call(fk['parent'])} parent WHERE #{joins})").getvalue(0, 0).to_i
  end
  checks
end
sequences = -> { c.exec("SELECT sequencename,last_value FROM pg_sequences WHERE schemaname='public' ORDER BY sequencename").to_a }
c.exec("BEGIN ISOLATION LEVEL REPEATABLE READ #{mode == 'apply' ? 'READ WRITE' : 'READ ONLY'}")
c.exec("SET LOCAL lock_timeout='5s'; SET LOCAL statement_timeout='120s'; SET LOCAL timezone='UTC'")
if %w[verify preserve].include?(mode)
  evidence = JSON.parse(File.read(path))
  keys = mode == 'preserve' ? evidence.fetch('retained_ids') : {}
  raise 'Data differs from reduced baseline' unless snapshot.call({}, {}, keys) == evidence.fetch('after')
  raise 'Restored references differ' unless integrity.call == evidence.fetch('integrity_after')
  raise 'Restored sequences differ' if mode == 'verify' && sequences.call != evidence.fetch('sequences')
  puts JSON.generate(status: mode == 'verify' ? 'PASS_COMPACT_RESTORE' : 'PASS_REDUCED_BASELINE_PRESERVATION', database: database, baseline_sha256: Digest::SHA256.file(path).hexdigest,
    database_bytes: c.exec('SELECT pg_database_size(current_database())').getvalue(0, 0).to_i)
else
  raise 'QA schedules must be quarantined before reduction' unless c.exec('SELECT count(*) FROM websites WHERE monitorable OR schedule_every_days IS NOT NULL OR schedule_time IS NOT NULL').getvalue(0, 0) == '0'
  raise 'Unexpected PdA Website' unless c.exec("SELECT seedurl FROM websites WHERE id=114").getvalue(0, 0) == 'placedesarts-com'
  rows = c.exec("SELECT w.id,w.url,w.rdf_uri,w.language,w.archive_date,((w.archive_date AT TIME ZONE 'UTC') AT TIME ZONE 'America/Toronto')::date AS archive_day FROM webpages w JOIN rdfs_classes r ON r.id=w.rdfs_class_id WHERE w.website_id=114 AND r.name='Event' AND ((w.archive_date AT TIME ZONE 'UTC') AT TIME ZONE 'America/Toronto')::date IN ('2027-09-04','2027-07-10') ORDER BY w.id").to_a
  raise 'Requested groups are absent' if rows.empty?
  deleted = { 'webpages' => rows.map { |r| Integer(r['id']) } }
  find_ids = ->(table, predicate) { c.exec("SELECT id FROM #{q.call(table)} WHERE #{predicate} ORDER BY id").column_values(0).map(&:to_i) }
  deleted['statements'] = find_ids.call('statements', "webpage_id IN (#{ids_sql.call(deleted['webpages'])})")
  deleted['preprocessing_policies'] = find_ids.call('preprocessing_policies', "webpage_id IN (#{ids_sql.call(deleted['webpages'])}) OR statement_id IN (#{ids_sql.call(deleted['statements'])})")
  deleted['preprocessing_runs'] = find_ids.call('preprocessing_runs', "preprocessing_policy_id IN (#{ids_sql.call(deleted['preprocessing_policies'])})")
  deleted['monitoring_issues'] = find_ids.call('monitoring_issues', "webpage_id IN (#{ids_sql.call(deleted['webpages'])}) OR statement_id IN (#{ids_sql.call(deleted['statements'])}) OR preprocessing_policy_id IN (#{ids_sql.call(deleted['preprocessing_policies'])})")
  %w[resource_list_historical_checks resource_list_monitoring_states health_diagnostic_runs].each do |t|
    deleted[t] = find_ids.call(t, "webpage_id IN (#{ids_sql.call(deleted['webpages'])})")
  end
  nullified = {
    'event_lifecycle_decisions' => { 'webpage_id' => find_ids.call('event_lifecycle_decisions', "webpage_id IN (#{ids_sql.call(deleted['webpages'])})") },
    'entity_review_operations' => { 'statement_id' => find_ids.call('entity_review_operations', "statement_id IN (#{ids_sql.call(deleted['statements'])})") }
  }
  # Fail closed on newly introduced direct reference paths instead of guessing.
  handled = deleted.keys + nullified.keys
  unknown = columns.filter_map { |t, cols| t unless (cols & %w[webpage_id statement_id]).empty? || handled.include?(t) }
  raise "Unreviewed dependency paths: #{unknown.join(',')}" unless unknown.empty?
  input_references = c.exec('SELECT id,input_statement_ids FROM preprocessing_policies').select do |row|
    !deleted['preprocessing_policies'].include?(row['id'].to_i) && !(JSON.parse(row['input_statement_ids']).map(&:to_i) & deleted['statements']).empty?
  end
  raise 'A retained preprocessing policy references removed inputs' unless input_references.empty?
  before = snapshot.call
  expected = snapshot.call(deleted, nullified)
  checks_before = integrity.call
  preserved_peers = c.exec("SELECT id,url,rdf_uri,language FROM webpages WHERE id NOT IN (#{ids_sql.call(deleted['webpages'])}) AND rdf_uri IN (SELECT rdf_uri FROM webpages WHERE id IN (#{ids_sql.call(deleted['webpages'])})) ORDER BY id").to_a
  result = { format: 1, purpose: 'Explicit QA-only archive-group omissions; no production historical classification',
    database: database, as_of: Time.now.utc.iso8601(6), source_commit: ENV.fetch('MISSION_SOURCE'),
    archive_timezone: 'America/Toronto', archive_storage: 'UTC timestamp without time zone',
    groups: rows.group_by { |r| r['archive_day'] }.transform_values(&:size), omitted_events: rows,
    deleted_ids: deleted, nullified_ids: nullified, retained_identity_peers: preserved_peers,
    before: before, expected_after: expected, integrity_before: checks_before,
    database_bytes_before: c.exec('SELECT pg_database_size(current_database())').getvalue(0, 0).to_i,
    inventories: { expected_event_urls: c.exec("SELECT w.url FROM webpages w JOIN rdfs_classes r ON r.id=w.rdfs_class_id WHERE w.website_id=114 AND r.name='Event' AND w.id NOT IN (#{ids_sql.call(deleted['webpages'])}) ORDER BY w.url").column_values(0),
      intentionally_omitted_urls: rows.map { |r| r['url'] }.sort,
      contract: 'Keep original ResourceList snapshots unchanged. Their omitted URLs are known fixture omissions, not missing-cache failures. Unknown URLs remain unknown; normal discovery must not run against this reduced fixture.' } }
  if mode == 'apply'
    nullified.each { |t, fields| fields.each { |col, ids| c.exec("UPDATE #{q.call(t)} SET #{q.call(col)}=NULL WHERE id IN (#{ids_sql.call(ids)})") unless ids.empty? } }
    %w[monitoring_issues preprocessing_runs preprocessing_policies health_diagnostic_runs resource_list_historical_checks resource_list_monitoring_states statements webpages].each do |t|
      c.exec("DELETE FROM #{q.call(t)} WHERE id IN (#{ids_sql.call(deleted[t])})") unless deleted[t].empty?
    end
    c.exec('SET CONSTRAINTS ALL IMMEDIATE')
    actual = snapshot.call
    raise 'Unintended data change; rolling back' unless actual == expected
    checks_after = integrity.call
    raise 'New orphan references; rolling back' unless checks_after.all? { |key, count| count <= checks_before.fetch(key) }
    retained_ids = columns.filter_map { |t, cols| [t, c.exec("SELECT id FROM #{q.call(t)} ORDER BY id").column_values(0).map(&:to_i)] if cols.include?('id') }.to_h
    result.merge!(after: actual, integrity_after: checks_after, sequences: sequences.call, retained_ids: retained_ids,
      retained_rows_preserved: true, database_bytes_after_delete: c.exec('SELECT pg_database_size(current_database())').getvalue(0, 0).to_i)
  end
  File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(JSON.pretty_generate(result)); f.flush; f.fsync }
  c.exec(mode == 'apply' ? 'COMMIT' : 'ROLLBACK')
  puts JSON.generate(status: mode == 'apply' ? 'PASS_REDUCED_QA_BASELINE' : 'PLAN', groups: result[:groups],
    deleted_counts: deleted.transform_values(&:size), retained_identity_peers: preserved_peers.size,
    new_pda_event_count: result[:inventories][:expected_event_urls].size,
    manifest_sha256: Digest::SHA256.file(path).hexdigest)
end
c.exec('ROLLBACK') if c.transaction_status != PG::PQTRANS_IDLE
c.finish
