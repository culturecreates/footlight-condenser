# G9 — Persistent weekly monitoring reports

Branch feat/weekly-monitoring-mission-20261210 is based on PR67 c868864d, independently of native entity-linking writes. One additive table stores current-week successful saved observations by Toronto calendar day. Each day retains its latest successful capture; completed Monday–Sunday weeks are immutable through the model. No historical weeks are generated without an actual capture. Late/out-of-order captures cannot replace a newer capture time. Capture writes use a savepoint and unique week index.

Operations → Reports extends the existing ReportsController without replacing Source reports or tests. GET is read-only; explicit POST captures without email. Existing scheduled footlight:monitoring_digest persists a report before mailbox/delivery gates; capture failure is logged separately and does not change existing digest delivery behavior. footlight:monitoring_report captures synchronously without Redis or mail. Existing DailyDigest and WeeklyPulse delivery timestamps/retry semantics are preserved. Report observations distinguish saved open issues, eligible monitored portfolio receipts and maintenance not yet assessed; G10 is not implemented by this increment.

Migration20261211010000 succeeded only on a new disposable footlight_condenser_lifecycle_reports_test database, PG17/55449. The older task cluster PID lock could not be safely established as stale; its lock was not deleted. A new test database was instead initialized on the already controlled temporary PG cluster. Only that new DB overrides the read-only server default. Committed schema changes are restricted to the additive report table/version; no historical data directory or real baseline was altered.

Guarded checkpoint:

```
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55449 --db footlight_condenser_lifecycle_reports_test -- test/services/monitoring test/controllers/reports_controller_test.rb test/controllers/reports_weekly_controller_test.rb test/controllers/monitoring_controller_test.rb --seed 20261210
```

Observed **40 tests /292 assertions /zero failures/errors/skips**,3.421628 seconds, ../runtime/mission-reports-preservation.log. Existing Source report tests are unchanged and included. Tests cover Toronto/DST-adjacent week boundaries, current-week replacement, closed-week preservation, failed capture rollback/retry, disabled mailbox persistence, email failure persistence and existing daily/weekly delivery semantics. Initial nested time-helper use was corrected in the new test only. Intermediate runs before restoring the overlapping existing Source-report tests are not the preservation checkpoint.

Remaining G9 gates: actual synchronous task + Puma/browser persistence check; migration down/up and schema comparison; broad/final regression; draft PR. No live email, new provider, worker, publication, deployment or merge. G9 remains IN PROGRESS.
