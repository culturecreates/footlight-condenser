# frozen_string_literal: true

module Health
  # Read-only projection of the actual ordering inputs. No severity inference.
  class RankingProjection
    attr_reader :issue, :client, :importance, :name, :website_id

    def initialize(issue:, client:, importance:, name:, website_id:)
      @issue = issue.with_indifferent_access
      @client, @importance, @name, @website_id = client, importance, name, website_id
    end

    def self.for_website(website, issue)
      new(issue: issue, client: website.business_client?, importance: website.business_importance,
        name: website.name, website_id: website.id)
    end

    def self.for_portfolio(row)
      new(issue: row, client: row.fetch(:client), importance: row.fetch(:business_importance),
        name: row[:website_name], website_id: row.fetch(:website_id))
    end

    # Action recommendations and Health findings have different evidence
    # populations. Only carry counts and other inputs actually recorded.
    def self.for_action(website, action)
      return unless action && action.priority.in?(%i[p0 p1 p2])
      evidence = (action.evidence || {}).with_indifferent_access
      issue = evidence.slice(:attention_rank, :affected_count, :affected_unit, :affected_webpages, :state, :observed_at, *PriorityAdjustments::FIELDS)
      if issue[:affected_count].nil? && evidence.key?(:event_count)
        issue[:affected_count] = evidence[:event_count]
        issue[:affected_unit] = "Event identities"
      end
      issue[:observed_at] ||= evidence[:last_seen_at] || evidence[:deadline]
      for_website(website, issue.merge(priority: action.rank, code: action.code, summary: action.title))
    end

    def priority = issue.fetch(:priority)
    def effective_priority = issue.fetch(:effective_priority, priority)
    def adjustment = issue[:priority_adjustment].to_i
    def priority_label = adjustment.zero? ? "P#{priority}" : "P#{priority} → P#{effective_priority}"
    def tier = OperationalOrder.tier(effective_priority, client: client)
    def score = OperationalOrder.score(effective_priority, client: client)
    def key
      OperationalOrder.key(issue, client: client, importance: importance, name: name, website_id: website_id)
    end

    def label = "#{priority_label} · #{client ? 'C' : 'NC'} · BI #{importance} · T#{tier}"

    def explanation
      [
        "Technical priority P#{priority}: #{issue[:summary].presence || issue[:code]}",
        ("Effective priority P#{effective_priority}; adjustment #{adjustment}; expires #{issue[:priority_adjustment_expires_at] || 'on reset'}; #{issue[:priority_adjustment_reason]}" unless adjustment.zero?),
        "#{client ? 'Client' : 'Non-client'}; tier adjustment #{client ? 0 : 2}",
        "BI #{importance} (0–99; 0 = unranked); effective tier T#{tier}; score #{score}",
        "Attention rank: #{issue[:attention_rank].nil? ? 'not recorded (ordering default 0)' : issue[:attention_rank]}",
        "Affected count: #{issue[:affected_count].nil? ? 'unknown' : [issue[:affected_count], issue[:affected_unit]].compact.join(' ')}",
        "Affected webpages: #{issue[:affected_webpages] || 'unknown'}",
        "State: #{issue[:state].presence || 'not recorded'}; observed: #{issue[:observed_at] || 'unknown'}",
        "Ordering key: #{key.to_json}"
      ].compact.join("\n")
    end

    def data
      { technical_priority: priority, effective_priority: effective_priority, priority_adjustment: adjustment, business_client: client.to_s, business_importance: importance,
        intervention_tier: tier, intervention_score: score, ranking_key: key.to_json,
        ranking_issue: issue[:code], ranking_website_id: website_id,
        affected_count: issue[:affected_count], affected_unit: issue[:affected_unit],
        affected_webpages: issue[:affected_webpages], attention_rank: issue[:attention_rank] }
    end
  end
end
