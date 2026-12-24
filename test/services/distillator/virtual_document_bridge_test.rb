# frozen_string_literal: true

require "test_helper"

class Distillator::VirtualDocumentBridgeTest < ActiveSupport::TestCase
  Acquisition = Distillator::VirtualDocumentAcquisition
  Store = Distillator::VirtualDocumentStore
  Input = Distillator::VirtualDocumentInput
  Extraction = Distillator::VirtualDocumentExtraction
  Invalid = Distillator::VirtualDocumentGeneration::Invalid

  setup do
    @site = Website.create!(seedurl: "virtual-bridge-test", graph_name: "https://example.org/virtual-bridge",
      default_language: "en")
    @root = @site.webpages.create!(url: "https://example.org/calendar.json", rdf_uri: "urn:virtual:calendar",
      rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"), language: "en")
    @collection = Distillator::VirtualDocumentCollection.create!(website: @site, resource_list: @root, source_url: @root.url)
    @site.reload
    @event_class = RdfsClass.find_by!(name: "Event")
    @first = @site.webpages.create!(url: Input.url_for(@collection, 1), rdf_uri: "urn:virtual:1",
      rdfs_class: @event_class, language: "en")
    @second = @site.webpages.create!(url: Input.url_for(@collection, 2), rdf_uri: "urn:virtual:2",
      rdfs_class: @event_class, language: "en")
    @bytes = JSON.generate([{ id: 1, title: "First", broken: true }, { id: 2, title: "Second" }])
  end

  def response(at: Time.current, bytes: @bytes, **metadata)
    { status: :ok, http_code: 200, body: bytes, headers: {}, wringer: {
      backend: "native", cache_hit: false, source_timestamp_basis: "distillator_cache_success",
      source_fetched_at: at.utc.iso8601(6), signals: {}
    }.merge(metadata) }
  end

  def acquire(key: "one", **options)
    Acquisition.call(collection: @collection, attempt_key: key, projection_revision: "v1", complete: true, **options)
  end

  def activate(key: "one", at: Time.current, bytes: @bytes)
    Store.activate!(collection: @collection, snapshot_json: bytes, attempt_key: key,
      projection_revision: "v1", verified_at: at, complete: true)
  end

  def extract(input, algorithm, fetch: nil)
    Dsl::Core::AlgorithmRunner.new(url: input.url, render_js: false, tracer: Dsl::Tracing::NullTracer.new,
      scrape_options: { virtual_document_input: input, page_fetch: fetch }).run(algorithm)
  end

  test "one fresh physical acquisition feeds both root DSL and independent pinned Event DSL" do
    travel_to Time.current.change(usec: 0) do
      Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).once.returns(response)
      result = acquire
      Dsl::Core::AlgorithmRunner.any_instance.expects(:fetch_result_for_without_pacing).never
      assert_equal [[1, 2]], extract(result.input, "json=$json.map { |e| e.fetch('id') }")
      first = Input.for_event!(collection: @collection, generation_id: result.snapshot.id, webpage: @first)
      second = Input.for_event!(collection: @collection, generation_id: result.snapshot.id, webpage: @second)
      assert_equal ["First"], extract(first, "json=$json.fetch('title')")
      assert_equal ["Second"], extract(second, "json_url=$url;json=$json.fetch('title')")
      assert_equal "abort_update", extract(first, "json_url='#{@root.url}'").first
      assert_equal "abort_update", extract(first, "api='#{@root.url}'").first
      assert_equal "abort_update", extract(first, "json_url='#{@second.url}'").first
      fetch = Statements::PageFetch.new(render_js: false, scrape_options: {})
      fetch.observe_statement!
      assert_equal ["First"], extract(first, "json=$json.fetch('title')", fetch: fetch)
      proof = fetch.observation.snapshot(result: "saved", recorded_at: Time.current).with_indifferent_access
      assert_equal "derived", proof.dig(:primary, :usage)
      assert_equal result.snapshot.id, proof.dig(:primary, :virtual_generation_id)
      assert_nil proof.dig(:primary, :http_status)
    end
  end

  test "public URL is verified identity rather than the virtual input address" do
    @collection.configure_canonical_identity!(head_template: "https://example.org/?p={id}", path_prefix: "/events/", adopt_existing: true)
    snapshot = activate
    Dsl::Core::AlgorithmRunner.any_instance.expects(:fetch_result_for_without_pacing).never
    input = Input.for_event!(collection: @collection, generation_id: snapshot.id, webpage: @first.reload)
    assert_equal "abort_update", extract(input, "ruby=[$public_url]").first
    assert_equal [@first.url, "First"], extract(input, "ruby=[$url];json=$json.fetch('title')")

    canonical = "https://example.org/events/first/"
    Distillator::VirtualCanonicalHead.expects(:resolve!).with(@collection, "1").once.returns(canonical)
    binding = Distillator::VirtualEventIdentityResolution.resolve!(collection: @collection, webpage: @first, record_id: "1")
    input = Input.for_event!(collection: @collection, generation_id: snapshot.id, webpage: @first)
    assert_equal canonical, input.public_url
    fetch = Statements::PageFetch.new(render_js: false, scrape_options: {})
    fetch.observe_statement!
    assert_equal [canonical, @first.url, "First"], extract(input, "ruby=[$public_url,$url];json=$json.fetch('title')", fetch: fetch)
    proof = fetch.observation.snapshot(result: "saved", recorded_at: Time.current).with_indifferent_access
    assert_equal canonical, proof.dig(:primary, :virtual_canonical_url)
    assert_equal "head", proof.dig(:primary, :virtual_identity_resolution_method)
    assert_equal binding.resolved_at.utc.iso8601(6), proof.dig(:primary, :virtual_identity_resolved_at)
    assert_equal snapshot.id, proof.dig(:primary, :virtual_generation_id)

    ordinary = Dsl::Core::AlgorithmRunner.new(url: canonical, render_js: false, tracer: Dsl::Tracing::NullTracer.new)
    assert_equal [canonical], ordinary.run("ruby=[$public_url]")
    unpinned = Dsl::Core::AlgorithmRunner.new(url: @first.url, render_js: false, tracer: Dsl::Tracing::NullTracer.new,
      scrape_options: { website: @site })
    assert_equal "abort_update", unpinned.run("ruby=[$public_url]").first
    assert_equal [@first.url], unpinned.run("ruby=[$url]")
  end

  test "cached stale blocked and unverified legacy responses never activate a generation" do
    travel_to Time.current.change(usec: 0) do
      first = activate(at: 1.hour.ago)
      [
        response(cache_hit: true), response(at: 1.minute.ago), response(backend: "legacy"),
        response(signals: { last_good_preserved_failure: true }),
        response.merge(status: :abort, http_code: 403)
      ].each_with_index do |result, index|
        Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).once.returns(result)
        assert_raises(Invalid) { acquire(key: "attempt-#{index}") }
        assert_equal first.id, Store.current_generation(collection: @collection).id
      end
      Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).never
      assert_raises(Invalid) { acquire(complete: false) }
    end
  end

  test "the ordinary Statement path preserves manual and unselected Sources and isolates a failed Event" do
    title = Property.create!(rdfs_class: @event_class, label: "Title", uri: "urn:virtual:title", value_datatype: "xsd:string")
    selected = @site.sources.create!(property: title, language: "en", selected: true, auto_review: true,
      algorithm_value: "json=$json.fetch('broken', false) ? (raise 'bad Event') : $json.fetch('title')")
    unselected = @site.sources.create!(property: title, language: "en", selected: false,
      algorithm_value: "json=raise 'unselected must never run'")
    keywords = Property.create!(rdfs_class: @event_class, label: "Keywords", uri: "urn:virtual:keywords", value_datatype: "xsd:string")
    @site.sources.create!(property: keywords, language: "en", selected: true,
      algorithm_value: "json=raise 'optional failure'")
    manual = @site.sources.create!(property: title, language: "en", selected: true, algorithm_value: "manual=not the saved override")
    saved_override = @second.statements.create!(source: manual, selected_individual: true, manual: true,
      cache: "Manual override", status: "ok", status_origin: "condenser_refresh")
    # Keep this Source manual for both Events so only the selected JSON Source is evaluated.
    @first.statements.create!(source: manual, selected_individual: true, manual: true,
      cache: "Manual first", status: "ok", status_origin: "condenser_refresh")
    snapshot = activate
    Dsl::Core::AlgorithmRunner.any_instance.expects(:fetch_result_for_without_pacing).never
    helper = StatementsHelper.build_refresh_proxy(cookies: {})
    assert_not_empty Extraction.call(webpage: @first, collection: @collection, generation_id: snapshot.id, refresh_helper: helper)
    assert_empty Extraction.call(webpage: @second, collection: @collection, generation_id: snapshot.id, refresh_helper: helper)
    stat = @second.statements.find_by!(source: selected)
    assert_equal "Second", stat.cache
    assert_equal snapshot.id, stat.fetch_provenance.dig("saved", "primary", "virtual_generation_id")
    assert_equal "Manual override", saved_override.reload.cache
    assert_not @second.statements.exists?(source: unselected)
  end

  test "old pins can be read but not used to overwrite current Statements and missing IDs are not fallback fetches" do
    first = activate(at: 1.hour.ago)
    second = activate(key: "two", bytes: JSON.generate([{ id: 2, title: "New" }]))
    assert_equal "First", JSON.parse(Input.for_event!(collection: @collection, generation_id: first.id, webpage: @first).body)["title"]
    assert_raises(Store::Stale) { Extraction.call(webpage: @first, collection: @collection, generation_id: first.id) }
    assert_raises(Invalid) { Input.for_event!(collection: @collection, generation_id: second.id, webpage: @first) }
    assert_raises(Invalid) { Input.for_event!(collection: @collection, generation_id: second.id, webpage: @root) }
  end
end
