---
area: TESTS-MODEL
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
coverage_tier_1: 4/4
coverage_tier_2: 24/24
---

# TESTS-MODEL

Shared POCO / mapping library (`linq2db.Model` assembly) consumed by every test project. Contains entity definitions, `ITestDataContext`, concrete `DataConnection` subclasses, and transport-specific remote data contexts. No test logic lives here -- only the schema model (the remote contexts now also carry client-side connection pooling, see below).

## Subsystems

**Core entities** -- `Person`, `Patient`, `Doctor`, `ComplexPerson`, `Gender`, `FullName`, `TestIdentity`, `LinqDataTypes`, `LinqDataTypes2`. These map to the canonical test database tables that every provider test schema seeds. `LinqDataTypes.ID` carries a second `[PrimaryKey(Configuration = ProviderName.Ydb)]` alongside its existing ClickHouse-scoped key (`LinqDataTypes.cs:12-13`) -- YDB requires every table to declare a primary key.

**Parent/Child hierarchy** -- `ParentChild.cs` defines `Parent`, `Child`, `GrandChild` plus numbered variants (`Parent1`-`Parent5`, `GrandChild1`, `Parent3`, `IParent`). `Parent` carries multiple `[Association]` properties including `ExpressionPredicate` and `[ExpressionMethod]`-backed computed associations (`GrandChildren2`, `GrandChildrenByID`). The file also contains `Functions` / `FunctionsExtensions` / `FunctionsOld` demonstrating `[Sql.TableFunction]` and `[Sql.TableExpression]` usage for table-valued functions. `Parent.ParentID` and `GrandChild.GrandChildID` also carry `[PrimaryKey(Configuration = ProviderName.Ydb)]` (`ParentChild.cs:23`, `ParentChild.cs:171`) for the same YDB every-table-needs-a-PK requirement -- `Child`, `Parent1`, and `GrandChild1` already had an unconditional `[PrimaryKey]`.

**Inheritance variants** -- Two separate inheritance hierarchies:
- `ParentChild.cs` `#region Inheritance*`: four discriminator hierarchies (`ParentInheritanceBase`/`Base2`/`Base3`/`Base4`) all mapping to the `Parent` table, exercising null-code defaults, enum discriminators, and abstract base types.
- `InheritanceParentChild.cs`: separate `InheritanceParent` / `InheritanceChild` tables with their own `[InheritanceMapping]` chains; `TInheritance` interface enforces `TypeDiscriminator` contract.
- Empty derived types (`ParentInheritanceNull`, `InheritanceParent1`, `InheritanceChild1`, `Northwind.ActiveProduct`) are declared with C# 12 body-less class syntax (`class X : Base;`) -- stylistic only, no mapping change.

**Northwind schema** -- `Northwind.cs` static container class holding 12 entity types (`Category`, `Customer`, `Employee`, `Order`, `OrderDetail`, `Product`/`ActiveProduct`/`DiscontinuedProduct`, `Region`, `Shipper`, `Supplier`, `Territory`, `EmployeeTerritory`). `Product` uses bool-discriminator inheritance (`Discontinued` column). `NorthwindDB` is a `DataConnection` subclass exposing all 13 Northwind tables plus `FreeTextTable<>` (SQL Server full-text) and `[Sql.TableExpression]` `WithUpdateLock<T>`.

**ITestDataContext / concrete contexts** -- `ITestDataContext` extends `IDataContext` with 20 typed `ITable<T>` properties and one `[Sql.TableFunction]` method (`GetParentByID`). Implemented by:
- `TestDataConnection` -- direct `DataConnection` subclass, also implements `ISystemSchemaData` (exposes `SystemSchemaModel` from `LinqToDB.Tools`).
- `TestDataCustomConnection` -- wraps `TestDataConnection` via composition, implementing `IDataContext` manually, used to test non-`DataConnection` code paths. It now also explicitly implements `IInfrastructure<IServiceProvider>` and `IInterceptable<IEntityServiceInterceptor>`, forwarding `Instance` / `Interceptor` (get and set) to the wrapped `Connection`, so the service provider and entity-service interception work through the wrapper.
- Four remote contexts (see below).

