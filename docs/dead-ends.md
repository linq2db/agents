# Recorded dead-ends

Approaches tried on this codebase and abandoned — a disproven hypothesis, a reverted fix, a binding / tool / dialect path that does not fit. Read the entries for your area before reproducing or designing a fix ([`agent-rules.md`](agent-rules.md) → *Investigating & fixing bugs*); `/session-reflect` appends new ones.

Entry shape: `## <AREA>: <one-line subject>` (area codes per [`kb-areas.md`](kb-areas.md) — `Grep` it, don't `Read` it), then **Tried:** / **Failed because:** / **Don't re-attempt:**, and the issue / PR it came from. An entry is a codebase fact, so it belongs here rather than in per-user auto-memory, which no other contributor or agent can read. Delete an entry when the constraint it records goes away (a driver fix, an engine change), naming the change in the commit.

## TESTS-INFRA: running a pre-#5612 (VSTest-era) release's tests from an agent session

**Tried:** building `Tests/Linq` at `v6.0.0` (with `-p:NuGetAudit=false -p:TreatWarningsAsErrors=false`) to prove a regression test failed on that release, then running it with `dotnet test` and with `dotnet vstest <linq2db.Tests.dll>`.

**Failed because:** the `require-test-progress` hook refuses `dotnet test` without `--test-progress`, which VSTest does not accept. `dotnet vstest` fails to load the assembly (`FileNotFoundException: Microsoft.Extensions.DependencyModel, Version=8.0.0.2`).

**Don't re-attempt:** use a post-#5612 commit (e.g. a fix PR's parent) or the package probe in [`historical-bisect.md`](historical-bisect.md) → *Probe outside the harness*. (PR #6587, 2026-12-05.)

## EXPR-TRANS: keying an `Equals(object)` rewrite on the receiver's `Convert` shape in `TryConvertPredicate`

**Tried:** converting a boxed enum argument only where `TryGetRegisteredEnumCast(node.Object)` sees the receiver as `(E)column`, as the reviewer suggested for #6277 MIN002.

**Failed because:** a projected receiver reaches `TryConvertPredicate` unexpanded. In `Select(p => new { Gender = (ApiGender)p.Gender }).Where(p => p.Gender.Equals(obj))`, `node.Object` is the anonymous-type member typed `ApiGender`, and its cast appears only after `Visit`, inside `ConvertCompareExpression`. The direct shape matches; the projected one, the issue's own, does not.

**Don't re-attempt:** a shape match on the `Equals` receiver. Key on its static type and the mapping schema (`AsRegisteredEnumValue`: `E` registered onto another enum, so the value is compared as an `E?`), or decide after the operands are visited. (#6277, `783cf45a2`, 2026-11-30.)

## SQL-PROVIDER: detecting a per-database fact (identifier charset) while SQL is built

**Tried:** resolving the database charset that decides alias characters and byte counts at aliasing time — inside `DataConnection.QueryRunner.GetCommand` / `ScenarioCommandRenderer.PrepareStructure`, opening the context's connection on a cache miss and caching the answer per connection string.

**Failed because:** `GetCommand` is synchronous and runs under `Monitor.Enter(query)` (`DataConnection.QueryRunner.cs:197`) on every async entry too, so a miss did network I/O under the query lock and fired the sync connection-interceptor hook on async paths; the connection string to key on is not settled before the open; and the prepare-once `BakedQuery` is stored at `:366-367`, so whatever charset the first render saw (including a provisional "unknown" from `ToSqlQuery()` or a failed probe) stayed baked into that query's cache entry. Critic round 2 refuted it on these grounds, and the owner rejected the layer outright.

**Don't re-attempt:** detection during SQL building. Facts about the database (version, charset, and any future ones) are answered by the provider detector (`ProviderDetectorBase`), cached per detector and connection key, and resolved before the first render takes its lock (since A-5 — not at construction); SQL building only reads what is attached to the context. (#5772 SUG003 child branch `feature/5772-encoding-aware-aliases`, 2026-11-28; updated 2026-11-30.)

## SQL-PROVIDER: unwrapping a profiled connection to read Npgsql's startup parameters

**Tried:** handing the charset probe `DynamicDataProviderBase.TryGetProviderConnection`'s unwrapped `NpgsqlConnection`, so a MiniProfiler-wrapped context reads `server_encoding` from `NpgsqlConnection.PostgresParameters` (no SQL inside a user transaction).

**Failed because:** the context's transaction stays the wrapped `ProfiledDbTransaction`, and `NpgsqlCommand.DbTransaction`'s setter casts it to `NpgsqlTransaction` (`InvalidCastException`, Npgsql 8.0.9 decompiled) on the `SHOW` fallback; and `TryGetProviderConnection` exists only on the generic `DynamicDataProviderBase<>`, out of reach of `DataConnection.ProbeOnConnection`. Critic round 18.

**Don't re-attempt:** unwrapping for the probe. A wrapped connection reads through `SHOW server_encoding` on the wrapper with its own transaction, which `ProfiledDbCommand` passes through. (#5772 SUG003 child, 2026-11-30.)

## SQL-PROVIDER: cloning `SKIP` / `FIRST` parameters per reference of a multiply-referenced CTE on Informix.DB2

**Tried:** a plain `DbCommand` on an `Informix.DB2` connection running `WITH CTE_1 AS (SELECT SKIP ? FIRST ? … ) … CTE_1 a INNER JOIN CTE_1 b …`. It sent one pair of paging values per CTE reference, four values for two references, so the server would get a full set for each reference if it expands the CTE per reference.

**Failed because:** with two references the statement fails with `07001 Too many or too few host variables given` whether two or four values are sent. A single-reference CTE accepts both counts. Host variables elsewhere in the same CTE (`WHERE`, `SELECT` list, nested subquery, `JOIN … ON`) bind fine, so the server rejects paging host variables in a multiply-referenced CTE at any count.

**Don't re-attempt:** parameter cloning or any other change to the value count. The fix is literal `SKIP` / `FIRST` in a CTE body (`UseParameterizeTakeSkip(false)` produces SQL that works). (#6523)

## EXPR-TRANS: reading set-operation branches through each handle's own schema by schema identity

**Tried:** marking a `UNION ALL` path divergent in `SetOperationBuilder`'s pairing whenever the two paired column descriptors' `MappingSchema`s differ (`MappingSchema.Equals`, i.e. `ConfigurationID`), so each branch is read a branch at a time through its own schema; and, before that, a schema clause in `SequenceHelper.ReadTheSameWay`.

**Failed because:** the identity test is coarser than the reading. Any schema difference — even one unrelated to the column — splits every paired column, so each is NULL-padded per branch, `Concat(…).Distinct()` stops collapsing rows across branches (by reading of `DistinctBuilder`, unmeasured), and member reads over the set operation go through the builder's own one-reading conditional. The `ReadTheSameWay` clause is worse: that helper also guards operators (`CombinesDivergentStorage`), so it refused 24 two-handle join / `LoadWith` / `TypeAs` cells with `could not be converted to SQL`.

**Don't re-attempt:** a schema-identity trigger at either site. A fix has to compare what the reader applies per column — the `DbDataType` and the `FromDatabase` conversion each schema gives (`ExpressionBuilder.QueryBuilder.cs`, the `GetConvertExpression` beside `ConvertFromDataReaderExpression`) — and still faces the provider-field-type conversion that only runs at read time; comparing set operations and `CASE` cannot read per side at all. (#6145, A-10 / critic round 9; tracked as #6522) The general rule: [`code-design.md`](code-design.md) → *Interchangeable columns are compared by how they are read*.

## EXPR-TRANS: translating a typed member read (`PivotCells.Get<T>`, an indexer) in `ExposeExpressionVisitor`

**Tried:** rewriting `PivotCells.Get<T>(name)` and `(T)cells[name]` into the `Sql.Property` member access at expose, for any receiver whose static type is `PivotCells`.

**Failed because:** expose sees neither the position nor the receiver's origin. Cells read back from a pivot and captured by a later query threw "Dynamic column getter is not to be called.", and a projection lost the members' in-memory contract (an absent name threw, `Get<int>` over a decimal cell read the value instead of `default`).

**Don't re-attempt:** a member that has both an in-memory meaning and a SQL one is translated in `ExpressionBuildVisitor`, for a receiver that is not client-evaluable. (#5708, `48de1d7cf`, round-4 `f6c79e56e`) The projection kept the in-memory read until review round 11, when it threw on an outer join's missing side and disagreed with a later filter; it now reads the column under every building purpose, by the user's decision (#5708 A-27).

## EXPR-TRANS: reading a pivot cell as another type in an Unpivot column through a typed `DynamicColumnInfo`

**Tried:** (measured on SQLite.Classic, `Get<int>` over a `decimal?` cell in an Unpivot column, which threw `ArgumentException` from `ExpressionBuildVisitor.VisitNew` rebuilding the result's constructor):
1. converting a matched `DynamicColumnInfo` binding to the read's type in `ExpressionBuilder.Project`, in both the `MemberInit` and the `SqlGenericConstructorExpression` branch;
2. an `object`-typed read with a `Convert` to `T`, left to the projection's normal `VisitUnary`;
3. outside the `Sql` / `Expression` purposes, rebuilding that conversion over the visited operand.

**Failed because:**
1. No effect: the test stayed red with the same exception, because the read does not resolve through either branch's return.
2. The BCL's `ExpressionVisitor.VisitUnary` rejects the operand changing from `object` to the cell's own type ("Rewriting child expression from type 'System.Object' …" / "… calls operator method 'op_Explicit' …").
3. Identical to returning the node unchanged on all 133 `PivotDynamicTests` cases. Only `Extract` reaches it, and `SelectBuilder.cs:39` discards that result.

**Don't re-attempt:** any of the three. The working shape is an `object`-typed read whose conversion `VisitUnary` hands to `ReadPivotCellAs` in the `Sql` / `Expression` purposes, which resolves the cell in `Sql` purpose and casts the resolved column; other purposes return the node as written. (#5708 A-21)

## MAPPING: serving a TPH root's in-progress descriptors to re-entrant descriptor-created callbacks

**Tried:** four ways for a descriptor-created callback to read its hierarchy's descriptors while the inheritance root is still being built (reviewed by reading, none built):
1. publish every hierarchy descriptor to the cache before any callback runs;
2. pass the callback an internal wrapper `MappingSchema` that serves the root's graph;
3. per-key `Lazy` / `TaskCompletionSource` in-flight cache entries;
4. a registry checked with `Monitor.IsEntered`.

**Failed because:**
1. Other threads see descriptors before the callback renames them (`IEntityChangeDescriptor.TableName`, `IColumnChangeDescriptor.ColumnName`), and the root's sibling merge, which compares `ColumnName`, would ignore renames made by mapped types' callbacks.
2. `MappingSchema.GetEntityDescriptor` is not virtual, `ConfigurationID` is both the descriptor-cache key and what `IEquatable<MappingSchema>` compares, descriptors built inside the callback must not hold the wrapper, and callbacks would receive a different object than documented.
3. Two hierarchies whose callbacks read each other on two threads deadlock, and so does a callback that waits on a task reading its own hierarchy.
4. It is thread identity under another name, and it still misses a callback that blocks on a task.

**Don't re-attempt:** any of the four. The design without ambient state (master's caching, nothing written after publication, a `StackGuard` check in the cache factory, and an explicit resolver for callbacks) is [#6487](https://github.com/linq2db/linq2db/issues/6487). (#6454 review)

## SQL-PROVIDER: deriving DuckDB's operator levels from PostgreSQL's grammar

**Tried:** placing DuckDB's integer division `//` as a PostgreSQL "any other operator", below `+` and `-`, on the reading that DuckDB's parser is libpg_query.

**Failed because:** DuckDB binds `//` like `*`: `1 * 7 + 1 // 2` is 7, so `(a + b) // c` rendered bare divided only `b`. `MathFunctionTests.IntegerDivisionTruncates` and 27 matrix cells went red.

**Don't re-attempt:** a dialect table entry taken from a parent grammar without a matrix run on that dialect. `//` sits in `DuckDBSqlBuilder`'s table at `Multiplicative`. (#6427, `bc7aeacb6`)

## EXPR-TRANS: keying a lazily built CTE body's ordering isolation on the current state

**Tried:** isolating `CteContext.InitQuery` when an ordering is current; isolating unless read under the scope that created the CTE; an identity check in `GroupByBuilder` that skips pruning a list its source did not produce.

**Failed because:** `AppendJoinedOrderBy` runs before the join keys read the CTE, so a CTE on the outer side saw the joined list as current and hid its own leading ordering (silently wrong rows, where the reviewed head threw). Under the creating scope the body could still prune a joined side's appended list, throwing where master ran. The identity check covered `GroupBy` bodies only, not `OrderBy` or `Distinct`.

**Don't re-attempt:** either condition. Build the body under `IsolateOrderBy` unconditionally, so it cannot touch the reader's list, and decide afterwards whether to publish its ordering: ahead of the current list when the CTE is in the reader's chain or nothing else is current, otherwise dropped. (#6197, `e2df26923`)

## EXPR-TRANS: passing an enum-to-enum cast through `VisitUnary` for every SQL build

**Tried:** returning `placeholder.WithType(node.Type)` from `ExpressionBuildVisitor.VisitUnary` for a cast to an enum whose default mapping is the operand's enum, first unconditionally and then gated on `BuildPurpose.Sql` alone.

**Failed because:** the cast then builds under `IsSupportedSubquery`, a probe at `BuildFlags.None` that failed for it before. Two child collections using the cast under `WithUnionLoadStrategy` throw `ArgumentOutOfRangeException` at `CteContext.RegisterField`, where master passes and a plain column in the same shape passes. Adding `OrderBy` to the children does not help. The exact column/field mismatch was not established.

**Don't re-attempt:** the general pass-through, or patching only the `Math.Min` index in `RegisterField`: the crash needs a select column with no registered field, so an index repair can misalign columns. Gate the pass-through on `BuildFlags.ForKeys`, which is in the translation cache key and is not set by the probe. (#6272, #6277)

## EXPR-TRANS: wrapping a client value in a `Convert` to check or retype it before it becomes a parameter

**Tried:** guarding an `Equals(object)` argument as `Convert(arg, object, checkMethod)`, and retyping a compared value as `Convert(value, Gender)`; later, wrapping a typed `ApiGender?` in an `object`-typed check call.

**Failed because:** `ExpressionBuildVisitor.VisitUnary` builds the operand alone and reuses that placeholder's SQL for the convert (`Visit(node.Operand)`, then `CreatePlaceholder(placeholder.Sql, node)`), so the method never ran and the value kept its original type: the guard silently did nothing, and the retyped value went out as `ApiGender`'s ordinal (`42883: text = integer` on PostgreSQL). Widening a typed value to `object` sent a null through `GenerateConvertFromObject` as `default(Gender)`, matching 3 rows instead of 0.

**Don't re-attempt:** a `Convert` wrapper around a client value. Use one static generic call that returns the value's own type (`CheckTypedEnumEqualsArgument<TValue, TEnum>`, `CastEnum<TFrom, TTo>`), so the whole call becomes the parameter and every type-keyed branch in `ParametersContext` sees what master sees, and add the method to `ExpressionCacheManager.SuggestParameterDisplayName` so the parameter keeps its name. (#6277)

## EXPR-TRANS: mapping a column-less registered-enum parameter by where it is built

**Tried:** converting every column-less parameter of an enum registered onto another enum (`SetDefaultFromEnumType(ApiGender, Gender)`) to `Gender`'s mapping, then only parameters built under `BuildFlags.ForKeys`.

**Failed because:** the right value depends on what the parameter is compared with, not on where it is built. A selected `Sql.AsSql(gender)` went out as `'F'` and could not be read back as `ApiGender`, a raw-SQL argument changed from the ordinal, and under `ForKeys` a `GroupBy` key still could not be read back and a selected set-operation column (`1`) compared with the parameter (`'F'`) returned no rows. Master gave `Female` and 8 rows.

**Don't re-attempt:** any build-site rule for this. Rewrite the comparison instead: `(E)x op value` with `E` registered onto `x`'s enum becomes `x op CastEnum<E, M>(value)` (and the `IN` list maps its items), so every non-comparison parameter stays on master's path. (#6277, `e5ddef824`)

## EXPR-TRANS: counting two enum types as a mix in the comparison evaluator

**Tried:** extending `QueryHelper.TryEvaluateExpressionInternal`'s provider-value retry from "an enum beside a non-enum" to "two different enum types", mirroring the CASE fold's rule.

**Failed because:** a fully client `api.Equals(gender)` (`ApiGender` and `Gender`) then evaluated to provider values of different types (`1`, `'F'`), so the evaluator declined to fold and sent `@api = @gender` to the database: PostgreSQL refused it, SQLite's direct and remote SQL diverged. Master folds it to `1 = 0`, the C# answer.

**Don't re-attempt:** in the evaluator. Once registered casts are rewritten (E-14), two enum types only meet there through shapes like this `Equals`, where the client comparison is correct; keep the two-enum rule in `SqlExpressionOptimizerVisitor.ReconcileEnumValues`, where an enum literal kept by `SetValueToSqlConverter` needs it. (#6277, `36afe9926`)

## EXPR-TRANS: limiting the enum provider-value fold to `=` / `<>`

**Tried:** making `QueryHelper.TryEvaluateExpressionInternal`'s provider-value retry and `SqlExpressionOptimizerVisitor.ReconcileEnumValues` decline an ordering operator, so that `CASE … END > @letter` over mixed-case `MapValue`s is left to the database collation instead of `string.CompareTo` (current culture).

**Failed because:** a remote context only ever sees provider values, plain strings, and folds them by culture as before; the direct context now declined. Direct and remote SQL diverged and the #6061 direct-vs-remote baseline check failed on both new tests (SQLite.MS). Master already folds a string `CASE` the same way.

**Don't re-attempt:** a change to what the direct path folds that the remote path cannot make too. A fold rule has to give the same answer from client values and from provider values; to defer ordering to the collation, the string-vs-string fold has to change with it. (#6277 review round 5, reverted before commit; recorded in the plan's `P10`.)

**Recurred (#6713):** a decline keyed on whether enum values had to be reconciled kept the `CASE` on direct access, while a remote context, which sees only provider values, folded it; the direct-vs-remote check failed on 18 cases. Before adding a decline to `ProcessComparisonWithCase` or the comparison evaluator, check that its condition can be computed from provider values alone.

## BUILD: choosing the documented target framework for docfx metadata through `docfx.json`

**Tried:** (1) `metadata[].properties.TargetFramework` alone; (2) a `DocfxTargetFramework` rule in `Directory.Build.targets`; (3) the same rule via `BeforeTargetFrameworkInferenceTargets`; (4) via `BeforeMicrosoftNETSdkTargets`; (5) `TreatAsLocalProperty="TargetFramework"` alone on the netstandard2.0 analyzer projects.

**Failed because:** (1) docfx passes `properties` as global MSBuild properties, which reach every referenced project, so LinqToDB's netstandard2.0 analyzer references logged "Found project reference without a matching metadata reference" (dotnet/docfx#10772); (2) `Directory.Build.targets` is imported after the SDK has split the project into per-framework builds (`IsCrossTargetingBuild=true`, empty TFI); (3) that hook is imported only in the inner build — no effect; (4) it picks the framework, but after `Directory.Build.props` has computed the `SUPPORTS_*` constants from an empty `$(TargetFramework)` (LinqToDB: `TRACE;RELEASE` instead of ten constants), and the custom global flows into `GetTargetFrameworks` negotiation, so LinqToDB answers net10.0-only to its net462 / net8.0 referrers; (5) the framework is right, but Roslyn's workspace matches a loaded reference by output path, and `ArtifactsPivots` (root `Directory.Build.props`) had already pivoted it on the global framework.

**Don't re-attempt:** use a global `TargetFramework` only on entries whose project targets it, plus, on every project in their reference closure that lacks that framework, both `TreatAsLocalProperty="TargetFramework"` and an `ArtifactsPivots=$(Configuration)` pin (`Source/Analyzers.Common.props`). (#6265) No entry sets a global `TargetFramework` since #6611, which removed the `TreatAsLocalProperty` attributes: the pinned docfx documents every framework through `targetFrameworks: "*"` with `defaultFramework`, and needs neither workaround.

## BUILD: checking out `linq2db.baselines` to rebase or resolve a baselines PR

**Tried:** `git worktree add --detach <dir> origin/baselines/pr_6198` in the baselines clone, to run `git rebase origin/master` on a `CONFLICTING` baselines PR.

**Failed because:** the repo has ~400k files, and some names (OData test cases with the filter in the name) exceed Windows MAX_PATH. The checkout ran past 10 minutes, hit `Filename too long`, and ended with `fatal: Could not reset index file to revision 'HEAD'`. A `git rebase` needs that same working tree.

**Don't re-attempt:** a checkout of that repo on Windows (`core.longpaths` was not tried; the 10-minute checkout alone rules it out for a rebase). Rebase it without a working tree: `.claude/scripts/rebase-baselines-branch.ps1` replays each commit with `merge-tree --write-tree -X ours --merge-base=<parent>` plus `commit-tree`. Procedure: [`pr-and-push.md`](pr-and-push.md) → *After test renames / moves / deletes*. (#6198, baselines #2240)

## TESTS-LINQ: replacing `[Order]` with `[DependsOnFixture(typeof(a_CreateData))]`

**Tried:** NUnit 5 deprecates `[Order]` in favour of `[DependsOnTest]` / `[DependsOnFixture]`, so the 10 `Tests.xUpdate` fixtures got `[DependsOnFixture(typeof(a_CreateData))]` in place of `[Order(10000)]`.

**Failed because:** under an MTP `--filter` that includes `CreateData.CreateDatabase`, every test in a dependent fixture fails `OneTimeSetUp` with *"Test dependency a_CreateData can not be found. Please verify it was configured correctly and was not filtered out."* All 26 `DeleteTests` cases failed on SQLite.MS. Why the dependency doesn't resolve was not established; `a_CreateData` being in the global namespace is untested.

**Don't re-attempt:** `DependsOn*` for database setup. Every filtered local and CI run would break. `a_CreateData` already sorts first by name. (#6330)

## TESTS-LINQ: a SQLite `json_each` stand-in for a table function correlated to an outer column

**Tried:** testing a column argument to a generated table-function wrapper with a hand-written instance `[<Sql.TableFunction("json_each")>]` over SQLite, `for p in t do for r in ctx.JsonEach(p.Col) do …`, as the scalar arms use SQLite `abs` / `length`.

**Failed because:** the `SelectMany` over a table function correlated to `p` throws "The LINQ expression could not be converted to SQL" on SQLite.MS and SQLite.Classic, even for a plain `string` column (control `json_each(p.FirstName)`); a constant argument works. SQLite has no APPLY here, so the outer reference cannot be placed.

**Don't re-attempt:** use a provider with APPLY: SQL Server's `GetParentByID` renders `CROSS APPLY [GetParentByID]([Item1].[ParentID])` (#5707 TO-23 (b)).

## PROV-DUCKDB: rounding a decimal to even with `round_even`

**Tried:** `round_even(value, s)` over a `DECIMAL(18,1)` column, to replace an emulation that overflowed.

**Failed because:** it returns `DOUBLE` for a `DECIMAL` argument, so `12345678901234567.3` came back as `1.2345678901234568e+16` and `20000000000000001.5` as `2e+16`. Separately, the arithmetic it was meant to replace fails: `DECIMAL(18) * x` raises `Overflow in multiplication of DECIMAL(18)` once the unscaled result reaches 10^18.

**Don't re-attempt:** `round_even` for exact decimal rounding, or a `value * 0.5` / `value * 2` emulation on values near the column's range. A parity test on `FLOOR(value)` picks the even neighbour with no multiplication. The precision form is still open: #6275. (#6151 A-9)

## EXPR-TRANS: reproducing a Linux-only `StackUseTests.LargeOrFilterInSmallStackThread` stack overflow on Windows by shrinking the thread

**Tried:** turning #6185's CI-only overflow (80 KB thread, Linux) into a local red→green by running `Issue3674Tests`' query on a 64 KB thread on Windows, head vs master vs fix — the plain query, and a variant with a hand-built `Constant(int[])[0] > 0` AndAlso-ed onto the deepest leaf.

**Failed because:** at 64 KB the fixed tree overflows inside master's own `GetExpressionAccessors` (the `ExpressionCacheManager` ctor), so the size separates nothing: master's measured peak for that query is 53–65 KB, the regressed head's 78 KB, which also fits the original 80 KB on Windows. The first attempt crashed in the probe itself: an `ExpressionVisitor` rewriting the deep predicate recurses as deep as the tree, so it overflowed the small thread before any linq2db code ran.

**Don't re-attempt:** a 64 KB thread for this query, nor building the probe expression on the small thread (build it on the test thread, run only the query on the small one). Untried: a size between the two peaks (e.g. 72 KB). The measurement that did separate the trees: [`bug-investigation.md`](bug-investigation.md) → *Measuring a query build's stack use*. (#6185 A-8)

## SQL-AST: refusing the APPLY lift in `JoinMoveSubQueryUp` on providers without APPLY

**Tried:** widening the #6208 guard (refuse lifting a subquery's joins into an `OUTER APPLY` / `CROSS APPLY`) to providers with `IsApplyJoinSupported = false`, to fix #6224's SQLite `no such column` — first for both apply kinds, then `OUTER APPLY` everywhere and `CROSS APPLY` only with APPLY support.

**Failed because:** refusing `CROSS APPLY` made SQLite throw `Provider does not support CROSS/OUTER/LATERAL joins` for the `CanBeNull = false` twin; the `OUTER APPLY`-only split fixed #6224's shape but turned `EagerLoadingTests.TestSelectGroupBy` red on SQLite (`GuardGrouping` exception). Access fails all four #6208 tests with the CROSS/OUTER error either way, master included. Without APPLY the lifted shape is what the `ROW_NUMBER` emulation in `OptimizeApplyJoin` consumes.

**Don't re-attempt:** widening that guard for providers without APPLY. #6224 belongs in the emulation path. (#6208, #6229, #6224)

## SQL-AST: an Access UPDATE target lost by a later pass after the `JoinMoveSubQueryUp` UPDATE-target flatten

**Tried:** probing whether, once #6157's UPDATE-target exception lets a LEFT-joined subquery flatten, a later `OptimizeQueries` pass (after `UnnestJoins`, or `BasicCorrectUpdate` cloning the target) no longer sees the target. It would then push a joined-side predicate into a derived table beside a nested RIGHT join, and update too many rows on Access. Shape: `outer LEFT JOIN (assoc RIGHT JOIN target ON a.Id = t.Id) ON m.Id = t.Id AND a.Flag`, select `t`, `Update`.

**Failed because:** the probe never reaches a second pass. `BasicCorrectUpdate` throws `InvalidOperationException` at `BasicSqlOptimizer.cs:336` (`tsIndex < 0`) on Access ACE OleDb, direct and remote, with `IsComplexJoinConditionSupported` both `false` and `true`. SQLite.MS returns the correct rows. The throw is pre-existing, filed as #6240.

**Don't re-attempt:** looking for that wrong-rows route through a target under a nested RIGHT join until #6240 is fixed. Re-probe then, because the route may open. (#6157 review round 3, #6240)

## SQL-PROVIDER: two suspected holes in #5673's deferred predicate reduce that did not reproduce

**Tried:** probing two shapes a source-reading pass flagged in the single optimize+convert traversal, on SqlServer.2022.MS and SQLite.MS at `e40c90018` (net10.0). (1) A captured `bool` choosing the branch of a `Where`, whose dead branch compares `Sql.Row(...)` to a SELECT, which SQL Server refuses at convert time (`SqlExpressionConvertVisitor.ConvertRowExprExpr`): the suspicion was that children are lowered before the parameter decides the branch. (2) A nullable `A == B` projected, then filtered on, in a query made parameter-dependent with an `ids.Contains(r.Id)` IN list, with `[Values(1, 2)]` runs for a cache hit: the suspicion was that a predicate shared between a deferred value slot and the filter is answered from the transformation map with its unreduced copy, dropping the LikeClr null guards.

**Failed because:** both are green on both providers, with results equal to LINQ to Objects. Reach was not instrumented, so neither shape is proven to hit the code path the suspicion named; shape 2's sharing producer is still unknown (the one known sharing case, a SET value with an inner column, has both slots deferred).

**Don't re-attempt:** these two shapes as written. A further probe of shape 2 first needs a statement that provably shares one predicate instance between a value slot and a filter. (#5673, review of 2026-11-01)

## SQL-PROVIDER: deciding the concat null-as-empty wrap from a non-query parameter's value, for Informix's redundant `Nvl`

**Tried:** removing #5673's Informix `Nvl('x:', '')` around a value converter's literal prefix (`StringConcatTests.ConcatAssignedToConvertedColumnKeepsPrefixUnguarded`) in `SqlExpressionConvertVisitor.ConvertConcat`: skip the `Coalesce(item, '')` wrap when the item is a `SqlParameter { IsQueryParameter: false }` (bare or in a `SqlParameterCastExpression`) with a non-null bound value. Then aiming at `master`'s exact SQL, `'x:' || Sku || Nvl('-s', '')`.

**Failed because:** at the concat wrap both Informix operands are *query* parameters inside `SqlParameterCastExpression`, so the check never fired. They become literals only afterwards, when `ConvertCoalesceToBinaryFunc(…, "Nvl", supportsParameters: false)` marks them non-query — in place, on the shared `SqlParameter`. And `master`'s SQL is no consistent target: its build-time `OptimizeAndConvert` folded `Nvl(p, '')` back to `'x:'` but kept `Nvl(suffix, '')`, the identical shape.

**Don't re-attempt:** a value check in the concat wrap for this case, nor reproducing `master`'s half-folded SQL. The fix that worked sits where the inlining happens: `ConvertCoalesceToBinaryFunc` stops at the first inlined parameter with a non-null bound value (#5673 `af200db1c`).

## MAPPING: inputs that do not separate a handle's schema from the live one

**Tried:** red-first tests for build steps that read `ExpressionBuilder.MappingSchema` instead of the source's snapshot, each with one facet changed in a `UseMappingSchema` scope. Four inputs gave the same result on master and on the fix (SQLite.MS + DuckDB, direct and LinqService):
- a required association (`CanBeNull = false`) whose target gets a query filter in the scope — 1 row on both arms;
- a missing row's member default through `DefaultIfEmpty` with `SetDefaultValue` in the scope — 0 on both;
- a `SelectMany` without a result selector over a second handle whose snapshot alone maps an extra column — green on both;
- an entity group key registered scalar in the scope, then navigated (`GroupBy(c => c).Select(g => g.Key.Parent.Value1)`) — green on both.

**Failed because:** the filter's outer-join promotion in `AssociationHelper.cs:172-180` never takes effect — `ExpressionBuildVisitor.cs:1858-1861` gives every non-list association a definite optionality, so the flag is either preset (`:117`) or reset (`:367-370`). The missing-row value is read as NULL and defaulted by the reader with the runtime schema. The other two sites' schema choice is not observable through these shapes.

**Don't re-attempt:** these inputs for a schema-source test. The sites stay fixed for consistency without a separating test (plan P10 L-9). See [`testing.md`](testing.md) → *Testing a build step against a schema-snapshot divergence* for the arrangements that do separate. (#5951)

## EXPR-TRANS: one descriptor decision in `SuggestColumnDescriptor` for both literals and parameters

**Tried:** fixing a SQL Server regression — `MAX(datetimeCol) = @v` binding `@v` as `datetime2`, so a value read back from the column (`.003`) stopped matching — by removing the guard that withholds a coarse date/time descriptor reached through a computed value (MIN/MAX, COALESCE, value window functions).

**Failed because:** `VisitBinary` installs `SuggestColumnDescriptor(left, right)` as the ambient descriptor for visiting *both* sides, and `BuildConstant` and `BuildParameter` both read it. Without the guard, static literals beside a coarse aggregate were narrowed again (`Date(MAX(Day)) < Date('2026-06-01')`, 23 cases red across SQLite, SQL Server and ClickHouse); with it, parameters lost the column type. A literal wants its own precision, a parameter carrying a read-back value wants the column's type.

**Don't re-attempt:** a single lend/withhold decision for the comparison. Split it per consumer — the descriptor is lent to parameters and withheld from constants (`SuggestedDescriptor.ForConstants`, read through `ConstantDescriptor` in `HandleValue`). (#5959, `ed87cd5e9`)

## EXPR-TRANS: a builder-only fix for judging an outer reference's nullability where the outer join is

**Tried:** making an eager-loaded detail projection read the parent's missed-row column as `default(T)`, as the rest of #5983's missed-row rule does. The calculation is `(j.Value1 + 1) * 10` inside `Kids = t.Where(…).Select(k => …)` over `from j in t.LeftJoin(...)`. First, walking the operand's `IBuildContext.Parent` chain to collect enclosing queries for the `NullabilityContext`. Then setting an outer query (the cloned parent's `SelectQuery`) on the Default eager-load visitor in `ExpressionBuilder.EagerLoadDefault.cs`, and applying it to every read-as-default decision.

**Failed because:** the operand's frame is `j`'s own inner query, which outer-joins nothing, and the `Parent` chain (`SubQueryContext` → `DefaultIfEmptyContext` → wrapper `SubQueryContext`) ends before the query holding the `LEFT JOIN`. With the outer query supplied, shapes that read only the parent row got `Coalesce([m_1].[Value1], 0)`. A shape that also reads a detail column (`k.Value1 + j.Value1`) was decided at build (`MakeColumn` saw the `COALESCE`) and still emitted without it. The likely cause, reasoned rather than instrumented: the SQL optimizer drops a `COALESCE` whose argument reads as not nullable from the detail query's frame, and only parent-only expressions get moved up into the frame that can see the join. A `COALESCE` over a CTE field fed by an outer-joined column is lost the same way (`CalculationOverCteColumnOfMissedLeftJoinReadsDefault`).

**Don't re-attempt:** a builder-side frame fix alone. Correlated outer references and CTE fields need `NullabilityContext` itself to judge them in the frame that holds their outer join, or the optimizer undoes the builder's decision. Measure the mixed-column shape, not only the parent-only one. (#5983, igor-tkachev's MIN008 / MIN009; tests gated `[ActiveIssue(5983)]` in `7e24e0528`)

## EXPR-TRANS: naming set-operation columns from the placeholder's `Alias`

**Tried:** keeping the member-derived name on a predicate column that feeds a `Concat` / `Union` member — `ConcatConditions`' eager-load key query read `as [c1]` after #6091 stopped relabelling conditional tests. `SetOperationBuilder.InitializeProjections` sets every column alias from `GenerateColumnAlias(SqlPathExpression)`, which is always `null`, so a hint on the placeholder is erased. Three fallbacks to the hint: `GenerateColumnAlias(...) ?? placeholder.Alias`; the same only when `TrackingPath` is not a `MemberExpression`; and that plus `placeholder.Sql is not (SqlField or SqlColumn)`.

**Failed because:** the unrestricted fallback renamed ~25 SQLite set-operation baselines — a source column's own alias beat the name `MakeColumn` takes from the tracking path (`Concat891`: `Value1` → `ParentID`). The tracking-path guard still renamed plain table columns that have no member path (`ConcatSumTest`: `PersonID` → `ID`). The blanket `SqlColumn` exclusion dropped the hint again for a predicate read through a subquery, which arrives as a `SqlColumn` — `ConcatConditions` was back to `c1`.

**Don't re-attempt:** either form. Keep the hint only when `TrackingPath` is not a `MemberExpression` and the `SqlColumn` chain does not end at a `SqlField` (`AliasHint`), and measure any change here with `baselines-capture-compare.ps1 -AllCaptured` over the set-operation suites — the drift lands outside the PR's baselines delta. (#6091, `01c5dc3de`)

## EXPR-TRANS: matching a multi-column null test when merging a `(T?)null` set-operation branch

**Tried:** extending `MergeProjectionHelper.ReadsNullColumnsAsNull` (#6159) from a single `column != null` test to an `AndAlso` chain, for the null test Access builds over a `DefaultIfEmpty()` entity with no non-nullable column (`IsAccessBuggyLeftJoinConstantNullability` makes every column a not-null condition, `DefaultIfEmptyBuilder.cs:33-38`). It was a review proposal, refuted by a probe before anyone coded it.

**Failed because:** that test never reaches the merge as a `BinaryExpression`. It is projected as one boolean column (`[g].[ParentID] IS NOT NULL AND [g].[ChildID] IS NOT NULL AND [g].[GrandChildID] IS NOT NULL as [G_1]`), so the merge falls through to `TryMergeViaDifferencePredicate`. The object branch selects `False` where the null branch selects `NULL`. On Access.Ace.OleDb and Access.Ace.Odbc with `GrandChild`, Union gives 32 rows where 29 are correct, Intersect 0 where 3 are, and `objects.Except(nulls)` 25 where 22 are. The results are identical on master `12bc7fe14` and on #6159 `e22c849f6`.

**Don't re-attempt:** widening the conditional pattern. This is the boolean-column class of #6183, so fix it with that issue's presence-marker column. Probe on Access, not SQLite: SQLite takes the single `not_null` path and passes.

## SQL-PROVIDER: an IN-list value keeping its own type beside any computed column value

**Tried:** widening `BasicSqlBuilder.GetInListValueType` so a captured IN-list value keeps its own type beside any computed operand (MIN/MAX, COALESCE, value window functions, a CASE) that reaches a column without a value converter, not only a coarse date/time one. The aim was `[1.004m].Contains(MAX(Decimal64(18,2)))` writing `1.004` rather than `1.00` on ClickHouse.

**Failed because:** a column type can name how a value is stored, not just its width. `listText.Contains(r.ValueText.GetValueOrDefault())` over a Guid mapped `DataType.Text` / `DbType = "TEXT"` is a CASE over the column, so the Guid was written as a blob and matched nothing on every SQLite config (`SQLiteTests.Issue4808Test`, GitHub run 39044449090).

**Don't re-attempt:** a computed-vs-stored test alone. The value keeps its own type only where the two types differ in precision: a coarser date/time column, or decimal beside decimal with no converter. Every other column type still lends itself. (#5959, `d2da94700` narrowed by `76fc77952`)

## SQL-PROVIDER: typing a decimal literal beside a computed decimal from the schema default or a fixed cap

**Tried:** three ways to type a literal / IN-list value / set-operation branch beside a computed decimal (`MAX`, `Math.Abs`, a conditional) so `MAX(Decimal(18,2)) == 1.004m` keeps the `.004`: (a) the mapping schema's default decimal type; (b) widening, then clamping integer-first at the cap (`YdbMappingSchema.GetCommonDecimalType`'s rule); (c) `SqlDataType.GetMaxPrecision(DataType.Decimal)` as the cap.

**Failed because:** (a) the default (`Decimal128(29,10)` on ClickHouse, `(22,9)` on YDB, `(18,10)` on most) is narrower than many operands in scale or integer digits — measured against master: ClickHouse `Decimal128(38,12)` `Abs(x) == lit` 1 → 0, YDB `Decimal(35,2)` `IN` → `OverflowException` and `UNION` → `YdbException`, and set operations truncated on DB2, SqlCe and DuckDB. (b) An integer-first clamp narrows the literal back to the column scale, the defect it was meant to fix; that rule is for two column operands of unknown magnitude, while a literal's digits are known. (c) `GetMaxPrecision(Decimal)` is 29, the CLR decimal's width (`SqlDataType.cs:157`), not any provider's limit.

**Don't re-attempt:** any of the three. `QueryHelper.GetDecimalTypeForValue` keeps the operand's type when the value fits, otherwise takes both sides' integer digits and scale; ClickHouse moves up a family by total digits (a comparison stays in the operand's family and overflows it); the cap is 31, DB2's limit and the smallest among providers that render a literal's precision (Informix 32, YDB 35; Access drops decimal casts; SQL Server / Sybase / Firebird re-derive facets from the value); past it the value keeps its own facets. (#5959 A-12, `55204bb7f`; four critic rounds, each confirmed by a probe)

## SQL-PROVIDER: witnessing the cast-of-cast fold with an integer or integral-constant comparison

**Tried:** pinning that `SqlExpressionOptimizerVisitor.VisitSqlCastExpression` keeps `CAST(CAST(x AS Int) AS Double)` (an `int` result widened back to `double`) with `where Sql.Degrees((int)r.M) == 57`, then `== 57.0`, on the providers that emulate `Degrees` inside that pair.

**Failed because:** `== 57` compares in `int`, so the truncating cast stands alone and no pair reaches the fold: green with the guard reverted, as on master. `== 57.0` never reaches SQL as a widening: the build layer's comparison simplifier (`RestoreCompare`'s constant arm, #6070) rewrites an integral `double` constant into an `int` comparison and drops the cast, so it was red with the guard as well.

**Don't re-attempt:** a comparison shape. Project the value, then filter with a non-integral bound (`from d in … select Sql.Degrees((int)r.M)!.Value where d < 57.1 select d`), and prove it red under "revert the guard" before adding it. (#5943, `9f0c4fb08`)

## SQL-PROVIDER: an Access boolean ORDER BY key rewritten as an expression

**Tried:** making a boolean sort key (Yes/No column or predicate) sort false-first on Access by rendering it as an expression: `Abs(key)` (#6201, A-5), `IIF(key, 1, 0)`, and `-key` (#5969).

**Failed because:** Jet/ACE stores True as -1, but native Jet/ACE also rejects any expression ORDER BY key under DISTINCT (*"ORDER BY clause (IIf(…)) conflicts with DISTINCT"*, measured on `Access.Ace.OleDb`). `SelectQueryOptimizerVisitor` can merge a DISTINCT subquery into the ordered query, so `Select(t => t.BoolValue).Distinct().OrderBy(b => b)` reaches the rewrite with DISTINCT and ORDER BY on one query and would start throwing.

Measured on ACE OleDb / ODBC (#6203): under DISTINCT every NULL-aware key is rejected too — `-[k]`, `(-[k])`, `[k] IS NULL`, `IsNull([k])` — and only a select-list alias (`-[k] AS [x]` … `ORDER BY 3`) is accepted. An outer-joined Yes/No column reads as False, not NULL (reader, `IS NULL`, and under DISTINCT); only a non-DISTINCT `-[k]` sort sees the NULL. The builder moves the DISTINCT into a subquery for a computed key or a `Distinct()` followed by `Select`, which puts the ORDER BY outside it — so the DISTINCT arm is reached only by a column at the DISTINCT level (e.g. via `AsSubQuery()`). Read a test's SQL before claiming it covers that arm.

**Don't re-attempt:** an expression key. A non-nullable key keeps the bare column, parenthesized as an int-typed `({0})`, with the direction flipped; a nullable key gets an int-typed unary minus, except under DISTINCT (flip). The int type keeps the remote path's second convert pass idempotent. (#6203, port of #5969 `10f517d5f` + `817b052c2`)

## SQL-PROVIDER: a YDB RETURNING column with an expression

**Tried:** making `UpdateWithOutput(…, (d, i) => new { IsOther = i.ValueStr != "Str1" })` run on YDB by dropping the table qualifier inside output expressions (`YdbSqlBuilder.BuildFieldTableAlias => _buildTableName`, following ClickHouse).

**Failed because:** the qualifier was only the first error. Without it YQL fails at the operator (`(9:10) mismatched input '<>' expecting {<EOF>, ';'}`): `RETURNING` takes column names only, as the comment in `YdbSqlBuilder.BuildOutputColumnExpressions` says.

**Don't re-attempt:** a builder fix. Gate a test that outputs an expression through the fixture's `…WithExpressions` provider sets, which omit YDB (`InsertWithOutputTests`, `DeleteWithOutputTests`, and `UpdateWithOutputTests.FeatureUpdateOutputWithoutOldMultipleWithExpressions`). (#6201, `00d5b0652`)

## SQL-AST: an execution-stable ELSE for a folded LEFT JOIN key (Access, YDB)

**Tried:** keeping `CASE WHEN P THEN outerKey ELSE … END = innerKey` outer-dependent when a parameter makes P false at execution, with ELSE = `CASE WHEN outerKey IS NULL THEN NULL ELSE NULL END` built from `SqlPredicate.IsNull(outerKey)`; with a raw-SQL condition and two NULL branches; and `CAST(NULL AS …)`.

**Failed because:** `SqlExpressionOptimizerVisitor.VisitIsNullPredicate` folds IS NULL on a non-nullable key to false, so the ELSE collapses back to `NULL = innerKey`, which YDB and Jet reject. Jet cannot type `IIF(x, NULL, NULL)` ("Type mismatch in expression"). Jet has no CAST.

**Don't re-attempt:** those forms. Use `SqlPredicate.IsNull(SqlNullabilityExpression.ApplyNullability(outerKey, true))` with `outerKey` as the true branch, only when the folded predicates carry a parameter. (#6157, `276839ffe`)

## SQL-AST: making outer-only LEFT JOIN predicates run on YDB by folding them into join keys

**Tried:** with `IsComplexJoinConditionSupported = false`, folding a LEFT JOIN `ON` predicate that reads only the outer side into an equality key, `CASE WHEN P THEN outerKey ELSE NULL END = innerKey`, in `MoveJoinConditionsToWhere` — plus a wider push-down into the joined derived table, a `JoinMoveSubQueryUp` flatten guard and an Access opt-in. About 280 lines in `SelectQueryOptimizerVisitor` (#6157, closed; head `8747cea6e`, reachable as `refs/pull/6157/head`).

**Failed because:** not on correctness — an agentic review verified the fold for plain keys, row keys and parameter-decided predicates — but on cost: maintainers rejected that much shared-optimizer code for a provider limitation.

**Don't re-attempt:** without maintainer buy-in first. Current behaviour (#6257): such a predicate stays in `ON` and YDB rejects the query (`each equality predicate argument must depend on exactly one JOIN input`); #6148 is in Backlog. The two `#6157` entries above are the fold's known traps if it is ever revived. Access has the mirror defect independently of the flag: Jet applies an outer-only `ON` conjunct as a filter and returns wrong rows (#6215); a test with that shape gates Access on #6215 (`DerivedAssociationKeepsOtherDerivedRows`).

## SQL-AST: an end-to-end test telling per-boundary from outermost-only column-subquery scope apart in `SqlQueryValidatorVisitor`

**Tried:** a nested column-subquery control for the Oracle 11 parent-`IS NOT NULL` check, where the inner subquery's `IS NOT NULL` references the *middle* subquery's table, run with the scope reset mutated to fire only at the outermost boundary (`if (isColumnSubqueryEntry && _currentSources == null)`). Four middle shapes: uncorrelated `OrderBy(...).Select(...).FirstOrDefault()`, uncorrelated one-row `Where(...).FirstOrDefault()`, root-correlated `OrderBy` + `FirstOrDefault`, and an uncorrelated `Sum` over the inner `Count`. A root-correlated `Sum` middle hits `Error_OUTER_Joins` first.

**Failed because:** every shape still threw `Error_ColumnSubqueryShouldNotContainParentIsNotNull` under the mutation (rebuild confirmed by DLL timestamp). On Oracle 11 the `Take` shapes are rewritten into `LEFT JOIN … ROW_NUMBER()` derived tables, so no nested column-subquery boundary survives to the validator; the aggregate shape behaved the same.

**Don't re-attempt:** hunting for a LINQ shape. If the per-boundary reset needs a guard, test the visitor directly on a hand-built AST. (#6027)

## SQL-AST: forcing a Transform-mode rebuild of a typed `SqlBinaryExpression` with an `x + 0` child

**Tried:** a `Decimal(10,2)`-typed `A + (B + 0)` emitted from a `Sql.Extension` builder, expecting the remoting pass (`PrepareStatementForRemoting`, Transform-mode visitors) to reduce `B + 0` and rebuild the sum with `element.SystemType` (`QueryElementVisitor.cs:3060`), dropping its `DbDataType`.

**Failed because:** the build-time `Finalize` already runs `SelectQueryOptimizerVisitor`'s expression optimizer in **Modify** mode (`SelectQueryOptimizerVisitor.cs:43,223`), which reduces `B + 0` in place before any Transform pass sees it, so the rebuild is never reached and the probe is the plain-sum case again.

**Don't re-attempt:** an optimizer-foldable child. Use a child only the *convert* visitor replaces — a `SqlCoalesceExpression`, turned into a `Coalesce` function — which does reach the rebuild; it showed the type loss on the direct path as well (#6056). (#6055)

## SQL-AST: cutting `SelectQueryOptimizerVisitor` whole-tree passes to speed up a deep join chain

**Tried:** skipping the redundant top-of-query whole-tree expression pass (`VisitSqlQuery`'s `:223`) in fixpoint iterations ≥2 (#6140, after #5911 counted five passes per build). The goal was a faster translation of `DeepJoinChainBenchmark` at depth 100.

**Failed because:** the pass was a semantic no-op and the skip is correct (0 SQL diff across the CI matrix), but there was no measurable gain. Interleaved master/branch runs showed no difference above noise in wall-clock or in allocations (~27 MB/build, within master's own ±1 MB). A CPU trace explained why: the whole `SelectQueryOptimizerVisitor.Optimize` is ~45 ms of a ~367 ms depth-100 build. The cost sits in the builder (`ExpressionBuildVisitor.TryGenerateComparison` → `ConvertCompareExpression` ~196 ms, `NullabilityContext.CanBeNull` ~124 ms), in `BasicSqlBuilder.BuildSql` (~123 ms) and in GC stalls. Release work counts later refined the trace (#5738): comparisons and `CanBeNull` *calls* grow linearly with depth, while three costs grow quadratically. `NullabilityCache.IsNullableSourceCalculator` walks the whole query tree once per `(query, source)` key, inside a `NullabilityContext` created fresh for each use (311 k pops at depth 80); the builder's `ExpandToRoot` re-walks the nested LINQ chain at every join level; `SelectQueryOptimizerVisitor` visits reach 79 k at depth 80. Min-of-15 Release self-time at depth 120 (a 138–146 ms build): nullability walk ~22 ms (16%), `ExpandToRoot` ~7 ms (5%), `SelectQueryOptimizerVisitor` ~52 ms (37%), everything else ~55–65 ms. Neither a BFS walk order (−57% pops, still ×3.6 per depth doubling) nor a per-key full-walk index (732 rebuilds for 1,541 lookups) makes the walk linear, because the number of fresh contexts itself grows with depth.

**Don't re-attempt:** pass-count reductions in `SelectQueryOptimizerVisitor` as a performance fix for deep join chains. Profile first ([`measuring-query-build.md`](measuring-query-build.md)). There is no single cost centre (#5738's scope), and reordering or memoising the nullability walk *inside* one `NullabilityContext` buys a constant factor only. Count in a **Release** build: Debug's `#if DEBUG` `Debug.WriteLine($"…{expr}")` (`MakeWithCache`, `SqlQueryColumnNestingCorrector`) renders debug strings that made ~90% of the `CanBeNull` calls. (#5911, #6140)

## SQL-AST: cheap shortcuts in `EnsureReferencesCorrected` for a deep join chain

**Tried:** two ways to cut the quadratic reference-correction walks in `SelectQueryOptimizerVisitor` (95% of its visits on `DeepJoinChainBenchmark`, #5738). (a) Skip the bodies of nested derived tables (FROM subqueries and non-APPLY join sources) during a correction walk. (b) Skip a walk entirely when nothing was registered through `NotifyReplaced` since the previous walk over the same query (`_version` unchanged).

**Failed because:** (a) the walks are wide, not deep. Post-order processing merges each child into its parent before the parent's loop runs, so a walk re-scans one already-flattened level and its ~d pulled-up joins. At depth 80 the 405 walks reached only 81 derived-table bodies, while 75 k of their visits landed on `JoinedTable` / `TableSource` / `SqlTable` / `SqlField` / predicates. (b) Is unsound. In detect mode (master behaviour, with the walks it would skip still run and compared) it missed 3 real tree changes on a 307-test SQLite filter and 31 on a 342-test one: correlated `TAKE 1` subqueries and a `UNION`, because some steps move elements without `NotifyReplaced`. (a) also misses on APPLY bodies, which hold correlated references to the merged child's columns (`AllAnyTests.Any10`, `Issue3432Tests.OuterApplyOptimization`).

**Don't re-attempt:** either shortcut. What works is skipping the joins and FROM tables `MoveSubQueryUp` pulled into the level, as long as every pending replacement is owned by the level or by a source it had when its loop started and still has (#6158; plan `issue-5738-scope-reference-correction`). Probe any variant with a logging detector plus a control that widens the skip, not by test failures: [`evidence-discipline.md`](evidence-discipline.md) → *A probe that throws inside the optimizer can be swallowed*.

## PROV-FIREBIRD: binary Guid *parameter* writes on a UTF8 Firebird 6 database

**Tried:** binding a binary Guid to a `CHAR(16) CHARACTER SET OCTETS` / `BINARY(16)` column (INSERT VALUES, UPDATE SET, WHERE compare) as raw `byte[]`; as native `FbDbType.Guid`; with `FbParameter.Charset` set to `Octets` (and, by reflection, every other charset value) or `FbDbType.Binary`; with explicit `CHAR(16) CHARACTER SET OCTETS` DDL instead of `BINARY(16)`; with an explicit OCTETS CAST target.

**Failed because:** every binary binding fails identically with "Malformed string" (isc 335544849) inside `FirebirdSql.Data.Client` — the client validates the OCTETS parameter bytes against the connection charset, below linq2db. It is encoding-driven, not version-driven: a UTF8-charset FB3/4/5 database fails the same way. Tell: an all-zero UUID parameter succeeds, a non-zero one fails.

**Don't re-attempt:** any linq2db-level parameter / DDL / charset permutation. What works is sending no binary parameter at all: rebind the Guid as its canonical `VARCHAR(36)` text and wrap it in `CHAR_TO_UUID(@p)` server-side (#5485). Keep that wrap octets-only — a Guid mapped to a text column must stay untouched. (#5483)

## PROV-FIREBIRD: an unzoned `DateTimeOffset` literal shifting with the session time zone

**Tried:** suspecting that Firebird 4+, which creates a `DateTimeOffset` column as `TIMESTAMP WITH TIME ZONE` but writes a `DateTimeOffset` literal without a zone (`TIMESTAMP '0001-01-01 00:00:00.0000'`, its zone-aware converter being commented out), moves an injected `0001-01-01` below year 1 in a session east of UTC, as MySQL 8's offset literal did in a session west of it.

**Failed because:** Firebird converts the unzoned literal in the session's zone and the value *keeps* that zone; `EXTRACT` reads in the value's own zone, so `EXTRACT(YEAR FROM COALESCE(col, TIMESTAMP '0001-01-01 …'))` is 1 at `+00:00`, `+05:00` and `-05:00`, with no range error. Measured on Firebird 4 and 5, both `PreferClientCalculation` arms.

**Don't re-attempt:** a Firebird `ConvertDefaultValue` override to add `+00:00`. `PreferClientCalculationTests.OffsetDefaultIsReadIndependentlyOfFirebirdSessionTimeZone` pins the behaviour. (#5983 round 4)

## PROV-FIREBIRD: fixing a cancelled token's stray server cancel inside linq2db (#6012)

**Tried:** four in-library fixes for FirebirdClient 10.3.4 sending `fb_cancel_raise` for a cancelled token, which fails the next call on the attachment. That failure leaves a dead transaction in the `FbCommand`, the reused command half-writes a packet, and the next pooled user hangs. The fixes were: (a) a provider switch so `DataConnection` never reuses its `DbCommand`; (b) `ThrowIfCancellationRequested()` before the provider's async execute; (c) evicting the connection from the pool on `OperationCanceledException`; (d) detecting "the token was cancelled when the driver call returned" at each operation boundary, then `DisableCancel()` + `EnableCancel()` and dropping the command.

**Failed because:** (a) removes only the hang — the stray cancel still fails the next call, on this or another pooled user. (b) cannot close a cancel that lands during the call. (c) has no race-free API: `FbConnection.Close` returns a connection to the pool unless `Database.ConnectionBroken`, and `ClearPool` drops idle connections only, so close-then-clear lets another thread take it; also, a token cancelled as a call *succeeds* still sends the cancel, with no OCE. (d) is sound on paper (the server clears a pending raise on disable, `jrd.cpp` R2_5_9:1712, v5.0.0:9767), but linq2db passes tokens to the provider at ~81 sites, so the user judged it too invasive for an unreported issue.

**Don't re-attempt** without a user report or movement on [FirebirdSQL/NETProvider#1281](https://github.com/FirebirdSQL/NETProvider/issues/1281); the chosen response is a user-side workaround posted on #6012. Probe harness: a hung FirebirdClient connection also hangs process exit (the shutdown pool cleanup blocks in `Detach`), so kill the probe by PID rather than relying on its own exit.

## REMOTE: "Signal/R's default JSON protocol escapes non-ASCII as `\uXXXX`"

**Tried:** a review finding that the Signal/R client's request-size check over-rejects because it measures with a default `JsonHubProtocol`, assumed to write every non-ASCII character as a 6-byte escape, while a client with a relaxed encoder writes UTF-8. Probed with a `LinqToDBSignalRConnection` configured via `AddJsonProtocol(o => o.PayloadSerializerOptions.Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping)` sending 10 000 Cyrillic characters under a 32 KB limit.

**Failed because:** the request was sent with or without the relaxed encoder — the default `JsonHubProtocol` frame is UTF-8-sized for such text. The PR's own `NonAsciiRequestUnderTheLimitIsSent` (6000 × `é` under 32 KB) shows the same.

**Don't re-attempt:** an over-rejection finding built on default-encoder escaping. The JSON-vs-MessagePack gap that remains is only `"`, `\` and control characters (2–6 bytes in JSON, 1 in MessagePack) — a narrow window, unprobed because the test projects reference no MessagePack protocol. (#6014)

## REMOTE: observing a gRPC context's disposal by the server-side connection close over a caller-owned `SocketsHttpHandler`

**Tried:** asserting that disposing an address-based `GrpcDataContext` (or a caller's `GrpcChannel`) closes its connection, by counting Kestrel `ConnectionContext.ConnectionClosed` on the test host, with the tests' shared `SocketsHttpHandler` passed as `GrpcChannelOptions.HttpHandler` and `DisposeHttpClient` unset.

**Failed because:** disposing the channel leaves the connection open in the caller's handler pool: 0 of 1 closed within 30 s, on the unmutated code.

**Don't re-attempt:** a close assertion over a caller-owned handler. Hand the handler to the channel (`DisposeHttpClient = true`, one handler per context), as `GrpcDataContextTests.DisposedContextClosesItsConnection` does. (#6020)

## REMOTE: racing two Signal/R calls' cancellations through one `CancellationTokenSource`

**Tried:** one CTS for both the slot holder and a queued call, cancelled once, to race the holder's slot release against the queued call's cancelled limiter wait (`SignalRTransportTests.QueuedCallCancelledAsTheSlotIsReleasedNeverRuns`).

**Failed because:** the order in which the server sees the two cancellations is not fixed. On net462 the holder's arrived first, so the queued call legitimately got the slot before its own cancellation reached the server, and the test failed with the fix in place (68 calls for 50).

**Don't re-attempt:** a shared source. Give each call its own CTS and cancel the queued call's first, then the holder's; that version is red under the mutation on net10.0 and green with the fix on net10.0 and net462. (#6014)

## BUILD: regenerating `CompatibilitySuppressions.xml` for a field→property change

**Tried:** turning a **shipped** public static field into a property of the same name and type (`Configuration.OptimizeForSequentialAccess`), then regenerating suppressions with `dotnet pack -p:ApiCompatGenerateSuppressionFile=true`, expecting a new suppression for the removed field.

**Failed because:** the regeneration produced zero changes — ApiCompat as configured in this repo does not report field→property as a breaking removal. The PublicAPI analyzer files (`*REMOVED*` + the new accessors) are the only artifact that changes.

**Don't re-attempt:** a slow Release pack to "fix" suppressions for this shape, or a blocking review finding claiming "ApiCompat will fail" without running the tool. (#5639)

## BUILD: guarding an Azure test job with a matrix variable in its job-level `condition:`

**Tried:** adding `ne(variables['title'], '')` to the **job-level** `condition` of `test_windows_job` / `test_ubuntu_job`, so an OS whose matrix selects no leg is skipped instead of reporting a green job that ran nothing.

**Failed because:** a matrix variable is **empty when a job-level condition is evaluated** — it resolves at step level only. Build 23453 finished green in 53 min with no `Win` or `Lin` job record at all, including the populated matrix: every `test-all` would become a green run that executes nothing — the failure the guard was meant to prevent.

**Don't re-attempt:** any `variables[...]` matrix reference in a job-level `condition:`. Guard with a **step** whose `condition: and(eq(variables.title, ''), succeeded())` names the state in the timeline (the `test-workflow-*.yml` templates already use that form). More generally, an Azure expression is proven only in a position it already runs in, and a change whose failure mode is a silent green must not merge on reasoning. (#5880, reverted in `4043579ee`)

## BUILD: the intermittent `CS2012` file lock in the GitHub Actions build

**Tried:** `-p:UseSharedCompilation=false` on the solution build (no compiler server, so nothing should hold the DLL), and `--no-build` on the *Pack* step (one less compile to race).

**Failed because:** the cause is one project + TFM **compiled twice concurrently** into the same obj path in one `dotnet build linq2db.slnx`, not a long-lived handle. Without the server the lock holder just moved `VBCSCompiler` → `csc` and the file moved to `.build/obj/LinqToDB/Release/net8.0/linq2db.dll`. And `--no-build` breaks pack outright: `Source/LinqToDB.CLI` packs a .NET tool from per-RID publishes a plain build never produces (`MSB3030 … osx-x64\dotnet-linq2db.runtimeconfig.json`).

**Don't re-attempt:** either flag, or `-m:1`. What works is pre-building the contended projects so the solution build finds them current — `build.yml` → *Build hot-spot projects*; a project that starts failing later gets added there. It is intermittent: `gh run rerun <id> --failed` with no change tells a flake from a real failure, and a candidate fix has to be judged over several runs. (#5858, upstream dotnet/roslyn#77538)

## DATA: reproducing an ADO connection-pool leak in a test

**Tried:** looping past Max Pool Size with a `using var ctx` per iteration; looping with one shared context.

**Failed because:** both are false passes. Disposal returns the connection every iteration, and a single shared context holds a single physical connection — neither can exhaust the pool.

**Don't re-attempt:** those shapes. Create the leaking contexts **without disposing** them and keep them alive (e.g. in a `List`) so finalization can't return the connections, then loop past Max Pool Size (default 100). Expect the stress run to OOM-kill a DB container (`sql2022` exited 137); restart it between the red run and the fix-verify run. (#5364)

## EXPR-TRANS: `[EagerEvaluation]` to desugar an overload whose arguments carry `Sql.*` calls

**Tried:** marking the `Pivot` / `Unpivot` / `SelectDynamic` convenience overloads `[EagerEvaluation]` so the exposer runs them when they are written inline in a sub-query over a query-chain source.

**Failed because:** the attribute evaluates the call only when `IsCompilable` holds, and `CanBeEvaluatedOnClientCheckVisitorBase.VisitMethodCall` rejects any server-side-only method, including one inside a quoted lambda argument. A `SelectDynamic` template `(x, n) => Sql.Property<decimal>(x, n)` made every inline call throw *"requires client-side evaluation but its arguments are not compilable"*. A correlated source is not compilable either, so it gets the same error.

**Don't re-attempt:** `[EagerEvaluation]` for an overload whose lambdas may contain `Sql.*` calls. Desugar in a builder instead, running the public method over `ExpressionQueryImpl.CreateQuery(…, sourceExpression)`, and keep the folded arguments in the cache key: [`architecture.md`](architecture.md) → *Values a builder reads after the cache key*. (#5708)

## EXPR-TRANS: witnessing that expose re-visits a subtree it rewrote

**Tried:** using `[ExpressionMethod]` members and `Sql.Property` inside an `ExposeExpressionVisitor` rewrite's output as the red→green witness for the branch returning `Visit(rewritten)` rather than `rewritten`. The plan predicted the un-visited form would leave both unexpanded and fail.

**Failed because:** the mutant returning the rewrite un-visited stayed green in two runs, cells correct. The query builder resolves `[ExpressionMethod]` members and `Sql.Property` itself during build, so expose never has to have done it.

**Don't re-attempt:** as a test obligation — no query result can tell the two apart. Keep `Visit(rewritten)` for consistency with the sibling arms, and state that it is unwitnessed. (#5708 `PivotExpander`, plan A-18, 2026-10-22)

## EXPR-TRANS: reproducing a host-only clrjit crash by matching the .NET Framework build

**Tried:** reproducing #6042, a stack overflow in `clrjit.dll` from the `QueryCache` static constructor. First on GitHub Actions images, including `windows-2025` with the reporter's exact build (4.8.09221) as x86 and x64. Then by measuring how much stack the JIT needs for that initializer, on the theory that the thread was already out of stack.

**Failed because:** neither reproduces; the stack headroom matched an empty class to within 1 KB. The trigger was the host: a C++Builder process that unmasks FP exceptions, so the x86 JIT faults compiling `double >= long.MaxValue`.

**Don't re-attempt:** chasing a native-host crash by framework version or stack depth. Ask first what hosts the process and whether it is x86, then probe with FP exceptions unmasked ([`bug-investigation.md`](bug-investigation.md) → *A .NET Framework crash only inside a native host*). (#6042, #6053)

## SQL-PROVIDER: ranking a `DateTime64` with no precision coarse on both sides of `IsCoarserDateTime`

**Tried:** fixing YDB's whole-second `Datetime64` being ranked sub-second (a literal beside `MAX(D64)` lost its fraction) by ranking every precision-less `DataType.DateTime64` as whole-second in `QueryHelper.DateTimeRank`.

**Failed because:** the rank is read for the other side too. On ClickHouse a literal's own type often arrives as `DateTime64` with no precision, so a `DateTime` column stopped counting as coarser than it and the literal was narrowed again: 18 tests per ClickHouse provider red (`CoarseAggregateComparedWithFinerLiteral`, `…InListKeepsLiteralTime`, `…SetOperationKeepsLiteralTime`, the window-function cells).

**Don't re-attempt:** a symmetric default. An unknown precision must answer "coarser" from both positions (low as the operand, high as the `than` side), so it only ever lets the value keep its own type. (#5959 MAJ012, `7eefd2deb`)

## SQL-PROVIDER: pinning the ClickHouse `Decimal128 → Decimal256` promotion in `GetDecimalTypeForValue` with a test

**Tried:** a `Decimal128(38,10)` column holding a 28-digit value beside a scale-11 literal, arm disabled, in three shapes: `MAX(col) = lit`, a captured `IN`, a `UNION`.

**Failed because:** the comparison and the `IN` pass without the arm (ClickHouse appears to widen a `Decimal128` comparison internally), and the `UNION` result overflows `System.Decimal` on the client whichever family is rendered. The `Decimal32` arm is observable (`Can't compare decimal number due to overflow`).

**Don't re-attempt:** a test cell for that arm; it cannot go red. (#5959 SUG203, `f93720bd9`)

## SQL-PROVIDER: reading the `DbType` on the IN-list values side of ClickHouse's `VisitInListPredicate`

**Tried:** testing the IN-list values with `ClickHouseExpressionExtensions.IsDateTime64` (`DataType` plus `DbType`), as the operand is, when fixing a DbType-only `DateTime` column beside a sub-second literal.

**Failed because:** a value lent the column's type carries `DateTime64` with `DbType "DateTime"`, but the ClickHouse literal writer renders by `DataType`. It was still written `toDateTime64(…)`, the operand was not wrapped, and the server refused with `Code: 53`.

**Don't re-attempt:** the `DbType` test on rendered values. Read the `DbType` for what the server sees of a column operand; test values by what the writer emits, their `DataType`. (#5959 MAJ011, `2940edbc4`)

## EXPR-TRANS: parameterizing a client-only `as` (`TypeAs`) through `HandleValue`

**Tried:** adding `ExpressionType.TypeAs` beside `ArrayLength` to the new `HandleValue` case in `ExpressionBuildVisitor.VisitUnary`, since a captured `o as int?` fails translation through the same missing case.

**Failed because:** #5144 keeps `as` non-convertible on purpose. `as` is `try_convert`, which linq2db does not support across providers; `ConstantTests.NullableTypeConstantDefininitionAsSqlThrows` pins the exception. Through `HandleValue`, `Sql.AsSql(1 as int?)` folds to `SELECT 1` and that test goes red on every non-SQLite provider.

**Don't re-attempt:** making `as` convertible without a maintainer decision reopening #5144. `ArrayLength` alone shipped. (#6103 plan, critic finding)

## EXPR-TRANS: binding an untranslated `DateTime.Now` as a parameter everywhere

**Tried:** making a client-side clock (`Now`, `UtcNow`) a query parameter wherever it appears, so that the cached SQL text stays the same.

**Failed because:** in a projection nothing gives the parameter a type. DB2, Informix, Firebird, Sybase, SAP HANA ODBC and DuckDB failed the `DateTimeFunctionsTests` clock tests with `inline: False`. Beside a mapped column the parameter takes the column's type, and the same providers accept it.

**Don't re-attempt:** a clock parameter in a projection, or a provider flag to choose between the forms. Decide by whether a mapped column stands beside the value: a parameter there, elsewhere a literal read on every execution. (#6185, plan amendments A-11 to A-13)

## EXPR-TRANS: probing builder-time evaluation through a `[SqlQueryDependent]` argument

**Tried:** reaching `EvaluationHelper.EvaluateExpression`'s compiled-query `ArrayIndex` arm with `CompiledQuery.Compile((dc, id) => dc.Person.Where(…).TagQuery(tags[1]))`, since `TagQueryBuilder` calls `builder.EvaluateExpression<string>`.

**Failed because:** `TagQuery`'s argument is `[SqlQueryDependent]`, and expose materializes such arguments into constants before any builder runs (`ExposeExpressionVisitor.VisitMethodCall` → `HandleSqlDependentParameters`), so the builder only ever evaluates a `Constant`. The same holds for `QueryName`, `AsSubQuery(name)`, `TakeHints` and `NullsPosition`. The probe printed the right tag, which said nothing about the suspect arm.

**Don't re-attempt:** a `[SqlQueryDependent]` argument as the carrier for a build-time-evaluation probe. Use a plain argument the builder evaluates itself, such as `CountBy`'s comparer (`CountByBuilder.cs:46`), which reproduced it as #6139. (#5879, U-10)

## TESTS-LINQ: probing a window function in a child collection over the `Parent` / `Child` model

**Tried:** probes of the shape `db.Parent.Select(p => new { p.ParentID, A = db.Child.Where(c => c.ParentID == p.ParentID).Select(c => new { c.ChildID, Rn = Sql.Window.RowNumber(w => w.OrderBy(c.ChildID)) }).ToList() })`, with and without an `OrderBy` above the key filter, to reach `KeyedQuery`'s refused-attempt rollback.

**Failed because:** on SQLite every variant threw `ServerSideOnlyException: 'RowNumber' is server-side API` under `Default`, `KeyedQuery` and `CteUnion`, on master (2026-12-15) and on the PR alike, so the probe reached nothing. The same shape over `EagerLoadingStrategyKeyedQueryTests`' local `PkParent` / `PkChild` tables runs (`Select_KeyedQuery_WindowOverFilter`). The cause was not traced.

**Don't re-attempt:** window-function eager-load probes on the shared `Parent` / `Child` model. Build them on the fixture's local tables. (#6615 round 5, three attempts)

## TESTS-INFRA: one `Microsoft.SqlServer.Types` for both SqlClients on net8+

**Tried:** replacing the Redist dotMorten 1.5.0 test reference (`Tests/linq2db.Providers.props`) with the official `Microsoft.SqlServer.Types` 170.x, and with dotMorten 2.5.0, to un-gate the MDS hierarchyid / spatial tests.

**Failed because:** each assembly binds its UDT types to one client — 1.5.0 to System.Data.SqlClient, 170.x to `Microsoft.SqlServer.Server` (MDS 5+; SDS then fails `InvalidUdtException … no UDT attribute`), 2.5.0 to MDS 4.0 (`CS7069` / `TypeLoadException` against MDS 7). SDS and MDS contexts share the test process, and only one `Microsoft.SqlServer.Types` loads. The official package's native spatial library is also `win-*` only, while the SQL Server 2017+ net8+ suites run on Linux.

**Don't re-attempt:** a single-assembly swap. Un-gating MDS needs SDS dropped from the net8+ matrix or a separate test process per client. (#5730)

## TESTS-INFRA: dropping YDB's in-memory PDisks so the container survives a restart

**Tried:** fixing the `local-ydb` container that turns permanently `unhealthy` after a stop/start (`database doesn't have storage pools at all…`, code 2017; ydb-platform/ydb#17760) by removing `YDB_USE_IN_MEMORY_PDISKS=true` (the upstream suggestion), and by putting the disk-backed PDisks on `--tmpfs /ydb_data`.

**Failed because:** disk-backed PDisks on Docker Desktop ran ~1 create/insert/select/drop cycle per minute against ~180 in memory — the reason #5756 added the flag. tmpfs survives restarts but ran ~20–40% below in-memory (measured on a saturated host).

**Don't re-attempt:** either. Keep in-memory PDisks; `ydb.cmd` / `ydb.sh` copy `ydb-preinit.sh` into `/preinit.d`, which empties the working directory before every start, so a restart redeploys an empty database. A container created before that script needs one recreate. CI never restarts its container and keeps the plain flag. (#6686)

## LINQ: fixing query-cache misses on collection constants at `EqualsToVisitor`, or by restoring every dropped compare

**Tried:** for #5843, (1) content equality in `EqualsToVisitor.EqualsToX(ConstantExpression)`; (2) removing the `sqlValues.Contains(value)` filter in `ExpressionCacheManager.BuildQueryCacheCompareInfo` entirely.

**Failed because:** (1) misses the real defect. A build-time value the optimizer folds out of the SQL (`true AND p.ID = 2` → `p.ID = 2`) loses its compare, so a mutated array, a `static readonly` holder's field and a fresh placeholder-constant object all replay stale SQL whatever `EqualsToX` does. It also bypasses `NpgsqlPath.Equals` and any `object`-typed collection's own `Equals`. (2) is correct, but in a 509-test census 2,426 of 3,774 registrations were dropped and almost all are already compared by the key (bare scalar constants, `Default`, duplicates of a surviving accessor), so it compiles a needless delegate per cached query.

**Don't re-attempt:** either. Make the value a parameter when the key does not determine it (`IsImmutableVisitor` / `CanBeConstant`, #6185), so that a fold of it cannot go stale. `IsCoveredByCacheKey`, the earlier answer, is gone.

**Also tried (#5843 A-2), on which constants a compare takes out of the key (`nonComparable`):** (3) keeping every constant of a restored compare in the key; (4) an `IsCoveredByCacheKey` guard that never skips a constant already in `nonComparable`.

**Failed because:** (3) an array kept in the key is reference-compared, so `FoldedConstantArray*HitsOnEqualArray` / `FoldedConstantArrayLength` miss on an equal fresh array. (4) a Skip/Take literal becomes a parameter and its dropped bare registration is then compared by value, so `Skip(1)` / `Skip(2)` stop sharing a query (14 `TakeSkipTests` reds). Both measured.

**Don't re-attempt:** either. Per compare, take out only the constants the key cannot compare by value (`PrepareComparedAccessor` / `IsComparedByValueInKey`); leave parameter entries as they are.

**Also tried (#6185), for a hand-built `Constant(array)` that a parameter takes out of the key while something else read it at build time (`TrimStart(c) … && c[0] != …`):** (5) keeping the array in the key when it is used outside every compared accessor; (6) registering the array where an equal expression's translation is reused.

**Failed because:** (5) loses the cache hit on an equal fresh array, and repairing that took a public `ITranslationContext` overload and tracking of merged conditions. After #6444, which compares `[SqlQueryDependent]` collections itself, no test needed it. (6) six sites answer from `_translationCache`, and the registration covered two: `TrimStart(c1).Length … TrimStart(c2).Length` is answered by `HandleMember`, one level above the registered call (critic, by reading; `TrimLengthsOverEqualArraysBesideElement` covers the shape).

**Don't re-attempt:** either. Decide from the constant's positions in the query, not from who reads it: one that a parameter reads in part and that also occurs outside every parameter is compared by content at each position.

## LINQ: a compiled query reusing a context-read query-filter value without revalidation

**Tried:** reviewing #6444 against #6314, arguing that skipping dynamic-accessor revalidation for a compiled query when the context has no keyless interceptor (`Query{T}.cs:59` on #6444) reuses the first context's value for `HasQueryFilter<TDc>((q, dc) => q.Where(e => e.Id <= dc.Limit))`. #6314 tests that shape as `CompiledQueryContextFilter`.

**Failed because:** measured on SQLite.MS on master, #6314 and #6444, with no interceptor and two contexts at limits 2 and 3: compiled `Count()`, compiled table and LINQ all return 2 / 3 / 2. The value is read from the executing context's `dc` when the query runs, not baked in at build.

**Don't re-attempt:** treating `CompiledQueryContextFilter` as proof that #6314 fixes something #6444 does not. It guards behaviour master already has; on that path the two PRs differ in cost only.

## LINQ: DistinctBy ordering plumbing — publishing window placeholders, clearing every lower ORDER BY

**Tried:** for #6197 round 3, (1) re-applying the ROW_NUMBER window's sequence-built placeholders (`DistinctByBuilder.BuildOnSequence`) as the outer ordering, not only as window arguments; (2) clearing every non-limited single-source ORDER BY below the DISTINCT ON query once the captured ordering was re-translated onto it (`ClearConsumedOrderBy`).

**Failed because:** (1) `OrderByBuilder` publishes the re-applied bodies as the captured ordering, and a `GroupBy` above cannot match `SqlPlaceholderExpression`s anchored at the inner sequence to its keys, so it dropped the ordering and the next `DistinctBy` threw (`DistinctByAfterGroupByOverDistinctBy`, green on the PR head before). (2) the query below can be an inner DISTINCT ON whose ORDER BY picks its surviving rows (`DistinctByAfterDistinctByOnLeadingKeyKeepsOrdering`, DuckDB), or the only full copy of the ordering when `AddCapturedOrdering` skipped an outer-correlated key (`DistinctByInSubQueryAfterGroupByOuterAndInnerKeyOrderedByFunctionOfKey`, DuckDB). Both measured red.

**Don't re-attempt:** either. Re-apply the captured expressions and keep the placeholders inside the window; stop the clear at a DISTINCT (ON) query, and skip it below the DISTINCT ON query when an entry was left out.

## EXPR-TRANS: telling a `Distinct`'s SQL consumer from materialization by its `BuildInfo`

**Tried:** deciding in `DistinctBuilder.BuildMethodCall` whether the DISTINCT will be aggregated or materialized, from `buildInfo.IsSubQuery` / `CreateSubQuery` / `Parent`.

**Failed because:** top-level `Distinct().Count()` and `Distinct().Take(n).ToList()` arrive with identical flags (`IsSubQuery=False, CreateSubQuery=True`; #6170 instrumentation).

**Don't re-attempt:** read the request instead. Consumers that use the projection in SQL (aggregates, `Contains`, join keys) ask `DistinctContext.MakeExpression` with `SQL` flags; materialization asks with `Expression`. Also, `AggregateExecuteBuilder`'s key-initialization result used to be discarded, so a guard placed only in the context was invisible to aggregates. (#6170, `18af18415`)

## EXPR-TRANS: matching a placeholder built in a sub-query's context against an outer select list by reference

**Tried:** deciding whether a client value's input is a `Distinct` column (#6170 MAJ003) by building the input chain (`Ref(SubQueryContext).ChildID`) with `BuildSqlExpression(chainRoot.BuildContext, chain)` and comparing `placeholder.Sql` by reference to each DISTINCT `SqlColumn.Expression`; then the same after `UpdateNesting(chainRoot.BuildContext, …)`.

**Failed because:** the placeholder is in the input query's coordinates — `SelectQuery` is the input sub-query, `Sql` the expression *inside* it (`t98.ChildID`) — while the DISTINCT column's expression is the input query's own `SqlColumn` wrapping it (`t101[67].ChildID := t98.ChildID`). `UpdateNesting` against the same context changes nothing. Every `SubQueryContext` between the input and the DISTINCT (`OrderBy`, `Take`, a second `Select`, `AsSubQuery`, hints) adds one more `SqlColumn` layer.

**Don't re-attempt:** either reference comparison. Walk the outer column's `SqlColumn` chain to the layer whose `Parent == placeholder.SelectQuery`, then compare that layer's `Expression` to `placeholder.Sql` (`DistinctBuilder.SelectsPlaceholder`). (#6170, `979a9f2ae`)

## EXPR-TRANS: forcing a parameter into an object row of `Distinct()` with `Sql.Parameter`

**Tried:** `db.Person.Select(r => new { Value = Sql.Parameter(value) }).Distinct()` in `AccessTests.TestParametersWrapping`, to keep a SQL parameter among the DISTINCT columns after #6581 stopped selecting captured values there.

**Failed because:** an outer `Sql.Parameter` in an object row stays on the client, as the bare captured value does: both emit `SELECT 1 FROM (SELECT DISTINCT 1 as [c1] …)`, with and without `Distinct()` no parameter is sent, and the rows are right. Measured on Access ACE ODBC with the #6581 branch.

**Don't re-attempt:** `Sql.Parameter` for a test that needs a parameter in the select list. Select a scalar: `Select(r => value).Distinct()` builds the value as its own DISTINCT column (`SELECT DISTINCT CVar(?)`). (#6581, `9ece32e19`)

## SQL-PROVIDER: rounding a double on Access with a midpoint test against a literal

**Tried:** porting `RoundAwayFromZeroByMagnitude` to Access for `Sql.Round(double)` / `Math.Round(double, AwayFromZero)`: first `IIF(m - Int(m) = 0.5, Int(m) + 1, Round(m, 0))`, then `Int(m) + IIF(m - Int(m) >= 0.5, 1, 0)`.

**Failed because:** ACE (OLE DB and ODBC) compares a Double with the literal `0.5` imprecisely. A probe showed that `F = 0.49999999999999994` is stored exactly and that `F - Int(F)` comes back exact, yet `IIF(F < 0.5, 1, 0)` returns 0. `Round` was not the culprit: removing it changed nothing.

**Don't re-attempt:** comparing a double with a fractional literal in Access SQL when the outcome must be exact. Use arithmetic: `Int(m) + Int((m - Int(m)) * 2)`, since the doubling is exact (`bdc4a2ff7`). The same caution applies to any other Access emulation that tests a double against `0.5`. (#6151)

## SQL-PROVIDER: rounding away from zero on MySQL with an exact power of ten

**Tried:** (#6722) keeping `Sql.Round(double)` exact for decimal operands on MySQL and MariaDB by scaling with `CAST(power(10, p) AS DECIMAL(65, 30))` instead of the double `power(10, p)`.

**Failed because:** a `DECIMAL(65, 30)` has room for 35 integer and 30 fractional digits. At `p = 36` it clamps, and the result is silently wrong (measured). Below `-30` the scale becomes 0 (critic round 4, by reading). Capping `p` at 30 changed tiny doubles, and ClickHouse and DB2 would still be wrong for a decimal whose type says double.

**Don't re-attempt:** any exact-scale form. Compute only the exact midpoint and leave the rest to the native function: `CASE WHEN m - floor(m) = 0.5 THEN sign(v) * (floor(m) + 1) / power(10, p) ELSE round(v, p) END` with `m = abs(v) * power(10, p)` as a double (`RoundAwayFromZeroByMagnitude`). (#6722, 2026-12-26.)

## SQL-PROVIDER: probing the alias uniquifier at the limit with duplicate root columns

**Tried:** reproducing a duplicate alias that sits exactly at the identifier limit by selecting two same-named physical columns at the root (`from a in t from b in t select new { A = a.Val, B = b.Val }` with a 127/128-character column name on SQLite).

**Failed because:** the column uniquifier's fallback seeds from the member alias (`A` / `B`), not the physical name, so `MakeUniqueNames` never sees the long duplicate; the query finished at every length.

**Don't re-attempt:** the column path. Use two table sources sharing an alias: `t.Select(LONG => LONG.Id).Concat(t.Select(LONG => LONG.Id))` with a lambda parameter of limit-1 or limit characters reproduces the non-terminating loop under a `Task.Wait` timeout. (#5772 MAJ001)

## REMOTE: reaching a multi-step scenario through remote `ToSqlQuery`

**Tried:** probing remote `GetSqlText` for a scenario with non-main steps (identity `SELECT`, truncate reset, insert-or-update emulation) to exercise `ScenarioCommandRenderer.PrepareStepAliases` on the client.

**Failed because:** every multi-step scenario belongs to an operation with no `ToSqlQuery` overload; the `IQueryable`, `IUpdatable`, `IValueInsertable`, `ISelectInsertable`, multi-insert and `IMergeable` overloads all build single-step statements.

**Don't re-attempt:** a public-API probe. A defect on that path is latent; test it by calling the remote runner's `GetSqlText` on a hand-built scenario, or record it as unreachable. (#5772 NIT005)

## SQL-PROVIDER: deciding what Access accepts from the ODBC driver alone

**Tried:** concluding that Access cannot hold a `"` in a bracketed name because `CREATE TABLE … [Say "Hi"]` fails.

**Failed because:** only the ACE **ODBC** driver rejects it (its error shows `'[Say [Hi]]'`: it rewrites `"` before parsing). ACE OLE DB and LibRed accept `[Say "Hi"]` in `CREATE`, `ALTER`, `SELECT`, `INSERT` and `UPDATE`.

**Don't re-attempt:** a single-flavour Access probe. Run ACE OLE DB, ACE ODBC and LibRed (all local, no container) and put an ODBC-only refusal in `AccessODBCSqlBuilder`. (#5772 MAJ002)

## SQL-PROVIDER: separating PostgreSQL's numeric and double rounding routes with residue values

**Tried:** a control for `Math.Round(double, p, AwayFromZero)` that should go red if the `Sql.Round(double, p)` decimal cast (`RoundThroughDecimal`) leaked onto the `Math.Round` path. Residue doubles {1.15 @1, 2.675 @2, 1.005 @2} were run with the leak mutated in.

**Failed because:** two reasons, both measured.
- The mutant stays green. PostgreSQL's away-from-zero formula is `FLOOR(v * POWER(10, p) + 0.5) / POWER(10, p)`, and `POWER(10, int)` resolves to `power(double precision, double precision)`. So `v::decimal * POWER(10, p)` is a double again, and the cast changes no value.
- Up to .NET 10, `Math.Round(double, digits, mode)` scales by `10^digits` before rounding. 1.15 and 2.675 become exact ties (1.2, 2.68), which is what a decimal route gives too. .NET 11 rounds the exact binary value instead (1.1, 2.67, measured on 11.0.0), while the SQL formulas still scale. A test asserting the scaled SQL result computes its expected side by scaling (`MathFunctionTests.ScaledRound`), not with the client's `Math.Round`.

**Don't re-attempt:** separating the routes through that formula. The cast is observable only in a native `ROUND(numeric, p)` arm (PostgreSQL's to-even path). Compute any `separates:` row's two answers with `dotnet fsi` and a SQL probe before writing it. (#6151)

## EXPR-TRANS: asserting the SQL of a constant member call inside a predicate

**Tried:** `Where(p => p.ID == 1 && Sql.Truncate(2.7m) == 2m)` plus a `ToSqlQuery().Sql` assertion, as a control for `TranslateTruncateMethod`'s client-evaluation guard.

**Failed because:** the comparison is constant as a whole, so it is folded on the client before any member translator runs. With the guard removed, the SQL was still `WHERE [p].[PersonID] = 1` (SQLite.MS, measured).

**Don't re-attempt:** a constant-only comparison as a translator control. Put a column on one side of the comparison, or assert in a projection. (#6151)

## BUILD: a `net11.0-browser` asset to give browser-wasm apps a different build

**Tried:** packing `lib/net11.0` (runtime-async) beside `lib/net11.0-browser` (without it), so a Mono browser app would load the second one.

**Failed because:** a browser-wasm app targets plain `net11.0` with `RuntimeIdentifier=browser-wasm`, so NuGet resolves `lib/net11.0` and never selects the `-browser` asset. Measured with packed test packages on a `Microsoft.NET.Sdk.WebAssembly` app under Node: Mono failed with `Runtime Async is not supported on this platform`, and CoreCLR loaded the same `lib/net11.0`. NuGet keys on TFM + RID only, so no layout can give Mono and CoreCLR different files.

**Don't re-attempt:** a platform TFM for a RID-only distinction. Use `runtimes/browser-wasm/lib/<tfm>`, which both browser runtimes load. (#5944)

## ANALYZERS: proving a generator does no syntax work through `trackIncrementalGeneratorSteps`

**Tried:** asserting that a generator's `GeneratorRunResult.TrackedSteps` contains no syntax-provider step, as the instrument for "the generator does no per-tree work in a project that has not opted in".

**Failed because:** an untracked `CreateSyntaxProvider` (no `.WithTrackingName`) records no step. Measured by adding one on purpose: the tracked steps were `AnalyzerConfigOptions, Compilation, ImplementationSourceOutput, SourceOutput`, and the assertion stayed green.

**Don't re-attempt:** use an instrument that can go red — a source guard that parses the generator file for `.SyntaxProvider` access, or an internal hook (set by reflection) invoked where the walk starts — and prove each by its mutation.

## CODEGEN: enumerating the readers of an AST member with a text regex

**Tried:** listing every non-visitor reader of a few SQL AST members (`SqlCteField.Column`, `SqlCteTableField.CteField`, `SqlCteTable.Cte`, `SelectQuery.SetOperators`) by a regex over `Source/LinqToDB/Internal` (`\.CteField\b`, `\.Cte\??\.Body\b`, `Parent\??\.SetOperators`, …), as the completeness evidence for a design that had to charge or guard each one.

**Failed because:** a member read has spellings a text pattern cannot see: implicit `this` inside the owning type (`Cte?.Body` in `SqlCteTable.GetKeys`), property and extended property patterns (`is SqlCteTable { Cte: { Body: … } }`, `{ CteField.Column: { } x }`), and receivers held in locals (`var p = column.Parent; … p.SetOperators`). Each critic round found another site the last sweep missed.

**Don't re-attempt:** a regex census for member reads. Write a temporary `DiagnosticAnalyzer` in `Source/CodeGenerators` over `IPropertyReferenceOperation` / `IFieldReferenceOperation` filtered by the member symbols, reporting the containing member, and run one Release build of `Source/LinqToDB`: the diagnostics are the census (137 reads in 68 members for those four links). Keep the analyzer as the standing guard, with a per-member disposition attribute. (2026-11)

## SQL-AST: reusing column answers inside one `NullabilityContext.CanBeNull` call, kept exact against the cut-based walk

**Tried:** memoizing column answers within one outermost `CanBeNull` call so a recursive CTE whose columns read each other (`ParentID = ct.ParentID + ct.Level`) stops costing ~N^M walks per call, while answering exactly as the walk without reuse does (#6489, on top of #6490).

**Failed because:** a reused answer depends on three things; the first was designed in, the other two were each found by a critic round:
1. the cycle cuts it made at columns above it, and their cut answers by type;
2. the columns it walked in full - a fresh walk cuts at any of them that are on the path now (`Len <- Name` int over string, `Name <- Len` string over int, `Total <- Len + Name`);
3. the context's `Queries` - a branch column called from a context without its branch answers a column below it with an outer-joined table unresolved, and that answer is then reused under the head's loop, where the branch is in the context.

Checks 1-2 made self-reading shapes linear, but cross-referencing columns stayed ~N^1.5 per call during translation, because the optimizer's pass-through wrapper columns create many distinct path states. Checking 3 exactly costs about a re-walk per reuse, or forbids the cross-branch reuse the issue needs.

**Don't re-attempt:** answer reuse that must equal the cut-based walk. Start from an order-independent fixed-point evaluation per cycle, which is linear but changes some answers (an `int` anchor with an `int?` recursive branch becomes not nullable) and so needs a baselines review. The parked implementation, with failing tests for the last two: agents `plans/issue-6489-fix-cross-column-cte-walk/implementation.patch`, which applies on linq2db `b519aecab`. (#6489, 2026-11-27)

## EXPR-TRANS: gating a memo of `SuggestColumnDescriptor` answers by build phase or by answer shape

**Tried:** (#6584) keeping descriptor-probe answers safe during CTE builds by (1) not storing while `Builder.IsRecursiveBuild`, (2) copying `_translationCache`'s guard `!Builder.IsUnderRecursiveBuild(expr)`, (3) not storing `[null/null]` answers, (4) a `Find` walk for an unresolved `SqlCteField` in the probed SQL.

**Failed because:** (1) `InitQuery` pushes for every CTE body, so #6279 chains inside `.AsCte()` stayed 2^n (299 MB at depth 16). (2) It matches only the pushed CTE reference itself, not a member over it; all 4 stale answers in `CteTests.RecursiveTest` remained. (3) An operand combining a CTE field with another column (`ct.ChildID + g.GrandChildID`) answers with the other column while the field is unresolved, so the stale answer is not `[null/null]` (8 divergences); and widened-column chains (`(double)p.ID + 1.0 + …`) went 2^n (211 MB). (4) `QueryVisitor` `Find` does not descend into column references, so it would need a second copy of `GetColumnDescriptorCore`'s walk (set aside on reading, not run).

**Don't re-attempt:** gating stores by phase or by the answer. Version the state instead: `CteContext.RegisterField` bumps `ExpressionBuilder.DescriptorStateVersion`, and the version is part of `ProbeCacheKey` (`a3939e302`). Verify any change with a shadow that re-probes every hit and compares by reference, run over `CteTests` / `CteMaterializedTests` plus a fixture where a CTE join-key field meets another column. (#6584, 2026-12-05)

## EXPR-TRANS: skipping or type-gating the operand pre-visit in `HandleBinaryComparison`

**Tried:** (#6584 A-5) ending the per-level doubling of comparisons nested through conditionals (`(x > i ? 1 : <previous level> ? 2 : 0) == 0`) by (1) not pre-visiting the operands at all, and (2) pre-visiting them only for `==` / `!=` when the left operand's type can hold NULL.

**Failed because:** (1) `HandleEquality` needs the translated operands to rewrite a collection or an entity compared with `null`; without them `AssociationTests.ManyAssociationEmptyCheck1` / `2` throw "could not be converted to SQL". (2) Nullable arms (`int?`) still doubled: 258.5 MB at depth 12, against 269.5 MB with no change.

**Don't re-attempt:** either. Remember instead, per comparison node and visitor state (the descriptor probe's `ProbeCacheKey`), that both operands translated to SQL values, since `HandleEquality` never rewrites such a comparison (`04fc6ea31`, a snapshot dictionary of its own). Verify with a shadow that asks `HandleEquality` at every repeat key, plus a control with the node dropped from the key, which must diverge. (#6584, 2026-12-20)

## EXPR-TRANS: telling a reference to a grouping from a projection over it by type or by aggregation root

**Tried:** `BuildAggregationRoot(ref)` resolving to the `GroupByContext`, plus `ref.Type == GroupByContext.ElementType` (`ReadGroupingDirectly`, `c315305ad`).

**Failed because:** `SelectContext` answers the aggregation root with its `InnerContext` whatever its body returns, and `GroupByContext.ElementType` is the result selector's type for `GroupBy(key, resultSelector)`. A result-selector row, or another grouping of the same type, passed the check: wrong sums, `SUM(!!!)` and wrong keys, where master was correct.

**Don't re-attempt:** a type check. Resolve with `BuildPurpose.Traverse`, which follows what each projection returns, and step through `PassThroughContext` (`DistinctContext` stops a traversal). (#6343, `cedbf3416`)

## EXPR-TRANS: a `PreferClientCalculation` regression from the window-call walk through a mapped wrapper

**Tried:** (#6512 round 2) checking whether `IsWindowOrAggregateCall` walking through an attributed non-window wrapper (`Mark(Sql.Window.RowNumber(...))`, `[Sql.Expression]`) ignores `PreferClientCalculation`, which would build in SQL a wrapper that master computes on the client.

**Failed because:** master also evaluates that wrapper in SQL with the option on, with no filter and with a filter (`Select`/`Where`/`Select`). The PR head returns the same values. Measured on SQLite.MS, with a wrapper whose SQL and .NET bodies disagree.

**Don't re-attempt:** raising the walk's handling of an attributed wrapper around a window call as a `PreferClientCalculation` regression. Master pulls no such wrapper to the client.

## SQL-PROVIDER: an unchecked constant column of a row setter query past the LEFT JOIN fold guard

**Tried:** (#6642 round 1) reaching #6553's `SelectQuery { HasNoTables: false }` arm of `ProcessUpdateItemsWithRows`, which moves every column of a row setter query into the folded subquery, with a column that #6642's `AreMovedValuesNullWithoutMatch` skips (a constant, or a read of the target only), beside a LEFT JOIN first join with no match. The expected defect: the constant becomes NULL on the unmatched row.

**Failed because:** no shape reached the arm with such a column. `(from s in t where s.Id == r.d.Id select Sql.Row((int?)7, "fallback")).Single()` beside a `r.next.Field1` setter is flattened to the FROM-less row `(7, 'fallback')` and keeps it on the unmatched row. A row query that also reads the LEFT-joined table (`Sql.Row(r.next.Field2, "fallback")`, correlated or not) fails with `Cannot find target table for UPDATE statement` before the fold, on master too. Measured on Oracle 11, Firebird 5 and DB2 at `9473af85a`.

**Don't re-attempt:** these shapes as a guard gap. A witness needs a row setter query that keeps its own FROM through optimization and reads no source but the first join and constants. (#6642, 2026-12-16.)

## SQL-PROVIDER: moving the Informix alias keywords into `_reservedWords`

**Tried:** (#6652 review) treating the 179 words of `Resources/ReservedWordsInformix.txt` like the other providers' lists: load them into `_reservedWords[Informix]` instead of the separate table-alias set, on the suspicion that they are reserved for every kind of name.

**Failed because:** the words are rejected only as a table or derived-table alias. Measured on Informix 14 with the DB2 client, about 1,170 words, each unquoted and quoted: none of the 179 fails as a CTE name, CTE column, column alias, table name, qualified column, `INSERT` / `SET` / DDL column, or procedure, owner, database or server name. Seven also fail as a column read without a qualifier (`datetime`, `gethint`, `connect_by_root`, `encrypt_aes`, `encrypt_tdes`, `decrypt_binary`, `decrypt_char`), a form linq2db writes only for a bare-name SQL anchor. `_reservedWords` also quotes column and table names, and Informix stores an unquoted name in lower case: `t."Name"` fails with -217 on a column created as `Name`, and `"Document"` with -206 on a table created as `Document`.

**Don't re-attempt:** quoting column or table names from that list. Keep `ReservedWords.IsReservedTableAlias`, used for `NameToQueryTableAlias` only. The generic words (`Date`, `Level`, …) already have this trap, so don't cite them as a precedent. (#6652, 2026-12-19.)

## SQL-AST: recognizing in `NullabilityContext` that a selected condition is never NULL

**Tried:** (#6749) a rule, `IsSelectedAsKnown`, that treats a column over a selected comparison (`V == 3`) as not nullable, so that `P OR NOT P` / `P AND NOT P` over it still folds in `CompareNulls.LikeSql`. The reason: `SqlExpressionConvertVisitor.WrapBooleanExpression` selects it as `CASE WHEN V = 3 THEN TRUE ELSE FALSE END`.

**Failed because:** `WrapBooleanExpression` decides that from provider flags the context can't see, so the rule was a second copy of the decision, with its own exceptions for `NOT` and for a column read from another condition. A wrong answer folds a pair that has to stay and returns rows with a NULL. A right one only makes the SQL shorter: without the rule the pair is dropped when the SQL is rendered, with the same rows, and the subquery with the unused `CASE` column stays (measured on SQLite).

**Don't re-attempt:** predicting the wrap from `NullabilityContext`. To get the shorter SQL back, the pass that wraps the condition has to record its decision, or the fold has to run after it. (#6749, `bd90086c3`, 2026-12-26.)

## EXPR-TRANS: predicting from the LINQ expression whether later operators drop an outer join's default row

**Tried:** (#6924) for a `SelectMany` collection where operators after `DefaultIfEmpty()` hide the outer join: walking the expression tree of the later filters and join keys to decide that they always reject the missing row, so that the query can keep master's `INNER JOIN` instead of being refused on a database without `APPLY` / `LATERAL`.

**Failed because:** the tree doesn't show what the SQL does with a row of NULLs. Three critic rounds in a row each found another form that the rule accepted and that lost rows: an enum value mapped to NULL, a schema converter to `DataParameter` that writes NULL, a NULL constant as the inner join key, a nullable value read through `.Value`, an aggregate of an empty sequence, a user conversion. Each fix added cases, and the next round found new ones.

**Don't re-attempt:** the prediction with more cases. #6924 builds the collection a second time with the default row kept, and `OuterJoinDefaultRow` reads the built SQL. Relaxing `SelectQueryOptimizerVisitor.IsStrictCondition` instead was rejected, because every left join of the product uses it. (#6924, `fc3ed75e4`, 2026-12-30.)
