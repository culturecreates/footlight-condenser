# frozen_string_literal: true

module Health
  # Visual triage only: all findings and measurements come from Assessment.
  class ActionMap
    DOMAINS = %w[refresh artsdata discovery events statements identity other].freeze
    STATES = { "good" => 0, "neutral" => 1, "caution" => 2, "danger" => 3 }.freeze
    ZONES = %i[now plan quick observe].freeze
    attr_reader :nodes, :overflow, :focus, :center, :default_id

    def initialize(website:, assessment:, routes:, focus: nil)
      @site, @report, @routes = website, assessment, routes
      @focus = focus.presence || "health"
      raise ArgumentError, "Unknown map focus" unless @focus == "health" || DOMAINS.include?(@focus)
      @issues = Array(@report[:operational_issues]).group_by { |issue| domain(issue[:code]) }
      overview = overview_nodes
      @center = @focus == "health" ? { label: "Health", value: @report.dig(:summary, :state) || "unverified", issues: [] } : overview.find { |node| node[:id] == @focus }
      raise ArgumentError, "Unavailable map branch" unless @center
      candidates = @focus == "health" ? overview : children(@center)
      ordered = candidates.sort_by { |node| [ZONES.index(node[:zone]), node[:priority] || 99, -STATES.fetch(node[:state]), node[:id]] }
      @nodes, @overflow = ordered.first(8), ordered.drop(8)
      @default_id = @nodes.first&.fetch(:id)
      arrange
    end

    private

    def domain(code)
      case code.to_s
      when /\Arefresh_/, "event_extraction_completed_with_issues" then "refresh"
      when /\A(artsdata_|scheduled_export)/ then "artsdata"
      when /resource_list|collection|source_diagnostic|blocked_fetch/ then "discovery"
      when /\A(all_current_events_|individual_event_)/ then "events"
      when /\A(critical_|other_|selected_extraction)/ then "statements"
      when /historical|identity|date_evidence/ then "identity"
      else "other"
      end
    end

    def metric(key) = @report.dig(:measurements, key) || {}

    def fraction(n, d)
      (n.to_f / d).clamp(0.0, 1.0) if n.is_a?(Numeric) && d.is_a?(Numeric) && d.positive?
    end

    def ratio(measure)
      measure[:numerator].nil? || measure[:denominator].nil? ? "?" : "#{measure[:numerator]}/#{measure[:denominator]}"
    end

    def severity(value)
      case value.to_s
      when "danger", "stop", "blocked", "overdue" then "danger"
      when "caution", "in_progress", "completed_with_issues", "awaiting" then "caution"
      when "good", "completed", "acknowledged" then "good"
      else "neutral"
      end
    end

    def node(id, label, value, sign, detail, path, important: false, exposure: nil, issues: nil, priority: nil, parent: id)
      issues ||= @issues.fetch(id, [])
      priority ||= issues.filter_map { |issue| issue[:priority] }.min
      sign = ([severity(sign)] + issues.map { |issue| severity(issue[:state]) }).max_by { |s| STATES.fetch(s) }
      suspended = @site.operational_status == "inactive"
      # Explicit provisional triage rule, not a new SLA. Localized current
      # missing/problem findings can be quick work; do not invent urgency.
      urgent = !suspended && (sign == "danger" || (priority && priority <= 1) ||
        issues.any? { |i| i[:priority] == 5 && i[:attention_rank] == 0 && i[:current_event_identities].to_i.positive? })
      important = important || (priority && priority <= 4)
      zone = urgent ? (important ? :now : :quick) : (important ? :plan : :observe)
      zone = :observe if sign == "good" && issues.empty?
      { id: id, parent: parent, label: label, value: value.to_s, state: sign, priority: priority, zone: zone,
        radius: exposure ? (43 + 15 * Math.sqrt(exposure)).round : 45, exposure: exposure, detail: detail.to_s, path: path, issues: issues }
    end

    def overview_nodes
      r = @report[:refresh_observation] || {}
      d = @report[:delivery_expectation] || {}
      counts = r[:task_counts] || {}
      total = counts.values.sum
      done = counts.slice("succeeded", "completed_with_issues").values.sum
      failed = counts.fetch("failed", 0)
      coverage = metric("discovery.configured_urls_acquired")
      events = metric("events.saved_requirements")
      age = metric("extraction.outside_age_target")
      age_share = fraction(age[:numerator], age[:denominator])
      coverage_share = fraction(coverage[:numerator], coverage[:denominator])
      event_share = fraction(events[:numerator], events[:denominator])
      signals = @report[:traffic_signals] || {}
      pending = @report.dig(:cohorts, :pending_identity_pages)
      unresolved = @report.dig(:cohorts, :temporally_unresolved_resources)
      refresh_value = failed.positive? ? "#{failed} failed" : r.fetch(:state, "unverified").humanize
      refresh_detail = "#{done}/#{total} registered tasks completed. #{r[:issue]&.dig(:summary)} Source currency is separate."
      delivery_detail = [d[:summary] || d[:reason], ("Last successful acknowledgement: #{d[:last_successful_import_at]}" if d[:last_successful_import_at])].compact.join(" ")
      result = [
        node("refresh", "Refresh", refresh_value, r[:state], refresh_detail, @routes.website_refresh_diagnostics_path(@site, cycle_id: r[:cycle_id]),
          important: true, exposure: fraction(total - done, total)),
        node("artsdata", "Artsdata", d.fetch(:state, "unverified").humanize, d[:state], delivery_detail, @routes.website_health_path(@site, tab: "artsdata"),
          important: true, exposure: (1.0 if d[:state] == "overdue")),
        node("discovery", "Discovery", ratio(coverage), signals[:existence], "Acquired configured URLs / assessed configured URLs. Not a certification of the whole publisher catalogue.",
          @routes.website_health_path(@site), important: true, exposure: (1 - coverage_share if coverage_share)),
        node("events", "Events", ratio(events), signals[:validity], "Current resolved Events meeting saved requirements; live accuracy not established.",
          @routes.website_health_path(@site, population: "current_requirements"), important: true, exposure: (1 - event_share if event_share)),
        node("statements", "Statements", age_share ? "#{(age_share * 100).round}% stale" : "?", signals[:freshness],
          "#{ratio(age)} selected non-manual Statements outside the age target. Counts are not Event counts.", @routes.website_health_path(@site),
          important: age_share && age_share >= 0.5, exposure: age_share),
        node("identity", "Identity", pending.nil? ? "?" : "#{pending} pending", "neutral",
          "#{pending || 'Unknown'} pending identity webpages; #{unresolved || 'unknown'} temporally unresolved Event identities.", @routes.website_health_path(@site), important: pending.to_i.positive?)
      ]
      if @issues.fetch("other", []).any?
        result << node("other", "Other", @issues["other"].size, "neutral", "Other recorded operational findings.", @routes.website_health_path(@site))
      end
      result
    end

    def children(parent)
      if @focus == "refresh" && (counts = @report.dig(:refresh_observation, :task_counts) || {}).any?
        return counts.map do |status, count|
          sign = { "failed" => "danger", "succeeded" => "good", "completed_with_issues" => "caution", "deferred" => "caution", "running" => "caution", "queued" => "caution" }.fetch(status, "neutral")
          node("task-#{status}", status.humanize, count, sign, "#{count} recorded tasks. Not a live queue observation.", parent[:path],
            exposure: fraction(count, counts.values.sum), important: status == "failed", issues: [], parent: @focus,
            priority: (parent[:priority] if status == "failed"))
        end
      end
      return [parent.merge(id: "evidence")] if parent[:issues].empty?
      parent[:issues].each_with_index.map do |issue, index|
        node("finding-#{index}", issue[:code].humanize, issue[:affected_count] || "P#{issue[:priority]}", issue[:state],
          issue[:summary], issue[:path], issues: [issue], parent: @focus)
      end
    end

    def arrange
      @nodes.group_by { |n| n[:zone] }.each do |zone, group|
        ox = %i[plan observe].include?(zone) ? 560 : 0
        oy = %i[quick observe].include?(zone) ? 400 : 0
        positions = case group.size
        when 1 then [[270, 190]]
        when 2 then [[145, 135], [375, 255]]
        when 3 then [[110, 145], [280, 260], [450, 145]]
        else (0...8).map { |i| [82 + (i % 4) * 132, 128 + (i / 4) * 155] }
        end
        group.each_with_index { |n, i| n[:x], n[:y] = positions.fetch(i).zip([ox, oy]).map(&:sum) }
      end
    end
  end
end
