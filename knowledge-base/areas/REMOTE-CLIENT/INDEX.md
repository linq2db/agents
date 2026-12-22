---
area: REMOTE-CLIENT
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 9/9
coverage_tier_2: 4/4
---

# REMOTE-CLIENT

In-tree contracts and base implementations for the linq2db remote-execution facility. The area owns everything under `Source/LinqToDB/Remote/` -- 13 files total. Transport wrappers (gRPC, HTTP, SignalR, WCF) live in the [REMOTE](../REMOTE/INDEX.md) area and depend on this area's types without contributing to it.

## Subsystems

### Server-side contract family

`ILinqService` (`Source/LinqToDB/Remote/ILinqService.cs`) is the central server-side interface. Five async operations form the wire surface:

| Method | Returns | Purpose |
|---|---|---|
| `GetInfoAsync` | `Task<LinqServiceInfo>` | Server capability discovery on first connect |
| `ExecuteNonQueryAsync` | `Task<int>` | DML or DDL that returns affected-row count |
| `ExecuteScalarAsync` | `Task<string?>` | Single-value query; result serialized to wire string or `null` |
| `ExecuteReaderAsync` | `Task<string>` | Full result set; wire payload is a serialized `LinqServiceResult` |
| `ExecuteBatchAsync` | `Task<int>` | Multi-statement transactional batch |

`RemoteClientTag` (`string?`) passes an arbitrary tag from the client through `DataConnection.Tag` on the server for diagnostics.

`ILinqService<T>` (`Source/LinqToDB/Remote/ILinqService{T}.cs`) is a typed marker -- extends `ILinqService` with a `where T : IDataContext` constraint and no additional members (declared with a semicolon body, no braces).

### Default server implementations

`LinqService` (`Source/LinqToDB/Remote/LinqService.cs`) is the default `ILinqService` implementation:

- **Context creation.** `CreateDataContext(string? configuration)` (virtual, `:64`) constructs a `DataConnection`, applies `RemoteClientTag`, optionally overlays `MappingSchema`.
- **Policy guard.** `ValidateQuery(LinqServiceQuery query)` (virtual, `:72`) throws `LinqToDBException` if `AllowUpdates == false` and the statement is not a `SELECT`, or is a `SELECT` that contains a data-modifying node (`query.Statement.Find(QueryElementType.SqlDataModificationTable) != null`, `:75`) -- e.g. an `InsertWithOutputQuery` inside a CTE.
- **Deserialization.** Each handler deserializes the wire payload via `LinqServiceSerializer.Deserialize` (see [INTERNAL-API](../INTERNAL-API/INDEX.md)) into a `LinqServiceQuery`, executes against a fresh `DataConnection`, re-serializes. The mapping schema passed to the deserializer is the created context's own `db.MappingSchema` (`:114`, `:146`, `:209`, `:263--264`), no longer the service-level `MappingSchema ?? SerializationMappingSchema` fallback -- so a schema supplied by a `CreateDataContext` override (e.g. via `IDataContextFactory<T>`) is honoured when resolving types on the wire.
- **Batch execution.** `ExecuteBatchAsync` deserializes a string array (`LinqServiceSerializer.DeserializeStringArray`), validates each, runs them in a single transaction, returns the byte-count of the raw input string as a sentinel (`:285`).
- **Scalar serialization.** `ProcessScalar` wraps a raw scalar in a single-row `LinqServiceResult` (`:172--197`).
- **Data reader materialization.** `ProcessDataReaderWrapper` (`:317`) handles column-type inference for enums/value converters from `SelectQuery.Columns` or DML `Output.OutputColumns`. It now takes the call's `CancellationToken` and calls `cancellationToken.ThrowIfCancellationRequested()` once per row in its synchronous `Read()` loop -- the only point where a cancelled call stops reading a large result.
- **Cancellation handling in `ExecuteReaderAsync`.** If `ProcessDataReaderWrapper` throws and the token is cancelled (`IsCancelled`, `:297`, a wrapper over `IsCancellationRequested` with an `RS0030` suppression), `CancelCommand(rd)` (`:304`) calls `rd.Command?.Cancel()` (best effort, exceptions swallowed) before rethrowing, so providers that otherwise drain the remaining rows on reader dispose stop first. In the outer `catch`, after `HandleException`, any non-`OperationCanceledException` raised while the token is cancelled is rewrapped as `OperationCanceledException(message, inner, token)` -- e.g. MySqlConnector kills the query and the next `Read` fails with "Query execution was interrupted", which must surface as a cancellation.

