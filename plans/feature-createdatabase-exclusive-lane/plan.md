# Work plan: feature-createdatabase-exclusive-lane — NonParallelizable tests overlap CreateDatabase

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-08  ·  **Branch:** feature/createdatabase-exclusive-lane
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`[NonParallelizable]` tests can run at the same time as `CreateDatabase`. GitHub run 47951899449 attempt 1 (#6197, `Lin s_SQLite`, net11.0): `CreateDatabase("SQLite.MS")` failed with `Mapping ambiguity. MapValue(5) attribute is defined for both 'TypeValue.Value0' and 'TypeValue.Value5'`, and 10,106 of 54,232 tests failed.

Mechanism: `DefaultValueTests.IntNullable` sets the process-global `DefaultValue<int?>` to 5 (`DefaultValueTests.cs:63`). It holds the dispatcher's write lock, but `CreateDatabase` runs on an ungated lane that takes no lock (`DatabaseLaneStrategy.cs:21`, `ResourceLaneDispatcher.cs` `LaneGating.None`). `CreateDatabase` → `CaptureReferenceData` builds the `int?` → `TypeValue` converter, where `ConvertBuilder.GetToEnum` replaces `[MapValue(null)]` with the current default. The broken converter is cached for the rest of the process.

Measured 2026-12-08 on master `4fa370ea3`, net11.0 Testing, SQLite.MS: a 10 s sleep after the assignment in `IntNullable` makes `CreateDatabase("SQLite.MS")` fail with that message, in both runs made. The same sleep in `Int` (`DefaultValue<int>`) does not (one run).

## P2 Success criteria

- SC-1 No `[NonParallelizable]` item starts while an ungated item of the run is pending or running.  → TO-1, TO-2
- SC-2 An ungated item still starts while the exclusive lane waits or holds the write lock: no new deadlock.  → TO-1, TO-3
- SC-3 A run with no ungated item does not wait.  → TO-4
- SC-4 If a pending ungated item never runs, exclusive items start after a bounded wait, paid once per run and reported in the normal log; a cancelled run does not wait.  → TO-5, TO-6

## P3 Constraints & anti-goals (M/L)

- Test infrastructure only: no change under `Source/`, no baseline change.
- `CreateDatabase` stays ungated: taking the gate brings back the deadlock described at the `LaneDisposition.Ungated` case of `Dispatch`.
- No test gains or loses `[NonParallelizable]`.

## P4 Unknowns (M/L)

- U-1 Does the dispatcher know its ungated items before the first dispatch, filter applied? — resolved-by probe in `TestAssemblySetup` (net11.0, 2026-12-08): `TestContext.CurrentContext.ActiveTests` listed 2 tests / 1 ungated on a filtered run, 1 / 0 without `CreateDatabase`, 53,631 / 8 on a full run of the four SQLite configs (`CreateDatabase` and `CreateDatabaseTestIsClassifiedUngated` per config). The property is nullable: null means no wait.
- U-2 Can an ungated item depend on the exclusive lane? — resolved-by code read: an ungated lane takes no gate, throttle or mutex, and `CreateDatabase` waits on no latch (`TestBase.OnBeforeTest` skips it). The leaves are dispatched by NUnit workers, which block only on the read lock; the wait happens before `EnterWriteLock`, so no writer blocks them meanwhile.
- U-3 Which listed tests never reach the ungated lane? — resolved-by code read + critic: a leaf with a `[NonParallelizable]` mark on itself or an ancestor runs under the write lock, so it is not counted. Leaves counted but never dispatched: their suite is ignored, skipped, not runnable, explicit without a match or fails `OneTimeSetUp`; a dependency skip; a stopped run. Neither ungated test is in such a suite today; SC-4 bounds these cases.
- U-4 Cost of classifying every active test at start — resolved-by the U-1 probe: 1,360 ms for 53,631 tests on a loaded machine, below the 2 s budget.
- U-5 Is 5 minutes longer than any `CreateDatabase`? — resolved-by code read: a provider's first test waits at most 2 minutes for it (`CustomTestContext.cs:86`) and then runs without a database, so a green leg means every `CreateDatabase` finished within about 2 minutes. No per-test CI timings were available.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — The exclusive lane waits for the run's ungated items before taking the write lock

- **chosen:** `TryInstall` passes `TestContext.CurrentContext.ActiveTests` to the dispatcher, which keeps the ids of the tests its strategy classifies `Ungated`. An ungated lane removes the id after the item ran; removing an unknown id does nothing. The exclusive lane waits for the set to empty before `EnterWriteLock`, at most 5 minutes, and logs the wait to diagnostics. A timeout names the pending tests in `TestContext.Progress` and ends waiting for the rest of the run. `CancelRun` and `Shutdown` end it too.
- **rejected:** gate `CreateDatabase` with the read lock — deadlock: an exclusive provider test holds the write lock while it waits on the readiness latch.
- **rejected:** change `DefaultValueTests` to types nothing maps — leaves every other global mutator (`ConvertTests`, `DataContextTests`' cleared default configuration) overlapping `CreateDatabase`.
- **rejected:** wait on the readiness latches of all configured providers — a filtered run without `CreateDatabase` would wait out the timeout per provider.
- **rejected:** count only ungated items already dispatched — an exclusive item dispatched before `a_CreateData` reaches its cases would still overlap: the suites are dispatched in parallel, whatever their order.
- **why this:** it makes the comment on `LaneDisposition.Ungated` true for every `[NonParallelizable]` test, independent of fixture order.
- **failure mode of the choice:** exclusive tests start later, after the slowest `CreateDatabase`. A suite that loses its ungated items (failed fixture setup, stopped run) costs one 5-minute wait.

## P6 Edit-points

- E-1 `Tests/Base/Parallelization/ResourceLaneDispatcher.cs:ResourceLaneDispatcher` — constructor takes the active tests; count, signal, bounded wait; the Ungated comment's "running it concurrently is safe" corrected.
- E-2 `Tests/Base/Parallelization/ResourceLaneDispatcherInstaller.cs:TryInstall` — passes `ActiveTests`.
- E-3 `Tests/Base/Parallelization/LaneDisposition.cs:Ungated` — doc: exclusive items wait for it.
- E-4 `Tests/Linq/Infrastructure/ParallelExecutionTests.cs:ParallelExecutionTests` — TO-1, TO-3 … TO-6. Harness: a private dispatcher with a stub strategy and a recording `IParallelDiagnostics`; work items are a `WorkItem` subclass running a delegate, with a fresh `TestExecutionContext` (null listener, so no phantom results), dispatched from a thread the test owns, because `_gateHeld` is static and set on the test's own thread.

## P7 Impact map (M/L)

- `Tests/Linq/TestsInitialization.cs:232` — only `TryInstall` caller (searched `ResourceLaneDispatcher|TryInstall\(` over the repo); signature unchanged — out-of-scope
- `Tests/EntityFrameworkCore`, `Tests.T4`, `Tests.Wasm`, `FSharp`, `Tests.Playground` — hosts of `Tests.Base`; searched `TryInstall\(`: none installs the dispatcher except Playground through the linked `TestsInitialization.cs` — out-of-scope
- `Tests/Linq/Infrastructure/ParallelExecutionTests.cs:119` — `CreateDatabaseTestIsClassifiedUngated` is the second ungated test (searched `CreateDatabaseSources`); it lives among the ordinary fixtures, so exclusive items also wait for its cases — covered by E-1
- `Tests/Linq/Infrastructure/ReferenceDataTests.cs` — its `[NonParallelizable]` test avoids the overlap by reading a getter first (plan feature-static-test-data-cache E-5); still correct, now redundant — out-of-scope
- `ResourceLaneDispatcher.CancelRun` / `Shutdown` — must not leave the exclusive lane waiting — covered by E-1 (TO-6)
- `.claude/docs/testing.md:564` — says the ungated lane overlaps `[NonParallelizable]` tests and names the cause as `DefaultValue<int>`, not reproduced — deferred: corpus edit after the merge
- Open PRs touching these files — searched `gh pr list` files for `Tests/Base/Parallelization|TestsInitialization|ParallelExecutionTests|DefaultValueTests|DatabaseLaneStrategy`: none — out-of-scope

## P8 Test obligations (M/L)

- TO-1 `ExclusiveItemWaitsForUngatedItem`: an exclusive item dispatched before the run's one ungated item starts only after it finished; the ungated body gives the exclusive item 500 ms to start, so unfixed code records the overlap. — providers: none (dispatcher only) — proof: red→green
- TO-2 The P1 reproduction (10 s sleep in `IntNullable`, scratch, not committed): `CreateDatabase` fails before (2 of 2 runs), passes after, with `exclusive-writelock-acquired` logged after `CreateDatabase` ended. — providers: SQLite.MS — proof: red→green
- TO-3 `UngatedItemRunsWhileExclusiveItemHoldsTheLock`: an ungated item not in the active list, dispatched while an exclusive item runs, finishes before that item ends, and no `lane-item-failed` is logged. — providers: none — proof: control (mutations: `LaneGating.Read` for ungated lanes; a signal that throws on an unknown item)
- TO-4 `ExclusiveItemDoesNotWaitWithoutUngatedItems`: no wait is logged for a null list, a list without ungated tests, and an ungated test with the `[NonParallelizable]` mark on itself, its parent or its grandparent. — providers: none — proof: control (mutations: count every active test; drop the ancestor check; check the leaf only)
- TO-5 `ExclusiveItemsStopWaitingAfterTimeout`: with a 100 ms limit and a listed ungated test that is never dispatched, two exclusive items complete and exactly one wait is logged. — providers: none — proof: control (mutations: infinite wait; wait again per item)
- TO-6 `CancelRunReleasesWaitingExclusiveItem`: with an infinite limit and a listed ungated test that is never dispatched, `CancelRun` lets the waiting exclusive item complete. — providers: none — proof: control (mutation: no release in `CancelRun`)

## P9 Verification gates

- G-01: blocked — CI test-all on #6633 (`9f5876ede`) for the full suite and every other provider. Local, 2026-12-08, SQLite.MS, `DefaultValueTests` + `ParallelExecutionTests` + `CreateDatabase` at the tree of `9f5876ede`: net11.0 Testing 23 passed / 0 failed / 1 skipped, net462 Debug the same. Release `Tests/Linq` net10.0 0 warnings, 0 errors (net462 Release at `0c7370a3c`: the same).
  - TO-1 `ExclusiveItemWaitsForUngatedItem`: red under `no-wait` (master's behaviour), green after.
  - TO-2 the P1 reproduction: red on master in 3 of 3 runs, green with the fix (one run). The lane order was not read from diagnostics: the runner's log does not show progress output.
  - TO-3 `UngatedItemRunsWhileExclusiveItemHoldsTheLock`: red under `ungated-read-gated` and `throw-on-unknown`.
  - TO-4 `ExclusiveItemDoesNotWaitWithoutUngatedItems`: red under `count-every-test` (1 case), `no-ancestor-check` (3 cases) and `leaf-only-check` (2 cases).
  - TO-5 `ExclusiveItemsStopWaitingAfterTimeout`: red under `infinite-wait` and `wait-per-item`.
  - TO-6 `CancelRunReleasesWaitingExclusiveItem`: red under `no-cancel-release`.
  - `test-diff-sweep.ps1` at `9f5876ede`: chains 0, nestedChains 0, narrowedSets 0, narrowedWithoutReason 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0.
- G-02: blocked — CI #6633: the change emits no SQL, so a baselines PR with changed files is a finding.
- G-06: pass — the diff is the 4 files of E-1 … E-4.
- G-07: pass — nothing under `Tests/Tests.Playground`; the `IntNullable` and `TestsInitialization` probes were reverted before the commit.
- G-09: pass — `code-reviewer` on `fable` read `0c7370a3c` (2026-12-08, covers: none): no correctness defect, 2 MIN, 1 SUG, 1 NIT. `9f5876ede` fixes MIN001 (probe output in the run log), MIN002 (`Classify` called for exclusive tests) and NIT001 (comments without the time bound); SUG001 is in P10.

## P10 Adjudicated (M/L)

- An exception thrown by the wait itself drops that exclusive item (review SUG001). Not reachable: the only host passes no timeout, and the wait otherwise only logs.

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

**weak** — `plan-critic` on `fable`, 2026-12-08, plan as first written over `4fa370ea3`, no product edits.

- Accepted and folded in: the test harness would have run items inline (`_gateHeld` is static); TO-4 and TO-5 could not fail as written; per-clause mutations; `CancelRun` release (TO-6); a timeout visible without diagnostics; tolerance for uncounted items; null `ActiveTests`; U-3's list of undispatched leaves; U-1 and U-4 measured; U-5 added.
- Deadlock walk by the critic: none found. Searched the dispatcher, the lane strategy, the latch, `TestBase` setup / teardown, and decompiled NUnit 5.0.0 `CompositeWorkItem`, `WorkItem`, `ParallelWorkItemDispatcher`, `WorkItemBuilder`.
- not re-attacked: `0c7370a3c` (the implementation) and `9f5876ede` (the review fixes); G-09 is the diff's independent read.
- Not re-attacked: the rewritten TO-2 … TO-6, the E-4 harness and D-1's revised wording.
