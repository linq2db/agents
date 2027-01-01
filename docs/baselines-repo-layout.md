## linq2db.baselines repository layout

External repository: <https://github.com/linq2db/linq2db.baselines>. Expected local path (relative to this repo's working directory): `../linq2db.baselines`.

### Two kinds of baselines

**SQL baselines** — one folder per test-provider configuration at the repo root (baselines `master`, 2026-12-19; the EF suffixes change with the supported EF Core versions):

```
Access.{Ace,Jet}.{Odbc,OleDb}/          Access.LibRed.{Accdb,Mdb}/
ClickHouse.{Driver,MySql,Octonica}/
DB2/                  Informix.DB2/           DuckDB/             YDB/
Firebird.2.5/         Firebird.3/             Firebird.4/         Firebird.5/
MariaDB.11[.EF10|.EF11]/
MySql.{5.7,8.0}/      MySqlConnector.{5.7,8.0}[.EF10|.EF11]/
Northwind.SQLite/     Northwind.SQLite.MS/
Oracle.{11,12,18,19,21,23}.Managed/
PostgreSQL.{9.2,9.3,9.5,10,11,12}/      PostgreSQL.{13,14,15,16,17,18,19}[.EF10|.EF11]/
SQLite.Classic[.MPM|.MPU]/  SQLite.MS[.EF10|.EF11|.EF31]/
SapHana.{Native,Odbc}/      SqlCe/
SqlServer.{2005,2008,2012,2014}[.MS]/
SqlServer.{2016,2017,2019,2022,2025,CS,Contained}[.MS[.EF10|.EF11|.EF31]]/
SqlServer.Northwind[.MS]/
Sybase.Managed/
```

Inside each provider folder, the subpath mirrors the test namespace split by `.`, then a folder per test class, then files named:

```
<full.namespace.path>.<ClassName>.<MethodName>(<Provider>[,<param1>[,<param2>...]]).sql
```

Example: `SqlServer.2022.MS/Tests/Data/DataConnectionTests/Tests.Data.DataConnectionTests.TestDisposeFlagCloning962Test1(SqlServer.2022.MS,False).sql`.

First line of every SQL baseline is the comment: `-- <Provider> <ConfigurationName>`. The SQL follows.

A special `a_CreateData/a_CreateData.CreateDatabase(<Provider>).sql` per provider seeds DB state.

**Metrics baselines** — a local run writes one `<OS>.Metrics.txt` (`Unix`, `Win32NT`) into a folder named after the test configuration (`BaselinesWriter.WriteMetrics`). Baselines `master` holds none (2026-12-19). These are plain-text performance-metric captures. Review them as their own group — the cross-provider SQL-distinctions logic does not apply.

**Never run a repo-wide `git status` or `git diff` in the baselines clone.** One `.sql` per test per provider makes the unscoped output tens of megabytes, which has to be persisted to a tool-result file before it can be read at all. Scope it — `git -C ../linq2db.baselines status --short --untracked-files=no -- "*<TestClass>*"` — and when the question is only "did this run write baselines", check one expected file's mtime instead. (2026-08-26: 31.8 MB from an unscoped `status --short`.)

### Branch naming

PR baselines live on `baselines/pr_<pr_number>`. Absence of the branch means the PR produced no baseline changes.

**Confirm that absence with `ls-remote`, not with a `fetch` that reports a deletion.** A short-refspec fetch of one of these branches can print a *spurious* `[deleted]` line even though the branch is alive on the remote:

```
$ git -C ../linq2db.baselines fetch origin baselines/pr_5678:refs/remotes/origin/baselines/pr_5678 --force
 - [deleted]         (none)     -> origin/baselines/pr_5678          # ← wrong
$ git -C ../linq2db.baselines ls-remote origin refs/heads/baselines/pr_5678
8fa8049893b1289d6198d860046d2c57cba6a7ae  refs/heads/baselines/pr_5678   # ← branch exists
$ git -C ../linq2db.baselines fetch origin refs/heads/baselines/pr_5678:refs/remotes/origin/baselines/pr_5678 --force
 * [new branch]      baselines/pr_5678 -> origin/baselines/pr_5678    # ← full ref form works
```

