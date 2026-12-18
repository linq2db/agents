---
area: TESTS-EFCORE
kind: area-index
sources: [code]
confidence: medium
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 0/0
coverage_tier_2: 160/197
---

# TESTS-EFCORE

EFCore integration test suite. Three `.csproj` files (`Tests.EntityFrameworkCore.EF3/EF10/EF11.csproj`, the EF8 and EF9 test csprojs were deleted when those EF majors were dropped) share a single source tree under `Tests/EntityFrameworkCore/`, compiled against the matching production package (`LinqToDB.EntityFrameworkCore.EF{n}.csproj`). All csprojs also reference `Tests.Base.csproj` (the TESTS-INFRA harness).

## Multi-EF csproj layout

| csproj | TargetFramework | Production ref | Notes |
|---|---|---|---|
| `Tests.EntityFrameworkCore.EF3.csproj` | `net462` | `LinqToDB.EntityFrameworkCore.EF3.csproj` | Pins `Npgsql` 4.1.14 override for transitive vuln, and (Override Transient Vulnerable Deps group, `Tests.EntityFrameworkCore.EF3.csproj:14-24`) takes the central `Microsoft.Data.SqlClient` (EF Core 3.1 SqlServer resolves 1.1.3, no patched 1.x) and central `SQLitePCLRaw.lib.e_sqlite3` with `GeneratePathProperty` (EF Core 3.1 Sqlite resolves 2.1.2; the central version has no net462 asset group, so `Import Project="..\..\SQLite.Runtime.props"` copies its natives). Defines `EF_MYSQL` (Pomelo) |
| `Tests.EntityFrameworkCore.EF8.csproj` | -- | -- | Deleted (EF8 test project dropped, its F# reference had already moved to EF10 in PR #6191) |
| `Tests.EntityFrameworkCore.EF9.csproj` | -- | -- | Deleted (EF9 test project dropped, incl. its Pomelo 9.0.0 `VersionOverride`) |
| `Tests.EntityFrameworkCore.EF10.csproj` | `net10.0` | `LinqToDB.EntityFrameworkCore.EF10.csproj` | Removes `Pomelo.EntityFrameworkCore.MySql` (no EF Core 10 release) and adds `Microting.EntityFrameworkCore.MySql` (the Microting fork, exposes the same `UseMySql` API) so MySQL tests run on EF10. `DefineConstants` is `EF10;EF10_OR_GREATER;EF_MYSQL;EF_FSHARP;$(DefineConstants)`: `EF10_OR_GREATER` gates EF10+ test behavior (named query filters in `NorthwindContextBase` / `ToolsTests`), `EF_MYSQL` gates the `UseMySql` arms, `EF_FSHARP` gates `FSharpTests`. `ProjectReference` to `..\EntityFrameworkCore.FSharp\Tests.EntityFrameworkCore.FSharp.EF10.fsproj` plus a direct `PackageReference` to `EntityFrameworkCore.FSharp` (a `ProjectReference` does not flow the package's types to `FSharpTests.cs`) |
| `Tests.EntityFrameworkCore.EF11.csproj` | `net11.0` | `LinqToDB.EntityFrameworkCore.EF11.csproj` | New. `DefineConstants` `EF11;EF10_OR_GREATER;EF_MYSQL;EF_FSHARP`. References `Tests.EntityFrameworkCore.FSharp.EF11.fsproj` + `EntityFrameworkCore.FSharp`. Microting MySQL fork (no Pomelo EF11 release) with a direct `MySqlConnector` pin (Microting 11.0.0-preview.1 floors it at 2.5.0). Direct `Microsoft.EntityFrameworkCore` / `.Relational` references plus `NoWarn NU1608` outrank Npgsql's 11.0.0-rc.3 hard-pin of the EF release candidate (remove all three once Npgsql ships a release pinning the current band) |

The shared `Tests.EntityFrameworkCore.props` (`Tests/EntityFrameworkCore/Tests.EntityFrameworkCore.props`) sets:
- `AssemblyName` = `linq2db.EntityFrameworkCore.Tests`, `RootNamespace` = `LinqToDB.EntityFrameworkCore.Tests`
- References `Tests.Base.csproj` (TESTS-INFRA)
- Package references: `Microsoft.EntityFrameworkCore.InMemory`, `Microsoft.EntityFrameworkCore.Sqlite`, `Microsoft.EntityFrameworkCore.SqlServer`, `Pomelo.EntityFrameworkCore.MySql` (EF3 only, replaced by `Microting.EntityFrameworkCore.MySql` on EF10/EF11), `Npgsql.EntityFrameworkCore.PostgreSQL.NodaTime`, `Microsoft.Extensions.Logging.Console`

`#if EF_FSHARP`-gated source file: `Tests/FSharpTests.cs` -- (delta, PR #6191) formerly `#if EF8` and dead code (`EF8` was defined only in the production EF8 csproj and `DefineConstants` do not cross a `ProjectReference`), then `#if EF10`. It is now gated on `EF_FSHARP`, which the EF10 and EF11 test csprojs define themselves and which each pairs with its own F# test project (`Tests.EntityFrameworkCore.FSharp.EF10/EF11.fsproj`), so the F# interop tests run on EF10 and EF11. The `[ActiveIssue(4646, ...)]` "dead behind #if EF8" gate was removed.

`AssemblyInfo.TestProgress.cs` -- applies `[assembly: TestProgressReporter]` to all EF csproj variants (EF3/EF10/EF11); opt-in live progress heartbeat for long runs, enabled by the `--test-progress` CLI option (see `.claude/docs/testing.md` -> *Monitoring a long run*; no longer an environment variable -- PR #5621 replaced the earlier `LINQ2DB_TEST_PROGRESS` env-var mechanism).

## Subsystems

### Utilities (`Tests/EntityFrameworkCore/Utilities/`)

EFCore-specific provider-selection attributes and test utilities.

- `EFTestProviders` (`Utilities/EFTestProviders.cs`, new) -- `static readonly IReadOnlyCollection<string> Supported` = `TestConfiguration.EFProviders` narrowed to what this test project can configure: without `EF_MYSQL` it drops `TestProvName.AllMySql` (a provider `ContextTestBase.ProviderSetup` has no arm for would fail every case instead of not running). Every current csproj defines `EF_MYSQL`, the filter is for an EF major that ships before its MySQL provider.
- `EFDataSourcesAttribute` -- extends `DataSourcesBaseAttribute`. `GetProviders()` returns `TestConfiguration.UserProviders` filtered against `EFTestProviders.Supported` (exclusion mode). `[EFDataSources]` is the standard parameter attribute used across almost every test fixture.
- `EFIncludeDataSourcesAttribute` -- inclusion-mode variant. `GetProviders()` intersects user providers with `EFTestProviders.Supported`. Used for provider-specific tests (`[EFIncludeDataSources(TestProvName.AllSqlServer)]`).
- `TestConfiguration.EFProviders` (`Tests/Base/TestConfiguration.cs:260`) -- the EF-supported provider list: `SQLiteMS`, `AllSqlServer2016PlusMS`, `AllPostgreSQL13Plus`, and `AllMySqlConnector`, passed through `CustomizationSupport.Interceptor.GetSupportedProviders` and `ApplyEFProviderOverride` (which keeps the intersection of the curated list and `--provider`). The list has no `NET10_0` exclusion, and `TestBase`/`ContextTestBase` no longer carry `#if !NET10_0` MySQL guards. All EF test attributes filter through this list.
- `QueryableExtensions` -- two helpers: `AsLinqToDB(bool)` and `AsTracking(bool)`, convenience for conditional `ToLinqToDB()` / `AsNoTracking()` in test code.
- `AAA` -- Arrange/Act/Assert fluent DSL (`ArrangeResult<T,TMock>`, `ActResult<T,TMock>`) used by a subset of tests.
- `ExceptionExtensions` -- single helper `Throw(this Exception)` returning `Unit`; used with `AAA` DSL for act-throws patterns.
- `StringExtensions` -- `ToSnakeCase(string)` using compiled/generated regex; consumed by `ModelBuilderExtensions.UseSnakeCase()`.
- `TypeExtensions` -- `UnwrapNullable(Type?)` stripping `Nullable<T>` wrapper; used in `IdValueConverterSelector` and `ModelBuilderExtensions`.
- `Polyfills` -- `#if NETFRAMEWORK` shims: `HasDatabaseName` for `IndexBuilder`, `ArgumentNullException.ThrowIfNull`, `Enumerable.ToHashSet`.
- `Unit` -- empty sentinel value type returned by `ExceptionExtensions.Throw` to satisfy expression-body return types.

### Test base classes (`Tests/EntityFrameworkCore/`)

- `ContextTestBase<TContext>` (`Tests/EntityFrameworkCore/ContextTestBase.cs`) -- `abstract class` extending `TestBase` (TESTS-INFRA), parameterized on `TContext : DbContext`. Key method: `CreateContext(provider, optionsSetter?, optionsBuilderSetter?)` -- builds `DbContextOptionsBuilder<TContext>`, calls `ProviderSetup()` to wire the EF provider, calls `UseLinqToDB()` when `optionsSetter` is set, then constructs the context. On first call per `connectionString x TContext`, calls `EnsureDeleted()` + `EnsureCreated()` + `OnDatabaseCreated()` to initialize the schema. Uses `TestContextTracker.LastContexts` (static `Dictionary<string, Type>`) to avoid reinitializing databases across tests.

  `ProviderSetup(provider, connectionString, optionsBuilder, bool useNodaTime)` dispatches on `provider` to `optionsBuilder.UseNpgsql()`, `.UseMySql()`, `.UseSqlite()`, or `.UseSqlServer()`. `CreateContext(..., bool useNodaTime = true)` forwards the flag: for PostgreSQL with `useNodaTime: true` it calls `UseLinqToDB()` with `UseMappingSchema(NodaTimeSupport)`, with `useNodaTime: false` it uses plain `UseNpgsql(connectionString)` (used by `Issue5976_ConcatConvertedDates`). The `#if !NET10_0` guard around `UseMySql` is gone, replaced by `#if EF_MYSQL` (defined by every test csproj): MySQL is wired on every TFM (Pomelo on EF3, Microting fork on EF10/EF11). Without the symbol the MySQL arm is absent and `EFTestProviders` removes MySQL from the data sources. `InitializeDatabase` now calls `NpgsqlConnection.ClearAllPools()` between `EnsureDeleted()` and `EnsureCreated()` on PostgreSQL, because `DROP DATABASE WITH (FORCE)` kills pooled connections of contexts that do not share the data source. Subclasses overriding `ProviderSetup` (`ConvertorTests`, `IdTests`, `FSharpTests`) were updated to the new signature.

- `NorthwindContextTestBase` (`Tests/EntityFrameworkCore/NorthwindContextTestBase.cs`) -- concrete `ContextTestBase<NorthwindContextBase>`. `CreateProviderContext()` dispatches provider string to the matching per-provider `NorthwindContext` subclass. `OnDatabaseCreated()` calls `NorthwindData.Seed(context)`. MySQL dispatch now targets the `MySql.Models.Northwind.NorthwindContext` namespace (renamed from `Pomelo`).

- `TestBase` (`Tests/EntityFrameworkCore/TestBase.cs`) -- EF-suite `TestBase` shared by `ContextTestBase<T>` and direct-`TestBase` fixtures. Delta additions: a `[SetUp] OnBeforeTest()` that calls `CustomTestContext.Begin(false, null)` (fresh per-test context, EF tests never use the remote LinqService path) and, since PR #6061, sets `CustomTestContext.BASELINE_DISABLED` when `NoBaselinesAttribute.AppliesTo(TestExecutionContext.CurrentContext.CurrentTest)` (replaces the former scoped `using new DisableBaseline(...)`). `OnAfterTest` now wraps `BaselinesManager.Dump(false, ".EF31/.EF10/.EF11")` (suffix chosen by TFM via `#if NETFRAMEWORK/NET10_0/NET11_0`, `#error Unknown framework` otherwise, the NET8/NET9 arms were removed) in `try`/`finally` so `CustomTestContext.Release()` always runs. `AreEqualWithComparer<T>` uses `TestComparers.GetDefault<T>()` instead of `ComparerBuilder.GetEqualityComparer<T>()` (PR #6131). `GetConnectionString` for SQLite forces a per-TFM file DB (`sqlite.<provider>.<suffix>.db`, `Mode=ReadWriteCreate`, `Cache=Default`) even when the base connection string is in-memory (CI), because this assembly has no in-memory keep-alive anchor (that lives in Tests.Linq). The `#if !NET10_0` guards around the MySQL `GetConnectionString` branch and its usings were removed.

### Test fixtures (`Tests/EntityFrameworkCore/Tests/`)

17 fixtures. All inherit `ContextTestBase<T>` or `NorthwindContextTestBase`:

| Fixture | Base context | Key coverage |
|---|---|---|
| `ToolsTests` | `NorthwindContextTestBase` | (delta: `TestTemporalTables` now carries `[NoBaselines("Use of DateTime.UtcNow")]` instead of a scoped `DisableBaseline` (PR #6061). Earlier delta: `[ActiveIssue(#4669, AllMySql)]` gates on `TestGlobalQueryFilters` and the 4 EF10 named-filter tests were removed after the `NorthwindContextBase` filter fix. The DELETE-with-limit test gate is now split per provider with `ErrorTypeName`/`ErrorMessage`.) Core bridge API: `ToLinqToDB()`, `CreateLinqToDBConnection()`, `Include`/`ThenInclude`, change tracker, `TagWith`, temporal tables, `FromSqlRaw/Interpolated`, `SetUpdate`, DML, async methods, EF10+ named query filters (`HasQueryFilter(name, ...)` / `IgnoreQueryFilters([key])`, `#if EF10_OR_GREATER`-gated). Delta: `PivotOperatorsOverADbSet` -- `Unpivot`/`Pivot...Cell(...).AsDictionary()` over a DbSet; the pivot sits in a projection EF executes itself, so `.ToLinqToDB()` must take the query over, and the same query without `ToLinqToDB()` must throw `InvalidOperationException` (message contains `GroupByShaperExpression` on net462 / `Pivot` elsewhere). `FromSqlInterpolated` tests carry `#pragma warning disable CS0618` (EF Core 11 obsoletes it in favour of `FromSql`, tests keep covering what users call). `Assert.Throws` usages were converted to `Assert.That(..., Throws.TypeOf<T>())` |
| `IssueTests` | `ContextTestBase<IssueContextBase>` | Regression tests for EFCore-specific GitHub issues. Delta (#6463 retire `Issue<N>` tests): test methods were renamed from issue-numbered to behaviour-describing names (e.g. `Issue73Test` -> `SelfReferencedParentNameProjectionMatchesEf`, `Issue117Test` -> `OptionalNavigationIncludeUsesNoInnerJoin`, `Issue4669Test` -> `EfQueryAfterLinqToDbQuery`, `Issue5585_ManyToManyDirectAny` -> `ManyToManyDirectAny`, `Issue5975_InsertServerSideDate` -> `InsertServerSideDateIntoConvertedColumn`, `Issue5976_ConcatConvertedDates` -> `ConcatOfConvertedDates`, `Issue5981_...` -> `ReadConvertedDateWithNodaTime`, all `Issue6181_*` lose their prefix); the issue links stay in `[Test(Description=...)]` / `[ActiveIssue]`. Later prose in this file that names a test or entity with its `Issue<N>` prefix refers to the pre-rename name, the entity classes in `Models/IssueModel` kept their `Issue<N>` names (only `IIssue4624EntityWithId` changed shape: empty body -> `;`). Also `TestImplicitConnectionManagement` (#5364: 300 abandoned contexts per `ImplicitLeakPath` of `ToLinqToDB`/`GetTable`/`ToLinqToDBTable`, now marked `[NoBaselines("connection-leak stress: 300 identical commands")]` instead of a scoped `DisableBaseline`) and `TempTableSurvivesAcrossCommands` (explicit `CreateLinqToDBContext()` keeps its connection open). Issue6181 cluster (see `Models/IssueModel` detail): 11 tests on ValueConverter delegation and date-comparison translation through `ToLinqToDB()`, seeded by `Issue6181Seed`. Most formerly bare `[ActiveIssue]` gates now carry issue number plus `ErrorTypeName`/`ErrorMessage`/`Configuration` expectations |
| `ManyToManyTests` | `ContextTestBase<ManyToManyContextBase>` | M:N translation coverage across 8 structural variants: implicit single-key, explicit with payload, composite-key, self-referencing, two distinct pairs between same entities, two implicit pairs (unsupported -- expects error), field-mapped key, shadow key; `#if !NETFRAMEWORK` |
| `SqlTransparentExpressionTests` | none (`TestFixture` direct) | Standalone regression: verifies `SqlTransparentExpression` cctor does not throw `TypeInitializationException` (PR #5546); uses reflection to forcibly run the class constructor via `RuntimeHelpers.RunClassConstructor` |
| `InterceptorTests` | `NorthwindContextTestBase` | Tests all 5 interceptor surfaces: `ICommandInterceptor`, `IConnectionInterceptor`, `IDataContextInterceptor`, `IEntityServiceInterceptor`, dual EF+linq2db combo interceptor, plus `UseEfCoreRegisteredInterceptorsIfPossible` glue. Since #5364 the implicit `ToLinqToDB()` context closes its connection per command (`CloseAfterUse`), so the test now asserts `_testDataContextInterceptor.HasInterceptorBeenInvoked` is `True` (previously `False`). Delta (#6303): three tests on the query-interceptor cache key -- `DefaultImplementationInterceptorHasCacheKey` and `DerivedImplementationInterceptorHasCacheKey` (a `LinqToDBForEFToolsImplDefault` subclass that does not override `TransformExpression`, `ContextLookupImplementation`) assert the connection's `IInterceptable<IQueryExpressionInterceptor>.Interceptor` is an `IInterceptorCacheKey`, and `CustomImplementationRewritesAreNotShared` swaps `LinqToDBForEFTools.Implementation` for `LimitingImplementation` (overrides `TransformExpression`, bakes a mutable `Limit` constant into queries) and checks results across contexts/rounds match EF, i.e. a query translated under one custom-implementation rewrite is not reused for another. Each restores `Implementation` in `finally` |
| `ForMappingTests` | `ContextTestBase<ForMappingContextBase>` | `EFCoreMetadataReader` mapping: identity detection, skip-on-insert/update, type mapping, bulk-copy, `MERGE`, `BulkCopyType.*`, `SkipModesTable`, `UIntTable` |
| `ConvertorTests` | `ContextTestBase<ConvertorContext>` | Custom `IValueConverterSelector`, strongly-typed `Id<T,U>` round-trips via EF value converters into linq2db |
| `IdTests` | `ContextTestBase<IdTestContext>` | `Models/Shared` entity set with EF-registered `IdValueConverter`; verifies converter import into `MappingSchema` |
| `InheritanceTests` | `ContextTestBase<InheritanceContext>` | Discriminator inheritance + bulk copy (`BulkCopyType.*`) across `Blog`/`RssBlog`/`ShadowBlog`/`ShadowRssBlog` hierarchy |
| `NpgSqlTests` | `ContextTestBase<NpgSqlEntitiesContext>` | Npgsql range functions, arrays, xmin, views, NodaTime, `AT TIME ZONE` |
| `MySqlTests` (renamed from `PomeloMySqlTests`) | `NorthwindContextTestBase` | MySQL-specific queries via Pomelo (EF3/8/9) or the Microting fork (EF10) -- no longer excluded on EF10. Tests: `SimpleProviderTest` (basic `.ToLinqToDB()` query), `TestFunctionTranslation` and `TestFunctionTranslationParameter` (Pomelo issue #1801 -- `string.Contains` translation). Delta: `TranslationAfterReaderContextDisposed` (`LinqToDBForEFTools.ClearCaches()`, a context used only to create a linq2db connection is disposed, then a second context runs `Address.Contains("a")` through `.ToLinqToDB()`) and `EfTranslationAfterReaderTranslationOnSameContext` (the same query via `.ToLinqToDB()` then plain EF on one context), both guarding the #1801 translation cache across contexts; both clear caches in `finally` |
| `SQLiteTests` | `NorthwindContextTestBase` | SQLite-specific provider selection (issue #343: `UseSQLite(SQLiteProvider.Microsoft)`) |
| `JsonConvertTests` | `ContextTestBase<JsonConvertContext>` | JSON-serialized column round-trips via EF value converters. Single test `TestJsonConvert` ([EFIncludeDataSources(AllSqlServer)]): inserts `EventScheduleItem` with JSON-serialized `LocalizedString` column, queries via `.ToLinqToDB()` projecting `JSON_VALUE` EF db-function, asserts deserialized field values. Has a `//TODO` to support sub-property projection from JSON columns. |
| `FSharpTests` | `ContextTestBase<FSharpContext.AppDbContext>` | F# entity mapping interop; `#if EF_FSHARP` only (EF10 and EF11 csprojs; was `#if EF8` dead code, then `#if EF10`, PR #6191); uses the `EntityFrameworkCore.FSharp` package. `Issue4646TestLinqToDB` / `Issue4646TestEF` were renamed `Option_RoundtripWithDefaultMappingLinqToDB` / `Option_RoundtripWithDefaultMappingEF` (the `#region Issue 260` markers removed) and clear `Issue4646Table` before running |
| `DataProviderCacheTests` | `TestBase` (direct) | `ProviderNotSharedBetweenConnectionsWithoutConnectionString` (PostgreSQL only): `LinqToDBForEFTools.GetDataProvider` must key its provider cache on the connection when `EFConnectionInfo.ConnectionString` is null (DbDataSource or externally supplied `DbConnection`). Resolves a configured connection (name must equal `DataConnection.GetDataProvider(provider).Name`), then an unreachable `Host=linq2db-nonexistent.invalid` connection which must throw rather than reuse the first dialect |
| `MappingSchemaCacheTests` | none (plain `[TestFixture]`, SQLite/SQL Server options only, no DB connection) | Mapping-schema cache identity and retention: `MappingSchemaIdentityStableAcrossContexts` (same model on `EnableServiceProviderCaching(false)` gives equal `IConfigurationID.ConfigurationID`), `MappingSchemaNotSharedBetweenProviders` (#5778: one context type mapping a column per provider), `MappingSchemaNotSharedBetweenReplacedServices` (`ReplaceService<IModelCustomizer,...>` gets its own schema, every `DbContextOptionsBuilder` in the fixture now calls `ConfigureWarnings(w => w.Ignore(CoreEventId.ManyServiceProvidersCreatedWarning))` because `EnableServiceProviderCaching(false)` otherwise trips EF's many-service-providers warning), `CachesDoNotRetainApplicationServiceProvider` and `MetadataReaderCacheDoesNotRetainModel` (WeakReference + bounded GC loop `ShouldBeCollected`, exercising `LinqToDBForEFTools.GetMappingSchema` / `GetMetadataReader`) |
| `CustomContextIssueTests` | `TestBase` (direct) | Tests that corrupt DB state; creates fresh contexts per test via `TestContextTracker` invalidation. Delta additions: `Issue4669QueryFilterTest` (own `Issue4669Context` with shadow `IsDeleted` + `EF.Property` query filter, so the #4669 outcome no longer depends on `ToolsTests` execution order, `[ActiveIssue(4669, AllMySql, ErrorTypeName=UnreachableException)]`) and `Issue5296Test` (SQL Server + PostgreSQL: auto-detection through `CreateLinqToDBConnection()` must not leave EF's shared `DbConnection` open, verified by `EnsureDeleted`/`EnsureCreated` afterwards). `Issue4917Test` now also asserts `db.DataProvider.Name` equals the provider resolved for the configured server. Delta (#6463): tests and nested types were renamed to behaviour names (`Issue261Test` -> `GetTableOfEntityRegisteredByType` with `TypeRegisteredEntity`/`TypeRegisteredEntityContext<T>`, `Issue4669QueryFilterTest` -> `ShadowQueryFilterEfQueryAfterLinqToDbCall` with `QueryFilterItem`/`QueryFilterContext`, `Issue5296Test` -> `EfConnectionIsReleasedAfterProviderDetection`, `Issue4917Test` -> `ContextCreatedFromNpgsqlDataSource`, `Issue4783Test` -> `PostgreSqlNativeEnumBulkCopyRoundTrip`, `Issue4940Test`/`..._NotMapped` -> `EnumDmlOnMappedEntityAndTempTable`/`EnumDmlOnTempTableOfNotMappedEntity`, `Issue4657Test` -> `MergeCteWithOutputIntoTempTableUnderCaseSensitiveCollation`, `Issue306Test` -> `UnwrapDataObjectInterceptorIsCalled`), the `#region` markers dropped, and the local `UseMySql` arm wrapped in `#if EF_MYSQL` |

### Interceptors (`Tests/EntityFrameworkCore/Interceptors/`)

Test-only interceptor implementations (all extend `TestInterceptor` base with `HasInterceptorBeenInvoked` flag + `ResetInvocations()`):

- `TestCommandInterceptor` -- implements `ICommandInterceptor` (linq2db); tracks all 10 command lifecycle events.
- `TestConnectionInterceptor` -- implements `IConnectionInterceptor` (linq2db); tracks `ConnectionOpened`, `ConnectionOpenedAsync`, `ConnectionOpening`, `ConnectionOpeningAsync`.
- `TestDataContextInterceptor` -- implements `IDataContextInterceptor` (linq2db); tracks `OnClosed`, `OnClosedAsync`, `OnClosing`, `OnClosingAsync`.
- `TestEntityServiceInterceptor` -- implements `IEntityServiceInterceptor` (linq2db); single event `EntityCreated` -- sets flag and returns entity unchanged.
- `TestEfCoreAndLinqToDBComboInterceptor` -- implements both `ICommandInterceptor` (linq2db) and `IDbCommandInterceptor` (EF Core). Used to verify `UseEfCoreRegisteredInterceptorsIfPossible()` bridges EF-registered interceptors into linq2db.

`Interceptors/Extensions/LinqToDBContextOptionsBuilderExtensions.cs` -- static extension `UseEfCoreRegisteredInterceptorsIfPossible(LinqToDBContextOptionsBuilder)`. Reads `CoreOptionsExtension.Interceptors` from EF's `DbContextOptions` and registers any that are also `IInterceptor` (linq2db) via `builder.AddInterceptor(...)`.

### Logging (`Tests/EntityFrameworkCore/Logging/`)

`TestLoggerProvider` / `TestLogger` / `TestLoggerExtensions` / `LogMessageEntry` -- custom `ILoggerProvider` + `ILogger` that capture log output to `Tests.BaselinesManager` for baseline comparison. `TestLogger.LogBaselines()` routes messages through `BaselinesManager`. `NullExternalScopeProvider` / `NullScope` -- stubs for scope-less logging in tests.

- `LogMessageEntry` -- `readonly record struct` capturing a single log line: `Message`, optional `TimeStamp`, `LevelString`, `LevelBackground`/`LevelForeground`/`MessageColor` (console colors), `LogAsError` flag.
- `NullExternalScopeProvider` -- singleton `IExternalScopeProvider` implementation; `ForEachScope` and `Push` are no-ops (returns `NullScope.Instance`).
- `NullScope` -- singleton `IDisposable` with empty `Dispose()`; returned by `NullExternalScopeProvider.Push`.
- `TestLoggerExtensions` -- static `ILoggingBuilder.AddTestLogger()` extension; registers `TestLoggerProvider` as `ILoggerProvider` singleton via `TryAddEnumerable` and wires `ConsoleLoggerOptions`.

### Models (`Tests/EntityFrameworkCore/Models/`)

Six model subdirectories, each scoped to specific test scenarios:

| Subdir | Entities | Test fixture |
|---|---|---|
| `Northwind/` | Full Northwind schema (`Category`, `Customer`, `Order`, `OrderDetail`, `Product`, `Employee`, `Territory`, ...); `NorthwindContextBase` with `QueryFilter` + `ISoftDelete` support | `NorthwindContextTestBase` descendants |
| `Northwind/SQLServer/`, `/MySql/` (renamed from `Pomelo/`), `/PostgreSQL/` | Per-provider `NorthwindContext` subclass + EF Fluent API mapping classes | Provider dispatch in `NorthwindContextTestBase` |
| `IssueModel/` | `IssueContextBase` + per-issue entity classes (Issue73, 117, 321, 4624...5585); per-provider context subclasses under `SQLServer/`, `SQLite/`, `PostgreSQL/`, `MySql/` (renamed from `Pomelo/`) | `IssueTests` |
| `ForMapping/` | `ForMappingContextBase` with identity/no-identity, `UIntTable`, `StringTypes`, `TypesTable`, `WithInheritance`, `SkipModesTable`, `WithDuplicateProperties`; per-provider subclasses | `ForMappingTests` |
| `Inheritance/` | `InheritanceContext` with `Blog/RssBlog` + `ShadowBlog/ShadowRssBlog` discriminator hierarchies | `InheritanceTests` |
| `NpgSqlEntities/` | `NpgSqlEntitiesContext`, `EntityWithArrays`, `EntityWithXmin`, `Event` (range type), `EventView`, `TimeStampEntity` | `NpgSqlTests` |
| `Shared/` | `IdTestContext`, `Entity`, `Item`, `Detail`, `SubDetail`, strongly-typed `Id<T,U>` + `IdValueConverter`, `ModelBuilderExtensions` | `IdTests` |
| `ValueConversion/` | `ConvertorContext`, `SubDivision`, `Id<T,U>`, `IEntity<T>`, `IdValueConverterSelector`, `IdValueConverter<T,U>` | `ConvertorTests` |
| `JsonConverter/` | `JsonConvertContext`, `EventScheduleItem`, `CrashEnum`, `LocalizedString` | `JsonConvertTests` |
| `ManyToMany/` | `ManyToManyContextBase` + per-provider subclasses (`MySql/`, `PostgreSQL/`, `SQLServer/`, `SQLite/`); all M:N entity + join-table classes (`MmStudent`, `MmCourse`, `MmOrder`, `MmProduct`, `MmOrderProduct`, `MmProject`, `MmMember`, `MmProjectMember`, `MmPerson`, `MmFriendship`, `MmUser`, `MmTeam`, `MmMembership`, `MmLeadership`, `MmDoc`, `MmLabel`, `MmAccount`, `MmRole`, `MmArticle`, `MmTag`); `#if !NETFRAMEWORK` | `ManyToManyTests` |

#### Models/Northwind -- entity detail

All entities inherit `BaseEntity` (which implements `ISoftDelete` with `IsDeleted bool`). The full entity set:

| Entity | Key | Notable columns / relationships |
|---|---|---|
| `BaseEntity` | -- | `IsDeleted bool`; base for all Northwind entities; `ISoftDelete` global filter in `NorthwindContextBase` |
| `Category` | `CategoryId` | `CategoryName`, `Description`, `Picture byte[]`; nav `Products` |
| `Customer` | `CustomerId (string)` | Address fields; nav `Orders`, `CustomerCustomerDemo` |
| `CustomerCustomerDemo` | `CustomerId + CustomerTypeId` | M:M join between `Customer` and `CustomerDemographics` |
| `CustomerDemographics` | `CustomerTypeId (string)` | `CustomerDesc`; nav `CustomerCustomerDemo` |
| `CustomerOrderHistory` | -- | `ProductName`, `Total`; keyless stored-proc result type |
| `CustomerQuery` | -- | `CompanyName`, `OrderCount`, `SearchTerm`; keyless query result |
| `CustomerView` | -- | Read-only view projection; `IsLondon` computed (`[NotMapped]`) |
| `Employee` | `EmployeeId` | Full HR fields; self-referential `ReportsTo`/`InverseReportsToNavigation` |
| `EmployeeTerritory` | `EmployeeId + TerritoryId` | M:M join between `Employee` and `Territory` |
| `Order` | `OrderId` | Date/shipping fields; nav `Customer`, `Employee`, `ShipViaNavigation`, `OrderDetails` |
| `OrderDetail` | `OrderId + ProductId` | `UnitPrice`, `Quantity`, `Discount`; nav `Order`, `Product` |
| `Product` | `ProductId` | `ProductName`, `Discontinued`; nav `Category`, `Supplier`, `OrderDetails`; SQL Server map uses `IsTemporal()` |
| `Region` | `RegionId` | `RegionDescription`; nav `Territories` |

`NorthwindContextBase.ConfigureEntityFilter<TEntity>` (delta): the soft-delete query filter (named `SoftDeleteFilter` under `#if EF10_OR_GREATER`, anonymous otherwise) now references the context property `IsSoftDeleteFilterEnabled` directly, like the `Product` filters reference `IsFilterProducts`. It previously went through a local `NorthwindContextBase? obj = null` that was never assigned, so EF had to translate a member access on a null constant and threw `UnreachableException` from `RelationalSqlTranslatingExpressionVisitor` (the root of the #4669 MySQL gates), and the property set by `CreateContext(provider, enableFilter)` was never actually read by the filter.

`NorthwindData` -- partial class seeding the DB: `Seed(DbContext)` / `SeedAsync(DbContext)` call `AddEntities()` which uses `EF1001`-suppressed internal shadow-property access for `Employee.Title`. Inner `AsyncEnumerable<T>` implements `IAsyncQueryProvider` to support in-memory EF query tests; rewrites `EF.Property` shadow-property access via `ShadowStateAccessRewriter : ExpressionVisitor`.

`NorthwindData.Objects.cs` -- oversized data-seeding file (`>1 MB`) containing `CreateCustomers()`, `CreateEmployees()`, `CreateOrders()`, `CreateProducts()`, `CreateOrderDetails()`, `CreateCategories()`, `CreateSupliers()`, `CreateShippers()` static factory arrays. Claimed `<auto-generated>` to suppress analyzer warnings.

#### Models/Northwind/SQLServer -- Fluent API maps

All map classes extend `BaseEntityMap<T> : IEntityTypeConfiguration<T>` which sets `IsDeleted.HasDefaultValue(false)`. Eleven concrete maps covering the full Northwind schema:

| Map class | Entity | Notable config |
|---|---|---|
| `CategoriesMap` | `Category` | `CategoryID` column rename; `CategoryName` index |
| `CustomersMap` | `Customer` | `CustomerID` rename; city/company/postal-code indexes |
| `CustomerCustomerDemoMap` | `CustomerCustomerDemo` | Composite PK non-clustered; FK constraint names |
| `CustomerDemographicsMap` | `CustomerDemographics` | PK non-clustered; `CustomerDesc` as `nvarchar(max)` |
| `EmployeesMap` | `Employee` | `EmployeeID` rename; `Photo`/`Notes` as `varbinary/nvarchar(max)`; self-FK `FK_Employees_Employees` |
| `EmployeeTerritoriesMap` | `EmployeeTerritory` | Composite PK non-clustered; `TerritoryID` max-length 20 |
| `OrderMap` | `Order` | `OrderID` rename; `Freight` as `money`; 6 indexes; 3 FKs |
| `OrderDetailsMap` | `OrderDetail` | `ToTable("Order Details")`; composite PK; `UnitPrice` as `money` |
| `ProductsMap` | `Product` | `IsTemporal()` on `#if !NETFRAMEWORK`; category/supplier FKs |
| `RegionMap` | `Region` | PK non-clustered |
| `ShippersMap` | `Shipper` | `ShipperID` rename |
| `SuppliersMap` | `Supplier` | `SupplierID` rename; company/postal indexes |
| `TerritoriesMap` | `Territory` | PK non-clustered; FK to `Region` |

#### Models/ForMapping -- entity detail

Entities in `ForMappingContextBase` used by `ForMappingTests` to exercise `EFCoreMetadataReader`:

| Entity | Key / columns | Purpose |
|---|---|---|
| `WithIdentity` | `Id int` (identity) | Tests identity-column detection per provider |
| `NoIdentity` | `Id Guid` | Tests non-identity primary key detection |
| `SkipModesTable` | `Id int` + `InsertOnly?`, `UpdateOnly?`, `ReadOnly?` | Tests skip-on-insert / skip-on-update / read-only column mapping |
| `UIntTable` | `ID int` + `Field16/32/64 u*`, nullable variants | Tests unsigned-integer type mapping |
| `StringTypes` | `Id int` + `AsciiString?`, `UnicodeString?` | Tests unicode vs. ASCII string mapping (SQL Server `IsUnicode`) |
| `TypesTable` | `Id int` + `DateTime?`, `String?` | Tests datetime / string column type tests |
| `WithDuplicateProperties` / `WithDuplicatePropertiesBase` | `Id int` + `Value` (base `string?`, derived `int?`) | Tests `new` keyword property hiding in inheritance |
| `WithInheritance` / `WithInheritanceA` / `WithInheritanceA1` / `WithInheritanceA2` | `Id int` + `Discriminator string` | Tests EF discriminator-based TPH inheritance mapping |

Per-provider `ForMappingContext` subclasses (`Npgsql/`, `MySql/` (renamed from `Pomelo/`, namespace `LinqToDB.EntityFrameworkCore.Tests.MySql.Models.ForMapping`), `SQLite/`, `SQLServer/`) override `OnModelCreating` to set provider-specific identity column configuration (`UseIdentityAlwaysColumn()` for Npgsql, `UseMySqlIdentityColumn()` for MySQL (the `#if !NET10_0` gate was replaced by `#if EF_MYSQL`), `UseIdentityColumn()` for SQL Server). All four configure `HasDiscriminator` on `WithInheritance`. The SQL Server variant additionally maps `StringTypes` unicode flags and `TypesTable` max-length.

#### Models/IssueModel -- entity detail

`IssueContextBase` (`Tests/EntityFrameworkCore/Models/IssueModel/IssueContextBase.cs`) holds `DbSet<>` registrations for all tracked issue entities and configures them in `OnModelCreating`. Current state (sha `b3340aa9`):

- `Issue73Entity` (self-referential tree: `Id`, `ParentId?`, `Name`, `Childs`); seeds two rows via `HasData`.
- `Patent`/`PatentAssessment` (1:1 with `DeleteBehavior.Restrict`).
- `Parent`/`Child`/`GrandChild` -- three-level hierarchy; `Parent.ParentsParent` self-ref; seeds rows via `HasData`.
- `IdentityTable` -- `[DatabaseGenerated(Identity)]` `Id`, `required string Name`.
- `Issue4624ItemTicketDate`, `Issue4624Item`, `Issue4624Entry` -- multi-nav ticket-date graph.
- `Master`/`Detail` -- 1:N; seeds one master + two details.
- `TypesTable` -- `DateTimeOffset` fields, two with `DateTimeOffsetToBinaryConverter`; seeds two rows.
- `Issue4627Container`/`Item`/`ChildItem` -- 3-entity container graph with `UseIdentityColumn()`.
- `Issue4628Other`/`Issue4628Inherited` -- inheritance test entities.
- `Issue4629Post`/`Issue4629Tag` -- post-tag M:N; seeds six tags.
- `Issue340Entity` -- abstract base with virtual `Guid Id`; derived class `new long Id`.
- `Issue4640Table` -- `Items List<Issue4640Items>?` stored as JSON via `ValueConverter`; `HasConversion` + `ValueComparer`.
- `Issue212Table` -- composite key `{Id, Value}`.
- `Issue4642Table1`/`Issue4642Table2` -- composite-key tables.
- `Issue4644Main`/`Issue4644BaseItem`/`Issue4644PricedItem` -- `#if !NETFRAMEWORK` gated; mapped to `Issue245Main/PricedDetails` tables.
- `Issue4649Table` -- `UseIdentityColumn()` PK.
- `Issue4662Table` -- `DayOfWeek Value` stored as `string` via `HasConversion<string>()`.
- `Issue4663Entity` -- `#if NET8_0_OR_GREATER`; EF8 complex-property mapping (`ComplexProperty`).
- `Issue4666BaseEntity`/`Issue4666Type1Entity`/`Issue4666Type2Entity` -- discriminator-based TPH; `Issue4666EntityType` enum discriminator.
- `Issue4668TableBase`/`Issue4668Table` -- base-type mapping with `HasBaseType((Type?)null)` override.
- `Issue4671Entity1` -- `[Table]`-attributed entity; registered via `modelBuilder.Entity<Issue4671Entity1>()`.
- `IssueEnumTable` -- `StatusEnum Value`.
- `Issue4783Record` -- C# record; enum properties with three storage strategies: raw, `HasConversion<string>()`, `EnumToStringConverter<>`.
- `Issue5177Table` -- `GuidValue? Value` (nested struct); custom `ValueConverter<GuidValue, Guid>`.
- `Issue5355LicenseProfile` -- `Id int` (never generated), `License string`; seeds two profiles via `HasData`.
- `Issue5355Customer` -- extends `Issue5355CustomerBase : IIssue5355Profile`; `Name string`; FK to `Issue5355LicenseProfile`; seeds three customers via `HasData`.
- `Issue5388Task` -- `Id int`, `IsArchived bool`; `IsArchived` stored as `smallint` via `HasConversion<short>()`. No `DbSet<>` -- registered model-only via `modelBuilder.Entity<Issue5388Task>()`.
- `Issue5547CustomerShare` -- `Id int`, `CustomerId int`, FK to `Issue5355Customer`; seeds three rows (one per customer) via `HasData`. Added in a prior delta -- used by `Issue5547_ContainsThroughQueryableShapes` to exercise transparent-identifier navigation paths through `Select(s => s.Customer)`.
- `Issue5585Customer` / `Issue5585CustomerShare` / `Issue5585User` -- `#if !NETFRAMEWORK`; three-entity M:N cluster: `Customer` 1:N `CustomerShare`, `CustomerShare` M:N `User` (via implicit join configured with `UsingEntity`); seeds 2 customers, 3 shares, 2 users; used by `Issue5585_ManyToManyDirectAny` and `Issue5585_ManyToManyNestedAny` in `IssueTests`.
- `Issue5975TableOne` / `Issue5975TableTwo` -- `Id`, `FromDate?`/`ToDate?` `DateTime?` (TableTwo also `Code`, `TableOneId?`, nav `TableOne`); `DbSet`s `Issue5975TableOnes`/`Issue5975TableTwos`. Both date columns use a CLR-only `ValueConverter<DateTime?,DateTime?>` that delegates to a plain `ValueConverter<DateTime,DateTime>` shifting by +1h to store and -1h on read (`Issue5975ToStore`/`Issue5975FromStore`), mirroring the issue. TableTwo to TableOne is an optional FK with `ValueGeneratedNever` ids. Used by `Issue5975_InsertServerSideDate`, `Issue5975_UpdateServerSideDate` (server-side `DateTime.UtcNow` in DML setters must bypass the converter, #5975), `Issue5976_ConcatConvertedDates` (Concat/UNION of converted dates through `useNodaTime: false`, #5976, EF8 restricted to PostgreSQL because the NodaTime plugin is process-wide) and `[ActiveIssue(5981)]` `Issue5981_ReadConvertedDateWithNodaTime` (PostgreSQL + NodaTime).
- `Issue6181TableOne` / `Issue6181TableTwo` / `Issue6181Stamp` -- (#6181) date entities for ValueConverter-delegation translation. `TableOne`: `CreatedOn`, `ChainedOn` (non-null `DateTime`), `FromDate?`, `ToDate?`. `TableTwo`: `FromDate?`, `ToDate?`, `OtherDate?`, `HeldDate?`, `OverriddenDate?`, `TypedOverriddenDate?` (`#if !NETFRAMEWORK` mapping), `ChainedDate?`, `CountedDate?`, `GatedDate?`, `CastDate Issue6181Stamp?`, `ClockDate?`, optional FK `TableOneId`. `Issue6181Stamp` has an explicit operator to `DateTime` that increments `IssueContextBase.Issue6181CountArgument()`. `IssueContextBase.OnModelCreating` builds one converter per scenario, each delegating to another `ValueConverter` instance: a different stored shift (`OtherDate`), a holder unset at mapping time (`HeldDate`), converters overriding `ConvertToProvider`/`ConvertFromProvider` (`OverriddenDate`) or the typed `ConvertToProviderTyped` (`TypedOverriddenDate`), a nested chain (`ChainedDate`/`ChainedOn`), a target reading its parameter twice (`CountedDate`, `CastDate`), a target reading it on a branch never taken (`GatedDate`), and an argument reading a mutable static clock the target advances (`ClockDate`). Test-side counters: `AsyncLocal<Issue6181Counts?> Issue6181Counting` (`Arguments` vs `Conversions`) and `Issue6181WithClock` (a `Lock` serializing providers that share the static clock). Tests: `Issue6181_CompareGroupedDateWithNullableDate`, `Issue6181_WindowFunctionOrderedByDateComparison` (excludes MySQL 5.7), `Issue6181_DelegatingToAnotherConversionIsRefused`, `..._DelegatingToAnOverridingConverterIsRefused`, `..._DelegatingToATypedOverridingConverterIsRefused` (`#if !NETFRAMEWORK`) (all three assert a `LinqToDBException` containing `ErrorHelper.Error_ValueConverter_DivergentOperands`), `..._DelegatingThroughAnUnsetHolderMaps`, `..._NestedDelegationCompares`, `..._DelegatedArgumentIsEvaluatedOnce`, `..._DelegatedArgumentIsEvaluatedBeforeAConditionalTarget`, `..._DelegatedUserDefinedConversionIsEvaluatedOnce`, `..._DelegatedFieldArgumentIsReadBeforeTheTarget` (the last four assert `counts.Arguments == counts.Conversions` for server-side `Set(...).Update()`). All use `CreateContext(provider, useNodaTime: false)`.
- `BulkCopyIdentityTable` -- `Id int`, `Value int`; not registered in `IssueContextBase` model at all -- accessed via `db.GetTable<BulkCopyIdentityTable>()` through the linq2db bridge.

Per-provider `IssueContext` subclasses:
- `SQLite/IssueContext` and `MySql/IssueContext` (renamed from `Pomelo/`) -- extend `IssueContextBase`, override `Issue4640Table.Items` to `HasColumnType("text")`.
- `PostgreSQL/IssueEntities.cs` -- provider-specific entity classes: `PostgreTable` (with `NpgsqlTsVector SearchVector`), `Issue155Table` (`int[] Linked`, `[NotMapped] int[] LinkedFrom`), `Issue4641Table`, `Issue4643Table` (`DayOfWeek[]? Value`), `Issue4667Table` (`Dictionary<string,string> Headers`).
- `SQLServer/IssueEntities.cs` -- `Issue129Table` (`Id`, `Key` both private-set), `Issue4816Table` (`ValueVarChar?`, `ValueNVarChar?` both private-set).

#### Models/ManyToMany -- entity and context detail

`ManyToManyContextBase` (`Tests/EntityFrameworkCore/Models/ManyToMany/ManyToManyContextBase.cs`) -- `#if !NETFRAMEWORK`; abstract `DbContext` with 16 `DbSet`s across 8 M:N structural scenarios. `OnModelCreating` configures all 8 scenarios with `HasData` seeds. Per-provider subclasses (`MySql/`, `PostgreSQL/`, `SQLServer/`, `SQLite/`) are trivial primary-constructor subclasses (now bodiless `;` form) that forward `DbContextOptions`.

The 8 M:N scenarios and their entity sets:

| Scenario | Entities / join type | Key structural feature |
|---|---|---|
| 1. Implicit single-key | `MmStudent` M:N `MmCourse` (implicit, no join entity) | EF auto-creates shadow join table |
| 2. Explicit with payload | `MmOrder` M:N `MmProduct` via `MmOrderProduct` (has `Qty`) | `UsingEntity<MmOrderProduct>` |
| 3. Composite-key | `MmProject {OrgId, Code}` M:N `MmMember` via `MmProjectMember` | Composite FK `{OrgId, Code}` on join entity |
| 4. Self-referencing | `MmPerson` M:N `MmPerson` (Friends / FriendsOf) via `MmFriendship` | Self-ref with two discriminated nav collections |
| 5. Two distinct pairs | `MmUser` M:N `MmTeam` via both `MmMembership` (Teams) and `MmLeadership` (LedTeams) | Same entity pair, two separate join tables |
| 6. Two implicit pairs (unsupported) | `MmDoc` M:N `MmLabel` (Primary + Secondary) | Expected to throw "implicit many-to-many" error in linq2db |
| 7. Field-mapped key | `MmAccount` (private `AccountId` field, renamed `account_id_col`) M:N `MmRole` | EF field-mapped key; no CLR property; unused-field warning suppressed via `CS0169`/`CS0649`/`CA1823` (Release-mode analyzer fix, PR #5615) |
| 8. Shadow key | `MmArticle` M:N `MmTag` (shadow `TagId`, renamed `tag_id_col`) | EF shadow property key; no CLR member |

#### Models/NpgSqlEntities -- entity detail

| Entity | Key columns | Purpose |
|---|---|---|
| `Event` | `Id`, `Name`, `Duration NpgsqlRange<DateTime>` | Tests `tsrange` column type via `HasColumnType("tsrange")` |
| `EventView` | `Name` | Keyless view mapped to `"EventsView"` schema `"views"` |
| `EntityWithArrays` | `Id`, `Guids Guid[]` | Tests Npgsql array column support |
| `EntityWithXmin` | `Id`, `xmin uint`, `Value` | Tests concurrency token via `IsRowVersion()` (EF8+) or `UseXminAsConcurrencyToken()` (older) |
| `TimeStampEntity` | `Id`, `Timestamp1 DateTime`, `Timestamp2 LocalDateTime`, `TimestampTZ1 DateTime`, `TimestampTZ2 DateTimeOffset`, `TimestampTZ3 Instant` | Tests NodaTime type mapping (`timestamp`, `timestamp with time zone`) |

`NpgSqlEntitiesContext` configures all five entities in `OnModelCreating`; `EventView` registered as keyless with `ToView(...)`.

#### Models/Shared -- entity detail

Strongly-typed ID pattern used by `IdTests`:

- `IHasId<T,TId>` / `IHasWriteableId<T,TId>` -- interfaces constraining entities to expose `Id<T,TId>`.
- `Id<T,TId>` (readonly struct) -- phantom-typed wrapper over `TId`; equality by `EqualityComparer<TId>.Default`; implicit `operator TId`.
- `IdValueConverter<TId,T>` -- EF `ValueConverter<Id<T,TId>, TId>`: identity conversion (stores raw value as-is).
- `IdValueConverterSelector` -- extends EF `ValueConverterSelector`; detects `Id<,>` generic properties and injects the appropriate `IdValueConverter` automatically.
- `DataContextExtensions` -- `InsertAsId<T>(IDataContext, T)` helper wrapping `InsertWithInt64Identity` + `AsId`.
- `ModelBuilderExtensions` -- four `ModelBuilder` extension methods: `UseIdAsKey` (auto-detects `Id<,>` properties -> FK/PK relationships), `UseSnakeCase` (applies snake_case to all table/column/index names; `#if NETFRAMEWORK`-gated API variants), `UseOneIdSequence<T>` (attaches a single DB sequence to all `Id<T,long>` PKs), `UsePermanentId` / `UseCode` (unique-index helpers).
- Entities: `Entity` (Id, Name, nav Details/Children/Items), `Detail` (Id, MasterId, nav SubDetails), `SubDetail` (Id, MasterId), `Item` (Id, Name), `Child` (Id, ParentId, nav Parent), `Entity2Item` (composite key EntityId+ItemId join table).
- `IdTestContext` -- `DbContext` with all 5 entity `DbSet`s; `OnModelCreating` calls `UseSnakeCase().UseIdAsKey().UseOneIdSequence<long>("test", ...)`.

#### Models/ValueConversion -- entity detail

Parallel to `Models/Shared` but for `ConvertorTests`; key difference is `IdValueConverter<TEntity>` (long-only specialization) applies an intentional `id + 1` / `key - 1` offset to verify round-trip through EF value conversion:

- `IEntity<TKey>` -- interface with read-only `Id TKey`.
- `Id<TEntity,TKey>` (readonly struct) -- same phantom-type pattern as `Shared.Id`; `Id.AsId<T,long>()` and `AsId<T,Guid>()` static helpers.
- `IdValueConverter<TKey,TEntity>` -- bidirectional EF converter, identity mapping.
- `IdValueConverter<TEntity>` (long specialization) -- stores `id.Value + 1`, restores `key - 1`; intentional offset verifies converter is active.
- `IdValueConverterSelector` -- same pattern as `Shared.IdValueConverterSelector`; handles both generic `IdValueConverter<,>` and long-specific `IdValueConverter<>` paths.
- `SubDivision` -- entity implementing `IEntity<long>` with `Id<SubDivision,long>`, `PermanentId Guid`, `Code`, `Name`, `IsDeleted?`.
- `ConvertorContext` -- minimal `DbContext` with single `DbSet<SubDivision> Subdivisions`.

#### Models/JsonConverter -- entity detail

- `LocalizedString` -- POCO with `English`, `German`, `Slovak` string properties; serialized to JSON via `JsonConvert.SerializeObject`.
- `EventScheduleItemBase` -- `Id int`, `NameLocalized LocalizedString` (JSON column `NameLocalized_JSON` via EF converter), `JsonColumn string?`.
- `EventScheduleItem` -- extends `EventScheduleItemBase`; adds `CrashEnum CrashEnum` (`tinyint`) and `GuidColumn Guid` (`uniqueidentifier`).
- `CrashEnum` -- `byte`-backed enum (`OneValue=0`, `OtherValue=1`); named for the bug it was created to reproduce.
- `JsonConvertContext` -- `DbContext` registering `EventScheduleItem` table; wires `NameLocalized_JSON` Newtonsoft converter; registers `JSON_VALUE` EF db-function with `#if !NETFRAMEWORK`-gated `SqlFunctionExpression` overload differences.

## Key types

| Type | File | Role |
|---|---|---|
| `ContextTestBase<TContext>` | `Tests/EntityFrameworkCore/ContextTestBase.cs` | Abstract base for all EFCore test fixtures; owns `CreateContext()`, DB-init, `ProviderSetup()` |
| `NorthwindContextTestBase` | `Tests/EntityFrameworkCore/NorthwindContextTestBase.cs` | Northwind-specific `ContextTestBase`; seeds DB via `NorthwindData.Seed()` |
| `EFDataSourcesAttribute` | `Tests/EntityFrameworkCore/Utilities/EFDataSourcesAttribute.cs` | NUnit parameter source: all EF-capable user providers (exclusion mode) |
| `EFIncludeDataSourcesAttribute` | `Tests/EntityFrameworkCore/Utilities/EFIncludeDataSourcesAttribute.cs` | NUnit parameter source: intersection of listed + EF-capable providers |
| `TestContextTracker` | `Tests/EntityFrameworkCore/ContextTestBase.cs` | Static `Dictionary<connectionString, Type>` -- DB-init idempotency guard |
| `NorthwindContextBase` | `Tests/EntityFrameworkCore/Models/Northwind/NorthwindContext.cs` | `DbContext` with full Northwind `DbSet`s, `QueryFilter` on `Product`, `ISoftDelete` global filter. `#if EF10_OR_GREATER` (EF10 and EF11): both upgrade to **named** filters (`HasQueryFilter("ProductIdFilter", ...)` + `HasQueryFilter("NotDiscontinued", ...)` on `Product`; `HasQueryFilter("SoftDeleteFilter", ...)` for the soft-delete base filter) so multiple named filters coexist and can be selectively disabled via `IgnoreQueryFilters([key])`; pre-EF10 keeps single-anonymous-filter semantics (a later `HasQueryFilter` call replaces the earlier one) |
| `IssueContextBase` | `Tests/EntityFrameworkCore/Models/IssueModel/IssueContextBase.cs` | `DbContext` for regression tests; holds ~39 `DbSet`s across all tracked issues (includes `Issue6181TableOnes`/`Issue6181TableTwos`) |
| `TestInterceptor` | `Tests/EntityFrameworkCore/Interceptors/TestInterceptor.cs` | Base class for all test interceptors; `HasInterceptorBeenInvoked` + `ResetInvocations()` |
| `TestEfCoreAndLinqToDBComboInterceptor` | `Tests/EntityFrameworkCore/Interceptors/TestEfCoreAndLinqToDBComboInterceptor.cs` | Implements both linq2db `ICommandInterceptor` and EF `IDbCommandInterceptor` |
| `LinqToDBContextOptionsBuilderExtensions` | `Tests/EntityFrameworkCore/Interceptors/Extensions/...cs` | `UseEfCoreRegisteredInterceptorsIfPossible()` -- bridges EF interceptors into linq2db |
| `TestLoggerProvider` | `Tests/EntityFrameworkCore/Logging/TestLoggerProvider.cs` | `ILoggerProvider` wiring test log output to `BaselinesManager` |
| `ModelBuilderExtensions` | `Tests/EntityFrameworkCore/Models/Shared/ModelBuilderExtensions.cs` | `UseIdAsKey`, `UseSnakeCase`, `UseOneIdSequence` -- configure strongly-typed ID model conventions |
| `IdValueConverterSelector` | `Tests/EntityFrameworkCore/Models/Shared/IdValueConverter.cs` | EF `ValueConverterSelector` that auto-injects `IdValueConverter` for `Id<,>` properties |
| `NorthwindData` | `Tests/EntityFrameworkCore/Models/Northwind/NorthwindData.cs` | DB seeder + in-memory `IAsyncQueryProvider` wrapper; `ShadowStateAccessRewriter` rewrites EF shadow-property expressions |
| `Issue5355LicenseProfile` / `Issue5355Customer` | `Tests/EntityFrameworkCore/Models/IssueModel/IssueEntities.cs` | Issue #5355 entities: `IIssue5355Profile` interface + abstract base + sealed derived |
| `Issue5547CustomerShare` | `Tests/EntityFrameworkCore/Models/IssueModel/IssueEntities.cs` | Issue #5547: FK-nav entity used to exercise transparent-identifier `Select(s => s.Customer)` paths through `FilterIssue5355License` |
| `Issue5585Customer` / `Issue5585CustomerShare` / `Issue5585User` | `Tests/EntityFrameworkCore/Models/IssueModel/IssueEntities.cs` | Issue #5585: three-entity M:N cluster (`Customer` 1:N `Share` M:N `User`); `#if !NETFRAMEWORK` |
| `Issue5388Task` | `Tests/EntityFrameworkCore/Models/IssueModel/IssueEntities.cs` | Issue #5388: `bool IsArchived` stored as `smallint` via `HasConversion<short>()` |
| `ManyToManyContextBase` | `Tests/EntityFrameworkCore/Models/ManyToMany/ManyToManyContextBase.cs` | `DbContext` for M:N tests; 8 structural M:N scenarios; `#if !NETFRAMEWORK` |
| `ManyToManyTests` | `Tests/EntityFrameworkCore/Tests/ManyToManyTests.cs` | M:N translation test fixture; ~30 tests covering all 8 scenarios; `#if !NETFRAMEWORK` |
| `BulkCopyIdentityTable` | `Tests/EntityFrameworkCore/Models/IssueModel/IssueEntities.cs` | BulkCopy identity sequence test table; not a `DbSet<>` in `IssueContextBase` |
| `FilterIssue5355License<T>` | `Tests/EntityFrameworkCore/Tests/IssueTests.cs` | Static extension on `IQueryable<T> where T : IIssue5355Profile`; applies `licenseFilter.Contains(x.Profile.License)` predicate |
| `SqlTransparentExpressionTests` | `Tests/EntityFrameworkCore/Tests/SqlTransparentExpressionTests.cs` | Standalone fixture: forces `SqlTransparentExpression` cctor via `RuntimeHelpers.RunClassConstructor`; guards against `TypeInitializationException` regression (PR #5546) |
| `DataProviderCacheTests` | `Tests/EntityFrameworkCore/Tests/DataProviderCacheTests.cs` | Guards that `LinqToDBForEFTools.GetDataProvider` does not share a provider between servers when the EF options carry no connection string (PostgreSQL only) |
| `MappingSchemaCacheTests` | `Tests/EntityFrameworkCore/Tests/MappingSchemaCacheTests.cs` | Mapping-schema cache identity/partitioning and non-retention tests (`GetMappingSchema`, `GetMetadataReader`) |
| `Issue5975TableOne` / `Issue5975TableTwo` | `Tests/EntityFrameworkCore/Models/IssueModel/IssueEntities.cs` | Issues #5975/#5976/#5981: date entities with a CLR-only +1h/-1h `DateTime` value converter |
| `Issue6181TableOne` / `Issue6181TableTwo` / `Issue6181Stamp` | `Tests/EntityFrameworkCore/Models/IssueModel/IssueEntities.cs` | Issue #6181: date entities whose converters delegate to other `ValueConverter` instances (nested, overriding, argument-counting) |

## Files (Tier 1 / Tier 2)

There are no declared Tier-1 files for this area (row says `(none)`). See AUDIT-NOTE for proposed anchors.

### Tier 2 (read this run -- 135 of 172)

#### Previously read (run 1 -- 36 files)

| File | Notes |
|---|---|
| `Tests.EntityFrameworkCore.EF10.csproj` | EF10 csproj -- anchor candidate |
| `Tests.EntityFrameworkCore.EF3.csproj` | EF3 csproj |
| `Tests.EntityFrameworkCore.props` | Shared props -- anchor candidate |
| `ContextTestBase.cs` | Core test base -- anchor candidate |
| `NorthwindContextTestBase.cs` | Northwind test base |
| `Tests/ToolsTests.cs` | Primary integration fixture -- anchor candidate |
| `Tests/ToolsTests.cs` (#6345 pair) | `ClientSideDateTimeAddDaysKeepsIncrement` (`Tests/EntityFrameworkCore/Tests/ToolsTests.cs:904`): captured `DateTime?` `.Value.AddDays(1)` in a `Where` must not render `NULL,` and must match EF's count; `[ActiveIssue(6345)]`-gated on AllSqlServer and AllSQLite. `ClientSideDateTimeOffsetToUnixTimeIsNotZero` (`:935`): captured `DateTimeOffset.ToUnixTimeSeconds()/ToUnixTimeMilliseconds()` in a projection must be non-zero; SqlServer gated under `#if !NETFRAMEWORK` (EF Core 3.1 leaves the call on the client), SQLite passes. Both use `[EFIncludeDataSources(AllSqlServer, AllSQLite)]` |
| `Tests/InterceptorTests.cs` | Interceptor surface tests |
| `Tests/IssueTests.cs` (partial) | Regression fixture |
| `Tests/ForMappingTests.cs` (partial) | Mapping fixture |
| `Tests/ConvertorTests.cs` (partial) | Value-converter fixture |
| `Tests/IdTests.cs` (partial) | Typed-ID fixture |
| `Tests/InheritanceTests.cs` (partial) | Inheritance fixture |
| `Tests/NpgSqlTests.cs` (partial) | Npgsql-specific fixture |
| `Tests/SQLiteTests.cs` | SQLite provider fixture |
| `Tests/FSharpTests.cs` | F# interop fixture (`#if EF8`) |
| `Tests/CustomContextIssueTests.cs` (partial) | Issue tests with custom DB setup |
| `Interceptors/TestInterceptor.cs` | Interceptor base |
| `Interceptors/TestCommandInterceptor.cs` | Command interceptor |
| `Interceptors/TestEfCoreAndLinqToDBComboInterceptor.cs` | Combo interceptor |
| `Interceptors/Extensions/LinqToDBContextOptionsBuilderExtensions.cs` | EF->linq2db interceptor bridge |
| `Logging/TestLoggerProvider.cs` | Logger provider |
| `Logging/TestLogger.cs` (partial) | Logger impl |
| `Models/Northwind/NorthwindContext.cs` | Northwind base `DbContext` |
| `Models/Northwind/SQLServer/NorthwindContext.cs` | SQL Server `NorthwindContext` |
| `Models/IssueModel/IssueContextBase.cs` | Issue test `DbContext` |
| `Models/ForMapping/ForMappingContextBase.cs` | ForMapping test `DbContext` |
| `Models/Inheritance/InheritanceContext.cs` | Inheritance test `DbContext` |
| `Models/NpgSqlEntities/` (via NpgSqlTests imports) | Npgsql entity context |
| `Utilities/EFDataSourcesAttribute.cs` | Provider-selection attribute |
| `Utilities/EFIncludeDataSourcesAttribute.cs` | Provider-inclusion attribute |
| `Utilities/AAA.cs` | Arrange/Act/Assert DSL |
| `Utilities/QueryableExtensions.cs` | `AsLinqToDB`/`AsTracking` helpers |
| `Tests/Base/TestConfiguration.cs` (EFProviders field) | `EFProviders` list (cross-area read) |

#### Read (run 2 -- 92 files)

**Interceptors/**

| File | Notes |
|---|---|
| `Interceptors/TestConnectionInterceptor.cs` | `IConnectionInterceptor`: 4 events (opened/opening, sync+async) |
| `Interceptors/TestDataContextInterceptor.cs` | `IDataContextInterceptor`: 4 events (closed/closing, sync+async) |
| `Interceptors/TestEntityServiceInterceptor.cs` | `IEntityServiceInterceptor`: `EntityCreated` single event |

**Logging/**

| File | Notes |
|---|---|
| `Logging/LogMessageEntry.cs` | `readonly record struct` for a captured log line (message + console color metadata) |
| `Logging/NullExternalScopeProvider.cs` | Singleton no-op `IExternalScopeProvider` |
| `Logging/NullScope.cs` | Singleton no-op `IDisposable` scope |
| `Logging/TestLoggerExtensions.cs` | `ILoggingBuilder.AddTestLogger()` extension registering `TestLoggerProvider` |

**Models/ForMapping/**

| File | Notes |
|---|---|
| `Models/ForMapping/WithIdentity.cs` | `Id int`, `Name` -- identity-column test entity |
| `Models/ForMapping/NoIdentity.cs` | `Id Guid`, `Name` -- non-identity key test entity |
| `Models/ForMapping/SkipModesTable.cs` | `Id`, `InsertOnly?`, `UpdateOnly?`, `ReadOnly?` -- skip-mode column tests |
| `Models/ForMapping/UIntTable.cs` | `ID int` + 6 unsigned-int fields -- unsigned type-mapping tests |
| `Models/ForMapping/StringTypes.cs` | `Id`, `AsciiString?`, `UnicodeString?` -- unicode vs ASCII string tests |
| `Models/ForMapping/TypesTable.cs` | `Id`, `DateTime?`, `String?` -- datetime/string column type tests |
| `Models/ForMapping/WithDuplicateProperties.cs` | Base `Value string?` + derived `new Value int?` -- property-hiding tests |
| `Models/ForMapping/WithInheritance.cs` + `WithInheritanceA/A1/A2` | TPH hierarchy with `Discriminator` string |
| `Models/ForMapping/Npgsql/ForMappingContext.cs` | Npgsql subcontext: `UseIdentityAlwaysColumn()` for `WithIdentity` |
| `Models/ForMapping/MySql/ForMappingContext.cs` | MySQL subcontext (renamed from `Pomelo/`): `UseMySqlIdentityColumn()` gated `#if EF_MYSQL` (was `#if !NET10_0`) |
| `Models/ForMapping/SQLite/ForMappingContext.cs` | SQLite subcontext: no provider-specific identity config |
| `Models/ForMapping/SQLServer/ForMappingContext.cs` | SQL Server subcontext: `UseIdentityColumn()` + `StringTypes` unicode + `TypesTable` max-length |

**Models/IssueModel/**

| File | Notes |
|---|---|
| `Models/IssueModel/Issue117Entities.cs` | `Patent` + `PatentAssessment` -- 1:1 with `DeleteBehavior.Restrict` |
| `Models/IssueModel/Issue73Entity.cs` | Self-referential tree entity (`Id`, `ParentId?`, `Childs`) |
| `Models/IssueModel/IssueContext.cs` | Provider-agnostic `DbContext` for Issue73 + Issue117 entities; seeds `Issue73Entity` data |
| `Models/IssueModel/MySql/IssueContext.cs` | MySQL subcontext (renamed from `Pomelo/`): `Issue4640Table.Items` -> `text` column type |
| `Models/IssueModel/SQLite/IssueContext.cs` | SQLite subcontext: `Issue4640Table.Items` -> `text` column type |
| `Models/IssueModel/PostgreSQL/IssueEntities.cs` | PostgreSQL-specific entities: `PostgreTable` (tsVector), `Issue155Table` (int[] arrays), `Issue4641/4643/4667Table` |
| `Models/IssueModel/SQLServer/IssueEntities.cs` | SQL Server-specific entities: `Issue129Table`, `Issue4816Table` (private-set properties) |

**Models/JsonConverter/**

| File | Notes |
|---|---|
| `Models/JsonConverter/LocalizedString.cs` | POCO: `English`, `German`, `Slovak` -- JSON serialization target |
| `Models/JsonConverter/EventScheduleItemBase.cs` | Base: `Id`, `NameLocalized LocalizedString` (JSON col), `JsonColumn string?` |
| `Models/JsonConverter/EventScheduleItem.cs` | Derived: adds `CrashEnum`, `GuidColumn Guid` |
| `Models/JsonConverter/CrashEnum.cs` | `byte`-backed enum (`OneValue=0`, `OtherValue=1`) |
| `Models/JsonConverter/JsonConvertContext.cs` | `DbContext` mapping `EventScheduleItem`; wires Newtonsoft JSON converter + `JSON_VALUE` db-function (with `#if !NETFRAMEWORK` overload) |

**Models/Northwind/**

| File | Notes |
|---|---|
| `Models/Northwind/BaseEntity.cs` | `IsDeleted bool`; `ISoftDelete` interface; base for all Northwind entities |
| `Models/Northwind/Category.cs` | `CategoryId`, `CategoryName`, `Description`, `Picture byte[]`; nav `Products` |
| `Models/Northwind/Customer.cs` | `CustomerId (string)`, address fields; nav `Orders`, `CustomerCustomerDemo` |
| `Models/Northwind/CustomerCustomerDemo.cs` | M:M join: `CustomerId + CustomerTypeId` |
| `Models/Northwind/CustomerDemographics.cs` | `CustomerTypeId (string)`, `CustomerDesc`; nav `CustomerCustomerDemo` |
| `Models/Northwind/CustomerOrderHistory.cs` | Keyless: `ProductName`, `Total` (stored-proc result) |
| `Models/Northwind/CustomerQuery.cs` | Keyless: `CompanyName`, `OrderCount`, `SearchTerm` |
| `Models/Northwind/CustomerView.cs` | Keyless view projection; `IsLondon` computed `[NotMapped]` |
| `Models/Northwind/Employee.cs` | `EmployeeId`, HR fields, self-ref `ReportsTo`; nav `EmployeeTerritories`, `Orders` |
| `Models/Northwind/EmployeeTerritory.cs` | M:M join: `EmployeeId + TerritoryId` |
| `Models/Northwind/Order.cs` | `OrderId`, shipping fields; nav `Customer`, `Employee`, `ShipViaNavigation`, `OrderDetails` |
| `Models/Northwind/OrderDetail.cs` | `OrderId + ProductId` composite PK; `UnitPrice`, `Quantity`, `Discount` |
| `Models/Northwind/Product.cs` | `ProductId`, `ProductName`, `Discontinued`; nav `Category`, `Supplier`, `OrderDetails` |
| `Models/Northwind/Region.cs` | `RegionId`, `RegionDescription`; nav `Territories` |
| `Models/Northwind/NorthwindData.cs` | DB seeder + in-memory `IAsyncQueryProvider`; `ShadowStateAccessRewriter` rewrites `EF.Property` calls |
| `Models/Northwind/NorthwindData.Objects.cs` | `<auto-generated>` large seed-data file with `CreateCustomers/Employees/Orders/Products/...` factory arrays (>1 MB) |

**Models/Northwind/SQLServer/**

| File | Notes |
|---|---|
| `SQLServer/BaseEntityMap.cs` | `BaseEntityMap<T> : IEntityTypeConfiguration<T>` -- sets `IsDeleted.HasDefaultValue(false)` |
| `SQLServer/CategoriesMap.cs` | `CategoryID` rename, index, `Description`/`Picture` column types |
| `SQLServer/CustomersMap.cs` | `CustomerID` rename, 4 indexes, field max-lengths |
| `SQLServer/CustomerCustomerDemoMap.cs` | Composite PK non-clustered; FK constraint names |
| `SQLServer/CustomerDemographicsMap.cs` | PK non-clustered; `CustomerDesc` as `nvarchar(max)` |
| `SQLServer/EmployeesMap.cs` | `EmployeeID` rename; `Photo`/`Notes` max types; self-FK |
| `SQLServer/EmployeeTerritoriesMap.cs` | Composite PK non-clustered; FK names |
| `SQLServer/OrderMap.cs` | `OrderID` rename; `Freight` as `money`; 6 indexes; 3 FKs |
| `SQLServer/OrderDetailsMap.cs` | `ToTable("Order Details")`; composite PK; `UnitPrice` as `money` |
| `SQLServer/ProductsMap.cs` | `IsTemporal()` `#if !NETFRAMEWORK`; category/supplier FKs |
| `SQLServer/RegionMap.cs` | PK non-clustered |
| `SQLServer/ShippersMap.cs` | `ShipperID` rename |
| `SQLServer/SuppliersMap.cs` | `SupplierID` rename; 2 indexes |
| `SQLServer/TerritoriesMap.cs` | PK non-clustered; FK to `Region` |

**Models/NpgSqlEntities/**

| File | Notes |
|---|---|
| `Models/NpgSqlEntities/Event.cs` | `Id`, `Name`, `Duration NpgsqlRange<DateTime>` -- `tsrange` column |
| `Models/NpgSqlEntities/EventView.cs` | Keyless `Name`; mapped to `"EventsView"` in schema `"views"` |
| `Models/NpgSqlEntities/EntityWithArrays.cs` | `Id`, `Guids Guid[]` -- Npgsql array support |
| `Models/NpgSqlEntities/EntityWithXmin.cs` | `Id`, `xmin uint`, `Value` -- concurrency token via `IsRowVersion`/`UseXminAsConcurrencyToken` |
| `Models/NpgSqlEntities/TimeStampEntity.cs` | 5 timestamp columns mixing `DateTime`, `LocalDateTime` (NodaTime), `DateTimeOffset`, `Instant` |
| `Models/NpgSqlEntities/NpgSqlEntitiesContext.cs` | `DbContext` registering all 5 entities; configures `tsrange`, `IsRowVersion`, NodaTime column types |

**Models/Shared/**

| File | Notes |
|---|---|
| `Models/Shared/IHasId.cs` | `IHasId<T,TId>` + `IHasWriteableId<T,TId>` interfaces |
| `Models/Shared/Id.cs` | `Id<T,TId>` phantom-typed readonly struct; `Id.AsId` static helpers |
| `Models/Shared/IdValueConverter.cs` | `IdValueConverter<TId,T>` (identity) + `IdValueConverterSelector` |
| `Models/Shared/ModelBuilderExtensions.cs` | `UseIdAsKey`, `UseSnakeCase`, `UseOneIdSequence`, `UsePermanentId`, `UseCode` |
| `Models/Shared/DataContextExtensions.cs` | `InsertAsId<T>` linq2db helper |
| `Models/Shared/IdTestContext.cs` | `DbContext`: 5 `DbSet`s; uses `UseSnakeCase().UseIdAsKey().UseOneIdSequence` |
| `Models/Shared/Entity.cs` | `Id<Entity,long>`, `Name`; nav `Details`, `Children`, `Items` |
| `Models/Shared/Detail.cs` | `Id<Detail,long>`, `MasterId`, `Name`; nav `SubDetails` |
| `Models/Shared/SubDetail.cs` | `Id<SubDetail,long>`, `MasterId`, `Name` |
| `Models/Shared/Item.cs` | `Id<Item,long>`, `Name` |
| `Models/Shared/Child.cs` | `Id<Child,long>`, `ParentId Id<Entity,long>`, `Name` |
| `Models/Shared/Entity2Item.cs` | Composite-key join: `EntityId + ItemId` |

**Models/ValueConversion/**

| File | Notes |
|---|---|
| `Models/ValueConversion/IEntity`1.cs` | `IEntity<TKey>` interface with read-only `Id TKey` |
| `Models/ValueConversion/Id`2.cs` | `Id<TEntity,TKey>` phantom struct; `Id.AsId` helpers for `long` and `Guid` |
| `Models/ValueConversion/IdValueConverter`2.cs` | `IdValueConverter<TKey,TEntity>` (identity) + `IdValueConverter<TEntity>` (long, applies `+-1` offset) |
| `Models/ValueConversion/IdValueConverterSelector.cs` | `ValueConverterSelector` detecting `Id<,>` properties; selects long vs generic converter path |
| `Models/ValueConversion/SubDivision.cs` | `IEntity<long>` entity: `Id<SubDivision,long>`, `PermanentId Guid`, `Code`, `Name`, `IsDeleted?` |
| `Models/ValueConversion/ConvertorContext.cs` | `DbContext` with `DbSet<SubDivision> Subdivisions` |

**Tests/**

| File | Notes |
|---|---|
| `Tests/JsonConvertTests.cs` | Single test `TestJsonConvert` ([AllSqlServer]): verifies JSON-serialized `LocalizedString` column + `JSON_VALUE` db-function via `.ToLinqToDB()` |
| `Tests/MySqlTests.cs` (renamed from `PomeloMySqlTests.cs`) | 3 tests: `SimpleProviderTest` (basic query), `TestFunctionTranslation` / `TestFunctionTranslationParameter` (Pomelo `string.Contains` issue #1801) |

**Utilities/**

| File | Notes |
|---|---|
| `Utilities/ExceptionExtensions.cs` | `Throw(this Exception)` returning `Unit` |
| `Utilities/Unit.cs` | Empty sentinel type for `ExceptionExtensions.Throw` return |
| `Utilities/StringExtensions.cs` | `ToSnakeCase(string)` using compiled/generated regex; used by `ModelBuilderExtensions.UseSnakeCase` |
| `Utilities/TypeExtensions.cs` | `UnwrapNullable(Type?)` -- strips `Nullable<T>` |
| `Utilities/Polyfills.cs` | `#if NETFRAMEWORK` shims: `HasDatabaseName`, `ArgumentNullException.ThrowIfNull`, `Enumerable.ToHashSet` |

#### Read (run 3 -- delta at sha 4a478ff1)

| File | Notes |
|---|---|
| `Models/IssueModel/IssueContextBase.cs` | Added `DbSet<Issue5355LicenseProfile>`, `DbSet<Issue5355Customer>`; added `OnModelCreating` for `Issue5388Task` (bool-as-smallint) and `Issue5355LicenseProfile`/`Issue5355Customer` (seeded data + FK) |
| `Models/IssueModel/IssueEntities.cs` | Added `IIssue5355Profile` interface, `Issue5355CustomerBase` abstract, `Issue5355LicenseProfile`, `Issue5355Customer`; added `Issue5388Task`; added `BulkCopyIdentityTable` |
| `Tests/IssueTests.cs` | Added `Issue5355_ContainsViaIEnumerableInGenericMethod`, `Issue5355_ContainsViaArrayInGenericMethod`, `ConstantAndValueConversion` (Issue5388), `BulkCopy_Sequence_AsIdentity` (`#if !NETFRAMEWORK`, SQL Server + PostgreSQL only); added `FilterIssue5355License<T>` static extension in `TestExtensions` |

#### Read (this run -- delta at sha 2e67bafc)

| File | Notes |
|---|---|
| `Models/IssueModel/IssueContextBase.cs` | Added `DbSet<Issue5547CustomerShare>`; added `OnModelCreating` for `Issue5547CustomerShare` (FK to `Issue5355Customer`, seeds 3 rows) |
| `Models/IssueModel/IssueEntities.cs` | Added `Issue5547CustomerShare` sealed class (`Id`, `CustomerId`, `Customer Issue5355Customer`) |
| `Tests/IssueTests.cs` | Added `Issue5547_ContainsThroughQueryableShapes`: parameterized by `Issue5547QueryableShape` enum (5 values); calls `FilterIssue5355License` on source shaped as direct DbSet, `Select(s => s.Customer)`, where-then-select, select-then-where, or select-distinct; exercises transparent-identifier paths through the linq2db bridge |
| `Tests/SqlTransparentExpressionTests.cs` | New fixture (PR #5546): single test `TypeInitializerDoesNotThrow` -- reflects into `EFCoreMetadataReader.SqlTransparentExpression` nested type and calls `RuntimeHelpers.RunClassConstructor` to force cctor; guards against `TypeInitializationException` from a wrong constructor signature in the static field initializer (silent on desktop CLR due to `beforefieldinit`, fatal on Mono/Android AOT) |
Read (this run -- delta at sha b3340aa9):
- `AssemblyInfo.TestProgress.cs` (new: `[assembly: TestProgressReporter]` for all EF csproj assemblies; opt-in live progress heartbeat)
- `Models/IssueModel/IssueContextBase.cs` (re-read: added `DbSet<Issue5585Customer/Share/User>` `#if !NETFRAMEWORK`; `OnModelCreating` for all three with M:N `UsingEntity` and `HasData` seeds)
- `Models/IssueModel/IssueEntities.cs` (re-read: added `Issue5585CustomerBase`, `Issue5585Customer`, `Issue5585CustomerShare`, `Issue5585User` in `#region Issue 5585`)
- `Models/ManyToMany/ManyToManyContextBase.cs` (new: 16 DbSets, 8 M:N scenario configs, `#if !NETFRAMEWORK`)
- `Models/ManyToMany/ManyToManyEntities.cs` (new: 20+ entity and join-table classes for all 8 scenarios, `#if !NETFRAMEWORK`)
- `Models/ManyToMany/Pomelo/ManyToManyContext.cs` (new: trivial Pomelo subcontext)
- `Models/ManyToMany/PostgreSQL/ManyToManyContext.cs` (new: trivial PostgreSQL subcontext)
- `Models/ManyToMany/SQLServer/ManyToManyContext.cs` (new: trivial SQL Server subcontext)
- `Models/ManyToMany/SQLite/ManyToManyContext.cs` (new: trivial SQLite subcontext)
- `Tests/IssueTests.cs` (re-read: added `Issue5585_ManyToManyDirectAny`, `Issue5585_ManyToManyNestedAny`, both `#if !NETFRAMEWORK`)
- `Tests/ManyToManyTests.cs` (new: `ManyToManyTests` fixture with ~30 tests across 8 M:N scenarios, `#if !NETFRAMEWORK`)

#### Read (this run -- delta at sha 05150894)

| File | Notes |
|---|---|
| `Tests/DataProviderCacheTests.cs` | New fixture: PostgreSQL provider-cache keying when no connection string is available |
| `Tests/MappingSchemaCacheTests.cs` | New fixture: 5 tests on mapping-schema identity, partitioning by provider/replaced services, and weak retention |
| `Tests/MySqlTests.cs` | Renamed from `PomeloMySqlTests.cs`, body unchanged, no longer EF10-excluded |
| `Models/*/MySql/*` (Northwind 14 files, ForMapping, IssueModel, ManyToMany) | Folder and namespace rename `Pomelo` -> `MySql`. Only `ForMapping/MySql/ForMappingContext.cs` changed content (dropped `#if !NET10_0`) |
| `ContextTestBase.cs`, `TestBase.cs`, `NorthwindContextTestBase.cs` | `useNodaTime` parameter, `ClearAllPools`, `[SetUp]`, SQLite file-DB forcing, MySQL guards removed |
| `Models/IssueModel/IssueContextBase.cs`, `IssueEntities.cs` | Issue5975 entities and value-converter configuration |
| `Models/Northwind/NorthwindContext.cs` | Soft-delete filter references context property directly |
| `Models/ForMapping/WithInheritance.cs`, `Models/ManyToMany/*/ManyToManyContext.cs`, `Utilities/Unit.cs` | Style-only: empty class bodies turned into `;` declarations |
| `Tests.EntityFrameworkCore.EF10.csproj` | `Microting.EntityFrameworkCore.MySql` added |
| `Tests/IssueTests.cs`, `CustomContextIssueTests.cs`, `ToolsTests.cs`, `FSharpTests.cs`, `InterceptorTests.cs` | New tests, gate rewrites, signature updates (see Subsystems and Known issues) |
| `Tests/ConvertorTests.cs`, `IdTests.cs`, `ForMappingTests.cs`, `ManyToManyTests.cs`, `Providers.md` | Signature/namespace updates, provider table now lists Microting fork for net10.0 |

#### Delta at sha 50e1a763 (EF8/EF9 test projects dropped, EF11 added, #6463 renames, #6303 interceptor cache key)

| File | Notes |
|---|---|
| `Utilities/EFTestProviders.cs` | New. `EFTestProviders.Supported` narrows `TestConfiguration.EFProviders` by `EF_MYSQL`; consumed by both data-source attributes |
| `Tests.EntityFrameworkCore.EF11.csproj` | New `net11.0` csproj, see layout table |
| `Tests.EntityFrameworkCore.EF8.csproj`, `Tests.EntityFrameworkCore.EF9.csproj` | Deleted |
| `Tests/InterceptorTests.cs`, `Tests/MySqlTests.cs`, `Tests/ToolsTests.cs` | New tests, see fixture table |

## Inbound / outbound dependencies

**Inbound:**
- Nothing depends on TESTS-EFCORE; it is a leaf test assembly.

**Outbound:**
- **EFCORE** -- the primary production dependency. Every test fixture exercises `LinqToDBForEFTools`, `LinqToDBForEFToolsImplDefault`, `EFCoreMetadataReader`, `TransformExpressionVisitor`, `LinqToDBForEFToolsDataConnection`, `LinqToDBOptionsExtension`. `SqlTransparentExpressionTests` directly reflects into `EFCoreMetadataReader` to exercise the `SqlTransparentExpression` nested type's cctor. `ManyToManyTests` exercises the M:N many-to-many join table translation path in `EFCoreMetadataReader`. Delta: `InterceptorTests` now also drives `LinqToDBForEFTools.Implementation` / `LinqToDBForEFToolsImplDefault.TransformExpression` / `GetCurrentContext` and the core `IInterceptorCacheKey` + `IInterceptable<IQueryExpressionInterceptor>` (`LinqToDB.Internal.Interceptors`), and `ToolsTests.PivotOperatorsOverADbSet` uses the core `Unpivot` / `Pivot` / `Cell` / `AsDictionary` LINQ extensions.
- **TESTS-INFRA** -- `ContextTestBase<T>` extends `TestBase`; `EFDataSourcesAttribute` / `EFIncludeDataSourcesAttribute` extend `DataSourcesBaseAttribute`; `TestConfiguration.EFProviders` is defined in `Tests/Base/TestConfiguration.cs`. Delta: `TestBase` now consumes `NoBaselinesAttribute` / `CustomTestContext.BASELINE_DISABLED` (PR #6061) and `TestComparers.GetDefault<T>()` (PR #6131) from the harness. `IssueTests` also reads `LinqToDB.Internal.Common.ErrorHelper.Error_ValueConverter_DivergentOperands` from the core library.
- **PROV-SQLSERVER** -- used by `ToolsTests.TestFunctions`, `TestCommandTimeout`, `TestCreateTempTable`, temporal-table tests; SQL Server NorthwindContext; `JsonConvertTests` (AllSqlServer only); SQL Server Fluent maps use `IsTemporal()`. Also used by `BulkCopy_Sequence_AsIdentity`.
- **PROV-SQLITE** -- used by `SQLiteTests`; default EF provider in many `[EFDataSources]` tests.
- **PROV-POSTGRES** -- used by `NpgSqlTests` (range, array, NodaTime); Northwind and IssueModel PostgreSQL context variants; `ForMapping/Npgsql` context. Also used by `BulkCopy_Sequence_AsIdentity`.
- **PROV-MYSQL** -- used by `MySqlTests` (formerly `PomeloMySqlTests`) and multi-provider tests (now also on EF10 via `Microting.EntityFrameworkCore.MySql`); `ForMapping/MySql`, `IssueModel/MySql`, `ManyToMany/MySql` and `Northwind/MySql` contexts.
- **INTERCEPTORS** -- `TestCommandInterceptor` / `TestConnectionInterceptor` / `TestEntityServiceInterceptor` implement INTERCEPTORS area interfaces; `LinqToDBContextOptionsBuilderExtensions` bridges EF-registered interceptors.
- **DATA** -- `BulkCopyType`, `DataOptions`, `DataConnection` (`CreateLinqToDBConnection`), `CreateTempTable`.
- **MAPPING** -- `MappingSchema`, `ColumnAttribute`, `AssociationAttribute` assertions in `ToolsTests.TestKey` and `TestAssociations`.

## Known issues / debt

- EF-version `DefineConstants` symbols: the EF10 and EF11 csprojs define `EF10`/`EF11` plus the capability symbols `EF10_OR_GREATER`, `EF_MYSQL`, `EF_FSHARP`. The EF3 csproj defines only `EF_MYSQL`, so there is still no `EF31` symbol and the contract is not symmetric with the production EFCORE area. Per-version test differences outside the capability guards are still handled by `#if NETFRAMEWORK` / `#if NET8_0_OR_GREATER` rather than EF-version symbols (the `NET8_0_OR_GREATER` guards now only separate net462 from the rest, since net8.0/net9.0 test targets no longer exist).
- `TestContextTracker.LastContexts` is a static `Dictionary<string, Type>` (not thread-safe, no locking). Multiple `TContext` types sharing a connection string will cause spurious re-initializations; the first test to run for a given `connectionString` wins.
- `CustomContextIssueTests` manually invalidates `TestContextTracker.LastContexts` by removing its connection string on every `GetConnectionString()` call, forcing schema recreation on each test. This is intentional but fragile if test ordering changes.
- `InheritanceTests.TestInheritanceBulkCopy` has a workaround `try { x = CreateContext(); } catch { x = CreateContext(); }` for an Npgsql EFCore bug (#3671). The bug may be resolved upstream; the workaround should be rechecked.
- (resolved by delta) MySQL tests used to be excluded from EF10 by removing the Pomelo reference. The EF10 csproj (and later EF11) reference `Microting.EntityFrameworkCore.MySql` instead and the `#if !NET10_0` guards were replaced by the `#if EF_MYSQL` capability guard in `ContextTestBase`, `CustomContextIssueTests` and `ForMappingContext` (`TestBase` has no MySQL guard left). MySQL-family `[ActiveIssue]` gates now omit `ErrorTypeName` because the exception type differs per TFM (`MySqlConnector.MySqlException` on net8.0+, `MySql.Data.MySqlClient.MySqlException` on net462).
- (resolved by delta, PR #6191) `FSharpTests` used to be gated `#if EF8`, which no test assembly defined (`DefineConstants` do not cross a `ProjectReference`), so it never ran. It is now `#if EF_FSHARP` (formerly `#if EF10`), defined by the EF10 and EF11 csprojs which each reference their own F# test project, so it runs on EF10 and EF11. F# EFCore interop remains untested against EF3 (EF8/EF9 test projects no longer exist).
- `NorthwindData.Objects.cs` is marked `<auto-generated>` to suppress analyzers but is a hand-maintained seed-data file exceeding 1 MB; file is not actually generated and the marker is a workaround, not a true generation artifact.
- `JsonConvertTests` has a `//TODO` comment noting that sub-property projection from a JSON column (e.g. `p.NameLocalized.English`) does not yet work through the linq2db bridge.
- `Models/Shared/IdValueConverter.cs` and `Models/ValueConversion/IdValueConverterSelector.cs` are near-duplicate implementations of the strongly-typed ID pattern (differing only in the `IHasId` vs `IEntity` interface constraint and the `+-1` test offset in `IdValueConverter<TEntity>`). No shared abstraction exists.
- (resolved by delta) `Models/ForMapping/MySql/ForMappingContext.cs` no longer gates `UseMySqlIdentityColumn()` on `#if !NET10_0`.
- `Issue5981_ReadConvertedDateWithNodaTime` is `[ActiveIssue(5981)]`-gated (PostgreSQL + NodaTime + converted date read path). The former EF8-only PostgreSQL restriction of the #5976 test is gone with the EF8 test project (no `NET8_0` guard remains under `Tests/EntityFrameworkCore`). Test names: `ReadConvertedDateWithNodaTime`, `ConcatOfConvertedDates`.
- Many formerly bare `[ActiveIssue]` gates in `IssueTests` were converted to issue-numbered, expectation-bearing gates (e.g. 3174, 4012, 4603, 4627, 4628, 4640, 4641, 4644, 4649, 4653, 4663, 4666, 4671). `Issue4624Test`, `Issue4643Test` and `Issue4662Test` lost their bare gates and `Issue4624Test` now seeds data and asserts the result row. Tests whose gate previously used a positional `TestProvName` (`[ActiveIssue(TestProvName.AllPostgreSQL)]`, binding the `issue` string ctor and thus gating every provider) were fixed to use `Configuration =`.
- `Issue5388Task` has no `DbSet<>` in `IssueContextBase` -- it is model-only (registered only via `modelBuilder.Entity<Issue5388Task>()`); test access is via `db.GetTable<Issue5388Task>()` through the linq2db bridge after EF `SaveChanges`. This asymmetry (EF writes, linq2db reads) is intentional to verify constant-value-conversion parity.
- `ManyToManyTests` scenario 6 (`MultipleImplicitPair_Throws`) deliberately tests unsupported behavior (two implicit M:N relationships between the same entity pair) and expects an exception containing "implicit many-to-many". This documents an intentional current limitation: the linq2db bridge cannot disambiguate multiple EF-auto-created shadow join tables for the same entity pair.
- `Issue5585` M:N entities and `ManyToMany` test infrastructure are both `#if !NETFRAMEWORK` -- there is no coverage of M:N translation on EF3 (net462).
- `BulkCopyIdentityTable` is not registered in `IssueContextBase` model at all -- test calls `ctx.BulkCopy(...)` directly via the EFCore extension bridge, then reads back via `db.GetTable<BulkCopyIdentityTable>()`. The table schema must be created externally or via a migration; behavior on providers that auto-create via `EnsureCreated` is untested for this entity.
- Issue6181 tests (names no longer carry the `Issue6181_` prefix): the former EF8-only PostgreSQL restriction via `#if NET8_0` is gone together with the EF8 test project, and every test uses `CreateContext(provider, useNodaTime: false)`. The clock scenario relies on a process-wide static `Issue6181TheClock` serialized by `Issue6181WithClock`; any new test touching `ClockDate` must take the same lock.
- `[NoBaselines]` (PR #6061) replaced scoped `using DisableBaseline` in `TestImplicitConnectionManagement` and `TestTemporalTables`; a future per-test baseline opt-out should use the attribute so `TestBase.OnBeforeTest` sees it.
- `SqlTransparentExpressionTests.TypeInitializerDoesNotThrow` uses `RuntimeHelpers.RunClassConstructor` to force the cctor -- if `SqlTransparentExpression` is ever moved out of `EFCoreMetadataReader` or renamed, the test silently passes (both `Assert.That(reader, Is.Not.Null, ...)` and `Assert.That(nested, Is.Not.Null, ...)` would fire first, but the test would still pass if the type is renamed and the null checks are not updated).

## See also

- [areas/EFCORE/INDEX.md](../EFCORE/INDEX.md) -- production EFCORE bridge; all test fixtures exercise this area.
- [areas/TESTS-INFRA/INDEX.md](../TESTS-INFRA/INDEX.md) -- `TestBase`, `DataSourcesBaseAttribute`, `TestConfiguration`; shared by all test projects.
- [areas/INTERCEPTORS/INDEX.md](../INTERCEPTORS/INDEX.md) -- `ICommandInterceptor`, `IConnectionInterceptor`, `IEntityServiceInterceptor` contracts tested here.
- [areas/PROV-SQLSERVER/INDEX.md](../PROV-SQLSERVER/INDEX.md) -- temporal table tests and SQL Server NorthwindContext.

<details><summary>Coverage</summary>

- Tier 1 (visited / total): 0 / 0 -- no Tier-1 anchors declared; see AUDIT-NOTE for proposed anchors
- Tier 2 (visited / total): 160 / 197 (81.2%)
- Tier 3 (skipped, logged): 3 (the 3 csproj files EF3/EF10/EF11 -- counted, not read as .cs, the EF8/EF9 csprojs were deleted this run)

Read (run 1):
- `Tests.EntityFrameworkCore.EF10.csproj`, `Tests.EntityFrameworkCore.EF3.csproj`, `Tests.EntityFrameworkCore.props`
- `ContextTestBase.cs`, `NorthwindContextTestBase.cs`
- `Tests/ToolsTests.cs`, `Tests/InterceptorTests.cs`, `Tests/IssueTests.cs`, `Tests/ForMappingTests.cs`, `Tests/ConvertorTests.cs`, `Tests/IdTests.cs`, `Tests/InheritanceTests.cs`, `Tests/NpgSqlTests.cs`, `Tests/SQLiteTests.cs`, `Tests/FSharpTests.cs`, `Tests/CustomContextIssueTests.cs`
- `Interceptors/TestInterceptor.cs`, `Interceptors/TestCommandInterceptor.cs`, `Interceptors/TestEfCoreAndLinqToDBComboInterceptor.cs`, `Interceptors/Extensions/LinqToDBContextOptionsBuilderExtensions.cs`
- `Logging/TestLoggerProvider.cs`, `Logging/TestLogger.cs`
- `Models/Northwind/NorthwindContext.cs`, `Models/Northwind/SQLServer/NorthwindContext.cs`
- `Models/IssueModel/IssueContextBase.cs`, `Models/ForMapping/ForMappingContextBase.cs`, `Models/Inheritance/InheritanceContext.cs`
- `Utilities/EFDataSourcesAttribute.cs`, `Utilities/EFIncludeDataSourcesAttribute.cs`, `Utilities/AAA.cs`, `Utilities/QueryableExtensions.cs`
- `Tests/Base/TestConfiguration.cs` (cross-area)

Read (run 2):
- `Interceptors/TestConnectionInterceptor.cs`, `Interceptors/TestDataContextInterceptor.cs`, `Interceptors/TestEntityServiceInterceptor.cs`
- `Logging/LogMessageEntry.cs`, `Logging/NullExternalScopeProvider.cs`, `Logging/NullScope.cs`, `Logging/TestLoggerExtensions.cs`
- `Models/ForMapping/NoIdentity.cs`, `Models/ForMapping/SkipModesTable.cs`, `Models/ForMapping/StringTypes.cs`, `Models/ForMapping/TypesTable.cs`, `Models/ForMapping/UIntTable.cs`, `Models/ForMapping/WithDuplicateProperties.cs`, `Models/ForMapping/WithIdentity.cs`, `Models/ForMapping/WithInheritance.cs`
- `Models/ForMapping/Npgsql/ForMappingContext.cs`, `Models/ForMapping/Pomelo/ForMappingContext.cs`, `Models/ForMapping/SQLite/ForMappingContext.cs`, `Models/ForMapping/SQLServer/ForMappingContext.cs`
- `Models/IssueModel/Issue117Entities.cs`, `Models/IssueModel/Issue73Entity.cs`, `Models/IssueModel/IssueContext.cs`, `Models/IssueModel/Pomelo/IssueContext.cs`, `Models/IssueModel/PostgreSQL/IssueEntities.cs`, `Models/IssueModel/SQLite/IssueContext.cs`, `Models/IssueModel/SQLServer/IssueEntities.cs`
- `Models/JsonConverter/CrashEnum.cs`, `Models/JsonConverter/EventScheduleItem.cs`, `Models/JsonConverter/EventScheduleItemBase.cs`, `Models/JsonConverter/JsonConvertContext.cs`, `Models/JsonConverter/LocalizedString.cs`
- `Models/Northwind/BaseEntity.cs`, `Models/Northwind/Category.cs`, `Models/Northwind/Customer.cs`, `Models/Northwind/CustomerCustomerDemo.cs`, `Models/Northwind/CustomerDemographics.cs`, `Models/Northwind/CustomerOrderHistory.cs`, `Models/Northwind/CustomerQuery.cs`, `Models/Northwind/CustomerView.cs`, `Models/Northwind/Employee.cs`, `Models/Northwind/EmployeeTerritory.cs`, `Models/Northwind/NorthwindData.cs`, `Models/Northwind/NorthwindData.Objects.cs`, `Models/Northwind/Order.cs`, `Models/Northwind/OrderDetail.cs`, `Models/Northwind/Product.cs`, `Models/Northwind/Region.cs`
- `Models/Northwind/SQLServer/BaseEntityMap.cs`, `Models/Northwind/SQLServer/CategoriesMap.cs`, `Models/Northwind/SQLServer/CustomerCustomerDemoMap.cs`, `Models/Northwind/SQLServer/CustomerDemographicsMap.cs`, `Models/Northwind/SQLServer/CustomersMap.cs`, `Models/Northwind/SQLServer/EmployeesMap.cs`, `Models/Northwind/SQLServer/EmployeeTerritoriesMap.cs`, `Models/Northwind/SQLServer/OrderDetailsMap.cs`, `Models/Northwind/SQLServer/OrderMap.cs`, `Models/Northwind/SQLServer/ProductsMap.cs`, `Models/Northwind/SQLServer/RegionMap.cs`, `Models/Northwind/SQLServer/ShippersMap.cs`, `Models/Northwind/SQLServer/SuppliersMap.cs`, `Models/Northwind/SQLServer/TerritoriesMap.cs`
- `Models/NpgSqlEntities/EntityWithArrays.cs`, `Models/NpgSqlEntities/EntityWithXmin.cs`, `Models/NpgSqlEntities/Event.cs`, `Models/NpgSqlEntities/EventView.cs`, `Models/NpgSqlEntities/NpgSqlEntitiesContext.cs`, `Models/NpgSqlEntities/TimeStampEntity.cs`
- `Models/Shared/Child.cs`, `Models/Shared/DataContextExtensions.cs`, `Models/Shared/Detail.cs`, `Models/Shared/Entity.cs`, `Models/Shared/Entity2Item.cs`, `Models/Shared/Id.cs`, `Models/Shared/IdTestContext.cs`, `Models/Shared/IdValueConverter.cs`, `Models/Shared/IHasId.cs`, `Models/Shared/Item.cs`, `Models/Shared/ModelBuilderExtensions.cs`, `Models/Shared/SubDetail.cs`
- `Models/ValueConversion/ConvertorContext.cs`, `Models/ValueConversion/Id`2.cs`, `Models/ValueConversion/IdValueConverter`2.cs`, `Models/ValueConversion/IdValueConverterSelector.cs`, `Models/ValueConversion/IEntity`1.cs`, `Models/ValueConversion/SubDivision.cs`
- `Tests/JsonConvertTests.cs`, `Tests/PomeloMySqlTests.cs`
- `Utilities/ExceptionExtensions.cs`, `Utilities/Polyfills.cs`, `Utilities/StringExtensions.cs`, `Utilities/TypeExtensions.cs`, `Utilities/Unit.cs`

Read (run 3 -- delta at sha 4a478ff1):
- `Models/IssueModel/IssueContextBase.cs` (re-read: Issue5355 DbSets + model config; Issue5388 bool-as-smallint config)
- `Models/IssueModel/IssueEntities.cs` (re-read: Issue5355LicenseProfile, Issue5355Customer, Issue5355CustomerBase, IIssue5355Profile, Issue5388Task, BulkCopyIdentityTable)
- `Tests/IssueTests.cs` (re-read: Issue5355_ContainsViaIEnumerableInGenericMethod, Issue5355_ContainsViaArrayInGenericMethod, ConstantAndValueConversion, BulkCopy_Sequence_AsIdentity, FilterIssue5355License extension)

Read (this run -- delta at sha 2e67bafc):
- `Models/IssueModel/IssueContextBase.cs` (re-read: added `DbSet<Issue5547CustomerShare>`; added `OnModelCreating` for `Issue5547CustomerShare` with FK to `Issue5355Customer` and 3 seeded rows)
- `Models/IssueModel/IssueEntities.cs` (re-read: added `Issue5547CustomerShare` sealed class with `Id`, `CustomerId`, `Customer Issue5355Customer` nav)
- `Tests/IssueTests.cs` (re-read: added `Issue5547_ContainsThroughQueryableShapes` parameterized by 5-value `Issue5547QueryableShape` enum; exercises transparent-identifier navigation through `FilterIssue5355License`)
- `Tests/SqlTransparentExpressionTests.cs` (new file: `TypeInitializerDoesNotThrow` -- reflects `EFCoreMetadataReader.SqlTransparentExpression` nested type; forces cctor via `RuntimeHelpers.RunClassConstructor`; guards PR #5546 regression)
Read (this run -- delta at sha b3340aa9):
- `AssemblyInfo.TestProgress.cs` (new: `[assembly: TestProgressReporter]` for all EF csproj assemblies; opt-in live progress heartbeat)
- `Models/IssueModel/IssueContextBase.cs` (re-read: added `DbSet<Issue5585Customer/Share/User>` `#if !NETFRAMEWORK`; `OnModelCreating` for all three with M:N `UsingEntity` and `HasData` seeds)
- `Models/IssueModel/IssueEntities.cs` (re-read: added `Issue5585CustomerBase`, `Issue5585Customer`, `Issue5585CustomerShare`, `Issue5585User` in `#region Issue 5585`)
- `Models/ManyToMany/ManyToManyContextBase.cs` (new: 16 DbSets, 8 M:N scenario configs, `#if !NETFRAMEWORK`)
- `Models/ManyToMany/ManyToManyEntities.cs` (new: 20+ entity and join-table classes for all 8 scenarios, `#if !NETFRAMEWORK`)
- `Models/ManyToMany/Pomelo/ManyToManyContext.cs` (new: trivial Pomelo subcontext)
- `Models/ManyToMany/PostgreSQL/ManyToManyContext.cs` (new: trivial PostgreSQL subcontext)
- `Models/ManyToMany/SQLServer/ManyToManyContext.cs` (new: trivial SQL Server subcontext)
- `Models/ManyToMany/SQLite/ManyToManyContext.cs` (new: trivial SQLite subcontext)
- `Tests/IssueTests.cs` (re-read: added `Issue5585_ManyToManyDirectAny`, `Issue5585_ManyToManyNestedAny`, both `#if !NETFRAMEWORK`)
- `Tests/ManyToManyTests.cs` (new: `ManyToManyTests` fixture with ~30 tests across 8 M:N scenarios, `#if !NETFRAMEWORK`)
Read (this run -- delta at sha 36ee4f82):
- `AssemblyInfo.TestProgress.cs` (updated comment: opt-in mechanism changed from the `LINQ2DB_TEST_PROGRESS` environment variable to the `--test-progress` CLI option per PR #5621; corrected the matching claim in ## Multi-EF csproj layout)
- `Models/ManyToMany/ManyToManyEntities.cs` (re-read: `MmAccount.AccountId` pragma-suppression list gained `CA1823` per PR #5615 Release-mode analyzer fix; no structural change; noted in the scenario-7 table row)
- `Models/Northwind/NorthwindContext.cs` (re-read: added `#if EF10` named-query-filter branches on `Product` (`ProductIdFilter`/`NotDiscontinued`) and on the `ISoftDelete` base filter (`SoftDeleteFilter`), enabling multiple coexisting filters selectively disabled via `IgnoreQueryFilters([key])`; pre-EF10 single-anonymous-filter path unchanged)
- `Tests.EntityFrameworkCore.EF10.csproj` (added `<DefineConstants>EF10;$(DefineConstants)</DefineConstants>`; first EF-version compile symbol among the 4 test csprojs -- corrected the matching claim in ## Known issues / debt)
- `Tests/ToolsTests.cs` (added 4 `#if EF10`-gated tests: `TestNamedQueryFilter_AppliesAll`, `TestIgnoreQueryFilters_ByKey`, `TestIgnoreQueryFilters_All_StillWorks`, `TestIgnoreQueryFilters_Empty_IsNoOp`, all `[ActiveIssue(#4669, AllMySql)]`-gated; exercise the new named-filter behavior in `NorthwindContextBase`)

Read (this run -- delta at sha 05150894):
- `Tests/DataProviderCacheTests.cs` (new: `ProviderNotSharedBetweenConnectionsWithoutConnectionString`, PostgreSQL only)
- `Tests/MappingSchemaCacheTests.cs` (new: 5 tests -- `MappingSchemaIdentityStableAcrossContexts`, `MappingSchemaNotSharedBetweenProviders` (#5778), `MappingSchemaNotSharedBetweenReplacedServices`, `CachesDoNotRetainApplicationServiceProvider`, `MetadataReaderCacheDoesNotRetainModel`)
- `Tests/MySqlTests.cs` (R094 from `PomeloMySqlTests.cs`: rename only)
- `Models/ForMapping/MySql/ForMappingContext.cs`, `Models/IssueModel/MySql/IssueContext.cs`, `Models/ManyToMany/MySql/ManyToManyContext.cs` (renamed from `Pomelo/`, namespace `...Tests.MySql.Models.*`, ForMapping dropped `#if !NET10_0`)
- `Models/Northwind/MySql/CategoriesMap.cs`, `CustomerCustomerDemoMap.cs`, `CustomerDemographicsMap.cs`, `CustomersMap.cs`, `EmployeeTerritoriesMap.cs`, `EmployeesMap.cs`, `NorthwindContext.cs`, `OrderDetailsMap.cs`, `OrderMap.cs`, `ProductsMap.cs`, `RegionMap.cs`, `ShippersMap.cs`, `SuppliersMap.cs`, `TerritoriesMap.cs` (renamed from `Pomelo/`, namespace change only)
- `ContextTestBase.cs` (`useNodaTime` parameter, `NpgsqlConnection.ClearAllPools()` after `EnsureDeleted`, MySQL `#if !NET10_0` removed)
- `TestBase.cs` (`[SetUp] OnBeforeTest` -> `CustomTestContext.Begin(false, null)`, SQLite forced to file DB, MySQL guards removed)
- `NorthwindContextTestBase.cs` (dispatch to `MySql.Models.Northwind.NorthwindContext`)
- `Models/IssueModel/IssueContextBase.cs` (Issue5975 DbSets + converter config), `Models/IssueModel/IssueEntities.cs` (`Issue5975TableOne`/`Issue5975TableTwo`)
- `Models/Northwind/NorthwindContext.cs` (soft-delete filter now reads `IsSoftDeleteFilterEnabled` directly, previously via a null local)
- `Models/ForMapping/WithInheritance.cs`, `Models/ManyToMany/PostgreSQL/ManyToManyContext.cs`, `Models/ManyToMany/SQLServer/ManyToManyContext.cs`, `Models/ManyToMany/SQLite/ManyToManyContext.cs`, `Utilities/Unit.cs` (style-only, `;`-bodied declarations)
- `Tests.EntityFrameworkCore.EF10.csproj` (added `Microting.EntityFrameworkCore.MySql` reference)
- `Tests/IssueTests.cs` (Issue5975_*, Issue5976, Issue5981 `[ActiveIssue(5981)]`, `TestImplicitConnectionManagement`, `TempTableSurvivesAcrossCommands`, gate rewrites, `Issue4624Test` seeding/assertions, `Issue155` `IsColumn = true`)
- `Tests/CustomContextIssueTests.cs` (`Issue4669QueryFilterTest`, `Issue5296Test`, `Issue4917Test` provider-name assertion)
- `Tests/ToolsTests.cs` (removed #4669 MySQL gates, per-provider DELETE-with-limit gates, `ProviderSetup` call updated)
- `Tests/FSharpTests.cs` (signature update, dead-behind-`#if EF8` ActiveIssue note), `Tests/InterceptorTests.cs` (#5364 assertion flip)
- `Tests/ConvertorTests.cs`, `Tests/IdTests.cs`, `Tests/ForMappingTests.cs`, `Tests/ManyToManyTests.cs`, `Tests/Providers.md` (signature/namespace/provider-table updates)
Read (this run -- delta):
- `Models/IssueModel/IssueContextBase.cs` (Issue6181 DbSets, converter-delegation model config, `Issue6181Counting`/`Issue6181WithClock` helpers, overriding converter classes)
- `Models/IssueModel/IssueEntities.cs` (`Issue6181TableOne`, `Issue6181TableTwo`, `Issue6181Stamp`)
- `TestBase.cs` (`NoBaselinesAttribute` handling in `OnBeforeTest`, `try`/`finally` in `OnAfterTest`, `TestComparers.GetDefault<T>()`)
- `Tests.EntityFrameworkCore.EF10.csproj` (F# test project reference added), `Tests.EntityFrameworkCore.EF8.csproj` (F# reference removed)
- `Tests/FSharpTests.cs` (`#if EF8` -> `#if EF10`, ActiveIssue(4646) dead-code gate removed, `Issue4646Table` cleanup before each test)
- `Tests/IssueTests.cs` (11 Issue6181 tests, `[NoBaselines]` on `TestImplicitConnectionManagement`)
- `Tests/ToolsTests.cs` (`[NoBaselines]` on `TestTemporalTables`)
Citation repair (2026-11-11):
- The only path-and-line citation in this file (TestConfiguration.cs, old line 200, for `EFProviders`) was stale. The field is now at `Tests/Base/TestConfiguration.cs:260` and the citation was updated. The claim was reworded: the list wraps `ApplyEFProviderOverride(...)` and contains no `NET10_0` exclusion. Verified by re-reading `Tests/Base/TestConfiguration.cs` lines 255-290. No other `Source/...` or `Tests/...` `path:line` citations exist in the file (whole file searched). All citations now verify, so `confidence` is restored to `medium`.

Read (this run -- delta, 1732302e..50e1a763, 24 changedFiles):
- `Tests.EntityFrameworkCore.EF11.csproj` (A: net11.0, `EF11/EF10_OR_GREATER/EF_MYSQL/EF_FSHARP`, Microting MySQL + MySqlConnector pin, EF/Relational pins + NU1608 NoWarn for Npgsql rc pin)
- `Tests.EntityFrameworkCore.EF10.csproj` (M: `DefineConstants` -> `EF10;EF10_OR_GREATER;EF_MYSQL;EF_FSHARP`, F# ref -> `Tests.EntityFrameworkCore.FSharp.EF10.fsproj` + direct `EntityFrameworkCore.FSharp` PackageReference)
- `Tests.EntityFrameworkCore.EF3.csproj` (M: `EF_MYSQL` define)
- `Tests.EntityFrameworkCore.EF8.csproj`, `Tests.EntityFrameworkCore.EF9.csproj` (D: dropped EF8/EF9 test projects)
- `Utilities/EFTestProviders.cs` (A: `Supported` provider list filtered by `EF_MYSQL`), `Utilities/EFDataSourcesAttribute.cs`, `Utilities/EFIncludeDataSourcesAttribute.cs` (M: use `EFTestProviders.Supported` instead of `TestConfiguration.EFProviders`)
- `ContextTestBase.cs` (M: `UseMySql` arm wrapped in `#if EF_MYSQL`), `TestBase.cs` (M: baseline suffix and SQLite DB suffix now NETFRAMEWORK/NET10_0/NET11_0 only: `.EF31/.EF10/.EF11`, `ef31/ef10/ef11`)
- `AssemblyInfo.TestProgress.cs` (M: comment lists EF3/EF10/EF11)
- `Models/ForMapping/MySql/ForMappingContext.cs` (M: `UseMySqlIdentityColumn()` under `#if EF_MYSQL`), `Models/IssueModel/IssueEntities.cs` (M: `IIssue4624EntityWithId` empty body -> `;`), `Models/Northwind/NorthwindContext.cs` (M: `#if EF10` -> `#if EF10_OR_GREATER` for named query filters, BOM removed)
- `Tests/IssueTests.cs`, `Tests/CustomContextIssueTests.cs` (M: #6463 rename of ~80 issue-numbered tests and nested types to behaviour names, `#region` markers dropped, removal of EF8/NodaTime-gated restrictions, MySQL arm under `#if EF_MYSQL`)
- `Tests/FSharpTests.cs` (M: `#if EF10` -> `#if EF_FSHARP`, tests renamed `Option_RoundtripWithDefaultMapping*`), `Tests/InterceptorTests.cs` (M: 3 #6303 cache-key tests + `LimitingImplementation`/`ContextLookupImplementation`), `Tests/MySqlTests.cs` (M: 2 new #1801 cache tests), `Tests/ToolsTests.cs` (M: `PivotOperatorsOverADbSet`, `EF10_OR_GREATER`, `CS0618` pragmas for `FromSqlInterpolated`, `Throws.TypeOf` conversions)
- `Tests/MappingSchemaCacheTests.cs` (M: `ManyServiceProvidersCreatedWarning` ignored on every options builder), `Tests/ManyToManyTests.cs` (M: `Assert.Catch` -> `Shouldly.Should.Throw`), `Tests/SqlTransparentExpressionTests.cs` (M: `Assert.DoesNotThrow` wrapper removed), `Tests/Providers.md` (M: MySQL row lists Microting for net10.0 and net11.0, Pomelo net462 only)

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Tests/EntityFrameworkCore/Tests.EntityFrameworkCore.EF3.csproj` (M) -- read in full diff: central `Microsoft.Data.SqlClient` and `SQLitePCLRaw.lib.e_sqlite3` package refs plus `SQLite.Runtime.props` import to replace vulnerable transitive versions.
- `Tests/EntityFrameworkCore/Tests/ToolsTests.cs` (M) -- read in full diff: two new #6345 client-side date tests, both `[ActiveIssue]`-gated per provider.

</details>
