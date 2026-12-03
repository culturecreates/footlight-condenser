# Coordinated discovery and bilingual event import

This is the opt-in ordinary write path. Install migrations `20261130090000`
`20261130100000`, and `20261201220000`. Enable automatic pairing, past-event suppression, or an
active-language mode in the existing Website settings. An extra collection plan
is **optional**; existing sites with none of these options retain their legacy path.

## One DSL-defined inventory and reconciliation workflow

The selected URL List and URI List DSL define the extracted links, supplied keys
and order. Ordinary lists need no per-list JSON plan and no XML wrapper. HTML,
XML, JSON endpoints and existing multi-document/API DSL use the same extraction
runner and fetch/cache services. The collector observes actual fetched documents;
it does not fetch an unused root just to manufacture HTML evidence. Failed or
challenge responses preserve the last good lists. Read-only diagnostics retain
their network-operation restrictions.

The existing correspondence setting defaults to **Automatic**: shared supplied
URI List keys select keyed correspondence, including disjoint keys that need
review. The generic `uri="footlight"` shortcut mints identities from URLs rather
than declaring correspondence; otherwise natural correspondence uses
the post-DSL FR/EN order. Operators may explicitly select natural or keyed mode.
Keyed ambiguity or missing counterparts never silently fall back to positional
matches. Natural comparison does not sort by Dates, title or URL numbering.
Repeated sightings retain provenance without inventing additional Events.
Existing saved explicit traversal plans keep their previous keyed default.

The existing **Check pairing** reconciliation table is also used by ordinary
import. It reports missing counterparts, divergent Dates, ordering disruptions,
ambiguous keys and RDF ownership conflicts. Existing reviewed pair/unpair decisions
apply to this same comparison during reevaluation without fetching again. Unchanged captures preserve
review decisions; changed ordered inventories make them stale and hold affected
rows. A reviewed correspondence cannot override conflicting established RDF
owners. Date discrepancies remain visible QA findings rather than correspondence
keys or automatic association gates. No separate pairing engine or review screen is required.

## Acquisition does not depend on pairing

Every eligible Event URL successfully emitted by the URL List DSL is retained
as a Webpage and queued through the normal `RefreshWebpageJob` and Statement
extraction pipeline. Missing counterparts, shifted ordering, ambiguous keys,
Date collisions and review holds never deny fetching. Successful URL output also
survives a failed URI DSL or another ResourceList's interrupted fetch. Incomplete
collection still preserves last-good published URL/URI lists and reports failure;
its independently acquired Webpages continue progressing.

Newly acquired pages have separate private provisional identities and a persisted
pending flag. They are visible for extraction/review but cannot publish as combined
Events. Existing RDF identities are never replaced with provisional identities.
Selected manually reviewed Statements keep their values, flags and ownership.
Only provisional, unreviewed pages may be attached to a verified existing owner or
a qualified new Event identity. Conflicting established owners remain separate.

After each normal Event refresh, the existing coordinated job reevaluates the
same discovery snapshot using saved per-page Dates and fetch evidence. Review
changes also queue this reevaluation. No ResourceList or Event HTTP read occurs
during reconciliation. A delayed or failed page does not prevent independent
pairs from resolving. Completed extraction is reused for 48 hours while its Event
Source/library configuration is unchanged. Per-page worker admission, retryable
refresh timestamps and idempotent creation protect overlapping or interrupted
jobs. Ordinary cache/fetch retry semantics remain authoritative.

Language-independent Sources can supply independent extraction evidence on a
provisional non-default page without selecting duplicate neutral Statements for
publication. Reconciliation does not refresh, rewrite or manufacture Statements.
Unknown or failed Dates remain QA findings; they neither establish correspondence
nor exclude the Webpage. Source-backed correspondence can be associated before
Dates finish extracting; ordinary publication requirements still apply.
Reviewed Dates conflicting with extraction or past-event evidence prevent past
suppression. Fresh positive past-event receipts remain retryable eligibility
rules, independently of correspondence confidence.

Identity association requires complete collected inputs and source-backed keys,
reciprocal publisher alternates, reviewed correspondence or established shared
ownership. Natural position and equal Dates alone cannot authorize identity
association. The existing natural/keyed table and review journal provide
correspondence and uncertainty findings. The final transaction rechecks
configuration, reviews, current Date evidence and URL/RDF ownership. Non-Event
ResourceLists retain their ordinary class-specific import behavior.

