# Saved-evidence Event lifecycle policies

Configuration is in `config/event_lifecycle/policies.yml`: reusable named profiles plus explicit stable Website seedurl mappings. A QA copy inherits only through its `test_copy_of_website` relationship and an explicit `inherit_qa: true`; similar names do not grant inheritance.

## Rules

`schema_version` is currently 1. Unknown keys, duplicate keys, multiple documents, YAML aliases/objects, invalid types and incomplete mappings are rejected. Policy fingerprints use canonicalized effective configuration and marker definitions, so comments/key ordering do not change a decision's policy identity.

Defaults are overridable per profile:

| Field | Meaning | Default |
| --- | --- | --- |
| `max_evidence_age_days` | Maximum age of the original successful publisher observation relative to the execution reference time | 21 |
| `confirmed_recheck_days` | Reconsider confirmed historical evidence after this delay | 7 |
| `uncertain_recheck_days` | Backoff for inconclusive saved evidence | 14 |
| `batch_size` | Maximum considered Events per batch | 50 |
| `max_batch_seconds` | Maximum elapsed batch budget | 180 |
| `continuation_seconds` | Delay before the next saved-evidence batch | 3600 |
| `max_batches` | Bounded continuation chain | 20 |

Recheck delays are not evidence freshness. Stale/missing evidence holds; no implicit network refresh repairs it. Operators may deliberately configure a different evidence age per profile. Frozen QA must identify its reference time explicitly instead of resetting cache timestamps.

`mode: publisher_marker` is the default supported profile type. Each active language requires a marker `dsl` and exact string `equals` values. The DSL supplies observations using the existing runner; YAML declares what the observation means. `undated: allow_with_marker` authorizes a positive marker with successfully empty Dates; `undated: hold` requires review. Failed/invalid Dates never count as empty.

`mode: past_dates` is an explicit opt-in profile for complete verified past Dates. It requires `undated: hold`. No missing-Date or archive-date shortcut is permitted.

Recovery is limited to `recovery: policy_archives_only`. Manual archives and reviewed/identity conflicts require review. Current/future selected Dates and unverified reviewed Dates veto archival independently of automatic pairing. These safeguards cannot be disabled by YAML.

## New publisher

1. Reuse or add an explicit profile.
2. Add its stable seedurl mapping and QA inheritance choice.
3. Supply language-specific marker DSLs and matching values, unless explicitly opting into Dates-only classification.
4. Configure selected Event Dates Sources using the existing DSL.
5. Validate saved evidence, dry-run, inspect decisions, then apply through the independent historical action when that integration is available.

The synthetic museum regression uses `.past-notice`/`aside` and English/French publisher text through the same runner and classifier. It requires no publisher-specific Ruby branch.

## No-fetch DSL boundary

`EventLifecycle::SavedDocumentEvaluator` expands library definitions in the parent and evaluates existing local-document steps and trusted `ruby=` in `NoFetchSandbox`. The Linux child closes inherited network sockets before applying a libseccomp filter that denies network syscalls, process/exec creation, descriptor stealing and io_uring. The parent is not filtered. Results are bounded JSON; CPU/wall deadlines and failure handling distinguish an empty extraction from a failed one. Missing enforcement fails closed.

Deployment requires Linux with `/proc`, `fork`, libseccomp (`libseccomp.so.2`) and the already-used ffi gem (now a direct dependency). There is no automatic weaker fallback. The boundary supports trusted operator DSL, not hostile programs: it does not claim filesystem isolation. Tests use real controlled TCP peers, including inherited connections, rather than relying only on HTTP mocks.

**Integration status:** the production cached probe, diagnostic marker observations and backlog support lookup now consume YAML. Warm Date evidence and exclusion receipts enforce the original observation age and implementation fingerprint; generating a new receipt cannot freshen old evidence. Policy changes invalidate historical captures while disabled Websites retain their existing discovery configuration identity. Independent dry-run/apply operations, scheduling and operator progress still need connecting before this document constitutes an operational workflow. Ordinary discovery and the explicit live diagnostic probe can fetch; they are not no-fetch substitutes. PR #63 remains draft/NO-GO.
