---
name: split-pr
description: Move ready-to-ship work from an in-flight PR to a PR off master, or (stacked) its dependent fixes into a stack on top. Use when the user says "split into dependent/stacked/chained PRs", "split this out", "copy X to a separate PR", "reduce the PR surface", or a long branch holds independent fixes.
---

# /split-pr

A long-lived feature branch accumulates fixes that have nothing to do with the feature: a test-hygiene fix
found while debugging, a CI change, an attribute the feature needs but that stands on its own. Each one
inflates the PR's diff, delays the fix, and entangles its review with the feature's.

This skill lifts such a change onto its own branch off `origin/master` and opens a draft PR for it. The
originating branch keeps its copy — deconflicting happens later, on the next merge from master, and is
usually trivial because the content is identical.

**Why it's worth doing beyond diff size:** a change on its own branch can be CI'd in isolation. On a
feature branch whose own CI is red or slow, a small fix's signal is unreadable.

## When to use

- The user asks to split something out, or to reduce a PR's change surface.
- You are about to add an unrelated fix to a branch whose PR is already large.
- A fix on a feature branch is ready to ship while the feature is not — most often a **separable** fix per
  [`AGENTS.md`](../../AGENTS.md) → *A distinct shared-engine fix discovered mid-task gets its own branch/PR*.

Don't use it for a **tightly-coupled** enabling change — one with no observable effect without the
originating work. That stays put, and splitting it needs an explicit request.

## Steps

### 1. Establish what is actually separable

Read the candidate's diff on the feature branch. It qualifies when it stands alone: it compiles, it means
something without the feature, and its tests pass without the feature's code. If it depends on a type,
option or test helper the feature introduces, stop and say so — that's the coupled case above.

Ask the user which parts to take when the candidate spans several commits or mixes concerns (a fix plus its
temporary diagnostics, say — the diagnostics usually stay behind).

### 2. Branch off master, in a worktree

```
git fetch origin master
git worktree add -b <type>/<slug> <worktrees-root>/<slug> origin/master
```

Naming follows [`agent-rules.md`](../../docs/agent-rules.md) → *Creating a new branch*. Never branch from the
feature branch — the point is to carry none of its history.

### 3. Move the change

**Cherry-pick** when the change is already an isolated commit on the feature branch (`git cherry-pick <sha>`)
— it keeps authorship and message. Expect it to apply cleanly if the touched files haven't diverged.
When the feature branch restructured a file in commits you are *not* porting, resolve its conflicts hunk by
hunk: `git checkout --theirs <file>` takes the picked commit's whole file, unported edits included, and
`git checkout -m <file>` restores the markers to start over. A clean auto-merge can still leave a member
twice when the feature branch deleted master's copy, so grep each ported file for duplicate overrides
before building. (#6450 out of #6427: `--theirs` dragged the precedence-argument removal into YDB / DuckDB,
and MySQL auto-merged into two `ConvertSqlBinaryExpression` overrides.)

**Take whole files** when the split is defined by a *file list* rather than by commits — a long-lived branch's
changes are usually smeared across dozens of commits, so cherry-picking is the wrong unit. Per file, diff it
against master first (`git diff origin/master <feature-branch> -- <path>`) and sort it into one of two piles:

- **only the wanted change** → `git checkout <feature-branch> -- <paths>`, which copies *and* stages it. Batch
  the whole pile in one call, then `git commit -F- -- <pathspec>` per logical change; the files for the later
  commits stay staged meanwhile (which is exactly why an amend here needs `--only`, see
  [`agent-rules.md`](../../docs/agent-rules.md) → *Git commit rules*).
- **wanted and unwanted deltas in the same file** (a metrics removal plus a temporary CI toggle; a refactor
  plus a matrix field the split doesn't carry) → hand-apply, and re-check the file afterwards for references
  to anything left behind. Splitting a large file this way is easier as *copy the branch's version, then
  remove what shouldn't travel* than as a from-scratch re-application — a `${{ each }}` loop or similar is
  hard to retype faithfully. Park the removed block in a scratch file under `.build/.agents/` if a later
  commit in the same PR re-adds it.

**Splitting one branch into several, prove the split lossless before building.** Per file the original changes,
3-way-merge the split branches' versions onto master (`git merge-file <acc> <master copy> <branch copy>`, the master
copy taken with `git cat-file --filters` so its line endings match the worktrees) and compare with the original. A
conflict marks two branches adding at the same spot; there, compare the multiset of non-blank lines instead. Every
remaining difference must be something you chose to leave behind. Copy hunks with a hunk-selection patch
(`git apply` of the chosen hunks) and cut mixed files by member, not by retyping, and re-check each cut file's
`using` lines: a hunk shared by two functions carries both functions' usings. A branch with a work plan gets one plan
per split branch, derived from the parent's blocks, each with its own critic round. (#6151 into #6722–#6725: the
check showed 15 files identical, the rest differing only by analyzer-only lines or by scaffolding two branches both
add. It also caught a `using` the Truncate branch had picked up from a Round hunk.)

