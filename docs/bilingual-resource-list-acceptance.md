# PR #31 acceptance assessment — December 1, 2026

**The bounded PdA pairing/language lifecycle and both sites' ResourceList collectors pass. Full publication acceptance remains FAIL/INCONCLUSIVE. Keep PR #31 draft.** No staging/production writes, Artsdata publication, deployment or merge occurred. This supersedes the interrupted-executor checkpoint and follows the [operator's outcome-based scope](place-des-arts-immediate-bilingual-qa-test-plan-2026-12-01.md).

## Evidence and isolation

Reused the installed Ruby 3.4.12, PostgreSQL 17.12, gems, existing isolated staging restore and saved baseline captures. Restored the recovered English QA dump only into a new isolated original and disposable work copy. Original databases are read-only; the staging original's seven core-table signatures still equal the previous recorded signatures. QA trial rollback additionally compares original Event pages, archive dates, every existing Event Statement's value/status/manual/selected flags, Sources and website configuration.

All supplied input hashes are enforced by `BilingualAcceptance::Inputs`, including the immutable RDF exports, Wringer CSV, Condenser dump, English QA dump and 962-row candidate CSV. Private configuration, SQL dumps, raw HTML and per-Event evidence are excluded from Git. The accompanying private evidence bundle contains the machine report, complete graph differences, every exported identity's accounting, recorded documents, capture timestamps/hashes and regression logs.

Offline extraction uses the existing Source DSL, `DiagnosticExtraction`, `PageFetch`, datatype formatting and thread-scoped `FetchReplay` loader. HTTP, DNS, sockets and subprocess fallbacks are blocked during replay. Missing documents escape legacy rescue-to-empty paths and remain INCONCLUSIVE. Retained HTML after HTTP 404 is labelled separately from its latest failed status; it is never silently converted into a fresh successful fetch. Separately recorded public GETs fill missing Cogeco evidence only; they do not replace historical baselines or write remote data.

## PdA real-data pairing and language transitions: PASS

The QA snapshot contains **964 English Event pages, 964 distinct Event identities, no French Event pages**. Its two cached English XML shards contain exactly the same 964 URLs: zero missing, extra or duplicate URLs. **963 English Event bodies are present; one is empty.** The missing body does not prove that a French or English counterpart is absent.

Among the supplied 962 candidate pairs, **925 have verified reciprocal own-page language links**, 37 remain unverified, and **201** meet the independent equal-Dates/no-positive-past-marker qualification used for the bounded cohort. Shared images, timestamps and XML position are never pairing authority. Historical and operator sitemap populations remain separate.

The deterministic **150-pair cohort** uses each XML document's declared English alternate to find the existing English owner. Expected-answer mappings are assertions, not URI DSL input.

| Stage | Event pages | Logical identities | Correct cohort pairs | Result |
| --- | ---: | ---: | ---: | --- |
| English only | 964 | 964 | 150 original owners retained | PASS |
| Bilingual, French default | 1,114 | 964 | 150 | PASS |
| French only | 1,114 | 964 | 150 | PASS |
| Bilingual, English default | 1,114 | 964 | 150 | PASS |
| Return to English only | 1,114 | 964 | 150 | PASS |

Every stage preserves all original owners, archive states, existing Event Statement history and publishable identities. No duplicate `(identity, language)` owner appears. Repeat imports are idempotent; stored-output RDF has zero missing or extra triples in every mode. Inactive counterparts are retained. The complete experiment rolls back.

The real-data adversarial trial deliberately swaps two pair assignments with **identical Dates**, before any French counterpart exists. All four conflicting URLs are held by the publisher-link guard. A separate real undated pair is held, receives no past exclusion, and creates no counterpart. All six URLs remain reviewable; no Event is reassigned or invented.

## Dates and historical exclusions

| PdA English result, all 964 pages | Actual selected Source #10832 | Row-scoped recipe |
| --- | ---: | ---: |
| Valid normalized Dates | 272 | 298 |
| Successfully extracted empty, not past proof | 689 | 665 |
| Malformed nonempty Dates | 2 | 0 |
| Missing HTML | 1 | 1 |

The recipe excludes recommendation cards and responsive header duplicates, accepts year boundaries and extra CSS classes, and aborts incomplete/ambiguous performance rows. It is tested in disposable configuration only.

The full **963-URL historical French discovery population** was imported through `CoordinatedRefresh` with both original and improved Dates DSL:

- Preserve the earlier **705 confirmed-past / 17 review-hold observation** as historical evidence, not a target to force.
- Current original DSL: **702 exclusions and 20 holds**. Seventeen holds are undated without a past marker; three marker-positive pages conflict with the original DSL's recommendation-derived future Dates.
- Improved row-scoped DSL: **705 marker-backed exclusions and 16 undated holds**. The three conflicts are resolved by the actual 2025 performance rows: Cambodian cultural celebration, Grand Bill en musique, and Quiz musical — Nature dans la musique classique.
- The seventeenth previously undated case, **ORB**, has its own FR/EN performance row on October 1, 2024. Recovering that Date removes its undated hold; it is **not automatically excluded** because it lacks the separate publisher past-event marker. An old Date/archive value alone is not substituted for that policy evidence.

