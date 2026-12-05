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

The manual trial was validated and merged into `harden-dsl-reliability` only. Production remains untouched.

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

## Structured Rails reports (proposed)

A follow-up changeset adds `script/ci/rails_run_report.py`. Each manual Rails
run writes `tmp/ci/report.json` (machine-readable), `report.md` (human
summary), and a GitHub job summary. They are included in the existing CI
artifact. Reports record the exact tested commit, trigger tag, runner exit,
log SHA-256, test counts, runtime, coverage, and hashes of tracked
`test/**/*_test.rb` files. This is an inventory of test **files**, not
test method IDs or proof of subsumption.

A past `report.json` can be downloaded and supplied explicitly for a
non-blocking inventory comparison:

```bash
python3 script/ci/rails_run_report.py --ci-dir tmp/ci --previous /path/to/prior/report.json
```

The output reports added, modified and removed test files without invalidating
the regression run. It does **not** rebase a baseline, select tests, disable
checks, or access production/staging databases. By default CI does not
download previous artifacts and reports no delta if no prior file was given.
The Rails suite remains authoritative; browser-based and JavaScript tests
still need separate execution. Unit tests for the report generator run on
every manually tagged CI job.

## Reporting trial and log responsiveness

[Manual report trial #47451428130](https://github.com/culturecreates/footlight-condenser/actions/runs/47451428130) passed:
**3,377 tests, 21,482 assertions, 0 failures, 0 errors, 1 skip** in 254.86 s of Rails runtime.
The Python report unit tests (10 in the tagged revision), source-pinned report generation
and artifact upload all passed.

During that run, GitHub Actions displayed an apparent three-minute-plus pause
following a Sidekiq/Redis INFO line. The preceding successful staging run
showed the same pattern: Minitest progress dots were displayed together
at completion, so this is **not proof of a stalled Redis connection**.

Follow-up code removes invalid Python backtick escapes, adds a warning-as-error
syntax test, and prints a heartbeat every 30 seconds during Rails execution.
The heartbeat only confirms the job step is active; it is not evidence that a
particular test is advancing. It does not affect the test runner's captured
log or result. These follow-up changes require a fresh manual-tagged run
before merge.
