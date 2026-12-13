# Multi-Event evidence review

Open **Event review** in a Website's context navigation (`/websites/:website_id/event_reviews`). This is an administrative pilot under existing authentication, not a substitute for individual accounts and Website-membership authorization. It uses the canonical Event identities and existing Health/effective-selection contracts. No publisher fetch, remote cache lookup, extraction execution or publication occurs when opening the grid/inspector or saving an assessment.

## Review process

1. **Triage and sample the saved population.** Overview aligns Title, Dates, Location and Price. Focus a configured Property to compare that field across Events. Start with several ordinary cases for each Source/language, then include empty/failed results, exceptional page layouts and known corrections; do not inspect only the statistical outliers. This is coverage-oriented human sampling, not a statistical estimate of accuracy. Current, historically confirmed and time-unresolved records stay distinct. The bounded Health population and incomplete scope are reported explicitly. Missing Dates never prove expiration.
2. **Check the capture.** Compare evidence opens inert text and structured-data blocks from local saved HTML, with original/final URL, HTTP status, authentic observation/attempt times, provider and SHA-256. HTTP 200 alone cannot establish the right Event or complete content. Retained HTML after HTTP 404 remains historical evidence. Cache absence is inconclusive, never an empty extraction. Text inspection does not reproduce layout, execute scripts or load images. A live publisher link is explicit, separate evidence, not an automatic request.
3. **Check extraction fidelity.** Compare the saved effective value with the captured content, FR/EN representations and Source definition. Exact primary-document provenance is reported when available, including mismatch and incomplete dependencies. Legacy/missing provenance does not acquire an invented execution proof. A missing publisher venue, broken JSON-LD or an exceptional page can explain a legitimate missing result; syntax alone does not establish semantic correctness.
4. **Check intentional improvements.** Saved linked-entity context can support inspection, but a common name or reconciliation score does not establish the right venue. Verify address/locality and an independent reference. Keep automatic reconciliation policy distinct from explicit human decisions. Existing entity review tools remain the correction path.
5. **Record the finding.** Classify faithful extraction, supported correction/enrichment, publisher defect, extraction mismatch, exceptional page or inconclusive evidence. Record capture confidence separately. Positive findings require a successful local capture, unambiguous selected ownership, a capture check and reference; supported improvements need a substantive explanation. The reviewer is explicitly a self-declared label under current shared authentication, not a verified user identity.
6. **Investigate or correct through the existing workflow.** An assessment does not clear technical `missing`/`problem`, change a value/manual choice, merge identities or permit export. Publisher defects go to the publisher; exceptional layouts/DSL defects to administrators; uncertain entity matches to existing reconciliation review. Never hide an issue simply to make a queue green. For an authorized correction: retain the original finding, reproduce against the same document, check an unaffected representative, save explicitly, refresh only the affected Statement(s), then recalculate Health and inspect RDF.

Use the finding filters for missing, changed, failed, ambiguous and unavailable evidence. Assessment filters distinguish unassessed, same-version, stale and recorded unresolved findings. An unchanged positive assessment needs no duplicate receipt; an inconclusive or negative finding stays available for investigation. **Next value** opens the next comparison without selecting or saving it. Position restoration preserves scrolling, never inspection tokens or selections.

Record multiple diagnoses where causes coexist, and distinguish meaning-preserving normalization, supported added information, irrelevant text removal, verified correction, unsupported assumptions and lost meaning. Publisher content, capture, raw/transformed execution and the effective saved/manual value are separate layers. An extraction error can faithfully describe a publisher deficiency; faithful extraction does not itself satisfy missing publication requirements.

### Shared properties and optional bilingual evidence

For a language-neutral Property, assess fidelity against the authoritative default-language representation. A difference on a secondary-language page is supplementary publisher evidence; it does not require parity for publication readiness or create mandatory review work. Optional independent comparison can inform a future default-language change. Keep genuine selected-ownership conflicts and manually reviewed choices protected. Translated Title/Description values retain their own language-specific review.

