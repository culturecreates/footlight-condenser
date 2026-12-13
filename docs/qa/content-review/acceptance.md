# Content review acceptance — December 12, 2026

**Administrative pilot qualified; overall acceptance INCONCLUSIVE.** The final regression and retained-data checks pass. Restricted-user rollout, independent human review efficiency and historical published-RDF parity remain unqualified. No merge, deployment, live publisher acquisition or operational write occurred.

Validated source: `090840ceaf2dabeb6c0b71425baf96679b48611b`; tree `3f2e9474fe3ab44ee4100cb47c22abd745d97c13`. Draft PR75 continues to depend on draft PR74 at `28698cb8`. The later report checkpoint contains documentation only. Compare the object IDs in `acceptance.json` before reusing evidence.

## Observed validation

| Check | Actual result |
|---|---|
| Guarded full Rails, seed 32551 | **3,880 tests / 25,348 assertions**, 0 failures/errors, 1 existing skip; 268.514094s test time, 276.255190s process time; exit 0 |
| Full JavaScript, Node 26.14.0 | **70 passed**, 0 failures/skips; 264.669114ms; exit 0 |
| Focused review/Health/refresh | 153 tests / 1,142 assertions; 0 failures/errors/skips; 17.336007s |
| Real Chromium 158, web security enabled | 60 identities: **49 renderings + 11 explicit unavailable-evidence holds**; 10 check groups, exact Health handoffs, FR default/optional EN, matching computed colors, inert capture, ordinary/4K/narrow layout |
| Synthetic Chromium | 14 identities / 28 pages; 9 check groups, CSRF rejection, next without save, actual diagnosed field POST, default/shared vs EN, outlier filter; 1 separate receipt and unchanged protected hashes |
| Original data preservation | All **50 original tables/original columns** preserved; 0 invalid constraints, 0 enabled schedules/monitorable Websites; **569 omissions protected, 0 recreated** |
| Cogeco existing debugger | Same retained document: initial 0, XPath 12, Ruby 11; draft duplicate 12 then uniq 11; no saved Source or Statement change |

The existing skip is `DslContractTest`: “Known issue sentinel: extraction drift (kept for regression visibility)”. No test was removed or weakened. Rails and JavaScript ran sequentially with no implementation/configuration changes; the final source check passed. Ruby3.4.12, Rails8.0.2, PostgreSQL17.12 and Node26.14.0 were actually used. JavaScript and test assets compiled before browser qualification.

## Real evidence and scope

| Website | Saved pages / identities | Current at frozen as-of | Usable HTML / cache rows | Sample: renderable / held |
|---|---:|---:|---:|
| Danse Danse #5 | 16 / 8, all bilingual | 7 | 16 / 16 | 8 / 0 |
| Place des Arts #114 | 406 / 406, FR only in this fixture | 187 | 202 / 202 | 32 / 8 |
| Cogeco #140 | 97 / 97 | 33 | 40 / 97 | 9 / 3 |

As-of: **2026-12-11 15:30 UTC**. The reduced November snapshot is not the December 11 staging observation. Cache records with blank HTML are unavailable documents, not successful captures or empty Dates. No absence of English publisher counterparts is inferred from missing saved representations. All 8 Danse identities, a stratified 40 PdA identities and 12 Cogeco identities were inspected; ordinary, unresolved, failed, manual, multi-performance and missing-input cases were included.

The immutable reduced dump SHA-256 is `001fd9082543d61211e06bd9d245d38d3603d97be7e6e0efab5280e8428b49ed`. Omission manifest SHA-256 is `73eead59d4dc7a01104e599d26d15b8def733ccef13be89c376c06cd4ba8112a`. The original DB was restored read-only; additive migrations and explicit QA operations occurred only in its disposable work copy. The read-only acceptance source was `7d7fedca`; app/test/config/lib/db/lock object IDs match the final implementation. Private documents/records are not committed.

## Health and Danse Danse findings

All **15** complete Health memberships equal review membership before pagination, including empty populations. PdA selected-missing population: 504 Statements across 255 identities; current missing publication requirements: 36 identities. Cogeco saved failed attempts: 6 Statements across 3 identities. These overlapping lenses are not additive counts of distinct defects.

Recovered Danse data has 7 current identities, none lacking saved current publication requirements, no recorded latest failed attempts, one selected non-manual missing Statement/identity and one temporally unresolved identity. Eight raw FR VirtualLocation missing rows do not mean eight effective selected failures. Source2364 is Organization Location and is inapplicable to the Event diagnostic, not a failed extraction. All 64 applicable Source94/95/818/1133 executions on 16 retained documents completed.

The requested December 11 staging counts (two missing current identities, fourteen failed attempts, diagnostic35 and blocked cycle) are not present in this snapshot. Their exact causal replay remains **INCONCLUSIVE**. Collection reliability and refresh-cycle completion use separate evidence contracts; without the actual receipt/cycle it would be speculative to join them into one cause. The current return link explicitly denotes recalculated Health, not a reconstructed historical receipt.

Two actual optional-value mechanisms were reproduced using a QA copy of retained Danse input:

