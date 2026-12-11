# Integrated acceptance — revision 2

December 11, 2026. **PASS within the approved offline/fixture scope.** Draft integration PR: https://github.com/culturecreates/footlight-condenser/pull/74. This is a reviewable candidate, not approval to merge or deploy.

The final full regression ran on `902b752dba57c7dcbbc15f42919d82c6ac15fb30`, tree `135d35bcde15fb143f4c676ad15590e0be193095`. It includes the bulk Location rendering fix from `17e3cab5779ae1ac00d849fc8d51d483150cdedc`. App, configuration, migrations, library and test files are identical between those two revisions; the later commit checkpoints QA scripts and evidence. Source and compiled assets stayed unchanged during the final run. Subsequent commits containing this assessment change documentation/evidence only.

## Inputs and integration

| Input | Pinned head |
| --- | --- |
| PR67, Health foundations | `c868864d8a433c5f3b8c85d11adb450f3cee2090` |
| PR70, reconciliation foundation | `30acf2c11297627c10f16130e040f83d3f1743eb` |
| PR71, reports/maintenance with recovered metric view | `843f99993bdafc07745d471f32be1dc816c91696` |
| PR72, entities with bulk rendering correction | `a82bb063c52aa42f6871cbde4c039aba5413d823` |
| PR73, operational scopes/Trace | `af391d84c1e6ad31e46d0fd6040d3be64cce0bbc` |

Heads were checked again after acceptance; no upstream advancement was silently omitted. PR72 already inherits PR70/67. Reports and operator heads were integrated with their ancestry, not copied wholesale from unrelated historical branches. The only merge conflict was the schema version: keep both additive schemas and version `20261211030000`. Native entity tables/FKs and weekly-report/settings changes all remain present. The two branches' PlaceQuality implementation and tests were identical and retained once. No competing Place resolver was activated; confirmed external matches, Search Exceptions and existing selection policy remain authoritative.

## Results

| Validation | Observed result |
| --- | --- |
| Final full Rails | **3,831 tests, 25,029 assertions, 0 failures, 0 errors, 1 existing skip**, exit0, 296.317920s |
| Final JavaScript | **67 passed**, 0 failures/skips, exit0, 246.177625ms |
| Initial integrated focused tests | 119 tests /908 assertions, 0 failures/errors/skips, 16.760166s; earlier source before rendering fix |
| Strengthened bulk rendering regression | 2 tests /14 assertions, 0 failures/errors/skips, 1.431906s |
| Restored original-reference inventory checks | 3 tests /986 assertions, 0 failures/errors/skips, 0.676147s |
| Browser workflows | Reports, bulk Location, link/unlink/undo, enrichment, Cogeco debugger, two-page comparison, fixture-fresh/pinned input, explicit refresh/Trace passed |
| Database preservation | All retained original rows/original columns in **50 tables** preserved; expected migration fields/new fixture rows accounted separately |
| Integrity after operations | 0 invalid constraints, 0 recreated omitted Events, 0 scheduled/monitorable Websites in QA |
| Retained generated RDF | PdA 198 roots and Cogeco 97 roots: **0 missing and 0 extra triples**, identical canonical hashes |

The single skip is the pre-existing `DslContractTest` real-world ticket extraction drift sentinel (`test/services/dsl_contract_test.rb:135`). It was not added or hidden. Final coverage is 92.09% line and 74.68% branch; coverage is not proof of untested live behavior.

Exact final commands:

```sh
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55450 \
  --db footlight_condenser_integrated_revision2_test -- --seed 20261211
node --test test/javascript/*.mjs
```

The test database is separate from the reduced baseline and writable acceptance clone. Logs, coverage, generated fixtures and application caches used tmpfs, with several GiB verified available. Broad suites ran sequentially. Puma was stopped before the final broad run. Existing installed Ruby 3.4.12, Rails 8.0.2, Node 26.14.0 and PostgreSQL 17 were reused. Existing runtimes were reused; database restores were confined to fresh disposable targets.

## Goal accounting

Every PASS below is limited to the stated offline scope; live qualifications are separately NOT TESTED.

