---
area: PROV-SQLSERVER
kind: area-index
sources: [code]
confidence: medium
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 11/11
coverage_tier_2: 49/49
---

# PROV-SQLSERVER

SQL Server provider for linq2db. Covers two ADO.NET client packages (`System.Data.SqlClient` and `Microsoft.Data.SqlClient`), nine dialect versions (2005--2025), provider detection, bulk-copy via native `SqlBulkCopy`, schema discovery, hints, FTS extensions, and SQL Server 2025 types (`JSON`, `VECTOR`).

## Subsystems

### Public entry points

`SqlServerTools` (`Source/LinqToDB/DataProvider/SqlServer/SqlServerTools.cs:14`) is the sole public static entry point. Key members:

- `GetDataProvider(SqlServerVersion, SqlServerProvider, ...)` -- delegates to `SqlServerProviderDetector.GetDataProvider`.
- `CreateDataConnection(...)` -- convenience overloads returning `DataConnection`.
- `QuoteIdentifier(string)` / `QuoteIdentifier(StringBuilder, string)` -- bracket-escaping (`[name]`, with `]]` for embedded `]`).
- `ResolveSqlTypes(string|Assembly)` -- registers spatial types from `Microsoft.SqlServer.Types` at run-time; forwards to `SqlServerProviderDetector.ResolveSqlTypes`, which calls `SqlServerTypes.Configure` on all live provider instances.
- `AutoDetectProvider` -- delegates to `ProviderDetector.AutoDetectProvider`.

`SqlServerFactory` (`Source/LinqToDB/DataProvider/SqlServer/SqlServerFactory.cs`) is the config-driven factory: reads `assemblyName` and `version` named values and calls `SqlServerTools.GetDataProvider`.

### Provider and version enums

`SqlServerProvider` (`Source/LinqToDB/DataProvider/SqlServer/SqlServerProvider.cs`) -- three values: `AutoDetect`, `SystemDataSqlClient`, `MicrosoftDataSqlClient`.

`SqlServerVersion` (`Source/LinqToDB/DataProvider/SqlServer/SqlServerVersion.cs`) -- `AutoDetect` + nine versioned values: `v2005`, `v2008`, `v2012`, `v2014`, `v2016`, `v2017`, `v2019`, `v2022`, `v2025`.

### Provider options

`SqlServerOptions` (`Source/LinqToDB/DataProvider/SqlServer/SqlServerOptions.cs:19`) -- sealed record extending `DataProviderOptions<SqlServerOptions>`:
- `BulkCopyType` -- default `ProviderSpecific`.
- `GenerateScopeIdentity` -- when `true` (default), identity retrieval uses `SCOPE_IDENTITY()`; when `false` or when the identity field is a GUID, falls back to an `OUTPUT [INSERTED].<field> INTO @varTable` pattern (`SqlServerSqlBuilder.cs:43--116`).
### Provider detector

`SqlServerProviderDetector` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderDetector.cs:17`) extends [`ProviderDetectorBase<SqlServerProvider,SqlServerVersion>`](../INTERNAL-API/INDEX.md). Behaviour:

- Holds 18 `Lazy<IDataProvider>` singletons -- one per (version x client-package) combination (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderDetector.cs:22--40`).
- `DetectProvider(ConnectionOptions)` matches provider-name strings containing `SqlServer` or `.SqlClient`, then reads version from the config string if present, else calls `DetectServerVersion`.
- `DetectServerVersion(DbConnection, DbTransaction?)` -- executes `SELECT compatibility_level FROM sys.databases WHERE name = db_name()` and maps levels: >=170->v2025, >=160->v2022, >=150->v2019, >=140->v2017, >=130->v2016, >=120->v2014, >=110->v2012, >=100->v2008, >=90->v2005. When `compatibility_level` falls below 90 (matches none of the above), a secondary fallback uses the server major version number: 9->v2005, 10->v2008, 11->v2012, 12->v2014, 13->v2016, 14->v2017, 15->v2019, 16->v2022, _->v2025 (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderDetector.cs:151--193`).
- Default version when detection fails: `v2012`.
- `DetectProvider(options, provider)` -- prefers `Microsoft.Data.SqlClient` if `Microsoft.Data.SqlClient.dll` is found next to the assembly (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderDetector.cs:200--218`).

### Provider adapter

`SqlServerProviderAdapter` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderAdapter.cs:32`) -- singleton per client package (double-checked lock). Implements [`IDynamicProviderAdapter`](../INTERNAL-API/INDEX.md). Key responsibilities:

- Loads the SqlClient assembly at run-time (`Assembly.Load` on non-Framework; `typeof(SqlConnection).Assembly` on Framework).
- Builds `TypeMapper`-backed wrappers for `SqlBulkCopy`, `SqlBulkCopyColumnMapping`, `SqlConnectionStringBuilder`, `SqlException` (for error-number extraction used by `SqlServerTransientExceptionDetector`).
- Exposes `SqlDbType` setter/getter for `SqlParameter`, `UdtTypeName`, `TypeName`.
- For `MicrosoftDataSqlClient` only: loads `SqlJson` (`DataType.Json`), `SqlVector<float>` (`DataType.Vector32`), and `SqlVector<Half>` (`DataType.Vector16`, net8+ only) from the `Microsoft.Data.SqlTypes` namespace; builds `MappingSchema`-registered value-to-SQL converters and round-trip converters for each type (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderAdapter.cs:328--563`).
- `VectorDbType` hard-codes `(SqlDbType)36` (no named constant in the public API yet).
- `JsonDbType` hard-codes `(SqlDbType)35`.
- New in this delta: `SqlServer2005BulkCopyUnsupported` property (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderAdapter.cs:154--156`) -- returns `true` when provider is `MicrosoftDataSqlClient` and the loaded assembly major version is >= 7 (i.e. Microsoft.Data.SqlClient 7.0+, which dropped BulkCopy support for SQL Server 2005 targets). Callers use this to fall back to `MultipleRowsCopy` for v2005 targets.
- New in this delta: reflection lookups in `CreateAdapter` for the `SqlVector<T>` / `ReadOnlyMemory<T>` / `DataParameter` constructors now go through `GetConstructorEx` (`LinqToDB.Internal.Extensions`) instead of `Type.GetConstructor`, and the `JsonSerializer.Deserialize(string, options)` lookup in `SqlServerDataProvider` uses `GetMethodEx` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderAdapter.cs:432--565`). No behaviour change.
### Core data provider

`SqlServerDataProvider` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:52`) -- `abstract`, extends [`DynamicDataProviderBase<SqlServerProviderAdapter>`](../INTERNAL-API/INDEX.md). 18 concrete `sealed` subclasses are in the same file, one per (version x client-package). Constructor responsibilities:

- Sets `SqlProviderFlags`: `IsApplyJoinSupported`, `IsCommonTableExpressionsSupported`, `OutputDeleteUseSpecialTable`, `OutputInsertUseSpecialTable`, `OutputUpdateUseSpecialTables`, `OutputMergeUseSpecialTables`, `TakeHintsSupported = Percent|WithTies`, `IsDistinctFromSupported = Version >= v2022`, `SupportsBooleanType = false`, `IsUpdateTakeSupported = true`, `IsRowNumberWithoutOrderBySupported = false`.
- New in this delta -- additional constructor-set flags not previously catalogued (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:66--89`): `AcceptsOuterExpressionInAggregate = false`; `IsCTESupportsOrdering = false`; `MaxColumnCount = 4096` (SQL Server's per-SELECT column limit -- the `CteUnion` carrier is a SELECT body, so the per-table/view limit of 1024 would wrongly abandon `CteUnion` for 1025--4096-column carriers, per inline comment at `:79--81`); `DefaultNullsOrdering = NullsDefaultOrdering.Smallest` (SQL Server sorts `NULL` as the smallest value); `IsInsertOrUpdateWithPredicateSupported = Version > v2005` and `IsUpsertWithMergeLoweringSupported = Version > v2005` -- SQL Server 2005 emits `InsertOrUpdate` as `UPDATE` + `IF @@ROWCOUNT=0 INSERT` (single statement, no room for an extra predicate on the UPDATE branch) and predates `MERGE` (introduced 2008), so synthesized MERGE lowering for bulk/SkipInsert/InsertWhen/non-PK-match Upsert isn't available pre-2008 (`:84--89`).
- New in this delta: `SqlProviderFlags.IsUpdateOutputRowsSupported = true` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:71`), set next to the other `Output*UseSpecialTable(s)` flags -- SQL Server returns rows from `UPDATE ... OUTPUT`.
- New in this delta -- eager-loading / batching flags (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:85--92`): `IsMultiStatementBatchSupported = true`, `IsMultipleResultSetsSupported = true` (SQL Server returns result sets of a multi-statement command in order via `NextResult`, so eager loading combines the main query and child collections into one round-trip), `MaxCombinedCommandLength = 8_000_000` (batch limit is 65536 x network packet size, so 8 MB is a safe cap), `MaxCombinedCommandParameters = 2098` (a request carries at most 2100 parameters and `sp_executesql` takes two of them).
- Registers `char`/`nchar` trimming; `SqlChars`, `SqlBinary`, `SqlBoolean`, etc. via `SetProviderField` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:100--114`).
- When `SqlJsonType != null` (MicrosoftDataSqlClient + new enough version), registers JSON reader (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:116--127`).
- When `SqlVectorType != null`, registers `SqlVector<float>` and `float[]` readers. New in this delta: reader expressions are registered for both `FieldType = byte[]` and `FieldType = SqlVectorType` to handle the SqlClient 6.x-vs-7.0.1+ field-type change -- SqlClient 6.x reports vector columns as `FieldType=byte[]`; 7.0.1+ reports `SqlVector<T>` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:139--143`).
- Selects `_sqlOptimizer` via switch on `(version, provider)` -- v2025+MicrosoftDataSqlClient gets `SqlServer2025SqlOptimizer`; v2025+SystemDataSqlClient gets `SqlServerSystem2025SqlOptimizer`; all others get the version-named optimizer (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:84--96`).
- `CreateMemberTranslator()` dispatches by `Version`: >=v2022->SqlServer2022MemberTranslator, >=v2017->SqlServer2017MemberTranslator, >=v2016->SqlServer2016MemberTranslator, >=v2012->SqlServer2012MemberTranslator, >=v2008->SqlServer2008MemberTranslator, v2005->SqlServer2005MemberTranslator, else->SqlServerMemberTranslator (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:259--270`).
- `CreateSqlBuilder()` switches on `Version` to instantiate the per-version builder (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:273--288`).
- `SetParameter` handles `DateTimeOffset`->`DateTime` for SmallDateTime/DateTime, `DateTimeOffset` precision for DateTime2/DateTimeOffset/Date, `DateOnly`->`DateTime` (`SUPPORTS_DATEONLY`), decimal precision clamping, `DataType.Structured` for TVP, `DataType.Vector32`/`Vector16` conversion, JSON/`SqlJson` conversion for v2025+ (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:319--580`).
- New in this delta -- `SetParameterType` override (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:603--670`) maps `DbDataType` to a provider-specific `SqlDbType` (preferred) or generic ADO.NET `DbType` (fallback): `Date`->`SqlDbType.DateTime` on v2005 else `SqlDbType.Date`; `Json`->`Adapter.JsonDbType` for v2025+; `Vector16`/`Vector32`->`Adapter.VectorDbType`; `DateTimeOffset`/`DateTime2` fall back to `DbType.DateTime` on v2005 else `DbType.DateTimeOffset`/`DbType.DateTime2`.
- UDT support: `AddUdtType(Type, string, ...)` registers name<->type mappings into `_udtTypeNames`/`_udtTypes`; `GetUdtTypeByName` resolves by name.
- BulkCopy: lazily instantiates `SqlServerBulkCopy` and delegates; reads `SqlServerOptions.Default.BulkCopyType` when options say `Default` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:688--732`).

`MappingSchemaInstance` inner class selects one of 18 `SqlServerMappingSchema` subclass instances based on (version, provider) (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:212--241`).

