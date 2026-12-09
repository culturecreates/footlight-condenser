# Website and Event health: saved-evidence assessment (issue #34)

## Architecture decision and scope

Health evaluates evidence about the pipeline; it does not operate that pipeline.
A **Website** assessment asks whether expected source Events are being acquired,
processed and delivered, with separate dimensions for Coverage, Correctness,
Consistency, Freshness and Reliability. An **Event** assessment inspects one
resolved resource and its known same-website language representations. A
**Statement** contributes a particular value, selection, review status, extraction
age and provenance. A Statement failure is not automatically a site-wide outage.
Correspondence holds are scoped to those known representations in an Event view;
the Website view retains all recorded holds. Collection/delivery attempt receipts
describe source-pipeline context; they do not prove an Event defect.

This first vertical slice offers a routine summary on Website and Event webpage
detail pages, and a bounded asynchronous **Run saved-evidence diagnostic** action.
It identifies coverage blindness and actionable saved-data problems without
making network requests. It does not establish live semantic accuracy, complete
publisher-catalogue discovery or successful Artsdata delivery.

`Health::Evidence` reads existing records. `Health::Assessment` is the single set
of shared definitions. `Health::Risk` explains priority. Existing
`Events::ResourcePublishability` defines required-field usability; existing
`SavedEventDates.parse` validates supported Date values. Individually selected
reviewed Dates remain visible even when their Source's template default is off.
No health code changes publication eligibility or selected Statement semantics.

`ResourceLists::WebsiteStatus` remains the discovery/acquisition workflow view;
it is not repurposed as a health engine. `WebsiteInventoryFreshness` is not used
for the coverage denominator because its publishable-candidate filtering could
hide URLs that were never acquired. Health never calls `CoordinatedRefresh`, the
Statement refresh service, `PipelineEvaluator`, network diagnostics, export jobs
or Databus APIs. A healthy migration comparison is not a prerequisite.

## Populations and denominators

- The source population comes from a saved, digest-valid **complete configured
  ResourceList capture**, from an ordinary refresh or successful read-only list
  test. Successful actual fetch provenance and source observation timestamps are
  required for independent source evidence. Static configured arrays, missing
  timestamps and retained HTML from failed responses cannot establish currency.
- Coverage compares these eligible source **URLs** with **all acquired Event
  webpages**, regardless of publishability. It separately reports missing
  acquisition and acquired URLs without any saved extraction. It never invents
  bilingual Event counts from pairing keys or list positions.
- Resolved same-website RDF identities are distinct Event units. Known language
  representations contribute together to required-field assessment. Private
  provisional identities remain separately counted candidate pages. Pending
  identities are not automatically incorrect pairs.
- Current assessed resources include future/ongoing Date evidence and URLs in
  the latest comparable independently observed source population, unless
  independently proven historical. Undated listed Events therefore still count
  against current required-field quality.
- Confirmed history requires a current operational past-event receipt with a
  positive publisher past-event marker and no contradictory future Dates or
  invalid reviewed Date choice or unsupported nonempty Date representation.
  This does not apply or change exclusion policy.
  Archive timestamps, URL age, XML `lastmod` and missing Dates are never history
  evidence. Past-only schedules without independent lifecycle proof remain
  unresolved in this deliberately conservative first slice.
- Unresolved time is explicit and may overlap current/listed Events. Historical
  provisional pages are not described as resolved historical Event resources.
- Routine and diagnostic assessment inspect at most **2,000 source Event pages**.
  The response contains inspected/total counts and `complete_sample`. Limited
  assessments never certify full-site field health. Coverage acquisition can
  still count the complete saved URL inventory using a separate query.

Counts do not prove the configured DSL covers every Event the publisher offers.
`confidence.inventory_scope` is `configured_resource_list_capture` and publisher
catalogue completeness stays unverified. Internal entity URI pages are excluded
from the Website source-page cohort; an explicit Event page scope can inspect its
known resource representations. Future source-domain/entity modelling is separate.

## Risk calibration and uncertainty

There is no overall health score or publishability percentage advertised as site
health. Per-dimension findings carry affected count, denominator, unit, impact,
observation age where available and drill-down links.

Initial impacts are Dates/acquisition/workflow failure **4**, Title/Location **3**,
identity-pending **2**, integrity **5**. These are transparent initial operator
triage conventions, not statistically estimated probabilities. Measured exposure
is affected / assessed units. `likelihood` remains null. For observed data issues,
priority is impact × exposure: priority >= 1 is **Danger**, otherwise **Caution**.
Thus 50% missing Dates outranks 2% missing Location. Latest failed workflow attempt
uses `recorded_attempt_outcome`, explicitly a different unit from Event prevalence.

Potential unsafe established identity associations and multiple same-language
owners of one RDF Event are **Stop** regardless of prevalence. No repair or RDF
reassignment follows automatically. Missing counterparts and insufficient
independent bilingual evidence remain uncertainty, not proven bad pairs.

**Unverified** is distinct from failure. `Observed` means only that the stated
saved-data measurement was made, not that live values are correct. Confidence is
orthogonal: completeness, inventory comparability/currency, live semantic accuracy,
review-history evidence and Artsdata delivery are explicit. Quiet observations
have no warning banner. Text labels accompany severity colors; section navigation
colors are unchanged.

## Age, attempts and delivery

Capture time comes from the actual source fetch, never record `updated_at` or the
moment Health was viewed. Selected Statement extraction time and Source changes
are separately reported. Since definition version 2, extraction age and Source-update
comparison use selected non-manual Statements from Website-owned Sources,
regardless of Source default selection, within the inspected saved Event scope.
Manual Statements remain authoritative for saved data, but their age and Source
updates are not automatic refresh obligations. Manual Source-update comparisons
are retained separately as observations. Other excluded selected Statements are
counted explicitly. This is not a census of all runnable Sources or webpages.
Version 1 counts included manual Statements; do not compare the versions as a
trend. With a configured schedule, the initial currency target
is one refresh interval plus **25% grace**, exposed with its basis. This needs
operator calibration; age beyond that target is uncertainty, not proof of bad
values. Without a schedule there is no invented global freshness deadline.

Latest normal attempt, latest independent source diagnostic and last successful
import/capture are separate. A failed/new diagnostic
cannot erase a prior completed result. A running receipt is not a pass. Diagnostic
configuration fingerprints are compared to current definitions before and after
execution. Older results remain inspectable and are marked not comparable.

Existing scheduled export code updates `last_refresh` when work is queued and
schedules export after a delay; neither is proof of successful Artsdata delivery.
This slice has no trustworthy persisted end-to-end delivery receipt and reports
that dimension of Reliability as unverified. QA copies have no automatic schedule
or publication obligation. Nothing starts Artsdata publication from Health.

## Diagnostic lifecycle and safety

`HealthDiagnosticRun` stores scope, options, fingerprint, queued/running/completed/
failed states, start/finish timestamps, bounded counts, immutable completed results
and sanitized error codes. Only this new table is written by a diagnostic.

POST records `queued` before dispatch. Concurrent requests share one active receipt
per Website/Event scope, enforced by a partial unique index and Website row lock.
The job holds a PostgreSQL session advisory lock for its entire execution. Recovery
marks a running receipt interrupted only after obtaining its abandoned lock; age
alone cannot fail a live worker. Re-delivery of a terminal job is a no-op. New
requests preserve previous evidence rather than overwriting it. The same explicit
control can redispatch queued work or check a running worker
and retry only if its session is gone. HTTP GET only reads; it never recovers or
starts jobs. POST retains authentication and CSRF.

Results describe observations collected during the diagnostic, not an atomic
publication-admission snapshot. They cannot authorize import or publication.
Terminal records are immutable through normal model updates. Explicit deletion of
their parent Website/webpage cascades diagnostic records, so adding Health does
not block existing authorized deletion workflows. No diagnostic deletes parents.

The routine summary degrades to Unverified if assessment code cannot read valid
evidence, leaving operations available. A strict diagnostic failure records its
own failed receipt; it is never relabelled a successful current assessment. Error
messages, credentials and DSL contents are not copied into Health results.

## Integration and independent branch

This branch starts from PR #31 snapshot
`65dd4c37f34fb58788843e9fd3587390309d3593`, also the issue's reference head. It uses
that branch's acquisition/pending fields and ordinary evidence receipts. The PR
is stacked against the PR #31 feature branch to expose only Health changes; PR
#31 itself is not updated. Retarget/rebase after the discovery branch integrates.
A two-line ERB `case/when` whitespace syntax fix is included because the inherited
Website workflow partial otherwise cannot compile and prevents rendering Health.
It does not change discovery or pairing behavior. No queued-state redesign of the
ResourceList workflow is included.

Footlight app's current React `src/services/externalSource.js` uses the calendar
backend's entity-search API; this inspection did not establish an existing
five-dimension Health implementation. Condenser owns these source-pipeline facts.
The read-only versioned JSON endpoint is the reuse boundary:

- `GET /websites/:website_id/health.json`
- `GET /webpages/:webpage_id/health.json`

Both return the same `assessment` schema, explicit scope and diagnostic receipts.
The Event route includes known sibling-language evidence. A future Console/backend
adapter must map its source/calendar identity to Condenser's Website identity and
consume these definitions rather than implement another scoring engine. No
cross-repository or authentication integration change is made here.

## QA and follow-ons

Use a disposable, branch-specific PostgreSQL test database; no private snapshot or
live service is required. Apply migration `20261202030000`. Focused commands:

```bash
RAILS_ENV=test CONDENSER_LOCAL_TEST_DB=footlight_condenser_health_test DISABLE_SPRING=1 \
  bundle exec ruby bin/rails test test/services/health test/controllers/health_controller_test.rb
node --test test/javascript/*.mjs
npm run build
RAILS_ENV=test CONDENSER_LOCAL_TEST_DB=footlight_condenser_health_test DISABLE_SPRING=1 \
  bundle exec ruby bin/rails zeitwerk:check
git diff --check
```

