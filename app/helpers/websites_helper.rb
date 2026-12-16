module WebsitesHelper
  include ApplicationHelper

  def display_time(t)
    return unless t

    t.strftime('%H:%M %Z')
  end

  def website_cache_links(website)
    active_cache_links_for(website.seedurl, website: website)
  end

  def website_rollout_badge(website)
    operator_rollout_badge(website)
  end

  def website_rollout_explanation(website)
    operator_rollout_explanation(website)
  end

  def website_rollout_filter_options
    options = Distillator::RolloutCopy.website_index_filter_options.dup
    return options unless Distillator::TransitionRuntime.staging?

    options + [["Invalid on staging", "invalid_on_staging"]]
  end

  def website_cohort_filter_options
    [["All cohorts", ""]] + Distillator::Cohorts::Registry.all.values.map { |cohort| [cohort.fetch(:label), cohort.fetch(:key)] }
  end

  def website_rollout_filter_link(label:, mode:, current_filters:, current_sort:, current_direction:)
    params = current_filters.merge(distillator_mode: mode)
    params[:sort] = current_sort if current_sort.present?
    params[:direction] = current_direction if current_direction.present?
    link_to label, websites_path(params.compact)
  end

  def website_rollout_count(mode, rollout_counts)
    return website_invalid_on_staging_count if mode.to_s == "invalid_on_staging"

    counts = rollout_counts.to_h

    case mode.to_s
    when "unknown"
      counts[nil].to_i + counts[""].to_i
    else
      counts[mode.to_s].to_i
    end
  end

  def website_rollout_summary_items
    items = [
      { mode: "legacy", label: Distillator::RolloutCopy.label(:legacy) },
      { mode: "shadow", label: Distillator::RolloutCopy.label(:shadow) },
      { mode: "active", label: Distillator::RolloutCopy.label(:active) },
      { mode: "unknown", label: Distillator::RolloutCopy.label(:unknown) }
    ]
    return items unless Distillator::TransitionRuntime.staging?

    items + [{ mode: "invalid_on_staging", label: "Invalid on staging" }]
  end

  def website_rollout_summary_link(mode:, label:, rollout_counts:, current_sort:, current_direction:, current_filters: {})
    count = website_rollout_count(mode, rollout_counts)
    params = current_filters.merge(distillator_mode: mode)
    params[:sort] = current_sort if current_sort.present?
    params[:direction] = current_direction if current_direction.present?
    selected = current_filters[:distillator_mode].to_s == mode.to_s
    link_to "#{label}: #{count}", websites_path(params.compact), class: "website-rollout-summary-link",
      aria: { current: selected ? "page" : nil }
  end

  def website_index_refresh_time(website)
    value = website.last_refresh
    return content_tag(:span, "Never", class: "muted") unless value

    time_tag value, value.in_time_zone.strftime("%Y-%m-%d %H:%M"), title: value.iso8601
  end

  def website_index_schedule(website)
    days = website.schedule_every_days.to_i
    return "Not scheduled" unless days.positive?

    [days == 1 ? "Every day" : "Every #{days} days", display_time(website.schedule_time)].compact.join(" at ")
  end

  def website_index_sortable(column, label, group:)
    admin_sortable(column, label, filters: @filters.merge(anchor: "website-list-#{group}"))
  end

  # Statuses describe different evidence scopes; keep their definitions next
  # to the labels instead of asking operators to infer meaning from colors.
  # The native title works on hover and aria-label works for non-mouse readers.
  def website_status_hint(label, explanation)
    operator_status_hint(label, explanation)
  end

  def website_metric_hint(value, explanation)
    tag.span(value, class: "website-metric-hint", title: explanation, tabindex: "0",
      aria: { label: "#{value}. #{explanation}" })
  end

  def website_statement_activity_explanation(kind)
    case kind.to_sym
    when :refreshed
      "Statement cache refreshes in the last rolling 24 hours. Old Event webpages are excluded. This counts Statements, not distinct webpages or Events."
    when :changed
      "Statements whose cached values changed in the last rolling 24 hours. Old Event webpages are excluded. This counts Statements, not distinct webpages or Events."
    else
      "Saved Statements attached to non-historical webpages in this dashboard; archived Event webpages are excluded."
    end
  end

  def website_active_event_pages_explanation
    "Saved Event webpages with an archive date in the future or no archive date. Excludes archived Event webpages. Counts pages, not distinct Event RDF identities."
  end

  def website_active_publishable_pages_explanation
    "Active Event webpages meeting page-level Title, Location and Dates checks / all active Event webpages. Differs from resource-level publishability and current resolved Event Health."
  end

  def website_discovery_status_explanation(status)
    {
      "confirmed_discovery" => "Configured ResourceList discovery has verified saved evidence; this does not certify Event fields, pairing, or publication.",
      "stale" => "ResourceList discovery evidence is old. Current publisher inventory is not confirmed.",
      "discovery_unverified" => "Independent ResourceList discovery evidence is insufficient, not necessarily failed.",
      "discovery_pending_import" => "ResourceList discovery was observed, but import or reconciliation is still pending.",
      "no_discovery_lists" => "No Event ResourceLists are configured; Events may be added another way.",
      "no_event_discovery" => "ResourceLists are configured but no Event URLs were found in saved evidence."
    }.fetch(status.to_s, "Discovery evidence is unavailable; inspect the Website for details.")
  end

  def website_stored_event_resource_explanation
    "Distinct saved Event RDF identities across all retained dates, including archived Events. This is not the current resolved Event cohort assessed by Website Health."
  end

  def website_dashboard_validation_explanation(label)
    case label
    when "Latest check needs review", "Active audit needs review", "Recovery needs review"
      "A transition check or audit needs review; this is separate from Event data completeness and ResourceList discovery."
    when "Evidence outdated"
      "Previous transition validation no longer reflects the current configuration or saved evidence; it is not a live-data verdict."
    when "Migration recorded"
      "A migration milestone was recorded; this is not a new transition validation or Event data-health result."
    when "Qualified", "Pass recorded · qualification pending"
      "Recorded transition validation status; it does not certify current publisher accuracy or all saved Event requirements."
    when "In progress"
      "A background transition validation is running or queued; see the Website for its current phase."
    else
      "Transition validation history, separate from ResourceList discovery and current Event publication requirements."
    end
  end

  def website_dashboard_state_explanation(website, state)
    case state.to_s
    when "migrated"
      "Migration milestone recorded. Current serving mode: #{website_rollout_label_for(website)}. Not a data-health assessment."
    when "ready"
      "Transition qualification milestone recorded. Current serving mode: #{website_rollout_label_for(website)}."
    else
      "#{website_rollout_explanation(website)} Serving mode is separate from discovery and publication quality."
    end
  end

  def website_discovery_run_explanation(status)
    {
      "imported_with_issues" => "Import completed, but some uncertain URLs or identities are held for review; holds do not block unrelated acquisition.",
      "imported" => "ResourceList acquisition and import completed. This does not guarantee valid extracted Event fields.",
      "running" => "ResourceList discovery is underway; some webpages may already be acquired while others are pending.",
      "awaiting_dates" => "Discovery awaits saved Event Date evidence; uncertain pages are not silently discarded.",
      "failed" => "Latest discovery attempt failed; an earlier completed import may still be preserved."
    }.fetch(status.to_s, "No completed discovery evidence is available for this attempt.")
  end

  def website_dashboard_validation_label(validation, running)
    return "In progress" if running
    if (attention = validation.attention)
      return "Recovery needs review" if attention.status == "recovery_failed"
      return "Active audit needs review" if attention.is_a?(Distillator::SiteTransition) && attention.batch.audit?

      return "Latest check needs review"
    end
    return "Evidence outdated" if validation.changed
    return "Migration recorded" if validation.milestone == "migrated"
    return "Qualified" if validation.milestone == "ready"
    return "Pass recorded · qualification pending" if validation.last_pass

    "No validation recorded"
  end

  def website_action_link(website, action)
    evidence = action.evidence
    label, path = case action.operation
    when :workflow then ["Open workflow report", distillator_site_transition_path(evidence.fetch(:record))]
    when :check then ["Open comparison", distillator_transition_check_path(evidence.fetch(:record))]
    when :resource_list
      ["Inspect ResourceList", webpage_path(evidence.fetch(:webpage_id), anchor: "webpage-source-extraction")]
    when :event_statements
      ["Review event statements", statements_path(seedurl: website.seedurl, rdf_uri: evidence.fetch(:rdf_uri))]
    when :health then ["Inspect Artsdata delivery", website_health_path(website, tab: "artsdata")]
    when :refresh_health then ["Inspect refresh", website_refresh_diagnostics_path(website, cycle_id: evidence[:cycle_id])]
    when :monitoring then ["Open monitoring", monitoring_path(seedurl: website.seedurl)]
    when :website then ["Review website", website_path(website)]
    when :confirm_cutover then ["Open cutover confirmation", website_path(website, anchor: "website-confirm-migrate")]
    when :validate
      ["Review Thorough validation", websites_path(view: "all", dashboard: "action", transition_website_id: website.id,
        anchor: "website-transition-batch")]
    end
    link_to label, path if path
  end

  def website_rollout_filter_form_options
    website_rollout_filter_options.map { |label, mode| [mode.blank? ? "All modes" : label, mode] }
  end

  def website_cohort_badge(website)
    memberships = website.distillator_cohort_memberships
    return if memberships.empty?

    safe_join(memberships.map do |cohort|
      content_tag(:span, cohort.fetch(:label), class: "rollout-badge rollout-badge-cohort")
    end, " ")
  end

  def website_matches_cohort_filter?(website, cohort_filter)
    Distillator::Cohorts::Matcher.match?(website, cohort_filter)
  end

  def website_rollout_label_for(website)
    Distillator::RolloutCopy.label(website&.distillator_mode)
  end

  def website_rollout_description_for(website)
    Distillator::RolloutCopy.description(website&.distillator_mode)
  end

  def website_rollout_backend_for(website)
    operator_active_backend_label(website)
  end

  def website_webpages_filter_path(website, extra_params = {})
    webpages_path({ seedurl: website.seedurl }.merge(extra_params).compact)
  end

  def website_webpage_summary_cell(website, summary)
    data = summary || Distillator::WebsiteWebpageSummary.empty_summary
    lines = []

    lines << content_tag(:div, link_to("#{data[:total]} total", website_webpages_filter_path(website)))
    lines << content_tag(
      :div,
      safe_join(
        [
          website_webpage_summary_metric_link(website, count: data[:public_urls], text: "#{data[:public_urls]} public", params: { url_kind: "public" }),
          website_webpage_summary_separator,
          website_webpage_summary_metric_link(website, count: data[:internal_uris], text: "#{data[:internal_uris]} internal", params: { url_kind: "internal" })
        ]
      ),
      class: "muted"
    )
    lines << content_tag(:div, website_webpage_class_summary_links(website, data[:by_class]), class: "muted")
    lines << content_tag(
      :div,
      safe_join(
        [
          website_webpage_summary_metric_link(website, count: data[:publishable], text: "#{data[:publishable]} publishable", params: { publishable: true }),
          website_webpage_summary_separator,
          website_webpage_summary_metric_link(website, count: data[:not_publishable], text: "#{data[:not_publishable]} not publishable", params: { publishable: false })
        ]
      ),
      class: "muted"
    )

    content_tag(:div, safe_join(lines), class: "webpage-summary-cell")
  end

  def website_rollout_next_step_for(website)
    website_transition_summary(website).primary_action
  end

  def website_transition_contract(website)
    @website_transition_contracts ||= {}
    return inert_website_transition_contract unless website&.persisted?

    @website_transition_contracts[website.id] ||= begin
      mode = website.distillator_mode.presence || "legacy"
      summary = website_transition_summary(website)
      readiness = website_transition_readiness(website)
      blockers = Array(readiness.blockers)
      warnings = Array(readiness.warnings)
      primary_action = website_transition_primary_action(website, mode, readiness)

      {
        current_mode: mode,
        current_mode_label: website_rollout_label_for(website),
        backend_label: website_rollout_backend_for(website),
        next_action_label: primary_action[:label],
        next_mode: primary_action[:next_mode],
        action_enabled: primary_action[:enabled],
        blockers: blockers,
        warnings: warnings,
        override_allowed: website_transition_runtime_override_allowed?,
        rollback_available: mode == "active",
        next_recommended_action: summary.primary_action,
        readiness_summary: website_transition_readiness_summary(mode, blockers: blockers, warnings: warnings),
        latest_rollout_event_summary: website_transition_latest_event_summary(website),
        latest_rollout_event: website.rollout_events.order(created_at: :desc).first,
        cache_links: website_cache_panel_links(website),
        primary_action: primary_action,
        secondary_actions: website_transition_secondary_actions(website, mode, readiness),
        navigation_links: website_transition_navigation_links(website)
      }
    end
  end

  def website_transition_runtime_override_allowed?
    Distillator::TransitionRuntime.allow_active_override?
  end

  def website_transition_readiness(website)
    @website_transition_readiness ||= {}
    @website_transition_readiness[website.id] ||= Distillator::PromotionReadiness.call(
      website: website,
      cache: website_transition_cache(website),
      evidence_by_kind: website.latest_transition_evidences_by_kind
    )
  end

  def website_transition_latest_event_summary(website)
    event = website.rollout_events.order(created_at: :desc).first
    return "No rollout events recorded yet." unless event.present?

    summary = "#{event.from_mode.presence || 'unknown'} to #{event.to_mode} on #{event.created_at}"
    summary += " | blockers: #{Array(event.readiness_snapshot['blockers']).join(', ')}" if event.readiness_snapshot["blockers"].present?
    summary += " | warnings: #{Array(event.readiness_snapshot['warnings']).join(', ')}" if event.readiness_snapshot["warnings"].present?
    summary += " | reason: #{event.reason}" if event.reason.present?
    summary
  end

  def website_show_override_copy
    "Use after manual inspection or on staging. Records current blockers and reason."
  end

  def website_cache_panel_links(website)
    website_cache_links(website)
  end

  def website_transition_summary(website)
    @website_transition_summaries ||= {}
    @website_transition_summaries[website.id] ||= Distillator::ShadowSiteSummary.call(
      website: website,
      cache: website_transition_cache(website)
    )
  end

  def website_identity_rows(website)
    [
      ["Seedurl", website.seedurl],
      ["Default language", website.default_language],
      ["Province", website.province.presence || "—"],
      ["City", website.city.presence || "—"],
      ["Graph name", website.graph_name]
    ]
  end

  def website_debug_id_label(website)
    "Website ##{website.id}"
  end

  def website_transition_report_path(website)
    distillator_shadow_report_site_path(website, anchor: "transition-report-summary")
  end

  def website_transition_status_summary(website)
    status = website_transition_status(website)
    return "Not checked yet." if status.status == :not_checked

    summary = [status.readiness_label]
    summary << "fetch #{status.fetch.to_s.humanize.downcase}"
    summary << "statements #{status.statements.to_s.humanize.downcase}"
    summary << "export #{status.export.to_s.humanize.downcase}"
    summary.join(" | ")
  end

  def website_transition_verdict_line(website)
    if website.distillator_mode == "active"
      operation = website_operation_status(website)
      return "Reviewed and accepted for this activation." if operation.reviewed_completed_comparison?

      status = operation.completed_comparison
      return "No completed comparison recorded." unless status
      return "Latest comparison passed." if status.status == :ready
      return "Comparison needs attention: #{website_transition_verdict_reason(status)}"
    end
    status = website_transition_status(website)
    "#{status.readiness_label}: #{website_transition_verdict_reason(status)}"
  end

  def website_transition_secondary_status_line(website)
    operation = website_operation_status(website) if website.distillator_mode == "active"
    status = operation ? (operation.completed_comparison || operation.comparison) : website_transition_status(website)
    [
      "Statements #{website_transition_check_state_label(status.statements)}",
      "Export #{website_transition_check_state_label(status.export)}",
      "Fetch #{website_transition_check_state_label(status.fetch)}"
    ].join(" | ")
  end

  def website_transition_evidence_summary(website)
    evidence = website.latest_transition_evidences_by_kind.with_indifferent_access
    return "No transition evidence recorded yet." if evidence.blank?

    lines = []
    fetch = evidence["fetch_parity"]
    statements = evidence["statement_delta"]
    export = evidence["export_diff"]
    lines << "Fetch parity checked #{time_ago_in_words(fetch.checked_at)} ago." if fetch&.checked_at.present?
    lines << "Statement coverage #{statements.status}." if statements.present?
    lines << "Export comparison #{export.export_diff_status.presence || export.status}." if export.present?
    lines.join(" ")
  end

  def website_transition_batch_check_path
    distillator_transition_checks_path
  end

  def website_transition_batch_check_params(website, return_to:)
    { website_id: website.id }.merge(operator_return_to_params(return_to))
  end

  def website_transition_batch_check_copy
    "Run a background comparison. A status page follows the run and opens its completed report automatically."
  end

  def website_transition_evidence_freshness_text(website)
    operation = website_operation_status(website) if website.distillator_mode == "active"
    run = operation ? operation.latest_run : website.latest_transition_run
    return "Transition check #{run.status}. Waiting for all phases to finish." if run&.status.in?(%w[queued running])

    return run.error_message if run&.status == "failed"
    if operation && (blocker = website.transition_run_blocker(run)).present?
      return blocker
    end
    latest_checked_at = operation ? operation.completed_run&.completed_at : website.latest_transition_evidence_checked_at
    return "Latest transition evidence: Not recorded yet." if latest_checked_at.blank?

    "Latest transition evidence: #{latest_checked_at}"
  end

  def website_transition_batch_status_path(website)
    website_path(website, anchor: "website-batch-jobs-transition")
  end

  def website_transition_drill_down_links(website)
    [
      link_to("Latest transition report", website_transition_report_path(website)),
      link_to("Open cache diagnostics", website_cache_diagnostics_path(website)),
      link_to(
        "Inspect publishable event pages (#{website_publishable_event_page_count(website)}, all dates)",
        website_publishable_event_pages_path(website)
      ),
      link_to("Upcoming event pages (#{website_important_page_count(website)})",
        webpages_path(seedurl: website.seedurl, scope: "all", rdfs_class: "Event", archive_state: "active"))
    ]
  end

  def website_cache_diagnostics_path(website)
    cache = website_transition_cache(website)
    return distillator_cache_path(cache) if cache.present?

    distillator_cache_index_path(term: website.seedurl)
  end

  def website_publishable_event_pages_path(website)
    webpages_path(seedurl: website.seedurl, scope: "all", publishable: true)
  end

  def website_operation_status(website)
    @website_operation_statuses ||= {}
    @website_operation_statuses[website.id] ||= Distillator::WebsiteOperationStatus.new(website: website, cache: website_transition_cache(website))
  end

  def website_publishable_event_page_count(website)
    summary = Distillator::WebsiteWebpageSummary.for_websites([website.id])[website.id] || Distillator::WebsiteWebpageSummary.empty_summary
    summary[:publishable].to_i
  end

  def website_important_page_count(website)
    website.webpages.active.event_pages.count
  end

  def website_transition_status(website)
    @website_transition_statuses ||= {}
    @website_transition_statuses[website.id] ||= Distillator::TransitionStatus.call(
      website: website,
      cache: website_transition_cache(website),
      evidence_by_kind: website.latest_transition_evidences_by_kind
    )
  end

  def normalize_website_rollout_filter(raw_mode)
    mode = raw_mode.to_s.presence
    return nil if mode.blank?
    return "unknown" if mode == "unknown"
    return "invalid_on_staging" if Distillator::TransitionRuntime.staging? && mode == "invalid_on_staging"

    allowed = %w[legacy shadow active]
    allowed.include?(mode) ? mode : nil
  end

  def website_invalid_on_staging_count
    return 0 unless Distillator::TransitionRuntime.staging?

    Distillator::TransitionRuntime.staging_invalid_rollout_mode_scope(@website_scope || Website.all).count
  end

  def website_staging_rollout_warning
    return unless Distillator::TransitionRuntime.staging?

    count = website_invalid_on_staging_count
    return if count.zero?

    "Staging requires every website to be Shadow or Active. #{count} websites are invalid on staging."
  end

  def normalize_website_cohort_filter(raw_cohort)
    cohort = raw_cohort.to_s.presence
    return nil if cohort.blank?

    Distillator::Cohorts::Registry.keys.include?(cohort) ? cohort : nil
  end

  private

  def website_transition_verdict_reason(status)
    return "all transition checks passed." if status.status == :ready
    return compact_transition_reason(status.primary_blocker) if status.primary_blocker.present?
    return compact_transition_reason(status.warnings.first) if status.warnings.any?

    "run transition batch check."
  end

  def compact_transition_reason(reason)
    reason.to_s.sub(/\ACannot activate yet:\s*/i, "")
      .sub(/\ANeeds review:\s*/i, "")
      .presence || "run transition batch check."
  end

  def website_transition_check_state_label(state)
    case state.to_sym
    when :passed, :checked
      "passed"
    when :warning
      "warning"
    when :failed
      "failed"
    when :not_evaluated
      "not evaluated"
    when :blocked_by_fetch
      "blocked by fetch"
    when :inconclusive
      "inconclusive"
    when :stale
      "stale"
    else
      "missing"
    end
  end

  def website_webpage_class_summary_links(website, by_class)
    labels = [
      ["Event", "E"],
      ["Person", "Pe"],
      ["Place", "Pl"],
      ["ResourceList", "R"],
      ["WebPage", "W"],
      ["Other", "O"]
    ]

    safe_join(
      labels.flat_map.with_index do |(bucket, abbreviation), index|
        count = by_class.fetch(bucket, 0)
        node = website_webpage_summary_metric_link(
          website,
          count: count,
          text: "#{abbreviation}#{count}",
          params: { rdfs_class: bucket },
          title: webpage_class_bucket_title(bucket)
        )

        index.positive? ? [website_webpage_summary_separator, node] : [node]
      end
    )
  end

  def website_webpage_summary_metric_link(website, count:, text:, params:, title: nil)
    css_class = ["webpage-summary-link"]
    css_class << "muted" if count.to_i.zero?

    if count.to_i.zero?
      content_tag(:span, text, class: css_class.join(" "), title: title)
    else
      link_to text, website_webpages_filter_path(website, params), class: css_class.join(" "), title: title
    end
  end

  def website_webpage_summary_separator
    content_tag(:span, " · ", class: "webpage-summary-separator")
  end

  def webpage_class_bucket_title(bucket)
    case bucket
    when "Event"
      "Event webpages"
    when "Person"
      "Person webpages"
    when "Place"
      "Place webpages"
    when "ResourceList"
      "Resource list webpages"
    when "WebPage"
      "WebPage webpages"
    else
      "Other webpages"
    end
  end

  def inert_website_transition_contract
    {
      current_mode: "legacy",
      current_mode_label: Distillator::RolloutCopy.label(:legacy),
      backend_label: website_rollout_backend_for("legacy"),
      next_action_label: "Transition unavailable",
      next_mode: nil,
      action_enabled: false,
      blockers: [],
      warnings: [],
      override_allowed: false,
      rollback_available: false,
      next_recommended_action: "Select a saved website to review transition state.",
      readiness_summary: "Transition details are unavailable until the website is saved.",
      latest_rollout_event_summary: "No rollout events recorded yet.",
      latest_rollout_event: nil,
      cache_links: {},
      primary_action: {
        label: "Transition unavailable",
        next_mode: nil,
        enabled: false,
        path: nil,
        method: nil,
        params: {},
        message: "Save the website before changing transition state."
      },
      secondary_actions: [],
      navigation_links: []
    }
  end

  def website_transition_primary_action(website, mode, readiness)
    blockers = Array(readiness.blockers)
    warnings = Array(readiness.warnings)

    case mode
    when "legacy"
      {
        label: "Move to shadow",
        next_mode: "shadow",
        enabled: true,
        path: website_path(website),
        method: :patch,
        params: { website: { distillator_mode: "shadow" } }
      }
    when "shadow"
      if blockers.blank? && warnings.blank?
        {
          label: "Promote to active",
          next_mode: "active",
          enabled: true,
          path: website_path(website),
          method: :patch,
          params: { website: { distillator_mode: "active" } }
        }
      elsif readiness.review_activation_eligible
        {
          label: "Review before activating",
          next_mode: "active",
          enabled: false,
          path: nil,
          method: nil,
          params: {},
          message: "Only review-needed parity differences remain. Use Activate after review with a recorded reason."
        }
      else
        {
          label: "Cannot promote yet",
          next_mode: "active",
          enabled: false,
          path: nil,
          method: nil,
          params: {},
          message: (blockers.presence || warnings.presence || ["Transition checks are not complete."]).join(" ")
        }
      end
    else
      {
        label: "Rollback to Legacy Wringer",
        next_mode: "legacy",
        enabled: true,
        path: website_path(website),
        method: :patch,
        params: { website: { distillator_mode: "legacy" } }
      }
    end
  end

  def website_transition_secondary_actions(website, mode, readiness)
    actions = []

    if mode == "shadow" && readiness.review_activation_eligible
      actions << {
        kind: :override,
        label: "Activate after review",
        path: activate_after_review_website_path(website),
        method: :post,
        copy: "Use when only review-needed differences remain. Records the review reason and readiness snapshot."
      }
    elsif %w[legacy shadow].include?(mode) && website_transition_runtime_override_allowed?
      actions << {
        kind: :override,
        emergency: true,
        label: "Activate anyway",
        path: activate_anyway_website_path(website),
        method: :post,
        copy: website_show_override_copy
      }
    end

    actions
  end

  def website_transition_navigation_links(website)
    [
      { label: "Website", path: website_path(website) },
      { label: "Webpages", path: webpages_path(seedurl: website.seedurl) },
      { label: "Sources", path: sources_path(seedurl: website.seedurl) },
      { label: "Cache", path: distillator_cache_index_path },
      { label: "Transition report", path: distillator_shadow_report_site_path(website) },
      { label: "Options", path: options_path }
    ]
  end

  def website_transition_recommendation_for(mode, blockers:, warnings:)
    case mode
    when "legacy"
      "Move to shadow before promoting Condenser to production."
    when "shadow"
      return "Promote to active when the current checks are satisfactory." if blockers.blank?

      "Run the transition batch job and resolve blockers before promoting."
    when "active"
      "Use rollback only if production parity regresses."
    else
      "Confirm rollout configuration before promotion decisions."
    end
  end

  def website_transition_readiness_summary(mode, blockers:, warnings:)
    return blockers.join(" ") if blockers.any?
    return warnings.join(" ") if warnings.any?

    case mode
    when "shadow"
      "Ready for active promotion."
    when "active"
      "Latest recorded checks are clear."
    else
      "Transition checks become useful after the site moves to shadow."
    end
  end

  def website_transition_cache(website)
    @website_transition_caches ||= {}
    @website_transition_caches[website.id] ||= Distillator::ShadowReportQuery.latest_cache_for_website(website)
  end
end
