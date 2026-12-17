# frozen_string_literal: true

module Health
  # Independent policy assertions over a single saved-receipt snapshot.
  # Not an assessment of publisher content or a browser/UI audit.
  class RankingIntegrityAudit
    VERSION = 4

    def self.capture(as_of: Time.current)
      sites = PortfolioScope.select(Website.order(:id).to_a)
      report = PortfolioOperations.call(websites: sites, days: 30, as_of: as_of)
      central = CentralActionRanks.capture(sites, as_of: as_of)
      evaluate(sites: sites, report: report, central: central)
    end

    def self.evaluate(sites:, report:, central: nil)
      inventory = sites.to_h { |site| [site.id, { id: site.id, seedurl: site.seedurl, name: site.name,
        client: site.business_client?, business_importance: site.business_importance }] }
      violations = []
      flag = ->(code, details = {}) { violations << { code: code }.merge(details) }
      flag.call("scope_count", expected: sites.size, actual: report[:websites]) unless report[:websites] == sites.size
      inventory.each_value do |site|
        bi = site[:business_importance]
        flag.call("invalid_business_importance", website_id: site[:id]) unless bi.is_a?(Integer) && bi.between?(0, 99)
      end
      previous_key = nil
      findings = Array(report.fetch(:findings)).each_with_index.map do |row, position|
        id = row[:website_id]
        site = inventory[id]
        unless site
          flag.call("outside_scope", website_id: id, issue: row[:code])
          next
        end
        p = row[:priority]
        unless p.is_a?(Integer) && p.between?(0, 6)
          flag.call("invalid_priority", website_id: id, issue: row[:code])
          next
        end
        context = { website_id: id, issue: row[:code], position: position + 1 }
        flag.call("identity_mismatch", context) unless row[:website_name] == site[:name]
        flag.call("client_mismatch", context) unless row[:client] == site[:client]
        flag.call("importance_mismatch", context) unless row[:business_importance] == site[:business_importance]
        flag.call("invalid_priority_adjustment", context) unless valid_adjustment?(row)
        expected = expected_key(row, site)
        projection = RankingProjection.for_portfolio(row)
        flag.call("tier_mismatch", context) unless row[:intervention_tier] == expected[0] && projection.tier == expected[0]
        flag.call("score_mismatch", context) unless projection.score == (9 - expected[0]) * 1000
        flag.call("key_mismatch", context.merge(expected: expected, actual: projection.key)) unless projection.key == expected
        if previous_key && (previous_key <=> expected) == 1
          flag.call("ordering_violation", context.merge(previous_key: previous_key, expected_key: expected))
        end
        previous_key = expected
        row.slice(:website_id, :website_name, :code, :path, :priority, :client, :business_importance,
          :attention_rank, :affected_count, :affected_unit, :affected_webpages, :state, :observed_at, *PriorityAdjustments::FIELDS).merge(
            position: position + 1, tier: projection.tier, score: projection.score, key: projection.key)
      end.compact
      reconciliation = RankingReconciliation.call(sites: sites, central: central, report: report) if central
      resource_list_comparisons = nil
      if central && report[:resource_lists] && central[:resource_lists]
        resource_list_comparisons = sites.map do |site|
          left, right = central[:resource_lists][site.id], report[:resource_lists][site.id]
          differences = if left && right
            (left.keys | right.keys).reject { |key| left[key] == right[key] }
          else
            [:missing_counterpart]
          end
          flag.call("resource_list_evidence_discrepancy", website_id: site.id, fields: differences) if differences.any?
          { website_id: site.id, status: differences.empty? ? "consistent" : "discrepancy", fields: differences }
        end
      end
      central_rows = []
      if central
        reconciliation[:violations].each { |row| flag.call(row[:status], row.except(:status)) }
        previous = nil
        central[:sites].each_with_index do |site, index|
          rank = RankingProjection.for_action(site, central[:primary][site.id])
          next unless rank
          expected = expected_key(rank.issue, inventory.fetch(site.id))
          context = { website_id: site.id, issue: rank.issue[:code].to_s, position: index + 1 }
          flag.call("invalid_priority_adjustment", context) unless valid_adjustment?(rank.issue)
          flag.call("central_key_mismatch", context) unless rank.key == expected
          flag.call("central_score_mismatch", context) unless rank.score == (9 - expected[0]) * 1000 && rank.tier == expected[0]
          flag.call("central_ordering_violation", context) if previous && (previous <=> expected) == 1
          previous = expected
          central_rows << context.merge(rank.issue.slice(:priority, :attention_rank, :affected_count, :affected_unit, :affected_webpages, :state, :observed_at, *PriorityAdjustments::FIELDS).symbolize_keys,
            client: rank.client, business_importance: rank.importance, tier: rank.tier, score: rank.score, key: rank.key, zone: CentralActionRanks.zone(rank))
        end
      end
      { version: VERSION, basis: "latest_retained_scalar_receipts_and_central_action", days: 30,
        scope: "active non-template/non-test Websites; global Operational risk, Central Action and shared receipt comparison",
        coverage: { portfolio_order: "checked", presentation_key: "checked",
          central_action_projection: central ? "checked" : "not_assessed",
          shared_refresh_and_delivery: central ? "checked" : "not_assessed",
          shared_resource_list_observations: resource_list_comparisons ? "checked" : "not_assessed",
          central_action_browser: "not_assessed", website_health_browser: "not_assessed",
          monitoring_browser: "not_assessed", map_browser: "not_assessed",
          technical_severity_source: "not_independently_reclassified" },
        websites: inventory.values, findings: findings, central_actions: central_rows, reconciliation: reconciliation, violations: violations,
        resource_lists: report[:resource_lists]&.values, resource_list_comparisons: resource_list_comparisons,
        unranked_website_ids: inventory.values.select { |site| site[:business_importance] == 0 }.pluck(:id) }
    end

    # Intentionally do not invoke OperationalOrder for the expected result.
    def self.expected_key(row, site)
      p = row.fetch(:priority)
      at = row[:observed_at]
      begin
        at = Time.iso8601(at) if at.is_a?(String)
        at = at&.to_f
      rescue ArgumentError, NoMethodError
        at = nil
      end
      effective = (p + row[:priority_adjustment].to_i).clamp(0, 7)
      [effective + (site[:client] ? 0 : 2), p, -site[:business_importance].to_i.clamp(0, 99),
        row[:attention_rank].to_i, row[:affected_count].nil? ? 1 : 0, -row[:affected_count].to_i,
        -row[:affected_webpages].to_i, row[:state] == "danger" ? 0 : 1, at.nil? ? 1 : 0, at || 0,
        site[:name].to_s.downcase, site[:id], row[:code].to_s, row[:path].to_s]
    end

    def self.valid_adjustment?(row)
      delta = row[:priority_adjustment]
      return !row.key?(:effective_priority) || row[:effective_priority] == row[:priority] if delta.nil?
      [-1, 1].include?(delta) && row[:effective_priority] == (row[:priority] + delta).clamp(0, 7)
    end

    def self.changes(previous, current)
      # Compare the same JSON representation on both sides: the previous
      # receipt is JSONB, while the fresh capture still has Time and Symbol
      # values. Key normalization alone makes identical values look changed.
      old = ActiveSupport::JSON.decode(ActiveSupport::JSON.encode(previous))
      new = ActiveSupport::JSON.decode(ActiveSupport::JSON.encode(current))
      # Match stable Website identity and issue code; ambiguous multiple issues
      # are reported as additions/removals by exact evidence path.
      compare = ->(old_rows, new_rows, identity, fields) do
        a = old_rows.index_by(&identity)
        b = new_rows.index_by(&identity)
        (a.keys | b.keys).filter_map do |id|
          before, after = a[id], b[id]
          if before.nil? || after.nil?
            { identity: id, kind: before ? "removed" : "added" }
          else
            changes = fields.filter_map { |field| [field, [before[field], after[field]]] if before[field] != after[field] }.to_h
            { identity: id, kind: "changed", fields: changes } if changes.any?
          end
        end
      end
      { websites: compare.call(old.fetch("websites", []), new.fetch("websites", []), ->(row) { row["id"] }, %w[seedurl client business_importance]),
        central_actions: compare.call(old.fetch("central_actions", []), new.fetch("central_actions", []), ->(row) { row["website_id"] },
          %w[issue priority client business_importance tier score attention_rank affected_count affected_unit affected_webpages state observed_at position zone effective_priority priority_adjustment priority_adjustment_expires_at priority_adjustment_reason]),
        findings: compare.call(old.fetch("findings", []), new.fetch("findings", []), ->(row) { row.values_at("website_id", "code", "path") },
          %w[priority client business_importance tier score attention_rank affected_count affected_unit affected_webpages state observed_at position effective_priority priority_adjustment priority_adjustment_expires_at priority_adjustment_reason]) }
    end
  end
end
