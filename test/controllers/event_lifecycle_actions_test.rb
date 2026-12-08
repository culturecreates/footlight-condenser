# frozen_string_literal: true

require "test_helper"

class EventLifecycleActionsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = Website.create!(name: "Operator lifecycle", seedurl: "placedesarts-com")
    property = Property.create!(label: "Dates", uri: "urn:operator:dates", value_datatype: "xsd:dateTime",
      rdfs_class: RdfsClass.find_or_create_by!(name: "Event"))
    @site.sources.create!(property: property, selected: true, language: "", algorithm_value: "xpath=//time/@datetime")
    Distillator::FetchService.expects(:fetch_result).never
  end

  teardown do
    ActiveJob::Base.queue_adapter = @previous_adapter
  end

  test "Website exposes policy readiness and separate saved-page execution without running on GET" do
    assert_no_difference "EventLifecycleRun.count" do
      assert_no_enqueued_jobs { get website_path(@site) }
    end
    assert_response :success
    assert_select "#saved-event-lifecycle", count: 1
    assert_select '#saved-event-lifecycle input[type="submit"][value="Dry-run saved Events"]'
    assert_select '#saved-event-lifecycle input[type="submit"][value="Apply saved-evidence policy"]', count: 0
    assert_enqueued_jobs 1, only: StoredEventLifecycleJob do
      post run_event_lifecycle_website_path(@site), params: { mode: "dry_run" }
    end
    assert_response :see_other
    assert_equal "dry_run", @site.event_lifecycle_runs.sole.mode
    get website_path(@site)
    assert_select "[data-lifecycle-state='queued']", count: 1
    assert_select "#saved-event-lifecycle a", text: "Download decisions (CSV)"
  end

  test "apply requires enabled policy and duplicate submissions preserve the active operation" do
    assert_no_difference "EventLifecycleRun.count" do
      post run_event_lifecycle_website_path(@site), params: { mode: "apply" }
    end
    assert_match(/Enable/, flash[:alert])
    @site.update!(exclude_past_events: true)
    assert_enqueued_jobs 1, only: StoredEventLifecycleJob do
      post run_event_lifecycle_website_path(@site), params: { mode: "apply" }
    end
    assert_equal "apply", @site.event_lifecycle_runs.sole.mode
    assert_no_enqueued_jobs do
      assert_no_difference "EventLifecycleRun.count" do
        post run_event_lifecycle_website_path(@site), params: { mode: "dry_run" }
      end
    end
    assert_match(/already active/, flash[:alert])
  end

  test "reports are read-only and Website scoped and stale readiness prevents execution" do
    run = EventLifecycle::StoredPageOperation.start!(website: @site, mode: "dry_run")
    EventLifecycle::StoredPageOperation.advance!(run.id)
    assert_no_difference "EventLifecycleRun.count" do
      get event_lifecycle_report_website_path(@site, run_id: run.id, format: :json)
      assert_response :success
      assert_equal "completed", response.parsed_body.dig("run", "status")
      refute response.parsed_body.fetch("run").key?("inputs")
      assert_equal "no-store", response.headers["Cache-Control"]
      get event_lifecycle_report_website_path(@site, run_id: run.id, format: :csv)
      assert_response :success
      assert_match(/event_id,url,language,rdf_uri/, response.body)
    end
    other = Website.create!(name: "Unconfigured", seedurl: "unconfigured-operator")
    assert_raises(ActiveRecord::RecordNotFound) do
      get event_lifecycle_report_website_path(other, run_id: run.id, format: :json)
    end
    assert_no_difference "EventLifecycleRun.count" do
      post run_event_lifecycle_website_path(other), params: { mode: "dry_run" }
    end
    assert_match(/policy/, flash[:alert])
    EventLifecycle::NoFetchSandbox.stubs(:supported?).returns(false)
    assert_no_enqueued_jobs do
      post run_event_lifecycle_website_path(@site), params: { mode: "dry_run" }
    end
    assert_match(/isolation/, flash[:alert])
  end
end
