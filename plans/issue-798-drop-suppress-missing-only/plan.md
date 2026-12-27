# Work plan: issue-798-drop-suppress-missing-only — Drop / DropAsync suppress only a missing table

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-19, with the finished diff  ·  **Branch:** issue/798-drop-suppress-missing-only
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`LinqExtensions.Drop` (`Source/LinqToDB/LinqExtensions/LinqExtensions.cs:276`) and `DropAsync` (`:313`) wrap execution in `catch when (!throwExceptionIfNotExists) { }` and return 0. With `throwExceptionIfNotExists: false` a refused drop, a lost connection or a cancelled token is reported as success, and the table may still exist. The XML docs of both methods call this incorrect. #5463 (6.3.0) fixed the same defect in `DataExtensions.DropTable` / `DropTableAsync` and closed #798 without touching these two. KB entry: DI-0680.

## P2 Success criteria

- SC-1 `Drop(false)` and `DropAsync(false)` propagate an error raised while the command executes.  → TO-1, TO-2, TO-3
- SC-2 `DropAsync(false, token)` with a cancelled token does not swallow the cancellation error the driver raises.  → TO-4
- SC-3 `Drop(false)` and `DropAsync(false)` on a missing table still complete without an exception on every provider, and `true` still throws.  → TO-5, TO-6, TO-7
- SC-4 The same filter in `DataExtensions.DropTable` / `DropTableAsync` has tests that fail when it is widened back to a catch-all (A-2).  → TO-8, TO-9, TO-10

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
- E-4 `Tests/Linq/Update/DropTableTests.cs` — the tests of P8; TO-8..TO-10 added by A-2.
- E-5 `Tests/Linq/Linq/AsyncTests.cs:CancellableAsyncEnumerableTest` — `[NoBaselines]` (A-1).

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
- TO-8 `DropTable_Fail_OnExecution`: TO-1 for `DropTable`; reaches the filter at `QueryRunner.DropTable.cs`, which the early/late error pair does not (U-3) — providers: all, direct and remote — proof: characterization; the `false` arm must fail on a catch-all mutant of the sync filter
- TO-9 `DropTableAsync_Fail_OnExecution`: the async twin — providers: all, direct and remote — proof: characterization; the `false` arm must fail on a catch-all mutant of the async filter
- TO-10 `DropTableAsync_Canceled`: TO-4 for `DropTableAsync`, `[NoBaselines]` for the reason in A-1 — providers: all, direct and remote — proof: characterization; the `false` arm must fail on the async mutant

## P9 Verification gates

