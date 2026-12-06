---
area: REMOTE
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
coverage_tier_1: 32/32
coverage_tier_2: 6/6
---

# REMOTE

Six transport-binding NuGet packages that expose a linq2db data context over a network wire. Each package is a thin shim: it has no query logic, no mapping logic, and no wire-format ownership. All of those live in [REMOTE-CLIENT](../REMOTE-CLIENT/INDEX.md) (`ILinqService`, `RemoteDataContextBase`, `LinqServiceQuery/Result/Info`) and [INTERNAL-API](../INTERNAL-API/INDEX.md) (`LinqServiceSerializer`).

## Common pattern

Every transport follows the same three-type pattern:

- **`<X>DataContext`** -- subclasses `RemoteDataContextBase`. Overrides `GetClient()` to construct a transport-specific `ILinqService` client. Overrides `ContextIDPrefix` to tag query cache buckets (e.g. `"GrpcRemoteLinqService"`, `"HttpRemoteLinqService"`, `"SignalRRemoteLinqService"`, `"WcfRemoteLinqService"`).
- **`<X>LinqServiceClient`** -- implements `ILinqService` by delegating each of the five methods (`GetInfoAsync`, `ExecuteNonQueryAsync`, `ExecuteScalarAsync`, `ExecuteReaderAsync`, `ExecuteBatchAsync`) to the underlying transport channel. Sets `ILinqService.RemoteClientTag` to a transport identifier string.
- **Server surface** -- receives the same five calls over the wire and delegates to an injected `ILinqService` (the concrete `LinqService` / `LinqService<T>` from REMOTE-CLIENT). Error propagation is uniform: a `bool transferInternalExceptionToClient` flag wraps exceptions in the native error type of the transport (`RpcException` for gRPC, `FaultException` for WCF, `HubException` for SignalR via `LinqToDBHubOptions.TransferInternalExceptionToClient`, HTTP relies on status codes).
- **Client lifetime (HTTP, SignalR)** -- both contexts override `OwnsClient => false` (`HttpClientDataContext.cs:57`, `SignalRDataContext.cs:45`), so `RemoteDataContextBase` never disposes the `ILinqService` per query. The context disposes only the transport object it created itself (`_ownedHttpClient`) or was explicitly handed (`_ownedHubConnection`, only with `disposeHubConnection: true`). Objects passed in by the caller stay with the caller.

## Subsystems

### gRPC (`LinqToDB.Remote.Grpc`)

TFMs: `net462;netstandard2.0;net8.0;net9.0;net10.0`. AOT-compatible on net8.0+ (`IsAotCompatible` conditional in the csproj). The csproj sets `PackBrowserWasmAsset=true` (browser-wasm asset packed).

gRPC (protobuf-net.Grpc) requires message types for every parameter and return value. Four DTO wrappers live in `Dto/`:
- `GrpcConfiguration` -- wraps `string? Configuration` (field 1). Request for `GetInfoAsync`.
- `GrpcConfigurationQuery` -- wraps `string? Configuration` + `string QueryData` (fields 1, 2). Request for all four query operations.
- `GrpcInt` -- wraps `int Value` (field 1) with bidirectional implicit operators.
- `GrpcString` -- wraps `string? Value` (field 1) with bidirectional implicit operators.

All four carry `[DataContract]` / `[DataMember(Order = N)]`.

`IGrpcLinqService` is the `[Service]` contract. `GrpcLinqService` is the server impl (unwraps `CallContext` for `CancellationToken`, now for all five calls including `ExecuteBatchAsync` via `context.ServerCallContext?.CancellationToken`, throws `RpcException(StatusCode.Unknown, ...)` on transferred exceptions). `GrpcLinqServiceClient` implements `ILinqService` + `IDisposable` over a `GrpcChannel` proxy.

**Channel ownership (delta).** `GrpcDataContext` has three ctors: `(string address, ...)`, `(string address, GrpcChannelOptions?, ...)` and the new `(GrpcChannel channel, ...)`. A caller-supplied channel is stored in `_callerChannel`, used for every call and never disposed by the context (`Address` becomes `channel.Target`). For the address ctors the context lazily builds ONE `_ownChannel` under `_channelLock` (`GetOwnChannel()` calls `ThrowOnDisposed()` first, so a call racing `Dispose` cannot build one after it), shares it across all calls of the context and disposes it in the `Dispose()` / `DisposeAsync()` overrides (in `finally`, after the base). `GetClient()` returns `new GrpcLinqServiceClient(channel, ownsChannel: false)` -- an internal ctor, so the per-call client never disposes the shared channel. The public `GrpcLinqServiceClient(GrpcChannel)` ctor still means `ownsChannel: true` (disposes the channel on `IDisposable.Dispose`). The readme documents sharing one long-lived channel, that `SocketsHttpHandler` is NOT shared between channels (Grpc.Net.Client takes it over for load balancing), `HttpClient.Timeout` (100 s default) limiting long queries, and not setting `DisposeHttpClient` in shared options.

