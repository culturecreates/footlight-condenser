# PR #31 — Place des Arts immediate EN→FR bilingual QA test plan (2026-12-01)

**Execute now. Status: TEST SPECIFICATION, not acceptance evidence.** This is the prioritized, concrete subset of [the ten-gate acceptance plan](bilingual-resource-list-agent-acceptance-plan.md). Follow \`AGENTS.md\`; no merge, deploy, publication, staging/production mutation, or edits to valued local databases. Prioritize *data integrity and parity* over runtime optimization. Work independently and fix reproducible defects with regression tests.

## A. Inputs and observed starting point

Operator personally ran read-only \`bin/condenser\` checks against local PostgreSQL 17, socket \`/var/run/postgresql\`, port \`5433\`:

| Database | QA site \`placedesartstest-com\` |
| --- | --- |
| \`footlight_condenser_dansedanse_qa\` | **964 EN Event Webpages; 0 FR; 0 bilingual RDF pairs; 964 total Event Webpages** |
| \`footlight_condenser_development\` | not found |
| \`footlight_condenser_staging_work\` | not found |
| \`footlight_condenser_staging_snapshot\` | not found |

The operator reports **having sent a dump of the local QA DB to the agent**. Its receipt and contents are not verified by this document: locate it, list its tables and compute a SHA-256 before doing anything else. If inaccessible, record BLOCKED/INCONCLUSIVE and continue other independent steps; do not assume a file path or regenerate a dump from staging.

Four publisher sitemap extracts, captured 2026-12-01: **964 EN URLs**, **963 FR URLs**, **962 candidate pairs**, **1 FR-only and 2 EN-only in XML**. Candidate list attachment \`place_des_arts_sitemap_pair_candidates_2026-12-01.csv\` has 376,509 bytes, expected SHA-256 \`2b84badd7acda5bdaf94dbacf28e4e00ab7326e86678ca1a3118488395a1bec7\`, *not stored in GitHub*. Obtain and verify it, or regenerate independently from the exact four XML extracts and explain the provenance. Equal URL counts **do not** prove URL-set equality. Candidates are **not** verified event identities.

Use the separate protected Wringer snapshot only for historical HTML cache replay; do not assume it matches the QA import snapshot exactly. The independent original \`placedesarts-com.json\` graph baseline (218 root Event/EventSeries identities) and Cogeco \`amphitheatrecogeco-com.json\` (98) remain required in the overall acceptance plan, but are **not** the same population as 964 QA EN Webpages.

## B. Ordered execution and hard gates

### T0 — Baseline and immutable restore (NO changes to original)
- Confirm source dump type, byte count, checksum, PG major version, schema and expected websites; never trust filename.
- Restore only to a **new uniquely named disposable local development database**, explicitly guard against overwrite, drop, migration or Rails test bootstrap against \`footlight_condenser_dansedanse_qa\` or \`*_staging_snapshot\`. Never run workers, cron, outbound publication or refresh on original or during capture.
- Reproduce 964/0/0 on the restored copy. Query website IDs, \`test_copy_of_website_id\`, Distillator mode, ResourceList settings, total Event Webpages and URL/language/RDF counts. Stop if an unexplained mismatch indicates wrong dump/snapshot.
- Freeze every original QA Webpage \`id,url,language,rdf_uri,archive_date\`, all Source definitions/selected flags and effective/manual/reviewed Statements; keep full dumps private and immutable.
**Gate:** verified source + copy isolation + reproducible counters + baseline file hashes. Any difference is FAIL until explained.

### T1 — Exact EN XML↔QA population reconciliation (read-only)
- Normalize URLs conservatively, preserving paths and query parameters unless the app's known canonical URL-key algorithm justifies equivalence.
- Report **EN intersection, only-in-DB, only-in-sitemap, duplicated URLs, conflicting language/path, archived status, missing/multiple RDF mappings**, with the *actual URLs* only in private artifacts and concise counts on GitHub.
- Compare **964 vs 964 by sets**, not totals. Detect extra pages replacing missing entries (equal count is insufficient). Investigate EN-only XML records and the known out-of-XML English counterpart to \`samedi-micro-ouvert-autochtone\`.
- Snapshot 964 EN Webpage identifiers and current per-property extraction result. Split historical/nonpublishable from valid publishable; **do not assert 964 must have Dates**.
**Gate:** 100% of DB and XML URLs classified; zero *unexplained* mismatches. Show exact counts and samples for each discrepancy class.

### T2 — Dates extraction coverage *before fixes* (read-only/offline)
- Inventory actual EN and FR \`Dates\` Sources/DSL and which Webpage/Source is selected by the production contract. Report status per Event URL: valid normalized Dates, truly empty/past content, malformed parsing, aborted/failed DSL, missing cache/HTML, incompatible template, untested.
- Replay on real cached EN and FR HTML using existing Distillator/Condenser DSL execution; block nested/unrecorded network, API, POST, JS renderer or hidden fallback. Note HTML age and last HTTP status; retained HTML after a 404 is historical evidence, not a fresh success.
- Cross-check raw DOM nodes, extracted ordered array, emitted Date strings, successfully parsed DateTime values and count of actual performances. **Nonempty strings are insufficient**.
**Gate:** complete EN baseline and FR coverage accounting; missing HTML/DSL failure != expired Event.

### T3 — Dates DSL correction with regression matrix (in a disposable work copy)
Operator-proposed EN candidate:

~~~text
xpath=//h6[@class='sb-performance__date'] | //span[@class='hour']
;ruby=$array.map{|e| e.strip}.select{|e| e =~ /[0-9],\s202[6-7]|\b[ap]\.m\./i}.reject{|e| e =~ /saison|abonnement/i}
;ruby=
  # If odd, first value is likely an orphan duplicate time
  arr = $array.length.odd? ? $array.drop(1) : $array

  # Pair as [time, date], output "date, time"
  arr.each_slice(2).map{|time, date|
    next nil unless time && date
    "#{date}, #{time}"
  }.compact
~~~

This is a **candidate**, not an accepted implementation. The existing FR DSL also reportedly fails on many FR pages, and copying EN results to FR is forbidden. Test at minimum: (1) single performance, (2) several performances, (3) chronological/document-order variations of XPath union, (4) odd leading orphan time and odd non-orphan (must *not* silently discard), (5) even-length malformed alternating sequence, (6) date without time and time without date, (7) repeated duplicate times, (8) season/subscription text, (9) \`a.m.\`/\`p.m.\`, case variants and unrelated \`.m.\`, (10) French 24-hour representations, (11) additional HTML classes, (12) years 2025, 2026, 2027 and 2028+, (13) day/month boundary, DST/time zone and venue-local normalization, (14) canceled/past/no-performance, (15) EventSeries and subevents, (16) missing/retained/stale/anti-bot HTML.
- Preserve *existing known-valid* Dates and exact performance multiplicity. For an untrusted odd array, prefer **FAIL/INCONCLUSIVE** over arbitrary \`drop(1)\`. The 2026–2027 regex cannot be a permanent eligibility boundary.
- Record per-language before/after: attempted, valid, known-empty, failure, missing evidence, changes and regressions. Date-parsing success and semantic time-zone correctness required.
**Gate:** zero unjustified loss of previously valid performance DateTimes; test each supported markup variant and report unsupported source formats. Do not change production DSL.

### T4 — Verify language correspondences (not image auto-merge)
- Treat 943 image-unique plus 19 image+lastmod matches as *candidate discovery only*. Nine reused-image groups, five unequal timestamps and 320 differing slugs show why source signals are insufficient.
- Independently verify canonical content ID or reciprocal publisher language-switch/alternate links. Check that each direction is consistent. Handle **1 FR-only, 2 EN-only XML cases**, the known English Saturday counterpart missing from XML, duplicate images, conflicting owner/URI and missing HTML.
- Classify each of the 962 candidates as VERIFIED / REFUTED / AMBIGUOUS / NO EVIDENCE. Never auto-merge on shared image, sitemap order, timestamp or same title. For the existing importer, require its authoritative common URI List key **plus independent, complete normalized Dates** for a new automatic merge; if the key or Dates are absent, hold rather than manufacture identity.
**Gate:** all candidates accounted for; no false RDF joins; uncertainty retained explicitly. The **962 is not an unconditional pairing target**.

### T5 — Safe import and reversible modes (disposable DB only)
- Begin from **EN-only 964 / FR 0**; preserve all original EN \`Webpage.id\`, \`rdf_uri\`, URL, archive state and reviewed/manual/selected Statement semantics.
- Exercise EN-only → EN+FR (EN default) → EN+FR (FR default) → FR-only → EN-only → EN+FR → original EN-only; run same import **twice** for idempotence and test rollback from interrupted/partial shard, failed fetch, malformed date, conflicting identity and concurrent duplicate attempts.
- For verified pairs, both language-specific Webpages must have the *appropriate common RDF identity*, with correct independent Titles/Dates/Location/Price. A missing/failed Date holds pairing, with existing EN Webpage and statements unchanged. Confirm that changing \`__language_mode\` affects new discovery but does **not** silently delete existing Webpages.
- Preserve original published PdA FR root identities where relevant; avoid assigning new QA namespace URIs to unrelated Events or overwriting established original event owners.
**Gate:** no EN baseline loss, no ambiguous pair attachment, no duplicate RDF owner, idempotent repeated imports, reversible modes and default-language swap.

### T6 — ResourceList archival/retry integrity
- Test complete FR/EN shard discovery and per-shard capture completeness, ordered \`url_xpath\` + \`%%RL-URL%%\` + \`uri="footlight"\`, linked ResourceList ownership and same-run dependency.
- Validate separate positive past-event HTML tags (\`data-tag="evenement_passe"\` FR and \`data-tag="past_event"\` EN), versus missing Dates, old \`lastmod\`, stale HTML and identical default archive dates. Ensure historical pages do not reappear on each feed refresh **without permanently blacklisting recoverable uncertain Events**.
- Reconcile the previously reported **705 confirmed-past exclusions and 17 review holds at individual identity/evidence level**; these counts may derive from another snapshot and are **not** assumed to be subsets of the 964 EN pages. Verify evidence provenance, current classification, retry/expiry and conflicting language lifecycle.
- Simulate shard omission, temporary 404, partial collection, worker crash and recheck: no destructive silent drop, no published partial list, no archival on missing Dates.
**Gate:** all source URLs categorized; no unproven permanent exclusions; repeatable complete-list imports.

### T7 — RDF parity, wider regressions and report
- Compare pre/post graph-normalized RDF and selected data for Event/EventSeries roots, subEvents, WebPages, language labels, dates/locations/prices/offers, archive and identity preservation. Separate justified EN enrichment from silent FR removal, duplicated identity and time/snapshot changes.
- Reconcile independent original PdA export **218 vs reported 202**, Cogeco **98 vs 97**, and investigate the **four pre-existing PdA EventSeries export failures** as separate defects (not waived, but not mislabeled migration regressions).
- Run focused tests after corrections and the final full Rails, DSL/Distillator, ResourceList, Danse Danse and RDF-export suite, JS tests, \`yarn build\`, \`rails zeitwerk:check\`, \`git diff --check\`; record actual commands/exit codes on **final commit**. Never run a test suite against the valued QA DB or baseline snapshot.
**Gate:** no unexplained graph/identity regressions; tests verified rather than assumed; all remaining blockers documented. Leave PR #31 draft.

## C. Required exact output and decision points

Produce **first**, before implementing fixes:

- \`tmp/bilingual-acceptance/pda-baseline.json\` — dump hash, DB connection identity, schema, 964/0 counts, unique RDF roots, all EN baseline fingerprints.
- \`tmp/bilingual-acceptance/pda-url-diff.csv\` — 964 DB EN vs 964 XML EN, set/intersection and discrepancy reasons.
- \`tmp/bilingual-acceptance/pda-dates-before.csv\` — URL/identity, language, chosen Source DSL hash, cache provenance, extracted vs normalized performance counts, status.
- \`docs/bilingual-resource-list-acceptance.md\` — short **initial inventory report** with PASS/FAIL/INCONCLUSIVE/NOT RUN and remaining evidence gaps; do not present proposed tests as executed.

Then, after safe implementation, produce \`pda-dates-after.csv\`, \`pda-pairing-evidence.csv\`, \`pda-import-lifecycle.json\`, \`pda-rdf-deltas.json\` and test execution results; link to the comprehensive ten-gate report.

**P0 STOP rule:** If the received dump cannot be verified/isolated, or the source 964/0 baseline cannot be reproduced, do not run writes or migrations. If only HTML/cache is missing, proceed with independent inventory and DSL fixtures, but report Dates as INCONCLUSIVE. For verified defects, fix code and focused tests autonomously on PR #31's branch, then rerun. **No acceptance claim based solely on the 964 count or 962 image candidates.**

**Agent instruction:** Start T0 and T1 immediately using the supplied dump. Return the T0/T1 inventory and discrepancy report first; continue T2–T7 on protected disposable copies, report real evidence and commit safe code/test/documentation updates only to PR #31.
