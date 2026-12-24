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
- User-visible delta: such an arm is read by the statement itself, not by a separate earlier command.

## P4 Unknowns (M/L)

- U-1 Which tests reach the block? It runs when the original node is client-evaluable and the visited test is not, by expose's own check. That is populations A and B of P1; round 1 of the critic found B — resolved-by scout (read `ExposeExpressionVisitor.cs:742-785`, `:880-889`)
- U-2 Does the block keep the arm not taken from being evaluated? No. Five shapes whose untaken arm throws (`source!.Persons.Count()` with a null `source`) fail on master, with the block deleted and with it narrowed alike: context test in `Where` and `Select`, sub-query test in `Where` and `Select`, mixed test in `Select`; mixed in `Where` also fails in all three (first run, `ConditionalOverContextMemberAndSubqueryProbe`). Only the exception type changes in `Where`: `NullReferenceException` from the parameter accessor becomes `TargetException` from expose, which `Select` already threw on master — resolved-by probe (SQLite.MS and SQLite.MS.LinqService, net10.0; probes removed)
- U-3 Do compiled queries differ? `CompiledTable{T}.cs:152` exposes with `optimizeConditions: false`, so they take `base.VisitConditional` and already visit both arms — resolved-by scout
- U-4 Can the harness count commands? `SaveQueriesInterceptor` (`Tests/Base/Interceptors/SaveQueriesInterceptor.cs`) records each initialized command on a direct context; a remote context's client side sees none, hence `[DataSources(false)]` — resolved-by scout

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

## P8 Test obligations (M/L)

- TO-1 `InsertConditionalRepeatingSubquery`: three setters (`== null ? null : sub.Value`, `== null ? null : sub`, `!= null ? sub : null`) in one statement; exactly one command, right values for source rows with a value, with NULL, and with another value, so a cached query must follow the captured id — providers: direct, all but Access, ClickHouse, SqlServer 2005, Sybase (as `InsertSubqueryValueWithNullThenNonNullParameter`) — proof: red→green
- TO-2 `InsertConditionalRepeatingSubquery_StaticTable`: the table from a static property — providers: as TO-1 — proof: red→green
- TO-3 `InsertConditionalRepeatingSubquery_ExpressionMethod`: `x == null ? null : x + "!"` from an `[ExpressionMethod]` — providers: as TO-1 — proof: red→green
- TO-4 `UpdateConditionalRepeatingSubquery`: update setter, found, missing and another source row — providers: direct, all but ClickHouse, Access, SqlCe. `UpdateWithSubquery` also excludes SAP HANA and gates Sybase, but its sub-query is correlated with `ORDER BY` + `Take(1)`; this one is uncorrelated, so both run and CI decides. YDB refuses it (`[ThrowsForProvider]`, measured). The five #6421 providers need #6642 — proof: red→green
- TO-5 `ComplexStringProjectionTest` stays green — providers: SQLite.MS locally, all in CI — proof: characterization
- TO-6 `HandBuiltArrayAccessInUnvisitedConditionalBranch` and `_Where` stay green, parameter name included — providers: SQLite — proof: characterization
- TO-7 `ConditionalOverContextMemberRunsOneCommand`: `db.InlineParameters ? 0 : persons.Count(…)` over a captured table returns the right person in one command — providers: direct, all — proof: red→green

## P9 Verification gates

- G-01: blocked — SQLite.MS, net10.0, Debug: TO-1..TO-4 and TO-7 fail on master by command count (5 or 2 instead of 1) and pass with E-1; TO-5 and TO-6 pass in both. The narrowed variant fails TO-7. Release, final tree: TO-1 `InsertConditionalRepeatingSubquery`, TO-2 `InsertConditionalRepeatingSubquery_StaticTable`, TO-3 `InsertConditionalRepeatingSubquery_ExpressionMethod` pass on SQLite.MS, SqlCe, Firebird.5, YDB; TO-7 on those and Access.Ace.Odbc; TO-4 `UpdateConditionalRepeatingSubquery` passes on SQLite.MS, fails on Firebird.5 with NULL into a NOT NULL column (#6421) and passes there with #6642's source change applied. All providers wait for CI on the PR. `test-diff-sweep.ps1` at `725ef4d5d`: throwsGates 1 (YDB on TO-4, measured), narrowedSets 4 (narrowedWithoutReason 0), every other category 0
- G-02: blocked — baselines need CI on the PR
- G-05: pass — `dotnet build Source/LinqToDB/LinqToDB.csproj -c Release -f netstandard2.0`, 0 warnings, 0 errors; `Tests/Linq/Tests.csproj -c Release -f net10.0` the same
- G-09: blocked — `code-reviewer` read the diff before its last test edits (2026-12-23; committed as `725ef4d5d`): 3 MAJ (all one cause, #6421, plus YDB on TO-4), 5 MIN, 4 NIT; fixed or recorded in P7 / P10.
- PR: [#6743](https://github.com/linq2db/linq2db/pull/6743), draft, merges after #6642

## P10 Adjudicated (M/L)

- The `HandBuiltArrayAccessInUnvisitedConditionalBranch` name stays although the branch is now visited: #6138's closing comment cites it.
- An arm that worked since 6.4.0 only because the client evaluated it now goes to the database, as it does outside a conditional and did before 6.4.0: a table of another data context (read from this one), a query followed by client-only code (refused), a sub-query as an inserted value on a provider that refuses it (server error). Read, not probed. Stated in the PR.
- DB2, Informix and Firebird typing of `sub + "!"` (TO-3) is not probed locally; CI measures it.

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

**Current verdict: weak**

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
