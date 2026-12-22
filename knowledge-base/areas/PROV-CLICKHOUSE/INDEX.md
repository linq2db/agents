---
area: PROV-CLICKHOUSE
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 10/10
coverage_tier_2: 14/14
---

# PROV-CLICKHOUSE

ClickHouse is an OLAP column-store database with a single-dialect linq2db provider that routes through one of three ADO.NET clients. It is the most type-system-rich provider in the codebase: 50+ `DataType` cases, no transactions, no SQL MERGE, no bound parameters at query time, and three distinct bulk-copy strategies depending on which client is loaded.

## Subsystems

### Public surface (`Source/LinqToDB/DataProvider/ClickHouse/`)

**`ClickHouseProvider` enum** -- declares the three supported clients: `Octonica`, `ClickHouseDriver`, `MySqlConnector`, plus `AutoDetect`. This is the user-facing discriminator passed to `ClickHouseTools` and `ClickHouseProviderDetector`.

**`ClickHouseTools`** -- static registration entry point, parallel to `SqlServerTools`, `MySqlTools`, etc. Exposes `AutoDetectProvider` flag, `GetDataProvider(provider, connectionString, ...)`, and three `CreateDataConnection` overloads. Delegates everything to the `ClickHouseProviderDetector` singleton (`Source/LinqToDB/DataProvider/ClickHouse/ClickHouseTools.cs:10`).

**`ClickHouseOptions`** -- `DataProviderOptions<ClickHouseOptions>` record with two fields: `BulkCopyType` (default `ProviderSpecific`) and `UseStandardCompatibleAggregates` (default `false`). When `UseStandardCompatibleAggregates = true`, the optimizer rewrites `MIN`/`MAX`/`SUM`/`AVG` to their `minOrNull`/`maxOrNull`/`sumOrNull`/`avgOrNull` forms for SQL-standard NULL-propagation behavior.

**`ClickHouseSpecificExtensions`** -- provides `AsClickHouse<T>()` on `ITable<T>` and `IQueryable<T>`, returning `IClickHouseSpecificTable<T>` / `IClickHouseSpecificQueryable<T>` that unlock hint extension methods.

**`IClickHouseSpecificTable<T>` / `IClickHouseSpecificQueryable<T>`** -- marker interfaces; internal implementations are `ClickHouseSpecificTable<T>` and `ClickHouseSpecificQueryable<T>`.