`LinqService<T>` (`Source/LinqToDB/Remote/LinqService{T}.cs`) extends `LinqService` with a typed factory: `CreateDataContext` delegates to an injected `IDataContextFactory<T>`, throwing `LinqToDBException` if the context is not a `DataConnection`.

### IDataContextFactory contract

`IDataContextFactory<out TContext>` (`Source/LinqToDB/Remote/IDataContextFactory.cs:7`) -- covariant factory with one method: `TContext CreateDataContext(string? configuration = null)`.

`DataContextFactory<TContext>` (`Source/LinqToDB/Remote/DataContextFactory.cs:5`) -- trivial concrete implementation wrapping a `Func<string?,TContext>`.

### Client-side IDataContext implementation

`RemoteDataContextBase` (`Source/LinqToDB/Remote/RemoteDataContextBase.cs`) is the client-side `IDataContext`, `abstract partial` split across three files:

- `RemoteDataContextBase.cs` -- core state and lifecycle.
- `RemoteDataContextBase.Interceptors.cs` -- interceptor slot declarations.
- `RemoteDataContextBase.QueryRunner.cs` -- nested `QueryRunner` bridging `IQueryRunner` -> `ILinqService`.

**Configuration bootstrap.** On first use `PreloadConfigurationInfoAsync` (`:254`) calls `GetInfoAsync`, resolves assembly-qualified type names from `LinqServiceInfo`, hydrates a `ConfigurationInfo` record (`:106`) held in a static `ConcurrentDictionary<string,ConfigurationInfo>` keyed by `ConfigurationString` (`:115`). Subsequent contexts reuse the cached record. Public entry point: `ConfigureAsync(CancellationToken)` (`:301`).

**Client ownership.** `protected virtual bool OwnsClient => true` (`RemoteDataContextBase.cs:314`) tells the base whether the `ILinqService` returned by the abstract `GetClient()` belongs to the caller. When `true` (default), the client is disposed after bootstrap (`:291`), after `CommitBatchAsync` (`:591`) and when a `QueryRunner` is disposed. A transport that hands out one shared client overrides it to `false` so a single query cannot dispose the client shared by every other query.

**Configuration ID.** `IConfigurationID.ConfigurationID` (`:332--336`) is built from the mapping-schema ID, `Options`, the context `GetType()` and, now, `.AddTranslationInterceptors(this)` (`:335`), so translation interceptors are part of the ID. `AddInterceptor` / `RemoveInterceptor` in `RemoteDataContextBase.Interceptors.cs` reset `_configurationID = null` when `interceptor.IsTranslationInterceptor()` (`RemoteDataContextBase.Interceptors.cs`, see the Interceptors section). `UseOptions` / `UseMappingSchema` scopes no longer restore the previously captured ID on disposal -- they reset it to `null` (`:790`, via `SetMappingSchema` for the schema scope) because an interceptor added or removed inside the scope changes it.

**Service provider.** Implements `IInfrastructure<IServiceProvider>` (`:83--104`) via double-checked lock (`Lock _guard`, `:81`, `System.Threading.Lock`). The backing field is lazily initialized via `InitServiceProvider` (`:69--79`), populating a `SimpleServiceProvider` with the `IMemberTranslator`, `IMemberConverter`, and (if present) `IDmlService` from the resolved `ConfigurationInfo`. The `QueryRunner` reads this provider back (`GetSqlTextImpl`) to obtain `IDmlService`.

**Remote wrapper types.** Three nested sealed classes wrap server-resolved service types with per-type `MemoryCache`-based caches, each keyed by the resolved `Type` and bound to `Common.Configuration.Linq.CacheSlidingExpiration`:

