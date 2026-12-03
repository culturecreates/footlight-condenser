# Pairing audit operator navigation — review tranche

> This document records its original implementation tranche. For the current
> combined branch, capabilities, verification and remaining release gates, use
> [the consolidation guide](resource-list-pairing-consolidation.md). Older
> branch commands and pending-test notes below are historical.

Base: `feat/check-pairing-stored-audit` (draft PR #21). This is **read-only QA UI**. No pair decisions, new event pages, RDF identity, selected Statement, ResourceList or Artsdata data are written.

## What this adds
- Search both comparison modes by URL, saved selected Title, candidate URI key, source page or stored RDF URI.
- Issue-only filters for missing counterparts, ambiguous/unkeyed groups and existing identity concerns.
- Per-mode 50-row server-side **presentation** pages, with independent total/filtered counts and a filtered CSV export.
- Explicitly mark natural-order RDF disagreement as a **positional observation**, not an established translation conflict.
- Preserve the full underlying comparison array for filtering/CSV. Current implementation still materializes all rows in memory, so this is bounded HTML rendering **not** backend streaming/virtualization. The existing 250 ResourceList input cap is unchanged.
- Spreadsheet formula escaping for exported fields such as event Titles.

## Verification
Run against a disposable test database on this branch; not a staging/production database:

```bash
bin/condenser --db footlight_condenser_keyed_qa_test --rails-env test test \
  test/services/resource_lists/pairing_audit_table_test.rb \
  test/integration/stored_pairing_audit_test.rb \
  test/services/resource_lists/pairing_comparison_test.rb
```

The above tests were added but have not been executed in the assistant environment. Inspect staging UI with the actual saved Danse Danse, Cogeco and large Place des Arts ResourceList captures. Check URL/Title rendering, keyboard usability, CSV, and empty searches.

## Known issues / separate delivery gates
- This is not operator approval, permanent pairing override or reversible correction; issue #18 is not complete.
- No trustworthy Upcoming/Past filtering without reviewed extracted event Dates; `Webpage.archive_date` defaults to next year and is not suitable for historical classification.
- No independently established complete EN/FR crawl or scheduled coordinated refresh.
- No existing-ID reconciliation or approval gate for new bilingual Event creation.
- No authoritative dynamic ResourceList import. Existing site-specific DSLs and last-good snapshots must remain unchanged.

Do not merge this branch to production until regression/parity review; parent PR #21 and its stacked dependencies remain draft.
