module Health
  # Technical severity is unchanged. Client SLA obligations receive a
  # two-tier intervention advantage; importance ranks within a class.
  module OperationalOrder
    def self.business_weight(client: false, importance: 0)
      (client ? 100 : 0) + importance.to_i.clamp(0, 99)
    end

    def self.tier(priority, client: false)
      priority + (client ? 0 : 2)
    end

    def self.priority_key(priority, client: false, importance: 0)
      [tier(priority, client: client), priority, -importance.to_i.clamp(0, 99)]
    end

    # Equal intervention tiers have equal scores. The deterministic key
    # resolves ties using raw severity and then within-class importance.
    def self.score(priority, client: false)
      (9 - tier(priority, client: client)) * 1000
    end

    def self.key(issue, client: false, importance: 0, name: "", website_id: 0)
      issue = issue.with_indifferent_access
      count = issue[:affected_count]
      at = observation_time(issue[:observed_at])
      [tier(issue.fetch(:effective_priority, issue.fetch(:priority)), client: client), issue.fetch(:priority), -importance.to_i.clamp(0, 99),
        issue[:attention_rank].to_i, count.nil? ? 1 : 0, -count.to_i, -issue[:affected_webpages].to_i,
        issue[:state] == "danger" ? 0 : 1, at.nil? ? 1 : 0, at || 0,
        name.to_s.downcase, website_id, issue[:code].to_s, issue[:path].to_s]
    end

    def self.observation_time(value)
      return nil if value.nil?
      value = Time.iso8601(value) if value.is_a?(String)
      value.to_f
    rescue ArgumentError, NoMethodError
      nil
    end
  end
end
