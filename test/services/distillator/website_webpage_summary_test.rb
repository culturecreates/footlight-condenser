require "test_helper"

class Distillator::WebsiteWebpageSummaryTest < ActiveSupport::TestCase
  test "summarizes webpage totals kinds classes and publishability per website" do
    website_a = build_website("summary-a")
    website_b = build_website("summary-b")

    resource_list_class = RdfsClass.create!(name: "ResourceList")
    web_page_class = RdfsClass.create!(name: "WebPage")
    unknown_class = RdfsClass.create!(name: "Thingish")

    publishable_event = create_webpage(website_a, suffix: "event-publishable", url: "https://example.org/events/1", rdf_uri: "rdf:summary:event:1", rdfs_class: rdfs_classes(:one))
    create_publishable_statements_for(publishable_event)

    create_webpage(website_a, suffix: "event-blocked", url: "https://example.org/events/2", rdf_uri: "rdf:summary:event:2", rdfs_class: rdfs_classes(:one))
    create_webpage(website_a, suffix: "person", url: "footlight:summary:person", rdf_uri: "rdf:summary:person", rdfs_class: rdfs_classes(:person))
    create_webpage(website_a, suffix: "place", url: "footlight:summary:place", rdf_uri: "rdf:summary:place", rdfs_class: rdfs_classes(:place))
    create_webpage(website_a, suffix: "resource-list", url: "https://example.org/resources", rdf_uri: "rdf:summary:resources", rdfs_class: resource_list_class)
    create_webpage(website_a, suffix: "webpage", url: "https://example.org/page", rdf_uri: "rdf:summary:page", rdfs_class: web_page_class)
    create_webpage(website_a, suffix: "other", url: "footlight:summary:other", rdf_uri: "rdf:summary:other", rdfs_class: unknown_class)
    nil_class_page = create_webpage(website_a, suffix: "nil-class", url: "footlight:summary:nil", rdf_uri: "rdf:summary:nil", rdfs_class: rdfs_classes(:one))
    nil_class_page.update_column(:rdfs_class_id, nil)

    create_webpage(website_b, suffix: "website-b", url: "https://example.org/website-b", rdf_uri: "rdf:summary:website-b", rdfs_class: rdfs_classes(:place))

    summaries = Distillator::WebsiteWebpageSummary.for_websites([website_a.id, website_b.id])

    assert_equal 8, summaries.fetch(website_a.id)[:total]
    assert_equal 4, summaries.fetch(website_a.id)[:public_urls]
    assert_equal 4, summaries.fetch(website_a.id)[:internal_uris]
    assert_equal 2, summaries.fetch(website_a.id)[:by_class]["Event"]
    assert_equal 1, summaries.fetch(website_a.id)[:by_class]["Person"]
    assert_equal 1, summaries.fetch(website_a.id)[:by_class]["Place"]
    assert_equal 1, summaries.fetch(website_a.id)[:by_class]["ResourceList"]
    assert_equal 1, summaries.fetch(website_a.id)[:by_class]["WebPage"]
    assert_equal 2, summaries.fetch(website_a.id)[:by_class]["Other"]
    assert_equal 1, summaries.fetch(website_a.id)[:publishable]
    assert_equal 50.0, summaries.fetch(website_a.id)[:publishable_event_resource_percentage]
    assert_equal 7, summaries.fetch(website_a.id)[:not_publishable]

    assert_equal 1, summaries.fetch(website_b.id)[:total]
    assert_equal 0, summaries.fetch(website_b.id)[:by_class]["Event"]
    assert_equal 0, summaries.fetch(website_b.id)[:publishable]
    assert_nil summaries.fetch(website_b.id)[:publishable_event_resource_percentage]
    assert_equal 1, summaries.fetch(website_b.id)[:not_publishable]
  end

  test "operational summaries exclude only archived Event pages while full inventories remain unchanged" do
    website = build_website("summary-archive-horizon")
    event_class = rdfs_classes(:one)
    current = create_webpage(website, suffix: "current", url: "https://example.org/current",
      rdf_uri: "urn:summary:current", rdfs_class: event_class)
    old_public = create_webpage(website, suffix: "old-public", url: "https://example.org/old",
      rdf_uri: "urn:summary:old-public", rdfs_class: event_class)
    old_internal = create_webpage(website, suffix: "old-internal", url: "urn:summary:old",
      rdf_uri: "urn:summary:old-internal", rdfs_class: event_class)
    old_place = create_webpage(website, suffix: "old-place", url: "urn:summary:place",
      rdf_uri: "urn:summary:place", rdfs_class: rdfs_classes(:place))
    resource_list = RdfsClass.find_or_create_by!(name: "ResourceList")
    create_webpage(website, suffix: "list", url: "https://example.org/list",
      rdf_uri: "urn:summary:list", rdfs_class: resource_list)

    create_publishable_statements_for(current)
    create_publishable_statements_for(old_public)
    current.update_column(:archive_date, 3.days.from_now)
    [old_public, old_internal, old_place].each { |page| page.update_column(:archive_date, 3.days.ago) }

    raw = Distillator::WebsiteWebpageSummary.for_websites([website.id]).fetch(website.id)
    active = Distillator::WebsiteWebpageSummary.for_websites([website.id], exclude_old_events: true).fetch(website.id)

    assert_equal 5, raw[:total]
    assert_equal 3, active[:total]
    assert_equal 3, raw[:by_class]["Event"]
    assert_equal 1, active[:by_class]["Event"]
    assert_equal 1, active[:by_class]["Place"], "Old non-Event records stay operational"
    assert_equal 1, active[:by_class]["ResourceList"]
    assert_equal [3, 2], [raw[:public_urls], active[:public_urls]]
    assert_equal [2, 1], [raw[:internal_uris], active[:internal_uris]]
    assert_equal [2, 1], [raw[:publishable], active[:publishable]]
    assert_equal [3, 2], [raw[:not_publishable], active[:not_publishable]]
  end

  test "language coverage uses each website's event languages and counts each resource once" do
    website = build_website("summary-languages")
    event_class = rdfs_classes(:one)
    %w[en fr es].each do |language|
      website.webpages.create!(url: "https://example.org/#{language}/first", rdf_uri: "urn:shared-event",
        language: language, rdfs_class: event_class)
    end
    website.webpages.create!(url: "https://example.org/en/duplicate", rdf_uri: "urn:shared-event",
      language: "en", rdfs_class: event_class)
    website.webpages.create!(url: "https://example.org/en/second", rdf_uri: "urn:second-event",
      language: "en", rdfs_class: event_class)
    other_website = build_website("summary-other")
    page = other_website.webpages.create!(url: "https://other.example.org/event", rdf_uri: "urn:shared-event",
      language: "en", rdfs_class: event_class)
    create_publishable_statements_for(page)

    summaries = Distillator::WebsiteWebpageSummary.for_websites([website.id, other_website.id])
    summary = summaries.fetch(website.id)
    assert_equal %w[en es fr], summary[:event_languages]
    assert_equal 2, summary[:event_resources]
    assert_equal 1, summary[:fully_localized_event_resources]
    assert_equal 0, summary[:publishable_event_resources]
    assert_equal 1, summaries.fetch(other_website.id)[:publishable_event_resources]
    assert_nil summaries.fetch(other_website.id)[:fully_localized_event_resources]
  end

  test "an unselected value cannot complete an event and conflicting selected values do not resolve it" do
    website = build_website("summary-selection")
    first = website.webpages.create!(url: "https://example.org/primary", rdf_uri: "urn:selection", language: "en", rdfs_class: rdfs_classes(:one))
    second = website.webpages.create!(url: "https://example.org/translation", rdf_uri: first.rdf_uri, language: "fr", rdfs_class: first.rdfs_class)
    create_publishable_statements_for(first)
    title = first.statements.joins(source: :property).find_by!(properties: { label: "Title" })
    title.update_column(:selected_individual, false)
    counts = -> { Distillator::WebsiteWebpageSummary.for_websites([website.id]).fetch(website.id) }
    assert_equal 0, counts.call[:publishable_event_resources]
    assert_equal 1, counts.call[:publishable]

    first.statements.find(title.id).update_column(:selected_individual, true)
    duplicate = second.statements.create!(source: title.source, cache: "Other title", status: "ok", selected_individual: true)
    assert_equal 0, counts.call[:publishable_event_resources]
    duplicate.update_column(:selected_individual, false)
    assert_equal 1, counts.call[:publishable_event_resources]
  end

  private

  def build_website(seedurl)
    Website.create!(
      name: "Summary #{seedurl}",
      seedurl: seedurl,
      graph_name: "https://example.org/#{seedurl}",
      default_language: "en"
    )
  end

  def create_webpage(website, suffix:, url:, rdf_uri:, rdfs_class:)
    Webpage.create!(
      url: "#{url}-#{suffix}",
      language: "en",
      rdf_uri: rdf_uri,
      rdfs_class: rdfs_class,
      website: website
    )
  end

  def create_publishable_statements_for(webpage)
    [
      [properties(:four), "Publishable title"],
      [properties(:location), '[["Salle","uri:place"]]'],
      [properties(:six), '["2026-06-01T20:00:00-04:00"]']
    ].each do |property, cache|
      source = Source.create!(
        website: webpage.website,
        property: property,
        language: "en",
        selected: true,
        algorithm_value: "summary-test"
      )

      Statement.create!(
        webpage: webpage,
        source: source,
        cache: cache,
        status: "ok",
        selected_individual: true
      )
      Statement.where(webpage: webpage, source: source).update_all(status: "ok")
    end
  end
end
