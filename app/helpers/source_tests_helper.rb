# frozen_string_literal: true

module SourceTestsHelper
  # Only collapse boundaries when equality can actually be established.
  # Never infer equality from identical truncated text.
  def source_test_same_value?(left, right)
    return false unless left && right
    return left["value"] == right["value"] if left["complete"] && right["complete"]
    left["sha256"].present? && left["sha256"] == right["sha256"]
  end

  # Interpret a serialized collection only at the saved-value boundary and
  # only when the complete preceding value establishes the expected type.
  # Never reinterpret a scalar extraction or an incomplete capture.
  def source_test_saved_display_state(saved, reference)
    return saved unless saved && reference && saved["complete"] && reference["complete"]
    raw = saved["value"]
    expected = reference["value"]
    return saved unless raw.is_a?(String) && (expected.is_a?(Array) || expected.is_a?(Hash))

    parsed = JSON.parse(raw)
    return saved unless parsed.class == expected.class
    { "complete" => true, "value" => parsed }
  rescue JSON::ParserError
    saved
  end

  # Counts come from complete values or explicit capture-time metadata,
  # never by counting entries in a truncated preview.
  def source_test_value_count(state)
    return unless state && !state["unavailable"]
    if state["complete"]
      value = state["value"]
      return value.size if value.is_a?(Array) || value.is_a?(Hash)
    elsif state["collection_count"].is_a?(Integer) && state["collection_count"] >= 0
      return state["collection_count"]
    end
    nil
  end

  # Exact complete comparison only for semantic summaries. A digest may
  # prove identical captured bytes but cannot establish decoded equality.
  def source_test_boundary_label(left, right)
    return "Comparison unavailable" unless left && right && left["complete"] && right["complete"]
    left["value"] == right["value"] ? "Same value" : "Different value — inspect"
  end
  # These are accumulator cardinalities, not match counts or item-level deltas.
  def source_test_step_count_label(step)
    before = source_test_value_count(step["input"])
    after = source_test_value_count(step["output"])
    return if before.nil? || after.nil?
    "Accumulator entries: #{before} → #{after}"
  end
end
