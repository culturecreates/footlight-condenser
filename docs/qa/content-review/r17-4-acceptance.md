# R17.4 — simultaneous visual verification

Scoped presentation and saved-data preservation: **PASS** at `923201fc03c65cbe3ab0765e311c570496e58e77`. PR75 remains draft against PR74's integration branch. Content-manager rollout remains **INCONCLUSIVE** for the existing authorization and independent human-validation obligations. This report does not qualify extraction accuracy or historical RDF parity.

## Result

All ten principal groups remain identifiable, with their complete initial previews/disclosures above the fold, at 1920×1080 and 3840×2160, page scale 1/DPR 1 and primary text ≥16px. Six ordinary saved Events across Danse, PdA, Cogeco, Gaspé and Cultur3R plus two controlled cases were exercised at both resolutions. Actual PNG inspection covered 16 compact views and two original-layout views; native-pixel 4K crops expose readable details. Regenerated images at the final test-only checkpoint are byte-identical to the inspected 82c89926 images. The application, configuration and browser harness did not change between those commits; fresh runtime checks and full tests were nevertheless executed at the final source.

Compact preview folds recognized unavailable media/empty reserves and nonmatched navigation, bounds unavailable image boxes and reflows empty responsive image reserves. Matched nodes, content/order, short media captions and meaningful fallback content remain. An immediate original-layout switch restores the sanitized original projection. Layout adjustments appear as neutral diagnostics; genuine HTTP404 and missing/failed extraction remain distinct. Sandbox, opaque origin, CSP, disabled scripts and blocked external requests hold in both modes.

The pointer/keyboard divider remembers a bounded numeric pane share; compact preference also stays in local browser storage. Publisher scrolling, including real wheel input at boundaries, does not scroll the extracted pane or surrounding assessment form. Description and available raster previews expand with height. Dates group identical exact daily schedules while retaining multiplicity, gaps, offsets, exceptions and raw expansion. Linked entity labels remain separate from publisher input; unstructured contaminated names are flagged rather than guessed or rewritten. Offers display saved type, Price and qualifiers together. Unknown type/currency is not inferred.

## Amount available without scrolling or clicking

Counts below are **bounded geometric word proxies within mapped publisher regions**, compact versus inert sanitized original at the same resolution. They are not token-perfect semantic correspondence, a comparison with a live page, or a human speed measurement. An outline around an unavailable image can count as a region while contributing zero words. The last column counts visible extracted Description preview words at 1080p→4K; language prefixes/formatting can be included.

| Saved Event | Publisher words at 1080p: original→compact | Publisher words at 4K: original→compact | Extracted Description at 1080p→4K |
|---|---:|---:|---:|
| Danse | 0 → 22 | 0 → 211 | 28 → 404 |
| PdA single | 0 → 26 | 0 → 98 | 24 → 97 |
| PdA 16 performances | 0 → 2 | 0 → 2 | 26 → 299 |
| Cogeco | 0 → 6 | 6 → 279 | 24 → 259 |
| Gaspé | 0 → 0 | 30 → 30 | 19 → 19 |
| Cultur3R | 0 → 0 | 0 → 99 | 26 → 93 |

All principal values stay anchored while the publisher pane scrolls. Danse exposes 22 publisher-region words at 1080p and 211 at 4K; its extracted bilingual descriptions expand from 28 to 404 visible words. Cogeco improves from 6 to 279 publisher words at 4K. The ordinary PdA series exposes all four saved daily schedules at 4K, while 1080p explicitly summarizes remaining schedules. The controlled 26-performance case retains duplicate 00:07:03 entries and a decoded thumbnail that grows on 4K.

The zeros are real limits. Gaspé's unstructured navigation still fills the initial 1080p publisher view. Cultur3R retains a Photo region there but no mapped text until scrolling; 4K exposes 99 words. Conservative compaction preserves unknown structures instead of hiding potentially useful evidence. Short real descriptions can naturally leave unused space after their full text is visible.

## Validation

