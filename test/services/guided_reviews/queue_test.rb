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
      'statement'=>{'cache'=>row.cache},'source'=>{'id'=>source.id,'language'=>source.language,'property_id'=>source.property_id,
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
  test 'unreviewed population includes unresolved Dates while current remains explicit' do
    queue = GuidedReviews::Queue.new(@site)
    evidence = mock
    evidence.stubs(:groups).returns({'missing-date'=>[@page]})
    evidence.stubs(:historical).returns({})
    Health::Evidence.expects(:new).with(website:@site).returns(evidence)
    queue.expects(:event).with([@page]).returns({id:@page.id})
    # Rails tests already have a transaction; verify population selection without
    # changing that transaction mode after fixture writes.
    ActiveRecord::Base.connection.expects(:execute).with('SET TRANSACTION READ ONLY')
    assert_equal [{id:@page.id}], queue.call
  end
  test 'explicit selection resolves owned identities without a Website population limit' do
    queue=GuidedReviews::Queue.new(@site,mode:'selected',ids:[@page.id])
    evidence=mock; evidence.expects(:groups).returns({'selected'=>[@page]})
    Health::Evidence.expects(:new).with(website:@site,webpage:@page).returns(evidence)
    queue.expects(:event).with([@page]).returns({id:@page.id})
    ActiveRecord::Base.connection.expects(:execute).with('SET TRANSACTION READ ONLY')
    assert_equal [{id:@page.id}],queue.call
  end
  test 'review timing defaults to three seconds and scales descriptions and performance counts' do
    queue = GuidedReviews::Queue.new(@site)
    %w[title photo location].each { |key| assert_equal 3, queue.send(:review_seconds, key) }
    assert_equal 6, queue.send(:review_seconds, 'description')
    assert_equal 3, queue.send(:review_seconds, 'dates', 0)
    assert_equal 3, queue.send(:review_seconds, 'dates', 1)
    assert_equal 9, queue.send(:review_seconds, 'dates', 3)
  end
  test 'publisher URLs reject credentials and nonstandard ports' do
    queue=GuidedReviews::Queue.new(@site)
    assert queue.send(:safe_url?,'https://publisher.example/event')
    refute queue.send(:safe_url?,'https://secret:password@publisher.example/event')
    refute queue.send(:safe_url?,'http://publisher.example:4000/event')
  end
end
