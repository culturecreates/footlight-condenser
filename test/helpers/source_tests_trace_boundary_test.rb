require "test_helper"

class SourceTestsTraceBoundaryTest < ActiveSupport::TestCase
  include SourceTestsHelper

  def captured(value)
    { "complete" => true, "value" => value }
  end

  test "serialized collection is interpreted only at a typed saved boundary" do
    candidate = captured(["https://example.org/a", "https://example.org/b"])
    raw = captured(JSON.generate(candidate["value"]))
    normalized = source_test_saved_display_state(raw, candidate)
    assert_equal candidate, normalized
    assert_equal "Same value", source_test_boundary_label(candidate, normalized)
    assert_equal 2, source_test_value_count(normalized)
    assert_kind_of String, raw["value"]
  end

  test "scalar strings invalid JSON and partial evidence are not reinterpreted" do
    raw = captured('["a"]')
    assert_same raw, source_test_saved_display_state(raw, captured('["a"]'))
    assert_same raw, source_test_saved_display_state(raw, { "complete" => false })
    assert_same raw, source_test_saved_display_state(raw, captured({}))
    invalid = captured('not json')
    assert_same invalid, source_test_saved_display_state(invalid, captured([]))
    assert_equal "Comparison unavailable", source_test_boundary_label(captured([]), { "complete" => false })
    assert_nil source_test_value_count({ "complete" => false })
  end

  test "different saved collection is surfaced rather than collapsed as equal" do
    candidate = captured(["a"])
    saved = source_test_saved_display_state(captured('["b"]'), candidate)
    assert_equal "Different value — inspect", source_test_boundary_label(candidate, saved)
    assert_equal 0, source_test_value_count(captured([]))
  end
  test "step counts describe complete values or exact capture-time counts only" do
    assert_equal "Accumulator entries: 0 → 12", source_test_step_count_label({ "input" => captured([]), "output" => captured(Array.new(12, "a")) })
    assert_equal "Accumulator entries: 12 → 11", source_test_step_count_label({ "input" => captured(Array.new(12, "a")), "output" => captured(Array.new(11, "b")) })
    assert_nil source_test_step_count_label({ "input" => captured([]), "output" => { "complete" => false, "preview" => "[a]" } })
    assert_equal "Accumulator entries: 0 → 1000", source_test_step_count_label({ "input" => captured([]), "output" => { "complete" => false, "collection_count" => 1_000 } })
    assert_nil source_test_step_count_label({ "input" => captured([]), "output" => { "complete" => false, "unavailable" => true, "collection_count" => 1_000 } })
    assert_nil source_test_step_count_label({ "output" => captured(["a"]) })
    assert_nil source_test_step_count_label({ "input" => captured("abc"), "output" => captured("def") })
  end
end
