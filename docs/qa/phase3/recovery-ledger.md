# Test architecture recovery ledger

Updated: December 4, 2026 (America/Toronto).

## Current checkpoint

- Authorized working branch: `feat/test-architecture-shadow-recovered-20261204`.
- Parent: `f052129ec6ad8c43a11a95eab8caab1d14881a25`, published in draft PR #48. This checkpoint adds guidance and a ledger; it does not change application behavior or tests.
- Frozen baseline: PR #43, `9ba9bd300b7427030a7ca2a58811d9a104347c68`; preceding PR #42, `be9deb208b8226a069fc60b729432710ff049f2a`. Preserve their audit artifacts.
- Recovered worktree: `/workspace/scratch/bdfe72e18079/condenser-phase3`. Installed Ruby/PostgreSQL files survived. The newer worktrees and detailed shadow experiment logs did not survive the environment rollback. No test process is running at this checkpoint.
- The ledger's containing commit and published head are discoverable from `git log -1 -- docs/qa/phase3/recovery-ledger.md` and the matching remote branch. Do not hard-code a self-referential commit hash inside this file.

## Published completed work

These feature refs were fetched after recovery. Their checked-in validation reports are the durable evidence; this checkpoint does not rerun already completed suites.

| Draft | Branch / published checkpoint | Completed full validation | Evidence |
| --- | --- | --- | --- |
| [#44](https://github.com/culturecreates/footlight-condenser/pull/44) | `test/permanent-f09-20261204` / `926996e99ceef3178afed5fb425fdd7410e351b3` | 3,453 tests / 21,901 assertions; F09 detected | `docs/qa/phase3/f09/validation.json`, compressed individual results and fault evidence |
| [#45](https://github.com/culturecreates/footlight-condenser/pull/45) | `test/cleanup-transport-20261204` / `cc5846ca3fe13affef1c27a73b4e94276a879e7b` | 3,449 / 21,874; F01–F04, F07, F13 detected | `docs/qa/phase3/transport/`, including F07 isolated-process evidence |
| [#46](https://github.com/culturecreates/footlight-condenser/pull/46) | `test/cleanup-identity-20261204` / `8902383e2a9c611aef7db4006820c7d2155d724e` | 3,451 / 21,880; F15 detected | `docs/qa/phase3/identity/` |
| [#47](https://github.com/culturecreates/footlight-condenser/pull/47) | `test/cleanup-operations-20261204` / `96d56315684aa57259f796fb776e2754fc5a4ba6` | 3,451 / 21,868; F16 detected | `docs/qa/phase3/operations/` |
| [#48](https://github.com/culturecreates/footlight-condenser/pull/48) | `docs/event-series-identity-review-20261204` / `f052129ec6ad8c43a11a95eab8caab1d14881a25` | Documentation checkpoint of previously observed EventSeries and combined results | `event-series-identity-review.md` and `.json` in this directory |

The four ordinary full suites passed with zero failures/errors and one existing DSL ticket-extraction skip. Their focused clusters passed without skips. Reports preserve the locally tested source commit and its corresponding uploaded Git tree; API-created commit IDs differ because commit metadata was recreated. The JSON checkpoint in PR #48 records the mapping. Do not treat different commit IDs as a fresh test execution.

## Reported observations whose detailed local evidence/source is unavailable

- Local combined candidate `94a137647b2231e7ced924f2546ed714b79c3640`: observed 3,448 tests / 21,874 assertions, zero failures/errors, one existing skip. Its aggregate is published in PR #48; the combined branch and detailed runtime artifacts were not uploaded. Do not claim this establishes a newly reconstructed candidate's acceptance.
- Local source `5a9276107ab959f387f60a7757d1045489582012`: opt-in EventSeries investigation observed 6 tests / 89 assertions passing. The source is absent from the recovered checkout and was not published. Preserve the reported result, but reconstruct and verify the probe before claiming checked-in reproducibility.
- The same local source completed an unfiltered 3,452-test / 21,883-assertion control and five scope-only evaluations. Aggregates are recorded in PR #48. Scope-only evaluations are not controlled-fault comparisons.
- The environment disconnected during `fault-cache-hint`. The actual selected/full fault comparison remains **INCONCLUSIVE_INTERRUPTED**; the Health fault and new-unregistered-test checks were not completed. Never credit any of these as detected or passing.

## Decisions and limitations to preserve

- **Publication cleanup HELD** pending identity-contract review. Keep both existing EventSeries tests and the old synthetic fixture unchanged.
- Timestamp-and-offset subevent URIs are supported by legacy source and all 394 saved published PdA subevent links. Preserve established RDF identities; do not normalize lexical offsets during cleanup.
- Whole-graph reprocessing drift and lexical-offset sensitivity are inherited limitations, documented separately from identity stability. No exporter correction was made.
- F07 batch mutations can leave callbacks after an injected worker error, causing incidental later failures. Fresh-process original/cleanup probes agreed. Do not count cascade errors as independent detectors or weaken tests to hide them.
- Full CI remains authoritative. Real bilingual lifecycle, reviewed Statements, historical recovery, legacy/native/Shadow boundaries and frozen published-RDF parity remain independent release gates.
- No PR was merged, deployment made, RDF published or production/staging database changed.

## Next steps, in order

1. Inspect current Git status and this ledger. The recovered branch has no active controlled mutation. If other old files reappear, compare pinned source hashes before restoring only a known experiment change; do not reset unrelated work.
2. Reconstruct the missing opt-in investigation and advisory shadow/consistency tooling from recorded requirements and existing PR #43 infrastructure. Validate and **commit/publish the source before running long experiments**. Keep Publication tests and fixture untouched.
3. Add step-level resume support. Before an expensive step, persist a `running` record. On completion, atomically persist its source/configuration fingerprint, command, runtime test IDs/assertions, tool versions, database identity, outcome and source restoration checks. Publish safe evidence before proceeding. Treat a `running` record without a verified completion as interrupted.
4. Resume only missing or invalidated comparisons. The reconstructed source differs from the unavailable original, so establish the required control for that source; do not rerun the four completed cleanup campaigns merely because their worktrees were lost.
5. Finish selected/full cache and Health fault comparisons and the new-test/stale-model fallback check. Compare identical source states, preserve complete test-definition loading, report missed failures and assertion loss, and restore mutation bytes even on ordinary errors.
6. Publish the remaining evidence and concise assessment on the authorized feature branch. Keep draft PRs, main/staging and all real-data acceptance obligations unchanged.

## Safe evidence record contract

Each step needs a stable ID, source commit/tree and mutation hash, configuration/input hashes, exact command, relevant dependency/runtime versions, isolated database/schema identity, start/completion state, exit status, completed reporter and individual runtime IDs/outcomes/assertions, artifact checksums, restoration evidence and publication receipt. Never log credentials, whole environments or private datasets. Store only safe summaries and hashes in Git.

Resume requires matching source/configuration fingerprints and verified complete outputs. A passing old aggregate, a partial JSON file, an elapsed duration or a disconnected process is insufficient. Write results using a same-directory temporary file and atomic rename; leave completed evidence immutable and use a new attempt ID for changed inputs or retries.
