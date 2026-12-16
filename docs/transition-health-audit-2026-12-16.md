# Phase III — Transition evidence reliability and Health integration

Date: 2026-12-16 (America/Toronto). Review anchor: `d97477dfea890ebd78869efab0eb885dd5c94bdd`, PR #79.
Status: initial static audit and preparation, not runtime qualification. The owner reports that Transition required more than a month of development. Preserve its accumulated capabilities; do not replace the engine with a second Health diagnostic framework.

## Decision and boundaries

Transition produces controlled technical evidence; ordinary operations produce actual discovery, refresh, extraction and delivery receipts. Health mines and correlates retained evidence, estimates exposure, and determines operational urgency. Central Action, ranks, maps and Monitoring consume the same qualified findings where applicable. Migration qualification remains a distinct policy with existing safeguards.

Routine and comprehensive saved-evidence Health must not initiate fetches or extraction as a side effect. Explicit deep diagnostics may be separately authorized later; prefer the existing Transition engine. Read structured records, not HTML or narrative summaries. Do not initiate a new fleet Transition campaign while refresh cycles #15–54 are processing. Thorough checks may change inventory and Statements during discovery preparation: they are not inherently read-only. No migration, serving-mode change, retirement, retry, queue cleanup, pacing enforcement, external delivery or staging mutation is authorized by this document.

Read AGENTS.md first. Preserve effective individual Statement selection, manual values, evidence-only bilingual acquisition, optionality and Event independence at RDF identity level. Unselected failures never gate work or migration. Preserve last-good inputs and complete inventory requirements. Staging/QA and refresh-only never publish. Keep migration admission, historical exclusions and reviewed identities intact; no loosening merely to obtain green reports.

## Inventory of retained evidence

| Producer / record | Retained information | Health opportunity / limitation |
|---|---|---|
| TransitionRun | Options, sample, requested/started/completed times, status, fingerprint, progress, failure/discovery diagnostics | Separate execution completion from coverage and outcome; failed runs matter |
| fetch_parity | Per-page URL/id, attempts, fetch statuses, legacy lookup, comparison summaries, backend/path, renderer, transport/content, challenge diagnostics and retry history | Mine per-row observed results; aggregate fields may mislead |
| statement_delta | Per-URL outcomes, nonmatching artifacts with Source/Property/language, values or bounded previews, error details, comparison counts, severity, shared failures, slowest Sources | Classify shared vs asymmetric vs unsupported; matching artifacts omitted in compact reports |
| export_diff | Website graph diff status, RDF added/removed counts, up to ten changed literals and URI objects, representative rows, errors, performance | Graph parity is not per-Event verification or delivery |
| progress.discovery_refresh / discovery_error / discovery_blockers | ResourceList proof/stages/warnings or specific unsuccessful discovery and RDF requirement evidence when recorded | Mine qualified failure receipts including failed Thorough runs |
| TransitionCheckpoint | Resumable coverage, scope, batch results/timing during execution | Recovery mechanism; not durable historical evidence after successful cleanup |
| TransitionFingerprint / validation_coverage | Configuration, page fingerprints, reviewed exclusions, DSL contract and coverage where available | Separate migration fingerprint from Source-level comparability and currency |
| Health::TransitionObservation | Latest current completed run fetch summary; newer run status; compatibility; no serving-health claim | Extend without erasing its existing caution |
| Health::AcquisitionObservation / StatementFindings / DiscoveryComparison | Ordinary saved provenance, selected Statement status, adjacent retained discovery receipts | Independent operational evidence, not redundant with paired diagnostics |
| WebsiteActionSummary / Health::PortfolioOperations | Migration/validation recommendations and lightweight operational findings | Shared projection needed; do not call full Assessment for every Central Action row |

Important existing strengths: paired snapshots; shared extraction errors not parity passes; explicit unsupported nested fetches; incomplete coverage; randomized Light sample favoring least recently checked pages; strict discovery proof; bounded comparison artifacts; resumable checkpoints and execution locking. These are capabilities to preserve, not a claim every implementation path has been tested.

## Audit ledger

Severity below is engineering review urgency, not a Website Health priority. Status labels: confirmed static defect (direct contradictory assignment/representation), static mismatch (different contracts observable in code), interpretation limitation, or hypothesis needing reproduction. No runtime reproduction or new tests executed at this anchor.

