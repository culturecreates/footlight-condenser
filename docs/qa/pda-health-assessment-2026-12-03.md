# PdA saved-evidence Health assessment — December 3, 2026

## Current status after executor recovery

The environment returned with an older workspace snapshot. The committed A+B integration head `4a552c2` was restored and tested using the existing Ruby/PostgreSQL installation and a newly created disposable PostgreSQL 17 database. The full guarded suite passed **3,452 tests / 21,883 assertions / 0 failures / 0 errors / 1 existing skip**; JavaScript passed **42/42**. The restored focused Health/cache run passed **98 tests / 441 assertions**.

The reducer was then corrected to retain unselected reviewed Statements on retained Webpages. The regenerated dataset has **432 Events, 513 Webpages, 4,997 Statements, 82 Sources**, including **3,264 reviewed Statements / 1,296 unselected reviewed Statements**. All 194 current Events remain. Actual reduced-data Health acceptance passed **5 tests / 33 assertions** with unchanged identities and saved Statements; preparation tests passed **14/14**. No runtime or export policy changed after the full-suite run.

The explicit proposed invalid-Dates publication contract was rerun: **4 passed / 1 failed** (C4), with no errors or skips. This known policy failure remains visible and unresolved. Complete live Shadow qualification and real bilingual/publication parity remain unverified.

The sections below preserve the earlier interruption ledger; this recovery section supersedes their execution and unselected-history blockers.

## Earlier scope and interruption status

This independent draft adds persisted-configuration readiness and selected saved-ResourceList URL comparison to Website Health. It does not fetch, evaluate extraction DSL, reconcile identities, change publication rules, or alter reviewed Statements. Event Health retains its existing scope. This is PR B; fetch/cache infrastructure belongs to PR #40 (PR A).

The executor failed during final verification. A recovery checkpoint preserved source, tests and preparation scripts through GitHub. The reconstructed final tree has **not** been executed. Earlier observed passes below are evidence for the earlier local versions, not a passing verdict for this head. No live PdA acceptance or Artsdata parity is claimed.

## Readiness contract

- Auto-pairing requests EN and FR prerequisites independently of the configured single/all discovery mode.
- Report missing Event ResourceLists and selected Title, Dates, Location-or-VirtualLocation templates per required language. A neutral template can satisfy a shared requirement; exact-language templates take precedence.
- Multiple selected eligible templates remain ambiguous. No winner is selected and no selection is changed.
- Validate required ResourceList templates in their owner Website context, including externally owned discovery lists.
- Empty DSL, unresolved library references and invalid fixed discovery-class declarations are configuration problems. This is structural inspection, not execution or full DSL semantic validation.
- Both languages configured is `configured_unverified`, never independently verified extraction, correspondence, import or publication authority.
- A single-language restriction with pairing requested is separately visible. Configuration findings do not gate webpage acquisition.

## Saved inventory contract

Selected saved ResourceList Statements provide a measurable URL set even without a verified new discovery receipt. This saved set does not replace independently captured publisher evidence in the five health dimensions.

Compare exact eligible URLs with all acquired Event webpages, independently of correspondence or publishability. Count duplicate sightings once. Distinguish missing saved data from a valid empty list and partial inventory from a complete denominator. Retained usable content remains measurable after a failed latest attempt, with its status and timestamp visible. Inactive-language pages remain retained, rather than being reported as unexpected acquisitions.

Reuse existing discovery class/value normalization and evidence-backed historical eligibility. Current/future or uncertain reviewed Dates protect pages against exclusion; incomplete bounded evidence cannot establish absence of protected Dates. Compact and full RDF identifiers normalize for logical resource counts; pending identities are not confirmed combined Events.

## Immutable-input audit

No database dump was rewritten or restored over an existing database. Inspection streamed selected table COPY data using PostgreSQL 17 pg_restore; dump SQL was not executed by the inspector.

