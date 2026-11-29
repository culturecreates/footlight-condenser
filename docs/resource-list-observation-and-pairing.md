# ResourceList observation and bilingual pairing — design and acceptance criteria

Status: incremental implementation on PR #29, **review-only**. No AddWebpages, import, graph reassignment, scheduling, publishing, or archive operation is authorized by this work.

## Principle: observations are not interpretations

The directly observed facts are the URLs, their sequence **on each fetched page**, the source page, extraction XPath, and the snapshot time. Even that order is evidence for a particular fetch, not proof of long-term website stability. Keys, slugs, dates, titles, translations and identities require interpretation. A saved `Webpage URL List` is *not* evidence of original site order if its DSL has filtered, deduplicated, sorted, or reconciled the streams (e.g. Danse Danse).

Never silently replace or relabel post-DSL positions as original website positions. Never fabricate original positions from a selected URI List or from existing RDF. Reproducibility requires preserving observed URLs, including duplicates when supported, page provenance, source XPath and time.

## Two cooperating views, one journal

1. **By identity key**: compare selected `Webpage URL List` and corresponding `URI List` cached outputs; show candidate, unmatched, ambiguous, and stored-RDF conflicts. A matching key is a hypothesis, not proof.
2. **Visual alignment**: compare independently observed EN and FR sequences in **website order** when capture evidence exists. Offer **by date** as a *reordering of the same observations*, using only already-saved selected Event Date Statements. Missing or multi-show date evidence stays visible and never creates an automatic pairing. Show original page and position even after display rearrangement. If actual pre-DSL observation is unavailable, say so prominently; a legacy post-DSL diagnostic can remain clearly labeled.

Key evidence may annotate a visual row, but should not silently rearrange or confirm it. Conversely, a visually suggested pair does not change a key or RDF identity. One append-only, website-scoped pairing review journal is the common decision record; explicit confirm is separate from rearrangement. A snapshot change makes prior decisions require revalidation. Existing conflicting RDF identities block manual review.

## Capturing original order without re-fetching or re-running XPath

**Chosen design:** capture Nokogiri's ordered `@href` XPath results **as they are produced by the normal ResourceList URL List refresh, before downstream Ruby transformations**. This uses the existing DSL run and the HTML it already fetched. The primary URL and URI caches remain unchanged; URL[i] still corresponds to URI[i] after final DSL transformations. The original XPath order is separate observation evidence.

A single DSL can visit multiple pages, including EN and FR calendars (Danse Danse). Each observed XPath output therefore carries the **actual page URL at that step**, the XPath itself and its raw ordered URL sequence. Preserve duplicate links and distinguish original page position from the eventual display position. Do not assume the selected Statement's ResourceList page URL is the only page it visited.

Store the bounded, versioned observations in the existing Statement's `fetch_provenance` **only when the normal refresh successfully saves the output**, at the same timestamp. A failed refresh does not overwrite last-good observations. Do not depend on the trace-UI cookie, perform additional fetches, re-run XPath from cache, or introduce new scraper operations.

Safeguards: ambiguous repeated URL-producing XPath steps for the same page, invalid source URLs, non-HTTP URLs, external-domain targets or empty/oversized results do **not** produce an asserted original-order observation. Do not silently fall back to the *post-DSL* URL List and call that website order. For current implementation, the visual table requires one verified ResourceList source page per language and aligned saved refreshes; multiple-page traversal remains a separate explicit completeness problem, though the DSL's visit to both language pages can now be recorded.

When inspecting a site that has not yet undergone this instrumented refresh, the key table and legacy post-DSL diagnostic remain available; native order has not been recorded. **The operator should not need to refresh Wringer or inspect cache freshness just to view previously captured order.**

## Live preflight versus saved pairing review

The Danse Danse-specific Preview multilingual pairing action historically fetched configured
calendar pages and showed its own natural and keyed tables. That created two overlapping
operator interfaces with different evidence and statuses. Keep that fetch-based capability
only as **Live calendar preflight**: page counts, fetch path, errors and snapshot digest.
Use the common **Check pairing** screen for reviewing the selected saved Statements,
original ordered XPath observations and by-date sorting. Never conflate the live preflight
snapshot with the saved URL/URI inventories or implicitly transfer decisions between them.

