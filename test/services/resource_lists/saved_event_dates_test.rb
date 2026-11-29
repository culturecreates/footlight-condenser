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
end
