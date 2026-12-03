# PR #31 — Place des Arts bilingual acceptance goals

**Status:** Agent execution brief, not proof of acceptance.  
**Priority:** Establish a trustworthy EN/FR migration for Place des Arts before release. This document **supersedes the earlier prescriptive T0–T7 test checklist**. The agent owns test design, implementation choices, sequencing, fixtures, scripts and investigation depth. Use the broader [acceptance plan](bilingual-resource-list-agent-acceptance-plan.md) and [sitemap/DSL evidence](place-des-arts-sitemap-correspondence-2026-12-01.md) as reference material, not a mandated sequence of commands.

## High-level goal

Deliver **reliable, reversible bilingual Event discovery, French/English pairing and event-data extraction** for Place des Arts using the dynamic ResourceList workflow, while preserving existing Condenser/Distillator behavior and Artsdata RDF outputs. Historical events must not reappear merely because they remain in XML feeds; genuine or uncertain events must not disappear because a Dates algorithm failed.

**Completion means** the system works against realistic local QA data, the agent can explain discrepancies and demonstrate data preservation, and failures are visible and recoverable. Correctness, traceability and reliability take precedence over optimizations or artificially achieving matching totals.

## Medium-level goals — outcomes to demonstrate

### 1. Understand and reconcile the existing data

Use the **operator-supplied dump** of local `footlight_condenser_dansedanse_qa` as the starting evidence, subject to verifying that the agent actually received it. The operator's read-only observation for `placedesartstest-com` is **964 EN Event Webpages, 0 FR, 0 bilingual RDF identities**. The four XML extracts contain **964 EN and 963 FR URLs**, with **962 candidate pairs**.

Establish what is genuinely present, missing, duplicated, archived or only provisionally matched. Compare actual URL and RDF identity sets rather than equating counts, and explain discrepancies at the individual identity level. Distinguish this **QA webpage inventory** from the separately supplied *original published* PdA JSON-LD graph (218 root Event/EventSeries identities) and the Cogeco baseline (98 roots). Acknowledge snapshot-time differences.

### 2. Make bilingual Event correspondence trustworthy

Identify matching FR/EN pages from authoritative source evidence and independently corroborated Event content. Verify existing and new RDF identity ownership. Shared imagery, similar titles, matching timestamps or XML position are discovery hints, **not** sufficient proof of identity. Preserve ambiguity as a reviewable state rather than guessing, especially for unmatched sitemap URLs and pages outside a sitemap.

A successful pair has appropriately linked language-specific Webpages and a single correct logical Event identity, without losing existing records or reviewed/manual choices.

### 3. Make Dates and related Event data reliable in both languages

Assess and improve the **actual French and English Dates extraction**, including the reported failures in both languages. The operator supplied a promising EN XPath/Ruby DSL and prefers matching literal `a.m.` or `p.m.`; see the evidence document. Treat the DSL as a candidate to validate and improve, **not a fixed implementation recipe**.

Demonstrate that extracted Dates represent the complete, correct performances (including formatting, order, year boundaries and time zones), and that independently extracted Titles, Locations and Prices do not become mixed between languages. Establish before/after coverage and preserve already-correct values. Distinguish empty source content, historical evidence, missing cache and extraction errors. **Missing/failed Dates is not proof that an Event has passed.**

### 4. Ensure dynamic ResourceLists and archival safeguards work together

Discover and reconcile complete publisher URL inventories across both languages and all relevant shards. Support repeatability, normal failures and source changes. Confirm that positively established past events do not reappear indefinitely via XML, while uncertain or temporarily unparseable events remain recoverable. Previously reported **705 confirmed-past exclusions and 17 review holds** are evidence to reconcile, not magic target totals.

### 5. Prove reversibility, preservation and no regressions

Validate language-mode and default-language transitions, repeated imports, recovery from interruptions and idempotence. Preserve Event identities, existing EN data, reviewed/manual/selected Statements, archive state and graph semantics. Compare graph output with frozen original exports, classifying legitimate language enrichment, actual source changes and defects separately. Investigate the known **PdA 218 vs 202** and **Cogeco 98 vs 97** identity discrepancies and **four pre-existing PdA EventSeries export failures**; do not conceal existing defects or call them newly introduced regressions.

