# Native entity linking — migration plan

Console remains unchanged. Use its reviewed linking and Google Places creation behavior as the functional reference, not as a new dependency. This work is stacked on the Health/Source editor branch; no changes to the existing automatic matching policy, exports or refresh semantics.

## Increment 1 — saved-evidence backlog

Website Health links to a read-only workspace. Group effective selected Location, Performed by and Organized by Statements for current Event identities by exact saved extracted name and entity class within one Website. Counts are evidence, not proof of identity. Report partial scope, malformed data, protected manual Statements and multiple Place links separately. Existing manual additions/deletions are respected conservatively; empty extraction is a separate issue. Default sort: affected Event count descending, then Statements. Inspect individual Statements, webpages and Sources.

## Next increments

1. Native interactive search for Footlight, Artsdata and Wikidata, with Website city/province as editable context rather than a restriction on touring artists or ticketing sites. Candidate identity, address and provenance are visible. Do not automatically accept unconfirmed external Place candidates.
2. Contextual Create Footlight entity action; Google autocomplete and Place Details v1 only during Place creation (Person occupation, Organization URL). Check duplicate URI/Google identifier and required fields; preserve permissions and avoid logging keys. Keep canonical name and differentiated alternateName separate when supported.
3. Explicit single-Statement linking and undo using existing cache representation, with conflict checks and idempotent retry. Preserve manual decisions and effective bilingual selection; verify saved status and RDF separately.
4. Create once, refresh eligible Location Statements using existing refresh mechanisms. Show results, never silently clear protected manual performer/organizer values. For genuinely ambiguous groups, allow individual review or differentiated DSL names (e.g. Sainte-Thérèse - Theatre Central), and test repeated refresh.
5. Compact Health summary with drill-down, then review actual backlog to decide if further bulk writes are needed.

Acceptance: same name in two cities; distinct venue aliases; same venue on many events; one Event with multiple venues; bilingual representations; manual add/delete and changed venue; no candidate vs lookup failure; failed Google Details; duplicate creation retry. No staging/production data changes or automatic match policy changes.

## Increment 2 — candidate discovery

Location work first; performer and organizer enrichment collapsed by default, not a Health penalty or mandatory queue. Group by property as well as exact name/class/finding; preserve distinct Event accounting. Clicking a name opens a native search page with editable provider, class and term. No provider call until Search is submitted. Footlight searches effective selected local names/aliases, keeps separate URIs and ranks geographic evidence, not a restriction. Artsdata Place context is sent as structured address properties; Wikidata Place context is appended to search text; either can be cleared. Person/Organization are unrestricted geographically. Provider errors are not empty results. No linking/creation yet. No changes to automatic reconciliation or Console. Local tests pending; live provider contract and geography behavior need acceptance against actual data.
