# Trace workflow and evidence review — 2026-12-10

Reviewed PR #67 at d387a5babebf42a57306c3b3579b5343395ceaa7. Static code and test
inspection; no browser replay, live data mutation, measured memory profile or
local test execution. Preserve production accumulation, last-good protection,
ResourceList completeness and publication eligibility. Trace is diagnostic,
not publication authorization.

## Confirmed implementation findings

| Priority | Finding / evidence | Target |
| --- | --- | --- |
| P1 | SourcesHelper#source_inline_trace_action only links to Statement show; Test refreshes a saved Statement or whole RDF resource. Latest Statement selected by updated_at rather than failure or current applicability. | Explicit single-Source test/trace, chosen sample, no Statement changes by default. |
| P1 | StatementsController#refresh captures only when global cookie is enabled; show is read-only. Manual/archived/coordinated ResourceList gates can short-circuit before capture. | Distinguish inspect, test, and deliberately persist refresh. No implicit mutation or bypass of archival/list safety. |
| P1 | TraceFormatter.for_session_v2 has 2,000-byte JSON budget, then a single synthetic error-like row. Even normal output is at most two sampled items and short strings; "full" UI is only retained preview. | Bounded server-side per-run record, explicit truncation and expiry; preserve first failure and exact instruction identity independently of payload budget. |
| P1 | AlgorithmRunner traces expanded library step indices; TraceFormatter.normalize drops library origin; show joins by ordinal to unexpanded *current* Source. A Source edit also makes old trace/code mapping stale. | Show actual executed code, library revisions, instruction identity, algorithm digest, step status and run time from immutable execution record. |
| P1 | AlgorithmRunner uses Marshal.dump/load before executing step and before timing initialization, plus TraceCollector deep_dup. Non-Marshallable Ruby values can make traced runs fail before the real instruction; exception path itself may lack start_time. | Non-invasive bounded snapshots with capture-error state; traced/untraced parity for unsupported objects and all ordinary types. |
| P1 | PipelineDiagnosis uses final accumulator and heuristic transitions, not final formatting/linking/save decision. Empty result can cause refresh failure without step error; auto visibility checks only step errors. Show omits statement_status when constructing diagnosis. | Record extraction result, formatted candidate, save/review decision and refresh errors separately. |
| P1 | New absence instructions record assertion outcomes in a probe and provenance, but diagnosis still treats final empty extraction as failure; PipelineDiagnosis's instruction classifier differs from PipelineInterpreter. | Typed assertion/absence/branch/skip outcomes; no generic extraction failure for known declared absence; distinguish publisher absence from accepted empty check and publication readiness. |
| P2 | Session contains one trace scoped to Statement; visiting another deletes it, and subsequent refresh replaces it. | Keep last trace when navigating; later multi-run comparison with access checks, TTL and limits. |
| P2 | Five modes accepted by presenter, four labels in Options, two presets, visibility, capture cookie and length preferences. Trace section closed regardless of error. Inline expand button may be absent when first visible error window begins at zero. | One full-width workspace with summary and progressive disclosure; one obvious Show all; avoid options round trip. |
| P2 | Accumulated output is not per-step extracted match set; no-match XPath can look green when prior data exists. Normal filtering/uniq and nested transformations can look like loss or recovery; compact summaries cannot support exact typed delta. | Actual per-step result kind/count, input/output types and sampled values; descriptive deltas, not inferred correctness. |
| P2 | Generic hints suggest class contains or Ruby return guard without confirming intended semantics. Success flags, inherited fetch context and skipped probes repeated across steps. | Show observed evidence first; label suggestions hypotheses; show network only on acquisition/navigation or anomalies. |
| P2 | Eager logging interpolation of full DSL results/traces in run_dsl, Marshal snapshots and deep copies before session compaction; batch refresh can capture traces due to cookie even when discarded. | Lazy bounded logging, budget at collection time, opt-in single-run trace; profile realistic large HTML/JSON and repeated steps on web/worker. Not established cause of staging R14. |

## Immediate presentation tranche

Explicit Statement ?trace=1 view opens a viewport-sized, full-width workspace,
shows all retained steps, bypasses display preferences for that request only,
does not fetch/execute DSL, labels capture vs retained evidence, retains last
trace when visiting other Statements without displaying it on those Statements,
and supplies one Show all action even when hidden steps follow the first error.
The Source Trace link opens that inspection view; it is not yet a test action.
The ordinary Statement view remains compact without trace; a visible captured
trace opens automatically. Long Source DSL uses the available page width.
Only retained data can be displayed; no full-payload recovery from cookie.

## Immediate workflow follow-up

The explicit Statement workspace now has a one-request Refresh & trace action,
independent of the capture, visibility and mode cookies; it returns to the same
workspace on success or DSL/refresh error. This is a normal persistent refresh,
not an independent test. Source show links directly to Trace; the workspace
links back to Source and Edit Source, hides the mode/settings controls and
separates the current Source DSL from retained execution evidence (no ordinal
status overlay on current code). Legacy ordinary view preferences remain
compatible. No new fetch, execution, persistence or access bypass is introduced;
the existing archive/manual/coordinated-list guards still apply. The Source
show refresh action is labeled as a refresh. Focused tests pending.

