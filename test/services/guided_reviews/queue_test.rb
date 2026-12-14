require 'test_helper'
class GuidedReviews::QueueTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup { build_review_site }
  test 'payload reuses saved selection without constructing a preview or executing extraction' do
    EventReviews::VisualCapture.expects(:new).never
    SourceTests::CachedRun.expects(:call).never
    before = Statement.order(:id).map(&:attributes)
    event = GuidedReviews::Queue.new(@site, mode: 'current').send(:event, [@page])
    assert_equal @page.rdf_uri, event[:identity]
    assert_equal %w[Title Image Description Location Dates], event[:steps].map { |s| s[:label] }.uniq
    assert_equal before, Statement.order(:id).map(&:attributes)
  end
  test 'same reviewed content survives refresh timestamp changes while source changes invalidate review' do
    row = @statement
    source = row.source
    snapshot = {'identity'=>row.webpage.rdf_uri,'default_language'=>@site.default_language,
      'statement'=>{'cache'=>row.cache},'source'=>{'language'=>source.language,'property_id'=>source.property_id,
        'algorithm_digest'=>Digest::SHA256.hexdigest(source.algorithm_value.to_s),
        'expanded_digest'=>Digest::SHA256.hexdigest(JSON.generate(Dsl::LibraryExpander.call(source.algorithm_value.to_s).fetch(:steps)))}}
    review = Struct.new(:verdict,:evidence).new('faithful',snapshot)
    queue = GuidedReviews::Queue.new(@site)
    assert queue.send(:same_review?,row,review)
    row.update_columns(updated_at: 1.minute.from_now, status: 'updated')
    assert queue.send(:same_review?,row.reload,review)
    row.update_columns(cache:'["2030-01-01"]')
    refute queue.send(:same_review?,row.reload,review)
  end
  test 'publisher URLs reject credentials and nonstandard ports' do
    queue=GuidedReviews::Queue.new(@site)
    assert queue.send(:safe_url?,'https://publisher.example/event')
    refute queue.send(:safe_url?,'https://secret:password@publisher.example/event')
    refute queue.send(:safe_url?,'http://publisher.example:4000/event')
  end
end