### Mapping schema

`SqlServerMappingSchema` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerMappingSchema.cs`) -- `sealed LockedMappingSchema`. Defines literal-generation for all SQL Server date/time types: `TIME(p)`, `DATE`, `SMALLDATETIME`, `DATETIME`, `DATETIME2(p)`, `DATETIMEOFFSET(p)`. Uses `TIMEFROMPARTS`, `DATEFROMPARTS`, `DATETIMEFROMPARTS`, `DATETIME2FROMPARTS`, `DATETIMEOFFSETFROMPARTS` factory functions. Provides `ConvertDateTimeOffsetToString` and `ConvertTimeSpanToString` used by `SqlServerDataProvider.SetParameter`. 18 nested mapping-schema subclasses (one per version x provider combination) extend it, layering version-specific rules (e.g., `SqlServer2005MappingSchema` maps `DATE` -> `DateTime`; `SqlServer2025MappingSchema` adds VECTOR literal builders).

New in this delta (`SqlServer2025MappingSchema`): adds `ConvertStringToSql2025` -- a variant of the base string-literal emitter that uses `||` (ANSI concat) instead of `+` as the fragment joiner, matching the SQL Server 2025 `||` operator (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerMappingSchema.cs:317--325`). The 2025 schema's `SetValueToSqlConverter(typeof(string), ...)` calls this variant, so string literals emitted by the 2025 mapping schema join continuation fragments with `||`. Also adds `float[]` and `Half[]` (net8+) scalar type registrations with `BuildVectorLiteral` / `BuildHalfVectorLiteral` helpers that emit `CAST('[f1, f2, ...]' AS VECTOR(n, float32|float16))` syntax (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerMappingSchema.cs:769--865`).
### SQL builder hierarchy

`SqlServerSqlBuilder` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlBuilder.cs:19`) -- `public abstract`, extends [`BasicSqlBuilder<SqlServerOptions>`](../SQL-PROVIDER/INDEX.md). Key SQL-Server-specific overrides:

- `FirstFormat` -- emits `TOP ({0})` when no `SKIP` is present.
- `BuildInsertQuery`/`BuildOutputSubclause`/`BuildGetIdentity` -- implements identity retrieval via `@varOutput TABLE` + `OUTPUT [INSERTED].<field>` or `SCOPE_IDENTITY()`.
- `BuildDeleteClause` -- `DELETE <alias>` pattern (not `DELETE FROM <table>`).
- `BuildObjectName` -- handles four-part name (`server.database.schema.table`), temp-table `#`/`##` prefix, `tempdb.` injection.
- `Convert` -- brackets identifiers with `[...]`, strips `@` from sproc-param names, maps `$action` for MERGE.
- `BuildDropTableStatement` -- generates `IF OBJECT_ID(...) IS NOT NULL DROP TABLE ...` for <=2014; 2016+ uses `DROP TABLE IF EXISTS`.
- `BuildCreateTablePrimaryKey` -- emits `PRIMARY KEY CLUSTERED`.
- `BuildDataTypeFromDataType` -- maps `Guid`->`UniqueIdentifier`, `Variant`->`Sql_Variant`, `NVarChar`/`VarChar`/`VarBinary` with `(MAX)` fallback, `VECTOR(n, float32|float16)` for 2025+ vector types.
- New in this delta: in the parameter-typed branch of `BuildDataTypeFromDataType`, a `DbDataType` equal to `Adapter.JsonDbType` (with `Adapter.SqlJsonType` loaded) renders as `Json`, alongside the existing `VECTOR(n)` branch (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlBuilder.cs:431--435`).
- New in this delta: the `BuildTypedExpression` parameter-value lookup now reads `RenderContext.EvaluationContext.ParameterValues` (was `OptimizationContext.EvaluationContext`), following the core builder's context rename (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlBuilder.cs:553`).
- `BuildTableExtensions` / `BuildTableNameExtensions` / `BuildJoinType` / `BuildQueryExtensions` -- routes hint extensions into `WITH (...)`, join hint syntax, and `OPTION (...)` clauses.
- `IsSqlValuesTableValueTypeRequired` -- forces explicit type for `uint`, `long`, `float`, `double`, `decimal`, `null` in row-0.

### Per-version builder matrix

| Version | Builder class | Key diff vs prior |
|---|---|---|
| v2005 | `SqlServer2005SqlBuilder` | `IsValuesSyntaxSupported = false`; JSON->`NVARCHAR(MAX)`; date types -> `DateTime` |
| v2008 | `SqlServer2008SqlBuilder` | `INSERT OR UPDATE` uses MERGE (`BuildInsertOrUpdateQueryAsMerge`); JSON->`NVARCHAR(MAX)` |
| v2012 | `SqlServer2012SqlBuilder` | `OFFSET n ROWS FETCH NEXT m ROWS ONLY`; `IIF()` for `SqlConditionExpression`; MERGE `BY SOURCE`; full merge support with `HasIdentityInsert`; JSON->`NVARCHAR(MAX)` |
| v2014 | `SqlServer2014SqlBuilder` | No diff (inherits v2012) |
| v2016 | `SqlServer2016SqlBuilder` | `DROP TABLE IF EXISTS` via `BuildDropTableStatementIfExists`; `ConvertDateTimeAsLiteral` flag for `FOR SYSTEM_TIME` parameter workaround |
| v2017 | `SqlServer2017SqlBuilder` | No diff (inherits v2016) |
| v2019 | `SqlServer2019SqlBuilder` | No diff (inherits v2017) |
| v2022 | `SqlServer2022SqlBuilder` | Native `IS [NOT] DISTINCT FROM` predicate |
| v2025 | `SqlServer2025SqlBuilder` | JSON->`JSON` (native type); `ConcatStyle = ConcatBuildStyle.Pipes` (emits `||` for string concat instead of `+`); inherits v2022 |

`SqlServer2025SqlBuilder` override detail: `ConcatStyle` returns `ConcatBuildStyle.Pipes` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2025SqlBuilder.cs:29`), enabling the ANSI `||` concatenation operator introduced in SQL Server 2025 (strict null propagation, auto-coerce). `BuildDataTypeFromDataType` maps `DataType.Json` to the literal `JSON` keyword for v2025 (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2025SqlBuilder.cs:33--39`).

Partial class files `SqlServer2008SqlBuilder.Merge.cs` and `SqlServer2012SqlBuilder.Merge.cs` provide MERGE builder overrides (`BuildMergeInto`, `BuildMergeOperationDeleteBySource`, `BuildMergeOperationUpdateBySource`, `BuildMergeTerminator`) for their respective versions.
### Per-version optimizer matrix

