# frozen_string_literal: true

require "test_helper"

class Distillator::VirtualDocumentStoreTest < ActiveSupport::TestCase
  Store = Distillator::VirtualDocumentStore
  Invalid = Distillator::VirtualDocumentGeneration::Invalid
  T0 = Time.utc(2026, 12, 21, 12)
  T1 = T0 + 3600
  T2 = T1 + 3600

  setup do
    @site = websites(:one)
    @root = root_for(@site, "https://example.org/virtual-test/events")
    @collection = collection_for(@root)
  end

  def root_for(site, url)
    Webpage.create!(website: site, rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"),
      url: url, rdf_uri: "urn:virtual-test:#{site.id}:#{url}", language: "en")
  end

  def collection_for(root)
    Distillator::VirtualDocumentCollection.create!(website: root.website, resource_list: root, source_url: root.url)
  end

  def records(title: "First")
    [{ "id" => 1, "title" => title }, { "id" => 2, "title" => "Second" }]
  end

  def activate(records = self.records, **options)
    args = { collection: @collection, verified_at: T0, complete: true, attempt_key: "attempt-1", projection_revision: "v1" }.merge(options)
    bytes = records.is_a?(String) ? records : JSON.generate(records)
    Store.activate!(snapshot_json: bytes, **args)
  end

  def document(snapshot, id)
    Store.current_document(collection: @collection, generation_id: snapshot.id, record_id: id)
  end

  test "generation activation preserves stable bytes, per-record timestamps and old pinned reads" do
    before = @root.reload.attributes
    page_count, statement_count = Webpage.count, Statement.count
    assert_nil Store.current_generation(collection: @collection)
    first = activate
    second = activate(records(title: "Changed"), attempt_key: "attempt-2", verified_at: T1)

    assert_equal second.id, Store.current_generation(collection: @collection).id
    assert_equal %w[1 2], first.inventory_changes["new_ids"]
    assert_equal ["1"], second.inventory_changes["changed_ids"]
    assert_equal ["2"], second.inventory_changes["unchanged_ids"]
    assert_equal 3, @collection.bodies.count
    assert_equal "First", JSON.parse(document(first, 1).body)["title"]
    assert_equal "Changed", JSON.parse(document(second, 1).body)["title"]
    assert_equal T1, document(second, 1).changed_at
    assert_equal T0, document(second, 2).changed_at
    assert_equal T1, document(second, 2).verified_at
    assert_equal T0, document(first, 2).verified_at
    assert_equal before, @root.reload.attributes
    assert_equal page_count, Webpage.count
    assert_equal statement_count, Statement.count
  end

  test "reordered inputs create a fresh inventory without duplicate document bodies" do
    first = activate
    second = activate(records.reverse.map { |record| record.to_a.reverse.to_h }, attempt_key: "attempt-2", verified_at: T1)
    assert_not_equal first.raw_sha256, second.raw_sha256
    assert_equal first.collection_sha256, second.collection_sha256
    assert_equal [], second.inventory_changes["changed_ids"]
    assert_equal 2, @collection.bodies.count
    assert_equal T1, document(second, 1).verified_at
    assert_equal T0, document(second, 1).changed_at
  end

  test "missing IDs retain last-good evidence and reappearance does not invent changes" do
    first = activate
    second = activate([records.first], attempt_key: "attempt-2", verified_at: T1)
    assert_equal ["2"], second.missing_ids
    assert_nil document(second, 2)
    assert_nil document(second, 99)
    retained = Store.last_good_document(collection: @collection, generation_id: second.id, record_id: 2)
    assert_equal document(first, 2).body, retained.body
    assert_equal T0, retained.verified_at
    third = activate(records, attempt_key: "attempt-3", verified_at: T2)
    assert_equal ["2"], third.inventory_changes["reappeared_ids"]
    assert_equal %w[1 2], third.inventory_changes["unchanged_ids"]
    assert_equal T0, document(third, 2).changed_at
    assert_equal T2, document(third, 2).verified_at
    assert_equal 2, @collection.bodies.count
  end

  test "invalid incomplete and failed structural projections cannot alter the active generation" do
    first = activate
    assert_raises(Invalid) { activate(records, attempt_key: "attempt-2", verified_at: T1, complete: false) }
    assert_raises(Invalid) { activate([], attempt_key: "attempt-2", verified_at: T1) }
    assert_raises(Invalid) { activate('[{"id":1,"id":2}]', attempt_key: "attempt-2", verified_at: T1) }
    assert_raises(RuntimeError) do
      activate(records(title: "New"), attempt_key: "attempt-2", verified_at: T1,
        project: ->(record, _) { raise "projection interrupted" if record["id"] == 2; record })
    end
    assert_equal first.id, Store.current_generation(collection: @collection).id
    assert_equal 1, @collection.generations.count
    assert_equal 2, @collection.bodies.count

    empty = activate([], attempt_key: "attempt-2", verified_at: T1, allow_empty: true)
    assert_equal [], empty.present_ids
    assert_equal %w[1 2], empty.missing_ids
    assert_equal 2, @collection.bodies.count
  end

  test "a database write failure after new body insertion rolls back the generation and bodies" do
    first = activate
    Distillator::VirtualDocumentSnapshot.any_instance.expects(:save!).raises(RuntimeError, "generation insert interrupted")
    assert_raises(RuntimeError) { activate(records(title: "Changed"), attempt_key: "attempt-2", verified_at: T1) }
    assert_equal first.id, Store.current_generation(collection: @collection).id
    assert_equal 1, @collection.generations.count
    assert_equal 2, @collection.bodies.count
  end

  test "retries are idempotent and stale or conflicting attempts cannot become current" do
    first = activate
    retry_result = activate
    assert_equal first.id, retry_result.id
    assert_raises(Store::Conflict) { activate(records(title: "Conflict")) }
    assert_raises(Store::Conflict) { activate(records, projection_revision: "v2") }
    assert_equal 1, @collection.generations.count
    second = activate(records, attempt_key: "attempt-2", verified_at: T1)
    assert_raises(Store::Stale) { activate }
    assert_raises(Store::Stale) { activate(records, attempt_key: "late", verified_at: T0) }
    assert_raises(Store::Stale) { activate(records(title: "Ambiguous"), attempt_key: "equal", verified_at: T1) }
    assert_raises(Store::Stale) { activate(records, attempt_key: "same-receipt", verified_at: T1) }
    assert_equal second.id, Store.current_generation(collection: @collection).id
    assert_equal 2, @collection.generations.count
  end

  test "an independently identified projection revision can change slices without a physical change" do
    first = activate
    second = activate(records, attempt_key: "attempt-2", verified_at: T1, projection_revision: "v2",
      project: ->(record, _) { record.merge("kind" => "Event") })
    assert_equal first.raw_sha256, second.raw_sha256
    assert_equal first.collection_sha256, second.collection_sha256
    assert_equal %w[1 2], second.inventory_changes["changed_ids"]
    assert_equal "Event", JSON.parse(document(second, 1).body)["kind"]
    assert_equal T1, document(second, 1).changed_at
    assert_equal 4, @collection.bodies.count
  end

  test "collection identity is tied to the original ResourceList Website and URL" do
    first = activate
    other_root = root_for(websites(:two), "https://example.org/virtual-test/other")
    other = collection_for(other_root)
    assert_raises(ActiveRecord::RecordNotFound) do
      Store.current_document(collection: other, generation_id: first.id, record_id: 1)
    end
    assert_raises(ActiveRecord::RecordInvalid) do
      Distillator::VirtualDocumentCollection.create!(website: @site, resource_list: other_root, source_url: other_root.url)
    end
    changed_url = "https://example.org/virtual-test/changed"
    assert_raises(ActiveRecord::RecordInvalid) { @root.update!(url: changed_url) }
    assert_equal @collection.source_url, @root.reload.url
    assert_equal first.id, Store.current_generation(collection: @collection).id

    # Inject an inconsistent persisted root to exercise the independent store
    # integrity boundary even when normal Webpage validation prevents it.
    assert @root.update_column(:url, changed_url)
    assert_raises(Store::Conflict) { activate(records, attempt_key: "attempt-2", verified_at: T1) }
    assert_raises(Store::Conflict) { document(first, 1) }
    assert_equal 1, @collection.generations.count
  end

  test "an absent or corrupted body is a read failure and cannot seed a generation" do
    first = activate
    hash = first.manifest.fetch("1").fetch("sha256")
    @collection.bodies.where(sha256: hash).update_all(body: "{}")
    assert_raises(Store::Conflict) { document(first, 1) }
    assert_raises(Store::Conflict) { activate }
    assert_raises(Store::Conflict) { activate(records, attempt_key: "attempt-2", verified_at: T1) }
    assert_equal first.id, Store.current_generation(collection: @collection).id
    assert_equal 1, @collection.generations.count
    @collection.bodies.where(sha256: hash).delete_all
    assert_raises(Store::Conflict) { document(first, 1) }
  end
end
