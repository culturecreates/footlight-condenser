# Place des Arts FR↔EN XML sitemap correspondence audit — 2026-12-01

**Status:** QA candidate evidence, **not verified RDF identity mapping**. Supplement to [PR #31 acceptance plan](bilingual-resource-list-agent-acceptance-plan.md), especially gates 4, 6 and 8; follow `AGENTS.md`. Do not replace the ten-gate plan or merge/deploy.

## Provenance and inventory

Four operator-supplied XML-text extracts (two sequential batches per language, captured 2026-12-01). No repeated event URL between the two batches of a given language.

| Batch | FR event URLs | EN event URLs |
|---|---:|---:|
| First | 497 | 496 |
| Second | 466 | 468 |
| **Combined** | **963** | **964** |

Sitemap entries provide language-specific `<loc>` URLs (`/evenement/`, `/en/event/`), `<lastmod>`, and CDN image references. These are **sitemap metadata, not Event Dates**.

## Reproducible matching evidence

| Observation | Count |
|---|---:|
| Candidate one-to-one FR/EN pairs | **962** |
| Pairs uniquely identifiable by shared normalized image set | 943 |
| Additional reused-image pairs separated by *exact* `lastmod` | 19 |
| Paired entries with equal `lastmod` | 957 |
| Paired entries with unequal `lastmod` | 5 |
| Paired entries with equal URL slug | 642 |
| Unmatched FR URLs in these XML extracts | 1 |
| Unmatched EN URLs in these XML extracts | 2 |
| FR entries with `lastmod` in 2025 | 230 |
| EN entries with `lastmod` in 2025 | 230 |

Nine groups reuse the same image set across distinct Events. Images are **evidence**, not permanent Event IDs. Exact `lastmod` is supporting/disambiguating evidence only, and may change independently across languages. URL slugs can be translated. Never use XML order as an identity key.

Examples of distinct language slugs in candidate pairs:

| EN slug | FR slug |
|---|---|
| `beethoven-forever` | `beethoven-pour-toujours` |
| `in-love-with-bach` | `pour-lamour-de-bach` |
| `holiday-melodies` | `des-airs-de-fetes` |
| `night-at-copacabana` | `soiree-copacabana` |

**Unmatched *within the XML*, not proved unpaired webpages:**

- FR: `https://www.placedesarts.com/evenement/samedi-micro-ouvert-autochtone`
- EN: `https://www.placedesarts.com/en/event/decennie-juste-pour-rire-arnaud-soly`
- EN: `https://www.placedesarts.com/en/event/decennie-juste-pour-rire-silvi-tourigny`

Earlier manual browsing found the FR Saturday page's English language-switch link pointing to `https://www.placedesarts.com/en/event/saturday-micro-ouvert-autochtone`, which was **absent from the supplied EN XML**; verify live/replayed webpage evidence before accepting it. Sitemap absence is not absence of counterpart.

## Generated data artifact (not stored in this repository)

The operator conversation contains **`place_des_arts_sitemap_pair_candidates_2026-12-01.csv`**, 962 candidate rows plus header, columns:

`english_url,french_url,evidence,english_lastmod,french_lastmod,lastmod_equal,slug_equal,batch,shared_image_count,shared_image_urls,status`

CSV original byte count: **376,509**; SHA-256: **`2b84badd7acda5bdaf94dbacf28e4e00ab7326e86678ca1a3118488395a1bec7`**. Also generated `place_des_arts_sitemap_pair_audit_2026-12-01.json` and `place_des_arts_sitemap_audit_2026-12-01.md`. These attachments are **not** automatically present in the agent repository/environment. Obtain exact attachments from the operator conversation or regenerate from the four provided XML extracts; verify byte count/checksum before using. Do not claim to have loaded the full CSV if it is not accessible. The counts in this document alone are not a replacement for per-pair evidence.

## Agent use: gates 4, 6, 8 and 9

1. **Gate 4 — mapping**: Crosswalk candidate FR/EN URLs to existing Condenser `Webpage` rows, language, `rdf_uri`, selected statements and Wringer cached HTML. Retain all original published Event roots. Record absent URLs, multiple candidates, missing titles and independent evidence status. The QA copy `placedesartstest-com` currently has **EN title extraction only**, not demonstrated pairing.
2. **Gate 6 — verify**: For each candidate, prefer explicit publisher language-switch/alternate-language links or a stable upstream content ID; check directionality and reject ambiguity. Independently replay FR and EN Dates, Price and Location from their own HTML. Track PASS/FAIL/INCONCLUSIVE separately; image/lastmod agreement does **not** qualify as a verified RDF merge.
3. **Gate 8 — dynamic RL**: Account for all XML shard URLs without treating all of them as active/publishable. `lastmod` is not performance date; even 2025 `lastmod` values alone cannot establish expiration. Preserve archived identities and prevent historical, date-less pages from being repeatedly reimported, while making true date-extraction failures recoverable (retry/review, no permanent ban). Incomplete feeds must not trigger destructive deletion.
4. **Gate 9 — parity**: Before/after compare root RDF identities, archive dates, effective selected/manual/reviewed values, bilingual WebPage links and graph outputs against frozen independent JSON-LD exports. Do not invent new identities or change expected graphs merely to match candidate lists.
5. **Console diagnostic**: A local `Events#show` for `http://kg.footlight.io/resource/placedesartstest-com_a3ddb9688d835cf67ebad93f` raised `undefined method [] for nil:NilClass` on `@event["title_#{lang}"]['value']`. Console's language fallback can choose FR when EN title is absent; inspect the actual returned `title_en/title_fr`, datasource endpoint and mapping first. This is an **unresolved symptom**, not proof of a pairing regression.

## Required follow-up evidence

Emit a compact outcome table (candidate / verified reciprocal pair / ambiguous / absent / archived / extraction failure), reproducible per-pair diagnostics only for failures, and a reversible FR-only → bilingual → EN-only → original-mode check. No production/staging database changes; use disposable local test copies. **Reliability and RDF identity preservation outrank recall and optimization.**

## New critical acceptance risk (operator report 2026-12-01): bilingual Dates DSL

**Do not regard the 962 candidate pairs or successful Title @en extraction as proof that Dates are populated.** The operator reports that the existing **French Dates DSL fails on English pages**, and that **many French pages also fail the current French Dates DSL**. Independent FR and EN Date coverage/reliability is now a mandatory investigation and acceptance outcome, not just one example page.

Operator-proposed **better EN Dates DSL** (preserved verbatim; **unverified against representative full-page HTML/replay**):

```text
xpath=//h6[@class='sb-performance__date'] | //span[@class='hour']
;ruby=$array.map{|e| e.strip}.select{|e| e =~ /[0-9],\s202[6-7]|\.m\./}.reject{|e| e =~ /saison|abonnement/i}
;ruby=
  # If odd, first value is likely an orphan duplicate time
  arr = $array.length.odd? ? $array.drop(1) : $array

  # Pair as [time, date], output "date, time"
  arr.each_slice(2).map{|time, date|
    next nil unless time && date
    "#{date}, #{time}"
  }.compact
```

**Risks to verify, not grounds for silently changing the supplied algorithm:**

- `xpath` union yields **document order**, not selector-order. Verify matched `<h6>`/`<span>` sequence on each page template. Correct parity (`even?`) alone does not guarantee `[time, date]`.
- Odd count auto-drops the first value; only safe if that first node is proven to be a redundant time. Otherwise this can hide a missing partner or lose a real Date.
- The date filter is limited to years 2026–2027 (`/[0-9],\s202[6-7]/`), so otherwise valid dates outside this window can disappear. The time regex `/\.m\./` **does escape both dots correctly**, but also accepts any text containing `.m.`; verify it captures the intended `a.m.`/`p.m.` values and ignores non-time strings. Confirm resulting date strings parse into the expected normalized Event DateTimes.
- `@class='sb-performance__date'` is an exact class equality; page variants may have additional classes. Check DOM variants, date ranges, and canceled/past pages. Do not broaden selectors without tests.
- Validate *actual normalized performance DateTime/zone and EventSeries subevents* through the production parsing contract; string output alone is not a successful extraction. Require parse success and count comparisons, not just nonempty strings.

**Required QA (gates 4–9):**

1. Enumerate current date property Sources/DSL for each website and language; capture pre-change FR/EN per-Event Dates results against immutable staging/cache and published baseline. Discriminate no-performance/past events from extraction errors, stale HTML and genuinely missing content.
2. Replay both languages independently using real Wringer cached HTML (last-good marked as historical) and compare all per-performance DateTimes. Create focused fixtures for one/multiple dates, recurring dates, odd/even selection, orphan duplicate time, missing partner, altered node order, page classes, FR vs EN date formats, old/past events, current-year boundary and 2028+, EventSeries, empty/malformed data, and subscription/season text.
3. Implement or correct **language-specific FR and EN Dates extraction** for Place des Arts, with a shared normalized output/validation contract where feasible. Preserve genuine previously valid FR Dates; do not simply copy EN output into FR statements or assume bilingual parity.
4. If a language's date extraction is incomplete, mark FAIL/INCONCLUSIVE with source evidence. **Never use the new missing Date as proof of a past event for automatic archival/exclusion**. Do not promote an XML-only bilingual match into a confirmed Event identity without independently validated content.
5. After repair, rerun pairing, reversible language/default-mode lifecycle, ResourceList stale-page protection, and published RDF graph parity. Report FR and EN Date coverage *before/after*, false positives, mismatched performance counts, and remaining uncertain Events.

This finding does **not** authorize modifying production site DSL, Rails staging data or graph publications; implement/test on authorized disposable local copies and leave PR #31 draft.

### Operator refinement: explicit hour matching (2026-12-01)

The operator prefers recognizing an **hour by a literal `a.m.` or `p.m.` marker** rather than the broad `/\\.m\\./` pattern. Use this **proposed** English filter in the focused DSL test fixtures (not an already-deployed change):

```text
;ruby=$array.map{|e| e.strip}.select{|e| e =~ /[0-9],\\s202[6-7]|\\b[ap]\\.m\\./i}.reject{|e| e =~ /saison|abonnement/i}
```

`\\b[ap]\\.m\\.` matches a literal `a.m.` or `p.m.` case-insensitively and avoids unrelated `.m.` text. Preserve every other line of the operator's candidate DSL unless independently tested changes are justified. Still verify whether some valid pages use `AM/PM`, 24-hour time, French labels or no meridiem marker; an unmatched time must be a documented extraction gap, never evidence that the event ended. Validate the XPath document order and orphan-time handling before publishing Dates.
