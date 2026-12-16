# frozen_string_literal: true

module Health
  # Operator attention only, never an extraction or publication gate.
  module PriorityAdjustments
    SCOPES = %w[health central portfolio].freeze
    FIELDS = %i[effective_priority priority_adjustment priority_adjustment_expires_at priority_adjustment_reason].freeze

    def self.key(scope, code)
      raise ArgumentError, "Unknown finding scope" unless SCOPES.include?(scope.to_s)
      raise ArgumentError, "Invalid finding code" unless code.to_s.match?(/\A[a-z][a-z0-9_]{0,99}\z/)
      prefix = RankingReconciliation::CODES.include?(code.to_s) ? "shared" : scope
      "#{prefix}:#{code}"
    end

    def self.for_websites(sites, as_of: Time.current)
      ids = sites.map(&:id).compact
      return {} if ids.empty?
      HealthPriorityAdjustment.where(website_id: ids)
        .where("expires_at IS NULL OR expires_at > ?", as_of)
        .index_by { |row| [row.website_id, row.finding_key] }
    end

    def self.effective(priority, adjustment)
      (priority + adjustment).clamp(0, 7)
    end

    # A repeated code is not a unique finding identity.
    def self.apply(website, scope, issues, adjustments)
      return issues if adjustments.empty?
      counts = issues.map { |issue| issue[:code].to_s }.tally
      issues.map do |issue|
        next issue unless counts[issue[:code].to_s] == 1
        row = adjustments[[website.id, key(scope, issue[:code])]]
        next issue unless row
        issue.merge(effective_priority: effective(issue.fetch(:priority), row.adjustment),
          priority_adjustment: row.adjustment, priority_adjustment_expires_at: row.expires_at,
          priority_adjustment_reason: row.reason)
      end
    end

    def self.apply_actions(website, actions, adjustments)
      ranked = actions.select { |action| action.priority.in?(%i[p0 p1 p2]) }
      issues = ranked.map { |action| { code: action.code, priority: action.rank } }
      apply(website, "central", issues, adjustments).zip(ranked).each do |issue, action|
        action.evidence = (action.evidence || {}).merge(issue.slice(*FIELDS)) if issue.key?(:priority_adjustment)
      end
      actions
    end
  end
end
