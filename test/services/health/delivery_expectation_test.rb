require "test_helper"

class Health::DeliveryExpectationTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @previous_delivery_scope = ENV[Health::DeliveryExpectation::STAGING_SCOPE_KEY]
    ENV.delete(Health::DeliveryExpectation::STAGING_SCOPE_KEY)
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    Distillator::TransitionRuntime.stubs(:staging?).returns(false)
    @site = Website.create!(name: "Delivery watchdog", seedurl: "delivery-watchdog", default_language: "en",
      monitorable: true, schedule_every_days: 1, schedule_time: Time.utc(2026, 12, 15, 4),
      last_refresh: Time.zone.local(2026, 12, 14, 23), created_at: Time.zone.local(2026, 12, 1))
    @slot = Time.zone.local(2026, 12, 14, 23)
    @deadline = @slot + 2.hours
    callback(@slot - 1.day + 30.minutes)
  end

  teardown do
    ENV[Health::DeliveryExpectation::STAGING_SCOPE_KEY] = @previous_delivery_scope
  end

  def callback(at, body = "Artsdata import result: {:code=>204}")
    Message.create!(artifact: @site.seedurl, created_at: at, message: body)
  end

  def observe(at)
    Health::DeliveryExpectation.call(website: @site.reload, as_of: at)
  end

  test "23:00 schedule rolls across midnight with an exact two-hour deadline" do
    assert_equal "awaiting", observe(@deadline - 1.second)[:state]
    result = observe(@deadline)
    assert_equal "overdue", result[:state]
    assert_equal @slot, result[:scheduled_at]
    assert_equal @deadline, result[:deadline]
    assert_equal "overdue", observe(@slot + 1.day + 1.hour)[:state]
  end

  test "actual import acknowledgement clears flag but registration and SHACL do not" do
    callback(@slot + 10.minutes, "DataID created: example")
    callback(@slot + 20.minutes, "Passed SHACL")
    callback(@slot + 30.minutes, "Artsdata import result: {:code=>422}")
    assert_equal "overdue", observe(@deadline)[:state]
    callback(@deadline + 10.minutes)
    assert_equal "overdue", observe(@deadline)[:state]
    result = observe(@deadline + 11.minutes)
    assert_equal "acknowledged", result[:state]
    assert result[:late]
  end

  test "late older publication and unscoped callbacks do not clear the current schedule" do
    older = tracked_publication("old", @slot - 1.day)
    current = tracked_publication("new", @slot + 1.minute)
    Message.create!(publication: older, artifact: @site.seedurl, created_at: @deadline - 1.minute,
      message: "Artsdata import result: {:code=>204}")
    callback(@deadline - 1.minute)
    result = observe(@deadline)
    assert_equal "overdue", result[:state]
    assert_equal current.dataset_uri, result.dig(:latest_publication, :dataset_uri)
    assert_equal false, result[:latest_publication_import_acknowledged]

    Message.create!(publication: current, artifact: @site.seedurl, created_at: @deadline + 1.minute,
      message: "Artsdata import result: {:code=>422, :message=>\"nested code=>204\"}")
    assert_equal "overdue", observe(@deadline + 2.minutes)[:state]
    Message.create!(publication: current, artifact: @site.seedurl, created_at: @deadline + 3.minutes,
      message: "Artsdata import result: {:code=>204}")
    result = observe(@deadline + 4.minutes)
    assert_equal "acknowledged", result[:state]
    assert_equal "publication_scoped_callback", result[:dataset_lineage]
    assert_equal current.dataset_uri, result[:successful_import_dataset_uri]
    assert_equal true, result[:latest_publication_import_acknowledged]

    # Re-delivery of an older callback cannot supersede the more recent dataset.
    Message.create!(publication: older, artifact: @site.seedurl, created_at: @deadline + 5.minutes,
      message: "Artsdata import result: {:code=>204}")
    assert_equal current.dataset_uri, observe(@deadline + 6.minutes)[:successful_import_dataset_uri]
  end

  def tracked_publication(version, at)
    Distillator::Publication.create!(website: @site, artifact: @site.seedurl, version: version,
      dataset_uri: "http://kg.artsdata.ca/databus/culture-creates/footlight/#{@site.seedurl}/#{version}#Dataset",
      download_url: "https://example.org/#{version}.json", sha256: "a" * 64, byte_size: 2, eligible_event_count: 0,
      conversion_exclusion_count: 0, emitted_event_node_count: 0, submission_attempted_at: at, created_at: at)
  end

  test "silence is detected even if scheduler never ran and after refresh-only success" do
    @site.update_columns(last_refresh: @slot - 10.days)
    Distillator::RefreshCycle.create!(website: @site, root_url: "https://example.org", status: "completed_without_publication",
      operation_kind: "refresh_only", refresh_stage: "webpages", completed_at: @deadline - 1.minute)
    assert_equal "overdue", observe(@deadline)[:state]
    assert_equal @slot, observe(@deadline)[:scheduled_at]
    issues = Health::PortfolioOperations.call(websites: [@site], as_of: @deadline)[:findings]
    assert issues.any? { |i| i.values_at(:code, :priority, :state) == [Health::DeliveryExpectation::CODE, 1, "danger"] }
    assessment = Health::Assessment.call(website: @site, as_of: @deadline)
    assert_equal "danger", assessment.dig(:dimensions, "reliability", :state)
    assert assessment[:operational_issues].any? { |i| i[:code] == Health::DeliveryExpectation::CODE }
  end

  test "multi-day schedule does not create an obligation every day" do
    @site.update_columns(schedule_every_days: 3, last_refresh: @slot - 3.days)
    callback(@slot - 3.days + 20.minutes)
    assert_equal "acknowledged", observe(@slot - 1.day + 3.hours)[:state]
    assert_equal "awaiting", observe(@deadline - 1.second)[:state]
    assert_equal "overdue", observe(@deadline)[:state]
  end

  test "monitorability controls persistent incidents not Health expectation" do
    @site.update_columns(monitorable: false)
    assert_equal "overdue", observe(@deadline)[:state]
    Monitoring::DeliveryAudit.call(now: @deadline)
    assert_empty MonitoringIssue.where(kind: Health::DeliveryExpectation::CODE)
    @site.update_columns(monitorable: true)
    Monitoring::DeliveryAudit.call(now: @deadline)
    issue = MonitoringIssue.where(kind: Health::DeliveryExpectation::CODE).sole
    assert_nil issue.resolved_at
    assert_equal 1, issue.occurrences
    Monitoring::DeliveryAudit.call(now: @deadline)
    assert_equal 1, issue.reload.occurrences
    callback(@deadline + 1.minute)
    Monitoring::DeliveryAudit.call(now: @deadline + 2.minutes)
    assert issue.reload.resolved_at
    assert_equal "acknowledgement_received", issue.evidence["closure_reason"]
  end

  test "inactivity suspends obligation without claiming successful delivery" do
    Monitoring::DeliveryAudit.call(now: @deadline)
    issue = MonitoringIssue.where(kind: Health::DeliveryExpectation::CODE).sole
    @site.update!(operational_status: "inactive")
    assert_equal "suspended", observe(@deadline)[:state]
    Monitoring::DeliveryAudit.call(now: @deadline + 1.minute)
    assert_equal "obligation_suspended", issue.reload.evidence["closure_reason"]
    assert issue.resolved_at
  end

  test "Staging expectation is exact scoped and independent of publication authorization" do
    Distillator::TransitionRuntime.stubs(:staging?).returns(true)
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(false)
    ENV[Health::DeliveryExpectation::STAGING_SCOPE_KEY] = "other-site, #{@site.seedurl}"
    other = Website.create!(name: "Other", seedurl: "not-selected", schedule_every_days: 1,
      schedule_time: @site.schedule_time, last_refresh: @site.last_refresh, created_at: @site.created_at)
    result = observe(@deadline)
    assert_equal ["overdue", "staging_check"], result.values_at(:state, :expectation_mode)
    assert_includes result[:summary], "Callback origin is unverified"
    assert_equal "not_applicable", Health::DeliveryExpectation.call(website: other, as_of: @deadline)[:state]
    assert_not Distillator::PublicationPolicy.allowed?(@site)
    assert_raises(Distillator::PublicationPolicy::Denied) { Distillator::PublicationPolicy.authorize!(@site) }
    report = Health::PortfolioOperations.call(websites: [@site, other], as_of: @deadline)
    assert_equal [@site.id], report[:findings].select { |i| i[:code] == Health::DeliveryExpectation::CODE }.pluck(:website_id)
    Monitoring::DeliveryAudit.call(now: @deadline)
    incident = MonitoringIssue.where(kind: Health::DeliveryExpectation::CODE).sole
    assert_equal "staging_check", incident.evidence["expectation_mode"]
    ENV[Health::DeliveryExpectation::STAGING_SCOPE_KEY] = ""
    Monitoring::DeliveryAudit.call(now: @deadline + 1.minute)
    assert_equal "expectation_removed", incident.reload.evidence["closure_reason"]
    assert incident.resolved_at
  end

  test "Staging expectation never overrides QA inactivity or unscheduled exemptions" do
    Distillator::TransitionRuntime.stubs(:staging?).returns(true)
    ENV[Health::DeliveryExpectation::STAGING_SCOPE_KEY] = @site.seedurl
    @site.update_columns(operational_status: "inactive")
    assert_equal "suspended", observe(@deadline)[:state]
    @site.update_columns(operational_status: "active", schedule_every_days: 0)
    assert_equal "not_scheduled", observe(@deadline)[:state]
    @site.update_columns(schedule_every_days: 1, test_copy_of_website_id: Website.create!(name: "Original", seedurl: "original").id)
    assert_equal "not_applicable", observe(@deadline)[:state]
  end

  test "unscheduled QA and non-production sites have no live deadline" do
    @site.update_columns(schedule_every_days: 0)
    assert_equal "not_scheduled", observe(@deadline)[:state]
    @site.update_columns(schedule_every_days: 1)
    parent = Website.create!(name: "Original", seedurl: "delivery-original")
    @site.update_columns(test_copy_of_website_id: parent.id)
    assert_equal "not_applicable", observe(@deadline)[:state]
    @site.update_columns(test_copy_of_website_id: nil)
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(false)
    assert_equal "not_applicable", observe(@deadline)[:state]
  end
end
