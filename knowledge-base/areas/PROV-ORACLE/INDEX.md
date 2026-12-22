---
area: PROV-ORACLE
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 12/12
coverage_tier_2: 21/21
---

# PROV-ORACLE

Oracle Database provider for linq2db. Covers two SQL dialect versions (v11 and v12+), three ADO.NET clients (Native, Managed, Devart), and Oracle-specific SQL features including sequence-based identity, PL/SQL block emission, native MERGE, `ROWNUM`/`OFFSET...FETCH` pagination, XML tables, and four bulk-insert strategies.

## Subsystems

### Provider matrix

Six concrete `OracleDataProvider` subclasses are declared at the top of `OracleDataProvider.cs:21-27` and registered as singletons in `OracleProviderDetector.cs:15-26`:

| Concrete type | Client | Dialect |
|---|---|---|
| `OracleDataProviderNative11` | `Oracle.DataAccess` (ODP.NET) | v11 |
| `OracleDataProviderNative12` | `Oracle.DataAccess` (ODP.NET) | v12+ |
| `OracleDataProviderManaged11` | `Oracle.ManagedDataAccess[.Core]` | v11 |
| `OracleDataProviderManaged12` | `Oracle.ManagedDataAccess[.Core]` | v12+ |
| `OracleDataProviderDevart11` | `Devart.Data.Oracle` | v11 |
| `OracleDataProviderDevart12` | `Devart.Data.Oracle` | v12+ |

All extend `OracleDataProvider` which extends [`DynamicDataProviderBase<OracleProviderAdapter>`](../INTERNAL-API/INDEX.md). Provider and version are exposed as `OracleDataProvider.Provider` and `.Version` (`OracleDataProvider.cs:97-98`).

### ADO.NET adapter (`OracleProviderAdapter`)

`OracleProviderAdapter` implements [`IDynamicProviderAdapter`](../INTERNAL-API/INDEX.md) and is loaded once per client type (double-checked lock singletons at `OracleProviderAdapter.cs:28-33`). It wraps:

- **Oracle.DataAccess / Oracle.ManagedDataAccess** -- `CreateAdapter()` at `OracleProviderAdapter.cs:442` loads the assembly by name (`Oracle.DataAccess` or `Oracle.ManagedDataAccess`), reflects all Oracle-specific types (`OracleConnection`, `OracleDataReader`, `OracleBulkCopy`, etc.), and builds compiled lambdas for type-mapped operations (decimal precision loop at `:541-579`, `DateTimeOffset`-from-`OracleTimeStampTZ` at `:527-534`).
- **Devart.Data.Oracle** -- `CreateDevartAdapter()` at `OracleProviderAdapter.cs:646` follows the same pattern but uses `OracleLoader` for bulk copy and `ExecuteArray` for array-bound parameters.
- **Reader-method probing** -- `TryAddTypeReader<TType>` looks the custom data-reader method up through the `GetPublicInstanceMethodEx(methodName, IndexParams)` extension (`LinqToDB.Internal.Extensions`) instead of a raw `Type.GetMethod` call (public-instance lookup only).

Key capability flags:
- `BindingByNameEnabled`: `true` for Native + Devart, `false` for Managed. `OracleDataProvider.InitCommand` disables bind-by-name when there are no parameters to avoid `:NEW` token parse errors in triggers (`OracleDataProvider.cs:154-160`).
- `SetArrayBindCount` / `ExecuteArray`: present on Native and Devart, absent on Managed. Used by `AlternativeBulkCopy.InsertInto`.
- `BulkCopy` (nullable `IBulkCopyAdapter`): set when `OracleBulkCopy` (Oracle) or `OracleLoader` (Devart) type is found in the assembly.

Oracle-specific types exposed: `OracleBFileType`, `OracleBinaryType`, `OracleBlobType`, `OracleClobType`, `OracleDateType`, `OracleDecimalType`, `OracleIntervalDSType`, `OracleIntervalYMType`, `OracleStringType`, `OracleTimeStampType`, `OracleTimeStampLTZType` (nullable), `OracleTimeStampTZType` (nullable), `OracleXmlTypeType`, `OracleRefCursorType`.

### SQL builder hierarchy

```
BasicSqlBuilder<OracleOptions>
  +-- OracleSqlBuilderBase (abstract, partial)
        +-- OracleSqlBuilderBase.Merge.cs (partial -- MERGE support)
        +-- Oracle11SqlBuilder   -- v11 concrete
        +-- Oracle12SqlBuilder  -- v12+ concrete
```