## Pairing versus RDF URI minting

A matching selected URI key is candidate correspondence evidence. Existing EN
and FR Webpages with **the same stored RDF URI** record a previous association;
they are not independent evidence that the translations are correct.
If the newly proposed URI List key differs from that common stored identity (for example,
QA-copy UUID identity versus a slug-generated URI), report a distinct **identity-preservation
warning**, not a failed bilingual pairing. Do not silently remint or relink the Webpages.

If EN and FR have **different** existing RDF identities, that remains a blocking conflict.
If only one side exists with a different proposed URI, flag the unresolved identity
compatibility. The existing ReviewedImportManifest continues to block proposals that
would conflict with preserved identity, and no import or RDF rewrite occurs from an audit.

## Independent counterpart Dates check (QA)

Place the directly saved date only on the Event Webpage/language that owns
the selected Dates Statement. A language without its own selected Dates
Statement displays **shares the counterpart's date via the existing RDF
identity**, not a duplicate extracted value.

A reviewer can choose **Extract EN/FR dates independently** on that inherited
side in the keyed pairing detail. The POST action runs only that language's
selected, non-manual Dates DSL on its own Event Webpage, compares the complete
normalized date array to the other side's directly saved Dates Statement,
and displays **agree**, **disagree**, or **inconclusive**. It does not
instantiate or save an Event Dates Statement, change identity, or modify
the operator's pairing decision. The ordinary DSL execution may still use
its configured fetching/cache mechanisms; it is not a pure HTML-only
preview. An absent/ambiguous source disables verification by refusing it.

This is independent extraction *from a different event URL* only when the
Source DSL actually uses that URL. Existing site-specific Ruby or `url=`
steps can fetch another document, so the Statement owner and execution
trace remain important. A mismatch is strong conflicting evidence, not
absolute proof: performance revisions and timezone/precision differences
must be checked before splitting identities.

## Strict bilingual corroboration (PR #29)

Strict verifies candidate EN/FR pages through their own selected Event Dates DSLs using
normal FetchService/cache behavior. The paired URI List key is a hypothesis,
not sufficient evidence by itself. Do not rewrite Event Statements, mutate stored
RDF identities, or substitute a counterpart's date into either extraction.

Evidence and data quality are recorded separately:
- **agree**: complete normalized timestamps match.
- **calendar_agree**: the full multisets of local calendar days match (including
  performance counts), and no other candidate in either language shares that
  calendar-day multiset. Differences in time or precision are retained verbatim
  as data-quality findings. This is corroboration, not timestamp repair.
- **inconclusive**: extraction unavailable, or date-only correspondence is
  ambiguous because multiple events share the same days.
- **disagree**: both extracted sets exist but calendar-day multisets differ.

If every other candidate is independently corroborated, the sole remaining
one-to-one keyed pair is labeled **residual_unique** as a useful diagnostic.
The current saved inventories do not independently prove full website
pagination/traversal completeness, so residual inference **does not authorize
import** yet. A future completeness contract may change that decision.

The current importer is ResourceList-wide: it does not safely quarantine
individual ambiguous pairs. Strict Event imports are therefore disabled even
when all Dates agree. Passing a diagnostic run ID to AddWebpages does not grant
permission. Separate importing requires an explicitly scoped manifest, independent
completeness evidence, identity-preserving mapping and transactional authorization.

The diagnostic execution wrapper expands and pins library instructions before
execution, rejects known POST instructions and manual Dates after expansion,
and applies the normal page-wide JavaScript requirement. It is not an OS/network
sandbox for trusted `ruby=` instructions. It does not modify normal refresh DSL
semantics. Full ISO clock/offset validation and duplicate performance occurrences
are retained when comparing schedules; invalid clock values cannot corroborate a pair.

Strict evidence fingerprints include the authoritative extraction configuration,
DSL library revisions, selected-list validity and stored identity state. Completion
against changed evidence is discarded; expiration is displayed separately from
the append-only historical result. These are pairing diagnostic records, not
migration baseline records. Existing migration history is untouched.

## Exact Dates Statement provenance in pairing review

A saved date used directly or inherited through shared RDF identity retains its
originating Event Dates Statement ID, Source ID, owning Event Webpage ID/URL,
and the Statement's cache-refreshed timestamp. The detail panel links to these
records. An EN row inheriting French dates points to the **same French Statement**
rather than fabricating an English extraction. A conflicting bilingual date
shows each side's original Statement.

