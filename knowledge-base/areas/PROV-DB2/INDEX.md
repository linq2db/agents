---
area: PROV-DB2
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 11/11
coverage_tier_2: 12/12
---

# PROV-DB2

DB2 provider for linq2db. Covers **two distinct server families** sharing a single ADO.NET client family:
- **DB2 LUW** (Linux/Unix/Windows, Db2 modern brand) -- `DB2LUWDataProvider`, `DB2LUWSqlBuilder`, `DB2LUWSchemaProvider`, `DB2LUWDmlService`
- **DB2 z/OS** (IBM Z mainframe) -- `DB2zOSDataProvider`, `DB2zOSSqlBuilder`, `DB2zOSSchemaProvider`, `DB2zOSDmlService`

Both families share `DB2DataProvider` (abstract base), `DB2SqlBuilderBase` + `DB2SqlBuilderBase.Merge.cs`, one `DB2SqlOptimizer`, one `DB2ProviderAdapter`, one `DB2MappingSchema`. DML mechanics (identity retrieval, truncate-with-reset) live in `DB2DmlService` (abstract) with per-family leaves, not in the SQL builders.

IBM i (iSeries) is **not** covered here; see third-party [`linq2db4iSeries`](https://www.nuget.org/packages/linq2db4iSeries).

## Public surface

`DataProvider/DB2/`:
- `DB2Tools` -- static entry point: `GetDataProvider`, `CreateDataConnection`, `ResolveDB2(path/assembly)`. Default `CreateDataConnection` uses `DB2Version.LUW`. `Source/LinqToDB/DataProvider/DB2/DB2Tools.cs:23`
- `DB2Version` -- `AutoDetect | LUW | zOS`. `Source/LinqToDB/DataProvider/DB2/DB2Version.cs:8`
- `DB2Options` -- record: `BulkCopyType` (default `MultipleRows`), `IdentifierQuoteMode` (default `Auto`). `Source/LinqToDB/DataProvider/DB2/DB2Options.cs:19`
- `DB2IdentifierQuoteMode` -- `None | Quote | Auto`. `Auto` quotes identifiers starting with `_` or a digit, containing lowercase, or whitespace (the leading-digit rule was added in the latest delta). `Source/LinqToDB/DataProvider/DB2/DB2IdentifierQuoteMode.cs:1`
- `DB2Factory` -- `[UsedImplicitly]` config-file factory; maps `version` attribute string `"LUW"` / `"zOS"` / `"z/OS"` to `DB2Version`. `Source/LinqToDB/DataProvider/DB2/DB2Factory.cs:14`

## Key types

| Type | File | Role |
|---|---|---|
| `DB2DataProvider` (abstract) | `Internal/DataProvider/DB2/DB2DataProvider.cs` | Core provider base; registers provider fields, sets `SqlProviderFlags`, dispatches bulk copy; `CreateDmlService()` returns `DB2zOSDmlService` for z/OS, else `DB2LUWDmlService` (`Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs:135`) |
| `DB2LUWDataProvider` | same file:21 | Concrete sealed provider for LUW |
| `DB2zOSDataProvider` | same file:22 | Concrete sealed provider for z/OS |
| `DB2DmlService` (abstract) | `Internal/DataProvider/DB2/DB2DmlService.cs` | `DmlServiceBase` subclass owning DML mechanics: `BuildCommandScenario` produces the truncate-reset scenario (one `SqlRawStatement` `ALTER TABLE ... ALTER ... RESTART WITH 1` per identity column via `PerFieldResetScenario`), the LUW identity-fallback scenario (`IdentitySelectScenario` with `identity_val_local`), and a single scalar-step scenario for a with-identity insert; abstract `Version` is carried by the leaves (parameterless so a remote client can rebuild the service by type name); `IsTableNotFoundExceptionCore` returns `false` (no DB2-specific detection). `Source/LinqToDB/Internal/DataProvider/DB2/DB2DmlService.cs:22` |
| `DB2LUWDmlService` / `DB2zOSDmlService` | same file:70 / :76 | Sealed leaves, `Version => DB2Version.LUW` / `DB2Version.zOS` |
| `DB2SqlBuilderBase` (abstract, partial) | `Internal/DataProvider/DB2/DB2SqlBuilderBase.cs` | SQL emission base; paging, identity rendering (`BuildSql` NEW TABLE wrap, `BuildGetIdentity`), temp tables, object names, identifier quoting (`Convert`, `DB2IdentifierQuoteMode.Auto` rules), parameter wrapping; `ConcatStyle = Pipes` for `||`-based string concat; per-function `IGNORE NULLS` placement for window functions (`GetWindowNullsPlacement`) and typed-NULL padding for `LAG`/`LEAD` (`BuildSqlExtendedFunction`). No longer owns `CommandCount` / `BuildCommand` / truncate-reset (moved to `DB2DmlService`) |
| `DB2SqlBuilderBase` (Merge partial) | `Internal/DataProvider/DB2/DB2SqlBuilderBase.Merge.cs` | `IsSqlValuesTableValueTypeRequired` -- typed-NULL enforcement for VALUES tables |
| `DB2LUWSqlBuilder` | `Internal/DataProvider/DB2/DB2LUWSqlBuilder.cs` | LUW overrides: table functions (`TABLE(name)`), package-qualified names, `VARBINARY` max 32672 |
| `DB2zOSSqlBuilder` | `Internal/DataProvider/DB2/DB2zOSSqlBuilder.cs` | z/OS override: `VARBINARY` max 32704; `DateTimeOffset` -> `TIMESTAMP WITH TIME ZONE` |
| `DB2SqlOptimizer` | `Internal/DataProvider/DB2/DB2SqlOptimizer.cs` | Shared; alternative DELETE/UPDATE; `WrapParameters` in `FinalizeStatement` |
| `DB2SqlExpressionConvertVisitor` | `Internal/DataProvider/DB2/DB2SqlExpressionConvertVisitor.cs` | Bitwise rewrites, string concat `||`, type casts, `NULLIF`/`NULL IN COLUMN` suppressed; `ConcatRequiresExplicitStringCast = false`; interval-difference lowering (`ElapsedTicks`); `IsWindowOrderByRequired` |
| `DB2MappingSchema` | `Internal/DataProvider/DB2/DB2MappingSchema.cs` | Date/timestamp format chains (non-DATE timestamp literals are now `CAST('...' AS TIMESTAMP(p))`); binary as `BXhex`; `DB2LUWMappingSchema` / `DB2zOSMappingSchema` leaf schemas |
| `DB2ProviderAdapter` | `Internal/DataProvider/DB2/DB2ProviderAdapter.cs` | Dynamic load of IBM assembly; wraps `DB2BulkCopy`, `DB2Parameter.DB2Type`, `DB2Connection.eServerType` |
| `DB2ProviderDetector` | `Internal/DataProvider/DB2/DB2ProviderDetector.cs` | Auto-detect via `eServerType == DB2_390 -> zOS`; fall-through from Informix guarded |
| `DB2BulkCopy` | `Internal/DataProvider/DB2/DB2BulkCopy.cs` | Provider-specific + multi-row path; z/OS multi-row uses `SYSIBM.SYSDUMMY1` source clause |
| `DB2BulkCopyShared` | `Internal/DataProvider/DB2/DB2BulkCopyShared.cs` | **`public static`** -- shared impl used by `linq2db4iSeries`; sets `KeepIdentity` / `TableLock` flags |
| `DB2MemberTranslator` | `Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs` | LUW member translations: date parts, date add/truncate, `LISTAGG`, `GREATEST`/`LEAST`, GUID-to-string via hex + substr; `TranslateNow` returns null; `withoutSeparator` join uses concat aggregate; LISTAGG NULLS FIRST/LAST emulated via leading CASE sort key; `DB2WindowFunctionsMemberTranslator` maps `Sql.Window.StdDev`/`Variance` to `STDDEV_SAMP`/`VAR_SAMP` (DB2's bare `STDDEV`/`VARIANCE` are population forms) |
| `DB2zOSMemberTranslator` | `Internal/DataProvider/DB2/Translation/DB2zOSMemberTranslator.cs` | z/OS member translations: extends `DB2MemberTranslator`; overrides `CreateDateMemberTranslator()` to emit `CURRENT TIMESTAMP WITH TIME ZONE` for `TranslateServerNow` |
| `DB2LUWSchemaProvider` | `Internal/DataProvider/DB2/DB2LUWSchemaProvider.cs` | Queries `SYSCAT.*`; ADO.NET `GetSchema("DataTypes")` for type map |
| `DB2zOSSchemaProvider` | `Internal/DataProvider/DB2/DB2zOSSchemaProvider.cs` | Queries `SYSIBM.SYS*`; static `GetDataTypes` list; FK resolution via `SYSIBM.SYSRELS + SYSFOREIGNKEYS` |
| `DB2Extensions` | `Internal/DataProvider/DB2/DB2Extensions.cs` | Internal: `DbDataReader.ToString(i)` with `TrimEnd()` for trailing-space trimming |

## ADO.NET clients

Single assembly family from IBM. `DB2ProviderAdapter` loads:
- .NET Framework: `IBM.Data.DB2` (namespace `IBM.Data.DB2`)
- .NET Core/5+: `IBM.Data.Db2` (namespace `IBM.Data.Db2`); falls back to `IBM.Data.DB2.Core` (namespace `IBM.Data.DB2.Core`) for older installs

`Source/LinqToDB/Internal/DataProvider/DB2/DB2ProviderAdapter.cs:23`

The adapter wraps `DB2Connection.eServerType` (type `DB2ServerTypes`) for server-family detection. `DB2_390 -> zOS`; all others -> LUW.

## Server-family matrix

| Feature | DB2 LUW | DB2 z/OS |
|---|---|---|
| `SqlBuilder` | `DB2LUWSqlBuilder` | `DB2zOSSqlBuilder` |
| `DmlService` | `DB2LUWDmlService` | `DB2zOSDmlService` |
| `SchemaProvider` | `DB2LUWSchemaProvider` | `DB2zOSSchemaProvider` |
| `MemberTranslator` | `DB2MemberTranslator` | `DB2zOSMemberTranslator` |
| Catalog views | `SYSCAT.*` | `SYSIBM.SYS*` |
| `SqlOptimizer` | shared `DB2SqlOptimizer` | shared `DB2SqlOptimizer` |
| `DateTime.Now` / server now | not translated (returns null) | `CURRENT TIMESTAMP WITH TIME ZONE` (z/OS `TranslateServerNow`) |
| `DateTime.UtcNow` | `CURRENT TIMESTAMP - CURRENT TIMEZONE` | `CURRENT TIMESTAMP - CURRENT TIMEZONE` (inherited) |
| `DateTimeOffset` column type | `TIMESTAMP` | `TIMESTAMP WITH TIME ZONE` |
| Identity retrieval | `DB2LUWDmlService`: single scalar step, builder wraps `SELECT <id> FROM NEW TABLE (INSERT ...)`; with no detectable identity field, insert + `SELECT identity_val_local()` scenario | `DB2zOSDmlService`: single scalar step, builder `BuildGetIdentity` appends `; SELECT IDENTITY_VAL_LOCAL() FROM SYSIBM.SYSDUMMY1` |
| UPDATE TAKE/SKIP | supported | not supported |
| VARBINARY max | 32672 | 32704 |
| Multi-row INSERT source | standard VALUES | `VALUES ... FROM SYSIBM.SYSDUMMY1` |
| Procedures catalog | `SYSCAT.PROCEDURES` + `SYSCAT.FUNCTIONS` | `SYSIBM.SYSROUTINES` + `SYSIBM.SYSPARMS` |
| DataTypes info | ADO.NET `GetSchema("DataTypes")` | static list in `DB2zOSSchemaProvider.GetDataTypes` |

## SQL dialect features

### Paging
`DB2SqlBuilderBase` emits `OFFSET {0} ROWS` / `FETCH NEXT {0} ROWS ONLY` with `OffsetFirst = true`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:153`

Commented-out fallback (`ROW_NUMBER`-based) exists in `DB2SqlOptimizer.TransformStatement` for older LUW 9/10 (pre-OFFSET). `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlOptimizer.cs:19` -- not active; enabling it requires version tracking to be introduced first.

### Identifier quoting
`DB2SqlBuilderBase.Convert` (identifier branch) quotes with `"..."` when `IdentifierQuoteMode == Quote`, or in `Auto` mode when the name starts with `_`, **starts with a digit** (`value.Length > 0 && char.IsDigit(value[0])`, added in the latest delta so a name like `1abc` is emitted as `"1abc"`), or contains a lowercase letter or whitespace. `None` never quotes. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:233`, `Source/LinqToDB/DataProvider/DB2/DB2IdentifierQuoteMode.cs:17`

### DML service (identity / truncate)
DML mechanics moved out of the builders into `DB2DmlService.BuildCommandScenario` (`Source/LinqToDB/Internal/DataProvider/DB2/DB2DmlService.cs:32`), created by `DB2DataProvider.CreateDmlService` (`Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs:135`). Branches:
- `SqlTruncateTableStatement { ResetIdentity: true }` with identity fields -> truncate plus one `SqlRawStatement` per identity column (`ALTER TABLE {0} ALTER {1} RESTART WITH 1`) via `PerFieldResetScenario`.
- `SqlInsertStatement { Insert.WithIdentity: true }` on LUW with no `GetIdentityField()` -> `IdentitySelectScenario` with `identity_val_local()` (typed `long`); the builder renders the from-less SELECT with `FROM SYSIBM.SYSDUMMY1`.
- Any other with-identity insert (LUW with identity field, z/OS) -> one `SqlCommandStep` of `SqlStepKind.Scalar`, `OutcomeSteps = [0]`; the SQL text comes from the builder.
- Everything else -> `base.BuildCommandScenario`.

The builder no longer has a `CommandCount` / `BuildCommand` pair or cross-call identity state; `DB2SqlBuilderBase.BuildTruncateTableStatement` now emits only `TRUNCATE TABLE <t> IMMEDIATE`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:78`

### IDENTITY columns
`GENERATED ALWAYS AS IDENTITY` in `BuildCreateTableIdentityAttribute1`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:262`

LUW: `DB2SqlBuilderBase.BuildSql` computes the identity field locally (`Version == LUW` and `Insert.WithIdentity`) and wraps the INSERT in `SELECT <id> FROM NEW TABLE (...)`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:90`. z/OS: `BuildGetIdentity` appends `; SELECT IDENTITY_VAL_LOCAL() FROM SYSIBM.SYSDUMMY1` to the same command text. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:131`

TRUNCATE with `ResetIdentity` is expressed by the DML service (see above), not the builder.

### MERGE / INSERT OR UPDATE
`BuildInsertOrUpdateQuery` delegates to `BuildInsertOrUpdateQueryAsMerge` with the dummy source `FROM SYSIBM.SYSDUMMY1 FETCH FIRST 1 ROW ONLY`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:247`

### Temp tables
- `IsLocalTemporary*` -> `DECLARE GLOBAL TEMPORARY TABLE` with `SESSION` schema prefix. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:349`
- `IsGlobalTemporaryStructure` -> `CREATE GLOBAL TEMPORARY TABLE`.
- Automatically appends `ON COMMIT DELETE ROWS` (transaction scope) or `ON COMMIT PRESERVE ROWS`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:409`
- PRIMARY KEY constraints are silently suppressed on temp tables (DB2 does not support them). `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:423`

### DROP / CREATE IF EXISTS
Both use `BEGIN DECLARE CONTINUE HANDLER FOR SQLSTATE '<code>' BEGIN END; EXECUTE IMMEDIATE '...'; END` blocks. DROP: SQLSTATE `42704` (`Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:334`); CREATE: SQLSTATE `42710` (`Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:386`).

### SELECT without FROM
Redirected to `FROM SYSIBM.SYSDUMMY1` (single-row dummy table). `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:141`

### CTEs
`CteFirst = false` -- WITH clause after the SELECT keyword in standard DB2 position. Supported: `IsCommonTableExpressionsSupported = true`. Recursive CTE join-with-condition not supported (`IsRecursiveCTEJoinWithConditionSupported = false`). `Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs:38`

### Parameter cast hooks (builder)
`DB2SqlBuilderBase` no longer overrides `BuildParameter` (the former copy of Firebird's); it declares base-class hooks instead: `ParameterCastResolvesUndefinedType => false` (undefined parameter type stays undefined, no mapping-schema resolution), `ParameterCastMaxLength => 32672` (no cast beyond the LOB threshold) and `GetParameterCastType` -> `GetValueBasedParameterCastType(parameter)`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:440`

### Parameter wrapping (CAST injection)
DB2 ignores parameter type information in SELECT column positions. `DB2SqlOptimizer.FinalizeStatement` runs `WrapParameters` which inserts explicit `CAST(... AS <type>)` for parameters in SELECT columns, INSERT/UPDATE setters, and function arguments. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlOptimizer.cs:56`

### Values table typed NULLs
`IsSqlValuesTableValueTypeRequired` forces a typed cast in two cases: (1) the first row when an entire column contains only NULLs, to avoid DB2 `SQL0418N` (`untyped parameter marker`); (2) any cell whose value is a `SqlParameter` -- DB2 rejects untyped parameter markers inside VALUES regardless of null status. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.Merge.cs:28`

### String concatenation (PR #5504)
`DB2SqlBuilderBase` declares `ConcatStyle = ConcatBuildStyle.Pipes`, routing `string.Concat` through `SqlConcatExpression` -> `||` operator. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:24`

`DB2SqlExpressionConvertVisitor` sets `ConcatRequiresExplicitStringCast = false`, meaning individual operands in a concat chain are not wrapped in an explicit string CAST. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlExpressionConvertVisitor.cs:14`

### Expression conversions
`DB2SqlExpressionConvertVisitor`:
- `%` -> `Mod(Int(x), y)` (integer argument required)
- `&`/`|`/`^` -> `BitAnd`/`BitOr`/`BitXor` functions
- `~` (bitwise negation) -> `BITNOT`
- string `+` and `string.Concat` -> `||` (via `ConcatStyle.Pipes`)
- `LENGTH` -> `CHAR_LENGTH`
- Conversions to string -> `RTrim(Char(...))`
- `NULLIF` not supported (`SupportsNullIf = false`)
- `NULL` literal in column not supported (`SupportsNullInColumn = false`); boolean expressions in column position get mandatory `CAST(... AS BOOLEAN)`
- `%` operand check now uses `IsIntegerOperand`: true for CLR integer types **or** an integer database type (`QueryHelper.GetDbDataType`), so a `TimeSpan` stored as a `BIGINT` seconds count is not narrowed through `Int()` (overflow past 2^31). `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlExpressionConvertVisitor.cs:112`
- Interval differences: `CanLowerIntervalDifference = true`, `IntervalResolution = Microsecond`; `ElapsedTicks` sums `Days` x `TicksPerDay` + `Midnight_Seconds` x `TicksPerSecond` + `Microsecond` x 10 (each field difference cast to `long`) because `TIMESTAMPDIFF` is an estimate (30-day months). Parameter operands are cast to `DateTime` to avoid `SQL0245N` (ambiguous overload). `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlExpressionConvertVisitor.cs:42`
- `IsWindowOrderByRequired`: true for any frame clause (`SQL20117N`), order-dependent window functions (ranking, `LAG`/`LEAD`) and `NTILE` (`SQL0104N`); `ROW_NUMBER`, `*_VALUE` and unframed aggregates may be unordered. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlExpressionConvertVisitor.cs:224`

### Type mapping notable points
- `bool` -> `smallint` (0/1)
- `Guid` -> `char(16) for bit data` / stored as `byte[16]` via `ToByteArray()`
- `DateTime`/`DateTime2` -> `timestamp`
- `DateTimeOffset` -> `TIMESTAMP` (LUW) / `TIMESTAMP WITH TIME ZONE` (z/OS, via `DB2zOSSqlBuilder.BuildDataTypeFromDataType`)
- `NVarChar` capped at 8168 characters
- `DECIMAL` default scale in `DB2MappingSchema`: precision 18, scale 10
- Timestamp literal format: `yyyy-MM-dd-HH.mm.ss.ffffff` (DB2 non-ISO separator). For non-DATE types `ConvertDateTimeToSql` now emits `CAST('<ts>' AS TIMESTAMP(p))` (precision from `GetTimestampPrecision`, default 6, capped at 7) instead of a bare quoted literal, because an untyped literal takes the type of a DATE comparand and loses its time part; DATE values keep the plain quoted literal. `Source/LinqToDB/Internal/DataProvider/DB2/DB2MappingSchema.cs:170`
- z/OS `DateTimeOffset` literal format: `yyyy-MM-dd-HH.mm.ss.ffffffzzz` (precision-aware, timezone offset suffix), handled by `DB2zOSMappingSchema.ConvertDateTimeOffsetToSql`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2MappingSchema.cs:292`
- Binary literal: `BX'hexstring'`
- `sbyte`/`byte` parameters promoted to `Int16` in `SetParameter`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs:155`
- `DECFLOAT` (`DB2DecimalFloatType`) can hold IEEE special values (`Infinity`/`-Infinity`/`NaN`/`sNaN`) that the default decimal reader (`GetDecimal`) cannot convert. `DB2DataProvider` registers a `ReaderExpressions` entry keyed on `DataTypeName == "DECFLOAT"` that reads the raw `DB2DecimalFloat` via `GetDB2DecimalFloatReaderMethod`; `DB2ProviderAdapter.RegisterDecimalFloatConverters` then converts `DB2DecimalFloat.ToString()` per target CLR type (`sNaN` maps to the shared `FloatingPointHelper.DoubleNaN` / `SingleNaN` constants from `LinqToDB.Internal.Common`) -- double/float keep the special value, decimal/integral targets get `default`/`null`. See issue #5663. `Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs:87`, `Source/LinqToDB/Internal/DataProvider/DB2/DB2ProviderAdapter.cs:156`

### Member translations
- Date parts: `EXTRACT(part FROM ...)` for Year/Month/Day/Hour/Minute/Second; `To_Number(To_Char(..., 'Q'))` for Quarter; `Microsecond/1000` for Millisecond
- Date add: arithmetic with `n YEAR/MONTH/DAY/HOUR/MINUTE/SECOND`; Millisecond -> `n*1000 MICROSECONDS`
- `string.Join` with separator -> `LISTAGG(value, sep) WITHIN GROUP (ORDER BY ...)` with `CONCAT_WS` emulation (PR #5504)
- `string.Join` without separator (`withoutSeparator = true`) -> concat aggregate via `ConfigureConcat(wrapByCoalesce: true)` -- does **not** use LISTAGG with empty-string separator (PR #5504). `Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs:313`
- LISTAGG NULLS FIRST/LAST: DB2 rejects `NULLS FIRST`/`NULLS LAST` inside `WITHIN GROUP (ORDER BY ...)` with `SQL0109N`. When the requested nulls position does not match DB2's natural order (`NULL` is largest), a leading CASE sort key (`CASE WHEN {0} IS NULL THEN 0/1 ELSE 1/0 END`) is prepended and the NULLS token is dropped from the real key. `Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs:369`
- `string.TrimStart` / `string.TrimEnd` -- handled by `StringMemberTranslatorBase` (PR #5515); no DB2-specific override required.
- `Math.Max`/`Math.Min` -> `GREATEST`/`LEAST`
- `Guid.ToString()` -> hex/substr assembly (same logic as SQLite)
- LUW `DateTime.Now`: not translated -- `TranslateNow` returns null. `Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs:265`
- LUW/z/OS `DateTime.UtcNow`: `CURRENT TIMESTAMP - CURRENT TIMEZONE`. `Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs:270`
- z/OS server now (`DateTimeOffset.Now` / `TranslateServerNow`): `CURRENT TIMESTAMP WITH TIME ZONE` via `DB2zOSMemberTranslator.ZOsDateFunctionsTranslator`. `Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2zOSMemberTranslator.cs:18`
- `DB2DataProvider.CreateMemberTranslator()` dispatches `DB2zOSMemberTranslator` for z/OS, `DB2MemberTranslator` for LUW. `Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs:128`
- `DateTimeOffset` date parts: `DB2MemberTranslator.DateFunctionsTranslator` (`DB2MemberTranslator.cs:88`) no longer overrides `TranslateDateTimeOffsetDatePart`; the `DateFunctionsTranslatorBase` default (`DateFunctionsTranslatorBase.cs:2871`) delegates to `TranslateDateTimeDatePart` on the already frame-adjusted operand, which is what the removed override did.

### Window functions
`DB2SqlBuilderBase.GetWindowNullsPlacement` differentiates null-treatment placement per function: `FIRST_VALUE`/`LAST_VALUE`/`LAG`/`LEAD` take it as a quoted string argument (`FUNC(.., 'IGNORE NULLS')`); `NTH_VALUE` uses the standard after-close keyword (`NTH_VALUE(e, n) IGNORE NULLS`). `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:30`

`BuildSqlExtendedFunction` pads `LAG`/`LEAD` calls that have `NullTreatment = Ignore` and fewer than 3 arguments: adds the default offset (`1`) if missing, then a typed `CAST(NULL AS <type>)` in the default-value slot -- DB2 rejects an untyped `NULL` default with `SQL0418N`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:35`

`DB2WindowFunctionsMemberTranslator` (`Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs:463`) declares the supported window-function surface: frame `GROUPS`/exclusion not supported; `LAG`/`LEAD`/`VALUE`/`NTH_VALUE` null-treatment supported; full statistical/regression set supported (`STDDEV`, `VARIANCE`, `CORR`, linear regression, `MEDIAN`). Bare `STDDEV`/`VARIANCE` in DB2 docs are the *population* forms, so `Sql.Window.StdDev`/`Variance` (sample semantics) map to the explicit sample names `STDDEV_SAMP`/`VAR_SAMP` rather than the bare names. `IsPercentileDiscBooleanOrderBySupported = false`: DB2 requires a built-in numeric sort key for `PERCENTILE_CONT`/`PERCENTILE_DISC` (SQLSTATE 42822) and, having a native boolean type, never folds a boolean key. `Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs:472`. `TranslateRatioToReport` uses the shared native `RATIO_TO_REPORT` emission (`TranslateRatioToReportNative`). `Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs:485`

## Bulk copy

`DB2BulkCopy` extends `BasicBulkCopy`:
- `MaxParameters = 1999` (SQL limits reference), `MaxSqlLength = 327670`
- `ProviderSpecificCopy*` methods call `DB2BulkCopyShared.ProviderSpecificCopyImpl` when a `DataConnection` is available. Note: async paths drain `IAsyncEnumerable` to synchronous before calling `WriteToServer` (IBM `DB2BulkCopy.WriteToServer` is sync-only). `Source/LinqToDB/Internal/DataProvider/DB2/DB2BulkCopy.cs:73`
- `MultipleRowsCopy` dispatches: z/OS -> `MultipleRowsCopy2` with ` FROM SYSIBM.SYSDUMMY1` suffix; LUW -> `MultipleRowsCopy1`.
- `DB2BulkCopyShared` is intentionally `public` to allow reuse by `linq2db4iSeries`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2BulkCopyShared.cs:13`
- `DB2BulkCopyOptions` flags: `KeepIdentity = 1`, `TableLock = 2`, `Truncate = 4`.

## Schema providers

### LUW -- `DB2LUWSchemaProvider`
- Tables/views from `connection.GetSchema("Tables")` (ADO.NET)
- Columns from `SYSCAT.COLUMNS`; detects `CHARACTER`/`VARCHAR` with codepage 0 as bit-data types
- PKs from `SYSCAT.INDEXES WHERE UNIQUERULE = 'P'`; parses `COLNAMES` by splitting on `+`
- FKs from `SYSCAT.REFERENCES`; column matching by longest-name-first heuristic (handles space-separated column name concatenation)
- Procedures/functions: `SYSCAT.PROCEDURES` UNION `SYSCAT.FUNCTIONS`; supports module objects via `SYSCAT.MODULEOBJECTS`
- Table functions scaffolded as `SELECT * FROM TABLE(name(NULL, ...))`
- `DefaultSchema` determined by `SELECT current_schema FROM sysibm.sysdummy1`

### z/OS -- `DB2zOSSchemaProvider` (extends LUW)
- Overrides `GetDataTypes` with static list (no ADO.NET schema call)
- PKs from `SYSIBM.SYSCOLUMNS JOIN SYSIBM.SYSINDEXES`; uses `KEYSEQ > 0 AND UNIQUERULE = 'P'`
- Columns from `SYSIBM.SYSCOLUMNS`; identity detection via `DEFAULT IN ('I', 'J')`
- FKs from `SYSIBM.SYSRELS JOIN SYSIBM.SYSFOREIGNKEYS`; resolves FK target columns by position in PK list
- Procedures from `SYSIBM.SYSROUTINES`; parameters from `SYSIBM.SYSPARMS`

## Provider flags (shared)

`Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs:32`

| Flag | Value |
|---|---|
| `IsSubQueryOrderBySupported` | `false` |
| `IsUnionAllOrderBySupported` | `true` |
| `AcceptsTakeAsParameter` | `false` |
| `AcceptsTakeAsParameterIfSkip` | `true` |
| `IsNullsOrderingSupported` | `true` |
| `DefaultNullsOrdering` | `NullsDefaultOrdering.Largest` (NULL sorts as the largest value) |
| `IsCommonTableExpressionsSupported` | `true` |
| `IsUpdateFromSupported` | `false` |
| `IsCrossJoinSupported` | `false` |
| `SupportedCorrelatedSubqueriesLevel` | `1` |
| `CalculateSupportedCorrelatedLevelWithAggregateQueries` | `true` |
| `IsDistinctFromSupported` | `true` |
| `SupportsPredicatesComparison` | `true` |
| `IsRecursiveCTEJoinWithConditionSupported` | `false` |
| `IsOrderByAggregateSubquerySupported` | `false` |
| `MaxColumnCount` | `1012` (DB2 per-SELECT column cap for `CteUnion` eager-loading carrier projections; not validated against a live DB2 engine) |
| `IsUpdateTakeSupported` | LUW only |
| `IsUpdateSkipTakeSupported` | LUW only |
| `RowConstructorSupport` | Equality, Comparisons, Update, UpdateLiteral, Overlaps, Between |

`SupportedTableOptions`: IsTemporary, IsLocalTemporaryStructure, IsGlobalTemporaryStructure, IsLocalTemporaryData, CreateIfNotExists, DropIfExists.

## Files (Tier 1 / Tier 2)

**Tier 1 (11 files)**

| File | Role |
|---|---|
| `Internal/DataProvider/DB2/DB2DataProvider.cs` | Provider base + concrete LUW/zOS sealed types; DECFLOAT special-value reader override; `MaxColumnCount` flag; `CreateDmlService` |
| `Internal/DataProvider/DB2/DB2SqlBuilderBase.cs` | SQL emission base; window-function null-treatment placement (`GetWindowNullsPlacement`, `BuildSqlExtendedFunction`); identity wrap / `BuildGetIdentity` (identity scenario now in `DB2DmlService`); identifier quoting incl. leading-digit rule |
| `Internal/DataProvider/DB2/DB2SqlOptimizer.cs` | Statement rewrite + parameter wrapping |
| `DataProvider/DB2/DB2Tools.cs` | Public registration entry point |
| `DataProvider/DB2/DB2Version.cs` | Server-family enum |
| `DataProvider/DB2/DB2Options.cs` | Provider options record |
| `DataProvider/DB2/DB2IdentifierQuoteMode.cs` | Identifier quoting enum (`Auto` doc now lists the leading-digit rule) |
| `Internal/DataProvider/DB2/DB2ProviderAdapter.cs` | ADO.NET dynamic adapter; DECFLOAT special-value converters (issue #5663), `sNaN` via shared `FloatingPointHelper` NaN constants |
| `Internal/DataProvider/DB2/DB2ProviderDetector.cs` | Auto-detection via `eServerType` |
| `Internal/DataProvider/DB2/DB2MappingSchema.cs` | Type mapping + literal converters (timestamp literal `CAST(... AS TIMESTAMP(p))`) |
| `Internal/DataProvider/DB2/DB2BulkCopy.cs` | Bulk copy orchestration |

**Tier 2 (12 files)**

| File | Role |
|---|---|
| `Internal/DataProvider/DB2/DB2DmlService.cs` | NEW: `DB2DmlService` + `DB2LUWDmlService` / `DB2zOSDmlService`; identity / truncate-reset command scenarios |
| `Internal/DataProvider/DB2/DB2SqlBuilderBase.Merge.cs` | Typed-NULL enforcement for VALUES tables |
| `Internal/DataProvider/DB2/DB2LUWSqlBuilder.cs` | LUW dialect overrides |
| `Internal/DataProvider/DB2/DB2zOSSqlBuilder.cs` | z/OS dialect overrides + `DateTimeOffset` -> `TIMESTAMP WITH TIME ZONE` |
| `Internal/DataProvider/DB2/DB2SqlExpressionConvertVisitor.cs` | Expression-level SQL conversions; `ConcatRequiresExplicitStringCast = false` (PR #5504) |
| `Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs` | LUW LINQ member -> SQL function translations; `withoutSeparator` join uses concat aggregate (PR #5504); TrimStart/TrimEnd from base (PR #5515); LISTAGG NULLS FIRST/LAST emulated via CASE sort key; `DB2WindowFunctionsMemberTranslator` for statistical/regression window functions |
| `Internal/DataProvider/DB2/Translation/DB2zOSMemberTranslator.cs` | z/OS overrides: `CURRENT TIMESTAMP WITH TIME ZONE` for server now (added SHA `4a478ff1`) |
| `Internal/DataProvider/DB2/DB2LUWSchemaProvider.cs` | LUW schema introspection via `SYSCAT.*` |
| `Internal/DataProvider/DB2/DB2zOSSchemaProvider.cs` | z/OS schema introspection via `SYSIBM.SYS*` |
| `Internal/DataProvider/DB2/DB2BulkCopyShared.cs` | Shared `ProviderSpecificCopyImpl` (public for iSeries) |
| `Internal/DataProvider/DB2/DB2Extensions.cs` | `DbDataReader.ToString` with trailing-space trim |
| `DataProvider/DB2/DB2Factory.cs` | Config-file factory |

## Inbound / outbound dependencies

**Inbound:**
- `linq2db4iSeries` external package uses `DB2BulkCopyShared` (public API contract). `Source/LinqToDB/Internal/DataProvider/DB2/DB2BulkCopyShared.cs:13`
- Consumer code enters via `DB2Tools.GetDataProvider` / `DB2Tools.CreateDataConnection`.

**Outbound:**
- [SQL-PROVIDER](../SQL-PROVIDER/INDEX.md): `BasicSqlBuilder<DB2Options>`, `BasicSqlOptimizer`, `BasicBulkCopy`, `DmlServiceBase` / `IDmlService` (base scenarios `PerFieldResetScenario`, `IdentitySelectScenario`)
- [INTERNAL-API](../INTERNAL-API/INDEX.md): `DynamicDataProviderBase<DB2ProviderAdapter>`, `SchemaProviderBase`, `ProviderDetectorBase`, `MemberTranslatorBase`, `TypeMapper`, `BulkCopyReader`
- [MAPPING](../MAPPING/INDEX.md): `LockedMappingSchema`, `MappingSchema`
- [METADATA](../METADATA/INDEX.md): `SchemaProviderBase` (via `ISchemaProvider`)

## Known issues / debt

1. **ROW_NUMBER paging disabled** -- `DB2SqlOptimizer.TransformStatement` has commented-out code for LUW 9/10 `ROW_NUMBER`-based pagination (needed when OFFSET is unavailable). Enabling it requires adding version tracking to the DB2 provider (analogous to `DB2Version.LUW_9` etc.). `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlOptimizer.cs:19`
2. **Async bulk copy is sync under the hood** -- `ProviderSpecificCopyAsync` drains `IAsyncEnumerable` into a synchronous enumerator before calling `WriteToServer`. IBM `DB2BulkCopy` does not expose an async `WriteToServerAsync`. `Source/LinqToDB/Internal/DataProvider/DB2/DB2BulkCopy.cs:80`
3. **FK column matching in LUW schema provider** -- `GetForeignKeys` resolves column names by string-prefix matching on the space-separated `FK_COLNAMES`/`PK_COLNAMES` from `SYSCAT.REFERENCES`, ordered by longest-name-first. This heuristic can mis-match if column names are substrings of each other.
4. **`BuildParameter` TODO -- resolved.** The former Firebird-copy `BuildParameter` override was replaced by the shared `ParameterCast*` hooks (`ParameterCastResolvesUndefinedType`, `ParameterCastMaxLength`, `GetParameterCastType`). `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs:440`
5. **`DB2DateTimeType` optional** -- adapter loads `DB2DateTime` as optional (comment: "not sure if still actual"). `Source/LinqToDB/Internal/DataProvider/DB2/DB2ProviderAdapter.cs:255`
6. **`DB2TimeSpanType` optional obsolete** -- loaded with `obsolete: true`; recent IBM providers include it as an `[Obsolete]` stub. Not mapped in `DB2DataProvider`.
7. **`MaxColumnCount = 1012` unvalidated** -- caps how wide a `CteUnion` eager-loading carrier projection can grow before falling back to `KeyedQuery`. The value is a not-yet-validated guess for the DB2 per-SELECT column limit; verify against the target edition documented limit before relying on it. `Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs:47`
8. **No DB2 table-not-found detection** -- `DB2DmlService.IsTableNotFoundExceptionCore` returns `false` (the previous default behavior preserved); the source comment suggests a SQLSTATE 42704 / `SQL0204N` check as a follow-up. `Source/LinqToDB/Internal/DataProvider/DB2/DB2DmlService.cs:30`

## See also

- [SQL-PROVIDER area](../SQL-PROVIDER/INDEX.md) -- `BasicSqlBuilder`, `BasicSqlOptimizer`
- [INTERNAL-API area](../INTERNAL-API/INDEX.md) -- `DynamicDataProviderBase`, `ProviderDetectorBase`, `TypeMapper`
- [MAPPING area](../MAPPING/INDEX.md) -- `LockedMappingSchema`
- [METADATA area](../METADATA/INDEX.md) -- `SchemaProviderBase`
- PROV-INFORMIX -- shares the IBM ODS ADO.NET driver; `DB2ProviderDetector.DetectProvider` guards against Informix config strings

<details><summary>Coverage</summary>

- Tier 1 (visited / total): 11 / 11
- Tier 2 (visited / total): 12 / 12 (100%)
- Tier 3 (skipped, logged): 0

Read (prior run -- delta, SHA 4a478ff1):
- Source/LinqToDB/Internal/DataProvider/DB2/DB2MappingSchema.cs -- z/OS DateTimeOffset format chain
- Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.Merge.cs -- SqlParameter cell triggers type cast
- Source/LinqToDB/Internal/DataProvider/DB2/DB2zOSSqlBuilder.cs -- DateTimeOffset -> TIMESTAMP WITH TIME ZONE
- Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs -- TranslateNow null; UtcNow/ZonedUtcNow emit CURRENT TIMESTAMP - CURRENT TIMEZONE
- Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2zOSMemberTranslator.cs (NEW) -- ZOsDateFunctionsTranslator emits CURRENT TIMESTAMP WITH TIME ZONE
- Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs -- CreateMemberTranslator dispatches DB2zOSMemberTranslator for z/OS

Read (prior run -- delta, SHA 2e67bafc, PRs #5504 / #5515):
- Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs -- added `ConcatStyle = ConcatBuildStyle.Pipes`; routes string.Concat through SqlConcatExpression -> || operator
- Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlExpressionConvertVisitor.cs -- added `ConcatRequiresExplicitStringCast = false`; no per-operand CAST wrap in concat chains
- Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs -- `TranslateStringJoin` withoutSeparator branch changed from LISTAGG(empty sep) to ConfigureConcat(wrapByCoalesce:true); TrimStart/TrimEnd handled by StringMemberTranslatorBase (PR #5515, no DB2-specific override needed)

Read (this run -- delta, SHA b3340aa9):
- Source/LinqToDB/DataProvider/DB2/DB2Options.cs -- no functional changes; confirmed BulkCopyType/IdentifierQuoteMode defaults and IEquatable impl unchanged
- Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs -- added flags: IsNullsOrderingSupported=true, DefaultNullsOrdering=Largest (NULL sorts largest), CalculateSupportedCorrelatedLevelWithAggregateQueries=true, IsOrderByAggregateSubquerySupported=false; provider flags table updated
- Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs -- LISTAGG WITHIN GROUP now emulates NULLS FIRST/LAST via leading CASE sort key (DB2 rejects NULLS token in WITHIN GROUP ORDER BY with SQL0109N); uses QueryHelper.MatchesNaturalNullsPosition with NullsDefaultOrdering.Largest to skip emulation when natural order matches

Read (this run -- delta, SHA 36ee4f82):
- Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs -- added `SqlProviderFlags.MaxColumnCount = 1012` (CteUnion eager-loading carrier-projection cap, not validated against a live DB2 engine); added a `ReaderExpressions` override keyed on `DataTypeName == "DECFLOAT"` routing to `GetDB2DecimalFloatReaderMethod` so DECFLOAT special values bypass the default decimal reader (issue #5663); corrected downstream citations shifted by the `DB2SqlBuilderBase.cs` insertion (`CreateMemberTranslator` dispatch :107 -> :128; sbyte/byte promotion :127 -> :151; provider-flags block :30 -> :32)
- Source/LinqToDB/Internal/DataProvider/DB2/DB2ProviderAdapter.cs -- added `RegisterDecimalFloatConverters` + nested `DecimalFloatConverters` class converting `DB2DecimalFloat.ToString()` IEEE tokens (`NaN`/`Infinity`/`-Infinity`/`sNaN`) per target CLR type: double/float keep the special value, decimal/integral targets get `default` (non-nullable) or `null` (nullable); corrected `DB2DateTimeType` comment citation (:174 -> :254)
- Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs -- added `GetWindowNullsPlacement` (per-function `IGNORE NULLS` placement: string-argument for FIRST_VALUE/LAST_VALUE/LAG/LEAD, after-close keyword for NTH_VALUE) and `BuildSqlExtendedFunction` override (pads LAG/LEAD with a typed `CAST(NULL AS <type>)` default to avoid DB2's `SQL0418N` untyped-NULL rejection); this ~43-line insertion shifted every subsequent citation in the file, corrected throughout the Paging/IDENTITY/MERGE/Temp-tables/DROP-CREATE/SELECT-without-FROM/BuildParameter subsections
- Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs -- added `DB2WindowFunctionsMemberTranslator` (frame GROUPS/exclusion unsupported; LAG/LEAD/VALUE/NTH_VALUE null-treatment supported; full statistical/regression set supported; bare STDDEV/VARIANCE are DB2 population forms so `Sql.Window.StdDev`/`Variance` map to `STDDEV_SAMP`/`VAR_SAMP`; `TranslateRatioToReport` uses the shared native emission) and the `CreateWindowFunctionsMemberTranslator` override wiring it in

Read (this run -- delta, SHA 05150894):
- Source/LinqToDB/Internal/DataProvider/DB2/DB2ProviderAdapter.cs -- cosmetic only: `DB2Transaction` wrapper declared as `sealed class DB2Transaction;`
- Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs -- removed `BuildParameter` override; added `ParameterCastResolvesUndefinedType`, `ParameterCastMaxLength = 32672`, `GetParameterCastType` hooks; Known issue 4 resolved
- Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlExpressionConvertVisitor.cs -- added interval-difference lowering (`CanLowerIntervalDifference`, `IntervalResolution`, `ElapsedTicks`), `IsIntegerOperand` for `%`, `IsWindowOrderByRequired`
- Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs -- `DB2WindowFunctionsMemberTranslator.IsPercentileDiscBooleanOrderBySupported = false`


Read (this run -- delta, SHA 89b5ce16):
- Source/LinqToDB/Internal/DataProvider/DB2/DB2ProviderAdapter.cs -- added `using LinqToDB.Internal.Common`, `DecimalFloatConverters.ToDouble`/`ToSingle` (and nullable variants) now return `FloatingPointHelper.DoubleNaN`/`SingleNaN` for `sNaN` instead of `double.NaN`/`float.NaN`, behavior unchanged, downstream citations shifted +1 line

Read (this run -- delta):
- Source/LinqToDB/Internal/DataProvider/DB2/DB2DataProvider.cs -- added `CreateDmlService()` override returning `DB2zOSDmlService` (z/OS) or `DB2LUWDmlService` (LUW); downstream citations shifted (sbyte/byte promotion :151 -> :155)
- Source/LinqToDB/Internal/DataProvider/DB2/DB2DmlService.cs (NEW) -- `DB2DmlService` abstract + `DB2LUWDmlService` / `DB2zOSDmlService` leaves; `BuildCommandScenario` owns truncate-with-reset (per-identity-column `ALTER TABLE ... RESTART WITH 1` raw statements), LUW identity-field-less fallback (`identity_val_local`), and the single-scalar-step with-identity insert scenario; `IsTableNotFoundExceptionCore` returns false
- Source/LinqToDB/Internal/DataProvider/DB2/DB2MappingSchema.cs -- `GetTimestampFormat` split into `GetTimestampPrecision` + format lookup; non-DATE `DateTime` literals now `CAST('<ts>' AS TIMESTAMP(p))` so an untyped literal is not coerced to DATE; z/OS `ConvertDateTimeOffsetToSql` citation :279 -> :292
- Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs -- removed `CommandCount` / `BuildCommand` and the cross-call identity state; `BuildSql` now computes the LUW identity field locally for the NEW TABLE wrap; `BuildGetIdentity` appends the z/OS `IDENTITY_VAL_LOCAL` select; `BuildTruncateTableStatement` reduced to `TRUNCATE TABLE ... IMMEDIATE` (reset-identity moved to the DML service); citations throughout the Paging/IDENTITY/MERGE/Temp-tables/DROP-CREATE/SELECT-without-FROM/parameter-hook subsections corrected

Read (this run -- delta, SHA 50e1a763, previous cursor 1732302e):
- Source/LinqToDB/DataProvider/DB2/DB2IdentifierQuoteMode.cs -- doc comment only: `Auto` mode list now includes "identifier starts with a digit"
- Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlBuilderBase.cs -- `Convert` identifier branch gains `value.Length > 0 && char.IsDigit(value[0])` so `Auto` quoting also quotes names starting with a digit (new Identifier quoting subsection); one-line insertion at :236 shifted later citations by +1 (IDENTITY :261 -> :262, MERGE :246 -> :247, temp tables :348/:408/:422 -> :349/:409/:423, DROP/CREATE :333/:385 -> :334/:386, parameter hooks :439 -> :440)

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Source/LinqToDB/Internal/DataProvider/DB2/Translation/DB2MemberTranslator.cs` (M) -- removed the `TranslateDateTimeOffsetDatePart` override (identical to base default); later citations shifted by 4-5 lines and were corrected.

</details>