On a safe QA copy, inspect Website Health, follow a missing-field link, open an
Event's scoped Health, then request a saved-evidence diagnostic. Observe Queued →
Running → Completed/Failed; reload its status page. Inspect a previous result after
changing configuration on the disposable copy. Confirm no business changes or
export/refresh jobs occurred. The default diagnostic never crawls the site.

### Observed verification

The isolated branch-specific database was `footlight_condenser_health_test`.
No staging, production, Danse Danse QA or PdA snapshot database was used.

- Final broad non-browser regression: **3,277 tests / 20,846 assertions /
  0 failures / 0 errors / 1 existing ticket-extraction sentinel skip**.
  It includes all **39 Health assessment/controller/job tests**, the final
  unsupported-Date and timezone safeguards, retry controls, retained independent
  source diagnostics, and Website-versus-Event correspondence scoping.
- The host-page/workflow integration subset passed **181 tests / 1,472 assertions**
  before the final Event-scope regression was added; the full run above includes
  that correction and regression. Earlier focused Health checks passed **37 tests /
  183 assertions** before the last two correspondence-hold cases were added.
- JavaScript: **42 passed**. Asset build, eager loading, migration rollback and
  forward application, and whitespace checks passed.
- No browser/system, live-publisher or actual Artsdata-export pass is claimed.

The full-suite command, with the disposable test database environment selected:

```bash
bundle exec ruby bin/rails test \
  test/controllers test/docs test/helpers test/integration test/jobs test/mailers \
  test/models test/presenters test/queries test/scripts test/serializers \
  test/services test/shared test/tasks test/test_hygiene \
  test/foreign_key_ordered_fixtures_test.rb
```

Prioritized follow-ons: explicitly authorized bounded live value comparison using
existing diagnostic fetch/cache contracts; independently certified publisher-wide
inventory and horizons; Price/Location/relationship semantic corroboration;
reviewed-Statement mutation history; trustworthy Artsdata delivery receipts and
baseline-drop calibration; richer progress for slower live diagnostics; Console
adapter and browser accessibility/visual QA. Existing fetch helpers can write
cache records, so a future live diagnostic must disclose and test that exception.
None of those missing proofs is represented as healthy in this implementation.

## Health v2 — prioritized TODO and acceptance plan (2026-12-09)

**Status: H1 in progress; first focused implementation validated, second slice validated; transition evidence slice validated; ordinary acquisition evidence slice validated; timestamp provenance validated; initial baseline capture pending local validation.** This section is the forward work plan;
the preceding sections describe the original saved-evidence slice and its historical
verification. PR #67 (head `9827090f6c02ee3c1fe36ec05b826725c7b1163e` at review) is a draft stacked on #66.
Its latest focused-run report was 62 tests / 349 assertions / 5 failures / 0 errors
at `e2a1ed7`; follow-up fixes `15877a0` and `9827090` have not been locally
rerun at the time of that report. The operator subsequently reported a green focused run on the pre-H1 checkpoint (84 tests / 486 assertions / 0 failures / 0 errors / 0 skips, 7.740841s; line 43.02%, branch 19.88% for the focused selection). Full regression remains pending; this is not qualification of subsequent H1 changes. Use `bash script/run_local_tests.sh`
with the guarded disposable test DB; see [local runner](local_test_runner.md).
Do not merge or deploy merely because a new Health check passes.

### H0 — purpose and non-goals

Health is a shared, read-only interpretation of evidence about the pipeline, not a
second pipeline. Start with per-Website definitions; later aggregate them into
all-sites **Operations**, **Health** and temporary **Transition** perspectives.
These views consume the same definitions rather than maintain separate scoring
engines. Console will eventually be subsumed; preserve its review workflow and
useful Event diagnostic traces, not its independent renewal-based health score.

Approximately 15 principal and 20 secondary websites need monitoring. Importance
affects triage, scheduling and notifications, not definitions of valid data.
Preserve existing user/website scope, QA-copy exclusions from scheduled and
publication obligations, and explicit no-schedule states. Keep Health GET and
saved diagnostics free of publisher requests, refresh/enqueue side effects
(other than explicit diagnostic dispatch), reconciliation, repair, archival and
export. Any later active diagnostic is a separate explicitly authorized operation
with disclosed cache effects. Never weaken fetch/cache, identity, selected
Statement, historical exclusion, pacing, export or migration safety contracts.

### Development gate — consolidate before expanding history (2026-12-09)

The current H0–H7 sections are capability requirements, not a linear list
of unfinished work. See the high-level checkpoint at the end of this document
for tested, partial and deferred items. Freeze feature expansion of PR #67
until its parent branch is synchronized, the integrated tests/migrations are
validated, and the current Health UI and measurement contracts are accepted.
Do not implement the full H4/H5/H6/H7 programme in this draft. Keep export
suspension in a separate operational PR. Next release slice: useful current
Health and a trustworthy retained baseline/journal; then small daily history
and urgency slices, not parallel new engines.

### H1 — canonical measurement and evidence contract (first tranche)

- [ ] **H1.1** Inventory current definitions and producers at the exact branch head:
  `Health::Evidence`, `Assessment`, `Risk`, `TypeInventory`, `HealthHelper`,
  `Events::ResourcePublishability`, `SavedEventDates`, ResourceList receipts,
  CacheHealth/CacheHealthMaterializer, Wringer cache evidence, MonitoringIssue,
  TransitionRun/TransitionEvidence, refresh cycles, lifecycle runs and Artsdata
  Messages. Audit Console `dashboard-monitoring` DashboardBuilder,
  MetricsInterpreter, PipelineBuilder/PipelineEvaluator and Condenser API producers.
  Mark each retain/redefine/consolidate/missing; verify source timestamp semantics,
  scope, ownership and existing tests rather than treating API names as definitions.
- [ ] **H1.2** Introduce small versioned measurement/evidence contracts behind
  `Health::Assessment` without replacing its existing consumers in one change.
  Each measurement has a stable key, website/resource scope, population/filter,
  unit (URL, webpage, RDF identity, occurrence, Source, Statement, attempt),
  value/numerator/denominator, observation time or interval, assessment time,
  evidence references, applicability, completeness, configuration compatibility
  and definition version. Preserve unknown as null and distinguish zero, partial,
  stale, not applicable and unavailable. Distinguish observation from finding
  and recommendation. No percentages across incompatible populations.
- [ ] **H1.3** Correct positive overall Health wording/state: saved required-field
  success alone cannot establish overall Health. Keep positive saved completeness
  visible, but source coverage/currency/reliability/delivery remain independent.
  An absent observation is not a failure; an evidenced applicable failure must
  remain visible. A successful transport is not proof of intended-resource
  retrieval. Move status interpretation toward the assessment layer, preserving
  existing semantic safety and navigation contracts.
- [ ] **H1.4** Expose temporal assessment coverage and why a population is not
  assessable (including zero current resolved from nonempty saved scope).
  Do not infer a broken site from a legitimate empty/off-season catalogue.
  Never represent 0/0 as 100%; a bounded 2,000-page sample cannot certify
  whole-site quality. Preserve existing historical proof rules.
- [ ] **H1.5** Add focused contract, controller/API, read-only and acceptance
  regressions. Establish legacy/new metric parity where definitions are unchanged;
  document intentional definition changes. Do not add tables, schedulers or
  a dashboard rewrite in tranche one unless an independently justified need arises.

### H2 — shared observation, discovery and operational evidence

- [ ] Read existing backend-aware origin evidence through scoped adapters: last
  attempted and last valid successful origin observation, result classification,
  destination/content suitability, actual serving/tested backend, preserved
  last-good source timestamp and applicable exposure. Cache reads/extraction
  dates are not origin observation dates. Unknown age is not zero.
- [ ] Measure ResourceList discovery and Event-detail observation independently.
  For each applicable RL capture record attempted/succeeded/partial/failed,
  distinct URLs, observed time, configuration revision, additions/removals,
  exclusions, acquisition progress and overlap with other lists. Coverage of a
  configured capture is not independent publisher-wide completeness.
- [ ] Surface applicable unresolved acquisition incidents even if subsequent work
  was not attempted or last-good data meets requirements. Distinguish a serving
  failure from a shadow-only discrepancy; historical run evidence is not current
  transition certification. Reuse classified retrieval outcomes; avoid scraping
  or inferring a Cloudflare/redirect cause from Health alone.
- [ ] Reuse MonitoringIssue's persistent first/last/occurrence/resolution
  semantics where suitable. Transition diagnostics may inform Health but must
  not masquerade as production operations or silently resolve ordinary incidents.
  Preserve failed attempts alongside previous complete evidence. Review storage
  and resolution contracts before adding a parallel incident model.

### H3 — initial baseline and operational journal

- [ ] Establish an initial, explicitly time-stamped and evidence-scoped baseline
  for each operational website; record current configuration, measured resource
  populations, discovery/retrieval/processing/delivery observations, limitations
  and publisher programming profile if known. Initial baseline may be impaired;
  it is not a verified healthy reference. Keep latest verified reference and
  significant structural-change boundaries distinct from routine revisions.
- [ ] Build a chronological projection of existing ResourceList, refresh cycle,
  lifecycle, Monitoring, Transition, Health diagnostic and Artsdata receipts;
  include configuration changes, successful operations and meaningful outcomes
  as well as failures. Audit existing revision/history and retention first.
- [ ] Persist only missing significant evidence: configuration revision/diff or
  safe reference, timestamp, affected component/sites, actor when available,
  actual execution revision, run/correlation identifiers and meaningful
  before/after counts. No credentials, full HTML, RDF graphs, individual
  Statement value history or per-request event-sourcing log. Capture execution
  revision, not simply the configuration at queue time.