- Guarded full Rails: **3,931 tests / 25,720 assertions**, 0 failures/errors, 1 existing skip; seed 6313; 307.003711s test / 314.572084s process; exit 0. Skip remains `test/services/dsl_contract_test.rb`'s known extraction-drift sentinel.
- JavaScript: **73 passed**, 0 failures/skips; exit 0.
- Focused recovered source 82c89926: 40 tests/346 assertions, 0 failures/errors/skips. Focused Photo/compact test correction: 18 tests/89 assertions, 0 failures/errors/skips.
- Final-source Chromium: **12 real + 4 controlled cases PASS**. Initial page/pane scroll 0; ten group previews fit; fonts ≥16px; all initial assessment targets disabled. Original/compact match text and order identical. Pointer persistence, reload, keyboard control, original switch and real wheel containment passed. Browser web security stays enabled.
- Original/work preservation: **50 original tables**, all original content rows/columns fingerprint-identical. The authorized `ar_internal_metadata.schema_sha1` update is excluded from the content fingerprint; no content record is exempt. Only three additive migration markers; 0 invalid constraints, 0 scheduled/monitorable sites, 0 controlled assessment writes. 187,309 Statements and 7,967 Webpages unchanged. The 569 intentional PdA omissions remain absent; original dump and prior RDF evidence untouched.

The earlier full run at 82c89926 failed one Photo test: it required absent CSS on an unrelated image, whereas compact sizing legitimately adds a style. The corrected test explicitly forbids a correspondence marker and outline there, verifies unchanged original projection, and retains exact metadata/outline counts and Location checks. No application behavior was changed to obtain a pass. Failed logs are preserved separately, not overwritten or relabelled.

The exact source/tree, app/test/config/db/lib/lock/harness fingerprints, commands, runtime, timings, logs, raw metrics, PNGs, SHA256s, completed image audit, preservation results and recovery wrappers are in evidence version 2. SHA-256 `32636b7a2c8b7eaab2fe6cdef8dc25294044d1255f947b127a00df3178dc2bea`, 12,702,861 bytes. Versions 0/1 and all R17.3/R16/R1–R15 evidence retain their original qualifications.

## Reproduction and recovery

Reuse the existing Ruby 3.4.12/Rails 8.0.2, Node 26.14, PostgreSQL 17 and Chromium 158 setup. Do not rebuild or restore over an existing database. The evidence includes the isolated local runtime wrappers; path-specific wrappers are not production tooling.

```sh
bash script/run_local_tests.sh --db footlight_condenser_content_review_test --pgport 5548 --pghost 127.0.0.1 --
node --test test/javascript/*test.mjs
```

Run only against the explicitly disposable guarded test database, with its actual isolated connection settings.

For read-only real browser acceptance, set the prepared work DB and offline guard, source/tree pins and `REVIEW_SCREENSHOTS`, then run `REVIEW_SIMULTANEOUS=1 bin/rails runner script/content_review/above_fold_probe.rb`. Serve with the existing `script/content_review/fixture_server.rb`, `PGOPTIONS='-c default_transaction_read_only=on'`, offline Ruby guard and loopback browser. Pass its fixture JSON as `EVENT_REVIEW_FIXTURE` to `node script/event_review/browser_acceptance.mjs`. The real wrapper verifies clean source/tree before and after.

For controlled UI acceptance, use the separately guarded `footlight_condenser_event_review_ui_test`, set `REVIEW_SIMULTANEOUS=1`, seed with `script/content_review/above_fold_fixture.rb`, use the existing Event-review fixture server/browser, then run `verify_above_fold_fixture.rb`. These operations must never target the original/work evidence DB or operational DBs. The private wrappers preserve exact tested commands and service startup/cleanup. Preserve each result separately; do not reuse fingerprints from different source/configuration.

## Remaining limits

No live publisher/provider request, extraction/selected-value/publication change, operational write, merge or deployment occurred. The default-language page remains authoritative for shared Properties; secondary-language evidence is advisory. Photos in the real snapshot have URLs but no raster bytes; no image fetch/storage pipeline was added. Real Gaspé/Cultur3R second/third-page capture provenance remains unavailable. The saved PdA 16 versus publisher 23 count over a wider range, Gaspé 3-day description versus 1 performance and Cultur3R's removed Type selector remain existing observations/Source obligations. No automatic correction was performed.

Named-user/Website authorization, independent human precision/efficiency, historical ticket-chain acceptance and the pre-existing frozen-published-RDF parity FAIL / four PdA EventSeries failures remain separate blockers. This presentation work neither resolves nor recertifies them. Windows OS scaling, every publisher layout and arbitrary complex prices remain unqualified.
