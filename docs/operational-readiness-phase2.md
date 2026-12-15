# Phase 2 — operational readiness checkpoint

This branch starts at Phase 1 `5cb0a4671afb6cf5b6c7a96cee154dbd3606239f` and retains the Source-selection amendment `44e454087c8d76fecbbc3f86ce3a43b2a1f345ed`. PR #76 remains separate.

## Qualification status

**INCONCLUSIVE / NOT RUN.** The execution environment failed to start with `environment_offline`. No Phase 2 Rails, JavaScript or browser results exist. The earlier local PostgreSQL attempt failed before schema setup; it is not passing evidence. Earlier uncommitted work under `/tmp/condenser-phase2` cannot be inspected while the environment is offline. Do not assume it survived. Recover it separately before reconciling local changes.

Changes in this checkpoint are draft code, with regression tests awaiting execution. No staging/production reads, writes, refreshes, Sidekiq/Redis changes, publication, deployment or merge were performed. No operational Website designation was changed.

## Selected work and retained corrections

Normal RefreshRunner processing now requests operational Source selection before creating PageFetch. Existing Statement `selected_individual` is authoritative for that record; the Source default initializes a missing Statement only. Protected manual values do not trigger source execution. Language applicability remains owned by the existing Source inventory. Diagnostic callers can still inspect unselected Sources; saved failures, values and provenance are not erased.

This also prevents an unrelated unselected rendered Source from changing shared acquisition requirements. A selected dependency failing remains a selected-extraction failure. This checkpoint is not proof that every downstream validation, Health, pairing or export gate satisfies the invariant: those paths still need the focused/full qualification matrix.

The existing optional-empty Event check, authenticated publisher absence assertions, usable physical Location alternative and last-good protection in StatementsHelper are unchanged. Do not replace them with broad empty-result success.

Keep these outcomes separate:

| Evidence | Meaning | Does not establish |
|---|---|---|
| Acquisition | An authentic document attempt and its provider/status/time | Successful extraction or publication eligibility |
| Extraction execution | Selected DSL completed or failed, with retained diagnostics | Accurate or complete saved content |
| Statement quality | Effective selected values, manual protection, review state | Acquisition freshness |
| Publication eligibility | Existing identity and required-property rules | Successful delivery |
| Cycle completion | Every registered obligation reached its terminal outcome | Publication unless independently authorized and delivered |

## Explicit recovery of historical blocked cycles

The operator reports four historical blocked cycles and seven Sidekiq retries, some retried 18 times. Exact IDs, source revisions, queue payloads and current worker state have not been provided or inspected here. These are reported historical incidents, not independently observed fresh failures. Do not indiscriminately retry, mark tasks successful, delete queue sets or reset pacing profiles.

**Do not use the draft recovery method in Staging until its tests pass and the operator approves the exact operation.**

The intended procedure is:

1. Export a private read-only snapshot of the exact cycle IDs, Website IDs, creation/update times, root-queue completion, task statuses, original errors and retry linkage. Identify whether each retry carries the same `distillator_refresh_cycle_id`. Preserve job payloads privately; do not commit them.
2. Establish the current deployed source, pacing OFF, independent environment publication protection and worker state. Distinguish a queued retry from a currently executing task. An unscoped legacy export is not safe to infer from its seedurl alone.
3. Inspect selected execution failures separately from unselected diagnostics. Preserve original attempts and last-good values. Do not reclassify historical incidents as current solely because an old retry remains present.
4. For each obsolete blocked/failed cycle, explicitly retire its publication obligation with actor, reason and the exact inspected `updated_at`. The new `retire_without_publication!` method acquires the same root/task execution leases, refuses active work or stale inspection and records a durable cancellation receipt including the prior error. It marks unfinished tasks and their deferred records cancelled; it does not mark them successful or publish.
5. Verify the cycle is cancelled, successful task evidence and original job payloads/errors remain, stale job delivery does not fetch or acquire descendants, task retry is refused and an old export claim is a no-op. If an execution lease is held, stop and inspect; do not force it.
6. Only after those checks, an operator may separately remove the exact linked Sidekiq retries, preserving their private snapshot. No queue-management script or Redis mutation is included in this checkpoint.
7. Start a separately identified refresh-only operation once that operation is implemented and qualified. Its completion must never reconcile or release the retired cycle. This last refresh-only contract remains an outstanding acceptance gate.

