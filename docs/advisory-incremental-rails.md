# Advisory incremental Rails regression

The full Rails suite remains authoritative. This mechanism retains reviewed baseline coverage and adds every new runtime test ID and every method affected by a changed test-definition file. All definitions load normally; only execution is filtered. There is no fixed test-count target and no automatic test deletion.

## Manual Actions qualification

Create a unique annotated `ci/advisory-rails/*` tag at the intended, already-pushed candidate commit. Its JSON message may specify `{"baseline_sha":"<full ancestor SHA>","purpose":"<trial description>"}`. Without an annotation, the workflow uses the actual merge-base with staging. A chosen inventory reference is not presumed passing full-suite evidence. Source changes since that reference are checked against the tracked selection policy.

`manual-incremental-rails.yml` creates disposable PostgreSQL 17 databases, discovers actual baseline/candidate runtime IDs, executes selected tests and an independent full control, and independently verifies the comparison. Both share the resolved gem bundle and built assets; the full control uses a separate database. Initialization and execution use the original guarded Unix socket in CI; no database port is published. No application database is used.

Inspect `trial-source.json`, both inventory receipts, `comparison/plan.json`, selected/full receipts and `comparison/verification.json` in the Actions artifact. A successful reduced qualification requires `PASS_ADVISORY_COMPARISON`, `incremental_qualified: true`, a genuine subset, and no execution-ID, outcome, assertion, skip or exit discrepancies. Both control suites must pass. An unreviewed skip fails verification.

Unknown/shared dependencies, removed runtime IDs/files, unresolved definitions and incompatible evidence fail closed. `--full-fallback` explicitly permits full execution; it never qualifies reduced selection or retires reviewed coverage. The Actions trial also sets `--require-reduced`, so a full-sized/fallback plan is blocked before wasteful double-full execution. The existing full-suite workflow is unchanged.

## Local reproduction

Use clean worktrees at exact published commits and explicitly initialized, disposable databases matching each checkout's schema. The harness runs every Rails command through `bash script/run_local_tests.sh`; it never initializes or resets a database itself. Execution accepts only the existing guarded transports: PGHOST=/var/run/postgresql or explicit 127.0.0.1 (the default when unset). Routing overrides are rejected before evidence queries. Do not supply credentials or remote database URLs.

From the candidate checkout:

```bash
python3 -m unittest discover -s test/ci -p '*_test.py'
python3 script/ci/run_incremental.py discover --root ../baseline \
  --source-sha BASE_SHA --db footlight_condenser_inventory_base_test \
  --pgport PORT --output tmp/trial/base-inventory
python3 script/ci/run_incremental.py discover --source-sha HEAD_SHA \
  --db footlight_condenser_inventory_head_test --pgport PORT \
  --output tmp/trial/head-inventory
python3 script/ci/run_incremental.py compare --source-sha HEAD_SHA --base-sha BASE_SHA \
  --baseline tmp/trial/base-inventory --candidate tmp/trial/head-inventory \
  --db footlight_condenser_selected_test --full-db footlight_condenser_full_test \
  --pgport PORT --require-reduced --output tmp/trial/control
```

Replace uppercase placeholders explicitly. Output attempts must be new; receipts bind source trees, source bytes, policy, measurement contract, runtime/dependencies/assets, database identities, commands, exits and artifact hashes. Discovery executes zero tests. Child Ruby processes cannot overwrite the owner process's report. The verifier reconstructs expected selection without importing the planner and checks full-only failures even when selected execution is green.

## Controlled faults and recovery

`controlled_regression_fault.py` applies one reviewed `config/ci/regression_faults.json` mutation only under explicit `CONDENSER_CONTROLLED_FAULT=1`, on an isolated clean candidate checkout. Supply the same source/reference/inventories plus separate selected/full disposable databases and a new output directory. It records the exact overlay, runs both sets on identical mutated bytes, requires the expected full failure and independently matched detection, restores original bytes, and runs a focused restored control. Never commit mutated application files.

Before expensive experiments, commit/push the implementation. Save each result separately, including failures, and record its exact source/configuration. After interruption inspect Git, source fingerprints, receipt completion and checksums before deciding whether to resume or rerun. Never relabel earlier-source evidence as a newer implementation's pass. Do not repeat completed campaigns unless a relevant source/configuration change invalidates them.

This is advisory evidence for tested revisions and fault conditions, not universal regression-detection equivalence. Migration parity, RDF identity/Statement protection, historical recovery and frozen-data acceptance obligations remain in place.
