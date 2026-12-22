---
area: PROV-DUCKDB
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 13/13
coverage_tier_2: 4/4
---

# PROV-DUCKDB

DuckDB provider added by PR #5451. DuckDB is an embedded, in-process analytical database (OLAP-oriented, file-based or in-memory). The linq2db integration follows the standard `DynamicDataProviderBase<TAdapter>` pattern with a native Appender bulk-copy path.

## Subsystems

### Provider core (`DuckDBDataProvider`)

`DuckDBDataProvider` extends `DynamicDataProviderBase<DuckDBProviderAdapter>` (Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBDataProvider.cs:23). Key `SqlProviderFlags` set at construction:

- CTE, sub-query ORDER BY, all set operations, APPLY joins (CROSS + OUTER), INSERT-OR-UPDATE, `DISTINCT FROM`, `DISTINCT ON`, predicate comparison -- all enabled.
- `IsDistinctOnSupported = true` (DuckDBDataProvider.cs:40): pairs with `DuckDBSqlBuilder.BuildDistinctModifier`, which emits `DISTINCT ON (...)` via `BuildDistinctOnExpressions`.
- `IsUpdateOutputRowsSupported = true` (DuckDBDataProvider.cs:42, commented `// RETURNING`): UPDATE ... OUTPUT-style row returns are served by the DuckDB RETURNING clause.
- `IsNullsOrderingSupported = true`; `DefaultNullsOrdering = NullsDefaultOrdering.AlwaysLast` (DuckDBDataProvider.cs:31-32): DuckDB places NULL last regardless of sort direction.
- `IsCrossApplyJoinSupportsCondition = true`; `IsOuterApplyJoinSupportsCondition = true` (DuckDBDataProvider.cs:37-38).
- `DefaultMultiQueryIsolationLevel` = `Snapshot` (DuckDB default).
- `RowConstructorSupport` = `CompareToSelect | UpdateLiteral` (DuckDBDataProvider.cs:46-47); the `Update` row feature (row-constructor SET list) was dropped.

Reader mappings handle DuckDB.NET non-standard return types:

- `BLOB` columns arrive as `UnmanagedMemoryStream`; converted to `byte[]` via `ReadStreamToBytes` (DuckDBDataProvider.cs:52-54).
- `TIME` columns arrive as `TimeOnly`; converted to `TimeSpan` or `DateTime` as needed (DuckDBDataProvider.cs:58-62).
- `TIMESTAMPTZ` arrives as `DateTime(Kind=Utc)`; converted to `DateTimeOffset` via `GetFieldValue<DateTimeOffset>` (DuckDBDataProvider.cs:64-66).
- `BITSTRING` default reader is `string`; `BitArray` reads use `GetFieldValue<BitArray>` (DuckDBDataProvider.cs:68-70).
- Bit field type mapped to `byte[]` via `ParseBitString` (DuckDBDataProvider.cs:74): parses a binary-string representation of 0/1 chars into a `byte[]` array, LSB-first per byte.

`SetParameter` strips the `$` prefix from parameter names (DuckDB.NET expects unprefixed names but BulkCopy may pass prefixed ones) and converts `TimeSpan` -> `DateTimeOffset` for `TimeTZ`, `TimeSpan` -> `TimeOnly` for `Time` (net8+), `Binary` -> `byte[]` (DuckDBDataProvider.cs:127-165). `DateTimeOffset` values with `DataType.DateTime` are unwrapped to `dto.DateTime` (DuckDBDataProvider.cs:138-141). The base `SetParameter` is deliberately NOT called (comment at line 154) to avoid DbType being reset to string after value assignment.

`SetParameterType` override (DuckDBDataProvider.cs:170-178): maps `DataType.VarNumeric` -> `DbType.Decimal`; delegates all other types to the base.
### SQL builder (`DuckDBSqlBuilder`)

`DuckDBSqlBuilder` extends `BasicSqlBuilder<DuckDBOptions>` (Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlBuilder.cs:20).

Notable overrides:

- `ConcatStyle` = `ConcatBuildStyle.Pipes` (DuckDBSqlBuilder.cs:36): delegates concatenation to the base builder. This replaces the prior visitor-level rewrite (PR #5504). `ConcatRequiresExplicitStringCast` is `false` in the visitor (DuckDBSqlExpressionConvertVisitor.cs:14), so no CAST wrapping is emitted for string operands.
- `IsRecursiveCteKeywordRequired` = `true`; `SupportsMaterializedCteHint` = `true` (DuckDBSqlBuilder.cs:33-34).
- `BuildDataTypeFromDataType` maps all linq2db `DataType` values to DuckDB SQL types. Includes DuckDB-specific types: HUGEINT/UHUGEINT (Int128/UInt128), BITSTRING, INTERVAL, BIGNUM, TIMETZ, TIME_NS, TIMESTAMP_NS/_MS/_S (precision-dispatched) (DuckDBSqlBuilder.cs:63-125).
- `Convert` (identifier quoting): standard double-quote escaping; parameters rendered with a `$` prefix; `merge_action` pseudo-function maps to lowercase `merge_action` (DuckDBSqlBuilder.cs:132-174). `PrintParameterName` likewise guarantees a single leading `$` when parameter values are printed for logging/debug (DuckDBSqlBuilder.cs:344-349).
- `GetProviderTypeName` (DuckDBSqlBuilder.cs:351-377): supplies the type name shown in the `DECLARE`-style parameter debug output. DuckDB.NET exposes no provider-specific parameter type, so after the base lookup it maps `DbType` to a DuckDB type name (BOOLEAN, TINYINT/UTINYINT, SMALLINT/USMALLINT, INTEGER/UINTEGER, BIGINT/UBIGINT, FLOAT, DOUBLE, DECIMAL for Currency, BIGNUM for VarNumeric, DATE, TIME, TIMESTAMP, TIMESTAMPTZ, UUID); any other `DbType` yields `null`. Debug/logging only, no effect on executed SQL.
- `BuildGetIdentity`: emits a RETURNING clause instead of a post-insert select (DuckDBSqlBuilder.cs:52-61).
- Identity via sequences: DuckDB does not support GENERATED AS IDENTITY with PRIMARY KEY. `BuildCreateTableStatement` prepends a CREATE SEQUENCE IF NOT EXISTS statement before the CREATE TABLE; `BuildCreateTableFieldType` appends a DEFAULT NEXTVAL clause (DuckDBSqlBuilder.cs:203-235). Sequence name formula: tableName_fieldName_seq (`GetIdentitySequenceName`, DuckDBSqlBuilder.cs:449).
- `BuildTruncateTableStatement`: DuckDB ALTER SEQUENCE RESTART is not implemented; TRUNCATE does not reset sequences. Workaround: create a replacement reset sequence and switch the column DEFAULT to it. The old sequence becomes orphaned (DuckDBSqlBuilder.cs:387-430). On DROP TABLE, both the primary and reset sequences are dropped (DuckDBSqlBuilder.cs:276-310).
- `BuildJoinType`: CrossApply -> INNER JOIN LATERAL, OuterApply -> LEFT JOIN LATERAL (DuckDBSqlBuilder.cs:237-246).
- `BuildObjectName`: strips schema/db for temp tables; supports a three-part database.schema.name form (DuckDBSqlBuilder.cs:248-274).
- `GetParameterCastType` (replaces the former `BuildParameter` override, DuckDBSqlBuilder.cs:440-443): returns the parameter own `DbDataType` for `DataType.Interval` and `DataType.Decimal` parameters and `null` otherwise. The base builder uses the returned type to emit an explicit CAST around the parameter, guiding DuckDB operator overload resolution (for example timestamp minus interval, DECIMAL arithmetic). Whether a given reference is cast is decided by the optimizer (see `TuneParameters` below), not by a flag on the shared parameter.
- `BuildCreateTableNullAttribute`: emits NOT NULL only for non-PK non-nullable fields; PK nullability is implicit (DuckDBSqlBuilder.cs:312-316).
- `GetWindowNullsPlacement` -> `WindowNullsPlacement.AfterLastArgument` (DuckDBSqlBuilder.cs:41-44): DuckDB places IGNORE NULLS inside the parentheses after the last argument, e.g. LAG(expr, offset, default IGNORE NULLS), NTH_VALUE(expr, n IGNORE NULLS).
- `BuildDistinctModifier` (DuckDBSqlBuilder.cs:46-50): emits DISTINCT followed by `BuildDistinctOnExpressions`, backing DISTINCT ON queries; paired with `IsDistinctOnSupported = true` on the provider.
### SQL optimizer (`DuckDBSqlOptimizer`)

`DuckDBSqlOptimizer` extends `BasicSqlOptimizer` (Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlOptimizer.cs:8). Notable overrides:

- `ConvertExpressionImpl`: passes all conversions to the base; DuckDB-specific rewrites live in `DuckDBSqlExpressionConvertVisitor`.
- `OptimizeQueryRoot`: no custom logic; inherits base CTE/limit/order normalization.
- No custom join rewriting beyond what the flags control (`IsApplyJoinSupported`, `IsCrossApplyJoinSupportsCondition`, `IsOuterApplyJoinSupportsCondition`).
- `FinalizeStatement` runs, after the base: `MoveOuterReferencesOutOfJoinConditions`, `TuneParameters`, then `CastTimestampValuesOfBetween`.
- `MoveOuterReferencesOutOfJoinConditions` (DuckDBSqlOptimizer.cs:39) / `MoveOuterReferences` (:62): DuckDB rejects a LEFT JOIN inside a correlated query whose ON reads an outer column ("Non-inner join on correlated columns not supported"). For every non-root `SelectQuery`, each LEFT join whose joined table has only INNER nested joins has the ON predicates that depend on outer sources moved into a derived table (`DoNotRemove` subquery) wrapped around the joined source, filtering it in WHERE. An OR condition moves whole (never one disjunct); a predicate reading a nested join's table stays in ON. After a change `SqlQueryColumnNestingCorrector` repairs column nesting. The root query is skipped (statement-level references such as setters/OUTPUT are not fixed by the corrector).
- `CastTimestampValuesOfBetween` (DuckDBSqlOptimizer.cs:126): DuckDB types a BETWEEN parameter by a date bound beside it, dropping the time, and binds a parameter used with differing types as text. A parameter found by `QueryHelper.IsTimestampParameterBesideDate` is replaced everywhere in the statement by a mandatory `SqlCastExpression` to its own type via the nested `CastParametersVisitor` (:142), which also swaps the parameter inside `SqlParameterCastExpression` and leaves inlined-expression nodes alone.
- `TuneParameters` (DuckDBSqlOptimizer.cs:228): a statement-level visitor pass. The `SqlParameter` case disables query-parameter mode for unsupported types. Operand casting moved to a separate `SqlBinaryExpression` case: each operand that is an `IsQueryParameter` `SqlParameter` is replaced via `QueryHelper.EnsureParameterCast(parameter)` and a new `SqlBinaryExpression` is returned. This is deliberate: the previous approach set `p.NeedsCast = true` on the shared parameter from the `SqlParameter` case (with `withStack: true` to inspect the parent), which marked every reference to the parameter; and returning a cast wrapping the parameter from the `SqlParameter` case would map the parameter to a node containing itself, making the replacer expand it endlessly. The cast now marks only the operand in the binary expression; the visitor no longer needs `withStack`. The cast type is supplied by `DuckDBSqlBuilder.GetParameterCastType`.

### SQL expression conversion (`DuckDBSqlExpressionConvertVisitor`)

`DuckDBSqlExpressionConvertVisitor` (Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlExpressionConvertVisitor.cs) carries DuckDB-specific expression rewrites beyond search-string handling and `ConvertConversion`:

- `ConcatRequiresExplicitStringCast` = `false` (line 14).
- `TruncateDivide(value, divisor)`: emits `{0} // {1}` (precedence Multiplicative, `long` typed), the DuckDB integer division, because the DuckDB `/` yields a double even between two integers.
- `CanLowerIntervalDifference` = `true` with `ElapsedTicks(SqlIntervalDifferenceExpression)`: a `Date_Diff` over the `microsecond` unit (exact, DuckDB timestamps hold microseconds) multiplied by `TicksPerMillisecond / 1000` (10 ticks per microsecond) to give ticks. Done through the count rather than the DuckDB `INTERVAL`, which carries months and days alongside microseconds. `TypeParameter` wraps a `SqlParameter` operand in an explicit CAST to its own type, since against a `TIMESTAMP` column the `date_diff` overloads leave an untyped parameter undecided and it gets bound as culture-formatted text that DuckDB cannot parse.
- `CanLowerIntervalShift` = `true` with `LowerTemporalArithmetic(SqlTemporalArithmeticExpression)`: shifts by `To_Microseconds(interval / 10)` (interval type `DataType.Interval`), the tick count passed through `TruncateDivide` so a non-whole-microsecond tick count never hands a fraction to the BIGINT parameter. The temporal operand is cast to `DataType.DateTime2` first because a parameter reaches DuckDB as an untyped literal and DuckDB will not pick between the `+` overloads for string and interval. Emits temporal plus or minus interval per `IsSubtract`. Part of the date-difference / date-shift regression fix (#5987).
- `CanWrapWindowOrderByConstant` = `false`: DuckDB accepts a scalar subquery as a window sort key in general but fails inside a `RANGE` frame (`Serialization Error: Cannot copy BoundSubqueryExpression`). Keeping the caller constant ORDER BY key is safe because DuckDB treats the integer as a constant expression, not an output column position (unlike MySQL 8), so `RANGE` over `ORDER BY 1` covers the whole partition.
- `CanLowerTimeZoneConversion(kind)` = `kind != ConvertZone` (DuckDBSqlExpressionConvertVisitor.cs:21) with `LowerTimeZoneConversion(SqlTimeZoneConversionExpression)` (:24): `TIMESTAMPTZ` keeps only the instant, so (like PostgreSQL) no value bearing a target zone's offset can be produced. `AttachZone` with a `TimeSpan` zone becomes `(({0} - {1}) AT TIME ZONE 'UTC')` (no AT TIME ZONE over an interval); `AttachZone` with a named zone is `({0} AT TIME ZONE {1})` typed `DateTimeOffset`; `ToWallTime` is the same operator typed `DateTime2`; the operand goes through `TypeParameter`. `ConvertZone` is not lowered (returns `null`).

### Provider adapter (`DuckDBProviderAdapter`)

Singleton that loads DuckDB.NET dynamically (Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBProviderAdapter.cs). Key surface:

- `CreateConnection(connectionString)`: factory via reflection-loaded DuckDB.NET assembly.
- DuckDB-native types: `DuckDBDateOnly`, `DuckDBTimeOnly`, `DuckDBTimestamp`, `DuckDBInterval` -- exposed as Type? properties (DuckDBProviderAdapter.cs:50-53), registered via `SetGetFieldValueReader` in `DuckDBDataProvider` ctor.
- `CreateAppender(connection, table)`: creates a DuckDB native Appender object used by `DuckDBBulkCopy` for the Appender path.
- `AppendRow` / `EndRow` / `Flush`: Appender write cycle wrappers.
- `BuildIntervalLiteral(sb, months, days, microSeconds)` (DuckDBProviderAdapter.cs:~196-232): builds the quoted INTERVAL literal text (cast suffix `::INTERVAL`) for a `DuckDBInterval`. Sign-handling fix: months and days are emitted when non-zero (`!= 0`, previously `> 0`, which dropped negative parts), and the driver exposes microseconds as a `ulong` holding signed two-complement, so it is reinterpreted via `unchecked((long)microSeconds)` before formatting (singular `microsecond` for 1 or -1). All-zero still yields `0 microseconds`. Negative intervals now round-trip into literals instead of being silently dropped.

### Mapping schema (`DuckDBMappingSchema`)

`DuckDBMappingSchema` is a singleton that extends `LockedMappingSchema` (Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBMappingSchema.cs:9). It registers:

- Default converters for DuckDB-specific scalar types: Int128, UInt128 (HUGEINT/UHUGEINT), BitArray (BITSTRING).
- DuckDB-specific column type annotations (e.g. TIMESTAMP_NS, HUGEINT, UHUGEINT) via `SetDataType`.
- Scalar string -> BitArray converter using the BitArray(bool[]) ctor.
- Literal builders (`SetValueToSqlConverter`) for float/double (`BuildFloat` / `BuildDouble`): NaN is emitted as a quoted `NaN` cast, infinities via `FloatingPointHelper.IsPositiveInfinity` / `IsNegativeInfinity` (`LinqToDB.Internal.Common`, replacing the direct `double.` / `float.` BCL calls) as quoted `Infinity` / `-Infinity` casts (DuckDBMappingSchema.cs:60-88). Finite floats are cast to FLOAT explicitly (G9) since DuckDB parses numeric literals as DOUBLE.
- Time literal builders: `BuildTimeOnly` (DuckDBMappingSchema.cs:~143-160) now derives the fractional second from `value.Ticks % TimeSpan.TicksPerSecond` rather than `value.Microsecond`. Precision above 6 emits the 7-digit tick fraction (previously TimeTZ also forced 7 digits regardless of precision), otherwise the fraction divided by 10 as 6 digits (microseconds). `BuildTimeSpan` (~line 200) INTERVAL fallback for values outside the TIME range: the days part uses `value.Days` (only when non-zero) and a negative value now emits an explicit leading minus before the negated hh:mm:ss (previously the sign was lost on the time part).
- `Instance` is now lazily created: `static readonly Lazy<MappingSchema> _instance` with `internal static MappingSchema Instance => _instance.Value` (DuckDBMappingSchema.cs:314-316), instead of an eager static initializer, so the schema (which reads `DuckDBProviderAdapter.Instance.MappingSchema`) is built on first use.

### Bulk copy (`DuckDBBulkCopy`)

`DuckDBBulkCopy` (Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBBulkCopy.cs) handles two paths dispatched by `DuckDBOptions.BulkCopyType`:

- `BulkCopyType.ProviderSpecific` (= Appender path): uses DuckDB native Appender API for best performance. Auto-falls back to MultipleRows when the table has unmapped columns or identity columns with nextval() defaults (as documented by the XML doc on `DuckDBOptions.BulkCopyType`). In the Appender value-normalization step (`Append`, DuckDBBulkCopy.cs:~309-315, `SUPPORTS_DATEONLY` only), a `TimeOnly` value for a `DataType.TimeTZ` column is converted to `DateTimeOffset.MinValue + timeOfDay`, since the Appender expects a `DateTimeOffset` for TIMETZ. This sits beside the existing `DateTimeOffset` -> `DateTime` unwrap for `DataType.DateTime`.
- `BulkCopyType.MultipleRows`: standard parametrized multi-row INSERT.
- Default `BulkCopyType` is ProviderSpecific (DuckDBOptions.cs).
### Schema provider (`DuckDBSchemaProvider`)

`DuckDBSchemaProvider` extends `SchemaProviderBase` (Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSchemaProvider.cs). Queries information_schema views for tables, columns, procedures, and foreign keys. Key details:

- Column type mapping: reads DATA_TYPE + NUMERIC_PRECISION/SCALE and maps to linq2db DataType including DuckDB-specific types (HUGEINT, UHUGEINT, BITSTRING, INTERVAL, TIMETZ, TIME WITH TIME ZONE).
- `GetProcedures`: returns empty by default (DuckDB functions are handled separately, not as stored procedures in the schema provider).
- Temp table filtering: tables in information_schema.tables with TABLE_SCHEMA = temp are excluded.

### Member translator (`DuckDBMemberTranslator`)

`DuckDBMemberTranslator` extends `ProviderMemberTranslatorDefault` (DuckDBMemberTranslator.cs:14) and composes four sub-translators:

- `SqlTypesTranslation`: overrides `ConvertMoney` (DECIMAL(19,4)), `ConvertSmallMoney` (DECIMAL(10,4)), `ConvertDateTime`/`ConvertDateTime2` (both -> DataType.DateTime2).
- `DateFunctionsTranslator`: translates `Sql.DatePart` to an EXTRACT expression (DuckDBMemberTranslator.cs:73-110); Millisecond special-cased to EXTRACT(millisecond) modulo 1000 (lines 92-98); DateAdd via typed INTERVAL arithmetic (lines 117-146; the local `ToInterval` helper multiplies the number by an interval unit expression, variable renamed `intervalUnit` in the latest delta, no behavior change); MakeDateTime -> make_timestamp(y,m,d,h,mi,s) (lines 148-175); date/time truncation via CAST (lines 177-191); now-functions emit function-call forms, not bare keywords: `TranslateServerNow`/`TranslateZonedNow` -> now(), `TranslateNow` -> current_localtimestamp(), `TranslateZonedUtcNow` -> plain `now()` typed by the requested `DbDataType` (DuckDBMemberTranslator.cs:228; DuckDB does not keep the original offset, so Now and UtcNow are the same instant, and an AT TIME ZONE 'UTC' would hand back a zone-less wall clock declared as DateTimeOffset that the frame below would convert twice). Changed from the prior bare-keyword forms (CURRENT_TIMESTAMP, LOCALTIMESTAMP, CURRENT_TIMESTAMP AT TIME ZONE UTC): DuckDBs ON CONFLICT DO UPDATE SET binder parses the bare keyword as a column reference (a Binder Error reporting no column named CURRENT_TIMESTAMP), so the function-call form is required for correctness in that context.
- `StringMemberTranslator`: String.Join -> STRING_AGG(value, separator, optional ORDER BY) (DuckDBMemberTranslator.cs:230-298); uses the `AggregateFunctionBuilder` pattern; withoutSeparator path passes an empty string; DISTINCT+ORDER BY is validated (must order by the aggregated value itself, else falls back via `SetFallback`); NULLs ordering via `BuildAggregateNullsOrderBy`, now driven by `translationContext.ProviderFlags.DefaultNullsOrdering` (line 274) rather than a hardcoded AlwaysLast literal -- same effective result for DuckDB (which sets DefaultNullsOrdering to AlwaysLast), but the ordering now follows the provider flag instead of being duplicated as a literal.
- `DuckDBWindowFunctionsMemberTranslator` (extends `WindowFunctionsMemberTranslator`, wired via `CreateWindowFunctionsMemberTranslator()`, DuckDBMemberTranslator.cs:19-40): enables `IsLeadLagNullTreatmentSupported` / `IsValueNullTreatmentSupported` (IGNORE NULLS for LEAD/LAG/FIRST_VALUE/LAST_VALUE/NTH_VALUE; DuckDB does not support NTH_VALUE FROM FIRST/LAST), `IsWindowFilterSupported` (native FILTER (WHERE ...) on aggregate window functions instead of CASE-WHEN emulation), `IsAggregateDistinctSupported` (SUM(DISTINCT x) OVER (...)), `IsOrderedSetFilterSupported` (FILTER on PERCENTILE_CONT/DISC WITHIN GROUP), and the full statistical/regression set (`IsVarianceSupported`, `IsVarianceBareSupported`, `IsCorrelationSupported`, `IsLinearRegressionSupported`, `IsMedianSupported`). IGNORE NULLS placement is provided by `DuckDBSqlBuilder.GetWindowNullsPlacement` -> AfterLastArgument.
- `TranslateNewGuidMethod`: Guid.NewGuid() -> non-pure uuid() function (DuckDBMemberTranslator.cs:42-46).
- DateTimeOffset zone framing in `DateFunctionsTranslator`: `RoundTripsInUtc` = `true` (DuckDBMemberTranslator.cs:237); `ToDateTimeOffsetFrame` (:239) wraps the value as a `SqlTimeZoneConversionExpression` `ToWallTime` in `'UTC'` typed `DateTime2`; `FromDateTimeOffsetFrame` (:250) attaches `'UTC'` back (`AttachZone`); `FromNamedZoneFrame` (:268) re-attaches the source's offset as a fixed `INTERVAL` computed as the difference of the wall time in the zone and in UTC (`ConvertZone` re-expresses its operand's instant), which the convert visitor lowers via `LowerTimeZoneConversion`.
- `TranslateDateTimeOffsetTruncationToDate` (DuckDBMemberTranslator.cs:184): `CAST(CAST(x AS DATE) AS TIMESTAMP)` with the outer cast mandatory, so a parameter compared with it is not bound as `DATE` and does not lose its time of day. The former `TranslateDateTimeOffsetDatePart` override (delegating to `TranslateDateTimeDatePart`) was removed; the base implementation now serves DateTimeOffset date parts.
- `TranslateNewGuid7Method`: the Guid v7 equivalent -> non-pure uuidv7() function (DuckDBMemberTranslator.cs:48-54). Requires DuckDB 1.3.0+; emitted unconditionally since DuckDB has no version-dialect split in linq2db.
### Public API layer (`DuckDB` namespace)

`Source/LinqToDB/DataProvider/DuckDB/` contains the public-facing surface:

- `DuckDBTools` (DuckDBTools.cs): `UseDuckDB()` extension on `DataOptions` with connection-string overloads; `GetDuckDBConnection()` extension on `IDataContext`.
- `DuckDBOptions` (DuckDBOptions.cs): single option -- `BulkCopyType` (default ProviderSpecific). Uses native DuckDB Appender for best performance with automatic fallback to MultipleRows when the table has unmapped columns or identity columns with nextval() defaults.
- `DuckDBFactory` (DuckDBFactory.cs): `IDataProviderFactory` implementation used by connection-string-based provider resolution.
- `ProviderName.DuckDB` = DuckDB.

## Key types

| Type | File | Role |
|---|---|---|
| `DuckDBDataProvider` | Internal/.../DuckDB/DuckDBDataProvider.cs | Main provider: flags, readers, parameter handling |
| `DuckDBSqlBuilder` | Internal/.../DuckDB/DuckDBSqlBuilder.cs | SQL emitter (incl. parameter debug type names) |
| `DuckDBSqlOptimizer` | Internal/.../DuckDB/DuckDBSqlOptimizer.cs | Query optimizer: parameter casts, outer-reference LEFT JOIN rewrite, BETWEEN timestamp casts |
| `DuckDBSqlExpressionConvertVisitor` | Internal/.../DuckDB/DuckDBSqlExpressionConvertVisitor.cs | Expression converter: integer divide, interval-difference / interval-shift lowering, window ORDER BY constant policy |
| `DuckDBProviderAdapter` | Internal/.../DuckDB/DuckDBProviderAdapter.cs | Dynamic-load adapter for DuckDB.NET (incl. INTERVAL literal builder) |
| `DuckDBMappingSchema` | Internal/.../DuckDB/DuckDBMappingSchema.cs | Type mappings + converters + float/time literal builders |
| `DuckDBBulkCopy` | Internal/.../DuckDB/DuckDBBulkCopy.cs | Appender + multi-row bulk-copy |
| `DuckDBSchemaProvider` | Internal/.../DuckDB/DuckDBSchemaProvider.cs | Schema introspection |
| `DuckDBMemberTranslator` | Internal/.../DuckDB/Translation/DuckDBMemberTranslator.cs | LINQ -> SQL date/string/type translation |
| `DuckDBWindowFunctionsMemberTranslator` | Internal/.../DuckDB/Translation/DuckDBMemberTranslator.cs (nested) | Window-function capability flags (IGNORE NULLS, FILTER, DISTINCT, variance/correlation/regression/median) |
| `DuckDBOptions` | DataProvider/DuckDB/DuckDBOptions.cs | Public option: BulkCopyType |
| `DuckDBTools` | DataProvider/DuckDB/DuckDBTools.cs | Public: UseDuckDB(), GetDuckDBConnection() |
| `DuckDBFactory` | DataProvider/DuckDB/DuckDBFactory.cs | IDataProviderFactory |
## Files (Tier 1 / Tier 2)

**Tier 1 (13/13 read)**

| File | Notes |
|---|---|
| Internal/.../DuckDB/DuckDBDataProvider.cs | Provider core, flags, readers, parameter handling |
| Internal/.../DuckDB/DuckDBSqlBuilder.cs | SQL emitter |
| Internal/.../DuckDB/DuckDBSqlOptimizer.cs | Query optimizer |
| Internal/.../DuckDB/DuckDBSqlExpressionConvertVisitor.cs | Expression converter |
| Internal/.../DuckDB/DuckDBProviderAdapter.cs | Dynamic adapter |
| Internal/.../DuckDB/DuckDBMappingSchema.cs | Mapping schema |
| Internal/.../DuckDB/DuckDBBulkCopy.cs | Bulk copy |
| Internal/.../DuckDB/DuckDBSchemaProvider.cs | Schema provider |
| Internal/.../DuckDB/Translation/DuckDBMemberTranslator.cs | Member translator |
| DataProvider/DuckDB/DuckDBOptions.cs | Public options |
| DataProvider/DuckDB/DuckDBTools.cs | Public tools |
| DataProvider/DuckDB/DuckDBFactory.cs | Provider factory |
| DataProvider/DuckDB/DuckDBExtensions.cs | Public extension methods |

**Tier 2 (4/4 read)**

| File | Notes |
|---|---|
| Tests/Linq/DuckDB/*.cs (test fixtures) | Sampled for feature coverage |
| Tests/Linq/DuckDB/DuckDBTests.cs | Core integration tests |
| Tests/Linq/DuckDB/DuckDBBulkCopyTests.cs | Bulk-copy tests |
| Tests/Linq/DuckDB/DuckDBSpecificTests.cs | DuckDB-specific dialect tests |

## Inbound / outbound dependencies

**Inbound:** `DataConnection`, `DataOptions`, bulk-copy infrastructure call into `DuckDBDataProvider` / `DuckDBBulkCopy`. `DuckDBFactory` is registered by the DI layer.

**Outbound:**
- `DuckDB.NET` (NuGet, loaded dynamically via `DuckDBProviderAdapter`)
- `BasicSqlBuilder`, `BasicSqlOptimizer`, `DynamicDataProviderBase`, `LockedMappingSchema` -- all from the shared linq2db engine
- `SchemaProviderBase` -- schema infrastructure
- `ProviderMemberTranslatorDefault`, `AggregateFunctionBuilder`, `DateFunctionsTranslatorBase`, `WindowFunctionsMemberTranslator` -- translator infrastructure
- `SqlExpressionConvertVisitor` hooks (`TruncateDivide`, `ElapsedTicks`, `LowerTemporalArithmetic`, `CanLowerIntervalDifference`, `CanLowerIntervalShift`, `CanWrapWindowOrderByConstant`), `QueryHelper.EnsureParameterCast`, `BasicSqlBuilder.GetParameterCastType` and `BasicSqlBuilder.GetProviderTypeName` -- shared SQL-AST / builder seams the provider overrides
## Known issues / debt

- **TRUNCATE does not reset sequences** (DuckDBSqlBuilder.cs:387-430): the workaround creates a replacement reset sequence and re-points the column default, leaving the original sequence orphaned. A clean fix requires DuckDB to implement ALTER SEQUENCE RESTART.
- **Bitstring parsing** (`ParseBitString`, DuckDBDataProvider.cs:91-109): parses 0/1 chars into `byte[]` LSB-first per byte. This is a private method on the provider; any future change to DuckDB.NET bitstring wire format would require updating it.
- **No stored procedure support**: `GetProcedures` returns empty (DuckDB has macro/scalar functions but no traditional stored procedures accessible via the schema provider).
- **T4/NuGet DuckDB package skips netfx TFM** (from MEMORY.md): DuckDB.NET has no net462 TFM, so the T4 NuGet package and LINQPad NuGet driver are unsupported. CLI scaffold and LINQPad driver are supported via netstandard2.0.
- **DuckDB has no version-dialect split in linq2db**: `TranslateNewGuid7Method` emits uuidv7() unconditionally even though it requires DuckDB 1.3.0+; there is no mechanism to gate it on an older DuckDB instance.
- **Untyped parameters need explicit casts**: DuckDB.NET parameters reach DuckDB untyped, so operator/function overload resolution fails or mis-binds (text parse of culture-formatted DateTime in `date_diff`, plus/minus with interval, DECIMAL arithmetic). The provider patches this per site (`TuneParameters` operand casts, `GetParameterCastType`, `TypeParameter`, the DateTime2 cast in `LowerTemporalArithmetic`) rather than typing parameters centrally; a new function or operator taking a parameter operand may need the same treatment.
- **Correlated LEFT JOIN limitation is worked around, not removed**: `MoveOuterReferences` only handles LEFT joins whose joined side has nested INNER joins only; any other nested join kind keeps DuckDB's "Non-inner join on correlated columns" refusal (comment in the code says no probe produced one).
- **Time and interval literal edge cases were sign/precision-fragile**: the 2026-12 delta fixed negative INTERVAL literals (adapter `BuildIntervalLiteral`, mapping-schema `BuildTimeSpan`), sub-second TIME fractions (`BuildTimeOnly` via ticks) and Appender TimeOnly -> TIMETZ. New temporal literal or bulk-copy paths should be checked for negative values and 7-digit tick precision.

## See also

- [architecture/overview.md](../../architecture/overview.md) -- query pipeline end-to-end
- [architecture/public-api.md](../../architecture/public-api.md) -- DataOptions / provider registration
- [areas/SQL-BUILDER/INDEX.md](../SQL-BUILDER/INDEX.md) -- BasicSqlBuilder base
- [areas/TRANSLATE/INDEX.md](../TRANSLATE/INDEX.md) -- member translator infrastructure
- [areas/BULK-COPY/INDEX.md](../BULK-COPY/INDEX.md) -- bulk-copy infrastructure

## Pointers

- DuckDB.NET repo: https://github.com/Giorgi/DuckDB.NET -- upstream provider; data-reader types documented under DuckDB.NET.Data/DataChunk/Reader.
- PR #5451: initial DuckDB provider addition.
- PR #5504: `ConcatBuildStyle.Pipes` -- replaced visitor-level concatenation rewrite.
- PR #5987: date-difference regression fix and date-shift translation (DuckDB interval lowering in the convert visitor).
<details><summary>Coverage</summary>

**Tier 1 (13/13):** All 13 Tier-1 files read in full during initial build run.

**Tier 2 (4/4):** All 4 Tier-2 test files sampled.

**Read (prior delta run):**
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlBuilder.cs -- ConcatBuildStyle.Pipes, BuildJoinType LATERAL, BuildObjectName three-part form verified
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlExpressionConvertVisitor.cs -- ConcatRequiresExplicitStringCast=false, no visitor-level rewrite

**Read (prior delta run, 2026-06-14):**
- Source/LinqToDB/DataProvider/DuckDB/DuckDBOptions.cs -- XML doc update on BulkCopyType parameter documenting Appender fallback conditions; no structural change.
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBDataProvider.cs -- Added IsNullsOrderingSupported=true, DefaultNullsOrdering=AlwaysLast (lines 31-32); IsCrossApplyJoinSupportsCondition=true, IsOuterApplyJoinSupportsCondition=true (lines 37-38); Bit field type -> byte[] via ParseBitString reader (line 74); DateTimeOffset+DataType.DateTime -> dto.DateTime unwrap (lines 138-141); SetParameterType override for DataType.VarNumeric -> DbType.Decimal (lines 170-178).
- Source/LinqToDB/Internal/DataProvider/DuckDB/Translation/DuckDBMemberTranslator.cs -- No structural changes; withoutSeparator path and AggregateFunctionBuilder pattern confirmed accurate per prior delta.

**Read (prior delta run, 2026-07-05):**
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBDataProvider.cs -- Added `SqlProviderFlags.IsDistinctOnSupported = true` (line 40), pairing with the SQL builder new `BuildDistinctModifier` for DISTINCT ON support.
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlBuilder.cs -- Added `GetWindowNullsPlacement` override (AfterLastArgument, lines 40-43) for IGNORE NULLS placement on LAG/NTH_VALUE etc.; added `BuildDistinctModifier` override (lines 45-49) emitting DISTINCT plus `BuildDistinctOnExpressions` for DISTINCT ON support.
- Source/LinqToDB/Internal/DataProvider/DuckDB/Translation/DuckDBMemberTranslator.cs -- Added `DuckDBWindowFunctionsMemberTranslator` nested class (lines 21-40) enabling the full window-function capability set (IGNORE NULLS treatment, window FILTER, aggregate DISTINCT, ordered-set FILTER, variance/correlation/regression/median); added `TranslateNewGuid7Method` -> uuidv7() (lines 48-54); changed `TranslateServerNow`/`TranslateNow`/`TranslateZonedNow`/`TranslateZonedUtcNow` from bare-keyword forms to function-call forms (now(), current_localtimestamp()) to fix ON CONFLICT DO UPDATE SET binder misparsing the bare keyword as a column reference; `TranslateStringJoin` `BuildAggregateNullsOrderBy` call now sources NullsDefaultOrdering from `translationContext.ProviderFlags.DefaultNullsOrdering` instead of a hardcoded literal.

**Read (prior delta run, 2026-10-09):**
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBDataProvider.cs -- Added `SqlProviderFlags.IsUpdateOutputRowsSupported = true` (line 42, RETURNING).
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlBuilder.cs -- `BuildParameter` override replaced by `GetParameterCastType` (Interval/Decimal parameter type, else null); cast decision moved to the optimizer.
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlExpressionConvertVisitor.cs -- Added `TruncateDivide`, `CanLowerIntervalDifference` + `ElapsedTicks` + `TypeParameter`, `CanLowerIntervalShift` + `LowerTemporalArithmetic`, `CanWrapWindowOrderByConstant = false`.
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlOptimizer.cs -- `TuneParameters`: operand casts now applied from a `SqlBinaryExpression` case via `QueryHelper.EnsureParameterCast` instead of mutating the shared parameter `NeedsCast`; `withStack` dropped.
- Source/LinqToDB/Internal/DataProvider/DuckDB/Translation/DuckDBMemberTranslator.cs -- Local variable rename in DateAdd `ToInterval` (`intervalExpr` -> `intervalUnit`); no behavior change.

**Read (prior delta run, 2026-11-11, earlier pass):**
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBMappingSchema.cs -- float/double infinity checks routed through `FloatingPointHelper` (new `using LinqToDB.Internal.Common`), `Instance` made lazy (`Lazy<MappingSchema>`); no change to emitted SQL literals.

**Read (prior delta run, 2026-11-11, later pass):**
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlBuilder.cs -- re-read in full. New `GetProviderTypeName` override (lines 351-377) mapping `DbType` to DuckDB type names for the parameter debug/DECLARE output (#6198), `PrintParameterName` (lines 344-349) documented; all line citations in the SQL-builder subsystem and Known issues shifted by roughly +14 (class decl now line 20, `ConcatStyle` 36, `BuildDataTypeFromDataType` 63-125, `Convert` 132-174, create-table 203-235, `BuildTruncateTableStatement` 387-430, `GetParameterCastType` 440-443, `GetIdentitySequenceName` 449) and updated in place. No behavioral change to existing overrides.

**Read (this run -- delta):**
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBBulkCopy.cs -- `Append` (under `SUPPORTS_DATEONLY`): new branch converting a `TimeOnly` value to `DateTimeOffset.MinValue + to.ToTimeSpan()` when the column type is `DataType.TimeTZ`.
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBMappingSchema.cs -- `BuildTimeOnly` fraction now computed from ticks (7-digit when precision above 6, else microsecond 6-digit, TimeTZ no longer forces 7 digits); `BuildTimeSpan` INTERVAL fallback uses `value.Days` and emits an explicit leading minus for negative time parts.
- Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBProviderAdapter.cs -- `BuildIntervalLiteral`: months/days emitted when `!= 0` (was `> 0`), microseconds reinterpreted as signed long (`unchecked((long)microSeconds)`), singular unit for 1 or -1.

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBDataProvider.cs` (M) -- read diff in full; `RowConstructorSupport` loses `RowFeature.Update`.
- `Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlExpressionConvertVisitor.cs` (M) -- read diff in full; `CanLowerTimeZoneConversion` / `LowerTimeZoneConversion` added.
- `Source/LinqToDB/Internal/DataProvider/DuckDB/DuckDBSqlOptimizer.cs` (M) -- read diff in full; `MoveOuterReferencesOutOfJoinConditions`, `CastTimestampValuesOfBetween` + `CastParametersVisitor` added to `FinalizeStatement`; `TuneParameters` citation moved to line 228.
- `Source/LinqToDB/Internal/DataProvider/DuckDB/Translation/DuckDBMemberTranslator.cs` (M) -- read diff in full; removed `TranslateDateTimeOffsetDatePart`, added `TranslateDateTimeOffsetTruncationToDate`, `TranslateZonedUtcNow` now plain `now()`, zone-frame overrides (`RoundTripsInUtc`, `ToDateTimeOffsetFrame`, `FromDateTimeOffsetFrame`, `FromNamedZoneFrame`).

</details>