- `RemoteMemberTranslator` (`:151`) -- wraps `IMemberTranslator`; delegates `Translate`.
- `RemoteMemberConverter` (`:177`) -- wraps `IMemberConverter`; delegates `Convert(expression, context, out handled)`, where `context` is an `IConvertContext` (`Source/LinqToDB/Internal/DataProvider/Translation/IConvertContext.cs:8`) exposing `DataOptions` for the conversion.
- `RemoteDmlService` (`:203`) -- wraps `IDmlService`; delegates `IsTableNotFoundException` and the command-scenario members `BuildCommandScenario(SqlStatement, SqlProviderFlags, ISqlExpressionFactory)` (`:228`) and `PlanScenario(SqlCommandScenario, SqlProviderFlags)` (`:231`), forwarded to the resolved provider service. `BuildCommandScenario` is nullable at the interface level, but the remote `QueryRunner` treats `null` as an error.

All three are instantiated via `ActivatorExt.CreateInstance<T>(resolvedType)` and cached so instances sharing the same resolved type share one wrapper.

**Provider surface reconstruction.** The client reconstructs `ISqlBuilder` and `ISqlOptimizer` factories locally by expression-compiling constructors from the resolved types (`:473--543`), cached in static `ConcurrentDictionary` instances. Constructor lookup goes through `GetConstructorEx` (`:494`, `:530`, `:543`) rather than `Type.GetConstructor`. `_sqlBuilders` key is `(SqlProviderType, MappingSchema, SqlOptimizerType, SqlProviderFlags, DataOptions)` (`:468--471`); `_sqlOptimizers` key is `(SqlOptimizerType, SqlProviderFlags)` (`:508`).

**Mapping schema chain.** `RemoteMappingSchema` (nested, `:117`) caches per-`(contextIDPrefix, mappingSchemaType)`. SQL Server, Firebird, Oracle receive special `GetRemoteMappingSchema` treatment to inject provider-specific type converters (`:138--140`); others use `ActivatorExt.CreateInstance`. `SerializationMappingSchema` (`:363`) combines `Internal.Remote.SerializationMappingSchema.Instance` with the resolved provider schema.

**Batch mode.** `BeginBatch()` / `CommitBatchAsync()` (`:550--586`) accumulate serialized query strings in `_queryBatch` and flush via `ExecuteBatchAsync`. `QueryRunner.ExecuteNonQueryAsync` short-circuits into the batch queue (`.QueryRunner.cs:277`). The flush disposes the client only when `OwnsClient` is true (`:591`).

**Scoped options / schema override.** `UseOptions(Func<DataOptions,DataOptions>)` (`:773`) and `UseMappingSchema(MappingSchema)` (`:797`) return `IDisposable?` tokens restoring prior state on disposal (the cached configuration ID is not part of the restored state -- it is reset to `null`).

**Disposal.** `Dispose` / `DisposeAsync` fire `IDataContextInterceptor.OnClosing/OnClosed` (`:638--650`) then set `Disposed = true`. `ThrowOnDisposed()` (`:618`) guards every public member. Its `ObjectDisposedException` message now points at `https://linq2db.github.io/documentation/general/managing-data-connection.html` instead of the old wiki page. `DisposeClient` / `DisposeClientAsync` (`:588--602`) prefer `IAsyncDisposable` in the async path, the reverse in sync.

**Obsolete API.** `ConfigurationString` setter (`:51`) and `MappingSchema` setter (`:346`) are `[Obsolete("...v7")]`, wired through `ConfigurationApplier` (`:653`). The `ConnectionOptions` reapply guard in `ConfigurationApplier.Apply` throws `LinqToDBException` for changed non-reapplyable options (`ConfigurationString`, `ConnectionString`, `ProviderName`, `DbConnection`, `DbTransaction`, `DisposeConnection`, `DataProvider`, `ConnectionFactory`, `DataProviderFactory`, `OnEntityDescriptorCreated`); the messages now close the quote around the option name (`Option 'X' cannot be changed ...`).

### QueryRunner (partial)

`RemoteDataContextBase.QueryRunner` (nested `sealed class`, `.QueryRunner.cs:29`) extends `QueryRunnerBase` from [LINQ](../LINQ/INDEX.md). The per-query statement is read from `Query.QueryInfo` (`.QueryRunner.cs:60`, `:195`, `:227`, `:262`), replacing the former `Query.Queries[QueryNumber]` indexer. Its `Execute*Async` methods:

1. Call `ISqlOptimizer.PrepareStatementForRemoting` to finalize the AST.
2. Serialize via `LinqServiceSerializer.Serialize`.
3. Call the appropriate `ILinqService` method on a `_client` from `RemoteDataContextBase.GetClient()` (abstract). The field is assigned with `_client ??= _dataContext.GetClient()` (`.QueryRunner.cs:208`, `:240`, `:281`), so a runner reuses one client across several executions instead of fetching (and leaking) a new one each time.
4. Deserialize the response.
5. Wrap in a `RemoteDataReader` (internal), exposed as `IDataReaderAsync`.

