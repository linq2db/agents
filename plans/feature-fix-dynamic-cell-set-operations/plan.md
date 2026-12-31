# Work plan: feature-fix-dynamic-cell-set-operations — Dynamic columns of different types in set operations

**Tier:** M  ·  **Status:** approved (A-4, which reverses part of D-1, confirmed by the user 2026-12-27)  ·  **Approved-at:** 2026-12-27  ·  **Branch:** feature/fix-dynamic-cell-set-operations
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Tier M: no public API outside `LinqToDB.Internal.*`, nothing under `SqlQuery/` or `Translation/`; a defect fix with a design choice, in a shared builder and two providers (SqlCe, Access LibRed). The builder rule was written and tested on PR #6110 and moves here because it changes `Pivot`, which is on master. Line references are to master `c6f6bb0e5`. "Probe" means public-API queries run on the CI builds of master (`c6f6bb0e5`) and of #6110 (`e9e43a785`, which has E-1 without E-2) on SQLite.MS, DuckDB, SqlCe and Access.LibRed.Accdb, 2026-12-25.

## P1 Problem

Two branches of a set operation can put values of different types under one dynamic column name, because the name is a run-time string: `g.Pivot(…).Cell(rows => rows.Sum(r => r.Amount), name)` in one branch and `rows.Max(r => r.Note)` in the other. Master pairs the two by name into one column. Measured on master:

- `Concat` throws for every pair of cell types without a C# conversion: 14 of the 20 mixed pairs of `int`, `long`, `decimal`, `string`, `DateTime`, on all four databases. `InvalidOperationException: No coercion operator is defined between types 'System.Nullable`1[System.Decimal]' and 'System.String'`.
- `Concat` of numeric types that do convert can return a wrong value, because the shared column has one database type. DuckDB: `int` / `decimal` returns `1.123` for `1.12345678`. DuckDB and Access LibRed: `long` / `double` returns `9007199254740992` for `9007199254740993`; SqlCe returns `…990` for `double` / `long`.
- `Concat` of numeric types can fail in the database: DuckDB `long` / `int` and `long` / `decimal` ("out of range"), SqlCe `long` / `decimal` ("Expression evaluation caused an overflow").
- `Union` and `Intersect` are refused with a message that names neither the cell nor the cause: "Could not decide which construction type to use `query.Select(x => new CellsRow { ... })` to specify projection."

Separately, on SqlCe any set operation that fills a missing `double`, `float` or `ntext` column with NULL fails, dynamic columns or not: `t.Select(x => new Plain { D = x.Dbl }).Concat(t.Select(x => new Plain { I = x.Small }))` throws `SqlCeException: The conversion is not supported. [ Type to convert from (if known) = varbinary, Type to convert to (if known) = float ]`. Keeping cells apart fills columns with NULL, so the first fix would turn working SqlCe `int` / `double` queries into this error.

On Access LibRed, `Sum` over a `Concat` whose branches fill an `int` and a `decimal` member, combined by a conditional, returns 35 instead of 35.5 on master. The first fix would send mixed cells down the same path. The cause is wider than that query: LibRed's `SUM` takes its type from the first value it reads, so `Sum(x => x.Kind == 0 ? 0m : x.Amount)` over a plain table loses the fraction too (A-1).

## P2 Success criteria

- SC-1 `Concat` of two pivots whose cells have no conversion between them returns each branch's own value and type. → TO-1
- SC-2 withdrawn by A-4: cells whose types convert to one another behave as on master, wrong values of P1 included (L-6).
- SC-3 `Union`, `Intersect` and `IntersectAll` over cells without a conversion between their types are refused with a message naming the cell. → TO-3
- SC-4 `Except` and `ExceptAll` over cells of different types return what they return on master. → TO-4
- SC-5 On SqlCe a set operation with a missing `double`, `float` or `ntext` member returns rows, whichever branch lacks it. → TO-5
- SC-6 The SQL of a set operation without mixed-type dynamic columns does not change, except for the NULLs SC-5 names. → TO-6
- SC-7 A cell can still be filtered, ordered, summed and read over a `Concat` of an `int` and a `decimal` pivot. → TO-7
- SC-9 A cell over a `Concat` whose types convert is used in SQL as on master, however it is read (`Get`, indexer, `Sql.Property`, through a CTE). A cell without a conversion can be projected untyped; every other use is refused by its name. → TO-14, TO-15
- SC-8 On Access LibRed, `Sum` over a conditional that is a whole number in one row and a fraction in another keeps the fraction: integer column, literal, captured value, coalesce, arithmetic around it, window `SUM`; dynamic columns or not. → TO-7, TO-9, TO-10

