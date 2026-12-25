# Work plan: issue-6771-convert-legacy-window-frame — Convert framed legacy window chains to Sql.Window

**Tier:** L  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** issue/6771-convert-legacy-window-frame
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Base: `origin/master` c6f6bb0e53 with the head 68160417cc of [#6623](https://github.com/linq2db/linq2db/pull/6623) merged in (A-2); first written on `origin/master` b33ea1ec86 (prototype measured on 71cab9a256). Issue: [#6771](https://github.com/linq2db/linq2db/issues/6771), regression of [#5468](https://github.com/linq2db/linq2db/pull/5468) (6.4.0). Tier L: `Source/LinqToDB/**/Translation/**`. User decision (2026-12-25): the tree is transformed fully to the new form, so the converter is fixed and the removed `[Sql.Extension]` frame attributes are not restored.

## P1 Problem

A `Sql.Ext` window chain with a frame renders an empty column when `LegacyMemberConverterBase.TryConvertAnalyticFunction` does not convert it. `Sql.Ext.Max(r.D).Over().OrderBy(r.Id).Rows.Between.UnboundedPreceding.And.CurrentRow.ToValue()` over a `DateTime` gives `SELECT FROM [Row] [r] ORDER BY [r].[Id]` and a syntax error on master and in 6.6.0; 6.3.0 gives `MAX([r].[D]) OVER(ORDER BY [r].[Id] ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)` (measured with the NuGet packages).

Mechanism: the converter returns null, the chain goes to the old extension pipeline, and `ExtensionAttribute.BuildFunctionsChain` stops at `Rows` / `Range`, whose attributes #5468 removed, so only the empty `ToValue()` extension is rendered.

Two sets of chains with a frame are not converted (measured by calling the converter for every `Sql.Ext` function over 25 types): `Sum` / `Average` / `Min` / `Max` over a type for which `Sql.Window` has no overload (dates, `string`, `char`, `bool`, `Guid`, enums, unsigned integers, `sbyte`; for `Sum` also `short` and `byte`), and user-defined `[Sql.Extension]` functions.

Related symptom, same cause (measured on SQLite): without a frame the old pipeline renders the first set, but marks the column as an aggregate, and the query loses its own `ORDER BY`: `table.OrderBy(r => r.Id).Select(r => Sql.Ext.Max(r.DN).Over().PartitionBy(r.B).ToValue())` has no `ORDER BY` on master and returns rows in another order. `Sql.Ext.Max` over `int` keeps it. With paging the result is wrong: `OrderByDescending(r => r.Id).Select(r => Sql.Ext.Max(r.S).Over().OrderBy(r.Id).ToValue()).Take(2)` returns `s1,s2` on master and `s3,s2` after the conversion. A comparison with a parameter also ignores the column's `ValueConverter` and finds nothing.

A-3 adds three more regressions of [#5468](https://github.com/linq2db/linq2db/pull/5468) in the same converter (measured with the NuGet packages: 6.3.0 works, 6.4.0 to 6.6.0 fail). `Sql.Ext.NTile` is generic over its argument, the converter passes it to `Sql.Window.NTile(int, …)`, so any other type throws `ArgumentException`. `Sql.Ext.Lag` / `Lead` over `object` with a default of another type throws, because the two arguments no longer bind to one `T`. A value function over `(object)r.Int` reads NULL back as 0, because the converted call is typed by the non-nullable column.

## P2 Success criteria

- SC-1 `Sum` / `Min` / `Max` over types without a `Sql.Window` overload of their own (for `Sum`: `byte`, `sbyte`, `short` and the unsigned numbers) return the right values for ROWS frames: both-boundary form, short form, value offsets before and after, an empty frame over a non-nullable type, with and without PARTITION BY.  → TO-1
- SC-2 `Min` / `Max` over such types return the right values for RANGE frames with peers.  → TO-2
- SC-3 A user-defined function with a frame fails with `Error_WindowFunction_CustomFunction`, which names the way to go (a member translator), instead of rendering an empty column (A-1).  → TO-3
- SC-5 The first set without a frame keeps the query's `ORDER BY` and its values.  → TO-5
- SC-6 `Average` over the unsigned numbers returns the right values with a frame.  → TO-6
- SC-7 Chains that are converted on master, and user-defined functions without a frame, keep their SQL.  → TO-7
- SC-8 `Sum` / `Average` with a frame over a type that `Sql.Window` cannot take (dates, `TimeSpan`, `bool`, `char`, enum) fails with `Error_WindowFunction_FrameArgumentType` instead of rendering an empty column (A-2).  → TO-8
- SC-9 A chain that this change converts still works inside `Concat` / `Union`, as on the old pipeline (A-2).  → TO-9
- SC-10 KEEP over a type without an overload returns the right values where the provider has KEEP, and is refused elsewhere (A-2).  → TO-10
- SC-11 A refusal or an untranslatable argument under a widened `Sum` / `Average` reaches the user, and nothing renders as `!!!` or as an empty column (A-2, round 4).  → TO-1, TO-10, TO-11
- SC-12 `Sql.Ext.NTile` over an argument of any type (`long`, `short`, nullable, `string`, `object`; constant, variable, column) returns the right buckets, as in 6.3.0, and the argument reaches the server without a CAST and without losing digits (A-3).  → TO-12
- SC-13 `Sql.Ext.Lag` / `Lead` over `object` with a number of another type as the default return the value and the default unchanged, on every provider with a LAG default; `Sql.Window.Lag` / `Lead` keep their behaviour (A-3).  → TO-14
- SC-14 A value function over `object` returns NULL where the window has no row (A-3).  → TO-13
- SC-15 A variable under `Sql.NoConvert` does not make a query of its own for each value (A-3).  → TO-15
- SC-16 `Sql.Ext.Sum` over a narrow or unsigned number passed as `object` returns a sum that does not fit the type of the argument, as on master and in 6.3.0: plain, with a frame, with KEEP (A-4).  → TO-16, TO-19
- SC-17 A framed chain with a user-defined member anywhere in it (a clause after `Over()`, a property before it, a boundary, a member after the frame) fails with `Error_WindowFunction_CustomFunction`, as a user-defined function does (A-4).  → TO-3
- SC-18 KEEP keeps the `DISTINCT` of the function and the NULLS position of its ORDER BY; `Min` / `Max` do not need the `DISTINCT` and work without it (A-4).  → TO-17

## P3 Constraints & anti-goals (M/L)

- The frame attributes in `AnalyticFunctions.cs` stay removed (user decision).
- No new public `Sql.Window` overload here. #6623 adds the generic `Min` / `Max`, and this branch is stacked on it (A-2). `WindowFunctionsMemberTranslator` does not change: the legacy API is known to the converter only (user decision).
- No change to `SqlExtendedFunction` or `BasicSqlBuilder`.
- A user-defined function without a frame stays on the old pipeline: it works there and its template can have any form.

## P4 Unknowns (M/L)

- U-1 (superseded by A-1) Does `ITranslationContext.Translate` accept the bare user-defined call, whose type is an interface (`IAnalyticFunction<T>`), without `ToValue()`? — resolved-by probe (measured on SQLite with a prototype): yes, it returns a placeholder over `SqlExpression` with the function's template; `MySum(r.Id, 5)` returning `IAnalyticFunction<int>` rendered `MAX(([r].[Id] + 5)) OVER (PARTITION BY … ROWS BETWEEN …)` with values 8,7,8.
- U-7 Do column-level converters and types survive? — resolved-by probe (measured, 21 unframed shapes, master vs prototype): `ValueConverter` on bool, a struct and `DateTime`, `DataType` on string, `DateTime` and `TimeSpan`, read and compared with a parameter. Values are equal or better: the struct column threw on master and is read now; comparisons with converted columns found nothing on master and find the rows now; the parameter takes the column's type (`s:NVarChar` → `s:VarChar`).
- U-8 What does an empty frame return over a non-nullable type? — resolved-by probe (measured): `Rows.Between.ValuePreceding(2).And.ValuePreceding(1)` gives `default` for the first row over `short`, `DateTime` and a user-defined function, the same as 6.3.0 and as `Max(int)` on master.
- U-9 (superseded by A-1) Does a user-defined function keep the values of 6.3.0? — resolved-by probe (measured, 15 shapes, 6.3.0 vs master vs prototype on SQLite): yes for a `SqlFunction` from a builder, a template with `{modifier?}`, a quoted name, `IsAggregate`, no arguments, `NTH_VALUE({expr}, {n})`, a NULL constant; where the row order differs, 6.3.0 had lost the query's ORDER BY.
- U-10 Does integer AVG truncate in TO-6? — resolved-by the chosen data: the values are multiples of ten and the frame holds one or two rows, so every average is an integer.
- U-2 Does the converted call render the same function SQL as the old pipeline, without casts? — resolved-by probe (measured): 47 shapes on SQLite and 18 with columns and parameters in the SQL Server, PostgreSQL, Oracle and ClickHouse dialects against 6.6.0; same parameters and types, no CAST added, redundant parentheses gone (A-2).
- U-3 Are enum values mapped to strings read back? — resolved-by probe (measured): `Max` over an enum with `[MapValue("a")]` returns `A,B,B` through both the built-in and a user-defined function.
- U-4 Can `Filter`, `ArrayAggregate` (PostgreSQL), ranking functions, `Lead` / `Lag` or KEEP carry a frame? — resolved-by scout (read `AnalyticFunctions.cs:145-224`): no, `IAnalyticFunctionWithoutWindow.Over()` returns `IOverMayHavePartitionAndOrder` and KEEP's `Over()` returns `IOverMayHavePartition`; neither has `Rows` / `Range`.
- U-5 Does a comparison over the converted value keep its meaning? — resolved-by probe (measured): `Sql.Ext.Max(r.D).Over().ToValue() == r.D` returns True,False,False before and after; SQL loses a redundant `CASE`.
- U-6 (superseded by A-1) Is a user-defined function flagged `IsAggregate` safe as an argument (no implicit grouping)? — resolved-by probe (measured): the argument is rebuilt with `SqlFlags.IsPure` only; `MyAgg` with `IsAggregate = true` renders `MAX([r].[S]) OVER (… ROWS …)` and three rows come back.
- U-11 What did 6.3.0 send for `NTile` over a `long` or `short`? — resolved-by probe (measured, NuGet 6.3.0, PostgreSQL dialect): `NTILE(3)`, `NTILE(:l)` with an `Int64` parameter, `NTILE(r_1."L")`. PostgreSQL has no `ntile(bigint)`, so a `long` variable was refused by the server in 6.3.0 as well; ClickHouse refuses every signed `NTILE(toInt64(3))`.
- U-12 Why does `Sql.NoConvert((int)longVariable)` throw or recompile? — resolved-by reading and probe (measured): `ConvertExtension` marks every argument that was not translated as such as a value of the cache key. `NoConvert` translates its argument without the conversion, so the argument was evaluated on the client: `InvalidCastException` for a boxed `long`, a cache miss for each value otherwise.
- U-13 What did 6.3.0 return for a default of another type? — resolved-by probe (measured, NuGet 6.3.0, SQLite): `Lag` over `int` with 4294967298 or 1.5 gives the default as it is; `Lead` with 1.5 gives 1, `Lead` with `"none"` gives 0, `Lag` over `decimal` 1.5 with a default 0 gives 1, `Lag` over text with a default 7 gives 0 for the texts: the reader takes the type of the first row. A default in an `object` variable that does not fit the column throws. On the branch `"none"` over `int` is an error on all nine servers measured: a conversion error of the server, or `LinqToDBConvertException` on SQLite and MySQL. ClickHouse got `NTILE(toInt64(3))` for `NTile(3L)`, as on this branch.
- U-14 Can `Sql.NoConvert` widen the value of `Lag`, as it does for `Sum`? — resolved-by probe (measured, ten servers): no. The bare column still describes the default and the result: 4294967298 comes back as 2, 1.5 as 1. With a cast in SQL both are right everywhere. The same probe has a `double`, a `uint` and a `ulong` default over `int`: right on all of them, except that `ulong` meets the `Decimal(18, 10)` overflow of D-4 on SQL Server, DB2 and Firebird, with 2000000000 in the column.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — How Sum / Average / Min / Max reach the new pipeline (replaced by A-2)

- **chosen:** the converter calls the public `Sql.Window` overloads only. `Min` / `Max` over a type without an overload of its own bind to the generic ones of #6623. `Sum` / `Average` over a narrow or unsigned number bind to the wider overload, as C# does (`sbyte`, `byte`, `short`, `ushort` → `int`; `uint` → `long`), and `ulong`, ambiguous in C#, to `decimal`. Both conversions, of the argument and of the result of `Sum`, go through `Sql.NoConvert`, so SQL has no CAST.
- **rejected:** internal generic methods registered to the existing translators (`RegisterLegacy`) — the first form, pushed in `4bc0891420`; the user rejected it, because the legacy API belongs in the converter. Restore the attributes — the user rejected it. A plain widening conversion without `NoConvert` — a CAST in SQL that 6.3.0 did not have, a second CAST around the result in `Where`, and `Decimal(18, 10)` for `ulong` on SQL Server, which overflows from 100 million (measured). New `Sum` / `Average` overloads for the unsigned types — public API for a bug fix.
- **why this:** the translator learns nothing about the legacy API, no public API is added, SQL equals the old pipeline's up to `OVER (` (measured on 6.6.0 in the SQLite, SQL Server and PostgreSQL dialects).
- **failure mode of the choice:** the PR waits for #6623. `Sum` / `Average` over a type that is not a number (`TimeSpan`, `bool`, `char`, enum, dates) has no overload: with a frame it is refused with `Error_WindowFunction_FrameArgumentType`, without a frame it stays on the old pipeline as on master. 6.3.0 rendered the framed form.

### D-2 — What happens to a user-defined function with a frame (replaced by A-1)

- **chosen:** the converter returns a `SqlErrorExpression` with the chain and `Error_WindowFunction_CustomFunction`. The message sends the user to `DataOptions.UseMemberTranslator`.
- **rejected:** translate the function through its own attributes and put its name and arguments under the new window — implemented and measured first (U-1, U-8, U-9), then removed by the user's decision: `Sql.Ext` is to become obsolete, and a function of the user's own belongs in a member translator. Leave the chain alone — it renders an empty column and a syntax error.
- **why this:** the documented extension point covers the case. Measured on SQLite: a translator that builds the function with `factory.Function(…, frameClause: …)` renders `MAX([r].[V]) OVER (ORDER BY [r].[Id] ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)` and returns 5,5,9 for 5,3,9.
- **failure mode of the choice:** a user-defined function with a frame worked in 6.3.0 and has to be rewritten.

### D-3 — How NTile over any type reaches the new pipeline (A-3)

- **chosen:** the converter calls public `Sql.Window.NTile(int, …)` with the argument and the result under `Sql.NoConvert`, as D-1 does for `Sum`. SQL gets the argument as it is.
- **rejected:** an internal generic `NTile<T, TResult>` registered in the translator — the first form, uncommitted; the same pattern the user rejected in A-2. A plain conversion to `int` — a CAST in SQL that 6.3.0 did not have, and 4294967298 becomes 2. A checked conversion of client values only — PostgreSQL and ClickHouse would accept a `long` variable, which 6.3.0 did not give either, at the price of a second rule for one function.
- **why this:** the SQL equals 6.3.0's up to `OVER (`.
- **failure mode of the choice:** a server that takes only its own integer type refuses the rest, as in 6.3.0 (U-11).

### D-4 — A default of another type in Lag / Lead (A-3)

- **chosen:** the converter gives the value and the default the first type that holds both: the value's, the default's, `long`, `decimal`, `double`. The value is cast in SQL when it is widened. Other pairs go to `Sql.Window` as `object`.
- **rejected:** a rule in the translator that stops writing the default in the terms of the value's column — implemented first and measured: `Sql.Window.Lag((object)r.Decimal, 1, (object)0)` returned 1 for 1.5 on SQLite, and an `object` column with a `ValueConverter` lost its converter (critic round 6, O-22). `Sql.NoConvert` in place of the cast — silent 2 for 4294967298 (U-14).
- **why this:** every such chain throws on master, so the cast changes no working query, and the public `Lag` / `Lead` keep their behaviour.
- **failure mode of the choice:** `int` with a `decimal` default casts to linq2db's default `Decimal(18, 10)` on SQL Server, DB2 and Firebird; values from 100 million fail there with the server's overflow error. The same cast is used for `ulong` with a signed number, in either order. A 64 bit integer with a `double` or `float` on the other side is read as `double` and loses digits beyond 2^53. A `float` column with a 32 or 64 bit integer default is read as `double` too, which is exact.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/DataProvider/Translation/LegacyMemberConverterBase.cs:TryConvertAnalyticFunction` — return the error for a user-defined function under a framed `Over()`; return the error for a framed chain that has no `Sql.Window` overload.
- E-2 `Source/LinqToDB/Internal/Expressions/WindowFunctionHelpers.cs` — `FindOverload`, `GetWiderNumericType`, `ConvertOnClient` and `BuildOverloadCall` replace `FindConcreteOverload` for the plain, framed and KEEP builders.
- E-3 withdrawn by A-2: `WindowFunctionsMemberTranslator.cs` equals #6623's.
- E-4 `Source/LinqToDB/Internal/Common/ErrorHelper.cs` — `Error_WindowFunction_CustomFunction` and `Error_WindowFunction_FrameArgumentType`, new constants.
- E-5 `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — the constants of E-4.
- E-6 `Tests/Linq/Linq/AnalyticTests.cs` — tests of P8 and one user-defined function.
- E-7 `Tests/Linq/Linq/IntervalTranslationTests.ClickHouse.cs:ExtensionAnalyticFunctionOverASecondPrecisionColumnIsCoerced` — add a user-defined function without a frame, because `Sql.Ext.Max` no longer reaches the path the test is about.
- E-8 `Source/LinqToDB/Sql/Sql.ExpressionAttribute.cs:PrepareArguments`, `Source/LinqToDB/Sql/Sql.ExtensionAttribute.cs`, `Source/LinqToDB/Sql/Sql.cs:NoConvertBuilder` — carry the translation error of an argument out (A-2, round 4).
- E-9 `Tests/Linq/Linq/SqlExtensionsTests.cs` — TO-11.
- E-2 (A-3) also `BuildNTile`, `BuildLag`, `BuildLead`; `LegacyMemberConverterBase.cs:TryConvertAnalyticFunction` (E-1) lifts an unboxed value type to nullable when the function returns `object`.
- E-12 `Source/LinqToDB/Internal/Extensions/ReflectionExtensions.cs:IsWidenedTo` — the implicit numeric conversions of C#, from the table `CanConvertTo` already has, without `char` (text in a database) and without `float` for 32 and 64 bit integers (A-3).
- E-10 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuildVisitor.cs:ConvertExtension` — no cache-key registration for a `Sql.NoConvert` call (A-3).
- E-11 `Tests/Linq/Linq/CachingTests.cs` — TO-15 (A-3).
- E-1 (A-4) also: refuse every framed chain that leaves the converter through a member outside `AnalyticFunctions`; the frame is looked for in the whole chain (`HasFrame`), because the pre-pass stops at the first user-defined member; widen the argument of `Sum` when the chain returns `object`; pass the modifier to KEEP; two comments that described the frames of 6.3.0 and `NTile` as `int`.
- E-2 (A-4) also: `WidenNumber`; `BuildAggregateWithKeep` applies `Distinct()` and the NULLS position. The shipped public overload keeps its signature.

## P7 Impact map (M/L)

- `Source/LinqToDB/Linq/Translation/WindowFunctionsMemberTranslator.cs:1388-1410` — no provider overrides `TranslateSum` / `TranslateAverage` / `TranslateMin` / `TranslateMax` (searched `override.*Translate(Sum|Average|Min|Max)(` in `Source/LinqToDB`); providers change flags only, which apply as for `int` — covered by E-1
- `Source/LinqToDB/Internal/DataProvider/Translation/LegacyMemberConverterBase.cs:539-550` — the list of functions allowed to have a frame: compared with every `IAggregateFunctionSelfContained<T>` member of `AnalyticFunctions.cs`, none is missing, so no built-in function with a frame reaches the old pipeline — covered by E-1
- `Source/LinqToDB/Internal/DataProvider/DataProviderBase.cs:511` — `CreateMemberConverter` has no override in the repository; LinqService sends the converter type by name and converts on the client, so only public `Sql.Window` calls reach the translators — out-of-scope
- `Source/LinqToDB.Analyzers.CodeFixes/LegacyWindowChainRewriter.cs` — the L2DB1001 fix rewrites source to public overloads and does not call the converter — out-of-scope
- `Source/LinqToDB/DataProvider/PostgreSQL/PostgreSQLExtensions.cs:45-50` — `ArrayAggregate` is declared outside `AnalyticFunctions`, so it is a user-defined function for the converter; it cannot have a frame (U-4) and stays on the old pipeline — out-of-scope
- `Source/LinqToDB/Internal/SqlQuery/QueryHelper.cs:636,915` — `GetColumnDescriptor` and `GetDbDataType` read through a MIN / MAX node to its argument's column; the first set now gets that, as `int` does on master (U-7) — covered by E-1
- `Tests/Linq/Linq/IntervalTranslationTests.ClickHouse.cs:387` — `Sql.Ext.Max(DateTime).Over().ToValue()` in date arithmetic, changes route; run on ClickHouse in TO-7 — covered by E-7
- `Tests/Linq/Linq/FullTextTests.SqlServer.cs:1892` — `Sql.Ext.Max(string).Over().PartitionBy(…)`, changes route; not executed (no Northwind database locally), the emitted SQL of the same query is equal to master's in the 2008 and 2022 dialects — covered by E-1
- `Tests/Linq/Linq/GroupByTests.cs:4408,4426` — `Sql.Ext.Sum(int)`, converted on master already — out-of-scope
- `Tests/Linq/Linq/AnalyticTests.cs` — predicted: baselines of existing tests change `OVER(` to `OVER (`; measured: none did (G-02) — covered by E-1
- `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuildVisitor.cs:1440` — the only caller of `ExpressionAttribute.GetExpression`: a server-side-only member passes the error on, any other one still falls back to the client — covered by E-8 (A-2)
- `Source/LinqToDB/Sql/Sql.TableExpressionAttribute.cs:71`, `Source/LinqToDB/Sql/Sql.TableFunctionAttribute.cs:72` — the other callers of `PrepareArguments`; an untranslatable argument behaves as on 6.6.0 (measured, both attributes) — out-of-scope (A-2)
- `linq2db.baselines` — no baseline of SQLite.MS, SQL Server 2022, PostgreSQL 16 or Oracle 23 holds `!!!`, so no test there relies on the lost error (searched on master) — covered by E-8 (A-2)
- `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuildVisitor.cs:2762` — `IsPassThroughCall` is true for `Sql.NoConvert` and for its private helper `ConvertRemover`, the only holder of `REMOVE_CONVERT` (`Source/LinqToDB/Sql/Sql.cs:198`); both are server-side only and translate their single argument whole, so no client value stays unregistered; the second was never registered on master either (critic round 6, O-26) — covered by E-10 (A-3)
- `Source/LinqToDB/Internal/Linq/Builder/MethodChainBuilder.cs:150`, `Source/LinqToDB/Internal/Linq/Builder/TableBuilder.TableContext.cs:180` — the other callers of `RegisterExtensionAccessors`, for query-level and table extensions; `NoConvert` cannot be either — out-of-scope (A-3)
- `Source/LinqToDB/PublicAPI/PublicAPI.Shipped.txt:14939` — `WindowFunctionHelpers.BuildNTile` is shipped; its signature stays, the new one is an internal overload — covered by E-2 (A-3)
- `Source/LinqToDB/Internal/SqlQuery/QueryHelper.cs:636` — `GetColumnDescriptor` reads through LAG / LEAD to the value's column, for the default and for the result; a cast between them ends that, which D-4 relies on — covered by E-2 (A-3)
- `Source/LinqToDB/Internal/Extensions/ReflectionExtensions.cs` — `CanConvertTo` also accepts `op_Explicit` (`decimal` → `int`), so it cannot say what widens; its callers do not change — covered by E-12 (A-3)

- `Source/LinqToDB/Internal/DataProvider/Translation/LegacyMemberConverterBase.cs:TryConvertAnalyticFunction` — every exit that leaves a framed chain to the legacy pipeline: a member outside `AnalyticFunctions` (refused), no root function behind a property (refused), an unknown `AnalyticFunctions` method, no `Over()`, a function outside the frame list. The last three need a user-defined member in the chain, which is refused first — covered by E-1 (A-4)
- `Source/LinqToDB/Linq/Translation/WindowFunctionsMemberTranslator.cs:908-923,938` — KEEP reads the ORDER BY items with their NULLS position and refuses first where there is no KEEP; Oracle is the only provider with KEEP and allows DISTINCT, so the server answers `SUM(DISTINCT …) KEEP` with ORA-30482, as in 6.3.0 — covered by E-2 (A-4)

## P8 Test obligations (M/L)

- TO-1 `LegacyAnalytic_RowsFrameOverTypeWithoutOverload` (`Max` / `Min` over `DateTime?` and `string`) and `LegacyAnalytic_RowsFrameOverNarrowNumber` (`Sum` over `sbyte`, `byte?`, `short`, `ushort`, `uint`, `ulong` with sums above 100 million, no other aggregate in the query), ROWS frames, two of them empty for the first row, against client-computed values; Firebird 3 refuses ROWS — providers: all with window functions — proof: red→green
- TO-2 `LegacyAnalytic_RangeFrameOverTypeWithoutOverload`: ORDER BY a repeated key, so a ROWS frame would give other values — providers: all with window functions and RANGE — proof: red→green
- TO-3 `LegacyAnalytic_FrameOverCustomFunction`: `CustomMax` with a frame throws `Error_WindowFunction_CustomFunction`; the converter raises it, before any provider check — providers: all with window functions — proof: red→green
- TO-5 `LegacyAnalytic_TypeWithoutOverloadKeepsQueryOrder`: a query ordered by the key over `Sql.Ext.Max(t.Timestamp).Over().PartitionBy(…)`; the window has no ORDER BY, so `ORDER BY` in the SQL can only be the query's own — providers: all with window functions — proof: red→green
- TO-6 `Average<double>` over `ushort`, `uint` and `ulong` in `LegacyAnalytic_RowsFrameOverNarrowNumber`, with averages that are integers (U-10) — providers: all with window functions — proof: red→green
- TO-7 the existing `AnalyticTests` and `WindowFunctionsTests`, with SQL compared before and after for the shapes of U-2, plus the two fixtures of P7 — providers: SQLite and DuckDB with a full baseline comparison; ClickHouse and SQL Server for the two fixtures — proof: characterization
- TO-8 `LegacyAnalytic_FrameOverTypeWithoutSum`: `Sum` over `DateTime?` with a frame throws `Error_WindowFunction_FrameArgumentType` — providers: all with window functions — proof: red→green
- TO-9 `LegacyAnalytic_TypeWithoutOverloadInSetOperation`: `Max` over a date and `Sum` over `byte` concatenated with plain columns — providers: all with window functions — proof: characterization on master, red with `UseWindow` in place of the inline window
- TO-10 `LegacyAnalytic_KeepOverTypeWithoutOverload` (KEEP LAST over a date) and `LegacyAnalytic_KeepOverNarrowNumber` (KEEP FIRST over `uint`, the only aggregate in the query) — providers: Oracle returns values, the rest refuse as `KeepFirstBasic` does — proof: characterization on Oracle; the second is red without E-8
- TO-11 `SqlExtensionsTests.UntranslatableArgumentIsReported`: a `[Sql.Function]` with `ArgIndices` and `Sql.NoConvert`, with and without a conversion, over a client-only method — providers: all — proof: red→green
- TO-12 `NTileArgumentOfAnyType` (eleven shapes, one of them beyond `int`, no CAST in SQL) — providers: SQLite and DuckDB, which take any integer or text; `LegacyAnalytic_NTileOverLongAndShort` (constants) — providers: all with window functions; ClickHouse and Firebird 3 refuse — proof: red→green
  - separates: 4294967298 buckets give 1,2,3 and 2 buckets give 1,1,2, so a truncated argument is seen
- TO-13 `ValueFunctionsOverObject`: `Lag`, `Lead`, `FirstValue`, `LastValue`, `NthValue`, `Max`, `Sum` over `(object)` with an empty window for the first or last row — providers: SQLite and DuckDB; the change is in the converter and in how the result is read — proof: red→green
- TO-14 `LegacyAnalytic_LagLeadDefaultOfAnotherNumberType`: 4294967298 and 1.5 over `int`, 0 over `decimal`, `Lag` and `Lead` — providers: all with window functions; SQL Server 2008, MariaDB and YDB refuse a LAG or its default — proof: red→green
  - separates: 4294967298 truncated is 2, 1.5 truncated is 1; the `decimal` values have a fraction
  - `LagLeadDefaultNeedsAWiderType`: 16777217 with a `float` default, `uint` and `ulong` defaults over `int`, an `int` default over `long`, `char` with a number — providers: SQLite and DuckDB, the rule is in the converter — proof: red→green
- TO-15 `NoConvertArgumentOfOtherValue`: NULL, 1, 3 and NULL again in a `short?` under `Sql.NoConvert`, compared with a nullable column that holds NULLs — providers: all; `LegacyNTileArgumentOfOtherValue`: three `long` bucket counts through the converter — providers: SQLite and DuckDB, see U-11. Both with parameters and inlined, right rows and one cache miss — proof: red→green
- TO-16 `LegacyAnalytic_SumOverObject` (`byte?`, `short`, `ushort`, `uint`, no frame) and `LegacyAnalytic_RowsFrameSumOverObject` — providers: all with window functions; SQL Server 2008 and Firebird 3 refuse the frame — proof: red→green
  - separates: every sum is above the maximum of its argument's type (600 for `byte`, 12000000000 for `uint`)
- TO-3 (A-4) `LegacyAnalytic_FrameOverCustomFunction` also has a user-defined clause after `Over()`, a property of a user-defined interface before it, a member after the frame and a boundary — providers: all with window functions; the converter raises the error — proof: red→green; mutations: `frameSeen` in place of `HasFrame`, no refusal for a property
- TO-3 (A-4) `LegacyAnalytic_CustomFunctionOverFramedArgument`: a user-defined function without a frame over a framed argument is not refused — providers: all with window functions; SQL Server 2008 and Firebird 3 refuse the frame — proof: characterization; mutation: `HasFrame` steps into an inner `ToValue`
- TO-19 `LegacyAnalytic_KeepSumOverObject`: a sum over `(object)byte` in KEEP above 255 — providers: Oracle, the only one with KEEP — proof: red→green
- TO-8 (A-4) `LegacyAnalytic_FrameOverTypeWithoutSum` also has `Sum` over an enum backed by `byte` and `Average` over `bool` — providers: all with window functions; the converter raises the error — proof: characterization; mutation: no `IsEnum` check in `GetWiderNumericType`
- TO-17 `KeepWithDistinctAndNullsPosition`: `DISTINCT` is in the SQL of `Sum` (not executed, the server refuses it), `Max` with `DISTINCT` runs, each NULLS position (`OrderBy`, `OrderByDesc`, `ThenBy`, `ThenByDesc`) is the opposite of the default of Oracle — providers: Oracle, the only one with KEEP — proof: red→green; mutations: no NULLS position, none in `ThenBy`, DISTINCT kept for `Max`
- TO-2 (A-4) the date arm orders by the key descending: with the ascending order the expected value was the same for every row — providers: as TO-2 — proof: characterization
- TO-18 `LegacyAnalytic_LagLeadOverObject`: NULL for the first and the last row over `(object)t.IntValue` without a default — providers: all with window functions; ClickHouse gives 0, the default of a column that is not Nullable — proof: characterization (the code is A-3's); mutation: no lift to nullable

## P9 Verification gates

- G-01: pass — run after A-2 on SQLite, DuckDB, PostgreSQL 16, SQL Server 2022, MySQL 8, MariaDB 11, Firebird 5, ClickHouse (three drivers), Oracle 23, DB2, Informix, YDB, Access LibRed (Accdb and Mdb) and the SQL Server 2008 dialect on a 2022 server, direct and LinqService. Firebird 3 was run after A-4. Unverified: SAP HANA.
  - TO-1, TO-6: `LegacyAnalytic_RowsFrameOverTypeWithoutOverload`, `LegacyAnalytic_RowsFrameOverNarrowNumber`; mutation: a plain conversion in place of `Sql.NoConvert` — the second goes red on SQL Server 2022 (arithmetic overflow)
  - TO-2: `LegacyAnalytic_RangeFrameOverTypeWithoutOverload`
  - TO-3: `LegacyAnalytic_FrameOverCustomFunction`
  - TO-5: `LegacyAnalytic_TypeWithoutOverloadKeepsQueryOrder`
  - TO-7: the whole `Tests.Linq` suite on SQLite.MS, 16050 cases in four processes: 8 failures, all passing on a filled database with and without E-8 (7 tests without a provider argument that do not wait for `CreateDatabase`, or `TruncateIdentityTest`); `AnalyticTests` and `WindowFunctionsTests` on DuckDB and ClickHouse; `ExtensionAnalyticFunctionOverASecondPrecisionColumnIsCoerced` on ClickHouse
  - TO-8: `LegacyAnalytic_FrameOverTypeWithoutSum`
  - TO-9: `LegacyAnalytic_TypeWithoutOverloadInSetOperation`
  - TO-10: `LegacyAnalytic_KeepOverTypeWithoutOverload`, `LegacyAnalytic_KeepOverNarrowNumber`; mutation: E-8 reverted — the second goes red on SQLite and SQL Server 2022
  - TO-11: `UntranslatableArgumentIsReported`; mutation: E-8 reverted — red on SQLite and SQL Server 2022
  - A-3, on SQLite, DuckDB, SQL Server 2022, PostgreSQL 16, MySQL 8, MariaDB 11, Firebird 5, ClickHouse (three drivers), Oracle 23, DB2, Informix, YDB and Access LibRed (Accdb and Mdb), direct and LinqService, 199 cases with `CreateDatabase`, and the all-provider tests in the SQL Server 2008 dialect on a 2022 server, 10 cases:
    - TO-12: `NTileArgumentOfAnyType`, `LegacyAnalytic_NTileOverLongAndShort`; mutation: E-10 reverted — both red on DuckDB
    - TO-13: `ValueFunctionsOverObject`; mutation: no lift to nullable — red
    - TO-14: `LegacyAnalytic_LagLeadDefaultOfAnotherNumberType`, `LagLeadDefaultNeedsAWiderType`; mutations: `Sql.NoConvert` in place of the cast — both red; no `long` / `decimal` / `double` in the list, `char` admitted, `float` admitted for `int` — the second red each time
    - TO-15: `NoConvertArgumentOfOtherValue`, `LegacyNTileArgumentOfOtherValue`; mutation: E-10 reverted — both red
    - TO-7 again: `AnalyticTests`, `WindowFunctionsTests`, `SqlExtensionsTests`, `CachingTests` on SQLite, DuckDB, SQL Server 2022, PostgreSQL 16, Oracle 23 and ClickHouse: 4631 cases, 0 failures. The whole `Tests.Linq` suite on SQLite.MS ran on the form before D-4: 16062 cases in four processes, 8 failures, the same as after A-2 and passing on a filled database
  - `test-diff-sweep.ps1` on the tree committed as `dbb1c5e26`, over #6623's head: 0 `chains`, 1 `nestedChains`, 1 `localModels` (both from master), 8 `throwsGates`; the full list is in the conventions line of A-2 in P11
  - A-4, the final code, Release net10.0, direct and LinqService, 0 failures: `AnalyticTests` and `WindowFunctionsTests` in full on SQLite, DuckDB, Oracle 11, PostgreSQL 16, SQL Server 2022, MySQL 8, MariaDB 11, Firebird 3 and 5, ClickHouse (three drivers), DB2 and YDB (2343, 2756 and 2714 cases in three runs), and the `LegacyAnalytic_` tests in the SQL Server 2008 dialect against a 2022 server. Not run: Informix, Access LibRed, Oracle 23, SAP HANA.
    - TO-3, TO-16, TO-17, TO-19: red on `af6b9b3674`, green with the fix: 16 cases on SQLite and Oracle 11
    - TO-3: `LegacyAnalytic_FrameOverCustomFunction`; mutations: `frameSeen` in place of `HasFrame`, no refusal for a property — red on both. `LegacyAnalytic_CustomFunctionOverFramedArgument`; mutation: `HasFrame` steps into an inner `ToValue` — red
    - TO-8: `LegacyAnalytic_FrameOverTypeWithoutSum`; mutation: no `IsEnum` check — red
    - TO-16: `LegacyAnalytic_SumOverObject`, `LegacyAnalytic_RowsFrameSumOverObject`
    - TO-17: `KeepWithDistinctAndNullsPosition`; mutations: no NULLS position, none in `ThenBy`, DISTINCT kept for `Max` — red on Oracle 11 each time
    - TO-18: `LegacyAnalytic_LagLeadOverObject`; mutation: no lift to nullable — red
    - TO-19: `LegacyAnalytic_KeepSumOverObject`
- G-02: pass — the SQL of 8326 baseline files of the G-01 runs against baselines master `4de41bbd8a3`: 8143 equal, 179 new (tests of this branch, of #6623 and one of master), 4 changed: the test of E-7 on three ClickHouse drivers, and `ParameterTestsNullable`, which depends on the machine's time zone. After A-3: 2062 files of the fixtures in TO-7 on six databases against `1ef88b0397`: 1872 equal, 189 new, 1 changed (`ParameterTestsNullable`). After A-4: 2954 files of `AnalyticTests` and `WindowFunctionsTests` on the fourteen configurations of G-01 against the same commit: 2508 equal, 445 new (tests of this branch and of #6623), the rest the test of E-7 on ClickHouse.
- G-03: pass — two internal constants in `PublicAPI.Unshipped.txt`; Release builds with `RunApiAnalyzersDuringBuild=true` are clean.
- G-04: n/a — no shipped member changes.
- G-05: pass — after A-2: Release build with analyzers of `LinqToDB` net462 and netstandard2.0 and of `Tests/Linq` net10.0, 0 warnings. Repeated after A-3 with the same result, and after A-4 also for `LinqToDB` net10.0 and `Tests/Linq` net462.
- G-06: pass — diff read, only added or directly affected lines (A-3 and A-4 included).
- G-07: pass — nothing under `Tests/Tests.Playground`.
- G-08: pass — no change to the SQL AST, `IDataProvider` or translator interfaces (A-3 and A-4 included).
- G-09: pass — covers: A-2, A-3, A-4. A-4: adversarial read (`plan-critic`, round 11) of the diff over `af6b9b3674` before it was committed as `c91b07c3a2`, unchanged since: `holds`. A-3: adversarial read (`plan-critic`, round 8) of the diff over `dbb1c5e26` before it was committed as `4b5cfae550`, unchanged since: `holds`. A-2: Adversarial read (`plan-critic`, round 5) of the diff over `85a707bffe` before it was committed as `cc4430f04` and `dbb1c5e26`, E-8 and the tests included: `holds`. Only its own item O-19, a column type for Access in a test entity, was added after the read.

## P10 Adjudicated (M/L)

- A user-defined function with a frame is refused (D-2, A-1).
- `Sum` / `Average` with a frame over a type that `Sql.Window` cannot take is refused (A-2).
- `Sql.Ext.Min/Max/Sum/Average` with `Distinct` over the first set now meets the DISTINCT gate, as `int` does since 6.4.0. Most servers reject DISTINCT in OVER (measured: SQLite).
- A user-defined `IsAggregate` function **without** a frame still loses the query's ORDER BY, as in 6.3.0 and on master (measured). It stays on the old pipeline.
- `Sql.Ext.Lag` / `Lead` over `object` with a default that is neither the value's type nor a number for a number is passed on as it is: the server or the reader refuses it, or SQLite returns it in its own type (U-13). `Sql.Window.Lag` / `Lead` over `object` do the same on master (A-3).
- A framed chain that goes through a conditional or a coalesce (`(flag ? a : b).ToValue()`) is not seen by `HasFrame` and leaves without the refusal (A-4).
- The comment in `LegacyWindowChainRewriter.cs` says the `Sql.Window` KEEP builder has no `Distinct()`. It has one; the fix is still right not to offer the rewrite, because Oracle refuses DISTINCT in KEEP. Older than this branch, not changed (A-4).

## P11 Amendments (M/L)

- A-1 (2026-12-25, user's decision on the open PR; critic round 3) — supersedes the first form of D-2: a user-defined `Sql.Ext` function with a frame is refused with a message and not translated. Reason: `Sql.Ext` is to become obsolete; a function of the user's own is translated by a registered `IMemberTranslator`. Removes `CustomFunction`, `BuildCustomFunction`, `TranslateCustomFunction`, `TrySplitFunctionCall`, `FindClosingParenthesis` and the four test functions that covered them.
  - re-derives: SC-3, D-2, E-1, E-2, E-3, E-6, TO-3, P10, U-1, U-3, U-6, U-8, U-9 (the arms about a user-defined function), G-01, G-02, G-09. Withdraws SC-4 and TO-4 (a template with a trailing clause), which TO-3 now covers. Unchanged: D-1, SC-1, SC-2, SC-5 to SC-7 and their obligations.
  - measured (SQLite): the message is reported from a projection, `Where`, `OrderBy`, `GroupBy`, a client method and an object initializer around the chain, a scalar subquery, `Any`, an eager-loaded list, `CompiledQuery`, `Update` and `ToSqlQuery`.
  - conventions: `testing.md` → *Test layout*, *narrowed provider set*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* applied; `test-diff-sweep.ps1` over the working tree: chains 0, nestedChains 0, narrowedSets 0, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 4, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. The `throwsGates` are the provider refusals of TO-1 and TO-2, in the form of the sibling tests; G-01 ran the SQL Server 2008 dialect and YDB, Firebird 3 and SAP HANA were not run.
- A-2 (2026-12-25, user's decision on the open PR; critic round 4) — supersedes D-1: the converter calls public `Sql.Window` overloads only, stacked on #6623; `RegisterLegacy` and the internal `Sum` / `Average` / `Min` / `Max` are removed. Reason: the legacy API is handled by `LegacyMemberConverterBase`, the translator does not know it.
  - re-derives: Base, SC-1, SC-6, P3, D-1, E-1 to E-5, TO-1, TO-7, P7 (the rows citing E-3, and E-8's), P10, G-01, G-02, G-03, G-05, G-09. Adds SC-8 to SC-11, E-8, E-9 and TO-8 to TO-11. Unchanged: D-2 and A-1, SC-2, SC-3, SC-5 and their obligations.
  - the four aggregates build the window inline with and without a frame. `UseWindow` fails inside a set operation ("Expected window definition", 6.6.0 as well, for `Sql.Window` calls and for every converted chain), so `UseWindow` here would break `Concat` / `Union` over the types this change converts. The other functions keep `UseWindow` and the failure; it is a bug of its own.
  - measured against 6.6.0 on SQLite: 47 shapes (types, nullable, `ValueConverter`, grouping, association, subquery, parameter, arithmetic, comparison, set operations, CTE). Same values; same SQL up to `OVER (`, the regained ORDER BY, the bool fold of #6623, `SUM(ALL x)` → `SUM(x)`, and a CAST to `Float` around `AVG` of a `ulong` in a set operation.
  - engine fix the design needs (round 4): `PrepareArguments` kept a null variable instead of the failed conversion for a `[Sql.Function]` with `ArgIndices`, so `Sql.NoConvert` hid every error under it and the SQL got `!!!`. Older than this branch ([#3401](https://github.com/linq2db/linq2db/pull/3401)) and visible without window functions, so it is separable. It stays in this PR by the user's decision of 2026-12-25, because the change depends on it: without E-8 a provider's refusal of `KEEP` under a widened `Sum` is lost (TO-10).
  - merges: `4bc089142` (master) and `85a707bff` (#6623's head) came into the branch. Neither brings an `[ActiveIssue]` gate for a defect this branch fixes; the second replaces the translator's file, see E-3.
  - known limits: `Sum` / `Average` with a frame over a type that is not a number, or over a type of the user's own, is refused; 6.3.0 rendered it. Without a frame it stays on the old pipeline and still loses the ORDER BY of the query.
  - conventions: `testing.md` → *Test layout*, *narrowed provider set*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* applied; `test-diff-sweep.ps1` over the tree committed as `dbb1c5e26` against #6623's head: chains 0, nestedChains 1, narrowedSets 0, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 1, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 8, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. `nestedChains` (`ParameterDependenceTests.cs:29`) and `localModels` (`StringFunctionTests.cs:1277`) came with the merge of master and are not touched here. The `throwsGates` are the provider refusals of TO-1, TO-2 and TO-10, in the form of the sibling tests.
- A-3 (2026-12-25, user's decision on the open PR; critic rounds 6 to 8) — adds three regressions of [#5468](https://github.com/linq2db/linq2db/pull/5468) in the same converter: `NTile` over any type but `int`, `Lag` / `Lead` over `object` with a default of another type, and NULL read as 0 over `object`. They come from a side session that fixed them on a branch of its own with an internal `NTile` in the translator; the user moved them into this PR, because both changes edit the same helpers and the fix here follows D-1.
  - re-derives: P1, P3, E-1, E-2, P7 (six rows of A-3), P10, G-01, G-02, G-05, G-06, G-08, G-09. Adds SC-12 to SC-15, U-11 to U-14, D-3, D-4, E-10, E-11, E-12 and TO-12 to TO-15. Unchanged: D-1, D-2 and their obligations.
  - engine fix the design needs: `ConvertExtension` marked the argument of `Sql.NoConvert` as a value of the cache key (U-12, E-10). Visible without window functions, so it is separable; it stays here, because without it `NTile` over a `long` variable throws (TO-12) and compiles a query for each value (TO-15).
  - known limits: P10 for a default that is not a number; D-4 for the casts to `Decimal(18, 10)` and `double`; U-11 for `NTile` over a type the server does not take.
  - found on the way, not changed: `Sql.Window.NTile` over an `int` variable is refused by Firebird 5, because the parameter gets a CAST; 6.3.0 writes the same CAST for `Sql.Ext`.
  - conventions: `testing.md` → *Test layout*, *narrowed provider set*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* applied; `test-diff-sweep.ps1` over the tree committed as `4b5cfae550` against #6623's head: chains 0, nestedChains 1, narrowedSets 4, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 1, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 14, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. `nestedChains` and `localModels` came with master. The four `narrowedSets` test the converter or the cache on the two servers that take every argument type, each with its reason above it; `LegacyAnalytic_NTileOverLongAndShort`, `LegacyAnalytic_LagLeadDefaultOfAnotherNumberType` and `NoConvertArgumentOfOtherValue` run everywhere. Six of the `throwsGates` are new: `NTile` on Firebird 3 (not run, no database file here) and on the three ClickHouse drivers (run), `Lag` / `Lead` in the SQL Server 2008 dialect, on MariaDB and on YDB (run).

- A-4 (2026-12-25, user's decision: the findings of the review of the open PR are fixed in it) — three defects in the same converter, found by three review passes and confirmed by probes on `af6b9b3674` and on #6623's head, and one found while fixing them.
  - `Sum` over a narrow number passed as `object`: the sum was read as the type of the argument. #6623's head gives 301 for `byte` 100 + 100 + 100 + 1, `af6b9b3674` throws `OverflowException` (SQLite, DuckDB, Oracle 11). Now the argument gets the wider type whenever the chain returns `object`.
  - A user-defined clause after `Over()`, or a property of a user-defined interface, left the converter before the refusal of D-2, so a framed chain gave `!!!` or invalid SQL. Now each exit through a member outside `AnalyticFunctions` goes through `LeaveCustomChain`.
  - KEEP lost `DISTINCT`: on Oracle 11 `Sum(short, Distinct).KeepFirst()` gave 17 in place of ORA-30482 on #6623's head; `int` gives 17 on both.
  - KEEP lost the NULLS position of its ORDER BY, for the types this branch converts and for `int` on master.
  - class: exits of `TryConvertAnalyticFunction` that drop a part of the chain, listed in P7 (A-4); values the KEEP builder received and did not use: the modifier and the NULLS position, both used now.
  - standalone effect: the DISTINCT and NULLS loss in KEEP for `int` is on master too. It stays here, because the same builder call gives it to the types this branch converts.
  - re-derives: E-1, E-2, P7 (two rows of A-4), TO-2, TO-3, TO-8, G-01, G-02, G-03, G-05, G-06, G-09. Adds SC-16 to SC-18 and TO-16 to TO-19, and two entries in P10. Unchanged: D-1 to D-4.
  - known limits: a sum over `(object)short` is read as `int`, as a sum over `int` is; `Lag` / `Lead` over `object` without a default give 0 on ClickHouse for a column that is not Nullable, which is the server's answer.
  - conventions: `testing.md` → *Test layout*, *narrowed provider set*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* applied; `test-diff-sweep.ps1` over the tree committed as `c91b07c3a2` against `af6b9b3674`: chains 0, nestedChains 0, narrowedSets 2, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 5, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. `narrowedSets`: the KEEP tests, only Oracle has KEEP. The `throwsGates` are the refusals of the sibling tests, on SQL Server 2008 and Firebird 3; both are in G-01.

## P12 Critic verdict (M/L)

**Current verdict: holds** (round 8)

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

**Round 3 (2026-12-25, `plan-critic` on fable, A-1 only): `weak`.** The refusal fires only on chains that are broken on master, every visitor keeps the error node, no leftover of the removed code. Items:

- O-11 the error was measured only in a projection and a `Where`; other positions could compile the lambda first — accepted: ten more positions measured (A-1), all report the message
- O-12 stale records after A-1 (U-1, U-6, U-9, G-01, G-02, G-09) — accepted: marked or refreshed

**Round 4 (2026-12-25, `plan-critic` on fable, A-2 only): `weak`.** P3, the overload search and the inline window hold. Items:

- O-13 a provider refusal under a widened `Sum` is lost inside `Sql.NoConvert` and the column comes out broken — confirmed on SQLite (`SELECT !!!`), the cause is in `PrepareArguments`; fixed (E-8)
- O-14 no test could see it, because a `Max` in the same query raises the refusal first — accepted: tests with `Sum` / `Average` alone (TO-1, TO-10)
- O-15 nothing separates `NoConvert` from a plain widening — accepted: `ulong` sums above 100 million in TO-1, which overflow `Decimal(18, 10)` on SQL Server
- O-16 no arm for `sbyte`, `ushort`, `Average` over `ulong`; `ulong` in a set operation and DISTINCT — accepted: TO-1 and TO-6 extended; the last two measured by probe
- O-17 `Average` over `ulong` could lose digits; a missed LEFT JOIN row could read as a default — measured, equal to 6.6.0
- O-18 stale records (U-2, P7, P10, G-03) — accepted: refreshed

**Round 5 (2026-12-25, `plan-critic` on fable, the shipped diff of A-2 with E-8): `holds`.** No input found that E-8 makes worse; the three new tests assert what P8 says. Items:

- O-19 Access LibRed runs the window tests and was not in the list of G-01 — confirmed: an MDB file cannot store the `ulong` column of the new test entity; fixed with an Access-only column type, as in `WindowFunctionTestEntity`, and run
- O-20 SAP HANA executes the ROWS query and was not run — open, no server here; named in G-01 and in the PR

**Round 6 (2026-12-25, `plan-critic` on fable, the first form of A-3): `weak`.** Items:

- O-21 the translator rule for a default of another type was tested on SQLite only — the rule is gone (D-4); its replacement runs on every provider with a LAG default
- O-22 the rule also fired for a genuine `object` column and dropped its `ValueConverter` — confirmed by probe (`pa` in place of `a`), and it changed `Sql.Window.Lag` over a `decimal`; removed, `WindowFunctionsMemberTranslator.cs` equals #6623's (D-4)
- O-23 a default in an `object` variable that does not fit the column throws — measured: 6.3.0 throws as well (U-13)
- O-24 the claim about ClickHouse in 6.3.0 was not measured — measured (U-13)
- O-25 no arm with a cache hit for a converted `NTile`, none with NULL — accepted: TO-15
- O-26 the exemption covers `ConvertRemover`, which was never registered — accepted: P7

**Round 7 (2026-12-25, `plan-critic` on fable, the converter form of A-3): `weak`.** No chain that worked on master changes. Items:

- O-27 a `float` default over `int` cast the column to `float`: 16777217 became 16777216 — accepted: `double` is used (E-12), TO-14; `long` with a `double` default is recorded in D-4
- O-28 a `char` column with a number as the default was cast to an integer — accepted: `char` is not a number here (E-12), TO-14
- O-29 no arm for the `long` and `decimal` candidates and for a narrower default — accepted: `LagLeadDefaultNeedsAWiderType`
- O-30 a default that is not a number had no recorded outcome — accepted: U-13 and P10
- O-31 the NULL arm compared a column without NULLs and never built the query from NULL — accepted: TO-15 compares a nullable column, NULL first; same rows and one cache miss, as for the variable without `Sql.NoConvert` (measured)
- O-32 the comment called the table the rule of C# — accepted: reworded

**Round 8 (2026-12-25, `plan-critic` on fable, the final diff of A-3): `holds`.** No pair of types gives a wrong value or an error that D-4 or P10 does not record. Items:

- O-33 the tests cover the `double`, `uint` and `ulong` defaults on SQLite and DuckDB only — measured by the probe of U-14 on ten databases; recorded there
- O-34 a `float` column with an integer default is read as `double` — accepted: D-4
- O-35 two claims were wider than the measurements (Firebird versions, the reverse order of `ulong`) — accepted: narrowed
- O-36 the verdict line and G-09 described the state before A-3 — accepted: refreshed

**Round 9 (2026-12-25, `plan-critic` on fable, the first form of A-4): `weak`.** Items:

- O-37 a user-defined member after the frame, or a user-defined boundary, was not refused, because the pre-pass stops there — accepted: `HasFrame` looks at the whole chain, two arms in TO-3
- O-38 SC-16 claimed KEEP without a test — accepted: TO-19
- O-39 the analyzer's comment denies the builder path that A-4 uses — P10
- O-40 TO-18 is not red → green, and its ClickHouse arm was a prediction — accepted: characterization with a mutation; run on the three ClickHouse drivers
- O-41 the NULLS LAST arm equalled Oracle's default, and `ThenBy` had no arm — accepted: four arms, each the opposite of the default
- O-42 larger seed values on providers that were not run — run, see G-01

**Round 10 (2026-12-25, `plan-critic` on fable, the answers to round 9): `weak`.** Items:

- O-43 `HasFrame` walked through the first argument of a user-defined function into another framed chain and refused the outer one — accepted: it stops at an inner `ToValue`, control test in TO-3

**Round 11 (2026-12-25, `plan-critic` on fable, the final diff of A-4): `holds`.** No objections.
