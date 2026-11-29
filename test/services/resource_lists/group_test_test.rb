require "test_helper"

class ResourceLists::GroupTestTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @website = Website.create!(name: "QA calendar", seedurl: "qa-calendar-com",
      graph_name: "https://example.org/qa-calendar", default_language: "en",
      distillator_mode: "shadow")
    @list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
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
    assert tested.details.fetch(:errors).any? { |e| e.include?("RDF Class must identify Event") } == false
  end

  test "DSL abort signal fails and preserved cache is unchanged" do
    before = @list.statements.order(:id).pluck(:cache)
    tested = result(@outputs.merge("URI List" => ["abort_update", { error: "XPath missing" }]))
    assert_equal "failed", tested.status
    assert tested.details.fetch(:errors).any? { |e| e.include?("DSL aborted") }
    assert_equal before, @list.statements.order(:id).pluck(:cache)
  end
end
