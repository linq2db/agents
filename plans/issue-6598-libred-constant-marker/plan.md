# Work plan: issue-6598-libred-constant-marker — Access LibRed takes the constant row marker

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-07 (user, after critic round 2)  ·  **Branch:** issue/6598-libred-constant-marker
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`AccessDataProvider` sets `SqlProviderFlags.IsAccessBuggyLeftJoinConstantNullability = true` for every Access provider (`Source/LinqToDB/Internal/DataProvider/Access/AccessDataProvider.cs:70`), LibRed included. The flag works around an ACE defect: ACE returns a derived table's constant column for a NULL-extended row instead of NULL. LibRed does not have that defect (ChrisJollyAU, #6598 comment, measured on LibRed: a `1 AS [c1]` column of a LEFT-joined derived table reads NULL on an unmatched row, in the projection, in a CASE and under `IS NULL` in WHERE, over VALUES and over a table). Because LibRed carries the flag, its three readers send LibRed down the Access workaround and LibRed returns wrong rows:

- `SelectQueryOptimizerVisitor.cs:2990` (`JoinMoveSubQueryUp`): with no row marker, the constant-marker wrapper is skipped, so a nullable computed column is lifted unguarded. `JoinOptimizeTests.OuterJoinedSiblingProjectionWithoutAnyMarker` (OR ON over a table) and `OuterJoinedSiblingProjectionOverValuesWithoutAnyMarker` (OR ON over VALUES) read `{ ChildID = 22, N = 2 }` where `N = null` is due; both are gated `[ActiveIssue(6534, Configurations = [TestProvName.AllAccess])]` (`JoinOptimizeTests.cs:1093`, `:1301`).
- `SelectQueryOptimizerVisitor.cs:3248` (`GetNotNullMarker`): returns no marker under the flag.
- `DefaultIfEmptyBuilder.cs:42` (`PrepareNoNullConditions`): keeps master's pre-#6483 marker choice, so an enclosing value read through an outer-joined sequence that projects no non-nullable value of its own is not guarded (`JoinOptimizeTests.OuterSourceProjectionKeepsMatchedRowsOnAccess`, `:1912-1913`: "the unmatched ones still get the enclosing value there").

## P2 Success criteria

- SC-1 On Access.LibRed.Mdb / Access.LibRed.Accdb (direct and `.LinqService`), `OuterJoinedSiblingProjectionWithoutAnyMarker` and `OuterJoinedSiblingProjectionOverValuesWithoutAnyMarker` return `N = null` for ChildID 22 with no gate.  → TO-1, TO-2
- SC-2 On LibRed, an enclosing value read through an outer-joined sequence without an own non-nullable value is NULL for an unmatched row (`OuterSourceProjectionReadsNullWithoutMatch`, run on LibRed).  → TO-3
- SC-3 (demoted to a P3 constraint in round 1 — no test can fail on it, U-4; see P10.)
- SC-4 No test fails on LibRed in the fixtures that carry the readers' shapes — `FullyQualifiedName~` (substring) filters `Tests.Linq.{JoinOptimizeTests,DefaultIfEmptyTests,JoinTests,SelectManyTests,AssociationTests,SelectTests,ConcatUnionTests,JoinToLimitedTests,ComplexTests,CachingTests,AggregationTests,GroupByTests,WhereTests}` and `Tests.xUpdate.{Update,Delete,Insert}` — and `JoinOptimizeTests` keeps its native-Access outcome.  → TO-5
- SC-5 The SQLite-only `OuterSource*` shapes pass on LibRed's new arm and stay covered there by CI's LibRed leg.  → TO-7

## P3 Constraints & anti-goals (M/L)

- Native Access (OleDb, ODBC; ACE and Jet) keeps `IsAccessBuggyLeftJoinConstantNullability = true`: the ACE defect is real there.
- No change to the flag's readers or to `SqlProviderFlags`; no SQL change on any non-Access provider.
- LibRed's emitted SQL changes only for shapes that reach one of the three readers (constant-marker wrapper, `GetNotNullMarker`, `PrepareNoNullConditions`).

## P4 Unknowns (M/L)

