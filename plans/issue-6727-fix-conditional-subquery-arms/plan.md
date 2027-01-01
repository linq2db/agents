# Work plan: issue-6727-fix-conditional-subquery-arms — Expose both arms of a conditional whose test becomes a sub-query

**Tier:** M  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** issue/6727-fix-conditional-subquery-arms
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

[#6727](https://github.com/linq2db/linq2db/issues/6727): `Value = sub == null ? null : sub` in an insert or update setter, where `sub` is an uncorrelated scalar sub-query over a table held in a local or a static member, sends the second `sub` as a parameter. Binding that parameter runs the sub-query through the synchronous `SingleOrDefault` path, also under `InsertAsync` / `UpdateAsync`. With `db.GetTable<T>()` inline the same setter is one SQL statement.

Mechanism, read from the code: `ExposeExpressionVisitor.VisitConditional` visits the test, which turns the captured table into a table expression, so the test is no longer client-evaluable. The original conditional still is, so `if (IsCompilable(node))` (`Source/LinqToDB/Internal/Linq/Builder/Visitors/ExposeExpressionVisitor.cs:773`) returns it with both arms unvisited. The arm keeps the captured member, `ExpressionTreeOptimizationContext.CanBeEvaluatedOnClient` (`:249`) accepts it, and `ExpressionBuildVisitor.HandleValue` (`:3315`) builds a parameter. The block came with [#5544](https://github.com/linq2db/linq2db/pull/5544), first released in 6.4.0; before it both arms were always visited.

Two populations reach that block:

- **A: the test became a sub-query.** The database decides it. This is the defect.
- **B: the test only reads the data context** (`db.Flag ? x : y`). Expose replaces the context with `SqlQueryRootExpression` (`:888`), which its own `IsCompilable` rejects. The builder then visits each arm on its own (`ExpressionBuildVisitor.cs:2226-2227`), so a captured query in an arm becomes a parameter here too: the same defect.

## P2 Success criteria

- SC-1 An insert setter with the shape above, over a table in a local, runs as one command and stores the right value  → TO-1
- SC-2 The same with the table from a static property  → TO-2
- SC-3 The same when the conditional comes from an `[ExpressionMethod]`  → TO-3
- SC-4 The same in an update setter  → TO-4
- SC-5 A client-evaluable test still picks one arm, and the other arm is never evaluated (#5544)  → TO-5
- SC-6 A client-side arm beside a sub-query test still follows the captured value (#6138)  → TO-6
- SC-7 A captured query in an arm beside a test that only reads the data context runs in the same command  → TO-7

## P3 Constraints & anti-goals (M/L)

- No public API change and no change to the build visitor's client-evaluation rules.
- An arm not taken must not start to throw where master skipped it. Measured, see U-2. Arms that worked on master only because the client evaluated them are listed in P10.
- SQL may change only where a conditional reaches the deleted block and an arm holds something expose rewrites: a captured query, an `[ExpressionMethod]` call, a member map, an `Expression<>` argument. The parameter becomes the sub-query or the expanded expression.
- (A-3) Beyond that, a conditional whose test only reads client values and data contexts, with a query in a branch, loses its `CASE`: the branch is chosen while the query-cache key is built.
- User-visible delta: such an arm is read by the statement itself, not by a separate earlier command.

## P4 Unknowns (M/L)

- U-1 Which tests reach the block? It runs when the original node is client-evaluable and the visited test is not, by expose's own check. That is populations A and B of P1; round 1 of the critic found B — resolved-by scout (read `ExposeExpressionVisitor.cs:742-785`, `:880-889`)
- U-2 Does the block keep the arm not taken from being evaluated? No. Five shapes whose untaken arm throws (`source!.Persons.Count()` with a null `source`) fail on master, with the block deleted and with it narrowed alike: context test in `Where` and `Select`, sub-query test in `Where` and `Select`, mixed test in `Select`; mixed in `Where` also fails in all three (first run, `ConditionalOverContextMemberAndSubqueryProbe`). Only the exception type changes in `Where`: `NullReferenceException` from the parameter accessor becomes `TargetException` from expose, which `Select` already threw on master — resolved-by probe (SQLite.MS and SQLite.MS.LinqService, net10.0; probes removed)
- U-3 Do compiled queries differ? `CompiledTable{T}.cs:152` exposes with `optimizeConditions: false`, so they take `base.VisitConditional` and already visit both arms — resolved-by scout
- U-4 Can the harness count commands? `SaveQueriesInterceptor` (`Tests/Base/Interceptors/SaveQueriesInterceptor.cs`) records each initialized command on a direct context; a remote context's client side sees none, hence `[DataSources(false)]` — resolved-by scout

- U-5 (A-1) Which conditionals over a context member does E-1 break? Those with a query in an arm whose value is a sequence: `IQueryable`, and `IEnumerable<T>` from a cast, `AsEnumerable()`, `ToList()` or `ToArray()`, also beside an in-memory list, also in a query filter when the queries are captured. 6.3.0 refuses all of them. Values, arrays without a query, mixed and row-dependent tests and compiled queries give the same rows on master and head — resolved-by probe6, probe9 (SQLite, DuckDB; the first version of this row named `IQueryable` only, the `code-reviewer` found the rest). A test that holds a query of its own (`db.Flag && q.Any() ? q1 : q2`) is refused on master, 6.3.0 and here (probe12)
- U-6 (A-1) Can a chosen arm be reused for the other value? No: the choice is made on each run before the lookup under `ExpandedQuery`, and the only keeper of an exposed tree is `ExpressionQuery`, closed by E-9 — resolved-by reading (critic round 3); the fix run is the proof

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Delete the early return

- **chosen:** remove the `if (IsCompilable(node))` block, so both arms are visited whenever the test is not decided on the client.
- **rejected:** keep the block when `ExpressionTreeOptimizationContext.CanBeEvaluatedOnClient` accepts the visited test. It protects nothing (U-2) and leaves population B broken: TO-7 fails with it, two commands instead of one. Rejected: visit an arm only when it holds a query — other rewrites stay skipped, which is the general gap #6138 described. Rejected: refuse the arm in `HandleValue` / `CanBeEvaluatedOnClient` — it patches the symptom in shared code and leaves the arm unexposed.
- **why this:** neither population evaluates the conditional on the client, so both arms must be translatable. It restores the behaviour before #5544 and matches compiled queries. #5544's own fix is the block above, which stays.
- **failure mode of the choice:** a sub-query used in both the test and an arm is lifted to one `LEFT JOIN`, and an UPDATE over it reaches [#6421](https://github.com/linq2db/linq2db/issues/6421) on the `GetAlternativeUpdate` providers (P7). Also, an arm that is a pure client value can take a different form after expose (an `[ExpressionMethod]` call is expanded), which can change its SQL from one parameter to an expression.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/Visitors/ExposeExpressionVisitor.cs:VisitConditional` — delete the early return
- E-2 `Source/LinqToDB/Internal/Linq/Builder/Visitors/ExposeExpressionVisitor.cs:VisitIndex` — drop the comment clause about unvisited branches
- E-3 `Tests/Linq/Linq/ExpressionTests.cs:HandBuiltArrayAccessInUnvisitedConditionalBranch` — correct the comment that states the old behaviour
- E-4 `Tests/Linq/Update/InsertTests.cs:InsertConditionalRepeatingSubquery` — new tests, with the `_StaticTable` and `_ExpressionMethod` variants
- E-5 `Tests/Linq/Update/UpdateTests.cs:UpdateConditionalRepeatingSubquery` — new test
- E-6 `Tests/Linq/Linq/ExpressionTests.cs:ConditionalOverContextMemberRunsOneCommand` — new test for population B
- E-7 `Source/LinqToDB/Internal/Linq/Builder/Visitors/ExposeExpressionVisitor.cs:GetClientTest` — A-1 as `IsQueryChoice`, replaced by A-3
- E-8 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.cs:ExposeExpression`, `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.SqlBuilder.cs:ConvertExpression`, `Source/LinqToDB/Internal/Linq/CompiledTable{T}.cs:BuildQuery` — A-1, pass `isCacheKey`
- E-9 `Source/LinqToDB/Internal/Linq/Query{T}.cs:GetQuery` — A-1
- E-10 `Tests/Linq/Linq/ExpressionTests.cs:ConditionalSequenceOverContextMember` — A-2
- E-11 `Tests/Linq/Update/InsertTests.cs:InsertConditionalRepeatingSubquery_ExpressionMethod` — A-2
- E-12 `Tests/Linq/Linq/ExpressionTests.cs:ConditionalSequenceOverContextMember_QueryFilterCapturedQueries` — A-2
- E-13 (A-3) `Source/LinqToDB/Internal/Linq/Builder/ExpressionTreeOptimizationContext.cs:CanBeEvaluatedOnClient` — an internal overload that accepts a data context as a value
- E-14 (A-3) `Tests/Linq/Linq/ExpressionTests.cs:ConditionalQueryOverContextItself` — and the other new tests of TO-17 … TO-26

## P7 Impact map (M/L)

- `Source/LinqToDB/Internal/Linq/Builder/Visitors/ExposeExpressionVisitor.cs:744` — `_optimizeConditions` is read only here; it is true from `Query{T}.cs:140`, `AssociationHelper.cs:68,237`, `ExpressionBuilder.QueryBuilder.cs:515`, `TableBuilder.cs:141,209`, false from `ExpressionBuilder.cs:928`, `ExpressionBuilder.SqlBuilder.cs:245`, `CompiledTable{T}.cs:152` (searched `optimizeConditions` across `Source/LinqToDB`) — covered by E-1
- `Source/LinqToDB/Internal/Expressions/ExpressionVisitors/PathVisitor.cs:153` — `Index` arm whose stated producer was the unvisited branch; also `EqualsToVisitor.cs:93` (searched `ExpressionType.Index`, `IndexExpression` across `Source/LinqToDB`) — deferred: harmless, and a tree that skips expose can still hold the node
- `Source/LinqToDB/Internal/Linq/Builder/Visitors/ExposeExpressionVisitor.cs:1137` — comment that says a hand-built index can stay in an unvisited branch (searched `6138`, `unvisited`, `not exposed` across `Source`, `Tests`) — covered by E-2
- `Tests/Linq/Linq/ExpressionTests.cs:825` — comment stating the old behaviour (same search) — covered by E-3
- `Tests/Linq/Linq/ExpressionTests.cs:829` — the two #6138 tests are the only tests found with a captured query in the test of a conditional and a client arm (searched `(Any|Count|FirstOrDefault|SingleOrDefault|First|Single|Max|Min|Contains)(…) … ? … : …` across `Tests`; single-line shapes only, multi-line ones are left to the baselines review) — covered by E-3
- `Tests/Linq/Linq/ProjectionTests.cs:208` — `ComplexStringProjectionTest`, the #5544 test: its test is client-evaluable, so it takes the block that stays — out-of-scope
- `[ActiveIssue(6727)]` gates — searched `6727` across `Tests`, no hits — out-of-scope
- `Source/LinqToDB/Internal/SqlProvider/BasicSqlOptimizer.cs:1178` — `TryMoveUpdateToSubQuery` drops the join type, so `sub == null ? 0 : sub` in an UPDATE stores NULL on Firebird, Oracle, DB2, Informix, SAP HANA; an inline table already does on master, this change extends it to a captured one (found by the diff read) — deferred: fixed by [#6642](https://github.com/linq2db/linq2db/pull/6642), which has to merge first
- Open PRs [#5922](https://github.com/linq2db/linq2db/pull/5922), [#6268](https://github.com/linq2db/linq2db/pull/6268), [#6110](https://github.com/linq2db/linq2db/pull/6110) also change `ExposeExpressionVisitor.cs` (searched open PRs by changed file) — deferred: a merge conflict at most

- `Source/LinqToDB/Internal/Linq/ExpressionQuery.cs:75,132,259,296,447` — readers of `dependsOnParameters`: they stop keeping the exposed tree (A-1) — covered by E-9
- `Source/LinqToDB/Internal/Linq/Builder/TableBuilder.cs:141,209`, `AssociationHelper.cs:68,237`, `ExpressionBuilder.QueryBuilder.cs:516`, `CompiledTable{T}.cs`, `Internals.cs:47` — expose callers that never choose (A-1) — covered by E-8
- (A-3) `Source/LinqToDB/Internal/Linq/Builder/ExpressionTreeOptimizationContext.cs:CanBeEvaluatedOnClient` — the existing public overload passes `false`, so its callers are unchanged (searched `CanBeEvaluatedOnClient(` across `Source/LinqToDB`) — covered by E-13
- (A-3) `Source/LinqToDB/Internal/Linq/Query{T}.cs:140` — the only caller that chooses; `dependsOnParameters` is set for every exposed tree, so no `IQueryable` keeps a choice (searched `isCacheKey`, `dependsOnParameters`, critic round 7) — covered by E-9
- (A-3) TO-7 `ConditionalOverContextMemberRunsOneCommand` loses its `CASE` in the baselines of every provider — covered by E-7

## P8 Test obligations (M/L)

- TO-1 `InsertConditionalRepeatingSubquery`: three setters (`== null ? null : sub.Value`, `== null ? null : sub`, `!= null ? sub : null`) in one statement; exactly one command, right values for source rows with a value, with NULL, and with another value, so a cached query must follow the captured id — providers: direct, all but Access, ClickHouse, SqlServer 2005, Sybase (as `InsertSubqueryValueWithNullThenNonNullParameter`) — proof: red→green
- TO-2 `InsertConditionalRepeatingSubquery_StaticTable`: the table from a static property — providers: as TO-1 — proof: red→green
- TO-3 `InsertConditionalRepeatingSubquery_ExpressionMethod`: `x == null ? null : x + "!"` from an `[ExpressionMethod]` — providers: as TO-1 — proof: red→green
- TO-4 `UpdateConditionalRepeatingSubquery`: update setter, found, missing and another source row — providers: direct, all but ClickHouse, Access, SqlCe. `UpdateWithSubquery` also excludes SAP HANA and gates Sybase, but its sub-query is correlated with `ORDER BY` + `Take(1)`; this one is uncorrelated, so both run and CI decides. YDB refuses it (`[ThrowsForProvider]`, measured). The five #6421 providers need #6642 — proof: red→green
- TO-5 `ComplexStringProjectionTest` stays green — providers: SQLite.MS locally, all in CI — proof: characterization
- TO-6 `HandBuiltArrayAccessInUnvisitedConditionalBranch` and `_Where` stay green, parameter name included — providers: SQLite — proof: characterization
- TO-7 `ConditionalOverContextMemberRunsOneCommand`: `db.InlineParameters ? 0 : persons.Count(…)` over a captured table returns the right person in one command — providers: direct, all — proof: red→green

## P9 Verification gates

- G-01: pass — `test-all` on `7d8c0645e` (A-4 `76432defc` merged with master) is green on every leg (GitHub 53048984546, Azure 28285), and its baselines (tip `91dc068b7a3`) are those read at `ee169c2de45`, 0 differences. `test-diff-sweep.ps1` at `7d8c0645e`: the counts of `2755923b9`. A-4, Debug, net10.0: SQLite.MS, SQLite.Classic and DuckDB, 173 passed, 0 failed. Before A-4: the full provider run on the head `2755923b9`, which contains A-3, is green on every leg (GitHub 52738534756, Azure 28141), Firebird 2.5 to 5 included. `test-diff-sweep.ps1` at `2755923b9`: chains 0, narrowedSets 21 (narrowedWithoutReason 0), throwsGates 1 (YDB on TO-4, measured), every other category 0. The run on `cc7ff3dcd` was green everywhere (GitHub 52397764991, Azure 28058). A-3, Testing, net11.0: the fix passes all conditional tests on SQLite.MS, SQLite.Classic and DuckDB with their remote contexts; per-test red→green and mutations in the A-3 rows. `test-diff-sweep.ps1` at `bcc79b358`: the counts of A-3. At `cc7ff3dcd`: chains 0, narrowedSets 12 (narrowedWithoutReason 0), throwsGates 1 (YDB on TO-4, measured), every other category 0. The run on `443be3d98` was red on five cases of three new tests (A-2) and green elsewhere. Working tree of A-2 on `cbd858cef`, Testing, net11.0: YDB 6 passed, the four SQLite configurations 81 passed, 0 failed; the Informix gate ran in CI only. Final tree of A-1, Testing, net11.0, SQLite.MS, DuckDB, SqlCe, Access.LibRed.Accdb, Access.Ace.OleDb with their remote contexts: 91 passed, 0 failed, 0 skipped. TO-1 `InsertConditionalRepeatingSubquery`, TO-2 `InsertConditionalRepeatingSubquery_StaticTable`, TO-3 `InsertConditionalRepeatingSubquery_ExpressionMethod`, TO-4 `UpdateConditionalRepeatingSubquery`, TO-7 `ConditionalOverContextMemberRunsOneCommand` fail on master by command count (5 or 2 instead of 1); TO-5 `ComplexStringProjectionTest` and TO-6 `HandBuiltArrayAccessInUnvisitedConditionalBranch` pass on both. Before A-1, TO-1 … TO-3 and TO-7 also passed on Firebird.5 and YDB, and TO-4 failed on Firebird.5 until #6642. TO-8 `ConditionalSequenceOverContextMember`, TO-9 `ConditionalSequenceOverContextMember_ReusedQuery`, TO-10 `ConditionalSequenceOverContextMember_QueryFilter`, TO-11 `ConditionalOverContextMember_CompiledQuery`, TO-12 `ConditionalSequenceOverContextMember_OtherReads`, TO-13 `ConditionalOverCapturedValue_ReusedQuery`, TO-14 `ConditionalOverContextMember_QueryFilter`, TO-15 `ConditionalSequenceOverExpressionMethod`, TO-16 `ConditionalSequenceOverContextMember_QueryFilterCapturedQueries`; the mutations of TO-9, TO-10 and TO-15 change the result as predicted. `test-diff-sweep.ps1` at `443be3d98`: chains 0, narrowedSets 12 (narrowedWithoutReason 0), throwsGates 1 (YDB on TO-4, measured), every other category 0, listed in the `conventions:` line of A-1
- G-02: pass — on `2755923b9` (tip `ee169c2de45`): 515 added, 4 modified. Against the last read tip, 96 files are new and 2 changed, in 18 distinct SQL shapes, all read, nothing wrong. TO-7 changed only on SqlCe (`LEFT JOIN … ON 1=1` to a cross join) and YDB (`=` to `IN`), over a `COUNT(*)` that always returns one row. The `CASE` that P7 expected it to lose was in none of its 71 files, before or after A-3. On `cc7ff3dcd` (tip `0cceea04777`): 419 added, 4 modified, all read, nothing wrong
- G-05: pass — A-4: `Source/LinqToDB/LinqToDB.csproj -c Release -f net10.0`, 0 errors; two comments were reworded after it, CI builds the rest. Merged tree `2755923b9`: `Source/LinqToDB/LinqToDB.csproj -c Release` for every TFM and `Tests/Linq/Tests.csproj -c Release -f net10.0`, exit 0. Working tree of A-2 on `cbd858cef`: `Tests/Linq/Tests.csproj -c Release -f net10.0`, exit 0. Final tree of A-1: `dotnet build Source/LinqToDB/LinqToDB.csproj -c Release -f netstandard2.0` and `Tests/Linq/Tests.csproj -c Release -f net10.0`, 0 warnings, 0 errors
- G-09: pass — `code-reviewer` read the first diff (2026-12-23, `725ef4d5d`: 3 MAJ of one cause, #6421, plus YDB on TO-4, 5 MIN, 4 NIT) and the diff of A-1 (2026-12-27: `IEnumerable<T>` arms and filters over captured queries were refused, fixed); critic round 5 read the change after that. Review round 2 (2026-12-30) read `cc7ff3dcd` (1 MAJ, 2 MIN, fixed by A-3); critic rounds 7 and 8 read A-3. `style-sweep.ps1` 0
- PR: [#6743](https://github.com/linq2db/linq2db/pull/6743), draft, merges after [#6863](https://github.com/linq2db/linq2db/pull/6863)

## P10 Adjudicated (M/L)

- The `HandBuiltArrayAccessInUnvisitedConditionalBranch` name stays although the branch is now visited: #6138's closing comment cites it.
- An arm that worked since 6.4.0 only because the client evaluated it now goes to the database, as it does outside a conditional and did before 6.4.0: a table of another data context (read from this one), a query followed by client-only code (refused), a sub-query as an inserted value on a provider that refuses it (server error). Read, not probed. Stated in the PR.
- DB2, Informix and Firebird typing of `sub + "!"` (TO-3): CI on `443be3d98` passes on DB2 and Firebird; Informix stores it padded (#6645, A-2).

## P11 Amendments (M/L)

### A-1 (2026-12-27) — a branch chosen by a context's own state is chosen on the client

class: a conditional whose test only reads a data context, over every way to read it. Enumerated by `probe6.cs` on master and on the PR head (SQLite, DuckDB; cache on and off): member, nested member, interface-typed context, instance method, negation, reused query, compiled query, query filter, mixed test, row-dependent test, throwing getter.

Merge commit `b9cba33d4` (master 2a1a7481b): no conflict, no file that P7 names changed its behaviour here, and the branch gates no `[ActiveIssue]`.

  re-derives: P3, P4 (U-5, U-6), P6 (E-7 … E-9), P7 (the two A-1 rows), P8 (TO-8 … TO-16), P10

  conventions: testing.md → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure*, *A new test in an existing fixture copies its sibling's capability idioms*, *Testing query cache HIT / MISS behaviour*; swept `origin/master` against the working tree with `test-diff-sweep.ps1 -IncludeWorkingTree`: chains 0, nestedChains 0, narrowedSets 12 (narrowedWithoutReason 0), throwsGates 1 (YDB on TO-4, measured), issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0.

**Why.** Review round 1 on the synced head b9cba33d4146abb16ffeb8a7238115c93249ca64 (merge of master 2a1a7481b, no conflicts) measured E-1 against master with CI libraries:

- `(db.Flag ? q1 : q2).Select(…).Contains / Count / Any` inside a query is refused with E-1. Master answers it with two or three commands; 6.3.0 refused it. A CASE can choose between values, not between two sequences.
- `target.Value(…).Value(x, () => sub == null ? c : sub).Insert()` inserts one row per existing target row, and `InsertOrUpdate` with the same value names a missing alias. Both are on master already for a sub-query written twice; E-1 only reaches them more often. Fixed in [#6863](https://github.com/linq2db/linq2db/pull/6863), which has to merge first. [#6642](https://github.com/linq2db/linq2db/pull/6642), the earlier prerequisite, is merged.

**D-2 — a conditional between two queries whose test only reads a data context picks its query on the client.**

- **chosen:** `IsQueryChoice`: the conditional is a sequence (`IEnumerable`, no scalar type) with an `IQueryable` in an arm, the visited test is not client-evaluable by expose, and the builder's own check accepts it. While the exposed tree is the query-cache key (new `isCacheKey` argument, true from `Query{T}.ExposeAndPrepareExpression` alone), the test is evaluated as written and the other arm is not visited. Elsewhere (filters, associations) the conditional is left as master leaves it, a client value read on each run, when expose accepts it. Values and arrays are left alone: they already work in one command (`value`, `array-contains`).
- **rejected:** binding the executing context into the visited test (first version) — it missed other ways to read a context, such as `db.GetFlag()`. Folding every conditional over a context member (second version) — changes working SQL from a parameter or CASE to one cached query per value, and expose's own check would run a scalar `db.Select(…)` in the test as a command of its own (critic round 3). Choosing for every caller of expose — query filters (`TableBuilder.cs:141,209`), associations (`AssociationHelper.cs:68,237`) and `ExpressionBuilder.QueryBuilder.cs:516` run while a query that will be cached is being built, so the choice would be reused for the other value. Taking only `IQueryable` conditionals, and refusing every choice in a filter (fourth version) — refused `IEnumerable<T>` arms and filters over captured queries, which master answers (`code-reviewer`, probe9). Checking only the test as written (third version) — runs the C# body of an `[ExpressionMethod]` whose expression is server-side (critic round 4). Refusing the shape — a regression from master. A union with the condition on each side — changes working SQL and needs equal column sets.
- **failure mode of the choice:** the arm is part of the cache key, so each value of the flag gets its own cached query. A reused `IQueryable` must not keep the exposed tree: `GetQuery` now sets `dependsOnParameters` whenever the tree was exposed, not only with the cache on. That also fixes a defect on master: with the query cache disabled, a reused `IQueryable` keeps the arm of its first run for a captured flag as well (`nocache-reused-captured`: 1, 1, 1; right is 1, 2 and 3, 1).
- **cost:** with the query cache disabled, each run of a reused `IQueryable` whose tree expose changes builds the query again; master kept the built one, with the defect above.

**Edit-points**

- E-7 `ExposeExpressionVisitor.cs` — `IsQueryChoice`, `VisitConditional`, `isCacheKey`
- E-8 `ExpressionBuilder.cs`, `ExpressionBuilder.SqlBuilder.cs`, `CompiledTable{T}.cs`, `Query{T}.cs:ExposeAndPrepareExpression` — pass `isCacheKey`
- E-9 `Query{T}.cs:GetQuery` — `dependsOnParameters`; the `isRewritten` assignment for the disabled cache goes, both its readers are already covered by `dependsOnParameters`

**Impact**

- `Query{T}.cs:GetQuery` consumers of `dependsOnParameters` — `ExpressionQuery` keeps its own tree instead of the exposed one, so a reused query is exposed again on each run with the cache disabled, as it already is with the cache on — covered by E-9
- `CompiledTable{T}.cs` — `optimizeConditions: false`, no choice is made; TO-11 checks that both values work — out-of-scope
- `Internals.cs:47` — `optimizeConditions: false` — out-of-scope

**Obligations**

- TO-8 `ConditionalSequenceOverContextMember`: `Contains` and `Count` over the chosen sequence, the sequence as a `SelectMany` source (refused on master and in 6.3.0, now runs), and a query beside a list through `AsEnumerable()`, flag switched between runs — providers: all, remote included — proof: red→green against E-1 alone
- TO-9 `ConditionalSequenceOverContextMember_ReusedQuery`: a reused `IQueryable`, a new one and a second context with the other value, cache on and off, one command each — providers: SQLite — proof: mutation (drop E-9: the cache-off case goes red)
- TO-10 `ConditionalSequenceOverContextMember_QueryFilter`: a filter that chooses between two queries by a captured context's flag is refused for both values — providers: SQLite — proof: mutation (pass `isCacheKey: true` from `TableBuilder`: it no longer throws); green without the edit
- TO-15 `ConditionalSequenceOverExpressionMethod`: a server-side `[ExpressionMethod]` as the test is refused and its C# body doesn't run; as the test of a value conditional it is translated — providers: SQLite and its remote context — proof: mutation (drop the check of the visited test: `InvalidOperationException`)
- TO-14 `ConditionalOverContextMember_QueryFilter`: a filter whose condition is `connection.Flag ? a : b`, flag switched — providers: SQLite — proof: characterization
- TO-11 `ConditionalOverContextMember_CompiledQuery`: flag switched between runs — providers: SQLite — proof: characterization
- TO-12 `ConditionalSequenceOverContextMember_OtherReads`: an instance method of the context, and a test that also reads an in-memory `AsQueryable()` — providers: SQLite — proof: red→green against E-1 alone
- TO-16 `ConditionalSequenceOverContextMember_QueryFilterCapturedQueries`: a filter that chooses between two captured queries, flag switched, one reused `IQueryable` and a new one — providers: SQLite — proof: red→green against E-1 alone (probe9 `filter-arms`)
- TO-13 `ConditionalOverCapturedValue_ReusedQuery`: a captured flag, one reused `IQueryable`, cache on and off — providers: SQLite and its remote context — proof: red→green (cache off is red on master)

**P10 additions**

- Of the behaviour changes that P10 lists as read, client-only code after a query in an arm is now measured: refused in `Where`.
- A choice between two queries written inside a query filter or an association is refused, as on master (probe7, SQLite and DuckDB: a filter over its context parameter and over a captured context, an association in `Any`, `Count` and `SelectMany`). A filter that chooses between captured queries works as on master, with a command for each (TO-16).
- An arm with client-only code after a query (`q.ToList()`) is refused in `Contains`, although 6.4.0 … 6.6 ran the query first. The same arm is refused without the conditional and with a plain captured flag, and 6.3.0 refused it (probe9).
- For associations: Choosing there would return rows for the wrong value. `Count` over such an association ran in 6.3.0; that regression is older than this branch.
- An `[ExpressionMethod]` whose expression only reads the context (`c => c.Flag`) is answered by its C# body, not by its expression. Both give the same answer unless the body is a stub, which then throws.
- Nested members, negation and a static helper as the test are measured by `probe6.cs`, not by a test of their own.

### A-2 (2026-12-28) — three provider failures of the new tests, no product change

class: a provider that fails a test of this branch. Enumerated from the whole `test-all` of `443be3d98` (GitHub 52124817513, Azure 27942): three red legs, five failing cases (`YDB` and `YDB.LinqService`, `Informix.DB2`, `SQLite.Classic` and `SQLite.Classic.MPU`), nothing else.

Merge commit `cbd858cef` (master 13143020e): no conflict.

- E-10 `Tests/Linq/Linq/ExpressionTests.cs:ConditionalSequenceOverContextMember` — `Count(q => q.ID < 2)` becomes `Count(q => q.ID == 1)`. YDB 26.2.1.14 returns the row with key 2 for `Id = 2 AND Id < 2` on a primary key column and none for the same filter on another column (measured with the ADO.NET client alone, without linq2db). The SQL is right, and the counts the test expects are the same for both forms. The new test's statement returns the right row on the same server for both flag values.
- E-11 `Tests/Linq/Update/InsertTests.cs:InsertConditionalRepeatingSubquery_ExpressionMethod` — `[ActiveIssue(6645)]` for Informix, which stores the concatenation padded. Measured without linq2db: `V || '!'` over `NVARCHAR(255)` is stored with length 255, with and without `Nvl` and `CASE`; over `NVARCHAR(50)` and `VARCHAR(255)` it is not padded. So neither the CASE this branch produces nor the `Nvl` is the cause. The gate stops at the first source row, so the NULL row and the third row are not asserted on Informix until #6645 is fixed.
- E-12 `Tests/Linq/Linq/ExpressionTests.cs:ConditionalSequenceOverContextMember_QueryFilterCapturedQueries` — runs on `SQLite.MS` alone: the query is chosen before any SQL is built.

  re-derives: P6 (E-10 … E-12), P7 (none), P8 (TO-3: Informix is gated; TO-8: the count predicate; TO-16: one SQLite configuration), P9 (G-01), P10 (the TO-3 typing line)

  P7: none - searched `git diff` of the working tree: three test edits, no file under `Source/`

  conventions: testing.md → *A narrowed provider set is a claim*, *Gating an assertion failure*, *A new test in an existing fixture copies its sibling's capability idioms*; swept `origin/master` against the working tree with `test-diff-sweep.ps1 -IncludeWorkingTree`: chains 0, nestedChains 0, narrowedSets 12 (narrowedWithoutReason 0), issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 1 (YDB on TO-4, measured), continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0.

### A-3 (2026-12-30) — the test alone decides, whatever the conditional returns

class: a conditional whose test reads only client values and data contexts, over what the test reads and what the branches hold. Enumerated by `probe-r2.cs` (45 shapes), `probe-r3.cs` (21), `probe-r4.cs` (45), `probe-r6.cs` (17) and `probe-r8.cs` (8 filter shapes, nested ones included, and 4 in `Where`) on master 13143020e, the head `cc7ff3dcd` and the fix, SQLite and DuckDB (r8: SQLite), flag switched between runs. The library of the final code (`lib-fix2`) ran in all of them.

  re-derives: P3, P4 (U-5, U-7, U-8), P5 (D-3), P6 (E-7, E-13, E-14), P7 (the A-3 rows), P8 (TO-17 … TO-26), P9 (G-01, G-02, G-05), P10

  conventions: testing.md → *Test layout*, *A narrowed provider set is a claim*, *Testing query cache HIT / MISS behaviour*, *Gating an assertion failure* (no new gate), *A new test in an existing fixture copies its sibling's capability idioms*; swept `origin/master` against the working tree with `test-diff-sweep.ps1`: chains 0, nestedChains 0, narrowedSets 21 (narrowedWithoutReason 0), issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 1 (YDB on TO-4, measured), continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0.

Merge commit `2755923b9` (master b1f8ff5b4, #6725): no conflict, no file shared with this branch. It brings two `[ActiveIssue]` gates (#6665, Access), `Math.Sqrt` over NULL, still open and not touched by this branch.

**Why.** Review round 2 on `cc7ff3dcd` measured regressions from master that D-2 leaves:

- the context itself in the test: `other != null`, `other == null`, `db is DataConnection`, also beside `db.Flag`. The builder's check that `IsQueryChoice` reused accepts a context only below a member or a call.
- `IEnumerable<T>` branches from an `[ExpressionMethod]`, which are queries only once they are expanded.
- a conditional that is not a sequence but holds a query: `(db.Flag ? q1.First() : q2.First()).Id`, `Math.Abs(other != null ? q.Count() : 1)`.

**D-3 — replaces the condition of D-2.**

- **chosen:** the conditional is decided on the client when a branch holds an `IQueryable`, as written or once it is exposed, and the visited test is evaluable by the builder's check with a data context accepted as a value too. The type of the conditional no longer counts. The test is evaluated as written, with its `[ExpressionMethod]` calls expanded, so that a stub body does not run. While the exposed tree is the query-cache key, one branch is taken. For the other callers of expose (filters, associations) nothing is chosen: a value that SQL can choose stays in the statement, as on `cc7ff3dcd`; any other conditional that is a client value as a whole stays one, as on master; one that is not is exposed with both branches, as on `cc7ff3dcd`.
- **rejected:** keeping master's early return for these shapes. It keeps the defect of #6727, a separate synchronous command for a query in a branch, and is what D-1 deletes. Three point fixes, one per shape: each round so far found one more shape of the same rule. Folding every conditional over a context member: as in D-2, a conditional without a query keeps its SQL and its one cached query. Leaving every such conditional in a filter to the client (first version of A-3): it brought the separate command back for values (critic round 7).
- **failure mode of the choice:** P3 allowed a change of SQL only where a conditional reached the deleted block. D-3 goes further, on the maintainer's decision: a value conditional with a query in a branch, one that reads the row included, loses its `CASE` and the query of the branch not taken, and has one cached query per value of the flag.

**P4 additions**

- U-5 is corrected: its "values … give the same rows on master and head" holds for the shapes it names only. A value conditional whose test uses the context itself, a row, and `IEnumerable<T>` from an `[ExpressionMethod]` were refused on `cc7ff3dcd` — resolved-by probe-r3, probe-r4, probe-r8
- U-7 Does an untyped NULL left by the choice need a type in a set operation, projection, grouping, ordering, aggregate or insert? No difference between master, `cc7ff3dcd` and the fix — resolved-by probe-r6 (SQLite, DuckDB, PostgreSQL 17, SQL Server 2022, DB2, Oracle 23); Firebird is left to CI
- U-8 Does an `[ExpressionMethod]` property of the context as the test run its body? Yes, on master, `cc7ff3dcd` and the fix alike, with and without a query in a branch — resolved-by probe-r6

**Edit-points**

- E-7 `ExposeExpressionVisitor.cs` — `IsQueryChoice` becomes `GetClientTest` and `HasQuery`; `VisitConditional`, `VisitBranch`
- E-13 `Source/LinqToDB/Internal/Linq/Builder/ExpressionTreeOptimizationContext.cs:CanBeEvaluatedOnClient` — an internal overload with `allowDataContext`
- E-14 `Tests/Linq/Linq/ExpressionTests.cs:ConditionalQueryOverContextItself` — and the other new tests of TO-17 … TO-26

**Impact:** the rows tagged (A-3) in P7.

**Obligations**

- TO-17 `ConditionalQueryOverContextItself`: `!= null`, `== null`, `is` beside a flag, and a value conditional in `Math.Abs`, null and flag switched — SQLite — red→green against `cc7ff3dcd`; green on master
- TO-18 `ConditionalQueryOverContextMember_ExpressionMethod`: branches that become queries when expanded; a stub-bodied `[ExpressionMethod]` as the test, with the context as its argument and without one, for a sequence and for a value — SQLite — red→green against `cc7ff3dcd`
- TO-19 `ConditionalRowOverContextMember`: a row of one of two queries, also with a branch not taken that cannot be read — SQLite — red→green against `cc7ff3dcd`; its first query is green on master
- TO-20 `ConditionalQueryOverContextMember_Projection`: `(db.Flag ? q1 : q2).ToList()` and `db.Flag ? null : q.ToList()` in a projection — all, remote included — red→green against master; characterization for D-3
- TO-21 `ConditionalRowOverContextMember_QueryFilter`: the row shape in a filter over captured queries, reused and new — SQLite.MS — red→green against `cc7ff3dcd`; green on master
- TO-22 `ConditionalQueryOverContextMember_ReusedProjection`: an eager-loaded list over a flag that is not part of the query-cache key, one reused `IQueryable`, cache on and off — SQLite — red→green against master
- TO-23 `ConditionalOverContextMember_WithoutQueryKeepsOneCachedQuery`: `db.Flag ? p.ID : 3 - p.ID` run for both values takes one cached query — SQLite.MS — proof: mutation (drop the `HasQuery` condition). The SQL text can't show it: every build, master included, folds the condition when the statement is written (probe-r7)
- TO-24 `ConditionalValueOverContextMember_QueryFilter`: a value chosen in a filter beside a captured query takes one command — SQLite.MS — red→green against master
- TO-25 `ConditionalQueryOverContextMember_ExpressionMethodQueryFilter`: branches that become queries when expanded, in a filter — SQLite.MS — red→green against `cc7ff3dcd`; green on master; proof also by mutation (no client value after the expansion)
- TO-26 `ConditionalQueryOverContextItself_QueryFilter`: a value whose test uses the context itself, in a filter — SQLite.MS — red→green against `cc7ff3dcd`; green on master; proof also by mutation (a scalar never stays a client value)

**P10 additions**

- SQL Server refuses an aggregate over a sub-query, so `Max(x => db.Flag ? null : subquery)` fails there when the branch with the sub-query is taken. Master ran the sub-query first. Already so on `cc7ff3dcd` (probe-r6); the class "a provider refuses the sub-query" that P10 already lists. Stated in the PR.
- `LocalFn(db.Flag ? 0 : q.Count())` and `Take(() => db.Flag ? 1 : q.Count())` are refused when the branch with the query is taken. Master ran the query first. Both are refused without the conditional on every build (probe-r3), the class that P10 already lists. Stated in the PR.
- `query.First()` in the chosen branch over no rows gives NULL, so no row matches; master ran it first and threw "Sequence contains no elements" (probe-r8). Stated in the PR.
- The check `IsCompilable(clientTest)` in `GetClientTest` is not covered by a test: the mutation that drops it survives. It guards a test that is evaluable once visited but not as written; no such shape was found.
- The four modified baselines on `cc7ff3dcd` are `HandBuiltArrayAccessInUnvisitedConditionalBranch` on the SQLite configurations: the hand-built tree now gives the SQL of the compiler-built one (TO-6).

### A-4 (2026-12-31) — the test is checked before the branches are searched

class: cost of a chain of conditionals per execution on a query-cache hit, by what the tests read (the row, the data context) and by whether the tree is exposed on a hit (MIN001: searched `HasQuery(` and `CanBeEvaluatedOnClient(` in `ExposeExpressionVisitor.cs`; `VisitConditional` is the only place that walks a subtree per level). No decision, SQL or row changes.

  re-derives: P7 (none), P8 (none, see below), P9 (G-01, G-05), P12 round 7

  P7: none - searched `CanBeEvaluatedOnClient|allowDataContext` across `Source/LinqToDB/Internal`: the overload with `allowDataContext: true` has this one caller

  mutations: run again on A-4, SQLite.MS, 38 tests each: the client check of the test dropped, red (TO-15); `HasQuery` always true, red (TO-23); a scalar always a client value, red (TO-24); a scalar never a client value, red (TO-26); no client value after the expansion, red (TO-25); `IsCompilable(clientTest)` dropped, survived as before (P10). The mutations of TO-9 (`Query{T}.cs`) and TO-10 (`TableBuilder.cs`) are not reached: A-4 changes neither file nor who passes `isCacheKey`

Merge commit `7d8c0645e` (master 926409b7f): no conflict. It raises .NET Framework to 4.7 (#6755); the one shared file, `UpdateTests.cs`, changed there only in the text of another test's gate.

**Why.** igor-tkachev's review of `2755923b9` (MIN001): `HasQuery` walked both branches at every level, before the test was looked at, so a chain cost time quadratic in its depth.

- E-1, E-7 `ExposeExpressionVisitor.cs` — `VisitConditional` checks once that the visited test can be decided on the client, and searches the branches only then; `GetClientTest` no longer repeats the check. This reverses the order that critic round 7 asked for: the check stops at the first row it meets, the search walks everything. The expansion of the test still runs after the search.

Measured, minimum of 400 runs in ms, Release, SQLite.MS, a chain in `Select` with a captured query in `Where`:

| tests read | depth | merge base b1f8ff5b4 | 2755923b9 | A-4 |
|---|---|---|---|---|
| the row | 60 | 0.82 | 1.82 | 0.77 |
| the row | 120 | 1.35 | 4.64 | 1.36 |
| the context | 20 | 1.08 | 1.33 | 1.13 |
| the context | 120 | 1.53 | 3.37 | 4.03 |

**Left as it is:** a chain in which every test reads the data context still searches the rest of the chain at each level. Master doesn't. It costs nothing measurable at depth 20, and such a chain has one flag per level.

No test of its own: only time changes, and a timing test doesn't belong in CI.

## P12 Critic verdict (M/L)

**Current verdict: weak, objections acted on** (round 9)

**Round 9 (2026-12-31, delta A-4 on `2755923b9`, committed as `76432defc`, `fable`) — weak**

- A chain of tests that read the context stays quadratic, so "fixed" was too wide a claim. Measured. Changed: the source comment, A-4.
- Round 7's order was reversed without an amendment. Changed: A-4.
- Not decided: whether a reducible extension node in a test can now throw in the check. No such shape is known.
- Sound: the reorder swaps checks without side effects over an unchanged test, so no decision, node or SQL changes.

**Round 1 (2026-12-22, whole plan, `fable`) — refuted**

- U-1 was false: a test that only reads the data context also reaches the block, and deleting it evaluates the arm not taken (breaks SC-5 and P3). Confirmed at `ExposeExpressionVisitor.cs:880-889`. Changed: D-1 and E-1 narrow the condition, E-2 dropped, SC-7 added.
- P3 and U-2 did not cover that population. Changed: both now name A and B.
- P8 had no obligation for it. Changed: TO-7, with the first design as the mutant.
- TO-4's exclusions differ from the sibling it cited. Changed: the reason is stated; the set stays.
- Leads: `sub + "!"` typing on DB2 / Informix / Firebird (P10, CI); a Pivot terminal in an arm throws, as in row-dependent conditionals (no change).

**Round 2 (2026-12-22, the narrowed condition, `fable`) — weak**

- The mechanism given for population B was wrong: the builder never evaluates the whole conditional, it visits the test and each arm (`ExpressionBuildVisitor.cs:2206-2227`, confirmed). Changed: P1, U-2, U-5, D-1, P10 and the source comment. The condition itself stands, since every node it lets through equals master's.
- TO-7 green on master is unpredicted. The queued run measures it on `SQLite.MS` and its `.LinqService` context; if it is red there, SC-7 returns to P4.
- Mixed test (`db.Flag && sub.Any() ? arm : x`) may newly evaluate an arm master skipped. Changed: a probe runs in the same job.

**Measured after round 2 (2026-12-23):** the premise of round 1 is false. Master evaluates the arm not taken in every shape probed (U-2), so the block protects nothing and D-1 is the deletion again. Round 2's objections about the mechanism are settled by the same probes. No critic round covers this return; the diff read (G-09) does.

**Round 3 (2026-12-27, delta A-1 on `b9cba33d4`, uncommitted, `fable`) — weak**

- A-1 folded every conditional over a context member and evaluated a wider set of tests than the builder does. Changed: limited to conditionals between queries, with the builder's check.
- TO-10 could not go red for its mutation. Changed: a new TO-10 with a captured context; the old test is TO-14, characterization.
- TO-13 named a remote context the test did not run. Changed: the test.
- The cost with the cache disabled was understated. Changed: D-2.
- Sound: no path reuses a chosen arm for another value.

**Round 4 (2026-12-27, delta of the narrowed A-1, uncommitted, `fable`) — weak**

- The refusal in filters and associations rested on an unmeasured statement about master. Measured (probe7): master refuses them too. Changed: P10.
- TO-10 did not pin its message, and TO-8's `Count` gave the same row for both arms. Changed: both tests.
- The `SelectMany` source is newly accepted without an obligation. Changed: TO-8.
- The test as written may be an `[ExpressionMethod]` whose body must not run. Changed: `IsQueryChoice`, D-2, TO-15.
- The `isRewritten` assignment for the disabled cache was dead. Changed: removed (E-9).
- Sound: every caller that could reuse a chosen arm was traced, none does; cost with the cache on is unchanged.

**Round 5 (2026-12-27, delta: sequence arms and filters over captured queries, committed as `443be3d98`, `fable`) — holds**

- No objection. Taken after the diff read, which had found that `IEnumerable<T>` arms and filters over captured queries were refused although master answers them. Changed before the round: `IsQueryChoice`, D-2, U-5, TO-8, TO-16.

**Round 6 (2026-12-28, delta A-2 on `cbd858cef`, uncommitted, committed as `cc7ff3dcd`, `fable`) — weak**

- The number of failing cases was wrong. Changed: five.
- The reason given for E-12 did not match its siblings. Changed: A-2.
- The new YDB statement was not measured. Measured on the server: right for both flag values.
- The Informix gate leaves two source rows unasserted. Changed: stated in E-11.
- Sound: no edit weakens a red→green claim, and the gate matches only the padded value.

**Round 7 (2026-12-30, first version of A-3 on `cc7ff3dcd`, `fable`) — weak**

- P3 did not say that D-3 changes the SQL of a conditional whose branch reads the row. Changed: P3, D-3.
- A value in a filter was back to a separate command. Changed: `IsClientValue`, TO-24.
- The flag of TO-20 is part of the query-cache key. Changed: TO-22.
- An `[ExpressionMethod]` test without an argument and a conditional without a query had no test. Changed: TO-18, TO-23.
- An `[ExpressionMethod]` property as the test, and an untyped NULL left by the choice. Measured: no difference from master (U-7, U-8).
- The check for a query ran after the more expensive one. Changed: `HasQuery` runs first.
- Sound: no path reuses a chosen branch.

**Round 8 (2026-12-30, final A-3 on `cc7ff3dcd`, committed as `bcc79b358`, `fable`) — weak**

- Two clauses of the filter rule had no test. Changed: TO-25, TO-26.
- Nested conditionals in a filter might run a query that master skips. Measured (probe-r8): rows, commands and exceptions are master's.
- probe-r6 had run on the first version. Repeated on the final one: identical output on SQLite, DuckDB, PostgreSQL 17, SQL Server 2022, DB2 and Oracle 23.
- "Everything else stays the client value" in D-3 was wrong. Changed: D-3.
- Sound: only the cache-key caller evaluates the test, and each branch is visited at most once.
