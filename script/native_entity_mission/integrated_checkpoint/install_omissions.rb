require 'pg'
require 'json'
require 'digest'
path = ENV.fetch('REDUCED_QA_MANIFEST', '/workspace/scratch/bdfe72e18079/runtime/native-reduced-qa/baseline.json')
raise 'Wrong manifest' unless Digest::SHA256.file(path).hexdigest == '73eead59d4dc7a01104e599d26d15b8def733ccef13be89c376c06cd4ba8112a'
p = JSON.parse(File.read(path))
database = ENV.fetch('REDUCED_QA_DATABASE', 'footlight_condenser_native_operations_qa')
raise 'Disposable reduced QA database required' unless %w[footlight_condenser_native_operations_qa footlight_condenser_review_work].include?(database)
c = PG.connect(host: '127.0.0.1', port: Integer(ENV.fetch('REDUCED_QA_PORT', '55450')), dbname: database, user: 'agent', options: '-c default_transaction_read_only=off')
c.exec('BEGIN')
c.exec('CREATE TABLE IF NOT EXISTS qa_fixture_omitted_events (url text PRIMARY KEY, website_id bigint NOT NULL, baseline_sha256 text NOT NULL)')
p.fetch('omitted_events').each { |r| c.exec_params('INSERT INTO qa_fixture_omitted_events VALUES ($1,114,$2) ON CONFLICT DO NOTHING', [r.fetch('url'), Digest::SHA256.file(path).hexdigest]) }
c.exec(<<~SQL)
CREATE OR REPLACE FUNCTION qa_reject_omitted_events() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='INSERT' AND NEW.website_id=114 AND NEW.url NOT LIKE 'https://publisher.example/mission-%' AND EXISTS(SELECT 1 FROM rdfs_classes WHERE id=NEW.rdfs_class_id AND name='Event') THEN
  RAISE EXCEPTION 'Ordinary publisher discovery is disabled in this reduced QA fixture' USING ERRCODE='23514';
 END IF;
 IF EXISTS(SELECT 1 FROM qa_fixture_omitted_events o JOIN rdfs_classes r ON r.id=NEW.rdfs_class_id WHERE o.website_id=NEW.website_id AND o.url=NEW.url AND r.name='Event') THEN
  RAISE EXCEPTION 'Intentional reduced-QA fixture omission' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS qa_omitted_event_guard ON webpages;
CREATE TRIGGER qa_omitted_event_guard BEFORE INSERT OR UPDATE OF url,website_id,rdfs_class_id ON webpages FOR EACH ROW EXECUTE FUNCTION qa_reject_omitted_events();
SQL
c.exec('COMMIT')
row = p.fetch('omitted_events').first
c.exec('BEGIN')
begin
 c.exec_params("INSERT INTO webpages(website_id,rdfs_class_id,url,rdf_uri,created_at,updated_at) SELECT 114,id,$1,$2,NOW(),NOW() FROM rdfs_classes WHERE name='Event'", [row.fetch('url'), row.fetch('rdf_uri')])
 raise 'Omission guard did not reject recreation'
rescue PG::CheckViolation
 puts JSON.generate(status: 'PASS_OMISSION_GUARD', protected_urls: p.fetch('omitted_events').size)
ensure
 c.exec('ROLLBACK')
end
