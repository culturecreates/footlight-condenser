require "json"
raise "Test environment required" unless Rails.env.test?
expected = "footlight_branch_audit_upgrade_test"
raise "Wrong database" unless ActiveRecord::Base.connection_db_config.database == expected
c = ActiveRecord::Base.connection
tables = %w[websites webpages sources statements properties rdfs_classes]
path = Pathname.new(ENV.fetch("BRANCH_AUDIT_BASELINE"))
if ENV["BRANCH_AUDIT_PROBE"] == "seed"
  raise "Seed requires empty disposable business tables" if tables.any? { |table| c.select_value("SELECT EXISTS (SELECT 1 FROM #{table})") }
  c.execute("INSERT INTO rdfs_classes (id,name,created_at,updated_at) VALUES (1,'Event',CURRENT_TIMESTAMP,CURRENT_TIMESTAMP),(2,'ResourceList',CURRENT_TIMESTAMP,CURRENT_TIMESTAMP)")
  c.execute("INSERT INTO websites (id,name,seedurl,default_language,graph_name,created_at,updated_at) VALUES (1,'Synthetic preservation source','branch-audit','fr','https://example.test/graph',CURRENT_TIMESTAMP,CURRENT_TIMESTAMP)")
  c.execute("INSERT INTO properties (id,label,uri,value_datatype,rdfs_class_id,created_at,updated_at) VALUES (1,'Title','https://schema.org/name','xsd:string',1,CURRENT_TIMESTAMP,CURRENT_TIMESTAMP)")
  c.execute("INSERT INTO sources (id,website_id,property_id,selected,language,algorithm_value,created_at,updated_at) VALUES (1,1,1,true,'fr','manual=unused',CURRENT_TIMESTAMP,CURRENT_TIMESTAMP)")
  c.execute("INSERT INTO webpages (id,website_id,rdfs_class_id,url,rdf_uri,language,archive_date,created_at,updated_at) VALUES (1,1,1,'https://example.test/events/stable','footlight:branch-audit_stable','fr','2027-05-01',CURRENT_TIMESTAMP,CURRENT_TIMESTAMP)")
  c.execute("INSERT INTO statements (id,webpage_id,source_id,cache,status,selected_individual,manual,created_at,updated_at) VALUES (1,1,1,'Reviewed title','ok',true,true,CURRENT_TIMESTAMP,CURRENT_TIMESTAMP)")
  tables.each { |t| c.reset_pk_sequence!(t) }
  data=tables.to_h { |t| [t,{ columns:c.columns(t).map(&:name), rows:c.select_all("SELECT * FROM #{t} ORDER BY id").to_a }] }
  path.write(JSON.pretty_generate(JSON.parse(data.to_json)))
  puts "Synthetic immutable baseline recorded (six business tables; no HTTP)."
else
  before=JSON.parse(path.read)
  before.each do |t, v|
    ids=v.fetch("rows").map { |r| r.fetch("id") }
    rows=c.select_all("SELECT #{v.fetch('columns').map { |n| c.quote_column_name(n) }.join(',')} FROM #{t} WHERE id IN (#{ids.join(',')}) ORDER BY id").to_a
    raise "Preservation mismatch: #{t}" unless JSON.parse(rows.to_json) == v.fetch("rows")
  end
  raise "Missing pairing key metadata" unless Property.joins(:rdfs_class).exists?(label:"Pairing Key List",rdfs_classes:{name:"ResourceList"})
  raise "Missing health table" unless c.data_source_exists?("health_diagnostic_runs")
  raise "Missing pacing table" unless c.data_source_exists?("distillator_refresh_cycles")
  puts "PASS: original business rows, RDF identity, reviewed cache and selection flags unchanged after production-schema upgrade."
end