**Cancellation mapping (delta).** Every `GrpcLinqServiceClient` call catches `RpcException` when `IsCallerCancellation` (`StatusCode.Cancelled` and the caller token is cancelled) and rethrows `OperationCanceledException(message, rpcException, token)` (`CallerCancellation`). A Cancelled status with an uncancelled token (server abort, `HttpClient.Timeout`) stays `RpcException`. `ExecuteBatchAsync` now forwards the token on both client and server.

**Compile-time proxies (AOT/trim support).** Two internal partial classes drive the protobuf-net source generators so no proxy or marshaller is reflection-built on the client:
- `GrpcLinqServiceProxies : ClientFactory` (`GrpcLinqServiceProxies.cs:16-18`) -- `[ProtoGrpc(Model = typeof(GrpcLinqServiceTypeModel))]` + `[ProtoService(typeof(IGrpcLinqService), typeof(GrpcLinqService))]`. Generates the client factory and server bindings for `IGrpcLinqService`.
- `GrpcLinqServiceTypeModel : TypeModel` (`GrpcLinqServiceTypeModel.cs:9-10`) -- `[ProtoModel]` compile-time serialization model for the exchanged DTOs.
- Both are `internal sealed`: `GrpcLinqServiceClient` stays the consumer entry point, and generated members would otherwise enter the declared public API (two without nullable annotations). `PublicAPI.Unshipped.txt` therefore holds only `#nullable enable`.
- `GrpcLinqServiceClient` constructor builds its proxy via `GrpcLinqServiceProxies.Instance.CreateClient<IGrpcLinqService>(channel.CreateCallInvoker())` (`GrpcLinqServiceClient.cs:36`) instead of the reflection-based `CreateGrpcService()`.
- Server hosts may keep `AddCodeFirstGrpc()` (reflection binder), the generated and reflection binders must not both be registered or every operation binds twice (remark on `GrpcLinqServiceProxies`).
- csproj: `PBN9001` added to `NoWarn` (protobuf-net notice that the `[ProtoGrpc]` generator is in use), `ProjectReference` to `LinqToDB` carries `PrivateAssets="contentfiles;build"`.

### HTTP (`LinqToDB.Remote.HttpClient.Client` + `.Server`)

Client TFMs: `net462;netstandard2.0;net8.0;net9.0;net10.0` (csproj also sets `PackBrowserWasmAsset=true`). Server: `$(ToolTargetFrameworks)` (= `$(ModernTargetFrameworks)`, `Build/TargetFrameworks.props:19`), `$(LatestTargetFramework)` under `Testing`. The delta csproj notes net8.0/net9.0 were "dropped in 6.6.0 with ToolTargetFrameworks" and lists them in `PackageValidationBaselineFrameworkToIgnore`. Package validation is now enabled against `$(RemoteHttpClientServerBaselineVersion)` (was `EnablePackageValidation=false`). ASP.NET Core (`Microsoft.NET.Sdk.Web`).

Client: `HttpClientLinqServiceClient` uses `HttpClient` with `PostAsJsonAsync`/`ReadFromJsonAsync`/`ReadAsStringAsync`, endpoint `{requestUri}/{methodName}/{configuration?}`. `HttpClientDataContext` accepts a pre-built client, `(HttpClient, requestUri)`, or `(Uri baseAddress, requestUri)`. Client `ServiceConfigurationExtensions` registers the client keyed-scoped + `TContext` transient + `IDataContextFactory<TContext>`, default route `"api/linq2db"`, `InitHttpClientAsync` warms up via `ConfigureAsync`.

Ownership: the `(Uri baseAddress, requestUri)` ctor creates an `HttpClient` and records it in `_ownedHttpClient` (`HttpClientDataContext.cs:50`), `Dispose()` / `DisposeAsync()` overrides dispose it after the base. `OwnsClient` is `false`, so the `HttpClientLinqServiceClient` itself is never released per query. A caller-supplied `HttpClient` or client is not disposed.

Server: `LinqToDBController` is an `[ApiController]` exposing five `[HttpPost]` actions, lazily creates `LinqService { AllowUpdates = false, RemoteClientTag = "HttpClient" }`. `LinqToDBController<T>` receives `ILinqService<T>` via DI. Server `ServiceConfigurationExtensions` provides `AddLinqToDBController` overloads using `SpecificControllerFeatureProvider<T>` + `ControllerRouteConvention<T>`.

