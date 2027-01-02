## Posting a PR review via the wrapper

Shared posting mechanics for `/review-pr` and `/verify-review`. Every review — initial or follow-up — goes through `post-pr-review.ps1` via one `-ManifestScript <path>` Bash call. The skill's step that references this doc supplies the per-review body template; everything else on this page is constant.

### Manifest format — one pwsh file, here-string bodies

Write exactly **one** file to disk: `.build/.agents/pr<n>-manifest.ps1` (for `/review-pr`) or `.build/.agents/pr<n>-verify-manifest.ps1` (for `/verify-review`). The file is a PowerShell script that returns a hashtable; every comment body lives inline as a single-quoted here-string (`@'…'@`), so no JSON escaping, no triple-backtick pain, no per-comment `.md` files. One `Write` tool call + one `Bash` tool call, regardless of how many findings the review carries. Do **not** write one `.md` file per comment and chain them via `bodyFile` refs — that pattern cost one user confirmation per comment and has been retired.

Template (outer fence is 4 backticks so the inner 3-backtick `suggestion` fence inside a body here-string renders):

````powershell
# .build/.agents/pr<n>-manifest.ps1
@{
    pr       = <n>
    commitId = '<full 40-char head SHA — git rev-parse HEAD; abbreviated SHAs 422 with "GitObjectID … invalid value">'
    verify   = $true
    body     = @'
<assembled review body — see the calling skill's body template>
'@
    lineComments = @(
        @{
            path = 'Source/LinqToDB/...cs'
            line = 27
            side = 'RIGHT'
            body = @'
**Blocker · BLK001** — <why>

Fix: <fix>

```suggestion
<replacement>
```
'@
        }
        @{
            path = 'Source/LinqToDB/...cs'
            line = 44
            startLine = 42
            side = 'RIGHT'
            startSide = 'RIGHT'
            body = @'
**Nit · NIT004** — <why>

Fix: <fix>
'@
        }
        # ... one hashtable per line comment
    )
    fileComments = @(
        @{
            path = 'CLAUDE.md'
            body = @'
**Minor · MIN005** — <why>

Fix: <fix>
'@
        }
    )
    # replyComments are posted as threaded replies scoped to an existing review
    # comment. Two uses:
    #   • /verify-review — partial-fix follow-ups (✓ Partial fix in <sha>. Residual …)
    #   • retractions / corrections of previously-posted findings (any skill). See
    #     the "Retracting a posted finding" section below for the rule.
    # Usually empty on initial /review-pr runs.
    replyComments = @(
        # @{
        #     inReplyTo = 'PRRC_kwDO...'   # GraphQL node ID of the existing review comment
        #     body      = @'
        # **Retraction:** This finding is out of scope for this PR — <one-sentence reason>.
        # '@
        # }
    )
}
````

Invoke in one Bash call:

```
pwsh -NoProfile -File .claude/scripts/post-pr-review.ps1 -ManifestScript .build/.agents/pr<n>-manifest.ps1
```

Add `-CheckOnly` to run every check up to the first write (head, review body, line comments) and post nothing. File comments and replies are only counted. Run it before the round's other writes, such as thread replies and resolves.

### Manifest-to-finding mapping

| Input                           | Manifest field | Notes |
|---------------------------------|----------------|-------|
| Assembled review body           | `body`         | One here-string; includes the agentic-review disclaimer, review notes, body-section findings (by severity), and baselines section. |
| Line-level findings             | `lineComments[]` | One hashtable per finding with `path`, `line`, `side = 'RIGHT'`, optional `startLine` + `startSide` for multi-line ranges, and `body` as a here-string. |
| File-level findings             | `fileComments[]` | `path` + `body`. Wrapper attaches each as a thread via GraphQL `addPullRequestReviewThread` after the REST POST. No separate `gh api graphql` Bash calls from the skill. |
| Thread replies (verify follow-ups + retractions) | `replyComments[]` | `inReplyTo` = the GraphQL node ID of the existing review comment (not its integer REST id). Wrapper attaches each via `addPullRequestReviewComment` scoped to the new pending review, so replies stay hidden until the user submits the draft. Used by `/verify-review` for partial-fix follow-ups and by any skill for retracting a previously-posted finding (see **Retracting a posted finding** below). |

