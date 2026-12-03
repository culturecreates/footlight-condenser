# frozen_string_literal: true

require "test_helper"

module ResourceLists
  class LanguageRefreshParityTest < ActiveSupport::TestCase
    self.fixture_table_names = []

    setup do
      @website = Website.create!(name: "Language parity", seedurl: "language-parity",
        graph_name: "https://example.org/parity", default_language: "fr")
      @now = Time.current
    end

    def create_run(language:, dates:, excluded: [], held: {}, status: "imported",
      generated_at: @now, site: @website)
      urls = dates.keys.map { |key| "https://example.org/#{language}/shows/#{key}" }
      excluded_urls = excluded.map { |key| "https://example.org/#{language}/shows/#{key}" }
      candidates = (urls + excluded_urls).uniq.map do |url|
        { "language" => language, "discovered_url" => url,
          "proposed_rdf_uri" => "footlight:parity_#{url.split('/').last}" }
      end
      evidences = dates.to_h do |key, values|
        ["https://example.org/#{language}/shows/#{key}",
          { "status" => "dated", "dates" => values }]
      end
      site.resource_list_refresh_runs.create!(status: status, completed_at: generated_at,
        created_at: generated_at, updated_at: generated_at,
        details: { snapshot: { status: "complete_capture", candidates: candidates },
          excluded_urls: excluded_urls, held_candidates: held, date_evidence: evidences })
    end

    test "different language URLs and discovery orders pass with identical sorted complete dates" do
      dates = { "a" => %w[2027-02-03T20:00:00-05:00 2027-02-05T20:00:00-05:00],
        "b" => %w[2027-03-10T18:00:00-04:00] }
      fr = create_run(language: "fr", dates: dates)
      en = create_run(language: "en", dates: dates.to_a.reverse.to_h)
      verdict = LanguageRefreshParity.call(fr_run: fr, en_run: en, now: @now)
      assert verdict.passed?, verdict.errors.inspect
      assert_equal({ fr: 2, en: 2, fr_excluded: 0, en_excluded: 0 }, verdict.counts)
      assert_equal 3, verdict.dates.fetch(:fr).size
      assert_equal verdict.dates.fetch(:fr), verdict.dates.fetch(:en)
    end

    test "different event counts fail even when all available Dates match" do
      dates = { "a" => %w[2027-02-03T20:00:00-05:00] }
      fr = create_run(language: "fr", dates: dates.merge("b" => %w[2027-03-03T20:00:00-05:00]))
      en = create_run(language: "en", dates: dates)
      verdict = LanguageRefreshParity.call(fr_run: fr, en_run: en, now: @now)
      refute verdict.passed?
      assert_includes verdict.errors.join(" "), "Different current Event counts"
    end

    test "same total date list but dates assigned to different events fails per-event comparison" do
      fr = create_run(language: "fr", dates: {
        "a" => %w[2027-02-03T20:00:00-05:00 2027-02-05T20:00:00-05:00],
        "b" => %w[2027-03-10T18:00:00-04:00] })
      en = create_run(language: "en", dates: {
        "a" => %w[2027-02-03T20:00:00-05:00],
        "b" => %w[2027-02-05T20:00:00-05:00 2027-03-10T18:00:00-04:00] })
      verdict = LanguageRefreshParity.call(fr_run: fr, en_run: en, now: @now)
      refute verdict.passed?
      assert_equal verdict.dates.fetch(:fr), verdict.dates.fetch(:en)
      assert_includes verdict.errors, "Different per-Event Dates multisets"
    end

    test "missing or invalid Dates cannot be mistaken for a smaller matching inventory" do
      fr = create_run(language: "fr", dates: { "a" => [] })
      en = create_run(language: "en", dates: { "a" => [] })
      verdict = LanguageRefreshParity.call(fr_run: fr, en_run: en, now: @now)
      refute verdict.passed?
      assert verdict.errors.any? { |error| error.include?("Dates") }
    end

    test "a partially imported or old receipt cannot certify parity" do
      dates = { "a" => %w[2027-02-03T20:00:00-05:00] }
      fr = create_run(language: "fr", dates: dates)
      en = create_run(language: "en", dates: dates, status: "imported_with_issues")
      refute LanguageRefreshParity.call(fr_run: fr, en_run: en, now: @now).passed?
      en.update_columns(status: "imported", created_at: 3.days.ago)
      refute LanguageRefreshParity.call(fr_run: fr, en_run: en, now: @now).passed?
    end

    test "different exclusion counts and held candidates fail closed" do
      dates = { "a" => %w[2027-02-03T20:00:00-05:00] }
      fr = create_run(language: "fr", dates: dates, excluded: %w[old])
      en = create_run(language: "en", dates: dates)
      refute LanguageRefreshParity.call(fr_run: fr, en_run: en, now: @now).passed?
      en.update!(details: en.details.merge("held_candidates" => { "unpaired" => "missing dates" }))
      refute LanguageRefreshParity.call(fr_run: fr, en_run: en, now: @now).passed?
    end

    test "wrong Website cannot be compared" do
      dates = { "a" => %w[2027-02-03T20:00:00-05:00] }
      fr = create_run(language: "fr", dates: dates)
      other = Website.create!(name: "Other calendar", seedurl: "other-parity",
        graph_name: "https://example.org/other")
      en = create_run(language: "en", dates: dates, site: other)
      verdict = LanguageRefreshParity.call(fr_run: fr, en_run: en, now: @now)
      refute verdict.passed?
      assert_includes verdict.errors, "Refresh receipts belong to different Websites"
    end
  end
end