`Dispose` / `DisposeAsync` (`.QueryRunner.cs:137--158`) null out `_client` first and dispose it only when `_dataContext.OwnsClient` is true (`:143`, `:155`), then call the base.

Synchronous variants are shims over `SafeAwaiter.Run(...Async)` (`.QueryRunner.cs:161--165`). `GetSqlText()` reconstructs the full SQL locally without a request (`GetSqlTextImpl`, `.QueryRunner.cs:58`). It now mirrors the direct runner scenario pipeline rather than rendering a single statement per command index:

1. Build one `OptimizationContext` (flags from `DataContext.SqlProviderFlags`, `NoopQueryParametersNormalizer`), run `PrepareStatementForSql`, then `AliasesHelper.PrepareQueryAndAliases(new IdentifierServiceSimple(128), statement, out var aliases)` on the prepared statement (`:86`). Aliasing the post-prepare statement is deliberate: `PrepareStatementForSql` can produce new nodes and the alias context is keyed to visited nodes.
2. Obtain `IDmlService` from `IInfrastructure<IServiceProvider>` and call `BuildCommandScenario(statement, flags, factory)` (`:91`, throws `InvalidOperationException` on `null`), then `ScenarioCommandRenderer.FinalizeScenarioSteps(...)`.
3. Plan: `dmlService.PlanScenario(scenario, flags)` only when `LinqOptions.UseCombinedCommands` is on and there are no query hints (`:101`); otherwise `SqlCommandGroupPlan.Sequential(scenario.Steps.Count)`.
4. `ScenarioCommandRenderer.RenderScenarioGroups(...)` renders the grouped commands (identity SELECT, truncate reset, gated upsert steps, combined batches). Each command `SqlParameters` list becomes a `DataParameter[]`; query hints apply to command 0 only via `ApplyQueryHints`.

The old `isAlreadyOptimizedAndConverted : true` argument and the per-`CommandCount` loop are gone, so remote `GetSqlText` now returns one `QuerySql` per rendered command group, matching what the server executes.

### Interceptors (partial)

`RemoteDataContextBase.Interceptors.cs` declares six `IInterceptable<T>` slots (`:7--22`). The inline comment (`:15`) notes remote support is limited: only `IDataContextInterceptor` is actively invoked (on Close/CloseAsync); other slots exist for API compatibility but are not dispatched. `AddInterceptor` / `RemoveInterceptor` (`:27--44`) additionally reset the cached `_configurationID` to `null` when `interceptor.IsTranslationInterceptor()` is true, because translation interceptors feed `ConfigurationID` (`.AddTranslationInterceptors(this)` in `RemoteDataContextBase.cs:335`) -- so adding or removing one changes the context's cache identity even though it is never dispatched remotely.

### Wire DTOs

| Type | File | Role |
|---|---|---|
| `LinqServiceQuery` | `LinqServiceQuery.cs` | Client->server: `SqlStatement`, optional `QueryHints`, `DataOptions` |
| `LinqServiceResult` | `LinqServiceResult.cs` | Server->client: tabular result -- `FieldCount`, `RowCount`, `FieldNames`, `FieldTypes`, `Data` as `List<string?[]>` |
| `LinqServiceInfo` | `LinqServiceInfo.cs` | Server->client on `GetInfoAsync`: assembly-qualified type names + `SqlProviderFlags` + `SupportedTableOptions` |

`LinqServiceInfo` carries `[DataContract]` / `[DataMember(Order=N)]` (`LinqServiceInfo.cs:7--26`) for WCF serialization compatibility. `LinqServiceQuery` / `LinqServiceResult` carry no serialization attributes -- handled by `LinqServiceSerializer`.

### DataService (legacy, NETFRAMEWORK only)

`DataService<T>` (`Source/LinqToDB/Remote/DataService.cs`) compiled only under `#if NETFRAMEWORK`. Extends `System.Data.Services.DataService<T>` (WCF Data Services / OData v3). Update/open-property operations all `throw new NotSupportedException()`. Legacy integration path; no new development targets it. Only change since the prior sha is cosmetic: the `ResourceAction` nested `Create`/`Delete`/`Reset` classes now use empty-body `;` syntax instead of braces (`:338--340`).

