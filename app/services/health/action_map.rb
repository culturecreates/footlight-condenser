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
      # Cap each sector independently so every visible node has its own spoke.
      # All remaining findings keep their exact inspection links in the inspector.
      @nodes, @overflow = [], []
      sector_counts = Hash.new(0)
      ordered.each do |node|
        if @nodes.size < 8 && sector_counts[node[:zone]] < 4
          @nodes << node
          sector_counts[node[:zone]] += 1
        else
          @overflow << node
        end
      end
      @center[:state] = severity(@center[:state] || @center[:value])
      if @focus == "health"
        urgent = Array(@report[:operational_issues]).reject { |issue| issue[:operational_obligation] == "suspended" || @site.operational_status == "inactive" }
        @center[:priority_counts] = urgent.select { |issue| [0, 1].include?(issue[:priority]) }.group_by { |issue| issue[:priority] }.transform_values(&:size)
      end
      @default_id = @nodes.first&.fetch(:id)
      arrange
    end

    private

    def domain(code)
      case code.to_s
      when /\Arefresh_/, "event_extraction_completed_with_issues" then "refresh"
      when /\A(artsdata_|scheduled_export)/ then "artsdata"
      when DiscoveryFailurePattern::CODE, /resource_list|collection|source_diagnostic|blocked_fetch/ then "discovery"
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
      effective_priority = issues.filter_map { |issue| issue[:effective_priority] || issue[:priority] }.min || priority
      priority_label = if priority
        effective_priority == priority ? "P#{priority}" : "P#{priority} → P#{effective_priority}"
      end
      sign = ([severity(sign)] + issues.map { |issue| severity(issue[:state]) }).max_by { |s| STATES.fetch(s) }
      suspended = @site.operational_status == "inactive"
      # Explicit provisional triage rule, not a new SLA. Localized current
      # missing/problem findings can be quick work; do not invent urgency.
      urgent = !suspended && (sign == "danger" || (priority && priority <= 1) ||
        issues.any? { |i| i[:priority] == 5 && i[:attention_rank] == 0 && i[:current_event_identities].to_i.positive? })
      important = important || (priority && priority <= 4)
      zone = urgent ? (important ? :now : :quick) : (important ? :plan : :observe)
      zone = :observe if sign == "good" && issues.empty?
      { id: id, parent: parent, label: label, value: value.to_s, state: sign, priority: priority, effective_priority: effective_priority, priority_label: priority_label, zone: zone,
        radius: visual_radius(sign, priority, exposure, suspended), exposure: exposure, detail: detail.to_s, path: path, issues: issues }
    end

    # Radius deliberately combines urgency and relative exposure. It is a
    # visual emphasis, not a numeric severity score or cross-unit comparison.
    def visual_radius(sign, priority, exposure, suspended)
      base = if !suspended && priority == 0
        65
      elsif !suspended && priority == 1
        54
      else
        { "danger" => 48, "caution" => 39, "neutral" => 35, "good" => 34 }.fetch(sign)
      end
      (base + 12 * Math.sqrt(exposure || 0)).round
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
      signals = @report[:traffic_signals] || {}
      lists = @report[:resource_list_observation]
      discovery_value = if lists
        lists[:event_list_count].positive? ? "#{lists[:verified_event_list_count]}/#{lists[:event_list_count]} RL verified" : "No Event RLs"
      else
        ratio(coverage)
      end
      discovery_sign = signals[:existence]
      if lists && %w[danger caution].include?(lists[:attention_state])
        discovery_sign = [discovery_sign, lists[:attention_state]].max_by { |sign| STATES.fetch(severity(sign)) }
      end
      discovery_detail = "Acquired configured URLs / assessed configured URLs: #{ratio(coverage)}. Not a certification of the whole publisher catalogue."
      if lists
        discovery_detail = "#{lists[:configured_list_count]} configured RLs; #{lists[:failed_list_count]} recorded extraction failures. " + discovery_detail
        if (virtual = lists[:virtual_collections])
          discovery_detail += " Virtual collections: #{virtual[:inventory_verified_count]}/#{virtual[:configured_count]} inventories verified; #{virtual[:present_count] || "unknown"} present, #{virtual[:changed_count] || "unknown"} changed, #{virtual[:unchanged_count] || "unknown"} unchanged in latest generations."
        end
      end
      event_share = fraction(events[:numerator], events[:denominator])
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
        node("discovery", "Discovery", discovery_value, discovery_sign, discovery_detail,
          @routes.website_health_path(@site), important: true, exposure: (1 - coverage_share if coverage_share)),
        node("events", "Events", ratio(events), signals[:validity], "Current resolved Events meeting saved requirements; live accuracy not established.",
          @routes.website_health_path(@site, population: "current_requirements"), important: true, exposure: (1 - event_share if event_share)),
        node("statements", "Statements", age_share ? "#{(age_share * 100).round}% stale" : "?", signals[:freshness],
          "#{ratio(age)} selected non-manual Statements outside the age target. Counts are not Event counts.", @routes.website_health_path(@site),
          important: age_share && age_share >= 0.5, exposure: age_share),
        node("identity", "Identity", pending.nil? ? "?" : pending.positive? ? "#{pending} pending" : unresolved.to_i.positive? ? "#{unresolved} uncertain" : "0 pending", "neutral",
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
        sx = %i[plan observe].include?(zone) ? 1 : -1
        sy = %i[quick observe].include?(zone) ? 1 : -1
        # Distinct rays on an ellipse. No connector represents a dependency.
        # Leave margins for labels, the hub and the neighbouring quadrant.
        angles = case group.size
        when 1 then [45]
        when 2 then [63, 27]
        when 3 then [70, 45, 20]
        else [74, 55, 35, 16]
        end
        group.each_with_index do |node, i|
          theta = angles.fetch(i) * Math::PI / 180
          node[:x] = (560 + sx * 426 * Math.cos(theta)).round
          node[:y] = (400 + sy * 290 * Math.sin(theta)).round
          node[:radius] = [node[:radius], 46].min if group.size == 4
          node[:radius] = [node[:radius], 55].min if group.size == 3
        end
      end
      # Keep each straight spoke outside all unrelated discs, including the
      # selection halo. Scale only the obstructing node in crowded layouts.
      @nodes.each do |node|
        distances = @nodes.reject { |other| other.equal?(node) }.map do |other|
          dx, dy = other[:x] - 560, other[:y] - 400
          px, py = node[:x] - 560, node[:y] - 400
          t = ((px * dx + py * dy).to_f / (dx * dx + dy * dy)).clamp(0.0, 1.0)
          Math.hypot(px - t * dx, py - t * dy)
        end
        node[:radius] = [node[:radius], (distances.min - 12).floor].min if distances.any?
      end
      @nodes.combination(2) do |a, b|
        distance = Math.hypot(a[:x] - b[:x], a[:y] - b[:y])
        available = distance - 14
        total = a[:radius] + b[:radius]
        next if total <= available
        [a, b].each { |node| node[:radius] = (node[:radius] * available / total).floor }
      end
    end
  end
end
