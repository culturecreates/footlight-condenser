# frozen_string_literal: true

require "test_helper"

class VirtualEventIdentityResolutionTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  Resolver = Distillator::VirtualEventIdentityResolution
  Head = Distillator::VirtualCanonicalHead
  Store = Distillator::VirtualDocumentStore

  setup do
    @site = Website.create!(seedurl: "virtual-canonical-test", graph_name: "https://example.org/canonical-test", default_language: "en")
    @event = RdfsClass.find_or_create_by!(name: "Event")
    list = RdfsClass.find_or_create_by!(name: "ResourceList")
    @root = @site.webpages.create!(url: "https://example.org/calendar.json", rdf_uri: "urn:calendar", rdfs_class: list, language: "en")
    @collection = Distillator::VirtualDocumentCollection.create!(website: @site, resource_list: @root, source_url: @root.url,
      scheduled_single_array: true)
    @old = page("https://example.org/events/old-show/", "footlight:virtual-canonical-test_original-published-identity")
    @first = page("#{@root.url}#7", "footlight:virtual-canonical-test_7")
    @second = page("#{@root.url}#8", "footlight:virtual-canonical-test_8")
    @title = source("Title", "http://schema.org/name", "en", "manual=")
    @dates = source("Dates", "http://schema.org/startDate", "", "manual=")
    @location = source("Location", "http://schema.org/location", "", "manual=")
    @location.property.update!(value_datatype: "xsd:anyURI", expected_class: "Place")
    @future = (Time.current + 3.months).iso8601
    ready(@old, "Original title")
  end

  def page(url, uri)
    @site.webpages.create!(url: url, rdf_uri: uri, rdfs_class: @event, language: "en")
  end

  def source(label, uri, language, algorithm)
    property = @event.properties.find_by(label: label) || Property.create!(rdfs_class: @event, label: label, uri: uri, value_datatype: "xsd:string")
    @site.sources.create!(property: property, language: language, selected: true, auto_review: true, algorithm_value: algorithm)
  end

  def save_value(page, source, value, manual: false)
    page.statements.create!(source: source, cache: value, selected_individual: true, status: "ok", manual: manual)
  end

  def ready(page, title)
    save_value(page, @title, title, manual: page == @old)
    save_value(page, @dates, @future)
    save_value(page, @location, '["Venue","Place",["Venue","http://kg.artsdata.ca/resource/K5-1"]]')
  end

  def configure(adopt_existing: true)
    @collection.configure_canonical_identity!(head_template: "https://example.org/?p={id}", path_prefix: "/events/",
      adopt_existing: adopt_existing)
    @first.reload
    @second.reload
  end

  def resolve(page, id)
    Resolver.resolve!(collection: @collection, webpage: page.reload, record_id: id)
  end

  test "adoption requires an explicit choice and preserves extraction and old statements" do
    assert_raises(ArgumentError) { configure(adopt_existing: false) }
    assert_not @collection.reload.canonical_identity?
    old = @old.statements.order(:id).map(&:attributes)
    configure
    assert @first.virtual_canonical_identity_pending?
    assert @second.virtual_canonical_identity_pending?
    assert_equal old, @old.statements.order(:id).map(&:attributes)
    assert_not @old.reload.virtual_canonical_identity_pending?
  end

  test "reuse exact old RDF URI, retain original until replacement ready and preserve manual authority" do
    configure
    old = @old.statements.order(:id).map(&:attributes)
    Head.expects(:resolve!).with(@collection, "7").once.returns(@old.url)
    binding = resolve(@first, "7")
    assert_equal @old.rdf_uri, binding.rdf_uri
    assert_match(/not yet publishable/, Resolver.activate!(binding: binding, webpage: @first))
    assert_nil @old.reload.virtual_replaced_by_id
    assert @first.reload.virtual_canonical_identity_pending?
    ready(@first, "New title")
    # The separate export-conversion tests cover JSON-LD; here isolate the atomic handover.
    JsonldGenerator.stubs(:dump_events).with([@old.rdf_uri]).returns(JSON.generate([{ "@id" => JsonldGenerator.full_uri(@old.rdf_uri),
      "@type" => ["http://schema.org/Event"] }]))
    assert_nil Resolver.activate!(binding: resolve(@first, "7"), webpage: @first)
    assert_equal @old.rdf_uri, @first.reload.rdf_uri
    assert_equal @first.id, @old.reload.virtual_replaced_by_id
    assert_equal old, @old.statements.order(:id).map(&:attributes)
    assert_equal "Original title", @first.statements.find_by!(source: @title).cache
    assert @first.statements.find_by!(source: @title).manual?
    assert_equal [@first.id], JsonldGenerator.load_all_statements([@old.rdf_uri]).fetch(@old.rdf_uri).map(&:webpage_id).uniq
    assert_equal [@old.rdf_uri], EventsController.new.publishable_events(@site.seedurl)
    assert_equal binding.id, resolve(@first, "7").id
  end

  test "conversion without the established root rolls back the entire legacy handover" do
    configure
    Head.expects(:resolve!).with(@collection, "7").once.returns(@old.url)
    binding = resolve(@first, "7")
    ready(@first, "New title")
    old = @old.statements.order(:id).map(&:attributes)
    JsonldGenerator.expects(:dump_events).with([@old.rdf_uri]).returns("[]")
    assert_match(/does not emit/, Resolver.activate!(binding: binding, webpage: @first))
    assert @first.reload.virtual_canonical_identity_pending?
    assert_nil @old.reload.virtual_replaced_by_id
    assert_equal old, @old.statements.order(:id).map(&:attributes)
    assert_equal "New title", @first.statements.find_by!(source: @title).cache
    assert_equal @old.url, binding.reload.canonical_url
    assert_nil binding.activated_at
  end

  test "failed HEAD is retryable and a sibling activates independently" do
    configure
    Head.expects(:resolve!).with(@collection, "7").twice.raises(Head::Invalid, "HEAD returned HTTP 403").then.returns(@old.url)
    Head.expects(:resolve!).with(@collection, "8").once.returns("https://example.org/events/new-show/")
    assert_nil resolve(@first, "7")
    assert_match(/403/, @collection.event_identities.find_by!(record_id: "7").last_issue)
    binding = resolve(@second, "8")
    assert_nil Resolver.activate!(binding: binding, webpage: @second)
    assert_equal "footlight:virtual-canonical-test_new-show", @second.reload.rdf_uri
    recovered = resolve(@first, "7")
    assert_equal @old.rdf_uri, recovered.rdf_uri
    assert_nil recovered.last_issue
    assert_equal recovered.id, resolve(@first, "7").id
    assert_nil @old.reload.virtual_replaced_by_id
  end

  test "seeded identity does not refetch and collision does not overwrite it" do
    configure
    Store.activate!(collection: @collection, snapshot_json: '[{"id":7},{"id":8}]', verified_at: Time.current,
      complete: true, attempt_key: "seed-test", projection_revision: "v1")
    Resolver.seed!(collection: @collection, record_id: "7", canonical_url: @old.url)
    Head.expects(:resolve!).with(@collection, "8").once.returns(@old.url)
    assert_equal @old.rdf_uri, resolve(@first, "7").rdf_uri
    assert_nil resolve(@second, "8")
    assert_match(/already assigned/, @collection.event_identities.find_by!(record_id: "8").last_issue)
    assert @second.reload.virtual_canonical_identity_pending?
    assert_nil @old.reload.virtual_replaced_by_id
    assert_raises(Resolver::Hold) { Resolver.seed!(collection: @collection, record_id: "7", canonical_url: "https://example.org/events/different/") }
  end
end