The owning Event Webpage URL does not necessarily identify every document
fetched inside a multi-step DSL (for example, an explicit `url=` step). Do not
label that URL as the exact fetched resource without recorded per-step fetch
provenance. Identity-inherited dates are **dependent evidence**; they must not
increase the independent confidence of the same inferred bilingual pairing.

## Shared bilingual Event Date evidence

Event Dates are language-independent even when selected Dates Statements are
saved only on one language's Webpage. The read-only pairing audit can project
saved date evidence to the other language *only* when the destination Website
contains exactly two Event Webpages sharing an RDF identity: one EN and one FR,
and both are in the selected audit inventory. The UI labels this as
"Shared event date" and identifies which language supplied the original
Statement. No Statement is created or refreshed, and no date is invented.

When both sides have directly saved Dates, retain each side's observations.
If the full normalized date arrays disagree, mark a date discrepancy and
inspect both Statements; never overwrite or auto-reconcile. With more than two
owners of the same identity, do not project. Before confirmed identity exists,
dates can still contribute independent candidate alignment evidence, but must
never be copied merely from positional similarity or a proposed URI key.

## Date evidence

Use only already-saved, selected, website-scoped Event `Dates` outputs. Preserve original date strings and the extracted calendar date/time rather than silently inventing timezone conversions. Date evidence may be absent, ambiguous, stale or multi-valued. Sort within each independent language by the earliest interpretable date, and place unknown dates last; include count/coverage and preserve original website position in details. Same-date/time shows remain separate; date equality is weak candidate evidence, not a uniqueness constraint.

For datasets before AddWebpages there may be **no** Date Statements. Date mode must be explicitly unavailable or partial, not filled from guesses or newly fetched event pages. Future work may implement bounded read-only event previews, but they must be explicit.

## Operator interaction

- Default is original website order **only when captured**; optional date order.
- Visual alignment can propose or move FR cells near EN cells, including multiple shows at the same time; moving must not write to any database or redefine an RDF URI.
- Show original position, current displayed position and evidence on request. Clearly label candidate suggestions and conflicts.
- Explicit **Review pair / Mark unpaired** uses existing journal and snapshot digest; do not add a second pairing truth.
- Changes to raw snapshot or chosen inventory invalidate previous assumptions; do not auto-approve anything.
- Keep one compact row per item with full-width Details and optional tight mode; avoid duplicate information and nested vertical scrolling.
- For very large lists use 50-row server pages and a search/select counterpart action for off-page pairs.

## Safety invariants and tests

- GET Check pairing reads saved evidence only. No fetch, SQL writes, job enqueue, AddWebpages, publishing, or RDF mutation.
- Refreshing a selected URL List may record observation *alongside* its normal output, never alter that output.
- Old caches without the new observation evidence remain usable for the keyed table; website-order view is unavailable or labeled post-DSL, never forged.
- Wrong repeated EN keys (e.g. every key `en`) remain ambiguous/unmatched in the keyed view; original sequences still display independently.
- Order changed by Danse Danse's shared-DSL `common` sequence must not be presented as native website order.
- Multi-page, incomplete or stale observations fail closed; metadata cannot leak from an unrelated Website.
- Date sorting neither infers matches nor changes original recorded positions.
- A visual move is reversible and does not persist. Manual confirmation rechecks selected EN/FR inventories and RDF conflicts.
- CSV output cannot execute spreadsheet formulas; raw order and provenance are not silently replaced by inferred keys.
- Test null/empty/duplicate XPath results, a failed refresh, reversed EN/FR order, same-time performances, missing dates, stale snapshots, and a 200-item calendar.

## Rollout

1. Capture provenance of raw href XPath results on successful selected ResourceList refresh; expose observed ordering separately from post-DSL comparison. Retain the keyed table unchanged.
2. Annotate with available Date evidence and offer website-order / by-date visual modes, original-position inspection and non-persisted alignment.
3. Extend read-only observation capture to non-href, JS-rendered and paginated calendars with verified traversal; only then consider an import workflow, behind distinct approval and identity-safety checks.

The implementation is additive: **parity and safety before automation or optimization**.