## P3 Constraints & anti-goals

- No public API change. No change to a member that is not a dynamic column.
- Baselines: on every provider no existing file changes for E-1 (measured: the baselines branch of #6110, which carries E-1, only adds files). On SqlCe E-2 adds a cast only to a NULL beside `float`, `real` or `ntext`; such a query fails today, so no passing test has a baseline of it.
- On Access LibRed, E-6 changes the SQL of a `SUM` to a fractional type whose argument has a conditional with an arm that is not surely fractional. Existing LibRed baselines may change; each changed file is read. Microsoft's Access engine, which shares the base visitor, keeps its SQL.
- User-visible delta, all intended: the SQL of a `Concat` with mixed numeric cells changes from one shared column plus a cast in an outer query to a column per branch, without the outer query.
- Not in scope: a set operation over declared members of one CLR type but different database types; `ntext` in bulk copy (#4436), which does not go through `FixSetOperationValues`.
- Not moved here, stays on #6110: merging `T` with `T?` in `MergeProjectionHelper`. Pivot cells are always lifted to nullable, so nothing on master reaches it.

## P4 Unknowns

- U-1 Which pairs does master refuse, and does E-1 make any working pair fail? — resolved-by probe: all 25 ordered pairs × `Concat` / `Except` / `Union` / `Intersect` on four databases. 14 `Concat` pairs throw on master and 0 with E-1. The SqlCe `double` pairs are the only ones that worked and stop working (U-3)
- U-2 Do the numeric pairs, which work on master, need E-1 at all? — resolved-by probe: yes, P1 lists the wrong values and the failures. A shared column cannot hold both types
- U-3 Why does E-1 break SqlCe `int` / `double`? — resolved-by probe: SqlCe types a bare NULL as `varbinary` and has no conversion from it to `float`, `real` or `ntext`. Plain members fail the same way on master. In raw SQL, of 17 column types only these three reject the bare NULL, in either branch and in `UNION` too, and `CAST(NULL AS <type>)` works for all three. With three branches every NULL needs the cast
- U-4 Can a query still use the cell over the `Concat`? — resolved-by probe: filter, order, projection, `Sum`, `Max`, `Distinct`, group sum, arithmetic and `Take` over `int` / `decimal` in both orders give the same rows as master on DuckDB, SQLite and SqlCe. On Access LibRed two of them change (U-5). Over `decimal` / `string` a typed read is sent to the database, which refuses it (DuckDB, LibRed) or compares loosely (SQLite); master refused the whole query. **Corrected by A-3:** this covered typed reads and whole rows. An untyped read (`r.Cells[name]`) in SQL was right on master and wrong with E-1 and E-7 alone
- U-5 Why does LibRed return 35 for `Sum` over `int` / `decimal`, where master returns 35.5? — resolved-by probe: `SUM(IIF(t.S = 0, t.A, t.B))` over a `UNION ALL` whose first branch has a NULL in `B` rounds the second arm on LibRed. The same query over plain members returns 35 on master. No way of writing the NULL helps (six tried); a cast of the integer arm does (`CCur`, `CDbl`: 35.5), as does one around the conditional. linq2db asks for that conversion (`SetOperationBuilder.cs:462`), and `AccessSqlExpressionConvertVisitor.ConvertConversion` (`:516-520`) drops every numeric cast. Microsoft's engine returns 35.5 with and without it
- U-6 Three branches, nested `Concat`, `Except` / `Union` over a mixed `Concat`, a compiled query? — resolved-by probe: same rows as master on DuckDB, SQLite and Access LibRed, and `i + (d + s)`, refused on master, works. On SqlCe not read: its driver crashes natively on `Count()` over such a `Concat`, on master as well, and that ended the run
- U-7 Does SQLite lose precision with E-1? — resolved-by probe: no more than without a set operation. A decimal aggregate read on its own is `1.1234567799999999326843180825` on master too; the old outer cast hid it for one pair
- U-8 Remote context and server databases? — resolved-by probe for part: CI of #6110 ran E-1 with `int` / `decimal` cells on every provider, direct and remote, green, with YDB gated on #3360. `decimal` / `string` and `long` / `double` have run on the four local databases only; G-01 runs TO-1, TO-2, TO-5, TO-7, TO-9 and TO-10 on the server databases, YDB among them, before the push; what YDB refuses is gated on #3360 by its measured error
- U-9 Several cells, a cell without rows, a `Count()` cell, enum and `Average` cells, a child collection beside mixed cells? — resolved-by probe (`probe-multi.cs`, 20 ordered pairs and three child-collection queries on four databases): two years with groups that lack one of them; every pair returns its own branch's values and types. `decimal` / enum throws on master and works; the SqlCe `Average` pairs fail without E-2 (U-3); everything else is the same as on master
- U-10 How is LibRed's `Sum` kept right? — resolved-by user answer, 2026-12-26: D-5
- U-11 Which function does E-6 emit, and does it need a guard for a NULL arm? — resolved-by probe, 2026-12-26 (`probe-u11.cs`, `probe-u11-linq.cs`, `probe-u11-sum.cs`): `CDec` for `decimal`, `CDbl` for `double` and `float`. All three functions return NULL for NULL, so no guard. `CDec(9007199254740993)` is exact, `CCur` throws above 922337203685477, `CDbl` returns …992. The same probes showed where the type comes from: `SUM` keeps the type of the first value, so a literal `0` arm, `Amount ?? 0m` with a NULL first, `mixed + 0`, `SUM(DISTINCT …)` and `SUM(…) OVER ()` are wrong as well, and a captured `0m` throws `InvalidCastException`. `AVG`, `MIN`, `MAX`, and a `SUM` over a column of a derived table or of a `UNION ALL` are right. A cast around the argument cures every wrong shape. LibRed.Ado 11.0.0-rc.1 (the repository pins beta.1) behaves the same

## P5 Decisions

### D-1 — A dynamic column is kept apart only when its two types have no conversion (changed by A-4)

- **chosen:** in `InitializeProjections`, a path ending in a `DynamicColumnInfo` joins `_divergentPaths` when the second branch's type has no C# conversion to the first's, the conversion master asks for. `Concat` then gives each branch its own column, and `Union` / `Intersect` / `IntersectAll` are refused by the existing message that names the member.
- **rejected:** every pair of different types, numeric ones included (the first form, approved 2026-12-26) — two columns have no one value for SQL, and every reader would have to rebuild it. Measured on master against that form (`probe-object.cs`, `probe-readers.cs`): order and group by an untyped cell went from right to silently wrong; NULL tests, equality, `Max`, every member read through a CTE, and `int` / enum reads went from working to an exception.
- **why this:** every pair it touches throws on master, so nothing that works can change.
- **failure mode of the choice:** the wrong values and overflows P1 lists for numeric pairs stay (L-6).

### D-2 — `Except` and `ExceptAll` are left out of the rule

- **chosen:** the rule skips both. Lossy numeric pairs keep master's result, wrong values included (L-3).
- **rejected:** refusing them like `Union` — they work on master for mixed types, and their rows come from the first branch alone, so the CLR type to read is known.
- **why this:** SC-4; refusing them was measured as a regression on an earlier state of #6110.
- **failure mode of the choice:** the database compares the two types its own way. DuckDB refuses `int` / `DateTime`, as on master.

### D-3 — SqlCe casts a NULL only beside `float`, `real` and `ntext`

- **chosen:** `SqlCeSqlOptimizer` overrides `FixSetOperationValues`: after the base pass, a bare NULL in a column of a set operation whose own `ValueType` is `Double`, `Single` or `NText` becomes a cast to that type. The NULL already carries the type: the padding takes it from the other branch (`SetOperationBuilder.cs:701`, `:750`), and the base pass replaces it with the other branch's declared type when there is one (`BasicSqlOptimizer.cs:577`). A `SqlColumn` is followed to its expression.
- **rejected:** `RequiresCastingNullValueForSetOperations => true`, as MySQL does — rewrites the SQL of every SqlCe set operation with a NULL for 14 types that work without it. `WrapColumnExpression` — also casts NULLs outside set operations. A type argument on the base property — changes shipped `Internal` surface for one provider.
- **why this:** smallest change that covers U-3; Informix and Oracle 11 override the same hook for their own set-operation quirks.
- **failure mode of the choice:** a fourth type with the same problem would still fail with the same clear error. 17 types were tried; `rowversion` was not.

### D-4 — The SqlCe fix ships in this PR

- **chosen:** one PR.
- **rejected:** its own PR first — it does stand alone (plain members), but it is about 30 lines in one provider, about set operations as well, and without it E-1 breaks working SqlCe queries, so this PR would have to wait for it.
- **why this:** the PR leaves nothing broken or gated for another one.
- **failure mode of the choice:** two fixes in one PR; the description lists them separately.

### D-5 — LibRed casts the argument of a `SUM` that can be whole in one row and fractional in another

- **chosen:** `AccessLibRedSqlExpressionConvertVisitor.ConvertSqlExtendedFunction` wraps the argument of a `SUM` typed `decimal` / `double` / `float` in `CDec` / `CDbl` when a conditional in it has a non-NULL arm that is not surely fractional (an integer expression, a literal, a parameter, or a negation or function over one of these). That the sum is fixed in this PR was the user's answer of 2026-12-26; the place changed from the arm to the `SUM` after U-11 (A-1).
- **rejected:** casting the integer arm of every conditional (the first form of this decision) — the arm of `cond ? 0m : x` carries no conversion to keep, a nested conditional arrives as `CASE`, and conditionals outside a `SUM` are right without it. Leaving it and gating `Sum` on LibRed — a sum that is right on master would be wrong. Casting every fractional `SUM` — changes far more SQL than the defect needs. Fixing it in the base visitor — Microsoft's engine is right without the cast.
- **why this:** it is where the type is lost, it fixes the plain queries that are wrong on master, and it leaves other SQL alone.
- **failure mode of the choice:** a shape the check does not see as mixed keeps today's result. Raw SQL inside the argument (`Sql.Expr`) is trusted by its declared type. An all-integer conditional summed as `decimal` gets a cast it does not need. The visitor runs twice; the second pass sees `CDec` / `CDbl` and stops.

### D-6 — A cell kept apart can only be projected, untyped (changed by A-4)

- **chosen:** the set operation answers a read of such a cell itself: under SQL flags with a critical error naming the column and both types, for a typed read in a projection with the same exception. So order, group, filter, `Distinct`, operand of another set operation and `Get<T>` are refused whichever way the cell is read. An untyped projection reads each row's own column.
- **rejected:** refusing in `ReadPivotCellAs` — `Sql.Property<object>` does not pass through it. A NULL test per branch — would work, but is a feature; the query can filter each branch before `Concat`.
- **why this:** one place sees every reader; master throws for all these queries.
- **failure mode of the choice:** a cell read through three branches, one of them without a conversion, still throws master's `ArgumentException`; whole rows work.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/SetOperationBuilder.cs:InitializeProjections`, `:MergeProjections` — new local rule `IsDynamicColumnWithoutConversion`, added to the condition that fills `_divergentPaths`; the refusal of D-6; `using LinqToDB.Internal.Mapping`
- E-2 `Source/LinqToDB/Internal/DataProvider/SqlCe/SqlCeSqlOptimizer.cs:FixSetOperationValues` — new override (D-3). It follows a `SqlColumn` to its expression as `CorrelateValueTypes` does
- E-3 `Tests/Linq/Linq/PivotDynamicTests.cs` — tests of TO-1 to TO-4, TO-7 and TO-8; three of them are moved from #6110
- E-4 `Tests/Linq/Linq/ConcatUnionTests.cs` — tests of TO-5 and TO-9; `Tests/Linq/Linq/AggregationTests.cs` — tests of TO-10
- E-5 `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — the `override` lines of E-2 and E-6
- E-6 `Source/LinqToDB/Internal/DataProvider/Access/AccessLibRedSqlExpressionConvertVisitor.cs:ConvertSqlExtendedFunction` — new override (D-5, U-11). One pass over the argument returns both answers, is it fractional and is it mixed, so nested functions and arithmetic stay linear
- E-7 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuildVisitor.cs:VisitConditional`, `:ReadPivotCellAs` — the conditional between the two columns of such a cell stays a conditional; a cell read passes the refusal on, or projects the conditional. `HasConversion` becomes `internal` for E-1
- E-8 withdrawn by A-4.

## P7 Impact map

- `Source/LinqToDB/Internal/Linq/Builder/SetOperationBuilder.cs:658` — the only writer of `_divergentPaths` — covered by E-1
- `Source/LinqToDB/Internal/Linq/Builder/SetOperationBuilder.cs:134,155,369,375` — its readers (`IsKeptApart`, `DescribeDivergentMembers`, `BranchesReadTheSameWay`). They key on the path, so a dynamic path behaves as a declared one; the message prints `Cells.Y2000` (measured) — covered by E-1
- `Source/LinqToDB/Internal/Linq/Builder/SetOperationBuilder.cs:440` — the refusal, shared by all non-`Concat` operations. `Union` and `Intersect` over mixed cells already threw `LinqToDBException` here with the other text; no test on master asserts the old text for a pivot — covered by E-1
- Producers of a path that ends in a `DynamicColumnInfo`: `PivotExpander.cs` (cells), a hand-written `[DynamicColumnsStore]` initializer, `MemberHelper.cs:150` and `ExpressionBuilder.SqlBuilder.cs:1388`, `:1627`. A hand-built initializer with `decimal` / `string` throws on master and works with E-1, `decimal` / `int` works on both (`probe.cs`, "row Concat") — covered by E-1
- `UnpivotBuilder.cs`, `ExpressionBuildVisitor.cs`, `ParametersContext.cs`, `ExpressionBuilder.SqlBuilder.cs` — other files that mention `DynamicColumnInfo`; none fills or reads `_divergentPaths` — out-of-scope
- `Source/LinqToDB/Internal/SqlProvider/BasicSqlOptimizer.cs:601` — base of E-2, called once from `Finalize` (`:76`); overridden by Informix and Oracle 11. Unchanged — covered by E-2
- `RequiresCastingNullValueForSetOperations` — set by MySQL only; unchanged — out-of-scope
- `SqlCeSqlExpressionConvertVisitor.ConvertConversion` — sees the new cast later; it has arms for `UInt64`, `Date`, `Time` and `DateTime`, none for the three types — covered by E-2
- Remote context: `Finalize` runs on the client while the query is built (`QueryRunner.cs:284`, `ExpressionBuilder.cs:665`), with the provider's optimizer, so the statement is sent with the cast in it. `SqlCastExpression` is an existing node that the base pass already puts there for literals and parameters — covered by E-2
- `Source/LinqToDB/Internal/DataProvider/Access/AccessSqlBuilderBase.cs:53` — writes a missing decimal as `IIF(False, 0, NULL)`, an integer NULL. Correct on Microsoft's engine for every shape tried (U-5) — out-of-scope
- `Source/LinqToDB/Internal/DataProvider/Access/AccessSqlExpressionConvertVisitor.cs:498` (`ConvertConversion`) — drops every numeric cast (`:516-520`) for both engines; unchanged. So an arm converted from an integer reaches E-6 with its integer type — covered by E-6
- `AccessSqlExpressionConvertVisitor.cs:426` (`ConvertCoalesce`) — turns a coalesce into a conditional, so `intColumn ?? decimalValue` reaches E-6 with mixed arms — covered by E-6, TO-10
- LibRed baselines with a `SUM` over a conditional — may change; read from the CI baselines — covered by E-6
- `AggregateFunctionsMemberTranslatorBase.cs:343`, `WindowFunctionsMemberTranslator` — build `SUM` as `SqlExtendedFunction`, the only node E-6 reads. — covered by E-6
- `Sql.Ext.Sum(x).ToValue()` without `Over` stays on the legacy text pipeline (`LegacyMemberConverterBase.cs:509-512`), which builds no such node — out-of-scope, L-5
- `AggregateFunctionsMemberTranslatorBase` puts a filtered aggregate's condition into the argument as `CASE WHEN … THEN x END`. Its other arm is NULL, so a filtered or pivoted `Sum` of a fractional column gets no cast — covered by E-6
- PR #6110 — carries E-1 and three of the tests; after this PR it merges master and drops them — deferred: done on #6110

## P8 Test obligations

- TO-1 `Concat` of a `decimal` and a `string` cell under one name, in both branch orders, with two years and a group that has no row in one of them: each row has its own branch's value and CLR type — providers: all (`[DataSources]`), YDB gated on #3360 only after its refusal is measured — proof: red→green
- TO-2 withdrawn by A-4.
- TO-3 `Union`, `Intersect`, `IntersectAll` of a `decimal` and a `string` cell: `LinqToDBException` whose message has `store 'Cells.Y2000' in different terms` — providers: SQLite, direct and remote (thrown before SQL is built) — proof: red→green on the message
- TO-4 `Except` and `ExceptAll` of a `decimal` and a `string` cell: the first branch's row comes back as `decimal` — providers: SQLite, direct and remote — proof: control; mutation: remove the `Except` condition from E-1
- TO-5 `Concat` and `Union` where one branch lacks a member, for `double`, `float` and an `ntext` string (`ntext` with `Concat` only, SqlCe has no `UNION` over it), missing in the first and in the second branch. Plus, for `double`: three branches with the member in one of them; the member filled by `Average`; an explicit `D = null`; the branch without it wrapped in `Take`; a nested set operation whose both inner branches lack it — providers: all for `double` and `float`, SqlCe for `ntext` — proof: red→green on SqlCe
- TO-6 no existing baseline changes on any provider apart from SqlCe NULL casts beside the three types and the LibRed `SUM` arguments of SC-8 — providers: all, read from the CI baselines — proof: characterization
- TO-7 over a `Concat` of an `int` and a `decimal` cell with a binary-exact fraction (10.5): filter by `> 10.7`, `Max`, `Sum` and projection of `Get<decimal?>` — providers: all (`[DataSources]`), YDB as TO-1 — proof: characterization on the databases measured in U-4; mutation: without E-6, `Sum` must fail on LibRed
- TO-8 `Concat` of an `int` and a `decimal` cell, each branch read on its own (`ConcatReadsEachBranchCells`, moved from #6110) — providers: all (`[DataSources]`), YDB gated on #3360 — proof: characterization, green on master
- TO-9 `Sum` over a `Concat` of plain members, an `int` in one branch and a `decimal` in the other, read through a conditional, with a NULL in the integer arm of one row: 35.5 — providers: all (`[DataSources]`); red on master on LibRed (35) — proof: red→green
- TO-10 `Sum` over a plain table whose first row is whole and a later one fractional: integer column, `int ?? decimal`, literal, `decimal ?? 0m`, captured value, nested conditional, arithmetic, negation and `Abs` around it and inside its arm, `double` — providers: all (`[DataSources]`); and a window, a group, a filtered and a distinct `Sum` of the same on LibRed (accdb and mdb) with SQLite as the control. Red on master on LibRed — proof: red→green; mutations: treat a literal as fractional, do not read through a negation, do not read a function's arguments; the matching cases must fail. Under "no cast" TO-7 stays green with the decimal branch first, because the first value is then a fraction
- TO-11 an untyped cell projected over a `Concat` of a text and a number, text first and second: each row has its own branch's type — providers: all (`[DataSources]`) — proof: red→green; mutations: one shared `CASE`, projection refused too
- TO-12 withdrawn by A-4.
- TO-13 merged into TO-15.
- TO-14 `UntypedMixedNumericCellIsOneValueInSql`: an untyped cell over `decimal` and `int`, with NULLs: NULL tests, equality, order (indexer and `Sql.Property`), group sizes, `Distinct`, `Concat` of two projections, `Max` — providers: all (`[DataSources]`) — proof: characterization, green on master; mutation: numbers kept apart
- TO-15 `NumberAndTextCellIsRefusedAsOneValue`: filter, order (indexer and `Sql.Property`), group, `Distinct`, `Concat` of projections, typed reads, in both branch orders — providers: SQLite, DuckDB, direct and remote — proof: red→green on the message; mutations: SQL not refused, typed read not refused

## P9 Verification gates

- G-01: run of 2026-12-27. Local (SQLite, DuckDB, SqlCe, LibRed accdb and mdb, ACE; direct and remote): 316 of 322, master 142; the other six are #6864 (remote Access), red on master too. `MixedNumericCellsCanBeQueriedOverConcat` is split by branch order for that reason, and the `int`-first half is gated on it. All 11 mutations caught. `PivotDynamicTests` and `ConcatUnionTests` on SQLite: 751 of 751. PostgreSQL 18, SQL Server 2022, MySQL, Oracle 19, Firebird 5, DB2, Informix, Sybase, ClickHouse: 32 of 32 each. YDB: 14 of 32 refused, gated on #3360 (`Uncompatible member`) and #5591 (`Implicit decimal cast would narrow the range`); the gates pass, 0 of 32 red. Release builds netstandard2.0 and tests net10.0: pass. Probes: no query over convertible cells differs from master on DuckDB, SqlCe, SQLite and LibRed
- G-02: — (pending)
- G-03: — (pending) only an `Internal` override (E-5)
- G-04: — (pending)
- G-05: — (pending)
- G-06: — (pending)
- G-07: — (pending)
- G-08: — (pending)
- G-09: — (pending)

## P10 Adjudicated

- L-1 withdrawn: LibRed's `Sum` is fixed here, D-5.
- L-2 withdrawn by A-2: a typed read of a cell that one branch cannot convert to that type is refused by the cell's name.
- L-3 `Except` and `ExceptAll` over mixed types behave as on master (D-2): types the database cannot compare fail there, and `long` / `double` returns 9007199254740992 for 9007199254740993 on DuckDB and Access LibRed, because the first branch is still read through a shared column.
- L-4 `Count()` over a `Concat` of grouped queries crashes the SqlCe driver natively, on master too. The new tests do not use it.
- L-5 On LibRed `Sql.Ext.Sum(x).ToValue()` without `Over`, or with a chain method `LegacyMemberConverterBase.cs:498-502` does not know, keeps today's result over a mixed conditional: it is rendered from a text template that the convert visitor cannot read. LINQ `Sum` and `Sql.Window.Sum` are fixed.
- L-6 Numeric cells of different types behave as on master, the values listed in P1 included. That needs a common column type, not two columns.

## P11 Amendments

- A-1 (2026-12-26, before the first source edit) D-5 and E-6 moved from the integer arm of a conditional to the argument of `SUM`. Trigger: U-11's probe. `SUM(IIF(Kind = 0, 0, Amount))` is wrong on LibRed and has no arm conversion to keep, so the first form would have left ordinary `Sum(x => cond ? 0m : x.Amount)` wrong. SC-8, P3, P7, TO-6 widened to match; TO-10 is new.
- A-2 (2026-12-26, after the first full run) E-7, E-8 and TO-11 to TO-13 are new; L-2 withdrawn. Trigger: TO-7 was red on every provider. `Cells.Get<decimal?>` over `decimal` + `int` returned 10 for 10.5 where master is right: the cell was resolved as `object`, which put both columns in one `CASE` typed by the wrong arm. U-4 had measured whole rows only. The same run closed the captured-value question (P12 round 2, item 2): it passes on LibRed with E-6. `probe-mixed2.cs` adds the shapes: text beside a number was a server error, or a silent 0 on SQLite, and three branches threw `ArgumentException` on master as well.
- A-3 (2026-12-27, after the second full run) D-6, SC-9, TO-14 and TO-15 are new; E-7 widened. Trigger: `probe-object.cs`, written because a mutation of the object read survived. Over `decimal` + `int`, `OrderBy(r.Cells[x])` and `GroupBy(r.Cells[x])` used the two columns as two keys and returned a wrong order and wrong groups without an error; a NULL test, equality and `Max` threw; `Distinct` returned two NULL rows. All were right on master. Whole rows (`probe-rows.cs`) are the same as on master.
- A-4 (2026-12-27) D-1 narrowed to types without a conversion, D-6 replaced, SC-2, E-8, TO-2 and TO-12 withdrawn. Trigger: critic round 3 and `probe-readers.cs` on master. The per-reader repair of A-2 and A-3 covered `Get` and the indexer only; `Sql.Property<object>`, reads through a CTE and `int` / enum cells still went from right to wrong or to an exception. The earlier form is kept as `setop-fix-numeric-apart.patch` in the scratch folder.

## P12 Critic verdict

**Round 1 (2026-12-25, fable): weak.** No refutation; the plan's numbers match the logs. D-1 and D-4 hold.

1. major — L-1 accepted a sum that goes from right to wrong without trying a cast of the arm. **Confirmed by probe**: the cast fixes it, and the reason given in L-1 was wrong. → U-5, D-5, TO-7 asserts `Sum`.
2. minor — `Except` reads `long` / `double` wrongly, so D-2's reason was false for the value. → D-2, L-3.
3. minor — D-3 did not say how the type is read; TO-5 covered stored columns only. → D-3, TO-5.
4. lead — NULL cells, several cells, `Count()` and eager loading unprobed. **Probed, nothing found** → U-9, TO-1.
5. lead — server databases unmeasured. → U-8: a run before the push.
6. nit — producers of E-1's input. → P7, TO-8.
7. nit — the SqlCe baseline claim rested on a property. Searched on baselines master: `ConcatUnionTests` and `ObjectCastSetOperationTests` name none of the three types in a declaration or cast. A NULL's type is not visible in the SQL, so CI's baselines stay the proof.
8. nit — E-5 is certain. → E-5.

E-6 and TO-9 were added after this round, from the user's answer to D-5, and changed by A-1. Round 2 reads them.

**Round 2 (2026-12-26, fable; D-5, E-6, U-11 and the written code): weak.** No refutation; E-1, E-2 and E-6 do what the plan says.

1. minor — negation and one-argument functions hid an integer arm. **Confirmed by probe** (`probe-critic2.cs`): `-Small`, `Abs`, `Round`, inside an arm and around the conditional, all lose the fraction and the cast cures all. → E-6 reads through both; TO-10, two mutations.
2. lead — the cast was unmeasured for a parameter arm. Raw SQL with a `decimal` parameter is right with and without it; the exception of master's LINQ query is not explained. → TO-10's captured value passes on both LibRed files with E-6 (run of 2026-12-26).
3. lead — only accdb was probed. → mdb added to the run.
4. minor — YDB will refuse more of the new tests than the one gated. → U-8, G-01.
5. minor — group, filtered, distinct and function shapes had no test. → TO-10. A fractional factor outside the conditional (`mixed * Amount`) needs no cast: right without it in the probe.
6. nit — `DataType.Text` on SqlCe is read as `ntext`. → E-2 casts to `ntext` for it as well; TO-5.
7. nit — L-5 understated, and TO-7's filter value drifted. → both corrected.

**Round 3 (2026-12-27, fable; A-2, A-3, D-6, E-7, E-8): refuted.**

1. major — `Sql.Property<object>` does not reach `ReadPivotCellAs`. **Confirmed by probe.** → A-4.
2. major — a CTE loses the path the check keys on. **Confirmed by probe**, as an exception for every member read rather than a wrong value. → A-4.
3. minor — the added cast to the schema's `decimal` can overflow. **Confirmed on SqlCe** for 1000000000 beside a `decimal`; master overflows with the `decimal` branch first, not with the `int` first. → A-4, no cast is added.
4. minor — `int` / enum reads work on master. **Confirmed by probe.** → A-4.
5. minor — E-8 reached members that are not dynamic columns. → withdrawn.
6. minor — YDB gates. → U-8, G-01.
