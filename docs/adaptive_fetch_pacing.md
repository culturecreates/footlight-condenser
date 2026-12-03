# Adaptive source fetch pacing

This is an opt-in reliability controller, not a scraper speed target. Default website and global modes are **off**. Roll out observation in staging first, inspect real outcomes, then opt selected native-fetch websites into enforcement. This change does not activate sites, change DSL selection, or deploy anything.

## Scope and policy

The controller surrounds Mechanize's HTTP transport, below normal fetch/cache handling. Native GET/HEAD requests, including redirects and explicit retries, use the resolved destination hostname. Schemes and ports share the host profile. Separate hostnames (including `www` aliases) are not guessed to be equivalent. Website membership and stricter minimum delays are persisted for each observed host; all participating websites share the strictest mode. A website set to off cannot bypass another site's enforcing host policy. The native transport remains wrapped even when the initial URL is unpaced; each redirect destination independently checks admission.

| Signal | Action |
| --- | --- |
| 20 healthy, observable attempts | Add 0.01 requests/second, at most once per five minutes; honor minimum delay |
| HTTP 429 | Double learned delay; honor `Retry-After` and bounded failure backoff |
| HTTP 503 | Honor `Retry-After`; slow down and back off |
| HTTP 403 or a recognized access challenge | Suspend automatic requests for operator investigation |
| Timeout, network/server error | Increase delay by 50%; retry later with bounded exponential backoff |
| Empty body, recognized content failure, malformed declared JSON | Back off without a permanent host suspension |
| Unexpectedly slow response | Increase delay instead of crediting healthy acceleration |
| Redirect, HEAD, 204/205, ordinary client error | Neutral; no healthy acceleration |
| Cache or continuation hit | No network observation or slot reservation |
| DSL extraction failure (including missing Dates) | No transport inference; never an automatic page ban |

Initial delay is five seconds, with a one-second minimum and sixty-second learned maximum. Website minimums may be stricter. Operators can raise a host's learned maximum. Local failure backoff starts at thirty seconds and caps at one hour. Valid server deadlines are never reduced to these limits: both numeric and HTTP-date `Retry-After` values are supported. A redirect cooldown also delays following its destination when that destination is a different host. A server deadline over thirty days requires review instead of an automatic shortened retry. Late successful responses never erase a suspension or server cooldown.

Only recognizable challenge pages can be identified automatically; a successful status is not proof of valid event data. Existing Wringer issue rules and declared JSON syntax are checked. No event Date extraction, sitemap membership, archive date, or publishability decision participates in pacing.

### Observable transport boundary

Enforcement currently supports native idempotent HTTP GET/HEAD, concurrency one per hostname. It disables Net::HTTP::Persistent's implicit retry inside the admitted request, so a retry cannot bypass admission. Existing explicit retries reenter the controller.

Observe leaves legacy transport retries unchanged. Those transport calls are recorded, but an apparently healthy response cannot accelerate the policy when hidden retry attempts might have occurred. It is an observation of the transport outcome, not a claim to count every low-level attempt in that mode.

External Wringer and rendered-browser responses can be cache hits or represent many source requests. They therefore do not teach source-host tolerance. Enforcement holds these requests with `opaque_transport_requires_native_fetch` before dispatch. It does not silently reroute them, enable native fetching, or change transition qualification. Enforced POST is also held for explicit review. Ruby DSL code that opens its own HTTP connections bypasses the central fetch service; it is outside this controller's scope and must not be described as paced.

## Shared admission and deferred work

PostgreSQL holds profiles, actual transport attempts, website observations, deferred jobs, and refresh completion. An independent connection pool makes admission and network feedback durable even if a surrounding DSL/Statement transaction rolls back. Both pacing and task execution locks require direct PostgreSQL or session pooling; a transaction-pooling proxy does not preserve session advisory locks. `DISTILLATOR_PACING_DB_POOL` defaults to five per process; include it in connection-capacity planning in addition to Rails' primary pool. Observation-only overload/feedback errors are logged as skipped observations and do not defer source fetching; existing enforcing policies and hard restrictions still fail closed.

Each enforced request takes a nonblocking session advisory lock for its normalized host and atomically reserves its next eligible start. No expiring lease guesses when a slow network request is finished. In enforcement, a busy pool, occupied host, future slot, or cooldown raises a scheduling control signal; an ActiveJob retry retains the original job ID, serialized arguments, cycle ID, and failed URL retry keys. No worker sleeps for pacing. Synchronous controller diagnostics return HTTP 503 with a retry deadline when admission is deferred; use queued refresh jobs for resumable multi-request extraction under enforcement. Admission database-lock waits are bounded to 100 ms. A small positive retry jitter never advances a server deadline.

A released advisory lock with an unfinished enforced attempt means the prior network outcome is unconfirmed, possibly after a worker died. The host is held for investigation rather than assuming that it is safe to retry. Eight adverse network outcomes for one job require review. Ordinary admission deferrals do not consume this budget: a large site may legitimately wait for many host slots. Rate reservations and failed network observations remain independent of ordinary URL cache timestamps and last-good bodies.

### Multi-fetch continuation