- U-1 Does LibRed NULL-extend a derived table's constant on the shapes linq2db emits? — resolved-by probe (2026-12-07): with E-1 alone, both #6534-gated tests report "passed but marked" on LibRed.Mdb / LibRed.Accdb, direct and `.LinqService`; with E-1..E-5, `OuterSourceProjectionReadsNullWithoutMatch` passes on both. Yes.
- U-2 Which existing tests change outcome on LibRed when the flag is cleared? — resolved-by probe (2026-12-07, net10.0, `JoinOptimizeTests` filter). Master arm (`origin/master` 95a6f7c4f): LibRed.Mdb 32 passed / 4 skipped, LibRed.Accdb 32 / 4, Ace.OleDb 26 / 2, SQLite.MS 87 / 0. E-1 only: LibRed 32 passed + 4 "passed but marked" (the two #6534 gates × direct/remote), nothing else changed; Ace.OleDb 26 / 2, SQLite.MS 87. E-1..E-5: LibRed 36 / 0 / 0, Ace.OleDb 26 / 2 skipped / 0, SQLite.MS 87 / 0 / 0. Only the gated tests change.
- U-4 Does native ACE still need the flag? — resolved-by probe (2026-12-07, mutation B: flag `false` for every Access provider): Ace.OleDb `JoinOptimizeTests|DefaultIfEmptyTests|JoinTests` 308 tests, 0 failed; `OuterJoinedSiblingProjectionWithoutAnyMarker` still reads `N = 2` (gate holds), now through the constant-marker wrapper ACE does not NULL-extend. So ACE has the defect, but no test in these fixtures depends on the workaround; whether any test elsewhere does is out of this PR's scope (P3) — follow-up candidate.
- U-5 Does clearing the flag break anything else on LibRed? — resolved-by probe (2026-12-07, net10.0, final code + widened `OuterSource*`; all filters `FullyQualifiedName~` substring; no `GroupJoinTests` class exists, the term matched nothing). Batch 1 `Tests.Linq.{JoinOptimizeTests,DefaultIfEmptyTests,JoinTests,SelectManyTests,AssociationTests}` + `Tests.xUpdate.{Update,Delete,Insert}`: LibRed.Accdb 1026 tests, 1021 passed / 5 skipped / 0 failed; LibRed.Mdb 452 + 572 (split for the 1000-test cap), 0 failed. Batch 2 (round 2 — the remaining fixtures with the most `DefaultIfEmpty(` uses) on LibRed.Accdb: `Tests.Linq.{SelectTests,ConcatUnionTests,JoinToLimitedTests,ComplexTests}` 766 tests, 762 / 4 / 0; `Tests.Linq.{CachingTests,AggregationTests,GroupByTests,WhereTests}` 712 tests, 710 / 2 / 0. No.
- U-6 Do the SQLite-only `OuterSource*` shapes pass on LibRed? — resolved-by probe (attribute widened): all 17 (`:1451`–`:1878`), direct and `.LinqService`, pass on LibRed.Mdb (44 tests in the run, 0 failed) — including the two `DefaultIfEmpty().Max()` shapes the comments said Access cannot convert. Yes; the widening is kept (D-2).
- U-7 Does any LibRed test reach `GetNotNullMarker`'s constant arm (`SelectQueryOptimizerVisitor.cs:3251`, newly reachable past `:3248`)? — resolved-by probe: the arm replaced by a throw. LibRed.Accdb, the five join fixtures (≈450 tests): 0 reach it. Control SQLite.MS, same fixtures, 437 tests: 2 reach it (`JoinTests.NestedOuterApplyTakeWithInnerJoinKeepsUnmatchedRows`, `JoinOptimizeTests.OuterSourceProjectionInEagerLoadReadsNullWithoutMatch`) — the probe is live; LibRed's shape of those tests takes another path. Round 2: the new test `OuterJoinedSiblingProjectionOverDistinctWithoutAnyMarker` (E-8) reaches it on LibRed — logged SQL `LEFT JOIN (SELECT DISTINCT [n].[A], [n].[B], 1 as [c1] FROM [NullableOnlyRow] [n]) [n_1] … WHEN [n_1].[c1] IS NULL THEN NULL` — and passes, direct and `.LinqService`; on Ace.OleDb it reads `N = 2` for ChildID 22 (the #6534 defect, gated).
- U-3 Does the remote path (`.LinqService`) carry the server's flag value? — resolved-by scout: `SqlProviderFlags.IsAccessBuggyLeftJoinConstantNullability` is `[DataMember(Order = 49)]` (`SqlProviderFlags.cs:440-441`) and `RemoteContextTests.cs:165,192` asserts it round-trips, so a LibRed remote context gets `false` from the server's provider.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Clear the flag for LibRed in the provider constructor

- **chosen:** `SqlProviderFlags.IsAccessBuggyLeftJoinConstantNullability = provider != AccessProvider.LibRed;` at `AccessDataProvider.cs:70`, with a one-line reason, in the form `IsParameterOrderDependent` uses at `:60-61`.
- **rejected:** (a) keep the flag on LibRed and extend the column markers (#6597's route) to OR conditions — an OR has no column that is non-NULL on every matched row, so there is no marker to take; LibRed would still differ from every other provider for no engine reason. (b) skip the lift when no marker exists (#6598 candidate 1) — gives up the flattening on a provider that handles the general path. (c) a new LibRed-specific flag — the existing flag already describes exactly the ACE defect; LibRed simply does not have it.
- **why this:** the flag names an engine defect; LibRed's engine does not have it, so the provider should not claim it. One setter, no reader changes.
- **failure mode of the choice:** a LibRed shape that only worked because of the workaround (e.g. a shape the workaround made produce different but accepted SQL) changes outcome. U-2 measures it on the fixtures that reach the readers; CI's LibRed leg runs the whole suite.

### D-2 — Test coverage follows the provider split

- **chosen (amended round 1):** narrow the two #6534 `[ActiveIssue]` gates from `AllAccess` to native Access (`OverValuesWithoutAnyMarker` already excludes native Access, so its gate goes); keep `OuterSourceProjectionKeepsMatchedRowsOnAccess` on `AllAccess` (it passes on LibRed's new arm too); add `TestProvName.AllAccessLibRed` to `OuterSourceProjectionReadsNullWithoutMatch` and to the 17 SQLite-only `OuterSource*` / `OuterAndOwn*` / `OuterEntity*` / `NonNullableOuterSource*` tests (`:1451`–`:1878`); reword every comment that says "Access" where it means native Access, tests and the three reader comments in `Source/`.
- **rejected:** (a) keeping the 17 tests SQLite-only (draft) — the "builder decision" they were narrowed for now forks on a provider flag, and LibRed is the only provider changing arm; U-6 measured them green there, so CI's LibRed leg is the cheap guard. (b) narrowing `KeepsMatchedRowsOnAccess` to native Access (draft E-4) — no measured provider reason.
- **why this:** each gate and narrowed set states a measured provider reason; the reason now holds for native Access only.
- **failure mode of the choice:** LibRed's run time grows by 36 test cases; a LibRed engine regression on these shapes now fails CI rather than going unseen.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/DataProvider/Access/AccessDataProvider.cs:AccessDataProvider(ctor)` — `IsAccessBuggyLeftJoinConstantNullability = provider != AccessProvider.LibRed`, with a reason comment.
- E-2 `Tests/Linq/Linq/JoinOptimizeTests.cs:OuterJoinedSiblingProjectionWithoutAnyMarker` — gate `AllAccess` → `AllNativeAccess`; comment says native Access.
- E-3 `Tests/Linq/Linq/JoinOptimizeTests.cs:OuterJoinedSiblingProjectionOverValuesWithoutAnyMarker` — remove the gate (the test already excludes native Access); comment updated.
- E-4 `Tests/Linq/Linq/JoinOptimizeTests.cs:OuterSourceProjectionKeepsMatchedRowsOnAccess` — stays `AllAccess` (amended round 1); comment says native Access and that LibRed reads the same matched rows through the guard.
- E-5 `Tests/Linq/Linq/JoinOptimizeTests.cs:OuterSourceProjectionReadsNullWithoutMatch` — add `TestProvName.AllAccessLibRed`; the comment above it says the builder reads a provider flag, and native Access keeps its old markers.
- E-6 `Tests/Linq/Linq/JoinOptimizeTests.cs:1451–1878` — the 17 SQLite-only tests take `TestProvName.AllAccessLibRed`; "SQLite only" → "SQLite and LibRed"; `:1617`, `:1875` say native Access cannot convert `DefaultIfEmpty().Max()`.
- E-8 `Tests/Linq/Linq/JoinOptimizeTests.cs:OuterJoinedSiblingProjectionOverDistinctWithoutAnyMarker` (new) — `OuterJoinedSiblingProjectionWithoutAnyMarker` over `t.Select(n => new { n.A, n.B }).Distinct()` with a duplicate row (amended A-1: over `KeyedNullableRow`, whose `Id` the projection leaves out); `[DataSources]`, same Ydb `ThrowsForProvider` and `[ActiveIssue(6534, AllNativeAccess)]` as the sibling.
- E-9 `Tests/Linq/Linq/JoinOptimizeTests.cs:OuterSourceProjectionOverScalarSubqueryReadsNullWithoutMatch` (new, A-1) — a filtered `db.SelectQuery(() => … .Max(…))` under `DefaultIfEmpty` that projects an enclosing value; LibRed only.
- E-7 Comment-only: `JoinOptimizeTests.cs:1065` and `DefaultIfEmptyBuilder.cs:44`, `SelectQueryOptimizerVisitor.cs:2988`, `:3202` — "Access" → "native Access". No code change in the readers (P3 holds).

## P7 Impact map (M/L)

- `Source/LinqToDB/Internal/DataProvider/Access/AccessDataProvider.cs:70` — the only setter (searched `IsAccessBuggyLeftJoinConstantNullability` across `Source/` and `Tests/` at `origin/master` 95a6f7c4f) — covered by E-1
- `Source/LinqToDB/Internal/SqlQuery/Visitors/SelectQueryOptimizerVisitor.cs:2990` — reader, constant-marker wrapper — covered by E-1 (behaviour follows the flag)
- `Source/LinqToDB/Internal/SqlQuery/Visitors/SelectQueryOptimizerVisitor.cs:3248` — reader, `GetNotNullMarker` early return — covered by E-1
- `Source/LinqToDB/Internal/Linq/Builder/DefaultIfEmptyBuilder.cs:42` — reader, `PrepareNoNullConditions` — covered by E-1
- `Source/LinqToDB/Internal/SqlProvider/SqlProviderFlags.cs:441,878,966` — declaration, hash, equality; the flags differ per provider already, so LibRed's query-cache key just carries a different value — out-of-scope
- `Tests/Linq/Linq/RemoteContextTests.cs:165,192` — sets the flag explicitly and checks the round trip — out-of-scope (independent of the provider's default)
- `Tests/Linq/Linq/JoinOptimizeTests.cs:1093,1301` — the two `[ActiveIssue(6534, AllAccess)]` gates (searched `ActiveIssue(6534` across `Tests/`, 2 hits) — covered by E-2, E-3
- `Tests/Linq/Linq/JoinOptimizeTests.cs:1915,1951,1968` — the `[IncludeDataSources(… AllAccess …)]` tests in the area (searched `IncludeDataSources\(.*AllAccess` over JoinOptimizeTests, JoinTests, SelectManyTests, DefaultIfEmptyTests, GroupJoinTests, AssociationTests: 3 hits) — `:1915` covered by E-4; `:1951`, `:1968` use an own non-nullable marker, which takes no flag path — out-of-scope, run in TO-5
- `Tests/Linq/Linq/JoinOptimizeTests.cs:1426-1430` and the 17 SQLite-only tests (`:1451`–`:1878`) — covered by E-5, E-6
- Comments naming Access as the provider without NULL-extension: `JoinOptimizeTests.cs:1065`, `:1089`, `:1297`, `:1426-1428`, `:1617`, `:1875`, `:1912-1913`; `DefaultIfEmptyBuilder.cs:44`, `SelectQueryOptimizerVisitor.cs:2988`, `:3202` (round-1 critic sweep: `AccessProvider\.LibRed|Access does not|NULL-extend|constant marker` over `Source/LinqToDB`, `NULL-extend|constant marker|old markers|6534|constant column` over `Tests/`) — covered by E-2..E-7
- Plans and KB: `plans/fix-defaultifempty-sibling-source-null/plan.md` A-2 ("Keep master on Access") keyed on the flag; `feature-access-libred*` plans record no decision on it (searched `IsAccessBuggyLeftJoinConstantNullability|constant` in both) — out-of-scope; the A-2 decision follows the flag, so LibRed leaves it by construction

## P8 Test obligations (M/L)

- TO-1 `JoinOptimizeTests.OuterJoinedSiblingProjectionWithoutAnyMarker` passes ungated on LibRed: ChildID 22 reads `N = null` (master: `N = 2`, gated) — providers: Access.LibRed.Mdb, Access.LibRed.Accdb (+ `.LinqService`) — proof: red→green
- TO-2 `JoinOptimizeTests.OuterJoinedSiblingProjectionOverValuesWithoutAnyMarker` passes ungated on LibRed (master: `N = 2`, gated) — providers: Access.LibRed.Mdb, Access.LibRed.Accdb (+ `.LinqService`) — proof: red→green
- TO-3 `JoinOptimizeTests.OuterSourceProjectionReadsNullWithoutMatch` passes on LibRed: children without grandchildren read `V = null` (master LibRed: the enclosing `Value1`) — providers: Access.LibRed.Mdb, Access.LibRed.Accdb (+ `.LinqService`), SQLite.MS — proof: red→green
- TO-4 Native Access keeps the workaround: the `AllNativeAccess` gate on TO-1's test still reports "still failing as expected", and `OuterSourceProjectionKeepsMatchedRowsOnAccess` passes — providers: Access.Ace.OleDb — proof: characterization. The planned control (E-1 widened to all providers turns TO-1 red on Ace.OleDb) cannot disagree: measured, ACE reads `N = 2` on both paths (U-4), so the gate holds either way. What the mutation does show is the split D-1 rests on: the same constant-marker path that fixes LibRed leaves ACE wrong.
- TO-6 Red arm for TO-1..TO-3 with the test edits in place: mutation A (flag `true` for all Access, E-2..E-5 kept) — LibRed.Mdb / LibRed.Accdb, direct and `.LinqService`, 6 failed each: TO-1/TO-2 `{ ChildID = 22, N =  } <> { ChildID = 22, N = 2 }`, TO-3 `{ ChildID = 61, V =  } <> { ChildID = 61, V = 6 }` (and siblings) — proof: red→green (measured 2026-12-07)
- TO-5 No new failure: `JoinOptimizeTests` on Access.LibRed.Mdb, Access.LibRed.Accdb, Access.Ace.OleDb, SQLite.MS; plus the U-5 set on both LibRed providers — proof: characterization (U-5, G-01)
- TO-8 `OuterJoinedSiblingProjectionOverDistinctWithoutAnyMarker` reaches `:3251` on LibRed (logged SQL) and passes there; gated on native Access — providers: LibRed.Accdb, LibRed.Mdb, Ace.OleDb, SQLite.MS (+ `.LinqService`) — proof: characterization of the arm's engine half (A-2); red arm is TO-6's mutation (flag `true` skips the arm). Amended A-1: removing `!query.IsDistinct` from `GetNotNullMarker` returns 4 rows instead of 3 (SQLite.MS, DuckDB, both LibRed; direct + remote); YDB reaches its gated JOIN error
- TO-9 (A-1) `JoinOptimizeTests.OuterSourceProjectionOverScalarSubqueryReadsNullWithoutMatch`: parents 1 and 5 read `P = null` — providers: Access.LibRed.Mdb, Access.LibRed.Accdb (+ `.LinqService`) — proof: red→green (flag `true`: parent 1 reads 1)
- TO-7 The 17 widened tests pass on LibRed, direct and `.LinqService` — providers: Access.LibRed.Mdb (U-6), both LibRed in G-01 — proof: characterization

## P9 Verification gates

- G-01: local, net10.0 Debug, final code before E-8 (2026-12-07): `JoinOptimizeTests` — LibRed.Mdb 72 / 0 / 0, LibRed.Accdb 72 / 0 / 0, Ace.OleDb 26 passed / 2 skipped (native #6534 gate) / 0, SQLite.MS 87 / 0 / 0. E-8 alone: LibRed.Accdb (in U-5 batch 2) and LibRed.Mdb pass direct + remote, Ace.OleDb 2 skipped (gate), SQLite.MS passes.
- G-01 (A-1, commit 81ef2764f, net10.0 Debug, 2026-12-14): TO-8 `OuterJoinedSiblingProjectionOverDistinctWithoutAnyMarker` passes on LibRed.Mdb, LibRed.Accdb, SQLite.MS, DuckDB, YDB (direct + remote), gated on Ace.OleDb; TO-9 `OuterSourceProjectionOverScalarSubqueryReadsNullWithoutMatch` passes on both LibRed (direct + remote). TO-1 `OuterJoinedSiblingProjectionWithoutAnyMarker`, TO-2 `OuterJoinedSiblingProjectionOverValuesWithoutAnyMarker`, TO-3 `OuterSourceProjectionReadsNullWithoutMatch`, TO-4 `OuterSourceProjectionKeepsMatchedRowsOnAccess`, TO-5, TO-6 and TO-7 stand on the 2026-12-07 run above; their tests did not change. `test-diff-sweep.ps1` at `81ef2764f`: chains 0, regionBlocks 0, narrowedWithoutReason 0.
- G-02: CI — the `zz_Access_LibRed` leg (`Build/Azure/pipelines/templates/test-matrix.yml:518`) green on the PR head; plus the full test-all run for E-8 on the other providers. — pass: run 49342456022 attempt 1 and Azure 27127 on 81ef2764f, read 2026-12-14: 27 GitHub legs green, `zz_Access_LibRed`, native Access, DB2 / Informix / DuckDB and YDB / Sybase included; Azure green. One leg red, `Lin b_ClickHouse`, 1 of 33973 tests: `PreferServerFunc1("ClickHouse.Octonica.LinqService")` cancelled after 19 s, the #6327 flake, not this PR; leg re-run as attempt 2. E-8 did not fail on any provider. Baselines read at `baselines/pr_6617` 7b474dcde65: the E-8 captures have one SQL shape; LibRed's changed `CorrelatedMultiColumnSelectQuerySourceUsedTwiceIsNotCopied` now equals SQLite's text. The red leg skipped its baselines commit, so the ClickHouse E-8 captures are still the 19a9511ff ones until attempt 2 commits. Round before (19a9511ff, run 47888789035): E-8 red on YDB, fixed by A-1.
- G-03: `dotnet build Tests/Linq/Tests.csproj -c Release -f net10.0` — pass: 0 warnings, 0 errors (2026-12-14, 81ef2764f)

## P10 Adjudicated (M/L)

- A-1 SC-3 / P3 "native Access keeps the flag" is guarded by the setter alone, not by a test: U-4 measured that no test in the join fixtures separates the two arms on ACE. Accepted: the constraint is a design decision (keep the workaround where the defect is real); whether ACE needs the workaround at all is a follow-up question, not this PR's.
- A-2 (rewritten round 2) `GetNotNullMarker`'s constant arm (`:3251`) is newly reachable on LibRed. It is reached for a `SelectQuery` source with no non-nullable SqlField/SqlColumn column and no set operation (`:3236` exits for those) whenever the `:3240-3243` guard fails: DISTINCT, GROUP BY, an aggregate, a RIGHT/FULL join on the main table, or a main source with no marker of its own (all-nullable table, VALUES, raw SQL). In each case a constant column adds one equal value to every row, so it changes neither row count nor DISTINCT / grouping. Engine half measured for DISTINCT by E-8 (U-7); the grouped / RIGHT-FULL / VALUES variants are reasoned, unprobed.
- A-4 `DefaultIfEmptyBuilder.cs:57-58` (flag arm returns null when the sequence has no placeholder at all; `GetNotNullConditions` then throws at `:186`) is a path LibRed leaves: its arm (`:65-71`) always adds the special `NotNull` property. That can only turn a throw into a result. A candidate shape (`GrandChild.Where(…).Select(g => 1).DefaultIfEmpty()`) passed on SQLite, LibRed and Ace.OleDb alike, so it does not reach `:58`; reachability unestablished, not pursued.
- A-3 Jet / ODBC behaviour is asserted, not probed: their flag value does not change, so their outcome cannot.

## P11 Amendments (M/L)

### A-1 — Review round 1 (2026-12-14, user-approved): test fixes only, commit 81ef2764f

- Master merged as `1856d1f74`. In files P7 names it brought #6532 and #6133 (`SelectQueryOptimizerVisitor.cs`), #6111 (`AccessDataProvider.cs`, `DefaultIfEmptyBuilder.cs`, `SqlProviderFlags.cs`) and #6133 (`SqlProviderFlags.cs`). No hunk touches the flag's setter or its three readers, and no new `[ActiveIssue(6534)]` gate came in. #6534 is open.
- MAJ001: E-8's rows repeated `NullableOnlyRow.A`, YDB's primary key, so the insert failed there. The table also had no non-nullable column, so the test could not see the `IsDistinct` check. E-8 now uses `KeyedNullableRow` with an `Id` the projection leaves out.
- SUG001: the LibRed shape of the 2026-12-08 comment on #6534 is fixed by E-1 and had no test: E-9 / TO-9.
- conventions: `testing.md` → *Test layout* applied; swept with `test-diff-sweep.ps1` at `81ef2764f` over the PR diff — chains 0, nestedChains 0, narrowedSets 19, narrowedWithoutReason 0, issueCitedExclusions 1, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 1, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 1, continuationChains 0, oneLineQueries 0, dbLessFixtures 0; every narrowed set carries its reason. `KeyedNullableRow` is fixture-local beside `NullableOnlyRow`, which has no non-nullable key. The one `Throws*` gate (YDB on E-8, embeds `testing.md` → *Gating an assertion failure*, narrowed provider set and the sibling's capability idioms) is the sibling's, with its message pinned; G-01 ran it on YDB, direct and remote.
- class: duplicate `NullableOnlyRow.A` values in `JoinOptimizeTests.cs` — 7 other row sets, 0 hits.
- re-derives: TO-8, TO-9 (new), G-01, G-02, G-03. P4, P5 and P7 stand: no product code changed.
- critic: not re-run; no new decision and no product edit-point.

## P12 Critic verdict (M/L)

Round 1 (plan-critic, fable, 2026-12-07): **weak**. D-1 holds (one setter, three readers, no missed reader). Objections, with disposition:

- TO-5 ran one fixture on LibRed for readers every `DefaultIfEmpty()` reaches — accepted: widen to `DefaultIfEmptyTests|JoinTests|SelectManyTests|GroupJoinTests|AssociationTests` + `Tests/Linq/Update` on LibRed (U-5).
- 13 SQLite-only `OuterSource*` shapes never run on LibRed's new arm — accepted: one local run with the attribute widened (U-6); attributes stay per D-2.
- Reader `:3248` has no obligation — accepted: probe or P10 line.
- SC-3 / TO-4 cannot fail — accepted: SC-3 demoted to a P3 constraint, P10 line (unguarded by test; guarded by the one-line setter).
- Comment sweep incomplete (`JoinOptimizeTests.cs:1065`, `:1617`, `:1875`, `:1425` wording; Source `DefaultIfEmptyBuilder.cs:44`, `SelectQueryOptimizerVisitor.cs:2988`, `:3202`) — accepted.
- E-4 drops LibRed from a test that passes there — accepted: E-4 keeps `AllAccess`, comment reworded.

All six folded in (U-5, U-6, U-7, D-2 amended, E-4/E-6/E-7, TO-5/TO-7, P10 A-1..A-3).

Round 2 (plan-critic, fable, 2026-12-07): **weak** — design holds; round-1 objections 2, 4, 5, 6 resolved. Remaining, with disposition:

- P9 has no CI gate while three blocks lean on the LibRed leg, and ~150 `DefaultIfEmpty(` uses were unswept — accepted both: U-5 batch 2 swept the eight named fixtures locally (0 failed); P9 G-02 names the CI LibRed leg.
- `GroupJoinTests` does not exist; filter operator unstated — accepted: SC-4 / U-5 corrected, operator stated.
- A-2 under-enumerates the `:3251` reach conditions; engine half unmeasured — accepted: A-2 rewritten; E-8 added and measured (U-7).
- `:57-58` null-return path unaddressed — accepted: A-4.
- Nits: P7 line numbers shifted (now `:1916`/`:1952`/`:1969`, pre-E-8); `:1065` wording — left as is: "native Access and Oracle 11 read the sibling value … (#6534)" describes the current state, and LibRed's past is in the git history.
