# Test databases

Reference table mapping every test-provider family to its local-development database setup. The single entry point that *acts* on this table is the `/test-providers` skill (`.claude/skills/test-providers/SKILL.md`) — it edits `UserDataProviders.json` and runs the `docker ps -a` / `docker start` / `docker stop` / setup-script sequences below. `/test` and `test-runner` consume the resulting state read-only and never touch containers or `UserDataProviders.json` themselves.

## Reading this table

- **Provider family** — the `TestProvName.All<X>` family the test would select with `[IncludeDataSources]`.
- **Provider IDs** — the strings that appear in `UserDataProviders.json` `Providers` arrays, one per version. Multiple IDs map to one container when the container exposes both the native and managed ADO.NET paths.
- **Setup script** — Windows `.cmd` under `Data/Setup Scripts/`. Creates + starts the container (destroys any prior instance with the same name). Must be run from that directory — never as a chained `cd … && <script>.cmd`; the single-command form is in [`test-providers`](../skills/test-providers/SKILL.md) (shell rules).
- **Container name** — the `--name` Docker assigns. Used for `docker ps -a --filter name=<name>` (state query) / `docker start <name>` / `docker stop <name>`. Container scope on this repo is `docker start` / `docker stop` / `docker create` / `docker ps` only — see `agent-rules.md` → *Docker containers: start/stop/create only*.
- **Image** — the Docker image tag the script pulls. Setup-script success / failure is the authoritative signal for whether the image is cached; do not call `docker image inspect` to pre-check.
- **Preference rank** — which version `/test-providers` proposes by default when the user asks for that family and hasn't picked a specific version. Lower = preferred.

## Preferred provider order (cross-family)

When the user hasn't picked a family and `/test-providers` is asked to propose a default set (or `/test` is asked to choose a small subset to run against the currently enabled providers), prefer this order:

1. **SQLite** — no docker, runs from NuGet packages, always available.
2. **SQL Server** — prefer `SqlServer.2016` / `SqlServer.2016.MS` (typically reachable via a local non-docker SQL Server Express / Developer instance on the dev machine — zero startup cost). Fall back to docker only if the user explicitly asks for docker, or the local instance is unavailable.
3. **PostgreSQL** — prefer `PostgreSQL.19` (latest; slim image).
4. Anything else — propose only if the test specifically requires it.

## Provider name resolution

Family rules normalise loosely-typed provider tokens to the variant the user actually wants. `/test-providers` applies these rules in step 1 (Resolve intent) before any edit. Apply them **only when the input is not fully qualified** — an explicit, full provider ID (e.g. `Oracle.12.Native`, `SqlServer.2019`, `Access.Jet.OleDb`) always wins and passes through unchanged.

### Family-variant shortcuts

| User input form | Resolved to |
|---|---|
| `Access` (bare family) | `Access.Ace.Odbc` |
| `MySql` / `MySql.<v>` (no variant suffix) | `MySqlConnector.<v>` (with `<v>` resolved per *Bare-family version* below) |
| `Oracle` / `Oracle.<v>` (no variant suffix) | `Oracle.<v>.Managed` |
| `ClickHouse` / `Clickhouse` (bare family) | `ClickHouse.MySql` |
| `SapHana` (bare family) | `SapHana.Native` |
| `SqlServer` / `SqlServer.<v>` (no variant suffix) | `SqlServer.<v>.MS` |

Anything that already has an explicit variant suffix bypasses the table:

- `Oracle.12.Native`, `Oracle.12.Devart.OCI` — explicit, pass through.
- `MySql.8.0` — literal-ID-as-typed (this is the System.Data.MySqlClient variant in `UserDataProviders.json`); explicit, pass through.
- `SqlServer.2019` — System.Data.SqlClient variant; explicit, pass through.
- `Access.Jet.OleDb`, `ClickHouse.Octonica`, `SapHana.Odbc`, `Sybase` — explicit, pass through.

### Bare-family version

When a family rule needs a version (the user typed `Oracle`, `MySql`, `SqlServer`, `PostgreSQL`, `Firebird`, `MariaDB`, etc. with no version) pick the version this way:

