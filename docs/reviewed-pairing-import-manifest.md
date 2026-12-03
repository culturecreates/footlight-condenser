# Read-only reviewed bilingual pre-import manifest (draft)

> This document records its original implementation tranche. For the current
> combined branch, capabilities, verification and remaining release gates, use
> [the consolidation guide](resource-list-pairing-consolidation.md). Older
> branch commands and pending-test notes below are historical.

This tranche builds on #26/#27 and is **intentionally incapable of importing anything**.

A new `ResourceLists::ReviewedImportManifest` reads the destination Website's *saved selected* ResourceLists, the append-only operator review decisions, and their current validation. It produces deterministic rows with the exact EN/FR URLs, stored RDF identity (if any), proposed create/keep/exclude action, reviewer and blocking reasons. It is displayed on **Check pairing** under a clearly labeled **Import authorized: No** summary.

## Principles

- Only explicit reviewed EN/FR pairs enter the provisional manifest. Natural source order and proposed URI key groups are not accepted as translation evidence by themselves.
- URL and RDF identity are resolved only within the destination website. All existing Webpage classes and languages are checked, not just existing Event records. Cross-website and third-URL RDF ownership are flagged rather than silently reassigned.
- If existing EN/FR RDF identities disagree, the manifest is **blocked**, never a migration suggestion.
- A new pair may be described as `propose_create_both`, `propose_create_en`, or `propose_create_fr` only with an unambiguous selected URI List identity or an existing compatible RDF identity as applicable.
- Unpair is retained as `excluded_by_review`. A missing counterpart, changed selected lists, stale cache, incorrect language or failed review status remains visible and blocks the affected pair.
- Digest includes destination identity, selected-list snapshot digest, active review decisions and proposed identity decisions; a future transactional importer must revalidate that digest inside the transaction.
- The manifest NEVER runs `AddWebpagesJob`, never updates the graph, never creates pages, never changes an existing RDF URI, and never authorizes imports. **Independent live-pagination and completeness verification is absent**, which is an explicit blocker on every manifest.
- Source URL/URI agreement is necessary but not sufficient for approving a new shared RDF identity. Reviewed translation provenance and a controlled identity minting policy must also be checked before future activation.

## Next required tranche

Develop a separately approved creation path with immutable live traversal evidence, locking, a fresh identity and ownership audit, whole-manifest atomicity, a reversible creation journal and Artsdata normalized-RDF snapshot parity. Do not retrofit legacy independent `AddWebpagesJob` imports to consume these reviews implicitly.

## Test worktree

Create a separate `feat/reviewed-pairing-import-manifest` worktree, or copy only this PR's changes into an existing isolated PR #26 test worktree (same schema). The test runner must be the PR #25 fixed version; build JavaScript assets with `yarn build` in new worktrees.

```bash
bash script/run_local_tests.sh -- \
  test/integration/stored_pairing_audit_test.rb \
  test/services/resource_lists/pairing_audit_table_test.rb \
  test/services/resource_lists/pairing_comparison_test.rb
bash script/run_local_tests.sh
```

For a **new worktree/branch** its generated branch-specific database will be uninitialized: first inspect `bash script/run_local_tests.sh --status`, then use `--reset` once **only if the printed database is newly created and disposable**. Never reset the existing PR #26 or staging database.

Focused tests and full Rails suite **have not been run on this new branch**. The operator previously verified the combined PR #26/#27 suite: 2692 tests, 18091 assertions, 0 failures/errors, 1 skip.