| Input | SHA-256 |
| --- | --- |
| condenser-staging.dump | 7d604e113e2124785d2304c9fa73445e6c5f0a97f6adf5abaacfca765dd63ba1 |
| wringer-selected-cache.csv.gz | 93f50223a87bcaf6e1334e19e81fa9fb0b6c945eebd4fb73b192565de962bb71 |
| Console November 28 export | ba57f608255807bf14c62deee3f9e9eebb45c72a77f19e23deedefff1a07b627 |

The original snapshot predates auto_pair_events and current exclusion/Health receipt tables. Historical configuration and receipts must not be invented.

| Candidate group | Matched dump Events | Safe fixture omissions | Retain ambiguous | Retain current |
| --- | ---: | ---: | ---: | ---: |
| Archive date 2027-09-04 | 417 | 406 | 11 | 0 |
| Archive date 2027-07-10 | 149 | 145 | 4 | 0 |
| Total | 566 | 551 | 15 | 0 |

All 566 had unique matched dump identities and matching Console/dump archive dates. They remained active with future archive dates as of December 3. Archive-date clusters were leads, not historical proof.

The 551 safe omissions required a unique PdA match and a positive publisher historical marker in the Event's own-language HTTP-200 cached HTML: immediate child of info__wrapper with the historical data-tag. Current/future Dates, uncertain reviewed Dates and established bilingual ownership prevent this classification. A separate Nokogiri XPath countercheck corroborated all 551. HTTP-404 rows containing retained HTML were not treated as successful current fetches. Missing Dates alone never authorized omission.

498 candidate URLs were exact members of selected saved ResourceLists; 68 were absent. All 566 had declared English alternates, but the staging snapshot contained no established English sibling ownership for these identities. Slug correspondence and declared alternatives are evidence, not permission to merge RDF identities.

The per-Event CSV and JSON summary were delivered separately as private artifacts. Re-run the audit before reduction: the recovered script now binds the generated CSV checksum in its summary.

## Observed reduced fixture

The earlier generated private fixture had 432 Events: 543 audited identities omitted and eight historical representatives retained, including both archive groups, listed/unlisted cases and the selected optional extraction problem. All 15 ambiguous candidates and all 194 current Events remained. The publication requirement count was 154 current resources met, 40 current resources missing a requirement. There were no invented historical exclusion receipts.

There were 428 selected saved-list URLs, zero fixture-induced missing URLs, and four additional acquired URLs. This is a deliberately reduced fixture inventory, not a claim that the source snapshot had no gaps. Original provenance retained 57 exact missing URLs and 69 additional acquired URLs (963 saved-list URLs versus 975 acquired Events).

The earlier fixture had 513 total webpages, 3,701 retained necessary/reviewed selected Statements and 82 Sources. The final local regeneration preserved all Source DSL exactly and checked algorithm SHA-256 values. It was not durably attached before the executor failed. An earlier masked-DSL intermediate must **not** be substituted for that fixture.

### Recovery limits

The recovered reducer is a draft until regenerated and rerun against the immutable inputs. Its current scope retains selected Statements, including selected manually reviewed Statements; it does not yet guarantee preservation of every unselected reviewed historical Statement. Extend and verify this before treating the reduced fixture as a general reviewed-history acceptance dataset. Do not use the reducer on application databases.

The archived fixture's old summary lacks the new CSV-checksum binding. Re-run audit and generation into new private output paths. Do not bypass the checksum guard or change expected results to obtain a pass. Do not commit dump-derived private fixture contents without a separate sensitive-data review.

## Verification ledger

All Rails commands below were run through the guarded local runner on new disposable PostgreSQL 17 test databases. No production or staging connection was used.

