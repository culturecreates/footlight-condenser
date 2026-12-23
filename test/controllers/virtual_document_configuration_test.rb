# frozen_string_literal: true

require "test_helper"

class VirtualDocumentConfigurationTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @previous_queue_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = Website.create!(seedurl: "virtual-configuration-test", graph_name: "https://example.org/virtual-configuration",
      default_language: "en")
    @list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    @event_class = RdfsClass.find_or_create_by!(name: "Event")
    @url = "https://example.org/calendar.json"
  end

  test "canonical HEAD identity is optional and configured without fetching or publishing" do
    root = @site.webpages.create!(url: @url, rdf_uri: "urn:virtual:calendar", rdfs_class: @list_class, language: "en")
    get edit_webpage_path(root)
    assert_select "input[name=canonical_head_template]"
    assert_select "input[name=canonical_path_prefix]"
    Distillator::VirtualCanonicalHead.expects(:resolve!).never
    assert_no_enqueued_jobs do
      patch configure_virtual_collection_webpage_path(root), params: { collection_mode: "enabled", record_id_key: "id",
        canonical_head_template: "https://example.org/?p={id}", canonical_path_prefix: "/events/" }
    end
    assert_response :see_other
    collection = Distillator::VirtualDocumentCollection.find_by!(resource_list_id: root.id)
    assert collection.canonical_identity?
    assert_equal "https://example.org/?p={id}", collection.canonical_head_template
    assert_equal "/events/", collection.canonical_path_prefix
    get webpage_path(root)
    assert_select "#virtual-collection-status", text: /Canonical identity enabled/
  end

  teardown do
    ActiveJob::Base.queue_adapter = @previous_queue_adapter
  end

  test "operator creates a ResourceList enables it refreshes records and pauses without changing legacy Statements" do
    old = @site.webpages.create!(url: "https://example.org/legacy-event", rdf_uri: "urn:legacy:event",
      rdfs_class: @event_class, language: "en")
    title = source(@event_class, "Title", "json=$json.fetch('title')")
    legacy = old.statements.create!(source: title, cache: "Legacy title", status: "ok", selected_individual: true, manual: true)
    previous = legacy.reload.attributes

    get new_webpage_path(seedurl: @site.seedurl)
    assert_response :success
    assert_difference -> { @site.webpages.count }, 1 do
      post webpages_path, params: { webpage: { website_id: @site.id, url: @url, rdf_uri: "urn:virtual:calendar",
        rdfs_class_id: @list_class.id, language: "en" } }
    end
    assert_response :redirect
    root = @site.webpages.find_by!(url: @url)
    get edit_webpage_path(root)
    assert_response :success
    assert_select "form[action=?]", configure_virtual_collection_webpage_path(root), count: 1
    assert_select "input[name=record_id_key][value=id]"

    assert_no_difference ["Webpage.count", "Statement.count", "Distillator::VirtualDocumentSnapshot.count"] do
      assert_difference "Distillator::VirtualDocumentCollection.count", 1 do
        assert_no_enqueued_jobs do
          patch configure_virtual_collection_webpage_path(root), params: { collection_mode: "enabled", record_id_key: "record_key" }
        end
      end
    end
    assert_response :see_other
    collection = Distillator::VirtualDocumentCollection.find_by!(resource_list_id: root.id)
    assert_equal [@site.id, @url, "record_key", true], collection.attributes.values_at("website_id", "source_url", "id_key", "scheduled_single_array")

    source(@list_class, "RDF Class", "manual=Event")
    source(@list_class, "Webpage URL List", "json=$json.map { |e| $url + '#' + e.fetch('record_key').to_s }.to_json")
    source(@list_class, "URI List", "json=$json.map { |e| 'urn:virtual:' + e.fetch('record_key').to_s }.to_json")
    ApplicationController.stubs(:helpers).returns(StatementsHelper.build_refresh_proxy(cookies: {}))
    travel_to 2.seconds.from_now.change(usec: 0) do
      bytes = JSON.generate([{ record_key: 7, title: "New first" }, { record_key: 8, title: "New second" }])
      response = { status: :ok, http_code: 200, body: bytes, headers: {}, wringer: {
        backend: "native", cache_hit: false, source_timestamp_basis: "distillator_cache_success",
        source_fetched_at: Time.current.utc.iso8601(6), signals: {}
      } }
      Dsl::Core::AlgorithmRunner.any_instance.expects(:refetch_source).once.returns(response)
      Dsl::Core::AlgorithmRunner.any_instance.expects(:fetch_result_for_without_pacing).never
      ExportGraphToDatabus.expects(:export_events).never
      get webpage_path(root)
      assert_select "form[action=?]", refresh_statements_webpage_path(root), count: 1
      perform_enqueued_jobs(only: RefreshWebpageJob) do
        post refresh_statements_webpage_path(root)
      end
      assert_response :see_other
      generation = collection.latest_generation
      assert_equal %w[7 8], generation.present_ids
      assert_equal ["New first", "New second"], [7, 8].map { |id| @site.webpages.find_by!(url: "#{@url}##{id}").statements.find_by!(source: title).cache }
      assert_equal previous, legacy.reload.attributes

      get webpage_path(root)
      assert_select "#virtual-collection-status", text: /Latest retained generation/
      get edit_website_path(@site)
      assert_select "#website-virtual-collections a", text: @url

      travel 1.second
      assert_no_difference ["Webpage.count", "Statement.count", "Distillator::VirtualDocumentSnapshot.count"] do
        assert_no_enqueued_jobs do
          patch configure_virtual_collection_webpage_path(root), params: { collection_mode: "paused" }
        end
      end
      assert_not collection.reload.scheduled_single_array?
      assert_equal generation.id, collection.latest_generation.id
      get webpage_path(root)
      assert_select "#virtual-collection-status", text: /Paused/
      assert_select "form[action=?]", refresh_statements_webpage_path(root), count: 0
      assert_no_enqueued_jobs do
        post refresh_statements_webpage_path(root)
        assert_match(/paused/, flash[:alert])
        member = @site.webpages.find_by!(url: "#{@url}#7")
        post refetch_source_webpage_path(member)
        assert_match(/no independent source fetch/, flash[:alert])
        post refresh_statements_webpage_path(member)
        assert_match(/paused/, flash[:alert])
      end
      assert_no_difference "Distillator::VirtualDocumentCollection.count" do
        patch configure_virtual_collection_webpage_path(root), params: { collection_mode: "enabled" }
      end
      assert collection.reload.scheduled_single_array?
      assert_equal generation.id, collection.latest_generation.id
      assert_equal previous, legacy.reload.attributes
      assert_equal "virtual_collection_inventory_unverified",
        Distillator::TransitionEventInventory.new(as_of: Time.current).snapshot_for(root.reload)[:reason]
      patch configure_virtual_collection_webpage_path(root), params: { collection_mode: "enabled", record_id_key: "different" }
      assert_match(/cannot be changed/, flash[:alert])
      assert_equal "record_key", collection.reload.id_key
    end
  end

  test "configuration rejects non ResourceLists and cross site discovery without mutations" do
    other_site = Website.create!(seedurl: "virtual-config-target", graph_name: "https://example.org/target", default_language: "en")
    event = @site.webpages.create!(url: @url, rdf_uri: "urn:invalid:event", rdfs_class: @event_class, language: "en")
    linked = @site.webpages.create!(url: "#{@url}?linked=1", rdf_uri: "urn:invalid:list",
      rdfs_class: @list_class, language: "en", discovery_target_website: other_site)
    [event, linked].each do |page|
      assert_no_difference "Distillator::VirtualDocumentCollection.count" do
        patch configure_virtual_collection_webpage_path(page), params: { collection_mode: "enabled", record_id_key: "id" }
      end
      assert_response :see_other
      assert flash[:alert].present?
    end
  end

  test "registered root cannot be repointed through legacy edit even when paused" do
    root = @site.webpages.create!(url: @url, rdf_uri: "urn:virtual:calendar", language: "en", rdfs_class: @list_class)
    collection = Distillator::VirtualDocumentCollection.create!(website: @site, resource_list: root, source_url: @url,
      scheduled_single_array: false)
    patch webpage_path(root), params: { webpage: { url: "https://example.org/different.json" } }
    assert_response :unprocessable_entity
    assert_equal @url, root.reload.url
    assert_equal @url, collection.reload.source_url
  end

  private

  def source(klass, label, algorithm)
    property = klass.properties.find_by(label: label) ||
      Property.create!(rdfs_class: klass, label: label, uri: "urn:virtual-config:#{label.parameterize}", value_datatype: "xsd:string")
    @site.sources.create!(property: property, language: "en", selected: true, auto_review: true, algorithm_value: algorithm)
  end
end