A delayed redirect or secondary DSL fetch must not refetch its primary prefix forever. Job-private receipts preserve completed wire hops and successful logical DSL fetches. Wire continuation is scoped to those DSL fetches; direct background probes keep using actual transport rather than replaying a response into new migration qualification evidence. Wire replay does not create a network observation; logical replay retains original `source_fetched_at`, marks itself cached, and never advances the URL cache timestamp. Request signatures include method, URL, headers, and request body. Logical replay restores the agent’s cookies from the non-executable cookies.txt format, including session cookies and their original expiration constraints. Replayed wire cookies have their remaining Max-Age reduced by elapsed time. A changed signature or expired continuation suspends for a deliberate restart, rather than silently replaying different work.

Receipts use typed JSON and Base64 for response bytes, not executable object deserialization. Limits are 8 MiB per receipt, 32 MiB per job, and 24 hours of resumable age. These are conservative operational limits: an unusually large or very long refresh may require review. Failed URLs are forced to retry after admission so an ordinary failure-cache interval cannot substitute for the intended retry. Redirected HTTP failures and network errors retain the original logical cache URL as their retry key, while host feedback continues to use the actual wire destination.

## Completion-aware publishing

Scheduled refreshes create a durable cycle before queueing Event and ResourceList roots. `RefreshWebpageJob`, `AddWebpagesJob`, and preprocessing jobs propagate cycle context to descendants; tasks register before enqueueing. Root scheduling has a separate completion marker. A partially queued batch cannot appear complete simply because all known tasks finished.

Every task must succeed before the cycle becomes ready for export. Pending, deferred, suspended, failed, or unconfirmed work blocks publishing, regardless of how long refresh takes. A per-task advisory execution lock and terminal-success check handle duplicate deliveries. The export job atomically claims a ready cycle and validates its website and callback context. Manual export cannot bypass an open tracked cycle. There is no forty-five-minute export timer.

The hourly scheduler reconciles cycles that became ready before an export enqueue interruption. Queue failure, failed tasks, suspended fetches, and interrupted workers remain visible for operator recovery. A claimed export without confirmed success remains an open, blocked cycle and is never automatically repeated: inspect S3/Databus before resolving it. Completion tracking covers these known refresh jobs; any new refresh job class must be added deliberately to `ApplicationJob::TRACKED_REFRESH_JOBS`.

## Controls and recovery

`Operations → Fetch pacing` shows learned delay, latency, last outcome/throttling, next slot, cooldown, participating website observations, suspended/deferred jobs, and completed versus pending cycle tasks. Forms use the application's existing authentication and CSRF protections. Serialized job arguments and response bodies are not displayed. Continuation data may contain cookies and response headers; protect it with the same database access controls as source caches and queued job arguments.

1. In website settings choose **Observe**. For a global staging observation pilot, set `DISTILLATOR_FETCH_PACING_MODE=observe`.
2. Review source behavior and the observable native transport boundary. Select **Enforce** only for intended native-fetch sites. Global enforcement should follow a broader audit, not be the initial rollout.
3. For 403/challenges, inspect the source and access conditions. Do not change user agents, rotate addresses, or switch transports automatically to evade restrictions. Once resolved, use **Resume after investigation**. This clears the suspension only, retaining server cooldown and the next reserved slot.
4. Use **Restart after review** for a suspended job only when repeating the original refresh is appropriate. It clears that job's continuation; it does not bypass host admission. Check pending tasks rather than triggering a replacement export.
5. After an interrupted/failed refresh, use **Requeue after review** for its unfinished task. An active task's execution lock prevents concurrent manual requeue. Retry incomplete root scheduling separately when its marker was never committed; all previously registered tasks still must finish.

Host overrides can raise delay floors or enable observation/enforcement. Disabling a website does not erase an already enforced suspension or active cooldown. Resolve server restrictions explicitly. Failed/uncertain exports need separate operational review; this UI intentionally does not offer a blind export retry.

The hourly scheduling pass removes completed attempts and completed deferred-job records after seven days, and completed receipts after one day. Pending/uncertain attempts and expired pending receipts remain as safety evidence until review/restart. Profiles and cycle history persist. Inspect growth during staging; pending evidence is intentionally not silently expired into a fresh fetch.

## Verification and rollout

Focused tests exercise the pure policy, independent PostgreSQL sessions/rollback durability, actual Mechanize redirect transport, cache-hit neutrality, last-good content, Retry-After, timeouts/challenges, durable job retries, completion beyond forty-five minutes, discovered descendants, duplicate deliveries/claims, blocked exports, and operator controls. All HTTP in these tests is stubbed; no source website is load-tested.

Before enabling enforcement in production, observe representative staging refreshes across several scheduled cycles, inspect profile/receipt growth and database capacity, and deliberately exercise worker interruption and queue recovery with the deployed Sidekiq/PostgreSQL topology. The implementation is conservative infrastructure; passing isolated tests is not production rollout evidence.

Protocol references: [HTTP Retry-After (RFC 9110 §10.2.3)](https://www.rfc-editor.org/rfc/rfc9110.html#section-10.2.3), [429 Too Many Requests (RFC 6585 §4)](https://www.rfc-editor.org/rfc/rfc6585.html#section-4).
