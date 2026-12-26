# Work plan: issue-fix-postgresql-lag-literal-default — Give LAG / LEAD one type for the value and a literal default on PostgreSQL before 14

**Tier:** M  ·  **Status:** implemented (linq2db#6823)  ·  **Approved-at:** —  ·  **Branch:** issue/fix-postgresql-lag-literal-default
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`Sql.Window.Lag(t.DecimalValue, 1, 0m, w => w.OrderBy(t.Id))` renders `LAG(t."DecimalValue", 1, 0)`. PostgreSQL 9.2 answers `42883: function lag(numeric, integer, integer) does not exist`; PostgreSQL 16 runs it.

Up to 13 the server declares `lag(anyelement, integer, anyelement)`, so the value and the default need one type; 14 changed it to `anycompatible`. linq2db writes the literal bare, and a bare whole number is an `integer`, a bare fraction a `numeric`. The second half of the same mismatch is a value whose server type is not the type linq2db gives it: `Lag(g.Count(), 1, 0)` is `lag(bigint, integer, integer)`.

Measured with a probe of 102 calls (master c6f6bb0e53, direct, PostgreSQL 9.2 and 16): on 9.2 every whole or fractional literal default of `decimal`, `long`, `short`, `byte`, `float`, `double`, `uint`, `sbyte`, `ulong` fails unless the literal happens to have the value's type. On 16 only a `money` column fails.

## P2 Success criteria

- SC-1 On PostgreSQL 9.2 - 13 `Lag` / `Lead` with a literal default run and return the default for `decimal`, `long`, `short`, `byte`, `float`, `double`.  → TO-1
- SC-2 The same with a value whose server type differs from its C# type: `Count()`, `Sum(int)`, `Average(int)`, and calls that already run because both sides have one server type by accident (`Average(int)` with a fraction, a conditional over constants) keep running.  → TO-2
- SC-3 The same with a variable default when the parameters are inlined.  → TO-3
- SC-4 No call of the probe that passes on 9.2 today fails after the change, and no result changes.  → TO-4
- SC-6 The default comes back as it is when the stored type is narrower or sized, or the mapping schema sizes `decimal`.  → TO-6
- SC-5 The SQL of the dialects from 15 on, of an `int` column with an `int` literal, and of every other provider does not change.  → TO-5

## P3 Constraints & anti-goals (M/L)

- Decimal and other literals are not written differently anywhere else.
- No new public API outside `LinqToDB.Internal.*`.
- Known limit: a default that is a query parameter or a column keeps its SQL. `Lag(g.Count(), 1, variable)` is expected to fail before 14 still (not run).
- Known limit: a column with a value converter keeps its SQL, because the function's type is then not the stored one. Its default is a typed parameter and runs; with inlined parameters it fails as on master.
- Known limit: an enum stored as anything but `integer` keeps its SQL and fails as on master (probe line `long enum`): the mapping schema has no numeric type for the enum itself.
- Known limit: a `money` column still fails with a numeric literal from 14 on, as on master; the 15+ SQL is not touched.
- Known limit: on server 14 the dialect is v13, so the SQL gets the casts although the server does not need them.
- Known limit: the legacy `Sql.Ext.Lag` writes its own template and is not touched; #6780 converts it to `Sql.Window`, and its test `LegacyAnalytic_LagLeadDefaultOfNarrowerType` is gated on this defect. Whichever lands second removes the gate.

**User-visible deltas vs master:** the calls of SC-1 - SC-3 run on PostgreSQL before 14 instead of failing. On a v13 dialect with a server 14 the same calls gain casts.

## P4 Unknowns (M/L)

- U-1 Is typing the literal alone enough? — no: `Lag(avg(int), 1, 1.5)` and `Lag(cond ? 1m : 0m, 1, 0m)` pass on 9.2 today because both sides have one server type by accident, and would fail with a typed default. resolved-by probe
- U-2 Which type do both sides get? — the type of the function, i.e. of `T` in `Lag<T>`; every default fits it, while the value's stored type can be narrower (`Lag((int)t.ShortValue, 1, 100000)`, where the short to int cast is dropped from the SQL). resolved-by probe
- U-3 Is the inlined parameter still recognizable at this point? — yes, `WrapColumnExpression` in the same visitor reads `SqlParameter { IsQueryParameter: false }`. resolved-by scout
- U-4 Do remote contexts pick the right dialect? — the client builds the optimizer from `LinqServiceInfo.SqlOptimizerType` with a `(SqlProviderFlags)` constructor (`RemoteDataContextBase.cs:531`), so the split has to be a type, as `Firebird3SqlOptimizer` is. resolved-by scout
- U-5 Is the version of server 14 known? — no: `PostgreSQLProviderDetector.cs:128` maps 13 and 14 to v13. resolved-by scout

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Cast in the PostgreSQL convert visitor, both arguments, to the function's type

- **chosen:** `ConvertSqlExtendedFunction` of `PostgreSQLSqlExpressionConvertVisitor`: for `LAG` / `LEAD` with three arguments, when the default is a non-null `SqlValue` or an inlined parameter, the `DataType` of the function and of the value is numeric, and `QueryHelper.GetColumnDescriptor(value)` has no value converter, both get a mandatory cast to the system type and `DataType` of `func.Type`, without its precision, scale and `DbType`. The default is not cast when `func.Type` is `Int32` (keyed on the function, not on the literal, whose type is the column's). The value is not cast when it is a field of a real table, or a cast, of the same `DataType` with no `DbType` of its own.
- **rejected:** the cast on the literal only — breaks U-1's calls.
- **rejected:** a typed literal in the mapping schema — changes every literal of the provider.
- **rejected:** the member translator — the versions are there, but the base class is public, the parameter is not inlined yet, and the value is not in its final shape.
- **rejected:** the value's type for both — the default may not fit it (U-2).
- **why this:** `ClickHouseSqlExpressionConvertVisitor.ConvertSqlExtendedFunction` is the precedent for a per-function rule there.
- **failure mode of the choice:** a cast to a narrower `T` can overflow on the server (`Sum(int)` above `int`); such a value cannot be read into `T` either, and before 14 the call failed anyway.

### D-2 — Off from the v15 dialect on

- **chosen:** `PostgreSQL15SqlOptimizer` and `PostgreSQL15SqlExpressionConvertVisitor`, as Firebird 3 does, with one flag turned off.
- **rejected:** no split — valid SQL on 15+, but it changes SQL that works there and adds the overflow above.
- **failure mode of the choice:** two more small types.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/DataProvider/PostgreSQL/PostgreSQLSqlExpressionConvertVisitor.cs:ConvertSqlExtendedFunction` — the rule of D-1 and the virtual flag.
- E-2 `Source/LinqToDB/Internal/DataProvider/PostgreSQL/PostgreSQL15SqlExpressionConvertVisitor.cs` — new, turns the flag off.
- E-3 `Source/LinqToDB/Internal/DataProvider/PostgreSQL/PostgreSQL15SqlOptimizer.cs` — new, creates the visitor of E-2.
- E-4 `Source/LinqToDB/Internal/DataProvider/PostgreSQL/PostgreSQLDataProvider.cs:.ctor` — picks the optimizer by version.
- E-5 `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — the new types and overrides.
- E-6 `Tests/Linq/Linq/WindowFunctionsTests.Lag.cs` — TO-1, TO-2, TO-2b, TO-3, TO-5, TO-6, TO-7.
- E-7 `Tests/Linq/Linq/WindowFunctionsTests.Lead.cs` — TO-1.

## P7 Impact map (M/L)

Searched `PostgreSQLSqlOptimizer|PostgreSQLSqlExpressionConvertVisitor`, `"LAG"|"LEAD"` and `Window.(Lag|Lead)(` over `Source` and `Tests`.

- `PostgreSQLDataProvider.cs:109` — the only place that creates the optimizer — covered by E-4
- `RemoteDataContextBase.cs:531` — creates the optimizer by type with `(SqlProviderFlags)` — covered by E-3
- `SqlExpressionConvertVisitor.cs:1243` — visits the result of the hook again, so the rule has to leave its own output alone: a cast is neither a literal nor an uncast value — covered by E-1
- `SqlExpressionConvertVisitor.cs:3074` — drops a short to int cast unless it is mandatory — covered by E-1
- `Tests/Linq/Linq/WindowFunctionsTests.Combinations.cs:135` — `Lag(int column, 1, 0)`, SQL stays — covered by E-1
- `Tests/Linq/Linq/DateTimeFunctionsTests.cs:2922`, `IntervalTranslationTests.Coarse.cs:347` — date values — Localized — searched, not numeric
- `DB2SqlBuilderBase.cs:41` and the other providers — out-of-scope, no other provider reported a type error for these calls

## P8 Test obligations (M/L)

- TO-1 literal defaults per type return the default in the first / last row, `Lag` and `Lead` — providers: every provider with `LAG`, run on PostgreSQL 9.2 and 16, SQLite, DuckDB, SQL Server 2022, Firebird 5, MySQL 8, Oracle 11, direct and remote — proof: red→green
- TO-2 `Count` and `Sum(int)` with an `int` literal — providers: PostgreSQL, SQLite — proof: red→green
- TO-2b `Average(int)` with a fraction and a conditional over constants, in the same query; red under the mutation "cast the default only" — providers: PostgreSQL, SQLite — proof: control
- TO-3 variable defaults of `decimal`, `decimal?` NULL, `long`, `short`, `double` with inlined parameters — providers: PostgreSQL, SQLite — proof: red→green
- TO-4 the probe before and after, compared line by line on 9.2 and 16; not kept in the tree — providers: PostgreSQL 9.2, 16 — proof: characterization
- TO-6 `Lag((int)short, 1, 100000)`, `int` stored as `numeric` and by `DbType` as `bigint`, `decimal` stored as `integer`, `0.123m` over `numeric(10,2)` with `decimal` sized in the mapping schema; red under "cast to the value's type" and "keep the precision" — providers: PostgreSQL — proof: red→green
- TO-7 the SQL over a column with a numeric value converter does not change with inlined parameters; red when the converter check is removed — providers: PostgreSQL — proof: control
- TO-5 the SQL has no cast on the dialects from 15 on, nor for an `int` column with an `int` literal; goes red when the flag of E-2 is removed — providers: PostgreSQL 9.2 and 16, direct and remote — proof: control

## P9 Verification gates

- G-01: pass (2026-12-26, tree of `6f1f183a49`, `Testing`/net11.0) — unfixed: 10 failed / 21 passed, the 10 are every new test on PostgreSQL 9.2 direct and remote, 8 of them with 42883 (TO-1, TO-2, TO-3), TO-5 on its SQL; TO-6 and TO-7 were written after the fix and are proven by mutation. Fixed: 39/39 on PostgreSQL 9.2, 16 and SQLite.MS, direct and remote (TO-1, TO-2, TO-2b, TO-3, TO-5, TO-6, TO-7); TO-1 66/66 on DuckDB, SQL Server 2019 / 2022, Firebird 3 / 5, MySQL 8, MariaDB 11, Oracle 11, DB2, Informix, SAP HANA, ClickHouse, YDB; every `WindowFunctionsTests` test 1326 passed, 6 skipped on PostgreSQL 9.2, 16 and SQLite.MS. Mutations on 9.2: cast the default only → TO-2b/TO-2 and TO-6 red; keep the precision → TO-6 red; cast to the value's type → TO-6 red; no converter check → TO-7 red. TO-4: 102 calls, 63 failed before and 3 after (long enum, two `make_timestamp` defaults), no passing call changed its result, the remote SQL equals the direct one; on 16 no SQL changed. `test-diff-sweep.ps1` on `6f1f183a49`: 5 `narrowedSets`, each with a reason, 0 `narrowedWithoutReason`, 4 `throwsGates` (the ones `LagWithOffsetAndDefault` has), nothing else. Final run from `Tests/Linq` 39/39; one comment line was added after it.

## P10 Adjudicated (M/L)

_None yet._

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

**Current verdict: weak** (round 1, objections folded in)

**Round 1 (2026-12-26, `plan-critic` on fable): `weak`.** Read the plan, the probe output and the engine readers; no refutation. It searched every user of the optimizer and the visitor, every reader of `LAG` / `LEAD` arguments, the passes that fold casts, and the existing three-argument calls in the tests. Objections, all accepted:

- O-1 the `Int32` skip was undefined; keyed on the literal's type it breaks `decimal` stored as `integer`, which runs today — D-1 keys it on the function's type, TO-6 keeps the case
- O-2 the converter limit had no clause and no obligation — D-1 names the check, TO-7 added
- O-3 `func.Type` can carry precision from the mapping schema and round the default — D-1 drops the facets, TO-6 covers a sized schema
- O-4 clauses no obligation could turn red (cast to `T`, columns of another type, NULL, inlined types beyond decimal) — TO-6 added, TO-3 widened
- O-5 two arms of TO-2 pass on master — split into TO-2b as a control with its mutation
- O-6 the mandatory cast on the remote path, the enum type and the "real column" set were unprobed — TO-5 runs on 9.2 remote; the probe rerun of TO-4 covers the rest

Not re-attacked: TO-2b, TO-6, TO-7.
