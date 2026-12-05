# Staging incremental-regression checkpoint

## Current recovery checkpoint — 2026-12-05 UTC

Draft integration PR: https://github.com/culturecreates/footlight-condenser/pull/59.
Published candidate: `e92becacd745f4992722861b46f6efdf0d60e9cf` (tree `2d84ee4869d54f7ae26826bbf783cc6ab24656c3`).
Compatible reference: `55d1867b3f48b0aee9695c4463f905f003a1dc1f`. Both contain the same isolated CI setup fix; the candidate adds the previously committed Health method. The reference is an inventory delta baseline, not presumed passing full-suite evidence. No shared history was rewritten.

Actions trial 1: https://github.com/culturecreates/footlight-condenser/actions/runs/47473518765, tag `ci/advisory-rails/trial-1`, exact source `90e0cacffdd5335cc909dcac6c4fa1a26b0a051c`.
FAILED during baseline DB initialization: ruby/setup-ruby installed gems into the candidate's vendor/bundle, but the baseline worktree had no equivalent Bundler path. Runtime discovery, selected and full execution were skipped. This run is not reduced-selection qualification. Artifact `15913380258`, ZIP SHA256 `cd7daaa84d9d5ee97d054578981975770b92684dea5f0430148d34e04c38ed58`.

Fix checkpoint shares the resolved bundle path across worktrees, uses only the disposable Docker container's published loopback port for execution, retains socket-only resets, and prints initialization failures. Existing full CI/reporting unchanged. 58 tooling tests pass after this fix. Trial 2 requires a NEW annotated tag at the published candidate, with baseline `41b4925d9bb8575d3f9ccad899db7c80c6f4b502`; tag push requested because the connector has no tag-write operation and local Git is unauthenticated.

Earlier source `90e0cac` local evidence: guarded Health suite 11 tests / 77 assertions / zero failures/errors/skips. Authentic runtime inventories 3381 reference / 3382 candidate. Selected 2014, incremental, no fallback reasons; all 11 methods in the modified Health test file included. Selected/full verification COMPLETED: PASS_ADVISORY_COMPARISON. Selected 2014 / 13468 assertions, full 3382 / 21507 assertions, zero failures/errors, one reviewed full-suite skip, no execution/outcome/assertion/skip discrepancies or missing reviewed IDs. See local-90e0cac-summary.json and its checksummed evidence archive. Do not relabel these results as evidence that the newer source passed.

Execution worktrees advanced after the completed original control: `condenser-inc-reference` at `55d1867`, `condenser-inc-head` at `e92beca`. New runtime discoveries use tmp/incremental-trial3; earlier evidence remains in tmp/incremental-local. Local PostgreSQL 17.12 cluster is `runtime/pgincremental20261205`, loopback port 55446, started inside persistent command session 47870. Four fresh `footlight_condenser_advisory_*_retry_test` databases were initialized explicitly, without reset; guarded execution only. Initial failed disposable DB creation logs retained separately. Existing development/test/acceptance DBs were not changed. Local Ruby 3.4.12 / Node 24.22.3; CI Node 26 is a separate recorded environment.

Resume by checking Actions/current refs and local `tmp/incremental-local/control/receipt` files before rerunning anything. Finish the existing control, then advance execution worktrees to the newer pinned reference/candidate and collect NEW inventories before fault comparisons. Do not reuse inventory receipts across source SHAs. Five controlled acquisition/history/cache/Health/bilingual comparisons, restored controls and final current-source Actions qualification remain pending. The four historical cleanup campaigns and PR57 trial 4 are not rerun or counted as new qualification.

The paragraphs below retain earlier milestone context; the checkpoint above is authoritative.

Working branch: `feat/incremental-regression-staging-20261205`.
Staging base: `552e7902406af5c871c4572a56ec3f6daecee729` (PR #56 merged). Existing full Rails workflow/report generator unchanged.

Reviewed PRs #49/#53/#54/#57/#58 and successful trial 4 (#47466358118). Its 704/3,441 result belongs only to `f396de2`, not this staging candidate. Do not repeat those historical campaigns or import their application ancestry.

Milestone A: reusable runtime contract, source-bound evidence, generic incremental union and independent verifier reconstructed from the reviewed mechanisms. No PR53 SHA/path/count constants in the machinery. Policy is tracked and source-pinned. New IDs and every affected class method enter selection; removed definitions/shared/unknown changes block unless full fallback is explicitly requested. Complete definitions remain loaded. Actual source manifests, exit/outcome agreement, per-test assertions/skips and missed full failures are checked.

Independent validation: 47 Python/tooling tests passed, including real Minitest class-reopening/setup/new-method/skip tests. No Rails campaign has run yet on this new implementation. Source must be published before expensive experiments.

Next: adapt narrow Health links to older staging UI, retain PR58 assertions plus nonduplicate operational links; publish candidate; discover baseline/candidate on isolated PG17 databases; run selected and independent full comparison; controlled acquisition/history/cache/Health/bilingual faults with source/overlay fingerprints and restored controls. No deployment, merge, live writes or private datasets.

Milestone A published: `eda0fced47db01693b8c3ec09d1a34706862cf3e`. Candidate B adapts only Health link rendering to older staging, not the later assessment/scoring/dashboard refactor. Optional operational issue data is exercised with a view-only fixture; the existing service is untouched. It retains the PR58 overview/detail assertions and adds a nonduplicate-link case. Candidate B is syntax checked, not yet Rails-validated.

Actions trial 2: https://github.com/culturecreates/footlight-condenser/actions/runs/47474125972, source `ac95118`. FAILED before runtime discovery: Bundler.bundle_path includes ruby/<ABI>; using that as BUNDLE_PATH duplicates the suffix. Trial 3 source e92beca uses a small configured-root resolver, with a real Bundler regression test; 59 tooling tests passed. New annotated tag requested with reference 55d1867. Trial 2 artifact 15912893786 / ZIP SHA256 db97d23d9a53a0efe50219d5864d7d842bf6b6a1f5c4849769395684e9e98788. No CI qualification claimed yet.
