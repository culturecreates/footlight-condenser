# PR #31 acceptance checkpoint — December 1, 2026

**Status: partial evidence, not release acceptance.** Follow the [outcome-based goals](place-des-arts-immediate-bilingual-qa-test-plan-2026-12-01.md). The operator prioritizes 100–150 verified pairs and safe one-language → bilingual → one-language transitions over whole-site completeness.

The execution environment became unavailable during final validation. This commit preserves the tested pairing/DSL safeguards and this checkpoint. The larger replay harness, default-language effective-selection changes and detailed private artifacts remain in the existing acceptance workspace; they are **not included in this commit**. Final adversarial replay, final full-suite results, artifact packaging and complete publication acceptance remain unfinished.

## Independently observed baseline

- The supplied PostgreSQL 17 QA archive was verified by SHA-256: `f44b36cb655426bf5661b8980103b482362c2fcd7ece09e951570b526c798d5e`. It was restored into a new isolated original, set read-only, then cloned for write experiments. No valued QA database, staging, production or Artsdata was changed.
- `placedesartstest-com`: **964 EN Event webpages, 964 distinct Event RDF identities, 0 FR Event webpages and 0 bilingual identities**.
- **Exact URL-set equality PASS** between those 964 webpages and the two cached EN Event sitemap shards: zero missing, extra or duplicate URLs. This proves that subset, not whole-site completeness.
- 963 of the 964 English Event records initially had HTML. An empty body was kept distinct from an absent counterpart. Separately recorded, paced public GETs supplied missing evidence; offline DSL replay continued to block unrecorded requests.
- The verified 962-row candidate CSV and its documented unmatched FR URL establish the operator's 963-FR subset. Shared images, lastmod and XML order were never sufficient pairing authority.
- Historical Wringer FR shards also total 963, but **29 URLs differ in each direction** from the current operator subset. Those populations must not be conflated.

## Completed 150-pair lifecycle

The cohort was selected deterministically from pairs with reciprocal own-page publisher links, independently equal normalized Dates, existing English ownership and no positive past-event markers. URI extraction used the publisher's actual XML language relationship to find the existing English owner; it did not mint replacement Event identities from the expected-answer list.

| Observed stage | EN pages retained | FR pages added/retained | Distinct Event identities | Correct cohort pairs | Duplicate language owners |
| --- | ---: | ---: | ---: | ---: | ---: |
| EN only | 964 | 0 | 964 | 150 expected owners retained | 0 |
| Bilingual, FR default | 964 | 150 | 964 | 150 | 0 |
| FR only discovery | 964 | 150 | 964 | 150 | 0 |
| Bilingual, EN default | 964 | 150 | 964 | 150 | 0 |
| Return to EN only discovery | 964 | 150 | 964 | 150 | 0 |

**PASS in every observed stage:** existing English webpage IDs, URLs, RDF identities and archive dates; all existing Event Statement cache/status/manual/selected values; exact expected pairing; no new logical Event identities. A repeated import created no duplicate webpages. The disposable trial rolled back successfully.

Single-language discovery retains inactive counterpart records and history. The trial stopped queued asynchronous Event-refresh jobs; it therefore proves pairing/import and preservation, **not** a complete bilingual refresh of every property or successful whole-site publication.

A subsequent run added real-data adversarial cases: swapping two pairs with identical Dates before French creation, and adding an undated pair without a past marker. Its final result was not retrieved before the environment outage: **INCONCLUSIVE**, not PASS. Focused regression tests for contradictory links did pass.

## Dates findings and safe corrections

The original staging Dates DSL and the QA copy's selected Source #10832 are different; their results must not be combined.

Against the 964 English pages, including the separately labelled missing-body supplement:

| Algorithm | Parseable Dates | Empty Dates | Malformed nonempty results |
| --- | ---: | ---: | ---: |
| Existing QA global pairing/year-window DSL | 272 | 690 | 2 |
| Performance-row recipe | 298 | 666 | 0 |

Parseability alone is insufficient: the QA algorithm also extracted a recommendation's 2026 date instead of the Event's 2025 performances. Its 2026–2027 filter broke two Events with 2028 performances. The row recipe reads complete performance rows, handles additional CSS classes and either node order, has no year window, and aborts incomplete or ambiguous rows. Regression fixtures cover these cases, French 24-hour times and English a.m./p.m.

