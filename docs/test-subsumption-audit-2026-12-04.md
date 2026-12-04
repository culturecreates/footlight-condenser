# Condenser test-subsumption audit — 2026-12-04 UTC

## Assessment

The current evidence supports **six narrow consolidation candidates**, leaving a proposed **3,446-test non-browser suite**. No existing test was deleted, edited or weakened. This is the smallest retained set currently justified by these comparisons, **not a proven globally minimal suite**. Similar-looking workflow tests remain candidates for semantic review, rather than being declared redundant from filenames or assertion counts.

The pinned baseline is `c64746f7c2bb9dd3d9909bcb172604b22b85a319`, the isolated PR A + PR B integration head. Runtime discovery accounts for **3,452 runnable methods in 335 files**, including generated cases. The earlier 3,420 number predates Health additions. Browser tests, JavaScript, private-data contracts and explicit proposed requirements tests are outside this denominator and are not retirement candidates here.

All 3,452 methods have source locations, source hashes and structurally extracted assertion/mock call names in [the exhaustive inventory](qa/test-subsumption/test-inventory.csv). **3,364 mappings use file rules; 88 use workflow-name rules.** These are reproducible triage classifications, not a claim that every assertion and helper expansion was manually certified. Related categories and inferred failure-condition words support review; they do not establish coverage or subsumption. The 32 critical scenarios below were chosen around behavior and data integrity before considering duplication or test duration.

[Scenario catalog](qa/test-subsumption/scenario-catalog.json) · [Inventory summary](qa/test-subsumption/inventory-summary.json) · [Structural overlaps](qa/test-subsumption/structural-overlap.json) · [Retained-suite proposal](qa/test-subsumption/retained-suite-proposal.json) · [Named replacement decisions](qa/test-subsumption/subsumption-decisions.json) · [Controlled-fault results](qa/test-subsumption/controlled-fault-results.json) · [Retained-suite validation](qa/test-subsumption/retained-suite-validation.json)

## Critical behavior matrix

“Workflow” describes the tested behavior, not a promise of live end-to-end coverage. Several integrated workflows live in service-test files. Conversely, the copied URL-key test inside an integration file calls a unit directly. Examples link to actual inventoried files; the CSV maps every runtime method to a primary scenario and related triage categories.

