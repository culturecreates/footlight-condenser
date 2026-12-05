# Independent selective-regression rebase using PR #53

This is a manual-only, advisory CI experiment. The full Rails suite remains authoritative.

## Pinned sources

- PR #49 selector/model and Minitest hooks: b27b2c5d983b52c6c132547dbda27aae7d07bcdd.
- PR #53 original base: 6c1968a45e78d5b2de7aebe404eb5d980629fdf3.
- PR #53 head: 4b0c4eca5f0be4e052ada1c7f715a731c2e93af8.
- Old reference: the **validated 621-test cache leaf** from PR #49; this is NOT a proven application-wide 600-test core.

PR #53 edits existing coordinated-refresh and event-date-probe test files. Consequently, a file-inventory count is insufficient: newly defined test methods in an existing file must be discovered and executed.

## Required independently checked workflow

1. Use read-only pinned PR #53 baseline and head checkouts. Load the normal test definitions and discover runtime Minitest test IDs for both without executing tests, using the validated PR #49 inventory hook.
2. Run the **rebase**: preserve existing 621-reference IDs present on the candidate branch; automatically add all candidate methods from modified test files; automatically add all newly discovered runtime IDs. Record any reference IDs missing on this different code lineage.
3. Execute the rebased selected tests on the PR #53 head with the normal full definition context, capturing exact IDs, outcomes, assertion counts and logs.
4. Run the **independent unfiltered full PR #53 Rails suite** on the same pinned head, in a separate disposable database.
5. A separate verification program reconstructs the 621-reference independently from PR #49's original model and recomputes file delta from Git history. It compares the candidate's full runtime inventory and both executed results. It rejects omitted new/modified tests, undetected failures, changed common outcomes, changed assertions, source mismatch and incomplete runs.
6. Save two separate execution results plus independent verification JSON and source receipts. Never silently replace an incomplete result with an earlier source's evidence.

A green result establishes a *PR53-specific advisory equivalence check*, not global equivalence for a fixed 600-test suite or approval of PR53 real-data acceptance.

No production or staging application/database code is changed. PR53 is not cherry-picked or merged. The full Rails staging CI remains authoritative. No automatic schedule is enabled.

## Trial invocation

    git fetch origin ci/pr53-independent-rebase-20261204
    git tag ci/rebase-pr53/trial-1 FETCH_HEAD
    git push origin refs/tags/ci/rebase-pr53/trial-1

Inspect the Actions workflow named PR53 independent core-rebase proof and its separate stage artifacts. If it fails, preserve the failure and investigate. Use a fresh tag for a corrected revision, never force-push an evidence tag.


## Trial 1 — discovery gate failure (not a selected/full comparison)

[CI run #47456848184](https://github.com/culturecreates/footlight-condenser/actions/runs/47456848184)
at source 44003e5 failed at baseline runtime discovery. The preserved artifact
contains a clean Minitest zero-test log and a complete 3,433-ID baseline
inventory. Minitest returned exit code 1 because the selector intentionally
matched no runnable tests; the workflow had incorrectly used set -e and stopped.
PR53 head discovery and both execution comparisons were not reached. No parity
or regression-detection conclusion is possible from this run.

The correction captures the intentional zero-test exit, then independently
checks the log for exactly zero tests / failures / errors, validates the
inventory schema and unique IDs, and verifies every inventoried file hash
against the isolated source checkout. Missing or anomalous evidence still
fails CI, and the exit code is preserved as an artifact. Ten focused Python
tests cover successful discovery and failure/receipt corruption cases.
Use a new manual tag ci/rebase-pr53/trial-2 to run the corrected workflow.
