# frozen_string_literal: true

require "test_helper"

class VirtualDocumentSchedulingTest < ActiveJob::TestCase
  self.fixture_table_names = []
  Input = Distillator::VirtualDocumentInput
  Store = Distillator::VirtualDocumentStore

  setup do
    @previous_queue_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = Website.create!(seedurl: "virtual-scheduler-test", graph_name: "https://example.org/virtual-scheduler",
      default_language: "en")
    @list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    @event_class = RdfsClass.find_or_create_by!(name: "Event")
    @root = @site.webpages.create!(url: "https://example.org/calendar.json", rdf_uri: "urn:virtual:calendar",
      rdfs_class: @list_class, language: "en")
    @collection = Distillator::VirtualDocumentCollection.create!(website: @site, resource_list: @root,
      source_url: @root.url, scheduled_single_array: true)
    @first = event(1, "urn:existing:1")
    @missing = event(9, "urn:existing:9")
    source(@list_class, "RDF Class", "manual=Event")
    @url_source = source(@list_class, "Webpage URL List",
      "json=$json.map { |e| $url + '#' + e.fetch('id').to_s }.to_json")
    source(@list_class, "URI List", "json=$json.map { |e| 'urn:virtual:' + e.fetch('id').to_s }.to_json")
    @title = source(@event_class, "Title", "json=$json.fetch('title')")
    @bytes = JSON.generate([{ id: 1, title: "First" }, { id: 2, title: "Second" }])
    ApplicationController.stubs(:helpers).returns(StatementsHelper.build_refresh_proxy(cookies: {}))
  end

  teardown do
    ActiveJob::Base.queue_adapter = @previous_queue_adapter
  end

  def event(id, uri)
    @site.webpages.create!(url: Input.url_for(@collection, id), rdf_uri: uri,
      rdfs_class: @event_class, language: "en")
  end

  def source(klass, label, algorithm)
    property = klass.properties.find_by(label: label) ||
      Property.create!(rdfs_class: klass, label: label, uri: "urn:virtual:#{label.parameterize}", value_datatype: "xsd:string")
    @site.sources.create!(property: property, language: "en", selected: true, auto_review: true, algorithm_value: algorithm)
  end

  def fresh_response(bytes = @bytes)
    { status: :ok, http_code: 200, body: bytes, headers: {}, wringer: {
      backend: "native", cache_hit: false, source_timestamp_basis: "distillator_cache_success",
      source_fetched_at: Time.current.utc.iso8601(6), signals: {}
    } }
  end

  test "scheduled root fetches once imports exact inventory and queues only pinned present Events" do
    travel_to 2.seconds.from_now.change(usec: 0) do
      Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).once.returns(fresh_response)
      Dsl::Core::AlgorithmRunner.any_instance.expects(:fetch_result_for_without_pacing).never
      Distillator::WebpageRemovalCandidate.expects(:call).never
      assert_enqueued_jobs 2, only: RefreshWebpageJob do
        RefreshWebpageJob.perform_now(@root.id, "resource_list")
      end
      snapshot = Store.current_generation(collection: @collection)
      assert_equal %w[1 2], snapshot.present_ids
      inventory = Distillator::TransitionEventInventory.new(as_of: Time.current).snapshot_for(@root.reload)
      assert_equal "event", inventory[:status]
      assert_equal [snapshot.id, "verified", "verified", 2, 2], inventory[:virtual_collection].values_at(
        :generation_id, :physical_state, :inventory_state, :present_count, :new_count)
      second = @site.webpages.find_by!(url: Input.url_for(@collection, 2))
      assert_equal "urn:existing:1", @first.reload.rdf_uri
      assert_equal "urn:virtual:2", second.rdf_uri
      assert @missing.reload.persisted?
      assert_enqueued_with(job: RefreshWebpageJob, args: [@first.id, { virtual_collection_id: @collection.id, virtual_generation_id: snapshot.id }])
      assert_enqueued_with(job: RefreshWebpageJob, args: [second.id, { virtual_collection_id: @collection.id, virtual_generation_id: snapshot.id }])
      assert_enqueued_jobs 0, only: AddWebpagesJob

      [@first, second].each do |page|
        RefreshWebpageJob.perform_now(page.id, { virtual_collection_id: @collection.id, virtual_generation_id: snapshot.id })
      end
      assert_equal "First", @first.statements.find_by!(source: @title).cache
      stat = second.statements.find_by!(source: @title)
      assert_equal "Second", stat.cache
      assert_equal snapshot.id, stat.fetch_provenance.dig("saved", "primary", "virtual_generation_id")
      assert_not @missing.statements.exists?(source: @title)
      evidence = Distillator::WebpageOperationEvidence.for_pages([@first, second, @missing])
      assert_equal :not_applicable, evidence.fetch(@first.id).dig(:fetch, :state)
      assert_equal [:fresh, snapshot.id, 1], evidence.fetch(second.id).dig(:virtual_document).values_at(:state, :generation_id, :current_generation_statement_count)
      assert_equal :unknown, evidence.fetch(@missing.id).dig(:virtual_document, :state)
    end
  end

  test "canonical mode resolves each new record once through scheduled refresh and retains the verified mappings" do
    official = source(@event_class, "Official Webpage", "ruby=[$public_url]")
    official.property.update!(uri: "http://schema.org/url", value_datatype: "xsd:string")
    official.update!(language: "")
    webpage_class = RdfsClass.find_or_create_by!(name: "WebPage")
    unless @event_class.properties.exists?(value_datatype: "bnode", expected_class: "WebPage")
      @event_class.properties.create!(label: "Main entity of page", uri: "http://schema.org/mainEntityOfPage",
        value_datatype: "bnode", expected_class: "WebPage")
    end
    link = source(webpage_class, "Webpage link", "ruby=[$public_url]")
    link.property.update!(uri: "http://schema.org/url", value_datatype: "xsd:string")
    @collection.configure_canonical_identity!(head_template: "https://example.org/?p={id}", path_prefix: "/events/", adopt_existing: true)
    Distillator::VirtualCanonicalHead.expects(:resolve!).with(@collection, "1").once.returns("https://example.org/events/first/")
    Distillator::VirtualCanonicalHead.expects(:resolve!).with(@collection, "2").once.returns("https://example.org/events/second/")
    Dsl::Core::AlgorithmRunner.any_instance.expects(:fetch_result_for_without_pacing).never
    travel_to 2.seconds.from_now.change(usec: 0) do
      2.times do
        Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).once.returns(fresh_response)
        RefreshWebpageJob.perform_now(@root.id, "resource_list")
        snapshot = Store.current_generation(collection: @collection)
        [1, 2].each do |id|
          page = @site.webpages.find_by!(url: Input.url_for(@collection, id))
          RefreshWebpageJob.perform_now(page.id, { virtual_collection_id: @collection.id, virtual_generation_id: snapshot.id })
        end
        assert_equal "footlight:virtual-scheduler-test_first", @first.reload.rdf_uri
        second = @site.webpages.find_by!(url: Input.url_for(@collection, 2))
        assert_equal "footlight:virtual-scheduler-test_second", second.rdf_uri
        assert_not second.virtual_canonical_identity_pending?
        [@first, second].zip(%w[first second]).each do |page, slug|
          expected = "https://example.org/events/#{slug}/"
          assert_equal Input.url_for(@collection, slug == "first" ? 1 : 2), page.url
          assert_equal expected, page.statements.find_by!(source: official).cache
          assert_equal expected, page.statements.find_by!(source: link).cache
          assert_equal expected, page.statements.find_by!(source: link).fetch_provenance.dig("saved", "primary", "virtual_canonical_url")
        end
        assert_equal 2, @collection.event_identities.where.not(activated_at: nil).count
        assert_equal 2, @collection.event_identities.where.not(canonical_url: nil).count
        travel 1.minute
      end
    end
    graph = JSON.parse(JsonldGenerator.dump_events([@first.rdf_uri]))
    nodes = graph.is_a?(Array) ? graph : graph.fetch("@graph", [graph])
    public_url = "https://example.org/events/first/"
    event_node = nodes.find { |node| node["@id"] == JsonldGenerator.full_uri(@first.rdf_uri) }
    assert_includes event_node.fetch("http://schema.org/url").map { |value| value["@value"] }, public_url
    webpage_node_id = event_node.fetch("http://schema.org/mainEntityOfPage").first.fetch("@id")
    webpage_node = nodes.find { |node| node["@id"] == webpage_node_id }
    assert_includes webpage_node.fetch("http://schema.org/url").map { |value| value["@value"] }, public_url
    refute_includes JSON.generate(nodes), @first.url
    assert @missing.reload.virtual_canonical_identity_pending?
    assert_nil @collection.event_identities.find_by(record_id: "9")
  end

  test "nested Location extraction is isolated and a sibling virtual Event reconciles normally" do
    @site.update!(province: nil)
    location = source(@event_class, "Location",
      "json=$json.fetch('location');ruby=$url.end_with?('#1') ? [$array.flatten] : $array.flatten")
    location.property.update!(value_datatype: "xsd:anyURI", expected_class: "Place", uri: "http://schema.org/location")
    second = event(2, "urn:virtual:2")
    saved = @first.statements.create!(source: location, selected_individual: true, status: "ok",
      cache: '["Retained venue","Place",["Retained venue","http://kg.artsdata.ca/resource/K5-1"]]')
    before = saved.reload.attributes.slice("cache", "cache_changed", "cache_refreshed", "status")
    travel_to 2.seconds.from_now.change(usec: 0) do
      bytes = JSON.generate([{ id: 1, title: "First", location: "Nested venue" },
        { id: 2, title: "Second", location: "Good venue" }])
      snapshot = Store.activate!(collection: @collection, snapshot_json: bytes, verified_at: Time.current,
        complete: true, attempt_key: "mixed-location", projection_revision: "identity-v1")
      HTTParty.expects(:get).with("http://localhost:#{ARTSDATA_API_PORT}/recon?query=Good%20venue&type=Place").once.returns(
        { "result" => [{ "id" => "K5-2", "name" => "Good venue", "match" => true }] })
      Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).never
      Dsl::Core::AlgorithmRunner.any_instance.expects(:fetch_result_for_without_pacing).never

      errors = Distillator::VirtualDocumentExtraction.call(webpage: @first, collection: @collection, generation_id: snapshot.id)
      assert_includes errors.to_s, "InvalidLinkedDataInput"
      assert_equal before, saved.reload.attributes.slice(*before.keys)
      assert_equal "First", @first.statements.find_by!(source: @title).cache
      assert_empty Distillator::VirtualDocumentExtraction.call(webpage: second, collection: @collection, generation_id: snapshot.id)
      assert_equal "Second", second.statements.find_by!(source: @title).cache
      assert_equal ["http://kg.artsdata.ca/resource/K5-2"],
        JsonUriWrapper.extract_uris_from_cache(second.statements.find_by!(source: location).cache)
    end
  end

  test "virtual document freshness changes independently of saved Statement and database timestamps" do
    travel_to 2.seconds.from_now.change(usec: 0) do
      Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).once.returns(fresh_response)
      RefreshWebpageJob.perform_now(@root.id, "resource_list")
      first = Store.current_generation(collection: @collection)
      other = @site.webpages.find_by!(url: Input.url_for(@collection, 2))
      RefreshWebpageJob.perform_now(other.id, { virtual_collection_id: @collection.id, virtual_generation_id: first.id })
      before = Distillator::WebpageOperationEvidence.for_pages([other]).fetch(other.id)
      assert_equal 1, before.dig(:virtual_document, :current_generation_statement_count)
      saved_at = other.statements.find_by!(source: @title).cache_refreshed
      record_updated_at = other.reload.updated_at

      travel 1.minute
      newest = Store.activate!(collection: @collection, snapshot_json: JSON.generate([{ id: 2, title: "Second" }]),
        verified_at: Time.current, complete: true, attempt_key: "missing-first", projection_revision: "identity-v1")
      Distillator::FetchService.expects(:fetch_result).never
      assert_no_difference ["Statement.count", "Distillator::VirtualDocumentSnapshot.count"] do
        rows = Distillator::WebpageOperationEvidence.for_pages([@first, other])
        retained = rows.fetch(@first.id).fetch(:virtual_document)
        current = rows.fetch(other.id).fetch(:virtual_document)
        assert_equal [:missing, false, first.verified_at], retained.values_at(:state, :present, :verified_at)
        assert_equal [:fresh, "unchanged", newest.id, newest.verified_at, first.verified_at, 0],
          current.values_at(:state, :change_kind, :generation_id, :verified_at, :changed_at, :current_generation_statement_count)
        assert_equal saved_at, rows.fetch(other.id).dig(:extraction, :last_success_at)
        assert_equal record_updated_at, other.reload.updated_at
      end
    end
  end

  test "a newer physical generation cannot reuse the previous verified list pair even when the URLs are identical" do
    travel_to 2.seconds.from_now.change(usec: 0) do
      Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).once.returns(fresh_response)
      RefreshWebpageJob.perform_now(@root.id, "resource_list")
      first = Store.current_generation(collection: @collection)
      assert_equal "event", Distillator::TransitionEventInventory.new(as_of: Time.current).snapshot_for(@root.reload)[:status]
      original_identities = @site.webpages.event_pages.pluck(:url, :rdf_uri).sort
      travel 1.minute
      second = Store.activate!(collection: @collection, snapshot_json: @bytes, verified_at: Time.current,
        complete: true, attempt_key: "unimported-generation", projection_revision: "identity-v1")
      assert_not_equal first.id, second.id
      assert_equal 2, @collection.bodies.count

      observation = Health::ResourceListObservation.call(website: @site.reload)
      assert_equal "discovery_unverified", observation[:event_inventory_status]
      assert_equal 0, observation[:verified_event_list_count]
      assert_equal "virtual_collection_inventory_unverified", observation.dig(:issue, :code)
      assert_equal [1, 1, 0, 2, 0, 2], observation[:virtual_collections].values_at(
        :configured_count, :generation_count, :inventory_verified_count, :present_count, :changed_count, :unchanged_count)
      list = observation[:lists].find { |row| row[:webpage_id] == @root.id }
      assert_equal [second.id, "verified", "unverified"], list[:virtual_collection].values_at(:generation_id, :physical_state, :inventory_state)
      assert_equal original_identities, @site.webpages.event_pages.pluck(:url, :rdf_uri).sort
      assert_equal observation[:virtual_collections], Health::ResourceListObservation.compact(observation)[:virtual_collections]
    end
  end

  test "mismatched discovery inventory leaves no partial list or Event jobs" do
    @url_source.update!(algorithm_value: "json=[$url + '#1'].to_json")
    travel_to 2.seconds.from_now.change(usec: 0) do
      Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).once.returns(fresh_response)
      Dsl::Core::AlgorithmRunner.any_instance.expects(:fetch_result_for_without_pacing).never
      assert_no_difference "Webpage.count" do
        assert_no_enqueued_jobs(only: [RefreshWebpageJob, AddWebpagesJob]) do
          RefreshWebpageJob.perform_now(@root.id, "resource_list")
        end
      end
      assert_not @root.statements.exists?
      assert_equal %w[1 2], Store.current_generation(collection: @collection).present_ids
    end
  end

  test "an unpinned Event or direct import cannot fetch or use a stale list" do
    Distillator::RefreshRunner.expects(:call).never
    Distillator::WebpageRemovalCandidate.expects(:call).never
    Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).never
    RefreshWebpageJob.perform_now(@first.id)
    assert_not @first.statements.exists?
    assert_raises(AddWebpagesJob::InvalidResourceListError) { AddWebpagesJob.perform_now(@root.id) }
  end

  test "paused collection reserves root and member URLs and preserves independent ordinary scheduling" do
    ordinary = @site.webpages.create!(url: "https://example.org/ordinary", rdf_uri: "urn:ordinary",
      rdfs_class: @event_class, language: "en")
    snapshot = Store.activate!(collection: @collection, snapshot_json: @bytes, verified_at: Time.current,
      complete: true, attempt_key: "before-pause", projection_revision: "identity-v1")
    @collection.update!(scheduled_single_array: false)
    Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).never
    Distillator::RefreshRunner.expects(:call).never
    Distillator::WebpageRemovalCandidate.expects(:call).never
    assert_no_enqueued_jobs do
      RefreshWebpageJob.perform_now(@root.id, "resource_list")
      RefreshWebpageJob.perform_now(@first.id)
      RefreshWebpageJob.perform_now(@first.id, { virtual_collection_id: @collection.id, virtual_generation_id: snapshot.id })
    end
    assert_raises(AddWebpagesJob::InvalidResourceListError) { AddWebpagesJob.perform_now(@root.id) }
    assert_not @first.statements.exists?
    assert_equal snapshot.id, Store.current_generation(collection: @collection).id
    inventory = Distillator::TransitionEventInventory.new(as_of: Time.current).snapshot_for(@root)
    assert_equal "virtual_collection_paused", inventory[:reason]
    assert_equal "paused", inventory.dig(:virtual_collection, :inventory_state)
    assert_equal false, Distillator::WebpageOperationEvidence.for_pages([@first]).fetch(@first.id).dig(:virtual_document, :scheduled)
    assert_equal 1, BatchJobsController.new.refresh_upcoming_events_jobs(@site.seedurl)
    assert_enqueued_with(job: RefreshWebpageJob, args: [ordinary.id])
    assert_enqueued_jobs 1, only: RefreshWebpageJob
    clear_enqueued_jobs
    sibling_root = @site.webpages.create!(url: "https://example.org/ordinary-list", rdf_uri: "urn:ordinary:list",
      rdfs_class: @list_class, language: "en")
    BatchJobsController.new.check_for_new_webpages_jobs(@site.seedurl)
    assert_enqueued_with(job: RefreshWebpageJob, args: [sibling_root.id, "resource_list"])
    assert_enqueued_jobs 1, only: RefreshWebpageJob
  end

  test "standalone scheduler queues physical roots instead of virtual members including absent IDs" do
    ordinary = @site.webpages.create!(url: "https://example.org/ordinary", rdf_uri: "urn:ordinary",
      rdfs_class: @event_class, language: "en")
    assert_equal 2, BatchJobsController.new.refresh_upcoming_events_jobs(@site.seedurl)
    assert_enqueued_with(job: RefreshWebpageJob, args: [@root.id, "resource_list"])
    assert_enqueued_with(job: RefreshWebpageJob, args: [ordinary.id])
    assert_enqueued_jobs 2, only: RefreshWebpageJob
  end
end