| Goal | Status | Evidence/scope |
| --- | --- | --- |
| G1 Reproducibility/data | PASS | Reduced PostgreSQL 17 dump restored into fresh QA; additive migrations completed; new baseline and intentional omissions preserved |
| G2 Native reconciliation | PASS | Footlight/Artsdata/Wikidata fixtures, explicit selection, ambiguity/failure/ownership and reviewed-value regressions; live providers NOT TESTED |
| G3 Google | PASS | Existing transient-content, permitted-identifier, session/provenance/error contracts in full suite; paid/live Google NOT TESTED |
| G4 Creation | PASS | Existing idempotency/concurrency/identifier and RDF protections retained; no new feature expansion |
| G5 Linking/undo | PASS | Running browser link/unlink/undo, precise timestamps and reassignment/concurrency regressions; earlier 31/188 checkpoint retained |
| G6 Bulk Location | PASS | Group and Website selection, explicit bounded submission, failure/defer isolation, ambiguity/manual holds, retry receipts, actual RDF/publishability |
| G7 Place quality | PASS | Shared census implementation retained; frozen counts 1500/616/10/300/606 preserved at original as-of time |
| G8 Enrichment | PASS | Browser missing-only independent enrichment and regression coverage for conflicts, review protection, identity/concurrency/retry |
| G9 Weekly reports | PASS | Persistence/reload, Toronto periods, closed-week rules, optional email/Redis independence and migration tests |
| G10 Maintenance | PASS | Actual saved impact/backlog/eligibility presentation and reload; opt-in delivery/uncertainty safeguards covered by tests; no real email |
| G11 Operator/Source debugging | PASS | Operational scopes/class-aware Property regressions; actual Cogeco cached/draft/Blocks/comparison; simulated fresh/pinned input and synthetic refresh/Trace |
| G12 Integration | PASS | Fixed-source final Rails/JS, migrated startup, browser operations, row preservation and retained RDF comparison |
| G13 Recovery/handoff | PASS | Pushed checkpoints, source/configuration fingerprints, exact commands/results, ledger and private evidence bundle; remaining limits below |

## Defect found and corrected

The bulk POST could commit its per-item results and then return 500 when unresolved groups remained. `EntityLinking::LocationsController` rendered the existing workspace, whose relative `groups` partial resolved under `entity_linking/locations` rather than `entity_linking`. Both group renders now explicitly use `entity_linking/groups`. The existing controller regression now leaves an unresolved group after POST and checks its visible inventory; assertions were strengthened, not removed. The correction is pushed on PR72 and inherited by PR74.

The original report metric view correction was recovered unchanged, committed and pushed to PR71. Its recorded 2/25 result remains separate from the later integrated qualification.

Two initial environment failures remain recorded: missing compiled assets caused 20 focused errors; a missing adjacent production-reference checkout caused 3 inventory failures in the first full run. Existing dependencies/assets and the pinned reference tree were supplied, without changing application code or weakening tests. The earlier full pass preceded the real rendering defect; the final post-fix full run above supersedes it.

Browser automation also had startup, CRLF-comparison and nested-JavaScript-string errors. Those failed harness attempts are retained, and are not reported as application regressions or successful acceptance. Source editor textareas normalize CRLF; SQL fingerprints verify that the saved algorithm itself stayed unchanged.

## Real data and preservation

The operational baseline has **406 PdA Events and 16,118 PdA Statements**, following explicit omission of 569 Events and 21,622 Statements. Those removals are fixture changes, not new regressions and not a production historical-classification verdict. Shared entities, Sources, caches and ResourceLists remain. Original dump/offline cluster and frozen published RDF evidence are unchanged.

The writable acceptance clone has a QA-only database guard against recreating those URLs and against ordinary new PdA publisher Event discovery. Controlled synthetic fixture URLs are separately allowed. This guard is not an application migration, historical policy or production page ban. Regression fixtures run in the separate test database. No ordinary publisher discovery ran on the reduced fixture.

Comparison protects every retained original row and all its original columns. MonitoringSetting.updated_at is the one permitted operational timestamp advance during explicit report capture; its original mailbox/delivery settings are preserved. Added migration fields, two migration records, one report table, the QA guard and synthetic entities/audit rows are accounted separately. Old Date caches, manual decisions, Sources, archive dates, RDF identities and fetch-cache records remain unchanged. Post-fresh/Trace preservation also passed.

The frozen December 10 census still has 10 incomplete Places affecting 300 current Events, with 606 incomplete Places without known current references. The actual December 11 report independently calculated 10 affecting 296, with 606 in optional backlog. Current membership depends on the as-of clock: retained Date rows are unchanged. Synthetic fixtures are identified separately and must not be interpreted as changes to the original cohort.

RDF comparison used the actual earlier generated snapshot, over retained original identities. PdA still selects 202 identities: 198 generate, and the same 4 pre-existing EventSeries fail with identical failure details. Cogeco generates 97. Both successful graphs have identical canonical hashes and zero added/missing triples. **This is not frozen-published RDF parity:** the original 218/98 published baselines and their historical discrepancies remain unchanged and unaccepted. No historical PdA export repair was attempted.

