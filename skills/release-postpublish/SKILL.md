---
name: release-postpublish
description: After the release PR merges — verify nuget.org publication, publish the security advisories the release fixes, create the GitHub release, confirm the docs site deployed, open the next-version bump PR. Each step user-confirmed. Invoked by /release.
---

# /release-postpublish

## What this skill is (and isn't)

**Is:** the post-publish wrap-up. Runs after the release PR merges and CI tag-and-publishes nugets. Verifies the publish succeeded, propagates the release to docs + GitHub release page, then bootstraps the next development cycle (new milestone + version bump + `linq2db.t4models` re-pin).

**Isn't:**

- Not for the release-PR merge or the prerelease nuget team-test gate. Those live in [`/release-publish`](../release-publish/SKILL.md).
- Not for editing the release-notes content. That happened in `/release-notes-validate` during prep; this skill consumes the finalized notes for the GitHub release body.
- Doesn't republish nugets — that's CI's job. The skill only **verifies** what CI shipped.

## When to run

- Automatically by `/release` orchestrator when `/release-publish` confirms the release PR merged.
- Manually when resuming a release mid-postpublish phase.

## Required reading

- [`.claude/docs/release/external-repos.md`](../../docs/release/external-repos.md) — docs-site deploy target + GitHub release template anchor (`v6.0.0`).
- [`.claude/docs/release/first-run-todos.md`](../../docs/release/first-run-todos.md) — exact `gh release create` invocation (first-run-confirmable).

## Phase state

Five ordered steps, recorded in `state.postpublish.steps.<key>` by **direct edit of `.build/.agents/release-<ver>.json`** (no `release-state.ps1` action writes these keys — see `/release` step 6):

| Step | Key | Status flow |
|------|-----|-------------|
| 1. NuGet publish verify | `nuget-verify` | open → done / partial |
| 1b. Publish fixed security advisories | `advisories` | open → done / none |
| 2. GitHub release | `gh-release` | open → done |
| 3. Docs publish | `docs-publish` | open → done / no-run |
| 4. Next-version bump PR | `next-bump` | open → done |
| 5. Close release milestone | `milestone-close` | open → done / parked |

## Procedure

### 1. NuGet publish verification

CI builds and publishes nugets on the release-branch merge. Packages can take **minutes** to appear on nuget.org — re-run as needed; this skill doesn't poll-wait.

Action:
1. Run the verifier in **push-log mode** — it takes the expected list from the release build's push log and checks each package at its own version (see the warning below for why discovery mode is not enough):
   ```
   pwsh -NoProfile -File .claude/scripts/azp-step-log.ps1 -BuildId <n> -StepName 'Publish to Nuget.org'
   pwsh -NoProfile -File .claude/scripts/release-nuget-verify.ps1 -Action verify -PushLog <logPath> -WaitMinutes 45
   ```
   Read `complete` / `counts.missing`, never `ok`. Expect a lag: on 6.5.1, 0 of 40 packages were listed 6 min after the push and all 40 after ~25 min — so `-WaitMinutes` (in the background) rather than a single check. Discovery mode (`-Version <ver>`, no `-PushLog`) remains for when no push log is available; there the script:
   - Discovers packable projects under `Source/` and `NuGet/` — every csproj that isn't `<IsPackable>false</IsPackable>`. Dedupes by `<PackageId>` (or filename fallback) — EF variants share an ID.
   - Parallel-queries `https://api.nuget.org/v3-flatcontainer/<id>/index.json` (listed versions only).
   - Reports per-package: `published` (target version found), `latestListed` (most recent listed version), `fetchStatus`.
2. Render results:
   ```
   #  Package                              Target   Status     Latest listed
   1  linq2db                              6.3.0    ✓ published 6.3.0
   2  linq2db.SqlServer                    6.3.0    ✓ published 6.3.0
   3  linq2db.t4models                     6.3.0    ✗ missing   6.2.0
   ...
   ```
