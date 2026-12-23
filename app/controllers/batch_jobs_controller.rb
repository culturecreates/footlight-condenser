# frozen_string_literal: true

# Used to call webhooks on culture-huginn.herokuapp.com
class BatchJobsController < ApplicationController

  def check_for_new_webpages
    check_for_new_webpages_jobs(params[:seedurl])
    respond_to do |format|
      format.html { redirect_to lists_path(seedurl:params[:seedurl]), notice: "Created batch jobs to refresh resource lists and add new webpages for #{ params[:seedurl]}" }
      format.json { render json: { message: "Created batch jobs to refresh resource lists and add new webpages for #{ params[:seedurl]}" }.to_json }
    end
  end

  # POST only: an explicit internal refresh, including on inactive Websites.
  def refresh_only
    website = Website.find_by!(seedurl: params[:seedurl])
    cycle = Distillator::RefreshCycle.request_refresh_only!(website: website, root_url: root_url)
    respond_to do |format|
      format.html { redirect_to website_path(website), notice: "Refresh-only cycle ##{cycle.id} started; no publication authorized." }
      format.json { render json: { cycle_id: cycle.id, status: cycle.reload.status, operation_kind: cycle.operation_kind }, status: :accepted }
    end
  rescue ArgumentError, Distillator::RefreshCycle::RefreshFailed => error
    respond_to do |format|
      format.html { redirect_to website_path(website), alert: error.message }
      format.json { render json: { error: error.message }, status: :conflict }
    end
  end

  # GET /batch_jobs/add_webpages?rdf_uri=
  # GET /batch_jobs/add_webpages.json?rdf_uri=
  def add_webpages
    params[:rdf_uri]
    webpages = Webpage.where(rdf_uri: params[:rdf_uri])
    webpages.each do |webpage|
      AddWebpagesJob.perform_later(webpage.id) # This job calls RefreshWebpageJob on new webpages added.
    end
    respond_to do |format|
      format.html { redirect_to lists_path(seedurl: @seedurl), notice: "Created batch jobs to add webpages from #{ params[:rdf_uri]}" }
      format.json { render json: { message: "Created batch job to add new event webpages" }.to_json }
    end
  end

  # GET /batch_jobs/refresh_webpages?seedurl=
  # Refresh operational webpages of website seedurl (archive-date Event history excluded)
  def refresh_webpages
    website = Website.where(seedurl: params[:seedurl]).first
    # 'Refresh all' is an operational action, not a historical audit.
    webpages = website.webpages.without_old_event_pages
    collections = Distillator::VirtualDocumentScheduling.registered_collections_for(website.id)
    paused_roots = collections.reject(&:scheduled_single_array?).map(&:resource_list_id).to_set
    webpages.each do |wp|
      next if paused_roots.include?(wp.id) || Distillator::VirtualDocumentScheduling.member_for(wp, collections: collections)
      RefreshWebpageJob.perform_later(wp.id)
    end
    redirect_to website_path(website), notice: "Created batch jobs for #{webpages.count} webpages. "
  end

  # GET /batch_jobs/refresh_upcoming_events?seedurl=
  # Refresh only upcoming event
  def refresh_upcoming_events
    website = Website.where(seedurl: params[:seedurl]).first
    webpage_count = refresh_upcoming_events_jobs(params[:seedurl])
    redirect_to website_path(website), notice: "Created batch jobs for #{webpage_count} webpages with upcoming events. "
  end

  ####################


  def check_for_new_webpages_jobs(seedurl, scheduled: false)
    website = Website.find_by(seedurl: seedurl)
    # Stored-page historical maintenance can be initialized without a source
    # inventory. There is then no ResourceList acquisition job to queue.
    return if website&.exclude_past_events? && !website.auto_pair_events? && website.resource_list_language_mode == "all" &&
      website.resource_list_refresh_plan.keys.excluding("__language_mode", "__pairing_mode").empty? &&
      Distillator::TransitionEventInventory.list_pages(website.id).none?
    collections = website ? Distillator::VirtualDocumentScheduling.registered_collections_for(website.id) : []
    if collections.any?
      Distillator::VirtualDocumentScheduling.supported!(website)
    end
    if website&.coordinated_resource_list_refresh?
      stamp = Time.current.floor(6) if scheduled
      active_plan = ResourceLists::DynamicDiscoveryPlan.parse(website: website, raw: website.resource_list_refresh_plan)
      active_plan.pages.each do |page|
        Monitoring::ResourceListRefresh.scheduled(page, at: stamp) if scheduled
      end
      CoordinatedResourceListRefreshJob.perform_later(website.id, stamp&.iso8601(6))
      return
    end
    website_ids = Website.where(seedurl: seedurl).select(:id)
    resource_list_webpages = Distillator::TransitionEventInventory.list_pages(website_ids)
    resource_list_webpages = resource_list_webpages.includes(:website, :discovery_target_website) if scheduled
    # Refresh the statements for each resource_list Webpages
    paused_roots = collections.reject(&:scheduled_single_array?).map(&:resource_list_id).to_set
    resource_list_webpages.each do |wp|
      next if paused_roots.include?(wp.id)
      if scheduled && Monitoring::ResourceListRefresh.target_for(wp).monitorable?
        scheduled_at = Time.current.floor(6)
        Monitoring::ResourceListRefresh.scheduled(wp, at: scheduled_at)
        queue_refresh(wp.id, "resource_list", scheduled_at.iso8601(6))
      else
        queue_refresh(wp.id, "resource_list")
      end
    end
  end

  # Used by refresh_upcoming_events and ExportGraphToDatabus
  def refresh_upcoming_events_jobs(seedurl)
    event_class = RdfsClass.where(name: "Event").first
    start_date = Time.zone.now
    end_date = start_date + 5.years
    webpages = Webpage.includes(:website).where(websites: { seedurl: seedurl }, rdfs_class: event_class, archive_date: [start_date..end_date])
    website = Website.find_by(seedurl: seedurl)
    collections = website ? Distillator::VirtualDocumentScheduling.registered_collections_for(website.id) : []
    Distillator::VirtualDocumentScheduling.supported!(website) if collections.any?
    count = 0
    webpages.each do |wp|
      next if Distillator::VirtualDocumentScheduling.member_for(wp, collections: collections)
      queue_refresh(wp.id)
      count += 1
    end
    # A standalone upcoming-Events action has no separate discovery stage.
    # Normal publication cycles queue the roots via check_for_new_webpages_jobs.
    unless Distillator::Pacing::Context.current&.cycle_id
      collections.select(&:scheduled_single_array?).each do |collection|
        queue_refresh(collection.resource_list_id, "resource_list")
        count += 1
      end
    end
    count
  end

  private

  def queue_refresh(*arguments)
    job = RefreshWebpageJob.perform_later(*arguments)
    if Distillator::Pacing::Context.current&.cycle_id && !job
      raise Distillator::RefreshCycle::RefreshFailed, "Queue did not accept refresh work"
    end
    job
  end
end
