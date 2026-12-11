# Environment readiness assessment — December 10, 2026

Assessment only. No feature implementation, test weakening, merge, deployment, live mail, paid Google call or production/staging write. Source assessed: PR70 `30acf2c11297627c10f16130e040f83d3f1743eb`, stacked on PR67 `c868864d8a433c5f3b8c85d11adb450f3cee2090`. Runtime timestamps use UTC; this report date uses America/Toronto. Applicable AGENTS.md read in both historical and new checkouts.

## Decision

**Ready for autonomous fixture-driven development and isolated acceptance preparation. Not yet ready to promise complete current-PdA, real-worker or live-provider acceptance.** Main blockers: persistent disk nearly full; Redis absent; current PC QA588/569 evidence unavailable; older PdA schema needs a reviewed migration rehearsal. A realistic environment is feasible: current Rails checkout + fresh test DB + recovered read-only real-data cluster + disposable PdA clone + headless browser. This has now been built in part, not merely proposed.

## Capability matrix

| Capability | Classification | Observed evidence / limit |
| --- | --- | --- |
| Linux execution | Verified | Debian13 x86_64, kernel6.18.64; CPU affinity9 logical CPUs. lscpu/cgroup topology unavailable, so hardware/quota not inferred. |
| RAM | Verified | 9.7GiB reported, initially9.2GiB available; no swap. |
| Persistent disk | Blocked for large additional restores | 20GB volume,235MB initially free, about170MB after assessment. Existing evidence was preserved, not deleted to make space. |
| Temporary RAM workspace | Verified | /tmp tmpfs4.9GiB; after clone/browser about1.2GiB free. Volatile across environment loss. |
| Ruby/Rails/Bundler | Verified | Ruby3.4.12, Rails8.0.2, Bundler2.6.9; bundle check satisfied on historical and PR70 checkouts. |
| Node/Yarn | Verified | Node26.14.0, Yarn1.22.22; existing node_modules shared by symlink; yarn build passed. |
| PostgreSQL | Verified | PG17.12; existing task-owned cluster restarted on55448, new test DB created, schema loaded and guarded runner passed. |
| Redis / real Sidekiq worker | Blocked currently | No redis-server/redis-cli found. Isolated package download attempt could not resolve packages in current apt index. Sidekiq gem installed; actual worker/broker execution not qualified. Test adapter execution is verified. No existing Redis queues touched. |
| Rails HTTP server | Verified | Puma7.2.3 booted in test environment on127.0.0.1:3191; GET /websites returned200 and81,600 bytes; stopped after check. |
| Browser automation | Verified, limited scope | Bundled Chromium via CDP passed four saved-HTML desktop/mobile checks with HTTP(S) blocked. System chromium wrapper broken; initial --dump-dom timed out. This proves usable CDP automation, not PR70 visual acceptance. |
| Cypress | Available but untested / can be constructed | No Cypress execution or installation verified. CDP is the tested equivalent; no need to require Cypress for Rails UI scenarios. |
| Full regression | Verified historically; current full available but untested | Prior source6e9c9e9 ran3,550 Rails tests/22,725 assertions,0failures/errors,1skip. This mission ran representative PR70 tests, not a new full PR70 suite. |
| Git fetch/branch/commit | Verified | Both PR refs fetched; assessment worktree/branch created without moving existing feature heads. Report committed separately. |
| Git push | Available through GitHub connector | CLI fetch works; CLI authenticated push not newly tested. Earlier connector pushes succeeded. This report publication result must be checked before claiming a fresh push. |

## Repository inventory and preservation

| Worktree | Branch / SHA prefix | Initial state |
| --- | --- | --- |
| condenser-historical | integration/pda-historical-lifecycle-20261206 / f009d96 | Clean, preserved |
| footlight-condenser-pr31-frozen | detached / b47f884 | Clean frozen source |
| footlight-condenser-acceptance | feat/resource-list-shortcuts-reconciled-20261130 / b47f884 | 13 dirty/untracked entries, preserved |
| footlight-condenser | integration/resource-list-discovery-pairing / abaad7b | Clean |
| footlight-condenser-pacing | feat/adaptive-fetch-pacing /3425bd8 | Clean |
| condenser-incremental | feat/incremental-regression-staging-20261205 /f06b8f0 | Two untracked Python cache directories, preserved |
| condenser-inc-head | qa/incremental-candidate-20261205 /94e9b4b | Two untracked Python cache directories, preserved |
| condenser-inc-base | qa/incremental-baseline-20261205 /eda0fce | Clean |
| condenser-inc-reference | qa/incremental-reference-20261205 /2f75a25 | Clean |
| assessment-pr70 | assessment/environment-readiness-20261210 /30acf2c | Created for this assessment; application code unchanged |