1. Check the **per-family overrides** table below. If the family has an override, use it.
2. Otherwise, scan the affected TFM bucket's `Providers` array for entries that match the family. Parse the version segment of each ID (the piece between the family name and the variant suffix). Pick the largest by lexical-numeric comparison (`9.5 < 10 < 12 < 18`, `2014 < 2019 < 2022`).
3. If the bucket has no entries for that family at all, fall back to the **default version** noted in the per-family table elsewhere in this doc.

Skip entries listed in the **per-family exclusions** table below when computing the latest. Excluded IDs are never picked as the bare-family default — they're only enabled when the user types the full ID explicitly.

#### Per-family overrides

| Family | Bare-family default |
|---|---|
| `SqlServer` | `SqlServer.2019.MS` (user-pinned workflow target — overrides "latest available") |

Other families currently have no override; extend this table when the user identifies more.

#### Per-family exclusions

| Family | Excluded IDs (never auto-resolved by family or version rules) |
|---|---|
| `SqlServer` | `SqlServer.CS`, `SqlServer.CS.MS`, `SqlServer.Contained`, `SqlServer.Contained.MS`, `SqlServer.Northwind`, `SqlServer.Northwind.MS`, `SqlServer.Azure`, `SqlServer.Azure.MS` (special-purpose configs not used on the dev desktop) |

Explicit input still wins for excluded IDs — the user can enable `SqlServer.Azure.MS` by typing it verbatim, and the *Normalised inputs* block in `/test-providers` step 4 will be empty for that token.

### Sticky entries (never auto-disable, never auto-modify)

Two entries in `UserDataProviders.json` are protected from `/test-providers`'s automatic mutations:

- **`TestNoopProvider`** — when `/test-providers` Set mode sweeps a bucket to disable everything not in the user's request, it skips this ID. A previously-enabled `TestNoopProvider` stays enabled. (User-driven `remove TestNoopProvider` still works — the sticky rule only blocks the implicit-disable sweep.)
- **`"DefaultConfiguration": "SQLite.MS"`** — never read, written, added, or removed by `/test-providers`. Per-bucket `Edit` calls replace only the `"Providers": [...]` array; the surrounding bucket keys (`BasedOn`, `DefaultConfiguration`) stay byte-for-byte identical.

## Local (non-docker) SQL Server

SQL Server 2016 and earlier are typically already installed on Windows developer machines as a local SQL Server Express / Developer instance — no docker needed and no per-session startup cost. **Prefer the local instance by default** for `SqlServer.2005`, `SqlServer.2008`, `SqlServer.2012`, `SqlServer.2014`, `SqlServer.2016`. Only fall back to docker when the user explicitly asks for docker, or the local instance isn't reachable.

SQL Server 2017+ does not have a supported local Windows installer in the typical dev setup — use docker (Linux images, listed below). The Windows-based `-win` variants exist but aren't recommended (base-image mismatch, see note under the SQL Server table).

## SQLite

No setup needed. Runs against `Microsoft.Data.Sqlite` (provider ID `SQLite.MS`) and `System.Data.SQLite` (provider ID `SQLite.Classic`) via their NuGet packages. No container, no ports.

**Provider IDs:** `SQLite.MS`, `SQLite.Classic`.

## SQL Server

