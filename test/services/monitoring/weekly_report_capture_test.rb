require 'test_helper'

class MonitoringWeeklyReportCaptureTest < ActiveSupport::TestCase
  test 'captures without email and updates only the current Toronto reporting week' do
    ActionMailer::Base.deliveries.clear
    travel_to Time.iso8601('2027-03-14T23:59:00-04:00') do
      row = Monitoring::WeeklyReportCapture.call
      assert_equal Date.new(2027,3,8), row.week_on
      assert_equal ['2027-03-14'], row.observations.keys
      assert_equal 'assessed', row.observations.values.first.dig('maintenance','status')
      travel 30.seconds
      again = Monitoring::WeeklyReportCapture.call
      assert_equal row.id, again.id
      assert_equal 1, again.observations.size
      closed_snapshot = again.reload.attributes.deep_dup
      travel_to Time.iso8601('2027-03-15T00:01:00-04:00')
        second = Monitoring::WeeklyReportCapture.call
        assert_equal Date.new(2027,3,15), second.week_on
        assert_equal 2, MonitoringWeeklyReport.count
        assert_equal closed_snapshot, row.reload.attributes
        assert_raises(ActiveRecord::RecordNotSaved) { row.update!(observations: {}) }
        assert_equal closed_snapshot.fetch('observations'), row.reload.observations
      assert_empty ActionMailer::Base.deliveries
    end
  end

  test 'failed snapshot evaluation creates no empty historical report' do
    Health::PortfolioOperations.expects(:call).raises(RuntimeError, 'snapshot failed')
    assert_no_difference 'MonitoringWeeklyReport.count' do
      assert_raises(RuntimeError) { Monitoring::WeeklyReportCapture.call }
    end
  end

  test 'a write failure rolls back the new week and can be retried' do
    before_maintenance = MonitoringSetting.current.maintenance_state.deep_dup
    MonitoringWeeklyReport.any_instance.stubs(:update!).raises(ActiveRecord::RecordNotSaved, 'fixture failure')
    assert_no_difference 'MonitoringWeeklyReport.count' do
      assert_raises(ActiveRecord::RecordNotSaved) { Monitoring::WeeklyReportCapture.call }
    end
    assert_equal before_maintenance, MonitoringSetting.current.reload.maintenance_state
    MonitoringWeeklyReport.any_instance.unstub(:update!)
    assert Monitoring::WeeklyReportCapture.call.observations.present?
  end

  test 'email-disabled daily entrypoint still persists current observations' do
    MonitoringSetting.current.update!(mailbox: nil)
    assert_difference 'MonitoringWeeklyReport.count', 1 do
      assert_equal :disabled, Monitoring::DailyDigest.call
    end
    assert MonitoringWeeklyReport.last.observations.present?
  end

  test 'failed email leaves the saved report and delivery retry state intact' do
    setting = MonitoringSetting.current
    setting.update!(mailbox: 'sink@example.invalid', weekly_pulse_enabled: false, last_digest_on: nil)
    old_sender = ENV['MONITORING_EMAIL_FROM']
    ENV['MONITORING_EMAIL_FROM'] = 'sender@example.invalid'
    Monitoring::Recorder.failure(statements(:one), error: 'fixture issue', notify: 'daily')
    mail = mock('delivery')
    mail.expects(:deliver_now).raises(Net::SMTPFatalError, 'fixture failure')
    MonitoringMailer.expects(:daily).returns(mail)
    assert_raises(Net::SMTPFatalError) { Monitoring::DailyDigest.call }
    assert MonitoringWeeklyReport.last.observations.present?
    assert_nil setting.reload.last_digest_on
  ensure
    ENV['MONITORING_EMAIL_FROM'] = old_sender
  end
end
