---
name: release-notes-validate
description: Release-prep task 5 check — audit the version's release-notes page against the milestone's merged PRs and closed issues; the user marks each gap missing or intentional. Invoked by /release or directly.
---

# /release-notes-validate

## What this skill is (and isn't)

**Is:** the release-notes coverage check. Builds the milestone-item list from GitHub (closed PRs + closed issues), pairs them via PR `closingIssuesReferences` and PR-body `Fixes #N` / `Closes #N` / `Resolves #N` patterns (shared with [`/release-notes`](../release-notes/SKILL.md) via `release-notes-audit.ps1` + `_shared.ps1`), reads the version's page (`docs/source/documentation/release-notes/<ver>.md`) in the prep worktree, and computes per-pair coverage. Surfaces gaps for user decision: add to notes vs. intentional omission.

**Isn't:**

- Not where release notes are drafted/applied — that's [`/release-notes`](../release-notes/SKILL.md) (per-PR draft → orphan sweep → `apply-docs` into the prep worktree). This skill runs *after* as the coverage safety check and only validates what's there.
- Not for normal-development changelog tracking — that's the PR body / commit message and is out of scope.
- Doesn't write the page. A gap is closed through `/release-notes` (draft → `apply-docs`); the skill re-runs to verify.

## When to run

- During release prep as task 5 (called by `/release` orchestrator).
- Standalone anytime to spot-check notes coverage mid-prep.

## Required reading

- [`.claude/docs/release/external-repos.md`](../../docs/release/external-repos.md) → *Release notes location* (one docs-site page per version, `docs/source/documentation/release-notes/<ver>.md`).

## Procedure

### 1. Run the audit

```
pwsh -NoProfile -File .claude/scripts/release-notes-audit.ps1 -Action audit -Milestone <ver> -RepoRoot <prep worktree>
```

`-Ref <branch>` reads the page at a git ref instead of the working tree (e.g. the pushed prep branch).

The script:

1. Resolves the milestone via `gh api repos/linq2db/linq2db/milestones`.
2. Lists closed PRs on the milestone — `gh api repos/.../pulls?state=closed&base=master` paginated, plus `--json closingIssuesReferences,body,title,labels` for issue-link extraction. Filters to merged-only.
3. Lists closed issues on the milestone — `gh api repos/.../issues?state=closed&milestone=<n>`. Filters to non-PRs (issues only).
4. Pairs items:
   - For each merged PR, scan `closingIssuesReferences` + body `Fixes/Closes/Resolves #<n>` (case-insensitive) — pair the PR with each referenced issue that's also in the milestone.
   - Issues with no closing PR in scope → standalone issue items.
   - PRs with no linked issue → standalone PR items.
   - One row per logical pair (issue↔PR) or per standalone item.
5. Reads the version's page from `-RepoRoot` (or `-Ref`). A page that does not exist yet means `/release-notes` `apply` has not run — every row is a gap; run it first.
6. Computes coverage per row: row is **covered** if either `#<issueNumber>` or `#<prNumber>` appears in the notes text (whole-word, leading `#`). Plain textual references without `#N` aren't matched — the user controls the doc and adding the `#N` reference is the cheapest fix.
7. Writes `.build/.agents/release-<ver>-notes-plan.json` with the table.

### 2. Render the coverage table

Render as a single numbered table:

```
#  Issue   PR      Title                                       In notes?  Suggested
1  #5510   #5511   Fix association resolution for nested ...   ✓ (#5510)  —
2  —       #5495   Add AsQueryable() API                       ✗          mention PR #5495
3  #5499   —       (issue closed without PR — chore?)          ✗          confirm if intentional
4  #5402   #5403   Improve Pomelo MySQL compat                 ✓ (#5403)  —
...
```

Columns:
- `Issue` / `PR`: the pair (or `—` if standalone).
- `Title`: PR title preferred; falls back to issue title if no PR.
- `In notes?`: `✓ (#N)` showing which side matched, or `✗` if neither.
- `Suggested`: for `✗` rows, a brief recommendation (e.g. "mention PR #5495").

