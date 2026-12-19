require "test_helper"

class HealthPortfolioReportsControllerTest < ActionDispatch::IntegrationTest
  include HealthFixtures
  include ActiveJob::TestHelper
  self.fixture_table_names = []
  setup do
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs
    build_health_site
  end
  teardown { ActiveJob::Base.queue_adapter = @adapter }

  test "Website settings persist explicit status independently of scheduling and rollout" do
    original = @site.attributes.slice("schedule_every_days", "schedule_time", "last_refresh", "distillator_mode", "monitorable")
    assert_equal "active", @site.operational_status
    get edit_website_path(@site)
    assert_response :success
    assert_select "select[name='website[operational_status]'] option[value='active'][selected]"
    patch website_path(@site), params: { website: { operational_status: "inactive" } }
    assert_redirected_to website_path(@site)
    assert_equal "inactive", @site.reload.operational_status
    assert_equal original, @site.attributes.slice(*original.keys)
    patch website_path(@site), params: { website: { operational_status: "active" } }
    assert_redirected_to website_path(@site)
    assert_equal "active", @site.reload.operational_status
    assert_not @site.update(operational_status: "unknown")
  end

  test "selected request scope is posted directly and never reuses another cohort's active report" do
    @site.update!(name: "Co-motion Laval", seedurl: "co-motion-ca")
    health_event(1)
    other = Website.create!(name: "Independent publisher", seedurl: "independent-health-publisher", default_language: "fr")
    other.sources.create!(property: @title_property, selected: true, language: "", algorithm_value: "manual=unused")
    client_report = HealthPortfolioReport.request!(cohort: "client_sites")
    get health_portfolio_reports_path(cohort: "client_sites")
    assert_response :success
    assert_select "form#health-portfolio-request[method='post'][action='#{health_portfolio_reports_path}']" do
      assert_select "select[name='cohort'] option[value='client_sites'][selected]"
      assert_select "select[name='cohort'] option[value='all']"
      assert_select "select[name='cohort'] option[value='all_operational']", text: "All active operational sites"
      assert_select "input[type='submit'][value='Run or follow comprehensive report']"
    end
    assert_difference("HealthPortfolioReport.count", 1) do
      post health_portfolio_reports_path, params: { cohort: "all" }
    end
    report = HealthPortfolioReport.find_by!(cohort: "all")
    assert_redirected_to health_portfolio_report_path(report)
    assert_includes report.items.pluck(:website_id), other.id
    assert_includes report.items.pluck(:website_id), @site.id
    refute_includes client_report.items.pluck(:website_id), other.id
    follow_redirect!
    assert_select "h1", text: /All Event sites/
    assert_select "a[href='#{health_portfolio_reports_path(cohort: "all")}']", text: "Report history"
    assert_no_difference("HealthPortfolioReport.count") do
      post health_portfolio_reports_path, params: { cohort: "all" }
      assert_redirected_to health_portfolio_report_path(report)
    end
  end

  test "empty or invalid requested cohort is reported without client fallback" do
    # HealthFixtures configures selected Event Sources even without Event
    # webpages. Explicit inactivity makes this site ineligible without
    # changing the production rule that includes active empty publishers.
    assert_empty @site.webpages.event_pages
    assert_includes Distillator::EventSiteSelection.event_content_ids([@site.id]), @site.id
    @site.update!(operational_status: "inactive")
    assert_not Health::PortfolioScope.eligible?(@site)
    # Isolate the controller error path from other eligible Websites in the
    # shared fixture database. Portfolio scope itself has separate real-data
    # regression tests; this test must not depend on the entire DB being empty.
    Health::PortfolioScope.expects(:select).once.returns([])
    assert_no_difference("HealthPortfolioReport.count") do
      post health_portfolio_reports_path, params: { cohort: "all" }
      assert_response :unprocessable_entity
      assert_select "[role='alert']", text: "No Event Websites in this cohort"
      assert_select "form#health-portfolio-request select[name='cohort'] option[value='all'][selected]"
      post health_portfolio_reports_path, params: { cohort: "invalid" }
      assert_response :bad_request
      post health_portfolio_reports_path
      assert_response :bad_request
    end
  end

  test "report request queues work and polling uses only saved compact evidence" do
    health_event(1)
    Health::Assessment.expects(:call).never
    assert_enqueued_jobs 1, only: HealthPortfolioReportJob do
      post health_portfolio_reports_path(cohort: "all")
      assert_response :see_other
    end
    report = HealthPortfolioReport.find_by!(cohort: "all")
    item = report.items.find_by!(website_id: @site.id)
    item.update!(status: "completed", summary: { confidence: { inspected_webpages: 1, scope_webpages: 1, complete_sample: true } },
      result: { "private_sentinel" => "full assessment payload sentinel" })
    report.update!(status: "completed", completed_at: Time.current)
    sql = []
    subscriber = ->(_name, _start, _finish, _id, payload) do
      statement = payload[:sql].to_s
      sql << statement if statement.match?(/\ASELECT\b/i) && statement.include?('"health_portfolio_report_items"')
    end
    assert_no_enqueued_jobs do
      ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
        get health_portfolio_report_path(report, format: :json)
        assert_response :success
        assert_equal true, response.parsed_body["finished"]
        assert_includes response.parsed_body["html"], "Saved assessment"
        assert_includes response.parsed_body["html"], 'data-health-sort-key="portfolio-progress"'
        assert_includes response.parsed_body["html"], 'data-health-sort-type="number"'
        refute_includes response.body, "full assessment payload sentinel"
        assert_equal "no-store", response.headers["Cache-Control"]
      end
    end
    assert sql.any?
    sql.each { |statement| refute_match(/\*|\bresult\b/i, statement.split(/\bFROM\b/i, 2).first) }
    get evidence_health_portfolio_report_path(report, item_id: item.id)
    assert_response :success
    assert_includes response.body, "full assessment payload sentinel"
  end
end