| ID | Status / urgency | Evidence location (review anchor) | Risk and required next step |
|---|---|---|---|
| TR-01 | Static mismatch / high | StatementParityCheck.call lines 32–57; MigrationComparator#resolved_sources; RefreshWebpageStatementsService.operational_sources_for_webpage lines 18–34 | Source default selection differs from effective per-Statement selection; individually selected optional, manual, pending shared and individually deselected cases. Capture selection role and test all variants; ensure no unselected gate. |
| TR-02 | Static mismatch / high | TransitionCheckRunner#fetch_page_pair/#applicable_sources_for lines 661–697; TransitionCheck#fetch_fresh_pair; ordinary required_sources_for_webpage and compatible_fetch | Any applicable render_js may impose rendering on diagnostic required work, including unselected and optional Sources. Separate profiles or isolate optional/evidence-only diagnostics; retain meaningful paired comparisons and cache safety. Reproduce with renderer unavailable. |
| TR-03 | Confirmed static reporting defect / high | TransitionCheckRunner#record_fetch_check lines 304–318 | Both aggregate backend HTTP columns receive the same cache response code. Use actual per-backend per-attempt evidence, unknown when absent; do not copy last-good code as latest attempt. Audit readers before correcting/deprecating aggregate columns; mixed-status sample test. |
| TR-04 | Hypothesis / medium | TransitionCheckRunner#representative_url_result_for, #partition_representative_webpages; StatementParityCheck.call | URL-only reuse/correlation can conflate distinct webpage/acquisition contexts if supported by real data. Verify model constraints and fixtures; reproduce with differing profiles/languages before changing keys. Preserve useful deduplication for truly equivalent requests. |
| TR-05 | Interpretation limitation / high | TransitionRun#execute_claimed; TransitionFetchSummary; Health::TransitionObservation | Completed run means phase records exist, not successful coverage; placeholders can be failed status without attempted fetch. Preserve selected, attempted, available, compared, missing and timeout separately. Legacy-unavailable checked status is not verified paired success. Validate unique row coverage and all phase receipts, including known critical failures amidst partial coverage. |
| TR-06 | Confirmed integration gap / high | Health::TransitionObservation; TransitionRun#fail!; TransitionDiscoveryRefresh | Latest completed report alone omits specific discovery_error/discovery_blockers and partial failed-run evidence. Qualify failed/incomplete receipts and never replace newer failed attempts with old green evidence. A failed run may contain a valid observed failure, not a complete comparison. |
| TR-07 | Interpretation limitation / high | TransitionFingerprint; TransitionEventSample; Health::TransitionObservation | Whole-site digest can change with page inventory; compatible configuration is not live publisher health. Use sample scope, Source/DSL/configuration lineage where actually recorded, and evidence age separately. Unknown historical Source lineage stays unknown. Preserve full migration fingerprint gate; inspect library/version coverage, effective selection and deployed revision. |
| TR-08 | Confirmed static reporting defect plus interpretation limitation / high | TransitionCheckRunner#record_export_check lines 373–477 and #representative_export_results lines 814–826; runner test partial failure lines 543–609 | Website-level graph outcome assigned to all representative rows then failed rows appended, yielding duplicates; hash-based test hides duplicates. Require one correctly qualified row per sample and explicit graph scope; do not imply identity-level export verification. Distinguish generation, parity, inclusion, submission and acknowledgement. |
| TR-09 | Interpretation limitation / high | StatementParityCheck::VALUE_STAGE; MigrationComparator#extract_value; export comparison | Matching values/errors are not semantic correctness; primary comparison before reconciliation, nested fetch unsupported. No inferred correct Artsdata link, Date or complete publisher inventory; use independent saved and operational evidence. |
| TR-10 | Interpretation limitation / medium | StatementParityCheck.summarize/#accumulate_timing/#compact_artifact; TransitionCheckRunner#finish_checks | Top-ten cumulative Source times, paired execution counts and truncated artifacts are not full per-execution or production performance. Normalize by actual counts/scope and label two-backend cost. Absence from top ten is not recovery. Preserve existing memory/runtime bounds. |

### Further audit before code changes

- Trace all consumers of aggregate HTTP fields and Transition status/explanation, including promotion readiness, validation history, site workflows, exclusions and Central Action. Preserve migration qualification contracts. Inspect evidence uniqueness (schema has nonunique run index), partial write/retry paths, deterministic phase selection and as-of cutoffs. Never silently choose contradictory duplicate phase records.
- Inspect cache compare and rendering paths, backend provenance, source-level timing and failure classification, cancellation/timeout budgets, checkpoint compatibility and concurrent ordinary refresh. Check whether shared exception classification can hide infrastructure failures; classify unsupported and linked-data errors separately.
- Verify Source selection and required-field rules for Location/VirtualLocation, bilingual identity, manual values, ResourceList dependencies and individual selection. Review existing test “shared optional source errors hold activation” as migration policy, not operational publication gate. Unselected failures must not gate either.
- Audit report presentation against structured values; validate count denominators and status labels. Test graph diff scope, duplicate URL rows and identity-level exclusion; do not infer actual delivery from generated export.

