# Website Health acceptance — tranche A (2026-12-09)

## Status

PR #67 remains draft. Operator-provided saved-evidence views cover 12 Websites
(2,032 webpages, 2,023 identity groups, 757 current non-pending identities,
717 meeting saved requirements, 1,268 unresolved identities including two
current overlaps). These are sums of site-local populations, not a global RDF
deduplication or live publisher audit. Previous automated/migration acceptance
does not certify the new diagnostic.

Prioritize information reliability before UI changes. Do not alter selected
Statement semantics, extraction/last-good policy, lifecycle, or export behavior.

## Confirmed source-code distinctions at parent a253b375

* Freshness: individually selected Statements in the inspected public Event
  webpage sample; manual and foreign-owned Sources are not excluded.
* Acquisition: same page scope and individual selection, manual=false,
  Source belongs to the page Website. Source default selection is not required.
* Operational problems: acquisition scope plus Source selected=true and
  Statement status=problem.
* Selected extraction in the funnel: Source selected=true plus individual
  selection and a recorded cache_refreshed timestamp. Not a success test.
* Existing Statement refresh rejects a blank DSL result before saving; abort
  signals and save errors can also produce failed-attempt provenance.
  record_failed_statement_attempt updates only the attempt subdocument, with
  cache_refreshed and attempt-time guards. It does not set status=problem.
  Absence of recorded failure does not prove success; failures before
  observation starts and uninstrumented history are not necessarily captured.
* Statement cache/cache_refreshed changes without replacement provenance clear
  old provenance. Missing primary evidence does not imply missing cached HTML.
* Current with unresolved time is permitted by Evidence#classify: current
  calendar-day Dates or membership in a comparable verified inventory can
  qualify an identity without a strictly future Date. Pending identity
  groups remain separate. Inspect the actual overlap before changing wording.
* Source.updated_at is a timestamp proxy, not a semantic DSL revision.

## Read-only acceptance audit

Health::StatementAudit uses the canonical Health::Evidence page and identity
classification and projects scalar Statement fields. It reconciles the three
existing populations; partitions by ownership/manual/default selection; groups
affected rows by Source, Property, lifecycle, language, status, and attempt
result; and reports retained nonblank cache (not proof of a usable value),
primary evidence and current/unresolved overlap. No raw cache/DSL/HTML is
printed. The audit is explicit, never run by routine Health rendering.
No schema change, network request, refresh, diagnostic receipt or publication.

From the repository in WSL, with its normal local dependencies available:

~~~bash
env -u DATABASE_URL -u PGHOSTADDR \
  RAILS_ENV=development FOOTLIGHT_CONDENSER_DB_DEV=footlight_condenser_dansedanse_qa \
  PGHOST=/var/run/postgresql PGPORT=5433 \
  PGOPTIONS='-c default_transaction_read_only=on' \
  bin/rails runner script/health_statement_audit.rb 5 140 171 134 15 246 141 251 135 114 249 252 \
  > /tmp/health-statement-audit.jsonl
~~~

The runner checks its effective database, local socket, port and read-only
state, and uses a repeatable-read read-only transaction. Do not run against
staging/production. The audit is bounded by Evidence::MAX_PAGES; partial
results are labeled. One JSON object per Website. For first review, share
Danse Danse, Vieux Noranda, Marais, COGECO and the two overlap sites
(Co-motion and Tourisme Trois-Rivières). The remaining sites help evaluate
missing provenance and Source-change concentration.

Expected reconciliation for the original UI observations (re-run times can
change lifecycle; other data may have changed):

| Website | Freshness selected | Acquisition selected | Failed attempts | Failed with saved primary | Operational problem status |
|---|---:|---:|---:|---:|---:|
| Danse Danse | 320 | 304 | 56 | 0 | 0 |
| COGECO | 3201 | 1582 | 6 | 0 | 0 |
| Marais | 3135 | 1657 | 82 | 3 | 0 |
| Vieux Noranda | 315 | 189 | 50 | 0 | 0 |
| Co-motion | not displayed | 3654 | not reported | not reported | 0 |
| Culture 3R | not displayed | 3385 | not reported | not reported | 5 |
| Minotaure | not displayed | 1059 | not reported | not reported | 21 |
| CCAT | not displayed | 1960 | not reported | not reported | 16 |
| Place des Arts | not displayed | 16575 | not reported | not reported | 1 |
| Tourisme Trois-Rivières | not displayed | 1599 | not reported | not reported | 2 |

