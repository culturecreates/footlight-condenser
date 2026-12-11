# Autonomous development and acceptance mission — Native entity linking and operational reports

## Objective

Complete ten development goals for Condenser/Distillator, iteratively implementing, testing, diagnosing and correcting deficiencies until the acceptance criteria are satisfied.

Use the environment established in the December 10 readiness assessment, commit `6998013`.

This mission authorizes development, isolated database operations, fixture-based integration testing, local browser testing, commits and pushes to dedicated development branches. It does not authorize merges, deployments, production/staging writes, real email delivery or paid API requests.

## Architectural constraints

- Read and respect AGENTS.md.
- Synchronize with the current PR #70 and PR #67 heads before starting. The assessed PR #70 head was `30acf2c11297627c10f16130e040f83d3f1743eb`.
- Preserve existing work, including dirty historical worktrees and immutable database evidence.
- Keep Console unchanged. Reuse and improve its entity-linking logic within Condenser.
- Preserve automatic reconciliation policy, effective Statement selection, reviewed decisions, bilingual identity, ResourceList behavior and Artsdata export semantics.
- Location resolution has substantially higher operational priority than performer and organizer enrichment.
- Performer extraction is explicitly best effort and frequently uses Event titles. Do not interpret unsuccessful reconciliation as a Health failure.
- Keep operational monitoring separate from optional maintenance and enrichment.
- Avoid unnecessary abstractions, duplicate infrastructure and unrelated refactoring.

## G1 — Reproducible integration environment

Migrate a disposable clone of the recovered database to the chosen development schema.

Acceptance:

- Original database directories and frozen evidence remain unchanged.
- Record pre- and post-migration population counts and meaningful identity/cache/manual-Statement fingerprints.
- Explain all migration-induced differences.
- Establish repeatable setup commands for Rails, PostgreSQL, generated assets and browser testing.
- Use the recovered Wringer cache evidence for deterministic replay where appropriate.
- Establish baseline RDF comparisons using the available frozen evidence. Record any baseline discrepancies before feature development.
- Address disk limitations through safe reuse of existing infrastructure. Do not delete historical evidence or dirty worktrees without approval.

The newer QA588/569 cohort is unavailable. Do not claim acceptance against it.

Redis/Sidekiq qualification is desirable but not a blocker for fixture-driven goals. Continue using the test job adapter if necessary.

## G2 — Native entity reconciliation

Complete the existing PR #70 backlog and candidate search functionality.

Acceptance:

- Locations are displayed first.
- Performers and organizers remain secondary, optional enrichment.
- Clicking a name opens an editable reconciliation search.
- Footlight, Artsdata and Wikidata searches are supported.
- Person and Organization can be selected independently of the original search suggestion.
- Website City and Province provide default Place search context and can be overridden.
- Identically named Places in different cities remain independently selectable.
- Provider failure is distinguishable from a successful search with no results.
- Interactive candidate search does not change automatic Place selection policy.
- No implicit writes occur during search or evidence inspection.

Validate actual browser interactions against running Condenser, not only saved HTML.

## G3 — Google Places integration

Review and reuse the reliability work in Console's previous Google migration, including issue #61 and merge commit `25c1a03e73918e785569af41d97899406c88ad3d`.

Implement Google Places (New) autocomplete and Place Details for Footlight Place creation and enrichment.

Acceptance:

- Appropriate session token lifecycle, field masks and configurable geographic context.
- Geographic bias rather than inappropriate hard restrictions.
- Correct address component parsing, including missing locality and street number.
- Correct coordinates and formatted address handling.
- Preserve the previous inappropriate-name correction behavior.
- Explicit treatment of timeout, non-success response, malformed JSON and incomplete results.
- No API keys, complete request URLs containing secrets, raw response bodies or verbose debugging output in logs.
- Recover relevant previous Console regression tests and extend them.
- Verify Google storage, attribution and usage requirements before deciding which provider fields may be persisted.

Use synthetic and existing permitted fixtures. Live Google validation remains a separate acceptance item requiring approved credentials and quota.

## G4 — Safe Footlight Place creation

Implement creation from the native entity-linking workspace.

Acceptance:

- Search existing entities before proposing creation.
- Support canonical name, alternateName and appropriately sourced Place metadata.
- Allow operator review and correction before committing.
- Prevent duplicate creation on repeated submission or retry.
- Use available stable external identifiers to detect duplicates; do not assume identical names identify identical Places.
- Resource creation is atomic or has an explicit, recoverable failure state.
- Incomplete or name-only creation is permitted only through explicit operator approval.
- Incomplete Places automatically become discoverable by the quality audit.
- Preserve existing authorization and request-integrity protections.

## G5 — Individual entity linking

Implement explicit linking, unlinking and undo from Condenser.

Acceptance:

- Operate on the intended Event Statement and entity class.
- Support multiple performers where appropriate.
- Preserve manual decisions and effective Statement ownership.
- Handle stale submissions and concurrent changes without silent overwrite.
- Repeated requests are idempotent.
- Unlinking and undo preserve unrelated links.
- Verify reversible one-language/two-language behavior through controlled bilingual fixtures.
- Do not introduce new automatic pairing authorization rules.

## G6 — Bulk Location resolution

Demonstrate the operational workflow of resolving one missing Place used by numerous Events.

Preferred workflow:

