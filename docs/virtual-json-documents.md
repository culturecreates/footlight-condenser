# Virtual JSON documents — generation contract (Phase III)

## Intent

A physical JSON collection (for example, Maskinongé's calendar API) is fetched
and verified once per scheduled collection attempt. Its virtual Webpages are
stable source-ID-addressed records, not separately downloaded resources. They
will use the existing DSL, Statements, identity/selection rules and export
pipeline rather than creating another publishing system.

The pure generation boundary and explicit persistence boundary are implemented.
Neither makes network requests, changes Webpages or Statements, schedules work,
or publishes. No existing site is automatically opted in. The existing HTML
path is untouched.

## A generation

1. The acquisition/ResourceList owner supplies the exact JSON bytes, explicit
   collection identity, identity field (default `id`), verified acquisition
   timestamp and an explicit completeness decision. A successfully parsed
   JSON array alone does not establish completeness. An empty array also
   requires explicit empty-inventory verification. This service trusts these
   supplied facts; it does not certify them.
2. Validate the collection envelope, record objects and unique stable IDs.
   Reject ambiguous IDs, including integer/string collisions, before producing
   a generation. Malformed or unverified collections cannot replace a previous
   generation. Duplicate JSON members are rejected.
3. Recursively order JSON object keys and index the collection by source ID.
   Collection record order is not meaningful for this keyed inventory. Arrays
   *inside* records remain in publisher order (e.g. coupled dates/offers).
   Whitespace inside strings, null, zero, false and scalar types remain
   meaningful. Keep both the exact raw-byte SHA-256 and canonical collection
   SHA-256; neither is an RDF identity.
4. Optionally preprocess the entire immutable collection once, then project
   every record independently of iteration order using that immutable context.
   Default projection is the record itself; do not retain a full collection
   copy in every virtual document. A projection must retain the original ID.
   E.g. a Facebook account frequency can inform whether a link is an
   Event-specific *candidate*, but uniqueness alone never establishes Event
   ownership or authorizes `sameAs`.
5. Fully regenerate the projected JSON for every present ID. Compare its
   canonical SHA-256 with that ID's last-good projected body. Changed/new IDs
   receive the new change timestamp; unchanged IDs preserve it but obtain the
   new verification timestamp. Re-run even if collection bytes are identical,
   since a preprocessing or projection rule can change. A missing ID retains
   its last-good body and timestamps, is not returned as a current document,
   and is exposed as a review candidate. Reappearance is separate from content
   change. No data withdrawal is implied.
6. Expose the immutable generation to the caller. This is all-or-nothing
   *structural preparation*; an unexpected preprocessing/projection exception
   cannot partially activate a generation. Do not put required/optional Event
   data checks or extraction into this structural preparation boundary.
   Local extraction failures are handled independently after activation.

Example dry run, using a locally saved complete JSON body and a known verified
timestamp (no HTTP or database writes):

```ruby
generation = Distillator::VirtualDocumentGeneration.new(
  snapshot_json: File.read("data.json"),
  collection_key: "site:418:calendar",
  verified_at: verified_at,
  complete: true
)
generation.present_ids.size
doc = generation.current_document(7482)
# DSL already supports this form:
# runner.run("json=$json.fetch('title')", snapshot_json: doc.body)
```

The current_document result is intentionally nil for a missing or unknown ID.
A retained historical document is available only through the documents map;
do not report that record newly verified.

## Persistence boundary

An explicitly created `Distillator::VirtualDocumentCollection` belongs to one
existing ResourceList and Website, with an immutable source URL and ID field.
Cross-site discovery targets are not supported in this increment. Activation
and reads recheck the ResourceList's ownership, class and source URL; a changed
root must not silently inherit another inventory.

```ruby
# Explicit QA configuration for an existing ResourceList only.
collection = Distillator::VirtualDocumentCollection.create!(
  website: resource_list.website, resource_list: resource_list,
  source_url: resource_list.url, id_key: "id"
)
snapshot = Distillator::VirtualDocumentStore.activate!(
  collection: collection, snapshot_json: verified_bytes,
  verified_at: verified_at, complete: true,
  attempt_key: trusted_attempt_key, projection_revision: "v1"
)
doc = Distillator::VirtualDocumentStore.current_document(
  collection: collection, generation_id: snapshot.id, record_id: 7482
)
```

The caller must supply independently verified bytes, acquisition attempt and
time, and completeness. A persisted generation does not constitute independent
acquisition verification. Empty inventories require explicit `allow_empty: true`.
Each new attempt requires a strictly newer verification timestamp; a retry
of the current attempt is idempotent only if its bytes, timestamp and projection
revision match. Replays of superseded attempts and conflicting or ambiguously
ordered attempts fail closed. Projection rules may change between verified
attempts even if physical bytes are identical.

A database transaction with ResourceList and collection row locks writes
content-addressed slices and activates the new immutable manifest in a single
commit. Unchanged projected bodies are reused, within the collection only;
the manifest stores membership, per-ID change and verification timestamps, and
generation-level inventory outcomes. Full physical JSON is not stored here.
The previous generation remains the latest if preparation or a database write
fails. The metadata-only current-generation lookup does not itself certify
body integrity. Access to a pinned generation checks the body hash and never
substitutes a later generation. A missing member returns nil from
`current_document`; explicit `last_good_document` is for diagnosis, not
freshness. Retained bodies and historical generations are not pruned yet;
establish retention once task pins and audit lifetimes are defined. Explicit
ResourceList or Website deletion cascades to its stored generations, but
inventory absence never does.

## Explicit acquisition and extraction bridge

`VirtualDocumentAcquisition.call(collection:, attempt_key:, projection_revision:,
complete:, allow_empty: false)` uses the existing DSL runner's paced fetch/cache
path and forces a physical GET. Activation requires a successful fresh native
observation (or explicit fresh Wringer upstream success), not a cache hit or
last-good-on-error response. The completeness decision is still supplied by the
caller; this is not an automatic completeness policy. Use a new trusted attempt
key for a new physical acquisition. The result contains the persisted snapshot
and an in-process input for the physical root DSL.

`VirtualDocumentInput.for_event!` resolves an existing Event Webpage whose
canonical URL is the collection URL plus its encoded ID fragment. The input
carries that pinned slice and explicit derived provenance, without fabricating
an HTTP result for the Event. The normal DSL accepts the input via
`scrape_options[:virtual_document_input]`; both `json=` and a self
`json_url=$url` consume the pinned bytes, not the network. Direct DSL requests
for the same collection or its other members are refused. Explicit unrelated
dependencies retain their existing fetch behavior; arbitrary Ruby is not a
network sandbox.

`VirtualDocumentExtraction.call(webpage:, collection:, generation_id:)` is an
explicit existing-Event refresh using the ordinary Statement service. It holds
the collection activation lock during the write, rejects a superseded pin,
and preserves normal selection, optional failures and manual overrides.
Historical pins remain readable for diagnostics. No automatic job, import,
publication or Health certification is performed by these entry points.

## Opt-in scheduled integration

Create the physical ResourceList from the Webpages interface, then open Edit
→ Acquisition mode. Enter the record identity field (default `id`) and choose
Enable complete JSON collection. Website Settings lists registered collections
with links back to their configuration. Saving does not fetch or change
Statements. From the saved ResourceList, use Refresh JSON collection to queue
the normal verified acquisition and pinned Event jobs. Existing ordinary Event
Webpages can be retained during this scoped refresh.

Operators may pause and resume refresh from the same settings form.
Registration reserves the root and member namespace while paused; normal
scheduling skips those records, and queued virtual refresh jobs cannot fall
back to independent fetches. Saved Statements, identities, and generations
are retained. An already running physical acquisition may finish storing a
generation; a paused collection cannot import it. After resume, fresh
verification is required before the new configuration qualifies discovery.
Root URL, owner, class and cross-site target cannot be repointed.
A configuration change does not authorize publication or withdraw data.

For explicit developer/QA use, an operator can also enable an established
ResourceList collection with `collection.update!(scheduled_single_array: true)`.
This declares that
the publisher returns one complete, unpaginated JSON array. Empty arrays and
unverified fetches fail closed; no site is enabled by the migration. Active
sites using ordinary non-coordinated discovery only are supported. Strict
pairing, historical/coordinated discovery, inactive-site virtual refresh and
custom scheduled preprocessing/projection are not supported in this increment.

The normal ResourceList job acquires once, activates a complete identity-v1
generation, refreshes its selected discovery Statements and verifies the exact
present fragment URL inventory, distinct proposed URIs and current extraction
timestamps before importing. Discovery Statement changes and import share the
collection lock and transaction; a failed import cannot leave a partial list
or queue Event work. A valid generation can exist even if subsequent discovery
DSL fails; that does not certify successful ResourceList import. Existing Event
identities remain unchanged. All present active Events are then queued with
the generation pin, regardless of content change. Missing and archived records
are retained, not fetched, and not automatically unarchived.

Both publication scheduling and refresh-only stage two exclude virtual
members from independent webpage scans. Unpinned direct Event jobs and direct
AddWebpages imports fail closed. An overlapping newer generation invalidates
older write pins; it never silently substitutes newer bytes in an old job.
Ordinary HTML sites keep their existing path. ResourceList monitoring uses
the normal scheduled-observation and verified-import path; query-string
and fragment normalization in transition inventory preserves configured
virtual fragment identities.

## Shared inventory and Health observation

For enabled collections, ordinary ResourceList readiness now requires the
selected URL list to carry the current physical generation ID and raw content
hash, the exact present fragment inventory, and paired statements refreshed
after that generation was activated. Reusing a previous URL list after a new
generation (even if its IDs are identical) cannot authorize discovery or
appear current in the fleet inventory. A retained generation exposes separate
physical verification and paired inventory states; the generation's latest
new/changed/unchanged/missing/reappeared counts are not newly added Webpage
counts or Event publication eligibility.

These facts flow through the same WebsiteInventoryFreshness, ResourceListReadiness
and Health::ResourceListObservation used by portfolio consumers. Compact
observations retain aggregate generation counts; unknown generation counts
remain null rather than zero. The Discovery map describes verified virtual
inventories separately from document changes. Scheduled Monitoring continues
to validate the shared inventory snapshot before recording completion.
No document bodies are read to construct these observations.

This increment does not yet persist an independent receipt for every failed
physical acquisition or unscheduled root attempt; the accepted generation
counts alone are not proof of the latest attempt. Per-Event virtual freshness in Webpage tables now reads the same immutable
manifest, without loading bodies or treating fragment cache entries as physical
observations. Verification and content-change timestamps appear separately from
database record updates and Statement saves. Missing records show retained
last-seen evidence, and selected automatic saves with exactly matching current
generation provenance are counted separately (not a publishability decision).
The Webpage-specific operation endpoints refuse independent member downloads and
ordinary root reconciliation; the root refresh action queues the collection job.
Other direct Statement/trace tools, detailed incident history, and all individual
dashboard and report presentations still need explicit acceptance.

## Remaining operational integration

- Explicitly configure a collection on a ResourceList, including stable identity
  selection, completeness/empty verification policy and projection revision.
  Acquire the physical collection via the existing fetch/cache/pacing path
  once; record authoritative receipt lineage. Do not change ordinary
  `json_url` semantics or treat a failed fetch as a successful verification.
- Bind each dispatched task to an immutable persisted generation and protected
  Website/ResourceList identity. Define the cleanup/retention policy for
  historical generations and unreferenced bodies only after task pins exist.
  Do not archive, delete or withdraw from a mere absence observation.
- Import/reuse virtual Webpages by existing stable identity rules (e.g.
  collection URL + ID fragment), not by hash or position. Supply the slice
  through the existing DSL's `snapshot_json` input; a projected Source
  starts with `json=`, not `json_url=$url`. Ensure the operational and
  trace entry points select the same generation, and a virtual self-fetch never
  makes an extra network/cache request. Preserve the current DSL paths for all
  non-configured sites.
- Health/Monitoring evidence must distinguish physical acquisition freshness,
  collection verification, each virtual document's verified/changed timestamps,
  each Statement extraction outcome, inventory differences, Event eligibility,
  export/acknowledgement and failure scope. A failed collection attempt is a
  collection-level issue; a missing/reordered record must not be a false
  Webpage update. All maps, rankings, dashboards and reports should consume
  consistent shared evidence, not infer freshness from a database updated_at.
- Keep normal Event and optional/unselected Source independence, last-good and
  manual value protection, existing identity/selection/pairing, SHACL/export,
  graph replacement and environment/publication safeguards. No new export
  path. In particular, individual bad Event data must not be a generation-wide
  publication veto.

## Initial acceptance

The focused generation tests exercise key-order normalization, array ordering,
per-record change/verification, whole-collection preprocessing dependencies,
projection revision changes, missing/reappearing IDs, malformed/incomplete/
duplicate/empty inputs, immutable previous generations, and use of the existing
DSL on one slice without a fetch. Persistence tests add transaction rollback, deduplication, pinned reads,
last-good retention, stale/replayed attempt handling, ownership scope and
checksum failure. Scheduled root and pinned Event integration now has separate regression coverage.
Shared Health projection, operator trace/direct Statement refresh integration,
retention, mixed-outcome delivery and live Maskinongé acceptance remain separate
requirements before enabling in staging/production.