| Version | Provider IDs | Local non-docker? | Setup script | Container | Image | Pref |
|---|---|---|---|---|---|---|
| 2005 | `SqlServer.2005`, `SqlServer.2005.MS` | yes (usually) | `sqlserver2005-win.cmd` | `sql2005` | `linq2db/linq2db:win-mssql-2005` | local |
| 2008 | `SqlServer.2008`, `SqlServer.2008.MS` | yes (usually) | `sqlserver2008-win.cmd` | `sql2008` | `linq2db/linq2db:win-mssql-2008` | local |
| 2012 | `SqlServer.2012`, `SqlServer.2012.MS` | yes (usually) | `sqlserver2012-win.cmd` | `sql2012` | `linq2db/linq2db:win-mssql-2012` | local |
| 2014 | `SqlServer.2014`, `SqlServer.2014.MS` | yes (usually) | `sqlserver2014-win.cmd` | `sql2014` | `linq2db/linq2db:win-mssql-2014` | local |
| 2016 | `SqlServer.2016`, `SqlServer.2016.MS` | yes (usually) | `sqlserver2016-win.cmd` | `sql2016` | `microsoft/mssql-server-2016-express-windows` | **local: 1** |
| 2017 | `SqlServer.2017`, `SqlServer.2017.MS` | no | `sqlserver2017.cmd` | `sql2017` | `linq2db/linq2db:mssql-2017` | docker: 3 |
| 2019 | `SqlServer.2019`, `SqlServer.2019.MS` | no | `sqlserver2019.cmd` | `sql2019` | `linq2db/linq2db:mssql-2019-fts` | docker: 2 |
| 2022 | `SqlServer.2022`, `SqlServer.2022.MS` | no | `sqlserver2022.cmd` | `sql2022` | `linq2db/linq2db:mssql-2022` | docker: 1 |
| 2025 | `SqlServer.2025`, `SqlServer.2025.MS` | no | `sqlserver2025.cmd` | `sql2025` | `linq2db/linq2db:mssql-2025` | docker: latest |
| 2025 (modes) | `SqlServer.CS`, `SqlServer.CS.MS` (case-sensitive data + catalog, sequential access), `SqlServer.Contained`, `SqlServer.Contained.MS` (contained, case-sensitive data) | no | `sqlserver2025.cmd` | `sql2025` | `linq2db/linq2db:mssql-2025` | special-purpose |
| 2022 (Win) | — | no | `sqlserver2022-win.cmd` | `sql2022` | `linq2db/linq2db:win-mssql-2022` | avoid |
| 2025 (Win) | — | no | `sqlserver2025-win.cmd` | `sql2025` | `linq2db/linq2db:win-mssql-2025` | avoid |

**Picking a version.**
- **Default** → `SqlServer.2016` via the local non-docker instance (no startup cost; already reachable on typical dev machines). Applies to 2005 / 2008 / 2012 / 2014 / 2016.
- **If docker is explicitly requested, or the test depends on a 2017+ feature** → pick the oldest docker version that covers the feature. `sql2022` (latest stable) and `sql2025` (latest) are the usual docker choices; `sql2019` for FTS coverage.
- **`-win` images are avoid-by-default.** Linux images are slimmer, faster to pull, and cover the same SQL surface for everything we test. Only use `-win` when the user explicitly requests it.

