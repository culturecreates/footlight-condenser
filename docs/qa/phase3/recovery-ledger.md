# Test architecture recovery ledger

Updated: December 4, 2026 (America/Toronto).

## Current checkpoint

- Working branch: `feat/test-architecture-shadow-recovered-20261204`; draft [PR #49](https://github.com/culturecreates/footlight-condenser/pull/49).
- Reconstructed harness source **published before experiments**: `8fb75b1e34af4cf9efe6f8db2f5af54d89201266`. Independent validation: 48 tooling tests passed. No application or existing test/fixture change.
- Fresh reconstructed-source full control: **3,452 tests / 21,883 assertions**, zero failures/errors, one existing skip; published checkpoint `d673d0bb8b5e14490cbc1ee3cb10bf9bd328db4e`.
- Cache comparison: **PASS**; selected 621 versus full 3,452; all three full-run failures detected, no passing-assertion loss; restored 13-test control passed. Full-run checkpoint `c583feb3fd3cd5c28bf9e09aa49b6640ac86fbe3`; paired/restored checkpoint `b4e07b9e807950b92ee4058e8a60db494c39ffe2`.
- Resume verification passed: the completed control's checksums and fingerprint were verified and reused **without a fresh test execution**. Receipt: `shadow-recovery/resume-verification.json`.
- Health comparison: **PASS**; selected 633 versus full 3,452; all seven failures detected, no passing-assertion loss; restored 15-test control passed. Full checkpoint `e5aff5e5ef55dfd4d0e09d84f9842b7068de0149`; paired/restored checkpoint `9d0c169acfa470601423c8f9adb17689e4869f09`.
- Current work: new-test/stale-selector comparison running. The existing test file temporarily contains the controlled injected case; do not restore it out from under the active process. Cache and Health are complete. Additional per-case checks show identical outcomes, failure classes and assertion counts for every common selected/full test.
- Configuration fingerprint: `c89d433522a16f87f943b42acc723fae63099a65a2fe41157d9a32c713c5103d`. Isolated PostgreSQL 17 database: `footlight_condenser_shadow_recovered_test`, loopback port 55444. Original imported databases/dumps untouched.
- Evidence: `docs/qa/phase3/shadow-recovery/run/` (archived original result, inventory, timing, log and summary bytes; step manifests retain checksums). Live runtime output: `/workspace/scratch/bdfe72e18079/runtime/shadow-recovered/campaign`.
- Frozen audits PR #42/#43 remain unchanged. The four completed cleanup campaigns below have **not** been rerun. Publication cleanup remains **HELD**.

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
- On the original unavailable `5a92761` implementation, the environment disconnected during `fault-cache-hint`: that old comparison remains **INCONCLUSIVE_INTERRUPTED**, and its Health/new-test checks were not completed. Never credit those old runs as passing. Reconstructed `8fb75b1` results above are separate new evidence, not retrospective acceptance of the old implementation.

## Decisions and limitations to preserve

- **Publication cleanup HELD** pending identity-contract review. Keep both existing EventSeries tests and the old synthetic fixture unchanged.
- Timestamp-and-offset subevent URIs are supported by legacy source and all 394 saved published PdA subevent links. Preserve established RDF identities; do not normalize lexical offsets during cleanup.
- Whole-graph reprocessing drift and lexical-offset sensitivity are inherited limitations, documented separately from identity stability. No exporter correction was made.
- F07 batch mutations can leave callbacks after an injected worker error, causing incidental later failures. Fresh-process original/cleanup probes agreed. Do not count cascade errors as independent detectors or weaken tests to hide them.
- Full CI remains authoritative. Real bilingual lifecycle, reviewed Statements, historical recovery, legacy/native/Shadow boundaries and frozen published-RDF parity remain independent release gates.
- No PR was merged, deployment made, RDF published or production/staging database changed.

## Next steps, in order

1. If interrupted, inspect Git status and live step manifests first. The active new-test run may own a controlled mutation. Never restore files while its process is active. For an abandoned attempt, verify the exact pinned before/after bytes and restore only that mutation, preserving unrelated work.
2. Finish the new-test/stale-selector comparison using published source `8fb75b1` and the resumable harness. Only completed, checksum-verified steps with matching source/configuration/environment fingerprints may be reused. Do not treat an incomplete reporter or `running` record as acceptance.
3. Export each completed invocation's original reporter, inventory, timing, log, summary and step manifest to the archived evidence directory; verify checksums and publish the checkpoint before another expensive comparison. Archive restoration requires decompressing files back to their original names.
4. Publish the final assessment and update this ledger to completed or explicitly blocked. Keep full CI authoritative and Publication cleanup held. The four completed cleanup campaigns are not repeated without a relevant invalidating change.
5. The old EventSeries investigation source is still unavailable; its observations remain historical evidence in PR #48, not a checked-in reproducible probe. Treat any separate reconstruction as new work and revalidate it before using it to resolve the Publication hold.

## Safe evidence record contract

Each step needs a stable ID, source commit/tree and mutation hash, configuration/input hashes, exact command, relevant dependency/runtime versions, isolated database/schema identity, start/completion state, exit status, completed reporter and individual runtime IDs/outcomes/assertions, artifact checksums, restoration evidence and publication receipt. Never log credentials, whole environments or private datasets. Store only safe summaries and hashes in Git.

Resume requires matching source/configuration fingerprints and verified complete outputs. A passing old aggregate, a partial JSON file, an elapsed duration or a disconnected process is insufficient. Write results using a same-directory temporary file and atomic rename; leave completed evidence immutable and use a new attempt ID for changed inputs or retries.
