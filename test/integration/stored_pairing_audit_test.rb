# frozen_string_literal: true

require "test_helper"

class StoredPairingAuditTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []

  setup do
    @site = Website.create!(name: "Bilingual QA", seedurl: "paired-qa", graph_name: "https://example.org/graph", default_language: "en")
    @site.update!(resource_list_pairing_mode: "keyed")
    @event_class = RdfsClass.find_or_create_by!(name: "Event")
    @list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    @urls = { "en" => %w[https://example.org/en/b https://example.org/en/a],
      "fr" => %w[https://example.org/fr/a https://example.org/fr/b] }
    @rdf = { "en" => %w[urn:event:b urn:event:a], "fr" => %w[urn:event:a urn:event:b] }
    %w[en fr].each do |language|
      page = Webpage.create!(website: @site, rdfs_class: @list_class, language: language,
        url: "https://example.org/#{language}/calendar", rdf_uri: "urn:list:#{language}")
      [["Webpage URL List", @urls.fetch(language)], ["URI List", @rdf.fetch(language)]].each do |label, values|
        property = Property.create!(rdfs_class: @list_class, label: label, uri: "https://example.org/#{label.parameterize}")
        source = Source.create!(website: @site, property: property, selected: true, language: language, label: label)
        Statement.create!(webpage: page, source: source, status: "ok", selected_individual: true,
          cache: JSON.generate(values), cache_refreshed: Time.current)
      end
    end
  end

  test "Strict independently verifies both languages before Event Webpages exist" do
    @site.update!(pairing_verification_mode: "strict")
    property = Property.create!(rdfs_class: @event_class, label: "Dates", uri: "urn:strict:dates",
      value_datatype: "xsd:dateTime")
    %w[en fr].each do |language|
      Source.create!(website: @site, property: property, selected: true, language: language,
        algorithm_value: "xpath=//time/@datetime")
    end
    # Both language URL lists exist; no Event Webpages have yet been imported.
    assert_equal 0, @site.webpages.event_pages.count
    extractor = ->(url, _source) do
      date = url.end_with?("/a") ? "2027-05-12T20:00:00-04:00" : "2027-06-02T20:00:00-04:00"
      ResourceLists::SavedEventDates.parse(JSON.generate([date]))
    end
    success = ResourceLists::StrictPairingVerification.call(website: @site, extractor: extractor)
    assert_equal "verified", success.status
    assert_equal 2, success.rows.size
    assert_equal ["agree"], success.rows.map { |row| row[:status] }.uniq
    assert_equal 0, @site.webpages.event_pages.count

    mismatch = ->(url, source) do
      date = if url == "https://example.org/fr/b"
        "2027-06-03T20:00:00-04:00"
      else
        extractor.call(url, source)[:date_display]
      end
      ResourceLists::SavedEventDates.parse(JSON.generate([date]))
    end
    blocked = ResourceLists::StrictPairingVerification.call(website: @site, extractor: mismatch)
    assert_equal "blocked", blocked.status
    assert_equal 1, blocked.rows.count { |row| row[:status] == "residual_unique" }
    assert_equal "sole_remaining_keyed_candidate", blocked.rows.find { |row| row[:status] == "residual_unique" }[:pairing_basis]
    assert_equal 0, @site.webpages.event_pages.count

    # Matching calendar-day performance multisets corroborate pairing even
    # when timestamps differ. Both original observations remain available.
    same_days = ->(url, source) do
      raw = extractor.call(url, source)[:date_display]
      raw = "2027-06-02" if url == "https://example.org/fr/b"
      ResourceLists::SavedEventDates.parse(JSON.generate([raw]))
    end
    calendar = ResourceLists::StrictPairingVerification.call(website: @site, extractor: same_days)
    assert_equal "verified", calendar.status
    assert_equal 1, calendar.rows.count { |row| row[:status] == "calendar_agree" }
    difference = calendar.rows.find { |row| row[:status] == "calendar_agree" }
    assert_equal "calendar_dates", difference[:pairing_basis]
    assert_equal "time_disagreement", difference[:data_consistency]
    assert_equal ["2027-06-02T20:00:00-04:00"], difference.dig(:en, :dates)
    assert_equal ["2027-06-02"], difference.dig(:fr, :dates)

    # Multiple independently conflicting pair dates cannot be resolved by
    # elimination; no site-wide verification is issued.
    different_days = ->(url, source) do
      raw = extractor.call(url, source)[:date_display]
      raw = "2027-06-03" if url == "https://example.org/fr/b"
      raw = "2027-05-13" if url == "https://example.org/fr/a"
      ResourceLists::SavedEventDates.parse(JSON.generate([raw]))
    end
    ambiguous = ResourceLists::StrictPairingVerification.call(website: @site, extractor: different_days)
    assert_equal "blocked", ambiguous.status
    assert_equal 2, ambiguous.rows.count { |row| row[:status] == "disagree" }

    # Same-day evidence alone is insufficient when two possible counterparts
    # share the same schedule, even though URI keys are unique.
    duplicate_days = ->(url, _source) do
      value = url.include?("/en/") ? "2027-05-12T20:00:00-04:00" : "2027-05-12"
      ResourceLists::SavedEventDates.parse(JSON.generate([value]))
    end
    ambiguous_dates = ResourceLists::StrictPairingVerification.call(website: @site, extractor: duplicate_days)
    assert_equal "inconclusive", ambiguous_dates.status
    assert_equal 2, ambiguous_dates.rows.count { |row| row[:pairing_basis] == "ambiguous_calendar_dates" }

    missing = ->(url, source) { url.include?("/en/") ? nil : extractor.call(url, source) }
    inconclusive = ResourceLists::StrictPairingVerification.call(website: @site, extractor: missing)
    assert_equal "inconclusive", inconclusive.status
    assert_equal 0, @site.webpages.event_pages.count
  end

  test "a diagnostic verified run is not permission to import a bilingual inventory" do
    @site.update!(pairing_verification_mode: "strict")
    @site.webpages.each do |page|
      property = Property.create!(rdfs_class: @list_class, label: "RDF Class", uri: "urn:import:class:#{page.id}")
      source = Source.create!(website: @site, property: property, language: page.language, selected: true, algorithm_value: "manual=Event")
      Statement.create!(webpage: page, source: source, status: "ok", cache: "Event", selected_individual: true)
    end
    audit = ResourceLists::StoredPairingAudit.call(website: @site)
    digest = ResourceLists::StrictPairingVerification.snapshot_digest(website: @site, audit: audit, sources: [])
    run = PairingVerificationRun.create!(website: @site, status: "verified", snapshot_digest: digest,
      details: { list_ids: @site.webpages.pluck(:id) })
    assert_no_difference("Webpage.count") do
      assert_raises(AddWebpagesJob::InvalidResourceListError) do
        AddWebpagesJob.perform_now(@site.webpages.first.id, selected_only: true, refresh_new: false,
          verified_pairing_run_id: run.id)
      end
    end
  end

  test "Strict snapshot changes with library configuration and invalid list approval" do
    audit = ResourceLists::StoredPairingAudit.call(website: @site)
    before = ResourceLists::StrictPairingVerification.snapshot_digest(website: @site, audit: audit, sources: [])
    DslLibraryEntry.create!(name: "PAIRING_SNAPSHOT_TEST", body: "xpath=//time/@datetime")
    after = ResourceLists::StrictPairingVerification.snapshot_digest(website: @site, audit: audit, sources: [])
    assert_not_equal before, after
    Statement.joins(source: :property).where(webpage_id: @site.webpages.select(:id), properties: { label: "URI List" }).first.update!(status: "problem")
    invalid = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_not_equal after, ResourceLists::StrictPairingVerification.snapshot_digest(website: @site, audit: invalid, sources: [])
  end

  test "Strict operator mode is saved and a QA verification job is queued" do
    @site.update!(pairing_verification_mode: "strict")
    get check_pairing_website_path(@site)
    assert_response :success
    assert_select "#pairing-verification-mode", text: /Strict/
    assert_select "form[action='#{run_strict_pairing_website_path(@site)}']"

    original_adapter = ActiveJob::Base.queue_adapter
    begin
      ActiveJob::Base.queue_adapter = :test
      assert_enqueued_with(job: StrictPairingVerificationJob, args: [@site.id]) do
        post run_strict_pairing_website_path(@site)
      end
    ensure
      ActiveJob::Base.queue_adapter = original_adapter
    end
    assert_response :see_other
    assert_equal "strict", @site.reload.pairing_verification_mode
  end

  test "expired list evidence is not displayed as current even with an unchanged digest" do
    audit = ResourceLists::StoredPairingAudit.call(website: @site)
    run = PairingVerificationRun.create!(website: @site, status: "verified",
      snapshot_digest: ResourceLists::StrictPairingVerification.current_digest(@site, audit: audit))
    assert ResourceLists::StrictPairingVerification.current?(run: run, website: @site, audit: audit)
    travel 49.hours do
      refute ResourceLists::StrictPairingVerification.current?(run: run, website: @site, audit: audit)
    end
    assert_equal "verified", run.reload.status, "historical evidence is preserved"
  end

  test "before AddWebpages: both URL lists render and no title or event records are needed" do
    assert_equal 0, @site.webpages.event_pages.count
    assert_no_difference ["Website.count", "Webpage.count", "Statement.count", "Source.count"] do
      result = ResourceLists::StoredPairingAudit.call(website: @site)
      assert_equal "ready_for_visual_check", result.status
      assert_equal %w[b a], result.natural.rows.map { |r| r[:en].first[:url].split("/").last }
      assert_equal %w[a b], result.natural.rows.map { |r| r[:fr].first[:url].split("/").last }
      assert_equal ["urn:event:a", "urn:event:b"], result.keyed.rows.map { |r| r[:key] }
      assert_nil result.natural.rows.first[:en].first.dig(:metadata, :title)
      refute result.natural.import_authorized
      refute result.keyed.import_authorized
      get check_pairing_website_path(@site)
      assert_response :success
      assert_select "#check-pairing-natural td", text: /https:\/\/example.org\/en\/b/
      assert_select "#check-pairing-keyed", count: 1
      assert_select "#check-pairing-keyed .pairing-review-row", count: 2
      assert_select "#check-pairing-keyed .pairing-review-detail-row[hidden]", count: 2
      assert_select "#check-pairing-keyed button[data-website-details][aria-expanded=false]", count: 2
      assert_select "#check-pairing-keyed[open]", count: 1
      assert_select "#check-pairing-natural:not([open])", count: 1
      assert_select "#pairing-source-details:not([open])", count: 1
      assert_select "#pairing-import-manifest details:not([open])", count: 1
    end
  end

  test "after AddWebpages: existing titles and RDF identifiers appear without shifting the URL comparison" do
    title_property = Property.create!(rdfs_class: @event_class, label: "Title", uri: "https://schema.org/name")
    title_source = Source.create!(website: @site, property: title_property, selected: true, language: "en")
    page = Webpage.create!(website: @site, rdfs_class: @event_class, language: "en",
      url: @urls.fetch("en").last, rdf_uri: "urn:event:a")
    Statement.create!(webpage: page, source: title_source, status: "ok", selected_individual: true,
      cache: "An English event", cache_refreshed: Time.current)
    assert_no_difference ["Website.count", "Webpage.count", "Statement.count"] do
      result = ResourceLists::StoredPairingAudit.call(website: @site)
      row = result.keyed.rows.find { |r| r[:key] == "urn:event:a" }
      assert_equal "An English event", row[:en].first.dig(:metadata, :title)
      assert_equal "urn:event:a", row[:en].first.dig(:metadata, :rdf_uri)
      assert_nil row[:fr].first.dig(:metadata, :title)
      assert_equal 2, result.natural.rows.size
      get check_pairing_website_path(@site)
      assert_response :success
      assert_select "strong", text: "An English event"
      assert_select "#check-pairing-keyed section[aria-label='EN pairing evidence'] dd code", text: "urn:event:a"
    end
  end

  test "keyed correspondence remains valid while contradictory natural proposals are flagged" do
    %w[en fr].each do |language|
      @urls.fetch(language).zip(@rdf.fetch(language)).each do |url, rdf_uri|
        Webpage.create!(website: @site, rdfs_class: @event_class, language: language, url: url, rdf_uri: rdf_uri)
      end
    end
    before = [Webpage.count, Statement.count, Source.count, PairingReviewDecision.count]
    get check_pairing_website_path(@site)
    assert_response :success
    assert_select "#check-pairing-keyed .pairing-review-row[data-review-flagged='false']", count: 2
    assert_select "#check-pairing-natural .pairing-review-row[data-review-flagged='true']", count: 2
    assert_select "#check-pairing-natural .pairing-review-detail-row", text: /existing.identity.conflict/i
    assert_select "#check-pairing-natural .pairing-review-row .pairing-review-flag", count: 2
    assert_match(/2 of 2 comparable positions have different stored RDF URIs/, response.body)
    assert_equal before, [Webpage.count, Statement.count, Source.count, PairingReviewDecision.count]
  end

  test "observed XPath order remains distinct from DSL-reordered URL list and does not write on audit GET" do
    now = Time.current
    %w[en fr].each do |lang|
      page = @site.webpages.find_by!(language: lang, rdfs_class: @list_class)
      statement = Statement.joins(source: :property).find_by!(
        webpage_id: page.id, properties: { label: "Webpage URL List" })
      # Native HTML order is deliberately different from the saved DSL output.
      observed = lang == "en" ? %w[/en/a /en/b] : %w[/fr/b /fr/a]
      statement.update!(cache_refreshed: now, fetch_provenance: {
        "saved" => { "recorded_at" => now.utc.iso8601(6) },
        "raw_url_order" => { "version" => 2, "observations" => [
          { "page_url" => page.url, "xpath" => "//a/@href",
            "urls" => observed.map { |href| "https://example.org#{href}" } } ] }
      })
    end

    before = [Website.count, Webpage.count, Statement.count, PairingReviewDecision.count]
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_equal %w[a b], result.observed.rows.map { |r| r[:en].first[:url].split("/").last }
    assert_equal %w[b a], result.observed.rows.map { |r| r[:fr].first[:url].split("/").last }
    assert_equal %w[b a], result.natural.rows.map { |r| r[:en].first[:url].split("/").last }
    get check_pairing_website_path(@site)
    assert_response :success
    assert_select "#check-pairing-observed .pairing-review-row", count: 2
    assert_select "#check-pairing-observed .pairing-review-operation", count: 0
    assert_select "#check-pairing-natural .pairing-review-row", count: 2
    assert_equal before, [Website.count, Webpage.count, Statement.count, PairingReviewDecision.count]
  end

  test "native-order view unavailable if one source lacks evidence or source snapshot is stale" do
    assert_nil ResourceLists::StoredPairingAudit.call(website: @site).observed
    page = @site.webpages.find_by!(language: "en", rdfs_class: @list_class)
    statement = Statement.joins(source: :property).find_by!(
      webpage_id: page.id, properties: { label: "Webpage URL List" })
    now = Time.current
    statement.update!(cache_refreshed: now, fetch_provenance: {
      "saved" => { "recorded_at" => now.utc.iso8601(6) },
      "raw_url_order" => { "version" => 2, "observations" => [
        { "page_url" => page.url, "xpath" => "//a/@href",
          "urls" => ["https://example.org/en/b"] } ] }
    })
    audit = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_nil audit.observed
    assert audit.warnings.any? { |message| message.include?("Original website order") }
    get check_pairing_website_path(@site)
    assert_response :success
    assert_select "#check-pairing-observed", count: 0
    assert_select "#check-pairing-keyed", count: 1
  end

  test "unselected or missing URI List yields natural-only comparison, never inferred key pairing" do
    Statement.joins(source: :property).where(properties: { label: "URI List" }).each do |row|
      row.update!(selected_individual: false)
    end
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_nil result.keyed
    assert_equal "ready_for_visual_check", result.status
    assert_equal 2, result.natural.rows.size
  end

  test "foreign site's same event URL must not enrich this site's audit" do
    foreign = Website.create!(name: "Different QA", seedurl: "foreign-qa", graph_name: "https://example.org/other", default_language: "fr")
    Webpage.create!(website: foreign, rdfs_class: @event_class, language: "en",
      url: @urls["en"].first, rdf_uri: "urn:foreign")
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_nil result.natural.rows.first[:en].first.dig(:metadata, :rdf_uri)
  end

  test "missing a language fails visibly rather than presenting a complete audit" do
    @site.webpages.where(language: "fr", rdfs_class: @list_class).destroy_all
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_equal "missing_language", result.status
    assert_nil result.natural
  end

  test "malformed optional URI List must not suppress usable URL-only comparison" do
    uri = Statement.joins(source: :property).where(properties: { label: "URI List" }).first
    uri.update!(cache: "{broken")
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_equal "ready_for_visual_check", result.status
    assert_nil result.keyed
    assert_equal 2, result.natural.rows.size
    assert result.warnings.any? { |warning| warning.include?("Malformed URI List JSON") }
  end

  test "keyed comparison does not accept URI lists from different refresh epochs" do
    uri = Statement.joins(source: :property).where(properties: { label: "URI List" }).first
    uri.update!(cache_refreshed: 2.days.ago)
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_equal "ready_for_visual_check", result.status
    assert_nil result.keyed
    assert result.warnings.any? { |warning| warning.include?("not aligned") }
  end

  test "separate ResourceList definitions preserve their configured order rather than guessing from URL numbers" do
    [10, 2].each do |number|
      page = Webpage.create!(website: @site, rdfs_class: @list_class, language: "en",
        url: "https://example.org/en/calendar?page=#{number}", rdf_uri: "urn:list:en:#{number}")
      property = Property.create!(rdfs_class: @list_class, label: "Webpage URL List", uri: "urn:test:list:#{number}")
      source = Source.create!(website: @site, property: property, selected: true, language: "en")
      Statement.create!(webpage: page, source: source, status: "ok", selected_individual: true,
        cache: JSON.generate(["https://example.org/en/page-#{number}"]), cache_refreshed: Time.current)
    end
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_equal %w[b a page-10 page-2],
      result.natural.rows.map { |row| row[:en].first[:url].split("/").last }
    assert result.warnings.any? { |w| w.include?("not verified live traversal") }
  end

  test "explicit data-only ResourceList is excluded from event pairing audit" do
    fr_page = @site.webpages.where(language: "fr", rdfs_class: @list_class).first
    property = Property.create!(rdfs_class: @list_class, label: "RDF Class", uri: "urn:test:rdf-class")
    source = Source.create!(website: @site, property: property, selected: true,
      algorithm_value: "manual=None", language: "fr")
    Statement.create!(webpage: fr_page, source: source, status: "ok",
      selected_individual: true, cache: "None")
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_equal "missing_language", result.status
    assert_equal ["en"], result.sources.map { |item| item[:language] }
  end

  test "path numbering does not reorder separately configured ResourceList definitions" do
    root = @site.webpages.where(language: "en", rdfs_class: @list_class).first
    root.update!(url: root.url + "/")
    [10, 2].each do |number|
      page = Webpage.create!(website: @site, rdfs_class: @list_class, language: "en",
        url: "https://example.org/en/calendar/page/#{number}/", rdf_uri: "urn:list:en:path:#{number}")
      property = Property.create!(rdfs_class: @list_class, label: "Webpage URL List", uri: "urn:test:path:#{number}")
      source = Source.create!(website: @site, property: property, selected: true, language: "en")
      Statement.create!(webpage: page, source: source, status: "ok", selected_individual: true,
        cache: JSON.generate(["https://example.org/en/path-#{number}"]), cache_refreshed: Time.current)
    end
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_equal %w[b a path-10 path-2], result.natural.rows.map { |row| row[:en].first[:url].split("/").last }
  end

  test "query numbering and filters do not reorder configured ResourceList definitions" do
    [10, 2].each do |number|
      page = Webpage.create!(website: @site, rdfs_class: @list_class, language: "en",
        url: "https://example.org/en/calendar?category=dance&page=#{number}", rdf_uri: "urn:list:filtered:#{number}")
      property = Property.create!(rdfs_class: @list_class, label: "Webpage URL List", uri: "urn:test:filtered:#{number}")
      source = Source.create!(website: @site, property: property, selected: true, language: "en")
      Statement.create!(webpage: page, source: source, status: "ok", selected_individual: true,
        cache: JSON.generate(["https://example.org/en/filtered-#{number}"]), cache_refreshed: Time.current)
    end
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    assert_equal %w[b a filtered-10 filtered-2], result.natural.rows.map { |row| row[:en].first[:url].split("/").last }
  end

  test "missing paired refresh timestamps disables keys while preserving URL-only comparison" do
    ["URI List", "Webpage URL List"].each do |label|
      row = Statement.joins(source: :property).where(properties: { label: label }).first
      row.update!(cache_refreshed: nil)
      result = ResourceLists::StoredPairingAudit.call(website: @site)
      assert_equal "ready_for_visual_check", result.status
      assert_nil result.keyed
      assert_equal 2, result.natural.rows.size
      assert result.warnings.any? { |warning| warning.include?("need refresh timestamps") }
      refute result.natural.import_authorized
    end
  end

  test "two stored bilingual identities agreeing with each other are not pairing conflicts when candidate URI differs" do
    preserved = "http://kg.footlight.io/resource/paired-qa_existing-stable-id"
    en_url = @urls.fetch("en").first
    fr_url = @urls.fetch("fr").last
    [ ["en", en_url], ["fr", fr_url] ].each do |language, url|
      Webpage.create!(website: @site, rdfs_class: @event_class,
        language: language, url: url, rdf_uri: preserved)
    end

    audit = ResourceLists::StoredPairingAudit.call(website: @site)
    row = audit.keyed.rows.find { |record| record[:key] == "urn:event:b" }
    assert_equal "candidate_pair", row[:status]
    assert_match(/preserved RDF identity/, row[:identity_note])
    assert audit.warnings.any? { |warning| warning.include?("preserve authoritative identities") }
    table = ResourceLists::PairingAuditTable.call(comparison: audit.keyed)
    assert_equal 0, table.issue_counts.fetch("needs_review")
    assert_equal 0, table.issue_counts.fetch("identity_conflicts")

    get check_pairing_website_path(@site)
    assert_response :success
    assert_select "#check-pairing-keyed", text: /Identity preservation/
    assert_match(/proposed-minting mismatch/, response.body)
    assert_equal preserved, @site.webpages.event_pages.find_by!(url: en_url).rdf_uri
    assert_equal preserved, @site.webpages.event_pages.find_by!(url: fr_url).rdf_uri
    assert_select "#pairing-import-manifest", text: /Import authorized: No/
  end

  test "saved French dates are shared to the paired English view without changing statements" do
    preserved = "urn:shared:bilingual-event"
    en_url, fr_url = @urls["en"].first, @urls["fr"].last
    en_page = Webpage.create!(website: @site, rdfs_class: @event_class, language: "en", url: en_url, rdf_uri: preserved)
    fr_page = Webpage.create!(website: @site, rdfs_class: @event_class, language: "fr", url: fr_url, rdf_uri: preserved)
    prop = Property.create!(rdfs_class: @event_class, label: "Dates", uri: "urn:test:bilingual-dates")
    fr_source = Source.create!(website: @site, property: prop, language: "fr", selected: true)
    stmt = Statement.create!(webpage: fr_page, source: fr_source, status: "updated", selected_individual: true,
      cache: '["2027-05-12T20:00:00-04:00","2027-05-13T20:00:00-04:00"]', cache_refreshed: Time.current)

    audit = ResourceLists::StoredPairingAudit.call(website: @site)
    pair = audit.keyed.rows.find { |row| row[:key] == "urn:event:b" }
    assert_equal "shared_from_fr", pair[:en].first.dig(:metadata, :date_provenance)
    assert_equal "direct", pair[:fr].first.dig(:metadata, :date_provenance)
    assert_equal pair[:fr].first.dig(:metadata, :date_sort), pair[:en].first.dig(:metadata, :date_sort)
    assert_equal 2, pair[:en].first.dig(:metadata, :date_count)
    assert_equal stmt.id, pair[:en].first.dig(:metadata, :date_statement_id)
    assert_equal stmt.id, pair[:fr].first.dig(:metadata, :date_statement_id)
    assert_equal fr_source.id, pair[:en].first.dig(:metadata, :date_source_id)
    assert_equal fr_page.id, pair[:en].first.dig(:metadata, :date_webpage_id)
    assert_equal fr_url, pair[:en].first.dig(:metadata, :date_statement_page_url)
    assert_equal 0, en_page.statements.count
    assert_equal stmt.cache, stmt.reload.cache

    get check_pairing_website_path(@site)
    assert_response :success
    assert_select "#check-pairing-keyed", text: /Shares the FR event date through the existing RDF identity/
    assert_select "#check-pairing-keyed", text: /not independently extracted from this EN page/
    assert_select "#check-pairing-keyed a[href='#{statement_path(stmt)}']", minimum: 1
    assert_select "#check-pairing-keyed a[href='#{webpage_path(fr_page)}']", minimum: 1
    assert_select "#check-pairing-keyed a[href='#{source_path(fr_source)}']", minimum: 1
    assert_select "#check-pairing-keyed a[href='#{fr_url}']", minimum: 1
    assert_select "#check-pairing-keyed", text: /Statement owner; DSL may have fetched a different document/
  end

  test "independent date action compares targeted English DSL without changing stored Statements" do
    en_url, fr_url = @urls["en"].first, @urls["fr"].last
    en_page = Webpage.create!(website: @site, rdfs_class: @event_class, language: "en", url: en_url, rdf_uri: "urn:shared:verification")
    fr_page = Webpage.create!(website: @site, rdfs_class: @event_class, language: "fr", url: fr_url, rdf_uri: "urn:shared:verification")
    prop = Property.create!(rdfs_class: @event_class, label: "Dates", uri: "urn:check:dates", value_datatype: "xsd:dateTime")
    fr_source = Source.create!(website: @site, property: prop, language: "fr", selected: true, algorithm_value: "xpath=//time/@datetime")
    en_source = Source.create!(website: @site, property: prop, language: "en", selected: true, algorithm_value: "xpath=//time/@datetime")
    saved = Statement.create!(webpage: fr_page, source: fr_source, status: "updated", selected_individual: true,
      cache: '["2027-05-12T20:00:00-04:00"]', cache_refreshed: Time.current)
    before = [Statement.count, Source.count, Webpage.count, saved.reload.cache]

    extraction = mock("ephemeral date DSL")
    StatementsHelper.expects(:build_refresh_proxy).with(cookies: {}).returns(extraction)
    extraction.expects(:run_dsl).with(has_entries(url: en_url, language: "en", algorithm: en_source.algorithm_value))
      .returns(["2027-05-12T20:00:00-04:00"])
    extraction.expects(:format_datatype).returns(["2027-05-12T20:00:00-04:00"])
    post verify_pairing_date_website_path(@site), params: { event_url: en_url, language: "en" }
    assert_response :success
    assert_select "#pairing-independent-date-result", text: /Independent EN date extraction.*Agree/m
    assert_select "#pairing-independent-date-result a[href='#{statement_path(saved)}']"
    assert_equal before, [Statement.count, Source.count, Webpage.count, saved.reload.cache]
    assert_equal 0, en_page.statements.count
  end

  test "independent date extraction reports disagreement without changing pairing identity" do
    en_url, fr_url = @urls["en"].first, @urls["fr"].last
    en_page = Webpage.create!(website: @site, rdfs_class: @event_class, language: "en", url: en_url, rdf_uri: "urn:shared:verification-disagree")
    fr_page = Webpage.create!(website: @site, rdfs_class: @event_class, language: "fr", url: fr_url, rdf_uri: "urn:shared:verification-disagree")
    prop = Property.create!(rdfs_class: @event_class, label: "Dates", uri: "urn:check:dates-disagree", value_datatype: "xsd:dateTime")
    fr_source = Source.create!(website: @site, property: prop, language: "fr", selected: true, algorithm_value: "xpath=//time/@datetime")
    en_source = Source.create!(website: @site, property: prop, language: "en", selected: true, algorithm_value: "xpath=//time/@datetime")
    Statement.create!(webpage: fr_page, source: fr_source, status: "ok", selected_individual: true,
      cache: '["2027-05-12T20:00:00-04:00"]', cache_refreshed: Time.current)
    extraction = mock("ephemeral date DSL")
    StatementsHelper.expects(:build_refresh_proxy).with(cookies: {}).returns(extraction)
    extraction.expects(:run_dsl).returns(["2027-05-13T20:00:00-04:00"])
    extraction.expects(:format_datatype).returns(["2027-05-13T20:00:00-04:00"])
    post verify_pairing_date_website_path(@site), params: { event_url: en_url, language: "en" }
    assert_response :success
    assert_select "#pairing-independent-date-result", text: /Disagree/
    assert_equal "urn:shared:verification-disagree", en_page.reload.rdf_uri
    assert_equal "urn:shared:verification-disagree", fr_page.reload.rdf_uri
    assert_equal 0, en_page.statements.count
  end

  test "independent date check requires a configured target-language Source, never executes FR DSL for EN" do
    en_url, fr_url = @urls["en"].first, @urls["fr"].last
    Webpage.create!(website: @site, rdfs_class: @event_class, language: "en", url: en_url, rdf_uri: "urn:shared:missing-en-dates")
    fr_page = Webpage.create!(website: @site, rdfs_class: @event_class, language: "fr", url: fr_url, rdf_uri: "urn:shared:missing-en-dates")
    prop = Property.create!(rdfs_class: @event_class, label: "Dates", uri: "urn:check:no-en")
    source = Source.create!(website: @site, property: prop, language: "fr", selected: true, algorithm_value: "ruby=raise 'Must not run'")
    Statement.create!(webpage: fr_page, source: source, status: "ok", selected_individual: true,
      cache: '["2027-05-12"]')
    StatementsHelper.expects(:build_refresh_proxy).never
    post verify_pairing_date_website_path(@site), params: { event_url: en_url, language: "en" }
    assert_response :see_other
    assert_match(/Date verification unavailable/, flash[:alert])
  end

  test "different saved EN FR dates on the same identity remain direct and visibly disagree" do
    en_url, fr_url = @urls["en"].first, @urls["fr"].last
    %w[en fr].zip([en_url, fr_url]).each do |lang, url|
      page = Webpage.create!(website: @site, rdfs_class: @event_class, language: lang,
        url: url, rdf_uri: "urn:shared:disputed-event")
      prop = Property.create!(rdfs_class: @event_class, label: "Dates", uri: "urn:test:dates:#{lang}")
      src = Source.create!(website: @site, property: prop, language: lang, selected: true)
      Statement.create!(webpage: page, source: src, status: "ok", selected_individual: true,
        cache: lang == "en" ? '["2027-03-01"]' : '["2027-03-02"]', cache_refreshed: Time.current)
    end
    audit = ResourceLists::StoredPairingAudit.call(website: @site)
    pair = audit.keyed.rows.find { |row| row[:key] == "urn:event:b" }
    assert pair[:en].first.dig(:metadata, :date_conflict)
    assert pair[:fr].first.dig(:metadata, :date_conflict)
    assert_equal "2027-03-01", pair[:en].first.dig(:metadata, :date_display)
    assert_equal "2027-03-02", pair[:fr].first.dig(:metadata, :date_display)
    assert audit.warnings.any? { |warning| warning.include?("Different saved EN/FR Dates") }
  end

  test "an existing RDF owner remains authoritative when its proposed key changes" do
    page = Webpage.create!(website: @site, rdfs_class: @event_class, language: "en",
      url: @urls.fetch("en").last, rdf_uri: "urn:unexpected:identity")
    result = ResourceLists::StoredPairingAudit.call(website: @site)
    row = result.keyed.rows.find { |entry| entry[:key] == "urn:event:a" }
    assert_equal "candidate_pair", row[:status]
    assert_match(/preserved RDF identity/, row[:identity_note])
    assert_equal "urn:unexpected:identity", page.reload.rdf_uri
    assert result.warnings.any? { |message| message.include?("preserve authoritative identities") }
  end
  test "audit UI filters, pages and exports without changing event identity" do
    source = Statement.joins(source: :property)
      .where(properties: { label: "Webpage URL List" }, webpage_id: @site.webpages.where(language: "en").select(:id)).first
    originals = @site.webpages.event_pages.count
    urls = (1..110).map { |n| "https://example.org/en/event-#{n}" }
    source.update!(cache: JSON.generate(urls))
    response_snapshot = [source.reload.cache, source.cache_refreshed]
    get check_pairing_website_path(@site), params: { q: "event-10", status_filter: "all" }
    assert_response :success
    assert_select "input[name=q][value='event-10']"
    assert_select "#check-pairing-natural tbody tr.pairing-review-row", minimum: 1
    assert_select "#check-pairing-natural tbody tr.pairing-review-row", maximum: 50

    get check_pairing_website_path(@site), params: { page: 2 }
    assert_response :success
    assert_select "#check-pairing-natural tbody tr.pairing-review-row", count: 50

    get check_pairing_website_path(@site, format: :csv),
      params: { mode: "natural", status_filter: "missing" }
    assert_response :success
    assert_match "text/csv", response.media_type
    assert_equal ResourceLists::PairingAuditTable::CSV_HEADER, CSV.parse(response.body.delete_prefix("\uFEFF")).first
    assert_equal originals, @site.webpages.event_pages.count
    assert_equal response_snapshot, [source.reload.cache, source.cache_refreshed]
  end

  test "compact pairing rows retain the review operation and evidence in one expandable panel" do
    get check_pairing_website_path(@site)
    assert_response :success
    assert_select "#check-pairing-keyed[open] .pairing-review-row", count: 2
    assert_select "#check-pairing-keyed .pairing-review-detail-row", count: 2
    assert_select "#check-pairing-keyed .pairing-review-row details", count: 0
    assert_select "#check-pairing-keyed .pairing-review-row button[data-website-details]", count: 2
    assert_select "#check-pairing-keyed .pairing-review-detail-row form[action='#{review_pairing_website_path(@site)}']", count: 2
    assert_select "#check-pairing-keyed .pairing-review-detail-row input[name='inventory_digest']", count: 2
    assert_select "#check-pairing-keyed .pairing-review-detail-row code", minimum: 2
    assert_select "#check-pairing-natural:not([open])"
  end

  test "tight density preserves filter, pagination and row disclosure controls" do
    get check_pairing_website_path(@site), params: { density: "tight", q: "event", status_filter: "all" }
    assert_response :success
    assert_select ".pairing-review-page--tight", count: 1
    assert_select "#website-check-pairing[data-pairing-website-id='#{@site.id}']", count: 1
    assert_select "#check-pairing-keyed[data-pairing-section='keyed']", count: 1
    assert_select "#check-pairing-natural[data-pairing-section='natural']", count: 1

    assert_select ".pairing-review-page--tight .pairing-review-row", minimum: 2
    assert_select ".pairing-review-page--tight .pairing-review-detail-row[hidden]", minimum: 2
    assert_select ".pairing-review-page--tight button[data-website-details]", minimum: 2
    assert_select "form.pairing-audit-filters input[name='density'][value='tight']", count: 1
    assert_select "a.pairing-density-switch[href*='q=event']", minimum: 1
    assert_select "a.pairing-density-switch[href*='status_filter=all']", minimum: 1
    assert_select "#check-pairing-keyed th a.pairing-density-switch[aria-label='Switch to relaxed pairing rows']", text: /Relaxed/, count: 1

    get check_pairing_website_path(@site)
    assert_response :success
    assert_select ".pairing-review-page--tight", count: 0
    assert_select "form.pairing-audit-filters input[name='density']", count: 0
  end

  test "CSV download has Excel-compatible UTF-8 marker and preserves accented titles" do
    title_property = Property.create!(rdfs_class: @event_class, label: "Title", uri: "https://schema.org/name")
    title_source = Source.create!(website: @site, property: title_property, selected: true, language: "en")
    event_page = Webpage.create!(website: @site, rdfs_class: @event_class, language: "en",
      url: @urls.fetch("en").last, rdf_uri: "urn:event:a")
    Statement.create!(webpage: event_page, source: title_source, status: "ok", selected_individual: true,
      cache: "Balé Montréal – São Paulo", cache_refreshed: Time.current)

    assert_no_difference ["Webpage.count", "Source.count", "Statement.count"] do
      get check_pairing_website_path(@site, format: :csv), params: { mode: "keyed" }
      assert_response :success
      assert_equal "text/csv", response.media_type
      assert_equal [0xEF, 0xBB, 0xBF], response.body.bytes.first(3)
      parsed = CSV.parse(response.body.delete_prefix("\uFEFF"))
      assert_equal ResourceLists::PairingAuditTable::CSV_HEADER, parsed.first
      assert parsed.any? { |row| row[4] == "Balé Montréal – São Paulo" }
    end
  end

  test "audit export rejects unavailable keyed mode rather than exporting natural rows" do
    Statement.joins(source: :property).where(properties: { label: "URI List" })
      .update_all(selected_individual: false)
    get check_pairing_website_path(@site, format: :csv), params: { mode: "keyed" }
    assert_response :unprocessable_entity
  end

  test "operator can review a pair without changing event pages or source statements" do
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    baseline = [Webpage.count, Statement.count, Source.count]
    assert_difference "PairingReviewDecision.count", 1 do
      post review_pairing_website_path(@site), params: {
        review_action: "pair", en_url: @urls["en"].first, fr_url: @urls["fr"].last,
        inventory_digest: digest, reviewer: "QA operator", note: "Confirmed from event pages"
      }
    end
    assert_response :see_other
    assert_equal baseline, [Webpage.count, Statement.count, Source.count]
    decision = PairingReviewDecision.latest_for(@site).fetch(@urls["en"].first)
    assert_equal "pair", decision.action
    assert_equal @urls["fr"].last, decision.fr_url
    get check_pairing_website_path(@site)
    assert_response :success
    assert_select "#pairing-reviewed-decisions", text: /Confirmed|QA operator|reviewed pairing decisions/i
  end

  test "reviewed pairing survives cache refresh and can be undone through the UI" do
    en = @urls["en"].first
    fr = @urls["fr"].last
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    ResourceLists::PairingReview.call(website: @site, en_url: en, fr_url: fr,
      action: "pair", reviewer: "QA", expected_digest: digest)
    # An unchanged correspondence survives a new capture timestamp.
    url_statement = Statement.joins(source: :property).where(properties: { label: "Webpage URL List" }).first
    url_statement.update!(cache_refreshed: 2.seconds.from_now)
    assert_equal "pair", PairingReviewDecision.latest_for(@site).fetch(en).action
    get check_pairing_website_path(@site)
    assert_response :success
    assert_select "#pairing-reviewed-decisions", text: /Current review/
    assert_equal digest, ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    new_digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    assert_difference "PairingReviewDecision.count", 1 do
      post review_pairing_website_path(@site), params: {
        review_action: "automatic", en_url: en, inventory_digest: new_digest, reviewer: "QA"
      }
    end
    assert_response :see_other
    assert_equal "automatic", PairingReviewDecision.latest_for(@site).fetch(en).action
    assert_equal 2, PairingReviewDecision.where(website: @site, en_url: en).count
  end

  test "rejects stale snapshots, outside-site URLs and duplicate FR ownership without writing review rows" do
    en, second = @urls["en"]
    fr = @urls["fr"].first
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    ResourceLists::PairingReview.call(website: @site, en_url: en, fr_url: fr,
      action: "pair", reviewer: "QA", expected_digest: digest)
    assert_no_difference "PairingReviewDecision.count" do
      post review_pairing_website_path(@site), params: {
        review_action: "pair", en_url: second, fr_url: fr, inventory_digest: digest, reviewer: "QA"
      }
      assert_response :see_other
    end
    assert_no_difference "PairingReviewDecision.count" do
      post review_pairing_website_path(@site), params: {
        review_action: "pair", en_url: "https://example.org/en/foreign", fr_url: @urls["fr"].last,
        inventory_digest: digest, reviewer: "QA"
      }
      assert_response :see_other
    end
    changed = Statement.joins(source: :property).where(properties: { label: "Webpage URL List" }).first
    changed.update!(cache: JSON.generate(JSON.parse(changed.cache).reverse), cache_refreshed: 1.minute.from_now)
    assert_no_difference "PairingReviewDecision.count" do
      post review_pairing_website_path(@site), params: {
        review_action: "unpair", en_url: en, inventory_digest: digest, reviewer: "QA"
      }
      assert_response :see_other
    end
    assert_equal "pair", PairingReviewDecision.latest_for(@site).fetch(en).action
  end

  test "existing RDF conflicts must not be repaired by a pairing review note" do
    Webpage.create!(website: @site, rdfs_class: @event_class, language: "en",
      url: @urls["en"].first, rdf_uri: "urn:existing:en")
    Webpage.create!(website: @site, rdfs_class: @event_class, language: "fr",
      url: @urls["fr"].first, rdf_uri: "urn:existing:fr")
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    assert_no_difference "PairingReviewDecision.count" do
      post review_pairing_website_path(@site), params: {
        review_action: "pair", en_url: @urls["en"].first, fr_url: @urls["fr"].first,
        inventory_digest: digest, reviewer: "QA"
      }
      assert_response :see_other
    end
    assert_equal "urn:existing:en", @site.webpages.event_pages.find_by!(url: @urls["en"].first).rdf_uri
    assert_equal "urn:existing:fr", @site.webpages.event_pages.find_by!(url: @urls["fr"].first).rdf_uri
  end

  test "previously reviewed pair is flagged when the stored RDF identities diverge" do
    en, fr = @urls["en"].first, @urls["fr"].first
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    ResourceLists::PairingReview.call(website: @site, en_url: en, fr_url: fr,
      action: "pair", reviewer: "QA", expected_digest: digest)
    Webpage.create!(website: @site, rdfs_class: @event_class, language: "en",
      url: en, rdf_uri: "urn:existing:en")
    Webpage.create!(website: @site, rdfs_class: @event_class, language: "fr",
      url: fr, rdf_uri: "urn:existing:fr")
    assert_equal "needs_revalidation", ResourceLists::PairingReviewStatus.call(
      website: @site, audit: ResourceLists::StoredPairingAudit.call(website: @site),
      decisions: PairingReviewDecision.latest_for(@site)).fetch(en).status
    get check_pairing_website_path(@site)
    assert_response :success
    assert_select "#pairing-reviewed-decisions", text: /Existing RDF identities conflict/
    assert_equal 1, PairingReviewDecision.where(website: @site).count
  end

  test "previously reviewed pair remains recorded when its French URL disappears" do
    en, fr = @urls["en"].first, @urls["fr"].first
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    ResourceLists::PairingReview.call(website: @site, en_url: en, fr_url: fr,
      action: "pair", reviewer: "QA", expected_digest: digest)
    fr_list = Statement.joins(source: :property)
      .where(webpage_id: @site.webpages.where(language: "fr").select(:id),
        properties: { label: "Webpage URL List" }).first
    fr_list.update!(cache: JSON.generate([@urls["fr"].last]))
    statuses = ResourceLists::PairingReviewStatus.call(website: @site,
      audit: ResourceLists::StoredPairingAudit.call(website: @site),
      decisions: PairingReviewDecision.latest_for(@site))
    assert_equal "needs_revalidation", statuses.fetch(en).status
    assert_includes statuses.fetch(en).issues, "FR URL missing from current selected inventory"
    assert_equal fr, PairingReviewDecision.latest_for(@site).fetch(en).fr_url
  end

  test "append-only decision journal refuses mutation and deletion" do
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    decision = ResourceLists::PairingReview.call(website: @site, en_url: @urls["en"].first,
      fr_url: @urls["fr"].first, action: "pair", reviewer: "QA", expected_digest: digest)
    assert_equal false, decision.update(note: "rewritten")
    assert_equal false, decision.destroy
    assert decision.persisted?
    assert_nil decision.reload.note
  end

  test "reviewed import manifest lists candidates but never authorizes Webpage creation" do
    en, fr = @urls["en"].last, @urls["fr"].first
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    ResourceLists::PairingReview.call(website: @site, en_url: en, fr_url: fr, action: "pair",
      reviewer: "QA", expected_digest: digest)

    assert_no_difference ["Webpage.count", "Statement.count", "Source.count", "PairingReviewDecision.count"] do
      manifest = ResourceLists::ReviewedImportManifest.call(website: @site)
      assert_equal false, manifest.import_authorized
      assert_includes manifest.blockers.join(" "), "completeness"
      assert_equal 1, manifest.entries.size
      assert_equal "propose_create_both", manifest.entries.first.state
      assert_equal "urn:event:a", manifest.entries.first.rdf_uri
      assert_equal 1, manifest.unreviewed_en_count
      assert_equal 1, manifest.unreviewed_fr_count
      get check_pairing_website_path(@site)
      assert_response :success
      assert_select "#pairing-import-manifest", text: /Import authorized: No/
      assert_select "#pairing-import-manifest", text: /Propose create both/
    end
  end

  test "reviewed import manifest refuses to repoint existing conflicting graph identities" do
    en, fr = @urls["en"].last, @urls["fr"].first
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    ResourceLists::PairingReview.call(website: @site, en_url: en, fr_url: fr,
      action: "pair", reviewer: "QA", expected_digest: digest)
    @site.webpages.create!(url: en, rdf_uri: "urn:existing:en", language: "en", rdfs_class: @event_class)
    @site.webpages.create!(url: fr, rdf_uri: "urn:existing:fr", language: "fr", rdfs_class: @event_class)
    manifest = ResourceLists::ReviewedImportManifest.call(website: @site)
    assert_equal false, manifest.import_authorized
    assert_equal "blocked", manifest.entries.first.state
    assert_includes manifest.entries.first.blockers.join(" "), "RDF identities conflict"
    assert_equal "urn:existing:en", @site.webpages.find_by!(url: en).rdf_uri
    assert_equal "urn:existing:fr", @site.webpages.find_by!(url: fr).rdf_uri
  end

  test "manifest preserves explicit unpair without synthesizing a translation" do
    en = @urls["en"].first
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    ResourceLists::PairingReview.call(website: @site, en_url: en, action: "unpair",
      reviewer: "QA", expected_digest: digest)
    manifest = ResourceLists::ReviewedImportManifest.call(website: @site)
    assert_equal "excluded_by_review", manifest.entries.first.state
    assert_nil manifest.entries.first.fr_url
    assert_nil manifest.entries.first.rdf_uri
    refute manifest.import_authorized
  end

  test "reviewed manifest detects missing counterpart after refresh but keeps the journal" do
    en, fr = @urls["en"].last, @urls["fr"].first
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    ResourceLists::PairingReview.call(website: @site, en_url: en, fr_url: fr,
      action: "pair", reviewer: "QA", expected_digest: digest)
    fr_list = Statement.joins(source: :property)
      .where(webpage_id: @site.webpages.where(language: "fr").select(:id),
        properties: { label: "Webpage URL List" }).first
    fr_list.update!(cache: JSON.generate([@urls["fr"].last]))
    manifest = ResourceLists::ReviewedImportManifest.call(website: @site)
    assert_equal "blocked", manifest.entries.first.state
    assert_includes manifest.entries.first.blockers.join(" "), "FR URL missing"
    assert_equal 1, PairingReviewDecision.where(website: @site).count
  end


  test "natural strict diagnostics and their currency follow reviewed correspondence rather than URI grouping" do
    @site.update!(resource_list_pairing_mode: "natural")
    audit = ResourceLists::StoredPairingAudit.call(website: @site)
    before = ResourceLists::StrictPairingVerification.current_digest(@site, audit: audit)
    token = ResourceLists::PairingReview.inventory_digest(audit)
    ResourceLists::PairingReview.call(website: @site, en_url: @urls["en"].first, fr_url: @urls["fr"].last,
      action: "pair", reviewer: "QA", expected_digest: token)
    after = ResourceLists::StrictPairingVerification.current_digest(@site)
    refute_equal before, after
    assert_equal @urls["fr"].last, ResourceLists::StoredPairingAudit.call(website: @site).natural.rows.find { |row| row[:review_action] == "pair" }[:fr].first[:url]
  end

  test "authenticated production operators can reconcile an opted in normal workflow" do
    @site.update!(auto_pair_events: true)
    ApplicationController.any_instance.stubs(:authenticate).returns(true)
    # Exercise production predicates without switching lazily loaded test adapters.
    Rails.env.stubs(:development?).returns(false)
    Rails.env.stubs(:test?).returns(false)
    Rails.env.stubs(:production?).returns(true)
    Distillator::TransitionRuntime.stubs(:staging?).returns(false)
    get check_pairing_website_path(@site)
    assert_response :success
    token = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @site))
    assert_difference "PairingReviewDecision.count", 1 do
      post review_pairing_website_path(@site), params: { review_action: "pair", en_url: @urls["en"].first,
        fr_url: @urls["fr"].last, reviewer: "Operator", inventory_digest: token }
      assert_response :see_other
    end
  end

  test "unconfigured production diagnostics retain their previous access boundary" do
    ApplicationController.any_instance.stubs(:authenticate).returns(true)
    # Exercise production predicates without switching lazily loaded test adapters.
    Rails.env.stubs(:development?).returns(false)
    Rails.env.stubs(:test?).returns(false)
    Rails.env.stubs(:production?).returns(true)
    Distillator::TransitionRuntime.stubs(:staging?).returns(false)
    get check_pairing_website_path(@site)
    assert_response :forbidden
  end

end