**Remote data contexts** -- Each subclasses the transport base class and implements `ITestDataContext` by delegating `GetTable<T>()`. `GetParentByID` throws `NotImplementedException` on all remote contexts (table functions are not supported over remote transports). All four now share client resources across contexts instead of opening a connection per context, to avoid socket exhaustion / TIME_WAIT buildup in long remote test runs:

| Class | Base | TFM |
|---|---|---|
| `TestGrpcDataContext` | `GrpcDataContext` | `!NETFRAMEWORK` |
| `TestHttpContextDataContext` | `HttpClientDataContext` | `!NETFRAMEWORK` |
| `TestSignalRDataContext` | `SignalRDataContext` | all |
| `TestWcfDataContext` | `WcfDataContext` | `NETFRAMEWORK` only |

- `RemoteHost.Loopback` (`Remote/RemoteHost.cs`) -- new `const string` `"127.0.0.1"`: the address every remote test host binds to and every client connects to. Avoids `localhost` resolving to `::1` first (slow/unrouted IPv6 loopback, notably WSL + Docker) and matches the IPv4-only free-port probe. `TestWcfDataContext` now builds its endpoint as `net.tcp://{RemoteHost.Loopback}:{port}/LinqOverWcf` instead of `localhost`.
- `TestGrpcDataContext` -- a single `static readonly HttpClient _httpClient` (handler with `DangerousAcceptAnyServerCertificateValidator`, `MA0039` suppressed) is passed via `GrpcChannelOptions.HttpClient` to every context. Previously one `HttpClient` per context was created and never disposed, since `GrpcChannel` does not dispose a caller-supplied client (handler + HTTP/2 connection lived until finalization). The `CA2000` suppression was dropped.
- `TestHttpContextDataContext` -- converted from a primary-constructor class to an explicit constructor. One static `HttpClient` (no `BaseAddress`) is shared by all contexts so requests reuse pooled connections rather than leaving each in TIME_WAIT. Because test hosts listen on different ports, the base class is given the absolute URI `new Uri(baseAddress, "remote/linq2db").AbsoluteUri` and each context sends absolute request URIs to its own host. Uses the `HttpClientDataContext(HttpClient, string, optionBuilder)` overload.
- `TestSignalRDataContext` -- the largest change. Constructor now takes `string hubUrl` instead of a `HubConnection`. A static per-URL pool (`_idleConnections`, `Dictionary<string, Stack<PooledHubConnection>>` guarded by `Lock`, `MaxIdleConnectionsPerUrl = 32`) holds started hub connections. Each context leases one connection through a private `Lease` (an `ILinqService` wrapper): contexts alive simultaneously get separate connections because the test hub sets no `LinqToDBHubOptions`, so it runs the calls of one connection one at a time and a shared connection would queue one context call behind another. `Lease.RunAsync` counts running calls, marks the lease `_interrupted` on any exception/cancellation, and refuses calls after `Return()` (`ObjectDisposedException`). On `Dispose` / `DisposeAsync` the lease is returned (`Lease.Return`): the connection goes back to the pool only if no call is running and none failed or was cancelled (a cancelled call may still hold the connection only call slot on the hub until its operation notices the cancellation, and discarding after any failure keeps the next test off a connection in an unknown state), otherwise it is disposed. `RentConnection` discards dropped idle connections. `PooledHubConnection` wraps `HubConnection` + `SignalRLinqServiceClient`, tracks `Closed`, and reports `IsConnected` (`!_closed`, plus `State == Connected` off `NETFRAMEWORK`; net462 has no `State`, so a just-dropped connection may be handed out and only the test using it fails). Public surface: `LeasedClient` (the `ILinqService`, stops working after dispose) and `HubConnection`; `GetClient()` is overridden to return the lease. `MA0215` is suppressed around the awaited `DisposeAsync` (Task on net462, ValueTask on net8.0+).
- `TestWcfDataContext` -- the `NetTcpBinding` is built once (`CreateBinding`, `ReaderQuotas.MaxStringContentLength = 1000000` now set there) and `GetClient()` is overridden to return a `SharedFactoryLinqServiceClient`. A static per-endpoint `ChannelFactory<IWcfLinqService>` cache (`_channelFactories`, keyed by endpoint URI, faulted/closed factories aborted and replaced) replaces the library-side new-`ChannelFactory`-per-query behaviour, so TCP connections stay pooled and a query only opens/closes a channel. The inner client implements `ILinqService` + `IDisposable`, checks cancellation up front (the WCF contract has no token), and on dispose closes the channel (abort when faulted or on `CommunicationException` / `TimeoutException`). Its `RemoteClientTag` is `"Wcf"`.

