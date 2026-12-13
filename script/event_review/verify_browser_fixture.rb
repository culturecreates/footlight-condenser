raise 'Disposable UI test database required' unless Rails.env.test? &&
  ActiveRecord::Base.connection_db_config.database == 'footlight_condenser_event_review_ui_test'
require_relative 'fixture_fingerprints'
fixture = JSON.parse(File.read(ENV.fetch('EVENT_REVIEW_FIXTURE')))
raise 'Source changed during browser qualification' unless fixture.fetch('source') == ENV.fetch('REVIEW_SOURCE') { `git rev-parse HEAD`.strip } &&
  fixture.fetch('source_tree') == ENV.fetch('REVIEW_TREE') { `git rev-parse HEAD^{tree}`.strip }
site = Website.find(fixture.fetch('website_id'))
after = EventReviewFixtureFingerprints.call(site).stringify_keys
raise 'Browser changed protected data' unless fixture.fetch('before') == after
receipts = EventReviewAssessment.where(website: site)
raise 'Expected exactly one source-defect field assessment' unless receipts.count == 1 && receipts.sole.verdict == 'source_defect'
raise 'Multiple-diagnosis context was lost' unless receipts.sole.evidence.dig('review_context', 'diagnoses') == ['publisher_defect']
puts JSON.generate(source: fixture.fetch('source'), source_tree: fixture.fetch('source_tree'), working_tree_clean: fixture.fetch('working_tree_clean'), status: 'PASS', before: fixture.fetch('before'), after: after,
  assessment_receipts: receipts.count, scope: 'synthetic browser fixture; original Statement/Webpage/Source/cache rows unchanged')
