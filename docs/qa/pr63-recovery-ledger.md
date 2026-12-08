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
| Desktop/mobile browser measurements | Subsequently passed using registry-provided Chromium 158.0.1; see results below |
| Full Rails | Subsequently passed at published Save-only commit `b630b89`; see results below |
| Final-source CI, PdA saved-evidence acceptance | Not qualified |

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

### Published-source full regression and responsive verification

Save-only correction published as `b630b8906d6e702862abd990f732043afc9c5008`, tree `ea8d1140291af239b1851c67a1d1f2c2be99f419`. The worktree was advanced to this canonical commit before the full run; it had no working changes during execution.

```sh
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55448 \
  --db footlight_condenser_lifecycle_baseline_test -- --seed 20261207
```

Observed: **3,480 tests, 22,187 assertions, 0 failures, 0 errors, 1 skip**, exit 0, 242.489235 seconds. The only explicit existing skip is the extraction-drift sentinel in `test/services/dsl_contract_test.rb`; it remains unchanged. Log SHA-256: `ec40ea2a9fcc2c903468887a1afdd9fe0bf3253248050ada2717e4516617a605`. This qualifies that source, not subsequent lifecycle changes. No reduced selection was used.

The missing system browser and failed Playwright download were overcome by installing only a separate scratch test-browser package from the npm registry (`@sparticuz/chromium` 158.0.1). Captured New/Edit controller HTML and embedded compiled CSS passed at 1366×1000 and 390×844: desktop width 1160px/two columns, mobile width 346px/one column, no horizontal overflow, Advanced collapsed and fields present. HTTP(S) was blocked; scripts and external assets were removed. This proves responsive static layout, not the unimplemented interactive historical workflow. Captured application source is the stabilization code above; the Save-only update does not change GET rendering.