| ID / behavior | Mapped methods | Workflow example | Targeted example | Distinct failures / decision |
| --- | ---: | --- | --- | --- |
| S01 Extract ordered Event URLs through existing DSL | 63 | [services/resource_lists/dynamic_discovery_test.rb](../test/services/resource_lists/dynamic_discovery_test.rb) | [services/resource_lists/saved_dsl_replay_test.rb](../test/services/resource_lists/saved_dsl_replay_test.rb) | Format independence, exact URLs/order, no invented collection configuration. **Review semantic overlap; preserve XML/HTML/JSON and nested fetch boundaries.** |
| S02 Capture complete paginated inventories | 188 | [services/resource_lists/dynamic_discovery_test.rb](../test/services/resource_lists/dynamic_discovery_test.rb) | [services/resource_lists/numbered_page_query_test.rb](../test/services/resource_lists/numbered_page_query_test.rb) | Repeated filters, encoded query syntax, observed shards, budgets, terminal proofs. **Retain platform/query/terminal failure partitions until separately fault-tested.** |
| S03 Acquire before correspondence is resolved | 4 | [services/resource_lists/webpage_acquisition_test.rb](../test/services/resource_lists/webpage_acquisition_test.rb) | [services/resource_lists/coordinated_refresh_test.rb](../test/services/resource_lists/coordinated_refresh_test.rb) | Partial inventory, interrupted extraction, equal-Date collisions, unrelated progress. **Retain acquisition independence and no-refetch reconciliation.** |
| S04 Propose natural correspondence without authorizing merges | 31 | [services/resource_lists/coordinated_refresh_test.rb](../test/services/resource_lists/coordinated_refresh_test.rb) | [services/resource_lists/pairing_comparison_test.rb](../test/services/resource_lists/pairing_comparison_test.rb) | Shifted order, overlap, missing counterparts, positional ambiguity. **Retain natural proposal versus correspondence distinction.** |
| S05 Use explicit keys and publisher-backed correspondence | 72 | [services/resource_lists/coordinated_refresh_test.rb](../test/services/resource_lists/coordinated_refresh_test.rb) | [services/resource_lists/keyed_calendar_review_test.rb](../test/services/resource_lists/keyed_calendar_review_test.rb) | Key collision, unpair decisions, disjoint keys, declared alternates. **Review happy-path duplication; retain authority/conflict variants.** |
| S06 Protect RDF owners and reviewed Statements | 11 | [integration/stored_pairing_audit_test.rb](../test/integration/stored_pairing_audit_test.rb) | [helpers/statements_helper_refresh_test.rb](../test/helpers/statements_helper_refresh_test.rb) | Cross-site owner, conflicting established identities, manual selections, transaction rechecks. **Retain identity and manual protection at independent consumers.** |
| S07 Reverse one/two language modes safely | 3 | [services/resource_lists/coordinated_refresh_test.rb](../test/services/resource_lists/coordinated_refresh_test.rb) | [services/resource_lists/language_refresh_parity_test.rb](../test/services/resource_lists/language_refresh_parity_test.rb) | FR/EN default changes, retained inactive pages, ownership and Statement stability. **Migration hold: keep lifecycle and language-specific selection tests.** |
| S08 Exclude only independently confirmed historical Events | 19 | [services/resource_lists/coordinated_refresh_test.rb](../test/services/resource_lists/coordinated_refresh_test.rb) | [services/resource_lists/historical_exclusion_test.rb](../test/services/resource_lists/historical_exclusion_test.rb) | Publisher marker, archive/receipt reversibility, expiry and future recovery. **Happy marker overlaps; retain receipt persistence/recovery boundaries.** |
| S09 Keep missing or uncertain Dates out of permanent exclusions | 13 | [services/resource_lists/coordinated_refresh_test.rb](../test/services/resource_lists/coordinated_refresh_test.rb) | [services/resource_lists/event_dates_probe_test.rb](../test/services/resource_lists/event_dates_probe_test.rb) | No Dates, failed probes, ambiguous reviewed Dates, future evidence, archive clusters. **Retain negative historical classification conditions.** |
| S10 Admit only safe network requests and redirects | 62 | [integration/resource_list_cache_reentrancy_test.rb](../test/integration/resource_list_cache_reentrancy_test.rb) | [services/distillator/fetch_guard_test.rb](../test/services/distillator/fetch_guard_test.rb) | Private hops, URL normalization, unsupported schemes, SSRF and response guard. **Retain wire-level guard tests independent of mocked workflow transport.** |
| S11 Keep last-good data through failed fetches | 134 | [integration/wringer_contract_distillator_test.rb](../test/integration/wringer_contract_distillator_test.rb) | [services/distillator/fetch_cache_store_test.rb](../test/services/distillator/fetch_cache_store_test.rb) | 404 retained body, 503, content challenge, force/freshness, abort-without-write. **Review happy cache-hit overlaps; retain failure/profile/last-good semantics.** |
| S12 Preserve cache identity and collision safety | 26 | [integration/resource_list_cache_reentrancy_test.rb](../test/integration/resource_list_cache_reentrancy_test.rb) | [services/distillator/fetch_cache_write_race_test.rb](../test/services/distillator/fetch_cache_write_race_test.rb) | URL keys, fragments, one decode, nested writes, model and database races. **Two aggregate URL-key copies are retirement candidates; real races retained.** |
| S13 Fetch rendered and JSON POST variants correctly | 16 | [integration/distillator_render_js_export_test.rb](../test/integration/distillator_render_js_export_test.rb) | [services/distillator/rendered_fetch_test.rb](../test/services/distillator/rendered_fetch_test.rb) | Renderer absence, JSON method/body, content profile and backend provenance. **Migration hold: separate rendering/POST/runtime paths.** |
| S14 Compare backends and roll back safely | 581 | [integration/distillator_rollout_rollback_test.rb](../test/integration/distillator_rollout_rollback_test.rb) | [services/distillator/fetch_service_test.rb](../test/services/distillator/fetch_service_test.rb) | Legacy/native identity differences, Shadow history, failures and read-only rollback. **Migration hold; similar outputs are not evidence of shared implementations.** |
| S15 Honor DSL abort and accumulation state | 158 | [integration/statements_helper_scrape_integration_test.rb](../test/integration/statements_helper_scrape_integration_test.rb) | [services/dsl/production_accumulation_contract_test.rb](../test/services/dsl/production_accumulation_contract_test.rb) | Nested arrays, atomic abort, conditional stop, thread/context reset. **Retain production/differential contracts until old path is formally retired.** |
| S16 Execute selected DSL/library definitions faithfully | 314 | [integration/statements_helper_scrape_integration_test.rb](../test/integration/statements_helper_scrape_integration_test.rb) | [services/dsl/library_expander_test.rb](../test/services/dsl/library_expander_test.rb) | Selectors, URL steps, library shortcuts, placeholders and safe nested operations. **Review helper duplication only after caller and DSL boundary comparison.** |
| S17 Compare independently saved Date evidence | 36 | [services/resource_lists/coordinated_refresh_test.rb](../test/services/resource_lists/coordinated_refresh_test.rb) | [services/resource_lists/saved_event_dates_test.rb](../test/services/resource_lists/saved_event_dates_test.rb) | ISO validity, no guessed zone, performance multisets and duplicate occurrences. **Retain duplicate/invalid Date fingerprint tests.** |
| S18 Reconcile Price and Location with production policy | 59 | [integration/distillator_manual_link_export_test.rb](../test/integration/distillator_manual_link_export_test.rb) | [helpers/place_selection_policy_test.rb](../test/helpers/place_selection_policy_test.rb) | Confirmed match=true, Search Exceptions, geography, local lookup, price variants. **Retain confirmed/unconfirmed/geographical partitions.** |
| S19 Publish only eligible resolved Events/Series | 20 | [services/resource_lists/webpage_acquisition_test.rb](../test/services/resource_lists/webpage_acquisition_test.rb) | [services/event_series_export_safety_test.rb](../test/services/event_series_export_safety_test.rb) | Pending identity suppression, required fields, optional values, EventSeries safety. **Retain pending-owner and Series failure tests; invalid-Dates policy remains open.** |
| S20 Preserve exported RDF semantics | 127 | [integration/distillator_refresh_then_export_test.rb](../test/integration/distillator_refresh_then_export_test.rb) | [services/distillator/export_invariance_test.rb](../test/services/distillator/export_invariance_test.rb) | RDF identities, graph isomorphism, subevents, language tags, offers, locations. **Retain frozen golden, production-equivalent and semantic-baseline guards.** |
| S21 Wait for actual refresh completion before export | 5 | [jobs/consolidated_refresh_completion_test.rb](../test/jobs/consolidated_refresh_completion_test.rb) | [jobs/adaptive_refresh_test.rb](../test/jobs/adaptive_refresh_test.rb) | Descendant jobs, failed/suspended work, completion versus scheduling timestamps. **Retain completion/retry/export gating.** |
| S22 Pace actual requests across workers | 55 | [jobs/adaptive_refresh_test.rb](../test/jobs/adaptive_refresh_test.rb) | [services/distillator/pacing/transport_test.rb](../test/services/distillator/pacing/transport_test.rb) | Redirect admission, shared slots, Retry-After, cache hits, logical retry URL. **Retain concurrency/wire-admission tests; mocked jobs do not subsume them.** |
| S23 Migrate schemas and copies without identity loss | 41 | [integration/distillator_transition_copy_test.rb](../test/integration/distillator_transition_copy_test.rb) | [services/distillator/staging_rollout_repair_test.rb](../test/services/distillator/staging_rollout_repair_test.rb) | Production-only columns, test-copy isolation, upgrade/rollback and repair. **Migration hold until actual upgrade and published parity acceptance.** |
| S24 Review diagnostics without granting import authority | 43 | [integration/stored_pairing_audit_test.rb](../test/integration/stored_pairing_audit_test.rb) | [services/resource_lists/diagnostic_pairing_preview_test.rb](../test/services/resource_lists/diagnostic_pairing_preview_test.rb) | Saved previews, operator decisions, stale manifests and invalid inputs. **Review preview overlap; keep decision journal/admission differences.** |
| S25 Assess Website health from qualified evidence | 51 | [controllers/health_controller_test.rb](../test/controllers/health_controller_test.rb) | [services/health/configuration_readiness_test.rb](../test/services/health/configuration_readiness_test.rb) | Configuration readiness, saved versus independent inventory, source scope/freshness. **Retain configuration/evidence provenance versus actual source validity.** |
| S26 Assess Event and Statement health without inventing history | 37 | [controllers/health_controller_test.rb](../test/controllers/health_controller_test.rb) | [services/health/pda_saved_evidence_safety_test.rb](../test/services/health/pda_saved_evidence_safety_test.rb) | Logical bilingual resources, current/historical cohorts, invalid/unknown evidence. **Retain read-only and unknown-versus-failed semantics.** |
| S27 Maintain operator configuration and data selections | 507 | [controllers/websites_controller_test.rb](../test/controllers/websites_controller_test.rb) | [models/statement_test.rb](../test/models/statement_test.rb) | Website/Source/Statement CRUD, validation and selection persistence. **Provisional broad bucket: manually review independent CRUD/validation conditions.** |
| S28 Keep routes API/UI and access contracts usable | 254 | [controllers/events_controller_test.rb](../test/controllers/events_controller_test.rb) | [queries/events/index_query_test.rb](../test/queries/events/index_query_test.rb) | Response shape, auth, navigation, filters, pagination, accessible actions. **Review repeated rendering setup; preserve endpoint-specific contracts.** |
| S29 Inspect and maintain cache operational evidence | 217 | [controllers/distillator/cache_controller_test.rb](../test/controllers/distillator/cache_controller_test.rb) | [services/distillator/cache_compare_test.rb](../test/services/distillator/cache_compare_test.rb) | Cache index, comparison, diagnostics, freshness/provenance and UI actions. **Review duplicated view assertions without removing stored-evidence cases.** |
| S30 Resume interrupted jobs idempotently | 87 | [jobs/refresh_website_job_test.rb](../test/jobs/refresh_website_job_test.rb) | [services/resource_lists/coordinated_refresh_test.rb](../test/services/resource_lists/coordinated_refresh_test.rb) | Advisory locks, repeated imports, interrupted receipts and no partial publication. **Retain locks/retries and crash recovery distinct from successful refresh.** |
| S31 Replay frozen QA evidence without live side effects | 137 | [services/resource_lists/danse_danse_virgin_copy_lifecycle_test.rb](../test/services/resource_lists/danse_danse_virgin_copy_lifecycle_test.rb) | [services/resource_lists/offline_cached_page_audit_test.rb](../test/services/resource_lists/offline_cached_page_audit_test.rb) | Private snapshots, replay completeness, held/provisional identities, QA isolation. **Migration/data hold: synthetic pass is not published real-data parity.** |
| S32 Keep test boot schema and documentation guards trustworthy | 81 | [scripts/run_local_tests_test.rb](../test/scripts/run_local_tests_test.rb) | [foreign_key_ordered_fixtures_test.rb](../test/foreign_key_ordered_fixtures_test.rb) | Disposable database checks, migration readiness, environment and fixture hygiene. **Retain test-environment safety; never trade it for fewer tests.** |

