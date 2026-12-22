# frozen_string_literal: true

require "test_helper"

module ResourceLists
  # Every execution creates a fresh Danse Danse source and exercises the real
  # CreateTestCopy + coordinated collection/import pipeline in an isolated,
  # transaction-rolled-back branch test database. No persistent QA snapshot.
  class DanseDanseVirginCopyLifecycleTest < ActiveSupport::TestCase
    include ActiveJob::TestHelper
    self.fixture_table_names = []

    setup do
      # Keep the fixture's December 20 performances in the future. Host clock
      # adjustments must not affect the evidence validity of this controlled replay.
      travel_to Time.utc(2026, 12, 15, 12)
      @previous_adapter = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      @source = Website.create!(name: "Danse Danse", seedurl: "dansedanse-ca",
        graph_name: "https://example.org/danse", default_language: "fr")
      @list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
      @event_class = RdfsClass.find_or_create_by!(name: "Event")
      @props = GroupTest::REQUIRED_LABELS.to_h do |label|
        [label, Property.create!(rdfs_class: @list_class, label: label,
          uri: "urn:virgin-danse:#{label.parameterize}")]
      end
      @original_lists = %w[fr en].to_h { |lang| [lang, build_list(lang)] }
      clear_enqueued_jobs
    end

    teardown do
      ActiveJob::Base.queue_adapter = @previous_adapter
    end

    def build_list(lang)
      page = @source.webpages.create!(
        url: "https://www.dansedanse.ca/#{lang}/sitemap.xml",
        rdf_uri: "urn:danse:list:#{lang}", language: lang, rdfs_class: @list_class)
      algorithms = {
        "RDF Class" => "manual=Event",
        "Webpage URL List" => "xpath=//*[local-name()='loc']/text()",
        "URI List" => %q{%%RL-URL%%;uri="footlight"}
      }
      @props.each do |label, property|
        source = @source.sources.create!(property: property, language: lang, selected: true,
          algorithm_value: algorithms.fetch(label))
        page.statements.create!(source: source, selected_individual: true, status: "ok",
          cache: label == "RDF Class" ? "Event" : "[]")
      end
      page
    end

    def event_url(language, key)
      "https://www.dansedanse.ca/#{language == 'fr' ? 'fr/spectacles' : 'en/shows'}/#{key}"
    end

    def install_fetches(qa, keys: %w[existing new old])
      # Each independent capture advances time without relying on the host clock.
      travel 2.seconds
      qa.webpages.joins(:rdfs_class).where(rdfs_classes: { name: "ResourceList" }).each do |list|
        next unless qa.active_resource_list_language?(list.language)
        urls = keys.map { |key| event_url(list.language, key) }
        body = "<urlset>#{urls.map { |url| "<url><loc>#{url}</loc></url>" }.join}</urlset>"
        Distillator::FetchService.expects(:fetch_result).once.with { |**opts|
          opts[:url] == list.url && opts[:mode].nil?
        }.returns({
          status: :ok, body: body, raw_body: body, final_url: list.url,
          http_code: 200, headers: { content_type: "text/xml" },
          redirect_chain: [], fetch_path: "native", duration_ms: 1,
          wringer: { signals: { network_status: "ok", content_type: "xml" }, hints: [] }
        })
      end
    end

    def probe
      calls = []
      impl = Object.new
      impl.define_singleton_method(:call) do |website:, candidate:|
        raise "Wrong QA site" unless website.seedurl == "dansedansetest-ca"
        calls << candidate.discovered_url
        old = candidate.discovered_url.end_with?("/old")
        ResourceLists::EventDatesProbe::Result.new(
          status: old ? "undated" : "dated",
          dates: old ? [] : ["2026-12-20T20:00:00-05:00"],
          evidence: { "proof" => "independent fixture Dates",
            "past_event" => (old ? { "kind" => "site_past_event_marker" } : nil) })
      end
      [impl, calls]
    end

    test "paced coordinated QA refresh refuses the original website before network or mutation" do
      pacer = QaFetchPacer.new(min_interval: 3, jitter: 0, max_requests: 2)
      assert_raises(CoordinatedRefresh::Invalid) do
        CoordinatedRefresh.call(website: @source, qa_pacer: pacer)
      end
      assert_equal 0, pacer.request_count
      assert_equal 0, @source.resource_list_refresh_runs.count
    end

    test "virgin clone preserves source and runs full reversible bilingual import with proven-past filtering" do
      original_snapshot = DanseDanseParitySnapshot.capture(website: @source)
      copy_result = Websites::CreateTestCopy.call(source: @source)
      qa = copy_result.website.reload
      assert DanseDanseParitySnapshot.assert_cloned_original!(
        original: original_snapshot, qa: DanseDanseParitySnapshot.capture(website: qa),
        copy_result: copy_result)
      assert_equal "dansedansetest-ca", qa.seedurl
      assert DanseDanseKeyedPreview.eligible?(qa)
      assert_equal "shadow", qa.distillator_mode
      refute qa.refresh_scheduled?

      assert_equal 0, qa.webpages.event_pages.count
      assert_equal 0, @source.webpages.event_pages.count

      lists = @original_lists.transform_values { |page| qa.webpages.find(copy_result.webpage_map.fetch(page.id)) }
      plan = lists.values.to_h { |list| [list.id.to_s, { "mode" => "single" }] }
      qa.update!(resource_list_refresh_plan: plan, auto_pair_events: true,
        exclude_past_events: true, resource_list_language_mode: "single")
      dates_probe, calls = probe

      # First, exercise the existing one-language path. The original website
      # is intentionally untouched: only the cloned list receives new Statements.
      install_fetches(qa)
      assert_equal "imported", CoordinatedRefresh.call(website: qa, probe: dates_probe).status
      assert_equal ["fr"], qa.webpages.event_pages.distinct.pluck(:language)
      assert_equal 1, qa.resource_list_exclusions.count
      assert qa.webpages.event_pages.exists?(url: event_url("fr", "new"))
      assert_equal [event_url("fr", "existing"), event_url("fr", "new")],
        JSON.parse(lists.fetch("fr").statements.joins(source: :property)
          .find_by!(properties: { label: "Webpage URL List" }).cache)

      qa.update!(resource_list_language_mode: "bilingual")
      install_fetches(qa)
      assert_equal "imported", CoordinatedRefresh.call(website: qa, probe: dates_probe).status
      assert_equal 2, qa.resource_list_exclusions.count
      %w[existing new].each do |key|
        pair = qa.webpages.event_pages.where(url: [event_url("fr", key), event_url("en", key)])
        assert_equal 2, pair.count
        assert_equal 1, pair.distinct.count(:rdf_uri)
      end
      ids = qa.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h

      qa.update!(resource_list_language_mode: "single")
      install_fetches(qa)
      assert_equal "imported", CoordinatedRefresh.call(website: qa, probe: dates_probe).status
      assert_equal ids, qa.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h

      qa.update!(resource_list_language_mode: "bilingual")
      install_fetches(qa)
      assert_equal "imported", CoordinatedRefresh.call(website: qa, probe: dates_probe).status
      assert_equal ids, qa.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h
      assert_equal 2, qa.resource_list_exclusions.count

      install_fetches(qa)
      previous_calls = calls.length
      assert_equal "imported", CoordinatedRefresh.call(website: qa, probe: dates_probe).status
      assert_equal previous_calls, calls.length, "Unchanged bilingual config must reuse verified Dates"
      assert_equal ids, qa.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h

      # The default "all" setting is another legacy-compatible collection
      # perspective: both selected ResourceLists remain active and the identity
      # relation must be identical to the bilingual mode.
      qa.update!(resource_list_language_mode: "all")
      install_fetches(qa)
      assert_equal "imported", CoordinatedRefresh.call(website: qa, probe: dates_probe).status
      assert_equal ids, qa.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h

      qa.update!(resource_list_language_mode: "bilingual")
      install_fetches(qa)
      assert_equal "imported", CoordinatedRefresh.call(website: qa, probe: dates_probe).status
      assert_equal ids, qa.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h
      assert_equal original_snapshot, DanseDanseParitySnapshot.capture(website: @source),
        "Changing the QA language mode must not alter the original site"
      # The QA ResourceList cache/status is expected to change during refresh;
      # its baseline equality is checked only immediately after cloning.
      # Every historical Event and Source identity remains covered separately.

      # After both languages have been collected, compare independently
      # completed single-language refresh receipts. Changing the default
      # language must not change the number of current Events or their sorted
      # Dates lists, even when the URL order differs by language.
      qa.update!(resource_list_language_mode: "single", default_language: "fr")
      install_fetches(qa)
      fr_run = CoordinatedRefresh.call(website: qa, probe: dates_probe)
      assert_equal "imported", fr_run.status

      qa.update!(resource_list_language_mode: "single", default_language: "en")
      install_fetches(qa)
      en_run = CoordinatedRefresh.call(website: qa, probe: dates_probe)
      assert_equal "imported", en_run.status

      parity = LanguageRefreshParity.call(fr_run: fr_run, en_run: en_run)
      assert parity.passed?, parity.errors.inspect
      assert_equal 2, parity.counts.fetch(:fr)
      assert_equal 2, parity.counts.fetch(:en)
      assert_equal parity.dates.fetch(:fr), parity.dates.fetch(:en)
      assert_equal ids, qa.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h

      qa.update!(resource_list_language_mode: "bilingual", default_language: "fr")

      # Neither the source's RL Statements nor any of its Event identities
      # were modified by multiple import/replay cycles on the new QA copy.
      assert_equal 0, @source.webpages.event_pages.count
      assert_equal 2, @source.webpages.joins(:rdfs_class)
        .where(rdfs_classes: { name: "ResourceList" }).count
      assert_equal [], @source.resource_list_exclusions.pluck(:url)
    end
  end
end