## Optional additional traversal

Only configure behavior the existing DSL does not already describe, keyed by
ResourceList Webpage ID:

```json
{
  "456": {
    "mode": "sitemap_index",
    "sitemap_xpath": "/*[local-name()='sitemapindex']/*[local-name()='sitemap']/*[local-name()='loc']",
    "max_pages": 10
  }
}
```

Unspecified lists execute their DSL once (`dsl`; legacy `single` is compatible).
Explicit `sitemap_index` traversal validates observed same-origin HTTPS XML shards;
numbered pagination retains its `page_parameter`, `next_xpath`, `terminal_xpath`
and `max_pages` contract. Completion and safety limits remain mandatory for extra
traversal. A missing Next link, page cap or guessed filename is not completion.
If the DSL already fetches all required documents, do not duplicate that traversal
in a collection plan. Diagnostic results never authorize an import by themselves.

## Verification status for the DSL-driven workflow, December 1

The isolated Ruby 3.4.12 / Rails 8.0.2 / PostgreSQL 17.12 environment ran the
non-browser regression suite: **3,226 tests / 20,447 assertions / 2 failures /
0 errors / 1 existing ticket-extraction sentinel skip**. The failures exposed
API responses without a headers accessor and an obsolete identity-warning text
assertion. Both were corrected. An affected-file rerun then exposed a test-order
problem: mocking the entire Rails environment could lazily select the production
Redis Action Cable adapter. The production-access tests now mock only environment
predicates, retaining the test configuration key.

**Final regression status: INCONCLUSIVE.** The execution environment disconnected
before the corrected code could be rerun. The later targeted attempt had 49 setup
errors from that adapter selection; those are not passing extraction results.
Do not treat the earlier passing subsets or historical real-data reports as a
final green run of this implementation.

Observed independent checks: **42 JavaScript tests passed**, asset build passed,
eager loading passed, and whitespace checks passed. The coordinated-refresh
subset passed **40 tests / 452 assertions** before the API compatibility fix.

Run after executor recovery with the existing isolated test database selected:

```bash
bundle exec ruby bin/rails test \\
  test/controllers test/docs test/helpers test/integration test/jobs test/mailers \\
  test/models test/presenters test/queries test/scripts test/serializers \\
  test/services test/shared test/tasks test/test_hygiene \\
  test/foreign_key_ordered_fixtures_test.rb
node --test test/javascript/*.mjs
npm run build
bundle exec ruby bin/rails zeitwerk:check
git diff --check
```

Browser tests and the frozen PdA/Cogeco replay were not rerun for this refactor.
Their earlier reports and unresolved publication gates remain separate. No
production/staging writes, publication, merge or deployment occurred.

## Past events are not missing Dates

**Empty Dates, repeated archive dates, an old URL, and sitemap `lastmod` do not
authorize suppression.** A successful fetch must contain separate positive
past-event evidence, without conflicting future Dates.

The implemented Place des Arts adapter recognizes the main Event information
status tags `data-tag="evenement_passe"` (FR) and `data-tag="past_event"` (EN).
It also works on a QA copy of that site.
This marker is separate from Dates extraction; other sites receive no inferred
past status. EN/FR lifecycle disagreement holds the pair instead of excluding it.
Unknown-date pages remain available for review; they are not added to an exclusion
list. Historical `archive_date` values are never read as eligibility evidence.

A small website/URL receipt remembers a confirmed past page even if its Webpage
is later deleted. It is checked again after seven days, on extraction configuration
changes, or through **Check again**. Existing confirmed-past records are archived,
with Statements retained. No automatic deletion occurs. Normal URL/URI publication
omits only these positively confirmed past pages.

Normal reconciliation records non-authorizing evidence from completed Webpage
Statement extraction; it does not perform Date fetches. Explicit QA probes retain
their bounded 100-check/three-minute continuation behavior. No partial inventory
is published. Source/plan/library changes invalidate cached
evidence. Failed/unknown checks are review findings, not successful corroboration;
the operator can retry them immediately. The final transaction rechecks evidence
currency and configuration under locks. Worker loss preserves acquired pages and last-good extraction. The next execution
fails its interrupted receipt and reuses current evidence; retryable individual
refresh jobs continue independently.