### SignalR (`LinqToDB.Remote.SignalR.Client` + `.Server`)

Shared namespace `LinqToDB.Remote.SignalR`. Client/Server TFMs: `net462;netstandard2.0;net8.0;net9.0;net10.0` (server adds `Microsoft.AspNetCore.SignalR.Core` on pre-net8.0). Client csproj sets `PackBrowserWasmAsset=true` (Blazor WebAssembly). net8/net9 apps get the netstandard2.0 build, which is compiled against the 1.x SignalR client and works with that version only (3.0+ `HubConnection` is binary incompatible, `DisposeAsync` returns `ValueTask`).

**Wire protocol (delta, breaking).** Every call is now a Signal/R **streaming invocation** instead of a plain `InvokeAsync`. Hub methods were renamed and the old `virtual Task<T>` signatures removed (`*REMOVED*` in `PublicAPI.Unshipped.txt`, `CompatibilitySuppressions.xml` added to the Server package): `GetInfoStream`, `ExecuteNonQueryStream`, `ExecuteScalarStream`, `ExecuteReaderStream`, `ExecuteBatchStream`, all returning `ChannelReader<T>`, plus `GetMaximumReceiveMessageSize()`. Client and server must run the same linq2db version.

Client:
- `SignalRLinqServiceClient` implements `ILinqService` + `IAsyncDisposable`. Two ctors: `(HubConnection)` (caller starts/stops/disposes) and the new `(LinqToDBSignalRConnection)`, which calls `EnsureConnectedAsync` before each call on net8+. `StreamAsync<T,TResult>` uses a linked per-call `CancellationTokenSource` because Signal/R never removes the callback it registers on a stream token. Scalar/reader results are reassembled from string chunks (`ReadStringAsync`), single-value results via `ReadSingleAsync`.
- `LinqToDBSignalRConnection` (new, public sealed, `IAsyncDisposable`/`IDisposable`) wraps a `HubConnection` built from `LinqToDBSignalRClientOptions` (`ConfigureHttpConnection`, `ConfigureConnection`, `ConnectTimeout`), enables `WithAutomaticReconnect()` on net8.0+, and starts it on demand with `EnsureConnectedAsync(ct)`: concurrent callers share one start (`_startTask`, `_generation`, `_stateChanged`), a lost or failed connection is started again. In the net8+ build `HubConnection.State` is the truth, the legacy build tracks `_connected` itself from `Closed`. Calls in flight at connection loss fail and are never replayed.
- `HubConnectionInfo` (internal, `ConditionalWeakTable<HubConnection,HubConnectionInfo>`) caches the server-reported `GetMaximumReceiveMessageSize` per connection, reset on `Closed`/`Reconnected`. `RequestSize.Exceeds(...)` estimates the invocation size (upper bound, then the exact JSON-protocol frame via a counting buffer writer) so an oversized request fails with `LinqToDBException` before sending, instead of Signal/R closing the whole connection. `TaskHelper.WaitAsync` waits on a shared task with the caller own token/timeout (`Task.WaitAsync` on net8+, hand-rolled otherwise).
- `SignalRDataContext`: accepts a pre-built client, or a raw `HubConnection` via `(HubConnection, Func<..>?)` which now leaves the connection to the caller, or `(HubConnection, bool disposeHubConnection, Func<..>?)` which takes ownership when `true`.
- Client `ServiceConfigurationExtensions`: the old `Container<HubConnection>` registration is gone. `AddLinqToDBSignalRDataContext<TContext>(Uri hubUrl, getContext, Action<LinqToDBSignalRClientOptions>? configure)` (new) registers a per-`TContext` singleton `LinqToDBSignalRConnection` (private `ContextConnection<TContext>` holder, disposed by the container) and a scoped `ContextClient<TContext>`, so two context types can use two hubs. The `(string baseAddress, string serviceName, ...)` and `(string baseAddress, ...)` overloads forward to it, default hub route `"/hub/linq2db"`. `InitSignalRAsync<T>()` calls `EnsureConnectedAsync` (optional, safe to repeat) + `ConfigureAsync`.

