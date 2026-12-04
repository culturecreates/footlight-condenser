# Agent guidance

Keep context small and preserve behavior. This Rails repository is migrating legacy Wringer fetching into Condenser/Distillator; reliability and output parity take priority over optimization.

## Before editing
1. Read the task and the relevant diff (`git status`, `git diff`, `git log -n 5`). Identify the affected code, callers, and focused tests.
2. Read only the code and documentation relevant to that behavior. Use `rg -n` or scoped searches first; inspect narrow file ranges before full files. Do **not** recursively paste the repository or read all of `docs/`.
3. Use [docs/README.md](docs/README.md) to choose a few pertinent documents. The document map is an index, not an instruction to read every linked file.
4. Do not automatically load large fixtures, snapshots, VCR cassettes, test artifacts, database dumps, or generated outputs; consult them only for relevant tests or contract verification.
5. Summarize decisions and changed files when switching subtasks; avoid repeatedly rereading unchanged material.

## Invariants
- Do not silently change legacy Wringer fetch/cache semantics, DSL extraction and selected statement behavior, ResourceList URL discovery/reconciliation, Artsdata/Databus exports, or serving modes.
- Preserve safe fetching, failure/last-good-cache behavior, transition validation and recovery, and repeatable replay. Treat optimization as secondary to parity.
- Do not loosen migration admission/qualification rules just to make a failing check pass. Distinguish genuine source/DSL issues from stale or missing operational evidence.
- Prefer small, targeted changes and regression tests. Verify behavior across consumers when touching shared contracts. Avoid unrelated refactors.

## Verification and handoff
- Start with relevant focused tests; the README documents `DISABLE_SPRING=1 bin/rails test:distillator_fast` and the full suite. For release-sensitive or cross-cutting changes, run broader integration/contract tests before proposing a merge.
- Report commands and results actually observed, relevant test coverage, remaining risks, and any checks not run. Never claim passing tests without evidence.
- Do not merge a PR, deploy, or alter production/staging data unless explicitly asked. Keep secrets and private database contents out of logs and reports.

## Recovery and persistence
- For substantial multi-step work, maintain a concise recovery ledger with the working branch, published checkpoint/source commits, completed validation, evidence locations, current step and remaining work. For the ongoing test architecture work, start at `docs/qa/phase3/recovery-ledger.md`.
- Commit coherent, validated milestones frequently. Push them to the authorized feature branch after each milestone and **before** long-running or interruption-sensitive experiments. A local commit alone is not a recoverable remote checkpoint. Verify the resulting remote head; if publication fails, record that explicitly rather than claiming the work is saved remotely.
- Never commit secrets, credentials, private datasets, temporary injected faults or unreviewed destructive operations. Inspect the staged diff and result artifacts before publication. Persist safe summaries/hashes instead of private inputs or complete environment dumps.
- Record expensive experiment results incrementally, including source commit/tree, exact command, configuration and input hashes, relevant tool versions, isolated database identity and outcome. Distinguish original, mutated and restored source states. Preserve failed and inconclusive evidence as well as passing results.
- Design multi-step experiments to resume verified completed steps. Use stable step IDs and a configuration/source fingerprint, write completed results atomically, and retain per-step logs. Publish expensive completed evidence before advancing to another interruption-sensitive step. Do not infer completion from a log tail, elapsed time or a leftover process ID.
- Reuse a completed step only after checking its fingerprint, completed reporter, expected runtime test IDs and source restoration evidence. A changed source, fixture, dependency configuration or execution context requires a new result, not relabeling old evidence. Interrupted steps remain INCONCLUSIVE until completed successfully or independently resolved.
- After interruption, inspect Git, the ledger and recorded evidence before rebuilding or rerunning. Check for leftover controlled mutations and restore only verified experiment changes; never discard unrelated work. Reuse surviving tools and databases where safe. Keep mutations and destructive migration tests on disposable copies.
- Commit/push only within the authorized working branch. Never merge, deploy, publish RDF or modify production/staging without explicit authorization. Keep full CI and independent migration-acceptance gates authoritative.

## Test additions and consolidation
- Before adding a test, identify the critical behavior and distinct failure condition, and check whether an existing higher-level scenario already verifies it. Extend that scenario when it exercises the same implementation path and data assumptions; add a separate test when it protects a distinct boundary or makes a failure otherwise unobservable.
- Matching assertions or successful outputs do not prove subsumption. Compare inputs, setup, mocks, implementation paths and failure handling. Retain independent legacy/native/Shadow and frozen-data protections until migration acceptance permits retirement.
- Propose removals with named retained tests and controlled-fault evidence. Do not delete tests merely because they are slow, share a source body, or increase the test count.
