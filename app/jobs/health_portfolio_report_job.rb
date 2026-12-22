class HealthPortfolioReportJob < ApplicationJob
  queue_as :default

  def perform(id)
    report = HealthPortfolioReport.find_by(id: id)
    return unless report
    report.with_execution_lock do
      report.reload
      next if report.terminal?
      report.update!(status: "running", started_at: report.started_at || Time.current, dispatch_error: nil)
      # Serial work; completed items are never recomputed on retry. A previously
      # interrupted running item is safe to reassess (saved-evidence reads only).
      ids = report.items.where(status: %w[queued running]).order(client: :desc, website_id: :asc).pluck(:id)
      ids.each { |item_id| assess(report.items.find(item_id)) }
      report.update!(status: report.items.where(status: "failed").exists? ? "completed_with_issues" : "completed",
        completed_at: Time.current)
    end
  end

  private

  def assess(item)
    item.update!(status: "running", started_at: Time.current)
    site = Website.find_by(id: item.website_id, seedurl: item.seedurl, test_copy_of_website_id: nil)
    return fail_item(item, "website_changed_or_removed") unless site
    digest = ResourceLists::DiscoveryConfiguration.digest(site)
    result = Health::Assessment.call(website: site, limit: Health::Evidence::MAX_PAGES)
    site.reload
    return fail_item(item, "configuration_changed") unless site.seedurl == item.seedurl &&
      site.test_copy_of_website_id.nil? && ResourceLists::DiscoveryConfiguration.digest(site) == digest &&
      result[:configuration_digest] == digest

    # Persist canonical evidence, plus a compact projection for polling.
    summary = { as_of: result[:as_of], confidence: result[:confidence]&.slice(:inspected_webpages, :scope_webpages, :complete_sample),
      cohorts: result[:cohorts], operational_issues: result[:operational_issues],
      summary_state: result.dig(:summary, :state),
      resource_list_observation: Health::ResourceListObservation.compact(result[:resource_list_observation]) }
    item.update!(status: "completed", configuration_digest: digest, summary: summary, result: result, completed_at: Time.current)
  rescue StandardError => error
    Rails.logger.warn(event: "health.portfolio_item_failed", item_id: item.id, error_class: error.class.name)
    fail_item(item, "assessment_unavailable")
  end

  def fail_item(item, code)
    item.update!(status: "failed", error_code: code, completed_at: Time.current)
  end
end