- [ ] Source revision history must be checkpoint-based, not an edit-by-edit
  operator journal. Routine working saves and experimental previews are not
  significant events. Establish meaningful configuration references explicitly
  (accepted/ready checkpoint) and automatically at consequential operational
  boundaries when the effective configuration has changed. Coalesce the net
  changes since the previous retained checkpoint. Keep intermediate revisions
  if they were actually used by consequential operations, even if later
  corrected. Deduplicate unchanged configurations and reference existing DSL
  library versions rather than copying their bodies. Development convenience
  must not suppress real serving-site failures or evidence of applied changes.
  No mandatory start/end editing session, and no model after_save journal row
  for every Source edit.
- [ ] Consolidate repeated equivalent failures into incident counts and time
  bounds; routine successes into summaries/last-success observations. Preserve
  open incidents until evidence-backed resolution. Do not claim exact historical
  membership or distinct counts where the underlying receipt has been purged.
- [ ] Introduce only the minimum additional persistence needed after schema
  audit (candidate baseline, compact snapshot, significant journal entry).
  Keep existing receipts authoritative; do not duplicate their payloads.
  Add idempotency, concurrency, scoped access and retention tests.

### H4 — Event lifecycle, data quality and informational exposure

- [ ] Separate four axes: temporal status from usable saved occurrence Dates
  (future/ongoing, past-dated, unknown), identity ownership/reconciliation,
  archive/retention state and independently confirmed historical exclusion
  eligibility. Past-only Dates do not authorize exclusion or deletion. Preserve
  reviewed Statements and established RDF identities.
- [ ] Report actual distinct populations, pending representations, current Events
  outside archive horizon, unresolved-Date reasons, assessment coverage and
  population movements (new, archived, reactivated, purged, merged/split).
  Bilingual joining is not loss; missing/uncertain Dates never deny acquisition.
- [ ] Compute forward Event horizon and distribution from usable occurrence Dates
  (not archive dates), including current known and publication-ready populations.
  Distinguish distinct Events and occurrences; report undated/unassessed groups.
- [ ] Separate origin, discovery, extraction and configuration currency. Audit
  selected Statements predating relevant Source revisions; show affected distinct
  Sources, webpages, properties and Events. Reuse current publication contract,
  distinguish required-data usability from semantic publisher accuracy, and
  preserve human review workload separately from observed defects.
- [ ] Quantify known stale-source exposure by Event proximity (initial policy:
  next 7 days, 8–30, 31–90, beyond 90; ongoing and unknown Dates explicit).
  Distinguish potential missing Events from potentially changed known Events.
  An inaccessible calendar cannot establish the number or proximity of missing
  Events. An approaching Event can become urgent without a new failed job.
  Severity, exposure, urgency and confidence remain independent; no opaque score.
- [ ] Measure People/Places/Organizations by reference integrity and affected
  current Events, not uniform refresh-age targets for static resources. Keep
  required reference completeness distinct from optional data.

### H5 — historical measurements, trendlines and change impact

- [ ] Collect compact daily snapshots as soon as definitions stabilize for
  actively scheduled operational websites (up to ~35 sites). Unscheduled
  websites are inactive for routine deterioration monitoring; QA copies
  have no serving schedule obligation. Preserve existing history and support
  explicit on-demand assessment. Do not create daily deterioration alerts,
  freshness failures or routine snapshot work for intentionally inactive sites.
  Distinguish an absent schedule from a partially configured schedule that
  cannot run. Preserve absolute counts and ratio denominators; distinguish
  failed, unavailable, unmeasured, inactive and unchanged observations. Use
  source times and assessment times separately. Retain daily history through
  DB cleanup.
- [ ] Relate observations to the expected operational refresh schedule and
  actual run receipts. Capture significant completion/failure boundaries;
  keep a daily independent observation for active sites even when scheduled
  work fails to start. No extra publisher fetch for Health sampling.
  Store schedule settings/time basis and distinguish due, not due, queued,
  running, blocked, completed and independently unverified outcomes.
  Reuse the scheduler's actual calendar and time-of-day rules; do not infer
  successful execution from last_refresh. Preserve schedule changes and
  inactive intervals as annotated gaps; on reactivation establish a new
  observation boundary rather than treating the inactive gap as an outage.
- [ ] Capture material operation boundaries and significant changes in the journal
  (a two-hour RL regression can disappear from daily closing values). For suitable
  gauges preserve daily opening/minimum/maximum/closing, observation count and
  observed incident duration with timestamps; counters retain sums, rates retain
  compatible numerator/denominator, missing data remains missing. Never infer
  continuous outage duration from sparse observations alone.
- [ ] Initial retention proposal: five years of compact daily summaries and
  significant changes, verified baselines and unresolved incidents retained
  independently; detailed operation receipts follow existing policies. At this
  scale defer monthly compaction until actual measured storage warrants it.
  Measure DB footprint and calculation time; bounded queries and materialized
  latest state should avoid full Statement scans on every dashboard request.
  Detect failure of the Health measurement process itself.
- [ ] Show compact sparklines and detailed selectable windows with annotated
  configuration revisions, structural changes, significant operations and
  recovery. Unknown observations appear as gaps, not zero. Annotate incompatible
  metric definitions/cohorts/revisions; do not splice incompatible baselines.
- [ ] Detect state transitions, abrupt changes, sustained deterioration,
  instability and correlated changes using transparent rules before complex
  statistical learning. Learn programming expectations only from sufficiently
  reliable comparable evidence; a normal annual/seasonal decline or a small
  verified redesigned catalogue is not deterioration. Do not learn outages as
  normal behaviour.
- [ ] Compare material before/after changes using comparable cohorts and record
  potential versus observed downstream impact. Preserve operation lineage across
  asynchronous discovery, acquisition, extraction, identity and delivery.
  Temporal proximity is correlation, not causation; same-document replay with
  pinned DSL revisions can establish controlled causal evidence. Later optionally
  provide advisory pre-save regression comparisons using existing replay safety.
  Avoid automatic blocking of legitimate configuration changes.

### H6 — delivery, findings and recovery

- [ ] Preserve independent DataID, SHACL, import and post-import results in
  `Health::ArtsdataExportEvidence`; scope to the applicable attempt and exact
  artifact. Add export/import cohort lineage and RDF identity reconciliation
  where evidence supports it; queueing/export creation is not delivery.
  Successful import can coexist with SHACL failure.
- [ ] Normalize findings and operational issues without changing underlying
  publication safety. Integrity Stop is scoped to the affected resource; it
  need not outrank a site-wide outage for remediation. Group common causes only
  where evidence supports them and deduplicate affected populations.
- [ ] Keep operator-confirmed structural changes and blockers visible through
  remediation, recovery verification and post-recovery reconciliation. A new
  configuration or quiet period does not automatically resolve an incident.
  A successful fresh observation alone does not prove all missed/new/changed
  Events were reconciled and delivered.

### H7 — presentation and portfolio aggregation (after measures)

- [ ] Replace generic mixed-unit funnel with explicit URL acquisition, identity
  grouping, temporal classification and readiness views. Compact priority
  findings, current population, observation currency, future programming and
  delivery; detailed property/reference/ResourceList views on demand.
- [ ] Coordinate Current Health, Trends, Journal and Baselines through one
  measurement layer. Tooltips carry definitions; show material evidence gaps
  but avoid clutter. Drill down to exact affected records, not a general list
  or arbitrary examples. Validate keyboard/accessibility, compact desktop and
  smaller viewports with actual rendered browser output.
- [ ] Later aggregate portfolio into distinct Operations (running/failed/overdue),
  Health (quality/coverage/urgency/trends) and Transition (migration qualification)
  views. Share filters and evidence, retain separate backend qualification.
  Use compatible denominators and distinguish website counts, affected resource
  counts and open root findings. Preserve Console review and scoped diagnostics;
  remove duplicate metric interpretation only after parity verification.

### Real-world acceptance scenarios (supplied staging observations, not synchronized live measurements)

| Case | Evidence at review | Required interpretation |
| --- | --- | --- |
| Danse Danse | Annual season release; normal declining horizon; prior 14 active EN/FR representations = 7 identities | No unsupported warning solely from renewal decline; joining languages is not Event loss. |
| Place des Arts #114 | 975 saved webpages/identities; 190 current resolved, 153 meet requirements, 37 lack usable Location; 785 temporally unresolved; latest collection failed | Independent discovery, lifecycle and required-data findings; distinguish archive from Dates; preserve exclusions/holds and existing reviewed identity rules. Do not conflate with isolated QA #588. |
| Tourisme Maskinongé #418 | 98 saved, 37 current resolved / 37 ready, 61 unresolved; transition #137 Nov 23 fresh fetch 0/18 on both backends; operator reports ~2 months of Cloudflare blocking and publisher requires API | No positive overall Health based on saved readiness; distinguish inaccessible calendar and unverified known Events, unknown number of missing Events; proximity-based known exposure; no parity or recovery inferred. |
| CCAT #135 | 98 webpages / 97 identities, 0 current resolved, 97 unresolved; 0/56 active webpages publishable; 194 selected Statements predate Source changes, 16 extraction problems, same-language ownership conflict; historical #82 Condenser 0/21 redirect_to_listing despite HTTP 200, Wringer 21/21; #84 latest not inspected; operator confirms redesign and fewer than 20 live Events | Distinguish historical shadow discrepancy from serving failure; identify assessment blindness and structural discontinuity; smaller verified catalogue can be healthy; dynamic RL may help but redesigned DSL must be verified. Do not infer the causal relationship between all observations. |

### Regression checklist

- [ ] Annual programming decline vs failed observation; true empty off-season vs
  failed/partial/unknown capture; repeated successful unchanged observations.
- [ ] Calendar stale / Event fresh and calendar fresh / Event stale, both stale;
  blocked origin with last-good cache and 100% saved requirements; imminent vs
  distant Events and unknown Dates.
- [ ] HTTP 200 wrong destination; one normal historical redirect vs correlated
  redirects; shadow fails/serving succeeds; both fail; superseded historical
  check; no silent recovery on configuration change.
- [ ] Nonempty saved population with no current assessed identities; pending
  identity, bilingual join, current archive-expired page, past-only Dates without
  exclusion proof, normal purge and retained baseline/history.
