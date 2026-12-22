---
name: kb-issues
description: Query and act on the KB detected-issues store — filter by random N, area, severity, category, source, file or status, then show detail, create a GitHub issue (via /create-issue), drive /fix-issue, or mark wontfix / duplicate / dismissed / triaged.
---

# /kb-issues

User-triggered query + triage UI for the KB's detected-issues store.

## Shared reference material

- [`../../docs/kb-issue-categories.md`](../../docs/kb-issue-categories.md) — schema, taxonomy, status lifecycle, pattern catalog
- [`../../docs/kb-selection-grammar.md`](../../docs/kb-selection-grammar.md) — selection grammar + action menu (this is the UX spec — do not duplicate here)
- [`../../docs/kb-architecture.md`](../../docs/kb-architecture.md) — KB layout
- [`../create-issue/SKILL.md`](../create-issue/SKILL.md) — delegated to for "create GH issue" action
- [`../fix-issue/SKILL.md`](../fix-issue/SKILL.md) — delegated to for "drive fix" action

## When to run

Only when the user explicitly invokes `/kb-issues`. Typical prompts:
- `/kb-issues` — interactive flow; first prompts for filter.
- `/kb-issues all severity:high` — direct filter.
- `/kb-issues random 10 status:open` — random sample.
- `/kb-issues DI-0042` — direct lookup of one item.
- `/kb-issues area:SQL-PROVIDER status:open` — multi-facet filter.

## Pre-conditions

- `.claude/knowledge-base/detected-issues/index.json` exists (`/kb-build` step 10 has run at least once). If not, print "No detected issues yet — run /kb-build (step 10) or /kb-refresh first" and exit.

## Steps

### 1. Parse selection input

If invoked with no args, prompt:

```
Filter? (e.g. "all severity:high", "random 10 status:open", "DI-0042", or just "all"):
```

Parse the input per [`../../docs/kb-selection-grammar.md`](../../docs/kb-selection-grammar.md). Reject unknown facets with a one-line error and re-prompt.

Special quick-form: a bare `all` filters to `status: open` by default (most common case). User can override with `all status:all`.

### 2. Load and filter the index

```bash
# Read directly via Read tool
```

Read `.claude/knowledge-base/detected-issues/index.json`.

Apply the filter:
- IDs / ranges → exact match on `id`.
- Facets → AND across the dict.
- `random N` → after filtering, sample N entries.

### 3. Print the result list

Numbered, compact table:

```
| #  | ID       | Sev   | Cat              | Area            | Status | Title                                                        |
|----|----------|-------|------------------|-----------------|--------|--------------------------------------------------------------|
| 1  | DI-0042  | med   | legacy-pattern   | SQL-PROVIDER    | open   | BasicSqlBuilder uses hardcoded provider check                |
| 2  | DI-0099  | high  | security-smell   | SQL-PROVIDER    | open   | String concat into SQL outside *SqlBuilder.cs                 |
| ...|
```

Append totals:

```
Showing N of M total detected issues. Filter: <filter description>.
```

### 4. Selection prompt

```
Select items (e.g. "1,3,5" / "1-5" / "all" / a specific ID), or 'q' to quit:
```

Resolve the selection per the grammar to a list of IDs.

### 5. Action prompt

**Check an item that looks like a real defect before recommending what to do with it.** Read the current code, then:

