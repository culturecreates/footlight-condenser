require 'test_helper'

class EventReviews::IndexQueryTest < ActiveSupport::TestCase
  include EventReviewFixtures
  self.fixture_table_names = []
  setup { build_review_site }

  test 'reference cohort precedes search outlier filtering and pagination' do
    13.times do |index|
      page = index.zero? ? @page : health_event(index + 1)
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
end
