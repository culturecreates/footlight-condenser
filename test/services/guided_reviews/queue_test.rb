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
  test 'manual Statement provenance is exposed without modifying saved values' do
    @statement.update_columns(manual: true)
    queue = GuidedReviews::Queue.new(@site, mode: 'selected')
    event = queue.send(:event, [@page])
    step = event[:steps].find { |s| s[:statement_id] == @statement.id }
    assert step, 'Expected selected Statement in review payload'
    assert_equal true, step[:manual]
    assert @statement.reload.manual?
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
    queue = GuidedReviews::Queue.new(@site, mode: 'unreviewed')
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
  test 'default queue selects strictly future identities before applying the ten Event limit' do
    queue = GuidedReviews::Queue.new(@site)
    evidence = mock
    pages = (1..12).map { |id| Struct.new(:id).new(id) }
    groups = pages.reverse.to_h { |page| ["future:#{page.id}", [page]] }
    evidence.expects(:future_resolved).returns(groups)
    Health::Evidence.expects(:new).with(website:@site).returns(evidence)
    pages.each { |page| queue.expects(:event).with([page]).returns({id:page.id}) }
    ActiveRecord::Base.connection.expects(:execute).with('SET TRANSACTION READ ONLY')
    assert_equal (1..10).to_a, queue.call.map { |event| event[:id] }
  end
  test 'future population excludes past and unresolved performances even when listed' do
    evidence = Health::Evidence.allocate
    as_of = Time.iso8601('2026-12-14T12:00:00-05:00')
    evidence.instance_variable_set(:@as_of, as_of)
    future, past, missing, pending, mixed, today = (1..6).map { |id| Struct.new(:id).new(id) }
    groups = {'future'=>[future], 'past'=>[past], 'missing'=>[missing], 'pending'=>[pending], 'mixed'=>[mixed], 'today'=>[today]}
    evidence.instance_variable_set(:@current, groups)
    evidence.instance_variable_set(:@pending, {'pending'=>[pending]})
    evidence.instance_variable_set(:@date_candidates, {
      1=>[{date_values:['2027-03-18T20:00:00-04:00']}],
      2=>[{date_values:['2026-11-14T20:00:00-05:00']}],
      4=>[{date_values:['2027-03-18']}],
      5=>[{date_values:['2026-11-14','2027-03-18']}],
      6=>[{date_values:['2026-12-14T10:00:00-05:00']}]
    })
    assert_equal %w[future mixed], evidence.future_resolved.keys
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
