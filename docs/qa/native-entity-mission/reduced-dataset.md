# PdA reduced QA dataset

This is an operator-authorized fixture reduction, not an expiration classifier or permission to delete operational Events. The immutable original cluster/dump and frozen published RDF remain the original acceptance evidence.

The recovered snapshot has 418 PdA Event webpages in the 2027-09-04 group and 151 in the 2027-07-10 group (569 total, rather than the earlier Console counts 417/149). Dates are read from UTC `timestamp without time zone` storage and grouped in America/Toronto. These groups coincide with UTC dates in this snapshot. No extra Events are removed by RDF identity or fuzzy URL matching.

The previous transient operations database did not survive restart. Reconstruct a disposable staging copy from `footlight_condenser_acceptance_pr31_original`, quarantine its Website scheduling/monitoring, and migrate it with the offline network guard. Preserve old runtime preservation evidence separately; it does not describe this newly reduced dataset.

`script/native_entity_mission/reduce_pda_qa.rb` accepts only explicitly named QA databases on loopback ports 55449/55450. Run `plan` before `apply`, with distinct private manifest paths. It records each omitted Event/URL/identity and Statement ID, verifies all surviving rows of every public table, checks foreign keys and known unenforced references, and rolls back unintended differences. Audit receipts are retained with nullified live references if necessary. Unreviewed direct dependency paths and retained preprocessing policies referencing omitted inputs fail closed.

Shared entities, all Sources, cached documents, ResourceList pages and their Statements are preserved. The manifest explicitly distinguishes intentionally omitted URLs from missing evidence; the unchanged full XML inventories are not suitable for ordinary acquisition into this reduced fixture. There is no new production exclusion or automatic archival rule.

Example commands (installed runtime PATH/LD_LIBRARY_PATH required):

```sh
export PGHOST=127.0.0.1 PGPORT=55449 PGUSER=agent
export MISSION_DATABASE=footlight_condenser_native_reduction_stage_qa
export MISSION_SOURCE=$(git rev-parse HEAD)
ruby script/native_entity_mission/reduce_pda_qa.rb plan /PRIVATE/plan.json
ruby script/native_entity_mission/reduce_pda_qa.rb apply /PRIVATE/baseline.json
```

Dump/restore the reduced database into a fresh isolated PostgreSQL 17 cluster/database to reclaim table allocation. A normal DELETE does not reclaim filesystem allocation. Check the restore against the manifest before retiring the temporary staging clone:

```sh
export PGPORT=55450 MISSION_DATABASE=footlight_condenser_native_reduced_qa
ruby script/native_entity_mission/reduce_pda_qa.rb verify /PRIVATE/baseline.json
ruby script/native_entity_mission/reduce_pda_qa.rb preserve /PRIVATE/baseline.json
```

`verify` requires exact restored rows and sequence values. `preserve` compares retained baseline IDs, allowing new synthetic records and advancing sequences, while protecting every retained baseline row and checking references. Tables without ID columns are compared exactly. Use this manifest for subsequent reduced-dataset preservation checks; do not compare the reduced population to the full original and label intentional omissions as regressions. This fixture does not establish original-vs-published RDF parity.

## Executed result

PASS on December 11, 2026. Machine-readable evidence: [reduced-dataset-results.json](reduced-dataset-results.json). Reduction implementation remote commit c835e4be389a49e64aa033b58ad733a8345ebe11 and local 5f38c915e2df34ac7347c10b27325006e30a275a have identical tree f13fba2aa2ea71e10c4bf44930277c76be1fd965. No subsequent application changes were needed.

| Population | Before | After |
| --- | ---: | ---: |
| PdA Events | 975 | 406 |
| All PdA webpages | 1,056 | 487 |
| PdA Statements | 37,740 | 16,118 |
| All Websites' webpages | 8,536 | 7,967 |
| All Websites' Statements | 208,931 | 187,309 |
| All Sources | 4,007 | 4,007 |
| Cached documents | 2,744 | 2,744 |

All 569 omissions are FR in this recovered snapshot. There are no surviving webpages sharing their raw RDF identities. PdA retains all 21 Places, 30 Organizations, 16 People, 82 Sources and two ResourceLists. No dependent preprocessing, monitoring, historical-check, diagnostic or audit rows matched the removal set. All retained rows of every public table match the predicted baseline exactly. All 95 enforced/known-unenforced reference checks have zero orphans. Original offline cluster bytes and original dump/frozen RDF checksums are unchanged.

Original URL inventory is exactly the disjoint union of 406 retained URLs and 569 explicit fixture omissions. Missing evidence is not inferred for those omissions. The saved-evidence Health census ran read-only with no network attempts and retained the original current-impact result: 1,500 Places, 616 incomplete, 10 incomplete Places affecting 300 distinct current Events, and 606 incomplete Places without known current references. A second preservation check after Health also passed. This is runtime saved-evidence validation, not a fresh full Rails-suite qualification.

DELETE left database allocation unchanged at 281,671,347 bytes. A full dump/restore into the fresh QA database produced 274,167,475 bytes: **7,503,872 bytes (7.16 MiB) reclaimed**. Preserved cached documents account for 193,331,200 bytes. The full fresh cluster, including WAL and templates, measured 549,023,744 bytes. Retiring only the redundant temporary recovery cluster reclaimed another 3,474,767,872 bytes of tmpfs; this is not attributed to Event deletion. No permanent workspace space was reclaimed by database compaction because both disposable clusters were in tmpfs. Lossless compression of two generated coverage HTML files separately recovered approximately 38 MiB on the workspace; raw coverage JSON remains present. The workspace still has only about 122 MiB available, while tmpfs has about 4.25 GiB available for controlled test output.

New manifest SHA-256: `73eead59d4dc7a01104e599d26d15b8def733ccef13be89c376c06cd4ba8112a`. Reduced PG17 custom dump SHA-256: `001fd9082543d61211e06bd9d245d38d3603d97be7e6e0efab5280e8428b49ed`. Neither the private dump nor its complete URL/ID manifest is committed to Git. The evidence bundle includes the CSV of intentional removals, exact remaining URL inventory and reduced baseline fingerprints/IDs. The original full-data RDF failures and historical lifecycle evidence remain separate; no baseline was altered to assert RDF parity.
