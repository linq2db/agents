---
area: PROV-ACCESS
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 11/11
coverage_tier_2: 21/21
---

# PROV-ACCESS

Microsoft Access provider. Wraps three ADO.NET driver families -- OLE DB, ODBC and the managed LibRed engine (`AccessProvider.LibRed`, .NET 10+) -- and two Microsoft engine generations (JET / ACE), yielding five concrete providers. Access is a file-based, single-user database engine with significant SQL dialect restrictions that drive most of the complexity in this area. The LibRed flavour accepts a superset of Jet SQL and switches many of those restrictions off (see "LibRed flavour").

## Provider matrix

| `AccessProvider` | `AccessVersion` | Concrete class | `ProviderName` constant |
|---|---|---|---|
| `OleDb` | `Jet` | `AccessJetOleDbDataProvider` | `ProviderName.AccessJetOleDb` |
| `OleDb` | `Ace` | `AccessAceOleDbDataProvider` | `ProviderName.AccessAceOleDb` |
| `ODBC`  | `Jet` | `AccessJetODBCDataProvider`  | `ProviderName.AccessJetOdbc`  |
| `ODBC`  | `Ace` | `AccessAceODBCDataProvider`  | `ProviderName.AccessAceOdbc`  |
| `LibRed` | `Ace` (fixed, selects only the translator) | `AccessLibRedDataProvider` | `ProviderName.AccessLibRed` |

All five are `sealed` primary-constructor classes in `AccessDataProvider.cs:22-31` inheriting `AccessDataProvider`. The abstract base `AccessDataProvider` extends `DynamicDataProviderBase<AccessProviderAdapter>`. `AccessLibRedDataProvider` is one provider for both file formats (MDB and ACCDB share the engine) and always passes `AccessVersion.Ace`.

## Public surface

**`AccessTools`** (`DataProvider/Access/AccessTools.cs`) is the registration entry point:
- `GetDataProvider(version, provider, connectionString?, ...)` -- returns an `IDataProvider` via `AccessProviderDetector`.
- `CreateDataConnection(...)` -- three overloads (connection string, `DbConnection`, `DbTransaction`).
- `CreateDatabase(databaseName, ...)` -- creates an `.mdb` / `.accdb` file via COM ADOX (`ADOX.Catalog`), requires OLE DB + ADOX to be installed. `AccessTools.cs:127-132`.
- `CreateDatabase(databaseName, AccessProvider provider, deleteIfExists = false, version = Ace)` -- new overload: `AccessProvider.LibRed` creates the file through `LibRedProviderAdapter` (managed, any OS, `.accdb` when version is Ace and no extension given) with connection string `Data Source=<file>`. Any other provider value delegates to the ADOX overload.
- `DropDatabase(databaseName)` -- delegates to `DataTools.DropFileDatabase`. New overload `DropDatabase(databaseName, AccessProvider provider, extension = null)` drops through the LibRed adapter for `LibRed`, otherwise delegates.

**`AccessVersion`** enum: `AutoDetect`, `Jet`, `Ace`. JET targets `.mdb` (Microsoft.Jet.OLEDB.4.0) ; ACE targets `.accdb` and `.mdb` (Microsoft.ACE.OLEDB.12.0+). `AccessVersion.cs`.

**`AccessProvider`** enum: `AutoDetect`, `OleDb`, `ODBC`, `LibRed`. `AccessProvider.cs`. `LibRed` is the managed LibRed engine (needs .NET 10 or greater). Its `LibRed.Ado` package is a prerelease, behavior the provider relies on differs between prereleases (GUID literal matching changed between alpha.2 and alpha.3). LibRed keeps no `.ldb` / `.laccdb` lock file, so the same file must not be opened from another process at the same time.

**`AccessOptions`** record: single property `BulkCopyType` (default `BulkCopyType.MultipleRows`). Sealed record implementing `DataProviderOptions<AccessOptions>`. `AccessOptions.cs`.

**`IAccessSpecificQueryable<TSource>`**, **`IAccessSpecificTable<TSource>`** -- provider-specific query/table marker interfaces (now declared with semicolon bodies, no behavior change). Implemented internally by `AccessSpecificQueryable<T>` and `AccessSpecificTable<T>`.

**`AccessSpecificExtensions`** -- `AsAccess<T>(ITable<T>)` and `AsAccess<T>(IQueryable<T>)` to obtain provider-specific wrappers. Both are `[LinqTunnel, Pure, IsQueryable]` with a no-op `Sql.QueryExtension(null, QueryExtensionScope.None, typeof(NoneExtensionBuilder))`, the class is `static partial`. `AccessSpecificExtensions.cs:16-41`.

**`AccessHints`** -- single hint: `WITH OWNERACCESS OPTION` (emitted as a sub-query hint via `Sql.QueryExtensionScope.SubQueryHint`). No table hints, no join hints.

**`AccessFactory`** -- `DataProviderFactoryBase` subclass for configuration-driven instantiation. Reads `AssemblyName` and `Version` attributes, maps to `AccessProvider` / `AccessVersion` (assembly `LibRedProviderAdapter.AssemblyName` now maps to `AccessProvider.LibRed`), then calls `AccessTools.GetDataProvider`.

## Key types

