# Work plan: issue-6327-fix-thread-pool-starvation — Run blocking concurrent tests on dedicated threads

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-18  ·  **Branch:** issue/6327-fix-thread-pool-starvation
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

ClickHouse CI legs fail at random with a timeout in a different async or remote test each time (#6327). Nine occurrences, 2026-10-20 to 2026-12-18, each took 18.3-19.3 s: Octonica `OperationCanceledException` (6) and MySqlConnector `Connect Timeout expired` (3). All nine are in the early `Common…` / `Compile…` part of the run.

Cause: the thread pool of the test process is starved. `CompileTests.ConcurrentTestWithOptmization` (`Tests/Linq/Linq/CompileTests.cs:206`) starts 100 bodies with `Task.Run` and blocks in `Task.WaitAll`. On `ClickHouse.Driver` every sync ADO.NET call is `…Async().GetAwaiter().GetResult()` (decompiled 1.5.0: `Open`, `ExecuteReader`, `ExecuteNonQuery`, `ExecuteScalar`), so each body holds a pool thread while it needs another one to finish. Async continuations of the other provider lanes do not run meanwhile, and their 15 s timeouts expire.

Measured with a standalone probe (4 CPUs, net11.0, the repo's driver versions, 2 rounds per arm): with 100 such bodies on the pool, MySqlConnector `OpenAsync` failed with `Connect Timeout expired` in both rounds, and an Octonica async query was cancelled in one round and delayed by minutes in the other, while sync Octonica queries on their own thread kept working (10,000+ per round, slowest 4.9 s). With the same 100 bodies on dedicated threads, every async call succeeded within 2.1 s.

Measured on master's test host (4 CPUs, net11.0, 2 rounds): while `ConcurrentTestWithOptmization("ClickHouse.Driver")` ran, an empty work item waited 49.4 s and 66.7 s for a pool thread, with more than 100 items pending. The test itself failed in both rounds (`HttpRequestException`, response ended prematurely).

Inferred, not shown: that `ConcurrentTestWithOptmization` was the test running during each CI failure. The logs do not record passing tests. The evidence is the measurement above and its position in the run.

## P2 Success criteria

- SC-1 A shared test helper runs N bodies concurrently without occupying thread-pool threads, runs each index exactly once, and reports every failure. Unmet if fewer than `min(count, maxThreads)` bodies can be inside the body at the same time, more than `maxThreads` threads are used, a body observes `Thread.CurrentThread.IsThreadPoolThread`, an index is missed or repeated, or a failure is lost.  → TO-1
- SC-2 While `ConcurrentTestWithOptmization("ClickHouse.Driver")` runs, a work item queued to the pool is served promptly. Unmet if the longest delay stays in seconds at 4 CPUs.  → TO-2
- SC-3 Each converted test still passes on every provider it ran on, with the same number of bodies.  → TO-3
- SC-4 The workers of `ConcurrentDistinctOverInheritanceAssociation` do not wait on pool threads. Unmet if a worker observes `Thread.CurrentThread.IsThreadPoolThread`.  → TO-4

## P3 Constraints & anti-goals (M/L)

- Test code only. No change under `Source/`, no baseline change, no provider set or gate changed.
- The converted tests keep their body count and their assertions. `SetTests`' worker stays async, so it covers the same query path.
- No `ThreadPool.SetMinThreads` and no raised timeouts: both only make the starvation survivable (`.claude/docs/testing.md` → *Converting a multi-threaded test to async*).
- `ConcurrentRunner` keeps its signature and behaviour.

## P4 Unknowns (M/L)

- U-1 Does the current NUnit test context (trace, baselines, `CustomTestContext`) reach a dedicated thread? Yes: `new Thread` captures the execution context, and `ConcurrentRunner` (`Tests/Base/TestBase.Concurrent.cs:49`) and `DataConnectionTests.MultipleConnectionsTest` already call `GetDataContext` on their own threads. — resolved-by scout
- U-2 Do 10 threads lower the concurrency the tests had? For a blocking driver yes: the pool starts at the CPU count (4 on the CI runner) but grows while blocked, and the probe measured 24 threads after 2 s. So the ClickHouse-only 30-body test passes `maxThreads: count` (D-1); the others keep the cap and P10 names where fewer run at once. For a driver that does not block on other pool work the claim that 10 is not fewer than before is reasoned, not measured. — resolved-by probe (ClickHouse.Driver only)
- U-4 Do the providers of `InsertFromConcurrentConnections` stand 10 connections released at once? `StartsWithTests` and `EndsWithTests` in the same fixture (`Tests/Linq/Linq/MultiThreadingTests.cs:50`, `:77`) already run 10 at once through `ConcurrentRunner` on every direct provider except Sybase, which the insert test excludes too. Concurrent writes on the file databases are not covered by that precedent, so TO-3 runs them locally. — resolved-by scout
- U-3 Does a remote (`.LinqService`) context still use the pool from a dedicated thread? Yes, one thread per call through `SafeAwaiter.Run` (`Source/LinqToDB/Internal/Async/SafeAwaiter.cs:15`), not two. Only `ConcurrentDistinctOverInheritanceAssociation` runs remote among the edited tests. — resolved-by scout

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — One small helper beside `ConcurrentRunner`

- **chosen:** `protected static void RunConcurrently(int count, Action<int> body, int maxThreads = 10)` in `Tests/Base/TestBase.Concurrent.cs`. It starts `min(count, maxThreads)` background threads, releases them together through a `Barrier`, lets them take indices from a shared counter, joins them, and throws an `AggregateException` with every failure. `ConcurrentInWithAnonymousKeysList` (30 bodies, ClickHouse only) passes `maxThreads: count`. Contract: `count` or `maxThreads` below 1 throws `ArgumentOutOfRangeException`; if a `Thread.Start` throws, that exception propagates and the threads already waiting at the `Barrier` are left as background threads, which do not keep the process alive; the XML doc says the body must block until its work is done (an `async` lambda would convert to `async void`; `MA0147` rejects that in Release).
- **rejected:** converting each test to `async` + `Task.WhenAll` — the sync API is what most of these tests cover, and `ClickHouse.Driver`'s sync path would no longer be exercised concurrently. Using `ConcurrentRunner` — it needs a `DataConnection`, a result and a check per parameter, and re-runs a failed query. Raising the pool minimum — hides the starvation. `[NonParallelizable]` — serialises the whole run around these tests and leaves them starving themselves.
- **why this:** the same shape was hand-rolled seven times, and #3450's test was already fixed on its own for the same reason (`Tests/Linq/Linq/ParameterTests.cs:1645`).
- **failure mode of the choice:** a new test can still hand-roll `Task.Run` + `Task.WaitAll`. Nothing enforces the helper; `testing.md` has to point to it.

### D-2 — `AggregateException`, always

- **chosen:** throw `AggregateException` even for one failure, as `Task.WaitAll` did.
- **rejected:** rethrowing a single failure as itself — a second failure shape for no gain, and every failure has to be reported anyway.
- **why this:** the converted tests fail the same way as before, so nothing that reacts to the failure (`[Retry(3)]` on `MergeFromConcurrentConnections` included) sees a different exception.
- **failure mode of the choice:** the report shows the failure one level down, as it does today.

### D-3 — `LongRunning` for `ConcurrentDistinctOverInheritanceAssociation`

- **chosen:** keep its semaphore gate and create its 10 tasks with `TaskCreationOptions.LongRunning`.
- **rejected:** the helper — the test opens its context before the gate so that only the queries race; the helper's common start comes before the context is opened and would weaken that.
- **why this:** smallest edit that takes the blocked waits off the pool.
- **failure mode of the choice:** the default scheduler gives a `LongRunning` task its own thread today, but documents it as a hint. The worker therefore asserts that it is not on a pool thread (TO-4).

## P6 Edit-points

- E-1 `Tests/Base/TestBase.Concurrent.cs:RunConcurrently` — new helper per D-1 and D-2, with an XML doc that says why the bodies must not run on the pool.
- E-2 `Tests/Linq/Linq/CompileTests.cs:ConcurrentTest1, ConcurrentTestWithOptmization, ConcurrentTest2, ConcurrentTest3` — bodies through `RunConcurrently(100, …)`.
- E-3 `Tests/Linq/Linq/SetTests.cs:ConcurrentInWithAnonymousKeysList` — 30 bodies on 30 threads through the helper; each blocks on the unchanged async worker with `GetAwaiter().GetResult()`. The `IsFaulted` loop goes, since the helper throws.
- E-4 `Tests/Linq/Linq/MultiThreadingTests.cs:InsertFromConcurrentConnections, MergeFromConcurrentConnections, ConcurrentDistinctOverInheritanceAssociation, RunConcurrentDistinctQuery` — the first two through the helper (20 bodies on 10 threads, 2 on 2), the third per D-3 with the pool-thread assertion in its worker, placed after `WaitOne` so that a failure does not upset the semaphore count.
- E-5 `Tests/Linq/Linq/EagerLoadingStrategyKeyedQueryTests.cs:KeyedQuery_ConcurrentExecutions_DoNotShareKeyState` — 8 workers through the helper; the test becomes sync, the failure queue and its assertion stay.
- E-6 `Tests/Linq/Infrastructure/RunConcurrentlyTests.cs` — new fixture for TO-1.

## P7 Impact map (M/L)

- `Tests/**` blocking waits on pool work — searched `Task\.WaitAll|Task\.WaitAny|new Task\(|\.Wait\(\)|LongRunning` and `Task\.Run\(|Parallel\.(For|ForEach|Invoke)|Task\.Factory\.StartNew|\.AsParallel\(` across `Tests/`; the sites that do blocking database work in bulk are the nine tests of E-2 to E-5 — covered by E-2
- `Tests/Linq/Linq/EagerLoadingStrategyKeyedQueryTests.cs:1918` — 8 pool workers run sync queries for 12 iterations each on SQL Server and PostgreSQL — covered by E-5
- `Tests/Linq/Extensions/QueryHintsTests.cs:70` — 10 async bodies that await their queries. Searched `SafeAwaiter\.Run|GetAwaiter\(\)\.GetResult` in `Source/LinqToDB/Remote`, `Tests/Model/Remote` and `Tests/Base/Remote`: on a remote context the sync `ToSqlQuery()` at `:85` and `:94` builds SQL locally after the first, cached configuration load (`RemoteDataContextBase.cs:247`). Not determined: whether the sync dispose of the context reaches a blocking client dispose (`RemoteDataContextBase.cs:605`, `TestSignalRDataContext.cs:246`, `:259`) — deferred: 10 short bodies that await their queries; converting it would stop covering the async path
- `Tests/Linq/DataProvider/YdbTests.cs:131` — 2 background DDL workers beside a main loop, for 5-60 s on the YDB lane; the helper has no background form — deferred: two threads do not exhaust the pool
- `Tests/Linq/Mapping/MappingSchemaTests.cs:525`, `:682`, `:717` and `Tests/Linq/Reflection/TypeAccessorTests.cs:170`, `:199` — no database and no I/O — deferred: the bodies need no other pool thread to finish, so the wait ends by itself
- `Tests/Linq/Linq/MultiThreadingTests.cs:545` (`Parallel.ForEach`) — searched its callers: `NoopProvider` only, no real I/O — out-of-scope
- `Tests/Linq/Infrastructure/BaselinesManagerTests.cs:34`, `Tests/Linq/Linq/QueryCacheEvictionTests.cs:251`, `Tests/Linq/Linq/CteTests.cs:3359`, `Tests/Linq/Data/RetryPolicyTest.cs:112` — no bulk of blocking driver calls — out-of-scope
- `Tests/Base/TestBase.cs:93` — comment names `InsertFromConcurrentConnections` as the reason for the trace lock; still true, since its bodies still run concurrently — out-of-scope
- Localized — searched `RunConcurrently|RunInParallel|RunOnThreads` across `Tests/`, no hits: the helper's name is free.
- Localized — searched `ActiveIssue(6327` across `Tests/`, no hits: no gate to remove.
- Open PRs #5900 and #6615 edit `CompileTests.cs` / `EagerLoadingStrategyKeyedQueryTests.cs` — searched their hunks for `ConcurrentTest|Task.Run|Task.WaitAll|DoNotShareKeyState|Task.WhenAll`, no hits — out-of-scope
- `.claude/docs/testing.md:405` — *Converting a multi-threaded test to async* describes the remote case only and does not know the helper, or a driver whose sync API blocks on async work — deferred: a corpus edit, made together with this plan's commit and not on this branch

## P8 Test obligations (M/L)

- TO-1 `RunConcurrentlyTests`: (a) 25 bodies over 10 threads run each index exactly once, none on a pool thread, on no more than 10 distinct threads; (b) for count 2, count 10, and count 30 with `maxThreads: 30`, every body signals a `CountdownEvent` of that size and waits for it, with one 30 s limit for the whole test, so all of them have to be inside the body at once; (c) 6 bodies on `maxThreads: 2` of which the first 3 fail surface as one `AggregateException` holding all 3, and all 6 ran; (d) count 0 and `maxThreads` 0 throw `ArgumentOutOfRangeException` — providers: none — proof: red→green (the helper does not exist on master; mutations to record: bodies through `Task.Run` turn (a) red, one thread per body turns (a) red, a single thread turns (b) red, a fixed cap of 10 turns the 30 case of (b) red, a thread that ends at its first failure turns (c) red)
- TO-2 Uncommitted probe beside `ConcurrentTestWithOptmization`: from its own thread, queue an empty work item to the pool every 100 ms while the test runs and record the longest delay, at `DOTNET_PROCESSOR_COUNT=4`, on master's version and on the branch's — providers: ClickHouse.Driver — proof: red→green
- TO-3 The edited tests pass: `CompileTests` ×4, `ConcurrentInWithAnonymousKeysList`, `InsertFromConcurrentConnections`, `MergeFromConcurrentConnections`, `ConcurrentDistinctOverInheritanceAssociation`, `KeyedQuery_ConcurrentExecutions_DoNotShareKeyState` — providers: SQLite.MS, ClickHouse.Driver, ClickHouse.MySql, PostgreSQL.17 locally (17 instead of the planned 16, whose server another session may be using), plus SqlCe and Access.LibRed.Accdb for `InsertFromConcurrentConnections`, the rest in CI — proof: characterization
- TO-4 `ConcurrentDistinctOverInheritanceAssociation` asserts in its worker that it is not on a pool thread — providers: SQLite.MS, SQLite.MS.LinqService — proof: red→green (red when the assertion is added before `LongRunning`)

## P9 Verification gates

- G-01: pass — local runs on net11.0, `-c Testing`, 2026-12-19. `test-diff-sweep.ps1` at `ef00a90ce`: shouldlyThrowAssertions 1 (`RunConcurrentlyTests.cs:71`, the test needs the exception object), chains 0, nestedChains 0, narrowedSets 0, narrowedWithoutReason 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, unanchoredAssertionGates 0, limitationGates 0, throwsGates 0, every other category 0.
  - TO-1: `RunConcurrentlyTests` 6/6 (`RunsEveryIndexOnceOffThePool`, `RunsBodiesAtTheSameTime` 2 / 10 / 30, `ReportsEveryFailureAndRunsTheRest`, `RejectsCountsBelowOne`). Mutations: bodies on the pool → `RunsEveryIndexOnceOffThePool` and the 30 case red; one thread → all three `RunsBodiesAtTheSameTime` cases red; one thread per body → `RunsEveryIndexOnceOffThePool` red; fixed cap of 10 → the 30 case red; a thread that ends at its first failure → `ReportsEveryFailureAndRunsTheRest` red.
  - TO-2: longest wait of an empty work item for a pool thread while `ConcurrentTestWithOptmization("ClickHouse.Driver")` ran, 4 CPUs, 2 rounds: master 49.370 s and 66.691 s, test failed in both; branch 0.020 s and 0.094 s, test passed in both (4.2 s and 3.5 s).
  - TO-3: SQLite.MS 14/14, ClickHouse.Driver 7/7, ClickHouse.MySql 7/7, PostgreSQL.17 8/8, SqlCe 3/3, Access.LibRed.Accdb 3/3 (totals include `CreateDatabase`). `MergeFromConcurrentConnections` ran on PostgreSQL.17 only; its data source has no SQLite or ClickHouse. SQL Server and the other providers: CI.
  - TO-4: `ConcurrentDistinctOverInheritanceAssociation` passes on SQLite.MS and SQLite.MS.LinqService; red on both without `LongRunning`.
- G-02: n/a — every converted test is under `[NoBaselines]`, on the test or on its fixture (`MultiThreadingTests.cs:28`); `linq2db.baselines` master has no file for the insert and merge tests.
- G-06: pass — `git diff` read in full; only the converted tests and the helper changed. Two one-line chains inside rewritten bodies were split.
- G-07: pass — `git status` shows no file under `Tests/Tests.Playground/`.
- G-09: pass — `code-reviewer` on fable read a snapshot of the uncommitted diff (2026-12-18). One likely Release break (`MA0154` on `<c>async</c>`), a slow red in TO-1 (b) and a padding nit, all fixed; no finding on the helper's logic or the converted tests. Release builds pass: `Tests/Base` on net462, `Tests/Linq` on net10.0.

## P10 Adjudicated (M/L)

- `ConcurrentTest1`, `ConcurrentTestWithOptmization`, `ConcurrentTest2` and `ConcurrentTest3` run at most 10 of their 100 bodies at once, where `Task.Run` had no explicit cap. Reason: 100 threads at once cost stack memory on the x86 legs and 100 connections at once on ClickHouse; 10 is the cap `ConcurrentRunner` uses. Fewer run at once than before only on ClickHouse.Driver, in `ConcurrentTestWithOptmization` and `InsertFromConcurrentConnections` (20 bodies, 10 at once).
- No test shows that the threads are released together. Reason: it is a timing property, and a check for it would be flaky; TO-1 (b) shows that they run at the same time.
- TO-2 is not committed as a test. Reason: it asserts a time, and timing assertions are themselves flaky on a busy runner.

## P11 Amendments (M/L)

- **A-1** (2026-12-20): sync merge `b8b7229cd` (#6615, #6652, #6697). No edit-point changed. Of the files P7 names, only `EagerLoadingStrategyKeyedQueryTests.cs` changed, and it has no new blocking pool work. The branch gates on no issue, and the merge brought no gate for #6327. P7's `QueryHintsTests` row: the sync dispose of a remote context only closes it and never reaches the blocking client dispose; the deferral stands.

## P12 Critic verdict (M/L)

- Round 1 (fable, 2026-12-18): **weak**. Searched `Tests/` independently for blocking waits on pool work, including `Tests/EntityFrameworkCore`, and found no missed site. Objections and what changed:
  1. Nothing could fail if the helper ran bodies one at a time, and the thread cap was unpinned → SC-1, TO-1 (b) and the recorded mutations.
  2. D-3 had no obligation, and no remote context was listed → SC-4, TO-4, the assertion in E-4.
  3. U-2 was labelled as measured while the probe's figure contradicts it for a blocking driver → U-2 rewritten, `maxThreads: count` for the 20- and 30-body tests (the 20-body one went back to 10 in round 2), the remaining drop named in P10.
  4. D-2's reason did not apply to the test it cited → reason replaced.
  5. Contract gaps: count below 1, a failed thread start, `async` lambdas → D-1.
  6. `QueryHintsTests` was excluded without a search on its remote arm → P7 row rewritten.
- Round 2 (fable, 2026-12-18, delta): **weak**, nothing refuted; TO-1 (a), (b) and TO-4 confirmed as real reds without a flake path. Objections and what changed:
  1. A helper that ignores a larger `maxThreads` passed → TO-1 (b) with 30 on 30.
  2. 20 simultaneous inserts were new behaviour on every provider → back to the default 10, U-4, SqlCe and Access.LibRed in TO-3.
  3. The `QueryHintsTests` row overstated its search → wider search, the undetermined part named.
  4. The mutation for TO-1 (c) was ambiguous → more failures than threads.
  5. The common release is not pinned by any test, which round 1's item 1 left out → P10.
  6. U-2's label → narrowed to ClickHouse.Driver.
  - Not re-attacked: A-1. It records the sync merge and changes no edit-point or mechanism.
  - Not re-attacked: the rows changed by round 2 (U-2, U-4, D-1's `maxThreads` sentence, E-4, the `QueryHintsTests` row, TO-1 (b) and (c), TO-3, P10).
