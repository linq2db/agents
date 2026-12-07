---
name: release-deps
description: Release-prep task 1 — update NuGet packages and SHA-pinned GitHub Actions under the version policy, with predictive audits. Runs no build, commit or push (those belong to /release-verify). Invoked by /release or directly.
---

# /release-deps

## What this skill is (and isn't)

**Is:** the dependency-update phase of release prep — NuGet packages and the SHA-pinned GitHub Actions in `.github/workflows/**`, which have no other update mechanism because the repo runs no Dependabot. One discovery pass produces a table of every package with `current`, `latest-release`, `latest-prerelease`, `proposed`, and any `policy:` block reason. User picks updates per-package. Every audit that can be predicted from the package decisions runs **before** the apply (analyzer rule-catalog catch-up, polyfill API diff, fuget API surface diff, drift checks). All edits land in one batch. **No verification build inside this skill** — the verification build is owned by `/release` orchestrator and runs as a final gate **after all release-prep tasks** (deps + PublicAPI + milestone-check + test-matrix + release-notes + ad-hoc) so the build sees the cumulative state.

**Isn't:**

- Not for normal-development dependency updates. Those go through PRs targeted at the affected component.
- Not for adding new packages — adding a new `<PackageVersion>` is a code change unrelated to release prep.
- Not for the `linq2db.t4models` self-reference — that gets bumped post-release by [`release-postpublish`](../release-postpublish/SKILL.md) step 4 to the just-tagged version, not by this skill.

## When to run

- During release prep as task 1 (called by `/release` orchestrator).
- Manually when the user wants a one-off dependency-update pass outside a release (rare).

**Not for a patch release (`M.m.p`, `p > 0`).** A patch ships no dependency bumps beyond `linq2db4iSeries` (handled by task 4.2). Any other dependency change in a patch — a vulnerable package, a needed upstream fix — lands as its own PR on the milestone, not in release prep.

## Required reading

- [`.claude/docs/release/nuget-package-notes.md`](../../docs/release/nuget-package-notes.md) — accrued per-package rules; consulted before rendering the table and before each pre-build audit.
- [`.claude/docs/release/branch-and-pr.md`](../../docs/release/branch-and-pr.md) — branch + PR conventions.
- [`.claude/docs/ci-tests.md`](../../docs/ci-tests.md) — for the `/azp run test-all` trigger.

## Why this ordering

