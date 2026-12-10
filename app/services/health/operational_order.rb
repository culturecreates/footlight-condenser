module Health
  # Impact classes, not a numeric risk score. Never infer missing counts.
  module OperationalOrder
    def self.key(issue, client: false, name: "", website_id: 0)
      issue = issue.with_indifferent_access
      priority = issue.fetch(:priority)
      count = issue[:affected_count]
      [priority == 0 ? 0 : 1, client ? 0 : 1, priority, issue[:attention_rank].to_i,
        count.nil? ? 1 : 0, -count.to_i, -issue[:affected_webpages].to_i,
        issue[:state] == "danger" ? 0 : 1, name.to_s.downcase, website_id, issue[:code].to_s]
    end
  end
end
