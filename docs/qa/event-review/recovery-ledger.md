# Event review and extraction evidence — recovery ledger

Branch: `feat/event-review-evidence-20261212`

Base: integrated candidate `28698cb8deb9100bd0eeb7e113188e2cf62fd04c` (draft PR #74). Existing development worktree and immutable data are untouched.

## Authorized outcome

Implement a multi-Event review workspace with property-focused comparisons, captured publisher evidence, explicit uncertainty and a recorded human assessment of extraction fidelity and intentional enrichment. Preserve existing RDF identities, Statements, selection/review and publication semantics. No live publisher discovery, deployment or operational database writes.

## Initial recovery checkpoints (historical)

- Recovered current remote references; PR #74 remains the newest integrated candidate.
- Read `AGENTS.md`, relevant Source test/no-fetch and effective-selection code.
- Created an isolated worktree; saved pre-existing dirty work separately by leaving its worktree untouched.
- Implementation and validation are pending. No existing acceptance result qualifies the new workspace.

## Verification process to implement

1. Inspect capture status/time/provider/fingerprint and recorded redirect destination; do not infer capture fidelity from HTTP 200.
2. Compare captured visible text and structured data with the selected saved value and its Source definition/version.
3. Record source-page defect, extraction mismatch, exceptional template, supported improvement, faithful extraction or inconclusive evidence separately from technical Statement status.
4. Keep receipts bound to exact Statement, Source, identity and document fingerprints. Stale decisions never qualify changed evidence.
5. Batch assessment must be explicit, bounded and atomic on stale evidence; it must not blanket-review all Event fields or modify content/publication.

## First implemented checkpoint

Native Website-scoped Event grid, property focus, safe text/JSON-LD inspector, exact-evidence human assessments and idempotent bounded batches are implemented. Statements and publication are not mutated by assessments. The finishing tool compares value count/length within Source/language cohorts, reports quartiles/mean/two-sigma, excludes manual/failed/unmeasurable values and exposes systemic emptiness. Historical classification reuses Health evidence.

Observed focused verification: `bash script/run_local_tests.sh --db footlight_condenser_event_review_test --pgport 5548 --pghost 127.0.0.1 -- test/services/event_reviews test/controllers/event_reviews_controller_test.rb` — **20 tests /118 assertions, zero failures/errors/skips**, 2.948958s. New JS plus density: **4 passed**. App bundle and test assets compiled successfully using the existing installed dependencies. Environment: Ruby 3.4.12, PostgreSQL 17.12, disposable `/tmp` cluster; no original database opened. The helper used to start/stop that cluster is local environment orchestration, not a different test runner.

Early failures were diagnosed and corrected: fixture support loading order; unsupported Sass `min()` units; fixture's pre-existing `updated` status; test asset preparation; disposable schema recreation. The original schema's unrelated extensions/constraints/order were preserved, with only the additive assessment table/FKs/version retained.

## Remaining work at the first checkpoint (historical)

Validate actual browser interactions and presentation, extend independent query/selection/adversarial coverage where necessary, run the final regression suite and publish a draft PR with the operating/assessment process. Source/configuration fingerprints and exact results must be retained at every later checkpoint.

The current application has no named-user/content-manager authorization model. This workspace inherits existing administrative authentication; authenticated reviewer text is not claimed. Production content-manager rollout remains contingent on the separate account/membership boundary.

## Expanded visual checkpoint

The user requested all publication field selectors highlighted simultaneously, with vivid borders matching extracted-value backgrounds. The default capture is the Website's default language. Shared fields map only there; translated descriptions/titles remain readable on the left and an optional secondary capture highlights only its own language. Current saved XPath/CSS is projected diagnostically; no Ruby or external-document execution is implied. Metadata is separated from visible DOM. Preview HTML is sanitized, network assets disabled, and rendered in an empty-sandbox iframe with an early restrictive CSP.

Before that expansion, pushed source `f21e37ae811bb32d4bf8f8a7beb62dddb2b43b6b` ran the full guarded suite: **3,856 tests /24,212 assertions, 3 failures, zero errors, one skip**, 284.383039s. All three failures were the existing inventory tests' missing `/tmp/master/footlight-condenser` reference checkout. Linking the preserved existing reference checkout restored that environment dependency; the inventory and expanded focused suites then passed **34 tests /1,173 assertions**, zero failures/errors/skips (4.290494s). JavaScript full suite: **69 passed**. Those results do not qualify subsequent changes automatically; final source-pinned runs are pending.

Browser harness corrections: the first run completed POST but its polling predicate failed while `document.body` was temporarily absent during navigation. The second setup exposed an internal `footlight:` URI accidentally passed to an HTTP cache-key helper in the preservation harness; the helper now fingerprints only public HTTP cache rows. The regression and browser databases now use separate disposable clusters/databases; original evidence remains untouched. The browser server explicitly enables CSRF/origin verification and blocks all external server HTTP. No browser PASS is claimed until its complete workflow and preservation comparison finish.

## Final implementation checkpoint before browser qualification

Pushed visual source `bf8c459fe10e03c3ee01152c15e71b3b963bc2a3` completed the full guarded regression: **3,862 tests /25,216 assertions, zero failures/errors, one existing skip**, 277.961462s; **69 JavaScript passes**. The restored frozen reference checkout resolved all three earlier environment-only inventory failures.

Final edge hardening exposes hidden inputs and attribute values as non-visible evidence, verifies default-language reversal without identity changes, makes synthetic capture URLs unique per seed and maps rejected CSRF exceptions normally in the isolated browser server. Focused verification including inventory: **36 tests /1,185 assertions, zero failures/errors/skips**, 4.339661s. The complete browser workflow and full regression must now qualify this final implementation.

Draft PR: https://github.com/culturecreates/footlight-condenser/pull/75, based on draft PR #74. No merge/deployment.


## Completed source-pinned qualification

Validated and pushed implementation: `e2b558bf09ac6cdd0ff76e1c765995d11bd965c9`, tree `797aa51c411bf68b5d2939e933997db4df63442e`. This supersedes the pending validation notes above. PR #75 remains draft on the PR #74 integrated base; main/staging were not modified.

- Full guarded Rails: **3,864 tests /25,228 assertions, 0 failures/errors, 1 existing extraction-drift sentinel skip**, 297.952016s, seed 6006, exit 0.
- Full JavaScript: **69 passed**, 0 failures/skips, 292.936849ms, exit 0.
- Chromium 158, native web security enabled: **PASS** on a clean committed tree. Verified default-FR/shared overlays, optional EN-only overlays, computed matching field colors, opaque inert iframe, malformed JSON inspection, inspected-only selection, rejected missing CSRF, actual POST/redirect, outlier finishing filter and narrow layout.
- Independent browser fixture comparison: **PASS**, all Statement/Webpage/Source/cache attribute fingerprints unchanged; exactly one separately recorded publisher-defect assessment.
- Full-source results, implementation blob fingerprints, commands/runtime, artifact digests and explicit limitations are in `acceptance.json`; browser reports are committed separately. Human assessment: `acceptance.md`. Both UI previews were saved for the user; synthetic evidence only.

The browser caught and retained a real narrow-layout assertion: the assessment fieldset's intrinsic minimum width caused approximately 16,048px expansion. Explicit bounded sizing corrected it; the final page measures 525px at a 540px viewport. Failure diagnostics and each completed browser check are now saved incrementally. No weakened assertion was used.

Only documentation/evidence changes follow the validated implementation. The final checkpoint must verify `git diff e2b558bf -- app test script config db Gemfile.lock package.json` remains empty. Remote checkpoint publication uses guarded expected-head updates and verifies the complete Git tree matches local content; no shared branch history is rewritten. The original dirty assessment worktree remains untouched.

Recovery: fetch/check out the pushed feature branch, inspect this last checkpoint and the machine record before rerunning anything. Existing app/test/script/config bytes matching the validated tree have complete local regression and synthetic browser evidence. Changed behavior/configuration needs fresh qualification. The next independent work is a disposable real-data operator review and the separate named-user/content-manager authorization boundary. Frozen published-RDF parity and existing PdA export problems are not newly qualified or repaired here. No live publisher fetch, deployment, merge, publication or production/staging write occurred.
