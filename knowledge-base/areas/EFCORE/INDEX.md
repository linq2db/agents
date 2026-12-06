---
area: EFCORE
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
coverage_tier_1: 1/2
coverage_tier_2: 24/24
---

# EFCORE

EFCore companion library. Single source tree compiled to three NuGet packages (`linq2db.EntityFrameworkCore`) -- one per EF major version (EF 3.1, 10, 11; the EF8 and EF9 projects were removed and EF11 added in the delta to 50e1a763). Provides linq2db SQL generation, bulk-copy, DML, and LINQ extensions as a drop-in complement to an existing `DbContext`.

## Multi-EF compilation strategy

Three `.csproj` files share one `.props` file (`LinqToDB.EntityFrameworkCore.props`) and all source files. Each csproj defines a `DefineConstants` symbol that gates per-EF API differences. Since the EF11 delta, each project defines its own `EFnn` symbol plus every `EFnn_OR_GREATER` it satisfies (`EF10` project: `EF10;EF10_OR_GREATER`, `EF11` project: `EF11;EF10_OR_GREATER`); source uses the `_OR_GREATER` form for a capability that arrived in a version and stayed, so a new EF version is a token in a csproj rather than an edit to every `#if` (convention documented in a comment in `LinqToDB.EntityFrameworkCore.props`, mirrored in `Tests.EntityFrameworkCore.props`).

| csproj | Symbol | TargetFrameworks | EF version |
|---|---|---|---|
| `.EF3.csproj` | `EF31` | `netstandard2.0;net462` | EF Core 3.1 |
| `.EF10.csproj` | `EF10`, `EF10_OR_GREATER` | `net10.0` | EF Core 10 |
| `.EF11.csproj` | `EF11`, `EF10_OR_GREATER` | `net11.0` | EF Core 11 (renamed from `.EF8.csproj`, version props `EF11Version`/`EF11BaselineVersion`) |

Removed in the delta: `.EF8.csproj` (symbol `EF8`, `net8.0`) and `.EF9.csproj` (symbol `EF9`, `net8.0`, pinned `Microsoft.EntityFrameworkCore.Relational` 9.0.0). Consequently `#if !EF31 && !EF8` guards collapsed to `#if !EF31`, and the `EF8`/`EF9` distinctions in the divergence list below are historical -- "EF8+" now effectively means EF10/EF11. PublicAPI baselines moved accordingly: `PublicAPI/net8.0` and `net9.0` removed, `PublicAPI/net11.0` added (former net9.0 Shipped content plus the `IgnoreQueryFiltersByKeyMethodInfo` entry; the former `LinqToDB.Compat` net9.0 Unshipped file now lives here too).

All three reference `LinqToDB.csproj` (project reference, `PrivateAssets="contentfiles;build"` in the shared `.props`) plus `Microsoft.EntityFrameworkCore.Relational` (package reference, version from `Directory.Build.props`). The shared `.props` also wires up `PublicAPI/PublicAPI.*.txt` as `AdditionalFiles` for the Roslyn API-compat analyzer. `NoWarn=EF1001` suppresses warnings about use of EF internal APIs.

Per-EF branches appear throughout the source as `#if EF31 ... #else ... #endif` blocks. The most significant divergences:
- `ReflectionMethods.cs`: `FromSqlOnQueryableMethodInfo` (EF31 only), `GetServiceProviderHashCode` return type (`long` in EF31, `int` later), `AsSplitQueryMethodInfo`/`AsSingleQueryMethodInfo` absent in EF31, `ShouldUseSameServiceProvider` absent in EF31, `IgnoreQueryFiltersByKeyMethodInfo` (`#if EF10_OR_GREATER`, i.e. EF10 and EF11) reflecting the keyed `IgnoreQueryFilters(IReadOnlyCollection<string>)` overload.
- `EFCoreMetadataReader.cs`: `GetAttributes(Type)` uses `et.GetTableName()` directly in EF31 vs `StoreObjectIdentifier.Create` in EF8+; `FindDiscriminatorProperty()` vs `GetDiscriminatorProperty()`; annotation provider type is `IMigrationsAnnotationProvider` (EF31) vs `IRelationalAnnotationProvider` (EF8+); `IDiagnosticsLogger` and `DatabaseDependencies` injected only in EF8+; multi-filter via `et.GetDeclaredQueryFilters()` used under `EF10_OR_GREATER`, each named filter's `queryFilter.Key` threaded into `QueryFilterAttribute.FilterKey` (`null` for the single un-keyed EF31 filter); many-to-many skip navigation support (`#if !EF31` throughout `EFCoreMetadataReader.ManyToMany.cs`).
- `LinqToDBForEFToolsDataConnection.cs`: change-tracker snap uses `in Snapshot.Empty` under `#if !EF31` (previously `!EF31 && !EF8`) vs `in ValueBuffer.Empty` (EF31); passed by `in`.
- `TransformExpressionVisitor.cs`: `QueryRootExpression`-based dispatch (EF8+) handles `FromSqlQueryRootExpression`, temporal table root expressions; EF31 falls through to `VisitConstant`/`FromSqlOnQueryable`; `EF10_OR_GREATER` adds a keyed-filter-removal branch (`IgnoreQueryFiltersByKeyMethodInfo` -> `Methods.LinqToDB.IgnoreFiltersByKey`).

## Key types

### Public entry-point: `LinqToDBForEFTools` (partial class, 5 files)

`LinqToDBForEFTools.cs` -- static partial class. Initialized once via `Lazy<bool> _initialized`. Initialization (`InitializeInternal`) does two things: calls `InitializeMapping()` (maps `DbFunctions.Like` -> `Sql.Like`) and installs `LinqExtensions.ProcessSourceQueryable` -- a delegate that intercepts any EF `IQueryable` that is not already a `IQueryProviderAsync` and reroutes it through a new linq2db `ExpressionQuery` attached to a fresh `LinqToDBForEFToolsDataConnection`. Also sets `LinqExtensions.ExtensionsAdapter = new LinqToDBExtensionsAdapter()`.

