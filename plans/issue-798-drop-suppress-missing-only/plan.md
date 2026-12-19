# Work plan: issue-798-drop-suppress-missing-only — Drop / DropAsync suppress only a missing table

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-19, with the finished diff  ·  **Branch:** issue/798-drop-suppress-missing-only
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`LinqExtensions.Drop` (`Source/LinqToDB/LinqExtensions/LinqExtensions.cs:276`) and `DropAsync` (`:313`) wrap execution in `catch when (!throwExceptionIfNotExists) { }` and return 0. With `throwExceptionIfNotExists: false` a refused drop, a lost connection or a cancelled token is reported as success, and the table may still exist. The XML docs of both methods call this incorrect. #5463 (6.3.0) fixed the same defect in `DataExtensions.DropTable` / `DropTableAsync` and closed #798 without touching these two. KB entry: DI-0680.

## P2 Success criteria

- SC-1 `Drop(false)` and `DropAsync(false)` propagate an error raised while the command executes.  → TO-1, TO-2, TO-3
- SC-2 `DropAsync(false, token)` with a cancelled token does not swallow the cancellation error the driver raises.  → TO-4
- SC-3 `Drop(false)` and `DropAsync(false)` on a missing table still complete without an exception on every provider, and `true` still throws.  → TO-5, TO-6, TO-7

## P3 Constraints & anti-goals (M/L)

- No signature change, no new public API, no generated-SQL change, no baseline change for existing tests.
- `DataExtensions.DropTable` / `DropTableAsync` keep their behaviour.
- User-visible delta vs master: code that relied on `Drop(false)` / `DropAsync(false)` hiding errors other than a missing table starts to throw.
- Same delta for an external provider that keeps the default `BasicDmlService` and the base `BuildDropTableStatement`: neither recognises a missing table, so `Drop(false)` on one starts to throw, as `DropTable` does since #5463.

## P4 Unknowns (M/L)

- U-1 Do the new tests fail on unfixed code for the predicted reason (no exception thrown)? — resolved-by probe: on unfixed code the 10 `false` arms of TO-1..TO-4 fail on SQLite.MS, direct and remote, each with "no exception thrown"; the other 29 cases of that run pass. The direct arms of TO-1, TO-2 and TO-4 also fail on Access.LibRed.Mdb.
- U-2 Does every provider whose `IsTableNotFoundExceptionCore` returns false guard the missing table in SQL on the `Drop` path? — resolved-by scout: `DropBuilder.cs:38` sets the same `TableOptions.DropIfExists` flag on the same `SqlDropTableStatement` as `QueryRunner.DropTable.cs:89`, and all 14 `BuildDropTableStatement` implementations other than the base one read it (see P7).
- U-3 Is the early/late error pair in `DropTableTests` blind to the defect? — resolved-by scout: both throw from `UseOnEntityDescriptorCreated`, which runs while `GetTable` builds the descriptor, before the `try` block.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — filter with the existing missing-table check

- **chosen:** `catch (Exception ex) when (!throwExceptionIfNotExists && QueryRunner.IsTableNotFound(target.DataContext, ex))`, with the helper moved from `QueryRunner.DropTable<T>` to `QueryRunner`.
- **rejected:** delegating `Drop` to `QueryRunner.DropTable<T>.Query` — it returns no row count, and `Drop` documents one; it would also skip the query builder that resolves table-modifying calls such as `TagQuery`.
- **rejected:** a second copy of the helper in `LinqExtensions` — two definitions of "missing table" would drift.
- **why this:** both public entry points then answer "is this a missing table" with one function.
- **failure mode of the choice:** a provider that neither guards in SQL nor recognises its own error throws for a missing table; TO-5 and TO-6 catch it for in-tree providers only (P3 covers external ones).

## P6 Edit-points

- E-1 `Source/LinqToDB/LinqExtensions/LinqExtensions.cs:Drop` — narrow the catch filter, rewrite the parameter doc.
- E-2 `Source/LinqToDB/LinqExtensions/LinqExtensions.cs:DropAsync` — same as E-1.
- E-3 `Source/LinqToDB/Internal/Linq/QueryRunner.DropTable.cs:IsTableNotFound` — move out of the generic nested class so `LinqExtensions` can call it.
- E-4 `Tests/Linq/Update/DropTableTests.cs` — the tests of P8.

## P7 Impact map (M/L)

- `Source/LinqToDB/Internal/Linq/QueryRunner.DropTable.cs:34,58` — the only callers of the moved helper; searched `IsTableNotFound` across `Source/` — covered by E-3
- `Source/LinqToDB/Internal/SqlProvider/BasicSqlBuilder.cs:1615` `BuildDropTableStatementIfExists` — emits `IF EXISTS` for SQLite, PostgreSQL, Informix, ClickHouse, YDB and SQL Server 2016+; searched `BuildDropTableStatement` across `Source/` — out-of-scope
- `MySqlSqlBuilder.cs:475`, `DuckDBSqlBuilder.cs:283` (`IF EXISTS`), `SqlServerSqlBuilder.cs:317`, `SybaseSqlBuilder.cs:335` (`OBJECT_ID` check), `DB2SqlBuilderBase.cs:324`, `SapHanaSqlBuilder.cs:51`, `OracleSqlBuilderBase.cs:334`, `FirebirdSqlBuilder.cs:312` (guarded block) — out-of-scope
- `AccessDmlService.cs:44`, `SqlCeDmlService.cs:45` — plain `DROP TABLE` from the base builder, missing table recognised from the exception — covered by E-1
- `OracleSqlBuilderBase.cs:319` — the temporary-table truncate added by #5463 sits in the shared SQL builder, so the `Drop` path already gets it — out-of-scope
- `Source/LinqToDB/Remote/RemoteDataContextBase.cs:225` — the remote context forwards the check to the provider's service, as `DropTable` already relies on — covered by E-1
- `Source/LinqToDB/TempTable.cs:846,861` — disposes through `DropTable`, not `Drop` — out-of-scope
- `Tests/Linq/Linq/ParameterTests.Naming.cs:191-193,230-232` — the only other `Drop(false)` callers in the repo; searched `.Drop(` and `.DropAsync(` across `Source/` and `Tests/`; PostgreSQL 9.5+ and SQL Server 2008+, both guarded in SQL — out-of-scope
- `Tests/Linq/Linq/CachingTests.cs:1436` — `tb.Drop(default)` inside an expression run through `provider.Execute`, so it never reaches the changed `catch`; searched `.Drop(` across `Tests/` — out-of-scope
- `docs/source/documentation/release-notes/6.3.0.md:36` — describes `DropTable` only and stays correct; searched `throwExceptionIfNotExists` across `docs/source` — out-of-scope