| Version | Optimizer class | Pagination strategy |
|---|---|---|
| v2005 | `SqlServer2005SqlOptimizer` | `ROW_NUMBER`; separates DISTINCT from pagination; wraps UPDATE/DELETE `TOP` |
| v2008 | `SqlServer2008SqlOptimizer` | Same as v2005 (no OFFSET/FETCH) |
| v2012 | `SqlServer2012SqlOptimizer` | `OFFSET n ROWS FETCH NEXT m ROWS ONLY`; `AddOrderByForSkip` injects `ORDER BY (1)` when missing |
| v2014 | `SqlServer2014SqlOptimizer` | Delegates to v2012 (constructor now passes `SqlServerVersion.v2014`; earlier mis-pass of `v2016` fixed in this delta) |
| v2016 | `SqlServer2016SqlOptimizer` | Delegates to v2012 |
| v2017 | `SqlServer2017SqlOptimizer` | Delegates to v2012 |
| v2019 | `SqlServer2019SqlOptimizer` | Delegates to v2012 |
| v2022 | `SqlServer2022SqlOptimizer` | Delegates to v2019 |
| v2025 (Microsoft) | `SqlServer2025SqlOptimizer` | Same as v2022; `CreateConvertVisitor` returns `SqlServer2025SqlExpressionConvertVisitor` |
| v2025 (System) | `SqlServerSystem2025SqlOptimizer` | Same as v2025 Microsoft + `Finalize` marks `float[]`/`Half[]` params as `IsQueryParameter = false` (inline vector literals, no parameterization) |

`SqlServer2025SqlOptimizer` is a new dedicated class (added in this delta) extending `SqlServer2022SqlOptimizer`. Its sole addition is `CreateConvertVisitor` returning `SqlServer2025SqlExpressionConvertVisitor` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2025SqlOptimizer.cs:16--19`). Previously v2025+Microsoft shared `SqlServer2022SqlOptimizer` directly.

`SqlServerSystem2025SqlOptimizer` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSystem2025SqlOptimizer.cs`) now extends `SqlServer2025SqlOptimizer` (was `SqlServer2022SqlOptimizer`). The `SetQueryParameter` visitor marks any `SqlParameter` of type `float[]` or `Half[]` (net8+) as `IsQueryParameter = false`, forcing inline vector literal emission rather than ADO.NET parameterization -- required because `System.Data.SqlClient` has no native vector parameter support (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSystem2025SqlOptimizer.cs:11--31`).

All optimizer versions route through `SqlServerSqlOptimizer.CorrectSqlServerUpdate`, which handles SQL Server's `UPDATE <alias> SET ... FROM ...` form and the `UPDATE TOP n` single-table case (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlOptimizer.cs:63--163`).

### Expression convert visitors

