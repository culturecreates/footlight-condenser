class WebpagesController < ApplicationController
  include HarmonizedIndexParams

  skip_before_action :verify_authenticity_token
  before_action :set_webpage, only: [:show, :edit, :update, :destroy]
  before_action :set_return_to, only: [:show, :new, :edit]

  # GET /webpages
  # GET /webpages.json
  def index
    @seedurl, website = normalized_seedurl_website
    @current_website = website
    cookies[:seedurl] = @seedurl if @seedurl.present?

    index_params = harmonized_index_params(
      allowed_filters: Webpages::IndexQuery::FILTER_KEYS,
      allowed_sorts: Webpages::IndexQuery::SORT_COLUMNS.keys,
      default_sort: Webpages::IndexQuery::DEFAULT_SORT,
      default_direction: Webpages::IndexQuery::DEFAULT_DIRECTION,
      default_per_page: Webpages::IndexQuery::DEFAULT_PER_PAGE,
      max_per_page: Webpages::IndexQuery::MAX_PER_PAGE
    )
    index_params = index_params.merge(
      filters: normalized_webpages_filters(index_params[:filters], website: website),
      page: 1,
      per_page: Webpages::IndexQuery::DEFAULT_PER_PAGE
    )

    canonical = harmonized_index_canonical_params(
      index_params,
      default_sort: Webpages::IndexQuery::DEFAULT_SORT,
      default_direction: Webpages::IndexQuery::DEFAULT_DIRECTION,
      default_per_page: Webpages::IndexQuery::DEFAULT_PER_PAGE,
      preserve: @seedurl.present? ? { seedurl: @seedurl } : {}
    )
    canonical.except!("website_id")

    raw = harmonized_index_raw_params(
      allowed_filters: Webpages::IndexQuery::FILTER_KEYS,
      preserve: %w[seedurl sort direction page per_page]
    )
    raw.except!("website_id")

    return redirect_to(webpages_path(canonical)) if canonical != raw

    @filters = index_params[:filters]
    # Default only the HTML operator view. JSON clients and explicit archive
    # drilldowns retain their existing complete-inventory semantics.
    if request.format.html?
      @filters[:event_state] ||= @filters[:archive_state].to_s == "archived" ? "all" : "active"
    end

    @sort = index_params[:sort]
    @direction = index_params[:direction]

    query_filters = @filters
    if request.format.html? && website.nil? && @filters[:website_id].blank?
      query_filters = @filters.merge(operational_only: true)
    end
    filtered_scope = Webpages::IndexQuery.scope(website: website, filters: query_filters)

    @webpages = Webpages::IndexQuery.call(
      website: website,
      filters: query_filters,
      sort: @sort,
      direction: @direction,
      page: nil,
      per_page: nil,
      paginate: false
    )

    @sortable_filters = @filters.except(:website_id)
    @sortable_filters[:seedurl] = @seedurl if @seedurl.present?
    @return_to = request.fullpath

    @total_webpages_count = request.format.html? && website.nil? ? Webpage.where(website_id: OperatorWebsiteScope.active_ids).count : Webpage.count
    @website_webpages_total_count = website.present? ? website.webpages.count : nil
    @filtered_webpages_count = filtered_scope.count
    @visible_webpages_count = @webpages.length

    @webpage_summary = nil
    if website.present?
      @webpage_summary = Distillator::WebsiteWebpageSummary.for_websites(
        [website.id], exclude_old_events: request.format.html?
      )[website.id]
    end

    @publisher_source_urls = Webpages::PublisherUrl.for_pages(@webpages) if request.format.html?
    @webpage_cache_link_rows = @webpages.each_with_object({}) do |webpage, rows|
      rows[webpage.id] = helpers.webpage_cache_links(webpage)
    end

    @show_distillator_cache_column = false
    @webpage_table_headers = HarmonizedTableHeaders.webpages(
      show_distillator_cache_column: @show_distillator_cache_column
    )

    @operation_evidence = Distillator::WebpageOperationEvidence.for_pages(@webpages) if request.format.html?

    publishable_ids = Webpage.publishable.where(id: @webpages.map(&:id)).pluck(:id).to_set
    @publishable = @webpages.each_with_object({}) do |webpage, values|
      values[webpage.id] = publishable_ids.include?(webpage.id) ? "Yes" : "No"
    end
  end

  # GET /webpages/1
  # GET /webpages/1.json
  def show
    return unless request.format.html?

    @health_assessment = Health::Assessment.routine(website: @webpage.website, webpage: @webpage) if @webpage.rdfs_class.name == "Event"
    is_list = @webpage.rdfs_class&.name == "ResourceList"
    @operation_evidence = Distillator::WebpageOperationEvidence.for_pages([@webpage], discovery_only: is_list, details: true).fetch(@webpage.id)
    return unless is_list

    target = @webpage.discovery_target_website_id || @webpage.website_id
    inventory = Distillator::WebsiteInventoryFreshness.for_websites([target], diagnostics: true).fetch(target)
    @list_readiness = inventory.fetch(:lists).find { |list| list[:webpage_id] == @webpage.id }
    website = @webpage.discovery_target_website || @webpage.website
    validation = Distillator::WebsiteValidationHistory.for_websites([website], inventories: { target => inventory }).fetch(target)
    @list_validation = Distillator::ResourceListReadiness.validation(validation, inventory, list: @list_readiness)
  end

  # GET /webpages/new
  def new
    @webpage = Webpage.new
    @rdfs_classes = RdfsClass.all
    @jsonld_outputs = JsonldOutput.all
  end

  # GET /webpages/1/edit
  def edit
    @rdfs_classes = RdfsClass.all
    @jsonld_outputs = JsonldOutput.all
  end

  # POST /webpages
  # POST /webpages.json
  def create
    @webpage = Webpage.new(webpage_params)
   
    respond_to do |format|
      if @webpage.save
        format.html { redirect_to(safe_return_to_param || @webpage, notice: "Webpage was successfully created.") }
        format.json { render :show, status: :created, location: @webpage }
      else
        @rdfs_classes = RdfsClass.all
        @jsonld_outputs = JsonldOutput.all
        @return_to = fallback_collection_return_path
        format.html { render :new }
        format.json { render json: @webpage.errors, status: :unprocessable_entity }
      end
    end
  end

  # POST /webpages/create_api.json
  def create_api
    p = webpage_api_params
    url = p["url"]
    rdf_uri = p["rdf_uri"]
    language = p["language"]

    rdfs_class = RdfsClass.where(name: p["rdfs_class"]).first
    rdfs_class_id = rdfs_class.id if rdfs_class.present?
    website = Website.where(seedurl: p["seedurl"]).first
    website_id = website.id if website.present?

    @webpage = Webpage.new(url: url, rdfs_class_id: rdfs_class_id, rdf_uri: rdf_uri, language: language, website_id: website_id)
    if @webpage.save
      render :show_api, status: :created, location: @webpage
    else
      render json: @webpage.errors, status: :unprocessable_entity
    end
  end

  # PATCH/PUT /webpages/1
  # PATCH/PUT /webpages/1.json
  def update   # Set jsonld_output_id to nil if the parameter is not present or is empty
    if params[:webpage][:jsonld_output_id].blank?
      params[:webpage][:jsonld_output_id] = nil
    end
    respond_to do |format|
      if @webpage.with_lock { @webpage.update(webpage_params) }
        format.html { redirect_to(safe_return_to_param || @webpage, notice: "Webpage was successfully updated.") }
        format.json { render :show, status: :ok, location: @webpage }
      else
        @rdfs_classes = RdfsClass.all
        @jsonld_outputs = JsonldOutput.all
        @return_to = safe_return_to_param || fallback_collection_return_path(@webpage.website)
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @webpage.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /webpages/1
  # DELETE /webpages/1.json
  def destroy
    redirect_path = safe_return_to_param || fallback_collection_return_path(@webpage.website)
    @webpage.destroy
    respond_to do |format|
      format.html { redirect_to redirect_path, notice: "Webpage was successfully destroyed." }
      format.json { head :no_content }
    end
  end

  private

  # Use callbacks to share common setup or constraints between actions.
  def set_webpage
    @webpage = Webpage.find(params[:id])
  end

  # Never trust parameters from the scary internet, only allow the white list through.
  def webpage_params
    params.require(:webpage).permit(:url, :language, :rdf_uri, :rdfs_class_id, :jsonld_output_id, :website_id, :archive_date, :discovery_target_website_id)
  end

  def webpage_api_params
    params.require(:webpage).permit(:url, :language, :rdf_uri, :rdfs_class, :seedurl)
  end

  def normalized_webpages_filters(filters, website:)
    Webpages::IndexQuery.normalize_filters(
      filters: filters,
      website: website
    )
  end

  def set_return_to
    @return_to = safe_return_to_param || fallback_collection_return_path(@webpage&.website)
  end

  def fallback_collection_return_path(website = nil)
    seedurl = params[:seedurl].presence || website&.seedurl.presence || cookies[:seedurl].presence
    webpages_path({ seedurl: seedurl, scope: params[:scope].presence }.compact_blank)
  end

  def normalized_seedurl_website
    return website_id_pair if params[:website_id].present?

    seedurl =
      if params.key?(:seedurl)
        params[:seedurl].presence
      else
        cookies[:seedurl].presence
      end
    return [seedurl, nil] if seedurl == "all"
    return [nil, nil] if seedurl.blank?

    website = Website.find_by(seedurl: seedurl)
    website.present? ? [seedurl, website] : [nil, nil]
  end

  def website_id_pair
    website = Website.find_by(id: params[:website_id])
    return [nil, nil] unless website.present?

    [website.seedurl, website]
  end

end
