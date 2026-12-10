class HealthDashboardController < ApplicationController
  def index
    @cohort = params[:cohort].presence || "client_sites"
    return head :bad_request unless @cohort.is_a?(String) && (@cohort == "all" || Distillator::Cohorts::Registry.keys.include?(@cohort))
    raw_days = params[:days].presence || "30"
    return head :bad_request unless %w[7 30 90].include?(raw_days)

    sites = Website.all.to_a
    sites = sites.select { |site| Distillator::Cohorts::Matcher.match?(site, @cohort) } unless @cohort == "all"
    @accounting = Health::ArtsdataAccounting.call(websites: sites, days: raw_days.to_i)
  end
end
