# PR #31 — autonomous bilingual ResourceList migration acceptance

**Status:** EXECUTION BRIEF (not proof of acceptance).  
**Repository:** [culturecreates/footlight-condenser PR #31](https://github.com/culturecreates/footlight-condenser/pull/31), branch `feat/resource-list-shortcuts-reconciled-20261130`. Reconcile PRs #29/#30/#31 without merging/deploying.  
**Sites:** `placedesarts-com` (Place des Arts) and `amphitheatrecogeco-com` (Amphithéâtre Cogeco).  
**Rule:** Data fidelity and reliable functionality outrank speed; agent implements, runs, fixes, reruns, and reports autonomously, following `AGENTS.md`.

## Actual supplied RDF inputs — do not guess their contents

The operator supplied these **JSON-LD node-array export files**. Agent must obtain the exact files locally, verify SHA-256, then freeze the baseline. These checksums and counts **do not themselves store the full files on GitHub**; obtain the attachments separately before running RDF parity. Export publication timestamps were not verified; `schema:lastReviewed` on individual WebPages is not an export timestamp.

| File | Bytes | SHA-256 | Graph nodes | Source Event identities | Other |
|---|---:|---|---:|---:|---|
| `placedesarts-com.json` | 1,012,267 | `ddf59b0c16f36cf2eedaee689a3ae3027eb67070ea3f82f5cc7ce357773332e4` | 1,167 | **218** | 128 single Events, 90 EventSeries, 394 subevent nodes; 218 `schema:WebPage`, all FR |
| `amphitheatrecogeco-com.json` | 455,928 | `72addc63da0ee860f7c27eeef299089e4f54828a02c61d62bfa692d4f9dcb3ea` | 420 | **98** | 98 single Events, 98 `schema:WebPage`, all FR |

A source Event root has `@id` starting `http://kg.footlight.io/resource/<site>_`, no fragment, and type `http://schema.org/Event` or `http://schema.org/EventSeries`. Do **not** count subevents after `#` or EventType/Place nodes as root Events. Place des Arts **218 exported roots** are not the same as the earlier **~180 staging publishable** estimate; reconcile rather than silently choosing one. The 98 Cogeco export roots happen to match the user-reported 98 publishable Events but must still be reconciled by identity.

### Existing evidence and DB availability

- PostgreSQL 17 local port `5433`. Condenser staging snapshot previously restored as `footlight_condenser_staging_snapshot` and perhaps working copy; inspect actual inventory/schema first.
- Wringer: `footlight_wringer_staging_snapshot` (read-only reference, 514 MB, 10,788 cached records; latest global scrape Nov 26, 2026), and `footlight_wringer_staging_work`. Never mutate original snapshot.
- Wringer matching **Place des Arts**: 1,349 rows, 1,349 HTML, 1,345 last HTTP 200, 4 last HTTP 404 with *retained HTML*, median 89,222 bytes, 0 below 40% of median; latest site scrape Nov 23.
- Wringer matching **Cogeco**: 108 rows, 71 HTML, 45 last HTTP 200, 26 last HTTP 404 with *retained HTML*, 37 last HTTP 404 **without HTML**, median 72,393 bytes, 0 below 40% of median; latest site scrape Nov 26.
- Wringer production backup `b016` (Nov 20, ~1 GB, `pg_restore --list` successful) is a fallback; do not restore automatically. Earlier PG15→PG17 restore succeeded after skipping incompatible `pg_stat_statements` archive statements. Existing Danse Danse QA fixture/test assets must be preserved.
- Read-only diagnostic: `bundle exec ruby script/inspect_wringer_snapshot.rb --db footlight_wringer_staging_snapshot --pgport 5433`. Some earlier audit scripts require specially named restored DBs and need consolidation to accept explicitly selected existing local staging snapshots.

**Evidence caveats:** Wringer retains old successful HTML after some 404 attempts; a last HTTP 404 is not automatically unusable HTML. Historical HTML is *not* fresh website or independent language proof. Byte size only triages anti-bot/challenge, it does not prove correctness. Empty/missing HTML or missing Dates is not proof an Event is past.

## Ten executable steps with gates

### 1. Inventory / consolidation
Read `AGENTS.md`, PRs #29/#30/#31, `docs/coordinated-resource-list-refresh.md`, migrations and all relevant DSL/ResourceList/Distillator services. Build requirement→implementation→test matrix. Mark complete, incomplete, duplicate, broken or untested. Consolidate redundant QA scripts (`audit_acceptance_cache.rb`, `inspect_wringer_snapshot.rb`, restore/replay scripts) into one coherent workflow without deleting useful coverage. Verify PR head/mergeability and current CI instead of trusting historical green runs.  
**Gate:** No orphaned requirement, one authoritative path per behavior.

### 2. Isolated repeatable environment
Build `script/run_bilingual_acceptance.sh` as an orchestrator with prereq checks, safe local socket-only DB selection, optional site, deterministic artifacts, machine-readable exit status. Immutable Condenser/Wringer staging originals; only disposable Condenser DB work copy may be modified. Guard `RAILS_ENV`, PG port/socket/DB allowlist, schema migrations. Disable scheduling/Sidekiq/publishing/production integrations/network egress. Never run `db:prepare`/`db:test:prepare` on valued snapshots or overwrite original Danse Danse QA DB. No mutation during baseline capture.  
**Gate:** Run twice from the same inputs, identical starting state, no original DB changes.

### 3. Freeze published graph baseline
Verify the supplied two files by exact hash; fail if absent. Record provenance and export timestamp as **unknown** until independently verified. Parse JSON-LD and canonicalize RDF graph structure, blank nodes, ordering and only justified volatile fields. Freeze all 218 PdA and 98 Cogeco root identities with dates/locations/prices/offers/subevents/language and related RDF. Compare identity sets to staging publishability and categorize export-only/staging-only/both/archived/unknown with snapshot-time explanation. Do not collapse EventSeries into their subEvents or confuse EventType nodes.  
**Gate:** Immutable, deterministic output baseline and population reconciliation, no silent differences.

### 4. Event→FR/EN webpage→Wringer cache mapping
Use actual `EventsController#publishable_events` semantics (selected individual, effective statuses, location *or virtual location*, language-specific Title), preserve initial population before migration. Map Webpages and site-generated counterparts by real URL-key algorithm (`Distillator::WringerUrlKey`/legacy). Classify per identity and language: no URL, no cache row, empty HTML, challenge/suspicious, usable historical, retained last-good after 404, unsupported. Do not equate 71 Cogeco cached HTML documents to 71 published Events. Report identity/language/source coverage with no guessed pairs.  
**Gate:** Per-identity evidence map; accurate missing/inconclusive counts.

### 5. Offline replay through existing DSL
Use **existing** `Distillator::FetchReplay`, `FetchService`, `Statements::PageFetch` and real Source DSL; do not fork a parsing engine. Strictly prohibit unrecorded network through nested URL/json/API/POST/rendered/Ruby helper/legacy fallback paths. Missing replay evidence is INCONCLUSIVE, not empty Dates. Preserve URL and language origin, cache age, original last HTTP status, and provenance. Never label historical evidence as a new live verification. No saved Statement mutation for independent extraction. Controlled, explicitly allowed *live* fallback only for missing/invalid cases with ~2-second pacing.  
**Gate:** Deterministic replay, zero unexpected HTTP requests.

### 6. Independently verify FR/EN pairs
Require independently established identity mapping (not title or list order). Extract Dates, Price, Location from each language's own Event page. Compare **per-Event composite fingerprints** with time zone, exact date/performance list, price/offer semantics, location URIs. Successfully extracted `Price=[]` is known empty; missing, aborted or untested evidence is not. Detect collisions, cross-language contamination and false parity. Keep historical evidence vs fresh verification separate.  
**Gate:** Every attempted pairing has independent PASS/FAIL/INCONCLUSIVE evidence.

### 7. Reversible four-mode lifecycle
Using disposable Condenser copies: FR-only → EN-only → FR+EN (FR default) → FR+EN (EN default) → original mode. Verify RDF identities, reviewed/manual/selected Statements, archive dates, language-specific values and output graphs survive each transition. Repair known issue of duplicate effective selected *language-neutral* Statements after default-language changes without deleting history. No Event disappearance merely because a migration introduces publishability regression.  
**Gate:** All mode transitions and reversal preserve data and avoid contradictory effective values.

### 8. Dynamic ResourceList + historic-page integrity
Validate `url_xpath`, `%%RL-URL%%`, `uri="footlight"`, ordered URL and URI extraction, multiple FR/EN XML sitemap shards/pagination, linked RL owners, same-run Source dependencies, coordinated capture completeness and import receipts. Idempotent imports. For PdA, confirm site-specific past-event marker and independently verified Dates before reversible exclusions; a missing Dates extraction, common archive date or anti-bot response must **never** permanently ban an Event. Review/retry excluded pages and preserve genuinely active Events. Test *whole RL inventory* beyond publishable population; historical offline collection is not evidence of current complete RL.  
**Gate:** Complete accounting, no false permanent exclusion, no repeated unwanted historical re-import, incomplete collection blocks destructive changes.

### 9. Graph parity + full regression
Generate RDF/JSON-LD at each mode; graph-aware compare against frozen export and reproducible staging output. Normalize blank-node labels, serialize deterministically. Classify expected EN enrichment, verified source change, time/version mismatch, missing/extra/conflicting triples, duplicates, altered identities/subevents/prices/dates/locations. Unknown/unjustified output change is a **regression**, not a reason to rewrite baseline. Run focused tests after every change, then full Rails, DSL/Distillator, Danse Danse, ResourceList/JSON-LD exports, JS, `yarn build`, `rails zeitwerk:check`, `git diff --check`. Report existing skips/sentinel precisely. No performance optimization that changes behavior.  
**Gate:** No unexplained published-data regressions; tests actually executed on final commit.

### 10. Single report + GitHub handoff
Write `docs/bilingual-resource-list-acceptance.md` and `tmp/bilingual-acceptance/report.json`: commit SHA; input hashes; snapshot schemas/dates; source Event sets and reconciliation; cache coverage; independent FR/EN extraction; four-mode results; RL exclusions and retry proofs; per-property graph deltas; test commands/results; unresolved blockers; rollout sequence. Replace redundant docs/scripts with maintained entry point and document installation. Commit implementation/tests/docs on PR #31 **only**; no merge/deploy.  
**Gate:** Agent can reproduce from supplied inputs; acceptance status evidence-backed rather than assumed.

## Operating contract for the agent

- Begin with `AGENTS.md`; work through all ten steps independently and fix defects with tests. Do not ask for ordinary coding/QA decisions.
- Never mutate original DB snapshots, production, staging or Artsdata. Only write to explicitly authorized disposable local copies. No remote integrations or publication without explicit permission.
- Keep an initial baseline of **all** Event identities; don't mask missing Events by shrinking the post-migration selection. Treat reviewed/manual selections and graph identity as protected.
- Status categories: **PASS / FAIL / INCONCLUSIVE / NOT RUN**. Never claim unexecuted tests passed. Report missing inputs and proceed safely with independent tasks.
- Do not edit output to force parity, accept unverified EN counterparts, hide source failures as historic-page exclusions, or permanently ban pages only because Dates were absent.
- Output detailed per-Event diagnostics only for failures, concise aggregate report by default, and exact reproducibility commands.
- Finish by committing safe corrections/tests and reporting the GitHub commit(s), tests actually run, RDF differences and blockers. Leave PR draft.

## Ready-to-paste execution instruction

> Execute `docs/bilingual-resource-list-agent-acceptance-plan.md` end-to-end for Condenser PR #31. Read `AGENTS.md` first. Obtain/verify the supplied `placedesarts-com.json` and `amphitheatrecogeco-com.json` by SHA-256, and use the locally restored protected staging DBs. Consolidate scripts, implement the offline replay and safe QA harness, fix incomplete bilingual ResourceList behavior and default-language ownership, run the full reversible migration lifecycle, compare resulting RDF with the frozen graph baselines, and commit code/tests/docs to PR #31. Do not modify baseline/production DBs, publish, deploy or merge. Return real test evidence, graph deltas and actionable blockers.