**Provider-specific entities** -- Static container classes with inner types covering sequence / identity patterns unique to each provider:
- `FirebirdSpecific.SequenceTest` -- `[SequenceName("SequenceTestSeq")]` + column-name workaround (`Value_` avoids FB reserved word).
- `OracleSpecific.SequenceTest` -- uppercase table/sequence names, `SEQUENCETESTSEQ`. `OracleSpecific.StringTest` -- equality helper for Oracle empty-string-equals-NULL semantics.
- `PostgreSQLSpecific` -- four sequence/identity variants (`SequenceTest1`-`3`, `SequenceCustomNamingTest`) covering `[SequenceName]` + schema-qualified sequences, plus `TestSchemaIdentity` / `TestSerialIdentity` for schema-prefixed tables.

**Auxiliary types** -- `IPerson` interface (5 members), `Gender` enum with `[MapValue]` single-char mappings (`M/F/U/O`), `TypeValue` enum with `[MapValue(null)]` for `Value0` (tests null-enum mapping), `Interfaces.cs` (`IMappedId`, `IMappedId<T>`, `PersonBaseExternal` -- renamed from `IIssue4031` / `IIssue4031<T>` / `Issue4031BaseExternal`, names no longer carry the issue number) for interface-inheritance mapping regression, `FloatingPoint.cs` (static `FloatingPoint`: `Delta = 0.000000000001m` relative tolerance, `DeltaPercent = 0.0000000001d` for NUnit `Within(...).Percent`, and `AreClose(decimal expected, decimal actual)`; exists because .NET 11 converts `double` to `decimal` exactly instead of rounding to 15 significant digits, so provider round-trips through REAL or double no longer compare equal), `Extensions.cs` (`BeginTransaction` extension on `ITestDataContext`).

## Key types

| Type | File | Role |
|---|---|---|
| `ITestDataContext` | `ITestDataContext.cs` | Contract for all test data contexts, 20 `ITable<T>` + `GetParentByID` |
| `TestDataConnection` | `TestDataConnection.cs` | Primary `DataConnection` impl, also `ISystemSchemaData` |
| `TestDataCustomConnection` | `TestDataCustomConnection.cs` | Composition-based impl, exercises non-`DataConnection` `IDataContext` paths, forwards `IInfrastructure<IServiceProvider>` and `IInterceptable<IEntityServiceInterceptor>` to the wrapped connection |
| `Person` | `Person.cs` | Core test entity, `[Column(Configuration=...)]` per-provider overrides, `[Association]` to `Patient` |
| `ComplexPerson` | `ComplexPerson.cs` | Nested-record mapping (`[Column("FirstName","Name.FirstName")]`) via `FullName` value object |
| `LinqDataTypes` | `LinqDataTypes.cs` | Type-coverage table: `decimal`, `DateTime`, `bool`, `Guid`, `Binary`, `short`, `string` with provider-specific `DataType` and `PrimaryKey` overrides (ClickHouse, Ydb) |
| `FloatingPoint` | `FloatingPoint.cs` | Tolerance helper (`Delta`, `DeltaPercent`, `AreClose`), `LinqDataTypes` / `LinqDataTypes2` `Equals` compare `MoneyValue` via `AreClose` instead of `==` |
| `ParentInheritanceBase` | `ParentChild.cs:413` | Abstract root of `Parent`-table inheritance, null-code + value-code + default mappings |
| `InheritanceParentBase` | `InheritanceParentChild.cs:14` | Root of `InheritanceParent` table hierarchy, `TInheritance` interface |
| `NorthwindDB` | `NorthwindDB.cs` | `DataConnection` for Northwind, includes `FreeTextTable<>` and `WithUpdateLock<T>` helpers |
| `RemoteHost` | `Remote/RemoteHost.cs` | Static holder of `Loopback = "127.0.0.1"`, the shared bind/connect address for remote test hosts and clients |
| `TestGrpcDataContext` | `Remote/Grpc/TestGrpcDataContext.cs` | gRPC remote context, skips cert validation for local test servers, one shared static `HttpClient`, exposes `ServerAddress` (the server `Address` it talks to) |
| `TestHttpContextDataContext` | `Remote/HttpContext/TestHttpContextDataContext.cs` | HTTP remote context, one shared static `HttpClient`, absolute per-host request URIs |
| `TestSignalRDataContext` | `Remote/SignalR/TestSignalRDataContext.cs` | SignalR remote context with per-URL hub-connection pool and `Lease` wrapper (constructed from `hubUrl`) |
| `TestWcfDataContext` | `Remote/WCF/TestWcfDataContext.cs` | WCF remote context (`net462` only), `NetTcpBinding` with extended timeouts, shared per-endpoint `ChannelFactory` |

