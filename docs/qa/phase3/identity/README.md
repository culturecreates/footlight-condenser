# Identity challenge-evidence cleanup — December 4, 2026

Removes only the named exact copies from the reviewed PR #43 proposal. Lower-level failure boundaries, migration comparisons and unrelated cases remain intact. The original and cleanup branches executed the same pinned faults, with passing controls before and after restoring source.

Based on frozen PR #43 `9ba9bd3`. Tested source commit: `66fb48d222fd4bef4884beb5e59ea2b9e0cbecd6`. This report is a later documentation-only addition; source changes are isolated in this draft PR.

| Validation | Result |
| --- | --- |
| Full ordinary Rails suite | 3451 tests / 21880 assertions; 0 failures, 0 errors, 1 existing skip |
| Complete I cluster, full definition context | 163 tests / 1006 assertions; 0 failures/errors/skips |
| Remaining original cases checked individually | 3451; no assertion loss |
| Controlled faults | F15 detected |
| Restored controls | PASS; exact source bytes restored |
| Application diff | None |

Added runtime IDs:

- None.

Removed runtime IDs:

- `ResourceLists::PairedEventLinkAuditTest#test_challenge_response_cannot_verify_the_pairing`

Retained reviewed replacements:

- `ResourceLists::PairedEventLinkAuditTest#test_challenge_without_HTML_language_remains_unverified_instead_of_crashing`

All injected fault categories remain detected. F07 batch detector IDs varied because a callback can leak after the injected worker exception; fresh-process before/after probes agree, and incidental KeyError cascades are not credited as independent protection. No tests were changed to hide this isolation limitation. These experiments demonstrate the identified failure conditions; they do not prove global test minimality.

## Reproduction

All Rails invocations used `bash script/run_local_tests.sh` against disposable PostgreSQL 17 loopback databases, with no reset, publisher reads or application data access.

```sh
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55442 \
  --db footlight_condenser_phase3_identity_test -- \
  test/controllers test/docs test/helpers test/integration test/jobs test/mailers \
  test/models test/presenters test/queries test/scripts test/serializers \
  test/services test/shared test/tasks test/test_hygiene test/foreign_key_ordered_fixtures_test.rb \
  test/contracts/subsumption_results.rb test/contracts/subsumption_inventory.rb
```

Cluster runs used the same definition paths plus `test/contracts/hierarchical_selection.rb` and a fresh runtime model derived from the full control. Fault configurations retain the PR #42/#43 anchors and application baseline. See compressed evidence and `validation.json` for exact individual outcomes and detector IDs.

The single existing skip is `DslContractTest#test_real_world_ticket_extraction_pipeline_preserves_semantics`. Real bilingual/published RDF acceptance remains an independent release gate. Publication cleanup is held; both existing EventSeries tests and its synthetic fixture remain untouched. No shared branch, deployment or database was modified.