The browser exposed the actual annotation for [Actions run 47910791889](https://github.com/culturecreates/footlight-condenser/actions/runs/47910791889): `actions/checkout@v7` and `ruby/setup-ruby@v1` are disallowed because the repository permits only actions owned by `culturecreates`. The API independently reports zero jobs. No security/Actions policy was changed or bypassed. Approved action dependencies or an administrator policy decision are required for CI qualification.

Machine-readable checkpoint: `docs/qa/evidence/pr63-b630b89-stabilization.json`.

### Established-identity archival veto

Two new regressions reproduced the gap before the correction: direct archival accepted a shared identity's future Dates, and a pairing-OFF coordinated run reused an old receipt despite a sibling's selected future Dates. `HistoricalExclusion` now centralizes the selected-Date veto and rechecks under Website/Webpage/Statement locks before any receipt or archive write. Coordinated refresh turns those exclusions into visible holds before acquisition; a current receipt cannot suppress the affected page's ordinary job. The receipt is retained but expired. Backlog processing uses the same veto. No RDF or Statement values are rewritten, no counterpart is paired, and this change does not reopen an already archived page.

The focused run below passed **68 tests, 817 assertions, zero failures/errors/skips**. It includes pairing OFF/ON, reviewed/unreviewed future Dates, unparseable or failed reviewed Dates, warm receipts, preservation of persisted rows, and unrelated Event progress. Test setup was corrected to compare database-persisted timestamp precision and supply the ResourceList required for a valid pairing-enabled Website; no protection assertion was removed.

```sh
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55448 \
  --db footlight_condenser_lifecycle_baseline_test -- \
  test/services/resource_lists/historical_exclusion_test.rb \
  test/services/resource_lists/coordinated_refresh_test.rb \
  test/services/resource_lists/historical_backlog_sweep_test.rb --seed 20261207
```

Raw final focused log: `../runtime/lifecycle-identity-checkpoint-focused.log`. Full regression is required again after publishing this production-code checkpoint.

### Policy answers received

The user resolved the six questions after stabilization:

- Positive publisher marker plus successfully empty Dates may authorize reversible archival through explicit YAML, with identity/reviewed/future-Date safeguards. Extraction errors remain holds.
- Evidence freshness is configurable per policy, default **21 days**. Do not fetch solely to initialize historical cleanup; frozen QA requires its explicit observation reference time.
- Initialization may process stored pages without a verified inventory; membership is unknown and absence proves nothing.
- Automatically reopen only policy-created archives when fresh future evidence and identity/reviewed checks agree; conflicting/manual archives require review.
- Keep trusted Ruby Dates transformations. Enforce the no-fetch execution boundary rather than relying on the existing regex.
- Publisher markers are the default; Dates-only historical classification requires explicit YAML opt-in and the same safeguards.

Original inputs remain available and unchanged: dump SHA-256 `7d604e113e2124785d2304c9fa73445e6c5f0a97f6adf5abaacfca765dd63ba1`; cache CSV SHA-256 `93f50223a87bcaf6e1334e19e81fa9fb0b6c945eebd4fb73b192565de962bb71`, both matching the supplied manifest. PostgreSQL 17 can read the dump TOC: 27 table-data entries, including Websites/Webpages/Sources/Statements. This is input verification, not a restore or PdA acceptance replay.

Next: publish the identity checkpoint, then implement YAML and enforced saved-document evaluation using the accepted rules. The integration remains unqualified until the complete lifecycle and exact-source full/CI/QA gates pass.

### Declarative policy and isolation foundation

Identity correction published as `0037a93a37139a5aa29831468de01d16c5f52faf`, tree `c58b4f6747c671f94051190d2e0cf43d479556e8` (metadata-equivalent local commit `ace7aee`).

Added reusable YAML profiles/site mappings, strict loader/QA inheritance/fingerprints, a pure generic classifier, and extraction through the existing DSL runner in a Linux child with enforced no-network/no-exec filtering and closed inherited sockets. ffi was already installed transitively; it is now an explicit dependency. No replacement Ruby runtime or application environment was created.

`bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55448 --db footlight_condenser_lifecycle_baseline_test -- test/services/event_lifecycle --seed 20261207`: **15 tests / 90 assertions / zero failures/errors/skips**; `bundle check` passed. Raw logs: `../runtime/lifecycle-policy-core.log`, `../runtime/lifecycle-ffi-bundle-check.log`.

Evidence covers YAML errors, fingerprint changes/immutability, explicit QA inheritance, non-PdA EN/FR HTML through actual existing DSL extraction and classification, marker/empty/past/future/failure boundaries, indirect TCP attempts reaching no controlled listener, inherited-socket closure, exec refusal, deadlines and missing isolation. The parent retains normal transport capability. This qualifies the primitives only: consumers, complete provenance, independent operations, scheduling, UI, full-source and real-data qualification remain pending. See `docs/qa/event-lifecycle-policy.md`.

### Cached-probe integration checkpoint

Foundation published as `ff3a45cfcbfe5bb86f9448d628e210bd8910d9b4`, tree `a022ed305da84335e7061e336b1fa5dd7e33735f`. The remote's three #64 development-helper additions (`44f1cc1`, `29a068b`, `96f58e0`) were preserved; they were not imported into the running test environment or used to start services.

The production cached probe now loads explicit YAML, expands existing DSL in the parent, and runs Dates plus publisher observations inside the enforced child boundary. Evidence retains policy/DSL snapshots and digests, raw observations, original publisher time, classification reference/execution times, cache identity/content fingerprint, latest HTTP/attempt status and QA-private versus inherited provenance. Missing/stale/future/failed/redirected evidence holds without fallback fetching. HTTP 404 with retained HTML is not rewritten to HTTP 200. A private QA cache record is authoritative for that namespace and cannot silently fall back to shared evidence after failing validation.

`HistoricalExclusion.confirmed_past?` respects explicit classification/undated policy and Dates-only opt-in; it cannot reinterpret a YAML hold as permission to archive. Compatibility remains for explicitly supplied diagnostic probes used by existing QA tests.

```sh
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55448 \
  --db footlight_condenser_lifecycle_baseline_test -- test/services/event_lifecycle \
  test/services/resource_lists/cached_event_dates_probe_test.rb \
  test/services/resource_lists/historical_exclusion_test.rb --seed 20261207
```

Observed **30 tests / 185 assertions / zero failures/errors/skips** (`../runtime/lifecycle-cache-policy-integration.log`). This includes real indirect network denial through the production cached path, unknown publishers, frozen reference time, stale evidence, retained-404 distinction and YAML empty-Date/Date-only behavior. The live diagnostic marker path and backlog support check still need externalization; independent operations/UI and final-source full/CI/real-data gates remain pending. This is an early recoverable milestone, not completed acceptance.

### Generic consumers and warm-evidence safeguards

Cached integration published as `cff7ba8de8148ce2ed110251333474baa9d2e52c`, tree `f66395f2fa44b8676194c138cbc1c251ec41f1c6`.

The remaining generic diagnostic marker extraction and backlog support check now use YAML and the existing isolated DSL observation path. PdA seedurl/markup/publisher strings no longer occur in these generic historical services. The named `PlaceDesArtsRecipe` remains an unrelated ResourceList setup recipe, not a historical classifier.

Date evidence and exclusion receipts now validate the original publisher-observation age and the precise extraction implementation digest (relevant files, bundle lock, Ruby version and timezone). Receipt creation does not reset observation age. YAML changes invalidate captures for enabled historical policies without changing the configuration identity of disabled Websites. A retained last-good HTML document and the latest failed body have separate fingerprints/status; no failed HTTP response is relabeled 200.

Checkpoint command (same guarded DB/port and seed): `test/services/event_lifecycle`, cached/live Dates probe tests, historical exclusion/backlog and its job, coordinated refresh, dynamic discovery and discovery snapshot tests. **142 tests / 1,196 assertions / zero failures/errors/skips**, 30.528866 seconds; log `../runtime/lifecycle-yaml-consumers-checkpoint.log`.

Next implementation milestone: an independent saved-evidence dry-run/apply operation with immutable per-Event decisions, bounded durable progress and QA-safe inputs. It must not call ordinary discovery, queue Event refreshes, pair identities or publish ResourceList Statements. Final-source full/CI and PdA acceptance remain unqualified. An asynchronous question asks for an administrator-approved CI dependency route; organization policy has not been changed.

Current assessment: **NO-GO**. Passing stabilization/full regression checks do not establish a no-fetch guarantee, real-data parity or historical lifecycle acceptance. CI and the remaining P0 implementation are still blockers.


### Executor disconnection — journal foundation recovery

Latest fully source-bound published historical-consumer checkpoint: 47bd0b2b08cefe733d2acbb945bdd0648f1857d3, tree 0305b42638cbe8cfe38650a652f1986dc66ddd55; 142 focused tests / 1,196 assertions passed before subsequent journal work.

The user prioritizes real PdA acceptance and their PC workflow over CI. At their request, administrator approval of the existing Actions dependencies was requested from verified repository admin @saumier: https://github.com/culturecreates/footlight-condenser/pull/63#issuecomment-7496349469. This is supplemental; do not let it displace local real-data work.

Before the executor went offline, the new journal migration ran successfully ONLY on the task-created footlight_condenser_lifecycle_baseline_test database (PG 17 / port 55448). The guarded runner executed test/models/event_lifecycle_run_test.rb: **3 tests / 16 assertions / zero failures/errors/skips**, 0.223300 seconds. It checked DB uniqueness of active operations, immutable decision data, duplicate-delivery uniqueness and retention of URL/RDF/original Event ID after an explicitly deleted fixture Webpage.

**Recovery qualification boundary:** the executor disconnected before the journal checkpoint was committed locally or its source hashes were collected. The migration, models and test in this recovery commit were reconstructed from the applied patches; the minimal schema additions were reconstructed from the observed generated schema diff and the remote predecessor. This published reconstruction has NOT been executed. Do not attribute the pre-disconnect result to this new commit without source verification and a focused rerun. The last attempted schema-normalization/guard-metadata command failed during exec-server recovery; do not assume it completed.

The schema reconstruction preserves all previous tables, extension namespaces and index expressions. It adds only the two generated tables/FKs and migration version. The migration creates journal tables/constraints; it does not update/delete existing Events, Statements or RDF identities. Decision rows retain original IDs/URLs/identities if a Webpage is explicitly removed; routine historical work never deletes it.

Resume:

1. Inspect actual Git/worktree and compare reconstructed files before modifying anything. Preserve all committed and uncommitted work, including the #64 helpers.
2. Verify the exact local isolated test DB, migration version/tables, schema content and guard metadata. Reconcile only the task-created test database; never reset an existing application/QA database or the uploaded dump.
3. Verify/rerun the 3 journal model tests at the reconstructed source. Do not repeat earlier completed campaigns unless relevant source/configuration changed.
4. Implement the independent saved-evidence dry-run/apply operation and UI/progress. The current journal is a foundation, not a functioning new execution action.
5. Prioritize the real PdA fixture. Original uploaded dump/cache checksums still matched before disconnect. Earlier private evidence is under ../footlight-condenser-acceptance/tmp/bilingual-acceptance*; it is historical evidence, not current passing acceptance. The original snapshot records 975 PdA Event pages, 202 publishable identities, two ResourceLists and 82 Sources. The run3 discovery recorded 963 candidates and 705 marker candidates. Recompute rather than assume those classifications.
6. Private CSV has 1,349 PdA rows (1,345 latest HTTP 200; four latest 404 with retained HTML); original successful observations span 2025-06-22 through 2026-11-23. The remaining 108 rows are Cogeco. Do not manufacture freshness or treat cache absence as empty Dates.
7. Keep every PdA Event in initial baseline preparation. No historical omission/reduced dataset or real PdA dry-run/apply has been performed in this session.

Still required: independent operation/job and immutable progress, reviewed/conflicting-future reclassification/reversal, QA evidence provisioning, correct scheduled guards/order/recovery, operator action/readiness/Health, full final-source Rails/build tests, real saved-evidence PdA assessment and idempotency/RDF/Statement comparisons. In particular, assess future Dates in current independent counterpart evidence as well as selected Statements when pairing is OFF. Preserve ordinary acquisition and publishing contracts.

Current status: **NO-GO / unfinished**. No real publisher request, publication, deployment, merge or original-dataset modification was performed.

### Recovery synchronized to a8827f1; Wringer migration evidence

Fetched and synchronized to `a8827f1e4e0d51287e96719ab6504a7acaaa8ddf`, preserving the newer wui/tmux commits. Recovered uncommitted files were backed up under `../runtime/lifecycle-recovered-source-vd3veg4z` before reconciliation. Models/migration/test matched the reconstructed files; the Website difference was only its trailing newline and the local schema differed by unrelated PostgreSQL deparser/extension formatting. The canonical committed schema was restored. Only the task-created PG17 cluster on 55448 was restarted; its test DB already had migration 20261207210000 and both journal tables. The schema guard reports READY. The earlier interrupted journal rerun had no test summary and was not accepted as completed.

New required migration contract: a missing Distillator record falls back to an explicitly configured, **read-only** Wringer cache lookup. This is a generic `Distillator::CachedDocumentResolver` plus `ReadOnlyWringerCache`, not a PdA branch. QA-private/shared priority, normalized/legacy key lookup, authentic HTTP/time/content/URL/provider provenance, no writes and no Wringer HTTP endpoint are preserved. The cached historical probe now consumes this layer; its implementation fingerprint includes the resolver/adapter. There is no implicit connection to a default database or cache-population fallback.

The user supplied a real-PC finding: all 569 historical candidates exist in Wringer, 568 on the normalized key and one on the legacy encoded-œ key, HTTP 200 within the 21-day window. Local names: Condenser footlight_condenser_dansedanse_qa, Wringer work footlight_wringer_staging_work, immutable evidence footlight_wringer_staging_snapshot, port 5433, original Website 114 / QA 588. Port 5433 is unavailable in this executor; this finding has **not** been re-executed here. Keep the original/baseline unchanged. Cache availability alone must not archive any candidate.

The resolver's focused tests first exposed fixture configuration and timestamp-precision errors; these were corrected using the actual guarded connection and persisted microsecond precision. The resulting focused run passed 26 tests / 133 assertions with no failures/errors/skips, including the recovered journal models, real PostgreSQL read-only enforcement, legacy key, ambiguity/miss/disabled/routing guards, QA isolation and actual cached Dates/marker extraction. The expanded checkpoint (adding the complete lifecycle policy/isolation core and document fingerprints) passed **42 tests / 228 assertions / zero failures/errors/skips**, 5.496265 seconds. Raw log: `../runtime/lifecycle-readonly-wringer-checkpoint.log`.

Command: `bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55448 --db footlight_condenser_lifecycle_baseline_test -- test/models/event_lifecycle_run_test.rb test/services/event_lifecycle test/services/distillator/cached_document_resolver_test.rb test/services/distillator/read_only_wringer_cache_test.rb test/services/resource_lists/cached_event_dates_probe_test.rb --seed 20261207`.

Next: commit/push this coherent resolver milestone; implement the independent saved-evidence dry-run/apply workflow and a PC acceptance entry point for QA 588. Prioritize the actual PdA testcase over CI. Full final-source regression, real 569-document extraction, identity/reviewed-Statement comparisons and lifecycle recovery are still required. See `docs/qa/wringer-read-only-evidence.md` for the separate read-only connection settings.

### Independent saved-page assessment checkpoint

Resolver milestone published as `4ad2d5cc9de85efcd194339e9b1375ebc2736f96`, tree `358ab2f0916bdf2f905eb0d4ed96dc655fec0a66`. The next checkpoint adds a shared saved-evidence Assessment and streaming dry-run Audit, plus a QA-only CLI. Established counterparts are independently extracted even with pairing OFF; divergent/missing counterpart evidence, pending ownership, duplicate URL identities and reviewed-Date disagreement hold only affected Events. No database mutations or job scheduling occur in this assessment. ResourceList membership remains unknown without a verified inventory.

Focused verification through the guarded runner on PG17/55448, `footlight_condenser_lifecycle_baseline_test`: lifecycle core + both cache resolver/reader files + cached probe + journal model tests, seed 20261207. **48 tests / 271 assertions / zero failures/errors/skips**, 6.391035 seconds; `../runtime/lifecycle-saved-audit-checkpoint.log`. Initial test attempts exposed test-adapter and fixture-scope mistakes, corrected without weakening application safeguards. The mixed-population test verifies zero Webpage/Statement/cache/receipt/journal/job changes, independent progression, empty-versus-failed extraction and exact candidate scoping.

Recovery next: commit/push this service checkpoint before subprocess experiments. Independently exercise the CLI's read-only transaction and artifact output, then implement bounded durable apply/reversal and UI/scheduled integration. The CLI is present but its subprocess integration has not yet run. The exact local-PC 569 cohort remains unexecuted here; current port5433 is unreachable. No automatic archival, live discovery, merge, deployment or publication occurred.

### CLI independently exercised

Assessment checkpoint published as `8af8512810f8a41cdf043e7fcc62995af42b4e58`, tree `261b6e8d60cb89d37474d9f53e588ee9f9ac6a1c`, before experiments. The separate-process CLI now also verifies PostgreSQL reports its transaction read-only. `test/integration/saved_event_lifecycle_cli_test.rb` ran through the same guarded test DB, seed 20261207: **2 tests / 18 assertions / zero failures/errors/skips**, 10.142684 seconds, `../runtime/lifecycle-cli-independent.log`. Actual Rails child processes produced CSV/JSONL/summary with source fingerprints and private permissions, left Website/Webpage/Statements/cache unchanged, and rejected an injected SQL UPDATE with ReadOnlySqlTransaction while preserving INCOMPLETE evidence. Only explicitly created disposable fixtures were cleaned up. No private snapshot or local-PC DB was changed.

Next: independent durable application/reversal, recovery and operator integration. The dry-run is runnable on the local QA copy using the documented command; no real 569-document classification has yet been observed in this executor. Final-source full Rails and real-data application/RDF/Statement parity remain pending.

### Durable apply/reversal service checkpoint

CLI checkpoint published as `f78ef112d92245574c5d5c06d2357f9dc20b5c99`, tree `fff5428e6dae075c33274aa46922861225a9040e`.

`EventLifecycle::StoredPageOperation` now snapshots the stored URL/identity population and exact Dates/policy/implementation configuration, journals bounded batches transactionally, and stales changed configuration. It uses the same Assessment as dry-run. A batch interruption rolls back both archival and decisions; duplicate or premature deliveries cannot reapply a batch. Missing/changed ownership holds the affected input without inventing a replacement identity. Apply is explicitly enabled and uses current time; frozen reference times are dry-run only. Ordinary ResourceList discovery is not invoked.

Application changes only archive_date/updated_at and internal policy receipts/evidence, preserving selected Statements and RDF identities. Already-archived pages are not adopted. Fresh verified future evidence can reopen only an intact journal-owned archive with its matching receipt; touched/manual/conflicting archives require review. Prior archive state and proof remain immutable in the journal. Reopening records independent future-Date evidence so legacy historical paths also veto re-exclusion before selected Statements finish refreshing. Historical configuration can now be saved with no ResourceList when no pairing/traversal/language-selection behavior requires one.

Guarded command: lifecycle services, cache resolver/reader, cached probe, HistoricalExclusion, journal model, Website model and CLI integration, seed20261207 on the same PG17/55448 test DB. **69 tests / 428 assertions / zero failures/errors/skips**, 16.632215 seconds, `../runtime/lifecycle-application-checkpoint.log`. An initial operation test compared pre-persistence nanoseconds with PostgreSQL microseconds; the fixture now snapshots persisted state. Regression coverage includes actual isolated DSL extraction, apply/dry-run/idempotency, reversal/manual archive protection, changed DSL/ownership, atomic interruption/retry and bounded continuation.

Recovery next: commit/push before adding delivery/actions. Job delivery, operator UI, scheduled pre-fetch guards, final-source full regression and real PdA acceptance remain unfinished. No production/staging or original dump modifications, live discovery, merge, deployment or publication occurred.

### Second executor outage — source milestones preserved

Last validated application source: `8b7b244e71c9fcb833af6326bbe5530ef42f6bc6`, tree `cd1131a653c09334a3d95b7831dccdb3d63ae572`. Its guarded checkpoint passed **69 tests / 428 assertions / zero failures/errors/skips**. The real CLI subprocess tests are included in that run. This is focused qualification, not a final full-suite or real-PdA result.

After that push, delivery, readiness and existing Website actions/progress/export integration were added locally. Their first focused attempt ran **6 tests / 59 assertions / one failure / one error / zero skips**. All delivery job tests passed; controller assertions used button selectors where Rails emitted submit inputs and expected rendered404 where test mode re-raised RecordNotFound. The test assertions and stale-delivery exception handling were corrected. The expanded rerun was launched, but the executor disconnected and reported offline before its result could be collected. **Its outcome is UNKNOWN.** No passing result is claimed.

Recovery-only artifact: `docs/qa/recovery/pr63-pending-delivery-actions-20261208.json` (Git blob `18bdc3f6ced71294967c26b144f5db2a076f4637`). It preserves six proposed new files and six exact-context replacements for four existing files, reconstructed from successful patch calls. It is deliberately data, not active application source. It has NOT been byte-compared with the disconnected worktree or runtime-validated after reconstruction. Inspect/compare rather than blindly overwrite recovered or concurrent changes.

Resume:
1. Inspect current remote/local Git and preserve all newer helpers/source. The local source commit before outage was metadata-equivalent `5982fce`; remote canonical source is `8b7b244e71c9fcb833af6326bbe5530ef42f6bc6`.
2. Inspect `../runtime/lifecycle-delivery-actions-checkpoint.log` for actual completion. Do not infer success from launch or rely on the earlier six-test attempt. Reconcile recovered files with the recovery artifact and validate the final source.
3. Reuse the existing Ruby3.4/PG17 environment and guarded disposable DB on127.0.0.1:55448, `footlight_condenser_lifecycle_baseline_test`, schema20261207210000. Verify the server, migration and guard; do not reset existing databases.
4. Validate delivery/actions/Website controller/Health tests, then commit/push actual source before long experiments. Remove the recovery-only artifact once verified source replaces it. No finished cleanup campaign needs repeating unless source/configuration changed.
5. Still implement/verify scheduled pre-fetch protection and maintenance, Health/readiness integration, final full Rails/JS/assets, and actual PdA dry-run/apply/idempotency/reversal with RDF and reviewed-Statement comparisons. The user-PC569 cohort is not reachable here (port5433); do not substitute older uploads silently.
6. The documented QA-only CLI can perform a saved-document dry-run on copy588. It is not an apply action and does not authorize automatic archival of the569 candidates. Do not use Wringer HTTP or live discovery to fill evidence gaps.

The task remains **NO-GO / unfinished**. No main/staging branch changes, merge, deployment, publication, publisher reads or production/staging writes occurred. CI remains supplemental; the latest interruption is an executor failure, not an observed test regression.

### Delivery/actions recovered and validated

The executor returned. Fetched canonical recovery checkpoint `97241d4bc90d9ac570b5925c9efc6f306042b6cc`, preserving all concurrent helpers and the local pending work. All six new files and all four modified files matched the recovery-data reconstruction exactly. The interrupted log contained only the runner header, so it was not accepted as completed. The existing task-owned PG17 cluster was restarted on55448 without a reset; the same schema/guard passed.

Actual rerun: `bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55448 --db footlight_condenser_lifecycle_baseline_test -- test/jobs/stored_event_lifecycle_job_test.rb test/controllers/event_lifecycle_actions_test.rb test/controllers/websites_controller_test.rb test/services/health --seed 20261207`. **163 tests / 1,249 assertions / zero failures/errors/skips**, 17.044559 seconds; `../runtime/lifecycle-delivery-actions-recovered.log`.

The pending delivery/readiness/Website integration is now actual source, including distinct dry-run/apply, progress, resumable queue failures and scoped private JSON/CSV. GET and Save do not execute; explicit POST is required. Reservation/duplicate-delivery/interruption tests and Website-scoping checks passed. The recovery-only artifact is removed after exact comparison; its original blob/commit remain in history. This qualification does not cover real PdA data, scheduled pre-fetch protection or the final full suite.

Next: commit/push this milestone immediately. Continue scheduled guarding and Health readiness/progress, then final-source full regression and real-data acceptance where evidence is available. Original dumps and local-PC databases remain untouched.

### Pre-fetch guard, tracked maintenance and Health checkpoint

Delivery/actions published as `5f3425e0fd6590ed16fee8ed9f3b612d0af24ece`, tree `619890b6f728f8e107ae86d41e1ce8b03bebfdf5`.

Active Event jobs now assess saved evidence at execution before the fetch/removal pipeline. Confirmed past pages are journaled/archived via the shared operation; missing/failed/uncertain evidence continues through ordinary acquisition. An independently future established counterpart vetoes the queued FR page even with pairing OFF. Already archived pages keep the execution-time skip.

Scheduled refresh roots queue a bounded saved-page maintenance operation as tracked completion-aware work, including every delayed child batch. It does not fetch. Delivery reserves the refresh task atomically with its token so a crash before broker publication cannot permit export. Explicit resume reuses a lost tracked task. A committed parent remains successful when its reserved child cannot enqueue; that pending child still prevents export and can be resumed. Changed DSL stales maintenance and blocks the tracked cycle. Sites with no ResourceLists can run stored-page maintenance without fabricating an inventory or queuing discovery. Unconfigured policy/isolation/Dates readiness and interrupted/inconclusive operations appear as site operational issues; Event five-dimensional findings remain separate.

Focused command: guarded runner, same DB/PG, `test/jobs/event_lifecycle_refresh_guard_test.rb test/jobs/event_lifecycle_scheduling_test.rb test/jobs/stored_event_lifecycle_job_test.rb test/services/event_lifecycle test/services/health/assessment_test.rb test/services/resource_lists/cached_event_dates_probe_test.rb --seed 20261207`. **85 tests / 489 assertions / zero failures/errors/skips**, 14.942232 seconds. Log `../runtime/lifecycle-scheduled-guard-checkpoint.log`, SHA256 `15ed29380450e547dd11c2a967d22a6833f6296433dfb15a5140588966a2b12a`. The initial scheduling fixture inherited Sidekiq rather than the test adapter; new scheduling/guard fixtures now explicitly select and restore the test adapter. No existing Redis service or queue was modified.

Next: publish before full regression. Final-source full Rails, JS/assets and real PdA acceptance remain pending. **Additional inspection gap:** legacy coordinated/backlog recovery still uses historical receipt-based revival rather than the independent operation's journal-ownership contract. Its provenance preservation, reviewed/future-counterpart checks and recovery behavior need explicit integration review/tests before GO; passing the new operation tests alone does not qualify those older paths. No code or expected results for that legacy recovery have been weakened or silently replaced.

### Full regression completed on published source 6e9c9e9

Published checkpoint `6e9c9e9c1b7f4c6cb306c7b4b47e6286ee7c3299`, tree `d42dcea78c25621a6ce48e404ff1505643508cfc`, was fetched and the metadata-equivalent local commit advanced to it. The worktree remained clean throughout Rails/JavaScript/assets execution. No application source changed during the runs.

`bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55448 --db footlight_condenser_lifecycle_baseline_test -- --seed 20261207`: **3,550 tests / 22,725 assertions / zero failures/errors / one skip**, exit0, 258.487351 seconds. The unconditional extraction-drift sentinel remains unchanged at `test/services/dsl_contract_test.rb:135`. Rails log SHA256: `99457fd5704185b672e8abf59f2ff54248bc11f81c8a0085278b3c990cd86683`.

`node --test test/javascript/*.mjs`: **42 passed / zero failures/skips**, exit0. SHA256 `3f912774e9a57eeabcc6c2f3f3948ef527c93bf5428744baa23c82f8346ab4aa`.

`RAILS_ENV=test CONDENSER_LOCAL_TEST_DB=footlight_condenser_lifecycle_baseline_test PGHOST=127.0.0.1 PGPORT=55448 PGUSER=<current OS user> DISABLE_SPRING=1 bundle exec rails assets:precompile`: **passed**, exit0; SHA256 `4dda9105b942adb278dbc7ee247c09e0faa99cc4d28e277a01d90f21ca0808ff`. Ruby3.4.12, Rails8.0.2, PG17.12, Node26.14.0, Yarn1.22.22. `bash -n script/footlight-dev-shell.sh` also passed; actual local tmux/Redis behavior on the user's PC was not exercised.

Machine-readable source-bound evidence: `docs/qa/evidence/pr63-6e9c9e9-regression.json`. Raw logs remain under `../runtime/lifecycle-6e9c9e9-*`; the source manifest is `../runtime/lifecycle-6e9c9e9-full-source.txt`. The following commit records documentation/evidence only and does not require repeating unchanged campaigns.

**Assessment: regression PASS (one existing skip), release NO-GO.** The exact real-PC569 cohort, actual RDF/Statement parity and legacy coordinated/backlog revival remain unqualified. The original uploaded dump/cache and PC databases were not changed. No merge, deployment, publication or live publisher discovery occurred.

Recovery next: inspect latest Git and preserve concurrent commits; do not rerun this completed suite unless relevant source/configuration changes. Resolve the older receipt-based recovery/provenance integration with focused preservation tests, then run the actual QA588 case using immutable Wringer evidence and explicit candidate IDs. This executor cannot connect to the user's port5433 databases. Keep all holds and unavailable observations visible; never treat cache availability or a passing synthetic suite as approval to archive the569 candidates.
