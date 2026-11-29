# General read-only Check pairing — selected ResourceList caches

> This document records its original implementation tranche. For the current
> combined branch, capabilities, verification and remaining release gates, use
> [the consolidation guide](resource-list-pairing-consolidation.md). Older
> branch commands and pending-test notes below are historical.

This tranche extends draft PR #20. It adds a **GET Check pairing** link to
ordinary Website pages in development, test and staging. Production returns 403.
No new Event Webpages are created and no Source, Statement, Job, RDF URI or
Artsdata data is changed.

## Where to open it

On the **destination Website** in Condenser, select **Check pairing
(read-only)**. A ResourceList owned by a separate `*-RList` Website that
declares `discovery_target_website_id` is included in the destination
Website's audit, not silently attached to a similarly named site.

- **Before AddWebpages:** read saved, selected EN and FR `Webpage URL List`
  statements; display full URLs in their stored order. No event Webpages are
  required. When selected `URI List` outputs are present and compatible,
  also group candidate rows by the cached URI values.
- **After AddWebpages:** compare exactly the same cached lists; supplement
  event URLs with existing destination-website RDF URIs and selected, ok/updated
  Title statements. Missing titles do not remove rows or cause fetches.
- **Between stages:** some URLs may have stored Titles and others not.
  This does not affect row alignment.

Natural comparison is **visual-only**. A shared value in cached `URI List`
is a candidate grouping key, **not independent verification** of event
translations. A conflict between existing stored RDF URIs is flagged.

The UI displays origin ResourceList URLs, page IDs, cached timestamps,
unavailable evidence, and before/after annotations. It does not refresh
anything and intentionally never claims a complete live calendar inventory.
Within each ResourceList, source array order is preserved; numbered
`?page=N` and `/page/N` ResourceLists are sorted numerically; other
configured page order is a heuristic and must be visually reviewed.

## Required inputs and limitations

- Selected URL List outputs on at least one EN and one FR ResourceList
  associated with the chosen destination Website (including linked
  discovery-target ResourceLists). Missing or invalid evidence yields an
  explicitly unverified result.
- URI List is optional for natural-order checks. Missing, malformed, or
  badly skewed URI List refreshes disable keyed comparison without suppressing
  otherwise valid URL lists.
- The first generic UI is EN/FR, read-only, staging/development/test only,
  with no operator-supplied XPath key expression, CSV export, search,
  pagination/virtualization, or targeted event-page fetching yet.
- Large sites and multi-ResourceList page ordering require continued work
  on pagination completeness and audit usability. Do not use visual row
  adjacency for import, archival or automatic RDF minting.
- This audit relies on **stored selected** ResourceList values. If they are
  stale or were extracted under changed configuration, refreshing and
  validating them is a separate explicit operator workflow.

## Focused tests (pending operator run)

```bash
git fetch origin
git switch feat/check-pairing-stored-audit
git pull --ff-only origin feat/check-pairing-stored-audit

bin/condenser --db footlight_condenser_keyed_qa_test --rails-env test test \
  test/integration/stored_pairing_audit_test.rb \
  test/services/resource_lists/pairing_comparison_test.rb \
  test/services/resource_lists/danse_danse_keyed_preview_test.rb \
  test/integration/danse_danse_pairing_preview_test.rb
```

The earlier focused PR #20 suite was user-reported passing, but this **new
general website entry point and tests have not yet been verified**.
