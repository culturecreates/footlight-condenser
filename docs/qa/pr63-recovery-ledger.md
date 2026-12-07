# PR #63 recovery checkpoint — 2026-12-07

Branch: `integration/pda-historical-lifecycle-20261206`; target: `harden-dsl-reliability`.
Keep the PR draft. No merge, deployment, publisher requests, publication, original-dump changes or existing application-database changes are authorized by this checkpoint.

## Source and stabilization

The fetched PR head is `90de6b02707681533091d2406cf06ab7d440ae9c`, newer than the assignment's `8edd02d9`. Its tree is `07af7f43203d82e1650004ea05201e183bf2efb8`; staging is `552e7902406af5c871c4572a56ec3f6daecee729`.

That head already replaces the incompatible CSS `min()` expressions with `calc()` and `max-width`. Compiling it exposed a second SassC failure: `rgb(0 0 0 / .07)` reports a missing `$green` argument. This checkpoint changes only that application expression to `rgba(0, 0, 0, .07)`.

The checks below executed on the fetched head plus that CSS change, before the documentation commit. CSS SHA-256: `8a99090783d691b05add34d9534801dfac3626ff8abd29aaeb126bb529993917`. The CSS patch SHA-256 is `36915087277dbb0312d7aac306d73e07bfaeccb36f833774940301e1d6979701`.

| Check | Observed result |
| --- | --- |
| Direct SassC compilation | Original modern `rgb()` failed; compatible `rgba()` passed |
| Websites, Health, Webpages, Statements and Resources controllers | 304 tests, 2,546 assertions, 0 failures/errors/skips |
| Capture actual New/Edit HTML through controller tests | 3 tests, 56 assertions, 0 failures/errors/skips |
| Frozen Yarn install, JS build and Rails asset precompilation | Passed after adding the missing Node/Yarn runtime |
| `node --test test/javascript/*.mjs` | 42 passed, 0 failed/skipped |
| Desktop/mobile browser measurements | NOT QUALIFIED: installed Chromium launcher points to a missing executable; Playwright browser download returned HTTP 403 |
| Full Rails, final-source CI, PdA saved-evidence acceptance | Not yet executed for this checkpoint |

The fresh test database is `footlight_condenser_lifecycle_baseline_test`, PostgreSQL 17.12 on loopback port 55448; schema `20261203090000`. Ruby 3.4.12, Node 26.14.0, Yarn 1.22.22. Existing application databases, Redis and queues were not used. Ruby/PostgreSQL were reused; the environment was not rebuilt.

Commands, from the PR worktree with the existing runtime on PATH:

```sh
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55448 \
  --db footlight_condenser_lifecycle_baseline_test -- \
  test/controllers/websites_controller_test.rb test/controllers/health_controller_test.rb \
  test/controllers/webpages_controller_test.rb test/controllers/statements_controller_test.rb \
  test/controllers/resources_controller_test.rb --seed 20261207
yarn install --frozen-lockfile --non-interactive
bundle exec rails assets:precompile # RAILS_ENV=test; isolated database environment as above
node --test test/javascript/*.mjs
```

Local raw logs are under `../runtime/`, not committed: `lifecycle-phase-b-controllers.log` (SHA-256 `8e8d5e7cc651bcdbf8938ee5b928304d1d3a2e5ced762fa4241335ea293db7e4`), `lifecycle-phase-b-assets-node26.log` (`1b1ac68cdbe23aae38d802026f1842cb7f86f9ab830d300dde0f30ec31a13ddb`), `lifecycle-phase-b-javascript.log` (`1e53a1a081ec26dca9e900f66270471eec280e2f11ca18966bdce4fb6a8bc892`). Captured controller HTML remains private scratch data.

## Integration audit

PRs #39 (`1e1bf60d`), #50 (`49f75567`) and #53 (`4b0c4eca`) are ancestors of the fetched head. #54 (`33cfb502`) and #58 (`f396de23`) diverge after #53; #61 (`82f883cc`) diverges after staging. Selected archive-query/controller paths match #61, with layered changes to the refresh job and Webpage. The Health overlap uses the narrow correction. No whole historical branch needs importing merely to restore ancestry; compare behavior and tests. PR #59's selector experiment is separate and is not a substitute for full qualification here.

