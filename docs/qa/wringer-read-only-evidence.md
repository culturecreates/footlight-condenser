# Read-only Wringer evidence during migration

`Distillator::CachedDocumentResolver` resolves saved documents independently of the normal fetch pipeline. It never invokes Wringer HTTP, `/websites/wring`, FetchService, cache population or ordinary refresh jobs. Resolution order is:

1. QA-private Distillator entries, when the Website is a QA copy.
2. Shared Distillator entries, read-only.
3. Explicitly configured read-only Wringer evidence, while the migration fallback is enabled.

Each provider tries the existing normalized key followed by `Distillator::WringerUrlKey.legacy(url)` when distinct. This preserves compatibility with previously encoded characters such as `œ`; it does not invent host aliases, translated URLs or identity pairs. An existing Distillator record remains authoritative even if stale/failed/empty; a validation failure does not silently select another provider. QA-private evidence cannot be bypassed by shared evidence.

Documents retain actual status, successful observation and attempt times, original requested URL, stored cache URI, provider/record/database provenance, selected content and its SHA-256 fingerprint. Missing final-URL evidence remains explicitly unknown. Failed HTTP status is never relabeled 200. Historical classification still checks Dates, YAML publisher observations, freshness and existing identities; a cache hit alone never authorizes archival.

## Configure the separate reader

Add exported settings to the existing gitignored `.condenser.local` (or the server/worker environment):

```sh
export CONDENSER_WRINGER_EVIDENCE_ENABLED=true
export CONDENSER_WRINGER_EVIDENCE_DATABASE=footlight_wringer_staging_snapshot
export CONDENSER_WRINGER_EVIDENCE_HOST=/var/run/postgresql
export CONDENSER_WRINGER_EVIDENCE_PORT=5433
# Optional if the operating-system role is already appropriate:
# export CONDENSER_WRINGER_EVIDENCE_USER=your_local_read_only_role
```

Prefer a role granted only SELECT on the evidence table. The adapter additionally sets `default_transaction_read_only=on`, opens `BEGIN READ ONLY`, verifies the mode, applies query/lock/connect deadlines, and rolls back/closes every connection. Inherited PGHOSTADDR/service routing is rejected. Connection errors expose their class, not credentials or document contents.

These settings do not change `FOOTLIGHT_WRINGER_DB`: the existing Wringer application must keep its working database. Do not point the normal Wringer server at an immutable evidence baseline. There is no migration task or write-capable ActiveRecord connection registered for the evidence database.

Condenser and its isolated worker must receive the settings after an explicitly managed restart. Do not drain unrelated queues. To retire the fallback, set `CONDENSER_WRINGER_EVIDENCE_ENABLED=false` or remove its configuration. Distillator remains the first provider.

## Current PdA evidence finding and qualification boundary

The user reported 569 candidate documents in the local Wringer baseline: 568 primary-key matches and one legacy encoded-key match, all HTTP 200 and observed within 21 days. The provided local configuration is Condenser `footlight_condenser_dansedanse_qa`, Wringer working `footlight_wringer_staging_work`, immutable Wringer baseline `footlight_wringer_staging_snapshot`, PostgreSQL 5433; original Website 114 and QA copy 588.

Those databases are not reachable from the isolated executor. The finding is recorded as user-provided evidence, not a completed current-source 569-document extraction run. Resolver tests use disposable PostgreSQL fixtures, enforce read-only SQL even under a write-capable role, and feed actual Dates/marker extraction through the cached probe without HTTP or cache population. The independent dry-run/apply action and real PdA acceptance remain to be completed. Do not automatically archive the reported cohort.

## Saved-page dry-run on the local QA copy

After configuring the reader, use a new private output directory for each run:

```sh
EVENT_LIFECYCLE_WEBSITE_ID=588 \
EVENT_LIFECYCLE_OUTPUT=tmp/pda-saved-evidence-001 \
bin/condenser --db footlight_condenser_dansedanse_qa runner script/audit_saved_event_lifecycle.rb
```

This entry point requires an explicitly identified QA Website copy and enforces a read-only, repeatable-read Condenser transaction. It does not create journal records, archive Events, enqueue jobs, fetch, pair or publish. It streams private CSV/JSONL decisions and a summary with source/runtime/policy/implementation fingerprints; interrupted output is marked incomplete. Do not commit the private output.

By default it assesses every stored public Event URL on that copy. To reproduce the exact 569-candidate population, set `EVENT_LIFECYCLE_CANDIDATE_IDS` to a local JSON file containing the corresponding **QA copy Webpage IDs**. IDs must be distinct, positive and all belong to that Website's Event population; original Website IDs are not silently mapped. Unselected URLs are outside scope rather than reported as missing. Without a verified ResourceList capture, membership is explicitly unknown and no absence inference is made.

`EVENT_LIFECYCLE_AS_OF` may provide an explicit ISO-8601 frozen reference time. It must not precede an observation used by the assessment or be in the future. The default is now; the reader never substitutes lookup time for publisher-observation time. `excluded` in this dry-run means a proposed exclusion only (`applied=false`). Any hold or unavailable evidence makes the overall assessment `INCONCLUSIVE`; even `PASS_DRY_RUN_ONLY` does not qualify application or RDF parity.

The service-level regression tests exercise real cached DSL extraction and counterpart/reviewed-Date safeguards. The independent CLI integration starts real Rails subprocesses against guarded disposable fixtures: one checks exact output, permissions, provenance and unchanged records; another deliberately attempts SQL UPDATE and confirms PostgreSQL rejects it and the run is marked incomplete. This qualifies the entry point on those fixtures, not the real-PC 569-candidate population or application.

## Operator execution and recovery

The Website page's **Stored Event history** section shows policy/isolation/selected Dates DSL readiness. **Dry-run saved Events** journals proposed classifications; **Apply saved-evidence policy** is available only when confirmed-past handling is enabled. Both operate on stored Event pages without discovery, pairing, ordinary refresh or publication. Saving settings is separate from executing either action.

Each operation captures its initial URL/RDF population and Dates/policy/implementation configuration. It processes up to the YAML batch/time limit, commits archive changes and immutable decisions together, and schedules continuation after the configured delay. New pages are outside that run. Changed configuration stales it; changed page ownership holds that input. Holds/unavailable evidence do not prevent unrelated pages progressing. An active operation prevents a competing dry-run/apply; **Resume saved-page operation** recovers a queue/worker interruption using the same cursor and inputs. Duplicate deliveries are harmless. A stale/terminal run requires a new execution.

CSV and full private JSON reports are available from the same section. Dry-run exclusions are proposals, and completion with holds/unavailable evidence remains inconclusive. Application preserves RDF identities and Statements. Manual/already-archived records are not adopted; a fresh future observation can reopen only an intact journal-owned policy archive with its matching receipt. Changed archives go to review. These actions have disposable-fixture coverage; real PdA and scheduled maintenance qualification remain pending.

Scheduled refresh cycles now register independent maintenance and every delayed batch as completion-aware prerequisites. Pending/lost queue deliveries prevent export until recovered. A per-Event execution guard also checks positive saved evidence immediately before ordinary fetching, so asynchronous scheduling order cannot bypass historical protection. Failed or uncertain Dates do not ban otherwise eligible acquisition. Site-level readiness/recovery issues link back to the stored-page operation; they are not presented as confirmed Event errors.

This is not yet a release qualification: the actual local PdA population, full final-source regression and legacy coordinated/backlog receipt-based revival still require acceptance. The new operation's strict journal-owned reversal must not be assumed to cover older recovery implementations automatically.
