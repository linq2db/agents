---
name: release-verify
description: Release-prep task 6 — one Release build over the cumulative prep state, walk new analyzer errors, profile analyzers after a bump, refresh API baselines, make the single verification commit. Invoked by /release after the other tasks.
---

# /release-verify

## What this skill is (and isn't)

**Is:** the single verification gate at the end of release prep. Owns the **only** Release build of the release-prep cycle (every prior sub-skill is forbidden from running its own verification build). Combines six things into one pass so the build+fix loop happens once, not per-task:

1. Release build of `linq2db.slnx`.
2. Reactive analyzer-rule catch-up — for any new analyzer error the build surfaces, ask user fix-or-disable per rule (the equivalent of step 4a in the new `/release-deps` for analyzer rules that escaped the predictive audit).
3. (Conditional) `/profile-analyzers` perf check if analyzer packages were bumped this release — **run only once the build from step 2 is clean**, so the measurement reflects the shipping rule set rather than a half-fixed tree.
4. `/api-baselines` refresh — regenerate `CompatibilitySuppressions.xml` files.
5. Docs build — `docs/build.ps1 -WarningsAsErrors` over the same tree, so the site the release will deploy is known to build.
6. Copyright-year check — runs first, before the build (step 2), so the packages carry the right year.

All consequent edits (`.editorconfig` rule disables, `CompatibilitySuppressions.xml` regenerations, code fixes) batch into a single follow-up commit on the prep PR.

**Isn't:**

- Not a plain `dotnet build`. It's an orchestrated build → react → re-build → audit → baseline-refresh chain.
- Not a CI replacement. CI test-all still runs the full provider matrix on every commit.
- Not for ad-hoc verification mid-flow. It's gated to fire once, at orchestrator step 6, after every other prep task is closed.

## When to run

