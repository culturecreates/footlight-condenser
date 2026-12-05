# Incremental Rails recovery ledger

Branch: `feat/incremental-regression-staging-20261205`; draft PR https://github.com/culturecreates/footlight-condenser/pull/59; staging base `552e7902406af5c871c4572a56ec3f6daecee729`.

Current implementation: `94e9b4b2d4ddfd0d9b5ba02d49ae6a414834a4b5`, tree `22771cff035c3b5e69b2b3f628ee91e3b8f2147b`. Inventory reference: `2f75a253af361fc0727033308b7598873087be54`. Both contain the same tooling/CI corrections; the candidate adds the Health runtime method and documentation. This is an explicit bootstrap inventory reference, not presumed passing full-suite evidence. Ordinary merges preserve shared history. Existing guarded runner and authoritative full workflow/report generator are unchanged. Implementation was published before expensive experiments.

## Completed evidence

- `local-90e0cac-summary.json` and checksummed archive: authentic inventories 3381/3382; selected 2014 tests / 13468 assertions; full 3382 / 21507 assertions, zero failures/errors and one reviewed full-suite skip. Independent PASS_ADVISORY_COMPARISON, no ID/outcome/assertion/skip differences or missing reviewed IDs. Qualifies only `90e0cac` in its recorded local environment.
- `health-e92beca-summary.json` and archive: mutation detected by the same four tests in selected and full execution, no missed failures or common differences; exact source restored, focused control 11 tests / 77 assertions passes. Qualifies only `e92beca`, not the later changed harness.
- Current-source tooling: 62 tests pass; fingerprints in `unit-milestone-socket.json`. Includes subprocess-report ownership, configured Bundler root, guarded socket/loopback routing, remote override rejection, new/changed/reopened tests and independent negative verification. Unreviewed skips cannot leave qualification true.
- `ci-trials.json`: trial 1 failed baseline bundle access; trial 2 failed ABI-suffixed bundle path; trial 3 initialized successfully but the guard refused Docker-forwarded TCP. All remain unqualified. Current harness uses the original guarded Unix socket in CI, with no TCP publication.

## External blocker

Trial 4 https://github.com/culturecreates/footlight-condenser/actions/runs/47475217704 at the current implementation failed at startup: zero jobs/artifacts. GitHub annotation says `actions/checkout@v7`, `ruby/setup-ruby@v1`, `actions/setup-node@v4` and `actions/upload-artifact@v4` are forbidden because all actions must be owned by `culturecreates`. Administrator approval or approved organization-owned equivalents requested. Do not alter/bypass this policy. Once actions are approved, push a NEW unique `ci/advisory-rails/*` annotated tag at the intended source with its explicit compatible reference. Tag writing requires authenticated Git outside the available connector. Never claim these failed/skipped runs or PR57's historical 704/3441 trial qualify this implementation.

## Active local recovery

Authoring: `condenser-incremental`. Canonical execution worktrees: `condenser-inc-head` at `392f257`, `condenser-inc-reference` at `54b89be`. Current attempts: `condenser-inc-head/tmp/incremental-current`; earlier immutable attempts: `tmp/incremental-local` and `tmp/incremental-trial3`.

PostgreSQL 17.12: new cluster `runtime/pgincremental20261205`, loopback port 55446, inside persistent command session 47870. Only newly created `footlight_condenser_advisory_*_test` databases are used. Never reset existing databases. Local Ruby 3.4.12 / Node 24.22.3; CI Node 26 is separate evidence. Assets and the read-only legacy main fixture are fingerprinted. No private snapshots, live services or application data were used.

Current-source runtime discovery is in progress using the earlier empty discovery DBs (schema unchanged). Next run current-source selected/full control on separate fresh DBs, then five controlled acquisition/history/cache/Health/bilingual comparisons and restored controls. Use `script/ci/controlled_regression_fault.py` with explicit isolated-fault mode and NEW current-source inventories. Preserve each result separately and publish checkpoints before further expensive experiments. Inspect process/receipt status and source/overlay fingerprints after interruption; do not assume completion. Do not repeat the four historical cleanup campaigns.

Remaining: current-source selected/full equivalence, five current-source faults, successful Actions discovery/reduced/full/verifier evidence, final assessment. Keep PR draft and full suite authoritative; no merge/deploy/live DB/Redis/Sidekiq/RDF operations.

