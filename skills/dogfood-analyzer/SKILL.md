---
name: dogfood-analyzer
description: Dogfood a shipped analyzer/fix rule on Tests/Linq in a throwaway worktree — report mode (no crash, false positives, missed sites), fix mode (compiles, all sites rewritten). Use when the user says "dogfood-analyzer", "/dogfood-analyzer", "dogfood the analyzer", or "run the analyzer over the tests".
---

# dogfood-analyzer

Validates a **user-facing** `linq2db.Analyzers` rule against real, varied, clustered code — the coverage unit fixtures (one diagnostic each) can't give. Canonical procedure, rationale, and every gotcha live in [`authoring-analyzers.md`](../../docs/authoring-analyzers.md) → **Dogfooding a rule against the real corpus**; this skill drives it and reports findings. It caught the #5703 `BatchFixer` under-application (6/266 applied) that 45 green unit tests missed, and quantified a return-type-decline cluster into an opt-in option.

## When to run

After adding or changing an analyzer rule (the final step of `/create-analyzer`), or on explicit request. The analyzer projects must exist on the target branch (merged, or checked out in a worktree). Draft/unmerged is fine — dogfood the branch.

## Inputs (resolve first; ask only if underivable)

- **`<rule-id>`** — e.g. `L2DB1001`.
- **consumer project** — default `Tests/Linq` (the richest window/analytic corpus; `AnalyticTests.cs` alone exercises nearly every shape). Another project only if the rule targets APIs used elsewhere.
- **has-code-fix** — does the rule ship a `CodeFixProvider`? (governs whether step 4 runs).
- **legacy-usage oracle** — a `Grep` regex for the API the rule flags (e.g. `Sql\.Ext\.(RowNumber|Rank|…|PercentileDisc)` reaching `.Over()`…`.ToValue()`), used in step 3 to detect missed sites. Derive from the rule's detection anchor; confirm with the user if ambiguous.

## Steps

Everything runs in a **throwaway worktree** and is **never committed** — the code-fix pass mutates tracked test source and can regenerate SQL baselines. Worktree placement and mechanics: [`worktree.md`](../../docs/worktree.md).

### 1. Scratch worktree

`git worktree add --detach <worktrees-root>/dogfood-<rule-id> origin/<analyzer-branch>` (base on the *remote* ref so it includes the latest pushed commits; `<worktrees-root>` per [`worktree.md`](../../docs/worktree.md) → *`<worktrees-root>` — where worktrees go*). Work there.

### 2. Pack + attach the analyzer

**A rule with no code fix takes a shorter path — skip the packing entirely.** Steps 2 and 4 exist to validate *package delivery* and the fixer; a new rule inside an already-shipped assembly changes neither, and `verify-analyzer-delivery.ps1` covers delivery on its own. When `has-code-fix` is false, the pack → cache-purge → local-feed → `VersionOverride` chain buys nothing and costs a pack plus a restore. Instead: build the analyzer project (`dotnet build Source/LinqToDB.Analyzers/LinqToDB.Analyzers.csproj -c Release`) and reference the DLL directly from the scratch consumer csproj —

```xml
<ItemGroup>
	<Analyzer Include="<path>\.build\bin\LinqToDB.Analyzers\Release\LinqToDB.Analyzers.dll" />
</ItemGroup>
```

— then go straight to step 3. **Base the scratch worktree on `origin/master` rather than the rule's branch** in this case: the corpus you are measuring should be the pristine one the prediction was made against, and the analyzer arrives as a DLL rather than from the tree. That also sidesteps the step-1 assumption that the branch is pushed, which is false while the rule is still uncommitted. (Used for `L2DB1002`/#5779: predicted seven sites, reported exactly seven.)

