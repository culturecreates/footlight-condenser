# frozen_string_literal: true

module Health
  # Only explicitly shared observation identities are equivalent. Never match
  # generic discovery, monitoring, or Event findings by title or count.
  module RankingReconciliation
    CODES = %w[refresh_cycle_blocked refresh_cycle_delayed refresh_completion_stale refresh_overdue artsdata_acknowledgement_overdue discovery_extraction_widespread_failure].freeze
    INPUTS = (%i[priority attention_rank affected_count affected_unit affected_webpages state observed_at] + PriorityAdjustments::FIELDS).freeze

    def self.call(sites:, central:, report:)
      health = report.fetch(:findings).group_by { |row| [row[:website_id], row[:code].to_s] }
      candidates = sites.flat_map do |site|
        central.fetch(:actions).fetch(site.id, []).filter_map { |action| RankingProjection.for_action(site, action) }
      end
      actions = candidates.group_by { |rank| [rank.website_id, rank.issue[:code].to_s] }
      comparable = (health.keys | actions.keys).select { |_, code| CODES.include?(code) }
      comparisons = comparable.map do |id, code|
        left, right = actions.fetch([id, code], []), health.fetch([id, code], [])
        context = { website_id: id, issue: code }
        if left.size != 1 || right.size != 1
          context.merge(status: "missing_or_ambiguous_counterpart", central_count: left.size, health_count: right.size)
        else
          a, b = left.first, RankingProjection.for_portfolio(right.first)
          diffs = INPUTS.filter_map do |field|
            x, y = a.issue[field], b.issue[field]
            x, y = [x, y].map { |at| OperationalOrder.observation_time(at) } if field.in?(%i[observed_at priority_adjustment_expires_at])
            [field, [x, y]] unless x == y
          end.to_h
          # Paths are consumer-specific navigation, not comparable evidence.
          status = if diffs.any? || a.client != b.client || a.importance != b.importance
            "evidence_discrepancy"
          elsif a.key[0...-1] != b.key[0...-1]
            "ranking_violation"
          else
            "consistent"
          end
          context.merge(status: status, differences: diffs, central_key: a.key, health_key: b.key)
        end
      end
      { comparisons: comparisons, central_only_or_unmapped: candidates.count { |rank| !CODES.include?(rank.issue[:code].to_s) },
        health_only_or_unmapped: report[:findings].count { |row| !CODES.include?(row[:code].to_s) },
        violations: comparisons.reject { |row| row[:status] == "consistent" } }
    end
  end
end
