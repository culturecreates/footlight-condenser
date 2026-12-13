require 'test_helper'

class EventReviewsControllerTest < ActionDispatch::IntegrationTest
  include EventReviewFixtures
  self.fixture_table_names = []
  setup { build_review_site }

  test 'Health content investigation preserves canonical scope and technical context without mutation' do
    health_event(2, location: false)
    before = Statement.order(:id).map(&:attributes)
    filters = { population: 'current_requirements', population_field: 'Location', term: 'Event', per_page: '10' }
    get website_health_path(@site, population: 'current_requirements', population_field: 'Location')
    assert_response :success
    assert_select 'a[href*="event_reviews"][href*="population_field=Location"]', text: /Review these Events/
    get website_event_reviews_path(@site, **filters)
    assert_response :success
    assert_select 'tr[data-review-identity]', count: 1
    assert_select 'section[aria-label="Originating Health population"]', text: /1 logical Event/
    assert_select 'a[href*="population_field=Location"]', text: 'Return to originating Health population'
    get evidence_website_event_reviews_path(@site, **filters, statement_id: @statement.id)
    assert_response :success
    assert_select 'a[href*="population_field=Location"][href*="term=Event"]', text: 'Back to Event review'
    assert_select 'a[href=?]', edit_source_path(@statement.source, webpage_id: @page.id), text: /Source debugger/
    assert_equal before, Statement.order(:id).map(&:attributes)
    get website_health_path(@site)
    assert_response :success
    assert_select 'a[href*="event_reviews"][href*="population=current_requirements"]', text: 'Review Events'
  end

  test 'invalid Health handoffs and cross-Website page identifiers fail closed' do
    get website_event_reviews_path(@site, population: 'not-a-population')
    assert_response :bad_request
    get website_event_reviews_path(@site, population: ['problem_status'])
    assert_response :bad_request
    other = Website.create!(name: 'Unrelated', seedurl: 'unrelated-review')
    get website_event_reviews_path(other, population: 'problem_status', health_webpage_id: @page.id)
    assert_response :not_found
    get website_event_reviews_path(@site, population_source_id: @statement.source_id)
    assert_response :bad_request
  end

  test 'new workspace does not inherit legacy controller authentication bypasses' do
    Rails.env.stubs(:test?).returns(false)
    Rails.env.stubs(:development?).returns(false)
    get website_event_reviews_path(@site)
    assert_response :unauthorized
    get evidence_website_event_reviews_path(@site, statement_id: @statement.id, format: :json)
    assert_response :unauthorized
  end

  test 'visual comparison defaults to the default-language page with all field cards and an empty-sandbox capture' do
    en = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    review_capture(en)
    get visual_website_event_reviews_path(@site, webpage_id: en.id)
    assert_response :success
    assert_select 'iframe[data-review-visual-capture][sandbox=""]', count: 1
    assert_select 'template[data-review-original-layout]', count: 1
    assert_select '[data-review-divider][role="separator"][tabindex="0"]', count: 1
    assert_select 'button[data-review-layout-toggle][type="button"]', count: 1
    assert_select 'article[data-visual-field]', minimum: 3
    assert_match 'Shown capture: <strong>fr</strong>', response.body
    # Clamped previews are not full inspections: new layout strengthens admission.
    assert_select 'input[data-review-target]:not([disabled])', count: 0
    assert_select '[data-primary-group]', count: 10
    assert_select '[data-review-value-details]:not([open]) input[data-review-target][disabled]', minimum: 3
    assert_select 'form[action=?][method=post]', website_event_reviews_path(@site)
    get visual_website_event_reviews_path(@site, webpage_id: en.id, language_page: '1')
    assert_response :success
    assert_match 'Shown capture: <strong>en</strong>', response.body
    other = Website.create!(name: 'Outside', seedurl: 'outside-visual')
    get visual_website_event_reviews_path(other, webpage_id: en.id)
    assert_response :not_found
  end

  test 'intentional preview adjustments stay distinct from actual retained HTTP failures' do
    @cache.update!(body: '<html><head></head><body><h1>Event 1</h1><div class="spacer" style="height:900px"></div></body></html>')
    get visual_website_event_reviews_path(@site, webpage_id: @page.id)
    assert_response :success
    refute_includes css_select('.event-review-capture-info > summary').first.text, 'capture warning'
    assert_select '.event-review-capture-info details > summary', text: 'Preview adjustments · layout only'
    @cache.update!(http_response_code: 404)
    get visual_website_event_reviews_path(@site, webpage_id: @page.id)
    assert_response :success
    assert_select '.event-review-capture-info > summary', text: /Retained HTML.*HTTP 404/
  end

  test 'authenticated additional input is navigable in the same sandbox and a changed dependency invalidates assessment' do
    @statement.source.update!(algorithm_value: 'renderjs_url=$array.first;xpath=//p')
    input = review_capture(Struct.new(:url).new('https://tickets.example/review'), body: '<p>2027-05-01T20:00:00-04:00</p>')
    receipt = ->(cache) { { 'identity' => Digest::SHA256.hexdigest(cache.normalized_url), 'cache_id' => cache.id, 'fingerprint' => Digest::SHA256.hexdigest(cache.body) } }
    @statement.update_columns(fetch_provenance: { 'saved' => { 'primary' => receipt.call(@cache), 'dependencies' => [receipt.call(input)] } })
    before = Statement.order(:id).map(&:attributes)
    get visual_website_event_reviews_path(@site, webpage_id: @page.id)
    assert_response :success
    assert_select 'a[href*="input_statement_id"][href*="dependency=0"]', text: 'Inspect saved input'
    get visual_website_event_reviews_path(@site, webpage_id: @page.id, input_statement_id: @statement.id, dependency: 0)
    assert_response :success
    assert_select 'iframe[data-review-visual-capture][sandbox=""]'
    assert_select 'article[data-visual-field]', count: 1
    assert_match 'Corroborating document', response.body
    get visual_website_event_reviews_path(@site, webpage_id: @page.id, input_statement_id: @statement.id, dependency: 1)
    assert_response :unprocessable_entity
    old_token = EventReviews::Assess.token(EventReviews::Evidence.new(@statement))
    input.update!(body: '<p>changed capture</p>', html: '<p>changed capture</p>')
    assert_raises(EventReviews::Assess::Conflict) { review_assess(tokens: { @statement.id.to_s => old_token }) }
    assert_equal before, Statement.order(:id).map(&:attributes)
  end

  test 'publisher styles cannot hide tool-owned metadata and its links locate the corresponding field' do
    @statement.source.update!(algorithm_value: 'xpath=//meta/@content')
    @cache.update!(body: '<style>section,details,summary{display:none!important}</style><meta content="2027-05-01"><h1>Saved page</h1>')
    get visual_website_event_reviews_path(@site, webpage_id: @page.id)
    assert_response :success
    assert_select '[data-review-metadata] #event-review-metadata-' + @statement.id.to_s
    assert_select 'a[href=?]', '#event-review-field-' + @statement.id.to_s, text: 'Corresponding extracted value'
    assert_select '[data-review-metadata] script', count: 0
    assert_select 'details[data-review-metadata]:not([open]) > summary', text: 'Metadata'
    html = Nokogiri::HTML(response.body).at_css('iframe')['srcdoc']
    refute_includes html, 'Corresponding extracted value'
    assert_includes html, "style-src 'unsafe-inline'"
  end

  test 'multi-Event grid uses established bilingual identities preserves rows and offers field focus without fetching' do
    health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    health_event(3, dates: false)
    SourceTests::CachedRun.expects(:call).never
    before = Statement.order(:id).map(&:attributes)
    get website_event_reviews_path(@site)
    assert_response :success
    assert_equal 'no-store', response.headers['Cache-Control']
    assert_select 'tr[data-review-identity]', count: 2
    assert_select 'a[data-review-evidence]'
    assert_select 'input[data-review-target][disabled]'
    assert_select 'td', text: /No selected Statement/
    assert_select 'input[name=odd_only]'
    get website_event_reviews_path(@site, property_id: @date_property.id)
    assert_response :success
    assert_select 'thead th', count: 3
    assert_equal before, Statement.order(:id).map(&:attributes)
  end

  test 'grid values open evidence directly and identical bilingual titles collapse without sharing assessment tokens' do
    en = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    title = @page.statements.find_by!(source: @sources.fetch(@title_property))
    other = en.statements.find_by!(source: @sources.fetch(@title_property))
    # Distinct language-specific Sources retain independently assessable evidence.
    title.source.update!(language: 'fr')
    en_source = title.source.dup
    en_source.language = 'en'
    en_source.save!
    other.update_columns(source_id: en_source.id, cache: title.cache)
    before = Statement.order(:id).map(&:attributes)
    get website_event_reviews_path(@site)
    assert_response :success
    assert_select 'a.event-review-inspect-value[data-review-evidence=?]', @statement.id.to_s
    assert_select '[data-review-signal-summary]', text: /Operational:/
    assert_select 'th[scope=row] strong', text: title.cache, count: 1
    [title, other].each do |row|
      assert_select 'input[data-review-target=?][disabled]', row.id.to_s, count: 1
      assert_select 'input[data-review-token=?]', row.id.to_s, count: 1
    end
    assert_select 'td', text: /attention signals/, count: 0
    assert_select 'details', text: /Identity, Webpages and technical evidence/
    assert_equal before, Statement.order(:id).map(&:attributes)
  end

  test 'inspector escapes saved content and reports malformed publisher JSON as source evidence' do
    @cache.update!(body: '<h1>Visible event</h1><script type="application/ld+json">{"bad":</script><p>&lt;script&gt;untrusted&lt;/script&gt;</p>')
    get evidence_website_event_reviews_path(@site, statement_id: @statement.id, format: :json)
    assert_response :success
    payload = JSON.parse(response.body)
    assert_equal @statement.id, payload['statement_id']
    assert payload['token'].present?
    assert_includes payload['html'], 'MALFORMED'
    assert_includes payload['html'], '&lt;script&gt;untrusted&lt;/script&gt;'
    refute_includes payload['html'], '<script>untrusted</script>'
    refute_includes payload['html'], '<iframe'
  end

  test 'field POST saves only an assessment and rejects stale or cross-Website target data' do
    get evidence_website_event_reviews_path(@site, statement_id: @statement.id, format: :json)
    token = JSON.parse(response.body)['token']
    params = { statement_ids: [@statement.id], evidence_tokens: { @statement.id.to_s => token }, request_key: SecureRandom.uuid,
      verdict: 'source_defect', reviewer: 'QA reviewer', note: 'Publisher has a malformed structured schedule.', capture_assessment: 'not_verified' }
    before = @statement.attributes
    prior_count = EventReviewAssessment.count
    post website_event_reviews_path(@site), params: params
    assert_response :see_other
    assert_equal prior_count + 1, EventReviewAssessment.count
    assert_equal before, @statement.reload.attributes
    @cache.update!(body: '<p>New capture</p>')
    post website_event_reviews_path(@site), params: params.merge(request_key: SecureRandom.uuid)
    assert_response :conflict
    other = Website.create!(name: 'Other', seedurl: 'other-controller-review')
    get evidence_website_event_reviews_path(other, statement_id: @statement.id, format: :json)
    assert_response :not_found
    get website_event_reviews_path(other, property_id: @date_property.id)
    assert_response :bad_request
  end

  test 'known historical exclusions are separate and outlier reference cohort precedes pagination' do
    confirm_health_history(@page)
    @statement.update_columns(cache: '["2025-01-01"]')
    get website_event_reviews_path(@site, cohort: 'historical')
    assert_response :success
    assert_select 'tr[data-review-identity]', count: 1
    get website_event_reviews_path(@site, cohort: 'active')
    assert_response :success
    assert_select 'tr[data-review-identity]', count: 0
  end
end
