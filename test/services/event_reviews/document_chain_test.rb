require 'test_helper'

class EventReviews::DocumentChainTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup do
    build_review_site
    @dependency = review_capture(Struct.new(:url).new('https://tickets.example/event'), body: '<p class="price">32,00 $</p>')
    receipt = ->(cache) { { 'identity' => Digest::SHA256.hexdigest(cache.normalized_url), 'cache_id' => cache.id,
      'fingerprint' => Digest::SHA256.hexdigest(cache.body), 'http_status' => 200, 'source_fetched_at' => cache.successful_refresh.iso8601(6), 'backend' => 'legacy' } }
    @proof = { 'primary' => receipt.call(@cache), 'dependencies' => [receipt.call(@dependency)] }
    @statement.update_columns(fetch_provenance: { 'saved' => @proof, 'attempt' => { 'dependencies' => [] } })
  end

  test 'retained-value receipt resolves read-only with authentic body status time and provider despite a later failed attempt' do
    Distillator::WringerEvidenceClient.expects(:new).never
    SourceTests::CachedRun.expects(:call).never
    @dependency.update!(http_response_code: 404, scrape_date: Time.current + 1.hour)
    before = @dependency.reload.attributes
    input = EventReviews::DocumentChain.new(@statement).entries.sole
    assert_equal 'recorded_capture', input[:state]
    assert_equal @dependency.html, input[:document].content
    assert_equal 404, input[:http_status]
    assert_equal 200, input[:receipt]['http_status']
    assert_equal @dependency.successful_refresh.iso8601(6), input[:observed_at]
    assert_equal 'distillator', input.dig(:provenance, :provider)
    assert_equal before, @dependency.reload.attributes
    assert_equal 1, EventReviews::DocumentChain.new(@statement).entries.size
  end

  test 'stale fingerprint missing document mismatched URL and foreign QA namespace all remain inconclusive' do
    version = EventReviews::Evidence.new(@statement).version
    @dependency.update!(body: 'Changed input', html: 'Changed input')
    assert_equal 'unavailable', EventReviews::DocumentChain.new(@statement).entries.sole[:state]
    refute_equal version, EventReviews::Evidence.new(@statement).version
    @dependency.update!(body: '<p class="price">32,00 $</p>', html: '<p class="price">32,00 $</p>')
    @dependency.update_column(:normalized_url, 'https://other.example/')
    assert_equal 'unavailable', EventReviews::DocumentChain.new(@statement).entries.sole[:state]
    @dependency.update_columns(normalized_url: 'https://tickets.example/event', uri_key: 'qa:other-private-key')
    assert_equal 'unavailable', EventReviews::DocumentChain.new(@statement).entries.sole[:state]
    @dependency.destroy!
    assert_equal 'unavailable', EventReviews::DocumentChain.new(@statement).entries.sole[:state]
  end

  test 'attempt-only dependency cannot become evidence for the retained value and incomplete inventories stay explicit' do
    @statement.update_columns(fetch_provenance: { 'saved' => {}, 'attempt' => @proof })
    chain = EventReviews::DocumentChain.new(@statement)
    assert_empty chain.entries
    assert_match 'INCONCLUSIVE', chain.warnings.join
    @statement.update_columns(fetch_provenance: @proof.merge('dependencies_incomplete' => true))
    assert_match 'incomplete', EventReviews::DocumentChain.new(@statement).warnings.join
    assert_match 'additional inputs are incomplete', EventReviews::Evidence.new(@statement).binding
  end
  test 'malformed receipts are unavailable and never interpreted as a URL or executed' do
    [{ 'saved' => 'corrupt' }, { 'primary' => 'corrupt' }, @proof.merge('dependencies' => ['invalid', { 'cache_id' => '1;fetch' }])].each do |proof|
      @statement.update_columns(fetch_provenance: proof)
      chain = EventReviews::DocumentChain.new(@statement)
      assert chain.entries.all? { |entry| entry[:state] == 'unavailable' }
    end
  end

end
