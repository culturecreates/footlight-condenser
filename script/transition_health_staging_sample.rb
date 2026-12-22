# frozen_string_literal: true

# Compatible with the frozen Phase II staging baseline as well as Phase III.
# Execute from the local file via a staging runner; no deployment required.
require "json"

abort "Not staging" unless Distillator::TransitionRuntime.staging?
connection = ActiveRecord::Base.connection
abort "Unexpected database" unless connection.select_value("SELECT current_database()") == "d58mkl58dh1jp7"
abort "Existing transaction" if connection.transaction_open?

snapshot = ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  connection.execute("SET TRANSACTION READ ONLY")
  connection.execute("SET LOCAL statement_timeout = '30s'")
  abort "Read-only guard failed" unless connection.select_value("SHOW transaction_read_only") == "on"
  now = Time.current
  ids = [114, 140, 5, 15, 88]
  sites = Website.where(id: ids).index_by(&:id)
  abort "Missing sample Website" unless sites.size == ids.size
  selected = ids.map { |id| sites.fetch(id) }
  seeds = %w[placedesarts-com amphitheatrecogeco-com dansedanse-ca co-motion-ca burlingtonpac-ca]
  abort "Unexpected Website identity" unless selected.map(&:seedurl) == seeds
  eligible = Health::PortfolioScope.select(selected)
  central = Health::CentralActionRanks.capture(eligible, as_of: now)
  portfolio = Health::PortfolioOperations.call(websites: eligible, as_of: now)
  campaign = Distillator::RefreshCycle.where(id: 15..54).order(:id).to_a
  abort "Unexpected campaign" unless campaign.size == 40 && campaign.map(&:website_id).uniq.size == 40 && campaign.all?(&:refresh_only?)
  cutoff = campaign.map(&:created_at).min
  issue_fields = %i[code priority effective_priority state observed_at affected_count affected_unit affected_webpages attention_rank]
  safe_code = ->(value) { value if value.is_a?(String) && value.match?(/\A[a-z0-9_]{1,80}\z/) }
  phase_summary = ->(e) do
    d = e.details.to_h
    data = { id: e.id, kind: e.check_kind, status: e.status, checked_at: e.checked_at,
      selected: d["representative_webpage_count"], reason: safe_code.call(d["reason"]) }
    case e.check_kind
    when "fetch_parity"
      rows = Array(d["representative_url_results"]).select { |r| r.is_a?(Hash) }
      data.merge!(recorded_rows: rows.size, distinct_recorded_urls: rows.filter_map { |r| r["url"].presence }.uniq.size,
        fetch_basis: safe_code.call(d["fetch_basis"]), candidate_count: d["candidate_webpage_count"],
        eligible_count: d["selected_candidate_tier_count"],
        recorded_outcomes: rows.group_by { |r| [safe_code.call(r["fetch_status"]), safe_code.call(r["legacy_lookup_status"])] }
          .map { |key, group| [*key, group.size] })
    when "statement_delta"
      artifacts = Array(d["statement_artifacts"]).select { |r| r.is_a?(Hash) }
      data.merge!(reported_compared_pages: d["compared_webpage_count"], value_stage: safe_code.call(d["value_stage"]),
        artifact_count: artifacts.size,
        artifact_groups: artifacts.group_by { |r| [r["source_id"], r["property_id"], r["verdict"].to_s.match?(/\A[A-Z0-9_]{1,80}\z/) ? r["verdict"] : nil] }
          .map { |key, group| [*key, group.size] })
    when "export_diff"
      data.merge!(graph_diff_performed: d["graph_diff_performed"], export_compared: d["export_compared"],
        added: e.rdf_added_count, removed: e.rdf_removed_count)
    end
    data
  end
  rows = selected.map do |site|
    report = Health::Assessment.call(website: site, as_of: now)
    pre = site.transition_runs.current_checks.where("requested_at < ?", cutoff)
    completed = pre.completed.where("completed_at < ?", cutoff).order(completed_at: :desc, id: :desc).limit(3).to_a
    failed = pre.where(status: "failed").where("completed_at < ?", cutoff).order(completed_at: :desc, id: :desc).first
    latest = pre.order(id: :desc).first
    runs = ([latest, failed].compact + completed).uniq(&:id).map do |r|
      terminal = r.completed_at.present? && r.completed_at < cutoff && r.status.in?(%w[completed failed])
      row = { id: r.id, status: r.status, requested_at: r.requested_at, completed_at: r.completed_at, terminal_before_campaign: terminal }
      next row unless terminal
      error = r.progress["discovery_error"]
      row.merge(phase: safe_code.call(r.progress["phase"]), discovery_error: error.is_a?(Hash) ? {
        webpage_id: error["webpage_id"].is_a?(Integer) ? error["webpage_id"] : nil,
        reason: safe_code.call(error["reason"]), next_action: safe_code.call(error["next_action"]) } : nil,
        discovery_blocker_count: Array(r.progress["discovery_blockers"]).size,
        receipts: r.transition_evidences.where(website_id: site.id, checked_at: ..r.completed_at).order(:id).map(&phase_summary))
    end
    cycle = campaign.find { |c| c.website_id == site.id }
    primary = central[:primary][site.id]
    acquisition = report[:acquisition_observation]
    { website_id: site.id, name: site.name, mode: site.distillator_mode, business_importance: site.business_importance,
      client: site.business_client?, health: { dimensions: report[:dimensions].transform_values { |d| d[:state] },
        cohorts: report[:cohorts], confidence: report[:confidence].slice(:inspected_webpages, :scope_webpages, :complete_sample),
        pipeline: report[:pipeline].slice(:total_saved_event_pages, :active_event_pages, :archived_event_pages, :current_resolved_events,
          :current_requirements_met, :current_requirements_missing),
        operational_issues: report[:operational_issues].map { |i| i.slice(*issue_fields) } },
      pre_campaign_transition_runs: runs, transition_observation: report[:transition_observation],
      refresh: report[:refresh_observation]&.except(:issue),
      campaign_cycle: cycle && { id: cycle.id, status: cycle.status, stage: cycle.refresh_stage, created_at: cycle.created_at,
        completed_at: cycle.completed_at, tasks: cycle.tasks.group(:status).count,
        failed_tasks: cycle.tasks.where(status: "failed").order(:id).map { |t|
          args = t.job_payload["arguments"]
          first_id = args.first if args.is_a?(Array) && args.first.is_a?(Integer)
          { id: t.id, job: t.job_class,
            webpage_id: (first_id if t.job_class == "RefreshWebpageJob"),
            lifecycle_run_id: (first_id if t.job_class == "StoredEventLifecycleJob"),
            scope: (args[1] if t.job_class == "RefreshWebpageJob" && args.is_a?(Array) && %w[event resource_list].include?(args[1])) }
        } },
      acquisition: acquisition.slice(:basis, :current_origin_health, :events, :resource_lists, :blocked_fetches)
        .transform_values { |v| v.is_a?(Hash) ? v.except(:failed_attempt_breakdown) : v },
      delivery: report[:delivery_expectation]&.slice(:state, :scheduled_at, :deadline, :last_successful_import_at),
      central_primary: primary && { code: primary.code, priority: primary.priority, category: primary.category },
      central_actions: central[:actions].fetch(site.id, []).map { |a| { code: a.code, priority: a.priority, category: a.category } },
      portfolio_findings: portfolio[:findings].select { |i| i[:website_id] == site.id }.map { |i| i.slice(*issue_fields) } }
  end
  # The specific ResourceList failures reported by the operator. No values,
  # DSL, HTML, URLs, raw error messages, or full fetch provenance.
  target_pages = { 120810 => 15, 23507 => 88 }
  lists = target_pages.map do |id, target_id|
    page = Webpage.find_by(id: id)
    next({ webpage_id: id, state: "missing" }) unless page
    target = page.discovery_target_website || page.website
    next({ webpage_id: id, state: "identity_mismatch" }) unless target.id == target_id && page.rdfs_class.name == "ResourceList"
    statements = page.statements.joins(source: :property).order(:id).pluck(:id, :source_id, "properties.id", "properties.label",
      :selected_individual, :manual, :status, :cache_refreshed,
      Arel.sql("fetch_provenance #>> '{attempt,recorded_at}'"),
      Arel.sql("fetch_provenance #>> '{attempt,result}'"),
      Arel.sql("fetch_provenance #>> '{attempt,primary,result}'"),
      Arel.sql("fetch_provenance #>> '{attempt,primary,backend}'"))
    { webpage_id: id, website_id: target.id, state: "recorded",
      statements: statements.map { |v| %i[id source_id property_id property selected manual status cache_refreshed attempt_at attempt_result primary_result primary_backend].zip(v).to_h } }
  end
  { captured_at: now.iso8601(6), environment: Rails.env.to_s, database: "d58mkl58dh1jp7",
    basis: "staging_current_stored_evidence", campaign_cutoff: cutoff, campaign_status_counts: campaign.group_by(&:status).transform_values(&:size),
    selected_count: rows.size, sites: rows, target_resource_lists: lists,
    limitations: ["Phase II-compatible retained phase summaries; reported counts are not newly qualified Phase III findings.",
      "No refresh or Transition run initiated; active campaign state can change after capture.",
      "No global ranking positions, current publisher verification, or same-cause conclusion."] }
end
puts JSON.pretty_generate(snapshot.as_json)
