# Condenser 2.0 — Phase III: operational efficiency

## Frozen Phase II reference

Base: `0e37594ee7e3b1af786b9fe31342e5fc36f714a8` (PR #78). Operator reports both guarded Rails stages passed (remaining 3,954 runs / 25,274 assertions, zero failures/errors, one existing skip; combined coverage 92.35% line / 74.87% branch), prior JS 112/112 and final navigation visual acceptance. No inferred combined test count. Staging deployed and migrated by operator; actual deployed revision remains unverified in audit records.

Staging T0, December 15, 2026 America/Toronto: 40 operational Websites, 11 clients, intended BI checksum 1830 (preview 39 changes, ranking UI observed; independent post-write checksum not supplied). Audits #1 23:02:11 (2880 ms) and #2 23:14:41 (1967 ms) passed: eight lightweight findings, 40 ranked Central recommendations, eight equivalent shared comparisons, zero violations, zero Health-only/unmapped, 92 Central-only/unmapped, one valid BI zero. No changes between captures. Browser and independent severity classification not certified by audit. Comprehensive report #1 observed 38/38 completed; explain difference from 40 portfolio sites rather than infer missing data.

Operator verified staging console: Rails.env staging, staging runtime true, publication_environment_allowed false. This establishes current console environment, not independent worker identity. Old preflight's 30 invalid modes reported by operator as non-operational template/QA/non-Event/RL sites of no concern; no bulk repair authorized. Active supporting dependencies must not be excluded by category alone.

## Work packages

| ID | Priority | Scope |
|---|---|---|
| PH3-01 | P1 preventive | Explicit staging veto in external publication environment predicate; retain all other boundaries. |
| PH3-02 | P1 | Preflight, dry run and repair use Health operational portfolio scope; report inspected/compliant/invalid/excluded; lock/recheck before mutation. |
| PH3-03 | P0 operational | Operator retired obsolete publish cycles #2/#3/#4/#7 (113 outstanding tasks cancelled, 37 succeeded preserved); 40 refresh-only cycles #15–54 dispatched. Acceptance in progress; compare T0 and actual outcomes, not cancellation as recovery. See staging evidence procedure below. |
| PH3-04 | P1 | Fault-injection: interrupted building/queued/running/exporting, ambiguous external completion; durable recovery without false success or duplicate publication. |
| PH3-05 | P1 | Investigate widespread network_error and delay ceiling; distinguish transport/infrastructure/renderer/publisher signals. Pacing #77 remains off/deferred. |
| PH3-06 | P1 | Immutable deployed web/worker revision provenance in headers and saved reports. |
| PH3-07 | P1 | Explicit eligibility matrix for portfolio, scheduler, manual work, publication, migration and dependencies; preserve deliberate differences. |
| PH3-08 | P1 | Validate recommendation relevance at RDF identity level, especially Culture 3R and PdA. Distinguish current, historical, unresolved and stale. |
| PH3-09 | P2 | Scheduler/expectation midnight, DST, configuration and reactivation semantics. |
| PH3-10 | P2 | Audit skipped/incomplete execution accounting; readable reconciliation and changes; explain unmapped categories. |
| PH3-11 | P2 | Renew transition evidence and progressively migrate only qualified Websites after evidence-contract review. |
| PH3-13 | P1 / foundational | Audit Transition evidence reliability and mine retained reports into Health; shared findings, cross-validation, prioritization and performance. Precedes new standalone technical Health diagnostics. |
| PH3-12 | P2 | Measure actual intervention cost and data quality; establish targets from observed work. |
| PH3-14 | P1 acceptance | Full active-site ResourceList refresh and shared freshness/issues/achievements reconciliation across Health, Monitoring, Maps, Ranks and Reports. |
| PH3-UI | Parallel | Compact horizontal semantic filter bars (cohort purple, time cyan, Website green, Class/Property amber, language blue, status pink, other neutral; theme-aware brackets/arrows, accessible labels, wrap). Remove redundant navigation, reduce vertical space, preserve context and provide readable diagnostic summaries. Full-height sidebar, translucent menu option, consistent headings and form alignment. |

## First checkpoint

PH3-01 and PH3-02 implemented; focused and full guarded regression NOT RUN. Existing preflight/repair routes preserved; no migration, automatic repair, scheduling, fetch, deployment, queue or external delivery changes. Review active RL/entity inclusion and excluded reasons. Repair uses a fresh invocation inventory plus per-row eligibility/mode recheck; no preview identity token added. Existing explicit operator confirmation remains. New regression cases cover recognized staging with Rails production, excluded legacy records, active supporting Websites and stale eligibility. Follow AGENTS.md invariants.

Next operational investigation: read-only Danse Danse #7 task evidence, compare live Sidekiq state and deployed revision, decide explicit retirement versus recovery. Start a controlled refresh-only cycle only when authorized and old obligation resolved. Record acquisition/extraction/processing/eligibility/delivery separately, before/after audit and Health report, operator time/actions. No production or staging writes authorized by this document.

## Cache contract regression checkpoint

Operator reports WringerContractDistillatorTest zero-hour forced scrape returned the previous HTML. FetchCacheStore is byte-identical to Phase II at the initial Phase III checkpoint. Static inspection establishes a pre-existing boundary defect: a strict timestamp comparison can classify a zero threshold as fresh at equal/future timestamps. This is a plausible explanation for the reported failure; the original run's precise clock/cache decision was not observed. Zero is now unconditional in the shared decision; positive thresholds, blank values, existing reason vocabulary, last-good retention, body validation and pacing admission remain unchanged. Strengthened integration and preview tests with a frozen clock and added equality/future timestamp unit coverage. Focused/full guarded tests pending. No staging changes.

## Transition–Health evidence workstream (December 16)

Owner direction: capitalize on the extensive Transition diagnostic implementation while auditing its reliability. Health consumes retained technical evidence; migration qualification stays separate from operational priority. See [audit ledger TR-01–TR-10](transition-health-audit-2026-12-16.md) and [read-only staging cross-validation procedure](transition-health-staging-evidence.md). Static review at `d97477dfea890ebd78869efab0eb885dd5c94bdd`; no runtime reproduction yet. First priority: effective Statement selection/acquisition profiles, misleading aggregate HTTP evidence, qualified failed-run evidence and campaign cross-validation. Do not trigger another fleet check or change staging during current experiment. Documentation only; no code/tests/deployment. Previous checkpoint test statuses are historical, not a claim of current suite qualification.

## PH3-14 — Shared ResourceList operational understanding (P1 acceptance)

Owner direction: after a full staging refresh of every active operational Website, all Health, Central Action, Monitoring, Maps, Ranks and Reports consumers must share the same understanding of ResourceList freshness, issues and achievements. The fleet audit is an empirical acceptance reference, not a competing Health engine. Extend shared existing inventory/readiness, acquisition, collection, refresh and ranking evidence contracts.

Freeze campaign Website/list IDs, owner/target, language, static/dynamic mode, configuration fingerprints, cycle/run IDs, cutoff and deployed revisions. Account for every active Website including zero-list and supporting/non-Event cases, intentional exclusions and unexecuted work. Separate the following facts:
- Freshness: latest attempt, primary acquisition versus verified origin success, paired extraction, last-good saved timestamps, age/target and configuration/lineage. A recent failed attempt does not freshen saved data.
- Coverage: configured/active/registered roots, dynamic captures, attempted/qualified successful/verified empty/failed/pending/deferred/unverified/skipped with reasons. Preserve denominators, pagination families and language. Job completion is not successful extraction.
- Achievements: distinct discovered URLs, known versus newly imported Webpages, resolved RDF Event identities, verified empty tails, traversal completion, pairing and historical outcomes when evidenced. No new Events differs from no discovered Events; positive outcomes must be visible.
- Issues: local defect, all-family failure, first-page-only success, interior gap, ambiguous order, unexpected inventory collapse, repeated content, acquisition/configuration/identity/dependency faults, incomplete import and absent receipts. Compare qualified matching scopes only; distinguish hypothesis from established cause.
- Processing and delivery: independent local defects completed with issues, no stale import or false success, last-good preserved, coordinated completeness and replacement safeguards intact, separate publication/acknowledgement.

Inventory the real consumers and producers: Website/Central Action, Website Health/refresh diagnostics, fleet Health, Monitoring and its ResourceList views, operational Maps, Ranks, comprehensive and lightweight Reports, relevant Transition context. Same scope/cutoff/fact IDs/issue codes/affected units/priority/ranking inputs for equivalent evidence; no independent view-specific reclassification. Preserve legitimate differences in purpose, scope and aggregation (migration qualification, per-Event eligibility, delivery). Business Importance and client policy remain shared. Every issue drills down to qualifying evidence.

Acceptance: reconcile actual service outputs for every active Website and list, including zero-issue and no-list sites, and verify actual rendered pages, filters, map markers, ranking order, snapshot dates, drill-down and recovery. Report matched/missing/ambiguous/conflicting facts, unsupported evidence and explicit expected scope differences. Require no unexplained disagreement on equivalent freshness, issue, achievement or priority facts; no silent failure, false freshness or unauthorized publication. A green ordering audit alone does not establish discovery health. Preserve before/after receipts and deltas. Regressions include isolated tail, all-failed, first-page-only, language/Source separation, legitimate empty, unexpected zero/repeated population, incomplete dynamic coverage, successful import, stale last-good and missing receipts. No fetch/extraction during routine Health reads; measure overhead.

Implementation and fleet acceptance pending. Existing correlated failure pattern is only the first shared finding. Full regression and controlled staging recovery/deployment precede the campaign; no staging mutation by this document.