Optional filters the user can apply after seeing the table:
- "show only ✗ rows" — surface only gaps.
- "show by label `<label>`" — filter by GitHub label (e.g. only `enhancement`).

### 3. Resolve each gap

Single batched prompt covering all `✗` rows:

> _"For each gap: `missing <n>` (add to notes), `intentional <n>` (record local omission with reason — surface a follow-up prompt), or `skip` (defer to manual review). You can combine: `missing 2,4; intentional 3 (chore, no user impact)`."_

For each `missing` row:
- Hand the PR to `/release-notes` `draft` (compose → confirm → upsert), then re-run `apply` so the page picks it up. A row whose item is already described under another PR's bullet only needs that bullet's draft to cite it.
- After the page is regenerated, re-run the audit (step 1) and update the coverage table.

For each `intentional` row:
- Skill records `{issue?, pr?, reason}` into `state.notes.intentionalOmissions[]` by editing `.build/.agents/release-<ver>.json` directly (the orchestrator's state schema carries this list). `release-state.ps1 -Action update` cannot write it — that action addresses `state.tasks` only, and `-Annotation` is a free-text note on a task, not a list append (it also hard-requires `-Status`). To additionally annotate task 5, pass a full call: `release-state.ps1 -Action update -Version <ver> -TaskId 5 -Status in-progress -Annotation '<text>'`.
- Don't pollute the long-term `.claude/docs/release/` docs with per-release omissions — they're release-specific judgment calls.

### 4. Check the shipped agent skill against the version

`Source/Skills/linq2db/` ships in the `linq2db` package and describes this version. Per-PR rules keep it current (`definition-of-done.md`, `code-reviewer` rule 39); this step catches what they missed. In the prep worktree:

1. For each **Breaking**, **Added** and **Improved** entry of the version's page, search the skill for the API name and for the subject in plain words. A sentence the entry makes false is a gap. So is a new API that replaces a common pattern and has no entry in its area file and in `references/recent-changes.md`.
2. Compare the same way the non-`LinqToDB.Internal.*` lines of `Source/**/PublicAPI.Unshipped.txt`. Task 2 normally runs later, so the file can be incomplete; the release notes are the main source.
3. For each issue number the skill cites (`git grep -n -o -E "linq2db#[0-9]+" -- Source/Skills/linq2db`), read the issue's state. A closed one means that the stated limit may be gone: check the sentence against the code.

Show the gaps as one table (sentence or missing entry, cause, proposed text) and ask which to fix. A fix goes into the prep PR and meets the rules and size budgets in `Source/Skills/README.md`. It must be made before task 6, which builds the release.

### 5. Re-run + tick

After all gaps are either `missing → added to notes` or `intentional → recorded`, and step 4's gaps are fixed or declined:

1. Re-run step 1 to confirm `✗` count is 0 (ignoring intentional omissions).
2. Tick:
   ```
   pwsh -NoProfile -File .claude/scripts/release-state.ps1 -Action update -Version <ver> -TaskId 5 -Status done -Annotation "<N covered, M intentionally omitted>"
   ```

### Optional — draft early

Release notes drafting may be started early in the prep PR flow as a side-track. When that's the workflow, this skill is run iteratively as drafts land and `apply` regenerates the page. Each run shows shrinking `✗` lists; the final run is the formal validation. Matches `/review-pr`'s release-notes draft pattern.

## Don'ts

- Do **not** hand-edit the generated page to close a gap — `apply-docs` regenerates it from the drafts, so the edit is lost on the next run. Fix the draft.
- Do **not** require both `#<issue>` and `#<pr>` to be present. Per user rule: "we can list issue fixed, but not PR that fix it - this is ok". Either side is sufficient.
- Do **not** mark a release-only intentional omission in `.claude/docs/release/nuget-package-notes.md` or other accruing docs — those are long-term policy, not per-release judgment.
- Do **not** tick task 5 while any non-intentional `✗` remains or before step 4 has run. The orchestrator's prep-merge gate depends on task 5 being honest.