Set `verify = $true` on every run. After posting, the wrapper re-fetches the stored review body and each line comment from GitHub and byte-compares them to what was sent. Mismatches surface in the output's `verify` block and trigger exit code 2. Exit code 3 means the review was posted, but part of it could not be read back (`unchecked: true`, `ok: null`): read it again before submitting, don't post it again. Cheap insurance against any future stdio-encoding regression silently corrupting non-ASCII comment content. It compares bytes, not facts: a `path:line` or *line N* inside a body is posted as written. Before posting, re-derive every such reference at the manifest's `commitId`, and carry a finding's text over from the previous round's manifest **file** rather than rewriting it from memory — lines move between rounds, and a rewrite drifts. (#5987: a re-posted verify manifest carried two wrong line references and three drifted claims; a pre-post re-read caught all five, `verify` none.)

**Re-read CI and the baselines tip right before posting.** The head can stay put while both change, and the user's answer to the gate can come an hour after the draft. Run `gh pr checks <n>`, fetch the baselines clone, and correct every CI or baselines statement in the manifest. When the baselines tip moved, diff the tip sha you reviewed against the new one, limited to the PR's tests. Run the same pathspec against `origin/master` as a control: an empty diff from a pathspec that matches no file proves nothing. (#6438: the draft said neither had results; by the approval the matrix was green and the baselines were regenerated, identical to the reviewed ones.)

**Re-fetch the PR description before calling any of it outdated**, in the review or to the user: `gh api repos/<o>/<r>/pulls/<n> --jq .body`. The copy from the context load is as old as the round, and an author who pushes during the round usually updates the description too. Check the opposite as well: which statements a fix you pushed makes untrue. (#6581, 2026-12-18: two lines reported as outdated had been corrected hours earlier.)

The wrapper already omits `event`, so the review is created as PENDING per the API rule in [`github-review-api.md`](github-review-api.md).

### Reporting back to the user

The wrapper prints a single JSON object to stdout containing `reviewId`, `nodeId`, `url`, `lineComments[]`, `fileThreads[]`, `replyComments[]`, and an optional `verify` block. Relay to the user:

- Posted draft review #`<reviewId>`: `<url>`
- Line-comment, file-thread, and reply-comment counts (from the wrapper's per-item arrays)
- Any `fileThreads[].ok == false` or `replyComments[].ok == false` entries — those need a retry (wrapper exit code 2 signals this)
- Any `verify.body.ok == false` / `verify.lineComments[*].ok == false` entries — mismatches in what GitHub stored vs. what was sent; investigate before submitting
- Reminder that the draft needs to be **submitted manually on GitHub**. Offer to submit it through the API instead, which keeps the body (*Submitting the draft when the user asks* below): a submit made elsewhere has come back with an empty body.

`/verify-review` captures and reuses `reviewId` later when it PUTs edits to the review body.

### Retracting a posted finding

When withdrawing a previously posted finding — your own earlier review, a finding picked up by `/verify-review`, or any comment that turned out to be wrong or out of scope — **reply on the thread**. Do not `PATCH` the original comment body, and do not `PUT` a prior review body's text with a rewrite.

**Why:** overwriting erases the public history of what was said. A reviewer who followed the thread, was notified, or linked to it elsewhere loses the context of what's being retracted; the PR author's prior responses look like they're addressing something else. A reply preserves the original wording alongside the correction, which is more honest and easier for other reviewers to follow.

**How:**

- **Line / file review comments.** Add a `replyComments[]` entry to the manifest. Use the thread's `firstCommentId` (integer REST id) resolved to its GraphQL node ID via the thread map the skill already collected from `pr-context.ps1` output (`reviewThreads[]`). The wrapper attaches each reply via `addPullRequestReviewComment` scoped to the new pending review, so replies stay hidden until the user submits the draft. Reply body leads with `**Retraction:**` or `**Correction:**`, states what was wrong and why in 1–2 sentences. Keep the prose short — the original comment's full context is already on the thread.
- **Review body (top-level).** The review body isn't a thread, so post a new review (through the normal `post-pr-review.ps1` flow) whose body explicitly references the prior review id / URL and states the retraction. Do not `PUT` the prior review body to overwrite it.
- **Exception.** Typo / broken-link / formatting-only edits that don't change meaning are fine in place — use `PATCH` for those.

**Always check review state before editing.** Before any `PUT` / `PATCH` on an existing review body or comment, fetch the review and confirm `state` + `submitted_at`. A review created by `post-pr-review.ps1` starts as `PENDING` with `submitted_at: null`, but the user may submit it from the GitHub UI at any point between the initial post and a later edit. A submitted review (`state` ∈ {`APPROVED`, `CHANGES_REQUESTED`, `COMMENTED`}, `submitted_at` populated) is public history — overwrite it and you've erased what was said. One-liner to check: `gh api repos/<o>/<r>/pulls/<n>/reviews/<id> --jq '{state, submitted_at}'`. If submitted, switch to the new-review flow above; if pending, in-place edit is fine.

**`replyComments[]` in both skills.** The manifest field is usable from `/review-pr` (for retracting findings from an earlier review while preparing a new one in the same cycle) and from `/verify-review` (for partial-fix follow-ups). It is **not** exclusive to verify-mode.

### Following up on a body-section finding after submission

A body-section finding (no `file` / `line` anchor) has **no inline thread** to reply to, and once the review is submitted its body is public history you must not overwrite (see **Retracting a posted finding** above — confirm `state` / `submitted_at` first). So when the user wants to add context or a decision to such a finding *after* the review went out, post a **new top-level PR issue comment** that references the finding ID (`Re SUG001 — …`). Don't try to `PUT` the submitted body and don't invent a thread. (Surfaced on PR #5647: a follow-up summarizing the history behind a SUG-level body finding had to go out as a `gh pr comment` referencing the ID, because the review was already `COMMENTED`.) If the review is still `PENDING`, amending the body in place is fine instead.

### Editing a pending review's body via the API submits it; file threads need an in-diff file

Two post-time traps surfaced on PR #5450 (the review went out **submitted**, not as a draft, because of the first one):

- **`PUT /repos/<o>/<r>/pulls/<n>/reviews/<id>` to update a review body SUBMITS the pending draft** — state flips `PENDING` → `COMMENTED` and `submitted_at` is populated. (`PATCH` on the same path 404s.) So once `post-pr-review.ps1` has created the PENDING draft, you **cannot** add or edit body content through the reviews API without publishing it. Get the body right in the manifest before the single `post-pr-review.ps1` call. If a finding genuinely has to be added afterward and the draft must stay a draft, the only non-submitting path is to delete the pending review and re-post a corrected manifest (GitHub allows one pending review per user, so the old one must go first). **Before deleting, compare the PR's `head.sha` with the manifest's `commitId`.** If the author pushed in the meantime, re-check the findings against the new head and re-anchor them first. `post-pr-review.ps1` refuses a stale `commitId`, and a deleted draft cannot be recovered. (#5959: the head moved by one test-only commit, and that commit answered the draft's blocker.) The "amending the body in place is fine" note above refers to the **GitHub UI** / a deliberate re-post — not to a `PUT`/`PATCH` quick-fix, which submits.
- **`addPullRequestReviewThread` (file-level comments) silently returns `thread: null` when the target path is not in the PR diff.** A finding whose fix site is an unchanged file — e.g. a provider `*SqlBuilder.cs` override that pre-exists on `master`, while only the sibling `*DataProvider.cs` is in the PR — cannot be anchored as a file comment. Decide this **before** building the manifest: route any finding whose `file` is not in the PR's `nameStatus` to a **body-section** finding (no `file`), per `review-conventions.md`. `post-pr-review.ps1` checks this before it writes anything, with `-CheckOnly` too, and names the entry. (#6581: the check passed and the finding then failed to attach, so the draft had to be deleted and posted again.)
- **A line review comment's anchor must fall inside a diff *hunk*, not merely in a changed file.** The REST review-create rejects the **entire** review with HTTP 422 `Line could not be resolved` if any one `lineComments[]` line sits outside the PR's hunks — atomic failure, so one bad anchor loses the whole post. **Renamed files are the trap:** a local `git diff origin/master...origin/pr/<n> -- <renamed-path>` renders the file as a full add (`@@ -0,0 +1,N @@`), making every line look commentable, but GitHub's rename-aware PR diff only exposes the *changed* hunks — an unchanged context line in a renamed file is not addressable. Verify anchors against GitHub's actual patch (`gh api repos/<o>/<r>/pulls/<n>/files` → the file's `patch` hunk headers `@@ -a,b +c,d @@`; the line must fall in some right-side `[c, c+d)` range), not a local `git diff`. Route any out-of-hunk finding to a **file-level** comment (`fileComments[]`) instead. **`post-pr-review.ps1` now enforces this before it writes anything** — it resolves the real hunk ranges from `pulls/<n>/files` and aborts with the offending `lineComments[i]`, its line, and the file's actual ranges, so a bad anchor costs a re-run rather than the whole review. Treat that abort as "move this finding to `fileComments[]` or the body", not as a reason to nudge the line number until it sticks. (Surfaced on PR #5468: a MIN on an unchanged `Equals` line in renamed `SqlExtendedFunction.cs` 422'd the whole review; moving it to a file comment fixed it.)
- **A file whose diff is too large has no hunks at all.** `pulls/<n>/files` omits `patch` for it, so no line in it is commentable — the script aborts with a message naming that cause. Put the finding in `fileComments[]` and cite the line number in its body; a `suggestion` fence does nothing there, so render the replacement as a plain code block. (Surfaced on #5983: the +2332-line `PreferClientCalculationTests.cs`.)

### Adding to a draft that is already pending

The body cannot change without submitting the draft (above), but **threads and replies can be added to a pending draft**. Pass the draft's node id (`PRR_…`, from `post-pr-review.ps1`'s `nodeId`) as `pullRequestReviewId` to one of two GraphQL mutations through `gh api graphql --input <json-file>`:

- **A reply on an existing thread:** `addPullRequestReviewComment(input:{pullRequestReviewId, inReplyTo:<PRRC node id>, body})`. A REST `…/comments/<id>/replies` call fails with 422 (`one pending review per pull request`) while the draft exists.
- **A late file-level comment:** `addPullRequestReviewThread(input:{pullRequestReviewId, path, subjectType:FILE, body})`. The path must be in the PR's diff, as above. Use this for a late body-section item, such as a deferred baselines summary, with a first line saying it replaces the body's note.

Both stay hidden until the user submits. Use `post-pr-review.ps1` with `appendToReview = '<PRR node id>'` in the manifest, plus `replyComments[]` / `fileComments[]` and no `body` / `lineComments[]`. The script refuses a review that is not `PENDING` and checks each stored body against what was sent. (Hand-rolled with `gh api graphql --input` on #5673 twice and on #6438, which led to the mode.)

**The text of a line comment in a pending draft can be corrected without submitting it.** Call `updatePullRequestReviewComment(input:{pullRequestReviewCommentId:<PRRC node id>, body})` through `gh api graphql --input <json-file>`. The node ids come from `gh api repos/<o>/<r>/pulls/<n>/reviews/<id>/comments`. Compare the returned body with the one you sent, check that the review is still `PENDING`, and make the same edit in the manifest. (#6033: two comments corrected this way, and the draft stayed pending.)

### Submitting the draft when the user asks

The skills post a PENDING draft and never submit it on their own (each skill's *Don'ts*). When the user explicitly asks for the draft to be submitted, run [`submit-pr-review.ps1`](../scripts/submit-pr-review.ps1) `-Pr <n> -ReviewId <id> -Event <EVENT>`. It waits out the 404 delay, refuses a draft that is not `PENDING` or not on the PR head, submits without a body, and compares the stored body length. Exit code 2 means the submit was sent: read the review, don't submit again. The rules behind it:

- **Confirm both the review and the head.** The review must still be `PENDING` and its `commit_id` must still be the PR head: `gh api repos/<o>/<r>/pulls/<n>/reviews/<id> --jq '{state,commit_id}'`, plus `head.sha` from `pulls/<n>`. The event (`COMMENT`, `REQUEST_CHANGES` or `APPROVE`) is the user's call: ask for it rather than inferring it from the severities. When offering the API submit, put the event in the options themselves (a `COMMENT` / b `REQUEST_CHANGES` / c submit in the UI), so one answer settles both (#6014: "submit via the API, event of your choice" took a second turn).
- **A 404 on that check right after the post is a delay, not a missing review.** `reviews/<id>` can answer `Not Found` for a moment after `post-pr-review.ps1` returned the id. Repeat the GET a few times, a few seconds apart, and submit only once it shows `PENDING` on the expected `commit_id`. Don't post the review again. (#6581, 2026-12-18.)
- **Submit without a body.** `gh api -X POST repos/<o>/<r>/pulls/<n>/reviews/<id>/events -f event=<EVENT>` keeps the stored body when `body` is omitted. On #5959 it was 8509 characters both before and after.
- **A submit made outside that call can store an empty body.** On #5943 the wrapper verified a 9,273-character draft body (review `5599437905`). After the user submitted it, GitHub held `body: ""`: the prior-review audit, the out-of-scope note and the baselines section were gone, while the line comments survived. How it was submitted was not recorded, so the cause is unproven. The likely one is that the web UI's submit dialog stores whatever its own text box holds. So:
  - Offer the API call above rather than leaving the submit to the UI.
  - After any submit, check `gh api repos/<o>/<r>/pulls/<n>/reviews/<id> --jq '{state, body_len: (.body | length)}'`.
  - Keep the manifest file until that check passes: it is the only copy of the body. The next round reuses the manifest's path (`pr<n>-verify-manifest.ps1`), so copy it aside before writing the next one.
  - A body found empty is re-posted in the next round's draft, as #5943 round 2 did, or as a PR comment, never `PUT` onto the submitted review, whose body is public history.
- **Verify anchors through `pulls/<n>/comments`, not the review's own endpoint.** Filter it on `pull_request_review_id`. `reviews/<id>/comments` returns `line: null` for every comment, which reads as lost anchors.
- **Page the review list.** `pulls/<n>/reviews` returns 30 entries per page, so a long-lived PR needs `?per_page=100` with `--paginate`. Without it, a `select(.user.login == …)` comes back empty.

### GitHub rewrites a `\u00XX` control-character escape in comment text

GitHub stores the text `\u0001` as `\^A`, in a code span, in a `suggestion` block, and through a GraphQL `updatePullRequestReviewComment`. `\uFFFD` and `\uFEFF` survive, and so does `\x01`. So write a C0 control escape as `\xNN` (in C#, `\x01` followed by a non-hex character), or describe it in words. The wrapper's `verify` block reports it as `no matching stored comment`; read the stored body before retrying. (#5991 round 4, NIT009: `"L2DBLCS\u0001"u8` posted as `"L2DBLCS\^A"u8`; `\x01` stored intact.)

**Typing an escape into the manifest is a hazard of its own.** The `Edit` / `Write` tools can decode a `\uXXXX` you type into the raw character: `\uFFFD` and `\uFEFF` did, both in a corpus doc and in a walk file (#5991). So write each backslash of an escape as `{BS}` in the here-strings. End the manifest by assigning it to `$m`, then `$bs = [string][char]92`, a `.Replace('{BS}', $bs)` over `$m.body` and every comment body, and `$m` as the last line. Then check the file holds no raw U+FFFD / U+FEFF: `$raw.Contains([string][char]0xFFFD)` on `Get-Content -Raw`.

### Heredoc escaping caveat

PowerShell single-quoted here-strings (`@'…'@`) end on the **first line** whose only content is `'@` (with the `'@` at column 0). If a comment body ever needs to contain that literal sequence, use a double-quoted here-string (`@"…"@`) instead — but then escape any literal `$` with a backtick (`` `$ ``) and double-quote marks with `` `" ``. Single-quoted here-strings are almost always the right choice because markdown content is nearly always safe inside them.

### Don'ts

- **Do not submit** the review. Omit `event` in the manifest; the wrapper already does this, so the review is created PENDING and the human user submits it from the GitHub UI after previewing the draft.
- Do not post individual comments with `POST /pulls/<n>/comments` — always go through the wrapper so all findings land inside one draft.
- Do not continue to posting if the user hasn't explicitly approved.
- Do not write one `.md` file per comment and chain them via `bodyFile` refs. Use inline here-strings in the manifest.
