# frozen_string_literal: true

require "test_helper"

class Distillator::VirtualDocumentGenerationTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  T0 = Time.utc(2026, 12, 21, 12)
  T1 = T0 + 3600
  T2 = T1 + 3600
  Invalid = Distillator::VirtualDocumentGeneration::Invalid

  def generate(records, **options)
    options = { collection_key: "site:418:calendar", verified_at: T0, complete: true }.merge(options)
    bytes = records.is_a?(String) ? records : JSON.generate(records)
    Distillator::VirtualDocumentGeneration.new(snapshot_json: bytes, **options)
  end

  def sample
    [
      { "id" => 1, "title" => "Rires à Yamachiche", "location" => { "name" => "Brasserie", "city" => "Yamachiche" },
        "dates" => ["2027-02-05", "2027-02-06"], "facebook" => "venue-a", "sold_out" => false },
      { "id" => 2, "title" => "Gregory et Julia Charles", "facebook" => "venue-b", "price" => 0 }
    ]
  end

  test "field order and collection record order do not falsely update any document" do
    first = generate(sample)
    reordered = sample.reverse.map { |record| record.to_a.reverse.to_h }
    reordered.last["location"] = reordered.last["location"].to_a.reverse.to_h
    second = generate(reordered, previous: first, verified_at: T1)

    assert_not_equal first.raw_sha256, second.raw_sha256
    assert_equal first.collection_sha256, second.collection_sha256
    assert_equal [], second.changed_ids
    assert_equal %w[1 2], second.unchanged_ids
    assert_equal %w[1 2], second.present_ids
    second.present_ids.each do |id|
      assert_equal first.documents[id].body, second.documents[id].body
      assert_equal first.documents[id].sha256, second.documents[id].sha256
      assert_equal T0, second.documents[id].changed_at
      assert_equal T1, second.documents[id].verified_at
      assert_equal T0, first.documents[id].verified_at
    end
    assert_equal false, JSON.parse(second.documents["1"].body)["sold_out"]
    assert_equal 0, JSON.parse(second.documents["2"].body)["price"]
  end

  test "arrays within a record preserve order and only the changed slice advances" do
    first = generate(sample)
    records = sample
    records.first["dates"].reverse!
    second = generate(records, previous: first, verified_at: T1)

    assert_equal ["1"], second.changed_ids
    assert_equal ["2"], second.unchanged_ids
    assert_equal records.first["dates"], JSON.parse(second.current_document(1).body)["dates"]
    assert_equal T1, second.current_document(1).changed_at
    assert_equal T0, second.current_document(2).changed_at
  end

  test "collection preprocessing regenerates dependent slices even when an individual record did not change" do
    calls = 0
    preprocess = ->(records) {
      calls += 1
      records.values.filter_map { |record| record["facebook"] }.tally
    }
    project = ->(record, counts) { record.merge("facebook_unique_candidate" => counts[record["facebook"]] == 1) }
    first = generate(sample, preprocess: preprocess, project: project)
    assert_equal true, JSON.parse(first.current_document(1).body)["facebook_unique_candidate"]

    records = sample
    records.last["facebook"] = "venue-a"
    second = generate(records, previous: first, verified_at: T1, preprocess: preprocess, project: project)
    assert_equal 2, calls
    assert_equal %w[1 2], second.changed_ids
    assert_equal false, JSON.parse(second.current_document(1).body)["facebook_unique_candidate"]
    assert_equal first.current_document(1).id, second.current_document(1).id
  end

  test "projection rule changes cause regeneration even with identical source bytes" do
    first = generate(sample)
    second = generate(sample, previous: first, verified_at: T1,
      project: ->(record, _context) { record.merge("projection_version" => 2) })
    assert_equal first.raw_sha256, second.raw_sha256
    assert_equal first.collection_sha256, second.collection_sha256
    assert_equal %w[1 2], second.changed_ids
  end

  test "missing IDs retain their individual verification and change timestamps and can reappear" do
    first = generate(sample)
    records = [sample.first, { "id" => 3, "title" => "New event" }]
    second = generate(records, previous: first, verified_at: T1)
    assert_equal ["2"], second.missing_ids
    assert_equal ["3"], second.new_ids
    assert_nil second.current_document(2)
    assert_same first.documents["2"], second.documents["2"]
    assert_equal T0, second.documents["2"].verified_at

    third = generate(sample + [records.last], previous: second, verified_at: T2)
    assert_equal ["2"], third.reappeared_ids
    assert_equal [], third.missing_ids
    assert_equal %w[1 2 3], third.unchanged_ids
    assert_equal T0, third.current_document(2).changed_at
    assert_equal T2, third.current_document(2).verified_at
  end

  test "unverified incomplete invalid duplicate and unexpectedly empty collections never replace last-good state" do
    previous = generate(sample)
    prior_documents = previous.documents.dup
    assert_raises(Invalid) { generate(sample, previous: previous, verified_at: T1, complete: false) }
    assert_raises(Invalid) { generate(sample, previous: previous, verified_at: T1, complete: nil) }
    assert_raises(Invalid) { generate("<html>blocked</html>", previous: previous, verified_at: T1) }
    assert_raises(Invalid) { generate('[{"id":1,"id":2}]', previous: previous, verified_at: T1) }
    assert_raises(Invalid) { generate({ "events" => sample }, previous: previous, verified_at: T1) }
    assert_raises(Invalid) { generate([sample.first, { "id" => "1" }], previous: previous, verified_at: T1) }
    assert_raises(Invalid) { generate([sample.first, { "title" => "No ID" }], previous: previous, verified_at: T1) }
    assert_raises(Invalid) { generate([], previous: previous, verified_at: T1) }
    assert_equal prior_documents, previous.documents
    assert_equal %w[1 2], previous.present_ids

    empty = generate([], previous: previous, verified_at: T1, allow_empty: true)
    assert_equal [], empty.present_ids
    assert_equal %w[1 2], empty.missing_ids
    assert_equal prior_documents, empty.documents
  end

  test "JSON duplicate member detection is decoded and scoped to each object" do
    invalid = [
      %q([{"id":1,"\u0069d":2}]),
      %q([{"id":1,"location":{"city":"A","city":"B"}}]),
      %q([{"id":1,"locations":[{"city":"A","\u0063ity":"B"}]}])
    ]
    invalid.each { |bytes| assert_raises(Invalid) { generate(bytes) } }
    escaped = %q([{"id":1,"é":1,"\u00e9":2}])
    assert_raises(Invalid) { generate(escaped.b) }
    assert_raises(Invalid) { generate(escaped.encode(Encoding::UTF_16LE)) }

    # Keys in different objects are independent. JSON-looking text in a
    # description (including quotes and backslashes) is not a member.
    description = %q({"id":1,"id":2} \ path)
    records = [
      { "id" => 1, "description" => description, "locations" => [{ "city" => "A" }, { "city" => "B" }], "number" => -1.25e-8 },
      { "id" => 2, "location" => { "city" => "C" }, "description" => description, "nothing" => nil, "available" => true }
    ]
    result = generate(records)
    assert_equal %w[1 2], result.present_ids
    assert_equal records.first, JSON.parse(result.current_document(1).body)
    assert_equal records.last, JSON.parse(result.current_document(2).body)
    assert_equal result.collection_sha256, generate(JSON.generate(records).b).collection_sha256
    assert_equal result.collection_sha256, generate(JSON.generate(records).encode(Encoding::UTF_16LE)).collection_sha256
  end

  test "generations cannot inherit another collection or move verification backwards" do
    first = generate(sample)
    assert_raises(Invalid) { generate(sample, previous: first, collection_key: "another", verified_at: T1) }
    assert_raises(Invalid) { generate(sample, previous: first, id_key: "other", verified_at: T1) }
    assert_raises(Invalid) { generate(sample, previous: first, verified_at: T0 - 1) }
  end

  test "regeneration rejects identity corruption and does not permit mutation of inputs or previous generations" do
    first = generate(sample)
    assert_raises(Invalid) { generate(sample, previous: first, verified_at: T1,
      project: ->(record, _context) { record.merge("id" => 1.0) }) }
    assert_raises(FrozenError) { generate(sample, previous: first, verified_at: T1,
      preprocess: ->(records) { records["1"]["location"]["city"].replace("Other") }) }
    assert_raises(FrozenError) { first.current_document(1).body.replace("{}") }
    assert_raises(FrozenError) { first.documents.clear }
    assert_equal %w[1 2], first.present_ids
  end

  test "existing DSL consumes a single generated JSON slice without a network fetch" do
    generation = generate(sample)
    run = ->(id, algorithm) {
      Dsl::Core::AlgorithmRunner.new(url: "https://example.org/events##{id}", render_js: false,
        tracer: Dsl::Tracing::NullTracer.new).run(algorithm, snapshot_json: generation.current_document(id).body)
    }
    assert_equal ["Rires à Yamachiche"], run.call(1, "json=$json.fetch('title')")
    assert_equal ["Yamachiche"], run.call(1, "json=$json.fetch('location').fetch('city')")
    assert_equal "abort_update", run.call(2, "json=$json.fetch('location').fetch('city')").first
    assert_equal ["Gregory et Julia Charles"], run.call(2, "json=$json.fetch('title')")
  end
end
