# Hierarchical behavioral test clusters — December 4, 2026

## Outcome and limits

The PR #42 suite is now organized as **one pipeline root → eight functional clusters → 32 critical scenarios → 355 narrow source/scenario partitions**, with all **3,452 existing cases** indexed. Tests have explicit cross-component memberships; execution dependencies are distinct from assertion/subsumption evidence.

The current defensible proposal remains **3,446 existing tests**, removing six reviewed copies after approval. The full original and retained suites, all eight retained clusters, and original-versus-retained fault comparisons were executed. **No original test or application source was changed.**

The requested success criterion is **partially demonstrated**: four major clusters have a supported reduction. Discovery, Extraction, Historical recovery and Migration qualification do not yet have a justified cut. Their tests remain retained. This audit does not certify a global minimum or declare all lower-level tests redundant because a parent passes.

[Cluster map](qa/hierarchical-clusters/cluster-map.json) · [Parent-child matrix CSV](qa/hierarchical-clusters/parent-child-matrix.csv) · [Full matrix with named test-set references](qa/hierarchical-clusters/parent-child-matrix.json) · [Per-test inputs, assertions, mocks, paths and memberships](qa/hierarchical-clusters/test-evidence.json.gz) · [Validation](qa/hierarchical-clusters/validation.json) · [Paired faults](qa/hierarchical-clusters/paired-fault-comparison.json) · [Cleanup specifications](qa/hierarchical-clusters/cleanup-proposals.json)

Baseline: PR #42 commit `be9deb208b8226a069fc60b729432710ff049f2a`; application fault anchors remain pinned to its unchanged integration ancestor `c64746f`. Existing Ruby/PostgreSQL tooling was reused with two newly created disposable PostgreSQL 17 databases. No production/staging service, live publisher or private acceptance snapshot was accessed.

## Hierarchy and cross-cluster coverage

```mermaid
flowchart TD
  T["Fetch, cache and pacing"] --> D["ResourceList discovery"]
  D --> I["Acquisition and identity"]
  I --> E["Extraction and reviewed Statements"]
  E --> I
  E --> H["Historical lifecycle"]
  H --> I
  I --> P["Publication and completion"]
  P --> O["Operations and Health"]
  O --> Q["Migration and release qualification"]
```

This diagram shows the principal data flow; the JSON contains all declared dependencies. Acquisition queues extraction, whose saved evidence drives later reconciliation, so the **execution dependency graph has feedback**. The containment hierarchy itself is acyclic. Qualification is a cross-cutting release obligation, not a claim of successful real-data parity.

Each cluster defines an observable contract and names its highest-level workflow files. Each scenario retains PR #42's behavioral definition. A narrow child is a subset of methods in a source file for that scenario; the same physical file can contribute several children. Counts below use primary ownership and sum once to the suite total. Observed-call and related-scenario memberships overlap and must not be added as extra tests.

| Cluster | Observable contract | Original → retained cases | Original → retained assertions | Current decision |
| --- | --- | ---: | ---: | --- |
| T — Transport, cache and pacing | An admitted actual request returns qualified evidence or a structured failure while retaining safe last-good content and request identity. | 1091 → 1088 | 8981 → 8972 | Bounded reduction proposed |
| D — ResourceList discovery | The existing DSL produces the ordered eligible inventory; pagination completion and partial evidence remain explicit. | 565 → 565 | 2075 → 2075 | Retain; no safe reduction demonstrated |
| E — Extraction and reviewed Statements | Selected DSL execution preserves accumulation, aborts atomically and keeps reviewed values authoritative while producing typed Dates, Prices and Locations. | 253 → 253 | 1070 → 1070 | Retain; no safe reduction demonstrated |
| I — Acquisition and bilingual identity | Eligible webpages progress independently; correspondence can merge identities only with supported authority and no ownership or reviewed-value conflict. | 164 → 163 | 1009 → 1006 | Bounded reduction proposed |
| H — Historical lifecycle and recovery | Only current positive evidence excludes past Events; uncertainty, reviewed future Dates and retryable receipts preserve recoverability. | 32 → 32 | 282 → 282 | Retain; no safe reduction demonstrated |
| P — Publication and completion | Only resolved eligible Events publish with preserved RDF semantics, after actual refresh completion and without partial unsafe identity publication. | 239 → 238 | 1062 → 1061 | Bounded reduction proposed |
| O — Operations and Health | Operators see scoped evidence and save intended configuration without converting unknown state into verified source or Event health. | 849 → 848 | 5838 → 5823 | Bounded reduction proposed |
| Q — Migration and release qualification | Legacy/native/Shadow changes, copies, schema evolution and frozen replay retain data identities and report unavailable acceptance evidence honestly. | 259 → 259 | 1566 → 1566 | Retain; no safe reduction demonstrated |

The compressed evidence file contains symbolic literals and their byte hashes (including intentionally malformed input), assertion expressions, mocks and helper call names, original source hashes, observed application methods and explicit multi-cluster memberships for every case. Helper expansion and runtime data values are not inferred. Observations use main-thread Ruby calls including setup/teardown; they are not branch coverage, worker-thread tracing or proof that an observed result was asserted.

