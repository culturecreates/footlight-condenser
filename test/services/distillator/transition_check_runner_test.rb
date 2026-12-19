require "test_helper"
require "minitest/mock"

class Distillator::TransitionCheckRunnerTest < ActiveSupport::TestCase
  include WebMock::API
  setup { WebMock.reset! }
  FetchResult = Struct.new(:cache, :transport_success_value, :content_success_value, :blocking_issue_key, :cache_hit,
    :signals, :scrape_date, :http_response_code, keyword_init: true) do
    def transport_success?
      transport_success_value
    end

    def content_success?
      content_success_value
    end
  end

  class FakeRefreshRunner
    def initialize(result = [])
      @result = result
      @calls = []
    end

    attr_reader :calls

    def call(**kwargs)
      @calls << kwargs
      @result
    end
  end

  class FakeExportService
    def initialize(actual:, expected:)
      @actual = actual
      @expected = expected
    end

    def call(seedurl:)
      @actual
    end

    def production_equivalent(seedurl:)
      @expected
    end
  end

  test "a memory limit breach keeps partial evidence out of the completed report" do
    website = build_website
    memory = Distillator::TransitionMemory.new(limit_mib: "900")
    memory.stubs(:process_metrics).returns({ rss_kib: 520 * 1024 }, { rss_kib: 900 * 1024 })

    assert_raises(Distillator::TransitionMemory::LimitExceeded) do
      Distillator::TransitionCheckRunner.call(website: website, memory: memory,
        fetch_cache_store: FakeFetchCacheStore.new({}), cache_compare: fake_cache_compare_for(website))
    end

    run = website.latest_transition_run
    assert_equal "failed", run.status
    assert_includes run.error_message, "configured limit 900 MiB"
    assert_empty website.latest_transition_evidences_by_kind
    assert_equal "shadow", website.reload.distillator_mode
  end

  test "cancellation during a fetch stops before requesting the paired snapshot" do
    website = build_website
    mark_publishable(website.webpages.sole)
    requested = false
    fetcher = Object.new
    fetcher.define_singleton_method(:fetch) do |**|
      requested = true
      nil
    end
    comparison = mock("Wringer snapshot comparison")
    comparison.expects(:call).never
    cancellation_check = -> {
      raise Distillator::TransitionRun::Cancelled, Distillator::TransitionRun::CANCELLED_MESSAGE if requested
    }

    assert_raises(Distillator::TransitionRun::Cancelled) do
      Distillator::TransitionCheckRunner.call(website: website, cancellation_check: cancellation_check,
        fetch_cache_store: fetcher, cache_compare: comparison)
    end

    assert_equal "failed", website.latest_transition_run.status
    assert_empty website.latest_transition_run.transition_evidences
  end

  test "an all-pages check resumes at its durable cursor and exports only after full coverage" do
    website = build_website
    first = website.webpages.sole
    pages = [first] + 10.times.map do |index|
      website.webpages.create!(url: "#{first.url}/#{index}", language: first.language,
        rdf_uri: "rdf:checkpoint:#{index}", rdfs_class: first.rdfs_class)
    end
    create_selected_statement(first, status: "ok")
    cache = Distillator::FetchCache.find_by!(normalized_url: first.url)
    fetcher = fake_fetch_cache_store_for(website, cache)
    check = fake_transition_check_service(website: website, cache: cache, representative_webpages: pages)
    export = FakeExportService.new(actual: '{"@id":"https://example.org/event"}', expected: '{"@id":"https://example.org/event"}')
    export.expects(:call).once.with(seedurl: website.seedurl).returns('{"@id":"https://example.org/event"}')
    run = Distillator::TransitionRun.request!(website: website, options: { sample_mode: "all", strictness: "strict" }).run
    perform = -> do
      reloaded = Distillator::TransitionRun.find(run.id)
      reloaded.execute(resumable: true) do
        Distillator::TransitionCheckRunner.call(website: website, transition_run: reloaded, fetch_cache_store: fetcher,
          transition_check_service: check, cache_compare: fake_cache_compare_for(website), export_service: export)
      end
    end

    assert_equal Distillator::TransitionRun::CONTINUE, perform.call
    assert_equal "running", run.reload.status
    assert_equal [[0, 10]], run.transition_checkpoints.pluck(:offset, :page_count)
    assert_empty run.transition_evidences

    interruption = Class.new(Exception)
    assert_raises(interruption) { run.execute(resumable: true) { raise interruption } }
    assert_equal "running", run.reload.status
    assert_equal [[0, 10]], run.transition_checkpoints.pluck(:offset, :page_count)

    assert_equal Distillator::TransitionRun::CONTINUE, perform.call
    assert_equal [[0, 10], [10, 1]], run.transition_checkpoints.order(:offset).pluck(:offset, :page_count)
    assert_empty run.transition_evidences

    result = perform.call
    assert_equal "completed", run.reload.status
    assert_empty run.transition_checkpoints
    assert_equal pages.map(&:url), fetcher.calls.map { |call| call[:uri] }
    assert_equal "checked", result.records.fetch(:statement_delta).status
    assert_equal 11, result.records.fetch(:statement_delta).details.fetch("compared_webpage_count")
    assert_equal "checked", result.records.fetch(:export_diff).status
  end

  test "fetch and statement comparison reuse the applicable sources within each class and language" do
    website = build_website
    page = website.webpages.sole
    same_profile = website.webpages.create!(url: "#{page.url}/other", language: "en", rdf_uri: "rdf:other", rdfs_class: page.rdfs_class)
    french = website.webpages.create!(url: "#{page.url}/fr", language: "fr", rdf_uri: "rdf:fr", rdfs_class: page.rdfs_class)
    place = website.webpages.create!(url: "#{page.url}/place", language: "en", rdf_uri: "rdf:place", rdfs_class: rdfs_classes(:place))
    pages = [page, same_profile, french, place]
    event_property = Property.create!(label: "Event fixture", rdfs_class: page.rdfs_class, value_datatype: "MyString", uri: "https://example.org/event")
    place_property = Property.create!(label: "Place fixture", rdfs_class: place.rdfs_class, value_datatype: "MyString", uri: "https://example.org/place")
    website.sources.create!(property: event_property, language: "", selected: true, render_js: false, algorithm_value: "manual=Event")
    website.sources.create!(property: event_property, language: "fr", selected: true, render_js: true, algorithm_value: "manual=Événement")
    website.sources.create!(property: event_property, language: "en", selected: false, render_js: false, algorithm_value: "manual=Alternate")
    website.sources.create!(property: place_property, language: "en", selected: true, render_js: true, algorithm_value: "manual=Place")
    cache = Distillator::FetchCache.find_by!(normalized_url: page.url)
    fetcher = fake_fetch_cache_store_for(website, cache)
    lookup = Statements::RefreshWebpageStatementsService.method(:sources_for_webpage)
    counts = Hash.new(0)
    track = ->(webpage, **options) do
      counts[[webpage.rdfs_class.name, webpage.language]] += 1
      lookup.call(webpage, **options)
    end

    result = Statements::RefreshWebpageStatementsService.stub(:sources_for_webpage, track) do
      Distillator::TransitionCheckRunner.call(website: website, fetch_cache_store: fetcher,
        transition_check_service: fake_transition_check_service(website: website, cache: cache, representative_webpages: pages),
        cache_compare: fake_cache_compare_for(website), export_service: FakeExportService.new(actual: '{}', expected: '{}'))
    end

    assert_equal({ ["Event", "en"] => 1, ["Event", "fr"] => 1, ["Place", "en"] => 1 }, counts)
    assert_equal [false, false, true, true], fetcher.calls.map { |call| call[:render_js] }
    assert_equal 4, result.records[:statement_delta].details.fetch("statements_compared_count")
  end

  test "records current fetch error even when a last good body remains in the operational cache" do
    website = build_website
    mark_publishable(website.webpages.sole)
    cache = Distillator::FetchCache.find_by!(normalized_url: website.webpages.first.url)
    cache.update!(signals: { "network_status" => "failed", "transport_success" => false, "content_success" => false })
    failure = Distillator::FetchCacheStore::Result.new(cache: cache, cache_hit: false, body: cache.html,
      signals: cache.signals, fetch_error: { error_type: "TimeoutError", error: "Connection timed out" }, hints: ["timeout"])
    result = Distillator::TransitionCheckRunner.call(website: website,
      fetch_cache_store: FakeFetchCacheStore.new(cache.normalized_url => failure),
      cache_compare: fake_cache_compare_for(website), export_service: FakeExportService.new(actual: '{}', expected: '{}'))
    row = result.records[:fetch_parity].details["representative_url_results"].first
    assert_equal "failed", row["fetch_status"]
    assert_includes row["condenser_error"], "TimeoutError"
    assert_includes row["condenser_error"], "Connection timed out"
  end

  class FakeFetchCacheStore
    def initialize(results_by_url)
      @results_by_url = results_by_url
      @calls = []
    end

    attr_reader :calls

    def fetch(uri:, **options)
      @calls << options.merge(uri: uri)
      @results_by_url.fetch(uri)
    end
  end

  class FakeCacheCompare
    attr_reader :calls

    def initialize(results_by_url)
      @results_by_url = results_by_url
      @calls = []
    end

    def call(uri:, **options)
      @calls << options.merge(uri: uri)
      @results_by_url[uri]
    end
  end

  test "active verification uses website mode and rejects a legacy fallback despite HTTP success" do
    website = build_website
    mark_publishable(website.webpages.sole)
    website.update_column(:distillator_mode, "active")
    cache = Distillator::FetchCache.find_by!(normalized_url: website.webpages.first.url)
    %w[native legacy].each do |path|
      fetcher = FakeFetchCacheStore.new(cache.normalized_url => Distillator::FetchCacheStore::Result.new(
        cache: cache, cache_hit: false, body: cache.html, signals: { transport_success: true, content_success: true }, fetch_path: path))
      result = Distillator::TransitionCheckRunner.call(website: website, verify_active_path: true,
        fetch_cache_store: fetcher, cache_compare: fake_cache_compare_for(website),
        export_service: FakeExportService.new(actual: '{}', expected: '{}'))
      assert_nil fetcher.calls.first[:mode]
      assert_equal true, fetcher.calls.first[:force_scrape]
      row = result.records[:fetch_parity].details["representative_url_results"].first
      assert_equal path == "native" ? "passed" : "failed", row["fetch_status"]
      assert_equal "active_path_did_not_use_condenser", row["fetch_reason"] if path == "legacy"
      assert_equal true, result.records[:fetch_parity].details["active_path_verification"]
      assert_equal "completed", website.latest_transition_run.progress["phase"]
    end
  end

  test "automated prechecks cannot certify two Wringer fallbacks as native parity" do
    website = build_website
    mark_publishable(website.webpages.sole)
    cache = Distillator::FetchCache.find_by!(normalized_url: website.webpages.first.url)
    fetcher = FakeFetchCacheStore.new(cache.normalized_url => Distillator::FetchCacheStore::Result.new(
      cache: cache, cache_hit: false, body: cache.html, signals: { transport_success: true, content_success: true }, fetch_path: "legacy"))
    result = Distillator::TransitionCheckRunner.call(website: website, require_native_path: true,
      fetch_cache_store: fetcher, cache_compare: fake_cache_compare_for(website),
      export_service: FakeExportService.new(actual: '{}', expected: '{}'))
    assert_equal "internal", fetcher.calls.first[:mode]
    assert_equal "failed", result.records[:fetch_parity].status
    assert_equal "native_fetch_not_established", result.records[:fetch_parity].details["representative_url_results"].first["fetch_reason"]
  end

  test "creates checked statement and export evidence from real transition checks without changing rollout mode" do
    website = build_website(with_webpage: false)
    cache = create_cache(website, signals: { "transport_success" => true, "content_success" => true })
    create_selected_statement(website.webpages.first, status: "ok")
    website.sources.joins(:property).find_by!(properties: { label: "Location" })
      .property.update!(value_datatype: "xsd:anyURI", expected_class: "Place")
    HTTParty.expects(:get).never
    export_json = '[{"@id":"event:1","name":"Title"}]'

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      refresh_runner: FakeRefreshRunner.new,
      export_service: FakeExportService.new(actual: export_json, expected: export_json),
      transition_check_service: fake_transition_check_service(website: website, cache: cache),
      fetch_cache_store: fake_fetch_cache_store_for(website, cache),
      cache_compare: fake_cache_compare_for(website)
    ).call

    assert_equal "shadow", website.reload.distillator_mode
    assert_equal %w[export_diff fetch_parity statement_delta], result.records.keys.map(&:to_s).sort
    assert_equal %w[export_diff fetch_parity statement_delta], website.transition_evidences.order(:check_kind).pluck(:check_kind)
    assert_equal "checked", result.records[:fetch_parity].status
    assert_equal "checked", result.records[:statement_delta].status
    assert_equal "checked", result.records[:export_diff].status
    performance = result.records[:export_diff].details.fetch("performance")
    assert_equal %w[export fetch selection statements], performance.fetch("phases_ms").keys.sort
    assert_operator performance["total_ms"], :>=, 0
    refute performance.key?("reconciliation")
    assert performance["slowest_sources"].any?
    assert_equal cache.normalized_url, result.records[:fetch_parity].url
    assert_equal 0, result.records[:statement_delta].statement_delta
    assert_equal 0, result.records[:export_diff].rdf_added_count
    assert_equal 0, result.records[:export_diff].rdf_removed_count
    assert_equal 1, result.records[:statement_delta].details["representative_webpage_count"]
    assert_equal 1, result.records[:statement_delta].details["candidate_webpage_count"]
    assert_equal ["https://runner-site.example/event"], result.records[:statement_delta].details["representative_webpages"]
    assert_equal 0, result.records[:statement_delta].details["statements_refreshed_count"]
    assert_equal "paired_dsl", result.records[:statement_delta].details["comparison_basis"]
    assert_equal "before_reconciliation", result.records[:statement_delta].details["value_stage"]
    assert_operator result.records[:statement_delta].details["statements_compared_count"], :>, 0
    assert_empty result.records[:statement_delta].details["statement_artifacts"]
    refute_includes result.records[:fetch_parity].details["representative_url_results"].first.keys, "html_pair"
    assert_equal "completed", website.latest_transition_run.status
    assert_equal "current export vs production-equivalent export", result.records[:export_diff].details["export_basis"]
    assert_equal true, result.records[:export_diff].details["export_compared"]

    assert_difference("Distillator::TransitionEvidence.count", 3) do
      Distillator::TransitionCheckRunner.new(
        website: website,
        refresh_runner: FakeRefreshRunner.new,
        export_service: FakeExportService.new(actual: export_json, expected: export_json),
        transition_check_service: fake_transition_check_service(website: website, cache: cache),
        fetch_cache_store: fake_fetch_cache_store_for(website, cache), cache_compare: fake_cache_compare_for(website)
      ).call
    end
  end

  test "failed fetch records failed fetch check" do
    website = build_website(with_webpage: false)
    cache = create_cache(website, signals: { "transport_success" => false, "content_success" => false }, health_status: "attempt_failed")

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      transition_check_service: fake_transition_check_service(website: website, cache: cache, fetch: :failed),
      fetch_cache_store: fake_fetch_cache_store_for(website, cache, transport_success: false, content_success: false, blocking_issue_key: "cache_health_failed"),
      cache_compare: fake_cache_compare_for(website)
    ).call

    assert_equal "failed", result.records[:fetch_parity].status
    assert_equal "pending", result.records[:statement_delta].status
    assert_equal "fetch_failed_before_statement_refresh", result.records[:statement_delta].details["reason"]
    assert_equal 0, result.records[:statement_delta].details["statements_refreshed_count"]
    assert_equal "pending", result.records[:export_diff].status
    assert_equal "fetch_failed_before_export_comparison", result.records[:export_diff].details["reason"]
    assert_equal "Transition check incomplete: fetch failed, statements not evaluated, export blocked by fetch", result.flash_message
  end

  test "export diff records failed counts when comparison differs" do
    website = build_website(with_webpage: false)
    cache = create_cache(website, signals: { "transport_success" => true, "content_success" => true })
    create_selected_statement(website.webpages.first, status: "ok")

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      refresh_runner: FakeRefreshRunner.new,
      export_service: FakeExportService.new(
        actual: '<http://example.org/events/1> <http://schema.org/name> "Actual" .',
        expected: <<~NQUADS
          <http://example.org/events/1> <http://schema.org/name> "Expected" .
          <http://example.org/events/2> <http://schema.org/name> "Added" .
        NQUADS
      ),
      transition_check_service: fake_transition_check_service(website: website, cache: cache),
      fetch_cache_store: fake_fetch_cache_store_for(website, cache),
      cache_compare: fake_cache_compare_for(website)
    ).call

    assert_equal "failed", result.records[:export_diff].status
    assert_equal "failed", result.records[:export_diff].export_diff_status
    assert_operator result.records[:export_diff].rdf_added_count, :>, 0
    assert_operator result.records[:export_diff].rdf_removed_count, :>, 0
    assert_equal true, result.records[:export_diff].details["export_compared"]
  end

  test "checks record pending reasons when no representative webpages exist" do
    website = build_website(with_webpage: false)
    result = Distillator::TransitionCheckRunner.new(
      website: website,
      refresh_runner: FakeRefreshRunner.new,
      export_service: FakeExportService.new(actual: "[]", expected: "[]"),
      transition_check_service: fake_transition_check_service(website: website, cache: nil, representative_webpages: [], representative_webpage_count: 0, candidate_webpage_count: 0),
      fetch_cache_store: fake_fetch_cache_store_for(website, nil),
      cache_compare: fake_cache_compare_for(website)
    ).call

    assert_equal "pending", result.records[:fetch_parity].status
    assert_equal "no_representative_webpages", result.records[:fetch_parity].details["reason"]
    assert_equal "pending", result.records[:statement_delta].status
    assert_equal "no_representative_webpages", result.records[:statement_delta].details["reason"]
    assert_equal 0, result.records[:statement_delta].details["representative_webpage_count"]
    assert_equal "pending", result.records[:export_diff].status
    assert_equal "no_representative_webpages", result.records[:export_diff].details["reason"]
    assert_equal 0, result.records[:export_diff].details["representative_webpage_count"]
  end

  test "statement check records inconclusive when representative webpages have no selected statements" do
    website = build_website(with_webpage: false)
    cache = create_cache(website, signals: { "transport_success" => true, "content_success" => true })
    export_json = '[{"@id":"event:1","name":"Title"}]'

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      refresh_runner: FakeRefreshRunner.new,
      export_service: FakeExportService.new(actual: export_json, expected: export_json),
      transition_check_service: fake_transition_check_service(website: website, cache: cache),
      fetch_cache_store: fake_fetch_cache_store_for(website, cache),
      cache_compare: fake_cache_compare_for(website)
    ).call

    assert_equal "pending", result.records[:statement_delta].status
    assert_equal "paired_extraction_inconclusive", result.records[:statement_delta].details["reason"]
    assert_equal 0, result.records[:statement_delta].details["statements_refreshed_count"]
    assert_equal 0, result.records[:statement_delta].details["statements_failed_count"]
    assert_equal "Transition check incomplete: fetch checked, statements inconclusive, export checked", result.flash_message
  end

  test "fetch parity records review-needed difference without classifying it as fetch failure" do
    website = build_website(with_webpage: false)
    cache = create_cache(website, signals: { "transport_success" => true, "content_success" => true })
    create_selected_statement(website.webpages.first, status: "ok")
    export_json = '[{"@id":"event:1","name":"Title"}]'

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      refresh_runner: FakeRefreshRunner.new,
      export_service: FakeExportService.new(actual: export_json, expected: export_json),
      transition_check_service: fake_transition_check_service(
        website: website,
        cache: cache,
        comparison: {
          legacy_cache: { html: "<html>ok</html>" },
        legacy_source: "remote_wringer",
          legacy_lookup_status: "ok",
          legacy_lookup_error: nil,
          condenser_source: "local_fetch_cache",
          missing: { legacy: false, condenser: false },
          summary: {
            blocking_regressions: [],
            metadata_only_diffs: [],
            review_needed_diffs: [:content_type],
            unknown_diffs: []
          }
        }
      ),
      fetch_cache_store: fake_fetch_cache_store_for(website, cache),
      cache_compare: fake_cache_compare_for(website, website.webpages.first.url => {
        legacy_cache: { html: "<html>ok</html>" },
        legacy_source: "remote_wringer",
        legacy_lookup_status: "ok",
        legacy_lookup_error: nil,
        condenser_source: "local_fetch_cache",
        missing: { legacy: false, condenser: false },
        summary: {
          blocking_regressions: [],
          metadata_only_diffs: [],
          review_needed_diffs: [:content_type],
          unknown_diffs: []
        }
      })
    ).call

    assert_equal "checked", result.records[:fetch_parity].status
    assert_equal "review_needed_difference", result.records[:fetch_parity].details["reason"]
    assert_equal "operator", result.records[:fetch_parity].details["comparison_policy"]
  end

  test "fetch parity records metadata-only difference as checked metadata notes" do
    website = build_website(with_webpage: false)
    cache = create_cache(website, signals: { "transport_success" => true, "content_success" => true })
    create_selected_statement(website.webpages.first, status: "ok")
    export_json = '[{"@id":"event:1","name":"Title"}]'

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      refresh_runner: FakeRefreshRunner.new,
      export_service: FakeExportService.new(actual: export_json, expected: export_json),
      transition_check_service: fake_transition_check_service(
        website: website,
        cache: cache,
        comparison: {
          legacy_cache: { html: "<html>ok</html>" },
        legacy_source: "remote_wringer",
          legacy_lookup_status: "ok",
          legacy_lookup_error: nil,
          condenser_source: "local_fetch_cache",
          missing: { legacy: false, condenser: false },
          summary: {
            blocking_regressions: [],
            metadata_only_diffs: [:redirect_chain],
            review_needed_diffs: [],
            unknown_diffs: []
          }
        }
      ),
      fetch_cache_store: fake_fetch_cache_store_for(website, cache),
      cache_compare: fake_cache_compare_for(website, website.webpages.first.url => {
        legacy_cache: { html: "<html>ok</html>" },
        legacy_source: "remote_wringer",
        legacy_lookup_status: "ok",
        legacy_lookup_error: nil,
        condenser_source: "local_fetch_cache",
        missing: { legacy: false, condenser: false },
        summary: {
          blocking_regressions: [],
          metadata_only_diffs: [:redirect_chain],
          review_needed_diffs: [],
          unknown_diffs: []
        }
      })
    ).call

    assert_equal "checked", result.records[:fetch_parity].status
    assert_equal "metadata_only_difference", result.records[:fetch_parity].details["reason"]
    assert_equal "operator", result.records[:fetch_parity].details["comparison_policy"]
  end

  test "fetch parity stores per-url results and does not classify compare failures as fetch failures" do
    website = build_website(with_webpage: false)
    first = website.webpages.create!(url: "https://runner-site.example/one", language: "en", rdf_uri: "rdf:one", rdfs_class: rdfs_classes(:one))
    second = website.webpages.create!(url: "https://runner-site.example/two", language: "en", rdf_uri: "rdf:two", rdfs_class: rdfs_classes(:one))
    third = website.webpages.create!(url: "https://runner-site.example/three", language: "en", rdf_uri: "rdf:three", rdfs_class: rdfs_classes(:one))
    cache = Distillator::FetchCache.create!(
      uri_key: CGI.escape(first.url),
      normalized_url: first.url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: { "transport_success" => true, "content_success" => true },
      final_url: first.url,
      health_status: "healthy"
    )
    create_selected_statement(first, status: "ok")
    create_selected_statement(second, status: "ok")
    create_selected_statement(third, status: "ok")
    export_json = '[{"@id":"event:1","name":"Title"}]'

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      refresh_runner: FakeRefreshRunner.new,
      export_service: FakeExportService.new(actual: export_json, expected: export_json),
      transition_check_service: fake_transition_check_service(
        website: website,
        cache: cache,
        representative_webpages: [first, second, third]
      ),
      fetch_cache_store: FakeFetchCacheStore.new(
        first.url => fetch_result_for(cache: cache),
        second.url => fetch_result_for(cache: cache),
        third.url => fetch_result_for(cache: cache)
      ),
      cache_compare: FakeCacheCompare.new(
        first.url => { legacy_lookup_status: "ok", missing: { legacy: false, condenser: false }, summary: { blocking_regressions: [], metadata_only_diffs: [], review_needed_diffs: [], unknown_diffs: [] } },
        second.url => { legacy_lookup_status: "ok", missing: { legacy: false, condenser: false }, summary: { blocking_regressions: [:html_sha256], metadata_only_diffs: [], review_needed_diffs: [], unknown_diffs: [] } },
        third.url => { legacy_lookup_status: "unreachable", legacy_lookup_error: "timeout", missing: { legacy: false, condenser: false }, summary: { blocking_regressions: [], metadata_only_diffs: [], review_needed_diffs: [], unknown_diffs: [] } }
      )
    ).call

    representative_results = result.records[:fetch_parity].details["representative_url_results"]
    assert_equal 3, representative_results.size
    assert_equal %w[passed failed failed].sort, [result.records[:fetch_parity].details["representative_url_results"][0]["comparison_status"], result.records[:fetch_parity].details["representative_url_results"][1]["comparison_status"], result.records[:fetch_parity].status].map(&:to_s).sort
    assert_equal "cache_compare_blocking_regression", result.records[:fetch_parity].details["reason"]
    assert_equal "cache_compare", result.records[:fetch_parity].details["failed_layer"]
    assert_equal 1, result.records[:fetch_parity].details["affected_url_count"]
    refute_equal "cache_health_failed", result.records[:fetch_parity].details["reason"]
  end

  test "partial representative fetch failure blocks statement and export coverage only for the failed url" do
    website = build_website(with_webpage: false)
    first = website.webpages.create!(url: "https://runner-site.example/one", language: "en", rdf_uri: "rdf:one", rdfs_class: rdfs_classes(:one))
    second = website.webpages.create!(url: "https://runner-site.example/two", language: "en", rdf_uri: "rdf:two", rdfs_class: rdfs_classes(:one))
    third = website.webpages.create!(url: "https://runner-site.example/three", language: "en", rdf_uri: "rdf:three", rdfs_class: rdfs_classes(:one))
    cache = Distillator::FetchCache.create!(
      uri_key: CGI.escape(first.url),
      normalized_url: first.url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: { "transport_success" => true, "content_success" => true },
      final_url: first.url,
      health_status: "healthy"
    )
    [first, second, third].each { |webpage| create_selected_statement(webpage, status: "ok") }
    export_json = '[{"@id":"event:1","name":"Title"}]'

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      refresh_runner: FakeRefreshRunner.new,
      export_service: FakeExportService.new(actual: export_json, expected: export_json),
      transition_check_service: fake_transition_check_service(
        website: website,
        cache: cache,
        representative_webpages: [first, second, third]
      ),
      fetch_cache_store: FakeFetchCacheStore.new(
        first.url => fetch_result_for(cache: cache),
        second.url => fetch_result_for(cache: cache),
        third.url => fetch_result_for(cache: cache, transport_success: false, content_success: false, blocking_issue_key: "cache_health_failed")
      ),
      cache_compare: fake_cache_compare_for(website)
    ).call

    assert_equal "failed", result.records[:fetch_parity].status
    assert_equal "fetch", result.records[:fetch_parity].details["failed_layer"]
    assert_equal 1, result.records[:fetch_parity].details["affected_url_count"]

    assert_equal "pending", result.records[:statement_delta].status
    assert_equal "partial_fetch_failed_before_statement_refresh", result.records[:statement_delta].details["reason"]
    assert_equal(
      {
        first.url => "passed",
        second.url => "passed",
        third.url => "blocked_by_fetch"
      },
      result.records[:statement_delta].details["representative_url_statement_results"].to_h { |row| [row["url"], row["status"]] }
    )

    assert_equal "pending", result.records[:export_diff].status
    assert_equal false, result.records[:export_diff].export_diff_checked
    assert_equal "partial", result.records[:export_diff].export_diff_status
    assert_equal "partial_fetch_failed_before_export_comparison", result.records[:export_diff].details["reason"]
    assert_equal false, result.records[:export_diff].details["export_compared"]
    assert_equal true, result.records[:export_diff].details["graph_diff_performed"]
    assert_equal(
      {
        first.url => "checked",
        second.url => "checked",
        third.url => "blocked_by_fetch"
      },
      result.records[:export_diff].details["representative_url_export_results"].to_h { |row| [row["url"], row["status"]] }
    )
    # Do not collapse duplicate rows into a URL-keyed hash before checking coverage.
    [[:statement_delta, "representative_url_statement_results"], [:export_diff, "representative_url_export_results"]].each do |phase, key|
      rows = result.records.fetch(phase).details.fetch(key)
      assert_equal 3, rows.length, "#{phase} must contain exactly one outcome per selected Webpage"
      assert_equal [first.id, second.id, third.id], rows.pluck("webpage_id")
    end
    assert_equal "Transition check incomplete: fetch failed, statements inconclusive, export inconclusive", result.flash_message
  end

  test "a missing representative fetch receipt is not counted as acquired or export verified" do
    website = build_website
    first = website.webpages.sole
    second = website.webpages.create!(url: "#{first.url}/missing", language: "en",
      rdf_uri: "rdf:missing-receipt", rdfs_class: first.rdfs_class)
    pages = [first, second]
    pages.each { |page| mark_publishable(page) }
    cache = Distillator::FetchCache.find_by!(normalized_url: first.url)
    runner = Distillator::TransitionCheckRunner.new(website: website,
      fetch_cache_store: fake_fetch_cache_store_for(website, cache),
      cache_compare: fake_cache_compare_for(website),
      transition_check_service: fake_transition_check_service(website: website, cache: cache, representative_webpages: pages),
      export_service: FakeExportService.new(actual: '[{"@id":"event:1"}]', expected: '[{"@id":"event:1"}]'))
    collect = runner.method(:collect_representative_url_results)
    # Simulate a lost receipt at the collection boundary, not a publisher failure.
    result = runner.stub(:collect_representative_url_results, ->(selected, policy, **options) {
      collect.call(selected.first(1), policy, **options)
    }) { runner.call }

    fetch = result.records.fetch(:fetch_parity)
    assert_not_equal "checked", fetch.status
    rows = fetch.details.fetch("representative_url_results")
    assert_equal pages.map(&:id), rows.pluck("webpage_id")
    assert_equal false, rows.last.fetch("attempted_condenser_fetch")
    assert_equal "missing_fetch_evidence", rows.last.fetch("fetch_reason")
    assert_nil rows.last["http_response_code"]
    statements = result.records.fetch(:statement_delta)
    assert_equal "pending", statements.status
    assert_equal pages.map(&:id), statements.details.fetch("representative_url_statement_results").pluck("webpage_id")
    export = result.records.fetch(:export_diff)
    assert_equal "pending", export.status
    assert_equal false, export.export_diff_checked
    assert_equal pages.map(&:id), export.details.fetch("representative_url_export_results").pluck("webpage_id")
    assert_equal "blocked_by_fetch", export.details.fetch("representative_url_export_results").last.fetch("status")
  end

  test "duplicate mismatched and invalid fetch receipts cannot establish coverage" do
    page_class = Struct.new(:id, :url)
    pages = [page_class.new(1, "https://example.org/one"), page_class.new(2, "https://example.org/two")]
    good = { webpage_id: 1, url: pages.first.url, fetch_status: "passed", attempted_condenser_fetch: true, http_response_code: 200 }
    other = good.merge(webpage_id: 2, url: pages.last.url)
    runner = Distillator::TransitionCheckRunner.allocate
    cases = {
      "duplicate_fetch_evidence" => [other, other.merge(fetch_status: "failed")],
      "fetch_evidence_identity_mismatch" => [other.merge(url: pages.first.url)],
      "invalid_fetch_evidence" => [other.merge(fetch_status: "unknown")]
    }
    cases.each do |reason, bad_rows|
      rows = runner.send(:account_fetch_receipts, pages, bad_rows + [good])
      assert_equal pages.map(&:id), rows.pluck(:webpage_id), reason
      assert_equal good, rows.first, reason
      assert_equal pages.last.url, rows.last[:url], reason
      assert_equal reason, rows.last[:fetch_reason]
      assert_equal "failed", rows.last[:fetch_status]
      assert_equal false, rows.last[:attempted_condenser_fetch]
      assert_equal false, rows.last[:comparison_performed]
      assert_nil rows.last[:http_response_code]
      assert_nil rows.last[:html_pair]
      fetched, failed = runner.send(:partition_representative_webpages, pages, rows)
      assert_equal [pages.first], fetched
      assert_equal [2], failed.pluck(:webpage_id)
    end
    assert_raises(Distillator::TransitionRun::ConfigurationChanged) do
      runner.send(:account_fetch_receipts, pages, [good, other.merge(webpage_id: 3)])
    end
    assert_raises(Distillator::TransitionRun::ConfigurationChanged) do
      runner.send(:account_fetch_receipts, [pages.first, pages.first], [good])
    end
  end

  test "a corrupted checkpoint Statement identity prevents final evidence and export" do
    website = build_website
    first = website.webpages.sole
    pages = [first] + 10.times.map do |index|
      website.webpages.create!(url: "#{first.url}/#{index}", language: first.language,
        rdf_uri: "rdf:checkpoint-corrupt:#{index}", rdfs_class: first.rdfs_class)
    end
    create_selected_statement(first, status: "ok")
    cache = Distillator::FetchCache.find_by!(normalized_url: first.url)
    fetcher = fake_fetch_cache_store_for(website, cache)
    check = fake_transition_check_service(website: website, cache: cache, representative_webpages: pages)
    export = FakeExportService.new(actual: '{"@id":"https://example.org/event"}', expected: '{"@id":"https://example.org/event"}')
    export.expects(:call).never
    export.expects(:production_equivalent).never
    run = Distillator::TransitionRun.request!(website: website, options: { sample_mode: "all", strictness: "strict" }).run
    perform = -> do
      reloaded = Distillator::TransitionRun.find(run.id)
      reloaded.execute(resumable: true) do
        Distillator::TransitionCheckRunner.call(website: website, transition_run: reloaded, fetch_cache_store: fetcher,
          transition_check_service: check, cache_compare: fake_cache_compare_for(website), export_service: export)
      end
    end
    2.times { assert_equal Distillator::TransitionRun::CONTINUE, perform.call }
    checkpoint = run.transition_checkpoints.find_by!(offset: 0)
    payload = checkpoint.payload.deep_dup
    assert_equal first.id, payload.fetch("rows").first.fetch("webpage_id")
    payload.fetch("rows").first["webpage_id"] = pages.second.id
    checkpoint.update!(payload: payload)

    error = assert_raises(Distillator::TransitionRun::ConfigurationChanged) { perform.call }
    assert_match(/Checkpoint coverage could not be verified/, error.message)
    assert_equal "failed", run.reload.status
    assert_empty run.transition_evidences
    assert_equal pages.map(&:url), fetcher.calls.map { |call| call[:uri] }
  end

  test "graph generation failure retains distinct representative outcomes and partial fetch evidence" do
    website = build_website
    first = website.webpages.sole
    second = website.webpages.create!(url: "#{first.url}/unavailable", language: first.language,
      rdf_uri: "rdf:graph-unavailable", rdfs_class: first.rdfs_class)
    pages = [first, second]
    pages.each { |page| mark_publishable(page) }
    cache = Distillator::FetchCache.find_by!(normalized_url: first.url)
    export = FakeExportService.new(actual: "[]", expected: "[]")
    export.expects(:call).once.raises(RuntimeError, "Graph generation failed")
    export.expects(:production_equivalent).never
    result = Distillator::TransitionCheckRunner.call(website: website,
      fetch_cache_store: FakeFetchCacheStore.new(first.url => fetch_result_for(cache: cache),
        second.url => fetch_result_for(cache: cache, transport_success: false, content_success: false, blocking_issue_key: "cache_health_failed")),
      cache_compare: fake_cache_compare_for(website), export_service: export,
      transition_check_service: fake_transition_check_service(website: website, cache: cache, representative_webpages: pages))

    assert_equal "failed", result.records.fetch(:fetch_parity).status
    statements = result.records.fetch(:statement_delta)
    assert_equal "pending", statements.status
    assert_equal %w[passed blocked_by_fetch], statements.details.fetch("representative_url_statement_results").pluck("status")
    evidence = result.records.fetch(:export_diff)
    assert_equal "failed", evidence.status
    assert_equal false, evidence.details.fetch("export_compared")
    assert_equal "export_generation_failed", evidence.details.fetch("reason")
    rows = evidence.details.fetch("representative_url_export_results")
    assert_equal pages.map(&:id), rows.pluck("webpage_id")
    assert_equal pages.map(&:url), rows.pluck("url")
    assert_equal %w[inconclusive blocked_by_fetch], rows.pluck("status")
    assert_equal %w[export_generation_failed cache_health_failed], rows.pluck("reason")
  end

  test "successful split acquisition compares required direct and optional rendered snapshots independently" do
    website = build_website
    page = website.webpages.sole
    mark_publishable(page)
    property = Property.create!(label: "Video Link", value_datatype: "MyString",
      uri: "https://example.org/video", rdfs_class: page.rdfs_class)
    optional = website.sources.create!(property: property, language: "en", selected: true,
      render_js: true, algorithm_value: "xpath=//video/@src")
    statement = page.statements.create!(source: optional, cache: "https://example.org/last-good-video",
      status: "ok", selected_individual: true)
    before = statement.reload.attributes
    assert Statements::OperationalRequirement.optional?(page, optional)
    cache = Distillator::FetchCache.find_by!(normalized_url: page.url)
    rendered = cache.dup
    rendered.html = rendered.body = '<html><video src="https://example.org/video.mp4"></video></html>'
    direct = fetch_result_for(cache: cache)
    extra = fetch_result_for(cache: rendered)
    fetcher = Object.new
    profiles = []
    fetcher.define_singleton_method(:fetch) do |uri:, **options|
      profiles << options[:render_js]
      options[:render_js] ? extra : direct
    end
    compare = fake_cache_compare_for(website)
    compare_call = compare.method(:call)
    result = compare.stub(:call, ->(uri:, **options) {
      comparison = compare_call.call(uri: uri, **options)
      options[:render_js] ? comparison.merge(legacy_cache: { html: rendered.html }) : comparison
    }) do
      Distillator::TransitionCheckRunner.call(website: website, fetch_cache_store: fetcher, cache_compare: compare,
        export_service: FakeExportService.new(actual: '[{"@id":"event:1"}]', expected: '[{"@id":"event:1"}]'),
        transition_check_service: fake_transition_check_service(website: website, cache: cache))
    end
    assert_equal [false, true], profiles
    assert_equal [false, true], compare.calls.map { |call| call[:render_js] }
    fetch = result.records.fetch(:fetch_parity)
    assert_equal "checked", fetch.status
    row = fetch.details.fetch("representative_url_results").sole
    assert_equal "passed", row.fetch("fetch_status")
    assert_equal "passed", row.fetch("optional_fetch").fetch("fetch_status")
    assert_equal [optional.id], row.fetch("optional_fetch").fetch("source_ids")
    statements = result.records.fetch(:statement_delta)
    assert_equal "checked", statements.status
    assert_equal 4, statements.details.fetch("statements_compared_count")
    assert_equal 1, statements.details.fetch("compared_webpage_count")
    assert_equal 0, statements.details.fetch("critical_statements_failed_count")
    assert_equal 0, statements.details.fetch("optional_statements_failed_count")
    assert_equal 1, Distillator::TransitionFetchSummary.call(fetch_details: fetch.details, statement_details: statements.details).paired
    assert_equal before, statement.reload.attributes
  end

  test "timeout budget records incomplete evidence and preserves partial representative rows" do
    website = build_website(with_webpage: false)
    first = website.webpages.create!(url: "https://runner-site.example/one", language: "en", rdf_uri: "rdf:one", rdfs_class: rdfs_classes(:one))
    second = website.webpages.create!(url: "https://runner-site.example/two", language: "en", rdf_uri: "rdf:two", rdfs_class: rdfs_classes(:one))
    third = website.webpages.create!(url: "https://runner-site.example/three", language: "en", rdf_uri: "rdf:three", rdfs_class: rdfs_classes(:one))
    cache = create_fetch_cache_for_url(first.url, signals: { "transport_success" => true, "content_success" => true })
    create_selected_statement(first, status: "ok")
    create_selected_statement(second, status: "ok")
    create_selected_statement(third, status: "ok")
    refresh_runner = FakeRefreshRunner.new
    clock_values = [0.0, 0.0, 0.0, 17.5]

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      refresh_runner: refresh_runner,
      export_service: FakeExportService.new(actual: "[]", expected: "[]"),
      transition_check_service: fake_transition_check_service(
        website: website,
        cache: cache,
        representative_webpages: [first, second, third]
      ),
      fetch_cache_store: FakeFetchCacheStore.new(
        first.url => fetch_result_for(cache: cache)
      ),
      cache_compare: fake_cache_compare_for(website),
      budget_seconds: 20,
      timeout_guard_seconds: 3,
      clock: -> { clock_values.shift || 17.5 }
    ).call

    assert_equal "failed", result.records[:fetch_parity].status
    assert_equal "transition_check_timeout_budget_exceeded", result.records[:fetch_parity].details["reason"]
    assert_equal 2, result.records[:fetch_parity].details["affected_url_count"]

    assert_equal "pending", result.records[:statement_delta].status
    assert_equal "transition_check_timeout_budget_exceeded", result.records[:statement_delta].details["reason"]
    assert_equal(
      {
        first.url => "inconclusive",
        second.url => "blocked_by_fetch",
        third.url => "blocked_by_fetch"
      },
      result.records[:statement_delta].details["representative_url_statement_results"].to_h { |row| [row["url"], row["status"]] }
    )

    assert_equal "pending", result.records[:export_diff].status
    assert_equal false, result.records[:export_diff].export_diff_checked
    assert_equal "pending", result.records[:export_diff].export_diff_status
    assert_equal "transition_check_timeout_budget_exceeded", result.records[:export_diff].details["reason"]
    assert_equal false, result.records[:export_diff].details["export_compared"]
    assert_equal(
      {
        first.url => "inconclusive",
        second.url => "blocked_by_fetch",
        third.url => "blocked_by_fetch"
      },
      result.records[:export_diff].details["representative_url_export_results"].to_h { |row| [row["url"], row["status"]] }
    )
    assert_empty refresh_runner.calls
  end

  test "captcha fetch failure is recorded explicitly" do
    website = build_website(with_webpage: false)
    cache = create_fetch_cache_for_url(
      "https://runner-site.example/captcha",
      signals: { "transport_success" => false, "content_success" => false, "blocking_issue_key" => "system_captcha" },
      health_status: "attempt_failed"
    )
    webpage = website.webpages.create!(url: cache.normalized_url, language: "en", rdf_uri: "rdf:captcha", rdfs_class: rdfs_classes(:one))

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      transition_check_service: fake_transition_check_service(website: website, cache: cache, representative_webpages: [webpage], fetch: :failed),
      fetch_cache_store: FakeFetchCacheStore.new(
        webpage.url => fetch_result_for(cache: cache, transport_success: false, content_success: false, blocking_issue_key: "system_captcha")
      ),
      cache_compare: fake_cache_compare_for(website)
    ).call

    assert_equal "failed", result.records[:fetch_parity].status
    assert_equal "captcha_detected", result.records[:fetch_parity].details["reason"]
    assert_equal "fetch", result.records[:fetch_parity].details["failed_layer"]
    assert_equal "captcha_detected", result.records[:statement_delta].details["representative_url_statement_results"].first["reason"]
    assert_equal "captcha_detected", result.records[:export_diff].details["representative_url_export_results"].first["reason"]
  end

  test "rejected HTTP 200 content retains attempt flags and the actual bounded matcher evidence" do
    website = build_website
    mark_publishable(website.webpages.sole)
    cache = Distillator::FetchCache.find_by!(normalized_url: website.webpages.first.url)
    failure = Distillator::FetchCacheStore::Result.new(cache: cache, cache_hit: false, body: nil, http_response_code: 200,
      headers: { "CF-Ray" => "1234abcdef567890-YYZ", "Set-Cookie" => "not recorded" },
      fetch_path: "native", scrape_date: Time.current, hints: %w[system_cloudflare cloudflare], signals: {
        request_method: "GET",
        transport_success: true, content_success: false, blocking_issue_key: "cloudflare", primary_issue_key: "cloudflare",
        primary_issue_match: { source: "page_identity", pattern: "Just a moment", snippet: "Just a moment " + "x" * 500, irrelevant: "omit" }
      })
    result = Distillator::TransitionCheckRunner.call(website: website,
      fetch_cache_store: FakeFetchCacheStore.new(cache.normalized_url => failure), cache_compare: fake_cache_compare_for(website))
    row = result.records[:fetch_parity].details["representative_url_results"].first
    assert_equal "failed", row["fetch_status"]
    assert_equal 200, row["http_response_code"]
    evidence = row.fetch("condenser_fetch")
    assert_equal true, evidence["transport_success"]
    assert_equal false, evidence["content_success"]
    assert_equal "cloudflare", evidence["blocking_issue_key"]
    assert_equal "page_identity", evidence.dig("match", "source")
    assert_equal 300, evidence.dig("match", "snippet").length
    assert_nil evidence.dig("match", "irrelevant")
    assert_equal({ "cf_ray" => "1234abcdef567890-YYZ", "request_method" => "GET" }, evidence["cloudflare"])
  end

  test "missing phantomjs api key is recorded explicitly for rendered fetch failure" do
    website = build_website(with_webpage: false)
    url = "https://runner-site.example/rendered"
    cache = create_fetch_cache_for_url(
      url,
      signals: {
        "transport_success" => false,
        "content_success" => false,
        "renderer_unavailable" => true,
        "use_phantomjs" => true
      },
      health_status: "attempt_failed"
    )
    webpage = website.webpages.create!(url: url, language: "en", rdf_uri: "rdf:rendered", rdfs_class: rdfs_classes(:one))
    original_api_key = ENV["PHANTOMJS_API_KEY"]
    ENV["PHANTOMJS_API_KEY"] = nil

    result = Distillator::TransitionCheckRunner.new(
      website: website,
      transition_check_service: fake_transition_check_service(website: website, cache: cache, representative_webpages: [webpage], fetch: :failed),
      fetch_cache_store: FakeFetchCacheStore.new(
        webpage.url => fetch_result_for(cache: cache, transport_success: false, content_success: false)
      ),
      cache_compare: fake_cache_compare_for(website)
    ).call

    assert_equal "phantomjs_api_key_missing", result.records[:fetch_parity].details["reason"]
  ensure
    ENV["PHANTOMJS_API_KEY"] = original_api_key
  end

  test "paired checks reuse snapshots without refreshing stored statements" do
    website = build_website(with_webpage: false)
    cache = create_fetch_cache_for_url("https://runner-site.example/event", signals: { "transport_success" => true, "content_success" => true })
    webpage = website.webpages.create!(url: cache.normalized_url, language: "en", rdf_uri: "rdf:runner-site", rdfs_class: rdfs_classes(:one))
    create_selected_statement(webpage, status: "initial")
    create_selected_statement(webpage, status: "initial")
    refresh_runner = FakeRefreshRunner.new
    export_json = '[{"@id":"event:1","name":"Title"}]'

    Distillator::TransitionCheckRunner.new(
      website: website,
      refresh_runner: refresh_runner,
      export_service: FakeExportService.new(actual: export_json, expected: export_json),
      transition_check_service: fake_transition_check_service(website: website, cache: cache, representative_webpages: [webpage]),
      fetch_cache_store: FakeFetchCacheStore.new(
        webpage.url => fetch_result_for(cache: cache)
      ),
      cache_compare: fake_cache_compare_for(website)
    ).call

    assert_empty refresh_runner.calls
  end


  # TR-02: an unused renderer must not contaminate the paired required fetch.
  test "unselected rendered alternative does not change the paired fetch profile" do
    website = build_website
    page = website.webpages.sole
    mark_publishable(page)
    dates = website.sources.joins(:property).find_by!(properties: { label: "Dates" })
    alternative = website.sources.create!(property: dates.property, language: "en", selected: false,
      render_js: true, algorithm_value: "ruby=raise 'Unselected rendered Dates must not execute'")
    operational = Statements::RefreshWebpageStatementsService.operational_sources_for_webpage(page, default_language: "en")
    assert_not_includes operational.map(&:id), alternative.id
    cache = Distillator::FetchCache.find_by!(normalized_url: page.url)
    fetcher = fake_fetch_cache_store_for(website, cache)
    comparison = fake_cache_compare_for(website)

    result = Distillator::TransitionCheckRunner.call(website: website, fetch_cache_store: fetcher, cache_compare: comparison,
      export_service: FakeExportService.new(actual: '[{"@id":"event:1"}]', expected: '[{"@id":"event:1"}]'),
      transition_check_service: fake_transition_check_service(website: website, cache: cache))

    assert_equal [false], fetcher.calls.pluck(:render_js)
    assert_equal [false], comparison.calls.pluck(:render_js)
    assert_equal "checked", result.records[:fetch_parity].status
    assert_equal "checked", result.records[:statement_delta].status
    assert_not_includes Array(result.records[:statement_delta].details["statement_artifacts"]).pluck("source_id"), alternative.id
  end

  test "individually deselected rendered alternative does not change the paired fetch profile" do
    website = build_website
    page = website.webpages.sole
    mark_publishable(page)
    dates = website.sources.joins(:property).find_by!(properties: { label: "Dates" })
    alternative = website.sources.create!(property: dates.property, language: "en", selected: true,
      render_js: true, algorithm_value: "ruby=raise 'Individually deselected Dates must not execute'")
    statement = page.statements.create!(source: alternative, cache: [1.month.from_now.iso8601].to_json,
      status: "ok", selected_individual: false)
    before = statement.reload.attributes
    operational = Statements::RefreshWebpageStatementsService.operational_sources_for_webpage(page, default_language: "en")
    assert_not_includes operational.map(&:id), alternative.id
    cache = Distillator::FetchCache.find_by!(normalized_url: page.url)
    fetcher = fake_fetch_cache_store_for(website, cache)
    comparison = fake_cache_compare_for(website)

    result = Distillator::TransitionCheckRunner.call(website: website, fetch_cache_store: fetcher, cache_compare: comparison,
      export_service: FakeExportService.new(actual: '[{"@id":"event:1"}]', expected: '[{"@id":"event:1"}]'),
      transition_check_service: fake_transition_check_service(website: website, cache: cache))

    assert_equal [false], fetcher.calls.pluck(:render_js)
    assert_equal [false], comparison.calls.pluck(:render_js)
    assert_equal "checked", result.records[:fetch_parity].status
    assert_equal "checked", result.records[:statement_delta].status
    assert_not_includes Array(result.records[:statement_delta].details["statement_artifacts"]).pluck("source_id"), alternative.id
    assert_equal before, statement.reload.attributes
  end


  test "selected optional renderer outage retains required direct comparisons and records incomplete optional evidence" do
    website = build_website
    page = website.webpages.sole
    mark_publishable(page)
    property = Property.create!(label: "Video Link", value_datatype: "MyString",
      uri: "https://example.org/video", rdfs_class: page.rdfs_class)
    optional = website.sources.create!(property: property, language: "en", selected: true,
      render_js: true, algorithm_value: "xpath=//video/@src")
    statement = page.statements.create!(source: optional, cache: "https://example.org/last-good-video",
      status: "ok", selected_individual: true)
    before = statement.reload.attributes
    assert Statements::OperationalRequirement.optional?(page, optional)
    cache = Distillator::FetchCache.find_by!(normalized_url: page.url)
    successful = fetch_result_for(cache: cache)
    failed = Distillator::FetchCacheStore::Result.new(cache: cache, cache_hit: false,
      signals: { "transport_success" => false, "content_success" => false },
      fetch_error: { error_type: "RendererUnavailable", error: "Renderer unavailable" })
    fetcher = Object.new
    profiles = []
    fetcher.define_singleton_method(:fetch) do |uri:, **options|
      profiles << options[:render_js]
      options[:render_js] ? failed : successful
    end

    result = Distillator::TransitionCheckRunner.call(website: website, fetch_cache_store: fetcher,
      cache_compare: fake_cache_compare_for(website),
      export_service: FakeExportService.new(actual: '[{"@id":"event:1"}]', expected: '[{"@id":"event:1"}]'),
      transition_check_service: fake_transition_check_service(website: website, cache: cache))
    details = result.records.fetch(:statement_delta).details
    assert_includes profiles, false, "Required direct fetch must be attempted independently"
    assert_includes profiles, true, "Selected optional renderer must be tested, not silently dropped"
    assert_equal 3, details.fetch("statements_compared_count")
    assert_equal 0, details.fetch("critical_statements_failed_count")
    assert_equal "pending", result.records.fetch(:statement_delta).status, "Incomplete optional parity is not a complete migration pass"
    artifact = Array(details["statement_artifacts"]).find { |entry| entry["source_id"] == optional.id }
    assert artifact, "Retain Source-level acquisition failure evidence"
    assert_equal "unverified", artifact["severity"]
    assert_equal "ACQUISITION_UNVERIFIED", artifact["verdict"]
    fetch = result.records.fetch(:fetch_parity)
    row = fetch.details.fetch("representative_url_results").sole
    assert_equal "passed", row.fetch("fetch_status")
    assert_equal false, row.fetch("render_js")
    extra = row.fetch("optional_fetch")
    assert_equal "failed", extra.fetch("fetch_status")
    assert_equal [optional.id], extra.fetch("source_ids")
    assert_equal "optional_acquisition_inconclusive", fetch.details.fetch("reason")
    refute_includes extra.keys, "html_pair"
    refute_includes extra.keys, "cache"
    assert_equal 1, details.fetch("partially_compared_webpage_count")
    assert_equal 0, details.fetch("compared_webpage_count")
    summary = Distillator::TransitionFetchSummary.call(fetch_details: fetch.details, statement_details: details)
    assert_equal 0, summary.paired
    assert summary.issues.any? { |issue| issue[:profile_role] == "optional_rendered" && issue[:source_ids] == [optional.id] }
    readiness = Distillator::TransitionStatus.for_completed_run(website: website, run: website.latest_transition_run)
    assert_equal :inconclusive, readiness.statements
    refute_equal :ready, readiness.status
    assert_equal before, statement.reload.attributes
  end

  test "one rendered source requests one rendered snapshot from each backend for all selected sources" do
    website = build_website
    create_selected_statement(website.webpages.first, status: "ok")
    website.sources.first.update!(render_js: true)
    cache = Distillator::FetchCache.find_by!(normalized_url: website.webpages.first.url)
    store = fake_fetch_cache_store_for(website, cache)
    comparison = fake_cache_compare_for(website)
    result = Distillator::TransitionCheckRunner.new(website: website,
      fetch_cache_store: store, cache_compare: comparison,
      export_service: FakeExportService.new(actual: '[{"@id":"event:1"}]', expected: '[{"@id":"event:1"}]'),
      transition_check_service: fake_transition_check_service(website: website, cache: cache)).call
    assert_equal [true], store.calls.map { |call| call[:render_js] }
    assert_equal [true], comparison.calls.map { |call| call[:render_js] }
    assert_equal "checked", result.records[:statement_delta].status
  end

  test "Thorough refreshes and imports ResourceLists before selecting the event scope" do
    website = build_website
    existing = website.webpages.sole
    mark_publishable(existing)
    owner = build_website(with_webpage: false, seedurl: "runner-list-owner")
    list, statements = travel_to(3.days.ago) { discovery_list_for(existing, owner: owner) }
    class_statement = statements.fetch(AddWebpagesJob::RDF_CLASS_LABEL)
    class_statement.update_columns(status: "initial", cache_refreshed: nil)
    equivalent_source = class_statement.source.dup
    equivalent_source.save!
    list.statements.create!(source: equivalent_source, manual: true, selected_individual: true, cache: "Event", status: "updated")
    new_url = "https://runner-site.example/discovered-event"
    fresh_options = { force_scrape: true, force_scrape_every_hrs: 0 }
    assert_equal "stale", Distillator::WebsiteInventoryFreshness.for_websites([website.id]).dig(website.id, :status)

    Distillator::RefreshRunner.expects(:call).with do |args|
      if args[:webpage].id == list.id
        statements.fetch(AddWebpagesJob::WEBPAGE_URL_LIST_LABEL).update_columns(cache: [existing.url, new_url].to_json, cache_refreshed: Time.current)
        statements.fetch(AddWebpagesJob::URI_LIST_LABEL).update_columns(cache: [existing.rdf_uri, "rdf:discovered"].to_json, cache_refreshed: Time.current)
        args[:scrape_options] == fresh_options
      else
        false
      end
    end.once
    Distillator::RefreshRunner.expects(:call).with do |args|
      page = args[:webpage]
      next false unless page.url == new_url && page.website_id == website.id && args[:scrape_options] == fresh_options

      mark_publishable(page)
      true
    end.once

    caches = [existing.url, new_url].index_with do |url|
      cache = Distillator::FetchCache.find_by(normalized_url: url) ||
        create_fetch_cache_for_url(url, signals: { transport_success: true, content_success: true })
      fetch_result_for(cache: cache)
    end
    legacy = { legacy_cache: { html: "<html>ok</html>" }, legacy_lookup_status: "ok", summary: {}, missing: {} }
    result = Distillator::TransitionCheckRunner.call(website: website, check_options: { sample_mode: "all", strictness: "strict" },
      fetch_cache_store: FakeFetchCacheStore.new(caches), cache_compare: FakeCacheCompare.new(caches.keys.index_with { legacy }),
      export_service: FakeExportService.new(actual: '{"@id":"event:1"}', expected: '{"@id":"event:1"}'))

    assert_equal "completed", website.latest_transition_run.status
    assert_equal "confirmed_discovery", website.latest_transition_run.progress["discovery_at_start"]
    assert_equal [list.id.to_s], website.latest_transition_run.progress.dig("discovery_refresh", "lists").keys
    assert_equal [{ "webpage_id" => list.id, "warning" => "duplicate_discovery_class_declarations" }],
      result.records[:fetch_parity].details.dig("event_inventory", "warnings")
    assert_empty owner.webpages.event_pages
    details = result.records[:fetch_parity].details
    assert_equal [existing.url, new_url].sort, details["representative_webpages"].sort
    persisted_pages = website.webpages.where(id: details.fetch("representative_webpage_ids")).to_a
    assert_equal 2, persisted_pages.size
    assert_equal Distillator::TransitionFingerprint.event_pages(persisted_pages), details.dig("validation_coverage", "pages"),
      "Discovery's persisted archive dates and page identities must be recorded, not stale instances"
    assert_equal Distillator::TransitionFingerprint.configuration(website.reload), details.dig("validation_coverage", "configuration")
    assert_equal "confirmed_discovery", Distillator::WebsiteInventoryFreshness.for_websites([website.id]).dig(website.id, :status)
  end

  test "Thorough accepts both ResourceLists for a bilingual resource with shared dates and location" do
    website = build_website
    english = website.webpages.sole
    french = website.webpages.create!(url: "https://runner-site.example/fr/event", language: "fr", rdf_uri: english.rdf_uri,
      rdfs_class: english.rdfs_class)
    [
      [english, properties(:four), "xpath=//title/text()", "Translated title", true],
      [french, properties(:four), "xpath=//title/text()", "Titre français", true],
      [french, properties(:location), "xpath=//p/text()", "Hall", false],
      [french, properties(:six), "xpath=//time/text()", '["2027-01-01T20:00:00-05:00"]', true]
    ].each do |page, property, algorithm, value, selected|
      property.update!(value_datatype: "MyString")
      source = website.sources.create!(property: property, language: page.language, algorithm_value: algorithm, selected: selected)
      page.statements.create!(source: source, cache: value, status: "ok", selected_individual: true).update_columns(status: "ok")
    end
    assert_equal [french.rdf_uri], website.webpages.pages_of_publishable_events.distinct.pluck(:rdf_uri)
    assert_empty website.webpages.publishable.where(id: english.id)

    # This test exercises repeated Thorough comparisons, not clock advance.
    # Pin a time later than all constructed Source/Property timestamps so
    # mocked refreshes cannot be judged older than their own configuration.
    travel_to(Time.current + 2.seconds)

    [english, french].each do |page|
      list, statements = discovery_list_for(page)
      Distillator::RefreshRunner.expects(:call).with do |args|
        next false unless args[:webpage].id == list.id

        Statement.where(id: statements.values.map(&:id)).update_all(cache_refreshed: Time.current)
        true
      end.times(5)
    end
    french_html = "<html><head><title>Titre français</title></head><body><p>Hall</p><time>2027-01-01T20:00:00-05:00</time></body></html>"
    english_html = "<html><head><title>Translated title</title></head></html>"
    html = { english.url => english_html, french.url => french_html }
    caches = html.to_h do |url, body|
      cache = Distillator::FetchCache.find_by(normalized_url: url) ||
        create_fetch_cache_for_url(url, signals: { "transport_success" => true, "content_success" => true })
      cache.update!(html: body, body: body)
      [url, cache]
    end
    opts = { sample_mode: "all", strictness: "strict" }
    check = lambda do |legacy_html|
      Distillator::TransitionCheckRunner.call(website: website, check_options: opts,
        fetch_cache_store: FakeFetchCacheStore.new(caches.transform_values { |cache| fetch_result_for(cache: cache) }),
        cache_compare: FakeCacheCompare.new(legacy_html.transform_values do |body|
          { legacy_cache: { html: body }, legacy_lookup_status: "ok", summary: {}, missing: {} }
        end),
        export_service: FakeExportService.new(actual: '{"@id":"event:1"}', expected: '{"@id":"event:1"}'))
    end

    passed = check.call(html)
    assert_equal "confirmed_discovery", website.latest_transition_run.progress["discovery_at_start"]
    assert_equal 2, website.latest_transition_run.progress.dig("discovery_refresh", "lists").size
    assert_equal true, passed.records[:fetch_parity].details["event_resource_scope"]
    assert_equal [english.url, french.url].sort, passed.records[:fetch_parity].details["representative_webpages"].sort
    assert_equal 2, passed.records[:statement_delta].details["compared_webpage_count"]
    assert_equal "checked", passed.records[:statement_delta].status

    failed = check.call(html.merge(english.url => english_html.sub("Translated title", "Outdated title")))
    assert_equal "failed", failed.records[:statement_delta].status
    failures = failed.records[:statement_delta].details["critical_failing_statements"]
    assert_equal [[english.url, "Title"]], failures.map { |row| row.values_at("webpage_url", "property_label") }

    missing_date = french_html.sub(/<time>.*?<\/time>/, "")
    caches.fetch(french.url).update!(html: missing_date, body: missing_date)
    failed = check.call(html.merge(french.url => missing_date))
    assert_equal "failed", failed.records[:statement_delta].status
    failures = failed.records[:statement_delta].details["critical_failing_statements"]
    assert_equal [[french.url, "Dates"]], failures.map { |row| row.values_at("webpage_url", "property_label") }

    english.statements.sole.update_columns(status: "problem", cache: nil)
    blank_english = english_html.sub("Translated title", "")
    caches.fetch(french.url).update!(html: french_html, body: french_html)
    caches.fetch(english.url).update!(html: blank_english, body: blank_english)
    passed = check.call(html.merge(english.url => blank_english))
    assert_equal "checked", passed.records[:statement_delta].status
    assert_equal "confirmed_discovery", website.latest_transition_run.progress["discovery_at_start"]

    failed = check.call(html)
    assert_equal "failed", failed.records[:statement_delta].status
    failures = failed.records[:statement_delta].details["critical_failing_statements"]
    assert_equal [[english.url, "Title"]], failures.map { |row| row.values_at("webpage_url", "property_label") }
  end

  test "Thorough blocks when an event found in ResourceLists still lacks required statements" do
    website = build_website
    existing = website.webpages.sole
    mark_publishable(existing)
    list, statements = discovery_list_for(existing)
    new_url = "https://runner-site.example/uninitialized"

    Distillator::RefreshRunner.expects(:call).with do |args|
      next false unless args[:webpage].id == list.id

      statements.fetch(AddWebpagesJob::WEBPAGE_URL_LIST_LABEL).update_columns(cache: [existing.url, new_url].to_json, cache_refreshed: Time.current)
      statements.fetch(AddWebpagesJob::URI_LIST_LABEL).update_columns(cache: [existing.rdf_uri, "rdf:uninitialized"].to_json, cache_refreshed: Time.current)
      true
    end.once
    sources = website.sources.joins(:property).where(properties: { label: %w[Title Location] }).index_by { |source| source.property.label }
    duplicate_location = sources.fetch("Location").dup
    duplicate_location.save!
    Distillator::RefreshRunner.expects(:call).with do |args|
      page = args[:webpage]
      next false unless page.url == new_url

      page.statements.create!(source: sources.fetch("Title"), cache: "An event", status: "ok", selected_individual: true)
        .update_column(:status, "initial")
      [sources.fetch("Location"), duplicate_location].each do |source|
        page.statements.create!(source: source, cache: "A hall", status: "ok", selected_individual: true).update_column(:status, "ok")
      end
      true
    end.once

    error = assert_raises(Distillator::TransitionRun::UnpublishableEvents) do
      Distillator::TransitionCheckRunner.call(website: website, check_options: { sample_mode: "all", strictness: "strict" })
    end
    assert_match "1 active event resource lacks publishable statements after refresh", error.message
    assert_includes error.message, "Required fields: Title, Dates, Location."
    run = website.latest_transition_run
    assert_equal "failed", run.status
    assert_equal "discovery", run.progress["phase"]
    blocker = run.progress.fetch("discovery_blockers").sole
    assert_equal "rdf:uninitialized", blocker.fetch("rdf_uri")
    assert_equal [new_url], blocker.fetch("webpages").pluck("url")
    assert_equal(
      { "Title" => ["Title needs review"], "Dates" => ["No selected Dates statement"],
        "Location" => ["Multiple selected Location statements (EN)"] },
      blocker.fetch("fields").to_h { |row| row.values_at("field", "reasons") }
    )
    assert_empty run.transition_evidences
  end

  test "Thorough stops before comparison when a refresh leaves only old ResourceList statements" do
    website = build_website
    existing = website.webpages.sole
    mark_publishable(existing)
    list, = travel_to(1.hour.ago) { discovery_list_for(existing) }
    Distillator::RefreshRunner.expects(:call).with { |args| args[:webpage].id == list.id }.once

    error = assert_raises(Distillator::TransitionRun::ConfigurationChanged) do
      Distillator::TransitionCheckRunner.call(website: website, check_options: { sample_mode: "all", strictness: "strict" })
    end
    assert_match "ResourceList ##{list.id} statement extraction could not be verified", error.message
    diagnostic = website.latest_transition_run.progress.fetch("discovery_error")
    assert_equal list.id, diagnostic.fetch("webpage_id")
    assert diagnostic.fetch("next_action").present?
    assert_equal "failed", website.latest_transition_run.status
    assert_empty website.latest_transition_run.transition_evidences
  end

  test "discovery preparation cannot adopt an unrelated webpage edit" do
    website = build_website
    existing = website.webpages.sole
    discovery_list_for(existing)
    Distillator::TransitionDiscoveryRefresh.expects(:call).with do |args|
      existing.update_column(:language, "fr")
      args[:website].id == website.id
    end.returns(Distillator::TransitionDiscoveryRefresh::Result.new(added_page_ids: [], prior_archive_dates: {}))

    error = assert_raises(Distillator::TransitionRun::ConfigurationChanged) do
      Distillator::TransitionCheckRunner.call(website: website, check_options: { sample_mode: "all", strictness: "strict" })
    end
    assert_match "configuration changed while refreshing ResourceLists", error.message
    assert_empty website.latest_transition_run.transition_evidences
  end

  test "all page strict run persists its scope in every phase and blocks optional differences without updating statements" do
    website = build_website
    first = website.webpages.first
    stored = create_selected_statement(first, status: "ok")
    price = Property.create!(label: "Price", value_datatype: "MyString", uri: "https://example.org/strict-price", rdfs_class: rdfs_classes(:one))
    website.sources.create!(property: price, selected: true, language: "en", render_js: false, algorithm_value: "xpath=//span/text()")
    second = website.webpages.create!(url: "https://runner-site.example/other", language: "en", rdf_uri: "rdf:strict-other", rdfs_class: rdfs_classes(:one))
    [first, second].each { |page| mark_publishable(page) }
    caches = website.webpages.map do |page|
      cache = Distillator::FetchCache.find_by(normalized_url: page.url) || create_fetch_cache_for_url(page.url, signals: { transport_success: true, content_success: true })
      cache.update!(html: "<html><span>30</span></html>", body: "<html><span>30</span></html>")
      [page.url, fetch_result_for(cache: cache)]
    end.to_h
    legacy = website.webpages.to_h do |page|
      [page.url, { legacy_cache: { html: "<html><span>20</span></html>" }, legacy_lookup_status: "ok", missing: {},
        summary: { blocking_regressions: [], review_needed_diffs: [], metadata_only_diffs: [], unknown_diffs: [] } }]
    end
    before = stored.reload.attributes
    options = { sample_mode: "all", strictness: "strict" }
    result = Distillator::TransitionCheckRunner.call(website: website, check_options: options,
      fetch_cache_store: FakeFetchCacheStore.new(caches), cache_compare: FakeCacheCompare.new(legacy),
      export_service: FakeExportService.new(actual: '{"@id":"event:1"}', expected: '{"@id":"event:1"}'))
    assert_equal options.stringify_keys, website.latest_transition_run.check_options
    assert_equal "no_discovery_lists", website.latest_transition_run.progress["discovery_at_start"]
    result.records.each_value { |record| assert_equal options.stringify_keys, record.details["check_options"] }
    statements = result.records[:statement_delta]
    assert_equal 2, statements.details["representative_webpage_count"]
    assert_equal 2, statements.details["compared_webpage_count"]
    assert_equal "failed", statements.status
    assert_equal "strict_statement_parity_failed", statements.details["reason"]
    assert_equal ["Price"], statements.details["critical_failing_statements"].map { |entry| entry["property_label"] }.uniq
    assert_equal before, stored.reload.attributes
    assert_equal "shadow", website.reload.distillator_mode
    assert_equal :failed, Distillator::TransitionStatus.call(website: website).statements
  end

  test "a fresh Wringer retry and body drift do not block matching strict statements and export" do
    website = build_website
    page = website.webpages.sole
    create_selected_statement(page, status: "ok")
    mark_publishable(page)
    cache = Distillator::FetchCache.find_by!(normalized_url: page.url)
    cache.update!(http_response_code: 200)
    endpoint = Distillator::WringerEndpoint::Result.new(legacy_lookup_base_url: "https://legacy.example")
    Distillator::WringerEndpoint.stubs(:current).returns(endpoint)
    Distillator::FreshWringerSnapshot.any_instance.expects(:sleep).with(0.5)
    request = stub_request(:get, "https://legacy.example/websites/wring.json")
      .with(query: { uri: page.url, force_scrape: "true" })
      .to_return(body: { html: cache.html, http_code: 503 }.to_json).then
      .to_return(body: { html: cache.html + '<!-- Different tracking markup -->', http_code: 200 }.to_json)
    result = Distillator::TransitionCheckRunner.call(website: website,
      check_options: { sample_mode: "all", strictness: "strict" },
      fetch_cache_store: fake_fetch_cache_store_for(website, cache),
      export_service: FakeExportService.new(actual: '{"@id":"event:1"}', expected: '{"@id":"event:1"}'))
    assert_equal "metadata_only_difference", result.records[:fetch_parity].details["reason"]
    assert result.records.values.all? { |record| record.status == "checked" }
    status = Distillator::TransitionStatus.for_completed_run(website: website, run: website.latest_transition_run)
    assert_equal :ready, status.status
    assert_empty status.warnings
    assert_equal "shadow", website.reload.distillator_mode
    assert_requested request, times: 2
    assert_equal "fresh_both", result.records[:fetch_parity].details["fetch_basis"]
    fetch = result.records[:fetch_parity].details["representative_url_results"].first.fetch("legacy_fetch")
    assert fetch["force_scrape"]
    assert fetch["recovered"]
    assert_equal [503, 200], fetch["attempts"].pluck("upstream_http_code")
  end

  test "failed fresh Wringer scrape cannot compare its retained last good HTML" do
    website = build_website
    mark_publishable(website.webpages.sole)
    page = website.webpages.first
    create_selected_statement(page, status: "ok")
    cache = Distillator::FetchCache.find_by!(normalized_url: page.url)
    endpoint = Distillator::WringerEndpoint::Result.new(legacy_lookup_base_url: "https://legacy.example")
    Distillator::WringerEndpoint.stubs(:current).returns(endpoint)
    Distillator::FreshWringerSnapshot.any_instance.stubs(:sleep)
    request = stub_request(:get, "https://legacy.example/websites/wring.json")
      .with(query: { uri: page.url, force_scrape: "true" })
      .to_return(body: { html: cache.html, http_code: 503 }.to_json)
    native = fake_fetch_cache_store_for(website, cache)

    result = Distillator::TransitionCheckRunner.call(website: website, fetch_cache_store: native,
      export_service: FakeExportService.new(actual: '{}', expected: '{}'))

    assert_equal "legacy_lookup_unreachable", result.records[:fetch_parity].details["reason"]
    assert_equal "attempt_limit", result.records[:fetch_parity].details["representative_url_results"].first.dig("legacy_fetch", "retry_stopped")
    assert_equal "pending", result.records[:statement_delta].status
    assert_empty result.records[:statement_delta].details["statement_artifacts"]
    assert_equal true, native.calls.first[:force_scrape]
    assert_equal false, native.calls.first[:render_js]
    assert_not Distillator::TransitionStatus.call(website: website).review_activation_eligible
    assert_requested request, times: 3
    assert_not_requested :get, "https://legacy.example/websites.json"
  end


  test "summary HTTP codes report the two independent fresh publisher responses" do
    website = build_website
    page = website.webpages.sole
    mark_publishable(page)
    cache = Distillator::FetchCache.find_by!(normalized_url: page.url)
    cache.update!(http_response_code: 200)
    native = fetch_result_for(cache: cache)
    native.http_response_code = 201
    endpoint = Distillator::WringerEndpoint::Result.new(legacy_lookup_base_url: "https://legacy.example")
    Distillator::WringerEndpoint.stubs(:current).returns(endpoint)
    Distillator::FreshWringerSnapshot.any_instance.stubs(:sleep)
    stub_request(:get, "https://legacy.example/websites/wring.json")
      .with(query: { uri: page.url, force_scrape: "true" })
      .to_return(status: 200, body: { html: cache.html, http_code: 503 }.to_json)

    result = Distillator::TransitionCheckRunner.call(website: website,
      fetch_cache_store: FakeFetchCacheStore.new(page.url => native),
      transition_check_service: fake_transition_check_service(website: website, cache: cache),
      export_service: FakeExportService.new(actual: '{}', expected: '{}'))
    evidence = result.records.fetch(:fetch_parity)
    row = evidence.details.fetch("representative_url_results").sole
    assert_equal 503, row.dig("legacy_fetch", "upstream_http_code")
    assert_equal 200, row.dig("legacy_fetch", "response_http_code")
    assert_equal 201, row.fetch("http_response_code")
    assert_equal [503, 201], [evidence.wringer_http_code, evidence.distillator_http_code]
  end

  test "Wringer service HTTP failure does not manufacture an upstream publisher response" do
    website = build_website
    page = website.webpages.sole
    mark_publishable(page)
    cache = Distillator::FetchCache.find_by!(normalized_url: page.url)
    cache.update!(http_response_code: 200)
    native = fetch_result_for(cache: cache)
    native.http_response_code = 200
    endpoint = Distillator::WringerEndpoint::Result.new(legacy_lookup_base_url: "https://legacy.example")
    Distillator::WringerEndpoint.stubs(:current).returns(endpoint)
    Distillator::FreshWringerSnapshot.any_instance.stubs(:sleep)
    stub_request(:get, "https://legacy.example/websites/wring.json")
      .with(query: { uri: page.url, force_scrape: "true" })
      .to_return(status: 503, body: "")

    result = Distillator::TransitionCheckRunner.call(website: website,
      fetch_cache_store: FakeFetchCacheStore.new(page.url => native),
      transition_check_service: fake_transition_check_service(website: website, cache: cache),
      export_service: FakeExportService.new(actual: '{}', expected: '{}'))
    evidence = result.records.fetch(:fetch_parity)
    row = evidence.details.fetch("representative_url_results").sole
    assert_equal 503, row.dig("legacy_fetch", "response_http_code")
    assert_nil row.dig("legacy_fetch", "upstream_http_code")
    assert_equal 200, evidence.distillator_http_code
    assert_nil evidence.wringer_http_code, "Wringer endpoint HTTP status is not publisher HTTP status"
  end

  test "unobserved Condenser HTTP code stays unknown despite retained cache metadata" do
    website = build_website
    page = website.webpages.sole
    mark_publishable(page)
    cache = Distillator::FetchCache.find_by!(normalized_url: page.url)
    cache.update!(http_response_code: 404)
    native = fetch_result_for(cache: cache, transport_success: false, content_success: false)
    native.http_response_code = nil
    native.cache_hit = false
    result = Distillator::TransitionCheckRunner.call(website: website,
      fetch_cache_store: FakeFetchCacheStore.new(page.url => native),
      cache_compare: fake_cache_compare_for(website),
      transition_check_service: fake_transition_check_service(website: website, cache: cache),
      export_service: FakeExportService.new(actual: '{}', expected: '{}'))
    evidence = result.records.fetch(:fetch_parity)
    row = evidence.details.fetch("representative_url_results").sole
    assert_nil row["http_response_code"]
    assert_equal 404, row.fetch("cached_http_response_code")
    assert_nil evidence.distillator_http_code
    assert_nil evidence.wringer_http_code
    assert_equal "first_primary_recorded_response_v1", evidence.details.fetch("http_code_basis")
  end

  test "runner cannot silently substitute a different scope for a recorded job" do
    website = build_website
    run = Distillator::TransitionRun.request!(website: website, options: { sample_mode: "all", strictness: "strict" }).run
    assert_raises(ArgumentError) { Distillator::TransitionCheckRunner.new(website: website, transition_run: run, check_options: {}) }
  end

  test "a large check near lease expiry records incomplete coverage rather than claiming all pages were checked" do
    website = build_website
    cache = Distillator::FetchCache.find_by!(normalized_url: website.webpages.first.url)
    run = Distillator::TransitionRun.request!(website: website, options: { sample_mode: "all", strictness: "strict" }).run
    run.update_column(:requested_at, 59.minutes.ago)
    store = mock
    store.expects(:fetch).never
    compare = mock
    compare.expects(:call).never
    run.execute do
      Distillator::TransitionCheckRunner.call(website: website, transition_run: run,
        transition_check_service: fake_transition_check_service(website: website, cache: cache),
        fetch_cache_store: store, cache_compare: compare)
    end
    detail = Distillator::ShadowSiteDetail.call(website: website)
    assert_equal 1, detail.checked_scope[:representative_webpage_count]
    assert_equal 0, detail.checked_scope[:fetch_attempted_webpage_count]
    assert_equal 0, detail.checked_scope[:compared_webpage_count]
    assert_includes ApplicationController.helpers.shadow_report_scope_lines(detail.checked_scope), "Compared 0 of 1 selected pages. Condenser fetch attempts: 0."
    assert_equal :failed, detail.transition_status.fetch
    assert_not detail.transition_status.review_activation_eligible
  end

  private

  def discovery_list_for(event, owner: event.website)
    resource_list = RdfsClass.find_or_create_by!(name: "ResourceList")
    list = owner.webpages.create!(url: "#{event.url}/list", rdf_uri: "rdf:runner-list", rdfs_class: resource_list, language: event.language,
      discovery_target_website: event.website == owner ? nil : event.website)
    values = {
      AddWebpagesJob::RDF_CLASS_LABEL => "Event",
      AddWebpagesJob::WEBPAGE_URL_LIST_LABEL => [event.url].to_json,
      AddWebpagesJob::URI_LIST_LABEL => [event.rdf_uri].to_json
    }
    statements = values.to_h do |label, cache|
      property = Property.create!(rdfs_class: resource_list, label: label, uri: "urn:runner-list:#{label.parameterize}")
      manual = label == AddWebpagesJob::RDF_CLASS_LABEL
      source = owner.sources.create!(property: property, selected: true, algorithm_value: manual ? "manual=#{cache}" : "xpath=//a")
      statement = list.statements.create!(source: source, cache: cache, status: "ok", selected_individual: true, manual: manual,
        cache_refreshed: Time.current)
      statement.update_column(:status, "ok")
      [label, statement]
    end
    [list, statements]
  end

  def build_website(with_webpage: true, seedurl: "runner-site")
    website = Website.create!(
      name: "Runner site",
      seedurl: seedurl,
      graph_name: "https://example.org/#{seedurl}",
      default_language: "en",
      distillator_mode: "shadow"
    )
    create_cache(website, signals: { "transport_success" => true, "content_success" => true }) if with_webpage
    website
  end

  def create_cache(website, signals:, health_status: "healthy")
    url = "https://runner-site.example/event"
    website.webpages.create!(url: url, language: "en", rdf_uri: "rdf:runner-site", rdfs_class: rdfs_classes(:one))
    create_fetch_cache_for_url(url, signals: signals, health_status: health_status)
  end

  def create_fetch_cache_for_url(url, signals:, health_status: "healthy")
    Distillator::FetchCache.create!(
      uri_key: CGI.escape(url),
      normalized_url: url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: signals,
      final_url: url,
      health_status: health_status
    )
  end

  def create_selected_statement(webpage, status:, property: properties(:four), cache: "Runner Title")
    ensure_required_sources(webpage)
    source = Source.create!(
      algorithm_value: "manual=Runner Title",
      selected: true,
      selected_by: "test",
      language: "en",
      render_js: false,
      property: property,
      website: webpage.website
    )
    statement = Statement.create!(
      cache: cache,
      status: status,
      status_origin: "transition_check_test",
      cache_refreshed: 1.hour.ago,
      cache_changed: 1.hour.ago,
      source: source,
      webpage: webpage,
      selected_individual: true
    )
    statement.update_columns(
      cache: cache,
      status: status,
      cache_refreshed: 1.hour.ago,
      cache_changed: 1.hour.ago
    )
    statement
  end

  def mark_publishable(page)
    ensure_required_sources(page)
    sources = page.website.sources.joins(:property).where(properties: { label: %w[Title Dates Location] })
    stored_labels = page.statements.where(selected_individual: true).joins(source: :property).pluck("properties.label")
    sources.index_by { |source| source.property.label }.each do |label, source|
      next if stored_labels.include?(label)

      cache = label == "Dates" ? [1.month.from_now.iso8601].to_json : "Required #{label}"
      page.statements.create!(source: source, cache: cache, status: "ok", selected_individual: true).update_column(:status, "ok")
    end
  end

  def ensure_required_sources(webpage)
    # Paired extraction needs required sources, independent of existing statements.
    %w[Title Dates Location].each do |label|
      next if webpage.website.sources.joins(:property).where(properties: { label: label }).exists?
      definition = Property.create!(label: label, value_datatype: "MyString", uri: "https://example.org/#{label}", rdfs_class: rdfs_classes(:one))
      webpage.website.sources.create!(property: definition, algorithm_value: "manual=Required #{label}", selected: true, language: "en", render_js: false)
    end
  end

  def fetch_result_for(cache:, transport_success: true, content_success: true, blocking_issue_key: nil)
    FetchResult.new(
      cache: cache,
      transport_success_value: transport_success,
      content_success_value: content_success,
      blocking_issue_key: blocking_issue_key,
      http_response_code: cache.http_response_code
    )
  end

  def fake_fetch_cache_store_for(website, cache, transport_success: true, content_success: true, blocking_issue_key: nil)
    results = website.webpages.index_with do
      fetch_result_for(
        cache: cache,
        transport_success: transport_success,
        content_success: content_success,
        blocking_issue_key: blocking_issue_key
      )
    end
    FakeFetchCacheStore.new(results.transform_keys(&:url))
  end

  def fake_cache_compare_for(website, overrides = {})
    defaults = website.webpages.index_with do
      {
        legacy_cache: { html: "<html>ok</html>" },
        legacy_source: "remote_wringer",
        legacy_lookup_status: "ok",
        legacy_lookup_error: nil,
        condenser_source: "local_fetch_cache",
        missing: { legacy: false, condenser: false },
        summary: {
          blocking_regressions: [],
          metadata_only_diffs: [],
          review_needed_diffs: [],
          unknown_diffs: []
        }
      }
    end
    FakeCacheCompare.new(defaults.transform_keys(&:url).merge(overrides))
  end

  def fake_transition_check_service(website:, cache:, fetch: :passed, representative_webpages: nil, representative_webpage_count: nil, candidate_webpage_count: nil, publishable_event_page_count: nil, comparison: nil)
    representative_webpages = representative_webpages.nil? ? Array(website.webpages.first).compact : representative_webpages
    representative_webpage = representative_webpages.first

    stub(
      call: Distillator::TransitionCheck::Result.new(
        website_id: website.id,
        website: website,
        mode: website.distillator_mode.to_sym,
        priority: false,
        active_backend: :wringer,
        latest_cache_status: cache&.health_status.to_s.presence || "unknown",
        cache_present: cache.present?,
        compare_available: true,
        blocking_issues: [],
        warnings: [],
        promotable: false,
        status: :review,
        fetch: fetch,
        statements: :missing,
        export: :missing,
        representative_webpage: representative_webpage,
        representative_webpages: representative_webpages,
        representative_url: representative_webpage&.url,
        representative_webpage_count: representative_webpage_count || representative_webpages.count,
        candidate_webpage_count: candidate_webpage_count || representative_webpages.count,
        publishable_event_page_count: publishable_event_page_count || representative_webpages.count,
        selection_rule: Distillator::TransitionCheck::SELECTION_RULE,
        attempted_condenser_fetch: false,
        condenser_fetch_result: nil,
        comparison: comparison,
        comparison_policy: :operator,
        cache: cache,
        cache_link_payload: {},
        primary_action: "Run transition batch check."
      )
    )
  end
end