Ownership: `SignalRDataContext.DisposeAsync()` awaits `_ownedHubConnection.DisposeAsync()` after the base (only if the context owns it). `HubConnection` has no synchronous disposal, so sync `Dispose()` runs `DisposeOwnedHubConnectionAsync` via `Task.Run(...).GetAwaiter().GetResult()` to keep the wait off the synchronization context of the caller (`SignalRDataContext.cs:54-69`). It is a method rather than a lambda because `HubConnection.DisposeAsync` returns `Task` on net462/netstandard2.0 and `ValueTask` on net8.0+ (IDE0200 / MA0215 differ per TFM, hence a scoped `#pragma warning disable MA0215`). `SignalRLinqServiceClient.DisposeAsync()` stays a deliberate no-op (`:61`): the connection belongs to whoever created it.

Server:
- `LinqToDBHub` extends `Hub`. Each stream method calls `StartOperation<T>`, which returns an `OperationChannelReader<T>` (internal `ChannelReader<T>`): the operation starts on first read, any read token or `Context.ConnectionAborted` cancels it, and a read completes only after the operation finished so it never outlives the hub DI scope. Results are split into 32K-character chunks (`ResultChunkSize`, `SplitResult` never splits a surrogate pair). `LinqService` is now a `protected virtual ILinqService` backed by `CreateLinqService()` (default `new LinqService { AllowUpdates = false, RemoteClientTag = "Signal/R" }`), overridable to decorate calls for authorization.
- Concurrency: `ConnectionState` (kept in `Context.Items`) holds a per-connection `SemaphoreSlim` sized from `LinqToDBHubOptions.MaxConcurrentCallsPerConnection`, else `HubOptions.MaximumParallelInvocationsPerClient`, else 1. `MaxConcurrentCalls` adds a process-wide semaphore per (hub type, limit) in `_globalLimiters`. `RunAsync` re-checks cancellation after each wait.
- `LinqToDBHubOptions` (new): `MaxConcurrentCalls`, `MaxConcurrentCallsPerConnection`, `TransferInternalExceptionToClient` (wraps non-cancel exceptions in `HubException(exception.ToString())`, no effect on .NET Framework servers unless `HubOptions.EnableDetailedErrors`). Hub ctors: parameterless (options resolved from request services via `Context.GetHttpContext()`, a reflection fallback on the legacy build, default options on long polling there) and `[ActivatorUtilitiesConstructor] (IOptions<LinqToDBHubOptions>)`. `LinqToDBHub<T>` gains the matching `(ILinqService<T>, IOptions<LinqToDBHubOptions>)` ctor.
- `GetMaximumReceiveMessageSize()` returns `HubOptions.MaximumReceiveMessageSize` on .NET 8+ (per-hub `HubOptions<THub>` when `AddHubOptions<THub>` configured it, resolved by reflection under `UnconditionalSuppressMessage` IL3050/IL2055), `-1` (no limit known) on the legacy build.
- No server-side `ServiceConfigurationExtensions` -- user adds `MapHub<LinqToDBHub>()` / `MapHub<LinqToDBHub<T>>()`.

### WCF (`LinqToDB.Remote.Wcf`)

TFM: **`net462` only**. Single combined client+server package using `System.ServiceModel`.

`IWcfLinqService` is the `[ServiceContract]`, methods lack `CancellationToken` (WCF limitation -- client does best-effort `ThrowIfCancellationRequested()`). `WcfLinqService` is `[ServiceBehavior(InstanceContextMode.Single, ConcurrencyMode.Multiple)]`, wraps exceptions as `FaultException`. `WcfLinqServiceClient` extends `ClientBase<IWcfLinqService>` + `ILinqService` (four ctor overloads). `WcfDataContext` mirrors the four ctors, `GetClient()` selects the right one by populated fields.

All six csproj files now reference `LinqToDB.csproj` with `PrivateAssets="contentfiles;build"` (gRPC, HTTP client/server, SignalR client/server, WCF), so content/build assets of the core package do not flow transitively to consumers.

## Key types

