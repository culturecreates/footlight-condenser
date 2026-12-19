# Phase III — staging Transition/Health cross-validation

Linked audit: [Transition evidence reliability and Health integration](transition-health-audit-2026-12-16.md). Static review anchor `d97477dfea890ebd78869efab0eb885dd5c94bdd`. Read-only preparation; no new Transition executions during the population campaign.

## Recorded experiment

T0 (Dec 15, 2026 EST): ranking audit #4, 23:53:24, 40 operational Websites, eight ranked findings, zero reported ranking violations, 40 Central recommendations, eight shared comparisons consistent; one BI zero; 92 Central-only/unmapped rows. Comprehensive Health report #2, 23:53:57–23:54:14, 38/38 Event Websites, zero unavailable. Different scopes; no independent publisher inventory or semantic proof. Deployed revision not established by reports. Operator console confirmed staging and publication disallowed; worker revision not independently verified.

Operator explicitly retired historical publish cycles #2 (Marais), #3 (Cogeco), #4 (Vieux Noranda), #7 (Danse Danse), Dec 16 around 00:00:51 EST. Receipt outcome 113 cancelled previously outstanding tasks, 37 succeeded preserved. Administrative retirement is not extraction recovery. Intervening cycles #13/#14 left open state before population dispatch; exact outcomes and operation kinds to verify separately.

Population refresh receipt: 40/40 accepted, cycles #15–54, all refresh_only (operator console confirmed). Accepted != completed. Initial observation 39 running / 1 blocked; later 38 running / 2 blocked. Co-motion cycle #17 task #359 RL webpage #120810; Burlington #18 task #360 RL webpage #23507: generic "Webpage refresh reported extraction errors". No root cause established. Danse #15, Vieux #34, Cogeco #37, Marais #43 running at that observation. No intervention authorized by this procedure.

## Capture procedure

Use the actual staging Rails console, not production. First finish/observe the ongoing campaign; capture progress at intervals without requeuing or altering settings. The following is a prepared, unexecuted read-only query, inspected against the review revision's schema and services. Run as a single console block outside any existing transaction. A repeatable-read read-only transaction prevents accidental database mutation and gives one consistent snapshot; keep it short. Do not use a sandbox transaction as a substitute for read-only. No raw Statement values, HTML, full job payloads or raw exception messages in the summary. Do not paste secrets or private contents. If any guard or schema query fails, stop and report the error; do not repair or reset.

```ruby
raise "Not staging" unless Distillator::TransitionRuntime.staging?
raise "Unexpected database" unless ActiveRecord::Base.connection.select_value("SELECT current_database()") == "d58mkl58dh1jp7"
raise "Existing transaction" if ActiveRecord::Base.connection.transaction_open?

snapshot = ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  ActiveRecord::Base.connection.execute("SET TRANSACTION READ ONLY")
  cycles = Distillator::RefreshCycle.where(id: 15..54).includes(:website).order(:id).to_a
  raise "Unexpected campaign" unless cycles.size == 40 && cycles.map(&:website_id).uniq.size == 40 && cycles.all?(&:refresh_only?)
  cutoff = cycles.map(&:created_at).min
  # Preserve both the latest attempted pre-campaign run and up to three completed
  # current checks. This is a bounded first pass, not exhaustive historical mining.
  sites = cycles.map do |c|
    site = c.website
    prior = site.transition_runs.current_checks.where("requested_at < ?", cutoff)
    latest = prior.order(requested_at: :desc, id: :desc).first
    completed = prior.completed.where("completed_at < ?", cutoff).order(completed_at: :desc, id: :desc).limit(3).to_a
    runs = ([latest].compact + completed).uniq(&:id).map do |r|
      # A run requested before cutoff but still running then is not pre-refresh evidence.
      terminal_before = r.completed_at.present? && r.completed_at < cutoff && %w[completed failed].include?(r.status)
      data = { id: r.id, requested_at: r.requested_at, completed_at: r.completed_at,
        status_now: r.status, terminal_before_campaign: terminal_before, options: r.check_options }
      next data unless terminal_before
      data[:discovery_error] = r.progress.fetch("discovery_error", {}).to_h.slice("webpage_id", "reason", "next_action")
      data[:discovery_blocker_count] = Array(r.progress["discovery_blockers"]).size
      data[:phases] = r.transition_evidences.where("checked_at < ?", cutoff).order(:check_kind, :id).map do |e|
        d = e.details
        row = { id: e.id, kind: e.check_kind, status: e.status, checked_at: e.checked_at,
          reason: d["reason"], selected: d["representative_webpage_count"] }
        case e.check_kind
        when "fetch_parity"
          f = Distillator::TransitionFetchSummary.call(fetch_details: d, statement_details: {})
          row.merge!(fresh_both: f.fresh, attempted: f.attempted, condenser_available: f.condenser_succeeded,
            wringer_available: f.wringer_available, paired: f.paired,
            row_count: Array(d["representative_url_results"]).size,
            issues: f.issues.group_by { |i| [i[:backend], i[:code]] }.map { |k,v| [*k, v.size] })
        when "statement_delta"
          a = Array(d["statement_artifacts"])
          row.merge!(compared: d["statements_compared_count"], compared_pages: d["compared_webpage_count"],
            artifacts: a.group_by { |v| [v["source_id"], v["property_id"], v["language"], v["verdict"],
              v.dig("legacy_error", "error_type"), v.dig("condenser_error", "error_type")] }.map { |k,v| [*k, v.size] },
            shared_failures: d["shared_extraction_failure_count"], slowest_sources: d["slowest_sources"])
        when "export_diff"
          row.merge!(graph_diff_performed: d["graph_diff_performed"], export_compared: d["export_compared"],
            added: e.rdf_added_count, removed: e.rdf_removed_count, performance: d["performance"])
        end
        row
      end
      data
    end
    { website_id: site.id, name: site.name, mode_now: site.distillator_mode,
      cycle: c.id, status: c.status, stage: c.refresh_stage, created_at: c.created_at, completed_at: c.completed_at,
      tasks: c.tasks.group(:status).count,
      failures: c.tasks.where(status: "failed").order(:id).map { |t|
        args = t.job_payload["arguments"]
        { id: t.id, job: t.job_class, first_id: (args.first if args.is_a?(Array) && args.first.is_a?(Integer)),
          scope: (args[1] if args.is_a?(Array) && %w[event resource_list].include?(args[1])) }
      }, prior_runs: runs }
  end
  { captured_at: Time.current.iso8601(6), campaign_cutoff: cutoff.iso8601(6),
    cycle_counts: cycles.group_by(&:status).transform_values(&:size),
    autonomous_cycles: Distillator::RefreshCycle.where(id: [13,14]).pluck(:id, :website_id, :operation_kind, :status, :completed_at),
    sites: sites }
end
pp snapshot[:cycle_counts]
pp snapshot[:autonomous_cycles]
pp snapshot[:sites].map { |s| s.except(:prior_runs) }
```

