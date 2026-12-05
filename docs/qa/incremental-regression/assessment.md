# Advisory incremental Rails assessment

**Local validation passed; Actions qualification is blocked. Keep PR #59 draft.**

Implementation tested: `94e9b4b2d4ddfd0d9b5ba02d49ae6a414834a4b5`.
Inventory reference: `2f75a253af361fc0727033308b7598873087be54`.
Staging base remains `552e7902406af5c871c4572a56ec3f6daecee729` (checked read-only).
Later commits preserve reports only. The explicit inventory reference is not presumed passing full-suite evidence.

## Observed results

| Check | Result |
| --- | --- |
| Tooling, including real Minitest/Bundler cases | 62 passed |
| Runtime discovery | 3,381 reference / 3,382 candidate IDs; zero tests executed during discovery |
| Incremental inclusion | 2,397 retained baseline core IDs + one new ID; all 11 methods in the changed Health file included |
| Selected control | 2,398 tests, 16,247 assertions; no failures/errors/skips |
| Independent full control | 3,382 tests, 21,507 assertions; no failures/errors, one reviewed existing skip |
| Independent comparison | PASS; no ID, outcome, assertion or skip discrepancies; no missed failures or missing baseline core IDs |
| Native Rails counters versus reporter | PASS across all 19 stages, using the unchanged PR #56 log parser |
| Archived evidence integrity | Six archives decompressed; 19 complete receipt/artifact checksum sets verified |

Selection is genuinely reduced: **984 fewer tests (29.1%)**, with no fallback. No tests were deleted. The advisory workflow also runs the full control; its total workload therefore exceeds a full-only run. Full Rails CI remains authoritative.

The existing `DslContractTest#test_real_world_ticket_extraction_pipeline_preserves_semantics` skip remains visible and explicitly allowed. Passing these checks does not resolve its extraction drift.

## Controlled faults

Every pair ran on identical pinned source plus the recorded mutation, using separate fresh databases. Failure counts below are expected mutation detections, not failures in the unmodified candidate.

| Mutation | Selected/full detections | Restored control | Result |
| --- | --- | --- | --- |
| Health duplicate diagnostic link | Same 4 failures | 11 tests / 77 assertions | PASS |
| Cache hint filtering disabled | Same 3 failures | 13 / 25 | PASS |
| ResourceList acquisition disabled | Same 21 failures + 7 errors | 43 / 545 | PASS |
| Positive publisher past-marker requirement removed | Same 3 failures | 43 / 545 | PASS |
| Unsupported natural correspondence accepted | Same 7 failures + 1 error | 43 / 545 | PASS |

All five comparisons had **zero missed full-suite failures and zero common-result differences**. Original application bytes were restored after every mutation; the execution worktree is clean. Each experiment has a separate `fault-*-94e9b4b-summary.json` and checksummed archive. [The control report](control-94e9b4b-summary.json), [native-counter audit](native-summary-crosscheck.json), [archive audit](archive-integrity.json) and [machine assessment](assessment.json) preserve the evidence.

## Reviewed coverage and scope

Recovery audit found that the initial policy omitted 384 IDs shared with PR #49's recorded cache/Health selections. That was corrected before current-source qualification. Their recorded union has 875 IDs: **all 826 present in this staging snapshot are retained**; **49 are absent** and explicitly listed as unverified obligations in [the reconciliation](reviewed-coverage-reconciliation.json). Forty shared IDs occur in changed test files; 786 have identical test-file bytes. Matching names alone is not claimed as cross-branch semantic-equivalence proof.

The absent IDs comprise 48 later Health cases and one historical-retry case. Their tests remain on the original branch. This integration does not silently retire them, import their entire application ancestry, or claim that they passed on staging. Broader feature/backport equivalence still needs separate review.

The earlier 2,014-test comparison passed its then-recorded configuration, but does not satisfy the amended retention requirement. The interrupted `392f257` control remains inconclusive. Neither was relabelled as current-source evidence. The four completed historical cleanup campaigns were not repeated.

