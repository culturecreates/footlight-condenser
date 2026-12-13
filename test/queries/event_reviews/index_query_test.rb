require 'test_helper'

class EventReviews::IndexQueryTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup { build_review_site }

  test 'Property focus uses the canonical Event source graph rather than unrelated Website entity properties' do
    place = RdfsClass.find_or_create_by!(name: 'Place')
    property = Property.create!(rdfs_class: place, label: 'Place-only name', uri: 'http://schema.org/name')
    @site.sources.create!(property: property, selected: true, language: '', algorithm_value: 'manual=Venue')
    query = EventReviews::IndexQuery.new(website: @site).call
    assert_includes query.properties, @date_property
    refute_includes query.properties, property
    assert_raises(ArgumentError) { EventReviews::IndexQuery.new(website: @site, property_id: property.id).call }
  end

  test 'unresolved human findings remain in review triage without altering technical status or silently qualifying changed evidence' do
    original_status = @statement.status
    review_assess(verdict: 'inconclusive', note: 'A plausible value is not independently established by the retained capture.')
    query = ->(state) { EventReviews::IndexQuery.new(website: @site, property_id: @date_property.id, review_state: state).call }
    assert_equal 1, query.call('recorded_findings').total_events
    assert_equal 1, query.call('needs_assessment').total_events
    assert_equal 1, query.call('current_assessment').total_events
    assert_equal 'inconclusive', query.call('all').rows.sole[:human_findings].sole.verdict
    review_assess
    assert_equal 0, query.call('recorded_findings').total_events
    assert_equal 0, query.call('needs_assessment').total_events
    assert_equal original_status, @statement.reload.status
    assert_equal 2, EventReviewAssessment.count
  end

  test 'assessment history filters distinguish unchanged evidence from changed capture without silently reapproving' do
    review_assess
    query = ->(state) { EventReviews::IndexQuery.new(website: @site, property_id: @date_property.id, review_state: state).call }
    assert_equal 1, query.call('current_assessment').total_events
    assert_equal 0, query.call('needs_assessment').total_events
    @cache.update!(body: '<h1>A changed captured performance</h1>')
    assert_equal 0, query.call('current_assessment').total_events
    assert_equal 1, query.call('stale_assessment').total_events
    assert_equal 1, query.call('needs_assessment').total_events
    assert_equal 1, EventReviewAssessment.count
  end

  test 'reference cohort precedes search outlier filtering and pagination' do
    13.times do |index|
      page = index.zero? ? @page : health_event(index + 1)
      review_capture(page) unless index.zero?
      row = page.statements.find_by!(source: @statement.source)
      row.update_columns(cache: Array.new(index == 12 ? 12 : 1, '2027-05-01').to_json)
    end
    query = EventReviews::IndexQuery.new(website: @site, property_id: @date_property.id, term: 'Event 13', odd_only: '1', per_page: 10).call
    assert_equal 13, query.patterns[:cohorts].sole[:measured]
    assert_equal 1, query.total_events
    assert_equal 'Event 13', query.rows.sole[:title]
    assert query.rows.sole[:oddities].any? { |_, reason| reason.include?('Unusually many') }
  end

  test 'same-name Events and uncertain Dates stay separate while reviewed bilingual ownership is preserved' do
    sibling = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    other = health_event(3, dates: false)
    other.statements.find_by!(source: @sources.fetch(@title_property)).update_columns(cache: 'Event 1')
    query = EventReviews::IndexQuery.new(website: @site, property_id: @date_property.id).call
    assert_equal 2, query.total_events
    joined = query.rows.find { |row| row[:pages].map(&:id).include?(sibling.id) }
    assert_equal 1, joined[:targets].size
    assert_equal @statement.id, joined[:targets].sole.id
    assert_empty query.rows.find { |row| row[:pages].include?(other) }[:targets]
  end

  test 'Health handoff uses complete canonical membership before pagination and deduplicates language pages' do
    18.times { |n| health_event(n + 2).statements.update_all(cache_refreshed: 3.days.ago) }
    sibling = health_event(30, rdf_uri: @page.rdf_uri, language: 'en')
    sibling.statements.update_all(cache_refreshed: 3.days.ago)
    @page.statements.update_all(cache_refreshed: 3.days.ago)
    filters = { population: 'source_update', population_source_id: @statement.source_id.to_s }
    health = Health::AffectedPopulation.call(website: @site, filters: filters)
    query = EventReviews::IndexQuery.new(website: @site, population_filters: filters, per_page: 50).call
    assert_equal health[:total], query.health_membership[:statement_ids].size
    assert_equal 19, query.total_events
    assert_equal 20, query.health_membership[:total]
    assert_equal @date_property, query.property
    assert_equal 'all', query.scope
    unfiltered = EventReviews::IndexQuery.new(website: @site, population_filters: { population: 'source_update' }, per_page: 50).call
    assert_operator unfiltered.health_membership[:total], :>, 50
    assert_equal 19, unfiltered.rows.size
    assert_equal unfiltered.health_membership[:statement_ids].sort, unfiltered.rows.flat_map { |row| row[:health_statement_ids] }.sort
  end

  test 'Health current requirement membership includes only its affected identity and keeps an empty population empty' do
    missing = health_event(2, location: false)
    query = EventReviews::IndexQuery.new(website: @site, population_filters: { population: 'current_requirements', population_field: 'Location' }).call
    assert_equal 1, query.total_events
    assert_equal [missing.id], query.rows.sole[:pages].map(&:id)
    empty = EventReviews::IndexQuery.new(website: @site, population_filters: { population: 'problem_status' }).call
    assert_empty empty.rows
    assert_equal 0, empty.health_membership[:event_count]
    assert_raises(ArgumentError) { EventReviews::IndexQuery.new(website: @site, population_filters: { population: 'unknown' }).call }
    assert_raises(ArgumentError) { EventReviews::IndexQuery.new(website: @site, population_filters: { population: 'discovery_missing' }).call }
  end

  test 'failed-attempt focus respects the Property while unavailable evidence remains distinct from missing content' do
    @statement.update_columns(fetch_provenance: { 'attempt' => { 'result' => 'failed', 'recorded_at' => Time.current.iso8601(6), 'primary' => { 'result' => 'ok' } } })
    health_event(2)
    date_query = EventReviews::IndexQuery.new(website: @site, property_id: @date_property.id, review_filter: 'failed').call
    assert_equal [@page.id], date_query.rows.sole[:pages].map(&:id)
    assert_empty EventReviews::IndexQuery.new(website: @site, property_id: @title_property.id, review_filter: 'failed').call.rows
    unavailable = EventReviews::IndexQuery.new(website: @site, review_filter: 'evidence_unavailable').call
    assert_equal 1, unavailable.rows.size
    refute_includes unavailable.rows.sole[:pages], @page
    assert_empty EventReviews::IndexQuery.new(website: @site, property_id: @date_property.id, review_filter: 'missing').call.rows
  end
end
