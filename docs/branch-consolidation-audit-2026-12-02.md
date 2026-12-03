# Branch consolidation audit — December 2, 2026

## Assessment and scope

The seven-root consolidation rehearsal combines the current ResourceList branch,
Health, pacing, remaining shortcut regressions, transition schema guards and the
developer handoff on a new branch based on staging. It preserves original source
commits as merge parents. It is **not ready for staging or production adoption**:
source-backed pairing and staging graph validation are approved; production-only
Website changes have now been back-merged. D2 is now resolved: external Places must be confirmed by Artsdata and pass Search
Exceptions; compatible local/geographical safeguards remain. The alternative
resolver stays isolated and inactive. Real-data acceptance remains incomplete. No existing PR was
merged/closed, no remote input branch was changed/deleted and no shared history
was rewritten. The rehearsal PR is draft.

Reliability takes priority over reducing the branch count. An ancestor is evidence
of integration history, not proof of retained behavior. Conversely an unmatched
patch is not proof of a missing feature: #30 illustrates this directly.

**Frozen remote snapshot:** 2026-12-03T00:35:18.459Z (December 2 in Toronto). 27 branches, 28 PR records: 17 open and 11 merged/closed. All fit one 100-record API page. A final recheck found a concurrent three-commit advance of #31; all other original input heads were unchanged. The late update below is incorporated separately.

Sources: fresh `git fetch origin --prune --tags`, fetched PR head refs,
GitHub REST branch/PR metadata, actual merge bases, all-head ancestry comparisons,
`git cherry` stable patch-equivalence checks, scoped source/test/migration diffs,
and disposable-database execution. Full 40-character head SHAs, pairwise containment,
exclusive commit lists, unmatched/equivalent patch lists and all PR metadata are in
[the frozen machine-readable inventory](branch-consolidation-inventory-2026-12-02.json).
Old uploaded code listings were not treated as current branch evidence. No private
dump, live publisher, staging DB, production DB or Artsdata endpoint was used.

## Branch inventory

`A/B` means ahead/behind relative to the named branch head, not changed-file counts.
`X` is commits reachable only from this head among the 27 snapshot heads. It can be
zero for substantial work retained in a descendant, or include merge-only commits.
Full classifications/recommendations follow immediately below the numeric table.

| Branch | Latest SHA | Main A/B | Staging A/B | X |
| --- | --- | ---: | ---: | ---: |
| `cleanup-history` | `11612fad48c911616951d8b8f6795148bb4646ba` | 6/3 | 0/226 | 0 |
| `docker` | `636b15b882665ef06b346b9f82f3e6b03c5c1ebf` | 1/25 | 1/254 | 1 |
| `docs/condenser-developer-handoff-2026-11` | `1f196c68956a166f9cbf1a750c814fe6fabce48a` | 139/3 | 3/96 | 3 |
| `feat/adaptive-fetch-pacing` | `fb49f9313e51e2057f9d3a8038a1301ac9296b8c` | 235/3 | 3/0 | 3 |
| `feat/check-pairing-readonly` | `7c3d613161b8f1a84820009bf1e50de682812352` | 472/3 | 246/6 | 0 |
| `feat/check-pairing-stored-audit` | `d5e5d0b1ec802f810566f7ae67cd780e7695760e` | 490/3 | 264/6 | 0 |
| `feat/consolidated-bilingual-pairing-qa` | `e462979d89fa1ef4b6b4d2a5f7b79e3c919df3a9` | 529/3 | 303/6 | 0 |
| `feat/context-plumbing` | `108cf25973889882b08b8096c3b8c0c36e3356e6` | 12/2 | 13/232 | 1 |
| `feat/helper-cleanup` | `c257e429ed856475bdd62767ca165f7104a1243f` | 11/2 | 12/232 | 0 |
| `feat/keyed-resource-list-alignment` | `9617977182a709e762ed9955fd5a3247e7207979` | 466/3 | 240/6 | 0 |
| `feat/pairing-audit-review-filters` | `755b8fe06a0e04f091eacb3ddd9d7a2f5623c689` | 497/3 | 271/6 | 0 |
| `feat/pairing-review-decisions` | `6777e7050d351dd9e2eb012eee9077a50f30ee3b` | 515/3 | 289/6 | 0 |
| `feat/resource-list-capture-proof` | `bc5a35027c30bceefafae15be097c95bebd5ead5` | 302/3 | 76/6 | 0 |
| `feat/resource-list-dsl-shortcuts-20261130` | `ccc5d54469270ac2601dc3662715fbeaf6632546` | 820/3 | 588/0 | 20 |
| `feat/resource-list-shortcuts-reconciled-20261130` | `c5f04bcd616c512d0bf3ebc0e179043ff5e56704` | 1041/3 | 809/0 | 54 |
| `feat/reviewed-pairing-import-manifest` | `e462979d89fa1ef4b6b4d2a5f7b79e3c919df3a9` | 529/3 | 303/6 | 0 |
| `feat/website-context` | `8827083fdb3d8dc08293c3d955ebd899f6725114` | 3/2 | 4/232 | 1 |
| `feat/website-event-health` | `61e2dea52e2f13c075c4c84948bc7847661d983a` | 990/3 | 758/0 | 3 |
| `fix/distillator-bilingual-publishability-20261125` | `fd2772a7399079b67cc4cdab570b7794318bb91d` | 198/3 | 0/34 | 0 |
| `fix/fresh-wringer-snapshot-blocking-issues` | `fb7c4e3e595ee58f3c949a0dd51f254d4d3aed50` | 226/3 | 0/6 | 0 |
| `fix/local-test-runner-active-db-config` | `4390052de3f01fb491d378b8c1325ba06ac10b88` | 241/3 | 9/0 | 0 |
| `fix/pairing-full-suite-baseline` | `ab2d5d7fe914eb2c47382b31fa34cec4de4a2771` | 524/3 | 298/6 | 0 |
| `fix/transition-migration-guard` | `3a43cb0c14f449a9d656f47ac637499b5acefb2e` | 173/3 | 1/60 | 1 |
| `harden-dsl-reliability` | `ebf100a85ac6fb33e52f954f038ce096accb384b` | 232/3 | 0/0 | 0 |
| `integration/resource-list-discovery-pairing` | `abaad7baf57d35b438a543c94f6e1c6189cba891` | 803/3 | 571/0 | 0 |
| `main` | `fde44ced8d8b83216d45cbf03cbbf2f2252427b0` | 0/0 | 3/232 | 2 |
| `recursion` | `1849c12bc237292575333fe103d657bea815badf` | 10/698 | 10/927 | 10 |

