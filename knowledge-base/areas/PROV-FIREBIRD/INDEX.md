---
area: PROV-FIREBIRD
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 11/11
coverage_tier_2: 14/14
---

# PROV-FIREBIRD

Firebird provider for linq2db. Single ADO.NET client (`FirebirdSql.Data.FirebirdClient`, assembly name `FirebirdSql.Data.FirebirdClient`), four concrete dialect versions (v2.5, v3, v4, v5). No schemas -- Firebird is a schema-less database; all objects live in a single namespace per database file.

## Public surface

Entry point: `FirebirdTools` (`Source/LinqToDB/DataProvider/Firebird/FirebirdTools.cs`). All public members now carry XML docs.

- `FirebirdTools.GetDataProvider(FirebirdVersion, ...)` -- returns the per-version `IDataProvider` from `FirebirdProviderDetector`.
- `FirebirdTools.CreateDataConnection(string/DbConnection/DbTransaction, FirebirdVersion)` -- convenience factory producing a configured `DataConnection`.
- `FirebirdTools.ResolveFirebird(string/Assembly)` -- registers an `AssemblyResolver` so the ADO.NET assembly can be found in a non-default path. Uses `FirebirdProviderAdapter.AssemblyName` = `"FirebirdSql.Data.FirebirdClient"`.
- `FirebirdTools.ClearAllPools()` -- delegates to `FirebirdProviderAdapter.Instance.ClearAllPools` (invokes `FbConnection.ClearAllPools()` via `TypeMapper`); evicts every Firebird pool process-wide.
- `FirebirdTools.ClearPool(DbConnection)` / `FirebirdTools.ClearPool(string connectionString)` [NEW] -- scoped pool eviction: delegate to `FirebirdProviderAdapter.Instance.ClearPool` / `ClearPoolByConnectionString` (wrap `FbConnection.ClearPool(FbConnection)` / `FbConnection.ClearPool(string)`), leaving pools for other databases untouched.
- `FirebirdTools.AutoDetectProvider` -- wraps `FirebirdProviderDetector.AutoDetectProvider`; toggle to disable server-version query.

Options record: `FirebirdOptions` (`Source/LinqToDB/DataProvider/Firebird/FirebirdOptions.cs`) -- sealed record extending `DataProviderOptions<FirebirdOptions>`. Key fields:
- `BulkCopyType` (default `MultipleRows`) -- chooses bulk copy strategy.
- `IdentifierQuoteMode` (default `Auto`) -- drives identifier quoting throughout `FirebirdSqlBuilder`.
- `IsLiteralEncodingSupported` (default `true`) -- enables UTF-8 hex-escape literals for non-ASCII strings.

Extension surface: `FirebirdExtensions` / `IFirebirdExtensions` (`Source/LinqToDB/DataProvider/Firebird/FirebirdExtensions.cs`, `IFirebirdExtensions.cs`) -- marker interface (now declared with a semicolon body, `public interface IFirebirdExtensions;`, no members) + one SQL extension method `UuidToChar` mapping to `UUID_TO_CHAR({guid})`.

Factory: `FirebirdFactory` (`Source/LinqToDB/DataProvider/Firebird/FirebirdFactory.cs`) -- `DataProviderFactoryBase` impl; reads `"version"` attribute from config and dispatches to `FirebirdTools.GetDataProvider`.

## Version enumeration

`FirebirdVersion` (`Source/LinqToDB/DataProvider/Firebird/FirebirdVersion.cs`):

| Value | Meaning |
|---|---|
| `AutoDetect` | query `rdb$get_context('SYSTEM', 'ENGINE_VERSION') from rdb$database` at connect time |
| `v25` | Firebird 2.5+ dialect (legacy: `FIRST n SKIP m`, generator-based identity, no BOOLEAN) |
| `v3` | Firebird 3+ (`OFFSET ... ROWS FETCH NEXT ... ROWS ONLY`, BOOLEAN, window functions, MERGE, RETURNING, predicates comparison) |
| `v4` | Firebird 4+ (`LATERAL`/`APPLY`, `DECFLOAT`, `INT128`, `TIMESTAMP WITH TIME ZONE`, `TIME WITH TIME ZONE`, `BINARY`/`VARBINARY`) |
| `v5` | Firebird 5+ (native `QUARTER` extract, `LIST DISTINCT`, extended `MERGE ... NOT MATCHED BY SOURCE`, larger IN-list limit: 65535 vs 1500) |

## Identifier quoting

`FirebirdIdentifierQuoteMode` (`Source/LinqToDB/DataProvider/Firebird/FirebirdIdentifierQuoteMode.cs`):

| Mode | Behaviour |
|---|---|
| `None` | Never quote. Developer ensures no reserved words or special chars. Only valid for Dialect 1 databases. |
| `Quote` | Always quote with `"..."`. Preserves case. Required when mixed-case identifiers are needed. |
| `Auto` (default) | Quote only when necessary: reserved word, non-ASCII, digit/`$`/`_` as first char, or anything outside `[A-Z0-9$_]`. |

Firebird folds unquoted identifiers to **uppercase** (opposite convention from PostgreSQL which folds to lowercase). An unquoted mixed-case name is physically stored uppercased, so reading `rdb$relation_name` via schema discovery must account for this. `FirebirdSqlBuilder` converts unquoted identifiers to uppercase (`ToUpperInvariant`) when comparing against the `rdb$relations`, `rdb$generators`, `rdb$triggers` system tables during DDL: in `BuildDropTableStatement` (`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlBuilder.cs:318-321`) and in `BuildCreateTableStatement` (`FirebirdSqlBuilder.cs:455-458`).

`IsValidIdentifier` in `FirebirdSqlBuilder` (`FirebirdSqlBuilder.cs:215-226`) enforces: first char `[A-Z]`, remaining `[A-Z0-9$_]`, not a reserved word. The check is uppercase-only because pre-quoting normalization is uppercase.

## Per-version provider hierarchy

### Concrete providers

Four sealed classes in `FirebirdDataProvider.cs:20-23`:

```
FirebirdDataProvider25 : FirebirdDataProvider  (ProviderName.Firebird25, FirebirdVersion.v25)
FirebirdDataProvider3  : FirebirdDataProvider  (ProviderName.Firebird3,  FirebirdVersion.v3)
FirebirdDataProvider4  : FirebirdDataProvider  (ProviderName.Firebird4,  FirebirdVersion.v4)
FirebirdDataProvider5  : FirebirdDataProvider  (ProviderName.Firebird5,  FirebirdVersion.v5)
```

All extend `FirebirdDataProvider : DynamicDataProviderBase<FirebirdProviderAdapter>`.

`FirebirdDataProvider.CreateSqlBuilder` dispatch (`FirebirdDataProvider.cs:123-131`):

| Version | Builder |
|---|---|
| `v3` | `Firebird3SqlBuilder` |
| `>= v4` | `Firebird4SqlBuilder` |
| `v25` (default) | `FirebirdSqlBuilder` |

`FirebirdDataProvider.GetSqlOptimizer` (`FirebirdDataProvider.cs:135-138`): returns stored `_sqlOptimizer` field (initialized in constructor: `v3+` -> `Firebird3SqlOptimizer`; `v25` -> `FirebirdSqlOptimizer`).

