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


## Trial 2 — actual selected/full comparison exposed a full-only failure

[Manual CI run #47460750437](https://github.com/culturecreates/footlight-condenser/actions/runs/47460750437),
tag ci/rebase-pr53/trial-2, executed PR57 source dbe45ea.
Its artifact pr53-rebase-proof-47460750437-1 is preserved, with pinned
baseline/head runtime inventories, selected/full results and logs.

- Baseline runtime inventory: **3,433 IDs**; PR53 head: **3,440 IDs**.
- Rebase found **8 new IDs**, including a renamed/expanded historical
  continuation test; it added every runtime method from **2 changed test
  files** (63 method IDs).
- PR49 cache reference: **621/621** IDs survived; selected union **684**.
- Selected run **PASS**: 684 tests, 5,777 assertions, 0 failures/errors.
- Independent full run **FAIL**: 3,440 tests, 21,894 assertions,
  **1 failure**, 0 errors and 1 existing skip.
- The full-only failure was
  HealthControllerTest#test_detail_Health_page_has_no_self-navigation_or_duplicated_Statement_drill-down:
  expected no Statement drill-down links inside #website-health; observed one.
- All **684 common tests** had matching outcome and assertion count. The
  single full-run failure was **not selected**. Therefore this trial
  **does not establish equivalent regression detection**.

The failing Health test and its detail-page ERB were byte-identical
between PR53's pinned baseline and head. That does not prove the failure
is pre-existing: other PR53 code, global execution order or environment
may have an indirect effect.

There is an additional CI reporting bug: bash -e propagated Rails'
nonzero full-suite exit before the workflow wrote full-exit.txt. The full
runtime results and log were uploaded, but the independent oracle step
was skipped. This incomplete final verification is **not a passing result**.

The next revision captures the actual full-suite status even when red,
runs the independent verification anyway, and separately executes this
one failing Health test on the untouched PR53 baseline and head in their
own isolated test databases. A source-input-checked copy of built assets
ensures the baseline Health test has its required JavaScript assets.
The diagnostic never overrides the full-suite verdict.

Trial 2 artifacts (SHA-256):
- selection.json: 1eb9f09534577f6fb6a9a5ff814884b540cf733ec5b8474c01177d5938de1f86
- selected-results.json: fef642a586e10ed41a77b81321d5c8b0f2d40d4ec2b997273a969f1883a49736
- full-results.json: aa988b7c7b91634b12dd06202f299f647968a504531d8a63b284931567cc7bf7

The next run needs a fresh ci/rebase-pr53/trial-3 tag.

## Trial 4 — independently verified corrected candidate (pending)

Trial 3 is preserved as a **failed** proof. The Health test failed with 3 assertions
on both the unchanged PR53 baseline and the PR53 head in independently initialized
databases, confirming a reproducible defect present before PR53. Its cause is
an operational `Inspect` link rendered in `#website-health` even on the
Health detail screen, where `#health-findings` already links to Statements.

A separate **draft PR #58** addresses this in one commit:
- Original PR53 head: `4b0c4eca5f0be4e052ada1c7f715a731c2e93af8`
- Candidate with Health UI fix: `f396de2361f05378bd8bb3a8d032c17f5752fbc7`
- Only two files changed: `app/views/health/_summary.html.erb` and
  `test/controllers/health_controller_test.rb` (one new regression test).
- Existing failing test is not weakened or deleted. On detailed Health screens,
  operational-issue severity and text stay visible; redundant `Inspect` links
  are omitted. Overview action links and the findings drill-down remain.

The proof CI workflow is source-pinned to this corrected candidate, with its
original PR53 baseline unchanged. The rebase must automatically include the
new/modified `HealthControllerTest` methods as well as PR53's own 2 modified
ResourceList test files. The independently reconstructed expected selection,
actual selected method IDs, full runtime inventory, outcomes and **individual
assertion counts** must all agree. The unchanged baseline focused Health test
should fail; the corrected candidate's focused Health test must pass.

**Trial 4 has not run.** The prior failure remains authoritative for the
original PR53 source. Only a new full and selected run on the corrected source
can qualify this new case. No merge or automatic CI trigger is authorized.

Manual tag:

    git fetch origin ci/pr53-independent-rebase-20261204
    git tag ci/rebase-pr53/trial-4 FETCH_HEAD
    git push origin refs/tags/ci/rebase-pr53/trial-4
