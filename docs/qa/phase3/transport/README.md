# Transport exact-copy cleanup — December 4, 2026

Removes only the named exact copies from the reviewed PR #43 proposal. Lower-level failure boundaries, migration comparisons and unrelated cases remain intact. The original and cleanup branches executed the same pinned faults, with passing controls before and after restoring source.

Based on frozen PR #43 `9ba9bd3`. Tested source commit: `f0b90ce944fb2ebfbb803415a3354c9d3de1a8ca`. This report is a later documentation-only addition; source changes are isolated in this draft PR.

| Validation | Result |
| --- | --- |
| Full ordinary Rails suite | 3449 tests / 21874 assertions; 0 failures, 0 errors, 1 existing skip |
| Complete T cluster, full definition context | 1088 tests / 8972 assertions; 0 failures/errors/skips |
| Remaining original cases checked individually | 3449; no assertion loss |
| Controlled faults | F01 detected, F02 detected, F03 detected, F04 detected, F07 detected, F13 detected |
| Restored controls | PASS; exact source bytes restored |
| Application diff | None |

Added runtime IDs:

- None.

Removed runtime IDs:

- `Distillator::CacheIndexQueryTest#test_applies_ruby-derived_hint_filtering_before_pagination`
- `Distillator::WringerUrlKeyTest#test_uri_key_exact_outputs_match_rollout_contract_cases`
- `WringerContractDistillatorTest#test_wringer_url-key_contract_exact_cases_match_legacy_outputs`

Retained reviewed replacements:

- `Distillator::CacheIndexQueryTest#test_filters_by_hint_through_sql_without_loading_every_record`
- `Distillator::WringerUrlKeyTest#test_http_culturecreates_root_matches_legacy_make_uri_key`
- `Distillator::WringerUrlKeyTest#test_uri_key_excludes_fragment_by_default_like_legacy_make_uri_key`
- `Distillator::WringerUrlKeyTest#test_uri_key_includes_fragment_when_requested_like_legacy_make_uri_key`
- `Distillator::WringerUrlKeyTest#test_uri_key_with_no_scheme_preserves_trailing_path_slash_like_legacy_make_uri_key`

All injected fault categories remain detected. F07 batch detector IDs varied because a callback can leak after the injected worker exception; fresh-process before/after probes agree, and incidental KeyError cascades are not credited as independent protection. No tests were changed to hide this isolation limitation. These experiments demonstrate the identified failure conditions; they do not prove global test minimality.

## Reproduction

All Rails invocations used `bash script/run_local_tests.sh` against disposable PostgreSQL 17 loopback databases, with no reset, publisher reads or application data access.

```sh
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55442 \
  --db footlight_condenser_phase3_transport_test -- \
  test/controllers test/docs test/helpers test/integration test/jobs test/mailers \
  test/models test/presenters test/queries test/scripts test/serializers \
  test/services test/shared test/tasks test/test_hygiene test/foreign_key_ordered_fixtures_test.rb \
  test/contracts/subsumption_results.rb test/contracts/subsumption_inventory.rb
```

Cluster runs used the same definition paths plus `test/contracts/hierarchical_selection.rb` and a fresh runtime model derived from the full control. Fault configurations retain the PR #42/#43 anchors and application baseline. See compressed evidence and `validation.json` for exact individual outcomes and detector IDs.

The single existing skip is `DslContractTest#test_real_world_ticket_extraction_pipeline_preserves_semantics`. Real bilingual/published RDF acceptance remains an independent release gate. Publication cleanup is held; both existing EventSeries tests and its synthetic fixture remain untouched. No shared branch, deployment or database was modified.
