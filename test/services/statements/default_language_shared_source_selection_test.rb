# frozen_string_literal: true

require "test_helper"

module Statements
  class DefaultLanguageSharedSourceSelectionTest < ActiveSupport::TestCase
    self.fixture_table_names = []

    setup do
      @website = Website.create!(name: "Source-selection QA", seedurl: "source-selection-qa",
        graph_name: "https://example.org/source-selection", default_language: "fr")
      event = RdfsClass.find_or_create_by!(name: "Event")
      @fr = @website.webpages.create!(rdfs_class: event, language: "fr",
        url: "https://example.org/fr/show", rdf_uri: "footlight:shared-event")
      @en = @website.webpages.create!(rdfs_class: event, language: "en",
        url: "https://example.org/en/show", rdf_uri: "footlight:shared-event")
      @shared = %w[Dates Price Location].to_h do |label|
        property = Property.create!(rdfs_class: event, label: label,
          uri: "urn:qa:shared:#{label.downcase}")
        [label, @website.sources.create!(property: property, language: "", selected: true,
          algorithm_value: "xpath=//meta/@content")]
      end
      title = Property.create!(rdfs_class: event, label: "Title", uri: "urn:qa:localized:title")
      @titles = %w[fr en].to_h do |language|
        [language, @website.sources.create!(property: title, language: language,
          selected: true, algorithm_value: "xpath=//h1/text()")]
      end
    end

    def source_ids(page)
      RefreshWebpageStatementsService.sources_for_webpage(page,
        default_language: @website.reload.default_language).map(&:id)
    end

    test "bilingual Events refresh shared Dates Price Location only from default-language page" do
      shared_ids = @shared.values.map(&:id)
      fr_ids = source_ids(@fr)
      en_ids = source_ids(@en)
      assert_equal shared_ids.sort, (fr_ids & shared_ids).sort
      assert_empty en_ids & shared_ids
      assert_includes fr_ids, @titles.fetch("fr").id
      assert_includes en_ids, @titles.fetch("en").id

      @website.update!(default_language: "en")
      fr_ids = source_ids(@fr)
      en_ids = source_ids(@en)
      assert_empty fr_ids & shared_ids
      assert_equal shared_ids.sort, (en_ids & shared_ids).sort
      assert_includes fr_ids, @titles.fetch("fr").id
      assert_includes en_ids, @titles.fetch("en").id
    end

    test "switching default language changes Source eligibility, not existing Statements or RDF identity" do
      stored = @fr.statements.create!(source: @shared.fetch("Dates"),
        selected_individual: true, status: "ok", cache: '["2027-02-05"]')
      original_ids = [@fr, @en].map { |page| [page.id, page.rdf_uri] }
      @website.update!(default_language: "en")

      assert_includes source_ids(@en), @shared.fetch("Dates").id
      refute_includes source_ids(@fr), @shared.fetch("Dates").id
      assert_equal '["2027-02-05"]', stored.reload.cache
      assert_equal 0, @en.statements.count, "Changing the default does not refresh or copy EN Statements"
      assert_equal original_ids, [@fr, @en].map { |page| [page.id, page.reload.rdf_uri] }
    end

    test "bilingual default switch can leave duplicate selected shared property ownership" do
      @fr.statements.create!(source: @shared.fetch("Dates"), selected_individual: true,
        status: "ok", cache: '["2027-02-05"]')
      before = ResourceLists::NeutralStatementOwnershipAudit.call(
        snapshot: ResourceLists::DanseDanseParitySnapshot.capture(website: @website))
      assert_equal "no_collision_observed", before.fetch("status")
      assert_equal 0, before.dig("duplicate_selected_shared_properties", "Dates")

      @website.update!(default_language: "en")
      @en.statements.create!(source: @shared.fetch("Dates"), selected_individual: true,
        status: "ok", cache: '["2027-02-05"]')
      after = ResourceLists::NeutralStatementOwnershipAudit.call(
        snapshot: ResourceLists::DanseDanseParitySnapshot.capture(website: @website))
      assert_equal "collision", after.fetch("status")
      assert_equal 1, after.dig("duplicate_selected_shared_properties", "Dates")
      assert_equal "footlight:shared-event", @fr.reload.rdf_uri
      assert_equal @fr.rdf_uri, @en.reload.rdf_uri
    end

    test "ResourceList single mode selects default language; non-default single mode needs a default switch" do
      assert @website.active_resource_list_language?("fr")
      assert @website.active_resource_list_language?("en"), "Legacy all mode selects both"

      # Test the language-selection predicate in isolation. Persisted
      # single-language mode requires a real ResourceList plan, covered by
      # the Danse Danse configuration matrix; do not bypass that validation.
      @website.stubs(:resource_list_language_mode).returns("single")
      assert @website.active_resource_list_language?("fr")
      refute @website.active_resource_list_language?("en")
      @website.stubs(:default_language).returns("en")
      refute @website.active_resource_list_language?("fr")
      assert @website.active_resource_list_language?("en")
    end
  end
end
