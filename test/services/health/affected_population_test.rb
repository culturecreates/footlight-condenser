require "test_helper"

class Health::AffectedPopulationTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "pages enumerate the complete inspected affected Statement population without duplicates" do
    18.times { |n| health_event(n + 1).statements.update_all(cache_refreshed: 3.days.ago) }
    filters = { population: "source_update" }
    first = Health::AffectedPopulation.call(website: @site, filters: filters)
    second = Health::AffectedPopulation.call(website: @site, filters: filters.merge(population_page: "2"))
    assert_equal [54, 50, 2, true], first.values_at(:total, :page_size, :last_page, :complete_scope)
    assert_equal [50, 4], [first[:rows].size, second[:rows].size]
    assert_equal 54, (first[:rows] + second[:rows]).map { |row| row[:statement_id] }.uniq.size
    assessment = Health::Assessment.call(website: @site)
    assert_equal assessment.dig(:statement_findings, :source_update, :statements), first[:total]
    partial = Health::AffectedPopulation.call(website: @site, filters: filters, limit: 1)
    assert_equal [3, false], partial.values_at(:total, :complete_scope)
  end

  test "archive discrepancy populations distinguish a mixed identity from an exclusively outside identity" do
    first = health_event(1)
    mixed = health_event(2, language: "en", rdf_uri: first.rdf_uri)
    mixed.update_columns(archive_date: 1.day.ago)
    outside = health_event(3)
    outside.update_columns(archive_date: 1.day.ago)
    all = Health::AffectedPopulation.call(website: @site, filters: { population: "current_outside_horizon" })
    only = Health::AffectedPopulation.call(website: @site, filters: { population: "current_exclusively_outside_horizon" })
    assert_equal [2, 1], [all[:total], only[:total]]
    assert_equal [outside.id], only[:rows].first[:webpages].map { |page| page[:id] }
    assert_equal [first.id, mixed.id], all[:rows].first[:webpages].map { |page| page[:id] }
  end
end
