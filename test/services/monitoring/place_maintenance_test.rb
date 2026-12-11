require 'test_helper'

class Monitoring::PlaceMaintenanceTest < ActiveSupport::TestCase
  setup do
    travel_to Time.zone.local(2027, 1, 4, 12)
    @setting = MonitoringSetting.current
    @setting.update!(mailbox: 'sink@example.invalid', maintenance_notifications_enabled: true)
    @sender = ENV['MONITORING_EMAIL_FROM']
    ENV['MONITORING_EMAIL_FROM'] = 'sender@example.invalid'
    ActionMailer::Base.deliveries.clear
  end
  teardown { ENV['MONITORING_EMAIL_FROM'] = @sender }

  def place(id, current: true, complete: false)
    { identity: "footlight:maintenance-#{id}", findings: complete ? [] : ['incomplete_address'], current_events: current ? 1 : 0 }
  end

  def capture(rows)
    Health::PlaceQuality.stubs(:call).returns(places: rows, affected_current_events: rows.any? { |row| row[:current_events].positive? && row[:findings].any? } ? 1 : 0,
      current_reference_scope_complete: true)
    Monitoring::WeeklyReportCapture.call
  end

  test 'historical initial backlog is not new urgent debt and only current references qualify for threshold' do
    old = (1..100).map { |id| place(id, current: false) }
    baseline = capture(old)
    assert_equal 100, baseline.observations.values.last.dig('maintenance', 'initial_outstanding')
    assert_equal 0, baseline.observations.values.last.dig('maintenance', 'new_unnotified_current_identities')
    additions = (101..110).map { |id| place(id, current: false) }
    report = capture(old + additions)
    assert_nil report.observations.values.last.dig('maintenance', 'notification_reason')
    additions = (101..110).map { |id| place(id) }
    report = capture(old + additions)
    assert_equal 'threshold', report.observations.values.last.dig('maintenance', 'notification_reason')
    assert_no_difference 'MonitoringIssue.count' do
      assert_equal :sent, Monitoring::PlaceMaintenance.deliver(report: report)
      assert_equal :not_due, Monitoring::PlaceMaintenance.deliver(report: report)
    end
    assert_equal 1, ActionMailer::Base.deliveries.size
    assert_match 'Optional Place maintenance', ActionMailer::Base.deliveries.last.subject
    assert_equal :not_due, Monitoring::PlaceMaintenance.deliver(report: capture(old + additions))
  end

  test 'monthly current debt review resolution and disabled email remain separate from report persistence' do
    original = [place(1), place(2, current: false)]
    capture(original)
    travel 1.month
    report = capture(original)
    assert_equal 'monthly', report.observations.values.last.dig('maintenance', 'notification_reason')
    @setting.reload.update!(maintenance_notifications_enabled: false)
    assert_equal :disabled, Monitoring::PlaceMaintenance.deliver(report: report)
    assert report.persisted?
    @setting.update!(maintenance_notifications_enabled: true)
    assert_equal :sent, Monitoring::PlaceMaintenance.deliver(report: report)
    resolved = capture([place(1, complete: true), place(2, current: false)])
    assert_equal 1, resolved.observations.values.last.dig('maintenance', 'resolved_since_previous_capture')
    assert_equal 0, resolved.observations.values.last.dig('maintenance', 'incomplete_with_current_references')
    assert_equal :not_due, Monitoring::PlaceMaintenance.deliver(report: resolved)
  end

  test 'failed delivery preserves report and remains retryable without marking identities notified' do
    capture([])
    report = capture((1..10).map { |id| place(id) })
    successful = MonitoringMailer.maintenance('sink@example.invalid', report.observations.values.last.fetch('maintenance'), Time.current.to_date)
    failed = mock('failed SMTP')
    failed.expects(:deliver_now).raises(Net::SMTPFatalError, 'synthetic delivery failure')
    MonitoringMailer.expects(:maintenance).twice.returns(failed, successful)
    assert_equal :failed, Monitoring::PlaceMaintenance.deliver(report: report)
    assert_nil @setting.reload.last_maintenance_mail_on
    assert_empty @setting.maintenance_state.fetch('notified_ids', [])
    assert_equal 'failed', @setting.maintenance_state.fetch('deliveries').values.sole['status']
    assert report.reload.persisted?
    assert_equal :sent, Monitoring::PlaceMaintenance.deliver(report: report)
    assert_equal 1, ActionMailer::Base.deliveries.size
    assert_equal 2, @setting.reload.maintenance_state.fetch('deliveries').values.sole['attempts']
  end

  test 'interruption after committed delivery intent is held for review instead of blindly resending' do
    capture([])
    report = capture((1..10).map { |id| place(id) })
    interruption = Class.new(Exception)
    delivery = mock('interrupted delivery')
    delivery.expects(:deliver_now).raises(interruption)
    MonitoringMailer.expects(:maintenance).once.returns(delivery)
    assert_raises(interruption) { Monitoring::PlaceMaintenance.deliver(report: report) }
    assert_equal 'delivering', @setting.reload.maintenance_state.fetch('deliveries').values.sole['status']
    assert_equal :delivery_uncertain, Monitoring::PlaceMaintenance.deliver(report: report)
  end

  test 'unknown metadata scope does not infer resolution and optional census failure does not erase operational reports' do
    capture([place(1)])
    report = capture([])
    assert_equal 0, report.observations.values.last.dig('maintenance', 'resolved_since_previous_capture')
    assert_equal 1, report.observations.values.last.dig('maintenance', 'unobserved_outstanding')
    before = @setting.reload.maintenance_state
    Health::PlaceQuality.stubs(:call).raises(RuntimeError, 'synthetic census failure')
    report = Monitoring::WeeklyReportCapture.call
    assert_equal 'failed', report.observations.values.last.dig('maintenance', 'status')
    assert_equal before, @setting.reload.maintenance_state
    assert_equal :unassessed, Monitoring::PlaceMaintenance.deliver(report: report)
    refute @setting.update(maintenance_threshold: 0)
  end