| Type | File | Role |
|---|---|---|
| `AccessDataProvider` | `Internal/DataProvider/Access/AccessDataProvider.cs` | Abstract provider base ; 5 concrete subclasses (incl. `AccessLibRedDataProvider`) ; `SqlProviderFlags` incl. Upsert-merge-lowering gate and a `LibRed` flag override block ; dispatch to OleDb/ODBC/LibRed SQL builders, schema providers, optimizers and member translators |
| `AccessSqlBuilderBase` | `Internal/DataProvider/Access/AccessSqlBuilderBase.cs` | Abstract SQL builder ; TOP syntax, IIF-based conditionals (identity retrieval and IDENTITY reset no longer here, moved to `AccessDmlService`) ; `RequiresUniqueRootColumnNames = true` (#5599 / #5657) ; `SqlParameterCastExpression` rendered as `CVar`/`CSng` ; sub-second `DateTime` values forced to parameters ; virtual `IsCaseExpressionSupported` / `IsCommentSupported` hooks (false by default, true on LibRed) ; `^` power and negated-power parenthesization |
| `AccessOleDbSqlBuilder` | `...AccessOleDbSqlBuilder.cs` | Concrete OLE DB builder ; passes through to base, adds `GetProviderTypeName` via OLE DB type enum |
| `AccessODBCSqlBuilder` | `...AccessODBCSqlBuilder.cs` | Concrete ODBC builder ; overrides `Convert` to emit `?` placeholders ; forces GUID values to parameters |
| `AccessLibRedSqlBuilder` | `...AccessLibRedSqlBuilder.cs` | LibRed builder: CASE and SQL comments enabled, `VALUES` and source column aliases enabled, standard `IS [NOT] DISTINCT FROM`, `OFFSET n ROWS` / `FETCH NEXT n ROWS ONLY` when a skip exists (TOP otherwise), `BuildObjectName` emits the bare object name (no database component, its grammar has no qualified-name production) |
| `AccessSqlOptimizer` | `...AccessSqlOptimizer.cs` | Statement rewriter: multi-table query correction, inner-join normalization, EXISTS/IN rewrite (`CorrectExistsAndIn` now `protected virtual`), parameter wrapping |
| `AccessLibRedSqlOptimizer` | `...AccessLibRedSqlOptimizer.cs` | Extends `AccessSqlOptimizer`: creates `AccessLibRedSqlExpressionConvertVisitor` and overrides `CorrectExistsAndIn` to a no-op (LibRed evaluates EXISTS / IN as a projected value) |
| `AccessSqlExpressionConvertVisitor` | `...AccessSqlExpressionConvertVisitor.cs` | Expression-level rewrites: function names, COALESCE->IIF chain, LIKE escaping, bitwise ops (incl. `^` XOR -> `BXOR`), type casts ; `SupportsNullIf = false` ; interval-part lowering through `DateDiff`/`DateAdd` (second resolution, no tick counts, interval shifts refused unless `IsTickArithmeticSupported`), `Fix`-based `TruncateDivide` ; `ConvertDefaultValue` raises default dates to the Access floor (0100-01-01) |
| `AccessLibRedSqlExpressionConvertVisitor` | `...AccessLibRedSqlExpressionConvertVisitor.cs` | LibRed overrides: millisecond interval resolution, `DateDiff_Big` boundary counting, tick arithmetic and interval shifts enabled, `REPLACE`-based `EscapeLikeCharacters`, `CanNegateSortKeyUnderDistinct = true` |
| `AccessMappingSchema` | `...AccessMappingSchema.cs` | Type mappings ; date literals as `#yyyy-MM-dd#` ; string concatenation via `+` ; decimal/float as `AnsiString` ; string->numeric and string->bool parsers scoped to `ConversionType.FromDatabase` ; nested `LibRedMappingSchema` (OLE DB-style `{guid {...}}` literal set directly) |
| `AccessProviderAdapter` | `...AccessProviderAdapter.cs` | Thin wrapper unifying OleDb/ODBC/LibRed adapter instances (new ctor over `LibRedProviderAdapter`, no OLE DB schema table helper for LibRed) ; exposes `GetOleDbSchemaTable` for schema introspection |
| `AccessProviderDetector` | `...AccessProviderDetector.cs` | Auto-detect from connection string tokens, `ProviderName`, config string (a name containing `LibRed` selects LibRed), or fallback to file probing |
| `AccessBulkCopy` | `...AccessBulkCopy.cs` | `BasicBulkCopy` subclass ; caps at 767 parameters and 64 000-character SQL |
| `AccessDmlService` | `...AccessDmlService.cs` | `DmlServiceBase` subclass ; owns `BuildCommandScenario` (`SELECT @@IDENTITY` identity retrieval, per-identity-column `ALTER COLUMN COUNTER(1, 1)` truncate reset) plus `IsTableNotFoundException` matching for OleDb `DB_E_NOTABLE` (0x80040E37), ODBC SQLSTATE 42S02 and LibRed `SqlBindException` / `InvalidOperationException` messages |
| `AccessSchemaProviderBase` | `...AccessSchemaProviderBase.cs` | Shared data-type mapping, database-name from file path, `GetSystemType` text-length->char specialization |
| `AccessOleDbSchemaProvider` | `...AccessOleDbSchemaProvider.cs` | OLE DB schema: uses `GetOleDbSchemaTable` for FKs, separate connection workaround (`ExecuteOnNewConnection`) for provider bug ; procedures from `GetSchema("Procedures")` |
| `AccessODBCSchemaProvider` | `...AccessODBCSchemaProvider.cs` | ODBC schema: no FKs (runtime bug), no PKs (runtime bug) ; views merged with tables via `TABLE_TYPE` |
| `AccessLibRedSchemaProvider` | `...AccessLibRedSchemaProvider.cs` | LibRed schema (~250 lines): static `DataTypes` list (no `CreateFormat` from `GetSchema`), `GetDataType` adds `bigint` / `datetime2`, tables exclude `MSys*` objects, Yes/No column nullability from the declaration, PKs, FKs, stored queries reported as views (row-returning) or procedures, procedure result columns shaped like the OLE DB flavour but reading `IsAutoIncrement`, bracket-quoted parameter names stripped |
| `AccessMemberTranslator` | `...Translation/AccessMemberTranslator.cs` | ACE/base translator ; date functions (`DatePart`/`DateAdd`/`DateSerial`/`Now`), math (`Round`/`Int`/`^` via virtual `Power`), string (`Mid`, `String`, `InStr`, whitespace-only `TrimStart`/`TrimEnd`, `IsNullOrWhiteSpace`, `Join`), GUID (`IIF` null-guard + `CStr`+`Mid`+`LCase`), nested window-translator stub |
| `AccessJetMemberTranslator` | `...Translation/AccessJetMemberTranslator.cs` | JET override ; `TranslateReplace` returns `null` (JET has no `REPLACE` function) |
| `AccessLibRedMemberTranslator` | `...Translation/AccessLibRedMemberTranslator.cs` | LibRed translator over the ACE one (~190 lines): DISTINCT inside aggregates, real window-function translator (variance, correlation, regression, FILTER, null treatment, `NTH_VALUE FROM`), date part / date add overrides, UTC now not via `SYSUTCDATETIME`, trim overrides, `STRING_AGG` / `CONCAT_WS` string join |

## SqlProviderFlags highlights

Set in the `AccessDataProvider` constructor (block shifted by roughly +2 and extended by a `LibRed` branch since the previous run, was `:37-67`). The flags below describe the Jet / ACE / OLE DB / ODBC flavours unless marked LibRed:

- `IsParameterOrderDependent = provider != AccessProvider.LibRed` -- true for OLE DB and ODBC (OLE DB has complex-query parameter order bugs, see the comment above the assignment), false for LibRed, which binds parameters by name so the same name may repeat in a statement.
- `IsSkipSupported = false`, `IsSubQuerySkipSupported = false` -- no `OFFSET` in Jet / ACE.
- `TakeHintsSupported = TakeHints.Percent` -- `TOP {n} PERCENT` is the only limit form.
- `IsCrossJoinSupported = false`, `IsNestedJoinSupported = false` (builder, `AccessSqlBuilderBase.cs:25`) and now also `SqlProviderFlags.IsNestedJoinsSupported = false` in the provider, `IsMultiTablesSupportsJoins = false`.
- `IsInsertOrUpdateSupported = false` -- no MERGE or `INSERT OR REPLACE`.
- `IsUpsertWithMergeLoweringSupported = false` -- Access has no MERGE statement ; `Upsert` shapes that need two-branch MERGE lowering (bulk source, non-PK match, conditional Insert, or SkipInsert) are rejected up front by `UpsertBuilder` (`Internal/Linq/Builder/UpsertBuilder.cs:262`) via `ErrorHelper.Error_Upsert_MergeLowering_NotSupported` rather than reaching `BuildMergeStatement`. Cross-provider flag -- also `false` on MySQL, PostgreSQL, SAP HANA, SQLite, SqlCe, SQL Server.
- `IsWindowFunctionsSupported = false` (true on LibRed).
- `SupportedCorrelatedSubqueriesLevel = 1`.
- `IsOuterJoinSupportsInnerJoin = false`, `WrapJoinCondition = true` -- parenthesized join conditions always emitted.
- `IsAccessBuggyLeftJoinConstantNullability = provider != AccessProvider.LibRed` (`AccessDataProvider.cs:71`) -- provider-specific flag for a known Jet / ACE LEFT JOIN NULL propagation bug; false on LibRed, whose engine NULL-extends a derived table's constant column on an unmatched outer-join row.
- `IsFromRequiredForSubQueryColumn = provider != AccessProvider.LibRed` (`AccessDataProvider.cs:76`) -- Jet / ACE reject a scalar subquery column in a SELECT without a FROM (checked by `SqlQueryValidatorVisitor`); LibRed accepts it.
- `IsSimpleCoalesceSupported = false` -- COALESCE is rewritten to `IIF(x IS NULL, ...)` chains in `AccessSqlExpressionConvertVisitor`.
- `IsSubqueryExpressionInsidePredicateSupported = false`, `IsSubqueryJoinOnOuterReferenceSupported = false`.
- `IsSubQueryOrderBySupported = false` -- subquery ORDER BY not permitted.
- `IsUnionAllOrderBySupported = true`.
- `DefaultNullsOrdering = NullsDefaultOrdering.Smallest` -- Access sorts NULL as the smallest value.
- `IsDistinctSetOperationsSupported = false` (true on LibRed).
- `IsOrderByAggregateSubquerySupported = false`.
- `DefaultMultiQueryIsolationLevel = IsolationLevel.Unspecified`.
- `SupportsPredicatesComparison = true`.
- `IsUpdateFromSupported = false`.
- `AcceptsTakeAsParameter = false` (true on LibRed).
- `IsSupportsJoinWithoutCondition = false` (true on LibRed).

### LibRed flavour (`AccessProvider.LibRed`)

LibRed's engine accepts a superset of Jet SQL, so the provider constructor overrides a block of flags when `provider == AccessProvider.LibRed`: `IsWindowFunctionsSupported`, `IsSkipSupported`, `IsSubQuerySkipSupported`, `AcceptsTakeAsParameter`, `IsApplyJoinSupported`, `IsCrossJoinSupported`, `IsSupportsJoinWithoutCondition`, `IsDistinctSetOperationsSupported` and `IsDistinctFromSupported` all become `true`, and `TakeHintsSupported = TakeHints.Percent | TakeHints.WithTies`. Per-component selection (all keyed on `Provider`):
- SQL builder `AccessLibRedSqlBuilder`, optimizer `AccessLibRedSqlOptimizer`, schema provider `AccessLibRedSchemaProvider`, member translator `AccessLibRedMemberTranslator` (checked before the Jet/ACE split), mapping schema `MappingSchemaInstance.LibRedMappingSchema` (for any version), adapter `AccessProviderAdapter` over `LibRedProviderAdapter`.
- `GetQueryParameterNormalizer` returns `NoopQueryParametersNormalizer` for ODBC only (was: everything but OLE DB), since LibRed emits `@name` placeholders like OLE DB.
- Char fields: `SetCharField("Char", ...)` (LibRed names the store type as the engine spells it) instead of `DBTYPE_WCHAR` (OLE DB) / `CHAR` (ODBC).
- `SetParameter` converts a `bool` value bound to a `Byte` / `Int16` / `Int32` data type into 1 / 0 (LibRed would bind -1 and overflow a Byte). `SetParameterType` ODBC-specific mappings now run only for `Provider == ODBC` (was a bare `else`).
- Detector: `ProviderName.AccessLibRed` and a `Data Source=<file>` connection string carry no marker, so the configuration name containing `LibRed` is the only discriminator ; `GetDataProvider` returns the single LibRed provider regardless of version (`AccessProviderDetector.IsLibRed` helper, `CreateConnection` handles LibRed).
- Expression visitor: `FinestDateUnit` / `IntervalResolution = Millisecond`, `CanLowerIntervalDifference`, `CanMeasureDifferenceInTicks`, `CanLowerIntervalShift`, `IsTickArithmeticSupported` all true, `DatePartName(Millisecond)` = `"ms"`, `CountDateBoundaries` uses the 64-bit `DateDiff_Big`, `EscapeLikeCharacters` builds nested `Replace` calls (so the Jet "throws for dynamic patterns" limitation does not apply), `CanNegateSortKeyUnderDistinct = true`.
- `AccessLibRedSqlOptimizer.CorrectExistsAndIn` is a no-op.

## SQL dialect specifics

Line citations into `AccessSqlBuilderBase.cs` below predate this delta, which inserted about 40 lines (power parenthesization, `IsCaseExpressionSupported`, `IsCommentSupported`) between the IS DISTINCT and `BuildSqlComment` members, so citations at or after `:104` are now offset by up to roughly +40. `AccessDataProvider.cs` citations are offset by roughly +2 to +10.

### Identifier quoting
Square brackets `[name]` for all identifiers (fields, tables, aliases, databases). `AccessSqlBuilderBase.cs:132-166`. No schema component emitted -- `BuildObjectName` strips schema, supports only database + name (`:181-197`). On LibRed `AccessLibRedSqlBuilder.BuildObjectName` drops the database component too and emits only the (quoted) object name.

### Parameters
- OLE DB: `@name` placeholders, named parameters (inherits `BasicSqlBuilder` default). `AccessSqlBuilderBase.cs:137-140`.
- ODBC: positional `?` placeholders, all parameter names collapsed. `AccessODBCSqlBuilder.cs:30-37`. `GetQueryParameterNormalizer` returns `NoopQueryParametersNormalizer` for ODBC only to suppress name-based normalization.
- LibRed: named `@name` placeholders, bound by name (`IsParameterOrderDependent = false`).

### Date literals
`#yyyy-MM-dd#` for date-only values; `#yyyy-MM-dd HH:mm:ss#` for datetime. `AccessMappingSchema.cs:15-30`. Sub-second precision not representable as literals -- a `DateTime` with non-zero `Millisecond` is rendered as a parameter in `BuildValue` (`AccessSqlBuilderBase.cs:280-290`) and `TryConvertParameterToSql` returns `false` for it (`:270-278`), so inlined parameters stay parameters.

### Conditional expressions
`CASE` is absent on Jet / ACE; `SqlCaseExpression` is converted to `ConvertCaseToConditions` chains (reduces to nested `IIF`). `AccessSqlBuilderBase.cs:112-115`. `SqlConditionExpression` -> `IIF(cond, t, f)` (`:117-120`). Both now gate on the virtual `IsCaseExpressionSupported` (false in the base, true in `AccessLibRedSqlBuilder`, which uses standard `CASE`). `SupportsNullIf = false` override in `AccessSqlExpressionConvertVisitor` prevents NULLIF emission. `AccessSqlExpressionConvertVisitor.cs:311`.

### NULL column typization
`IIF(False, <typed-default>, NULL)` for NULL literals in SELECT, ensuring UNION column type resolution. `AccessSqlBuilderBase.cs:50-87`. The default's type is taken from the value's declared `DataType` (the stored type) when it is set and not `object`, rather than from the CLR model type -- a converted column (e.g. a duration stored as seconds) would otherwise get `default(TimeSpan)`, which the Access driver cannot bind (`:59-69`). Strings default to an empty string.

### Unique root column names (#5599 / #5657)
`RequiresUniqueRootColumnNames => true` (`AccessSqlBuilderBase.cs:37`). Access renders duplicate root result-column names fine (auto-qualifies as `p.ID` / `d.ID`), but a raw `ToSqlQuery` -> `Query<T>` round-trip maps by name and cannot map the qualified columns back, returning defaults. Forcing final aliases on any root collision (`PersonID` / `PersonID_1`) fixes that. Only matters for exported SQL (normal execution reads by ordinal), but there is no builder signal to scope it, so it is forced on every root collision.

### IS DISTINCT FROM
Jet / ACE: emitted as `IIF(e1 = e2 OR e1 IS NULL AND e2 IS NULL, 0, 1) = 0/1`. `AccessSqlBuilderBase.cs:89-102`. LibRed overrides `BuildIsDistinctPredicate` to the standard `IS [NOT] DISTINCT FROM` form.

### MERGE / CTE / window functions
All unsupported on Jet / ACE. `BuildMergeStatement` throws `LinqToDBException`. `AccessSqlBuilderBase.cs:199-202`. No CTE support in Access JET/ACE engine. Most non-trivial `Upsert` call shapes never reach this throw -- `SqlProviderFlags.IsUpsertWithMergeLoweringSupported = false` (see SqlProviderFlags highlights) makes `UpsertBuilder` fail fast with a descriptive error before SQL generation; the builder-level throw here only covers a direct `Merge()`-API statement. `IsValuesSyntaxSupported` and `SupportsColumnAliasesInSource` are `false` on Jet / ACE (`:27-28`) and `true` in `AccessLibRedSqlBuilder`. Window functions are available on LibRed only.

### Comments
SQL comments stripped entirely on Jet / ACE -- `BuildSqlComment` returns without appending unless the virtual `IsCommentSupported` is true (it is on LibRed, which then defers to the base). `AccessSqlBuilderBase.cs:204-208`.

### Skip / take on LibRed
`AccessLibRedSqlBuilder`: when `SkipValue` is set, no `TOP` is emitted (`BuildSkipFirst` suppressed), the offset is `OFFSET {0} ROWS` (`OffsetFirst = true`) and the count goes to `FETCH NEXT {0} ROWS ONLY`; without a skip it keeps `TOP`.

### Power operator (`^`) parenthesization
Access evaluates `^` before negation, `*`, `/` and `MOD`, and left to right. `AccessMemberTranslator.MathMemberTranslator.Power` (virtual) builds the `^` binary expression at `Precedence.Unary + 1`. `AccessSqlBuilderBase.BuildBinaryExpression` wraps a right-nested power (`a ^ (b ^ c)`) in parentheses (decided at build time because the convert visitor drops numeric casts that can hide a nested power) and `BuildUnaryExpression` renders a negated power as `-(x ^ y)` since Access lexes `-2 ^ x` as `(-2) ^ x`. A nullability wrapper (`Sql.AsNotNull`) is unwrapped via `QueryHelper.UnwrapNullablity`.

### IDENTITY reset after TRUNCATE / identity retrieval
Moved out of the SQL builder: `AccessSqlBuilderBase` no longer overrides `CommandCount` / `BuildCommand`. `AccessDmlService.BuildCommandScenario` (`AccessDmlService.cs:19-39`) now decides the command sequence. For `SqlTruncateTableStatement { ResetIdentity: true }` with identity fields it returns `PerFieldResetScenario`: the truncate plus one `SqlRawStatement` per identity field, `ALTER TABLE {table} ALTER COLUMN {field} COUNTER(1, 1)` (names rendered through `SqlObjectNameExpression`, `NameToQueryTable` / `NameToQueryField`). For any statement with `NeedsIdentity` it returns `IdentitySelectScenario` with a `long`-typed `@@IDENTITY` expression, i.e. the non-query insert followed by a scalar `SELECT @@IDENTITY`. Everything else falls through to `base.BuildCommandScenario`.

### UPDATE syntax
`BuildUpdateClause` builds `FROM` clause then rewrites prefix to `UPDATE` (Access uses `UPDATE t ... FROM t ...` style). The rewrite now records `fromPosition = StringBuilder.Length` before `BuildFromClause` and replaces the 4 characters at that position instead of at index 0, so an UPDATE rendered into a non-empty builder (e.g. after a preceding statement or comment) is patched in the right place. `AccessSqlBuilderBase.cs:104-110`.

### Boolean ORDER BY keys (`AccessSqlExpressionConvertVisitor`)
Access stores True as -1, so an ascending sort on a Yes/No column puts True first, the reverse of .NET order. The visitor (`AccessSqlExpressionConvertVisitor.cs:538-596`) rewrites boolean sort keys through `VisitSqlOrderByClause` (`:544`, tracks `_isDistinctOrderBy` from `Select.IsDistinct`), `VisitSqlOrderByItem` (`:557`) and `VisitSqlWindowOrderItem` (`:570`):
- `IsBooleanSortKey` (`:583`) applies only to `bool` / `bool?` expressions that are not a value or parameter, have no column `ValueConverter`, and whose `DbDataType` is `Boolean` or `Undefined` (converted or differently typed columns already sort in CLR order).
- Non-nullable key (or any key under DISTINCT unless the engine allows negation under DISTINCT): the direction is flipped (`IsDescending != flip`) and the key is wrapped as `({0})` so it leaves as an int (Jet accepts the parenthesized form, DISTINCT would reject a bare expression). The flip decision is now `(isDistinct && !CanNegateSortKeyUnderDistinct) || !CanBeNullable`.
- Nullable key outside DISTINCT (or under DISTINCT when `CanNegateSortKeyUnderDistinct`, true on LibRed): the key is negated (`Factory.Negate` as `int?`), direction unchanged, keeping NULL first.
- Window `ORDER BY` items use only the non-nullable flip decision (`:570-581`).
- Keys always leave as `int`, so the second convert pass of the remote path leaves them alone. Introduced by #6203 (commit ab0264e86).

### Bitwise operations
`&` -> `BAND`, `|` -> `BOR`, bitwise NOT `~x` -> `-1 - x` (the replacement `SqlBinaryExpression` now carries `Precedence.Subtraction` explicitly), and the C# XOR `^` (a `^` binary expression at `Precedence.Bitwise`, distinct from a power at `Precedence.Unary + 1`) -> `BXOR` at `Precedence.Bitwise - 2` (looser than `BOR`). `AccessSqlExpressionConvertVisitor.cs:531-534`, `:484-490` (both shifted by about +10).

### Function remapping (`AccessSqlExpressionConvertVisitor`)
| linq2db pseudo | Access |
|---|---|
| `TO_LOWER` | `LCase` |
| `TO_UPPER` | `UCase` |
| `LENGTH`   | `Len`  |
| `CharIndex(p,s)` | `InStr(1, s, p, 1)` |
| `%` modulo | `MOD` (now `Precedence.Multiplicative`, was `Precedence.Additive - 1`) |

(`ConvertSqlFunction` `:460-482`, `ConvertSqlBinaryExpression` `:527-536`, both shifted by about +10.)

### Type casts (`ConvertConversion`)
`CStr`, `CBool`, `CDate`, `DateValue`, `TimeValue` -- all wrapped in `IIF(x IS NOT NULL, CFunc(x), NULL)` to preserve nullability. `AccessSqlExpressionConvertVisitor.cs:492-525`.

### Default date floor (`ConvertDefaultValue`)
`ConvertDefaultValue` (`AccessSqlExpressionConvertVisitor.cs:455-458`) calls the shared `RaiseDefaultDate(expression, new DateTime(100, 1, 1))` helper (`SqlExpressionConvertVisitor.cs:2071`), then falls back to `base.ConvertDefaultValue`. Reason (source comment): Access dates start at 0100-01-01 and the engine reads `#0001-01-01#` back as year 2001, so a `default(DateTime)` written into a typed column would not round-trip. `DateTime`, `DateTimeOffset` (offset zero) and `DateOnly` defaults earlier than the floor are raised to it. Same helper is used by SqlCe (1753-01-01), SQL Server, Sybase, YDB and ClickHouse; tracked under the #5999 TODO (move defaults into the mapping schema).
### COALESCE -> IIF rewrite
`ConvertCoalesce` in `AccessSqlExpressionConvertVisitor` first calls `RemoveNullValues` to strip NULL-literal operands before folding to nested `IIF` chains -- prevents `Coalesce(x, NULL)` from generating `IIF(x IS NULL, NULL, x)` (issue #5531). `AccessSqlExpressionConvertVisitor.cs:420-452`.

### LIKE escaping
Access LIKE metacharacters: `_`, `?`, `*`, `%`, `#`, `-`, `!`. Escape via bracket notation `[c]`. No `ESCAPE` clause support. `AccessSqlExpressionConvertVisitor.cs:305-333`.
`EscapeLikeCharacters` (for dynamic patterns with `REPLACE`) throws `LinqToDBException` on Jet / ACE -- Access ACE lacks `REPLACE` in this code path; `TODO` exists for ACE. `:335-339`. `AccessLibRedSqlExpressionConvertVisitor` overrides it with nested `Replace` calls (`[` -> `[[]`, then each `LikeCharactersToEscape` entry -> `[c]`).

### Case-sensitive string search
`InStr(1, expr, pattern, 0)` with `Compare = 0` (binary) used for case-sensitive `StartsWith`/`EndsWith`/`Contains`. `AccessSqlExpressionConvertVisitor.cs:341-418`.

### Interval / date-difference lowering (`AccessSqlExpressionConvertVisitor`)
Access has no tick-resolution date arithmetic, so the visitor opts into the shared interval-lowering hooks with a second-resolution profile (`AccessSqlExpressionConvertVisitor.cs:17-303`). Line numbers below are the pre-delta ones, the delta only touched the `ElapsedTicks` / `LowerTemporalArithmetic` bodies and made `DatePartName` `protected virtual`. The profile applies to Jet / ACE / OLE DB / ODBC; `AccessLibRedSqlExpressionConvertVisitor` switches it to millisecond resolution (see "LibRed flavour"):
- `FinestDateUnit` and `IntervalResolution` are `SqlIntervalUnit.Second` (`:40`, `:53`); `CanLowerIntervalPart = true` (`:68`).
- `ElapsedTicks` returns `null` unless the new virtual `IsTickArithmeticSupported` is true (it is false here, true on LibRed) and `CanMeasureDifferenceInTicks = false` (`:65`, `:78-81`) because `DateDiff` returns a 32-bit count and scaling seconds to ticks overflows after about 3.5 minutes (driver error `Numeric value out of range`). `ElapsedTicksResolveMembers = false` (`:59`) so interval members are counted directly, not derived from ticks. Only this provider overrides it to `false`.
- Interval shifts are refused: `CanLowerIntervalShift = false` (`:88`) and `LowerTemporalArithmetic` returns `null` unless `IsTickArithmeticSupported` (`:102-105`), because the amount reaches a shift as a tick count. Declining during expression building lets a projection fall back to client-side .NET evaluation.
- `TruncateDivide` is `Fix(value / divisor)` (`:25-30`) -- `Fix` truncates toward zero, `Int` would round down.
- `ShiftDate` maps `Day`/`Hour`/`Minute`/`Second` to `DateAdd("d"/"h"/"n"/"s", amount, date)` (`:235-242`); other units return `null`.
- `CountDateBoundaries` (`:277-303`) uses `DateDiff(part, start, end)` cast to long for all units except `Second`. For seconds it counts days first, anchors with `DateAdd("d", days, start)`, counts the sub-day remainder, and sums `CDbl(days) * 86400 + remainder`, avoiding the 32-bit overflow after about 68 years. `CDbl` prevents the 32-bit product overflow.
- `LowerIntervalPart` (`:148-221`) does two things. First, if either difference operand may be null (checked bare and in-query via `MayBeNull`), it substitutes `IIF(IsNull(x), #1899-12-30#, x)` built from `DoNotOptimize` `SqlFunction`s, lowers the guarded difference, and wraps the result in a condition returning typed `NULL` when either operand is null. Reason: Access raises "Data type mismatch in criteria expression" on a derived null passed into `DateAdd`/`DateDiff`/`IS NULL`, and the optimizer would otherwise fold a plain guard away beside a `.Value` filter IS NOT NULL. Second, for `Hour`/`Minute`/`Second` components of a difference it first moves the start by the elapsed whole-day count (`IntervalLowering.ElapsedUnits` + `ShiftDate`) so the remaining span is under a day and `MOD` stays within 32 bits.

### Decimal / VarNumeric parameters
Passed as `DbType.AnsiString` (OLE DB) or `DbType.AnsiString` (ODBC) to avoid culture-aware decimal separator bugs. `AccessDataProvider.cs:201-202`, `237-240` (offset by roughly +10 after the delta). Corresponding `SetConvertExpression` calls in `AccessMappingSchema.cs:57-63` parse strings back using culture-default `Parse` (no `IFormatProvider`) and are scoped to `ConversionType.FromDatabase` -- see PR #5520 / issue #5519.

### String-to-numeric and string-to-bool read parsers (PR #5520 / issue #5519)
`AccessMappingSchema` registers four `SetConvertExpression` converters for read-back of culture-specific decimal string forms:
- `(string v) => decimal.Parse(v)` -- `AccessMappingSchema.cs:57`
- `(string v) => float.Parse(v)` -- `AccessMappingSchema.cs:58`
- `(string v) => double.Parse(v)` -- `AccessMappingSchema.cs:59`
- `(string v) => v == "-1"` (bool) -- `AccessMappingSchema.cs:63`

All four carry `conversionType: ConversionType.FromDatabase`. Without this constraint, a bool-typed column with a `ValueConverter` could pick up the `string->bool` parser during write-side parameter prep (`ParametersContext.PrepareParameterCacheEntry`), routing a closure-captured storage-form string through bool and back and losing the value. `ConversionType.FromDatabase` restricts these converters to the read path only; the write-side `Common` lookup is unaffected. `AccessMappingSchema.cs:44-63`.

### ODBC / OLE DB parameter type additions
`SetParameterType` now maps `DataType.Text` / `DataType.NText` to `OdbcType.Text` / `OdbcType.NText` on ODBC (`AccessDataProvider.cs:217-218`), and `DataType.DateTime2` joins `DateTimeOffset` in setting `DbType.DateTime` on the ODBC path (`:233-234`). The OLE DB `DateTime2` -> `OleDbType.Date` mapping (`:181`) is unchanged. The ODBC branch is now guarded by `Provider == AccessProvider.ODBC` so LibRed skips it.

### GUID literals
- OLE DB: `{guid {B-format}}` with NETFX/NETCORE difference. `AccessMappingSchema.cs:98-103`.
- ODBC: forced to parameter always (`{}` conflicts with ODBC escape syntax). `AccessODBCSqlBuilder.cs:52-77`.
- LibRed: `AccessMappingSchema.LibRedMappingSchema` (`AccessMappingSchema.cs:127-142`) sets the OLE DB-style `{guid {...}}` value-to-SQL converter directly on a `LockedMappingSchema` over the shared `Instance`, rather than chaining `OleDbInstance` (which would also pick up mappings configured for `Access.OleDb`). The base quoted string form would make a GUID column of a set operation binary, as on ACE.

### Parameter type casting (`BuildSqlParameterCastExpression`)
Access has no `CAST`, so `AccessSqlBuilderBase` overrides `BuildSqlParameterCastExpression` (`AccessSqlBuilderBase.cs:245-268`) instead of using the base type hook. A parameter that a later conversion turned into a non-query parameter is rendered as its literal via `BuildExpression` (re-parameterising it inside `CVar` would diverge from base). Otherwise the parameter value is read from `RenderContext.EvaluationContext.ParameterValues` and wrapped in `CSng(...)` when the provider value is non-null and the type is `DataType.Single` (single loses precision through `CVar`), else `CVar(...)` (only `CVar` accepts NULL).

## Optimizer transforms (`AccessSqlOptimizer`)

`TransformStatement` pipeline (`AccessSqlOptimizer.cs:22-35`):
1. `base.TransformStatement` -- standard rewrite.
2. `CorrectMultiTableQueries` -- inherited (re-aliases tables for multi-table queries).
3. `CorrectInnerJoins` -- promotes INNER JOINs with mis-bound or unbound conditions to old-style comma-join + WHERE. `AccessSqlOptimizer.cs:88-151`. This handles Access's unusual parenthesized-join ordering requirements.
4. `CorrectExistsAndIn` -- rewrites `EXISTS`/`IN` subqueries (from a `SELECT <condition>` form) to `SELECT COUNT(*) > 0` / `= 0` because Access has limited subquery predicate support. `AccessSqlOptimizer.cs:154-222`. Now `protected virtual`; `AccessLibRedSqlOptimizer` overrides it to return the statement unchanged.
5. `GetAlternativeDelete` / `CorrectAccessUpdate` -- for `DELETE`/`UPDATE` statements.

`CorrectAccessUpdate`: strips `ORDER BY`, calls `CorrectUpdateTable` with `leaveUpdateTableInQuery: true`. Throws if the update has `LIMIT`/`TOP`. `AccessSqlOptimizer.cs:75-87`.

`Finalize` wraps all NULL/parameter top-level SELECT columns in `CVar(...)` via `WrapParameters` to avoid an Access ODBC driver type-reporting bug (returns 0 for type of NULL/parameter columns). `AccessSqlOptimizer.cs:36-73`.

## Mapping schema hierarchy

`AccessMappingSchema` (base) -> `AccessOleDbMappingSchema` (GUID format override) -> four leaf schemas one per `(version, provider)` combination, plus a fifth `LibRedMappingSchema` selected for `(_, AccessProvider.LibRed)` by `MappingSchemaInstance.Get`. `AccessMappingSchema.cs:107-114`. Date literals, string concatenation via `+` with `chr(N)` for non-printable chars, binary as `0x...` hex.

## Bulk copy strategy

`AccessBulkCopy` extends `BasicBulkCopy` with Access-specific limits:
- Max parameters per batch: 767 (Access limit per query). `AccessBulkCopy.cs:9`.
- Max SQL length: 64 000 characters (Access specification). `AccessBulkCopy.cs:13`.
- Strategy: multi-row `INSERT` only (`BulkCopyType.MultipleRows` default). No native bulk-copy API.

## Schema provider divergence (OLE DB vs ODBC)

| Feature | OLE DB (`AccessOleDbSchemaProvider`) | ODBC (`AccessODBCSchemaProvider`) |
|---|---|---|
| Foreign keys | Via `GetOleDbSchemaTable(Foreign_Keys)` | Not available (runtime bug, returns `[]`) |
| Primary keys | Via `GetSchema("Indexes")` filtered by `PRIMARY_KEY` | Not available (runtime bug, returns `[]`) |
| Views | In `GetSchema("Tables")` as `TABLE_TYPE=VIEW` | Separate `GetSchema("Views")` table |
| Procedures | `GetSchema("Procedures")` with definition text; params parsed from regex on `PROCEDURE_DEFINITION` | `GetSchema("Procedures")` + `GetSchema("ProcedureParameters")` |
| Identity | Always `false` (OLE DB reports INT NOT NULL as identity -- issue #3149) | Detected by `TYPE_NAME = "COUNTER"` |
| Separate connection | Opens new `DataConnection` per `GetSchema` call to workaround provider bug | Uses current connection |
| Procedure schema | `ExecuteReader(CommandBehavior.KeyInfo)` -> `GetSchemaTable()` | `GetSchema("ProcedureColumns", [null, null, name])` |

OLE DB separate-connection detail (`AccessOleDbSchemaProvider.cs:27-44`): `ExecuteOnNewConnection` is used by `GetTables`, `GetPrimaryKeys`, `GetColumns`, `GetProcedures` and `GetDataTypes`. It falls back to the caller's connection when a transaction is active or when the new connection resolves to the same `DbConnection` instance (user-supplied external connection). `GetForeignKeys` instead uses the caller's provider connection via `GetOleDbSchemaTable` (`:46-70`). `GetProcedureSchemaExecutesProcedure => true` (`:20`), required by the `KeyInfo` reader path (`:324-330`).

The LibRed flavour (`AccessLibRedSchemaProvider : AccessSchemaProviderBase`) is a third column: it identifies objects by unqualified name (Access has no catalogs or schemas), serves a static `DataTypes` list with `CreateFormat` spellings in LibRed casing (`Char(20)`, `VarBinary(20)`), treats `MSys*` names as system tables (its `TABLE_TYPE` marks only four catalog tables as system), reports table-column Yes/No nullability as declared (OLE DB / ODBC report every Yes/No as not nullable), supports primary and foreign keys, reports stored queries as views (row-returning) or procedures, strips bracket quoting from parameter names Access itself wrote, and reads `IsAutoIncrement` (not `IsIdentity`) for procedure result columns.

## DML service (`AccessDmlService`)

`AccessDmlService` (`AccessDmlService.cs:11`) overrides `BuildCommandScenario` (identity select / truncate identity reset, see "IDENTITY reset after TRUNCATE / identity retrieval") and `IsTableNotFoundExceptionCore` (`:44-61`, now extended to `:44-80`). It carries no upsert logic: Access has no MERGE / INSERT OR UPDATE, see `IsUpsertWithMergeLoweringSupported`. The table-not-found override covers all three driver paths:
- OLE DB: `OleDbException` with HResult `0x80040E37` (`DB_E_NOTABLE`) or message containing "does not exist". `AccessDmlService.cs:13-17`.
- ODBC: `OdbcException` with SQLSTATE `42S02` or message containing "does not exist". `AccessDmlService.cs:20-23`.
- LibRed (no error number, shape differs per statement): a `SqlBindException` (SELECT) matches when the message contains "does not exist"; an `InvalidOperationException` (DROP TABLE) matches "no such table" / "no such procedure" (up to 11.0.0-alpha.4) or, from beta.1, the wording `Table '<name>' does not exist` via `IsMissingTableMessage` (matched on the table wording only, so a missing database file is not swallowed). Exception types are matched by name through `TypeOrMessageContains`.

Access commands still execute one statement at a time at the ADO.NET level; multi-command sequences (identity select, per-column counter reset) are now expressed as a scenario of separate statements rather than builder-level `CommandCount` / `BuildCommand` overrides. Table-existence detection serves create-table-if-not-exists patterns.

## Member translation (`AccessMemberTranslator` / `AccessJetMemberTranslator`)

Citations in this section were re-verified against the file at sha 1db51060c (the removal of the redundant `DateFunctionsTranslator.TranslateDateTimeOffsetDatePart` override, which only forwarded to `TranslateDateTimeDatePart` exactly like the base default, moved everything below `DatePart` up by 5 lines); e.g. `Power` is at `:212-216`, `isEven` at `:239`, `AccessAggregateFunctionsMemberTranslator` at `:452`, `AccessWindowFunctionsMemberTranslator` at `:458`. `DateTimeOffset` part extraction still goes through `DatePart` via the base default.

`AccessMemberTranslator` (used for ACE and as base for JET and LibRed):

### Date/time

- **DatePart**: `DatePart("x", e)` for all parts except millisecond (returns `null`). `AccessMemberTranslator.cs:48-73`.
- **DateAdd**: `DateAdd("x", n, e)` for year/quarter/month/day/week/hour/minute/second. `AccessMemberTranslator.cs:75-98`.
- **MakeDateTime (date-only)**: `DateSerial(y, m, d)`. `AccessMemberTranslator.cs:115-118`.
- **MakeDateTime (with time, no millisecond)**: string-concat of zero-padded parts cast to `DateTime`. Millisecond must evaluate to 0 at compile time or the call returns `null`. `AccessMemberTranslator.cs:119-170`.
- **DateTime.Date truncation**: `CAST(expr AS Date)` -- emits a direct SQL `CAST` to the `Date` data type. `AccessMemberTranslator.cs:175-181`. Added in PR #5517.
- **DateTime.TimeOfDay**: `TimeValue(expr)`. `AccessMemberTranslator.cs:183-189`.
- **Now / DateTime.Now**: `TranslateNow` and `TranslateServerNow` both emit the no-arg `Now` function. `AccessMemberTranslator.cs:191-201`. `TranslateServerNow` delegates directly to `TranslateNow` -- no separate server-clock override.
- **UTC now / DateTimeOffset.UtcNow**: `TranslateZonedNow` also emits `Now` (Access has no UTC clock function; `DateTimeOffset` "zoned now" is silently local time). `AccessMemberTranslator.cs:203-206`. Added/clarified in PR #5467. The LibRed translator overrides `TranslateUtcNow` and deliberately avoids `SYSUTCDATETIME` because LibRed reads that value back as `DateTimeKind.Utc`, unlike every other provider.

### Math

- **Power helper**: `MathMemberTranslator.Power(factory, type, x, y)` (virtual) builds `x ^ y` at `Precedence.Unary + 1` and is used by both `Pow` and the non-zero-precision away-from-zero rounding (`10 ^ precision`). Parenthesization of nested / negated powers happens in the SQL builder (see "Power operator").
- **Round (banker's, precision 0)**: `TranslateRoundToEven` builds `IIF(Abs(v*10 Mod 10) = 5 And Int(v) Mod 2 = 0, Int(v), Round(v))` per its source comment (`AccessMemberTranslator.cs:226-230`), but the generated `isEven` predicate at `AccessMemberTranslator.cs:239` literally compares `Int(v) Mod 2` to the value `2`, not `0` -- see Known issues / debt.
- **Round (away-from-zero, precision 0)**: `IIF(v >= 0, Int(v + 0.5), Int(v - 0.5))`. `AccessMemberTranslator.cs:264-284`.
- **Round (away-from-zero, non-zero precision)**: `Int(v * 10^p + IIF(v >= 0, 0.5, -0.5)) / 10^p`. `AccessMemberTranslator.cs:285-313`.
- **Pow**: `x ^ y` binary expression (via `Power`); `decimal` base is cast to `double` first. `AccessMemberTranslator.cs:318-346`.

### String

- **LPad**: `String(n, char) + value`. `AccessMemberTranslator.cs:368-383`.
- **Join**: `Mid`-based concat-with-separator emulation via `AggregateFunctionBuilder` + `ConfigureConcatWsEmulation` when a separator is present; the no-separator overload (e.g. `string.Concat`-style Join) instead configures plain `ConfigureConcat(wrapByCoalesce: true)`. `AccessMemberTranslator.cs:385-407`. LibRed overrides `TranslateStringJoin`: aggregate form `STRING_AGG` (as SQL Server 2017), item form `CONCAT_WS` with a separator, Access concatenation without one.
- **TrimStart / TrimEnd (whitespace-only)**: delegates to `StringMemberTranslatorBase`; returns `null` when a `trimChars` argument is present (custom char-set trim is unsupported). `AccessMemberTranslator.cs:352-366`. Added in PR #5515. `AccessLibRedStringMemberTranslator` overrides both.
- **IsNullOrWhiteSpace**: `{value} IS NULL OR LTRIM({value}) = <empty string literal>` -- uses Access `LTRIM` (space-only trim, full Unicode whitespace handling is not available without REPLACE chains). `AccessMemberTranslator.cs:412-421`.

### GUID

- **ToString()**: `IIF(IsNull(g), NULL, LCase(Mid(CStr(g), 2, 36)))`. Explicit null-guard via `IIF` because Access `CStr(NULL)` throws Invalid use of Null at the ODBC layer rather than propagating NULL. Jet/ACE SQL `IIF` short-circuits (only evaluates the selected branch), so the false branch `CStr(g)` is skipped when `g IS NULL`. `AccessMemberTranslator.cs:426-449`.

### Aggregates

- `COUNT DISTINCT` and aggregation `DISTINCT` both unsupported on Jet / ACE (`IsCountDistinctSupported = false`, `IsAggregationDistinctSupported = false`). `AccessMemberTranslator.cs:452-456`. `AccessLibRedAggregateFunctionsMemberTranslator` flips both to `true`.

### Window functions

`CreateWindowFunctionsMemberTranslator` returns a nested `AccessWindowFunctionsMemberTranslator : WindowFunctionsMemberTranslator` overriding `IsWindowFunctionsSupported => false`, consistent with `SqlProviderFlags.IsWindowFunctionsSupported = false` set in the provider constructor. `AccessMemberTranslator.cs:458-466`. LibRed instead supplies `AccessLibRedWindowFunctionsMemberTranslator`, which enables variance (`Var`), correlation, linear regression, window / ordered-set FILTER, ordered-set windowed, lead/lag and value null treatment, `NTH_VALUE ... FROM` and aggregate DISTINCT.

`AccessJetMemberTranslator` overrides string translator: `TranslateReplace` returns `null` (JET has no `REPLACE`). `AccessJetMemberTranslator.cs:17-21`. LibRed uses `AccessVersion.Ace` for the version and has its own translator, so the Jet arm is bypassed (LibRed has `REPLACE` even against an MDB file).

## Inbound / outbound dependencies

**Inbound** (callers depend on this area):
- `AccessTools` is the public entry point for consumer code and for `AccessFactory` (configuration-driven resolution).
- Test infrastructure (`Tests/Linq/`) uses `AccessTools.CreateDataConnection`.

**Outbound** (this area depends on):
- [SQL-PROVIDER](../SQL-PROVIDER/INDEX.md) -- `BasicSqlBuilder`, `BasicSqlOptimizer`, `SqlExpressionConvertVisitor` (incl. its interval-lowering virtuals), `WrapParametersVisitor`.
- [INTERNAL-API](../INTERNAL-API/INDEX.md) -- `DynamicDataProviderBase`, `ProviderDetectorBase`, `BasicBulkCopy`, `DmlServiceBase`, `MemberTranslatorBase`, `ProviderMemberTranslatorDefault`, `UpsertBuilder` (Upsert-with-merge-lowering gating via `IsUpsertWithMergeLoweringSupported`), `IntervalLowering`.
- [MAPPING](../MAPPING/INDEX.md) -- `LockedMappingSchema`, `MappingSchema`.
- [METADATA](../METADATA/INDEX.md) -- `SchemaProviderBase`.
- Framework adapters: `OleDbProviderAdapter`, `OdbcProviderAdapter` and `LibRedProviderAdapter` (`LibRed.Ado` wrapper, supplies connection / command types plus `CreateDatabase` / `DropDatabase` / `DatabaseExists`) -- all defined in `Internal/DataProvider/` root (INTERNAL-API area).

## Known issues / debt

1. **OLE DB identity reporting bug (issue #3149)**: `AccessOleDbSchemaProvider.GetColumns` always sets `IsIdentity = false` because the OLE DB provider incorrectly flags all `INT NOT NULL` columns as identity. `AccessOleDbSchemaProvider.cs:139`.

2. **ODBC FK and PK gaps**: `AccessODBCSchemaProvider.GetForeignKeys` and `GetPrimaryKeys` return empty collections due to a .NET runtime bug (`dotnet/runtime#35442`). Schema scaffolding produces no FK/PK metadata over ODBC. `AccessODBCSchemaProvider.cs:26-29`, `:70-73`.

3. **`EscapeLikeCharacters` throws for dynamic patterns on Jet / ACE**: A `TODO` comment in `AccessSqlExpressionConvertVisitor.cs:337` notes ACE does have `REPLACE`, so dynamic LIKE escaping could be supported for ACE but is not yet implemented. The LibRed visitor already implements it with nested `Replace`.

4. **`DeleteIfExists` overload on `CreateDatabase` deprecated**: The `string provider` overload is marked `[Obsolete]` for removal in v7. `AccessTools.cs:102`.

5. **`IsParameterOrderDependent = true` applies to both Microsoft drivers**: The comment above the assignment in `AccessDataProvider` acknowledges OLE DB has complex-query parameter order bugs. A stricter per-driver flag (`should be: provider == ODBC`) was traded for a blanket `true` for OLE DB and ODBC; only LibRed opts out (`provider != AccessProvider.LibRed`).

6. **OLE DB `GetOleDbSchemaTable` hard-crash risk**: The comment at `AccessOleDbSchemaProvider.cs:53-55` notes this call can trigger an unhandled native AV (issue #23 in linq2db.LINQPad). No mitigation is possible in managed code.

7. **UTC now silently returns local time (Jet / ACE)**: `TranslateZonedNow` in `AccessMemberTranslator.cs:203-206` emits `Now` for `DateTimeOffset.UtcNow`/zoned-now queries because Access has no UTC clock function. Callers expecting UTC semantics get local system time instead. No warning or fallback is emitted. Added in PR #5467.

8. **`TranslateRoundToEven` isEven predicate compares against the wrong literal**: the source comment at `AccessMemberTranslator.cs:226-230` documents the tie-break as `Int(v) Mod 2 = 0`, but the generated predicate at `AccessMemberTranslator.cs:239` is `factory.Equal(factory.Mod(intCast, factory.Value(2)), factory.Value(2))` -- comparing to the literal `2`, a value `Mod 2` never produces. The `Int(v)` tie-break branch is therefore never selected. Execution always falls through to the `Round(v)` false-branch. Likely benign in practice -- Access/Jet native `Round()` already implements round-half-to-even -- but the custom tie-break code path is dead. Not confirmed against a failing test, flagged for `kb-issue-detector` triage. Still present at sha 1db51060c.

9. **No interval shifts and no tick counts on Jet / ACE**: `LowerTemporalArithmetic` returns `null`, `CanLowerIntervalShift = false` and `ElapsedTicks` returns `null` (`AccessSqlExpressionConvertVisitor.cs:78-105`), because `DateDiff` is 32-bit and a tick-scaled amount overflows. Queries shifting a date by an interval, or measuring sub-second / tick totals, are refused with a named error (or fall back to client-side evaluation in a projection). Sub-second `DateTime` constants always travel as parameters since literals have second precision (`AccessSqlBuilderBase.cs:270-290`). The LibRed flavour lifts both limits.

10. **LibRed prerelease dependency**: `LibRed.Ado` is a prerelease package with behavior drift between alphas / betas (GUID literal matching, DROP TABLE missing-table message wording), which is why `AccessDmlService` matches several message shapes and the mapping schema pins the `{guid {...}}` form. LibRed writes no `.ldb` / `.laccdb` lock file, so concurrent access from another process is undetected. The provider needs .NET 10 or greater.

## See also

- [SQL-PROVIDER index](../SQL-PROVIDER/INDEX.md) -- `BasicSqlBuilder`, optimizer base.
- [INTERNAL-API index](../INTERNAL-API/INDEX.md) -- `DynamicDataProviderBase`, `ProviderDetectorBase`, `DmlServiceBase`.
- [MAPPING index](../MAPPING/INDEX.md) -- `LockedMappingSchema`.
- [METADATA index](../METADATA/INDEX.md) -- `SchemaProviderBase`.

## Files (Tier 1 / Tier 2)

### Tier 1 (11 files)

| File | Role |
|---|---|
| `Internal/DataProvider/Access/AccessDataProvider.cs` | Abstract provider base ; 5 concrete subclasses incl. LibRed ; `SqlProviderFlags` incl. Upsert-merge-lowering gate and LibRed override block ; dispatch ; `CreateDmlService` returns `AccessDmlService` |
| `Internal/DataProvider/Access/AccessSqlBuilderBase.cs` | SQL generation base ; TOP/IIF/UPDATE/JOIN/parameter quirks, unique root column names, `CVar`/`CSng` parameter casts, sub-second DateTime parameters, power parenthesization, LibRed capability hooks |
| `Internal/DataProvider/Access/AccessSqlOptimizer.cs` | Statement rewriting pipeline (`CorrectExistsAndIn` virtual) |
| `DataProvider/Access/AccessTools.cs` | Public entry point ; `CreateDatabase` via ADOX or LibRed, `DropDatabase` provider overload |
| `DataProvider/Access/AccessVersion.cs` | Engine version enum |
| `DataProvider/Access/AccessProvider.cs` | ADO.NET driver family enum (now incl. `LibRed`) |
| `DataProvider/Access/AccessOptions.cs` | Provider options record |
| `Internal/DataProvider/Access/AccessProviderAdapter.cs` | OleDb/ODBC/LibRed adapter unifier |
| `Internal/DataProvider/Access/AccessProviderDetector.cs` | Auto-detection from connection string / config (LibRed by configuration name) |
| `Internal/DataProvider/Access/AccessMappingSchema.cs` | Date/string/decimal/GUID literal converters ; FromDatabase-scoped string->numeric/bool parsers ; `LibRedMappingSchema` |
| `Internal/DataProvider/Access/AccessBulkCopy.cs` | Multi-row INSERT with Access parameter/length caps |

### Tier 2 (21 files, all visited)

| File | Role |
|---|---|
| `Internal/DataProvider/Access/AccessOleDbSqlBuilder.cs` | OLE DB concrete builder |
| `Internal/DataProvider/Access/AccessODBCSqlBuilder.cs` | ODBC concrete builder ; `?` parameters ; GUID->parameter |
| `Internal/DataProvider/Access/AccessLibRedSqlBuilder.cs` | LibRed concrete builder (CASE, comments, VALUES, standard DISTINCT FROM, OFFSET/FETCH, unqualified object names) |
| `Internal/DataProvider/Access/AccessLibRedSqlOptimizer.cs` | LibRed optimizer (own convert visitor, no EXISTS/IN rewrite) |
| `Internal/DataProvider/Access/AccessSqlExpressionConvertVisitor.cs` | Expression rewrites (functions, LIKE, COALESCE->IIF with NULL-strip, casts, bitwise incl. BXOR) ; `SupportsNullIf = false` ; second-resolution interval lowering (`DateDiff`/`DateAdd`, null guard, no ticks / shifts unless `IsTickArithmeticSupported`) |
| `Internal/DataProvider/Access/AccessLibRedSqlExpressionConvertVisitor.cs` | LibRed visitor: millisecond intervals, `DateDiff_Big`, tick arithmetic, REPLACE-based LIKE escape, DISTINCT negated sort keys |
| `Internal/DataProvider/Access/AccessDmlService.cs` | `BuildCommandScenario` (identity select, truncate identity reset) and table-not-found exception detection (OLE DB, ODBC, LibRed) |
| `Internal/DataProvider/Access/AccessSchemaProviderBase.cs` | Shared schema provider base ; data-type map |
| `Internal/DataProvider/Access/AccessOleDbSchemaProvider.cs` | OLE DB schema introspection (`ExecuteOnNewConnection` workaround) |
| `Internal/DataProvider/Access/AccessODBCSchemaProvider.cs` | ODBC schema introspection |
| `Internal/DataProvider/Access/AccessLibRedSchemaProvider.cs` | LibRed schema introspection (types, tables, columns, PK, FK, stored queries) |
| `Internal/DataProvider/Access/Translation/AccessMemberTranslator.cs` | ACE/base member translations ; whitespace-only TrimStart/TrimEnd (PR #5515) ; IsNullOrWhiteSpace via LTRIM ; GUID null-guard IIF ; Join no-separator branch ; virtual `Power` ; nested window-translator override |
| `Internal/DataProvider/Access/Translation/AccessJetMemberTranslator.cs` | JET override (no REPLACE) |
| `Internal/DataProvider/Access/Translation/AccessLibRedMemberTranslator.cs` | LibRed member translator (aggregate DISTINCT, window functions, date, string, UTC now) |
| `Internal/DataProvider/Access/AccessSpecificQueryable.cs` | Internal implementation of `IAccessSpecificQueryable<T>` |
| `Internal/DataProvider/Access/AccessSpecificTable.cs` | Internal implementation of `IAccessSpecificTable<T>` |
| `DataProvider/Access/AccessHints.cs` | `WITH OWNERACCESS OPTION` hint |
| `DataProvider/Access/AccessSpecificExtensions.cs` | `AsAccess<T>` extension methods |
| `DataProvider/Access/IAccessSpecificQueryable.cs` | Public marker interface |
| `DataProvider/Access/IAccessSpecificTable.cs` | Public marker interface |
| `DataProvider/Access/AccessFactory.cs` | Configuration-driven factory (maps LibRed assembly) |

<details><summary>Coverage</summary>

- Tier 1 (visited / total): 11 / 11
- Tier 2 (visited / total): 21 / 21 (100%)
- Tier 3 (skipped, logged): 0

Read (prior run -- delta sha 4a478ff14):
- `AccessDataProvider.cs` -- no structural changes
- `AccessMappingSchema.cs` -- no structural changes
- `Translation/AccessMemberTranslator.cs` -- PR #5467 explicit `TranslateNow`/`TranslateServerNow`/`TranslateZonedNow` (all emit `Now`); PR #5517 `TranslateDateTimeTruncationToDate` emits `CAST(expr AS Date)`; non-zero precision `TranslateRoundAwayFromZero` implementation visible.

Read (this run -- delta sha 2e67bafc9):
- `AccessMappingSchema.cs` -- PR #5520 / issue #5519: four `SetConvertExpression` string-parser converters (`decimal.Parse`, `float.Parse`, `double.Parse`, `v == "-1"`) now carry `conversionType: ConversionType.FromDatabase`; added explanatory comment block (lines 44-53) documenting the write-side parameter-prep hazard that motivated the change; pragma block extended to include `RS0030` for the banned `Parse` overloads.
- `Translation/AccessMemberTranslator.cs` -- PR #5515: `AccessStringMemberTranslator` gained `TranslateTrimStart` and `TranslateTrimEnd` overrides (lines 352-366); both return `null` when `trimChars != null` (custom char-set trim unsupported on Access); whitespace-only trim delegates to `StringMemberTranslatorBase`. No other structural changes.

Read (this run -- delta sha b3340aa9):
- `AccessOptions.cs` -- no structural changes; same single `BulkCopyType` property and `DataProviderOptions<AccessOptions>` base.
- `AccessDataProvider.cs` -- additional `SqlProviderFlags` now documented: `IsSubQueryOrderBySupported = false`, `IsUnionAllOrderBySupported = true`, `DefaultNullsOrdering = NullsDefaultOrdering.Smallest`, `IsDistinctSetOperationsSupported = false`, `IsOrderByAggregateSubquerySupported = false`, `CalculateSupportedCorrelatedLevelWithAggregateQueries = true`, `DefaultMultiQueryIsolationLevel = IsolationLevel.Unspecified`, `SupportsPredicatesComparison = true`, `IsUpdateFromSupported = false`, `AcceptsTakeAsParameter = false`, `IsSupportsJoinWithoutCondition = false`; all added to SqlProviderFlags section.
- `AccessProviderDetector.cs` -- no structural changes; detection logic unchanged.
- `AccessSqlExpressionConvertVisitor.cs` -- `SupportsNullIf = false` override added (prevents NULLIF emission); `ConvertCoalesce` now calls `RemoveNullValues` before IIF folding (issue #5531 fix, prevents `Coalesce(x, NULL)` -> `IIF(x IS NULL, NULL, x)` no-op round-trip); `ConvertSearchStringPredicate` uses `SqlSearchCondition` with `canBeUnknown: null`; `ConvertConversion` uses `ParametersNullabilityType.NotNullable` for type-cast function calls.
- `Translation/AccessMemberTranslator.cs` -- `GuidMemberTranslator.TranslateGuildToString` now wraps result in explicit `IIF(IsNull(g), NULL, LCase(Mid(CStr(g), 2, 36)))` null-guard (Access `CStr(NULL)` throws at ODBC layer; Jet/ACE SQL IIF short-circuits so false branch is skipped when predicate is true); `AccessStringMemberTranslator.TranslateIsNullOrWhiteSpace` added (emits `{v} IS NULL OR LTRIM({v}) = ''` using Access space-only LTRIM); `TranslateDateTimeTruncationToTime` delegates to `TimeValue(expr)` (confirms existing INDEX.md claim).

Read (this run -- delta sha 36ee4f82f):
- `AccessDataProvider.cs` -- new `SqlProviderFlags.IsUpsertWithMergeLoweringSupported = false` (`AccessDataProvider.cs:43-45`), part of a cross-provider Upsert-with-merge-lowering capability (same flag also `false` on MySQL, PostgreSQL, SAP HANA, SQLite, SqlCe, SQL Server); gated in `UpsertBuilder.cs:262` via `ErrorHelper.Error_Upsert_MergeLowering_NotSupported`); this insertion shifted the constructor's `SqlProviderFlags` block to lines 37-67, the `IsParameterOrderDependent` comment to lines 52-55, and the OLE DB/ODBC `Decimal`/`VarNumeric` -> `AnsiString` branches in `SetParameterType` to lines 201-202 / 237-240 -- citations updated accordingly. No other structural changes.
- `Translation/AccessMemberTranslator.cs` -- `TranslateStringJoin` now branches on `withoutSeparator`: plain `ConfigureConcat(wrapByCoalesce: true)` when there's no separator, `ConfigureConcatWsEmulation` (unchanged Mid-based emulation) otherwise -- previously only the separator path was documented. Confirmed nested `AccessWindowFunctionsMemberTranslator : WindowFunctionsMemberTranslator` (`IsWindowFunctionsSupported => false`, lines 458-466), not previously called out. While verifying `TranslateRoundToEven` (unchanged logic, re-read in full per Tier-2 scan), found the `isEven` predicate at line 239 compares against the literal `2` instead of `0`, contradicting both the adjacent source comment and this file's prior "Round (banker's)" claim -- claim corrected in place, discrepancy logged as Known issues / debt item 8 and flagged via AUDIT-NOTE. Also corrected stale citations discovered during the full re-read: `LPad` (`352-367` -> `368-383`) and `Aggregates`/`AccessAggregateFunctionsMemberTranslator` (`405-409` -> `452-456`), both drifted from earlier additive PRs (#5515 etc.) that were never reflected in these two citations.

Read (this run -- delta):
- `DataProvider/Access/AccessSpecificExtensions.cs` -- no behavioral change found: `AsAccess<T>` overloads for `ITable<T>` and `IQueryable<T>` unchanged in shape.
- `Internal/DataProvider/Access/AccessSqlBuilderBase.cs` -- `RequiresUniqueRootColumnNames => true` (#5599 / #5657); NULL-literal typization now uses the stored `DataType` default rather than the model CLR type; `BuildSqlParameterCastExpression` override renders `CVar`/`CSng` and passes non-query parameters through as literals; `TryConvertParameterToSql`/`BuildValue` force sub-second `DateTime` to parameters; dialect citations shifted and refreshed.
- `Internal/DataProvider/Access/AccessSqlExpressionConvertVisitor.cs` -- large addition: second-resolution interval lowering (`FinestDateUnit`, `IntervalResolution`, `CanLowerIntervalPart`, `ElapsedTicks` = null, `CanMeasureDifferenceInTicks` = false, `CanLowerIntervalShift` = false, `LowerTemporalArithmetic` = null, `TruncateDivide` via `Fix`, `ShiftDate`, `CountDateBoundaries`, null-guarded `LowerIntervalPart`); LIKE, search-string, coalesce, function, conversion and binary rewrites unchanged in behavior with shifted line numbers.
- `Internal/DataProvider/Access/AccessOleDbSchemaProvider.cs` -- re-read in full: `ExecuteOnNewConnection` skips when a transaction is active or the connection is external; `GetProcedureSchemaExecutesProcedure = true`; identity flag now at line 139, AV comment at 53-55; no change to the OLE DB / ODBC divergence matrix.
- `Internal/DataProvider/Access/Translation/AccessMemberTranslator.cs` -- no behavioral change; line numbers shifted by about -2 from the date section onward and citations refreshed; `isEven` literal `2` issue (item 8) still present, now at line 237.

Read (this run -- delta sha 89b5ce162):
- `Internal/DataProvider/Access/AccessSqlExpressionConvertVisitor.cs` -- new `ConvertDefaultValue` override (lines 455-458) raising default dates to 0100-01-01 via `RaiseDefaultDate`; all later citations (`ConvertSqlFunction`, `ConvertConversion`, `ConvertSqlBinaryExpression`, bitwise) shifted by +6 lines and refreshed. No other change.
- `Internal/SqlProvider/SqlExpressionConvertVisitor.cs` (cross-area, helper only) -- `RaiseDefaultDate` at line 2071.

Read (this run -- delta):
- `Internal/DataProvider/Access/AccessDmlService.cs` -- new `BuildCommandScenario` override (`:19-39`): truncate-with-reset becomes `PerFieldResetScenario` of per-identity-field `ALTER TABLE ... ALTER COLUMN ... COUNTER(1, 1)` raw statements, `NeedsIdentity` statements become `IdentitySelectScenario` over a `long` `@@IDENTITY` expression, else `base`. `IsTableNotFoundExceptionCore` unchanged. No upsert logic added.
- `Internal/DataProvider/Access/AccessSqlBuilderBase.cs` -- `CommandCount` / `BuildCommand` overrides (identity select, truncate reset) removed, now served by the DML service scenario; `BuildSqlParameterCastExpression` reads parameter values via `RenderContext.EvaluationContext` instead of `OptimizationContext.EvaluationContext`; all file citations shifted by about -29 and refreshed.
- `Internal/DataProvider/Access/AccessDataProvider.cs` -- `CreateDmlService` returns `AccessDmlService` (`:102`); ODBC `SetParameterType` adds `Text`/`NText` -> `OdbcType.Text`/`NText` and `DateTime2` -> `DbType.DateTime`; `SqlProviderFlags` unchanged (block now `:37-67`).
- `Internal/DataProvider/Access/AccessSqlExpressionConvertVisitor.cs` -- new boolean ORDER BY key handling (`VisitSqlOrderByClause`/`VisitSqlOrderByItem`/`VisitSqlWindowOrderItem`, `IsBooleanSortKey`, `ToSortKey`, `:538-596`, #6203); earlier citations unchanged.

Read (this run -- delta, sha 50e1a763f, previous cursor 1732302e2):
- `DataProvider/Access/AccessProvider.cs` -- new `LibRed` enum member with doc remarks (prerelease package, .NET 10+, no lock file).
- `DataProvider/Access/AccessFactory.cs` -- `LibRedProviderAdapter.AssemblyName` maps to `AccessProvider.LibRed`.
- `DataProvider/Access/AccessTools.cs` -- new `CreateDatabase(name, AccessProvider, deleteIfExists, version)` and `DropDatabase(name, AccessProvider, extension)` overloads backed by `LibRedProviderAdapter`.
- `DataProvider/Access/IAccessSpecificQueryable.cs`, `DataProvider/Access/IAccessSpecificTable.cs` -- 2 files, interface bodies rewritten as semicolon declarations, no behavior change.
- `Internal/DataProvider/Access/AccessDataProvider.cs` -- fifth concrete provider `AccessLibRedDataProvider`; `IsParameterOrderDependent = provider != LibRed`; `IsNestedJoinsSupported = false`; LibRed flag override block; LibRed char-field type name, bool parameter normalization, `SetParameterType` ODBC branch scoped, builder / schema / optimizer / translator / mapping dispatch, parameter normalizer now Noop for ODBC only.
- `Internal/DataProvider/Access/AccessDmlService.cs` -- LibRed table-not-found detection (`SqlBindException`, `InvalidOperationException` wording across LibRed alpha / beta, `IsMissingTableMessage`).
- `Internal/DataProvider/Access/AccessLibRedSchemaProvider.cs` (new) -- LibRed schema provider, about 248 lines.
- `Internal/DataProvider/Access/AccessLibRedSqlBuilder.cs` (new) -- LibRed SQL builder (CASE, comments, VALUES, IS DISTINCT FROM, OFFSET/FETCH, unqualified names).
- `Internal/DataProvider/Access/AccessLibRedSqlExpressionConvertVisitor.cs` (new) -- millisecond interval profile, `DateDiff_Big`, REPLACE-based LIKE escaping.
- `Internal/DataProvider/Access/AccessLibRedSqlOptimizer.cs` (new) -- LibRed optimizer, no-op `CorrectExistsAndIn`.
- `Internal/DataProvider/Access/AccessMappingSchema.cs` -- new nested `LibRedMappingSchema` with OLE DB-style GUID literal.
- `Internal/DataProvider/Access/AccessProviderAdapter.cs` -- LibRed adapter instance, constructor and `GetInstance` arm.
- `Internal/DataProvider/Access/AccessProviderDetector.cs` -- LibRed provider lazy instance, detection by `ProviderName` and by configuration name containing `LibRed`, `IsLibRed` helper, `CreateConnection` LibRed arm.
- `Internal/DataProvider/Access/AccessSqlBuilderBase.cs` -- `^` right-nested and negated-power parenthesization, `BuildUpdateClause` rewrites at the recorded `FROM` position instead of index 0, `IsCaseExpressionSupported` / `IsCommentSupported` virtual hooks.
- `Internal/DataProvider/Access/AccessSqlExpressionConvertVisitor.cs` -- `IsTickArithmeticSupported` virtual gating `ElapsedTicks` / `LowerTemporalArithmetic`, `DatePartName` made `protected virtual`, `CanNegateSortKeyUnderDistinct` virtual in boolean sort-key flip, `BXOR` mapping for C# XOR, `MOD` precedence now `Multiplicative`, bitwise-NOT expression carries explicit precedence.
- `Internal/DataProvider/Access/AccessSqlOptimizer.cs` -- `CorrectExistsAndIn` made `protected virtual`.
- `Internal/DataProvider/Access/Translation/AccessLibRedMemberTranslator.cs` (new) -- LibRed translator, about 190 lines.
- `Internal/DataProvider/Access/Translation/AccessMemberTranslator.cs` -- virtual `Power` helper used by `Pow` and precision rounding; citations after line 213 shifted by +7; `isEven` literal `2` defect (item 8) still present, now at line 244.

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Internal/DataProvider/Access/AccessDataProvider.cs` (M) -- read in full diff: `IsAccessBuggyLeftJoinConstantNullability` now `provider != AccessProvider.LibRed` (was `true`); new `IsFromRequiredForSubQueryColumn = provider != AccessProvider.LibRed`.
- `Internal/DataProvider/Access/Translation/AccessMemberTranslator.cs` (M) -- read in full diff and file: removed the `TranslateDateTimeOffsetDatePart` override (identical to the base default); all citations in Member translation and Known issues re-pointed (-5 lines below DatePart).

</details>