Static `Implementation` property (type `ILinqToDBForEFTools`) is the strategy object. Default is `LinqToDBForEFToolsImplDefault`. Setting it replaces `_metadataReaders` with a new table and clears `_mappingSchemas`.

Caches (process-wide, statics on `LinqToDBForEFTools`):
- `_metadataReaders`: `ConditionalWeakTable<IModel, IMetadataReader>` (weak-keyed so a cached reader never keeps its model alive; models defeating EF model caching, e.g. `EnableServiceProviderCaching(false)`, no longer leak one entry per `DbContext`). Reassigned instead of `Clear()` because `ConditionalWeakTable.Clear()` is absent on netstandard2.0/net462. `GetMetadataReader` does not cache a null reader.
- `_mappingSchemas`: `ConcurrentDictionary<(ModelKey, ServiceKey, DataOptions?, Tracking), MappingSchema>`. The accessor-based `GetMappingSchema` overload, when `accessor` is a `DbContext`, keys on EF's `IModelCacheKeyFactory` key plus `GetServiceKey(context)` (EF's `DbContextOptions` content equality with the application service provider stripped; on EF31 a reproduced extension-type/hash tuple) plus `EnableChangeTracker`, so DbContexts of one model share one `MappingSchema` (and `ConfigurationID`) and the linq2db query cache does not miss per context. Otherwise it calls `BuildMappingSchema` directly. `ClearCaches()` resets both.
- Implicit contexts created by the `ProcessSourceQueryable` hook, `ToLinqToDB`, `GetTable<T>(DbContext)` and `ToLinqToDBTable` set `CloseAfterUse = true` (#5364) so the EF connection is released per command instead of held until a dispose that never happens.

Two public `GetMappingSchema` overloads on `LinqToDBForEFTools`:
- `GetMappingSchema(IModel, IInfrastructure<IServiceProvider>?, DataOptions?)` -- extracts `IValueConverterSelector` and `IRelationalTypeMappingSource` from the accessor, then delegates to `Implementation.GetMappingSchema`. Used when the EF service provider is available (e.g. inside `CreateLinqToDBConnection`).
- `GetMappingSchema(IModel, IRelationalTypeMappingSource?, IValueConverterSelector?, DataOptions?)` -- takes explicit service instances; calls `GetMetadataReader(model, null)` (no accessor). Used in `EFCoreMetadataReader` itself and from test paths where services are pre-extracted.

Per-partial responsibilities:
- `LinqToDBForEFTools.cs` -- core: `Initialize`, `Implementation`, `GetMetadataReader`, `GetEFProviderInfo`, `GetDataProvider`, `GetMappingSchema`, `TransformExpression`, `CreateLinqToDBConnection`, `CreateLinqToDBContext`, `CreateLinqToDBConnectionDetached`, `ToLinqToDB`, `GetCurrentContext`, `EnableChangeTracker`.
- `LinqToDBForEFTools.ContextExtensions.cs` -- `BulkCopy`/`BulkCopyAsync` on `DbContext`, `Into<T>`, `GetTable<T>`, `GetLinqToDBOptions`, `GetDbContextOptions`.
- `LinqToDBForEFTools.ContextOptionsBuilderExtensions.cs` -- `UseLinqToDB` on `DbContextOptionsBuilder` (installs `LinqToDBOptionsExtension`).
- `LinqToDBForEFTools.Extensions.cs` -- `ToLinqToDBTable` on `DbSet<T>`.
- `LinqToDBForEFTools.Mapping.cs` -- `InitializeMapping`: maps `DbFunctions.Like`.

### Interface: `ILinqToDBForEFTools`

Extensibility seam. Key methods: `GetDataProvider`, `CreateMetadataReader`, `GetMappingSchema`/`CreateMappingSchema`, `TransformExpression`, `GetCurrentContext(IQueryable)`, `ExtractConnectionInfo`, `ExtractModel`, `CreateLogger`, `LogConnectionTrace`.

### Default implementation: `LinqToDBForEFToolsImplDefault`

`public class`, virtualizable throughout. Caches:
- `_knownProviders`: `ConcurrentDictionary<ProviderKey, IDataProvider>` keyed on `(providerName, connectionString)`. `ProviderKey.Equals` now compares `obj.GetType() != typeof(ProviderKey)` (was `GetType()`).
- `_schemaCache`: `MemoryCache` (1-hour sliding expiration) keyed on `(DataOptions, IModel, IRelationalTypeMappingSource, IMetadataReader, IValueConverterSelector, EnableChangeTracker)`.

Provider detection chain: `GetDataProvider` checks `DataOptions.ConnectionOptions.DataProvider` first (explicit override), then `ProviderName` string, then `GetLinqToDBProviderInfo` (three sources merged via `LinqToDBProviderInfo.Merge`).

EF provider name -> linq2db `ProviderName` mapping: SqlServer, Pomelo/Devart MySql, Npgsql/Devart PostgreSQL, Sqlite/Devart, Firebird, IBM DB2LUW, Devart Oracle, Jet (Access), SqlServerCompact (SqlCe). Not supported (documented TODO): Informix, SAP HANA, Sybase, ClickHouse.

`GetDataProvider` keys `_knownProviders` on `(ProviderName, connection string)`; when the EF options carry no connection string (DbDataSource / externally supplied connection) it falls back to `connectionInfo.Connection?.ConnectionString` then `connectionInfo.Transaction?.Connection?.ConnectionString`, so different servers of one provider family no longer share one detected dialect. `TransformExpression` rents its `TransformExpressionVisitor` from `TransformExpressionVisitor.Pool`.

`CreateLinqToDBDataProvider` dispatches on `LinqToDBProviderInfo.ProviderName`. SQL Server always uses `Microsoft.Data.SqlClient`; SQLite resolves to `SQLiteProvider.Microsoft`. Default SQL Server / PostgreSQL versions are `AutoDetect`. Added version cases: `SqlServerVersion.v2025` (`ProviderName.SqlServer2025`), `PostgreSQLVersion.v18` (`ProviderName.PostgreSQL18`), `PostgreSQLVersion.v19` (`ProviderName.PostgreSQL19`), `FirebirdVersion.v4`/`v5`, `MySqlVersion.MariaDB10` (routes to `MySqlProvider.MySqlConnector`), `PostgreSQLVersion.v11`/`v12` (`ProviderName.PostgreSQL11`/`PostgreSQL12`). `GetLinqToDBProviderInfo` also maps `Microting.EntityFrameworkCore.MySql` (Pomelo fork, renamed assembly) to `ProviderName.MySql`.

`DefineConvertors` / `CreateMappingSchema`: iterates all EF entity CLR types, uses `IValueConverterSelector.Select` to import EF value converters into `MappingSchema`. Npgsql enum label mappings get special treatment.

`EnableChangeTracker` is a virtual instance property on `LinqToDBForEFToolsImplDefault` (default `true`); the static `LinqToDBForEFTools.EnableChangeTracker` delegates to `Implementation.EnableChangeTracker`.

### Metadata bridge: `EFCoreMetadataReader` (partial class -- main + ManyToMany)

`internal sealed partial class`, implements `IMetadataReader`. Bridges EF `IModel` into linq2db's `MappingAttribute` model.

`GetAttributes(Type)`: emits `TableAttribute`, `QueryFilterAttribute` (EF `GetQueryFilter()` / `GetDeclaredQueryFilters()` for EF10+ -- each EF10+ named filter's `queryFilter.Key` carried onto `QueryFilterAttribute.FilterKey`, `null` for the single un-keyed EF31 filter), `InheritanceMappingAttribute`. For EF8+, when `type` is an `EfJoinTable<,,>` marker, returns only a `TableAttribute` for the join entity's store object -- bypasses normal entity lookup. Query filter rewrite replaces `DbContext`-typed sub-expressions. Falls back to `[Table]` annotation if entity not in model. EF8+: table-name resolution goes through private `GetStoreObjectIdentifier(IEntityType)` (`EFCoreMetadataReader.cs:643`), which tries `StoreObjectType.Table` then falls back to `StoreObjectType.View` (handles view-mapped entities).

`GetAttributes(Type, MemberInfo)`: emits `ColumnAttribute`, identity detection, `ValueConverterAttribute` (to/from-provider lambdas pass through `InlineConverterCalls`, see below), `AssociationAttribute` from EF navigation FKs. For EF8+, also emits `AssociationAttribute` with `QueryExpression` for many-to-many skip navigations (`GetSkipNavigations()`) via `BuildManyToManyQueryExpression`. For `EfJoinTable<,,>` marker types, delegates to `BuildJoinColumnAttribute` for `DynamicColumnInfo` members. `HasSpanTypes`/`IsSpan` guard skips `Span<T>`/`ReadOnlySpan<T>` members. `ConvertToExpressionAttribute` serializes EF `SqlExpression` trees to linq2db `{0}`/`{1}` placeholders; `UnwrapConverted` strips a top-level COALESCE null-guard wrapper before serialization. Special Npgsql `PgBinaryExpression` operator-type mapping. `Sql.FunctionAttribute` emission via `IModel.GetDbFunctions()` and `[DbFunctionAttribute]`. The nested `SqlTransparentExpression` (now `#if !EF31`, since EF8 is gone) compares with `obj.GetType() != typeof(SqlTransparentExpression)` in `Equals`.

Converter-call inlining (`InlineConverterCalls`, `DelegatesCompileTheirExpressions` in `EFCoreMetadataReader.cs`): a `T?` EF converter is often written by delegating to the `T` converter's compiled delegate (`v => v != null ? (T?)plain.ConvertToProvider(v.Value) : null`). The delegate is opaque to linq2db, so two columns carrying the same conversion could not be recognised as stored alike and were refused in SQL. The helper rewrites `(X)converterField.ConvertToProvider/ConvertFromProvider((object)arg)` into the target converter's own `ConvertToProviderExpression`/`ConvertFromProviderExpression` body, recursively, when all of these hold: the argument is a boxed non-nullable value type, the converter instance is read from the closure via `ExpressionEvaluator.TryEvaluateCapturedValue` (nothing is executed), the target's delegates are compiled from its expressions (`DelegatesCompileTheirExpressions` -- a subclass overriding any of `ConvertToProvider`/`ConvertFromProvider`/`...Typed`/`...Expression` outside EF's `ValueConverter` and `ValueConverter<,>` blocks it), parameter and return types line up, no cycle (`HashSet<EfValueConverter>`), and argument evaluation order is preserved (argument is duplicable -- parameter, constant, `.Value` of a nullable, plain convert -- or the target reads its parameter exactly once and first). Otherwise the call is left as written.

`GetDynamicColumns(Type)`: for EF8+, when `type` is an `EfJoinTable<,,>` marker, returns `DynamicColumnInfo` entries for all FK properties of both sides; otherwise returns empty.

Constructor (EF8+): the `_logger` is no longer resolved from the context (its `IInterceptors` would pin the application service provider in this process-lifetime reader); it is built from parts as `new DiagnosticsLogger<DbLoggerCategory.Query>(ILoggerFactory, ILoggingOptions, DiagnosticSource, LoggingDefinitions, new NullDbContextLogger())`. The field `_databaseDependencies` was replaced by `_methodCallTranslatorProvider` (`IMethodCallTranslatorProvider?`), initialised from `_dependencies?.MethodCallTranslatorProvider`. Only when that provider is Pomelo `MySqlMethodCallTranslatorProvider` (Pomelo #1801: its translators read a `QueryCompilationContext` that Pomelo sets and clears on the scoped instance) the constructor creates a private instance via `ActivatorUtilities.CreateInstance(accessor.Instance, providerType)` and sets its `QueryCompilationContext` property once, from `accessor.GetService<DatabaseDependencies>().QueryCompilationContextFactory.Create(false)`, while the `DbContext` is alive (throws `InvalidOperationException` if the property is missing). The former lazy per-call workaround in `GetDbFunctionFromMethodCall` (set the property on the shared scoped provider when null) is removed; translation now always calls `_methodCallTranslatorProvider.Translate(...)`.

`GetObjectID()` returns a composite hash of injected service instances (used as `MappingSchema` cache key).

### Many-to-many support: `EfJoinTable<TThis, TOther, TJoin>` + `EFCoreMetadataReader.ManyToMany.cs`

EF8+ only (`#if !EF31`). EF models many-to-many relationships through a hidden join entity (often `Dictionary<string, object>` for implicit relationships). The `EfJoinTable<TThis, TOther, TJoin>` marker (`Internal/EfJoinTable.cs`) creates a distinct CLR type per relationship -- necessary because EF's implicit join entity shares a single CLR type across all implicit M:N relationships.

`EfJoinTable<TThis, TOther, TJoin>`: `internal sealed class` with a single `[DynamicColumnsStore] IDictionary<string, object> Values` property. The three generic parameters are: declaring-side entity, target-side entity, EF join CLR type (discriminator). No mapped members -- all columns come from `GetDynamicColumns`.

`EFCoreMetadataReader.ManyToMany.cs` partial adds:
- `ManyToManyJoinInfo` -- nested sealed class holding `JoinEntityType`, `ThisForeignKey`, `OtherForeignKey` from a resolved `ISkipNavigation`.
- `_manyToManyJoins`: `ConcurrentDictionary<Type, ManyToManyJoinInfo?>` cache keyed on the marker CLR type.
- `ResolveManyToManyJoin(Type)`: checks if `type` is `EfJoinTable<,,>`, extracts generic args, walks `GetSkipNavigations()` on the entity to find a matching `ISkipNavigation`. Throws `LinqToDBException` if two *different* join entities have the same CLR type (ambiguous implicit joins). Returns `null` if no match.
- `BuildJoinColumnAttribute(ManyToManyJoinInfo, string)`: looks up a property by name in `ThisForeignKey.Properties` then `OtherForeignKey.Properties`, resolves `DataType` from `RelationalTypeMapping`, emits `ColumnAttribute`.
- `BuildManyToManyQueryExpression(IEntityType, ISkipNavigation)`: builds the association lambda navigating from source through join table to target entities. Uses `Methods.LinqToDB.GetTable`, `Methods.Queryable.Where`, `Methods.Queryable.SelectManySimple`.
- `BuildJoinPredicate(ParameterExpression, ParameterExpression, IForeignKey)`: builds composite equality predicate matching principal key members against FK columns; uses `Sql.Property<T>` (via `BuildSqlProperty`) for shadow/field-mapped keys that have no CLR `PropertyInfo`.

### Query interception: `LinqToDBForEFQueryProvider<T>`

Implements `IAsyncQueryProvider` (EF), `IQueryProviderAsync` (linq2db), `IQueryable<T>`, `IAsyncEnumerable<T>`, `IExpressionQuery`. Bridge queryable returned by `ToLinqToDB<T>()`. Creates a linq2db `ExpressionQuery<T>` via `Internals.CreateExpressionQueryInstance<T>`; delegates `IQueryProvider`/`IQueryProviderAsync` calls to it.

### Expression rewriting: `TransformExpressionVisitor`

Extends `ExpressionVisitorBase`. Pooled via `internal static ObjectPool<TransformExpressionVisitor> Pool` (cleanup `Cleanup()`, capacity 100); `ImplDefault.TransformExpression` allocates from it. Entry: `Transform(IDataContext?, IModel?, Expression)`. Key rewrites: `EntityQueryable<T>`/`DbSet<T>` -> `GetTable<T>`; `QueryRootExpression` (EF8+) -> `FromSql<T>` / temporal-table hints; `Include`/`ThenInclude` -> `LoadWith`/`ThenLoad*`; `IgnoreQueryFilters` -> `IgnoreFilters`; `IgnoreQueryFilters(IReadOnlyCollection<string>)` (EF10+ keyed overload, `#if EF10_OR_GREATER`) -> `IgnoreFiltersByKey`, short-circuited to a no-op when the (constant, `[NotParameterized]`) key collection is null/empty; `AsNoTracking*`/`AsTracking` toggle `Tracking`; `TagWith` -> `TagQuery`; `AsSplitQuery`/`AsSingleQuery` (EF8+) stripped; `EF.Property<T>` -> `Sql.Ext.Property<T>`; `[NotParameterized]` params wrapped in `Sql.ToSql`. `CanBeValuatedVisitor` tests client-evaluability.

### Data connection: `LinqToDBForEFToolsDataConnection`

Extends `DataConnection`, implements `IEntityServiceInterceptor`. Registered as a query-expression interceptor (calls `TransformExpression`) and, when `EnableChangeTracker`, as `IEntityServiceInterceptor` (attaches loaded entities to EF's `IStateManager`). `CopyDatabaseProperties()` copies EF's command timeout.

Interceptor cache-key behaviour: the constructor picks between the nested `ExpressionInterceptor` (no longer `sealed`) and a new `sealed DefaultExpressionInterceptor : ExpressionInterceptor, IInterceptorCacheKey` whose `IInterceptorCacheKey.CacheKey` is `null`, so the default interceptor does not vary the linq2db query-cache key. `IsDefaultTransform(transformFunc)` is true when `transformFunc` is null, or equals the static `DefaultTransformFunc` (`LinqToDBForEFTools.TransformExpression`) and the current `LinqToDBForEFTools.Implementation` type does not override `ILinqToDBForEFTools.TransformExpression` (`HasDefaultTransformExpression`, via `GetInterfaceMapEx`, cached per type in `_defaultTransformTypes`). Rationale in source: the default rewrite depends only on the EF model (part of the mapping schema) and DbContext values become parameters, whereas a custom implementation or transform function may depend on more and keeps the default cache-key behaviour. `TypeKey.Equals` now compares `obj.GetType() != typeof(TypeKey)`.

### Options integration: `LinqToDBOptionsExtension` / `LinqToDBContextOptionsBuilder`

`LinqToDBOptionsExtension` implements `IDbContextOptionsExtension`, stores linq2db `DataOptions`. EF8+ `ShouldUseSameServiceProvider(other)` now returns `other is LinqToDBExtensionInfo` (was unconditional `true`; hardening related to #5778). Applied via `UseLinqToDB`. `LinqToDBContextOptionsBuilder` fluent builder (`AddInterceptor`, `AddMappingSchema`, `AddCustomOptions`). `GetLinqToDBOptions(DbContext)` retrieves stored options. `LinqToDBExtensionInfo.LogFragment` uses a C# 13 `field` keyword-backed property (`LinqToDBOptionsExtension.cs:80`) -- informational, no behavioral impact.

### `LinqToDBExtensionsAdapter`

Implements `IExtensionsAdapter`. Plugged into `LinqExtensions.ExtensionsAdapter` during `Initialize()`. Routes linq2db async extension calls through `EntityFrameworkQueryableExtensions` when the source is still an EF queryable.

### Async extension surfaces

- `LinqToDBForEFExtensions` (`...LinqToDB` suffix) -- calls `.ToLinqToDB()` before delegating to `AsyncExtensions`.
- `EFForEFExtensions` (`...EF` suffix) -- delegates directly to `EntityFrameworkQueryableExtensions`.

### DTOs: `EFProviderInfo`, `EFConnectionInfo`, `LinqToDBProviderInfo`

- `EFProviderInfo`: `DbConnection?`, `DbTransaction?`, `DbContext?`, `IDbContextOptions?`.
- `EFConnectionInfo`: `DbConnection?`, `DbTransaction?`, `ConnectionString?`.
- `LinqToDBProviderInfo`: `ProviderName?`, `Version?`; `Merge()` fills nulls.

### Compat shim: `Compat/Polyfills.cs`

`ArgumentNullException.ThrowIfNull` for `NETSTANDARD2_0` / `NETFRAMEWORK`. No-op on modern runtimes.

### `ReflectionMethods`

Cache of reflected `MethodInfo`/`ConstructorInfo` for EF and linq2db methods used in expression rewriting.

## Subsystems

1. **Initialization** -- `LinqToDBForEFTools.InitializeInternal` hooks `LinqExtensions.ProcessSourceQueryable` and sets `ExtensionsAdapter`. Once per app domain via `Lazy<bool>`.
2. **Provider resolution** -- `GetDataProvider` -> `GetLinqToDBProviderInfo` (3-source merge) -> `CreateLinqToDBDataProvider`.
3. **Metadata bridging** -- `EFCoreMetadataReader` translates `IModel` into `MappingAttribute[]`. EF value-converter delegate calls are inlined into converter expressions (`InlineConverterCalls`) so equal conversions compare equal. View-mapped entities via `GetStoreObjectIdentifier` (EF8+); span members skipped; COALESCE wrappers stripped by `UnwrapConverted`. Query filters carry a `FilterKey` (EF10+ named filters, `queryFilter.Key`; `null` pre-EF10). Many-to-many skip navigations emit `AssociationAttribute` with `QueryExpression` via `BuildManyToManyQueryExpression`; join-table markers (`EfJoinTable<,,>`) are materialized as dynamic-column tables. Pomelo MySql DB-function translation uses a private `MySqlMethodCallTranslatorProvider` instance created at reader construction (`_methodCallTranslatorProvider`).
4. **Expression transformation** -- `TransformExpressionVisitor` rewrites EF nodes to linq2db equivalents, including EF10+'s keyed `IgnoreQueryFilters(IReadOnlyCollection<string>)` -> `IgnoreFiltersByKey`.
5. **Change tracking** -- `LinqToDBForEFToolsDataConnection` attaches loaded entities to EF's `IStateManager`. Its default expression interceptor opts out of per-instance query-cache keys (`IInterceptorCacheKey.CacheKey == null`) when neither the transform function nor the `Implementation.TransformExpression` is customised.
6. **Options DI** -- `LinqToDBOptionsExtension` + `LinqToDBContextOptionsBuilder` store `DataOptions` in EF's `DbContextOptions` chain.
7. **Process-lifetime caching** -- weak-keyed metadata readers, shared per-model `MappingSchema` (`_mappingSchemas`), provider cache keyed with connection-string fallback, pooled `TransformExpressionVisitor`; see Key types for keys and retention rationale.
8. **Implicit-context lifetime** -- contexts auto-created for EF queryables set `CloseAfterUse = true` (#5364).
9. **Build / TFM matrix** -- three csproj (EF3, EF10, EF11) sharing sources via `EFnn` / `EFnn_OR_GREATER` symbols.

## Files (Tier 1 / Tier 2)

### Tier 1

| Status | File |
|---|---|
| Visited (on disk) | `Source/LinqToDB.EntityFrameworkCore/LinqToDBForEFTools.cs` |
| Missing (pinned, not on disk) | `LinqToDBForEFExtensions.cs` -- replaced by `LinqToDBForEFExtensions.Async.cs` on disk |

### Tier 2 (all visited -- 24/24)

`EFConnectionInfo.cs`, `EFCoreMetadataReader.cs`, `EFCoreMetadataReader.ManyToMany.cs` (new), `EFForEFExtensions.Async.EF.cs`, `EFProviderInfo.cs`, `ILinqToDBForEFTools.cs`, the `.csproj` files (now EF3, EF10, EF11 -- EF8/EF9 removed, EF11 added by rename of EF8) + `.props`, `LinqToDBContextOptionsBuilder.cs`, `LinqToDBExtensionsAdapter.cs`, `LinqToDBForEFExtensions.Async.cs`, the 5 `LinqToDBForEFTools.*.cs` partials, `LinqToDBForEFToolsDataConnection.cs`, `LinqToDBForEFToolsDataContext.cs`, `LinqToDBForEFToolsException.cs`, `LinqToDBForEFToolsImplDefault.cs`, `LinqToDBProviderInfo.cs`, `Compat/Polyfills.cs`, `Internal/CanBeValuatedVisitor.cs`, `Internal/EfJoinTable.cs` (new), `Internal/LinqToDBForEFQueryProvider.cs`, `Internal/LinqToDBOptionsExtension.cs`, `Internal/ReflectionMethods.cs`, `Internal/TransformExpressionVisitor.cs`.

## Inbound / outbound dependencies

**Inbound:**
- `TESTS-EFCORE` -- all EFCore tests exercise this area directly.
- Application code calling `context.ToLinqToDB()`, `context.BulkCopy()`, `UseLinqToDB()`.

**Outbound (linq2db core):**
- `MAPPING` -- `MappingSchema`, `MappingAttribute` subclasses.
- `METADATA` -- `IMetadataReader` (this area provides an EF-bridging impl).
- `DATA` -- `DataConnection`, `DataContext`, `DataOptions`, `BulkCopyOptions`.
- `LINQ` -- `Internals.CreateExpressionQueryInstance`, `IQueryProviderAsync`, `IExpressionQuery`, `LinqExtensions.ProcessSourceQueryable`/`ExtensionsAdapter`.
- `INTERCEPTORS` -- `IEntityServiceInterceptor`, `IQueryExpressionInterceptor`, `IInterceptorCacheKey` (`LinqToDB.Internal.Interceptors`).
- `EXPR` -- `LinqExtensions`, `IExtensionsAdapter`.
- `PROV-*` -- `CreateLinqToDBDataProvider` calls `SqlServerTools`, `MySqlTools`, `PostgreSQLTools`, `SQLiteTools`, `FirebirdTools`, `DB2Tools`, `OracleTools`, `SqlCeTools`.

## Known issues / debt

- `LinqToDBForEFToolsDataContext` (`DataContext` subclass) constructed but its use-path is commented out -- dead code path.
- `GetCurrentContext(IQueryable)` uses private reflection with explicit EF version fork; fragile across EF internals renames. Guarded by `LinqToDBForEFToolsException`.
- Provider mapping gap: Informix, SAP HANA, Sybase, ClickHouse not handled in `CreateLinqToDBDataProvider` (TODO in source).
- `EFForEFExtensions.Async.EF.cs` returns non-nullable `Task<TSource>` for `MinAsync`/`MaxAsync` while EF returns `Task<TSource?>`; `#pragma disable CS8619` present.
- `LinqToDBOptionsExtension.GetServiceProviderHashCode()` always returns 0 (DI-0308 area; acceptable for current design).
- `NpgsqlEnumTypeMapping` handling in `DefineConvertors` uses type-name strings (Npgsql EFCore not a compile-time dependency).
- `PgBinaryExpression` handling in `EFCoreMetadataReader.ConvertToExpressionAttribute` uses type-name strings; unreachable duplicate `switch(operand)` block (dead code, now at line 1066 after the delta's other edits -- the earlier "line 898" reference is stale). DI-0763 tracks the type-name-string-match smell across lines 315/661/809 (cross-ref GH #4652; line numbers predate the delta). The Pomelo `MySqlMethodCallTranslatorProvider` detection is likewise a type-name string compare.
- DI-0764: `LinqToDBOptionsExtension.ApplyServices` (`:44`) XML doc lacks a `<summary>` wrapper.
- Many-to-many: `ResolveManyToManyJoin` throws `LinqToDBException` for multiple implicit relationships between the same ordered pair that use *different* join entity CLR types -- explicit join entities required in that case.
- Dropping the EF8/EF9 projects removed the `net8.0`-targeted packages from this tree; remaining comments and docs that mention "EF8+" / "EF9" refer to the shared `!EF31` code path, not to a shipped target.

## See also

- [METADATA area INDEX](../METADATA/INDEX.md) -- `IMetadataReader` contract.
- [MAPPING area INDEX](../MAPPING/INDEX.md) -- `MappingSchema` receiving EF-derived attributes.
- [INTERCEPTORS area INDEX](../INTERCEPTORS/INDEX.md) -- `IEntityServiceInterceptor`, `IQueryExpressionInterceptor`.
- [PROV-SQLSERVER area INDEX](../PROV-SQLSERVER/INDEX.md) -- temporal table support.

## Pointers

- Many-to-many association query expression entry: `EFCoreMetadataReader.ManyToMany.cs` -> `BuildManyToManyQueryExpression` -> emitted as `AssociationAttribute.QueryExpression` on skip navigation members.
- Mapping-schema sharing across DbContexts: `LinqToDBForEFTools.GetMappingSchema(IModel, IInfrastructure<IServiceProvider>?, DataOptions?)` -> `_mappingSchemas` / `GetServiceKey` / `BuildMappingSchema`.
- Converter delegate inlining: `EFCoreMetadataReader.GetAttributes(Type, MemberInfo)` -> `ValueConverterAttribute` -> `InlineConverterCalls` / `DelegatesCompileTheirExpressions`.
- Join-table marker type: `Internal/EfJoinTable.cs` -- `EfJoinTable<TThis, TOther, TJoin>` -- `[DynamicColumnsStore]` on `Values`.
- EF10+ named/keyed query filters: `EFCoreMetadataReader.GetAttributes(Type)` (`FilterKey` on `QueryFilterAttribute`) <-> `TransformExpressionVisitor.VisitMethodCall`'s `IgnoreQueryFiltersByKeyMethodInfo` branch -> `Methods.LinqToDB.IgnoreFiltersByKey`.
- Version-symbol convention: comment in `LinqToDB.EntityFrameworkCore.props` + `DefineConstants` in each `LinqToDB.EntityFrameworkCore.EF*.csproj`.
- Default-interceptor cache-key opt-out: `LinqToDBForEFToolsDataConnection` ctor -> `IsDefaultTransform` -> `DefaultExpressionInterceptor`.
- Pomelo private translator provider: `EFCoreMetadataReader` ctor (`_methodCallTranslatorProvider`) -> `GetDbFunctionFromMethodCall`.

<details><summary>Coverage</summary>

- Tier 1 (visited / total): 1 / 2 (50%)
  - Visited: Source/LinqToDB.EntityFrameworkCore/LinqToDBForEFTools.cs
  - Missing (not on disk): LinqToDBForEFExtensions.cs -- `LinqToDBForEFExtensions.Async.cs` is the actual on-disk file, read as Tier 2 (pre-existing pinned-vs-disk mismatch, not introduced this delta)
- Tier 2 (visited / total): 24 / 24
- Tier 3 (skipped, logged): 0
- Note: PublicAPI/*.txt files (5 TFM subdirs + root) contain no code -- baseline data files, not counted.
- Note (2026-12-06 delta): EF8 and EF9 csproj files deleted, EF11 csproj added, so the live csproj count dropped by one; the 24/24 figure is retained (not regressed) and is now a historical high-water count.

Read (prior run):
  - `EFCoreMetadataReader.cs` -- added `GetStoreObjectIdentifier` view-fallback helper, `HasSpanTypes`/`IsSpan` span guard, `UnwrapConverted` COALESCE-strip helper, `Sql.FunctionAttribute` emission from `IModel.GetDbFunctions()` and `[DbFunctionAttribute]`; dead duplicate switch at line 851 confirmed still present.
  - `Internal/LinqToDBOptionsExtension.cs` -- `GetServiceProviderHashCode()` still returns 0; `LogFragment` uses C# 13 `field` keyword-backed property.
  - `LinqToDBForEFTools.cs` -- confirmed two distinct public `GetMappingSchema` overloads; no other structural changes.
  - `PublicAPI/PublicAPI.Shipped.txt` -- release-promotion churn; no structural changes to public surface.

Read (this run -- delta):
  - `EFCoreMetadataReader.ManyToMany.cs` (new) -- full many-to-many partial: `ManyToManyJoinInfo`, `ResolveManyToManyJoin`, `BuildJoinColumnAttribute`, `BuildManyToManyQueryExpression`, `BuildJoinPredicate`, `BuildSqlProperty`; EF8+ only (`#if !EF31`).
  - `EFCoreMetadataReader.cs` -- now a `partial class`; added `_manyToManyJoins` cache field; `GetAttributes(Type)` has early-return for `EfJoinTable<,,>` markers; `GetAttributes(Type, MemberInfo)` has skip-navigation `AssociationAttribute` emission and `DynamicColumnInfo` branch for marker types; `GetDynamicColumns` implemented for many-to-many; dead duplicate switch now at line 898.
  - `Internal/EfJoinTable.cs` (new) -- `EfJoinTable<TThis, TOther, TJoin>` marker with `[DynamicColumnsStore] IDictionary<string, object> Values`; EF8+ only.
  - `LinqToDBForEFToolsDataConnection.cs` -- no structural changes; existing INDEX.md description confirmed accurate.
  - `LinqToDBForEFToolsImplDefault.cs` -- added provider version cases: `SqlServer2025` -> `SqlServerVersion.v2025`; `PostgreSQL18` -> `PostgreSQLVersion.v18`; `Firebird4`/`Firebird5`; `MariaDB10` -> `MySqlVersion.MariaDB10` / `MySqlProvider.MySqlConnector`. `EnableChangeTracker` confirmed as virtual instance property (default `true`).

Read (this run -- delta):
  - `EFCoreMetadataReader.cs` -- `TransformFilter` local function now takes a `filterKey` parameter; the EF10 `GetDeclaredQueryFilters()` loop passes `queryFilter.Key`, the EF8/9/31 single-filter `GetQueryFilter()` path passes `null`; both feed `QueryFilterAttribute.FilterKey` (supports EF10 named/multi query filters). Dead duplicate `switch(operand)` block confirmed still at line 898 (unchanged).
  - `Internal/ReflectionMethods.cs` -- added `IgnoreQueryFiltersByKeyMethodInfo` (`#if EF10` only), reflecting the keyed `IQueryable<T>.IgnoreQueryFilters(IReadOnlyCollection<string>)` overload via `MemberHelper.MethodOfGeneric`.
  - `Internal/TransformExpressionVisitor.cs` -- `VisitMethodCall` gained an `#if EF10` branch for `ReflectionMethods.IgnoreQueryFiltersByKeyMethodInfo`: evaluates the constant (`[NotParameterized]`) key-collection argument via `EvaluateExpression<IReadOnlyCollection<string>>()`, short-circuits to `Visit(node.Arguments[0])` when null/empty (mirrors EF's own no-op semantics for an empty filter-key set), otherwise rewrites to `Methods.LinqToDB.IgnoreFiltersByKey.MakeGenericMethod(...)` with the keys array-converted (`Enumerable.ToArray`) and a trailing empty `Type[]` (the keyed overload's `params Type[]` isn't expanded by `Expression.Call`).
  - `LinqToDBForEFToolsImplDefault.cs` -- added `ProviderName.PostgreSQL19 -> CreatePostgreSqlProvider(PostgreSQLVersion.v19, ...)` to the `CreateLinqToDBDataProvider` dispatch switch (alongside the existing `PostgreSQL18` case).

Read (this run -- delta, 2026-10-09):
  - `LinqToDBForEFTools.cs` -- `_metadataReaders` now `ConditionalWeakTable`; new `_mappingSchemas` cache with `GetServiceKey`/`BuildMappingSchema`; `CreateLinqToDBContext` simplified (dead `else`/`LinqToDBForEFToolsDataContext` fallback removed); `CloseAfterUse = true` on implicit contexts (#5364).
  - `LinqToDBForEFTools.ContextExtensions.cs`, `LinqToDBForEFTools.Extensions.cs` -- `GetTable<T>(DbContext)` / `ToLinqToDBTable` set `CloseAfterUse = true`.
  - `LinqToDBForEFToolsImplDefault.cs` -- connection-string fallback in `_knownProviders` key; `PostgreSQL11`/`PostgreSQL12` cases; `Microting.EntityFrameworkCore.MySql` mapping; pooled visitor in `TransformExpression`.
  - `EFCoreMetadataReader.cs` -- logger built from parts (no `IInterceptors` retention); `DatabaseDependencies` resolved only for Pomelo; Pomelo workaround keyed on `_databaseDependencies != null`.
  - `Internal/LinqToDBOptionsExtension.cs` -- `ShouldUseSameServiceProvider` now `other is LinqToDBExtensionInfo`.
  - `Internal/TransformExpressionVisitor.cs` -- added static `Pool`.
  - `LinqToDBForEFToolsDataConnection.cs` -- `in Snapshot.Empty` / `in ValueBuffer.Empty`.
  - `LinqToDB.EntityFrameworkCore.props` -- `PrivateAssets="contentfiles;build"` on the LinqToDB project reference.
  - `PublicAPI/net10.0/PublicAPI.Shipped.txt` -- adds `ReflectionMethods.IgnoreQueryFiltersByKeyMethodInfo` entry.
  - `README.md` -- documentation changes only (not analysed in depth).

Read (this run -- delta, 2026-11-11):
  - `EFCoreMetadataReader.cs` -- new `EfValueConverter` alias for EF `ValueConverter`. `ValueConverterAttribute` now wraps `ConvertToProviderExpression`/`ConvertFromProviderExpression` in `InlineConverterCalls`, which replaces converter-delegate invocations with the target converter's expression (guards: boxed non-nullable value-type argument, captured converter instance, `DelegatesCompileTheirExpressions`, type match, cycle guard, evaluation order via `IsDuplicable`/`ReadCount`/`IsReadFirst`). Reflection lookups of the `SqlTransparentExpression` ctor and `Expression.Constant` (EF9+/EF10) switched to `GetConstructorEx`/`GetMethodEx`.
  - `README.md` -- documentation site links lowercased (cte.html, merge-api-description.html, window-functions-(analytic-functions).html, bulk-copy.html) after the docs moved into the repo. No code impact.

Read (this run -- delta, 2026-12-06, 1732302e..50e1a763):
  - `EFCoreMetadataReader.cs` -- `_databaseDependencies` field replaced by `_methodCallTranslatorProvider`; Pomelo (#1801) workaround moved from a lazy per-call mutation of the shared provider into the constructor (private `ActivatorUtilities`-created `MySqlMethodCallTranslatorProvider` with its `QueryCompilationContext` preset); `#if EF10` -> `#if EF10_OR_GREATER` on the `GetDeclaredQueryFilters()` loop; `SqlTransparentExpression` guard `#if !EF31 && !EF8` -> `#if !EF31` and its `Equals` uses `typeof(SqlTransparentExpression)`; BOM removed.
  - `Internal/ReflectionMethods.cs` -- `IgnoreQueryFiltersByKeyMethodInfo` gate `#if EF10` -> `#if EF10_OR_GREATER`; BOM removed.
  - `Internal/TransformExpressionVisitor.cs` -- keyed `IgnoreQueryFilters` branch gate `#if EF10` -> `#if EF10_OR_GREATER`; BOM removed.
  - `LinqToDB.EntityFrameworkCore.EF10.csproj` -- `DefineConstants` now `EF10;EF10_OR_GREATER;...`; BOM removed.
  - `LinqToDB.EntityFrameworkCore.EF11.csproj` (renamed from `.EF8.csproj`, R065) -- `net11.0`, `EF11Version`/`EF11BaselineVersion`, `DefineConstants` `EF11;EF10_OR_GREATER`.
  - `LinqToDB.EntityFrameworkCore.EF9.csproj` (deleted) -- EF9 package target removed (EF8 csproj removed via the rename above).
  - `LinqToDB.EntityFrameworkCore.props` -- comment documenting the `EFnn` / `EFnn_OR_GREATER` define convention; no property changes.
  - `LinqToDBForEFToolsDataConnection.cs` -- new `DefaultExpressionInterceptor` (`IInterceptorCacheKey`, `CacheKey == null`), `IsDefaultTransform` / `HasDefaultTransformExpression` / `_defaultTransformTypes`, `ExpressionInterceptor` unsealed; `TypeKey.Equals` uses `typeof(TypeKey)`; snapshot guard `#if !EF31`.
  - `LinqToDBForEFToolsImplDefault.cs` -- `ProviderKey.Equals` uses `typeof(ProviderKey)` (hardening, no behavior change).
  - `PublicAPI/net11.0/PublicAPI.Shipped.txt` (renamed from net9.0, R091) -- adds `IgnoreQueryFiltersByKeyMethodInfo` entry; `PublicAPI/net11.0/PublicAPI.Unshipped.txt` (renamed from `LinqToDB.Compat/PublicAPI/net9.0`, R100); `PublicAPI/net8.0/PublicAPI.Shipped.txt` and `PublicAPI/net9.0/PublicAPI.Unshipped.txt` deleted (`net8.0/PublicAPI.Unshipped.txt` also removed per diff stat) -- baseline data files, no code.
  - `README.md` -- documentation links moved from `linq2db.github.io/articles/` to `linq2db.github.io/documentation/` (CTE, MERGE, window functions, BulkCopy). No code impact.
</details>
