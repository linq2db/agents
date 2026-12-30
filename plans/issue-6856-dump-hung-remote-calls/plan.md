# Work plan: issue-6856-dump-hung-remote-calls — Dump the process when a remote test call hangs, and keep the dump in CI

**Tier:** L  ·  **Status:** parked  ·  **Approved-at:** 2026-12-27  ·  **Branch:** issue/6856-dump-hung-remote-calls
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

[#6856](https://github.com/linq2db/linq2db/issues/6856) reports `BigSource("SqlServer.2016.LinqService")` failing on CI with "The request was canceled due to the configured HttpClient.Timeout of 100 seconds elapsing" and blames a slow MERGE. The CI logs say otherwise: a remote call sometimes never gets an answer, and the 100 s client timeout is what ends the wait.

- Five hits found: Azure builds 27605 (SQL Server 2016), 27616 (2016 and 2012), 27866 (2008), 27891 (2008). A sixth, GitHub run 46055153070 (DB2), was withdrawn on 2026-12-29: that run tested the branch `tmp/ci-test`, whose SQL optimizer recursed without end, and tests on direct contexts were stuck with it. `BigSource` is only two of them. All ran in the .NET 11 main suite through the gRPC client.
- Four stop on the first `DELETE` of `MergeTests.PrepareData`, one on an `INSERT` the server trace shows finished in 11 ms. The client's stack is `Http2Stream.ReadResponseHeadersAsync`: the request was sent and no response headers came back.
- On Azure one test was active when it happened, and the rest of the run passed after the cancel.
- Not a SQL lock: a blocked `DELETE` ends at 31-33 s with the SQL command timeout, on both SQL Server clients (measured).
- It does not reproduce locally: 5,344 gRPC calls with SQL, 173,967 transport-only calls, and 1,734 xUpdate tests on 2 CPUs with no hang.

So the cause can only be read from the hung process, and today nothing records its state. The 5-minute `--hangdump` never fires (the client gives up at 100 s), and no CI leg publishes dumps anyway: only `*.trx` files are kept.

Falsifiable form: make a remote test server stay silent for more than 100 s; the test fails, and no file describing the process exists afterwards.

## P2 Success criteria

- SC-1 A gRPC or HTTP test call with no response headers after 90 s produces one dump file of the test process in the run's `--results-directory`, and the test output names the file and says that every test is frozen meanwhile. The size and the duration are printed after the dump, best effort (P10).  → TO-1, TO-5, TO-7
- SC-2 The handler never cancels a call, never throws and never changes an answer: the call still ends at the unchanged 100 s timeout with the same exception (or as soon as the process runs again, when writing the dump took longer than the 10 s left).  → TO-2, TO-7, TO-12
- SC-3 A call that is answered in time writes nothing, and a client writes at most one dump per process.  → TO-3, TO-4
- SC-4 A failed dump never changes a test's result.  → TO-6
- SC-5 The dump shows where the call stopped: managed heap, both HTTP/2 stream tables and the async continuations can be read.  → TO-7
- SC-6 A dump under `TestResults` becomes a downloadable artifact on every Azure and GitHub leg that runs the provider suites, also when the test step failed or the leg was cancelled; a leg with no dump publishes nothing and stays green.  → TO-8, TO-9
- SC-7 The relative `--results-directory TestResults` that Azure passes resolves to the leg's folder, not to the binaries folder the leg deletes.  → TO-7, TO-10

## P3 Constraints & anti-goals (M/L)

- The client timeout stays 100 s (user's decision). No retry, no longer timeout: a hit must stay one red test.
- No product code changes (`Source/**`), no SQL or baseline changes.
- WCF (.NET Framework, 10-minute timeouts) and SignalR (no client timeout) are not changed. Their hangs already reach the 5-minute `--hangdump`, whose file this change starts to publish.
- No dump without a `--results-directory`: a debugging session or a bare IDE run must not drop hundreds of megabytes on disk.
- No secrets in a public artifact: see U-6.
- The existing sharing of one `HttpClient` per transport ([#6010](https://github.com/linq2db/linq2db/pull/6010)) stays.

## P4 Unknowns (M/L)

- U-1 Can a .NET 11 process dump itself while the call is pending? — resolved-by probe: `DiagnosticsClient(Environment.ProcessId).WriteDump(…)` from a timer callback wrote the file while a gRPC call was pending, and the call then completed normally.
- U-2 Does the dump show the hang? — resolved-by probe: ClrMD 4.2.751201 read it: heap walkable, 41 threads, `Http2Connection+Http2Stream`, Kestrel's `Http2Stream`, `GrpcCall<…>` and the runtime-async `Continuation_*` objects are present. ClrMD 3.1 refuses .NET 11 dumps, so a reader needs 4.2+ or a current `dotnet-dump`.
- U-11 Is the hang the thread-pool starvation that #6709 removed? — resolved-by logs, not supported: in all five hits the hung test was the only active one, the count of finished tests stood still, and the call ended after 100.01 to 100.07 s, while a starved pool would delay the timer. The 100-body test of #6709 runs on SQLite and ClickHouse only. No hit in the 15 full Azure builds read since the merge, against 4 in about 105 before it, which decides nothing: at the old rate 15 clean builds in a row come up more than half of the time
- U-3 Does the handler cover the phase that hangs? — resolved-by probe and log: `Grpc.Net.Client` 2.85.0 sends with `HttpCompletionOption.ResponseHeadersRead` (decompiled), so for gRPC the 100 s timeout and the handler cover the same wait for headers, and the stacks of the hits are inside it. A stalled gRPC body reaches `--hangdump`. The HTTP client uses the default completion option (`HttpClientLinqServiceClient.cs:20-73`), so its timeout also covers the body, which the handler does not see: see P10.
- U-4 Which folder does a relative `--results-directory` mean inside a test? — resolved-by probe: the test process sees the literal `TestResults`, but its current directory is the binaries folder, because `TestBase` sets it (`Tests/Base/TestBase.cs:132`). Azure deletes that folder after the suite, so the path must be resolved before the first test, hence E-3 and E-4.
- U-5 What happens on the retry legs? — resolved-by probe: each attempt gets an absolute `TestResults/Retries/<id>/<n>`, files of earlier attempts stay there, and the last attempt's files are also copied to `TestResults`. All of them match `TestResults/**/*.dmp`.
- U-6 Can a dump leak a secret? — resolved-by reading, confirmed by TO-9: no secret is mapped into a test step (`BASELINES_GH_PAT` only into baselines steps, the Docker Hub token only into the login step), and the CI connection strings come from files tracked in this public repository. Variables defined in the Azure UI are not visible from the tree, so TO-9 prints the names, not the values, of the test step's environment, and publishes no dump of a real process; they are read before anything is merged.
- U-7 Does `GrpcChannelOptions.HttpClient` care that its handler is wrapped? — resolved-by probe: the channel uses a supplied client as it is and marks its handler type `Custom` without looking inside (decompiled 2.85.0). TO-11 runs the remote suites over the wrapped clients.
- U-8 Is the API's package available? — resolved-by scout: `Microsoft.Diagnostics.NETCore.Client` 0.2.607501 is already in every test output as a dependency of `Microsoft.Testing.Extensions.HangDump` 2.5.3; a direct reference needs a central `PackageVersion`. It has a `netstandard2.0` and a `net6.0` asset.
- U-9 Can the dump outlast the 5-minute hang timer and get the run killed? — resolved-by probe: it could with `DumpType.WithHeap` (240 MB process: 29 s; 750 MB: not finished in 60 s), and it does not with `DumpType.Full` (241 MB: 12 s, 747 MB: 16 s, 2,220 MB: 30 s, on a loaded machine). The hang timer counts from the last test activity, so 90 s of waiting plus 30 s leaves 3 minutes for whatever the test did before the call. The size of the CI process itself is read in TO-9.
- U-10 Can the Linux or x86 legs refuse the dump? — resolved-by TO-9 before the merge: it writes a full dump with the production writer on a Linux, a Windows x64 and an x86 leg. TO-5 shows the small kind on every leg.
- U-11 Are artifact names unique? — resolved-by scout: `config_win` and `config_linux` have no duplicates in `test-matrix.yml`, and GitHub `matrix.name` is the leg key. Attempts are separated by `System.JobAttempt` / `github.run_attempt`.
- U-12 Do legitimate calls exceed 90 s? — resolved-by arithmetic: a call over 100 s fails already, so only the 90-100 s window could produce an extra dump on a green test. That dump would itself be of interest.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Watch the request in the client's handler chain

- **chosen:** a `DelegatingHandler` around the shared gRPC and HTTP test clients starts a one-shot timer per request and writes the dump if the response headers have not arrived.
- **rejected:** lowering `--hangdump-timeout` below 100 s: MTP kills the whole run, and healthy tests run longer than that (`testing.md` records a ClickHouse test past two minutes). Raising the client timeout above 5 minutes so `--hangdump` fires: it turns one red test into a dead leg. A catch around the call in the test base: at that point the request is already cancelled, and the state that matters is gone.
- **why this:** it is the only place that knows a call is pending while it is still pending.
- **failure mode of the choice:** a hang outside a request, or in a gRPC response body, is not seen here and still depends on `--hangdump`. A stalled HTTP body is seen by neither (P10).

### D-2 — Dump from inside the process through `DiagnosticsClient`

- **chosen:** `new DiagnosticsClient(Environment.ProcessId).WriteDump(DumpType.Full, path)`.
- **rejected:** starting `dotnet-dump` or `createdump` as a child process: the tool is not on the agents, and the path differs per OS. `DumpType.WithHeap`: the file is about 100 MB smaller, but writing it is up to ten times slower (U-9). `DumpType.Normal` / `Triage`: done in 1-2 s, but they lack the heap, and the async continuations that show where the call stopped live there. Writing logs instead of a dump (HTTP and Kestrel event sources): large volume on every run, and only for the events we thought of.
- **why this:** the assembly already ships in the test output, works the same on Windows, Linux and x86, and U-1/U-2 show the result is readable.
- **failure mode of the choice:** the process is frozen for 10-30 s, so a test of another provider running at that moment can miss its own deadline (the SQL command timeout is 30 s) and turn red beside the hung one. The output names the freeze, so such a failure can be told apart. On the hits read so far no other test was active.

### D-3 — The threshold is 90 s, the client timeout stays as it is

- **chosen:** a fixed 90 s, passed to the handler by its creators; tests pass a short one.
- **rejected:** a shorter threshold such as 30 s: slow legitimate calls exist, and each would freeze the process for a dump. Dumping when the timeout fires: too late, as in D-1.
- **why this:** nothing legitimate is known to take 90 s. The process is frozen while dumping, so the dump shows the state at 90 s although writing usually takes longer than the 10 s left before the cancel.
- **failure mode of the choice:** if the timer itself is late by more than 10 s, the dump shows a cancelled request. The hits' own 100 s timers fired on time.

### D-4 — The containers own the shared clients, and the contexts receive them

- **chosen:** move the static `HttpClient` of `TestGrpcDataContext` and `TestHttpContextDataContext` to `GrpcServerContainer` and `HttpServerContainer` in `Tests/Base`, next to the new handler; the contexts take an `HttpClient` parameter.
- **rejected:** keep the clients in `Tests/Model` and put the handler there: it needs the results folder, which `TestCommandLine` in `Tests/Base` parses, and `Tests/Model` cannot reference `Tests/Base`. A second parser of the same option, or a static hook that `Tests/Base` must set in time, would be needed.
- **why this:** each context has exactly one creator (its container), so the change is one argument per site.
- **failure mode of the choice:** a future second creator of these contexts must bring its own client; it cannot silently get an unwatched one.

### D-5 — A dump is best effort and once per client

- **chosen:** the first late request of a client claims the dump; any exception while dumping is written to the test output and swallowed.
- **rejected:** a dump per late request: two parallel hangs would write the same process twice and could fill the agent's disk. Letting a dump error surface: it would replace the real failure.
- **why this:** the first dump already holds every pending call of the process.
- **failure mode of the choice:** if the gRPC and the HTTP client both hang, two dumps are written. If the first dump fails, a later hang in the same process is not dumped.

### D-6 — Publish as pipeline artifacts, only when a dump exists

- **chosen:** Azure: a `pwsh` step after the suites moves `TestResults/**/*.dmp` to a staging folder, one file per name, and sets a variable; `PublishPipelineArtifact@1` runs on that variable. GitHub: `actions/upload-artifact` with `if-no-files-found: ignore` and 30-day retention. All of them use `always()`: a hit means a failed test step, after which `succeeded()` is false, and a leg cancelled by its time limit is also worth a dump, where `succeededOrFailed()` is false.
- **rejected:** an unconditional `PublishPipelineArtifact@1`: it fails when the path is missing. The `##vso[artifact.upload]` command: shorter, but nothing in this repository uses it, and the step cannot be exercised before a real hang. Publishing the whole `TestResults` folder: adds an artifact to every leg of every run.
- **why this:** both mechanisms are already used in these files.
- **failure mode of the choice:** the publish path first runs for real when a dump exists, so a mistake in it would lose the first capture. TO-9 is the guard, and it needs a CI run the user agrees to.

## P6 Edit-points

- E-1 `Directory.Packages.props` — add `Microsoft.Diagnostics.NETCore.Client` 0.2.607501 to the "Testing" group, with a comment that it follows the version `HangDump` depends on and moves with `MicrosoftTestingVersion`.
- E-2 `Tests/Base/Tests.Base.csproj` — reference that package in the `!= net462` package group.
- E-3 `Tests/Base/TestCommandLine.cs:TestCommandLine` — new `ResultsDirectory`: the value of `--results-directory` as a full path, `null` when absent or empty.
- E-4 `Tests/Base/TestRunCommandLineProvider.cs:TestRunBuilderHook.AddExtensions` — read `TestCommandLine` at process start, before `TestBase` changes the current directory.
- E-5 `Tests/Base/Remote/HungRequestDumpHandler.cs` — new handler (not on .NET Framework): inner handler, threshold and dump action are constructor parameters; a factory builds the production form, or returns the inner handler unchanged when there is no results directory.
- E-6 `Tests/Model/Remote/Grpc/TestGrpcDataContext.cs:TestGrpcDataContext` — take the `HttpClient` as a constructor parameter, drop the static one.
- E-7 `Tests/Model/Remote/HttpContext/TestHttpContextDataContext.cs:TestHttpContextDataContext` — the same.
- E-8 `Tests/Base/Remote/gRPC/GrpcServerContainer.cs:GrpcServerContainer` — own the shared client, built over the handler, with today's certificate callback and comment.
- E-9 `Tests/Base/Remote/HttpContext/HttpServerContainer.cs:HttpServerContainer` — own the shared client, built over the handler, with today's comment.
- E-10 `Tests/Linq/Infrastructure/HungRequestDumpHandlerTests.cs` — new fixture, TO-1..TO-6, TO-10, TO-12 and TO-13.
- E-11 `Build/Azure/pipelines/templates/test-workflow-windows.yml` — collect and publish dumps after `PublishTestResults@2`, as `dumps_win_$(config)_$(System.JobAttempt)`; the collect step runs on `and(variables.title, always())`, the publish step also needs the variable it sets.
- E-12 `Build/Azure/pipelines/templates/test-workflow-linux.yml` — the same steps and conditions, as `dumps_lin_$(config)_$(System.JobAttempt)`.
- E-13 `.github/workflows/tests.yml` — an upload step with `if: always()` after "Report test results" in the Linux and the Windows job, as `dumps_<lin|win>_<leg>_<attempt>`.

## P7 Impact map (M/L)

- `Tests/Base/Remote/gRPC/GrpcServerContainer.cs:97` — the only creator of `TestGrpcDataContext` (searched `Tests/**/*.cs`) — covered by E-8
- `Tests/Base/Remote/HttpContext/HttpServerContainer.cs:54` — the only creator of `TestHttpContextDataContext` (same search) — covered by E-9
- `Tests/Linq/Linq/GrpcDataContextTests.cs:354` — casts to `TestGrpcDataContext` to read `ServerAddress`, which stays; its own clients (`:201`) are separate — out-of-scope
- `Tests/Model/Remote/SignalR/TestSignalRDataContext.cs` — no client timeout, a silent server is waited for (measured: success after 105 s), so a hang reaches `--hangdump` — deferred: covered by the published 5-minute dump
- `Tests/Model/Remote/WCF/TestWcfDataContext.cs` — .NET Framework, no hit seen there, `DiagnosticsClient` cannot dump it — deferred: covered by the published 5-minute dump
- `Tests/Base/TestConfiguration.cs:36`, `Tests/Base/TestProgressReporter.cs:156` — readers of `TestCommandLine`; the values they read come from the process arguments and do not change when it is initialised earlier — covered by E-4
- `Tests/linq2db.BasicTestProjects.props:24` — registers `TestRunBuilderHook` for every test application, EF Core included, so E-4 runs in each — covered by E-4
- `Tests/EntityFrameworkCore/Tests.EntityFrameworkCore.props`, `Tests/FSharp/Tests.FSharp.fsproj`, `Tests/linq2db.TestProjects.props` — reference `Tests.Base`, so they get the package through it; it is in their output already — covered by E-2
- `Build/CI/run-provider-tests.ps1:107`, `Build/CI/run-provider-tests.sh:131` — pass an absolute results directory outside the binaries folder they delete — out-of-scope
- `Build/Azure/pipelines/templates/test-workflow-windows.yml:249-263`, `test-workflow-linux.yml:158-172` — pass the relative `TestResults` — covered by E-4
- `.claude/scripts/worktree-test.ps1:673` — passes `--results-directory`, so a local run through it also dumps a hung call into that run's folder under `.build/.agents` — out-of-scope
- `Build/Azure/pipelines/templates/test-cli.yml`, `.github/workflows/build.yml` — other suites; no remote test client and no `--hangdump` — out-of-scope
- `Build/CI/report-trx.ps1`, `PublishTestResults@2` — read `*.trx` only; a `*.dmp` beside them is ignored — out-of-scope
- `.github/workflows/tests.yml` runs from the default branch when a comment starts it, so E-13 works for comment-started runs only after the merge; a dispatched run uses the branch's copy — deferred: inherent to the trigger
- Open PRs on the same files: [#6755](https://github.com/linq2db/linq2db/pull/6755), [#5728](https://github.com/linq2db/linq2db/pull/5728) (`tests.yml`), [#6847](https://github.com/linq2db/linq2db/pull/6847), [#6726](https://github.com/linq2db/linq2db/pull/6726), [#5728](https://github.com/linq2db/linq2db/pull/5728) (Windows template) — additive steps at the end of the job, at most a textual conflict — out-of-scope

## P8 Test obligations (M/L)

The handler tests use a fake inner handler, so they need no database and no server; "providers: none" means that. Every short threshold is far from the deadline it is compared with, so a loaded agent cannot flip the result.

- TO-1 A request the inner handler never answers calls the dump action while the request is still pending; asserted by reading the request's task state inside the action — providers: none — proof: red→green
- TO-2 The same request still ends with the client's own timeout exception (`TaskCanceledException` with an inner `TimeoutException`), and a request answered after the dump action returns that answer — providers: none — proof: control, mutation: let the handler throw or cancel after dumping
- TO-3 A request answered at once calls nothing, also after the threshold has passed — providers: none — proof: control, mutation: let the callback dump without the request still being pending
- TO-4 Two unanswered requests on one client call the dump action once — providers: none — proof: control, mutation: remove the once-only flag
- TO-5 The production writer creates a non-empty dump file in a given folder and prints its path, size and duration; written with the small dump type (1-2 s) to a temporary folder that the test deletes, so CI never publishes it. A refused dump fails this test on purpose: on that leg the feature does not work, and nobody would notice otherwise — providers: none — proof: red→green
- TO-6 A dump action that throws leaves the request's outcome unchanged and its message in the output — providers: none — proof: control, mutation: remove the catch
- TO-7 End to end, by hand: a silent server behind the standard remote test context for over 100 s, once over gRPC and once over HTTP, run with a relative `--results-directory`: one dump per transport in that folder, readable, with the pending call in it; the test fails at 100 s with the exception master gives — providers: SQLite.MS — proof: red→green
- TO-8 The Azure collect step run locally on four folders: no `TestResults`, no dump, one dump, and a retry layout with the same file twice; it sets the variable only for the last two and stages one copy — providers: none — proof: control, mutation: drop the by-name grouping
- TO-9 One CI run per system with a temporary commit, which the user has to agree to. On one Windows x64, one x86 and one Linux leg, a retry leg included, a test calls `HungRequestDumpHandler.WriteDump` with `DumpType.Full` and a temporary folder, prints the size and the time, deletes the file, writes a few bytes to a `*.dmp` in the results folder and fails. So the run shows that a full dump works on that system, and that the artifact appears on a leg whose test step failed, while no process memory is published; the other legs publish nothing. The same commit prints the environment variable names, never the values — providers: SQLite, SQL Server 2008, Access ACE x86 — proof: red→green
- TO-10 `ResultsDirectory` is absolute and not under the binaries folder whenever the option is given; a standing check on the Azure legs, which pass the relative `TestResults` — providers: none — proof: control, mutation: remove the early read of E-4
- TO-11 Symmetry guard on the unchanged path: the remote tests over the re-homed clients (`GrpcDataContextTests`, the HTTP and SignalR remote tests, one `.LinqService` slice) — providers: SQLite.MS — proof: characterization
- TO-12 A dump action that never returns does not delay the call: it still ends at the client's timeout with the same exception — providers: none — proof: red→green
- TO-13 `Watch` returns the handler when the run has a results directory, and the inner handler otherwise; a standing check, because every CI leg passes the option — providers: none — proof: control, mutation: let `Watch` always return the inner handler

## P9 Verification gates

- G-01: pass — SQLite.MS, net11.0, on the final tree: 475 tests, 431 passed, 44 skipped, 0 failed (`HungRequestDumpHandlerTests`, `GrpcDataContextTests`, `RemoteContextTests`, `SelectTests`, `MergeTests`). `test-diff-sweep.ps1` on `ed6841a188`, repeated at `91f6378afa`: every count 0 (the 5 chains of `d3c292ad0f` failed the Layout sweep on CI and were split). After the split: 103 tests, 62 passed, 41 skipped, 0 failed, and a clean Release build.
  - TO-1 `SilentRequestIsDumpedWhilePending`; it also covers the answer that arrives after the dump (TO-2)
  - TO-2 `SilentRequestEndsAtTheClientTimeout` — mutation: the handler cancels the call after dumping → both arms and `SilentRequestIsDumpedWhilePending` red
  - TO-3 `AnsweredRequestIsNotDumped` — mutation: the timer is not stopped when the answer arrives → red
  - TO-4 `SilentRequestsShareOneDump` — mutation: the once-only flag is ignored → red
  - TO-5 `DumpIsWrittenToTheDirectory` — green on Windows x64 with a real dump; on Linux and x86 it ran in the legs of run 52368651065, where only the probe failed
  - TO-6 `SilentRequestEndsAtTheClientTimeout(True)` — mutation: the exception of the dump action is not caught → the test process dies
  - TO-7 by hand, before A-1 (which changes only what happens after the dump has started), relative `--results-directory`, server silent for 130 s: gRPC 323 MB and HTTP 332 MB, 3 s frozen each, the calls ended at 100.0 s with `RpcException` (Cancelled, HttpClient.Timeout) and `TaskCanceledException`. Both dumps read with ClrMD: the client chain ends in `HungRequestDumpHandler.SendAsync` over `Http2Stream.ReadResponseHeadersAsync` / `HttpConnection.SendAsync`, the server chain in the interceptor that kept silent
  - TO-9 the temporary test `DumpPublishingProbeTests`, added in 858422e27d and 0debc61257, removed in 91f6378afa. Full dumps: Azure build 27973, SQL Server 2008, Windows x64, 955 MB in 8.5 s; GitHub, SQLite, Linux, 2,499 MB in 4.5 s (run 52138338194); LibRed, Linux, 1,728 MB in 3.2 s, and Access ACE x86, 624 MB in 6.5 and 14.4 s (run 52368651065). Artifacts: `dumps_win_sqlserver.2008_1` on Azure; `dumps_lin_zz_Access_LibRed_1` and both `dumps_win_*_Access_ACE_*_1` on GitHub, the retry folders included; the MDB legs and the other SQL Server legs published none. A run started by a comment uses the workflow files of master, so the GitHub half needed `workflow_dispatch` from the branch. The variable names show no token and no secret of this repository; `PGPASSWORD` is not set by any file of it. Not tried: uploading a real dump of this size
  - TO-12 `StuckDumpDoesNotDelayTheClientTimeout` — red on the reviewed code (the call was still waiting after 60 s), green after A-1; red again with `await using` put back into the final code
  - TO-13 `HandlerIsUsedWhenTheRunHasAResultsDirectory` — mutation: `Watch` always returns the inner handler → red
  - TO-8 the script taken from both templates (identical), four folders: the variable is set only for the last two and one copy is staged — mutation: no grouping by name → the retry layout fails with exit 1
  - TO-10 `ResultsDirectoryIsOutsideTheBinaries` — mutations: the early read of E-4 removed → red; a wrong option name in `TestCommandLine` → red
  - TO-11 the remote fixtures above, no failure; the skips are the non-remote sibling arguments and three known `ActiveIssue` gates
  - CI, test-all on `49be8bc2e8`: Azure build 28065 green, no dump published. GitHub run 52410022901: 27 jobs green, `Lin w_DB2InformixDuckDB` red before any test, because the DB2 container could not bind port 50000 (`address already in use` on the runner). DB2, Informix and DuckDB did not run there, and the job was not rerun
- G-02: pass — the new fixture runs no SQL and no query path changes, so no baseline moves.
- G-03: n/a — only test projects and CI files change, no shipped assembly
- G-04: n/a — no `Source/**` change
- G-05: n/a — the script derives it as not applicable; the Release build of every edited project still runs, on all three target frameworks
- G-06: pass — `style-sweep.ps1` reports no finding; every changed line belongs to an edit-point of P6.
- G-07: pass — the end-to-end probe and the mutated copy are removed from `Tests/Tests.Playground`, `git status` lists only P6 files; nothing is staged.
- G-09: pass — `code-reviewer` read the uncommitted tree, then the A-1 delta, then the commit `d3c292ad0f`. covers: A-1..A-1
  - first read: MIN001 (a stuck dump kept the call waiting), MIN002 and SUG001 (TO-1 could hang the leg, or fail on a slow agent), SUG002 (nothing noticed a handler that is never added); all fixed in A-1 and confirmed by the second read
  - second read: SUG003 (a line written after the dump can miss its test), applied as suggested: the path and the freeze are printed before the dump. Its open question was probed: writing to the output of a finished test does not throw, the line is lost
  - third read, of the commit: nothing new
  - not read: `ed6841a188`, which only splits 5 call chains into one call per line

## P10 Adjudicated (M/L)

- A stalled response body over HTTP ends at 100 s without a dump. Every hit so far is on the default gRPC transport while waiting for headers, and HTTP is used only by the transport tests, so the handler does not buffer bodies to cover it.
- A hit can turn more than one test red: the dump freezes the process for 10-30 s (measured, U-9) and a parallel test of another provider may time out. Accepted because the leg is red already and the output names the freeze.
- The change does not fix the hang. Its cause is unknown and it does not reproduce locally; this change makes the next CI hit readable. [#6856](https://github.com/linq2db/linq2db/issues/6856) asks for a longer timeout, which would hide hits, so the pull request must not close it as fixed unless the user says so.
- On retry legs the last attempt's dump exists twice under `TestResults` (U-5). Azure stages one copy; the GitHub artifact holds both. Accepted: it costs space only on a leg that hit the hang.
- The gRPC and the HTTP client can each write one dump (D-5).
- When writing the dump outlasts the 10 s left until the client's timeout, the test can be over before the line with the size and the duration is written, and that line is lost (probed: no exception). Accepted: the path and the freeze are printed before the dump, and the file shows its own size.
- No test goes red when a server container stops calling `Watch`: the containers are internal, and TO-7 proved both by hand.

## P11 Amendments (M/L)

- A-1 (2026-12-27, `code-reviewer` pass on the diff) — three changes, no new edit-point:
  - E-5: `SendAsync` disposes its timer without waiting for the callback. `await using` waited for the dump, so a dump that got stuck kept the call, the test and the whole leg waiting, against SC-2. Red first: TO-12.
  - E-10: TO-12 and TO-13 added. The wait in TO-1 has a limit of 60 s, so a missing dump fails the test instead of hanging the leg, and its client gets the same 60 s instead of 5 s.
  - TO-9: the temporary commit writes a full dump with the production writer, because a small one would not show whether a full dump works on Linux and x86, nor its size and freeze there. It deletes that dump and publishes a few bytes instead (critic round 2).
  - After critic round 2: TO-12 asserts that the dump had started; TO-10 takes its expectation from the process arguments, so a broken option parser turns it red instead of skipping it; SC-1 narrowed.
  re-derives: SC-1, SC-2, U-6, U-10, D-5, P6 (E-5, E-10), P8 (TO-1, TO-9, TO-10, TO-12, TO-13)
  conventions: `testing.md` → *Test layout* and the exception-assertion form at its top applied to TO-12 and TO-13; `test-diff-sweep.ps1 -IncludeWorkingTree -Summary` on the branch's test diff: chains 5, nestedChains 0, narrowedSets 0, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0

- A-2 (2026-12-30, the user's call) — parked, no design change. The pull request stays a draft until the hang shows up on CI again, and no more probes or reruns are made for it. `origin/master` was merged in as `14a83216be` and `49be8bc2e8`, neither with a conflict. To resume: merge master, have `ed6841a188` read (G-09), and get the pull request merged, because only a merged handler leaves a dump on other pull requests.
  conventions: n/a, no code change

## P12 Critic verdict (M/L)

**weak** — `plan-critic` on `fable`, round 1, on the worktree at 2a1a7481be. It found no missed touch-point and did not refute the approach: the handler is on the only path every gRPC and HTTP test call takes, and each context has one creator.

Objections and what changed:

1. Dump size and time on CI were unmeasured. Confirmed, and worse than stated: the planned dump type would have frozen a 2 GB process for minutes. Measured, D-2 moved to a full dump; SC-2, D-3, U-9 and P10 rewritten; the CI process size is read in TO-9.
2. No obligation covered a leg whose test step failed. D-6 and E-11..E-13 now name `always()`, and TO-9 runs on failed legs, a retry leg included.
3. Nothing went red if the early read of E-4 disappeared. TO-10 is now a standing check.
4. The HTTP client's timeout also covers the body. U-3 and D-1 corrected, P10 entry added; the gRPC half was checked by decompiling the client.
5. U-6 could not be closed from the repository alone. TO-9 prints the variable names.
6. TO-5 contradicted D-5 and was unproven on Linux and x86. TO-5 states why a refused dump fails it, and U-10 is proven by TO-9.
7. The package version copies what `HangDump` uses. E-1 carries a comment.
8. TO-3's mutation could stay green. Reworded.

Residual risk: TO-9 needs a CI run with a temporary commit. Without it, the publish steps first run for real on the next hang. The rewritten rows were not sent back to the critic.

### Round 2 — A-1 — weak

`plan-critic` on `sonnet`, on the uncommitted tree over 2a1a7481be. It found nothing against the change itself: the flag, the catch and the pending state in the dump do not depend on waiting for the callback. Its objections were about evidence:

1. The size and duration line can be lost. SC-1 narrowed, P10 entry added.
2. TO-13 covers `Watch`, not the two containers that call it. P10 entry added.
3. TO-13 and TO-10 took their expectation from the property under test, so a broken parser skipped them. TO-10 now reads the process arguments.
4. TO-12 did not show that the dump had started. It does now.
5. TO-9 would have published a full dump before the environment variable names were read. It publishes none now.