Do not infer optional property absence from a failure receipt, or classify a
nonblank cache as publishable. Audit actual results before changing traffic
signals. Existing last-good tests need to remain passing; the audit test
checks the observation of retained evidence, not a replay of real failures.

## Remaining acceptance work

* Tranche A: execute focused tests and QA audit, reconcile actual distributions,
  inspect representative last-good cases and temporal overlaps; then decide
  whether producer or measurement changes are justified.
* Tranche B: exact affected population links, Source/Property grouping,
  systemic Date-evidence visibility, archive disagreements, current exposure.
* Tranche C: applicability, concise counts and prioritization; preserve five
  dimensions and diagnostic detail. No additional score.
* Tranche D: delivery-interval Journal projection; explicit successful-import
  boundaries, ambiguous callback lineage retained, raw receipts available.
* Still open: Maskinongé, QA-copy applicability, measured PdA performance,
  visual/interactive acceptance, focused/full regression after new changes.

No new persistence or automatic operation is authorized by this audit.

## Focused verification and next correction

Operator reported the focused Health services/controller suite on the freshness
correction checkpoint `bdd5ebad`: 154 runs, 876 assertions, 0 failures/errors/skips,
9.716271s; line coverage 47.5% (5779/12167), branch 24.87% (1740/6996).
Full suite and browser acceptance remain open.

Latest failed attempts now have an additive read-only breakdown based on the
recorded attempt primary result: abort, OK, other/unknown. Aborts are grouped by
webpage, other failures by Source; exact counts with at most ten examples per
grouping, including distinct current non-pending Event identities. No inference
of HTTP request count, optional-field legitimacy, live failure or causal
relationship. Baselines omit example detail. No automatic change to severity.
New focused tests must run after this correction.

## Source-level actionability

Operator focused suite at `b29fff5c`: 156 runs, 893 assertions, zero failures,
errors or skips, 10.322042s. Line 47.68% (5832/12232), branch 25.10% (1763/7025).

The next correction reuses the currency projection to group Source-update
comparisons and actual saved problem statuses. Preserve the two existing
predicates (automatic selected own-source for currency; additionally selected
Source default for operational problem). Count affected distinct current
identity-resolved Events and unresolved-only identities separately, not by
summing Source rows. Rank examples by current exposure and then Statement
count; maximum ten Sources, three Statement links per Source. No severity,
selection, extraction, history or baseline payload change. These are examples,
not yet a complete affected-population filter. New focused tests pending.

## Date evidence visibility

Operator focused suite on `2f117cf5`: 158 runs, 909 assertions, zero failures,
errors or skips, 9.765032s. Line 48.04% (5907/12295); branch 25.24% (1778/7043).

Reuse the existing temporal reason membership for a prominent pre-funnel
Date evidence view, with exact current/unresolved-only and archive-horizon
counts and bounded examples. Unresolved-only missing/ambiguous Date evidence
gets a caution review item, regardless of schedule, not a new publication
failure or live outage. Past-only usable Dates alone do not trigger that item.
Current Date deficiencies remain in the existing required-field findings;
pending identities and confirmed history remain separate. Partial sample is
explicit; no changes to classification, exclusion, publication or persistence.
New focused tests pending.

## Exact affected populations

Operator focused suite at `5eb64d9f`: 161 runs, 933 assertions, zero failures,
errors or skips, 10.226950s. Line 48.26% (5956/12342), branch 25.37% (1791/7059).

The first affected-population slice uses a read-only HTML Health drill-down
with allowlisted filters and 50 rows/page, recomputing canonical Evidence on
each visit. Identity rows retain all inspected language representations;
Statement rows use the shared Source-update/problem predicates. Includes
current missing requirements (optional field), Date reason populations and
unresolved-only gaps, current archive-horizon disagreements, Source-update
and problem status (optional Source). No full assessment or diagnostic payload
load, no new persistence. Counts are exact within the inspected scope, not a
frozen snapshot across visits; partial scope explicitly labeled. Failed-attempt
and discovery URL populations remain separate follow-up work. New tests pending.

## Acquisition drill-downs

Operator focused suite at `d8829f78`: 165 runs, 967 assertions, zero failures,
errors or skips, 10.629775s. Line 48.67% (6060/12452), branch 25.81% (1838/7120).