- **Event status Source818:** its Property label is `Event status`, while the known-optional whitelist used `Event Status`. A successful `[]` was rejected. Case-insensitive matching of the existing whitelist fixes this; the lowercase regression failed before the fix. Only literal empty arrays with the original provenance/manual/status guards are admitted; no Scheduled status is invented.
- **VirtualLocation Source1133:** a physical page returns `""`, not `[]`. An explicit QA-only Source normalization (`;ruby=$array == "" ? [] : $array`) demonstrated recovery. No generic blank-string admission or original Source edit was made. Declared synthetic physical/virtual/hybrid fragments verified that positive URLs pass through unchanged. Missing/review state, saved value age and ownership stayed unchanged.

A separate controlled obsolete-Title-selector fault on QA Website585 demonstrated failed attempt → same-document draft correction → unaffected representative check → explicit QA Source save → normal targeted refresh → Health failed-attempt clearance. Protected manual/unrelated values and RDF identities were unchanged; the original assessment became stale, and concurrent exact retries produced one receipt. This experiment is pinned to `a1eed9cf`; relevant later differences are the optional-Property label fix and a 500-character title-preview bound, not the Title correction path. The final full suite additionally exercises the current assessment and refresh contracts.

### Shared-language policy and Gauthier advisory

For language-neutral Properties, assess fidelity and publication readiness against the **authoritative default-language representation**. Secondary-language extraction is supplementary publisher evidence. It does not independently impose parity, correction or review work. An established identity alone is not independent bilingual agreement, but such agreement is optional diagnosis, not a publication gate. Existing manual choices and genuine selected-ownership conflicts remain protected.

Gauthier FR page232961 / selected Dates Statement3959075 supplies the correct authoritative Dates. Optional EN page232969 has no selected Dates Statement; its first diagnostic performance is `2027-04-28T00:00:00-04:00` versus authoritative FR `20:00`. **Non-authoritative advisory discrepancy; no current publication impact; no required correction.** The remaining four Dates agree. Seven of eight optional comparisons agree entirely. Preserve the difference only as context for a possible future default-language change. No further investigation or identity mutation is required.

The other unresolved temporal identity, Ballets Jazz Montréal, has saved November24–29 Dates but lacks confirmed historical evidence. It was retained; Dates alone did not archive it. Actual RDF generation selected 8 Danse roots whereas the current-readiness lens counts 7 current identities: these are different populations, not an eighth current Event.

## Retained RDF and pre-existing failures

| Website | Generated roots | Retained-snapshot comparison | Frozen published comparison |
|---|---:|---|---|
| Danse Danse | 8 | Stable graph fingerprint across saved-input runs; no content mutations | No frozen independent published baseline supplied |
| Place des Arts | 198 of 202 selected | **PASS: 0 missing / 0 extra triples**; original four failures unchanged | **FAIL: 218 frozen roots; 1,109 missing / 313 extra triples** |
| Cogeco | 97 | **PASS: 0 missing / 0 extra triples** | **FAIL: 98 frozen roots; 113 missing / 37 extra triples** |

PdA failures: `bach-entre-ombre-et-lumiere`, `louis-jose-houde-jusqua-fin-labeaute`, `morin-leroux-arts-vivants`, `semaine-relache`. Each remains the original EventSeries conversion failure (missing end Dates / multiple Location cardinality). The migration did not introduce these differences; they are not accepted merely because they predate this mission. Original frozen inputs and expected results were not changed. This mission did not expand into historical export repair.

## What the review tool proves — and does not

Metadata is displayed in Condenser’s trusted parent panel: publisher CSS cannot hide it. Every projected XPath/CSS input is outlined in its Property color, including overlapping labels/rings. Default-owned shared values remain on the default page; both translated values are readable and the second page is optional. Selector input is not proof of transformed output. In the 49 real previews, 1,702 outlined DOM elements were browser-visible and 398 were hidden by retained layout; input excerpts and labelled metadata remain available. Structural match counts are not a rendered-capture completeness certificate. No remote assets/scripts/navigation are enabled to make the page resemble the live site.

The anomaly experiment used nine **independently specified synthetic** scenarios, not independent human adjudication of publisher truth: four useful prompts, two missed investigations, two unnecessary prompts and one correct ordinary case. A plausible wrong unique title is missed. Malformed saved structure is excluded from statistics and needs format/status review. Legitimate many-performance Events and brief descriptions can be prompted unnecessarily. Scalar Price extremes are supported; arbitrary structured price ranges/currency normalization are not qualified. No percentage here establishes human accuracy.

Assessment history separates capture confidence, fidelity, diagnoses, transformation effects and technical/publication state. Current negative/inconclusive findings remain reviewable; same-version positive findings need no duplicate assessment. A changed observation conservatively invalidates the whole evidence snapshot, even if visible strings happen to remain equal. No opinion is silently carried forward as approval. The existing Trace/Raw/Blocks, entity tools and RDF preview remain authoritative correction paths.

## Goal ledger