## What actually overlaps, and what does not

| Behavior | Higher-level evidence | Targeted evidence | Decision |
| --- | --- | --- | --- |
| Ordinary XML URL extraction | Controlled two-document capture through real discovery/cache/DSL; exact Event URLs | Single-sitemap DSL path and replay cases | Possible semantic overlap, but no XML fault/subsumption proof here; retain |
| Native URL-key aggregate | The integration-file copy calls the same unit directly; no transport boundary | Four dedicated cases cover all aggregate values and normalized URLs | Propose removing both aggregate copies; retain dedicated cases and route/cache contracts |
| Concurrent cache collision | Nested-write integration passes F07: it is not a simultaneous-insert case | Real PostgreSQL race tests catch three failures with retry disabled | Retain real race cases; nesting does not subsume concurrency |
| Shadow redirect history | Real Mechanize comparison catches F08 | All 30 mocked FetchService tests pass that fault | Retain real history integration; mocks do not subsume it |
| Query identity / legacy decoding | The selected Wringer integration file passes F03 and F04 | Targeted URL-key cases detect both | Retain exact query/legacy tests despite successful native workflow |
| Historical missing-marker protection | Three coordinated refresh tests detect F05 | Both HistoricalExclusion tests detect F05, including reversible persistence | Related assertions, but not complete subsumption across probe/receipt/archival branches; retain |
| Date multiset identity | All 47 coordinated refresh cases pass F06 | Repeated performance occurrence test fails F06 | Retain targeted Dates case |
| Established RDF conflicts | Both selected workflows pass the F09 guard-removal fault; other conflict checks still hold | Direct resolve_identity isolation is not demonstrated by this sample | Survivor: investigate independent guard observability versus redundant defense before adding or deleting a test |
| Incomplete acquisition | WebpageAcquisition workflow detects F10 | CoordinatedRefresh has separate transactional/import cases | Retain acquisition pipeline coverage; correspondence must not gate fetches |
| Reviewed Statements / provisional export | Distinct controller/helper/workflow tests detect F11 and F12 | Different consumers and side effects are asserted | Retain independent protections |
| Cache hint filtering | Same query, data and result assertion in two tests | Both detect F13 | Propose one named copy for consolidation; neither currently proves a no-load/performance assertion |
| Multi-location EventSeries | Two tests use the same RDF files, same subject and only compare triple count | Both detect F14 no-op transformation | Propose one copy; separately review count-only oracle weakness, not accepted as semantic RDF parity |
| Challenge response | Both labels use identical HTML with no lang attribute | Both detect F15 missing trust reason | Propose one copy; preserve challenge and HTML-language failure partitions elsewhere |
| Visible trace after refresh | Identical request, cookies, session and redirect/assertion sequence | Both detect F16 missing trace heading | Propose one copy; retain hidden/error/stale trace and response-contract cases |
| Frozen RDF / production-equivalent / semantic fixture checks | Golden graph equality and current implementation comparison | Explicit semantic assertions constrain what a changed golden baseline may mean | Retain: these protect different data/implementation assumptions during migration |

