class WebsitesController < ApplicationController
  include FilterableIndex
  include SortableIndex

  FILTER_KEYS = %i[q seed_filter default_language graph_name distillator_mode cohort view validation retry_transition_batch_id].freeze
  DASHBOARD_KEYS = %i[dashboard metrics action_filter transition_website_id site_scope].freeze
  DASHBOARDS = %w[action information].freeze
  INDEX_VIEWS = %w[all preferred].freeze

  before_action :set_website, only: [:run_event_lifecycle, :resume_event_lifecycle, :event_lifecycle_report, :retry_resource_list_dates, :refresh_resource_lists, :retry_resource_list_exclusion, :run_resource_list_test, :resource_list_test, :copy_for_qa, :preview_multilingual_pairing, :check_pairing, :run_strict_pairing, :verify_pairing_date, :review_pairing, :show, :edit, :update, :destroy, :delete_all_statements, :activate_after_review, :activate_anyway, :confirm_cutover, :preference, :business_importance]

  def run_event_lifecycle
    readiness = EventLifecycle::Readiness.call(@website)
    raise EventLifecycle::StoredPageOperation::Invalid, readiness[:errors].join("; ") unless readiness[:ready]
    run = EventLifecycle::StoredPageOperation.start!(website: @website, mode: params[:mode])
    queued = EventLifecycle::Delivery.enqueue!(run)
    redirect_to website_path(@website, anchor: "saved-event-lifecycle"), status: :see_other,
      notice: queued ? "Saved-page #{run.mode.humanize.downcase} queued; no Condenser discovery or Event refresh requested. Wringer may fetch missing or stale HTML." : "Queue unavailable; the saved-page operation can be resumed."
  rescue ActiveRecord::RecordNotUnique
    redirect_to website_path(@website, anchor: "saved-event-lifecycle"), status: :see_other, alert: "A saved-page operation is already active."
  rescue EventLifecycle::StoredPageOperation::Invalid, EventLifecycle::Policy::Invalid => error
    redirect_to website_path(@website, anchor: "saved-event-lifecycle"), status: :see_other, alert: error.message
  end

  def resume_event_lifecycle
    run = @website.event_lifecycle_runs.find(params[:run_id])
    queued = EventLifecycle::Delivery.enqueue!(run, resume: true)
    redirect_to website_path(@website, anchor: "saved-event-lifecycle"), status: :see_other,
      notice: queued ? "Saved-page operation resumed from its recorded cursor." : "No work queued; inspect the operation status."
  end

  def event_lifecycle_report
    run = @website.event_lifecycle_runs.find(params[:run_id])
    response.headers["Cache-Control"] = "no-store"
    respond_to do |format|
      format.json do
        render json: { run: run.attributes.except("inputs"), decisions: run.decisions.order(:id).map(&:attributes) }
      end
      format.csv do
        require "csv"
        body = CSV.generate do |csv|
          csv << %w[event_id url language rdf_uri mode classification reason applied prior_archive_date new_archive_date provider observation_time http_status fingerprint]
          run.decisions.order(:id).find_each do |row|
            fetch = row.evidence.fetch("fetch", {})
            csv << [row.original_webpage_id, row.url, row.language, row.rdf_uri, run.mode, row.outcome, row.reason, row.applied,
              row.prior_archive_date&.iso8601(6), row.new_archive_date&.iso8601(6), fetch["provider"], fetch["source_fetched_at"], fetch["http_status"], fetch["fingerprint"]]
          end
        end
        send_data body, type: "text/csv", filename: "saved-event-lifecycle-#{run.id}.csv", disposition: "attachment"
      end
    end
  end

  # POST /websites/:id/copy_for_qa — creates a disabled, unpublished website.
  def refresh_resource_lists
    return redirect_to edit_website_path(@website), alert: "Enable automatic pairing or past-event handling in Website settings first.", status: :see_other unless
      @website.coordinated_resource_list_refresh?
    CoordinatedResourceListRefreshJob.perform_later(@website.id)
    # Discovery, optional historical exclusion and optional pairing run from
    # this same queue. Operators return to Website status; pairing audits are
    # exception drill-downs, not mandatory approval screens.
    redirect_to website_path(@website, anchor: "resource-list-refresh"),
      notice: "Event discovery queued. Enabled historical exclusion and pairing run automatically; inspect recorded issues only if needed.", status: :see_other
  end

  def retry_resource_list_exclusion
    exclusion = @website.resource_list_exclusions.find(params[:exclusion_id])
    @website.with_lock do
      exclusion.update!(retry_at: Time.current)
      @website.resource_list_date_evidences.where(url: exclusion.url).delete_all
      # Bypass the independent backlog cooldown for this explicitly requested
      # retry; ordinary discovery cannot probe URLs absent from its XML source.
      if exclusion.reason == "past_event"
        page_ids = @website.webpages.event_pages.where(url: exclusion.url).select(:id)
        @website.resource_list_historical_checks.where(webpage_id: page_ids).each do |check|
          check.update!(evidence: check.evidence.to_h.merge("retry_requested_at" => Time.current.iso8601(6)))
        end
      end
    end
    CoordinatedResourceListRefreshJob.perform_later(@website.id)
    redirect_to website_path(@website), notice: "The excluded page will be checked again during refresh.", status: :see_other
  end

  def retry_resource_list_dates
    run = @website.resource_list_refresh_runs.order(id: :desc).first
    url = params[:candidate_url].to_s
    return head :unprocessable_entity unless run&.details&.fetch("held_candidates", {})&.key?(url)
    @website.resource_list_date_evidences.where(url: url).delete_all
    CoordinatedResourceListRefreshJob.perform_later(@website.id)
    redirect_to website_path(@website), notice: "Candidate Dates will be checked again.", status: :see_other
  end

  def copy_for_qa
    unless Rails.env.development? || Rails.env.test? || Distillator::TransitionRuntime.staging?
      return head :forbidden
    end

    begin
      copy = Websites::CreateTestCopy.call(source: @website, seedurl: params[:test_copy_seedurl].presence ||
        Websites::CreateTestCopy.suggest_seedurl(@website.seedurl)).website
      redirect_to website_path(copy), notice: "QA copy created; scheduling and publishing are disabled.", status: :see_other
    rescue Websites::CreateTestCopy::InvalidCopy, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => error
      redirect_to website_path(@website), alert: "Copy failed: #{error.message}", status: :see_other
    end
  end

  # POST /websites/:id/preview_multilingual_pairing — no persistence or event import.
  def preview_multilingual_pairing
    unless Rails.env.development? || Rails.env.test? || Distillator::TransitionRuntime.staging?
      return head :forbidden
    end
    return head :forbidden unless ResourceLists::DanseDanseKeyedPreview.eligible?(@website)

    @pairing_preview = ResourceLists::DanseDanseKeyedPreview.call(website: @website)
    render :preview_multilingual_pairing
  rescue ResourceLists::DanseDanseKeyedPreview::Invalid => error
    redirect_to website_path(@website), alert: "Pairing preview unavailable: #{error.message}", status: :see_other
  end

  # Diagnostic only: never updates Statements or authorizes Event imports.
  def run_resource_list_test
    unless Rails.env.development? || Rails.env.test? || Distillator::TransitionRuntime.staging?
      return head :forbidden
    end
    plan = ResourceLists::DynamicDiscoveryPlan.parse(website: @website, raw: params[:dynamic_lists]) if params.key?(:dynamic_lists)
    run = @website.with_lock do
      ResourceListTestRun.recover_interrupted!(website: @website)
      unless ResourceListTestRun.where(website: @website, status: %w[queued running]).exists?
        ResourceListTestRun.create!(website: @website, status: "queued",
          details: plan ? { request: { dynamic_lists: plan.lists } } : {})
      end
    end
    return redirect_to resource_list_test_website_path(@website),
      alert: "A ResourceList diagnostic is already in progress.", status: :see_other unless run
    ResourceListGroupTestJob.perform_later(run.id)
    redirect_to resource_list_test_website_path(@website), notice: "Read-only ResourceList test queued.",
      status: :see_other
  rescue ResourceLists::DynamicDiscoveryPlan::Invalid => error
    redirect_to resource_list_test_website_path(@website), alert: error.message, status: :see_other
  end

  def resource_list_test
    unless Rails.env.development? || Rails.env.test? || Distillator::TransitionRuntime.staging?
      return head :forbidden
    end
    @resource_list_test_run = ResourceListTestRun.latest_for(@website)
    respond_to do |format|
      format.html
      format.json do
        response.headers["Cache-Control"] = "no-store"
        render json: { run_id: @resource_list_test_run&.id,
          status: @resource_list_test_run&.status || "not_run" }
      end
    end
  end

  # GET /websites/:id/check_pairing — uses saved selected ResourceList caches.
  # Available before and after AddWebpages. No fetching, import or persistence.
  def check_pairing
    unless @website.coordinated_resource_list_refresh? || Rails.env.development? || Rails.env.test? || Distillator::TransitionRuntime.staging?
      return head :forbidden
    end

    @pairing_progress = ResourceLists::PairingWorkflowStatus.new(@website)
    @pairing_refresh_run = @pairing_progress.latest_run
    # The job creates its run after the worker starts. Track the last run ID
    # observed before enqueue so the polling page cannot stop on an old result.
    @pairing_follow_after = Integer(params[:follow_after], exception: false)
    @pairing_follow_after = nil if @pairing_follow_after && @pairing_follow_after.negative?
    @pairing_awaiting_run = @pairing_follow_after && (@pairing_refresh_run&.id || 0) <= @pairing_follow_after
    if request.format.json?
      response.headers["Cache-Control"] = "no-store"
      response.headers["X-Content-Type-Options"] = "nosniff"
      return render json: {
        html: render_to_string(partial: "pairing_progress", formats: [:html],
          locals: { progress: @pairing_progress, website: @website, awaiting_run: @pairing_awaiting_run }),
        finished: !@pairing_awaiting_run && @pairing_progress.finished?
      }
    end
    @pairing_audit = ResourceLists::StoredPairingAudit.call(website: @website)
    @live_pairing_preview = ResourceLists::DiagnosticPairingPreview.call(
      website: @website, run: ResourceListTestRun.latest_for(@website))
    # Titles are display labels from already-saved Event Webpages, not live
    # pairing evidence. The diagnostic URL/URI arrays remain authoritative
    # only for the separate read-only candidate preview.
    @live_pairing_titles = {}
    if @pairing_audit.natural
      @pairing_audit.natural.rows.each do |row|
        %i[en fr].each do |language|
          row.fetch(language, []).each do |item|
            title = item.dig(:metadata, :title)
            @live_pairing_titles[item[:url]] = title if title.present?
          end
        end
      end
    end
    @live_pairing_table = if @live_pairing_preview
      ResourceLists::PairingAuditTable.call(comparison: @live_pairing_preview.comparison,
        query: params[:q], filter: params[:status_filter], page: params[:page])
    end
    @latest_pairing_verification = PairingVerificationRun.latest_for(@website)
    if @latest_pairing_verification
      verification_audit = @pairing_audit
      if (discovery_id = @latest_pairing_verification.details["discovery_run_id"])
        verification_audit = ResourceLists::DiscoveryPairingAudit.call(website: @website,
          run: ResourceListTestRun.find_by(id: discovery_id, website_id: @website.id))
      end
      @pairing_verification_current = ResourceLists::StrictPairingVerification.current?(
        run: @latest_pairing_verification, website: @website, audit: verification_audit) if verification_audit
    end
    @pairing_decisions = PairingReviewDecision.latest_for(@website)
    @pairing_review_statuses = ResourceLists::PairingReviewStatus.call(website: @website,
      audit: @pairing_audit, decisions: @pairing_decisions)
    @pairing_import_manifest = ResourceLists::ReviewedImportManifest.call(website: @website,
      audit: @pairing_audit, decisions: @pairing_decisions, statuses: @pairing_review_statuses)
    @pairing_digest = ResourceLists::PairingReview.inventory_digest(@pairing_audit)
    @pairing_reviewer = session[:pairing_reviewer]
    @pairing_tables = %w[natural keyed observed observed_date].to_h do |mode|
      comparison = @pairing_audit.public_send(mode)
      [mode, comparison && ResourceLists::PairingAuditTable.call(comparison: comparison,
        query: params[:q], filter: params[:status_filter], page: params[:page])]
    end

    if request.format.csv?
      mode = params[:mode].presence_in(%w[natural keyed observed observed_date]) || "natural"
      table = @pairing_tables.fetch(mode)
      return head :unprocessable_entity unless table

      filename = "pairing-#{@website.seedurl.to_s.gsub(/[^a-zA-Z0-9_-]/, "-")}-#{mode}.csv"
      # Excel on Windows can ignore the HTTP charset when opening CSV files directly.
      # Add the UTF-8 BOM only at the download boundary; keep Result#csv standard CSV.
      send_data "\uFEFF#{table.csv}", filename: filename, type: "text/csv; charset=utf-8", disposition: "attachment"
    end
  end

  # The QA button queues the same job used after scheduled ResourceList refresh.
  def run_strict_pairing
    unless Rails.env.development? || Rails.env.test? || Distillator::TransitionRuntime.staging?
      return head :forbidden
    end
    return redirect_to check_pairing_website_path(@website),
      alert: "Select Strict verification in Website settings first.", status: :see_other unless
      @website.strict_pairing_verification?

    if params[:discovery_run_id].present?
      discovery = ResourceListTestRun.find_by(id: params[:discovery_run_id], website_id: @website.id)
      unless ResourceLists::DiscoveryPairingAudit.call(website: @website, run: discovery)
        return redirect_to resource_list_test_website_path(@website),
          alert: "A current, complete bilingual discovery snapshot is required.", status: :see_other
      end
      StrictPairingVerificationJob.perform_later(@website.id, discovery_run_id: discovery.id)
    else
      StrictPairingVerificationJob.perform_later(@website.id)
    end
    redirect_to check_pairing_website_path(@website),
      notice: "Strict bilingual Dates verification queued.", status: :see_other
  end

  # POST /websites/:id/verify_pairing_date — independent, ephemeral DSL
  # evidence. Never calls Statement refresh or persists an extracted date.
  def verify_pairing_date
    unless Rails.env.development? || Rails.env.test? || Distillator::TransitionRuntime.staging?
      return head :forbidden
    end

    @pairing_date_check = ResourceLists::IndependentDateCheck.call(website: @website,
      event_url: params[:event_url], language: params[:language])
    check_pairing
    render :check_pairing
  rescue ResourceLists::IndependentDateCheck::Invalid => error
    redirect_to check_pairing_website_path(@website), alert: "Date verification unavailable: #{error.message}", status: :see_other
  end

  # POST /websites/:id/review_pairing — records reviewer metadata only.
  # It never changes Webpages, statements, ResourceLists or RDF identity.
  def review_pairing
    unless @website.coordinated_resource_list_refresh? || Rails.env.development? || Rails.env.test? || Distillator::TransitionRuntime.staging?
      return head :forbidden
    end

    reviewer = params[:reviewer].to_s.strip
    ResourceLists::PairingReview.call(website: @website,
      en_url: params[:en_url], fr_url: params[:review_action] == "pair" ? params[:fr_url] : nil,
      action: params[:review_action], reviewer: reviewer, note: params[:note],
      expected_digest: params[:inventory_digest])
    if @website.coordinated_resource_list_refresh?
      run = @website.resource_list_refresh_runs.order(id: :desc).first
      CoordinatedResourceListRefreshJob.perform_later(@website.id, nil, run.id) if run&.details&.dig("snapshot")
    end
    session[:pairing_reviewer] = reviewer
    redirect_to check_pairing_website_path(@website), notice: "Pairing review decision saved; RDF identities unchanged.", status: :see_other
  rescue ResourceLists::PairingReview::Invalid, ActiveRecord::RecordInvalid => error
    redirect_to check_pairing_website_path(@website), alert: "Review refused: #{error.message}", status: :see_other
  end

  def test_api
    @websites = Website.all.order(:name)
  end

  # GET /webpages/events.json?seedurl=
  def events
    @events = []
    event_uris = helpers.get_uris params[:seedurl], "Event"
    event_uris.each do |event_uri|
      @events << {rdf_uri: event_uri[:uri] }
    end
    cookies[:seedurl] = params[:seedurl]
  end

  # GET /webpages/places.json?seedurl=
  def places
    @places = []
    place_uris = helpers.get_uris params[:seedurl], "Place"
    place_uris.each do |place_uri|
      @places << {rdf_uri: place_uri[:uri]}
    end
  end

  # GET /websites
  # GET /websites.json
  # Complete operator reconciliation inventory, independent of display filters.
  # No refresh, job enqueue, configuration changes or publication.
  def operational_inventory
    @inventory = Distillator::OperationalWebsiteInventory.call
    response.headers["Cache-Control"] = "no-store"
    respond_to do |format|
      format.html
      format.json { render json: @inventory }
      format.csv do
        require "csv"
        columns = %i[website_id name seedurl operational_status display_category qa_copy_of_id preferred transition_mode
          monitoring_configured client business_importance business_weight lavitrine cohort_keys portfolio_eligible schedule_configuration interval_days clock_utc
          scheduler_eligible last_scheduled_at latest_cycle_id latest_cycle_kind latest_cycle_status latest_cycle_updated_at
          latest_cycle_completed_at latest_cycle_task_counts open_cycle last_successful_import_at delivery_lineage]
        body = CSV.generate do |csv|
          csv << %i[as_of environment calendar_timezone] + columns
          @inventory[:rows].each do |row|
            values = [@inventory[:as_of], @inventory[:environment], @inventory[:calendar_timezone]] + row.values_at(*columns)
            csv << values.map do |value|
              value = value.to_json if value.is_a?(Hash) || value.is_a?(Array)
              value = value.iso8601(6) if value.respond_to?(:iso8601)
              # Prevent spreadsheet formula interpretation of saved text.
              value.is_a?(String) && value.match?(/\A[[:space:]]*[=+@-]/) ? "'#{value}" : value
            end
          end
        end
        send_data body, type: "text/csv", filename: "website-operational-inventory-#{Time.current.strftime('%Y%m%d-%H%M%S')}.csv"
      end
    end
  end

  def index
    return render json: Distillator::FetchCacheStore.lookup_by_term(params[:term]) if wringer_lookup_request?

    html_dashboard = request.format.html? || request.format == Mime::ALL
    requested_rollout_mode = params[:distillator_mode].presence
    requested_cohort = params[:cohort].presence
    requested_view = params[:view].presence
    filter_keys = html_dashboard ? FILTER_KEYS + DASHBOARD_KEYS : FILTER_KEYS
    cleaned = extract_allowed_filters(params, filter_keys)
    cleaned[:distillator_mode] = helpers.normalize_website_rollout_filter(cleaned[:distillator_mode])
    cleaned[:cohort] = helpers.normalize_website_cohort_filter(cleaned[:cohort])
    cleaned[:view] = cleaned[:view].presence_in(INDEX_VIEWS)
    cleaned[:validation] = cleaned[:validation].presence_in(Distillator::WebsiteValidationHistory::FILTERS.keys)
    cleaned[:site_scope] = cleaned[:site_scope].presence_in(OperatorWebsiteScope::KEYS) if html_dashboard

    canonical = cleaned.merge(
      sort: params[:sort],
      direction: params[:direction]
    ).compact.stringify_keys

    raw = params.to_unsafe_h.slice(
      *filter_keys.map(&:to_s),
      "sort",
      "direction"
    ).compact

    normalized_raw = extract_allowed_filters(raw, filter_keys).merge(
      sort: raw["sort"],
      direction: raw["direction"]
    ).compact.stringify_keys
    normalized_raw["distillator_mode"] = helpers.normalize_website_rollout_filter(normalized_raw["distillator_mode"])
    normalized_raw["cohort"] = helpers.normalize_website_cohort_filter(normalized_raw["cohort"])
    normalized_raw["view"] = normalized_raw["view"].presence_in(INDEX_VIEWS)
    normalized_raw["validation"] = normalized_raw["validation"].presence_in(Distillator::WebsiteValidationHistory::FILTERS.keys)
    normalized_raw["site_scope"] = normalized_raw["site_scope"].presence_in(OperatorWebsiteScope::KEYS) if html_dashboard
    normalized_raw.compact!

    invalid_rollout_filter = requested_rollout_mode.present? && cleaned[:distillator_mode].nil?
    invalid_cohort_filter = requested_cohort.present? && cleaned[:cohort].nil?
    invalid_view = requested_view.present? && cleaned[:view].nil?
    invalid_site_scope = html_dashboard && params[:site_scope].present? && cleaned[:site_scope].nil?
    return redirect_to(websites_path(canonical)) if invalid_rollout_filter || invalid_cohort_filter || invalid_view || invalid_site_scope || canonical != normalized_raw

    @filters = cleaned.compact
    configure_dashboard if html_dashboard
    if @filters[:retry_transition_batch_id]
      @retry_transition_batch = Distillator::TransitionBatch.find(@filters[:retry_transition_batch_id])
      @retry_website_ids = @retry_transition_batch.retry_website_ids
      @filters[:view] = "all"
    end
    @default_website_view = html_dashboard ? (cookies.signed[:website_default_view].presence_in(INDEX_VIEWS) || "all") : "all"
    @website_index_view = @filters[:view] || @default_website_view
    # Keep an explicit All override through sorting when Preferred is the default.
    @filters[:view] = @website_index_view if @filters[:view].present? || @default_website_view != "all"
    @site_scope = @filters[:site_scope] || ((@retry_transition_batch || @dashboard_selection_id) ? "inventory" : "active")
    @website_scope = html_dashboard ? OperatorWebsiteScope.relation(@site_scope) : Website.all
    # Cohort and Preferred narrow the dashboard population, not its identity or lifecycle.
    # Rollout chips and activity totals describe this population before text/mode filters.
    if html_dashboard && @filters[:cohort].present?
      cohort_ids = @website_scope.to_a.select { |site| helpers.website_matches_cohort_filter?(site, @filters[:cohort]) }.map(&:id)
      @website_scope = @website_scope.where(id: cohort_ids)
    end
    @preferred_count = @website_scope.where(preferred: true).count
    @website_scope = @website_scope.where(preferred: true) if html_dashboard && @website_index_view == "preferred"

    @current_sort = params[:sort].presence
    @current_direction = params[:direction].presence

    @websites = @website_scope
    @websites = @websites.where(id: @retry_website_ids) if @retry_transition_batch
    @websites = @websites.where(id: @dashboard_selection_id) if @dashboard_selection_id
    @websites = @websites.where(preferred: true) if @website_index_view == "preferred"

    if @filters[:q]
      keyword = website_search_pattern(@filters[:q])
      @websites = @websites.where("LOWER(name) LIKE ? OR LOWER(seedurl) LIKE ?", keyword, keyword)
    end

    if @filters[:seed_filter]
      keyword = website_search_pattern(@filters[:seed_filter])
      @websites = @websites.where("LOWER(seedurl) LIKE ?", keyword)
    end

    if @filters[:default_language]
      @websites = @websites.where(default_language: @filters[:default_language])
    end

    if @filters[:graph_name]
      keyword = "%#{@filters[:graph_name].downcase}%"
      @websites = @websites.where("LOWER(graph_name) LIKE ?", keyword)
    end

    case @filters[:distillator_mode]
    when "unknown"
      @websites = @websites.where(distillator_mode: [nil, ""])
    when "invalid_on_staging"
      @websites = Distillator::TransitionRuntime.staging_invalid_rollout_mode_scope(@websites)
    when nil
      nil
    else
      @websites = @websites.where(distillator_mode: @filters[:distillator_mode])
    end

    if !html_dashboard && @filters[:cohort].present?
      @websites = @websites.to_a.select { |website| helpers.website_matches_cohort_filter?(website, @filters[:cohort]) }
    end

    transition_sites = html_dashboard && !@retry_transition_batch && !@dashboard_selection_id ? Health::PortfolioScope.select(@websites.to_a) : @websites
    @transition_eligible_ids = Distillator::EventSiteSelection.eligible_ids(transition_sites)
    website_rows = @websites.to_a
    if html_dashboard || @filters[:validation] || params[:inventory_freshness] == "true"
      @inventory_data_as_of = Time.current
      inventories = Distillator::WebsiteInventoryFreshness.for_websites(website_rows.map(&:id), as_of: @inventory_data_as_of, diagnostics: html_dashboard)
      @inventory_freshness = inventories if html_dashboard || params[:inventory_freshness] == "true"
    end
    if html_dashboard || @filters[:validation]
      @validation_summaries = Distillator::WebsiteValidationHistory.for_websites(website_rows, inventories: inventories)
      if @filters[:validation]
        @websites = website_rows.select do |site|
          summary = @validation_summaries.fetch(site.id)
          (@transition_eligible_ids.include?(site.id) || summary.last_validation || summary.last_pass || summary.attention || summary.cutover) && summary.matches?(@filters[:validation])
        end
        @transition_eligible_ids &= @websites.map(&:id)
      end
    end
    @rollout_counts = @website_scope.group(:distillator_mode).count

    # Dashboard attention and activity summarize operational Statements, not
    # archived Event history; JSON totals retain their prior inventory meaning.
    dashboard_statements = Statement.joins(webpage: :website)
    dashboard_statements = dashboard_statements.where(webpages: { website_id: @website_scope.select(:id) }) if html_dashboard
    dashboard_statements = dashboard_statements.where.not(webpage_id: Webpage.old_event_pages.select(:id)) if html_dashboard
    @total_statements = html_dashboard ? dashboard_statements.count : Statement.count

    @statements_grouped = dashboard_statements.group(:seedurl).count
    @statements_refreshed_24hr = dashboard_statements.where(cache_refreshed: [(Time.zone.now - 24.hours)..(Time.zone.now)]).group(:seedurl).count
    @statements_updated_24hr = dashboard_statements.where(cache_changed: [(Time.zone.now - 24.hours)..(Time.zone.now)]).group(:seedurl).count
    website_ids = Array(@websites).map(&:id)
    if html_dashboard
      @recent_error_cache_count = Statement.where(webpage_id: Webpage.where(website_id: @website_scope.select(:id)).select(:id)).where("cache LIKE ?", "%error%")
        .where(cache_refreshed: 24.hours.ago..Time.current).count
      @missed_event_counts = MonitoringIssue.open_issues.where(kind: "possible_missed_event",
        seedurl: Website.where(id: website_ids).select(:seedurl)).group(:seedurl).count
    end
    @webpage_summaries = Distillator::WebsiteWebpageSummary.for_websites(website_ids)
    if html_dashboard
      @active_event_page_counts = Webpage.event_pages.active.where(website_id: website_ids).group(:website_id).count
      @active_publishable_event_page_counts = Webpage.event_pages.active.publishable.where(website_id: website_ids).group(:website_id).count
    end
    @flags = dashboard_statements.where(status: ["problem"], selected_individual: true, webpages: { rdfs_class_id: 1 }).group(:seedurl).count
    @updated = dashboard_statements.where(status: "updated", selected_individual: true, webpages: { rdfs_class_id: 1 }).group(:seedurl).count

    if computed_sort?
      @websites = sort_in_memory(@websites)
    elsif @websites.is_a?(Array)
      @websites = @websites.sort_by { |website| [website.public_send(sort_column).to_s.downcase, website.id] }
      @websites.reverse! if sort_direction == "desc"
    else
      @websites = @websites.order(sort_column => sort_direction.to_sym).order(id: :asc)
    end

    if html_dashboard
      @dashboard_deliveries = Health::DeliveryExpectation.for_websites(@websites.to_a)
      @dashboard_refreshes = Health::RefreshObservation.for_websites(@websites.to_a)
      @dashboard_running = Distillator::WebsiteActionSummary.running_for(website_ids)
      if @dashboard == "action"
        prepare_action_dashboard
      else
        @website_rendered_fetch = Distillator::WebsiteRenderedFetchSummary.for_websites(website_ids)
      end
    end
  end

  def preference
    value = params.require(:preferred)
    return head :bad_request unless [true, false, "0", "1", "true", "false"].include?(value)

    # A display preference must not run scheduling, rollout or monitorable callbacks.
    @website.update_columns(preferred: Distillator::BooleanParam.parse(value))
    redirect_to safe_return_to_param || websites_path, status: :see_other
  end

  # A ranking edit is not a Website configuration or rollout operation.
  # Only the dedicated column changes; no schedule, monitoring, or mode callbacks.
  def business_importance
    value = params[:business_importance]
    return head :unprocessable_entity unless value.to_s.match?(/\A(?:0|[1-9][0-9]?)\z/)
    @website.update_columns(business_importance: value.to_i)
    redirect_to edit_website_path(@website, anchor: "website-business-importance"), status: :see_other,
      notice: "Business importance saved."
  end

  def website_search_pattern(value)
    pattern = Website.sanitize_sql_like(value.downcase).gsub("*", "%")
    value.include?("*") ? pattern : "%#{pattern}%"
  end
  private :website_search_pattern

  def default_view
    value = params.require(:view)
    return head :bad_request unless INDEX_VIEWS.include?(value)

    cookies.permanent.signed[:website_default_view] = { value: value, httponly: true, same_site: :lax, secure: request.ssl? }
    preserved = extract_allowed_filters(params, FILTER_KEYS + DASHBOARD_KEYS).merge(sort: params[:sort], direction: params[:direction])
    redirect_to websites_path(preserved.merge(view: value).compact), status: :see_other
  end

  def default_dashboard
    value = params.require(:dashboard)
    return head :bad_request unless DASHBOARDS.include?(value)

    cookies.permanent.signed[:website_default_dashboard] = { value: value, httponly: true, same_site: :lax, secure: request.ssl? }
    preserved = extract_allowed_filters(params, FILTER_KEYS + DASHBOARD_KEYS).merge(sort: params[:sort], direction: params[:direction])
    redirect_to websites_path(preserved.compact), status: :see_other
  end

  # GET /websites/1
  # GET /websites/1.json
  def show
    @event_lifecycle_readiness = EventLifecycle::Readiness.call(@website)
    @event_lifecycle_run = @website.event_lifecycle_runs.where(kind: "stored_pages").order(id: :desc).first
    @resource_list_workflow_status = ResourceLists::WebsiteStatus.new(@website) if @website.coordinated_resource_list_refresh?
    cookies[:seedurl] = @website.seedurl
    return unless request.format.html?

    @health_assessment = Health::Assessment.routine(website: @website)
    @archived_event_webpages_count = @website.webpages.old_event_pages.count
    @validation_summary = website_validation_summary if @website.distillator_mode == "active"
    @migration_baselines = Distillator::MigrationBaseline.where(website: @website).latest_first.includes(:validation_run).to_a
    @validation_workflows = Distillator::WebsiteValidationHistory.workflows([@website.id]).to_a
    @validation_profile = params[:validation_profile].presence_in(%w[all light thorough audit])
    @site_check_passes = Distillator::WebsiteValidationHistory.site_check_passes([@website]).select do |pass|
      @validation_profile.in?([nil, "all", pass.profile])
    end
    if @validation_profile && @validation_profile != "all"
      @validation_workflows.select! do |item|
        (item.batch.audit? ? "audit" : item.batch.check_profile) == @validation_profile
      end
    end
    runs = @validation_workflows.flat_map { |item| [item.pre_run_id, item.post_run_id] }.compact
    @validation_page_counts = Distillator::TransitionEvidence.where(transition_run_id: runs, check_kind: "statement_delta")
      .latest_first.pluck(:transition_run_id, Arel.sql("details ->> 'compared_webpage_count'"))
      .each_with_object({}) { |(id, count), out| out[id] ||= count }
  end

  # GET /websites/new
  def new
    @website = Website.new
  end

  # GET /websites/1/edit
  def edit
  end

  # POST /websites
  # POST /websites.json
  def create
    @website = Website.new

    respond_to do |format|
      result = Distillator::RolloutTransition.call(
        website: @website,
        to_mode: website_params[:distillator_mode],
        actor: rollout_actor,
        reason: params[:reason],
        attributes: website_params.to_h
      )

      if result.success?
        format.html { redirect_to @website, notice: 'Website was successfully created.' }
        format.json { render :show, status: :created, location: @website }
      else
        flash.now[:alert] = result.errors.join(", ") if result.errors.any?
        format.html { render :new }
        format.json { render json: @website.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /websites/1
  # PATCH/PUT /websites/1.json
  def update
    # Save configures future operations. Discovery, pairing and historical
    # execution are explicit actions or authorized scheduled work.
    result = Distillator::RolloutTransition.call(
      website: @website,
      to_mode: website_params[:distillator_mode],
      actor: rollout_actor,
      reason: params[:reason],
      attributes: website_params.to_h
    )

    respond_to do |format|
      if result.success?
        flash_notice = ["Website was successfully updated."]
        flash_notice << "Warnings: #{result.warnings.join(', ')}" if result.warnings.any?
        format.html { redirect_to @website, notice: flash_notice.join(" ") }
        format.json { render :show, status: :ok, location: @website }
      else
        flash.now[:alert] = result.errors.join(", ") if result.errors.any?
        format.html { render :edit }
        format.json { render json: @website.errors, status: :unprocessable_entity }
      end
    end
  end

  def activate_after_review
    result = Distillator::RolloutTransition.call(
      website: @website,
      to_mode: "active",
      actor: rollout_actor,
      reason: params[:reason],
      review: true
    )

    if result.success?
      redirect_to @website, notice: "Website activated after review. Reason recorded."
    else
      redirect_to @website, alert: result.errors.join(", ")
    end
  end

  def activate_anyway
    result = Distillator::RolloutTransition.call(
      website: @website,
      to_mode: "active",
      actor: rollout_actor,
      reason: params[:reason],
      override: true
    )

    if result.success?
      redirect_to @website, notice: "Website activated. Override recorded."
    else
      redirect_to @website, alert: result.errors.join(", ")
    end
  end

  def confirm_cutover
    if @website.distillator_mode != "active"
      return redirect_to website_path(@website, anchor: "active-operation"), status: :see_other,
        alert: "This website must be Active before you can confirm migration."
    end

    @website.with_lock do
      validation = website_validation_summary
      if validation.cutover
        redirect_to website_path(@website, anchor: "active-operation"), status: :see_other, notice: "Migration is already recorded."
      elsif validation.confirmable_cutover?
        fields = params.permit(:completed_at, :operator, :evidence)
        Distillator::VerifiedCutover.confirm!(website: @website,
          completed_at: Time.zone.iso8601(fields[:completed_at].to_s), actor: fields[:operator].to_s.strip,
          evidence: fields[:evidence].to_s.strip)
        redirect_to website_path(@website, anchor: "active-operation"), status: :see_other, notice: "Migration confirmed."
      else
        redirect_to website_path(@website, anchor: "active-operation"), status: :see_other,
          alert: "A passing Thorough check is required before you can confirm migration."
      end
    end
  rescue ArgumentError => error
    message = error.message == "invalid date" ? "Enter the date and time of the Artsdata handoff." : error.message
    redirect_to website_path(@website, anchor: "active-operation"), status: :see_other, alert: message
  end

  # DELETE /websites/1
  # DELETE /websites/1.json
  def destroy
    @website.destroy
    cookies.delete :seedurl
    respond_to do |format|
      format.html { redirect_to websites_url, notice: 'Website was successfully destroyed.' }
      format.json { head :no_content }
    end
  end

  def delete_all_statements
    @statements = Statement.joins(webpage: :website).where(webpages: { website: @website})
    @statements.destroy_all
    respond_to do |format|
      format.html { redirect_to websites_url, notice: 'ALL website statements were successfully destroyed.' }
      format.json { head :no_content }
    end
  end

  def delete_all_webpages
    @webpages = Webpage.where(website_id: params[:id]) 
    @webpages.destroy_all
    respond_to do |format|
      format.html { redirect_to websites_url, notice: 'ALL webpages were successfully destroyed.' }
      format.json { head :no_content }
    end
  end

  def delete_all_event_webpages
    @webpages = Webpage.where(website_id: params[:id], rdfs_class_id: RdfsClass.where(name: "Event"))
    @webpages.destroy_all
    respond_to do |format|
      format.html { redirect_to websites_url, notice: 'ALL webpages were successfully destroyed.' }
      format.json { head :no_content }
    end
  end

  private

  # Use callbacks to share common setup or constraints between actions.
  def set_website
    @website = Website.find(params[:id])
  end

  # Never trust parameters from the scary internet, only allow the white list through.
  def website_params
    params.require(:website).permit(:name, :seedurl, :graph_name, :default_language, :schedule_every_days, :schedule_time, :last_refresh, :distillator_mode, :pairing_verification_mode, :monitorable, :operational_status, :resource_list_refresh_plan, :auto_pair_events, :exclude_past_events, :resource_list_language_mode, :resource_list_pairing_mode, :fetch_pacing_mode, :fetch_pacing_min_delay_ms, :province, :city)
  end

  def configure_dashboard
    default = cookies.signed[:website_default_dashboard].presence_in(DASHBOARDS) || "information"
    @dashboard = @filters[:dashboard].presence_in(DASHBOARDS) || default
    @filters[:dashboard] = @dashboard if @filters.key?(:dashboard) || default == "action"
    @filters.delete(:metrics) unless @filters[:metrics] == "full"
    @filters.delete(:action_filter) unless Distillator::WebsiteActionSummary::FILTERS.key?(@filters[:action_filter])
    @dashboard_selection_id = @filters[:transition_website_id].to_i if !@filters[:retry_transition_batch_id] &&
      @filters[:transition_website_id].to_s.match?(/\A[1-9][0-9]{0,17}\z/)
    @filters.delete(:transition_website_id) unless @dashboard_selection_id
  end

  def prepare_action_dashboard
    @dashboard_actions = Distillator::WebsiteActionSummary.for_websites(@websites.to_a,
      inventories: @inventory_freshness, validations: @validation_summaries, eligible_ids: @transition_eligible_ids,
      running: @dashboard_running, deliveries: @dashboard_deliveries, refreshes: @dashboard_refreshes)
    @action_filter = @filters[:action_filter] unless @retry_transition_batch || @dashboard_selection_id
    @action_filter ||= "all"
    @primary_actions = @dashboard_actions.transform_values do |actions|
      match = actions.find { |action| action.matches?(@action_filter) }
      actions.first.takes_precedence? ? actions.first : match if match
    end
    @websites = @websites.select { |site| @primary_actions[site.id] } if @action_filter != "all"
    @transition_eligible_ids &= @websites.map(&:id)
    # Workflow progress and migration opportunities are not SLA incidents.
    # A single intervention group preserves cross-class ordering across P0–P2.
    @action_rows = @websites.each_with_index.sort_by do |site, index|
      action = @primary_actions[site.id]
      if action && action.priority.in?(%i[p0 p1 p2])
        [0, *Health::OperationalOrder.priority_key(action.rank,
          client: site.business_client?, importance: site.business_importance), index]
      else
        [1, action&.rank || 5, index]
      end
    end.map(&:first)
    @action_groups = @action_rows.group_by do |site|
      priority = @primary_actions[site.id]&.priority
      priority.in?(%i[p0 p1 p2]) ? :intervention : priority || :"no-action"
    end
  end

  def sort_column
    allowed_columns = %w[
      name seedurl default_language schedule_every_days
      schedule_time last_refresh graph_name
      webpages_count event_pages_count publishable_event_percentage statements_count refreshed_24h updated_24h
    ]
    normalized_sort_param(params[:sort], allowed: allowed_columns, default: "name")
  end

  def sort_direction
    normalized_direction_param(params[:direction], default: "asc")
  end

  def computed_sort?
    %w[webpages_count event_pages_count publishable_event_percentage statements_count refreshed_24h updated_24h].include?(sort_column)
  end

  def sort_in_memory(relation)
    direction = sort_direction == "desc" ? -1 : 1
    column = sort_column

    relation.to_a.sort_by do |website|
      pages = @webpage_summaries.fetch(website.id) { Distillator::WebsiteWebpageSummary.empty_summary }
      value =
        case column
        when "webpages_count"
          pages[:total]
        when "event_pages_count"
          @active_event_page_counts&.fetch(website.id, 0) || pages[:by_class].fetch("Event")
        when "publishable_event_percentage"
          pages[:publishable_event_resource_percentage]
        when "statements_count"
          @statements_grouped[website.seedurl] || 0
        when "refreshed_24h"
          @statements_refreshed_24hr[website.seedurl] || 0
        when "updated_24h"
          @statements_updated_24hr[website.seedurl] || 0
        else
          0
        end

      value.nil? ? [1, 0, website.id] : [0, direction * value, website.id]
    end
  end

  def wringer_lookup_request?
    params[:term].present? && request.format.json?
  end

  def wring_invalid_response
    case params[:format].to_s
    when "html"
      redirect_to websites_path, notice: "INVALID params for wringing."
    else
      head :no_content
    end
  end

  def website_validation_summary
    inventories = Distillator::WebsiteInventoryFreshness.for_websites([@website.id])
    Distillator::WebsiteValidationHistory.for_websites([@website], inventories: inventories).fetch(@website.id)
  end

  def rollout_actor
    request.remote_ip.presence || "unknown"
  end
end
