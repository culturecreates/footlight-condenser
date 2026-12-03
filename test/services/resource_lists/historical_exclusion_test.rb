# frozen_string_literal: true

require "test_helper"

class ResourceLists::HistoricalExclusionTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  def probe(status:, dates: [], past: false)
    ResourceLists::EventDatesProbe::Result.new(status: status, dates: dates,
      evidence: past ? { "past_event" => { "kind" => "site_past_event_marker" } } : {})
  end

  test "only a positive publisher marker plus past or empty Dates confirms a historical Event" do
    policy = ResourceLists::HistoricalExclusion
    today = Date.new(2026, 12, 3)
    assert policy.confirmed_past?(probe(status: "undated", past: true), today: today)
    assert policy.confirmed_past?(probe(status: "dated", dates: ["2026-11-01"], past: true), today: today)
    refute policy.confirmed_past?(probe(status: "undated", past: false), today: today)
    refute policy.confirmed_past?(probe(status: "dated", dates: ["2027-01-01"], past: true), today: today)
    refute policy.confirmed_past?(probe(status: "dated", dates: [], past: true), today: today)
    refute policy.confirmed_past?(probe(status: "unavailable", past: true), today: today)
    refute policy.confirmed_past?(probe(status: "dated", dates: ["not a date"], past: true), today: today)
  end

  test "historical archiving preserves Statements and RDF identity and keeps a reversible receipt" do
    site = Website.create!(name: "Past policy", seedurl: "past-policy", graph_name: "https://example.org/graph")
    klass = RdfsClass.find_or_create_by!(name: "Event")
    page = site.webpages.create!(url: "https://example.org/fr/event-old", language: "fr",
      rdfs_class: klass, rdf_uri: "footlight:past-policy_old")
    property = Property.create!(rdfs_class: klass, label: "Title", uri: "urn:historical:title")
    source = site.sources.create!(property: property, language: "fr", selected: true, algorithm_value: "manual=Old")
    statement = page.statements.create!(source: source, cache: "Old", selected_individual: true, status: "ok")
    digest = "trusted-config"
    when_checked = Time.zone.local(2026, 12, 3, 12)
    result = probe(status: "undated", past: true)
    assert_difference("ResourceListExclusion.count", 1) do
      ResourceLists::HistoricalExclusion.archive!(website: site, url: page.url, language: "fr",
        digest: digest, probe: result, at: when_checked)
    end
    assert page.reload.archive_date < when_checked
    assert_equal "footlight:past-policy_old", page.rdf_uri
    assert_equal "Old", statement.reload.cache
    receipt = site.resource_list_exclusions.find_by!(url: page.url)
    assert receipt.current?(digest, at: when_checked)
    assert_equal "past_event", receipt.reason
    assert_equal when_checked + 7.days, receipt.retry_at
    refute receipt.current?("another-config", at: when_checked)

    assert_raises(ArgumentError) do
      ResourceLists::HistoricalExclusion.archive!(website: site, url: page.url, language: "fr",
        digest: digest, probe: probe(status: "undated"), at: when_checked)
    end
  end
end
