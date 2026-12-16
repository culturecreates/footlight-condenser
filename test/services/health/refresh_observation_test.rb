require "test_helper"

class Health::RefreshObservationTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  def cycle(status, **attributes)
    @site.refresh_cycles.create!(root_url: "https://example.org", status: status, **attributes)
  end

  def task(operation, status)
    operation.tasks.create!(active_job_id: SecureRandom.uuid, job_class: "RefreshWebpageJob", status: status,
      completed_at: (Time.current if Distillator::RefreshTask::COMPLETED.include?(status)))
  end

  test "a blocked refresh is P0 despite recent schedule marker and otherwise usable saved Event" do
    health_event(1)
    operation = cycle("blocked", queue_completed_at: Time.current)
    task(operation, "failed")
    report = Health::Assessment.call(website: @site)
    assert_equal "blocked", report.dig(:refresh_observation, :state)
    assert_equal ["refresh_cycle_blocked", 0, "danger"], report[:operational_issues].first.values_at(:code, :priority, :state)
    assert_equal 1, report.dig(:measurements, "events.saved_requirements", :numerator)
    portfolio = Health::PortfolioOperations.call(websites: [@site])
    assert_equal ["refresh_cycle_blocked", 0], portfolio[:findings].first.values_at(:code, :priority)
    assert_equal operation.updated_at.to_f, Health::OperationalOrder.observation_time(portfolio[:findings].first[:observed_at])
    assert_equal Health::OperationalOrder.observation_time(portfolio[:findings].first[:observed_at]),
      Health::OperationalOrder.observation_time(report[:operational_issues].first[:observed_at])
    assert_equal @site.last_refresh.iso8601(6), report.dig(:schedule_observation, :last_scheduled_refresh_at)
  end

  test "completed with issues remains complete processing and not confirmed origin or delivery" do
    operation = cycle("completed_without_publication", operation_kind: "refresh_only", refresh_stage: "webpages",
      queue_completed_at: 1.hour.ago, completed_at: Time.current)
    task(operation, "completed_with_issues")
    observation = Health::RefreshObservation.call(website: @site)
    assert_equal ["completed_with_issues", "within_target", "unverified", nil],
      observation.values_at(:state, :processing_currency, :source_currency, :issue)
    assert_equal Time.current, observation[:processing_completed_at]
    # A later manual publication receipt with no refresh tasks is not freshness evidence.
    cycle("exported", completed_at: Time.current)
    assert_equal operation.id, Health::RefreshObservation.call(website: @site)[:cycle_id]
    report = Health::Assessment.call(website: @site)
    refute report[:operational_issues].any? { |issue| issue[:priority] == 0 }
    assert report[:operational_issues].any? { |issue| issue[:code] == "event_extraction_completed_with_issues" }
  end

  test "stale tracked completion is not hidden by a more recent scheduling marker" do
    operation = cycle("completed_without_publication", operation_kind: "refresh_only", refresh_stage: "webpages",
      queue_completed_at: 3.days.ago, completed_at: 3.days.ago)
    task(operation, "succeeded").update_columns(completed_at: 3.days.ago)
    observation = Health::RefreshObservation.call(website: @site)
    assert_equal "stale", observation[:processing_currency]
    assert_equal ["refresh_completion_stale", 0], observation[:issue].values_at(:code, :priority)
    assert_equal 3.days.ago, observation[:processing_completed_at]
  end

  test "inactive site retains serious evidence but is not an active operational incident" do
    health_event(1, location: false)
    @site.update!(operational_status: "inactive")
    report = Health::Assessment.call(website: @site)
    assert_equal "suspended", report.dig(:schedule_observation, :state)
    assert_equal "suspended", report.dig(:summary, :operational_obligation)
    assert_equal "caution", report.dig(:summary, :state)
    assert report[:operational_issues].any? { |issue| issue[:observed_state] == "danger" && issue[:state] == "caution" }
    assert_equal 0, Health::PortfolioOperations.call(websites: [@site])[:websites]
    assert_equal 1, @site.reload.schedule_every_days
  end

  test "a scheduling marker alone does not certify completion" do
    observation = Health::RefreshObservation.call(website: @site)
    assert_equal ["unverified", nil, "unverified"], observation.values_at(:state, :processing_completed_at, :processing_currency)
  end
end