The Danse Danse Gauthier secondary Date difference is advisory, with no current publication impact: the selected French Dates are authoritative and correct. Do not initiate a correction or further investigation solely for that optional diagnostic difference.

### Start from Health

Use **Review Events** on an applicable Health issue or its affected-population page. The review uses that complete canonical population before pagination, retaining Website, Source, Property and page scope; an empty Health scope remains empty. Return navigation labels the recalculated Health population explicitly. Technical Statement drilldowns remain available. Scope is never reconstructed from an unrelated search term or a proposed ResourceList identity.

## Batching and evidence currency

### Simultaneous visual comparison

**All fields: visual comparison** opens the default-language saved capture next to the effective selected values. Retained-value correspondences from mappable XPath/CSS fields are highlighted simultaneously: vivid borders on all matched elements correspond to the extracted field cards' background colors. The same Property keeps its color across languages, with textual labels so color is not the sole identifier. Both language values remain readable; opening the second page is optional. Shared/language-neutral fields map only to the Website's default language; language-specific Sources map only to their own page. The optional secondary capture does not duplicate shared-field highlights.

Metadata and known hidden matches appear in a thin collapsed **Metadata** rectangle in Condenser's trusted panel outside the publisher iframe, grouped by Statement/Source with matching colors and links to the corresponding value. Publisher CSS cannot hide that panel. Matched input excerpts remain readable when a visible projection is unsuitable. Missing/invalid selectors, fixed/manual values, Ruby/JSON transformations and other-document Sources remain explicit. Selectors are a diagnostic projection of current Source definitions onto the saved document, not proof of the historical execution. Input borders do not certify a transformed final value. The preview preserves embedded styles but strips scripts, remote assets, navigation, frames and active forms; an empty iframe sandbox plus an early restrictive CSP isolates the captured HTML. Saved CSS can still hide structurally matched publisher elements: an outlined-node count is not a visible-content or capture-completeness certificate. Visual layout is approximate, not a live screenshot. Missing captures, provisional identities and bounded-resource limits remain inconclusive.

Select only compared field values, at most 50 on the current page. A common note/reference must apply to each value; split different causes into separate batches. Selection cannot silently expand to all matching pages or all fields of an Event. All targets bind to the inspected Statement/Source/library/identity/counterpart/document/linked-metadata versions. Changed/expired evidence rejects the complete batch; exact request-key retries return the original receipts. Saved human findings are versioned history, not a perpetual claim of current correctness. Existing deletion semantics null references while preserving the original target snapshot.

## Odd-one-out finishing tool

Use **Odd ones out only** after checking capture/Source readiness. Compare like-for-like Source/language cohorts before search and pagination. Manual values, known failures and malformed/unmeasurable structured results are excluded rather than counted as zero. At least five measured values are required for statistical flags.

The panel reports sample/exclusion counts, median, middle-half range, mean and population standard deviation. Count spikes use an upper quartile fence with a one-entry tolerance and the requested mean ± 2σ signal. Length spikes use the greater of median + six median absolute deviations, three times median, and 200 characters. An isolated empty saved value is a prompt only when comparable Events normally contain the Property and its absence is not expected. Nested empty arrays such as `[[]]` have zero statistical values; nonempty entity tuples retain entry cardinality. Entity wrapper entries count as entries, not their nested array items or number of linked URIs.

Flags are not defects: EventSeries may legitimately contain many Dates and optional fields may be empty. Uniform optional emptiness is a once-per-Source/language observation, not an Event defect. Uniform required emptiness remains a systemic operational problem with affected-Event counts. Repeated Title/Description values, short descriptions and scalar Price extremes provide additional prompts; arbitrary structured price ranges and mixed currencies remain unqualified. A consistently wrong Source producing plausible values can evade every pattern check. No percentages or statistical labels certify truth, extraction completeness or publisher catalogue coverage.

