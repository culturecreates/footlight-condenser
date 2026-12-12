# Multi-Event evidence review

Open **Event review** in a Website's context navigation (`/websites/:website_id/event_reviews`). This is an administrative pilot under existing authentication, not a substitute for individual accounts and Website-membership authorization. It uses the canonical Event identities and existing Health/effective-selection contracts. No publisher fetch, remote cache lookup, extraction execution or publication occurs when opening the grid/inspector or saving an assessment.

## Review process

1. **Triage and sample the saved population.** Overview aligns Title, Dates, Location and Price. Focus a configured Property to compare that field across Events. Start with several ordinary cases for each Source/language, then include empty/failed results, exceptional page layouts and known corrections; do not inspect only the statistical outliers. This is coverage-oriented human sampling, not a statistical estimate of accuracy. Current, historically confirmed and time-unresolved records stay distinct. The bounded Health population and incomplete scope are reported explicitly. Missing Dates never prove expiration.
2. **Check the capture.** Compare evidence opens inert text and structured-data blocks from local saved HTML, with original/final URL, HTTP status, authentic observation/attempt times, provider and SHA-256. HTTP 200 alone cannot establish the right Event or complete content. Retained HTML after HTTP 404 remains historical evidence. Cache absence is inconclusive, never an empty extraction. Text inspection does not reproduce layout, execute scripts or load images. A live publisher link is explicit, separate evidence, not an automatic request.
3. **Check extraction fidelity.** Compare the saved effective value with the captured content, FR/EN representations and Source definition. Exact primary-document provenance is reported when available, including mismatch and incomplete dependencies. Legacy/missing provenance does not acquire an invented execution proof. A missing publisher venue, broken JSON-LD or an exceptional page can explain a legitimate missing result; syntax alone does not establish semantic correctness.
4. **Check intentional improvements.** Saved linked-entity context can support inspection, but a common name or reconciliation score does not establish the right venue. Verify address/locality and an independent reference. Keep automatic reconciliation policy distinct from explicit human decisions. Existing entity review tools remain the correction path.
5. **Record the finding.** Classify faithful extraction, supported correction/enrichment, publisher defect, extraction mismatch, exceptional page or inconclusive evidence. Record capture confidence separately. Positive findings require a successful local capture, unambiguous selected ownership, a capture check and reference; supported improvements need a substantive explanation. The reviewer is explicitly a self-declared label under current shared authentication, not a verified user identity.
6. **Investigate or correct through the existing workflow.** An assessment does not clear technical `missing`/`problem`, change a value/manual choice, merge identities or permit export. Source defects go to the publisher; exceptional layouts/DSL defects to administrators; uncertain entity matches to existing reconciliation review. Never hide an issue simply to make a queue green.

## Batching and evidence currency

### Simultaneous visual comparison

**All fields: visual comparison** opens the default-language saved capture next to the effective selected values. Every mappable XPath/CSS field is highlighted simultaneously: vivid borders on all matched elements correspond to the extracted field cards' background colors. The same Property keeps its color across languages, with textual labels so color is not the sole identifier. Both language values remain readable; opening the second page is optional. Shared/language-neutral fields map only to the Website's default language; language-specific Sources map only to their own page. The optional secondary capture does not duplicate shared-field highlights.

Metadata and hidden matches are represented in an explicitly labelled strip, not falsely attributed to visible text. Missing/invalid selectors, fixed/manual values, Ruby/JSON transformations and other-document Sources remain explicit. Selectors are a diagnostic projection of current Source definitions onto the saved document, not proof of the historical execution. Input borders do not certify a transformed final value. The preview preserves embedded styles but strips scripts, remote assets, navigation, frames and active forms; an empty iframe sandbox plus an early restrictive CSP isolates the captured HTML. Visual layout is approximate, not a live screenshot. Missing captures, provisional identities and bounded-resource limits remain inconclusive.

Select only compared field values, at most 50 on the current page. A common note/reference must apply to each value; split different causes into separate batches. Selection cannot silently expand to all matching pages or all fields of an Event. All targets bind to the inspected Statement/Source/library/identity/counterpart/document/linked-metadata versions. Changed/expired evidence rejects the complete batch; exact request-key retries return the original receipts. Saved human findings are versioned history, not a perpetual claim of current correctness. Existing deletion semantics null references while preserving the original target snapshot.

## Odd-one-out finishing tool

Use **Odd ones out only** after checking capture/Source readiness. Compare like-for-like Source/language cohorts before search and pagination. Manual values, known failures and malformed/unmeasurable structured results are excluded rather than counted as zero. At least five measured values are required for statistical flags.

The panel reports sample/exclusion counts, median, middle-half range, mean and population standard deviation. Count spikes use an upper quartile fence with a one-entry tolerance and the requested mean ± 2σ signal. Length spikes use the greater of median + six median absolute deviations, three times median, and 200 characters. Empty saved values are explicit non-statistical prompts. Entity wrapper entries count as entries, not their nested array items or number of linked URIs.

Flags are not defects: EventSeries may legitimately contain many Dates and optional fields may be empty. Uniform empty output raises a separate systemic warning. A consistently wrong Source producing plausible values can evade every pattern check. No percentages or statistical labels certify truth, extraction completeness or publisher catalogue coverage.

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
