---
name: kb-refresh
description: Incremental knowledge-base update — reads cursors, fetches deltas (commits, GH issues/PRs/discussions, wiki, code), re-runs the indexer agents on them, spot-audits citations, advances cursors atomically. Interruptible at any cursor boundary.
---

# /kb-refresh

User-triggered incremental refresh of the knowledge base. Run this whenever the upstream sources have moved (new commits, new issues, wiki updates) and you want the KB to reflect the current state.

## What this skill does

For each source with new data since its cursor:

1. Fetch the delta via the source's helper script.
2. Determine which areas are affected (path-pattern match against `kb-areas.md` for code; label / linked-files match for GH items).
3. Spawn the relevant indexer agent scoped to `{area, since: cursor}` — produces fenced output.
4. Validate + apply via `kb-state.ps1 apply-fences`.
5. Advance the source cursor atomically.

After all source deltas: random-sample K=5 KB files; run `kb-audit-citations.ps1`; demote `confidence` and queue re-indexing on failed audits. Append a refresh summary to `audit-log.md`.

## Shared reference material

- [`../../docs/kb-refresh-cursors.md`](../../docs/kb-refresh-cursors.md) — cursor format, delta-fetch rules per source, audit sampling rule
- [`../../docs/kb-architecture.md`](../../docs/kb-architecture.md) — KB schema
- [`../../docs/kb-areas.md`](../../docs/kb-areas.md) — area registry (used to map changed files → areas)
- [`../../agents/_shared/kb-protocol.md`](../../agents/_shared/kb-protocol.md) — fenced output contract

## Pre-conditions

- `/kb-build` has reached at least step 0 (state files exist). If not, abort with "Run /kb-build first".
- `git fetch origin master` has run recently (the user is responsible — the skill doesn't fetch behind their back). The `code` and `commits` sources read deltas against `origin/master`, not the local `HEAD`, so a stale `origin/master` ref means the KB will miss recently-merged work. Skill aborts at step 2 if `origin/master` is missing.
- **The working tree must already contain `origin/master`'s tip.** Deltas are computed against `origin/master` (step 2), but the indexer agents (`kb-architect`, `kb-issue-detector`, `kb-historian`, `kb-github-curator`) read source files from the **working tree**. If the checked-out branch is behind or diverged from `origin/master` (e.g. a long-lived branch that hasn't merged master), agents read **stale on-disk source** for files that changed on master since the branch point — silently producing wrong KB content, or forcing fragile per-file `git show <sha>:<path>` workarounds. The skill enforces this at step 2 and aborts if the guard fails; run from a worktree checked out at `origin/master` instead.

## When to run

Only when the user explicitly invokes `/kb-refresh`. Typical prompts:
- `/kb-refresh` — full delta sweep across all sources.
- `/kb-refresh --source code` — only re-scan the codebase delta.
- `/kb-refresh --source issues` (or `prs` / `discussions` / `wiki` / `commits` / `coverage`) — only one source.
- `/kb-refresh --coverage-budget 20` — drain up to 20 deferred-coverage files this run (default 10). 0 disables the coverage source for this run.
- `/kb-refresh --skip-audit` — skip the random citation audit (faster).

## Steps

### 1. Verify state is initialized

```bash
pwsh -NoProfile -File .claude/scripts/kb-state.ps1 <<'EOF'
{"op": "get-progress"}
EOF
```

If the file is missing or the result errors, abort with "Run /kb-build first".

### 2. Capture currentSha

The KB tracks the upstream `master` branch — not the active local branch. This avoids polluting the KB with feature-branch / WIP commits that haven't landed on master yet.

```bash
git rev-parse origin/master
```

If this errors (e.g. `origin/master` is missing), abort with "Run `git fetch origin master` first" — see the pre-condition.

`currentSha` is used for both the `code` and `commits` source delta-bounds and for every artifact's `last_verified_sha` frontmatter. Do not substitute `HEAD` anywhere downstream.

**Then verify the working tree actually contains that commit** (indexers read on-disk source — see pre-conditions):

```bash
git merge-base --is-ancestor <currentSha> HEAD
```

If this exits non-zero — `currentSha` is **not** an ancestor of `HEAD`, i.e. the checkout is behind or diverged from `origin/master` — **resolve it yourself before spawning any indexer; don't hand it back to the user with a shell command:**