## P8 Test obligations (M/L)

- TO-1 `Drop_Fail_OnExecution`: a server-side interceptor throws from `ExecuteNonQuery`; the error reaches the caller. The `false` arm is red→green, the `true` arm is characterization — providers: all, direct and remote — proof: red→green
- TO-2 `DropAsync_Fail_OnExecution`: the same through `ExecuteNonQueryAsync`, same split by arm — providers: all, direct and remote — proof: red→green
- TO-3 `Drop_Fail_View`, `DropAsync_Fail_View`: SQLite itself refuses `DROP TABLE IF EXISTS` on a view; a real engine error, same split by arm — providers: AllSQLite, direct and remote — proof: red→green
- TO-4 `DropAsync_Canceled`: a token cancelled before the call, with the Oracle and Firebird handling of `AsyncTests.CancellableAsyncEnumerableTest`, same split by arm — providers: all, direct and remote — proof: red→green
- TO-5 `Drop_Missing_Ignore` (existing) stays green; on Access and SqlCe it is the only witness of the suppression clause — providers: all, direct and remote — proof: characterization
- TO-6 `DropAsync_Missing_Ignore`: the async twin, which had no test — providers: all, direct and remote — proof: characterization
- TO-7 `Drop_Missing_Fail` (existing) and `DropAsync_Missing_Fail` (new): `true` still throws for a missing table — providers: all, direct and remote — proof: characterization

## P9 Verification gates

- G-01: blocked — CI has not run: every provider not listed here, net462 / WCF and net11.0 are unverified. Local result: `worktree-test.ps1`, net10.0 Debug, the whole `DropTableTests` fixture, direct and remote (gRPC): SQLite.MS 58/58, SqlCe 51/51, Access.LibRed.Mdb 51/51, Access.Ace.OleDb 51/51, Access.Ace.Odbc 51/51. TO-1 `Drop_Fail_OnExecution`, TO-2 `DropAsync_Fail_OnExecution`, TO-3 `Drop_Fail_View` + `DropAsync_Fail_View`, TO-4 `DropAsync_Canceled`, TO-5 `Drop_Missing_Ignore`, TO-6 `DropAsync_Missing_Ignore`, TO-7 `Drop_Missing_Fail` + `DropAsync_Missing_Fail`. `test-diff-sweep.ps1` over the tree committed as `6f4d8f6ec`: narrowedSets 2 (both view tests, reason stated), every other category 0; `style-sweep.ps1`: 0.
- G-02: skipped — no existing SQL changes; the baselines of the new tests are unverified until CI captures them.
- G-03: pass — no public member added; the docs of `Drop` and `DropAsync` state the new contract, the `0` result included.
- G-04: n/a — release-time task, no shipped member removed or changed.
- G-05: pass — Release `LinqToDB.csproj` netstandard2.0 and Release `Tests/Linq/Tests.csproj` net10.0, 0 warnings, 0 errors.
- G-06: pass — only the two methods, the moved helper and the fixture changed.
- G-07: pass — the temporary Playground link is removed.
- G-09: pass — `code-reviewer` read the uncommitted diff on `1db51060c`: no bug, one doc finding (the `0` result), fixed in `6f4d8f6ec` together with one test comment. covers: none

## P10 Adjudicated (M/L)

- The SQL Server pre-2016, Sybase and Firebird guards check and then drop, so a concurrent drop between the two now throws from `Drop(false)`. Accepted: `DropTable` has behaved this way since #5463, and the fix belongs to the SQL, not to this filter.
- Access OleDb and ODBC recognise a missing table by "does not exist" in the message (`AccessDmlService.cs:49-57`). Accepted: the matcher is shared with `DropTable` and is not changed here.

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

Round 1 (`plan-critic` on fable): **weak**. The design (D-1, E-1..E-3) survived; the objections were about the tests and unrecorded limits. It searched every `BuildDropTableStatement` override, every `IsTableNotFoundExceptionCore`, the DML service registration and remote wrapper, all `Drop` callers, and the cancellation tests.

- 1, 2 (cancellation: Oracle and Firebird special cases, no remote arm, SC-2 wording) — accepted; SC-2 and TO-4 rewritten.
- 3 (async arm lacks a missing-table failure and a real engine error) — accepted; TO-3 and TO-7 extended.
- 4 (suppression is witnessed only on Access and SqlCe) — accepted; G-01 runs both native Access drivers, LibRed and SqlCe.
- 5 (external providers) — accepted; P3.
- 6 (remote arms unprobed) — accepted; the first red run confirmed a setup error in them, now fixed.
- 7 (only the `false` arm is red→green) — accepted; P8.
- 8 (check-then-drop race, loose Access matcher) — recorded in P10.

The rewritten TO-3, TO-4 and TO-7 are not re-attacked.
