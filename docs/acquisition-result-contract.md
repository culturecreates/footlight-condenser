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