## Health evidence-mining contract

Start with a bounded, read-only projection (candidate name Health::TransitionFindings). Version the schema; reuse shared typed classification helpers instead of parsing reason prose. Include website_id, stable finding code, scope (host/Website/Source/Property/page/RDF identity), run/evidence IDs, recorded time, backend/path/profile, observed status/error, selected/attempted/compared denominators, observed distinct affected records, potential exposure separately, configuration/recency qualification, corroborating receipts, action and links. Do not expose raw HTML, secrets or large diagnostic values.

Group by stable typed reason and established scope, preserving underlying evidence IDs. Do not merge unrelated causes solely on an identical generic message. Count distinct identities, not language representations or repeated runs. Use Source membership to estimate exposure, not assert every current Event failed. Keep failure recurrence and sample coverage separate. A later successful sample can contradict only comparable tested scope; absence of a discrepancy, top-ten entry or sample membership is not recovery. Stale evidence remains historical. Unknown != zero. Historical audit runs are separate from current operational evidence.

Initial priority policy is proposed, subject to independent acceptance: current systemic acquisition P0–P1, required discovery P1, corroborated repeated required Source/graph processing problems P1–P2, uncorroborated required differences P2–P3, optional defects P3–P4, performance P3–P5, legacy-only with unaffected serving P4–P6, unselected diagnostic information, incomplete coverage uncertainty. No priority assigned simply from migration blocker status. Apply current operational urgency, actual last-good data, serving mode, exposure, Business Importance and existing adjustment policy. Deduplicate the same established issue across Health/Central/Monitoring; preserve independent delivery obligations. Use one shared classification/projection for Website Health, lightweight fleet view and rankings; explicitly document intentionally different scope. Do not perform expensive per-site full assessment in Central Action or synchronous dashboard fetches.

## Acceptance cases

| Case | Required result |
|---|---|
| Source selected by default but individual Statement unselected; failing renderer/DSL | No false mandatory acquisition or publication/migration gate; diagnostic role explicit |
| Individually selected optional Source, default unselected | Correct coverage and optional classification |
| Manual or evidence-only pending bilingual Statement | Preserved; operational role distinguished; independent evidence acquisition retained |
| Required direct + optional rendered Source; renderer failure | Required path unaffected; optional failure visible |
| Different HTTP outcomes, preserved old cache, partial fresh evidence | Accurate actual backend attempts; no false matching status |
| Same URL with different supported profiles | Correct per-context coverage or explicit unsupported status |
| Timeout before attempt, partial coverage with observed critical difference | No invented failures/successes; known observed defect survives |
| Newer failed Thorough run after completed green report | Specific qualified discovery failure visible; no false current health |
| Different sample, Source change, old DSL version | Comparable scope only; historical uncertainty retained |
| Repeated shared error on bilingual identities | Observed unique pages/identities, recurrence and potential exposure separate |
| Partial fetch plus graph diff, duplicate phase records | No duplicate/misleading per-page export status; ambiguous evidence unverified |
| Matching extraction but bad saved values or missing delivery | Independent Health finding survives |
| Health render/report/ranking | No external requests, extraction, scheduling or writes from projection; bounded query/payload cost |
| Cross-consumer rank and adjustment | Shared finding identity, evidence and priority agree where populations overlap |
| Successful remediation | Comparable later evidence and operational receipts demonstrate recovery; no disappearance-only closure |

Focused tests: transition_check_runner_test, statement_parity_check_test, migration_comparator_test, transition_fetch_summary_test, transition_status_test, transition_run_test, transition_observation_test, Health assessment/portfolio/ranking tests, relevant controller/browser and publication boundary tests. Use guarded `bash script/run_local_tests.sh --then-rest -- <focused test files>`; record focused and remaining counts, failures, skips and combined coverage; no reset. Add tests at the actual mixed-outcome boundaries mandated by AGENTS.md. No new tests run for this documentation-only checkpoint.

## Work sequence and gates