- [ ] Source revision reduces RL output to zero, then corrected revision two
  hours later discovers 100 additional URLs; preserve short-lived interruption,
  actual execution revision, distinct URL delta, pending downstream effects,
  verified recovery vs apparent improvement; retries do not double-count.
- [ ] Stale configuration versus stale source content; missing daily observation,
  out-of-order receipt, duplicate snapshot, incompatible definition/revision,
  failure of snapshot collector; no fabricated zero or stale certification.
- [ ] SHACL failure with successful import, stale callback, different export
  cohort, unavailable delivery; scoped website/Event evidence and read-only GET.
- [ ] Baseline/receipt/snapshot retention and performance at realistic site sizes;
  focused Rails plus full guarded runner, relevant JS/assets and browser QA.
  Actual PdA/CCAT/Maskinongé source and delivery acceptance requires separate
  authorization and applicable evidence. Never report synthetic tests as live
  certification.

### Implementation sequencing and status

Tranche 1 is H1 only: stabilize definitions and truthful interpretation before
building persistence or a new UI. Next H2 and H3 establish shared evidence and
baseline/journal; then H4 and H5 add Event-specific measures and longitudinal
collection, H6 consolidates delivery and recovery, and H7 delivers the UI and
later portfolio views. Capture reliable history early rather than wait for its
UI. Keep each tranche reviewable, with source-bound test results and explicit
remaining gaps; no release claim or automatic remediation.

### H1 first implementation checkpoint

Added an additive measurement contract for temporal assessment coverage and saved
requirements (explicit population, RDF identity units, numerator/denominator,
undefined ratio for zero denominator, partial scope, assessment time and evidence
basis). Existing lifecycle and publication semantics remain unchanged. Pending
identities are separate; current listed Events can still have unresolved time.
A missing unified observation time stays null. The existing discovery fingerprint
is named as such, not a complete Source revision identifier.

The summary now reports attention rather than inferring overall Health from saved
requirements; configuration changes remain actionable even without an extraction-age
target. The existing report and controller API fields remain additive.
This is a first slice of H1.2–H1.4; origin/transition adapters, exhaustive producer
inventory, full measurement catalogue and reason-level drill-down remain TODO.
Operator local validation of commit `84a5431378fea033ad431999b7cb5fc52a815747`: 90 tests / 507 assertions / 0 failures / 0 errors / 0 skips, 7.660274s. Focused line coverage 43.23%, branch 20.1%. Full regression still pending.

### H1 second implementation checkpoint — measurement catalogue and provenance

The registry now defines stable keys, population, unit, basis, evidence-source
categories and per-definition version. This is an additive report contract, not
snapshot persistence. Five count measures are available:

| Key | Numerator / denominator | Provenance and boundary |
| --- | --- | --- |
| events.temporal_resolution | temporally established / inspected identity-resolved Events | Saved Dates/lifecycle evidence; excludes pending identities; conservative policy unchanged |
| events.saved_requirements | meet requirements / inspected current identity-resolved Events | Existing publication contract; no live certification |
| discovery.configured_urls_acquired | acquired / eligible configured capture URLs | Website only; verified comparable capture receipt and source observation timestamp; stale retained separately, incompatible or unverified counts null; partial sample explicitly marked because eligibility depends on Dates evidence |
| extraction.outside_age_target | selected Statements missing or outside age target / selected Statements on inspected webpages | Existing schedule target; no target is not applicable, not zero; not origin freshness |
| extraction.predates_source_update | selected Statements extracted before Source.updated_at / selected Statements with both timestamps | Source timestamp proxy only; missing comparison timestamps separately counted; not actual executed revision history |

The existing five dimensions and legacy metrics remain intact; the canonical
measures reuse their calculations. Current configuration compatibility, receipt
references, observation currency and applicability are separate from measured
counts. Saved-value metrics do not invent a common source observation timestamp.
Receipt references are typed IDs, not copied payloads. A capture is not the
publisher's complete catalogue; a verified but stale capture remains historical
evidence even when the latest collection fails. The new metric does not imply
successful current observation. No schema changes or new persistent history yet.
Four added regression tests cover missing/incompatible/stale/partial capture
and independent extraction denominators. Operator local validation of commit `f92379cf13955f17885a49fc6e22b46907ff982b`: 94 tests / 523 assertions / 0 failures / 0 errors / 0 skips, 7.806276s; focused line coverage 43.26%, branch 20.46%. Full regression pending.
H1 remains open: full producer audit, observation and revision provenance across
both backends, and broader catalogue coverage still need work.

### H1/H2 boundary — producer audit and historical retrieval observations

The exact-head audit confirms:

| Producer | Disposition and qualification |
| --- | --- |
| DashboardMetricsController | Legacy API uses hardcoded Event class ID for several counts; publishability counts property labels and ok/updated statuses without selected-Statement or identity semantics, and returns zero for empty denominator. Archive horizon uses max archive_date. Do not reuse as canonical Event readiness or forward horizon. Preserve API until Console migration. |
| Statement.cache_refreshed / cache_changed | Retain processing activity; not origin freshness. Source.updated_at is only a revision proxy. |
| Distillator::FetchCache / FetchCacheStore / CacheHealthMaterializer | Retain latest attempt scrape_date separately from successful_refresh and preserved-last-good signals. Shared cache rows can result from multiple execution contexts; never infer serving-site outage from a native cache row alone. Further attribution audit required. |
| WringerEvidenceClient | HTTP fallback may fetch or force refresh; prohibited in ordinary saved Health. Read-only stored Wringer evidence adapter still needed. |
| TransitionRun / TransitionEvidence / TransitionFetchSummary | Reuse completed run-scoped recorded fresh-result counts and classified issues; distinguish selected sample from actual attempted requests. Exclude retired audits from current-check view. |
| TransitionFingerprint | Full digest includes pages, configuration and exclusions; use existing comparison for run scope compatibility, not as Source revision history. |
| Console MetricsInterpreter / DashboardBuilder | Preserve inventory renewal and scheduling information; retire independent pipeline health score only after canonical replacements validated. PipelineEvaluator rules remain to audit. |

Added a read-only Website-only transition observation adapter (no network or
write). It binds evidence to one completed run, preserves newer attempt status,
records typed receipt reference, timestamp, sample counts, classified issue
counts and run scope comparability. Old cached results or incomplete rows do not
certify fresh retrieval. The Event tab surfaces recorded fresh retrieval problems
when both result counts are available, with explicit historical context and
comparison link. This is NOT a current serving-backend failure assessment or a
change to migration qualification. Live ordinary origin observations, durable
incidents and recovery attribution remain H2 work. Operator local validation of
commit `cc0eacf8fc5fe185a0c4a34afb78c5790203b083`: 98 tests / 535 assertions /
0 failures / 0 errors / 0 skips, 8.107652s; focused line coverage 43.67%, branch
20.9%. Full regression pending. No schema change.

### H2 first slice — ordinary acquisition evidence without a new journal

`Statement.fetch_provenance` already preserves the saved value's primary document
and the latest extraction attempt (including failed attempts that retain saved
values). Reuse the persisted proof rather than infer origin activity from
`cache_refreshed`. New read-only adapter projects scalar JSON fields, counts
selected non-manual Statements and webpages with recorded primary evidence,
reported source timestamps, backend labels and failed extraction attempts.
Counts for Event webpages and configured ResourceLists are separate; a linked
ResourceList is attributed through its target and source-owner match. Timestamp
bounds describe retained reports, not independent proof of successful current
origin observation; latest failed extraction is not necessarily failed HTTP.
Dependencies, opaque fetches, static Sources and missing provenance remain
unqualified. No new fetches or per-request history.

`Monitoring::BlockedFetchRecorder` is already gated by the monitored refresh
context and uses upstream Wringer headers or native result metadata; it groups
403/challenge failures with first/last observations. Health reads the existing
unresolved `blocked_fetch` records, presents their count and distinct recorded
URLs, and links to Monitoring. It does not parse messages, resolve incidents,
assert that an old incident is a current serving-backend outage, or assume zero
issues proves health. Site attribution currently uses Monitoring's saved seedurl;
backend, source ownership over time and complete request lineage remain gaps.
The new observation is separate from the historical Transition adapter and from
verified ResourceList capture evidence. Full origin timestamp and backend
qualification, revision provenance and proximity exposure remain TODO.
Operator local validation of commit `9318347e623374f54d784c41d051fd8d22a89334`:
102 tests / 551 assertions / 0 failures / 0 errors / 0 skips, 8.566865s;
focused line coverage 44.04%, branch 21.26%. No migration or operational writes;
full regression and browser acceptance pending.

### H2 — separate local cache acceptance from publisher observation

Source audit at `9318347`: AlgorithmRunner's successful cached-fetch response
sets `source_fetched_at` from Distillator's `successful_refresh`. FetchCacheStore
sets that timestamp when it accepts a local cache body, including a Wringer
response whose underlying origin observation may be older. A local cache miss
(`usage=fetched`) likewise need not be a fresh publisher request. The existing
dynamic discovery checks use these fields; therefore their current operational
capture qualification does NOT independently establish publisher origin currency.
Audit this distinction before revising discovery qualification; this tranche
preserves existing import, fetch and migration decisions.

New provenance explicitly records timestamp basis (local Distillator cache
acceptance or API response receipt). Historical receipts without a basis remain
unknown. For accepted legacy bodies with matching recorded backend/body profile,
valid upstream HTTP 2xx and explicit chronological Wringer attempt/success
headers, retain the separate Wringer-reported successful origin timestamp.
Reject preserved failures, missing/invalid headers, mismatched profiles and
implausible ordering. This is reported historical evidence, not independent
publisher validation or proof of current serving accessibility. Native and
rendered local acceptance times are not silently promoted to origin observations.
Do not rewrite existing receipts or the compatibility timestamp field.

