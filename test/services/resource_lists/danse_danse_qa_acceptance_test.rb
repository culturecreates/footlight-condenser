# frozen_string_literal: true

require "test_helper"

module ResourceLists
  class DanseDanseQaAcceptanceTest < ActiveSupport::TestCase
    self.fixture_table_names = []

    setup do
      original = Website.create!(name: "Danse Danse", seedurl: "dansedanse-ca",
        graph_name: "https://example.org/danse")
      @qa = Website.create!(name: "Danse Danse QA", seedurl: "dansedansetest-ca",
        graph_name: "https://example.org/danse-qa", default_language: "fr",
        distillator_mode: "shadow", test_copy_of_website: original)
      @list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
      @event_class = RdfsClass.find_or_create_by!(name: "Event")
      @lists = %w[fr en].map do |lang|
        @qa.webpages.create!(url: "https://www.dansedanse.ca/#{lang}/events",
          language: lang, rdf_uri: "urn:qa:list:#{lang}", rdfs_class: @list_class)
      end
      @qa.update!(resource_list_refresh_plan: @lists.to_h { |page|
        [page.id.to_s, { "mode" => "single" }] }, auto_pair_events: true,
        resource_list_language_mode: "bilingual")
      @key = "http://kg.footlight.io/resource/dansedansetest-ca_example"
      @fr = DiscoverySnapshot::Candidate.new(language: "fr",
        discovered_url: "https://www.dansedanse.ca/fr/events/example",
        fetch_url: "https://www.dansedanse.ca/fr/events/example",
        identity_url: nil, proposed_rdf_uri: @key, context: {}, observations: [])
      @en = DiscoverySnapshot::Candidate.new(language: "en",
        discovered_url: "https://www.dansedanse.ca/en/events/example",
        fetch_url: "https://www.dansedanse.ca/en/events/example",
        identity_url: nil, proposed_rdf_uri: @key, context: {}, observations: [])
    end

    def check(candidates: [@fr, @en], dates: %w[2027-03-27T20:00:00-04:00])
      snapshot = Struct.new(:status, :candidates, :errors, :digest)
        .new("complete_capture", candidates, [], "fixture-snapshot")
      discovery = mock("read-only discovery")
      discovery.expects(:call).once.with { |website:, plan:, fetch_mode:|
        website.id == @qa.id && fetch_mode == :internal && plan.pages.size == 2
      }.returns(snapshot)
      probe = mock("independent Dates probe")
      if candidates.size == 2 && candidates.map(&:language).sort == %w[en fr] &&
          candidates.map(&:proposed_rdf_uri).uniq.one?
        candidates.each do |candidate|
          probe.expects(:call).once.with(website: @qa, candidate: candidate)
            .returns(EventDatesProbe::Result.new(status: "dated", dates: dates, evidence: {}))
        end
      else
        # Invalid groups must be rejected before probing Dates. Checking the
        # absence of calls is part of this fail-closed acceptance contract.
        probe.expects(:call).never
      end
      baseline = [@qa.webpages.order(:id).pluck(:id, :url, :rdf_uri),
        Statement.order(:id).pluck(:id, :cache), @qa.reload.attributes,
        @qa.resource_list_refresh_runs.count]
      result = DanseDanseQaAcceptance.call(website: @qa, discovery: discovery, dates_probe: probe)
      assert_equal baseline, [@qa.webpages.order(:id).pluck(:id, :url, :rdf_uri),
        Statement.order(:id).pluck(:id, :cache), @qa.reload.attributes,
        @qa.resource_list_refresh_runs.count]
      result
    end

    test "read-only live acceptance recognizes independently dated paired URLs" do
      result = check
      assert_equal "passed", result.status
      assert_equal 2, result.counts.fetch(:discovered)
      assert_equal 1, result.counts.fetch(:pairs)
      assert_equal 1, result.counts.fetch(:agreed_dates)
      assert_equal @key, result.pairs.first.fetch(:identity)
      assert result.passed?
    end

    test "incomplete language pair is never accepted" do
      result = check(candidates: [@fr])
      assert_equal "needs_review", result.status
      assert result.errors.any? { |error| error.include?("Incomplete or ambiguous") }
    end

    test "stored RDF identity conflicts require review without changing records" do
      @qa.webpages.create!(url: @fr.discovered_url, rdf_uri: "urn:unexpected",
        language: "fr", rdfs_class: @event_class)
      result = check
      assert_equal "needs_review", result.status
      assert result.errors.any? { |error| error.include?("would reassign") }
    end

    test "one-language mode is blocked before fetching" do
      @qa.update!(resource_list_language_mode: "single")
      discovery = mock("discovery")
      discovery.expects(:call).never
      result = DanseDanseQaAcceptance.call(website: @qa, discovery: discovery)
      assert_equal "blocked", result.status
    end
  end
end
