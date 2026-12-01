# Refresh Webpages
class RefreshWebpageJob < ApplicationJob
  queue_as :default

  AmbiguousWebpageUrlError = Class.new(ArgumentError)

  after_perform do |job|
    if job.arguments[1] == "resource_list" && !@coordinated_refresh
      identifier = job.arguments.first
      page = if identifier.is_a?(Integer)
        Webpage.includes(:website).find_by(id: identifier)
      else
        matches = Webpage.includes(:website).where(url: identifier).limit(2).to_a
        matches.one? ? matches.first : nil
      end
      target = page&.discovery_target_website || page&.website
      if !identifier.is_a?(Integer) && target.nil? &&
          Webpage.where(url: identifier).joins(:website).where(websites: { pairing_verification_mode: "strict" }).exists?
        raise AmbiguousWebpageUrlError, "Strict ResourceList refresh needs an unambiguous Webpage ID"
      end
      discovery = if page
        class_statements = page.statements.joins(source: :property)
          .where(properties: { label: ResourceLists::DiscoveryClass::LABEL }).includes(source: :property)
        ResourceLists::DiscoveryClass.resolve(class_statements, website_id: page.website_id,
          class_names: RdfsClass.pluck(:name))
      end
      event_list = discovery && discovery.reason.nil? && discovery.class_name == "Event"
      if target&.strict_pairing_verification? && event_list
        # Only Event lists use bilingual verification. Non-event ResourceLists
        # retain their normal import behavior under the same website.
        StrictPairingVerificationJob.perform_later(target.id)
      elsif @resource_list_observation
        AddWebpagesJob.perform_later(job.arguments.first, monitoring_observation: @resource_list_observation)
      else
        AddWebpagesJob.perform_later(job.arguments.first)
      end
    end
  end

  def perform(webpage_id_or_url, options = nil, schedule_stamp = nil)
    scope = Webpage.includes(:website)
    # A URL may belong to the original website and one or more QA copies.
    # Refuse unscoped ambiguous refreshes rather than refreshing every match.
    webpages = if webpage_id_or_url.is_a?(Integer)
      scope.where(id: webpage_id_or_url)
    else
      ids = scope.where(url: webpage_id_or_url).limit(2).pluck(:id)
      if ids.size > 1
        raise AmbiguousWebpageUrlError, "URL identifies multiple webpages. Queue refresh with webpage ID or (website_id, URL)."
      end
      scope.where(id: ids)
    end
    scheduled_at = Time.iso8601(schedule_stamp) if schedule_stamp
    webpages.each do |webpage|
      target = webpage.discovery_target_website || webpage.website
      if target.coordinated_resource_list_refresh? &&
          Distillator::TransitionEventInventory.list_pages(target.id).where(id: webpage.id).exists? && ResourceLists::DiscoveryClass.coordinated_event_list?(webpage)
        @coordinated_refresh = true
        ResourceLists::CoordinatedRefresh.call(website: target, scheduled_at: scheduled_at)
        next
      end
      started_at = Time.current.floor(6)
      Distillator::RefreshRunner.call(
        webpage: webpage,
        refresh_helper: ApplicationController.helpers,
        scrape_options: extract_scrape_options(options)
      )

      removal_candidate = Distillator::WebpageRemovalCandidate.call(
        webpage,
        include_fragment: extract_scrape_options(options)[:include_fragment]
      )
      if removal_candidate.delete?
        webpage.destroy
      elsif scheduled_at
        @resource_list_observation = Monitoring::ResourceListRefresh.refreshed(webpage, scheduled_at: scheduled_at, started_at: started_at)
      end
    rescue StandardError => error
      Monitoring::ResourceListRefresh.failed(webpage, scheduled_at: scheduled_at, phase: :refresh, error: error) if scheduled_at
      raise
    end
  end
  
  private

  def extract_scrape_options(options)
    return {} if options.blank? || options == "resource_list"
    return options.symbolize_keys if options.respond_to?(:symbolize_keys)

    {}
  end
end