Health separately counts timestamp bases and eligible Wringer-reported upstream
success timestamps, including affected webpage count and timestamp bounds. No
new schema, scheduler or extra requests in that slice. Operator local validation
of commit `3823d934fe82ccefd444e28f60c63c722e859bb6`: broader selected suite
(Health, DSL runner, dynamic discovery, discovery snapshot and preprocessing),
207 tests / 1189 assertions / 0 failures / 0 errors / 0 skips, 14.463724s;
line coverage 54.75%, branch 31.21% for that selection. Full regression pending. Full origin observation contract and
recovery attribution remain open; do not certify discovery currency from this
change alone.

### H3 first slice — immutable initial observed baseline

Start collecting a trustworthy reference without waiting for all evidence gaps
to close. `HealthBaseline` stores one initial observed reference per Website
(unique database index and explicit Website lock), with capture interval,
configuration digest, versioned compact payload and read-only persisted model.
This is not `Distillator::MigrationBaseline`, a cutover authorization, a healthy
reference or a publisher inventory certification. It can describe impaired or
partial evidence. The strict saved assessment must succeed; the configuration
fingerprint and selected operational settings are checked before/after capture.
The interval is not an atomic historical reconstruction of mutable records.

The allowlisted payload retains count-based resource inventory, identity and
lifecycle populations, canonical measure values and versions, evidence states,
receipt references, ordinary acquisition observations, historical comparison
counts, Artsdata stage statuses and issue summaries. No raw publisher content,
Statement values, DSL, URL lists, full reports or webhook messages are stored.
Legacy configured-capture currency remains distinct from unverified publisher
origin currency. QA-copy delivery is not applicable. Existing initial references
are returned unchanged on repeated capture; structural/verified references and
daily summaries are separate future work. No scheduler, automatic capture,
new journal rows or operation log added. Explicit website deletion cascades;
Event cleanup does not delete the baseline.

Explicit invocation from a deliberately selected local QA environment:
```ruby
Health::BaselineCapture.call(website: Website.find(website_id))
```
Health GET only reads an existing reference (never creates one); Website JSON
includes its compact payload and the HTML shows a short baseline annotation.
Do not create baselines on staging/production without separate authorization.
Migration and matching schema definition included; schema dump regeneration,
rollback/forward verification and five focused tests require local execution.
Use a new disposable test DB through the guarded runner, e.g.
`bash script/run_local_tests.sh --db footlight_condenser_health_baseline_test --pgport 5433 --reset -- test/controllers/health_controller_test.rb test/services/health`.
The reset targets only that named test database; preserve existing QA evidence DBs.
H2 qualification gaps remain explicit; H3 journal projection is next.

### H3 initial baseline validation checkpoint

Operator local focused validation of `5b9e4004fd67f2750b85670b949d9299e0e5b84b`:
109 tests / 592 assertions / 1 failure / 0 errors / 0 skips, 8.551282s.
The failing immutability assertion attempted to replace the payload with an
empty hash, which fails the presence validation before ActiveRecord reaches
its read-only persistence guard. Use a nonempty changed payload instead and
verify the stored payload remains identical after the rejected write. No
production code or schema change is needed for this test correction. Rerun
completed on `1668f6d17f3a63c88c69d185c04198ebad7a1674`: 109 tests / 593 assertions / 0 failures / 0 errors / 0 skips, 8.589438s. Migration rollback/forward and full regression not yet verified.

### H3 second slice — retained operation journal projection

An explicit Website Health Journal tab and JSON perspective merge up to 50
(default, hard maximum 100) retained receipts, with bounded scalar queries per
producer. No new table, writes, requests or jobs. Discovery, refresh cycles,
lifecycle (including dry runs), transition (including historical audits),
Website saved diagnostics, rollout changes, consolidated Monitoring incidents,
Artsdata callback categories and initial baseline are distinct entry types.
Mutable receipts show latest recorded state at receipt updated_at; incidents
use last observation/resolution, immutable observations use recorded times.
These are not reconstructed exact operation completion times or an append-only
journal. Count fields are array entry counts from the recorded discovery receipt
(not unique live Events); missing fields remain null. Delivery entries indicate
recorded callback categories, not independent import success or inferred lineage.
Raw messages, Source DSL, URL lists, and full JSON documents are not projected.
No old records are deleted by this bounded view. Website/Event scope is preserved;
QA copies do not receive Artsdata callback entries. Monitoring and Messages use
existing seedurl/artifact attribution, with the known historical rename/reuse
limitation. No generic Source revision history yet: do not reconstruct edits
from updated_at. The next step is to audit persistent configuration revision
and operation boundary gaps, and design minimal significant-change persistence
plus daily snapshots. Five new focused tests pending local execution; no schema
change, full regression or browser qualification claimed.

### H3 journal validation checkpoint

Operator local focused validation of `cf0094a8114ff85263a751a99375f021595d01f0`:
114 tests / 616 assertions / 0 failures / 1 error / 0 skips, 8.500837s.
The Journal controller test exposed an ERB compilation error: output emitted
between Ruby's case expression and first when clause is syntactically invalid.
Use if/elsif branches for receipt navigation. The four service tests and other
focused tests did not report failures. No service behavior or schema change.
Operator rerun at `53b7ebb75a3632c883c31151262a29cfa26aad95`: 114 tests / 626 assertions / 0 failures / 0 errors / 0 skips, 8.684761s. Journal focused validation passed; full regression and browser acceptance remain pending.

### Journal table conventions

Use the existing harmonized sortable-header helper, cache-table / cache-table-compact,
operator filter bar, quick-filter strip, layout toggle and shared empty state.
Website scope is fixed. Filter by operation category, recorded state (including a
Needs attention shortcut for known adverse receipt states), and inclusive local
calendar dates. Callback receipts are still recorded observations, not a derived
success/failure verdict. Sort recorded time, operation or state in either direction;
apply predicates and order before bounded producer queries, then merge by the
same order and use a cursor across pages. Sort/filter changes reset the cursor;
normal/tight density is a URL parameter. Mutable receipts can move between pages
when operations update them; this is not a frozen historical snapshot. No schema
change. Operator focused validation of `40ab23c79e956466b7d464890eeb4379028ccac4`: 119 tests / 682 assertions / 0 failures / 0 errors / 0 skips, 9.037251s; line coverage 45.48%, branch 22.98% for the selected run. Visual density validation remains pending.

### H3 — recorded configuration attribution before adding revision storage

Audit: Source has no revision history or model audit callback. DslLibraryEntry
already records name/body revisions in DslLibraryVersion, including rename
rewrites; do not duplicate those bodies. DiscoveryConfiguration.digest includes
linked list owners, Source/Property and library configuration, reviewed list
values and policy; it is a broad input fingerprint, not an executed Source
revision ID. TransitionFingerprint includes saved page scope/exclusions as well
as configuration; EventLifecycle::Configuration hashes its own policy and Dates
dependencies. These fingerprint domains are distinct.

The existing journal now projects typed SHA-256 references from retained
receipts, and exposes the recorded discovery snapshot state and candidate
entry count (including zero versus absent), separately from acquired/created
and excluded entries. These are claims in retained receipts, not new verification
of snapshot validity or live origin. The shortened fingerprint links filter all
retained receipts within the same website and fingerprint domain, before limits;
existing date filters remain in force, category/state filters are cleared for
cross-operation correlation. The full digest remains in the JSON and tooltip.
Invalid references do not broaden the query. No comparison across fingerprint
kinds and no causal claim from coincident fingerprints. Missing digests remain
unattributed; no fabricated revision history. No schema or execution changes.
Operator focused validation of `d10f13fefcb3da84e8a8e247b85301662cba7b7c`: 121 tests / 695 assertions / 0 failures / 0 errors / 0 skips, 9.425532s; line coverage 45.56%, branch 23.18% for the selected run. Visual acceptance remains pending.

### H3 — actual evaluation program fingerprints

The runner already holds the expansion (steps, origins, library revisions and
body digests) after LibraryExpander succeeds and before DSL evaluation. Add
compact execution evidence at that boundary to an existing PageFetch observation.
No extra database read or expansion. Each record includes raw algorithm hash,
expanded steps hash, canonical library revision hash/count, runner contract,
requested render setting, optional supplied Source ID and evaluation timestamp.
No DSL or library body copied. Multiple evaluations on a shared observation
are retained up to 20, with explicit truncation; failed expansion creates no
execution claim. Existing saved/attempt provenance separation remains intact.
This identifies a program entering evaluation, not all inputs, property
formatting, completed execution or validated output. Prepared ResourceList
steps can already be expanded before reaching the runner; their fingerprint
therefore identifies that actual runner argument, not a reconstructed original
Source or library lineage. Some executions lack a Source ID or observation.
Do not compare these hashes to the broader discovery/transition fingerprints.
No schema change or Source edit hooks yet; Source configuration revision
history and explicit attribution of pre-expanded steps remain outstanding.
Operator broader validation at `e9cd219e948d5fdbac356cc6fae6c271159c3869`: 242 tests / 1383 assertions / 0 failures / 0 errors / 0 skips, 10.993593s; line coverage 54.71%, branch 31.81%. Selection included Health, DSL runner, Statement refresh helper and dynamic discovery. Full regression remains pending.

### Source experimentation and checkpoint policy (operator feedback)

Onboarding or repairing a website can involve roughly ten iterations across
twenty Sources. Hundreds of working saves are not hundreds of meaningful
operational changes. Treat working configuration, retained configuration
checkpoints and actual evaluation evidence as separate concepts.

Proposed implementation boundaries, to be refined before persistence:
- Ordinary working edits, manual Source tests and isolated QA experiments:
  no separate significant-change journal entry per save or per preview. Existing
  working state, trace and saved/attempt provenance retain their own semantics.
- Explicit accepted-configuration checkpoint: retain one compact reference for
  a coherent set of Sources, with timestamp, changed Source IDs, net difference
  from the last retained reference, and safe revision references as available.
  Initial accepted configuration may be a single onboarding checkpoint.