## Relevant signals and additional documents

Operational problems, saved changed statuses, statistical anomalies, human findings and Source observations stay separate. They overlap: do not sum them into an attention score. Cohort details show empty/nonempty Event counts and exclusion causes. A technical failure stays visible behind a valid retained or manual value. Grid values open the inspector directly; identical bilingual Title text can collapse while its assessment targets remain separate.

The hybrid mapper recognizes only bounded literal filtering/normalization patterns, without arbitrary Ruby execution. Retained values refine structural inputs; metadata/structured data may have supplementary visible corroboration. Each correspondence has an explicit kind and confidence. Approximate/unfiltered candidates remain diagnostics. Colors locate inputs; they do not certify correctness, independent truth or timezone/image fidelity.

Price, Event Type or another Property can originate on a second or third page. **Additional saved inputs** reuses the same comparison workspace when an owned Statement's retained-value receipts resolve to an authenticated local capture. Exact URL identity, body fingerprint and Website cache namespace are required; failed-attempt-only receipts cannot explain retained values. Input status/time/provider are preserved and included in evidence versions. Additional-page matches are labelled corroborating, because current receipts do not bind selectors to execution steps. Missing/changed inputs remain INCONCLUSIVE; nothing follows links, evaluates URL expressions or fetches a page. Old Gaspé/Cultur3R records lacking dependency receipts cannot acquire a reconstructed chain by guessing.

A script-disabled preview may retain a publisher loading veil. Only recognized empty/Loading-labelled covers are hidden in the inert projection, with a notice; original captures, meaningful challenge text and matched content remain unchanged. This does not certify capture completeness.

R16/R17 results and limits: [acceptance assessment](qa/content-review/r16-r17-acceptance.md), [machine report](qa/content-review/r16-r17-acceptance.json). Cultur3R's removed category selector is an operator-confirmed Source-contract failure; optional emptiness and `updated` status are distinct from meaningful extraction success. No per-site placeholder heuristic alters Statements or publication.

## Verification

Use the guarded runner on a disposable matching test database:

```sh
bash script/run_local_tests.sh --db footlight_condenser_event_review_test --pgport 5433 -- test/services/event_reviews test/queries/event_reviews test/controllers/event_reviews_controller_test.rb test/integration/harmonized_ui_inventory_test.rb
node --test test/javascript/event_reviews_test.mjs test/javascript/table_density_test.mjs
```

`script/event_review/seed_browser_fixture.rb` refuses any database other than the explicitly disposable `footlight_condenser_event_review_ui_test`, separate from the regression database. It creates synthetic bilingual publisher evidence. `script/event_review/browser_acceptance.mjs` drives a real installed Chromium against loopback Puma and blocks every external request. It verifies identity grouping, inspection-gated selection, inert malformed-JSON evidence, actual POST/redirect, outlier filtering, density and narrow layout. Set `EVENT_REVIEW_FIXTURE` to the seed JSON, `EVENT_REVIEW_ORIGIN` to the loopback server, and `BROWSER_EXECUTABLE` or `QA_CHROMIUM_MODULE` to an existing browser. Optional report/screenshot paths are `EVENT_REVIEW_BROWSER_REPORT` and `EVENT_REVIEW_SCREENSHOT`.

Production content-manager deployment remains contingent on named-user authorization. This feature does not complete live capture certification, rendered-page comparison, image galleries, provider validation, automated Source repair or historical published-RDF parity.


For repeatable browser acceptance, prepare a new disposable test cluster/database with matching schema and assets first. Never point these scripts at a restored operational database. The fixture/server guards require the exact `_ui_test` database name. Set `RAILS_ENV=test`, `FOOTLIGHT_CONDENSER_DB_TEST=footlight_condenser_event_review_ui_test` and local PostgreSQL connection variables, then:

