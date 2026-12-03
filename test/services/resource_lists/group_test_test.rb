require "test_helper"

class ResourceLists::GroupTestTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @website = Website.create!(name: "QA calendar", seedurl: "qa-calendar-com",
      graph_name: "https://example.org/qa-calendar", default_language: "en",
      distillator_mode: "shadow")
    @list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    %w[Event Place].each { |name| RdfsClass.find_or_create_by!(name: name) }
    @list = @website.webpages.create!(url: "https://example.org/shows", language: "en",
      rdfs_class: @list_class, rdf_uri: "urn:qa:list")
    @sources = {}
    ["Webpage URL List", "URI List", "RDF Class"].each_with_index do |label, idx|
      property = Property.create!(label: label, uri: "urn:qa:group:#{idx}", rdfs_class: @list_class)
      source = @website.sources.create!(property: property, selected: true, language: "en",
        algorithm_value: "manual=source-#{idx}")
      @list.statements.create!(source: source, selected_individual: true,
        status: "ok", cache: "untouched-#{idx}")
      @sources[label] = source
    end
    @outputs = {
      "Webpage URL List" => ["https://example.org/shows/a"],
      "URI List" => ["footlight:qa-calendar-com_a"],
      "RDF Class" => ["Event"]
    }
  end

  def result(outputs = @outputs)
    ResourceLists::GroupTest.call(website: @website,
      extractor: ->(_page, source, _fetch) { outputs.fetch(source.property.label) })
  end

  test "URI DSL consumes the exact ordered URL output from this diagnostic run" do
    @sources.fetch("Webpage URL List").update!(algorithm_value: "url_xpath=//a/@href")
    @sources.fetch("URI List").update!(algorithm_value: '%%RL-URL%%;uri="footlight"')
    @sources.fetch("RDF Class").update!(algorithm_value: "manual=Event")
    urls = ["https://example.org/shows/z", "https://example.org/shows/a"]
    recorded = @list.statements.order(:id).pluck(:id, :cache, :cache_refreshed)

    ResourceLists::DiagnosticExtraction.expects(:call).with do |**args|
      args.fetch(:source).property.label == "Webpage URL List" && !args.key?(:rl_urls)
    end.returns(urls)
    ResourceLists::DiagnosticExtraction.expects(:call).with do |**args|
      args.fetch(:source).property.label == "URI List" && args[:rl_urls] == urls &&
        args.fetch(:page_fetch).is_a?(Statements::PageFetch)
    end.returns(["footlight:qa-calendar-com_z", "footlight:qa-calendar-com_a"])
    ResourceLists::DiagnosticExtraction.expects(:call).with do |**args|
      args.fetch(:source).property.label == "RDF Class" && !args.key?(:rl_urls)
    end.returns(["Event"])

    result = ResourceLists::GroupTest.call(website: @website)
    assert_equal "passed", result.status
    row = result.details.fetch(:pages).first.fetch(:results)
    assert_equal urls, row.fetch("Webpage URL List").fetch(:values)
    assert_equal ["footlight:qa-calendar-com_z", "footlight:qa-calendar-com_a"],
      row.fetch("URI List").fetch(:values)
    assert_equal recorded, @list.statements.order(:id).pluck(:id, :cache, :cache_refreshed)
    assert_equal false, result.details.fetch(:import_authorized)
  end

  test "URI shortcut is rejected when an existing Event would change RDF identity" do
    @sources.fetch("URI List").update!(algorithm_value: '%%RL-URL%%;uri="footlight"')
    @sources.fetch("Webpage URL List").update!(algorithm_value: "url_xpath=//a/@href")
    event_class = RdfsClass.find_or_create_by!(name: "Event")
    @website.webpages.create!(url: "https://example.org/shows/z", language: "en",
      rdfs_class: event_class, rdf_uri: "http://kg.footlight.io/resource/qa-calendar-com_legacy-key")
    before = @list.statements.order(:id).pluck(:id, :cache, :cache_refreshed)
    ResourceLists::DiagnosticExtraction.expects(:call).with do |**args|
      args.fetch(:source).property.label == "Webpage URL List"
    end.returns(["https://example.org/shows/z"])
    ResourceLists::DiagnosticExtraction.expects(:call).with do |**args|
      args.fetch(:source).property.label == "URI List" &&
        args.fetch(:rl_urls) == ["https://example.org/shows/z"]
    end.returns(["footlight:qa-calendar-com_z"])
    ResourceLists::DiagnosticExtraction.expects(:call).with do |**args|
      args.fetch(:source).property.label == "RDF Class"
    end.returns(["Event"])

    tested = ResourceLists::GroupTest.call(website: @website)
    assert_equal "failed", tested.status
    assert tested.details.fetch(:errors).any? { |e| e.include?("RDF identity mismatch") }
    assert_equal before, @list.statements.order(:id).pluck(:id, :cache, :cache_refreshed)
    assert_equal false, tested.details.fetch(:import_authorized)
  end

  test "URI DSL refuses missing URL results instead of using saved Statement cache" do
    @sources.fetch("URI List").update!(algorithm_value: '%%RL-URL%%;uri="footlight"')
    @sources.fetch("Webpage URL List").update!(algorithm_value: "url_xpath=//a/@href")
    before = @list.statements.order(:id).pluck(:id, :cache)
    ResourceLists::DiagnosticExtraction.expects(:call).with do |**args|
      args.fetch(:source).property.label == "Webpage URL List"
    end.returns([])
    ResourceLists::DiagnosticExtraction.expects(:call).with do |**args|
      args.fetch(:source).property.label == "RDF Class"
    end.returns(["Event"])
    tested = ResourceLists::GroupTest.call(website: @website)
    assert_equal "failed", tested.status
    assert tested.details.fetch(:errors).any? { |error| error.include?("ResourceList URL extraction must pass first") }
    assert_equal before, @list.statements.order(:id).pluck(:id, :cache)
  end

  test "passing extraction must show nonempty values and not change saved Statements" do
    before = @list.statements.order(:id).pluck(:id, :cache, :cache_refreshed)
    tested = result
    assert_equal "passed", tested.status
    assert_equal 3, tested.details.fetch(:sources_passed)
    assert_equal 1, tested.details.fetch(:discovered_urls)
    rows = tested.details.fetch(:pages).first.fetch(:results)
    assert_equal @outputs.fetch("Webpage URL List"), rows.fetch("Webpage URL List").fetch(:values)
    assert_equal @outputs.fetch("URI List"), rows.fetch("URI List").fetch(:values)
    assert_equal ["Event"], rows.fetch("RDF Class").fetch(:values)
    assert_equal false, tested.details.fetch(:import_authorized)
    assert_equal before, @list.statements.order(:id).pluck(:id, :cache, :cache_refreshed)
  end

  test "fixed RDF Class with protected manual cache passes without changing it" do
    stat = @list.statements.joins(source: :property).find_by!(properties: { label: "RDF Class" })
    stat.source.update!(algorithm_value: "manual=Event")
    stat.update_columns(manual: true, cache: "Event", status: "ok")
    before = @list.statements.order(:id).pluck(:id, :cache, :manual, :cache_refreshed)

    tested = result
    assert_equal "passed", tested.status
    assert_equal 3, tested.details.fetch(:sources_passed)
    assert_equal 1, tested.details.fetch(:discovered_urls)
    rdf = tested.details.fetch(:pages).first.fetch(:results).fetch("RDF Class")
    assert_equal "validated_static_configuration", rdf.fetch(:origin)
    assert_equal ["Event"], rdf.fetch(:values)
    assert_equal before, @list.statements.order(:id).pluck(:id, :cache, :manual, :cache_refreshed)
  end

  test "fixed RDF Class conflicting with protected cache fails but retains URL evidence" do
    stat = @list.statements.joins(source: :property).find_by!(properties: { label: "RDF Class" })
    stat.source.update!(algorithm_value: "manual=Event")
    stat.update_columns(manual: true, cache: "Place", status: "ok")

    tested = result
    assert_equal "failed", tested.status
    assert_equal 2, tested.details.fetch(:sources_passed)
    assert_equal 1, tested.details.fetch(:discovered_urls)
    assert tested.details.fetch(:errors).any? { |e| e.include?("mismatched_manual_discovery_class") }
  end

  test "manual URL override is still blocked but valid URI list is observed" do
    stat = @list.statements.joins(source: :property).find_by!(properties: { label: "Webpage URL List" })
    stat.update_columns(manual: true)
    tested = result
    assert_equal "failed", tested.status
    assert_equal 0, tested.details.fetch(:discovered_urls)
    assert tested.details.fetch(:errors).any? { |e| e.include?("Manual Statement override") }
  end

  test "bilingual missing counterpart requires review without failing valid extraction" do
    french = @website.webpages.create!(url: "https://example.org/fr/spectacles", language: "fr",
      rdfs_class: @list_class, rdf_uri: "urn:qa:fr-list")
    @list.statements.each do |statement|
      french.statements.create!(source: statement.source, selected_individual: true,
        status: "ok", cache: "unchanged-fr")
    end

    outputs = {
      ["en", "Webpage URL List"] => ["https://example.org/shows/a", "https://example.org/shows/b"],
      ["en", "URI List"] => ["footlight:qa-calendar-com_a", "footlight:qa-calendar-com_b"],
      ["fr", "Webpage URL List"] => ["https://example.org/fr/spectacles/a"],
      ["fr", "URI List"] => ["footlight:qa-calendar-com_a"],
      ["en", "RDF Class"] => ["Event"], ["fr", "RDF Class"] => ["Event"]
    }
    tested = ResourceLists::GroupTest.call(website: @website,
      extractor: ->(page, source, _) { outputs.fetch([page.language, source.property.label]) })

    assert_equal "passed", tested.status
    assert_equal "passed", tested.details.dig(:verdicts, :extraction)
    assert_equal "unverified", tested.details.dig(:verdicts, :discovery)
    assert_equal "inconclusive", tested.details.dig(:verdicts, :pairing)
    assert_equal "not_authorized", tested.details.dig(:verdicts, :import)
    assert_equal 1, tested.details.dig(:pairing, :candidate_pairs)
    assert_equal 1, tested.details.dig(:pairing, :en_unmatched_count)
    assert_empty tested.details.fetch(:errors)
    assert tested.details.dig(:pairing, :issues).any?
  end

  test "empty URL and URI arrays are failures even when both sizes match" do
    values = @outputs.merge("Webpage URL List" => [], "URI List" => [])
    tested = result(values)
    assert_equal "failed", tested.status
    assert_equal 1, tested.details.fetch(:sources_passed)
    assert tested.details.fetch(:errors).any? { |e| e.include?("Empty extraction") }
  end

  test "empty strings and wrong object types cannot pass" do
    [[], [""], [nil], [123], [{}]].each do |value|
      tested = result(@outputs.merge("Webpage URL List" => value))
      assert_equal "failed", tested.status
    end
  end

  test "valid-looking lists must still align by count" do
    values = @outputs.merge("URI List" => ["footlight:qa-calendar-com_a", "footlight:qa-calendar-com_b"])
    tested = result(values)
    assert_equal "failed", tested.status
    assert tested.details.fetch(:errors).any? { |e| e.include?("has 1, URI List has 2") }
  end

  test "invalid URL and non-Event RDF Class fail" do
    tested = result(@outputs.merge("Webpage URL List" => ["javascript:alert(1)"], "RDF Class" => ["Place"]))
    assert_equal "failed", tested.status
    assert tested.details.fetch(:errors).any? { |e| e.include?("Invalid HTTP(S)") }
    assert tested.details.fetch(:errors).any? { |e| e.include?("RDF Class must identify Event") }
  end

  test "DSL abort signal fails and preserved cache is unchanged" do
    before = @list.statements.order(:id).pluck(:cache)
    tested = result(@outputs.merge("URI List" => ["abort_update", { error: "XPath missing" }]))
    assert_equal "failed", tested.status
    assert tested.details.fetch(:errors).any? { |e| e.include?("DSL aborted") }
    assert_equal before, @list.statements.order(:id).pluck(:cache)
  end

  test "URI shortcut does not silently override an already imported Event identity" do
    @sources.fetch("URI List").update!(algorithm_value: '%%RL-URL%%;uri="footlight"')
    event_class = RdfsClass.find_by!(name: "Event")
    @website.webpages.create!(url: "https://example.org/shows/a", language: "en",
      rdf_uri: "http://kg.footlight.io/resource/qa-calendar-com_existing", rdfs_class: event_class)
    before = @list.statements.order(:id).pluck(:cache)
    tested = result
    assert_equal "failed", tested.status
    assert tested.details.fetch(:errors).any? { |error| error.include?("RDF identity mismatch") }
    assert_equal before, @list.statements.order(:id).pluck(:cache)
  end

end