| Branch | Classification | Unique behavior and recommendation |
| --- | --- | --- |
| `cleanup-history` | Already incorporated | Tracing, monitoring, initial execution safety; ancestor of staging. Retain PR #2 traceability until the eventual production release supersedes it. |
| `docker` | Obsolete, requiring confirmation | 2025 Docker/Ruby 2.7.8 experiment, old DB wiring and a committed dump. Keep separate; do not replay DB reload scripts or downgrade runtime. |
| `docs/condenser-developer-handoff-2026-11` | Unique work requiring integration | PR #7: three documentation commits. Merged in rehearsal; preserve the November 17 snapshot as historical, not current status. |
| `feat/adaptive-fetch-pacing` | Independent active work | PR #32: shared pacing, logical-URL redirect retries, completion-aware export and CI. Merged with cross-workflow completion fixes in rehearsal. |
| `feat/check-pairing-readonly` | Already incorporated | PR #20 natural/keyed diagnostic table; exact ancestor of #29 and #31. Conditional retirement after destination acceptance. |
| `feat/check-pairing-stored-audit` | Already incorporated | PR #21 saved-list, before/after audit; exact ancestor of #29 and #31. Conditional retirement. |
| `feat/consolidated-bilingual-pairing-qa` | Safe retirement candidate | Exact same head as reviewed-pairing-import-manifest, also in #29/#31. Alias contributes no unique object or patch. |
| `feat/context-plumbing` | Unique work requiring integration | Contains PR #6 merge and the latest Cckg service/helper refactor. Twelve unmatched non-merge patches versus #31. Alternative preserved separately under D2; main’s confirmed external Place policy is applied; its alternative is inactive. |
| `feat/helper-cleanup` | Superseded by newer implementation | Its head is an ancestor of context-plumbing. Resolver delegation, Zeitwerk fixes and WRINGER_URL setup must not be discarded; preserve via that lineage, not an independent old merge. |
| `feat/keyed-resource-list-alignment` | Already incorporated | PR #14 QA-copy ownership, keyed alignment, URL collision safeguards; complete current head is in #29/#31. |
| `feat/pairing-audit-review-filters` | Already incorporated | PR #24 search, filters and CSV; in #29/#31. Preserve through current UI rather than overlaying an older table. |
| `feat/pairing-review-decisions` | Already incorporated | PR #26 durable reversible review decisions; in #29/#31 and consumed by the newer importer. |
| `feat/resource-list-capture-proof` | Already incorporated | PR #15 bounded pagination/completion proofs; current head is in #29/#31. No separate merge necessary. |
| `feat/resource-list-dsl-shortcuts-20261130` | Superseded by newer implementation | PR #30 has 20 exclusive ancestry commits, 15 patch-unmatched versus #31. Core shortcuts are already rewritten into #31; preserve newer URI/safety logic and extra diagnostic/UI regression checks. Rehearsed ordinary merge. |
| `feat/resource-list-shortcuts-reconciled-20261130` | Independent active work | PR #31: 238 commits beyond current #29, acquisition/pairing separation, generic pairing keys, identity-safe import and offline/image QA. Core rehearsal destination; source-backed identity policy D1 approved. |
| `feat/reviewed-pairing-import-manifest` | Already incorporated | PR #28 read-only reviewed manifest and identity holds; in #29/#31. Do not restore the old diagnostic-only importer over the coordinated write path. |
| `feat/website-context` | Superseded by newer implementation | Name is misleading: head includes PR #5 merge, not just Website fields. Production already has PR #4; later resolver work overlaps context-plumbing. Preserve unfinished work outside rehearsal; not a blind retirement. |
| `feat/website-event-health` | Independent active work | PR #35: three Health commits on the old #31 snapshot 65dd4c37. Merged in rehearsal against the latest #31; preserve newer migration version and scoped evidence. |
| `fix/distillator-bilingual-publishability-20261125` | Already incorporated | Exact ancestor of staging and #31. Required-field/resource grouping and multilingual publication behavior survive in current tests. |
| `fix/fresh-wringer-snapshot-blocking-issues` | Already incorporated | Exact ancestor of staging; browser challenge/cache/transition fixes plus #22/#23 follow-ups are later in staging. |
| `fix/local-test-runner-active-db-config` | Already incorporated | PR #25: nine commits beyond staging, including evaluated active DB sentinel and PGHOSTADDR safety. In #29/#31; do not drop as merely an old runner patch. |
| `fix/pairing-full-suite-baseline` | Already incorporated | PR #27 fixture/full-suite fixes are ancestors of #29/#31; baseline rerun independently passed. |
| `fix/transition-migration-guard` | Unique work requiring integration | One unmatched safety commit at 3a43cb0c, not in staging/#31: queue/cancel/recovery must tolerate pending schema. Clean ordinary merge in rehearsal, with original tests retained. |
| `harden-dsl-reliability` | Independent active work | Permanent staging/integration baseline. Contains #2, merged #8–#13/#22/#23, but is not an ancestor of production main. Never retire or directly update during this audit. |
| `integration/resource-list-discovery-pairing` | Already incorporated | PR #29 includes capture, keyed/review/manifest/runner lineages; exact ancestor of #31. Do not merge each of #14–#28 separately. |
| `main` | Independent active work | Permanent production Git branch: three commits absent by ancestry from staging, including Website context and Ruby update. Website back-merge rehearsed with approved staging graph validation; not a verified deployed release SHA. |
| `recursion` | Obsolete, requiring confirmation | 2019 recursive exporter/manual anyURI experiment: 10 exclusive commits, nine patch-unmatched. Current exporter/manual URI paths differ; semantic obsolescence is not proven for every experimental route. Keep isolated pending owner confirmation. |