- **If the working tree is clean** (`git status --porcelain` is empty): bring master's source into the current branch with `git merge origin/master --no-edit` (or `git pull --ff-only` when the branch *is* master). The KB doesn't move with it — it lives in the `.claude/` submodule and is the same on every linq2db branch — so this is purely about giving the indexers current product source. Re-run the `git merge-base --is-ancestor` guard (it now passes because the merge makes `origin/master` an ancestor of `HEAD`) and proceed. Leave the merge commit **unpushed** — pushing is a separate, explicitly-requested user action.
- **If `git merge` reports conflicts, or the working tree was dirty to begin with:** stop and ask the user how to proceed — do **not** auto-resolve conflicts or silently stash. A worktree checked out at `origin/master` (`git worktree add <worktrees-root>/kb origin/master`, then bootstrap its `.claude/` per [`worktree.md`](../../docs/worktree.md)) is the fallback when merging into the current branch isn't wanted — but note the KB writes then land in *that* checkout's corpus copy, so push them from there.

Do **not** work around a failed guard by having agents read `git show <sha>:<path>` instead of the working tree: it is fragile, per-file, and easy to get partially wrong across a large delta (some agents will silently index the stale on-disk copy).

### 3. Iterate sources

In this order: `code → coverage → commits → issues → prs → discussions → wiki`. Skip any source not in `--source` (if specified).

For each source, follow the per-source procedure below. Cursor advances are written *after* each indexer's `apply-fences` succeeds — partial progress is safe.

#### Running indexer agents — capture contract (applies to every source below)

Every "Spawn `<indexer>` … apply fences" step in the per-source procedures runs the same three-beat loop. **Do not deviate:**

1. **Spawn in parallel batches; batch size is a run parameter (default 10).** At the start of a source that maps to multiple areas/units, if the user has not already set a batch size for this run, **ask them how many indexer agents to run in parallel (default 10)** and record the answer for the rest of the session. Then spawn up to that many at a time as **synchronous** (`run_in_background: false`) `Agent` calls in a single message — they run concurrently and each returns a capturable result. Wait for the whole batch, capture + apply each (beats 2–3), then launch the next batch. **Never rely on a background agent's returned result** (it arrives only as an HTML-escaping notification over an empty transcript — uncapturable, beat 2; when the harness backgrounds agents regardless, the self-persisted envelope file in the operational notes below is the capture path) and **never exceed the agreed batch size** (a 30+-area delta fanned out all at once exhausts the session rate limit). Still surface the total scope up front when a delta maps to many areas so the user can narrow it (`--source`, or an explicit subset) — you just no longer process strictly one-at-a-time. The skill remains *interruptible at every cursor boundary*.
2. **Capture each agent's fenced envelope — from its inline result or persisted tool-result JSON, never from a background notification.** A synchronous agent returns its full envelope with literal `<` / `>` / `&`: small results come back **inline** in the tool result (usable directly — write it verbatim to `.build/.agents/kb-refresh-<agent>-<area>.txt`); large results are **persisted by the harness to `.../tool-results/<id>.json`** (the tool result gives the path). For the persisted case, feed that path through the capture helper (one allowlisted call):
   ```bash
   pwsh -NoProfile -File .claude/scripts/extract-agent-output.ps1 <<'EOF'
   {"sourceJson": "<path to tool-results/<id>.json>", "outFile": ".build/.agents/kb-refresh-<agent>-<area>.txt"}
   EOF
   ```
   It reports `hasEnvelope: true` when the file holds a usable envelope. **Never reconstruct an envelope from a background agent's notification/chat text** — that channel HTML-escapes `<`→`&lt;`, `>`→`&gt;`, `&`→`&amp;`, silently corrupting every `<details>` / `<T>` / `<n>` written into the KB, and the background transcript is empty. Synchronous spawns (beat 1) are what make the inline / persisted-path capture available.
3. **Apply, then advance:** `kb-state.ps1 apply-fences` with `{"op":"apply-fences","agentOutputFile":"<outFile>"}`. Advance the source's cursor only after every unit in that source has applied cleanly.

If `extract-agent-output.ps1` returns `hasEnvelope: false`, or `apply-fences` reports `gateFailures`, **stop at that boundary** — surface it, leave the cursor un-advanced, and do not keep spawning.

##### Parallel-batch operational notes (learned from full sweeps)

When batches actually run, these failure modes recur — handle them proactively:

