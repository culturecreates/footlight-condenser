# Export only after a scheduled refresh cycle is confirmed complete.
class ExportToArtsdataJob < ApplicationJob
  queue_as :default
  def perform(seedurl, root_url, cycle_id = nil)
    cycle = Distillator::RefreshCycle.find(cycle_id) if cycle_id
    site = Website.find_by(seedurl: seedurl)
    return if site && site.operational_status == "inactive"
    if cycle
      raise ArgumentError, "Export context changed" unless cycle.website.seedurl == seedurl && cycle.root_url == root_url
      return unless cycle.claim_export!
    elsif (pending = Distillator::RefreshCycle.joins(:website).where(websites: { seedurl: seedurl }, status: Distillator::RefreshCycle::OPEN).first)
      pending.reconcile!
      return
    end
    result = ExportGraphToDatabus.export_events(seedurl, root_url)
    if cycle
      unless result.respond_to?(:code) && result.code.to_i.between?(200, 299)
        raise Distillator::RefreshCycle::RefreshFailed, "Export was not confirmed successful"
      end
      cycle.update!(status: "exported", completed_at: Time.current)
    end
    Rails.logger.info("Artsdata Export #{seedurl} Result: #{result.inspect}")
  rescue StandardError => error
    cycle&.update!(status: "failed", error_message: "Export requires review (#{error.class})") if cycle&.status == "exporting"
    raise
  end
end
