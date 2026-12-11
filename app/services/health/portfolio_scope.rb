module Health
  # Operational obligation is distinct from rollout backend, scheduling and
  # Console monitoring. Reuse the established template/test classification.
  module PortfolioScope
    def self.eligible?(site)
      site.operational_status == "active" && site.seedurl.present? &&
        !Distillator::WebsiteIndexGroups.category(site).in?(%i[templates tests])
    end

    def self.select(websites)
      websites.select { |site| eligible?(site) }
    end
  end
end