- G-01: pass — CI `test-all` on `6f4d8f6ec` (2026-12-19): GitHub run 50499756829 and the Azure `test-all` legs, all green. A-1: `DropAsync_Canceled` Release net10.0 on SQLite.MS, direct and remote, 4/4 on the tree before `552eaf22a`; `CancellableAsyncEnumerableTest` and the text-only `d5b7d6a48` were not run locally, and CI on `d5b7d6a48` (2026-12-20) passed: Azure build 27497 all legs, GitHub run 50633386039 all legs except `Lin b_ClickHouse`, which died at `Start the database` and ran no tests (setup fixed on master by #6716). A-2: TO-8 `DropTable_Fail_OnExecution`, TO-9 `DropTableAsync_Fail_OnExecution`, TO-10 `DropTableAsync_Canceled` passed locally on 2026-12-26 on `996d97dce` plus the tests (`worktree-probe-arms.ps1`, Testing, SQLite.MS and Access.LibRed.Mdb, direct and remote): head 28/28, `DropTable_Missing_Ignore` included; sync catch-all mutant 4 red, exactly the `false` arms of TO-8; async catch-all mutant 8 red, exactly the `false` arms of TO-9 and TO-10. CI on `6e671c01e` (2026-12-26) passed: Azure build 27809 and GitHub run 51923315763, all legs. `Lin b_ClickHouse` ran the main assembly on net11.0: 36364 total, 0 failed, 1361 skipped. The log names skipped and failed tests, not passed ones, and names neither `DropAsync_Canceled` nor `DropTableAsync_Canceled`; the leg wrote `DropTableTests` baselines for all three drivers, so both ran and passed there (inferred, no per-test line). Local result before CI: `worktree-test.ps1`, net10.0 Debug, the whole `DropTableTests` fixture, direct and remote (gRPC): SQLite.MS 58/58, SqlCe 51/51, Access.LibRed.Mdb 51/51, Access.Ace.OleDb 51/51, Access.Ace.Odbc 51/51. TO-1 `Drop_Fail_OnExecution`, TO-2 `DropAsync_Fail_OnExecution`, TO-3 `Drop_Fail_View` + `DropAsync_Fail_View`, TO-4 `DropAsync_Canceled`, TO-5 `Drop_Missing_Ignore`, TO-6 `DropAsync_Missing_Ignore`, TO-7 `Drop_Missing_Fail` + `DropAsync_Missing_Fail`. `test-diff-sweep.ps1` over the tree committed as `6f4d8f6ec`: narrowedSets 2 (both view tests, reason stated), every other category 0; `style-sweep.ps1`: 0.
- G-02: pass — linq2db.baselines#2431 at `b90e81fb4`: 474 added, 0 modified, 0 deleted, all from the new tests. One defect, the unstable `DropAsync_Canceled` files: A-1 stops their capture. After A-1, tip `be307a50c` (2026-12-20): still 474 added, 0 modified, 0 deleted. After A-2, tip `e1a534eaa` (2026-12-26): 758 added, 0 modified, 0 deleted; the earlier 474 are unchanged, and each of the 284 new files (TO-8, TO-9) is identical to the file of its `Drop` / `DropAsync` twin. TO-10 added none.
- G-03: pass — no public member added; the docs of `Drop` and `DropAsync` state the new contract, the `0` result included.
- G-04: n/a — release-time task, no shipped member removed or changed.
- G-05: pass — Release `LinqToDB.csproj` netstandard2.0 and Release `Tests/Linq/Tests.csproj` net10.0, 0 warnings, 0 errors; the latter again with the A-2 tests on `996d97dce` (2026-12-26), 0 / 0.
- G-06: pass — only the two methods, the moved helper and the fixture changed.
- G-07: pass — the temporary Playground link is removed.
- G-09: pass — `code-reviewer` read the uncommitted diff on `1db51060c`: no bug, one doc finding (the `0` result), fixed in `6f4d8f6ec` together with one test comment. Review round 1 (2026-12-20) read the whole diff directly, without a `code-reviewer` pass, and found NIT001; its fix, `552eaf22a` and `d5b7d6a48` (two attribute lines), was read by the same session. A-2 (three tests, no product code): read by the session that wrote it and by the round 3 critic on fable, no `code-reviewer` pass. covers: A-1..A-2

## P10 Adjudicated (M/L)

- The SQL Server pre-2016, Sybase and Firebird guards check and then drop, so a concurrent drop between the two now throws from `Drop(false)`. Accepted: `DropTable` has behaved this way since #5463, and the fix belongs to the SQL, not to this filter.
- Access OleDb and ODBC recognise a missing table by "does not exist" in the message (`AccessDmlService.cs:49-57`). Accepted: the matcher is shared with `DropTable` and is not changed here.

## P11 Amendments (M/L)

- **A-1 (2026-12-20, review round 1 NIT001, and sync merge `8c87cf66c`)** — `DropAsync_Canceled` (E-4) and `AsyncTests.CancellableAsyncEnumerableTest` (E-5) get `[NoBaselines]`, commits `552eaf22a` and `d5b7d6a48` (reason text corrected after critic round 2). With an already cancelled token, whether the SQL is logged depends on the driver and its pool. Firebird: FirebirdClient 10.3.4 `FbConnection.OpenAsync` passes the token to `ConnectAsync` only for a newly created connection (decompiled), and CI recorded the `True` arm and not the `False` arm on all four versions. PostgreSQL: Npgsql 10.0.3 returns an idle pooled connection without reading the token (decompiled by the critic), but CI recorded both arms on all 13 versions, so the dependency was not observed there. ClickHouse.Driver: no pool; 1.5.0 `OpenAsync` never reads the token and the SQL is always logged, 0.9.0 sends a request with the token and fails first (both decompiled). The user chose to mark the existing test too.
  - merge: `8c87cf66c` brings #6615, #6652 and #6697. Of the files P7 relies on, none changed; #6652 edits `InformixSqlBuilder.cs` for alias quoting only. The branch has no `[ActiveIssue]` gates.
  - re-derives: P6 (E-5), P7 (no new product consumer: only test attributes change), P8 TO-4 (assertion unchanged, only capture is off), P9 G-01, G-02, G-09. P3 "no baseline change for existing tests" still holds for content: 50 files stop being updated and go at the release reset (18 of `CancellableAsyncEnumerableTest` on baselines master, 32 of `DropAsync_Canceled` on `baselines/pr_6711`).
  - class: tests under `Tests/Linq` that pass an already cancelled token to a database call, searched `CancellationToken(true)`, `canceled: true` and `.Cancel()`. The two above are fixed. Read and left: `CreateTempTableTests.cs:222,289` (a setup `DropTable` on the same context opens the connection first), `CompileTestsAsync.cs:871` and `QueryBatchTests.cs:703` (SQLite only), `QueryBatchTests.cs:669` (asserts that nothing is sent). Read by the critic and left: `QueryBatchTests.cs:3767` (empty batch, SQLite), `:3995` (asserts that nothing is sent), `:4995` (cancelled mid-read), `:3825`, `InterceptorsTests.cs:3473`, `YdbTests.cs:175` and `GrpcDataContextTests.cs:139,166,244` (cancelled mid-run, not a database token, or stopped by the transport). `SignalRTransportTests.cs`: judged by test names and providers only.
  - conventions: `test-diff-sweep.ps1 -IncludeWorkingTree` on the tree committed as `552eaf22a`: narrowedSets 2 (both view tests, reason stated); chains 0, nestedChains 0, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0.

- **A-2 (2026-12-25, review by igor-tkachev on `d5b7d6a48`, SUG001, and sync merge `996d97dce`)** — `DropTableTests` (E-4) gets TO-8..TO-10. The review showed that the filters #5463 put in `DropTable` / `DropTableAsync` are reached by no test: widening them to a catch-all left every `DropTable*` test green on SQLite.MS and Access.LibRed.Mdb (the reviewer's run). By search, the only assertions on an exception from `DropTable` / `DropTableAsync` under `Tests/` are in this fixture: `DropTable_Missing_Fail` (`true` only) and the early/late pair (thrown before the `try`, U-3). This PR moves the helper those filters call, so the tests belong here. The approval of E-4's scope is void until the user approves these three tests. Difference from the suggested code: `DropTableAsync_Canceled` carries `[NoBaselines]`, as A-1 requires.
  - merge: `996d97dce` brings #6716, #6647, #6691, #6642, #6586, #6488 and #6585. None touches a file this PR changes. The branch has no `[ActiveIssue]` gates.
  - re-derives: P2 (SC-4), P6 (E-4), P8 (TO-8..TO-10), P9 G-01, G-02, G-09. P7: none - searched `IsTableNotFound(` across `Source/`, no product code changes.
  - class: suppression filters that ask `IsTableNotFound`, searched across `Source/`: four, `Drop`, `DropAsync`, `DropTable<T>.Query`, `DropTable<T>.QueryAsync`. The first two are covered by TO-1..TO-4, the last two by TO-8..TO-10.
  - conventions: `test-diff-sweep.ps1 -IncludeWorkingTree`: narrowedSets 2 (both view tests, reason stated); chains 0, nestedChains 0, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0.

## P12 Critic verdict (M/L)

**Current verdict: weak**

Round 1 (`plan-critic` on fable): **weak**. The design (D-1, E-1..E-3) survived; the objections were about the tests and unrecorded limits. It searched every `BuildDropTableStatement` override, every `IsTableNotFoundExceptionCore`, the DML service registration and remote wrapper, all `Drop` callers, and the cancellation tests.

- 1, 2 (cancellation: Oracle and Firebird special cases, no remote arm, SC-2 wording) — accepted; SC-2 and TO-4 rewritten.
- 3 (async arm lacks a missing-table failure and a real engine error) — accepted; TO-3 and TO-7 extended.
- 4 (suppression is witnessed only on Access and SqlCe) — accepted; G-01 runs both native Access drivers, LibRed and SqlCe.
- 5 (external providers) — accepted; P3.
- 6 (remote arms unprobed) — accepted; the first red run confirmed a setup error in them, now fixed.
- 7 (only the `false` arm is red→green) — accepted; P8.
- 8 (check-then-drop race, loose Access matcher) — recorded in P10.

The rewritten TO-3, TO-4 and TO-7 are not re-attacked.

**Round 2 (2026-12-20, A-1 only, at `552eaf22a`, `plan-critic` on fable) — weak**

The edit holds and loses no check; the objections were about wording stronger than its evidence.

- 1 (the pool mechanism is false for ClickHouse.Driver) — accepted after decompiling both versions; reason text reworded in `d5b7d6a48`, A-1 rewritten per provider.
- 2 (the `class:` line covered 9 of about 30 hits) — accepted; the rest are listed.
- 3 (stale files counted as 18) — accepted; 50.
- 4 (no baselines run after the fix) — accepted; stated in G-02.

not re-attacked: `d5b7d6a48` — answers objection 1, changes only the two reason strings.

**Round 3 (2026-12-25, A-2 only, at `refs/review/pr6711-fix` on `996d97dce`, `plan-critic` on fable) — weak**

No test, provider or transport was found where TO-8..TO-10 would be wrong; the objections are about evidence not recorded yet.

- 1 (no mutant run recorded, G-01 does not say what closes it) — accepted; G-01 names the results, the run is queued.
- 2 (no ClickHouse leg has run the cancellation tests on the current image) — accepted; required in G-01.
- 3 ("reached by no test" cites two providers only) — accepted; the search was re-run and is cited in A-2.
- 4 (stale "not committed" wording) — accepted; removed from G-01, the gates are updated when the runs report.