There are **nine identical-body groups**. Five are distinct-source comparison groups above; four are generated parameter families. The generated families cover single/all readiness, manual overrides across five statuses, and refresh selection/status variants. They are not duplicate scenarios merely because their block body and source location are identical. Keep their distinct parameters.

The six concrete proposals and their retained test IDs are recorded in `subsumption-decisions.json`. No proposal retires an old/new backend implementation path. The exact copied integration URL-key body uses the same native function as the unit tests; genuinely legacy decoding and actual compatibility routes remain retained.

## Controlled faults and retained detection

Every experiment ran through `bash script/run_local_tests.sh` against a newly created disposable PostgreSQL 17 database. Network is blocked by the normal test harness. Each source mutation was a pinned, single-anchor change; no syntax/boot failure is counted as a detection. The reporter records completed test IDs and assertion/behavior failures. Sources are restored in finally, with a passing restored control after each group. The runner locks the worktree, refuses dirty or non-baseline target sources, and restores on normal exceptions, interrupt and SIGTERM. SIGKILL or executor loss cannot execute finally: inspect the diff before reuse.

| Fault | Behavioral change | Observation | Retained-suite evidence |
| --- | --- | --- | --- |
| F01 | Preserve requested URL fragments | Distillator::WringerUrlKeyTest: 4/16 detected; WringerContractDistillatorTest: 2/14 detected | 4 retained tests detect it |
| F02 | Preserve legacy scheme injection | Distillator::WringerUrlKeyTest: 4/16 detected; WringerContractDistillatorTest: 2/14 detected | 4 retained tests detect it |
| F03 | Preserve query identity | Distillator::WringerUrlKeyTest: 3/16 detected; WringerContractDistillatorTest: 0/14 detected | 3 retained tests detect it |
| F04 | Decode legacy URLs exactly once | WringerContractDistillatorTest: 0/14 detected; Distillator::WringerUrlKeyTest: 1/16 detected | 1 retained tests detect it |
| F05 | Missing Dates require positive historical evidence | ResourceLists::CoordinatedRefreshTest: 3/47 detected; ResourceLists::HistoricalExclusionTest: 2/2 detected | 5 retained tests detect it |
| F06 | Keep duplicate performance occurrences in Date fingerprints | SavedEventDatesTest: 1/4 detected; ResourceLists::CoordinatedRefreshTest: 0/47 detected | 1 retained tests detect it |
| F07 | Retry the persistence collision without another fetch | Distillator::FetchCacheWriteRaceTest: 3/6 detected; ResourceListCacheReentrancyTest: 0/4 detected | 3 retained tests detect it |
| F08 | Isolate native Shadow redirect evidence | Distillator::FetchServiceTest: 0/30 detected; ResourceListCacheReentrancyTest: 1/4 detected | 1 retained tests detect it |
| F09 | Reject conflicting established RDF identities | ResourceLists::CoordinatedRefreshTest: 0/47 detected; StoredPairingAuditTest: 0/46 detected | Survived; unresolved observability question |
| F10 | Acquire available Event URLs before incomplete pairing/discovery holds | ResourceLists::CoordinatedRefreshTest: 0/47 detected; ResourceLists::WebpageAcquisitionTest: 2/8 detected | 2 retained tests detect it |
| F11 | Never refresh a manually reviewed Statement | StatementsHelperRefreshTest: 5/44 detected; StatementsControllerTest: 0/109 detected | 5 retained tests detect it |
| F12 | Provisional RDF identities remain unpublished | EventsControllerTest: 0/16 detected; WebpageTest: 0/2 detected; ResourceLists::WebpageAcquisitionTest: 2/8 detected | 2 retained tests detect it |
| F13 | Apply cache hint filtering before pagination | Distillator::CacheIndexQueryTest: 3/13 detected | 2 retained tests detect it |
| F14 | Build subevents for multi-performance RDF | JsonldGeneratorTest: 7/37 detected | 6 retained tests detect it |
| F15 | Report untrusted challenge HTML in bilingual link evidence | ResourceLists::PairedEventLinkAuditTest: 2/11 detected | 1 retained tests detect it |
| F16 | Render visible persisted trace after refresh redirect | StatementsControllerTest: 11/109 detected | 10 retained tests detect it |

