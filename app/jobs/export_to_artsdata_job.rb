# Export only after a scheduled refresh cycle is confirmed complete.
class ExportToArtsdataJob < ApplicationJob
  queue_as :default
  def perform(seedurl, root_url, cycle_id = nil)
    # Old two-argument deliveries have no durable operation identity and
    # cannot be distinguished from stale retries after reactivation.
    unless cycle_id
      Rails.logger.warn(event: "publication.unscoped_job_refused", seedurl: seedurl, job_id: job_id)
      return
    end
    cycle = Distillator::RefreshCycle.find(cycle_id)
    raise ArgumentError, "Export context changed" unless cycle.website.seedurl == seedurl && cycle.root_url == root_url
    claimed = cycle.claim_export!(job_id: job_id)
    return unless claimed
    authorization = cycle.inactive_override? ? { publication_cycle_id: cycle.id, publication_job_id: job_id } : {}
    exclusions = []
    result = ExportGraphToDatabus.export_events(seedurl, root_url, refresh_cycle_id: cycle.id, **authorization) { |receipt| exclusions << receipt }
    if cycle
      unless result.respond_to?(:code) && result.code.to_i.between?(200, 299)
        raise Distillator::RefreshCycle::RefreshFailed, "Export was not confirmed successful"
      end
      receipt = if exclusions.any?
        "Export completed with Event exclusions: #{exclusions.to_json}"
      end
      cycle.update!(status: "exported", completed_at: Time.current, error_message: receipt)
    end
    Rails.logger.info(event: "publication.submission_completed", seedurl: seedurl, cycle_id: cycle.id, http_code: result.code.to_i)
  rescue Distillator::PublicationPolicy::Denied => error
    if claimed && cycle&.status == "exporting" && error.reason == :environment
      cycle.update!(status: "completed_without_publication", completed_at: Time.current, error_message: error.message)
    elsif claimed && cycle&.status == "exporting"
      cycle.update!(status: "failed", error_message: "Export requires review (#{error.reason})")
      raise
    else
      raise
    end
  rescue StandardError => error
    cycle&.update!(status: "failed", error_message: "Export requires review (#{error.class})") if claimed && cycle&.status == "exporting"
    raise
  end
end
