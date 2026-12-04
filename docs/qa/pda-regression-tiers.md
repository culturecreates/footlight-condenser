# PdA regression tiers — opt-in QA integration

This branch is layered on PR #53. It imports reviewed selection code and its
historical model from PRs #43 and #49 without importing the fault-injection
campaigns or changing Rails production code, CI or the guarded database runner.

## Quick start (on this integration branch)

The branch-specific PostgreSQL test DB must already have been deliberately
initialized with the guarded runner. This new script never resets databases.

    python3 script/qa/run_pda_regression.py --tier focused

This is the default tier. It runs source-specific tests for ResourceList
discovery, Dates DSL, historical exclusion, backlog, webpage acquisition and
saved Dates. It is scoped contract coverage, not a claim that the full Rails
suite is subsumed. It does not conceal the existing HealthController failure.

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

## Existing unrelated Health test failure

    bash script/run_local_tests.sh -- test/controllers/health_controller_test.rb:47

PR #53 did not modify Health views. This failure remains open, not waived
or claimed fixed by the QA runner integration.

## Scope and provenance

- Original hierarchical selector and audit reporter: imported from PRs #43/#49
- Model: imported with original evidence and static test hashes
- Opt-in runner: script/qa/run_pda_regression.py
- Unchanged guarded runner: script/run_local_tests.sh
- Python smoke tests: python3 -m unittest discover -s test/scripts -p '*_test.py'
- Full GitHub CI remains authoritative, as in PR #49
- No change to production code, Sidekiq queues, QA databases or release gates