### Bases and actual merge bases

These are likely/declared comparison bases, **not claims that current branch
heads are the original fork points**. Current targets can have merged a feature
already. #20 forked before later #14 commits; #30 forked before current #29; #35
forked at the old #31 snapshot. Closed PR #4 called its target `master`; that remote
branch no longer exists and the maintained production branch is `main`. Original
reported PR base SHAs remain in the JSON instead of being mistaken for fresh refs.

| Branch | Declared or inferred comparison base | Actual merge base with that current head |
| --- | --- | --- |
| `cleanup-history` | `main` | `85d9868b30f2cac4ef264f7665b5decb8f49e839` |
| `docker` | `main` | `b24ddc27014dcd0eaf1d4e0b005680ed9c73b238` |
| `docs/condenser-developer-handoff-2026-11` | `harden-dsl-reliability` | `ad6eec81e8601355dd3808719c9844898022c4aa` |
| `feat/adaptive-fetch-pacing` | `harden-dsl-reliability` | `ebf100a85ac6fb33e52f954f038ce096accb384b` |
| `feat/check-pairing-readonly` | `feat/keyed-resource-list-alignment` | `ad804fa895372d0e71670b01a6cb8bf6670095d1` |
| `feat/check-pairing-stored-audit` | `feat/check-pairing-readonly` | `7c3d613161b8f1a84820009bf1e50de682812352` |
| `feat/consolidated-bilingual-pairing-qa` | `fix/pairing-full-suite-baseline` | `ab2d5d7fe914eb2c47382b31fa34cec4de4a2771` |
| `feat/context-plumbing` | `feat/website-context` | `ffef259494e7945b95d5300e36940242aaf319d5` |
| `feat/helper-cleanup` | `feat/context-plumbing` | `c257e429ed856475bdd62767ca165f7104a1243f` |
| `feat/keyed-resource-list-alignment` | `harden-dsl-reliability` | `fb7c4e3e595ee58f3c949a0dd51f254d4d3aed50` |
| `feat/pairing-audit-review-filters` | `feat/check-pairing-stored-audit` | `d5e5d0b1ec802f810566f7ae67cd780e7695760e` |
| `feat/pairing-review-decisions` | `feat/pairing-audit-review-filters` | `755b8fe06a0e04f091eacb3ddd9d7a2f5623c689` |
| `feat/resource-list-capture-proof` | `harden-dsl-reliability` | `fb7c4e3e595ee58f3c949a0dd51f254d4d3aed50` |
| `feat/resource-list-dsl-shortcuts-20261130` | `integration/resource-list-discovery-pairing` | `a50d9799bf9b1e1f02b9dd143f4d27467d359c12` |
| `feat/resource-list-shortcuts-reconciled-20261130` | `integration/resource-list-discovery-pairing` | `abaad7baf57d35b438a543c94f6e1c6189cba891` |
| `feat/reviewed-pairing-import-manifest` | `fix/pairing-full-suite-baseline` | `ab2d5d7fe914eb2c47382b31fa34cec4de4a2771` |
| `feat/website-context` | `main` | `634342d6593317da32b9ed62e203dbeb67005aaf` |
| `feat/website-event-health` | `feat/resource-list-shortcuts-reconciled-20261130` | `65dd4c37f34fb58788843e9fd3587390309d3593` |
| `fix/distillator-bilingual-publishability-20261125` | `harden-dsl-reliability` | `fd2772a7399079b67cc4cdab570b7794318bb91d` |
| `fix/fresh-wringer-snapshot-blocking-issues` | `harden-dsl-reliability` | `fb7c4e3e595ee58f3c949a0dd51f254d4d3aed50` |
| `fix/local-test-runner-active-db-config` | `harden-dsl-reliability` | `ebf100a85ac6fb33e52f954f038ce096accb384b` |
| `fix/pairing-full-suite-baseline` | `feat/pairing-review-decisions` | `6777e7050d351dd9e2eb012eee9077a50f30ee3b` |
| `fix/transition-migration-guard` | `harden-dsl-reliability` | `c10c4b20e00aaff4f7768706cdfe3ff8947307ca` |
| `harden-dsl-reliability` | `cleanup-history` | `11612fad48c911616951d8b8f6795148bb4646ba` |
| `integration/resource-list-discovery-pairing` | `harden-dsl-reliability` | `ebf100a85ac6fb33e52f954f038ce096accb384b` |
| `main` | `harden-dsl-reliability` | `85d9868b30f2cac4ef264f7665b5decb8f49e839` |
| `recursion` | `main` | `00da1768cfe94ef308c53c164f92587c1326a49d` |

