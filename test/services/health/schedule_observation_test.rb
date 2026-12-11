require "test_helper"

class Health::ScheduleObservationTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "scheduled sites have an obligation even when monitorable is false" do
    @site.update_columns(monitorable: false, schedule_every_days: 7)
    result = observe
    assert_equal ["active", true, false, 7.days.to_i * 1.25], result.values_at(:state, :automatic_monitoring_eligible, :scheduler_due, :freshness_target_seconds)
    assert_equal "scheduled", result[:automatic_delivery_obligation]
  end

  test "absent and zero interval are inactive even with stale scheduling fields" do
    [nil, 0].each do |interval|
      @site.update_columns(schedule_every_days: interval, last_refresh: 1.year.ago)
      result = observe
      assert_equal ["inactive", false, nil, nil, nil], result.values_at(:state, :automatic_monitoring_eligible, :scheduler_due,
        :freshness_target_seconds, :scheduling_marker_overdue)
      assert_equal "not_scheduled", result[:automatic_delivery_obligation]
    end
  end

  test "incomplete schedule has no freshness obligation and produces a readiness issue" do
    @site.update_columns(last_refresh: nil)
    result = observe
    assert_equal ["configuration_incomplete", false, nil], result.values_at(:state, :automatic_monitoring_eligible, :freshness_target_seconds)
    report = Health::Assessment.call(website: @site)
    assert_equal result, report[:schedule_observation]
    assert_equal "not_applicable", report.dig(:measurements, "extraction.outside_age_target", :state)
    assert report[:operational_issues].any? { |issue| issue[:code] == "refresh_schedule_incomplete" }
    refute report[:operational_issues].any? { |issue| issue[:code] == "refresh_overdue" }
    @site.update_columns(last_refresh: Time.current, schedule_time: nil)
    assert_equal "configuration_incomplete", observe[:state]
  end

  test "QA copy takes precedence over configured schedule" do
    parent = Website.create!(name: "Parent", seedurl: "parent")
    @site.update_columns(test_copy_of_website_id: parent.id)
    assert_equal ["qa", false, nil, nil], observe.values_at(:state, :automatic_monitoring_eligible, :scheduler_due, :freshness_target_seconds)
  end

  test "due requires both scheduler day boundaries and UTC clock time" do
    @site.update_columns(schedule_every_days: 2, last_refresh: Time.current - 3.days,
      schedule_time: Time.current + 1.hour)
    refute observe[:scheduler_due]
    assert observe[:scheduling_marker_overdue]
    @site.update_columns(schedule_time: Time.current - 1.hour)
    result = observe
    assert result[:scheduler_due]
    assert_equal "scheduling_marker_not_completion", result[:last_refresh_basis]
    assert_equal @site.last_refresh.iso8601(6), result[:last_scheduled_refresh_at]
    @site.update_columns(last_refresh: Time.current - 1.day)
    refute observe[:scheduler_due]
    refute observe[:scheduling_marker_overdue]
  end

  test "future scheduling marker does not prove not-due or successful refresh" do
    @site.update_columns(last_refresh: 1.day.from_now)
    result = observe
    assert result[:automatic_monitoring_eligible]
    assert_nil result[:scheduler_due]
    refute result.key?(:last_successful_refresh_at)
  end

  private

  def observe
    Health::ScheduleObservation.call(website: @site)
  end
end