## Files (Tier 1 / Tier 2)

**Tier 1** (canonical anchors):

| File | Reason |
|---|---|
| `ITestDataContext.cs` | Defines the shared data-context contract for all test fixtures |
| `TestDataConnection.cs` | Primary concrete `DataConnection` used in 95%+ of tests |
| `Person.cs` | Core entity, exercises `[Column(Configuration)]`, `[Association]`, `IPerson` |
| `Tests.Model.csproj` | Project references reveal all remote transport dependencies |

**Tier 2** (all read, 24/24):

`Patient.cs`, `Doctor.cs`, `ParentChild.cs`, `InheritanceParentChild.cs`, `Northwind.cs`, `NorthwindDB.cs`, `LinqDataTypes.cs`, `ComplexPerson.cs`, `FullName.cs`, `Gender.cs`, `TypeValue.cs`, `TestIdentity.cs`, `IPerson.cs`, `Interfaces.cs`, `Extensions.cs`, `FirebirdSpecific.cs`, `OracleSpecific.cs`, `PostgreSQLSpecific.cs`, `TestDataCustomConnection.cs`, `FloatingPoint.cs`, `Remote/RemoteHost.cs`, `Remote/Grpc/TestGrpcDataContext.cs`, `Remote/HttpContext/TestHttpContextDataContext.cs`, `Remote/SignalR/TestSignalRDataContext.cs`, `Remote/WCF/TestWcfDataContext.cs`

## Inbound / outbound dependencies

**Outbound (this area depends on):**
- `LinqToDB` (core) -- `IDataContext`, `DataConnection`, `ITable<T>`, `DataOptions`, `MappingSchema`, `Sql.*` attributes
- `LinqToDB.Internal.Infrastructure` / `LinqToDB.Internal.Interceptors` -- `IInfrastructure<T>`, `IInterceptable<IEntityServiceInterceptor>` (used by `TestDataCustomConnection`)
- `LinqToDB.Mapping` -- `[Table]`, `[Column]`, `[PrimaryKey]`, `[Identity]`, `[Association]`, `[InheritanceMapping]`, `[SequenceName]`, `[MapValue]`, `[NotColumn]`, `[Nullable]`, `[NotNull]`
- `LinqToDB.Remote` -- `ILinqService`, `LinqServiceInfo` (implemented/wrapped by the SignalR `Lease` and the WCF `SharedFactoryLinqServiceClient`)
- `LinqToDB.Remote.SignalR` / `LinqToDB.Remote.SignalR.Client` -- `SignalRDataContext`, `SignalRLinqServiceClient`
- `LinqToDB.Remote.Grpc` -- `GrpcDataContext` (`!NETFRAMEWORK`)
- `LinqToDB.Remote.HttpClient.Client` -- `HttpClientDataContext` (`!NETFRAMEWORK`)
- `LinqToDB.Remote.Wcf` -- `WcfDataContext`, `IWcfLinqService` (`NETFRAMEWORK`)
- `LinqToDB.Scaffold` -- referenced in csproj, `TestDataConnection` uses `SystemSchemaModel` from `LinqToDB.Tools`
- `LinqToDB.DataProvider.SqlServer` -- `SqlServerExtensions.FreeTextTable` in `NorthwindDB`