## Source workflow evidence

Actual Cogeco ResourceList Source #1841/webpage #15056, document fingerprint `8d25c10b069cb569746d4a53bdb881f71448b6239badc4d88cb74e5ca3220a0a`, produced 0→12→11 accumulator entries. The saved Ruby rejects the gift-card URL and preserves ordering. An unsaved duplicate/uniq draft produced 11→12→11 on the same retained input. Browser checks covered formatting-only versus modified labels, stable fingerprint, Raw/Blocks synchronization and unchanged Property ID, with no Source/Statement save.

Actual cached Event pages #153685/#153977 completed multi-webpage comparison and pinned reruns for Source #1845. A separate fresh-mode browser case used an **explicit diagnostic_get transport fixture made from the pinned saved HTML**. It verified fresh observation presentation and pinned repeat without a third acquisition; it is not an authentic new publisher HTTP observation. The regular explicit Refresh & trace case updated only one controlled synthetic Location Statement and displayed raw, formatted-candidate and saved-value boundaries. Source diagnostics themselves remained non-persistent.

The broader saved Dates probe had 38 completed raw executions and 59 acquisition-unavailable cases. These are resolver-evidence boundaries, not 59 absent pages, failed Dates extractions or empty Dates values. No exclusion decision followed from them. Existing automated tests cover library/ResourceList dependencies, absent/assert/error distinctions, truncated-count metadata, expiry/fingerprint checks, no-trace parity and limits.

## Population contracts and remaining boundaries

- Routine HTML uses the active operational Website portfolio, excluding template/test categories. Explicit Website/Source/RDF/configuration/history drilldowns remain available. JSON compatibility, scheduling and exports are not silently reduced to that HTML population.
- Weekly operational assessment uses active portfolio Websites that are monitorable; its saved issue inventory explicitly includes all open saved MonitoringIssues. Existing daily monitoring/delivery behavior remains. Maintenance uses eligible local Places and saved current references, independently of scheduling/monitorability. Historical/no-known-current-reference incompleteness is optional backlog, not automatic urgency.
- Live Artsdata, Wikidata, Google, Wringer and publisher availability, paid quotas, real email, production Redis/Sidekiq and staging deployment behavior are **NOT TESTED**. Fixture responses and local RDF comparison do not qualify those services.
- The Source debugger remains a **local-development/test pilot** for trusted operator Ruby. No filesystem sandbox or production exposure is claimed. Fresh rendered acquisition is explicitly unsupported; direct-GET live acquisition was not performed.
- The UI header attempted Wringer reachability, which the offline TCP guard denied before connection. No `/websites/wring` or publisher acquisition occurred. Fresh/deferred transport fixtures are declared as fixtures, not pacing/publisher-tolerance evidence.
- Browser workflow/DOM acceptance is not a full visual geometry or production-load qualification. Existing frozen-published RDF failures are not accepted merely because they predate this integration.

Keep PRs 67/70/71/72/73/74 draft and unmerged. No deployment, Artsdata publication, operational database/queue write or real email occurred. Review the candidate and these limits before any separately authorized adoption.

## Recovery

Primary ledger: `ledger.json`; exact final results: `final-regression-revision-2.json`; browser/RDF evidence: `integrated-browser-revision-2.json`. Earlier source-specific results remain historical, not proof for changed code. Recover from the latest pushed PR74 head and inspect fingerprints before rerunning anything.

The reduced private dump and omission manifest were saved separately as `pda-reduced-qa-2026-12-11.dump` and `pda-reduced-qa-evidence-2026-12-11.zip`; their checksums are in reduced-dataset-results.json. Preserve those originals. Isolated PostgreSQL 17 is on loopback55450; immutable reduced baseline is `footlight_condenser_native_reduced_qa`, writable operations clone is `footlight_condenser_native_operations_qa`, test database is `footlight_condenser_integrated_revision2_test`. All Website schedules/monitoring are quarantined. Temporary clusters/processes may disappear on restart; restore only to disposable targets.

Environment-specific checkpoint recipes under `script/native_entity_mission/integrated_checkpoint/` are opt-in QA scripts, not application initializers or generic operational migration tools. Their hardcoded roots, database allowlists and offline guard must not be weakened to run on operational data. Private evidence includes source/configuration inventories, raw outcomes and later browser fixture scripts. Installed dependencies were reused; package.json's esbuild command and the adjacent pinned reference tree are prerequisites for a new worktree. Test output must stay on verified sufficient temporary storage; the permanent workspace remains tight.