| Type | Package | Role |
|---|---|---|
| `IGrpcLinqService` | `linq2db.Remote.Grpc` | gRPC service contract (`[Service]`/`[Operation]`) |
| `GrpcLinqService` | `linq2db.Remote.Grpc` | Server: delegates to `ILinqService`, forwards the call cancellation token on all five calls |
| `GrpcLinqServiceClient` | `linq2db.Remote.Grpc` | Client: implements `ILinqService` over gRPC channel (proxy from generated factory), maps caller cancellation to `OperationCanceledException`, optionally owns the channel |
| `GrpcLinqServiceProxies` | `linq2db.Remote.Grpc` | Internal `ClientFactory` generated by `[ProtoGrpc]`/`[ProtoService]` (AOT-safe client proxies + server bindings) |
| `GrpcLinqServiceTypeModel` | `linq2db.Remote.Grpc` | Internal `[ProtoModel]` compile-time `TypeModel` for the DTOs |
| `GrpcDataContext` | `linq2db.Remote.Grpc` | Client entry point (`RemoteDataContextBase`), one lazily-built channel per context or a caller-owned `GrpcChannel` |
| `GrpcConfiguration`/`GrpcConfigurationQuery`/`GrpcInt`/`GrpcString` | `linq2db.Remote.Grpc` | Protobuf message wrappers |
| `HttpClientLinqServiceClient` | `linq2db.Remote.HttpClient.Client` | Client over `HttpClient` |
| `HttpClientDataContext` | `linq2db.Remote.HttpClient.Client` | Client entry point, disposes only an `HttpClient` it created |
| `LinqToDBController`/`LinqToDBController<T>` | `linq2db.Remote.HttpClient.Server` | ASP.NET Core MVC controller |
| `SignalRLinqServiceClient` | `linq2db.Remote.SignalR.Client` | Client over `HubConnection` / `LinqToDBSignalRConnection` using streaming invocations |
| `LinqToDBSignalRConnection` | `linq2db.Remote.SignalR.Client` | Wrapper that starts/restarts a `HubConnection` on demand |
| `LinqToDBSignalRClientOptions` | `linq2db.Remote.SignalR.Client` | Connection options (`ConfigureHttpConnection`, `ConfigureConnection`, `ConnectTimeout`) |
| `HubConnectionInfo`/`RequestSize`/`TaskHelper` | `linq2db.Remote.SignalR.Client` | Internal helpers: cached server max-message size, pre-send size check, token/timeout task wait |
| `SignalRDataContext` | `linq2db.Remote.SignalR.Client` | Client entry point, disposes the `HubConnection` only when `disposeHubConnection: true` |
| `LinqToDBHub`/`LinqToDBHub<T>` | `linq2db.Remote.SignalR.Server` | ASP.NET Core SignalR hub with `*Stream` methods returning `ChannelReader<T>` |
| `LinqToDBHubOptions` | `linq2db.Remote.SignalR.Server` | Concurrency limits and error-transfer flag |
| `OperationChannelReader<T>` | `linq2db.Remote.SignalR.Server` | Internal lazy-start, cancellation-aware `ChannelReader<T>` over one remote operation |
| `IWcfLinqService` | `linq2db.Remote.Wcf` | WCF service contract |
| `WcfLinqService` | `linq2db.Remote.Wcf` | Server `[ServiceBehavior]` impl |
| `WcfLinqServiceClient` | `linq2db.Remote.Wcf` | Client `ClientBase<IWcfLinqService>` + `ILinqService` |
| `WcfDataContext` | `linq2db.Remote.Wcf` | Client entry point |

## Files (Tier 1 / Tier 2)

**Tier 1** (all `.cs` files in the area, every file read): the gRPC `GrpcDataContext`/`GrpcLinqService`/`GrpcLinqServiceClient`/`GrpcLinqServiceProxies`/`GrpcLinqServiceTypeModel`/`IGrpcLinqService` + 4 `Dto/*`, HTTP client `HttpClientDataContext`/`HttpClientLinqServiceClient`/`ServiceConfigurationExtensions`, HTTP server `LinqToDBController`/`LinqToDBController{T}`/`ServiceConfigurationExtensions`, SignalR client `SignalRDataContext`/`SignalRLinqServiceClient`/`ServiceConfigurationExtensions` plus new `LinqToDBSignalRConnection`/`LinqToDBSignalRClientOptions`/`HubConnectionInfo`/`RequestSize`/`TaskHelper`, SignalR server `LinqToDBHub`/`LinqToDBHub{T}` plus new `LinqToDBHubOptions`/`OperationChannelReader`, WCF `WcfDataContext`/`WcfLinqService`/`WcfLinqServiceClient`/`IWcfLinqService`. The Server package also gained a generated `CompatibilitySuppressions.xml` (hub method removals).

**Tier 2** (6 csproj files -- read for TFM data): `LinqToDB.Remote.Grpc.csproj`, `LinqToDB.Remote.HttpClient.Client.csproj`, `LinqToDB.Remote.HttpClient.Server.csproj`, `LinqToDB.Remote.SignalR.Client.csproj`, `LinqToDB.Remote.SignalR.Server.csproj`, `LinqToDB.Remote.Wcf.csproj`.

**Tier 3**: none.

## TFM matrix