**15/16 faults were detected**, and all 15 remain detected by recorded retained test IDs after subtracting the six proposals. One survivor remains; it is not counted as a pass. This is targeted fault injection, not an exhaustive mutation score. Mutants were run in the focused groups including proposed removals; retained detections are the remaining observed failing test IDs. A second filtered mutant run was not executed.

The three groups have 409 unique baseline test IDs. Baseline/restored runs passed at 123/1,057 assertions, 272/2,375 and 170/1,085 respectively. The finite kill matrix has a mathematical minimum of 13 tests for the 15 detected faults. **Do not use that 13-test set as an application suite**: it omits most of the 32 scenarios and cannot detect F09. This demonstrates why optimizing mutation score alone is an unsafe definition of the smallest retained suite.

## Validation status

The proposed suite was actually executed by filtering, not deleting, the six candidate methods: **3,446 tests / 21,855 assertions / 0 failures / 0 errors / 1 existing skip**, exit 0. The runner independently verified the exact runtime count and that none of the six excluded IDs executed. [Machine-readable validation](qa/test-subsumption/retained-suite-validation.json).

The existing skip is `DslContractTest#test_real_world_ticket_extraction_pipeline_preserves_semantics`; it remains a coverage limitation, not an accepted pass or a change made by this audit. All application source files were verified restored, and no original *_test.rb file was changed.

