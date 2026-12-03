require "test_helper"

class ResourceLists::DiagnosticExtractionTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @site = Website.create!(name: "Diagnostic extraction", seedurl: "diagnostic-extraction", default_language: "en", graph_name: "https://example.org/graph")
    @event = RdfsClass.find_or_create_by!(name: "Event")
    property = Property.create!(rdfs_class: @event, label: "Dates", uri: "urn:diagnostic:dates")
    @source = @site.sources.create!(property: property, selected: true, language: "en", algorithm_value: "xpath=//time/@datetime")
    @page = Webpage.new(website: @site, rdfs_class: @event, language: "en", url: "https://example.org/en/event")
  end

  test "the Dates diagnostic honors the page-wide rendered fetch requirement" do
    title = Property.create!(rdfs_class: @event, label: "Title", uri: "urn:diagnostic:title")
    @site.sources.create!(property: title, selected: true, language: "en", render_js: true)
    helper = mock("diagnostic helper")
    StatementsHelper.expects(:build_refresh_proxy).returns(helper)
    helper.expects(:run_dsl).with do |**args|
      args[:url] == @page.url && args[:scrape_options][:page_fetch].render_js == true &&
        args[:scrape_options][:json_post] == false && args[:scrape_options][:website_id] == @site.id
    end.returns(["2027-03-14"])
    assert_equal ["2027-03-14"], ResourceLists::DiagnosticExtraction.call(webpage: @page, source: @source)
  end

  test "same-run ResourceList URL context reaches the DSL executor without looking up Statements" do
    @source.update!(algorithm_value: '%%RL-URL%%;uri="footlight"')
    urls = ["https://example.org/en/events/z", "https://example.org/en/events/a"]
    helper = mock("resource list DSL helper")
    StatementsHelper.expects(:build_refresh_proxy).returns(helper)
    helper.expects(:run_dsl).with do |**args|
      options = args.fetch(:scrape_options)
      args.fetch(:algorithm) == '%%RL-URL%%;uri="footlight"' &&
        options.fetch(:rl_urls) == urls && options.fetch(:website_id) == @site.id &&
        options.fetch(:json_post) == false
    end.returns(["footlight:diagnostic-extraction_z", "footlight:diagnostic-extraction_a"])
    assert_equal ["footlight:diagnostic-extraction_z", "footlight:diagnostic-extraction_a"],
      ResourceLists::DiagnosticExtraction.call(webpage: @page, source: @source, rl_urls: urls)
  end

  test "POST instructions hidden in a library are refused before any DSL execution" do
    DslLibraryEntry.create!(name: "DIAGNOSTIC_POST", body: "post_url=https://example.org/submit")
    @source.update!(algorithm_value: "$$DIAGNOSTIC_POST$$;xpath=//time/@datetime")
    refute @source.json_post?, "the legacy Source predicate alone does not expand shared instructions"
    StatementsHelper.expects(:build_refresh_proxy).never
    assert_raises(ResourceLists::DiagnosticExtraction::Invalid) do
      ResourceLists::DiagnosticExtraction.call(webpage: @page, source: @source)
    end
  end

  test "manual library dates cannot be treated as independent extraction" do
    DslLibraryEntry.create!(name: "DIAGNOSTIC_MANUAL", body: "manual=2027-03-14")
    @source.update!(algorithm_value: "$$DIAGNOSTIC_MANUAL$$")
    StatementsHelper.expects(:build_refresh_proxy).never
    assert_raises(ResourceLists::DiagnosticExtraction::Invalid) do
      ResourceLists::DiagnosticExtraction.call(webpage: @page, source: @source, allow_manual: false)
    end
  end

  test "validated library expansion is pinned for the diagnostic execution" do
    DslLibraryEntry.create!(name: "DIAGNOSTIC_DATES", body: "xpath=//time/@datetime")
    @source.update!(algorithm_value: "$$DIAGNOSTIC_DATES$$")
    helper = mock("pinned diagnostic helper")
    StatementsHelper.expects(:build_refresh_proxy).returns(helper)
    helper.expects(:run_dsl).with { |**args| args[:algorithm] == "xpath=//time/@datetime" }.returns(["2027-03-14"])
    assert_equal ["2027-03-14"], ResourceLists::DiagnosticExtraction.call(webpage: @page, source: @source)
  end

  test "read-only diagnostic passes explicit same-run URL values without losing fetch options" do
    urls = ["https://example.org/en/events/a"]
    @source.update!(algorithm_value: '%%RL-URL%%;uri="footlight"')
    helper = mock("same-run URL helper")
    helper.expects(:run_dsl).with do |**args|
      args[:algorithm] == '%%RL-URL%%;uri="footlight"' &&
        args[:scrape_options][:rl_urls] == urls &&
        args[:scrape_options][:website_id] == @site.id &&
        args[:scrape_options][:json_post] == false &&
        args[:scrape_options][:force_scrape] == true
    end.returns(["footlight:diagnostic-extraction_a"])
    actual = ResourceLists::DiagnosticExtraction.call(webpage: @page, source: @source, helper: helper,
      rl_urls: urls, scrape_options: { force_scrape: true })
    assert_equal ["footlight:diagnostic-extraction_a"], actual
  end

end
