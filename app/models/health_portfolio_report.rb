class HealthPortfolioReport < ApplicationRecord
  ACTIVE = %w[queued running].freeze
  OPERATIONAL_COHORT = "all_operational".freeze
  has_many :items, class_name: "HealthPortfolioReportItem", dependent: :delete_all
  validates :cohort, presence: true
  validates :status, inclusion: { in: ACTIVE + %w[completed completed_with_issues] }
  scope :active, -> { where(status: ACTIVE) }

  def terminal? = !status.in?(ACTIVE)

  def self.valid_cohort?(value)
    value.is_a?(String) && (value.in?(["all", OPERATIONAL_COHORT]) || Distillator::Cohorts::Registry.keys.include?(value))
  end

  def self.request!(cohort:)
    raise ArgumentError, "Invalid cohort" unless valid_cohort?(cohort)
    existing = active.find_by(cohort: cohort)
    return existing if existing

    sites = Health::PortfolioScope.select(Website.where(operational_status: "active").order(:id).to_a)
    unless cohort == OPERATIONAL_COHORT
      sites.select! { |site| Distillator::Cohorts::Matcher.match?(site, cohort) } unless cohort == "all"
      eligible = Distillator::EventSiteSelection.event_content_ids(sites.map(&:id))
      sites.select! { |site| eligible.include?(site.id) }
    end
    raise ArgumentError, (cohort == OPERATIONAL_COHORT ? "No active operational Websites" : "No Event Websites in this cohort") if sites.empty?

    transaction do
      create!(cohort: cohort).tap do |report|
        sites.each do |site|
          report.items.create!(website_id: site.id, website_name: site.name.presence || site.seedurl,
            seedurl: site.seedurl, client: site.business_client?, business_importance: site.business_importance)
        end
      end
    end
  rescue ActiveRecord::RecordNotUnique
    active.find_by!(cohort: cohort)
  end

  def dispatch!
    return if terminal?
    enqueued = HealthPortfolioReportJob.perform_later(id)
    raise ActiveJob::EnqueueError, "Portfolio report was not queued" unless enqueued
  rescue StandardError => error
    Rails.logger.warn(event: "health.portfolio_enqueue_failed", report_id: id, error_class: error.class.name)
    self.class.active.where(id: id).update_all(dispatch_error: "enqueue_failed")
    false
  end

  # A duplicate/retry job can acquire this only after the preceding worker
  # finishes or loses its database session. No timeout-based false recovery.
  def with_execution_lock
    self.class.with_connection do |connection|
      key = "hashtextextended(#{connection.quote("health_portfolio:#{id}")}, 0)"
      acquired = self.class.uncached { connection.select_value("SELECT pg_try_advisory_lock(#{key})") }
      return false unless acquired
      begin
        yield
      ensure
        self.class.uncached { connection.execute("SELECT pg_advisory_unlock(#{key})") }
      end
    end
  end
end
