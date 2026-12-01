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

    # An actual local Danse Danse snapshot is opt-in. The checked-in suite
    # requires no external file and never contacts an outside PostgreSQL DB.
    if ENV["DANSE_DANSE_BASELINE_JSON"].present?
      test "private original snapshot recreates a verified QA clone" do
        root = Rails.root.join("tmp", "danse-danse-parity").realpath
        path = Pathname.new(ENV.fetch("DANSE_DANSE_BASELINE_JSON")).realpath
        assert path.to_s.start_with?("#{root}/"), "Snapshot must be inside local tmp/danse-danse-parity"
        assert_operator File.size(path), :<=, 80 * 1024 * 1024
        snapshot = JSON.parse(File.read(path))
        @original.destroy!
        restored = DanseDanseBaselineReplay.call(snapshot: snapshot)
        assert_equal snapshot.fetch("webpages").size, restored.website.webpages.count
        assert_equal snapshot.fetch("sources").size, restored.website.sources.count
        copy = Websites::CreateTestCopy.call(source: restored.website)
        assert DanseDanseParitySnapshot.assert_cloned_original!(
          original: DanseDanseParitySnapshot.capture(website: restored.website),
          qa: DanseDanseParitySnapshot.capture(website: copy.website),
          copy_result: copy)
      end
    end
  end
end
