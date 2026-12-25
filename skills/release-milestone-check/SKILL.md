---
name: release-milestone-check
description: Release-prep task 3 — confirm the release milestone has no open issues or PRs and no leftover open baselines PRs for its merged PRs. Invoked by /release or directly.
---

# /release-milestone-check

## What this skill is (and isn't)

**Is:** a read-only audit of the release milestone, before the prep PR merges. Surfaces:

1. **Open issues / PRs on the milestone** (anything not closed/merged). Each must be closed, merged, or moved off the milestone — leaving them dangling means a late merge after release prep could land changes that need a new public-API / baselines / release-notes pass.
2. **Open baselines PRs on `linq2db.baselines`** for source PRs that already merged to milestone. The baselines repo auto-generates a PR per source PR; when the source PR merges, the baselines PR isn't auto-merged — it needs deliberate action.
3. **Milestone-consistency drift** — merged milestone PRs whose closed issues are on a different (or no) milestone. Skews this audit and the release-notes coverage check. Surfaced + offered for `assign` (step 4b).
4. **Closed items that ship nothing** — PRs closed unmerged, issues closed as `not_planned` / `duplicate`. They contribute nothing to the release, so they are flagged for removal from the milestone (step 4a).
5. **Closed items on milestones that never ship** — `Backlog`, `In-progress`, `<major>.x` hold open items only (step 4a2).

**Isn't:**

- Not a code review. Doesn't read PR bodies / files.
- Not authoritative on "is this PR ready to merge" — only flags presence vs. milestone state.
- Doesn't itself close, merge, or move anything. Surfaces and asks.

## When to run

- During release prep as task 3 (called by `/release` orchestrator).
- Manually whenever the user wants a milestone tidiness check (e.g. before bringing a release PR up).

## Required reading

- [`.claude/docs/pr-and-push.md`](../../docs/pr-and-push.md) → **After test renames / moves / deletes: clean up stale baselines**.

## Procedure

### 1. Run the audit

```
pwsh -NoProfile -File .claude/scripts/release-milestone-audit.ps1 -Action audit -Milestone <ver> [-PrepPR <n>]
```

The script:

- Looks up the milestone number for `<ver>` via `gh api repos/linq2db/linq2db/milestones?state=open`.
- Lists open issues + open PRs on that milestone via `gh issue list --milestone <ver> --state open`.
- Lists merged PRs on that milestone for use in step 2.
- For each merged PR, checks `linq2db.baselines` for an open PR whose head ref is `baselines/pr_<n>` (or `baselines/pull_<n>`) — those are the auto-generated baselines PRs that linger after their source merges.
- Excludes the release-prep PR itself (the prep PR is on the milestone but is the very thing we're auditing; don't count it as "blocking").

Output: structured JSON with `openIssues[]`, `openPRs[]`, `mergedPRs[]`, `staleBaselinesPRs[]`, `noContribution[]`, `strayClosed[]`.

### 2. Render results

Two lists. Show them as numbered tables, one per category. For each row: ID, title, last-update date, link.

**Open milestone items:**
```
#  #5510   issue   Foo bug repro                              opened 2026-05-12   <url>
#  #5520   pr      Fix bar translator                         updated 2026-05-13  <url>
```

**Stale baselines PRs:**
```
#  baselines#420   for source-PR #5510 (merged 2026-05-09)    updated 2026-05-09  <url>
```

### 3. Resolve open items

For each open milestone item, ask the user — single batched prompt:

> _"Each blocks release prep. Choose per row: `close <n>`, `move <n>` (drop the milestone), `merge <n>` (signal the user will merge before release), or `wait` (leave but acknowledge — release can't proceed)."_

