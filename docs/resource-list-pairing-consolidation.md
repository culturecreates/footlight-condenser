# ResourceList discovery and bilingual pairing consolidation

This is the current integration guide for
`integration/resource-list-discovery-pairing`, based on
`harden-dsl-reliability` at `ebf100a85ac6fb33e52f954f038ce096accb384b`.
The integration is a QA/review candidate, not production authorization.
No deployed website, migration evidence, Source, Statement or schedule was
changed while consolidating the code.

## Current ordinary workflow: DSL order, keys and reviewed import

The [current write-path contract](coordinated-resource-list-refresh.md) is the
operator reference. Existing DSL alone defines links and order. Ordinary lists
need no collection-plan JSON; only additional traversal requires configuration.
The existing natural/keyed reconciliation and review journal now feed the same
identity-safe importer. Missing counterparts, ordering disruptions, Date issues
and RDF conflicts remain visible there. Reviewed Statements and established Event
identities remain authoritative through reversible language changes.

The dated sections below record earlier milestones and test evidence; their
mandatory-plan and diagnostic-only boundaries are superseded by this contract.

## November 30 completion: opt-in ordinary refresh and import

[The current write-path contract](coordinated-resource-list-refresh.md) supersedes
the earlier diagnostic-only delivery boundary below. Complete configured traversal
can now feed atomic URL/URI publication and identity-preserving Event import, with
resumable independent Dates checking. Date problems remain in discovery for review;
only explicit past-event status supports temporary suppression. Place des Arts has
a tested bilingual sitemap/Source recipe. No operator database or deployed site
was changed. New migrations and explicit site configuration are required.

## November 30 implementation — collector to independent bilingual verification

The latest follow-up reviews `a50d979` and connects the existing fetch/DSL,
pagination proof, pairing comparison and independent Dates verifier through one
immutable `DiscoverySnapshot`. See [the current contract and delivery TODOs](dynamic-resource-list-discovery.md).
The new opt-in ResourceList test traverses configured numbered HTML pages rather
than requiring a separately maintained Webpage record for each pagination page.
Linked ResourceList owners are included, duplicate sightings retain provenance,
and valid empty terminal pages are supported. Current bilingual snapshots can
be date-verified before Event creation. This remains a diagnostic path; normal
refresh/import, migration gates and export contracts are unchanged.

Also fixed the new report poller: it was absent from the application bundle,
and its HTML report URL replacement produced a literal `$1`. Live preview now
requires matching extraction configuration rather than labeling an old report
current after Source/library/ResourceList edits.
Eager-loading also revealed the existing `NumberedPageURL` acronym mismatch;
a single-file inflection preserves that public name without changing Url/Uri
names elsewhere. New diagnostic jobs hold a process-death-sensitive PostgreSQL
execution lock. The existing reconciliation sweep detects interrupted guarded
runs without declaring a slow live worker dead or overwriting failure later.

Current verification (Ruby 3.4.12 / Rails 8.0.2 / a new isolated PostgreSQL 17
database, non-superuser application role):

- Focused collector/controller/job/recovery checks: **144 tests / 1,136 assertions,
  zero failures/errors/skips**, including a real second PostgreSQL session holding
  the live-worker lock.
- Final full Rails suite: **3,038 tests / 19,392 assertions, zero failures/errors,
  one existing ticket-extraction sentinel skip**.
- **42 JavaScript tests**, `rails zeitwerk:check`, `yarn build` and `git diff --check`
  pass. No schema migration or test guard was changed.

The full command used `bundle exec ruby script/support/run_local_tests.rb`;
focused paths were `test/jobs/resource_list_group_test_job_test.rb`,
`test/jobs/distillator/transition_batch_reconcile_job_test.rb`,
`test/controllers/websites_controller_test.rb` and
`test/services/resource_lists/dynamic_discovery_test.rb`.
These are executed local results, not CI/browser/live-site acceptance.
The November 29 totals below remain historical.

## Follow-up reliability review — November 29, 2026

Reviewed the changes from initial integration `81a959f` through `6f2d1ad`:
original-order capture, saved date provenance, independent Dates diagnostics,
Strict evidence and background ResourceList group tests. These additions remain
on PR #29; the initial verification results below describe the earlier tree.

Corrected in the follow-up review:

- **Import authorization:** a verified diagnostic ID could still unlock the
  legacy importer. Strict Event import now refuses that bypass. Fast imports
  and non-Event list behavior retain their existing contracts. No separate
  manifest admission/creation path is implemented or authorized here.
- **Date evidence:** invalid clocks could pass date-only validation and duplicate
  performances were silently collapsed. Full ISO validation and complete date
  multisets now apply to diagnostics without rewriting saved Event values.
- **Execution consistency:** `DiagnosticExtraction` is shared by group, targeted
  date and Strict checks; it pins expanded instructions, refuses library-hidden
  POST/manual Dates and honors the normal page-wide rendered-fetch requirement.
- **Evidence currency:** reuse the existing extraction configuration/library
  fingerprint, include list validity/identity state, recheck before recording,
  expire the currentness display and preserve append-only history.