| Observed execution | Tests | Assertions | Result |
| --- | ---: | ---: | --- |
| Existing focused Health/ResourceList/backlog baseline | 114 | 998 | PASS |
| Python preparation tests | 11 | — | PASS |
| Earlier reduced-data and activation tests | 8 | 50 | PASS |
| Earlier full PR B suite before readiness additions | 3430 | 21796 | PASS, one existing skip |
| Latest completed focused readiness/saved-inventory run | 100 | 520 | PASS |
| Proposed readiness/publication contract | 5 | — | 4 PASS, 1 FAIL |
| Final PR B full suite | — | — | Interrupted; no result |
| Recovered final source/test tree | — | — | NOT RUN |
| Combined PR A + PR B workflow | — | — | NOT RUN |

The explicit failing contract is C4: nonempty invalid saved Dates currently satisfy the existing publication-requirement policy. It is recorded in test/contracts/pda_health_readiness_contract.rb, an opt-in requirements test, not silently skipped or accepted. Correcting publication policy requires its own reviewed compatibility decision; this Health change leaves exports unchanged.

Some earlier local dataset/activation test files were not recovered when the executor failed. Their earlier results remain historical observations, not reproducibility claims for this branch. Recovered runtime tests, pure-Python audit/preparation tests and explicit proposed contract are committed; regenerate the private fixture and restore the full dataset loader/Health cases before final acceptance.

### Reproduction commands

Use new private output paths and local copies of the immutable inputs. No command below contacts a publisher.

```sh
python3 script/qa/audit_pda_cleanup_candidates.py --help
python3 script/qa/prepare_pda_health_data.py --help
python3 -m unittest discover -s test/scripts -p pda_health_preparation_test.py
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55437 \
  --db footlight_condenser_pda_health_qa_test -- \
  test/services/health test/controllers/health_controller_test.rb
bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55437 \
  --db footlight_condenser_pda_health_qa_test -- \
  test/contracts/pda_health_readiness_contract.rb
```

The loopback database must first be newly created and loaded with the repository schema under the guarded-runner rules; TCP reset is prohibited. Adjust only the owned local port/database, never point these commands at a valued application database. Verify actual controller test paths in the resumed checkout.

## Remaining acceptance gates

1. Restore a usable executor and verify recovered source syntax, Python scripts and focused Rails tests.
2. Regenerate audit and fixture from original immutable inputs, preserve all necessary reviewed history, restore isolated fixture loading and run actual Health assessments on the reduced dataset.
3. Run the final broad guarded suite on each PR and on the separate A+B integration branch.
4. Keep C4 visible until publication-policy compatibility is explicitly reviewed.
5. PR #40 removes the reproduced collision/history blockers but does not establish complete live Shadow parity. Native/internal controlled XML capture is the executed boundary.
6. Do not run live discovery, automatic pairing or refresh-triggered backlog acceptance until the applicable P0 regressions pass on the integrated head.
7. Complete real-data bilingual lifecycle and published RDF acceptance separately; this work grants no merge, deployment or publication approval.

## Recovered reproducible saved-evidence entry point

The entry point refuses an existing output directory, checks the guarded local database before writing output, hashes immutable inputs, regenerates the 566-row audit and checksum-bound reduced fixture, runs preparation tests, then executes the real Health contract against transactional fixture copies. It never resets the database or contacts a publisher. Missing input is an error, never an empty extraction or skipped assertion.

```sh
bash script/qa/run_pda_saved_health.sh \
  --dump /private/condenser-staging.dump \
  --cache /private/wringer-selected-cache.csv.gz \
  --console /private/console-events-2026-11-28.txt \
  --output-dir /private/new-pda-health-results \
  --db footlight_condenser_health_resumed_test --pgport 55438
```

Use the already initialized, owned local test database; see the guarded runner for schema/extension requirements. This is saved-evidence Health acceptance, not live discovery/pairing/publication acceptance.

The regenerated fixture SHA-256 is `cafaecce32b3727faf7c667ce42ee4fe68ac16808435f4b7ae60a8234b3d6366` (3,132,813 bytes). No dump-derived fixture is committed. The original dump's 2,925 unselected reviewed Statements were inspected; 1,296 belong to retained Webpages and are preserved byte-for-byte in saved cache/status/selection data. Unselected values do not become selected requirements.