end

class MonitoringPlaceMaintenanceDeliveryBoundaryTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  self.use_transactional_tests = false

  test 'delivery intent is committed and visible on another connection before SMTP is attempted' do
    travel_to Time.zone.local(2027, 1, 4, 12)
    prior = MonitoringSetting.find_by(id: 1)&.attributes
    setting = MonitoringSetting.current
    now = Time.current
    state = { 'captured_at' => now.iso8601(6), 'captured_on' => now.in_time_zone('America/Toronto').to_date.iso8601,
      'reason' => 'threshold', 'eligible_new_ids' => ['footlight:delivery-boundary'], 'current_ids' => ['footlight:delivery-boundary'] }
    setting.update!(mailbox: 'sink@example.invalid', maintenance_notifications_enabled: true, maintenance_state: state, last_maintenance_mail_on: nil)
    report = MonitoringWeeklyReport.create!(week_on: Date.new(2027,1,4), captured_at: now, observations: { '2027-01-04' => {
      'captured_at' => now.iso8601(6), 'maintenance' => { 'status' => 'assessed' } } })
    old_sender = ENV['MONITORING_EMAIL_FROM']
    ENV['MONITORING_EMAIL_FROM'] = 'sender@example.invalid'
    observed = nil
    delivery = Object.new
    delivery.define_singleton_method(:deliver_now) do
      observed = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          MonitoringSetting.find(1).maintenance_state.fetch('deliveries').values.sole.fetch('status')
        end
      end.value
    end
    MonitoringMailer.expects(:maintenance).returns(delivery)
    assert_equal :sent, Monitoring::PlaceMaintenance.deliver(report: report)
    assert_equal 'delivering', observed
    assert_equal 'sent', setting.reload.maintenance_state.fetch('deliveries').values.sole['status']
  ensure
    report&.delete
    if prior
      MonitoringSetting.find(1).update_columns(prior.except('id'))
    else
      MonitoringSetting.find_by(id: 1)&.delete
    end
    ENV['MONITORING_EMAIL_FROM'] = old_sender
  end
end