**And when the rule's branch touches no file under the consumer project, an existing worktree on that branch *is* the pristine corpus — reuse it instead of checking out a second one.** The reason to base on `origin/master` is that the corpus must be the one the prediction was made against, not that the worktree must be fresh; a branch whose diff is confined to `Source/LinqToDB.Analyzers` and `Tests/Tests.Analyzers` has a `Tests/Linq` tree identical to master's, and confirming that from the PR's own changed-file list is cheaper than a full checkout. Two conditions, both worth stating rather than assuming: the branch has merged master (else its `Tests/Linq` is merely *old*, not pristine), and the scratch edits — the consumer `.editorconfig` and the `<Analyzer Include>` — are reverted before anything is committed, since here they land in a worktree you *are* committing from rather than a throwaway. Re-running the dogfood after a review round is exactly this case: the analyzer under measurement is the fixed one, which a `origin/master`-based worktree cannot see. (Used on #5873's second review round, after five behaviour changes: same seven sites.)

- **Pack:** `dotnet pack <worktree>/Source/LinqToDB.Analyzers.CodeFixes/LinqToDB.Analyzers.CodeFixes.csproj -c Release -p:VersionSuffix=-dogfood<n>`. The leading `-` is required — `PackageVersion` is `$(Version)$(VersionSuffix)` concatenated (a bare `dogfood1` yields the invalid `6.4.0dogfood1`). Output lands in `<worktree>/.build/package/release/`.
- **Purge the extraction cache** so a re-pack of the same version isn't served stale: remove `~/.nuget/packages/linq2db.analyzers` (PowerShell tool).
- **Local feed** — add to the worktree `nuget.config`: `<add key="linq2db-testing" value=".build\package\release\" />` and a `packageSourceMapping` `<package pattern="linq2db.Analyzers" />` → that feed.
- **Reference from the consumer csproj** (the repo uses Central Package Management, so use `VersionOverride`): `<PackageReference Include="linq2db.Analyzers" VersionOverride="6.4.0-dogfood<n>" />`. If `dotnet format` later reports 0 diagnostics despite report mode finding sites, fall back to a direct `<Analyzer Include>` of the two built DLLs (`.build/bin/LinqToDB.Analyzers.CodeFixes/Release/{LinqToDB.Analyzers,LinqToDB.Analyzers.CodeFixes}.dll`) — `dotnet format` does not reliably load a `developmentDependency` package analyzer.

### 3. Report mode (crash / false positives / missed sites)

