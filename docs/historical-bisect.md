# Bisecting a test across linq2db's history

Bisecting *the current* code is ordinary work. Bisecting a test across a **long** range — a year or more,
as when checking whether an `[ActiveIssue]` gate's issue was ever really fixed — crosses infrastructure
migrations, and every one of them makes a step measure something other than what it claims. This doc is
the list of those traps, each paid for on a real run.

Read it with [`bug-investigation.md`](bug-investigation.md) → *Enabling an `[ActiveIssue]` test after the issue closes* and
[`../skills/enable-disabled-test/SKILL.md`](../skills/enable-disabled-test/SKILL.md), which own the
narrower "issue just closed, enable one test" flow.

## The invariant that matters more than speed

**A bisect step must produce a positive observation, and the search must be able to say "I could not
tell".** Every wrong answer in a bisect comes from inferring a result from something that did *not*
happen: an empty commit range, a checkout that silently failed, a build that produced no tests, a parser
that cannot see a pass. Those all look exactly like a clean verdict.

Two guards, both cheap, both mandatory:

- **Measure the endpoints first and require them to disagree.** If the oldest commit does not fail and the
  newest does not pass, there is no transition to find and the search must refuse to run. Without this a
  binary search happily converges on an arbitrary midpoint. On the run that prompted this doc the
  unguarded version named a *progress-heartbeat* commit as the fix for two data-mapping bugs.
- **Report a bracket, never a bound.** Claim a first-passing commit only when the search converged on an
  **adjacent** pair (`rev-list --count <lo>..<hi>` = 1). If it stalled, print last-known-fail and
  first-known-pass instead. A stalled search that prints `$commits[$hi]` is presenting an untested commit
  as an answer.

## Attributing many "passes on master" tests to releases

A regression sweep turns up tests that pass on master for issues still open. Close such an issue as fixed
only after its test is shown **failing on a version that still has the bug, with the error the report
describes**. Read the message of the failing run, not only its colour, and check that the commit between
red and green has something to do with the issue. A pass on master proves
nothing alone: in PR #6587, 4 of 15 such tests (#6078, #6549, #5838, #4606) did not reproduce their
report at all (see `agents/test-writer.md` → *Reproducing a reported issue*). This is the endpoint guard
above, applied to every candidate.

The whole sweep, of which this is one phase: `/regression-sweep`.

To find the release, test the releases rather than the commits, and all candidates in one pass:

1. Detached worktree at a release tag. Port every candidate test into **one** untracked file there (one
   fixture, verbatim bodies, their models copied); a subagent does this well when told to report, not
   invent, anything that does not exist at the tag.
2. One build per tag runs every candidate. Walk back from the newest release: a candidate that fails at
   `vN` and passes at `vN+1` is fixed in `vN+1`. A candidate reported after `vN` that already passes there
   is suspect: its test probably does not reproduce the report.
3. Re-trim the file as you go further back: APIs the tests use (`DuckDB`, `QueryCacheTest`, `ToSqlQuery`)
   disappear at older tags. Keep a full copy outside the worktree.
4. When a fix PR is known, one build at its parent commit replaces the release walk.

**Counter-example: #3184.** Its test was red at the parent of #5647 and green after it, so PR #6587 listed the
issue as fixed in 6.4.0. The red was a lost column value, the report is about an exception, and #5647 is a
PostgreSQL identity fix. The test had flattened the reported two-level mapping; with the reported model every
read still throws on master.

Stay inside the MTP era (below). In PR #6587, `v6.0.0` and `v6.3.0` were the wall, and #4708 got
its failing proof from the parent of #5647 instead (2026-06-27, after #5612). For an older range, use the
package probe under *Probe outside the harness* rather than building tags.

## Era detection: one invocation does not span the range