1. Look for an open PR that already fixes it, by changed file, and read its hunk: [`acting-on-findings.md`](../../docs/acting-on-findings.md) → *Before offering a fix for a defect outside the PR*. (DI-1228: the fix was recommended for PR #6151, which already contained it.)
2. Reproduce it, with a short probe when that is cheap. The item's text comes from reading code and can understate the defect. (DI-0960 said precision loss; the probe showed that bulk copy fails as well.)

For the selected items, present the action menu (per [`../../docs/kb-selection-grammar.md`](../../docs/kb-selection-grammar.md)):

```
Action: [d]etail / [g]h-issue / [f]ix / [w]ontfix / [u]plicate / [x] dismiss / [r]e-triage / [s]kip / [q]uit
```

If > 5 items selected for a write action, ask `Apply <action> to <N> items? [y/N]`.

### 6. Execute action

**Every status change goes through [`kb-triage.ps1`](../../scripts/kb-triage.ps1)**, for one item or a hundred. It checks all entries first, then updates the index, the item files and the audit log. Item files keep the status in one of two places, the front matter (`status: open`) or the `**Status**: open` line; the script handles both. Write a manifest under `.build/.agents/` and run:

```powershell
pwsh -NoProfile -File .claude/scripts/kb-triage.ps1 -ManifestFile .build/.agents/kb-triage.json -DryRun
pwsh -NoProfile -File .claude/scripts/kb-triage.ps1 -ManifestFile .build/.agents/kb-triage.json
```

```json
{ "entries": [
  { "ids": ["DI-0042", "DI-0043"], "status": "dismissed", "reason": "..." },
  { "ids": ["DI-0099"], "status": "accepted", "ghIssue": 5512, "reason": "..." },
  { "ids": ["DI-0100"], "status": "duplicate-of", "canonical": "gh#5512" }
] }
```

#### `d` — Detail

For each selected ID, `Read` `.claude/knowledge-base/detected-issues/items/<id>.md` and print the content. After printing, return to the action prompt for the same selection.

#### `g` — Create GH issue

For each selected item:

1. Skip if `gh_issue` already populated; surface `Already linked to gh#<N>`.
2. Read `items/<id>.md` to get the body. Construct a `/create-issue` invocation prompt:
   - **Title**: the issue's `title` field, prefixed with the area code: `[<area>] <title>`.
   - **Body**: the item's `## Pattern matched`, `## Why it matters`, `## Suggested fix`, `## Excerpt` sections, plus a footer `_Generated from KB detected-issue [DI-NNNN](.claude/knowledge-base/detected-issues/items/DI-NNNN.md)_`.
3. Delegate to `/create-issue` (the user-facing skill). Wait for completion — `/create-issue` will return the new issue number.
4. After success, run `kb-triage.ps1` with `status: accepted` and `ghIssue`.

#### `f` — Drive /fix-issue

Only valid when exactly one item is selected and it has `gh_issue` populated. If multiple selected, ask the user to narrow.

Delegate to `/fix-issue <gh_issue>`. The KB itself doesn't track fix progress — the GH issue is the source of truth from this point.

#### `w` — Mark wontfix

For each selected item, prompt:

```
Reason for wontfix on DI-NNNN (one line, required):
```

Reject empty reason. Then run `kb-triage.ps1` with `status: wontfix`.

#### `u` — Mark duplicate

For each selected item, prompt:

```
Canonical (DI-NNNN or gh#NNNN) for DI-NNNN:
```

Validate: if `DI-NNNN`, look up in index — must exist. If `gh#NNNN`, run `gh issue view <n> --repo linq2db/linq2db --json number,title,state` to confirm it's a real issue.

Then run `kb-triage.ps1` with `status: duplicate-of` and `canonical`.

#### `x` — Dismiss

Same as wontfix but `status: dismissed`.

#### `r` — Re-triage

For each selected item with `status: "open"`, set `status: "triaged"`. No reason needed. Useful for batch "I've seen these" sweeps.

#### `s` — Skip

Return to the result list (step 4) without acting.

#### `q` — Quit

Exit the skill.

### 7. Loop or stop

After an action completes, return to the action prompt for the same selection. The user can run multiple actions on the same set, or `s` to re-select.

## Bulk action confirmation

For any write action affecting > 5 items, the confirmation prompt is mandatory. The skill prints a one-line summary per item before asking, so the user knows exactly what will change.

## Audit log

`kb-triage.ps1` appends every status change to `state/audit-log.md`, one line per group of entries with the same status and reason.

## Do not

- Auto-create GH issues without user confirmation. The action menu is explicit; never fast-path.
- Edit anything outside `detected-issues/` and `state/audit-log.md`.
- Re-detect issues. Detection is the indexer's job — `/kb-issues` only triages.
- Print issue MD bodies for every item in a long list. Use `d` for detail; for browsing, the table is enough.
- Modify `index.json` by hand-editing JSON — always go through `kb-triage.ps1` to keep validation centralized.
