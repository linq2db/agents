# Work plan: issue-5823-cteunion-parent-slots — the CteUnion parent row reads what its slots do not hold

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-11-09 (the user, after the critic's review; written after the probes that shaped it)  ·  **Branch:** issue/5823-cteunion-parent-slots
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

#5823. `CteUnion` rebuilds the parent row from carrier slots, built from the parent's projection through the CTE and matched to the finalized reader's placeholders by position. Measured on master 0678d1dfba, SQLite.MS: a computed member and a correlation key the projection leaves out fail with `must be reducible node`; a checked aggregate fails with `Expression is not a placeholder`; a parent holding only a collection, and a concat the SQL cannot translate, fail with `Table not found`.

## P2 Success criteria

- SC-1 A computed member beside a collection reads its value.  → TO-1
- SC-2 A correlation key the projection leaves out still loads the collection.  → TO-2
- SC-3 A checked aggregate beside a collection reads its value.  → TO-3
- SC-4 A parent holding only a collection reads it in one statement.  → TO-4
- SC-5 An untranslated concat beside a collection reads its value.  → TO-5
- SC-6 Shapes that worked keep working.  → TO-6, TO-7, TO-8
- SC-7 A `QueryBatch` row marker, read beside a value, survives the rebuild (#6111).  → TO-9
- SC-8 A parent with its own rows that reads no column, beside a collection that does not correlate with it, returns one row per parent row (A-3).  → TO-10
- SC-9 A constructed root that a filter or a `Take` empties returns no row (A-4).  → TO-11, TO-12

## P3 Constraints & anti-goals (M/L)

- No public API change: everything touched is internal to `ExpressionBuilder`.
- Not a fallback: a shape the slots cannot cover must not be sent to another strategy, since the reader's placeholders are what the slots are built from.
- No fix for #6252 (a NULL slot under CteUnion) or #6281 (a nested CteUnion finalizes the root).

## P4 Unknowns (M/L)

- U-1 Do the reader's placeholders at `ProcessCteUnionBatch` equal the finalized ones? — resolved-by probe: `FinalizeProjection` finalizes before and after eager completion (`ExpressionBuilder.QueryBuilder.cs:217,240`), `SqlPlaceholderExpression.Equals` keys on `SelectQuery`, `Path`, `Index`, `ConvertType`, and TO-1 … TO-5 would fail on a lookup miss.
- U-2 Can a root placeholder register as a CTE field? — resolved-by probe: `EagerContext` shares the parent's `SelectQuery`; TO-1 … TO-5 go through `RegisterVirtualField`. A placeholder of another query would throw `Placeholder belongs to different context` (`CteContext.cs`), not observed in TO-7.
- U-3 Is the separate-query path reachable on master? — resolved-by probe: with a throw in it, none of the 634 `EagerLoad*` tests on SQLite.MS reached it; after this change it is unreachable by the condition itself. The user's call: one statement instead of two is the better outcome either way.
- U-4 Does the SQL change? — resolved-by user answer: left to `test-all`; local runs write no baselines (P10).
- U-5 Does the swapped `mainPlaceholders` producer change the `synthesizeParent` test? — resolved-by probe (A-3): yes. The reader holds no placeholder for a constant or a captured value, where master's set (the projection through the CTE under `ForSetProjection`) held one. SQLite.MS, 7 parent rows, uncorrelated child: master 7 / 5d4b7baafa 1 for `X = 1` and for a captured value; 0 / 1 over an empty parent; a collection-only parent 1 / 1.
- U-6 Which other shapes does the synthesize decision reach? — resolved-by probe (A-4), SQLite.MS, master 3fb3a5ccd1 / 5d4b7baafa / A-3 head f329f96ff8: `SelectQuery(…).Take(0)` and `Take(n = 0)` 0 / 1 / 1; `SelectQuery(…).Where(_ => flag)` with `flag = false`, with a constant 0 / 1 / 0 and collection-only 1 / 1 / 0; a table parent's `FirstOrDefault()` over no row null / row / null; an outer `OrderBy` 7 / 1 / 7; an array parent (`new[] { 1, 2, 3 }.AsQueryable(db)`) reading no column 1 / 1 / SQL error. The error is not the parent branch's: `new[] { 1, 2, 3 }.AsQueryable(db).Select(i => 5)` renders `SELECT  WHERE 1 = 0 UNION ALL VALUES …` and fails the same way with no eager load (P10). On Firebird 2.5, `SelectQuery(() => new { X = 1 }).Take(0)` returns a row with or without eager loading; Firebird 5 returns none (P10).

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — what the slots hold

- **chosen:** one slot per placeholder of the parent's reader, with eager nodes taken out first, because their sequence and predicate hold parent placeholders the rebuilt row does not read. Lookup by placeholder.
- **rejected:** a fallback on any mismatch, which #5823 allows — keeps the failure's cause and costs those queries the single statement. A narrow fallback for the batch row marker (`RowMarkerInParent`) — hid the same cause for one consumer, withdrawn by the user.
- **why this:** the slots hold exactly what is read.
- **failure mode of the choice:** placeholders that differ only in `Path` or `ConvertType` over one column take a slot each, which reaches `MaxColumnCount` sooner.

### D-2 — the collections' key

- **chosen:** the lookup reads the carrier's key slot through a parameter that `SetupCteUnionQuery` replaces, as `ExecutionContextParam` is.
- **rejected:** data slots for the keys, the first version — predicted what the second finalization would produce (critic).
- **why this:** slot 1 already holds the key in the type `GetList` takes, on both the parent and the child rows.
- **failure mode of the choice:** none measured; a `synthesizeParent` row reads `default(TCarrier)`, whose slot 1 is the zero-dependency key `0`.

### D-3 — the separate-query path

- **chosen:** remove `BuildCteUnionHarvester` and `CteUnionHarvester` in this PR.
- **rejected:** a follow-up PR — leaves code on master that this change made unreachable.
- **why this:** the user's call; a parent with only keys now takes one statement.
- **failure mode of the choice:** the removed harvester could join a combined command; a query that used it would now read as one statement instead. Not measured beyond U-3.

### D-4 — which parent is synthesized (A-3)

- **chosen:** only a constructed root (`IsOneConstructedRow`: a FROM-less select under unfiltered single-source subqueries) that carries no column and no key. Any other parent goes through the parent branch, which works with no data slot.
- **rejected:** the reader's placeholder count, the shipped version — a table parent of a constant or a captured value came back as one row (U-5). Master's `ForSetProjection` count — restores the constant shapes, but keeps master's one row for a collection-only parent.
- **why this:** one synthesized row is right only where the parent is one row by construction.
- **failure mode of the choice:** a `Take(0)` over a constructed root was still synthesized as one row, where master returned none (U-6). A-4 admits only a missing `TakeValue` or a positive constant, which keeps `First()`; a `Take` known only at run time takes the parent branch. An array parent reading no column now reaches the zero-field `VALUES` rendering defect instead of returning one row (P10).

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.EagerLoadUnion.cs:ProcessCteUnionBatch,IsOneConstructedRow` — slots from the reader; the key as a parameter; no mode switch; no `queryParameter`; `synthesizeParent` only for a constructed root (D-4, A-3).
- E-2 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.EagerLoadUnion.cs:SetupCteUnionQuery` — lookup by placeholder; the key parameter replaced by slot 1.
- E-3 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.EagerLoadUnion.cs:BuildCteUnionHarvester,CteUnionHarvester` — removed.
- E-4 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.EagerLoad.cs:CompleteEagerLoadingExpressions` — the call and a comment.
- E-5 `Tests/Linq/Linq/EagerLoadingStrategyUnionTests.cs` — TO-1 … TO-7, TO-10, TO-11, TO-12.

## P7 Impact map (M/L)

- `CteUnionHarvester` and `BuildCteUnionHarvester` (Grep across `Source/LinqToDB`: only `ExpressionBuilder.EagerLoadUnion.cs`) — covered by E-3
- `IStepMaterializer` (`Harvester.cs`, `QueryRunner.cs`) keeps its other implementers `DetachedHarvester<T>` and `Harvester<TKey,T>` — out-of-scope
- `HasCteUnionQuery` (`ExpressionBuilder.EagerLoad.cs`, `ExpressionBuilder.cs`): now set by every successful CteUnion batch, which every one reaching commit already was on the shapes that worked — covered by E-1
- `ProcessCteUnionBatch` callers (Grep: one, `ExpressionBuilder.EagerLoad.cs`) — covered by E-4
- #6111's row marker in `FirstSingleBuilder.MakeExpression` — TO-9; its test stays gated on #5823 until this merges — deferred: #6111's sync
- #6281 / #6282 change `QueryFinalizedRequested` and its comment next to E-1 — deferred: a small merge conflict for whichever lands second
- `synthesizeParent`'s readers (`CteUnionResultEnumerable`, `parentSetId`) and the comments that state its condition (`ProcessCteUnionBatch` simplified-branch note, `SetupCteUnionQuery` yield note) — covered by E-1 (A-3)

## P8 Test obligations (M/L)

Conventions (`.claude/docs/testing.md` → *Test layout*): the fixture owning CteUnion, its local hierarchy, one call per line.

- TO-1 `ParentReadsComputedMember`: `Name + "_x"` beside a collection — providers: all but native Access, which fails the KeyedQuery fallback of a correlated collection with "Query input must contain at least one table or query" (measured, A-3; Firebird 2.5 passes) — proof: red→green
- TO-2 `ParentReadsKeyItDoesNotProject`: `new { c.Name, … c.Id … }` — providers: as TO-1 — proof: red→green
- TO-3 `ParentReadsCheckedAggregate`: `Max` beside a collection — providers: as TO-1, YDB and ClickHouse refusing it (`[ThrowsRequiresCorrelatedSubquery]`, A-1) — proof: red→green
- TO-4 `ParentReadsOnlyTheKey`: only a collection, one reader where CteUnion runs, two where it falls back to KeyedQuery (no CTE, or Firebird 2.5 with no window functions) — providers: as TO-1, the count direct only (client-side) — proof: red→green
- TO-5 `ParentReadsColumnOfAnUntranslatedConcat` — providers: as TO-1 — proof: red→green
- TO-6 `ParentReadsColumnsOfAClientValue` — providers: as TO-1 — proof: characterization (green on master)
- TO-7 `ParentIsAGrouping` — providers: as TO-1 — proof: characterization (green on master)
- TO-8 the existing `EagerLoad*` suites — providers: SQLite, SqlServer, PostgreSQL locally, the rest in CI — proof: characterization
- TO-9 #6111's `MarkerSurvivesCteUnion` with this change applied — providers: SQLite — proof: red→green (reports `Test passed but is marked with [ActiveIssue]`)
- TO-10 `ParentReadsNoColumn`: a table parent projecting a constant, a captured value, or only an uncorrelated collection, the constant over an empty parent, under an outer `OrderBy`, and `FirstOrDefault()` over no row; asserts one row per company (none for the empty parent, `null` for the `FirstOrDefault`) and every row's collection — providers: all, native Access included (no correlation, no key list) — proof: red→green (red at 5d4b7baafa on the constant shape; on master only the collection-only shape is red, U-5, U-6)
- TO-11 `ConstructedParentFilteredToNoRow` (A-4, split in A-5): a constructed root filtered by a captured `false`, with a constant and collection-only; asserts no row — providers: all but native Access, which rejects the FROM-less select ("Syntax error (missing operator) in query expression") — proof: red→green (red at 5d4b7baafa; on master red on the collection-only filter, U-6)
- TO-12 `ConstructedParentTakenToNoRow` (A-4, split in A-5): a constructed root under `Take(0)`, `Take(n = 0)` and `Take(() => 0)`, asserting no row, and under `Take(() => 1)`, asserting its one row and collection — providers: all but native Access (as TO-11); Firebird 2.5 and Informix gated `[ActiveIssue(6540)]`, whose FROM-less branch drops `FIRST` with or without eager loading (U-6) — proof: red→green (red at f329f96ff8 on `Take`; `Take(() => 0)` red under the mutation that drops `and > 0`)

## P9 Verification gates

- G-01: pass — `worktree-test.ps1` `EagerLoad*` on SQLite.MS, SqlServer.2019.MS, PostgreSQL.16: 1669 tests, 0 failed, 20 skipped; TO-1 … TO-5 red on master with the P1 errors; TO-9 as stated, `QueryBatch*` on SQLite.MS otherwise green. Per obligation, at 1866fb8340 (A-3) unless stated:
  - TO-1 `ParentReadsComputedMember`, TO-2 `ParentReadsKeyItDoesNotProject`, TO-5 `ParentReadsColumnOfAnUntranslatedConcat`: red on master (P1); green on SQLite.MS, PostgreSQL.16, Oracle.11.Managed, Firebird.2.5, remote included; native Access red with the TO-1 error.
  - TO-3 `ParentReadsCheckedAggregate`: red on master (P1); green as TO-1; YDB and ClickHouse.Octonica refuse it as declared (A-1).
  - TO-4 `ParentReadsOnlyTheKey`: red on master (P1); one reader on SQLite.MS, PostgreSQL.16, Oracle.11.Managed; two on SqlCe, Sybase.Managed (A-1) and Firebird.2.5 (A-3); 66 baselines on the CI run at 5d4b7baafa (A-2).
  - TO-6 `ParentReadsColumnsOfAClientValue`, TO-7 `ParentIsAGrouping`: green on master and here, providers as TO-1.
  - TO-8: `EagerLoadingStrategyUnionTests` on SQLite.MS 157/157, remote included; `test-all` 26250 green at 5d4b7baafa, 26294 started at f329f96ff8.
  - TO-9: as above, not re-run.
  - TO-10 `ParentReadsNoColumn`: red at 5d4b7baafa on SQLite.MS (`withConstant.Count` 1, expected 3); green on SQLite.MS, PostgreSQL.16, Oracle.11.Managed, Firebird.2.5, Access.Ace.Odbc, remote included. The `OrderBy` and `FirstOrDefault` arms (A-4): red at 5d4b7baafa by the U-6 probes; green at `3bf78840b0` on SQLite.MS, PostgreSQL.16, Oracle.11.Managed, SqlServer.2022.MS, Sybase.Managed, Firebird.2.5 and Access.Ace.Odbc, remote included.
  - TO-11 `ConstructedParentFilteredToNoRow`: red at 5d4b7baafa by the U-6 probes; green at `1fd47cb750` on SQLite.MS and Firebird.2.5, at `3bf78840b0` (as one test with TO-12) on PostgreSQL.16, Oracle.11.Managed, SqlServer.2022.MS and Sybase.Managed, remote included; native Access measured red ("Syntax error (missing operator)").
  - TO-12 `ConstructedParentTakenToNoRow`: `Take(0)` red at f329f96ff8 (U-6 probes); green at `1fd47cb750` on SQLite.MS, at `3bf78840b0` on the providers of TO-11; Firebird.2.5 inconclusive under its `[ActiveIssue(6540)]`, so the gate matched locally; Informix.DB2 failed the `Take(0)` arm on CI run 46296554478 at `3bf78840b0`, before the gate, and its gate is unrun. The mutation that drops `and > 0` turns only `takeZeroConstant` red on SQLite.MS.
  - TO-8 at the merged tree `4520b33dbf`: `EagerLoadingStrategyUnionTests` on SQLite.MS 161/161, Access.Ace.Odbc 32/32, remote included; `test-all` 26356 started there.
  - `test-diff-sweep.ps1 -Ref HEAD` at `4520b33dbf`: every category 0 except `narrowedSets` 9 and `throwsGates` 1; `narrowedWithoutReason` 0 (the sweep now reads the reason above `[Test]` for a parameter-line attribute). `throwsGates` is TO-3's declared refusal.
- G-02: skipped — local runs wrote no baselines (a new test's file did not appear either); `test-all` on the PR is the measurement.
- G-03: n/a — no public member.
- G-04: n/a — no public member.
- G-05: pass — Release `Source/LinqToDB` `net10.0` and `netstandard2.0`, Release `Tests/Linq` `net10.0`: 0 errors.
- G-06: n/a
- G-07: pass — nothing under `Tests/Tests.Playground/`.
- G-08: n/a — no path under `SqlQuery/` or `Translation/` in P6.
- G-09: pass — `code-reviewer` passes (fable) read the shipped diff at `5d4b7baafa` (raised what A-3 fixes), the A-3 + A-4 delta at `3bf78840b0` (MIN004, SUG001, NIT005, fixed in A-5), and A-5's commit `1fd47cb750` (no finding). Open from that last read: TO-12's gate message on CI and its new `Take(() => n)` arms on Informix are unrun until `test-all` 26356.

## P10 Adjudicated (M/L)

- The carrier's parent branch now holds what the reader reads, so CteUnion SQL and baselines may change; not measured locally, `test-all` measures it.
- The Oracle / Informix note at the carrier `ORDER BY` predates this and is left to CI.
- Reachability of the removed path is measured on `EagerLoad*` / SQLite.MS only (U-3).
- An array parent (`AsQueryable(db)` over a local array) that reads no column, beside a collection, returned one row on master and now fails with SQL that a zero-field `VALUES` renders; the same rendering fails `new[] { 1, 2, 3 }.AsQueryable(db).Select(i => 5)` with no eager load. A separate defect, #6102 (reach path added in a comment), not fixed here (U-6).
- Firebird 2.5 and Informix drop `FIRST` from a FROM-less select, so `Take(0)` there returns a row with or without eager loading; #6540 (Informix added in a comment), gated on TO-12, not fixed here (U-6).
- `SelectQuery(…).Take(0).FirstOrDefault()` returns a row on every provider measured, with no eager load; #6552, not fixed here.

## P11 Amendments (M/L)

- A-1 (2026-11-27, MaceWindu's review at 297487d7c) — 447061cdbb: TO-4 expects two readers where CteUnion falls back to KeyedQuery (`IsCteSupported`); TO-3 declares `[ThrowsRequiresCorrelatedSubquery]` (YDB, ClickHouse) and asserts the row count; the seven tests exclude `AllNativeAccess` rather than `AllAccess`, so they run on Access LibRed. Master merged in 9a3624c154.
- A-2 (2026-11-28, MaceWindu's MIN002 at 447061cdb) — 5e757383d1: TO-4 counts readers with `SelectQueryCounter` instead of its own `UseTracing` callback, which replaced the default trace handler and wrote no baselines; it runs remote too. Master merged in 5d4b7baafa.
- A-3 (2026-11-29, the fable review at 5d4b7baafa) — 1866fb8340: a table parent whose reader holds no placeholder, beside an uncorrelated collection, was synthesized as one row (U-5); only a constructed root is now (D-4), with TO-10. The two comments stating the old condition are rewritten. The added `#region` is removed. TO-1 … TO-7 drop the copied Firebird 2.5 exclusion, which they pass, and state the measured native Access failure; TO-4 counts Firebird 2.5 among the KeyedQuery fallbacks. Master merged in f329f96ff8.
  re-derives: P2 (SC-8), P4 (U-5), P5 (D-4), P6 (E-1, E-5), P7, P8 (TO-1, TO-2, TO-3, TO-4, TO-10), P9 (G-01, G-09)
  conventions: testing.md → Test layout (no `#region` around added tests), A narrowed provider set is a claim / State the reason at the attribute (each exclusion measured, see G-01), Gating an assertion failure, a sibling's capability idioms (TO-4's reader count through `IsCteSupported`, run on each side of the CteUnion / KeyedQuery capability); test-diff-sweep.ps1 -Ref HEAD at `f329f96ff8`: chains 0, nestedChains 0, narrowedSets 7, narrowedWithoutReason 7 (reasons above `[Test]`, see G-01), shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 1
- A-4 (2026-11-29, A-3's critic round) — 3bf78840b0: `IsOneConstructedRow` admits only a missing `TakeValue` or a positive int constant, which keeps `First()` (D-4's failure mode, U-6). TO-10 gains an outer `OrderBy` and a `FirstOrDefault()` over no row; TO-11 covers a constructed root that a filter or a `Take` empties. P10 records the array parent and Firebird 2.5's `Take(0)`.
  re-derives: P2 (SC-9), P4 (U-6), P5 (D-4), P8 (TO-10, TO-11), P10
  conventions: testing.md → Test layout, A narrowed provider set is a claim / State the reason at the attribute (each exclusion measured, see G-01), Gating an assertion failure, a sibling's capability idioms; test-diff-sweep.ps1 -Ref HEAD at `4520b33dbf`: chains 0, nestedChains 0, narrowedSets 9, narrowedWithoutReason 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 1
- A-5 (2026-11-30, the fable review of 3bf78840b0 and the Informix CI leg of run 46296554478) — 1fd47cb750: TO-11 is split into TO-11 (filter, Firebird 2.5 back in) and TO-12 (`Take`), gated `[ActiveIssue(6540)]` for Firebird 2.5 and Informix, whose FROM-less branch drops `FIRST`. `Take(() => 0)` and `Take(() => 1)` pin the guard's positive check (MIN004); the comment above `parentIsOneConstructedRow` is reworded (NIT005). Master merged in 4520b33dbf.
  re-derives: P8 (TO-11, TO-12), P9 (G-01), P10
  conventions: testing.md → Test layout, A narrowed provider set is a claim / State the reason at the attribute, Gating an assertion failure (the gate anchors on `should be empty but had{0}1{1}item`, matched on Firebird.2.5 locally), a sibling's capability idioms; test-diff-sweep.ps1 -Ref HEAD at `4520b33dbf`: chains 0, nestedChains 0, narrowedSets 9, narrowedWithoutReason 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 1

## P12 Critic verdict (M/L)

Review (fable, 2026-11-09, read of the first version's diff): **weak.** Objections and what changed:
- Key placeholders finalized ahead of time predicted a later pass, and needed the "keys only with scalars" gate — D-2 reads slot 1 instead, both gone.
- `includeDefaultIfEmpty: true` is a no-op, since the reader holds no such node by then — back to `false`, tests green.
- A parent with only a collection would move to two statements — measured: on master it fails; D-2 makes it one statement (TO-4).
- A checked aggregate would hit an `InvalidCastException` in the rebuild — the mechanism did not hold: on master the shape fails with `Expression is not a placeholder`, and it is green here (TO-3).
- A placeholder of another query would throw outside the fallback — not observed (TO-7); left open as stated in U-2.

**Delta round A-3** (fable, 2026-11-29, reviewed `1866fb8340`): **weak.** No disproof of D-4; every point reasoned from source, nothing run. Open:
- `IsOneConstructedRow` checks `SkipValue` but not `Select.TakeValue`: a `Take(n)` that empties a constructed root, literal or a parameter equal to 0, is synthesized as one row, where by U-5's mechanism master returned none for a constant. D-4's failure-mode line understates it. A guard admitting only a null or a `SqlValue >= 1` keeps `First()`.
- No obligation pins the predicate's own clauses: a constructed root filtered by a captured `false` should return no row and has no TO, and the two constructed-root tests stay green under an always-false mutant.
- An enumerable parent (`new[] { … }.AsQueryable(db)`) that reads no column now takes the parent branch over a `VALUES` table with no fields; unprobed.
- TO-10 has no outer-`OrderBy` arm (a CTE whose only column is a `ROW_NUMBER`) and no `FirstOrDefault` arm on a table parent; it is unmeasured on SqlServer and SqlCe, and `test-all` 26294 is unread.
Found sound by reading: table, `FromSql`, CTE and enumerable sources add their table in the constructor; set operations, joins and `DefaultIfEmpty` land on the walked chain; `First()` and `Distinct` over a constructed root stay synthesized; `synthesizeParent` has no reader outside `CteUnionResultEnumerable`.
Answered: the `Take` guard and the filter / `Take` / `OrderBy` / `FirstOrDefault` arms by A-4 (probed, U-6), their pinning and provider gates by A-5; the array parent by P10 (#6102); SqlServer measured at `3bf78840b0`, SqlCe left to `test-all`.
Not re-attacked: `1fd47cb750` (A-5) — it splits a test, adds two arms and a gate, and rewords one comment; no decision or edit-point changes, and a `code-reviewer` pass read it (G-09).
