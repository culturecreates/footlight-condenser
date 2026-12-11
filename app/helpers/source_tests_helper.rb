# frozen_string_literal: true

module SourceTestsHelper
  # Only collapse boundaries when equality can actually be established.
  # Never infer equality from identical truncated text.
  def source_test_same_value?(left, right)
    return false unless left && right
    return left["value"] == right["value"] if left["complete"] && right["complete"]
    left["sha256"].present? && left["sha256"] == right["sha256"]
  end
end