- Scratch worktree `Tests/<consumer>/.editorconfig`: `[*.cs]` → `dotnet_analyzer_diagnostic.severity = none` **and** `dotnet_diagnostic.<ID>.severity = warning` — silences every *other* analyzer so only the rule under test surfaces.
- Build with analyzers forced (they're off outside Release): `dotnet build <consumer>.csproj -c Testing -t:Rebuild --no-dependencies -p:RunAnalyzersDuringBuild=true -p:TreatWarningsAsErrors=false` (do a plain `-c Testing` build first to warm dependencies). Redirect to a log.
- Parse the `warning <ID>` lines → unique `file(line,col)` set. **Reconcile against the oracle grep** over the consumer: oracle-only = **missed site**; analyzer-only that isn't a real target = **false positive**; a build/analyzer crash or unhandled exception = **top-priority finding**. The analyzer reports at the chain-start line, so line-broken chains (`Sql.Ext\n.Lag(...)`) may under-count in the oracle — verify those by eye before calling them a discrepancy.

### 4. Code-fix mode (compiles / trivia / all-convertible-applied / skips justified)

Skip if the rule has no code fix. `dotnet format` traps (each cost a cycle on #5703):

- **Native back-slash project path**, via the **PowerShell tool** (not Git-Bash): `dotnet format 'C:\…\<consumer>.csproj' analyzers --diagnostics <ID> --severity info`. A forward-slash path fails to match MSBuild's `FilePath` → every project is "referenced" and skipped → *"Formatted 0 of 0 files"*.
- **Single-TFM the consumer** for this step (scratch `<TargetFramework>net10.0` + empty `<TargetFrameworks>`) — a multi-TFM project has every TFM-instance skipped as "referenced".
- **Drop the `= none` bulk** from the step-3 `.editorconfig` (leave only the per-ID `warning`) — the bulk `none` makes `dotnet format` skip loading the analyzer.
- `--severity info` is required for an `Info`-default rule (else the fix no-ops).

Then judge:
- **Rebuild** the fixed corpus (`-c Testing --no-dependencies`) → must compile (unless an opt-in option intentionally introduces type errors — see below).
- **Run the converted tests** when the fix changes the receiver's type or ties the code to one provider: on the provider the rewrite targets and on one other. Compiling is not enough there, and the consumer may hold no compiled query or correlated subquery, so add those two shapes as scratch tests. Rule and cases: [`authoring-analyzers.md`](../../docs/authoring-analyzers.md) → *Run the rewritten query, don't only compile it*.
- **`git diff`** → comments/formatting intact, no swallowed tokens/`;`, no over-collapsed multi-line chains.
- **Re-run report mode** → the **remaining** diagnostics are the skipped sites. Each must be a genuine no-fix decline (return-type divergence, non-constant modifier, unrecognized/non-convertible shape), **not** a convertible site the fix wrongly skipped. **A partial subset is a red flag, not an acceptable outcome** — if convertible sites are skipped, that's a code-fix defect (the #5703 case was `WellKnownFixAllProviders.BatchFixer` dropping physically-clustered edits; fix = a custom `DocumentBasedFixAllProvider`, see `authoring-analyzers.md`). Prove the fix with a **≥3-adjacent-occurrences** unit test (the Roslyn SDK's Fix-All leg).

### 5. Bailout clusters → analyzer-option candidate

When the surviving declines concentrate on **one** cause (e.g. all return-type-divergence), that's a signal to propose a **configurable, default-off** opt-in that overrides that specific bail (as #5703 added `linq2db.<ID>.apply_fix_on_return_type_mismatch`). **Quantify it** — "N of M declines are cause X" — in the report; don't silently accept the bailouts. If such an option exists, dogfood it too: enable it in the scratch `.editorconfig`, re-run step 4, and report how many more sites convert and **what compile errors (if any) it introduces** (on #5703, ~116 more converted, only 2 hard `CS1929` — the rest were inferred-context divergences that compile).

### 6. Measure build-time cost

The worktree already has the analyzer attached to the consumer, so the perf measurement costs one more build here and a fresh worktree later. Hand off to [`/profile-analyzers rules`](../profile-analyzers/SKILL.md) → *Mode: `rules`* with target `Tests/Linq/Tests.csproj` (`-Project Tests -Target Tests.Linq`); the rationale and thresholds are in [`authoring-analyzers.md`](../../docs/authoring-analyzers.md) → *Measuring a rule's build-time cost*.

Two things this step does **not** share with steps 3-4, both of which look like free reuse:

- **It needs its own build.** Step 3's `.editorconfig` bulk-`none` makes Roslyn prune every suppressed analyzer, so that build's `/reportanalyzer` output has neither the third-party yardstick nor our other rules — the one surviving row then reads as 100 % of analyzer time. Delete the scratch `.editorconfig` and rebuild.
- **It wants `-c Release`, not step 3's `-c Testing`.** `EnforceCodeStyleInBuild` is Release-gated, and the IDE rules are a large part of the yardstick the share figure is measured against.

Fold the resulting table into the step-7 report. If the rule is `investigate`, that is a finding of this dogfood, not a separate errand.

### 7. Report + teardown

One structured report: report-mode reconciliation (sites / false positives / missed / crash), code-fix outcome (converted / total, compiles?, trivia intact?), skipped-site classification, any option candidate with counts, and the step-6 perf table. Frame "found nothing / blocked" as a valid outcome. Then remove the worktree — it is throwaway, its edits are meant to be discarded, so no confirmation (`git worktree remove --force`, per `worktree.md`); verify the primary clone `git status` shows nothing from the dogfood.

## Don'ts

- Never commit or push anything from the dogfood worktree (mutated test source + regenerated baselines are all scratch) — the one exception is the perf baseline `/profile-analyzers rules` writes, which is a **corpus** file under `.claude/` and goes to the agents repo, not to any linq2db branch.
- Don't treat a partial code-fix apply as success — drive **every** convertible rewrite or root-cause why not.
- Don't skip the report-mode reconciliation — a green code-fix pass doesn't prove the analyzer flags the right set.
- Don't reuse the step-3 build's log for the perf table — see step 6.