## Reversible language mode and integrated QA journey (PR #31)

The Website settings form now provides **Active ResourceList languages**:

- **All configured lists** retains previous behavior (the default for existing sites).
- **One language (website default)** collects and imports only the site's default
  language while retaining the full configured ResourceList plan.
- **Two languages (EN + FR)** collects both and requires auto-pairing enabled.
  Switching back to one language does not delete, archive or reassign existing
  counterpart Webpages, Statements or RDF identities. Reenabling two languages
  reuses those identities and imports only missing counterparts.

The mode is stored in the collection-plan JSON under reserved
`"__language_mode"`; only lists needing additional traversal require entries.
The collector validates the full plan, then filters active languages. A bilingual
mode is rejected unless both languages have lists and auto-pairing is enabled.
Already queued legacy AddWebpages jobs cannot import from an inactive language.
The scheduler issues observations only for active ResourceLists. The full plan and
mode are remapped to copied Webpage IDs when creating a QA copy; a copied website
remains unscheduled, unpublished and in shadow mode.

This mode affects **new discovery/import activity**, not the set of historical
Webpages available for other views or exports. Reverting does not delete or
unpublish existing EN records. A publish-scope language switch would be a
different explicit operation and is deliberately not implied here.

Comprehensive integration regressions in
`test/services/resource_lists/coordinated_refresh_test.rb` exercise both XML
and numbered-HTML collection, same-run `url_xpath=` and `%%RL-URL%%` URI
DSL, identity-preserving FR → EN/FR → FR → EN/FR cycles, repeatable refresh,
confirmed past-event exclusion, missing Dates review and failed-fetch rollback.
The QA-copy and controller tests cover ID remapping and operator settings.

**Local verification required after these new changes:** run targeted tests,
the full Rails suite, JavaScript, build and eager-loading checks. Previous full
Rails success predates this language-mode extension; it does not establish that
these added tests pass. A live QA run still needs to verify real site output,
Artsdata/Databus parity, scheduling behavior and recovery before activation.

## Guarded QA schema upgrade (separate from test DB)

The persistent, development-marked Danse Danse QA copy can predate the
coordinated ResourceList migrations. Locate it through the same audited
wrapper, then inspect the old-schema state without creating or changing data:

```bash
bash script/upgrade_danse_danse_qa.sh --status
```

The script only accepts the unique local `dansedansetest-ca` shadow QA copy,
requires a clean pre-migration schema, and refuses partial or drifted states.
It never targets a branch `*_test` database. The separate explicit `--apply`
mode requires `--confirm "MIGRATE dansedansetest-ca"`, a successful,
verified private `pg_dump -Fc` archive, and then runs only migrations
`20261130090000` and `20261130100000` via a checked preboot Ruby entrypoint.
No `db:migrate`, schema load, reset, implicit repair, or rollback is used.
A backup archive and SHA-256 checksum remain in
`tmp/danse-danse-qa-backups/`; do not commit or upload that backup.

`--apply` is intentionally a separate, operator-authorized action. It must
not be executed during an ordinary diagnostic, test run, or by this assistant
without the user's explicit approval. Follow with
`bash script/run_danse_danse_qa.sh --status` and the regular live acceptance
only after the migration result is reviewed.

## Original Danse Danse baseline JSON and parity regression

The guarded QA wrapper verifies the selected local development database and
the original/QA relationship, then saves the original Danse Danse Website's
Source DSL, Webpages, RDF identities, Statements and caches as a private,
timestamped JSON in the ignored tmp/danse-danse-parity/ directory:

    bash script/run_danse_danse_qa.sh --snapshot

The file has mode 0600 in a 0700 directory. It contains actual Source DSL
and cached Event content; do not commit, upload, or share it. No DB writes
or jobs are performed by the exporter.

To select the latest local JSON and replay it in the existing branch-isolated
test database (never the persistent QA database):

    bash script/run_danse_danse_snapshot_matrix.sh

The opt-in test reconstructs dansedanse-ca from JSON in a test transaction,
then creates dansedansetest-ca through Websites::CreateTestCopy. Comparisons
remap Source/Webpage IDs and the hashed QA RDF URI identities, preserving
selected/manual Statement flags and historical Event values. Simple
seedurl string substitution would be incorrect. The companion virgin-copy
integration regression exercises single → bilingual → single → bilingual →
all → bilingual, past-event exclusions and repeated refresh.

