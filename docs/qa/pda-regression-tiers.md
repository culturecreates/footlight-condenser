# PdA regression tiers — opt-in QA integration

This branch is layered on PR #53. It imports reviewed selection code and its
historical model from PRs #43 and #49 without importing the fault-injection
campaigns or changing Rails production code, CI or the guarded database runner.

## Quick start (on this integration branch)

The branch-specific PostgreSQL test DB must already have been deliberately
initialized with the guarded runner. No reset is implicit; an explicit `--reset`
passes through to the existing guarded DB runner and remains destructive.

    python3 script/qa/run_pda_regression.py --tier focused

This is the default tier. It runs source-specific tests for ResourceList
discovery, Dates DSL, historical exclusion, backlog, webpage acquisition and
saved Dates. It is scoped contract coverage, not a claim that the full Rails
suite is subsumed. The previously failing HealthController duplicate-navigation test was corrected
in commit `1b046ad` and passed in the 19-test HealthController run.

The --db NAME and --pgport PORT flags pass through to the guarded runner, which
refuses missing or mismatched databases.

## Hierarchical advisory selection

The imported selector uses the original eight-cluster, 32-scenario model. It
may save execution for reviewed, unchanged source and test inventories.

Plan only:

    python3 script/qa/run_pda_regression.py --tier hierarchical \
      --changed app/services/resource_lists/historical_exclusion.rb \
      --plan-only

When model and inventory match, run with a fresh output directory:

    python3 script/qa/run_pda_regression.py --tier hierarchical \
      --changed app/services/resource_lists/historical_exclusion.rb \
      --output tmp/pda-regression-$(date +%s)

Repeat --changed for every relevant changed path. The plan loads the full
normal test-definition context and checks executed runtime IDs against the
selected set. No previously proposed tests are removed by default.

## Why hierarchical selection is currently blocked for PR #53

The imported model was calibrated on PR #49's 3,452-method inventory.
PR #53 adds and changes test definitions, and the branches differ in other
Health test files. PR #49 demonstrated fault detection for its pinned cache
and Health experiments (621 and 633 cases), not for the new PdA lifecycle change.

A stale test inventory or unreviewed shared dependency makes the hierarchical
tier exit 3 without executing tests. It does not silently reuse old test IDs
and does not unexpectedly launch thousands of tests. The --full-fallback flag
explicitly authorizes the full suite; --tier full is an intentional full run.

To enable a newly validated ~600-test selection for PR #53, regenerate and
review the inventory/dependency model on the combined source, include every
new or changed test ID, and validate controlled-fault detection. Do not merely
waive the static hash mismatch or mark unknown subsumption as proven.

## Green full-suite baseline and evidence reconciliation

At commit `1b046ad`, an explicit full run passed **3,440 tests /
21,905 assertions / 0 failures / 0 errors / 1 skip**. The isolated
HealthController run passed 19 tests / 131 assertions. These figures apply
to that commit and its test/runtime configuration, not the historical PR #49
model. The previous 3,452-case model differs by **21 new and 33 absent IDs**;
32 absent Health cases belong to a separate PR #41 feature branch. They are
not certified redundant.

The earlier `tmp/qa/pda-current-test-inventory.json` was collected *before*
the HealthController test edit. Do not reuse it as a source fingerprint for the
green commit. Generate a **new** immutable discovery record (0 tests execute):

    PYTHONPATH=script/qa python3 - <<'PY'
    import os
    import pathlib
    import subprocess
    from run_subsumption_retained_suite import PATHS

    output = pathlib.Path("tmp/qa/pda-inventory-post-health.json").resolve()
    if output.exists():
        raise SystemExit(f"Refusing to overwrite {output}")
    env = {**os.environ, "CONDENSER_TEST_INVENTORY": str(output)}
    cmd = ["bash", "script/run_local_tests.sh", "--", *PATHS,
           "test/contracts/subsumption_inventory.rb",
           "-n", r"/\A__PDA_INVENTORY_NEVER_MATCH__\z/"]
    raise SystemExit(subprocess.run(cmd, env=env).returncode)
    PY

Reconcile it against the immutable old model and the *saved* green full-run
receipt; the script does not modify the selector, database or Rails sources:

    python3 script/qa/reconcile_pda_hierarchical_inventory.py \
      --inventory tmp/qa/pda-inventory-post-health.json \
      --baseline-commit tmp/qa/pda-full-green-commit.txt \
      --baseline-exit tmp/qa/pda-full-green-exit.txt \
      --baseline-log tmp/qa/pda-full-green.log \
      --output tmp/qa/pda-hierarchical-reconciliation-$(date +%s)

It refuses a changed test source, failing full-run receipt, unrelated
application/test commit, or previously existing output directory. The output
`inventory-reconciliation.json` includes pinned hashes, missing/new IDs,
candidate cluster suggestions for review, and unresolved qualification gates.
It is evidence for reconstruction, **not** a validated replacement model.
Recollect observed dependencies and fault detection before enabling hierarchical
execution. Offline checks:

    python3 test/scripts/reconcile_pda_hierarchical_inventory_test.py

## Scope and provenance

- Original hierarchical selector and audit reporter: imported from PRs #43/#49
- Model: imported with original evidence and static test hashes
- Opt-in runner: script/qa/run_pda_regression.py
- Unchanged guarded runner: script/run_local_tests.sh
- Python smoke tests: python3 -m unittest discover -s test/scripts -p '*_test.py'
- Full GitHub CI remains authoritative, as in PR #49
- No change to production code, Sidekiq queues, QA databases or release gates
