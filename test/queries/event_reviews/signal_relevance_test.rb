require 'test_helper'

class EventReviews::SignalRelevanceTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup { build_review_site }

  def population(count = 5)
    [@page] + (2..count).map { |n| page = health_event(n); review_capture(page); page }
  end

  def optional_rows(pages, label: 'Duration', values: nil)
    prop = Property.create!(rdfs_class: @event_class, label: label, uri: "urn:signal:#{label}")
    source = @site.sources.create!(property: prop, selected: true, language: '', algorithm_value: 'xpath=//optional')
    pages.each_with_index.map { |page, n| page.statements.create!(source: source, selected_individual: true, cache: (values || Array.new(pages.size, '[]'))[n], status: 'ok') }
  end

  test 'uniform optional absence is one cohort observation and never an Event anomaly or operational defect' do
    pages = population
    rows = optional_rows(pages)
    before = Statement.order(:id).map(&:attributes)
    q = EventReviews::IndexQuery.new(website: @site, cohort: 'all', property_id: rows.first.source.property_id).call
    assert_equal 5, q.total_events
    assert q.rows.all? { |r| r[:operational].empty? && r[:oddities].empty? && !r.key?(:attention) }
    assert_equal ['uniform_empty_optional'], q.patterns[:observations].map { |r| r[:kind] }
    assert_equal 5, q.patterns[:observations].sole[:event_count]
    assert_equal 0, q.patterns[:observations].sole[:required_event_count]
    assert_equal before, Statement.order(:id).map(&:attributes)
  end

  test 'uniform empty required Dates retain all canonical operational gaps even when no current Date can be established' do
    population.each { |p| p.statements.find_by!(source: @statement.source).update_columns(cache: '[]') }
    canonical = Health::Evidence.new(website: @site)
    q = EventReviews::IndexQuery.new(website: @site, cohort: 'all', property_id: @date_property.id).call
    assert_equal 5, q.rows.count { |r| r[:operational].any? { |issue| issue[:kind] == 'publication_requirement' && issue[:field] == 'Dates' } }
    assert q.rows.all? { |r| r[:oddities].empty? }
    assert_equal 5, q.patterns[:observations].sole[:required_event_count]
    assert_equal 'uniform_empty_required', q.patterns[:observations].sole[:kind]
    q.rows.each { |r| assert_equal canonical.issues_for(r[:pages]).map { |i| i[:field] }, r[:operational].map { |i| i[:field] } }
  end

  test 'isolated optional absence is a peer comparison prompt but a current expected-absence decision prevents the prompt' do
    rows = optional_rows(population, values: ['60', '60', '60', '60', '[]'])
    q = -> { EventReviews::IndexQuery.new(website: @site, property_id: rows.first.source.property_id).call }
    assert_equal 1, q.call.rows.count { |r| r[:oddities].any? }
    assert q.call.rows.all? { |r| r[:operational].empty? }
    review_assess([rows.last], verdict: 'expected_absence', note: 'This individual publisher Event does not specify a duration.')
    assert q.call.rows.all? { |r| r[:oddities].empty? }
    rows.last.source.update!(algorithm_value: 'xpath=//changed-optional')
    assert_equal 1, q.call.rows.count { |r| r[:oddities].any? }, 'A stale expected-absence receipt must not suppress new evidence'
  end

  test 'physical and virtual alternatives reuse canonical requirements rather than inventing optional absence defects' do
    pages = population
    rows = optional_rows(pages, label: 'VirtualLocation', values: ['https://example.org/live', 'https://example.org/live', 'https://example.org/live', 'https://example.org/live', '[]'])
    q = EventReviews::IndexQuery.new(website: @site, property_id: rows.first.source.property_id).call
    assert q.rows.all? { |r| r[:oddities].empty? && r[:operational].empty? }
    pages.last.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(cache: '[]')
    q = EventReviews::IndexQuery.new(website: @site, property_id: rows.first.source.property_id).call
    assert_equal 1, q.rows.count { |r| r[:operational].any? { |i| i[:field] == 'Location' } }
    assert_equal 1, q.rows.count { |r| r[:oddities].any? }
  end

  test 'raw failed attempts survive manual effective selection and all ordinary filters stay independent of statistics' do
    sibling = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    manual = sibling.statements.find_by!(source: @statement.source)
    manual.update_columns(manual: true)
    @statement.update_columns(status: 'updated', fetch_provenance: { 'attempt' => { 'result' => 'failed', 'recorded_at' => Time.current.iso8601(6) } })
    q = ->(**options) { EventReviews::IndexQuery.new(website: @site, property_id: @date_property.id, **options).call }
    assert_equal [manual.id], q.call.rows.sole[:targets].map(&:id)
    assert q.call.rows.sole[:operational].any? { |i| i[:kind] == 'failed_attempt' && i[:statement_id] == @statement.id }
    assert_equal 1, q.call(review_filter: 'failed').total_events
    assert_equal 0, q.call(odd_only: '1').total_events
    assert_equal 'updated', @statement.reload.status
    assert manual.reload.manual?
  end

  test 'changed-content and ordinary missing filters do not depend on an odd-one-out finding' do
    @statement.update_columns(status: 'updated')
    q = EventReviews::IndexQuery.new(website: @site, property_id: @date_property.id, review_filter: 'changed').call
    assert_equal [@statement.id], q.rows.sole[:changes].map(&:id)
    assert_empty q.rows.sole[:oddities]
    @statement.update_columns(status: 'missing', cache: '[]')
    assert_equal 1, EventReviews::IndexQuery.new(website: @site, property_id: @date_property.id, review_filter: 'missing').call.total_events
    assert_empty EventReviews::IndexQuery.new(website: @site, property_id: @date_property.id, odd_only: '1').call.rows
  end
end