## Local production-snapshot acceptance preparation (not live acceptance)

The local DB restore and cache audit are **offline QA utilities**, not part of
normal coordinated refresh or a replacement for independent live extraction.

1. An authorized operator obtains complete Condenser and Wringer
   \`pg_dump -Fc\` files separately. Never commit dumps or fixture HTML.
2. Run the **read-only preflight**:
   \`bash script/restore_acceptance_snapshots.sh --condenser /private/condenser.dump --wringer /private/wringer.dump --tag pda_qa01 --status\`
3. After inspecting the exact local targets, explicitly run:
   \`bash script/restore_acceptance_snapshots.sh --condenser /private/condenser.dump --wringer /private/wringer.dump --tag pda_qa01 --confirm "RESTORE QA pda_qa01"\`
   Existing databases are refused. No DROP, migration, or network fetch is
   performed; only new local DBs are created. The restored Condenser working
   copy has schedules and monitoring disabled and environment set to
   development. Do **not** start background workers or publishing on it.
4. Review schema/migration compatibility before using this application on
   a snapshot. The restore script deliberately does **not** auto-migrate.
5. With an installed matching Ruby/PG environment, run the read-only quality
   audit (no refresh or export):
   \`RAILS_ENV=development PGHOST=/var/run/postgresql PGPORT=5433 FOOTLIGHT_CONDENSER_DB_DEV=footlight_condenser_acceptance_pda_qa01 bundle exec ruby script/audit_acceptance_cache.rb pda_qa01 placedesarts-com\`

The audit selects initial **publishable RDF identities using the actual
EventsController.publishable_events API**, inspects all stored Event language
counterparts for those identities, and looks up their cached Wringer HTML
by exact URL/raw-escaped cache key. It reports only aggregate coverage:
presence, HTTP status, byte-size outliers, structural signals and challenge
evidence. Its \`candidate\` result means *plausible historical HTML*, not
confirmed extraction parity or a current-source success.

Historical caches are never admitted as fresh ResourceList receipts.
QA isolation namespaces the current Distillator cache separately; restoring
Wringer alone does not automatically make those pages available to the QA
fetcher. A **separate offline replay adapter/runner** is still required before
performing the full FR-only / EN-only / bilingual / reversed-default matrix
without live network calls. The original publishable identity set must remain
fixed throughout that matrix even if later publishability changes.

## Rate-limited real-site QA fetching

Real-site acceptance runs can opt into `ResourceLists::QaFetchPacer`
(default fixed 2-second minimum spacing between request starts to the
same HTTPS origin; 80 requests maximum per pacer instance). Pass the
pacer explicitly to `CoordinatedRefresh.call(website: unscheduled_qa_copy,
qa_pacer: pacer)` to pace ResourceList document requests and independent
Dates probes together. No normal production scheduling, DSL, or legacy cache
path is changed. The QA-copy guard rejects non-copy/scheduled websites.

The pacer stops **without automatically retrying** on HTTP 429, 403, or
503 with Retry-After; it records the supplied Retry-After value. HTTP
5xx/network errors without rate-limit direction are counted as failures and
the existing fetch-verification gate rejects their results. A pacing stop
fails the import before list publication; it must not become a false
`undated`, confirmed-past exclusion, or apparent FR/EN parity result.
Challenge pages returned with HTTP 200 are not necessarily valid Event HTML:
freshness checks and DSL/Date evidence are still required, and a suspicious
200 response requires review. No CAPTCHA solving, proxy rotation, identity
masking, or automated bypass is performed.

The existing 3-minute/100-probe per-job limit makes multi-batch processing
normal for large Place des Arts inventories. In paced QA, the existing
five-second automatic follow-up scheduling is deliberately disabled:
otherwise follow-up workers would run **unpaced**. A future checkpointed
acceptance runner must explicitly resume with a new capped pacer while
reusing the persisted Date/exclusion evidence. This opt-in pacing is
transport protection, **not** the complete automated Cogeco/PdA runner
or independent Price/Location extraction.

## Default-language transition and optional Price regression checks

The regular Event Source selector allows the neutral language (`language=""`)
only on the Event Webpage matching `Website.default_language`. The ResourceList
language mode controls list discovery separately. In bilingual mode, switching
the default from FR to EN changes future extraction eligibility but **does not
retire already selected FR neutral-property Statements**. An EN refresh may
therefore leave *both* FR and EN selected neutral Statements under one RDF
identity. This is an export correctness risk, not automatic evidence that a
published JSON-LD graph changed: duplicate identical triples may be deduplicated
by the graph layer. The read-only `NeutralStatementOwnershipAudit` reports
collisions for Dates, Price and Location by RDF Event identity, without
publishing or changing the selected flags. Regression tests cover this
risk, but no automatic ownership transfer or export migration is authorized.

The focused default-language regression now also uses the real
`JsonldGenerator.load_all_statements` and `build_graph` paths to check an
Event before and after switching the default. Identical FR/EN selected Dates
collapse to one RDF value; different Dates remain two distinct values, while
the separate `Resource`/ownership checks flag duplicate selected neutral
properties. This is an isolated test-DB exercise, not a live production
publication or an automatic data fix. The production export pipeline retains
its existing behavior pending parity approval.

A selected, successful Price cache `[]` is a **known empty Price** for
parity purposes. Both languages successfully returning `[]` agree;
`[]` versus a numeric Price disagrees. A missing Statement, failed
extraction, malformed cache, or unselected Source remains **unknown**, not
an empty Price. A real-site FR/EN QA acceptance check must retain
independent fetch provenance rather than comparing shared bilingual cache.

## Real Danse Danse snapshot: independent language parity

The guarded `bash script/run_danse_danse_snapshot_matrix.sh` now also
reads the locally captured original Website JSON (22 Webpages / 102 Sources /
396 Statements in the first user-provided capture), separates saved Event
Webpages into FR/EN, and prints a **value-free diagnostic JSON** labeled
`Danse Danse saved bilingual parity:`. Its `SnapshotLanguageParity`
service reports the stored bilingual-pair count, EN/FR Event counts,
observed invariance/coverage for Dates, Price and linked Location, and a
sorted complete Event fingerprint multiset comparison. No chronological or
ResourceList positional alignment is assumed.

The per-property `coverage_reasons` breaks down each language's Event
Statements into `usable`, `no_statement`, `source_not_selected`,
`statement_not_selected`, `multiple_selected_statements`,
`statement_not_ok`, and `invalid_or_empty_cache`. It emits counts
only, no private values or URLs. In particular, 8/8 existing EN/FR RDF
pairs do not imply that 8/8 English counterparts have refreshed, selected
Date/Price/Location evidence.

The report status is `consistent` only with sufficiently many verified
stored pairs, complete neutral-property values and matching inventories;
`insufficient_evidence` means missing or contradictory source coverage
(e.g. few paired Event Webpages, absent Price, unresolved Place links);
`needs_review` indicates inventory or identity issues despite available
invariants. **Do not interpret insufficient saved data as live discovery
failure, and do not rewrite Event identities to force a match.** The test
asserts the report is valid and counts are truthful, not that an arbitrary
historical snapshot must have 100% coverage. The original-clone/history
regression remains mandatory and unchanged.

## Combined Event fingerprint: Dates + Price + Location

For a fully refreshed FR inventory and EN inventory, compare **whole
per-Event** fingerprints, never ResourceList positional alignments:
sort Dates within each Event, normalize numeric Price as a sorted multiset
(retaining repeats), and resolve linked Location to its URI(s) rather than
comparing translated venue labels. Sort the resulting Event fingerprints
before comparing FR/EN multisets, retaining duplicate fingerprints.

The `BilingualPropertyAudit.compare` diagnostic accepts
`properties: %w[Dates Price Location]` and reports composite agreement,
missing values, unmatched fingerprints and duplicates. Agreement of the
three independent *property* multisets is not enough; a combination of
Dates, Price and Location swapped between events is detectable only
through the combined fingerprint. Missing linked Place URIs, unresolved
or ambiguous selected Statements and invalid Price/Dates fail closed.
Matching fingerprints support **language-inventory parity**, not
unique EN/FR identity decisions: events may share all three values.

The default two-property API stays unchanged for existing tests and
callers. Full three-property comparison is explicitly selected while
source coverage and invariance are reviewed per website.



`ResourceLists::BilingualPropertyAudit` compares selected, valid Event
Statements using properties observed to agree in existing vetted EN/FR
pairs. The initial candidate list is **Dates** and **Price**. Footlight
`Price` is a numeric scalar or a numeric array; it is **not** an Offer
object. Numeric normalization treats `17`, `17.0`, and `[17]` equally,
and compares array values as sorted multisets (duplicates matter).
Missing, invalid, or unselected values are reported as incomplete, never
silently discarded. A learned invariant requires two or more complete
stored bilingual pairs; observed equality is evidence for regression
parity, not authority to associate two previously unpaired URLs.

This read-only diagnostic complements the fresh FR-only/EN-only
`LanguageRefreshParity` receipt checks and does not replace independent
Event Dates and URI-key verification prior to an import.

## Refreshed single-language Event and Dates parity

When both FR and EN have actually been refreshed from complete, independently
collected ResourceLists, the number of current Event candidates and their
ordered normalized Dates should match. The new
`ResourceLists::LanguageRefreshParity` comparator evaluates **two actual
`imported` single-language refresh receipts**, not only the Website's
`default_language` flag or the total number of retained Webpages. The
receipts must belong to the same Website and be fresh and reasonably close
in time. Captures with held candidates, missing/invalid Dates, incomplete
discovery, stale evidence, or different confirmed-past exclusions cannot pass.

It compares both the fully sorted date sequence for the entire language
inventory and the multiset of *per-Event* ordered Dates lists. Equal total
Dates alone is insufficient (two events could redistribute performances).
This is a **completeness/parity check**, not proof of correspondence:
reviewed or unambiguous natural/keyed correspondence and EN/FR Dates are still
required by the automatic pairing gate. A one-language source with no proven English
inventory cannot be declared bilingual-ready by just flipping its default.

A deterministic virgin-clone integration test now runs FR-only then EN-only
refreshes after the bilingual import and compares the resulting receipts.
Focused unit tests cover unequal counts, missing Dates, per-event date
redistributions, stale/partial receipts and mismatched exclusions. The
original real-data JSON configuration matrix remains separate from this
synthetic-network functional test.

For originally one-language websites, the matrix also toggles the QA copy's
`default_language` between `fr` and `en` while retaining `single` mode.
The active ResourceList changes, but existing Event Webpages, historical
Statements and RDF identities must remain unchanged through repeated
`fr → en → fr → en → fr` transitions. This is a useful **asymmetric
baseline test**: it checks reversible language selection even though the
original site does not contain pre-vetted counterparts. It cannot certify
that the alternative language's Event URLs, independent Dates, or RDF
pairing identity are correct. Those still require fresh source evidence
and separately gated import tests.

The opt-in original-snapshot test additionally checks a **configuration matrix**
over every captured ResourceList: `single`, `bilingual`, and `all`
language modes, automatic pairing on/off where valid, confirmed-past
exclusion on/off, repeated reversible transitions, and invalid bilingual
pairing settings. After every setting change, it compares the copied
historic Sources, Webpages, RDF identity mappings, Statements/caches, and
the untouched original to the baseline. These are **configuration and
preservation tests**, not live collection or import assertions. The
temporary `mode: single` configurations verify plan validation only; they
must not be interpreted as evidence that the real Danse Danse pages are
XML sitemaps.

Replay fails closed on unsupported cross-Website references, malformed or
oversized inventories and identity inconsistencies. Database JSON does not
capture live HTTP bodies: dynamic pagination, live selectors and independent
EN/FR Dates still require their own captured HTML and site-specific tests.

## Virgin Danse Danse lifecycle regression in the isolated test database

The automated integration regression creates a minimal `dansedanse-ca`
source, clones it through the production `Websites::CreateTestCopy` service,
and configures the fresh, unscheduled `dansedansetest-ca` copy for ResourceList
discovery. It exercises the actual coordinated import, bilingual URI-key
pairing, confirmed-past exclusions, FR → EN/FR → FR → EN/FR transitions,
and unchanged replay. All network responses and independent Dates are
deterministic test doubles; no live Danse Danse request is made. The
transactional test database is selected by the existing safe script:

```bash
bash script/run_local_tests.sh -- \
  test/services/resource_lists/danse_danse_virgin_copy_lifecycle_test.rb \
  test/services/websites/create_test_copy_test.rb
