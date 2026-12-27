## PR context preparation

Common preparation done by `/review-pr` and `/verify-review` before spawning subagents. Both skills reference this doc instead of restating the steps.

### Context load (one call)

Everything the skill needs up front — PR metadata, reviews, review comments, issue comments, closing-issues references, the PR head fetched into `origin/pr/<n>`, diff stat / name-status / commits, and the one-level linked-issue scan — is returned by a single invocation of `.claude/scripts/pr-context.ps1`. Use named parameters (single allowlist-friendly command line, no stdin pipe needed):

```
pwsh -NoProfile -File .claude/scripts/pr-context.ps1 -Pr <n> -OutFile .build/.agents/pr<n>-context.json
```

Start it with `run_in_background: true`: on a PR with many review threads and changed files it can take more than 5 minutes. (#6581, 2026-12-27: it ran past a 300-second limit.)

Optional named parameters:

- `-Pr <int>` — required
- `-Owner <name>` / `-Repo <name|owner/repo>` — defaults `linq2db`/`linq2db`
- `-BaseRef <ref>` — default `origin/master`
- `-NoFetch` — switch; skip the bundled `git fetch` (PR head **and** base branch) when both refs are already current
- `-LinkedConcurrency <int>` — default `6`; parallel fan-out cap when fetching linked issues
- `-OutFile <path>` — write the JSON there and print one summary line (`{ ok, outFile, bytes, headSha, reviews, reviewComments, reviewThreads, issueComments, changedFiles, commits }`)

Stdin JSON is still accepted for callers that prefer the heredoc form (`pwsh ... pr-context.ps1 <<'EOF' { "pr": <n> } EOF`); see the script header for the JSON schema.

**Reading the returned JSON.** Pass `-OutFile .build/.agents/pr<n>-context.json` and read fields from that file with the **PowerShell tool** or `Grep`; the script creates the directory and prints only a one-line summary, so the 100–300 KB payload never enters the context. Don't redirect stdout instead: the script writes to `[Console]::Out`, not to the PowerShell pipeline, so from the PowerShell tool `& .claude/scripts/pr-context.ps1 … | Out-File …` writes **0 bytes** and dumps the whole payload into the context (#5987, twice). `diff-reader.ps1` and `baselines-diff.ps1` take the same `-OutFile`. Never `Bash(pwsh -NoProfile -Command "$j = Get-Content … | ConvertFrom-Json; …")` — bash expands `$j` as its own (undefined) variable before pwsh sees the string, so pwsh receives `= Get-Content …` and dies with `The term '=' is not recognized`. This is the general rule in [`agent-rules.md`](agent-rules.md) → *PowerShell Core scripts for complex operations*, restated here because the context load is the place it keeps getting hit.

**For the prior-review picture, project the file — don't hand-roll a projection.** Use `pwsh -NoProfile -File .claude/scripts/pr-context.ps1 -From .build/.agents/pr<n>-context.json -AuditSummary`. It makes no network call and returns:
- every review with the finding IDs in it;
- every thread joined to its first comment (path, line, outdated, author, replies);
- other authors' review bodies as line arrays, identical bot notices merged; `-NewBodiesOnly` leaves out those from before your last submitted review and lists their ids in `omittedReviewBodies`;
- your pending draft, if any;
- the ID floor from your posted text (fold in the branch's `gaps.md` yourself).

That is what `/review-pr` step 2b and `/verify-review` steps 2–3 start from. (#5943: four separate PowerShell projections of the same file.)

Output is a single JSON object — see the script's header comment for the exact schema. The fields the review skills consume:

| Field | Used for |
|---|---|
| `pr` | title, body, milestone, base/head refs, draft flag, URL |
| `currentUser` | ID-continuation floor (which prior reviews are "yours") |
| `reviews`, `reviewComments`, `issueComments` | prior-finding scan, linked-ref scan |
| `reviewThreads` | databaseId → thread.id map for `/verify-review` step 7 **and `/review-pr` step 2b thread dispositions** (see below) |
| `closingIssues`, `linkedRefs`, `linkedIssues` | linked-issue context for the subagent briefing |
| `diffStat`, `nameStatus`, `commits` | change summary bullets |
| `headSha`, `headRef`, `baseRef` | passed to subagents and to `post-pr-review.ps1`; **`headSha` is authoritative** — don't re-derive from `git log` / `git rev-parse` |

**Never trust a single `first:N` GraphQL page, and read a count that lands on a round cap as truncation rather than a total.** `pr-context.ps1` paginates each growable connection (threads, comments, reviews) to `hasNextPage=false` — commit `005d494cf` — and that must not be regressed to a bare `first:N`. The failure is silent and inverts the conclusion: on #5468 a `reviewThreads(first:100)` cap dropped the tail of 123 threads, **all 21 open ones were in the dropped tail**, and the review reported "0 unresolved" and skipped real still-open findings. So when an audit reports a suspiciously round thread/comment count, re-query with pagination before concluding anything is clear. Sibling caps that *are* intentional: `closingIssuesReferences(first:20)`, and `comments(first:1)` inside a thread node (the first comment is the finding) — but a `first:N` on a top-level connection is a truncation waiting to happen.

`reviewThreads[]` has one entry per GraphQL review thread on the PR, shape `{ threadId, isResolved, firstCommentId }`. Resolve a REST `comment_id` to its thread by matching `firstCommentId == comment_id` (the first comment's `databaseId` equals the REST listing's `id`). `/verify-review` uses this to drive the step 7 per-finding action table — no separate `gh api graphql reviewThreads` call is needed.

**The output is a projection, not the raw GitHub API shape — and a wrong field access fails silently.** The script flattens and trims what it returns, so paths that work against `gh api` come back empty or throw: `reviews[].user` and `reviewComments[].user` are login **strings** (not objects, so `.user.login` yields nothing), `reviewThreads[]` carries only the four fields named above (no `path`, `line`, `author` or `comments[]`), `closingIssues` is a plain int array (`[4266, 5810]`, no titles — `#6444`: `.number` printed blanks), and `commits[]` uses the script's own key names. In PowerShell a wrong path surfaces as blank columns or `InvalidOperation: You cannot call a method on a null-valued expression`, which reads as a broken script rather than a bad access. When you need a thread's path / author, **join** `reviewThreads[].firstCommentId` to `reviewComments[].id` per the paragraph above — the answer is in the payload you already have. (Surfaced on #5766: three wrong accesses plus a `gh api graphql reviewThreads` re-fetch this doc explicitly says is unnecessary.)

**`origin/pr/<n>` can disappear mid-review.** With `fetch.prune=true` in the git config, any plain `git fetch origin`, from any session or worktree of the clone, deletes it: the ref sits under `refs/remotes/origin/*` and has no matching remote branch. On `fatal: invalid object name 'origin/pr/<n>'`, run `git fetch origin "+refs/pull/<n>/head:refs/remotes/origin/pr/<n>"` and compare the result with `headSha`, or read by `headSha` directly. It doesn't mean the PR was closed. (#6581)

The skill does **not** need to re-run `gh api` / `git` calls for anything the script already returned. Subsequent reads of file content and hunks go through `.claude/scripts/diff-reader.ps1` (see the code-reviewer spec).

### Change summary

From the script output (`pr.body`, `commits[*].body`, `nameStatus`, `linkedIssues[*].body`) write 3–8 bullets covering:

- **Purpose** — what the PR is for, what it fixes.
- **Areas touched** — which `Source/*` projects, which providers, which tests.
- **Observable impact** — public API changes, generated SQL changes, behavior changes.
- **Anything unusual** the reviewer should know up front.

Ignore `master`-sync merge commits when drafting this — commits matching `^Merge branch 'master'` (and mirror forms like `Merge remote-tracking branch 'origin/master'`) are routine branch maintenance, not the PR's work. The same goes for any PRs those merges transitively absorb: if PR #X was already merged into `master` and a master-sync pulled it into this branch, #X is not part of this PR's scope and must not appear in the change summary, review notes, or any finding. The diff against `origin/master` should already exclude that content; if something from an absorbed PR still surfaces in the diff (e.g. a conflict resolution), review only the conflict-resolution delta, not the absorbed PR's own changes.

This summary is the briefing fed to both subagents so the baselines-reviewer can rationalize why each baseline moved.

### Baselines clone setup

The baselines clone is expected at **`../linq2db.baselines`** (sibling of this repo).

**Sibling of the primary clone, not of the working directory.** From a worktree that is not itself a sibling of the primary clone — the desktop app's `.claude/worktrees/<name>/`, for one — `../linq2db.baselines` names a directory that does not exist, and the fetch below fails with `fatal: cannot change to '../linq2db.baselines'`, not the `not a git repository` of point 2. Don't read that as "clone missing" and offer to clone there. Take the primary root from `git rev-parse --path-format=absolute --git-common-dir` (its parent directory) and use `<primary-root>/../linq2db.baselines` in every `git -C` below. (Surfaced on #5987.)

Below, `<baselines>` means that resolved path. It is literally `../linq2db.baselines` only when the working directory is the primary clone. The scripts (`baselines-pr-scan.ps1`, `baselines-diff.ps1`) resolve it themselves via `Resolve-BaselinesClone`. Hand-written `git -C` calls, subagent briefings and the clone command below must spell it out.

Run `git -C <baselines> fetch origin` directly as a single Bash call. Do **not** pre-probe with `ls <baselines>`: `ls` is not allowlisted and prompts every time (`.claude/docs/windows-gotchas.md` → **Permission-friendly Bash patterns**). The `git fetch` diagnoses itself:

1. If the clone **exists**: the fetch succeeds. It is usually silent, sometimes printing a few `origin/baselines/pr_*` updates.
2. If the clone **does not exist**: the fetch errors out with `fatal: not a git repository ...`. A `fatal: cannot change to …` error means the path was resolved wrong; that error is not this case. On `not a git repository`, stop and ask the user:
   > Baselines clone not found at `<baselines>`. Clone `https://github.com/linq2db/linq2db.baselines.git` there now? [y/N]

   - On `y`: `git clone https://github.com/linq2db/linq2db.baselines.git <baselines>`. Use the absolute primary-sibling path. A relative `../linq2db.baselines` run from a desktop-app worktree would clone into `.claude/worktrees/`.
   - On `N`: skip baseline review, proceed with code review only, note the skip in the final review body.

Branch presence is checked by the baselines subagent via `baselines-diff.ps1`, so the skill doesn't need a separate `rev-parse` step — and equally must not pre-probe with `git -C ../linq2db.baselines branch -a --list 'origin/baselines/pr_<n>'` or any other `branch --list` / `rev-parse` / `ls-remote` shape. The script returns `status: "branch_missing"` when the PR produced no baseline changes, which the subagent converts into its `no_baselines` output; the same script is also the one that errors clearly when the *clone* is missing. Pre-probing adds nothing the script doesn't already do and costs a permission prompt per run.

**Two sanctioned exceptions.** `/review-pr` step 4's second question asks the user whether to run the baselines review *at all*, and a sensible recommendation needs two facts **before** the subagent is spawned.

1. **Branch presence.** A single `git -C ../linq2db.baselines rev-parse --verify --quiet origin/baselines/pr_<n>` (run after the `fetch` above; a non-zero exit means the branch is absent).
2. **Branch age.** A single `git -C ../linq2db.baselines log -1 --format="%aI" origin/baselines/pr_<n>`, compared against the PR's HEAD commit date from the context load. Use the author date: CI replays the older commits onto baselines master, so their committer date (`%cI`) is the replay time. (#6615: commits from 7–11 December all read 13 December.) `rev-parse` cannot answer this and the subagent's diff won't flag it: a branch written before the PR's latest commits describes SQL the current code no longer emits, so the pass can raise findings those very commits already fixed. See [`baselines-repo-layout.md`](baselines-repo-layout.md) → *Commit granularity* and `/review-pr` step 4 Q2.

Nothing beyond those two — no `gh pr list` against `linq2db.baselines`, no `ls-remote`, and no `git log` used to *probe presence* (which is what exception 1 already settles; a **CLOSED** tracking baselines PR is corroboration, never a substitute). The distinction matters: presence-probing with `git log` adds nothing, whereas dating the branch is the one thing neither `rev-parse` nor `baselines-diff.ps1` can tell you. Once the user opts in, the subagent's `baselines-diff.ps1` remains authoritative — don't feed it your probe's answer. (Surfaced on PR #5726: three probe calls were spent here, the ban read as forbidding all of them, and the user opted into the baselines review anyway. Extended on PR #5732, where a blanket "no `git log` on the clone" reading would have suppressed the age check that correctly deferred the pass.)

**A baselines-committing CI run still in flight moves the branch under the reviewer.** Every leg of the GitHub `tests` matrix commits its own baselines to `baselines/pr_<n>` when it passes; a red leg commits none. So before spawning `baselines-reviewer`, look at the `gh pr checks` output you already took for the build-CI check (`review-orchestration.md` → *Loading PR context*). If a test run is still pending or in progress, the agent reviews a branch that gains commits while it works, and the providers of the running legs are missing or stale. That includes a re-run of one failed leg.
- Tell the user which legs are still running. Offer to wait for them (`ci-tests.md` → *Waiting for a run to finish*) or to run the pass now with those providers marked incomplete. Never spawn the pass silently.
- Either way, name the in-flight legs in the briefing.
- A `fail` row is not proof the run is over. While a failed leg is being re-run, its check still shows the failed attempt. So for a GitHub run that reports a failure, take the state from `gh run view <id> --json status,attempt,jobs`.

(#5943: `tests [all]` read `fail` while `Lin w_DB2InformixDuckDB` was on its second attempt. The leg committed DB2 / Informix / DuckDB baselines while the review ran, the agent's counts stopped matching the ref, and it spent nine calls and a second helper run on the mismatch.) The shared clone moves for a second reason too: another session's `fetch` can advance the ref at any time. That is why the agent pins its spot reads to the helper's `branchTip.sha` (`agents/baselines-reviewer.md` → step 2).

Layout and branch-naming conventions for the baselines repo are in `.claude/docs/baselines-repo-layout.md`.

### `writeDir` directory layout

When the parent skill passes `writeDir: .build/.agents/pr<n>` on the first `diff-reader.ps1` call (the recommended setup), the script populates the directory with a fixed, predictable shape. The parent skill can `Read` / `Grep` at these paths directly — **do not `ls` to discover structure**, and do not re-fetch via `git show` pipes.

**"Don't `ls`" covers every spelling of it, including the PowerShell one.** `Get-ChildItem -Recurse` (and `dir /s`, and `Glob` used as an enumerator rather than to locate a known path) are the same call wearing different syntax, and the rule reads as shell-specific enough that a recursive `Get-ChildItem` over the cache does not feel like a violation. It is, and it is a slow one — the cache holds every changed file's HEAD body, base body and diff, so a recursive walk of a 90-file PR can exceed a 120-second tool timeout and return nothing usable. Construct the path from the `nameStatus` entry instead. (Surfaced on #5870, where a review pass spent its largest single call on exactly this and self-reported it.)

```
.build/.agents/pr<n>/
  <path>/<file>                    # HEAD body of every changed file, at its original repo-relative path
                                   # e.g. Source/LinqToDB/DataProvider/SqlServer/SqlFn.cs
  _diff/<path>/<file>.diff         # Per-file unified diff (the `<file>.diff` suffix is literal)
  _base/<path>/<file>              # Base-ref body — only written when include.base: true was passed on the
                                   # first diff-reader.ps1 call; omit otherwise
```

Files added by the PR have no HEAD/_base entries they wouldn't otherwise; files deleted by the PR have no top-level HEAD body (only `_diff/` and, if enabled, `_base/`). Files modified by the PR appear in every requested location.

When `Read`-ing a file you know is in the PR, construct the path directly from the `nameStatus` entry's `path` field — no directory discovery is needed.

`diff-reader.ps1` **creates `writeDir` itself** when it's set — do not pre-run `mkdir -p .build/.agents/pr<n>` from the skill. Every such pre-mkdir call fires its own permission prompt and adds nothing the script doesn't already do.

**Cache freshness — the `writeDir` body can be stale across runs.** `writeDir` is populated once per `diff-reader.ps1` invocation and reused. On a *second* pass for the same PR — `/verify-review` after `/review-pr`, or any re-run — the cached files reflect whatever HEAD they were first written at, **not** necessarily current HEAD. For a current-HEAD claim ("was this line removed?", "is this `using` still present at HEAD?"), verify against the **live blob** — `git ls-tree <ref> <path>` then `git cat-file -p <blob>` — rather than the cached `writeDir` body. (Cost a near-miss on `/verify-review`: the cache showed a `using System.Data.Common;` as present that the current PR head had already removed, almost flipping a fixed finding back to "unfixed".)
