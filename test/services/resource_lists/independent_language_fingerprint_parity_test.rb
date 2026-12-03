# frozen_string_literal: true

require "test_helper"

module ResourceLists
  class IndependentLanguageFingerprintParityTest < ActiveSupport::TestCase
    self.fixture_table_names = []

    setup do
      @website = Website.create!(name: "Independent parity", seedurl: "independent-parity",
        graph_name: "https://example.org/independent", default_language: "fr")
      @now = Time.current
    end

    def build_run(language, keys, excluded: [], held: {}, prices: {})
      urls = (keys + excluded).uniq.map { |key| "https://example.org/#{language}/#{key}" }
      dates = keys.to_h do |key|
        ["https://example.org/#{language}/#{key}",
          { "status" => "dated", "dates" => ["2027-05-#{(key.ord % 20 + 1).to_s.rjust(2, '0')}T19:00:00-04:00"] }]
      end
      record = @website.resource_list_refresh_runs.create!(
        status: held.empty? ? "imported" : "imported_with_issues",
        created_at: @now, completed_at: @now,
        details: {
          snapshot: { status: "complete_capture",
            candidates: urls.map { |url| { "language" => language, "discovered_url" => url } } },
          excluded_urls: excluded.map { |key| "https://example.org/#{language}/#{key}" },
          held_candidates: held, date_evidence: dates
        })
      evidence = keys.reverse.to_h do |key|
        url = "https://example.org/#{language}/#{key}"
        [url, { "Price" => { "status" => "extracted", "language" => language,
              "source_url" => url, "cache" => JSON.generate(prices.fetch(key, [])) },
          "Location" => { "status" => "extracted", "language" => language,
              "source_url" => url, "cache" => JSON.generate(["Venue", "Place", ["Stage", "footlight:venue-#{key}"]]) } }]
      end
      [record, evidence]
    end

    test "different URL order matches complete Event fingerprints and known empty Price" do
      fr, fr_evidence = build_run("fr", %w[a b], excluded: %w[old])
      en, en_evidence = build_run("en", %w[b a], excluded: %w[old])
      result = IndependentLanguageFingerprintParity.call(fr_run: fr, en_run: en,
        fr_properties: fr_evidence, en_properties: en_evidence, now: @now)
      assert result.passed?, result.errors.inspect
      assert_equal({ fr: 2, en: 2, fr_excluded: 1, en_excluded: 1 }, result.counts)
      assert_equal({ "Dates" => 2, "Price" => 2, "Location" => 2 }, result.properties.fetch("en"))
      assert_equal "equal", result.composite.fetch("status")
    end

    test "unresolved historical URL holds the whole acceptance open" do
      fr, fr_evidence = build_run("fr", %w[a], excluded: %w[old])
      en, en_evidence = build_run("en", %w[a], held: { "https://example.org/en/old" => "no Dates" })
      result = IndependentLanguageFingerprintParity.call(fr_run: fr, en_run: en,
        fr_properties: fr_evidence, en_properties: en_evidence, now: @now)
      refute result.passed?
      assert result.errors.any? { |message| message.include?("fully imported") }
    end

    test "missing independent Location cannot be silently treated as same as FR" do
      fr, fr_evidence = build_run("fr", %w[a])
      en, en_evidence = build_run("en", %w[a])
      en_evidence.values.first.delete("Location")
      result = IndependentLanguageFingerprintParity.call(fr_run: fr, en_run: en,
        fr_properties: fr_evidence, en_properties: en_evidence, now: @now)
      refute result.passed?
      assert_equal 0, result.properties.dig("en", "Location")
    end

    test "independent Price difference fails even if Dates agree" do
      fr, fr_evidence = build_run("fr", %w[a])
      en, en_evidence = build_run("en", %w[a], prices: { "a" => 17 })
      result = IndependentLanguageFingerprintParity.call(fr_run: fr, en_run: en,
        fr_properties: fr_evidence, en_properties: en_evidence, now: @now)
      refute result.passed?
      assert_equal 1, result.composite.fetch("unmatched_fr")
      assert_equal 1, result.composite.fetch("unmatched_en")
    end

    test "wrong-language Property evidence is not independent proof" do
      fr, fr_evidence = build_run("fr", %w[a])
      en, en_evidence = build_run("en", %w[a])
      en_evidence.values.first.fetch("Price")["language"] = "fr"
      result = IndependentLanguageFingerprintParity.call(fr_run: fr, en_run: en,
        fr_properties: fr_evidence, en_properties: en_evidence, now: @now)
      refute result.passed?
      assert_equal 0, result.properties.dig("en", "Price")
    end
  end
end