**Adapt the prose, not just the code.** A comment or commit message copied from the feature branch often
justifies itself with that branch's premises ("jobs now bundle several providers", "under a full parallel
run's contention"). On master those clauses are false. Rewrite them to the reason that holds without the
feature, or the split PR ships a claim its own diff doesn't support.

**Re-apply by hand** when the commit also contains things that shouldn't travel (temporary diagnostics,
feature-coupled edits), or when the feature branch's version of the file has drifted far from master's. Read
master's copy of each file first: line numbers and surrounding code differ, and the fix may need adjusting
to master's shape.

### 4. Build, then commit

Build the affected project. A cherry-pick that merges cleanly can still fail to compile on master, which is
exactly the risk the split is meant to expose.

Commit with the standard rules ([`agent-rules.md`](../../docs/agent-rules.md) → *Git commit rules*). Separate
commits per logical change — reviewers of a split PR are seeing this work for the first time, without the
originating discussion, so the message carries the evidence: what failed, where it was observed, what the
fix does.

### 5. Open the draft PR

Per [`AGENTS.md`](../../AGENTS.md) → *Pull requests*: `--draft`, `--assignee @me`, confirmed title and body,
`Fixes #<n>` when an issue exists. Milestone: reuse the linked issue's; if it has none, **ask** — don't
assume the feature PR's.

The body should state that it's split out of the originating PR and why it stands alone, then the evidence.
Reviewers need the causal story that lived in the other PR's discussion.

### 6. Tell the user what it means for the originating PR

Say plainly: the feature branch still contains this change, so the next `git merge origin/master` will meet
it. Identical content merges cleanly; where it doesn't, master's side wins. Name the commits on the feature
branch that are now redundant, so they can be dropped when that PR is next tidied.

Choose CI for the new PR by its content, not habit — a provider-scoped fix wants that provider's pipeline,
not `test-all` ([`ci-tests.md`](../../docs/ci-tests.md)).

## Splitting an embargoed branch

A private security branch carries general fixes alongside the embargoed ones. "No advisory of its own" is not enough
to make a candidate public; before porting it, establish three things:

1. **The defect exists on master.** A fix to code the branch itself changed (a cast its own escaping introduced) has
   nothing to fix there.
2. **It is reachable without the remote server path.** A cost or crash that only a deserialized request can produce is
   a server-side denial-of-service fix in everything but name; publishing it points at the open advisory.
3. **A red test exists on master through that public path.** A speed-up with no measurable local benefit has nothing
   to prove in a public PR.

A candidate that fails any of these stays in the private stack. Write public commit messages and tests without remote,
untrusted-client or budget wording.

## Stacked mode — fixes that depend on the PR's own change

