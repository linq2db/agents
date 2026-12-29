# Work plan: issue-4436-fix-sqlce-null-bulk-copy — SQL CE bulk copy of NULLs

**Tier:** M  ·  **Status:** implemented, draft PR #6917  ·  **Approved-at:** —  ·  **Branch:** issue/4436-fix-sqlce-null-bulk-copy
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

[#4436](https://github.com/linq2db/linq2db/issues/4436). `BulkCopy` on SQL CE writes `INSERT INTO t (…) SELECT 1,NULL UNION ALL SELECT 2,NULL`. SQL CE types a column of bare NULLs as `varbinary` and can't convert it to `float`, `real` or `ntext`: `SqlCeException: The conversion is not supported. [ Type to convert from (if known) = varbinary, Type to convert to (if known) = float ]`. Observed on master `3e689662a` and by the `[ActiveIssue(4436)]` gate of `SqlCeTests.BulkCopyNullNTextColumn`. The issue reports `ntext`; `float` and `real` fail the same way, and broke a test seed on [#6723](https://github.com/linq2db/linq2db/pull/6723).

Failure modes, probed with raw SQL on SQL CE 4.0:

| Rows of one `float` / `real` / `ntext` column | Result |
|---|---|
| only bare NULLs | throws |
| bare NULL and bare value, either order | works |
| `CAST(NULL AS t)` then bare NULL | throws |
| `CAST(value AS t)` then bare NULL | throws |
| every NULL cast, values bare, any order | works |

**Second defect, same code path (found by TO-1, on master too).** With `UseParameters = true`, a NULL in a decimal column rounds the other values of the batch: 3.55, NULL is stored as 4.00, NULL in `numeric(10,2)`. SQL CE gives a NULL decimal parameter the scale 0, also when the parameter has a precision and a scale. `922337203685477.5807` into `money` throws an overflow for the same reason. Without a NULL the values are stored correctly.

## P2 Success criteria

- SC-1 `BulkCopy` of rows whose column, mapped as `float`, `real` or `ntext` by `DataType` or `DbType`, holds only NULLs inserts them, through all three copy calls (sync, async, async source) → TO-1, TO-2
- SC-2 any order of NULL rows and value rows inserts and reads back unchanged → TO-1
- SC-3 columns typed only by `DbType` (`ntext`, `float`, `real`) or by `DataType.Text` / `DataType.Xml` work as well → TO-1, TO-3
- SC-4 a mapping with a length or precision that SQL CE doesn't accept in a cast (`NText(100)`, `float(53)`) works, also where master already does → TO-3
- SC-5 values, and NULLs of the other column types, are written as before → TO-1
- SC-6 with `UseParameters = true`, decimal values next to a NULL are stored without loss in `numeric`, `money`, `float` and `real` columns, in any order; NULLs of other types stay parameters → TO-1

## P3 Constraints & anti-goals (M/L)

- No SQL change on any other provider, and no change to what `BuildColumns` does when the new property is not set.
- No new public API: the property on `MultipleRowsHelper` is `internal`.
- Known limit: the cast follows the mapping, not the column. A mapping that hides the real type still throws for an only-NULL column, as on master: a plain `string` on `ntext`, `decimal?` on `float`, `int?` on `real`, `DbType = "[ntext]"`, `double?` with `DbType = "numeric(18,4)"` on `float`. Setting `DataType` (or `DbType`) to the real type fixes it.
- Known limit: a bare NULL literal in a LINQ query (`Concat`, `Union`) on SQL CE is not touched. That is query translation, not bulk copy.
- Known limit: a decimal column whose value converter returns a `DataParameter` keeps its NULL as a parameter, so the rounding stays there.
- [#4438](https://github.com/linq2db/linq2db/issues/4438), [#4581](https://github.com/linq2db/linq2db/issues/4581) and [#4574](https://github.com/linq2db/linq2db/issues/4574) are other SQL CE defects and keep their gates.

User-visible deltas vs master:

- SQL CE `BulkCopy` of only-NULL `float`, `real` and `ntext` columns inserts instead of throwing.
- SQL CE `BulkCopy` SQL text: `CAST(NULL AS Float | Real | NText)` replaces a bare `NULL` in those columns, also where the bare form worked.
- SQL CE `BulkCopy` with `UseParameters = true`: decimal values next to a NULL are no longer rounded; the SQL has `CAST(NULL AS NVarChar(1))` in place of the NULL decimal parameter.

## P4 Unknowns (M/L)

- U-1 Which column types fail — resolved-by probe: `money, tinyint, smallint, int, bigint, bit, nchar, nvarchar, binary, varbinary, image, datetime, uniqueidentifier, numeric` accept bare NULLs; `float, real, ntext` throw.
- U-2 Is casting the first row enough, as `CastFirstRowLiteralOnUnionAll` does for Firebird — resolved-by probe: no, a cast next to a bare NULL throws (table in P1).
- U-3 Which types SQL CE accepts in a cast — resolved-by probe: `NText`, `Float`, `Real` work; `NText(100)`, `Float(53)` and `Double Precision` throw.
- U-4 Do the other providers that use the `UNION ALL` copy fail — resolved-by probe: SQL Server 2022 (the statement form of the 2005 dialect) and Sybase ASE accept bare NULLs for every type tried, one row and two rows. DB2, Firebird and Oracle use their own casts or `FROM` tables and are not changed.
- U-5 Does `UseParameters = true` fail — resolved-by probe: no, the parameters are typed; the new branch replaces literals only. A row can hold a parameter next to another row's literal NULL (`XDocument` has no literal): a typed Double, Single or NText parameter next to a bare NULL throws on master and works next to the cast.
- U-7 Does a cast change the values next to it — resolved-by probe: `CAST(NULL AS Float)` rounds a `numeric(38,10)` value and overflows a `bigint` or `money` maximum, so it must not reach a column whose `DbType` is not `float`. Long text (5000) next to `CAST(NULL AS NText)` is unchanged.
- U-8 How to write a NULL next to a decimal parameter — resolved-by probe (`params4.cs`, 9 column types, 8 forms, 5 row orders): a bare NULL throws for an only-NULL decimal on `float` / `real`, which works on master; `Float` and `Real` casts lose digits of `numeric(38,10)` and overflow `money`; `Numeric(38,10)` changes the text stored in `nvarchar`; `NVarChar(1)` is exact everywhere.
- U-9 Which parameter types round — resolved-by probe: `Decimal` and `VarNumeric`. `Money`, `Double`, `Single`, `UInt64`, `NVarChar`, `NText` and `DateTime` don't, and a bare NULL next to a `Double`, `Single` or `NText` parameter throws, so those stay parameters.
- U-6 Long `ntext` value next to a cast NULL — resolved-by probe: 5000 characters work in both orders.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — cast every NULL literal of the three types, leave values bare

- **chosen:** `MultipleRowsHelper` gets an internal `GetNullLiteralCastType` callback; `BuildColumns` replaces a `NULL` literal by `CAST(NULL AS <type>)` when it returns a type. `SqlCeBulkCopy` sets it.
- **rejected:** `CastFirstRowLiteralOnUnionAll => true` with `CastLiteral` — breaks value-then-NULL, which works on master (U-2).
- **rejected:** cast every literal of every column — longer SQL and a value conversion for no gain, and `SqlCeSqlBuilder` cuts strings at `NVarChar(4000)`.
- **rejected:** sending NULLs as parameters — works, but adds parameters to a copy whose option says literals, and SQL CE limits their number.
- **rejected:** `CAST(NULL AS NVarChar(1))` for every column that is not binary — it needs no type list, works next to every value tried and would also cover the known limit of P3, but it changes the text of every NULL in every SQL CE bulk copy, and a non-binary CLR type stored in a binary column would start to throw.
- **why this:** works in every order and touches only the columns that need it.
- **failure mode of the choice:** a type missing from the list keeps throwing as today; a type rendered in a form SQL CE rejects would break a copy that works, which is why D-2 drops the facets.

### D-2 — cast to the plain type, chosen by `DbType` first

- **chosen:** `DbType` decides when it is set, else `DataType`; the cast uses `Float`, `Real` or `NText` without length or precision. `Text` and `Xml` map to `NText`: SQL CE has neither type, and a NULL cast to `NText` also goes into `nvarchar` and `nchar`.
- **rejected:** cast to the column's own type — `NText(100)` and `float(53)` throw (U-3), although such a mapping of an existing table works on master when each NULL stands next to a value.
- **failure mode of the choice:** a `DbType` that starts with one of the three names but means something else; SQL CE has no such type. `DbType` goes first because a cast can change the neighbours of a column of another type (U-7).

### D-3 — with parameters, write only decimal NULLs as `CAST(NULL AS NVarChar(1))`

- **chosen:** `SqlCeBulkCopy.MultipleRowsConvertToParameter` answers false for a NULL of a `Decimal` or `VarNumeric` column, and `GetNullLiteralCastType` returns `NVarChar(1)` when parameters are on.
- **rejected:** every NULL as a literal — changes types that work, and breaks an only-NULL column whose mapping hides `ntext`, `float` or `real` (U-8, U-9).
- **rejected:** a precision and scale on the NULL parameter — still rounds.
- **rejected:** the same cast for decimal NULLs without parameters — they are not rounded there, and the SQL text would change for no gain.
- **failure mode of the choice:** a decimal property stored in a binary column would get an `nvarchar` NULL.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/DataProvider/MultipleRowsHelper.cs:BuildColumns` — `GetNullLiteralCastType`, the branch that applies it, `IsNullLiteral`.
- E-2 `Source/LinqToDB/Internal/DataProvider/SqlCe/SqlCeBulkCopy.cs:GetNullLiteralCastType` — the type choice, set on the helper in the three `MultipleRowsCopy` overloads.
- E-4 `Source/LinqToDB/Internal/DataProvider/SqlCe/SqlCeBulkCopy.cs:MultipleRowsConvertToParameter` — decimal NULLs are not parameters.
- E-3 `Tests/Linq/DataProvider/SqlCeTests.cs:BulkCopyNullNTextColumn` — gate removed; `BulkCopyNullColumns` and `BulkCopyNullColumnsOfExistingTable` added.

## P7 Impact map (M/L)

- `Source/LinqToDB/Internal/DataProvider/BasicBulkCopy.cs:665,757,813` — callers of `BuildColumns`; the property is null for them unless SQL CE set it — covered by E-1
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleBulkCopy.cs:228,476` — callers of `BuildColumns`, property null — out-of-scope
- `Source/LinqToDB/Internal/DataProvider/SqlCe/SqlCeBulkCopy.cs:46,68,93` — every place SQL CE creates the helper; `ProviderSpecificCopy` is not overridden and falls back to the same methods — covered by E-2
- `Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerBulkCopy.cs:311,338,369` — the 2005 dialect uses the same copy form; probed, not affected (U-4) — out-of-scope
- `Source/LinqToDB/Internal/DataProvider/Sybase/SybaseBulkCopy.cs:222` — same copy form; probed, not affected (U-4) — out-of-scope
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdBulkCopy.cs:36` — the only user of `CastFirstRowLiteralOnUnionAll`; its branch is unchanged and is reached as before when the property is null — out-of-scope
- SQL CE baselines with a bulk-copied NULL in the three types (`CreateLocalTable` seeds included) change text — covered by E-2

## P8 Test obligations (M/L)

- TO-1 `BulkCopyNullColumns`: rows N, NN, NVN, VNV by parameters on / off by the three copy calls; read back equal; decimal columns `numeric`, `numeric(38,10)`, `VarNumeric`, `money`, `float`, `real` in the parameter cases (NVN and VNV lose digits on master); the number of casts is exact in both modes, so values and the `int` / `nvarchar` NULLs are not cast, `DataType.NText` with `DbType = "nvarchar(100)"` included. Discriminating input: N and NN throw on master, NVN throws with a first-row-only cast — providers: SqlCe — proof: red→green
- TO-2 `BulkCopyNullNTextColumn`, the issue's own test, without its gate — providers: SqlCe — proof: red→green
- TO-3 `BulkCopyNullColumnsOfExistingTable`: `NText` with a length, `float(53)`, `DataType.Text`, `XDocument` (value sent as a parameter), rows N, VN, NV. N throws on master; VN and NV pass there and turn red with `keep-ntext-length` and `keep-float-precision` — providers: SqlCe — proof: red→green
- TO-4 every other bulk copy test on SQL CE stays green — providers: SqlCe — proof: characterization

## P9 Verification gates

- G-01: 24 of 24 broken versions caught, fix green 28/28; no-fix control 26 red
- G-02: every SQL CE bulk copy test on the fix: 182 passed, 11 skipped, 0 failed. Release builds: library netstandard2.0, Tests/Linq net10.0, 0 errors
- G-03: n/a — no public API; the new member is `internal`
- G-05: — (pending)
- G-08: — (pending)
- G-09: — (pending)

## P10 Adjudicated (M/L)

- NULLs are cast also where a bare one works (next to values). Telling the two cases apart needs a look at all rows of the batch before writing the first one.

## P11 Amendments (M/L)

- A-1 (user, 2026-12-29) the decimal rounding with `UseParameters` is fixed on this branch: SC-6, U-8, U-9, D-3, E-4.

## P12 Critic verdict (M/L)

Round 1 (fable, on the first snapshot of the fix): **weak**. 46 mappings tried in both row orders: none works on master and fails with the fix. Objections and answers:

1. Mappings that hide the column type still throw — known limit in P3, SC-1 reworded.
2. `CAST(NULL AS NVarChar(1))` for all columns not considered — probed further (U-7) and rejected in D-1.
3. `Text` / `Xml` had no test — TO-3 maps both; mutants `no-text-xml`, `no-text`.
4. `DbType = "real"` had no test — column added to TO-1; mutant `no-real-dbtype`.
5. `DbType` before `DataType` tested in one direction only — column added to TO-1; mutant `dbtype-falls-back`.
6. D-2's reason for `Text` / `Xml` was wrong — reworded, the code comment too.
7. A parameter next to a literal NULL — U-5 corrected, TO-3's `XDocument` column covers it.
8. Mutation results not available yet — recorded in G-01 after the run.