Static discovery found 343 non-browser *_test.rb files; 335 contribute runnable methods. Eight files contain no discovered runnable methods (six model scaffolds and two Artsdata scaffolds). They are not counted as coverage and were not deleted. No runnable-empty file is treated as an integration test merely because of its name.

The previous full baseline was 3,452 tests / 21,883 assertions, zero failures/errors and one existing skip. It is prior observed evidence, not rerun here. Runtime inventory intentionally executed zero tests using an impossible-name filter. That process returned exit 1 with zero reported failures; its JSON collection was verified at 3,452 unique methods and then matched by the retained-profile count. It is collection evidence, not a passing test execution.

No private PdA or Cogeco replay was run for this audit. The unresolved published RDF parity, complete live Shadow qualification and invalid-Date publication-policy contract remain outside the claimed passes. The Health private-data contract and the intentionally failing proposed Date contract remain separate opt-in acceptance gates; they were not removed or used to change expected results.

## Proposed consolidation and next review

1. Keep all tests until a separate removal change is reviewed. The proposal filters six methods without editing their source, preserving shared history and all assertions for inspection.
2. If accepted, remove only the six named copies. Keep the four dedicated URL-key cases, actual route compatibility, legacy decoding, concurrent/reentrant/validation collisions, and the other named replacement tests.
3. Next inspect semantic overlap within coordinated refresh, generic pagination and site-specific pager evidence. Compare exact terminal evidence, query encoding, occurrence order, identity authority, mocks and implementation path before grouping fixtures or retiring cases. Similar titles are insufficient. Preserve parameter partitions when consolidating setup.
4. Investigate F09's surviving guard mutation: establish whether a production entry point can reach the owner resolver without an earlier conflict verdict. If existing higher-level tests already enforce the invariant at every reachable entry, document the second guard; otherwise add the smallest missing observable condition to an existing scenario before adding another test class. No production guard should be removed based on this audit.
5. Review the retained EventSeries count-only oracle separately. An unchanged triple count does not establish correct identities, predicates, dates or language tags. Existing golden and independent semantics checks remain essential; do not regenerate them to match a mutation.
6. Preserve old/new/native/legacy/Shadow/differential and frozen-publisher checks while migration is unaccepted. The inventory tags 759 methods heuristically for migration review; that tag is not a manually certified deletion/admission rule.
7. Apply the new AGENTS.md guidance before future tests: name the behavior and unique failure condition, look for existing higher-level coverage, extend it when the same path/data assumptions apply, and retain a separate test when the boundary is distinct.