A. Finish targeted evidence-contract / migration-safety review and record reproducible cases. B. Correct TR-01/02/03 in narrow independently tested changes; validate TR-04/08 and remaining issues before fixing. C. Mine baseline staging reports and reconcile the population experiment (can proceed read-only in parallel; do not contaminate experiment). D. Introduce read-only normalized findings and compare in a non-authoritative preview before changing rankings. E. Integrate agreed findings, deduplication and actions; prove cross-consumer ranking and no gates. F. Performance and historical recurrence analysis. G. Validate with controlled correction/recovery, guarded full tests, UI and actual identity/delivery evidence; owner decides promotion.

The next implementation task is evidence-contract tests, not a broad rewrite. No production/staging write or deployment by the reviewing agent. See [staging collection procedure](transition-health-staging-evidence.md).

## TR-01/TR-02 test-first checkpoint

Five new regression cases in statement_parity_check_test and transition_check_runner_test establish record-level selection, manual optional protection, and direct paired acquisition when an unused rendered Dates alternative exists. Each compares against the ordinary operational selection contract. The strict comparison test intentionally preserves the existing rule for genuinely selected optional differences. These are expected-red tests against the unchanged implementation; no runtime failure is claimed before the operator executes them. No existing assertions removed or weakened. This checkpoint is not merge/deployment-qualified. It does not yet exercise a genuine selected optional renderer outage, required manual fields, pending bilingual evidence, multiple acquisition profiles, or the full operational/publication boundary; those remain subsequent regression work. Keep the existing shared-optional migration tests and mixed-outcome contracts until policy/implementation are verified.

Run first: `bash script/run_local_tests.sh -- test/services/distillator/statement_parity_check_test.rb test/services/distillator/transition_check_runner_test.rb`. Record exact failures, distinguish fixture errors from reproduced behavioral discrepancies, and only then implement targeted corrections. Do not run a staging Transition campaign for this test-first checkpoint.

## TR-01/TR-02 reproduced and first correction

Operator ran focused tests at `b0077a539279036113d060b08586746133220a39`: 63 runs, 409 assertions, five failures, zero errors/skips (4.714 seconds); all five new cases failed as predicted. Manual and individually deselected optional statements returned pending instead of checked; individually selected optional difference returned checked instead of warning; both unused rendered alternatives requested render_js true instead of false. This confirms the five cases, not a live renderer failure or staging root cause.

First correction shares the ordinary record-level nonmanual operational selection resolver in paired Statement comparison and both Transition fetch entry points. Keep candidate caching by class/language plus pending identity state; do not cache individual selection across webpages. Pass all effectively selected IDs to the comparator's existing explicit allowance so selected optional fields are not dropped. Required coverage remains separately evaluated and is not weakened. Existing strict selected-optional parity semantics remain; no new publication or migration authorization. Record source_selection_basis in new phase receipts. Existing reports remain historical evidence, not newly verified. This is a partial TR-01/02 correction: selected optional render requirements still share the paired fetch; manual required field coverage, pending bilingual cases, actual profile failure isolation, effective selection/configuration fingerprint and old report qualification require further work. Do not deploy or use this checkpoint for migration qualification. No tests run by the reviewing agent.

## Second test-first checkpoint

Operator verified first correction `fe8ee47eb5bbb9ee26ba7e7fb97ee79943b3a113`: 104 focused runs, 742 assertions, zero failures/errors/skips (15.522 seconds), focused line coverage 56.59%, branch 30.29%. All five earlier reproductions pass. Full-suite and staging acceptance not run.

New tests cover usable manual required coverage without running protected DSL, pending shared bilingual evidence remaining nonblocking without authorizing pairing, and selection/manual changes invalidating whole-run and page coverage. The pending-counterpart case may already pass. No runtime result claimed. Fingerprint tests isolate selection changes from timestamp side effects; future correction must handle intentional discovery-created Statements without rejecting legitimate discovery. Preserve strict migration safeguards and distinguish saved manual coverage from actual paired extraction. Optional renderer isolation test to follow. No application changes or staging deployment.

Second checkpoint addition: selected optional renderer outage regression. Requires independent direct required comparisons (three), actual rendered attempt, Source-level unverified optional evidence, unchanged saved value and incomplete overall migration parity. This is a proposed diagnostic isolation contract, not a new publication gate. It uses fake fetches, not live publisher or renderer traffic; expected to reproduce the current single-profile limitation. No production code change. Run the new tests together with the first focused suite, TransitionRun and existing operational selection/optional extraction/bilingual acquisition tests before implementing corrections.
