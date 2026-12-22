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

  test "standalone scheduler queues physical roots instead of virtual members including absent IDs" do
    ordinary = @site.webpages.create!(url: "https://example.org/ordinary", rdf_uri: "urn:ordinary",
      rdfs_class: @event_class, language: "en")
    assert_equal 2, BatchJobsController.new.refresh_upcoming_events_jobs(@site.seedurl)
    assert_enqueued_with(job: RefreshWebpageJob, args: [@root.id, "resource_list"])
    assert_enqueued_with(job: RefreshWebpageJob, args: [ordinary.id])
    assert_enqueued_jobs 2, only: RefreshWebpageJob
  end
end