```

This tests a fresh clone automatically on every run. Existing Event URI
clone preservation remains covered by CreateTestCopy's dedicated tests;
mixing those historical hashed URIs with new URL-key-minted identities
would be an invalid fixture. The persistent QA database is optional for
**live** acceptance of pagination and site-specific Dates; it is not an
input to this regression and does not need to be reset.

## Inspect live QA configuration before enabling auto-pairing

With the isolated Danse Danse QA schema upgraded and confirmed `READY`,
inspect the stored ResourceLists, selected URL/URI/RDF Class DSL and language
specific Dates Sources **without changing the Website or fetching the site**:

```bash
bash script/run_danse_danse_qa.sh --inspect
```

This returns the existing ResourceList Webpage IDs, URLs, RDF identities,
selected Source IDs/DSL, Dates Source IDs, plan and configuration flags,
and basic source-count checks. It does **not** create a plan, overwrite
legacy URI identities, select new sources, or enable auto-pairing. Review
these facts before proposing the Danse Danse site-specific dynamic plan.

## Automated live Danse Danse QA acceptance (read-only)

Once the isolated `dansedansetest-ca` Website has a reviewed bilingual
`resource_list_refresh_plan` (`__language_mode=bilingual`) and
`auto_pair_events=true`, a single command can check the actual source pages:

```bash
# From the project root with the nonproduction QA environment/database selected.
# Automatically identify exactly one matching QA copy among local PostgreSQL
# databases on ports 5433 and 5432; do not run Rails or fetch the live site:
bash script/run_danse_danse_qa.sh --status

