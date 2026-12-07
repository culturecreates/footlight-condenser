# PdA historical lifecycle integration — 2026-12-06

**2026-12-07 update:** the new assignment supersedes the initialization steps below. Normal Event discovery may fetch; it must not be used as the initial saved-evidence-only acceptance operation. The separate historical action and YAML policy are under implementation. Save now only persists settings. Current source-pinned checks, approved policy decisions, remaining P0 work and the verified Actions policy blocker are in [the recovery ledger](pr63-recovery-ledger.md). The earlier validation-status section below records the original integration checkpoint, not the current test results.

## Scope and source
Integrates independent publisher-marker + Dates classification from PR #53 (head `4b0c4eca5f0be4e052ada1c7f715a731c2e93af8`) with archived Event retention, operator visibility, and refresh protections from PR #61 (head `82f883cc148f2175d28797c7a2a24f77896750fb`). Includes staging's already-integrated manual Rails CI files at `552e7902406af5c871c4572a56ec3f6daecee729`, plus the narrow Health link correction from PR #54 and complementary regression assertions from PR #58. It does not import experimental hierarchical CI machinery (#54), the closed source-pinned experiment (#57), or read-only DSL highlighting (#62).

This is an **unvalidated draft integration**, not authorization to merge, deploy, publish or run unchecked full-site traffic.

## Operator contract
- On the unscheduled Place des Arts QA copy: enable **Keep confirmed past events out of discovery**, leave automatic pairing OFF, Save; then press **Run Event discovery and pairing** (legacy combined label) once.
- Save only sets configuration. The button queues a coordinated discovery, which performs independent historical classification **before** ordinary Event extraction. Pairing remains optional.
- Historical checks require trusted publisher past marker and valid independent Dates evidence. Missing Dates, archival defaults and sitemap absence are not enough.
- A complete capture continues classification using the same snapshot in bounded jobs; once classification is complete, current/uncertain URLs may enter normal extraction.
- A completed run can queue a separate bounded backlog sweep for eligible pages not in the current ResourceList, independent of pairing.
- A normal scheduled refresh on the original site should apply the saved policy without another manual initialization. Do not activate on the original until the QA acceptance gate is met.
- Already archived Events and Statements remain available for direct historical inspection; routine Webpage, Statement and Resource operations skip past-horizon Event records. Reversible receipts are retained.

## Cache-only historical classification correction (2026-12-07)
- Coordinated historical candidate classification and the unlisted-Event backlog now use `ResourceLists::CachedEventDatesProbe`, not the live `EventDatesProbe`.
- The probe reads existing `Distillator::FetchCache` HTML (QA namespace first, then read-only shared cache), never calls the cache refresh/fetch service or persists cache entries.
- Missing/untrusted cached HTML, unsupported network-capable DSL steps, or malformed Dates fail closed to an unavailable/held classification. Unverified Events are retained.
- An Event Dates Source must be checked for local-document DSL compatibility. Trusted `ruby=` transformations are supported; this is **not** a security sandbox for arbitrary operator-authored Ruby.
- Ordinary ResourceList discovery still performs a fresh inventory capture, and normal Event extraction may fetch pages after classification. Cache-only applies to **historical classification**, not to all workflow phases.
- Verify source #10832 and cache coverage on QA Website #587 before a run. No fallback to Wringer or remote publisher is allowed for missing historical evidence.
- Regression: `bash script/run_local_tests.sh -- test/services/resource_lists/cached_event_dates_probe_test.rb test/services/resource_lists/historical_backlog_sweep_test.rb test/services/resource_lists/coordinated_refresh_test.rb`.
- Run the full suite after this change. The previous full-suite result qualified commit 23a71ca1 only.

## Required checks before acceptance
1. Validate merge syntax and focused tests:
   `bash script/run_local_tests.sh -- test/services/resource_lists/coordinated_refresh_test.rb test/services/resource_lists/event_dates_probe_test.rb test/services/resource_lists/historical_exclusion_test.rb test/services/resource_lists/historical_backlog_sweep_test.rb test/jobs/historical_backlog_sweep_job_test.rb test/jobs/refresh_webpage_job_archive_test.rb test/controllers/coordinated_resource_list_refresh_test.rb test/controllers/health_controller_test.rb test/controllers/webpages_controller_test.rb test/controllers/statements_controller_test.rb test/controllers/resources_controller_test.rb`
2. Run the full authoritative Rails suite and build/JS checks. Preserve skipped tests, errors and artifacts. Do not assume prior green source revisions qualify this SHA.
3. In a clean PdA QA copy, demonstrate **Save → one Start → bounded independent classification**, with pairing disabled. Verify positive receipts, archived dates, unknown holds, no full extraction of already positively confirmed past pages, and no re-fetch of unchanged XML on continuation.
4. Check that a source denial/429/403 or 503 Retry-After fails safely; inspect active executor/worker context, request pacing and workload before live probing.
5. Verify ordinary refresh uses the same exclusion policy, without requiring pairing; test safe recurrence/receipt retry and retained RDF identity/reviewed Statements.
6. Verify the archived-only operator views, normal views, direct forensic links and routine no-refresh guards, including other resource classes and JSON compatibility.
7. Reconcile PdA inventory counts and any RDF/export deltas independently. No automatic deletion or publication.
8. Do not collapse unrelated PR #62 into this integration. PR #54/#58 overlap was intentionally resolved using the narrower Health behaviour and the additional overview/detail test.

## Validation status
- Completed: source-level 3-way inspection of the five overlapping PR #53/#61 paths, patch-context verification and Git blob merge construction.
- Not completed: local Rails execution, production-like Sidekiq/DB isolation, real PdA acceptance, full-suite CI and RDF comparison. These are explicit merge gates.