- **Background diagnostics:** atomic run claiming and serialized enqueue
  selection prevent duplicate delivery from repeating extraction. Failure
  evidence redacts renderer credentials and tolerates deleted QA sites.
- **Consistency:** canonical DiscoveryClass resolution replaces an unselected
  stale-class shortcut in refresh dispatch; observation overflow is unavailable
  instead of silently truncated; denied browser storage cannot interrupt the UI.
- **Tests:** update retired live-preview UI assertions and correct the French
  ResourceList fixture language; retain importer language/class mismatch checks.

Five new regression failures were reproduced before correcting the evidence/import
issues. The existing focused baseline passed 601 tests / 2,893 assertions and did
not cover those gaps. The corrected focused suite passes 618 tests / 2,951 assertions
and all 35 JavaScript tests. A further transition/UI regression run passes
205 tests / 1,607 assertions. Final full verification passes **2,999 Rails tests,
19,161 assertions, zero failures/errors, one existing ticket-extraction sentinel
skip**, all **35 JavaScript tests**, `yarn build` and `git diff --check`.
The first full run exposed two retired-preview assertions and the incorrectly
English-labeled French list fixture; both were corrected and the full suite rerun.

Executed against a new isolated PostgreSQL 17 database with the same guarded
Ruby entrypoint and non-superuser application role described below. Focused
commands used `test/services/resource_lists`, the stored audit and live preflight
integration files, the new diagnostic/Strict job tests, importer/controller tests
and `test/services/distillator/transition_check_runner_test.rb`; the final run
used `bundle exec ruby script/support/run_local_tests.rb` without a test filter.
These are local results; no browser/live-site acceptance or CI pass is implied.

Remaining release gaps include the dynamic collector/complete coherent inventory,
identity-safe transactional import/repair, live-site acceptance and recovery of
diagnostic jobs interrupted by worker termination. Atomic claiming prevents duplicate
work but is not a cancellation/watchdog mechanism. No migration gate, serving mode,
Artsdata export contract or deployed data was changed by the review.

## Included revisions

| Work | Source head | Scope |
| --- | --- | --- |
| #22 / #23 | Base `ebf100a` | Fresh Wringer issue severity and guarded local tests |
| #25 | `4390052de3f01fb491d378b8c1325ba06ac10b88` | Active test DB validation, sentinel precedence and PGHOSTADDR protection |
| #15 | `bc5a35027c30bceefafae15be097c95bebd5ead5` | Bounded capture diagnostics, evidence validators and saved existing-DSL replay |
| #14 | `9617977182a709e762ed9955fd5a3247e7207979` | QA cloning, keyed alignment, audits and latest URL/query failure isolation |
| #20 → #21 → #24 → #26 → #27 → #28 | `e462979d89fa1ef4b6b4d2a5f7b79e3c919df3a9` | General comparison, filters/CSV, review journal, full-suite corrections and import preview |

All source heads are retained as ancestors. The older documentation PR #7,
release PRs #2/#3, and separate local transition-report/table-sorting work are
not part of this feature consolidation. Original branches and PRs are retained
until the integrated revision is accepted; no original history is rewritten.

The only textual merge conflict was test database selection. The resolution
retains this order: guarded `CONDENSER_LOCAL_TEST_DB`, underscored
`FOOTLIGHT_CONDENSER_DB_TEST`, hyphenated `FOOTLIGHT-CONDENSER-DB_TEST`, legacy
default. Regression tests isolate all three variables and verify precedence.

## Current capabilities and boundaries

| Capability | Available now | Still required |
| --- | --- | --- |
| Dynamic ResourceLists | Bounded configured HTML collector through ordinary fetch/DSL, immutable inventory, plus saved replay/probes | Real-site acceptance, JSON/AJAX adapter, coordinated ordinary refresh and atomic last-good integration |
| Pairing audit | General destination-scoped EN/FR comparison before/after import; dynamic snapshots feed independent Dates verification; search, filters, 50-row pages and CSV | Real-site acceptance; applying qualified decisions through an authorized transactional import |
| Pairing decisions | Staging/dev/test append-only pair, unpair and restore-automatic journal; changed inventories require review | Authenticated reviewer identity and applying qualified decisions to imports |
| Import manifest | Read-only proposed create/keep/exclude rows, identity conflicts, ownership checks, snapshot digest | Whole-manifest transactional creation, provenance, retry/rollback and graph-parity acceptance |
| Repair | Conflicts and stale reviews are visible | Explicit identity-impact preview and reversible repair of established relationships |

`ReviewedImportManifest` always sets `import_authorized: false`, even when
individual entries describe a proposed creation. A saved review is not a
Webpage/RDF repair. Natural row position and cached URI agreement are not
independent translation proof. A short page, page cap or empty response alone
does not certify discovery completeness or authorize archival.

The general Check pairing GET uses saved selected data and performs no remote
fetch or import. The review POST writes only its journal/session metadata.
Both are denied in production. Copy-for-QA is an explicit separate mutation;
copies use independent identities and caches and cannot be scheduled or
published through the ordinary export entrypoint. The Danse Danse offline QA
apply adapter remains restricted to its existing baseline pairs and refuses
new Webpages. None of these tools authorizes a cutover.

