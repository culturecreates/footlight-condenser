# Event review and extraction evidence — recovery ledger

Branch: `feat/event-review-evidence-20261212`

Base: integrated candidate `28698cb8deb9100bd0eeb7e113188e2cf62fd04c` (draft PR #74). Existing development worktree and immutable data are untouched.

## Authorized outcome

Implement a multi-Event review workspace with property-focused comparisons, captured publisher evidence, explicit uncertainty and a recorded human assessment of extraction fidelity and intentional enrichment. Preserve existing RDF identities, Statements, selection/review and publication semantics. No live publisher discovery, deployment or operational database writes.

## Recovery checkpoints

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

## Remaining work

Build and validate the query, safe captured-document inspector, assessment receipts, property-aware multi-Event interface, focused regression coverage and operating guide. Commit/push milestones before long validation. Final checks must use isolated disposable databases and `script/run_local_tests.sh`.

The current application has no named-user/content-manager authorization model. This workspace inherits existing administrative authentication; authenticated reviewer text is not claimed. Production content-manager rollout remains contingent on the separate account/membership boundary.
