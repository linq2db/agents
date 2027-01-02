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

**User-visible deltas vs master:**

- A provider-specific YDB copy writes to the table, schema and database of the options or of the table, not to the mapped table (D-1, D-2, A-1).
- A YDB database name given with a leading slash renders with one slash in SQL instead of two (D-2).
- A provider-specific copy that names a database which doesn't exist now throws (D-2).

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

- **chosen:** `BuildObjectName` trims slashes from the database name; `YdbBulkCopy` removes the connection's own database from the front of the path, then puts it back as the connection string spells it (A-1)
- **rejected:** pass the full path with a leading slash — fails for a connection string without the slash (U-3); pass the relative path and let the driver add the database — the driver skips that when the path starts with the text of the database, so `local/t` or `localities` is misread for `Database=local` (A-1)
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
- (A-1) `YdbProviderAdapter.BeginBulkCopy` — one caller, `YdbBulkCopy.cs:ProviderSpecificCopyImplAsync` (searched `BeginBulkCopy`, `BeginBulkUpsertImport` in `Source/`) — covered by E-1
- (A-1) the text traced for the copy — unchanged, so no baseline moves — covered by E-1

## P8 Test obligations

- TO-1 `BulkCopyTargetFromOptions`: `TableName` × `SchemaName` × `DatabaseName`, each given or not, sync and async; rows are in the named table and the mapped one is empty — providers: YDB — proof: red→green, mutations `escaped-name`, `mapped-name-only`, `database-with-slash`
- TO-2 `BulkCopyTargetFromTable`: name and schema set on the table — providers: YDB — proof: red→green
- TO-4 `BulkCopyUnknownDatabase`: a database that doesn't exist is refused, not ignored — providers: YDB — proof: red→green, mutation `database-dropped`
- TO-5 (A-1) `BulkCopyTargetNamedLikeDatabase`: connection string with `local` and `/local`, table `localBulkCopyTarget` in the root and in the folder `local`, `DatabaseName` given or not — providers: YDB — proof: red→green for `local`, characterization for `/local`
- TO-3 `BulkCopyToTableFromOptions` for every `BulkCopyType` — providers: all direct — proof: red→green on YDB, characterization elsewhere

## P9 Verification gates