Existing event extraction remains in configured Source DSL. URI construction
remains in the URI List DSL. Existing Artsdata/Databus output semantics,
selected-statement behavior and migration qualification/recovery gates remain
in force. The renderer request fix preserves the complete filtered target URL
inside the encoded PhantomJS request JSON; it does not disable rendering.

## Unified ResourceList diagnostics (PR #29 follow-up)

The website-scoped **Test ResourceLists** action runs the current selected
ResourceList Source DSL in memory using shared per-page fetch context. Results
record **separate verdicts** for extraction, discovery, pairing, vetting and
import readiness. A passed extraction does **not** certify pagination
completeness, bilingual correspondence, or import authorization.

For EN/FR sites, matching RDF keys are pairing *candidates*. Unmatched keys
are review findings, not failed extraction. Invalid DSL output, incoherent
URL/URI counts, duplicate keys, and identity-namespace violations remain
extraction/validation failures. Reports link back to **Check pairing**.

A successful `StrictPairingVerificationJob` now persists independent Dates
evidence **without queuing AddWebpagesJob**. Import still requires an explicit,
separately implemented admission gate including completeness, reviewed or
otherwise approved identity decisions, and current snapshot ownership checks.
This is intentionally a behavior change from the earlier automatically
enqueued import. The existing `ReviewedImportManifest` remains read-only.

Future `%%RL-URL%%` support (issue #16) should execute through the same
Source dependency/fetch context and verdict model. This change does **not**
implement the token or authorize automated URI generation.

## Verification

Use a newly dedicated local disposable test database for this combined schema.
Inspect `bash script/run_local_tests.sh --status` before running anything. The
runner refuses stale schema metadata; `--reset` is destructive and is only for
an explicitly selected disposable database. Never reset an existing staging,
production or valued QA database. Build assets with `yarn build` in a new
worktree. The combined schema adds QA-copy origin/seedurl uniqueness, the pairing review
journal, website Fast/Strict mode and its verification runs, and ResourceList
diagnostic runs. This review adds no migrations.

Normal supported local verification:

```bash
bundle exec ruby test/scripts/local_test_database_selection_test.rb
bundle exec ruby test/scripts/active_database_config_test.rb
bundle exec ruby test/scripts/run_local_tests_test.rb
yarn build
bash script/run_local_tests.sh -- test/services/resource_lists \
  test/integration/stored_pairing_audit_test.rb \
  test/integration/qa_shared_webpage_url_test.rb \
  test/services/distillator/export_invariance_test.rb
bash script/run_local_tests.sh
node --test test/javascript/*_test.mjs
```

Consolidation verification uses Ruby 3.4.12 / Rails 8.0.2 and an isolated
PostgreSQL 17 database with a non-superuser application role. This execution
environment prohibits Unix-domain sockets, so the Rails tests use the guarded
Ruby entrypoint with the exact local TCP database/owner/port/schema checks;
the shell runner's guard behavior is tested separately with its subprocess
contract suite. No guard was removed or changed for this environment.

Focused integrated run: **522 tests, 2,397 assertions, zero failures/errors/skips**.
Final integrated Rails run: **2,939 tests, 18,786 assertions, zero failures/errors,
one existing skip**. The skip is the pre-existing real-world ticket-extraction
sentinel in `test/services/dsl_contract_test.rb`; it was not introduced or removed
by this integration. All **30 JavaScript tests** pass and `yarn build` succeeds.
The standalone local-runner suites pass **21 tests / 75 assertions**; the renderer
and reciprocal-URL follow-up passes **35 tests / 171 assertions**.

The first full run exposed one old wrapper test that asserted the unencoded
PhantomJS request string. It now checks the decoded complete payload, repeated
query filters, renderer options and both iframe modes. Renderer behavior was
not reverted to satisfy that test. Full verification was repeated after this
correction. No CI, live-capture or browser acceptance result is implied.

Before any deployment, read-only preflight must check existing blank or
case-insensitive duplicate Website seedurls before the unique index migration.
Local schema-load tests do not certify a migration against a deployed database.
Live rendered/AJAX completeness, a newly discovered bilingual event, interrupted
refresh recovery and real normalized export replay remain release acceptance
work. No paid renderer requests or live-site refreshes were made during this
consolidation.

## Next delivery sequence

1. Accept one reproducible integrated QA baseline; do not copy a subset of files
   between worktrees and call the resulting branch independently verified.
2. Accept the implemented monolingual/bilingual configured collector on real
   captures; extend the same snapshot contract to rendered/AJAX where needed.
3. Integrate coordinated ordinary refresh and last-good snapshots, then connect
   reviewed/proven pairings to authorized atomic missing-page creation without
   changing established identities. The QA collector/date path does not bypass
   this admission requirement.
4. Deliver repair as a separately reviewed reversible operation.

The `%%RL-URL%%` convenience (#16), general Event Pre-treatment (#17), and
three-or-more-language support (#19) are separate backlog items. Preserve
site-specific preprocessing/context where required; do not build a general
engine or expand language scope merely to finish this integration.
