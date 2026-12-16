require "test_helper"
require "csv"

class OperationalWebsiteInventoryTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs
    clear_performed_jobs
    @site = Website.create!(name: "Inventory active", seedurl: "inventory-active-fixture", operational_status: "active",
      distillator_mode: "shadow", schedule_every_days: 1, schedule_time: Time.utc(2000, 1, 1, 23),
      last_refresh: 3.days.ago, monitorable: true)
    @inactive = Website.create!(name: "Inventory inactive", seedurl: "inventory-inactive-fixture", operational_status: "inactive",
      distillator_mode: "active", schedule_every_days: 1, schedule_time: Time.utc(2000, 1, 1, 23),
      last_refresh: 3.days.ago, monitorable: true)
    @qa = Website.create!(name: "Inventory QA", seedurl: "inventory-qa-fixture", test_copy_of_website_id: @site.id,
      operational_status: "active", schedule_every_days: 1, schedule_time: Time.utc(2000, 1, 1, 23), last_refresh: 3.days.ago)
  end

  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @old_adapter
  end

  test "complete inventory preserves independent activity and scheduler axes and performs no operational mutation" do
    before = Website.order(:id).map(&:attributes)
    cycles = Distillator::RefreshCycle.order(:id).map(&:attributes)
    assert_no_enqueued_jobs do
      get operational_inventory_websites_path(format: :json), params: { site_scope: "active", cohort: "client_sites" }
    end
    assert_response :success
    data = response.parsed_body
    assert_equal Website.count, data.fetch("total")
    assert data.fetch("rows").all? { |row| row.key?("business_importance") && row.key?("business_weight") }
    rows = data.fetch("rows").index_by { |row| row.fetch("website_id") }
    assert_equal ["active", "shadow", true], rows.fetch(@site.id).values_at("operational_status", "transition_mode", "scheduler_eligible")
    assert_equal ["inactive", "active", "configured", false, true], rows.fetch(@inactive.id).values_at(
      "operational_status", "transition_mode", "schedule_configuration", "scheduler_eligible", "monitoring_configured")
    assert_equal ["active", "tests", false, false], rows.fetch(@qa.id).values_at(
      "operational_status", "display_category", "scheduler_eligible", "portfolio_eligible")
    assert_equal before, Website.order(:id).map(&:attributes)
    assert_equal cycles, Distillator::RefreshCycle.order(:id).map(&:attributes)
  end

  test "cycle completion with issues remains separate from schedule marker and import acknowledgement" do
    cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://example.org", status: "exported",
      queue_completed_at: 1.hour.ago, completed_at: 30.minutes.ago)
    cycle.tasks.create!(active_job_id: "inventory-example", job_class: "RefreshWebpageJob",
      status: "completed_with_issues", error_message: "Event defect", completed_at: 30.minutes.ago)
    get operational_inventory_websites_path(format: :json)
    assert_response :success
    row = response.parsed_body.fetch("rows").find { |entry| entry["website_id"] == @site.id }
    assert_equal "exported", row["latest_cycle_status"]
    assert_equal({ "completed_with_issues" => 1 }, row["latest_cycle_task_counts"])
    assert_not_equal row["last_scheduled_at"], row["latest_cycle_completed_at"]
    assert_nil row["last_successful_import_at"]
    assert_equal "unverified", row["delivery_lineage"]
  end

  test "HTML and CSV include inactive and QA records and expose no change actions" do
    get operational_inventory_websites_path
    assert_response :success
    assert_select "tr[data-website-id=?]", @inactive.id.to_s
    assert_select "tr[data-website-id=?]", @qa.id.to_s
    assert_select "main form", count: 0
    get operational_inventory_websites_path(format: :csv)
    assert_response :success
    rows = CSV.parse(response.body, headers: true)
    assert_equal Website.count, rows.size
    assert_equal "inactive", rows.find { |row| row["website_id"] == @inactive.id.to_s }["operational_status"]
  end
end
