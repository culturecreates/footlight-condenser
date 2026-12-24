# Phase 3: canonical publisher Event identity

This opt-in mode keeps JSON fragment URLs and record IDs as acquisition
identity while preserving the existing RDF subject for the same publisher
webpage. Conventional calendars and ordinary JSON-ID collections are
unchanged. No site-specific rules are in the resolver.

## Staging workflow (Maskinongé)

1. Pause autonomous publication while preparing this transition. Run the
   migration and deploy the candidate through normal staging procedures.
2. Open the JSON ResourceList's **Configure acquisition**. For a new collection
   enable virtual acquisition and specify the identity field. For the existing
   staging collection, confirm the virtual identities have never been delivered
   and opt in to their adoption. Do not do this if there is evidence of prior
   publication since registration. Existing virtual populations cannot be
   rekeyed in production by this operation.
3. Configure the publisher HEAD URL template (e.g.
   `https://tourismemaskinonge.com/?p={id}`) and expected canonical path
   prefix (`/evenement/`). Confirm these against retained HEAD evidence before
   refreshing. Only one same-origin canonical slug is accepted. No redirect
   follow, HTML GET, fuzzy title match or date match is used.
4. Optionally seed *verified* previous HEAD outputs (ID and complete Location
   URL) before refreshing. For example, in Rails console:

   ```ruby
   collection = Distillator::VirtualDocumentCollection.find_by!(resource_list: root)
   verified_mapping.each do |id, canonical_url|
     Distillator::VirtualEventIdentityResolution.seed!(
       collection: collection, record_id: id, canonical_url: canonical_url)
   end
   ```

   This is an operator-authorized identity assertion, not an inferred mapping.
   The ID must exist in the collection's retained manifest. Do not seed guessed
   slugs. An existing confirmed mapping cannot be replaced.
5. In the Event Sources for **Official Webpage** and **Webpage link**, use
   `ruby=[$public_url]` instead of `ruby=[$url]` (Maskinongé Sources 9135 and
   9150). The verified canonical URL is used for the public Event link and
   WebPage URL; the internal fragment, `$url`, and pinned JSON input remain
   unchanged. This is a Source configuration change, not an export rewrite.
   Keep other URL-valued Sources (ticketing, images, social links) independent.
   A conventional Webpage returns its original URL through the same expression;
   a virtual Event without verified identity fails only that Source, never
   substitutes the internal fragment, and does not make a HEAD request itself.
6. Refresh the JSON collection; inspect both the identity status in the
   ResourceList and each Event. Inspect unresolved or held records:

   ```ruby
   pp collection.event_identities.order(:record_id).pluck(
     :record_id, :canonical_url, :rdf_uri, :legacy_webpage_id, :activated_at, :last_issue)
   ```

   A successful HEAD is durable; missing/changed/reappearing records do not
   invalidate it. New records use one HEAD; failed attempts retry on later
   refresh. Matching the existing canonical URL uses the actual stored RDF
   URI, including any legacy DSL-specific quirks. A genuinely new canonical
   URL uses the standard site namespace and confirmed last path segment.
7. Inspect new and reused identities separately and repeat the normal export
   verification, including root/series conversion, Statement selection, and
   absence of old/new duplicate RDF subjects. Verify both Event URL and
   mainEntityOfPage WebPage URL contain the canonical publisher HTML link,
   not the JSON fragment. The regular Artsdata Aggregator queries the Event's
   `schema:url` and forwards it to CMS; it does not read the Condenser DSL value
   or use that link as `derivedFrom.uri`. The separate direct JSON-LD import
   path must be verified independently if used. Compare with the last published
   Artsdata graph before allowing delivery. Unmatched old HTML Events remain
   untouched; retirement requires independent evidence.

## Safety

A binding with conflicting ownership, missing HEAD evidence, incompatible
language/class, conflicting manual choices or a replacement that is not
eligible/convertible stays pending. That one Event does not stop sibling
processing. The original representation remains available until replacement
is usable. At handover we retain the original page and Statements, suppress
its participation in effective selection, and migrate selected manual
choices without re-extracting or claiming fresh evidence. A legacy URL
already archived requires operator-reviewed identity evidence.

The config operation only updates admission/identity configuration. It does
not fetch, refresh, delete or publish. Canonical identity is intentionally
fixed after configuration; pausing keeps the mapping, and any correction
needs reviewed migration rather than an automatic rename.

This does not address the unrelated social-media TODO or old unmatched
HTML-page historical classification. Consumer-side identity preservation
requires the existing URI to be recognized by the downstream import path.