- Consequential ordinary discovery, extraction or publication: associate the
  actual configuration used; if it differs from the last retained operational
  reference, preserve the relevant boundary. Do not treat the act of queueing
  as proof of execution. Repeated runs under the same configuration reuse its
  reference. An intermediate version that affected actual operational data
  cannot be hidden by a later correction or by an experimental-mode label.
- Keep dry runs, previews, QA and serving operations distinguishable. Record
  significant diagnostic evidence as diagnostic, not as production impact.
  No new activation gate or change to existing serving/scheduling semantics.

Example: 200 working saves during new-site development may produce a single
initial accepted checkpoint if no consequential operation used intermediate
states. If a running site executes a broken configuration that yields zero
discovered candidates, then executes a corrected configuration two hours
later, retain both operation boundaries and their recorded outcomes. Do not
claim deletions, missing publisher Events or causation solely from the count.

Execution fingerprints introduced in `6dd3847b6acd0f02e9329486e3b75c574b6629c4`
are bounded metadata in existing provenance, not a retained archive of every
Source body or evaluation. A hash alone is not a reconstructable revision.
Checkpoint storage, safe replayable references, attribution of pre-expanded
steps, and criteria for consequential execution remain implementation TODOs.
Do not add generic Source-save journaling before resolving those boundaries.

### H3 — explicit owned-Source checkpoint persistence

Add an immutable HealthSourceCheckpoint receipt with one row per explicitly
retained changed state, not per edit. First scope is **owned Source settings**:
Source ID, property ID, language, selected/render/auto-review settings and
raw algorithm SHA-256 (same hash basis as ordinary runner argument). Do not
copy DSL bodies, labels, secrets, property contents or global library history.
The payload is a reference and net diff, not a restorable configuration or a
complete effective configuration fingerprint. Linked owners, property and
library dependencies, manual overrides, Website settings and execution
attribution remain separate. The digest omits ordinary update timestamps.
Website lock serializes captures; Source rows are read together under lock.
Repeated unchanged explicit captures reuse the latest receipt. A -> B -> A
retains all three if all three were checkpointed; unretained experiments that
return to A do not add receipts. Source deletion retains prior references.
Website deletion cascades. Model read-only guard is not a database-wide audit
or tamper protection. Journal integrates the checkpoint category, typed
configuration filter and scalar added/removed/changed Source counts.
Explicit invocation in an intentionally selected local QA environment:

```ruby
Health::SourceCheckpointCapture.call(website: Website.find(website_id))
```

No automatic saves, previews, scheduled operations, publisher access, or
new activation gate. Automatic consequential-operation boundaries, safe
replayable revisions and complete dependency attribution remain TODO; no
claim that a checkpoint was executed or approved for serving. Operator UI
for explicit capture is not yet provided. New migration and matching schema,
four tests passed in operator focused validation of `5bcb5b4b6f40c5e04757e841181a3409bc0c2f7c`: 128 tests / 744 assertions / 0 failures / 0 errors / 0 skips, 9.618729s; line coverage 46.90%, branch 24.0%. Full regression and migration rollback/forward verification remain pending.
Use separate disposable test DB `footlight_condenser_health_checkpoint_test`
with guarded runner --reset on initial setup only.

### H3 — prepared Source references in discovery receipts

Retain one compact versioned manifest in the existing DiscoverySnapshot after
preparing the configured Sources and before collecting documents. Include
ResourceList/owner/Source/Property identifiers, role, language, requested
render setting, raw algorithm and prepared steps (or fixed-class value) hashes,
preparation basis and runner contract. Hash the manifest canonically; keep it
inside the existing snapshot digest. No raw algorithm/library body, additional
expansion, Source re-read, journal row, callback or schema change. Older
snapshots without a manifest still deserialize under the same digest contract.
A preparation failure before the manifest is assembled remains unattributed;
a per-Source preparation error that is retained by the collector is explicitly
marked. Collection failures after preparation preserve the manifest when the
snapshot receipt is saved. Distinguish prepared inputs from actual evaluation,
per-page output status, successful import and current configuration. A library
edit can change the prepared-steps hash without changing the raw Source hash;
this is not an exact library revision ID or a complete effective configuration.
Linked ResourceList sources retain their owner IDs. The journal projects only
the count and shortened manifest fingerprint (full digest in JSON/tooltip),
not all entries. Diagnostics retain evidence within their existing receipts;
no new significant-change records for experimentation. The existing ordinary
coordinated refresh persists the snapshot; no new write-path or qualification
logic. Automatic checkpoint promotion and actual execution linkage for ordinary
Event extraction remain open. Two new tests plus assertions in existing
discovery tests require local validation. Run Health, dynamic discovery,
discovery snapshot and coordinated refresh regression before advancing.

### H3 prepared Source manifest validation checkpoint

Operator broader regression of `11c34237178cfeda72eb2a712adad600bb486631`: 214 tests / 1615 assertions /
1 failure / 0 errors / 0 skips, 21.434189s. The new library-edit fixture used
single-dollar delimiters rather than the required double-dollar library token.
Consequently LibraryExpander did not expand it and the numbered-discovery
snapshot step allowlist correctly rejected the unknown instruction. Correct
only the fixture token; retain the multi-document and POST restrictions and
all production behavior. The intended test must still exercise successful
expansion, a subsequent library edit, incomplete capture and retained original
manifest without checkpoints. Operator broader rerun at `ec65ba1df2d77a5d61a3459ca0ea3804abcd926f`: 214 tests / 1629 assertions / 0 failures / 0 errors / 0 skips, 20.786216s; line coverage 57.35%, branch 34.46%. Full regression remains pending.

### H5 — schedule-dependent monitoring eligibility (operator decision)

No schedule means inactive for routine operational Health and deterioration
monitoring. Do not penalize deliberately suspended/new-development websites
for old Dates, stale Statements, absence of refreshes or gaps in longitudinal
history. Retain their last baseline, receipts, open incident history and
explicit saved-data assessment; inactivity is neither failure nor recovery.
Existing queued work and its real outcomes remain recorded. No change to
scheduler execution or publication authorization follows from Health status.

Audit at `ec65ba1df2d77a5d61a3459ca0ea3804abcd926f`: `Website#refresh_scheduled?` excludes QA copies and
requires a positive interval, scheduled time and last_refresh. An intentionally
absent schedule differs from a partially configured schedule (e.g. interval
and time but missing last_refresh); the latter warrants configuration-readiness
attention, not fabricated overdue history. `ExportGraphToDatabus.check_schedule`
uses elapsed calendar-day boundaries and the UTC scheduled time comparison;
`Distillator::RefreshCycle.schedule!` advances last_refresh before queueing.
Thus last_refresh is a scheduling marker, not proof of successful refresh,
export, import or publisher observation. Match the existing scheduler's due
semantics before adding longitudinal measurements. A daily observation of an
active site remains independent of refresh success so missed work is visible.
Inactive days are not zero-valued metrics or failed observations. Preserve
activation/deactivation and cadence boundaries for historical interpretation;
do not reconstruct past schedules from today's configuration. Active-site
monitoring eligibility and the schedule-aware snapshot policy remain code TODOs.

The proposed read-only adjacent discovery receipt comparison is still pending;
no comparison implementation or schema change in this documentation checkpoint.

### H5/H6 — proposed independent refresh and export suspension

Operator design discussion: a website may need ongoing scheduled discovery and
extraction while delivery to Artsdata is intentionally paused. Do not classify
that site as inactive for acquisition or extraction. Prefer two independent
controls (existing refresh schedule and a proposed export suspension policy)
over an additional mutually exclusive lifecycle state. Derive operator-facing
labels such as Inactive (unscheduled), Maintenance / Exports suspended
(scheduled, suspended), and Operational (scheduled, exports enabled). No new
obligation to schedule QA copies; their existing publication ban remains.
Preserve current behavior for existing sites by default. Unscheduled currently
means no automatic refresh/export chain, not an established prohibition on
all manual exports; audit manual entry points separately before defining
that combination. Incomplete schedules remain a configuration-readiness issue.

Scheduled sites with suspended exports retain routine Health observations,
local data and publication-readiness assessments. Artsdata delivery is
intentionally suspended, not failed, healthy, or required for that interval.
Retain prior delivery evidence and explicitly identify its age and suspension;
pausing exports does not retract previously delivered RDF from downstream
consumers. Record activation/suspension/resumption boundaries. Resumption
should require normal successful refresh and export authorization rather than
blindly sending a stale or partially refreshed graph. Do not change cadence,
serving backend mode, lifecycle policy or Source selection as a side effect.

Audit at `a4b35c13e3df23e416308d0d8c1879875d5ca918`: RefreshCycle.reconcile! queues ExportToArtsdataJob after
all refresh tasks succeed; claim_export! changes ready to exporting, and a
successful job sets exported/completed_at. ready is currently an OPEN state,
so merely skipping job enqueue would block the next scheduled cycle. A
future implementation must support a terminal refresh-complete/export-skipped
outcome, distinguish refresh completion from actual delivery, and avoid
reclassifying an intentional skip as failure or leaving a cycle open. Guard
publication at execution as well as scheduling (including existing pending
jobs and manual/direct export paths); define the treatment of an export
already in flight, the authorization for any override, and concurrent
suspension/resumption. Do not claim cancellation of an external submission
already made. Verify scheduler progression, delivery suppression, old receipts,
QA isolation, and resumption with focused and broader integration tests.

This is a proposal recorded for design review, not a new serving control,
migration or activation gate. Implement separately from read-only Health
history unless explicitly authorized. Discovery comparison remains pending.

### Export suspension — operator visibility and safety requirements

The suspension/resumption control belongs in the existing Website Danger zone,
not alongside routine schedule settings. Require an explicit state-changing
confirmation with the consequences clearly stated; do not toggle publication
through an incidental settings save. Explain that scheduled refreshes continue
(if configured), that no new data will be sent to Artsdata while suspended,
and that previously delivered RDF is not withdrawn. A suspension reason and
recorded time should be retained with the operational boundary. Resumption is
also explicit and subject to the normal refresh/export safeguards above.

