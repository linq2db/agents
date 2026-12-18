---
area: TESTS-INFRA
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 16/16
coverage_tier_2: 106/106
---

# TESTS-INFRA

Test harness shared by all `Tests/` projects. Provides provider selection via parameterized NUnit attributes, configuration loading, per-test context management, SQL baseline recording, remote-transport containers, resource-lane parallel execution, and extensibility hooks for downstream forks.

## Subsystems

### Provider selection (`Tests/Base/Attributes/`)

`DataSourcesBaseAttribute` is the root of the provider-selection tree. It implements `IParameterDataSource`, making it usable as an NUnit parameter source. `GetData()` returns the filtered provider list; if `IncludeLinqService` is true, each provider name is duplicated with the `LinqServiceSuffix` appended.

`DataSourcesAttribute` -- excludes a given set from all `TestConfiguration.UserProviders`. `IncludeDataSourcesAttribute` -- intersects the supplied list with `UserProviders`.

`CreateDatabaseSourcesAttribute` -- now delegates provider selection to the single-source-of-truth `TestConfiguration.GetCreateDatabaseProviders(Providers)` (default provider if not in `UserProviders`, plus `UserProviders` entries that are in `TestConfiguration.Providers` and not excluded), shared with the readiness wait in `TestBase.OnBeforeTest` so the two cannot drift.

`InsertOrUpdateDataSourcesAttribute` -- extends `DataSourcesAttribute`; hardcodes `Unsupported = { TestProvName.AllClickHouse, TestProvName.AllYdb }` (neither supports the upsert shape these tests exercise); constructors mirror the other `DataSourcesAttribute` subclasses (`params string[] except`, plus an `includeLinqService` overload). `Tests/Base/Attributes/InsertOrUpdateDataSourcesAttribute.cs`.

Feature-scoped attributes live under `Attributes/FeatureSources/` and extend `IncludeDataSourcesAttribute` (or `DataSourcesAttribute`). Examples:
- `AllJoinsSourceAttribute`: `AllSqlServer`, `AllOracle`, `AllFirebird`, `AllPostgreSQL`, `AllClickHouse`, **`AllDuckDB`**.
- `CteContextSourceAttribute` -- exposes `CteSupportedProviders` covering `AllSqlServer`, `AllFirebird`, `AllPostgreSQL`, `DB2`, `Ydb`, `AllSQLite`, `AllOracle`, `AllClickHouse`, `AllMySqlWithCTE`, `AllInformix`, `AllSapHana`, **`AllDuckDB`**.
- `IdentityInsertMergeDataContextSourceAttribute` -- restricts to `AllSybase`, `AllSqlServer2008Plus`, `AllPostgreSQL15Plus`, **`AllDuckDB`**.
- `SupportsAnalyticFunctionsContextAttribute` -- restricts to `AllSqlServer`, `AllOracle`, `AllClickHouse`, **`AllDuckDB`**.
  - (delta 2026-12-06) `SupportsAnalyticFunctionsContextAttribute.Unsupported` now lists `TestProvName.AllNativeAccess` instead of `AllAccess`, so the managed LibRed Access configurations are not excluded from analytic-function tests.
- `SupportsDateTimeOffsetContextAttribute` -- `DataSourcesAttribute` subclass (`AttributeTargets.Parameter`, linq service included by default) that excludes providers with no offset-carrying column type: `AllSqlCe`, `AllAccess`, `AllSapHana`, `AllDB2`, `AllSybase`, `AllFirebird` (2.5 has no type, 4+ rejects the offset on write), `AllInformix`. Excluded rather than declared as expected failures because the refusal is about the type, not the feature under test. Providers that carry an offset stay in scope even when they answer wrongly. `Tests/Base/Attributes/FeatureSources/SupportsDateTimeOffsetContextAttribute.cs`.

`ActiveIssueAttribute` -- no longer just marks configurations `RunState.Explicit`. It is now an `IApplyToTest` + `IWrapSetUpTearDown` attribute (`AllowMultiple = true`, method-only) that **runs the test and asserts it still fails**: the inner result is rewritten by the pure function `Decide(...)` -- failed the declared way becomes `ResultState.Inconclusive` (run stays green, summary carries the `[ActiveIssue] ` marker), passed becomes `Failure` ("issue fixed, remove the attribute"), failed some other way becomes `Failure` (regression or moved message), skipped/ignored/inconclusive is left alone. Declared shape: `ActiveIssue(int)` (builds `https://github.com/linq2db/linq2db/issues/<n>`), `ActiveIssue(string)`, or parameterless, plus `Details`, `Configuration`/`Configurations`, `SkipForLinqService`/`SkipForNonLinqService`, `Platforms` (`TestPlatform` flags enum `Any/Windows/Linux/MacOS`, for RID-dependent native-binary failures), `ErrorType`/`ErrorTypeName` (mutually exclusive) and `ErrorMessage` (matched via `ThrowsWhenAttribute.MessageMatches`, so `{0}` placeholders match as patterns). Remote cases match the type with `Contains`, direct ones with `StartsWith`. With several instances `SelectGoverning` prefers an explicitly targeted one over a blanket one; two equally specific matches fail the test as an authoring error. When a `ThrowsWhenAttribute` on the same method already governs the case (`GovernsCurrentCase`), `Decide` defers (returns null) so nesting order is irrelevant. Adds NUnit category `ActiveIssue`. `BaselinesMismatch` (bool, counts as explicit targeting, replaces the former `RequiresBaselines`) marks a known issue where the remote (`.LinqService`) context generates different SQL than the direct one. The verdict comes from the direct-vs-remote comparison recorded by `BaselinesWriter` (`TakeGatedComparison(test.Id)`, passed to `Decide` as a nullable `BaselineComparison`) and not from the failure message: `Mismatched` becomes Inconclusive, `Matched` becomes Failure (issue fixed, remove the attribute or narrow `Configuration`), and null (the other side did not run in this process, for example a filtered run) leaves a non-failing result alone and turns a failure into Failure. Do not combine it with `SkipForLinqService` / `SkipForNonLinqService` (either side of the pair can be the one that compares). `GovernsBaselinesMismatch(ITest)` lets the writer ask whether a case is gated (same selection as the command: `SelectGoverning`, ambiguity, Throws* deference). `AppliesTo` / `SelectGoverning` no longer take a `baselinesEnabled` override, and the comma-list `Configuration(s)` parsing and matching moved to the shared internal `ConfigurationNames`. Doc guidance on `ErrorType`: a Shouldly wrong-results assertion fails with a message starting `Shouldly.ShouldAssertException`, so pin it by type, while an NUnit `Assert` failure carries no type name, so pin it with `ErrorMessage`. The command brackets itself with `TestProgressTracker.BeginDeferred`/`CommitDeferred` (see Test progress reporting). `Tests/Base/Attributes/ActiveIssueAttribute.cs`.

Delta 2026-12-06 -- result-wrapper robustness: both `ActiveIssueAttribute` and `ThrowsWhenAttribute` now wrap `innerCommand.Execute(context)` in try/catch and, on an exception, take `context.CurrentResult` and call `RecordException(ex)`. A fixture without `[SetUp]`/`[TearDown]` has no inner command that converts the test's exception into a `TestResult`, so the raw exception previously bypassed the decision code and a gated failure was not recognised or rewritten. The `ErrorType` doc now advises pinning the failing assertion's expected value with `ErrorMessage` (`"should be{0}<expected>{1}but was"`) when a test makes more than one Shouldly assertion, since any other Shouldly failure otherwise matches too.

`ThrowsWhenAttribute` -- wraps a test command to assert that an exception of a given type is thrown when a parameter matches a specific value. Two constructors: one accepting `Type expectedException`, one accepting `string expectedException` (full type name). Inner `ThrowsWhenCommand : DelegatingTestCommand` runs the test then checks the result message. Virtual `ExpectsException(object)` handles string-contains matching; virtual `ExpectsFirst(object)` controls whether the message must *start with* the exception type (true for non-LinqService provider variants, false for LinqService suffix -- the exception type appears later in the message). New: `AlsoWhenParameter`/`AlsoWhenValue` add a second parameter condition on the same instance (stacking two instances does not work because each wraps independently); internal `MessageMatches(actual, expected)` treats `{n}` placeholders as `.*?` (Singleline regex) so tests can name an `ErrorHelper` format constant; internal `GovernsCurrentCase`/`AlsoWhenMatches`/`GetParameterIndex` expose its decision to `ActiveIssueAttribute`; `Execute` now defers progress booking like `ActiveIssueCommand`. `SkipCIAttribute` is `CategoryAttribute` with `TestCategory.SkipCI`.

`ThrowsCannotBeConvertedAttribute` -- sealed subclass of `ThrowsForProviderAttribute`. Hardcodes exception type to `LinqToDBException` and matches error message fragment `"could not be converted to SQL."`, covering both multi-line (`"The LINQ expression could not be converted to SQL.\nExpression:\n..."`) and single-line (`"The LINQ expression '<expr>' could not be converted to SQL."`) formats produced by `SqlErrorExpression.CreateException`. `Tests/Base/Attributes/ThrowsCannotBeConvertedAttribute.cs`.

`ThrowsRequiresCorrelatedSubqueryAttribute` -- sealed subclass of `ThrowsForProviderAttribute`. Constructor takes `bool simple = false`. When `simple=false`, expects `LinqToDBException` with `ErrorHelper.Error_Correlated_Subqueries` from both `ProviderName.Ydb` and `TestProvName.AllClickHouse`. When `simple=true`, only `ProviderName.Ydb` is in the throws-list (ClickHouse supports simple correlated subqueries via `IsSupportedSimpleCorrelatedSubqueries`). Also adds NUnit category "CorrelatedSubquery" to the test via `ApplyToTest`. `Tests/Base/Attributes/ThrowsRequiresCorrelatedSubqueryAttribute.cs`.

Parallelism-marker attributes: `QueryCacheTestAttribute` -- sealed, derives from `ParallelizableAttribute(ParallelScope.None)` (so it publishes the same `ParallelScope` property as `[NonParallelizable]` and lands on the exclusive lane) and implements `ITestAction`: `BeforeTest` lifts `QueryCache.Default.MaxEntriesOverride` to null (the configured cap, captured once, is restored in `AfterTest`) so the cap on netfx/32-bit legs cannot evict entries the test expects to hit. For tests asserting `GetCacheMissCount()` deltas or query identity. `UsesRemoteContextAttribute` -- marker for tests that append the LinqService suffix to a non-remote parameter in the body, so `DatabaseLaneStrategy` still takes the secondary mutex (see Parallel execution).

`PerformanceAttribute` (`Tests/Base/Attributes/PerformanceAttribute.cs`, new) -- sealed `CategoryAttribute` (method or class) adding `TestCategory.Performance` (`"Performance"`, new constant in `TestCategory.cs`). Marks a test that bounds wall-clock time. Pair it with `SkipCIAttribute` because such a bound is unreliable on a shared or parallel runner (run locally by name or category).

### Configuration loading (`TestConfiguration`, `SettingsReader`)

`TestConfiguration` is a static class whose constructor runs once per test assembly:
1. Searches upward from the assembly directory for `DataProviders.json` and `UserDataProviders.json`.
2. Deserializes both via `SettingsReader.Deserialize()` which merges them: user settings win; the `BasedOn` field allows inheritance; `++`/`---` shorthand expands/clears; `-` prefix removes individual entries. `TestSettings` gained `MaxParallelLanes` (`int?`, merged with `??=`).
3. Populates `UserProviders`, `SkipCategories`, `DefaultProvider`, `BaselinesPath`, **`MaxParallelLanes`** (cap on concurrent provider lanes; null means the dispatcher host defaults it, documented as `2 x Environment.ProcessorCount` in `SettingsReader`), and registers all connection strings into `TxtSettings.Instance` (non-framework) or `DataConnection.AddOrSetConfiguration` (net462).
4. Exposes `Providers` -- the master compile-time list of all recognizable provider names. **As of PR #5451, `TestProvName.AllDuckDB` is included in this list.** `EFProviders` now includes `AllMySqlConnector` on every TFM (the old `#if !NET10_0` exclusion is gone).
5. Applies the `--provider` command-line override (see *Command-line integration* below) to `UserProviders`/`EFProviders` before either is exposed.
6. `GetCreateDatabaseProviders(IReadOnlyCollection<string> exclude)` -- the providers `a_CreateData.CreateDatabase` generates a case for (narrower than `UserProviders`: Northwind contexts and TestNoopProvider reach tests and become lane keys without a CreateDatabase case).
7. `TestSettings.DisableRemoteContext` is now merged in `SettingsReader.Merge` (`??=`) like the other optional settings, so a `BasedOn` base can supply it. Configuration section names are keyed by TFM through `TestUtils.GetConfigName()`: `NETFX`, `NET100`, `NET110` (`NET80`/`NET90` and their `.Azure` variants are gone with the net8/net9 TFMs).

`TxtSettings` -- implements `ILinqToDBSettings`. Queried at connection-open time on non-netfx TFMs.

### Provider configuration and database setup (`DataProviders.json`, `UserDataProviders.json.template`, `Data/`)

These files are newly assigned to this area. `DataProviders.json` is the checked-in connection-string catalog read by `TestConfiguration`. `UserDataProviders.json.template` is the copy-and-edit template for the git-ignored `UserDataProviders.json` (user settings win in `SettingsReader`). `Data/Create Scripts/*.sql` are the per-provider schema scripts run by `CreateDatabase`. `Data/Setup Scripts/*.cmd` plus `readme.md` build the docker containers (agent scope for containers is start/stop only, see `AGENTS.md`).

SQL Server test-database matrix reshuffle (this delta):
- `SqlServer.SA` / `SqlServer.SA.MS` (database `TestDataSA` / `TestDataMSSA`, 2019 container, port 1419) are gone. Replaced by `SqlServer.CS` / `SqlServer.CS.MS` -- a **SQL Server 2025** database (`TestDataCS` / `TestDataMSCS`, port 1425) created with `COLLATE Latin1_General_CS_AS` (case-sensitive data **and** catalog), which is also the configuration that now exercises SequentialAccess mode (`TestProvName.SqlServerSequentialAccess*` are aliases of it).
- `SqlServer.Contained` / `SqlServer.Contained.MS` moved from the 2019 container (1419) to 2025 (1425): `CONTAINMENT = PARTIAL COLLATE Latin1_General_CS_AS` (case-sensitive data, always case-insensitive catalog), after `sp_configure 'contained database authentication', 1` + `RECONFIGURE`.
- `Data/Setup Scripts/sqlserver2025.cmd` and `sqlserver2025-win.cmd` now create all four extra databases (the `-win` variant uses `mssql-tools` with `-C`, the Linux one `mssql-tools18` with `-No`). `sqlserver2019.cmd` shrinks to plain `TestData` / `TestDataMS` (+ Northwind and the FTS databases): the old case-sensitive 2019 `TestData` (with `CATALOG_COLLATION = SQL_Latin1_General_CP1_CI_AS`) is no longer special, so `TestProvName.AllSqlServerCS` is deleted and 2019 is case-insensitive like the other versions. `readme.md` lines for the three scripts were updated to match.
- `Data/Create Scripts/SqlServer.sql`: the `-- SKIP <provider> BEGIN/END` guards for the JSON/VECTOR column block no longer list SA/Contained (those 2025 databases now get `jsonDataType` / `vectorDataType`), and the other guard blocks rename `SqlServer.SA[.MS]` to `SqlServer.CS[.MS]`.
- `DataProviders.json` carries the same renames in both connection-string blocks (the second block addresses `Server=localhost` without a port) and in the default provider list. `UserDataProviders.json.template` renames the commented provider entries in all four lists, and its SA/Contained connection strings are corrected: the old template had malformed strings (missing `Server=` prefix, and a missing separator after the password on `SqlServer.Contained`), the new ones are full `Server=localhost,1425` strings.
- `DataProviders.json` also adds a `SapHana.Native` entry (`Provider: Sap.Data.Hana`, `Server=localhost:39017`, `Current Schema=TESTDBNATIVE`) beside `SapHana.Odbc`.