## Key types

| Type | Kind | File |
|---|---|---|
| `ILinqService` | interface | `ILinqService.cs` |
| `ILinqService<T>` | interface | `ILinqService{T}.cs` |
| `LinqService` | class (cancellation-aware `ExecuteReaderAsync`, `IsCancelled` / `CancelCommand` helpers, `:297`, `:304`) | `LinqService.cs` |
| `LinqService<T>` | class | `LinqService{T}.cs` |
| `IDataContextFactory<TContext>` | interface | `IDataContextFactory.cs` |
| `DataContextFactory<TContext>` | class | `DataContextFactory.cs` |
| `RemoteDataContextBase` | abstract class (protected virtual `OwnsClient`, `:314`) | `RemoteDataContextBase.cs` + partials |
| `RemoteMemberTranslator` | nested sealed class | `RemoteDataContextBase.cs:151` |
| `RemoteMemberConverter` | nested sealed class | `RemoteDataContextBase.cs:177` |
| `RemoteDmlService` | nested sealed class (also `BuildCommandScenario` / `PlanScenario`, `:228`, `:231`) | `RemoteDataContextBase.cs:203` |
| `LinqServiceQuery` | wire DTO | `LinqServiceQuery.cs` |
| `LinqServiceResult` | wire DTO | `LinqServiceResult.cs` |
| `LinqServiceInfo` | wire DTO / capability descriptor | `LinqServiceInfo.cs` |
| `DataService<T>` | legacy WCF/OData host | `DataService.cs` (`#if NETFRAMEWORK`) |

## Files (Tier 1 / Tier 2)

**Tier 1** (9 files -- all read in full): `ILinqService.cs`, `ILinqService{T}.cs`, `LinqService.cs`, `LinqService{T}.cs`, `IDataContextFactory.cs`, `RemoteDataContextBase.cs`, `LinqServiceQuery.cs`, `LinqServiceResult.cs`, `LinqServiceInfo.cs`.

**Tier 2** (4 files -- all read in full): `RemoteDataContextBase.Interceptors.cs`, `RemoteDataContextBase.QueryRunner.cs`, `DataContextFactory.cs`, `DataService.cs`.

**Tier 3**: 0 files.

## Inbound / outbound dependencies

**Outbound (this area depends on):**

- [INTERNAL-API](../INTERNAL-API/INDEX.md) -- `LinqServiceSerializer`, `SerializationMappingSchema`, `SerializationConverter`, `RemoteDataReader`, `QueryRunnerBase`, `SafeAwaiter`, `SimpleServiceProvider`, `IdentifierBuilder`, `MemoryCache<K,V>`, `ScenarioCommandRenderer`, `NoopQueryParametersNormalizer`, `GetConstructorEx`, configuration-ID builder `AddTranslationInterceptors` / `IsTranslationInterceptor`.
- [INTERCEPTORS](../INTERCEPTORS/INDEX.md) -- `IInterceptable<T>` slot pattern, `AddInterceptorImpl` / `RemoveInterceptorImpl`; all six `I*Interceptor` interfaces, translation-interceptor classification.
- [LINQ](../LINQ/INDEX.md) -- `QueryRunnerBase`, `IQueryRunner`, `IQueryExpressions`, `Query.QueryInfo`.
- [SQL-AST](../SQL-AST/INDEX.md) -- `SqlStatement`, `SqlInsertStatement`, `SqlDeleteStatement`, `SqlUpdateStatement`, `SqlMergeStatement`, `QueryType`, `AliasesHelper`.
- [SQL-PROVIDER](../SQL-PROVIDER/INDEX.md) -- `ISqlBuilder`, `ISqlOptimizer`, `SqlProviderFlags`, `OptimizationContext`, `SqlCommandScenario`, `SqlCommandGroupPlan`, `IDmlService`.
- [MAPPING](../MAPPING/INDEX.md) -- `MappingSchema`, `EntityDescriptor`.
- [DATA](../DATA/INDEX.md) -- `DataConnection`, `DataOptions`, `DataReaderWrapper.Command` (cancelled on abandoned reads).

**Inbound (depends on this area):**