The control may be inside the collapsed Danger zone, but the active suspension
status must never be hidden there. Show a persistent, conspicuous text status
**Artsdata exports suspended — no new data sent to Artsdata** near the Website
header and in Website Health, including the Artsdata perspective. Expose the
same state in portfolio/list views with filtering; use text and icon, not color
alone. Show last recorded delivery evidence and its timestamp separately when
available; an earlier successful delivery is not current delivery. Do not
claim an independently verified downstream graph or cancellation of an export
already in flight. Keep local refresh Health separate, so intentional suspension
is unmistakable without manufacturing delivery failures or concealing real
acquisition/extraction failures. Historical receipts stay inspectable.

Use the established website-danger-zone and harmonized table conventions.
Acceptance must verify persistent visibility with the Danger zone collapsed,
correct suspended versus failed versus unknown delivery semantics, confirmation,
queued-job protection, and accessible text labels. This remains a design
requirement for the separate export-suspension implementation; no runtime or
schema changes in this documentation checkpoint.

### Export suspension — Artsdata Health zone acceptance

Use one shared publication-policy interpretation across Website overview,
portfolio, Artsdata Health, assessment JSON, baseline and future daily
snapshots. Keep publication policy (enabled/suspended/QA prohibited) separate
from delivery obligation, current delivery evidence, and historical attempt
outcomes. The prominent Artsdata Health headline for a suspended site must
say **Exports suspended — Artsdata is not receiving new exports**. Do not
show a green overall delivery headline based on the last successful attempt,
or a failed/missing delivery alert merely because no new export is expected.
Suspension is an explicit operational restriction, not a fourth outcome of
SHACL validation. Keep local publication readiness and acquisition/extraction
findings visible and unchanged.

In the Artsdata validation perspective, show suspension start/reason, last
recorded export/registration and reported import success when known (with
separate timestamps and correct evidence scope), and explain that downstream
content may age and existing RDF has not been withdrawn. Current dataset
validation/import/post-import stages are not expected while suspended; do not
invent stage results. Retain the latest recorded attempt under a clearly
labelled historical-evidence heading, with its original pass/fail/unverified
results, DataID, timestamps, lineage caveats and message links. Prefer collapsed
historical detail when suspension is active. Do not relabel the old stage
results as suspended or overwrite earlier failures. Already in-flight delivery
and late callbacks remain attributable to their original attempts; distinguish
an intentional skip from a real failed attempt. No-attempt history remains
unknown, not zero or failed. On resumption show delivery awaiting fresh evidence
until the normal submission and callback chain establishes the new outcomes;
resumption itself does not certify delivery.

Audit at `29267ee9937f152b652ef015d37d34509bb1a589`: Health::ArtsdataExportEvidence currently projects the most
recent dataset registration and its bounded callback stages; its status
summarizes that attempt, not publication policy. The Artsdata partial currently
colors its registration and stage panels using that historical attempt status.
Add policy and current obligation independently, rather than changing the
meaning of those historical statuses. Health::Assessment operational findings,
reliability and confidence, BaselinePayload delivery projection, Journal cycle
outcomes, and future longitudinal denominators must use the same distinction.
Do not count suspended intervals as delivery failures or successes; preserve
real failed attempts and mark suspension/resumption boundaries. Acceptance:
suspended with prior passing attempt, prior failed attempt, no registration,
in-flight/late callback, local extraction failure while suspended, and resumed
without/with new delivery evidence. Test prominent status and retained historical
stage semantics in HTML and JSON. No runtime or schema change here; include
these requirements in the separate export-suspension PR.

### H3 — read-only adjacent discovery comparison

An explicit Journal drill-down compares the selected ordinary ResourceList
refresh receipt to the immediately preceding retained receipt by creation ID,
not last successful capture, current webpage inventory, diagnostic or QA run
from another website. Validate existing snapshot digests; compare candidate
membership as distinct (language, discovered URL) pairs only for complete or
complete-empty captures with the same recorded list IDs, owners and languages.
Observed differences: counts, net, newly/no longer observed, retained pairs
and changed proposed identities. No claims of publisher deletions, cancellations,
actual RDF identity reassignment, or causality. Capture counts remain separate
from comparable membership. Incomplete, unavailable, oversized, incompatible
or malformed evidence yields explicit unverified comparison, not zero delta.
Compare valid prepared Source manifests by list/owner/role independently of
capture success; report changed field names, Source IDs and counts without
copying programs, URLs or manifest payloads. No extra fetching, write, new
schema or automatic journal calculation. Bounded two receipt loads only on
explicit drill-down; normal Journal retains scalar projection. Tight density
and filters preserved. Older snapshots without manifests may support membership
comparison but not prepared Source comparison. Same list scope does not prove
unchanged publisher documents or identical traversal configuration. Full causal
replay, durable significant-change summaries and ordinary Event attribution
remain pending. Operator focused validation at `47cde1e5194a0f579fce2e4c6175130bd38483d9`: 137 tests / 789 assertions / 0 failures / 0 errors / 0 skips, 9.705545s; line coverage 46.66%, branch 23.91%. Export suspension is
separate proposed operational PR; no publication changes in this tranche.

### H5 — canonical schedule observation and monitoring eligibility

Read-only Health::ScheduleObservation version 1 classifies current settings as
active, inactive (absent/zero interval), QA, or configuration_incomplete. Use
Website#refresh_scheduled? for active eligibility, not monitorable or rollout
mode. Active sites retain the existing 25% age grace; inactive/QA/incomplete
sites have no schedule-based freshness target. Missing prerequisites produce
a configuration warning, not a missed refresh. Mirror existing scheduler's
elapsed local day-boundary and UTC HHMM predicate without modifying scheduling;
DST elapsed-seconds semantics are deliberately preserved, not redesigned.
Due is a predicate, not a missed-job finding or proof of completed work.
Future markers yield unknown due. last_refresh remains a scheduling marker;
existing overdue age proxy is separate from due. Current settings are not a
historical reconstruction. No query for refresh receipts in this adapter;
existing operation evidence remains separate and on-demand findings remain
visible even on inactive sites. Add schedule evidence to assessment JSON,
future initial baseline payloads and a compact status on Website overview and
all Website Health perspectives. No new automatic snapshot work or scheduler
changes yet. Automatic delivery obligation reflects only the existing scheduled
chain; independent export suspension and manual export policy remain separate
PR work. Seven new tests pending local validation; no migration needed.
Next: daily observation persistence with active eligibility, explicit inactive
gaps, bounded computation, and idempotent capture; no backdated measurements.

### High-level development review — checkpoint `60e398b6682cf6ec97fe39b0429d32cfea2dd6d8`

Operator focused validation: 144 tests / 823 assertions / 0 failures /
0 errors / 0 skips, 9.979271s; line coverage 46.72%, branch 24.28%.
Previous broader selections: 214/1629 discovery and 242/1383 shared DSL /
Statement regressions passed at their respective earlier checkpoints.
Last full-suite pass: `0168a0f`, 3571 tests / 22838 assertions / 0 failures /
0 errors / 1 skip, 71 commits before this reviewed head. Current head's
reported GitHub check-run list contains GitGuardian success only, not a
verified full Rails run. PR #67 is draft, 89 commits, 52 changed files,
4159 additions and 47 deletions relative to its reported base. Includes
two new tables and additive shared DSL/discovery provenance, so no longer
just a read-only UI PR. PR #66 is also draft; its head `b22373e` has two
commits not in #67, reported compare diff limited to WebsitesController
tests. Integrate and verify the parent before claiming stacked acceptance.
No merge, deployment or database mutation in this review.

#### Capability status (not release qualification)

| Area | Status |
| --- | --- |
| H0 scope / type-specific current UI | Implemented, focused green; rendered and real-site acceptance partial |
| H1 measurement definitions / summary | Five versioned measures, partial canonicalization; producer/Console and per-measure scope audit open |
| H2 acquisition/transition observation | Implemented selected adapters; live origin, current serving attribution and recovery still unverified |
| H3 baseline / Journal / configuration | Initial baseline, explicit Source checkpoints, bounded receipt projection, prepared/actual evaluation hashes and adjacent discovery comparisons implemented and tested in slices; operator capture UX, durable significant changes, complete execution lineage and retention open |
| H4 temporal status / urgency | Identity/retention separation and temporal resolution implemented; forward occurrence horizon, proximity/exposure and reference impact open |
| H5 history | Schedule eligibility implemented and focused green; no daily snapshot model, collection, trend or anomaly code |
| H6 delivery | Latest-attempt projection implemented; callback/graph lineage, recovery and proposed independent export suspension open |
| H7 portfolio | Current Website type tabs and Journal implemented; compact prioritized active portfolio and trend presentation open |

#### Recenter on the operator decision, not a general-purpose telemetry system

Keep independent applicability, observation, confidence and action priority.
The operator's primary path: active/inactive obligation -> major current
operational blockage -> affected current Event population -> urgency -> exact
diagnostic/action -> evidence-backed recovery. Counts and provenance are
support for that path, not competing dashboard headlines. Keep the existing
five dimensions as detail, not another scoring system. Prioritize compact
existing table conventions and exact denominators, and avoid creating more
generic configuration/diagnostic history infrastructure.

**P0 — acceptance and integration before new features.**
- Sync the current PR #66 changes preserving both sides, inspect the integration
  base, isolate unrelated heartbeat/test fixes if needed without losing them.
  Refresh PR scope/validation summary; keep draft. Run the guarded full suite
  on the resulting exact head and identify the skip. Verify actual forward
  migrations and rollback/forward/schema parity on a disposable DB, not merely
  schema-load tests. No staging/production writes.
- Browser and saved-evidence acceptance on Danse Danse, PdA, Maskinongé, CCAT,
  plus a normal active site and inactive/QA sites. Check actionable findings,
  count scopes, narrow/compact layout, sorting/filtering, empty/unavailable
  states, historic vs current delivery and identity/archival distinctions.
  Use existing captures; no live fetch or modification without authorization.