# When READY, run the same verified selection and perform the live preflight:
bash script/run_danse_danse_qa.sh

# Optional only if multiple QA copies exist or a different port is used:
bash script/run_danse_danse_qa.sh --db LOCAL_QA_DATABASE --pgport LOCAL_PORT
```

The shell wrapper discovers the unique eligible local database by inspecting actual
Website rows for `dansedansetest-ca` linked to `dansedanse-ca`, shadow mode,
unscheduled state, and development metadata. It tries local ports 5433 and
5432 (or the explicitly supplied port), refuses production/test databases,
and fails without running Rails if none or several match. `--status` performs
read-only local metadata checks without network fetching or Rails loading.
Selection does not change the database or create a QA copy. `--locate` returns the verified local database and port without requiring the new feature schema; it is intended for a separate reviewed schema-upgrade procedure, not for accepting an unready QA copy. Before printing
`READY` or loading Rails, the wrapper checks the required Website columns,
coordinated-refresh tables and migration receipts (`20261130090000` and
`20261130100000`). A restored QA database can contain the correct website but
lack this new schema: that is reported as `NOT READY`, with the missing items
listed. **No automatic migration or schema reload is attempted.** Updating the
persistent QA schema is a separate reviewed operation, not part of the live
preflight. The wrapper
also requires the existing linked, unscheduled
shadow QA copy. It never changes Website configuration, Statements, Event
Webpages, or queues an import. A live fetch may update the shared fetch cache.

The check uses the *new* bounded `DynamicDiscovery` collector, not the
older contiguous-configured-pages preflight. It requires a complete navigation
proof, an EN and FR Event URL for each proposed RDF identity, no conflicting
stored identities, and independently extracted **complete matching Dates**.
For the initial small pilot, discoveries over 60 Event URLs are blocked for
review rather than silently sampled. It outputs JSON counts and per-pair
evidence, returning exit status 0 on `passed` or 1 on `blocked` /
`needs_review`. The report does **not** claim that missing counterparts
were imported, nor does it test the write lifecycle on the live QA database.

The reversible FR → EN/FR → FR → EN/FR write lifecycle and failure recovery
are exercised in the branch-isolated Rails tests. In the PR #31 worktree run:

```bash
bash script/run_local_tests.sh -- \
  test/scripts/run_danse_danse_qa_test.rb \
  test/services/resource_lists/danse_danse_qa_acceptance_test.rb \
  test/services/resource_lists/coordinated_refresh_test.rb \
  test/services/websites/create_test_copy_test.rb \
  test/controllers/coordinated_resource_list_refresh_test.rb
