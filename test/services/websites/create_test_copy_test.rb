require "test_helper"

module Websites
  class CreateTestCopyTest < ActiveSupport::TestCase
    # Build the small related dataset through ActiveRecord under real FK checks.
    self.fixture_table_names = []

    setup do
      @original = Website.create!(name: "Danse Danse", seedurl: "dansedanse-ca",
        graph_name: "https://example.org/dansedanse", default_language: "fr",
        monitorable: true, schedule_every_days: 1, last_refresh: 1.day.ago,
        schedule_time: Time.zone.parse("00:05"))
      @event_class = RdfsClass.find_or_create_by!(name: "Event")
      @property = Property.create!(rdfs_class: @event_class, label: "QA title", uri: "urn:qa:title")
      @source = @original.sources.create!(property: @property, language: "fr", selected: true,
        algorithm_value: "xpath=//h1/text()", selected_by: "test", render_js: false)
      @original_uri = "http://kg.footlight.io/resource/dansedanse-ca_event-a"
      @fr = @original.webpages.create!(url: "https://www.dansedanse.ca/fr/spectacles/event-a",
        rdf_uri: @original_uri, rdfs_class: @event_class, language: "fr")
      @en = @original.webpages.create!(url: "https://www.dansedanse.ca/en/shows/event-a",
        rdf_uri: @original_uri, rdfs_class: @event_class, language: "en")
      @record = @fr.statements.create!(source: @source, selected_individual: true,
        status: "ok", cache: "Danse", manual: true)
    end

    test "copy suggests seedurl and retains bilingual pairing with new RDF identity" do
      assert_equal "dansedansetest-ca", CreateTestCopy.suggest_seedurl(@original.seedurl)
      result = nil
      assert_difference("Website.count", 1) { result = CreateTestCopy.call(source: @original) }
      copy = result.website
      assert_equal @original.id, copy.test_copy_of_website_id
      assert_equal [@en.url, @fr.url].sort, copy.webpages.pluck(:url).sort
      assert_equal 1, copy.webpages.distinct.count(:rdf_uri)
      assert_not_equal @original_uri, copy.webpages.first.rdf_uri
      assert_includes copy.webpages.first.rdf_uri, "dansedansetest-ca_"
      assert_equal [@original_uri], @original.webpages.distinct.pluck(:rdf_uri)
      assert_equal "Danse", Statement.find_by!(webpage_id: result.webpage_map.fetch(@fr.id),
        source_id: result.source_map.fetch(@source.id)).cache
      assert_equal false, copy.refresh_scheduled?
      assert_nil copy.schedule_every_days
      assert_equal false, copy.monitorable
      assert_equal "shadow", copy.distillator_mode
      assert_raises(ArgumentError) { ExportGraphToDatabus.export_events(copy.seedurl, "https://example.org") }
    end

    test "clone preserves selected and manual flags but uses new Source and Webpage IDs" do
      result = CreateTestCopy.call(source: @original)
      copied = Statement.find_by!(source_id: result.source_map.fetch(@source.id), webpage_id: result.webpage_map.fetch(@fr.id))
      assert copied.selected_individual
      assert copied.manual
      assert_equal @record.status, copied.status
      refute_equal @record.source_id, copied.source_id
      refute_equal @record.webpage_id, copied.webpage_id
      assert_equal @original.webpages.count, result.website.webpages.count
      assert_equal @original.sources.count, result.website.sources.count
    end

    test "clone remaps RDF URI values in JSON statement payloads without changing public links" do
      @record.update_columns(cache: [@original_uri, "https://www.dansedanse.ca/en/shows/event-a"].to_json)
      result = CreateTestCopy.call(source: @original)
      copied = Statement.find_by!(source_id: result.source_map.fetch(@source.id),
        webpage_id: result.webpage_map.fetch(@fr.id))
      assert_equal [result.rdf_uri_map.fetch(@original_uri), @en.url], JSON.parse(copied.cache)
      assert_equal [@original_uri, @en.url], JSON.parse(@record.reload.cache)
    end

    test "copy remaps Event URI List caches without rewriting the Source DSL" do
      list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
      rdf_class_prop = Property.create!(rdfs_class: list_class, label: "RDF Class", uri: "urn:copy:rdf-class")
      uri_list_prop = Property.create!(rdfs_class: list_class, label: "URI List", uri: "urn:copy:uri-list")
      list = @original.webpages.create!(url: "https://www.dansedanse.ca/fr/spectacles",
        rdf_uri: "urn:qa:list", rdfs_class: list_class, language: "fr")
      class_src = @original.sources.create!(property: rdf_class_prop, selected: true,
        language: "fr", algorithm_value: "manual=Event")
      raw_key = "footlight:dansedanse-ca_event-a"
      uri_src = @original.sources.create!(property: uri_list_prop, selected: true,
        language: "fr", algorithm_value: %q{ruby=$array.map { |slug| "footlight:dansedanse-ca_#{slug}" }})
      list.statements.create!(source: class_src, selected_individual: true, status: "ok", cache: "Event")
      list.statements.create!(source: uri_src, selected_individual: true, status: "ok", cache: [raw_key].to_json)

      result = CreateTestCopy.call(source: @original)
      cloned_source = Source.find(result.source_map.fetch(uri_src.id))
      cloned_statement = Statement.find_by!(webpage_id: result.webpage_map.fetch(list.id),
        source_id: cloned_source.id)
      assert_equal uri_src.algorithm_value, cloned_source.algorithm_value
      assert_equal [CreateTestCopy.test_uri(raw_key, seedurl: result.website.seedurl)],
        JSON.parse(cloned_statement.cache)
      assert_equal [raw_key], JSON.parse(list.statements.find_by!(source: uri_src).cache)
    end

    test "copy remaps bilingual collection plan IDs and keeps reversible mode without scheduling" do
      list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
      lists = %w[fr en].map do |lang|
        @original.webpages.create!(url: "https://www.dansedanse.ca/#{lang}/events",
          rdf_uri: "urn:qa:list:#{lang}", rdfs_class: list_class, language: lang)
      end
      plan = lists.to_h { |page| [page.id.to_s, { "mode" => "single" }] }
      @original.update!(resource_list_refresh_plan: plan,
        resource_list_language_mode: "single", auto_pair_events: true)
      result = CreateTestCopy.call(source: @original)
      copy = result.website.reload
      expected = lists.to_h { |page| [result.webpage_map.fetch(page.id).to_s, { "mode" => "single" }] }
      assert_equal expected.merge("__language_mode" => "single"), copy.resource_list_refresh_plan
      assert_equal "single", copy.resource_list_language_mode
      assert copy.auto_pair_events?
      assert_equal false, copy.refresh_scheduled?
      assert_equal false, copy.monitorable
      copy.update!(resource_list_language_mode: "bilingual")
      assert_equal "bilingual", copy.reload.resource_list_language_mode
      assert_equal expected.keys.sort, copy.resource_list_refresh_plan.except("__language_mode").keys.sort
      assert_equal "single", @original.reload.resource_list_language_mode
    end

    test "original JSON baseline preserves all existing Webpages Sources and Event Statements across QA modifications" do
      baseline = ResourceLists::DanseDanseParitySnapshot.capture(website: @original)
      assert_equal "dansedanse-ca", baseline.fetch("seedurl")
      copy_result = CreateTestCopy.call(source: @original)
      copy = copy_result.website
      clone_baseline = ResourceLists::DanseDanseParitySnapshot.capture(website: copy)
      assert ResourceLists::DanseDanseParitySnapshot.assert_cloned_original!(
        original: baseline, qa: clone_baseline, copy_result: copy_result)

      # Simulate independently changing the QA collection configuration.
      # The original snapshot must remain the oracle for existing Event data.
      copy.update!(auto_pair_events: false, exclude_past_events: false)
      refute_equal baseline.fetch("seedurl"), clone_baseline.fetch("seedurl")
      assert ResourceLists::DanseDanseParitySnapshot.assert_existing_event_statements!(
        before: clone_baseline,
        after: ResourceLists::DanseDanseParitySnapshot.capture(website: copy))
      assert_equal baseline, ResourceLists::DanseDanseParitySnapshot.capture(website: @original)

      # A loss of historical Statements must never count as parity.
      Statement.where(webpage_id: copy_result.webpage_map.fetch(@fr.id)).delete_all
      error = assert_raises(RuntimeError) do
        ResourceLists::DanseDanseParitySnapshot.assert_existing_event_statements!(
          before: clone_baseline,
          after: ResourceLists::DanseDanseParitySnapshot.capture(website: copy))
      end
      assert_match(/Lost Event Statement/, error.message)
    end

    test "duplicate seedurl rolls back and never changes the original" do
      CreateTestCopy.call(source: @original)
      count = Website.count
      assert_raises(CreateTestCopy::InvalidCopy) { CreateTestCopy.call(source: @original) }
      assert_equal count, Website.count
      assert_equal 2, @original.webpages.count
    end

    test "cross-site ResourceList discovery target blocks an unsafe copy" do
      list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
      @original.webpages.create!(url: "https://www.dansedanse.ca/fr/spectacles",
        rdf_uri: "rdf:dansedanse-ca:resource-list", rdfs_class: list_class,
        language: "fr", discovery_target_website: Website.create!(name: "Outside", seedurl: "outside-ca"))
      assert_no_difference("Website.count") do
        error = assert_raises(CreateTestCopy::InvalidCopy) { CreateTestCopy.call(source: @original) }
        assert_match(/Cross-site ResourceList/, error.message)
      end
    end
  end
end