## Recursive subsumption decisions

Every containment edge and the six reviewed copy relationships has a matrix row. All four criteria are explicit: relevant behavior executes; the observable outcome is verified; important failure conditions are detected; implementation path and data assumptions match. Unknown values stay null.

| Classification | Relationships | Meaning |
| --- | ---: | --- |
| Subsumed | 6 | Named retained cases provide the reviewed current input/setup/oracle contract, corroborated by the paired faults |
| Partially subsumed | 2 | A sampled parent/child detection overlaps; further conditions remain independently unproven |
| Independent | 4 | A selected child catches a controlled condition that all chosen tested parents miss |
| Unverified | 389 | Shared calls or passing parents do not establish equal oracles, mocks, inputs or complete failure detection |

The matrix points to exact parent and child ID sets through the cluster map's test index. It includes observed overlap counts and per-test evidence references. It does not collapse unknown relationships into green coverage. In particular, query identity, legacy decoding, Date multisets, real cache collisions and real Mechanize history retain their independent protections.

Recursive optimization is conservative: each node retains the union of its child obligations, subtracting only the six proven copy proposals. No child is retired merely because a broader test belongs to its parent cluster. Shared fixtures/parameterized families remain explicit distinct data partitions. This is a bounded retained proposal, not a solver claiming that the unknown 389 edges are redundant.

## Controlled faults: original versus retained

All 16 PR #42 faults were rerun against **both** the original focused set and the actual filtered retained set, on the same mutation before source restoration. The runner records each phase separately, rejects empty/boot-only evidence and validates before/after controls. This replaces PR #42's earlier inference from retained detector IDs with direct paired execution.

- The unchanged original cases detect **15/16**; the retained original cases detect the same **15/16**. **No demonstrated condition loses detection.**
- F09 remains undetected by the old cases, but the two explicitly new audit probes detect it in both runs: audit-augmented detection is **16/16**. The probes are not silently counted as protection that the old 3,452 cases already had.
- Original controls: **411 cases**; retained controls: **405**. Both restored controls pass. Those totals include the two opt-in ownership probes; they are not the full-suite denominator.
- All mutation targets were restored. Passing synthetic faults do not establish published RDF parity, migration readiness or absence of other surviving faults.

### F09: an independently necessary locked-import boundary

The ordinary conflict fixture is held by earlier reconciliation verdicts, so the second owner check does not become observable. The same resolver is called again **under lock** in `CoordinatedRefresh#import_group` after earlier vetting. A deterministic late identity change at that boundary exposes the missing protection when F09 removes the guard.

The audit reuses the existing coordinated refresh setup. One probe calls the locked resolver directly; the other changes the second established owner immediately before import, then verifies that import aborts, the transaction rolls back, identities remain unchanged and selected ResourceList Statements do not publish. The unmodified implementation passes **2 probes / 16 assertions**; both probes fail under F09. This is deterministic interleaving, not a claim of a distributed concurrent-write test.

[F09 investigation](qa/hierarchical-clusters/f09-investigation.json) recommends promoting **one late-owner workflow regression** after review. The direct probe can remain audit evidence unless a separate resolver API obligation warrants a permanent case. No production guard should be removed. If that one additional regression is accepted alongside the six removals, the projected ordinary suite is **3,447 cases**, not 3,446. Its assertion count must be measured on the cleanup head.

## Execution-context defect discovered and corrected

The first localized runner loaded only selected source files. `StatementsHelperTest` is reopened across files, so this omitted setup callbacks containing no-fetch expectations. The run passed while assertions were lost: **42 cases / 79 assertions** across the initial partial-definition runs. These results were rejected.

The corrected runner **loads the entire normal definition context and filters only execution**. All eight retained clusters were rerun, with exact selected IDs and per-case assertion counts compared to the original full run. Every retained case now has the same assertion count as its full-suite baseline. Counts alone are not proof of semantic coverage, but a count loss here exposed a real omitted setup condition.

The runner now refuses stale test inventories and includes a baseline-assertion loss guard. New/changed test files require unfiltered full CI and inventory regeneration. This avoids silently omitting new tests or reopened-class hooks. Shared fixtures and helpers remain authoritative rather than being copied into another runner.

## Executed validation

| Run | Cases | Assertions | Result |
| --- | ---: | ---: | --- |
| Original full suite with application-path observations | 3,452 | 21,883 | PASS; one existing skip |
| Retained full suite | 3,446 | 21,855 | PASS; same existing skip |
| Union of eight independently run retained clusters | 3,446 | 21,855 | PASS; zero per-case assertion differences |
| Pagination scenario S02 | 188 | 507 | PASS |
| Actual cache-query affected plan | 619 | 5,054 | PASS |
| CI selector policy checks | 12 | — | PASS |
| New opt-in ownership probes | 2 | 16 | PASS without mutation; detect F09 |

The existing skip is `DslContractTest#test_real_world_ticket_extraction_pipeline_preserves_semantics`. The known invalid-Dates publication requirements contract remains a separate unresolved gate. Neither has been deleted, renamed into a pass or accepted as a successful replay. JavaScript/browser suites were not rerun because no frontend behavior changed; they remain external required checks. Private PdA/Cogeco and frozen published-output acceptance were not executed.