3. **Missing rows:** ask user: `re-run` (after waiting, packages may now be live) / `wait` (postpublish stays open) / `escalate` (something's broken — CI may have failed publishing; investigate before continuing).
4. Mark `done` only when **every** expected package is `✓ published`. Don't tick step 1 with missing rows.

> ### ⚠ The script's package list is a guess — take the authoritative one from the push log
>
> `release-nuget-verify.ps1` alone **cannot** answer "did everything publish". Three independent ways it reports a false green, all hit on 6.5.0:
>
> - **Discovery is incomplete.** Its csproj scan found 29 ids; the build pushed **40**. Missing were `linq2db.FSharp` and the seven per-RID `linq2db.cli.<rid>` pointer packages (`linux-arm64`, `linux-x64`, `osx-arm64`, `osx-x64`, `win-arm64`, `win-x64`, `win-x86`) that `dnx` resolves — none of which comes from an ordinary `<PackageId>`. A clean "no missing rows" would have left 8 packages unverified.
> - **One `-Version` does not fit every package.** `linq2db.EntityFrameworkCore` tracks the **EF major**, not the product version — 6.5.0 shipped it as `3.34.0` / `8.8.0` / `9.7.0` / `10.6.0` (from `Directory.Build.props`'s `EFxVersion` properties). Asking it for `6.5.0` matched a real-but-ancient EF6-line release and reported `published: true` for something this release never shipped. `linq2db.NHibernate` tracks the **NHibernate major** the same way (`NHxVersion`); asked for the product version it reads as missing.
> - **The top-level `ok` field is not a verdict.** It returned `ok: true` alongside `published: 1, missing: 28`; it reports fetch health, not publication.
>
> **Get the real list from the build**, then check each id against *its own* expected version:
> ```
> pwsh -NoProfile -File .claude/scripts/azp-step-log.ps1 -BuildId <n> -StepName 'Publish to Nuget.org'
> ```
> Grep the log for `Pushing <id>.<ver>.nupkg` and for `Your package was pushed.` — the two counts must match, with no `error` / `409` / `413`. That list is what to wait on — `release-nuget-verify.ps1 -PushLog <logPath>` reads it for you. nuget.org indexing lags the push by minutes, so re-poll rather than reading a miss as a failed publish.

**If the discovery list looks wrong** (a package the user expects is missing from the table, or an unpackable project is included): the script's heuristic (csproj `<IsPackable>` + `<PackageId>` element) can be off for niche cases. Add the missing id via `-ExtraIds linq2db.foo` and re-run; or fix the csproj heuristic detection in the script if the case is general.

### 1b. Publish the security advisories this release fixes

A published advisory makes Dependabot and NuGet audit alert every project on an affected version, so it goes out
only once the patched package can be installed: **after step 1 is `done`**, never on `partial`.

Action:
1. List the unpublished advisories:
   ```
   gh api repos/linq2db/linq2db/security-advisories --paginate --jq '.[] | select(.state == "triage" or .state == "draft") | {ghsa_id, state, severity, summary}'
   ```
   None → mark the step `none`.
2. Ask the user which of them `<ver>` fixes. The fix's PR is often public and names no advisory, so don't infer it
   from the release's PR list; auto-memory may record the pairing.
3. For each one the user names, show the advisory's package entries: ecosystem `nuget`, package `linq2db` (plus any
   other package that shipped the defect), `vulnerable_version_range` `< <ver>`, `patched_versions` `<ver>`. After
   the user confirms them, publish:
   ```
   gh api -X PATCH repos/linq2db/linq2db/security-advisories/<ghsa_id> --input <json>
   ```
   with `"state": "published"` and the `vulnerabilities` array in `<json>`. Re-fetch and check `state` and
   `published_at`.
4. **No CVE request** (`POST …/security-advisories/<ghsa_id>/cve`): the project does not request CVE ids.
5. Mark the step `done`, with the published ids in `state.postpublish.steps.advisories.published`.

The advisory ids and their fixes stay out of this file, the release notes and any public PR text until each one is
published.

### 2. GitHub release

Use the v6.0.0 template anchor (from `external-repos.md`). The `--generate-notes` flag is critical for the "New Contributors" auto-section — releases without it are missing that section.

Action:
1. Pull the `.lpx` artifact from the release-build pipeline.
   - **First run:** ask the user for the exact artifact path / download command (CI build URL → Artifacts → linq2db.LINQPad.lpx). Record in `first-run-todos.md` → resolved section under **GitHub release artifact path**.
   - Download to `.build/.agents/release-<ver>-artifacts/linq2db.LINQPad.lpx`.
2. Draft the release body. Short terse version of the release notes (the version's docs page, `https://linq2db.github.io/documentation/release-notes/<ver>.html`, has the full version). On first run, look at the v6.0.0 release page (`gh release view v6.0.0 --repo linq2db/linq2db`) to see the body template, then craft a parallel body for the current release. Surface the draft to user for review.
3. Create the release as a **draft** — **after** user confirms title + body + artifact list:
   ```
   gh release create <tag> --repo linq2db/linq2db --title "<ver>" --notes-file <body-md> --draft --generate-notes <lpx-path>
   ```
   - `<tag>` is the same as `<ver>` unless the project uses `v`-prefix tags — confirm on first run (`gh release list --repo linq2db/linq2db --limit 5` shows existing tag conventions).
   - Attach **only** the `.lpx`. Do **not** attach `.lpx6` or `.nupkg` (per user rule — those aren't useful as release attachments).
   - `--generate-notes` ensures the auto-generated "New Contributors" + "Full Changelog" sections appear underneath the user-authored body.
   - `--draft` lets the user tune the text on GitHub before publishing. **Tell the user** at this point: _"Release draft created at `<url>`. You can adjust the body / title / tag / attachments directly on GitHub before publishing. The `--generate-notes`-produced contributors + changelog sections are appended to your body; edit there too if needed."_ The publish step (4 below) is when the release goes live.
4. Wait for the user's explicit `publish` to make the draft live:
   ```
   gh release edit <tag> --repo linq2db/linq2db --draft=false
   ```
   Or the user clicks "Publish release" on GitHub manually.
5. Confirm the MCP Registry publication. Making the draft live is what fires
   `.github/workflows/publish-mcp.yml` — the `release: published` event does not fire on draft
   *creation*, so this is the only moment it triggers. It rewrites `Source/LinqToDB.CLI/server.json`'s
   two version fields from the tag (they are committed as `0.0.0`), polls nuget.org until it serves
   the package README carrying the `mcp-name` marker, then publishes via OIDC. **Nothing else
   reports its outcome** — a failed run is silent unless checked here:
   ```
   gh run list --repo linq2db/linq2db --workflow publish-mcp.yml --limit 1 --json conclusion,url,createdAt
   ```
   Then confirm the registry serves the new version (plain HTTPS GET — not `gh api`, this is not a
   GitHub host): `https://registry.modelcontextprotocol.io/v0.1/servers?search=io.github.linq2db/linq2db.cli`.
   - **On failure, re-run in CI** rather than reaching for the interactive publisher:
     `gh workflow run publish-mcp.yml --repo linq2db/linq2db -f tag=<tag>`. The dispatch path
     authenticates by OIDC too, so it needs no organization Owner and no secret.
   - **A release whose tag predates the workflow has no run at all** — a `release`-triggered
     workflow is read from the tree its tag points at. Publish that one by hand per
     `Source/LinqToDB.CLI/MCP-REGISTRY.md` → *Publishing manually*.
   - Registry publication is **not** a release blocker. If it stays broken, park it, note it, and
     carry on — the nugets are already live.
6. Mark step `done`. Record release URL in `state.postpublish.steps.gh-release.url`.
7. **→ Go check step 5 (close the milestone) now.** Publishing the release satisfies both of its preconditions — packages live, release published — and nothing later in this skill gates it. Step 5's own "don't let it slip" warning has now failed **twice** (6.4.0 and 6.5.0, both times the maintainer had to ask), so treat this line as the trigger rather than relying on remembering at the end: the numbering puts milestone-close last because that is usually when it comes up clean, not because steps 3 and 4 block it.

**The pipeline already created a draft — fill it, don't create a second one.** The release build's *Create Release Draft* step (`build-job.yml`) opens the draft as soon as the release branch builds, with only a one-line body (`[Release notes](…) [Nugets](…)`) plus `--generate-notes` output. This step's job is to replace that body with the authored one, so the flow is a **PATCH of the existing draft**, not a `gh release create`.

**Keep *New Contributors*, drop *What's Changed*.** `--generate-notes` emits all three of `What's Changed`, `New Contributors` and `Full Changelog` in a single API call — there is no flag to select among them, which is why the pipeline keeps the flag (the contributor credit is wanted) and the *body* is trimmed by hand here. Cut everything from `## What's Changed` up to `## New Contributors`; on 6.4.0 that took the body from 21 KB of 126 PR titles down to 5.1 KB. Compose it by slicing the fetched body at the `## New Contributors` anchor and prepending the authored preamble.

**Source the preamble from the release-notes harvest, not from PR titles.** Task 5 of the prep phase already produced curated per-PR blurbs at `.build/.agents/release-<ver>-notes-harvest.json`; read `items[]` where `includeBrief && !omit` (36 entries on 6.4.0). Structure follows the previous release's body, opened by the user-approved release overview from `/release-notes harvest` step 3 (`.build/.agents/release-<ver>-overview.md`; if absent, run that step first — never draft the overview here unreviewed): overview → `Highlights of this release:` → `Provider-specific highlights:` → per-tool sections → `[Full release notes](https://linq2db.github.io/documentation/release-notes/<ver>.html)` + `[Nugets](…)`. The page goes live with step 3's deploy, minutes after publishing.

> **`tag_name` is stripped by a PATCH that omits it.** Sending only `body` to `PATCH /repos/{o}/{r}/releases/{id}` on a **draft** release silently resets the tag to `untagged-<hash>`. Always include `tag_name`, `target_commitish` and `name` in the payload, then re-fetch and verify all of them plus the body (`github-authoring.md` → *Draft-release `tag_name` strip on PATCH*). Hit on 6.4.0 despite being documented.
>
> **Set `target_commitish` to the master-side parent SHA, not the branch name.** The pipeline's draft carries the literal `master`, and a draft's tag is only created at publish — so it would land on whatever `master` points at *then*. Any merge between draft and publish (the bump PR, a fix) would move the tag past the release. Pin the SHA from the warning below in the PATCH. (6.5.1: draft had `master`; pinned to `a98781700`.)

> ### ⚠ The release tag must land on `master`, never on the release-branch merge commit
>
> Whatever path creates the tag, it has to point at a commit **reachable from `master`** — i.e. the `master`-side (second) parent of the `master` → `release` merge, not the merge commit itself.
>
> **Why it matters.** `gh release create --fail-on-no-commits` (used by the release pipeline's *Create Release Draft* step) calls `isNewRelease`, which compares `{latest-release-tag}...HEAD` — where `HEAD` is the **default branch** — and accepts **only** `status == "ahead"`. A tag on the release-branch merge commit is unreachable from `master`, so the comparison returns `"diverged"` and gh reports *"no new commits since the last release"* even when there are hundreds. It ignores `--target` entirely: only the *previous* release's tag position matters.
>
> **The damage is deferred by exactly one release**, which is what makes this so easy to reintroduce: mis-tagging release *N* breaks release *N+1*'s build, not its own. On 6.4.0, `Create Release Draft` failed this way, and because it runs inside `build_job` — which `build_nugets_job` gates on via `dependsOn: build_job` + `condition: succeeded()` — the entire **nuget.org publish was skipped**. A cosmetic notes step blocked the actual release.
>
> **Content is identical either way**, so there is no reason to prefer the merge commit: the release merge brings `master` into `release`, so the merge commit's tree equals the `master`-side parent's tree (verified on 6.4.0 — both `841dc683d5`; and on 6.3.0 — both `51c6c066a1`).
>
> Get the right SHA from the merge commit, then verify before relying on it:
> ```
> gh api repos/linq2db/linq2db/git/commits/<release-merge-sha> --jq '.parents[1].sha'
> gh api "repos/linq2db/linq2db/compare/<that-sha>...HEAD?per_page=1" --jq '{status, behind_by}'
> ```
> Require `status == "ahead"` and `behind_by == 0`.
>
> **If a past release was mis-tagged**, move the tag rather than editing the release (the stored `target_commitish` is only consulted when the tag is *created*, so editing it changes nothing once the tag exists):
> ```
> gh api -X PATCH repos/linq2db/linq2db/git/refs/tags/<tag> -f sha=<master-side-sha> -F force=true
> ```
> Only safe while the release is not immutable — check `gh release view <tag> --json isImmutable`. (Done for `v6.3.0` on 2026-08-07: `b8263fd60` → `24d6a8e05`, identical trees, which unblocked the 6.4.0 release build.)

**Optional early draft:** During release prep (`/release-deps`/`/release-test-matrix` phase), the user may draft the GH release body early — and it's a strict win to do so, since `gh release create --draft` is cheap and lets the user iterate on body text incrementally without skill round-trips. If they did the early draft, this step (1) re-targets the draft via `gh release edit <tag> --target <sha>` to the **`master`-side parent of the release merge** — *not* the release-branch HEAD, per the warning above — (2) attaches the `.lpx` (early draft has no artifact), (3) surfaces the URL again with the "you can tune text on GitHub" reminder, (4) waits for user `publish`.

### 3. Docs publish

The site at `linq2db.github.io` is built from this repo's `docs/` and published by `.github/workflows/docs.yml` — there is no docs PR any more (#6265; the `linq2db/docs` repo and its Azure pipeline are retired). **Publishing the GitHub release in step 2 is what deploys it**: on `release: published` the `Build docs` job runs `docs/build.ps1 -WarningsAsErrors` on the tag, and `Deploy to linq2db.github.io` (environment `docs`, secret `DOCS_DEPLOY_KEY`) rsyncs the site over `linq2db/linq2db.github.io` `master` and commits `Docs: linq2db <tag>`. Prereleases deploy too (their packages link to their release-notes page). A release whose version is below the highest existing `v*` tag is **not** deployed: the `Check the release is the highest version` job answers `deploy=false` and `Build docs` is skipped, because that tree lacks the newer versions' pages — mark the step `no-run` and note that its page reaches the site through master with the next highest-version release (`/release` stops before such a release; see its *highest-version guard*). (6.6.0, the first live deploy: run [44359379359](https://github.com/linq2db/linq2db/actions/runs/44359379359), both jobs green in ~9 min, site commit `ffc55ba5f`.)

Action:
1. Find the run for the tag and report its id:
   ```
   gh run list --repo linq2db/linq2db --workflow docs.yml --event release --limit 3 --json databaseId,headBranch,status,conclusion,createdAt
   ```
   `headBranch` is the tag (`v<ver>`). Don't poll-wait on it; re-check.
   - **No run for the tag is expected only when the tag predates `docs/`** — a `release`-triggered workflow is read from the tag's tree, the same rule as `publish-mcp.yml` in step 2. Mark the step `no-run`; such a release cannot publish docs. Any other missing run (the release is still a draft, say) is a failure to investigate.
2. Check the jobs: `gh run view <id> --repo linq2db/linq2db --json jobs --jq '.jobs[] | {name, conclusion}'`. Expect `Check the release is the highest version`, `Build docs` and `Deploy to linq2db.github.io` `success`; `Detect docs changes` is `skipped` outside pull requests. (A tag older than the guard has no `Check …` job.)
   Also open the release's notes page, `https://linq2db.github.io/documentation/release-notes/<ver>.html` — `PackageReleaseNotes` and the release body link it.
3. **Verify the live site** by fetching a page that carries API *new in this release* — an existing page proves nothing, it was already deployed. Take the type or member from the release's `PublicAPI.Shipped.txt` delta. (6.6.0: `https://linq2db.github.io/api/linq2db/linq2db--LinqToDB.DataProvider.Access.AccessProvider.html` showed the 6.6.0-only `LibRed` member.)

   **URL pattern** (confirmed 6.5.0): `https://linq2db.github.io/api/<assembly>/<assembly>--<FullTypeName>.html` — e.g. `https://linq2db.github.io/api/linq2db/linq2db--LinqToDB.Mapping.DurationAttribute.html`. The folder is the entry's `output` in `docs/source/docfx.json`, and the filename starts with the assembly name and a `--` separator for the assemblies listed there in `assemblyUids`. EF Core and Identity are not listed, so their pages have no prefix: `https://linq2db.github.io/api/linq2db.efcore/LinqToDB.EntityFrameworkCore.<Type>.html`, one section for all EF Core versions (`?ef-core=ef10` picks one; #6611, first published with 6.7.0). It is **not** the flat `api/LinqToDB.<Type>.html` shape.
4. **On failure, re-deploy from the tag** once the cause is understood — user-confirmed, it overwrites the public site:
   ```
   gh workflow run docs.yml --repo linq2db/linq2db --ref <tag> -f deploy=true
   ```
   **Only from the highest released tag.** From 6.7.0 on the version guard covers a dispatch too: from a lower tag it skips the build and deploys nothing. Tags up to `v6.6.0` run their own unguarded `docs.yml`, and a partial re-run of an older run ("Re-run failed jobs", a single job) reuses the answer the guard gave back then. Either one replaces the site with an older tree and deletes the newer versions' release-notes pages that packages link to, so never dispatch, re-run or re-publish for a lower tag. The `docs` environment accepts only `v*` tags, so a `deploy=true` dispatch from `master` is refused. The dispatch reads `docs.yml` and `docs/build.ps1` from the tag's tree, and `-WarningsAsErrors` gates the deploying run too: a docs warning that first appears at publish time cannot be fixed by re-running — the way out is a new tag or a manual push, so stop and ask. (`/release-verify` step 4b builds the site during prep to keep this from happening.)
5. Mark step `done`. Record the run id in `state.postpublish.steps.docs-publish.run`.

### 4. Next-version bump PR (+ new milestone + `linq2db.t4models` re-pin) [R2-H]

Bootstrap the next development cycle.

Action:
1. **Compute next version.** Default: increment minor, reset patch (`6.3.0` → `6.4.0`). Show user:
   > _"Next version: `6.4.0` (default minor bump). Confirm or override: `6.4.0` / `6.3.1` / `7.0.0` / custom."_
2. **Milestone check.** Read open milestones; if `<next-ver>` isn't there:
   > _"Milestone `<next-ver>` doesn't exist. Create it? (`gh api repos/linq2db/linq2db/milestones --method POST -f title=<next-ver>`)"_
   On `yes`, create. Don't auto-create — explicit confirmation.
3. **Dispatch `/version-bump`.** The existing skill edits `Directory.Build.props` (Version + EFxVersion + NHxVersion). Per its contract it creates branch `infra/bump-versions` from `origin/master` and stops at "ready for user to confirm + commit + push + PR".
   - **Check `git branch --list 'infra/bump-versions*'` first.** Earlier cycles' bump branches are squash-merged, so they linger locally and `git worktree add -b infra/bump-versions` fails with `a branch named … already exists`. They are not this session's to delete; use a release-specific name instead (6.5.1: `infra/bump-versions` and `infra/bump-versions-6.6.0` both existed from 6.5.0, so `infra/bump-after-6.5.1`). Substitute that name in step 5's commands.
4. **Additionally re-pin `linq2db.t4models`.** Open `Directory.Packages.props`, find the `<PackageVersion Include="linq2db.t4models">` entry, update its `Version=` to the **just-released** version (the `<ver>` we just published, e.g. `6.3.0` — not the new `<next-ver>`). Show diff. This goes on the same `infra/bump-versions` branch as the version edits.
   - Grep for any other linq2db-published self-references (`<PackageVersion Include="linq2db..." />`) and flag for the user — there should only be `linq2db.t4models` today, but surface anything else found.
   - **Turn on package validation for every library package that just shipped its first version.** A package first published after the repo-wide `BaselineVersion` has no baseline to inherit, so its `.csproj` ships with `<EnablePackageValidation>false`; validate it from its first release on, not from the next major. `Grep` `Source/**/*.csproj` for `<EnablePackageValidation>false` and take each hit whose package was published in `<ver>` (step 1's nuget rows). Skip the packages with no API to validate — the `NuGet/*` provider meta-packages, `t4models`, the CLI, the LINQPad driver and `LinqToDB.Analyzers.CodeFixes`. For each one taken: add `<XBaselineVersion>` = its **first** published version next to the other `*BaselineVersion` lines in `Directory.Build.props`, delete the `EnablePackageValidation` line and its comment from the `.csproj`, and add `<PackageValidationBaselineVersion>$(XBaselineVersion)</PackageValidationBaselineVersion>` in its `Nuget` property group. Verify with `dotnet pack <csproj> -c Release -v:d` before pushing, grepping the log for `Building target "RunPackageValidation"` and the baseline value — a clean pack alone does not prove validation ran. Two failures to expect:
     - `PKV006 Target framework <tfm> is no longer supported` — a TFM dropped since the baseline. Keep the first-release baseline and list the dropped TFMs in `<PackageValidationBaselineFrameworkToIgnore Include="<tfm>;…" />`.
     - `CP0007` / `CP0002` between two TFMs of the **current** package (`Left`/`Right` both `lib/…` of the new build) — a per-TFM API difference the disabled validation was hiding. Not a baseline problem; ask the user whether it is intentional, and if so generate the suppressions with `/api-baselines` scoped to that project.

     When `BaselineVersion` or `EF3BaselineVersion` is raised, drop the `PackageValidationBaselineFrameworkToIgnore` items (`Source/**/*.csproj`) for frameworks the new baseline no longer ships. A leftover item gives no warning.

     (6.6.0 shipped EF11 `11.0.0` and the monorepo `linq2db.Identity` first, and `linq2db.Remote.HttpClient.Server` had been off since 6.2.0; bump PR #6351 missed all three. Identity hit the `CP0007` case, HttpClient.Server the `PKV006` one.)
5. **User-driven commit + push + PR.** Per `/version-bump`'s contract, the skill does not commit / push / open PR automatically. Surface the full diff for confirmation. **Push only once `linq2db.t4models <ver>` is listed on nuget.org** (step 1's verifier) — the re-pin otherwise fails restore with NU1102 and the PR's first CI run is wasted; committing locally earlier is fine. On user `go`:
   - `git add Directory.Build.props Directory.Packages.props` (plus any `.csproj` the validation sub-step touched)
   - `git commit -m "Bump versions for <next-ver>; pin linq2db.t4models to <ver>"`
   - `git push -u origin infra/bump-versions`
   - `gh pr create --base master --head infra/bump-versions --title "Bump versions for <next-ver>" --body-file <body> --milestone <next-ver> --assignee @me --draft`
6. Mark step `done`. Record bump PR number in `state.postpublish.steps.next-bump.pr`.

**Parked-merge if a published-this-release nuget is deferred.** If `state.postpublish.steps.nuget-verify.status == 'partial'` (per /release-publish's recovery flow — at least one package's publish to nuget.org was deferred due to size / transient failure / etc.), check whether the deferred package is referenced by `Directory.Packages.props` on the bump branch. The most common case is `linq2db.t4models` — if it's the deferred one, the bump PR's CI will fail to restore `>= <ver>` until t4models actually lands on nuget.org. Flag this to the user explicitly:

> _"Bump PR #<n> references `<deferred-package> <ver>` which is **not yet on nuget.org** (per nuget-verify partial status). CI will fail with NU1102 until the package is published. PR is parked — user merges manually after the deferred publish lands."_

Don't auto-retrigger CI repeatedly while parked; one retrigger after the deferred package lands is enough.

### 5. Close release milestone

Closes the milestone tracking issues + PRs that landed in this release.

**Preconditions are only these two:** the release has shipped (packages live on nuget.org, GitHub release published) **and** the milestone has no open issues or PRs. It does **not** wait on the docs deploy or the bump PR existing — neither is tracked by the release milestone, so gating on them just leaves a finished, empty milestone open for no reason. Numbered last because that is usually when it becomes clean, not because the other steps block it: close it the moment both preconditions hold, which is often right after step 2. (Closed this way on 6.4.0 — 175 closed / 0 open, with the docs PR still open and no bump PR yet.)

**Don't let it slip.** This is the step most easily dropped, because by now the visible work is done and attention has moved to the next cycle. When reporting remaining postpublish work, list it explicitly rather than summarising the tail as "docs + bump" — an empty milestone left open is invisible until someone goes looking for it. (On 6.4.0 the user had to ask.)

Action:
1. Verify the milestone has no open issues/PRs left:
   ```
   gh issue list --repo linq2db/linq2db --milestone <ver> --state open --limit 50 --json number,title,state,url
   gh pr list    --repo linq2db/linq2db --search 'milestone:<ver> state:open' --limit 50 --json number,title,state,url
   ```

   **`gh pr list` has no `--milestone` flag** — only `gh issue list` does. The symmetrical-looking form exits 1 with `unknown flag: --milestone` and dumps the help text, so the PR half of the check silently never runs if you don't read the exit code. Use `--search 'milestone:<ver> state:open'`, as above. (6.5.0.)

   A milestone's `open_issues` count from `gh api repos/linq2db/linq2db/milestones` includes **both** issues and PRs, so `open_issues: 0` is an independent cross-check on the two lists.
2. **Open items must clear or move first.** Two valid outcomes per item:
   - **Clear** — issue/PR is done but accidentally still open. Close it (issue: `gh issue close`; PR: only if it should have been merged or is no longer relevant).
   - **Move to next milestone** — work continues on `<next-ver>`. `gh issue edit <n> --milestone <next-ver>` / `gh pr edit <n> --milestone <next-ver>`.

   Surface the list to the user; **don't auto-move or auto-close** — the routing decision is per-item.
3. **Park if any item can't clear or move yet.** Common case: a deferred-publish package's follow-up fix issue (e.g. 6.3.0's `linq2db.cli` size issue #5535 + the related parked bump PR) is still being worked, and closing the milestone would mask the outstanding work. In that case:
   - Mark step status `parked` with an annotation pointing at the blocking item(s).
   - Don't close the milestone until those items resolve.
   - Periodically (next release prep / when user asks) re-check.
4. **Close once clean:**
   ```
   gh api repos/linq2db/linq2db/milestones/<number> --method PATCH -f state=closed
   ```
   (`<number>` is the milestone's numeric id, not the title — `gh api repos/linq2db/linq2db/milestones?state=open --jq '.[] | select(.title=="<ver>") | .number'`).
5. Mark step status `done`. Record close timestamp + items moved/closed counts in the annotation.

### Wrap-up

After all 5 steps and step 1b `done` (step 1b may be `none`; step 3 may be `no-run` for a tag without `docs/`; step 5 may be `parked` if deferred items keep the milestone open):
1. Print a summary: "Release `<ver>` complete. Bump PR `#<n>` is open for `<next-ver>`. Milestone <closed | parked: <reason>>."
2. Suggest the user runs `/session-reflect` to capture any first-run learnings into the long-term docs.
3. Suggest archiving the release state file (`.build/.agents/release-<ver>.json`) — gitignored; can stay as historical record.

## Don'ts

- Do **not** auto-publish the GH release or dispatch a `deploy=true` docs run. Both are user-driven mutations on shared / public surface.
- Do **not** skip `--generate-notes` on `gh release create`. The "New Contributors" auto-section is the user-visible artefact that gets missed when the flag is absent.
- Do **not** attach `.lpx6` or `.nupkg` to the GitHub release. Per user rule — those aren't useful and the practice is being dropped.
- Do **not** publish a security advisory before step 1 is `done`, and never request a CVE id for one.
- Do **not** tick step 1 (nuget verify) with missing rows. Re-run after waiting; if persistently missing, treat as a CI publish failure and escalate.
- Do **not** bump `linq2db.t4models` to anything other than the **just-released** version. The point of this re-pin is to have the next release cycle's T4 tests consume the freshly-published nuget; bumping to the next-version-being-prepped would re-introduce the chicken-and-egg cycle the re-pin was designed to break.
- Do **not** include unrelated changes in the next-version bump PR. It's a single-purpose commit: Version + EFxVersion + NHxVersion + `linq2db.t4models` re-pin + first-release package-validation enablement.
