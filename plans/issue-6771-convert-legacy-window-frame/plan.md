# Work plan: issue-6771-convert-legacy-window-frame — Convert framed legacy window chains to Sql.Window

**Tier:** L  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** issue/6771-convert-legacy-window-frame
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Base: `origin/master` b33ea1ec86 (prototype measured on 71cab9a256). Issue: [#6771](https://github.com/linq2db/linq2db/issues/6771), regression of [#5468](https://github.com/linq2db/linq2db/pull/5468) (6.4.0). Tier L: `Source/LinqToDB/**/Translation/**`. User decision (2026-12-25): the tree is transformed fully to the new form, so the converter is fixed and the removed `[Sql.Extension]` frame attributes are not restored.

## P1 Problem

A `Sql.Ext` window chain with a frame renders an empty column when `LegacyMemberConverterBase.TryConvertAnalyticFunction` does not convert it. `Sql.Ext.Max(r.D).Over().OrderBy(r.Id).Rows.Between.UnboundedPreceding.And.CurrentRow.ToValue()` over a `DateTime` gives `SELECT FROM [Row] [r] ORDER BY [r].[Id]` and a syntax error on master and in 6.6.0; 6.3.0 gives `MAX([r].[D]) OVER(ORDER BY [r].[Id] ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)` (measured with the NuGet packages).

Mechanism: the converter returns null, the chain goes to the old extension pipeline, and `ExtensionAttribute.BuildFunctionsChain` stops at `Rows` / `Range`, whose attributes #5468 removed, so only the empty `ToValue()` extension is rendered.

Two sets of chains with a frame are not converted (measured by calling the converter for every `Sql.Ext` function over 25 types): `Sum` / `Average` / `Min` / `Max` over a type for which `Sql.Window` has no overload (dates, `string`, `char`, `bool`, `Guid`, enums, unsigned integers, `sbyte`; for `Sum` also `short` and `byte`), and user-defined `[Sql.Extension]` functions.

Related symptom, same cause (measured on SQLite): without a frame the old pipeline renders the first set, but marks the column as an aggregate, and the query loses its own `ORDER BY`: `table.OrderBy(r => r.Id).Select(r => Sql.Ext.Max(r.DN).Over().PartitionBy(r.B).ToValue())` has no `ORDER BY` on master and returns rows in another order. `Sql.Ext.Max` over `int` keeps it. With paging the result is wrong: `OrderByDescending(r => r.Id).Select(r => Sql.Ext.Max(r.S).Over().OrderBy(r.Id).ToValue()).Take(2)` returns `s1,s2` on master and `s3,s2` after the conversion. A comparison with a parameter also ignores the column's `ValueConverter` and finds nothing.

## P2 Success criteria

- SC-1 `Sum` / `Min` / `Max` over types without a `Sql.Window` overload return the right values for ROWS frames: both-boundary form, short form, value offsets before and after, an empty frame over a non-nullable type, with and without PARTITION BY.  → TO-1
- SC-2 `Min` / `Max` over such types return the right values for RANGE frames with peers.  → TO-2
- SC-3 A user-defined function with a frame returns the right values when its SQL is `NAME(arguments)`: a template with one parameter, with an expression inside, without arguments, flagged `IsAggregate`, or a `SqlFunction` returned by its builder.  → TO-3
- SC-4 A user-defined function whose SQL is not `NAME(arguments)` fails with `Error_WindowFunction_CustomFunction` when it has a frame, instead of rendering an empty column.  → TO-4
- SC-5 The first set without a frame keeps the query's `ORDER BY` and its values.  → TO-5
- SC-6 `Average` over a type without an overload returns the right values with a frame.  → TO-6
- SC-7 Chains that are converted on master, and user-defined functions without a frame, keep their SQL.  → TO-7

## P3 Constraints & anti-goals (M/L)

- The frame attributes in `AnalyticFunctions.cs` stay removed (user decision).
- No new public `Sql.Window` overload; #6623 adds generic `Min` / `Max` on its own. This branch does not depend on it and does not change `FindConcreteOverload`.
- No change to `SqlExtendedFunction` or `BasicSqlBuilder`.
- A user-defined function without a frame stays on the old pipeline: it works there and its template can have any form. KEEP over the first set stays there too; it has no frame.

## P4 Unknowns (M/L)

- U-1 Does `ITranslationContext.Translate` accept the bare user-defined call, whose type is an interface (`IAnalyticFunction<T>`), without `ToValue()`? — resolved-by probe (measured on SQLite with a prototype): yes, it returns a placeholder over `SqlExpression` with the function's template; `MySum(r.Id, 5)` returning `IAnalyticFunction<int>` rendered `MAX(([r].[Id] + 5)) OVER (PARTITION BY … ROWS BETWEEN …)` with values 8,7,8.
- U-7 Do column-level converters and types survive? — resolved-by probe (measured, 21 unframed shapes, master vs prototype): `ValueConverter` on bool, a struct and `DateTime`, `DataType` on string, `DateTime` and `TimeSpan`, read and compared with a parameter. Values are equal or better: the struct column threw on master and is read now; comparisons with converted columns found nothing on master and find the rows now; the parameter takes the column's type (`s:NVarChar` → `s:VarChar`).
- U-8 What does an empty frame return over a non-nullable type? — resolved-by probe (measured): `Rows.Between.ValuePreceding(2).And.ValuePreceding(1)` gives `default` for the first row over `short`, `DateTime` and a user-defined function, the same as 6.3.0 and as `Max(int)` on master.
- U-9 Does a user-defined function keep the values of 6.3.0? — resolved-by probe (measured, 15 shapes, 6.3.0 vs master vs prototype on SQLite): yes for a `SqlFunction` from a builder, a template with `{modifier?}`, a quoted name, `IsAggregate`, no arguments, `NTH_VALUE({expr}, {n})`, a NULL constant; where the row order differs, 6.3.0 had lost the query's ORDER BY.
- U-10 Does integer AVG truncate in TO-6? — resolved-by the chosen data: the values are multiples of ten and the frame holds one or two rows, so every average is an integer.
- U-2 Do the internal generic methods render the same function SQL as the old pipeline, without casts? — resolved-by probe (measured): `SUM([r].[Sh])`, `AVG([r].[U])`, `MAX([r].[E])` identical to master; only `OVER(` becomes `OVER (`, `ALL` is dropped (`MIN(ALL x)` → `MIN(x)`), and the outer `ORDER BY` is kept.
- U-3 Are enum values mapped to strings read back? — resolved-by probe (measured): `Max` over an enum with `[MapValue("a")]` returns `A,B,B` through both the built-in and a user-defined function.
- U-4 Can `Filter`, `ArrayAggregate` (PostgreSQL), ranking functions, `Lead` / `Lag` or KEEP carry a frame? — resolved-by scout (read `AnalyticFunctions.cs:145-224`): no, `IAnalyticFunctionWithoutWindow.Over()` returns `IOverMayHavePartitionAndOrder` and KEEP's `Over()` returns `IOverMayHavePartition`; neither has `Rows` / `Range`.
- U-5 Does a comparison over the converted value keep its meaning? — resolved-by probe (measured): `Sql.Ext.Max(r.D).Over().ToValue() == r.D` returns True,False,False before and after; SQL loses a redundant `CASE`.
- U-6 Is a user-defined function flagged `IsAggregate` safe as an argument (no implicit grouping)? — resolved-by probe (measured): the argument is rebuilt with `SqlFlags.IsPure` only; `MyAgg` with `IsAggregate = true` renders `MAX([r].[S]) OVER (… ROWS …)` and three rows come back.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — How Sum / Average / Min / Max reach the new pipeline

- **chosen:** internal generic methods `WindowFunctionHelpers.Sum/Average/Min/Max<T, TResult>`, registered to the existing `TranslateSum` / `TranslateAverage` / `TranslateMin` / `TranslateMax`; the converter calls them when the typed builder returned null, with and without a frame.
- **rejected:** restore the attributes — the user rejected it; it keeps the old pipeline and the lost `ORDER BY`. Wait for the public generic `Min` / `Max` of #6623 — does not cover `Sum` / `Average` and blocks a regression fix on another author's PR. Widen the argument to a type with an overload (`uint` → `long`) — adds a CAST to SQL that has none and does not cover dates and strings.
- **why this:** same SQL as before the regression, no public API, every provider's gates and overrides of these four translators apply.
- **failure mode of the choice:** two generic doors to the same translators once #6623 merges. #6623 folds `bool` into 1/0 inside `TranslateMin` / `TranslateMax`, so `Sql.Ext.Min/Max` over `bool` will get that fold as well.

### D-2 — How a user-defined function gets its window

- **chosen:** an internal `WindowFunctionHelpers.CustomFunction<T, TResult>(window, call, builder)`; its translator translates the call through its own attributes, splits the resulting `NAME(arguments)` template and passes the name and the arguments to the shared window translation.
- **rejected:** an unnamed `SqlExtendedFunction` whose only argument is the whole call — covers any template, but gives the node a second meaning that `BasicSqlBuilder` and every reader of `FunctionName` must know. An error for every user-defined function — leaves half of the issue broken. A hand-written `{0} OVER (…)` fragment — duplicates ORDER BY, NULLS and frame rendering and hides the clauses from the optimizer.
- **why this:** no change to the SQL AST or the builder; the real name keeps per-name provider rules working.
- **accepted set:** a `SqlFunction` returned by the builder, or a template that is one call: a name of letters, digits, `_ $ .` and quote characters, then parentheses that close at the end. A lone `{0}` argument is passed as it is, so its column describes the result; any other argument list travels as one fragment typed as the result.
- **failure mode of the choice:** a template with something after the closing parenthesis (`SUM(x) FILTER (WHERE …)`) or a quoted name with a space worked with a frame in 6.3.0 and now fails with an error that names the reason. Per-name rules (NULLS placement, SQL Server's required ORDER BY, the 2008 gate) apply to a user-defined function with a built-in name, which is what the server does as well.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/DataProvider/Translation/LegacyMemberConverterBase.cs:TryConvertAnalyticFunction` — recognise the user-defined function under a framed `Over()`; build the generic aggregate when the typed one returned null.
- E-2 `Source/LinqToDB/Internal/Expressions/WindowFunctionHelpers.cs` — internal server-side methods and `BuildGenericAggregate` / `BuildCustomFunction`.
- E-3 `Source/LinqToDB/Linq/Translation/WindowFunctionsMemberTranslator.cs` — register them; `TranslateCustomFunction`, `TrySplitFunctionCall`.
- E-4 `Source/LinqToDB/Internal/Common/ErrorHelper.cs:Error_WindowFunction_CustomFunction` — new constant.
- E-5 `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — the constant of E-4.
- E-6 `Tests/Linq/Linq/AnalyticTests.cs` — tests of P8 and five user-defined functions.
- E-7 `Tests/Linq/Linq/IntervalTranslationTests.ClickHouse.cs:ExtensionAnalyticFunctionOverASecondPrecisionColumnIsCoerced` — add a user-defined function without a frame, because `Sql.Ext.Max` no longer reaches the path the test is about.

## P7 Impact map (M/L)

- `Source/LinqToDB/Linq/Translation/WindowFunctionsMemberTranslator.cs:1380-1406` — no provider overrides `TranslateSum` / `TranslateAverage` / `TranslateMin` / `TranslateMax` (searched `override.*Translate(Sum|Average|Min|Max)(` in `Source/LinqToDB`); providers change flags only, which apply as for `int` — covered by E-3
- `Source/LinqToDB/Internal/DataProvider/Translation/LegacyMemberConverterBase.cs:539-550` — the list of functions allowed to have a frame: compared with every `IAggregateFunctionSelfContained<T>` member of `AnalyticFunctions.cs`, none is missing, so no built-in function with a frame reaches the old pipeline — covered by E-1
- `Source/LinqToDB/Internal/DataProvider/DataProviderBase.cs:511` — `CreateMemberConverter` has no override in the repository; LinqService sends the converter type by name and converts on the client, so the internal methods never cross the wire — out-of-scope
- `Source/LinqToDB.Analyzers.CodeFixes/LegacyWindowChainRewriter.cs` — the L2DB1001 fix rewrites source to public overloads and does not call the converter — out-of-scope
- `Source/LinqToDB/DataProvider/PostgreSQL/PostgreSQLExtensions.cs:45-50` — `ArrayAggregate` is declared outside `AnalyticFunctions`, so it is a user-defined function for the converter; it cannot have a frame (U-4) and stays on the old pipeline — out-of-scope
- `Source/LinqToDB/Internal/SqlQuery/QueryHelper.cs:636,915` — `GetColumnDescriptor` and `GetDbDataType` read through a MIN / MAX node to its argument's column; the first set now gets that, as `int` does on master (U-7) — covered by E-1
- `Tests/Linq/Linq/IntervalTranslationTests.ClickHouse.cs:387` — `Sql.Ext.Max(DateTime).Over().ToValue()` in date arithmetic, changes route; run on ClickHouse in TO-7 — covered by E-7
- `Tests/Linq/Linq/FullTextTests.SqlServer.cs:1892` — `Sql.Ext.Max(string).Over().PartitionBy(…)`, changes route; not executed (no Northwind database locally), the emitted SQL of the same query is equal to master's in the 2008 and 2022 dialects — covered by E-1
- `Tests/Linq/Linq/GroupByTests.cs:4408,4426` — `Sql.Ext.Sum(int)`, converted on master already — out-of-scope
- `Tests/Linq/Linq/AnalyticTests.cs` — baselines of existing tests with `Sql.Ext.Min/Max/Sum/Average` over types of the first set change `OVER(` to `OVER (` and may regain the outer `ORDER BY` — covered by E-1

## P8 Test obligations (M/L)

- TO-1 `LegacyAnalytic_RowsFrameOverTypeWithoutOverload`: `DateTime?`, `string` and `short` over six ROWS frames, one of them empty for the first row, against client-computed values; Firebird 3 refuses ROWS — providers: all with window functions — proof: red→green
- TO-2 `LegacyAnalytic_RangeFrameOverTypeWithoutOverload`: ORDER BY a repeated key, so a ROWS frame would give other values — providers: all with window functions and RANGE — proof: red→green
- TO-3 `LegacyAnalytic_FrameOverCustomFunction`: `CustomMax` (`IsAggregate = true`, has `ToValue()`), `CustomMaxFromBuilder` (a `SqlFunction`), `CustomCount` (no arguments), `CustomMaxOfSum` (`IAnalyticFunction<T>`, nested parentheses). Unexercised, measured in U-9 only: a quoted name (provider syntax) and `{modifier?}` (renders the same template) — providers: all with window functions — proof: red→green
- TO-4 `LegacyAnalytic_FrameOverCustomFunctionWithTrailingClause`: `MAX({expr}) FILTER (…)` with a frame throws `Error_WindowFunction_CustomFunction` — providers: all with window functions — proof: red→green
- TO-5 `LegacyAnalytic_TypeWithoutOverloadKeepsQueryOrder`: a query ordered by the key over `Sql.Ext.Max(t.Timestamp).Over().PartitionBy(…)`; the window has no ORDER BY, so `ORDER BY` in the SQL can only be the query's own — providers: all with window functions — proof: red→green
- TO-6 `Average<double>` over an unsigned value in TO-1's query, with averages that are integers (U-10) — providers: all with window functions — proof: red→green
- TO-7 the existing `AnalyticTests` and `WindowFunctionsTests`, with SQL compared before and after for the shapes of U-2, plus the two fixtures of P7 — providers: SQLite and DuckDB with a full baseline comparison; ClickHouse and SQL Server for the two fixtures — proof: characterization

## P9 Verification gates

- G-01: pass on 11 servers — new tests on master code: 0 of 20 (SQLite, DuckDB; empty select list). With the change: SQLite, DuckDB, PostgreSQL 16, SQL Server 2022, MySQL 8, MariaDB 11, Firebird 5, ClickHouse (three drivers), Oracle 23, DB2, Informix, YDB and the SQL Server 2008 dialect on a 2022 server, direct and LinqService. `IntervalTranslationTests` ran on the same servers. Unverified: Firebird 3 (no database file in the local container) and SAP HANA.
  - TO-1, TO-6: `LegacyAnalytic_RowsFrameOverTypeWithoutOverload`
  - TO-2: `LegacyAnalytic_RangeFrameOverTypeWithoutOverload`
  - TO-3: `LegacyAnalytic_FrameOverCustomFunction`
  - TO-4: `LegacyAnalytic_FrameOverCustomFunctionWithTrailingClause`
  - TO-5: `LegacyAnalytic_TypeWithoutOverloadKeepsQueryOrder`
  - TO-7: `AnalyticTests` and `WindowFunctionsTests` on SQLite and DuckDB (1028 cases, 0 failed, on dcf7ee156e; SQLite again on b33ea1ec86, 0 failed), `ExtensionAnalyticFunctionOverASecondPrecisionColumnIsCoerced` on ClickHouse
  - `test-diff-sweep.ps1` at `1053473799`: 0 `nestedChains`, 0 `narrowedSets`; the `chains` hits are `Sql.Ext` window calls in the style of the file
- G-02: pass — `AnalyticTests` + `WindowFunctionsTests` on SQLite and DuckDB, master vs change with separate baseline folders: 421 files, none changed, 8 new.
- G-03: pass — one internal constant in `PublicAPI.Unshipped.txt`; Release build with `RunApiAnalyzersDuringBuild=true` is clean and fails with RS0016 without the line.
- G-04: n/a — no shipped member changes.
- G-05: pass — Release build of net462, netstandard2.0, net10.0, net11.0; `Tests/Linq` Release net10.0 builds.
- G-06: pass — diff read, only added or directly affected lines.
- G-07: pass — nothing under `Tests/Tests.Playground`.
- G-08: pass — no change to the SQL AST, `IDataProvider` or translator interfaces.
- G-09: pass — round 2 read the final diff and found no input that gives wrong SQL or a crash; its two open items are answered in P12.

## P10 Adjudicated (M/L)

- A template with a trailing clause is refused with a frame (D-2). It is an error with a reason, not wrong SQL, and `Sql.Window` has `Filter` for the common case.
- `Sql.Ext.Min/Max/Sum/Average` with `Distinct` over the first set now meets the DISTINCT gate, as `int` does since 6.4.0. Most servers reject DISTINCT in OVER (measured: SQLite).
- A user-defined `IsAggregate` function **without** a frame still loses the query's ORDER BY, as in 6.3.0 and on master (measured). The converter cannot see whether a template is `NAME(arguments)`, and a frameless template of another form works today, so converting it would break it.
- A builder that returns a `SqlFunction` keeps only its name and arguments in the window. Among the provider rewrites by function name only two concern aggregates: ClickHouse `maxOrNull` and its siblings, which the window node has as well, but only for a function marked as an aggregate, and `MIN` / `MAX` typed `bool` (`SqlExpressionConvertVisitor.ConvertSqlFunction`), which it does not have. Such a builder has to return the CASE itself (reasoned from the code, not run).

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

**Current verdict: weak** (both items of round 2 answered, not re-attacked)

**Round 1 (2026-12-25, `plan-critic` on fable): `weak`.** Read the plan, the uncommitted prototype and the engine readers; no disproof of D-1 or D-2, the plan was incomplete. Objections:

- O-1 P7 missed `IntervalTranslationTests.ClickHouse.cs:387` and `FullTextTests.SqlServer.cs:1892`, and the readers that now see through these functions to the argument's column — accepted: P7 rebuilt from the search, U-7 measured, both fixtures added to TO-7
- O-2 D-2 also refuses a builder that returns a `SqlFunction`, and a quoted function name — accepted: both are supported now (D-2 accepted set, U-9)
- O-3 no obligation covers a zero-argument function, `IsAggregate = true`, or a template with a modifier and a builder — accepted: TO-3 extended; the modifier template measured in U-9
- O-4 the arguments of a user-defined function travel as one text, while readers and provider rules go by its name — accepted in part: a lone parameter is passed as it is; other lists stay one fragment typed as the result, and the name rules match the server's
- O-5 the ROWS tests lack the Firebird 3 refusal — accepted: the attribute added to TO-1 and TO-3
- O-6 TO-5 asserts row order only — accepted: TO-5 asserts the SQL, with no ORDER BY in the window
- O-7 integer AVG, an empty frame over a non-nullable type, DISTINCT without a frame: unmeasured — measured or bounded: U-8, U-10, P10
- O-8 a user-defined `IsAggregate` function without a frame loses the query's ORDER BY as well — accepted as a known limit: P10

**Round 2 (2026-12-25, `plan-critic` on fable, delta and final diff): `weak`.** All eight answers hold; no input found that gives wrong SQL or a crash. Two items:

- O-9 the query added by E-7 asserts row order over a shape that loses its ORDER BY (P10) — accepted: the assertion ignores the order
- O-10 the arguments of a `SqlFunction` skip the provider's rewrites by function name — accepted as a known limit: P10