Added failed latest attempt lists using the same scalar projection, timestamp
qualification and primary-result categories as acquisition observations. Event
and ResourceList scopes remain separate; Source, webpage and primary outcome
filters are allowlisted. Configured capture expected/acquired/missing URL lists
reuse Evidence membership and acquisition scope qualification. An unverified or
incompatible capture produces no count, not a zero. URLs are text, not new fetch
requests; saved page links are local. The separate acquired-without-extraction
finding counts webpages rather than URLs and is not included in these URL lists.
No producer, persistence, lifecycle or severity change. New tests pending.

## Presentation consolidation

Operator focused suite at `2b2149ca`: 168 runs, 990 assertions, zero failures,
errors or skips, 12.833273s. Line 48.95% (6129/12522), branch 26.31% (1887/7173).

Website detail now places operational attention above lifecycle evidence. The
same assessment summary retains its five dimensions, historical cleanup and
manual diagnostic controls under disclosure. Overview and Event-specific entry
points keep their existing layout. Detail uses one primary set of three risk
indicators with counts visible, separate extraction-age applicability, and
scope/currency notes on demand. Direct operational links are visible once in
the attention queue; repeated next-diagnostic links are suppressed there.
Current Event wording distinguishes identity resolution from Date certainty;
zero pairing/uncertainty side notes are reduced. No measurement or severity
changes. Browser layout and actual data acceptance remain necessary. New
focused tests pending; Journal delivery intervals remain separate.

## Delivery-interval Journal

Operator focused suite at `3fc522af`: 169 runs, 1002 assertions, zero failures,
errors or skips, 11.170550s. Line 48.94% (6139/12545), branch 26.64% (1942/7289).

The default HTML Journal selects an open chronological interval after the last
recorded successful import callback. Five closed interval boundaries per page,
with same-timestamp successes grouped, independent of receipt pagination.
Selecting an interval scopes the existing receipt query before filtering,
sorting and limiting. The raw receipts view remains available, and existing
JSON contract is unchanged. No new history or dataset lineage is inferred;
late callbacks retain recorded time and are not attached to a dataset.
Exact original Message links replace latest-attempt links. Successful import
receipt does not establish SHACL conformance, post-import success, recovery,
or a complete history. No interval failure based merely on elapsed time.
Historical boundaries use recorded timestamps, not RefreshCycle identity.
No new storage or producer changes; new focused tests pending. The interval
index lists boundaries/durations; exact operation counts by category and
provable per-dataset stage association are not supplied by this slice.

Older interval navigation selects the first older boundary by default. Open
intervals with a known prior boundary show elapsed time (not overdue status).
Import callback details display the parsed recorded outcome independently of
the raw receipt status/filter contract. No dataset association is asserted.

### Journal test helper correction

Operator run on `6c8660df`: 173 runs, 1019 assertions, zero failures,
three errors, zero skips, 11.236997s; line 49.41% (6247/12642), branch
27.28% (2010/7369). All three errors originate in the new DeliveryIntervalsTest
helper named `message`, which shadows Minitest's assertion-message helper.
Rename fixture helpers to `record_delivery_message` and
`record_successful_import`; retain every assertion and application behavior.
The corrected suite must be rerun; the errored run is not a passing checkpoint.


## Global Health and next priorities

Operator confirmed `3d48d88e`: 175 runs, 1076 assertions, zero failures/errors/skips.
Operator confirmed `7994a871`: 178 runs, 1114 assertions, zero failures/errors/skips.
Supplied HTML acceptance: 11 client artifacts, 1336 Messages; all configured
non-QA artifacts 70, 3817 Messages in the 90-day development window.
Historical production evidence is separate. Preserve reporting window and
cohort across drill-downs (`6f32d948`); tests for that change remain pending.

Risk hierarchy agreed with operator: confirmed system-wide disruption (0),
dataset delivery/import (1), ResourceList/discovery (2), Event identity and
lifecycle (3), publication-critical Statements (4), other Statements (5),
other findings (6). Client membership determines portfolio priority; a
confirmed shared system outage overrides individual site order. Use actual
impact to escalate a lower-level failure, e.g. a malformed optional triple
blocking import. Keep migration/parity risk distinct from client service
impact. Do not interpret missing evidence as failure or assume a shared
root cause from correlated incidents. External availability monitoring is
not implemented here. This slice aligns some existing Website triage
priorities; complete global operations queue, publishability-specific
Statement classification and correlation diagnostics remain future work.