**Inbound (consumers):**
- TESTS-INFRA (`Tests.Base`) -- `TestBase` uses `ITestDataContext`, `TestBase.Tables.cs` seeds via `TestDataConnection`
- TESTS-LINQ (`Tests/Tests.Linq`) -- every fixture queries through `ITestDataContext` / `TestDataConnection`
- TESTS-EFCORE -- some fixtures use `NorthwindDB` for Northwind tests
- TESTS-VB -- imports `Tests.Model` for VB LINQ tests
- All remote transport test areas (REMOTE-*) -- construct `Test<X>DataContext` from `Remote/` subfolder. Callers must now pass a hub URL (not a `HubConnection`) to `TestSignalRDataContext`, and use `RemoteHost.Loopback` for remote host binding/connection.

## Known issues / debt

- `TestDataCustomConnection` partially stubs `IDataContext` -- `UseOptions`, `UseMappingSchema`, `AddMappingSchema`, `SetMappingSchema` are no-ops (return `null` / do nothing). This means tests using `TestDataCustomConnection` cannot exercise per-scope mapping overrides.
- `TestWcfDataContext` and `FirebirdSpecific` are `NETFRAMEWORK`-only, the rest of the remote contexts are `!NETFRAMEWORK`. There is no `net462`-compatible HTTP remote context variant.
- `GetParentByID` on all four remote contexts throws `NotImplementedException` -- table-valued function tests implicitly require `TestDataConnection` and will silently skip on remote test runs unless the fixture guards on context type.
- Remote contexts now hold process-wide static state (shared `HttpClient`s, SignalR connection pool, WCF `ChannelFactory` cache) that is never torn down explicitly. Fine for test processes. A SignalR connection used by a cancelled/failed call is discarded rather than reused, and on net462 `PooledHubConnection.IsConnected` cannot see a dropped-but-not-yet-`Closed` connection (`TestSignalRDataContext.cs`).

## See also

- [TESTS-INFRA INDEX](../TESTS-INFRA/INDEX.md) -- `TestBase`, `DataProvider` helpers, seed-data scripts
- [TESTS-LINQ INDEX](../TESTS-LINQ/INDEX.md) -- fixtures consuming these entities
- [REMOTE-CLIENT INDEX](../REMOTE-CLIENT/INDEX.md) -- `RemoteDataContextBase` ancestry of the four remote contexts
- [MAPPING INDEX](../MAPPING/INDEX.md) -- attribute resolution pipeline these entities exercise

<details><summary>Coverage</summary>

Tier 1 (4/4 read):
- `ITestDataContext.cs` -- read in full
- `TestDataConnection.cs` -- read in full
- `Person.cs` -- read in full
- `Tests.Model.csproj` -- read in full

Tier 2 (24/24 read):
- `Patient.cs` -- read in full
- `Doctor.cs` -- read in full
- `ParentChild.cs` -- read in full (includes Parent, Parent1-5, Child, GrandChild, GrandChild1, ParentInheritanceBase*1-4, Functions/FunctionsExtensions/FunctionsOld)
- `InheritanceParentChild.cs` -- read in full
- `Northwind.cs` -- read in full
- `NorthwindDB.cs` -- read in full
- `LinqDataTypes.cs` -- read in full (LinqDataTypes + LinqDataTypes2)
- `ComplexPerson.cs` -- read in full (ComplexPerson, ComplexPerson2, ComplexPerson3)
- `FullName.cs` -- read in full
- `Gender.cs` -- read in full
- `TypeValue.cs` -- read in full
- `TestIdentity.cs` -- read in full
- `IPerson.cs` -- read in full
- `Interfaces.cs` -- read in full (IMappedId, IMappedId<T>, PersonBaseExternal; formerly IIssue4031, IIssue4031<T>, Issue4031BaseExternal)
- `Extensions.cs` -- read in full
- `FirebirdSpecific.cs` -- read in full
- `OracleSpecific.cs` -- read in full
- `PostgreSQLSpecific.cs` -- read in full
- `TestDataCustomConnection.cs` -- read in full
- `Remote/Grpc/TestGrpcDataContext.cs` -- read in full
- `Remote/HttpContext/TestHttpContextDataContext.cs` -- read in full
- `Remote/SignalR/TestSignalRDataContext.cs` -- read in full
- `Remote/WCF/TestWcfDataContext.cs` -- read in full
- `Remote/RemoteHost.cs` -- read in full (added in delta 2026-10-21)

