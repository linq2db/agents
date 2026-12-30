# Architecture

## Core Query Pipeline

The main flow for translating LINQ to SQL:

1. **LINQ Expressions** (`Source/LinqToDB/Linq/`) — Entry point. LINQ method calls are captured as expression trees. `Translation/` contains the member translator interfaces (`IMemberTranslator`, `ISqlExpressionTranslator`) that convert .NET method calls to SQL expressions.

2. **SQL AST** (`Source/LinqToDB/SqlQuery/`, `Source/LinqToDB/Internal/SqlQuery`) — Internal SQL representation. Contains `SqlDataType`, `SqlObjectName`, window/frame definitions, and the precedence system for SQL operator ordering.

3. **SQL Generation** (`Source/LinqToDB/Sql/`) — `Sql.ExpressionAttribute` and `Sql.FunctionAttribute` map C# methods to SQL expressions. Provider-specific overloads allow different SQL per database.

4. **Data Providers** (`Source/LinqToDB/DataProvider/`, `Source/LinqToDB/Internal/DataProvider`) — One subfolder per database (Access, ClickHouse, DB2, DuckDB, Firebird, Informix, MySql, Oracle, PostgreSQL, SQLite, SapHana, SqlCe, SqlServer, Sybase, Ydb). Each implements `IDataProvider` with dialect-specific SQL generation, type mapping, and bulk copy.

5. **Data Access** (`Source/LinqToDB/Data/`) — `DataConnection` (holds connection open until dispose), `BulkCopy*` classes, `CommandInfo`, retry policies. `DataContext` (opens/closes per query) lives one level up at `Source/LinqToDB/DataContext.cs`, not under `Data/`.

### Async DML extension methods build the *sync* expression

The async DML extensions (`UpdateAsync` / `InsertAsync` / `DeleteAsync` / … in `Source/LinqToDB/LinqExtensions/`) build their expression tree from the **synchronous** method infos — e.g. `UpdateAsync(predicate, setter)` (`LinqExtensions.Update.cs`) emits `Methods.LinqToDB.Update.UpdatePredicateSetter` (the sync info) and then calls `currentSource.ExecuteAsync<int>(expr, token)`. Async-ness is a property of the *execution*, not of the expression node. The `*Async` method infos (`UpdateSetterAsync` / `UpdatePredicateSetterAsync`, `Methods.cs`) are defined and exported in `PublicAPI.Shipped.txt` but are **not** used to build any expression. Consequence: a query-expression interceptor or translator that matches the sync `Update`/`Insert`/`Delete` infos already covers the async overloads — there is no separate async expression shape to handle. (This was a real reviewer trap on PR #5627: a finding claimed the async F# record-copy update path was unhandled, reasoning from the existence of the `*Async` infos without checking the call site.)

### Two convert passes — statement-scoped visitor state doesn't survive to build time

`SqlExpressionConvertVisitor` runs **twice**: once over the whole statement in `OptimizationContext.OptimizeAndConvertAll` (`visitQueries: true`, so it descends into every subquery), and again **per select-clause at SQL-build time** via `BasicSqlBuilder.BuildColumns` → `ConvertElement` (`OptimizeAndConvert`, `visitQueries: false`) — which converts each `SelectQuery.Select` in isolation, with no enclosing-statement context. Consequence: a provider convert visitor that keys behavior off statement context — e.g. an override of `VisitSqlInsertStatement` / `VisitSqlMergeStatement` that sets a flag read by `WrapColumnExpression` — reaches MERGE sources and `INSERT … SELECT` (converted in the full-statement pass) but **not** a scalar subquery embedded in an `INSERT … VALUES` / a setter, which is (re)converted standalone at build time. Don't assume statement-visit state is available when a column expression is converted. (Surfaced on the Firebird 6 `UUID_TO_CHAR` read-wrap: a modification-statement guard fixed MERGE/INSERT-SELECT Guid writes but couldn't reach the INSERT-setter subquery.)

### A provider's convert-visitor hooks see converted children