| Package | TFMs |
|---|---|
| `linq2db.Remote.Grpc` | `net462;netstandard2.0;net8.0;net9.0;net10.0` |
| `linq2db.Remote.HttpClient.Client` | `net462;netstandard2.0;net8.0;net9.0;net10.0` |
| `linq2db.Remote.HttpClient.Server` | `$(ToolTargetFrameworks)` = `$(ModernTargetFrameworks)` (ASP.NET Core only, net8.0/net9.0 dropped in 6.6.0, was `net8.0;net9.0;net10.0`) |
| `linq2db.Remote.SignalR.Client` | `net462;netstandard2.0;net8.0;net9.0;net10.0` |
| `linq2db.Remote.SignalR.Server` | `net462;netstandard2.0;net8.0;net9.0;net10.0` (needs `Microsoft.AspNetCore.SignalR.Core` on pre-net8.0) |
| `linq2db.Remote.Wcf` | `net462` only |

## Inbound / outbound dependencies

**Inbound:** user application code that installs one of these NuGet packages.

**Outbound:**
- [REMOTE-CLIENT](../REMOTE-CLIENT/INDEX.md) -- `ILinqService`, `ILinqService<T>`, `RemoteDataContextBase`, `LinqService`, `LinqService<T>`, `LinqServiceInfo`, `IDataContextFactory<T>`, `DataContextFactory<T>`. Every type here is defined against REMOTE-CLIENT contracts.
- [INTERNAL-API](../INTERNAL-API/INDEX.md) -- `LinqServiceSerializer` (owned by `Internal/Remote/`). Transports pass the string payload opaquely, they own none of the encoding.
- ASP.NET Core (`Microsoft.AspNetCore.Mvc`, `Microsoft.AspNetCore.SignalR`) -- server packages only. `Microsoft.AspNetCore.SignalR.Client` (1.x on legacy/ns2.0 builds) and `Microsoft.AspNetCore.SignalR.Protocol` (`JsonHubProtocol` in `RequestSize`) -- SignalR client.
- `Grpc.Net.Client`, `protobuf-net.Grpc`, `protobuf-net` -- gRPC (protobuf-net source generators for `[ProtoGrpc]` / `[ProtoModel]`).
- `Microsoft.Extensions.Http` -- HTTP client.
- `System.ServiceModel` -- WCF (net462 BCL).

## Known issues / debt

- **`WcfLinqServiceClient.RemoteClientTag` Cyrillic typo -- fixed**: the `ILinqService.RemoteClientTag` initializer (`WcfLinqServiceClient.cs:57`) used to contain a Cyrillic letter (U+0441) in place of Latin `c`, breaking equality vs Latin `"Wcf"`. It is now the ASCII `"Wcf"`.
- **WCF cancellation is best-effort only** -- `ThrowIfCancellationRequested()` before each call, cannot cancel in-flight WCF calls.
- **`SignalRLinqServiceClient.DisposeAsync` is a no-op** (`SignalRLinqServiceClient.cs:61`), lifetime is managed by `SignalRDataContext` (which disposes a raw `HubConnection` only when `disposeHubConnection: true`), `LinqToDBSignalRConnection` (container-disposed in DI) or the caller.
- **SignalR server has no `ServiceConfigurationExtensions`** -- no `AddLinqToDBHub` analogue to `AddLinqToDBController` (inconsistency with HTTP).
- **gRPC channel per context (was per query)**: an address-based `GrpcDataContext` now builds one channel on first use and reuses it for the context lifetime, but each context still opens its own connection. Share a `GrpcChannel` through the `(GrpcChannel, ...)` ctor for many short-lived contexts.
- **gRPC `ExecuteBatchAsync` cancellation token -- fixed**: client and server now forward it like the other four calls.
- **HTTP `CA2000` suppression** (`HttpClientDataContext.cs:46`) for the `HttpClient` transferred to `HttpClientLinqServiceClient`.
- **SignalR sync `Dispose()` blocks** on `Task.Run(DisposeOwnedHubConnectionAsync).GetAwaiter().GetResult()` (`SignalRDataContext.cs:59`), unavoidable as `HubConnection` has no sync disposal -- prefer `DisposeAsync`.
- **gRPC server binder choice**: generated bindings (`GrpcLinqServiceProxies`) and `AddCodeFirstGrpc()` must not both be registered on one host.
- **SignalR wire break**: hub method names changed to `*Stream` and the old `virtual *Async` hub methods are removed (suppressions file added), so mixed client/server versions do not work, and subclassed hubs overriding the old methods break.
- **SignalR legacy build limits**: the netstandard2.0/net462 build (also used by net8/net9) is pinned to the 1.x SignalR client, does not auto-reconnect (the wrapper restarts on the next query), and the legacy server reports no max message size (`-1`), so the client-side pre-send size check is inactive there. The legacy hub also reads request services by reflection over `IHttpContextFeature` and has no options on long polling.