Create or identify the Place once, ensure the appropriate local search name or alternateName is available, then refresh eligible Location Statements using existing reconciliation mechanisms.

Acceptance:

- Several eligible Events successfully resolve to the intended Place.
- No duplicate Place resources are created.
- Protected Statements remain unchanged unless explicitly selected for authorized individual editing.
- Ambiguous same-name Places require disambiguation.
- Differentiated extraction names remain supported.
- Partial refresh failures are reported individually and do not invalidate unrelated successes.
- Verify RDF Location references and actual publishability consequences.
- Distinguish Events that remain unpublishable for unrelated reasons.

Reproduce the Chasse-Galerie pattern using controlled fixtures if no comparable recovered-data scenario exists. Its 54-Event finding is an example, not an expected count for PdA.

## G7 — Place quality audit

Implement a portfolio-wide inventory of existing incomplete Places.

Acceptance:

- Count distinct RDF Place identities, not individual multilingual webpages.
- Identify name-only Places, incomplete addresses, missing coordinates and potential duplicates.
- Distinguish optional enrichment from genuine structural deficiencies.
- Calculate distinct current Event references per Place.
- Rank by operational relevance and affected Event count.
- Expose the audit within the entity-linking workspace.
- Include incomplete Places already present before this mission.
- Report scope, unknown values and coverage limitations honestly.
- No network calls or resource mutation during the audit.

Produce a real census against the recovered database.

## G8 — Enrich existing Places

Allow operators to complete metadata for an existing Place using the native workspace and Google-assisted enrichment where appropriate.

Acceptance:

- Preserve the existing Place RDF URI.
- Preserve Event references and unrelated metadata.
- Support review of proposed versus existing values.
- Protect manually reviewed values.
- Handle retries without duplicate Statements or resources.
- Update the quality audit after successful enrichment.
- Verify local JSON-LD/RDF output without external publication.

Events should not require refresh merely because metadata on their existing Place has been enriched.

## G9 — Persistent weekly monitoring reports

Implement a Reports page under Operations, with newest reports first.

Review existing Monitoring::DailyDigest, MonitoringSetting, MonitoringMailer and Health portfolio report infrastructure before selecting the storage design.

Acceptance:

- Weekly reports are generated even when no email mailbox or sender is configured.
- Use the existing daily monitoring scheduler or job entry point.
- Keep Monday–Sunday reporting boundaries in America/Toronto.
- Update the current week's saved observations on successful captures.
- Preserve completed historical weeks.
- Clearly display capture time, scope and stale or missing observations.
- Do not fabricate reports for historical weeks without evidence.
- Provide an explicit manual capture mechanism that does not send email.
- Preserve existing daily digest and weekly pulse delivery semantics.
- Failed email delivery does not destroy or prevent persistence of the report.
- Report generation works without Redis when invoked synchronously through the established task entry point.

Keep this work independently reviewable from native entity-linking changes, preferably in a separate PR based on PR #67 or its current successor.

## G10 — Maintenance reports and notifications

Integrate the Place quality audit into periodic reporting without turning optional maintenance into operational incidents.

Acceptance:

- Display maintenance findings separately from monitored errors.
- Report new, outstanding and resolved incomplete Places.
- Default notification eligibility when ten newly discovered, still-incomplete Place identities accumulate, or when a monthly review is due and unresolved deficiencies remain.
- Make thresholds configurable.
- Distinguish the initial historical backlog from newly accumulated debt.
- Avoid duplicate threshold notifications for unchanged populations.
- Internal reports remain available independently of email.
- Successful external delivery is tracked separately from report creation.
- Failed delivery remains retryable.
- Do not introduce another email provider or scheduler.
- Validate using simulated time and ActionMailer test delivery.

## Execution strategy

Maintain a persistent mission ledger containing one record per goal:

- Status: NOT STARTED, IN PROGRESS, PASS, FAIL, BLOCKED or INCONCLUSIVE.
- Acceptance criteria and implementation commits.
- Exact test commands and actual results.
- Database and RDF evidence.
- Browser observations.
- Remaining limitations and next recovery steps.

For each goal, establish the relevant baseline, implement the smallest coherent change, run focused tests, diagnose failures and repeat until the acceptance criteria are satisfied.

Commit coherent milestones and push recovery checkpoints. If a goal is blocked, document the reason and proceed with independent goals. Do not repeatedly request permission for routine isolated development operations.

Do not weaken existing tests, silently change frozen expectations or count mocked external services as live acceptance.

## Final acceptance gate

After completing the implementation:

1. Run the full Rails regression suite against the final source fingerprint, subject to available environment capacity.
2. Run all JavaScript tests.
3. Exercise representative workflows using running Puma and headless Chromium.
4. Verify migration and recovery reproducibility.
5. Compare relevant RDF, identity and Statement fingerprints.
6. Account explicitly for all changed data in the disposable integration environment.
7. Confirm original evidence remains intact.
8. Produce a consolidated Markdown acceptance report and machine-readable evidence.
9. Document any live-provider, current-PdA or real-worker acceptance still outstanding.
10. Leave PRs unmerged for human review.

Passing tests is necessary but not sufficient. Each completed goal must have direct evidence that its intended behavior works.

Begin with G1 and G2, establish the mission ledger, and proceed autonomously through the remaining achievable goals.