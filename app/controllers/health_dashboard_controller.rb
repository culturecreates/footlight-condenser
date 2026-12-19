class HealthDashboardController < ApplicationController
  def index
    @cohort = params[:cohort].presence || "client_sites"
    return head :bad_request unless @cohort.is_a?(String) && (@cohort == "all" || Distillator::Cohorts::Registry.keys.include?(@cohort))
    raw_days = params[:days].presence || "30"
    return head :bad_request unless %w[7 30 90].include?(raw_days)

    @tab = params[:tab].presence || "artsdata"
    return head :bad_request unless %w[artsdata operations ranks map].include?(@tab)
    @days = raw_days.to_i
    sites = Website.all.to_a
    sites = sites.select { |site| Distillator::Cohorts::Matcher.match?(site, @cohort) } unless @cohort == "all"
    if @tab.in?(%w[operations ranks map])
      @rank_sites = Health::PortfolioScope.select(sites)
      @rank_website_id = params[:website_id].presence if @tab == "ranks"
      if @rank_website_id
        return head :bad_request unless @rank_website_id.is_a?(String) && @rank_sites.any? { |site| site.id.to_s == @rank_website_id }
        sites = @rank_sites.select { |site| site.id.to_s == @rank_website_id }
      end
      as_of = Time.current
      if @tab.in?(%w[ranks map])
        scoped = Health::PortfolioScope.select(sites)
        @central = Health::CentralActionRanks.capture(scoped, as_of: as_of)
        @operations = Health::PortfolioOperations.call(websites: sites, days: @days, as_of: as_of, resource_lists: @central[:resource_lists])
        @reconciliation = Health::RankingReconciliation.call(sites: scoped, central: @central, report: @operations)
      else
        @operations = Health::PortfolioOperations.call(websites: sites, days: @days, as_of: as_of)
      end
    else
      @accounting = Health::ArtsdataAccounting.call(websites: sites, days: @days)
    end
  end
end
