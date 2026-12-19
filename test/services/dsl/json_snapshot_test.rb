# frozen_string_literal: true

require "test_helper"

class Dsl::JsonSnapshotTest < ActiveSupport::TestCase
  include DslRunnerTestHelper
  self.fixture_table_names = []

  setup { expect_no_fetch_seams }

  test "JSON record preserves embedded markup entities and unicode until extraction" do
    record = { "title" => "Marché de Noël &amp; musique", "description" => "<p>Événement &nbsp; <strong>live</strong></p>",
      "image" => "https://example.org/image.jpg", "location" => { "title" => "Salle", "postal_code" => "J5V 1J4" } }
    runner, = build_runner
    assert_equal record.values_at("title", "description", "image", "location"),
      runner.run('json=$json["title"];json=$json["description"];json=$json["image"];json=$json["location"]',
        snapshot_json: JSON.generate(record))
  end

  test "inventory and individual records use the same DSL without network acquisition" do
    records = [{ "id" => 1, "start_date" => "2027-01-30" }, { "id" => 2, "start_date" => "2027-02-13" }]
    runner, = build_runner
    assert_equal [[1, 2]], runner.run('json=$json.map { |r| r["id"] }', snapshot_json: JSON.generate(records))
    records.each do |record|
      runner, = build_runner
      assert_equal [record["start_date"], nil], runner.run('json=$json["start_date"];json=$json["location"]',
        snapshot_json: JSON.generate(record))
    end
  end

  test "invalid JSON produces a structured abort and cannot contaminate another record" do
    runner, = build_runner
    result = runner.run('json=$json["title"]', snapshot_json: "{")
    assert runner.abort_structure?(result)
    assert_equal ["Next"], runner.run('json=$json["title"]', snapshot_json: '{"title":"Next"}')
  end

  test "HTML and JSON snapshots cannot silently override each other" do
    runner, = build_runner
    assert_raises(ArgumentError) do
      runner.run('json=$json["title"]', snapshot_json: '{}', snapshot_html: '<p>Other</p>')
    end
  end
end
