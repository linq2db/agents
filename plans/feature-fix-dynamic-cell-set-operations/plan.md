# Work plan: feature-fix-dynamic-cell-set-operations — Dynamic columns of different types in set operations

**Tier:** M  ·  **Status:** draft  ·  **Approved-at:** — (design approved by the user 2026-12-26; set when U-11 is resolved)  ·  **Branch:** feature/fix-dynamic-cell-set-operations
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Tier M: no public API outside `LinqToDB.Internal.*`, nothing under `SqlQuery/` or `Translation/`; a defect fix with a design choice, in a shared builder and two providers (SqlCe, Access LibRed). The builder rule was written and tested on PR #6110 and moves here because it changes `Pivot`, which is on master. Line references are to master `c6f6bb0e5`. "Probe" means public-API queries run on the CI builds of master (`c6f6bb0e5`) and of #6110 (`e9e43a785`, which has E-1 without E-2) on SQLite.MS, DuckDB, SqlCe and Access.LibRed.Accdb, 2026-12-25.

## P1 Problem

Two branches of a set operation can put values of different types under one dynamic column name, because the name is a run-time string: `g.Pivot(…).Cell(rows => rows.Sum(r => r.Amount), name)` in one branch and `rows.Max(r => r.Note)` in the other. Master pairs the two by name into one column. Measured on master:

- `Concat` throws for every pair of cell types without a C# conversion: 14 of the 20 mixed pairs of `int`, `long`, `decimal`, `string`, `DateTime`, on all four databases. `InvalidOperationException: No coercion operator is defined between types 'System.Nullable`1[System.Decimal]' and 'System.String'`.
- `Concat` of numeric types that do convert can return a wrong value, because the shared column has one database type. DuckDB: `int` / `decimal` returns `1.123` for `1.12345678`. DuckDB and Access LibRed: `long` / `double` returns `9007199254740992` for `9007199254740993`; SqlCe returns `…990` for `double` / `long`.
- `Concat` of numeric types can fail in the database: DuckDB `long` / `int` and `long` / `decimal` ("out of range"), SqlCe `long` / `decimal` ("Expression evaluation caused an overflow").
- `Union` and `Intersect` are refused with a message that names neither the cell nor the cause: "Could not decide which construction type to use `query.Select(x => new CellsRow { ... })` to specify projection."

Separately, on SqlCe any set operation that fills a missing `double`, `float` or `ntext` column with NULL fails, dynamic columns or not: `t.Select(x => new Plain { D = x.Dbl }).Concat(t.Select(x => new Plain { I = x.Small }))` throws `SqlCeException: The conversion is not supported. [ Type to convert from (if known) = varbinary, Type to convert to (if known) = float ]`. Keeping cells apart fills columns with NULL, so the first fix would turn working SqlCe `int` / `double` queries into this error.

On Access LibRed, `Sum` over a `Concat` whose branches fill an `int` and a `decimal` member, combined by a conditional, returns 35 instead of 35.5 on master. The first fix would send mixed cells down the same path.

## P2 Success criteria

- SC-1 `Concat` of two pivots whose cells have no conversion between them returns each branch's own value and type. → TO-1
- SC-2 `Concat` of two pivots with different numeric cell types returns each value unchanged. → TO-2
- SC-3 `Union`, `Intersect` and `IntersectAll` over cells of different types are refused with a message naming the cell. → TO-3
- SC-4 `Except` and `ExceptAll` over cells of different types return what they return on master. → TO-4
- SC-5 On SqlCe a set operation with a missing `double`, `float` or `ntext` member returns rows, whichever branch lacks it. → TO-5
- SC-6 The SQL of a set operation without mixed-type dynamic columns does not change, except for the NULLs SC-5 names. → TO-6
- SC-7 A cell can still be filtered, ordered, summed and read over a `Concat` of an `int` and a `decimal` pivot. → TO-7
- SC-8 On Access LibRed, `Sum` over a conditional with an integer and a fractional arm keeps the fraction, dynamic columns or not. → TO-7, TO-9

## P3 Constraints & anti-goals

