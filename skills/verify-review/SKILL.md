---
name: verify-review
description: Re-verify prior `/review-pr` findings on a linq2db PR at current HEAD — reruns code-reviewer and baselines-reviewer in verify mode, flips checkboxes, resolves fixed threads, posts a draft review for the rest or saves state for `/verify-review resume <n>`. GitHub writes are user-confirmed.
---

# verify-review

User-triggered follow-up workflow after the PR author has addressed findings from a prior `/review-pr`. Invoke as `/verify-review <ref>`.

Shared reference material:

- **Review orchestration** (shared skeleton with `/review-pr`): `.claude/docs/review-orchestration.md`
- **Review conventions**: `.claude/docs/review-conventions.md`
- **GitHub review API**: `.claude/docs/github-review-api.md`
- **PR context prep**: `.claude/docs/pr-context-prep.md`
- **Baselines repo layout**: `.claude/docs/baselines-repo-layout.md`
- **PR reference resolver**: `.claude/docs/pr-resolver.md`
- **API surface classification**: `.claude/docs/api-surface-classification.md`
- **Review posting**: `.claude/docs/review-posting.md`

## When to run

Only when the user explicitly invokes `/verify-review`. Do not run it opportunistically after a PR push.

`/verify-review resume <n>` picks up a verification a previous session saved with the mode-choice gate's `save-for-later` option — it re-enters at the preview instead of re-running the verify pass. Contract, state-file location and the HEAD-staleness validation: [`review-orchestration.md`](../../docs/review-orchestration.md) → **Resuming a saved review**.

## Steps

Permission-prompt discipline, PR resolution, context loading, subagent spawning, API classification, posting, and the command-usage audit closing step are defined once in [`review-orchestration.md`](../../docs/review-orchestration.md). This skill layers `verify`-mode specifics on top: collecting **prior reviews** and **prior findings** (steps 2–3), the **per-finding action table** (step 7), and the **in-place edits** via `apply-verify-writes.ps1` (step 9).

### 1. Resolve the target PR

Per `review-orchestration.md` → **Resolving the target PR**.

### 2. Collect all prior reviews on the PR

Load PR context per `review-orchestration.md` → **Loading PR context**. The one `pr-context.ps1` call returns `reviews`, `reviewComments`, `issueComments`, `currentUser`, and `reviewThreads[]` — each entry shaped `{ threadId, isResolved, resolvedBy, firstCommentId }`, where `resolvedBy` is the GitHub login of the user who resolved the thread or `null` when the thread is open. The audit logic in step 2b reads `resolvedBy` directly (string compare against `currentUser`), no further GraphQL needed. **No separate `gh api graphql` call** — the mapping is already in-hand. Read it through `pr-context.ps1 -From .build/.agents/pr<n>-context.json -AuditSummary` ([`pr-context-prep.md`](../../docs/pr-context-prep.md) → *Context load*) rather than projecting the JSON by hand. When your earlier rounds audited the other reviewers' bodies, add `-NewBodiesOnly`. Leave it off when the last own review records no audit of them (a goal-check-only round, "NO FULL REVIEW YET").

Reviews authored by `currentUser` are the only ones whose **bodies + line/file comments are parsed for prior findings** (step 3) — those use the structured `BLK001` / `MIN014` / etc. IDs we own.

Reviews and threads authored by **other users** (bots + humans) are not parsed for IDs, but are **still audited** in step 2b. Specifically, audit:

- Every open thread that is not `resolvedBy == currentUser`.
- Every closed thread `resolvedBy != currentUser` — the closure may have been premature.

Each kept review already carries its `review_id` in the `id` field of the listing response — record it; step 7 needs it to target a `PUT` at the right review.

Build an in-memory lookup `{ comment_id → { threadId, isResolved } }` by matching each `reviewComments[*].id` against `reviewThreads[*].firstCommentId`.

**A prior review of your own that is still `PENDING` (`submitted_at: null`) is replaced, not edited.** Nobody has seen it, and neither write path below works on it: step 9's body `PUT` submits the stale draft ([`review-posting.md`](../../docs/review-posting.md) → *Editing a pending review's body via the API submits it*), and step 10 cannot post a second draft while it exists — GitHub allows one pending review per user per PR. Re-verify its findings at the new head as usual, then, with the user's go-ahead, `DELETE` it and post one replacement draft holding only what is still actual. Its IDs were never public, so number the replacement from 1. (#5987)

