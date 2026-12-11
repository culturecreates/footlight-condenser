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
end