`OracleSqlBuilderBase` (`OracleSqlBuilderBase.cs`) overrides:
- **`ConcatStyle`** -- returns `ConcatBuildStyle.Pipes`, directing the base builder to emit `||` for `SqlConcatExpression` rather than any function-based form (`OracleSqlBuilderBase.cs:21`). Added by PR #5504.
- **`BuildSelectClause`** -- injects `FROM SYS.DUAL` when no FROM tables (`OracleSqlBuilderBase.cs:31-42`).
- **`BuildGetIdentity`** -- emits `RETURNING <field> INTO :IDENTITY_PARAMETER` (`OracleSqlBuilderBase.cs:44-55`).
- **`GetIdentityExpression`** -- returns `<sequence>.nextval` from `[SequenceName]` attribute (`OracleSqlBuilderBase.cs:57-74`). Oracle 11g has no native `IDENTITY` columns; v12+ has them, but linq2db still defaults to sequences for compatibility.
- **`ShouldBuildWhere`** -- no longer calls `SqlOptimizer.ConvertSkipTake` at render time: TAKE/SKIP are read from `selectQuery.Select.TakeValue` / `SkipValue`, already resolved during render-prep (`SqlExpressionConvertVisitor.ResolveSkipTakeValues`), and the v11 ROWNUM predicate injection is driven from those values.
- **`BuildSetOperation`** -- maps `Except` -> `MINUS` / `ExceptAll` -> `MINUS ALL` (`OracleSqlBuilderBase.cs:85-94`).
- **`BuildDataTypeFromDataType`** -- Oracle-specific DDL types: `date`, `timestamp`, `Number(N)`, `Raw(16)` for GUID, `BLOB` for binary, `NClob`/`Clob`, etc. (`OracleSqlBuilderBase.cs:96-152`).
- **`BuildDropTableStatement`** -- wraps DROP in `BEGIN ... EXCEPTION WHEN OTHERS THEN IF SQLCODE != -942 THEN RAISE; END IF; END;` PL/SQL blocks (`OracleSqlBuilderBase.cs:308-343`). The identity-related multi-command emission (`CommandCount` / `BuildCommand`: `CREATE SEQUENCE`, `CREATE OR REPLACE TRIGGER`, truncate sequence reset) was removed from the builder and moved to [`OracleDmlService`](#dml-service-oracledmlservice). The builder keeps `MakeIdentitySequenceName` / `MakeIdentityTriggerName` for the DROP path.
- **`BuildCreateTableStatement`** / **`BuildEndCreateTableStatement`** -- wraps `CREATE TABLE` in `EXECUTE IMMEDIATE` inside `BEGIN ... END;` for `IF NOT EXISTS` semantics (ORA-955 swallowed); appends `ON COMMIT DELETE/PRESERVE ROWS` for global temporary tables (`OracleSqlBuilderBase.cs:632-686`).
- **`BuildMultiInsertQuery`** / **`BuildMultiInsertClause`** -- Oracle `INSERT ALL` / `INSERT FIRST` multi-table insert (`OracleSqlBuilderBase.cs:690-735`).
- **Hints** -- `StartStatementQueryExtensions` initialises a `HintBuilder`; `FinalizeBuildQuery` inserts the `/*+ ... */` block at `_hintPosition` in the SQL string (`OracleSqlBuilderBase.cs:743-789`). `QB_NAME` query-block naming is supported.
- **`BuildInsertOrUpdateQuery`** -- delegates to `BuildInsertOrUpdateQueryAsMerge(..., "FROM SYS.DUAL")` (`OracleSqlBuilderBase.cs:269-272`).
- **`BuildIsDistinctPredicate`** -- uses `DECODE(a, b, 0, 1) = 1` because Oracle has no `IS DISTINCT FROM` until 23ai (`OracleSqlBuilderBase.cs:258-266`).
- **`BuildValue`** / **`TryConvertParameterToSql`** -- large strings (> 4000 bytes UTF-8) and large byte arrays (> 2000 bytes) are forced to parameters to avoid ORA-01704 (`OracleSqlBuilderBase.cs:797-836`).
- **`GetReserveSequenceValuesSql`** -- `SELECT <seq>.nextval FROM DUAL CONNECT BY level <= N` (`OracleSqlBuilderBase.cs:274-277`).

**`Oracle11SqlBuilder`** (`Oracle11SqlBuilder.cs`) only overrides `GetPhysicalTableName` to wrap table-valued functions as `TABLE(<name>)`.

**`Oracle12SqlBuilder`** (`Oracle12SqlBuilder.cs`) overrides:
- `LimitFormat` -> `FETCH NEXT {0} ROWS ONLY`
- `OffsetFormat` -> `OFFSET {0} ROWS`
- `OffsetFirst` -> `true` (OFFSET precedes FETCH)
- `ShouldBuildWhere` -- skips v11's ROWNUM injection for SELECT queries; v12+ uses native pagination. It now takes `selectQuery.Where.SearchCondition` directly (`condition.IsTrue` check) instead of passing it through `PrepareSearchCondition` first.
- `CanSkipRootAliases` -- false when TAKE/SKIP present (issue #2785).

**`OracleSqlBuilderBase.Merge.cs`** configures Oracle MERGE specifics: `FakeTable = "dual"`, `FakeTableSchema = "sys"`, `IsValuesSyntaxSupported = false`, `SupportsColumnAliasesInSource = false`, `IsUpsertUpdateWhereAfterSet = true` -- added this delta; Oracle only accepts `WHEN MATCHED THEN UPDATE SET ... WHERE cond`, not `WHEN MATCHED AND cond THEN UPDATE SET ...` (`OracleSqlBuilderBase.Merge.cs:24-26`); overrides `BuildMergeInto`, `BuildMergeOperationInsert`, `BuildMergeOperationUpdate`, `BuildMergeOperationUpdateWithDelete` with Oracle `WHEN MATCHED` / `WHEN NOT MATCHED` syntax.

### DML service (`OracleDmlService`)

`OracleDataProvider.CreateDmlService()` returns `new OracleDmlService()` (`OracleDataProvider.cs:122`). `OracleDmlService` (`OracleDmlService.cs`, public sealed, extends `DmlServiceBase`) overrides `BuildCommandScenario(SqlStatement, SqlProviderFlags, ISqlExpressionFactory)` and returns an `SqlCommandScenario` of ordered `SqlCommandStep`s for three statement shapes, falling back to the base scenario otherwise:

- **`SqlTruncateTableStatement { ResetIdentity: true }` with identity fields** -- two `NonQuery` steps: the truncate itself, then an `SqlRawStatement` PL/SQL `DECLARE ... BEGIN ... END;` block that reads `<seq>.NEXTVAL`, alters the sequence to `INCREMENT BY -<value> MINVALUE 0`, reads it once more, and restores `INCREMENT BY 1 MINVALUE 0`. The sequence name is an `SqlObjectNameExpression(..., ConvertType.SequenceName, insideStringLiteral: true)` with no schema, so the quoted identifier is escaped for `EXECUTE IMMEDIATE '...'` literal-body position (a table name carrying an apostrophe would otherwise close the literal). `OutcomeSteps = [0]` -- the truncate's outcome is the result (`OracleDmlService.cs:32-58`).
- **`SqlCreateTableStatement` with identity fields** -- three steps: the create, `CREATE SEQUENCE SIDENTITY_<table>`, and `CREATE OR REPLACE TRIGGER TIDENTITY_<table> BEFORE INSERT ON <table> FOR EACH ROW BEGIN SELECT <seq>.NEXTVAL INTO :NEW.<col> FROM dual; END;`. Names are `SqlObjectNameExpression`s (`ConvertType.SequenceName` / `TriggerName` / `NameToQueryTable` / `NameToQueryField`) carrying the table schema so the builder quotes them (`OracleDmlService.cs:60-88`). Replaces the old `CommandCount` = 3 / `BuildCommand(commandNumber)` pair in the builder.
- **`SqlInsertStatement { Insert.WithIdentity: true }`** -- single `NonQuery` step with `OutParameterName = "IDENTITY_PARAMETER"`: the insert renders a trailing `RETURNING <id> INTO :IDENTITY_PARAMETER` (`OracleSqlBuilderBase.BuildGetIdentity`), and the interpreter adds the OUT parameter and reads it back after `ExecuteNonQuery` (`OracleDmlService.cs:90-100`). This replaces the provider flag `SqlProviderFlags.IsIdentityParameterRequired = true`, which was removed from the `OracleDataProvider` constructor.

`IsTableNotFoundExceptionCore` returns `false`.

### SQL optimizer hierarchy

```
BasicSqlOptimizer
  +-- Oracle11SqlOptimizer (uses OracleSqlExpressionConvertVisitor)
        +-- Oracle12SqlOptimizer (uses Oracle12SqlExpressionConvertVisitor)
```

**`Oracle11SqlOptimizer`** (`Oracle11SqlOptimizer.cs`):
- `TransformStatement` -- calls `GetAlternativeDelete`, `GetAlternativeUpdate`, then `ReplaceTakeSkipWithRowNum` for all statement types.
- `ReplaceTakeSkipWithRowNum` -- wraps queries in nested subqueries with `ROWNUM <= take` and/or `RN > skip` predicates using `QueryHelper.WrapQuery`; moves ORDER BY to outermost query (`Oracle11SqlOptimizer.cs:89-168`).
- `IsParameterDependedElement` -- detects text-type operands in `ExprExpr` predicates that may compare against empty-string parameters (needed because Oracle treats `''` as NULL -- `Oracle11SqlOptimizer.cs:38-65`).
- `FixSetOperationValues` -- promotes inconsistent CHAR/NCHAR columns in UNION branches via `HasInconsistentCharset` / `FixCharset` (`Oracle11SqlOptimizer.cs:170-193`).

**`Oracle12SqlOptimizer`** (`Oracle12SqlOptimizer.cs`):
- `TransformStatement` -- calls `CorrectOutputTables`, then `GetAlternativeDelete`/`Update`, then `ReplaceTakeSkipWithRowNum` only for DML (not SELECT -- v12+ uses `OFFSET ... FETCH`).
- `CreateConvertVisitor` -- returns `Oracle12SqlExpressionConvertVisitor`.

### Expression-convert visitor hierarchy

```
SqlExpressionConvertVisitor
  +-- OracleSqlExpressionConvertVisitor (v11 and base)
        +-- Oracle12SqlExpressionConvertVisitor
```

**`OracleSqlExpressionConvertVisitor`** (`OracleSqlExpressionConvertVisitor.cs`):
- `ConvertExprExprPredicate` -- rewrites comparisons to empty string `""` as `IS NULL` / `IS NOT NULL` since Oracle treats `''` as NULL. Handles the full operator set: `Equal`/`NotEqual`/`Less`/`Greater`/`LessOrEqual`/`GreaterOrEqual`/`NotLess`/`NotGreater` -- `Equal` and `LessOrEqual` and `NotGreater` map to `IS NULL`; `NotEqual`, `Greater`, and `NotLess` map to `IS NOT NULL`; `GreaterOrEqual` emits always-true `1=1`; `Less` emits always-false `1=0`. Local static helpers `CompareToEmptyString` and `InvertDirection` implement the operator mapping (`OracleSqlExpressionConvertVisitor.cs:29-108`).
- `ConvertSqlBinaryExpression` -- maps `%` -> `MOD`, `&` -> `BITAND`, `|` -> `a + b - BITAND(a,b)`, `^` -> XOR equivalent, `+` on strings -> `||`.
- `ConvertSqlUnaryExpression` -- bitwise NOT -> `-1 - expr`.
- `ConvertSqlExpression` -- rewrites `To_Number(To_Char(... 'FF'))` millisecond fragments by lower-casing the `To_Number` prefix and dividing by 1000 (`OracleSqlExpressionConvertVisitor.cs:144-149`).
- **Temporal lowering (date-difference / date-shift fix, PR #5987)** -- `CanLowerIntervalDifference => true`; `IntervalResolution => SqlIntervalUnit.Microsecond` (operands are cast via `AsTimestamp` to a bare `timestamp`, six fractional digits, so sub-microsecond ticks are declined and fall back to .NET). `ElapsedTicks(SqlIntervalDifferenceExpression)` subtracts the two timestamps and sums `EXTRACT(Day/Hour/Minute/Second FROM interval)` field by field (a day count is a floating number and cannot carry a tick over a long range; seconds go through `Round(... * TicksPerSecond)` cast to long). `CanLowerIntervalShift => true`; `LowerTemporalArithmetic(SqlTemporalArithmeticExpression)` splits the tick count into whole days (`TruncateDivide`) and leftover seconds (`TruncateRemainder / TicksPerSecond`), each through `NumToDSInterval(.., 'DAY'|'SECOND')` (it refuses 2^31 or more of its unit, hence the split), added natively to the temporal; a `DateTime` operand is first forced to `CAST(.. AS timestamp(7))` because `date + interval` stays a `date` and loses the fraction. `TruncateDivide(value, divisor)` is overridden to `Trunc(value / divisor)` (base composes `FLOOR`/`CEILING`; Oracle spells it `CEIL`, so that does not parse).
- `ConvertSqlFunction` -- maps `CharIndex(p0, p1)` -> `InStr(p1, p0)` and `CharIndex(p0, p1, p2)` -> `InStr(p1, p0, p2)` (`OracleSqlExpressionConvertVisitor.cs:151-169`).
- **`ConvertDefaultValue(SqlDefaultValueExpression)`** -- when the default value is a `DateTime` and the expression type is `DataType.DateTimeOffset`, returns a `SqlValue` of `DateTimeOffset` built from the ticks with a zero offset (`OracleSqlExpressionConvertVisitor.cs:23-30`). Reason: a zone-less literal beside a `TIMESTAMP WITH TIME ZONE` column is converted in the session time zone (and a `DateTime` is first moved by `ToUniversalTime`), so the default is written with an explicit offset. Other defaults go to the base.
- `ConvertConversion` -- date/time cast routing: `Trunc(x,'DD')` for date, `TO_DATE`, `TO_TIMESTAMP`, `TO_TIMESTAMP_TZ`, `To_Char` with format masks.
- `ConvertCoalesce` / `ConvertSqlCondition` / `ConvertSqlCaseExpression` / `VisitSqlValuesTable` -- fix mixed CHAR/NCHAR charsets via `FixCharset` (wraps with `To_NChar` or `CAST ... AS NCHAR`).
- **`IsWindowOrderByRequired(SqlExtendedFunction)`** -- extends the base: true also for any function with a `FrameClause`, for order-dependent functions (`IsOrderDependentWindowFunction`: ranking, `LAG`/`LEAD`) and `NTILE`, since Oracle raises ORA-30485 when ORDER BY is missing in those windows; `FIRST_VALUE`/`LAST_VALUE` and unframed aggregates may stay unordered.
- **Cached-statement safety** -- `ConvertCoalesce` no longer writes `FixCharset` results into `element.Expressions`; it builds a new `SqlCoalesceExpression` when any operand was replaced. `VisitSqlValuesTable` first collects columns with inconsistent charsets, then branches on `GetVisitMode(element)`: `ReadOnly` -> no rewrite; `Modify` -> in-place `FixCharset` on the rows; otherwise builds a new `SqlValuesTable` (copied fields, new rows) and returns it via `NotifyReplaced`. Reason: on a Transform pass the element belongs to the query's cached statement and a write corrupts later renders and the remote path.
- **`ConcatRequiresExplicitStringCast`** -- returns `false`; Oracle's `||` auto-coerces non-string operands so explicit `CAST` wraps are not needed (`OracleSqlExpressionConvertVisitor.cs:183`). Added by PR #5504.
- **`ConvertConcat(SqlConcatExpression)`** -- overrides base to skip the `Coalesce(x, '')` wrap that the base emits when `PreserveNull=false`. Rationale: on Oracle `''` IS NULL, so `Coalesce(x,'')` is a no-op AND causes ORA-12704 character-set mismatches when wrapping NVARCHAR operands. Single-expression concat returns the sole expression directly; multi-expression returns `element` unchanged for `||` emission via `ConcatStyle.Pipes` (`OracleSqlExpressionConvertVisitor.cs:185-201`). Added by PR #5504.
- **Time-zone lowering** (`OracleSqlExpressionConvertVisitor.cs:175-221`) -- `CanLowerTimeZoneConversion` is `true` for every `SqlTimeZoneConversionKind` (Oracle has a real `TIMESTAMP WITH TIME ZONE`); `RequiresConstantTimeZone => true` (`:181`) because a bind in the zone position raises ORA-02000. `LowerTimeZoneConversion` (`:183`) casts the operand to `TIMESTAMP(7)` (mandatory cast; `FROM_TZ` rejects `DATE` with ORA-00932), then: `AttachZone` -> `From_Tz(ts, zone)`; `ConvertZone` -> `(value AT TIME ZONE zone)`; `ToWallTime` -> the same `AT TIME ZONE` wrapped in a mandatory cast back to `TIMESTAMP(7)` (otherwise it would stay offset-carrying and silently mean `ConvertZone`). A fixed `TimeSpan` offset (`TryGetZoneOffset`) is passed as text in the zone position of both forms.
- **`AsTimestamp`** (`OracleSqlExpressionConvertVisitor.cs:162`) -- an operand whose type is `DataType.DateTimeOffset` now goes through `Sys_Extract_Utc(value)` instead of a cast to `timestamp`: the cast keeps local fields and drops the zone, so one instant in two zones subtracted to a non-zero interval (issue 5797). Used by the interval-difference lowering above.

**`Oracle12SqlExpressionConvertVisitor`** (`Oracle12SqlExpressionConvertVisitor.cs`) adds:
- `PseudoFunctions.TRY_CONVERT` -> `CAST(x AS t DEFAULT NULL ON CONVERSION ERROR)` (12c+).
- `PseudoFunctions.TRY_CONVERT_OR_DEFAULT` -> `CAST(x AS t DEFAULT y ON CONVERSION ERROR)`.

### Parameter name normalization

Two normalizers extend `UniqueParametersNormalizer` (from [INTERNAL-API](../INTERNAL-API/INDEX.md)):

| Class | Max identifier length | File |
|---|---|---|
| `Oracle122ParametersNormalizer` | 128 (base class default) | `Oracle122ParametersNormalizer.cs` |
| `Oracle11ParametersNormalizer` | 30 | `Oracle11ParametersNormalizer.cs:5` |

Oracle 11g limits unquoted identifiers to 30 characters. Oracle 12.2+ raised the limit to 128 characters. `Oracle11ParametersNormalizer.MaxLength` overrides to 30.

`OracleDataProvider.GetQueryParameterNormalizer` always returns `Oracle11ParametersNormalizer` (`OracleDataProvider.cs:193-200`). A TODO comment acknowledges that `Oracle122ParametersNormalizer` cannot yet be enabled because the version enum has no `v122` value -- see issue [#4219](https://github.com/linq2db/linq2db/issues/4219).

`OracleDataProvider.CreateIdentifierService` returns `IdentifierServiceSimple(Version <= OracleVersion.v11 ? 30 : 128)` (`OracleDataProvider.cs:116-119`). This is the version-aware identifier-length service used for DDL identifier validation, distinct from the query-parameter normalizer path above.

Both normalizers also check `ReservedWords.IsReserved(name, ProviderName.Oracle)` to avoid collisions.

### Bulk copy strategies

`OracleBulkCopy` extends `BasicBulkCopy`. Strategy selected by `BulkCopyType` and `AlternativeBulkCopy`:

| `BulkCopyType` | Mechanism |
|---|---|
| `ProviderSpecific` | `OracleBulkCopy` (ADO.NET, ODP.NET-only). Falls back to `MultipleRows` if adapter has no bulk copy or columns need escaping (`OracleBulkCopy.cs:51-134`). |
| `MultipleRows` + `InsertAll` | `INSERT ALL ... INTO t VALUES(...) ... SELECT * FROM dual` (`OracleBulkCopy.cs:188-232`). |
| `MultipleRows` + `InsertInto` | `INSERT INTO t(cols) VALUES(:p1, ...)` with `SetArrayBindCount` / `ExecuteArray` oracle extension (`OracleBulkCopy.cs:234-431`). Single fixed row template: bounded only by `BulkCopyOptions.MaxBatchSize`; does not consult `MaxSqlLengthForBatch` / `MaxParametersForBatch` (documented on `AlternativeBulkCopy.InsertInto`). |
| `MultipleRows` + `InsertDual` | `INSERT INTO t ... SELECT ... FROM DUAL UNION ALL SELECT ...` (`OracleBulkCopy.cs:432-484`). |

`ProviderSpecificCopyAsync` for `IEnumerable<T>` (`:137-141`) calls `Task.FromResult(ProviderSpecificCopy(...))` because ODP.NET `BulkCopy.WriteToServer` has no async overload. The `IAsyncEnumerable<T>` overload (`:144-153`) materialises the async enumerator via `EnumerableHelper.AsyncToSyncEnumerable` then delegates to the same synchronous path.

`MultipleRowsConvertToParameter` (`OracleBulkCopy.cs:194-199`) is a static lambda that forces a value to a parameter when `BulkCopyOptions.UseParameters` is set or when the column data type is `Text`, `NText`, `Binary`, or `VarBinary` -- ensuring large/blob-typed values are always parameterised rather than inlined into the SQL string.

Batch limits: `OracleBulkCopy.MaxParameters` is `32766`; `MaxSqlLength` was raised from the Oracle 8-derived `65535` to `384 * 1024` UTF-16 characters of generated SQL (issue #5825: measured on Oracle 11 and 23, `INSERT ALL` and `INSERT ... SELECT FROM DUAL UNION ALL` of inlined literals parsed correctly up to 4M characters; 384K keeps >10x headroom and bounds hard-parse cost, since every inlined-literal batch is a distinct statement). Both are now plain property overrides, and the `OracleMultipleRowsCopy1` / `OracleMultipleRowsCopy3` helpers (sync + both async) became instance methods passing `MaxParameters` / `MaxSqlLength` instead of static consts. Users can raise the SQL cap via `BulkCopyOptions.MaxSqlLengthForBatch`.

Known limitation: ODP.NET bulk copy fails when any column name requires quoting. The check at `OracleBulkCopy.cs:67-77` detects this and falls back to `MultipleRows`.

### Mapping schema

`OracleMappingSchema` (`OracleMappingSchema.cs`) extends `LockedMappingSchema`. Six concrete subclasses cover the 3 providers x 2 versions matrix (e.g. `Native11MappingSchema`, `ManagedMappingSchema`). Key mappings:
- `Guid` -> `DataType.Guid` -> `Raw(16)` in DDL, serialized as `HEXTORAW(...)`.
- `DateTime` -> `TO_DATE(..., YYYY-MM-DD HH24:MI:SS)` literal.
- `DateTime2` -> `TIMESTAMP yyyy-MM-dd HH:mm:ss[.fff...]` with precision 0--7.
- `DateTimeOffset` -> `TIMESTAMP yyyy... +00:00`.
- `float` / `double` NaN/Infinity -> `BINARY_FLOAT_NAN`, `BINARY_FLOAT_INFINITY`, etc. The infinity checks go through `FloatingPointHelper.IsNegativeInfinity` / `IsPositiveInfinity` instead of `float`/`double` statics (`OracleMappingSchema.cs:89-110`) -- behavior-neutral helper swap.
- `decimal` -> `Number(28, 10)` default.
- `string` default -> `VarChar(255)`.
- Mixed char/nchar charset disambiguation via `HasInconsistentCharset` / `FixCharset` (`OracleExtensions.cs:11-43`).

On runtimes supporting `SUPPORTS_COMPOSITE_FORMAT` (net8+), format strings for DateTime/DateTimeOffset literals are cached as `CompositeFormat` instances for reduced allocation (`OracleMappingSchema.cs:19-62`).

`OracleMappingSchema` also exposes `OracleRemoteMappingSchema` (private inner class) and the static `GetRemoteMappingSchema(Type)` helper (`OracleMappingSchema.cs:270-289`) used to retrieve the remote-execution mapping schema by concrete subclass type -- required by the LinqService remoting path.

### Schema provider

`OracleSchemaProvider` queries Oracle data dictionary views:
- `ALL_TABLES` / `USER_TABLES` + `ALL_VIEWS` / `USER_VIEWS` + `ALL_MVIEWS` -- table and view list (`OracleSchemaProvider.cs:72`). The `ALL_*` path is used only when schema filters are set (markedly slower); the `USER_*` path is the default fast path.
- `ALL_CONS_COLUMNS` + `ALL_CONSTRAINTS` -- primary keys and foreign keys (`OracleSchemaProvider.cs:142`).
- `ALL_TAB_COLUMNS` / `USER_TAB_COLUMNS` + `ALL_COL_COMMENTS` -- column definitions with `CHAR_LENGTH` vs `DATA_LENGTH` disambiguation for string types (`OracleSchemaProvider.cs:188-271`).
- `IDENTITY_COLUMN` field present only on 12+: the provider calls `GetMajorVersion` via `PRODUCT_COMPONENT_VERSION` and selects different `IsIdentity` SQL accordingly (`OracleSchemaProvider.cs:173-196`).
- Procedures: `GetProcedureSchemaExecutesProcedure = true` -- both Managed and Native execute the procedure to get result metadata.

### Member translator

`OracleMemberTranslator` (`Translation/OracleMemberTranslator.cs`) extends `ProviderMemberTranslatorDefault`. Full translator content read in prior delta run (PR #5467, PR #5517) and re-read in this delta run (PR #5504, PR #5515), and re-read again in this delta run:

**`DateFunctionsTranslator`** -- extends `DateFunctionsTranslatorBase`:
- `TranslateDateTimeDatePart` -- `YEAR`/`MONTH`/`DAY`/`HOUR`/`MINUTE`/`SECOND` via `EXTRACT(part FROM {0})`; `Quarter` via `TO_NUMBER(TO_CHAR(dt,Q))`; `DayOfYear` via `TO_NUMBER(TO_CHAR(dt,DDD))`; `Week` via `TO_NUMBER(TO_CHAR(dt,WW))`; `Millisecond` via `TO_NUMBER(TO_CHAR(dt,FF)) / 1000`; `WeekDay` via `TRUNC`/`IW` arithmetic (`OracleMemberTranslator.cs:60-118`).
- `TranslateDateTimeOffsetDatePart` -- override removed; the base `DateFunctionsTranslatorBase.TranslateDateTimeOffsetDatePart` (`DateFunctionsTranslatorBase.cs:2871`) now delegates to `TranslateDateTimeDatePart` by default, after the operand has been brought into the reading frame (`FramedOperand`, `:2158`). The Oracle-specific part is the frame hooks:
  - `ToDateTimeOffsetFrame` (`OracleMemberTranslator.cs:147`) -- casts the operand to `TIMESTAMP(7)` (`TimestampType`, `:156`, built fresh so an operand `DbType` such as `date` is not kept). Needed because `EXTRACT` over a `TIMESTAMP WITH TIME ZONE` answers in UTC (12:15 +05:10 gives hour 7), while `TO_CHAR` reads the stored offset; this also removes the `.Day` vs `.DayOfYear` disagreement on one row.
  - `FromDateTimeOffsetFrame` (`:168`) -- the way back: `From_Tz(CAST(framed AS TIMESTAMP(7)), To_Char(original, 'TZH:TZM'))`, re-attaching the operand's own stored offset. Oracle does `TIMESTAMP WITH TIME ZONE` arithmetic in UTC, so adding a month to `2020-02-01 00:20 +00:40` (31 Jan in UTC) would otherwise land on 31 Feb (ORA-01839).
  - `FromNamedZoneFrame` (`:185`) -- delegates to `FromDateTimeOffsetFrame` with the zoned value as operand (the offset it has in its zone is the one it carries).
  - `TranslateDateTimeOffsetOffsetMinutes` (`:64`) -- `EXTRACT(TIMEZONE_HOUR FROM v) * 60 + EXTRACT(TIMEZONE_MINUTE FROM v)`; both parts are signed, so they add.
- `TranslateDateTimeDateAdd` (`OracleMemberTranslator.cs:190`) -- `Day`/`Week`/`Hour`/`Minute`/`Second`/... still use `INTERVAL '1' <unit>` multiplication. `Year`/`Quarter`/`Month` no longer do (`INTERVAL '1' MONTH` raises ORA-01839 when the target month lacks the day): they use `Add_Months(value, n * monthsPerUnit)`, which answers a `DATE`. Two corrections are layered on it: (1) `ADD_MONTHS` also clamps to month end when the *source* is a month's last day (.NET keeps the day number), so `GreatEst(Day(shifted) - Day(source), 0)` is subtracted; (2) the result is cast back to the operand type with a mandatory cast (so `FROM_TZ` still sees a `TIMESTAMP`), and for a non-`DATE` operand the sub-second remainder (`Mod(EXTRACT(SECOND FROM CAST(v AS TIMESTAMP(7))), 1)` through `NumToDsInterval(.., 'SECOND')`) is added back. The operand is repeated in the SQL; accepted rather than hoisted.
- `TranslateMakeDateTime` -- builds `TO_TIMESTAMP(concat_expr, YYYY-MM-DD HH24:MI:SS.FF3)` via `LPad`-padded string parts (`OracleMemberTranslator.cs:155-209`).
- `TranslateDateTimeTruncationToTime` -- `TO_CHAR(dt, HH24:MI:SS)` (`OracleMemberTranslator.cs:346`).
- `TranslateDateTimeOffsetTruncationToTime` (`OracleMemberTranslator.cs:360`) -- `TO_CHAR(CAST(v AS TIMESTAMP(7)), 'HH24:MI:SS.FF7')`, keeping the fraction; the cast is needed because a `DATE` rejects `FF` (ORA-01821) and a date column read as `DateTimeOffset` or through `Sql.AtTimeZone` arrives unframed.
- `TranslateDateTimeTruncationToDate` -- `TRUNC(dt)` (no format mask; truncates to day boundary) (`OracleMemberTranslator.cs:224-231`). This is the fix from PR #5517: the prior `ConvertConversion` path used `Trunc(x,DD)` with an explicit format; the translator now uses bare `TRUNC` without a format argument. Note: `ConvertConversion` in `OracleSqlExpressionConvertVisitor.cs:282-283` still emits `Trunc(x,DD)` for explicit cast-to-date paths (i.e. `CAST(datetime AS date)`) -- the two paths are distinct.
- `TranslateNow` -- emits `LOCALTIMESTAMP` (session time zone, `DateTime` typed) (`OracleMemberTranslator.cs:240-245`).
- `TranslateUtcNow` -- emits `SYS_EXTRACT_UTC(SYSTIMESTAMP)` (`DateTime` typed) (`OracleMemberTranslator.cs:233-238`). Note: `SYSTIMESTAMP` is passed as a fragment, not a function call.
- `TranslateZonedNow` -- emits `CURRENT_TIMESTAMP` (`DateTimeOffset` typed) (`OracleMemberTranslator.cs:247-250`).
- `TranslateZonedUtcNow` -- emits `SYSTIMESTAMP AT TIME ZONE 'UTC'` (`DateTimeOffset` typed) with `Precedence.Unary` (`OracleMemberTranslator.cs:398`), so a zone conversion over it parenthesises it (Oracle rejects two `AT TIME ZONE` in a row, ORA-00907).

**`OracleMathMemberTranslator`** -- extends `MathMemberTranslatorBase`:
- `Math.Max` -> `GREATEST(x, y)` (`OracleMemberTranslator.cs:260-267`).
- `Math.Min` -> `LEAST(x, y)` (`OracleMemberTranslator.cs:269-276`).

**`GuidMemberTranslator`** -- extends `GuidMemberTranslatorBase`:
- `Guid.ToString()` -> `LOWER(SUBSTR(RAWTOHEX(g),7,2)||SUBSTR(...,5,2)||...)` -- 8-group UUID format via byte-order-reversed hex slices, wrapped in null-check `CASE` (`OracleMemberTranslator.cs:290-327`).

**`OracleStringMemberTranslator`** -- extends `StringMemberTranslatorBase`:
- **`TranslateTrimStart`** -- emits `LTRIM(value)` / `LTRIM(value, trimChars)` with `ParametersNullabilityType.Nullable` (`OracleMemberTranslator.cs:337-345`). Added by PR #5515. Marked nullable because Oracle LTRIM/RTRIM can yield an empty string which Oracle treats as NULL, so the result is nullable even when both inputs are non-null.
- **`TranslateTrimEnd`** -- emits `RTRIM(value)` / `RTRIM(value, trimChars)` with `ParametersNullabilityType.Nullable` (`OracleMemberTranslator.cs:347-355`). Added by PR #5515. Same nullability rationale as `TranslateTrimStart`.
- **`TranslateStringJoin`** -- emits LISTAGG aggregate or plain concat depending on `withoutSeparator` parameter (`OracleMemberTranslator.cs:357-463`). Reworked by PR #5504:
  - `withoutSeparator=true` (i.e. `string.Concat` / no separator): calls `ConfigureConcat`, which emits a plain `SqlConcatExpression` (rendered as `v1 || v2 || ...` via `ConcatStyle.Pipes`). Avoids the `Coalesce`-based emulation, which is a no-op on Oracle (empty string equals NULL) and causes ORA-12704 charset mismatches.
  - `withoutSeparator=false` (i.e. `string.Join` with separator): calls `ConfigureConcatWsEmulation` with `wrapByCoalesce: false` and a `SUBSTR(valuesExpr, LENGTH(separator)+1)` lambda to strip the separator prefix. The LISTAGG-based aggregate path (DISTINCT modifier, filter-condition CASE, NVARCHAR->VARCHAR cast, `WITHIN GROUP (ORDER BY value)`) is used for aggregation contexts. The `IsWithinGroupRequired` property (virtual, `true` by default) controls whether `WITHIN GROUP` is always appended.
- **`TranslateIsNullOrWhiteSpace`** -- emits `LTRIM(value, WHITESPACES) IS NULL` (single predicate, no `value IS NULL` disjunct needed because Oracle treats empty string as NULL, so a fully-whitespace `LTRIM` result is already NULL) (`OracleMemberTranslator.cs:466-476`). Uses `ParametersNullabilityType.Nullable` on the `LTRIM` call.
- `String.Join` -> `LISTAGG(value, separator) WITHIN GROUP (ORDER BY value)` aggregate. Handles `DISTINCT` modifier, filter conditions (via CASE for non-GROUP BY contexts), NVARCHAR->VARCHAR cast (LISTAGG does not accept NVARCHAR) (`OracleMemberTranslator.cs:330-401`).

**`TranslateNewGuidMethod`** (on `OracleMemberTranslator` directly): `Guid.NewGuid()` -> `Sys_Guid()` (non-pure function) (`OracleMemberTranslator.cs:279-282`).

**`SqlTypesTranslation`**:
- `Sql.Money` -> `Decimal(19,4)` (`OracleMemberTranslator.cs:43-44`).
- `Sql.SmallMoney` -> `Decimal(10,4)` (`OracleMemberTranslator.cs:46-47`).
- `Sql.NVarChar(n)` -> `VarChar2(n)` (`OracleMemberTranslator.cs:49-55`).

**`OracleWindowFunctionsMemberTranslator`** -- extends `WindowFunctionsMemberTranslator`, wired in via `CreateWindowFunctionsMemberTranslator` override (both added this delta, `OracleMemberTranslator.cs:477-504`). Enables the Oracle window-function surface with standard SQL names: `IsKeepSupported`, `IsLeadLagNullTreatmentSupported`, `IsValueNullTreatmentSupported`, `IsNthValueFromSupported`, `IsAggregateDistinctSupported`, `IsVarianceSupported`, `IsVarianceBareSupported`, `IsCorrelationSupported`, `IsLinearRegressionSupported`, `IsMedianSupported`, `IsOrderedSetWindowedSupported` (group and windowed `PERCENTILE_CONT`/`PERCENTILE_DISC` forms), and `IsHypotheticalSetSupported` (hypothetical-set `RANK`/`DENSE_RANK`/`PERCENT_RANK`/`CUME_DIST`) are all `true`. `IsFrameGroupsSupported` and `IsFrameExclusionSupported` are `false` -- Oracle window frames do not support `GROUPS` mode or frame `EXCLUDE`. `TranslateRatioToReport` delegates to the shared `TranslateRatioToReportNative` helper rather than a bespoke Oracle expression.

## Key types

### Public surface (`Source/LinqToDB/DataProvider/Oracle/`)

| Type | Kind | Role |
|---|---|---|
| `OracleTools` | `static partial class` | Registration entry point: `GetDataProvider`, `CreateDataConnection`, `DefaultVersion`, `AutoDetectProvider` |
| `OracleTools` (partial `OracleXmlTable.cs`) | `static partial class` | `OracleXmlTable<T>` extension -- passes an in-memory collection or XML string as a virtual relational table via `XMLType(...) COLUMNS ...` |
| `OracleVersion` | `enum` | `AutoDetect`, `v11 = 11`, `v12 = 12` |
| `OracleProvider` | `enum` | `AutoDetect`, `Managed`, `Native`, `Devart` |
| `OracleOptions` | `sealed record` | `BulkCopyType`, `AlternativeBulkCopy`, `DontEscapeLowercaseIdentifiers`, `MaxStringParameterLength` (`int?`, default 4000; NCLOB-inference threshold; included in `CreateID`; binary-compat 3-arg ctor and `Deconstruct` overloads marked `EditorBrowsable.Never`, `TODO: remove in v7`) |
| `AlternativeBulkCopy` | `enum` | `InsertAll` (default), `InsertInto`, `InsertDual` |
| `OracleHints.Hint` | `static class` | String constants + parameterized helpers for all Oracle optimizer hints |
| `OracleHints` (`.generated.cs`) | `static partial class` | Generated typed extension methods (e.g. `AllRowsHint`, `FullHint`, `IndexHint`) on `IOracleSpecificQueryable<T>` / `IOracleSpecificTable<T>` |
| `OracleSpecificExtensions` | `static class` | `AsOracle<T>()` cast to `IOracleSpecificQueryable` / `IOracleSpecificTable` |
| `IOracleSpecificQueryable<T>` | `interface` | Marker for Oracle-scoped query extensions |
| `IOracleSpecificTable<T>` | `interface` | Marker for Oracle-scoped table hints |
| `OracleFactory` | `sealed class` (internal) | `IDataProviderFactory` -- reads `version` + assembly name from config attributes |

### Internal (`Source/LinqToDB/Internal/DataProvider/Oracle/`)

| Type | Role |
|---|---|
| `OracleDataProvider` | Abstract base; 6 concrete sealed subclasses above |
| `OracleSqlBuilderBase` + `.Merge.cs` | SQL builder base (abstract, partial) |
| `Oracle11SqlBuilder` / `Oracle12SqlBuilder` | Dialect-specific builders |
| `OracleDmlService` | `DmlServiceBase` subclass (public sealed): multi-step command scenarios for identity insert (OUT parameter), create-table-with-identity (sequence + trigger), truncate-with-identity-reset (PL/SQL block) |
| `Oracle11SqlOptimizer` / `Oracle12SqlOptimizer` | Statement transformation + take/skip rewriting |
| `OracleSqlExpressionConvertVisitor` / `Oracle12SqlExpressionConvertVisitor` | Expression-level rewrites |
| `Oracle11ParametersNormalizer` / `Oracle122ParametersNormalizer` | Identifier length enforcement |
| `OracleProviderAdapter` | ADO.NET type-mapping wrapper (3 static singletons) |
| `OracleProviderDetector` | Auto-detect client + version |
| `OracleMappingSchema` + 6 sub-schemas | Type/literal mapping |
| `OracleBulkCopy` | 4-strategy bulk insert |
| `OracleSchemaProvider` | Dictionary-view-based schema discovery |
| `OracleExtensions` (internal static) | `HasInconsistentCharset` / `FixCharset` helpers |
| `OracleMemberTranslator` | LINQ member -> Oracle SQL function translation (incl. nested `OracleWindowFunctionsMemberTranslator`) |
| `OracleSpecificTable<T>` / `OracleSpecificQueryable<T>` | Internal implementations of public interfaces |

## Oracle-specific features

### Identity / sequences

Oracle 11g has no `IDENTITY` columns. Identity is modelled via sequences and triggers, orchestrated by [`OracleDmlService`](#dml-service-oracledmlservice) (not the SQL builder):
1. `OracleSqlBuilderBase.GetIdentityExpression` emits `<schema>.<sequence>.nextval`.
2. On `CREATE TABLE` with an identity field, `OracleDmlService.BuildCommandScenario` returns a 3-step scenario: the create, then `CREATE SEQUENCE SIDENTITY_<table>` and `CREATE OR REPLACE TRIGGER TIDENTITY_<table> BEFORE INSERT ... SELECT seq.NEXTVAL INTO :NEW.<col> FROM dual` as `SqlRawStatement`s (`OracleDmlService.cs:60-88`). The former `CommandCount` / `BuildCommand` pair in `OracleSqlBuilderBase` is gone.
3. After insert, `BuildGetIdentity` emits `RETURNING <field> INTO :IDENTITY_PARAMETER`, and the scenario step carries `OutParameterName = "IDENTITY_PARAMETER"` so the interpreter reads the OUT parameter (`OracleDmlService.cs:90-100`).

Oracle 12c+ supports `GENERATED ALWAYS AS IDENTITY`. The schema provider reads `IDENTITY_COLUMN = YES` for v12+.

### Pagination

- v11: `ROWNUM`-based triple-nesting via `ReplaceTakeSkipWithRowNum`. The innermost query fetches data + adds `ROWNUM <= skip+take`; a middle query aliases ROWNUM as `RN`; the outer filters `RN > skip`.
- v12+: native `OFFSET n ROWS FETCH NEXT m ROWS ONLY` (builder `LimitFormat`/`OffsetFormat`).

### Empty string = NULL

Oracle treats empty string as NULL. `OracleSqlExpressionConvertVisitor.ConvertExprExprPredicate` rewrites any comparison against an empty string to the appropriate null-handling form for the full comparison operator set: `Equal` -> `IS NULL`; `NotEqual` -> `IS NOT NULL`; `Greater` -> `IS NOT NULL`; `LessOrEqual` -> `IS NULL`; `GreaterOrEqual` -> always-true `1=1`; `Less` -> always-false `1=0`. `Oracle11SqlOptimizer.IsParameterDependedElement` marks text-type parameters as query-plan-dependent when comparing to empty-string values.

### String concatenation (`SqlConcatExpression`)

PR #5504 introduced native `SqlConcatExpression` support. `OracleSqlBuilderBase.ConcatStyle` returns `ConcatBuildStyle.Pipes`, directing the base builder to emit `v1 || v2 || ...`. `OracleSqlExpressionConvertVisitor.ConvertConcat` overrides the base to skip the `Coalesce(x,empty-string)` null-guard wrap: on Oracle empty string is NULL so the wrap is a no-op, and additionally causes ORA-12704 character-set errors when NVARCHAR operands are involved. `ConcatRequiresExplicitStringCast` returns `false` since `||` auto-coerces. `OracleStringMemberTranslator.TranslateStringJoin` uses `ConfigureConcat` (plain concat, no separator stripping) when `withoutSeparator=true`, and `ConfigureConcatWsEmulation` with `wrapByCoalesce: false` plus a `SUBSTR`-based prefix-strip lambda when a separator is present.

### MERGE

Oracle invented the MERGE statement (SQL:2003 origin). `OracleSqlBuilderBase.Merge.cs` emits standard `MERGE INTO ... USING ... ON ... WHEN MATCHED THEN UPDATE ... WHEN NOT MATCHED THEN INSERT ...` with optional `DELETE WHERE` clause. `INSERT OR UPDATE` maps to MERGE via `BuildInsertOrUpdateQueryAsMerge(..., FROM SYS.DUAL)`. `IsUpsertUpdateWhereAfterSet = true` (added this delta) enforces the `WHEN MATCHED THEN UPDATE SET ... WHERE cond` clause ordering that Oracle requires -- the base builder alternate `WHEN MATCHED AND cond THEN UPDATE SET ...` shape is not accepted by Oracle parser.

### Multi-table INSERT

Oracle supports `INSERT ALL ... SELECT * FROM dual` and `INSERT FIRST ... SELECT * FROM dual`. `BuildMultiInsertQuery` / `BuildMultiInsertClause` support both `MultiInsertType.Unconditional` (INSERT ALL) and `MultiInsertType.First` (INSERT FIRST) with `WHEN ... THEN INTO ... ELSE INTO ...` conditional variants.

### XML table

`OracleTools.OracleXmlTable<T>` serialises a .NET `IEnumerable<T>` to an XML string in the format `<t><r><c0>...</c0>...</r></t>` and passes it via a parameter. The `OracleXmlTableAttribute` (a `Sql.TableExpressionAttribute`) rewrites the table expression to `XmlTable(/t/r PASSING XmlType({param}) COLUMNS col1 TYPE path c0, ...)` at query-building time (`OracleTools.OracleXmlTable.cs:114-179`).

### Global temporary tables

`BuildCreateTableCommand` maps all temp-table `TableOptions` combinations to `CREATE GLOBAL TEMPORARY TABLE`. `BuildEndCreateTableStatement` appends `ON COMMIT DELETE ROWS` (transaction-scoped) or `ON COMMIT PRESERVE ROWS` (session-scoped, default). `BuildDropTableStatement` wraps `TRUNCATE TABLE` in a `BEGIN ... EXCEPTION ... END` block before DROP to clear session rows and avoid ORA-14452 (`OracleSqlBuilderBase.cs:322-343`).

### Char/NChar charset mixing

Oracle raises errors when mixing CHAR/VARCHAR2 and NCHAR/NVARCHAR2 in set operations, CASE expressions, COALESCE, and VALUES. `OracleExtensions.HasInconsistentCharset` detects this (`OracleExtensions.cs:11`); `OracleExtensions.FixCharset` wraps the CHAR side with `TO_NCHAR(...)` or `CAST(... AS NCHAR)` (`OracleExtensions.cs:31-43`). Called from `ConvertCoalesce`, `ConvertSqlCondition`, `ConvertSqlCaseExpression`, `VisitSqlValuesTable`, and `FixSetOperationValues`. Note: `ConvertConcat` explicitly skips the `Coalesce` wrap precisely to avoid triggering this mismatch on NVARCHAR concat operands.

### Provider-specific parameter handling

- `BFile` -> `value = null` (not supported for input, `OracleDataProvider.cs:238-241`).
- `Boolean` -> `BYTE` / `NUMBER(1)`.
- `Guid` -> `byte[]` / `Raw(16)`.
- `DateTimeOffset` -> constructed `OracleTimeStampTZ` with explicit offset string.
- `DateTime` precision truncated: `DateTime` -> 0 decimals, `DateTime2` -> `Precision ?? 6`.
- Long strings -> `NText` data type to route to `NClob`: no longer done inside `SetParameter`; `OracleDataProvider.InferParameterDataType` override now promotes an `Undefined`-typed string parameter to `DataType.NText` when its length is `>= OracleOptions.MaxStringParameterLength` (default `4000`, measured in .NET characters, a heuristic with no byte-exact check). `null` disables the inference. Option is read via `dataConnection.Options.FindOrDefault(OracleOptions.Default)`.

### `SqlProviderFlags` notable settings

(`OracleDataProvider.cs:37-64`)
- `IsUpdateFromSupported = false` -- Oracle has no `UPDATE ... FROM`.
- `SupportedCorrelatedSubqueriesLevel = 1` -- one level of correlation allowed.
- `DoesProviderTreatsEmptyStringAsNull = true`.
- `SupportsBooleanType = false` (TODO: retest for Oracle 23ai).
- `MaxInListValuesCount = 1000` -- Oracle IN-list limit.
- `MaxColumnCount = 1000` -- caps columns per query; added this delta (`OracleDataProvider.cs:64`).
- `IsApplyJoinSupported = true` only for v12+.
- `CalculateSupportedCorrelatedLevelWithAggregateQueries = version < OracleVersion.v12` -- on v11 the supported correlated-subquery level is calculated with aggregate queries taken into account (`OracleDataProvider.cs:50`), next to `SupportedCorrelatedSubqueriesLevel = 1`.
- `IsColumnSubqueryShouldNotContainParentIsNotNull` and `IsColumnSubqueryWithParentReferenceAndTakeSupported` differ by version (`OracleDataProvider.cs:47-48`).
- `IsIdentityParameterRequired` -- no longer set by Oracle (the identity OUT parameter is declared by `OracleDmlService` via `OutParameterName`).

## Files (Tier 1 / Tier 2)

### Tier 1 (12 files -- all read)

| File | Role |
|---|---|
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleDataProvider.cs` | Abstract data provider + 6 concrete subclasses |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlBuilderBase.cs` | SQL builder base |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlBuilderBase.Merge.cs` | MERGE partial |
| `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle11SqlBuilder.cs` | v11 builder |
| `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle12SqlBuilder.cs` | v12+ builder |
| `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle11SqlOptimizer.cs` | v11 optimizer + ROWNUM rewrite |
| `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle12SqlOptimizer.cs` | v12+ optimizer |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleProviderAdapter.cs` | ADO.NET dynamic wrapper |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleProviderDetector.cs` | Auto-detect client + version |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleMappingSchema.cs` | Type/literal mapping (6 subclasses) |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleBulkCopy.cs` | Bulk copy (4 strategies) |
| `Source/LinqToDB/DataProvider/Oracle/OracleTools.cs` | Public registration entry point |

### Tier 2 (21/21 visited)

| File | Status |
|---|---|
| `Source/LinqToDB/DataProvider/Oracle/OracleVersion.cs` | Read -- version enum |
| `Source/LinqToDB/DataProvider/Oracle/OracleProvider.cs` | Read -- client enum |
| `Source/LinqToDB/DataProvider/Oracle/OracleOptions.cs` | Read -- provider options record |
| `Source/LinqToDB/DataProvider/Oracle/AlternativeBulkCopy.cs` | Read -- bulk copy mode enum |
| `Source/LinqToDB/DataProvider/Oracle/OracleTools.OracleXmlTable.cs` | Read -- XML table feature |
| `Source/LinqToDB/DataProvider/Oracle/OracleHints.cs` | Read -- hint constant catalog |
| `Source/LinqToDB/DataProvider/Oracle/OracleHints.generated.cs` | Read (sampled) -- generated hint extension methods |
| `Source/LinqToDB/DataProvider/Oracle/OracleSpecificExtensions.cs` | Read -- `AsOracle<T>()` cast |
| `Source/LinqToDB/DataProvider/Oracle/IOracleSpecificQueryable.cs` | Read -- marker interface (delta: file-scoped empty-body syntax only) |
| `Source/LinqToDB/DataProvider/Oracle/IOracleSpecificTable.cs` | Read -- marker interface (delta: file-scoped empty-body syntax only) |
| `Source/LinqToDB/DataProvider/Oracle/OracleFactory.cs` | Read -- config-based factory |
| `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle11ParametersNormalizer.cs` | Read -- 30-char limit |
| `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle122ParametersNormalizer.cs` | Read -- 128-char limit |
| `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle12SqlExpressionConvertVisitor.cs` | Read -- TRY_CONVERT for 12c+ |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlExpressionConvertVisitor.cs` | Read -- empty-string/bitwise/cast/concat rewrites |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSchemaProvider.cs` | Read (partial -- first 300 lines) |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleExtensions.cs` | Read -- charset helpers |
| `Source/LinqToDB/Internal/DataProvider/Oracle/Translation/OracleMemberTranslator.cs` | Read (full -- multiple delta runs; all sub-translators inspected including TrimStart/TrimEnd, reworked TranslateStringJoin, TranslateIsNullOrWhiteSpace, and the new `OracleWindowFunctionsMemberTranslator`) |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSpecificQueryable.cs` | Read -- sealed impl |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSpecificTable.cs` | Read -- sealed impl |
| `Source/LinqToDB/Internal/DataProvider/Oracle/OracleDmlService.cs` | Read (full, new this delta) -- DML command scenarios for identity |

### Tier 3 (1 file -- skipped)

- `Source/LinqToDB/DataProvider/Oracle/OracleHints.tt` -- T4 template that generates `OracleHints.generated.cs`

## Known issues / debt

1. **`Oracle11ParametersNormalizer` always used regardless of version.** `OracleDataProvider.GetQueryParameterNormalizer` hardcodes `Oracle11ParametersNormalizer` (30-char limit). `Oracle122ParametersNormalizer` exists but is never activated. See issue [#4219](https://github.com/linq2db/linq2db/issues/4219) and TODO at `OracleDataProvider.cs:195`. Note: `CreateIdentifierService` (added in a prior delta) IS version-aware, using 30 for v11 and 128 for v12+ -- the gap is specifically in the query-parameter normalizer path.

2. **`SupportsBooleanType = false` awaiting Oracle 23ai retest.** `OracleDataProvider.cs:52` has a TODO -- Oracle 23ai introduced a native `BOOLEAN` type; the flag has not been updated.

3. **Reserved words list is a static 11g merge.** `OracleSqlBuilderBase.IsReserved` notes the list is a merge of 11g SQL + PL/SQL reserved words and should be version-gated (`OracleSqlBuilderBase.cs:167-172`).

4. **`OracleBulkCopy` provider-specific path is synchronous-only.** Both `ProviderSpecificCopyAsync` overloads (`:137-141` for `IEnumerable<T>`, `:144-153` for `IAsyncEnumerable<T>`) delegate to the synchronous path because ODP.NET has no async `WriteToServer`.

5. **ODP.NET bulk copy column-escaping limitation.** Provider-specific bulk copy falls back to multi-row INSERT when any column name requires quoting (`OracleBulkCopy.cs:66-77`). A TODO notes ordinal-based column mapping as the fix.

6. **`BFile` parameter setting unsupported.** `OracleDataProvider.SetParameter` sets value to `null` for `DataType.BFile` (`OracleDataProvider.cs:238-241`) with a TODO.

7. **`function with ref_cursor return type returns object`** -- noted in `OracleSchemaProvider.cs:15` as a missing schema feature.

8. **Identity object naming duplicated.** `OracleDmlService.SequenceName` / `TriggerName` re-implement `OracleSqlBuilderBase.MakeIdentitySequenceName` / `MakeIdentityTriggerName` (the builder copies are still used by the DROP path), so the `SIDENTITY_` / `TIDENTITY_` prefixes live in two places (`OracleDmlService.cs:21-24`).

## Inbound / outbound dependencies

**Inbound:** `OracleTools` is the public entry point. `OracleFactory` is loaded by `DataProviderFactoryBase` via assembly scanning.

**Outbound:**
- [SQL-PROVIDER](../SQL-PROVIDER/INDEX.md): `BasicSqlBuilder<OracleOptions>`, `BasicSqlOptimizer`, `SqlExpressionConvertVisitor`, `DmlServiceBase` / `SqlCommandScenario` (via `OracleDmlService`).
- [INTERNAL-API](../INTERNAL-API/INDEX.md): `DynamicDataProviderBase<OracleProviderAdapter>`, `IDynamicProviderAdapter`, `BasicBulkCopy`, `ProviderDetectorBase<OracleProvider,OracleVersion>`, `UniqueParametersNormalizer`, `TypeMapper`, `SchemaProviderBase`, `MemberTranslatorBase`, `GetPublicInstanceMethodEx` extension.
- [MAPPING](../MAPPING/INDEX.md): `LockedMappingSchema`, `MappingSchema`.

## See also

- [SQL-PROVIDER](../SQL-PROVIDER/INDEX.md) -- `BasicSqlBuilder`, `BasicSqlOptimizer`, `SqlExpressionConvertVisitor`
- [INTERNAL-API](../INTERNAL-API/INDEX.md) -- `DynamicDataProviderBase`, `BasicBulkCopy`, `ProviderDetectorBase`, `TypeMapper`
- [MAPPING](../MAPPING/INDEX.md) -- `LockedMappingSchema`
- [PROV-SQLSERVER](../PROV-SQLSERVER/INDEX.md), [PROV-POSTGRES](../PROV-POSTGRES/INDEX.md), [PROV-MYSQL](../PROV-MYSQL/INDEX.md) -- parallel provider implementations for cross-reference

<details><summary>Coverage</summary>

- Tier 1 (visited / total): 12 / 12
- Tier 2 (visited / total): 21 / 21 (100%)
- Tier 3 (skipped, logged): 1 (`OracleHints.tt`)

Delta run (sha 4a478ff14):
- Read: `Source/LinqToDB/Internal/DataProvider/Oracle/OracleBulkCopy.cs` (full -- includes `MultipleRowsConvertToParameter` static lambda forcing Text/NText/Binary/VarBinary values to parameters)
- Read: `Source/LinqToDB/Internal/DataProvider/Oracle/Translation/OracleMemberTranslator.cs` (full -- previously partial; PR #5467 now-virtual split and PR #5517 `TranslateDateTimeTruncationToDate` use bare `TRUNC` instead of `Trunc(x,DD)`)

Read (this run -- delta, sha 2e67bafc9):
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlBuilderBase.cs` -- `ConcatStyle` property added returning `ConcatBuildStyle.Pipes` (PR #5504); rest of file unchanged from prior build-time read.
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlExpressionConvertVisitor.cs` -- two new members added by PR #5504: `ConcatRequiresExplicitStringCast` returns `false` (Oracle `||` auto-coerces), and `ConvertConcat` skips the base `Coalesce` wrap to avoid no-op semantics and ORA-12704 charset mismatches on NVARCHAR operands.
- `Source/LinqToDB/Internal/DataProvider/Oracle/Translation/OracleMemberTranslator.cs` -- `OracleStringMemberTranslator` gained `TranslateTrimStart` / `TranslateTrimEnd` overrides (PR #5515, `ParametersNullabilityType.Nullable` because LTRIM/RTRIM can produce empty = NULL on Oracle) and `TranslateStringJoin` was reworked (PR #5504): `withoutSeparator=true` routes through `ConfigureConcat` (plain `||` emission); `withoutSeparator=false` routes through `ConfigureConcatWsEmulation` with `wrapByCoalesce: false` and a `SUBSTR`-based separator-strip lambda.

Read (this run -- delta, sha b3340aa9):
- `Source/LinqToDB/DataProvider/Oracle/OracleOptions.cs` -- no substantive changes; `BulkCopyType`, `AlternativeBulkCopy`, `DontEscapeLowercaseIdentifiers` parameters unchanged.
- `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle11SqlOptimizer.cs` -- no substantive changes; content matches prior documentation.
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleDataProvider.cs` -- added `CreateIdentifierService()` override returning `IdentifierServiceSimple(Version <= OracleVersion.v11 ? 30 : 128)` at line 116-119; this is the version-aware identifier-length service (distinct from `GetQueryParameterNormalizer` which still hardcodes 30-char limit).
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleMappingSchema.cs` -- added `#if SUPPORTS_COMPOSITE_FORMAT` blocks caching format strings as `CompositeFormat` instances for net8+ performance; added `OracleRemoteMappingSchema` inner class and `GetRemoteMappingSchema(Type)` static helper for LinqService remoting path.
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleProviderDetector.cs` -- added explicit version-string detection for Oracle 18, 19, and 21 (all mapped to `OracleVersion.v12`) at lines 52-54.
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlExpressionConvertVisitor.cs` -- expanded `ConvertExprExprPredicate` to handle the full operator set against empty string (not just Equal/NotEqual); added `ConvertSqlExpression` override for `To_Number(To_Char(... FF))` millisecond fragment normalization; added `ConvertSqlFunction` override mapping `CharIndex` to Oracle `InStr`.
- `Source/LinqToDB/Internal/DataProvider/Oracle/Translation/OracleMemberTranslator.cs` -- added `TranslateIsNullOrWhiteSpace` override to `OracleStringMemberTranslator` emitting `LTRIM(value, WHITESPACES) IS NULL`.

Read (this run -- delta, sha 36ee4f82f):
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleDataProvider.cs` -- added `SqlProviderFlags.MaxColumnCount = 1000` alongside the pre-existing `MaxInListValuesCount` setting; no other substantive changes since the `b3340aa9` delta read.
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlBuilderBase.Merge.cs` -- added `IsUpsertUpdateWhereAfterSet => true` override: Oracle MERGE only accepts `WHEN MATCHED THEN UPDATE SET ... WHERE cond`, not `WHEN MATCHED AND cond THEN UPDATE SET ...`.
- `Source/LinqToDB/Internal/DataProvider/Oracle/Translation/OracleMemberTranslator.cs` -- added `OracleWindowFunctionsMemberTranslator` (extends `WindowFunctionsMemberTranslator`) plus the `CreateWindowFunctionsMemberTranslator` override wiring it in; enables the Oracle full statistical/regression/ordered-set/hypothetical-set window-function surface (variance, correlation, linear regression, median, `KEEP`, `LEAD`/`LAG`/`VALUE` null-treatment, `NTH_VALUE FROM`, aggregate `DISTINCT`, windowed `PERCENTILE_CONT`/`DISC`, hypothetical-set `RANK` family) while excluding `GROUPS` frame mode and frame `EXCLUDE`; `TranslateRatioToReport` delegates to `TranslateRatioToReportNative`. Also includes a cosmetic no-op simplification of `TranslateNewGuidMethod` (inlined the local variable, no behavior change).
Read (this run -- delta, sha 05150894e):
- `Source/LinqToDB/DataProvider/Oracle/AlternativeBulkCopy.cs` -- XML doc fix (`BulkCopyType.MultipleRows`, not `RowByRow`) and note that `InsertInto` is bounded only by `MaxBatchSize`, not by `MaxSqlLengthForBatch` / `MaxParametersForBatch`.
- `Source/LinqToDB/DataProvider/Oracle/OracleOptions.cs` -- new `int? MaxStringParameterLength = 4000` positional parameter (copy ctor, `CreateID`), plus binary-compat 3-arg ctor and `Deconstruct` overloads (`EditorBrowsable.Never`, remove in v7).
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleBulkCopy.cs` -- `MaxSqlLength` 65535 -> 384*1024 chars (issue #5825 measurement); `MaxParameters`/`MaxSqlLength` are property overrides; multi-row copy helpers 1 and 3 became instance methods.
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleDataProvider.cs` -- removed the `string.Length >= 4000` -> `NText` promotion from `SetParameter`; added `InferParameterDataType` override driven by `OracleOptions.MaxStringParameterLength`.
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlExpressionConvertVisitor.cs` -- interval-difference / shift lowering (`CanLowerIntervalDifference`, `IntervalResolution`, `ElapsedTicks`, `CanLowerIntervalShift`, `LowerTemporalArithmetic`, `TruncateDivide` -> `Trunc`), non-mutating `ConvertCoalesce` / `VisitSqlValuesTable` charset fixes, `IsWindowOrderByRequired` override.

Read (this run -- delta, sha 89b5ce162):
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleDataProvider.cs` -- new `SqlProviderFlags.CalculateSupportedCorrelatedLevelWithAggregateQueries = version < OracleVersion.v12`.
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleMappingSchema.cs` -- float/double infinity literal checks switched to `FloatingPointHelper.IsNegativeInfinity` / `IsPositiveInfinity` (no behavior change).
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlExpressionConvertVisitor.cs` -- new `ConvertDefaultValue` override: a `DateTime` default typed `DateTimeOffset` becomes a `DateTimeOffset` value with zero offset.

Read (this run -- delta):
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleDmlService.cs` (A) -- new public sealed `DmlServiceBase` subclass: `BuildCommandScenario` returns multi-step scenarios for truncate-with-identity-reset (truncate + PL/SQL sequence reset block, `insideStringLiteral` sequence name), create-table-with-identity (create + `CREATE SEQUENCE` + `CREATE OR REPLACE TRIGGER`), and identity insert (`OutParameterName = "IDENTITY_PARAMETER"`).
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleDataProvider.cs` (M) -- `CreateDmlService()` override returning `OracleDmlService`, removed `SqlProviderFlags.IsIdentityParameterRequired = true`.
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlBuilderBase.cs` (M) -- removed `_identityField`, `CommandCount` and `BuildCommand` (moved to `OracleDmlService`), `ShouldBuildWhere` now reads `selectQuery.Select.TakeValue` / `SkipValue` instead of calling `SqlOptimizer.ConvertSkipTake`.
- `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle12SqlBuilder.cs` (M) -- `ShouldBuildWhere` uses `selectQuery.Where.SearchCondition` directly (no `PrepareSearchCondition`).
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleProviderAdapter.cs` (M) -- `TryAddTypeReader` uses `GetPublicInstanceMethodEx` (new `LinqToDB.Internal.Extensions` using) instead of `Type.GetMethod`.

Read (this run -- delta, sha 50e1a763f):
- `Source/LinqToDB/DataProvider/Oracle/IOracleSpecificQueryable.cs` (M) -- cosmetic: empty body `{ }` replaced by a semicolon-terminated declaration (`interface IOracleSpecificQueryable<out TSource> : IQueryable<TSource>;`); no API change.
- `Source/LinqToDB/DataProvider/Oracle/IOracleSpecificTable.cs` (M) -- cosmetic: same empty-body-to-semicolon change, `where TSource : notnull;`; no API change.

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlExpressionConvertVisitor.cs` (M, read diff in full) -- `AsTimestamp` uses `Sys_Extract_Utc` for offset operands; time-zone lowering (`CanLowerTimeZoneConversion`, `RequiresConstantTimeZone`, `LowerTimeZoneConversion`).
- `Source/LinqToDB/Internal/DataProvider/Oracle/Translation/OracleMemberTranslator.cs` (M, read diff in full) -- DateTimeOffset frame hooks, offset minutes, `Add_Months` shifts with clamp correction, offset time truncation, `TranslateDateTimeOffsetDatePart` override removed (base `DateFunctionsTranslatorBase.cs:2871` read), `TranslateZonedUtcNow` precedence.

</details>