Use the **fully-qualified source ref** (`refs/heads/baselines/pr_<n>:refs/remotes/...`) for these fetches, and treat a `[deleted]` report as unproven until `ls-remote` agrees. This matters because the review flow reads a missing branch as "no baseline changes" and skips the whole baselines pass — so a spurious deletion silently routes a review past real baselines. (Surfaced on PR #5678, where the short-refspec fetch reported the branch deleted while it in fact carried 83 added baselines.)

**Never use `FETCH_HEAD` as a diff endpoint — always the tracking ref.** A destination-less `git fetch origin baselines/pr_<n>` updates only `FETCH_HEAD`, so `origin/master...FETCH_HEAD` looks like a working range and is the shape you reach for right after fetching. But `FETCH_HEAD` is rewritten by the **next** fetch of any ref in that clone — including one issued by a helper script (`baselines-pr-scan.ps1` fetches `master`) or by a concurrent session sharing the clone. The range then silently describes a different comparison, with no error: every command keeps succeeding and returns a coherent-looking answer for the wrong pair of commits. Fetch into the tracking ref and diff against that:

```
$ git -C ../linq2db.baselines fetch origin "+refs/heads/baselines/pr_<n>:refs/remotes/origin/baselines/pr_<n>"
$ git -C ../linq2db.baselines diff --name-status origin/master...origin/baselines/pr_<n>
```

The failure is worse than a stale read because the wrong answer is *self-consistent*: file lists, per-file diffs and `show` all agree with each other. The tell is a path that should exist and doesn't — cross-check the changed test names against the PR's own `nameStatus` before trusting any count. (Surfaced on PR #5727: mid-review `FETCH_HEAD` moved from the baselines branch to baselines `master`, and the same `--name-only` command that had correctly reported the PR's 136 `EagerLoadingTests` files then reported 183 `ConcurrencyRefreshTests` files — unrelated baselines that master had gained. Caught only because a sample path 404'd; on the counts alone it would have produced a confidently wrong Baselines section.) The `worktree.md` → *Never base a worktree on `FETCH_HEAD`* rule is the same hazard on the checkout side.

**A stacked child's baselines PR dies with its parent's baselines branch.** For a PR stacked on another, CI opens `baselines/pr_<child>` against `baselines/pr_<parent>`, not baselines `master`. Deleting the parent's branch (merging or closing the parent's baselines PR) closes the child's tracking PR, and its branch goes with it, so the child then reads as "no baselines" while its delta is simply gone. Nothing rebuilds it but a fresh `test-all` on the child, now cut from baselines `master`; trigger one before a baselines review, and post the review meanwhile with the section marked *not reviewed* rather than waiting. (#6111, 2026-11-06: linq2db.baselines#2273, 451 files, closed when `baselines/pr_5673` was deleted.)

### A baseline file's path carries the provider and nothing else — no TFM, no OS

`<Provider>/Tests/…/<FQN>(<Provider>).sql` is the whole key. One CI job runs the same tests across several
target frameworks (and, historically, several operating systems), and **every one of those legs writes the
same file**, so the committed content is whichever leg finished last. Nothing in the artifact records which
leg won.

Two consequences, and the second is the expensive one:

- Legs can disagree and only one answer survives. A shape produced by a single TFM is indistinguishable in
  the branch from one every TFM produces.
- **When the matrix changes, a baseline can describe SQL no current leg emits.** Trimming a TFM or an OS out
  of a job doesn't rewrite the files that leg wrote; they persist until some surviving leg overwrites them.
  So a delta can show a change that the code no longer produces anywhere — and no amount of local
  reproduction will find it, because the leg that produced it is gone.

The tell is a baselines delta whose shape resists reproduction across every axis you *can* vary. Before
concluding a defect, check whether the matrix moved between the run that wrote the file and now
(`git log --oneline <baseline-commit-date>..origin/master -- Build/`), and re-check the delta after a fresh
run. (Surfaced on #5737: 47 provider baselines showed a duplicated literal column in every `UNION ALL`
branch. It reproduced under no local provider set, concurrency level, configuration, settings node, suite
scope or TFM, and an instrumented CI probe on the PR's own head showed the trace identical to local. The
content came from legs a macOS-drop / TFM-trim commit had removed from the matrix; the next `test-all`
regenerated the delta from 47 net-positive files to zero.)

### A block's `-- <Config> <Dialect>` header names who traced it, not the folder

Each statement block in a baseline starts with `-- <ConfigurationString> <dialect>`, written by the
`DataConnection` that executed it. A test or setup step that builds its own `DataConnection` (a
`CreateDataConnection(DbConnection)`, a `.Data` script run) writes its own header, and that header can name a
different provider than the file's folder. Read it as the evidence for which provider emitted a line. A header
that disagrees with the folder means the line came from a different provider's builder and `SetParameter`, not
the context under test. (#6198: `SQLite.MS/…CreateDatabase(SQLite.MS).sql` line 440 reads
`-- SQLite.Classic SQLite`, so the detector had picked Classic for an MDS connection: #6204.)

### A "modified" cluster your PR can't explain — diff against the *pre-collision* baselines-master state

A branch's baselines are recreated on top of whatever baselines master holds at run time, so any *other* PR whose baselines merged in the interim shifts the comparison point. Your branch then shows that PR's files as "modified" — not because it changed them, but because it faithfully reproduced the values master used to have. The cluster looks alarming and unattributable: large, spread across tests the PR never touches, and untouched by any file in the diff.

Settle it by comparing against the **previous** baselines-master state rather than the current one. Find the interim merge (`git -C ../linq2db.baselines log --format="%h %aI %s" -n 12 origin/master -- '<one file from the cluster>'` names the PR in its subject), take the commit *before* it, and diff your branch against that:

```
git -C ../linq2db.baselines diff --name-status <pre-collision-sha>...origin/baselines/pr_<n> --diff-filter=MD
```

**A test-group set comparison often settles it before you run that diff.** Reduce both sides to test names — `git -C ../linq2db.baselines diff --name-only origin/master...origin/baselines/pr_<n> | sed -E 's|.*/([^/(]+)\(.*|\1|' | sort | uniq -c`, and the same over `git show --name-only --format="" <interim-sha>`. When every group in your delta also appears in the interim PR's, attribution is settled by set inclusion alone, with no second diff and no reasoning about drift. It is also the form that survives being wrong about *which* commit moved master: you are matching what changed, not asserting when. (On #5877 the delta's six groups — `CheckField6`, `LeftJoin5`, `EagerConcatWithSetsDifferentNullability`, `TestConditionalInProjection`, `FilteredLeftJoinFallbackChainSurvivesSetOperation`, `LengthFromNonTranslatable` — were all present in #5725's baselines commit, which had merged twelve hours earlier. A review subagent working the same delta by a different route concluded baselines master *had not moved*, and was wrong.)

Files that vanish from that list are byte-identical to the pre-collision state — i.e. your branch reproduced the historical values and the delta belongs to the other PR. A cluster that *survives* is genuinely yours. Cross-check by confirming the interim PR is among the commits your branch lacks (`git log --oneline origin/pr/<n>..origin/master`), and read its subject: a CI-fixes PR often names the clusters outright.

Two consequences worth reporting. The finding is "not attributable to this PR" with a measurement behind it rather than a plausible story — and the baselines PR itself then carries N files that are *reverts* of the other PR's values, which matters to whoever merges it. Do **not** phrase either as an instruction to sync with master (see [`review-conventions.md`](review-conventions.md) → *Notes vs findings*).

(Surfaced on #5844: 387 modified files across `CharTest2/11/12`, `LeftJoin5`, `CheckField6`, three `MergeTests` and more. All but one were byte-identical to `ae40ecc3b84`, the state before #5864's baselines merged 17 minutes after the branch's own master merge — and #5864's subject named two of the clusters: *"merge-source order, CharTest isolation"*. `LeftJoin5` and `CheckField6` returned literally empty diffs.)

### The other direction — a merged linq2db PR whose baselines PR never merged

When a linq2db PR merges but its `baselines/pr_<n>` PR stays open, master's code and baselines master disagree: every later PR whose run covers the affected tests re-records the new output and shows it as its own drift. The cluster is the inverse of the one above — the files carry values master *should* have, not ones it used to have. Find open baselines PRs whose linq2db PR is merged ([`review-queue-conflicts.ps1`](../scripts/review-queue-conflicts.ps1) `-AllBaselines` reports them as `staleSources`) and diff one cluster file against that branch; a match attributes it. The fix is merging that baselines PR (*Merging a baselines PR* below), not a change to the PR under review. Tests added by PRs merged after the stale run keep the old values on master, so a residue drifts on the next run that covers them.

To preview what a branch will show after baselines master moves, simulate the merge: `git merge-tree --write-tree origin/master origin/baselines/pr_<n>`, then diff `origin/master` against the printed tree. A two-dot `git diff origin/master origin/baselines/pr_<n>` reports master's new content as reverse drift on files the branch never touched.

(#6110, 2026-11-06: ~1.4k YDB files lost the `$` in `DECLARE $p` — #5763 bumped Ydb.Sdk to 0.38.0, which stopped prefixing `DbParameter.ParameterName`, and its baselines PR #2266 stayed open.)

### Merging a baselines PR

`linq2db.baselines` **disallows merge commits** — `gh pr merge --merge` fails with *"Merge commits are not allowed on this repository. (mergePullRequest)"*. Use `gh pr merge <n> --squash` (mark the CI-created draft ready first with `gh pr ready <n>`; `--admin` bypasses any pending check). This comes up when cleaning up a lingering baselines PR whose source linq2db PR has already merged (the baselines PR doesn't auto-close).

### Commit granularity

Baselines commits on `baselines/pr_<n>` are scoped **per CI run per provider** — one commit per `[Linux / Oracle 19c] baselines` run, etc. They are NOT scoped per linq2db PR commit. The commit subject is the CI job name in square brackets, body empty.

Practical implication: the baselines repo can answer "when did this baseline change against master?" but cannot answer "which linq2db PR commit introduced the change?". A runtime bisect against the linq2db source tree (`git worktree` + `git checkout <sha>` per candidate, run `dotnet test` on the affected fixture, capture emitted SQL) gives exact attribution — but **narrow to a commit range first, because the timestamps usually do it for free and often land on a single commit:**

1. **Which run wrote this file.** `git log --format="%h %ad %s" --date=short <branch> -- "<Provider>/…/<Test>(<Provider>).sql"` lists every baselines commit that touched it. Files are only committed when their content changes, so a run that left the file alone produces no entry — the *absence* of a commit for an earlier run is itself the evidence that the SQL was still master's at that point.
2. **Where the run boundaries are.** The branch log is one commit per job, so a run appears as a dense timestamp cluster. `git log --format="%ad %s" --date=format:"%Y-%m-%d %H:%M" <branch>` filtered to a single recurring job name (`Select-String 'SQL Server 2022'`) prints one line per run and reads as the run history directly.
3. **Intersect with the PR's commits.** `git log --format="%h %ad %s" --date=format:"%Y-%m-%d %H:%M" origin/master..HEAD` in the source worktree. The change is in the commits between the last run that left the file alone and the run that rewrote it.

On #5750 that reduced a 68-provider baseline change to the seven commits of one round; reading which of those touched the predicate the SQL depended on picked out the single commit, and no bisect was run.

**A baseline the PR changed and then changed *back* is never reverted on the run branch.** A leg's commit is a delta against whatever its clone is based on, and since [#5819](https://github.com/linq2db/linq2db/pull/5819) that is baselines **master**, not the run branch (`test-workflow-linux.yml` / `test-workflow-windows.yml` → *Checkout test baselines*). So a file whose regenerated content has returned to master's is an *empty* delta: it enters no commit, and the branch keeps the earlier run's version. Re-running CI cannot clear it — every subsequent run produces the same empty delta — so the baselines PR goes on showing SQL the branch no longer emits, until the release-time reset or a hand-written revert on the branch. (A fix is proposed in [#5878](https://github.com/linq2db/linq2db/pull/5878); until it merges, assume this holds.)

Two consequences when reading a baselines PR. **A stale entry looks exactly like a live one**, so before treating an entry as the PR's current output, date it: `git log --format="%h %ad %s" --date=short <branch> -- "<path>"` against the source commit that should have changed it — a last touch predating that commit means the entry is a leftover. And the counterpart entry for a test the PR *adds* is always live, because a file master does not have can never be an empty delta — which is why the two can disagree about the same behaviour on the same branch. (Surfaced on #5725: `GroupByTests.Max11/Max12` for two ClickHouse providers still showed a `CASE`-folded `MAX` three full-suite legs after the fold was removed, while `AggregationTests.MinMaxOverBooleanExpression` — added by that PR, same construct — was corrected on the first run after the fix.)

**Date a leg's write by the author date (`%ad` / `%aI`), never the committer date (`%cd` / `%cI`).** Since #6291 each `test-all` rebases the run branch onto baselines master (`Invoke-BaselinesRebase`), which rewrites the committer date of every earlier commit to the rebase time. A leg that last wrote days ago then shows today's committer date, and its leftover files read as fresh. To clear such leftovers, run `close-stale-baselines.ps1 -Pr <n>` so the next run regenerates the branch ([`pr-and-push.md`](pr-and-push.md) → *After test renames / moves / deletes*). (#6615, 2026-12-17: 100 SQL Server 2005–2016 files still held an alias regression fixed that day; their commits showed `%cI` 2026-12-17 but `%aI` 12-14 / 12-16, before the fix.)

**An earlier run's files outlive the branch in its closed tracking PR.** When CI recreates `baselines/pr_<n>` for a new tracking PR (the old one closed as empty or stale), the earlier run's commits drop off the branch but stay listed on the closed PR: `gh pr list --repo linq2db/linq2db.baselines --state all --json number,state,headRefName,createdAt --jq '.[] | select(.headRefName == "baselines/pr_<n>")'` finds both PRs, `gh api repos/linq2db/linq2db.baselines/pulls/<old>/commits --jq '.[] | [.sha, .commit.author.date, .commit.message] | @tsv'` lists the old run, and `git -C ../linq2db.baselines fetch origin <tip-sha>` makes it diffable. `git diff --stat <tip-sha> origin/baselines/pr_<n> -- "<glob>"` then answers whether a test's baselines are stable across runs. That is the only measurement for a site no single run can judge, such as a `[DataSources(false)]` test with no direct/remote pair. (#6061: the Access and DB2 sites were byte-identical between the 10-16 and 10-28 runs, #2178 → #2233.)

**Diff the branch against both its merge-base and baselines `master`.** `git merge-base origin/master <branch>` then diff the branch against each. Baselines `master` advances as other PRs' baselines merge, so a change that landed there after the branch forked would otherwise be misread as this PR's. Identical output from both diffs proves no such drift is in play; divergent output tells you which files to exclude before attributing anything.

**While Azure `test-all` is still queued, read only the diff against baselines `master`.** The GitHub test legs push to `baselines/pr_<n>` as soon as they finish, and the branch is rebased only when the Azure job "Create Test Baselines Branch" runs, which can be hours later. Until then the merge-base diff and the baselines PR's own file count include what other PRs merged in between. Legs that haven't rerun still hold their old files and differ from `master` too: group the diff by provider and set those aside. Take the counts for a review after that job has run and the remaining legs have finished. (#6738: 7,660 files against the merge-base, 1,426 after the rebase.)

**The decisive form is a blob-identity count, not an eyeball of two diffs.** "Identical output" is a judgement made by reading, which is exactly what fails under pressure on a 166-file cluster — and it produces no number to put in the review. Compare each modified path's blob on both sides instead: every path where `origin/master:<path>` and `<branch>:<path>` hash the same is a file **master already agrees with**, i.e. pure merge-base artifact, and `N of N identical` settles the whole cluster in one command.

```powershell
$mb = git -C ../linq2db.baselines merge-base origin/master origin/baselines/pr_<n>
$paths = git -C ../linq2db.baselines diff --name-only $mb origin/baselines/pr_<n> --diff-filter=M
$same = 0; $diff = @()
foreach ($p in $paths) {
  $a = git -C ../linq2db.baselines rev-parse "origin/master:$p" 2>$null
  $b = git -C ../linq2db.baselines rev-parse "origin/baselines/pr_<n>:$p" 2>$null
  if ($a -and $a -eq $b) { $same++ } else { $diff += $p }
}
"identical: $same   differing: $($diff.Count)"
```

Anything in `$diff` is the real delta and is what the Baselines section should describe. (Surfaced on #5704: the baselines pass headlined 166 modified files as *"deterministic across every provider… argues against ordinary hash-seed noise and toward a genuine, reproducible change… I am not waving this through"*, and offered branch-lag only as an alternative it could not distinguish. All 166 hashed identical to master — the branch was cut before another PR's baselines PR merged — and the count refuted the headline in one command where the prose rule above had already failed to.)

**To see quickly which PR caused one changed baseline, compare its blob across the other PRs' branches.** Branches whose last run was on current master act as controls: when they all hold master's blob and only `pr_<n>` differs, the change is this PR's. When several unrelated branches share the new blob, it came from master.

```powershell
$f = '<Provider>/…/<Test>(<Provider>).sql'
git -C ../linq2db.baselines for-each-ref --format='%(refname:short)' --sort=-committerdate refs/remotes/origin/baselines refs/remotes/origin/master |
  Select-Object -First 15 | ForEach-Object { "$_  $(git -C ../linq2db.baselines rev-parse --verify --quiet "${_}:$f")" }
```

A branch counts only if its run covered that provider after the suspected master commit; an unchanged file leaves no commit, so check the PR's run. (#6647: a test added by #6644 changed on 11 PostgreSQL versions, right after #6615 had changed eager loading on master. Eleven other branches still held master's blob, so it was #6647's own change, and it led to a regression.)

**Baselines `master` can also be *behind* master's own test code — the drift runs both ways.** The rule above guards against master having moved *forward* past the branch. The inverse happens too, and it reads identically in the diff while pointing at the opposite culprit: a baselines PR merged from a source branch that predates a **test** change rewrites master's baselines back to the older SQL. Master's code and master's baselines then disagree, and the next PR whose branch *does* contain the test change produces the correct current output — which diffs against the regressed master as a large "modified" set that looks like its own churn.

The tell is a modified cluster in test groups the PR has no connection to, where the *PR side* looks more correct than the master side. Confirm by dating the master-side baseline rather than the branch: `git -C ../linq2db.baselines log -1 --format="%h %cI %s" origin/master -- "<path>"` names the baselines PR that last wrote it, and `git merge-base --is-ancestor <test-change-sha> <that PR's source branch>` settles whether that PR could have contained the test change. Report it as master-side drift, and note that merging this PR's baselines PR *corrects* it — do not write it up as a finding on the PR under review. (Surfaced on #5831: 53 of 65 changed files were `TestDataTypes` losing `ORDER BY ID` plus the DB2 `BulkCopy*` cleanup shape, because the baselines PRs for #5764 and #5766 were merged from branches predating #5784. #5831 contains #5784, so its run was right and master's baselines were wrong.)

**Two PRs merged in parallel can leave a baseline no PR ever wrote.** When one PR renames or moves a test and another changes what that test emits, each baselines PR sees only its own half — the old name with the new SQL, the new name with the old SQL — and master's baselines record the new name with the old SQL. The cheapest confirmation is to compare with a sibling: list another open baselines PR's files (`gh api "repos/linq2db/linq2db.baselines/pulls/<n>/files?per_page=100" --jq '.[].filename'`). A file-for-file, patch-for-patch match on a PR with unrelated code is master-side drift, settled before any `log` / `merge-base` dating. (#6490: 75 files — `ExpressionMethodMapsAssociationToDto` gaining `FirstName` from #6463's rename crossing #6472's `[NotNull]`-marks-a-column change — matched #6346's baselines PR exactly.)

**`git show` on a baselines commit needs `--format=""`.** The linq2dbot merge commits carry one `* [<job name>] baselines` bullet per provider leg — 40+ lines — so `git show <sha> -- '<path>'` fills the output with the commit message and the diff scrolls off, including under `| head -n`. `git show <sha> --format="" -U2 -- '<path>'` prints the hunks alone. Same for `--stat`.

Second implication: **the branch's tip has no relationship to the PR's tip.** Because commits land only when a CI run completes, the branch reflects whatever source the last *finished* run built — so a push after that run leaves the branch describing SQL the current code no longer emits, with no marker on the branch saying so. Before reading a baselines diff as the PR's output, date it:

```
git -C ../linq2db.baselines log -1 --format="%aI" origin/baselines/pr_<n>     # branch tip (author date: a rebase rewrites %cI)
```

and compare against the PR's HEAD commit date. If HEAD is newer and any intervening commit touches SQL generation, the diff is **superseded** — findings drawn from it can be ones those commits already fixed. Defer the pass until the in-flight run finishes rather than reviewing it. Combined with the append-only property above (files are never pruned across runs, so an early run's captures persist forever), this is why a baselines diff needs two independent staleness checks: *is the branch older than HEAD* (this one) and *were these particular files written by a superseded run* (the per-file `log -1` dating in `/review-pr` step 8 rule 4).

### Expected cross-provider variation (ignore these when flagging "unusual distinctions")

Minor differences that are routine and should not be called out:

- Parameter prefixes: `@p1` (SqlServer, Sybase, Access, SqlCe) vs `:p1` (Oracle, PostgreSQL, Firebird, DB2) vs `?` (ODBC/OleDb Access) vs others.
- Identifier quoting: `"x"` (ANSI) vs `` `x` `` (MySQL/MariaDB) vs `[x]` (SqlServer, Sybase, Access) vs unquoted.
- Paging: `TOP` (SqlServer, Sybase), `LIMIT/OFFSET` (PostgreSQL, MySQL, SQLite), `ROWNUM`/`FETCH FIRST N ROWS` (Oracle), etc.
- String literals: `N'...'` (SqlServer nchar) vs `'...'`.
- Boolean rendering: `1`/`0` vs `true`/`false`.
- Combined batches: `-- Command N` blocks where the batch runs through `DbBatch` (PostgreSQL, `SqlServer.*.MS`), one `;`-joined block elsewhere (`SqlServer.*` on System.Data.SqlClient, SQLite). `SqlServer.CS.MS` is joined too: its sequential-access test interceptor turns `DbBatch` off (`CanRunDbBatch`). (#6299)