```sh
# Assumes a newly created empty disposable database, with schema already loaded.
bin/rails runner script/event_review/seed_browser_fixture.rb > /tmp/review-fixture.json
bundle exec ruby script/event_review/fixture_server.rb
```

In another terminal with the same environment (or the same execution namespace), run:

```sh
EVENT_REVIEW_FIXTURE=/tmp/review-fixture.json \
  EVENT_REVIEW_BROWSER_REPORT=/tmp/review-browser.json \
  EVENT_REVIEW_SCREENSHOT=/tmp/review-browser.png \
  BROWSER_EXECUTABLE=/path/to/installed/chromium \
  node script/event_review/browser_acceptance.mjs
EVENT_REVIEW_FIXTURE=/tmp/review-fixture.json \
  bin/rails runner script/event_review/verify_browser_fixture.rb
```

Stop the fixture server afterward. Commit the implementation before qualification: the fixture records source/tree IDs and working-tree cleanliness, the verifier rejects source changes during the run, and the browser report saves completed checks incrementally, including failure diagnostics. Browser web security stays enabled; a serverless bundle's disabling flag is removed. External browser/server requests are blocked. The optional browser-module setting is an alternative to `BROWSER_EXECUTABLE`, not a dependency installed by the harness.

See [the source-pinned acceptance record](qa/event-review/acceptance.md) for observed results and the preserved limitations. These synthetic results do not certify frozen published RDF parity or a real publisher's capture completeness.

## Real saved-evidence acceptance

The [December 12 real-data assessment](qa/content-review/acceptance.md) and [machine report](qa/content-review/acceptance.json) extend that earlier synthetic checkpoint. The [ledger](qa/content-review/ledger.json) identifies exact qualifying revisions; do not substitute results from another implementation. Human efficiency/accuracy remains pending under the [counterbalanced protocol](qa/content-review/efficiency-protocol.md).

Restore the immutable reduced dump only into a **new** local `footlight_condenser_review_original`, make it read-only, then clone `footlight_condenser_review_work`. Apply current additive migrations only to the work copy, quarantine all schedules/monitoring and install the existing reduced-fixture omission guard. Preserve the original/frozen RDF evidence. These preparation operations are deliberately separate from the read-only entry point and must never target an existing development, staging or production database.

With the original/work pair prepared and PostgreSQL17 running locally:

```sh
RAILS_ENV=development FOOTLIGHT_CONDENSER_DB_DEV=footlight_condenser_review_work \
  PGHOST=127.0.0.1 PGPORT=5548 PGUSER=agent \
  REVIEW_OUTPUT_DIR=/tmp/content-review-results \
  REVIEW_SNAPSHOT_RDF_DIR=/path/to/original-snapshot-rdf \
  REVIEW_FROZEN_RDF_DIR=/path/to/frozen-published-rdf \
  bash script/content_review/run_saved_evidence.sh
```

Unset `DATABASE_URL`/connection overrides. Commit the harness before qualification. The entry point records source/tree/runtime, denies ordinary network/subprocess activity, uses read-only transactions and saves each stage separately. Existing CachedRun diagnostics use the established no-fetch sandbox. A stage completing is **EXECUTED**, not a claim that every comparison passed; inspect individual FAIL/INCONCLUSIVE results. The entry point performs no restore, reset, Source correction, discovery or publication.

`closed_loop.rb` and `optional_absence.rb` are separate, explicit disposable-copy experiments. They are not part of the read-only driver and must not be run blindly against already corrected fixtures. Preserve failed attempts, their pinned source and their evidence rather than erasing them. Browser provenance can be supplied as `REVIEW_SOURCE`, `REVIEW_TREE` and `REVIEW_WORKING_TREE_CLEAN` by a checked shell wrapper so an offline Ruby guard need not permit Git subprocesses; verify the shell source/tree before and after the experiment.

