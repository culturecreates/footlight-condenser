# frozen_string_literal: true

require "test_helper"

module ResourceLists
  class SnapshotLanguageParityTest < ActiveSupport::TestCase
    def snapshot(pairs: 2, missing_price: false, mismatch: false)
      sources = %w[Dates Price Location].each_with_index.map do |property, i|
        { "id" => i + 1, "selected" => true, "property" => property }
      end
      pages = pairs.times.flat_map do |index|
        %w[fr en].map do |language|
          price = 17 + index
          price += 3 if mismatch && language == "en" && index.zero?
          {
            "class" => "Event", "language" => language,
            "url" => "https://example.org/#{language}/#{index}",
            "rdf_uri" => "footlight:original-event-#{index}",
            "statements" => [
              { "source_id" => 1, "selected_individual" => true, "status" => "ok",
                "cache" => JSON.generate(["2027-04-#{(index + 1).to_s.rjust(2, '0')}T20:00:00-04:00"]) },
              { "source_id" => 2, "selected_individual" => true, "status" => "ok",
                "cache" => JSON.generate(missing_price && language == "fr" && index.zero? ? [] : price) },
              { "source_id" => 3, "selected_individual" => true, "status" => "ok",
                "cache" => JSON.generate([language == "fr" ? "Salle" : "Hall", "Place",
                  [language == "fr" ? "Scène" : "Stage", "footlight:venue-#{index}"]]) }
            ]
          }
        end
      end
      { "version" => 1, "seedurl" => "example-ca", "sources" => sources, "webpages" => pages }
    end

    test "vetted pairs have equal Date Price Location fingerprints independent of list order" do
      data = snapshot
      data["webpages"].reverse!
      report = SnapshotLanguageParity.call(snapshot: data)
      assert_equal "consistent", report.fetch("status"), report.inspect
      assert_equal 2, report.fetch("stored_bilingual_pairs")
      assert_equal({ "fr" => 2, "en" => 2 }, report.fetch("event_webpages"))
      assert_equal "equal", report.dig("comparison", "composite", "status")
      assert_equal "observed_invariant", report.dig("invariants", "Location", "status")
    end

    test "source inventory separates EN-specific Sources from shared fallback without exposing DSL" do
      data = snapshot
      data["sources"].find { |row| row["property"] == "Dates" }["language"] = ""
      data["sources"].find { |row| row["property"] == "Price" }["language"] = "fr"
      data["sources"].find { |row| row["property"] == "Location" }["language"] = "en"
      report = SnapshotLanguageParity.call(snapshot: data)
      assert_equal 1, report.dig("source_inventory", "Dates", "en", "selected_shared")
      assert_equal true, report.dig("source_inventory", "Dates", "en", "fallback_to_shared")
      assert_equal 0, report.dig("source_inventory", "Price", "en", "effective_source_count")
      assert_equal 1, report.dig("source_inventory", "Location", "en", "selected_specific")
      refute report.to_json.include?("xpath=")
    end

    test "single vetted pair is not enough to establish general language invariance" do
      report = SnapshotLanguageParity.call(snapshot: snapshot(pairs: 1))
      assert_equal "insufficient_evidence", report.fetch("status")
      assert_equal "insufficient_pairs", report.dig("invariants", "Dates", "status")
    end

    test "known empty Price versus numeric Price is not falsely equivalent" do
      report = SnapshotLanguageParity.call(snapshot: snapshot(missing_price: true))
      assert_equal "insufficient_evidence", report.fetch("status")
      assert_equal "not_demonstrated", report.dig("invariants", "Price", "status")
      assert_equal 1, report.dig("invariants", "Price", "different")
      assert_equal "not_established", report.dig("comparison", "composite", "status")
    end

    test "disagreeing price cannot establish bilingual parity" do
      report = SnapshotLanguageParity.call(snapshot: snapshot(mismatch: true))
      assert_equal "insufficient_evidence", report.fetch("status")
      assert_equal "not_demonstrated", report.dig("invariants", "Price", "status")
      assert_equal 1, report.dig("invariants", "Price", "different")
    end
  end
end
