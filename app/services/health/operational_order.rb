module Health
  # Technical priority is absolute. Business class and configured importance
  # decide order only within the same technical priority.
  module OperationalOrder
    def self.business_weight(client: false, importance: 0)
      (client ? 100 : 0) + importance.to_i.clamp(0, 99)
    end

    def self.priority_key(priority, client: false, importance: 0)
      [priority, -business_weight(client: client, importance: importance)]
    end

    def self.score(priority, client: false, importance: 0)
      (7 - priority) * 1000 + business_weight(client: client, importance: importance)
    end

    def self.key(issue, client: false, importance: 0, name: "", website_id: 0)
      issue = issue.with_indifferent_access
      count = issue[:affected_count]
      at = observation_time(issue[:observed_at])
      [*priority_key(issue.fetch(:priority), client: client, importance: importance),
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