The Journal now includes all artifact Messages and uses the same classifier
as historical accounting and latest export evidence. Category/state/date
and chronological interval filters precede exact receipt counts, cursor
and page limit. Counts describe retained receipts, not complete execution
history; independent queries can observe concurrent updates. Existing raw
recorded status and import-boundary predicate remain unchanged. Original
Message links retained; body text not returned. New focused tests pending.

Future reversible export quarantine and QA-copy containment experiments:
[#68](https://github.com/culturecreates/footlight-condenser/issues/68).
No export mutation or automated remediation in this PR.

Operator run at `79cb1980`: 181 runs, 1137 assertions, one failure, zero
errors/skips, 12.253316s. Line 50.09% (6423/12823), branch 28.22%
(2114/7492). The SQL projection guard rejected the new COUNT(*) aggregate,
which does not load diagnostic payloads. Use COUNT(id) on the existing
filtered receipt scope (id is a non-null primary key), retain the original
guard, and explicitly assert that a scalar diagnostic count occurs.
No change to receipt population, pagination or payload selection.
The corrected suite must be rerun.


## Portfolio request budget and deeper report design

Operator verified `fb609ae5`: 181 runs, 1146 assertions, no failures/errors/skips,
12.179706s; line 50.11% (6425/12823), branch 28.22% (2114/7492).

The former Console global Health exceeded the web request timeout. Keep
portfolio landing requests separate from full Event/Statement assessment.
The first operational-risk tab uses bounded latest receipt projections and
grouped incident counts, not per-Website Assessment, full diagnostic
payloads, external requests or job creation. The Artsdata history tab
retains its existing date-window accounting. Actual database timings
and query plans must be measured; the Messages table currently has no
artifact/time index in the inspected schema. This is not a performance
guarantee. Current publication requirements and Statement exposure are
explicitly not assessed by this projection.

For a deeper portfolio report, reuse the existing transition workflow
pattern (`data-workflow-follow`, status JSON with `html` and `finished`,
no-store, retained status receipts). Compute canonical Health assessments
in bounded background work, with per-Website progress, failure isolation,
immutable completed evidence, explicit assessment timestamps and scope,
configuration comparability, retry/cancellation and a readable previous
completed report. Do not reuse transition admission jobs or create a
second independent Health scoring model. Polling must only read status
and compact report projections, never recompute a full portfolio. A long
report is acceptable; a long blocking HTTP request is not. Deep report
orchestration is not implemented by this slice.


## Background portfolio report — first durable slice

Operator verified `4b8aab72`: 183 runs, 1163 assertions, no failures,
errors/skips, 11.750715s. Development HTML: 11 clients/0 lightweight
findings, all 70 Websites/6 findings (PdA collection, four scheduling
markers, Le Carré 150 blocked fetch). Both responsive by operator
observation; exact timing and production performance unmeasured.

New persistent portfolio report and per-Website items. Explicit POST,
one active report per cohort, frozen Event-content selection excluding
QA copies, serial background canonical Assessment, per-item failure
isolation, session-lock recovery/resume, immutable terminal item evidence,
configuration digest check before/after. Compact per-item summary for
polling and separate download of retained assessment. Reuse existing
transition workflow JS, no new polling code, no live fetching or
publication. Previous finished report link retained. Partial 2000-page
limit and different assessment times disclosed; no atomic portfolio
snapshot or verified live correctness. No automatic dispatch from GET.

First slice does not implement cancellation, periodic reconciliation,
retention policy, full cross-report comparisons, or merging live
operational/Artsdata findings into the saved report. Explicit resume
can recover interrupted reports; duplicate jobs are serialized. New
migration/schema supplied together; schema needs verification by Rails
on the isolated QA database. Focused tests pending.

Operator run at `8b8f995f`: 186 runs, 1174 assertions, zero failures,
two errors, zero skips, 12.340492s. Line 50.47% (6553/12985),
branch 28.51% (2156/7562). Reuse of an active report raised NameError
because the return operand preceded its local-variable assignment in a
modifier conditional. Assign before the guard. The controller test was
using the configured Sidekiq adapter; explicitly select and restore the
test adapter as in HealthControllerTest. Retain all assertions and
production queue configuration. No schema change; rerun on the same
disposable portfolio test database without reset.


## Portfolio scope correction

Operator verified `0dc04f28`: 186 runs, 1194 assertions, zero failures,
errors/skips, 11.628595s. Report #1: 11/11 client Websites, 1194/1194
Event webpages, zero unavailable, 14 findings, operator-observed 4–5s
end-to-end. Report #2: 60/60 Websites, zero unavailable, recorded
request-to-finish about seven seconds. Three templates generated spurious
missing-ResourceList findings.

Add explicit Website operational_status (active default, inactive),
independent of refresh schedule, migration mode and monitoring. Operator
selects inactive sites; do not infer inactivity from empty inventory,
stale Dates, or disabled schedules. Reuse WebsiteIndexGroups template/test
classification, including QA copies. Shared eligibility filters the
lightweight operations queue and new comprehensive report selection;
the latter still requires Event content. Historical report membership and
retained Artsdata accounting are unchanged. Existing Website diagnostics,
scheduler, fetch, extraction, lifecycle, transition and publication behavior
are unchanged. Migration/schema supplied; focused runtime tests pending.


## Risk order and Health table sorting

Operator verified `0c8146e0` after stashing local schema normalization:
189 runs, 1215 assertions, no failures/errors/skips, 11.881411s;
line 51.67% (6863/13283), branch 29.10% (2242/7704).

Shared default operational ordering: confirmed P0 first if present,
then client cohort, priority, known affected count descending, affected
webpage representations descending, danger before caution, deterministic
name/ID/code ties. Counts are typed and never parsed from prose or inferred
from total Website size. Generic schedule/blocked-cycle/fetch findings
now consistently use P6 in both perspectives; specific confirmed
discovery/delivery failures retain P2/P1. Previous saved reports are
immutable and lack the new count fields until rerun. No combined score
equates Statements, identities and webpage representations; priority is
an impact category and count a triage tie-breaker. Unknown remains unknown.

Audited Health views in this PR. Shared browser-side sortable headers for
the bounded report history, progress, operational findings, global queue,
Artsdata tables, Statement/Date/attempt evidence, dimensions, discovery
comparison, interval selection and displayed affected-population page.
Existing Journal server-side sorting/cursors unchanged. Action/example
columns are not sortable; population sorting is explicitly page-local.
Manual report sort survives existing status polling. No schema changes;
runtime Ruby/JS tests and browser acceptance pending.


## Statement status, current required-field exposure and Source currency

Operator verified `1da011e1`: 191 runs, 1223 assertions, zero failures,
errors/skips, 12.717160s. Line 51.68%, branch 29.25%. Reports #3 and #4
both completed 57/57 sites, zero unavailable, approximately six seconds.
Browser interactions and JS test results remain unverified.

P4 for current identity-resolved required-field Sources (Title, Dates,
Location, VirtualLocation), P5 for remaining exposure. Existing canonical
current requirements establish whether a corresponding requirement is
actually missing, without attributing cause. Within each impact class,
saved missing/problem status first, failed latest attempt with OK/Updated
status second, timestamp-only Source currency third; numeric affected
count descending within the tier. Expected missing physical/virtual
alternative on a current Event is not promoted when location requirement
is satisfied. Preserve legacy problem-status selection and currency totals,
manual protection and exact drill-down. Currency can overlap other
findings; counts must not be summed. A Source timestamp does not prove
DSL changes; OK/Updated is not independent value validation. Retained
attempt provenance is time-qualified by AcquisitionObservation. Additional
bounded scalar query for attempt classification; performance to verify.
No schema change; focused tests pending.


Operator run at `158b7b62`: 193 runs, 1242 assertions, one failure,
zero errors/skips, 12.643125s. The overdue/stale controller test assumed
the old first operational issue (P6 schedule marker). New current
required-field currency (P4) correctly takes precedence; both issues
are still shown in the ordered Website Health summary. Update the test
to check both exact priorities, the new next-diagnostic route, both
visible findings and investigation links, without requiring duplicated
lower-priority prose in the next-check panel. No production logic
changes. Rerun pending.


## Report scope submission

Operator verified `3dc03a2b`: 193 runs, 1249 assertions, zero failures,
errors/skips. Client report #5 completed 11/11, 1194/1194 webpages,
zero unavailable, about two seconds. Currency totals 258 current
required-field plus 333 other Statements reproduce the earlier audit.
Operator reported twice selecting all reports but getting clients.
The old GET Apply selector and separate POST button used the loaded
cohort, not the current selection; this explains the observed behavior
if Run was clicked without Apply (browser sequence not independently
observed). Submit selected cohort in the same POST form. Separate
history navigation is explicit and read-only. Show actual persisted
scope in the report heading. Invalid requests fail closed; empty
valid scopes display the error in that scope, not client fallback.
Regression tests cover a client report already active, all-sites
submission including a nonclient, same-cohort reuse, and errors.
No schema changes. Runtime/browser verification pending.


Operator run at `6e33f6d0`: 195 runs, 1271 assertions, one failure,
zero errors/skips, 11.854861s. The empty-cohort test fixture has
selected Event Sources, so it is correctly eligible even with zero
saved Event webpages. Explicitly mark the fixture inactive before
testing an empty eligible cohort. Assert the original source-based
eligibility and inactive exclusion; preserve the test for including
a nonclient with selected Event Sources but no saved Event webpages.
No production changes. Rerun pending.


## Global table ordering

Report #8 confirmed All Event sites, 57/57 complete, 0 unavailable,
approximately six seconds. Operator supersedes client-first ordering:
priority globally first (P0 highest), attention tier, measured affected
count descending, webpage count, danger, client tie-breaker, stable
name/ID. Applies to saved reports on rendering and lightweight operations.
Artsdata accounting puts urgent/review states before healthy/unverified
rows and sorts exposure before client tie. Progress puts failed/running/
queued before completed, largest assessed count first within state.
Category accounting and Date reasons now display largest counts first.
Shared Admin/Harmonized headers use a typed-key first direction policy;
Health numeric/date headers default descending with explicit P0 ascending.
Monitoring adds server-side occurrence/date/site/kind sorting before
pagination. Messages exposes its existing server-side date sort.
AGENTS.md records application-wide ordering policy. This is not a full
conversion of every legacy table: unsorted columns in custom transition,
pacing, cache details, lifecycle and other views still require audit;
preserve paired rows and sequential workflows. No schema changes.
Tests and browser validation pending.

Fetch pacing host and deferred-job bounded tables now expose sortable
headers; suspended/cooling hosts first, delay descending within tier;
suspended jobs before waiting, latest updated first within tier. This
sorts the existing bounded display, not the complete database population.
Refresh-cycle/task tables retain existing ordering pending a separate
state-semantics review. No admission or scheduling changes.


## Density controls and empty-cohort regression

Operator run at `3590167a`: 209 runs, 1384 assertions, one failure,
zero errors/skips, 12.914388s. Other eligible Websites in the test DB
mean disabling the individual fixture does not establish an empty
portfolio. Isolate the controller error-path test at PortfolioScope.select
while retaining actual eligibility regression tests elsewhere.
No production selection changes.

Shared gear for harmonized, Health sortable, Website index, Monitoring
and Messages tables, with tab-local preferences keyed by report table
key where available, otherwise page and table index. Reapply after
workflow polling. Tight changes row padding only; Relaxed restores
existing table style. Pairing retains its server-side density link;
Journal uses matching gear presentation with its existing server-side
density parameter. Other custom tables are not yet fully covered;
track under issue #69. JS and Rails regression tests pending.

## Staging blocker: repeated empty optional extractions

See [incident and correction](optional-event-empty-extraction-2026-12-10.md). Narrow empty-to-empty check fix; existing refresh cycle gate preserved. Operator will run local tests and deploy. Runtime validation pending.

## December 10 staging follow-up

Operator reported 129 runs / 731 assertions, no failures/errors/skips for optional empty extraction correction, deployed the correction and cleared 106 Sidekiq retries. At ~13:07 EST seven retries remained, cycles #2/#3/#4 unchanged (106 unfinished), new Danse Danse #7 blocked at 11/18, Gatineau #6 exported 16/16. Seven retries are not yet joined to the seven Danse Danse tasks. No verified recovery of the prior cycles. Recover through recorded tasks, not by bypassing export gates.

Messages index must ignore sticky Website context: absent, empty and explicit all are global; pagination and clear/sort links preserve explicit all. Picker uses ordinary Event content eligibility and excludes template, QA/test and entity/non-event sites; keep ResourceList artifacts with recorded delivery Messages (Gatineau). Raw global history and explicit artifact drill-downs remain unfiltered by picker eligibility, including historical or special artifacts; an explicit outside-list artifact is shown only as the current choice. No callback or delivery accounting changes. Controller regression tests added; local run pending.