Delta 2026-12-06 (config and data):
- Target-framework sections in `DataProviders.json`, `UserDataProviders.json.template` and `Data/Setup Scripts/UserDataProviders.json` are `NET100` and `NET110` (net8/net9 sections removed). `DataProviders.json` adds `Azure.TestJob` (`BasedOn: AzureConnectionStrings`), the single per-job provider-list key staged as `UserDataProviders.json` for whichever TFM a CI leg runs (`Build/Azure/configs/<job>.json`). `NETFX.Azure`, `NET100.Azure`, `NET110.Azure` now `BasedOn` it, so a new .NET version costs only its own two sections here. In the template the former `NET80` block became `NET100`, `NET90` became `NET110`, and the old standalone `NET100` copy is deleted.
- Managed MS Access provider (LibRed): new configurations `Access.LibRed.Mdb` / `Access.LibRed.Accdb` (+ `.Data` variants) with a `Data Source=Database/[Data/]TestData.LibRed.{mdb,accdb}` connection string (Data Source is the only keyword it takes). They are listed in the non-netfx provider list only, because LibRed has no netfx build. Seed files `Data/TestData.LibRed.mdb` and `Data/TestData.LibRed.accdb` are new binaries, copied by `DatabaseUtils.CopyDatabases` (new switch cases for `Access.LibRed.Mdb.Data` and `Access.LibRed.Accdb.Data`). The template gains the same commented entries and connection strings.
- `Data/Setup Scripts/pgsql19.cmd` now pulls and runs `postgres:19` (was `19beta1`).
- Linux-host `.sh` counterparts (new): every `.cmd` that runs a Linux image except `all.cmd` has a `.sh` twin in `Data/Setup Scripts/` (`clickhouse.sh`, `pgsql10..19.sh`, `oracle11..23.sh`, `sqlserver2017..2025.sh`, `firebird25..50.sh`, `mysql.sh`, `mariadb.sh`, `db2.sh`, `informix14.sh`, `saphana2.sh`, `sybase-ase.sh`, `ydb.sh`) doing the same steps with plain `docker`, runnable from any directory (`cd "$(dirname "$0")"`). Helpers `wait.sh`, `wait-err.sh`, `wait-exit.sh`, `pgsql-createdb.sh` exit non-zero instead of polling forever when the container stops, and callers chain `|| exit 1`. PostgreSQL `.sh` scripts do not mount `/var/run/postgresql` (host socket dir on Linux); `saphana2.sh` uses the `hdbsql` inside the HANA container instead of `Redist/SapHana/hdbsql.exe`.
- YDB container: `ydb.cmd` / `ydb.sh` now set `YDB_USE_IN_MEMORY_PDISKS=true` (the literal string; `1` was silently ignored) and copy `ydb-preinit.sh` into `/preinit.d` of the container. The script empties `${YDB_WORKING_DIR:-/ydb_data}` before each start, because in-memory PDisks do not survive a restart and a restarted container otherwise has no storage pools (ydb-platform/ydb#17760). A container created by an older script must be recreated.
- Script renames/fixes: `informix.cmd` is now `informix14.cmd` (container `informix14`, referenced from `all.cmd` and `start-minimal.ps1`); `start-minimal.ps1` uses `mysql.cmd` (was `mysql80.cmd`); `mysql57.cmd` pulls `mysql:5.7` (was a nonexistent `mysql57:5.7`).
- `Tests/Linq/Tests.csproj` and `Tests/Tests.Playground/Tests.Playground.csproj` drop the net8-only `Sap.Data.Hana.Net.v8.0` package (only `v10.0` remains). `Tests.csproj` also sets `SatelliteResourceLanguages=en`, adds a `Tests.Scaffold.Harness` project reference (non-net462), and removes the `System.Security.Cryptography.Pkcs` pin on net11+ (NU1510). `Tests.Base.csproj` drops the `Microsoft.AspNetCore.Server.Kestrel.Core` pin and has the same net11 `Pkcs` removal.

### Environment switches (`TestEnvironment`)

Static class reading the `L2DB_*` environment switches once at type load (mirrors the table in `CONTRIBUTING.md`): `QueryCacheMax` (`L2DB_TEST_QUERYCACHE`, `int?`, default policy deliberately left to the caller since it depends on bitness/TFM), `AssertState` (`L2DB_ASSERT_STATE` set to 1, per-test shared-table comparison), `ParallelDiagnostics` (`L2DB_PARALLEL_DIAG` set to 1, dispatcher routing trace). `Tests/Base/TestEnvironment.cs`.

### Command-line integration (`TestCommandLine`, `TestRunCommandLineProvider`)

`TestCommandLine` (static) parses linq2db's test-run options directly from `Environment.GetCommandLineArgs()` rather than through an MTP service, because the values (`Providers`, `TestProgress`) are needed during static-constructor / NUnit-discovery time, before any Microsoft.Testing.Platform service is resolvable, and independent of how the run was launched (`dotnet test` vs the bare test executable). Two options: `--provider` (`ProviderOption`, repeatable, space- or comma-separated; `GetValues` handles both `--provider a b,c` and `--provider=a,b` forms) and `--test-progress` (`TestProgressOption`, `ArgumentArity.ZeroOrOne`; `GetSingle` returns `null` when absent, `""` when bare, else the supplied directory/`.json` path).

`TestRunCommandLineProvider : ICommandLineOptionsProvider` declares both options to Microsoft.Testing.Platform so the NUnit MTP runner lists them under `--help`; `TestRunBuilderHook.AddExtensions(ITestApplicationBuilder, string[])` registers the provider and is wired via the `TestingPlatformBuilderHook` MSBuild item declared in `linq2db.BasicTestProjects.props`. `Tests/Base/Tests.Base.csproj` adds a `Microsoft.Testing.Platform` package reference to host this provider. The `--test-progress` help text now names the default path `.build/.agents` (was `.build/.claude`). `Tests/Base/TestRunCommandLineProvider.cs`.

`TestConfiguration.ProviderOverride` (a `HashSet<string>?` built from `TestCommandLine.Providers`) changes provider selection two different ways depending on target: for the main test set it **replaces** `UserProviders` wholesale -- any provider with a connection string in `DataProviders.json`/`UserDataProviders.json` can run without editing the file; a provider named via `--provider` with no matching connection string only gets a `TestContext.Out.WriteLine` warning, not a hard failure (it fails later, at connection-open time). For `EFProviders` it **intersects** instead (`ApplyEFProviderOverride`), since forcing an EF-unsupported provider into the curated list would just break every EF fixture.

### Parallel execution (`Tests/Base/Parallelization/`, `DatabaseLaneStrategy`)

Tests now run in parallel across providers while tests on one physical database stay serial. The generic engine lives in namespace `NUnit.ParallelByResource` (nunit/nunit#165 and #3122 workaround); the linq2db policy is `DatabaseLaneStrategy` in `Tests`.

- `ResourceLaneDispatcher : IWorkItemDispatcher` -- installed over NUnit's `ParallelWorkItemDispatcher` by `ResourceLaneDispatcherInstaller.TryInstall(strategy, diagnostics, maxLanes, out levelOfParallelism, out installed)` from assembly one-time setup (no-op returning false on a non-parallel run). `Dispatch` order: (1) already holding the gate on this thread -> run inline; (2) `[NonParallelizable]` (detected via the `ParallelScope.None` property, because a method-level mark yields `ExecutionStrategy.Direct`) -> **exclusive lane**; (3) `CompositeWorkItem` -> forwarded to the original dispatcher; (4) leaf -> `IResourceLaneStrategy.Classify(test)` (null == `GatedInline`). `Start` throws (must never reach it). `CancelRun()` (no `force` argument any more) cancels the original and completes lanes; `Shutdown(report, timeout)` joins each lane thread (skipping the current thread) and reports lanes stuck on a named test.
- Lane kinds (`SerialLane`, one background thread each, `LaneGating`): **Read** (resource lane, per `ResourceKey`, case-insensitive: takes the shared `ReaderWriterLockSlim` read lock, a `_laneThrottle` permit capped at `maxLanes`, and optionally the global `_secondaryMutex` semaphore), **Write** (exclusive lane: write lock, waits for all resource lanes to go idle, not throttled), **None** (ungated lane in a separate keyspace for resource preparation: no lock, no permit, own thread). Per-thread `ThreadLocal<bool> _gateHeld` lets synchronous nested dispatches skip the non-recursive gate. A per-item exception is contained and logged so a lane thread never dies silently. `Enqueue` after `Complete` runs the item inline.
- `LaneDisposition` enum (`GatedInline`, `SerialLane`, `Ungated`) and `LaneAssignment` readonly struct with factories `GatedInline()`, `Serial(key, requiresSecondaryMutex)`, `Ungated(key)`. `IResourceLaneStrategy.Classify(ITest)` is the single customization seam. `IParallelDiagnostics` (`Log(string)`) with `NullParallelDiagnostics.Instance` (default) and `DelegateParallelDiagnostics(Action<string>)`.
- `ResourceLaneDispatcher` ungated-wait (new): the constructor now takes `activeTests` (`IReadOnlyList<ITest>`, passed by `ResourceLaneDispatcherInstaller` from `TestContext.CurrentContext.ActiveTests`) and `ungatedTimeout` (default 5 minutes). Tests classified `Ungated` (and not inside a `[NonParallelizable]` scope, `IsInsideNonParallel`) are recorded in `_pendingUngated`; ungated lanes call `OnUngatedItemFinished` as `afterItem` hook. The exclusive lane's `beforeItem` hook `WaitForUngatedItems` blocks on `_ungatedDone` before taking the write lock, since ungated tests take no lock and global state changed by a `[NonParallelizable]` test could break their preparation. On timeout it logs the pending names via `TestContext.Progress`, sets `_ungatedDone` and never waits again; `CompleteLanes` also sets it. `SerialLane` gained `beforeItem` / `afterItem` ctor parameters. `IsPendingUngated(testId)` is public.
- `ResourceReadinessLatch` -- per-key one-shot `ManualResetEventSlim` gate (`MarkReady`, `WaitReady(key, timeout)`). linq2db holds one in `CustomTestContext` (`MarkDatabaseReady`, `AwaitDatabaseReady` with a 2-minute bound, `IsDatabaseReady` non-blocking probe).
- `DatabaseLaneStrategy.Classify`: no provider context -> `GatedInline`; a `CreateDatabase` case (`NUnitUtils.IsCreateDatabase`) -> `Ungated(context)`; otherwise `Serial(context, requiresSecondaryMutex)` where the mutex is required for a remote variant or a `[UsesRemoteContext]` test. Direct and remote variants of one provider share a lane (`NUnitUtils.GetContext` strips the remote suffix), and the secondary mutex serializes tests that share the single in-process LinqService host.
- `NUnitUtils` helpers added: `UsesRemoteContext(test)` (method or class `[UsesRemoteContext]`), `IsGloballyExclusive(test)` (walks parents for `ParallelScope.None`), plus existing `IsCreateDatabase` and `GetContext`.
- `TestBase.ParallelExecutionEnabled` (static, set by `TestsInitialization` when the dispatcher is installed) gates the readiness wait in `OnBeforeTest`: non-CreateDatabase tests block on `AwaitDatabaseReady(provider)`; on timeout they `MarkDatabaseReady` themselves so other waiters do not each pay the full wait. `OnAfterTest` signals readiness for a CreateDatabase case before its try block so a failed create still unblocks waiters.
- `TestInMemoryDatabases` -- `AddKeepAlive(IDisposable)` / `DisposeAll()` holding connections open for the run: shared in-memory SQLite/DuckDB databases, expensive-first-open Access over ODBC, and Access over OLE DB (teardown races access-violate the process). No-op when nothing is registered.

### Provider name registry (`TestProvName`)

`TestProvName` -- static class of `const string` fields. Each entry is a comma-separated list of provider configuration names for one logical group. As of PR #5451 (DuckDB): **`AllDuckDB = ProviderName.DuckDB`** was added. DuckDB is **not** in `WithWindowFunctions` or `WithApplyJoin`. DuckDB uses `$` as its query parameter prefix.

SQL Server coverage now extends to 2025: `AllSqlServer2025`, `AllSqlServer2025MS`, `AllSqlServer2025Plus` (includes `AllSqlAzure` + `AllSqlAzureMi`), and `AllSqlServer2022Plus` / `AllSqlServer2019Plus` / etc. ranges updated accordingly. PostgreSQL coverage now extends to v19: `AllPostgreSQL17Plus`, `AllPostgreSQL18Plus = ProviderName.PostgreSQL18`, and **`AllPostgreSQL19Plus = ProviderName.PostgreSQL19`** (PR #5644); `AllPostgreSQL18Plus` chains into it (`{ProviderName.PostgreSQL18},{AllPostgreSQL19Plus}`), and the `AllPostgreSQL15Plus` / `AllPostgreSQL` ranges include it transitively. Newer range groups: `AllPostgreSQL12Plus = {PostgreSQL12},{AllPostgreSQL13Plus}`, `AllPostgreSQL93Minus = {PostgreSQL92},{PostgreSQL93}`, `AllPostgreSQL10Minus = {AllPostgreSQL9},{PostgreSQL10}`.

SQL Server group rework (this delta): `SqlServerCaseSensitive = "SqlServer.CS"` (+ `SqlServerCaseSensitiveMS`, `AllSqlServerCaseSensitiveCatalog`) replace the `SA` constants, which survive only as aliases (`SqlServerSequentialAccess*` = the CS configs). New `AllSqlServerCaseSensitiveData = CS + Contained` replaces the deleted `AllSqlServerCS` (which was 2019 + 2019.MS). `AllSqlServer2019` is back to plain `SqlServer2019,SqlServer2019MS`, while `AllSqlServer2025` now also contains `AllSqlServerCaseSensitiveCatalog` and `AllSqlServerContained`, so CS/Contained count as 2025 for every `AllSqlServer2025*` / `...2025Plus` range. `AllSqlServerSystem`, `AllSqlServerMS` and `AllSqlServer2016PlusMS` additionally list `SqlAzureMi` / `SqlAzureMiMS`. `AllSqlServer2019MinusSystem` / `AllSqlServer2019MinusMS` drop SA/Contained. `AllSqlServer2025PlusMS` gains the CS.MS and Contained.MS configs. `Tests/Base/TestProvName.cs`.

Delta 2026-12-06 -- Access split: `AllAccess` is now `{AllNativeAccess},{AllAccessLibRed}`. New `AllNativeAccess = {AllAccessOleDb},{AllAccessOdbc}` (Microsoft drivers) and `AllAccessLibRed = {AccessLibRedMdb},{AccessLibRedAccdb}` (constants `AccessLibRedMdb = "Access.LibRed.Mdb"`, `AccessLibRedAccdb = "Access.LibRed.Accdb"`: one managed data provider, two database files). `AllAccessOleDb`, `AllAccessOdbc`, `AllAccessJet` are unchanged. Code that means native Access driver behaviour (positional parameters, no analytic functions) uses `AllNativeAccess`.

### Provider-name comparison helpers (`ProviderNameHelpers`)

Extension methods on `string` (context/provider name), extracted from what used to be `TestBase` instance/static members: `IsAnyOf(this string context, params string[] providers)` (strips the remote suffix, matches against comma-split provider lists), `IsRemote()` / `StripRemote()` (based on `TestBase.LinqServiceSuffix`), `SupportsRowcount()` (**now reads `DataConnection.GetDataProvider(context.StripRemote()).SqlProviderFlags.IsAffectedRowsCountSupported`** instead of hardcoding ClickHouse/Ydb, so tests and the library cannot drift), `IsUseParameters()` (false for ClickHouse), `IsUsePositionalParameters()` (true for SapHana/AllNativeAccess -- the managed LibRed Access configurations are not positional), `SplitAll(this IEnumerable<string>)` (flattens comma-lists to individual provider names). `TestBase.Utils.cs`, `TestBase.Context.cs`, `TestBase.Identity.cs`, and `TestConfiguration.Providers`'s `.SplitAll()` call all consume these as free-standing extensions rather than calling into `TestBase` itself. `Tests/Base/ProviderNameHelpers.cs`.

### Base test class (`TestBase`)

`TestBase` is `abstract partial`. Key partials:
- `TestBase.cs` -- static constructor sets `DataConnection.WriteTraceLine`; `[SetUp]`/`[TearDown]`. `LastQuery` is now stored per test in `CustomTestContext` (`LASTQUERY` key) rather than a static field. `OnBeforeTest` clears any stale server-provider marker (`CustomTestContext.SetServerProvider(null)`), calls `CustomTestContext.Begin(isRemote, provider)`, and performs the parallel readiness wait (see Parallel execution).
- `TestBase.cs` (this delta) -- after `CustomTestContext.Begin`, `OnBeforeTest` sets `CustomTestContext.BASELINE_DISABLED` when `NoBaselinesAttribute.AppliesTo(test)` (set after `Begin` on purpose: an attribute hook running earlier would write to a context that is then replaced). The parallel readiness wait is now one call, `CustomTestContext.EnsureDatabaseReady(provider)` (wait up to 2 minutes, then `MarkDatabaseReady` on timeout so other waiters do not each pay the wait).
- `TestBase.Context.cs` -- `GetDataContext` / `GetDataConnection` factory methods.
- `TestBase.AssertQuery.cs` -- executes query against DB, re-evaluates LINQ expression in-memory, calls `AreEqual`. Expression rewriting handles `SqlQueryRootExpression` (replaces with a `ConstantExpression` of the `DataContext`) in addition to `ExpressionConstants.DataContextParam`. `RemapNullsOrdering` translates `LinqExtensions.OrderBy/OrderByDescending/ThenBy/ThenByDescending` overloads with a `Sql.NullsPosition` argument into two-step standard LINQ ordering: a null-grouping key (`0`/`1` constant) followed by the actual value key, reproducing NULLS FIRST/LAST semantics in-memory. The in-memory rewriter also guards nullable reads: `VisitUnary` (a `Convert`/`ConvertChecked` to a nullable type) and `VisitMethodCall` (`Sql.ToNullable`/`Sql.AsNullable`) go through `TryGuardNullableRead`, which, when the source is a value-type member of a possibly-null instance, emits `instance == null ? null : read`, so the in-memory result keeps the NULL the database returns instead of `default(T)`.
  - (delta 2026-12-06) The in-memory rewrite maps the 2-argument `LinqExtensions.AsQueryable(source, ...)` to plain `Queryable.AsQueryable`, so the expected side does not query the database again (once per outer row when correlated).
- `TestBase.Asserts.cs` -- `AssertState` toggle `_assertStateEnabled` is now a `readonly` field initialised from `TestEnvironment.AssertState` (`L2DB_ASSERT_STATE=1`), so the shared-table pollution check can be switched on without recompiling.
- (delta 2026-12-06) `TestBase.Asserts.cs` adds floating-point tolerant comparison: `AreEqualWithinDelta<T>(expected, result, delta)` and `AssertQueryWithinDelta<T>(query, delta)` use a private `DeltaComparer<T>` (constant `GetHashCode` of 0 because `Enumerable.Except` buckets by hash first). It compares `decimal`/`double`/`float` with a **relative** tolerance (`delta * max(1, abs(x))`), walks public instance properties of projections/entities member by member, and leaves leaf types (primitives, enums, string, date/time, Guid, enumerables) and property-less field-mapped entities (`LinqDataTypes`) on their own `Equals`. Constants `FloatingPointDelta = FloatingPoint.Delta` and `FloatingPointDeltaPercent` (for NUnit `Within(...).Percent`). Motivation: .NET 11 converts double to decimal exactly instead of rounding to 15 digits. The `AssertState` failure path now passes the original exception as the inner exception of the `"SMOrc"` `InvalidOperationException`.
- `TestBase.Tables.cs` -- rewritten: the per-fixture lazy-loaded backing fields, the `EnsureModel` double-checked lock and `InitPatientPerson` are gone. All reference tables (`Types`, `Types2`, `Person`, `Patient`, `Doctor`, `Parent`/`Parent1`/`Parent4`/`Parent5`, `Child`, `GrandChild`/`GrandChild1`, the `Inheritance*` / `ParentInheritance*` families) are now read from one process-wide `ReferenceData` snapshot (`static volatile ReferenceData? _referenceData`, `Lock _referenceDataSync`). `ReferenceData.Load(configuration)` reads the default database once (logging and baselines disabled, `Child.Delete(c => c.ParentID >= 1000)` first) and wires the in-memory object graph (Person/Patient, Parent/Child/GrandChild associations). `protected static CaptureReferenceData(context)` is called by the default provider's `CreateDatabase` once its scripts ran (only when `context` equals `TestConfiguration.DefaultProvider`). The `Data` getter returns the snapshot, else under parallel execution waits on `CustomTestContext.EnsureDatabaseReady(DefaultProvider)`, else (serial run, CreateDatabase filtered out) loads lazily under the lock. The properties are thin projections of `Data` (`Types => Data.Types`, ...). Northwind lazy properties and `DataCache<T>` are unchanged.
- `TestBase.Concurrent.cs` -- `ConcurrentRunner` thread-pool parallelization. Results are now a `ConcurrentRunOutcome<TParam,TResult>` record: the `checkAction` runs on the worker thread and a passing result is dropped immediately (retaining all peaked ~570MB for one EagerLoadMultiLevel lane), only failures keep result/last query/parameters. Query exceptions and check failures are rethrown through `ExceptionDispatchInfo.Capture` (original stack preserved); the diagnostic re-run on the shared connection is guarded so its own failure cannot replace the reported one.
- **`TestBase.Identity.cs`** -- `ResetPersonIdentity`, `ResetAllTypesIdentity`, `ResetTestSequence`. Covers Access, DB2, Firebird, Informix, MySQL, Oracle, PostgreSQL, SAP HANA, SQL Server, SqlCe, Sybase, SQLite, Ydb, and **DuckDB**. DuckDB lacks `ALTER SEQUENCE RESTART` and cannot drop a sequence a column default depends on, so it now runs four statements: `ALTER TABLE ... DROP DEFAULT`, `DROP SEQUENCE IF EXISTS`, `CREATE SEQUENCE START N`, then `ALTER TABLE ... SET DEFAULT NEXTVAL(...)` (Person.PersonID, AllTypes.ID, SequenceTest3.ID).
- **`TestBase.Utils.cs`** -- `LinqServiceSuffix = ".LinqService"`, `GetProviderName`, `GetParameterToken` (DuckDB returns `'$'`), `IsCaseSensitiveDB`, `IsCaseSensitiveComparison` (includes `AllDuckDB` as case-sensitive).
  - (this delta) `IsCaseSensitiveDB` / `IsCaseSensitiveComparison` test `TestProvName.AllSqlServerCaseSensitiveData` (SqlServer.CS and SqlServer.Contained, both created with a case-sensitive data collation) instead of the removed 2019-based `AllSqlServerCS`.

### Custom test context (`CustomTestContext`)

No longer a single global instance (the old comment "because we don't use parallel test run" is gone). Contexts are per test: `Begin(isRemote, provider)` (called from `TestBase.OnBeforeTest`) creates a fresh context stored in `_byTest` keyed by NUnit `CurrentTest.Id` (AsyncLocal is unreliable under NUnit's async flow). A remote (LinqService) test also publishes it in `_remoteByProvider` keyed by provider so the shared in-process server can resolve it. `TestLinqService.CreateDataContext` calls `SetServerProvider(configuration)` (an `AsyncLocal<string?>`), and `Get()` checks that server marker **first**, then the current test id, then falls back to `_shared`. `Release()` removes both entries. The fallback `_shared` instance (for writes outside any test) refuses to store `TRACE` and `BASELINE` buffers so it cannot grow unbounded. Well-known keys: `BASELINE`, `TRACE`, `TRACE_CAPTURED`, `BASELINE_DISABLED`, `TRACE_DISABLED`, and new `LASTQUERY`. `TRACE_CAPTURED` is set inside `TestBase.cs`'s `DataConnection.WriteTraceLine` callback whenever a trace line is recorded for the current test; `OnAfterTest` checks it (alongside `FailCount > 0`) before appending the accumulated trace to the NUnit failure message, so trace-echo suppression under CI (`EchoTraceToConsole = false`) doesn't also suppress failure diagnostics -- the two are independent. The database-readiness latch API also lives here (see Parallel execution).

### Baseline management (`BaselinesManager`, `BaselinesWriter`)

`BaselinesWriter` -- writes per-test `.sql` files. Strips noise: `BeforeExecute\n`, `(asynchronously)` suffixes, **all `BeginTransaction(*)` variants (including async `BeginTransactionAsync(*)`), `DisposeTransaction\n`, and `DisposeTransactionAsync\n`** (5 transaction markers stripped, expanded in PR #5451).

Parallel-safety changes: `BaselinesManager.LogQuery` serializes the get-or-create of the per-test `StringBuilder` and the append under a `Lock` (concurrent queries in one test previously could each create a builder and lose a capture). `BaselinesManager.Dump` now returns early when `TestContext.CurrentContext.Result.FailCount > 0` so a failed test never leaves a partial baseline file. `BaselinesWriter` replaced the last-writer-wins static `_context` with a local, and wraps `Directory.CreateDirectory`, the `_baselines` overwrite-detection map and the file writes in one `Lock _sync` (direct and remote variants of one provider share a lane, so their two writes to the same path stay ordered). `NormalizeFileName` additionally escapes the pipe character and every control character as `0xNNNN`. `WriteMetrics` returns early only when no baselines were captured, and the metrics file is now `<Platform>.Metrics.txt` without a provider prefix (the report is process-wide).

Direct-vs-remote comparison now runs on **every** run (this delta). `BaselinesManager.Dump` no longer requires `TestConfiguration.BaselinesPath`: it always hands the captured SQL to `BaselinesWriter.Write(string? baselinesPath, ...)` (now `public`), and files are written only when the path is set. `BaselinesWriter` replaced its `_baselines` overwrite-detection map with a `BaselineComparer` (`Tests/Base/BaselineComparer.cs`) that pairs the direct and remote side of each case by relative path (`<context+suffix>/<class path>/<name>.sql`, case-insensitive) and keeps only a SHA-256 hash per side, so a whole run fits in memory. `Compare` returns `null` for the first side, then `BaselineComparison.Matched` / `Mismatched`, and throws `InvalidOperationException("Baseline already in use ...")` if the same side of one case is recorded twice. `BaselinesWriter.Record(...)` writes the first side to the `.sql` file, a mismatching second side to `.sql.other`, and `Write` throws `InvalidOperationException("Baselines for remote context doesn't match direct access baselines...")` on `Mismatched` (with the offending SQL inlined when no baselines path is set). `Normalize` additionally strips `CommitTransaction\n` and `CommitTransactionAsync\n`. `WriteMetrics` now gates on a `_filesWritten` flag instead of `_baselines.Count`.

Gating a known direct-vs-remote difference: `ActiveIssue(BaselinesMismatch = true)` (see Provider selection). When `ActiveIssueAttribute.GovernsBaselinesMismatch(test)` is true, `Write` stores the comparison in `_gatedComparisons[test.Id]` (read once by `TakeGatedComparison` from the `ActiveIssueCommand`), writes no `.other` file, and writes the file from the **direct** side whichever side ran first (`WritesBaseline(gated, isRemote, comparison)`), so the file does not depend on run order.

`NoBaselinesAttribute(string reason)` (`Tests/Base/Attributes/NoBaselinesAttribute.cs`, method or class, `AllowMultiple`) -- declares that a whole test cannot produce a stable baseline (generated GUID, current time, sequence value, multi-threaded queries, SQL volume is the subject). The SQL is then neither captured nor compared. Optional `Configurations` / `Configuration` limit it to named providers (matched against the direct and the remote context). `AppliesTo(ITest)` checks the method and its fixture and is called from `TestBase.OnBeforeTest`. Narrower tools: a `DisableBaseline` scope (`ScopedSettings`, for setup/cleanup SQL, now nest-safe: it stores `_oldState || disable` so an inner scope cannot re-enable capture) and `ActiveIssue(BaselinesMismatch = true)`. `ConfigurationNames` (internal static, `Tests/Base/Attributes/ConfigurationNames.cs`) is the shared comma-list `Split` / `Join` / `Matches` helper behind the `Configuration(s)` properties of both attributes (empty list matches everything).

### Remote transports (`Tests/Base/Remote/`)

Four transport containers spin up in-process hosts. All four now extend `ServerContainerBase<TService>` which uses dynamic port allocation via `GetFreePort()` (probes `TcpListener(IPAddress.Loopback, 0)`, releases the ephemeral port, reuses the number) rather than fixed ports. A TOCTTOU race (another process claims the probed port between probe and actual bind) is handled by `StartHostWithRetry` with up to `MaxStartAttempts = 3` attempts. Thread slots use raw `Environment.CurrentManagedThreadId` as a key (0 = shared slot when `KeepSamePortBetweenThreads = true`). `Lock _syncRoot` (the .NET 9 `System.Threading.Lock` type). `KeepSamePortBetweenThreads` is now backed by an `AsyncLocal<bool?>` (default true) so a test turning it off cannot move a concurrent remote test on another lane onto a per-thread host. `CreateContext` first calls `AssertClassifiedAsRemote()`, which throws `InvalidOperationException` unless the current test is globally exclusive, has a remote parameter value, or carries `[UsesRemoteContext]` -- the "latest caller wins" `_connectionFactory` (and `TestLinqService.MappingSchema`) is only safe because the secondary mutex admits one remote test at a time.

- `GrpcServerContainer` -- non-netfx; wraps `TestGrpcLinqService`; HTTPS via a runtime-generated self-signed certificate (`CreateServerCertificate`, PKCS#12 round-tripped so Kestrel's TLS stack can use the private key) rather than the ASP.NET Core dev cert -- MTP runs tests as a bare executable, so `dotnet test`'s automatic dev-cert provisioning isn't available; the gRPC client accepts any server cert via `DangerousAcceptAnyServerCertificateValidator`. The service is registered as `services.AddSingleton(GrpcLinqService)` (instance, not factory).
- `HttpServerContainer` -- non-netfx; wraps `TestLinqService`; HTTP with `UsePathBase("/remote/linq2db")`.
- `SignalRServerContainer` -- both TFMs (netfx uses `WebHost.CreateDefaultBuilder`; non-netfx uses `Host.CreateDefaultBuilder`); hub path `/remote/linq2db`.
- `WcfServerContainer` -- netfx only; `net.tcp` binding; `MaxReceivedMessageSize` = 10MB.

Previously documented fixed ports (22655, 22656, 22654) are **no longer correct** -- port is probed dynamically by the OS.

All four containers now build their service URL from `RemoteHost.Loopback` (`Tests.Model.Remote`) instead of the literal `localhost` (Http `http://`, SignalR `http://`, gRPC `https://`, WCF `net.tcp://`), so the client and server agree on one loopback address. `SignalRServerContainer.CreateClientContext` no longer builds and starts a `HubConnection` itself: it passes the hub URL (`GetServiceUrl(port) + HUB_PATH`) to the `TestSignalRDataContext` constructor, which owns the connection.

Delta 2026-12-06: `HttpServerContainer`, `SignalRServerContainer` and `GrpcServerContainer` clear logging providers on their in-process hosts (`ConfigureLogging(logging => logging.ClearProviders())`) to silence host console noise. `GrpcServerContainer` also hooks Kestrel `ConfigureEndpointDefaults` to call `GrpcServerConnections.OnAccepted`, and a new public static `GrpcServerConnections` (`Accepted`, `ClosedSince(int accepted)`) counts TCP connections accepted and closed by every gRPC test host in the process, so tests can assert how many connections a client opens and when it closes them.

### Test progress reporting (`TestProgressReporter`, `TestProgressState`, `TestProgressTracker`)

`TestProgressReporterAttribute` -- assembly-level NUnit `ITestAction`. Delegates `BeforeTest`/`AfterTest` to the static `TestProgressTracker`. Applied as `[assembly: TestProgressReporter]` in `Tests/Tests.Playground/AssemblyInfo.TestProgress.cs`.

`TestProgressTracker` -- writes a JSON heartbeat file (`test-progress.<tfm>.<pid>.json`) under `.build/.agents/` (or a user-specified path). Opt-in via the `--test-progress` command-line option (`TestCommandLine.TestProgress`; formerly documented as an env var -- it is now read through `TestCommandLine`, consistent with the `--provider` option). Throttled to ~1 write/second (`WriteThrottleMs = 1000`). File write is atomic via `File.Replace(tmp, target, null)`. JSON fields: `tfm`, `pid`, **`sessionId`**, `startedUtc`, `updatedUtc`, `done`, `total`, `totalIsUpperBound`, `completed`, `started`, `passed`, `failed`, `skipped`, **`inconclusive`**, `currentTest`, `elapsedSec`, `testsPerSec`, `etaSec`, `recentFailures` (up to 20 entries). The `_current` field retains the most-recently-started test between writes (not cleared on AfterTest) to keep the snapshot useful during throttle gaps.

Delta 2026-12-06: the compile-time TFM moniker in `TestProgressTracker` (`Tfm` const) is now `net462` / `net10.0` / `net11.0` (net8.0 and net9.0 branches removed), matching `TestUtils.GetConfigName()`.

The accounting moved into `TestProgressState` (no file IO, no statics, directly testable, takes a `publish(force)` callback invoked under its lock): counters, bounded `MaxRecentFailures = 20` list with messages trimmed to 500 chars, and a **deferred-commit protocol**. Result-rewriting wrappers (`ThrowsWhenAttribute`, `ActiveIssueAttribute`) call `BeginDeferred` before the inner command and `CommitDeferred(fullName, final status, message)` after, because NUnit nests the reporter action inside them and it would otherwise sample the pre-rewrite outcome. While a deferral is open `CompleteTest` only samples. Deferrals nest (outermost books), and the protocol self-corrects if ordering flips (no deferral in flight -> books immediately, commit is a no-op). `MarkDone` books any unit left pending. `_booked` makes `[Repeat]`/`[Retry]` iterations of one case count once (re-booking moves it between buckets via `Unbook`). `Inconclusive` is tracked separately because it is where a still-failing `[ActiveIssue]` lands and the platform summary folds it into skipped. Reaching `completed >= total` no longer marks the run done (the old fallback was removed): fixture and assembly teardowns still run after the last test, so only `MarkDone` (root-suite teardown) ends the run.

Run total: `TestProgressTracker.OnBefore` now sets the total only for the root suite (`test.Parent == null`), taking the exact filtered count from `TestRunCounter.TryCount(TestExecutionContext.CurrentContext.Dispatcher, test)` and falling back to the discovered `test.TestCaseCount` with `isUpperBound: true`. `TestProgressState.SetTotal(count, isUpperBound = false)` now assigns (it used to raise to the largest suite count), and `TotalIsUpperBound` is exposed. The heartbeat gains a `totalIsUpperBound` JSON field and withholds `etaSec` when the total is only an upper bound (under `--filter` the discovered count over-counts).

`TestRunCounter` (`Tests/Base/TestRunCounter.cs`, public static): NUnit builds the run work-item tree from the already-filtered selection before the root suite starts, so the counter walks it. `TryResolveRootWorkItem` finds the root `WorkItem` by reflecting over the dispatcher instance fields (`FindWorkItemFields`, base types included) and accepts a field value only when `item.Test` is the root test (the parallel dispatcher swaps its top-level item while running isolated work). `CountActionTests` counts leaves whose `WillRun` holds (`RunState.Runnable`, or `Explicit` with `Filter.IsExplicitMatch`), recursing through `CompositeWorkItem.Children`. Every failure path returns null (never throws) so progress reporting cannot break a run.

### Interceptors (`Tests/Base/Interceptors/`)

Test-only `IInterceptor` implementations: `SaveQueriesInterceptor`, `CountingConnectionInterceptor`, `CountingContextInterceptor`, `SaveCommandInterceptor`, `SaveAndSkipCommandInterceptor`, `SaveWrappedCommandInterceptor`, `SequentialAccessCommandInterceptor`, `BindByNameOracleCommandInterceptor`, `CustomizationSupportInterceptor`. `SaveAndSkipCommandInterceptor` is a sealed `SaveCommandInterceptor` subclass whose `ExecuteNonQuery` returns `Option<int>.Some(1)` so the command is captured but never run. `SaveCommandInterceptor` (a non-sealed `public class`) records `Parameters` and `Command` in `CommandInitialized`.

### TestProviders (`Tests/Base/TestProviders/`)

- `TestNoopProvider` -- in-memory `DynamicDataProviderBase` that executes no SQL.
- `SQLiteMiniprofilerProvider` -- extends `SQLiteDataProvider`; wraps connections with `ProfiledDbConnection`.
- `UnwrapProfilerInterceptor` -- unwraps `ProfiledDb*` types.

### Compile-time provider stubs (`X86Stubs/`)

Compile-symbol-gated stub types so an x86 test build compiles without an x64-only vendor driver reference (the tests themselves never run against the stubbed provider in an x86 run). `DB2Stubs.cs` (`#if DB2STUBS`) stubs IBM DB2 types. The former `HanaStubs.cs` (`#if HANASTUBS`, stub `Sap.Data.Hana.HanaDecimal`) was **deleted** in this delta: SAP HANA's managed client for net8.0+ now comes from NuGet (`Sap.Data.Hana.Net.v8.0` for net8/net9, `Sap.Data.Hana.Net.v10.0` for net10+) as `PackageReference`s in `Tests/Linq/Tests.csproj` and `Tests/Tests.Playground/Tests.Playground.csproj`, replacing the `Redist\SapHana\v8.0` `Reference` and its `X86STUBS` skip. Only net462 keeps the `Redist\SapHana\v4.5` `Sap.Data.Hana.v4.5` reference plus the `libadonetHDB.dll` / `libadonetHDB32.dll` natives (copied to output only for net462, because the SAP client checks that the native has its own version and no package carries the netfx client, so net462 keeps the matching 2.23.27 natives).

### Test utilities

`TestUtils` -- `GetNext()` (atomic counter), `GetSchemaName`/`GetServerName`/`GetDatabaseName` (provider-specific SQL functions -- **DuckDB maps to `current_schema()` and `current_database()`**), `GetValidCollationName` (provider-specific collation name constants -- **DuckDB returns `"NOCASE"`**), `CreateLocalTable<T>`, `Clean(string?)`, `GetConfigName`. Firebird pool eviction changed: the table-scope `Dispose`/`DisposeAsync` and `ClearDataContext` now call `ClearFirebirdPool(dataContext, connection)`, which evicts only **this** database's pool (`FirebirdTools.ClearPool(DbConnection)` when a live `DataConnection` connection is available, else `ClearPool(connectionString)` for the remote path) instead of process-wide `ClearAllPools()`, which broke concurrently running Firebird versions. New public `DiscardFirebirdConnection(IDataContext)` (Firebird only, no-op elsewhere) just calls `ClearDataContext`, so a connection left broken by a cancelled operation is closed and its pool evicted before the next test gets it (#6012).

`QueryUtils` -- test-side query helpers (`ClearCache<T>`, `CollectParameters`, ...). New `GetCompiledQueryInfo<T>(IQueryable<T>)` reflects the non-public `Info` field (walking base types) and returns the built query memoised on the query, so a test can assert that two compiled-query invocations (or two executions of one `IQueryable`) reused one build by instance identity. Throws `InvalidOperationException` when no `Info` field exists or it is null. `Tests/Base/QueryUtils.cs`.

`ScopedSettings` -- collection of `IDisposable` scope guards: `RestoreBaseTables`, `CultureRegion`, `InvariantCultureRegion`, `OptimizeForSequentialAccess`, `ThreadHopsScope`, `DisableBaseline`, `DeletePerson`, `SerializeAssemblyQualifiedName`, `DisableLogging`.

`TestData` -- static constants for test values: `DateTimeOffset`, `DateTime`, `DateOnly`, `TimeSpan`, six `Guid` constants. `Binary(int)` and `SequentialGuid(int)`.

`TestComparers` (`Tests/Base/TestComparers.cs`, public static) -- default comparers for assertions that receive none. `GetDefault<T>()` / `GetDefault(Type)` cache one `IEqualityComparer<T>` per type: `EqualityComparer<T>.Default` for a scalar (`string`, `decimal`, `Guid`, or any type whose `TypeAccessor` exposes no public members, because their public members such as `Length`, `Scale`, `Version` do not express value), `DecimalByValue` for `decimal` (scale-insensitive, with the netfx `GetHashCode` workaround that used to live in `TestBase.Asserts.cs` as `DecimalComparer`), an ordered element-wise `SequenceComparer<,>` for any `IEnumerable<T>` other than `string` (element comparer resolved on use so self-referential sequences do not read a null mid-initialisation), a `NullableComparer<T>` for `Nullable<scalar>`, and `ComparerBuilder.GetEqualityComparer` member comparison otherwise. Consumers: `TestBase.AssertQuery.cs` (set-operation remap and `AreEqual` default, previously `ComparerBuilder` directly), `TestBase.Asserts.cs` (`AreEqualWithComparer`, and `DecimalComparerInstance` now `= TestComparers.DecimalByValue`).

`TestExtensions` (`Tests/Base/TestExtensions.cs`) -- besides `OmitUnsupportedCompareNulls`, two `IDataContext` helpers that pick expectations from the same gates the library uses: `UsesCombinedCommands(db)` (`LinqOptions.UseCombinedCommands` and `SqlProviderFlags.IsMultiStatementBatchSupported` and `IsMultipleResultSetsSupported`, deliberately not requiring a `DataConnection` because a `DataContext` owns one) and `UsesCombinedEagerLoading(db)` (the former plus `db is DataConnection or DataContext` and no pending `QueryHints` / `NextQueryHints`, mirroring `QueryRunner.TryGetCombinedEagerEnumerable`). The eager helper over-reports for a `DataConnection` subclass overriding `ProcessQuery` (the probe is internal with no `InternalsVisibleTo`).

`TestUtils.TryFindRepoRoot()` (public) -- nearest ancestor of `AppContext.BaseDirectory` holding `linq2db.slnx`, or null. `TestProgressTracker.FindRepoRoot` now delegates to it (`?? AppContext.BaseDirectory`). `TestProgressTracker` also records `CLAUDE_CODE_SESSION_ID` once at init and emits it as the heartbeat's `sessionId` field, so a per-session observer can tell its own runs from other sessions'.

### FPU-exception JIT regression gate (`Tests/Tests.FpuJit/`)

Console exe (not an NUnit project) guarding #6042 / #6051: hosts that unmask x87/SSE floating-point exceptions (C++Builder, Delphi) make the x86 .NET Framework JIT fault while compiling methods that use NaN/Infinity constants. `Tests/Tests.FpuJit/Tests.FpuJit.csproj` targets `net462` only with `PlatformTarget` x86, `OutputType` Exe, assembly `linq2db.Tests.FpuJit`, not packable, and project-references every shipped library with a .NET Framework target except the LINQPad driver (net472): LinqToDB, Compat, EntityFrameworkCore (EF3 project), Extensions, FSharp, Identity, Remote.Grpc, Remote.HttpClient.Client, Remote.SignalR.Client/Server, Remote.Wcf, Scaffold, Tools. It removes `..\BannedSymbols.txt` from `AdditionalFiles` (exits via stdout and exit code). The reference list must stay in sync with `Program.ExpectedAssemblies`.

`Program.cs` is a parent/child harness. `Main` refuses a 64-bit process (`ExitEnvironment`), sets `SetErrorMode` so a child killed by a JIT fault raises no WER dialog, and dispatches `--child <results> [--resume-at/--resume-after <id>]` to `RunChild`, else `RunParent`. The child unmasks the FPU (`_control87` from msvcrt, `__control87_2` from ucrtbase for the separate x87/SSE words, mask `_EM_INVALID | _EM_ZERODIVIDE | _EM_OVERFLOW`), then enumerates the expected assemblies and JIT-prepares every method, generic ones once with constraint-satisfying type arguments (`TypeArgumentCandidates`, `Substitute`, `CollectInstantiations`), running type initializers first (`RunTypeInitializers`), appending `PREP`/result lines to `fpujit-run/results.txt`. Positive controls (`Canary`, `GenericCanary<T>`, `GenericCanaryType<T>.Canary`) must fault or the sweep proves nothing. A compile that resets the control word (`IsSseUnmasked` check, `_nativeReset` flag) emits `RESTART`: the parent respawns the child resuming at/after that method (at most `MaxRestarts = 100`, `ChildTimeoutMs` 10 minutes) and a method that resets again in a fresh process is recorded `UNVERIFIED`. A child that dies mid-prepare is recorded `CRASH` against the method named in the last `PREP` line. Allow-lists `AllowedDependencySkips` and `AllowedUnverified` (both currently empty) accept skipped or unverifiable methods with a reason. Exit codes: 0 ok, 1 JIT faults, 2 environment, 3 harness, 4 restart. Not covered: the LINQPad driver, value-type instantiations other than the one tried, generic definitions no substitute closes (reported), and expression trees compiled at run time.

### Test run settings and root scripts (`.runsettings`, `Test.cmd`, `UpdateBaselines.cmd`)

Newly assigned to the area (coverage-fill 2026-12-06), previously not indexed.

- `.runsettings` -- NUnit-only run settings (tab-indented XML): `AssemblySelectLimit` = 1000000 (lifts the NUnit cap on assemblies selected per run), `ShadowCopyFiles` = false (tests resolve `DataProviders.json` and baselines relative to the real assembly directory, see Configuration loading), `ThrowOnEachFailureUnderDebugger` = true (a debugger breaks on the first failed assertion instead of at test end). Passed as `--settings .runsettings` by the AGENTS.md `dotnet test` recipe and by `Test.cmd`.
- `Test.cmd` -- Windows-only whole-repo test driver. Positional args `CONFIG` (default `Debug`), `NETFX`, `NET100`, `NET110` (each default `1`, `0` skips that TFM) and `EXTRA` (forwarded to every test exe, no default). It runs `dotnet build linq2db.slnx -c %CONFIG% -v m`, then executes the test projects **directly as executables** because the suite runs on Microsoft.Testing.Platform: `.build\bin\Tests\%CONFIG%\{net462,net10.0,net11.0}\linq2db.Tests.exe`, then the EF Core projects (`Tests.EntityFrameworkCore.EF3` net462, `.EF10` net10.0, `.EF11` net11.0, each `linq2db.EntityFrameworkCore.Tests.exe`). Every call carries `--settings .runsettings --report-trx --report-trx-filename <tfm>[.efcore].trx --results-directory TestResults`. The TFM matrix mirrors `Build/TargetFrameworks.props` (net462, net10.0, net11.0), so a new TFM needs a line here. It passes neither `--provider` nor `--test-progress` (see Command-line integration), so those go through `EXTRA`.
- `UpdateBaselines.cmd` -- **despite the name, it regenerates API-compat suppression baselines, not SQL baselines.** It deletes every `Source\CompatibilitySuppressions.xml` (`DEL /S`) and runs `dotnet pack /p:ApiCompatGenerateSuppressionFile=true`, which rewrites them. SQL baseline files are produced by `BaselinesWriter` during test runs (see Baseline management). The AGENTS.md rule that `CompatibilitySuppressions.xml` is never hand-edited is what this script serves, and the `/api-baselines` skill is the supported entry point.

### Single-file publish smoke test (`Tests/Tests.SingleFile/`)

A standalone console project, not an NUnit fixture. It guards linq2db discussion #5488: under `PublishSingleFile` plus self-contained, `Assembly.Location` is an empty string, so the old SQLite provider-detection heuristic (probing `File.Exists(Path.GetDirectoryName(Assembly.Location) + "/XYZ.dll")`) fell back to the CWD or chose an adapter whose ADO.NET assembly was not referenced.

- `Tests/Tests.SingleFile/Program.cs` -- top-level statements. Builds `new DataOptions().UseSQLite("Data Source=:memory:", SQLiteProvider.AutoDetect)`, opens a `DataConnection`, creates table `t(id INT, name TEXT)`, inserts two rows and reads them back through `db.FromSql<Row>("SELECT ...")` into a file-local `sealed record Row(int Id, string Name)`. Exit codes: `0` (prints `ok`), `1` for wrong rows, `2` for any exception (assembly-load failures surface here). The project references **only** `Microsoft.Data.Sqlite` (no `System.Data.SQLite`), so correct detection must choose `SQLiteProvider.Microsoft`.
- `Tests/Tests.SingleFile/Tests.SingleFile.csproj` -- `OutputType` Exe, `AssemblyName` `linq2db.Tests.SingleFile`, `TargetFramework` = `$(LatestTargetFramework)` with `TargetFrameworks` blanked to override the multi-TFM default from `Tests/Directory.Build.props` (single-file is unsupported on net462). `IsPackable` false, docs and reference assembly off. Single-file publish is deliberately **not** enabled in the csproj: a solution build must not trigger it, and the CI step opts in with `dotnet publish -p:PublishSingleFile=true` (per the csproj comment). References `Source/LinqToDB/LinqToDB.csproj` plus the `Microsoft.Data.Sqlite` package, and removes `..\BannedSymbols.txt` from `AdditionalFiles` so the `System.Console` ban (RS0030) does not apply to this stdout and exit-code binary (it has no `Tests.Base` or `BaselinesManager` dependency).

### Windows SQL Server docker images (`docker/mssql/`)

Build and publish tooling for the `linq2db/linq2db:win-mssql-<year>` Windows-container images (2005 to 2022) used for the legacy SQL Server test matrix. Linux SQL Server containers are not built here (see `Data/Setup Scripts/`). The vendored `docker/**/*.dll` GAC patch binaries are intentionally outside the index.

- `docker/mssql/build.ps1` -- orchestrator. Creates a temporary local user and an SMB share `Installs` over `c:\docker-images\Sources` (full access to Everyone), derives the host DHCP address, then calls `Build-MSSQL-Windows` once per version: `docker build -f <Dockerfile> --memory 4g --tag linq2db/linq2db:win-mssql-<ver>` with build-args `VERSION` (year), `VERSION2` (setup folder number), `SHARE_PATH`/`SHARE_USER`/`SHARE_PASS`, `GAC` and `FROM`, context `.\context`. Installers are never COPY-ed into an image layer: each Dockerfile mounts the share with `net use` (drive letter x:), installs from it, and deletes `Setup Bootstrap`, `c:\Windows\Installer` and `SoftwareDistribution\Download` in the same `RUN` to keep the layer small. Matrix: 2005 (`90`) and 2008 (`100`) use their own Dockerfiles on `dotnet/framework/runtime:3.5-windowsservercore-ltsc2022`. 2012 (`110`), 2016 (`130`), 2017 (`140`), 2019 (`150`) and 2022 (`160`) use `win-mssql` on `windows/servercore:ltsc2022-amd64`. 2014 (`120`) uses `win-mssql` on the .NET 3.5 runtime base. `GAC` target is `C:\Windows\assembly\GAC_MSIL\` for 2012 to 2016 and `C:\Windows\Microsoft.Net\assembly\GAC_MSIL\` for 2017 and later. The share and user are removed at the end.
- `docker/mssql/win-mssql` (shared Dockerfile, 2012 to 2022) -- copies the pre-staged `mssql-<ver>\gac\` into `%GAC%` (workaround for microsoft/mssql-docker#540: setup.exe needs GAC assemblies missing on servercore), then runs `setup.exe /Action=Install /UpdateSource=<share>\mssql-<ver>\cu /q /FEATURES=SqlEngine,FullText /INSTANCENAME=MSSQLSERVER /SECURITYMODE=SQL /SQLSVCACCOUNT="NT AUTHORITY\System" /SQLSYSADMINACCOUNTS="BUILTIN\Administrators" /TCPENABLED=1 /IACCEPTSQLSERVERLICENSETERMS` (the cumulative update is slipstreamed via `UpdateSource`). Copies `start.ps1`, sets `ACCEPT_EULA=_` and `MSSQL_SA_PASSWORD=_` defaults and runs `start.ps1` as `CMD`.
- `docker/mssql/win-mssql-2005` -- legacy 32-bit setup switches (`/qn AddLocal=SQL_FullText ... DISABLENETWORKPROTOCOLS=0 SECURITYMODE=SQL`), no update source (SP4 is inside the extracted media), cleans `Program Files (x86)\...\Setup Bootstrap`.
- `docker/mssql/win-mssql-2008` -- copies the media to `c:\tmp`, installs with `/PCUSOURCE=c:\tmp\pcu /CUSOURCE=c:\tmp\cu` (2008 uses PCU/CU slipstream switches rather than `UpdateSource`) and `/SKIPRULES=PerfMonCounterNotCorruptedCheck`, then removes `c:\tmp`.
- `docker/mssql/context/start.ps1` -- container entrypoint. Requires `ACCEPT_EULA` to be `Y` or `y` (exits 1 otherwise), starts `MSSQLSERVER` and `MSSQLFDLauncher`, and unless `MSSQL_SA_PASSWORD` is the sentinel `_` runs `ALTER LOGIN sa with password=...; ALTER LOGIN sa ENABLE;` through `sqlcmd` authenticated with the install-time bootstrap password. It then loops forever tailing `Get-EventLog -LogName Application -Source "MSSQL*"` every 2 s so `docker logs` shows server events (container liveness is this loop).
- `docker/mssql/push.ps1` -- `docker push linq2db/linq2db:win-mssql-<ver>` for 2005, 2008, 2012, 2014, 2016, 2017, 2019, 2022 (`Push-Version` wraps `Push-Image`, no login step).
- `docker/mssql/fix_permissions.cmd` -- `icacls sources /grant Everyone:F /T`, opening the installer output directory (`docker/mssql/sources`, written by the installers scripts below) so the SMB share is readable by the temporary user.
- `docker/mssql/tls11_enable.reg` and `tls11_disable.reg` -- mutually inverse SCHANNEL **client** toggles. Enable sets `TLS 1.1\Client Enabled=1` and `TLS 1.2` / `TLS 1.3` `Client Enabled=0`. Disable restores TLS 1.1 off, 1.2 and 1.3 on. Intended for a Windows host that must talk to 2005/2008 servers (TLS 1.0/1.1 only) and then be restored. Not referenced by any Dockerfile or script in this directory.

#### Installer staging (`docker/mssql/installers/`)

Run on the build host from the `installers` directory. Each `buildYYYY.cmd` wipes `..\sources\mssql-YYYY` and stages the extracted Express-with-Advanced-Services media plus the update there. `download.txt` lists the inputs expected under `installers\sqlYYYY\` (Microsoft download-centre pages for media, Update Catalog queries for updates).

| Version | Media | Update staged | Notes |
|---|---|---|---|
| 2005 | Express Advanced with SP4 (`kb2463332` x86 exe) | none (SP4 inside) | two-step extraction (`tmp`, then `tmp\hotfixexpressadv\files\sqlexpr_adv.exe` into `..\sources\mssql-2005`) |
| 2008 | `SQLEXPRADV_x64_ENU.exe` | SP4 (`KB2979596`) into `pcu`, CU (`kb4057114`) into `cu` | follows the Microsoft merged-drop procedure: robocopy `pcu\x64` and `cu\x64` over `x64` (excluding `Microsoft.SQL.Chainer.PackageData.dll`), copy CU `Setup.exe` and `Setup.rll` to the root |
| 2012 | `SQLEXPRADV_x64_ENU.exe` (SP4) | `kb4583465` into `cu\` | builds `gac\` from three `sql2008support` DLLs (ExceptionMessageBox, CustomControls, WizardFrameworkLite, `10.0.0.0__89845dcd8080cc91`) |
| 2014 | `SQLEXPRADV_x64_ENU.exe` (SP3) | `kb5029185` into `cu\` | same three-DLL `gac\` |
| 2016 | downloaded by `SQLServer2016-SSEI-Expr.exe /Action=Download /MediaType=Advanced` into `tmp` | `kb5029186` (SP3 GDR) into `cu\` | same three-DLL `gac\` |
| 2017 | `SQLServer2017-SSEI-Expr.exe` download, same flow | `KB5016884` (CU31) and `kb5029376` (GDR) into `cu\` | empty `gac\` |
| 2019 | `SQL2019-SSEI-Expr.exe` download, same flow | `KB5030333` (CU23) | empty `gac\` |
| 2022 | `SQL2022-SSEI-Expr.exe` download, same flow | `KB5031778` (CU10) | `gac\` filled by `xcopy sql2022-gac\` (vendored GAC assemblies) |

`build.ps1` reads `mssql-<ver>\gac\` and `\cu\` from the share, so these cmd files must run before it. `download.txt` pins CU/GDR levels from late 2023, and nothing validates that the pages still resolve.

## Key types

| Type | File | Role |
|---|---|---|
| `TestBase` | `Tests/Base/TestBase.cs` (+ partials) | Abstract base for every test fixture |
| `DataSourcesBaseAttribute` | `Tests/Base/Attributes/DataSourcesBaseAttribute.cs` | NUnit `IParameterDataSource` |
| `DataSourcesAttribute` | `Tests/Base/Attributes/DataSourcesAttribute.cs` | Excludes listed providers |
| `IncludeDataSourcesAttribute` | `Tests/Base/Attributes/IncludeDataSourcesAttribute.cs` | Restricts to listed providers |
| `InsertOrUpdateDataSourcesAttribute` | `Tests/Base/Attributes/InsertOrUpdateDataSourcesAttribute.cs` | Excludes ClickHouse/Ydb (no upsert support) |
| `ActiveIssueAttribute` | `Tests/Base/Attributes/ActiveIssueAttribute.cs` | Runs known-failing provider/test combos and asserts they still fail (Inconclusive) |
| `ThrowsCannotBeConvertedAttribute` | `Tests/Base/Attributes/ThrowsCannotBeConvertedAttribute.cs` | Asserts `LinqToDBException` "could not be converted to SQL." for given providers |
| `ThrowsRequiresCorrelatedSubqueryAttribute` | `Tests/Base/Attributes/ThrowsRequiresCorrelatedSubqueryAttribute.cs` | Asserts correlated-subquery error for Ydb (+ ClickHouse when `simple=false`) |
| `ThrowsWhenAttribute` | `Tests/Base/Attributes/ThrowsWhenAttribute.cs` | Wraps test command; asserts exception thrown when parameter matches expected value |
| `QueryCacheTestAttribute` | `Tests/Base/Attributes/QueryCacheTestAttribute.cs` | Exclusive-lane marker that lifts the query-cache cap for the test |
| `UsesRemoteContextAttribute` | `Tests/Base/Attributes/UsesRemoteContextAttribute.cs` | Declares a hidden remote-context use so the secondary mutex is taken |
| `SupportsDateTimeOffsetContextAttribute` | `Tests/Base/Attributes/FeatureSources/SupportsDateTimeOffsetContextAttribute.cs` | Excludes providers lacking an offset-carrying type |
| `CteContextSourceAttribute` | `Tests/Base/Attributes/FeatureSources/CteContextSourceAttribute.cs` | CTE-capable providers (incl. DuckDB) |
| `IdentityInsertMergeDataContextSourceAttribute` | `Tests/Base/Attributes/FeatureSources/IdentityInsertMergeDataContextSourceAttribute.cs` | Providers supporting identity-insert merge (incl. DuckDB) |
| `SupportsAnalyticFunctionsContextAttribute` | `Tests/Base/Attributes/FeatureSources/SupportsAnalyticFunctionsContextAttribute.cs` | Window/analytic function providers (incl. DuckDB) |
| `AllJoinsSourceAttribute` | `Tests/Base/Attributes/FeatureSources/AllJoinsSourceAttribute.cs` | All-joins-capable providers (incl. DuckDB) |
| `TestConfiguration` | `Tests/Base/TestConfiguration.cs` | Loads `DataProviders.json` + `UserDataProviders.json`; applies `--provider` override; `MaxParallelLanes`, `GetCreateDatabaseProviders` |
| `TestEnvironment` | `Tests/Base/TestEnvironment.cs` | `L2DB_*` environment switches |
| `TestCommandLine` | `Tests/Base/TestCommandLine.cs` | Parses `--provider` / `--test-progress` from raw process args |
| `TestRunCommandLineProvider` / `TestRunBuilderHook` | `Tests/Base/TestRunCommandLineProvider.cs` | Declares linq2db's MTP command-line options; registers the provider |
| `ProviderNameHelpers` | `Tests/Base/ProviderNameHelpers.cs` | `string` extensions: `IsAnyOf`, `IsRemote`, `StripRemote`, `SupportsRowcount`, `IsUseParameters`, `IsUsePositionalParameters`, `SplitAll` |
| `TestProvName` | `Tests/Base/TestProvName.cs` | Comma-list constants for every provider group |
| `CustomTestContext` | `Tests/Base/CustomTestContext.cs` | Per-test SQL trace + baseline accumulator; remote-server resolution; readiness latch |
| `DatabaseLaneStrategy` | `Tests/Base/DatabaseLaneStrategy.cs` | linq2db `IResourceLaneStrategy`: lane = provider database |
| `ResourceLaneDispatcher` | `Tests/Base/Parallelization/ResourceLaneDispatcher.cs` | Custom NUnit `IWorkItemDispatcher` with per-resource serial lanes, exclusive lane, ungated lane |
| `ResourceLaneDispatcherInstaller` | `Tests/Base/Parallelization/ResourceLaneDispatcherInstaller.cs` | Swaps the dispatcher in at assembly setup |
| `ResourceReadinessLatch` | `Tests/Base/Parallelization/ResourceReadinessLatch.cs` | Per-key one-shot readiness gate |
| `LaneAssignment` / `LaneDisposition` / `IResourceLaneStrategy` | `Tests/Base/Parallelization/` | Strategy contract and routing decision |
| `BaselinesManager` / `BaselinesWriter` | `Tests/Base/Baselines*.cs` | SQL-baseline capture and file write |
| `TestInMemoryDatabases` | `Tests/Base/TestInMemoryDatabases.cs` | Run-long keep-alive connections |
| `IServerContainer` | `Tests/Base/Remote/ServerContainer/IServerContainer.cs` | Contract for remote transport hosts |
| `ServerContainerBase<TService>` | `Tests/Base/Remote/ServerContainer/ServerContainerBase.cs` | Dynamic-port host lifecycle; probe-then-retry port allocation; remote-classification assert |
| `TestProgressReporterAttribute` | `Tests/Base/TestProgressReporter.cs` | Assembly NUnit action; delegates to `TestProgressTracker` |
| `TestProgressTracker` | `Tests/Base/TestProgressReporter.cs` | Throttled JSON heartbeat writer for long test runs |
| `TestProgressState` | `Tests/Base/TestProgressState.cs` | Counters, recent failures, deferred-commit protocol, exact-or-upper-bound total |
| `TestRunCounter` | `Tests/Base/TestRunCounter.cs` | Counts filtered leaf tests by reflecting the dispatcher root work item (heartbeat total) |
| `Program` (FPU JIT gate) | `Tests/Tests.FpuJit/Program.cs` | x86 console exe JIT-compiling all shipped netfx assemblies with FP exceptions unmasked |
| `QueryUtils` | `Tests/Base/QueryUtils.cs` | Query helpers incl. `GetCompiledQueryInfo` (memoised built-query identity) |
| `TestData` | `Tests/Base/TestData.cs` | Canonical test value constants |
| `TestUtils` | `Tests/Base/TestUtils.cs` | Schema/server/DB name query; collation names; temp table factory; per-database Firebird pool eviction |
| `ScopedSettings` | `Tests/Base/ScopedSettings.cs` | IDisposable scope guards |
| `NoBaselinesAttribute` | `Tests/Base/Attributes/NoBaselinesAttribute.cs` | Declares a test cannot produce a stable SQL baseline (SQL neither captured nor compared) |
| `ConfigurationNames` | `Tests/Base/Attributes/ConfigurationNames.cs` | Shared comma-list split/join/match for `ActiveIssue` and `NoBaselines` configuration properties |
| `BaselineComparer` / `BaselineComparison` | `Tests/Base/BaselineComparer.cs` | Hash-pairs the direct and remote baseline of a case, reports Matched / Mismatched |
| `TestComparers` | `Tests/Base/TestComparers.cs` | Default `IEqualityComparer<T>` for assertions (scalar, decimal-by-value, sequence, member comparison) |
| `TestExtensions` | `Tests/Base/TestExtensions.cs` | `OmitUnsupportedCompareNulls`, `UsesCombinedCommands`, `UsesCombinedEagerLoading` |
| `TestExtensions.UsesCombinedQueryBatch` | `Tests/Base/TestExtensions.cs` | Whether a `QueryBatch` with a collection runs as one command: `DataConnection`/`DataContext`, multi-statement batch and multiple result sets supported, and `UseCombinedCommands` or provider support not connection-string dependent |

## Files (Tier 1 / Tier 2)

**Tier 1 (read in full):** `TestBase.cs`, all primary `Attributes/*.cs` (DataSources, IncludeDataSources, ActiveIssue, ThrowsWhen, SkipCI, CreateDatabaseSources, FeatureSources/AllJoinsSource, FeatureSources/MergeDataContextSource, FeatureSources/RecursiveCteContextSource), `TestConfiguration.cs`, `TestProvName.cs`, `Tests/Linq/Tests.csproj`, plus (added this delta) `DatabaseLaneStrategy.cs` and `Parallelization/ResourceLaneDispatcher.cs`.

**Tier 2 (sampled / filled):** see Coverage block. New this delta: `Attributes/QueryCacheTestAttribute.cs`, `Attributes/UsesRemoteContextAttribute.cs`, `Attributes/FeatureSources/SupportsDateTimeOffsetContextAttribute.cs`, `Interceptors/SaveAndSkipCommandInterceptor.cs`, `Parallelization/{DelegateParallelDiagnostics,IParallelDiagnostics,IResourceLaneStrategy,LaneAssignment,LaneDisposition,NullParallelDiagnostics,ResourceLaneDispatcherInstaller,ResourceReadinessLatch}.cs`, `TestEnvironment.cs`, `TestInMemoryDatabases.cs`, `TestProgressState.cs`. New this delta: `TestRunCounter.cs`, `Tests/Tests.FpuJit/Program.cs`, `Tests/Tests.FpuJit/Tests.FpuJit.csproj` (the FpuJit pair is new to the area path patterns). `Tests/Linq/Tests.csproj` additionally wires the `Extensions/ClickHouseTests.tt` T4 pair and links `Source/LinqToDB.CLI/.../QueryValueFormatter.cs` (non-net462).

**New to the area / changed this delta:** `Data/Create Scripts/SqlServer.sql`, `Data/Setup Scripts/{readme.md,sqlserver2019.cmd,sqlserver2025.cmd,sqlserver2025-win.cmd}`, `DataProviders.json`, `UserDataProviders.json.template` (the `Data/**` create/setup scripts and the two provider-config files are newly assigned to the area path patterns), plus new `Tests/Base/{Attributes/ConfigurationNames.cs,Attributes/NoBaselinesAttribute.cs,BaselineComparer.cs,TestComparers.cs}`. `Tests/Base/X86Stubs/HanaStubs.cs` was deleted. `Tests/Linq/Tests.csproj` (Tier 1) now project-references `Source/LinqToDB.Identity` and swaps the SAP HANA `Redist` reference for the `Sap.Data.Hana.Net.v8.0` / `v10.0` PackageReferences (net462 keeps `Sap.Data.Hana.v4.5` + natives). `Tests/Base/Tests.Base.csproj` pins two more vulnerable transitive packages (`Microsoft.AspNetCore.Http.Connections`, `Microsoft.AspNetCore.WebUtilities`) beside `Kestrel.Core`. `Tests/Tests.Playground/Tests.Playground.csproj` mirrors the HANA package change.

**Newly mapped, indexed by coverage-fill (2026-12-06):** `.runsettings`, `Test.cmd`, `UpdateBaselines.cmd`, `Tests/Tests.SingleFile/{Program.cs,Tests.SingleFile.csproj}`, `docker/mssql/{build.ps1,push.ps1,fix_permissions.cmd,tls11_enable.reg,tls11_disable.reg,win-mssql,win-mssql-2005,win-mssql-2008}`, `docker/mssql/context/start.ps1`, `docker/mssql/installers/{build2005,build2008,build2012,build2014,build2016,build2017,build2019,build2022}.cmd` and `docker/mssql/installers/download.txt` (23 files, described under the three new subsystems above). `docker/**/*.dll` are vendored and excluded.

## Inbound / outbound dependencies

**Inbound:**
- `TESTS-LINQ`, `TESTS-EFCORE`, `TESTS-FSHARP`, `TESTS-T4`, `TESTS-VB`, `TESTS-BENCHMARKS`, `TESTS-MODEL` -- all share the attribute family and `TestConfiguration`.

**Outbound:**
- **CORE** -- `DataConnection`, `DataOptions`, `Configuration`, `QueryCache.Default` (`QueryCacheTestAttribute`), `SqlProviderFlags.IsAffectedRowsCountSupported` (`SupportsRowcount`).
- **All PROV-*** -- `TestConfiguration.Providers` enumerates every provider name; **PR #5451 adds `ProviderName.DuckDB`**; `FirebirdTools.ClearPool` (PROV-FIREBIRD).
- **REMOTE-CLIENT** -- `IServerContainer` implementations wrap `LinqService`.
- **TESTS-MODEL** -- `TestBase` lazy-loads model entities.
- **NUnit (internal execution APIs: `IWorkItemDispatcher`, `WorkItem`, `TestExecutionContext`), Shouldly, StackExchange.MiniProfiler, Microsoft.Testing.Platform** (`TestRunCommandLineProvider` command-line option provider).
- **LinqToDB.Identity (Source project)** -- `Tests/Linq/Tests.csproj` and `Tests/Tests.FpuJit` now project-reference `Source/LinqToDB.Identity`, and `Program.ExpectedAssemblies` lists `linq2db.Identity`. `TestComparers` additionally depends on `LinqToDB.Tools.Comparers.ComparerBuilder` and `LinqToDB.Reflection.TypeAccessor` (CORE).
- **CORE / PROV-SQLITE (via `Tests/Tests.SingleFile`)** -- project-references `Source/LinqToDB/LinqToDB.csproj` and exercises `SQLiteProvider.AutoDetect` against `Microsoft.Data.Sqlite` only.
- **BUILD** -- `Test.cmd` consumes `linq2db.slnx` and the `.build\bin\...` output layout driven by `Build/TargetFrameworks.props`. `UpdateBaselines.cmd` drives `ApiCompatGenerateSuppressionFile` and rewrites `Source/CompatibilitySuppressions.xml`.

## Known issues / debt

- `CustomizationSupport.Interceptor` is a non-thread-safe mutable static field.
- `AssertState()` is off by default (now toggled by `L2DB_ASSERT_STATE=1` via `TestEnvironment.AssertState` rather than a hard-coded `false`) -- dead code in CI unless the switch is set.
- `BaselinesWriter` keeps static state (`BaselineComparer _comparer` entries, `_gatedComparisons`, `_filesWritten`) for the whole process with no per-run reset, all guarded by `Lock _sync`. The comparer holds one hash per baseline side, so memory is bounded per case but never released during a run.
- `BaselinesWriter.TakeGatedComparison` and `ActiveIssueAttribute.GovernsBaselinesMismatch` duplicate the governing-attribute selection logic (their own docs say to "keep the two in step"): a change to `SelectGoverning` / Throws* deference must be mirrored in both.
- `Tests.csproj` excludes the entire `WindowFunctionsTests.*` partial-class family via `<Compile Remove>`.
- `MergeNotMatchedBySourceDataContextSourceAttribute` second constructor parameter is `excludeLinqService` and passed as `!excludeLinqService` -- inverted convention.
- `WcfServerContainer.Host_Faulted` throws `NotImplementedException` unconditionally.
- `SkipCategoryAttribute` returns early without applying when `ProviderName != null` -- planned but unfinished.
- **DuckDB identity-reseed detaches the column default, drops/recreates the sequence, then reattaches the default** -- correct but structurally different from every other provider's pattern.
- **`WithWindowFunctions` and `WithApplyJoin` in `TestProvName` do NOT include `AllDuckDB`** -- DuckDB window-function and lateral-join tests may be silently excluded if they use those constants directly.
- `ServerContainerBase.GetFreePort()` has a TOCTTOU race (probe-then-bind): `StartHostWithRetry` retries up to 3 times but a persistent port-churn environment can still exceed that threshold.
- `TestConfiguration.ProviderOverride` (`--provider`) only warns (`TestContext.Out.WriteLine`) when a requested provider has no connection string in `UserDataProviders.json` -- it doesn't fail fast at startup, so a misspelled `--provider` value surfaces as a connection failure deep into the run instead of immediately.
- `ResourceLaneDispatcher` builds on NUnit internals (`NUnit.Framework.Internal.Execution`), so an NUnit upgrade can break it. Its own comment notes the lane-count cap bounds memory but the host default derives from CPU count, loosest on many-core / modest-memory agents.
- Remote (LinqService) tests are serialized globally by the secondary mutex and any remote context created from a test the classifier cannot see as remote now throws (`AssertClassifiedAsRemote`) -- missing `[UsesRemoteContext]` is a hard failure, not silent.
- `TestRunCounter` depends on NUnit private dispatcher fields found by reflection (and on `NUnit.Framework.Internal.Execution` types), so an NUnit upgrade silently degrades the progress total to the over-counting discovered count (`totalIsUpperBound: true`) rather than failing.
- `Tests.FpuJit` is a net462 x86-only Windows exe with empty allow-lists: any new netfx-shipped project must be added to both `Tests.FpuJit.csproj` and `Program.ExpectedAssemblies` or it escapes the gate.
- `ActiveIssueAttribute`'s class summary still says "Unlike `ActiveIssueAttribute`, which hides the test from discovery" (self-reference, stale wording from the older explicit-run implementation).
- `TestBase.Tables.cs` `ReferenceData` is a process-wide static snapshot of the default database taken once: tests that mutate the shared default tables after `CaptureReferenceData` do not change what `Person` / `Parent` / ... return, and a run that filters out the default provider's `CreateDatabase` falls back to a lazy load of whatever state the database is in.
- `TestExtensions.UsesCombinedEagerLoading` over-reports for a `DataConnection` subclass overriding `ProcessQuery` (documented in its source).
- `TestProgressTracker` reads the Claude-Code-specific `CLAUDE_CODE_SESSION_ID` environment variable for the heartbeat `sessionId` (agent-tooling coupling inside the shared test base).
- `UpdateBaselines.cmd` is misnamed: it regenerates API-compat suppression files, while "baselines" elsewhere in this area means SQL baseline files. Easy to run for the wrong purpose.
- `Test.cmd` hardcodes the TFM set (net462, net10.0, net11.0) and the `.build\bin\...` output layout, and forwards `--provider` / `--test-progress` only through the single `EXTRA` argument.
- `docker/mssql` scripts embed plaintext credentials (a temporary SMB user and the install-time SA bootstrap password used by `start.ps1` and the Dockerfiles). They are throwaway test-image values, but they are baked into image layers pushed to the public `linq2db/linq2db` repository.
- `docker/mssql/build.ps1` calls `Remove-LocalUser` / `Remove-SmbShare` before creating them, so a clean host errors on first run, and a failed build leaves the share and user behind because cleanup is not in a `finally`. `fix_permissions.cmd` targets `docker/mssql/sources` while `build.ps1` shares `c:\docker-images\Sources`: the two paths are linked only by convention (a manual copy or mount).
- `docker/mssql/tls11_enable.reg` / `tls11_disable.reg` and `installers/download.txt` are not referenced by any script, and `download.txt` pins 2023-era CU/GDR packages.

## See also

- [architecture/overview.md](../../architecture/overview.md)
- [areas/REMOTE-CLIENT/INDEX.md](../REMOTE-CLIENT/INDEX.md)
- [areas/TESTS-LINQ/INDEX.md](../TESTS-LINQ/INDEX.md)
- [areas/TESTS-MODEL/INDEX.md](../TESTS-MODEL/INDEX.md)

<details><summary>Coverage</summary>

- Tier 1: 16/16
- Tier 2: 106/106 (100%) -- this run (coverage-fill 2026-12-06) read 23 files newly mapped to the area path patterns and never indexed, as supporting reads outside the Tier-2 ratio (none matches the Tier-2 glob `**/*.cs` under `Tests/Base/`): `.runsettings`, `Test.cmd`, `UpdateBaselines.cmd`, `Tests/Tests.SingleFile/Program.cs`, `Tests/Tests.SingleFile/Tests.SingleFile.csproj`, and 18 under `docker/mssql/`. `docker/**/*.dll` excluded as vendored (Tier 3). Prior accounting: this delta (2026-12-06) +3 files new to the area: `Tests/Base/Attributes/PerformanceAttribute.cs`, `Data/TestData.LibRed.mdb`, `Data/TestData.LibRed.accdb` (prior count 103/103). Prior delta (2026-11-11) +11 files genuinely new to the area: `Data/Create Scripts/SqlServer.sql`, `Data/Setup Scripts/readme.md`, `Data/Setup Scripts/sqlserver2019.cmd`, `Data/Setup Scripts/sqlserver2025.cmd`, `Data/Setup Scripts/sqlserver2025-win.cmd`, `DataProviders.json`, `UserDataProviders.json.template`, `Tests/Base/Attributes/ConfigurationNames.cs`, `Tests/Base/Attributes/NoBaselinesAttribute.cs`, `Tests/Base/BaselineComparer.cs`, `Tests/Base/TestComparers.cs`; denominator and numerator both raised. `Tests/Base/X86Stubs/HanaStubs.cs` no longer exists on disk but stays in the prior 92 (the numerator/denominator are not lowered). Prior accounting (92/92): +3 new Tier-2 files (`Tests/Base/TestRunCounter.cs`, `Tests/Tests.FpuJit/Program.cs`, `Tests/Tests.FpuJit/Tests.FpuJit.csproj`), denominator and numerator both raised. Prior accounting (89/89) -- accounting from prior 74/74: +15 new Tier-2 files read this delta (`QueryCacheTestAttribute.cs`, `UsesRemoteContextAttribute.cs`, `SupportsDateTimeOffsetContextAttribute.cs`, `SaveAndSkipCommandInterceptor.cs`, 8 `Parallelization/*` support files, `TestEnvironment.cs`, `TestInMemoryDatabases.cs`, `TestProgressState.cs`). Tier 1 +2 (`DatabaseLaneStrategy.cs`, `ResourceLaneDispatcher.cs`).

**Read (prior delta run -- PR #5451 DuckDB additions):**
- `Tests/Base/Attributes/FeatureSources/AllJoinsSourceAttribute.cs` -- `AllDuckDB` added
- `Tests/Base/Attributes/FeatureSources/CteContextSourceAttribute.cs` -- `AllDuckDB` added
- `Tests/Base/Attributes/FeatureSources/IdentityInsertMergeDataContextSourceAttribute.cs` -- `AllDuckDB` added
- `Tests/Base/Attributes/FeatureSources/SupportsAnalyticFunctionsContextAttribute.cs` -- `AllDuckDB` added
- `Tests/Base/BaselinesWriter.cs` -- 5 transaction noise markers stripped
- `Tests/Base/TestBase.Identity.cs` -- DuckDB cases added
- `Tests/Base/TestBase.Utils.cs` -- `GetParameterToken` `'$'` for DuckDB; `IsCaseSensitiveComparison` includes `AllDuckDB`
- `Tests/Base/TestConfiguration.cs` -- `AllDuckDB` added to `Providers`
- `Tests/Base/TestProvName.cs` -- `AllDuckDB = ProviderName.DuckDB`
- `Tests/Base/TestUtils.cs` -- DuckDB `current_database`/`current_schema` helpers

**Read (prior delta run -- ThrowsCannotBeConverted):**
- `Tests/Base/Attributes/ThrowsCannotBeConvertedAttribute.cs` -- new sealed attribute deriving from `ThrowsForProviderAttribute`; hardcodes `LinqToDBException` + message fragment `"could not be converted to SQL."` covering both `SqlErrorExpression.CreateException` output formats
- `Tests/Base/TestUtils.cs` -- `GetValidCollationName` confirmed with `AllDuckDB => "NOCASE"` branch (not previously documented); `GetSchemaName` DuckDB branch confirmed; no other new methods
- `Tests/Tests.Playground/Tests.Playground.csproj` -- structural only; two `<Compile Include>` links (`TestsInitialization.cs`, `CreateData.cs`); no test-infra API changes

**Read (prior delta run -- ThrowsRequiresCorrelatedSubquery / remote transports / progress reporter):**
- `Tests/Base/Attributes/ThrowsRequiresCorrelatedSubqueryAttribute.cs` -- new sealed attribute; `bool simple` param; `simple=false` expects throw from Ydb + ClickHouse; `simple=true` expects throw from Ydb only; uses `ErrorHelper.Error_Correlated_Subqueries`; adds NUnit category "CorrelatedSubquery" via `ApplyToTest`
- `Tests/Base/Attributes/ThrowsWhenAttribute.cs` -- full implementation confirmed: two constructors (Type/string overloads for exception type), virtual `ExpectsException`/`ExpectsFirst` methods, inner `ThrowsWhenCommand : DelegatingTestCommand`; `ExpectsFirst` distinguishes non-LinqService vs LinqService-suffix variants
- `Tests/Base/Remote/HttpContext/HttpServerContainer.cs` -- extends `ServerContainerBase<ITestLinqService>`; dynamic port via base class; sets `RemoteClientTag = "HttpClient"`; `Startup` uses `UsePathBase("/remote/linq2db")` + `MapControllers()`
- `Tests/Base/Remote/ServerContainer/ServerContainerBase.cs` -- refactored to dynamic port allocation: `GetFreePort()` via `TcpListener(IPAddress.Loopback, 0)`; `StartHostWithRetry` with `MaxStartAttempts = 3`; slot key is raw `Environment.CurrentManagedThreadId`; uses .NET 9 `Lock` type; `_connectionFactory` refreshed on every `CreateContext` call; fixed ports 22655/22656/22654 no longer apply
- `Tests/Base/Remote/SignalR/SignalRServerContainer.cs` -- extends `ServerContainerBase<ITestLinqService>`; hub path `/remote/linq2db`; both TFM branches confirmed
- `Tests/Base/Remote/WCF/WcfServerContainer.cs` -- extends `ServerContainerBase<TestWcfLinqService>`; `net.tcp` binding; 10MB message limits; `Host_Faulted` still throws `NotImplementedException`
- `Tests/Base/Remote/gRPC/GrpcServerContainer.cs` -- extends `ServerContainerBase<TestGrpcLinqService>`; HTTPS; `Startup.GrpcLinqService` static handshake; `UseDeveloperExceptionPage`
- `Tests/Base/TestBase.AssertQuery.cs` -- `RemapNullsOrdering` added: translates `LinqExtensions` OrderBy/ThenBy overloads with `Sql.NullsPosition` to two-step standard LINQ ordering; `SqlQueryRootExpression` now also replaced with `ConstantExpression(dc)` alongside `ExpressionConstants.DataContextParam`
- `Tests/Base/TestBase.AssertQuery.cs` (delta 1db51060c) -- in-memory rewriter also unwraps `LinqExtensions.AsCte` / `AsCteInternal` to the source query (a CTE is its source in memory)
- `Tests/Base/TestProgressReporter.cs` -- new file: `TestProgressReporterAttribute` (assembly `ITestAction`) + `TestProgressTracker` (throttled JSON heartbeat to `.build/.agents/test-progress.<tfm>.<pid>.json`); opt-in via `LINQ2DB_TEST_PROGRESS` env var; atomic write via `File.Replace`; up to 20 recent failures captured
- `Tests/Base/TestProvName.cs` -- SQL Server 2025 entries added (`AllSqlServer2025`, `AllSqlServer2025MS`, `AllSqlServer2025Plus`, ranges updated); PostgreSQL 17/18 entries added (`PostgreSQL17`, `AllPostgreSQL17Plus`, `AllPostgreSQL18Plus = ProviderName.PostgreSQL18`)
- `Tests/Tests.Playground/AssemblyInfo.TestProgress.cs` -- applies `[assembly: TestProgressReporter]` to the Playground project; no other test-infra API changes

**Read (prior delta run -- ProviderNameHelpers / command-line / ProviderOverride):**
- `Tests/Base/Attributes/FeatureSources/CteContextSourceAttribute.cs` -- re-verified unchanged (`AllDuckDB` already present from prior run)
- `Tests/Base/Attributes/FeatureSources/MergeDataContextSourceAttribute.cs` -- re-verified unchanged (Tier-1 anchor)
- `Tests/Base/Attributes/FeatureSources/RecursiveCteContextSourceAttribute.cs` -- re-verified unchanged (Tier-1 anchor)
- `Tests/Base/Attributes/FeatureSources/SupportsAnalyticFunctionsContextAttribute.cs` -- re-verified unchanged
- `Tests/Base/Attributes/InsertOrUpdateDataSourcesAttribute.cs` -- newly visited Tier-2 file (previously the uncounted file behind the prior 69/70); excludes `AllClickHouse`/`AllYdb`
- `Tests/Base/Attributes/ThrowsRequiresCorrelatedSubqueryAttribute.cs` -- re-verified unchanged from prior delta run's description
- `Tests/Base/CustomTestContext.cs` -- `TRACE_CAPTURED` constant confirmed; prior doc's `LIMITED` constant does not exist in current source, corrected in Subsystems (see AUDIT-NOTE)
- `Tests/Base/ProviderNameHelpers.cs` -- NEW file; extension methods `IsAnyOf`/`IsRemote`/`StripRemote`/`SupportsRowcount`/`IsUseParameters`/`IsUsePositionalParameters`/`SplitAll` extracted onto `string`
- `Tests/Base/Remote/gRPC/GrpcServerContainer.cs` -- adds `CreateServerCertificate()` runtime self-signed cert for Kestrel HTTPS (MTP bare-executable dev-cert workaround); rest unchanged from prior delta run's description
- `Tests/Base/ScopedSettings.cs` -- re-verified unchanged (8 guard classes; `OptimizeForSequentialAccess` actually lives in `TestBase.Context.cs`, not this file)
- `Tests/Base/TestBase.Context.cs` -- re-verified; consumes `ProviderNameHelpers` extensions (`IsRemote`/`IsAnyOf`) rather than `TestBase`-local helpers; no other behavioral change
- `Tests/Base/TestBase.Identity.cs` -- re-verified; DuckDB branches already present (prior delta), no further change
- `Tests/Base/TestBase.Tables.cs` -- re-verified unchanged (Parent/Child model graph build via `EnsureModel`/`_modelSync` double-checked lock, from #5614 parallelization work)
- `Tests/Base/TestBase.Utils.cs` -- re-verified; calls now route through `ProviderNameHelpers` extensions; `GetParameterToken`/`IsCaseSensitiveDB`/`IsCaseSensitiveComparison` unchanged
- `Tests/Base/TestBase.cs` -- re-verified; `TRACE_CAPTURED` set in the `WriteTraceLine` callback, checked in `OnAfterTest` (see Custom test context update)
- `Tests/Base/TestCommandLine.cs` -- NEW file; parses `--provider`/`--test-progress` from raw process args ahead of MTP service resolution (see Command-line integration)
- `Tests/Base/TestConfiguration.cs` -- `ProviderOverride`/`ApplyEFProviderOverride` added (replace for the main set, intersect for `EFProviders`); reads `TestCommandLine.Providers`
- `Tests/Base/TestExtensions.cs` -- re-verified unchanged (`OmitUnsupportedCompareNulls` for ClickHouse/Ydb)
- `Tests/Base/TestProgressReporter.cs` -- re-verified; opt-in switched from the `LINQ2DB_TEST_PROGRESS` env var (prior doc) to the `--test-progress` command-line option via `TestCommandLine` -- corrected in Subsystems (see AUDIT-NOTE)
- `Tests/Base/TestProvName.cs` -- PostgreSQL coverage extended to v19 (`AllPostgreSQL19Plus = ProviderName.PostgreSQL19`); no other new provider groups
- `Tests/Base/TestRunCommandLineProvider.cs` -- NEW file; `TestRunCommandLineProvider : ICommandLineOptionsProvider` + `TestRunBuilderHook` registering it via `TestingPlatformBuilderHook`
- `Tests/Base/TestUtils.cs` -- re-verified unchanged (DuckDB `current_schema()`/`current_database()`, `GetValidCollationName` `"NOCASE"` confirmed again)
- `Tests/Base/Tests.Base.csproj` -- adds `<PackageReference Include="Microsoft.Testing.Platform" />` to host `TestRunCommandLineProvider`
- `Tests/Base/X86Stubs/HanaStubs.cs` -- NEW file; `#if HANASTUBS` stub for `Sap.Data.Hana.HanaDecimal`, mirrors pre-existing `DB2Stubs.cs`
- `Tests/Linq/Tests.csproj` -- re-verified (Tier-1 anchor); comment clarifies the x86/`X86STUBS` HANA-driver skip mirroring the DB2 stub pattern
- `Tests/Tests.Playground/AssemblyInfo.TestProgress.cs` -- re-verified unchanged (`[assembly: TestProgressReporter]`)
- `Tests/Tests.Playground/Tests.Playground.csproj` -- re-verified; same SAP HANA `X86STUBS` conditional-reference pattern as `Tests/Linq/Tests.csproj`

**Read (prior delta run -- parallel execution / ActiveIssue rewrite):**
- `Tests/Base/Attributes/ActiveIssueAttribute.cs` -- rewritten from explicit-run marker to run-and-assert-still-fails wrapper (`Decide`, `TestPlatform`, `ErrorType`/`ErrorMessage`, `SelectGoverning`, deferred progress booking)
- `Tests/Base/Attributes/CreateDatabaseSourcesAttribute.cs` -- delegates to `TestConfiguration.GetCreateDatabaseProviders`
- `Tests/Base/Attributes/FeatureSources/SupportsDateTimeOffsetContextAttribute.cs` -- NEW; excludes SqlCe/Access/SapHana/DB2/Sybase/Firebird/Informix
- `Tests/Base/Attributes/QueryCacheTestAttribute.cs` -- NEW; `ParallelScope.None` + lifts query-cache cap per test
- `Tests/Base/Attributes/ThrowsWhenAttribute.cs` -- `AlsoWhenParameter`/`AlsoWhenValue`, `MessageMatches` placeholder patterns, `GovernsCurrentCase`, deferred progress booking
- `Tests/Base/Attributes/UsesRemoteContextAttribute.cs` -- NEW marker attribute
- `Tests/Base/BaselinesManager.cs` -- locked `LogQuery`; `Dump` skipped for failed tests
- `Tests/Base/BaselinesWriter.cs` -- `Lock _sync`, no static `_context`, pipe/control-char escaping, provider-less metrics file name
- `Tests/Base/CustomTestContext.cs` -- per-test contexts (`_byTest`, `_remoteByProvider`, `_serverProvider`), `LASTQUERY`, readiness latch API, fallback context drops buffers
- `Tests/Base/DatabaseLaneStrategy.cs` -- NEW; lane classification
- `Tests/Base/Interceptors/SaveAndSkipCommandInterceptor.cs` -- NEW; capture and skip `ExecuteNonQuery`
- `Tests/Base/Interceptors/SaveCommandInterceptor.cs` -- minor (class is the non-sealed base for the skip variant)
- `Tests/Base/NUnitUtils.cs` -- `UsesRemoteContext`, `IsGloballyExclusive` added
- `Tests/Base/Parallelization/DelegateParallelDiagnostics.cs`, `IParallelDiagnostics.cs`, `IResourceLaneStrategy.cs`, `LaneAssignment.cs`, `LaneDisposition.cs`, `NullParallelDiagnostics.cs`, `ResourceLaneDispatcher.cs`, `ResourceLaneDispatcherInstaller.cs`, `ResourceReadinessLatch.cs` -- all NEW; resource-lane dispatcher engine
- `Tests/Base/ProviderNameHelpers.cs` -- `SupportsRowcount` reads `SqlProviderFlags.IsAffectedRowsCountSupported`
- `Tests/Base/Remote/ServerContainer/ServerContainerBase.cs` -- `AsyncLocal` `KeepSamePortBetweenThreads`; `AssertClassifiedAsRemote`
- `Tests/Base/Remote/TestLinqService.cs` -- `CustomTestContext.SetServerProvider(configuration)` in `CreateDataContext`
- `Tests/Base/Remote/gRPC/GrpcServerContainer.cs` -- `AddSingleton(GrpcLinqService)` instance registration
- `Tests/Base/TestBase.Asserts.cs` -- `_assertStateEnabled` driven by `TestEnvironment.AssertState`
- `Tests/Base/TestBase.Concurrent.cs` -- `ConcurrentRunOutcome` record, early check, `ExceptionDispatchInfo` rethrow, guarded diagnostic re-run
- `Tests/Base/TestBase.Identity.cs` -- DuckDB reseed now detaches/reattaches the column default
- `Tests/Base/TestBase.cs` -- per-test `LastQuery`, `ParallelExecutionEnabled`, `CustomTestContext.Begin`, readiness wait/signal
- `Tests/Base/TestConfiguration.cs` -- `MaxParallelLanes`, `GetCreateDatabaseProviders`; `AllMySqlConnector` unconditional in `EFProviders`
- `Tests/Base/TestEnvironment.cs` -- NEW; `L2DB_*` switches
- `Tests/Base/TestInMemoryDatabases.cs` -- NEW; keep-alive resources
- `Tests/Base/TestProgressReporter.cs` -- `inconclusive` field, deferred-commit hooks, accounting delegated to `TestProgressState`
- `Tests/Base/TestProgressState.cs` -- NEW; counters and deferred-commit protocol
- `Tests/Base/TestProvName.cs` -- `AllPostgreSQL12Plus`, `AllPostgreSQL93Minus`, `AllPostgreSQL10Minus`
- `Tests/Base/TestRunCommandLineProvider.cs` -- help text path `.build/.agents`
- `Tests/Base/TestUtils.cs` -- per-database `ClearFirebirdPool` replaces `ClearAllPools`
- `Tests/Base/Tests.Base.csproj` -- whitespace only
- `Tests/Base/Tools/SettingsReader.cs` -- `TestSettings.MaxParallelLanes`
- `Tests/Linq/Tests.csproj` -- ClickHouseTests.tt T4 pair, `QueryValueFormatter.cs` link

**Read (prior delta run -- TestRunCounter / FpuJit / loopback / ActiveIssue RequiresBaselines):**
- `Tests/Base/Attributes/ActiveIssueAttribute.cs` -- `RequiresBaselines` property, `baselinesEnabled` parameter on `AppliesTo`/`SelectGoverning`, `ErrorType` doc guidance (Shouldly by type, NUnit Assert by message)
- `Tests/Base/QueryUtils.cs` -- `GetCompiledQueryInfo<T>` reflects `Info` field of the query
- `Tests/Base/Remote/HttpContext/HttpServerContainer.cs`, `Tests/Base/Remote/SignalR/SignalRServerContainer.cs`, `Tests/Base/Remote/WCF/WcfServerContainer.cs`, `Tests/Base/Remote/gRPC/GrpcServerContainer.cs` -- service URL via `RemoteHost.Loopback` instead of `localhost`, SignalR client context takes the hub URL instead of a pre-started `HubConnection`
- `Tests/Base/TestBase.AssertQuery.cs` -- nullable-read guards (`TryGuardNullableRead`, `VisitUnary`, `Sql.ToNullable`/`AsNullable` markers) in the in-memory rewriter
- `Tests/Base/TestProgressReporter.cs` -- root-suite total from `TestRunCounter`, `totalIsUpperBound` JSON field, no ETA for an upper-bound total
- `Tests/Base/TestProgressState.cs` -- `SetTotal(count, isUpperBound)` assigns, `TotalIsUpperBound`, completed-reaches-total no longer marks done
- `Tests/Base/TestRunCounter.cs` -- NEW; counts filtered leaves via reflection over the dispatcher root work item
- `Tests/Base/TestUtils.cs` -- `DiscardFirebirdConnection` (#6012)
- `Tests/Tests.FpuJit/Program.cs` -- NEW; parent/child x86 JIT sweep with FPU exceptions unmasked (#6042 / #6051)
- `Tests/Tests.FpuJit/Tests.FpuJit.csproj` -- NEW; net462 x86 Exe referencing all netfx-shipped libraries

**Read (prior delta run -- SQL Server CS / baseline comparison):**
- `Tests/Base/Attributes/ActiveIssueAttribute.cs` -- `RequiresBaselines` replaced by `BaselinesMismatch` (verdict from `BaselineComparison` via `BaselinesWriter.TakeGatedComparison`), `baselinesEnabled` parameter removed from `AppliesTo`/`SelectGoverning`, new `GovernsBaselinesMismatch(ITest)`, `Decide(..., comparison)` branch, `ConfigurationNames` for list parsing
- `Tests/Base/Attributes/ConfigurationNames.cs` -- NEW; internal `Split`/`Join`/`Matches`
- `Tests/Base/Attributes/NoBaselinesAttribute.cs` -- NEW; whole-test opt-out from baseline capture and comparison
- `Tests/Base/BaselineComparer.cs` -- NEW; per-case direct/remote hash pairing, `BaselineComparison` enum
- `Tests/Base/BaselinesManager.cs` -- `Dump` always passes SQL to the writer (path may be null)
- `Tests/Base/BaselinesWriter.cs` -- comparer replaces `_baselines`, `Record`/`WritesBaseline`/`TakeGatedComparison`/`Normalize`, `CommitTransaction*` stripped, `_filesWritten`, `Write` public with nullable path
- `Tests/Base/CustomTestContext.cs` -- `EnsureDatabaseReady`
- `Tests/Base/ScopedSettings.cs` -- `DisableBaseline` nest-safe (`_oldState || disable`), doc points to `NoBaselinesAttribute`
- `Tests/Base/TestBase.AssertQuery.cs` -- `TestComparers.GetDefault` replaces `ComparerBuilder`
- `Tests/Base/TestBase.Asserts.cs` -- `DecimalComparerInstance = TestComparers.DecimalByValue`, `AreEqualWithComparer` uses `TestComparers`
- `Tests/Base/TestBase.Context.cs` -- comment wording only ("sql server providers")
- `Tests/Base/TestBase.Tables.cs` -- rewritten around the process-wide `ReferenceData` snapshot and `CaptureReferenceData`
- `Tests/Base/TestBase.Utils.cs` -- `IsCaseSensitiveDB` / `IsCaseSensitiveComparison` use `AllSqlServerCaseSensitiveData`
- `Tests/Base/TestBase.cs` -- `NoBaselinesAttribute.AppliesTo` in `OnBeforeTest`, `EnsureDatabaseReady`
- `Tests/Base/TestComparers.cs` -- NEW; default comparer factory
- `Tests/Base/TestExtensions.cs` -- `UsesCombinedCommands`, `UsesCombinedEagerLoading`
- `Tests/Base/TestProgressReporter.cs` -- `sessionId` heartbeat field from `CLAUDE_CODE_SESSION_ID`, `FindRepoRoot` delegates to `TestUtils.TryFindRepoRoot`
- `Tests/Base/TestProvName.cs` -- `SqlServer.SA` -> `SqlServer.CS`, `AllSqlServerCaseSensitiveData`, `AllSqlServerCS` removed, range groups updated
- `Tests/Base/TestUtils.cs` -- `TryFindRepoRoot`
- `Tests/Base/Tests.Base.csproj` -- two more transitive vulnerable-package pins
- `Tests/Base/X86Stubs/HanaStubs.cs` -- DELETED (SAP HANA client via NuGet)
- `Tests/Linq/Tests.csproj` -- `LinqToDB.Identity` project reference, SAP HANA NuGet packages for net8+, net462 natives scoped to net462
- `Tests/Tests.FpuJit/Program.cs`, `Tests/Tests.FpuJit/Tests.FpuJit.csproj` -- `linq2db.Identity` added to the expected-assembly list and project references
- `Tests/Tests.Playground/Tests.Playground.csproj` -- same SAP HANA package change as `Tests.csproj`
- `DataProviders.json`, `UserDataProviders.json.template` -- `SqlServer.SA` -> `SqlServer.CS`, Contained moved to the 2025 container, `SapHana.Native` entry added
- `Data/Create Scripts/SqlServer.sql` -- SKIP guards updated for CS/Contained
- `Data/Setup Scripts/readme.md`, `sqlserver2019.cmd`, `sqlserver2025.cmd`, `sqlserver2025-win.cmd` -- CS/Contained databases created on the 2025 containers, 2019 reduced to default databases

**Read (this run -- delta, 2026-12-06):**
- `Tests/Base/Attributes/ActiveIssueAttribute.cs` -- try/catch around inner command (`RecordException`), `ErrorType` doc guidance
- `Tests/Base/Attributes/ThrowsWhenAttribute.cs` -- same try/catch around inner command
- `Tests/Base/Attributes/PerformanceAttribute.cs` -- NEW; category attribute for wall-clock-bound tests
- `Tests/Base/TestCategory.cs` -- `Performance` constant
- `Tests/Base/Attributes/FeatureSources/SupportsAnalyticFunctionsContextAttribute.cs` -- `AllAccess` -> `AllNativeAccess`
- `Tests/Base/ProviderNameHelpers.cs` -- `IsUsePositionalParameters` uses `AllNativeAccess`
- `Tests/Base/TestProvName.cs` -- `AllNativeAccess`, `AllAccessLibRed`, `AccessLibRed*` constants; `AllAccess` redefined
- `Tests/Base/DatabaseUtils.cs` -- LibRed database copy cases
- `Tests/Base/Parallelization/ResourceLaneDispatcher.cs` -- `CancelRun()` without `force`
- `Tests/Base/Remote/HttpContext/HttpServerContainer.cs`, `Tests/Base/Remote/SignalR/SignalRServerContainer.cs` -- `ClearProviders()` logging
- `Tests/Base/Remote/gRPC/GrpcServerContainer.cs` -- logging cleared, Kestrel connection hook, new `GrpcServerConnections`
- `Tests/Base/TestBase.AssertQuery.cs` -- 2-arg `AsQueryable` remap
- `Tests/Base/TestBase.Asserts.cs` -- `AreEqualWithinDelta`, `AssertQueryWithinDelta`, `DeltaComparer<T>`, delta constants, inner exception on `AssertState`
- `Tests/Base/TestBase.Identity.cs`, `Tests/Base/TestBase.cs` -- comment wording only (test names in comments renamed)
- `Tests/Base/TestProgressReporter.cs`, `Tests/Base/TestUtils.cs` -- TFM constants net8/net9 removed, net11 added (`NET110`)
- `Tests/Base/Tools/SettingsReader.cs` -- `DisableRemoteContext` merged
- `Tests/Base/Tests.Base.csproj`, `Tests/Linq/Tests.csproj`, `Tests/Tests.Playground/Tests.Playground.csproj` -- package pin / reference changes (Kestrel pin, net11 Pkcs removal, Hana v8 removal, Scaffold.Harness reference)
- `DataProviders.json`, `UserDataProviders.json.template`, `Data/Setup Scripts/UserDataProviders.json` -- NET100/NET110 sections, `Azure.TestJob`, LibRed configurations
- `Data/Setup Scripts/pgsql19.cmd` -- `postgres:19` image
- `Data/TestData.LibRed.mdb`, `Data/TestData.LibRed.accdb` -- NEW binary seed databases for the managed Access provider (not read as text)

**Read (this run -- coverage-fill, 2026-12-06):**
- `.runsettings` -- NUnit run settings (AssemblySelectLimit, ShadowCopyFiles, ThrowOnEachFailureUnderDebugger)
- `Test.cmd` -- build plus per-TFM MTP test-exe driver with TRX output (net462/net10.0/net11.0, EF3/EF10/EF11)
- `UpdateBaselines.cmd` -- regenerates `CompatibilitySuppressions.xml` via `ApiCompatGenerateSuppressionFile` (API baselines, not SQL baselines)
- `Tests/Tests.SingleFile/Program.cs` -- SQLite AutoDetect single-file smoke test (discussion #5488), exit codes 0/1/2
- `Tests/Tests.SingleFile/Tests.SingleFile.csproj` -- single-TFM exe, single-file publish opted in by CI only, BannedSymbols removed
- `docker/mssql/build.ps1` -- SMB share plus per-version `docker build` matrix (2005 to 2022)
- `docker/mssql/push.ps1` -- `docker push` of the eight `win-mssql-<ver>` tags
- `docker/mssql/fix_permissions.cmd` -- `icacls` grant on the installer sources
- `docker/mssql/context/start.ps1` -- container entrypoint (EULA check, services start, SA password reset, event-log tail)
- `docker/mssql/win-mssql` -- shared Dockerfile for 2012 to 2022 (GAC patch, CU slipstream through `UpdateSource`)
- `docker/mssql/win-mssql-2005`, `docker/mssql/win-mssql-2008` -- legacy Dockerfiles (32-bit switches, PCU/CU sources)
- `docker/mssql/installers/build2005.cmd`, `build2008.cmd`, `build2012.cmd`, `build2014.cmd`, `build2016.cmd`, `build2017.cmd`, `build2019.cmd`, `build2022.cmd` -- per-version media extraction and update/GAC staging
- `docker/mssql/installers/download.txt` -- source URLs for media and updates
- `docker/mssql/tls11_enable.reg`, `docker/mssql/tls11_disable.reg` -- SCHANNEL client TLS toggles
- `docker/**/*.dll` -- not read (vendored binaries, Tier 3)

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Tests/Base/Parallelization/ResourceLaneDispatcher.cs` (M) -- read in full diff: pending-ungated tracking, `WaitForUngatedItems`, `SerialLane` before/after hooks, `IsInsideNonParallel`
- `Tests/Base/Parallelization/ResourceLaneDispatcherInstaller.cs` (M) -- passes `ActiveTests` to the dispatcher
- `Tests/Base/Parallelization/LaneDisposition.cs` (M) -- doc comment: exclusive items wait for ungated items
- `Tests/Base/TestBase.AssertQuery.cs` (M) -- `AsCte`/`AsCteInternal` unwrapped in the in-memory rewriter
- `Tests/Base/TestExtensions.cs` (M) -- new `UsesCombinedQueryBatch`
- `Tests/Base/Attributes/FeatureSources/SupportsDateTimeOffsetContextAttribute.cs` (M) -- comment only: Firebird 4/5 drop the offset on direct writes
- `Data/Setup Scripts/ydb.cmd` (M), `ydb.sh` (A), `ydb-preinit.sh` (A) -- in-memory PDisks `true`, preinit script (read in full)
- `Data/Setup Scripts/wait.sh`, `pgsql17.sh` (A) -- read in full as representatives of the helpers / per-provider `.sh` scripts
- `Data/Setup Scripts/all.cmd`, `start-minimal.ps1`, `mysql57.cmd`, `readme.md` (M) -- informix14 rename, mysql.cmd, mysql:5.7 image, Linux-hosts readme section
- `Data/Setup Scripts/` remaining new `.sh` scripts (clickhouse, db2, firebird25/30/40/50, informix14, mariadb, mysql, mysql57, oracle11/12/18/19/21/23, pgsql-createdb, pgsql10-19/92/93/95, saphana2, sqlserver2017/2019/2022/2025, sybase-ase, wait-err, wait-exit) -- grep only (diff stat scanned); same pattern as the read ones; not counted in tier totals

</details>
