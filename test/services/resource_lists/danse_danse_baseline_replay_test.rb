# frozen_string_literal: true

require "test_helper"
require "json"

module ResourceLists
  class DanseDanseBaselineReplayTest < ActiveSupport::TestCase
    self.fixture_table_names = []

    setup do
      @original = Website.create!(name: "Danse Danse", seedurl: "dansedanse-ca",
        graph_name: "https://example.org/danse", default_language: "fr")
      event = RdfsClass.find_or_create_by!(name: "Event")
      property = Property.create!(rdfs_class: event, label: "Title", uri: "urn:replay:title")
      source = @original.sources.create!(property: property, language: "fr",
        selected: true, algorithm_value: "xpath=//h1/text()")
      @page = @original.webpages.create!(language: "fr",
        url: "https://www.dansedanse.ca/fr/spectacles/fixture",
        rdf_uri: "http://kg.footlight.io/resource/dansedanse-ca_fixture", rdfs_class: event)
      @page.statements.create!(source: source, selected_individual: true,
        status: "ok", manual: true, cache: "Fixture title")
    end

    test "JSON original is rehydrated with new relational IDs and cloned without data loss" do
      snapshot = DanseDanseParitySnapshot.capture(website: @original)
      assert_equal "dansedanse-ca", snapshot.fetch("seedurl")
      assert_equal 1, snapshot.fetch("webpages").size
      assert_equal 1, snapshot.fetch("sources").size

      @original.destroy!
      restored = DanseDanseBaselineReplay.call(snapshot: snapshot)
      assert_equal 1, restored.website.webpages.event_pages.count
      mapped_page = restored.website.webpages.find(restored.webpage_map.fetch(snapshot.fetch("webpages").first.fetch("id")))
      assert_equal "Fixture title", mapped_page.statements.first.cache
      assert_equal "http://kg.footlight.io/resource/dansedanse-ca_fixture", mapped_page.rdf_uri

      copy = Websites::CreateTestCopy.call(source: restored.website)
      assert DanseDanseParitySnapshot.assert_cloned_original!(
        original: DanseDanseParitySnapshot.capture(website: restored.website),
        qa: DanseDanseParitySnapshot.capture(website: copy.website),
        copy_result: copy)
      original_qa = DanseDanseParitySnapshot.capture(website: copy.website)
      assert DanseDanseParitySnapshot.assert_existing_event_statements!(
        before: original_qa, after: DanseDanseParitySnapshot.capture(website: copy.website))
    end

    test "replay refuses a non-Danse source or external references" do
      snapshot = DanseDanseParitySnapshot.capture(website: @original)
      @original.destroy!
      assert_raises(DanseDanseBaselineReplay::Invalid) do
        DanseDanseBaselineReplay.call(snapshot: snapshot.merge("seedurl" => "other-ca"))
      end
      snapshot.fetch("webpages").first["has_external_refs"] = true
      assert_raises(DanseDanseBaselineReplay::Invalid) do
        DanseDanseBaselineReplay.call(snapshot: snapshot)
      end
    end


    # This is a schema/configuration-and-history matrix, not a live refresh
    # qualification: mode:single is syntactically valid for HTTPS lists but
    # does NOT establish that the actual list serves sitemap XML.
    def assert_configuration_matrix!(original:, original_baseline:, copy:)
      qa = copy.website.reload
      initial = DanseDanseParitySnapshot.capture(website: qa)
      lists = Distillator::TransitionEventInventory.list_pages(qa.id).order(:id).to_a
      assert lists.any?, "Captured original has no ResourceLists to configure"
      assert_equal %w[en fr], lists.map(&:language).uniq.sort,
        "Both EN and FR ResourceLists must be represented in the captured baseline"
      assert lists.all? { |list| URI.parse(list.url).scheme == "https" },
        "Cannot configure collection: a ResourceList URL is not HTTPS"

      # Retain every existing ResourceList. These are deliberately synthetic
      # placeholder collection settings for safe validation of Website
      # configurations; the real URLs/HTML and Sources require separate proof.
      plan = lists.to_h { |list| [list.id.to_s, { "mode" => "single" }] }
      modes = %w[single bilingual all]
      scenarios = modes.product([false, true], [false, true]).reject do |mode, pair, _past|
        mode == "bilingual" && !pair
      end
      # Include reversible transitions (and repeats), not just unique states.
      scenarios += [["single", true, true], ["bilingual", true, true],
        ["single", true, true], ["bilingual", true, true], ["all", true, true]]
      scenarios.each_with_index do |(mode, pair, past), index|
        qa.update!(resource_list_refresh_plan: plan, resource_list_language_mode: mode,
          auto_pair_events: pair, exclude_past_events: past)
        assert_equal mode, qa.reload.resource_list_language_mode, "scenario #{index}"
        assert_equal pair, qa.auto_pair_events?, "scenario #{index}"
        assert_equal past, qa.exclude_past_events?, "scenario #{index}"
        assert_equal plan.keys.sort, qa.resource_list_refresh_plan.except("__language_mode").keys.sort,
          "Lost ResourceList configuration in scenario #{index}"
        expected_active = mode == "single" ? [qa.default_language] : %w[en fr]
        assert_equal expected_active, lists.select { |list|
          qa.active_resource_list_language?(list.language)
        }.map(&:language).uniq.sort, "scenario #{index}"

        current = DanseDanseParitySnapshot.capture(website: qa)
        assert DanseDanseParitySnapshot.assert_cloned_original!(
          original: original_baseline, qa: current, copy_result: copy),
          "Original ResourceList or historical Statement changed in scenario #{index}"
        assert DanseDanseParitySnapshot.assert_existing_event_statements!(
          before: initial, after: current), "Event data changed in scenario #{index}"
        assert_equal original_baseline, DanseDanseParitySnapshot.capture(website: original),
          "Original website changed in scenario #{index}"
      end

      # Explicitly forbidden configurations must not be persisted or damage
      # existing Event/ResourceList data.
      assert_not qa.update(resource_list_language_mode: "bilingual", auto_pair_events: false)
      assert_includes qa.errors.attribute_names, :auto_pair_events
      qa.reload
      assert_equal "all", qa.resource_list_language_mode
      assert_equal true, qa.auto_pair_events?
      assert DanseDanseParitySnapshot.assert_existing_event_statements!(
        before: initial, after: DanseDanseParitySnapshot.capture(website: qa))
      assert_equal original_baseline, DanseDanseParitySnapshot.capture(website: original)

      # A monolingual site can still exercise both collection perspectives
      # without claiming its counterparts were vetted. In single mode,
      # default_language selects the active ResourceList; it does NOT
      # translate events or create a verified EN/FR pair.
      original_language = original.default_language
      opposite_language = original_language == "fr" ? "en" : "fr"
      assert_equal %w[en fr], lists.map(&:language).uniq.sort,
        "Default-language switching needs a configured list in each language"
      [original_language, opposite_language, original_language, opposite_language, original_language].each_with_index do |language, index|
        qa.update!(resource_list_refresh_plan: plan, resource_list_language_mode: "single",
          default_language: language, auto_pair_events: true, exclude_past_events: true)
        assert_equal language, qa.reload.default_language, "default language toggle #{index}"
        assert_equal "single", qa.resource_list_language_mode
        assert_equal [language], lists.select { |list|
          qa.active_resource_list_language?(list.language)
        }.map(&:language).uniq, "active ResourceList after toggle #{index}"
        parsed = DynamicDiscoveryPlan.parse(website: qa, raw: qa.resource_list_refresh_plan)
        assert_equal [language], parsed.pages.map(&:language).uniq,
          "collector page scope after default toggle #{index}"
        current = DanseDanseParitySnapshot.capture(website: qa)
        assert DanseDanseParitySnapshot.assert_cloned_original!(
          original: original_baseline, qa: current, copy_result: copy),
          "Lost a cloned record after default-language toggle #{index}"
        assert DanseDanseParitySnapshot.assert_existing_event_statements!(
          before: initial, after: current), "Historical Events changed after default-language toggle #{index}"
        assert_equal original_baseline, DanseDanseParitySnapshot.capture(website: original),
          "Original website was changed by QA default-language toggle #{index}"
      end
      assert_equal original_language, qa.default_language
    end

    # An actual local Danse Danse snapshot is opt-in. The checked-in suite
    # requires no external file and never contacts an outside PostgreSQL DB.
    if ENV["DANSE_DANSE_BASELINE_JSON"].present?
      test "private original snapshot recreates a verified QA clone" do
        root = Rails.root.join("tmp", "danse-danse-parity").realpath
        path = Pathname.new(ENV.fetch("DANSE_DANSE_BASELINE_JSON")).realpath
        assert path.to_s.start_with?("#{root}/"), "Snapshot must be inside local tmp/danse-danse-parity"
        assert_operator File.size(path), :<=, 80 * 1024 * 1024
        snapshot = JSON.parse(File.read(path))
        report = SnapshotLanguageParity.call(snapshot: snapshot)
        assert_includes %w[consistent needs_review insufficient_evidence], report.fetch("status")
        assert_equal "dansedanse-ca", report.fetch("seedurl")
        assert_equal snapshot.fetch("webpages").count { |row| row["class"] == "Event" && row["language"] == "fr" },
          report.fetch("event_webpages").fetch("fr")
        assert_equal snapshot.fetch("webpages").count { |row| row["class"] == "Event" && row["language"] == "en" },
          report.fetch("event_webpages").fetch("en")
        STDERR.puts("Danse Danse saved bilingual parity: #{JSON.generate(report)}")
        @original.destroy!
        restored = DanseDanseBaselineReplay.call(snapshot: snapshot)
        assert_equal snapshot.fetch("webpages").size, restored.website.webpages.count
        assert_equal snapshot.fetch("sources").size, restored.website.sources.count
        copy = Websites::CreateTestCopy.call(source: restored.website)
        original_baseline = DanseDanseParitySnapshot.capture(website: restored.website)
        assert DanseDanseParitySnapshot.assert_cloned_original!(
          original: original_baseline,
          qa: DanseDanseParitySnapshot.capture(website: copy.website),
          copy_result: copy)
        assert_configuration_matrix!(original: restored.website,
          original_baseline: original_baseline, copy: copy)
      end
    end
  end
end
