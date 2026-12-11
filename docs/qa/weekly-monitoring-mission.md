# G9 — Persistent weekly monitoring reports

Branch feat/weekly-monitoring-mission-20261210 is based on PR67 c868864d, independently of native entity-linking writes. One additive table stores current-week successful saved observations by Toronto calendar day. Each day retains its latest successful capture; completed Monday–Sunday weeks are immutable through the model. No historical weeks are generated without an actual capture. Late/out-of-order captures cannot replace a newer capture time. Capture writes use a savepoint and unique week index.

Operations → Reports extends the existing ReportsController without replacing Source reports or tests. GET is read-only; explicit POST captures without email. Existing scheduled footlight:monitoring_digest persists a report before mailbox/delivery gates; capture failure is logged separately and does not change existing digest delivery behavior. footlight:monitoring_report captures synchronously without Redis or mail. Existing DailyDigest and WeeklyPulse delivery timestamps/retry semantics are preserved. Report observations distinguish saved open issues, eligible monitored portfolio receipts and maintenance not yet assessed; G10 is not implemented by this increment.

Migration20261211010000 succeeded only on a new disposable footlight_condenser_lifecycle_reports_test database, PG17/55449. The older task cluster PID lock could not be safely established as stale; its lock was not deleted. A new test database was instead initialized on the already controlled temporary PG cluster. Only that new DB overrides the read-only server default. Committed schema changes are restricted to the additive report table/version; no historical data directory or real baseline was altered.

Guarded checkpoint:

```
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55449 --db footlight_condenser_lifecycle_reports_test -- test/services/monitoring test/controllers/reports_controller_test.rb test/controllers/reports_weekly_controller_test.rb test/controllers/monitoring_controller_test.rb --seed 20261210
```

Observed **40 tests /292 assertions /zero failures/errors/skips**,3.421628 seconds, ../runtime/mission-reports-preservation.log. Existing Source report tests are unchanged and included. Tests cover Toronto/DST-adjacent week boundaries, current-week replacement, closed-week preservation, failed capture rollback/retry, disabled mailbox persistence, email failure persistence and existing daily/weekly delivery semantics. Initial nested time-helper use was corrected in the new test only. Intermediate runs before restoring the overlapping existing Source-report tests are not the preservation checkpoint.

Draft PR: https://github.com/culturecreates/footlight-condenser/pull/71. Follow-up source fingerprints and results are recorded in weekly-monitoring-evidence.json. The latest focused run passed 40 tests /292 assertions with zero failures/errors/skips in3.453094s. Actual synchronous footlight:monitoring_report exited0 and saved report108 in a new synthetic disposable runtime database. Running Puma + headless Chromium submitted the manual capture form, checked operational/maintenance separation and reloaded the persisted report. This is fixture-backed runtime acceptance, not a real PdA report census.

Migration down/up completed only on the disposable test database. Schema-only dumps were identical after removing pg_dump random restrict/unrestrict tokens; diff exited0. Down migration drops report history: do not apply it to retained report data without backup/recovery planning.

Missing calendar-day observations are explicitly unknown, not zero. Saved issues retain last-observed times and newest-first order. Completed historical weeks remain immutable through the capture/model path.

Remaining G9 gate: broad/final regression on final source. G10 maintenance and notification behavior remains separate and unimplemented. No live email, new provider, worker, publication, deployment or merge. G9 remains IN PROGRESS.

## Broad regression and navigation correction

Full guarded suite on440cdbb completed3753 tests/24420 assertions in272.199877s:1 failure,0 errors,1 existing DSL sentinel skip. The sole failure was the exact Operations navigation expectation missing the intended Reports link. Updated that list to include reports_path, retaining assertions for every existing link and preserving their order. Focused Options/Source Reports/weekly Reports/monitoring preservation suite then passed55 tests/367 assertions,0 failures/errors/skips,3.770369s. No full-green claim is made for the old source; final broad rerun follows final G10 source if implemented. Generated mutable test SQL diagnostics were compressed/preserved in /tmp and rotated to avoid disk exhaustion; authoritative test stdout remains unchanged.

## G10 current-reference maintenance checkpoint

Uses the identical read-only Health::PlaceQuality implementation as the native branch. Current-reference intersection drives priority; initial/historical/unknown debt remains separate from new threshold eligibility. Report capture/state advance atomically; optional census failure preserves operational reports without inferring resolution. Configurable count threshold defaults10. Monthly review requires currently referenced unresolved Places. Delivery defaults off and uses existing DailyDigest/MonitoringMailer, independent of operational delivery timestamps. Explicit committed delivery intent is visible on a second PostgreSQL connection before SMTP; failed delivery remains retryable, while interruption after intent requires review rather than blind resend. No real email sent.65/448 focused suite and32/193 boundary/preservation suite passed; overlap, do not add counts. Source hashes/commands/limitations in place-maintenance-evidence.json. Actual migration upgrade, full regression and running-UI report acceptance remain. Fixed monthly cadence and previous-capture deltas are documented limitations; no weekly historical observations are fabricated.
