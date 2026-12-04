# EventSeries identity review — December 4, 2026

Publication cleanup remains **HELD**. Both existing EventSeries tests and the original synthetic fixture remain unchanged. This report proposes no exporter or identity-generation change.

## Finding

The established behavior is `parent URI + '#' + lexical startDate with colons removed`, including time and offset. This format was not introduced by the migration. Preserve it for existing RDF identities; do not replace it with date-only fragments or normalize offsets during test cleanup. The old fixture disagrees with both production source and saved published output.

| Evidence | Observed result |
| --- | --- |
| Production main pinned at `fde44ced8d8b83216d45cbf03cbbf2f2252427b0` | All four EventSeries SPARQL templates byte-identical to the candidate |
| Historical commit `85ebd7c` (June 30, 2023) | Already constructs fragments from full `str(?startDates)`, removing colons |
| Unchanged multi-location input, legacy versus current generator | Identical complete RDF statements; fragments `#2023-01-01T200000-0400` and `#2023-02-02T200000-0400` |
| Old synthetic expected output | Date-only fragments; same statement count but different RDF identities. Existing count-only assertions do not detect the discrepancy |
| Frozen published PdA export | All **394** subevent links across **90** EventSeries follow the timestamp-and-offset rule; **34** series include multiple performances on one date |
| Frozen Cogeco export | No EventSeries; cannot corroborate a subevent identity policy |
| Repeated fresh exports | Identical complete RDF and identities, legacy and current |
| Rails and process timezones UTC, America/Toronto, Europe/Paris | Identical lexical inputs produce identical RDF and identities |
| Performances at 15:00 and 20:00 on one date | Distinct preserved identities |
| DST repeated clock hour 01:30, offsets -04:00 and -05:00 | Distinct preserved identities in both generators |

This establishes observed production/published behavior, not retrospective proof of an author's intent. No migration regression in this URI format was demonstrated. Publication's test consolidation remains held for the requested identity-contract review.

## Separate inherited limitations

**Whole-graph reprocessing is not idempotent.** For two start dates with no end dates, reprocessing an already converted graph adds the earlier start date as another parent end date. Both the pinned legacy and current generator reproduce this. Subevent identities remain unchanged. Repeated fresh exports from the original input are stable. This is a separate inherited semantic issue; it is not a passing complete-graph idempotency result.

**Lexical offset changes can change identity despite equal instants.** `2027-05-01T15:00:00-04:00` and `2027-05-01T19:00:00+00:00` create different fragments in both implementations. Changing the process timezone did not rewrite saved lexical dates in these checks. Migration steps that alter Date serialization therefore still require before/after identity evidence. These checks do not authorize normalization.

The legacy JsonldGenerator and RdfLoader were executed from pinned source inside the current Ruby/RDF/SPARQL dependency environment. The four conversion queries were checked byte-for-byte. This isolates application-source differences; it does not reconstruct all historical dependency versions. The frozen published file independently corroborates the actually published URI format. No publisher or Artsdata request was made.

## Immutable evidence

| Input | SHA-256 |
| --- | --- |
| Synthetic input `event_2_places_input.ttls` | `ac9d8ea13c2a7048cb08f8181805387e75ef1c0595d91d8e65e8f5b5cd95a24c` |
| Unchanged expected output `event_2_places_output.ttls` | `0daac0bc3bbee6725f42a65b958fbe40201f6bb7587d09a9e86ac37f3858f62d` |
| Frozen `placedesarts-com.json` | `ddf59b0c16f36cf2eedaee689a3ae3027eb67070ea3f82f5cc7ce357773332e4` |
| Frozen `amphitheatrecogeco-com.json` | `72addc63da0ee860f7c27eeef299089e4f54828a02c61d62bfa692d4f9dcb3ea` |

The opt-in investigation ran from the local committed worktree `5a9276107ab959f387f60a7757d1045489582012`, outside ordinary `*_test.rb` discovery. Its final observed result was **6 tests, 89 assertions, 0 failures, 0 errors, 0 skips**.

```sh
PUBLISHED_PDA_JSON=/workspace/scratch/bdfe72e18079/upload/placedesarts-com.json \
  bash script/run_local_tests.sh --pghost 127.0.0.1 --pgport 55443 \
  --db footlight_condenser_phase3_shadow_test -- test/contracts/event_series_identity_review.rb
```

The initial complete-graph repeat assertion exposed the inherited end-date drift. The investigation then recorded that exact difference separately while keeping identity checks. One intermediate probe had an argument error, corrected before the final run. Neither exploratory failure changed the exporter or fixture.

The execution environment disconnected before this investigation's local source commit and shadow-CI implementation could be uploaded. This **documentation-only PR preserves the observed findings**, not a claim that its tree contains the executable investigation or completed shadow experiment. The local source/probe must be recovered and published, or reconstructed and rerun if unavailable, before treating it as a reproducible checked-in regression.

## Independent cleanup work

Transport, Identity and Operations were not blocked. Draft PRs [#45](https://github.com/culturecreates/footlight-condenser/pull/45), [#46](https://github.com/culturecreates/footlight-condenser/pull/46), [#47](https://github.com/culturecreates/footlight-condenser/pull/47) contain their focused evidence. The permanent F09 late-owner regression is draft [#44](https://github.com/culturecreates/footlight-condenser/pull/44). None was merged.

Their local combined candidate passed **3,448 tests / 21,874 assertions**, no failures/errors, one existing skip. This preserves both EventSeries tests. Five exact copies removed 44 source lines and 27 duplicated assertions; F09 added one case, 39 lines and 18 assertions. Net ordinary suite reduction: four cases. This is bounded evidence, not a global minimum or proof of real-data RDF parity.

## Remaining gates

1. Review the established lexical identity contract before strengthening retained Publication assertions; leave both tests and fixture intact meanwhile.
2. Recover/publish the opt-in investigation source and rerun it if reconstruction is needed.
3. Track whole-graph reprocessing drift separately; no correction is bundled here.
4. Complete interrupted shadow selected/full fault comparisons. Completed scope-only checks do not substitute for fault detections.
5. Retain real bilingual lifecycle, legacy/native/Shadow and frozen published RDF migration acceptance as independent release obligations.
