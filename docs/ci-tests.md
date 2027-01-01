# Running tests on CI (Azure Pipelines)

linq2db's CI is Azure Pipelines, triggered from a PR via `/azp` comments posted on the PR itself. A CI run gives you two things a local run can't:

1. **Coverage across providers / platforms the developer doesn't have locally** — the CI matrix includes DB2, Informix, SAP HANA, SAP ASE, and other heavy providers most contributors can't stand up.
2. **Baselines regeneration in the remote `linq2db.baselines` repo** — successful CI runs commit regenerated baselines back to the upstream baselines repo, so later PRs diff against an up-to-date "before" state. A good reason to run CI even when the local run already passed.

## Commands

Posted as a plain comment on the PR (not a review comment):

| Comment | Effect |
|---|---|
| `/azp list` | Lists every pipeline registered on the repo (workflow names, status). Use first if you don't remember the exact `test-<name>` you want. |
| `/azp run test-all` | Runs the full provider matrix. Usually the right call after a PR first opens. |
| `/azp run test-<dbname>` | Runs a single-provider pipeline (e.g. `test-sqlite`, `test-sqlserver`, `test-firebird`). `/azp list` has the canonical names. |

The canonical `test-<name>` pipeline names are also enumerated in [`Build/Azure/pipelines/testing.yml`](../../Build/Azure/pipelines/testing.yml) — its `Build.DefinitionName` switch maps each to a `db_filter` (`test-access`, `test-db2`, `test-firebird`, `test-informix`, `test-mysql`, `test-oracle`, `test-postgresql`, `test-saphana`, `test-sqlce`, `test-sqlite`, `test-sqlserver`, `test-sqlserver-2019`, `test-sqlserver-2022`, `test-sybase`, `test-clickhouse`, `test-duckdb`, `test-ydb`, `test-metrics`). Read it to resolve a provider's pipeline name without spending a `/azp list` round-trip.

