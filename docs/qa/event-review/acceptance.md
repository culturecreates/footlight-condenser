# Event-review acceptance

## Validated implementation

Draft PR: https://github.com/culturecreates/footlight-condenser/pull/75, based on the existing PR #74 integrated candidate. Validated source is `e2b558bf09ac6cdd0ff76e1c765995d11bd965c9`, tree `797aa51c411bf68b5d2939e933997db4df63442e`. The subsequent acceptance checkpoint changes documentation/evidence only. The [machine record](acceptance.json) identifies implementation fingerprints, commands and observed results; [browser checks](browser-report.json) and [preservation comparison](browser-preservation.json) bind to the same clean source.

## Observed checks

| Check | Source | Observed result |
| --- | --- | --- |
| Full guarded Rails suite | `e2b558bf` | 3,864 tests, 25,228 assertions, 0 failures/errors, 1 existing skip; 297.952016s; exit 0 |
| Full JavaScript suite | `e2b558bf` | 69 passed, 0 failures/skips; 292.936849ms; exit 0 |
| Actual Chromium workflow | `e2b558bf`, clean tree | PASS; default/shared/English mapping, computed borders, sandbox, POST/CSRF, outliers and narrow layout |
| Independent before/after comparison | `e2b558bf` | PASS; protected data hashes identical, exactly one separate assessment |
| Earlier focused Rails + inventory | `ad073c9e` | 36 tests, 1,185 assertions, 0 failures/errors/skips; 4.339661s |
| JavaScript bundle + Rails assets | final implementation | Both compiled successfully |

The full suite remains authoritative. Synthetic tests cover saved evidence availability and status, malformed publisher JSON, selected/manual ownership, ambiguous/provisional identities, stale documents and Source/library changes, atomic batches, idempotent retries, website boundaries, inherited authentication and preservation of protected content. The existing DSL extraction-drift sentinel remains skipped; it was not removed or weakened.

The real Chromium workflow verified the checks recorded in its report: 14 logical Events from 28 bilingual pages; uninspected-selection protection and shared density; CSRF rejection; inert provenance/malformed-JSON inspection; an actual assessment POST/redirect; a 12-value outlier; simultaneous computed colored outlines with an opaque sandbox; default-language versus optional English overlays; and narrow layout. The saved report lists each check exactly. A separate database comparison found identical Statement, Webpage, Source and cache fingerprints and exactly one new publisher-defect assessment.

Both descriptions/titles remain available on the left. Shared Dates, Location, Price and Photo map only to the default-language capture. Optional English maps only English Title/Description. Focused regression also reverses the default language and verifies shared-field ownership follows effective selection without identity changes. Borders identify selector inputs, not semantic correctness.

## Problems found and corrected

- The first full run's three inventory failures came from a missing frozen reference checkout. Reusing the preserved reference checkout fixed that environment prerequisite; no test assertion was changed.
- Browser harness navigation needed to tolerate a temporarily absent `document.body`. Fixture fingerprinting needed to exclude internal non-HTTP entity URIs. Repeated seed URLs needed a unique namespace. These were acceptance-harness defects, not RDF or acquisition regressions.
- CSRF was already rejected but the Rails test environment re-raised the exception as 500; the fixture server now renders normal rejection responses while retaining verification.
- The installed serverless Chromium bundle disables web security by default. Qualification explicitly removes that flag and verifies a parent-inaccessible sandbox document. Earlier runs with the flag cannot establish sandbox isolation.
- Actual narrow-layout inspection found the assessment fieldset expanding to about 16,048px. Explicit minimum/maximum sizing and iframe border-box sizing fixed the layout; final page width is 525px in a 540px viewport. The browser assertion was retained. Completed checks/failures now persist incrementally.

## Scope and remaining acceptance

**PASS:** implementation regression, synthetic human-review workflow, default-language overlay ownership, bounded outlier prompts, CSRF/website scope, stale evidence and protected-data preservation under tested conditions.

**INCONCLUSIVE / not executed:** review of real PdA/Cogeco cached pages; capture completeness on live or JavaScript-rendered publisher pages; historical frozen published-RDF parity. This feature does not repair or reclassify pre-existing PdA export discrepancies. No live discovery, publication, operational queue work or production/staging writes were performed.

The visual preview uses saved local HTML structure and embedded styles. Scripts, navigation and remote assets are disabled; metadata/hidden matches are labelled separately. It is not a pixel-identical live-page capture. Transformed values, other-document Sources, invalid/missing selectors and resource limits remain explicit instead of receiving invented mappings. The grid inherits Health's bounded population (2,000 pages), reporting incomplete scope. Statistical regularity cannot prove truth; manual sampling of ordinary and exceptional cases remains necessary.

The interface is an **administrative pilot** under existing shared authentication. The reviewer label is self-declared. Named-user authorization, content-manager roles and website memberships are required before a content-manager rollout. Assessments do not modify reviewed Statements, selected values, RDF identity, archive state or publication eligibility. The additive assessment migration must be applied through the normal deployment process when separately authorized.

Runtime was Ruby 3.4.12, PostgreSQL 17.12, Node 24.24.0, Rails from the pinned lockfile and HeadlessChrome 158.0.8127.0. The repository declares Node 26; that version was not available and is not qualified by this run. Existing dependencies were reused. The isolated Rails and browser databases used separate disposable PostgreSQL clusters; immutable evidence was not opened for mutation.

## Reproduction and recovery

Use the existing guarded `script/run_local_tests.sh` and the [browser instructions](../../event-review-workspace.md#verification). In this executor, PostgreSQL and its caller must start inside one execution namespace, so a local helper supplied only runtime paths and disposable cluster lifecycle; it did not replace the guarded runner. The helper's commands and runtime are recorded in the machine report. Browser/server external HTTP was blocked. Assets were built with the installed esbuild; precompilation used `SKIP_JS_BUILD=1` only after a real JavaScript build, because yarn was unavailable.

Recover from the pushed branch and confirm the validated implementation is an ancestor. Compare any later app/test/script/config/schema changes with that source before using its evidence. Documentation-only additions do not requalify changed implementations. Preserve PR #75 as draft; no merge, deployment or publication is authorized by this record. Next acceptance is an operator trial against a disposable real-data copy plus the separate authorization workstream.