The acceptance checkout contains uncommitted EventsController/Resource/FetchReplay/JSON-LD/effective-selection and acceptance-harness work. Do not discard or adopt it silently. Numerous prior test logs, frozen RDF, scripts and the PR63 recovery ledger remain in runtime/ and Git. master/footlight-condenser also exists as an additional source copy; not treated as a newly verified independent branch.

PR67 is stacked on PR66's ui/explain-website-status-scopes-20261209 (`b22373e` base). PR70 contains PR67 ancestry, verified by merge-base, and adds backlog/candidate search for Footlight/Artsdata/Wikidata. Creation, explicit linking/undo and Google enrichment are planned increments, not implemented capabilities implied by passing search tests.

Console source is accessible from culturecreates/footlight-console (remote HEAD f5e50a744125df119334db123c420a0b8dd36d08). Its linker controller/helper/views, Google v1 fixture and tests were located remotely. The helper's places.googleapis.com/v1/places URL and normalization code were inspected. Console is not installed or runtime-tested here; it is a reference source, not an established executable dependency.

## Databases and immutable evidence

A recovered PG17 data directory runtime/pgpacingdata (3.3GB) was **copied** to /tmp/footlight-assessment-pgclone. The original was not started or modified. Recovery ran only on the temporary copy, port55449, default_transaction_read_only=on; every inspected DB reported read-only. A new footlight_condenser_assessment_pda_work was successfully cloned from pr31_original in that temporary server; it still defaults read-only and contains1,056 PdA pages. Only the administrative CREATE DATABASE used a writable session. No baseline application row was changed.

| Recovered DB | Size bytes | Maximum migration |
| --- | ---: | --- |
| footlight_condenser_acceptance_pr31_original | 279986703 | 20261125000300 |
| footlight_condenser_acceptance_pr31_work | 281141775 | 20261130100000 |
| footlight_condenser_acceptance_proof1_original | 279986703 | 20261125000300 |
| footlight_condenser_acceptance_proof1_work | 280732175 | 20261125000300 |
| footlight_condenser_acceptance_proof2_original | 279986703 | 20261125000300 |
| footlight_condenser_acceptance_proof2_work | 280732175 | 20261125000300 |
| footlight_condenser_acceptance_proof3_original | 279986703 | 20261125000300 |
| footlight_condenser_acceptance_proof3_work | 284303887 | 20261130100000 |
| footlight_condenser_pacing_test | 17236495 | 20261201010000 |
| footlight_condenser_pr31_test | 14270991 | 20261130100000 |
| footlight_wringer_acceptance_proof1 | 61800975 | — |
| footlight_wringer_acceptance_proof2 | 61800975 | — |
| footlight_wringer_acceptance_proof3 | 61800975 | — |
| postgres | 7837363 | — |

The machine-readable companion includes table and per-site populations for every inspected database. Original Condenser snapshot:70 Websites,8,536 Webpages,4,007 Sources,208,931 Statements,2,744 Distillator cache records. PdA114:1,056 pages including975 Events,2 ResourceLists,21 Places,16 People;82 Sources;37,740 Statements,3,597 manual individually selected. Cogeco140:119 pages including97 Events,3 ResourceLists,2 Places;87 Sources;3,760 Statements,1,774 manual individually selected. Reviewed-selected is an operational flag count, not proof every value is correct. These originals are French-only; no complete bilingual population is claimed. Old acceptance work copies/private snapshots preserve additional pairing/discovery evidence, but require provenance-aware replay. Existing migrated work DBs have zero persisted ResourceList exclusion rows; older705 classifications/17 holds are not inferred from those empty tables.