- [REMOTE](../REMOTE/INDEX.md) -- every transport package implements `ILinqService` (server) and subclasses `RemoteDataContextBase` (client); transports sharing one client instance should override `OwnsClient`.

## Known issues / debt

- `ConfigurationString` setter and `MappingSchema` setter on `RemoteDataContextBase` are `[Obsolete("...v7")]` but still used internally (`:50`, `:343`). Plan is to make them private in v7.
- `DataService<T>` is `#if NETFRAMEWORK` only with several `throw new NotSupportedException()` stubs. Effectively frozen.
- `ExecuteBatchAsync` returns `queryData.Length` (raw byte-count of the concatenated serialized string, `LinqService.cs:285`) -- a surprising sentinel carrying no meaningful per-statement count.
- Only `IDataContextInterceptor` is actively dispatched on the client (Close/CloseAsync). The other five interceptor slots exist for API compatibility but are never invoked -- `IQueryExpressionInterceptor` / `IExceptionInterceptor` registered on a remote context are silently ignored. Translation interceptors only matter through `ConfigurationID`.
- DI-0241 / DI-0242: the `[Obsolete]`-setter TODOs on `RemoteDataContextBase.cs:50` and `:343` (tracked detected-issues).
- DI-0733: six public members on `RemoteDataContextBase` (`AddMappingSchema`, `BeginBatch`, `CommitBatch`, `CommitBatchAsync`, `Dispose`, `DisposeAsync`) lack `<summary>` XML docs.
- `OwnsClient` defaults to `true`; a transport whose `GetClient()` returns a shared instance and forgets the override will have it disposed by the first query runner.
- Remote `GetSqlText` duplicates the direct-runner scenario pipeline (build, finalize, plan, render) in `GetSqlTextImpl`; the combined-commands and query-hints gates must be kept in sync with the direct runner by hand.
- Server-side reader cancellation: the per-row token check covers only the synchronous read loop, and the rewrap in `LinqService.ExecuteReaderAsync` keys purely on `IsCancellationRequested`, so any failure racing a cancel is reported as cancelled.

## See also

- [INTERNAL-API area index](../INTERNAL-API/INDEX.md) -- `LinqServiceSerializer`, `SerializationMappingSchema`, `SerializationConverter`, `RemoteDataReader`
- [REMOTE area index](../REMOTE/INDEX.md) -- transport packages
- [INTERCEPTORS area index](../INTERCEPTORS/INDEX.md) -- `IInterceptable<T>` slot pattern
- [LINQ area index](../LINQ/INDEX.md) -- `QueryRunnerBase`, `IQueryRunner`
- [SQL-AST area index](../SQL-AST/INDEX.md) -- `SqlStatement` and statement subtypes

<details><summary>Coverage</summary>

- Tier 1 (visited / total): 9 / 9
- Tier 2 (visited / total): 4 / 4 (100%)
- Tier 3 (skipped, logged): 0

Read (this run -- delta):
  - `Source/LinqToDB/Remote/RemoteDataContextBase.cs` -- no structural changes relative to build-time read; delta-confirmed: `IInfrastructure<IServiceProvider>` / `InitServiceProvider` pattern (`:83--104`), `Lock _guard` (`:81`), `RemoteMemberTranslator` / `RemoteMemberConverter` / `RemoteDmlService` nested wrappers (`:151`,`:177`,`:203`), `_sqlBuilders` cache key precise form (`:462--465`), `_sqlOptimizers` cache key (`:502`), `UseOptions` / `UseMappingSchema` scoped-override methods (`:755`,`:780`), `DisposeClient` / `DisposeClientAsync` (`:582--596`), and line-number corrections throughout.

Read (this run -- delta):
  - `Source/LinqToDB/Remote/RemoteDataContextBase.cs` -- `RemoteMemberConverter.Convert` (`:199--200`) gained a new `IConvertContext context` parameter, matching the updated `IMemberConverter.Convert(Expression, IConvertContext, out bool)` signature (`Source/LinqToDB/Internal/DataProvider/Translation/IMemberConverter.cs:15`); the wrapper forwards `context` unchanged. `IConvertContext` (`Source/LinqToDB/Internal/DataProvider/Translation/IConvertContext.cs:8`) exposes `DataOptions` for options that affect a conversion (e.g. legacy-analytic `ORDER BY` NULLS-ordering defaults). Confirmed via `git diff` against the prior `last_verified_sha` that this 2-line replacement is the only change in the file -- no other line number shifted, all other citations in this INDEX re-verified unchanged at the new sha.

