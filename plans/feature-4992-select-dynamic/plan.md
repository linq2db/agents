# Work plan: feature-4992-select-dynamic — SelectDynamic as a plain Select expanded in expose

**Tier:** L  ·  **Status:** implemented  ·  **Approved-at:** 2026-12-20  ·  **Branch:** feature/4992-select-dynamic
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Tier L: new public API outside `LinqToDB.Internal.*`. The branch predates this plan (PR #6110); the plan covers the redesign the goal check of 2026-12-19 asked for (`rescope`, user chose the redesign). Line references are to `ce8bb1699` (the branch merged with master `2b8fa60ae`) unless marked otherwise.

## P1 Problem

`SelectDynamic` written inside a lambda (a sub-query, a correlated source, `CompiledQuery.Compile`) is run by `SelectDynamicSugarBuilder`, after the query cache key was taken. Everything it reads therefore has to be registered for by-value comparison (`BuildTimeArgumentReader`, +89 lines over master). Reported against that machinery and unanswered on the PR:

- A deferred key sequence is refused only when the query is built: a warm cache enumerates it and reuses the query (igor-tkachev, review of 2026-11-07, SUG002; Copilot threads of 2026-12-01).
- A compiled query enumerates deferred keys while hashing its cache key, before the refusal (igor-tkachev, 2026-12-01).
- Inline keys that are themselves collections (`new[] { keyList }`) fail, because the reader rebuilds the array element by element (Copilot, 2026-12-01).
- A `Sql.Property` value template does not work inline or in a compiled query: three tests gated on #5953 (`SelectDynamicTests.cs:85`, `:354`, `:787`).

Since the feature was split out, master gained what makes the machinery unnecessary: expose-time expansion of a runtime column set (`PivotExpander`, #5708 D-6) and materialization of a `MemberInit` that binds `DynamicColumnInfo` members (`ExpressionBuildVisitor.VisitMemberInit`, #5708 D-7).

## P2 Success criteria

- SC-1 Every shape the current suite covers (top-level, sub-query, correlated source, compiled query, set operations, remote) returns the same rows through a plain `Select`. → TO-1
- SC-2 A `Sql.Property` value template works in a sub-query, over a correlated source and in a compiled query; the three #5953 gates go. → TO-2
- SC-3 Deferred keys are refused without being enumerated in a sub-query, on a cold and on a warm cache, and in a compiled query that has not run yet. A compiled query that already ran refuses them after one enumeration (P10). → TO-3
- SC-4 Keys passed to a compiled query and changed in place select the new column set. → TO-4
- SC-5 Inline keys that are collections work. → TO-5
- SC-10 The key set is part of the query's identity even when the names do not change, and an inline call is never run on its own. → TO-11, TO-12
- SC-6 The branch's engine diff against master is the expose branch, the expander and the set-operation rules; `BuildTimeArgumentReader.cs` is identical to master. → TO-6
- SC-7 The set-operation rules change nothing for a member that is not a dynamic column. → TO-7
- SC-8 What a compiled query does with keys, or name-selector state, that it captures instead of taking as a parameter is decided, documented and pinned. → TO-8
- SC-9 Pivot cells in a set operation behave as D-4 states, with the difference from master named. → TO-9

## P3 Constraints & anti-goals

- The public signatures of both `SelectDynamic` overloads do not change.
- No SQL change for any query that does not call `SelectDynamic`, apart from the pivot set operations D-4 names. For `SelectDynamic` queries the SQL may change only for the better, read per provider in the baselines.
- `Unpivot` behaviour does not change. `Pivot` behaviour changes in one way: `Union` and `Intersect` of cells of different types, already refused on master, name the cell.
- The exception types and messages the suite asserts stay: `ArgumentException` for names, `LinqToDBException` for a missing store, a query-dependent argument, or keys that are a query.
- Not a general fix for #5953 outside `SelectDynamic`.

## P4 Unknowns

- U-1 Does a plain `Select` over a `MemberInit` with `DynamicColumnInfo` bindings carry every case the marker and its builder carry: set operations with different key sets and cell types, sub-queries, a compiled query, `LinqService`? — resolved-by probe, **measured: yes** (probe 2026-12-19, SQLite.MS direct and remote): `SelectDynamicTests`, `PivotDynamicTests`, `PivotTests`, `DynamicColumnsTests` and 9 new probe tests on a scratch build of D-1 and D-2, 399 cases, 388 passed, 4 skipped, 7 red. 5 of the 7 are U-3 and 2 are U-4; no case returned a wrong result. Other providers are unmeasured
- U-2 Which of the open reviewer reports are real on the current design? — resolved-by probe, **measured** (probe 2026-12-19, SQLite.MS direct and remote, on `ce8bb1699`): keys changed in place (R1) are **already correct**, through the key snapshot of #6444. Deferred keys (R2, R3) are enumerated once in a compiled query before the refusal, and accepted inline once a query with the same keys is cached. `new[] { keyList }` (R4) throws `InvalidCastException: Object cannot be stored in an array of this type`
- U-3 Does expanding before the arguments are visited make a `Sql.Property` template work inline? — resolved-by probe, **measured: yes** (probe 2026-12-19, SQLite.MS direct and remote): `SelectDynamicInlineInASubQuery`, `SelectDynamicOverACorrelatedSource` and `SelectDynamicInCompiledQueryWithPropertyTemplate` report "Test passed but is marked with [ActiveIssue]"
- U-4 In a compiled query whose key slot is already learned, `CompiledTable.GetInfo` hashes the argument before any build (`CompiledTable{T}.cs`, `GetCacheKey` → `DependentArgumentValues.GetHashCode`), so deferred keys passed after an array are enumerated once before the refusal. Does that happen? — resolved-by probe, **measured: yes**, one enumeration and then the refusal (`R2(warm: true)`, direct and remote). On a cold compiled query (`warm: false`) the count is 0. The current design enumerates once in both. P10 accepts the remaining case
- U-5 Does the expanded tree keep cache identity (same set hits; changed names, keys or template miss)? — resolved-by probe, **measured: yes** (probe 2026-12-19, SQLite.MS direct and remote): every `[QueryCacheTest]` method of `SelectDynamicTests` passes unchanged, `InlineSelectDynamicCachesByKeySet` (miss counts on the sub-query path) included
- U-6 What does the expansion cost per execution? — resolved-by scout: a call inside a lambda changes the tree in expose, so it misses the raw-tree cache bucket and runs the expose pass on every execution, as a pivot does (#5708 U-25). A top-level call is unaffected: it emits the `Select` when it is called. Unmeasured; no claim is made.
- U-8 Does the emitted SQL change? — resolved-by probe, **measured: no on four providers** (2026-12-20, implemented tree): `SelectDynamicTests` writes the SQL of every published baseline of `baselines/pr_6110` for SQLite.MS (23), DuckDB (9), Access.Ace.OleDb (9) and SqlCe (9). Other providers are read from the CI baselines
- U-14 Do two key sets with the same names share a query? — resolved-by probe, **measured: no**, with scalar and with record keys, at the top level and inside a query. One exception, not of this feature: a read-only member of an object key whose first value the optimizer drops from the SQL (`x.Eur * key.Factor` with a factor of 1) is replayed for the next key. A plain `Select` over the same constant does it too, on master of 2026-11-19 as well; a factor of 2, then 3, is right. That is #5843, and #6185 makes such a value a parameter (read in its diff, not run)
- U-7 Does the correlated case work on a provider with `LATERAL` and on the local providers without it? — resolved-by probe, **measured: yes** (2026-12-20): all 24 `SelectDynamicTests` cases pass without the #5953 gates on DuckDB, Access.Ace.OleDb and SqlCe each, with every plan item of that date applied (D-5, E-6, E-7, E-8 included)
- U-9 Does a compiled query follow keys or name-selector state it captures, changed in place or reassigned between calls? — resolved-by probe, **measured** (probe 2026-12-20, SQLite.MS direct and remote): the current branch follows all three; the redesign keeps the first column set in all three, silently. D-6
- U-10 What do pivot cells of different types (`int` against `decimal` / `long`) under one name do? — resolved-by probe, **measured** (probe 2026-12-20, SQLite.MS direct and remote). `Concat`: each branch's own cell on master, the branch and the redesign. `Union`: refused on all three, on master with "Could not decide which construction type to use", on the branch naming the cell. `Except`: **works on master and is refused on the branch**, a regression of the branch that predates the redesign. `Intersect`: refused on master with the same "Could not decide" message. With the rule limited to `Concat` and `Union`, `Except` returned master's rows and `Intersect` fell back to master's message (probe 3), so D-4 excludes `Except` alone. Cells are always lifted to nullable, so a `T` / `T?` pair cannot come from a pivot
- U-11 What does `SelectDynamic` over an in-memory `AsQueryable()` source do? — resolved-by probe, **measured**: `InvalidProgramException` on the redesign, `InvalidOperationException` ("There is no method 'SelectDynamicCore'") on the branch. E-1 refuses any source that is not a linq2db query at the call, through `GetLinqToDBSource` and its message
- U-12 Does `CastToTypeFromCompiledQueryParameter` pass on master? — resolved-by probe, **measured: yes** (2026-12-20, `0935928cf`, SQL Server 2022 with Microsoft.Data.SqlClient, 3 of 3 with the two `CreateDatabase` cases)
- U-13 Is a BCL iterator over an array (`array.Select(...)`) a collection on net10.0? — resolved-by probe, **measured: no**, it is refused like any deferred sequence. On the branch the same call was accepted when its source could be evaluated on the client, because the whole call was then run eagerly; the redesign refuses it in every position inside a lambda, as the documentation says
- U-15 (A-4) — does a declared column scale make Sybase.Managed read a fraction exactly on net11.0? — resolved-by scout: no. `AdoNetCore.AseClient` 0.19.2, decompiled, normalizes the mantissa, so `10.5` is `105` with exponent -1 at any scale, and `105 * (decimal)0.1d` is the value CI logged. Whole numbers have an exponent of 0 or more

## P5 Decisions

### D-1 — A call inside a lambda is expanded in `ExposeExpressionVisitor`, into a plain `Select`

- **chosen:** a branch beside `PivotExpander` in `VisitMethodCall` delegates to an internal `SelectDynamicExpander`. It reads the keys and the name selector against the current values, records the compiled-query slots they came from, and returns `Queryable.Select(source, selector)`. The source argument is never evaluated.
- **rejected:** keep `SelectDynamicSugarBuilder` and fix the reports one by one. It runs after the key is taken, so every value it reads needs a by-value registration, and each earlier review round found another gap there.
- **rejected:** `[EagerEvaluation]` on the overloads. Recorded dead end: it evaluates only client-evaluable arguments, and a template may contain `Sql.*` calls (`dead-ends.md`, EXPR-TRANS).
- **rejected:** `[ExpressionMethod]`. Its body has a fixed shape and cannot grow one member per key.
- **why this:** the key set decides the shape of the query, and expose is the last stage whose output is the cache key. A changed input is a different tree, so nothing has to be compared by value.
- **failure mode of the choice:** a branch in a visitor every query passes through; a wrong match is product-wide. It is bounded by the declaring type and the method name. An inline call pays U-6 on every execution.

### D-2 — A top-level call emits the same `Select` when it is called

- **chosen:** the public method builds the selector through the helper the expander uses and calls `CreateQuery` with `Queryable.Select`.
- **rejected:** keep the `SelectDynamicCore` marker for top-level calls only. Two routes to one projection would have to be kept in step.
- **why this:** one builder fewer, and everything `Select` already supports applies to the result.
- **failure mode of the choice:** a static selector that is a constructor call becomes `new T(args) { [name] = value }`, so materialization depends on D-7 of #5708 handling constructor arguments. Probe S3: a constructor result passes.

### D-3 — Keys that are a query or a deferred sequence stay refused inside a lambda

- **chosen:** keep `Error_ArgumentIsAQuery`, checked by the expander on every execution, before the keys are read.
- **rejected:** accept them and enumerate once per execution, as `Pivot`'s value set does. It is now possible without stale results, but it hides an extra database round trip per execution, which review asked to refuse.
- **why this:** it keeps the contract already agreed in review, and it now holds on a warm cache too.
- **failure mode of the choice:** `Pivot` and `SelectDynamic` differ on the same kind of argument. The XML docs say so for `keys`.

### D-4 — The set-operation rules stay and are scoped to dynamic columns

- **chosen:** keep the `MergeProjectionHelper` and `SetOperationBuilder` changes, with both nullable-merge arms conditioned on a dynamic column (SUG003).
- **rejected:** drop them. They concern any dynamic column in a set operation, hand-built trees and pivot cells included.
- **why this:** without the condition an ordinary `int` / `int?` pair could reach an assignment that `Expression.Bind` rejects, where master falls back.
- **scope of the different-types rule:** every set operation except `Except` / `ExceptAll`. Those return the left branch's rows, read as the left branch's type, and work on master (U-10). `Union` and `Intersect` are refused on master too; the rule only names the cell.
- **failure mode of the choice:** a dynamic column reached through a path that does not end in `DynamicColumnInfo` keeps master's behaviour. `Except` over cells whose types the database cannot compare fails, or compares loosely, in the database, as on master.

### D-5 — The compiled-query argument changes in the expose visitor are reverted to master

- **chosen:** `ResolveCompiledQueryArguments` and `IsCompilableArgument` go back to master, and `CastToTypeFromCompiledQueryParameter` leaves the PR.
- **rejected:** keep them. They exist because a name selector was materialized as a cached delegate; the expander caches only the names it returns.
- **why this:** they also reach `SqlFn`'s `data_type` selectors, which this feature has no reason to touch. The PR body records that the `SqlFn` test passes on master.
- **failure mode of the choice:** if a cached artifact still holds the selector, the first caller's data context stays alive. `CompiledQueryNameSelectorDoesNotRetainTheContext` covers it.

### D-6 — Keys and name-selector state a compiled query captures

**chosen: (a)**, by the user on 2026-12-20. The current branch follows a captured value that changes; the redesign cannot without the by-value registration it removes (U-9).

- **chosen, (a):** in a compiled query the expander refuses `keys` or a `nameSelector` that takes a value from a captured variable, and says to pass it as a parameter of the compiled query. Every node of the argument is checked, and only where a value comes from is judged:
  - a constant is accepted when its value is `null`, a value type, a string or reflection data (`Type`, the method of a static method group). Any other constant is refused: a closure, `this`, the target of an instance method group, an array that arrives as a bare constant (F#).
  - a static field must be `const` or `readonly`, a static property must have no setter.
  - every other node is accepted, members and calls on an accepted value included.
- **chosen, for the two lambdas:** `staticSelector` or `valueTemplate` read from a parameter of the compiled query is refused, as `Unpivot` refuses its arguments on master and as the branch did. The query would be built from the first call's lambda and reuse it.
- **rejected, (b):** the value is read on each build of the compiled query and not otherwise, and the XML docs say so. A build also happens for a new configuration, for another value of a keyed parameter and after the cache entry expires, so two contexts can see different column sets at once.
- **rejected:** keep the by-value comparison for this one case. It brings back the reader this redesign removes.
- **not covered by either option:** a captured `Expression` variable passed as `staticSelector` or `valueTemplate` is read per build, like a captured lambda passed to any operator of a compiled query (P10).
- **why (a):** the alternative returns the wrong column set with no error, and the caller's fix is one more parameter.
- **failure mode of (a):** a captured set that never changes is refused although it would have worked, and `Pivot` accepts the same shape. Three existing tests capture their keys this way and change (E-12). What is reached through an accepted value can still change and goes stale: the contents or a member of a `readonly` object, the result of a static method or of a get-only property, the state of a delegate or an object passed as a parameter (matched by instance, as #6221). The documentation says so.
- **failure mode of (b):** a captured set that changes keeps the first column set, silently.

## P6 Edit-points

- E-1 `Source/LinqToDB/LinqExtensions/LinqExtensions.SelectDynamic.cs` — emit `Select`; internal selector helper; remove the marker, `CompiledQueryDependentAttribute` and the tracker number in the docs (NIT003); update the remarks to the new semantics; refuse an in-memory source (U-11)
- E-2 `Source/LinqToDB/Internal/Linq/Builder/SelectDynamicExpander.cs` — new: the expansion, the selector both routes build, and the captured-value rule. A null argument throws `ArgumentNullException` naming it, from a helper that takes the name (CA2208 is an error); a string passed as keys is a collection of characters, as in the current reader
- E-3 `Source/LinqToDB/Internal/Linq/Builder/Visitors/ExposeExpressionVisitor.cs` — the branch; everything else back to master (D-5)
- E-4 `Source/LinqToDB/Internal/Linq/Builder/SelectDynamicBuilder.cs` — deleted
- E-5 `Source/LinqToDB/Internal/Linq/Builder/SelectDynamicSugarBuilder.cs` — deleted
- E-6 `Source/LinqToDB/Internal/Linq/Builder/BuildTimeArgumentReader.cs` — back to master
- E-7 `Source/LinqToDB/Internal/Linq/Builder/PivotExpander.cs` — share the query-parameter check with E-2 instead of copying it
- E-8 `Source/LinqToDB/Internal/Linq/Builder/MergeProjectionHelper.cs` — scope both nullable arms to dynamic columns (D-4)
- E-9 `Source/LinqToDB/Internal/Linq/Builder/SetOperationBuilder.cs` — the different-types rule skips `Except` and `ExceptAll` (D-4)
- E-10 `Source/LinqToDB/Internal/Common/ErrorHelper.cs` — already on the branch; drop any constant left without a user; add the captured-value and the lambda-parameter messages
- E-11 `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — follows E-1 and E-10
- E-12 `Tests/Linq/Linq/SelectDynamicTests.cs` — remove the #5953 gates; add TO-3, TO-4, TO-5, TO-8, TO-10 to TO-12 and the `SelectDynamic` half of TO-9. The three compiled tests that capture `factors` (`:466`, `:501`, `:597`) take it as a parameter; `CompiledQueryNameSelectorDoesNotRetainTheContext` keeps its parameter-reading selector and its retention check. Bring the whole fixture to the layout rules: no `#region`, one call per line, NUnit exception assertions; update comments that describe the removed mechanism. (A-4) The `[DataSources]` tests compare a fractional cell through `Fraction`, which requires a `decimal` and rounds it to 10 places; the data does not change
- E-13 `Tests/Linq/DataProvider/SqlServerFunctionsTests.cs` — back to master (D-5)
- E-14 `Tests/Linq/Linq/PivotDynamicTests.cs` — already on the branch: `PivotApiTakesNoOptionalArgument` covers `SelectDynamic`; add the pivot half of TO-9. (A-4) The #3360 comment on `ConcatReadsEachBranchCells` gives the measured types
- E-15 `Source/LinqToDB/Internal/Reflection/Methods.cs` — the two `SelectDynamic` definitions, so the expose branch matches methods rather than a name

## P7 Impact map

- `Source/LinqToDB/Internal/Linq/Builder/UnpivotBuilder.cs:279-286`, `UnpivotSugarBuilder.cs:27` — the other users of `BuildTimeArgumentReader`; none passes `parameterName`, so master's reader serves them unchanged. Searched `BuildTimeArgumentReader\.` across `Source`. — covered by E-6
- `Source/LinqToDB/CompiledQuery.cs:95-104` `CollectDependentArgumentIndexes` — finds key slots by `[SqlQueryDependent]`. Without the attribute the slot is learned from `MaterializedArgumentSlots` on the first build, so that build is repeated once. Searched `CollectDependentArgumentIndexes|SqlQueryDependentAttributeHelper` across `Source/LinqToDB`. — covered by E-1
- `Source/LinqToDB/Internal/Linq/CompiledTable{T}.cs` `GetInfo` / `GetDependentArgumentValues` — keys the cache on the recorded slots and stores a snapshot of collections. — covered by E-2
- `Source/LinqToDB/Internal/Linq/Builder/Visitors/ExposeExpressionVisitor.cs` `ResolveCompiledQueryArguments`, `RecordMaterializedArgumentSlots`, `EvaluateExpression` — also used by `PivotExpander` and `HandleSqlDependentParameters`; the revert restores the version master tests. — covered by E-3
- `SelectDynamicCore` / `_selectDynamicCoreMethodInfo` — referenced only by E-1 and E-4. Searched across `Source` and `Tests`. — covered by E-1
- `docs`, `Source/**/*.md`, `Build`, `NuGet` — no text names `SelectDynamic`. Searched case-insensitively. — out-of-scope
- `Tests/**` gates on #5953 — `SelectDynamicTests.cs:85`, `:354`, `:787`, no others. Searched `ActiveIssue\((5953|6221)`. Re-run on `origin/master` at every master merge. — covered by E-12
- `.claude/plans/feature-1475-pivot-unpivot/plan.md` D-6, D-7, U-16 to U-20, U-25 — the measured basis for this design; no constraint against it. Searched `PivotExpander|BuildTimeArgumentReader|SelectDynamic` across the plans. — out-of-scope
- `Source/LinqToDB/Internal/Linq/Builder/TableBuilder.cs:129-141` — a simple query-filter lambda is exposed during the build, after the key, with no accessor that re-reads it; the association and func-filter sites re-expose in an accessor. Searched `ExposeExpression\(` across `Source/LinqToDB`, 12 sites. — deferred: a `SelectDynamic` over mutable static state inside such a filter; `Pivot` has the same property (P10)
- #6221 (keys read through a member of a compiled-query parameter) — the recorded slot is the parent object, so it stays matched by instance. — deferred: tracked as #6221

## P8 Test obligations

- TO-1 the existing `SelectDynamicTests`, unchanged except for the gates, the three tests E-12 names and the rounded fractions (A-4) — providers: all, CI; Sybase.Managed on net11.0 is the leg that was red — proof: characterization
- TO-2 `SelectDynamicInlineInASubQuery`, `SelectDynamicInCompiledQueryWithPropertyTemplate`, `SelectDynamicOverACorrelatedSource` without their gates — providers: all for the first and third (before the push: SQLite.MS, DuckDB, Access.Ace.OleDb, SqlCe; the rest in CI), SQLite for the compiled one — proof: red→green. YDB: the sub-query arm is refused with `Error_Correlated_Subqueries` and pinned by `[ThrowsRequiresCorrelatedSubquery(simple: true)]` (A-3); ClickHouse runs a correlated `Any` and is left to CI (`test-all` 27507)
- TO-3 deferred keys from a `yield` iterator with an enumeration counter; every arm pins the message (`is a query`) and the count. Sub-query on a warm cache: 0. Sub-query cold, with a value template no other test uses: 0 (characterization, `InlineKeysLazyOverAQueryThrow` already passes). Compiled query cold: 0. Compiled query after an array call: 1, the accepted limit in P10 — providers: SQLite, direct and remote — proof: red→green
- TO-4 a compiled query whose `int[]` keys go from `{1, 398}` to `{2, 1}` in place (equal hashes) — providers: SQLite, direct and remote — proof: characterization
- TO-5 `new[] { keyList }` as inline keys — providers: SQLite, direct and remote — proof: red→green
- TO-6 `git diff origin/master` over `BuildTimeArgumentReader.cs` is empty — providers: n/a — proof: characterization
- TO-7 `SetOperatorTests` and `ConcatUnionTests` pass and their SQL is the published one. No input is known that brings an ordinary member to either nullable arm (C# inserts the `Convert`), so the dynamic-column condition of E-8 has no test that can go red; P10 records it as defensive — providers: SQLite locally, all in CI — proof: characterization
- TO-8 compiled query, one arm per entry of the rule. Refused on the first call, naming the argument: a captured variable, one inside `new[] { … }`, a member of a captured object, a method of a captured object, an assignable static field, a static property with a setter, an array as a bare constant, name-selector state, an instance method group; `staticSelector` and `valueTemplate` as parameters. Accepted, with the right columns: literals with a string in the selector, a `readonly` array, a member of a `readonly` object, a static method, a static method group, `CultureInfo.InvariantCulture.NumberFormat`, a nested lambda, a method and a settable member of a parameter. The method call, the bare constant and the method group are the arms that need the constant entry; the static arms need theirs — providers: SQLite, direct and remote — proof: red→green
- TO-9 cells `int` against `decimal` under one name, with one row equal in both branches, for `Pivot` and for `SelectDynamic`: `Concat` reads each branch's own cell; `Union`, `Intersect` and `IntersectAll` are refused and name the cell; `Except` and `ExceptAll` drop the equal row and return the rest as the left type — providers: SQLite (native `Except`), SqlCe (emulated), direct and remote where it applies — proof: red→green for `Except` against `ce8bb1699`. YDB: the pivot `Concat` arm is refused with "Uncompatible member" and gated on #3360, as `PivotsUnderConcat` is on master (A-3). The `Concat` arm of `SelectDynamic` requires its fractional cell to be a boxed `decimal`, so reading it as the other branch's `int` fails (A-4)
- TO-10 an in-memory source: refused at the call; inside a query (`local.AsQueryable().SelectDynamic(…)` in a filter) it is a source like any other and returns the right rows — providers: SQLite, direct and remote — proof: red→green
- TO-11 two key sets that give the same names, with scalar and with record keys, at the top level and inside a query: each returns its own values; the factors are ones the optimizer cannot drop (U-14) — providers: SQLite, direct and remote — proof: characterization
- TO-12 a table held in a variable as the source of an inline call: right rows for a collection of keys, deferred keys refused unread — providers: SQLite, direct and remote — proof: red→green

## P9 Verification gates

- G-01: pass for A-4 — on the tree committed as `e9e43a785`, net11.0 Testing: `SelectDynamicTests` 119 of 119 on SQLite.MS and 25 of 25 on Sybase.Managed, direct and remote, the 18 cases red in run 50677619715 included; `Tests.csproj` Release net10.0 with analyzers, 0 warnings. `test-diff-sweep.ps1` on `e9e43a785`: chains 0, nestedChains 0, narrowedSets 43, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 2, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 1, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. Before it: pass — on the committed tree `5dde05b3b`, net10.0 Release with analyzers: `SelectDynamicTests` 119 of 119 on SQLite.MS, direct and remote. The run before the TO-11 correction, the same tree but for that test: SQLite.MS 979 total, 893 passed, 82 skipped, 4 failed (all TO-11); DuckDB 25 of 25, Access.Ace.OleDb 25 of 25, SqlCe 187 of 187. `test-diff-sweep.ps1` on `ae25f83ad`: chains 0, nestedChains 0, narrowedSets 43, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 2, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 1 (`SelectDynamicInlineInASubQuery`, measured on YDB), continuationChains 0, oneLineQueries 0, dbLessFixtures 0. TO-2 and TO-9 on YDB with the A-3 markers: 25 passed, 4 skipped, 0 failed; SQLite.MS 123 of 123
  - TO-1: `SelectDynamicTests`, the fixture
  - TO-2: `SelectDynamicInlineInASubQuery`, `SelectDynamicOverACorrelatedSource`, `SelectDynamicInCompiledQueryWithPropertyTemplate`
  - TO-3: `DeferredKeysInASubQueryAreNotEnumerated`, `DeferredKeysInACompiledQueryThrow`
  - TO-4: `CompiledQueryFollowsKeysChangedInPlace`
  - TO-5: `InlineKeysThatAreLists`
  - TO-6: `git diff origin/master` over `BuildTimeArgumentReader.cs`, empty
  - TO-7: `SetOperatorTests`, `ConcatUnionTests`
  - TO-8: `CompiledQueryRefusesACapturedValue`, `CompiledQueryAcceptsAFixedValue`, `CompiledQueryRefusesALambdaParameter`
  - TO-9: `SetOperationsOfBothBranchesRefuseDifferentCellTypes`, `ExceptReadsItsFirstBranchCells`, `ConcatOfOneNameWithDifferentCellTypes`, `ConcatReadsEachBranchCells`
  - TO-10: `InMemorySourceThrows`, `InMemorySourceInsideAQuery`
  - TO-11: `SameNamesWithOtherKeysAreAnotherQuery`
  - TO-12: `InlineCallOverATable`
- G-02: blocked — CI: `test-all` on `e9e43a785`. On `ae25f83ad` Azure 27507 was green and GitHub run 50677619715 had one red leg, `u_YdbSybase`: 18 failures on Sybase.Managed net11.0, all the driver's inexact fraction (#6593, A-4). Read locally: the SQL of `SelectDynamicTests` equals all 50 published baselines of SQLite.MS, DuckDB, Access.Ace.OleDb and SqlCe
- G-03: pass — both overloads and the `ErrorHelper.SelectDynamic` constants are in `PublicAPI.Unshipped.txt`; the Release build reports no RS0016 / RS0017. The XML docs were read against D-2, D-3, D-4, D-6 and A-2
- G-04: n/a — additive API, no shipped member changed, `CompatibilitySuppressions.xml` untouched
- G-05: pass — `LinqToDB.csproj` Release `netstandard2.0` and `Tests.csproj` Release `net10.0`, 0 warnings, 0 errors
- G-06: pass — read in the diff against master: shared engine files change only at the edit-points
- G-07: pass — nothing under `Tests/Tests.Playground`; the probe fixtures live outside the branch
- G-09: pass — three code-reviewer reads of the diff (fable, 2026-12-20): the whole PR against `0935928cf`, the fixes it led to as committed in `5dde05b3b`, and the follow-up `ae25f83ad`; a fourth (fable, 2026-12-25) read the A-4 diff, committed unchanged as `e9e43a785`. covers: A-1..A-4. No blocker and no major; the last read had no finding on the code

What each needs: `test-diff-sweep.ps1` counts for G-01; CI baselines of the redesigned head, read per provider, for G-02; E-11 for G-03; Release `netstandard2.0` and `net10.0` builds for G-05; `review-pr` on the implemented diff for G-09.

## P10 Adjudicated

- The dynamic-column condition on the nullable merge arms (E-8) is defensive: no query is known that reaches them with an ordinary member, so no test proves it.
- An inline call repeats the expose pass on every execution (U-6): the same trade-off `Pivot` made, and the price of having nothing to compare by value.
- A compiled query that already ran with a collection enumerates deferred keys once before it refuses them (U-4), so an exception thrown by the sequence itself escapes first. The hash is taken over the raw argument in `DependentArgumentValues`, before anything knows the argument's role; changing it would alter the key of every `[SqlQueryDependent]` argument. `Pivot`'s value set has the same property.
- YDB has no correlated sub-query: `SelectDynamic` inside a correlated `Any` is refused there with `Error_Correlated_Subqueries`, as any correlated `Any` is.
- On YDB, `Concat` of two pivots whose cells differ in type is refused with "Uncompatible member": the measured message names the decimal `SUM` of one branch, `Decimal(35,9)`, against the other branch's NULL for that column, `Decimal(26,9)`. #3360, the same as `PivotsUnderConcat` on master (reasoned from that gate, not run on master). The test's comment gives these types since A-4. Message of the NAS run (2026-12-20): `Uncompatible member c1 types: Optional<Decimal(35,9)> and Optional<Decimal(26,9)>`.
- A value read from an object key that folds out of the SQL is replayed for another key with the same name (U-14): #5843, the same in a plain `Select`, fixed by #6185.
- `SelectDynamic` over an in-memory source is refused at the top level and works inside a query, where the collection becomes a `VALUES` source.
- A captured `Expression` variable used as a selector or a template in a compiled query is read per build: the general behaviour of a captured lambda there, not a property of this feature.
- A `SelectDynamic` inside a simple query-filter lambda that reads mutable static state keeps the value of the build, and is refused when the outer query is compiled, with advice that does not fit (P7): shared with `Pivot`, and not a realistic shape.
- Keys read through a member of a compiled-query parameter are matched on that parameter's instance: #6221.

## P11 Amendments

- A-1 (2026-12-20, merges) — the branch took in the parent's squash (`3aa501d8a`, `6535bfc55`), master `2b8fa60ae` (`ce8bb1699`), `0935928cf` (`6c88bfbd1`) and `3e689662a` (`9e2fd645d`). None changed a file P7 names after the impact map was searched; #5953 and #6221 are open; no merged gate names them.
- A-2 (2026-12-20, the diff review) — E-15 and TO-10 to TO-12 were added after the third critic round; the diff review that asked for them read the code they test.
  re-derives: P4 (U-11, U-14), P6 (E-15), P8 (TO-10, TO-11, TO-12)
  conventions: `test-diff-sweep.ps1` on `5dde05b3b`: chains 0, nestedChains 0, narrowedSets 43, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 2 (tables with columns the model leaves out, the subject of their tests), attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0; testing.md, *Test layout*, *A narrowed provider set is a claim*, *Testing query cache HIT / MISS behaviour*

- A-3 (2026-12-20, the review of the fixes) — `ae25f83ad`: the remarks except a compiled query, and two YDB limits measured on the NAS get the markers their siblings carry (P12). No edit-point added; E-1, E-12 and E-14 change.
  re-derives: P6 (E-1, E-12, E-14), P8 (TO-2, TO-9)
  conventions: `test-diff-sweep.ps1` on `ae25f83ad`: chains 0, nestedChains 0, narrowedSets 43, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 2, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 1 (`SelectDynamicInlineInASubQuery`, measured on YDB), continuationChains 0, oneLineQueries 0, dbLessFixtures 0; testing.md, *Gating an assertion failure*, *A narrowed provider set is a claim*, *A new test in an existing fixture copies its sibling's capability idioms*, *An apply-join test gates ClickHouse and YDB as correlated subqueries*. Both gates name `AllYdb` only, the provider G-01's YDB run measured; `ConcatReadsEachBranchCells` copies the #3360 gate of `PivotsUnderConcat`, `SelectDynamicInlineInASubQuery` the `simple: true` marker of `PivotInlineInASubQuery`

- A-4 (2026-12-25, CI of `ae25f83ad`) — the first run on Sybase.Managed net11.0 failed 9 tests, direct and remote: `10.5` read back as `10.500000000000000582867087926`, `20.25` as `20.250000000000000421537804628`. The driver computes `(decimal)mantissa * (decimal)Math.Pow(10, exponent)` over a normalized mantissa, and .NET 11 converts the `double` power exactly (#6593, open; `NumericWithScaleReadsExactly` is its gated test). `105 * (decimal)0.1d` is the logged value, so a declared column scale does not help, and a whole number has exponent 0 or more and reads exactly. SelectDynamic is not involved. The 9 `[DataSources]` tests that compare a fraction round the value they read, the remedy testing.md gives (*A `DECIMAL` read back on Sybase.Managed under .NET 11 is not exact*). `Fraction` also requires a boxed `decimal`, so a cell read as the other branch's `int` fails before the rounding. SQL and inserted rows stay the same. Rejected after critic round 5 and a diff read: whole-number data with two tests comparing against a plain query, which left computed and merged nullable cells without a fraction and the oracle unpinned. Rejected: an `[ActiveIssue]` on nine tests, which would leave the feature untested on Sybase.Managed net11.0. Merge of master `c6f6bb0e5` (`8e9746197`): `ErrorHelper.cs` and `PublicAPI.Unshipped.txt` merged without a conflict, no builder change in it reaches a `SelectDynamic` call, `gates-fixed-on-base.ps1` reports no stale and no incoming candidate gate.
  class: every `[DataSources]` test of the fixture that compares a fractional decimal — searched `\d\.\d+m` in `SelectDynamicTests.cs`: 9 tests with 11 comparisons, all through `Fraction`. The other hits are the data sets and SQLite-only tests, which read exactly. `PivotDynamicTests` was green on the same leg.
  re-derives: P4 (U-15), P6 (E-12, E-14), P8 (TO-1, TO-9)
  conventions: `test-diff-sweep.ps1` on the working tree over the merge of `c6f6bb0e5`: chains 0, nestedChains 0, narrowedSets 43, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 2, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 1, continuationChains 0, oneLineQueries 0, dbLessFixtures 0; testing.md, *Test layout*, *Gating an assertion failure*, *A narrowed provider set is a claim*, *A new test in an existing fixture copies its sibling's capability idioms*. A-4 adds no gate; the `throwsGates` hit is the one of A-3

## P12 Critic verdict

**Current verdict: refuted** (round 5, a delta on A-4), on the test data it attacked. That edit was replaced by rounding, which a code-reviewer read covers (G-09), not a critic round. Round 4 (A-3) was weak. Round 3 refuted the design; its objections were answered in the code and read by the diff reviews.

### Round 1 (2026-12-20, fable) — refuted

The same model ran the goal check that proposed this direction; the round was dispatched fresh, on the plan and the code. It searched every `SelectDynamic` reference, all 12 `ExposeExpression` call sites, the compiled-query and by-value compare paths, and the branch diff of each shared file. Nothing was built or run.

- **refuted, reasoned:** captured keys in a compiled query keep the first column set, silently, and the plan does not say so. → U-9, SC-8, TO-8; the decision follows the measurement.
- **weak:** P3 said `Pivot` does not change while D-4 applies to pivot cells. → P3 narrowed; U-10, SC-9, TO-9.
- **weak:** TO-7 could not fail. → reworded as characterization; the condition is recorded in P10 as defensive.
- **weak:** TO-3 pinned too little, and its cold arm was not isolated. → rewritten.
- **weak:** TO-2 left providers with a local route to CI. → Access and SqlCe added.
- **weak:** an in-memory source changes behaviour under D-2. → U-11.
- **weak:** D-5 rested on the PR body. → U-12.
- **weak:** contract drifts in the scratch expander. → E-2; U-13 for the wording.
- **measured afterwards** (probes 2 and 3): the captured-key objection is confirmed (U-9). Pivot's `Except` is a regression of the branch, older than the redesign (U-10, D-4). U-11, U-12 and U-13 are settled.
- **sound, by its reading:** the raw-tree cache cannot return a stale inline call; D-5 and E-6 cannot affect the expander.

### Round 2 (2026-12-20, fable) — weak

On the revision. It re-read the cache and expose paths and the set-operation code, and confirmed that U-9 and U-10 answer round 1. Nothing was built or run.

- **weak:** D-6 (a) named only the C# closure. → a closed rule over constants, fields, properties and calls; TO-8 has one arm per entry.
- **weak:** (a) contradicted TO-1, and three tests capture their keys, not two. → TO-1, E-12.
- **weak:** (b)'s wording was inaccurate: the value is read per build. → D-6.
- **weak:** a captured selector or template lambda was not named. → D-6, P10.
- **weak:** TO-9 missed `ExceptAll` / `IntersectAll` and emulated `Except`. → TO-9.
- **weak:** the null-argument throw would fail CA2208; an in-memory source inside a lambda was not covered. → E-2, TO-10.
- **lead:** a simple query filter is exposed after the key. → P7, P10.

### Round 3 (2026-12-20, fable) — refuted

On D-6's rule, its code, and TO-8 to TO-10. Nothing was built or run.

- **refuted, reasoned:** a selector or template passed as a compiled-query parameter was read on the first build and reused silently, where the branch throws. → refused, with Unpivot's precedent; TO-8 arms.
- **weak:** the member rule's text and code disagreed, refused harmless reads and let some changing ones through. → only the origin of a value is judged; the remaining stale shapes are named in D-6 and in the documentation.
- **weak:** some TO-8 arms did not separate their entry. → TO-8.
- **weak:** TO-10's second arm accepted either outcome. → one outcome, from the test run.
- **weak:** a delegate parameter is matched by instance. → documented beside #6221.
- **sound, by its reading:** the compiled-query gate cannot misfire for an ordinary query; the branch sees the arguments as the compiler wrote them.

not re-attacked: the simplified origin rule and the lambda refusal, both written in answer to this round. The implemented diff gets a full review (G-09).

### Diff review (2026-12-20, `code-reviewer` on fable, whole PR against `0935928cf`) — no blocker, no major

Read only. Four minor findings, two suggestions and three nits, all fixed before the build: the wording and reach of the source check, the setter check on an EF Core source, the documentation of when keys are read, matching the method by definition (E-15), the generic type name in a message, a table as the source of an inline call (TO-12), outdated test comments. Its lead on equal names with different keys became TO-11. Not probed: a compiled query whose selector reads its data context (shared with `Pivot`), and the cost of an inline name selector (U-6).

Implementation: `5dde05b3b`. not re-attacked: A-2's rows, E-15.

### Diff review of the fixes (2026-12-20, `code-reviewer` on fable, `5dde05b3b`)

Read only. Wrappers, `LoadWith` and EF Core sources through `GetLinqToDBSource`, the method match and the new tests: clean by its reading. Two points: the remarks on `SelectDynamic` said that keys inside a lambda are read on each run without excepting a compiled query (fixed in the follow-up commit), and `ConcatReadsEachBranchCells` might need on YDB the gate of `PivotsUnderConcat`.

YDB (NAS), 2026-12-20, `SelectDynamicTests` plus both pivot tests, direct and remote: `ConcatReadsEachBranchCells` fails with "Uncompatible member" like `PivotsUnderConcat`, and takes its #3360 gate. `SelectDynamicInlineInASubQuery`, gated on #5953 for every provider until the redesign, fails with `Error_Correlated_Subqueries`: YDB has no correlated sub-query, so it takes `[ThrowsRequiresCorrelatedSubquery(simple: true)]` (testing.md: ClickHouse runs a correlated `Any`). With both: YDB 25 passed, 4 skipped (the two #3360 gates), 0 failed; SQLite.MS 123 of 123. `SelectDynamicOverACorrelatedSource` passes on YDB.

### Diff review of the follow-up (2026-12-20, `code-reviewer` on fable, `ae25f83ad`) — no findings

Read the two markers against the attribute classes and testing.md, and the remarks against the code. Open by its reading, for CI: ClickHouse for `SelectDynamicInlineInASubQuery` (its pivot sibling `PivotInlineInASubQuery` carries the same marker and has a ClickHouse baseline), and the wording of the #3360 comment, which a YDB SQL trace would settle.

### Round 4 (2026-12-20, fable, delta on A-3) — weak

Both markers are the right kind and scope for the measured failures; neither hides a defect. Objections, all on plan text: TO-2 and TO-9 said nothing of YDB, and P10 had no YDB line (both added); the #3360 comment's mechanism was unmeasured (settled from the measured message, P10; the comment is reworded with the next commit); ClickHouse for the two correlated tests is unmeasured locally (left to `test-all` 27507, which runs ClickHouse).

### Round 5 (2026-12-25, fable, delta on A-4) — refuted

The root cause holds for all 18 failures, read in the driver and the log. Refuted on the class search: `SelectDynamicInCompiledQuery` still expected `31.5`, three times the old `10.5`, and would have failed on SQLite (now `30`; the search is redone over every expectation). Weak: fractions were left in one all-provider test, with no P10 line (`ProjectsRuntimeColumnSetIntoStore` keeps them too, and P10 records the rest); the YDB types cited no message (P10 quotes it). Lead: the `int` cell of `ConcatOfOneNameWithDifferentCellTypes` was never reached on Sybase.Managed, so G-01 needs that test green there. The answers were not attacked again: the whole-number data and `_fractionalData` were then dropped for the rounding A-4 describes, which leaves the literals, `31.5` included, and every fractional read in place. not re-attacked: `e9e43a785`, that rounding.
