# Footlight — Integrated acceptance mission, revision 2

## Mission objective

Complete the qualification and integration of native entity management, Place maintenance, weekly monitoring reports, operational Website scope and Source debugging.

Build on the recovered implementation and validated checkpoints. Do not restart completed work, unnecessarily expand functionality, or weaken acceptance criteria.

## Operating constraints

- Preserve the immutable original database, original dumps and frozen RDF evidence.
- Use the reduced disposable QA dataset for routine functional acceptance.
- The 569 intentionally omitted PdA Events and their 21,622 Statements are authorized fixture omissions, not regressions.
- Preserve shared entities, Sources, caches and ResourceLists.
- Prevent ordinary ResourceList discovery from recreating the intentionally omitted Events.
- Direct generated test artifacts to storage with sufficient verified capacity.
- Execute broad regression suites sequentially.
- Keep source revisions stable throughout acceptance runs.
- No production or staging writes, deployment, publication or PR merging without explicit authorization.

## G1 — Reproducible environment and data integrity

**Status: substantially completed.**

The reduced dataset is now the operational QA baseline.

- PdA Events: 975 → 406.
- PdA Statements: 37,740 → 16,118.
- All retained rows verified unchanged.
- 95 referential integrity checks passed.
- Original database and frozen RDF evidence preserved.

Remaining objectives:

- Verify reproducibility of the reduced database restoration.
- Preserve the reduction manifest and supporting evidence.
- Use the new baseline for subsequent preservation checks.
- Maintain separate accounting for intentional omissions, pre-existing discrepancies and new regressions.
- Establish sufficient storage capacity before broad testing.

Do not expand the mission into repairing historical PdA export discrepancies.

## G2 — Native entity reconciliation

**Status: partially qualified.**

Complete acceptance of native Footlight, Artsdata and Wikidata reconciliation workflows.

Validate:

- Exact and ambiguous candidate matches.
- Homonyms and incomplete metadata.
- Existing identities and external identifiers.
- Provider failures and unavailable responses.
- Explicit operator selection.
- Preservation of existing Place-selection policy and Search Exceptions.

Candidate similarity alone must never authorize identity consolidation or automatic linking.

Separate fixture-based qualification from live-provider qualification.

## G3 — Google Places integration

**Status: offline implementation qualified; live qualification outstanding.**

Preserve the standard-terms-safe implementation.

Validate:

- Search and candidate presentation.
- Transient Google-provided content.
- Permitted identifier persistence.
- Session lifecycle and request boundaries.
- Independent provenance for permanently stored metadata.
- Provider failures and incomplete results.

Do not initiate paid or live provider operations without authorization. Record any unavailable live validation separately.

## G4 — Safe Footlight Place creation

**Status: PASS within tested scope.**

Preserve the accepted implementation.

Regression coverage must include:

- Stable RDF identity generation.
- Idempotent creation and retries.
- Concurrent creation attempts.
- Duplicate prevention using established identifiers.
- Provenance and auditability.
- No automatic name-only identity merging.
- Compatibility with existing RDF and publication behavior.

No new feature development unless a regression is discovered.

## G5 — Individual entity linking, unlinking and undo

**Status: browser workflows demonstrated; final qualification pending.**

Complete integrated acceptance of:

- Explicit linking and unlinking.
- Preservation of manual decisions.
- Undo with precise restoration of prior state.
- Stale and concurrent decision protection.
- Protection against subsequent identity or Source reassignment.
- Traceable operation history.
- Actual downstream RDF and publishability behavior.

Retain the existing 31-test, 188-assertion undo-integrity checkpoint as evidence.

## G6 — Bulk Location resolution

**Status: high-priority remaining acceptance.**

Complete the native bulk Location workflow using the existing DSL refresh and reconciliation mechanisms.

Validate actual browser operation for:

- Website and group-scoped selection.
- Explicit selection of eligible current Events.
- Bounded execution.
- Protected and manual Statements.
- Ambiguous and unmatched Place candidates.
- Partial failures and deferred requests.
- Safe retries and duplicate-operation protection.
- Per-Statement outcomes.
- RDF and actual publishability effects.

A failed or ambiguous resolution must not overwrite a valid existing identity or block unrelated work.

Do not introduce a competing automatic Place resolver.

## G7 — Place quality audit and operational prioritization

**Status: PASS within recovered dataset scope.**

Preserve the validated census:

| Metric | Count |
|---|---:|
| Place identities | 1,500 |
| Incomplete Places | 616 |
| Incomplete Places with current Event references | 10 |
| Distinct affected current Events | 300 |
| Incomplete Places without known current references | 606 |

These results remained unchanged after removing 569 historical PdA Events.

Validate that the enrichment interface and maintenance reports consume the same census implementation.

Prioritize current Event impact over historical incompleteness.

Unknown references must remain distinguishable from confirmed absence of current references.

## G8 — Existing Place enrichment

**Status: browser workflow demonstrated; final qualification pending.**

Complete acceptance of:

- Missing-only metadata enrichment.
- Independent and documented provenance.
- Existing complete metadata protection.
- Conflicting metadata presentation.
- Manual Statement protection.
- Stable RDF identity preservation.
- Safe retries and concurrent operations.
- Current-reference prioritization.

Verify that enrichment updates maintenance findings appropriately without creating unrelated operational incidents.

## G9 — Persistent weekly monitoring reports