## Cached Source test pilot

First independent execution slice is a local-development-only, explicit POST
against a chosen existing same-Website/class webpage. GET never executes.
The local cache resolver cannot fall back to Wringer HTTP. A successful saved
document is fingerprinted; repeating a run with an earlier fingerprint refuses
changed input. The existing production DSL runner is used on the snapshot with
a bounded receipt, exact expanded instructions and library origins. Only local
instruction types are admitted. Trusted **saved** Ruby uses the existing Linux
no-network/no-exec child boundary; this is not a filesystem sandbox and is
not suitable for untrusted Ruby or arbitrary draft code. No application
refresh, formatter/reconciliation, Statement save, or publication is invoked.
Raw extraction and saved formatted Statement are shown separately. The result
is returned in the POST response, not kept in a cookie. Full server-side
retention, formatting parity, draft execution, fresh acquisition, and a
production-grade isolation review remain outstanding. Local tests pending.

## Explicit Statement refresh receipt pilot

For local development and tests, explicit Refresh & trace uses the real
Statement refresh result and a bounded receipt adapter for the same diagnostic
pipeline renderer as Source testing. It does not rerun the DSL. Recorded
instructions, library origins, typed accumulator values, assertion evidence,
filtered fetch signals and refresh errors are shown separately from the
formatted candidate (before manual-link preservation), observed saved value
and reported save outcome. No recorded steps does not imply successful
extraction. Coordinated ResourceList work may not produce a single-source
trace. Large values and omitted steps are marked; this is not unbounded
full trace retention.

The receipt lives in a private local tmp directory with 30-minute expiry on
access, 32-entry eviction and 1.6 MB per-entry limit; only a Statement-scoped
opaque handle is stored in session. Inspection never fetches or refreshes.
Retention failure does not change the normal refresh response. Ordinary
cookie-enabled trace and nonlocal/production requests retain the legacy
compact contract. The local store is not a production distributed store.
Shared deployment storage, capture-time resource hardening and broader
trace/format/save parity qualification remain future gates. Full trace body
logging from the controller and runner helper is removed; other legacy DSL
logging is outside this change. Focused tests added; runtime execution pending.

## Next implementation sequence

1. Establish an execution receipt from the *actual* expanded DSL and formatting
   pipeline. Capture bounded typed output summaries, explicit assertion/absence,
   abort/fetch/format/save stages, first failure, source/webpage identity,
   executed revision and fetch fingerprints. Preserve no-trace semantics;
   failure to capture diagnostics never changes the business result.
2. Introduce a deliberately invoked test workspace for an existing Source and
   selected Webpage, then unsaved draft DSL. Use existing cache/replay boundaries
   where appropriate; choose cached vs refresh explicitly. No Statement, review,
   pairing, ResourceList, job, delivery or Source mutation by default. Trusted
   Ruby is not a sandbox; document possible side effects and refuse unsafe modes
   rather than promise arbitrary Ruby is read-only. Use authenticated endpoints,
   CSRF protections and scoped Source/Webpage ownership. Explicit save/refresh
   remains separate. No GET execution or implicit cross-Website sample.
3. Replace cookie payload with bounded server-side per-run receipts using an
   environment-appropriate shared store (not per-process memory only); random
   scoped identifiers, authorization, TTL, total size limits, eviction/expired
   state. Keep only opaque handle in session, no full HTML or sensitive payload
   by default. Preserve comparison of multiple runs and Source revisions.
4. One full-width workspace: pinned context (Website, Property, Source,
   Webpage, chosen cache/document, version), single Run trace action, source
   editor, outcome summary, first relevant failure and full-width step
   inspector. Expand code/input/output on demand, keyboard controls, selectable
   positive/negative examples, before/after comparison on same captured input.
   No competing mode switches. Show skipped and not retained distinctly.
5. Connect Health/refresh failure drilldowns and Source evidence aggregation
   using same receipt. Do not conflate a successful empty observation with
   publication eligibility or prove absence from arbitrary structure.

## Acceptance coverage

Existing tests deliberately protect show as no-fetch, current trace scoping,
cookie budget, visibility modes, summarized values, trace parity and failure
rendering. Expand these rather than discard them. New presentation tests cover
explicit read-only workspace with no cookie change, all retained steps shown and
return to previous Statement. Run controller, presenter, formatter, DSL runner
and differential suites; browser acceptance at 1366x768, 1920x1080 and 4K,
long multi-line Ruby, JSON and nested arrays, library expansion, source edit,
absence predicate true/false/conflict, invalid XPath, HTTP failure, formatter
failure, retained cache, manual and archived cases. Confirm no extra fetch for
display, no changes to saved Statement on future test operation, identical
results trace on/off, bounded resources on large/parallel runs. Local tests
and browser checks for immediate tranche pending.