## See also

- [REMOTE-CLIENT](../REMOTE-CLIENT/INDEX.md) -- contracts and default implementations this area binds.
- [INTERNAL-API](../INTERNAL-API/INDEX.md) -- `LinqServiceSerializer` (wire format ownership).
- [EXTENSIONS-PKG](../EXTENSIONS-PKG/INDEX.md) -- `AddLinqToDBService<TContext>` registers `ILinqService<TContext>` for the server side.

<details><summary>Coverage</summary>

- Tier 1 (visited / total): 23 / 23 (all .cs files in area read in full)
- Tier 2 (visited / total): 6 / 6 (all csprojs read for TFM/package data)
- Tier 3 (skipped, logged): 0

Read (this run -- delta):
- `Source/LinqToDB.Remote.Grpc/PublicAPI.Shipped.txt` -- v6 release promotion: Unshipped entries moved to Shipped. No API surface changes; pure baseline churn.
- `Source/LinqToDB.Remote.Wcf/PublicAPI.Shipped.txt` -- v6 release promotion: Unshipped entries moved to Shipped. No API surface changes; pure baseline churn.

Read (this run -- delta):
- `Source/LinqToDB.Remote.Grpc/GrpcLinqServiceClient.cs` -- proxy now from generated `GrpcLinqServiceProxies.Instance.CreateClient`, not reflection `CreateGrpcService()`.
- `Source/LinqToDB.Remote.Grpc/GrpcLinqServiceProxies.cs` -- new (Tier 1): internal `[ProtoGrpc]`/`[ProtoService]` `ClientFactory` for AOT/trim.
- `Source/LinqToDB.Remote.Grpc/GrpcLinqServiceTypeModel.cs` -- new (Tier 1): internal `[ProtoModel]` `TypeModel`.
- `Source/LinqToDB.Remote.Grpc/LinqToDB.Remote.Grpc.csproj` -- `PBN9001` NoWarn, `PrivateAssets` on core reference.
- `Source/LinqToDB.Remote.Grpc/PublicAPI.Shipped.txt` / `PublicAPI.Unshipped.txt` -- baseline only (Unshipped is `#nullable enable`), generated types are internal.
- `Source/LinqToDB.Remote.HttpClient.Client/HttpClientDataContext.cs` -- `OwnsClient => false`, `_ownedHttpClient` disposed in `Dispose`/`DisposeAsync`.
- `Source/LinqToDB.Remote.HttpClient.Client/PublicAPI.Shipped.txt` -- adds `Dispose`, `DisposeAsync`, `OwnsClient` overrides.
- `Source/LinqToDB.Remote.SignalR.Client/SignalRDataContext.cs` -- `OwnsClient => false`, `_ownedHubConnection` disposed (sync via `Task.Run`, async directly).
- `Source/LinqToDB.Remote.SignalR.Client/SignalRLinqServiceClient.cs` -- `DisposeAsync` no-op documented by comment.
- `Source/LinqToDB.Remote.SignalR.Client/PublicAPI.Shipped.txt` -- adds `Dispose`, `OwnsClient` overrides.
- `Source/LinqToDB.Remote.HttpClient.Client/LinqToDB.Remote.HttpClient.Client.csproj`, `HttpClient.Server`, `SignalR.Client`, `SignalR.Server`, `Wcf` csproj -- `PrivateAssets="contentfiles;build"` on core `ProjectReference`.

Read (this run -- delta):
- `Source/LinqToDB.Remote.Wcf/WcfLinqServiceClient.cs` -- `RemoteClientTag` initializer changed from a Cyrillic-letter spelling of `Wcf` to ASCII `Wcf` (line 57). No API surface change.

Tier 1 after the 2026-12-06 delta: 32 / 32 (frontmatter basis, 7 new .cs files: `HubConnectionInfo`, `LinqToDBSignalRClientOptions`, `LinqToDBSignalRConnection`, `RequestSize`, `TaskHelper`, `LinqToDBHubOptions`, `OperationChannelReader`). Tier 2: 6 / 6.

