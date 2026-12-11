require 'pg'
require 'json'
source=PG.connect(host:'127.0.0.1',port:55450,user:'agent',dbname:'footlight_condenser_native_reduced_qa',options:'-c default_transaction_read_only=on')
target=PG.connect(host:'127.0.0.1',port:55450,user:'agent',dbname:'footlight_condenser_native_operations_qa',options:'-c default_transaction_read_only=on')
[source,target].each { |c| c.exec("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY; SET LOCAL timezone='UTC'") }
tables=source.exec("SELECT tablename FROM pg_tables WHERE schemaname='public' ORDER BY tablename").column_values(0)
result={status:'PASS_EXISTING_ROWS_PRESERVED',source:'footlight_condenser_native_reduced_qa',target:'footlight_condenser_native_operations_qa',scope:'Existing rows and all original columns; additive migration fields/new rows separate. Only MonitoringSetting.updated_at is permitted to advance during explicit maintenance capture.',tables:{}}
tables.each do |t|
 cols=source.exec_params("SELECT column_name FROM information_schema.columns WHERE table_schema='public' AND table_name=$1 ORDER BY ordinal_position",[t]).column_values(0)
 cols-= ['updated_at'] if t=='monitoring_settings'
 pk=cols.include?('id') ? 'id' : cols.include?('key') ? 'key' : 'version'
 keys=source.exec("SELECT #{source.quote_ident(pk)} FROM #{source.quote_ident(t)}").column_values(0)
 where=keys.empty? ? 'WHERE FALSE' : "WHERE #{source.quote_ident(pk)} IN (#{keys.map { |k| source.escape_literal(k) }.join(',')})"
 sql="SELECT count(*) AS count,md5(COALESCE(string_agg(digest,'' ORDER BY digest),'')) AS fingerprint FROM (SELECT md5(row_to_json(t)::text) AS digest FROM (SELECT #{cols.map { |v|source.quote_ident(v) }.join(',')} FROM #{source.quote_ident(t)} #{where}) t) h"
 a,b=source.exec(sql).first,target.exec(sql).first
 result[:tables][t]={before:a,after:b,preserved:a==b,new_rows:target.exec("SELECT count(*) FROM #{target.quote_ident(t)}").getvalue(0,0).to_i-keys.size}
 result[:status]='FAIL_EXISTING_ROW_CHANGED' unless a==b
end
[source,target].each { |c|c.exec('ROLLBACK') }
puts JSON.pretty_generate(result)
exit(result[:status]=='PASS_EXISTING_ROWS_PRESERVED' ? 0 : 1)
