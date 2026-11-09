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

## P3 Constraints & anti-goals (M/L)

- No public API change: everything touched is internal to `ExpressionBuilder`.
- Not a fallback: a shape the slots cannot cover must not be sent to another strategy, since the reader's placeholders are what the slots are built from.
- No fix for #6252 (a NULL slot under CteUnion) or #6281 (a nested CteUnion finalizes the root).

## P4 Unknowns (M/L)

- U-1 Do the reader's placeholders at `ProcessCteUnionBatch` equal the finalized ones? — resolved-by probe: `FinalizeProjection` finalizes before and after eager completion (`ExpressionBuilder.QueryBuilder.cs:217,240`), `SqlPlaceholderExpression.Equals` keys on `SelectQuery`, `Path`, `Index`, `ConvertType`, and TO-1 … TO-5 would fail on a lookup miss.
- U-2 Can a root placeholder register as a CTE field? — resolved-by probe: `EagerContext` shares the parent's `SelectQuery`; TO-1 … TO-5 go through `RegisterVirtualField`. A placeholder of another query would throw `Placeholder belongs to different context` (`CteContext.cs`), not observed in TO-7.
- U-3 Is the separate-query path reachable on master? — resolved-by probe: with a throw in it, none of the 634 `EagerLoad*` tests on SQLite.MS reached it; after this change it is unreachable by the condition itself. The user's call: one statement instead of two is the better outcome either way.
- U-4 Does the SQL change? — resolved-by user answer: left to `test-all`; local runs write no baselines (P10).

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

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.EagerLoadUnion.cs:ProcessCteUnionBatch` — slots from the reader; the key as a parameter; no mode switch; no `queryParameter`.
- E-2 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.EagerLoadUnion.cs:SetupCteUnionQuery` — lookup by placeholder; the key parameter replaced by slot 1.
- E-3 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.EagerLoadUnion.cs:BuildCteUnionHarvester,CteUnionHarvester` — removed.
- E-4 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.EagerLoad.cs:CompleteEagerLoadingExpressions` — the call and a comment.
- E-5 `Tests/Linq/Linq/EagerLoadingStrategyUnionTests.cs` — TO-1 … TO-7.

## P7 Impact map (M/L)

- `CteUnionHarvester` and `BuildCteUnionHarvester` (Grep across `Source/LinqToDB`: only `ExpressionBuilder.EagerLoadUnion.cs`) — covered by E-3
- `IStepMaterializer` (`Harvester.cs`, `QueryRunner.cs`) keeps its other implementers `DetachedHarvester<T>` and `Harvester<TKey,T>` — out-of-scope
- `HasCteUnionQuery` (`ExpressionBuilder.EagerLoad.cs`, `ExpressionBuilder.cs`): now set by every successful CteUnion batch, which every one reaching commit already was on the shapes that worked — covered by E-1
- `ProcessCteUnionBatch` callers (Grep: one, `ExpressionBuilder.EagerLoad.cs`) — covered by E-4
- #6111's row marker in `FirstSingleBuilder.MakeExpression` — TO-9; its test stays gated on #5823 until this merges — deferred: #6111's sync
- #6281 / #6282 change `QueryFinalizedRequested` and its comment next to E-1 — deferred: a small merge conflict for whichever lands second

## P8 Test obligations (M/L)

Conventions (`.claude/docs/testing.md` → *Test layout*): the fixture owning CteUnion, its local hierarchy, one call per line.

- TO-1 `ParentReadsComputedMember`: `Name + "_x"` beside a collection — providers: all but Access and Firebird below 3, as the fixture's tests — proof: red→green
- TO-2 `ParentReadsKeyItDoesNotProject`: `new { c.Name, … c.Id … }` — providers: as TO-1 — proof: red→green
- TO-3 `ParentReadsCheckedAggregate`: `Max` beside a collection — providers: as TO-1 — proof: red→green
- TO-4 `ParentReadsOnlyTheKey`: only a collection, one reader — providers: as TO-1, direct only (the count is client-side) — proof: red→green
- TO-5 `ParentReadsColumnOfAnUntranslatedConcat` — providers: as TO-1 — proof: red→green
- TO-6 `ParentReadsColumnsOfAClientValue` — providers: as TO-1 — proof: characterization (green on master)
- TO-7 `ParentIsAGrouping` — providers: as TO-1 — proof: characterization (green on master)
- TO-8 the existing `EagerLoad*` suites — providers: SQLite, SqlServer, PostgreSQL locally, the rest in CI — proof: characterization
- TO-9 #6111's `MarkerSurvivesCteUnion` with this change applied — providers: SQLite — proof: red→green (reports `Test passed but is marked with [ActiveIssue]`)

## P9 Verification gates

- G-01: pass — `worktree-test.ps1` `EagerLoad*` on SQLite.MS, SqlServer.2019.MS, PostgreSQL.16: 1669 tests, 0 failed, 20 skipped; TO-1 … TO-5 red on master with the P1 errors; TO-9 as stated, `QueryBatch*` on SQLite.MS otherwise green.
- G-02: skipped — local runs wrote no baselines (a new test's file did not appear either); `test-all` on the PR is the measurement.
- G-03: n/a — no public member.
- G-04: n/a — no public member.
- G-05: pass — Release `Source/LinqToDB` `net10.0` and `netstandard2.0`, Release `Tests/Linq` `net10.0`: 0 errors.
- G-06: n/a
- G-07: pass — nothing under `Tests/Tests.Playground/`.
- G-08: n/a — no path under `SqlQuery/` or `Translation/` in P6.
- G-09: pass — the critic's read of the first version's diff, see P12; the redesign followed it and was not re-read.

## P10 Adjudicated (M/L)

- The carrier's parent branch now holds what the reader reads, so CteUnion SQL and baselines may change; not measured locally, `test-all` measures it.
- The Oracle / Informix note at the carrier `ORDER BY` predates this and is left to CI.
- Reachability of the removed path is measured on `EagerLoad*` / SQLite.MS only (U-3).

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

Review (fable, 2026-11-09, read of the first version's diff): **weak.** Objections and what changed:
- Key placeholders finalized ahead of time predicted a later pass, and needed the "keys only with scalars" gate — D-2 reads slot 1 instead, both gone.
- `includeDefaultIfEmpty: true` is a no-op, since the reader holds no such node by then — back to `false`, tests green.
- A parent with only a collection would move to two statements — measured: on master it fails; D-2 makes it one statement (TO-4).
- A checked aggregate would hit an `InvalidCastException` in the rebuild — the mechanism did not hold: on master the shape fails with `Expression is not a placeholder`, and it is green here (TO-3).
- A placeholder of another query would throw outside the fallback — not observed (TO-7); left open as stated in U-2.