Fresh assessment test DB on55448: footlight_condenser_lifecycle_assessment_test, migration20261210031500; after fixture tests7 Websites,28 Webpages,36 Sources,38 Statements. Existing footlight_condenser_lifecycle_baseline_test remains untouched by schema resets. Other preserved PG17 directories: pgdata, pgtestdata, pgincremental20261205, pgincremental-recovery20261205. Their catalogues were not started/inventoried in this mission; do not confuse directory availability with verified DB contents.

Original dump condenser-staging.dump:116,379,288 bytes, SHA2567d604e113e2124785d2304c9fa73445e6c5f0a97f6adf5abaacfca765dd63ba1. PG17.12 pg_restore --list succeeds; archive created2026-11-30 from database footlight_condenser_staging_snapshot,287 TOC entries. The user-described November26 snapshot date is distinct from archive creation time; underlying data freshness is not inferred from either alone. A fresh full archive restore was not repeated.

Wringer CSV gzip:29,033,236 bytes, SHA25693f50223a87bcaf6e1334e19e81fa9fb0b6c945eebd4fb73b192565de962bb71;1,457 records. PdA1,349 HTML documents:1,345 latest200,4 latest404 with retained HTML. Cogeco108 records,71 HTML documents:45 latest200,63 latest404. Retained HTML is not relabeled successful. Three recovered acceptance_cache tables each contain1,457 records (~61.8MB database). This is a cache export, not a runnable Wringer database.

Frozen Artsdata JSON-LD files remain available: PdA1,012,267 bytes (SHA256ddf59b0c16f36cf2eedaee689a3ae3027eb67070ea3f82f5cc7ce357773332e4), Cogeco455,928 bytes (SHA25672addc63da0ee860f7c27eeef299089e4f54828a02c61d62bfa692d4f9dcb3ea). Checksums reverified; full graph parity was not rerun. These are the previously supplied218/98 root baselines, not regenerated expectations.

The PC's PostgreSQL5433 databases and QA588/569 current cohort are not part of this recovered snapshot. No direct PC access is established. Current immutable Wringer baseline, candidate IDs and authentic timestamps are still required to qualify that exact cohort.

## Executed tests and setup corrections

Commands from assessment-pr70, with runtime/ruby/bin, runtime/pg/usr/lib/postgresql/17/bin and runtime/lifecycle-node/node_modules/{node/bin,.bin} on PATH; PG libraries on LD_LIBRARY_PATH. Test database and transport always explicit.

```sh
bundle check
yarn build
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55448 \
 --db footlight_condenser_lifecycle_assessment_test -- \
 test/models/website_test.rb test/services/dsl_contract_test.rb \
 test/services/statements/effective_selection_test.rb \
 test/services/resource_lists/pairing_comparison_test.rb test/services/health \
 test/services/monitoring/recorder_test.rb test/controllers/health_controller_test.rb \
 test/controllers/entity_linking_controller_test.rb test/services/entity_linking --seed 20261210
```

**243 tests /1,399 assertions /0 failures /0 errors /1 skip,23.720770s, exit0.** Covers model/service, DSL, effective Statements, pairing, Health, monitoring, controllers, native entity backlog/search and mocked provider boundaries. The existing DSL extraction-drift sentinel remains skipped. A detached checkout was first refused by the guard; an explicit assessment branch fixed setup. The first actual run had243 tests/979 assertions/48 missing-asset errors/1skip. Sharing installed node_modules and running yarn build resolved them; no source or assertions changed.

Additional same guarded command with test/services/distillator/export_invariance_test.rb and test/services/wringer_client_test.rb: **5 tests /24 assertions /0 failures/errors/skips,1.434504s, exit0**. Fixture-based export invariance and Wringer client execution; not live publication.

`node --test test/javascript/*.mjs`: **63 passed,0 failures/skips,0.284847s**. Counts from separate runs are not a comprehensive-suite total. Logs and SHA256 values are recorded in the JSON companion. Source and generated assets remain distinct; no feature tests were modified.

## External services and realistic integration

