class SourcesController < ApplicationController
  include HarmonizedIndexParams

  COMMON_EVENT_PROPERTY_IDS = [1, 3, 4, 5, 12, 13, 14, 52, 54, 55, 67, 75, 96, 97, 119, 130, 136].freeze

  before_action :set_source, only: [:show, :edit, :update, :destroy]
  skip_before_action :verify_authenticity_token
  before_action :set_draft_test_referrer_policy, only: [:edit, :update]

  # GET /sources
  # GET /sources.json
  def index
    @seedurl = params[:seedurl].presence || cookies[:seedurl].presence
    @website = find_source_index_website(@seedurl)
    return render_missing_sources_website(@seedurl) if @seedurl.present? && @seedurl != "all" && @website.nil?

    cookies[:seedurl] = @seedurl if @website.present?
    @website_id = @website&.id
    website_view = @website.present? && request.format.html?
    browse_keys = Sources::IndexQuery::FILTER_KEYS.map(&:to_s) + %w[sort direction page per_page]
    if website_view && (params.keys & browse_keys).empty?
      return redirect_to sources_path(Sources::IndexQuery::WEBSITE_DEFAULTS.merge(seedurl: @seedurl))
    end
    default_per_page = website_view ? Sources::IndexQuery::WEBSITE_DEFAULTS[:per_page] : Sources::IndexQuery::DEFAULT_PER_PAGE

    index_params = harmonized_index_params(
      allowed_filters: Sources::IndexQuery::FILTER_KEYS,
      allowed_sorts: Sources::IndexQuery::SORT_COLUMNS.keys,
      default_sort: Sources::IndexQuery::DEFAULT_SORT,
      default_direction: Sources::IndexQuery::DEFAULT_DIRECTION,
      default_per_page: default_per_page,
      max_per_page: Sources::IndexQuery::MAX_PER_PAGE
    )

    canonical = harmonized_index_canonical_params(
      index_params,
      default_sort: Sources::IndexQuery::DEFAULT_SORT,
      default_direction: Sources::IndexQuery::DEFAULT_DIRECTION,
      default_per_page: default_per_page,
      preserve: @seedurl.present? ? { seedurl: @seedurl } : {}
    )
    # Keep the page size explicit so clearing every filter remains an intentional
    # unfiltered view rather than redirecting back into the website defaults.
    canonical["per_page"] = index_params[:per_page].to_s if website_view
    raw = harmonized_index_raw_params(
      allowed_filters: Sources::IndexQuery::FILTER_KEYS,
      preserve: %w[seedurl sort direction page per_page]
    )
    return redirect_to(sources_path(canonical)) if canonical != raw

    @filters = index_params[:filters]
    query_filters = @filters.merge(website_id: @website.id) if @website.present?
    query_filters ||= @filters
    if !request.format.json? && @website.nil? && query_filters[:website_id].blank?
      query_filters = query_filters.merge(website_id: OperatorWebsiteScope.active_ids)
    end
    @sort = index_params[:sort]
    @direction = index_params[:direction]
    @pagination = {
      page: index_params[:page],
      per_page: index_params[:per_page]
    }
    @sources = Sources::IndexQuery.call(
      filters: query_filters,
      sort: @sort,
      direction: @direction,
      page: @pagination[:page],
      per_page: @pagination[:per_page]
    )
    @sortable_filters = @filters.merge(per_page: @pagination[:per_page])
    @source_table_headers = HarmonizedTableHeaders.sources
    @source_quick_filters = source_index_quick_filters
    @rdfs_classes = RdfsClass.all
  end


  # GET /sources/website?id=
  def website
    @sources = Source.where(website_id: params[:id])
    @website = Website.where(id: params[:id]).first
  end

  # GET /sources/1
  # GET /sources/1.json
  def show 
  end


  # GET /sources/new[?rdfs_class_id=]
  def new
    @source = Source.new
    set_form_options
  end

  # GET /sources/1/edit
  def edit
    return unless load_comparison_pages
    set_form_options
  end

  # POST /sources
  # POST /sources.json
  # manually create sources for all websites using:
  #   > website_hash = Website.all.map {|w| {website_id: w.id}}
  #   > Source.create(website_hash) {|s| s.algorithm_value = ''; s.selected = true; s.property_id=XX; s.render_js = false ; s.language = ''}
  def create
    @source = Source.new(source_params)

    respond_to do |format|
      if @source.save
        format.html { redirect_to @source, notice: 'Source was successfully created.' }
        format.json { render :show, status: :created, location: @source }
      else
        format.html do
          set_form_options
          render :new, status: :unprocessable_entity
        end
        format.json { render json: @source.errors, status: :unprocessable_entity }
      end
    end
  end

  ## 
  # Copy all sources from another website
  # POST /sources/copy?from_website_id=&to_website_id=
  def copy
    # Get all sources from website
    website = Website.find(params[:to_website_id])
    sources = Source.where(website: params[:from_website_id])
    sources.each do |source|
      new_source = website.sources.new
      if new_source.update(source.attributes.except("id","website_id","created_at","updated_at"))
        Rails.logger.debug "Created new_source #{new_source.property_id}"
        next
      else
        Rails.logger.debug "failed to update source.inspect "
      end
    end
    redirect_to sources_url, notice: 'Sources added.' 
  end

  # PATCH/PUT /sources/1
  # PATCH/PUT /sources/1.json
  def update
    respond_to do |format|
      if @source.update(source_params)
        format.html do
          destination = @source
          if params[:after_save] == "statements"
            destination = helpers.source_validation_statements_path(@source) || @source
          elsif params[:after_save] == "cached_test" && (Rails.env.test? || (Rails.env.development? && request.local?))
            sample = SourceTests::CachedRun.sample_scope(@source).find_by(id: params[:webpage_id]) if params[:webpage_id].present?
            destination = source_cached_test_path(@source, webpage_id: sample&.id)
          end
          redirect_to destination, notice: 'Source was successfully updated.'
        end
        format.json { render :show, status: :ok, location: @source }
      else
        format.html do
          load_comparison_pages(strict: false)
          set_form_options
          render :edit, status: :unprocessable_entity
        end
        format.json { render json: @source.errors, status: :unprocessable_entity }
      end
    end
  end


  # DELETE /sources/1
  # DELETE /sources/1.json
  # Manually delete on Heroku using:
  #    > Source.where(algorithm_value: ' ', created_at: [Time.now - 1.hour..Time.now + 10.years]).delete_all
  def destroy
    @source.destroy
    respond_to do |format|
      format.html { redirect_to sources_url, notice: 'Source was successfully destroyed.' }
      format.json { head :no_content }
    end
  end

  private

  def load_comparison_pages(strict: true)
    @comparison_pages = []
    @representative_samples = {}
    auto = params[:representative_samples] == "1"
    return true unless auto || params.key?(:comparison_webpage_ids)
    unless Rails.env.test? || (Rails.env.development? && request.local?)
      head :not_found if strict
      return !strict
    end

    original = strict ? @source : Source.find(@source.id)
    if auto
      samples = SourceTests::RepresentativeSamples.call(original)
      @representative_samples = samples.index_by(&:webpage_id)
      ids = samples.map { |sample| sample.webpage_id.to_s }
      pages = SourceTests::RepresentativeSamples.current_scope(original).where(id: ids).index_by { |page| page.id.to_s }
      @comparison_pages = ids.filter_map { |id| pages[id] }
      return true
    end
    ids = params[:comparison_webpage_ids]
    unless ids.is_a?(Array) && ids.size.between?(2, 5) && ids.all? { |id| id.is_a?(String) && id.match?(/\A[1-9][0-9]*\z/) } && ids.uniq.size == ids.size
      render plain: "Choose two to five distinct webpages of the same Source.", status: :unprocessable_entity if strict
      return !strict
    end
    pages = SourceTests::CachedRun.sample_scope(original).where(id: original.statements.select(:webpage_id)).where(id: ids).index_by { |page| page.id.to_s }
    unless ids.all? { |id| pages.key?(id) }
      render plain: "All comparison webpages must be compatible saved Statements of this Source.", status: :unprocessable_entity if strict
      return !strict
    end
    @comparison_pages = ids.map { |id| pages.fetch(id) }
    true
  end

  def set_draft_test_referrer_policy
    if Rails.env.test? || (Rails.env.development? && request.local?)
      response.set_header("Referrer-Policy", "same-origin")
    end
  end

  # Use callbacks to share common setup or constraints between actions.
  def set_source
    @source = Source.find(params[:id])
  end

  def set_form_options
    rdfs_class = @source.property&.rdfs_class
    rdfs_class ||= RdfsClass.find(params[:rdfs_class_id]) if params[:rdfs_class_id].present?
    rdfs_class ||= RdfsClass.find_by!(name: "Event")
    @rdfs_class_name = rdfs_class.name
    @websites = Website.all
    common_ids = @rdfs_class_name == "Event" ? COMMON_EVENT_PROPERTY_IDS : []
    @properties = rdfs_class.properties.sort_by do |property|
      [common_ids.include?(property.id) ? 0 : 1, property.label.to_s.downcase, property.id]
    end
  end

  # Never trust parameters from the scary internet, only allow the white list through.
  def source_params
    params.require(:source).permit(:algorithm_value, :label, :language, :selected, :selected_by, :render_js, :property_id, :website_id, :auto_review)
  end

  def find_source_index_website(seedurl)
    return nil if seedurl.blank? || seedurl == "all"

    Website.find_by(seedurl: seedurl)
  end

  def render_missing_sources_website(seedurl)
    respond_to do |format|
      format.html do
        flash.now[:alert] = "No website found for seedurl: #{seedurl}"
        @sources = Source.none
        @website_id = nil
        @seedurl = nil
        @filters = {}
        @sort = Sources::IndexQuery::DEFAULT_SORT
        @direction = Sources::IndexQuery::DEFAULT_DIRECTION
        @pagination = { page: 1, per_page: Sources::IndexQuery::DEFAULT_PER_PAGE }
        @sortable_filters = @filters.merge(per_page: @pagination[:per_page])
        @source_table_headers = HarmonizedTableHeaders.sources
        @source_quick_filters = []
        @rdfs_classes = RdfsClass.all
        render :index
      end
      format.json { render json: {error: "Website not found"}, status: :not_found }
    end
  end

  def source_index_quick_filters
    [
      { label: "Website defaults", params: Sources::IndexQuery::WEBSITE_DEFAULTS.merge(seedurl: @seedurl).compact_blank },
      { label: "ResourceList", params: { seedurl: @seedurl, rdfs_class: "ResourceList", selected: "true",
        per_page: @pagination[:per_page] }.compact_blank },
      { label: "Alternatives", params: quick_filter_params(selected: "false") },
      { label: "Rendered fetch", params: quick_filter_params(render_js: "true") },
      { label: "Auto review", params: quick_filter_params(auto_review: "true") }
    ]
  end

  def quick_filter_params(overrides = {})
    base = @filters.slice(:term, :language, :property_id).merge(overrides, per_page: @pagination[:per_page])
    base[:seedurl] = @seedurl if @seedurl.present?
    base
  end
end