Notable topology traps: `feat/context-plumbing` contains the helper-cleanup head,
so comparing the two *current* heads gives the helper head as merge base; this does
not mean the historical refactor forked from its own later merge. The Website-context
head includes a PR #5 merge node absent from the context-plumbing head; compare
their service trees rather than deleting it solely by name. The two `e462979d`
branches are exact aliases. No explicit 2026 “Revert” commit was found by message;
replacement behavior still exists without commits named Revert.

## Dependencies and preservation matrix

The arrows below show retained ancestry/dependency, sometimes through intervening
commits, not necessarily direct parents. Read the frozen JSON for exact SHAs.

```mermaid
flowchart TD
  P2["#2 tracing: cleanup-history"] --> P3["#3: staging"]
  P3 --> P29["#29 coordinated refresh"]
  P29 --> P31["#31 current reconciliation"]
  P3 --> P32["#32 pacing"]
  P31 --> R["Draft rehearsal"]
  P32 --> R
  OLD["Older #31 snapshot"] --> P35["#35 Health"]
  P35 --> R
```

```mermaid
flowchart TD
  P14["#14 keyed QA"] --> P20["#20 read-only table"]
  P20 --> P21["#21 saved audit"]
  P21 --> P24["#24 filters and CSV"]
  P24 --> P26["#26 decisions"]
  P26 --> P27["#27 baseline fixes"]
  P27 --> P28["#28 manifest and alias"]
  P28 --> P29["#29, then #31"]
  P15["#15 capture proofs"] --> P29
  P25["#25 safe runner"] --> P29
```

```mermaid
flowchart TD
  F["Common production fork"] --> M["main: Website settings, Ruby"]
  F --> S["staging: newer runtime and pipeline"]
  G["#4 Website context"] --> C["#5 resolver extraction"]
  C --> H["#6 helper delegation"]
  H --> X["Current context-plumbing head"]
  M --> R["Rehearsal with geography"]
  X -. "Not activated" .-> A["Isolated resolver branch"]
```

#30 is a sibling fork of earlier #29, not an ancestor of current #31. Five of its
20 exclusive non-merge commits are patch-equivalent to #31; fifteen are unmatched.
Inspection of the conflicts shows the unmatched set includes rewritten equivalents,
superseded fixes and useful additional tests. Its ordered `url_xpath`, `%%RL-URL%%`,
native QA identities and gear UI already exist in #31. The rehearsal keeps #31’s
broader encoded/hyphenated identity validator and library-aware read-only extraction;
it adds the extra same-run/identity/UI tests. One merge-generated duplicate guard
method was removed so the older definition cannot shadow canonical identity handling.

| Feature or fix | Original lineage | Proposed destination / preservation evidence |
| --- | --- | --- |
| DSL tracing, thread-local isolation, abort propagation, accumulation parity | #2 → #3 | Existing staging, then #31/rehearsal; production accumulation/differential/abort suites retained |
| Wringer/Distillator fetch, retained last-good cache, challenges, redirect semantics | Staging, merged #8–#13/#22/#23, bilingual/snapshot fixes | Rehearsal; fetch/cache/rollback/export contract suites retained |
| Safe branch-isolated test runner and libpq context | #23/#25 | #29/#31 already contains #25’s complete nine-commit head, including PGHOSTADDR checks |
| Ordered DSL extraction, explicit extra traversal and capture completeness | #15/#29/#30/#31 | #31 primary implementation; #30 ordinary merge adds regressions without restoring older validators |
| Natural/keyed comparison, scoped review and CSV | #14/#20/#21/#24 | #29/#31; one existing table, no new pairing engine |
| Durable decisions and reviewed manifest | #26/#28 | #31 importer consumes current reviews while protecting established owners; diagnostics never authorize writes alone |
| Acquisition independent of correspondence | Later #31 | Rehearsal retains every acquired webpage/provisional identity; matching uncertainty cannot deny ordinary fetch/extraction |
| Independent pairing keys versus RDF identifiers | Latest #31 generic Pairing Key List | Rehearsal retains internal metadata (nil RDF predicate), ordered alignment and image-key QA; no replacement with URI-only heuristics |
| Dates/Price/Location versus correspondence authority | Latest #31 versus earlier strict Date gate | **D1 approved:** keep source-backed pairing and separate Date QA; do not use equal Dates as identity authority |
| Historical exclusion/retry and reviewed-Date safeguards | #29/#31 | Rehearsal retains positive proof, retry deadlines and review holds; absent/failed Dates never prove expiration |
| Adaptive host admission, logical retry identity, server cooldowns | #32 and redirect fix 66ad0f7 | Rehearsal retains actual-network pacing and cache distinction, both redirect regression fixes and original CI workflow |
| Completion-aware Artsdata publishing | #32 plus new cross-PR glue | Track coordinated/strict jobs and descendants, propagate failed discovery, retry contended work; new cross-workflow tests |
| Five-dimensional Website/Event Health | #35 on old #31 | Read-only evidence/receipts remain independent of import/export policy; schema union preserves both branches |
| Pending-schema transition queue/cancel/recovery guard | 3a43cb0c | Separate clean merge; original two guard tests retained |
| Production Website province/city UI and normalization | Main / #4 | Incorporated in rehearsal with editable fields, normalized values and current index/show UI; guarded historical migrations tolerate already-existing columns |
| Place resolver/service separation and WRINGER_URL configuration | #5/#6, context/helper branches | Production remains authoritative; alternative service code is parked in its own small branch, never activated. Original compound refs retain environment/delegation work |
| Developer handoff | #7 | Merged as a dated historical guide, linked to this audit for current status |
| Old recursive exporter and Docker deployment experiment | recursion / docker | Not in candidate. No old exporter, Ruby downgrade or dump-restoration script is reintroduced; owner confirmation needed before retirement |