On the initial 962-candidate historical FR replay, the existing DSL produced 272 parseable results and the row recipe 296; 29 documents lacked matching historical evidence. Later live supplements were kept separate. Six independently extracted FR/EN performance lists disagreed and were held for review rather than treated as expired or silently copied.

## Safeguards preserved in this commit

- Date probes record language-link evidence from the same fetched page. PdA automatic pairing requires valid reciprocal links; matching Dates cannot override a publisher-declared mismatch.
- Older PdA Date evidence without the required links is rechecked for automatic pairing.
- Unicode publisher IRIs are normalized to their encoded URL representation without guessing translated slugs.
- `uri="footlight"` and native QA URI handling accept valid percent-encoded keys verbatim, preserving existing URI bytes, and reject malformed escapes.
- Missing Dates still cannot create a permanent exclusion. Existing past-event marker and retry rules remain intact.

The earlier completed ordinary FR import trial classified **705 positive-marker past exclusions and 17 review holds** from its historical 963-URL inventory. It verified unknown Dates were not excluded, receipt expiry caused rechecking, confirmed-past deletion did not cause reappearance, repeat import was idempotent, and existing Statement history survived. These are evidence-backed historical classifications, not target totals for another snapshot.

## Published-baseline reconciliation and unresolved exports

All 218 PdA and 98 Cogeco frozen roots were retained in the accounting.

| Site | Frozen roots | Snapshot publishable | Both | Frozen only | Snapshot only |
| --- | ---: | ---: | ---: | ---: | ---: |
| PdA | 218 | 202 | 198 | 20 | 4 |
| Cogeco | 98 | 97 | 97 | 1 | 0 |

PdA's 20 frozen-only identities consist of 16 absent from the snapshot and four stored Events failing Dates publishability; one of those also lacks usable Location. Cogeco's differing identity is absent from its snapshot. Publication timestamps remain unknown, so timing is a possible explanation, **not a proven cause**.

Four PdA snapshot-only EventSeries fail the original exporter:

| Identity suffix | Starts | Locations | Unresolved condition |
| --- | ---: | ---: | --- |
| bach-entre-ombre-et-lumiere | 2 | 3 | Ambiguous venue reconciliation candidates |
| louis-jose-houde-jusqua-fin-labeaute | 13 | 2 | Multiple venues without per-performance assignment |
| morin-leroux-arts-vivants | 5 | 2 | Building/room reconciliation alternatives, including a manual addition |
| semaine-relache | 5 | 2 | Multiple venues without verified performance mapping |

These remain **FAIL**, not accepted legacy exceptions. The QA copy independently has 11 pre-existing EventSeries conversion failures among 68 publishable identities; that is a different population.

Earlier completed original-versus-migrated graph comparisons had zero missing/extra triples for both sites. Frozen-versus-snapshot comparisons remained **FAIL**: PdA 1,109 missing / 313 extra triples, Cogeco 113 / 37. They were identical before and after migration, so they were not introduced by that migration. Final-tree graph validation remains **INCONCLUSIVE**; a partial component union is never represented as a successful complete export.

## Validation actually observed

The local focused guard run completed **58 tests, 378 assertions, 0 failures/errors/skips**:

```sh
bundle exec ruby bin/rails test \
  test/services/resource_lists/coordinated_refresh_test.rb \
  test/services/resource_lists/event_dates_probe_test.rb \
  test/services/dsl/resource_list_shortcuts_test.rb \
  test/services/resource_lists/qa_copy_uri_list_shortcut_test.rb \
  test/services/resource_lists/place_des_arts_recipe_test.rb \
  test/services/resource_lists/paired_event_link_audit_test.rb
```

Use a guarded isolated test DB and `DISABLE_SPRING=1`. These results precede the outage; they are not a claim of a full CI run on this GitHub commit.

JavaScript: **42 passed, 0 failed** using `node --test test/javascript/*.mjs`. The package's direct esbuild command passed using the existing dependencies.

An earlier broader implementation run passed 3,184 Rails tests / 20,242 assertions with one existing ticket-extraction drift skip. It does not validate the final guard changes. The final full run was restarted using `bundle exec ruby bin/rails test 'test/**/*_test.rb'` to reuse the setup and avoid an unnecessary Yarn installation; its outcome was not retrieved. Final autoload, complete graph comparison, final private report bundle and post-commit full verification remain **INCONCLUSIVE / NOT RUN**.

PR #31 must remain draft. No merge, deployment or publication is authorized by this checkpoint.