For the controlled second/third-page browser case, replace the synthetic seed command with `bin/rails runner script/content_review/multipage_fixture.rb` in the same explicitly disposable UI database. Provide exact `REVIEW_SOURCE` and `REVIEW_TREE`, then pass its JSON as `EVENT_REVIEW_FIXTURE` to the existing browser driver. The test verifies saved-value Price correspondence, unrelated-price rejection, absent categories and sandbox isolation. It does not run the complex publisher DSL or qualify historical ticket-page replay.

## Principal content review (R17.3)

The visual review starts with ten compact groups: Title, Photo, Description, Location, Dates, Type, Status, Attendance, Performer and AggregateOffer URL. Identical bilingual values share a preview without combining their assessment targets. Shared-language Properties use the Website default; supplementary shared-language rows remain in the advisory disclosure. Property colors and publisher outlines remain simultaneous. Dates display count/range/times and irregularities; offers group their URL, Price and related fields; saved linked names appear directly.

Use Full text, All dates, All names or Offer details before assessing complete values. Initial clipped previews keep assessment targets disabled; opening full content enables only that group's targets. Select inspected values includes only enabled values. Missing required values, optional/expected absence, unavailable evidence, manual protection and extraction failures with retained values remain distinct. Capture-level transport warnings appear once in Capture evidence, with field-level failures retained.

Photo thumbnails require locally saved, successful, bounded raster evidence. An image URL alone does not supply a thumbnail; no remote request or cache-or-fetch fallback runs. Source/raw values, RDF URIs, provenance, mapping diagnostics and other recorded input documents remain accessible in each group's inspection disclosure. Secondary Properties remain outside the initial principal area.

[The R17.3 report](qa/content-review/r17-3-acceptance.md) records actual screenshot inspection at 1920×1080 and 3840×2160, exact source/fingerprints, full regression and non-mutation evidence. This scoped layout acceptance does not retire the administrative-pilot authorization, independent human qualification, historical ticket-chain or published-RDF blockers.

## Simultaneous visual verification (R17.4)

The visual inspector starts in compact publisher-preview mode. **Show original layout** immediately restores the sanitized saved layout; **Use compact preview** restores the compact projection. Neither mode is a live publisher page. Known unavailable players/empty reserves and nonmatched navigation can be folded; short captions remain visible. Protected matches and meaningful fallback content remain. Unknown structures may still take space. Neutral Preview adjustments explain layout changes separately from transport/extraction failures.

Drag the pane divider or focus it and use Left/Right arrow keys. Its constrained width and compact preference are remembered locally; Reset panes restores defaults. Publisher scrolling is independent of extracted content and does not move the assessment form at scroll boundaries. At larger viewport heights, descriptions, available raster thumbnails and daily schedules expand while keeping the ten principal groups visible. Short values do not acquire invented content to fill space.

Dates group identical daily schedules, preserving each exact time/offset, duplicate count, gaps and exceptional times. All dates exposes the exact saved entries. Named entities show the saved linked label separately from publisher input; a possible biography/name mixture is advisory and never silently corrected. AggregateOffer groups its saved type, Tickets, Price and qualifiers; missing type/currency is not inferred. Full inspection remains required before assessing a complete value; a visible preview alone does not enable assessment.

Enable the additional browser measurements with `REVIEW_SIMULTANEOUS=1` when running the existing real `above_fold_probe.rb` or controlled `above_fold_fixture.rb`. Use the existing loopback fixture server and `script/event_review/browser_acceptance.mjs`; run `verify_above_fold_fixture.rb` after the controlled case. Runtime source/tree and clean-tree pins are mandatory. Both resolutions save compact/original PNGs and raw geometric measurements; actual image inspection is a separate acceptance record, not a DOM-only assertion. See [R17.4 acceptance](qa/content-review/r17-4-acceptance.md) and its [machine report](qa/content-review/r17-4-acceptance.json) for exact results, commands, evidence and remaining limits. Existing real ticket-chain, authorization, human qualification and RDF obligations remain in force.