**Status: persistence demonstrated; integrated regression pending.**

Preserve:

- Toronto Monday–Sunday reporting periods.
- Persistent saved observations.
- Historical report accessibility.
- Explicit missing or stale observations.
- Independence from email delivery and Redis availability.
- Existing daily monitoring behavior.

Validate report capture, reload, weekly transitions, migration compatibility and operational Website population semantics.

## G10 — Maintenance reporting and optional notifications

**Status: backend qualified; report-display correction recovered.**

Immediate work:

- Commit and push the recovered report-display correction.
- Preserve the successful 2-test, 25-assertion result.
- Validate actual running-browser presentation.

Reports must expose:

- Initial inherited maintenance debt.
- Newly discovered incomplete identities.
- Resolved deficiencies.
- Currently referenced incomplete Places.
- Distinct affected current Events.
- Incomplete Places without known current references.
- Notification eligibility and delivery outcomes.

Preserve configurable notification thresholds, monthly review eligibility, opt-in delivery, duplicate suppression and uncertain-delivery safeguards.

Maintenance notifications must remain distinct from operational incidents.

Do not send real email during acceptance.

## G11 — Operator interface and Source debugging

**Status: new integration goal; substantial implementation already available in PR #73.**

### Operational Website scope

Validate consistent routine Website filtering across:

- Websites.
- Webpages.
- Sources.
- Statements.
- Monitoring.
- Batch operations.
- Health and reporting navigation.

Explicit historical, inactive and configuration access must remain possible.

Document legitimate differences between operational, monitored and maintenance populations rather than imposing an artificial common scope.

### Source configuration

Validate class-aware Property selection and prioritized Event Property groups, preserving property IDs and existing configurations.

### Source debugger and Trace

Qualify the complete debugging workflow:

- Statement inspection without execution.
- Explicit Refresh & trace.
- Cached document acquisition.
- Fresh document acquisition.
- Rerun same document.
- Unsaved DSL execution.
- Saved versus formatting-only versus modified DSL identification.
- Raw DSL and Blocks synchronization.
- Representative multi-webpage comparison.
- Library expansion and ResourceList dependencies.
- Assertions, explicit absence and extraction errors.
- Exact accumulator counts, including truncated values.
- Formatting and persistence boundaries.
- Snapshot expiry and document fingerprint verification.
- Trace-on versus trace-off execution parity.

Diagnostic execution must not modify Sources, Statements, publication state or operational caches except where an explicitly authorized acquisition mechanism requires documented cache behavior.

Preserve bounded diagnostic memory, execution and storage limits.

Use the successful Cogeco 0 → 12 → 11 extraction and 11 → 12 → 11 draft experiments as representative acceptance cases.

## G12 — Integrated system qualification

**Status: critical remaining goal.**

Create a dedicated integration candidate from the latest independently validated checkpoints of:

- PR #67 — Health and operator foundations.
- PR #70 — Native entity reconciliation foundation.
- PR #71 — Weekly reporting and Place maintenance.
- PR #72 — Native entity management.
- PR #73 — Operational Website scope and Trace.

Respect existing ancestry and avoid duplicating already inherited commits.

Reconcile:

- Database migrations and generated schema.
- Shared Place quality implementation.
- Website population policies.
- Navigation and routing.
- DSL execution contracts.
- Monitoring and notification behavior.
- Entity identity and RDF preservation.
- Test expectations.

Execute acceptance in stages:

1. Migration and application startup checks.
2. Focused tests for each changed subsystem.
3. Browser workflow acceptance.
4. Cross-component integration tests.
5. Stable full Rails regression.
6. JavaScript regression.
7. Database preservation checks.
8. RDF identity-level and publication-safety comparisons.

Do not count interrupted, disk-exhausted, concurrently contaminated or source-changing runs as successful.

Distinguish actual software failures from execution-environment failures.

## G13 — Recovery, evidence and release readiness

**Status: critical remaining goal.**

Maintain a consolidated mission ledger containing:

- Goal status and acceptance criteria.
- Exact implementation commit SHAs.
- Test commands and exit statuses.
- Test and assertion counts.
- Browser acceptance evidence.
- Database and RDF preservation results.
- Dataset manifests.
- Known limitations.
- Outstanding defects and recovery instructions.

Use explicit classifications:

- PASS
- FAIL
- IN PROGRESS
- INCONCLUSIVE
- NOT TESTED
- BLOCKED

Qualify PASS against its actual tested scope.

Prepare a final integration report identifying merge dependencies, remaining release blockers and any acceptance requiring live providers or operational environments.

Keep all PRs unmerged until explicit approval.

## Execution priorities

**Priority 0 — Secure and stabilize**

Recover and push pending local work. Verify database recoverability and establish safe test-output storage.

**Priority 1 — Close immediate functional gaps**

Complete G6 and G10 browser acceptance, then consolidate G5 and G8 evidence.

**Priority 2 — Qualify operator integration**

Complete G11 and resolve cross-PR compatibility issues.

**Priority 3 — Final integrated regression**

Execute G12 against a fixed source revision and explicitly identified dataset.

**Priority 4 — Final handoff**

Complete G13 and identify remaining live-provider or deployment qualification separately.

Allocate execution capacity dynamically. If an independent goal encounters a substantial blocker, checkpoint its evidence and continue with other goals.

Reliability, data integrity, reproducibility and truthful acceptance accounting take precedence over completing every goal within the available execution budget.