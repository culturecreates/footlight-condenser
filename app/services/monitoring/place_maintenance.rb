module Monitoring
  # Maintenance evidence, never operational incidents or automatic repairs.
  class PlaceMaintenance
    def self.capture(census:, now:)
      setting = MonitoringSetting.current
      setting.with_lock do
        prior = setting.maintenance_state
        return { status: 'stale_capture' } if prior['captured_at'] && Time.iso8601(prior['captured_at']) > now
        known = census.fetch(:places).map { |row| row.fetch(:identity) }.sort
        incomplete = census[:places].select { |row| row[:findings].any? }.map { |row| row[:identity] }.sort
        current = census[:places].select { |row| row[:findings].any? && row[:current_events].positive? }.map { |row| row[:identity] }.sort
        initial = prior.fetch('initial_ids', incomplete)
        seen = prior.fetch('seen_ids', incomplete)
        notified = prior.fetch('notified_ids', [])
        outstanding = (incomplete | (prior.fetch('outstanding_ids', []) - known)).sort
        resolved = (prior.fetch('outstanding_ids', []) & known) - incomplete
        today = now.in_time_zone(MonitoringWeeklyReport::TIME_ZONE).to_date
        initialized = prior.fetch('initialized_on', today.iso8601)
        new_eligible = (current - initial - notified).sort
        due = (setting.last_maintenance_mail_on || Date.iso8601(initialized)).next_month <= today && current.any?
        reason = new_eligible.size >= setting.maintenance_threshold ? 'threshold' : (due ? 'monthly' : nil)
        state = prior.merge('initialized_on' => initialized, 'captured_at' => now.iso8601(6), 'captured_on' => today.iso8601,
          'initial_ids' => initial, 'seen_ids' => (seen | incomplete).sort, 'outstanding_ids' => outstanding,
          'current_ids' => current, 'eligible_new_ids' => new_eligible, 'reason' => reason)
        setting.update!(maintenance_state: state)
        { status: 'assessed', scope: 'portfolio local Places; QA copies excluded', incomplete_identities: incomplete.size,
          initial_outstanding: (incomplete & initial).size, newly_discovered: (incomplete - seen).size,
          resolved_since_previous_capture: resolved.size, unobserved_outstanding: (outstanding - known).size,
          incomplete_with_current_references: current.size, affected_current_events: census[:affected_current_events],
          incomplete_without_known_current_references: incomplete.size - current.size,
          new_unnotified_current_identities: new_eligible.size, notification_reason: reason,
          reference_scope_complete: census[:current_reference_scope_complete], email_enabled: setting.maintenance_notifications_enabled? }
      end
    end

    def self.deliver(report:)
      snapshot = report.observations.values.max_by { |value| value.fetch('captured_at') }
      return :unassessed unless snapshot&.dig('maintenance', 'status') == 'assessed'
      setting = MonitoringSetting.current
      admission = setting.with_lock do
        state = setting.maintenance_state.deep_dup
        today = Time.current.in_time_zone(MonitoringWeeklyReport::TIME_ZONE).to_date
        next :disabled unless setting.maintenance_notifications_enabled? && setting.mailbox.present?
        next :stale unless state['captured_at'] == snapshot['captured_at'] && state['captured_on'] == today.iso8601
        next :not_due unless state['reason']
        next :sender_missing if ENV['MONITORING_EMAIL_FROM'].blank?
        deliveries = state.fetch('deliveries', {})
        next :delivery_uncertain if deliveries.values.any? { |receipt| receipt['status'] == 'delivering' }
        key = Digest::SHA256.hexdigest([state['reason'], state['eligible_new_ids'], state['reason'] == 'monthly' ? state['current_ids'] : nil,
          setting.last_maintenance_mail_on&.iso8601].to_json)
        next :already_sent if deliveries.dig(key, 'status') == 'sent'
        receipt = { 'report_id' => report.id, 'reason' => state['reason'], 'attempted_at' => Time.current.iso8601(6), 'status' => 'delivering',
          'attempts' => deliveries.fetch(key, {}).fetch('attempts', 0) + 1 }
        state['deliveries'] = deliveries.merge(key => receipt)
        setting.update!(maintenance_state: state)
        { key: key, receipt: receipt, notified_ids: state['eligible_new_ids'], mailbox: setting.mailbox, today: today }
      end
      return admission unless admission.is_a?(Hash)
      # Commit the delivery intent before SMTP. A crash leaves an explicit
      # uncertain receipt; do not blindly resend an unchanged population.
      error_class = nil
      begin
        MonitoringMailer.maintenance(admission[:mailbox], snapshot.fetch('maintenance'), admission[:today]).deliver_now
      rescue StandardError => error
        error_class = error.class.name
      end
      setting.with_lock do
        state = setting.maintenance_state.deep_dup
        receipt = admission[:receipt].merge('status' => error_class ? 'failed' : 'sent')
        receipt[error_class ? 'error_class' : 'sent_at'] = error_class || Time.current.iso8601(6)
        state['deliveries'] = state.fetch('deliveries', {}).merge(admission[:key] => receipt)
        unless error_class
          state['notified_ids'] = (state.fetch('notified_ids', []) | admission[:notified_ids]).sort
          state['reason'] = nil
        end
        setting.update!(maintenance_state: state, last_maintenance_mail_on: error_class ? setting.last_maintenance_mail_on : admission[:today])
      end
      error_class ? :failed : :sent
    end
  end
end