Read (this run -- delta):
  - `Source/LinqToDB/Remote/DataService.cs` -- cosmetic: `ResourceAction.Create/Delete/Reset` nested classes switched from braces to empty-body (semicolon) syntax.
  - `Source/LinqToDB/Remote/LinqService.cs` -- all four handlers (`ExecuteNonQueryAsync`, `ExecuteScalarAsync`, `ExecuteReaderAsync`, `ExecuteBatchAsync`) now deserialize with `db.MappingSchema` instead of `MappingSchema ?? SerializationMappingSchema`.
  - `Source/LinqToDB/Remote/RemoteDataContextBase.QueryRunner.cs` -- `GetSqlTextImpl` aliases the prepared statement (after `PrepareStatementForSql`); `Dispose`/`DisposeAsync` null `_client` and honour `OwnsClient`; `_client ??=` in reader/scalar/non-query paths.
  - `Source/LinqToDB/Remote/RemoteDataContextBase.cs` -- new `protected virtual bool OwnsClient => true` (`:308`); client disposal after bootstrap (`:285`) and `CommitBatchAsync` (`:585`) made conditional on it.

Read (this run -- delta):
  - `Source/LinqToDB/Remote/RemoteDataContextBase.cs` (sha f90c5bcfb) -- `RemoteDmlService` gained `BuildCommandScenario` / `PlanScenario` forwarders (`:228`, `:231`); `GetConstructorEx` replaces `GetConstructor` in the `ISqlBuilder` / `ISqlOptimizer` factory expressions (`:494`, `:530`, `:543`); all citations after `:232` in this INDEX shifted by +6 (e.g. `OwnsClient` now `:314`).
  - `Source/LinqToDB/Remote/RemoteDataContextBase.QueryRunner.cs` (sha f90c5bcfb) -- `Query.Queries[QueryNumber]` replaced by `Query.QueryInfo`; `GetSqlTextImpl` rewritten to build, finalize, plan and render a `SqlCommandScenario` through `IDmlService` and `ScenarioCommandRenderer` (one `QuerySql` per rendered command group); new `using LinqToDB.Internal.Infrastructure`; citations after `GetSqlTextImpl` shifted by +5.

Read (this run -- delta):
  - `Source/LinqToDB/Remote/ILinqService{T}.cs` (sha 50e1a763f) -- cosmetic: empty braces replaced with a semicolon body after the `where T : IDataContext` constraint.
  - `Source/LinqToDB/Remote/LinqService.cs` (sha 50e1a763f) -- `ProcessDataReaderWrapper` gained a `CancellationToken` parameter and a per-row `ThrowIfCancellationRequested`; new `IsCancelled` / `CancelCommand` helpers (`:297`, `:304`); `ExecuteReaderAsync` cancels the command before reader disposal when a failure follows cancellation and rewraps post-cancel provider errors as `OperationCanceledException`; citations after `:223` shifted (deserialize `:263--264`, batch sentinel `:285`).
  - `Source/LinqToDB/Remote/RemoteDataContextBase.Interceptors.cs` (sha 50e1a763f) -- `AddInterceptor` / `RemoveInterceptor` reset `_configurationID` for translation interceptors.
  - `Source/LinqToDB/Remote/RemoteDataContextBase.cs` (sha 50e1a763f) -- `ConfigurationID` adds `.AddTranslationInterceptors(this)` (`:335`); `UseOptions` / `UseMappingSchema` dispose paths reset `_configurationID` to `null` instead of restoring the captured value (`:790`, `:806`); `ConfigurationApplier.Apply` error messages now close the quote around the option name; `UseOptions` / `UseMappingSchema` now at `:773` / `:797`. Other citations after `:335` were not re-measured and may be off by about one line.

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Source/LinqToDB/Remote/LinqService.cs` (M) -- read the diff in full: `ValidateQuery` also rejects a SELECT containing `SqlDataModificationTable` when `AllowUpdates` is false.
- `Source/LinqToDB/Remote/RemoteDataContextBase.cs` (M) -- read the diff in full: `ThrowOnDisposed` message URL changed from the wiki to the docs site.

</details>
