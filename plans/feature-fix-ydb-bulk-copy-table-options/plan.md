# Work plan: feature-fix-ydb-bulk-copy-table-options — YDB bulk copy writes to the table the caller named

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-27  ·  **Branch:** feature/fix-ydb-bulk-copy-table-options
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`YdbBulkCopy.ProviderSpecificCopyImplAsync` passes `table.TableName` to the driver. `BulkCopyOptions.TableName` / `SchemaName` / `DatabaseName`, and the schema of the table itself, are ignored, so the rows go to the mapped table without an error.

Measured on YDB, 2026-12-26: rows sent with `TableName`, with `SchemaName`, with all three options, and through `GetTable<T>().SchemaName(…)` all landed in the mapped table.

## P2 Success criteria

- SC-1 `BulkCopyOptions.TableName`, `SchemaName` and `DatabaseName` choose the target of a provider-specific copy, sync and async  → TO-1
- SC-2 the table's own name and schema do too  → TO-2
- SC-3 every provider and every `BulkCopyType` honours `BulkCopyOptions.TableName`  → TO-3

## P3 Constraints & anti-goals

- SQL text doesn't change, with one exception: a YDB database name given with a leading slash renders with one slash in front instead of two.
- `ServerName` stays ignored, as in every YDB statement.
- No public API change.

## P4 Unknowns

- U-1 Does the driver accept a path (`folder/table`, `/local/folder/table`)? — resolved-by probe: yes, all option combinations reached the right table
- U-3 Which spellings of the database work? — resolved-by probe on YDB: SQL accepts the name with and without a leading slash, with either spelling in the connection string; the driver prepends the connection's database unless the path starts with it, so the first version failed for a name with a slash and for a connection string without one; D-2 makes all four work
- U-4 Can the driver copy into a temporary table? — resolved-by probe: `CreateTempTable` with rows throws on master and with the fix alike
- U-2 Does another caller build a YDB name with `escape: false`? — resolved-by search, see P7: no

## P5 Decisions

### D-1 — reuse `BasicBulkCopy.GetTableName`

- **chosen:** `GetTableName(sqlBuilder, options.BulkCopyOptions, table, escaped: false)`, and `YdbSqlBuilder.BuildObjectName` honours `escape`
- **rejected:** build the path in `YdbBulkCopy` — a second copy of the path rules next to `BuildObjectName`
- **why this:** every other provider-specific copy names its target through this helper; YDB ignored `escape`, so the helper would have returned a name in backticks
- **failure mode of the choice:** a caller that relies on YDB ignoring `escape: false` would lose its quotes; U-2 found none

### D-2 — the path is relative to the connection's database

- **chosen:** `BuildObjectName` trims slashes from the database name; `YdbBulkCopy` removes the connection's own database from the front of the path, because the driver adds it
- **rejected:** pass the full path — fails for a connection string without the slash (U-3)
- **failure mode of the choice:** another database than the connection's is passed on, and the driver looks for a folder of that name in the current database; without one it throws, as the SQL statement does

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/DataProvider/Ydb/YdbBulkCopy.cs:ProviderSpecificCopyImplAsync` — the target name comes from D-1
- E-2 `Source/LinqToDB/Internal/DataProvider/Ydb/YdbSqlBuilder.cs:BuildObjectName` — honours `escape`
- E-3 `Tests/Linq/DataProvider/YdbTests.cs`, `Tests/Linq/Update/BulkCopyTests.cs` — tests

## P7 Impact map

- Callers of `GetTableName(…)` in `Source/LinqToDB/Internal/DataProvider/*/…BulkCopy.cs` — the other providers already take the name from the options; Oracle builds it itself (`OracleBulkCopy.cs:98`) and honours table and schema — out-of-scope
- Existing YDB bulk copies whose target changes: `ProviderSpecific` is the YDB default, so every `BulkCopy` with a schema or database; in `Tests/`, `GetSchemaName` is null for YDB and `GetDatabaseName` is `local` — covered by E-1
- `YdbSqlBuilder.BuildObjectName` with `escape: true` (every statement) — same path as before — covered by E-2
- `escape: false` callers across `Source/LinqToDB` — `GetTableName(…, escaped: false)`, and the fake table of `MERGE`, which YDB doesn't have — covered by E-2
- `YdbBulkCopy` multiple-rows path — `BasicBulkCopy` builds the name from the options with escaping — out-of-scope
- Temporary tables — the name is the same as before; see U-4 — out-of-scope

## P8 Test obligations

- TO-1 `BulkCopyTargetFromOptions`: `TableName` × `SchemaName` × `DatabaseName`, each given or not, sync and async; rows are in the named table and the mapped one is empty — providers: YDB — proof: red→green, mutations `escaped-name`, `mapped-name-only`, `database-with-slash`
- TO-2 `BulkCopyTargetFromTable`: name and schema set on the table — providers: YDB — proof: red→green
- TO-4 `BulkCopyUnknownDatabase`: a database that doesn't exist is refused, not ignored — providers: YDB — proof: red→green, mutation `database-dropped`
- TO-3 `BulkCopyToTableFromOptions` for every `BulkCopyType` — providers: all direct — proof: red→green on YDB, characterization elsewhere

## P9 Verification gates

- G-01: pass, 2026-12-27, on `c6f6bb0e5` plus the diff — `BulkCopyTargetFromOptions` (TO-1), `BulkCopyTargetFromTable` (TO-2), `BulkCopyToTableFromOptions` (TO-3), `BulkCopyUnknownDatabase` (TO-4): 46 cases, 22 red on master (all YDB), all green with the fix (YDB, SQLite.MS, ClickHouse.Driver, SqlServer.2022, PostgreSQL.18). Mutations: `escaped-name` 21 red, `mapped-name-only` 14, `database-with-slash` 8, `database-dropped` 1. `test-diff-sweep.ps1` at `6f258e3a5`: 3 narrowed sets, each with its reason; every other count 0
- G-02: pass, 2026-12-27 - full CI green; baselines [linq2db.baselines#2473](https://github.com/linq2db/linq2db.baselines/pull/2473) read: 310 new files, none changed: the copy goes to the folder and table of the options, the mapped table is counted separately
- G-03: n/a — no public member added or changed
- G-04: n/a — no public member added or changed
- G-05: pass — Release build of `Tests/Linq` (net10.0) without warnings; the change uses no new API, other targets by CI
- G-06: pass — the diff touches only the lines of the edit-points; `style-sweep.ps1` at `6f258e3a5`: 0 findings
- G-07: pass — nothing under `Tests/Tests.Playground` changed
- G-08: pass — the fix changes `escape: false` in the YDB SQL builder only, proven by TO-1
- G-09: pass — `code-reviewer`, 2026-12-26: answered in P12 round 1

## P10 Adjudicated

- The connection string without a slash is proven by a probe only (U-3); the test configuration has one.
- When a provider that wasn't run locally fails TO-3 on CI, it is fixed here if the cause is small, else gated with an issue.

## P11 Amendments

_None._

## P12 Critic verdict

**Current verdict: weak**

**Round 1 (2026-12-26, `fable`) — weak.** The design held. Objections: the temporary table row was wrong (corrected, probed); no test could fail for `DatabaseName` (TO-4); the consumer census and Oracle's own name were missing (added); `ServerName` unstated (P3). The independent read of the diff raised the slash question behind U-3 and D-2.
