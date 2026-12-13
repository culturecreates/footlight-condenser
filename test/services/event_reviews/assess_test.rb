require 'test_helper'

class EventReviews::AssessTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup { build_review_site }

  test 'diagnoses and transformation effects are separate accountable opinions with exact retry protection' do
    before = @statement.attributes
    args = { verdict: 'supported_improvement', note: 'The independently verified address disambiguates the publisher venue abbreviation.',
      diagnoses: %w[publisher_defect entity_mismatch], transformation_effect: 'adds_supported_information', request_key: SecureRandom.uuid }
    receipt = review_assess([@statement], **args).sole
    assert_equal args[:diagnoses].sort, receipt.evidence.dig('review_context', 'diagnoses')
    assert_equal 'adds_supported_information', receipt.evidence.dig('review_context', 'transformation_effect')
    assert_equal receipt.id, review_assess([@statement], **args).sole.id
    assert_raises(EventReviews::Assess::Conflict) { review_assess([@statement], **args.merge(transformation_effect: 'unsupported_assumption')) }
    assert_raises(ArgumentError) { review_assess([@statement], diagnoses: ['invented diagnosis']) }
    assert_equal before, @statement.reload.attributes
  end

  test 'field assessment and exact retry preserve all Statements identities selected Sources and generated RDF' do
    before = Statement.order(:id).map(&:attributes)
    pages = Webpage.order(:id).map(&:attributes)
    sources = Source.order(:id).map(&:attributes)
    rdf = JsonldGenerator.dump_events([@page.rdf_uri])
    key = SecureRandom.uuid
    prior_count = EventReviewAssessment.count
    tokens = { @statement.id.to_s => EventReviews::Assess.token(EventReviews::Evidence.new(@statement)) }
    first = review_assess(request_key: key, tokens: tokens).sole
    assert_equal first.id, review_assess(request_key: key, tokens: tokens).sole.id
    assert_equal prior_count + 1, EventReviewAssessment.count
    assert_equal 'faithful', first.verdict
    assert_equal @page.rdf_uri, first.evidence['identity']
    assert_equal before, Statement.order(:id).map(&:attributes)
    assert_equal pages, Webpage.order(:id).map(&:attributes)
    assert_equal sources, Source.order(:id).map(&:attributes)
    assert_equal rdf, JsonldGenerator.dump_events([@page.rdf_uri])
    assert_raises(EventReviews::Assess::Conflict) { review_assess(request_key: key, tokens: tokens, note: 'A different decision must not reuse this key.') }
  end

  test 'stale capture expires the entire mixed batch without partial receipts' do
    other_page = health_event(2)
    other = other_page.statements.find_by!(source: @statement.source)
    review_capture(other_page)
    rows = [@statement, other]
    tokens = rows.to_h { |row| [row.id.to_s, EventReviews::Assess.token(EventReviews::Evidence.new(row))] }
    @cache.update!(body: '<p>Changed after inspection</p>')
    assert_no_difference 'EventReviewAssessment.count' do
      assert_raises(EventReviews::Assess::Conflict) { review_assess(rows, tokens: tokens) }
    end
  end

  test 'wrong ownership wrong token and interrupted evidence do not authorize positive findings' do
    wrong = Website.create!(name: 'Other Website', seedurl: 'other-review')
    assert_raises(ArgumentError) { EventReviews::Evidence.new(@statement, website: wrong) }
    assert_raises(EventReviews::Assess::Conflict) { review_assess(tokens: { @statement.id.to_s => 'forged' }) }
    @cache.destroy!
    assert_raises(EventReviews::Assess::Conflict) { review_assess }
    held = review_assess(verdict: 'inconclusive', capture_assessment: 'not_verified').sole
    assert_equal 'inconclusive', held.verdict
    assert_equal 'unavailable', held.evidence['documents'].sole['state']
  end

  test 'publisher defect and exceptional Source cases are separate from positive supported corrections' do
    original_status = @statement.status
    defect = review_assess(verdict: 'source_defect', capture_assessment: 'not_verified', reference: '', note: 'Publisher page omits the room and structured data is malformed.').sole
    assert_equal 'source_defect', defect.verdict
    exception = review_assess(verdict: 'exceptional_page', capture_assessment: 'not_verified').sole
    assert_equal 'exceptional_page', exception.verdict
    assert_raises(ArgumentError) { review_assess(verdict: 'supported_improvement', note: 'Same venue name.') }
    assert_raises(ArgumentError) { review_assess(verdict: 'supported_improvement', reference: '', capture_assessment: 'consistent') }
    supported = review_assess(verdict: 'supported_improvement', reference: 'Independent venue address and locality',
      note: 'The original name is ambiguous; the linked venue address and locality agree with the independent publisher venue page.').sole
    assert_equal 'supported_improvement', supported.verdict
    assert_equal original_status, @statement.reload.status
  end

  test 'normal record deletion preserves the evidence snapshot without blocking existing deletion semantics' do
    receipt = review_assess.sole
    @statement.destroy!
    assert_nil receipt.reload.statement_id
    assert_equal @statement.id, receipt.evidence['statement_id']
    @site.destroy!
    assert_nil receipt.reload.website_id
    assert_equal @site.id, receipt.evidence['website_id']
  end

  test 'expired comparison and changed Source require reinspection' do
    tokens = { @statement.id.to_s => EventReviews::Assess.token(EventReviews::Evidence.new(@statement)) }
    travel 31.minutes do
      assert_raises(EventReviews::Assess::Conflict) { review_assess(tokens: tokens) }
    end
    @statement.source.update!(algorithm_value: 'manual=different')
    assert_raises(EventReviews::Assess::Conflict) { review_assess(tokens: tokens) }
  end
end