## Quantified maintenance proposal

The six copy proposals remove **six independently maintained method bodies**, **28 repeated assertions** and **53 method-source lines** on the reviewed baseline. The audit itself removes none. The runtime reduction is about **0.17%**; larger reductions are not yet supported by demonstrated subsumption. Do not equate fewer executed cases with fewer independent data assumptions.

Four generated parameter families in PR #42 remain intact. They already share implementation while covering different statuses/modes. Discovery's site-specific encoding/terminal cases, Extraction's abort/type boundaries, Historical recovery's receipt/unknown-Date cases and Migration's old/new/frozen-data assumptions are retained until stronger comparisons justify another cut.

## Hierarchical CI selection

The model supports a major cluster, any scenario or a narrower source/scenario node, and deduplicated unions. Selection preserves all normal test definitions. Test IDs are passed in a process-local audit filter instead of an enormous command-line regex.

- A localized, reviewed leaf rule selects the relevant scenarios plus **every observed caller**, widening to complete source-file partitions. The measured cache-query plan is 621 original / 619 retained cases; the readiness plan is 633 cases. These are advisory plans, not claims of exhaustive hidden dependencies.
- Multi-component/parent changes follow declared transitive consumer dependencies and observed cross-cluster consumers.
- Shared transport, DSL state, core models, schema/configuration and test infrastructure select the full pipeline. Unknown/unobserved changes also select full; an empty set never means success.
- Release/migration plans retain JavaScript/browser checks, private source evidence, frozen published RDF parity and unresolved contract obligations. Missing private evidence remains INCONCLUSIVE.
- Existing full GitHub CI is unchanged. The selection model should be reviewed and compared with full CI before any enforcement rollout.

[Selection model](qa/hierarchical-clusters/ci-selection-model.json) records dependencies, observed file-to-test indices, source fingerprints, explicit leaf rules and external gates. The node hierarchy and the execution dependencies are separate: calling a method may require a test to run without proving that the method's behavioral contract is asserted.

## Separate cleanup changes after review

The four [prepared cleanup specifications](qa/hierarchical-clusters/cleanup-proposals.json) cover Transport (three copies), Identity (one challenge copy plus the proposed late-owner regression), Publication (one identical RDF fixture case) and Operations (one identical trace case). Each names retained replacements, fault comparisons and final suite gates.

No cleanup branch or deletion PR is opened before audit review. That preserves the explicit constraint to keep all existing tests during the audit. The four unreduced clusters stay as separately documented follow-up review work; they are not presented as optimized minima.

## Reproduction

Use an isolated worktree and an owned, schema-matched local PostgreSQL 17 *_test database. Reuse the installed runtime; do not reset an application database. Each output directory must be new. The normal source baseline remains pinned by PR #42's inventory.

```sh
# Full original observation: use the normal full non-browser paths documented
# in script/qa/run_subsumption_retained_suite.py, plus these two opt-in collectors:
# CONDENSER_CLUSTER_PATHS=/private/paths.json
# CONDENSER_AUDIT_RESULTS=/private/original-results.json
# bash script/run_local_tests.sh ... -- <normal paths>
#   test/contracts/hierarchical_paths.rb test/contracts/subsumption_results.rb

ruby script/qa/hierarchical_test_details.rb \
  docs/qa/test-subsumption/test-inventory.csv /private/details.json

CONDENSER_AUDIT_FAULTS=1 python3 script/qa/run_subsumption_faults.py \
  --config script/qa/hierarchical_faults.json \
  --retained-proposal docs/qa/test-subsumption/retained-suite-proposal.json \
  --db footlight_condenser_clusters_test --pgport 55440 \
  --output /private/new-paired-faults

python3 script/qa/build_hierarchical_clusters.py \
  --paths /private/paths.json --details /private/details.json \
  --faults /private/new-paired-faults/report.json \
  --results /private/original-results.json --output /private/new-hierarchy

python3 script/qa/run_hierarchical_cluster.py \
  --model docs/qa/hierarchical-clusters/ci-selection-model.json \
  --cluster S02 --mode retained --db footlight_condenser_clusters_test \
  --pgport 55440 --output /private/new-pagination-run

python3 script/qa/run_hierarchical_cluster.py \
  --model docs/qa/hierarchical-clusters/ci-selection-model.json \
  --mode retained --db footlight_condenser_clusters_test \
  --pgport 55440 --output /private/new-full-retained-run

python3 script/qa/select_hierarchical_clusters.py \
  --model docs/qa/hierarchical-clusters/ci-selection-model.json \
  --changed app/services/distillator/cache_index_query.rb --level leaf \
  --output /private/new-ci-plan.json
python3 -m unittest discover -s test/scripts -p hierarchical_selection_test.py
```

For a named test set, the map's `test_ids` and `case_indices` resolve every hierarchy member. Parent/child matrix sets reference that same index. The gzip evidence retains per-case source, input, oracle, mock and observed-path details. No downloaded publisher HTML, database credentials or private dump content is included.