```

This newer acceptance checker and the reversible-mode changes were added
**after** the earlier 3,089-test successful regression and must be rerun locally
before QA is considered verified. It is not a deployment or activation gate
without a reviewed real-site report and output parity evidence.

## Place des Arts: concrete configuration for website 114

The operator-provided starting state has two French lists:

| Webpage | Language | Existing URL | Resource identity |
| --- | --- | --- | --- |
| 43997 | fr | `/sitemaps-1-section-event-1-sitemap-p1.xml` | `footlight:placedesarts-com_calendrier0` |
| 213113 | fr | `/sitemaps-1-section-event-1-sitemap-p2.xml` | `footlight:placedesarts-com_calendrier1` |

Selected French Sources are URL List **4600**, URI List **4601**, and shared
Dates **10241**. English Title **1284** currently follows a language-link selector
that is absent from the current page. Source 10241's global array/time filter does
not recognize English `8:00 p.m.` clocks and can also consume unrelated `h6` text.
Neither problem means the event is past.

`ResourceLists::PlaceDesArtsRecipe` provides tested Source DSL and a plan. It does
not alter the site automatically. In a QA copy first, the two existing list records
can be repurposed, preserving their ResourceList identities:

| Webpage | Language | Index URL |
| --- | --- | --- |
| 43997 | fr | `https://www.placedesarts.com/sitemaps-1-sitemap.xml` |
| 213113 | en | `https://www.placedesarts.com/en/sitemaps-1-sitemap.xml` |