## Recovery after disconnected executor

The executor disconnected during the current-source control. On reconnection, tracked source was clean at `392f257`; no regression/fault processes were running. The old `tmp/incremental-current/control/selected/receipt.json` still said running, without final results; no complete verifier report or current-source fault receipts were found. Treat that attempt as INCONCLUSIVE, never passed. The queued five-fault command was not assumed to have completed.

A separate new PostgreSQL cluster `runtime/pgincremental-recovery20261205`, loopback port 55447, was started in persistent session 67396; the earlier cluster/databases were preserved. New empty recovery databases and attempts use `*_recovery_test` and `tmp/incremental-recovery`. Runtime discovery is revalidated in the recovered environment before repeating only the incomplete control and current-source fault work. Earlier completed `90e0cac` control and `e92beca` Health campaign remain preserved and are not rerun as those campaigns.

## Reviewed-coverage correction checkpoint

Before restarting expensive execution, comparison with both PR49 recorded selections found 875 reviewed IDs in their union: 826 present here, of which the initial policy omitted 384; 49 absent from this staging snapshot. The published policy now retains all 826 shared IDs, without importing later Health/backlog application code. Every absent ID and original file is listed in reviewed-coverage-reconciliation.json as an unverified obligation, not an accepted deletion. The earlier 2014-test comparison does not satisfy this amended preservation requirement.

Canonical execution head/reference advanced to 94e9b4b/2f75a25. New runtime discoveries completed (exit zero) under tmp/incremental-reviewed; actual plan is incremental, 2398 selected of 3382 full, no fallback reasons, 2397 baseline core plus one new Health ID, all 11 methods in the changed Health test file included. 62 tooling tests passed again on this exact source. Selected/full control is running on separate empty recovery databases, port 55447/session 67396. A five-fault loop is queued but runs only after verified PASS_ADVISORY_COMPARISON; each fault uses new databases and a separate output. Inspect receipts before assuming completion. No completed earlier campaign was repeated.

## Current-source control completed

Source 94e9b4b: PASS_ADVISORY_COMPARISON, selected 2398 / 16247 assertions, full 3382 / 21507 assertions, zero failures/errors, one reviewed full skip; no common differences, misses or lost baseline core. See control-94e9b4b-summary.json and archive. Five-fault loop started with Health on separate fresh databases. Local control is not Actions qualification; organization policy remains blocked.

Completed current-source fault health: PASS_FAULT_DETECTION, same 4 failing IDs in selected/full, no missed failures or common differences; source restored and focused control passes. Evidence: fault-health-94e9b4b-evidence.tar.gz.

Completed current-source fault cache: PASS_FAULT_DETECTION, same 3 failing IDs in selected/full, no missed failures or common differences; source restored and focused control passes. Evidence: fault-cache-94e9b4b-evidence.tar.gz.

Completed current-source fault acquisition: PASS_FAULT_DETECTION, same 28 failing IDs in selected/full, no missed failures or common differences; source restored and focused control passes. Evidence: fault-acquisition-94e9b4b-evidence.tar.gz.

Completed current-source fault historical: PASS_FAULT_DETECTION, same 3 failing IDs in selected/full, no missed failures or common differences; source restored and focused control passes. Evidence: fault-historical-94e9b4b-evidence.tar.gz.

Completed current-source fault bilingual: PASS_FAULT_DETECTION, same 8 failing IDs in selected/full, no missed failures or common differences; source restored and focused control passes. Evidence: fault-bilingual-94e9b4b-evidence.tar.gz.

## Local validation complete — Actions remains blocked

All five current-source faults completed with matching selected/full failures, no missed failures or common differences, exact source restoration and passing focused controls. Native stdout versus reporter counters agree in all 19 stages (including both zero-execution discoveries); six current-source archives were decompressed and all 19 complete receipt checksums verified. No tests remain running. Session 67396 is an idle shell; its isolated PG17 cluster remains available on port 55447. Current-source app worktree is clean. See assessment.json / assessment.md; CI qualification is still BLOCKED, not complete.

Staging was checked read-only and remains 552e790. Next permitted Actions trial requires administrator-approved actions and a NEW tag at 94e9b4b with reference 2f75a25. Do not rerun the completed local control/faults unless relevant runtime source/configuration changes invalidate their recorded evidence. No merge/deploy is authorized.
