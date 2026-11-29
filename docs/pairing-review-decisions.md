# Operator pairing review journal (QA-only)

> This document records its original implementation tranche. For the current
> combined branch, capabilities, verification and remaining release gates, use
> [the consolidation guide](resource-list-pairing-consolidation.md). Older
> branch commands and pending-test notes below are historical.

This tranche builds on [PR #24](https://github.com/culturecreates/footlight-condenser/pull/24) and is intentionally **not** bilingual production import or RDF remediation.

## What the operator can do

On the destination Website, open **Check pairing**, search/filter the stored EN/FR inventories, and use the natural-row review form to record an explicit pairing or unpairing decision for an English URL. The operator must supply an actual French URL from the current French saved selected inventory (datalist available). The unverified natural-row FR guess is **never prefilled**. Select an explicit action and provide a reviewer label. An additional **Restore automatic** operation appends a superseding journal entry. The journal displays the latest state per English URL.

These review entries survive changing/stale Source refreshes, but are not read by `AddWebpagesJob` and never create/mint/update a Webpage or RDF URI. They are a durable **review ledger**, not an active mapping or authority to publish. Reviewer labels are self-reported; full actor attribution/authentication is separate work.

## Safety contracts

- Development/test/staging only. Existing production Check pairing route is forbidden.
- Every write checks a 64-character digest of the selected URL/URI inventory and refresh timestamps. Stale forms fail rather than silently being applied to new data. Existing previously saved decisions survive drift.
- Must have both selected EN and FR inventories and a valid saved URL-list comparison. URL must be in correct-language scoped inventory; foreign/copy URLs are not accepted.
- Exactly one active reviewed EN per FR counterpart. A conflicting assignment is rejected under website-level locking.
- If both existing Event Webpages have different stored RDF URIs, reject even reviewer metadata pairing; an explicit, impact-reviewed identity migration would be required.
- Append-only rows; restore automatic appends a new record rather than editing or erasing an old one.
- A reviewed note does **not** confer live-pagination completeness, translation proof, import authorization or data-archival authority.
- A website's explicit deletion removes its review history with the rest of its site records.

## Still needed for operational production use

1. Integrate an effective reviewed mapping into a coordinated two-language pre-import review manifest, **without** changing historical RDF IDs.
2. Reconcile already-imported EN/FR identities using a separate impact-preview and normalized RDF/Artsdata parity transaction; rollback/log when unsafe.
3. Make pairing review status visible and actionable on both natural/keyed modes and exception-first summaries. Add Dates-based Upcoming/Past filters for large inventories.
4. Pin independent live-capture proof for each language and fail closed if pagination is incomplete.
5. Add authorization and trustworthy actor identity to production write operations.
6. Run real Danse Danse/Cogeco/Place des Arts saved-output and graph snapshot replays before enabling automatic import.

## Tests and local runner

This branch changes `db/schema.rb`. The PR #23 runner refuses the old branch DB schema; **do not reuse or reset any restored QA/staging database**. In a dedicated branch worktree, first bring the latest runner from [PR #25](https://github.com/culturecreates/footlight-condenser/pull/25), whose `config/database.yml` change is needed for the guarded branch database selection. Then:

```bash
bundle exec ruby test/scripts/active_database_config_test.rb
bundle exec ruby test/scripts/local_test_database_selection_test.rb
bash script/run_local_tests.sh --status
# Only for the printed newly derived, disposable branch-specific database:
bash script/run_local_tests.sh --reset -- \
  test/integration/stored_pairing_audit_test.rb \
  test/services/resource_lists/pairing_audit_table_test.rb \
  test/services/resource_lists/pairing_comparison_test.rb
# Subsequent runs omit --reset.
```

No Rails/WSL test execution has been performed by the assistant for this tranche. Review the generated `db/schema.rb` after the migration on isolated test DB and commit the canonical schema if Rails emits any differences.
