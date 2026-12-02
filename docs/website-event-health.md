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
are separately reported. With a configured schedule, the initial currency target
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