Confirm that relevant Rails/Distillator/ResourceList/RDF and user-facing behavior remains reliable; the agent decides the focused and wider tests required to justify its claims.

## Existing discovery-to-import layer: verify, do not rebuild

**Implementation already exists in PR #31.** `DiscoverySnapshot` carries candidate language, discovered/fetch URLs, proposed identity keys and discovery provenance and detects duplicate/conflicting candidates. `CoordinatedRefresh` already vets candidates between Dynamic ResourceList collection and Webpage creation, calls `EventDatesProbe`, records review holds, excludes confirmed-past Events, maintains retryable receipts, reconciles EN/FR identity keys, protects existing RDF owners and commits import/list publication atomically. `EventDatesProbe` already recognizes Place des Arts' FR `data-tag="evenement_passe"` and EN `data-tag="past_event"` markers. `PlaceDesArtsRecipe` already contains an XML sitemap recipe, an EN-to-FR alternate-link URI key mapping and a row-scoped Dates DSL candidate. Existing automated tests cover exclusion/retry, incomplete/invalid Dates, conflicting languages and identities, idempotence, missing counterparts, partial-shard rollback and preservation of archived Statements.

**Agent's goal now:** validate those existing mechanisms against the uploaded real local PdA QA snapshot, distinguish source/DSL failures from the interception layer, fix actual defects found, and demonstrate that archived events do not return while uncertain events remain recoverable. Reuse the current path rather than implementing a second filtering/pairing/import engine or rewriting proven contract tests. Do not present a passing unit test as acceptance against real PdA pages.

**Separate Issue #17 work not yet completed:** general site-configurable URL enrichment/transforms, audience/category context propagation and a reusable treatment policy/preview. The candidate type reserves `identity_url` and `context`, but current collection leaves these empty and uses the discovered URL as `fetch_url`. These broader features are **not** prerequisites for PdA's existing confirmed-past interception unless concrete QA evidence demonstrates a missing capability. Preserve current Gatineau and Culture Mauricie preprocessing behavior; assess an incremental Issue #17 implementation separately rather than expanding the immediate PdA migration scope.

## Working boundaries

- **Protect all source material.** The uploaded dump, local valued `footlight_condenser_dansedanse_qa`, original staging/Wringer snapshots, JSON-LD baselines, staging, production and Artsdata must remain unchanged. Perform state-changing experiments only in clearly identified disposable copies. No deployment, publication, merge or remote-data write.
- Begin with a trustworthy, reproducible baseline **before modifying data or algorithms**. Avoid destructive Rails test preparation on any valued DB. Prefer offline historical replay; independently label controlled live observations if truly needed and permitted.
- Do not shrink the Event population, rewrite expected RDF, weaken tests or relax pairing/archive safeguards simply to obtain a green report.
- Follow `AGENTS.md`. Organize the detailed work yourself: choose the order, necessary tools, test techniques, scripts and artifacts. Prefer existing project mechanisms over duplicate implementations. Do not request confirmation for routine engineering choices.
- Be explicit about what was **PASS / FAIL / INCONCLUSIVE / NOT RUN**, which facts were independently observed versus assumed, and the limitations of each input. No unverified assertion that the 964 DB records are the same 964 XML URLs.
- Keep PR #31 draft; commit appropriate safe fixes, tests and concise documentation there only.

## Handoff / reporting expectation

**First checkpoint:** A short, evidence-backed picture of the imported EN population, exact URL reconciliation, baseline RDF ownership and Dates reliability. Explain material blockers, if any. **Do not mistake this checkpoint for the entire project.**

**Final outcome:** A concise acceptance assessment describing what works, what changed, coverage and RDF preservation, unresolved exceptions, test evidence, and the next deployment decision. Detailed per-Event evidence should be available in private/reproducible artifacts rather than flooding the primary report.

**Agent directive:** Own the plan and deliver these goals end-to-end. You are free to choose and refine the detailed execution strategy. Reliability and evidence-backed behavior are the acceptance criteria; the earlier granular checklist is historical guidance, **not** a task list to follow mechanically.