`FirebirdDataProvider.CreateMemberTranslator` (`FirebirdDataProvider.cs:105-114`): four-way dispatch -- `v25` -> `Firebird25MemberTranslator` (new); `>= v5` -> `Firebird5MemberTranslator`; `>= v4` -> `Firebird4MemberTranslator`; `_` (now v3 only) -> `FirebirdMemberTranslator`. (Historical: through PR #5467, v4 shared `FirebirdMemberTranslator` with v25/v3; `Firebird4MemberTranslator` split off in #5467. `Firebird25MemberTranslator` split off in this delta, giving v25 its own window-function-suppressing translator -- see `### Window function member-translator hierarchy` below.)

`CreateIdentifierService` (`FirebirdDataProvider.cs:116-119`): max identifier length = 31 chars for `v3` and below, 63 chars for `v4+`.

`CreateDmlService` (`FirebirdDataProvider.cs:121`) [NEW]: returns `new FirebirdDmlService()` -- see `### FirebirdDmlService` below.

### SqlProviderFlags distinctions

Set in `FirebirdDataProvider` constructor (`FirebirdDataProvider.cs:33-67`):

- `IsWindowFunctionsSupported`: v3+
- `IsApplyJoinSupported`, `IsOuterApplyJoinSupportsCondition`: v4+
- `SupportsPredicatesComparison`, `SupportsBooleanType`: v3+
- `MaxInListValuesCount`: v5 -> 65535; others -> 1500
- `IsDistinctSetOperationsSupported`: false (never)
- `IsUpdateFromSupported`: false
- `OutputUpdateUseSpecialTables`, `OutputMergeUseSpecialTables`: true (uses `RETURNING ... INTO` style, not `OUTPUT`)
- `IsUpdateOutputRowsSupported` [NEW]: `Version >= v5`. Before v5 `RETURNING` is a singleton -- it yields one record whatever the UPDATE matched, so a zero-row update is indistinguishable from a one-row update and the output cannot report affected rows.
- `SupportedCorrelatedSubqueriesLevel`: 2
- `IsInsertOrUpdateWithPredicateSupported`, `IsUpsertMergeWithPredicateSupported` (`FirebirdDataProvider.cs:59-65`) [NEW]: `Version > v25` (i.e. v3+). v2.5's MERGE has no `WHEN MATCHED [AND <cond>]` form and no `UPDATE SET ... WHERE`; single-item `Upsert.Update.When` on v2.5 routes through the 3-query alt-path (`SetIfExistsUpdateElseInsert`), and predicate-bearing MERGE-lowering configurations on v2.5 raise `Error_Upsert_MergeWithPredicate_NotSupported` instead of emitting invalid SQL. These flags are pre-existing cross-provider `SqlProviderFlags` (also set by MySql/SqlServer/SapHana/Sybase/Informix, consumed by `Internal/Linq/Builder/UpsertBuilder.cs`) -- this delta only adds Firebird's per-version values.

## SqlBuilder hierarchy

```
BasicSqlBuilder<FirebirdOptions>
  +-- FirebirdSqlBuilder          (v25 and default; partial + FirebirdSqlBuilder.Merge.cs)
        +-- Firebird3SqlBuilder   (v3: OFFSET/FETCH pagination, suppresses FIRST/SKIP)
              +-- Firebird4SqlBuilder  (v4: LATERAL/CROSS JOIN LATERAL, BINARY/VARBINARY types, GUID -> BINARY(16))
```

v5 uses `Firebird4SqlBuilder` (no dedicated subclass); v5 differences are in the optimizer flag (`MaxInListValuesCount`) and the member translator (`Firebird5MemberTranslator`).

### FirebirdSqlBuilder (v25) key overrides

- `CteFirst => false` -- CTEs come after the SELECT clause, not before (`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlBuilder.cs:24`).
- `ConcatStyle => ConcatBuildStyle.Pipes` (`FirebirdSqlBuilder.cs:26`) -- instructs `BasicSqlBuilder` to emit `SqlConcatExpression` nodes as `expr1 || expr2` rather than using a `CONCAT()` function call. Added in PR #5504 alongside the `SqlConcatExpression` AST node.
- `GetPrecedence` [NEW] (`FirebirdSqlBuilder.cs:29-30`): `SqlConcatExpression` gets `Precedence.Unary + 1` -- Firebird binds `||` tighter than every arithmetic operator, unary minus included, so the operands of an enclosing arithmetic expression are parenthesized accordingly.
- `BuildSelectClause` (`FirebirdSqlBuilder.cs:46-67`): empty FROM -> `FROM rdb$database` (Firebird requires a FROM clause; `rdb$database` is the canonical single-row dummy table).
- Pagination (`FirebirdSqlBuilder.cs:69-105`): `FIRST {n}` / `SKIP {n}` syntax for SELECT; UPDATE/DELETE use `ROWS n + 1 TO n + take` syntax. For UPDATE/DELETE, `BuildOffsetLimit` now reads `selectQuery.Select.TakeValue` / `SkipValue` (resolved during render-prep by `SqlExpressionConvertVisitor.ResolveSkipTakeValues`) instead of calling `SqlOptimizer.ConvertSkipTake` [NEW].
- Truncate-with-identity-reset [CHANGED]: the `CommandCount` and `BuildCommand` overrides (second command `SET GENERATOR GIDENTITY_<table> TO 0`) were removed from the builder. The two-step sequence is now produced by `FirebirdDmlService.BuildCommandScenario` (see below).
- `BuildTypedExpression` [CHANGED]: parameter values are read via `RenderContext.EvaluationContext.ParameterValues` (was `OptimizationContext`). When no CAST is emitted the bare operand is built with `Precedence.Primary` (the dropped CAST was a primary expression), otherwise with default precedence.
- `IsRecursiveCteKeywordRequired = true` -- emits `WITH RECURSIVE` keyword.
- `GetIdentityExpression` (`FirebirdSqlBuilder.cs:128-134`): uses `GEN_ID(generatorName, 1)` when `SequenceAttributes` present.
- `BuildGetIdentity` (`FirebirdSqlBuilder.cs:116-126`): emits `RETURNING <field>` after INSERT.
- `BuildDropTableStatement` / `BuildCreateTableStatement` (`FirebirdSqlBuilder.cs:279-575`): wraps complex DDL (identity support via triggers + generators, DROP/CREATE IF EXISTS checks) inside `EXECUTE BLOCK ... AS BEGIN ... END` PSQL blocks. Generator named `GIDENTITY_<tablename>`, trigger named `TIDENTITY_<tablename>`, BEFORE INSERT, calls `GEN_ID(..., 1)`.
- `BuildDataTypeFromDataType` (`FirebirdSqlBuilder.cs:136-205`): maps `INT128`, `DECFLOAT`, `TIMESTAMP WITH TIME ZONE`, `TIME WITH TIME ZONE`; VarChar defaults to 255 with `CHARACTER SET UNICODE_FSS`; Guid -> `CHAR(16) CHARACTER SET OCTETS`; VarBinary > 32765 -> `BLOB`.
- `BuildInsertOrUpdateQuery` (`FirebirdSqlBuilder.cs:263-266`): redirects to `BuildInsertOrUpdateQueryAsMerge` with fake table `rdb$database`.
- `GetParameterCastType` [NEW] (replaces the former `BuildParameter` override): returns `GetValueBasedParameterCastType(parameter)` -- a shared `BasicSqlBuilder` helper that derives the CAST target from the parameter's runtime value (length from string/byte[], decimal facets). Parameters with `NeedsCast = true` are still cast via `BuildTypedExpression`, but the inline copy of that logic (and its `DataType.Undefined` mapping-schema trick / Variant guard TODOs) is gone from this class.
- `NullCharSize = 1`, `UnknownCharSize = 8191` (v25 virtual fields, overridable): used in `BuildTypedExpression` for NVarChar/NChar sizing.
- `BuildObjectName` (`FirebirdSqlBuilder.cs:351-367`): no schema/catalog support; only package + name (Firebird has packages, not schemas). Catalog is silently dropped.

### Firebird3SqlBuilder overrides

`Source/LinqToDB/Internal/DataProvider/Firebird/Firebird3SqlBuilder.cs`:
- `LimitFormat` -> `"FETCH NEXT {0} ROWS ONLY"` (standard SQL pagination).
- `OffsetFormat` -> `"OFFSET {0} ROWS"`.
- `OffsetFirst = true` -- OFFSET clause precedes FETCH.
- `BuildSkipFirst` suppressed (no-op) -- FIRST/SKIP not used.

### Firebird4SqlBuilder overrides

`Source/LinqToDB/Internal/DataProvider/Firebird/Firebird4SqlBuilder.cs`:
- `BuildJoinType`: `CrossApply` -> `CROSS JOIN LATERAL`; `OuterApply` -> `LEFT JOIN LATERAL`.
- `BuildDataTypeFromDataType`: `Guid` -> `BINARY(16)`; `Binary` -> `BINARY(n)` / `BINARY`; `VarBinary` -> `VARBINARY(n)` / `BLOB` (v4 added native binary types).

### FirebirdSqlBuilder.Merge.cs (partial class on FirebirdSqlBuilder)

`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlBuilder.Merge.cs`:
- `IsValuesSyntaxSupported = false` -- MERGE source must use SELECT, not VALUES (Firebird limitation: parameters in MERGE source VALUES cause "Data type unknown").
- `IsSqlValuesTableValueTypeRequired` [CHANGED]: row elements are inspected directly (`rows[row][column] is SqlParameter` / `SqlValue`) -- the former `ConvertElement(...)` wrapping was dropped, logic otherwise unchanged.
- `FakeTable = "rdb$database"` -- used as MERGE source dummy table.
- `IsSqlValuesTableValueTypeRequired`: type inference for MERGE source columns -- strings need type hints to avoid CHAR padding; numeric types (uint, long, ulong, float, double, decimal) need type casting in row 0.
- `BuildMergeOperationDeleteBySource` / `BuildMergeOperationUpdateBySource` -- emits `WHEN NOT MATCHED BY SOURCE ... THEN DELETE/UPDATE` (FB5+).

### FirebirdDmlService [NEW]

`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdDmlService.cs` -- `public sealed class FirebirdDmlService : DmlServiceBase`, created by `FirebirdDataProvider.CreateDmlService`.
- `IsTableNotFoundExceptionCore` => `false` (no Firebird-specific table-not-found detection).
- `BuildCommandScenario(SqlStatement, SqlProviderFlags, ISqlExpressionFactory)`:
  - `SqlTruncateTableStatement { ResetIdentity: true }` with identity fields -> two `SqlCommandStep`s, both `SqlStepKind.NonQuery`: the truncate, then a `SqlRawStatement` `SET GENERATOR {0} TO 0` over `GIDENTITY_<table>` (`ConvertType.NameToQueryTable`), with `OutcomeSteps = [0]`. Replaces the old builder-side `CommandCount` / `BuildCommand` pair.
  - `SqlInsertStatement { Insert.WithIdentity: true }` -> one NonQuery step with `OutParameterName = "IDENTITY_PARAMETER"`: the insert renders a trailing `RETURNING <id>` and the interpreter reads the OUT parameter after `ExecuteNonQuery` (the Firebird client cannot return values through a reader).
  - Anything else -> `base.BuildCommandScenario`.

## SqlOptimizer hierarchy

```
BasicSqlOptimizer
  +-- FirebirdSqlOptimizer        (v25: base)
        +-- Firebird3SqlOptimizer  (v3+: uses Firebird3SqlExpressionConvertVisitor)
```

`FirebirdSqlOptimizer` (`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlOptimizer.cs`):
- `TransformStatement`: rewrites DELETE/UPDATE via `GetAlternativeDelete` / `GetAlternativeUpdate` (Firebird does not support `DELETE/UPDATE ... FROM`; uses subquery form).
- `FinalizeStatement`: calls `WrapParameters` -- wraps parameters in `CAST()` across select columns, UPDATE sets, INSERT/UPDATE merge, output, function parameters, and binary expressions. This is required because Firebird does not infer parameter types from context reliably (`FirebirdSqlOptimizer.cs:81-130`). The in-code comments now name the regression tests by descriptive name: `ParameterTests.UpdateByteColumnWithNegativeVariableOffset` (binary-expression CAST case, formerly `Issue4963`) -- comment-only change, no behavior change.
- `IsParameterDependedElement`: LIKE predicates with non-literal operands are parameter-depended; SearchString predicates are not (they use Firebird-specific functions).
- `WrapParameters` BETWEEN pass (`FirebirdSqlOptimizer.cs:111-129`): after the `WrapParametersVisitor` run, `statement.VisitAll` finds each `SqlPredicate.Between` whose value (`Expr1`) is a query parameter (`SqlParameter { IsQueryParameter: true }` after `QueryHelper.UnwrapNullablity`) and whose low bound is a query parameter too, or -- for `NOT BETWEEN` only (`between.IsNot`) -- whose high bound is, and sets `Expr1 = QueryHelper.EnsureParameterCast(...)`. Reason: Firebird finds no type for the value of such a BETWEEN, and Firebird 2.5 none for a NOT BETWEEN with a parameter high bound (-804, data type unknown). Done inside `WrapParameters`, before parameter-dependence is decided, so the cast is sized per execution.
- `CreateConvertVisitor` (v25): `FirebirdSqlExpressionConvertVisitor`.

`Firebird3SqlOptimizer` (`Source/LinqToDB/Internal/DataProvider/Firebird/Firebird3SqlOptimizer.cs`):
- Delegates to `Firebird3SqlExpressionConvertVisitor`.

## Expression convert visitor hierarchy

```
SqlExpressionConvertVisitor
  +-- FirebirdSqlExpressionConvertVisitor   (v25)
        +-- Firebird3SqlExpressionConvertVisitor  (v3+)
```

`FirebirdSqlExpressionConvertVisitor` (`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlExpressionConvertVisitor.cs`):
- `LikeCharactersToEscape`: `_` and `%` only (standard).
- `LikeValueParameterSupport = false`.
- `ConcatRequiresExplicitStringCast = false` (`FirebirdSqlExpressionConvertVisitor.cs:17`) -- added in PR #5504; tells the base class not to inject explicit string casts on operands of `SqlConcatExpression` nodes before they are emitted via `ConcatStyle.Pipes`.
- Bitwise NOT -> `BIN_NOT(...)`.
- Bitwise ops (`&`, `|`, `^`) -> `Bin_And`, `Bin_Or`, `Bin_Xor` functions.
- `%` -> `Mod(...)`.
- String `+` binary expression -> `||` (via `ConvertSqlBinaryExpression`; predates `SqlConcatExpression`; the two paths coexist -- binary-expression rewriting handles legacy paths, `ConcatStyle` handles new `SqlConcatExpression` nodes).
- `ConvertSearchStringPredicate`: maps StartsWith -> `STARTING WITH`; Contains (case-insensitive) -> `CONTAINING`; EndsWith / Contains (case-sensitive) -> via LIKE with `CAST(... AS BLOB)` to force case-sensitivity.
- `ConvertConversion`: bool cast -> SearchCondition (`<> 0`); Guid->string -> delegates to `FirebirdMemberTranslator.TranslateGuidToString(cast.Expression, Factory)` (static shared helper; `FirebirdSqlExpressionConvertVisitor.cs:270`); string->Guid -> `CHAR_TO_UUID(...)`; Decimal normalization (`18, 10` defaults).
- `VisitExprPredicate`: non-boolean `SqlParameter` in predicate position -> `p = TRUE`.
- `ConvertSqlFunction`: `LENGTH` -> `CHAR_LENGTH`.
- `WrapColumnExpression`: wraps numeric value types (uint, long, ulong, float, double, decimal) in CAST when appearing in column position.
- Interval/date-arithmetic lowering [NEW] (date-difference regression fix / date-shift translation, #5987): `CanLowerIntervalDifference => true` and `CanLowerIntervalShift => true`.
  - `ElapsedTicks(SqlIntervalDifferenceExpression)`: `DateDiff(millisecond, start, end)` typed `decimal(18,1)` (Firebird answers with one decimal place -- a tenth of a ms, the 100 us resolution a `TIMESTAMP` stores), cast to `long` tenths, multiplied by `TicksPerMillisecond / 10` and cast back to `long`. The casts keep the product from overflowing a 64-bit decimal-with-scale before v4 and from becoming `INT128` on v4+.
  - `LowerTemporalArithmetic(SqlTemporalArithmeticExpression)`: `DateAdd(millisecond, rest, DateAdd(day, days, temporal))`. Split at the day because v2.5 takes a 32-bit amount (a ms count overflows after ~25 days). On v3+ the sub-day remainder is kept as `decimal(18,1)` ms; on v2.5 (`IntervalResolution == Millisecond`) it is an integer ms division. A `DateTime` operand is first cast to `TIMESTAMP` (type built from the CLR type with `DataType.DateTime`) so a `DATE`-mapped column keeps a time of day after the shift.
  - `IntervalResolution => SqlIntervalUnit.Millisecond` (v2.5 truncates `DATEDIFF` to whole ms, so sub-ms components are declined); overridden to `Tick` in `Firebird3SqlExpressionConvertVisitor`. Measured against engine 2.5.9 vs 3.0.10 (0.4 ms gap -> `0` vs `0.4`).

`Firebird3SqlExpressionConvertVisitor` (`Source/LinqToDB/Internal/DataProvider/Firebird/Firebird3SqlExpressionConvertVisitor.cs`):
- `GetCaseSensitiveParameter`: uses `EvaluateBoolExpression` (v3 has native BOOLEAN; v25 version uses char-based evaluation).
- `IntervalResolution => SqlIntervalUnit.Tick` [NEW] -- from v3 `DATEDIFF` carries the tenth of a millisecond, so the measurement is exact against the stored `TIMESTAMP` and no interval member needs declining.
- `ConvertCastToPredicate`: null `SqlValue` cast to predicate is left as-is (v3 BOOLEAN avoids the NOT EQUAL rewrite for null).

## Member translator hierarchy

```
ProviderMemberTranslatorDefault
  +-- FirebirdMemberTranslator    (v3, default; also base class for the v25/v4/v5 subclasses below)
        +-- Firebird25MemberTranslator (v25)  [NEW]
        +-- Firebird4MemberTranslator  (v4)  [PR #5467]
              +-- Firebird5MemberTranslator  (v5)
```

`FirebirdMemberTranslator` (`Source/LinqToDB/Internal/DataProvider/Firebird/Translation/FirebirdMemberTranslator.cs`):
- Date functions: `Extract(part from date)`, `DateAdd(part, n, date)`, `LOCALTIMESTAMP` for `Sql.GetDate()`. `Quarter` = `(Month - 1) / 3 + 1`. `DateAdd` increment is forced to non-query-parameter (`MarkAsNonQueryParameters`) because Firebird does not support dynamic increment in `DateAdd`.
- `TranslateNow`: returns `null` -- v25/v3 does not emit a server-side `NOW()` translation (`FirebirdMemberTranslator.cs:241-244`).
- `TranslateMakeDateTime`: builds a string concat via `LPad` then `CAST(... AS TIMESTAMP)`.
- `TranslateDateTimeTruncationToDate`: `CAST(... AS DATE)` with `forceCast: true` (`FirebirdMemberTranslator.cs:232-239`).
- String JOIN -> `LIST(value, separator)` aggregate function.
- `Guid.NewGuid()` -> `Gen_Uuid()`.
- `Guid.ToString()` -> delegates to `TranslateGuidToString` static method (see below).
- `TranslateGuidToString` (public static, `FirebirdMemberTranslator.cs:391-402`): shared by `GuidMemberTranslator.TranslateGuildToString` and `FirebirdSqlExpressionConvertVisitor.ConvertConversion`. Emits `CAST(lower(UUID_TO_CHAR({0})) AS VARCHAR(36))`. Inner `UUID_TO_CHAR` is typed as `CHAR(36)` so the optimizer does not elide the outer CAST to `VARCHAR(36)`. Without explicit CHAR typing the optimizer treats the CAST as a no-op. (Prior duplication between `GuidMemberTranslator` and `ConvertConversion` resolved by this extraction.)

### FirebirdStringMemberTranslator (nested in FirebirdMemberTranslator)

`FirebirdStringMemberTranslator : StringMemberTranslatorBase` (`FirebirdMemberTranslator.cs:247`):

- `TranslateTrimStart` (PR #5515, `FirebirdMemberTranslator.cs:256-265`): returns `null` when `trimChars != null` (Firebird `TRIM(LEADING <chars> FROM <value>)` treats `<chars>` as a literal substring, not a character set -- semantics differ from .NET; fall back to client-side eval). When `trimChars == null`: emits `TRIM(LEADING FROM {0})`.
- `TranslateTrimEnd` (PR #5515, `FirebirdMemberTranslator.cs:267-276`): same pattern -- `null` when chars supplied; emits `TRIM(TRAILING FROM {0})` otherwise.
- `TranslateStringJoin` (PR #5504, `FirebirdMemberTranslator.cs:278-357`): accepts `withoutSeparator` parameter.
  - `withoutSeparator = true`: calls `ConfigureConcat` (simple value concatenation, no separator); the aggregate value is at sequence index 0.
  - `withoutSeparator = false`: separator at sequence index 1; uses `ConfigureConcatWsEmulation` with a `SUBSTRING(valuesExpr FROM LENGTH(separator) + 1)` post-process to strip the leading separator from the `LIST()` result.
  - Core aggregate: `LIST([value], [separator])` with `isAggregate: true`; `IsDistinctSupported` and `IsWithinGroupSupported` are virtual booleans (both `false` in base; `IsDistinctSupported` = `true` in `Firebird5MemberTranslator`).

`Firebird4MemberTranslator` (`Source/LinqToDB/Internal/DataProvider/Firebird/Translation/Firebird4MemberTranslator.cs`) -- **added in PR #5467**:
- Extends `FirebirdMemberTranslator`; introduces `Firebird4DateFunctionsTranslator : FirebirdDateFunctionsTranslator`.
- `TranslateServerNow` -> `CURRENT_TIMESTAMP` (typed as `DateTime`).
- `TranslateUtcNow` -> `CURRENT_TIMESTAMP AT TIME ZONE 'UTC'` (typed as `DateTime`).
- `TranslateZonedUtcNow` -> `CURRENT_TIMESTAMP AT TIME ZONE 'UTC'` (typed as `DateTimeOffset`/`dbDataType` passed in). FB4+ supports `TIMESTAMP WITH TIME ZONE`, enabling these translations that are `null` (unsupported) in v25/v3.
- DateTimeOffset frame (`Firebird4MemberTranslator.cs:44-82`), using the `DateFunctionsTranslatorBase` reading-frame hooks (`DateFunctionsTranslatorBase.cs:2960`, `:2973`, `:2910`, `:2932`):
  - `RoundTripsInUtc => true` (:47): a stored `TIMESTAMP WITH TIME ZONE` keeps its zone but the reader hands every value back at `+00:00`.
  - `ToDateTimeOffsetFrame` (:53): wraps the value as `({0} AT TIME ZONE 'UTC')` -- still zoned, so `EXTRACT` / `DATEADD` read and shift in UTC whatever the session zone.
  - `TranslateDateTimeOffsetTruncationToDate` (:64): `CAST(SUBSTRING(CAST({0} AS VARCHAR(60)) FROM 1 FOR 10) AS DATE)` typed `DataType.Date` -- taken from text because a cast of a zoned value to DATE converts to the session zone first.
  - `TranslateDateTimeOffsetTruncationToTime` (:77): `CAST(SUBSTRING(CAST({0} AS VARCHAR(60)) FROM 12 FOR 13) AS TIME)` typed `DataType.Time`, same reason.
  - v25/v3 `FirebirdDateFunctionsTranslator` no longer overrides `TranslateDateTimeOffsetDatePart`; the base `DateFunctionsTranslatorBase.TranslateDateTimeOffsetDatePart` (`:2871-2874`) now delegates to `TranslateDateTimeDatePart`, which is exactly what the removed override did, so behaviour there is unchanged.

`Firebird5MemberTranslator` (`Source/LinqToDB/Internal/DataProvider/Firebird/Translation/Firebird5MemberTranslator.cs`):
- Now extends `Firebird4MemberTranslator` (previously extended `FirebirdMemberTranslator` directly).
- `Firebird5DateFunctionsTranslator` now extends `Firebird4DateFunctionsTranslator` -- inherits the v4 now-translations while adding v5 native `QUARTER`.
- `Quarter` date part -> native `Extract(quarter from ...)` (v5 added this; v25-v4 emulate it arithmetically).
- `LIST DISTINCT` aggregate: `IsDistinctSupported = true` (v5 only).

### Now-translation matrix by version

| Version | `DateTime.Now` / `ServerNow` | `DateTime.UtcNow` | `DateTimeOffset.UtcNow` (`ZonedUtcNow`) |
|---|---|---|---|
| v25, v3 | `null` (not translated) | `null` | `null` |
| v4 | `CURRENT_TIMESTAMP` | `CURRENT_TIMESTAMP AT TIME ZONE 'UTC'` | `CURRENT_TIMESTAMP AT TIME ZONE 'UTC'` |
| v5 | `CURRENT_TIMESTAMP` (inherited) | `CURRENT_TIMESTAMP AT TIME ZONE 'UTC'` (inherited) | `CURRENT_TIMESTAMP AT TIME ZONE 'UTC'` (inherited) |

### Window function member-translator hierarchy [NEW]

Independent of `SqlProviderFlags.IsWindowFunctionsSupported` (the all-or-nothing flag, still `v3+`), each per-version `*MemberTranslator` now overrides `CreateWindowFunctionsMemberTranslator()`, returning a nested `WindowFunctionsMemberTranslator` subclass with per-function capability booleans:

```
WindowFunctionsMemberTranslator (INTERNAL-API/Translation, base)
  +-- Firebird25WindowFunctionsMemberTranslator  (v25; nested in FirebirdMemberTranslator.cs)
  +-- FirebirdWindowFunctionsMemberTranslator     (v3, default; nested in FirebirdMemberTranslator.cs)
        +-- Firebird4WindowFunctionsMemberTranslator  (v4; nested in Firebird4MemberTranslator.cs)
              +-- Firebird5WindowFunctionsMemberTranslator (v5; nested in Firebird5MemberTranslator.cs, no new overrides)
```

- `Firebird25WindowFunctionsMemberTranslator` (`FirebirdMemberTranslator.cs:412-415`): `IsWindowFunctionsSupported => false` -- matches the v25 `SqlProviderFlags` gate; wired via `Firebird25MemberTranslator.CreateWindowFunctionsMemberTranslator` (`Firebird25MemberTranslator.cs:8-11`).
- `FirebirdWindowFunctionsMemberTranslator` (`FirebirdMemberTranslator.cs:417-432`, wired at `FirebirdMemberTranslator.cs:434-437`): v3 baseline -- `IsNthValueSupported`/`IsNthValueFromSupported` = true (`NTH_VALUE` / `NTH_VALUE FROM FIRST/LAST`, Firebird 3+); `IsPercentRankSupported`, `IsCumeDistSupported`, `IsNTileSupported`, `IsFrameRowsSupported`, `IsFrameRangeSupported`, `IsFrameGroupsSupported`, `IsFrameExclusionSupported`, `IsPercentileContSupported`, `IsPercentileDiscSupported` all false. IGNORE/RESPECT NULLS unsupported (Firebird rejects the `IGNORE` token) -- not overridden anywhere in this hierarchy, so it stays off at every version.
- `Firebird4WindowFunctionsMemberTranslator` (`Firebird4MemberTranslator.cs:88-96`, wired at `:16-19`): adds `IsFrameRowsSupported`, `IsFrameRangeSupported`, `IsPercentRankSupported`, `IsCumeDistSupported`, `IsNTileSupported` = true. `IsFrameGroupsSupported`, `IsFrameExclusionSupported`, `IsPercentileContSupported`, `IsPercentileDiscSupported` remain false (not overridden).
- `Firebird5WindowFunctionsMemberTranslator` (`Firebird5MemberTranslator.cs:89-92`, wired at `:94-97`): no new overrides -- inherits v4's set in full.

Same finer-grained-capability direction as the cross-provider gap noted for statistical window functions (HANA/Informix/SqlServer asymmetry); here expressed as translator-class overrides rather than new `SqlProviderFlags` fields.

## Mapping schema hierarchy

```
LockedMappingSchema("Firebird") -- FirebirdMappingSchema (base, shared)
  Firebird25MappingSchema  (+ FirebirdAdapterMappingSchema)
  Firebird3MappingSchema   (+ FirebirdAdapterMappingSchema)
  Firebird4MappingSchema   (+ FirebirdAdapterMappingSchema)
  Firebird5MappingSchema   (+ FirebirdAdapterMappingSchema)
```

`FirebirdMappingSchema` (`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdMappingSchema.cs`):
- `ColumnNameComparer = StringComparer.OrdinalIgnoreCase` (Firebird identifiers are case-insensitive by default).
- `string` -> `NVarChar(255)` default.
- `decimal` -> `Decimal(18, 10)`.
- `ulong` -> `Decimal(20, 0)`.
- Non-ASCII / special-char strings encoded as `_utf8 x'...'` hex literals when `IsLiteralEncodingSupported = true` (`FirebirdMappingSchema.cs:151-167`).
- Char literal escaping [FIXED, #6113]: `ConvertCharToSql` emits a single-quote char as `''` (previously it appended a lone `'`, an invalid literal) on the non-encoded path.
- Floating-point special values (NaN, +/-Infinity): encoded as `LOG(...)` expressions (Firebird lacks literal infinity support; `FirebirdMappingSchema.cs:55-83`). Infinity checks go through `FloatingPointHelper.IsNegativeInfinity` / `IsPositiveInfinity` instead of `float`/`double` static members (no change in emitted SQL).
- Guid stored as `CHAR(16) CHARACTER SET OCTETS` (binary); byte-order reversal applied on little-endian platforms (`FirebirdMappingSchema.cs:102-141`).
- `BigInteger` -> `INT128`.
- `bool` -> `BOOLEAN` (v3+); v25 uses `CHAR(1)` with `'1'`/`'0'` representation via `Firebird25MappingSchemaBase`.

`FirebirdProviderAdapter.MappingSchema` (`FirebirdAdapterMappingSchema`) registers FB4+ types: `FbDecFloat` -> `DataType.DecFloat`; `FbZonedDateTime` -> `DataType.DateTimeOffset`; `FbZonedTime` -> `DataType.TimeTZ` -- conditionally, when the loaded assembly version supports these types (FB client 7.10.0+).

## Provider adapter

`FirebirdProviderAdapter` (`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdProviderAdapter.cs`):
- Single assembly: `FirebirdSql.Data.FirebirdClient`.
- Types loaded: `FbConnection`, `FbDataReader`, `FbParameter`, `FbCommand`, `FbTransaction`, `FbDbType`.
- Optionally loaded (FB client 7.10.0+): `FbDecFloat`, `FbZonedDateTime`, `FbZonedTime` from `FirebirdSql.Data.Types` namespace.
- `FbDbType` enum covers standard types + v4 additions: `TimeStampTZ(17)`, `TimeStampTZEx(18)`, `TimeTZ(19)`, `TimeTZEx(20)`, `Dec16(21)`, `Dec34(22)`, `Int128(23)`.
- `IsDateOnlySupported`: true when assembly version >= 9.0.0.
- `SetDbType` / `GetDbType`: via `TypeMapper` accessor on `FbParameter.FbDbType`.
- `ClearAllPools`: invokes `FbConnection.ClearAllPools()` via `TypeMapper`.
- `ClearPool` (`Action<DbConnection>`) and `ClearPoolByConnectionString` (`Action<string>`) [NEW]: map `FbConnection.ClearPool(FbConnection)` / `FbConnection.ClearPool(string)` via `TypeMapper`; surfaced publicly as the `FirebirdTools.ClearPool` overloads.
- Wrapper stubs (`FbDecFloat`, `FbZonedDateTime`, `FbZonedTime`) now use `;` class bodies (cosmetic).
- Singleton: `FirebirdProviderAdapter.Instance` (lazy, thread-safe).

## Provider detection

`FirebirdProviderDetector` (`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdProviderDetector.cs`):
- Extends `ProviderDetectorBase<Provider, FirebirdVersion>` with `defaultVersion = FirebirdVersion.v25`.
- `DetectProvider`: matches `ProviderName.Firebird25/3/4/5` directly; falls through to configuration-string heuristics (`"2.5"`, `"25"`, `"5"`, `"4"`, `"3"` substrings); if `AutoDetectProvider`, calls `DetectServerVersion`.
- `DetectServerVersion` (`FirebirdProviderDetector.cs:82-101`): runs `SELECT rdb$get_context('SYSTEM', 'ENGINE_VERSION') from rdb$database` (requires FB 2.1+); parses `major` version: `< 3` -> v25, `< 4` -> v3, `< 5` -> v4, else -> v5.
- Four static lazy providers (one per version) -- singletons.

## SetParameterType

`FirebirdDataProvider.SetParameterType` (`FirebirdDataProvider.cs:162-191`):
- `DateTimeOffset` -> `FbDbType.TimeStampTZ` (via provider parameter if accessible).
- Type promotions: `SByte` -> Int16, `UInt16` -> Int32, `UInt32` -> Int64, `UInt64` -> Decimal, `VarNumeric` -> Decimal, `DateTime2` -> DateTime.
- `SetParameter`: converts `DateOnly` to `DateTime` when `!Adapter.IsDateOnlySupported` (client < 9.0.0).

## Bulk copy

`FirebirdBulkCopy` (`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdBulkCopy.cs`):
- No native bulk-copy protocol. Only `MultipleRows` strategy (multi-row INSERT ... SELECT ... FROM rdb$database UNION ALL).
- `MaxSqlLength`: v25 -> 65535 bytes; v3+ -> 10 MB.
- `MaxParameters`: 32767 (DSQL compiler limit: 65536/2 - 1).
- `MaxMultipleRows`: v25 -> 127; v3+ -> 254 (Firebird "Too many Contexts" limit; v25 requires half).
- `CastFirstRowLiteralOnUnionAll`, `CastFirstRowParametersOnUnionAll`, `CastAllRowsParametersOnUnionAll`: all true.
- `CastLiteral`: casts VarChar/NVarChar literals to avoid CHAR padding on UNION ALL.
- `KeepIdentity = true` throws: Firebird has no built-in identity management; identity is trigger + generator based and triggers must be disabled manually.
- Uses `MultipleRowsCopy2` (base class helper) with fake FROM `rdb$database`.

## Schema provider

`FirebirdSchemaProvider` (`Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSchemaProvider.cs`):
- Extends `SchemaProviderBase`.
- Tables, primary keys, columns, foreign keys via ADO.NET `DbConnection.GetSchema("Tables"/"PrimaryKeys"/"Columns"/"ForeignKeyColumns")`.
- `GetDatabaseName`: strips path and extension from the connection's database string (Firebird uses file paths as database names).
- `IsDefaultSchema`: schema name `"SYSDBA"` is the default.
- `GetProcedures` / `GetProcedureParameters`: queries `RDB$PROCEDURES`, `RDB$FUNCTIONS`, `RDB$PROCEDURE_PARAMETERS`, `RDB$FUNCTION_ARGUMENTS`, `RDB$FIELDS` directly via SQL. Two variants per method -- one for v3+ (includes `RDB$PACKAGE_NAME`, functions with packages, private-flag filter) and one for v25.
- Procedure types: `'P'` = stored procedure, `'TF'` = table function (selectable), `'F'` = function.
- `CreateTypeName` (`FirebirdSchemaProvider.cs:327-355`): translates raw Firebird type codes (integer, sub-type, scale triple) to string type names -- covers BLOB, DECIMAL/NUMERIC, TIMESTAMP WITH TIME ZONE, DECFLOAT, INT128.
- `GetDataTypes`: supplements ADO.NET `GetSchema("DataTypes")` with manually added rows for `boolean`, `int128`, `decfloat`, `timestamp with time zone`, `time with time zone` because the FB client's metadata XML doesn't include them.
- `GetProcedureSchema` catches `"SQL error code = -84"` (non-value procedures) and `"is not selectable"` errors -- returns null to skip schema read.
- `LoadProcedureTableSchema`: removes output parameters that duplicate result columns in FOR SELECT procedures.
- `BuildTableFunctionLoadTableSchemaCommand`: wraps as `SELECT * FROM proc(NULL, NULL, ...)` for table functions.

## Known issues / debt

1. `FirebirdSqlOptimizer.cs:8-9` -- TODO: implement recursive CTE outer-join optimization. Firebird disallows a recursive CTE reference in an outer join (`A recursive reference cannot participate in an outer join`); the optimizer falls back to CROSS JOIN which fails for some test cases (the in-code comment now names `CteTests.RecursiveCteLiteralTypedByAnchorColumnAllProviders`, formerly `Issue3360_TypeByOtherQuery_AllProviders`).
2. ~~`FirebirdSqlExpressionConvertVisitor.cs` -- code duplication: `GuidMemberTranslator.TranslateGuildToString` logic duplicated in `ConvertConversion`.~~ **RESOLVED** -- `ConvertConversion` now calls `FirebirdMemberTranslator.TranslateGuidToString` (public static helper); duplication eliminated.
3. ~~`FirebirdSqlBuilder.cs` -- TODO: "We should avoid such tricks, proper TypeMapping required" in `BuildParameter` where `DataType.Undefined` is resolved via `MappingSchema.GetDataType`.~~ **RESOLVED** -- the `BuildParameter` override was replaced by `GetParameterCastType` => `GetValueBasedParameterCastType(parameter)` (shared base helper); the in-class trick no longer exists in `FirebirdSqlBuilder`.
4. ~~`FirebirdSqlBuilder.cs` -- TODO: "temporary guard against cast to unknown type (Variant)" in `BuildParameter`.~~ **RESOLVED** -- removed together with the `BuildParameter` override (see #3); any equivalent guard now lives in the shared base helper.
5. `FirebirdBulkCopy.cs:55` -- `KeepIdentity = true` always throws; there is no workaround short of manually disabling triggers, which the error message instructs the user to do.
6. `FirebirdSchemaProvider.cs:423` -- comment notes the FB ADO.NET client's `FbMetaData.xml` doesn't register FB4+ types in `GetSchema("DataTypes")`, requiring manual addition.
7. `FirebirdSqlBuilder.cs:607-608` -- v25 `NullCharSize = 1` workaround for bad row-size calculation (64KB row limit); this virtual field is a latent complexity point.
8. `FirebirdMemberTranslator.cs:256-276` -- `TranslateTrimStart` / `TranslateTrimEnd` fall back to `null` (client-side eval) when trim characters are supplied. Firebird's `TRIM(LEADING/TRAILING <chars> FROM <value>)` matches `<chars>` as a literal substring, not a character set -- irreconcilable with .NET semantics. No server-side workaround available.
9. `FirebirdDataProvider.cs:59-65` [NEW] -- v2.5 has no predicate-bearing `MERGE`/`UPDATE ... WHERE` form; `IsInsertOrUpdateWithPredicateSupported`/`IsUpsertMergeWithPredicateSupported` are `false` on v2.5 by design (not a bug), forcing predicate-bearing Upsert configurations through either the 3-query alt-path or an explicit `Error_Upsert_MergeWithPredicate_NotSupported` error -- permanent v2.5 limitation, not expected to be lifted.
10. [NEW] Pre-v5 `RETURNING` is a singleton, so `IsUpdateOutputRowsSupported` is `false` below v5: UPDATE ... OUTPUT cannot report how many rows matched (zero-row vs one-row update indistinguishable). Engine limitation.
11. [NEW] v2.5 `DATEDIFF` truncates to whole milliseconds (`IntervalResolution = Millisecond`); sub-millisecond interval components are declined on v2.5 only. v3+ is exact to 100 us.

## Files (Tier 1 / Tier 2)

### Tier 1 (11 files, all visited)

| File | Role |
|---|---|
| `Internal/DataProvider/Firebird/FirebirdDataProvider.cs` | Abstract base + 4 concrete version providers; `SqlProviderFlags` (incl. `IsInsertOrUpdateWithPredicateSupported`/`IsUpsertMergeWithPredicateSupported`, and new `IsUpdateOutputRowsSupported` = v5+), BulkCopy dispatch, parameter type mapping, 4-way `CreateMemberTranslator` dispatch |
| `Internal/DataProvider/Firebird/FirebirdSqlBuilder.cs` | v25 SQL builder base; pagination, DDL, identifier quoting, type mapping, CAST wrapping (now via `GetParameterCastType` => `GetValueBasedParameterCastType`); `ConcatStyle=Pipes` (PR #5504) |
| `Internal/DataProvider/Firebird/FirebirdSqlOptimizer.cs` | Statement rewriter; WrapParameters (+ BETWEEN value `EnsureParameterCast` pass); DELETE/UPDATE alternative form; in-code comments reference regression tests by descriptive name (comment-only change) |
| `DataProvider/Firebird/FirebirdTools.cs` | Public registration / factory entry point; XML-documented; new scoped `ClearPool(DbConnection)` / `ClearPool(string)` |
| `DataProvider/Firebird/FirebirdVersion.cs` | Version enum (AutoDetect, v25, v3, v4, v5) |
| `DataProvider/Firebird/FirebirdOptions.cs` | Provider options record (BulkCopyType, IdentifierQuoteMode, IsLiteralEncodingSupported) |
| `DataProvider/Firebird/FirebirdIdentifierQuoteMode.cs` | None/Quote/Auto enum |
| `Internal/DataProvider/Firebird/FirebirdProviderAdapter.cs` | ADO.NET dynamic adapter; FbDbType enum; optional FB4+ type support; `ClearPool` / `ClearPoolByConnectionString` actions |
| `Internal/DataProvider/Firebird/FirebirdProviderDetector.cs` | Auto-detection via `rdb$get_context`; name-based heuristics |
| `Internal/DataProvider/Firebird/FirebirdMappingSchema.cs` | Per-version mapping schemas; literal encoding; float special values; Guid binary format |
| `Internal/DataProvider/Firebird/FirebirdBulkCopy.cs` | Multi-row INSERT bulk copy; v25/v3+ size limits |

### Tier 2 (14 files, all visited; 2 new files added across earlier runs and this one)

| File | Role |
|---|---|
| `Internal/DataProvider/Firebird/Firebird3SqlBuilder.cs` | OFFSET/FETCH pagination; suppresses FIRST/SKIP |
| `Internal/DataProvider/Firebird/Firebird4SqlBuilder.cs` | LATERAL/APPLY joins; BINARY/VARBINARY/GUID type overrides |
| `Internal/DataProvider/Firebird/Firebird3SqlOptimizer.cs` | Delegates to `Firebird3SqlExpressionConvertVisitor` |
| `Internal/DataProvider/Firebird/FirebirdSqlBuilder.Merge.cs` | MERGE source type inference; VALUES not supported; FB5 `NOT MATCHED BY SOURCE` ops |
| `Internal/DataProvider/Firebird/FirebirdDmlService.cs` | [NEW] `DmlServiceBase` subclass: truncate + `SET GENERATOR` two-step scenario, identity insert via OUT parameter `IDENTITY_PARAMETER` |
| `Internal/DataProvider/Firebird/FirebirdSqlExpressionConvertVisitor.cs` | Bitwise ops, string ops, CONTAINING/STARTING WITH, Guid conversions delegated to `FirebirdMemberTranslator.TranslateGuidToString`, CAST normalization; `ConcatRequiresExplicitStringCast=false` (PR #5504); interval difference/shift lowering via `DateDiff`/`DateAdd` (`ElapsedTicks`, `LowerTemporalArithmetic`, `IntervalResolution=Millisecond`) |
| `Internal/DataProvider/Firebird/Firebird3SqlExpressionConvertVisitor.cs` | v3 BOOLEAN-aware bool predicate handling; `IntervalResolution=Tick` |
| `Internal/DataProvider/Firebird/Translation/FirebirdMemberTranslator.cs` | Date/string/Guid member translations; `LIST` aggregate; `Gen_Uuid`; `DateAdd` non-parameter constraint; `TranslateNow` returns null; `TrimStart`/`TrimEnd` (PR #5515); `TranslateStringJoin` withoutSeparator (PR #5504); `TranslateGuidToString` public static (Guid->string deduplication); nested `FirebirdWindowFunctionsMemberTranslator` / `Firebird25WindowFunctionsMemberTranslator` window-capability classes |
| `Internal/DataProvider/Firebird/Translation/Firebird25MemberTranslator.cs` | v25 member translator; overrides `CreateWindowFunctionsMemberTranslator` -> `Firebird25WindowFunctionsMemberTranslator` (disables window functions, matching the v25 `SqlProviderFlags`) |
| `Internal/DataProvider/Firebird/Translation/Firebird4MemberTranslator.cs` | v4 Now/UtcNow/ZonedUtcNow translations via `CURRENT_TIMESTAMP AT TIME ZONE` UTC [added PR #5467]; DateTimeOffset UTC frame (`RoundTripsInUtc`, `ToDateTimeOffsetFrame`, text-based date/time truncation); nested `Firebird4WindowFunctionsMemberTranslator` adds FrameRows/FrameRange/PercentRank/CumeDist/NTile |
| `Internal/DataProvider/Firebird/Translation/Firebird5MemberTranslator.cs` | Native `QUARTER` extract; `LIST DISTINCT` support; extends `Firebird4MemberTranslator`; nested `Firebird5WindowFunctionsMemberTranslator` inherits v4 window set unchanged |
| `Internal/DataProvider/Firebird/FirebirdSchemaProvider.cs` | Schema via ADO.NET GetSchema + direct RDB$ queries; `CreateTypeName` type-code mapping |
| `DataProvider/Firebird/FirebirdExtensions.cs` | `UuidToChar` SQL extension method |
| `DataProvider/Firebird/FirebirdFactory.cs` | Config-based factory (reads `version` attribute) |
| `DataProvider/Firebird/IFirebirdExtensions.cs` | Marker interface for Firebird SQL extensions (semicolon-bodied empty interface declaration) |

## Inbound / outbound dependencies

**Inbound:**
- `DATA` / `CORE` -- calls `FirebirdTools.CreateDataConnection`, `FirebirdTools.GetDataProvider`.
- `INTERNAL-API` -- `DynamicDataProviderBase<FirebirdProviderAdapter>` base class; `ProviderDetectorBase`; `BasicBulkCopy`; `SchemaProviderBase`; `MemberTranslatorBase`; `TypeMapper`.
- `MAPPING` -- `LockedMappingSchema`; `MappingSchema`.

**Outbound:**
- `SQL-PROVIDER` -- extends `BasicSqlBuilder<FirebirdOptions>`, `BasicSqlOptimizer`, `SqlExpressionConvertVisitor` (overrides its interval-lowering hooks: `CanLowerIntervalDifference`, `CanLowerIntervalShift`, `ElapsedTicks`, `LowerTemporalArithmetic`, `IntervalResolution`; builder hook `GetParameterCastType` / `GetValueBasedParameterCastType`).
- `SQL-AST` -- `SqlStatement`, `SelectQuery`, `SqlMergeOperationClause`, `SqlValuesTable`, `SqlConcatExpression` (PR #5504: new AST node consumed via `ConcatStyle`), `SqlIntervalDifferenceExpression`, `SqlTemporalArithmeticExpression`, `SqlIntervalUnit` (read-only consumption).
- `INTERNAL-API` (`Translation`) -- `ProviderMemberTranslatorDefault`, `DateFunctionsTranslatorBase`, `StringMemberTranslatorBase`, `GuidMemberTranslatorBase`, `SqlTypesTranslationDefault`, `WindowFunctionsMemberTranslator`.

## See also

- [BasicSqlBuilder, BasicSqlOptimizer](../../architecture/sql-provider.md) -- base SQL emission and optimization.
- [DataProviderBase, DynamicDataProviderBase](../INTERNAL-API/INDEX.md) -- provider base classes, TypeMapper, ProviderDetectorBase.
- [MappingSchema, LockedMappingSchema](../MAPPING/INDEX.md) -- mapping schema hierarchy.
- [PROV-POSTGRES INDEX](../PROV-POSTGRES/INDEX.md) -- comparable `IdentifierQuoteMode` enum pattern.
- [PROV-ORACLE INDEX](../PROV-ORACLE/INDEX.md) -- comparable generator-based identity, DDL-inside-PL/SQL-block pattern.

<details><summary>Coverage</summary>

- Tier 1 (visited / total): 11 / 11
- Tier 2 (visited / total): 14 / 14 (100%)
- Tier 3 (skipped, logged): 0

Read (prior run -- build):
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdDataProvider.cs` -- CreateMemberTranslator three-way dispatch added
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdMappingSchema.cs` -- no structural delta
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/Firebird4MemberTranslator.cs` (NEW) -- AT TIME ZONE 'UTC' overrides
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/Firebird5MemberTranslator.cs` -- now inherits Firebird4MemberTranslator
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/FirebirdMemberTranslator.cs` -- TranslateNow returns null; TranslateDateTimeTruncationToDate uses forceCast=true

Read (this run -- delta):
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlBuilder.cs` -- `ConcatStyle => ConcatBuildStyle.Pipes` added (PR #5504); no other structural changes
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlExpressionConvertVisitor.cs` -- `ConcatRequiresExplicitStringCast = false` added (PR #5504); no other structural changes
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/FirebirdMemberTranslator.cs` -- `TranslateTrimStart`/`TranslateTrimEnd` added to `FirebirdStringMemberTranslator` (PR #5515; null when trimChars supplied, `TRIM(LEADING/TRAILING FROM {0})` otherwise); `TranslateStringJoin` extended with `withoutSeparator` parameter (PR #5504; `ConfigureConcat` path for no-separator, `SUBSTRING` post-process for separator emulation); `GuidMemberTranslator.TranslateGuildToString` now explicitly types inner `UUID_TO_CHAR` as `CHAR(36)` to prevent optimizer elision of the outer `CAST` to `VARCHAR(36)`

Read (this run -- delta):
- `Source/LinqToDB/DataProvider/Firebird/FirebirdOptions.cs` -- no structural change; `BulkCopyType`, `IdentifierQuoteMode`, `IsLiteralEncodingSupported` fields unchanged
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdDataProvider.cs` -- no structural change; dispatcher methods and SqlProviderFlags unchanged from prior index
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlExpressionConvertVisitor.cs` -- `ConvertConversion` Guid->string path now calls `FirebirdMemberTranslator.TranslateGuidToString` static method (was inline duplication); resolves prior Known issue #2
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/FirebirdMemberTranslator.cs` -- `TranslateGuidToString` promoted to `public static` method with XML doc; `GuidMemberTranslator.TranslateGuildToString` delegates to it; prior Guid->string duplication eliminated

Read (this run -- delta):
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdDataProvider.cs` -- added `IsInsertOrUpdateWithPredicateSupported`/`IsUpsertMergeWithPredicateSupported` flags (`Version > v25`) with v2.5 MERGE-predicate-limitation rationale (`:59-65`); `CreateMemberTranslator` gained a fourth case (`v25 -> Firebird25MemberTranslator`, `:105-114`)
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/Firebird25MemberTranslator.cs` (NEW) -- v25 member translator; overrides `CreateWindowFunctionsMemberTranslator` -> `Firebird25WindowFunctionsMemberTranslator` (all window functions off)
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/Firebird4MemberTranslator.cs` -- added nested `Firebird4WindowFunctionsMemberTranslator` (FrameRows/FrameRange/PercentRank/CumeDist/NTile = true) and wired it via `CreateWindowFunctionsMemberTranslator`
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/Firebird5MemberTranslator.cs` -- added nested `Firebird5WindowFunctionsMemberTranslator` (no new overrides, inherits v4) and wired it via `CreateWindowFunctionsMemberTranslator`
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/FirebirdMemberTranslator.cs` -- added nested `FirebirdWindowFunctionsMemberTranslator` (v3 baseline: NthValue/NthValueFrom only) and `Firebird25WindowFunctionsMemberTranslator` (all off), wired the former via `CreateWindowFunctionsMemberTranslator`; trivial `TranslateNewGuidMethod` local-variable inlining (no behavior change)

Read (this run -- delta, 05150894e):
- `Source/LinqToDB/DataProvider/Firebird/FirebirdTools.cs` -- XML docs on all public members; new `ClearPool(DbConnection)` / `ClearPool(string)` scoped pool eviction (BOM removed)
- `Source/LinqToDB/Internal/DataProvider/Firebird/Firebird3SqlExpressionConvertVisitor.cs` -- `IntervalResolution => SqlIntervalUnit.Tick` (v3+ fractional `DATEDIFF`)
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdDataProvider.cs` -- `SqlProviderFlags.IsUpdateOutputRowsSupported = Version >= v5` (pre-v5 RETURNING is a singleton)
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdProviderAdapter.cs` -- `ClearPool` / `ClearPoolByConnectionString` actions + `FbConnection.ClearPool` wrapper stubs; wrapper classes reduced to `;` bodies
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlBuilder.cs` -- `BuildParameter` override replaced by `GetParameterCastType` => `GetValueBasedParameterCastType`; resolves prior Known issues #3 and #4
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlExpressionConvertVisitor.cs` -- interval lowering: `CanLowerIntervalDifference`, `CanLowerIntervalShift`, `ElapsedTicks`, `LowerTemporalArithmetic`, `IntervalResolution => Millisecond` (v2.5 default)

Read (this run -- delta, 89b5ce162):
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdMappingSchema.cs` -- float/double infinity detection switched from `float.IsNegativeInfinity`/`IsPositiveInfinity` (and `double` equivalents) to `FloatingPointHelper.IsNegativeInfinity`/`IsPositiveInfinity`, NaN path and emitted `LOG(...)` SQL unchanged

Read (this run -- delta, f90c5bcfb):
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdDataProvider.cs` -- `CreateDmlService` override returning `FirebirdDmlService`, flags and dispatch otherwise unchanged
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdDmlService.cs` (NEW) -- truncate + identity-reset two-step scenario (`SET GENERATOR GIDENTITY_<table> TO 0`), identity insert through the `IDENTITY_PARAMETER` OUT parameter
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdMappingSchema.cs` -- `ConvertCharToSql` now doubles a `'` char literal (`''`)
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlBuilder.Merge.cs` -- `ConvertElement(...)` wrapper dropped in `IsSqlValuesTableValueTypeRequired`
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlBuilder.cs` -- `GetPrecedence` override (concat binds tighter than unary minus), UPDATE/DELETE skip/take from `Select.TakeValue`/`SkipValue`, `CommandCount`/`BuildCommand` removed (moved to DML service), `RenderContext` instead of `OptimizationContext`, `Precedence.Primary` for the uncast operand in `BuildTypedExpression`

Read (this run -- citation repair):
- Citation repair (2026-11-11): re-checked every `Source/...` path:line citation in the body and the prior Coverage bullets against the working tree at f90c5bcfb. Re-anchored after line drift in `FirebirdSqlBuilder.cs` (`CteFirst => false` at :24, identifier upper-casing at :318-321 and :455-458 replacing the stale :359-362, `IsValidIdentifier` :215-226, select/pagination :46-105, identity :116-134, `BuildDataTypeFromDataType` :136-205, DDL :279-575, `BuildObjectName` :351-367, `NullCharSize` :607-608, which replaces the stale :658-662), `FirebirdDataProvider.cs` (:20-23, :33-67, :59-65, :105-114, :123-138, :162-191), `FirebirdSqlOptimizer.cs` (:81-109), `FirebirdSqlExpressionConvertVisitor.cs` (:17, :270), `FirebirdMemberTranslator.cs` (:237-244, :272-281, :283-362), `FirebirdMappingSchema.cs` (:55-83, :102-141, :151-167), `FirebirdProviderDetector.cs` (:82-101), `FirebirdSchemaProvider.cs` (:327-355, :423). Struck-through resolved items 2-4 lost their line numbers because the code no longer exists. Unchanged and re-verified: `FirebirdSqlBuilder.cs:26`, `FirebirdSqlOptimizer.cs:8-9`, `FirebirdBulkCopy.cs:55`, `FirebirdMemberTranslator.cs:246-249`/`:252`/`:261-270`/`:396-407`/`:417-442`, `Firebird25MemberTranslator.cs:8-11`, `Firebird4MemberTranslator.cs:16-19`/`:44-52`, `Firebird5MemberTranslator.cs:89-97`. No behavioural claim changed.

Read (this run -- delta, 50e1a763f):
- `Source/LinqToDB/DataProvider/Firebird/IFirebirdExtensions.cs` -- empty marker interface rewritten from `{ }` body to a semicolon-bodied declaration (`public interface IFirebirdExtensions;`); no API change
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlOptimizer.cs` -- comment-only: two in-code test references renamed (`Issue3360_TypeByOtherQuery_AllProviders` -> `CteTests.RecursiveCteLiteralTypedByAnchorColumnAllProviders` in the recursive-CTE outer-join TODO; `Issue4963` -> `ParameterTests.UpdateByteColumnWithNegativeVariableOffset` in the `WrapParameters` binary-expression note); no behavior change, line numbers unchanged

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Source/LinqToDB/Internal/DataProvider/Firebird/FirebirdSqlOptimizer.cs` (M) -- `WrapParameters` gained a BETWEEN pass casting a parameter value whose low bound (or, for NOT BETWEEN, high bound) is a parameter; citations re-anchored to :81-130
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/Firebird4MemberTranslator.cs` (M) -- Firebird4DateFunctionsTranslator: `RoundTripsInUtc`, `ToDateTimeOffsetFrame` (AT TIME ZONE 'UTC'), text-based DateTimeOffset date/time truncation; window translator citation moved to :88-96
- `Source/LinqToDB/Internal/DataProvider/Firebird/Translation/FirebirdMemberTranslator.cs` (M) -- removed `TranslateDateTimeOffsetDatePart` override (base class now delegates to `TranslateDateTimeDatePart`, same behaviour); later citations shifted by -5 and re-anchored

</details>
