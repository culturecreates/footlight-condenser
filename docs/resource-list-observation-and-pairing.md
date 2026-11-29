# ResourceList observation and bilingual pairing — design and acceptance criteria

Status: incremental implementation on PR #29, **review-only**. No AddWebpages, import, graph reassignment, scheduling, publishing, or archive operation is authorized by this work.

## Principle: observations are not interpretations

The directly observed facts are the URLs, their sequence **on each fetched page**, the source page, extraction XPath, and the snapshot time. Even that order is evidence for a particular fetch, not proof of long-term website stability. Keys, slugs, dates, titles, translations and identities require interpretation. A saved `Webpage URL List` is *not* evidence of original site order if its DSL has filtered, deduplicated, sorted, or reconciled the streams (e.g. Danse Danse).

Never silently replace or relabel post-DSL positions as original website positions. Never fabricate original positions from a selected URI List or from existing RDF. Reproducibility requires preserving observed URLs, including duplicates when supported, page provenance, source XPath and time.

## Two cooperating views, one journal

1. **By identity key**: compare selected `Webpage URL List` and corresponding `URI List` cached outputs; show candidate, unmatched, ambiguous, and stored-RDF conflicts. A matching key is a hypothesis, not proof.
2. **Visual alignment**: compare independently observed EN and FR sequences in **website order** when capture evidence exists. Offer **by date** as a *reordering of the same observations*, using only already-saved selected Event Date Statements. Missing or multi-show date evidence stays visible and never creates an automatic pairing. Show original page and position even after display rearrangement. If actual pre-DSL observation is unavailable, say so prominently; a legacy post-DSL diagnostic can remain clearly labeled.

Key evidence may annotate a visual row, but should not silently rearrange or confirm it. Conversely, a visually suggested pair does not change a key or RDF identity. One append-only, website-scoped pairing review journal is the common decision record; explicit confirm is separate from rearrangement. A snapshot change makes prior decisions require revalidation. Existing conflicting RDF identities block manual review.

## Capturing original order safely

A source-level, opt-in and **non-semantic** XPath observation hook is appropriate: when a selected ResourceList `Webpage URL List` Statement is explicitly refreshed, record the ordered `@href` values returned by the XPath **before any Ruby transformation**, along with the actual page URL, selector and timestamp. Do not run additional network requests, mutate DSL output or depend on the trace-UI cookie.

Only claim a complete source-page observation if there is one unambiguous raw href-producing XPath step for the Statement's own page, the payload validates and is bounded. Multiple candidate steps, empty/invalid output, or a mismatched source URL mean observation is unavailable, not an inferred substitute. The original URL sequence and post-DSL URL sequence may have different lengths.

Store observation as versioned sidecar evidence on the existing Statement's `fetch_provenance` at the same successful refresh as the saved value. Failed refreshes must **not overwrite last-good observations**. Retain raw/page positions regardless of subsequent display sorting. No schema change is required for this limited instrumentation. Other mechanisms (JS-rendered extraction, cards without `@href`, pagination traversal) will need explicit provenance support rather than automatic guesses.

The read-only audit consumes observations scoped to the destination Website and to the selected Source/Statement. Require complete valid EN and FR observed evidence, with compatible refresh epochs. If not met, disable **Website order** mode and say why. A source-page position is not a global position unless the order of multiple pages has itself been proven; configured page ordering is currently heuristic.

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
