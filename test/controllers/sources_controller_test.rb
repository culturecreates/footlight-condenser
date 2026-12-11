require 'test_helper'

class SourcesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @source = sources(:one)
  end

  test "should get index" do
    Distillator::FetchService.expects(:fetch).never

    get sources_url

    assert_response :success
    assert_match "Quick filters", @response.body
    assert_match "Advanced filters", @response.body
    assert_match "name=\"term\"", @response.body
    assert_match "name=\"property_id\"", @response.body
    assert_match "name=\"language\"", @response.body
    assert_match "name=\"selected\"", @response.body
    assert_match "name=\"auto_review\"", @response.body
    assert_match "name=\"render_js\"", @response.body

    assert_operator @response.body.index("Quick filters"), :<, @response.body.index("Advanced filters")
    assert_operator @response.body.index("Advanced filters"), :<, @response.body.index("sort=property_id")
    assert_select "th a", text: /ID/
    assert_select "th a", text: /Property/
    assert_select "th a", text: /Label/
    assert_select "th a", text: /Algorithm value/
    assert_select "th a", text: /Selected/
    assert_select "th a", text: /Render JS/
    assert_select "th a", text: /Auto review/
    assert_select "th a", text: /Last test/
    assert_select "th", text: "Actions"
  end

  test "sources index renders harmonized table shell and filters" do
    Distillator::FetchService.expects(:fetch).never

    get sources_url

    assert_response :success
    assert_select ".harmonized-table-shell", 1
    assert_select ".harmonized-table-filters", 1
    assert_select 'form[action="/sources"][method="get"]', 1
    assert_select 'input[type="submit"][value="Apply filters"]', 1
    assert_select 'a', text: "Reset filters"
  end

  test "source filters order Event first and group properties by owning class" do
    primary = { 1 => "Title", 3 => "Photo", 4 => "Description", 5 => "Location", 12 => "Performed by",
      13 => "Dates", 14 => "Event type", 75 => "Event status", 77 => "Attendance mode", 130 => "Aggregate offers" }
    primary.to_a.reverse_each do |id, label|
      Property.create!(id: id, rdfs_class: rdfs_classes(:one), label: label, uri: "http://example.org/property/#{id}")
    end
    event_name = Property.create!(rdfs_class: rdfs_classes(:one), label: "Name", uri: "http://schema.org/name", value_datatype: "xsd:string")
    place_name = properties(:two)
    get sources_url, params: { seedurl: "all" }
    assert_response :success
    assert_select "#rdfs_class > option", count: 2 do |options|
      assert_equal ["", "Event"], options.map { |option| option["value"] }
    end
    assert_select "#rdfs_class optgroup[label='Other classes'] option[value=Place]", count: 1
    assert_select "#property_id > optgroup:first-of-type[label='Event — common']", count: 1
    assert_select "#property_id optgroup[data-rdfs-class=Event]", count: 2
    assert_select "#property_id optgroup[label='Event — common'] option" do |options|
      assert_equal primary.keys.sort, options.map { |option| option["value"].to_i }
    end
    assert_select "#property_id optgroup[label='Event — other'] option" do |options|
      assert_equal (rdfs_classes(:one).properties.ids - primary.keys).sort, options.map { |option| option["value"].to_i }
    end
    assert_select "#property_id optgroup[label='Event — other'] option[value=?]", event_name.id.to_s, text: "Name"
    assert_select "#property_id optgroup[label=Place] option[value=?]", place_name.id.to_s, text: "Name"
    assert_select "#property_id optgroup[data-rdfs-class=Event] option[value=?]", properties(:six).id.to_s, text: "Dates (##{properties(:six).id})"
    assert_select "#property_id optgroup[label='Event — common'] option[value='13']", text: "Dates (#13)"
  end

  test "selected class restricts property options and retains a compatible filter" do
    event_property = properties(:four)
    get sources_url, params: { seedurl: "all", rdfs_class: "Event", property_id: event_property.id.to_s }
    assert_response :success
    assert_select "#rdfs_class option[value=Event][selected]", count: 1
    assert_select "#property_id optgroup", count: 1
    assert_select "#property_id optgroup[data-rdfs-class=Event] option[value=?][selected]", event_property.id.to_s
    assert_select "#property_id option[value=?]", properties(:two).id.to_s, count: 0
    assert_select "template[data-source-property-catalog] select optgroup[label=Place]", count: 1
    assert_sort_link_preserves_filters(label: "Algorithm value", sort_key: "algorithm_value",
      params: { rdfs_class: "Event", property_id: event_property.id.to_s })

    get sources_url, params: { seedurl: "all", rdfs_class: "Place", property_id: properties(:two).id.to_s }
    assert_response :success
    assert_select "#property_id optgroup", count: 1
    assert_select "#property_id optgroup[label=Place] option[value=?][selected]", properties(:two).id.to_s
    assert_select "#property_id option[value=?]", event_property.id.to_s, count: 0
  end

  test "contradictory direct filters remain an empty intersection rather than broadening the query" do
    get sources_url, params: { seedurl: "all", rdfs_class: "Event", property_id: properties(:two).id.to_s }
    assert_response :success
    assert_includes response.body, "The requested Property does not belong to this Class"
    assert_select "#property_id option[value=?]", properties(:two).id.to_s, count: 0
    assert_select ".sources-table tbody .sources-secondary-text", count: 0
  end

  test "sources index renders sortable headers" do
    Distillator::FetchService.expects(:fetch).never

    get sources_url

    assert_response :success
    assert_select 'th a[href*="sort=id"]', text: /ID/
    assert_select 'th a[href*="sort=property_id"]', text: /Property/
    assert_select 'th a[href*="sort=algorithm_value"]', text: /Algorithm value/
    assert_select 'th a[href*="sort=render_js"]', text: /Render JS/
    assert_select 'th a[href*="sort=updated_at"]', text: /Last test/
  end

  test "sources index preserves active filters in sort links" do
    Distillator::FetchService.expects(:fetch).never

    get sources_url, params: { term: "query", selected: "true", language: "en", per_page: "10" }

    assert_response :success
    assert_sort_link_preserves_filters(
      label: "Algorithm value",
      sort_key: "algorithm_value",
      params: {
        term: "query",
        selected: "true",
        language: "en",
        per_page: "10"
      }
    )
  end

  test "sources index filters through controller params using sources index query" do
    Distillator::FetchService.expects(:fetch).never
    matching = Source.create!(
      algorithm_value: "controller query match",
      selected: true,
      selected_by: "Operator",
      language: "fr",
      render_js: true,
      property: properties(:one),
      website: websites(:one),
      auto_review: true
    )
    non_matching = Source.create!(
      algorithm_value: "controller query miss",
      selected: false,
      selected_by: "Operator",
      language: "en",
      render_js: false,
      property: properties(:two),
      website: websites(:two),
      auto_review: false
    )

    get sources_url, params: { term: "controller query", language: "fr", render_js: "true" }

    assert_response :success
    assert_includes @response.body, matching.algorithm_value
    assert_not_includes @response.body, non_matching.algorithm_value
  end

  test "sources index renders property label and visible dsl in main table" do
    Distillator::FetchService.expects(:fetch).never
    website = websites(:one)
    property = properties(:one)

    xpath_source = Source.create!(
      algorithm_value: "xpath=//div[@class='event-title']",
      label: "XPath title",
      selected: true,
      selected_by: "Operator",
      language: "en",
      render_js: false,
      property: property,
      website: website,
      auto_review: false
    )
    ruby_source = Source.create!(
      algorithm_value: "ruby=nodes.map(&:text)",
      label: "Ruby title",
      selected: false,
      selected_by: "Operator",
      language: "fr",
      render_js: false,
      property: property,
      website: website,
      auto_review: false
    )
    json_source = Source.create!(
      algorithm_value: "json_url=https://example.test/events.json",
      label: "JSON title",
      selected: false,
      selected_by: "Operator",
      language: "",
      render_js: true,
      property: property,
      website: website,
      auto_review: true
    )
    manual_source = Source.create!(
      algorithm_value: "manual=Festival Example",
      label: "Manual title",
      selected: false,
      selected_by: "Operator",
      language: "",
      render_js: false,
      property: property,
      website: website,
      auto_review: false
    )

    get sources_url, params: { seedurl: website.seedurl, per_page: 100 }

    assert_response :success
    assert_select "th a", text: /Property/
    assert_select "th a", text: /Label/
    assert_select "td.source-algorithm-cell pre", text: /xpath=/
    assert_select "td.source-algorithm-cell pre", text: /ruby=/
    assert_select "td.source-algorithm-cell pre", text: /json_url=/
    assert_select "td.source-algorithm-cell pre", text: /manual=/
    # Trace steps use flex layout globally; source previews must not share that class.
    assert_select "td.source-algorithm-cell .dsl-step", count: 0
    assert_select "td.source-algorithm-cell .dsl-instruction--extraction", minimum: 1
    assert_select "td.source-algorithm-cell .dsl-instruction--ruby-a", minimum: 1
    assert_includes @response.body, property.label
    assert_includes @response.body, xpath_source.label
    assert_includes @response.body, ruby_source.label
    assert_includes @response.body, json_source.label
    assert_includes @response.body, manual_source.label
  end

  test "sources index falls back safely for invalid sort and direction" do
    Distillator::FetchService.expects(:fetch).never

    get sources_url, params: { sort: "bogus", direction: "sideways" }

    assert_response :redirect
    assert_redirected_to "/sources"
  end

  test "website sources default to selected XPath sources with 100 rows and no fetching" do
    assert_read_only_page_does_not_fetch
    site = websites(:two)
    xpath = Source.create!(algorithm_value: "xpath=//title/text()", label: "Selected XPath fixture",
      selected: true, website: site, property: properties(:one), language: "en")
    other = Source.create!(algorithm_value: "manual=Other", label: "Other manual fixture",
      selected: true, website: site, property: properties(:one), language: "en")
    alternative = Source.create!(algorithm_value: "xpath=//h1", label: "Alternative XPath fixture",
      selected: false, website: site, property: properties(:one), language: "en")

    get sources_url, params: { seedurl: site.seedurl }
    assert_redirected_to sources_path(seedurl: site.seedurl, selected: "true", term: "xpath", per_page: 100)
    follow_redirect!
    assert_response :success
    assert_includes response.body, xpath.label
    assert_not_includes response.body, other.label
    assert_not_includes response.body, alternative.label
    assert_select 'input[name="term"][value="xpath"]'
    assert_select 'input[name="per_page"][value="100"]'
    assert_select 'a', text: "Clear filters" do |links|
      uri = URI.parse(links.first["href"])
      get uri.to_s
    end
    assert_response :success
    assert_includes response.body, other.label
    assert_includes response.body, alternative.label
  end

  test "ResourceList quick filter shows both list properties for the selected website" do
    assert_read_only_page_does_not_fetch
    site = websites(:two)
    klass = RdfsClass.find_or_create_by!(name: "ResourceList")
    url_prop = Property.create!(label: "Webpage URL List", uri: "urn:ui:resource-list-urls", rdfs_class: klass)
    uri_prop = Property.create!(label: "URI List", uri: "urn:ui:resource-list-uris", rdfs_class: klass)
    en = site.sources.create!(property: url_prop, selected: true, language: "en", algorithm_value: "xpath=//a/@href")
    fr = site.sources.create!(property: uri_prop, selected: true, language: "fr", algorithm_value: "ruby=$array")
    other_site = websites(:one).sources.create!(property: url_prop, selected: true, language: "en", algorithm_value: "xpath=//other")

    get sources_url, params: { seedurl: site.seedurl, selected: "true", term: "xpath", per_page: 100 }
    assert_response :success
    quick = Nokogiri::HTML(response.body).css("a.cache-quick-filter").find { |link| link.text.strip == "ResourceList" }
    assert quick, "Expected ResourceList quick filter"
    params = Rack::Utils.parse_nested_query(URI.parse(quick["href"]).query)
    assert_equal site.seedurl, params["seedurl"]
    assert_equal "ResourceList", params["rdfs_class"]
    assert_nil params["term"], "Quick filter must clear the default XPath term"
    assert_nil params["language"], "Quick filter must show both languages"

    get quick["href"]
    assert_response :success
    assert_select "select[name=rdfs_class] option[value=ResourceList][selected]", count: 1
    assert_select "td.source-algorithm-cell pre", text: /xpath=\/\/a\/@href/
    assert_select "td.source-algorithm-cell pre", text: /ruby=\$array/
    assert_select ".source-filter-grid--single-row .sources-filter-actions", count: 1
    assert_select ".source-filter-grid--single-row > div", count: 8
    visible_ids = Nokogiri::HTML(response.body).css("tr[data-source-id]").map { |row| row["data-source-id"].to_i }
    assert_equal [en.id, fr.id].sort, visible_ids.sort if visible_ids.any?
    assert_not_includes response.body, other_site.algorithm_value
  end

  test "explicit website filters and page size override defaults" do
    assert_read_only_page_does_not_fetch
    [10, 25].each do |page_size|
      get sources_url, params: { seedurl: websites(:two).seedurl, selected: "false", term: "manual", per_page: page_size }
      assert_response :success
      assert_select 'input[name="term"][value="manual"]'
      assert_select 'select[name="selected"] option[selected][value="false"]'
      assert_select "input[name=per_page][value='#{page_size}']"
      assert_select "a[href*='per_page=#{page_size}']", text: "Alternatives"
    end
  end

  test "blank website filters can be cleared without reapplying defaults or redirecting in a loop" do
    assert_read_only_page_does_not_fetch
    get sources_url, params: { seedurl: websites(:two).seedurl, term: "", selected: "", per_page: 100 }
    assert_response :success
    assert_select 'input[name="term"][value="xpath"]', 0
  end

  test "explicit all websites ignores the remembered website and preserves the global view" do
    assert_read_only_page_does_not_fetch
    get sources_url, params: { seedurl: websites(:two).seedurl, per_page: 100 }
    assert_response :success
    get sources_url, params: { seedurl: "all" }
    assert_response :success
    assert_select 'input[name="term"][value="xpath"]', 0
  end

  test "website JSON requests do not receive presentation defaults" do
    assert_read_only_page_does_not_fetch
    site = websites(:two)
    manual = Source.create!(algorithm_value: "manual=API content", selected: true,
      website: site, property: properties(:one), language: "en")
    get sources_url(format: :json), params: { seedurl: site.seedurl }
    assert_response :success
    assert_includes response.parsed_body.map { |source| source["id"] }, manual.id
  end

  test "sources index renders empty state" do
    Distillator::FetchService.expects(:fetch).never

    get sources_url, params: { term: "no-such-source-filter" }

    follow_redirect! if response.redirect?
    assert_response :success
    assert_select ".harmonized-table-empty-state", 1
  end

  test "sources index does not fetch" do
    assert_read_only_page_does_not_fetch

    get sources_url

    assert_response :success
  end

  test "should create source" do
    assert_difference('Source.count') do
      post sources_url, params: { source: { algorithm_value: @source.algorithm_value,  property_id: @source.property_id, render_js: @source.render_js, selected: @source.selected, selected_by: @source.selected_by, website_id: @source.website_id } }
    end

    assert_redirected_to source_url(Source.last)
  end

  test "Event property options put the specified common IDs first in alphabetical order" do
    event = rdfs_classes(:one)
    title = event.properties.create!(id: 1, label: "Title")
    dates = event.properties.create!(id: 13, label: "Dates")
    location = event.properties.create!(id: 5, label: "Location")
    extra = event.properties.create!(label: "Accessibility")
    @source.update!(property: location)

    [new_source_url, edit_source_url(@source)].each do |url|
      get url
      assert_response :success
      assert_select "#source_property_id option" do |options|
        assert_equal [dates.id, location.id, title.id, extra.id].map(&:to_s), options.first(4).map { |option| option["value"] }
        other_options = options.drop(3)
        assert_equal (event.properties.ids - [dates.id, location.id, title.id]).sort, other_options.map { |option| option["value"].to_i }.sort
        labels = other_options.map { |option| option.text.downcase }
        assert_equal labels.sort, labels
      end
    end
    assert_select "#source_property_id option[value='#{location.id}'][selected]", text: "Location"

    post sources_url, params: { source: { property_id: dates.id } }
    assert_response 422
    assert_select "#source_property_id option:first-child[value='#{dates.id}'][selected]", text: "Dates"
  end

  test "non-Event property options use a single alphabetical list" do
    place = rdfs_classes(:place)
    code = place.properties.create!(label: "access code")
    country = place.properties.create!(id: 130, label: "Zip code")

    get new_source_url, params: { rdfs_class_id: place.id }
    assert_response :success
    assert_select "#source_property_id option" do |options|
      assert_equal [code.id, properties(:two).id, country.id], options.map { |option| option["value"].to_i }
    end
  end

  test "should show source" do
    assert_read_only_page_does_not_fetch
    @source.website.update!(distillator_mode: "active")

    get source_url(@source)

    assert_response :success
    assert_select '[data-transition-context]', 0
    assert_select 'details[data-operator-context-card]', 0
    assert_select 'details[data-context-domain="status"]', 0
    assert_select 'details[data-context-domain="actions"]', 0
    assert_select 'details[data-context-domain="details"]', 0
    assert_includes @response.body, "Manual-sensitive"
    assert_includes @response.body, "Condenser serves production while Wringer stays available for diagnostics."
    assert_includes @response.body, "Production: Condenser"
    assert_match "Primary actions", @response.body
    assert_match "Compatibility / rollout", @response.body
    assert_match "Diagnostics", @response.body
    assert_match "Danger zone", @response.body
    assert_match "This source is the website default for this property/language.", @response.body
    assert_match "Raw extraction DSL", @response.body
    assert_match "Latest statement cache / value", @response.body
    assert_match "Refresh latest Statement", @response.body
    assert_select "section.source-primary-actions a", text: "Trace" do |links|
      assert_match(/trace=1/, links.first["href"])
    end
    assert_select "section.source-primary-summary", 1
    assert_select "section.source-primary-summary dt", text: "Website"
    assert_select "section.source-primary-summary dt", text: "Property"
    assert_select "section.source-primary-summary dt", text: "Label"
    assert_select "section.source-primary-summary dt", text: "Language"
    assert_select "section.source-primary-summary dt", text: "Selected"
    assert_select "section.source-primary-summary dt", text: "Render JS"
    assert_select "section.source-primary-summary dt", text: "Auto review"
    assert_select "section.source-algorithm-dsl pre.sources-show-pre", text: /MyString/
    assert_select "details.source-show-usage", 1
    assert_select "details.source-show-usage[open]", 0
    assert_select "details.source-show-usage summary", text: "Latest result"
    assert_select "details.source-show-usage pre.sources-show-pre", text: /MyString/
    assert_select "details.source-show-details summary", text: "Diagnostics"
    assert_select "details.source-show-details summary", text: "Compatibility / rollout"
    assert_select "details.source-show-details[open]", 0
    assert_select "details.source-danger-zone summary", text: "Danger zone"
    assert_select "details.source-danger-zone strong", text: "Danger zone", count: 0
    assert_select 'a', text: "Report", count: 1
    assert_select "details.source-show-details .sources-detail-list dt", text: "Source ID", count: 0
    assert_operator @response.body.scan("Wringer serves production.").size, :<=, 1
    assert_operator @response.body.index("Primary actions"), :<, @response.body.index("Latest result")
    assert_operator @response.body.index("Raw extraction DSL"), :<, @response.body.index("Compatibility / rollout")
  end

  test "show source explains activation impact for alternative source" do
    assert_read_only_page_does_not_fetch

    get source_url(sources(:two))

    assert_response :success
    assert_match "Activating this source will make it the website default for this property/language and replace the current default source for that scope.", @response.body
  end

  test "website view uses operator table without fetching" do
    Distillator::FetchService.expects(:fetch).never
    @source.website.update!(distillator_mode: "shadow")

    get website_sources_url(id: @source.website_id)

    assert_response :success
    assert_includes @response.body, "Shadow"
    assert_includes @response.body, "Wringer serves production while Condenser is checked in the background."
    assert_includes @response.body, "Production: Wringer"
    assert_match "Quick filters", @response.body
    assert_match "Advanced filters", @response.body
    assert_match "More", @response.body
    assert_match "Primary", @response.body
    assert_match "Diagnostics", @response.body
    assert_match "Danger zone", @response.body
    assert_match "Open active cache", @response.body
    assert_match "Open Condenser cache", @response.body
    assert_match "Inspect legacy Wringer", @response.body
    assert_no_match "new cache", @response.body
  end

  test "should get edit" do
    Distillator::FetchService.expects(:fetch).never

    get edit_source_url(@source)

    assert_response :success
    assert_select "form > .source-algorithm-card textarea#source_algorithm_value.source-algorithm-editor[rows='12']", 1
    assert_select "[data-dsl-editor][data-dsl-editor-kinds]", 1
    assert_select "button[data-dsl-tokenize][type=button]", 1
    assert_select "form[data-source-save-state=saved]", 1
    assert_select ".source-algorithm-toolbar [data-source-dirty-status][role=status][hidden]", 1
    assert_select ".source-algorithm-toolbar input[data-source-toolbar-save][type=submit][hidden][value='Save Source']", 1
    assert_select "[data-dsl-mode-controls][hidden] button[data-dsl-mode=blocks][type=button]", 1
    assert_select "[data-dsl-blocks][hidden] [data-block-list]", 1
    assert_select "[data-block-template] optgroup[label=Library]", 1
    assert_select "[data-block-add][type=button]", 1
    assert_select "[data-dsl-editor-layer][aria-hidden=true][hidden] pre[data-dsl-editor-output]", 1
    assert_select "textarea[name='source[algorithm_value]'][wrap=off]", 1
    assert_select "#source_dsl_preview", 0
    assert_select "form > details.source-diagnostics-card:not([open])", 1
    assert_select "form > details.source-editor-configuration:not([open])", 1
    assert_select "details.source-diagnostics-card dt", text: "Raw DSL", count: 0
    assert_select "a[href=?][target=_blank]", source_cached_test_path(@source), text: "Standalone test"
    assert_select "[data-inline-source-test=?]", source_cached_test_path(@source)
    assert_select "button[data-diagnostic-mode=cached][type=button]", 1
    assert_select "button[data-diagnostic-mode=fresh][type=button]", 1
    assert_select "button[data-diagnostic-mode=repeat][hidden]", text: "Rerun same document", count: 1
    assert_select "button[data-diagnostic-mode^=repeat_]", 0
    assert_select ".source-algorithm-card > .source-editor-pane textarea#source_algorithm_value", 1
    assert_select ".source-algorithm-card > .source-inline-diagnostic [data-diagnostic-result][role=region][aria-label='Execution trace']", 1
    assert_select ".source-editor-pane [data-diagnostic-result]", 0
    assert_select ".source-test-toolbar [data-diagnostic-mode=cached]", 1
    assert_select ".source-test-toolbar [data-diagnostic-overview]", 1
    assert_select ".source-results-pane [data-diagnostic-result]", 1
    assert_select ".source-inline-diagnostic h2 .cached-test-info[title][tabindex='0']", 1
    assert_select ".source-inline-diagnostic > details.cached-test-evidence", 0
    assert_select "textarea", 1
    assert_equal "same-origin", response.headers["Referrer-Policy"]
    assert_select "body.operator-workspace-page", 1
    assert_operator @response.body.index("source-algorithm-card"), :<, @response.body.index("source-editor-configuration")
    assert_match "Identity", @response.body
    assert_match "Activation", @response.body
    assert_match "Fetch strategy", @response.body
    assert_match "Extraction algorithm", @response.body
    assert_match "Diagnostics", @response.body
    assert_match "Website default", @response.body
    assert_match "Raw extraction DSL", @response.body
    assert_match "Use pipeline steps such as", @response.body
    assert_select "details.source-edit-instructions", 1
    assert_select "details.source-edit-instructions[open]", 0
    assert_select "details.source-edit-instructions summary", text: "Instructions"
    assert_select "details.source-edit-instructions h1", text: "DSL"
    assert_select 'a', text: "Show"
    assert_select 'a', text: "Back"
    assert_select 'form', 1
    # Assert actual section order, not the first occurrence of a word in HTML
    # (the block editor also has an Instructions column).
    assert_select "main.source-edit-workspace > form + div.operator-editor__actions" do
      assert_select "a[href=?]", source_path(@source), text: "Show", count: 1
      assert_select "a[href=?]", sources_path, text: "Back", count: 1
    end
    assert_select "main.source-edit-workspace > form + div.operator-editor__actions + details.source-edit-instructions", 1
    assert_operator @response.body.index("source-algorithm-card"), :<, @response.body.index("source-diagnostics-card")
  end

  test "show source suppresses empty latest result section when there is no usage context" do
    assert_read_only_page_does_not_fetch
    source = Source.create!(
      algorithm_value: "manual=no usage yet",
      label: "No usage source",
      selected: false,
      selected_by: "Operator",
      language: "en",
      render_js: false,
      property: properties(:one),
      website: websites(:one),
      auto_review: false
    )

    get source_url(source)

    assert_response :success
    assert_select "details.source-show-usage", 0
    assert_select "section.source-primary-summary", 1
    assert_select "section.source-algorithm-dsl", 1
    assert_select '[data-transition-context]', 0
    assert_select 'details[data-operator-context-card]', 0
  end

  test "index exposes new source entry points and edit form contains grouped operator sections" do
    Distillator::FetchService.expects(:fetch).never

    get sources_url

    assert_response :success
    assert_match "New Event Source", @response.body

    Distillator::FetchService.expects(:fetch).never
    get edit_source_url(@source)
    assert_response :success
    assert_match "Identity", @response.body
    assert_match "Activation", @response.body
    assert_match "Fetch strategy", @response.body
    assert_match "Extraction algorithm", @response.body
    assert_match "Diagnostics", @response.body
    assert_match "Raw extraction DSL", @response.body
  end

  test "editing without seedurl keeps persisted website selected and DSL save does not move source" do
    other = websites(:two)
    original = websites(:one)
    @source.update!(website: original)
    get edit_source_url(@source)
    assert_response :success
    assert_select "#source_website_id option[value='#{original.id}'][selected]", 1
    assert_select "#source_website_id option[value='#{other.id}'][selected]", 0

    get edit_source_url(@source), params: { seedurl: other.seedurl }
    assert_response :success
    assert_select "#source_website_id option[value='#{original.id}'][selected]", 1

    patch source_url(@source), params: { source: { algorithm_value: "xpath=//a/@href" } }
    assert_redirected_to source_url(@source)
    assert_equal original.id, @source.reload.website_id
    assert_equal "xpath=//a/@href", @source.algorithm_value
  end

  test "save and open cached test saves only Source and redirects without executing" do
    SourceTests::CachedRun.expects(:call).never
    assert_read_only_page_does_not_fetch
    before = statements(:one).reload.attributes
    patch source_url(@source), params: { source: { algorithm_value: "manual=changed" }, after_save: "cached_test" }
    assert_redirected_to source_cached_test_path(@source)
    assert_equal "manual=changed", @source.reload.algorithm_value
    assert_equal before, statements(:one).reload.attributes

    webpage = webpages(:one)
    get edit_source_url(@source), params: { webpage_id: webpage.id }
    assert_response :success
    assert_select "input[type=hidden][name=webpage_id][value=?]", webpage.id.to_s
    patch source_url(@source), params: { source: { algorithm_value: "manual=another" }, after_save: "cached_test", webpage_id: webpage.id }
    assert_redirected_to source_cached_test_path(@source, webpage_id: webpage.id)
    assert_equal before, statements(:one).reload.attributes
  end

  test "representative samples open the comparison editor without running extraction" do
    first = webpages(:one)
    second = first.dup
    second.url = "https://example.com/representative-event"
    second.rdf_uri = "footlight:representative-event"
    second.save!
    first_sample = SourceTests::RepresentativeSamples::Sample.new(webpage_id: first.id, category: :single, label: "Single saved value")
    second_sample = SourceTests::RepresentativeSamples::Sample.new(webpage_id: second.id, category: :missing, label: "No saved Statement")
    SourceTests::RepresentativeSamples.expects(:call).with(@source).returns([first_sample, second_sample])
    SourceTests::CachedRun.expects(:call).never
    assert_read_only_page_does_not_fetch
    get edit_source_url(@source), params: { representative_samples: "1" }
    assert_response :success
    assert_select "[data-compare-page=?] .source-sample-reason", first.id.to_s, text: "Single saved value"
    assert_select "[data-compare-page=?] .source-sample-reason", second.id.to_s, text: "No saved Statement"
    assert_select "[data-dsl-blocks] [data-comparison-final]", 1
    assert_select "[data-dsl-blocks] [data-comparison-saved]", 1
    assert_select "[data-comparison-saved-row] td", 2
    assert_select "[data-comparison-saved-row] td a[href=?]", statement_path(statements(:one))
    assert_select "[data-comparison-saved-row] td .comparison-note", text: "No saved Statement"
  end

  test "comparison editor accepts only distinct compatible webpages of the same Source" do
    first = webpages(:one)
    second = first.dup
    second.url = "https://example.com/comparison-event"
    second.rdf_uri = "footlight:comparison-event"
    second.save!
    statements(:one).dup.tap { |statement| statement.webpage = second; statement.save! }
    assert_read_only_page_does_not_fetch
    SourceTests::CachedRun.expects(:call).never
    get edit_source_url(@source), params: { comparison_webpage_ids: [first.id, second.id] }
    assert_response :success
    assert_select "[data-source-comparison][hidden] [data-compare-page]", 2
    assert_select "[data-dsl-blocks] [data-comparison-final]", 1
    assert_select "[data-compare-page=?]", first.id.to_s
    assert_select "[data-compare-page=?]", second.id.to_s
    get edit_source_url(@source), params: { comparison_webpage_ids: [first.id, first.id] }
    assert_response :unprocessable_entity
    get edit_source_url(@source), params: { comparison_webpage_ids: [first.id, webpages(:two).id] }
    assert_response :unprocessable_entity
  end

  test "Source validation navigation uses website property and excludes manual and archived Statements" do
    assert_read_only_page_does_not_fetch
    SourceTests::CachedRun.expects(:call).never
    expected = statements_path(seedurl: @source.website.seedurl, prop: @source.property_id, manual: "false", event_state: "active")
    get edit_source_url(@source)
    assert_response :success
    assert_select ".source-algorithm-toolbar a[href=?]", expected, text: "Statements"
    assert_select "button[name=after_save][value=statements][type=submit]", 1
    before = statements(:one).reload.attributes
    patch source_url(@source), params: { source: { algorithm_value: "xpath=//h2" }, after_save: "statements" }
    assert_redirected_to expected
    assert_equal "xpath=//h2", @source.reload.algorithm_value
    assert_equal before, statements(:one).reload.attributes
  end

  test "should update source" do
    draft = "xpath=//h1;\nruby=\n  $array.map { |item| item.strip }\n;\n$$META_TITLE$$"
    patch source_url(@source), params: { source: { algorithm_value: draft, property_id: @source.property_id, render_js: @source.render_js, selected: @source.selected, selected_by: @source.selected_by, website_id: @source.website_id } }
    assert_equal draft, @source.reload.algorithm_value
    assert_redirected_to source_url(@source)
  end

  test "should destroy source" do
    assert_difference('Source.count', -1) do
      delete source_url(@source)
    end

    assert_redirected_to sources_url
  end

  private

  def assert_read_only_page_does_not_fetch
    Distillator::FetchCacheStore.expects(:fetch).never
    Distillator::FetchService.expects(:fetch).never
    Distillator::NativeFetch.expects(:call).never
    Distillator::FetchShadowComparator.expects(:call).never
  end
end