**Every one of these needs a PR to hang the trigger on — a bare branch push runs nothing.** `testing.yml` and `build.yml` are `trigger: none` with `pr: branches: include: ['*']`, and `default.yml` triggers only on `master` / `release`. So pushing a branch — a throwaway instrumentation probe, a bisect candidate, an experiment — produces no build at all, and `/azp run` is a *PR comment*, so there is nowhere to post it. Open a draft PR for the branch (confirm title/body per `AGENTS.md` → *Pull requests*), trigger the narrowest pipeline that covers the question, and close the PR plus its CI-created `linq2db.baselines` tracking PR when done. Reach for a single-provider pipeline here rather than `test-all`: it is the difference between one leg and the whole matrix. (Surfaced on #5737, where a `VisitConditional` probe had to run on the Linux SQLite leg — `test-sqlite` took ~35 minutes against `test-all`'s hour-plus.)

**Reading a job log through `gh api` needs `--allow-escape-sequences`.** The Azure log endpoints return terminal colour codes, and without the flag `gh` refuses the whole response with *"the response contains terminal escape sequences"* — an empty output file and an exit 1 that reads like an auth or URL error. `gh api "https://dev.azure.com/linq2db/linq2db/_apis/build/builds/<id>/logs/<logId>?api-version=7.0" --allow-escape-sequences`, then `Grep` the file. The same flag applies on GitHub, where it also gets you a finished job's log while the rest of the run is still going — `gh api repos/linq2db/linq2db/actions/jobs/<id>/logs --allow-escape-sequences` — whereas `gh run view --job <id> --log` refuses until the whole run completes.

**`testing.yml` lists *intended* pipeline names; it does not prove a pipeline is *registered*.** A `Build.DefinitionName` arm in that file only says "if a definition with this name runs me, do X" — the Azure DevOps definition itself is created out-of-repo. To check which definitions actually exist, read the **public** REST API (no write access, no `/azp list` PR comment, no round-trip through a maintainer):

```
Invoke-RestMethod -Uri "https://dev.azure.com/linq2db/linq2db/_apis/build/definitions?api-version=7.0"
```

`.value[].name` / `.value[].id` is the registered set. **Never conclude "pipeline `<name>` isn't registered" from repo contents alone** — that claim is one cheap read away from being settled, and getting it wrong produces a confidently-wrong review finding. (Surfaced on PR #5678: a review pass asserted the newly-documented `/azp run test-cli` had no matching definition and would not resolve; the API showed `test-cli` registered as id 29, so the observation was dropped as false.)

Posting the comment requires write access to the repo; for contributors without write access, a maintainer posts on their behalf.

## Which pipeline runs when

`Build/Azure/pipelines/*.yml` are the pipeline definitions; `templates/*.yml` are the job bodies they include. The trigger topology matters whenever you reason about "does CI actually cover this?":

| Pipeline | Trigger | Jobs it includes | Packs nugets? |
|---|---|---|---|
| `build.yml` | `pr:` every branch (`'*'`) — auto-runs on **every PR**; `trigger: none`, so no branch pushes | `build-job.yml` only | Yes (`with_nugets: true`) |
| `default.yml` | pushes to `master` / `release`, plus PRs targeting `release` | `build-job.yml` + `nuget-job.yml`; `test-matrix.yml` only when queued by hand with `run_tests` (#6128) | Yes |
| `testing.yml` | `/azp run test-<name>` comment only | `build-job.yml` + the provider matrix | No |

Consequences worth remembering:

- **A `master`-targeting PR runs `build.yml` and nothing else** until an `/azp run …` comment adds a run. `gh pr checks` on such a PR reports `default` as *skipping* — that's the configured behaviour, not a misconfiguration to investigate.
- **`gh pr checks` prints `fail` for a check in `ACTION_REQUIRED`** — a fork PR's workflow awaiting *Approve and run*. With the user's go-ahead an agent can approve it: `gh api -X POST repos/linq2db/linq2db/actions/runs/<id>/approve`. Read the diff first, `.github/` and build files above all, because approving runs the fork's code. Each later push by the author can need a new approval. `gh pr checks` can also leave such a run out completely, so on a fork PR look for it with `gh run list --repo linq2db/linq2db --commit <head sha>`. (#6333: the `build` run, which holds `Layout sweep`, waited unseen on two heads.) `merge-gate.ps1` reports such runs as `ci.held`. A 0-duration `fail` on every check means CI never started, not that everything went red: confirm with `gh pr checks <n> --repo linq2db/linq2db --json name,state` before reading it as a failure. (#6010: all 21 checks, including every `test-*` leg.)
- **`nuget-job.yml` never runs on a `master`-targeting PR.** Any gate placed there (nupkg size limits, package-content verification) is pre-publish only. To cover PRs too, the step has to also live in `build-job.yml` — which is exactly where a pre-merge regression gate belongs. The review-side rule for this is `code-reviewer` rubric rule 16 (*CI-check reachability*), in `review-rubric/rubric-ci-infra.md`.
- **Pack output is `.build/package/release`.** `build-job.yml` packs there and publishes it as the `$(artifact_nugets)` pipeline artifact; `nuget-job.yml` downloads that artifact into `.build/nugets` and works from the copy. A script that scans for produced packages needs whichever of the two paths matches the job it runs in.

## When to propose a CI run

- **After `gh pr create` (new PR)** — propose once, the pipeline *Scoped pipeline vs `test-all`* below picks: `test-all` unless the change maps to one database. Skip if the PR is draft and the user has said they want more local iteration before inviting CI attention.
- **After pushing new commits that move SQL emission on an active PR** — the prior CI baselines are stale; offer a follow-up run (`/azp run test-<affected-provider>` is usually enough). **Note that baseline updates land incrementally per provider config** — a recent commit on `baselines/pr_<n>` doesn't mean every file is current. To check whether a specific baseline file reflects the latest fix, `git -C ../linq2db.baselines log -1 --format='%H %ai %s' -- <path-to-baseline>`; if the timestamp predates the fix push, that file is stale and the corresponding CI provider job hasn't run yet.
- **After pushing fixes for a red `test-all` round** — offer `test-all` again in the push turn; "next: triage CI" is not an offer, because a push triggers neither `test-all` nor GitHub `tests [all]`. Check `git log HEAD..origin/master` first: `azp-run.ps1` refuses a head behind master, so ask "merge master, push, trigger" as one question rather than discovering the sync after the user asks where the run is. (#6157)
- **When the user asks "does this pass on X?"** for a provider that isn't set up locally — propose `/azp run test-<X>` instead of spinning the provider up.

One `/azp run` per meaningful change. Do not spam — each run consumes CI capacity.

**Sync the branch with `origin/master` before running tests or triggering CI.** A PR must be in sync with master to be merged, so results from a stale branch don't reflect the state that will actually be validated. `git fetch origin master`, then merge or rebase per the branch policy in [`AGENTS.md`](../AGENTS.md) → *Creating a new branch* (merge on long-lived / already-merged branches, rebase on short linear ones), **then** run. **A stacked PR is synced bottom-up:** merge master into the parent branch, push it, then merge the parent forward into the child — the child is conflict-free against its own base while the stack conflicts with master, which a base-only check never shows. GitHub's `mergeable` may show it — the child's merge ref is built on the parent's merge with master, so a child that is a fast-forward of its base can still read `CONFLICTING` — but closing and reopening the PR does not clear it, and `gh pr edit --base` is refused for a stacked PR. `git merge-tree --write-tree origin/master <child-head>` names the conflicting file in one call. `azp-run.ps1` enforces this: it exits 3 without posting when the PR head is behind master (`-AllowStale` to override). Check it when you **propose** the trigger, not when you post it — `git rev-list --count HEAD..origin/master` after a fetch — and when the branch is behind, ask "merge master, push, then trigger" as one question, so one yes covers the push the trigger depends on (#6155: a bare "trigger test-all?" approval hit exit 3 and cost a round-trip for the sync push). The symptom when it has been skipped: a push starts no `build` run at all, `refs/pull/<n>/merge` is stale or absent (`git ls-remote origin refs/pull/<n>/head refs/pull/<n>/merge`), and `mergeable` stays `UNKNOWN` — an empty retrigger commit and closing/reopening the PR do not help; syncing the stack does. (Hit twice on 2026-10-13 in two sessions: #6037 sat on #5707, which conflicted with master after the split-out #6025 landed.)

**A build error that appears right after a master sync may be master's own.** Two PRs can each be green and merge without a textual conflict, yet break master together. The recurring shape is one PR adding a `BannedSymbols.txt` entry while another adds a use of that API (#6155 banned `Type.GetMethod(string, Type[])`, #5640 had just added one → `RS0030` in master's Release build). Before attributing the error to the PR, check master's latest `build` run (`gh run list --repo linq2db/linq2db --branch master --limit 3`) and the failing job's annotations (`gh api repos/linq2db/linq2db/check-runs/<job-id>/annotations`). When master is red, fix it on its own branch and PR off `origin/master`, land that first, then re-sync the PR before triggering CI. A trigger on the broken base just reproduces master's red (#6251).

### Provider *breadth* is CI's job — never fan a local run out across the matrix

Local verification proves the mechanism on a representative subset; `test-all` proves it on every provider. When a fix touches provider-reachable code and the instruction is to make sure **all** providers cover it, that is an instruction about the tests' **attribution**, not about executing the matrix on the dev box: confirm the new tests carry bare `[DataSources]` (every configured provider, no exclusions, plus each one's `.LinqService` variant), then let CI fan out. Starting a rank of containers to do it locally costs per-provider `CreateDatabase` seeding — Oracle, DB2 and HANA are minutes each — risks the host OOM that kills containers with exit 137, and duplicates a matrix CI runs anyway.

Pick the local subset for *driver and engine diversity*, not count: the providers needing no container at all (SQLite.Classic, SQLite.MS, DuckDB) plus whatever is already running. Say which providers you covered and that the remainder is `test-all`'s, so the gap is explicit rather than implied.

(Surfaced 2026-09-08 on [#5893](https://github.com/linq2db/linq2db/pull/5893). A `DisposeAsync` / eager-load-preamble fix drew *"ensure we test all providers for such tests"*, which was read as a local matrix run; a batched plan to start `sql2022`, `sql2025`, `pgsql16`, `mysql`, `mariadb`, `firebird50`, `db2`, `oracle19`, `sybase` and `hana2` was answered with **"who told you to run full locally. just enable providers in tests and we will test it on ci"**. The tests already had bare `[DataSources]`, so the correct answer was one grep and zero container starts.)

### Scoped pipeline vs `test-all` — the mechanical rule

Match the pipeline to the change's blast radius, but note the genuinely scoped case is narrower than it looks: it is a change whose blast radius maps to **one database** — a provider's SQL builder, dialect, or schema provider. Everything else is `test-all`.

**Any change under `Tests/` gets `test-all`, unless the edited file is a provider-specific test whose fixture only runs for that one database.** This is deliberately mechanical, because the judgment-call version of it was overridden four times:

| Change | Recommended | Actual answer |
|---|---|---|
| `Source/LinqToDB.EntityFrameworkCore/` cache key (#5780) | `test-sqlite` + `test-sqlserver` | *"all"* |
| `Source/LinqToDB.FSharp` + one core comment (#5701) | scoped | *"run test-all"* |
| `Tests/Base/` lane classification + guard (#5614) | — | `test-all` asked for directly |
| One `[NonParallelizable]` attribute on `Tests/Linq/Common/DefaultValueTests.cs` (#5614) | `test-mysql` (CI caught it there) | *"trigger all tests, not mysql only"* |

The mechanism behind all four: a test surface living inside the main `Tests.Linq` assembly — the EF fixtures, `FSharpTests`, anything in `Tests/Base/` — **runs in every provider leg by construction**. So "the failure only showed up on MySQL" is evidence of one interleaving, not of scope. Offer the scoped option once with the reasoning, then take the answer without re-arguing it; the pipeline choice is the maintainer's.

**The table above runs one way, so don't read it as "always answer `test-all`".** Every row is *agent proposed scoped → maintainer said all*, which makes `test-all` look like the safe default that is never wrong. It is not: the correction has landed in the other direction too. 2026-09-06, [#5885](https://github.com/linq2db/linq2db/pull/5885) touched `Directory.Packages.props`, `nuget.config`, `Source/LinqToDB.EntityFrameworkCore/` **and** `Tests/Base/TestConfiguration.cs` — by the mechanical rule an unambiguous `test-all`, and that is what was proposed — and the instruction was *"run test-mysql on ci"*. The distinguishing feature is that the PR's whole purpose was **turning one provider on for one TFM**: every other leg was byte-identically unaffected (the other TFMs keep their existing package, the library edit only adds a `switch` arm), so `test-all` would have spent the full matrix to learn one thing. The generalisable shape is *a change whose observable effect is confined to enabling or disabling one provider*, which is narrower than "a change that touches provider-specific files". Still offer rather than assume — one counter-example against four does not flip the default.

**The mirror trap when reading a red build: a leg's name is where a test ran, not what it depends on.** The paragraph above says a `Tests.Linq` surface runs in every provider leg — true for the common `[DataSources]` case, and it makes a failure confined to two named legs read as *provider-specific*. But a fixture gated to a **data source** rather than a provider family runs only where that source is configured, so its failures land on exactly those legs and nowhere else. Read the failing test's attribute before attributing the failure to the databases in the job names. (2026-09-05, #5833: `test-all` came back red on `Lin s_SQLite` and `Lin l_SqlServer2017_2019` only, which was reported as "the SQLite failure". All four failing cases were one `[NorthwindDataContext]` test — `Northwind.SQLite`, `Northwind.SQLite.MS`, `SqlServer.Northwind`, `SqlServer.Northwind.MS` — i.e. every Northwind configuration there is, and the cause was a provider-agnostic expression-builder bug. The two legs are simply the two places Northwind exists.)

**`test-all` on a PR is not a full run.** PR pipelines set `full_run: false` (`Build/Azure/pipelines/testing.yml`); the netfx main suite of most entries, and every non-latest TFM's, runs only for a PR into `release` (`.github/workflows/tests-release.yml`, `full_run: true`): since #6128 a `master` push runs no provider leg at all. A change whose effect is netfx- or old-TFM-only — an `[ActiveIssue]` re-scope, a `#if NETFRAMEWORK` test — is unverified until the next release PR, unless `tests.yml` is dispatched with `full_run` for it; say so in the PR rather than reading a green `test-all` as coverage. (#5882 → release run 24621: `Issue3691Test` on netfx SQLite and `TestHalfVectorType` on netfx SQL Server 2025, both green on every PR run; fixed in #6126.) **Exception: DB-free tests.** A `[Test]` with no data source runs in every leg's main suite, including the unfiltered net47 run of the GitHub Access and SqlCe legs (see the TFM-coverage paragraph below). So a PR `test-all` does cover a `#if NETFRAMEWORK` path in DB-free test code. (#6131: `TestComparers`' netfx decimal comparer, 9005 tests on `Win g_SqlCE`.)

### An unreleased provider version's own enablement PR is expected to be red

When a **new provider version's** enablement PR has failing CI for that unreleased version, treat the red job as work-in-progress: don't fix it and don't mass-`[ActiveIssue]`-gate its tests. Maintainer: *"there is no sense to fix something that is not released yet."* Gating dozens of tests is a large diff that buries real signal, and fixing a hard provider limitation burns cycles on work that can wait for the release.

Fix only regressions on **released** versions — those have users. On #5485 the released Firebird 2.5/3/4/5 regression was fixed while Firebird 6's ~130 failures were neither fixed nor gated. This scopes out the *keep digging to the root, gating is a fallback* rule in [`AGENTS.md`](../AGENTS.md), which governs released code.

### CI connection strings come from the tracked `DataProviders.json`

The Azure pipelines resolve connection strings from the **tracked `DataProviders.json`** at repo root — never from the gitignored `UserDataProviders.json` or its `.template`, which are local-dev only. Wiring a new provider version into CI therefore needs **three** additions to `DataProviders.json`, alongside the `Build/Azure/**` config: `CommonConnectionStrings.Connections` (local-style port, e.g. `5419`), `AzureConnectionStrings.Connections` (port **5432** — the CI container maps the provider there), and the bare provider-name list further down. Those lines are column-aligned: clone the latest sibling version's line and change only the version and port, keeping the width equal.

Updating only `UserDataProviders.json.template` plus the `Build/Azure/**/pgsqlNN.json` lists is the failure mode — `test-postgresql` could not find the `PostgreSQL.19` connection string because `DataProviders.json` had no entry.

### Validate pipeline YAML before pushing

Run every changed `Build/Azure/pipelines/**` file through a parser before pushing (`python -c "import yaml; yaml.safe_load(open(f))"`). Two traps make this worth the step:

- **A line-deletion edit can merge adjacent lines.** Removing a line by matching `"\n<line>"` → `""` can consume the trailing newline too, collapsing the next line onto the previous one (`x86: true          ${{ if ... }}:`). Match the line *with* surrounding context so the following line keeps its leading newline, and re-grep for merge signatures (`}}            `, `true          ${{`) after any bulk removal.
- **The failure surfaces as a YAML-compile error, not a test failure.** A bad template fails at pipeline initialization, so `azp-build-failures.ps1` reports `failedTaskCount: 0` **and an empty timeline**. The real message is in the build's `validationResults`: `Invoke-RestMethod ".../build/builds/<id>?api-version=7.0"` → `.validationResults` (e.g. *"Mapping values are not allowed in this context"* with file:line:col).
- **At trigger time the same failure reads as "the run never started".** The bot answers `/azp run` with only *"Azure Pipelines failed to run 1 pipeline(s)"* and no check appears — but Azure *does* record a failed build of that pipeline on `refs/pull/<n>/merge`, and its `validationResults` hold the reason. It is not a merge conflict (that draws *"the pull request was updated after the run command was issued"*) and not the push race, so re-triggering changes nothing; `azp-run.ps1` now looks the build up and exits 4 with the message. A YAML parser cannot catch this class: the template is valid YAML, the invalid part is a runtime **expression** — on the #5942 stack `04cd93e53` dropped a clause from every step condition and left `condition: and(variables.title)`, and `and()` needs two arguments, so every Azure test run on four PRs was refused for four weeks while all GitHub legs stayed green (build 24338).

### The same setup script can run under two PowerShell versions

An Azure `PowerShell@2` step without `pwsh: true` runs Windows PowerShell 5.1, while GitHub Actions runs the same `Build/Azure/scripts/*.ps1` file under `pwsh`. Check both callers before using a PowerShell 7 option such as `Invoke-WebRequest -MaximumRetryCount`, and add `pwsh: true` to the Azure step when it is missing. (#6847)

## Posting the comment

`/azp` trigger lines start with `/`, which Git Bash silently path-mangles when passed via `gh … --body "/…"` — the comment posts successfully with a `C:/Program Files/Git/azp …` body and no error from `gh`. See [`agent-rules.md`](agent-rules.md) → **Windows Git Bash gotchas** for the full gotcha. Use `--body-file -` with a stdin heredoc so the leading slash survives:

```
gh pr comment <N> --repo linq2db/linq2db --body-file - <<'BODY'
/azp run test-all
BODY
```

Keep the body to the `/azp …` line alone — Azure Pipelines only parses that line, and extra text can suppress the trigger. After posting, verify with `gh api repos/linq2db/linq2db/issues/comments/<id> --jq '.body'` — the mangling is invisible from `gh pr comment`'s stdout, so the verify is the only way to catch it.

Posting is publicly visible and incurs CI cost, so follow the standard confirmation rules in [`agent-rules.md`](agent-rules.md): propose the comment, wait for explicit user approval, then post. For new PRs, the approval can come bundled with the `gh pr create` approval — e.g. "create the PR and run test-all".

**One `/azp run <pipeline>` comment starts *both* CI systems — there is no separate GitHub trigger to issue.** `.github/workflows/tests-comment.yml` fires on `startsWith(github.event.comment.body, '/azp run')` and resolves the Azure pipeline name against a `surfaces` map, so the same comment Azure consumes also launches the GitHub `tests` workflow's legs. Offering "re-run `/azp run test-all` **and** the GitHub tests workflow" as two actions is wrong, and the second one has no command behind it. Verify both started the same way you verify anything else: `gh pr checks <n>` for the Azure legs, and the workflow-runs query below for the GitHub half.

**A push shortly after the trigger can leave the two halves on different commits.** Azure binds its build to the head at trigger time. The GitHub half reads the head later, when its `authorize` job gets a runner, and posts its `tests [all]` status on that commit. So a pending or green `tests [all]` on the head does not show that the Azure half tested it. Check for a `test-all` check-run on the head (`gh api repos/linq2db/linq2db/commits/<head>/check-runs`), or read the build's `triggerInfo.'pr.sourceSha'` (`https://dev.azure.com/linq2db/linq2db/_apis/build/builds/<id>`). When the Azure half is on an older commit, post `/azp run test-all` again. (#6553: pushed 6 minutes after the trigger, `authorize` started 14 minutes after it; Azure 27081 stayed on the old head.)

**A push cancels nothing; a new `test-all` cancels every older in-flight test run on the PR — `test-all` and per-db, on both CIs.** A per-db run cancels nothing. Since #6288 (`autoCancel: false`) a follow-up push leaves the old `test-all` (and a manual *Rerun failed jobs*) running, so re-posting `/azp run test-all` is what supersedes it. Before posting `test-all` on a PR, check for per-db runs in flight there: they will be killed. Mechanics (#6485): `tests-comment.yml`'s `cancel_superseded` cancels older GitHub runs titled `tests #<n>` and, via the `AZURE_DEVOPS_PAT` secret, Azure `test-*` builds queued more than 30 s before the comment; `testing.yml`'s `cancel_superseded` job is the slower fallback by build id, waiting for an agent like any job.

**Cancelling an Azure build needs an `az devops login`, or a newer run that supersedes it.** A new `/azp run test-all` cancels the PR's older runs; the Azure Pipelines app has no `/azp cancel`, and the Azure scripts read the project anonymously. With a login that has Build *Read & execute* (see *A job that "hung" with no test failures*), `PATCH` the build with `{ "status": "cancelling" }` through `az devops invoke --area build --resource builds` (not tried yet as of 2026-12-19: read the build's status back). Either way needs the same go-ahead as any CI trigger. Without a login, say so at once and hand back `https://dev.azure.com/linq2db/linq2db/_build/results?buildId=<id>` for each in-flight build (`…/_apis/build/builds?branchName=refs/pull/<n>/merge`, status `notStarted` / `inProgress`); never probe environment variables for a token, which is credential exploration. (2026-08-17.)

## Waiting for a run to finish

**Waiting on a *GitHub Actions* run has a blocking form — use it instead of re-checking `gh pr checks`.** `gh run watch <run-id> --exit-status` blocks until the run finishes and exits non-zero if it failed, so launching it with `run_in_background` turns a CI wait into a completion notification; polling `gh pr checks` in a loop is the same waste as re-`Read`ing an output file. Get the run id with `gh run list --branch <branch> --limit 1 --json databaseId` — **except for a run started by an `/azp run` comment, which that query cannot see**: `tests-comment.yml` calls the workflow on `refs/pull/<n>/merge`, so the run is listed under neither the branch nor `tests.yml`'s own dispatch history, and the query answers with the branch's unrelated `build` run instead of nothing. Take the id from the PR check instead — `gh pr view <n> --json statusCheckRollup`, then the `targetUrl` of the `tests [<surface>]` context. (#5962, two wasted calls.) (Used throughout the #5731 CI rounds on 2026-09-03; three consecutive red→green cycles were driven this way with no polling.)

**Two limits on that blocking form, both of which bite on a long run — and what to use instead:**

- **The 600 s ceiling.** The watch converts a wait into a notification only while the run fits the Bash tool's 600 s limit; past that the task is killed and reported as *"failed with exit code 1"*, indistinguishable from the run failing — a silent false red.
- **The output file.** It re-prints the **entire job tree every interval**, so `Read`ing it costs O(intervals × tree): one read returned 986 lines / ~25 k tokens of the same tree repeated. For anything longer than ~10 minutes — a provider `test-all` is hours — skip the watch, check `gh api repos/<o>/<r>/actions/runs/<id>/jobs --jq '[.jobs[] | .conclusion // .status] | group_by(.) | map({state: .[0], count: length})'` on a wide cadence, then pull the non-green ones by name.
- **A PR's DB-free gate → [`wait-pr-checks.ps1`](../scripts/wait-pr-checks.ps1).** It does that wide-cadence poll and returns one summary plus an exit code (0 green / 1 non-green / 2 timed out), gating on the GH legs in its default `-Gate` list and treating the Azure contexts as informational (see [`github-actions.md`](github-actions.md) → *`build.yml` is a superset of Azure's `build` pipeline*).
- **`-Gate` overrides that list, which is how you wait on a single provider leg**: an offloaded leg surfaces as one commit status named `tests [<surface>]`, so `-Gate @('tests [clickhouse.all]')` waits on the ClickHouse leg and nothing else (#5962, a 75-minute wait that returned one line).
- **The gate is the status name, never the job name:** `-Gate @('Lin l_SqlServer2017_2019')` matches nothing, because a dispatched run's jobs are not in the PR's check rollup, so the wait reports the leg `missing` until it times out — 45 minutes on #6161, while the run had already succeeded.
- **With a run id** (`azp-run.ps1` prints it), [`gh-run-wait.ps1`](../scripts/gh-run-wait.ps1) `-RunId <id> [-JobFilter <regex>]` waits on the run itself.
- **Azure DevOps has no blocking form at all**; use [`azp-wait.ps1`](../scripts/azp-wait.ps1), which polls to a terminal state and returns the job list in one call, rather than re-calling `azp-build-info.ps1` (ten such polls on #5880, every one asking whether it had started yet — its queue wait was 7h17m).

**`azp-wait.ps1 -UntilJobsAppear` is for a build whose timeline is *empty*, and returns instantly otherwise.** It exits as soon as **any** `Job` record exists — and on the `default` definition a `Build` job is in the timeline from queue time, so the condition is already true on the first poll. The call then exits 0 within seconds, reporting the build as still `inProgress`, which reads exactly like a wait that ran and completed. Reserve the switch for the case it was written for (a queued build with no jobs yet); when you want *"tell me when stage X is done"*, poll for a **named job reaching a terminal state** instead. Terminal-state mode is the other wrong end — it waits for the whole matrix, long past the point the thing you cared about finished. (6.5.0: one wasted wait on build 23573.)

**A `default` build runs no provider matrix, on `release` or on the release PR.** It is `Build` + `Nugets Generation`: **38 minutes** end to end on 6.5.0 (`Build` 33 min, publish job 4 min). The release PR's matrix is the GitHub `tests (release)` run (#6128), about 2 h 45 min on 6.6.0 against ~18 h when Azure ran it. Don't wait for the whole `release`-branch build before checking the packages: `Nugets Generation` starts the moment `Build` ends (on 23573: `Build` ended 14:55:11, publish job started 14:55:26, nuget.org pushes done by 14:59).

**`wait-pr-checks.ps1` exiting 0 does not mean the PR can merge.** Its "Azure contexts are informational" rule is a claim about *coverage* — `build.yml` really is a superset of Azure's `build` pipeline — but branch protection does not read it that way: `master`'s `required_status_checks.contexts` is exactly `["build"]`, the Azure one. So the script can report *all gated legs green* while `gh pr view --json mergeStateStatus` still says `BLOCKED`, which reads as a puzzling contradiction if you take exit 0 as a merge signal. Treat exit 0 as "the DB-free gate is in", then check the PR's own merge state, and use [`azp-wait.ps1`](../scripts/azp-wait.ps1) for the Azure leg that actually gates. `gh api repos/linq2db/linq2db/branches/master/protection` is the one call that settles what is required — it also carries the review requirement, which is the *other* half of a `BLOCKED` a green build cannot clear. (6.5.0 prep PR #5905.)

**`.conclusion // .status` in a `statusCheckRollup` `--jq` prints blank for a running check.** An unfinished `CheckRun` can carry `conclusion: ""`, and jq's `//` falls through only on `null` / `false`, so the status is never reached and the leg reads as no result. Test it explicitly: `if (.conclusion // "") == "" then .status else .conclusion end`. (#6265: Azure `build` legs in progress printed `""`.)

## A green provider leg covers only the TFMs it ran

On test-all, the Azure Windows SQL Server ≤2016 legs run the Linq tests on NETFX only; the Windows 2017+ legs run only the EF Core NETFX tests, and the Linq tests for 2017+ run on the GHA Linux legs (net10). The GHA Access legs are net47 x86, the SqlCe leg net47 x64, and GHA `Win s_SQLite` runs only EF Core. So "passes on SQL Server 2022" is not net47 coverage. List a build's steps with `azp-step-log.ps1 -BuildId <id> -StepName "Tests ("` (a substring match) before reading a green leg as cross-TFM evidence. (#5983: the TFM-dependent failure looked version-dependent.)

**A build named `test-all` is not proof the full matrix ran — count its legs before citing it.** Azure `test-all` builds [24584](https://dev.azure.com/linq2db/0dcc414b-ea54-451e-a54f-d63f05367c4b/_build/results?buildId=24584), 24557 and 24538 each had 14 jobs, almost all Windows SQL Server legs, against 30 test legs in the release PR's full run; citing them as "the last three full test-all runs were green" claimed SQLite and ClickHouse coverage they never had. List the jobs (`/_apis/build/builds/<id>/timeline`, `type == 'Job'`) and match the legs to the provider you are reasoning about. (6.5.1 triage of build 24621; why those runs were narrow was not investigated.)

**A scoped Azure pipeline can be green while running no tests at all.** Azure `test-clickhouse` [24596](https://dev.azure.com/linq2db/0dcc414b-ea54-451e-a54f-d63f05367c4b/_build/results?buildId=24596) reported every job succeeded while all six of its `Tests (…)` tasks were `skipped`; the ClickHouse cases ran only on the GitHub run the same comment started, which was red. Before counting an Azure scoped leg as coverage, confirm that at least one `Tests (` task ran (`azp-job-durations.ps1 -BuildId <id>`, `result` per task). When none did, the GitHub run is the only verdict. (#6116; the reason the tasks were skipped was not investigated.)

**A green SQL Server setup step does not prove the test databases exist.** The `Build/Azure/scripts/sqlserver.*` scripts run `sqlcmd` without `-b`, so a failed `CREATE DATABASE` prints a `Msg <n>` line and still exits 0. On a Windows 2017+ PR leg that runs EF.Core only (EF uses its own `EnsureCreated` catalogs), nothing then opens the database, and the failure first shows on a release run as `Cannot open database`. To check a setup change, read the step log with `azp-step-log.ps1 -BuildId <id> -StepName 'Execute Global Setup Script'` and look for `Msg` lines. (#6161: the plan critic refuted "the green Win EXTRAS leg proves `win-mssql-2025` accepts the contained/CS databases"; the step log settled it.)

**Testing an Azure `test-workflow-*.yml` change on an offloaded leg.** PR pipelines pass `offload_linux_to_github` / `offload_windows_to_github: true` (`Build/Azure/pipelines/testing.yml`), so legs marked `gh_linux` / `gh_windows` never run the Azure template on a PR. Today that means every linux leg and every x86 Windows leg. Only a `default` build queued by hand on `master` with `run_tests` runs them on Azure. To cover them before merge: push a `TEMP:` commit setting the flag to `false`, run the narrowest surface that selects the leg (e.g. `test-access` for x86), then revert in a follow-up commit. (#6132: build 24678, `40e3cc25a`.)

## Reading failed CI test runs

**Find *which* pipeline failed with `gh pr checks <n>`, not `gh api commits/<headSha>/check-runs`.** The auto-triggered `build` pipeline (and any pipeline Azure runs against the PR *merge* commit) attaches its check to that merge SHA — a different commit than the PR head — so `gh api repos/linq2db/linq2db/commits/<headSha>/check-runs` can silently omit it. Seen on #5703: the head's `check-runs` listed only `test-all` (all green) while `gh pr checks 5703` showed `build	fail` (buildId 22173, sourceVersion = the Azure merge commit). Treat `gh pr checks <n>` as the authoritative "is CI failing?" list; use the `check-runs` API only to resolve a *specific* named check's `buildId`.

**On a red GitHub Actions run**, `gh run rerun <run-id> --failed` re-runs only the failed jobs and leaves the others' green in place — against a flaky leg it also *distinguishes* a flake from a real failure in one cheap run — and `gh run view --job <job-id> --log-failed` prints only the failed steps, instead of `--log` on a job that produced tens of thousands of lines. Not for a `tests` leg: those job logs run to several MB, and `--log-failed` stream-errors on a single job too (#6316: a 7.8 MB DB2 leg). To triage one red `tests` leg, read its check-run annotations first: `gh api repos/linq2db/linq2db/check-runs/<job-id>/annotations`. They list up to 10 failing tests with the start of each message, plus a line saying how many more failures are in the summary table. Download the log only when the messages aren't enough to tell what failed (#6316: all 12 ClickHouse failures were identified this way). For every red leg of a run at once, grouped by test across legs, use [`ci-run-annotations.ps1`](../scripts/ci-run-annotations.ps1) `-RunId <id>`. For the log, use `gh-run-logs.ps1 -RunId <id> -JobFilter <leg>`, then `ci-test-verdicts.ps1 -Dir`.

**Never re-run a `build` run of an older head.** Before `gh run rerun` on a PR's `build` run, read the PR's head and compare it with the run's `headSha`. If they differ, don't re-run: `build.yml` has one concurrency group per PR with `cancel-in-progress`, so the old head's run cancels the new head's. If it already happened, `gh run rerun <new head's run>` restores it. (#6581, 2026-12-27)

**A client timeout in the log: tell a hang from thread pool starvation before naming a cause.** Read the `running... <n> completed | active: …` lines during the wait, and the duration of the failed test.

- **Hang:** the failed test is the only active one, `<n>` doesn't change, and the test ends right at the timeout (`1m 40s 027ms` for 100 s). The pool was free to fire the timer, so moving other tests off the pool changes nothing.
- **Starvation:** tests of other provider lanes are active, usually one that blocks many pool threads, and the timeouts hit a different test each time ([`testing.md`](testing.md) has the test-side rule).
- **Overloaded agent:** always the same heavy test, active on both providers of the leg at once, and running far longer than in green builds, while the rest of the run is as fast as usual. Compare its `[slow]` lines between red and green builds. The Azure Windows agents have 2 CPUs (`cpus=` in the `[parallel]` line) and also host the database container. `Timeout expired … obtaining a connection from the pool` then doesn't mean that the pool is full: count the connections the test needs against the pool size (default 100). Make the test's data smaller. (#6918: `EagerLoadMultiLevel` on SQL Server 2012. The link from load to timeout is concluded from the timings, not reproduced.)

(#6856 against #6327: both are remote calls that time out. The five SQL Server hits of #6856 all had the first pattern, so #6709, the fix for #6327, didn't make #6872 redundant.)

**The annotations can leave out the failure that caused the rest.** They list about 10 failing tests, not the first 10 by time. When they look like missing seed data (no `Person` or `AllTypes` rows), fetch the log and read its first `failed` line, usually `CreateDatabase`, before judging any listed test. (#6708: 10 of 70 SqlCE failures were annotated and `CreateDatabase` was not among them. SQL CE had rejected its CRT binary as unsigned while loading, so no seed data was written.)

**"The CRT binary present in application/bin folder is not signed" on `CreateDatabase("SqlCe")` is environmental.** It started with runner image `windows-2025-vs2026` 20261213.340.1 (December OS update), hit 4 runs on 3 PRs from 2026-12-18 to 12-20, all in the net11.0 suite, and a rerun of the failed legs passes. SQL CE runs `ValidateCRT` (WinVerifyTrust on `msvcr90.dll`) only when that file sits next to its natives or in their `Microsoft.VC90.CRT\` folder. The MSI's `Private\amd64\` has one (net10/net11 loaded from there), while the install root the GAC path uses (net462) has none. The failed `CreateDatabase` leaves the rest of the leg without seed data, so its other failures validate nothing: re-run the failed legs (`gh run rerun <run> --failed`) rather than calling the run green. #6726 removes the check by deploying the natives without the private CRT.

**It can also show up as a crash with no failed test:** `Native components of SQL Server Compact engine are not loaded` from `SqlCeConnection.Finalize()`, then `Test host crashed; recovered N test result(s)`. The log may have no CRT message, so the link is likely, not proven. Re-run the leg the same way. (#6584, 2026-12-26: 215 of about 11,800 tests had finished. A local run the same day showed the CRT message together with the crash.)

**Search a GitHub leg log for a test by its case name alone.** A test leg prints each skipped case with its reason (`<Case>(<args>): <reason>`, then `skipped <Case>(<args>) (<ms>)`) and a failure as `failed <Case>(<args>)`. The raw log has an ANSI reset between `skipped` and the name, so a fixed-string search for `skipped <Case>` matches nothing, even on a run where the case was skipped. Count lines that contain the case name, and attribute them to a suite by the `##[group]main suite, <tfm>` and `Test run summary … (<tfm>|<arch>)` lines around them. (#6726 plan, critic round 12.)

**`--log-failed` waits for the whole run, not the job.** While any other job is still running it refuses with `run <id> is still in progress; logs will be available when it is complete`, and `gh api …/actions/jobs/<id>/logs` fails too. A finished failed job's findings are in its check-run annotations already; a `Layout sweep` failure is also reproduced locally with `ci-layout-annotations.ps1 -Base origin/master -Ref origin/pr/<n> -FailOn <the workflow's list>`. (#6553) An empty answer from `gh api …/actions/jobs/<id>/logs` with exit code 0 is not an empty log: it also happened after the run was complete. `gh run view --job <id> --log` returned the log. (#6809)

**A red `tests` leg whose only annotation is `report-trx: results directory 'TestResults' does not exist` ran no tests.** Name the failed legs and steps in one call: `gh run view <run-id> --repo linq2db/linq2db --json jobs --jq '.jobs[] | select(.conclusion=="failure") | [.name, (.steps[] | select(.conclusion=="failure") | .name)] | @tsv'` (`steps` is inside `jobs`, not a top-level `--json` field). A failure in `Start the database` or an earlier step is infrastructure: re-run the leg, don't attribute it to the PR. (#6343: `Lin j_Oracle1819` died at `Start the database`.)

**Before attributing a red `tests` leg to the PR, or re-running it, check whether master has fixed that test since the branch point:** `git log --oneline origin/pr/<n>..origin/master -- <failing test file>`. A hit means the failure is not the PR's. (#6464: `Issue356Tests.Test1Unsorted` red on 6 ClickHouse contexts, made order-independent on master by #6465 after the PR branched.)

**Before a local repro, read the failing test's full message and stack in the leg log.** If the top test-side frame is in `Tests/Base` (`AssertQuery`, `AreEqual`), the test harness threw, not the query under test. A `StrongBox<T>.Value` in the expression text marks `AssertQuery` re-running a correlated subquery once per outer row. `ci-test-verdicts.ps1` can leave `details` empty, so take the stack from the log itself. (#6342: a 30-minute cold build reproduced what the stack already showed.)

**A failed job can't be re-run while the rest of its run is still going.** `gh run rerun <run-id> --job <job-id>` (and `--failed`) refuses with `job <id> cannot be rerun` until the whole run has completed — a `tests` run whose other legs take another hour keeps an early red leg un-rerunnable for that hour. Wait for the run with `gh-run-wait.ps1 -RunId <id>`, then re-run. (#6347: `Win s_SQLite` went red ~40 min into a ~2 h 45 min run.)

**"Did this test or this error fail before, on any PR?" is [`gh-flake-history.ps1`](../scripts/gh-flake-history.ps1), not a log download.** A failed job's check-run annotations name each failing test (`title`) with the start of its message, so the script scans hundreds of failed jobs across recent `tests` / `tests (comment)` runs without fetching a single multi-MB log. Filter with `-JobRegex`, `-TitleRegex` and `-MessageRegex`, then fetch only the hit jobs' logs with `gh-run-logs.ps1`. It lists failed runs only, about two months for `-Count 100`. A flake that a rerun turned green leaves its run `success`, so add `-IncludeGreenRuns` to catch it, over a much shorter window. `gh-leg-history.ps1` answers a different question: how one leg did across runs. (#6074: 140 failed runs, 467 jobs. The same Octonica cancellation had hit 5 different ClickHouse tests, filed as #6327.) Run the "has master fixed that test" check above first. Even the default scan can exceed 10 minutes, so always start it in the background. (#5901, #6697) Also search PR text for the test name alone: `gh pr list --repo linq2db/linq2db --search '<test>' --state all`. Adding the provider hides reports from other providers. (#6697: "Simple14 HANA" missed #6677's note that the test fails on PostgreSQL 17 on master.)

**The same question on Azure is [`azp-flake-history.ps1`](../scripts/azp-flake-history.ps1)** `-TestRegex <name> [-MessageRegex] [-TaskRegex] [-Definition test-all] [-Count 30]`. Azure has no annotations, so it runs `azp-build-failures.ps1` over the recent failed builds in parallel and deletes the logs afterwards (`-KeepLogs` keeps them). Don't hand-roll that sweep. (#6582: hand-rolled twice to date the onset of `TestExpressionVisitorHops(10)`.)

**Before fixing a test that fails across unrelated PRs — or offering to file an issue for it — search issues and PRs for it**: `gh issue list --repo linq2db/linq2db --search "<TestName>" --state all` and `gh pr list --repo linq2db/linq2db --search "<TestName>" --state all`. A shared red is visible to every session and contributor, so an issue, a gate PR or a fix PR often already exists. (#6582 was branched while #6578 already targeted the same test. 2026-12-05: an issue was offered for `OuterJoinedSiblingProjectionOverValues` on Access LibRed while #6598, gate #6596 and fix #6597 were all open.) **Do this before naming a cause, too.** Search with the full test name: GitHub does not match part of a word (`VisitorHops` missed #6822, `TestSqlVisitorHops` found it). Fetch the corpus and search its `origin/master` (`git -C .claude grep <TestName> origin/master -- docs`), not the checkout. (#6725: a JIT cause was reported while the right one had been on corpus `master` for two hours.) Search it for a fixed part of the error text as well: the advice for a kind of failure is filed under its message, not under every test that hits it. (#6912: `TestPreserveExceptionOnHop` had no hit, `Too many stack hops` leads to the section with the JIT settings to try and the stack-size variable that does nothing.)

**`Grep` over a directory of downloaded GitHub job logs can return nothing while a single file matches.** The logs carry ANSI escapes, so ripgrep classifies them as binary and skips them when searching a directory. A file passed explicitly as `path` is still searched. Grep each log by its own path, or parse with `ci-test-verdicts.ps1`, which strips the escapes. (#6074: a directory `Grep` over seven ClickHouse logs found no `failed` line; the per-file `Grep` found it.) Within one file, don't anchor on the result marker either: each result line is `<timestamp>Z ESC[m ESC[31mfailed …`, so patterns around the marker (`^failed`, `Z failed `, `failed \w+\("Firebird`, `mfailed `) returned nothing through both `Grep` and `Select-String`, while plain text elsewhere on the same file (`lock conflict`) matched. Strip the escapes first — `[System.IO.File]::ReadLines` with `-replace '\x1b\[[\d;]*m',''` per line — or use `ci-test-verdicts.ps1`. (#6556, 2026-11-30: six marker patterns missed on a log with 240 failures.)

Azure per-task error messages aren't in the GitHub check-runs annotations — they're in the Azure DevOps build logs, whose `dev.azure.com/linq2db` build API is publicly readable.

The build API's reads are anonymous, but the pipeline **run-preview** endpoint is not. An anonymous `POST _apis/pipelines/<id>/preview` (`previewRun: true`, which compiles the YAML with chosen `templateParameters` and queues nothing) returns **200 with an empty body** rather than 401, so it reads as success. Treat an empty `finalYaml` as "not authenticated", not as a compiled pipeline. (#6128: the `default.yml` `run_tests: true` compile check had to be recorded `skipped`.)

Read them with [`.claude/scripts/azp-build-failures.ps1`](../scripts/azp-build-failures.ps1), not by hand — it does the timeline + parallel log fetch + per-failure parse in one call:

```
pwsh -NoProfile -File .claude/scripts/azp-build-failures.ps1 -BuildId <n>
```

Output: JSON with `{ buildId, logsDir, failedTaskCount, tasks: [{ name, logUrl, logPath, failures: [{ test, errorMessage }] }] }`. Logs persist under `.build/.agents/azp-<n>/` for follow-up `Read` / `Grep`.

- **On a `test-all` build, launch it in the background.** That definition's timeline carries ~200 records and the script fetches a log per failed task, which overruns the 600 s tool timeout and gets moved to the background anyway (measured on build 22792, 19 failed tasks). Wait for the completion notification — don't poll the output file, per [`turn-conduct.md`](turn-conduct.md) → *Waiting on background work*. A single-provider definition is small enough to run inline.
- **Prefer the script's parsed `failures[]` over hand-grepping those raw logs** — a bare `TestName("Provider…")` grep also matches the log's diagnostic / progress lines (lane diagnostics, timing, retry echoes), inflating the failing set (once turned PG failures on 9.2–10 into a false "all 9.2–12 fail"). If you must grep the raw log, anchor on the runner's `failed` marker (`failed.*TestName`) and dedupe.
- **`failedTaskCount: 0` does not mean "nothing failed".** A build red for a **non-test** reason (compile error in a `Build …` step, restore failure, a `Command line` step wrapping `dotnet build`/`publish`) carries the failure in a `buildFailures: [{ name, issues, logPath, errors }]` array.
- **Read `errors[]`, not just `issues`.** For `Command line` steps the timeline `issues` are often only a generic wrapper (`Cmd.exe exited with code '1'`); the real `CSxxxx`/`MAxxxx`/`MSBxxxx` message is in the fetched task log (`logPath`), parsed into `errors[]`.
- **HTTP 402 on `Publish to Azure Artifacts feed` is infra.** Payment Required — artifact quota / billing — is unrelated to the code and shows up in `buildFailures[]`; a build red *only* for this is not broken tests (it bit a green master build at build 21987).

**Check `.status` / `.result` before trusting a build's failures at all — a *cancelled* build reports its killed tasks as failures.** `azp-build-failures.ps1` is faithful to the timeline, and a cancelled build's timeline is full of tasks that were terminated mid-run, so it returns a plausible-looking `failures[]` describing nothing real. On 2026-09-05 build 23400 (`completed/canceled`) yielded four failures including a ClickHouse connection error, and the conclusion "Azure fails this test too" was built on it and stated twice before the cancellation was noticed — the valid build for that PR, 23407, had two entirely different failures and no ClickHouse one. A cancelled build's `/timeline` endpoint also starts returning **HTTP 204 No Content** once it is cleaned up, so the same script that worked minutes earlier suddenly reports nothing; read that as "this build is gone", not "this build is clean".

**A red `Create Test Baselines Branch` (Azure) or `Rebase test baselines branch` (GitHub) with zero failed tests is a baselines-branch failure, not a test failure. Read its message: the two causes take opposite remedies.** On Azure, `azp-build-failures.ps1` reports it as a `buildFailures` entry.

- **`Failed to push rebased baselines after 5 attempts`**: the branch kept moving under the rebase, or the push kept failing. Re-run only, **never delete the branch**: it holds every provider's baselines, and the next run rebases it again. (#6222)
- **`Failed to rebase baselines PR on origin/<base> even with conflicts resolved to its side`**: rare since #6291, because an ordinary conflict with another PR's baselines is now resolved to the base's side and the legs regenerate this PR's own files. Delete `baselines/pr_<n>` (`gh api -X DELETE repos/linq2db/linq2db.baselines/git/refs/heads/baselines/pr_<n>`, which closes its tracking PR) and re-run `test-all`.

**One `/azp run` starts both CIs on one baselines branch, and the GitHub legs do not wait for Azure's rebase.** The rebase's push is leased on the tip it rebased, so a leg that pushes meanwhile makes it fetch and rebase again. Runs before #6222 used `git push -f` and could delete such a leg's commit: the leg's log shows its push succeeding, but the branch has no `[<Platform> / <Leg>] baselines` commit from that run. Re-run that leg. (#5673: the SQL Server 2017 + 2019 baselines stayed at an earlier run's content under a green CI.)

**Thousands of reds on a few legs: read each leg's first failure by timestamp before grouping by message.** A throw inside a pooled component (an optimizer visitor, a cache) poisons every later test in the process, so the most frequent message is the symptom. Group `ci-test-verdicts.ps1` output by test across the legs: a test that fails on every red leg is the candidate root. (#6158.)

**A PR check's `detailsUrl` names *which build* it came from, and the checks list shows the newest.** When a PR has had more than one run of the same definition, `gh pr view <n> --json statusCheckRollup` reports the latest build's result while a `-BuildId` you picked earlier describes an older one. Comparing "the failure scan" against "the check status" then compares two different builds and produces a contradiction that looks like a mystery — a leg reported SUCCESS while a failed task sat inside it. Extract the id from `detailsUrl` (`…/_build/results?buildId=<n>`) and confirm both halves of any comparison refer to the same build.

**On a leg that retries, `reportedFailedTotal` and `failures[]` sum across attempts.** A test that failed once and passed on retry appears in `failures[]` indistinguishable from a hard failure, and the total counts it once per attempt — build 22978's Oracle leg reported `reportedFailedTotal: 49, truncated: true` for a real persistent set of **4**. The tell is more than one `Test run summary:` block in the same log, plus a `Retry summary: Failed! after N/N attempts` line. Dedupe `failures[].test` first, then confirm each survivor against the **last** attempt's summary before reporting a count. This is the one case where *prefer the script's parsed `failures[]`* above does not hold on its own — the parse is faithful to the log, but the log contains every attempt.

To read a **specific step's log by name** — including a *succeeded* diagnostic step whose value is its stdout (a CI probe printing a summary block, a setup step's timing), which `azp-build-failures.ps1` never surfaces — use [`.claude/scripts/azp-step-log.ps1`](../scripts/azp-step-log.ps1) rather than hand-running the `curl …/timeline | python`-to-find-the-log-id-then-`curl …/logs/<id>` dance:

```
pwsh -NoProfile -File .claude/scripts/azp-step-log.ps1 -BuildId <n> -StepName '<name-substring>'
```

It fetches the step of every leg, and both the JSON and the file names carry the leg.

Output: JSON `{ buildId, stepName, logsDir, steps: [{ leg, name, state, result, logPath }] }`; `-StepName` is a case-insensitive substring (matches all Task records containing it). A matched-but-pending step reports `logPath: null` (no log until it starts) rather than failing. `Read` / `Grep` the persisted `logPath`.

**Azure log ids are per *build* — never carry one across builds.** `/logs/1202` is a different step in every build, and fetching it against the wrong build returns *another job's* log with no error: same shape, plausible numbers, wrong provider. Resolve the log from that build's own `/timeline` every time — which is what `azp-step-log.ps1 -StepName` and `azp-job-durations.ps1 -WithTestCounts` both do. The symptom to watch for is an internal contradiction: a "test duration" that exceeds or undershoots the step's own wall time. (Surfaced while comparing DB2 timings across builds 22710 and 22726: log id 1202 was the DB2 step in 22726 but a different provider's in 22710, yielding `9871 tests / 4m 04s` for a step whose timeline duration was 7.21 min. The wrong figure was one step away from a public PR comment.)

**Per-job test counts: parse the step log, not the test-runs API.** `_apis/test/runs?buildUri=vstfs:///Build/Build/<id>` returns a single aggregate record with no usable per-job breakdown — don't re-attempt it. Anonymously it does not fail either: it answers with an **HTML sign-in page** that parses as a plausible empty result (`count: 1`, from the string's length; `value` empty), which reads as "this build has no test runs" rather than "you are not authenticated". The runner's own summary block at the end of each test step's log carries `total:` / `skipped:` / `duration:`, and those lines are ANSI-colorized, so strip escape sequences before matching. `azp-job-durations.ps1 -WithTestCounts` does this.

**"Did test X run?" is answered by the same step log, by absence.** Only skipped and failed tests are printed by name; a passing test appears nowhere, so grepping for its name proves nothing on its own. The proof is the summary block showing a full suite — `total: 26975, failed: 0` for build 23338's ClickHouse leg — plus X missing from the `skipped` / `failed` lines, plus the leg's main step filtering on nothing but `TestCategory != SkipCI` (`test-matrix.yml` gives a leg providers, never fixtures). **A baselines commit is not evidence here in either direction**: a leg commits only what differs from its clone's base, so a test that ran and reproduced the base content leaves no trace — see [`baselines-repo-layout.md`](baselines-repo-layout.md). (Surfaced on #5725, where four ClickHouse baselines looked stale-or-never-run and only the step log separated the two.)

### The GitHub half — its failures are invisible to every PR-scoped query

**A linq2db PR is tested by two CI systems, and `gh pr checks` only proves one of them.** Most provider legs moved to GitHub Actions' `tests` workflow, which on a PR is started by the `/azp run` comment above via `tests-comment.yml`. Because that dispatcher runs on `issue_comment`, **its run is attributed to the default branch's commit, not the PR head** — the workflow says so in its own header. Every PR-scoped lookup therefore misses it:

```
gh run list --branch <pr-branch>                     # only the `build` workflow
gh api "repos/linq2db/linq2db/actions/runs?head_sha=<pr-head-sha>"   # only the `build` workflow
gh pr view <n> --json statusCheckRollup              # `build` jobs green, Azure legs listed
```

All three can come back clean while hundreds of GitHub test cases are failing. Find the run by workflow instead, and match on title and time:

```
gh api "repos/linq2db/linq2db/actions/workflows/tests-comment.yml/runs?per_page=10" \
  --jq '.workflow_runs[]|[.id,.status,.conclusion,.created_at,.display_title]|@tsv'
```

then `gh run view <id> --repo linq2db/linq2db --json jobs` for the per-leg verdicts. (Surfaced on #5882: the PR's rollup showed six green `build` jobs and eight red Azure legs, and was reported as "GitHub is green" — sixteen GitHub legs with 361 failing cases were sitting in a comment-triggered run that no PR-scoped query returned.)

**A PR that changes `tests.yml`, the test matrix, the target frameworks or the SDK pin needs `azp-run.ps1 -Pr <n> -BranchMatrix`.** The comment run uses master's copy of the workflow, so it doesn't fit such a branch. The switch also starts `tests.yml` from the PR's branch. When the PR changes `tests.yml` itself, it gives that run the PR's baselines branch and cancels the comment run, so `tests [all]` stays red or missing until the merge: judge the GitHub half by the dispatched run. (#6755: two rounds did this by hand.)

The release PR's matrix is in `tests-release.yml` instead, one run per push to that PR, titled like the PR. [`gh-leg-history.ps1`](../scripts/gh-leg-history.ps1) lists a leg across both workflows.

Every PR comment — Azure Pipelines' own status reply included — starts a `tests (comment)` run titled `tests #<n>` (#6485); non-`/azp` ones end `skipped`. To find the run a trigger started, take the first `tests #<n>` run created at or after the comment's `created_at`, not the newest.

**A `tests (comment)` run that waited in the queue tests the PR head at the time its jobs start, not the head at the trigger.** Before starting `test-all` after a push, list the `tests #<n>` runs, queued and finished, and check which commit the latest one tested. (#6033: a run triggered for the old head had tested the new one, and a duplicate `test-all` was started.)

**A run lost to a GitHub Actions outage stays `queued` with zero jobs, and the push may have no `build` run at all.** Check `actions/runs/<id>/jobs` (empty hours after creation) and `actions/runs?head_sha=<head>` (empty). Don't wait for it: sync if behind and trigger again. (#6282: run 47900332525 was still queued with no jobs five hours later; another run 12 minutes before it ended in `startup_failure`.)

**Per-test failures come out of a different place on each system.** A GitHub leg's last step runs `Build/CI/report-trx.ps1`, which prints a `#### Failed (N)` block and one line per failure carrying the test, its provider and the message — the reliable extraction point, and one `Grep` away **on the leg's log file** (`gh-run-logs.ps1`'s `jobs[].path`). A `Grep` with the `logsDir` folder as `path` finds nothing, because `.build/` is gitignored ([`windows-gotchas.md`](windows-gotchas.md)) (#5959, #6633):

```
- `BulkCopyAutoOnlyRowByRow("SapHana.Odbc")` - [Failed] System.Data.Odbc.OdbcException : …
```

Azure legs publish their TRX to the Azure test tab and print no such block, so there the runner's own `failed <Test>("provider")` lines are what you parse (or `azp-build-failures.ps1`, above). Don't expect one extraction to serve both.

**Fetch GitHub job logs per job, not per run — with [`.claude/scripts/gh-run-logs.ps1`](../scripts/gh-run-logs.ps1).** `gh run view <id> --log-failed` fails with `failed to get run log: stream error … CANCEL` on a run this size, so the working flow enumerates the jobs (`gh api repos/linq2db/linq2db/actions/runs/<id>/jobs --paginate`) and fetches each with `gh api repos/linq2db/linq2db/actions/jobs/<jobId>/logs --allow-escape-sequences`. The escape-sequence flag is the same one the Azure endpoints need (above) — without it `gh` refuses the whole response and the empty output reads like an auth error. The script is that flow in one allowlisted call, and it persists under `.build/.agents/gh-<runid>/` ready for `ci-test-verdicts.ps1 -Dir`:

```
.claude/scripts/gh-run-logs.ps1 -RunId 35018401682
.claude/scripts/ci-test-verdicts.ps1 -Dir .build/.agents/gh-35018401682 -Format table
```

To answer only "what made it red", add `-Verdict failure,host-failure,signature-mismatch,gate-too-wide,gate-collision`. Unfiltered JSON is dominated by `gate-holds` rows: on #5959 it was 1865 rows / 980 KB for six red legs whose only real failure was one test.

It is the GitHub counterpart to `azp-build-failures.ps1` but deliberately **fetch-only** — parsing belongs to `ci-test-verdicts.ps1`, which reads both systems' logs with one grammar. Pass `-Conclusion all` when harvesting what a *holding* gate hides, since that message is quoted only in a green leg's log. A run whose red job is being **re-run** lists that job without a conclusion, so the latest attempt matches nothing; the script falls back to earlier attempts and reports which one it read in `attempt` (`-Attempt <n>` pins one).

**Run `ci-test-verdicts.ps1` over a full `test-all` log set with `run_in_background: true` and a redirect to a file.** Ten GitHub legs are ~180 MB of logs, and the parse outlasts the PowerShell tool's default 120 s timeout (#5983).

On a leg with many `[ActiveIssue]` gates, start triage with `-Verdict failure` — the unfiltered output is dominated by `gate-holds` rows (320 rows / 173 KB on one PostgreSQL leg).

**For "did this leg test anything, and what went wrong", use [`summarize-leg-logs.ps1`](../scripts/summarize-leg-logs.ps1) over the fetched directory** rather than hand-rolling the grep chain. It emits per-suite `{tfm, kind, verdict, total, failed}`, the whole-suite **retry count** (a leg that went green only on attempt 3 looks identical to a first-try pass in the checks list), and a census of provider error codes. Two things it exists to prevent: **a `Grep` that reports zero because it searched nothing** — pointed at the log folder it always does (`.build/` is gitignored), and a log holding NUL bytes can be classified as binary (#5950), so `Grep` one log file at a time and check that a line you know is there matches (#6277: three of three leg logs were readable by file, none by folder); and a raw code count is not a failure count, since the Oracle create script's idempotent `DROP TABLE` cleanup leaves a constant ORA-00942 baseline in every green leg. (#5950: both mistakes were made, and the first reached a PR body.)

**Its `conclusion` output field is the `-Conclusion` *filter* echoed back, not the run's result.** The default filter is `failure`, so a perfectly green run prints `"conclusion": "failure"` beside `"jobsMatched": 0` — which reads as "the run failed and I could not find out why", when it means the opposite: *nothing matched the failure filter, so no job failed.* Take the run's actual verdict from `gh api repos/linq2db/linq2db/actions/runs/<id> --jq .conclusion`, never from this field. (#5950: a green run was briefly reported as red off this line.)

### A job that "hung" with no test failures — read the abandonment marker first

**In `gh pr checks`, an abandoned Azure job reads `skipping` with a long duration, not `fail`.** A
`test-all (<leg>) skipping 55m…` line beside a red `test-all` is agent loss. Confirm it in one inline call before
launching `azp-build-failures.ps1`:
`gh api "https://dev.azure.com/linq2db/linq2db/_apis/build/builds/<id>/timeline?api-version=7.1" --jq '.records[] | select(.type=="Job" and .result!="succeeded") | [.name,.result,(.issues//[]|map(.message)|join(" | "))]|@tsv'`.
(#6299, build 27175)

A failed task whose `reportedFailedTotal` is `0`, on a job that ran far past its usual duration, is usually
**not** a hang in whatever step it stopped on. Check the head of that step's log for:

```
##[section]This job was abandoned. We have detected that logs from the agent may have not finished
uploading. We have included our in-memory record of all log lines uploaded before we lost contact with
the agent:
```

That is **agent loss**, not a task hang: the log you're reading is a partial in-memory record, the step
that appears "stuck" is simply the one in flight when the agent died, and every later task shows
`abandoned`. Diagnose what killed the agent, not the step. On #5614 this presented as 14 Windows jobs all
"hanging" on `Extract test scripts` (a `DownloadPipelineArtifact` task) — the actual cause was a
memory-freeing step killing `WindowsTerminal`, which is what the hosted image runs the pipeline agent
inside, so the kill took the agent's own process tree with it.

**When the PR can't have caused it, retry only the lost jobs, on the same build.** `gh run rerun` covers the
GitHub legs only; on Azure, once the build has completed, retry its stage from the PowerShell tool:

```powershell
# retry.json: { "state": "retry", "forceRetryAllJobs": false }
az devops invoke --area build --resource stages --organization https://dev.azure.com/linq2db `
  --route-parameters project=linq2db buildId=<id> stageRefName=stage1 `
  --http-method PATCH --in-file .build/.agents/retry.json --api-version 7.1
```

It prints nothing on success, so check the timeline: the abandoned jobs go to `pending` with `attempt` 2, and the
succeeded jobs keep their results. `stageRefName` is the `identifier` of the timeline's `Stage` record. Needs an
`az devops login` with Build *Read & execute*, and the same go-ahead as `/azp run`. (#6634: four SQL Server legs of
build 26925 re-run this way, then green.)

Per-task results tell you how far a job got — `/timeline` filtered to the job's children gives each task's
`result` (`succeeded` / `failed` / `abandoned`) and duration, which separates "the first two TFM steps
passed normally, the third sat for 316 minutes" from "the job was slow throughout".

To attribute an agent death to one action in a multi-step script, announce each action *before* performing
it, flush, and pause either side: the last line the agent uploads names the culprit with one-action
resolution, in a single run. Use the cheapest job that exercises the path (see *When to propose a CI run*),
and remember a leg may be gated — the Windows DuckDB leg is `full_run`-only, so a scoped `test-duckdb` run
spawns no Windows job at all until that gate is temporarily lifted.

**Before concluding anything from a `[slow]` line's `|x86` / `|x64` tag, read
[`testing.md`](testing.md) → *The runner's arch tag is the PE machine type — read the CLR header to know the process arch*.** That tag
is the assembly's PE machine type, not the process architecture, and it has now produced a wrong
bitness-based analysis on #5614 twice. The folder in the step's own invocation (`net47\main\x64\…`) names how the
exe was published, not how it runs: the CLR header decides.

### A green leg's log lists only skipped and failed tests

The runner prints a line per **skipped** or **failed** test and nothing at all for a passing one, so a test name's absence from a green job's log is not evidence it did not run — and *"did provider X actually run this test?"* is exactly the question a mis-attributed failure raises. The `Test run summary` block's `total:` is what answers it; cross-check against a leg you know ran the same assembly. (#5708: `PivotsWithACustomAggregate` appeared nowhere in the SQL CE log, which read as "SQL CE is excluded from it". `total: 8716` said otherwise — and SQL CE passing is what refuted the provider flag the Access failure had been attributed to. See [`evidence-discipline.md`](evidence-discipline.md) → *A capability flag that explains a provider failure is a claim too*.)

**No artifact names the passed tests of a GitHub leg either:** `tests.yml` reads the TRX inside the job and doesn't upload it. When a claim depends on one test having passed on a platform, run that test there; `failed: 0` only shows that it didn't fail. (#6822: a review note said to read `StackUseTests` in the green Linux logs, which don't name it.)

### A red leg reporting `failed: 0` — read the exit code, not the summary

The section above covers a task with no failures because the agent died. The sibling case is a task that
ran to completion, printed a **green** summary, and still failed the step:

```
Test run summary: Passed! - …/linq2db.Tests.dll (net10.0|x64)
  total: 27260
  failed: 0
  succeeded: 26788
Test application process didn't exit gracefully, exit code is '139'
##[error]Process completed with exit code 7.
```

Exit **139** is `128 + SIGSEGV` — a native crash during process teardown, *after* every test reported. The
tests genuinely passed; a driver's unmanaged shutdown path took the process with it. The corroborating tell
is in the TRX reporter, which sees a file truncated by the crash:
`report-trx: net10.0-main-x64.trx lists 25626 results but its counters say 27260`.

Do not attribute this to the PR's own changes without a control, and do not go looking for a failing test —
there isn't one. Read it as a provider/runtime teardown defect and check whether other PRs' runs of the same
leg show it. (Surfaced on #5877, where the DB2 + Informix + DuckDB leg failed this way on a PR whose entire
diff was clause deletions and a Roslyn analyzer.)

**Exit 134 is the opposite case: a crash mid-run, and it can be the PR's.** `134` is `128 + SIGABRT`; on .NET it is
usually `Stack overflow.`, and the summary reads `Test host crashed; recovered N test result(s) from the TRX
streaming sidecar`. `ci-test-verdicts.ps1` reports it only as `host-failure` / `crash; exit code 134`, with no test
name, so `Grep` the leg log for `Stack overflow.` and read the frames below it — the bottom frames name the test
(often `StackUseTests.RunLargeOrFilterQuery`, which runs a deep predicate on an 80 KB thread to catch stack regressions) and
the top frames name the recursion that ran out. Don't apply the 139 advice here: on #6185 the overflow was the PR's
own new code (a key-path hash under `BuildQueryCacheCompareInfo`), red on one Linux leg only because the margin
was thin. Measuring it locally: [`bug-investigation.md`](bug-investigation.md) → *Measuring a query build's stack use*.

**Attribute a red leg by comparing runs across *unrelated* PRs, not by reading its log first.** When a test
workflow is new or recently changed, the cheapest question is whether the same legs are red everywhere:
`gh run list --repo linq2db/linq2db --workflow <file>.yml --limit 12 --json databaseId,conclusion,createdAt,displayTitle`
then `gh run view <id> --json jobs --jq '.jobs[] | select(.conclusion=="failure") | .name'` on two or three
of them. Legs failing identically on PRs that share no code are infrastructure, and that verdict costs two
calls where log-reading costs many. (On #5877 four of five red legs matched an unrelated analyzer PR's run
exactly; the fifth was the exit-139 case above, so none was PR-caused. A review subagent spent five calls
on `--log-failed` for one leg and recovered no test names, having skipped this check.)

### A date/time red off by exactly ±60 minutes — check the clock change first

When a date/time assertion fails by an hour, compare the failure's **UTC log timestamp** with the nearest daylight-saving change in the runner's zone. Inside the repeated or skipped local hour, the failure is calendar-triggered and unrelated to the PR. Re-run the failed jobs once the hour has passed, and the gate goes green. But don't stop at "test artifact": find where the offset is computed. A reader that rebuilds a `DateTimeOffset` from wall-clock parts plus a zone lookup gets the repeated hour wrong in product code too. (#6140: 48 `DateTimeOffsetNow` failures on Oracle 18–23 at `00:00–00:32Z` on 2026-10-25 traced to `OracleProviderAdapter.cs:529-532`, filed as [#6147](https://github.com/linq2db/linq2db/issues/6147). Writing tests that avoid a transition: [`testing.md`](testing.md) → *A date range that straddles a daylight-saving transition*.)

### Did a change make CI faster or slower?

To evaluate a performance claim — a PR asserting a speedup, or a suspicion that something regressed — compare the same job/task across recent builds with [`.claude/scripts/azp-job-durations.ps1`](../scripts/azp-job-durations.ps1) rather than hand-rolling `/definitions` → `/builds` → `/timeline` → `/logs`. Add `-WithTestCounts` whenever the claim is about *speed*, because duration alone can't be read without the count beside it:

```
pwsh -NoProfile -File .claude/scripts/azp-job-durations.ps1 -Definition test-all -JobFilter 'Tests (.NET 10): DB2 LUW' -WithTestCounts
```

Reading the result:

- **Pair builds with matching test counts.** The suite's size drifts between runs, so a duration delta across different counts proves nothing. Filter to a `JobFilter` that resolves to the narrow **Task** record, not the enclosing Job — the Job includes agent acquisition and container setup.
- **Establish the pre-change band before judging a single post-change run.** Variance on this matrix runs ±0.5 min on a 7-minute step; one faster run is not a speedup.
- **`test-all` runs only on `/azp run test-all`**, so the series is sparse and interleaved across different PRs' merge commits — check `branch` / `sha` before treating two builds as comparable.
- Dropping `-WithTestCounts` and widening `-JobFilter` to `Tests:` answers "which legs are actually slow?" — worth doing before accepting any claim about a provider's relative cost. (On #5754 that ranked the DB2 leg 35th of 54 jobs, against a PR body calling it "by far the slowest provider".)

#### When the claim is about *ordering*, not duration — `-Offsets`

A CI-shape PR mostly claims things a duration column cannot express: *"the long legs were starting last and finishing alone"*, *"job A finishes before job B, so its dependents are not delayed"*, *"leg X started N minutes in and became the tail on its own"*. Those are **start offsets within one build**. Pass `-BuildId <n>[,<n>]` with `-Offsets` and a broad `-JobFilter`:

```
pwsh -NoProfile -File .claude/scripts/azp-job-durations.ps1 -BuildId 23050 -Offsets
pwsh -NoProfile -File .claude/scripts/azp-job-durations.ps1 -BuildId 23024,23068 -JobFilter x86 -Offsets
```

Each record gains `startOffset` / `endOffset` in minutes, and `builds[]` reports the build's `origin`, `span` and `partialRerun`. Two traps the mode exists to encode, both of which otherwise yield confident nonsense:

- **The origin is `min(job startTime)`, never the build's own `startTime`.** A build that was partially re-run carries a `startTime` *later* than its surviving job records, so build-relative offsets come out **negative**. Build 23063 measured a 305.9-minute span and a `Build` job finishing 218 minutes "before" the build began, against a real 148.4-minute end to end — `partialRerun: true` is the tell, and a flagged build's span is not comparable with an unflagged one's.
- **A job's `displayName` can be renamed mid-branch**, and an exact-name filter then reports the job as *absent* from the earlier builds rather than renamed. Filter on the stable fragment (`x86`, not `Build (win-x86)`). On #5819 the job was `Build (win-x86 test artifacts)` until a later commit shortened it, and an exact filter made two builds look like they predated the job entirely — which would have turned a correct comment in the PR into a bogus finding.

`azp-build-failures.ps1` cannot substitute here: it is failures-only and has nothing to say about a green build, which is the normal state of a build whose *timing* you are checking.

## Is a CI failure PR-introduced or pre-existing?

**When a red test leads to an open issue, search `.claude/docs` for that issue number before choosing a fix.** The docs may already give the remedy for tests that hit it. (#6110: the cause, #6593, was found at once, but its remedy in `testing.md`, rounding the value that was read, only after another fix had been written, reviewed and verified.)

**A cross-PR failure's first hit is often the culprit's own pre-merge run.** When sweeping red builds for a test's onset (`azp-flake-history.ps1`, `gh-flake-history.ps1`), check which PR the first red build tested before correlating with master merge dates. (#6582: the first `TestExpressionVisitorHops(10)` red, build 26208, was #6444's own `test-all`; merge-date correlation pointed at #6463.)

**Check the PR's own earlier `test-all` runs first.** When the PR has been CI'd before, a previous green run on the same branch is the strongest and cheapest baseline available — same base, same matrix, so any new failure belongs to the commits added since, with none of the like-for-like reasoning the cross-PR comparison below needs. The `check-runs` recipe further down resolves only the *latest* build, so list the definition's history and filter by branch instead:

```
gh api "https://dev.azure.com/linq2db/linq2db/_apis/build/builds?definitions=4&\$top=25&api-version=7.1" --jq '.value[] | select(.sourceBranch == "refs/pull/<n>/merge") | "\(.id) \(.result) \(.finishTime)"'
```

`definitions=4` is `test-all` (`3` = `default`, `5` = `build`; `/_apis/build/definitions` lists them all). Map each build back to a commit through its `sourceVersion` — that is the PR *merge* commit, not a branch SHA, so line the builds up against `gh pr view <n> --json commits` timestamps rather than expecting the head SHA to appear. (On #5780 this took one call: build 22771 green at the pre-retention head, 22792 red after the three commits that followed.)

**A branch with no PR can still run test-all** with the `azure-devops` CLI extension, given an `az devops login` PAT with *Build: Read & execute*: `az pipelines run --id 4 --branch refs/heads/<branch>` (org `https://dev.azure.com/linq2db`, project `linq2db`). Queuing spends shared CI capacity, so it needs the user's go-ahead like `/azp run`. `_apis/build/generalSettings` answering "requires user authentication" is outside a build PAT's scope, not a failed login — probe with the real action. (Builds 26123, 26730.)

**Azure builds can age out of retention within two weeks** (#6033: build 25618 was purged 12 days after it was queued). On an older PR every listing above comes back empty, which reads as "never ran". Probe one known id first — `builds/<id>` answering 404 `BuildNotFoundException` means purged. After a purge the per-leg commits on `baselines/pr_<n>` (`[<Platform> / <Leg>] baselines`) are the only evidence a leg ran, and they say it ran, not that it passed. (#5913: five listing queries returned nothing before the purge was recognised.)

To attribute a PR's failing jobs without a local build, compare the **master** Azure build whose `sourceVersion` equals the PR's merge-base. Get the merge-base with `git merge-base origin/master origin/<branch>`, list recent master builds (`…/_apis/build/builds?branchName=refs/heads/master&$top=8`), find the build whose `sourceVersion` matches, and run `azp-build-failures.ps1` on it. If master-at-merge-base is test-green, every failure on the PR is PR-introduced. This is the CI-side analogue of the local-worktree merge-base comparison in [`bug-investigation.md`](bug-investigation.md) → *Behavior-preserving refactor* — cheaper (no checkout/build, just two parsed build results), and it settled that all of PR #5485's Firebird failures were the PR's own (master build 21987 at the merge-base was clean).

**Caveat — confirm the comparison build actually ran the test matrix, and compare like-for-like.** Master-*push* builds run the `build`+publish pipeline only, **not** the provider test matrix (`azp-build-failures.ps1` reports `failedTaskCount: 0`, `tasks: []`, red only on the `Publish to Azure Artifacts feed` 402 step). Such a build carries **no** test signal — you cannot read master's test health from it, and a red master push build is usually just the 402, not broken tests. `test-all` runs only when triggered by `/azp run test-all` (a PR comment). So: to attribute a PR's `test-all` failure, compare against **another PR's `test-all` run whose merge commit shares the same master base** (check the `refs/pull/<n>/merge` parent SHA — `git log --format=%p -1 <mergeSha>`), not against a master push build and **never** against a PR that only ran `build` (its `gh pr checks` shows no `Tests:` legs — a build-only run says nothing about tests). Comparing a `test-all` failure to a build-only run is invalid. (Corrected after a session mis-attributed #5704's all-provider cache failures to a master commit by diffing against #5708, which had run build-only; the real cause was in #5704 itself.)

Resolve `<n>` (the Azure DevOps build ID) from the PR's check-runs:

```
gh api repos/linq2db/linq2db/commits/<headSha>/check-runs --jq '.check_runs[] | select(.name == "test-all") | .details_url'
```

The `details_url` ends in `buildId=<n>`.

**These `gh api … --jq` recipes are the build-metadata interface — don't hand-roll `Invoke-RestMethod` against the Azure builds API.** The `azp-*.ps1` scripts each answer a narrower question (`azp-build-failures` = per-test failures, `azp-job-durations` = timing/ordering, `azp-step-log` = one step's log, `azp-run` = trigger), so "which commit did build N build?", "what has this branch run lately?" and "is this definition red across other PRs too?" have no script — but they *are* covered here, by the two recipes above plus `/_apis/build/builds/<id>`'s `sourceVersion` + `triggerInfo`. (Surfaced on #5828: three hand-rolled `Invoke-RestMethod` calls re-derived exactly these, because the recipes live under a heading about failure *attribution* and don't read as the general build-query entry point.)

**Auto-cancelled PR builds are soft-deleted, so a plain listing misses them — pass `deletedFilter=includeDeleted`.** An auto-cancelled build reports `deleted: true`, and `/_apis/build/builds` hides it by default, even with `resultFilter=canceled`. On 2026-11-09 that filter returned one build across all definitions, while `includeDeleted` showed 35 cancelled `test-all` runs since 2026-10-20.

```
gh api "https://dev.azure.com/linq2db/linq2db/_apis/build/builds?deletedFilter=includeDeleted&branchName=refs/pull/<n>/merge&queryOrder=queueTimeDescending&api-version=7.1" --jq '.value[] | [.id, .definition.name, .status, (.result // "-"), .queueTime, .finishTime] | @tsv'
```

**Pipeline trigger settings are readable anonymously, through the definitions endpoint.** `settingsSourceType: 2` on the `pullRequest` trigger means the YAML is in charge, which every pipeline here reports and which #6288's `autoCancel` confirmed by taking effect. `isCommentRequiredForInternalRepoPRs` and `isCommentRequiredForForkedPullRequests` say whether a pipeline runs only from an `/azp` comment: `true` on every `test-*`, `false` on `build` and `default`. Don't read `isCommentRequiredForPullRequest` for this, because `test-cli` reports `false` there despite needing a comment.

```
gh api "https://dev.azure.com/linq2db/linq2db/_apis/build/definitions?includeAllProperties=true&api-version=7.1" --jq '.value[] | {id, name, triggers: [.triggers[]? | select(.triggerType == "pullRequest")]}'
```

### The GitHub legs — the leg's history across PRs, via `gh-leg-history.ps1`

Everything above is Azure. A red GitHub leg (`tests (comment)`) is checked against the same leg on other PRs' runs. Those runs are attributed to master's commit (see *The GitHub half* above), so nothing in the run object names the PR. [`.claude/scripts/gh-leg-history.ps1`](../scripts/gh-leg-history.ps1) `-Leg <substring>` lists the leg's conclusion for each run and attempt, plus the PR each run tested, which it reads from the small `authorize` job log. Then fetch the other PR's failed leg with `gh-run-logs.ps1 -JobFilter <leg>` and compare the **first** failing test and its message: once triggered, a test-infra flake makes the same test fail first every time, at roughly the same point in the log. Two traps:

- **A run's attempt 1 can be an `authorize` failure with `tests` skipped**, so the real results are in attempt 2. `gh-run-logs.ps1` falls back across attempts; a hand-rolled `runs/<id>/jobs` call returns only the latest attempt unless you pass `filter=all`.
- **The PR's own earlier green run on the leg is the cheaper baseline**, as on Azure. A red run on an unrelated PR with the same first failure means the failure was already there before this PR. (#5978: `i_PostgreSQL1` lost the remote mapping schema on PostgreSQL 9.x `.LinqService`; #5943 had the same first failure a day earlier. It was test-infra, fixed in #5992.)

### A failing SQL test — compare its logged SQL with master's baseline first

Compare the SQL in the leg's log with the same test's file on `master` of `linq2db.baselines` (`git show "origin/master:<provider>/<path>/<test>(<args>).sql"`). A difference points to the PR and shows what changed, without a local run. (#6033: five YDB `Round` cases failed; the comparison showed the missing outer `CAST` before any probe ran.)

### A failing test the PR added — master can't run it, so remove the fix instead

No master run has the test, so neither baseline above exists. Read the fix's predicate first: a guard conditioned on a provider flag is inert wherever the flag is off, so those providers' failures are pre-existing by construction. Confirm on one of them by removing the PR's `Source/` diff in the PR's own worktree and running the test there: the build is incremental and the test is already present, where a master worktree has neither. Restore with `git restore` before committing. (#6229: the nested APPLY test failed on ClickHouse, YDB, Informix, Oracle 11 and SAP HANA. The guard requires `IsApplyJoinSupported`, so only HANA could be affected; with the guard removed, Oracle 11 threw the same error and HANA failed with a syntax error, so the gates hid no regression.)

### A baselines diff the PR cannot produce — re-run that leg before investigating

A PR whose diff cannot change SQL text (test infrastructure, build, docs) can still get a baselines PR with changed `.sql` files. Check first that the tested commit contains the master change behind the expected form, then re-run the leg that pushed those files (`gh run rerun <run> --failed`, or the whole leg). If the next push restores them, the PR did not cause the drift: that run produced unstable SQL text. Note it on the PR's queue entry; the instability itself is a defect per [`bug-investigation.md`](bug-investigation.md) → *Non-deterministic baselines*, not something to ignore. (#6633: 13 DuckDB date-diff files dropped the parentheses #5913 had added, though the merge ref contained #5913; the re-run of `Lin w_DB2InformixDuckDB` restored them and the baselines PR went to 0 files.)

**The tested commit lacks that master change: the files only revert master's baselines.** This happens when a leg is re-run after another PR and its baselines were merged: `gh run rerun` tests the old merge commit against the new baselines. Don't merge the baselines PR, even when `merge-gate.ps1` recommends it. After the source PR merges, run `close-stale-baselines.ps1 -Pr <n>` with a `-Comment` giving the cause; it also deletes the branch. (#6669: the re-run of `Lin b_ClickHouse` removed 210 lines that #6640 had added to three files the same day.) A first run does it too, when another PR and its baselines merge between the trigger and the run. To confirm it, diff the affected files at the branch tip against baselines master just before that PR's baselines commit (`git diff --stat <commit>^ <tip> -- '<files>'`): only files of legs that wrote nothing may differ. If the source PR is still open, a sync and a new `test-all` also clear it. (#6430: 64 `Simple14` files undid #6708, merged 22 seconds after the trigger.)

## A leg that went red with no matching code change — check the container image

A third cause, beside PR-introduced and pre-existing: **the environment moved.** The provider
containers are created by setup scripts that pull *floating* tags — `Build/Azure/scripts/*.sh` and
their `Data/Setup Scripts/*.cmd` counterparts — and CI pulls fresh on every run, so a registry tag
republish swaps the server out mid-round with nothing in the diff to account for it. The shape to
recognise: a capability-probing test flips between two rounds whose only new commits cannot explain
it, and every code-side theory you write turns out to be wrong.

**Compare the image digests the two rounds pulled, before theorising.** Each setup script's output
carries `Digest: sha256:…` immediately followed by `Status: Downloaded newer image for <img>:<tag>`,
so both values are already in the job logs `gh-run-logs.ps1` fetched — no extra call:

```
Grep  pattern: "Digest: sha256|Status: Downloaded"  path: <logsDir>/<job>.log
```

Different digests across a green and a red round means the code is not the variable. On #5882 this
settled in one pass what two code-side write-ups had got wrong: `mariadb:latest` moved from
`ab1c3dd3…` to `349b4262…` at 2026-09-16 08:36 UTC, four hours before the failing round, and
`ConcurrencyRefreshTests.OutputSupportSurface` went red because MariaDB **13.0** adds
`UPDATE … RETURNING` where 12.x rejects it — a real flag divergence the guard test was right to
report, surfaced by an image bump rather than by a commit.

**Turning a digest into a version: compare per-platform manifests, not tag digests.** Docker Hub
publishes a distinct digest for `latest` and for the version tag it currently points at, even when
the images are byte-identical, so comparing the digests the way `docker pull` prints them gives a
false negative. Resolve through the anonymous registry API and compare the **amd64** entry:

```powershell
$tok = (Invoke-RestMethod "https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/mariadb:pull").token
$h   = @{ Authorization = "Bearer $tok"; Accept = "application/vnd.oci.image.index.v1+json,application/vnd.docker.distribution.manifest.list.v2+json" }
$m   = Invoke-RestMethod -Headers $h "https://registry-1.docker.io/v2/library/mariadb/manifests/13.0.2"
($m.manifests | Where-Object { $_.platform.architecture -eq 'amd64' -and -not $_.platform.'os.version' }).digest
```

An *official* image lives under `library/<name>` in both the token scope and the manifest path; a
vendor image (`saplabs/hanaexpress`, `ydbplatform/local-ydb`, `icr.io/...`) uses its own namespace,
and a non-Docker-Hub registry needs that registry's token endpoint instead. Hub's tag list
(`https://hub.docker.com/v2/repositories/<ns>/<name>/tags/?page_size=100&ordering=last_updated`)
maps digests back to tag names and carries `last_updated`, which is how you date the republish.

**A pin goes in all three files.** The Azure script and the `Data/Setup Scripts/` `.cmd` and `.sh`
(since #6601) are separate copies of the same `docker run`; editing one leaves local runs on a
different server from CI. Pin the *major* rather than a patch version so security rebuilds still land, and comment the pin
with the issue that lets it be lifted — otherwise the stopgap silently becomes the policy.

**A new image can also drop the tools the setup script runs inside the container.** The leg then ends with
"not started or takes too long to start", although the server is up. Read the log from the top, right after
`docker run`: the first error is the cause, and the timeout only follows from it. (2026-12-19:
`clickhouse-server:latest` came without a shell or `sed`. The script's `docker exec clickhouse sed` failed with
`exec: "sed": executable file not found in $PATH`, and the ready line had moved to stderr, which
`docker logs … | grep` doesn't see. Only the second was noticed at first, and fixing it alone would have started the
server without its settings.) Such a leg fails on every PR: run `gh-leg-history.ps1 -Leg <leg>` before re-running it.

**Before fixing a broken CI or setup script, look for a fix on a branch that has no PR.** Run `git fetch origin`, then
`git log --all --since=<when it broke> -- <file>`; a PR search doesn't show such a branch. (2026-12-20: igor-tkachev's
complete fix for the ClickHouse script was on a `backup/` branch, found only after a smaller, insufficient fix had been
proposed. It became the first commit of #6716, with its author kept.)

**`toomanyrequests: You have reached your unauthenticated pull rate limit` is Docker Hub throttling the
runner, not the image.** The container never starts, so the leg runs no tests: its log is a few dozen KB
and reads `No such container: <name>` after the pull. Re-run once the run has completed:
`gh run rerun <run-id> --failed --repo linq2db/linq2db`. (#6008: two GitHub legs, SQL Server and
PostgreSQL, in one round.) On Azure the test legs log in first: a `Docker@2` `login` step against the
**`dockerhub` service connection**, before the global setup script in both `test-workflow-*.yml` (once
used for the then-private SAP HANA images, dropped in #4709, restored in #6011). It is
`continueOnError`, so a broken or expired connection degrades to anonymous pulls silently — when the
throttle hits Azure, read that step's log before re-running. Before adding CI credentials of any kind,
`git log --all -S "<task or secret name>" -- Build/ .github/`: the connection or secret often already
exists from a removed use.

## A build failure with no code cause — check restore before the diff

A red `build` leg is not always about the code. The repo sets `TreatWarningsAsErrors`, and NuGet restore warnings are warnings, so an infrastructure hiccup during restore becomes a hard build break that names your project files and looks like a compile failure.

The recurring shape is **`NU1900`**, reported once per project:

```
Source\LinqToDB\LinqToDB.csproj(0,0): Error NU1900: Warning As Error: Error occurred while getting
package vulnerability data: Unable to load the service index for source <feed url>.
```

Two things make this hard to read correctly:

- **A source that nothing restores from is still consulted.** NuGet's vulnerability audit enumerates **every** source in `nuget.config`, independent of `packageSourceMapping`. So a feed with no mapped package pattern — one that cannot supply anything — still fails the build when it is unreachable. Grep the mapping before assuming a listed source is load-bearing.
- **It is repo-wide, not yours.** Every project fails identically and every open PR fails together. Before touching the branch, check whether sibling PRs' `build` legs went red in the same window (`…/builds?definitions=5&$top=25`, per the recipes above) and whether the same PR passed earlier that day with no code change in between.

The feed being reachable from your machine does not clear it — the agents are on different egress. (Surfaced 2026-08-31: `pomelo-nightly` had its `packageSourceMapping` entry commented out while the source stayed configured; when it stopped answering the agents, #5737, #5828 and #5834 all went red within the hour while the feed answered 200 locally. Fixed by commenting the source out alongside its mapping — [#5835](https://github.com/linq2db/linq2db/pull/5835).)
