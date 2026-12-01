# frozen_string_literal: true

require "test_helper"

module ResourceLists
  class BilingualPropertyAuditTest < ActiveSupport::TestCase
    def snapshot(language:, values:, seedurl: "site-ca")
      sources = %w[Dates Price].each_with_index.map do |property, i|
        { "id" => i + 1, "selected" => true, "property" => property }
      end
      events = values.each_with_index.map do |entry, i|
        {
          "id" => i + 1, "class" => "Event", "language" => language,
          "rdf_uri" => entry.fetch(:rdf_uri, "urn:event:#{i}"),
          "statements" => [
            { "source_id" => 1, "selected_individual" => true, "status" => "ok",
              "cache" => JSON.generate(entry.fetch(:dates)) },
            { "source_id" => 2, "selected_individual" => true, "status" => "ok",
              "cache" => JSON.generate(entry.fetch(:price)) }
          ]
        }
      end
      { "version" => 1, "seedurl" => seedurl, "sources" => sources, "webpages" => events }
    end

    def pair(language, price, dates = ["2027-05-01T20:00:00-04:00"])
      snapshot(language: language, values: [{ price: price, dates: dates }])
    end

    test "scalar numeric Price equals one element numeric array including decimal representation" do
      fr = pair("fr", 17)
      en = pair("en", ["17.00"])
      result = BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en)
      assert_equal "consistent", result.status
      assert_equal "equal", result.properties.dig("Price", "status")
      assert_equal "equal", result.properties.dig("Dates", "status")
    end

    test "unordered numeric array compares after sorting and preserving multiplicity" do
      fr = pair("fr", [17, 22.5, 17])
      en = pair("en", ["22.50", "17", "17.0"])
      assert_equal "equal", BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en)
        .properties.dig("Price", "status")
      en = pair("en", [22.5, 17])
      assert_equal "different", BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en)
        .properties.dig("Price", "status")
    end

    test "different numeric Price values are reported, not paired" do
      result = BilingualPropertyAudit.compare(fr_snapshot: pair("fr", 17),
        en_snapshot: pair("en", 18))
      assert_equal "needs_review", result.status
      assert_equal "different", result.properties.dig("Price", "status")
    end

    test "empty or nonnumeric Price is incomplete, never an equality" do
      [["regular", 17], { "price" => 17 }, nil].each do |bad|
        result = BilingualPropertyAudit.compare(fr_snapshot: pair("fr", bad),
          en_snapshot: pair("en", bad))
        assert_equal "incomplete", result.properties.dig("Price", "status")
      end
    end

    test "known empty Price agrees across languages, but missing Price is inconclusive" do
      fr = pair("fr", [])
      en = pair("en", [])
      equal = BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en)
      assert_equal "consistent", equal.status
      assert_equal "equal", equal.properties.dig("Price", "status")
      assert_equal "equal", equal.composite.fetch("status")
      en.fetch("webpages").first.fetch("statements").reject! { |row| row["source_id"] == 2 }
      missing = BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en)
      assert_equal "needs_review", missing.status
      assert_equal "incomplete", missing.properties.dig("Price", "status")
    end

    test "a vetted bilingual sample can demonstrate observed invariance" do
      fr = snapshot(language: "fr", values: [
        { rdf_uri: "urn:pair:a", dates: ["2027-05-01"], price: 17 },
        { rdf_uri: "urn:pair:b", dates: ["2027-06-01"], price: [22.5, 40] }
      ])
      en = snapshot(language: "en", values: [
        { rdf_uri: "urn:pair:a", dates: ["2027-05-01"], price: [17.0] },
        { rdf_uri: "urn:pair:b", dates: ["2027-06-01"], price: [40, "22.50"] }
      ])
      bilingual = fr.merge("webpages" => fr.fetch("webpages") + en.fetch("webpages"))
      learned = BilingualPropertyAudit.learn(snapshot: bilingual)
      assert_equal "observed_invariant", learned.dig("Price", "status")
      assert_equal "observed_invariant", learned.dig("Dates", "status")
      assert_equal 2, learned.dig("Price", "pairs")
      assert_equal "consistent", BilingualPropertyAudit.compare(fr_snapshot: fr,
        en_snapshot: en, learned: learned).status
    end

    test "Date Price Location composite ignores discovery order but catches swapped price-location associations" do
      fr = snapshot(language: "fr", values: [
        { dates: ["2027-05-01"], price: 17 },
        { dates: ["2027-06-01"], price: 22 }
      ])
      en = snapshot(language: "en", values: [
        { dates: ["2027-06-01"], price: 22 },
        { dates: ["2027-05-01"], price: 17 }
      ])
      add_location = lambda do |snap, locations|
        snap["sources"] << { "id" => 3, "selected" => true, "property" => "Location" }
        snap["webpages"].zip(locations).each do |page, uri|
          page["statements"] << { "source_id" => 3, "selected_individual" => true,
            "status" => "ok", "cache" => JSON.generate(["Venue", "Place", ["Salle", uri]]) }
        end
      end
      add_location.call(fr, %w[footlight:place-a footlight:place-b])
      add_location.call(en, %w[footlight:place-b footlight:place-a])
      options = { fr_snapshot: fr, en_snapshot: en, properties: %w[Dates Price Location] }
      result = BilingualPropertyAudit.compare(**options)
      assert_equal "consistent", result.status
      assert_equal "equal", result.composite.fetch("status")
      assert_equal 0, result.composite.fetch("unmatched_fr")

      en["webpages"][0]["statements"][1]["cache"] = JSON.generate(17)
      en["webpages"][1]["statements"][1]["cache"] = JSON.generate(22)
      changed = BilingualPropertyAudit.compare(**options)
      assert_equal "needs_review", changed.status
      assert_equal "equal", changed.properties.dig("Price", "status")
      assert_equal "different", changed.composite.fetch("status"),
        "Independent Price sets can be equal while joint fingerprints disagree"
    end

    test "unresolved location link cannot yield a composite parity pass" do
      fr = pair("fr", 17)
      en = pair("en", 17)
      [fr, en].each do |snap|
        snap["sources"] << { "id" => 3, "selected" => true, "property" => "Location" }
        snap["webpages"].first["statements"] << { "source_id" => 3,
          "selected_individual" => true, "status" => "ok", "cache" => JSON.generate(["Unmatched", "Place"]) }
      end
      result = BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en,
        properties: %w[Dates Price Location])
      assert_equal "needs_review", result.status
      assert_equal "incomplete", result.properties.dig("Location", "status")
      assert_equal "incomplete", result.composite.fetch("status")
    end

    test "diagnostic distinguishes no EN Statement from an unselected one" do
      fr = pair("fr", 17)
      en = pair("en", 17)
      en["webpages"].first["statements"].reject! { |entry| entry["source_id"] == 2 }
      result = BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en)
      assert_equal 1, result.properties.dig("Price", "coverage_reasons", "en", "no_statement")
      assert_equal 1, result.properties.dig("Price", "coverage_reasons", "fr", "usable")

      en = pair("en", 17)
      en["webpages"].first["statements"].find { |entry| entry["source_id"] == 2 }["selected_individual"] = false
      result = BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en)
      assert_equal 1, result.properties.dig("Price", "coverage_reasons", "en", "statement_not_selected")

      en = pair("en", 17)
      en["sources"].find { |source| source["property"] == "Price" }["selected"] = false
      result = BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en)
      assert_equal 1, result.properties.dig("Price", "coverage_reasons", "en", "source_not_selected")
    end

    test "insufficient vetted pairs cannot establish a parity policy" do
      fr = pair("fr", 17)
      en = pair("en", [17])
      learned = BilingualPropertyAudit.learn(snapshot: fr.merge(
        "webpages" => fr.fetch("webpages") + en.fetch("webpages")))
      assert_equal "insufficient_pairs", learned.dig("Price", "status")
      result = BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en, learned: learned)
      assert_equal "not_established", result.properties.dig("Price", "status")
    end
  end
end
