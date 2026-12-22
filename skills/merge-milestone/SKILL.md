---
name: merge-milestone
description: Merge every open PR on a milestone one at a time — sync with master, wait for its Actions gate, squash-merge, merge its baselines PR — handling the conflict cascade. Use when the user says "merge milestone", "/merge-milestone", "merge all PRs in <ver>". One up-front go-ahead; never widens the set.
---

# /merge-milestone

## What this skill is (and isn't)

**Is:** the write counterpart to [`/release-milestone-check`](../release-milestone-check/SKILL.md). That
skill audits whether a milestone is clear and asks the user to resolve what isn't; this one *clears* it,
by driving each open PR through sync → gate → merge → baselines-merge in sequence.

**Isn't:**

- Not a review. It does not read diffs or assess whether a PR should merge. Milestone membership picks the
  set; each PR still has to pass the merge gate ([`merge-gates.md`](../../docs/merge-gates.md)), and one
  that fails it is skipped and reported, never merged on the batch authorization. If a PR looks like it
  needs review, say so and let the user decide; don't review it inline.
- Not a way to merge red CI, or shipped code without the approvals the gate asks for.
- Not authorized to touch PRs outside the milestone, or baselines PRs whose source PR is not in the set
  (see *Don'ts*).

## Why sequential, and what that costs

Each merge moves master, so every remaining PR goes `BEHIND` again — the syncs cannot be batched, and a
PR synced before an earlier merge lands has to be synced twice. Sequential is also what surfaces
conflicts one at a time instead of as a pile. Budget roughly 15–25 min per PR: the gate is ~7–15 min, and
any PR that conflicts adds a worktree round.

## When to run

User-triggered only: "merge milestone", "/merge-milestone", "merge all PRs in <ver>", or clearing a
milestone before release prep (typically right after `/release-milestone-check` lists open PRs). Never as
a side effect of another task — a milestone merge needs the user's up-front authorization of the PR set.

## Required reading

- [`.claude/docs/github-actions.md`](../../docs/github-actions.md) → *`build.yml` is a superset of
  Azure's `build` pipeline* — which legs to gate on, and why waiting for Azure buys nothing.
- [`.claude/docs/pr-and-push.md`](../../docs/pr-and-push.md) → *A sync push dismisses the approval it
  needs* (why the batch needs `--admin`) and *Merging master into a feature PR — recurring conflict
  recipes* (the collisions sequential merges produce, and the both-sides build check).
- [`.claude/docs/baselines-repo-layout.md`](../../docs/baselines-repo-layout.md) → the baselines repo
  disallows merge commits and its PRs arrive as drafts.
- [`.claude/docs/worktree.md`](../../docs/worktree.md) → *Base an existing-branch worktree on
  `origin/<branch>`* — a local branch left by a prior session is routinely stale.

## Procedure

### 0. Survey

```
gh pr list --repo linq2db/linq2db --search "milestone:<ver>" --state open \
  --json number,title,isDraft,mergeable,mergeStateStatus,headRefName,author,reviewDecision
gh pr list --repo linq2db/linq2db.baselines --state open --json number,title,headRefName
```

Pair each source PR with its baselines PR by head ref `baselines/pr_<n>`. Not every PR has one — a change
that emits no SQL (CLI, build, docs) produces none, and its absence is not a problem to investigate.

Run `.claude/scripts/merge-gate.ps1 -Pr <n> -NoCi` for each PR. Report the set as a table before doing
anything: PR, title, `mergeStateStatus`, gate result (the `missing[]` codes), baselines PR. A PR missing
`approval`, `approval-engine`, `changes-requested` or `draft` is out of the run until that changes; say so
in the table. A missing `milestone` can't happen here (the set is the milestone), and `baselines` is fixed
in step 2d.

Then read the protection shape once, because it determines whether the whole run needs `--admin`:

```
gh api repos/linq2db/linq2db/branches/master/protection --jq '{strict: .required_status_checks.strict, checks: [.required_status_checks.checks[]?.context], enforce_admins: .enforce_admins.enabled, reviews: .required_pull_request_reviews}'
```

### 1. Get authorization once, up front

Ask in a single turn, with the survey table already shown:

1. **Merge authorization** for the PRs that pass the gate. State that syncing dismisses their approvals, so
   the run needs `gh pr merge --squash --admin`; the gate still counts an approval whose shipped code
   didn't change, so `--admin` here bypasses only `strict` + dismissal, never a missing approval.
2. **Gate depth.** The GH legs `wait-pr-checks.ps1` gates on (~15 min/PR) vs also `/azp run test-all` per PR (hours/PR) vs
   test-all only for engine-touching PRs. Give the per-PR cost of each so the choice is real.

Do **not** ask per PR afterwards. One authorization covers the run; a *new* question only arises if the
run's shape changes (a PR turns out to need review, a conflict needs a judgement call).

### 2. Per-PR loop, ascending by number

Oldest first, so the longest-lived branches take the fewest re-syncs.

**Before merging a PR that only gates a test, confirm the test still fails on current master.** Look for
PRs merged since the gate's last CI run that touch the gated path or name the gated issue. If one of them
fixed the test, close the gate PR instead: a gated test that passes is a failure, so the merge reddens that
leg for every PR that syncs. After merging a fix, also drop the gates other open PRs add to the same test.
(#6596 was merged three minutes after #6597 had fixed its test; #6613 reverted it.)

**a. Sync.** `gh pr update-branch <n> --repo linq2db/linq2db`.

- Success → step b.
- `Cannot update PR branch due to conflicts` → resolve locally. Get the file list without a checkout
  first: `git merge-tree --write-tree --name-only origin/master origin/<branch>`. Then create a worktree
  per [`worktree.md`](../../docs/worktree.md) (and **verify the local branch matches `origin/<branch>`
  before working** — check ahead/behind, don't blind-reset), `git merge origin/master`, resolve, commit,
  push. The collisions to expect are in [`pr-and-push.md`](../../docs/pr-and-push.md); for a batch like
  this the additive rule-registry one is the most common by far.
- **Before pushing a resolved merge, run the both-sides check** — intersect
  `git diff --name-only $(git merge-base HEAD origin/master) origin/master` with the same against `HEAD`.
  Anything in that set beyond the files that conflicted auto-merged silently and may not compile; build
  the projects it names locally. This is the step that pays for itself: it is one ~90 s build against a
  full CI round.

**b. Gate.** `& .claude/scripts/wait-pr-checks.ps1 -Pr <n>` with `run_in_background`, then wait for the
completion notification — do not poll its output file. Exit 0 = green, 1 = non-green, 2 = timed out,
4 = a fork PR's workflow run awaits maintainer approval — approving runs the fork's code on CI, so ask the
user before approving the printed run id, then re-arm.

`wait-pr-checks.ps1` doesn't watch the one required check, Azure's `build`. Take its build id from
`gh pr checks <n> --repo linq2db/linq2db --required`, then run `.claude/scripts/azp-wait.ps1 -BuildId <id>` with
`run_in_background`. Never loop on `gh pr checks`. (#6282, 2026-12-08: a hand-rolled loop read a GitHub API
timeout as "finished".)

On non-green, read the failure before touching anything:
`gh run view --repo linq2db/linq2db --job <job-id> --log-failed`, with the job id from the check's
`detailsUrl`. Fix, verify locally, push, re-gate. Cap re-attempts per
[`agent-rules.md`](../../docs/agent-rules.md) → *Cap same-failure retry loops*.

**c. Merge.** Once the checks are green, run `.claude/scripts/merge-gate.ps1 -Pr <n>` on the synced head; a
failure skips the PR (report it, move on). On a pass,
`gh pr merge <n> --repo linq2db/linq2db --squash --match-head-commit <gated head>`, plus `--admin` only when
`mergeStateStatus` is `BLOCKED`, then confirm it actually landed (`gh pr view <n> --json state,mergeCommit`) — the merge command is often silent on success.

**A PR in a GitHub stack refuses `gh pr merge`** with *"This pull request is part of a stack and must be merged
using the asynchronous merge REST API"*. Check before merging: `gh api repos/linq2db/linq2db/pulls/<n> --jq .stack`
prints the stack, or nothing for an ordinary PR. Merge a stacked PR through `merge-async`, pinning the head, then
read the result:

```
gh api -X PUT repos/linq2db/linq2db/pulls/<n>/merge-async -f sha=<head-sha> -f merge_action=direct_merge -f merge_method=squash -f "commit_title=<PR title> (#<n>)" -F bypass_rules=true
gh api repos/linq2db/linq2db/pulls/<n>/merge-async/<uuid>
```

`bypass_rules=true` is the `--admin` equivalent; drop it unless `mergeStateStatus` is `BLOCKED`. `UNSTABLE` (only
optional checks unfinished) merges without it (#6438, 2026-12-14). `status: merged` carries the merge commit sha. GitHub then
retargets the stacked child to `master` and deletes the parent branch, which makes a merge-style child
`CONFLICTING` — sync it per [`pr-and-push.md`](../../docs/pr-and-push.md) → *A branch cut from another open
branch goes `CONFLICTING`…*. (#5673, 2026-11-06.)

**d. Baselines.** If the PR has one, its PR is a draft and the repo rejects merge commits:

```
gh pr ready <b> --repo linq2db/linq2db.baselines
gh pr merge <b> --repo linq2db/linq2db.baselines --squash
```

A baselines PR can sit in a GitHub stack too and refuse `gh pr merge` with the same *"part of a stack"* error.
Use the `merge-async` recipe from step c against `repos/linq2db/linq2db.baselines`, without
`bypass_rules` — it isn't needed there. (#6194 / baselines #2269, 2026-11-10.)

**A baselines PR that reads `CONFLICTING` is rebased, not closed.** Run
`pwsh -NoProfile -File .claude/scripts/rebase-baselines-branch.ps1 -Pr <n> -DryRun`, where `<n>` is the linq2db PR. Check
that the conflicting files are ones master updated after the PR's last test run, then run it without `-DryRun` and
merge. (#6133 / baselines #2350, 2026-12-08: one file conflicted, next to 1,389 new ones.)

Then `.claude/scripts/merge-gate.ps1 -Pr <n> -Post` must pass (no baselines PR left open) before the next
PR. Report each PR's outcome as it completes rather than saving a summary for the
end — the run is long and the user needs to see it progressing.

### 3. Verify the milestone is clear

```
gh pr list --repo linq2db/linq2db --search "milestone:<ver>" --state open --json number,title
gh issue list --repo linq2db/linq2db --milestone <ver> --state open --json number,title
gh run list --repo linq2db/linq2db --branch master --limit <count+1> --json headSha,workflowName,conclusion
```

Both lists empty is the success condition. The third call is the honest part of the report: if the run
merged PRs before Azure `build` finished on their heads, say which, and give master's own per-commit
result rather than implying the merged heads were fully verified.

Close by reporting the leftover state the run created: worktrees still on disk, local branches whose
upstream the merge deleted, and any baselines PR left open because its source PR was out of scope.

## Don'ts

- **Do not widen the set.** Merge exactly the milestone's open PRs. A tempting adjacent PR — a sibling
  fix, something the user mentioned earlier, a baselines PR for an out-of-milestone source PR — is not in
  the authorization. Name it and leave it.
- **Do not review inline.** If something about a PR looks wrong, surface it as a one-line note and let
  the user decide whether to pause the run; don't turn the merge into a review walk.
- **Do not bypass a red gate on the strength of the `--admin` authorization.** That authorization covers
  the `strict` + dismissal mechanics only. A failed leg or a failing merge gate needs its own decision.
- **Do not delete the local branches or worktrees the run leaves behind without asking.** Squash-merge
  means `git branch -d` refuses them, and they are the only local handle on the conflict-resolution
  commits.
- **Do not touch a baselines PR whose source PR is still open** — it belongs to live work, and per
  [`agent-rules.md`](../../docs/agent-rules.md) orphaned baselines are never a cleanup task anyway.