New recovery code uses existing cycle/task records and execution locks; no database migration is needed. Cancellation is distinct from refresh completion and from external withdrawal. Existing published RDF is untouched.

## Acquisition provenance finding — separate correction

Reported hundreds of `redirect_changed` entries are not independently counted here. The inspected compatibility code sends the requested publisher URL through `use_wringer`, calls `agent.get(wringer_url)`, then derives metadata through `FetchService.fetch_metadata`. That makes the reported transport/publisher confusion plausible, but this inspection alone does not establish every affected row's cause.

Preserve three distinct fields: logical/requested publisher URL; service/transport endpoint; verified final publisher URL. A service endpoint is not a publisher redirect. Unknown publisher destination must remain unknown, not be replaced with the requested URL as fake proof of no redirect. Do not rewrite saved historical evidence or count transport-only changes as verified publisher redirects. A separate transport-provenance correction and controlled regression test are required; neither is implemented or qualified here.

## Pacing and refreshed baseline

Issue #77 is explicitly deferred. Pacing remains OFF. No transport wrapper, learned rate, host profile or mode is changed here. Affected Shadow comparisons and contaminated learned profiles are excluded from migration qualification. Controlled Deferred objects in recovery tests exercise existing job-state safeguards; they do not qualify real pacing transport.

The operator independently started the December 14 Staging refresh, ResourceLists first and webpages afterward. Do not start another refresh. When its saved results are available, record the deployed source and configuration, exact operation/cycle IDs, start/end times, per-stage outcomes, changed selection/configuration and before/after Health. Separate new failures from older open incidents. No resulting Staging evidence was available to this checkpoint.

## Resume and acceptance order

1. Recover the environment and any surviving local work, fetch the current branch and compare it with the ledger.
2. Initialize a NEW disposable PostgreSQL 17 test database matching this checkout; preserve evidence databases. This environment previously refused Unix socket creation, so use PostgreSQL `unix_socket_directories = ''` and the guarded runner's loopback TCP mode where needed.
3. Run focused regression through `bash script/run_local_tests.sh --db footlight_condenser_phase2_test --pghost 127.0.0.1 --pgport 5548 -- test/services/statements/operational_source_selection_test.rb test/jobs/obsolete_refresh_recovery_test.rb test/services/statements/refresh_webpage_statements_service_test.rb test/jobs/adaptive_refresh_test.rb test/jobs/consolidated_refresh_completion_test.rb`.
4. Qualify active/inactive admission and descendants, explicit refresh-only completion, environment protection, single-operation inactive publication override, cross-Website dependencies and historical recovery. Include failing unselected Dates cases in every changed gate.
5. Then continue refreshed-evidence Health prioritization, the compact Website workspace, read-only inventory and optional bounded relationship navigation.
6. Finish guarded full Rails, JavaScript and actual browser acceptance against the final source. Keep this PR draft. No Phase 3 audit, persistent flags, auto-review or AI review is authorized.

## Operator test follow-up (2026-12-14)

At `f2b919d5`, the operator reported 41 focused tests / 220 assertions, zero failures/errors/skips. The full run after building JS assets reported 3,965 runs / 25,747 assertions, seven failures, zero errors, one skip. All seven failures occur in the existing ResourceLists::WebpageAcquisitionTest Dates existence assertion. The new selection filter excluded independent shared evidence on pending non-default-language Events. This checkpoint restores that evidence path without promoting it to selected or making its failure operationally blocking. Compatible document acquisition is shared; additional rendered evidence cannot change selected acquisition. Existing acceptance tests are unchanged; three targeted tests added. This correction is NOT YET RUN. Pacing remains alpha/off; controlled evidence-only deferral handling is not pacing qualification.

## Scheduled activity checkpoint (2026-12-14)

Operator full-suite result following `2c5cafc5`: 3,968 runs, 25,899 assertions, 0 failures/errors, 1 skip, line 92.26%, branch 74.78%. Reported in PR #78 comment 7720223431; exact checkout SHA inferred from sequence. This checkpoint adds scheduled-cycle activity admission and transactional retirement of old scheduled cycles on ordinary Website activity changes. It preserves schedule settings, existing published data and diagnostic evidence. Active root/task leases or exporting cycles refuse activity changes rather than silently cancel in-flight work. New task admission checks cycle state under row lock; deferred and queued work cannot revive a cancelled cycle. Active target cycles may use an inactive ResourceList owner. Explicit internal refreshes without a cycle remain available.