`SqlExpressionConvertVisitor` visits children before the parent. So when a provider's `ConvertConcat` / `ConvertSqlFunction` runs, each operand is already lowered: a `SqlCoalesceExpression` has become `SqlFunction("Coalesce", …)` typed from its first operand (`ConvertCoalesce`), and a function's declared type is whatever translation copied. A match on the pre-lowering node there is dead code. (#6186 `d0da5bb76`: the concat widening's `SqlCoalesceExpression` arm never saw a user `??`.)

### A throwaway `TryBuildSequence` still writes builder-wide state

A probe build given its own `new SelectQuery()` keeps query-scoped state out of the real query, but not what lives on the `ExpressionBuilder`: `TagQueryBuilder` appends to `builder.Tag`, the query-hint scope of `QueryExtensionBuilder` appends to `builder.SqlQueryExtensions`, and `ExpressionBuilder` copies both into the final statement without dedup. Building a sequence only to inspect it (its `MappingSchema`, its element type) therefore repeats every tag and query hint upstream of it. Reuse the probe's context instead of building twice — subject to the sub-query rule and the `EagerContext` wrapper below. (#5708: a single-column `Unpivot` after `TagQuery` emitted the tag twice.)

### A cache the build visitor writes is add-only, and a build can re-enter itself

`ExpressionBuildVisitor`'s caches are `SnapshotDictionary` instances joined to `CacheSnapshot` (take / commit / rollback for speculative builds), and `SnapshotDictionary` refuses an update: its indexer throws `NotSupportedException: Update operation is not supported` when the key exists. A build can re-enter the computation it is caching — a recursive CTE probes the same operand inside that operand's own probe — so the inner call stores first. Write add-if-absent, and return the stored value rather than the freshly computed one, so every caller sees one answer. A new cache joins `CacheSnapshot` and starts empty in `Clone`. (#6279: the descriptor-probe cache failed `RecursiveCteCarriesADurationThroughEveryLevel` on its first version.)

### Reusing a built context through `ContextRefExpression` is safe only outside sub-query position

`ContextRefBuilder` returns the referenced context as-is only when `buildInfo.CreateSubQuery` is clear. When it is set — `Any`/`All`, the collection side of `SelectMany`, a query nested in a predicate or projection — it re-resolves through `context.GetContext(…)`, and a `SelectContext` answers that by trying to build its projection body as a sequence, which no builder accepts: a `.Select(...)`-projected source fails with *"could not be converted to SQL"*. `CreateSubQuery` is copied into every derived `BuildInfo`, so a builder that splices an already-built context into a lowered expression must either splice only when the flag is clear (`UnpivotBuilder`) or pass `CreateSubQuery = false` itself (`GroupByBuilder`, `AggregateExecuteBuilder`). (#5708, f550159e9 — caught by the plan critic, not by any test the branch had.)

### A built context reused as a sequence must be wrapped in `EagerContext`

Building a sequence from `new ContextRefExpression(typeof(IQueryable<T>), ctx)` goes through `TryBuildSequence` → `ExpandToRoot` → `BuildSubqueryExpression`, which asks the context for its root. A `SubQueryContext` answers with the context beneath it. That is what `Where`, `OrderBy…Take`, `Skip` and `Distinct` leave on top of a source, so the reference lands on the bare table, and the source's operators silently vanish from that use. Wrap the context in `EagerContext`, as `EagerLoadUnion` does: its `MakeExpression` returns the path unchanged for root and sub-query flags. A `new SubQueryContext(ctx)` wrapper does not help, because it expands the same way. A test of the reuse needs a shaped source (a `Where`, a page) ahead of it, since a bare table passes either way. (#5708 review round 9, MAJ001: a root `Unpivot`'s first `UNION ALL` branch dropped the source's `Where` / `Take`. It was found by an external review; no test in the branch had a shaped source.)

### A table keeps the first alias it is given; a chain built in pieces changes it

`TableContext.SetAlias` keeps the first alias it receives, and `SubQueryContext.SetAlias` also names its wrapper's first FROM source. Built as one chain, the outermost lambda's parameter ends up naming the table in the SQL. Built in pieces — one part built apart, the calls above it built over an `EagerContext`, which ignores `SetAlias` — the table takes the alias of the piece built first: an association's generated `a_<Member>` (`AssociationHelper` names the expansion's parameter with `GenerateAlias()`) or an inner `Select(c => …)`. Forwarding `SetAlias` from `EagerContext`, or overwriting the FROM alias of its query, does not change the rendered alias (measured). What works is giving the first-built piece's lambda parameter the outer lambda's name. (#6615: the keyed `IN` path built its key filter apart and renamed the child table in 518 baselines.)

### Under Extract, a call wrapped in an operator crosses a subquery boundary untranslated

`BuildExtractExpression` hands each member's defining expression up through every `SubQueryContext` and lifts only what is already SQL. It runs for `SelectMany`, `UPDATE`, merge, set operations, and the input of **every** `Select` (`SelectBuilder.cs:39`, result discarded), so code acting at that boundary also runs for plain `Where(…).Select(…)` chains with no join. `ExpressionBuildVisitor` translates unary, binary and conditional nodes only under SQL / Expression flags, so under Extract a window call wrapped in `(int)`, `+ 1`, `== n`, a conditional or a client method arrives inside the wrapper node, not as the call.

Code acting at that boundary must find the window and aggregate **calls** by kind (`Sql.Window`, or a mapped function marked `IsWindowFunction` / `IsAggregate`) and translate each call node, leaving its wrapper as it is. Do not translate a whole member to see what comes out: a discarded `BuildSqlExpression` result stays in the build visitor's translation cache, and the final projection then reads a client call (`enum.ToString()`, `Math.Round`) as SQL. A recogniser that walks a call's receiver chain (`call.Object ?? Arguments[0]`) follows only attributed links, as in a `Sql.Ext` chain, and stops at a call with no mapping attribute: otherwise a client method called directly on the window call (`Sql.Window.FirstValue(…).ToString()`, `Math.Round(<window call>, 2)`) is accepted and translated whole.

A probe needs one member per wrapper shape, including a client method called directly on a window call; a bare call as the control; and a `ToString()` member with no window function. Read each of them behind a `Where` and a second `Select`, not only through a join. The same shapes, crossed with each Extract consumer (`SelectMany` with and without a result selector, a `Select` after a `Where`, `UPDATE`), are the test list.

(#6577 MAJ001: a cast, `+ 100` and `== 1` returned `ROW_NUMBER = 1` on DuckDB. Its fix, gating on "any call in the value", was BLK001: `Active` became `1` in queries with no window function. #6512 MAJ001: its receiver walk accepted `FirstValue(…).ToString()`, which came back in the server's date format in a `Select → Where → Select` with no join.)

### A `BuildSequenceResult.Error` is recoverable inside a projection

A builder that returns `BuildSequenceResult.Error` fails the query only at the top level, where `ExpressionBuilder.BuildSequence` throws it. Inside a projection the same result is a fallback signal. A correlated subquery with a scalar terminal (`FirstOrDefault`) is retried as eager loading, a preamble query plus client-side evaluation, and one with an aggregate terminal (`Count`) goes to the client `AggregateExecute` path (#5787). Neither fallback reports the error, and the client-side evaluation can be wrong when the rejected part was what made the SQL right. A builder that enforces a contract ("requires an ordering") must therefore throw — but only for an input whose fallback would lose information it carried (an ordering that existed and was dropped). Where the fallback loses nothing (no ordering ever, so every row is valid), keep the recoverable `Error`: master and released versions answer through that fallback, and throwing there is a regression (#6197 round 3 MAJ003). To throw: `throw SqlErrorExpression.CreateException(expr, details)` raises the message `BuildSequence` would have built ("could not be converted to SQL … Additional details: '…'"). A bare `new LinqToDBException(details)` drops that prefix, so every existing `[ThrowsCannotBeConverted]` / `ErrorMessage = "could not be converted"` gate stops matching. (#6197 MAJ002: `DistinctByBuilder`'s missing-ordering `Error` let a correlated `…GroupBy…DistinctBy…FirstOrDefault()` eager-load an unordered `SELECT DISTINCT` and return `0` for LINQ `2` on SQL Server.)

### Values a builder reads after the cache key

The query cache key is taken from the exposed tree before any builder runs. A non-scalar constant in it (a closure object) is kept only as a placeholder, so two trees that differ only in a captured value compare equal. A builder that evaluates such a value, or an extension method that runs over a stand-in queryable, bakes the first execution's value into a query the next execution will hit. Three mechanisms keep the value in the key, with different limits:

- **`ParametersContext.MarkAsValue`**, as `ExpressionBuilder.RegisterExtensionAccessors` uses it. It registers an expression for by-value comparison, re-evaluated on every lookup. Mark the **whole evaluable argument**, not its closure leaves: a call result (`GetYears()`) has no closure leaf, and a captured `this` passes on `ReferenceEquals`. Skip what becomes a SQL parameter (`IsTranslatedToSql`), or every new parameter value is a rebuild. `CompareValues` short-circuits on `ReferenceEquals`, so a list mutated in place compares equal to itself.
  - **An array of selectors** (`params Expression<…>[]`) goes through `ExpressionBuilder.TryGetArrayItems`, which evaluates a captured array, a compiled-query argument or a selector read from a variable, and registers it with `MarkAsValue` under `LambdaArrayKey`. That key exposes each lambda and compares it structurally, because `LambdaExpression` itself compares by reference. Don't cast the argument to `NewArrayExpression`: it works only for an array written inline. (#6564)
- **`[SqlQueryDependent]`** on a parameter. Expose folds the argument to a constant and the comparer evaluates both sides. `PrepareForCache` also folds a `NewArrayInit` of quoted lambdas into constants of `LambdaExpression`, which compare by reference, so every execution misses. #6003 uses it for `FromSql`'s `FormattableString`.
  - **An argument that may read the row breaks the second execution.** `PrepareForCache` leaves a non-evaluable argument as written, but the query-cache compare (`EqualsToVisitor` → `ExpressionsEqual`, whose base evaluates both sides) still compiles it, with the lambda's parameter unbound: the first execution builds, every later one throws "variable '…' referenced from scope '', but it is not defined". Mark such a parameter with `SqlQueryDependentValueAttribute`, which compares a parameter-reading argument structurally, and pin it with a test that runs the query twice. (#5708 round 4, `PivotCells.Get<T>(r.Key == … ? … : …)`.)
- **Accept literals only**, as `ExposeExpressionVisitor.ExpandOverSource` does: a quote or a `ConstantExpression`, anything else declined.

**A compiled query has its own key, and it sees less.** `CompiledTable<T>` exposes once per `DependentArgumentValues` key, and `CompiledQuery.CollectDependentArgumentIndexes` puts only compiled-query **argument slots** (`ps[i]`) into it. Whatever expose evaluates from the compiled lambda's **closure** is frozen for the compiled query's lifetime: a captured raw-SQL format, a captured `FormattableString`, a captured `object[]` (#6045). Values registered for comparison are the exception: since #6444 `Query<T>.TryReuse` runs the `MarkAsValue` comparisons and the `[SqlQueryDependent]` checks on every compiled reuse, and a mismatch builds another query under the same key (up to four are kept). A value read on every call through the build-time type also needs the key to carry its runtime type, or a changed type throws `InvalidCastException` on the reused build. And a rule added at one leaf of a key comparer (`DependentArgumentValues.ValuesEqual`) has to hold on every branch that returns before that leaf — a `FormattableString` or collection branch skipped the type check (#6003 round 5).

(#5708, A-16; #6003 round 5.)

### `OrderBy` keys arrive unwrapped

`OrderByBuilder` builds the key from `SequenceHelper.PrepareBody(lambda, sequence).Unwrap()`, which strips the key's conversions. A rewrite keyed on `Convert(x, T)` in `ExpressionBuildVisitor.VisitUnary` therefore never sees an ordering key: `OrderBy(r => (decimal?)r.Cells["Y2000"])` reaches the visitor as the bare `object`-typed indexer call, and needs its own arm in `VisitMethodCall`. (#5708, `48de1d7cf`.)

### The body of an `object` lambda can have another type

For `Expression<Func<object>>`, the C# compiler adds no conversion around a string: the body of `() => "8"` has type `string`, and so does the body of `x => x.Name`. `() => 5L` and `() => (object)"8"` get a `Convert` to `object`. Code that recognises a boxed value by `Type == typeof(object)` misses the string. (#6268: `.Set(x => Sql.Property<object>(x, "Usd"), () => "8")` throws, while the same value passed as `(object)"8"` is converted.)

### A join's context carries the first source's mapping schema

A table handle keeps the mapping schema it was created under, so two sources of one query can have different schemas. The context built for a join, or for a `SelectMany` with a result selector, takes the schema of its first source. A builder that needs the schema of one table therefore asks that table's context (`SequenceHelper.GetTableOrCteContext`, or the statement's target context) and not the sequence. `sequence.MappingSchema` looks right and is right until the table is the second source.

(#6145: the output rows of insert and delete and the labels of an unpivot were built with the source query's schema.)

### A computed expression's `DataType` comes from the schema, not from its operands

`SqlBinaryExpression`, aggregates and most functions are built with a CLR type only (`ExpressionBuildVisitor` → `SqlBinaryExpression(Type systemType, …)`; `QueryHelper.GetDbDataTypeImpl` returns `new DbDataType(systemType)` for them). The overloads a provider visitor or translator actually calls, `QueryHelper.GetDbDataType(expr, MappingSchema)` and `ISqlExpressionFactory.GetDbDataType`, then fill an undefined `DataType` from the mapping schema's default for that CLR type. So `x + x` and `SUM(x)` over a `[Column(DataType = DataType.Double)] decimal` arrive typed `Decimal`, and a predicate keyed on storage `DataType` cannot see that the operands are Doubles; their `Precision`/`Scale` are null too (an inferred type). A storage-keyed gate is reliable for columns and literals only. Decide what a computed value over non-default storage does, and give it a test or a recorded limit. (#5943 A-9, U-32: the YDB Decimal-storage gate fixed Double-stored columns, and computed values over them still take the Decimal path and fail loudly.)

### In a projection a member translator can receive a column as `SqlColumn`, not `SqlField`

When the source is wrapped in a subquery context, the translated argument of a member call in a projection is a `SqlColumn` whose `Expression` is the `SqlField` (each further subquery adds a layer). A check for `SqlField` alone never matches there, and nothing fails: the translator just takes its default path. Look through `SqlColumn.Expression`, except when the column's `Parent` has set operators: its type then depends on every branch (`DECIMAL` with `DOUBLE` gives a double). (#6722: the first MySQL check for a cast over a `decimal` column accepted only `SqlField` and changed no SQL.)

### One predicate instance can sit in two slots

`BasicSqlOptimizer.CorrectSetters` points an UPDATE / InsertOrUpdate SET item at its query column's expression **instance**. So the SET value and a column of the statement's inner `SelectQuery` hold the same `SqlSearchCondition`. A reduce in Modify mode (the prepare pass; the render pass is Transform and replays through the transformation map instead) rewrites a search condition's predicate list in place. Whichever holder the convert visits first therefore changes what the second one sees. Don't assume the slot visiting a predicate owns it: a rewrite that must not leak to another holder works on a copy. Keep fields, columns, table sources and subqueries shared in that copy. (#6201: the select column's fold reduced the shared `IsTrue` first, and the SET slot then folded an already-reduced comparison, giving Firebird 2.5 `<> '0'` instead of `= '1'`.)

### A selected comparison is a known value, a selected `!=` or conditional is not

`SqlExpressionConvertVisitor.WrapBooleanExpression` renders a selected condition that can be UNKNOWN as `CASE WHEN A = 3 THEN 1 ELSE 0 END`, or with `TRUE` / `FALSE` where the provider has a boolean type. So the column is false, not NULL, for a NULL `A`, and `G || !G` over `Select(x => new { G = x.A == 3 })` rightly returns every row, also in `CompareNulls.LikeSql`. A selected `x.A != 3`, and a conditional such as `x.Id == 1 ? x.A == 3 : x.A == 5`, keep their form, so on SQLite and PostgreSQL that column is NULL. The predicate decides it, not the null mode alone: read the SQL of the select before writing expected rows for a filter over a selected condition. When the column is read inside another selected condition, it is inlined there and never wrapped. (#6749: two tests expected NULL semantics from a selected `==`, and a rule built on "a selected comparison is known" folded nine negated shapes wrongly until it skipped the inlined case.)

### `NOT` reduces its operand before it inverts it

`SqlSearchCondition.CanInvert` is false whenever a member is not itself a search condition. So the optimizer's `VisitNotPredicate` usually takes its second path: it visits the inner predicate (in the convert visitor, that reduces it) and only then tries `Invert`. The order shows up in the SQL. `NOT (x IS TRUE)` inverted first is `x IS FALSE`, which reduces to `x = TrueValue`. Reduced first, it is `NOT (x = FalseValue)`, and that inverts to `x <> FalseValue`. The `x != false` flip that would rescue it matches only a `SqlValue` of type `bool`, not a provider's mapped boolean constant (Firebird 2.5's char `'0'`). On master the reduce ran at render time, so it was invert-first. (#6201: `NOT` became a deferral slot that inverts first.)

### An UPDATE `SET` subquery's APPLY survives to `JoinMoveSubQueryUp` only on Oracle

A `Set(col, x => (… DefaultIfEmpty() …).Single())` value is built as an OUTER APPLY on the update target. `OptimizeJoins` runs before `OptimizeJoinSubQueries`, and its `MoveSingleOuterJoinToSubQuery` folds that apply into the `SET` subquery unless the validator rejects the result. `SqlQueryValidatorVisitor` (`:220`) rejects a parent reference in a join `ON` when `IsSubqueryWithParentReferenceInJoinConditionSupported = false`, which only Oracle and MySQL set. MySQL still never reaches the apply path, because it writes a multi-table `UPDATE x LEFT JOIN … SET x.c = CASE … END`. So Oracle alone leaves the apply intact for `JoinMoveSubQueryUp`. On master, that pass lifted the apply and dropped the `DefaultIfEmpty` fallback, writing `NULL` to unmatched rows. The flag is conservative for Oracle 12+, which accepts the kept `LEFT JOIN … ON canChange.Id = x.Id + 1` inside the `SET` subquery, and correct for Oracle 11, which rejects it with `ORA-00904`. (#6229 fixes Oracle 12+, measured on Oracle 11/12, MySQL 5.7/8, MariaDB 11; #6241 tracks Oracle 11.)

### A remote request's statement is finalized on the client, not the server

`BasicSqlOptimizer.Finalize` — and with it `OptimizeQueries` and the pooled `SelectQueryOptimizerVisitor` — runs during LINQ translation (`ExpressionBuilder.cs:311`, `QueryRunner.cs:283`), so a remote client sends a statement that is already finalized. The server's command path (`DataConnection.QueryRunner.GetCommand` behind `LinqService`) runs the convert pass, the expression optimizer and the SQL builder, but calls `Finalize` only for the synthetic scenario steps of some DML statements (`ScenarioCommandRenderer.FinalizeScenarioSteps`, `:182`). Consequence: server-side behaviour of a remote `SELECT` — what it costs, what a mid-walk exception leaves in a pooled visitor — cannot involve `SelectQueryOptimizerVisitor`; a test of that visitor's behaviour drives a local query.

### A connection factory is one configuration

`UseConnectionFactory` gives linq2db a delegate, not a database: the options' configuration identity — and with it the query cache and prepared SQL — includes the delegate itself (`ConnectionOptions.ConfigurationID`, `.Add(ConnectionFactory)`), and provider-version `AutoDetect` on a factory-only route throws "Connection string is not provided" (`ProviderDetectorBase.DetectServerVersion`). So a factory that hands out connections to several databases (multi-tenant) works only when they agree on everything that shapes generated SQL — provider, version, mapping, and any per-database fact a detector caches. A per-tenant difference is not seen; the remedy is one options instance per tenant, or an explicit option for the fact (an explicit version, `IdentifierEncoding`). (Settled on #5772 SUG003: the charset detector pins a factory to its first connection's charsets, the same model.)

## Other Key Directories

- `Source/LinqToDB/Mapping/` — Attribute-based and fluent mapping configuration (`[Table]`, `[Column]`, `FluentMappingBuilder`)
- `Source/LinqToDB/Metadata/` — Metadata readers for mapping discovery
- `Source/LinqToDB/Interceptors/` — Extension points for connection/command lifecycle
- `Source/LinqToDB/Remote/` — Remote context for client/server scenarios
- `Source/LinqToDB/SchemaProvider/` — Database schema introspection
- `Source/LinqToDB/Concurrency/` — Optimistic concurrency support
- `Source/LinqToDB/LinqExtensions/` — Extension methods for LINQ operations (joins, merge, CTE, etc.)
- `Source/Shared/` — Polyfills for missing runtime APIs across TFMs (auto-included by all projects)
- `Source/CodeGenerators/` — Internal Roslyn source generators

## Companion Projects

- `Source/LinqToDB.EntityFrameworkCore/` — EF Core integration
- `Source/LinqToDB.Extensions/` — DI and logging extensions
- `Source/LinqToDB.FSharp/` — F# support
- `Source/LinqToDB.Analyzers/` and `Source/LinqToDB.Analyzers.CodeFixes/` — shipping Roslyn analyzer package (e.g. LINQ2DB1001, legacy `Sql.Ext` window API → `Sql.Window`)
- `Source/LinqToDB.Tools/` — developer tooling (query metrics, mapping validation)
- `Source/LinqToDB.Compat/` — compatibility shims
- `Source/LinqToDB.LINQPad/` — LINQPad driver
  - **The driver runs in three processes, and only two see per-connection packages.** `ShowConnectionDialog` (its Test button included) runs in LINQPad's own UI process, which sees only the driver package's static dependencies; `GetSchema*` and `TestConnectionCore` run in the driver process and queries in the query process, and both see what `OverrideDriverDependencies` provisions — which LINQPad fetches only after the dialog is saved. So a dialog-time connection probe calls the static `DataContextDriver.TestConnection(cxInfo)` and overrides `protected TestConnectionCore` (.NET reference only, not net46), and a failure in the UI process (`GetAssembliesToAdd` after a mid-dialog `cxInfo` save) is logged, never modal. (#5786; the authoritative contract is `DataContextDrivers8.docx`, linked from linqpad.net/extensibility.aspx; review side: [`review-rubric/rubric-packaging.md`](review-rubric/rubric-packaging.md) rule 17.)
- `Source/LinqToDB.Templates/` — T4 templates
  - **A provider whose ADO.NET driver has no .NET Framework TFM gets no T4 NuGet package.** The `NuGet/<Provider>/` packages run in Visual Studio's .NET Framework T4 host, so YDB (`Ydb.Sdk`) and DuckDB (`DuckDB.NET`) ship CLI scaffolding and the LINQPad driver only — no `NuGet/<Provider>` folder and no `Tests/Tests.T4.Nugets` entry — and a new provider follows the same rule.
- `Source/LinqToDB.CLI/` and `Source/LinqToDB.Scaffold/` — Database scaffolding CLI tool
- `Source/LinqToDB.Remote.*` — Remote context implementations (gRPC, SignalR, HttpClient, WCF)
