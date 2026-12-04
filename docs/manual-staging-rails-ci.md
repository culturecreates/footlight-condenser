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

This is a trial: do not treat it as proven until an actual Actions run
finishes successfully. Do not merge the trial PR or deploy automatically.
