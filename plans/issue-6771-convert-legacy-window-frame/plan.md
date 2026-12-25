# Work plan: issue-6771-convert-legacy-window-frame — Convert framed legacy window chains to Sql.Window

**Tier:** L  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** issue/6771-convert-legacy-window-frame
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Base: `origin/master` c6f6bb0e53 with the head 68160417cc of [#6623](https://github.com/linq2db/linq2db/pull/6623) merged in (A-2); first written on `origin/master` b33ea1ec86 (prototype measured on 71cab9a256). Issue: [#6771](https://github.com/linq2db/linq2db/issues/6771), regression of [#5468](https://github.com/linq2db/linq2db/pull/5468) (6.4.0). Tier L: `Source/LinqToDB/**/Translation/**`. User decision (2026-12-25): the tree is transformed fully to the new form, so the converter is fixed and the removed `[Sql.Extension]` frame attributes are not restored.

## P1 Problem

A `Sql.Ext` window chain with a frame renders an empty column when `LegacyMemberConverterBase.TryConvertAnalyticFunction` does not convert it. `Sql.Ext.Max(r.D).Over().OrderBy(r.Id).Rows.Between.UnboundedPreceding.And.CurrentRow.ToValue()` over a `DateTime` gives `SELECT FROM [Row] [r] ORDER BY [r].[Id]` and a syntax error on master and in 6.6.0; 6.3.0 gives `MAX([r].[D]) OVER(ORDER BY [r].[Id] ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)` (measured with the NuGet packages).

Mechanism: the converter returns null, the chain goes to the old extension pipeline, and `ExtensionAttribute.BuildFunctionsChain` stops at `Rows` / `Range`, whose attributes #5468 removed, so only the empty `ToValue()` extension is rendered.

Two sets of chains with a frame are not converted (measured by calling the converter for every `Sql.Ext` function over 25 types): `Sum` / `Average` / `Min` / `Max` over a type for which `Sql.Window` has no overload (dates, `string`, `char`, `bool`, `Guid`, enums, unsigned integers, `sbyte`; for `Sum` also `short` and `byte`), and user-defined `[Sql.Extension]` functions.

Related symptom, same cause (measured on SQLite): without a frame the old pipeline renders the first set, but marks the column as an aggregate, and the query loses its own `ORDER BY`: `table.OrderBy(r => r.Id).Select(r => Sql.Ext.Max(r.DN).Over().PartitionBy(r.B).ToValue())` has no `ORDER BY` on master and returns rows in another order. `Sql.Ext.Max` over `int` keeps it. With paging the result is wrong: `OrderByDescending(r => r.Id).Select(r => Sql.Ext.Max(r.S).Over().OrderBy(r.Id).ToValue()).Take(2)` returns `s1,s2` on master and `s3,s2` after the conversion. A comparison with a parameter also ignores the column's `ValueConverter` and finds nothing.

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

## P9 Verification gates

- G-01: pass — run after A-2 on SQLite, DuckDB, PostgreSQL 16, SQL Server 2022, MySQL 8, MariaDB 11, Firebird 5, ClickHouse (three drivers), Oracle 23, DB2, Informix, YDB, Access LibRed (Accdb and Mdb) and the SQL Server 2008 dialect on a 2022 server, direct and LinqService. Unverified: Firebird 3 (no database file in the local container) and SAP HANA.
  - TO-1, TO-6: `LegacyAnalytic_RowsFrameOverTypeWithoutOverload`, `LegacyAnalytic_RowsFrameOverNarrowNumber`; mutation: a plain conversion in place of `Sql.NoConvert` — the second goes red on SQL Server 2022 (arithmetic overflow)
  - TO-2: `LegacyAnalytic_RangeFrameOverTypeWithoutOverload`
  - TO-3: `LegacyAnalytic_FrameOverCustomFunction`
  - TO-5: `LegacyAnalytic_TypeWithoutOverloadKeepsQueryOrder`
  - TO-7: the whole `Tests.Linq` suite on SQLite.MS, 16050 cases in four processes: 8 failures, all passing on a filled database with and without E-8 (7 tests without a provider argument that do not wait for `CreateDatabase`, or `TruncateIdentityTest`); `AnalyticTests` and `WindowFunctionsTests` on DuckDB and ClickHouse; `ExtensionAnalyticFunctionOverASecondPrecisionColumnIsCoerced` on ClickHouse
  - TO-8: `LegacyAnalytic_FrameOverTypeWithoutSum`
  - TO-9: `LegacyAnalytic_TypeWithoutOverloadInSetOperation`
  - TO-10: `LegacyAnalytic_KeepOverTypeWithoutOverload`, `LegacyAnalytic_KeepOverNarrowNumber`; mutation: E-8 reverted — the second goes red on SQLite and SQL Server 2022
  - TO-11: `UntranslatableArgumentIsReported`; mutation: E-8 reverted — red on SQLite and SQL Server 2022
  - `test-diff-sweep.ps1` on the tree committed as `dbb1c5e26`, over #6623's head: 0 `chains`, 1 `nestedChains`, 1 `localModels` (both from master), 8 `throwsGates`; the full list is in the conventions line of A-2 in P11
- G-02: pass — the SQL of 8326 baseline files of the G-01 runs against baselines master `4de41bbd8a3`: 8143 equal, 179 new (tests of this branch, of #6623 and one of master), 4 changed: the test of E-7 on three ClickHouse drivers, and `ParameterTestsNullable`, which depends on the machine's time zone.
- G-03: pass — two internal constants in `PublicAPI.Unshipped.txt`; Release builds with `RunApiAnalyzersDuringBuild=true` are clean.
- G-04: n/a — no shipped member changes.
- G-05: pass — after A-2: Release build with analyzers of `LinqToDB` net462 and netstandard2.0 and of `Tests/Linq` net10.0, 0 warnings.
- G-06: pass — diff read, only added or directly affected lines.
- G-07: pass — nothing under `Tests/Tests.Playground`.
- G-08: pass — no change to the SQL AST, `IDataProvider` or translator interfaces.
- G-09: pass — covers: A-2. Adversarial read (`plan-critic`, round 5) of the diff over `85a707bffe` before it was committed as `cc4430f04` and `dbb1c5e26`, E-8 and the tests included: `holds`. Only its own item O-19, a column type for Access in a test entity, was added after the read.

## P10 Adjudicated (M/L)

- A user-defined function with a frame is refused (D-2, A-1).
- `Sum` / `Average` with a frame over a type that `Sql.Window` cannot take is refused (A-2).
- `Sql.Ext.Min/Max/Sum/Average` with `Distinct` over the first set now meets the DISTINCT gate, as `int` does since 6.4.0. Most servers reject DISTINCT in OVER (measured: SQLite).
- A user-defined `IsAggregate` function **without** a frame still loses the query's ORDER BY, as in 6.3.0 and on master (measured). It stays on the old pipeline.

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

## P12 Critic verdict (M/L)

**Current verdict: holds** (round 5)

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
