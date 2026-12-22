class MonitoringController < ApplicationController
  include SortableIndex
  def index
    @status = params[:status].in?(%w[open resolved all]) ? params[:status] : "open"
    @seedurl = params[:seedurl].presence
    @seedurl = nil if @seedurl == "all"
    @complete_inventory = request.format.html? && params[:site_scope] == "inventory"
    operational_seeds = OperatorWebsiteScope.relation.select(:seedurl) if request.format.html? && !@complete_inventory
    scope = MonitoringIssue.all
    scope = scope.where(seedurl: operational_seeds) if operational_seeds && @seedurl.nil?
    scope = scope.open_issues if @status == "open"
    scope = scope.where.not(resolved_at: nil) if @status == "resolved"
    scope = scope.where(seedurl: @seedurl) if @seedurl
    @sort = normalized_sort_param(params[:sort], allowed: %w[seedurl kind last_seen_at occurrences], default: "last_seen_at")
    @direction = normalized_direction_param(params[:direction], default: TableSortOrder.first_direction(@sort))
    @issues = scope.order(@sort => @direction, id: :desc).paginate(page: params[:page].to_i.clamp(1, 100_000), per_page: 100)
    @sortable_filters = { seedurl: @seedurl || "all", status: @status }
    @sortable_filters[:site_scope] = "inventory" if @complete_inventory
    site_scope = MonitoringIssue.all
    site_scope = site_scope.where(seedurl: operational_seeds) if operational_seeds
    @sites = site_scope.distinct.order(:seedurl).pluck(:seedurl)
    @resource_lists_as_of = Time.current
    operational_sites = Health::PortfolioScope.select(Website.order(:id).to_a)
    @sites = (@sites + operational_sites.map(&:seedurl)).uniq.sort if request.format.html? && !@complete_inventory
    @sites = (@sites + [@seedurl]).uniq.sort if @seedurl.present? && request.format.html?
    operational_sites.select! { |site| site.seedurl == @seedurl } if @seedurl
    @resource_lists = Health::ResourceListObservation.for_websites(operational_sites, as_of: @resource_lists_as_of)
      .transform_values { |row| Health::ResourceListObservation.compact(row) }
    respond_to do |format|
      format.html do
        @diagnostic_targets = diagnostic_targets
        render :index
      end
      format.json do
        render json: { issues: @issues.as_json(only: %i[id seedurl website_name url source_id statement_id property_name message
          occurrences first_seen_at last_seen_at resolved_at kind preprocessing_policy_id webpage_id evidence]), sites: @sites,
          resource_lists_as_of: @resource_lists_as_of, resource_lists: @resource_lists.values,
          pagination: { page: @issues.current_page, total_pages: @issues.total_pages, total_entries: @issues.total_entries, per_page: 100 } }
      end
    end
  end

  private

  def diagnostic_targets
    {
      websites: Website.where(seedurl: @issues.map(&:seedurl)).group_by(&:seedurl),
      webpages: Webpage.where(id: @issues.filter_map(&:webpage_id)).ids.to_set,
      sources: Source.where(id: @issues.map(&:source_id)).ids.to_set,
      statements: Statement.where(id: @issues.filter_map(&:statement_id)).ids.to_set,
      policies: PreprocessingPolicy.where(id: @issues.filter_map(&:preprocessing_policy_id)).ids.to_set
    }
  end
end
