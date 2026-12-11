require 'test_helper'

class ReportsWeeklyControllerTest < ActionDispatch::IntegrationTest
  test 'GET is read-only and manual capture persists without email' do
    ActionMailer::Base.deliveries.clear
    assert_no_difference 'MonitoringWeeklyReport.count' do
      get reports_path
      assert_response :success
      assert_select 'h1', text: 'Reports'
      assert_match 'No observations have been captured', response.body
    end
    post reports_path
    assert_response :see_other
    report = MonitoringWeeklyReport.sole
    follow_redirect!
    assert_response :success
    assert_match 'Operational monitoring', response.body
    assert_match 'not prove live provider', response.body
    assert_empty ActionMailer::Base.deliveries
    get reports_path
    assert_select "a[href='#{report_path(report)}']"
  end
  test 'saved current Event impact and optional backlog are visible without recomputation or email' do
    row = MonitoringWeeklyReport.create!(week_on: MonitoringWeeklyReport.current_week, captured_at: Time.current,
      observations: { Date.current.iso8601 => { 'captured_at' => Time.current.iso8601, 'scope' => { 'monitored_websites' => 2 },
        'open_issues' => [], 'operational' => { 'findings' => [] }, 'maintenance' => { 'status' => 'assessed',
          'incomplete_with_current_references' => 10, 'affected_current_events' => 300, 'incomplete_without_known_current_references' => 606,
          'initial_outstanding' => 616, 'newly_discovered' => 3, 'resolved_since_previous_capture' => 1,
          'unobserved_outstanding' => 0, 'new_unnotified_current_identities' => 2, 'reference_scope_complete' => true } } })
    Health::PlaceQuality.expects(:call).never
    assert_no_difference 'ActionMailer::Base.deliveries.size' do
      get report_path(row)
      assert_response :success
      assert_match '10 incomplete Places affect 300 distinct current Events', response.body
      assert_match '606 incomplete Places have no known current references', response.body
      assert_match 'not automatic urgency', response.body
    end
  end

end
