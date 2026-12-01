# Dynamic discovery: one inventory for collection and bilingual verification

## Ordinary DSL-driven refresh and import

See [coordinated refresh](coordinated-resource-list-refresh.md) for the implemented
write path, resumable Dates checks, identity-preserving import, review holds and
Place des Arts setup. Missing Dates or archive dates alone never exclude a page.
Ordinary lists need no collection-plan JSON: their existing DSL supplies links
and order. The shared natural/keyed comparison and existing review journal feed
identity-safe association. Webpage acquisition and normal extraction proceed
independently of pairing confidence, including successfully emitted URLs from a
partial collection. Only additional traversal needs explicit configuration.

The historical pagination diagnostic contract below remains read-only and cannot
authorize imports. Its adapter restrictions apply to explicit extra traversal,
not ordinary DSL execution.

## Diagnostic collection on the integration branch

The **ResourceList test** page now offers an explicit **Test dynamic pagination**
form in development, test and staging. Existing configured-page tests and ordinary
scheduled refresh/import behavior remain unchanged. No migration is required.

The new path executes a real bounded collection, rather than an offline probe:

1. Validate optional additional traversal for relevant ResourceLists, including explicitly linked
   ResourceList websites. Pin the currently selected URL, URI and RDF Class Sources
   and expanded library instructions before fetching anything.
2. Fetch each observed page once through the normal fetch/cache pipeline, forcing
   a fresh successful response. Honor the page-wide rendering requirement; never
   substitute unrendered HTML when rendering is required.
3. Execute existing URL/URI DSL against that same response. Derive navigation from
   that HTML, preserving origin, page sequence and every filter parameter.
4. Require an explicit configured terminal DOM signal. A page cap, short page,
   missing Next link, empty response or challenge cannot certify completion.
5. Save the diagnostic's immutable **DiscoverySnapshot**. Exact duplicate sightings
   retain every source/page/position receipt. Conflicting URL/key mappings fail.
6. Reuse the selected existing natural/keyed comparison to display EN/FR candidates. A complete,
   current bilingual snapshot can feed **independent Event Dates verification**
   through the existing Strict job, before Event Webpages exist.

Every diagnostic, date-verification result and candidate remains **non-authorizing**:
no Event creation, RDF reassignment, Statement refresh, scheduling, publication or
migration qualification occurs. Successful fetches do update ordinary fetch caches;
failed fetches preserve their last good content through the existing cache policy.
Later failed diagnostics do not overwrite previous successful run records.

New group diagnostics own a PostgreSQL session lock while executing. The
existing worker reconciliation sweep (and an explicit subsequent test request)
marks a guarded run interrupted only after its execution lock is gone. It never
uses an old timestamp to fail a still-running worker, never resumes a partial
inventory as complete, and never overwrites failure with a late completion.
Unguarded runs started by an older deployment cannot safely use this inference
and require separate operator inspection. GET/status polling remains read-only.

## Configuration and supported first adapter

Configure by ResourceList Webpage ID, not by arbitrary target URL:

```json
{
  "123": {
    "page_parameter": "page",
    "next_xpath": "//a[@rel='next']/@href",
    "terminal_xpath": "//button[@aria-label='Next'][@disabled]",
    "max_pages": 10
  }
}
```

The current adapter supports HTTPS numeric query pagination (including repeated
filters and index-scoped `[page]`) and the existing `path:Page-` grammar. The stored
ResourceList URL must start at page 0 or 1. `next_xpath` selects at most one `@href`;
`terminal_xpath` selects an independently identifiable terminal DOM signal. These
selectors are reviewed site configuration, not inferred proof of source completeness.
Different languages may have different page counts and ordering.

Limits: 25 ResourceLists, 50 pages per list, 100 planned pages in total, 500 values
per Source/page, 5,000 sightings and the existing 10-minute coherence window. The
last in-flight fetch may finish after the window; such a result is incomplete.
Configuration changes during collection invalidate the entire qualification.

An empty **explicit terminal** is valid extraction. An entirely empty calendar
reports `no_event_discovery`; it cannot certify an active workload. An empty
nonterminal extraction requires investigation. Nothing is archived from absence.

Existing multi-document/API/POST/SPARQL DSL is not silently adapted: this first
collector refuses those instructions, including library-expanded instructions,
before fetching. Existing ordinary refresh still supports them. Trusted `ruby=`
retains its existing semantics and is **not** an OS/network sandbox; reviewed
Sources must extract from the supplied document for this adapter.

JSON/AJAX/load-more calendars without Next href/terminal DOM evidence need a
separate capture adapter using the existing JSON/rendered proof helpers. Do not
change the completeness verdict to accommodate an unsupported calendar.

## Shared contract for the next features

`DiscoverySnapshot` version 1 contains the destination Website, extraction
configuration digest, captured page receipts, proof results, errors and candidates.
Each typed candidate distinguishes:

- `discovered_url`: the exact configured URL-list output;
- `fetch_url`: initially the same URL, available for explicitly reviewed enrichment;
- `identity_url`: currently unknown (`nil`), never a globally query-stripped URL;
- `proposed_rdf_uri`: the URI List DSL's proposal, **not an assigned identity**;
- language, context and every ResourceList/Source/page/position/fetch receipt.

Positions explicitly use `position_basis: "url_list_output"`. They retain the
configured DSL's final array order, which may include Ruby filtering/sorting;
they are not relabeled as original website/XPath order. Existing native-order
observations remain separate evidence.

Future pre-treatment can populate context or change fetch URLs without redefining
event identity. Future import must reconcile existing Webpages/RDF owners first.
Meaningful query parameters and distinct language URLs remain intact.

The snapshot and its typed candidates are frozen in memory. A canonical digest
survives JSONB object-key reordering but preserves array/occurrence order. Persisted
verification references the exact discovery run and rechecks configuration, content
digest and freshness before recording success. Historical migration baselines are
never rewritten or replaced by these diagnostics.

## Remaining delivery checklist, in dependency order

- [x] Existing fetch + Source DSL → bounded configured traversal → immutable inventory.
- [x] Overlap deduplication with complete provenance and explicit identity conflicts.
- [x] Independent EN/FR traversal → keyed candidate preview → independent Dates check.
- [ ] Replay real SSR and rendered calendars; add the JSON/AJAX capture adapter where required.
- [x] Opt-in coordinated ordinary refresh, atomic URL/URI publication and idempotent
  missing-page creation; website-session locks and resumable candidate evidence.
- [x] Narrow Place des Arts declared-alternate identity DSL and explicit past-event
  status evidence; missing Dates and archive dates are not suppression evidence.
- [ ] Additional site-specific enrichment/capture adapters (issue #17).
- [x] Authenticated configuration and ordinary refresh controls; current whole
  collection admission, transactional owner checks, missing-page creation and receipts.
  Dates problems hold affected candidates while preserving their discovery URLs.
- [ ] Add reversible pairing repair and actual normalized Artsdata/Databus parity replay.

`%%RL-URL%%` reuse (issue #16) and 3+ languages (issue #19) remain separate work;
neither is required for this EN/FR pipeline. Automatic import requires an explicit
website plan and supported complete capture; diagnostics alone never grant it.
