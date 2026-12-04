# Reconstructed shadow-test assessment — December 4, 2026

**PASS for the requested recovery checkpoint.** The harness was reconstructed, independently validated, committed and published **before** experiments. The missing cache, Health and stale-selector/new-test checks then completed. Every result below belongs to the reconstructed implementation; none is substituted from the unavailable earlier implementation.

Tested published source: `8fb75b1e34af4cf9efe6f8db2f5af54d89201266`; tree `be3c88a5318985a7e5cdf5bf232230ea84297dea`. Configuration fingerprint: `c89d433522a16f87f943b42acc723fae63099a65a2fe41157d9a32c713c5103d`. The harness and opt-in instrumentation were not changed after this source was published. Later commits contain evidence and recovery notes only.

## Observed results

| Check | Full tests | Selected tests | Full-run failures detected | Result |
| --- | ---: | ---: | ---: | --- |
| Independent tooling validation | 48 Python tests | — | — | PASS |
| Fresh reconstructed-source control | 3,452 | — | 0 | PASS; 21,883 assertions; one existing skip |
| Cache hint filtering | 3,452 | 621 | 3 / 3 | PASS |
| Health pairing readiness | 3,452 | 633 | 7 / 7 | PASS |
| Stale selector / new unregistered test | 3,453 | 3,453 (full fallback) | 1 / 1 | PASS |

Faulted runs intentionally exit nonzero. **PASS means the selector detects the controlled regression**, not that faulty application behavior passed. Cache and Health had zero missed failure IDs, zero passing-assertion losses, and no differences in outcome, failure class or assertion count for any common selected/full test. Their restored controls passed (13 and 15 tests respectively).

The stale-selector check inserted one failing test into an existing test file. The old model had 3,452 IDs, but unfiltered runtime discovery found 3,453 and reported exactly `ShadowUnregisteredTest#test_new_failure_cannot_hide_behind_stale_selection`. No old named-ID filter was applied. The automatic full fallback reuses that one actual full invocation as the comparator; this is explicitly not two independent full runs or a claimed speed improvement. The injected test was removed and the restored 15-test control passed.

The full control’s only skip remains `DslContractTest#test_real_world_ticket_extraction_pipeline_preserves_semantics`. No skip or existing test was weakened to achieve these results. The ordinary suite is still 3,452 cases because the separate cleanup/F09 PRs were not merged into this branch.

## Timing and execution scope

| Scenario | Full wall seconds | Selected wall seconds | Measured saving |
| --- | ---: | ---: | ---: |
| cache | 252.02 | 22.84 | 90.9% |
| health | 231.35 | 53.22 | 77.0% |
| new-test | 241.51 | 241.51 | 0%; identical full fallback |

These are single-host observations on controlled faults, not estimates of average CI savings. Setup time is recorded separately **inside** test time; remaining boot/guard/report overhead is also recorded. All runs load the complete normal suite definition context, preserving reopened test classes and setup/mock assertions. Only execution is filtered.

## Independent validation and recovery

The 48 tooling tests include 22 new harness tests using temporary Git repositories and synthetic subprocess reporters. They cover source/configuration changes, changed working bytes, damaged artifacts, duplicate/absent reporters, interrupted steps, mutation restoration, missed faults, assertion loss and stale definitions. These are tooling checks, distinct from the Rails experiments.

A real resume invocation verified the completed control’s fingerprint, checksums and runtime IDs and reused it without executing the suite again. Receipt: `resume-verification.json`. All nine archived guarded invocations were separately decompressed and validated against their completed step manifests; see `assessment.json` and `per-case-consistency.json`.

Each step records the pinned source commit, working-source fingerprint (including its controlled mutation), configuration fingerprint, exact command, individual runtime IDs/outcomes/assertions, timing, exit status and artifact checksums. Original, faulted and restored source states remain distinct. A completed result with a different source/configuration/environment or altered artifact is rejected. Incomplete attempts are retained as interrupted and are not treated as passing evidence.

Each protected source path matches the published implementation again. The application, both existing EventSeries tests and the original synthetic fixture are unchanged. The four completed cleanup campaigns were not repeated. No main/staging branch, private input dump or application database was modified; no PR was merged and no RDF was published.

## Reproduction

Use the existing Condenser Linux environment with Ruby, Node and PostgreSQL 17, built test assets and a newly initialized isolated database whose schema passes the guarded runner. The source must be published on the feature branch; documentation-only evidence descendants are allowed, but changed protected source is rejected.

```sh
python3 -m unittest discover -s test/scripts -p '*_test.py'
CONDENSER_AUDIT_FAULTS=1 python3 script/qa/shadow_checkpoint.py \
  --case control --source-commit 8fb75b1e34af4cf9efe6f8db2f5af54d89201266 \
  --db footlight_condenser_shadow_recovered_test --pgport 55444 \
  --output /new/isolated/result-directory
# Repeat the same entry point with --case cache, --case health, --case new-test.
# Repeating a completed case verifies and resumes matching evidence.
```

Every Rails invocation goes through `bash script/run_local_tests.sh`; exact expanded commands and actual environment/tool versions are in the archived manifests and `run/configuration.json`. No `--reset` is used by the harness. Output directories with a different configuration are refused; choose a new campaign for changed inputs.

To recover archived steps, decompress each `.gz` to its original filename in a separate runtime output directory and retain each original `step.json` plus the campaign `configuration.json`. Do not edit checksums or fingerprints to force reuse. A rebuilt database/runtime with different fingerprints needs new evidence for that context. After an uncatchable process kill, inspect and restore only verified abandoned fault bytes before restarting; do not assume `finally` ran.

## Assessment and remaining gates

The two reviewed leaf selections preserved detection of the cache and Health faults tested here. A new test correctly forced full discovery. This supports continued **advisory/nonblocking shadow use**. It does not justify replacing authoritative full CI, treating unverified parent/child relationships as subsumed, or claiming a globally minimal test suite. Shared/unknown changes and release qualification should continue to use full execution.

Publication cleanup stays **HELD**. The old EventSeries investigation source is still unavailable; this recovery did not reconstruct that separate probe or strengthen Publication assertions. Real-data bilingual lifecycle, reviewed Statement/RDF identity preservation and frozen published-output parity remain independent release obligations. No private snapshot/live-data acceptance was performed by these synthetic fault runs.

The earlier unavailable `5a92761` implementation remains documented as interrupted in PR #48. These new `8fb75b1` results do not retroactively qualify it. The source/configuration distinction is part of the acceptance contract, not an inference from matching test counts.