- G-01: pass, 2026-12-27, on `c6f6bb0e5` plus the diff — `BulkCopyTargetFromOptions` (TO-1), `BulkCopyTargetFromTable` (TO-2), `BulkCopyToTableFromOptions` (TO-3), `BulkCopyUnknownDatabase` (TO-4): 46 cases, 22 red on master (all YDB), all green with the fix (YDB, SQLite.MS, ClickHouse.Driver, SqlServer.2022, PostgreSQL.18). Mutations: `escaped-name` 21 red, `mapped-name-only` 14, `database-with-slash` 8, `database-dropped` 1. `test-diff-sweep.ps1` at `6f258e3a5`: 3 narrowed sets, each with its reason; every other count 0. TO-5: pass, 2027-01-02, on `efeb3e57c` without and with the fix, YDB, the tests of TO-1 to TO-5 and `CreateDatabase`: 38 cases, 4 red without the fix (`BulkCopyTargetNamedLikeDatabase` with `local`), all green with it. `1aebf5bb2` differs from the tested tree only in test comments
- G-02: pass, 2026-12-27 - full CI green; baselines [linq2db.baselines#2473](https://github.com/linq2db/linq2db.baselines/pull/2473) read: 310 new files, none changed: the copy goes to the folder and table of the options, the mapped table is counted separately
- G-03: n/a — no public member added or changed
- G-04: n/a — no public member added or changed
- G-05: pass — Release build of `Tests/Linq` (net10.0) without warnings; the change uses no new API, other targets by CI. A-1, 2027-01-02: Release build of `LinqToDB.csproj` for all its targets after the merge, product code identical to `1aebf5bb2`, 0 errors
- G-06: pass — the diff touches only the lines of the edit-points; `style-sweep.ps1` at `6f258e3a5`: 0 findings
- G-07: pass — nothing under `Tests/Tests.Playground` changed
- G-08: pass — the fix changes `escape: false` in the YDB SQL builder only, proven by TO-1
- G-09: pass — `code-reviewer`, 2026-12-26: answered in P12 round 1. A-1: adversarial read (`plan-critic`, `fable`) of the uncommitted fix on `efeb3e57c`, 2027-01-02, see P12 round 2; the `DatabaseName` values and the comment edits came after it
- G-10: pass, 2027-01-02, at `1aebf5bb2` — description compared with the diff: the sentence about the driver corrected, `BulkCopyTargetNamedLikeDatabase` added with its measured counts, the mutation sentence limited to the state before A-1

## P10 Adjudicated

- An empty or root database in the connection string (`Database=` or `Database=/`) gives the path `/t`, where master sent `t`. Reasoned, unprobed: such a connection names no database, and the driver's default is `/local` (A-1).
- The arm that passes a path into another database unchanged has no test that fails without it: it only matters for a database whose name starts with the connection's, and the test server has one database (A-1).
- When a provider that wasn't run locally fails TO-3 on CI, it is fixed here if the cause is small, else gated with an issue.

## P11 Amendments

### A-1 — 2027-01-02 — the path always carries the connection's database (review finding MIN001)

The driver (0.38.0, `YdbConnection.BeginBulkUpsertImport`) adds the database only when `name.StartsWith(database)` is false, without looking for a path separator. With `Database=local` in the connection string, measured on YDB with the CI build of `6f258e3a5`: a copy into the folder `local` wrote its rows to the root table of the same name without an error, and a copy into a table whose name starts with `local` threw `SchemeError`. With `Database=/local` both were right.

`YdbBulkCopy` now puts the database in front of a relative path itself, spelled as in the connection string, so the driver's test is always true. A path into another database still starts with a slash and is passed as before. The traced text keeps the relative path. New test `BulkCopyTargetNamedLikeDatabase` (TO-5). Implemented in `1aebf5bb2`.

re-derives: SC-1, SC-2, U-3, D-2, E-1, P7 (A-1 rows), TO-5, P10

conventions: Test layout rules read after the test was written. Four comments were then moved into the test bodies, which was wrong: they are the reasons for the narrowed provider sets, and the layout sweep reported all four. They are back above the tests. `test-diff-sweep.ps1` at `1aebf5bb2`: 4 narrowed sets, each with its reason, every other count 0

### A-2 — 2027-01-02 — merge of master `efeb3e57c`

Conflict-free. Of the files the PR changes or its tests exercise, it changed `BasicBulkCopy.cs` and `MultipleRowsHelper.cs` (#6836, the batch text of the multiple-rows copy; `GetTableName` and its call in `MultipleRowsHelper.cs:24` are not in its diff) and added tests to `BulkCopyTests.cs`. #6724 added `TranslateRight` to `YdbMemberTranslator.cs`, unrelated. #6755 raised the .NET Framework target to net47. TO-3 was run again after the merge on YDB only; the other providers and G-02 rest on the CI run of `1aebf5bb2`. The PR adds no `[ActiveIssue]` gate.

re-derives: none - searched the merge's changes to `BasicBulkCopy.cs`, `MultipleRowsHelper.cs`, `Ydb/`, `Tests/Base` and the two test files

## P12 Critic verdict

**Current verdict: weak**

**Round 3 (2027-01-02, `fable`, A-2, the merge `efeb3e57c`) — weak.** Conflict-free confirmed; nothing in the 14 merged commits changes D-1, D-2 or TO-1 to TO-5. Answered: A-2 left out `MultipleRowsHelper.cs` (#6836), `YdbMemberTranslator.cs` (#6724) and the net47 change (#6755), and did not say which results are older than the merge (A-2, G-05).

**Round 2 (2027-01-02, `fable`, A-1 and its diff on `efeb3e57c`) — weak.** No input found for which the fix reaches another table than the SQL statement. Answered: P10 still said that the connection string without a slash has no test (rewritten); TO-5 had no `DatabaseName` (added); the empty database and the untested other-database arm were unstated (P10). Committed as `1aebf5bb2`; not re-attacked in it: the `DatabaseName` values of TO-5 and the test comments.

**Round 1 (2026-12-26, `fable`) — weak.** The design held. Objections: the temporary table row was wrong (corrected, probed); no test could fail for `DatabaseName` (TO-4); the consumer census and Oracle's own name were missing (added); `ServerName` unstated (P3). The independent read of the diff raised the slash question behind U-3 and D-2.
