# Merge gates and review candidates

What a linq2db PR needs before anyone merges it, and which PRs an agent may pick up for review on its own. Binding for
every merge path: `merge-milestone`, a review queue's `merge` step, and an ad-hoc `gh pr merge` / `merge-async`.

**Why.** 2026-12-14..16: agents merged [#6517](https://github.com/linq2db/linq2db/pull/6517),
[#6527](https://github.com/linq2db/linq2db/pull/6527), [#6528](https://github.com/linq2db/linq2db/pull/6528) and
[#6529](https://github.com/linq2db/linq2db/pull/6529) (query-engine changes) with no milestone, no approval, without
waiting for review, and left their baselines PRs open; [#6671](https://github.com/linq2db/linq2db/pull/6671) went in
with no milestone. Master's protection asks for one code-owner approval, but `enforce_admins` is off, so `--admin`
skips it. Nothing server-side stops a bad merge, so the gate is checked by whoever merges.

## The merge gate

Run `.claude/scripts/merge-gate.ps1 -Pr <n>` on the head you are about to merge. Merge only when it passes (exit 0).
Exit 1 without a JSON object is not a verdict: the check itself broke. Run it again with `*>&1` before reporting a gap.
(#6712, 2026-12-28) Every rule must hold:

1. **Milestone: the next release.** The milestone titled `<Version>` of `Directory.Build.props` on `origin/master`.
   A PR with none, or with another one, gets that milestone first (a visible metadata change: propose, then confirm),
   and its closed issues follow (`milestone-consistency.ps1`, [`pr-and-push.md`](pr-and-push.md) → *On PR merge*).
2. **Ready, green, uncontested.** Not a draft; CI finished green on the head, including the required Azure `build`;
   no open change request from a maintainer.
3. **Shipped code needs a second maintainer.** Shipped code is a changed path under `Source/` or `NuGet/`, except
   `PublicAPI*.txt`, `CompatibilitySuppressions.xml` and `*.md`.
   - None changed: the author may merge without review. A maintainer review is still recommended.
   - Any changed: at least one approval from a maintainer (write, maintain or admin permission) other than the author.
4. **Query-engine paths need sdanyliv.** A change under `Source/LinqToDB/Internal/Expressions/`,
   `Source/LinqToDB/Internal/Linq/Builder/` or `Source/LinqToDB/Internal/SqlQuery/` needs sdanyliv's approval, unless
   he is the author.
5. **An approval covers the shipped code it saw.** It counts while the PR's own shipped-code patch (measured from its
   merge base with master, blank and comment-only lines ignored) is the same as on the approved commit. A sync from
   master, a test or a docs change keeps it, also after GitHub dismissed it on the push; a shipped-code change voids it.
   A sync also voids it when master already has some of the PR's own lines, for example after a sibling PR merged: the
   PR's patch shrinks. Run `merge-gate.ps1 -Pr <n> -NoCi` after such a sync, before saying that the approval holds.
   (#6723, 2026-12-31: #6722 had added three class declarations that this PR also had.)
6. **Baselines merge with the PR.** An open `linq2db.baselines` PR on `baselines/pr_<n>` must be mergeable before the
   merge (a conflicting one is rebased with `rebase-baselines-branch.ps1 -Pr <n>`, `-DryRun` first), and is merged
   right after it.
7. **The squash message closes only what the PR body closes.** It is built from the branch's commit messages, so a
   leftover `Fixes #<n>` there closes the issue. Merge with a cleaned message instead: `--body-file <path>`, with the
   same file passed to the gate as `-BodyFile <path>`. (#5901 closed #5787, which its body only called `Part of`.)

`--admin` / `bypass_rules=true` exists for the conflict between `strict` and `dismiss_stale_reviews`
([`pr-and-push.md`](pr-and-push.md) → *A sync push dismisses the approval it needs*). It never bypasses a failing gate,
and an up-front batch authorization (`merge-milestone`) does not either.

`-NoCi` skips rule 2's CI part, for a check before the merge step has synced and waited for the checks.

## The merge sequence

1. `merge-gate.ps1 -Pr <n>` passes on head `<sha>`.
2. `gh pr merge <n> --repo linq2db/linq2db --squash --match-head-commit <sha>` (plus `--admin` only per above; a
   stacked PR through `merge-async` with `sha=<sha>`, [`merge-milestone`](../skills/merge-milestone/SKILL.md) step 2c).
3. The baselines PR: `gh pr ready <b> --repo linq2db/linq2db.baselines`, then
   `gh pr merge <b> --repo linq2db/linq2db.baselines --squash`.
   First read its diff against baselines master. When every change only undoes a baseline from a linq2db commit that the
   tested head lacks, don't merge it: run `close-stale-baselines.ps1 -Pr <n> -Comment <reason>` after the merge. (#6709 /
   baselines #2467, 2026-12-27: it would have removed the `ORDER BY` lines from #6708)
   To prove it, in the baselines clone after a fetch: take the PR's files
   (`git diff --name-only origin/master...origin/baselines/pr_<n>`), find the master commit `<c>` that last changed them
   (`git log -1 --format=%H origin/master -- <file>`), then run
   `git diff --name-only <c>^ origin/baselines/pr_<n> -- <files>`. No output: the PR only undoes `<c>`. When the files
   have different last commits, check each group against its own. (#6430 / baselines #2396, 2026-12-28)
4. `merge-gate.ps1 -Pr <n> -Post` passes: merged, milestone set, no baselines PR left open. The merge is not done
   until it does.

`merge-gate.ps1 -Pr <n> -Audit` checks every rule for an already merged PR, with the reviews made before the merge.
`release-milestone-check` runs it over the milestone's merged PRs.

## Repairing a merge that skipped the gate

When `-Audit` fails on a PR that is already merged, repair what can still be repaired:

1. **Milestone.** `gh pr edit <n> --milestone <next>`, then `milestone-consistency.ps1 -Action assign -Pr <n>` for
   the issues it closes.
2. **Baselines.** Ready and squash-merge each open `baselines/pr_<n>` PR **in the order the source PRs merged**, so
   each one lands on the state that came before it. After each merge GitHub reports the next PR's `mergeable` as
   `UNKNOWN` while it recomputes. Wait on that state (re-read every few seconds, about a minute at most) and stop
   only on `CONFLICTING`. Don't treat `UNKNOWN` as a failure: the first loop on #6517–#6529 did.
3. `merge-gate.ps1 -Pr <n> -Post` passes for each PR.

A missing approval or a red CI cannot be repaired after the merge. Report them to the user, and offer a post-merge
review, posted on the author's open follow-up PR when there is one.

## Review candidates

An agent may pick an open PR up for review without being pointed at it when either holds:

1. it is on the next-release milestone and is not a draft; or
2. its `Status` on org Project #8 "PR Review Queue" is `In Review` or `Waiting For Review`, draft or not. A draft
   picked up this way is reviewed as a draft. The agent never marks it ready: the maintainer does, after their own
   review ([`pr-and-push.md`](pr-and-push.md) → *Creating a PR*).

`.claude/scripts/review-candidates.ps1 [-Exclude <n,...>]` lists them. Anything else needs the user to name the PR.
