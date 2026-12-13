require 'test_helper'

class EventReviews::EvidenceTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup { build_review_site }

  test 'successful saved capture is evidence not proof and inspection never fetches or executes DSL' do
    Distillator::WringerEvidenceClient.expects(:new).never
    SourceTests::CachedRun.expects(:call).never
    before = Statement.order(:id).pluck(:id, :cache, :status, :manual, :selected_individual, :updated_at)
    evidence = EventReviews::Evidence.new(@statement)
    assert evidence.positive_eligible?
    assert_match 'Not recorded', evidence.binding
    assert_equal @cache.body, @cache.reload.body
    assert_equal @cache.uri_key, evidence.documents.sole[:provenance][:provider_uri]
    assert_equal Digest::SHA256.hexdigest(@cache.body), evidence.documents.sole[:fingerprint]
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :status, :manual, :selected_individual, :updated_at)
  end

  test 'unchanged non-Photo assessments stay current when optional image evidence is introduced' do
    prior_snapshot = EventReviews::Evidence.new(@statement).snapshot.except('photo_evidence')
    prior_version = Digest::SHA256.hexdigest(JSON.generate(prior_snapshot))
    receipt = review_assess.sole
    # The persisted contract before Photo evidence had no optional nil key.
    receipt.update_columns(evidence_version: prior_version, evidence: prior_snapshot)
    current = EventReviews::IndexQuery.new(website: @site, cohort: 'all', review_state: 'current_assessment').call
    assert_includes current.rows.flat_map { |row| row[:pages].map(&:id) }, @page.id
    assert_equal prior_version, EventReviews::Evidence.new(@statement).version
  end

  test 'retained HTTP failure and cache absence remain distinct from empty extraction' do
    @cache.update!(http_response_code: 404, body: 'failed attempt', html: '<p>Last good historical page</p>')
    retained = EventReviews::Evidence.new(@statement)
    assert_equal 'retained_failure', retained.documents.sole[:state]
    assert_match 'historical', retained.documents.sole[:text]
    refute retained.positive_eligible?
    @cache.destroy!
    absent = EventReviews::Evidence.new(@statement)
    assert_equal 'unavailable', absent.documents.sole[:state]
    assert_nil absent.documents.sole[:text]
    refute absent.positive_eligible?
  end

  test 'malformed publisher JSON is visible without executing scripts or treating it as extraction failure' do
    @cache.update!(body: '<p>Venue not announced</p><script>alert("x")</script><iframe src="https://forbidden.example"></iframe><script type="application/ld+json">{"location":</script>')
    document = EventReviews::Evidence.new(@statement).documents.sole
    assert_equal 'saved_success', document[:state]
    refute document[:jsonld].sole[:valid]
    assert_equal '{"location":', document[:jsonld].sole[:text]
    assert_match 'Venue not announced', document[:text]
    refute_match 'alert', document[:text]
  end

  test 'Source library identity counterpart and saved capture changes invalidate the exact evidence version' do
    version = EventReviews::Evidence.new(@statement).version
    @sources.fetch(@date_property).update!(algorithm_value: 'manual=changed')
    refute_equal version, EventReviews::Evidence.new(@statement.reload).version
    version = EventReviews::Evidence.new(@statement).version
    @cache.update!(body: '<p>Schedule changed</p>')
    refute_equal version, EventReviews::Evidence.new(@statement).version
    version = EventReviews::Evidence.new(@statement).version
    sibling = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    refute_equal version, EventReviews::Evidence.new(@statement).version
    assert_equal 2, EventReviews::Evidence.new(@statement).documents.size
    assert_equal @page.rdf_uri, sibling.rdf_uri
  end

  test 'conflicting ownership and provisional identity can be investigated but never positively qualified' do
    sibling = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    sibling.statements.find_by!(source: @statement.source).update_columns(cache: '["2028-01-01"]')
    conflict = EventReviews::Evidence.new(@statement)
    assert_equal 'conflicting_or_unselected', conflict.ownership
    refute conflict.positive_eligible?
    sibling.destroy!
    @page.update!(resource_list_identity_pending: true)
    refute EventReviews::Evidence.new(@statement.reload).positive_eligible?
  end

  test 'recorded fingerprint binding reports changed input and extra dependencies explicitly' do
    @statement.update_columns(fetch_provenance: { 'primary' => { 'fingerprint' => @cache.body.then { |value| Digest::SHA256.hexdigest(value) },
      'identity' => Digest::SHA256.hexdigest(@page.url) } })
    assert_match 'fingerprint matches', EventReviews::Evidence.new(@statement).binding
    @statement.update_columns(fetch_provenance: @statement.fetch_provenance.merge('dependencies_incomplete' => true))
    assert_match 'additional inputs', EventReviews::Evidence.new(@statement).binding
    @cache.update!(body: '<p>Different document</p>')
    assert_match 'Different saved document', EventReviews::Evidence.new(@statement).binding
  end

  test 'malformed stored entity shape stays inspectable and cannot receive a positive fidelity decision' do
    location = @page.statements.find_by!(source: @sources.fetch(@location_property))
    location.update_columns(cache: '{"bad":42}', status: 'missing')
    evidence = EventReviews::Evidence.new(location)
    assert_empty evidence.linked_entities
    assert_match 'Malformed saved entity', evidence.entity_context_error
    refute evidence.positive_eligible?
  end
end
