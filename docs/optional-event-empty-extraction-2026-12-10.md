# Incident correction — repeated empty optional Event extractions

## Staging evidence (December 9–10, 2026, EST)

The completion-aware refresh cycle amplified an older Statement helper
guard into a delivery blocker. Théâtre du Marais (#171) had 64/64 current
resolved Events meeting saved publication requirements, yet cycle #2 was
blocked (14/66 tasks complete). Health showed 91 latest failed extractions
across Facebook link #7551, Video Link #7550 and Buy URL #4208.
Vieux Noranda (#134) was blocked (2/24); COGECO was blocked (10/42).
Across the three cycles, 106 tasks were unfinished and Sidekiq showed 106
pending retries. Count equality is not a verified task/JID join.

A manual retry of Festival Banff (#232924) at 23:47 EST fetched HTTP 200
in 153.7 ms, emitted five blank-result warnings, then raised
RefreshFailed after 915 ms. A separate cached batch refresh of Chic Shack
May (#233191) at 23:56 EST reproduced five blank warnings without a
primary network fetch. Known affected optional properties included Video
Link (#7474), Buy URL (#1724), AggregateOffer URL (#7481), and
AggregateOffer note (#7488). The operator noted that Chic Shack February
has no Buy URL or AggregateOffer URL on the publisher page, and that
the original extraction already found no link. These are different
Event URLs; do not conflate their receipts or claim every empty is valid.

## Root cause

`StatementsHelper#refresh_statement_helper` rejected every blank DSL
result for an existing Statement before formatting or saving. An initial
empty extraction could be saved; the identical subsequent empty result
was rejected even when there was no last-good value to lose. The resulting
Statement error propagated through RefreshWebpageStatementsService to
RefreshWebpageJob, which raised RefreshFailed for tracked cycles. Sidekiq
retried the whole job. The cycle correctly refused to publish under its
existing completion contract, but the false failure made it stay blocked.

## Narrow correction and invariants

For an existing, non-manual ordinary Event Statement, an explicit empty
array with an already-empty stored cache (nil, empty string, literal
empty array) is a completed non-destructive check ONLY for the explicit
optional property allowlist in StatementsHelper, with a successful
fingerprinted primary document (HTTP 2xx) and no observed failed dependency.
Existing problem status remains protected. A conditional snapshot update
advances cache_refreshed and records saved/attempt result "empty" with the
actual acquisition/execution evidence, without changing cache, cache_changed,
status, status_origin or selection. It does not clear a Monitoring issue
merely because the result is empty. The standard service auto-review
policy remains unchanged for initial Statements.

This records what the DSL returned, NOT proof that the publisher intended
the field to be absent, or that a cached body is newly fetched. Opaque
dependencies retain their existing incomplete-evidence markers.
No changes to ResourceList discovery, cache fetching, export gates,
manual override, DSL language, review semantics or job retry settings.
Nil, explicit abort, missing/failed acquisition, populated-to-empty,
required fields (including Location/VirtualLocation), problem status,
non-Event pages and unlisted labels keep the old failure protection.
Initial extraction path is unchanged. The allowlist is deliberately
conservative; add labels only after reviewing applicability and consumers.

## Follow-up: Source-level absence diagnostics

Do not make an operator inspect every page/field. Group observations by
Website/Source and property; distinguish populated/empty/failed/unobserved,
current vs historical and applicable vs not applicable where known.
Compare empty proportions and counts over time and across configuration
revisions, and prioritize populated-to-empty transitions, never-populated
Sources, shared template changes and suddenly rising empty rates.
Sample representative cached pages and use independent evidence or manual
review where necessary. No automatic confirmation of legitimate absence.
Do not treat optionality as proof that an empty extraction is correct.

## Verification and rollout

Focused helper regression covers initial and repeat empty, stable review
and value timestamp, last-good protection, required fields, explicit
problem state, nil, absent/failed acquisition, failed dependency and
ResourceList exclusion. Existing explicit abort and manual tests remain.
Run helper, Statement service, refresh completion, pacing and export
regressions on an isolated local test DB before deploying the same revision
to staging. No schema migration for this fix.

Record the Sidekiq retry count and failed task IDs before deploying.
After deployment observe new failures and retry outcomes, not just total
retry-set size (old retries may be scheduled many hours later). Inspect
remaining failure causes. Do not bulk retry or delete existing jobs;
publication completion must still obey the existing gate. No promise that
all 106 retries resolve, since their individual errors are not established.
Separate open investigations: web memory/R14, SQL amplification,
temporal classification and broader retry classification.

Implementation and regression tests committed; local execution and staging
deployment/verification pending. No staging or production data mutated.

## December 10 follow-up — Danse Danse cycle #7

Seven pending retries after cleanup, with cycle #7 at 11/18 completed.
Operator identified the two repeating blank-result properties as Event Status
and VirtualLocation. They were excluded from the original allowlist.
The follow-up accepts an evidence-backed empty-to-empty Event Status check
without asserting EventScheduled; VirtualLocation is accepted only when the
same resolved Event page supplies usable selected physical Location under
Events::ResourcePublishability's existing selection/value rules. This does
not infer physical-only attendance, clear review flags, allow populated-to-empty,
or relax the Title/Dates/Location-or-VirtualLocation publication requirement.
No broader acceptance of empty physical Location in this tranche. Tests include
missing/initial/unselected/empty/foreign-owned/duplicate Location evidence,
unresolved identity and populated virtual value protection. Operator confirmation
of actual staging cache/status and retry outcome remains necessary. First fix
local results: 129 runs, 731 assertions, all passed; operator deployed and cleared
retry set; earlier cycles remain blocked. Follow-up tests not executed here.