Read (this run -- delta, 1732302e..50e1a763, 27 files):
- `Source/LinqToDB.Remote.Grpc/GrpcDataContext.cs` -- new `(GrpcChannel, ...)` ctor, `_callerChannel` vs lazily-built `_ownChannel` under `_channelLock`, `Dispose`/`DisposeAsync` overrides dispose own channel only, `GetClient()` returns client with `ownsChannel: false`. Corrected the old "channel per query" claim.
- `Source/LinqToDB.Remote.Grpc/GrpcLinqService.cs` -- `ExecuteBatchAsync` now forwards `ServerCallContext.CancellationToken`.
- `Source/LinqToDB.Remote.Grpc/GrpcLinqServiceClient.cs` -- internal `ownsChannel` ctor, `IsCallerCancellation`/`CallerCancellation` map `RpcException(Cancelled)` to `OperationCanceledException`, `ExecuteBatchAsync` forwards token. Corrected the old "drops cancellation token" claim.
- `Source/LinqToDB.Remote.Grpc/LinqToDB.Remote.Grpc.csproj`, `Source/LinqToDB.Remote.HttpClient.Client/LinqToDB.Remote.HttpClient.Client.csproj`, `Source/LinqToDB.Remote.SignalR.Client/LinqToDB.Remote.SignalR.Client.csproj` -- `PackBrowserWasmAsset=true`.
- `Source/LinqToDB.Remote.Grpc/PublicAPI.Shipped.txt` -- adds `GrpcDataContext(GrpcChannel, ...)` ctor and `Dispose`/`DisposeAsync` overrides.
- `Source/LinqToDB.Remote.Grpc/readme.md` -- new "Client: connections and channels" section (shared channel, SocketsHttpHandler caveat, HttpClient.Timeout, DisposeHttpClient).
- `Source/LinqToDB.Remote.HttpClient.Server/LinqToDB.Remote.HttpClient.Server.csproj` -- TFMs from `$(ToolTargetFrameworks)`/`$(LatestTargetFramework)`, package validation against `$(RemoteHttpClientServerBaselineVersion)`, net8.0/net9.0 ignored in baseline.
- `Source/LinqToDB.Remote.SignalR.Client/HubConnectionInfo.cs` -- new: cached server max message size per `HubConnection`.
- `Source/LinqToDB.Remote.SignalR.Client/LinqToDBSignalRClientOptions.cs` -- new: client connection options.
- `Source/LinqToDB.Remote.SignalR.Client/LinqToDBSignalRConnection.cs` -- new: on-demand start/restart wrapper over `HubConnection`.
- `Source/LinqToDB.Remote.SignalR.Client/RequestSize.cs` -- new: pre-send request size estimate/measure.
- `Source/LinqToDB.Remote.SignalR.Client/TaskHelper.cs` -- new: shared-task `WaitAsync` with caller token/timeout.
- `Source/LinqToDB.Remote.SignalR.Client/PublicAPI.Shipped.txt`, `PublicAPI.Unshipped.txt` -- adds options/connection types, `SignalRLinqServiceClient(LinqToDBSignalRConnection)`, new `AddLinqToDBSignalRDataContext` overload.
- `Source/LinqToDB.Remote.SignalR.Client/ServiceConfigurationExtensions.cs` -- `Container<HubConnection>` replaced by per-`TContext` `ContextConnection`/`ContextClient`, `InitSignalRAsync<T>` uses `EnsureConnectedAsync`.
- `Source/LinqToDB.Remote.SignalR.Client/SignalRDataContext.cs` -- raw `HubConnection` ctor no longer takes ownership, new `disposeHubConnection` overload. Corrected the old ownership claim.
- `Source/LinqToDB.Remote.SignalR.Client/SignalRLinqServiceClient.cs` -- streaming invocations (`*Stream` methods), chunk reassembly, per-call linked token, size check, `LinqToDBSignalRConnection` ctor.
- `Source/LinqToDB.Remote.SignalR.Client/readme.md`, `Source/LinqToDB.Remote.SignalR.Server/readme.md` -- DI usage, ownership, size limits, hub options, cancellation, legacy-build caveats.
- `Source/LinqToDB.Remote.SignalR.Server/CompatibilitySuppressions.xml` -- new: suppressions for the removed hub methods.
- `Source/LinqToDB.Remote.SignalR.Server/LinqToDBHub.cs` -- rewritten around streaming `*Stream` methods, concurrency limiting, chunking, `GetMaximumReceiveMessageSize`, overridable `CreateLinqService`. Corrected the old "plain named methods" claim.
- `Source/LinqToDB.Remote.SignalR.Server/LinqToDBHubOptions.cs` -- new: hub options.
- `Source/LinqToDB.Remote.SignalR.Server/LinqToDBHub{T}.cs` -- new options ctor, XML docs.
- `Source/LinqToDB.Remote.SignalR.Server/OperationChannelReader.cs` -- new: lazy-start cancellation-aware `ChannelReader<T>`.
- `Source/LinqToDB.Remote.SignalR.Server/PublicAPI.Unshipped.txt` -- adds `*Stream` methods, options, ctors, `*REMOVED*` old `*Async` virtuals.
</details>
