# Bug investigation & fixing

Situational rules for reproducing, scoping, and fixing reported bugs / regressions. The one-line triggers live in [`agent-rules.md`](agent-rules.md) → *Investigating & fixing bugs*; this doc holds the detail and the war-stories that justify each rule. Read it when one of those triggers fires.

## Before coding — situational checklist

The situational half of [`agent-rules.md`](agent-rules.md) → *Before coding a fix or feature*, which keeps `/work-plan` and the findings / evidence pointers inline. Run down this list before the first source edit:

- **Enumerate the existing tests that exercise the path before invoking `test-writer`.**
- **Once the user picks "fix" over "gate", stay on the fix.** Don't resurface "just gate it?" or offer to hand off to "the author" while they're driving — build a baseline worktree, instrument, attempt-then-test. Un-gate verification includes the locally-runnable netfx / file-DB providers (SqlCe, Access).
- **When repairing dead or broken code, its payload and its conditions are in scope — don't treat them as fixed points.** Rewrite the block — body and predicate — to do what it was *for*, rather than choosing between deleting it and restoring it as written: *Repairing dead or broken code — its payload and its conditions are in scope* below.
- **Below the plan threshold in an unfamiliar subsystem, read the KB area first.** A change too small for `/work-plan` still gets the area's `issues.md` / `tech-debt.md` read before the first edit — the known quirks are recorded there.
- **Offer the root-cause alternative even when the user prescribes a mechanical fix.** Present their approach first, respecting intent, then the simpler root-cause option with its trade-offs, and let them pick — rather than just executing the prescription. (#5715) This covers an issue that prescribes refusing or gating an unsupported API and defers support to an umbrella issue: price the support and offer it first. (#6311: the refusal shipped first; support was one synthesized selector, #6316.)
- **A test that fails because of its own data volume (log full, timeout, memory) → shrink the data before adding machinery around it.** Check whether the size is load-bearing (`git log -S "<numbers>"`, a sibling test's shape); with no recorded reason, match the sibling. (#6657: a 100 001-row DB2 bulk copy filled the transaction log in its cleanup `DELETE`; a chunked delete was replaced by copying 10 001 rows, the `BulkCopyMultipleRows` shape.)
- **Before blaming a flake on two tests overlapping, check that they can.** `DatabaseLaneStrategy` runs all tests of one provider configuration one at a time, direct and remote alike. Overlap needs another configuration on the same server, `CreateDatabase`, or a test with no provider context. If none applies, write that the cause is not established. (#6657: the PR blamed the sync/async twin's cleanup, which shares its lane.)
- **Repro blocked by a separate, known engine bug → gate the test, defer the fix.** Commit the regression test `[ActiveIssue]`-gated on the **blocker's** issue and fix once it merges: [`testing.md`](testing.md) → *Repro blocked by a separate, known engine bug…*.
- **A fix in cross-cutting core gets a core-layer regression test, not only the consumer-level one.** Add a provider/consumer-agnostic core test beside the consumer repro: *A fix in cross-cutting core gets a core-layer regression test* below (and *Proving a red test after the fix is committed* after it).
- **A statically decidable invariant wants an analyzer, not a reflection guard test** — and an internal invariant an internal rule: [`authoring-analyzers.md`](authoring-analyzers.md) → *A statically decidable invariant wants an analyzer*.
- **Proposing a new cross-cutting core capability? Include a beneficiary survey.** Sweep for existing code with the same gap and for issues it addresses, and fold that into the design: [`code-design.md`](code-design.md) → *A proposed cross-cutting core capability needs a beneficiary survey*.

## "Fix or disable" cleanup issues — attempt the fix first

When an issue offers a choice — *fix the sites, or disable / suppress the rule* (analyzer-rule cleanups, lint-debt batches like #5532) — do **not** open with a disable-everything plan. Work rule-by-rule: attempt the genuine fix, and reach disable/suppress only after *demonstrating* the fix is infeasible — breaking public/interface API, the needed API absent on a target TFM, the only available fix a behavioral no-op / analyzer appeasement, or every current site a false positive. Put that evidence in the per-rule proposal. Disable is the documented fallback, not the lead. (Corrected mid-#5532, after an opening plan proposed disabling 9 of 10 rules.)

Analyzer-rule mechanics — `.editorconfig` layout, full-solution verification, site enumeration, bulk code-fix application — live in [`analyzer-rules.md`](analyzer-rules.md).

## "Regression after switching package X→Y" reports

When a bug report blames a package swap ("worked with package X, broke after switching to Y"), verify the named package actually contains the relevant code before treating the swap as the cause. Many linq2db packages are thin satellites — e.g. `linq2db.Extensions` and the older `linq2db.AspNet` are DI / logging only, with zero query-translation code. A translation / SQL-generation "regression" that coincides with such a swap is almost always a **core `linq2db` version change** that rode along with it (often a major-version upgrade), not the package itself. Pin the actual core version on both sides before reproducing — and reproduce against that core version, not just current master (#5560 was reported on a swap to `linq2db.Extensions` but the real variable was the v5→v6 core upgrade; it didn't reproduce on 6.3.0 or master at all).

## Reproducing a reported regression — confirm HEAD contains the change first

Before building a repro for a bug attributed to a specific merged PR/commit, confirm the working tree actually contains that change. A long-lived branch (e.g. `infra/*`) can sit weeks behind `origin/master`, so a regression introduced by a recent PR won't reproduce locally and you'll burn time chasing a ghost — building elaborate offline repros against code that predates the bug. Check with `git merge-base --is-ancestor <pr-merge-sha> HEAD` (exit 0 = present), or compare `git log -1 --format=%ci HEAD` against the PR's merge date. If HEAD predates the change, create the fix branch from fresh `origin/master` first (per [`agent-rules.md`](agent-rules.md) → *Creating a new branch*), then reproduce there. #5528 (a regression from #5504) was invisible for a long stretch because the working branch's base predated #5504 entirely.

**Before proposing to scope out an adjacent failure a probe surfaced, state whether it is a regression** against the reporter's last good release — the scope decision turns on it. Measure it with the console probe on released NuGet packages ([`historical-bisect.md`](historical-bisect.md) → *Probe outside the harness*), which already lists the in-repo isolation traps (`CS0579` from per-version `obj`, analyzers, `Directory.Build` stubs). (#6208: an outer-keyed `LEFT JOIN` variant failed on SQLite; the probe showed 5.4.1.9 failing it too, so it went to #6224 instead of the fix — after four probe iterations rediscovering that doc's traps.)

## A reported version with no release tag is a master build

When an issue's version has no release (`gh release list --repo linq2db/linq2db`), it is the `<Version>` master carries in `Directory.Build.props` — the reporter is on a nightly / master build. Reproduce on a fetched `origin/master`, not on the last release, and treat `<last release>..origin/master` as the regression window. (#6067 reported "6.6.0" while the latest release was 6.5.0.)

## Running a repro in a historical worktree — restore and CLI shape differ from master

Proving *"this worked before commit X"* means running the repro at `X^`, and a worktree that old does not accept the commands muscle memory supplies. Three blockers, all cheap once known:

- **Restore fails on a now-flagged transitive package.** `NU1903` (high) and `NU1902` (moderate) are warnings-as-errors, and a vulnerability advisory published *after* that commit turns its lockfile into a hard restore failure — e.g. `SQLitePCLRaw.lib.e_sqlite3 2.1.11` on any pre-2026-08 checkout, `Microsoft.Build.Tasks.Git 10.0.301` (via SourceLink) on any pre-2026-10 one. Add `-p:NoWarn=<code>` to the probe's build/test invocation — mind that it *replaces* the inherited list ([`msbuild-override.md`](msbuild-override.md)) — and don't "fix" the old tree's versions. `worktree-test.ps1` passes no `-p:` properties, so for a **review probe** on a stale PR head prefer a local, unpushed `git merge origin/master` in the probe worktree instead: it clears the advisory and tests the tree that would actually ship. (#5892) The **primary clone** hits this too when it sits behind `origin/master`: fetch and fast-forward first — master usually already carries the package bump. `--no-restore` does not dodge it (the audit warnings are cached in `project.assets.json` and re-raised at build), and `-p:NuGetAudit=false` is refused by the auto-mode classifier as a security weakening. (#6067, cleared by #6043) **Before calling such a failure master-wide, compare the version property's *value* on `origin/master`, not the `PackageVersion` line:** the line reads a property (`$(…PackageLatest)`) and is identical on both refs while the property itself was bumped. `git log origin/master -n 3 -G '<Property>' -- Directory.Packages.props` finds the bump; the branch then picks it up with its next master merge. (2026-12: a stale branch's `NU1903` was reported as a master problem that #6638 had already fixed.)
- **`--project` / `--provider` / `--test-progress` may not exist.** `--provider` and `--test-progress` arrived with #5621, and `dotnet test --project <csproj>` on an older tree falls back to the legacy VSTest MSBuild target (`MSBUILD : error MSB1001: Unknown switch … --project`). Use `dotnet test <csproj> -f net10.0 --settings .runsettings --filter "<name>" -p:NoWarn=NU1903`, let providers come from `UserDataProviders.json`, and read stdout with `--logger "console;verbosity=detailed"` (VSTest's equivalent of `--output Detailed`).
- **Copy `UserDataProviders.json` into the worktree root** for a non-nested worktree, or provider resolution finds nothing — see [`worktree.md`](worktree.md) → *`UserDataProviders.json` in a worktree*.

Write the probe test into the historical worktree's own `Tests/Tests.Playground/TestTemplate.cs`: the fixture exists at every point in the relevant history, so the same filter works on both sides of the comparison. (Surfaced 2026-08-25 comparing a set-operation concat repro across #5504's merge boundary.)

## Finding when a code token / heuristic was introduced — `-S` with a filename glob across all history

To trace *when* and *by whom* a specific piece of logic entered the codebase (e.g. "when was this `nextval` identity heuristic added?"), use `git log -S "<token>" --all -- "*<Filename>"` — a **filename glob**, not the full current path. Path-scoped `-S` (and even `git log --follow -S`) miss the lineage when the file later moved namespaces or directories: the path-scoped query returns only the rename commit, `--follow` returns one hop, and the true introduction stays hidden. The `--all -- "*File.cs"` glob form matches the token across every historical location of the file regardless of moves. Once you have the introducing commit, `git show -s --format='%H%n%an%n%ad%n%s' <sha>` gives author + date; note that pre-2011 introductions trace into BLToolkit (see [`predecessor-bltoolkit.md`](predecessor-bltoolkit.md)) and pre-PR-workflow commits (early linq2db history) carry no PR/issue reference at all — a direct push is the honest answer, not a missing link. (Surfaced tracing PR #5647's PostgreSQL `nextval` detection back to a 2013 direct push by the same author who later narrowed it.)

## Behavior-preserving refactor — verify a failing test against the base, don't reason about "pre-existing"

When you believe a refactor preserves behavior and a test then fails, do **not** reason about whether the failure was already there ("the original probably did this too"). Stash your change (or check out PR HEAD) and run the test: the pre-refactor code is the ground truth. When the change under test is a whole PR and its merge-base diverges from current master (`git merge-base origin/master origin/pr/<n>` ≠ `git rev-parse origin/master`), build the comparison worktree at the **merge-base**, not latest master — otherwise unrelated master drift since the PR last merged confounds the red/green attribution (PR #5450's Firebird/Informix/Sybase `UpdateFromSubquery*` regression was confirmed red on PR head / green on the exact merge-base it merged). This bit twice in one session refactoring the YDB scalar-subquery→CTE visitor — `ComparisonTest1` was asserted pre-existing but was green on HEAD (the fold-into-IN-less rewrite regressed it), and reviving a dead `or SqlSetOperator` branch that *looked* like original behavior regressed `CalledWithCorrectNames` (HEAD passed it 1/1). Both were only settled by running the base. Confirm regression-vs-pre-existing empirically — a behavior-exact claim about the original is cheap to test and has been wrong.

## Attribute a failure to the right layer before working around it

When a task fails through an external tool (a formatter, driver, build step, SDK), prove the defect isn't in *our* code before accepting "the tool is limited" — isolate it in the tool's underlying SDK or a minimal harness. (A `dotnet format` under-application looked like a tool limitation but was our `WellKnownFixAllProviders.BatchFixer` choice; the fix was a custom `FixAllProvider`.)

**A build that breaks on a toolchain bump: name the upstream change before proposing a fix.** Diff the artifact between the two toolchain versions (for an assembly: its `TargetFramework` attribute and assembly references), then trace that file's packaging history upstream to the PR that changed it and read its stated rationale. The fix is then chosen against the intended new behaviour, not just the symptom. (#5942: RC2 broke `netstandard2.0` F# compiles; the cause was dotnet/fsharp#20555, which packs the `net10.0` FSharp.Core into the SDK.)

## A driver defect nobody reported — post a workaround, don't build an invasive or racy fix

When the root cause is in an external driver and no user has reported the issue, an in-library fix that is invasive or still leaves a race is not offered as the answer. Report it upstream, post a measured user-side workaround on our issue, say we will not implement a fix without a user request, and wait for the upstream fix. Present a partial fix ("removes the hang, not the trigger") only as context for that decision, never as a recommended scope. (#6012: four in-library designs for FirebirdClient's stray cancel were each incomplete, racy or ~81 call sites wide — [`dead-ends.md`](dead-ends.md) → *PROV-FIREBIRD: fixing a cancelled token's stray server cancel*.)

## A .NET Framework crash only inside a native host — suspect the FPU control word

Delphi and C++Builder start with FP overflow, divide-by-zero and invalid-operation exceptions unmasked. .NET code called from such a host inherits that per-thread state.

- **Symptoms:** on x86 only, an `SEHException`, `STATUS_FLOAT_MULTIPLE_TRAPS` (0xC00002B5), or a stack overflow inside `clrjit.dll` while compiling a method.
- **Known triggers:** a `double` compared with `long.MaxValue`, and `NaN` / `±Infinity` constants.
- **Probe:** an x86 `net462` exe calls `_control87(0, _EM_INVALID | _EM_ZERODIVIDE | _EM_OVERFLOW)` from `msvcrt.dll`. Then either `RuntimeHelpers.RunClassConstructor` on the suspect type, or `RuntimeHelpers.PrepareMethod` over every method of `linq2db.dll` (generic ones once per definition). The sweep needs `[HandleProcessCorruptedStateExceptions]` and runs in a child process per variant.
  - **Make the probe x86 in the csproj and print `Environment.Is64BitProcess`.** An SDK-style net462 exe is AnyCPU and runs 64-bit, where nothing faults. Passing `-p:PlatformTarget=x86` to an incremental rebuild reused the AnyCPU exe, so rebuild with `--no-incremental`.
  - **`PrepareMethod` is a no-op for a method that is already compiled, and preparing one method can run other code.** Any managed exception — a failed bind caught in a type initializer, a plain `throw` — resets the x87 word (SSE stays unmasked) by the time `FirstChanceException` fires; re-arming in that handler holds through the `catch`, so hook it. Anything compiled after an un-re-armed reset was compiled masked, and it counts as passing when the sweep reaches it. Re-arm before every prepare. A JIT fault inside a type initializer the JIT runs while compiling another method is swallowed: the prepare returns OK and only the reset is left. So after a clean prepare that leaves the word reset, continue in a fresh process that first runs the earlier resetting types' initializers **unmasked** — reporting a `TypeInitializationException` wrapping an `SEHException` as that initializer's fault — then *retries* the method; a masked warm-up recompiles the initializer's post-reset callees masked and hides them (#6051 A-5). Resuming past it leaves that method unverified, and each fresh process re-runs the initializer on its next method (#6051: 51 resets instead of 12). A second reset on retry means the method cannot be verified. A failed bind resets on every attempt, so don't restart for one. Preloading every referenced assembly changes nothing: the resets don't come from assembly loading.
  - **`_control87`'s exception-mask bits are the union of both units**, so a one-unit reset still reads as masked; `__control87_2` (to see which unit moved) is exported by `ucrtbase.dll`, not `msvcrt.dll`.
  - **Generic code:** `PrepareMethod(handle, instantiation)` with `object` (or the parameter's single constraint) covers the body shared by all reference-type instantiations. Self-referential constraints close with an instantiation the assembly itself uses as a base type. Add a generic canary to prove that path faults.
- **Fix:** use integer math or bit patterns in linq2db. Build special values with `BitConverter.Int64BitsToDouble(<bits>)` at the point of use. A `static readonly` double built the same way still faults: once its class is initialized, the JIT folds the field into a constant. The host-side workaround is masking FP exceptions around calls into .NET. (#6042, #6051)

## Explain the mechanism before proposing the fix

And certainly before offering a choice between fixes. A remedy chosen from a symptom encodes whatever the symptom suggested, and a fix menu built that way asks the user to pick between options that may all answer the wrong question. Write the causal chain out first — what ran, in what order, in which process, and why that made the operation fail — then let the scope of the fix fall out of it. The same explanation that justifies a fix usually deletes half the candidates. (#5786)

A mechanism offered as the basis for the user's choice is traced to the code that produces the observed result. One inferred from a nearby call site is labelled reasoned in the question itself. (#6268 round 3: a cause guessed from an `isSingleConvert` call site led the user to pick a redesign; the real cause was an `Sql.Alias` wrapper, and the question had to be asked again.)

**When the chain names a malformed input, remove it; don't reroute it.** If the explanation ends at "X is built wrong, and consumer Y then misreads it", fix how X is built. Pointing X at a different consumer that happens not to misread it passes the tests, but it is a workaround: the next consumer that does read it hits the same defect. Test the fix by asking whether it still holds if the new target gains the behaviour the old one had. (#6220: a mistyped `ContextRefExpression` was moved from a projecting `SelectContext` to a non-projecting `TableContext`. The review rejected it, and the fix was to stop creating the reference.)

## A fix in cross-cutting core gets a core-layer regression test

When a bug surfaces through one consumer (e.g. `linq2db.EntityFrameworkCore`) but the defect lives in shared engine code (SQL AST, `ProviderDetectorBase`, an `IDataProvider` seam), add a provider/consumer-agnostic test at the core layer *in addition to* the consumer repro — the core test pins the general contract the fix restores, and proves the bug was never consumer-specific. (#5296: the EF `Issue5296Test` proved the `EnsureCreated` symptom, but the leak was in `ProviderDetectorBase`'s `AutoDetect` path; `ProviderDetectionDoesNotLeakConnection` in `DataConnectionTests` pins it directly — red across net462/8/9/10 pre-fix.)

## Proving a red test after the fix is committed

When you've already committed the fix and its test together (so the working tree is clean) but want to demonstrate the test is genuinely red without the fix, don't revert the commit or hand-edit core: `git checkout HEAD~1 -- <fix-file>` drops the pre-fix version of *just* that file into the working tree, leaving the (already-committed, or newly-added-and-uncommitted) test intact. Run → confirm red → `git checkout HEAD -- <fix-file>` restores the fix. Verify with `git status` that only the intended file changed before and after. (#5296: used to prove `ProviderDetectionDoesNotLeakConnection` failed `Expected Closed, was Open` on the pre-fix `ProviderDetectorBase` across all 4 TFMs, then restore for the green run. Pairs with *A fix in cross-cutting core gets a core-layer regression test* above.)

**Proving red during a *review* uses the PR's base ref, not `HEAD~1`.** The recipe above assumes the fix is your own most recent commit. On someone else's multi-commit PR `HEAD~1` is just another of the author's commits, so the pre-fix state comes from the **base**: in a worktree at the PR head, `git checkout origin/master -- <fix-file>` (or the merge-base) parks only the changed product file while every test — the PR's own and any you added — stays at HEAD. Restore with `git checkout HEAD -- <fix-file>`. This is also cheaper than the obvious alternative of standing up a second base-branch worktree, and it keeps the two runs otherwise byte-identical. Include the PR's *own* new test in the red run: if it doesn't also go red, you parked the wrong file. (#5802: three tests — the PR's plus two added for untested producers — all proved red against the pre-fix `JoinsOptimizer.cs` with everything else at PR HEAD, then green after restore.)

**In auto mode, get the go-ahead before you park.** The classifier may deny the test run that follows the park as *Irreversible Local Destruction*, leaving the tree parked. State the park → run → restore plan and wait for approval first; on a denial, restore with `git checkout HEAD -- <fix-file>` straight away. (#6109)

## A red/green result describes the *binary you ran*, not the source you have

Any technique that parks the fix to demonstrate red — `git stash push -- <source paths>`, the `git checkout HEAD~1 -- <fix-file>` recipe above, a base-branch worktree — leaves **pre-fix build output** behind. Rebuild the affected project after restoring the source, before *any* later run of it, including runs whose purpose has nothing to do with the red check. A stale binary reproduces as a failure that looks like test-order pollution or a Heisenbug, and the natural next moves (instrument, hunt the "polluting" fixture, re-run the full suite) each cost a build-and-run cycle. Two cheap guards: rebuild immediately after restoring, and when a test passes in isolation but fails in a full run, confirm the build's provenance *before* hypothesizing pollution — "which build did this exe come from?" is one `git status` + one timestamp away. (Cost on #5780: two full EF10 suite runs plus a diagnostic build to discover the "order-dependent" failure was the pre-fix binary from the stash experiment, because the red check rebuilt EF10 and the restore-rebuild only covered EF3/EF9/EF8.)

**Restoring by copy can skip the rebuild entirely.** `Copy-Item` (and `cp -p`) keeps the copied file's old `LastWriteTime`, so a source file parked in a scratch folder and copied back looks *older* than the build output, and MSBuild's incremental build does not recompile it: the "green" run executes the red binary. Restore with `git checkout` / `git stash pop`, which write a fresh timestamp, or touch the file after the copy (`(Get-Item <file>).LastWriteTime = Get-Date`). The tell is two runs that should differ giving numbers identical to many digits: that says the binary did not change, so check its provenance before building a theory on the result. (2026-12-15: four red/green pairs agreed to 16 digits, which was read as "the test configuration hides the code path" and cost a day.)

## `The LINQ expression could not be converted to SQL` right after changing a query marker's signature — check the builder's arity guard

A `MethodCallBuilder` is registered by name (`[BuildsMethodCall(nameof(LinqExtensions.Foo))]`) but *admitted* by its `static bool CanBuildMethod(MethodCallExpression call)`, and those guards routinely pin the argument count — `call.Arguments.Count == 3`. Add or remove a parameter on the marker and the guard silently stops matching: the builder is never asked, the marker method survives into the executed tree, and the failure surfaces as a bare `LinqToDBException : The LINQ expression could not be converted to SQL`, which names neither the marker nor the arity. Nothing in the build catches it, because the marker still compiles and still throws its own "must not be invoked directly" only if actually called.

So treat a marker's signature and its `CanBuildMethod` as one edit, and when that exception appears immediately after reshaping a marker, read the guard before anything else. The same coupling is the reason a marker-signature change belongs in a work plan's impact map. (Surfaced 2026-09-19 on #5708: splitting `UnpivotMulti`'s groups into a name array plus a flat column array took it from 3 arguments to 4, and five previously-green tests — including the untouched functional one — failed with that message until `UnpivotBuilder.CanBuildMethod`'s `== 3` became `== 4`.)

## Triangulate to localize a defect to a code path before reading the implementation

When a failure could live in any of several code paths, localize it empirically before spelunking the source: hold the data fixed and vary **one axis** across a known-good case and the failing case. The narrowest axis that flips pass→fail names the responsible path. On PR #5450 a KeyedQuery eager-load returned empty children for a 9-member composite key; three one-axis variations settled it cheaply — 9-member key under the *Default* strategy worked (so the data + correlation were sound), a *7-member* key under KeyedQuery worked (so KeyedQuery's mechanics were sound), and only the *9-member* KeyedQuery case failed — pinning the bug to KeyedQuery's nested-`ValueTuple` (>7-member) handling, which then made the offending projection obvious. Cheaper and more reliable than reading hundreds of lines first; also distinguishes "two separate defects" from "one" (here a build-time crash *and* a downstream projection bug both keyed off the same >7-member nesting).

## A cached object that retains too much — try reconstructing it before calling the fix a redesign

When a long-lived cache pins something it shouldn't and the retaining edge turns out to be a *captured framework service*, the reachable fix is usually not "stop caching" or "redesign the cache". It is to **rebuild that service from its own dependencies, omitting the one that carries the unwanted reference** — most framework service types take their collaborators as constructor parameters, and the offending one is frequently optional.

Check three things before concluding a redesign is required: whether the type has a public constructor taking its parts; whether the unwanted dependency is optional there (a defaulted / nullable parameter is a strong signal the framework supports omitting it); and whether the framework **already constructs one that way itself** — if it does, copying that call site is both the cheapest fix and the precedent that justifies it.

Note the honesty check on the way out: reconstructing without a dependency is a real behavior change (the omitted collaborator no longer observes what flows through the rebuilt object), so state it and put it in the release notes rather than presenting the fix as inert.

(Surfaced on PR #5780. A process-cached `EFCoreMetadataReader` captured the context's `IDiagnosticsLogger<Query>`, whose `Interceptors` property holds the `CoreOptionsExtension` and so the application service provider. The conclusion offered was that the retention was inherent to the caching design and needed a redesign; the maintainer asked *"can we pass logger factory instead of the logger to reader?"* — and `DiagnosticsLogger<T>`'s constructor takes `IInterceptors? interceptors = null`, which EF's own `ServiceProviderCache` already omits when it builds a logger. A six-line change, red test to green. Localising the chain in the first place: [`retention-debugging.md`](retention-debugging.md).)

## A probe that contradicts the predicted mechanism — check you're not reading a *published* artifact

When an empirical probe's numbers disagree with the mechanism you predicted, do **not** conclude the mechanism is falsified until you've confirmed you're observing the state itself rather than something *derived* from it. Throttled heartbeats, buffered logs, atomically-replaced snapshot files, and cached projections all lag or freeze independently of the counters they report — so the artifact can look "wrong" while the mechanism is exactly as predicted.

The tell is a number that is suspiciously *self-consistent* rather than merely wrong (e.g. an observed `completed` that always equals `total`, whatever the input) — that's a publication boundary, not a counting bug.

Settle ordering / re-entry questions by instrumenting the code path directly instead: a temporary hook that appends `new StackTrace(false)` plus the identifying state (test id, iteration counter) to a file answers "who calls this, how many times, from where" definitively, where an output file cannot. Revert the instrumentation before committing.

**A frame's type name names the branch that ran, not the reason it ran — read the dispatcher before concluding anything from it.** A stack trace is strong evidence about *what* executed and weak evidence about *why*, yet a concrete type name in a frame reads like a cause and invites a story built around it. Before treating a frame as diagnostic, open the method that selected it: dispatch is usually name- or option-driven, so the frame you are looking at is the *correct* branch for the input, and the failure lies elsewhere. The tell that you have skipped this step is a finding phrased as "X is being used even though Y was selected" — that claim is about the dispatcher, so it cannot be supported by the frame alone. (Surfaced on #5786: `ClickHouseOctonicaDataProvider..ctor` in a "Cannot load assembly Octonica.ClickHouseClient" trace was written up as *the provider detector probes every client variant blindly*, and presented as a confirmed second bug. `ClickHouseProviderDetector.DetectProvider` matches on the provider-name string and only touches the matching variant — the connection simply *was* the Octonica variant, so the frame was correct and the whole finding evaporated. One `Read` of the detector would have prevented it.)

**Scope a fix from the cause's precondition, not from a property the symptoms happen to share.** Once the cause is known, the set of sites needing the fix is the set that can *satisfy that cause* — not the set that resembles the reported ones. Substituting a shared surface property for the precondition inflates the change, and the inflated version is harder to justify and to review. Derive the discriminator explicitly, then apply it site by site. (Surfaced on #5786: a spurious error dialog was traced to LINQPad calling a driver method *before it downloads the connection's database client*. The first proposal moved six call sites off the modal path because all six "recover and continue" — but only two could run before the download **and** need a client; the other four run during query execution, where the client is present, and each leaves the user with something subtly wrong rather than merely unknown. Correct scope was two.)

**A refuted mechanism does not refute the finding — the cause you named may be real but *unreachable behind an earlier guard*.** When instrumentation disproves your stated mechanism, the correct conclusion is usually "wrong cause, same defect", not "no defect": a function with several sequential decline paths will bail at the *first* one, so a genuine gap further down never fires and looks falsified. Say which one you proved and which you only hypothesised, and don't quietly promote the hypothesis into the write-up. This is the complement to *Measure, don't hedge a finding* — that rule says a refuted **finding** is dropped rather than demoted; this one says a refuted **mechanism** leaves the finding standing and only invalidates the attributed cause. (Surfaced on #5701: a silent row-loss finding was attributed to `Join` missing from `TryFlattenNestedGroupJoin`'s operator map. Logging every decline path showed nothing threw at all — two structural guards declined first, so the `Join` gap was real but never reached. The row loss reproduced exactly as reported; only the cause changed, and the unreached gap was recorded in the issue as explicitly not-confirmed.)

**When instrumenting to find *which* branch bails, log the full discriminating state on the first pass.** A summary — the node's `ToString()`, a type name, a counter — usually narrows it to a branch and then leaves the actual question open, costing a second build cycle to add the two fields you needed all along. Dump the parameter names, the declared types, and the referential identity you are about to test, not a rendering of the expression. Build cycles are the expensive part of this loop; the extra `sprintf` arguments are free. (Surfaced on #5701: a guard-level probe printed the offending lambda body and established that a result selector was "not the identity", but proving it was a *positional field-wise copy of that same parameter* — the whole point — needed the parameter's name and type, so the run had to be repeated.)

(Surfaced on PR #5726: `[Repeat(3)]` and `[Repeat(5)]` both showed `completed == 2` in the heartbeat file, which read as disproving per-iteration re-entry. The action really did fire once per iteration — but after the done-latch tripped, passing bookings were no longer forced writes and `MarkDone` returned before its `Publish`, so the file froze while counting continued. A stack-trace probe settled it in one run.)

## Probing plumbing — pick an input that fails *before* the expensive step

When what's under test is the wiring rather than the payload — does this `.cmd` hand its quoted spec through to `pwsh -File` intact, does the wrapper forward `$(var)` — choose an input that proves the wiring and then dies cheaply. Running the real invocation to check the *first* line of behaviour also runs everything after it.

On #5864, confirming that `sqlserver.2022_2025.cmd` passed two comma-separated `name|port|image` specs through `cmd` → `pwsh -File` was done by invoking the real script. The proof arrived in the first line of output — `=== Attempt 1 of 3: starting mssql2022, mssql2025 ===` — and the next line began pulling a multi-GB Windows container image, which had to be aborted and left an orphaned `docker` client holding the pull open. A deliberately bogus image name in the spec would have printed the identical proof and then failed in a second.

## A provider-specific *rendering* bug needs no provider — build the SQL offline

When the defect is in what gets **rendered** rather than in what the server does with it, a container, a connection and a schema are all unnecessary cost. Build the provider, construct the statement, and render it:

```csharp
var provider = OracleTools.GetDataProvider(OracleVersion.v12, OracleProvider.Managed);

using var db = new DataConnection(new DataOptions()
    .UseConnectionString("dummy")          // never opened
    .UseDataProvider(provider));

var optimizer = provider.GetSqlOptimizer(db.Options);
var factory   = optimizer.CreateSqlExpressionFactory(db.MappingSchema, db.Options);
var sb        = new StringBuilder();

provider.CreateSqlBuilder(db.MappingSchema, db.Options).BuildSql(
    statement, sb,
    new OptimizationContext(
        evaluationContext           : new EvaluationContext(),
        dataOptions                 : db.Options,
        sqlProviderFlags            : provider.SqlProviderFlags,
        mappingSchema               : db.MappingSchema,
        optimizerVisitor            : optimizer.CreateOptimizerVisitor(false),
        convertVisitor              : optimizer.CreateConvertVisitor(false),
        factory                     : factory,
        isParameterOrderDepended    : false,
        parametersNormalizerFactory : provider.GetQueryParameterNormalizer),
    aliases            : new AliasesContext(),
    nullabilityContext : null);
```

The in-repo precedent is `QueryInheritanceTests.QueryTable<T>`. `SqlTable.Create<T>(db)` builds the table from mapping, so a `[Table("…")]` attribute is enough to control the name.

Two things this buys beyond speed. It reaches statements ordinary LINQ cannot express — `SqlTruncateTableStatement`, `SqlCreateTableStatement`, and the `SqlFragmentStatement`s that `IDmlService.BuildCommandScenario` produces, which is where provider-specific DDL and identity/reset SQL live. And it makes the **control** almost free: render a second statement that exercises the neighbouring path in the same run, so a difference is attributable to the change rather than to the input.

(Surfaced on #5673: an Oracle truncate-with-identity-reset block was found to have lost SQL-string-literal escaping. With no Oracle container running, one offline render for a table mapped `[Table("O'Brien")]` produced `EXECUTE IMMEDIATE 'SELECT "SIDENTITY_O'Brien".NEXTVAL FROM dual'` — the literal closing early — alongside the DROP path's correctly escaped `'DROP TABLE "O''Brien"'` from the same file. Two minutes, no container, and the pair is the whole finding.)

## Instrument the population, not just the flagged subset — otherwise there is no denominator

When instrumenting to answer *"does shape X ever occur?"*, log **every** occurrence with a flag, not only the ones that match X. A log containing just the matches cannot distinguish "1 in 1000" from "1 in 1" — and that distinction is usually the entire finding, since it decides whether a hazard is rare-but-live or an artifact.

This is a different failure from *"a control that passes in every arm measured nothing"* (see [`evidence-discipline.md`](evidence-discipline.md) → *Probes, instrumentation and controls*): there the probe cannot discriminate; here it discriminates perfectly and you cannot calibrate the result. The fix costs one field — emit `flagged=true|false` on every call and `Group-Object` at read time.

(Surfaced on #5673 investigating whether a combined-eager plan can order its harvesters unsafely. The first probe logged only *mixed* plans; one line came back, which was uninterpretable, and the re-run cost a second ten-minute suite pass. Logging every plan gave the answer in one line: **86 plans built, 1 mixed, 0 inverted** — enough to down-scope the finding from a latent bug to a robustness gap.)

## Instrumenting the expression builder — format the probe's data at the call site

Two traps in `Source/LinqToDB/Internal/Linq/Builder/` cost a full build each, and both look like they should compile.

`ExprCacheKey` — the translation cache's key — is a **private nested `readonly struct` inside `ExpressionBuildVisitor`**, so a probe helper class cannot name it even from the same namespace (`CS0246`). The same applies to any of that file's nested key types. Don't try to give the helper a typed API and don't widen the type's accessibility: build the identity as a string *at the call site*, where the members are in scope (`$"{cacheKey.Flags}|{cacheKey.SelectQuery?.SourceID}|{cacheKey.Expression}"` is enough to correlate a write with a later read), and have the helper take `string`. That also sidesteps needing the cache's custom `IEqualityComparer` inside the probe.

And don't reach for `?.` on a value the compiler has just proven non-null through a `[NotNullWhen(true)]` `out` parameter — `translated?.ToString()` right after `if (!TryGetValue(…, out translated)) return false;` widens the flow state back to maybe-null and breaks the *existing* code below it (`CS8604` at `SequenceHelper.HasError(translated)` and `DebugCacheHit(…)`), which reads as though the probe found a pre-existing nullability bug. Pass the value directly.

(Both surfaced on #5884 instrumenting `RegisterTranslatedSql` / `GetAlreadyTranslated` to trace translation-cache priming; each was one wasted incremental build in a six-arm probe.)

## Stack-depth flakes (`StackGuard` hops) — probe the JIT tier before resizing

A stack-depth test failing on a random leg (`Too many stack hops (> N)`) is usually a margin problem: frames are larger while code still runs tier-0 JIT, and when it is promoted depends on timing, load and the PGO profile earlier tests leave. Settle it with three runs before touching the numbers: `DOTNET_TieredCompilation=0` (optimized from the start, should pass), `DOTNET_TC_CallCounting=0` (never leaves tier 0) and `DOTNET_TieredPGO_InstrumentOnlyHotCode=0` (instrumented code first: its frames can be larger than plain tier 0). Size the limit against the largest result; a pass at tier 0 alone proves nothing. (#6912: `TestPreserveExceptionOnHop` needed 3, 5 and 6 hops with a limit of 5, so the tier-0 run passed while CI failed.) Run them in the `Azure` configuration, which sets `Optimize=true` as CI does (`Tests/Directory.Build.props`); a Debug build is never optimized, so tiering changes nothing there. A hop limit is a ceiling, since a run takes only the hops it needs, so raising it costs nothing. (#6582/#6578: `TestExpressionVisitorHops(10)` needed 11–15 hops at tier 0 on Windows, ≤ 10 optimized.)

**Count the hops from `pwsh`: no build and no queue slot, under a minute.** Load an existing `linq2db.dll` of a TFM the running `pwsh` can load, and compile a copy of the test's visitor with `Add-Type`. Set `Configuration.TranslationThreadMaxHopCount` to 100, walk the test's tree on a new thread with a 1.5 MB stack (the Windows default for pool threads), and count the distinct thread ids. Repeat the walk about 40 times in one process, so that the tier changes are covered, and start one process per JIT setting: the variables are read at startup. Then run it with the old and the new limit and compare the exceptions. The result is about the copy, so say so in the PR. (#6912: three queued test runs had passed without reproducing the failure.)

**The opposite sign, "no exception thrown" from a case that must run out of hops, is usually a bigger stack, not smaller frames.** On Linux, glibc keeps the stack of a finished thread and gives it to a new one when it is at most 4 times the requested size, so a test that starts a thread with a large `maxStackSize` can enlarge a later thread-pool thread. GitHub's Ubuntu image raises the default stack to 16 MB, so 64 MB is reused there and 65 MB is not; with the usual 8 MB the limit is 32 MB. Check three things before blaming the JIT:

- Which test in the process asks for its own stack size (`git grep "new Thread("`, the second argument), and when it was added.
- What stack the pool threads really have: call `pthread_getattr_np` on the thread itself. Reuse is a race, so loop until a new pool thread has the large stack; one run without it proves nothing.
- Whether the frames can change at all: in `Azure`, `linq2db.dll` is built with `DisableOptimizations`, so its own visitors take the same stack in every JIT mode. Only the walk through the BCL `ExpressionVisitor` varies.

Give such a case a measured margin for a large stack too, and run it with `docker run --ulimit stack=` at 8 MB and at 16 MB. To get the failure on every run, on Windows too, give all pool threads a large stack with `DOTNET_Thread_DefaultStackSize` (hex bytes, `4000000` for 64 MB). `DOTNET_DefaultStackSize` doesn't change them on .NET 11, so a control run with it passes and proves nothing (#6822). (`TestSqlVisitorHops(2)` after #6585: 11 of 288 Linux legs red. Three 16 MB stacks hold 53,809 levels, 108,049 with one of 64 MB, and the tree has 100,000.)

## Timing-sensitive (flaky) bug — don't perturb hot paths with per-call I/O

When a bug is order- / timing- / cache-state-sensitive (flips pass↔fail across otherwise-identical runs), instrumentation that does **per-call I/O in a hot path masks it** — the I/O latency changes timing enough to hide the failure. On the #5657 aliasing race, adding `File.AppendAllText` to the `SelectQuery` constructor (hit on every query node) turned the failing test green; the bug only reproduced once the I/O was removed. Instead: stash diagnostic state cheaply on the object (e.g. capture `Environment.StackTrace` into an `internal` field at construction) and write it out **once, at the failure site** (the throw / assertion). That pins the culprit — e.g. the exact `CloneQuery` call-site that created the orphaned node — without altering the timing that produces the bug. Capturing a stack into a field is CPU-only and far less perturbing than file I/O; if even that masks it, narrow the capture to the suspect id range.

## Proving a race — signal-gate the hand-off, don't stagger by wall clock

To demonstrate a race you have to make the interleaving happen, and the instinct is to widen the window with a `Thread.Sleep` and start the second thread after a delay. That fails whenever the vulnerable window sits **after** an expensive operation, because the wall-clock stagger you pick lands inside that operation rather than after it — both threads then pass the contended read before either publishes, and the run comes back green. Green here is not evidence: it looks exactly like a refuted finding while the mechanism is untouched.

Make the hand-off explicit instead. Inside the instrumentation, tag each entry with an `Interlocked.Increment` counter, have the *second* caller block on a `ManualResetEventSlim` until the first has reached the window, and have the first set that event at the window's start. The second thread's contended read is then guaranteed to land inside it, and the result is a clean yes/no rather than a timing lottery. Give the wait a timeout so a refutation can't hang the run.

Two things to carry into the write-up. Log the **facts** rather than inferring them — thread id, the state each caller read, and whether its lookup hit or missed — because a green run otherwise cannot distinguish "the window is unreachable" from "my probe never entered it", and those have opposite consequences for the finding. And state plainly that a signal-gated hand-off shows the interleaving is *possible*, not that it occurs naturally under load; that is the standard way to demonstrate a race, but it is weaker evidence than a natural repro and the finding should say so.

(Surfaced on #5844's `CompiledTable<T>` learn window. Two natural-timing attempts came back green — the fact log showed both threads' `TryGetValue` preceding either publication, because the window opens only after the query *build*. The signal-gated version landed on the first try: `seq=2 … hit=True covered=False`, and the second caller executed the first one's query — a query-filter bypass returning 7 rows where 1 was correct.)

## Measuring a query build's stack use

A stack regression (`Stack overflow.` on CI, `StackUseTests.LargeOrFilterInSmallStackThread`'s 80 KB budget) is a number, so measure it rather than reasoning about frame counts. A local thread-size red is usually not available: see [`dead-ends.md`](dead-ends.md) → *EXPR-TRANS: reproducing a Linux-only `StackUseTests.LargeOrFilterInSmallStackThread` stack overflow on Windows*.

- **Whole-build peak, uninstrumented (Windows).** Run the query on a 16 MB thread after `Query.ClearCaches()`. Afterwards, from that thread, `VirtualQuery` the address of a local to get the stack's `AllocationBase` and top, then walk up from `AllocationBase` to the first region with `State == MEM_COMMIT` (`0x1000`) and no `PAGE_GUARD` (`0x100`). Its distance to the top is the deepest the stack reached: commit only grows, at 4 KB resolution. This catches every recursion, not just the one you suspect.
- **Attributing the peak to a site.** Wrap the suspect recursive method (e.g. `ExpressionEqualityComparer.UpdateHashCode`) in a counting wrapper that records the minimum address of a local and a three-frame stack at each new minimum. The wrapper adds a frame per level, so it overstates the depth: use it for *where*, and the committed peak for *how much*.
- **Noise.** Repeated runs of one tree spread by about ±8 KB (JIT tier state, test order), so take three or more processes per tree and compare ranges, not single values. Build any deep probe expression on the test thread, not on the small one.

(#6185 A-8: master 53–65 KB, the regressed head 78 KB, the fix 53–65 KB for the plain query.)

## Perf work — a work count is not a time measurement, and a corpus aggregate is not the case you're fixing

Counting operations (node visits, call counts, allocations) is the cheap and often decisive way to
gate a performance idea, but two inference errors turn it into a wrong conclusion. Both were made and
caught inside one 2026-08-12 session.

**A share-of-work is not a share-of-time.** Instrumentation showed weak-join dependency scans were
~25% of *all SQL-visitor node dispatches* for the target shape, which was reported as if a 71%
reduction there were worth ~17% of the work. It wasn't: the shape performed ~70 700 dispatches inside
a ~4.5 s build, so visitor dispatch was ≤1% of runtime and the true ceiling was ~0.2%. Before quoting
a reduction as a benefit, establish what fraction of *runtime* the instrumented subsystem owns — a
ratio whose denominator is itself a small slice proves nothing about wall-clock. Verify with a
profile or an A/B timing run — and ask before launching one, since it occupies the machine).

**A corpus aggregate can hide the pathological case that motivated the work.** The full 10 415-test
suite put the same scans at 0.82% of dispatch with a projected 0.62× speedup, which read as "stop" —
but the motivating shape was nowhere in that distribution. Measure the motivating case *in isolation*
as well as the corpus, and say which metrics are dilution-sensitive: a **share of total** shrinks as
you add unrelated tests, whereas a **maximum** and a **per-call ratio** do not (adding tests can only
raise a max). When a slice is used as evidence, justify the slice — a filtered
join/eager-loading-only run reported a max of 3 candidates per call where the unfiltered suite showed
8, because the filter was chosen before the metric was.

The corollary is that a negative result from counters is only a *gate*, not a verdict: the same
counters that killed the batching idea also localised the real cost (38 460 lambda compiles for
`default(T)`), which was 10× larger and in a different subsystem entirely.

**Once a run shows the candidate is *worse*, stop — don't quantify how much worse.** The magnitude of a
regression carries no decision value: the change is discarded either way. Re-running it, widening the
sweep range, or establishing the exact percentage spends real wall-clock on a number nobody will act on
(a re-sweep to establish "+32%" on #5614's stack-use probing cost ~45 minutes and changed nothing).
Bound the sweep so a regression bails out cheaply — test the baseline-passing point first, and abandon
the candidate the moment it fails there. Report *"worse than baseline, discarded"* and move on. Spend
measurement time only on changes that improve or are neutral, where the size of the gain is what decides
whether to ship.

Mechanics — writing the benchmark, the traps in this repo's BDN setup, and reading a `dotnet-trace`
profile — are in [`measuring-query-build.md`](measuring-query-build.md).

## To settle a claim about *git's own* behaviour, build a throwaway fixture repo

When the open question is what **git** does — does this hook fire, is this state shared between worktrees,
what does this command leave HEAD pointing at — don't reason about it and don't experiment on the real
clone. Build a purpose-made repo pair under `.build/.agents/`: `git init` a submodule repo, `git init` a
superproject, `submodule add` the first into the second, then drive the actual command. It is a few seconds
per run, it isolates the variable completely, and — the part that matters on a shared clone — a wrong guess
costs nothing, where the same probe against the live repo can repoint the real submodule's metadata.

This settled three claims in one sitting on #5820: `git worktree add` **does** fire `post-checkout` (with
`$3 = 1` and cwd set to the new worktree, confirmed for relative `core.hooksPath`, absolute
`core.hooksPath`, and the default `.git/hooks` location); a linked worktree gets its **own** submodule git
dir at `.git/worktrees/<id>/modules/<name>` on git 2.55, leaving the shared `core.worktree` byte-identical
— refuting a long-standing corpus warning; and `submodule update --init` leaves a detached HEAD whose
commits are orphaned on the next attach.

**The same fixture is the red regression test for a CI / shell / git change, which usually has no other one.**
Read the heading as covering this too: the trigger is not only "what does git do in the abstract" but "what
does *this* command sequence do to the repository". A pipeline step's logic — clone, add, commit, push,
rebase-on-rejection — cannot be unit-tested, and its interesting cases are races CI will not reproduce on
demand, so a scratch origin is the only way to make a suspicion red before proposing a fix. Assert on the
resulting refs and file **contents**, not just exit codes: the failure worth catching is the one where every
command succeeds and the tree is wrong. Build the *disjoint* case deliberately — if the file the probe writes
is also the file the other actor wrote, a loss is invisible. (On #5819 three replays covered a change that the
PR's green `test-all` could not exercise at all: the `--sparse` clone + `git add --sparse -A` pairing,
including the new-file and new-directory cases the PR's own verification run had no way to reach; a
shallow-clone rebase race that silently reverted a baseline an earlier leg had pushed, found only once the
probe used files the two legs did not share; and the one-token fix, confirmed over two rejection rounds.)

Three traps that cost runs, all worth pre-empting:

- **A local-path submodule needs `protocol.file.allow`, propagated to *child* git processes.** `git submodule
  update` spawns `git clone` in a separate process, and **repo config is not inherited** — only `-c` /
  `GIT_CONFIG_COUNT` + `GIT_CONFIG_KEY_0` + `GIT_CONFIG_VALUE_0` reach the child. Writing
  `protocol.file.allow` into the superproject's `.git/config` looks right and fails with
  `fatal: transport 'file' not allowed`.
- **`--depth` is silently ignored for a local-path clone.** `git clone --depth 1 /path/to/fixture` prints
  `warning: --depth is ignored in local clones; use file:// instead` and clones the full history — so a probe
  aimed at *shallow* behaviour tests nothing while appearing to pass, and a shallow-specific defect reads as
  refuted. Use a `file:///…` URL. Same class as the trap above: a local-path fixture quietly behaving unlike
  a real remote.
- **Distinguish a fixture artifact from the defect under test.** The first trap surfaced *through* the hook
  under test, whose swallowed stderr reported only "offline or clone failed" — so a fixture problem
  presented as a hook defect and sent the investigation the wrong way. When the thing you're testing
  swallows errors, unwrap them in the fixture (run the inner command directly) before believing a failure.

## A credential that is *present* is not a credential that is *used* — probe with a deliberately invalid one

When a command carries a token and the server still refuses it as anonymous, the instinct is to conclude the
token is missing or wrong, and the reflex fix is to add a token that is already there. The claim to test first
is whether the credential is **sent at all**, and there is a one-command probe for it: run the same command
with a *deliberately invalid* credential. If it **succeeds**, the credential was never transmitted; if it
fails with an authentication error, it was. Two runs, no build, and the answer discriminates the two
explanations that reading the command cannot.

The recurring instance is git over HTTPS against a **public** repository. Git sends HTTP credentials only
after a `401` challenge (libcurl's `CURLAUTH_ANY` discovers the scheme first), and GitHub never challenges an
anonymous read of a public repo — so a `https://<token>@github.com/...` clone is inert, authenticates nothing,
and counts against the anonymous quota until GitHub's unauthenticated-download throttle kills it:

```
fatal: remote error: GitHub is temporarily limiting some unauthenticated downloads to protect the
stability of the platform. Please retry later or authenticate.
```

Two things are needed together, and either alone is silently useless: `-c http.proactiveAuth=basic` (git
2.46+) so the credential goes out unprompted, and a **complete** credential — `x-access-token:<token>@`, since
with only a username git falls into the password-prompt path and dies with `could not read Password`. `git
clone -c <key>=<value>` writes the setting into the new repo's config, so a later `fetch` in the same clone
inherits it. Pushes are unaffected either way: `git-receive-pack` does issue a `401`.

The property that makes this worth preferring over a retry-loop: with `proactiveAuth` a read **cannot** fall
back to anonymous, so a later success is itself evidence the credential is being accepted, and a wrong
credential form fails loudly rather than quietly going anonymous. (Surfaced on [#5841](https://github.com/linq2db/linq2db/pull/5841)/[#5859](https://github.com/linq2db/linq2db/pull/5859),
where three test legs died on the throttle while `BASELINES_GH_PAT` sat in every baselines clone URL. The
bogus-token probe settled it in two calls, against a mental model — "we need to add the token" — that the
code had already satisfied.)

## A test's pass/fail is observed, never inferred — including the red baseline

Never state that a test passes **or fails** without having run it. Claiming a repro is "red" by reasoning
about the bug mechanism is the same error as claiming a fix works by reasoning about the change, and it is
the easier one to make because the mechanism argument feels like evidence. If you haven't run it, write
*"expected to fail (not yet run)"* — never "red" / "failing".

The failure mode is concrete: a #5364 connection-leak repro was asserted red, and on execution it
**passed** — the committed WIP tests did not reproduce the bug at all, so every conclusion drawn from the
"red baseline" was about a test that was green. This is the red-side complement of the
[`AGENTS.md`](../AGENTS.md) rule *never claim a fix works on reasoning alone*.

## A mutation used to prove a red arm has to satisfy the analyzers too

Injecting a defect to show a test can fail is only evidence if the mutated tree **builds**. In this repo
`dotnet_analyzer_diagnostic.severity = error` applies to `Source/` and `Tests/` alike, so the natural
mutations trip a rule rather than a test: collapsing a conditional to a constant hits
[`MA0140`](https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/MA0140.md) (*both if and
else branch have identical code*), deleting a call leaves its helper or its `const` unused, and dropping a
parameter's only use can trip an unused-parameter rule. The result is a **non-zero exit with zero tests
run**, which is indistinguishable at a glance from the red you were trying to produce — the same
wrong-reason failure as a control that exits non-zero because it could not find its inputs.

Prefer a mutation that changes a **value, not a shape**, so every symbol stays used and no branch becomes
redundant:

- point a metadata-name constant at a type that cannot resolve (`"System.Half"` → `"System.HalfMutated"`);
- swap one ratio constant for a neighbour (`TicksPerDay` → `TicksPerHour`);
- invert a bail (`if (offset < 0)` → `if (offset >= 0)`);
- turn a guard's `return false` fall-through into `continue`, which removes the refusal while leaving every
  admitted case intact;
- narrow a pattern rather than deleting it (`is IPropertySymbol p` → `is IPropertySymbol { IsStatic: true } p`)
  when the mutation must keep using the matched variable.

Read **which** failure you got — the predicted test name, not merely a non-zero exit — before recording the
arm. On #5873 an `MA0140` build error was one glance away from being logged as the red arm it was meant to
produce.

## Confirm a conclusion against the primary artifact, not a tool's self-report

When a conclusion rests on something a tool *reports about itself* — a progress line, a status field, a
banner, an arch or TFM label — confirm it against the **primary artifact** (the actual command line, the
config, the invocation) before building on it. Labels report what a tool believes; artifacts report what
ran.

A path name is a label too. On #5614 the MTP line `(linq2db.Tests.exe|net462|x86)` was dismissed in favour
of the invocation path `net462\main\x64\linq2db.Tests.exe`, and the analysis built on "the netfx legs are
32-bit" was retracted. The primary artifact is the binary. Its CLR header read `I386, ILOnly,
Requires32Bit`, because the SDK defaults a .NET Framework exe published with no RID to win-x86. The legs
*were* 32-bit, and the `x64` in the path is just our name for that artifact half. It took #6128 to measure
the header, after three SQL Server legs died out of address space in one release run. The header takes
one read; trusting the wrong label cost a correct analysis twice, in opposite directions:
[`testing.md`](testing.md) → *The runner's arch tag is the PE machine type*.

## Anchor a log extraction to its query — a global grep answers a different question

A test-run log interleaves many queries: setup, `CreateDatabase`, and the test's own. Grepping globally
for a header or value pattern and taking the first match — or the distinct set — answers a *different*
question than the one asked, and the answer is plausible enough to report.

Locate the line for the specific query first (a table name, a distinctive predicate), then walk to its
associated metadata: `Select-String` for the query to get its `LineNumber`, then scan **backwards** for
the nearest preceding header. State which query a quoted value came from. Extracting a trace header with
`grep -o -m 4 -E "^-- SQLite..."` returned `-- SQLite.MS SQLite`, nearly reported as "the custom
provider's name does not leak into baselines"; anchoring to the test's own query and scanning back gave
`-- SQLite.MS.MaxInList1 SQLite` — the opposite conclusion. The first match had come from the
`CreateDatabase` step.

## Empirical + regression-test evidence is the standard for translator engine behaviour

When translator code relies on a documented engine construct for provider-specific null / short-circuit /
type-coercion behaviour — Access `IIf` short-circuiting around `CStr(NULL)`, Oracle `||` empty-string
identity, Sybase `''` storage — do **not** raise the absence of a primary-source docs citation as a
finding. The codebase's definition of "verified" is a regression test that exercises the path, and a
comment saying *"verified empirically by test X"* is sufficient documentation. Speculative
"what if a future engine version reverts this" worrying is not a defect; the Access SQL engine has had
`IIf` short-circuit since 1992. (Raised on #5504 against the Access `IIf` comment and dismissed.)

Flagging **is** warranted for the inverse cases: an *undocumented* engine quirk being relied on ("this
passes today but isn't documented anywhere"), or behaviour that has been observed to vary across engine
versions.

## For an unreachable-code finding, prove whether the capability is *needed*

Proving unreachability is half the work. Unreachability alone leaves two live options — wire it up, or
delete it — and choosing between them is a design call you're handing back to the author. Establishing
that the behaviour already works *without* the dead code turns the finding into a clean deletion and
removes the judgement call; establishing that it **is** needed turns it into a real defect rather than a
cleanliness nit.

So look for existing tests that exercise the shape the dead code claims to serve. If they pass, name the
path that already provides it and recommend removal. Only propose wiring it up when no existing coverage
produces the wanted behaviour. On #5750 `MergeProjectionHelper.CanMerge` was reported unreachable with a
recommendation to let the author wire-up-or-delete; the maintainer's answer was *"well, prove it is needed
with test first maybe?"* — two existing tests already projected a composite with a divergent member under
`UNION ALL` on every provider and read both rows correctly via the branch-at-a-time path, so the
per-member granularity the hook existed for was already there and it became a straight removal of the
hook, its delegate and its ctor parameter.

## Repairing dead or broken code — its payload and its conditions are in scope

Finding a guard that cannot fire, the instinct is to frame the choice as *delete it* or *restore it as written*, then argue against restoring because the code as written would do something undesirable. That is a false dichotomy, and it hides the option that is usually correct: fix the **payload** too. The tell is catching yourself arguing that a repair is unsafe — if restoring the block as written is wrong, that is an argument about the block's body, not an argument for deletion. The same applies to the condition: a broken predicate is often also a redundant one, and carrying its clauses forward verbatim while fixing the bug ships the redundancy with your name on it. Read what the block was *for*, then write the version that does that. (#5841)

Removing a dead clause also kills whatever only that clause made live — sweep the block's body for statements that become no-ops and remove them in the same change, rather than keeping them as "defensive". (#6007: dropping the unreachable `IsOr` clause left `EnsureConjunction()` a no-op; recommended keeping it, answer `remove`.)

## Measure a finding to resolution rather than posting it hedged

When a finding's severity *or existence* turns on an unmeasured question, the probe is the recommended
option — not "post it with a caveat". A finding that survives only by being demoted is noise: it costs the
author attention and resolves nothing, whereas a measurement either produces something worth acting on or
kills it. Offer the probe for out-of-scope observations and low-severity items too, not just in-scope
findings. On one #5750 walk this happened four times, against a recommendation to just post, every time.

Two consequences:

- **When the probe refutes the premise, propose `drop` — not a downgraded severity.** Refutation and a
  pushed fix are both valid endings; a hedged comment is not.
- **Dropping the finding does not always mean dropping the knowledge.** When the refutation rests on a
  fact that is itself non-obvious, the finding dies but the fact earns a comment at the site — otherwise
  the next reader re-derives the same suspicion, or "fixes" the correct code. On #5786 an observation that
  the driver's generated client versions were frozen at the net8.0 branch was refuted (the DB2 10.x
  packages ship a net10.0-only dependency group, so a `lib/net8.0` driver *must* stay on 9.x); proposed as
  a clean drop, the answer was *"there still need to be a comment about this pitfall"*. Distinguish this
  from re-adding the finding as a comment-shaped `SUG`: the comment records **why the code is right**, not
  a residual doubt that it might be wrong.

**Every probe carries a control that fails if the probe itself is wrong** — same-unit arithmetic beside
the cross-unit case, a hand-written converter beside the declared one, an inside-the-bound value beside
the past-the-bound one. On #5750 the controls caught a bad probe twice (a value seeded into a
`[Duration(Day)]` column truncated to zero; a fluent complex-column mapping that needed validating before
its result meant anything). Without one, "the feature is broken" and "my probe is wrong" look identical.

## A narrow-code-path repro looks unbuildable — attempt the contrived mapping anyway

When a fix touches a rarely-hit construction path (inheritance + flattened/dotted-`MemberName` columns + calculated columns simultaneously, a specific optimizer branch, etc.), it's tempting to judge a red→green regression test "not practically constructible" and fall back to guarding it only with the existing suite. Attempt the contrived mapping first — linq2db's attribute/fluent mapping is flexible enough to assemble exotic entity shapes that exercise a single code branch, and proving the fix with a test that's **red before / green after** is worth the effort over static reasoning (which is exactly the "too optimistic" failure mode). Iterate the model in `Tests/Tests.Playground/TestTemplate.cs` on SQLite for speed, confirm it goes red on the un-fixed build, then promote it into the proper `Tests/Linq` fixture (restoring the playground scratch). A real example: a calculated column on an inheritance *subtype* whose complex member is mapped via flattened columns reproduced a descriptor-staleness bug that first looked untestable.

## Gating a prerelease-provider limitation — anchor the `[ActiveIssue]` to the exact build

When a failure is a limitation of a **not-yet-released** provider or client (not a linq2db bug), gate it with `[ActiveIssue(Configurations = new[] { ProviderName.X }, Details = "…<symptom>… — <server build> / <client version> prerelease; re-check when a newer <provider> is released.")]`. The version-anchored `Details` surfaces in the test's skip reason, so the next person re-checks exactly these tests on an upgrade instead of rediscovering them from scratch. Keep the note factual about the symptom (the SQL / exception text), not a guessed root cause. (FB6 #5485: gated against Firebird 6.0.0.2068 / FbClient 10.3.4 — native VARBINARY read truncation, OCTETS Guid "Malformed string", etc.) This is the *write* direction; removing the gate once the provider ships is the section below.

## Before blaming a new provider's engine, rule out the test

A new provider runs the whole suite in an order no existing provider happened to use, so it exposes order-dependent tests that were already broken. Before an `[ActiveIssue]` gate or an upstream report names an engine mechanism, run two checks. (1) **Is the asserted order guaranteed?** Positional assertions (`res[0]`, `res[1]`) on a query with no `ORDER BY` fail as soon as an engine returns rows in a different order, and the message names a value, not an order. (2) **Could the claimed mechanism produce a different result on this data?** Work out the expected value under the bug you're claiming. If it equals the correct value, that mechanism can't be what failed. (LibRed R14, #5969: "NTH_VALUE ignores the default frame" was reported from `Expected null but was 5` on `res[0].Id`. The 5 was the row's `Id`, returned in input order, and `NTH_VALUE(Id, 2)` is NULL on that data under any frame.)

## Enabling an `[ActiveIssue]` test after the issue closes

The `/enable-disabled-test` skill drives this end to end; this section is the rationale and the manual fallback.

When a closed issue's `[ActiveIssue]`-gated regression test is being enabled, do **not** trust the close-comment attribution alone (e.g. *"fixed by #X and #Y"*). Bisect to identify the PR that actually flipped the test from fail to pass, and cite that PR in the enable-PR's body. Reporter comments often cite *issues* that share the symptom, not the *PR* that fixed the specific test scenario — the load-bearing fix may be a different PR that landed earlier or later and addressed a broader code path. Concretely:

1. Verify the cited PRs exist (close-comment numbers may be issues, not PRs) and resolve issue→PR via `gh api repos/<o>/<r>/issues/<n>/timeline --jq '.[] | select(.event == "cross-referenced") | .source'` or the GraphQL form in [`pr-resolver.md`](pr-resolver.md).
2. In a worktree (`git worktree add ../<repo>.bisect-<issue> --detach <ref>`), bisect with the test's `[ActiveIssue]` removed locally — typically `git switch --detach <ref>` → edit out the attribute → `dotnet test --project ... --filter <name> -c Debug --test-progress` → record pass/fail → repeat. Drop `--test-progress` (and `--provider`) on candidates older than `3c345be327` / 2026-06-17, which is where those options enter — a bisect range spanning that commit has to switch invocation mid-run ([`testing.md`](testing.md) → *Scoping a run to specific providers*).
3. Bound the range first (head/master = pass, last release before close = fail), then halve. Each step is a few seconds of build + test.
4. The PR whose merge commit transitions fail → pass is the citation. Mention any reporter-cited related PRs as context, not as the cause.

Bisecting a small range (≤ 50 commits) costs a minute or two and saves re-reviewing a wrong attribution.

**An open issue whose gate records a different failure than the issue's.** When an `[ActiveIssue]` gate's recorded failure isn't the issue's exception (e.g. `no such table` against an `ArgumentException` report), the test does not reproduce the issue. Run the issue's own repro on master. If it passes, bisect to the fixing commit. Then close the issue as completed, on the **fixing PR's milestone** (a closed milestone needs the REST PATCH in [`github-authoring.md`](github-authoring.md)), with a short comment naming the fixing PR, commit and release. Rewrite the test to the issue's shape in a test-only PR on the current milestone. The issue never goes on the current milestone, and it isn't left open for that PR to close. (#4199: fixed by #3401 in 6.0.0-preview.1; its tests, added six months later, queried an unmapped interface table.)

## Don't bulk-ungate a multi-cause tracking issue before verifying each case

A long-lived tracking issue (e.g. #5169 "direct vs remote SQL divergence") usually bundles **several unrelated causes across different providers** — its `[ActiveIssue(…, BaselinesMismatch = true)]` / `DisableBaseline` markers are not all the same bug. Before removing a marker, verify *that specific* marker's provider + cause is resolved by your change; don't bulk-remove a family of markers on the hypothesis that one fix covers them all. On #5657 the convert-before-alias fix was assumed to clear the #5169 IN-subquery markers, but removing the ClickHouse+YDB+SqlCe set surfaced that YDB still diverged (alias *numbering* from SourceID-counter state — a different cause), ClickHouse couldn't run locally (no contexts resolved for `--provider ClickHouse.Octonica`), and #5599's SqlCe/YDB markers were still genuinely broken — so all the ungating had to be reverted. Ungate one marker, prove it green on its provider (including the remote `*.LinqService` variant when the marker is about remote/direct parity — a marker about direct-vs-remote divergence is only proven cleared when **both** variants run green), then move to the next.

## Provider SQL limitations — find the flag before gating, then regress wide

When a provider test fails because the generated SQL hits a dialect limitation (e.g. YDB/YQL: comma-cartesian FROM, `JOIN ON` non-equi/constant predicates, aggregate in `ORDER BY`, derived column list on a subquery, `||` on non-strings), **search `SqlProviderFlags` and the `BasicSqlBuilder` virtuals for a flag that already governs that behavior before reaching for an `[ActiveIssue]` / `[DataSources]` gate.** Many provider behaviors are flag-driven and the engine already has the alternate rendering — flipping the flag is a real fix, gating is the fallback. Flags that resolved YDB buckets this way: `IsCrossJoinSyntaxRequired`, `IsSupportsJoinWithoutCondition`, `IsOrderByAggregateFunctionSupported`, `ConcatRequiresExplicitStringCast`, `SupportsColumnAliasesInScalarSource`. **Probe the exact SQL the provider accepts empirically** in `Tests/Tests.Playground/TestTemplate.cs` — run raw dialect variants with `((DataConnection)db).Query<T>(rawSql)` inside `try/catch` and `Assert.Fail(joinedResults)` to dump them (a *passing* NUnit test prints nothing), revert the probe before committing — before deciding fix-vs-gate. **But a minimal probe can under-report the constraint — include the triggering clause.** A stripped repro that omits the clause which actually triggers the limitation gives a false negative: probing `SELECT [p].[X], [d].[X]` (duplicate output names, no `ORDER BY`) wrongly showed SqlCe *accepts* duplicate root column names, but the full suite revealed it errors (`ambiguous column`) only when an `ORDER BY` / name reference resolves against those duplicates. Reproduce the shape the failing query actually generates (ORDER BY, outer wrapping, DISTINCT), or trust a full-suite run over a hand-written snippet. (#5657) Also: an aging provider workaround may be **stale** (YDB moves fast) — re-probe whether it's still needed; but don't *remove* it wholesale, because one flag/workaround often serves several code paths (see next).

**A single flag / builder change can govern multiple code paths, so a targeted fixture baseline-diff will miss collateral regressions.** Setting `SupportsColumnAliasesInSource = false` on YDB correctly dropped the derived column list on a FromSql *scalar subquery* (fixing Issue2779) but **silently broke ~30 VALUES tests** (`Member not found: y.item`) because the same flag also governs the VALUES column list — and the FromSql/Merge baseline-diff didn't include any VALUES fixture, so it looked clean; only the full-suite scan caught it. The fix was to split the flag (`SupportsColumnAliasesInScalarSource` for the subquery path only). Lesson: for a broad provider/`BasicSqlBuilder` flag change, **baseline-diff a full-suite (or every plausibly-affected fixture), not just the obviously-related one** — and when you narrow a workaround, verify the cases it was protecting still pass (removing the YDB `ORDER BY`-by-alias workaround fixed `TakeSkipJoin` but regressed `Distinct`/`Simple4`/`OrderByGroupBy`, which genuinely need the alias under `DISTINCT`/`GROUP BY`).

**Check other-provider precedent before a provider-specific fix / fallback.** Beyond the flags above, grep the sibling `*BulkCopy.cs` / `*SqlBuilder.cs` / `*DataProvider.cs` for how another provider handles the same situation — a match gives a proven shape to mirror: YDB's `BulkUpsert` can't run in a transaction, and `InformixBulkCopy` already gates its provider-specific path on `dataConnection.Transaction == null` and falls back to `MultipleRowsCopy`, so the YDB fix was "do what Informix does." The **absence** of precedent is itself a signal: no provider conditioned a bulk-copy fallback on a *schema* characteristic (a PK column not being supplied) because their bulk APIs auto-generate the key — which flagged that a key-column-based fallback would be bespoke/risky and tipped the decision toward fixing the test instead. Distinguish the kind of precedent you find: a *runtime* condition (Informix's `Transaction == null`) is common; a *schema* condition usually isn't.

**An `IN` list is not typed like `=` — a change to how values beside an operand are typed needs an `IN` probe too.** ClickHouse promotes both sides of `=`, but converts every `IN`-list value to the left operand's type and refuses a lossy conversion: `MAX(dt) = toDateTime64('…10:00:00.5', 7)` runs, while `MAX(dt) IN (toDateTime64('…10:00:00.5', 7))` over a `DateTime` operand fails with `Code: 53. Type mismatch in IN or VALUES section. Expected: DateTime. Got: Decimal64`. So letting a literal keep a finer type than its operand is safe for a comparison and breaks the `IN` form of the same query; the fix widens the operand in the provider's `VisitInListPredicate` (`ClickHouseSqlExpressionConvertVisitor`) rather than narrowing the literal back. (#5959, item 7 of the review walk.)

## Non-deterministic test results — assert all valid outcomes, don't gate the provider

When a test fails only because its expected value depends on tie-breaking / ordering that no engine guarantees (ties in the sort key, `Take`/`First` over equal values, unspecified row order), prefer rewriting the assertion to accept **all valid results** over excluding/gating the provider. Concretely: `OrderBy(Value1).Take(3).Min(ParentID)` had a tie at `Value1 = 1` (ParentID 1 and 7), so the surviving 3rd row — and thus `Min` — was legitimately `1` or `2` depending on tie-breaking; the in-memory reference used a stable sort (always 1) while YDB picked 7. The fix was `Is.EqualTo(1).Or.EqualTo(2)`, not a `[DataSources(… AllYdb)]` exclusion. Enumerate the possible results first (which rows are *always* in the set, which slot is ambiguous) to bound the valid set. This keeps coverage on every provider and stops the test depending on luck. Gate only when the query genuinely can't run at all.

## Non-deterministic baselines — freeze the source, don't dismiss the drift

A captured baseline `.sql` that changes between regenerations because it embeds a *runtime* value — `NodaTime.SystemClock.Instance.GetCurrentInstant()`, `DateTime.Now`, `Guid.NewGuid()`, random data — is a **test bug**, not reviewable noise. linq2db baselines must be deterministic; a baseline that drifts on every run produces perpetual churn and masks real diffs. Fix it by freezing the source to a fixed value: the test almost always relies only on *relative* arithmetic and row counts, so a constant works without weakening it (e.g. `PostgreSQLTests.Issue5549Populate` used `SystemClock.Instance.GetCurrentInstant()` for the inserted `CreatedAt`; replacing it with a fixed `NodaTime.Instant.FromUtc(2020, 1, 1, 0, 0, 0)` made the captured SQL stable while `now - 7d` / count assertions still held). Reach for `DisableBaseline` only when the value genuinely must be runtime and can't be frozen. This is distinct from the non-deterministic *assertion* case above (ties / ordering) — here the *generated SQL* is non-deterministic, not the expected result. When a PR's baseline diff shows a single-provider drift that is pure timestamp / Guid churn, treat it as a pre-existing test bug to fix, not as drift to ignore.

**An id in an Oracle baseline that jumps to the sequence's start value plus a multiple of 20 is a lost sequence cache.** Oracle keeps 20 numbers of a sequence in memory by default and skips the rest when the sequence leaves the shared pool between two inserts. Create the test's sequence with `NOCACHE`. To reproduce it, take two numbers from a sequence of your own, call `SYS.DBMS_SHARED_POOL.PURGE('<schema>.<sequence>', 'Q')` and take the next one. Don't use `ALTER SYSTEM FLUSH SHARED_POOL` on a shared server: it hits every session's sequences. (`OracleTests.LongDataTypeTest`, id 23 instead of 4 with `START WITH 3`: #6989, found in the baselines of #6581.)

## Don't fix a failing test by weakening what it exercises

When a provider can't do something a test exercises, don't "fix" it by making the provider silently fall back to a different code path — that hollows out the test (it goes green while no longer verifying its target). Prefer adjusting the test's *setup* so the intended path still runs, or gate it. Example: `BulkCopyDateOnly` (ProviderSpecific) drives YDB's `BulkUpsert`; YDB rejected it because the table's identity key wasn't supplied. A `BulkUpsert → MultipleRowsCopy` fallback would have made it pass but silently stopped testing `BulkUpsert` — so instead the *test table* was changed to use a natural, supplied (non-identity) key, keeping the real path under test. A green test that no longer exercises its target is worse than a red one.

The same applies on the test side: when one provider can't run a test's input, scope the change to that provider — a separate test that excludes it, or a provider-specific branch — never narrow the input for every provider. (#5983: Informix cannot take a column inside `INTERVAL`, so `AddDays(e.Value1)` was replaced with a constant shift for all providers, leaving a shift by a row value untested everywhere; the column shift was restored as its own test excluding Informix.)

## A regression test's setup must discriminate the fixed path from the buggy path

Choose the column type, mapping, and data so the **buggy** code path and the **fixed** path produce observably different results — otherwise the assertion is vacuous even when it looks strict. Symptom: a test that passes both before and after the fix. Example (#5348): a custom `Contains` translator had to win over the built-in predicate path, but the test column was mapped `DataType.Text`, where *both* paths emit valid SQL returning the same rows — so asserting the rows couldn't catch a dispatch regression. Mapping the column as the faithful `jsonb` type (where the built-in path fails with `like_escape(jsonb, ...)`) made the test load-bearing **and** surfaced a third latent bug (lowering before casting → `lower(jsonb)`, which PostgreSQL has no overload for) that three prior reviewers missed because they all reasoned against the text column. Prefer the faithful repro type over a convenient one: it both discriminates and exposes type-specific bugs the masked setup hides. (Converse of *Don't fix a failing test by weakening what it exercises* above — that rule keeps the intended path under test; this one ensures the assertion can tell the path apart from its bug.)

**Re-check reachability after every fix iteration, not only before the first.** A fix that adds a short-circuit can route the test that proved the bug around the rest of the fix: it stays green, but it no longer exercises the code you changed below the shortcut. On #5976 the red set-op test compared two identical converter lambdas; once `ConversionsMatch` gained an identical-lambda fast path, that test never reached the canonicalization rewrite the same fix hardened, and a second test with genuinely different lambdas (nullable vs plain member) was needed — confirmed red against the reverted source.

## Read an issue's attached repro before hypothesizing a second defect

When an issue attaches a repro project, fetch it into `.build/.agents/<issue>/` (`Invoke-WebRequest` + `Expand-Archive`) and read it as data — never build or run it. Reported SQL and exception text are taken out of context of the code that produced them, and a detail that looks like a second bug is often an artifact of the reporter's test. On #5975 the quoted `$IIF$((t12.FromDate <> @FromDate), @test, CURRENT_TIMESTAMP)` mixed what looked like an unrelated `Name` value into the date expression; the repro showed `test` was simply a local `DateTime` variable in the update test, so there was nothing to chase.

## Repeated resistance to a correction signals goal misalignment

When the agent (or a subagent) keeps re-doing essentially the same thing after the user has corrected it two or more times, the cause is usually not that the instruction needs to be louder — it's that the agent's *model of the goal* conflicts with the user's. A third near-identical attempt, or restating the correction more forcefully, just repeats the misunderstanding. Stop and surface the conflict instead: state in one line what you believe the goal is and why the current approach serves it, and ask the user to confirm or correct *that*. Often a standing instruction or an earlier assumption is pulling against the new correction; naming it is faster than another failed attempt. (Paired with the interaction-side *two-correction rule* in [`agent-rules.md`](agent-rules.md) → *Batching and user interaction*.)

## "Already-fixed" close-candidates — verify empirically before closing

A static code-archaeology verdict that an issue is "already fixed" (the API/behavior exists in current source, a same-named PR merged) is **unreliable for cross-cutting / translation features** — it routinely overstates. Before closing an issue as fixed:

- **Verify cross-provider coverage, not just that the type/enum/API exists.** The `Int128`/`UInt128`/`Half` enum members exist (#3660), but actual provider support was poor — "the mapping enum is present" ≠ "supported across providers." Check the providers the issue names.
- **Confirm the deeper symptom survived the 6.0 translator rewrite.** A pre-6.0 fix (merged PR with tests) may have regressed in the rewrite. #3560's join-null-equality refactor "landed", but the binary-`+` C#→SQL nullability bug it touched is still live (recent issues filed) — the maintainer knew; static reading didn't.
- **A merged PR that *names* the feature isn't proof the whole issue is resolved** — #3314's ISNULL optimization merged via #3353, but the issue needs both #3353 *and* the still-open WIP #3354 to fully close.
- **Defer to maintainer domain knowledge.** When the maintainer says "not fixed / coverage is poor / needs review," that overrides the static evidence. Present "already-fixed" as a *candidate to confirm*, never an assertion — and only close-as-completed (with the PR/`file:line` citation) once confirmed. This is the empirical-proof side of *never claim a fix works on static reasoning alone* ([`agent-rules.md`](agent-rules.md) → *Before coding a fix or feature*) applied to triage. Pairs with *Don't speculate engine regressions*. Issue typing / close-reasons for this flow live in [`issue-labels.md`](issue-labels.md) → *Triage*.

## A charset/encoding-dependent read/write failure — fix it encoding-independently, don't change the DB/connection encoding

When a provider read or write fails only under a particular database/connection character set (e.g. "Malformed string" reading a binary column over a UTF8 connection), the fix must make the code work under **any** encoding — do **not** "fix" it by switching the connection or database default charset (e.g. to `NONE`). An encoding change masks the gap for one config and breaks another (a `NONE` connection then garbles Unicode text columns), and it's not a fix a real consumer can rely on. The load-bearing example: on Firebird 6 (UTF8-default DB) a `CHAR(16) OCTETS` Guid **read** raises "Malformed string" because the client transliterates the OCTETS bytes to the connection charset; the correct fix reads the value as its canonical text via `UUID_TO_CHAR(...)` in the SELECT projection (charset-independent), **not** a `charset=NONE` connection string. **But scope the wrap tightly to where the read actually needs it.** Placing it in the shared base `WrapColumnExpression` for *all* versions regressed released FB2.5/3/4/5 (`445d582ac`): that hook fires for *every* `SqlColumn` (via `VisitSqlColumnExpression`), so it also wrapped subquery / MERGE-source / INSERT-SELECT / aggregate columns → double `UUID_TO_CHAR` ("must use 16 bytes") and CHAR(36)→CHAR(16) OCTETS "string truncation". The fix moved it into an FB6-only convert visitor (`Firebird6SqlExpressionConvertVisitor`); only the version whose encoding actually triggers the failure gets the wrap — "the trigger is the DB encoding not the server version" is true in principle but the untriggered versions read binary fine and don't need (and are broken by) a blanket wrap. Distinguish this from an issue that is genuinely below linq2db (client/server protocol) — see the next two rules and [`dead-ends.md`](dead-ends.md) → *PROV-FIREBIRD: binary Guid parameter writes*.

## Isolate DDL vs parameter vs read before blaming the value

When a write/round-trip fails at the driver ("Malformed string", "string truncation", a bind error), pin *which* stage fails before theorising a fix. Read the emitted `CREATE TABLE` to confirm the **column type** is what you assumed (a `DataType.Binary(16)` may render as `BINARY(16)` or `CHAR(16) OCTETS` depending on the version builder), then capture the **exact failing SQL statement** (INSERT VALUES vs UPDATE SET vs WHERE compare vs the read) from the trace — don't accept a subagent's summary of "which test/SQL failed" (test-runner can mis-attribute — see [`../agents/test-runner.md`](../agents/test-runner.md) → *Output format* rules). Getting this wrong sends you optimising the read path when the write is at fault, or the parameter binding when the column DDL is. A useful discriminator: an all-zero value that succeeds while a non-zero one fails points at charset validation of the *bytes*, not the SQL shape.

## Raw SQL parameter markers — which drivers bind which marker to a named parameter

linq2db names every command parameter (`@p` on most providers), so raw SQL that refers to a parameter by any other marker relies on the driver mapping it. Measured on #6008 (`FromSql("… = <marker>", new DataParameter("p", 2))`, net10.0):

| Provider | `?` | `?1` | `$1` | `@p` | `:p` | `$p` |
|---|---|---|---|---|---|---|
| SQLite.Classic | bound | bound | fail | bound | bound | bound |
| SQLite.MS | fail | fail | fail | bound | bound | bound |
| PostgreSQL.18 | fail | fail | fail | bound | bound | fail |
| MySql.8.0 | bound | fail | fail | bound | fail | fail |
| MySqlConnector.8.0 | bound | fail | fail | bound | fail | fail |

So a plain value passed to `FromSql("… = ?", 2)` reaches the query on MySQL and System.Data.SQLite — a change that stops sending "unreferenced" arguments breaks it there. Access, SAP HANA and Informix IFX bind by position (`IsParameterOrderDependent`) and are not in the table.

## Raw parameter types (byte[]/string) can dodge provider type-mapping bugs — try, but verify

When a typed/native parameter binding trips a provider bug, binding the raw underlying type (`byte[]`, `string`, the canonical text form) sometimes sidesteps the driver's type mapping and is worth trying. But it is **not** guaranteed and can trade one failure for another: on Firebird 6 neither raw `byte[]`, native `FbDbType.Guid`, an OCTETS parameter charset, nor explicit-OCTETS DDL/CAST got a binary-Guid parameter past the client — all failed identically, proving the issue was below linq2db (FbClient/server), not a binding-shape choice. Try the raw type early, but once several distinct binding shapes fail identically at the same driver frame, stop and conclude it's below the ORM rather than continuing to permute bindings (record it as a dead-end in [`dead-ends.md`](dead-ends.md), as this one is).

## An error message is often the *second* failure — read the adjacent log lines

When a test fails with error X, read the lines immediately around it before theorising about X. A
swallowed earlier failure routinely causes the visible one, and the visible one is the misleading
half — it names a *state*, not a cause, so it invites a story about how that state arose.

The shape that cost most: `AK107Tests.CreateUser` does `try { DROP USER … } catch { }` then
`CREATE USER`. On the GitHub runners the DROP failed with `ORA-01000: maximum open cursors exceeded`,
the bare catch swallowed it, and the CREATE then failed with `ORA-01920: user name '…' conflicts with
another user or role name`. Only ORA-01920 reached the report, so it read as a test-isolation problem
and produced a confident, wrong explanation about two lanes racing — while ORA-01000 sat twenty lines
below in the same log, and was independently the headline failure on a sibling leg. One root cause,
reported as two unrelated ones.

Two habits follow. Survey the error *codes* in a failing log before reading any single failure
(`Select-String -Pattern 'ORA-\d{5}' -AllMatches | Group-Object`) — a code that appears in the log but
not in the report is a candidate cause. And when a swallowing `catch` is in the path, narrow it to the
one expected condition and rethrow the rest as part of the investigation; that alone turned the next
run's failures into self-naming ones.

When the swallowing happens inside a **third-party driver** — the client throws its real error internally and only a downstream symptom escapes (`The connection is closed.`, `ObjectDisposedException`) — there is no adjacent log line to read. Instrument the real process rather than guessing repro shapes: a small library with a global-namespace `StartupHook` type whose `public static void Initialize()` subscribes to `AppDomain.CurrentDomain.FirstChanceException`, attached via `DOTNET_STARTUP_HOOKS=<abs path to dll>`; no product or test change needed. Reach for it once a *second* guessed repro comes back green while the real run still fails. Keep the handler cheap (filter by type before `new StackTrace`, cap the report count, `lock` writes — fixtures run in parallel); multi-target the hook (`net8.0;net10.0`) so it matches the host runtime; and never make the `env:` conditional when the step isn't — a `DOTNET_STARTUP_HOOKS` path that doesn't exist **aborts the process**. (Octonica/ClickHouse: four guessed repros refuted across three CI rounds; the hook named the error in one.)

## Separating CI-environment failures from change-caused ones: the empty-diff PR

When a PR's CI fails and it's unclear whether the change or the environment is at fault, open a PR
whose diff is **empty** — `git commit --allow-empty` on a branch off master — and run the same
pipeline on it. Both CIs then execute identical code, so any failure is the environment by
construction. A run on a real PR cannot establish that, and a run on master proves nothing about the
PR-merge path.

It also makes the branch a controlled experiment: because it starts empty, whatever you add next *is*
the only variable, so run 1 versus run 2 isolates one change. Used on #5880 to prove three
GitHub-only Oracle leg failures reproduced on unmodified master — after two rounds of arguing about
whether a code PR had caused them.