Local runtime: Ruby 3.4.12, PostgreSQL 17.12, Node 24.22.3. Assets, gems, read-only legacy fixture, source/policy, database identities, commands, exits and timings are fingerprinted in receipts. CI requests Node 26 and requires its own qualification. Browser-system tests are outside this comparison, consistently with the unchanged full Rails workflow. No private snapshot/live-site/published-RDF replay was executed; synthetic regression success is not real-data publication-parity acceptance.

## Actions attempts and remaining gate

| Run | Tested source | Observed result |
| --- | --- | --- |
| [Trial 1](https://github.com/culturecreates/footlight-condenser/actions/runs/47473518765) | `90e0cac` | Baseline checkout could not see installed bundle; no runtime comparison |
| [Trial 2](https://github.com/culturecreates/footlight-condenser/actions/runs/47474125972) | `ac95118` | Shared bundle path incorrectly included Ruby ABI suffix; no runtime comparison |
| [Trial 3](https://github.com/culturecreates/footlight-condenser/actions/runs/47474587209) | `e92beca` | Initialization passed; unchanged guard rejected Docker-forwarded TCP |
| [Trial 4](https://github.com/culturecreates/footlight-condenser/actions/runs/47475217704) | `392f257` | Organization Actions policy rejected external actions before startup; zero jobs/artifacts |

Bundle-root corrections have regression coverage; the harness now honors the original guarded Unix socket in CI, without a published database port. The database guards and existing full workflow/report generator are unchanged.

**None of these runs qualifies the current implementation.** No Actions run exists yet at `94e9b4b`. GitHub's trial-4 annotation forbids `actions/checkout@v7`, `ruby/setup-ruby@v1`, `actions/setup-node@v4` and `actions/upload-artifact@v4`, because actions must be owned by `culturecreates`. Administrator approval or approved organization-owned equivalents are required. No policy bypass was attempted.

After that decision, use authenticated Git to push a new unique annotated tag at the exact intended source. At report preparation, `ci/advisory-rails/trial-5` was unused:

```bash
git fetch origin feat/incremental-regression-staging-20261205
git tag -a ci/advisory-rails/trial-5 94e9b4b2d4ddfd0d9b5ba02d49ae6a414834a4b5 \
  -m '{"baseline_sha":"2f75a253af361fc0727033308b7598873087be54","purpose":"advisory qualification after organization action approval"}'
git push origin refs/tags/ci/advisory-rails/trial-5
```

Inspect actual discovery, selected execution, independent full execution, and verification artifacts. `--require-reduced` rejects a full fallback/full-sized plan; running full twice never qualifies reduced selection. If relevant runtime source/configuration changes, publish a new checkpoint and use new source-bound evidence. Do not repeat completed experiments solely because documentation changed.

## Reproduction

The [operating guide](../../advisory-incremental-rails.md) documents `script/ci/run_incremental.py` as the reusable entry point. Actual commands are preserved in each archived receipt. This control used port 55447 and separate newly initialized `footlight_condenser_advisory_final_selected_recovery_test` / `footlight_condenser_advisory_final_full_recovery_test` databases:

```bash
python3 -m unittest discover -s test/ci -p '*_test.py'
python3 script/ci/run_incremental.py compare \
  --source-sha 94e9b4b2d4ddfd0d9b5ba02d49ae6a414834a4b5 \
  --base-sha 2f75a253af361fc0727033308b7598873087be54 \
  --baseline tmp/incremental-reviewed/base-inventory \
  --candidate tmp/incremental-reviewed/head-inventory \
  --db footlight_condenser_advisory_final_selected_recovery_test \
  --full-db footlight_condenser_advisory_final_full_recovery_test \
  --pgport 55447 --require-reduced --output NEW_OUTPUT_DIRECTORY
```

Faults use `script/ci/controlled_regression_fault.py` with explicit isolated-fault mode, the same pinned sources/inventories and separate fresh databases; exact per-fault commands are archived. Every Rails execution invokes `bash script/run_local_tests.sh`. Existing databases, main/staging refs, live Redis/Sidekiq, private datasets and published RDF were not modified. Nothing was merged or deployed.

**Recommendation:** proceed to the required Actions trial once approved actions are available. Keep selection advisory and PR #59 draft; local success is not sufficient to declare this assignment qualified.