`SqlServerSqlExpressionConvertVisitor` (base, all versions) -- extends [`SqlExpressionConvertVisitor`](../SQL-PROVIDER/INDEX.md):
- `ConvertConcat(SqlConcatExpression)` -- new override (PR #5504): before delegating to the base `SqlConcatExpression` lowering, casts any `NText`/`Text` operands to `NVarChar`/`VarChar` respectively, because SQL Server's `+` and `||` operators reject LOB text types. Uses `PseudoFunctions.MakeCast` for the per-operand cast (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs:21--53`).
- `ConvertSearchStringPredicate` -- wraps case-sensitive LIKE with a `CONVERT(VARBINARY, ...)` equality check for `StartsWith`/`EndsWith`/`Contains`.
- `ConvertSqlBinaryExpression` -- converts float modulo `%` via `CONVERT(INT, ...)`.
- `ConvertConversion` -- default `DECIMAL` precision 38,17; calls `FloorBeforeConvert`.
- `WrapColumnExpression` -- adds mandatory `CAST` for `uint`/`long`/`ulong`/`float`/`double`/`decimal` values and inline parameters.
- `ConvertSqlFunction(LENGTH)` -- `LEN(value + '.') - 1` pattern.
- New in this delta -- date/interval arithmetic lowering (date-difference regression fix, PR #5987). The visitor now supplies the provider hooks of the base interval/temporal lowering: `FinestDateUnit` (`Nanosecond` on >=v2008, `Millisecond` on v2005 where `DATEADD` has no nanosecond part), `IntervalResolution` (`Tick` on >=v2008, `Millisecond` on v2005), `CanLowerIntervalDifference = true`, `ShiftDate` (`DateAdd(part, CAST(amount AS INT), date)` -- amount cast down because DATEADD takes 32-bit), `CountDateBoundaries` (`DateDiff_Big` on >=v2016, otherwise 32-bit `DateDiff` cast to `BIGINT`), and `DatePartName` (unit -> T-SQL part name). Pre-2016 with a nanosecond finest unit, `ElapsedTicks` is overridden to split the elapsed time into days, then seconds, then nanoseconds so every 32-bit `DATEDIFF` count stays in range (the anchor is widened to `datetime2` first). `LowerTemporalArithmetic` widens the temporal operand via `AsDateTime2`/`Widened` (to `datetime2` on >=v2008, `datetime` on v2005) with a mandatory cast, because `DATEADD` rejects nanoseconds on `date`/`smalldatetime`/`datetime`. `datetimeoffset` values are never widened (offset would be lost). (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs:14--197`)
- New in this delta: the float `%` rewrite in `ConvertSqlBinaryExpression` now passes `Precedence.Multiplicative` explicitly to the new `SqlBinaryExpression`, so the renderer no longer parenthesises it.
- New in this delta: `IsWindowOrderByRequired(SqlExtendedFunction)` override returns true for any frame clause, order-dependent ranking/neighbour functions, and `NTILE`/`FIRST_VALUE`/`LAST_VALUE` -- SQL Server rejects these without `ORDER BY` in `OVER` (unframed aggregates such as `SUM(x) OVER ()` stay exempt).
- New in this delta: `ConvertDefaultValue(SqlDefaultValueExpression)` override (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs:379--390`) -- lowers a `default(DateTime)`-style value through a new private `LeastDate(DbDataType)` helper (`:392--407`) that returns the least representable date of the column type: `smalldatetime` -> 1900-01-01, `datetime` -> 1753-01-01, text types (`Char`/`VarChar`/`Text`/`NChar`/`NVarChar`/`NText`) -> `null` (written as string), `date`/`datetime2` and `DateTimeOffset`-typed values -> `null` on >=v2008 (they hold 0001-01-01), and everything else (including all types on v2005) -> 1753-01-01. A non-null least date is passed to the base `RaiseDefaultDate` so the default is raised to a value the type can store. Afterwards, a `DateTimeOffset` result for a type with a least date, or for `Date`/`DateTime2`, is re-emitted as a `DateTime` `SqlValue` from `dateTimeOffset.DateTime`, because the mapping-schema converters write a `DateTimeOffset` through `LocalDateTime`, which moves with the time zone even when clamped.
- New in this delta -- long non-Unicode operand beside a Unicode one (`WidenLongNonUnicodeBesideUnicode`, `Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs:251--305`). A Unicode operand turns a concatenation `nvarchar`, and SQL Server then truncates a non-Unicode operand longer than 4000 characters on conversion, and the running result at 4000 characters until an operand of a MAX type joins it. `ConvertConcat` therefore measures every operand and, when the operands mix Unicode and non-Unicode, casts each non-literal non-Unicode operand longer than 4000 to `NVarChar(MAX)` via `PseudoFunctions.MakeCast`. When the operands before the first MAX one can still sum above 4000, the leftmost non-literal operand is cast to `NVarChar(MAX)` too, so every concat step is MAX.
- New in this delta -- operand measuring (`MeasureStringOperand` / `MeasureByStringArguments` / `Combine`, private `StringOperandShape(Unicode, NonUnicode, Length)` record, `:307--460`). It looks through nodes with no string type of their own (`SqlConcatExpression`, `SqlColumn`, `SqlNullabilityExpression`, `SqlCoalesceExpression` and its lowered `Coalesce` function, `SqlConditionExpression`, `SqlCaseExpression`), through type-preserving functions (`Upper`/`Lower`/`LTrim`/`RTrim`/`Trim`/`Left`/`Right`/`Reverse`, `_typePreservingFunctions`), and treats `Replace` as Unicode when any argument is Unicode. A parameter or an operand of unknown length counts as 1 character, a MAX type as `null` length, and a column mapped only through `DbType` has its length parsed from it (`GetDbTypeLength`: `varchar(3000)` -> 3000, `varchar(max)` -> MAX). Functions typed only by the string default are judged by their string arguments (`MeasureByStringArguments`).
- New in this delta -- `ConvertSqlFunction` handles `PseudoFunctions.REPLACE` (`:595--619`): runs the same widening over the arguments (`concatenation: false`, so only the per-operand cast applies, since REPLACE's result is not the sum of its arguments), and re-types a `Char`/`VarChar` REPLACE result as `NVarChar` (length from the declared type or 4000, or MAX when the value was widened) when any argument is Unicode, so an enclosing concat measures it correctly.
- New in this delta -- time-zone conversion lowering (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs:43--124`). `CanLowerTimeZoneConversion` is true from v2016 (`AT TIME ZONE`; earlier versions have no zone database, so no named-zone form of any kind); `CanLowerFixedOffsetConversion` is true from v2008 (`SWITCHOFFSET` / `TODATETIMEOFFSET` arrived with `datetimeoffset`). Both are decided on `_sqlServerVersion` in the base visitor, not on version visitors, for the reason `FinestDateUnit` gives (later visitors derive from earlier ones and would inherit the wrong answer). `LowerTimeZoneConversion(SqlTimeZoneConversionExpression)`: below v2008 -> `null`; v2008-v2014 -> private `LowerFixedOffsetConversion`; from v2016, a zone that `TryGetZoneOffset` resolves to a fixed offset becomes `SwitchOffset(value, offset)` (`ConvertZone`) or `ToDateTimeOffset(value, offset)` (`AttachZone`), because `AT TIME ZONE` rejects an offset with error 9820 and `ToWallTime` always names a zone; otherwise `({value} AT TIME ZONE {zone})` typed `DateTimeOffset`. For `ToWallTime` the result is cast back to `datetime2` with a mandatory cast (dropping it would leave a `datetimeoffset`, silently turning `ToWallTime` into `ConvertZone`). `LowerFixedOffsetConversion` (2008-2014): `'UTC'` is spelled `+00:00`, any other non-offset zone returns `null` (left unlowered; capabilities already keep the translator from building it); `AttachZone` -> `ToDateTimeOffset`, otherwise `SwitchOffset`, with the same mandatory `datetime2` cast for `ToWallTime`.

`SqlServer2025SqlExpressionConvertVisitor` -- new class (added in this delta). Extends `SqlServer2012SqlExpressionConvertVisitor`. Overrides `ConcatRequiresExplicitStringCast` to return `false` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2025SqlExpressionConvertVisitor.cs:15`): SQL Server 2025's `||` operator auto-coerces non-string operands, so explicit `CAST` on concat arguments is not needed.

Chain: v2005 removes `TIME` cast (unsupported); v2008 re-enables it; v2012 adds `TRY_CONVERT` pseudo-function -> native `TRY_CONVERT(type, expr)`; v2025 skips explicit-string-cast on concat. v2022 optimizer sets `SupportsDistinctAsExistsIntersect = (_sqlServerVersion < v2022)`.
New in this delta: `SqlServer2005SqlExpressionConvertVisitor.ProcessConversion` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2005SqlExpressionConvertVisitor.cs`) now rewrites a `CAST` to `DataType.Date` of a `DateTime`/`DateTimeOffset` expression as `DateAdd(dd, DateDiff(dd, 0, x), 0)` on v2005, which has no `DATE` type, so `.Date` truncates the time part wherever the cast arises (not only via the member translator).

### Member translator hierarchy

The translator chain follows the version-order inheritance: `SqlServerMemberTranslator` (base) <- `SqlServer2005MemberTranslator` <- `SqlServer2008MemberTranslator` <- `SqlServer2012MemberTranslator` <- `SqlServer2016MemberTranslator` <- `SqlServer2017MemberTranslator` <- `SqlServer2022MemberTranslator`.

`SqlServerMemberTranslator` (base) -- extends [`ProviderMemberTranslatorDefault`](../INTERNAL-API/INDEX.md):
- `SqlServerDateFunctionsTranslator` -- maps `DatePart` enum to T-SQL date-part strings; translates `DatePart`, `DateAdd`, `DateDiff`, `MakeDateTime` (string-concat cast fallback), truncate-to-date.
- `TranslateNow` returns `null` (cannot translate -- server doesn't know client's local timezone).
- `TranslateUtcNow` emits `GETUTCDATE()` returning `DateTime`.
- No `TranslateDateTimeOffsetTruncationToDate` / `TranslateDateTimeOffsetDatePart` overrides any more: the `DateFunctionsTranslatorBase` defaults delegate to `TranslateDateTimeTruncationToDate` / `TranslateDateTimeDatePart` (`Source/LinqToDB/Internal/DataProvider/Translation/DateFunctionsTranslatorBase.cs:2910`, `:2871`), which is what the removed overrides did.
- `SqlServerMathMemberTranslator` -- standard math; rounds with explicit `0` precision when none supplied.
- `SqlServerStringMemberTranslator` -- `REPLICATE`-based `LPad`; pre-2017 `string.Join` emulation via `SUBSTRING` of concat (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs:237--260`). `TrimStart`/`TrimEnd` with `trimChars != null` returns `null` (not supported pre-2022) (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs:202--215`).
- `TranslateNewGuidMethod` emits `NewID()`.

New in this delta -- `CreateGuidMemberTranslator` returns `GuidMemberTranslator`; its `TranslateGuildToString` emits `LOWER(CAST(<guid> AS char(36)))` (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs:279--293`). `CreateSqlTypesTranslator` returns `SqlTypesTranslation`, mapping `DateTimeOffset` sql-type conversions to `DataType.DateTime` (`:41--45`). `SqlServerStringMemberTranslator.TranslateIsNullOrWhiteSpace` emits `{value} IS NULL OR {value} NOT LIKE N'%[^WHITESPACES]%'` (`:262--270`).

New in this delta -- `SqlServerStringMemberTranslator.GetReplicateType` (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs:239--245`): the `REPLICATE` function used by `LPad`/`PadLeft` (base and `SqlServer2017MemberTranslator.cs:39`) is now typed `NVarChar` when the padding char is Unicode and the value is not, instead of always taking the value's type. `REPLICATE` returns its string argument's type, so declaring the non-Unicode value type would hide from the enclosing concatenation that the result turns Unicode, and a long `VarChar` value would not be widened beside it (see the concat widening bullets above).

New in this delta -- `SqlServerStringMemberTranslator.TranslateStringJoin` `withoutSeparator` path (PR #5504): when `withoutSeparator=true`, calls `ConfigureConcat` (wraps by coalesce); when `withoutSeparator=false`, calls `ConfigureConcatWsEmulation` with a `SUBSTRING`-based extractor that strips the leading separator. Previously the `withoutSeparator` distinction was absent (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs:237--260`).

| Translator | Extends | Key additions vs parent |
|---|---|---|
| `SqlServer2005MemberTranslator` | `SqlServerMemberTranslator` | `SqlTypes2005Translation` is now an empty subclass of `SqlTypesTranslation` (the former `DATE` -> `DATETIME` sql-type override was removed in this delta, `DATE` truncation on 2005 is handled by the 2005 convert visitor's `ProcessConversion`); truncate-to-date uses `DATEADD(dd, DATEDIFF(dd,0,x), 0)` (no native DATE cast); `TranslateDateTimeTruncationToTime` returns `null` (`SqlServer2005MemberTranslator.cs:42`) -- 2005 has no `TIME`, the cast would be dropped and the whole datetime read back as a `TimeSpan`, so `TimeOfDay` (also `DateTimeOffset.TimeOfDay`, which delegates here) is left to .NET |
| `SqlServer2008MemberTranslator` | `SqlServer2005MemberTranslator` | `DATE` mapped to `DataType.Date`; truncate-to-date uses `CAST(x AS DATE)` with `preserveDbType=true` (PR #5517); `TranslateUtcNow` emits `SYSUTCDATETIME()`; `TranslateZonedUtcNow` emits `CAST(SYSUTCDATETIME() AS datetimeoffset)` (no AT TIME ZONE); `TranslateDateTimeOffsetOffsetMinutes` emits `DatePart(tz, value)` (`SqlServer2008MemberTranslator.cs:36`); `CanReadMixedStorage(forShift, ...)` is `!forShift` (`:48`) -- a value without an offset becomes a `datetimeoffset` at `+00:00` keeping its wall clock, so a component is right but a shift would denote another instant; `TranslateDateTimeTruncationToTime` re-states the base `CAST(x AS TIME)` (`:60`) over the 2005 `null` |
| `SqlServer2012MemberTranslator` | `SqlServer2008MemberTranslator` | `TranslateMakeDateTime` uses `DATETIME2FROMPARTS`/`DATETIMEFROMPARTS` |
| `SqlServer2016MemberTranslator` | `SqlServer2012MemberTranslator` | `TranslateZonedUtcNow` emits `SYSDATETIMEOFFSET() AT TIME ZONE 'UTC'` (first version supporting AT TIME ZONE); `FromNamedZoneFrame` (`SqlServer2016MemberTranslator.cs:26`) re-attaches the offset a zoned value carries in its zone: `ToDateTimeOffset(framed, TranslateDateTimeOffsetOffsetMinutes(zoned))`, returning `null` when the minutes cannot be read |
| `SqlServer2017MemberTranslator` | `SqlServer2016MemberTranslator` | `STRING_AGG` for aggregate string join; `REPLICATE + value` for `PadLeft`; `withoutSeparator` path uses `HasSequenceIndex(0)` to omit the separator argument from the `STRING_AGG` call (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2017MemberTranslator.cs:49--51`) |
| `SqlServer2022MemberTranslator` | `SqlServer2017MemberTranslator` | `GREATEST`/`LEAST` for `Math.Max`/`Math.Min`; `LTRIM(value, trimChars)` / `RTRIM(value, trimChars)` for `TrimStart`/`TrimEnd` with explicit chars (PR #5515) |

New in this delta -- `SqlServer2017MemberTranslator.TranslateStringJoin` `withoutSeparator` correction (PR #5504): when `withoutSeparator=true`, the builder now calls `c.HasSequenceIndex(0)` (value only, no separator argument) rather than `c.HasSequenceIndex(1).TranslateArguments(0)`. The `STRING_AGG` call is built with `factory.Value(valueType, string.Empty)` as the separator placeholder (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2017MemberTranslator.cs:48--55`).

New in this delta -- `SqlServer2022MemberTranslator` adds `SqlServer2022StringMemberTranslator` (PR #5515): overrides `TranslateTrimStart` and `TranslateTrimEnd`. When `trimChars == null`, falls back to the base (LTRIM/RTRIM without arguments). When `trimChars` is provided, emits `LTRIM(value, trimChars)` / `RTRIM(value, trimChars)` using the SQL Server 2022 two-argument forms (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2022MemberTranslator.cs:44--65`). Pre-2022 (base `SqlServerStringMemberTranslator`) returns `null` for any `trimChars != null` call.

The `preserveDbType=true` flag on the 2008 `DATE` cast (PR #5517) prevents the SQL generator from re-applying the column's original `DbType` over the `CAST(x AS DATE)` result -- without it, `DateTime.Date` on a `DateTime2` column would emit `CAST(x AS DATE)` but then have the `DATE` type overridden back to `DateTime2` by the column's metadata.

### Window function member translators

Each member translator's `CreateWindowFunctionsMemberTranslator()` override selects a window-function translator whose capability flags gate which `OVER(...)` constructs the version supports:

- `SqlServerMemberTranslator.CreateWindowFunctionsMemberTranslator` (base, used by v2005/v2008 -- neither `SqlServer2005MemberTranslator` nor `SqlServer2008MemberTranslator` overrides it) returns `SqlServerPre2012WindowFunctionsMemberTranslator`, which disables `IsLeadLagSupported`, `IsFirstLastValueSupported`, `IsPercentRankSupported`, `IsCumeDistSupported`, `IsNthValueSupported`, `IsAggregateWindowFunctionsSupported`, `IsFrameRowsSupported`, `IsFrameRangeSupported`, `IsFrameGroupsSupported`, `IsFrameExclusionSupported`, `IsPercentileContSupported`, `IsPercentileDiscSupported` -- aggregate window functions are rejected even though 2005/2008 technically support them without `ORDER BY`/frames, because the translator always emits an `ORDER BY` inside `OVER`, which SQL Server only allows for aggregates starting at 2012 (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs:295--316`, `:339--343`).
- `SqlServer2012MemberTranslator.CreateWindowFunctionsMemberTranslator` (new in this delta) returns `SqlServerWindowFunctionsMemberTranslator` (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2012MemberTranslator.cs:44--47`): enables ordered-set windowed `PERCENTILE_CONT`/`PERCENTILE_DISC` (`IsOrderedSetWindowedSupported = true`) and bare/variance statistical aggregates (`IsVarianceBareSupported`, `IsVarianceSupported = true`) but names them SQL Server's non-standard spellings -- `StdDevFunctionName`/`StdDevSampFunctionName` both map to `STDEV`, `StdDevPopFunctionName` to `STDEVP`, `VarianceFunctionName`/`VarSampFunctionName` both map to `VAR`, `VarPopFunctionName` to `VARP` -- and still disables `IsNthValueSupported`, `IsFrameGroupsSupported`, `IsFrameExclusionSupported`, `IsPercentileContSupported`/`IsPercentileDiscSupported` (the non-windowed ordered-set forms) (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs:318--337`).
- `SqlServer2022MemberTranslator.CreateWindowFunctionsMemberTranslator` (new in this delta) returns `SqlServer2022WindowFunctionsMemberTranslator`, extending the 2012+ translator with `IsLeadLagNullTreatmentSupported = true` and `IsValueNullTreatmentSupported = true` -- SQL Server 2022 added the `IGNORE NULLS`/`RESPECT NULLS` clause for `FIRST_VALUE`, `LAST_VALUE`, `LAG`, `LEAD`. `NTH_VALUE` stays unsupported, so the `FROM LAST` variant is moot (`Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2022MemberTranslator.cs:67--78`).

### Bulk copy

`SqlServerBulkCopy` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerBulkCopy.cs:16`) extends [`BasicBulkCopy`](../INTERNAL-API/INDEX.md):
- `MaxParameters = 2099`, `MaxSqlLength = 327670`.
- `RequiresMultipleRowsFallback` -- new computed property (this delta): returns `true` when provider is v2005 and `Adapter.SqlServer2005BulkCopyUnsupported` is true (i.e. Microsoft.Data.SqlClient 7.0+ which dropped 2005 BulkCopy support). All three `ProviderSpecificCopy*` overloads check this first and fall back to `MultipleRowsCopy` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerBulkCopy.cs:37--39`).
- `ProviderSpecificCopy*` -- tries to unwrap to a native `SqlConnection`/`SqlTransaction`; if successful, uses `SqlBulkCopy` (wrapper) via `ProviderSpecificCopyInternal(Async)`. Falls back to `MultipleRowsCopy`.
- `MultipleRowsCopy` -- v2005 uses `MultipleRowsCopy2`; all others use `MultipleRowsCopy1`. Wraps bulk with `SET IDENTITY_INSERT <table> ON/OFF` when `KeepIdentity = true`.
- `CreateRowsHelper` -- for `SystemDataSqlClient`, sets `ConvertToParameter` to skip parameterization for `float[]` and (net8+) `Half[]` columns; vector types must be sent inline, not as ADO.NET parameters (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerBulkCopy.cs:386--398`). The `_convertToParameter` predicate additionally gates on `options.BulkCopyOptions.UseParameters` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerBulkCopy.cs:386--391`).
- `ProviderSpecificCopyInternal` maps `BulkCopyOptions` flags to `SqlBulkCopyOptions` enum.

### Schema provider

`SqlServerSchemaProvider` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSchemaProvider.cs`) extends [`SchemaProviderBase`](../INTERNAL-API/INDEX.md):
- `InitProvider` detects Azure (via `@@version` containing `Azure`) and reads `CompatibilityLevel`.
- `GetTables` uses two different SQL branches: Azure (no `sys.extended_properties`) vs on-prem (with description from `INFORMATION_SCHEMA.TABLES` + `sys.extended_properties`). Filters temporal history tables when `CompatibilityLevel >= 130` and `IgnoreSystemHistoryTables`.
- New in this delta: the temporal-history filter is now `AND (t.temporal_type IS NULL OR t.temporal_type <> 1)` (was `AND t.temporal_type <> 1`), so tables with a `NULL` `temporal_type` are no longer dropped by the three-valued comparison (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSchemaProvider.cs:40`).
- Additional overrides for columns, foreign keys, procedures, etc. (body not fully read; pattern follows `SchemaProviderBase` contract).

### Hints

`SqlServerHints` (`Source/LinqToDB/DataProvider/SqlServer/SqlServerHints.cs`) -- `public static partial class` with three nested classes: `Table`, `Join`, `Query`. Constants are string literals matching T-SQL hint syntax. `Table.SpatialWindowMaxCells(int)` generates a `SPATIAL_WINDOW_MAX_CELLS=n` fragment via `[Sql.Expression]`.

`SqlServerHints.generated.cs` -- T4-generated extension methods wiring hint constants into the `WithTableHint`/`WithJoinHint`/`WithQueryHint` pipeline on `ISqlServerSpecificTable<T>` and `ISqlServerSpecificQueryable<T>` (`WITH (NOLOCK)` -> `.With(SqlServerHints.Table.NoLock)`, `OPTION (RECOMPILE)` -> `.Option(SqlServerHints.Query.Recompile)`, etc.).

`SqlServerSqlBuilder.BuildTableExtensions` emits table hints as `WITH (hint1, hint2)` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlBuilder.cs:489--491`). `BuildQueryExtensions` emits query-level hints as `OPTION (hint)` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlBuilder.cs:539--542`). Join hints are injected directly into `JOIN` keyword -- e.g., `INNER LOOP JOIN` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlBuilder.cs:521--534`).

### Extensions surface

`SqlServerExtensions` (`Source/LinqToDB/DataProvider/SqlServer/SqlServerExtensions.cs`) -- FTS extensions: `FreeTextTable<TTable,TKey>` and `ContainsTable<TTable,TKey>` overloads map to `FREETEXTTABLE(...)` / `CONTAINSTABLE(...)` via `[ExpressionMethod]` + `FromSql` raw queries.

`SqlServerSpecificExtensions` -- `AsSqlServer<T>(ITable<T>)` and `AsSqlServer<T>(IQueryable<T>)` return `ISqlServerSpecificTable<T>` / `ISqlServerSpecificQueryable<T>` for hint-scoped extension chaining. The marker interfaces `ISqlServerExtensions`, `ISqlServerSpecificTable<T>` and `ISqlServerSpecificQueryable<T>` are now declared with the bodyless form (`interface X` ending in a semicolon instead of an empty `{ }` body) -- syntax only, no API change.

### SQL Server 2025 additions

`SqlFn` (`Source/LinqToDB/DataProvider/SqlServer/SqlFn.cs:19`) -- `[PublicAPI]` static class of server-side-only T-SQL function mappings via `[Sql.Expression(ProviderName.SqlServer, ...)]`. Covers configuration functions (`@@DBTS`, `@@LANGID`, etc.), cursor functions, date/time, JSON functions, string functions, and more. This is an older pattern (pre-member-translator); new SQL-2025-era functions should use the member translator instead. The class is large but functionally pure -- each member is a `ServerSideOnly` expression.

New in this delta -- query-cache keying for lambda data types. The `Func<SqlType<T>> data_type` overloads of `Cast`, `Convert` (with/without style), `Parse` (with/without culture), `TryCast`, `TryConvert` (with/without style) and `TryParse` (with/without culture) now annotate the `data_type` parameter with a new private `SqlTypeFunction` attribute (a `SqlQueryDependentAttribute` subclass, `Source/LinqToDB/DataProvider/SqlServer/SqlFn.cs:166--194`) instead of plain `[SqlQueryDependent]`. A lambda (`() => SqlType.Int`) is a new delegate per query, so it would never hit the query cache. `ObjectsEqual` compares two `Func<SqlType>` by reference or by the `SqlType` each returns. `PrepareForCache` evaluates a zero-parameter lambda's body when it can be evaluated and replaces it with a constant function (`SqlType.ToFunction()`) returning the resulting `SqlType`, so the lambda is not compiled and called on every cache lookup. The `SqlType<T>` (non-function) overloads keep `[SqlQueryDependent]`.

`SqlType` (`Source/LinqToDB/DataProvider/SqlServer/SqlType.cs:9`) -- `abstract` base; `SqlType<T>` generic subclass. Static factory properties/methods expose all T-SQL type literals as `[Sql.Expression]`-annotated `SqlType<T>` instances for use in `Cast<T>` expressions. Covers all type families including `VECTOR(n)`, `JSON`, `HIERARCHYID`. New in this delta: `SqlType` now has value equality -- `Equals` compares runtime type and the `_dataType` string ordinally, `GetHashCode` hashes the string -- because each call creates a fresh instance and the instance is a query-cache key when passed to `SqlFn`. It also gains `internal virtual Delegate? ToFunction()` (returns `null` on the base), overridden in `SqlType<T>` to return `new Func<SqlType<T>>(() => this)`. `SqlFn`'s `SqlTypeFunction` attribute uses it to replace a lambda data type with a cacheable constant (`Source/LinqToDB/DataProvider/SqlServer/SqlType.cs:24--36`, `:136`).

### Spatial type support

`SqlServerTypes` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerTypes.cs`) -- lazily loads `Microsoft.SqlServer.Types` assembly, registers `SqlHierarchyId`, `SqlGeography`, `SqlGeometry` into the mapping schema. `Configure(SqlServerDataProvider)` calls `AddUdtType` on each found type.

`SystemDataSqlServerAttributeReader` (`Source/LinqToDB/DataProvider/SqlServer/SystemDataSqlServerAttributeReader.cs:26`) -- implements `IMetadataReader`. Reads `[SqlMethod]` and `[SqlUserDefinedType]` attributes from spatial types (three static instances: `SystemDataSqlClientProvider`, `MicrosoftDataSqlClientProvider`, `MicrosoftSqlServerServerProvider` for the three assembly sources). Converts them to `Sql.ExpressionAttribute` / `DataTypeAttribute(DataType.Udt, ...)` mappings at metadata-read time.

### Transient exception / retry

`SqlServerTransientExceptionDetector` (`Source/LinqToDB/DataProvider/SqlServer/SqlServerTransientExceptionDetector.cs:17`) -- static, registration-based. `RegisterExceptionType` is called by `SqlServerProviderAdapter.CreateAdapter` to bind `SqlException`->error-number extractor. `ShouldRetryOn` matches ~22 known transient SQL error codes. `IsHandled` returns the error numbers for additional classification.

`SqlServerRetryPolicy` (`Source/LinqToDB/DataProvider/SqlServer/SqlServerRetryPolicy.cs:13`) -- extends `RetryPolicyBase` (exponential backoff). `ShouldRetryOn` calls `SqlServerTransientExceptionDetector.ShouldRetryOn`; memory-optimized errors (41301--41839) use a shorter delay (`GetNextDelay` returns `TotalSeconds` not `TotalMilliseconds`).

### Decimal materialization

New in this delta. `GetSqlDecimalAttribute` (`Source/LinqToDB/DataProvider/SqlServer/GetSqlDecimalAttribute.cs`) is a public sealed `ValueConverterAttribute` (targets fields/properties, `Configuration = ProviderName.SqlServer`) that reads SQL Server `decimal` through the provider-specific `SqlDecimal` reader instead of the CLR `decimal` reader. Its private `SqlDecimalConverter` maps `SqlDecimal -> decimal` through `SqlServerDecimalUtils.ConvertSqlDecimal` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDecimalUtils.cs`). For values of precision >= 29 that helper retries `SqlDecimal.ConvertToPrecScale(value, 29, scale)` from `min(scale, 28)` down to 0, swallowing `OverflowException`/`SqlTruncateException`, so a value that is too precise for CLR `decimal` is rounded in its least-significant digits instead of failing. A magnitude above `decimal.MaxValue` still throws `OverflowException`.
## Key types

| Type | File | Role |
|---|---|---|
| `SqlServerDataProvider` | `Internal/DataProvider/SqlServer/SqlServerDataProvider.cs` | Abstract base; 18 concrete subclasses per version x provider |
| `SqlServerSqlBuilder` | `Internal/DataProvider/SqlServer/SqlServerSqlBuilder.cs` | Abstract SQL builder base; handles OUTPUT, IDENTITY, temp tables, hints |
| `SqlServer2025SqlBuilder` | `Internal/DataProvider/SqlServer/SqlServer2025SqlBuilder.cs` | v2025 builder; `ConcatBuildStyle.Pipes` (`||`), JSON->native type |
| `SqlServerSqlOptimizer` | `Internal/DataProvider/SqlServer/SqlServerSqlOptimizer.cs` | Optimizer base; `CorrectSqlServerUpdate` handles UPDATE alias pattern |
| `SqlServer2025SqlOptimizer` | `Internal/DataProvider/SqlServer/SqlServer2025SqlOptimizer.cs` | v2025 optimizer; wires `SqlServer2025SqlExpressionConvertVisitor` |
| `SqlServer2025SqlExpressionConvertVisitor` | `Internal/DataProvider/SqlServer/SqlServer2025SqlExpressionConvertVisitor.cs` | Skips explicit-string-cast on concat (2025 `||` auto-coerces) |
| `SqlServerSystem2025SqlOptimizer` | `Internal/DataProvider/SqlServer/SqlServerSystem2025SqlOptimizer.cs` | System.Data.SqlClient v2025; inlines `float[]`/`Half[]` as literals |
| `SqlServerProviderAdapter` | `Internal/DataProvider/SqlServer/SqlServerProviderAdapter.cs` | Dynamic ADO.NET bridge; loads SqlClient, BulkCopy, JSON/Vector types; `SqlServer2005BulkCopyUnsupported` for MC 7.0+ |
| `SqlServerProviderDetector` | `Internal/DataProvider/SqlServer/SqlServerProviderDetector.cs` | Provider auto-detection; version detection via `compatibility_level`; major-version fallback |
| `SqlServerMappingSchema` | `Internal/DataProvider/SqlServer/SqlServerMappingSchema.cs` | Literal generation for all SQL Server date/time + v2025 vector/string types |
| `SqlServerBulkCopy` | `Internal/DataProvider/SqlServer/SqlServerBulkCopy.cs` | BulkCopy via `SqlBulkCopy`; MC7.0+ v2005 fallback; `float[]`/`Half[]` inline |
| `SqlServerSchemaProvider` | `Internal/DataProvider/SqlServer/SqlServerSchemaProvider.cs` | Schema discovery; Azure vs on-prem branches |
| `SqlServerTools` | `DataProvider/SqlServer/SqlServerTools.cs` | Public static entry point |
| `SqlServerOptions` | `DataProvider/SqlServer/SqlServerOptions.cs` | Options record; `BulkCopyType`, `GenerateScopeIdentity` |
| `SqlServerHints` | `DataProvider/SqlServer/SqlServerHints.cs` | Hint constant catalog |
| `SqlFn` | `DataProvider/SqlServer/SqlFn.cs` | Server-side T-SQL function library. Private `SqlTypeFunction` attribute keys lambda data types in the query cache |
| `SqlType` | `DataProvider/SqlServer/SqlType.cs` | Type-safe T-SQL type constructors for CAST. Value equality plus `ToFunction()` for cache keying |
| `SystemDataSqlServerAttributeReader` | `DataProvider/SqlServer/SystemDataSqlServerAttributeReader.cs` | Spatial-type metadata reader |
| `SqlServerTransientExceptionDetector` | `DataProvider/SqlServer/SqlServerTransientExceptionDetector.cs` | Transient SQL error classification |
| `SqlServerRetryPolicy` | `DataProvider/SqlServer/SqlServerRetryPolicy.cs` | Exponential-backoff retry policy |
| `SqlServerTypes` | `Internal/DataProvider/SqlServer/SqlServerTypes.cs` | Spatial type lazy-loader |
| `SqlServerSqlExpressionConvertVisitor` | `Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs` | Expression conversion; NText/Text cast for concat; long non-Unicode operand widening beside Unicode (concat, REPLACE); case-sensitive LIKE; float %; decimal precision |
| `SqlServer2008MemberTranslator` | `Internal/DataProvider/SqlServer/Translation/SqlServer2008MemberTranslator.cs` | DATE and TIME truncation via CAST; SYSUTCDATETIME(); ZonedUtcNow via CAST; `DatePart(tz, ...)` offset minutes; mixed-storage read allowed for components only |
| `SqlServer2016MemberTranslator` | `Internal/DataProvider/SqlServer/Translation/SqlServer2016MemberTranslator.cs` | ZonedUtcNow via `SYSDATETIMEOFFSET() AT TIME ZONE 'UTC'`; `FromNamedZoneFrame` via `ToDateTimeOffset` |
| `SqlServer2022MemberTranslator` | `Internal/DataProvider/SqlServer/Translation/SqlServer2022MemberTranslator.cs` | GREATEST/LEAST; LTRIM/RTRIM with explicit trim chars (PR #5515); adds `SqlServer2022WindowFunctionsMemberTranslator` (IGNORE/RESPECT NULLS) |
| `SqlServerWindowFunctionsMemberTranslator` / `SqlServerPre2012WindowFunctionsMemberTranslator` (nested) | `Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs` | Window-function capability-flag hierarchy: pre-2012 disables aggregate/frame windows; 2012+ enables STDEV/VAR naming + windowed percentile |
| `SqlServerDecimalUtils` | `Internal/DataProvider/SqlServer/SqlServerDecimalUtils.cs` | Internal static `SqlDecimal` -> `decimal` conversion with scale reduction for precision >= 29 |
| `GetSqlDecimalAttribute` | `DataProvider/SqlServer/GetSqlDecimalAttribute.cs` | Opt-in attribute: read SQL Server decimals via `SqlDecimal` reader |
## Files (Tier 1 / Tier 2)

**Tier 1** (11 files, all visited):

| File | Role |
|---|---|
| `Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs` | Core provider; 18 concrete subclasses |
| `Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlBuilder.cs` | SQL builder base |
| `Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlOptimizer.cs` | Optimizer base |
| `Source/LinqToDB/DataProvider/SqlServer/SqlServerTools.cs` | Public entry point |
| `Source/LinqToDB/DataProvider/SqlServer/SqlServerProvider.cs` | Provider enum |
| `Source/LinqToDB/DataProvider/SqlServer/SqlServerVersion.cs` | Version enum |
| `Source/LinqToDB/DataProvider/SqlServer/SqlServerOptions.cs` | Options record |
| `Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderAdapter.cs` | ADO.NET adapter |
| `Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderDetector.cs` | Detection logic |
| `Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerMappingSchema.cs` | Mapping schema |
| `Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerBulkCopy.cs` | Bulk copy |

**Tier 2** (47 files, 47 visited): per-version builders, optimizers, translators (including `SqlServer2008MemberTranslator.cs`, `SqlServer2016MemberTranslator.cs` from PR #5467; new `SqlServer2025SqlBuilder.cs`, `SqlServer2025SqlExpressionConvertVisitor.cs`, `SqlServer2025SqlOptimizer.cs` from this delta), expression-convert visitors, hints, extensions, schema provider, attribute reader, retry policy, factory, marker interfaces. Previously 2 files were deferred (T4 template + generated hints); those are Tier-3 and excluded. Delta added GetSqlDecimalAttribute.cs and SqlServerDecimalUtils.cs as Tier 2 (47 to 49).

## Inbound / outbound dependencies

**Inbound:**
- `DataConnection.UseSqlServer` (EFCore companion, `EFCORE` area) calls `SqlServerTools.GetDataProvider`.
- `SqlServerFactory` is registered via `DataProviderFactoryBase`; config-driven providers call it.
- `SqlServerRetryPolicy` is instantiated by user code; no internal callers.

**Outbound:**
- Extends [`BasicSqlBuilder`](../SQL-PROVIDER/INDEX.md), [`BasicSqlOptimizer`](../SQL-PROVIDER/INDEX.md) -- SQL generation and optimization pipeline.
- Extends [`DynamicDataProviderBase<SqlServerProviderAdapter>`](../INTERNAL-API/INDEX.md) -- ADO.NET lifecycle.
- Extends [`ProviderDetectorBase`](../INTERNAL-API/INDEX.md) -- provider auto-detect infrastructure.
- Extends [`BasicBulkCopy`](../INTERNAL-API/INDEX.md) -- bulk-copy base.
- Extends [`SchemaProviderBase`](../INTERNAL-API/INDEX.md) -- schema discovery base.
- Extends [`ProviderMemberTranslatorDefault`](../INTERNAL-API/INDEX.md) -- member translation.
- Uses [`TypeMapper`](../INTERNAL-API/INDEX.md) (`Internal/Expressions/Types/TypeMapper.cs`) for dynamic adapter wrappers.
- `SqlServerMappingSchema` extends [`LockedMappingSchema`](../MAPPING/INDEX.md).
- `SystemDataSqlServerAttributeReader` implements [`IMetadataReader`](../METADATA/INDEX.md).

## Known issues / debt

- `SqlServer2014SqlOptimizer` previously passed `SqlServerVersion.v2016` instead of `v2014` to its `base` call; fixed in this delta (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2014SqlOptimizer.cs:8`). Kept here as a historical note only.
- `GetConnectionInfo(IsMarsEnabled)` is marked `[Obsolete]` for removal in v7 (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:302`). The `_marsFlags` cache still exists.
- `SqlConnectionStringBuilder` wrapper is `[Obsolete]` for removal in v7 (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderAdapter.cs:193`).
- TODO comment at `SqlServer2025SqlBuilder` VECTOR reader (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs:150`): review implementation after SqlClient adds support for this type.
- TODO comment for `SqlHalfVectorType` (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderAdapter.cs:188--190`): implementation may need adjustment when `SqlClient` adds official `float16` vector support.
- The inheritance chain for builders (2005->2008->2012->2014->2016->2017->2019->2022->2025) causes near-duplicate MERGE logic in both `SqlServer2008SqlBuilder.Merge.cs` and `SqlServer2012SqlBuilder.Merge.cs`. The `SqlServer2012SqlBuilder.Merge.cs` itself notes: TODO: both 2008 and 2012 builders inherit from same base class which leads to duplicate builder logic (`Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2012SqlBuilder.Merge.cs:8`).
- `SqlFn` covers many T-SQL functions with the older `[Sql.Expression]` pattern; new functions (STRING_AGG, GREATEST, LEAST, DATETRUNC) are now added via member translators, creating two parallel extension points.
- `SqlServer2025SqlExpressionConvertVisitor` and `SqlServer2025SqlOptimizer` were added as new files (this delta) but were previously not explicitly present -- prior to this delta, v2025+Microsoft directly used `SqlServer2022SqlOptimizer`. The new classes are minimal but provide the correct extension point for future 2025-specific expression transformations.
- The pre-2012 window-function translator (`SqlServerPre2012WindowFunctionsMemberTranslator`) conservatively rejects aggregate window functions (`SUM`/`AVG`/`MIN`/`MAX`/`COUNT` OVER) entirely on 2005/2008, even though the SQL standard allows them without `ORDER BY`/frames -- the translator always emits `ORDER BY` inside `OVER`, and finer-grained flags to distinguish "aggregate window with ORDER BY" from "aggregate window without ORDER BY" don't exist yet.
- The concat/REPLACE widening heuristic in `SqlServerSqlExpressionConvertVisitor` (`MeasureStringOperand` and helpers) is name-based and shape-based: it recognises type-preserving functions by name (`_typePreservingFunctions`) and guesses unknown-length operands as 1 character (parameters) or 8000/4000 (`MeasureByStringArguments`), so a parameter whose runtime value exceeds 4000 characters next to a Unicode operand is not widened. Provider-local and self-contained, but a new string function needs adding to the list to be looked through.

## See also

- [SQL-PROVIDER area](../SQL-PROVIDER/INDEX.md) -- `BasicSqlBuilder`, `BasicSqlOptimizer`, `ISqlBuilder`, `ISqlOptimizer`
- [INTERNAL-API area](../INTERNAL-API/INDEX.md) -- `DataProviderBase`, `DynamicDataProviderBase`, `BasicBulkCopy`, `ProviderDetectorBase`, `MemberTranslatorBase`, `TypeMapper`, `SchemaProviderBase`
- [MAPPING area](../MAPPING/INDEX.md) -- `MappingSchema`, `LockedMappingSchema`
- [METADATA area](../METADATA/INDEX.md) -- `IMetadataReader`, `SchemaProviderBase`

## Pointers

- `SqlConcatExpression` AST node and `ConcatBuildStyle` enum live in the SQL-PROVIDER area; the v2025 `Pipes` style is the first SQL Server dialect to use non-`+` concat.
- `StringMemberTranslatorBase.ConfigureConcat` / `ConfigureConcatWsEmulation` (base-class helpers) control the `withoutSeparator` branching used in all `TranslateStringJoin` overrides.
- `WindowFunctionsMemberTranslator` base class (shared across providers) defines the capability-flag surface (`IsLeadLagNullTreatmentSupported`, `IsValueNullTreatmentSupported`, `IsOrderedSetWindowedSupported`, etc.) that each SQL Server-version nested translator overrides.
<details><summary>Coverage</summary>

- Tier 1 (visited / total): 11 / 11
- Tier 2 (visited / total): 47 / 47 (100%)
- Tier 3 (skipped, logged): 2 (T4 template + generated hints file -- unchanged, not re-read)

Read (this run -- new files added by PR #5467):
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2008MemberTranslator.cs
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2016MemberTranslator.cs

Read (this run -- delta, prior):
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2005MemberTranslator.cs
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2012MemberTranslator.cs
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2017MemberTranslator.cs
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs (delta around CreateMemberTranslator)
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerBulkCopy.cs (delta around _convertToParameter for Half[])

Read (this run -- delta):
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2025SqlBuilder.cs -- new class; ConcatBuildStyle.Pipes, JSON->JSON type, inherits v2022
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2025SqlExpressionConvertVisitor.cs -- new class; ConcatRequiresExplicitStringCast = false for 2025 || auto-coerce
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2025SqlOptimizer.cs -- new class; wires SqlServer2025SqlExpressionConvertVisitor
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerBulkCopy.cs -- RequiresMultipleRowsFallback for MC 7.0+ v2005 BulkCopy drop; _convertToParameter gated on UseParameters
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs -- vector reader registered for both byte[] and SqlVectorType field types; optimizer switch updated for v2025 split
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerMappingSchema.cs -- ConvertStringToSql2025 with || joiner; SqlServer2025MappingSchema registers float[]/Half[] with BuildVectorLiteral
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderAdapter.cs -- SqlServer2005BulkCopyUnsupported property for MC 7.0+ detection
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs -- ConvertConcat override casting NText/Text operands before lowering
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSystem2025SqlOptimizer.cs -- now extends SqlServer2025SqlOptimizer (was SqlServer2022SqlOptimizer)
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2017MemberTranslator.cs -- withoutSeparator path uses HasSequenceIndex(0), empty-string separator in STRING_AGG
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2022MemberTranslator.cs -- SqlServer2022StringMemberTranslator adds LTRIM/RTRIM with trim-chars (PR #5515)
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs -- SqlServerStringMemberTranslator: TrimStart/TrimEnd returns null for trimChars!=null; TranslateStringJoin withoutSeparator branching corrected

Read (this run -- delta):
- Source/LinqToDB/DataProvider/SqlServer/SqlServerOptions.cs -- unchanged; BulkCopyType default ProviderSpecific, GenerateScopeIdentity default true, no new members
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs -- confirmed: CreateMemberTranslator switch (>=v2022 through v2005); optimizer switch includes v2025+MDC->SqlServer2025SqlOptimizer, v2025+SDC->SqlServerSystem2025SqlOptimizer; MappingSchemaInstance.Get has 18 switch arms; SetParameter handles DataType.Json, Vector32, Vector16
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerMappingSchema.cs -- confirmed: ConvertStringToSql2025 at line 317 uses || joiner; ConvertStringToSql at line 306 uses + joiner
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderDetector.cs -- confirmed: 18 lazy singletons (9 SDC + 9 MDC, including v2025); DetectServerVersion secondary fallback: when compatibility_level < 90, maps major version number (9->v2005 .. 16->v2022, _->v2025)
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2017MemberTranslator.cs -- confirmed: withoutSeparator=true branch calls c.HasSequenceIndex(0), withoutSeparator=false calls c.HasSequenceIndex(1).TranslateArguments(0); separator uses factory.Value(valueType, string.Empty) when withoutSeparator
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs -- confirmed: SqlServerStringMemberTranslator.TranslateStringJoin branches on withoutSeparator; TranslateTrimStart/TranslateTrimEnd return null when trimChars != null

Read (this run -- delta):
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs -- new flags in ctor not previously catalogued (AcceptsOuterExpressionInAggregate, IsCTESupportsOrdering, MaxColumnCount=4096, DefaultNullsOrdering=Smallest, IsInsertOrUpdateWithPredicateSupported/IsUpsertWithMergeLoweringSupported gated on Version>v2005); new SetParameterType override (DbType/SqlDbType mapping incl. Json/Vector16/Vector32)
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2012MemberTranslator.cs -- CreateWindowFunctionsMemberTranslator returns SqlServerWindowFunctionsMemberTranslator (previously undocumented window-function subsystem)
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2022MemberTranslator.cs -- SqlServer2022WindowFunctionsMemberTranslator adds IsLeadLagNullTreatmentSupported/IsValueNullTreatmentSupported for IGNORE/RESPECT NULLS (SQL Server 2022 NULL-treatment clause)
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs -- full window-function translator hierarchy documented (SqlServerPre2012WindowFunctionsMemberTranslator, SqlServerWindowFunctionsMemberTranslator with STDEV/VAR naming); CreateGuidMemberTranslator/GuidMemberTranslator.TranslateGuildToString; CreateSqlTypesTranslator/SqlTypesTranslation; TranslateIsNullOrWhiteSpace

Read (this run -- delta):
- Source/LinqToDB/DataProvider/SqlServer/GetSqlDecimalAttribute.cs -- new public ValueConverterAttribute reading decimals via SqlDecimal
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDecimalUtils.cs -- new SqlDecimal to decimal conversion with scale reduction at precision >= 29
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2014SqlOptimizer.cs -- base ctor now passes v2014 (was v2016)
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs -- IsUpdateOutputRowsSupported = true
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSchemaProvider.cs -- temporal_type filter made NULL-safe
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlBuilder.cs -- Json rendering for JsonDbType parameter type
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs -- date/interval lowering hooks (ShiftDate, CountDateBoundaries, ElapsedTicks, LowerTemporalArithmetic), float % precedence, IsWindowOrderByRequired

Read (this run -- delta):
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs -- new ConvertDefaultValue override plus LeastDate helper: per-type least-date clamping of default date values (smalldatetime 1900, datetime 1753, date/datetime2/datetimeoffset unclamped on >=2008), DateTimeOffset re-emitted as DateTime to avoid time-zone drift


Read (this run -- delta):
- Source/LinqToDB/DataProvider/SqlServer/SqlServerTools.cs -- XML-doc FAQ URL casing only (FAQ.html -> faq.html), no code change
- Source/LinqToDB/DataProvider/SqlServer/SystemDataSqlServerAttributeReader.cs -- XML-doc FAQ URL casing only
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServer2005SqlExpressionConvertVisitor.cs -- ProcessConversion: CAST to Date of DateTime/DateTimeOffset becomes DateAdd(dd, DateDiff(dd, 0, x), 0) on v2005
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerDataProvider.cs -- IsMultiStatementBatchSupported, IsMultipleResultSetsSupported, MaxCombinedCommandLength=8_000_000, MaxCombinedCommandParameters=2098 flags; GetMethodEx for JsonSerializer.Deserialize lookup
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderAdapter.cs -- GetConstructorEx replaces GetConstructor in vector/DataParameter converter expressions (no behaviour change)
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderDetector.cs -- XML-doc FAQ URL casing only
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlBuilder.cs -- OptimizationContext -> RenderContext in BuildTypedExpression parameter-value lookup
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs -- WidenLongNonUnicodeBesideUnicode / MeasureStringOperand family in ConvertConcat, plus REPLACE pseudo-function handling in ConvertSqlFunction
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2005MemberTranslator.cs -- SqlTypes2005Translation ConvertDate override removed (now empty subclass); contradicted prior claim updated in place in the translator table
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2017MemberTranslator.cs -- PadLeft REPLICATE typed through GetReplicateType
- Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs -- new GetReplicateType helper (NVarChar when padding char is Unicode and value is not)

Read (this run -- delta):
- Source/LinqToDB/DataProvider/SqlServer/SqlFn.cs -- new private SqlTypeFunction attribute (ObjectsEqual + PrepareForCache) applied to all Func<SqlType<T>> data_type overloads of Cast/Convert/Parse/TryCast/TryConvert/TryParse
- Source/LinqToDB/DataProvider/SqlServer/SqlType.cs -- value Equals/GetHashCode on _dataType, internal virtual ToFunction() (overridden in SqlType<T>)
- Source/LinqToDB/DataProvider/SqlServer/ISqlServerExtensions.cs -- bodyless interface syntax only
- Source/LinqToDB/DataProvider/SqlServer/ISqlServerSpecificQueryable.cs -- bodyless interface syntax only
- Source/LinqToDB/DataProvider/SqlServer/ISqlServerSpecificTable.cs -- bodyless interface syntax only
- Source/LinqToDB/DataProvider/SqlServer/SqlServerTools.cs -- XML-doc FAQ URL changed to linq2db.github.io/documentation/faq.html, no code change
- Source/LinqToDB/DataProvider/SqlServer/SystemDataSqlServerAttributeReader.cs -- XML-doc FAQ URL change only
- Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerProviderDetector.cs -- XML-doc FAQ URL change only

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Source/LinqToDB/Internal/DataProvider/SqlServer/SqlServerSqlExpressionConvertVisitor.cs` (M) -- new time-zone conversion lowering: `CanLowerTimeZoneConversion` (>=v2016), `CanLowerFixedOffsetConversion` (>=v2008), `LowerTimeZoneConversion`, `LowerFixedOffsetConversion`.
- `Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2005MemberTranslator.cs` (M) -- `TranslateDateTimeTruncationToTime` returns null (no TIME on 2005).
- `Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2008MemberTranslator.cs` (M) -- `TranslateDateTimeOffsetOffsetMinutes` (`DatePart(tz)`), `CanReadMixedStorage`, `TranslateDateTimeTruncationToTime` (CAST to TIME).
- `Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2016MemberTranslator.cs` (M) -- `FromNamedZoneFrame` override via `ToDateTimeOffset`.
- `Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServerMemberTranslator.cs` (M) -- removed `TranslateDateTimeOffsetDatePart` and `TranslateDateTimeOffsetTruncationToDate` overrides (base defaults delegate identically; base read at `DateFunctionsTranslatorBase.cs:2871`, `:2910`).

</details>
