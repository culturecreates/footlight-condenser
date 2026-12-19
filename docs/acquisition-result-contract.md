# Acquisition result contract v1 (experimental)

This first increment defines a provider-independent value object, not a new
scheduler, database, API endpoint or publication path. Native refresh and
publication remain unchanged. No external workflow is dispatched.

The caller supplies independently established cycle, provider and execution
identities. For GitHub Actions the execution identifier should include run ID
and run attempt. Identity comparison is not authentication: a future adapter
must verify the execution against its configured repository and workflow.

Required fields: schema_version (1), refresh_cycle_id, provider (native or
github_actions), execution_id, status (completed, completed_with_issues, failed),
started_at and finished_at (ISO 8601 with timezone), inventory, and payload
(unless failed with no converted records).

Inventory counts refer to source records, not RDF nodes or resolved Event
identities. received = converted + excluded + unresolved. complete is a
provider claim (true, false or null for unknown); true requires no unresolved
records. Exclusions are distinct from unresolved work. A local exclusion does
not invalidate other converted records. A completed execution can still have
unverified catalogue completeness.

Payload fields: format (turtle or jsonld), file (basename only), sha256 (lowercase
hex), byte_size. Verify the downloaded bytes before interpreting RDF. Byte
identity is not proof of RDF parseability, SHACL conformance or completeness.
The evidence projection explicitly retains unverified status for those facts;
provider-supplied validation claims cannot grant publication readiness.

Future increments: authenticated acquisition adapter; durable receipt tied to
the existing refresh cycle; per-record outcomes and stable identity mapping;
independent RDF/SHACL verification; shared Health projection. No acquisition
receipt authorizes graph replacement, removal, overwriting manual Statements,
or Databus submission. Preserve existing operational and publication guards.

## Durable receipts

`Distillator::AcquisitionReceipt.record!` accepts the expected cycle, provider
and execution ID plus a result document and optional downloaded payload bytes.
A database uniqueness constraint and cycle lock serialize duplicate delivery.
Identical evidence reuses the same receipt; conflicting evidence for the same
cycle/provider/execution is rejected. Each run attempt is distinct. The
original cycle identity survives cycle deletion; the foreign key is nullified.
Only known metadata fields are retained, never RDF payload bytes. Byte
verification may be added once, but it cannot establish inventory or RDF
validity. The receipt does not update the refresh cycle or grant publication
authority. Future adapters must authenticate repository/workflow/run identity
before calling this service; the uniqueness scope here is local to a cycle.

## Raw JSON snapshot increment

The additive payload format json denotes a complete raw array of received source records, not JSON-LD. For this format only, converted counts records packaged for transfer, not RDF Events or successful Statements. All received records, including malformed entries and duplicate source identifiers, remain in the array; excluded and unresolved must be zero at this transport stage. The receiver checks exact bytes, valid JSON array and array length. Catalogue completeness remains independently unverified. Record-level identity and extraction accounting belongs to the next processing stage. The existing DSL runner accepts an explicit snapshot_json string instead of snapshot_html; it initializes the JSON text representation without HTML parsing (which can corrupt embedded markup and entities). This is trusted DSL execution, not a sandbox or a network prohibition. No automatic invocation, mapping, storage, or publication is added. Existing RDF formats remain unchanged.