- No public API change. No change to a member that is not a dynamic column.
- Baselines: on every provider no existing file changes for E-1 (measured: the baselines branch of #6110, which carries E-1, only adds files). On SqlCe E-2 adds a cast only to a NULL beside `float`, `real` or `ntext`; such a query fails today, so no passing test has a baseline of it.
- On Access LibRed, E-6 changes the SQL of a conditional that has an integer arm converted to a fractional type. Existing LibRed baselines may change; each changed file is read. Microsoft's Access engine, which shares the base visitor, keeps its SQL.
- User-visible delta, all intended: the SQL of a `Concat` with mixed numeric cells changes from one shared column plus a cast in an outer query to a column per branch, without the outer query.
- Not in scope: a set operation over declared members of one CLR type but different database types; `ntext` in bulk copy (#4436), which does not go through `FixSetOperationValues`.
- Not moved here, stays on #6110: merging `T` with `T?` in `MergeProjectionHelper`. Pivot cells are always lifted to nullable, so nothing on master reaches it.

## P4 Unknowns

- U-1 Which pairs does master refuse, and does E-1 make any working pair fail? — resolved-by probe: all 25 ordered pairs × `Concat` / `Except` / `Union` / `Intersect` on four databases. 14 `Concat` pairs throw on master and 0 with E-1. The SqlCe `double` pairs are the only ones that worked and stop working (U-3)
- U-2 Do the numeric pairs, which work on master, need E-1 at all? — resolved-by probe: yes, P1 lists the wrong values and the failures. A shared column cannot hold both types
- U-3 Why does E-1 break SqlCe `int` / `double`? — resolved-by probe: SqlCe types a bare NULL as `varbinary` and has no conversion from it to `float`, `real` or `ntext`. Plain members fail the same way on master. In raw SQL, of 17 column types only these three reject the bare NULL, in either branch and in `UNION` too, and `CAST(NULL AS <type>)` works for all three. With three branches every NULL needs the cast
- U-4 Can a query still use the cell over the `Concat`? — resolved-by probe: filter, order, projection, `Sum`, `Max`, `Distinct`, group sum, arithmetic and `Take` over `int` / `decimal` in both orders give the same rows as master on DuckDB, SQLite and SqlCe. On Access LibRed two of them change (U-5). Over `decimal` / `string` a typed read is sent to the database, which refuses it (DuckDB, LibRed) or compares loosely (SQLite); master refused the whole query
- U-5 Why does LibRed return 35 for `Sum` over `int` / `decimal`, where master returns 35.5? — resolved-by probe: `SUM(IIF(t.S = 0, t.A, t.B))` over a `UNION ALL` whose first branch has a NULL in `B` rounds the second arm on LibRed. The same query over plain members returns 35 on master. No way of writing the NULL helps (six tried); a cast of the integer arm does (`CCur`, `CDbl`: 35.5), as does one around the conditional. linq2db asks for that conversion (`SetOperationBuilder.cs:462`), and `AccessSqlExpressionConvertVisitor.ConvertConversion` (`:516-520`) drops every numeric cast. Microsoft's engine returns 35.5 with and without it
- U-6 Three branches, nested `Concat`, `Except` / `Union` over a mixed `Concat`, a compiled query? — resolved-by probe: same rows as master on DuckDB, SQLite and Access LibRed, and `i + (d + s)`, refused on master, works. On SqlCe not read: its driver crashes natively on `Count()` over such a `Concat`, on master as well, and that ended the run
- U-7 Does SQLite lose precision with E-1? — resolved-by probe: no more than without a set operation. A decimal aggregate read on its own is `1.1234567799999999326843180825` on master too; the old outer cast hid it for one pair
- U-8 Remote context and server databases? — resolved-by probe for part: CI of #6110 ran E-1 with `int` / `decimal` cells on every provider, direct and remote, green, with YDB gated on #3360. `decimal` / `string` and `long` / `double` have run on the four local databases only; G-01 runs TO-1, TO-2 and TO-7 on the server databases before the push
- U-9 Several cells, a cell without rows, a `Count()` cell, enum and `Average` cells, a child collection beside mixed cells? — resolved-by probe (`probe-multi.cs`, 20 ordered pairs and three child-collection queries on four databases): two years with groups that lack one of them; every pair returns its own branch's values and types. `decimal` / enum throws on master and works; the SqlCe `Average` pairs fail without E-2 (U-3); everything else is the same as on master
- U-10 How is LibRed's `Sum` kept right? — resolved-by user answer, 2026-12-26: D-5
- U-11 Which function does E-6 emit, and does it need a guard for a NULL arm? — `CCur` and `CDbl` both gave 35.5; `CCur` keeps four decimals and has a limited range, so a large `long` can overflow, and `CDbl` is inexact above 2^53. A NULL arm was not probed; the base visitor guards `CStr` and `CDate` with an `IS NULL` conditional — OPEN, first implementation step: probe on LibRed before E-6 is written

## P5 Decisions

### D-1 — A dynamic column whose branches differ in type is kept apart, numeric types included

- **chosen:** in `InitializeProjections`, a path ending in a `DynamicColumnInfo` whose two placeholders differ in type (ignoring nullability) joins `_divergentPaths`. `Concat` then gives each branch its own column, and `Union` / `Intersect` / `IntersectAll` are refused by the existing message that names the member.
- **rejected:** only pairs without a conversion — leaves the wrong values of P1 and the DuckDB / SqlCe overflows. Widening to a common type — there is none for `decimal` / `string` or `long` / `double`, and the cell would come back as a type neither branch wrote. Refusing `Concat` too — #6110 and pivots need it, and `Concat` reads a row at a time, so it can be answered correctly.
- **why this:** the mechanism exists (durations in different units use it) and is proven on every provider by CI of #6110.
- **failure mode of the choice:** a `Concat` with mixed cells sends one more column per mixed cell. A path that does not end in `DynamicColumnInfo` keeps master's behaviour. LibRed's `Sum` needs E-6 (D-5).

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

### D-5 — LibRed keeps the numeric conversion of an integer arm of a conditional

- **chosen:** `AccessLibRedSqlExpressionConvertVisitor` keeps the conversion of an integer arm of a conditional to a fractional type, which the Access base visitor drops. Chosen by the user on 2026-12-26.
- **rejected:** leaving it and gating `Sum` on LibRed with a new issue — a sum that is right on master would be wrong until that issue is fixed. Keeping every numeric cast — changes far more SQL than the measured defect needs. Fixing it in the base visitor — Microsoft's engine is right without the cast.
- **why this:** it also fixes the plain-member query that is wrong on master (U-5).
- **failure mode of the choice:** the emitted function limits range or precision (U-11). The visitor converts children first, so the arm's cast is already gone when the conditional is converted: the rule has to see the arms before they are visited. It also runs twice, so its output must not be wrapped again.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/SetOperationBuilder.cs:InitializeProjections` — new local rule `IsDynamicColumnOfDifferentTypes`, added to the condition that fills `_divergentPaths`; `using LinqToDB.Internal.Mapping`
- E-2 `Source/LinqToDB/Internal/DataProvider/SqlCe/SqlCeSqlOptimizer.cs:FixSetOperationValues` — new override (D-3). It follows a `SqlColumn` to its expression as `CorrelateValueTypes` does
- E-3 `Tests/Linq/Linq/PivotDynamicTests.cs` — tests of TO-1 to TO-4 and TO-7; three of them are moved from #6110
- E-4 `Tests/Linq/Linq/ConcatUnionTests.cs` — test of TO-5
- E-5 `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — the `override` line of E-2; Informix and Oracle 11 have theirs in `PublicAPI.Shipped.txt`. Also the line of E-6 when it is an override
- E-6 `Source/LinqToDB/Internal/DataProvider/Access/AccessLibRedSqlExpressionConvertVisitor.cs` — keep the conversion of an integer arm of a conditional to a fractional type (D-5, U-11)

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
- `Source/LinqToDB/Internal/DataProvider/Access/AccessSqlExpressionConvertVisitor.cs:498` (`ConvertConversion`) — drops every numeric cast (`:516-520`) for both engines; unchanged, LibRed overrides around it — covered by E-6
- `AccessSqlExpressionConvertVisitor.cs:426` (`ConvertCoalesce`) — turns a coalesce into a conditional, so `intColumn ?? decimalValue` can reach E-6 with mixed arms — covered by E-6, probed with U-11
- LibRed baselines with a conditional of mixed numeric arms — may change; read from the CI baselines — covered by E-6
- PR #6110 — carries E-1 and three of the tests; after this PR it merges master and drops them — deferred: done on #6110

## P8 Test obligations

- TO-1 `Concat` of a `decimal` and a `string` cell under one name, in both branch orders, with two years and a group that has no row in one of them: each row has its own branch's value and CLR type — providers: all (`[DataSources]`), YDB gated on #3360 only after its refusal is measured — proof: red→green
- TO-2 `Concat` of a `long` cell of 9007199254740993 and a `double` cell of 0.5, in both branch orders: the `long` comes back exactly — providers: all (`[DataSources]`); red on master on DuckDB, SqlCe and Access LibRed. Native Access has no 64-bit column (testing.md), so the value needs another source there or a measured exclusion — proof: red→green
- TO-3 `Union`, `Intersect`, `IntersectAll` of an `int` and a `decimal` cell: `LinqToDBException` whose message has `store 'Cells.Y2000' in different terms` — providers: SQLite, direct and remote (thrown before SQL is built) — proof: red→green on the message
- TO-4 `Except` and `ExceptAll` of an `int` and a `decimal` cell, one row equal in both: the equal row goes, the other comes back as `int` — providers: SQLite (native), SqlCe (emulated), direct and remote — proof: control; mutation: remove the `Except` condition from E-1, the test must fail with the refusal
- TO-5 `Concat` and `Union` where one branch lacks a member, for `double`, `float` and an `ntext` string (`ntext` with `Concat` only, SqlCe has no `UNION` over it), missing in the first and in the second branch. Plus, for `double`: three branches with the member in one of them; the member filled by `Average`; an explicit `D = null`; the branch without it wrapped in `Take`; a nested set operation whose both inner branches lack it — providers: all for `double` and `float`, SqlCe for `ntext` — proof: red→green on SqlCe
- TO-6 no existing baseline changes on any provider apart from SqlCe NULL casts beside the three types and LibRed conditionals with an integer and a fractional arm — providers: all, read from the CI baselines — proof: characterization
- TO-7 over a `Concat` of an `int` and a `decimal` cell with a binary-exact fraction (10.5): filter by `> 10.2`, `Max`, `Sum` and projection of `Get<decimal?>` — providers: all (`[DataSources]`), YDB as TO-1 — proof: characterization on the databases measured in U-4; mutation: without E-6, `Sum` must fail on LibRed with 35
- TO-8 `Concat` of an `int` and a `decimal` cell, each branch read on its own (`ConcatReadsEachBranchCells`, moved from #6110) — providers: all (`[DataSources]`), YDB gated on #3360 — proof: characterization, green on master
- TO-9 `Sum` over a `Concat` of plain members, an `int` in one branch and a `decimal` in the other, read through a conditional, with a NULL in the integer arm of one row: 35.5 — providers: all (`[DataSources]`); red on master on LibRed (35) — proof: red→green

## P9 Verification gates

- G-01: — (pending)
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
- L-2 A typed read of a cell that one branch stores as text (`Get<decimal?>` over `decimal` / `string`) is sent to the database as written and fails or compares loosely there. On master the query was refused before that. The caller asked for one type over two.
- L-3 `Except` and `ExceptAll` over mixed types behave as on master (D-2): types the database cannot compare fail there, and `long` / `double` returns 9007199254740992 for 9007199254740993 on DuckDB and Access LibRed, because the first branch is still read through a shared column.
- L-4 `Count()` over a `Concat` of grouped queries crashes the SqlCe driver natively, on master too. The new tests do not use it.

## P11 Amendments

_None._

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

E-6 and TO-9 were added after this round, from the user's answer to D-5. The critic has not seen them: a round on E-6 is due before the push.
