# frozen_string_literal: true

require "test_helper"

class SavedEventDatesTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test "parses saved ISO performance dates without guessing an offset" do
    dates = ResourceLists::SavedEventDates.parse(
      '["2027-03-14T20:00:00-04:00","2027-03-13T19:00:00-04:00"]')
    assert_equal "2027-03-13T19:00", dates.fetch(:date_sort)
    assert_equal "2027-03-13T19:00:00-04:00", dates.fetch(:date_display)
    assert_equal 2, dates.fetch(:date_count)
    assert_equal ["2027-03-13T19:00:00-04:00", "2027-03-14T20:00:00-04:00"], dates.fetch(:date_values)
    assert_equal "2027-03-14", ResourceLists::SavedEventDates.parse("2027-03-14")[:date_display]
  end

  test "invalid formats and ambiguous date payloads remain unavailable" do
    assert_nil ResourceLists::SavedEventDates.parse("tomorrow")
    assert_nil ResourceLists::SavedEventDates.parse("[\"March 1\"]")
    assert_nil ResourceLists::SavedEventDates.parse("[\"2027-02-30\"]")
    assert_nil ResourceLists::SavedEventDates.parse("[[\"2027-03-01\"]]")
    assert_nil ResourceLists::SavedEventDates.parse(nil)
  end

  test "invalid clock and offset values cannot supply pairing evidence" do
    %w[2027-03-14T99:00 2027-03-14T20:99:00 2027-03-14T20:00:99 2027-03-14T20:00:00+25:00].each do |value|
      assert_nil ResourceLists::SavedEventDates.parse(JSON.generate([value])), value
      assert_nil ResourceLists::SavedEventDates.parse(value), value
    end
  end

  test "complete performance multisets retain repeated date occurrences" do
    value = "2027-03-14T20:00:00-04:00"
    parsed = ResourceLists::SavedEventDates.parse(JSON.generate([value, value]))
    assert_equal [value, value], parsed.fetch(:date_values)
    assert_equal 2, parsed.fetch(:date_count)
  end
end