| Goal | Status | Evidence scope / limitation |
|---|---|---|
| R1 | **PASS** | Pinned reduced dump, all 8 Danse identities, stratified 40 PdA and 12 Cogeco identities; 569 omissions preserved. Not the December 11 staging observation. |
| R2 | **PASS** | Canonical multi-Event/Property review, typed values, finding/history filters, bounded paging and safe position restoration; real and synthetic browser checks. |
| R3 | **PASS** | Authentic local status/time/provider/fingerprint, retained failure and missing-body distinctions; capture warnings are signals, not certification. |
| R4 | **PASS** | 49 real renderings and 11 explicit missing-evidence holds; simultaneous matching colors, default/secondary scope, trusted metadata panel and inert sandbox. Approximate layout only; saved CSS still hides some DOM matches. |
| R5 | **INCONCLUSIVE** | Verdict/rationale safety, supported-improvement references and protected manual values tested. Independent real-world semantic adjudication remains pending; no accuracy claim. |
| R6 | **PASS** | Controlled malformed JSON, obsolete selectors, optional absence, physical/virtual/hybrid and wrong-input boundaries exercised. Real optional-value defects explained; not a certification of every publisher page. |
| R7 | **INCONCLUSIVE** | Cohort/statistical behavior and nine independently specified synthetic examples measured. Four useful prompts, two misses, two unnecessary prompts, one correct ordinary case. Scalar-price support does not qualify arbitrary structured offer/range semantics. |
| R8 | **PASS** | Established/default/shared ownership and optional translated evidence retained; existing lifecycle regression included in full suite. Gauthier secondary Date discrepancy is advisory only, with no current publication impact or mandatory work. |
| R9 | **PASS** | Inspected-only bounded atomic versioned decisions, mixed stale batches and exact retries tested; actual next-value navigation and diagnosis POST passed. Changed observations conservatively reopen evidence; no automatic reapproval. |
| R10 | **PASS** | All 15 complete canonical Health memberships equal review membership before pagination, including empty populations and overlapping Statement/Event scope. |
| R11 | **PASS** | Existing debugger/Raw/Blocks and same-document correction path reused. Controlled QA loop preserved manual/unrelated values and identities, cleared the technical failed-attempt finding, and produced one concurrent-retry receipt. |
| R12 | **INCONCLUSIVE** | All recovered QA findings accounted for; optional-value mechanisms qualified locally. Exact staging diagnostic #35, 14 failed attempts and blocked cycle unavailable. Gauthier is resolved as non-authoritative advisory evidence, not an outstanding defect. |
| R13 | **NOT TESTED** | Counterbalanced independent human timing/accuracy protocol delivered; automated browser timings do not qualify human efficiency. |
| R14 | **BLOCKED** | Named users and Website-membership authorization unavailable. Shared administrative pilot only; self-declared reviewer labels are not authenticated attribution. |
| R15 | **INCONCLUSIVE** | Final full regression and retained-data/RDF preservation pass. Frozen published parity remains a pre-existing FAIL for PdA/Cogeco; four original PdA EventSeries export failures remain unaccepted. |

## Reproduction and recovery

See [operating instructions](../../event-review-workspace.md), [machine report](acceptance.json), [goal/recovery ledger](ledger.json), and [human efficiency protocol](efficiency-protocol.md). The private evidence archive retains exact runtime scripts, source IDs, input/report fingerprints, incremental reports, browser proofs and unsuccessful harness attempts.

Final Rails command, with the documented runtime PATH and isolated cluster already started:

```sh
RAILS_ENV=test bash script/run_local_tests.sh \
  --db footlight_condenser_content_review_test --pgport 5548 --pghost 127.0.0.1
node --test test/javascript/*.mjs
```

The actual execution used `/tmp/content-review-env.sh tests`, which starts/stops only its new local PostgreSQL17 cluster and calls that guard. Existing harmonized UI tests require the preserved sibling `../master/footlight-condenser` reference; it was linked, not edited. The exact wrapper and process times are in private evidence. No environment rebuild or historical cleanup campaign was repeated.

The saved-input entry point is `script/content_review/run_saved_evidence.sh`, with explicit work DB, loopback PostgreSQL, read-only transactions, offline guard, source/tree pins and output directory. It never restores or resets a database, fixes Sources, schedules work or publishes. Actual diagnostic/correction scripts have separate explicit disposable guards; preserve earlier failed fixtures and choose a new unique tag if rerunning a correction experiment.

Intentional new work-copy records: three QA Websites583–585, twelve QA pages, 122 QA Sources, 242 QA Statements and four separate assessments; three additive migration markers. All original row/column hashes are equal. Two earlier failed QA harness attempts remain: an incorrect expectation that refresh clears a sticky operator review flag, and a stale in-process Source association. A browser next-value expectation initially used insertion order rather than the actual attention-sorted population; the check now follows the rendered order. These are recorded failures, not retroactive passes.

Remaining next steps: independently adjudicated human review pilot; named-user/Website-membership security before restricted rollout; exact staging receipt/cycle evidence if operational causal replay is required. Keep draft PR75 unmerged. Frozen-published parity and original EventSeries failures remain a separate release qualification concern.
