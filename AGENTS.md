# Agent guidance

Keep context small and preserve behavior. This Rails repository is migrating legacy Wringer fetching into Condenser/Distillator; reliability and output parity take priority over optimization.

## Before editing
1. Read the task and the relevant diff (`git status`, `git diff`, `git log -n 5`). Identify the affected code, callers, and focused tests.
2. Read only the code and documentation relevant to that behavior. Use `rg -n` or scoped searches first; inspect narrow file ranges before full files. Do **not** recursively paste the repository or read all of `docs/`.
3. Use [docs/README.md](docs/README.md) to choose a few pertinent documents. The document map is an index, not an instruction to read every linked file.
4. Do not automatically load large fixtures, snapshots, VCR cassettes, test artifacts, database dumps, or generated outputs; consult them only for relevant tests or contract verification.
5. Summarize decisions and changed files when switching subtasks; avoid repeatedly rereading unchanged material.

## Invariants

### Non-negotiable: unselected Sources never block operations
- An unselected Source is non-blocking. Its absence, blank result, extraction error, abort, failed validation, stale value or failed diagnostic must NEVER prevent, suspend, fail or delay unrelated work, webpage refresh, discovery/import, pairing, reconciliation, cycle completion, publication readiness, export or migration. Do not aggregate errors indiscriminately into an operational gate.
- Honor effective Statement selection for the particular record, Property and language. A Source default is not a substitute for the effective selection; an individually selected Statement is evaluated as selected, while an unselected Statement never becomes a blocker merely because its Source is selected by default. A genuine failure of a required dependency explicitly used by a selected extraction is a failure of that selected extraction, not authority to gate on unrelated unselected Sources.
- Preserve and expose unselected failures as non-blocking diagnostic evidence. Do not hide errors, delete Sources, overwrite last-good values, or weaken independent acquisition, identity, selected-data integrity or delivery safeguards to satisfy this rule.
- Every change to extraction, refresh orchestration, Health, validation, migration or delivery gates MUST include or preserve regression coverage proving that a failing unselected Source does not block successful selected work or otherwise-authorized delivery. In particular, an unselected Dates Source failing on every Event must not block the Website cycle or export.
- This is a hard repository invariant, not a configurable preference or a priority that an agent may trade away. Do not weaken, bypass or reinterpret it without explicit owner authorization.

- Do not silently change legacy Wringer fetch/cache semantics, DSL extraction and selected statement behavior, ResourceList URL discovery/reconciliation, Artsdata/Databus exports, or serving modes.
- Preserve safe fetching, failure/last-good-cache behavior, transition validation and recovery, and repeatable replay. Treat optimization as secondary to parity.
- Do not loosen migration admission/qualification rules just to make a failing check pass. Distinguish genuine source/DSL issues from stale or missing operational evidence.
- Prefer small, targeted changes and regression tests. Verify behavior across consumers when touching shared contracts. Avoid unrelated refactors.

## Operator tables
- On initial display, rank the primary operational category highest-first: urgency (P0 before P6), meaningful status severity, affected count descending, or newest recorded timestamp as appropriate. Client membership is a tie-breaker, not an override of urgency.
- First selection of a measurable column starts with greatest value/newest timestamp; priority ranks use semantic highest-first even when the number is smaller. Text labels use natural alphabetical order. Subsequent selections of the same column reverse direction. Unknown is not zero and should not outrank known values.
- Sort a paginated population before pagination using its server-side allowlisted keys; preserve filters and explicitly selected order. Bounded tables may use typed client-side keys; do not infer numerical/status semantics from rendered text, reorder workflow steps or paired trace rows, or sort action-only controls.
- Use the common table headers and document the primary sort for new tables. Prefer explicit semantic status ranks over lexical status names.
- Independent data tables should expose the shared gear to switch between Tight and Relaxed presentation without losing filters, ordering, pagination, or disclosure state. Keep all data and actions accessible. Existing server-side density modes must retain their navigation contract. Do not add competing controls or alter layout-only/trace tables.

## Verification and handoff
- Start with relevant focused tests; the README documents `DISABLE_SPRING=1 bin/rails test:distillator_fast` and the full suite. For release-sensitive or cross-cutting changes, run broader integration/contract tests before proposing a merge.
- Report commands and results actually observed, relevant test coverage, remaining risks, and any checks not run. Never claim passing tests without evidence.
- Do not merge a PR, deploy, or alter production/staging data unless explicitly asked. Keep secrets and private database contents out of logs and reports.
