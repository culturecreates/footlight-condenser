# Check pairing — read-only QA preview (first tranche)

> This document records its original implementation tranche. For the current
> combined branch, capabilities, verification and remaining release gates, use
> [the consolidation guide](resource-list-pairing-consolidation.md). Older
> branch commands and pending-test notes below are historical.

**Branch:** `feat/check-pairing-readonly`, based on draft PR #14's
`feat/keyed-resource-list-alignment`. This is **not** a production importer,
not proof of authoritative pagination, and not a replacement for the
selected ResourceList statements. The first UI integration is available only
through the existing **Danse Danse shadow QA copy**.

## Available behavior

- `ResourceLists::PairingComparison` takes explicit ordered EN/FR page tuples,
  validated card records, a comparison mode, and optional metadata by URL.
- **Natural site order** displays each language's records in its own page/card
  discovery order. Adjacent rows are **visual hints, not accepted matches**.
  An insertion/missing row may shift the subsequent comparison.
- **Supplied key** groups records using `KeyedCalendarReview`; duplicate
  keys remain **ambiguous**, unmatched/unkeyed cards stay visible, and
  repeated identical URL+key observations retain page positions.
- The Danse Danse QA preview shows both modes in collapsible sections after
  one bounded read-only capture of its configured pages. The QA adapter's
  key is the existing site-specific URL last segment; no arbitrary new
  key expressions or production Source algorithms are executed.
- After import, optional **selected Title** and existing RDF URI metadata
  are looked up strictly from the QA website's own Event Webpages and
  selected, ok/updated Title Statements. Newly discovered URL rows are
  retained with no Title. No refreshes are triggered for missing values.
- Incomplete, invalid or extra capture pages are labelled unverified. The
  comparison sets `inventory_authoritative=false` and
  `import_authorized=false` unconditionally.

## Test commands (user environment)

```bash
git fetch origin
git switch feat/check-pairing-readonly
git pull --ff-only origin feat/check-pairing-readonly

bin/condenser --db footlight_condenser_keyed_qa_test --rails-env test test \
  test/services/resource_lists/pairing_comparison_test.rb \
  test/services/resource_lists/keyed_calendar_review_test.rb \
  test/services/resource_lists/keyed_pairing_validation_test.rb \
  test/services/resource_lists/danse_danse_keyed_preview_test.rb \
  test/integration/danse_danse_pairing_preview_test.rb
```

These commands are **pending user execution**. No local Rails environment
or database test result is claimed by this PR.

## Remaining before issue #18 is finished

- General website/ResourceList selection, input capture import and
  preview outside the Danse Danse QA-only adapter, still strictly read-only.
- Operator-selected card-relative key extraction where available,
  including sites without keys at all.
- Compact searchable table, issue-only filters, pagination/virtualization,
  and CSV/JSON export for large inventories.
- Explicit inventory terminal-page evidence from PR #15; no action based
  on missing URLs while pagination is unverified.
- Optional targeted reciprocal event-page audit using the established
  read-only component. No bulk network fetch.
- Full focused/integration test run and large real-capture replays
  (Danse Danse, Cogeco, Meridian), then confirmation that no selected
  Statement/Webpage/RDF/Artsdata data changed.

## Critical caveats

- A visual or keyed `candidate_pair` is not a verified translation.
- A selected Title is supporting operator evidence, **not** a pairing key.
- Different query parameters may identify genuinely different event pages.
- The existing `AddWebpagesJob`, RDF URI assignment, selected Statement
  refreshes and Artsdata/Databus exports are untouched.
- N-language UI and audits remain deferred (#19); current code stays EN/FR.