User-driven actions only — this skill does not close, edit, or move anything itself. After user replies:
- `close` / `move` / `merge`: orchestrator may dispatch to `/create-issue` for follow-up tracking or to direct user actions on GitHub.
- `move` of an open **PR**: grep its diff for the outgoing version (`git grep -n -E "\b<major.minor>\b" origin/pr/<n> -- <the PR's changed paths>`, e.g. `6\.6`). Release notes, "Breaking changes in X" lines, `Since X` error text and help strings written for the outgoing release become wrong once it ships without the PR. Offer to post a retarget comment that lists each hit and names the new milestone. Posting it needs its own go-ahead. (#5991 round 4 MIN010: "Breaking changes in 6.6" sat in five files after 6.6.0 shipped without the PR.)
- `wait`: skill records the row as known-blocking and tells user "release can't tick task 3 until this is resolved".

### 4. Resolve stale baselines PRs

For each stale baselines PR, ask:

> _"Merge or close? Merging adds the regenerated baselines to master baselines; closing discards them. For a release, merge is the typical answer — the test results those baselines reflect are now master state."_

User can pick `merge <n>` or `close <n>`. User runs the action themselves:
- Merge: baselines PRs are auto-generated as **draft** and the `linq2db.baselines` repo **rejects merge commits**, so the merge sequence is two steps:
  1. `gh pr ready <baselines-pr> --repo linq2db/linq2db.baselines` (mark draft → ready)
  2. `gh pr merge <baselines-pr> --repo linq2db/linq2db.baselines --squash --delete-branch`
- Close + delete branch: `gh pr close <baselines-pr> --repo linq2db/linq2db.baselines --delete-branch`

### 4a. Drop closed items that ship nothing

List `noContribution[]` (number, kind, reason, title) and propose removing each from the milestone — they skew the milestone's counts and the release-notes coverage check (6.5.1: closed-unmerged #6015). Milestone removal is visible metadata: propose, and act only on the user's confirmation (`gh issue edit <n> --repo linq2db/linq2db --remove-milestone`; works for PRs too), or let the user do it.

### 4a2. Clear closed items from the milestones that never ship

`strayClosed[]` lists what is closed on `Backlog`, `In-progress` and `<major>.x`. Step 4b can't see an issue that no PR formally closes. Decide each target:

- **Fixed by a merged PR** (the issue's closing event or linked PR) → that PR's milestone, even when it is already released.
- **Closed by hand** → find the fixing PR from the closing comment, and confirm in its diff that it covers the issue. (#6731: closed with a comment naming #6642, left on `Backlog`.)
- **Duplicate, not planned, closed unmerged** → no milestone.

Propose the list with its targets; act only on the user's confirmation. Set one with `gh api -X PATCH repos/linq2db/linq2db/issues/<n> -F milestone=<milestone-number>` (`-F milestone=null` clears it).

### 4b. Milestone consistency (PR ↔ closed issues)

For each merged milestone PR (the `mergedPRs[]` from step 1), check that the issues it closes share its milestone:

```
pwsh -NoProfile -File .claude/scripts/milestone-consistency.ps1 -Action check -Pr <n>
```

Collect the `laggards[]` across all merged PRs into one list. Each laggard carries `relation` + `likelyIntentional`: a laggard whose issue sits on an **earlier or already-closed** milestone (`likelyIntentional: true`) is a legitimate cross-milestone case — the fix shipped in a past release and this PR is a follow-up such as a test-enable (e.g. #5559 closing #4783, fixed back in 6.2.0). Don't reassign those (it would corrupt the historical milestone); `assign` skips them by default. For the remaining laggards (`relation: none`/`later`), **propose** assigning the PR's milestone and, on user confirmation, run `-Action assign -Pr <n>` (REST PATCH by numeric milestone id; verifies after; `-IncludeReleased` overrides the skip if you truly mean to move a released-milestone issue). Milestone is metadata, but the change is visible — propose, then confirm. (Same helper runs from `/review-pr` on discrepancy and from the on-merge flow in [`pr-and-push.md`](../../docs/pr-and-push.md).)

### 4b2. Merge-gate audit

Run `.claude/scripts/merge-gate.ps1 -Pr <n> -Audit` on each merged milestone PR ([`merge-gates.md`](../../docs/merge-gates.md)).
List the ones that fail with their `missing[]` codes. An open baselines PR is resolved in step 4; a missing approval
can't be fixed after the merge, so report it to the user, who decides whether the change needs a post-merge review.

### 4c. Release-notes orphan sweep (handoff)

PRs merged by the user without the agent have no release-notes draft. Those are backfilled by [`/release-notes`](../release-notes/SKILL.md) → mode `sweep` during release task 5 (`/release` dispatch), not here. If running this skill standalone before a release, note the handoff so task 5 isn't skipped.

### 5. Tick the checklist

If after user actions the open-items, stale-baselines, no-contribution and stray-closed lists are all empty:

```
pwsh -NoProfile -File .claude/scripts/release-state.ps1 -Action update -Version <ver> -TaskId 3 -Status done -Annotation "<N items resolved>"
```

If anything remains open after the user's intended actions but those actions haven't completed yet (e.g. user said `merge` but hasn't merged): keep task 3 `in-progress`, not `done`. The orchestrator re-runs `/release-milestone-check` on next dispatch to verify.

## Don'ts

- Do **not** close issues / PRs on the user's behalf. Always surface + ask + let the user run the action.
- Do **not** merge baselines PRs on the user's behalf. Same reason — destructive action on a shared repo.
- Do **not** tick task 3 as `done` while anything's open. The `[x]` is the gate to the next phase; faking it produces broken release state.