Steps 1–6 assume the split change stands alone on master. When a PR carries several fixes that **depend**
on its main change (typically defects its new tests surfaced), split it into a GitHub stack instead: the
originating PR keeps only the main fix, and each discovered fix becomes a PR based on the one below it.
(#6003 → #6006 → #6007 → #6008.)

1. **Propose the split first** — one table row per layer (fix, code files, tests) and the stack order; wait
   for approval.
2. **No force-push.** On the originating branch, add one commit that moves the discovered fixes out:
   restore their source files to the merge base (`git checkout <merge-base> -- <paths>`), drop their tests
   and their `PublicAPI.Unshipped.txt` lines. Build, and check `git diff --stat origin/master...HEAD`
   shows only the main fix.
3. **Build each layer from the original head** — `git switch -c <child>` on top of the layer below, then
   `git checkout <original-head-sha> -- <that fix's files>` and re-add its tests. A GitHub stack is linear,
   so independent fixes still go one above the other. The top layer's tree must equal the original head's
   (`git diff --stat <original-head-sha>` empty, bar intentional additions).
4. **Close the old baselines PR** with its branch (`gh pr close <n> --repo linq2db/linq2db.baselines
   --delete-branch`) — CI regenerates per layer.
5. **Push all branches, then open each PR** with `--base <the layer below's branch>`; reference the parent
   PR number in each body and rewrite the originating PR's body to the main fix plus a *Stack* list. Check
   each PR's diff shape (`gh pr view <n> --json files,commits`). The user links the stack in the GitHub UI —
   don't install `gh-stack`.
6. **Gate from evidence, not prediction.** Run `test-all` on the originating PR; the tests that fail without
   a child's fix get `[ActiveIssue]` citing the **child PR number** (no tracking issue needed), scoped to the
   failing providers. Merge the gate commit up the stack; each child removes its own gates.
7. **Children's `test-all` runs only after the parent's `baselines/pr_<n>` branch exists**, so their
   baselines build on it rather than on master (`Build/CI/baselines-base.ps1`).
8. **Syncing with master** goes bottom-up: merge `origin/master` into the base layer, then merge each layer
   into the one above. Expect `PublicAPI.Unshipped.txt` conflicts at every layer that touches it — resolve as
   the sorted union.
9. **Dissolving a stack** — when the children no longer depend on the parent (e.g. the parent was reworked):
   - Ask the user to unlink the stack in the GitHub UI first. Until then `gh pr edit <n> --base master`
     fails with `Cannot change the base branch because the pull request is part of a stack`.
   - In a worktree, reset each child branch to `origin/master` and cherry-pick only its own non-merge commit.
   - Rewrite tests that used parent-only helpers or relied on the parent's fix, and prove each one red on
     master by itself.
   - `git push --force-with-lease=<branch>:<old-sha>`, then retarget with `gh pr edit <n> --base master`.
   - Drop the "Stacked on …" text from each body with `pr-body-edit.ps1` replacements.
   - Close the old baselines PRs (`close-stale-baselines.ps1 -Pr <n>`), then trigger `azp-run.ps1 -Pr <n>`.
10. **Inserting a fix PR below an already-linked stack** (a shared-engine fix split off the bottom PR):
    - Ask the user to unlink the stack first. Until then `gh pr edit <n> --base <fix-branch>` fails on both
      GraphQL and REST with `Cannot change the base branch because the pull request is part of a stack`.
    - No rebase is needed: merging the fix branch into the bottom PR's branch makes it an ancestor, which is
      enough. Retarget, check the diff shape (the fix's files leave the bottom PR's diff), and let the user
      relink the stack. (#5707 onto #6107, 2026-10-22)
11. **Syncing a stack after the parent moves** (parent rebased onto master, or squash-merged):
    - Merge forward bottom-up — the parent's new head (or `origin/master` once it merged) into the first
      child, then each child into the next. Don't `git rebase` children that already carry merge commits.
    - After the parent squash-merges, GitHub retargets the first child to `master` on its own; no `gh pr edit`.
    - Confirm the merge moved no content: `git diff <old-child-head> HEAD` is empty when the parent's patch
      was already in the child, and the child's diff against its base keeps the same file set. (#6107 →
      #5707 → #6037, 2026-10-22)

## Taking a feature out of the originating PR

When the user asks for the removal (stacked mode, or a cut after a `rescope` verdict), it is a change with its own
consumers, not a deletion. Before committing it:

1. **List every condition that sends values into each removed method or branch, whichever commit added it.** Read the
   callers instead of searching for the removed names: a condition can be older than the code it came to rely on, and
   it names nothing that was removed. Each one goes, or names the shape that still needs it, probed on master and on
   the reduced version.
2. **Before deleting a test with the feature, run its statements on master.** Those that pass there stay, taken out
   of a mixed test if necessary. The rest move to the new PR.
3. **Search the remaining tests, and the comments of every edited function, for the removed behaviour.**

(#6268: the conversion of boxed setter values moved to #6919, and the `ParseSet` arm for `object` selectors that fed it
stayed. `.Set(x => (object)(long)x.Count, (object)5L)` works on master and threw. A statement of that shape had been
deleted with the feature's test.)

## Don'ts

- Don't branch from the feature branch (stacked mode excepted — there each layer sits on the one below).
- Don't carry temporary diagnostics or scaffolding into the split PR unless asked — they belong to the
  investigation, not the fix.
- Don't remove the change from the originating branch as part of this skill. That branch may need it to stay
  green, and dropping commits from a pushed branch is the user's call. Stacked mode and a removal the user
  asked for are the exceptions: the move-out is a new commit, not dropped history, and follows *Taking a feature out of
  the originating PR*.
- Don't split a tightly-coupled enabling change, and don't offer to, without an explicit request.
- Don't assume the milestone.
