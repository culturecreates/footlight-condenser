# Publication tracing — first Condenser increment

Publication identity is the Databus Dataset URI, not an Event URI or a refresh cycle ID.
The normal scheduled or explicit queued publication allocates one distinct UTC timestamp
with fractional seconds and random suffix. S3 writes are conditional (no overwrite).
The receipt links the prepared payload to its refresh cycle, artifact, version, download URL,
SHA-256 and byte count; counts distinguish eligible root Events, Event-local conversion
exclusions and emitted RDF Event/EventSeries nodes (including performances).

The payload and optional public `publication-manifest.json` use the existing versioned S3
directory. The manifest contains the checksum, counts and emitted Event identities.
Unpublished identities and conversion exclusions are kept in the small
`distillator_publications.local_outcomes` record, not published to public storage.
This is the selected Statement inventory examined for publication, not proof of an
exhaustive or fresh inventory. A site may contain intentionally old or otherwise
ineligible Events. Existing extraction and publication gates are unchanged.
A failed manifest write is recorded separately and does not veto eligible Events.
The manifest is not an RDF payload and cannot be registered in Databus from Condenser.

A signed publication-specific callback URL correlates existing Artsdata messages without
requiring changes to artsdata-api. A DataID callback with the wrong identity is rejected.
A matching token binds a callback to the requested publication; it does not authenticate
the upstream graph contents or prove complete post-import processing. Callback URLs are
capabilities and must not be published. Legacy artifact-only callbacks remain historical
and are not retroactively attributed. Correlated callback rows cannot be edited or
deleted via the generic Messages controller. The existing unscoped legacy step-by-step
Databus upload/push remains a legacy operation (no automatic version receipt).

S3 storage, HTTP acceptance/registration, SHACL, import and post-import results remain
distinct. Latest Health export and portfolio callback findings use version-scoped
messages; report history totals still count all callbacks in their historical window.
A previous version arriving late does not satisfy a newer scheduled window. The existing
two-hour scheduled expectation is unchanged; it is not yet a separate deadline for
every manual publication. The latest version is visible separately from the scheduled
acknowledgement. An expected successful import acknowledgement is not an independent
graph read-back or a CMS receipt.

No external delivery is allowed in staging/QA. No Aggregator, CMS, Artsdata API or
external acquisitor code is changed. Downstream receipt semantics, per-destination
delivery, archive retention and authenticated cross-system reconciliation are follow-ups.

## Local verification

Use the guarded test runner with forward migration and then-rest (commit the migration
and schema first; no reset). Initial focused coverage includes publication identity,
callback scoping/mismatch, mixed Event isolation, optional/unselected Sources,
inactivity/refresh-only protection, schedule deadlines and Health projections.
No real S3 or Artsdata requests should be made by the publication-tracing tests.