| Change | Landed | Consequence for a step |
|---|---|---|
| VSTest → Microsoft.Testing.Platform | `4745e15c2` (2026-06-14, #5612) | Before: `dotnet test <csproj>`. After: build, then run the **built exe** |
| EF test project split into `EF3`/`EF8`/`EF9`/`EF10` | after the range start | Early commits have only `Tests.EntityFrameworkCore.csproj`; glob rather than hardcode |
| `--provider` / `--test-progress` added | `3c345be327` (#5621) | Neither flag exists before it; passing them fails the run |

Detect the era per commit (`EnableNUnitRunner` in `Tests/linq2db.BasicTestProjects.props` is the MTP tell),
never once up front.

**A pre-#5612 test project cannot be run from a current agent session.** `dotnet test` without
`--test-progress` is refused by the `require-test-progress` hook, and the VSTest runner does not accept
that flag. `dotnet vstest <linq2db.Tests.dll>` reaches the runner but fails to load the assembly
(`FileNotFoundException: Microsoft.Extensions.DependencyModel, Version=8.0.0.2`; `v6.0.0`, PR #6587).
Don't spend builds there: pick a post-#5612 commit, or use the package probe.

**`dotnet test --project` does NOT force `RunState.Explicit` tests to run, even when the filter names
them** — the tests come back absent. Invoking the **built executable** with the same `--filter` does. This
matters because it means a gated test needs **no source edit** during a bisect: name it in the filter and
it runs, so nothing can accidentally be committed. (`testing.md` records the general "naming a test forces
an Explicit test to run" behaviour; the `dotnet test` exception to it is this line.)

**Never switch invocation style mid-search.** If the range crosses the MTP boundary, split it: bisect the
MTP era first, and only if the endpoints there both pass does the transition lie earlier. A single search
across the boundary correlates its result with *your invocation*, not with the product — the tell is that
every pre-boundary sample fails and every post-boundary sample passes.

## Probe outside the harness when the bug fits in a console program

A query-build exception or a wrong result reproducible from a few lines needs no test harness. Use a
standalone probe project **outside** the repo, so no `Directory.Build.props` or `global.json` applies:

1. Point it at the released packages (`<PackageReference Include="linq2db" Version="$(L2DBVersion)" />`,
   `dotnet run -p:L2DBVersion=<v>`) to bracket two adjacent releases without building linq2db at all.
2. Switch to a `ProjectReference` to the bisect worktree's `Source/LinqToDB/LinqToDB.csproj` for commit
   steps. Each step builds one library TFM, with no Tests project and none of the era detection above.
3. Walk `--first-parent` first. When the transition is a merge, bisect inside the merged branch.

When the probe has to live under the repo's `.build/.agents/` (the scratch-file rule), cut it off from
the repo's MSBuild files instead:

- Stub `Directory.Build.props` and `Directory.Build.targets` beside the `.csproj`. The props sets
  `<ImportDirectoryPackagesProps>false</ImportDirectoryPackagesProps>` and a per-version
  `<BaseIntermediateOutputPath>obj\$(L2DBVersion)\</BaseIntermediateOutputPath>`; it must be the props,
  because the `.csproj` is read after the SDK has fixed the intermediate path.
- Add `<Compile Remove="obj/**;bin/**" />`, or the per-version `obj` folders compile into each other
  (`CS0579: Duplicate 'TargetFrameworkAttribute'`).
- The repo `.editorconfig` still applies, so set `<RunAnalyzers>false</RunAnalyzers>` and
  `<NuGetAudit>false</NuGetAudit>`.
- Keep the code version-agnostic: `new DataOptions().UseConnectionString(ProviderName.SQLiteMS, …)` works
  on 5.x and 6.x, `UseSQLiteMicrosoft` does not; `ToSqlQuery()` does not exist in 5.x. SQL Server SQL
  can be read without a server through `ToSqlQuery()`, but the provider still loads its client: reference
  `Microsoft.Data.SqlClient` and use `UseSqlServer(cs, SqlServerVersion.v2019,
  SqlServerProvider.MicrosoftDataSqlClient)`.

**Comparing two built copies of `linq2db.dll` (PR head vs master) with one probe:** put each build's output
(`-o`) outside the project folder, and compare the hash of the `linq2db.dll` beside each probe exe with the
library build it should come from before reading any result. A `linq2db.dll` left under the project folder
can win over the `HintPath`, and the build reports nothing. (#5913: with `-o out/probe` and `-o out/master`,
the "master" run loaded the PR's DLL and agreed with it on every query. It was noticed only because its SQL
used a function master never emits.)

On #4199 this took 5 package runs and 4 commit steps to reach an adjacent pair. Map the probe's output to
`git bisect run` exit codes (`0` still broken, `1` fixed, `125` no `RESULT` line) and use
`--term-old=broken --term-new=fixed` when searching for a fix.

## Old commits do not build in a current environment

- **C# 14 `field` keyword.** A pattern variable named `field` inside a property body now binds to the
  property's backing field: 2024-era `SqlMergeStatement.cs:44` fails with `CS1061: 'bool' does not
  contain a definition for 'IsIdentity'`. Add `-p:LangVersion=12`. Two commits were written off as
  "doesn't build" before this was diagnosed.
- **Analyzers in Debug.** 2024-era commits run analyzers in Debug too, and under the current SDK they
  fail (`RS0030`, `MA0076`). Add `-p:RunAnalyzers=false`.
- **F# nullness.** Code from before F# 9 fails as `error FS3261: Nullness warning` under a current
  compiler. Add `-p:TreatWarningsAsErrors=false` to every step.
- **NuGet audit.** An advisory published after the commit fails restore as `error NU1902: Warning As
  Error: Package 'Microsoft.Build.Tasks.Git' … has a known moderate severity vulnerability`. Add
  `-p:NuGetAudit=false`. A step script that maps a failed build to exit `125` skips every commit
  silently; on the v6.3.0..v6.4.0 range all 15 steps were skipped before the log was read.
- **SDK pin.** `global.json` at old commits pins an older SDK with `rollForward: major`, so a newer
  installed SDK satisfies it — but the selected SDK differs per commit, which is part of why `dotnet test`
  semantics change under you.
- **Stale build output across a version bump.** This is the one that silently removes whole stretches of
  the range from the search. Artifacts from a previously-tested commit survive a checkout, and once a step
  crosses a `<Version>` change the build dies with:

  ```
  CSC : error CS1705: Assembly 'linq2db.FSharp' ... Version=6.2.0.0 ... uses 'linq2db, Version=6.2.0.0'
        which has a higher version than referenced assembly 'linq2db, Version=6.0.0.0'
  ```

  That reads as "this commit does not build" — nine consecutive commits were written off this way. Either
  clean `.build` when a run produces no summary and retry once, or better: **find the bump
  (`git log -G "<Version>6\." -- Directory.Build.props`) and bisect within one version**, where every
  build stays incremental. A clean build per commit also costs far more memory (see below).

## The worktree fights back

- **Verify the checkout.** `git checkout --quiet --detach $sha 2>&1 | Out-Null` hides failures, and the
  step before it ran a test exe in the same worktree and can still hold a file lock. An unmoved `HEAD`
  makes the driver measure the *previous* commit's tree while logging the requested SHA. Always compare
  `git rev-parse HEAD` against the request, retry once after a pause, and log the **verified** head.
- **`.claude/` collides on checkout.** The corpus was tracked *inside* linq2db before it became a
  submodule, so checking out a pre-migration commit materialises those files and moving forward again
  finds them untracked and in the way (*"untracked working tree files would be overwritten"*). Run
  `git clean -fdq .claude` before each checkout, and `checkout -f`. Scope the clean to `.claude` — a bare
  `git clean -fdx` deletes the `UserDataProviders.json` you seeded at the worktree root, after which every
  step resolves zero providers and reports a vacuous pass.
- **Seed `UserDataProviders.json`.** A non-nested worktree finds no config by ancestor walk, so copy one
  in. Restrict it to the providers that actually exercise the failure: fewer databases means less memory
  and shorter steps.

## Budget

A clean full build is ~15–25 minutes and a warm one ~2–4. With provider containers resident, clean builds
per commit exhausted host memory and had runs killed three times. Levers, in the order worth trying:
bisect within one `<Version>`; `-m:1`; `-p:BuildInParallel=false`; `-p:UseSharedCompilation=false` (a
per-invocation setting that bypasses the shared `VBCSCompiler` without disturbing anyone else's build —
never recycle that process, see [`agent-rules.md`](agent-rules.md)); stop containers the step does not
need. Isolating the single unavoidable cold build and running it alone is what finally got a 55-commit
range moving.

Parse verdicts from the **run summary**, one test per run — MTP prints a per-test line only for
non-passing tests, so "no line for this test" is indistinguishable from a pass. `total: 0` is absent,
`failed > 0` is a fail, and anything else is a pass only because the summary said so.