Both trials preserve existing Event identities and Statement history, exclude only positive markers, keep unknown Dates out of exclusion receipts, recheck expired receipts, prevent a deleted confirmed-past page from reappearing, and import idempotently. All data and Source changes roll back. Receipts remain retryable, never permanent page bans.

## Cogeco: collector PASS; pairing/publication INCONCLUSIVE

The actual four calendar documents in each language yield **45 FR + 45 EN candidates across eight verified pages**, including explicit terminal-page evidence. The ordinary `DynamicDiscovery` collector reproduces the same inventory on repeat. A disposable unscheduled website fixture holds the two consolidated list definitions; all original website/page/Statement configuration remains unchanged. These candidate URI keys are proposals, not approved pairings.

Of **55 English Event URLs declared by historical French pages**, controlled public reads produced **37 usable HTTP 200 documents and 18 HTTP 404 documents**. The other five declared URLs are `/en/404` cases; they do not establish a valid counterpart. Across all 98 frozen roots, missing/unusable English and French documents are accounted individually.

The actual shared Dates Source #1845 rejects French `Porte` text but retains English `Doors`, selecting doors-opening time. All 37 comparable original EN results differ from FR. The opt-in `CogecoRecipe` extracts labelled **Show/Spectacle** time per block, removes both Doors/Portes, deduplicates responsive copies and rejects incomplete/ambiguous blocks and date ranges. It never turns a range into one guessed performance. Price fingerprints agree for all 37 comparable pairs.

Two exceptional pages, **Évangéline** and **Notre-Dame de Paris symphonique**, expose range/year issues: historical French extraction yields 2027, while current English HTML says 2026. Fresh French counterchecks still display the 2027 ranges. They require individual performance evidence; the recipe holds them rather than accepting a single endpoint. The other 35 comparable pages have equal independent Dates after the recipe correction.

The 37 English documents lack reciprocal French alternate declarations. Therefore this evidence does **not** prove an operational Cogeco bilingual import lifecycle. Independent resolved Location fingerprints also remain unavailable; equal venue labels are not substituted for Artsdata URIs. Existing generic collector/pairing/reversal tests pass, but real-data Cogeco pairing and comprehensive language-specific publication remain INCONCLUSIVE.

## Identity reconciliation and RDF

All **218 PdA and 98 Cogeco frozen published root identities** have individual reconciliation records and complete original/final triple differences. Expected RDF was not regenerated or altered.

| Comparison | PdA | Cogeco |
| --- | --- | --- |
| Frozen published roots | 218 | 98 |
| Snapshot publishable identities | 202 | 97 |
| Publishable in both | 198 | 97 |
| Frozen identities absent from snapshot | 16 | 1 |
| Frozen identities stored but not publishable | 4 | 0 |
| Snapshot-only publishable identities | 4 | 0 |
| Original snapshot vs final snapshot RDF | PASS: 0 missing / 0 extra | PASS: 0 missing / 0 extra |
| Frozen RDF vs either snapshot | FAIL: 1,109 missing / 313 extra triples | FAIL: 113 missing / 37 extra triples |

The four stored-but-unpublishable PdA identities are nurse-john, pierre-lapointe, pierre-lapointe-amphitheatre-fernand-lindsay and sam-breton. The per-identity JSON lists every absent URI and URL match. The absent Cogeco identity is cirque-du-soleil-leonard-cohen-trois-rivieres. Snapshot timing is plausible but **not established**, because the frozen exports' publication timestamps are unknown.

Four original PdA EventSeries still fail the actual bulk export guard:

| Identity suffix | Starts / locations | Unresolved data requirement |
| --- | --- | --- |
| bach-entre-ombre-et-lumiere | 2 / 3 | Ambiguous broad venue reconciliation, including similarly named Studio Hydro-Québec locations |
| louis-jose-houde-jusqua-fin-labeaute | 13 / 2 | Correct performance-to-venue assignment |
| morin-leroux-arts-vivants | 5 / 2 | Correct performance-to-venue assignment, preserving the manually reviewed venue |
| semaine-relache | 5 / 2 | Correct performance-to-venue assignment |

Do not pick the first venue, discard a reviewed choice, or accept these failures merely because they predate migration. Their diagnostic component union is explicitly partial. The separate English QA population has eleven pre-existing Series export failures, unchanged in all five modes; those are not conflated with the four original-site failures.

The existing-data graph preservation checks do not execute all queued asynchronous Event refresh jobs. They demonstrate preservation of stored semantics, not completed French Title/Description enrichment or comprehensive independently reconciled Price/Location publication.

## Reproduction and regression commands

One data-acceptance entry point, after supplying the six original files in a private directory and a local PostgreSQL 17 server:

