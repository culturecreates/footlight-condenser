# Operator display scopes only. Never use this to change scheduling, exports,
# reconciliation, or the compatibility API's complete-inventory contract.
module OperatorWebsiteScope
  OPTIONS = [["Active websites", "active"], ["Inactive websites", "inactive"],
    ["Templates", "templates"], ["Test / QA websites", "tests"], ["Complete inventory", "inventory"]].freeze
  KEYS = OPTIONS.map(&:last).freeze

  def self.relation(key = "active")
    return Website.all if key == "inventory"
    sites = Website.all.to_a
    selected = case key
    when "inactive"
      sites.select { |site| site.operational_status == "inactive" && !Distillator::WebsiteIndexGroups.category(site).in?(%i[templates tests]) }
    when "templates", "tests"
      sites.select { |site| Distillator::WebsiteIndexGroups.category(site).to_s == key }
    else
      Health::PortfolioScope.select(sites)
    end
    Website.where(id: selected.map(&:id))
  end

  def self.active_ids
    relation.select(:id)
  end
end