**The 2025 mode databases, as measured on 17.0 (#6161).** Where a test fails on `SqlServer.CS` or `SqlServer.Contained` only, these decide which kind of failure it is:
- **`SqlServer.CS` has a case-sensitive catalog because it has no `CATALOG_COLLATION`.** `CREATE DATABASE … COLLATE Latin1_General_CS_AS` gives `catalog_collation_type_desc = DATABASE_DEFAULT`, so object and column names match case-sensitively. A red that says `Invalid object/column name` is usually a test or mapping casing bug, not a linq2db one (#6161 found four, all in tests).
- **A contained database cannot have a case-sensitive catalog.** Its catalog collation is fixed at `Latin1_General_100_CI_AS_KS_WS_SC`, and `CONTAINMENT = PARTIAL` with `CATALOG_COLLATION` fails with `Msg 12845`. That is why the modes are two configs and not one.
- **Temp tables follow the database collation only in the contained DB.** On `SqlServer.CS`, tempdb keeps the server's CI collation, so joining a temp table to a CS column fails with `Cannot resolve the collation conflict`. On `SqlServer.Contained` the same join works.
- **Type names stay case-insensitive under a CS catalog.** `JSON`, `VECTOR(n)`, `SYSNAME`, `NVarChar`, `Sql_Variant`, `GEOGRAPHY` and `HIERARCHYID` all resolve in any casing, so a type-name casing difference is not a CS-catalog bug.

**Orphan temporal history tables accumulate in a long-lived local database.** Temporal-table tests leave `MSSQL_TemporalHistoryFor_<objectid>` history tables behind, and `CreateDatabase` does not drop them, so anything that scaffolds the local `TestData` database (the F# `Tests/FSharp.Scaffold/generate.ps1`, the C# CLI baselines) picks them up as extra entities. Before regenerating, list and drop only the orphans — history tables no live table references (`sys.tables` rows named `MSSQL[_]TemporalHistoryFor[_]%` with no `sys.tables.history_table_id` pointing at them) — with a file-based C# app over `Microsoft.Data.SqlClient` (see [`script-authoring.md`](script-authoring.md) → *Scratch files*). (#5707: four such tables in `sql2022` `TestData`, hit in A-7 and again in review round 2.)

## PostgreSQL

Postgres images are slim (~150MB) and fast to start, so running multiple dialect versions in parallel is cheap. The recommended default set covers every SQL dialect linq2db emits, with latest on top.

| Version | Provider IDs | Dialect-anchor? | Setup script | Container | Image | Pref |
|---|---|---|---|---|---|---|
| 9.2 | `PostgreSQL.9.2` | yes | `pgsql92.cmd` | `pgsql92` | `postgres:9.2` | **default** |
| 9.3 | `PostgreSQL.9.3` | yes | `pgsql93.cmd` | `pgsql93` | `postgres:9.3` | **default** |
| 9.5 | `PostgreSQL.9.5` | yes | `pgsql95.cmd` | `pgsql95` | `postgres:9.5` | **default** |
| 10 | — | no | `pgsql10.cmd` | `pgsql10` | `postgres:10` | on demand |
| 11 | — | no | `pgsql11.cmd` | `pgsql11` | `postgres:11` | on demand |
| 12 | — | no | `pgsql12.cmd` | `pgsql12` | `postgres:12` | on demand |
| 13 | `PostgreSQL.13` | yes | `pgsql13.cmd` | `pgsql13` | `postgres:13` | **default** |
| 14 | — | no | `pgsql14.cmd` | `pgsql14` | `postgres:14` | on demand |
| 15 | `PostgreSQL.15` | yes | `pgsql15.cmd` | `pgsql15` | `postgres:15` | **default** |
| 16 | — | no | `pgsql16.cmd` | `pgsql16` | `postgres:16` | on demand |
| 17 | — | no | `pgsql17.cmd` | `pgsql17` | `postgres:17` | on demand |
| 18 | `PostgreSQL.18` | yes | `pgsql18.cmd` | `pgsql18` | `postgres:18` | **default** |
| 19 | `PostgreSQL.19` | yes | `pgsql19.cmd` | `pgsql19` | `postgres:19` | **default (latest)** |

**Picking a version.**
- **"Default" rows above** are the dialect anchors — each introduces a new PostgreSQL SQL dialect we target, so running one per row gives full dialect coverage.
- **Single-version pick** (smallest useful coverage) → `PostgreSQL.19` — latest, slim, most surface.
- **"On demand" rows** exist as containers for ad-hoc reproduction (e.g. a version-specific bug) and aren't wired into `UserDataProviders.json.template`. Use only when the user asks.

Test provider IDs referenced from code are in `Source/LinqToDB/ProviderName.cs`.

## MySQL / MariaDB

| Flavor | Provider IDs | Setup script | Container | Image |
|---|---|---|---|---|
| MySQL latest | `MySql.8.0`, `MySqlConnector.8.0` | `mysql.cmd` | `mysql` | `mysql:latest` |
| MySQL 5.7 | `MySql.5.7`, `MySqlConnector.5.7` | `mysql57.cmd` | `mysql57` | `mysql:5.7` |
| MariaDB | `MariaDB.11` (plus connector variants) | `mariadb.cmd` | `mariadb` | `mariadb:latest` |

## Oracle

| Version | Provider IDs | Setup script | Container | Image | Pref |
|---|---|---|---|---|---|
| 11 | `Oracle.11.Native`, `Oracle.11.Managed`, `Oracle.11.Devart` | `oracle11.cmd` | `oracle11` | `datagrip/oracle:11.2` | **default (slim)** |
| 12 | `Oracle.12.Native`, `Oracle.12.Managed`, `Oracle.12.Devart` | `oracle12.cmd` | `oracle12` | `datagrip/oracle:12.2.0.1-se2-directio` | **default (lowest dialect)** |
| 18 | `Oracle.18.Native`, `Oracle.18.Managed`, `Oracle.18.Devart` | `oracle18.cmd` | `oracle18` | `container-registry.oracle.com/database/express:18.4.0-xe` | on demand |
| 19 | `Oracle.19.Native`, `Oracle.19.Managed`, `Oracle.19.Devart` | `oracle19.cmd` | `oracle19` | `oracledb19c/oracle.19.3.0-ee:oracle19.3.0-ee` | on demand |
| 21 | `Oracle.21.Native`, `Oracle.21.Managed`, `Oracle.21.Devart` | `oracle21.cmd` | `oracle21` | `container-registry.oracle.com/database/express:21.3.0-xe` | on demand |
| 23 | `Oracle.23.Native`, `Oracle.23.Managed`, `Oracle.23.Devart` | `oracle23.cmd` | `oracle23` | `container-registry.oracle.com/database/free:23.2.0.0` | on demand |

**Picking a version.** Default to `oracle11` + `oracle12`:
- `oracle11` — slim image, easy startup.
- `oracle12` — lowest version whose dialect we actually emit distinctly; Oracle 12 dialect is reused for 18 / 19 / 21 / 23 since we don't yet have distinct dialect implementations for those.

Oracle 18+ images are large and add very little test value until per-version dialects land — propose them only when the user explicitly asks.

**Managed-Oracle connection strings need `Self Tuning=false;Statement Cache Size=0` — both.** ODP.NET caches statements by text and re-executes the cached cursor; after DDL changes the metadata under it (the `DropTable` → `CreateTable` → `DropTable` shape), that fails as `ORA-24449`, as `ORA-00932` on a PL/SQL block with **no binds** (a reused handle carrying another statement's bind metadata), or as a bare `NullReferenceException` inside the driver. Self-tuning re-enables the cache even with the size pinned to zero, so the size alone does nothing (Oracle 11, 45 tests: default 8 failures, size-only 9, both 0). The tracked `DataProviders.json` carries both (#5950); a local `UserDataProviders.json` entry without them reproduces the family. Separately, a constant ~114 `ORA-00942` per green leg is `Oracle.sql`'s idempotent `DROP TABLE` cleanup — noise, not failure.

## Firebird

| Version | Provider IDs | Setup script | Container | Image | Pref |
|---|---|---|---|---|---|
| 2.5 | `Firebird.2.5` | `firebird25.cmd` | `firebird25` | `jacobalberty/firebird:2.5-sc` | **default** |
| 3 | `Firebird.3` | `firebird30.cmd` | `firebird30` | `firebirdsql/firebird:3` | **default** |
| 4 | `Firebird.4` | `firebird40.cmd` | `firebird40` | `firebirdsql/firebird:4` | **default** |
| 5 | `Firebird.5` | `firebird50.cmd` | `firebird50` | `firebirdsql/firebird:5` | **default** |

**Picking a version.** Run all four by default — the images are slim and each maps to a distinct dialect we emit (2.5 / 3 / 4 / 5), so full-matrix coverage is cheap. Drop to a single version only when the user explicitly narrows the scope.

**The database path differs per container *age*, not per version.** `firebirdsql/firebird` relocated its data directory between image builds: older pulls hold the database at `/var/lib/firebird/data/` (which is what the repo's `DataProviders.json` base defaults still say for 3/4/5), newer pulls at `/firebird/data/`. 2.5 is the `jacobalberty` image and has always used `/firebird/data/`. So recreating *one* container makes the connection string right for it and wrong for its siblings — on 6.5.0, `firebird50` was recreated and `Firebird.3`/`.4` then failed `I/O error during "open" operation for file …`. **`docker ps` tells them apart without `inspect`:** the newer images declare a healthcheck, so a recreated container shows `Up … (healthy)` and an older one shows a bare `Up …`. Fix per container — repoint that connection at the path its image actually uses, or recreate the container to match the connection.

**A new Firebird version's SQL is read from the engine's own `doc/sql.extensions`, then probed — and so is any version claim.** Firebird publishes no release notes before GA: treeless-clone it (`git clone --filter=tree:0 --no-checkout https://github.com/FirebirdSQL/firebird.git`), `git diff origin/v5.0-release origin/master -- doc/`, and confirm each syntax against the snapshot container. Probe a version boundary before it scopes a finding: sub-millisecond `DATEDIFF(millisecond …)` is exact from **3.0**, not 4 (2.5.9 answers `0` over a 0.4 ms gap, 3.0.10 answers `0.4`), though both a docs reading and a linq2db code comment said 4. `isql` is at `/opt/firebird/bin/isql` on `PATH` in `firebirdsql` images but at `/usr/local/firebird/bin/isql` off `PATH` in `jacobalberty`, so a family-agnostic probe extends `PATH` with both. (#5750, the `DATEDIFF` split; 2026-08-20, the `isql` paths.)

## ClickHouse

| Provider | Provider IDs | Setup script | Container | Image | Pref |
|---|---|---|---|---|---|
| ClickHouse | `ClickHouse.Octonica`, `ClickHouse.Driver`, `ClickHouse.MySql` | `clickhouse.cmd` | `clickhouse` | `clickhouse/clickhouse-server:latest` | **default (all 3 test providers)** |

**Picking a version.** Single container exposes all three linq2db ClickHouse test providers. Run all three by default — they share one container, so the cost is the same as running one.

**The HTTP provider is `ClickHouse.Driver`, not `ClickHouse.Client`** — this doc said `Client` until 6.5.0, presumably left over from the package rename. The id is not a synonym: passing `--provider ClickHouse.Client` resolves nothing, so the run reports success while the database it was meant to seed stays empty.

**One container, three *databases*** — `ClickHouse.Octonica` → `testdb1` (port 9000), `ClickHouse.Driver` → `testdb2` (8123, HTTP), `ClickHouse.MySql` → `testdb3` (9004, MySQL protocol). Seeding one does **not** seed the others, and an unseeded one scaffolds with every entity file deleted, which reads as a product regression.

**Synchronous mutations in the test env.** ClickHouse `UPDATE`/`DELETE` compile to asynchronous `ALTER TABLE … UPDATE`/`DELETE` **mutations** (default `mutations_sync=0`), and ClickHouse does **not** report affected-row counts (hence `SqlProviderFlags.IsAffectedRowsCountSupported=false`). Both the CI (`Build/Azure/scripts/clickhouse.sh`) and local (`Data/Setup Scripts/clickhouse.cmd`) setup patch `<mutations_sync>1</mutations_sync>` into the server config, so in the test env a mutation completes before the statement returns — **write-then-read tests are deterministic**. A real-world caller on the default config can still read pre-mutation state, so any read-after-write feature (e.g. `UpdateOptimisticWithRefresh`'s no-rowcount verify path, #5643) is best-effort on ClickHouse outside the tuned test config.

**When only the `ClickHouse.Octonica` leg reddens on a new server image, restore the old default in that same `<default>` profile.** `Octonica.ClickHouseClient` implements a narrow slice of the wire protocol and breaks whenever the server changes a default it never negotiated — 26.8's protocol revisions (#5860, removed again once the client caught up in 4.1.6, #5882) and 26.9's `network_compression_method` flip to ZSTD (the client reads LZ4 and None only; `<network_compression_method>LZ4</network_compression_method>`, #5962). Add the setting to both `clickhouse.sh` and `clickhouse.cmd`, comment it with the upstream issue as the drop condition, and remove it when the client catches up — disabling the provider was tried once (#5845) and reverted a day later. The image is unpinned (`:latest`), so read the `(version …)` string from the leg log before theorising and again after a fix. The client's real exception is usually masked by a teardown `The connection is closed.` — see [`bug-investigation.md`](bug-investigation.md) → *An error message is often the second failure* for the startup-hook technique that unmasks it.

## YDB

| Provider | Provider IDs | Setup script | Container | Image | Pref |
|---|---|---|---|---|---|
| YDB | `YDB` | `ydb.cmd` | `ydb` | `ydbplatform/local-ydb:latest` | on demand |

**In-memory PDisks — the flag needs the literal `true`.** CI's `Build/Azure/scripts/ydbsybase.sh` passes `=true`; the local `Data/Setup Scripts/ydb.cmd` and `ydb.sh` pass it too since #6601. Before that, `ydb.cmd` passed `=1`, which does **nothing**, so a container created by the old script keeps file-backed storage until it is recreated. The `local-ydb` image parses the variable with a strict `== "true"` compare in two places — `use_in_memory_pdisks_flag()` (`ydb/public/tools/lib/cmds/__init__.py`) and `_use_in_memory_pdisks_var()` (`ydb/tests/library/harness/kikimr_config.py`) — and its entrypoint always passes `--ydb-working-dir /ydb_data`, so any value other than `true` (**including unset**) leaves storage file-backed under `/ydb_data/pdisks/`. YDB's own reference doc documents the variable as `0` or `1`, which is wrong; the quickstart page uses `=true`. After recreating the container, confirm the setting engaged (`/ydb_data/pdisks/` stays empty; the generated config shows `SectorMap:1:64`) before trusting any timing claim. RAM is not a concern at `=true`: `TSectorMap` holds sectors in a sparse `THashMap`, so usage tracks bytes actually written, not the declared 64 GB.

**Probing a `DyNumber` column needs a fresh context per query, direct only.** Ydb.Sdk cannot read the type — a query returning a `DyNumber` value fails `Unsupported ydb type { "typeId": "DYNUMBER" }` and closes the connection, so every later query on that context fails `Connection is closed`. Project anything else (a comparison, a cast the probe is about) and open a new `GetDataContext(context)` per query against `GetTable<T>().TableName(…)` of the table the first context created. Over LinqService the insert itself fails (`Failed to convert 'X': Decimal(22,9) to DyNumber`), so only the direct leg can be probed (#5943 round 5).

## Heavy providers (ask first)

These containers either take a long time to initialize, use a lot of RAM, or pull very large images. `/test-providers` must **confirm with the user** before proposing or starting any of them, even when the requested provider list would naturally include them. `/test` never starts containers — if a user-requested filter implies a heavy provider, the skill points at `/test-providers` for the start.

| Provider | Provider IDs | Setup script | Container | Image | Cost |
|---|---|---|---|---|---|
| DB2 | `DB2` | `db2.cmd` | `db2` | `icr.io/db2_community/db2:latest` | slow startup, ~2GB image, high RAM |
| Informix 14 | `Informix.DB2` | `informix14.cmd` | `informix14` | `icr.io/informix/informix-developer-database:latest` | slow startup, large image |
| SAP HANA 2 | `SapHana.Native`, `SapHana.Odbc` | `saphana2.cmd` | `hana2` | `saplabs/hanaexpress:latest` | very slow startup (~5–10 min), very high RAM |
| SAP ASE | `Sybase`, `Sybase.Managed` | `sybase-ase.cmd` | `sybase` | `linq2db/linq2db:ase-16.1` | slow startup |

Confirmation prompt should spell out the expected cost (startup time / memory) so the user can decide whether to skip that provider for the session.

`DB2` and `Informix.DB2` go through `IBM.Data.Db2`, which fails on a Windows box with the UTF-8 code page unless `DB2CODEPAGE=1208` is set: [`windows-dev-gotchas.md`](windows-dev-gotchas.md) → *IBM.Data.Db2 on Windows with the UTF-8 code page*.

**SAP HANA's native client** (`Sap.Data.Hana.Net.v8.0` / `v10.0` packages, measured against 2.30.27 on #6162):
- **How it finds the native.** It locates `libadonetHDB{,32}` itself, without going through deps.json. The search tries, in order: `<assembly dir>/runtimes/<rid>/native`, then the assembly dir, the current dir and the entry dir (each recursively), then `HDBDOTNETCORE` (Process → User → Machine), then the installed client.
- **Exact version match on Windows.** The native's FileVersion major.minor.build must equal the managed assembly's, unless `HDBDOTNETCORE_NOVERSION` is set. So the netfx `Sap.Data.Hana.v4.5` keeps its own matching natives.
- **The installer's machine-wide `HDBDOTNETCORE`.** A HANA client install sets it to its own `dotnetcore` folder. A newer packaged client then finds only mismatched natives unless the process value is overridden.
- **`HanaDecimal` by default.** `GetValue` and `GetProviderSpecificValue` return `HanaDecimal` for DECIMAL columns, because `return hanadecimal` defaults to true.
- **Bare select-list parameters are `VARCHAR`.** In raw SQL (`SELECT :p FROM DUMMY`) the server types the parameter as `VARCHAR` whatever its bound type.
- **One schema per provider in parallel runs.** `SapHana.Native` and `SapHana.Odbc` run in parallel lanes, so in one run they need separate schemas. With a shared one, their `CreateDatabase` destroys each other's data. CI uses `TESTDB` and `TESTDBNATIVE`.

## Docker lifecycle (for `/test-providers`)

Canonical sequence for `/test-providers` to bring a non-SQLite provider's container up before `/test` runs against it. No other skill or agent is expected to drive this directly. Container scope is `docker start` / `docker stop` / `docker create` / `docker ps` only — never `docker container inspect` or `docker image inspect` (per `agent-rules.md` → *Docker containers: start/stop/create only*).

1. **Snapshot state.** Single `docker ps -a --format "table {{.Names}}\t{{.Status}}\t{{.Image}}"` call. The status column (`Up …` / `Exited …` / `Created`) and image column give everything needed for the decision tree below. Containers absent from the snapshot are missing.
2. Decision tree per target container:
   - **Container missing** — ask the user whether to run `Data/Setup Scripts/<script>.cmd` (recreates from scratch; the script pulls the image if not cached). Record that the skill initiated startup.
   - **Container exited/created** — `docker start <container>`. Record that the skill initiated startup.
   - **Container running** — use as-is; do not touch.
3. After tests finish, if the skill initiated startup during this session, ask the user whether to `docker stop <container>`. Default to **leave running** — the user may want follow-up runs.

Ports are fixed per container and don't need verification — if the container is running, the port is bound. The host:guest mapping isn't listed in this doc; read the `-p <host>:<guest>` flag in the container's `Data/Setup Scripts/<script>.cmd` if you need the number (the connection strings in `UserDataProviders.json` / `DataProviders.json` already carry it).

**A bound port is not a ready server.** Probe readiness without `docker exec`, which is outside the agent's container scope:

| Container | Probe |
|---|---|
| `clickhouse` | HTTP `SELECT version()` on 8123 (see the ClickHouse section) |
| `mysql` | open a TCP connection to 3306 and read: a ready server sends its greeting packet first |
| `pgsql*` | TCP connect on the container's port, then a few seconds' grace |
| `oracle23` | `docker ps --filter name=oracle23` status reads `(healthy)` (the image has a healthcheck; about a minute) |

### A host-provided database backend

When a user-level skill or instruction manages the test-database host (e.g. containers on another machine), `/test-providers` delegates container start / stop / create to it, and that user-level skill's scope governs those operations on its own host. The corpus's docker scope above (`docker start` / `stop` / `create` / `ps` on local containers, `UserDataProviders.json` connection strings authoritative) still applies to local Docker.

## Session-started containers — tracked only if the hooks are wired

A `docker start` is *intended* to be captured by the `track-docker-start` PostToolUse hook into `.build/.agents/docker-session-started.txt`, with `cleanup-docker-session` stopping them at session end. Both scripts live in `.claude/hooks/`, but nothing under `.claude/` registers them, so unless the *user-level* settings wire them up they never fire. If you have run `docker start` and that state file does **not** exist, or exists but does not list the container you started (an earlier session's entries can leave it present, 2026-10-22), the tracking did not happen: keep your own list and stop those containers yourself at session end, restoring their prior state. Never tell the user containers are "tracked and will be stopped automatically" without having seen the file. (2026-07-30) The hook reads the Bash tool's `tool_input.command`, so a `docker start` run through the PowerShell tool is never recorded (#6441: `clickhouse`, `db2`, `informix14`). Run `docker start` through Bash, or keep your own list.

**The file is per clone, not per session**, and that is a likely second way to lose entries. Both hooks resolve `.build/.agents/docker-session-started.txt` from the working directory, and concurrent sessions in the same clone share it. When any of those sessions ends, `cleanup-docker-session` stops every container the file lists, including ones another live session started, and deletes the file. Starts recorded after that recreate it with only the newer names. Unverified mechanism, observed effect: on #6157, three parallel `docker start` calls (`firebird40`, `firebird50`, `ydb`) left only `ydb` in the file, despite the exclusive lock from #5959 (2026-11-02). A real fix keys the file by the payload's `session_id`; until then, read the file after every start and keep your own list.

Before any command that changes working-tree scope — `git checkout` / `switch` / `worktree add`, `gh pr checkout`, or a skill that switches branches for you — read that file and, if it lists containers this session started, stop and ask whether to stop them, naming them. Never stop them silently: a scope change doesn't mean the user is done with the providers. Containers already running at session start are out of scope.

## Keeping this doc current

A new database needs both a `.cmd` and a `.sh` in `Data/Setup Scripts/` (#6601; Windows images only the `.cmd`), each listed in `linq2db.slnx`. When a script is added there or a container name changes, update this table and the preferred-provider rank. The source of truth for provider ID strings is `Source/LinqToDB/ProviderName.cs`; the source of truth for scripts is `Data/Setup Scripts/readme.md`. This doc is the cached join of the two — regenerate by grepping the `.cmd` files for `docker run … --name` and cross-referencing.
