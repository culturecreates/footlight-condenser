# Manual staging Rails CI trial

This trial is **manual only**. It does not run on ordinary commits, pull requests,
or a schedule. It does not add workflows to production `main`.

GitHub's `workflow_dispatch` normally requires a copy of the workflow on the
default branch (`main`). To keep production untouched, the workflow triggers
only when somebody deliberately pushes a tag with prefix `ci/manual-rails/`.
The workflow executes the **exact commit tagged**, which must contain
`.github/workflows/manual-staging-rails.yml`.

## First run (on the staging-derived trial branch)

From a local clone:

```bash
git fetch origin ci/manual-staging-rails-20261204
git tag ci/manual-rails/trial-1 origin/ci/manual-staging-rails-20261204
git push origin refs/tags/ci/manual-rails/trial-1
```

Inspect the run at:
https://github.com/culturecreates/footlight-condenser/actions/workflows/manual-staging-rails.yml

Every repeat uses a **new tag name**, for example `ci/manual-rails/trial-2`.
Tag names are immutable for audit purposes; do not force-push tags.

After merging the reviewed workflow into `harden-dsl-reliability`, tag its
current head instead:

```bash
git fetch origin harden-dsl-reliability
git tag ci/manual-rails/staging-1 origin/harden-dsl-reliability
git push origin refs/tags/ci/manual-rails/staging-1
```

The workflow uses a disposable PostgreSQL 17 container, a Unix socket,
and the repository's guarded `script/run_local_tests.sh`. It excludes
browser-based `test/system` and JavaScript `test/javascript`; those are
separate test obligations. Test output, the exact source SHA and the exit
code are uploaded as a short-retention GitHub artifact. Expected test counts
may differ from the 3,440-test PdA QA integration branch.

The manual trial was validated by the successful second Actions run below.
Merge this change only into `harden-dsl-reliability` after review; no deployment.

## First trial result and correction

Trial tag `ci/manual-rails/trial-1` ran commit `92215b9`:
[GitHub Actions run #47448000684](https://github.com/culturecreates/footlight-condenser/actions/runs/47448000684).
The isolated PostgreSQL and guarded test runner both worked. Rails executed
3,377 tests, with 505 errors and three failures. All 505 errors were
`color_theme.js` missing from the asset pipeline; the three inventory
failures expected a separate `main` reference tree in
`../master/footlight-condenser`.

The second trial adds Node 26 / Yarn 1.22.22 asset generation and a
**read-only checkout of main as a test fixture**. It does not execute tests
against main, modify main, or deploy anything. These corrections passed the second Actions run.

To trigger the corrected workflow, use the **new commit** and a fresh tag:

```bash
git fetch origin ci/manual-staging-rails-20261204
git tag ci/manual-rails/trial-2 origin/ci/manual-staging-rails-20261204
git push origin refs/tags/ci/manual-rails/trial-2
```

## Verified result

[Trial 2 run #47448896037](https://github.com/culturecreates/footlight-condenser/actions/runs/47448896037) executed commit `84ae3c5c21a04750145785a334a9c36be2e1dae7` successfully: **3,377 runs, 21,482 assertions, 0 failures, 0 errors, 1 skip**, with 91.63% line and 74.45% branch coverage. All CI setup and cleanup steps succeeded. The corrected workflow is identical; this documentation update does not change CI execution or Rails code.