**A submitted review of your own with an empty body lost it at submit time.** Its line comments are on the PR, but its body-section findings, audit and baselines section are not, and step 3 has nothing to parse there ([`review-posting.md`](../../docs/review-posting.md) → *Submitting the draft when the user asks*). `-AuditSummary` shows it as `bodyChars: 0` on an `own` review that is not `PENDING`. Recover the body from the saved manifest (`.build/.agents/pr<n>-manifest.ps1` / `pr<n>-verify-manifest*.ps1`), take its body findings as prior findings with no checkbox to flip, and ask whether the new draft re-includes the lost sections. (#5943)

A plain approval is not that case: an `APPROVED` review, or one `DISMISSED` by a later push, with `bodyChars: 0`, no own line comments and no saved manifest never had a body — count it as zero own findings and move on. (#6069)

### 2b. Audit prior reviewer claims (bot + human)

Run the same audit pass as [`/review-pr` step 2b](../review-pr/SKILL.md). Scope is both surfaces from **other** authors (bot + human): every thread in `reviewThreads[]` not `resolvedBy == currentUser` (open + closed-by-others), **and** every discrete claim in the `body` of any `reviews[]` entry whose `user != currentUser` not already covered by one of that review's threads. Classify each as **Fixed at HEAD** / **Inaccurate at HEAD** / **Still actual**, surface every verdict in the `## Prior-review audit` section of the new draft review's body, then disposition the **thread** items per the same table (body-summary claims have no thread to mutate — the audit line is their disposition; Still-actual ones also feed the finding stream):

- Fixed / Inaccurate → reply + resolve (`{ resolve: true }` in the `post-pr-thread-replies.ps1` manifest).
- Still actual + resolved-by-other → reply + unresolve (`{ unresolve: true }`).
- Still actual + open → leave open, feed into the regular finding stream.

Apply the per-rule classification calibration (rules 1, 4, 5 of `code-reviewer.md`, rule 6 in `docs/review-rubric/rubric-tests.md`) only to **LLM-reviewer** threads — those are the rules external bots most often outpace the subagent on. For human-reviewer threads, re-verify the concern factually against HEAD without applying bot-specific patterns.

**Same review-quality-signal capture applies.** When step 2b here classifies a thread as Still actual AND the corresponding concern is not present in `code-reviewer`'s `findings[]` for the verify run, append one JSON-line entry to `.build/.agents/review-quality-signal.jsonl` per the schema in `/review-pr` SKILL step 2b. The verify pass and the initial pass write to the same log.

### 3. Parse prior findings

Per `.claude/docs/review-conventions.md` → **ID-continuation floor**: regex-match IDs across every prior review body and every review comment body authored by the current user. For each match, record:

```
{
  id: "BLK001",
  severity: "BLK",
  number: 1,
  location: {
    kind: "body" | "line" | "file",
    review_id: <int>,          # for kind=body
    comment_id: <int>,         # for kind=line|file
    thread_id: <string>,       # for kind=line (from the thread map above)
    path: "<file>",            # for kind=line|file
    line: <int>                # for kind=line only
  },
  original_text: "<paragraph/line containing the ID>",
  checkbox: " " | "x" | "~"           # for kind=body only
}
```

Dedup by ID — if the same ID appears in multiple places, keep the most recent location. Compute the **ID-continuation floor** per severity: `max(number) + 1`, or `1` when no prior matches.

**Run [`prior-findings.ps1`](../../scripts/prior-findings.ps1) for this step — don't build it by hand.** `pwsh -NoProfile -File .claude/scripts/prior-findings.ps1 -Pr <n>` reads the context file step 2 saved and writes `.build/.agents/pr<n>-prior-findings.json`: every finding in the shape above (plus `node_id`, thread state and the author's `replies`, matched by `in_reply_to_id`), `alsoAt` for the earlier locations, `unnumbered` for our out-of-scope line comments, `openNotes` for unchecked notes, `authorComments` since our latest review, `pendingOwnReview`, and `idFloor`. Hand that file to `code-reviewer` as the prior findings list. A context file from before `in_reply_to_id` is refused with the re-run command. (#5987: the parse was rebuilt as an ad-hoc script in each of two rounds, and the path-and-line reply matching it used broke across rounds.)

**Zero own findings** (only other authors reviewed): the run reduces to the step-2b audit. When HEAD equals that review's `commit_id`, skip the step-5 subagents — each verdict is about the claim's accuracy, not fixed-or-not — and walk each audited claim interactively.

**`currentUser` is the PR author.** `resolvedBy == currentUser` then means *self-resolved*, not *reviewer-verified*: list those threads with the commit that resolved each rather than dropping them silently. With no own findings, skip `code-reviewer`; defer `baselines-reviewer` while a CI run is rewriting the baselines branch. Report the audit in chat — posting it (a PR comment, never a review) is opt-in. (#5959)

### 4. Prepare change summary and baselines state

Execute the **Change summary** and **Baselines clone setup** sections of `.claude/docs/pr-context-prep.md` against the current PR HEAD. Per the project decision, baselines grouping is rerun from scratch in verify mode — do not try to diff incrementally against a prior baselines review.

**Also re-read the branch's work plan** at `.claude/plans/<key>/plan.md` (`<key>` = `headRefName` with `/` → `-`), per [`review-pr/SKILL.md`](../review-pr/SKILL.md) step 3e. Re-read it rather than reusing the initial review's copy: `P10` and `P11` are exactly what the author updates between rounds, and a trade-off adjudicated after round 1 is the most common reason a prior finding should now come back `fixed` rather than `still_actual`. A prior finding whose subject now appears in `P10` **with a reason** is adjudicated, not outstanding — record it as such and say which `P10` entry settled it. An absent plan is normal and changes nothing.

### 5. Spawn subagents in `verify` mode (parallel)

Per `review-orchestration.md` → **Spawning the subagents in parallel**. This skill adds only `verify`-mode specifics on top of the common briefing:

**Refresh the diff cache before spawning (verify-mode only).** A prior `/review-pr` run leaves a `writeDir` cache populated at *that* run's HEAD. Re-run `diff-reader.ps1` for all changed files at current HEAD first, so a subagent whose own `diff-reader` call is denied (background runs can't surface a permission prompt) falls back to a *fresh* cache rather than the stale prior-run one — a stale cache produces false line-level findings (a dropped-then-readded comment surfaced as a NIT on PR #5639). Pairs with the live-blob cross-check in `pr-context-prep.md` → *Cache freshness*. Set `outFile` in that manifest: the refresh needs only the files on disk, and without it the per-file JSON lands in your context. `files` is a plain string array: write the manifest to `.build/.agents/pr<n>-diff-refresh-manifest.json` and pass `-ManifestFile`. (#6069)

**Also cache the delta since the last own review.** The refresh above diffs against `master`, but a verify round is about what changed since the latest own review's `commit_id` (`latestOwnRound.commit_id` in the prior-findings file — a review's `commit_id`, or for a round posted as a PR comment the PR commit inferred from its time). Run `diff-reader.ps1` a second time with `baseRef` set to that SHA, the same `files`, `writeDir: <writeDir>/_since` and its own `outFile`, and brief `<writeDir>/_since/_diff/` as the round's delta. Without it the subagent re-runs `git diff <commit_id> <head>` itself (#5991 round 4: twice).

**A small test-only delta is verified directly.** Two conditions must hold: the PR's product diff has the same `+` / `-` lines as the one the last own round reviewed, and the delta since then is tests only, roughly ≤ 100 lines. Check the first by comparing `git diff -w <merge-base> <commit_id> -- Source` with the same diff at HEAD. When only the context lines, `index` / `@@` lines or indentation differ, master changed the code around the fix: also read `git diff <old-merge-base> <new-merge-base>` for those files and check that the fix still holds there (#6282 round 3: #6285 de-indented and reworked the block around an unchanged fix). When both hold, read the delta yourself and run `test-diff-sweep.ps1 -Repo . -Ref origin/pr/<n> -Base <commit_id>` instead of spawning `code-reviewer`. Steps 6–12 still apply. When the last own round pushed a product commit itself, that commit was never reviewed: compare against the review before it, and run `code-reviewer` on the fix (#6343 round 3: `c315305ad`, written in round 2, regressed result-selector queries). (#6282 round 2: 60 test lines after a byte-identical product diff; the sweep found the round's only finding.) When master was merged into the branch since that round, also pass `-Path <file>` for each test file the PR's own commits changed, one run per file. Without it, the sweep also covers master's test churn (#6111 round 6: 868 KB). On a stacked PR, compare `git diff $(git merge-base <commit_id> origin/<base>) <commit_id>` with `git diff origin/<base> HEAD`, ignoring `index` / `@@` lines. A `+` line that disappeared because the base deleted or rewrote its region is not an author change: confirm with `git grep <symbol> origin/<base>` before counting it as delta (#6133: an override left with a class the parent PR removed).

**A small docs-only delta is verified directly too.** When the PR's own commits since the last own review change only Markdown, roughly ≤ 100 lines, read the delta yourself and check each changed statement against the code on `master`, quoted messages word for word, instead of spawning `code-reviewer`. Also check whether master changes merged since that review affect what the text describes. Steps 6–12 still apply. (#6488: five changed lines in an article.)

**Comments and XML remarks count as docs, not as a changed product line.** A delta that changes tests, Markdown and source comments or XML remarks, but no executable product line, may use the two shortcuts above together: check that `git diff <commit_id> <head> -- Source` has only `//` and `///` lines, limited to the PR's own commits when master was merged in. Check each changed statement against the code, and search for other statements of the same rule that were left unchanged. Run `code-reviewer` anyway when the review queue's note asks for the whole mechanism to be reviewed again. (#6448: 128 test lines, a docs page and three comment lines matched neither shortcut.)

**A changed product line always gets `code-reviewer`, however small the delta.** That includes a commit that only answers your own findings: brief the pass to verify the fix and to review the PR diff afresh. (#6343: a +17/−15 commit fixed MIN001 and made four query shapes regress from master, two of them with silently wrong data. Another reviewer's re-check of that fix found nothing; the full pass found it.)

**The shortcut replaces `code-reviewer` only, and the report says so.** The step-2b audit and `baselines-reviewer` still run. The report calls the round a check of the delta, not a review of the PR, and lists what was not re-read: the rest of the PR diff, and how newly merged master code interacts with it. (#6111 round 7: both passes were skipped without a word and the PR was reported clean; the user had to ask why the review was so fast.)

**The head moved during the round: repeat the cheap checks on the new head before reusing any result.** For each push by the author, run `test-diff-sweep.ps1 -Repo . -Ref origin/pr/<n> -Base <previous head>` and read the fast checks with `gh pr checks <n>` (`Layout sweep` takes under a minute). The job log of a red `Layout sweep` doesn't name the lines; the annotations do: `gh api repos/linq2db/linq2db/check-runs/<job id>/annotations`. (#6581 round 14: the head moved three times. The sweep ran only on the first range, and the red `Layout sweep` of the last push was found right before posting.) When the push changes product lines, also resume the round's `code-reviewer` with `SendMessage` and brief it with only the new range (`<previous head>..<new head>`, cached by `diff-reader.ps1` into its own `writeDir`) before posting. It still has the context, so this is much cheaper than a new pass. (#6430 round 9: under three minutes for two commits that had fixed two of the three drafted findings.)

- **`code-reviewer`:** `mode: verify`; **prior findings list** (the full parsed structure from step 3); **`rubricModules`** — write the changed paths at current HEAD (the `nameStatus` paths, the same files the cache refresh above covers) **one per line** to `.build/.agents/pr<n>/rubric-paths.txt`, run `pwsh -NoProfile -File .claude/scripts/review-rubric-modules.ps1 -PathsFile .build/.agents/pr<n>/rubric-paths.txt`, and brief its `modules` field, even when it is `[]`. The subagent returns `prior_finding_status` (fixed / still_actual / partial), plus fresh `findings` for `partial` cases and any genuinely new issues, plus `api_changes`.
- **`baselines-reviewer`:** `mode: verify`. A prior round whose baselines pass was skipped left the delta **unreviewed**: never brief this one with "skipped by the user" or "same files as round N, do not investigate". Run it, or record the delta as outstanding ([`review-pr/SKILL.md`](../review-pr/SKILL.md) step 4 → *A skipped pass is "not reviewed", never "settled"*).

### 6. Apply API-surface classification

Per `review-orchestration.md` → **Classifying public-API surface changes**, against the fresh `api_changes` (not the prior one). Produces the new set of notes and any fresh BLK findings.

### 6b. Load the finding-handling rules

Same as [`/review-pr` step 7a](../review-pr/SKILL.md), and on `/verify-review resume <n>` before the preview: `Grep` with `pattern: ^\*\*.+?\*\*`, `path: .claude/docs/acting-on-findings.md`, `output_mode: content`, `-o: true`, then `Read` the paragraph of each rule that fits an item. Do the same with `.claude/docs/evidence-discipline.md` before building the first probe or mutant.

A probe that runs queries on CI builds goes through `.claude/scripts/ci-lib-probe.ps1`, with the libraries from `ci-linq2db-lib.ps1`: it loads the drivers, creates the file databases and compares the builds. Write only the C# file with the queries. (#6695: a driver loader was written by hand half an hour after the script had landed.)

### 7. Plan the updates

**A finding that says "do it the way X does" is `fixed` only when the code goes through X**, not when it copies what X does. Open X's entry point and check that the new code calls it. A parallel copy is `partial`: the follow-up names the API to use. (#6652 MIN002 asked to load a keyword list "as `ReservedWords.cs` does"; the author copied the read loop into the builder, the round marked it fixed, and the maintainer reopened it as MIN003 just before approval.)

For each prior finding, pick the update action based on `status` × `location.kind`:

| status       | location.kind | Action |
|--------------|---------------|--------|
| fixed        | body          | Edit the prior review body via `PUT` (see github-review-api): flip `[ ]` → `[x]` on that finding's line. |
| fixed        | line          | `PATCH` the comment body: append `\n\n— ✓ Fixed in <head_sha_short>`. Offer to resolve the thread (per-thread confirmation, batched in step 8). Only for a finding first found fixed in **this** round: one fixed and resolved in an earlier round keeps its body, since the annotation would name the wrong commit (#6014 round 4). Also skip it, on a line or file comment, when the thread is already resolved and the author's reply names the fixing commit: the annotation adds nothing. List the skipped IDs in the report (#6553). |
| fixed        | file          | `PATCH` the comment body with the same fixed annotation, under the same this-round-only rule. (File-subject threads don't have a GraphQL resolve equivalent — leave as-is.) |
| still_actual | any           | No-op. Listed in the new draft review's verification header for reviewer visibility. |
| partial      | body          | Edit the prior review body: flip `[ ]` → `[~]`. Also post a fresh follow-up finding in the new draft review, referencing the original ID. |
| partial      | line          | Add an entry to the new draft review's `replyComments[]` with `inReplyTo` set to the existing comment's GraphQL node ID and a body that quotes the original and explains the residual concern. The wrapper attaches it via `addPullRequestReviewComment` scoped to the new pending review, so the reply stays hidden until the user submits the draft (do **not** use the `/replies` REST endpoint — it posts immediately, outside the draft, which breaks the "preview before submit" flow). |
| partial      | file          | Post a fresh file-level comment in the new draft review, referencing the original ID. |
| any          | issue-comment | No in-place edit: the round was posted as a PR comment, and `apply-verify-writes.ps1` edits reviews only. Report the status in this round's text — `[x]` under Fixed, a follow-up finding for a partial. |

Edit-in-place of prior review bodies uses GitHub's `PUT` endpoint — see `.claude/docs/github-review-api.md`. A checkbox flip is a `checkboxFlips[]` entry in step 9: the script fetches the body, flips the finding's checkbox and PUTs it, so you never rebuild the body yourself.

### 7b. Out-of-scope disposition gate

When the verify-mode `code-reviewer` returned a non-empty `out_of_scope_observations[]`, run the per-observation **promote / create-tracking-issue / leave-as-is** gate exactly as [`/review-pr` step 7b](../review-pr/SKILL.md) — present and disposition the observations **one-by-one** (one prompt per observation), resolving each before the next; do **not** merge them into a single batched questionnaire unless the user explicitly asks (per `review-orchestration.md` → **interactive mode**, the *never-merge-without-request* rule). The user decides each one before the preview. Promoted observations become fresh findings in the new draft review (numbered from the step-3 floor); tracked ones get a `/create-issue` filing and a `— tracked as #<n>` suffix; leave-as-is ones render in the new review's `## Out-of-scope observations` section. Skip when the array is empty.

### 8. Preview, then run the mode-choice gate

Print a single plan preview that includes:

- All planned in-place edits (body PUTs, comment PATCHes) grouped by review
- All planned thread mutations (resolve for Fixed/Inaccurate; **unresolve** for Still-actual + resolved-by-other)
- Count of partial-fix follow-ups and genuinely new findings
- Count of out-of-scope observations from the verify-mode `code-reviewer` run
- Compact baselines grouping summary
- Any `compressionFeedback[]` entries from `baselines-reviewer` — present as **"Proposed follow-up improvements to `baselines-diff.ps1`'s normaliser"**, one short bullet per entry; not part of the verification output itself

Then run the **mode-choice gate** defined in [`review-orchestration.md`](../../docs/review-orchestration.md) → **Mode-choice gate**. Verify-mode specifics:

- On `interactive` (default): walk every reviewable item (partial-fix follow-ups, new findings, out-of-scope observations, baselines anomalies, audited threads) per the orchestration doc's order, with per-item `fix | reject | accept-for-post`. Items accepted for post accumulate into the final draft review; in-place edits run after the walk completes.
- On `submit-all`: post the new draft review via `post-pr-review.ps1`, run the step-2b thread-disposition bundle through `post-pr-thread-replies.ps1`, and run `apply-verify-writes.ps1` for prior-review in-place edits (step 9 below). One preview, one approval, all writes go.
- On `save-for-later`: write the state file per the orchestration doc → **save-for-later mode** and stop. `skill: "verify-review"`, `mode: "verify"`, and the planned in-place edits from step 7 carried alongside the findings so the resuming session still has them — they are this skill's half of the outcome and are lost if only `findings[]` is saved. Print the absolute path back with the counts. No GitHub write.
- On `cancel`: exit without writes.

### 9. Apply in-place edits

**Check the step-10 manifest first.** When this round also posts a review, write its manifest and run `post-pr-review.ps1 -ManifestScript <path> -CheckOnly` before this step. A bad line anchor otherwise stops the review after the threads are already resolved. (#6430 round 9)

All three kinds of write — body PUTs, comment PATCHes, thread resolves — go through a single call to `.claude/scripts/apply-verify-writes.ps1`. One pwsh invocation, one allowlist rule, one permission prompt, regardless of how many writes the plan carries. The script handles fan-out parallelism internally.

```
pwsh -NoProfile -File .claude/scripts/apply-verify-writes.ps1 <<'EOF'
{
  "pr": <n>,
  "appendNote": "— ✓ Fixed in <head_sha_short>",
  "commentPatches": [<comment_id>, <comment_id>, ...],
  "threadResolves": [
    { "threadId": "PRRT_...", "label": "MIN001" }
  ],
  "checkboxFlips": [
    { "reviewId": <review_id>, "findingId": "MIN007", "mark": "x" }
  ]
}
EOF
```

From the PowerShell tool, `Write` the manifest to `.build/.agents/pr<n>-verify-writes.json` and pass `-ManifestFile <path>`: piping it on stdin there reaches the script empty ("no manifest JSON on stdin"). (#6448)

Manifest rules:

- `commentPatches[]` entries may be bare integers (use top-level `appendNote`) or `{ commentId, appendNote }` (per-entry override — rarely needed). The script fetches the current comment body, appends `\n\n<appendNote>`, and `PATCH`es. Idempotent: if the note already appears in the body the write is skipped.
- `threadResolves[]` entries may be bare strings or `{ threadId, label }`. `label` surfaces in the output so per-finding pass/fail is identifiable.
- `checkboxFlips[]` covers the step-7 body rows: `mark` is `x` for fixed and `~` for partial. The script requires `- [ ] **<findingId>**` (a review's body) or `- [ ] <findingId>` (a verification body) to occur exactly once at a line start in the current body, sends one PUT per review, and skips a box that already carries the mark. With `mark: "x"` and no open box it ticks a `- [~]` box, so a finding an earlier round left partial is flipped the same way. For an unnumbered item (a review note such as merge order or the title), pass `item` instead of `findingId`: the start of its text without the bold markers.
- `reviewBodyEdits[]` (`{ reviewId, newBody }`, a **full new body**) is only for a body edit that is not a checkbox flip. A review can appear in one of the two arrays, not both.

The script exits 0 on full success, 2 when at least one item failed (per-item `ok: false` in the JSON output). On failure, report which items failed and stop — do not attempt rollback (these are human-reviewable state changes; partial progress is preferable to silently losing work).

### 10. Post the new draft review

Only if there is anything to post (partial-fix follow-ups, fresh findings, fresh baselines grouping that differs meaningfully from the prior review, or a verification header the user wants visible). If the plan is purely "edit in place, nothing new", skip this step.

**Posting mechanics are defined in [`.claude/docs/review-posting.md`](../../docs/review-posting.md)** — manifest-script format, invocation, manifest-to-finding mapping, verify semantics, heredoc caveats, and the stdout reporting shape. The skill's job here is to supply the per-review content that fills the manifest template.

Per-review content for this skill:

- **Manifest path:** `.build/.agents/pr<n>-verify-manifest.ps1`.
- **`body` here-string:** the verification-update body using the template below.
- **`lineComments[]`:** every new finding with both `file` and `line`.
- **`fileComments[]`:** every new finding with `file` but no `line`.
- **`replyComments[]`:** partial-fix follow-ups from step 7. Each entry's `inReplyTo` is the GraphQL node ID of the existing review comment being replied to. Pull the node ID from the prior-comment data loaded in step 2; do **not** use the integer REST id (the GraphQL mutation rejects it).

Verification-update body template:

```
## Verification update — <date>, against HEAD <short_sha>

## Prior-review audit
<!-- step-2b audit of OTHER authors' threads + review-body summaries; omit when none.
     One line per item: **<verdict>** · <author> — <claim> per review-conventions.md. -->

### Fixed
- [x] BLK001 — <short title>
- [x] MAJ003 — <short title>

### Still actual
- [ ] MAJ002 — <short title>   (original: review #<review_id>)

### Partially / incorrectly fixed
- [ ] MIN007 — <short title>   (original: review #<review_id>; follow-up: MIN008 below)

### New findings
<severity-grouped entries — body structure per .claude/docs/review-conventions.md>

## Baselines
<!-- render per `/review-pr` → step 7 → **Baselines section rendering**:
     header with baselineReview URL + compare link, per-entry file links,
     sample diffs inside <details> for modified entries. -->
<from baselines-reviewer output>
```

### 11. Report

The wrapper's stdout block is covered in [`review-posting.md`](../../docs/review-posting.md) → **Reporting back to the user**. In addition to those fields, this skill also surfaces its own in-place-edit work:

- Count of body PUTs, comment PATCHes, and threads resolved in step 9
- Any step-9 writes that failed (those need retry)

### 12. Offer command-usage audit

Per `review-orchestration.md` → **Command-usage audit (closing step)**.

## Don'ts

- **Never submit** the new review — omit `event`.
- **Never resolve a thread** without explicit per-thread user approval in step 8.
- **Never delete** a prior review or comment. Only `PUT` / `PATCH`. The one exception is your own still-`PENDING` draft, which step 2 replaces.
- Do not edit reviews authored by other users.
- Do not edit any source file or push anything.
- Do not skip the batched confirmation in step 8 — one preview, one approval, then all writes in order.
- **Don't act on a prior-review out-of-scope observation as a fixable defect without confirming its premise against current source.** OOS observations carry no severity and are often hedged ("if X holds…") — lower confidence than findings. Before fixing one (especially on a user "fix it" request), verify its load-bearing claim at HEAD; a "dead"-code OOS may be live, a "wrong default" OOS may already be correct. Same discipline as `agent-rules.md` → *Issue-proposed fix details are written from memory*. (Surfaced on PR #5639: a "dead" copy ctor was live — it backs every record `with` — and a "wrong default" was already correct.)