**`ClickHouseHints`** (partial class, hand-written + T4-generated) -- hint constants and extension methods:
- `Table.Final = "FINAL"` -- the FINAL modifier applied to a single table (triggers merge of all parts for ReplacingMergeTree reads).
- `Join.*` -- join-algorithm constants: strictness `Outer`, `Semi`, `Anti`, `Any`, `All`, `AsOf`, and the `Global`-prefixed forms (`Global`, `GlobalOuter`, `GlobalSemi`, `GlobalAnti`, `GlobalAny`, `GlobalAll`, `GlobalAsOf`, composed as `$"{Global} {X}"`), plus corresponding `JoinXHint()` extensions on both table and queryable. The `AllOuter`/`AllSemi`/`AllAnti`/`AllAny`/`AllAsOf` constants and their `JoinAllXHint()` extensions are `[Obsolete]` (PR #5555, "TODO: remove in v7"): they were based on an incorrect join-hint model and now alias the plain `Outer`/`Semi`/`Anti`/`Any`/`AsOf` hints.
- `Query.Settings = "SETTINGS"` and `SettingsHint()` / `QueryHint()` for appending `SETTINGS key=val` after the query.
- `FinalHint()`, `FinalInScopeHint()` for per-table or scope-wide FINAL application.
- `TablesInScopeHint()` for broadcast to all tables in a LINQ scope.
- The T4 template (`ClickHouseHints.tt`) generates `ClickHouseHints.generated.cs` with one typed overload per join variant for both queryable and table, keeping the hand-written file uncluttered. The template's `GenerateJoinHint(hint, sqlHint, useInstead)` helper now emits XML docs and, for the deprecated `All*` variants, an `[Obsolete]` attribute that redirects to the `useInstead` hint.

**`ClickHouseRetryPolicy`** -- extends `RetryPolicyBase` with exponential backoff. Handles transient errors via `ClickHouseTransientExceptionDetector`. The `GetNextDelay` override halves the delay interval for error code `3` (ConnectionClosed / memory-optimized path). Mirrors the PROV-SQLSERVER `SqlServerRetryPolicy` pattern (`Source/LinqToDB/DataProvider/ClickHouse/ClickHouseRetryPolicy.cs:87`).

**`ClickHouseTransientExceptionDetector`** -- static class with a `ConcurrentDictionary<Type, Func<Exception, IEnumerable<int>>>` registry. Providers self-register their exception types during adapter construction. Currently only Octonica registers; error codes recognized as transient: `2` (InvalidConnectionState), `3` (ConnectionClosed), `16` (NetworkError). `ShouldRetryOn` also catches bare `TimeoutException`. MySqlConnector path relies on `DbExceptionTransientExceptionDetector` (ADO `IsTransient` flag, conditional on `ADO_IS_TRANSIENT` compile define) (`Source/LinqToDB/DataProvider/ClickHouse/ClickHouseTransientExceptionDetector.cs:43`).

**`ClickHouseFactory`** -- `DataProviderFactoryBase` implementation used by the connection-string factory registration pathway. Maps `assemblyName` attribute to `ClickHouseProvider` enum value (`Source/LinqToDB/DataProvider/ClickHouse/ClickHouseFactory.cs:17`).

### ADO.NET driver matrix

ClickHouse supports three ADO.NET client libraries, each with distinct capability levels:

| Aspect | Octonica (`Octonica.ClickHouseClient`) | ClickHouse.Driver (`ClickHouse.Driver`) | MySqlConnector (MySQL protocol) |
|---|---|---|---|
| Assembly | `Octonica.ClickHouseClient` | `ClickHouse.Driver` | `MySqlConnector` |
| Provider enum | `ClickHouseProvider.Octonica` | `ClickHouseProvider.ClickHouseDriver` | `ClickHouseProvider.MySqlConnector` |
| Bulk copy API | `ClickHouseColumnWriter` (column-oriented) | `ClickHouseBulkCopy` (v < 1.0) or `ClickHouseClient.InsertBinaryAsync` (v 1.0+) | None -- falls back to multi-row INSERT |
| Special types | `DateTimeOffset` readers, `byte[]`/`string` FixedString duality, `DateOnly` (conditional) | `ClickHouseDecimal` (256-bit), `GetIPAddress`, `GetBigInteger`, no DateTimeOffset reader | All values arrive as strings; requires NaN/Infinity parsing for float/double |
| UUID handling | `byte[16]` or `Guid.Parse` string | string `"D"` format | string `"D"` format |
| `IsDBNullAllowed` | Always `true` (Octonica bug workaround) | Schema table `AllowDBNull` column | Schema table |
| Parameters | Disabled (all parameters inlined as literals) | Disabled | Disabled |
| `GetParameterTypeName` (debug SQL) | `ClickHouseDbType` enum name of the parameter | ClickHouse type parsed from `ClickHouseDbParameter.QueryForm` (`{name:type}`) | `MySqlDbType` name via `MySqlProviderAdapter.GetDbType` |

`ClickHouseProviderAdapter` (`Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseProviderAdapter.cs`) wraps each client via the `TypeMapper`/`TypeWrapper` pattern (see [INTERNAL-API](../INTERNAL-API/INDEX.md)). For `MySqlConnector`, it delegates directly to `MySqlProviderAdapter.GetInstance(MySqlProvider.MySqlConnector)` and wraps the result (`ClickHouseProviderAdapter.cs:103`). Singletons are double-checked-locked per provider (`ClickHouseProviderAdapter.cs:23-28`).

**Driver version detection** -- `ClickHouse.Driver` v1.0 introduced `ClickHouseClient` / `InsertOptions` types. The adapter probes for them at load time and populates `CreateDriverClientFactory` / `CreateDriverInsertOptionsFactory` only when present (`ClickHouseProviderAdapter.cs:221-235`).

**Parameter type names** -- the adapter exposes `internal Func<DbParameter, string?>? GetParameterTypeName`, set by every adapter factory, so the SQL builder can print the type the *client* reports for a parameter in debug SQL (the base `DbType`/Size/Precision suffix is misleading here: Octonica reports Precision 38 and Scale 9 for every type). Octonica registers wrappers `OctonicaWrappers.ClickHouseParameter` (`ClickHouseDbType` property) and a mirrored `OctonicaWrappers.ClickHouseDbType` enum (values 0..27 plus ClickHouse-specific codes from 16384 `IpV4` up to 16397 `Variant`), and returns `ClickHouseDbType.ToString()`. ClickHouse.Driver registers `DriverWrappers.ClickHouseDbParameter` with a `QueryForm` getter and extracts the `type` out of `{name:type}` (null when the prefix/suffix does not match, because the client ignores `DbType` and resolves the type from `ClickHouseType` or the value). The MySqlConnector adapter ctor sets it to `Convert.ToString(mySqlProviderAdapter.GetDbType(p))`.

### Provider detection and MySql protocol pass-through

`ClickHouseProviderDetector` (`Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseProviderDetector.cs`) is the auto-detection implementation. Detection priority when `provider == AutoDetect`:

1. String-matching on `ProviderName` / `ConfigurationString`: strings containing both "Octonica" and "ClickHouse" -> Octonica; both "ClickHouse" and "MySql" -> MySqlConnector; "ClickHouse.Driver" -> ClickHouseDriver.
2. Assembly probe fallback: checks for `Octonica.ClickHouseClient.dll`, `ClickHouse.Driver.dll`, `MySqlConnector.dll` in the assembly directory in that priority order.

The cross-provider relationship with PROV-MYSQL: `ClickHouseProviderDetector` does **not** call into `MySqlProviderDetector`. Instead, when ClickHouse-over-MySQL is selected, the ClickHouse adapter wraps `MySqlProviderAdapter` directly (`ClickHouseProviderAdapter.cs:103-117`). The PROV-MYSQL `MySqlProviderDetector` reciprocally short-circuits on connection strings containing "ClickHouse" to avoid claiming those connections as MySQL (see [PROV-MYSQL](../PROV-MYSQL/INDEX.md)).

### SQL builder (`ClickHouseSqlBuilder`)

`ClickHouseSqlBuilder` extends `BasicSqlBuilder` with the following ClickHouse-specific behaviors:

**String concatenation** (PR #5504) -- `ClickHouseSqlBuilder` now overrides `ConcatStyle` to return `ConcatBuildStyle.Function` and `ConcatFunctionName` to return `"concat"` (`ClickHouseSqlBuilder.cs:31-32`). This delegates `SqlConcatExpression` rendering entirely to `BasicSqlBuilder`'s concat machinery, which emits `concat(a, b, ...)`. The previous approach of rewriting string `+` binary expressions inside `ClickHouseSqlExpressionConvertVisitor` has been removed -- the builder-level property is the authoritative path.

**Identifiers** -- backtick quoting (`` ` ``) for non-ASCII-alphanumeric identifiers; FQN format is `database.table` (schema component not used; temporary tables omit the database prefix) (`ClickHouseSqlBuilder.cs:45-53`).

**Type name generation** -- `BuildDataTypeFromDataType` -> `BuildTypeName`: produces ClickHouse-native type strings (`UInt8`, `Int256`, `Decimal128(scale)`, `DateTime64(precision)`, `IPv4`, `UUID`, etc.). Nullable columns wrap the inner type: `Nullable(T)` -- except JSON, which has a separate nullable syntax (`ClickHouseSqlBuilder.cs:135`). Enum8/Enum16 columns must have `DbType` set explicitly; type-name generation throws (`ClickHouseSqlBuilder.cs:180`).

**DDL** -- `BuildEndCreateTableStatement` appends `ENGINE = MergeTree() ORDER BY (pk)` for tables with a primary key, or `ENGINE = Memory()` otherwise (`ClickHouseSqlBuilder.cs:198-228`). `CREATE TEMPORARY TABLE` is used for all temporary variants. `DROP TABLE IF EXISTS` is supported.

**DML mutations** -- ClickHouse uses `ALTER TABLE ... DELETE WHERE ...` and `ALTER TABLE ... UPDATE SET ... WHERE ...` (not standard `DELETE/UPDATE`). Table aliases are disabled for these statements because ClickHouse ALTER mutations do not support aliases (`ClickHouseSqlBuilder.cs:291`, `ClickHouseSqlBuilder.cs:341`). An explicit guard throws on correlated DELETE/UPDATE (joins not supported in mutation context) via `ErrorHelper.ClickHouse.Error_CorrelatedDelete` / `Error_CorrelatedUpdate`.

**MERGE** -- `BuildMergeStatement` throws unconditionally; ClickHouse has no SQL MERGE (`ClickHouseSqlBuilder.cs:31`).

**Parameters** -- `BuildParameter` throws unconditionally; all query parameters are inlined by `ClickHouseSqlOptimizer.DisableParameters` before the builder runs (`ClickHouseSqlBuilder.cs:32`).

**Debug parameter type printing** -- `PrintParameterType(IDataContext, StringBuilder, DbParameter)` override: when `GetProviderTypeName` yields nothing and `GetClientTypeName` (which asks `ClickHouseProviderAdapter.GetParameterTypeName` on the provider parameter from `TryGetProviderParameter`, swallowing any exception) returns a name, it appends that name alone, plus ` -- <DbType>` when the name differs from `parameter.DbType`; otherwise it falls back to `base.PrintParameterType`. The client type name is printed without the base Size/Precision suffix.

**LIMIT/OFFSET** -- `LIMIT skip, take` form (comma-separated); when TAKE is absent but SKIP is present, emits `18446744073709551615` (UInt64 max) as the effective unlimited take (`ClickHouseSqlBuilder.cs:408`). `BuildOffsetLimit` no longer calls `SqlOptimizer.ConvertSkipTake`: it reads `selectQuery.Select.TakeValue` / `SkipValue`, which are resolved during render-prep (`SqlExpressionConvertVisitor.ResolveSkipTakeValues`). `BuildCteBody` creates the nested builder and calls `BuildSql(new SqlSelectStatement(selectQuery), StringBuilder, RenderContext, Indent, ColumnAliasMode.None, null)` -- the old `OptimizationContext` plumbing is gone.

**CTE** -- column list syntax is not supported (ClickHouse GitHub issue #22932); `FixCteAliases` in the optimizer propagates SELECT column aliases directly onto the CTE body columns (`ClickHouseSqlOptimizer.cs:65`). `MATERIALIZED` CTE hint is supported; `NOT MATERIALIZED` is not (`ClickHouseSqlBuilder.cs:424-425`). `RECURSIVE` keyword required.

**INSERT FROM SELECT** -- CTE (`WITH` clause) is repositioned to appear before the SELECT clause rather than before INSERT, matching ClickHouse's grammar (`ClickHouseSqlBuilder.cs:433`).

**Set operations** -- `UNION` maps to `UNION DISTINCT`, `EXCEPT` to `EXCEPT DISTINCT`, `INTERSECT` to `INTERSECT DISTINCT`; all-variants are supported (`ClickHouseSqlBuilder.cs:484`).

**Join hints** -- `BuildJoinType` inspects the last `JoinHint` extension on a join and, when the hint starts with `GLOBAL`, prepends `GLOBAL ` and strips it; the remaining strictness token (`OUTER`/`SEMI`/`ANTI`/`ANY`/`ALL`/`ASOF`) is then embedded verbatim between the join direction and `JOIN` (e.g. `LEFT SEMI JOIN`, `CROSS ... JOIN` for condition-less inner joins) (`ClickHouseSqlBuilder.cs:526-556`). PR #5555 removed the former dedicated `ALL`-prefix branch: `ALL` is now just another strictness token, which is what makes the deprecated `All*` hint aliases harmless.

**Table hints** -- `BuildTableExtensions` emits `TableHint` and `TablesInScopeHint` extensions with `" "` (space) as the prefix separator before the first hint token (`ClickHouseSqlBuilder.cs:512`). PR #5449 fixed a missing space between the table name and the hint keyword (e.g. `FINAL`) that caused malformed SQL when a `TableHint` was applied.

**Typed expressions** -- `BuildTypedExpression` renders `toXxx(value[, scale|precision])` from `ClickHouseConvertFunctions`. PR #5723 removed its manual `BuildStep = Step.TypedExpression` save/restore (convert visitors no longer mutate the cached statement in Transform mode) (`ClickHouseSqlBuilder.cs:567-589`).

**Window function NULL handling** -- `WindowFunctionRespectNullsRequired` emits `RESPECT NULLS` only for `FIRST_VALUE`/`LAST_VALUE`/`NTH_VALUE` (ClickHouse value window functions skip NULLs by default); `LEAD`/`LAG` are excluded because ClickHouse rejects the keyword there ("Function lead does not support RESPECT NULLS") (`ClickHouseSqlBuilder.cs:37-41`). See also the "Window functions" subsystem below for the companion translator-level capability flags.

**DISTINCT predicate** -- uses the IS DISTINCT fallback implementation.

**InsertOrUpdate** -- the provider flag `IsInsertOrUpdateSupported = true` is set deliberately, but the SQL builder and optimizer do not implement it -- the intent is to let the flag flow into query pipeline diagnostics rather than generate broken SQL. The comment in `ClickHouseDataProvider.cs:46` states "we enable InsertOrUpdate deliberately here and then throw exception from SqlBuilder".

**Affected-row counts** -- `ClickHouseDataProvider` sets `SqlProviderFlags.IsAffectedRowsCountSupported = false` (PR #5643): ALTER TABLE UPDATE/DELETE mutations are asynchronous and report no affected-row counts, so features that depend on one (e.g. `UpdateOptimisticWithRefresh`) cannot rely on it here (`ClickHouseDataProvider.cs:50`).

### SQL optimizer (`ClickHouseSqlOptimizer`)

`ClickHouseSqlOptimizer` extends `BasicSqlOptimizer`. Key transformations in `FinalizeStatement`:

1. **`DisableParameters`** -- converts every `SqlParameter` to an inline literal by setting `IsQueryParameter = false`. This is unconditional; no provider configuration overrides it (`ClickHouseSqlOptimizer.cs:47`).
2. **`FixCteAliases`** -- copies CTE field names into the SELECT column aliases of the CTE body, and sets `DoNotSetAliases = true` to block later rewriting (`ClickHouseSqlOptimizer.cs:65`). The propagated name source is `CteField.Name` (changed from `Alias ?? PhysicalName`), aligning the CTE body's column alias with the CTE clause's own field name.
3. **`CorrectUpdateSetters`** -- standard basic-optimizer update-setter normalization.

The optimizer creates `ClickHouseSqlExpressionConvertVisitor` via `CreateConvertVisitor`, passing the `ClickHouseOptions` instance to enable `UseStandardCompatibleAggregates` checks at visitor creation time.

### Date/time coercion helpers (`ClickHouseExpressionExtensions`)

`internal static class ClickHouseExpressionExtensions` (`Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseExpressionExtensions.cs`) holds `ISqlExpressionFactory` extension methods shared by the member translator and the convert visitor, because the `toUnixTimestamp64*` family and the sub-second interval operators refuse `DateTime` / `Date` / `Date32` operands by name:

- `AsDateTime64(expression, keepPrecision = false)` -- wraps the operand in a mandatory `DateTime64` cast. Unconditional: a reported `DateTime64` is as often the mapping schema's default for a CLR `DateTime` as what the server sees (#6115). Skips an existing mandatory `DateTime64` cast (the IN-list visitor revisits its own output every convert pass), a non-null `SqlValue` typed `DateTime64`, and a non-nullable value-type `SqlParameter` typed `DateTime64` (written as a literal). A declared `DateTime64` precision above `DEFAULT_DATETIME64_PRECISION` (7) is kept, below it only with `keepPrecision`. The result type is built from the system type alone so a DbType naming the operand's own ClickHouse type is not carried over.
- `AsDate32(expression)` -- mandatory cast to `DbDataType(typeof(DateTime), DataType.Date32)`.
- `ToUnixTimestamp64Nano(expression)` / `ToUnixTimestamp64Milli(expression)` -- `long`-typed function calls over `AsDateTime64(expression)`.
- `Now(type, utc)` -- `now()` (NotNullable parameters) or `now('UTC')`, typed by `DateTimeType`.
- `DateTimeType(type)` -- `type.WithDataType(DataType.DateTime).WithPrecision(null)`: the server answers a `DateTime` from `now(...)` / `makeDateTime(...)` whatever the mapping schema makes of the CLR type, and a value written beside it takes its type from this one.

### Expression conversion visitor (`ClickHouseSqlExpressionConvertVisitor`)

Key rewrites:

- **Bitwise operators** -- `|` -> `bitOr`, `&` -> `bitAnd`, `^` -> `bitXor`; unary bitwise NOT -> `bitNot`; unary negation -> `negate` (`ClickHouseSqlExpressionConvertVisitor.cs:107`).
- **Decimal arithmetic** -- `%` and `/` on Decimal types cast operands to `Double` first, then cast the result back (ClickHouse issue #39287) (`ClickHouseSqlExpressionConvertVisitor.cs:120`). The rebuilt `%` `SqlBinaryExpression` now carries the original `element.Precedence` (PR #5750); left unstated it defaulted to `Unknown`, which the renderer treats as loosest-binding and so bracketed the node wherever it sat.
- **String concatenation** (PR #5504) -- the previous visitor-level rewrite of string `+` binary expressions into `concat(...)` has been **removed**. Concatenation is now handled entirely at the builder level via `ConcatStyle = ConcatBuildStyle.Function` / `ConcatFunctionName = "concat"` in `ClickHouseSqlBuilder`. The visitor retains `ConcatRequiresExplicitStringCast = false` (`ClickHouseSqlExpressionConvertVisitor.cs:22`).
- **Integer truncating division** (PR #5750) -- `TruncateDivide(value, divisor)` emits `intDiv(value, divisor)` typed `long`, because the ClickHouse `/` operator yields a float even for two integers. `ElapsedTicks` now reuses it (`TruncateDivide(nanoseconds, 100L)`).
- **Interval / elapsed-time lowering** (PR #5750) -- `CanLowerIntervalDifference` and `CanLowerIntervalShift` are `true`. `ElapsedTicks` renders `intDiv(toUnixTimestamp64Nano(end) - toUnixTimestamp64Nano(start), 100)` where both operands go through `Factory.ToUnixTimestamp64Nano` (coerced to `DateTime64(7)` -- a tick is 100 ns, so the division is exact; a `DateTime64` finer than a tick keeps its own precision and is truncated to whole ticks); `date_diff` is avoided as its finest unit is a second. `LowerTemporalArithmetic` renders `temporal +/- toIntervalNanosecond(interval * 100)` with the temporal operand itself coerced by `AsDateTime64` (ClickHouse refuses `addNanoseconds cannot be used with Date32`), and the result typed from the coerced operand. Both are bounded by `long` nanosecond arithmetic: usable span is about 292 years, and ClickHouse wraps silently beyond that, yielding plausible but wrong numbers.
- **IN-list date/time operand** -- `VisitInListPredicate` override: after the base visit, when `Expr1` is typed `DateTime`/`Date`/`Date32`/`DateTime64` and either some list value is `DateTime64` or the list is a single `SqlParameter` beside a computed (non-stored-column) `DateTime`/`DateTimeOffset` operand, `Expr1` is rebuilt through `AsDateTime64` (with `keepPrecision` when it is a stored column). ClickHouse converts the list to the operand's type and refuses a lossy conversion with `Type mismatch in IN or VALUES section`, where a comparison would promote both sides. A `DateOnly` operand is left alone.
- **NTILE window ORDER BY** (PR #5817) -- `IsWindowOrderByRequired(SqlExtendedFunction)` also returns `true` for `NTILE`: an unordered `NTILE` gets a default frame ClickHouse rejects ("Unsupported window frame type for function 'NTILE'"); a sort key restores the default frame it accepts.
- **LIKE** -- `ESCAPE` clause stripped (not supported); `%` and `_` are the escape characters.
- **`startsWith` / `endsWith` / `Contains`** -- mapped to `startsWith`, `endsWith`, and `position` / `positionCaseInsensitive` functions.
- **Aggregate functions** -- when `UseStandardCompatibleAggregates` is set and the result can be nullable, `MIN`/`MAX`/`SUM`/`AVG` are renamed to `minOrNull`/`maxOrNull`/`sumOrNull`/`avgOrNull`.
- **Type casts** -- `ClickHouseConvertFunctions` dictionary maps each `DataType` to its ClickHouse `toXxx` function name (37 entries); `TRY_CONVERT` pseudofunction maps to the `toXxxOrNull` variant. For `Decimal*` and `DateTime64` the scale/precision parameter is appended as a second argument.
- **TRIM for FixedString->String** -- wraps in `TRIM(TRAILING '\x00' FROM ...)`.
- **Interval nulls** -- skip the CAST wrapping for `NULL` literals of interval types (ClickHouse does not support `NULL` literals in interval contexts) (`ClickHouseSqlExpressionConvertVisitor.cs:462`).
- **Default date values** -- `ConvertDefaultValue(SqlDefaultValueExpression)` override delegates to the base `RaiseDefaultDate(expression, LeastDate(dataType))` and falls back to `base.ConvertDefaultValue` when it returns `null`. The private static `LeastDate(DataType)` returns 1970-01-01 for `Date`/`DateTime` (the ClickHouse minimum for those types) and 1900-01-01 for everything else, because the mapping schema writes a date mapped to any other type as `Date32` / `DateTime64` (from 1900-01-01) or refuses it (`ClickHouseSqlExpressionConvertVisitor.cs:334-344`).
- **Time-zone conversion lowering** -- `CanLowerTimeZoneConversion` is true for every kind except `ConvertZone` (a `DateTime64` holds the instant and no reader returns it as an offset); `RequiresConstantTimeZone` is `true` because `toTimeZone` takes a constant zone (a column fails with `Code 44`) (`ClickHouseSqlExpressionConvertVisitor.cs:104`, `:110`). `LowerTimeZoneConversion` (`:117`) goes through the wall clock's text: `ToWallTime` -> `toDateTime64(toString(toTimeZone(v, zone)), 7, 'UTC')`; `AttachZone` with a `TimeSpan` zone -> `toTimeZone(toDateTime64(toString(v), 7, 'UTC') - offset, 'UTC')`; other `AttachZone` -> `toTimeZone(toDateTime64(toString(v), 7, zone), 'UTC')`; any other kind -> `null`.

### Mapping schema (`ClickHouseMappingSchema`)

`ClickHouseMappingSchema` is a `LockedMappingSchema` with three concrete sub-schemas:

- **`OctonicaMappingSchema`** -- adds `byte[]`->`Guid` and `DateTimeOffset`->`DateTime` (UTC extraction) conversions for Octonica wire-format quirks.
- **`ClientMappingSchema`** -- adds `ClickHouseDecimal`->SQL converter for the `ClickHouse.Driver` 256-bit decimal type; incorporates the `DriverDecimalType` mapping schema emitted by the adapter.
- **`MySqlMappingSchema`** -- adds `string`->many numeric converters to handle ClickHouse's habit of returning `"nan"` strings for float NaN via the MySQL protocol (ClickHouse issue #39297) (`ClickHouseMappingSchema.cs:906`). The `StringToFloat` / `StringToDouble` helpers map `"-inf"` / `"inf"` / `"nan"` to the `FloatingPointHelper` constants (`SingleNegativeInfinity`, `DoublePositiveInfinity`, `SingleNaN`, ...) instead of the `float.` / `double.` BCL fields, and otherwise `Parse` with `CultureInfo.InvariantCulture` (`ClickHouseMappingSchema.cs:952-968`).

Default scalar mappings of note:
- `DateTime` / `DateTimeOffset` -> `DateTime64(7)` (precision 7).
- `decimal` -> `Decimal128(10)` (precision 29, scale 10).
- `TimeSpan` -> `IntervalSecond`.
- `IPAddress` -> `IPv6`.
- `BigInteger` -> `Int256`.
- `DateOnly` -> `Date32` (conditional on `SUPPORTS_DATEONLY`).

Literal generators produce typed function-call syntax: `toUInt8(n)`, `toDecimal128('n', scale)`, `toDate32('yyyy-MM-dd')`, `toIPv4('a.b.c.d')`, etc. String literals use single-quote with backslash-escape for `'` and `\`.

`DEFAULT_DATETIME64_PRECISION = 7`, `DEFAULT_DECIMAL_SCALE = 10`, `DEFAULT_FIXED_STRING_LENGTH = 100` are the provider-wide defaults (`ClickHouseMappingSchema.cs:23`).

`DateTimeOffset` literals name UTC: the `DataType.DateTime` case calls `BuildDateTimeLiteral(sb, value.UtcDateTime, utc: true)` and the `Undefined`/`DateTime2`/`DateTime64`/`SmallDateTime`/`DateTimeOffset` case calls `BuildDateTime64Literal(..., utc: true)` (`ClickHouseMappingSchema.cs:560`, `:565`). The UTC formats add `, 'UTC'` to the plain ones (`DATETIME_UTC_FORMAT` `:702`, `DATETIME64_UTC_FORMATS` `:726`, both derived by `Insert` from the plain formats). A bare literal is a wall clock the server reads in its own zone, so on a non-UTC server the instant stored would otherwise differ from the one written. Plain `DateTime` values keep the bare form.

### Bulk copy (`ClickHouseBulkCopy`)

Three `ProviderSpecific` paths, selected at runtime by presence of adapter factory methods:

1. **Octonica `ClickHouseColumnWriter`** -- columnar streaming via `CreateColumnWriter` / `CreateColumnWriterAsync`. Batches rows using `EnumerableHelper.Batch`, builds per-column typed lists, calls `WriteTable` / `WriteTableAsync` per batch, finalizes with `EndWrite` / `EndWriteAsync`. Configures `ClickHouseColumnSettings` for `byte[]` and `string`/enum FixedString columns. Supports `IEnumerable<T>` and `IAsyncEnumerable<T>` (`ClickHouseBulkCopy.cs:153`).
2. **`ClickHouse.Driver` v1.0+ `ClickHouseClient.InsertBinaryAsync`** -- creates a `ClickHouseClient` from the connection string directly, calls `InsertBinaryAsync(table, columns, rows, options, ct)`. Respects `MaxBatchSize`, `MaxDegreeOfParallelism`, `WithoutSession`, `BulkCopyTimeout` via `InsertOptions` (`ClickHouseBulkCopy.cs:594`).
3. **`ClickHouse.Driver` < 1.0 `ClickHouseBulkCopy`** -- wraps the driver's `ClickHouseBulkCopy` class, uses `WriteToServerAsync(IDataReader, ct)`. Supports `WithoutSession` by rebuilding the connection without the `UseSession` flag (`ClickHouseBulkCopy.cs:496`).
4. **Multi-row INSERT fallback** (`MultipleRowsCopy1`) -- used for MySqlConnector and when provider-specific paths fail to initialize. Standard `INSERT INTO t (cols) VALUES (r1), (r2), ...` batch strategy inherited from `BasicBulkCopy`.

The default `BulkCopyType` from `ClickHouseOptions` is `ProviderSpecific`, which selects path 1-3 depending on provider.

### Schema provider (`ClickHouseSchemaProvider`)

Queries `system.tables` and `system.columns` (the ClickHouse system catalog) using LINQ-mapped entities. The `Table` entity maps to `[Table("tables", Database = "system")]` and the `Column` entity to `[Table("columns", Database = "system")]` (`ClickHouseSchemaProvider.cs:205`, `ClickHouseSchemaProvider.cs:217`). Scope is always the current database (`database()` function); cross-database schema loading is not implemented.

Type parsing: `PreParseTypeName` strips `LowCardinality(...)` and `Nullable(...)` wrappers before looking up the type in `_typeMap`. `GetTypeMapping` handles fixed-name types, plus parametric types with `StartsWith` matching (Enum8/16, FixedString, DateTime64, Decimal32/64/128/256, Decimal with precision-based variant selection) (`ClickHouseSchemaProvider.cs:131`).

Foreign keys, stored procedures, and functions are not supported. Views are detected by checking whether `engine` ends with `"View"`. Primary keys are read from the `primary_key` column (comma-separated field list) of `system.tables` (`ClickHouseSchemaProvider.cs:57`).

### Member translator (`ClickHouseMemberTranslator`)

Extends `ProviderMemberTranslatorDefault` with:

- **Date functions** -- `toYear`, `toQuarter`, `toMonth`, `toDayOfYear`, `toDayOfMonth`, `toISOWeek`, `toHour`, `toMinute`, `toSecond`, `toDayOfWeek` (+1 for ISO weekday). `Week` now passes `factory.AsDateTime64(dateTimeExpression)` to `toISOWeek` (previously an inline `toDateTime64(x, 1)` call). `Millisecond` is `((toUnixTimestamp64Milli(x) % 1000) + 1000) % 1000`, with the operand coerced by `ToUnixTimestamp64Milli`: the epoch is negative before 1970 and `%` truncates toward zero, so the remainder is brought back into range (`toMillisecond` would do it in one call but needs ClickHouse 24.6). Date arithmetic via `addYears/Months/Quarters/Weeks/Days/Hours/Minutes/Seconds`; millisecond `addDays` converts through `toUnixTimestamp64Nano` (via `Factory.ToUnixTimestamp64Nano`) / `fromUnixTimestamp64Nano` (`ClickHouseMemberTranslator.cs:110`).
- **`MakeDateTime`** -- maps to `makeDateTime(y,m,d,H,M,S)` or `makeDateTime64(...)` with milliseconds; the no-millisecond form is typed `ClickHouseExpressionExtensions.DateTimeType(dateType)` (plain `DateTime`, no precision).
- **Truncation to date** -- only `TranslateDateTimeTruncationToDate` is overridden; it returns `factory.AsDate32(...)`, a mandatory cast to `DataType.Date32` (`ClickHouseMemberTranslator.cs:237-240`). The former `TranslateDateTimeOffsetTruncationToDate` and `TranslateDateTimeOffsetDatePart` overrides are gone: `DateFunctionsTranslatorBase` now delegates both to the plain `DateTime` translation (`DateFunctionsTranslatorBase.cs:2871`, `:2910`), on an operand already brought into the reading frame, so the result is the same `Date32` cast and the same date-part functions.
- **Truncation to time** -- `toInt64((toUnixTimestamp64Nano(t) - toUnixTimestamp64Nano(toDate32(t))) / 100)` yielding TimeSpan ticks; both nano calls go through `ToUnixTimestamp64Nano`, which applies the `DateTime64` coercion (the former explicit `toDateTime64(t, 7)` wrappers were dropped) (`ClickHouseMemberTranslator.cs:183`). Both `TranslateDateTimeTruncationToTime` and `TranslateDateTimeOffsetTruncationToTime` delegate to the shared `CommonTruncationToTime` static helper (`ClickHouseMemberTranslator.cs:209-217`).
- **DateTimeOffset frame hooks** (`DateFunctionsTranslator`, `ClickHouseMemberTranslator.cs:83-130`) -- `StoresInstant` is true for a `DateTimeOffset` typed `DateTime`/`DateTime2`/`DateTime64`/`SmallDateTime`/`DateTimeOffset` (written as the UTC instant, read back at `+00:00`; `Date`/`Date32` keep the date only). `WallClockType` is `DateTime64(7)` because ClickHouse has no `DateTime2`. `RoundTripsInUtc` is `true`. `CanReadMixedStorage(forShift, outsideValue)` is `!outsideValue` (a value sent to the server loses its offset, so components of it would not match .NET). `FromNamedZoneFrame` re-attaches the source offset as an interval, `toIntervalSecond(timeZoneOffset(toTimeZone({0}, {1})))`, wrapped in an `AttachZone` `SqlTimeZoneConversionExpression`; a `ConvertZone` source is unwrapped to its operand first.
- **`now()` translation** (PR #5467), now all routed through `Factory.Now(type, utc)`:
  - `TranslateNow` -- emits `now()` with no arguments and `ParametersNullabilityType.NotNullable` (`ClickHouseMemberTranslator.cs:227`). Used for `Sql.GetDate()` / `DateTime.Now`.
  - `TranslateServerNow` -- delegates directly to `TranslateNow` (i.e. emits `now()`), with an inline comment explaining that `CURRENT_TIMESTAMP` is a ClickHouse alias for `now()` but triggers parser bugs in some CH versions (`ClickHouseMemberTranslator.cs:219`). This avoids the base class default of emitting `CURRENT_TIMESTAMP`.
  - `TranslateUtcNow` -- emits `now('UTC')` with a `"UTC"` string argument (`ClickHouseMemberTranslator.cs:233`). Used for `DateTime.UtcNow` / `Sql.CurrentTimestampUtc`.
  - `TranslateZonedNow` -- emits `now()` without arguments, using the provided `dbDataType` (`ClickHouseMemberTranslator.cs:240`).
  - `TranslateZonedUtcNow` -- emits `now('UTC')` with `"UTC"` argument, using the provided `dbDataType` (`ClickHouseMemberTranslator.cs:247`).
  - The result type of every variant is `DateTimeType(type)` -- `DataType.DateTime` with precision cleared -- rather than the passed type verbatim.
- **Math** -- `roundBankers` for midpoint rounding; the rounding path first passes the value through `UncutDecimalLiteral(factory, value)` (base helper) before choosing the precision form.
- **Strings** -- `lowerUTF8`, `upperUTF8`, `lengthUTF8`.
  - **`TrimStart` / `TrimEnd`** (PR #5515): `TranslateTrimStart` emits `trimLeft(value)` when no trim characters are specified, or `trim(LEADING {chars} FROM {value})` when trim characters are given. `TranslateTrimEnd` emits `trimRight(value)` or `trim(TRAILING {chars} FROM {value})` (`ClickHouseMemberTranslator.cs:278-297`).
  - **`string.Join`** (PR #5504): `TranslateStringJoin` signature extended with `bool withoutSeparator`. When `withoutSeparator` is `true`, the aggregate is configured with `HasSequenceIndex(0)` (no separator argument from the caller) and an empty-string constant is used as the separator in `arrayStringConcat`. When `false`, the existing `HasSequenceIndex(1).TranslateArguments(0)` path applies (separator at index 0 in arguments) (`ClickHouseMemberTranslator.cs:300-328`).
  - **`string.IsNullOrWhiteSpace`** -- `TranslateIsNullOrWhiteSpace` emits `empty(replaceRegexpAll(coalesce({value}, ''), '<WHITESPACES_REGEX>', ''))`. The `coalesce` handles NULL inline so no separate `IS NULL OR` branch is needed (`ClickHouseMemberTranslator.cs:563`).
- **Guid** -- `generateUUIDv4()` for `Guid.NewGuid()`; `Guid.ToString()` -> `lower(toString(uuid))`. `TranslateNewGuid7Method` maps `Sql.NewGuid7()` / `Guid.CreateVersion7()` to `generateUUIDv7()` -- emitted unconditionally since linq2db has no ClickHouse version-dialect split, though `generateUUIDv7()` itself requires ClickHouse 24.5+ (`ClickHouseMemberTranslator.cs:591-597`). The same cross-provider capability is also implemented by the PostgreSQL18, MariaDB, and DuckDB member translators.
- **Aggregates over booleans** (PR #5725) -- `CreateAggregateFunctionsMemberTranslator()` returns the nested `ClickHouseAggregateFunctionsMemberTranslator`, which sets `IsMinMaxOverBooleanSupported = true`: ClickHouse `Bool` is `UInt8`, so `min`/`max` apply to a comparison directly with no `1/0` fold (`ClickHouseMemberTranslator.cs:49-58`).
- **SqlTypes** -- `Money`/`SmallMoney` -> `Decimal128`; `DateTime2`/`DateTimeOffset` -> `DateTime64`.

### Window functions (`ClickHouseWindowFunctionsMemberTranslator`)

`ClickHouseMemberTranslator.CreateWindowFunctionsMemberTranslator()` returns `ClickHouseWindowFunctionsMemberTranslator`, a nested `WindowFunctionsMemberTranslator` subclass with ClickHouse-specific capability flags (`ClickHouseMemberTranslator.cs:614-632`):

- **Unsupported** -- `IsCumeDistSupported`, `IsFrameGroupsSupported`, `IsFrameExclusionSupported`, `IsPercentileContSupported`, `IsPercentileDiscSupported` all `false`. ClickHouse has no `CUME_DIST`, frame `GROUPS` mode, frame `EXCLUDE`, or `PERCENTILE_CONT`/`PERCENTILE_DISC` equivalents.
- **Supported** -- `IsAggregateDistinctSupported`, `IsVarianceSupported`, `IsVarianceBareSupported`, `IsCorrelationSupported` all `true`; `IsRowNumberNeedsCasting = true`. ClickHouse supports `COVAR_POP`/`COVAR_SAMP`/`CORR` and the explicit `STDDEV_POP`/`STDDEV_SAMP`/`VAR_POP`/`VAR_SAMP`, but not `REGR_*`.
- **Bare STDDEV/VARIANCE mapping** -- ClickHouse has no bare `STDDEV`/`VARIANCE` keyword. Since `Sql.Window.StdDev`/`Variance` are defined as *sample* statistics in linq2db, the bare API maps to the explicit sample functions (`StdDevFunctionName = "STDDEV_SAMP"`, `VarianceFunctionName = "VAR_SAMP"`) rather than being gated off -- same SQL ClickHouse already accepts for the explicit `StdDevSamp`/`VarSamp` calls (`ClickHouseMemberTranslator.cs:622-629`).
- Companion builder-level behavior: `ClickHouseSqlBuilder.WindowFunctionRespectNullsRequired` (see SQL builder section above) restricts `RESPECT NULLS` emission to `FIRST_VALUE`/`LAST_VALUE`/`NTH_VALUE`. Companion visitor-level behavior: `IsWindowOrderByRequired` forces an ORDER BY for `NTILE` (PR #5817).

## Key types

| Type | File | Role |
|---|---|---|
| `ClickHouseDataProvider` (abstract) | `Internal/.../ClickHouseDataProvider.cs` | Base data provider; three concrete sealed subclasses per driver; `IsAffectedRowsCountSupported = false` |
| `ClickHouseOctonicaDataProvider` | same | Concrete for Octonica |
| `ClickHouseDriverDataProvider` | same | Concrete for ClickHouse.Driver |
| `ClickHouseMySqlDataProvider` | same | Concrete for MySqlConnector |
| `ClickHouseSqlBuilder` | `Internal/.../ClickHouseSqlBuilder.cs` | SQL text generation; owns `ConcatStyle=Function` / `ConcatFunctionName="concat"`; `WindowFunctionRespectNullsRequired` gates RESPECT NULLS to FIRST_VALUE/LAST_VALUE/NTH_VALUE; `BuildJoinType` GLOBAL + strictness hints; `PrintParameterType` prints client type names; `BuildOffsetLimit` reads resolved `TakeValue`/`SkipValue` |
| `ClickHouseSqlOptimizer` | `Internal/.../ClickHouseSqlOptimizer.cs` | Statement rewrite; owns DisableParameters and FixCteAliases |
| `ClickHouseSqlExpressionConvertVisitor` | `Internal/.../ClickHouseSqlExpressionConvertVisitor.cs` | Expression-level rewrites; LIKE, bitwise, casts, aggregate suffixes; `intDiv` truncating divide, nanosecond interval difference/shift lowering (operands coerced to DateTime64), NTILE ORDER BY requirement, `ConvertDefaultValue` default-date minimum (`LeastDate`), `VisitInListPredicate` DateTime64 coercion |
| `ClickHouseExpressionExtensions` | `Internal/.../ClickHouseExpressionExtensions.cs` | Factory extensions: `AsDateTime64`, `AsDate32`, `ToUnixTimestamp64Nano/Milli`, `Now`, `DateTimeType` |
| `ClickHouseMappingSchema` | `Internal/.../ClickHouseMappingSchema.cs` | Type mappings, literal generators, three driver-specific sub-schemas |
| `ClickHouseProviderAdapter` | `Internal/.../ClickHouseProviderAdapter.cs` | ADO.NET type wrapping; contains `OctonicaWrappers` (incl. `ClickHouseParameter`, `ClickHouseDbType`) and `DriverWrappers` (incl. `ClickHouseDbParameter`); `GetParameterTypeName` |
| `ClickHouseProviderDetector` | `Internal/.../ClickHouseProviderDetector.cs` | Auto-detection by name/file probe |
| `ClickHouseBulkCopy` | `Internal/.../ClickHouseBulkCopy.cs` | Three ProviderSpecific paths + multi-row fallback |
| `ClickHouseSchemaProvider` | `Internal/.../ClickHouseSchemaProvider.cs` | Schema via `system.tables` / `system.columns` |
| `ClickHouseMemberTranslator` | `Internal/.../Translation/ClickHouseMemberTranslator.cs` | LINQ member -> SQL function mapping; TrimStart/TrimEnd (PR #5515); string.Join withoutSeparator (PR #5504); IsNullOrWhiteSpace via replaceRegexpAll; NewGuid7 -> generateUUIDv7(); CreateWindowFunctionsMemberTranslator(); CreateAggregateFunctionsMemberTranslator(); date parts/now/truncation via `ClickHouseExpressionExtensions` |
| `ClickHouseWindowFunctionsMemberTranslator` (nested) | `Internal/.../Translation/ClickHouseMemberTranslator.cs` | Window-function capability flags; bare STDDEV/VARIANCE mapped to STDDEV_SAMP/VAR_SAMP |
| `ClickHouseAggregateFunctionsMemberTranslator` (nested) | `Internal/.../Translation/ClickHouseMemberTranslator.cs` | `IsMinMaxOverBooleanSupported = true` (PR #5725) |
| `ClickHouseTools` | `DataProvider/ClickHouse/ClickHouseTools.cs` | Public registration API |
| `ClickHouseOptions` | `DataProvider/ClickHouse/ClickHouseOptions.cs` | Provider options record |
| `ClickHouseProvider` (enum) | `DataProvider/ClickHouse/ClickHouseProvider.cs` | Client selector |
| `ClickHouseHints` | `DataProvider/ClickHouse/ClickHouseHints.cs` + `.generated.cs` | Hint constants and extension methods; `All*` join hints obsolete |
| `ClickHouseRetryPolicy` | `DataProvider/ClickHouse/ClickHouseRetryPolicy.cs` | Exponential backoff retry |
| `ClickHouseTransientExceptionDetector` | `DataProvider/ClickHouse/ClickHouseTransientExceptionDetector.cs` | Transient error classification |
| `ClickHouseSpecificExtensions` | `DataProvider/ClickHouse/ClickHouseSpecificExtensions.cs` | `AsClickHouse()` cast |
| `IClickHouseSpecificTable<T>` | `DataProvider/ClickHouse/IClickHouseSpecificTable.cs` | Provider-specific table interface |
| `IClickHouseSpecificQueryable<T>` | `DataProvider/ClickHouse/IClickHouseSpecificQueryable.cs` | Provider-specific queryable interface |
| `ClickHouseFactory` | `DataProvider/ClickHouse/ClickHouseFactory.cs` | Factory for connection-string registration |

## Files (Tier 1 / Tier 2)

### Tier 1 (read in full)

| File | Role |
|---|---|
| `Internal/DataProvider/ClickHouse/ClickHouseDataProvider.cs` | Provider base + three concrete subclasses; `SqlProviderFlags` (incl. `IsAffectedRowsCountSupported = false`), `SetParameter`, `BulkCopy` dispatch |
| `Internal/DataProvider/ClickHouse/ClickHouseSqlBuilder.cs` | SQL text generation |
| `Internal/DataProvider/ClickHouse/ClickHouseSqlOptimizer.cs` | Statement finalization; DisableParameters, FixCteAliases |
| `Internal/DataProvider/ClickHouse/ClickHouseProviderAdapter.cs` | ADO.NET type wrappers; Octonica and Driver wrappers; MySql delegation; `GetParameterTypeName` |
| `Internal/DataProvider/ClickHouse/ClickHouseProviderDetector.cs` | Auto-detection by name/file probe |
| `Internal/DataProvider/ClickHouse/ClickHouseMappingSchema.cs` | Type mappings and literal generators; three sub-schemas |
| `Internal/DataProvider/ClickHouse/ClickHouseBulkCopy.cs` | Three provider-specific bulk-copy paths |
| `DataProvider/ClickHouse/ClickHouseTools.cs` | Public registration entry point |
| `DataProvider/ClickHouse/ClickHouseProvider.cs` | `ClickHouseProvider` enum |
| `DataProvider/ClickHouse/ClickHouseOptions.cs` | Provider options record |

### Tier 2 (read in full -- 100%)

| File | Notes |
|---|---|
| `Internal/DataProvider/ClickHouse/ClickHouseSqlExpressionConvertVisitor.cs` | Bitwise/decimal/LIKE/cast/aggregate rewrites; string concat rewrite removed (PR #5504); `intDiv` truncating divide, interval difference/shift lowering, NTILE ORDER BY (PRs #5750, #5817); `ConvertDefaultValue` -> `RaiseDefaultDate` with `LeastDate`; `VisitInListPredicate` DateTime64 coercion; `AsDateTime64` in interval lowering |
| `Internal/DataProvider/ClickHouse/ClickHouseExpressionExtensions.cs` | New: `AsDateTime64` / `AsDate32` / `ToUnixTimestamp64Nano` / `ToUnixTimestamp64Milli` / `Now` / `DateTimeType` factory helpers (#6115) |
| `Internal/DataProvider/ClickHouse/Translation/ClickHouseMemberTranslator.cs` | Date, math, string, Guid LINQ member translations; TrimStart/TrimEnd added (PR #5515); string.Join withoutSeparator (PR #5504); IsNullOrWhiteSpace via replaceRegexpAll; NewGuid7 -> generateUUIDv7(); nested ClickHouseWindowFunctionsMemberTranslator; nested ClickHouseAggregateFunctionsMemberTranslator (PR #5725); date/now/truncation via `ClickHouseExpressionExtensions` |
| `Internal/DataProvider/ClickHouse/ClickHouseSchemaProvider.cs` | system.tables / system.columns queries |
| `Internal/DataProvider/ClickHouse/ClickHouseSpecificQueryable.cs` | Thin wrapper implementing `IClickHouseSpecificQueryable<T>` |
| `Internal/DataProvider/ClickHouse/ClickHouseSpecificTable.cs` | Thin wrapper implementing `IClickHouseSpecificTable<T>` |
| `DataProvider/ClickHouse/ClickHouseHints.cs` | Hint constants and hand-written extension methods; `All*` join constants obsolete (PR #5555) |
| `DataProvider/ClickHouse/ClickHouseHints.generated.cs` | T4-generated per-hint typed overloads |
| `DataProvider/ClickHouse/ClickHouseRetryPolicy.cs` | Retry policy with Octonica/MySqlConnector transient detection |
| `DataProvider/ClickHouse/ClickHouseTransientExceptionDetector.cs` | Runtime exception-type registry; error code classification |
| `DataProvider/ClickHouse/ClickHouseSpecificExtensions.cs` | `AsClickHouse()` extension methods |
| `DataProvider/ClickHouse/IClickHouseSpecificQueryable.cs` | Public queryable marker interface |
| `DataProvider/ClickHouse/IClickHouseSpecificTable.cs` | Public table marker interface |
| `DataProvider/ClickHouse/ClickHouseFactory.cs` | `DataProviderFactoryBase` for config-based registration |

### Tier 3 (not read)

| File | Reason |
|---|---|
| `DataProvider/ClickHouse/ClickHouseHints.tt` | T4 template; generated output is `ClickHouseHints.generated.cs` (delta run read the diff to document `GenerateJoinHint` changes) |
| `DataProvider/ClickHouse/README.md` | Documentation only; not source |

## Known issues / debt

- **No correlated subqueries** -- `SupportedCorrelatedSubqueriesLevel = 0` is a hard ClickHouse limitation (`ClickHouseDataProvider.cs:54`).
- **No nested joins** -- `IsNestedJoinsSupported = false` (`ClickHouseDataProvider.cs:57`).
- **InsertOrUpdate unimplemented** -- deliberately registered as supported to avoid pipeline assertion failures but will throw at SQL-builder time. No workaround short of raw SQL (`ClickHouseDataProvider.cs:46`).
- **Enum8/Enum16 DDL** -- type-name generation throws; users must provide `DbType` explicitly (`ClickHouseSqlBuilder.cs:180`).
- **JSON type** -- still experimental in ClickHouse; all three providers have known limitations.
- **CTE column list** -- blocked by ClickHouse issue #22932; workaround (`FixCteAliases`) is in place but must be revisited when ClickHouse resolves it (`ClickHouseSqlOptimizer.cs:70`).
- **Engine configuration API** -- `BuildEndCreateTableStatement` only produces `MergeTree(ORDER BY ...)` or `Memory()`; no API to configure `ReplacingMergeTree`, `SummingMergeTree`, `Distributed`, projections, etc. (`ClickHouseSqlBuilder.cs:196`).
- **IPv4 via MySqlConnector** -- ClickHouse issue #39056 means IPv4 values cannot be read back via the MySQL protocol.
- **Octonica `IsDBNullAllowed` workaround** -- always returns `true` because of Octonica issue #55 (`ClickHouseDataProvider.cs:168`).
- **v7 migration TODO** -- `BulkCopyRowsCopied.RowsCopied` is currently `int`; a comment in the new-client bulk-copy path marks it for migration to `long` in v7 (`ClickHouseBulkCopy.cs:638`).
- **`CURRENT_TIMESTAMP` parser bug in ClickHouse** -- `TranslateServerNow` deliberately avoids emitting `CURRENT_TIMESTAMP` and routes through `now()` instead, because `CURRENT_TIMESTAMP` (a ClickHouse alias for `now()`) triggers CH parser bugs in some server versions (`ClickHouseMemberTranslator.cs:221`).
- **`string.Join` ORDER BY with multiple string keys** -- the `TranslateStringJoin` implementation falls back to a no-order-by path when the ORDER BY contains a string DESC key that is not the first key, or when a string DESC first key is combined with other string keys. The fallback invokes `composer.SetFallback(fc => fc.AllowOrderBy(false))` (`ClickHouseMemberTranslator.cs:404-408`).
- **Window function capability gaps** -- `ClickHouseWindowFunctionsMemberTranslator` reports no `CUME_DIST`, no frame `GROUPS` mode, no frame `EXCLUDE`, and no `PERCENTILE_CONT`/`PERCENTILE_DISC` support -- ClickHouse has no native equivalents (`ClickHouseMemberTranslator.cs:616-620`). `LEAD`/`LAG` cannot take `RESPECT NULLS` (ClickHouse parser rejects the keyword there), so `WindowFunctionRespectNullsRequired` only applies it to `FIRST_VALUE`/`LAST_VALUE`/`NTH_VALUE` (`ClickHouseSqlBuilder.cs:37-41`).
- **Deprecated `All*` join hints** -- `Join.AllOuter/AllSemi/AllAnti/AllAny/AllAsOf` and `JoinAll*Hint()` are `[Obsolete]` with "TODO: remove in v7" (PR #5555); they alias the plain hints.
- **Interval arithmetic range** -- nanosecond-based `ElapsedTicks` / `LowerTemporalArithmetic` are exact only within about 292 years of span; ClickHouse wraps silently past that (PR #5750).
- **No affected-row counts** -- `IsAffectedRowsCountSupported = false` because async ALTER mutations report none (PR #5643).
- **Unconditional DateTime64 coercion** -- `AsDateTime64` casts any non-`DateTime64` date/time operand (and any reported `DateTime64` that is not a literal/parameter) because the mapping schema's default and the server's real type cannot be told apart (#6115); `Millisecond` extraction avoids `toMillisecond` (needs ClickHouse 24.6) in favor of a double-modulo.

## Inbound / outbound dependencies

**Inbound:**
- Users call `ClickHouseTools.GetDataProvider()` / `CreateDataConnection()`.
- `DataConnection` and `DataOptions` infrastructure via `ClickHouseOptions`.
- `ClickHouseFactory` is invoked by the connection-string factory infrastructure.

**Outbound:**
- `BasicSqlBuilder`, `BasicSqlOptimizer`, `BasicBulkCopy`, `DynamicDataProviderBase<>`, `SchemaProviderBase` from [SQL-PROVIDER](../SQL-PROVIDER/INDEX.md).
- `TypeMapper`, `TypeWrapper`, `IDynamicProviderAdapter` from [INTERNAL-API](../INTERNAL-API/INDEX.md).
- `LockedMappingSchema`, `MappingSchema`, `DataType`, `DbDataType` from [MAPPING](../MAPPING/INDEX.md).
- `SchemaProviderBase`, `ColumnInfo`, `TableInfo` from [METADATA](../METADATA/INDEX.md).
- `MySqlProviderAdapter.GetInstance(MySqlProvider.MySqlConnector)` and `GetDbType` from PROV-MYSQL -- the MySqlConnector ClickHouse adapter path delegates entirely to the MySQL adapter (`ClickHouseProviderAdapter.cs:103`).
- External assemblies loaded at runtime: `Octonica.ClickHouseClient`, `ClickHouse.Driver`, `MySqlConnector`.

## See also

- [PROV-MYSQL](../PROV-MYSQL/INDEX.md) -- for the MySQL-protocol sharing relationship; `MySqlProviderDetector` excludes ClickHouse strings; `MySqlProviderAdapter` is reused here.
- [SQL-PROVIDER](../SQL-PROVIDER/INDEX.md) -- `BasicSqlBuilder`, `BasicSqlOptimizer`, `BasicBulkCopy` base classes.
- [INTERNAL-API](../INTERNAL-API/INDEX.md) -- `TypeMapper` / `TypeWrapper` dynamic-adapter infrastructure.
- [MAPPING](../MAPPING/INDEX.md) -- `LockedMappingSchema`, `DataType` enum, `DbDataType`.

<details><summary>Coverage</summary>

- Tier 1 (visited / total): 10 / 10
- Tier 2 (visited / total): 14 / 14 (100%)
- Tier 3 (skipped, logged): 2

Read (this run -- delta):
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseSqlBuilder.cs` -- PR #5504: added `ConcatStyle = ConcatBuildStyle.Function` and `ConcatFunctionName = "concat"` properties; delegates `SqlConcatExpression` rendering to `BasicSqlBuilder` concat machinery; replaces the old visitor-level string `+` rewrite
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseSqlExpressionConvertVisitor.cs` -- PR #5504: removed string `+` -> `concat()` binary-expression rewrite; `ConcatRequiresExplicitStringCast = false` retained; no other functional changes
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/Translation/ClickHouseMemberTranslator.cs` -- PR #5515: added `TranslateTrimStart` (`trimLeft` / `trim(LEADING ... FROM ...)`) and `TranslateTrimEnd` (`trimRight` / `trim(TRAILING ... FROM ...)`); PR #5504: `TranslateStringJoin` extended with `bool withoutSeparator` parameter -- when true uses `HasSequenceIndex(0)` and empty-string separator in `arrayStringConcat`

Read (this delta run -- sha 4a478ff14):
- `ClickHouseSqlBuilder.cs` -- PR #5449: `BuildTableExtensions` uses `" "` prefix separator; fixes missing space before table hint token
- `ClickHouseMemberTranslator.cs` -- PR #5467: explicit `TranslateNow`/`TranslateServerNow`/`TranslateUtcNow`/`TranslateZonedNow`/`TranslateZonedUtcNow` overrides; PR #5517: `TranslateDateTimeTruncationToDate` + `TranslateDateTimeOffsetTruncationToDate` both cast to `DataType.Date32`

Read (this delta run -- sha b3340aa9):
- `Source/LinqToDB/DataProvider/ClickHouse/ClickHouseOptions.cs` -- no functional changes; matches existing documentation
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseDataProvider.cs` -- confirmed `IsSupportedSimpleCorrelatedSubqueries = true` and `SupportsPredicatesComparison = true` flags present; no new functional additions beyond prior documentation
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseProviderDetector.cs` -- no changes; string-matching and assembly-probe detection logic matches existing documentation
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/Translation/ClickHouseMemberTranslator.cs` -- added `TranslateIsNullOrWhiteSpace` (emits `empty(replaceRegexpAll(coalesce(v,''), regex, ''))`); confirmed `TranslateDateTimeOffsetTruncationToTime` delegates to `CommonTruncationToTime` shared helper

Read (this delta run -- sha 36ee4f82f):
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseSqlBuilder.cs` -- added `WindowFunctionRespectNullsRequired` override: emits `RESPECT NULLS` for `FIRST_VALUE`/`LAST_VALUE`/`NTH_VALUE` only (ClickHouse rejects the keyword on `LEAD`/`LAG`)
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseSqlOptimizer.cs` -- `FixCteAliases` field source changed from `cte.Fields[i].Alias ?? cte.Fields[i].PhysicalName` to `cte.Fields[i].Name`; no other functional changes
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/Translation/ClickHouseMemberTranslator.cs` -- added `CreateWindowFunctionsMemberTranslator()` returning new nested `ClickHouseWindowFunctionsMemberTranslator` (disables CUME_DIST/frame GROUPS/frame EXCLUDE/PERCENTILE_CONT/PERCENTILE_DISC; enables aggregate-distinct/variance/correlation; maps bare STDDEV/VARIANCE to STDDEV_SAMP/VAR_SAMP; row-number needs casting); added `TranslateNewGuid7Method` mapping `Sql.NewGuid7()`/`Guid.CreateVersion7()` to `generateUUIDv7()`; minor no-op refactor of `TranslateNewGuidMethod`; removed unused `LinqToDB.Internal.Common` using

Read (this run -- delta, sha 05150894e):
- `Source/LinqToDB/DataProvider/ClickHouse/ClickHouseHints.cs` -- PR #5555: join constants reworked (`All`, `GlobalAll` added; `Global*` composed via interpolation; `AllOuter/AllSemi/AllAnti/AllAny/AllAsOf` now `[Obsolete]` aliases of plain hints)
- `Source/LinqToDB/DataProvider/ClickHouse/ClickHouseHints.generated.cs` -- regenerated from the template: XML docs, `[Obsolete]` on `JoinAll*Hint`, `JoinGlobalAllHint`/`JoinAllHint` added
- `Source/LinqToDB/DataProvider/ClickHouse/ClickHouseHints.tt` -- (Tier 3, diff only) `GenerateJoinHint(hint, sqlHint, useInstead)` signature, doc and obsolete emission
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseDataProvider.cs` -- PR #5643: `IsAffectedRowsCountSupported = false`
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseSqlBuilder.cs` -- PR #5555: dedicated `ALL`-prefix branch removed from `BuildJoinType`; PR #5723: `BuildStep` save/restore removed from `BuildTypedExpression`
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseSqlExpressionConvertVisitor.cs` -- PR #5750: `TruncateDivide` (`intDiv`), `CanLowerIntervalDifference`/`CanLowerIntervalShift`, `ElapsedTicks`, `LowerTemporalArithmetic`, `%` precedence carried; PR #5817: `IsWindowOrderByRequired` true for `NTILE`
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/Translation/ClickHouseMemberTranslator.cs` -- PR #5725: nested `ClickHouseAggregateFunctionsMemberTranslator` with `IsMinMaxOverBooleanSupported = true`

Read (this run -- delta, sha 89b5ce162):
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseMappingSchema.cs` -- MySql sub-schema `StringToFloat`/`StringToDouble` now return `FloatingPointHelper.*` NaN/infinity constants instead of `float.`/`double.` BCL fields; no behavioral change
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseSqlExpressionConvertVisitor.cs` -- added `using System`, static `LeastDate(DataType)` and `ConvertDefaultValue` override calling `RaiseDefaultDate` (1970-01-01 for Date/DateTime, else 1900-01-01)

Read (this run -- delta, sha f90c5bcfb):
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseExpressionExtensions.cs` -- new (Tier 2): `AsDateTime64` / `AsDate32` / `ToUnixTimestamp64Nano` / `ToUnixTimestamp64Milli` / `Now` / `DateTimeType` factory helpers (#6115)
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseProviderAdapter.cs` -- added `GetParameterTypeName` (Octonica `ClickHouseDbType` wrapper + enum, ClickHouse.Driver `ClickHouseDbParameter.QueryForm` parse, MySqlConnector `GetDbType`)
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseSqlBuilder.cs` -- `PrintParameterType` / `GetClientTypeName` override; `BuildOffsetLimit` reads `Select.TakeValue`/`SkipValue` instead of `ConvertSkipTake`; `BuildCteBody` uses `RenderContext`
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseSqlExpressionConvertVisitor.cs` -- `ElapsedTicks` via `ToUnixTimestamp64Nano` + `TruncateDivide`; `LowerTemporalArithmetic` coerces the temporal via `AsDateTime64`; new `VisitInListPredicate` DateTime64 coercion
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/Translation/ClickHouseMemberTranslator.cs` -- Week/Millisecond date parts, `makeDateTime` result type, date/time truncation and `now()` routed through the new extensions (the `toDateTime64(x, 7)` wrappers in time truncation dropped); `UncutDecimalLiteral` applied in the Math rounding path

Read (this run -- delta, sha 50e1a763f):
- `Source/LinqToDB/DataProvider/ClickHouse/IClickHouseSpecificQueryable.cs` -- style-only: empty body replaced by a semicolon-terminated interface declaration (`IClickHouseSpecificQueryable<out TSource> : IQueryable<TSource>;`); no API change
- `Source/LinqToDB/DataProvider/ClickHouse/IClickHouseSpecificTable.cs` -- style-only: empty body replaced by a semicolon-terminated interface declaration (`IClickHouseSpecificTable<out TSource> : ITable<TSource> where TSource : notnull;`); no API change

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseMappingSchema.cs` (M) -- read diff in full: DateTimeOffset literals now carry `'UTC'` (`utc` flag on `BuildDateTimeLiteral` / `BuildDateTime64Literal`, new UTC format arrays)
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/ClickHouseSqlExpressionConvertVisitor.cs` (M) -- read diff in full: `CanLowerTimeZoneConversion`, `RequiresConstantTimeZone`, `LowerTimeZoneConversion` added
- `Source/LinqToDB/Internal/DataProvider/ClickHouse/Translation/ClickHouseMemberTranslator.cs` (M) -- read diff in full: added `StoresInstant`, `WallClockType`, `RoundTripsInUtc`, `CanReadMixedStorage`, `FromNamedZoneFrame`; removed the `TranslateDateTimeOffsetDatePart` and `TranslateDateTimeOffsetTruncationToDate` overrides (base now delegates; checked in `DateFunctionsTranslatorBase.cs`)

</details>
