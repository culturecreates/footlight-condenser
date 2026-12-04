# Permanent late-owner F09 regression — December 4, 2026

Adds the demonstrated late locked-owner boundary to the existing coordinated importer fixture. It invokes the real importer, changes the established owner immediately before locked import, and verifies atomic failure, unchanged reviewed Statements and selected list publication, and unrelated provisional acquisition/queued refresh. Production guard unchanged.

Based on frozen PR #43 `9ba9bd3`. Tested source commit: `f8c4541b37b9de472542e2fa77b3297c2c783210`. This report is a later documentation-only addition; source changes are isolated in this draft PR.

| Validation | Result |
| --- | --- |
| Full ordinary Rails suite | 3453 tests / 21901 assertions; 0 failures, 0 errors, 1 existing skip |
| Complete I cluster, full definition context | 165 tests / 1027 assertions; 0 failures/errors/skips |
| Remaining original cases checked individually | 3452; no assertion loss |
| Controlled faults | F09 detected |
| Restored controls | PASS; exact source bytes restored |
| Application diff | None |

Added runtime IDs:

- `ResourceLists::CoordinatedRefreshTest#test_late_established_owner_conflict_rolls_back_publication_while_preserving_reviewed_values_and_acquired_work`

Removed runtime IDs:

- None.

## Reproduction

All Rails invocations used `bash script/run_local_tests.sh` against disposable PostgreSQL 17 loopback databases, with no reset, publisher reads or application data access.

```sh
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55442 \
  --db footlight_condenser_phase3_f09_test -- \
  test/controllers test/docs test/helpers test/integration test/jobs test/mailers \
  test/models test/presenters test/queries test/scripts test/serializers \
  test/services test/shared test/tasks test/test_hygiene test/foreign_key_ordered_fixtures_test.rb \
  test/contracts/subsumption_results.rb test/contracts/subsumption_inventory.rb
```

Cluster runs used the same definition paths plus `test/contracts/hierarchical_selection.rb` and a fresh runtime model derived from the full control. Fault configurations retain the PR #42/#43 anchors and application baseline. See compressed evidence and `validation.json` for exact individual outcomes and detector IDs.

The single existing skip is `DslContractTest#test_real_world_ticket_extraction_pipeline_preserves_semantics`. Real bilingual/published RDF acceptance remains an independent release gate. Publication cleanup is held; both existing EventSeries tests and its synthetic fixture remain untouched. No shared branch, deployment or database was modified.