## Operator decisions — D2 resolved

The operator selected source-backed pairing and staging graph validation, then
explicitly resolved D2: use main’s Place-selection semantics in the consolidated
candidate, retain external Artsdata boolean `match=true` and Search Exceptions,
keep compatible geography/local/abort safeguards, and leave the alternative inactive.

| ID | Decision | Implementation / remaining boundary |
| --- | --- | --- |
| D1 | Approved: latest #31 source-backed correspondence; Dates are separate QA | Retain explicit keys, publisher alternates, reviews and established identity ownership. Missing Dates still affect normal publication requirements |
| D2 | Resolved: main’s external Place semantics are authoritative in the candidate | Require boolean `match=true`, apply Place Search Exceptions, retain all confirmed alternatives without score ranking, keep province-scoped requests and local matches; failed reconciliation returns a structured abort |
| D3 | Approved: staging’s existing graph-name validation | Reconciled main’s geography normalization, defaults and form/controller fields with current workflow/Health UI and staging validation |

The requested small branch is
[`preserve/cckg-resolver-alternative-20261202`](https://github.com/culturecreates/footlight-condenser/tree/preserve/cckg-resolver-alternative-20261202) at
`14c588487fd9c14a7a0733c4cccd56bdfa8933bd`: **five changed files** (three service
files, their existing SelectionReason tests and an explanatory note), copied from
`108cf259` with no active helper delegation or endpoint changes. Three existing
SelectionReason tests passed on a fourth disposable database. This does not certify
the whole resolver. Original compound branches remain intact because their helper,
environment and broader test work exceeds this narrow parking branch.

Ruby 3.4.12 and the newer staging lock remain; production’s older Ruby update is
preserved in ancestry rather than used to downgrade the integration runtime.
Production default-before-validation intent is retained and explicitly tested.

## Rehearsal and conflict resolutions

Temporary branch: `audit/branch-consolidation-20261202`, initially based on
`ebf100a85ac6fb33e52f954f038ce096accb384b`. All changes are isolated from existing
worktrees and shared branch heads. A detached PR #31 baseline worktree was also
used. The rehearsal’s tested application tree is
`d4180d083bf2bb85755238b73441a6b379b82c9f` at the production back-merge,
with contract documentation and the standalone upgrade probe subsequently verified.

| Integration | Actual conflicts | Resolution / boundary |
| --- | --- | --- |
| Latest #31 into staging-based branch | None | Ordinary merge retains #29 and the older feature-chain ancestry |
| #35 Health | db/schema.rb version | Union Health table/FKs with latest #31; use newer `20261202093000` pairing-key version, not the Health snapshot’s earlier version |
| #32 pacing | BatchJobsController, WebsitesController, AddWebpagesJob, RefreshWebpageJob, Website, AlgorithmRunner, schema | Union parameters/validations/tables; always retain webpage IDs and strict/coordinated routing, preserve PageFetch QA/provenance hooks around pacing ledger; keep queue-failure detection |
| #30 shortcuts | StatementsHelper, AlgorithmRunner, DiagnosticExtraction, GroupTest, QaCopyUriList, pairing view and three test files | Retain newer #31 safety/encoding/library/pairing-key behavior; keep additional valid tests; remove duplicate identity guard; no silent old implementation overlay |
| Transition schema guard | None | Retain existing model/job logic plus schema-ready checks and original tests |
| #7 handoff | None | Preserve dated content; audit provides current state |
| main | Ruby version, application CSS, WebsitesController, Website, Website index/show, schema | Initially diagnosed/aborted, then reconciled after D3: newer runtime/UI, production geography/defaults, staging graph validation, guarded missing historical migrations; dedicated controller/model checks passed |

The key integration defect was not a textual conflict: #32 originally tracked only
RefreshWebpageJob, AddWebpagesJob and RefreshPreprocessingStatementJob. #31 adds
coordinated/strict asynchronous jobs; an empty/finished old task set could therefore
allow export while discovery is still pending. The rehearsal tracks both new job
classes, propagates returned failed discovery status, preserves native pacing
deferrals, and queues tracked retries for lock contention. Four new tests verify
waiting beyond 45 minutes, descendant tracking, failure, contention and read-only
strict work. Holds still do not deny webpage acquisition or rewrite reviewed data.

## Recommended consolidation sequence

No existing PR needs to be rebased or squashed for this plan. No cherry-pick is
required for the seven-root rehearsal: use ordinary merges with the documented resolutions.
These are rehearsal commands, **not instructions to directly push protected heads**:

```bash
git fetch origin --prune --tags
git switch --create integration/condenser-consolidated-20261202 origin/harden-dsl-reliability
git merge --no-ff origin/feat/resource-list-shortcuts-reconciled-20261130
git merge --no-ff origin/feat/website-event-health
# Resolve schema union and retain the latest pairing-key migration version.
git merge --no-ff origin/feat/adaptive-fetch-pacing
# Compose routing/IDs/observations/queue checks; retain completion-barrier fix.
git merge --no-ff origin/feat/resource-list-dsl-shortcuts-20261130
# Retain current encoded identity/DSL safety; preserve additional regression cases.
git merge --no-ff origin/fix/transition-migration-guard
git merge --no-ff origin/docs/condenser-developer-handoff-2026-11
git merge --no-ff origin/main
# Keep staging graph validation/UI/runtime, production geography, guarded migrations.
```

Main’s back-merge now preserves production geography and compatible defaults while
retaining staging pipeline/UI/runtime. Main’s April province/city migration files
were absent from staging, although staging’s schema already had those columns.
They now add columns only when absent. Both guarded migration versions were applied
on disposable paths with existing columns; the synthetic values remained unchanged.
No live migration ledger was inspected. Rolling back older geography definitions
must not be used as an excuse to erase pre-existing metadata; the exercised down/up
check covers the latest four feature migrations, not a destructive geography rollback.

**Seven root integrations** cover the selected common workflow plus production
reconciliation. #14–#28 do not each need independent merges. The service refactor is
not an eighth integration now: the operator requested isolation, so any future
activation needs its own explicit review and Place/error-contract tests. Existing
context refs remain preserved rather than declared obsolete.

Only after the reviewed integration candidate and acceptance gates pass should an
approved PR update staging. Later, use a separate staging-to-main release PR with
deployment/migration/replay evidence. #2/#3 are not an alternative release path that
should be merged over the consolidated candidate.

## Validation and limitations

Ruby 3.4.12, Rails 8.0.2, PostgreSQL 17.12; existing installed tools/dependencies were
reused. A new PostgreSQL cluster on loopback port 55434 held only four new databases:
`footlight_branch_audit_baseline_test`, `footlight_branch_audit_candidate_test` and
`footlight_branch_audit_upgrade_test`, plus `footlight_branch_audit_alternative_test`
for the isolated resolver tests. No pre-existing application DB was touched.

| Check | Observed result | Meaning / limits |
| --- | --- | --- |
| Unmodified current PR #31 baseline | 3,250 tests / 20,750 assertions / 0 failures / 0 errors / 1 existing ticket sentinel skip | Current branch baseline independently verified |
| Six-root rehearsal, before production back-merge | 3,351 tests / 21,278 assertions / 0 failures / 0 errors / 1 same skip | Includes Rails controllers/integration/jobs/models, DSL abort/differential tests, fetch/cache, bilingual ResourceLists, archive/exclusions, Statement/RDF/export preservation and new completion tests |
| Initial focused merge subset | 83 tests / 333 assertions; one new assertion failed | New test inspected lazy-deserialized arguments before Rails materialized them. Corrected to compare serialized arguments; final broad run above includes that correction. No pre-existing tests weakened |
| Baseline first attempt | Aborted after missing built color_theme.js asset errors | Setup prerequisite, not attributed to branch regression; asset build then clean full baseline rerun |
| JavaScript | 42 tests passed | Existing UI logic suites; not a browser visual/system pass |
| npm asset build | Passed | Built independently in baseline and candidate worktrees |
| zeitwerk:check | Passed | Rails eager loading on combined candidate |
| Production-schema → all candidate migrations | Passed with synthetic data | Six original business-table projections, stable RDF URI, reviewed cache/status/selection flags unchanged; internal Pairing Key metadata and both new feature schemas present |
| Latest four migrations down/up | Passed; synthetic preservation reverified | Pairing-key metadata, Health, acquisition tracking and pacing; disposable DB only |
| Final documentation checks | 10 tests / 362 assertions passed | Audit links, routes and existing documentation contracts |
| Whitespace | git diff --check passed | No conflict markers or whitespace errors in final changes |
| Final seven-root full non-browser suite | **3,353 tests / 21,293 assertions / 0 failures / 0 errors / 1 existing skip** | Includes production Website reconciliation and all six-root features; historical result before the D2 implementation; see the guarded final verification below |
| Production Website focused checks | 6 tests / 36 assertions / 0 failures / 0 errors | Graph/geography decisions, retained Health/workflow controls and completion tests |
| Isolated resolver | 3 tests / 3 assertions passed | Service reasoning only; no active switch or live lookup |
| Private real-site RDF replay / live publisher acceptance | NOT EXECUTED | Fixture/export tests do not prove actual PdA/Cogeco published-output preservation or complete current evidence |
| Deployment / Artsdata delivery / actual deployed SHAs | NOT EXECUTED / UNVERIFIED | Main and staging are Git roles here, not observed deployed versions |

Exact broad command, with each disposable database selected explicitly:

```bash
export RAILS_ENV=test DISABLE_SPRING=1 PGHOST=127.0.0.1 PGPORT=55434 PGUSER=agent
export CONDENSER_LOCAL_TEST_DB=footlight_branch_audit_candidate_test
bundle exec ruby bin/rails db:schema:load
npm run build
bundle exec ruby bin/rails test \
  test/controllers test/docs test/helpers test/integration test/jobs test/mailers \
  test/models test/presenters test/queries test/scripts test/serializers \
  test/services test/shared test/tasks test/test_hygiene \
  test/foreign_key_ordered_fixtures_test.rb
node --test test/javascript/*.mjs
bundle exec ruby bin/rails zeitwerk:check
git diff --check
```

The checked-in [synthetic upgrade probe](../script/branch_consolidation_upgrade_probe.rb)
requires RAILS_ENV=test, the exact disposable upgrade DB name and an explicit
BRANCH_AUDIT_BASELINE path. Its seed mode refuses nonempty business tables. On an
empty disposable PostgreSQL instance, the executed procedure is reproducible with:

```bash
createdb --template=template0 --encoding=UTF8 footlight_branch_audit_upgrade_test
git show fde44ced8d8b83216d45cbf03cbbf2f2252427b0:db/schema.rb > /tmp/branch-main-schema.rb
export CONDENSER_LOCAL_TEST_DB=footlight_branch_audit_upgrade_test
export BRANCH_AUDIT_BASELINE=/tmp/branch-upgrade-before.json
SCHEMA=/tmp/branch-main-schema.rb bundle exec ruby bin/rails db:schema:load
BRANCH_AUDIT_PROBE=seed bundle exec ruby bin/rails runner script/branch_consolidation_upgrade_probe.rb
SCHEMA=/tmp/branch-upgraded-schema.rb bundle exec ruby bin/rails db:migrate
bundle exec ruby bin/rails runner script/branch_consolidation_upgrade_probe.rb
SCHEMA=/tmp/branch-upgraded-schema.rb bundle exec ruby bin/rails db:rollback STEP=4
SCHEMA=/tmp/branch-upgraded-schema.rb bundle exec ruby bin/rails db:migrate
bundle exec ruby bin/rails runner script/branch_consolidation_upgrade_probe.rb
```

The first disposable cluster used SQL_ASCII defaults; after the production merge,
Rails' pending-migration test maintenance tried to recreate the candidate database
as UTF8 and failed against that template. This affected only the newly created
disposable candidate DB. It was recreated explicitly with template0/UTF8, loaded
with the combined schema, and both focused and final full runs passed. No test
was changed to hide this setup issue and no existing application database was used.

The migration experiment loaded the frozen main schema into its empty disposable
DB, inserted only synthetic rows with no callbacks/network, ran all candidate
migrations, compared every original column/value, rolled back the latest four
migrations, reapplied them and compared again. It did not infer a pass from a schema
diff alone. PostgreSQL dump differences were confined to extension namespace,
column/index ordering and equivalent constraint renderings; preserve an existing
deployment’s pg_stat_statements namespace rather than relocating it blindly.

Risks still requiring acceptance: schema/index creation against real duplicates,
real-data impact of confirmed-only Place selection, long-running asynchronous queue recovery,
private RDF baseline/EventSeries issues already documented on #31, and mixed
worker deployment of new job payloads. The old #31 acceptance report explicitly
retains FAIL/INCONCLUSIVE publication gates; passing this regression suite does
not turn those into PASS. Do not delete private evidence or alter expected RDF.

## Late concurrent PR #31 advance

The last remote check found #31 advanced from the initially audited/tested
`e9c6521d8651cbdcc58e3185e8b0bbfa889ef8b1` to
`e889d25d12ced01528a4d0f2a081b705e660b9e0` while this audit was running:

- `379484d`: load sitemap XML for URI/image-key replay.
- `13db08c`: cover namespaced sitemap URI/image-key DSL replay.
- `e889d25`: explicitly load the primary image-key audit helper.

Only `script/support/bilingual_acceptance/qa_trial.rb` and its new DSL regression
file changed; production `app/`, schema and dependencies did not. The rehearsal
includes a further ordinary merge of that exact head. The 3,353-test full result
above predates these QA-only changes; the new test, DSL shortcut regressions and
all `test/scripts` were run separately after this merge. **72 tests / 297 assertions / 0 failures / 0 errors / 0 skips passed.**
This is still a fixture-based check, not a real private replay. The initial #31
baseline remains 3,250 tests at e9c6521; it is not relabelled a baseline of e889d25.
That checkpoint recorded e889d25, its 1040/3 and 808/0 counts, and the
initial SHA as provenance. D2 below advances the inventory to c5f04bc, with
1041/3 versus main and 809/0 versus staging. Root integrations remain seven; #31 was refreshed twice
because of concurrent development. No remote #31 head was changed by this audit.

## Conditional cleanup and final topology

No closure/deletion was performed. Preserve immutable commit/PR references in this
audit and release notes before any later cleanup.

| Candidate | Evidence and condition |
| --- | --- |
| consolidated-bilingual-pairing-qa alias | Exact same SHA as #28; redundant name, provided the canonical #28 history remains retained |
| fix/distillator-bilingual-publishability-20261125; fix/fresh-wringer-snapshot-blocking-issues | Exact ancestors already in staging; inspect release references before deleting names |
| #14/#15/#20/#21/#24/#25/#26/#27/#28 branches and PRs | Current heads already in #29/#31. Close as incorporated only after destination integration is accepted, not because tests merely exist |
| #29/#30/#31/#32/#35/#7 | Their heads are parents/ancestors of rehearsal. Keep open now; closure may cite an approved replacement integration PR, preserving unfinished acceptance/Health follow-ons as issues |
| cleanup-history / #2 | Tracing already in staging, but production release not performed; do not describe it as already in main |
| #3 | Its head is the permanent staging branch. Old base is cleanup-history; supersede the old PR when the actual staging-to-main release exists; never delete staging |
| helper-cleanup / Website-context | Preserve alternative work outside the candidate. A helper merge in context-plumbing or a closed old PR does not prove service behavior safely shipped to main/staging |
| transition-migration-guard | Safe retirement only after its unique guard commit is accepted in staging; not previously incorporated |
| docker / recursion | Keep separately until explicit obsolete-work confirmation and optional archival tag/PR record. No blanket deletion or old-code merge |
| this rehearsal | Short-lived: retire only after its accepted successor retains the audit, merge resolutions, regression tests and ancestry |

Long term: `main` for controlled production releases, `harden-dsl-reliability` as
the single accepted integration baseline, and short-lived feature branches based
on current staging. Multi-PR stacks should declare immutable dependency SHAs and
be flattened operationally through a reviewed integration PR, not history rewriting.
Independent unfinished resolver/legacy experiments remain explicit exceptions
until accepted or confirmed obsolete. No permanent extra integration trunk is
recommended. Do not shrink to two names by discarding unresolved behavior.

## D2 implementation and guarded final verification

The active helper now uses main’s external Place policy. Only JSON boolean
`match=true` qualifies an external Place; high scores, exact names, `match=false`,
missing flags and string `"true"` do not. Place Search Exceptions apply after
confirmation, scoped to that RDF class. Results keep their existing URIs and names.
Multiple confirmed alternatives are returned without choosing a score winner.

The existing province-constrained request remains available for clean Place queries.
Local Condenser lookup still runs first and avoids external requests when it finds
selected local data. Other entity-class selection heuristics are unchanged. Failed
HTTP responses, malformed result lists and missing result envelopes fail with the
existing structured LinkedDataLookupError; they are not treated as empty successful
lookups. Existing cache values survive failed refreshes. Manual Statements remain
authoritative and are not refreshed; selection flags and RDF identities are tested.
No code delegates to the isolated Cckg resolver.

Ten new Place-policy tests cover confirmed versus false/missing/string flags,
score-only exact names, geographical ambiguity, province request context,
class-scoped Search Exceptions, selected/reviewed local matches, failed HTTP and
malformed responses, retained caches and manual Statements. Four older expectations
were updated **because D2 intentionally rejects the former unconfirmed Place
associations**, not to hide an unrelated failure. Recorded cassettes, Partytime
candidate HTML/JSON, frozen RDF and private data were not changed.

The Partytime fixture has no confirmation flags. It now remains externally
unlinked, with six original Dates retained. The exporter’s existing EventSeries
query needs a location, so this unresolved response is not evidence of a successful
six-subevent export. A separate synthetic retained-reviewed-location case preserves
the original six-subevent assertion and location URI. This does not claim the
recorded Partytime candidate was reviewed or that its real-data acceptance passed.

PR #31 commit `c5f04bcd616c512d0bf3ebc0e179043ff5e56704` was incorporated with an
ordinary two-parent merge. Its only change replaces Minitest-style mocks in the
sitemap replay regression with Mocha expectations. The requested commit and the
previous source heads remain in the rehearsal ancestry; main, staging, #31 and the
inactive alternative branch were not modified by this follow-up.

The restored executor forbids AF_UNIX sockets. The local guarded shell script now
supports explicit `--pghost 127.0.0.1` for **non-reset** runs only. Default transport
and all schema/owner/database/migration checks remain. Remote hosts, inherited
PGHOSTADDR/URLs and TCP resets are rejected; two new shell-contract regressions
verify refusal and stale-schema handling. No guard was disabled. A new UTF8 PG17
cluster on loopback port 55435 contains only the dedicated database
`footlight_condenser_consolidation_d2_test`; initialization used the checked-in
schema and matching metadata before invoking the wrapper. Existing application
or QA databases were not used.

Observed focused verification through the actual guarded shell runner:
**115 tests / 403 assertions / 0 failures / 0 errors / 0 skips**. Final full-suite
result: **3,367 tests / 21,359 assertions / 0 failures / 0 errors / 1 existing ticket-extraction sentinel skip**.

```bash
bash script/run_local_tests.sh --pghost 127.0.0.1 \
  --db footlight_condenser_consolidation_d2_test --pgport 55435 -- \
  test/controllers test/docs test/helpers test/integration test/jobs test/mailers \
  test/models test/presenters test/queries test/scripts test/serializers \
  test/services test/shared test/tasks test/test_hygiene \
  test/foreign_key_ordered_fixtures_test.rb
```

Real-data acceptance remains separate. No new private PdA/Cogeco RDF replay, live
Artsdata reconciliation or publication was executed for D2. The prior report’s
frozen-versus-snapshot differences, four original PdA EventSeries failures and
incomplete Cogeco Location/asynchronous-enrichment evidence remain blockers; they
are not relabelled passing by unit tests. A new replay must measure reduced
unconfirmed Place associations and publication eligibility, prove reviewed links
and identities persist, and classify unavailable confirmation evidence explicitly.
The isolated alternative remains at `14c588487fd9c14a7a0733c4cccd56bdfa8933bd`.

Additional D2 verification: **42 JavaScript tests passed**; the shell runner’s
standalone fake-command suite passed **13 tests / 81 assertions**. The first D2
broad run had one policy-dependent cache-proxy test failure: its synthetic hits
had no confirmation flags. The test now explicitly marks its intended confirmed
hits, adds an unconfirmed high-score hit, retains both original self-link
assertions and adds request/cache-hit assertions. Final guarded regression above
includes this correction. No recorded fixture or frozen expected RDF was changed.