- `FloatingPoint.cs` -- read in full (added in delta 2026-12-06)

Tier 3: none

Read (this run -- delta):
- `Tests/Model/FloatingPoint.cs` -- new (A): `FloatingPoint.Delta`, `DeltaPercent`, `AreClose(decimal, decimal)` relative-tolerance helper, motivated by .NET 11 exact double-to-decimal conversion.
- `Tests/Model/LinqDataTypes.cs` -- `LinqDataTypes.Equals` and `LinqDataTypes2.Equals` compare `MoneyValue` with `FloatingPoint.AreClose` instead of `==`.
- `Tests/Model/Interfaces.cs` -- renamed `IIssue4031` to `IMappedId`, `IIssue4031<T>` to `IMappedId<T>`, `Issue4031BaseExternal` to `PersonBaseExternal` (no mapping change).
- `Tests/Model/Remote/Grpc/TestGrpcDataContext.cs` -- new public `ServerAddress` property returning the base `Address`.
- `Tests/Model/Remote/SignalR/TestSignalRDataContext.cs` -- comment-only: pool and `Lease` rationale reworded (hub sets no `LinqToDBHubOptions`, a cancelled call may hold the call slot), no behavior change.

Read (prior run -- delta):
- `Tests/Model/LinqDataTypes.cs` -- added `[PrimaryKey(Configuration = ProviderName.Ydb)]` on `LinqDataTypes.ID` (`LinqDataTypes.cs:13`), alongside the existing ClickHouse-scoped `[PrimaryKey]` (`LinqDataTypes.cs:12`), satisfies the YDB every-table-needs-a-PK requirement.
- `Tests/Model/ParentChild.cs` -- added `[PrimaryKey(Configuration = ProviderName.Ydb)]` (with an explanatory `// YDB requires every table to have a primary key` comment) on `Parent.ParentID` (`ParentChild.cs:23`) and `GrandChild.GrandChildID` (`ParentChild.cs:171`), same YDB PK requirement.

Read (this run -- delta, 2026-10-09):
- `Tests/Model/InheritanceParentChild.cs` -- `InheritanceParent1` / `InheritanceChild1` converted to body-less class declarations, no mapping change.
- `Tests/Model/Northwind.cs` -- `ActiveProduct` converted to body-less class declaration, no mapping change.
- `Tests/Model/ParentChild.cs` -- `ParentInheritanceNull` converted to body-less class declaration, no mapping change.
- `Tests/Model/TestDataCustomConnection.cs` -- now implements `IInfrastructure<IServiceProvider>` and `IInterceptable<IEntityServiceInterceptor>` by forwarding to the wrapped `TestDataConnection`.

Read (this run -- delta, 2026-10-21):
- `Tests/Model/Remote/RemoteHost.cs` -- new; `RemoteHost.Loopback = "127.0.0.1"` shared bind/connect address.
- `Tests/Model/Remote/Grpc/TestGrpcDataContext.cs` -- per-context `HttpClient` replaced by one static shared client (no per-context undisposed handler).
- `Tests/Model/Remote/HttpContext/TestHttpContextDataContext.cs` -- primary ctor replaced by explicit ctor, shared static `HttpClient`, absolute URI `baseAddress + "remote/linq2db"`.
- `Tests/Model/Remote/SignalR/TestSignalRDataContext.cs` -- ctor takes `hubUrl`, per-URL static hub-connection pool with `Lease` / `PooledHubConnection`, `GetClient()` override, `LeasedClient` / `HubConnection` properties, lease returned on dispose.
- `Tests/Model/Remote/WCF/TestWcfDataContext.cs` -- shared `NetTcpBinding`, static per-endpoint `ChannelFactory` cache, `GetClient()` returns `SharedFactoryLinqServiceClient`, endpoint host switched from `localhost` to `RemoteHost.Loopback`.
</details>