## Reproduction

Use the existing runtime and an already initialized owned local PostgreSQL 17 *_test database. Do not reset an application database. All output directories below must be new.

```sh
# Collect exact runnable IDs without execution; append the collector and impossible
# filter to the same full non-browser paths used by run_subsumption_retained_suite.py.
CONDENSER_TEST_INVENTORY=/private/new-inventory.json \
  bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55439 \
  --db footlight_condenser_subsumption_test -- \
  test/controllers test/docs test/helpers test/integration test/jobs test/mailers \
  test/models test/presenters test/queries test/scripts test/serializers \
  test/services test/shared test/tasks test/test_hygiene \
  test/foreign_key_ordered_fixtures_test.rb test/contracts/subsumption_inventory.rb \
  -n '/__SUBSUMPTION_INVENTORY_ONLY__/'
ruby script/qa/subsumption_test_bodies.rb /private/new-inventory.json /private/new-bodies.json
python3 script/qa/build_subsumption_audit.py --inventory /private/new-bodies.json --output /private/new-map

# Mutates only pinned application sources in this disposable audit worktree and
# restores them. Use separate new output paths for each of the three configs.
CONDENSER_AUDIT_FAULTS=1 python3 script/qa/run_subsumption_faults.py \
  --config script/qa/subsumption_faults.json --db footlight_condenser_subsumption_test \
  --pgport 55439 --output /private/new-core-faults
# Repeat with subsumption_workflow_faults.json and subsumption_duplicate_faults.json.

python3 script/qa/run_subsumption_retained_suite.py \
  --db footlight_condenser_subsumption_test --pgport 55439 \
  --output /private/new-retained-run
```

The runner checks the runtime count and that no excluded ID executed. Scripts preserve every original test file. Baseline target code, identifiers, fault anchors, source hashes and the exact proposed retained set are committed so the experiment can be repeated without production/staging access.