```bash
script/run_bilingual_acceptance.sh --inputs /private/inputs --output /private/run \
  --tag acceptance1 --qa-tag englishqa1 --pghost /var/run/postgresql --pgport 5433 \
  --cogeco-evidence /private/cogeco-event-captures.json \
  --cogeco-calendars /private/cogeco-calendar-captures.json
```

Tags must name **new, nonexistent** databases. Originals are restored once, made read-only, and cloned for writes. The script refuses overwrites and preserves repository `db/schema.rb`. In this executor, Unix socket binding is unavailable; the explicitly opted-in `--pghost 127.0.0.1 --pgport 55433 --executor-loopback` transport was used. The socket-only plan gate remains INCONCLUSIVE. Separate `capture_missing_html.py` collection is never an automatic replay fallback.

Exact broad non-browser regression command used in the recovered environment:

```bash
RAILS_ENV=test CONDENSER_LOCAL_TEST_DB=footlight_condenser_pr31_test \
  env 'FOOTLIGHT-CONDENSER-DB_TEST=footlight_condenser_pr31_test' \
  bundle exec ruby bin/rails test test/controllers test/docs test/helpers \
  test/integration test/jobs test/mailers test/models test/presenters test/queries \
  test/scripts test/serializers test/services test/shared test/tasks \
  test/test_hygiene test/foreign_key_ordered_fixtures_test.rb
node --test test/javascript/*.mjs
./node_modules/.bin/esbuild app/javascript/application.js --bundle --sourcemap \
  --format=esm --outdir=app/assets/builds --public-path=/assets
```

The final machine report and validation manifest record the observed pass/assertion counts. JavaScript: **42 passing**, zero failures. Asset build: PASS. The sole existing Rails skip is `DslContractTest`'s ticket extraction drift sentinel; it was not weakened or removed. Browser system tests were not completed: Selenium's driver-manager download failed during setup. That attempt is not counted as passing browser coverage.

## December 2 addendum: optional primary image-key acceptance (PR #31)

The existing `script/run_bilingual_acceptance.sh` now accepts
`--pda-image-evidence PATH`, **only with** `--qa-tag`. This input must be
separately captured EN/FR sitemap observations, with JSON structure:

```json
{"version":1,"source":"captured sitemaps","records":{"en":[{"url":"https://www.placedesarts.com/en/event/one","images":["https://cdn.placedesarts.com/one.jpg"]}],"fr":[{"url":"https://www.placedesarts.com/evenement/un","images":["https://cdn.placedesarts.com/one.jpg"]}]}}
```

The audit hashes each URL's **sorted distinct image URL set** as its generic
`Pairing Key List` string, preserving URL-to-key alignment. It independently
groups unique shared keys and compares them to the immutable candidate CSV,
which is **not** used to construct the proposed image matches. Reused-image
groups and missing images remain unresolved, never resolved using sitemap
`lastmod`, filename, position, or matching Dates alone. The Source may be
labelled `Image`; this is not an RDF class, predicate, or URI.

The separately supplied December 1 flattened EN/FR sitemap extracts were
parsed into an independent evidence file. An offline Ruby recomputation of
the image-key inventory found **964 EN, 963 FR, 943 unique image-set pairs,
9 ambiguous image-set groups, 943 matching oracle pairs, 0 contradictory
oracle pairs, and 19 oracle candidate pairs not independently resolved by
image uniqueness**. These are **offline observation counts**, not proof of
accepted imports or independently verified Event Dates.

For a database-backed QA replay with the operator's private immutable input
directory and a **new unused** acceptance database tag:

```bash
script/run_bilingual_acceptance.sh --inputs /private/inputs --output /private/pr31-image-acceptance \
  --qa-tag pdaimgdec02 --pghost /var/run/postgresql --pgport 5433 \
  --pda-image-evidence /private/pda_sitemap_primary_evidence_20261201.json
```

This runs the existing link/Date-verified lifecycle, then a separate
image-key-driven `QaTrial` using the **real optional ResourceList Source**
(`%%RL-URL%%;ruby=...`), retaining the independent publisher-link,
Dates, idempotency, rollback, archived-page, and RDF-preservation gates.
See `qa/qa-primary-keys.json`, `qa/qa-report.json`, and the
`qa/image-key-lifecycle/` files. Full image-key lifecycle results are **not
yet established**; they require the private QA dump and local PostgreSQL 17.

The image-key grouping is diagnostic and cannot, on its own, authorize an RDF
identity assignment. The overall offline tool still normally exits **2
(INCONCLUSIVE)** for unrelated historical evidence gaps, and now propagates
explicit image-key QA FAILs to exit **1**.

## Deployment decision

The scoped real PdA pairing/reversal, identity/Statement preservation, retry/exclusion and dynamic collection capabilities are demonstrated. Remaining release blockers are the frozen-publication discrepancies, four original PdA export failures, Cogeco reciprocal/individual-performance evidence, and full newly extracted bilingual RDF enrichment with independent resolved Locations. **Do not merge, deploy or publish on this assessment.**