Use the selected French URL/URI Sources unchanged. Configure EN URL List with
`URL_LIST_DSL`, EN URI List with `ENGLISH_URI_DSL`, and an EN RDF Class Source with
`manual=Event`. Select their corresponding Statements on the EN list and deselect
its obsolete FR list Statements; keep their history. The English URI DSL uses
each sitemap row's declared French alternate when present, preserving the original
French slug identity despite translated English slugs. English-only entries retain
their own proposed identity; they are not guessed into pairs.

Use `DATES_DSL` as the reviewed replacement for Source 10241 and an EN-specific
Dates Source, with the existing `xsd:dateTime` property. It extracts complete
`sb-performance__infos` rows, ignores empty JS templates/header duplicates and
related-event cards, and aborts incomplete rows. Use `ENGLISH_TITLE_DSL` for Source
1284, extracting the English page's own metadata directly. Review normal language
source selection for the remaining Event properties before publication.

Save the plan returned by:

```ruby
ResourceLists::PlaceDesArtsRecipe.plan(french_list_id: 43997, english_list_id: 213113)
```

Enable automatic pairing and confirmed-past-event suppression, then use **Refresh
ResourceLists and import events**. QA copies have different IDs: use their mapped
list IDs and normal QA identity rewriting. To return to one language, configure the
remaining language's actual lists and a matching plan; existing event identities
and counterpart records are preserved. This workflow does not delete counterpart
history or automatically repair conflicting pre-existing RDF identities.

No local operator database, staging or production website was changed in this work.

## Executed source acceptance, November 30

Read-only retrieval of the two robots-advertised indexes found **five Event shards
per language**, rather than the two configured French shards. Controlled replay
of all ten captured XML bodies through the real collector and existing DSL produced
2,140 FR and 2,142 EN candidate URLs, with 2,050 common proposed keys. These are
discovery counts, **not counts of upcoming events or approved pairings**.

On captured current EN/FR event pages, the scoped Dates DSL independently normalized
both schedules to `2027-03-27T20:00:00-04:00`. The captured old French event had no
performance rows and the separate explicit past-event status. This acceptance
does not claim that every candidate's Dates were checked or that any live import,
publication or migration qualification occurred.

## Regression verification

Executed with Ruby 3.4.12, Rails 8.0.2 and a dedicated PostgreSQL 17.12 test
database. The full Rails regression run completed **3,073 tests / 19,665 assertions**
with zero failures/errors and the existing single ticket-extraction sentinel skip.
JavaScript: **42 passed**. Asset build, eager loading and whitespace checks passed.
The final focused run passed **197 tests / 2,471 assertions**, with zero failures,
errors or skips. Controller/job/collector/lifecycle tests cover the final
localized English past-status rule, review holds, identical archive dates,
resumable evidence, direct refresh entry points and transition snapshot guards.
The repository's existing test/schema guards were retained. The historical UI
inventory tests used an actual checkout of upstream `main` at `fde44ce` as their
required reference tree.