- Invoked by `/release` as task 6 once tasks 0-5 + any ad-hoc `7.x` that doesn't itself need a clean build are all `[x]` or `[-]`.
- Manually only if the user explicitly asks "verify the release prep" or similar — and only when the prep branch is in a state to merge (otherwise it's premature).

## Required reading

- [`.claude/skills/api-baselines/SKILL.md`](../api-baselines/SKILL.md) — invoked as a sub-step. Read its policy on `LinqToDB.Internal.*` vs other API surface.
- [`.claude/skills/profile-analyzers/SKILL.md`](../profile-analyzers/SKILL.md) — invoked conditionally.
- [`.claude/docs/release/nuget-package-notes.md`](../../docs/release/nuget-package-notes.md) — analyzer-package rules (consulted for the reactive rule walk).
- [`.claude/docs/agent-rules.md`](../../docs/agent-rules.md) → **Git commit rules**, **Push to remote rules**.

## Procedure

### 1. Determine whether an analyzer profiling pass is owed

The verification build is **always** plain `dotnet build linq2db.slnx -c Release` (3-8 min). Do **not** substitute `/profile-analyzers` for it — an instrumented rebuild over a tree that still has analyzer errors produces a partial report (projects that fail `CoreCompile` emit no analyzer rows), which is exactly the measurement you need to be trustworthy.

Read the deps state (`release-state.ps1 -Action load`). If `state.deps.applied[]` includes any analyzer package — id matches `*Analyzer`, `*Analyzers`, `BannedApi*`, `PublicApi*`, `AsyncFixer`, `Lindhart.Analyser.*`, or sits in the `Build: Analyzers and Tools` `<ItemGroup>` of `Directory.Packages.props` — then a **profiling pass is owed** and runs at step 3, after step 2's fix loop reaches clean. Record the bumped analyzer ids so step 3 can't be silently skipped; if `state.deps.applied[]` is unavailable, fall back to `git diff origin/master -- Directory.Packages.props` and read the analyzer rows.

Tell the user the plan and the total wall-clock estimate: 3-8 min for the verification build, plus 10-25 min for the profiling pass if one is owed, plus step 4b's docs build. Wait for explicit go-ahead — never auto-launch a build inside `/release-verify`.

### 2. Run the build (loop until clean)

**Copyright year first.** Read `<Copyright>` from `Directory.Build.props` in the **prep worktree** (not `origin/master`) and compare its year with today's:

- **Below the current year** — release-blocking. Run `Skill('year-bump', 'in <prep worktree>')` before building.
- **Equal to the current year, in December** — offer the same bump, since the release may ship in January. The user may decline.
- **Otherwise** — continue.

Run the chosen build. If it fails, classify the errors:

#### 2a. Analyzer-rule errors (`error MAxxxx`, `error CAxxxx`, `error NUnitxxxx`, etc.)

Group by rule code. For each distinct rule, ask the user: **fix the errors**, **disable the rule** (set `dotnet_diagnostic.<id>.severity = none` in `.editorconfig`), or **set as suggestion** (no build break, surface in IDE).

When disabling, queue a `.editorconfig` insert in numerical position under the appropriate analyzer family section (Meziantou under `###### Meziantou.Analyzers`, etc.) with a short reasoning suffix.

When fixing, walk the user through the affected sites. The fix may itself require multiple iterations.

Apply the queued `.editorconfig` edits + any code fixes in one batch, then **re-run the build**. Loop until clean.

This step is the reactive backstop for analyzer rules that escaped the predictive audit in `/release-deps` step 4a (e.g. rules that fire on patterns the changelog didn't enumerate).

#### 2b. Non-analyzer compile errors (`error CSxxxx`)

Common surprises:
- Direct API deprecations on test-helper types from analyzer packages (e.g. NUnit's `TestDelegate` obsoletion in 4.6 — caught only at compile time).
- Cross-package compile interactions (dropped overloads, removed extensions).
- Source-tree edits from a prior release-prep task (PublicAPI, test-matrix) that didn't compile-check.

Walk the user through each. Apply minimal fixes. Re-run the build. Loop until clean.

#### 2c. Other failures (NuGet restore, file lock, disk full)

Stop and surface to user. Do not improvise — disk-full / locked-file failures need the user's environment intervention.

### 3. (Conditional) Profile analyzers — owed whenever an analyzer package was bumped

**Precondition: step 2's build is clean.** A profiling run over a failing tree measures only the projects that compiled, so its rankings under-report and its deltas against the previous release are meaningless. Never run this before step 2 closes.

Invoke `Skill('profile-analyzers')` in **`solution`** mode (it gates on its own user confirmation for the 10-25 min rebuild). Not `rules` mode — that one measures linq2db's own analyzers against a single project and keeps its own baseline; it answers an authoring question, not a release one. This is a *second*, instrumented rebuild on top of step 2's verification build — the one sanctioned extra solution build (step 4b's docs build is the other extra build), because the two builds answer different questions ("does it compile" vs "what does the shipping rule set cost").

The pass must answer three things, not just render rankings:

1. **New-rule cost.** For every rule newly enabled this release (from `/release-deps` step 4a's decisions), its measured cost. A rule enabled on changelog reasoning alone can turn out to be one of the most expensive in the build.
2. **Existing-rule regressions.** Compare per-analyzer totals against the previous release's saved report (`.claude/docs/release/analyzer-perf-baseline.json`, per [`/profile-analyzers`](../profile-analyzers/SKILL.md) step 5). An analyzer-package bump can make an already-enabled rule dramatically slower without adding any new rule — that regression is invisible without the baseline diff.
3. **Disable candidates.** Produce an explicit candidate list rather than leaving the user to read three tables. Each candidate needs: rule id, total seconds, delta vs baseline (or `new`), and a value judgement. Per `/profile-analyzers` Don'ts, only propose rules that are **both** disproportionately expensive **and** not pulling their weight — an expensive-but-valuable rule stays and is reported as accepted cost.

The user decides per candidate. Disables queue `.editorconfig` edits in the same numerical-position convention as step 2a.

After the pass, save the new report as the baseline for the next release (`/profile-analyzers` step 5) — otherwise the next release has nothing to diff against and this step degrades to eyeballing.

If the user disables anything, re-run the verification build (step 2) once more to confirm clean. Re-running the *profiling* build to measure the delta is optional and usually not worth another 10-25 min — note the expected saving from the report instead.

### 4. Refresh API baselines

Invoke `Skill('api-baselines')`, **passing the prep worktree as `repoRoot`** (`repoRoot <abs-worktree-path>`) whenever the prep branch lives in a worktree — which is the normal case. Without it the skill regenerates the primary clone's baselines, and since that clone is usually on `master` the diff comes back empty or plausible-but-wrong. That skill:

- Deletes existing `CompatibilitySuppressions.xml` files under `Source/`.
- Re-runs `dotnet pack -p:ApiCompatGenerateSuppressionFile=true` to regenerate them.
- Reviews the diff and flags any non-`LinqToDB.Internal.*` API changes for explicit user approval.

The user reviews the regenerated baselines per `/api-baselines` policy. Any approved changes accumulate on the prep branch's working tree.

### 4a. Run the release-only packaging guards against the packed output

`Build/Azure/scripts/verify-nuget-sizes.ps1` and `verify-analyzer-delivery.ps1` are the fail-fast gates that stand between a packaging defect and a broken release. They are invoked **only** from `nuget-job.yml`, whose job runs on the `default` pipeline for `master` pushes and `release`-targeting PRs — never on a prep PR. So a packaging break lands on `master`, survives the whole prep cycle unseen, and first surfaces on the release PR, where it blocks the publish.

Step 4 has just packed every project, so the artifacts are already on disk. Run all three against them:

```
pwsh -NoProfile -File Build/Azure/scripts/verify-nuget-sizes.ps1      -PackagesDir <repoRoot>/.build/package/release -WarnMB 180 -FailMB 200
pwsh -NoProfile -File Build/Azure/scripts/verify-analyzer-delivery.ps1 -PackagesDir <repoRoot>/.build/package/release
pwsh -NoProfile -File Build/Azure/scripts/third-party-notices.ps1     -Action check
pwsh -NoProfile -File Build/Azure/scripts/third-party-notices.ps1     -Action verify -PackagesDir <repoRoot>/.build/package/release -LpxDir <repoRoot>/.build/lpx
```

`third-party-notices.ps1` is the gate on what `linq2db.cli`, the 14 T4 packages and the LINQPad 5 `.lpx`
redistribute: `check` fails on a hand-edited or un-regenerated notices file, `verify` fails on a bundled
binary that no notices file accounts for. Unlike its two siblings it also runs on every PR (both
`build-job.yml` and `.github/workflows/build.yml` carry it), so a failure here after a green PR means the
release-prep changes themselves moved the bundled set — normally a dependency bump whose manifest refresh
was skipped. The refresh belongs to `/release-deps` step 5b; if it was missed, run it now rather than
hand-editing the manifest. `Build/licenses/README.md` documents the manifest.

(`<repoRoot>` is the prep worktree. `.build/package/release` is where `dotnet pack` writes — the lowercased configuration pivot of the .NET artifacts layout. `nuget-job.yml` points at `.build/nugets` instead because it works from the *downloaded* pipeline artifact, so don't copy that path.)

Exit 0 on both, or surface the violations and stop — a failure here is release-blocking and far cheaper to fix now than on the release PR.

Worth the ~10 seconds: on 6.4.0 `verify-analyzer-delivery` would have caught [#5743](https://github.com/linq2db/linq2db/pull/5743) (`linq2db.FSharp` packing `exclude="Build,Analyzers"`, suppressing the analyzer subtree for its consumers) two days before it actually surfaced — as a *failed release build* that skipped the nuget.org publish entirely.

### 4b. Build the documentation site

Publishing the GitHub release deploys the site from the tag ([`/release-postpublish`](../release-postpublish/SKILL.md) step 3), and that run builds with `-WarningsAsErrors`. A docs warning that first appears there blocks the release's site, and because a re-deploy reads `docs.yml` and `docs/build.ps1` from the tag's tree, only a new tag or a manual push gets it out. `docs.yml` builds the site on a PR only when the PR touches `docs/`, `README.md`, `CONTRIBUTING.md` or the build settings docfx depends on, so a `Source/**` doc-comment regression, a `Source/**/*.csproj` reference change that breaks docfx's metadata load, or this release's Roslyn bump against the pinned docfx is first built here or at publish. Run it over the prep tree:

```
pwsh -NoProfile -File <repoRoot>/docs/build.ps1 -WarningsAsErrors
```

The script sets its own working directory to the repo root, so `global.json` resolves from the worktree. ~9 min on CI; local runs have taken 29–61 min on a loaded box. It is a docs build, not a second solution build.

- **`CS8795` on `ExpressionBuilder.FindBuilderImpl` / `No .NET API detected`** — docfx's Roslyn is older than linq2db's pin; run [`/release-deps`](../release-deps/SKILL.md) step 1c.
- **Any other warning** — fix it on the prep branch (article, toc, root `README.md` / `CONTRIBUTING.md`, or the `Source/**` doc comment it names) and re-run. Exit 0 or stop: like 4a, a failure here is release-blocking.

### 5. Consolidated release-prep commit

This is the **single** commit of the release-prep cycle. Earlier tasks (deps / PublicAPI / milestone-check / test-matrix / release-notes / ad-hoc) leave their changes uncommitted on the worktree; this step stages all of them plus anything produced in steps 2-4 of this skill, and commits them together.

Stage all changes (audit `Tests/Tests.Playground/` for accidental scratch — see `agent-rules.md` → **Git commit rules** — and check that no `.claude` gitlink bump got staged: a corpus edit made during prep belongs in the submodule, not on `release-prep/<ver>`). Commit message structure:

```
Release <ver>: prep

Dependencies (per /release-deps):
- <Package> <old> -> <new>
- ...
- Skipped: <ids or "none">; Blocked by policy: <ids or "none">

PublicAPI reconciliation (per /release-publicapi):
- Promoted Unshipped -> Shipped across <N> projects.

Test-matrix follow-ups (per /release-test-matrix):
- <list of issues caught + fixes, or "all green">

Release-notes (per /release-notes-validate):
- <gaps closed + intentional omissions, or "complete coverage">

Ad-hoc tasks: <list>

Final verification (per /release-verify):
- copyright year: <already <year> | bumped to <year>>
- analyzer rules disabled: <list>
- analyzer rules enabled (post-bump): <list>
- code fixes for new errors: <list>
- API baselines regenerated: <count> files
- profile-analyzers report: <link to .build/.agents/...>  (only if step 3 ran)
- iSeries drift check: <verdict, link to .build/.agents/...>
- docs build (docs/build.ps1 -WarningsAsErrors): <clean | fixes: list>
```

Per `agent-rules.md` → **Git commit rules**, only commit on explicit user request. The user reviews the full message + the proposed staged file list before the commit lands.

If multiple thematic commits are preferred (e.g. user wants deps separate from verification fixes), split into:
- `Release <ver>: dependency updates` — only the deps changes.
- `Release <ver>: prep verification` — the .editorconfig / baseline / code fixes from steps 2-4 of this skill.

Default is one consolidated commit; ask the user if they want a split.

### 6. Push + open PR + trigger CI

On explicit user confirmation:
1. Push the prep branch (creating it on the remote on first push).
2. If no prep PR exists yet, open one per [`branch-and-pr.md`](../../docs/release/branch-and-pr.md) (`Release prep <ver>`, draft, milestone, `--assignee @me`, body = checklist auto-synced from `release-state.ps1`).
3. Trigger `/azp run test-all` via `.claude/scripts/azp-run.ps1`. This is the first and only CI trigger for the release-prep cycle.

### 6a. Hand the team prerelease nugets — at prep stage, not at publish

**The prep PR already produces installable packages, so team testing starts here** rather than waiting for the publish phase. `build.yml` sets `with_nugets: true` and triggers on **every** PR (`pr: branches: include: '*'`), so each push to the prep branch yields a `build` run carrying:

| Artifact | Typical size |
|---|---|
| `nugets` | ~1.2 GB |
| `linq2db_linqpad_lpx` | ~75 MB |

This is a *different* path from the `default` pipeline's `Nugets Generation` job, which only runs for a `release`-targeting PR — don't wait on that one to hand packages over. (Verified on 6.4.0: prep PR #5741 build 22626 published `nugets` at 1210 MB and the `.lpx` at 73.5 MB, days before the release PR existed.)

Once the `build` check for the prep PR is green, tell the user:

> _"Prerelease nugets for `<ver>` are ready on the prep PR: `<build results URL>&view=artifacts` (`nugets`, plus `linq2db_linqpad_lpx` for the LINQPad 5 driver). Worth handing these to the team now — their validation runs in parallel with the rest of prep instead of serializing after the release PR opens. Any regression they find is much cheaper to fix while the prep branch is still open."_

Do **not** block on the answer — this is a heads-up that starts a parallel clock, not a gate. The gate itself stays at [`/release-publish`](../release-publish/SKILL.md) step 4, which confirms the result and re-checks any delta merged after the prep PR.

Record what was handed over in `state.publish.steps.team-test.note` (build id + artifact) even though the phase hasn't started, so step 4 knows testing began early and against which bits.

### 7. Hand back to `/release` orchestrator

The orchestrator marks task 6 `[x]` and proceeds to step 5 (prep-merge gate). The prep PR is now in CI's hands.

## Don'ts

- Do **not** run multiple verification builds. The whole point of this skill is one build per release prep — if step 2 needs to re-build after fixes, that's expected; step 3's instrumented profiling rebuild is the one sanctioned extra solution build (and only when an analyzer package was bumped), and step 4b's docs build always runs; otherwise no extra builds.
- Do **not** use the profiling rebuild as the verification build, and do **not** profile before step 2 is clean. Projects that fail `CoreCompile` emit no analyzer rows, so the report silently under-reports and the baseline delta becomes garbage.
- Do **not** skip step 3 when an analyzer package was bumped, and do **not** reduce it to "here are three tables". It owes new-rule costs, existing-rule regression deltas, and an explicit disable-candidate list.
- Do **not** disable analyzer rules without explicit user approval per rule.
- Do **not** push without explicit user request (per `agent-rules.md` → **Push to remote rules**).
- Do **not** commit `TreatWarningsAsErrors=false` or any other temporary unblock flag.
- Do **not** dispatch `/release-verify` mid-prep just to "see if it works". Trust the predictive audits in earlier prep tasks; the orchestrator gates this skill to fire once at the end.

## Related

- [`/release`](../release/SKILL.md) — orchestrator, dispatches this skill at step 6.
- [`/release-deps`](../release-deps/SKILL.md) — deps phase. Step 4 (predictive audits) is meant to make `/release-verify`'s reactive walk in step 2a a no-op for the common case.
- [`/profile-analyzers`](../profile-analyzers/SKILL.md), [`/api-baselines`](../api-baselines/SKILL.md) — invoked as sub-steps.
