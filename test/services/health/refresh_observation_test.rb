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

  def list_task(operation, page_id, status)
    operation.tasks.create!(active_job_id: SecureRandom.uuid, job_class: "RefreshWebpageJob", status: status,
      job_payload: { "arguments" => [page_id, "resource_list"] },
      error_message: ("ResourceList extraction failed" if status == "completed_with_issues"),
      completed_at: (Time.current if Distillator::RefreshTask::COMPLETED.include?(status)))
  end

  test "repeated ResourceList failures raise a shared danger finding before the refresh cycle completes" do
    operation = cycle("running", operation_kind: "refresh_only", refresh_stage: "discovery", queue_completed_at: Time.current)
    list_task(operation, 101, "completed_with_issues")
    list_task(operation, 102, "completed_with_issues")
    pending = list_task(operation, 103, "queued")
    observation = Health::RefreshObservation.call(website: @site)
    pattern = observation.fetch(:discovery_failure_pattern)
    assert_equal ["suspected_widespread_failure", 3, 2, 0, 1],
      pattern.values_at(:state, :registered_lists, :failed_lists, :completed_lists, :unresolved_lists)
    assert_equal "in_progress", observation[:state]
    assert_nil observation[:issue]
    code = Health::DiscoveryFailurePattern::CODE
    report = Health::Assessment.call(website: @site)
    health_issue = report[:operational_issues].find { |i| i[:code] == code }
    assert_equal [1, "danger", 2], health_issue.values_at(:priority, :state, :affected_count)
    portfolio = Health::PortfolioOperations.call(websites: [@site])
    assert_equal [1, "danger", 2], portfolio[:findings].find { |i| i[:code] == code }.values_at(:priority, :state, :affected_count)
    actions = Health::CentralActionRanks.capture([@site])[:actions].fetch(@site.id)
    action = actions.find { |a| a.code == code.to_sym }
    assert_equal :p1, action.priority
    assert_equal "danger", action.evidence[:state]
    assert_equal "running", operation.reload.status
    pending.update!(status: "completed_with_issues", error_message: "ResourceList extraction failed", completed_at: Time.current)
    pattern = Health::RefreshObservation.call(website: @site)[:discovery_failure_pattern]
    assert_equal ["all_registered_lists_failed", 3, 3, 0, 0],
      pattern.values_at(:state, :registered_lists, :failed_lists, :completed_lists, :unresolved_lists)
    assert_equal "unverified", pattern[:common_cause]
    assert_equal "unverified", pattern[:publisher_inventory]
  end

  test "isolated spare page and duplicate or ambiguous list receipts do not imply widespread failure" do
    operation = cycle("running", operation_kind: "refresh_only", refresh_stage: "discovery", queue_completed_at: Time.current)
    list_task(operation, 101, "completed_with_issues")
    list_task(operation, 101, "completed_with_issues")
    list_task(operation, 102, "succeeded")
    list_task(operation, "https://example.org/legacy-list", "completed_with_issues")
    task(operation, "completed_with_issues") # not a ResourceList root
    pattern = Health::RefreshObservation.call(website: @site)[:discovery_failure_pattern]
    assert_equal ["partial_failure", 2, 1, 1, false],
      pattern.values_at(:state, :registered_lists, :failed_lists, :completed_lists, :registered_scope_complete)
    assert_nil pattern[:issue]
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
