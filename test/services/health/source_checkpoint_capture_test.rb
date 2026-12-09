require "test_helper"

class Health::SourceCheckpointCaptureTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "working edits do not journal and first explicit checkpoint contains only final settings" do
    source = @sources.fetch(@title_property)
    assert_no_difference("HealthSourceCheckpoint.count") do
      10.times { |i| source.update!(algorithm_value: "manual=private-#{i}") }
    end
    assert_empty Health::OperationJournal.call(website: @site)[:entries]
    reference = capture
    assert_equal 3, reference.payload.fetch("sources").size
    assert_equal Digest::SHA256.hexdigest("manual=private-9"), reference.payload.dig("sources", source.id.to_s, "algorithm_digest")
    refute_includes reference.payload.to_json, "private"
    assert_equal [source.id, @sources.fetch(@date_property).id, @sources.fetch(@location_property).id].sort, reference.payload.fetch("added_source_ids").sort
    assert_equal reference.id, capture.id
  end

  test "only net changes are retained and restoring an operational reference remains a boundary" do
    source = @sources.fetch(@title_property)
    original_render = source.render_js
    original = capture
    source.update!(algorithm_value: "manual=experiment")
    source.update!(algorithm_value: "manual=unused")
    assert_equal original.id, capture.id
    source.update!(algorithm_value: "manual=accepted", render_js: !original_render)
    next_reference = capture
    assert_equal original.id, next_reference.payload["previous_checkpoint_id"]
    assert_equal %w[render_js algorithm_digest], next_reference.payload.dig("changed_source_fields", source.id.to_s)
    source.update!(algorithm_value: "manual=unused", render_js: original_render)
    restored = capture
    assert_equal original.configuration_digest, restored.configuration_digest
    assert_not_equal original.id, restored.id
    assert_equal next_reference.id, restored.payload["previous_checkpoint_id"]
    assert_equal 3, HealthSourceCheckpoint.where(website: @site).count
  end

  test "source deletion preserves old reference and other websites are excluded" do
    original = capture
    source = @sources.fetch(@title_property)
    id = source.id
    source.destroy!
    other = Website.create!(name: "Other", seedurl: "other")
    foreign = other.sources.create!(property: @title_property, algorithm_value: "manual=other")
    current = capture
    assert_equal [id], current.payload["removed_source_ids"]
    refute current.payload["sources"].key?(foreign.id.to_s)
    assert original.reload.payload["sources"].key?(id.to_s)
    assert_raises(ActiveRecord::ReadOnlyRecord) { original.update!(payload: original.payload.merge("basis" => "changed")) }
  end

  test "journal projects checkpoint counts and supports the typed reference filter" do
    initial = capture
    @sources.fetch(@title_property).update!(selected: false)
    current = capture
    filters = { category: "source_checkpoint", configuration: "owned_source_settings:#{current.configuration_digest}" }
    rows = Health::OperationJournal.call(website: @site, filters: filters)[:entries]
    assert_equal [current.id], rows.pluck(:receipt_id)
    assert_equal [0, 0, 1], rows.first[:details].values_at(:added_sources, :removed_sources, :changed_sources)
    assert_equal "net changes", rows.first[:details][:reference]
    assert_not_equal initial.configuration_digest, current.configuration_digest
    refute_includes rows.to_json, "algorithm_digest"
  end

  private

  def capture
    Health::SourceCheckpointCapture.call(website: @site)
  end
end