Every Release build of `linq2db.slnx` is a 10-25 minute cost. Earlier versions of this skill ran the build first and then reacted to its errors per-package — a Meziantou bump alone could trigger 3-4 build cycles (initial build → disable noisy new rules → re-build → fix one rule's errors → re-build → ...). The new ordering pushes every audit that can be done from package metadata alone to **before** the apply, batches all consequent file edits, and **does not run a verification build at all** — that is delegated up to `/release` orchestrator, which runs **one** verification build at the very end of release prep, after every other prep task (PublicAPI / milestone-check / test-matrix / release-notes / ad-hoc) has had its turn to mutate the tree. The build then sees the cumulative state in one shot.

If that final build fails on something none of our predictive audits caught, the fix is a follow-up commit on the same PR — but the common case becomes one build per release prep, not one per task.

## Procedure

### 1. Discover

**Run it in a worktree fresh from `origin/master` (`git fetch origin master` first), never in the primary clone.** The script reads the checked-out `Directory.Packages.props`, so a primary clone a few merges behind proposes against the wrong pin set — on 2026-11-12 it predated the .NET 11 switch (#5942) and the whole analysis assumed net8/net9 rows that no longer existed.

```
pwsh -NoProfile -File .claude/scripts/release-deps-discover.ps1 -Action discover -Version <ver>
```

The script:

- Parses `<PackageVersion>` entries in `Directory.Packages.props`. Resolves `$(PropertyName)` references using the file's `<PropertyGroup>` properties.
- Greps `VersionOverride="..."` across `.csproj` / `.props` (rediscovered each run — locations may shift).
- Identifies **shipping** vs **test-only** packages: a package is *shipping* if any `Source/**/*.csproj` (excluding `Source/LinqToDB.LINQPad/`, `Source/LinqToDB.CLI/`, which are tooling not shipping libs) has a `<PackageReference Include="<id>" />` for it.
- Queries `https://api.nuget.org/v3/registration5-gz-semver2/<id>/index.json` for each unique package — returns **listed** versions only (skip unlisted — they may be removed/deprecated). Parallel fan-out, cached at `.build/.agents/release-<ver>-deps-cache/<id>.json`.
- Applies policy:
  - **runtime-pin** (shipping + Id matches `^(System\.|Microsoft\.Extensions\.|Microsoft\.AspNetCore\.|Microsoft\.Bcl\.)` + current is an initial `.0` version): keep current. Surface latest-release as a *blocked* update with reason `policy:runtime-pin`.
  - **shipping-prerelease**: if a candidate target version is prerelease, mark the row blocked unless user explicitly overrides.
  - **vulnerable**: not detected by this discovery pass — surfaced by step 4f's advisory / provenance audit instead.
- Emits a plan JSON at `.build/.agents/release-<ver>-deps-plan.json`.

Conditional `<PackageVersion>` entries (TFM-bracketed via `Condition="..."`) are surfaced as separate rows with the condition shown.

### 1b. Discover pinned GitHub Actions

```
pwsh -NoProfile -File .claude/scripts/gh-action-pins.ps1
```

GitHub Actions are pinned by commit SHA with the tag in a trailing comment — `uses: actions/checkout@3d3c42e… # v7.0.1`. A pinned SHA never moves, which is the point, and also means **nothing updates it**: this step is the entire update mechanism. There is deliberately no Dependabot on this repo, for actions or for nugets — dependency updates are curated and batched here instead.

The script scans `.github/workflows/**` (and `.github/actions/**` when composite actions exist), resolves each action's latest release, dereferences an annotated tag to its commit, and reports the pins that are behind along with the exact replacement line. Exit 1 means at least one is outdated, so the check can gate; exit 2 is an error.

Two things this does *not* need, unlike the NuGet walk above: no policy engine (there is no runtime-pin or prerelease rule for actions), and none of step 4's predictive audits — an action bump has no API surface, no analyzer rules, no polyfill diff and no baseline implications. Treat a behind pin as a straight bump unless its release notes say otherwise.

**Read the release notes for a major-version bump before proposing it.** The SHA hides the version change, so a v6→v7 that drops an input the workflows pass looks identical to a patch bump in the diff.

Rows join the step-2 table and the step-3 walk as their own small block; the edits land in step 5's batch.

### 1c. Sync the docfx fork

The docs site (`docs/`, built by `docs/build.ps1`) needs a custom docfx: upstream lacks the `assemblyUids` / `assemblyUidOverride` options `docs/source/docfx.json` uses (dotnet/docfx#8966; the fix, dotnet/docfx#11090, is unreleased). `docs/docfx-version.json` pins a `docfx.zip` released from `MaceWindu/docfx` branch `custom/linq2db-full` by URL + SHA-256 — how it is produced: `docs/README.md` → *How the docfx build is produced*. This step keeps that build synced with upstream `main` and its Roslyn at or above linq2db's. Drop the step once a released docfx ships `assemblyUids` (`docs/README.md` → *When can this go away*). Needs the `MaceWindu/docfx` clone ([`external-repos.md`](../../docs/release/external-repos.md)).

**docfx's Roslyn must be >= the `Microsoft.CodeAnalysis.CSharp` version `Source/CodeGenerators` is built against**, because docfx loads linq2db's projects and runs that source generator. When docfx's Roslyn is older, the generator refuses to load and the build fails in a way that does not name the real cause:

```
warning: FailedToLoadAnalyzer: ... AnalyzerName: CodeGenerators,
         ErrorCode: ReferencesNewerCompiler, ReferencedCompilerVersion: <x>
error: ExpressionBuilder.cs(38,44): error CS8795: Partial method
       'ExpressionBuilder.FindBuilderImpl' must have an implementation part
```

The generated half of the partial never exists, so metadata extraction yields nothing and the run ends with `warning: No .NET API detected for .`. **This recurs on every linq2db Roslyn bump** — 6.3.0 needed 5.0 → 5.3, 6.4.0 needed 5.3 → 5.6, 6.5.0 needed 5.6 → 5.9. Check it up front, against the version step 3 decides: the fork sets docfx's Roslyn through the `RoslynVersion` property of its `Directory.Packages.props`, per TFM — read the one for the TFM `linq2db-build.yml` publishes (`dotnet publish … -f net11.0` as of 6.6.0) at the pinned `sourceCommit`.

> **Read the pin `CodeGenerators` actually uses, not the first one you find.** linq2db's `Directory.Packages.props` carries two Roslyn pins: `Microsoft.CodeAnalysis.CSharp.Workspaces` (*Build: Analyzers and Tools*, the shipped analyzer's IDE floor, 5.0.0 as of 6.6.0) and `Microsoft.CodeAnalysis.CSharp` (*Released Dependencies*, 5.9.0 as of 6.6.0), which `Source/CodeGenerators/CodeGenerators.csproj` (`netstandard2.0`) references. On 6.5.0 the `Microsoft.CodeAnalysis.CSharp` pin was itself **conditional** — 5.6.0 for `net8.0`/`net9.0`, 5.9.0 for everything else, which the netstandard2.0 generator took. Grepping for the first `Microsoft.CodeAnalysis.CSharp` line gives the wrong answer and the sync then lands a docfx that is still too old.

Action (every push and tag is to an external repo, user-confirmed):

1. In the fork clone, `git fetch upstream` and merge `upstream/main` into `custom/linq2db-full`. If upstream has nothing new and the Roslyn check passes, the step is done — record that and move on.
2. After the merge, compare the `RoslynVersion` of the published TFM with linq2db's pin. The branch normally keeps upstream's value (5.12.0 for net11.0 as of 2026-12-07); raise it on the branch only when it is below linq2db's.
3. Push the branch, then tag the head `linq2db-<yyyymmdd>-<sha7>` and push the tag. The tag runs the fork's `linq2db-build.yml`, which attaches `docfx.zip` and `docfx.zip.sha256` to a fork release of that tag. Record the fork run id.
4. Queue the `docs/docfx-version.json` edit for step 5's batch: `tag`, `url` (`https://github.com/MaceWindu/docfx/releases/download/<tag>/docfx.zip`), `sha256`, `sourceCommit`. Transcribe `sha256` from the release's `docfx.zip.sha256` asset — never compute it from the zip you downloaded, or the pin only checks itself.
5. After step 5's apply, run `./docs/build.ps1 -WarningsAsErrors` once with the new pin — a docs build, not the solution verification build this skill never runs; `/release-verify` step 4b repeats it over the cumulative prep state. A new warning from the upstream merge fails `docs.yml` on the next docs-touching PR and blocks the deploy at publish, so own it now.
6. Compare the new site with one built by the old pin: download the `docs-site` artifact (kept 7 days) of a `docs` run for each. A docfx sync can rewrite the markup of every page, so a file diff says nothing. Compare the article text with tags and whitespace stripped, the `id`s, and the `href`s with the `blob/<n>/merge` part normalised. Then check a few screenshots in both themes (`docs-screenshots.ps1`). Change one page on purpose to prove the comparison can fail. (#6610: every page's markup changed, while text, anchors and links were identical on 2,423 API pages.)

**Quick check of a new docfx before the full docs build.** Run `docfx.dll metadata <config> --warningsAsErrors` with a scratch config under `.build/.agents/` that has only the `Source/LinqToDB/LinqToDB.csproj` entry. It takes minutes and settles whether the source generator loads. Build `Source/CodeGenerators` in Release first (`docs/build.ps1` gets it from its F# pre-build). Without that the run fails with the same `CS8795` as an old Roslyn, and only the warning tells them apart: `FailedToResolveAnalyzer` means the generator is not built, `FailedToLoadAnalyzer` means docfx's Roslyn is too old. (#6610)

**A Roslyn bump can expose latent bugs in the custom patch.** The custom `VisitorHelper.GetGlobalId` had a null-dereference on symbols whose `ContainingAssembly` is null (reached via `XmlComment.ResolveCrefLink`) that had never fired, because the build always died at CS8795 first. Fixed in `MaceWindu/docfx` `591d070e7`. If the synced build fails somewhere inside `Docfx.Dotnet`, check the custom patch (`git show <custom-commit>`) before assuming an upstream docfx bug.

### 2. Render the table

The agent reads the plan and renders one numbered row per package. The table includes packages with available updates blocked by policy — visible so the user can override.

```
#  Package                          Current        Latest-Rel    Latest-Pre    Proposed   Rule  Notes  Reason
1  Npgsql                           9.0.3          9.0.4         10.0.0-rc.1   9.0.4       —    ?
2  Microsoft.Data.SqlClient         5.2.2          6.0.1         —             6.0.1       ✓    ✓
3  Oracle.ManagedDataAccess (OV)    23.6.1         23.7.0        —             23.7.0      —    ?
4  Microsoft.Extensions.Logging     8.0.0          9.0.5         —             —           —    —      policy:runtime-pin
5  SomeAnalyzer                     1.0.0          —             2.0.0-rc.1    2.0.0-rc.1  —    ?     analyzer-allowed-prerelease
...
```

Columns:
- `(OV)` after the Id marks a `VersionOverride` site (different apply mechanic).
- `Rule` (✓ / —): does `nuget-package-notes.md` have a custom rule recorded?
- `Notes` (✓ / ?): is a release-notes URL recorded?
- `Reason`: populated only for blocked rows.

### 3. Selection + per-package walk

Walk every actionable row with the user. Per-package category rules from `nuget-package-notes.md` may auto-resolve some rows without asking (e.g. `*LatestForNuget` properties stay pinned, `*Latest` properties auto-bump to latest X.0.x). For each row that needs a decision:

1. Show release notes between current and target version. If `notes-url-known` is `✓`, fetch the URL via WebFetch (or open it in browser for user reading). Else ask user: _"where are release notes for `<package>`?"_ — record the URL in `nuget-package-notes.md`.
2. Ask if any custom update rule applies (e.g. co-bump with another package, post-update codegen rerun, downgrade-allowed-for-compat, fuget API diff procedure, TFM-cap rule, vulnerability pin). On a non-trivial answer, append a structured entry to `nuget-package-notes.md` (per its schema header). Do **not** stop the walk for a session reload — the discovery script doesn't re-read this file mid-flow; defer the reload to after commit.
3. Confirm target version (default: the row's `Proposed`).

Multi-row packages (TFM-conditional + `VersionOverride` sites) get **one ask per package** — the decision applies to all of that package's rows. Same for packages whose conditional rows reference a shared `<PropertyGroup>` property.

Output of this step: a per-package decisions map with version targets + per-package audit flags (which packages need fuget API diff, which need polyfill review, etc.).

### 4. Pre-build audit phase

Run all audits that can be done from package metadata alone, **before** any file is edited. Each audit may queue additional file edits (`.editorconfig` lines, code dedups, etc.) that get batched into the apply step.

#### 4a. Analyzer rule-catalog catch-up

For every analyzer package being bumped (Meziantou.Analyzer, NUnit.Analyzers, Microsoft.CodeAnalysis.*Analyzers, AsyncFixer, Lindhart.Analyser.*, etc.):

1. Fetch the package's release-notes URL between `current` and `target` versions.
2. Extract the list of new rule IDs added in that version range (e.g. for Meziantou: `MAxxxx` entries; for NUnit.Analyzers: `NUnitxxxx`).
3. For each new rule, ask the user: **enable as error**, **enable as suggestion**, or **disable (severity = none)**. Record the choice as a queued `.editorconfig` edit (numerically ordered insert).
4. **First-time-this-package update only:** also catch up on missed older rules — diff the package's full rule catalog at `target` against `.editorconfig`; for each rule absent from `.editorconfig`, ask the user the same question. Apply existing exceptions (rules already explicitly enabled or disabled stay).

This replaces the old reactive "build → see what fires → ask per rule → re-build" cycle. Predictive answers from the changelog let the build pass on first try.

**Every analyzer package bumped here books a post-build profiling pass.** A severity decision made from a changelog says nothing about what the rule *costs*: a newly-enabled rule can land among the most expensive analyzers in the build, and a package bump can regress an already-enabled rule without adding any new rule at all. Neither is visible until the shipping rule set is measured. So record the bumped analyzer ids + the newly-enabled rule ids in the deps state, and tell the user that [`/release-verify`](../release-verify/SKILL.md) step 3 will run [`/profile-analyzers`](../profile-analyzers/SKILL.md) in **`solution`** mode **after** its build goes clean, to produce new-rule costs, regression deltas against the previous release's baseline, and an explicit disable-candidate list. (`rules` mode is the authoring-time check for linq2db's *own* analyzers and keeps a separate baseline — it is not the release check.)

Do **not** run the profiling build from this skill — it needs a clean tree, which only exists after `/release-verify` step 2 closes. Enabling a rule here on changelog reasoning alone is expected and fine; the perf verdict is deferred, not skipped.

When rendering rules for the user's severity decisions, link each rule id to its documentation page rather than printing a bare id (Meziantou: `https://github.com/meziantou/Meziantou.Analyzer/blob/main/docs/Rules/<ID>.md`) — the user reads the doc per rule to decide, and a bare id costs them a search each time.

#### 4b. Polyfill new-APIs review

For every polyfill package being bumped (Meziantou.Polyfill, etc.):

1. Pull the README diff between `current` and `target` (or the package's per-version API list).
2. Extract the list of newly polyfilled APIs.
3. For each new API, search the linq2db codebase for our own polyfill or `#if`-conditional implementation of the same API. If found, propose **deletion** of the internal copy (queued code edit).
4. Always show the full new-APIs list to the user even when no internal duplicate exists — they may want to opt in to a new polyfill somewhere.

#### 4c. Fuget API-surface diffs

For every package flagged with the *Fuget API-diff procedure* in `nuget-package-notes.md`:

1. Fetch the API-surface diff between `current` and `target` from the user's fuget server (URL in [`external-repos.md`](../../docs/release/external-repos.md)).
2. Apply the package's diff exclusions (per-package list under `**API-diff exclusions:**` in `nuget-package-notes.md`) — strip those namespaces / types from the rendered diff.
3. Show the filtered diff to the user. They decide: absorb the API change (keep the bump), revert the bump (drop the package from the apply list), or add new exclusions (record in `nuget-package-notes.md`).

#### 4d. Cross-package and cross-TFM drift checks

For every package with a recorded drift-alert rule (e.g. `linq2db4iSeries` mirrors the linq2db version it targets — alert when drift exists between its target version and the linq2db release we're shipping):

1. Read the drift-check predicate from the package's `nuget-package-notes.md` entry.
2. Compute the drift (e.g. compare provider-API surface between linq2db `<dep-target-version>` and the about-to-release linq2db version).
3. Surface to user. They decide: ship anyway, hold the release until the upstream catches up, or pin our consumer to a workable older version.

**`FSharp.Compiler.Service` follows `FSharp.Core`, per TFM row.** Its nuspec pins FSharp.Core exactly (`[10.1.404, 10.1.404]`), so an FSharp.Core bump without a matching FCS bump breaks restore of the scaffold harness (`Tests/Tests.Scaffold.Harness`, #6037). For each FSharp.Core `<PackageVersion>` row, set the FCS row under the same `Condition` to the release whose nuspec pins that FSharp.Core version. Read it from `https://api.nuget.org/v3-flatcontainer/fsharp.compiler.service/<v>/fsharp.compiler.service.nuspec`; the FCS and FSharp.Core version numbers don't map to each other by rule (43.13.404 ↔ 10.1.404, 43.13.101 ↔ 11.0.101). (2026-11-22, the #5707 → #6037 merge.)

**Cross-TFM drift where a consumer compiles its own version table.** A `<PackageVersion>` split across TFM conditions resolves *per consuming project*, so a bump can land on a branch a given consumer never sees. The LINQPad driver is the case that bites, because its versions are not merely restored — they are **compiled in and shipped to users**: `Source/LinqToDB.LINQPad` hands LINQPad the client package ids *and versions* to provision per connection, generated into a `NuGetPackageVersions` class by the `GenerateNuGetPackageVersions` target in `LinqToDB.LINQPad.csproj`. Those item transforms expand against the **driver's own** `TargetFramework` (`net8.0-windows7.0`), so only the net8.0-compatible branch of a conditioned entry is picked up. Bumping a net10.0-conditioned entry alone never reaches the driver, which then keeps telling every user's LINQPad to download the old client, with nothing in the build to say so.

After the per-package decisions are known, for every id named in that target: if the id has more than one `<PackageVersion>` entry, check whether the bump touched the branch the driver actually resolves. Surface each id where it did not. The user decides whether the driver should follow (bump the net8.0 branch in the same change) or deliberately stay behind — some clients genuinely cannot follow: `Net.IBM.Data.Db2` 10.x ships a **net10.0-only** dependency group, so a `lib/net8.0` driver must stay on 9.x. Record either answer in `nuget-package-notes.md` so the next release doesn't re-derive it.

The same shape applies to any future consumer that bakes a resolved version into shipped output rather than just restoring against it — check for new `WithMetadataValue('Identity', …)` transforms over `@(PackageVersion)` when one appears.

#### 4e. Other predictive checks

Any package-specific pre-check captured in `nuget-package-notes.md` (e.g. TFM-raised detection per *Lowest-supported-TFM detection*) runs here. Outputs are queued edits or user decisions, not file mutations.

#### 4f. Security-advisory / provenance check

A dependency bump is a supply-chain entry point — a compromised, typosquatted, or yanked-then-relisted version pulls hostile code into the shipped product (the LiteLLM infostealer incident is the canonical failure this guards against). For every package being bumped:

1. Check the **target version** for known vulnerabilities. NuGet surfaces GitHub Advisory data — run `dotnet list package --vulnerable --include-transitive` against the post-edit tree once the apply lands (or query the advisory feed for the target version during the walk). Any target version carrying a known advisory is a blocking user decision.
2. Watch for **provenance red flags** the discovery script can't see from version numbers alone: an unexpected package owner / author change between `current` and `target`, a version that was unlisted-then-relisted, or a sudden major expansion of the transitive dependency tree.
3. A flagged version is a **user decision**, not an auto-revert: pin to the last clean version, hold the bump, or accept with the justification recorded in `nuget-package-notes.md`.

This upgrades the "vulnerable: not detected by discovery" gap from step 1 into an explicit predictive audit. It does not replace the verification build — it runs from package metadata + the advisory feed, before the apply, like the other 4x audits.

### 5. Batch apply

Apply all queued edits in one batched pass, grouped by file:

- `Directory.Packages.props`: one batched edit covering every updated `<PackageVersion>` line + new `<PropertyGroup>` properties + condition cleanups + TFM-split additions.
- `Tests/Tests.T4.Nugets/Directory.Packages.props`: separate edit if any of its packages are in scope.
- Each `VersionOverride` csproj: one edit per file.
- `.editorconfig`: one edit covering every new rule severity line from step 4a (numerically ordered inserts).
- Each workflow file with an outdated action pin from step 1b: one edit per file, replacing every site of that action — the script reports them all, and a partial replacement leaves two SHAs for one action in the same workflow.
- `docs/docfx-version.json`: the new docfx pin from step 1c, if the fork was re-tagged.
- Any code edits queued from step 4b (polyfill dedups) or other audits.

Show the full diff as a single proposal. Gate on user confirmation before any edits land.

### 5b. Third-party notices refresh

`linq2db.cli`, the 14 T4 packages and the LINQPad 5 `.lpx` physically redistribute third-party binaries under a package license expression that covers only linq2db's own code. `Build/licenses/components.json` is the inventory of what they carry, and it goes stale on exactly the change this skill just made. Refresh it here, where nugets are updated — not in `/release-verify`, which only gates it.

**This step runs *after* step 5's apply, and that ordering is the whole point.** The `4a`-`4f` audits run from package metadata before any file is edited, so a harvest there would see the new version of a *direct* reference and none of the transitive graph — which for `linq2db.cli` is roughly 75 of its 90 bundled packages. Only a restore of the post-apply tree resolves them.

1. Restore the three projects that own a bundled set:

   ```
   dotnet restore Source/LinqToDB.CLI/LinqToDB.CLI.csproj
   dotnet restore NuGet/NuGet.csproj
   dotnet restore Source/LinqToDB.LINQPad/LinqToDB.LINQPad.csproj
   ```

2. Harvest and read the proposal. It proposes; it never writes the manifest:

   ```
   pwsh -NoProfile -File Build/Azure/scripts/third-party-notices.ps1 -Action harvest
   ```

   Output is `[new]` (a package entered the bundled set), `[version]` (a resolved version moved) and `[gone]` (a manifest entry no longer in the graph). Nothing printed means the manifest already agrees — the common case, and not a reason to skip the step.

3. Apply the delta to `Build/licenses/components.json` by hand, then regenerate:

   ```
   pwsh -NoProfile -File Build/Azure/scripts/third-party-notices.ps1 -Action generate
   ```

   A `[new]` entry needs a license decision, not just a version: read its license from the harvest line, add the body under `Build/licenses/texts/` if it is a license we do not already carry, and set `redistribution` to `permitted` or `unresolved`. `Build/licenses/README.md` documents the schema and the field traps (`versions` is a per-TFM map, `files` matches exact-then-glob, an absent license text is not automatically a defect).

4. **Verify the lpx locally:** build `Source/LinqToDB.LINQPad` **with an explicit `-c Debug`** (it packs `.build/lpx/linq2db.LINQPad.lpx`; without `-c`, `ArtifactsPivots` loses its configuration segment, because `Directory.Build.props` evaluates before the SDK defaults `Configuration`, and `Pack.cmd`'s fixed `..\..\..\..` climb drops the lpx into an untracked `<repo>/lpx/` instead — 6.6.0 prep), then run `third-party-notices.ps1 -Action verify -LpxDir .build/lpx`. The harvest's *"ship in no artifact"* note for the net462/net472 graphs can be wrong for the lpx, which bundles its net472 dependencies — on #6318 MySqlConnector 3.0 put `Microsoft.Bcl.Memory.dll` into the lpx while the harvest listed it as unshipped, and only CI's `Build and pack` caught it.

5. Leave the result uncommitted like every other change this skill makes; `/release-verify` stages it with the rest and its step 4a re-runs `check` + `verify` against the packed output.

### 6. Mark deps task done — do **not** commit, do **not** push

After step 5's apply lands all queued edits, this skill's interactive work is complete. Update state:

```
pwsh -NoProfile -File .claude/scripts/release-state.ps1 -Action update -Version <ver> -TaskId 1 -Status done -Annotation "<N updates, M skipped, K blocked>"
```

**Do not commit.** The release-prep cycle uses **one** consolidated commit at the end (made by `/release-verify` task 6 after the build proves stable). All release-prep tasks — deps / PublicAPI / milestone-check / test-matrix / release-notes / ad-hoc — leave their changes on the working tree of `release-prep/<ver>` and let `/release-verify` stage everything together. Reasons:

- One commit means one push, one CI trigger, one PR diff to review. Each task committing separately would create commits whose individual states may not even build (e.g. deps lands an analyzer-rule-disabling .editorconfig but the build proves the disable was wrong; a separate verification commit then has to undo it).
- The orchestrator-level verification (`/release-verify`) sees the cumulative state and can adjust before commit. Separate task commits force the verification fix into a follow-up commit on top of broken intermediate commits.

**Do not push.** No deps push happens in this skill. Push is owned by `/release-verify`.

**Do not trigger CI.** No CI trigger here. CI fires once after `/release-verify` pushes the consolidated commit.

### 7. Hand back to `/release` orchestrator

The orchestrator records the deps task as `[x]` and proceeds to the next release-prep task. The worktree carries the deps changes uncommitted forward into the next task.

If a build regression escapes the predictive audits in step 4, `/release-verify` step 2's reactive walk handles it before commit. There's no need for a deps verification build inside this skill.

## Don'ts

- Do **not** silently update a shipping-package `Microsoft.Extensions.*` / `System.*` past its pinned-version policy. The pin exists to keep downstream consumers free of transitive constraints — see [issue #3953](https://github.com/linq2db/linq2db/issues/3953) referenced in `Directory.Packages.props`.
- Do **not** auto-include prerelease versions in shipping packages. Always warn + require explicit re-confirmation.
- Do **not** edit `linq2db.t4models` from this skill outside the override case where the user explicitly asks. The default ownership of that bump is `/release-postpublish` step 4.
- Do **not** batch multiple unrelated package updates into one review — they're unrelated work and each has its own release-notes / risk profile. Per `agent-rules.md` → **Do not batch code-change reviews**. Step 3's per-package walk and step 5's batched apply are the same logical change (one cohesive deps update), so the per-edit-confirmation rule does not split this single apply.
- Do **not** commit, push, or trigger CI from this skill. All of those are owned by `/release-verify` after the build proves the consolidated release-prep state is sound. The one exception is step 1c's docfx fork sync, which commits and tags in the external `MaceWindu/docfx` repo, never on the prep branch.
- Do **not** run a verification build inside this skill. Trust the predictive audits; the orchestrator's `/release-verify` step runs the only build of the release-prep cycle.
