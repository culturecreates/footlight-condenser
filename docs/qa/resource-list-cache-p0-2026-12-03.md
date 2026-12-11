# P0: nested ResourceList cache writes and Shadow history

This isolated change does not alter Health classification or UI, add migrations,
or weaken URI-key uniqueness. It is based on `1e1bf60` and uses a newly created
branch-specific disposable PostgreSQL 17 test database. No publisher was fetched.

## Reproduction and causes

Two deterministic tests failed before the fix. A framework request to the real
`/websites/wring` controller, inside an outer Shadow FetchCacheStore fetch for the
same PdA XML URL, inserts the cache row first. The outer instance was instantiated
before the fetch and still considered itself new. Its subsequent `save!` raised
`ActiveRecord::RecordInvalid: Validation failed: Uri key has already been taken`.
This requires reentrancy, not two concurrent workers. It reproduces the reported
failure mechanism; no production job log or database was independently inspected.

A separate test uses a real Mechanize agent. Its navigation history contains the
localhost compatibility request before native comparison. Fetch metadata treated
the complete agent history as this request's redirects, so the response guard
returned DistillatorFetchBlocked. The test observed native `:abort` despite a
public fixture response. The safety guard correctly rejected the metadata it saw.

## Fix

- Fetch outside the persistence transaction. After it finishes, re-read the
  actual row with a row lock, evaluate content evidence against its latest
  last-good body, and apply normal cache/storage rules. Request/body profiles are
  rechecked against that row, so a concurrent different rendering profile cannot
  leak through a failed request.
- For simultaneous misses, preserve the database unique index and model
  validation. Retry persistence once only for this URI-key uniqueness collision,
  inside a rollback-capable savepoint. Never repeat the network operation for a
  persistence collision. Unrelated validations propagate normally.
- Wrap native Shadow comparison in Mechanize's supported `transact` API, clear
  navigation history inside it and restore history on return or exception. Keep
  the same agent/session configuration. Actual private redirect hops still reach
  and fail the existing response guard. Ordinary native and external Wringer
  fetching/HTTP/body/last-good semantics are unchanged.

Changed runtime files: `app/services/distillator/fetch_cache_store.rb` and
`app/services/distillator/fetch_service.rb`. New tests cover the actual nested
controller request, simultaneous real PostgreSQL inserts, last-good retention,
request profiles, no-refetch retry, unrelated validation failures, retained model
and database uniqueness, comparison failure restoration and real private hops.
The existing pure transition-safety fake now models both persisted-row reads;
none of its assertions was removed. Real database locking is tested separately.

## Verification

Before: the two reproduction cases had one uniqueness error and one blocked
comparison failure. After: focused contracts **23 tests / 106 assertions**, all
passing. Broader fetch/pacing/compatibility/DSL regression:
**888 tests / 6,262 assertions / 0 failures / 0 errors / 1 existing skip**.

```bash
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55437 \
  --db footlight_condenser_cache_p0_test -- \
  test/services/distillator test/integration/resource_list_cache_reentrancy_test.rb \
  test/controllers/wringer_compat_controller_test.rb test/services/dsl_contract_test.rb
```

The XML acceptance case runs the real DynamicDiscovery, FetchCacheStore and
existing URL/URI DSL over two controlled native/internal XML responses. It proves
complete capture, two distinct Event URLs and cache records, unchanged Statements,
no Event import and `import_authorized=false`. Its only replaced boundary is the
publisher transport. It is not a live PdA capture or complete Shadow acceptance.

## Remaining boundaries

No live discovery, pairing, backlog refresh, publication or production/staging
write was executed. Local integration was gated until the fetch regressions
passed. The raw compatibility endpoint's legacy transport metadata has not been
redesigned; complete Shadow capture must still satisfy its existing final-URL and
freshness/provenance checks. The history isolation applies to Mechanize agents
with the supported transaction API; custom adapters retain their existing path.
A fixture passing is not evidence that today's publisher inventory or a historic
failed production job has been replayed successfully.

Final implementation verification: **3,420 tests / 21,767 assertions / 0 failures /
0 errors / 1 existing skip** through the guarded full non-browser Rails suite.
The last cache/history contracts passed **10 tests / 53 assertions**, including
both a real unique-index collision and a deliberately ordered validation-time
collision against an independently committed winner. No unrelated validation or
network operation was retried. The whole suite also covers ResourceList,
transition/abort, scheduling, RDF/Statement/export and pacing regressions.

```bash
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55437 \
  --db footlight_condenser_cache_p0_test -- \
  test/controllers test/docs test/helpers test/integration test/jobs test/mailers \
  test/models test/presenters test/queries test/scripts test/serializers \
  test/services test/shared test/tasks test/test_hygiene \
  test/foreign_key_ordered_fixtures_test.rb
```
