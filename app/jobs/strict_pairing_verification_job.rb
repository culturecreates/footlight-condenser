# frozen_string_literal: true

# Triggered by the normal ResourceList refresh lifecycle. EN and FR lists may
# finish at different times; only an aligned complete snapshot is actionable.
# Verification records independent Dates evidence; import authorization is separate.
class StrictPairingVerificationJob < ApplicationJob
  queue_as :default

  def perform(website_id, discovery_run_id: nil)
    website = Website.find_by(id: website_id)
    return unless website&.strict_pairing_verification?

    if discovery_run_id
      discovery = ResourceListTestRun.find_by(id: discovery_run_id, website_id: website.id)
      audit = ResourceLists::DiscoveryPairingAudit.call(website: website, run: discovery)
      return unless audit
      result = ResourceLists::StrictPairingVerification.call(website: website, audit: audit)
    else
      result = ResourceLists::StrictPairingVerification.call(website: website)
    end
    run = nil
    website.with_lock do
      return unless website.reload.strict_pairing_verification?
      current = if discovery_run_id
        current_audit = ResourceLists::DiscoveryPairingAudit.call(website: website, run: discovery.reload)
        ResourceLists::StrictPairingVerification.current_digest(website, audit: current_audit) if current_audit
      else
        ResourceLists::StrictPairingVerification.current_digest(website)
      end
      if result.digest != current
        Rails.logger.info(event: "resource_list.strict_pairing_obsolete", website_id: website.id)
        return
      end
      previous = PairingVerificationRun.latest_for(website)
      # No need to record the same passing evidence after every list refresh;
      # transient failures remain retryable.
      return if previous&.status == "verified" && previous.snapshot_digest == result.digest &&
        previous.created_at >= 48.hours.ago

      run = PairingVerificationRun.create!(website: website, snapshot_digest: result.digest,
        status: result.status, details: { reason: result.reason, rows: result.rows, list_ids: result.list_ids,
          discovery_run_id: discovery_run_id }.compact)
    end
    # A verified pairing is not pagination completeness, a reviewed manifest,
    # or permission to create/reassign identities. Never enqueue imports here.
    Rails.logger.info(event: "resource_list.strict_pairing_evaluated",
      website_id: website.id, verification_run_id: run&.id,
      status: result.status, pairs: result.rows.size)
  end
end