Seven new activity tests are authored, NOT RUN. This is not yet the complete operational policy: independent preprocessing dispatch and other autonomous entry points, unscoped legacy export authorization, environment guard, single-operation override and refresh-only cycle type still require qualification. Use ordinary validated Website updates for activity transitions; direct SQL/update_all/update_columns bypass the transition callback and are not authorized operational transition mechanisms. A normal reactivation retires old scheduled cycles, including legacy cycles on inactive sites. No schema change, deployment or operational data changes.

## Publication boundary checkpoint (2026-12-14)

Operator Rails qualification after `e525a526`: focused 10/50 green; full 3,976 runs, 25,935 assertions, 0 failures/errors, 1 skip, line 92.08%, branch 74.78% (PR #78 comment 7721609573). This checkpoint blocks the existing production S3 and Databus write endpoints outside Rails Production; no Staging/QA bypass. Internal JSON-LD generation remains independent. Non-production scheduled cycle completion is recorded as `completed_without_publication`, not exported or a retryable delivery failure. Legacy step-by-step operations use actual artifact identity and validated path segments, and serialize with Website activity transitions. Old unscoped export jobs are refused; explicit active-site POST requests create an identified ready cycle and cannot adopt an incomplete obligation. Old GET links lead to read-only inspection. Seven job/service and two route regression cases plus one additional Databus controller test are NOT RUN. The existing missing-params Databus test now asserts forbidden with no external request. Explicit inactive override is deliberately not implemented in this schema-free checkpoint; next step is durable, single-operation authorization. Independent preprocessing and refresh-only orchestration remain outstanding. No deployment or operational changes.

## Inactive publication override checkpoint (2026-12-15)

Operator confirmed tests good after `b2da9d3b` (PR #78 comment 7722352665; exact final counts not supplied). Added a JSONB authorization receipt on the individual refresh cycle, not the Website. Only an explicit inactive override with an authenticated actor and nonblank reason can create it; Production and non-QA admission is mandatory. A ready override expires after 24 hours if not claimed; no scheduler re-enqueue. Atomic claim is restricted to the exact issued job ID and binds the authorization to its execution; both delivery boundaries recheck environment, Website and claimed operation. A failed or uncertain delivery consumes the authorization; inspect/retire it before requesting a new one. Activity transitions cancel pending overrides and preserve the receipt. The existing shared HTTP Basic identity is the recorded actor, not proof of an individual operator identity. Seven new tests NOT RUN. New migration 20261215010000; schema snapshot updated to match intended column, not generated in a runtime here. Use only guarded disposable test database initialization. No deployment or operational writes.

## Autonomous preprocessing activity checkpoint (2026-12-15)

Operator qualification at `256fa1f5`: 20/126 focused and 3993/26034 full Rails, zero failures/errors, one existing skip (PR #78 comment 7722748561). Preprocessing dispatch, queued execution, activity transition retirement and standalone deferred retry admission now use a common activity policy. ResourceList policies use the explicit discovery target; other policies use their recorded owner. An operator force request remains manual (outside a tracked cycle); legacy unmarked runs are autonomous. New run JSONB records the effective Website and manual intent. Activity changes retire outstanding queued work and refuse live leases, preserving last-good results and diagnostics. Inactive autonomous freshness checks do not create or falsely resolve findings; portfolio urgency treatment remains in the Health checkpoint. Nine new tests NOT RUN. Migration 20261215020000 requires a guarded disposable test schema refresh; snapshot updated by inspection, not runtime regeneration. No operational database or deployment changes.

## Refresh-only orchestration checkpoint (2026-12-15)

Operator qualification at `aa96fcae`, schema 20261215020000: 4,002 runs, 26,085 assertions, 0 failures, 0 errors, 1 existing skip; line coverage 92.24%, branch 74.83%. Guarded disposable database reset succeeded. These results qualify the nine preprocessing activity cases, not the changes below.

Explicit POST refresh-only requests create a separate, immutable operation kind. Existing publication cycles retain the publish default. The existing one-open-cycle index is retained: inspect/retire an obsolete blocked or failed cycle explicitly before starting; never adopt it. Explicit internal refresh is permitted for inactive and QA Websites without advancing the autonomous last_refresh clock or granting publication. Activity transitions cancel pending work. Stage one tracks ResourceList acquisition/import/reconciliation, historical maintenance and descendants; after all registered tasks succeed, reserve a tracked stage-two job, deliver it after the reservation transaction commits, then enqueue remaining operational non-ResourceList webpages. Already reserved exact one-argument webpage tasks are not duplicated; their actual outcomes remain gates. Historical Events stay excluded. Failed/deferred/missing deliveries are not success. Successful explicit refresh ends as completed_without_publication with no delivery error, distinguished from a non-production publication attempt by operation_kind. Export claim refuses this kind regardless of state or receipt. Explicit preprocessing dependencies are bound to the same effective Website and cycle; standalone autonomous admission remains unchanged. The existing preprocessing Website/policy locks surround admission or retry bookkeeping only; Runner releases them before DSL execution (statement transaction remains for last-good protection). No new long-running lock introduced by the refresh-only change.

Migration 20261215030000 and schema updated by inspection. New tests NOT RUN; local guarded reset then focused/full Rails required. No JS/browser or operational qualification claimed. POST endpoint is available, compact UI controls and Health projection remain later work. No deployments, external publication, staging/production writes, or pacing changes.

## Scheduled Artsdata acknowledgement watchdog (2026-12-15)

Operator Rails qualification at `93b380d7`: 4013 runs, 26168 assertions, 0 failures/errors, 1 existing skip; line 92.09%, branch 74.86%. Refresh-only changes are Rails-qualified, browser/integrated acceptance pending.

Shared read-only deadline assessment evaluates configured cadence and the retained successful Artsdata import callback (204), regardless of actual scheduler execution or monitoring settings. Grace is two elapsed hours from the scheduled timestamp, crossing calendar midnight. A prior matured deadline remains overdue during the next slot's grace; late acknowledgement clears current attention, not historical evidence. The stored UTC clock is placed on the intended Rails-zone calendar date, using the scheduling marker to anchor the interval. Existing scheduler UTC-hour/day-boundary comparison is not changed; near-midnight/DST alignment with actual scheduler execution still needs integrated acceptance. No dataset-specific callback lineage is asserted. No new obligations for inactive, unscheduled, QA or non-production sites. The live dashboard, Website Health/reliability, portfolio operations, Artsdata accounting, saved reports and monitored incidents share this calculation. Existing hourly scheduler task audits before scheduling; daily digest also audits; detection on read is immediate, persisted incident detection depends on the audit cadence. No new external delivery or mail outside existing digest. Tests authored NOT RUN; no schema change.

## Optional extraction does not gate Event publication (2026-12-15)

Operator qualification of previous watchdog at `8410d782`: 4020 runs, 26199 assertions, zero failures/errors, one existing skip. Before staging migration the operator observed cycles #2 Marais (52 failed), #3 COGECO (32), #4 Petit Théâtre (22), #7 Danse Danse (7); 113 generic extraction failures, seven tracked retries and six independent retries (five invalid ResourceList inputs and one malformed Date). The old failure receipt does not prove every individual cause.

Event optionality is derived from the actual Title/Dates/Location-or-VirtualLocation requirement, not a list of optional labels. Selected optional Sources execute after required work, with compatible or isolated rendered acquisition; failed optional results/aborts are diagnostic and cannot veto cycle completion. Empty optional literal and observed explicit blank representations are accepted non-destructively, and unknown results/last-good-to-empty retain failure provenance. Manual Statement overrides stay untouched. Semantic blanks are filtered before RDF conversion, including empty JSON arrays/strings/null. Required publishability and genuine acquisition/DB infrastructure failures retain their gates; ResourceList input integrity, preprocessing dependencies, and identity conflicts are not bypassed. Tests authored NOT RUN. No schema change, no staging changes, no retry deletion.

## Event-level publication isolation (2026-12-15)

A required-field extraction error on an individual Event is not a Website-wide publication veto. A tracked Event webpage job returning extraction errors receives terminal `completed_with_issues` and a bounded diagnostic receipt; the cycle waits for every registered task, accepts this terminal outcome, and preserves the evidence. It does not certify the failed acquisition, erase last-good values, or retry the completed task. Refresh-only never authorizes delivery. Health and portfolio reports distinguish the issue count from blocking failures. Known PostgreSQL data-value rejection during an operational Event Statement save is isolated in a savepoint; database connectivity and other unknown exceptions are not suppressed. Non-Event discovery, infrastructure and admission safeguards remain strict.

Export still applies independent saved-value publishability rules per RDF identity (including semantic empty required caches). Last-good usable reviewed values remain eligible; an ineligible identity is omitted individually. Delivery-mode graph assembly excludes known identity-local selected ownership conflicts and EventSeries cardinality failures, with structured logging and an export cycle receipt. Strict diagnostic/baseline generation remains strict; a systemic SPARQL failure or every eligible Event failing conversion still prevents upload. The existing Databus publication is a full graph replacement; exclusion can remove that identity from downstream current data, so verify last-good retention and review exclusion receipts in integrated acceptance. No external delivery was performed. Tests authored, NOT RUN; no schema migration. The mixed-event test exercises actual selection, graph serialization and mocked S3/Databus boundaries. The previous optional-extraction commit is also awaiting operator qualification.

## Read-only operational Website inventory

At `afd9bcea`, the operator reported 17 focused tests / 128 assertions passing. At `5ad8080b`, focused results were 45 / 300 with two fixture errors; test-only corrections at `27dc30aa` await rerun. `850971a2` codifies the hard publication invariants in AGENTS.md. Do not treat the candidate as Staging-qualified.

Open Websites → Operational inventory (GET /websites/operational_inventory; CSV and JSON available). The complete saved population is independent of dashboard filtering: activity designation, configuration readiness, actual scheduler predicate, monitoring flag, transition mode, cohort memberships, QA/test/template classification and operational portfolio eligibility remain separate. Last scheduling marker, latest cycle state/task counts/completion and retained successful artifact acknowledgement are independent observations, not proof of current source freshness or dataset lineage. CSV/JSON can be retained before/after migration. No activity change, fetch, queue action or publication occurs. No new migration. Three regression tests authored, not run. This does not implement population refresh, Health redesign or browser acceptance. The inventory is a read-only saved observation, not an atomic database snapshot while workers run.

## Operational population refresh-only

Operator full regression at `65283e6d`: 4036 runs / 26336 assertions, zero failures/errors, one existing skip; line 92.28%, branch 74.86%. Website inventory and Event isolation Rails-qualified at that checkpoint. The new population action uses the existing operational portfolio scope (active non-template/non-test, includes unscheduled). Read-only preview then explicit POST confirmation of exact IDs; stale scope rejected before dispatch, per-site locked recheck. One independent refresh-only cycle per eligible site; existing open obligations reported unchanged. Root queue failure is accounted per site, and does not cancel unrelated work. Result identifies cycle IDs and dispatch outcomes, not completion or delivery. No new group persistence: retain returned dispatch receipt and inspect individual durable cycles in inventory. Dispatch is synchronous (roots only); large populations may require a future durable asynchronous dispatcher. No external publication, new migration, or live request performed. Three tests authored, not run.

## Refreshed-evidence Health and inactive readiness

Website Health and portfolio operations now share a bounded saved refresh-cycle/task observation: blocked, delayed and stale processing evidence is P0, distinct from P1 delivery and P4 completed Event extraction issues. A scheduling marker or manual publication without refresh tasks cannot certify refresh completion. Recent processing completion is not a proof of fresh publisher acquisition or Artsdata acknowledgement. Existing five-dimensional measurements and detailed findings remain intact. Explicit inactivity suspends automatic schedule/freshness obligations without clearing settings; Website operational attention becomes readiness-only (observed severity retained), and the active portfolio continues excluding inactive Websites. Next diagnostic considers actual P0/P1 operational findings before lower-level remediation. No automatic refresh or designation change. Five new Health regressions authored, not run. Source-level freshness and group-level cause attribution remain limited to independently retained evidence; no suspected cause is asserted. Dashboard/workspace presentation, navigation, real staging/browser acceptance and midnight scheduler parity remain outstanding.