Inspect a limited subset of prior summaries at a time (no extra database calls):

```ruby
pp snapshot[:sites].select { |s| [5,15,88,134,140,171].include?(s[:website_id]) }
```

For all Websites, use the retained `snapshot` summary or print small batches, e.g. `pp snapshot[:sites].slice(0, 10)`. Do not confuse absence of a failure artifact with success. This query records report groups and counts, not the exact matching sample identities, current Source configuration, or exhaustive historical recurrence. It is a first-pass triage only; follow specific evidence IDs in the existing reports to obtain exact URL/Source scope and compare with operational receipts. No automatic ranking update. Run a new snapshot after actual campaign processing has settled; queued/running/retry work and blocked obligations are distinct, and blocked can coexist with still-progressing independent jobs.

## Reconciliation and acceptance

For each of the 40 cycle Websites capture T0 Health findings, latest pre-campaign attempted and completed Transition run(s), phase outcomes/coverage, current mode, affected Source/Property/webpage/RDF identity, fresh vs cached provenance, actual cycle/task status, remaining retry/deferred obligations and current post-refresh Health. Keep #13/#14 and historical cancelled cycles separate. Use exact report IDs and timestamps, not current report banners. Compare run completion times against campaign cutoff. If historical T0 configuration/serving mode cannot be reconstructed, mark unknown; current configuration is not historical proof.

Classify each comparable observation as corroborated, contradicted (same scope and equivalent acquisition/extraction context), unresolved, or not tested. Also identify missed operational problems and duplicated symptoms. Distinguish actual observed affected pages/identities, potential exposure, and evidence uncertainty. Compare the two known ResourceList failure cases first after settlement, then the four formerly blocked Websites, then remaining population. No inferred false positive merely because ordinary refresh used preserved data or a different profile. Keep diagnostic timeouts and legacy-only failures separate from current serving failures. An old report sampled only publishable Events may not test a failed ResourceList.

After processing settles, operator may explicitly request post-refresh ranking audit and comprehensive saved-evidence Health report; compare against T0 and distinguish administrative retirement from technical recovery. Inspect Sidekiq retries/deferred and running work read-only. Only after this capture should a new Transition diagnostic campaign be considered, explicitly scoped and authorized, avoiding competing requests and uncontrolled inventory mutations. Verify web/worker deployed revision when available. Do not publish in staging. Record source evidence, unknowns, elapsed operator time, interventions and test results; no claim of accepted remediation before comparable repeat evidence.

## Historical batch inventory supplied by operator (Dec 16)

The staging Recent transitions page shows most recent listed batch #32, started Nov 30 23:42:41 EST, selection Shadow/preferred: 19/19 finished, 3 passed, 16 need attention. Batch #31, Nov 30 16:38:19 EST, Active/preferred: 7/7 finished, 7 passed, 0 need attention. Earlier #15 (Nov 23) records 35/35 finished, 10 passed, 25 need attention; #14 (Nov 23) 35/35 finished, 0 passed, 35 need attention; #13 (Nov 22) 35/35 finished, 0 passed, 6 need attention; #29 (Nov 26) 21/21 finished, 0 passed, 9 need attention. Do not invent the unaccounted outcome categories from the short summary. Co-motion individual workflows #19–21 (Nov 21) show two needing attention followed by one passed. These are workflow-level records, not individual phase outcomes or a current operational health assessment. Cohorts and check profiles may differ, Websites may recur across batches, and standalone checks can be newer than the batch listing. Use exact run and phase receipts, rather than aggregating workflow totals as unique affected Websites. The history supports the value of mining longitudinal evidence; no current error classification or runtime cause established from this listing alone.
