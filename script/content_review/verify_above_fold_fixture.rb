require 'json'
require_relative '../event_review/fixture_fingerprints'
raise 'Disposable UI database required' unless Rails.env.test? && ActiveRecord::Base.connection_db_config.database=='footlight_condenser_event_review_ui_test'
fixture=JSON.parse(File.read(ENV.fetch('EVENT_REVIEW_FIXTURE')));site=Website.find(fixture.fetch('above_fold_cases').first.fetch('website_id'))
after=EventReviewFixtureFingerprints.call(site).stringify_keys
asset=Distillator::FetchCache.find(fixture.fetch('asset_id'))
result={source:ENV.fetch('REVIEW_SOURCE'),preserved:fixture.fetch('before')==after&&fixture.fetch('asset_fingerprint')==Digest::SHA256.hexdigest(JSON.generate(asset.attributes.as_json)),assessments:EventReviewAssessment.where(website:site).count}
puts JSON.pretty_generate(result);raise 'Unexpected mutation' unless result[:preserved]&&result[:assessments].zero?