- **Agents write files; the orchestrator applies paths — this is the primary capture path, not a fallback.** The harness may run `Agent` calls in the background even when spawned synchronously, and relaying envelopes through the orchestrator's context does not scale. Point each prompt at its brief and give it only the per-run values (area or group, currentSha, previous cursor, run prefix `kb-refresh-r<MMDD>`, DI-ID block): [`kb-refresh-brief-architect.md`](../../agents/_shared/kb-refresh-brief-architect.md), [`kb-refresh-brief-detector.md`](../../agents/_shared/kb-refresh-brief-detector.md), [`kb-refresh-brief-themes.md`](../../agents/_shared/kb-refresh-brief-themes.md). The briefs carry the envelope framing, the hook placeholders and the shell limits; `kb-historian` has none, so state those in its prompt.
- **No agent re-types an existing KB file.** Architects and theme curators write an edits file, and [`kb-splice-edits.ps1`](../../scripts/kb-splice-edits.ps1) splices it into the file on disk: area indexes run to 320 KB, and re-emitting one is slow and drops text without a sign. Have `kb-historian` do the same for the year page with a small replace script. (2026-12-18.)
- **Normalize + apply the whole batch with [`kb-apply-envelopes.ps1`](../../scripts/kb-apply-envelopes.ps1)**, always with `requireComplete` (a file without its closing marker is still being written: it is reported and left alone, not repaired) and `moveTo` (an applied file leaves the glob's path, so a later batch cannot re-apply it over a hand fix). It repairs the recurring framing drift in place, applies **sequentially**, and fails a file whose applied count differs from its block count. Glob per agent kind; a broad `kb-refresh-*` glob also matches the change lists:
  ```bash
  pwsh -NoProfile -File .claude/scripts/kb-apply-envelopes.ps1 <<'EOF'
  {"glob": ".build/.agents/kb-refresh-r<MMDD>-arch-*.txt", "requireComplete": true, "moveTo": ".build/.agents/kb-refresh-r<MMDD>-applied"}
  EOF
  ```
- **One apply job at a time.** issues / prs / detected-issues patches target shared index files, and audit notes and the deferred queue are shared by every envelope; concurrent applies lose writes silently. To queue a job behind another, wait for the first *process* to exit, not for a line in its output: on 2026-12-18 a waiter matched the first job's "done" line echoed by the second, and two jobs overlapped.
- **Prove nothing was lost before advancing a cursor:** [`kb-verify-applied.ps1`](../../scripts/kb-verify-applied.ps1) ` -AppliedDir <moveTo dir>` compares every applied artifact, patch and audit note with the KB. A hand fix made after an apply shows up as a difference; account for each one.
- **Give each `kb-issue-detector` its own block of DI ids.** Parallel detectors otherwise pick the same "next" id and overwrite each other. Ids have four digits and the highest is close to the limit, so take blocks of about 30 from unused ranges of the index instead of counting up from the maximum.
- **`next_cursor` is safe to use directly — as raw text.** `kb-fetch-github.ps1` normalizes both the `since` input and the `next_cursor` output through `To-IsoString` (script lines 61-70), so the cursor round-trips as `yyyy-MM-ddTHH:mm:ssZ` in the script's JSON output. The old workaround — "compute `max(item.updated_at)` yourself" — is obsolete. But **don't read it back through `ConvertFrom-Json`**: PowerShell's JSON reader turns ISO strings into `DateTime`, which prints locale-formatted (`10/09/2026 19:38:56`) — persist the fetch output to a file and extract the value with a regex on the raw text (`'"next_cursor":\s*"([^"]+)"'`).
- **Run wide-range GitHub fetches in the background — and the apply of their index envelopes too.** A multi-week `prs` / `issues` fetch exceeds the 2-minute foreground timeout, and every index patch rewrites the whole index file, so a few hundred patches take many minutes. Launch both with `run_in_background`; agents can work meanwhile.
- **Reconcile by file list before advancing a cursor or reporting a source done.** Compare the units you spawned against the envelope files you applied (`Glob` `.build/.agents/kb-refresh-<kind>-*.txt` against the area list) — never against a running count in your head. A late-finishing theme agent was once missed this way, and the cursor went out ahead of its content.
- **Sweep for stray outputs before finishing.** Because of the absolute-path issue above, after each batch check `C:\.build\.agents\` (recover any envelope written there into the repo `.build/.agents/`) and remove mangled literal-named files from the repo root before applying / declaring done.
- **Partition the changed files before a parallel detector batch.** Run `kb-map-areas.ps1` with `"owned": true` (every changed file gets exactly one owner; INTERNAL-API / LINQ / CORE lose ties), then [`kb-refresh-inputs.ps1`](../../scripts/kb-refresh-inputs.ps1) ` -Action detector -Groups 'SQL=SQL-AST+SQL-PROVIDER;TLINQ=TESTS-LINQ*2'` to write each group's files, index entries and open issues. Group small areas (up to about 25 files), split a big one with `*<n>`. Overlapping areas then never patch the same `DI-*` entry.
- **Check a new detector entry against the issues filed since the last refresh** (the fetched delta) before applying it: the detector's issue list comes from the old index. (2026-12-18: two "gate without an issue" findings had been filed days earlier.)
- **The detector's reading pass is required** (the brief says so): with "also read the changed hunks" wording most detectors only grepped, and a follow-up reading pass found 24 more items. Its AUDIT-NOTE lists which files got it; send back a detector that skipped source files.
- **Act on what an agent says it did not read or check.** A skipped part of an owned source file goes back to that agent. (2026-12-18: the skipped 490 lines of one file held two wrong claims.)

#### `code` source

The code source compares against `origin/master`, not the local `HEAD`. Local feature branches, WIP commits, and unpushed work do not contribute to the KB delta — the KB tracks merged-to-master state only.

1. Read `cursors.json.code.sha`.
2. If equal to `currentSha` (`origin/master` tip from step 2): skip (no new code on master since last refresh).
3. Otherwise: `git diff --name-status <cursor.sha>..origin/master` → changed file list. Do **not** use `HEAD` here — see step 2's note.
4. Map to areas via path-pattern match against `kb-areas.md` with [`kb-map-areas.ps1`](../../scripts/kb-map-areas.ps1) — it writes one `.build/.agents/kb-refresh-files-<AREA>.txt` change list per area (pass the path to each indexer as `changedFiles`) and reports `unmatched` paths. Surface the unmatched list to the user as `kb-areas.md` extension candidates; don't silently drop it.
   ```bash
   pwsh -NoProfile -File .claude/scripts/kb-map-areas.ps1 <<'EOF'
   {"from": "<cursor.sha>", "to": "origin/master"}
   EOF
   ```
5. Spawn one `kb-architect` per area (several areas of one to five files can share an agent, one envelope each) and one `kb-issue-detector` per group, in batches of the agreed size, each pointed at its brief:
   - `kb-architect`: `mode: "delta"`, area, currentSha, previous cursor, run prefix. For a catch-all area (INTERNAL-API, LINQ, CORE) name its `-owned` list as the files to read in full.
   - `kb-issue-detector`: GROUP, its areas, its DI-ID block, currentSha, previous cursor, run prefix.
   - Apply each batch, then check that every mapped area's INDEX.md carries `last_verified_sha: <currentSha>`.
6. **Prune deferred queue overlap.** A changed file that is in `state/deferred-coverage.json[area].files` leaves the queue when this pass **read** it. One that was only scanned (a test fixture listed by its added test names) stays queued; take those first in the `coverage` source. One `set-deferred-area` call per affected area with the surviving file list.
7. Update `cursors.json.code` to `{sha: currentSha, verified_at: <ISO>}`.

#### `coverage` source

1. Read `state/deferred-coverage.json` via `kb-state.ps1 get-deferred`. If `areas` is empty: skip.
2. Compute the per-area share of the budget. With `B = --coverage-budget` (default 10) and `N` areas with entries, take `ceil(B/N)` files per area in path-sort order, capped by the area's queue size, until `B` is exhausted globally. If `B == 0`, skip the source entirely.
3. For each affected area:
   - Read the existing `areas/<area>/INDEX.md` (path supplied to the agent so it doesn't re-read independently).
   - Spawn `kb-architect` with `mode: "coverage-fill"`, `area: <code>`, `targetFiles: [...]`, `currentSha`, `existingArtifacts: ["areas/<area>/INDEX.md"]`.
   - Capture stdout to `.build/.agents/kb-refresh-coverage-<area>.txt`, run `apply-fences`.
   - The agent's envelope must contain (a) the refreshed `areas/<area>/INDEX.md` artifact and (b) one `=== DEFERRED-COVERAGE-CLEAR: <area> ===` listing every path in `targetFiles`. `apply-fences` removes those from the queue.
4. After all areas processed, re-read the queue and append a one-line summary per area to `audit-log.md` (handled implicitly by `apply-fences` deferred audit entry).

The `coverage` source has **no cursor** — its progress is the queue itself shrinking. The skill stops when the budget is spent or the queue is empty, whichever comes first.

- **Same-area coverage-fill runs are strictly sequential**, and run after that area's `code` envelope is applied. The helper splices into the file on disk, so two pending envelopes for one area overwrite each other. Parallelize across areas, never within one.
- **Queued files are often re-visits, not new coverage.** A code-delta architect defers files it didn't read, but most were already counted in `coverage_tier_2` by an earlier build — so the "numerator rises by the cleared count" rule saturates (a TESTS-LINQ drain hit `700/700` with 143 files still queued). When the numerator already equals the denominator, tell the agent to leave the count unchanged, never inflate the denominator to make room, and label the batch's Coverage bullets as re-visits. Raising the denominator is correct only for files genuinely new to the area (a newly mapped path, files added by the delta).

#### `commits` source

The commit history mirrored into `history/by-year/*.md` and `history/decisions/*.md` is master-only — feature branches and unreleased work are not indexed.

1. Read `cursors.json.commits.sha`.
2. `kb-fetch-commits.ps1` with `since: <cursor.sha>`, `until: <currentSha>` (the `origin/master` tip from step 2 — do **not** use `HEAD`).
3. If `fetched: 0`: skip.
4. Group commits by year. For each year:
   - Spawn `kb-historian` with `mode: "history-by-year"`, that year's commit list, `currentSha`.
   - Apply fences (this *appends* to the year's existing file — the agent reads the existing artifact via `existingArtifacts` and merges).
5. Spawn `kb-historian` with `mode: "history-decisions"` and the full delta commit list (decision detection over new commits only).
6. Apply fences.
7. Update `cursors.json.commits` to `{sha: <last commit SHA processed>, year_done_through: <last year touched>}`.

#### `issues` / `prs` / `discussions` source (each handled the same way)

1. Read `cursors.json.<source>.updated_at`.
2. `kb-fetch-github.ps1` with `source: <x>`, `since: <cursor>`.
3. If `fetched: 0`: skip.
4. If `status == "rate-limited"`: append to `audit-log.md`, surface the reset time to the user, stop.
5. `issues` / `prs`: run [`kb-github-envelope.ps1`](../../scripts/kb-github-envelope.ps1) (no agent): `-Source <x> -FetchFile <fetch> -OutFile .build/.agents/<P>-gh-<x>.txt -DeltaFile .build/.agents/<P>-delta-<x>.json`. Known items keep their area. On exit 2 classify the listed new issues and run again with `-AreaMap '<id>=<AREA>,…'`. `discussions`: spawn `kb-github-curator` with `mode: "github-indexes"` and the fetched data.
6. Apply fences (this emits one INDEX-PATCH per item).
   - **`prs` only: re-tag the GLOBAL ones by their diff.** The curator's label / body-path / title rules leave most linq2db PRs in GLOBAL (2026-12-06: 1,362 of 2,805). Run [`kb-tag-pr-areas.ps1`](../../scripts/kb-tag-pr-areas.ps1) with `{"outFile": ".build/.agents/kb-refresh-r<MMDD>-prtags.txt", "ids": [<the fetched PR ids>]}` — it reads each PR's changed files and emits `update` patches on `area` — then apply that envelope before step 7, so the theme pass sees the real areas.
7. Once both index envelopes and the PR tags are applied, write the theme inputs: `kb-refresh-inputs.ps1 -Action themes -Prefix <P> -Delta <delta-issues>,<delta-prs>`. It lists the affected areas: those with a new or changed item, and those whose `issues.md` cites an item that changed state. Label and milestone touches don't count.
8. Spawn `kb-github-curator` with `mode: "github-themes"` per affected area, small areas grouped, pointed at [`kb-refresh-brief-themes.md`](../../agents/_shared/kb-refresh-brief-themes.md); use `sonnet` for an area with more than about 15 changed items. The brief keeps every existing citation, corrects each stated state from the index and leaves `## Stats` to the helper.
9. **Compare before applying** with [`kb-theme-ref-diff.ps1`](../../scripts/kb-theme-ref-diff.ps1): `{"areas": ["LINQ", …], "pattern": ".build/.agents/<P>-theme-{0}.txt"}`. Explain every dropped reference (a number that stood only in the old `## Stats` is fine) and fix or explain every `staleStates[]` hit (a dated history note can match). Then apply, in a separate step, so a bad regeneration can still be rejected.
10. Update `cursors.json.<source>.updated_at` to `next_cursor` from the fetch result.

#### `wiki` source

1. Read `cursors.json.wiki.sha`.
2. `kb-fetch-wiki.ps1` with `since: <cursor>`.
3. If `status == "unreachable"`: append to `audit-log.md`, skip without erroring.
4. If `changed_files` is empty: skip.
5. Spawn `kb-github-curator` with `mode: "wiki-mirror"` and the changed/added/deleted file lists.
6. Apply fences. Note: deleted files need explicit removal — the skill applies `Bash rm` for each entry in `deleted_files` (only inside `github/wiki/`).
7. Update `cursors.json.wiki.sha`.

### 4. Random citation audit

Unless `--skip-audit`:

```bash
pwsh -NoProfile -File .claude/scripts/kb-audit-citations.ps1 <<'EOF'
{"k": 5}
EOF
```

For each `verdict: stale` or `verdict: deleted` entry in the result:

1. Demote that file's `confidence` by one step (`high → medium → low`). Use `Edit` on the frontmatter.
2. Append a `## <ISO> — confidence demotion` entry to `audit-log.md` with the file path and `miss_details`.

Demoted files are not auto-rebuilt by this skill — that's a manual call (`/kb-build --force <step>` if needed). The demotion is the signal.

### 5. Append refresh summary

```bash
pwsh -NoProfile -File .claude/scripts/kb-state.ps1 <<'EOF'
{"op": "append-audit", "event": "kb-refresh", "lines": [
  "code: <delta count> files re-scanned",
  "commits: <fetched> new",
  "issues: <fetched> updated, prs: <N>, discussions: <N>",
  "wiki: <changed>/<added>/<deleted>",
  "audit: <files_audited> sampled, <files_stale> demoted"
]}
EOF
```

Then, **only when this run iterated every source** (no `--source` filter, no stop at a boundary), stamp the run time — it is what `/chores` reads as "last refreshed", since the per-source cursors are data high-water marks and a quiet source (e.g. `discussions`) never advances them:

```bash
pwsh -NoProfile -File .claude/scripts/kb-state.ps1 <<'EOF'
{"op": "mark-refreshed"}
EOF
```

### 6. Print summary to user

A compact table:

```
| Source       | Delta | Cursor advanced to        |
|--------------|-------|---------------------------|
| code         | 12    | <sha>                     |
| coverage     | 8 drained / 134 remaining | (no cursor)   |
| commits      | 47    | <sha>                     |
| issues       | 8     | 2026-04-25T...            |
| prs          | 5     | 2026-04-25T...            |
| discussions  | 0     | (unchanged)               |
| wiki         | 2     | <sha>                     |
| audit        | 5/5 sampled, 1 demoted | n/a       |
```

Plus any rate-limit / unreachable warnings collected during the run.

## Failure modes

- **Cursor file corrupt**: `kb-state.ps1` errors out; the skill surfaces the path and suggests `git restore .claude/knowledge-base/state/cursors.json`.
- **Fetch script returns rate-limited**: skill appends to audit log, surfaces reset time, stops cleanly. Cursors not advanced for that source.
- **Indexer emits invalid envelope**: `apply-fences` reports `gateFailures`; skill stops at that source's boundary, surfaces failures, leaves cursor un-advanced.
- **A delta touches a file in a path not classified by any area**: `kb-architect` emits an `=== UNCLASSIFIED-FILE ===`; the skill surfaces it and asks the user to extend `kb-areas.md`.
- **Working tree behind / diverged from `origin/master`**: step 2's `git merge-base --is-ancestor <currentSha> HEAD` guard fails; **self-recover before spawning any agent** — if the tree is clean, `git merge origin/master --no-edit` into the current branch and re-check the guard (leave the merge unpushed); only stop and ask the user if the merge conflicts or the tree was dirty. Do not proceed by reading `git show <sha>:<path>` in the agents — that indexes a mix of correct and stale source.
- **Agent output can't be captured**: `extract-agent-output.ps1` returns `hasEnvelope: false` — usually because the agent was spawned in the **background** (only the HTML-escaped notification exists and the transcript is empty) or the wrong `tool-results/<id>.json` was passed. Stop at that boundary and re-run the agent **synchronously**; never reconstruct the envelope by hand from notification text (it corrupts `<`/`>`/`&`).

## Do not

- Modify the `.claude/docs/kb-*.md` reference files. Those are hand-maintained, not generated.
- Advance a cursor past content that wasn't successfully applied. Any partial-write must leave the cursor at the last successful boundary.
- Skip the audit silently. If `--skip-audit` is set, surface that the audit was skipped in the final summary.
- Auto-rebuild stale files. Demotion is the signal; rebuilding is the user's call.