| Execution stage | Saved reads / network / writes / queue behavior at fetched head |
| --- | --- |
| Website Save | Persists settings; enabling pairing also queues coordinated discovery (violates the new Save-only contract) |
| Manual discovery / DynamicDiscovery | May fetch ResourceLists and write capture/progress; distinct from a no-fetch action |
| CachedEventDatesProbe | Reads cached HTML and selected Dates DSL; runs arbitrary Ruby after a regex check; no defensible general no-network boundary |
| EventDatesProbe | Live diagnostic fetch; publisher marker recognition is PdA-specific Ruby |
| HistoricalExclusion | Saves exclusion receipt and archive dates; no deletion; needs shared-identity veto at all callers |
| CoordinatedRefresh | Historical checks, acquisition, optional pairing, selected ResourceList publication and queued ordinary refresh/backlog |
| HistoricalBacklogSweep | Requires completed discovery; cached probes; overwrites latest check; recovery deletes receipt and queues ordinary refresh |
| HistoricalBacklogSweepJob | Bounded continuation; progress/queue updates need duplicate/crash/failed-enqueue review |
| RefreshCycle / BatchJobsController | Queues upcoming Event jobs before discovery; ordering is not historical protection |
| RefreshWebpageJob | Checks archived Events at execution, including jobs queued before archive; preserve this guard |
| CreateTestCopy | Remaps RDF/pages/Sources/Statements, disables schedule/monitoring; historical receipts/captures/provenance not provisioned |
| Health | Saved-evidence display; lacks YAML readiness and independent-operation progress |

QA publication is already blocked by `ExportGraphToDatabus`; do not report it as missing or remove it.

## Remaining implementation checklist

| Priority / task | Gap and required proof |
| --- | --- |
| P0 B | CSS/build passed; responsive browser verification remains unavailable |
| P0 C | Externalize site markers/support into strict YAML; policy digest; non-PdA fixture through existing DSL |
| P0 D | Replace regex-as-boundary; preserve original HTTP outcome/observation age and complete provenance; fail closed |
| P0 E | Independent dry-run/apply operation: no XML/page fetches, pairing, ordinary-refresh queue or ResourceList writes |
| P0 F | Provision immutable saved evidence on a fresh isolated QA copy; reconcile 705 positives/17 holds instead of hardcoding counts |
| P0 G | Apply authoritative saved protection before releasing ordinary jobs; exercise stale queued jobs and failure paths |
| P1 H | Atomic duplicate protection, same snapshot/configuration continuation, crash/enqueue recovery and visible terminal states |
| P0 I | Established RDF siblings and reviewed/future Dates protected with pairing OFF as well as ON |
| P1 J | Save never executes; separate historical dry-run/apply actions and normal discovery |
| P1 K | Immutable decision evidence, disjoint counts, forensic access, Health readiness/progress and private evidence export |
| P0 L/M | Focused matrix, authoritative full Rails, JS/assets, actual CI and isolated PdA/scheduled acceptance on final source |
| P1 N | Operating/YAML/new-site/QA instructions, final exact-source evidence and GO/NO-GO |

Specific unsafe assumptions to remove: fabricated HTTP 200 in cached evidence, classification time mistaken for publisher observation time, site-name branching, protection conditional on pairing, mutable-only audit history, and receipt deletion on recovery.

## Pending decisions and resumption

Six questions were submitted together. No answers are recorded at this checkpoint: positive marker with successfully empty Dates; numeric freshness limits; stored-page execution without a verified inventory; automatic reversal versus review; enforceable execution model for arbitrary Ruby; and optional explicitly configured Dates-only policies. No dependent policy values have been chosen. Recheck user replies before implementing them. YAML file organization can use reusable profiles plus explicit site mappings without another approval.

Stabilization was published as `3407ddd229e356c0453854403a3e93a1e343d3aa` (the connector-created commit has the same tree as local checkpoint `55a621f`). No other branch ref changed.

### Save-only correction

The new regression first failed on the original controller: one HTML Save queued a discovery job; repeated JSON toggles queued two. The controller now persists configuration without that enqueue. The explicit discovery action remains covered by its existing positive enqueue test. Both HTML and JSON settings paths, repeated toggles, retained Statements and RDF identity are checked.

```sh
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55448 \
  --db footlight_condenser_lifecycle_baseline_test -- \
  test/controllers/coordinated_resource_list_refresh_test.rb \
  test/controllers/websites_controller_test.rb --seed 20261207
```

Observed: **124 tests, 1,103 assertions, zero failures/errors/skips**. Raw red/green logs: `../runtime/lifecycle-save-red.log`, `../runtime/lifecycle-save-green.log`. This is an intentional operator-contract change required by task J2; no historical classification, pairing or fetch implementation changed.

Next: publish the Save-only correction and run the full baseline through the guarded runner. Continue policy-independent work while answers are pending. Commit and publish coherent milestones before expensive qualification. Inspect Git and logs before resuming an interrupted run; do not assume completion.

Current assessment: **NO-GO**. Passing controller/build checks do not qualify historical exclusion, a no-fetch guarantee, real-data parity or release readiness. GitHub Actions run [47903882283](https://github.com/culturecreates/footlight-condenser/actions/runs/47903882283) at the fetched head completed with `startup_failure` and zero jobs; its cause is not yet established. It provides no test-execution evidence.