| Service | Classification | What is established |
| --- | --- | --- |
| Wringer | Verified fixture/cache testing; live unavailable | CSV, recovered cache tables, client tests. Local3009 HEAD unavailable. No /websites/wring call. Can build a read-only replay adapter; full Wringer app/runtime not installed. |
| Artsdata reconciliation | Verified reachability and mocked tests | HEAD https://recon.artsdata.ca returned200. No real reconciliation query/identity acceptance exercised. |
| Wikidata reconciliation | Verified mocked testing; live blocked in probe | HEAD endpoint raised URLError; no assumption of universal outage. Candidate tests simulate responses/errors. |
| Google Places | Available but untested | Console v1 code/fixture located. No key inspection, live API or paid request. Console runtime/creation acceptance requires separate setup. |
| Artsdata export validation | Verified fixture-based | Export invariance tests and frozen RDF available; no GraphDB, SHACL server or publication invoked. Full frozen graph comparison can be constructed. |
| Email | Verified local simulation | ActionMailer forced :test; one message delivered to memory using .invalid addresses. No SMTP call, real recipient or remote delivery. |
| Jobs/monitoring | Verified test adapter; real worker blocked | Existing scheduled-job and monitoring fixtures usable; Redis needed for actual Sidekiq throughput/restart/queue acceptance. |

Puma boot/UI HTTP, saved evidence inspection, controlled fixtures and local before/after SQL/RDF assertions are executable. A disposable real-PdA clone is verified, but migrating that old schema to PR70 and preserving baseline signatures remains a next mission gate, not an already passed acceptance. Native entity create/link/enrich cannot be presented as existing implemented behavior; introduce those goals only after source/policy review. No automatic job processors should be started against restored snapshots until schedules/monitoring and outbound effects are explicitly isolated.

## Reproduction and recovery

1. Inspect Git status and AGENTS.md first; preserve the dirty acceptance checkout and all newer commits. Fetch PR67/70 and use the dedicated assessment branch/worktree, not staging/main.
2. Reuse installed runtime paths above; bundle check. Generate fresh assets before controller tests. No package/runtime rebuild was needed.
3. Start only task-owned runtime/pglifecycle20261207 on loopback55448 with pg_stat_statements; create a uniquely named empty *_test database, load the chosen branch schema, initialize the guard metadata. runtime/initialize-lifecycle-db.sh demonstrates the exact existing commands; it refuses a name outside its isolated prefix. Never apply --reset to an existing application/QA DB.
4. Use the guarded command above. For fresh branch schemas use a new DB rather than changing the old test DB. Test DB schema load is verified; real-data upgrade is not.
5. For preserved real data, copy the offline PG17 directory into ample temporary storage first; start only that copy with default_transaction_read_only=on on a distinct port. CREATE DATABASE ... TEMPLATE succeeded for the disposable PdA work copy. Original directories remain untouched. The temporary copy is volatile; reconstruct from originals after loss.
6. Start Puma against the explicit disposable test DB, test loopback HTTP, then stop it. CDP browser checks use the bundled executable in /tmp; do not rely on the broken system wrapper. Do not point Sidekiq at default Redis or enable real SMTP.

There is no verified guaranteed multi-hour runtime or persistence SLA. Tool calls can yield while processes continue; environments have repeatedly disconnected. I can iteratively implement/test/diagnose, run the full suite, compare fingerprints and retain reports/checkpoints in Git. Commit and push before expensive experiments, save source/configuration/commands and incremental results, then inspect logs after reconnect instead of assuming completion. Temporary DB/browser copies must be rebuilt after loss. Current disk capacity is insufficient for unrestricted persistent full-stack installation or additional full snapshots; provide storage or review disposable build cleanup, without deleting evidence blindly.

## Recommended next validation strategy

Define ten measurable gates: (1) migrate a fresh real-PdA clone with before/after signatures; (2) reconcile exact candidate/cache and bilingual evidence populations; (3) prove effective/manual Statement selection; (4) verify read-only backlog/search and geographic ambiguity; (5) qualify provider adapters against fixtures then approved live contracts; (6) test Google creation failure/duplicate boundaries if implemented; (7) test explicit linking/undo/idempotency; (8) refresh eligible Statements with reviewed and bilingual identity preservation; (9) simulate monitoring/email then qualify isolated Redis workers; (10) full Rails/JS plus browser and frozen RDF parity. Missing evidence must remain INCONCLUSIVE. A previous green source fingerprint is not proof for a changed implementation.

Human intervention is needed for new/current private snapshots or access to the PC cohort, approved credentials/quotas for live Google, SMTP or deployment-like endpoints, and storage allocation/approval for consequential cleanup. Existing authorization permits safe local setup and tests; no repeated permission is needed for that. No release or production-readiness claim is made by this assessment.
