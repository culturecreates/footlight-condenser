# frozen_string_literal: true

# Triggered by the normal ResourceList refresh lifecycle. EN and FR lists may
# finish at different times; only an aligned complete snapshot is actionable.
# The job never imports unless all candidate pairs independently pass Dates.
class StrictPairingVerificationJob < ApplicationJob
  queue_as :default

  def perform(website_id)
    website = Website.find_by(id: website_id)
    return unless website&.strict_pairing_verification?

    result = ResourceLists::StrictPairingVerification.call(website: website)
    run = nil
    website.with_lock do
      return unless website.reload.strict_pairing_verification?
      previous = PairingVerificationRun.latest_for(website)
      # A passing snapshot need not be re-imported after each per-list refresh
      # callback, but retries of transient failures must remain possible.
      return if previous&.status == "verified" && previous.snapshot_digest == result.digest

      run = PairingVerificationRun.create!(website: website, snapshot_digest: result.digest,
        status: result.status, details: { reason: result.reason, rows: result.rows, list_ids: result.list_ids })
    end
    # Enqueue only after the verification record is committed, otherwise a
    # fast worker may observe the import job before its run exists.
    if run&.status == "verified"
      run.details.fetch("list_ids").each do |list_id|
        state = ResourceListMonitoringState.find_by(webpage_id: list_id)
        observation = if state&.scheduled_at && state&.verified_at
          { scheduled_at: state.scheduled_at.iso8601(6),
            verified_at: state.verified_at.iso8601(6) }
        end
        AddWebpagesJob.perform_later(list_id, selected_only: true,
          verified_pairing_run_id: run.id, monitoring_observation: observation)
      end
    end
    Rails.logger.info(event: "resource_list.strict_pairing_verified",
      website_id: website.id, verification_run_id: run&.id,
      status: result.status, pairs: result.rows.size)
  end
end
