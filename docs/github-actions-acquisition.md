# GitHub Actions acquisition adapter (experimental)

Explicit service only; no scheduler integration, automatic dispatch, public
callback, Website configuration change, or Databus submission. Call only for
a retained refresh-only cycle. The caller retains the dispatch handle; durable
dispatch reservations, timeout reconciliation and cycle orchestration remain
future work. Never blindly retry an uncertain dispatch.

Configure the trusted repository, numeric workflow ID, branch name and a
repository-scoped token with Actions permission. Never put a token in inputs,
manifest or logs. Uses GitHub REST API 2026-03-10 (dispatch returns run ID).
The workflow must accept refresh_cycle_id as a string input. The adapter
checks run ID, repository, workflow ID, event and branch; only a completed
successful run can collect a candidate. The worker must be trusted and its
configured branch protected; head SHA is observed, not independently pinned.

The artifact name must be distillator-result-RUN_ID-RUN_ATTEMPT. It must
contain result.json and the RDF basename declared by that manifest. Manifest
execution_id is RUN_ID:RUN_ATTEMPT. The result contract defines timestamps,
inventory and payload checksum/size. Completeness and validation remain
unverified. Missing/failed workflow or artifacts never produce successful
acquisition evidence. Failed-run diagnostics remain future work.

Collection accepts an injected trusted artifact collector (artifact ID to
filename/bytes map). It does not yet implement real ZIP retrieval or extraction.
The collector must authenticate the artifact download, verify archive identity,
bound compressed/decompressed sizes, reject duplicate/unsafe archive entries,
and never forward the GitHub token to a redirected storage host. The adapter
checks result and payload bounds, byte identity and current run attempt before
persisting the existing AcquisitionReceipt. No raw RDF bytes are persisted.

The Maskinonge worker was inaccessible during implementation. Adapt and
verify its workflow separately before any live run. No new dependencies or
migration in this increment.
