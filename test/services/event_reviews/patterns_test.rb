require 'test_helper'

class EventReviews::PatternsTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup { build_review_site }

  test 'repeated plausible titles are systemic prompts and failed latest attempts are excluded' do
    rows = count_rows([1, 1, 1, 1, 1]).map do |dates|
      title = dates.webpage.statements.find_by!(source: @sources.fetch(@title_property))
      title.update_columns(cache: 'The publisher festival homepage')
      title
    end
    original_status = rows.first.status
    report = EventReviews::Patterns.call(rows)
    assert_equal 5, report[:cohorts].sole[:most_common_count]
    assert report[:findings].values.all?(&:empty?)
    assert_equal 'repeated_text', report[:observations].sole[:kind]
    assert_equal 5, report[:observations].sole[:event_count]
    rows.last.update_columns(fetch_provenance: { 'attempt' => { 'result' => 'failed' } })
    changed = EventReviews::Patterns.call(rows)
    assert_equal [4, 1], changed[:cohorts].sole.values_at(:measured, :excluded)
    assert_empty changed[:findings][rows.last.id]
    assert_equal original_status, rows.first.reload.status
  end

  test 'numeric price extremes and short descriptions are prompts without changing legitimate exceptions' do
    pages = count_rows([1, 1, 1, 1, 1, 1]).map(&:webpage)
    price = Property.create!(rdfs_class: @event_class, label: 'Price', uri: 'http://schema.org/price')
    description = Property.create!(rdfs_class: @event_class, label: 'Description', uri: 'http://schema.org/description')
    price_source = @site.sources.create!(property: price, selected: true, language: '', algorithm_value: 'xpath=//price')
    desc_source = @site.sources.create!(property: description, selected: true, language: 'fr', algorithm_value: 'xpath=//description')
    rows = pages.each_with_index.flat_map do |page, index|
      [page.statements.create!(source: price_source, selected_individual: true, cache: index == 5 ? '999' : '35', status: 'ok'),
        page.statements.create!(source: desc_source, selected_individual: true, cache: index == 5 ? 'A brief but legitimate listing.' : "Performance #{index}. " * 30, status: 'ok')]
    end
    original_status = rows.last.status
    report = EventReviews::Patterns.call(rows)
    assert report[:findings][rows[-2].id].any? { |reason| reason.include?('Extreme saved price') }
    assert_includes report[:findings][rows.last.id], 'Unusually short saved description'
    assert_equal 'A brief but legitimate listing.', rows.last.reload.cache
    assert_equal original_status, rows.last.status
  end

  test 'nested empty Event Type wrappers are absent while nonempty entity tuples remain one value' do
    source = @statement.source
    source.property.update!(label: 'Event type', value_datatype: 'xsd:anyURI')
    rows = count_rows([0, 0, 0, 0, 0])
    rows.each { |row| row.update_columns(cache: '[[]]', status: 'updated') }
    report = EventReviews::Patterns.call(rows, required: ->(_row) { false })
    assert_equal 0, EventReviews::Patterns.measure(rows.first)[:count]
    assert_equal 5, report[:cohorts].sole[:empty_event_count]
    assert_equal 'uniform_empty_optional', report[:observations].sole[:kind]
    assert_equal 5, report[:observations].sole[:event_count]
    assert report[:findings].values.all?(&:empty?)
    rows.first.update_columns(cache: '[[],["C3R NoEventTypeFound","EventType"]]')
    assert_equal 1, EventReviews::Patterns.measure(rows.first)[:count]
    assert_equal 4, EventReviews::Patterns.call(rows)[:cohorts].sole[:empty_event_count]
    assert_equal 'updated', rows.last.reload.status
  end

  def count_rows(counts)
    counts.each_with_index.map do |count, index|
      page = index.zero? ? @page : health_event(index + 1)
      row = page.statements.find_by!(source: @statement.source)
      row.update_columns(cache: Array.new(count) { |n| "2027-05-#{(n + 1).to_s.rjust(2, '0')}" }.to_json)
      row
    end
  end

  test 'finishing flags expose count spikes empties sample size and two-sigma evidence' do
    rows = count_rows([1, 1, 1, 2, 1, 1, 12, 0])
    rows[-2].update_columns(cache: Array.new(12, '2027-05-01T20:00:00-04:00').to_json)
    report = EventReviews::Patterns.call(rows)
    assert report[:findings][rows[-2].id].any? { |reason| reason.include?('Unusually many') }
    assert_equal 1, report[:findings][rows[-2].id].size
    assert_includes report[:details][rows[-2].id]['value_count'], 'Value count outside mean ± 2σ'
    assert report[:details][rows[-2].id]['value_count'].any? { |proof| proof.include?('robust upper fence') }
    assert_includes report[:details][rows[-2].id]['value_count'], 'Saved content length also exceeds the robust length boundary'
    assert_equal ['Empty saved value where comparable Events normally contain this Property'], report[:findings][rows.last.id]
    assert_empty report[:findings][rows.first.id]
    assert_equal 8, report[:cohorts].sole[:measured]
    assert report[:cohorts].sole[:statistics_available]
  end

  test 'uniform emptiness is a systemic warning not statistical evidence that a Source works' do
    rows = count_rows([0, 0, 0, 0, 0])
    cohort = EventReviews::Patterns.call(rows)[:cohorts].sole
    assert cohort[:systemic_empty]
    assert_equal 0, cohort[:sigma]
    assert_equal 0, cohort[:median]
  end

  test 'recorded failed extraction is never measured as an empty successful value' do
    @statement.update_columns(cache: '[]', status: 'missing', fetch_provenance: { 'result' => 'failed' })
    assert_nil EventReviews::Patterns.measure(@statement)
    report = EventReviews::Patterns.call([@statement])
    assert_equal 0, report[:cohorts].sole[:measured]
    refute report[:cohorts].sole[:systemic_empty]
  end

  test 'manual failures malformed values and languages never contaminate a normal Source distribution' do
    rows = count_rows([1, 1, 1, 1, 20])
    rows.last.update_columns(manual: true)
    rows[-2].update_columns(cache: '[bad JSON')
    rows[-3].update_columns(status: 'problem', cache: 'retained last good')
    report = EventReviews::Patterns.call(rows)
    assert_equal 2, report[:cohorts].sole[:measured]
    assert_equal 3, report[:cohorts].sole[:excluded]
    refute report[:cohorts].sole[:statistics_available]
    refute report[:findings].key?(rows.last.id)
    en = health_event(44, language: 'en').statements.find_by!(source: @statement.source)
    assert_equal %w[en fr], EventReviews::Patterns.call(rows + [en])[:cohorts].map { |item| item[:language] }.sort
  end

  test 'an entity wrapper is one extracted entry and length spikes are independently visible' do
    @location_property.update!(value_datatype: 'xsd:anyURI')
    location = @page.statements.find_by!(source: @sources.fetch(@location_property))
    assert_equal 1, EventReviews::Patterns.measure(location)[:count]
    rows = count_rows([1, 1, 1, 1, 1, 1])
    rows.last.update_columns(cache: 'A' * 5000)
    assert_includes EventReviews::Patterns.call(rows)[:findings][rows.last.id], 'Unusually long saved content'
  end
  test 'exclusions report each cause without counting a retained or unavailable result as empty' do
    rows = count_rows([1, 1, 1, 1, 1])
    rows[0].update_columns(manual: true)
    rows[1].update_columns(fetch_provenance: { 'attempt' => { 'result' => 'failed' } })
    rows[2].update_columns(cache: '{"broken":')
    report = EventReviews::Patterns.call(rows, available: ->(row) { row.id != rows[3].id })
    assert_equal({ manual: 1, failed_extraction: 1, malformed_structure: 1, unavailable_evidence: 1 }, report[:cohorts].sole[:exclusions])
    assert_equal [1, 4], report[:cohorts].sole.values_at(:measured, :excluded)
    assert_empty report[:observations]
    assert_empty report[:findings]
  end

end
