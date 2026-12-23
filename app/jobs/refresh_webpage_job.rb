# Refresh Webpages
class RefreshWebpageJob < ApplicationJob
  queue_as :default

  AmbiguousWebpageUrlError = Class.new(ArgumentError)

  after_perform do |job|
    if job.arguments[1] == "resource_list" && !@coordinated_refresh && !@webpage_extraction_issue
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
        child = StrictPairingVerificationJob.perform_later(target.id)
      elsif @resource_list_observation
        child = AddWebpagesJob.perform_later(job.arguments.first, monitoring_observation: @resource_list_observation)
      else
        child = AddWebpagesJob.perform_later(job.arguments.first)
      end
      raise Distillator::RefreshCycle::RefreshFailed, "Queue did not accept discovery work" if refresh_cycle_id && !child
    end
  end

  def perform(webpage_id_or_url, options = nil, schedule_stamp = nil)
    @webpage_extraction_issue = nil
    @coordinated_refresh = false
    @resource_list_observation = nil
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
      next if webpage.virtual_replaced_by_id.present? # Preserve the retired HTML representation.
      EventLifecycle::RefreshGuard.call(webpage)
      # Historic Event data is retained but no longer part of routine fetches.
      # A stale queued job must not refresh or remove it after archiving.
      if webpage.archived_event?
        Rails.logger.info(event: "webpage.refresh_skipped", reason: "archived_event", webpage_id: webpage.id)
        next
      end
      lease = false
      if webpage.resource_list_refresh_requested_at
        connection = Webpage.connection
        lease_key = "hashtextextended(#{connection.quote("resource_list_acquisition:#{webpage.id}")}, 0)"
        lease = connection.select_value("SELECT pg_try_advisory_lock(#{lease_key})")
        unless lease
          self.class.set(wait: 5.seconds).perform_later(webpage.id, options, schedule_stamp)
          next
        end
      end
      target = webpage.discovery_target_website || webpage.website
      virtual_root = Distillator::VirtualDocumentScheduling.root_for(webpage)
      virtual_member = virtual_root ? nil : Distillator::VirtualDocumentScheduling.member_for(webpage)
      scrape_options = extract_scrape_options(options)
      virtual_work = virtual_root || virtual_member || scrape_options.key?(:virtual_generation_id) || scrape_options.key?(:virtual_collection_id)
      if !virtual_work && target.coordinated_resource_list_refresh? &&
          Distillator::TransitionEventInventory.list_pages(target.id).where(id: webpage.id).exists? && ResourceLists::DiscoveryClass.coordinated_event_list?(webpage)
        @coordinated_refresh = true
        ResourceLists::CoordinatedRefresh.call(website: target, scheduled_at: scheduled_at)
        next
      end
      started_at = Time.current.floor(6)
      errors = if virtual_work
        @coordinated_refresh = true # The virtual root already owns import.
        refresh_virtual(webpage, virtual_root, virtual_member, scrape_options, scheduled_at)
      else
        Distillator::RefreshRunner.call(webpage: webpage, refresh_helper: ApplicationController.helpers,
          scrape_options: scrape_options)
      end
      raise Distillator::Pacing::Context.current.deferral if Distillator::Pacing::Context.current&.deferral
      if errors.present?
        # Ordinary Webpage extraction is independent, including ResourceLists.
        # Account for this attempt without retrying it forever or blocking
        # unrelated pages. Never import a failed list as a fresh discovery
        # result. Exceptions and operation-level failures still propagate.
        @webpage_extraction_issue = Distillator::RefreshCycle::RefreshFailed.new(
          Distillator::RefreshFailureMessage.call(webpage: webpage, errors: errors))
        self.refresh_task_issue = @webpage_extraction_issue if refresh_cycle_id
        Rails.logger.warn(event: webpage.rdfs_class.name == "Event" ? "event.extraction_completed_with_issues" : "webpage.extraction_completed_with_issues",
          webpage_id: webpage.id, website_id: webpage.website_id, cycle_id: refresh_cycle_id, summary: @webpage_extraction_issue.message)
        Monitoring::ResourceListRefresh.extraction_unverified(webpage, scheduled_at: scheduled_at) if scheduled_at
        if !virtual_work && webpage.resource_list_refresh_requested_at
          webpage.update!(resource_list_refreshed_at: nil)
          run = webpage.website.resource_list_refresh_runs.order(id: :desc).first
          CoordinatedResourceListRefreshJob.perform_later(webpage.website_id, nil, run.id) if
            run&.details&.dig("snapshot") && !run.details["historical_classification_complete"]
        end
        # A failed extraction must not certify fresh acquisition or trigger
        # deletion from this attempt. Retain the page and last-good data.
        next
      end

      # Virtual absence is inventory evidence, never a physical removal candidate.
      next if virtual_work

      if webpage.resource_list_refresh_requested_at
        requested_at, digest = webpage.resource_list_refresh_requested_at, webpage.resource_list_extraction_digest
        if digest == ResourceLists::DiscoveryConfiguration.event_extraction_digest(webpage)
          Webpage.where(id: webpage.id, resource_list_refresh_requested_at: requested_at, resource_list_extraction_digest: digest)
            .update_all(resource_list_refreshed_at: Time.current)
        end
        run = webpage.website.resource_list_refresh_runs.order(id: :desc).first
        # Historical classification has already been completed independently
        # before these ordinary Event refreshes were queued. Only older,
        # still-pending workflows need reconciliation on each completion.
        CoordinatedResourceListRefreshJob.perform_later(webpage.website_id, nil, run.id) if
          run&.details&.dig("snapshot") && !run.details["historical_classification_complete"]
      end
      removal_candidate = Distillator::WebpageRemovalCandidate.call(
        webpage,
        include_fragment: extract_scrape_options(options)[:include_fragment]
      )
      if removal_candidate.delete? && !webpage.resource_list_identity_pending?
        webpage.destroy
      elsif scheduled_at
        @resource_list_observation = Monitoring::ResourceListRefresh.refreshed(webpage, scheduled_at: scheduled_at, started_at: started_at)
      end
    rescue StandardError => error
      if !virtual_work && webpage&.persisted? && webpage.resource_list_refresh_requested_at
        webpage.update!(resource_list_refreshed_at: nil)
        run = webpage.website.resource_list_refresh_runs.order(id: :desc).first
        # Historical classification has already been completed independently
        # before these ordinary Event refreshes were queued. Only older,
        # still-pending workflows need reconciliation on each completion.
        CoordinatedResourceListRefreshJob.perform_later(webpage.website_id, nil, run.id) if
          run&.details&.dig("snapshot") && !run.details["historical_classification_complete"]
      end
      Monitoring::ResourceListRefresh.failed(webpage, scheduled_at: scheduled_at, phase: :refresh, error: error) if scheduled_at
      raise
    ensure
      connection.execute("SELECT pg_advisory_unlock(#{lease_key})") if lease
    end
  end
  
  private

  def refresh_virtual(webpage, root, member, options, scheduled_at)
    if root
      result = Distillator::VirtualDocumentScheduledRefresh.call(collection: root, scheduled_at: scheduled_at)
      if result.errors.empty?
        result.page_ids.each do |id|
          child = self.class.perform_later(id, { virtual_collection_id: root.id, virtual_generation_id: result.snapshot.id })
          raise Distillator::RefreshCycle::RefreshFailed, "Queue did not accept virtual Event refresh" unless child
        end
      end
      return result.errors
    end
    unless member && options[:virtual_collection_id] == member.id && options[:virtual_generation_id].is_a?(Integer)
      return ["Virtual Event requires a current generation pin"]
    end

    return ["Virtual JSON collection is paused"] unless member.scheduled_single_array?

    Distillator::VirtualDocumentExtraction.call(webpage: webpage, collection: member,
      generation_id: options[:virtual_generation_id], require_scheduled: true)
  rescue Distillator::VirtualDocumentGeneration::Invalid
    ["Virtual Event requires a current generation pin"]
  end

  def extract_scrape_options(options)
    return {} if options.blank? || options == "resource_list"
    return options.symbolize_keys if options.respond_to?(:symbolize_keys)

    {}
  end
end
