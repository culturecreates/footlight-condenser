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
