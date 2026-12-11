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

`verify` requires exact restored rows and sequence values. `preserve` compares retained baseline IDs, allowing new synthetic records and advancing sequences, while protecting every retained baseline row and checking references. Tables without ID columns are compared exactly. Use this manifest for subsequent reduced-dataset preservation checks; do not compare the reduced population to the full original and label intentional omissions as regressions. This fixture does not establish original-vs-published RDF parity. Final execution results and measured sizes will be recorded separately.