**P1 — measurement and performance consolidation before durable history.**
- `Measurement.count` uses global Event sample completeness for every measure,
  although configured URL acquisition can use full saved URL scope. Audit each
  producer's actual numerator, denominator and completeness independently.
  `HealthHelper#health_traffic_items` still interprets coverage/validity/
  freshness separately from the measurement states (e.g. verified 0/0
  acquisition or zero stale in a partial sample can render green). Ensure
  applicability, complete scope and interpretation are canonical before
  persisting trends. Align selected Statement filters and distinct affected
  populations; distinguish observation timestamps from configuration proxies.
  Retain explicit on-demand findings for inactive sites; future routine
  portfolio/alerts must filter obligations rather than rewrite history.
- `HealthController#show` evaluates the full routine assessment and loads
  diagnostic payloads before tab selection, even for an HTML Journal read.
  Bound/lazy-load per perspective, preserve documented JSON contract, and
  measure SQL counts, elapsed time and allocations on representative site
  sizes (especially PdA). No claim of measured bottleneck until profiled.
  Avoid introducing recurring full Statement scans per dashboard.
- Share compact snapshot projection with baseline payload rather than create
  a second definition catalogue. Existing baseline version 1 has additive
  fields; explicitly test backwards compatibility and retain metric-specific
  version/scope/reference/currency. Source checkpoints are hash references,
  not replayable programs or accepted serving configuration; retain current
  explicit service and receipt manifests, defer automatic promotion/full
  revision history until a demonstrated operator need. Do not add per-edit logs.
- Audit actual receipt retention and cleanup interactions before relying on
  their lifetime for longitudinal evidence. Baseline/checkpoint captures have
  explicit service entry points but no operator UI/collection workflow; add
  a minimal explicit capture workflow only if required for acceptance.

**P2 — minimum useful longitudinal and urgency slice after the gate.**
- Start with a small set of stable daily measures (saved Event population and
  temporal resolution, current saved readiness, configured discovery coverage,
  extraction age, actual operation and delivery evidence when available).
  One observation per eligible site/day, current real capture time, idempotent
  and no fictitious backfill. Preserve source/assessment time and comparable
  populations; unavailable/partial not zero. Schedule state, missed work,
  inactive gaps, reactivation and later publication suspension distinguishable.
  Reuse bounded existing receipts for intraday investigation; durable summary
  only for material gaps not covered by retention. Keep automatic collection
  separately testable before activating a scheduler. Prove useful trend
  display and footprint/cost on real data before adding extrema or learning.
- Add Event occurrence proximity/horizon and required-data exposure to
  prioritize intervention, not to learn arbitrary health scores. No automatic
  anomaly conclusions from normal catalogue turnover, no causality inferred
  from configuration coincidence, no daily snapshots for intentionally inactive
  sites. Complete one operator-facing vertical slice before expanding.
- Separate export suspension PR must own all authorization/cycle terminal/
  direct export/race/Health policy integration and acceptance. Do not add a
  half-working switch to #67. Defer Console/portfolio-wide unification,
  advanced replay, full lineage and statistical detection until useful current
  Health and minimum history are validated.

This checkpoint changes documentation and PR metadata only. Runtime fixes
and acceptance tests above are follow-up work, not claimed completed. Keep
the earlier detailed requirements and validation history for traceability.

### Consolidation tranche 1 — synchronized base and measurement semantics

PR #66 head b22373e13394e888651cd5302e3d6471f06483f4 had two parent-only
commits changing WebsitesController tests; the child already had identical
blob contents. Created merge dfe7a137c10f17e313b8604d693e86a5cf39142c with
unchanged child tree and both parents. Verified zero commits behind #66.
No merge of the PR itself or operational changes.

Acquisition measure v2 explicitly separates full saved URL lookup from the
bounded Event sample. Verified comparable capture and no applicable past
receipts allow complete acquisition scope even when Event identity scope is
partial. Applicable past receipts with incomplete sample conservatively keep
acquisition partial because Date contradictions can change eligibility.
Counts remain the existing assessed population (partial when guards sampled);
no change to actual historical exclusion, acquisition or identity policies.
Memoize expected/acquired URL queries per assessment. Coverage dimension uses
this same completeness flag. Existing other metric definitions unchanged.
Canonical TrafficSignals projection uses measurement states, completeness,
current currency for acquisition, findings and readiness. Zero denominator,
partial samples and stale captures do not create positive indicators. Actual
adverse findings remain visible; missing-list caution no longer masks danger.
View helper formats the shared states rather than computing them independently.
Older reports missing measures are conservatively neutral unless findings
support attention. Current extraction signal remains limited to extraction
age and Source-update proxy, not publisher currency. Two additional tests and
one changed contract test await validation. No schema changes.

### Consolidation tranche 1 — perspective-specific assessment loading

Select Health perspective before invoking assessment. HTML Journal and its
comparison drill-down now use existing receipt projections and cheap current
schedule observation only; no routine Event assessment, diagnostic payload
query or initial baseline payload fetch. Initial baseline remains a Journal
receipt and is visible in Condenser/Artsdata views. Artsdata HTML still uses
routine assessment for the existing inventory currency comparison but does not
load unused diagnostics. Condenser and Event detail retain diagnostics; JSON
retains its full existing assessment/diagnostic/baseline contract regardless
of perspective. Explicit run selection belongs to Condenser detail (HTML
Journal/Artsdata do not interpret run_id); Journal comparison is separately
website-scoped. Two controller regressions assert no calls to the omitted
services. This establishes avoided work by code path, not measured latency
improvement. Actual SQL/time/allocations and further Artsdata read optimization
remain acceptance work. No migration, scheduler, serving or delivery changes.
Focused validation pending for both consolidation commits, then full suite.

### Consolidation test correction

Operator run at `299250267c860adfc18a1f412e9957e9d9f78948`: 148 tests / 835 assertions / 1 failure /
0 errors / 0 skips, 10.235096s. The Journal legitimately invokes
HealthDiagnosticRun.for_scope(website) to project scalar receipt metadata
via pluck, so prohibiting that scope invocation was an incorrect test.
Retain the assertions against routine assessment and baseline payload lookup;
create a real diagnostic receipt and verify that it appears in the Journal,
that its result content is not rendered, and that actual diagnostic SELECT
projections omit result/options and wildcard columns across Journal and
comparison requests. The Artsdata test's no-scope expectation remains valid.
No production code or schema change. Focused rerun pending.

### Consolidation focused acceptance — green

Operator guarded Health controller/services run at `a15985d657944307f336800c760c4965bf935e99`:
148 tests / 850 assertions / 0 failures / 0 errors / 0 skips, 11.527241s.
Focused line coverage 47.05% (5671/12053), branch coverage 24.62%
(1713/6958). This validates the consolidated measurement and signal
contracts and the Journal's scalar diagnostic SQL projection, alongside
existing focused Health regressions. PR #66 head b22373e13394e888651cd5302e3d6471f06483f4
is the current #67 base and was incorporated by dfe7a13. Full integration
acceptance remains outstanding; the older 3571-test pass does not qualify
this head. Next run the complete guarded suite against the existing local
footlight_condenser_health_checkpoint_test database on PostgreSQL 5433,
without reset. Record any failures and skips, correct narrowly, and then
validate both Health migrations by actual rollback/forward and schema parity
in an isolated disposable database. Representative-site performance and
browser acceptance remain open. No feature expansion, runtime or schema
changes in this checkpoint.

### Consolidation integrated regression — green

Operator full guarded Rails suite at `218760c15498a671f70a3dc50d3e0a635c294c45`, existing disposable
footlight_condenser_health_checkpoint_test on local PostgreSQL 5433:
3646 tests / 23320 assertions / 0 failures / 0 errors / 1 skip,
145.746258s. Line coverage 91.61% (28381/30980), branch coverage
75.11% (13099/17440). Compared to the earlier full pass at 0168a0f:
+75 tests, +482 assertions, +0.13 and +0.47 percentage points respectively.
The skip count is unchanged but its identity has not been confirmed.
This supersedes the earlier full-suite qualification gap at the tested head.
Parent synchronization and focused Health validation are complete.
Next: actual Health migration rollback/forward and schema parity in a separate
explicitly disposable local database, then representative-site read-only
performance and browser acceptance. No schema or runtime changes in this
checkpoint; PR remains draft. Do not treat a schema-load test or the full
suite as migration execution evidence. No feature expansion yet.

### Consolidation migration acceptance — successful execution

At `afe3ddbb603a31bf8ce95dc8fb3bd7f1db8a3b59`, operator initialized the dedicated local
footlight_condenser_health_migration_test database on PostgreSQL 5433.
Baseline/checkpoint persistence: 9 runs, 55 assertions, zero failures,
errors or skips before and after actual migration execution. Both migrations
(20261209220000, 20261209223000) reverted to 20261207210000, migrated forward,
and produced identical pre/post Rails schema dumps. Both tables absent after
rollback and present after forward migration. Committed-schema byte equality
was not established by the disposable database script.

Separately, cui db:migrate successfully applied both migrations to the local
footlight_condenser_dansedanse_qa development database via Unix socket/5433.
Reviewed the operator's complete git diff of the resulting schema: local
pg_stat_statements extension placement versus Heroku heroku_ext, equivalent
array casts in three existing check constraints, historical checks table and
foreign key order, and Websites column/index declaration order. No difference
in either new Health table, index or foreign key declaration, nor any other
logical application-schema change shown. Preserve the committed Heroku schema;
restore local generated schema changes, not database contents. This review
is of the development dump, not an independently supplied disposable-schema
diff. Migration execution, round-trip parity and persistence gates passed;
exact cross-environment serialized schema equality is not claimed. No
production/staging migration authorized or performed by this work.

Next gate: read-only representative-site performance and browser acceptance
using the migrated QA database. No new feature development, scheduled jobs,
network acquisition or publication as part of acceptance.
