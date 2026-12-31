## PR and push procedures

Detail-heavy mechanics for creating PRs and pushing follow-ups. The summary in [`agent-rules.md`](agent-rules.md) → *Push to remote rules* / *Pull request rules* keeps the principles and one-line triggers; this doc is what you load when one of those triggers fires.

### Before the first push of a branch: check for commits you didn't make, then sync

Two checks, both cheap, both before `git push`:

1. **`git log --oneline origin/master..HEAD`** — is anything on this branch that you didn't put there? The user may have committed to it between sessions, or in a parallel session, or from their editor. Pushing without looking risks force-shaped surprises later and, worse, a PR whose description you wrote describing only *your* half of the work. If commits you didn't author appear, stop and say so before pushing.
2. **`git fetch origin master`, then sync** — a branch cut hours or days ago is behind. Fast-forward when the branch has no commits; otherwise follow the merge-vs-rebase rule in [`AGENTS.md`](../AGENTS.md) → *Creating a new branch*. Syncing before the first push means CI's first run is against current master, so a red leg is about your change rather than about drift you hadn't merged.

Do the same before opening the PR when the branch was pushed earlier in the session — master moves. (Surfaced 2026-09-01 on #5840, at the user's prompting: *"first check if there were no other user commits to branch and sync with master"* — the branch turned out clean and three commits behind, and the sync was a fast-forward.)

**And again before every full `test-all` round on a long-lived branch, not just the first push.** The rule above reads as a first-push ritual, which is why a long-running PR slips past it: the branch was synced weeks ago, the round being asked for is the third or fourth, and the sync never comes up. But `test-all` is the expensive signal — two CI systems, ~2 hours — and a round run on a stale base measures a tree nobody will ever merge. Merge `origin/master` first, re-run whatever static gate the branch has, then trigger. Two things are worth confirming after the merge rather than assuming, because a clean auto-merge hides both: whether master added anything the branch's own invariant must cover (on #5882, a new `[ActiveIssue]` site arriving from master would have landed un-migrated and gone unnoticed — `git diff <base>..origin/master -- Tests/` settles it in one call), and whether a file both sides touched really had disjoint edits. (Surfaced 2026-09-15 on #5882, at the user's prompting: the answer to "push and trigger a round?" was *"1 + sync with master"*.)

**On a planned branch, the plan goes out with the code: before `gh pr create` and before each push to an open PR.** Run `work-plan.ps1 -Action validate -Key <key> -Done` and fix its errors, or name them to the user. A review-fix commit gets its `A-n` first. `-Done` needs the commit's sha in `P12`, in the sweep record and in `G-09`, so make the local commit, name it there, pass `-Head <sha>`, and only then ask for the push (#6145: run after the push, it failed on all three, and the plan fix needed an approval of its own). Then push the plan's corpus commits to the agents repo. A plan committed only in a worktree's `.claude/` is invisible to every other session, and `/review-pr` then reviews the branch as planless. (#6285: the plan was committed in the worktree's corpus two minutes after the PR opened and never pushed. Three review rounds ran without it, two review-fix commits got no amendment, and `validate -Done` failed with 7 errors, two of which were the round's findings.)

### Syncing a branch: the base is not always `master`

**Read the PR's actual base before any sync merge** — `gh pr view <n> --json baseRefName`. Since GitHub shipped stacked PRs this repo uses them for some features, so a feature branch is routinely based on *another PR's branch* rather than on `master` (#5708 was based on `issue/5948-gate-postgresql-filter`, the branch of its dependency #5949). Merging `master` into a stacked branch does not clear a conflict against its real base and can create one, because master carries commits the base branch does not. Take "sync with master" as meaning the **base** branch whenever the PR has one — and note that a stacked PR cannot merge before its base PR does, so the merge order is a real constraint, not a formality.

The usual trigger for the conflict is the base branch being **rebased** by its own author. `git fetch` reports a forced update (`+ 4ad776d1c...e85eb6278 … (forced update)`), and the branch then holds the old copy of the base's commits while the base offers the same patches under new hashes; GitHub flips the PR to `CONFLICTING` / `DIRTY`. Merging the base resolves it, and the merge normally carries **no code change at all** — the two copies are the same patch, so the only conflicts are in files both lineages touch. Confirm that rather than assuming it: `git diff HEAD --stat` before committing the merge should be empty or near-empty, and anything else in it deserves an explanation.

**A stack like that is usually the port of a fix the feature proved first.** Branch the fix off `origin/master` with its own issue (filed when the fix is identified, not when it is ported) and the **patch** milestone, open a draft PR against `master`, rebase the feature branch onto it, `--force-with-lease` push, and `gh pr edit <n> --base <fix-branch>` so the feature PR shows only its own commits. On a planned branch, record the interim fix as its own decision marked "ported before merge" and adjudicate it in `P10`, so a reviewer who sees engine code in the feature diff knows it is intended. When the probe shows the fix needs work outside the PR's subject, file the issue with the measurements and gate the test on it instead. (#5959 → #5966/#5967, fix to 6.5.1; #5959 → #5998, filed and gated.)

**Re-prove the port on its new base before opening it.** Green on the feature branch says nothing about the port without the feature's code: run its tests on one provider per dialect family, T-SQL included, or a `test-all` on the port head. Turn each PR-body premise ("needs nothing from the parent") into a probe, and copy the parent plan's carve-outs (`P10`, Risk lines) that touch the moved code into the port's body so its claims don't overreach. (#6450: split from #6427 without a T-SQL run; its new `SignedBitwiseResults` test failed on every SQL Server, SqlCe and Sybase leg in CI.)

**A PR that adds `[ActiveIssue]` gates: after the sync, run [`gates-fixed-on-base.ps1`](../scripts/gates-fixed-on-base.ps1) `-Pr <n> -Head HEAD`** before pushing. It lists the PR's gates whose issue is already closed — master fixed it while the PR waited — with the closing PR and the gate lines. Drop those gates, run their tests, then push and trigger `test-all`; a green run on the pre-sync head does not cover them. (#6587, 2026-12-16: two syncs in one round brought fixes for five gated issues.) The script misses an issue that is still open but was fixed by a base PR that closed a different issue. When the sync brings `Source/` changes, also run the PR's remaining `[ActiveIssue]` tests on one provider before pushing: a "Test passed but is marked with [ActiveIssue]" failure there is a gate to drop. (#6587, 2026-12-17: #6517 / #6529 fixed the still-open #6152, and its stale gate cost a `test-all` round.)

**The reverse applies to any PR with a fix: the sync can bring master's gates on defects the PR fixes.** Run the same script with `-Incoming` before pushing the merge, or with `-Since <old branch point>` after it. It lists the gates the base added, the likely ones with their tests and the rest by title. Read the titles too, because a gate on a defect the PR fixes can sit in any file. Drop each gate whose defect the PR fixes, run those tests on the merged tree on every gated provider family, and add `Fixes #<n>` to the PR body. Run them on the newest TFM too: the assertions behind the gate may never have been reached. (#6151, 2026-12-19: four of #6587's gates, merged without a conflict.)

**A clean merge can still turn the branch red: read the tests the base added for code the PR changes.** Git reports only textual overlap. A new guard test that walks every type, field or file also covers what the PR added or moved, and nothing conflicts. List the incoming test files (`git diff --stat HEAD...origin/master -- Tests/`), open the ones about classes the PR touches, and run them on the merged tree before pushing. (#6713, 2026-12-25: #6586 added `PooledVisitorCleanupTests`, which checks every field of a pooled visitor and of the visitors it owns. The PR had moved a cached field into one of those without resetting it in `Cleanup`.)

**A conflict-resolving sync runs in a worktree on the PR's own branch name** (`git worktree add <path> -B <headRef> origin/<headRef>`), never on a temporary branch or a detached head: the merge commit's message names the checked-out branch and lands in the PR's history. (#6652: "Merge … into sync-6652-tmp", amended before the push; a detached worktree gives "into HEAD", as in #6586's `72fff741b`.)

**The parent PR already squash-merged to master:** see [*Syncing a child after its parent PR squash-merged*](#syncing-a-child-after-its-parent-pr-squash-merged). (#6438: the recipe sat under the baselines-cleanup heading and was re-derived.)

### Structural migrations an audit surfaces

The split-fix rule ([`AGENTS.md`](../AGENTS.md) → *Creating a new branch*) moves a *fix* onto its own branch; here the right answer is not to do the work yet at all. An audit — inventorying what ships, sweeping for a pattern, cataloguing dependencies — turns up adjacent structural work that is obviously correct and obviously not what the branch is for: a hand-copied binary that should come from a package, a folder that should be retired. The tell is that the finding is about *how something is obtained or organised* rather than about the defect the branch exists to fix, and that acting on it would touch artifacts the branch's own anti-goals exclude. File it with the evidence the audit already produced — that evidence is the expensive part and it is in hand right now — pick a later milestone, and cross-link it from the code. (#5731, #5861, #5862)

### Before deleting a type, member or packaging concept: sweep comments, check publication

Sweep for references in XML doc-comments and inline comments, not just call sites. A dangling `<see cref="…"/>` pointing at a removed type is a **build error** under `TreatWarningsAsErrors` (CS1574), not silent doc rot. Grep the whole worktree for the symbol (code, XML docs, comments) plus `.csproj` (an explicit `<Compile Include>`). For a build/packaging concept, extend the sweep to sibling build files (`Directory.Build.props`, sibling `.csproj`, `Directory.Packages.props`) whose comments may still describe the old model. **For a removed/renamed NuGet package id, establish whether it was ever published** — `git log --oneline --diff-filter=A -- <the .csproj>`, then `git tag --contains <sha>`: no release tag means the id only existed inside the current dev cycle and can be dropped silently; a tagged id makes the removal consumer-facing, needing a deprecation decision and a release-notes line. (#5711, #5720)

A **preprocessor symbol** is such a concept. Before removing, renaming or moving a `DefineConstants` entry (they do not cross a `ProjectReference`), `git grep -n "#if.*<SYMBOL>"` over every file the affected projects compile. A guard no project defines compiles to nothing, silently: `#if EF8` left the F# EF tests dead from #5151 to #6191.

### Large deletions from a stale base

Before publishing, check `git diff --stat <ref>..HEAD`; a regenerated-empty `CompatibilitySuppressions.xml` / `PublicAPI.*.txt` is the usual culprit, and a stale base the most alarming one.

`git diff origin/master..HEAD` on a branch that is behind renders everything master gained since the branch point as *deletions*, so a one-line fix can present as tens of thousands of removed lines; `git checkout origin/master -- <path>` makes it worse by writing master's *current* file onto an old base, so the branch claims changes that are not its own. Diff against the merge base (`git diff $(git merge-base origin/master HEAD)..HEAD`), or rebase and re-check, before believing the number. (#5860: 55 368 deletions across 75 files, zero of them real.)

### Recovery branch during a rebase

When an in-flight task surfaces an *unrelated* master breakage (usually a CI failure from a merge race), finish the in-flight branch first: resolve the conflict → force-push → `git switch -c <recovery-branch> origin/master` → open the recovery PR, which can run CI in parallel. Switching mid-rebase strands the in-flight branch rebased-but-unpushed and costs context.

### A conflict resolved to upstream's side can still leave a duplicate

When a rebase conflicts on a file upstream also added or rewrote (an add/add conflict, or a file a stacked parent adopted) and you take upstream's side, diff that file against upstream once the rebase finishes: `git diff <upstream> HEAD -- <file>`. A later commit whose hunk applies cleanly can re-insert code upstream's copy already carries, with no conflict reported. (2026-11-13: a block was in a shared analyzer file twice after a stacked rebase; restoring upstream's blob fixed it.)

### After every successful push: PR body check

Check for a PR on the branch (`gh pr list --head <branch> --json number,title,body,url`):

- If **no PR exists**, propose creating one (see [`Creating a PR`](#creating-a-pr)) and wait for confirmation.
- If **a PR exists**, diff the newly pushed commits against the current PR body. If the body no longer accurately describes the work (new summary bullets, new linked issues, etc.), propose a concrete edit and wait for confirmation before calling `gh pr edit`. **Show the proposed change as a diff between the current body and the new one** (e.g. a unified diff or `- old line` / `+ new line` markers) — do not just paste the new body in full. If the body is still accurate, say so and move on — don't edit gratuitously.
- **On someone else's PR, do not edit the body at all** — describe the follow-up in a review or a new comment ([`github-authoring.md`](github-authoring.md) → *Never edit content authored by others*). The rest of this section applies to a PR the user authored.
- **When the body update follows a follow-up commit on the user's own PR, append — don't rewrite.** Add a new subsection (typically `## Follow-up commit` or similar) summarising the new commit's deltas and leave the original prose verbatim. Don't paraphrase, restructure, or "neutralise" content the human author already wrote. The "preserve, don't rewrite" rule is suspended only when the user explicitly asks for a tone or structure change to the existing body.
  - **Exception: a factual line a follow-up commit has made false is corrected in place**, in the same edit — a test list, a provider scope, a baseline count, a "no public API change". Appending beside it leaves the body contradicting itself, and release notes are drawn from the stale line. The author's narrative and tone stay untouched. (#6003: the Tests summary still read "SQLite only" after Access- and PostgreSQL-only tests landed.)
  - **The title too, when a commit replaces the approach**: it becomes the squash commit's subject. (#6657: still said "delete … in chunks" after the chunked delete was dropped.)
  - **A master merge counts as a follow-up commit for this check.** When it brings a TFM change (`Build/TargetFrameworks.props`) or new tests into the PR's area, re-derive the body's TFM list and test counts from the merged tree. (#5995: the body still read "294 per target on net8.0, net9.0 and net10.0" after #5942 made the CLI tests net10.0/net11.0.) When it changes a member the body's *Problem* names, re-check each defect the body names on the merged tree: master may have fixed one already. (#6586: #6158 reset `_correcting` / `_currentSetOperator` in master's `Cleanup`, and the body kept them as its headline for two weeks.)
  - **Use `.claude/scripts/pr-body-edit.ps1` to do the append** — it inserts text at an ASCII anchor (e.g. a heading or trailer line near the PR-body footer, to land a section above it) in a single allowlisted, UTF-8-safe call. Do **not** hand-roll a fetch-body → mutate → `gh pr edit` loop (Python/pwsh): that re-hits the cp850 encoding garble the script exists to avoid, and a `gh … > .build/.agents/x.json` redirect lands in the Bash cwd (which may be a **worktree**, not the primary clone) so a follow-up reader using the primary-clone path fails with `FileNotFound`.
  - **To change existing lines, use the manifest's `replacements`** (`old` / `new`, matched Ordinal, may contain non-ASCII, applied before insertions; `old` not found or matched twice is a hard error). Dry-run first and read `bodyAfter`. Fall back to the manual route only for an edit no literal replacement can express: run it once with `"dryRun": true` to fetch the pristine body to `<workDir>/pr<n>-body-before.txt` (UTF-8, encoding-safe — note it writes under the pwsh cwd, i.e. the primary clone, not a worktree), `Edit` that file, then `gh pr edit <n> --body-file <path>`. `gh pr edit --body-file` reads the file directly (no console-codepage capture), so this round-trips cleanly; verify the whole stored body afterward — a tail-only check passes while the head is silently collapsed (#5686). **Never** pipe a multi-line body string to `Set-Content` (with or without `-NoNewline`) — the pipeline splits it into per-line array elements and rejoins them without separators, collapsing every newline.
  - **Verify the post-edit body from the script's `bodyAfter` file, not a fresh `gh` capture.** A `pr-body-edit.ps1` run (dryRun `false`) writes `<workDir>/pr<n>-body-after.txt` = the exact UTF-8 bytes it pushed; `Read` that to confirm heading/blank-line structure over the whole body. Do **not** re-fetch with `gh api … --jq .body` captured into a pwsh variable — Git-Bash/pwsh returns a **line-array** (`.Length` is the line *count*, not chars, and `WriteAllText` on the array collapses newlines) and code-page-mangles emoji, so it's a misleading verification source. If you must re-fetch independently, use `pr-context.ps1` (UTF-8 pipes). (Surfaced on #5643: a raw `--jq .body` capture reported `chars=37` — the line count — and a newline-flattened file.)
- **A `Breaking change` bullet lists what users must check on update, not just the rule that changed.** Name each user-code shape that changes behaviour, its symptom, and its fix, then what is *not* affected. A rule statement alone ("`[NotNull]` now marks a column") leaves every reader to derive the cases, and the release note inherits the gap. (#5707: the user asked for the cases after CI found one — `[Column(Configuration=X)]` + unconfigured `[NotNull]` mapping a non-existent column in every other configuration.)

### After every successful push: re-request Copilot review

Copilot's automatic trigger is unreliable — it sometimes doesn't fire on follow-up pushes — so re-request after each successful push (and after the PR-body check above):

```
gh pr edit <N> --repo linq2db/linq2db --add-reviewer copilot-pull-request-reviewer
```

Two slug / endpoint gotchas:

- `gh pr edit --add-reviewer` routes through GraphQL with the bot's user-login (`copilot-pull-request-reviewer`). Passing `Copilot` to `gh pr edit --add-reviewer` errors with `Could not resolve user with login 'copilot'`.
- The REST equivalent (`gh api -X POST repos/.../requested_reviewers -f 'reviewers[]=Copilot'`) accepts the `Copilot` slug, but **silently no-ops when Copilot already reviewed an earlier commit on the same PR** — it returns 200 yet the bot is not re-queued. Always prefer `gh pr edit` for follow-up requests.

After the review lands, fix or reply per thread and resolve via the existing helpers — `gh api repos/.../pulls/<N>/comments` for inline bodies, `gh pr view <N> --json reviews,latestReviews` for the review-level overview. Bulk reply + resolve goes through `.claude/scripts/post-pr-thread-replies.ps1` (see [`github-review-api.md`](github-review-api.md) → **Batch reply + resolve**); GitHub doesn't auto-resolve threads when a follow-up commit fixes the line.

**On a PR the working account authored, reply to and resolve every thread — declined ones included.** Thread state records "adjudicated", not "implemented", so the reply carries the disposition explicitly: *declined* ("accurate, declined for <milestone> — resolving as won't-fix, not fixed", the reason, any follow-up issue), *fixed differently* (the `suggestion` block was deliberately not applied, and why), or *fixed but unverified* (what did not run, and which gate will). Reply and resolve in the same `post-pr-thread-replies.ps1` call; a bare `gh api …/replies` during a per-finding walk leaves the thread open. (#5643: all six threads resolved, declined included; #5959, 2026-10-05: two fix replies posted without the resolve.)

### After every successful push: refresh the release-notes draft

If the PR already has a release-notes draft file (`.claude/release-notes/<pr>.md` in the corpus), the pushed commits may have changed what ships. Refresh it via [`/release-notes`](../skills/release-notes/SKILL.md) → mode `refresh <pr>`:

- `release-notes-draft.ps1 -Action find -Pr <n>` reports `present` + the `lastSha` the draft was generated from. If `present: false`, **do nothing** — drafts are created on explicit request (`/release-notes draft`), never auto-created on a stray push. If `lastSha` equals the new PR HEAD, it's a no-op.
- When HEAD moved, regenerate the proposed text, **show the user the change and confirm**, then `upsert` and commit + push the draft file to the corpus (that confirm authorizes it — `/release-notes` → `draft` step 5). The maintainer verifies correctness on every update — so regeneration is safe, but it's still gated by that confirm.

Fold this into the push bundle alongside the PR-body check, Copilot re-request, and baselines cleanup.

### A sync push dismisses the approval it needs — batch merges need `--admin`

`master`'s protection sets `strict: true` (the branch must be up to date before merging) **and**
`dismiss_stale_reviews: true`, and for any multi-PR merge those two cancel each other out: bringing a PR
up to date pushes a merge commit, and that push dismisses the `APPROVED` review which was the other half
of the gate. There is no ordering that satisfies both — sync first and the approval dies, merge first and
`strict` refuses. So every PR in a batch goes through `gh pr merge <n> --squash --admin`
(`enforce_admins: false`, so an admin can bypass), and that authorization should be requested **once, up
front, for the whole batch** rather than per PR. `--admin` bypasses only this mechanic: each PR still has to
pass [`merge-gates.md`](merge-gates.md) first, and the dismissed approval counts there while the shipped code it
saw is unchanged.

Check the shape before planning the run: `gh api repos/linq2db/linq2db/branches/master/protection --jq
'{strict: .required_status_checks.strict, checks: [.required_status_checks.checks[]?.context],
enforce_admins: .enforce_admins.enabled, reviews: .required_pull_request_reviews}'`. (Surfaced merging all seven 6.5.0 PRs: three were `APPROVED` and would each have
lost it on sync; the other four had no review at all.)

**A conflict-free `gh pr update-branch` can keep the approval**: GitHub moves it to the new head.
`reviewDecision` may read `REVIEW_REQUIRED` right after the sync, so re-read `mergeStateStatus` once CI is
green and use `--admin` / `bypass_rules=true` only if it isn't `CLEAN`. (#6111, 2026-12-07.)

**A single PR that the user approves themselves needs no `--admin`**: sync, approve the synced head, wait for the checks,
merge. It fails only when master moves during the wait. (#6133, 2026-12-08.)

### Stale CHANGES_REQUESTED reviews after follow-up commits

**When you summarise a PR's reviews, state `reviewDecision` first, then what the newest review says.** A positive re-review submitted as a comment does not lift an earlier "changes requested". (dotnet/sdk #57328, 2026-12-30.)

Despite branch protection's `dismiss_stale_reviews: true`, GitHub's auto-dismissal sometimes lags or doesn't fire on rebase-merges from a different actor. After pushing follow-up commits to address a `CHANGES_REQUESTED` review, check `gh pr view <n> --json reviewDecision`. If it still shows `CHANGES_REQUESTED`, the stale review must be dismissed manually before `gh pr merge --admin` will succeed (without it, the merge fails with `Repository rule violations found / 1 review requesting changes by reviewers with write access`).

Manual dismissal:

```
pwsh -NoProfile -File .claude/scripts/dismiss-stale-reviews.ps1 -Pr <n>          # add -DryRun to preview
```

It resolves the numeric REST review ids (GraphQL ids from `gh pr view --json reviews` won't work for the PUT) and dismisses each `CHANGES_REQUESTED` review with a non-empty `-Message` (default `Stale`).

Two gotchas on the dismissal call:

- `-f message=""` is **rejected** with HTTP 422 — GitHub mandates a non-empty message. Use a one-word placeholder like `"Stale"` if there's nothing more to say (per [`github-authoring.md`](github-authoring.md) → *Wording discipline*: terse > apologetic).
- The dismissal is a metadata change, not a content edit, so it's exempt from the `never edit content authored by others` rule (per [`github-authoring.md`](github-authoring.md) → *Never edit content authored by others*). Still, ask the user before dismissing — visible action on someone else's review.

### After test renames / moves / deletes: clean up stale baselines

`linq2db.baselines` files are keyed by the fully-qualified test name (`<Namespace>.<Fixture>.<Method>(<Provider>).sql`). When follow-up commits rename a test method, rename its fixture class, change its namespace, or delete the test, the existing baselines PR for the linq2db PR — typically `linq2db/linq2db.baselines#<m>`, linked from the bot comment "Test baselines changed by this PR" — carries files keyed to the *old* names and never auto-prunes. Leaving it open means the next CI run produces a second baselines PR while the stale one lingers; the diff between the two is hard for a reviewer to read.

After pushing follow-up commits that rename / move / delete any test:

Run **`pwsh -NoProfile -File .claude/scripts/close-stale-baselines.ps1 -Pr <n>`** (add `-DryRun` to preview). It finds the baselines PR keyed to head `baselines/pr_<n>`, closes it with an explanatory comment, deletes the branch ref (treating an already-gone ref as success), and `git fetch --prune`s the local `../linq2db.baselines` clone. The next CI run (e.g. `/azp run test-all` on the renamed commit) then produces a fresh baselines PR under the up-to-date names — no further manual action.

The same applies when a follow-up commit changes a test's projection shape / SQL output without renaming it — the old PR's files no longer match the new expected output. Out of scope: pure test *additions* that don't rename anything (the existing baselines PR is incremental — new files just get added on the next CI run), and bug-fix commits that update SQL but leave both names and structure untouched (the existing baselines PR's diff updates in-place).

**Closing a linq2db PR without merging it (abandoned or superseded) needs the same script.** The baselines PR never auto-closes, so run `close-stale-baselines.ps1 -Pr <n>` in the same batch as `gh pr close`, rather than a hand-rolled `gh pr close --delete-branch` on `linq2db.baselines`, which skips the local clone's prune. (#6157 → #6257.)

**The regenerated PR's own diff cannot tell you whether the SQL moved — fetch the closed one's head.** A branch recreated from the baselines anchor contributes every file as `added` against master, so `gh pr diff` / the files API show a uniform wall of additions with nothing to compare against; and for a *new* test fixture there is no predecessor on master either. The closed PR's head survives as `refs/pull/<m>/head` after the branch is deleted, which is the missing side:

```
git -C ../linq2db.baselines fetch origin refs/pull/<old>/head:refs/remotes/origin/pr/<old> refs/pull/<new>/head:refs/remotes/origin/pr/<new>
git -C ../linq2db.baselines diff --name-status -M origin/pr/<old> origin/pr/<new> -- "*<Fixture>*"
```

`-M` is what makes it readable: a test rename shows as `R100` (byte-identical content) rather than as a delete plus an add, so "only the renames moved" is one glance instead of a file-by-file compare. Deletions in that diff are usually a **failed leg** whose *Commit test baselines* step was skipped, not a real removal — check the leg before reading them as loss. (#5708: 65 modified, 61 `R100`, 39 deleted, and the 39 were exactly the three ClickHouse providers from the one red leg.)

**A baselines PR that went `CONFLICTING` because *other* source PRs landed on master first: rebase it, master winning, then regenerate over it.** The baselines PR is keyed against a specific source-PR commit, so once master moves its diff often stops applying even though the source PR's tests didn't change. While the source PR is open, sync it with `origin/master` and run `/azp run test-all`: since #6291 the run's *Create Test Baselines Branch* step (`ensure-baselines-branch.ps1` → `Invoke-BaselinesRebase`) rebases the branch onto its base with the base's side winning every conflict, modify/delete included, and the legs regenerate on top. To clear the conflict without a run, `pwsh -NoProfile -File .claude/scripts/rebase-baselines-branch.ps1 -Pr <n>` (`-DryRun` first) does the same replay without a checkout and force-pushes with a lease. Never hand-resolve a baselines conflict file by file, and never check out `linq2db.baselines` to rebase it ([`dead-ends.md`](dead-ends.md) → *BUILD: checking out `linq2db.baselines`*). Close+delete (`close-stale-baselines.ps1`) stays the remedy for renamed or deleted tests above, and for an abandoned source PR. When the source PR was merged, its baselines are still needed: rebase the branch with the script and merge the baselines PR. (#6198 → baselines #2240; #6133 → baselines #2350.)

**Orphaned baselines in an otherwise-valid baselines PR are not an action item — stale *keys* are.** The two read alike and pull opposite ways. A branch carries files for an old test name as orphans; `baselines-reviewer` misclassifies them as `new_correct`, so cross-check against the head's `DisableBaseline` usage yourself. **Over-baselining is not a problem and needs no cleanup** — the release flow resets `linq2db.baselines` to the documented anchor commit so CI regenerates clean baselines on the release PR. Never propose closing a baselines PR or deleting its branch *to tidy orphans*, and never make orphans a review finding. (#5732) The close+delete-branch action above is for a PR whose keys no longer describe the branch; reaching for `close-stale-baselines.ps1` is the documented route — don't hand-roll `gh pr comment` + `gh pr close --delete-branch`. (#5708)

**Do a review-requested rename immediately, not at the end of the walk.** Every CI run between the request and the rename regenerates baselines under the doomed names, so batching the rename with the rest of the review fixes multiplies the stale set for no benefit — and a rename is usually a one-line mechanical change that needs no discussion. Push it on its own, then continue the walk. (Surfaced 2026-09-01 on #5840: a reviewer asked for an `Issue<N>_` prefix to be dropped from six tests, and the user's follow-up was *"I don't want polluted baselines"* — the rename went out as its own commit within the same turn.) This is about not *creating* stale baselines; it does not conflict with the orphaned-baselines paragraph above, which says existing orphans from a superseded run need no cleanup and are never a review finding.

### Syncing a child after its parent PR squash-merged

**A branch cut from *another open branch* goes `CONFLICTING` the moment that parent squash-merges — rebase it, don't merge-resolve.** Squashing rewrites the parent's commits into one new commit, so your branch still carries the originals and git sees two unrelated commits touching the same files. The conflict is therefore in content **neither side meaningfully changed**, which is the tell: a hand-resolution is all risk and no information. Diagnose by comparing trees rather than diffs —

```
git rev-parse <old-base>^{tree} <squashed-commit-on-master>^{tree}
```

— and when they are **equal**, the parent's work is already on master byte-for-byte, so dropping your copy of it is provably lossless:

```
git rebase --onto origin/master <old-base>
git push --force-with-lease origin <branch>
```

Confirm afterwards that `git diff --stat origin/master..HEAD` shows only *your* commits' files; if the parent's content reappears there, the trees were not equal and the rebase needs a second look. (6.5.0: docs #67 — base `6fb19e4` had squash-merged as `0229f0f` via #66, both at tree `309bde278`; the rebase replayed two commits with zero conflicts.) A baselines branch is rebased differently: master wins every conflict and test-all regenerates over the result (*After test renames / moves / deletes* above).

**Exception: a child that took the parent in through merge commits.** Its own commits were written against older parent states, so `rebase --onto` replays them against the final one and re-raises every conflict those merges already resolved. When master's changes since the old base touch none of the child's files (`git diff --stat <old-base> origin/master` vs `git diff --name-only <old-base> <child-head>`), build the exact tree as a merge instead:

```
git merge -s ours --no-commit origin/master
git checkout origin/master -- <each file master changed since the old base>
git commit -m "Merge origin/master (#<parent> squash <sha>) into <branch>"
```

Verify that `git diff --stat origin/master HEAD` equals `git diff --stat <old-base> <child-head>`, and push — no force needed. (#6111, 2026-11-06: 15 merge commits from #5673; the rebase conflicted on its first commit, the `-s ours` merge reproduced the 19-file, +2413/−51 diff exactly. A stacked parent merges via `merge-async`: [`merge-milestone`](../skills/merge-milestone/SKILL.md) step 2c.)

**When master's changes do touch the child's files, merge normally and re-apply the child's own delta over master's side.** The own-delta base is the last parent tip the child merged (`git log --graph`), and `git diff --stat <parent-tip> <squash-sha> -- <conflicted>` should show only master's later changes. Then:

```
git merge --no-edit origin/master                  # conflicts
git checkout --theirs -- <conflicted>; git add -- <conflicted>
git diff <parent-tip> <child-head> > own.patch
git apply --3way own.patch                         # needs the index entries the add created
```

Verify that the `^[+-]` lines of `git diff <parent-tip> <child-head>` and of `git diff --cached origin/master` are the same set (`Compare-Object` count 0) before committing. (#6532, 2026-12-03: 5 conflicted files after #6342 squash-merged; the patch applied cleanly and the 3-file delta was byte-identical.)

**When the parent's final head and its squash have equal trees, merge that head first: fewer conflicts and no patch.** The child shares history with the parent's head but not with the squash, so git raises only the real conflicts. Check the trees with `git rev-parse <parent-final-head>^{tree} <squash-sha>^{tree}`, then:

```
git fetch origin refs/pull/<parent>/head:refs/remotes/pr/<parent>
git merge pr/<parent>                              # resolve the real conflicts
git merge -s ours <squash-sha>                     # lossless: HEAD already holds that tree
git merge origin/master                            # whatever landed after the squash
```

Verify with the same `^[+-]` line comparison, and push without force. (#6299, 2026-12-07: 3 conflicted files, all line unions, against 7 from merging `origin/master` directly; the 4277 changed lines were identical.)

**When a linear rebase is wanted anyway, build the expected tree first and check the result against it.** Merge the parent's final head into the child, then compute the expected result without touching the tree: `git merge-tree --write-tree --merge-base <parent-final-head> origin/master <child>`. Then `git rebase --onto origin/master <parent-final-head>`. At each stop, keep the HEAD side and re-apply only the commit's own intent. Take `--ours` / `--theirs` only where master already carries the change: it takes the whole file, and the other side's clean hunks go with it. Finish with `git diff HEAD <expected-tree>`. Fold each residual into the commit it belongs to with `git commit --fixup=<sha>` and `git -c sequence.editor=true rebase -i --autosquash origin/master` (non-interactive: the no-op sequence editor accepts the todo list as generated; works from both the Bash and PowerShell tools, unlike an inline `GIT_SEQUENCE_EDITOR=` prefix). Expect commits whose change master already has to drop out. Drop `PublicAPI.Unshipped.txt` lines that master already lists in `PublicAPI.Shipped.txt` rather than restoring them. A script that resolves conflicts as a line union must keep the file's BOM and CRLF. (#5969, 2026-11-15: 20 commits through 14 merges, 7 stops. 3 commits dropped out, and the final tree equalled the expected one except for 11 `Unshipped` lines already in `Shipped`.)

Both `/review-pr` (in interactive-mode `fix`-path post-walk) and `/verify-review` (when a partial-fix follow-up renames a test) trigger this cleanup. Make it part of the publish bundle that pushes the follow-up commits — push, body update, Copilot re-request, baselines close+delete-branch, `/azp run test-all`.

### On PR merge

Before the merge: the gate and sequence in [`merge-gates.md`](merge-gates.md) — `merge-gate.ps1 -Pr <n>` passes,
the baselines PR merges right after, `-Post` confirms.

When merging a PR (or right after the user reports having merged one), three follow-up tasks run — all user-confirmed:

1. **Milestone consistency.** A merged PR and the issues it closes should share a milestone. Run `pwsh -NoProfile -File .claude/scripts/milestone-consistency.ps1 -Action check -Pr <n>`. If it reports `laggards`, propose assigning the PR's milestone to them and, on confirmation, run `-Action assign -Pr <n>` (REST PATCH by numeric milestone id; verifies after). Laggards flagged `likelyIntentional` (issue on an earlier/closed milestone — fix shipped in a past release, this PR is a follow-up) are skipped by default; don't reassign them unless you really mean to (`-IncludeReleased`). Milestone is metadata so it's exempt from "never edit content authored by others", but the change is visible — **propose, then confirm**. (Same check fires from `/review-pr` when a discrepancy surfaces and from `/release-milestone-check`.)
2. **Release notes draft** — ensure the PR has a draft file in the corpus (`/release-notes draft <pr>` if missing). Nothing is published on merge: the version's release-notes page (`docs/source/documentation/release-notes/<ver>.md`) is generated from the drafts at release prep (`/release` task 5 → [`/release-notes`](../skills/release-notes/SKILL.md) `apply`) and ships in the prep PR.

3. **Parked corpus edits.** A corpus edit that documents the PR's change waits for the merge ([`claude-setup.md`](claude-setup.md) → *A corpus edit that documents a source PR's new convention waits until that PR merges*), and nothing reminds anyone afterwards. Look in the plan (`Grep` `deferred: corpus` in `.claude/plans/<key>/plan.md`), the PR body and its comments. Check each parked text against master first, since later PRs change the same code, then land it and change the plan row to `deferred: landed <date> (<corpus sha>)`. (2026-12-19: the edits of #6222, #6061 and #6128 were two months overdue, and #6222's text had gone wrong meanwhile.)

If the PR was merged **by the user outside the agent**, all three are missed. `/audit-agents` lists the parked corpus edits ([`audit-agents-checks.md`](audit-agents-checks.md) → *2n. Overdue-corpus-edit check*); the other two are backfilled later by `/release-notes sweep` (release prep task 5, or ad-hoc).

### Creating a PR

When creating a PR on `linq2db/linq2db`:

- **Always open as draft** (`gh pr create --draft`), and leave it draft: never propose or perform the draft → ready flip. The maintainer flips it after their own review, so finished work (CI green, DoD walked) is reported as "done, draft, awaiting your review" with no "mark ready?" question. (#6161.)
- **A bug reported as a GitHub discussion** ([`AGENTS.md`](../AGENTS.md) → *Creating a new branch*): a 404 from `gh issue view <n>` on a cited number is the tell that it is a discussion; confirm it with `gh api graphql` (`repository.discussion(number:)`). Link the discussion at the top of the PR body, set the milestone explicitly (nothing inherits it), and reply on the discussion with the PR link. (#5891, 2026-09-08.)
- **Check the open PRs for the files you change, before starting a small fix.** `gh pr list --repo linq2db/linq2db --state open --limit 200 --json number,title,files`, filtered by path. A keyword search misses them. (#6847, 2026-12-27: it edited `sqlce.ps1`, which open PR #6726 deletes; a search for "retry download setup" found nothing.)
- **Confirm title and body with the user before running `gh pr create`.** Propose both, wait for approval, then create.
- **A feature PR's body answers "why is this needed" before "what it does".** Open with the user's problem and the requests behind it, then a short example, then a *Without <feature>* table: each way master already offers, the strongest form of it, and what it costs. A maintainer who knows the engine checks first whether it can be done today; a body that leads with the mechanism leaves him asking. Before posting, give the draft to a reviewer on another model with the code, so the table's claims are checked against master. (#6110: sdanyliv could not see what the previous body's feature was for; the review then found the closest alternative, `Unpivot` by names, missing from the table.)
- **Check the body's red/green claims against what was measured.** Before `gh pr create`, check every "red before the fix" and "expected to go red" sentence against the plan's recorded pre-fix run and the CI outcome. Call a test that was green before the fix characterization, and update a CI prediction once the run is in. (#6131: four characterization tests were described as proven red, and the predicted CI fallout never happened.)
- **The repository's PR template is for outside contributors.** Replace it with the PR body these rules describe; its required sections and `AI assistance` line bind only authors without write access (CONTRIBUTING.md › *Pull requests from outside contributors*).
- **Link referenced issues/tasks as closed on merge.** If the work targets a known issue or task, include `Fixes #<n>` / `Closes #<n>` in the PR body so GitHub auto-closes it when the PR merges. One keyword per issue. When a PR is downgraded to `Relates to #<n>`, reword every commit message that carries the closing keyword too: a squash merge concatenates them into the commit on `master`, which closes the issue. (#6333: `Fixes #2815.` survived in `e00f4c032` after the body moved to `Relates to`.) **The keyword links in ordinary prose too:** "#5463 fixed the same defect and closed #798" made #6711 close #798. The release-notes check then pairs the PR with an issue of another milestone, and an open issue would be closed on merge. Write the number without `close` / `fix` / `resolve` right before it, and after `gh pr create` check that `gh pr view <n> --json closingIssuesReferences` lists only the intended issues.
- **Assignee.** Assign the PR to the current GitHub user (`gh pr create --assignee @me`) unless the user specifies someone else. If `@me` resolution fails with a transient `502 Bad Gateway` (it does a live API call during create, and the PR is **not** created when it fails), resolve the handle explicitly — `gh api user --jq '.login'` — and pass it as `--assignee <login>` on the retry.
- **Milestone.**
  - If the linked issue/task has a milestone, reuse it.
  - Otherwise ask the user to pick one. Fetch open milestones via `gh api repos/linq2db/linq2db/milestones?state=open` and present a **numbered list** (so the user can reply with just a number) in this order:
    1. The **next-version milestone** (matching `<Version>` in `Directory.Build.props`, or the closest upcoming version) — always first.
    2. Remaining **versioned** milestones (titles starting with a digit, e.g. `6.x`, `7.0.0`), sorted by version.
    3. **Non-versioned** milestones (e.g. `Backlog`, `In-progress`), sorted alphabetically by title.
- **Creating the PR from outside the branch's worktree.** Branch work lives in a worktree while the shell's cwd stays in the primary clone, and `gh` has **no `-C`** — so the reflex is `cd <worktree>; gh pr create …`, which the compound-command PreToolUse hook rejects on the `;`. Don't `cd`: `gh pr create` needs no checkout of the branch at all. Pass `--repo linq2db/linq2db`, `--head <branch>` (the `<owner>:<branch>` form also works and is what you need for a fork), and an **absolute** `--body-file` path — a relative one resolves against the primary clone, so a body written into the worktree's `.build/.agents/` is silently not found.
- **CI run proposal.** After `gh pr create`, propose running the full provider matrix on Azure Pipelines via a `/azp run test-all` comment. See [`ci-tests.md`](ci-tests.md) for the trigger syntax and when a narrower `/azp run test-<dbname>` makes more sense. Wait for the user to confirm before posting the comment.

### Immediately after `gh pr create`: check the diff shape

**Check a new PR's diff shape immediately after `gh pr create`, before writing the body.** `commits` count and the file list, one `gh pr view <n> --json commits,files` call. A branch created off *another branch* that is destined for squash-merge shares no commit with master once that merge lands, so GitHub computes the diff against the merge base and re-adds every file the parent branch introduced: a 40-line change was published as **373 additions across 9 commits**, unreviewable. The content would have merged correctly, which is why nothing else catches it. This happened three times in one session before the check became habitual — the fix is cheap (rebuild the branch on master, one commit) and the detection is one call. Related: [`pr-and-push.md`](pr-and-push.md) → *After every successful push*.

### Setting a PR's project-board lane

linq2db PRs are tracked on org **Project #8 "PR Review Queue"** (id `PVT_kwDOAA01hc4BZqGZ`). The `Status` field (id `PVTSSF_lADOAA01hc4BZqGZzhUnP5s`) has options: `Todo` · `In Progress` (`47fc9ee4`) · `Waiting For Review` · `In Review` · `Done`. "Work In Progress" lane = **In Progress**. When the user asks to put a PR in a lane:

```
gh project item-add 8 --owner linq2db --url <pr-url> --format json   # returns the project item id
gh project item-edit --id <item-id> --project-id PVT_kwDOAA01hc4BZqGZ \
  --field-id PVTSSF_lADOAA01hc4BZqGZzhUnP5s --single-select-option-id <option-id>
```

Re-fetch option ids via `gh project field-list 8 --owner linq2db --format json` if they ever drift.

### Checking PRs and their baselines PRs for conflicts with master

For a whole project-board lane, run [`review-queue-conflicts.ps1`](../scripts/review-queue-conflicts.ps1) (`-Status 'In Review'` by default): it does everything below and returns one table. For **every** open baselines PR regardless of lane, pass `-AllBaselines`: it also names each one's conflicting files and flags baselines PRs whose linq2db PR already merged (`staleSources`, see [`baselines-repo-layout.md`](baselines-repo-layout.md) → *The other direction*). The mechanics, for a single PR:

`gh pr list --json mergeable` is reliable on linq2db, but on `linq2db/linq2db.baselines` it returns `UNKNOWN` for nearly every PR: GitHub computes mergeability lazily, and nobody opens those PRs. `UNKNOWN` is "not computed", not "conflicting". Ask for them by number in one aliased GraphQL query, which computes and returns real values:

```
gh api graphql -f query="{ repository(owner:\"linq2db\", name:\"linq2db.baselines\") { a:pullRequest(number:2259){number mergeable} b:pullRequest(number:2257){number mergeable} } }" --jq ".data.repository[] | [.number, .mergeable] | @tsv"
```

A baselines PR is `baselines/pr_<n>` for linq2db PR `<n>`. For a `CONFLICTING` linq2db PR, `git merge-tree --write-tree --name-only origin/master origin/<head>` names the conflicting files without a checkout. (2026-11-06: 17 of 18 open baselines PRs read `UNKNOWN` from `gh pr list`; the GraphQL query returned `MERGEABLE` for all nine that were asked about.)

### Several related PRs active in one session

With a main PR and its offloads each in its own worktree, pin an unnamed push / `/azp run` / commit instruction to the PR the user's *primary goal* concerns, and confirm the target when ambiguous. (#5710, #5614)

### Extending an open PR

Commits that extend an open PR's scope go on that PR's branch, not a new parallel branch. When a review session surfaces an ancillary fix (apostrophe-escape bug found while reviewing #5463, a test regression caused by the PR, a missing guardrail) and the user asks for it as a follow-up, push it onto the PR's existing head branch — don't create a sibling `feature/*` branch and propose a second PR. Mechanics:

- **Check the PR is still open before the push: `gh pr view <n> --json state`.** On `MERGED` or `CLOSED`, GitHub has usually deleted the branch, and the push recreates it as a stray branch with no PR. Branch from `origin/master` and open a new PR instead. A `* [new branch]` line from a push meant as a follow-up means the PR was already gone. (#6563 session: a follow-up to #6588, merged an hour earlier, recreated `infra/layout-sweep-fail-on-chains`. The branch was deleted and the change moved to #6590.)
- Check `gh pr view <n> --json maintainerCanModify,headRepository,headRefName`. If `maintainerCanModify: true` and `headRepository` is a fork, add the author's fork as a git remote if not already present (`git remote add <owner> https://github.com/<owner>/<repo>.git`) and push via refspec: `git push <owner> <local-branch>:<headRefName>`. The PR auto-updates with the new commit. Propose a body update when the new commit extends the PR's originally described scope (follow the [After every successful push: PR body check](#after-every-successful-push-pr-body-check) flow above).
- If `maintainerCanModify: false`, stop and ask — either the author has to apply the change themselves, or the work needs a separate PR. Don't unilaterally open a parallel branch when the intent was a follow-up commit.
- **An org-owned fork can never enable `maintainerCanModify`.** GitHub offers the "allow edits by maintainers" checkbox only for forks owned by a *user*, so on an organization's fork the flag is `false` permanently and "ask the author to turn it on" is not one of the two options above — the separate PR is the only route. Confirm with `gh pr view <n> --json isCrossRepository,headRepositoryOwner`: cross-repo plus an organization head owner settles it. Recipe: branch off `origin/master`, `git cherry-pick <their-sha>` (keeps their authorship in `git log`), add the follow-up work as further commits, open the PR with `Supersedes #<n>`, and comment on the original explaining *why* it moved — otherwise it reads as the maintainer quietly taking the work over. Leave the original open; the author or the merge closes it. (Surfaced on #5804, from the `TLabWest` org fork → #5813.)
- **`maintainerCanModify` only gates *fork* PRs.** Check `isCrossRepository` (`gh pr view <n> --json isCrossRepository,headRepositoryOwner`) first: for a **same-repo** PR branch (`isCrossRepository: false`, head owner `linq2db`), `maintainerCanModify` is irrelevant — anyone with repo write pushes straight to `origin <headRefName>` (with user approval). Don't apply the "stop and ask" rule above to a same-repo branch. (PR #5604: `maintainerCanModify: false` but same-repo — a regression-test commit pushed directly to `feature/prefer-client-calculation`.)
- When pushing to someone else's fork, neutralize accidental pushes afterward if the remote is no longer needed (`git remote set-url --push <owner> no_push` as a guard, or `git remote remove <owner>` if you want it gone). Confirm with the user which — "disable" can mean either.
- **A large fix to an open PR goes on a child branch, not straight onto the PR's head.** When the follow-up grows past a small commit (many edits, amendments, its own review rounds), branch off the PR's head (`fix/<slug>`), push it and open a draft PR *into the PR branch*. CI and review run there, and it merges into the parent PR only after the maintainer reviews it, so unproven edits stay out of the PR under review. Stacked-base mechanics: [*Syncing a branch: the base is not always `master`*](#syncing-a-branch-the-base-is-not-always-master) above. (#5673, 2026-10-29.)

**Two branches' code in one tree is a merge into the branch that owns the work, never a new third branch.** A merge made on a stray branch is recoverable with no file churn: `git -C <worktree> switch -C <owning-branch>` moves the owning branch onto the merge commit (which already contains it); then delete the stray branch and note that the worktree directory keeps the stray name. Report a layout the session itself created as its own mistake, with the fix, not as an external blocker. (#5708, 2026-09-20: a `…-desugar-probe` branch held the merge of two pivot branches and was then reported as blocking a plan step.)

### Renaming a branch that is the head of an open PR closes the PR

GitHub's branch rename (UI, or `POST repos/<o>/<r>/branches/<b>/rename`) updates the *base* branch of open PRs but **closes** a PR that uses the renamed branch as its *head* — it does not retarget head-side PRs. The old name then resolves only as a redirect, so the closed PR **cannot be reopened** (`reopenPullRequest` fails with "Could not open the pull request"). Recovery is a fresh PR from the renamed branch (reuse the old PR's title/body via `pr-body-edit.ps1`, link back), which loses the original review thread. So **defer a curation / feature branch rename until after its open PR merges** — no head-side PR to close then — or accept the new-PR cost. (Surfaced renaming `infra/claude-curation` → `infra/agents-curation`: it closed PR #5521; #5670 replaced it.)

### Pull requests on a security-advisory private fork

A temporary private fork (the one GitHub creates for a security advisory) is not an ordinary repo, and two limits surface only when you try:

- **A PR must target the default branch.** Any other base fails: `gh pr create` reports *"Base ref must be a branch … Head sha can't be blank"*, the REST call `POST repos/<o>/<fork>/pulls` returns HTTP 422 with `base` `invalid`. A review stack therefore cannot chain its bases: every layer PR targets `master` and shows the stack up to that layer, its body links the layer's own commit for review, and at publish all but the top PR are closed (the fork merges every open PR at once). Building such a stack: [`stack-split.md`](stack-split.md).
- **Comments cannot be posted through the API** (*"This action is forbidden on workspace repositories"*), so `gh pr close --comment` fails before it closes anything. Close with plain `gh pr close`, and put the pointer in the bodies of the PRs that replace it.

(2026-12-05: both measured while opening a four-layer review stack; the plan had assumed stacked bases from documentation that said the behaviour was not documented.)

### Committing into another repo with `git -C`

Two traps when committing into the corpus submodule or `../linq2db.baselines`: under `git -C <repo>`, `-F <path>` is resolved **against that repo**, so an absolute path to a file in your own tree dies with `fatal: '<path>' is outside repository` — use `-F -` with a stdin heredoc instead. And `-F -` must come **before** the `-- <pathspec>`: written as `commit --only -- <pathspec> -F -`, the `--` swallows the flag and git reports `pathspec '-F' did not match any file(s)`. (6.5.0, hit consecutively.)

### `git commit --amend` takes the whole index

Amend with `--only -- <pathspec>` whenever anything else is staged: files staged for *later* commits otherwise land in the amended one. The tell is the amend's file count; recover with `git reset --soft HEAD~1` and a pathspec re-commit. (#5795, #5614)

**In the primary clone's `.claude`, make a new commit instead of amending.** Another session can commit between your commit and the amend, and the amend then rewrites its commit. (#6724: a plan edit was amended into another session's merge.)

### Amending a commit on a non-checked-out branch with a dirty current tree

Don't `stash` → `switch` → `--amend` → `switch -` → `stash pop` — the pop can conflict on overlapping files. Use **`pwsh -NoProfile -File .claude/scripts/amend-branch-commit.ps1 -Branch <branch> -Message <text>`** (`-MessageFile <path>` for multi-line; `-Sign` if the original was GPG-signed). It reuses the branch tip's tree (a message/metadata amend — content unchanged), rebuilds the commit object preserving the original author, and atomically retargets the ref with the old-SHA safety check — all while staying on the current branch.

### Splitting two logical changes that share a file into separate commits

`git add -p` / `git add -i` are unavailable (interactive flags aren't supported in this environment), so "one change = one commit, explicit pathspec" needs a non-interactive route when both changes land in the same file. **Reach for [`stage-hunks.ps1`](../scripts/stage-hunks.ps1) first** — `-ListOnly` maps the hunks of `git diff HEAD`, `-Hunks <n,…>` stages them into the index, and the working tree stays in the state you verified; re-run `-ListOnly` after each commit, and read `git diff --cached` before committing, since an insertion right next to an edited line lands in the same hunk. `-Split` handles the contiguous addition-only case; for anything else, `-CutFile <path> -Cut '<start>|||<end>'` stages the working copy with the later change's spans removed — exact regardless of hunk boundaries. **Stage and commit in separate calls, never `;`-chained in one:** a PowerShell `;` runs the next command after a script throws, so when `stage-hunks.ps1` refused a hunk whose context line repeats, the chained `commit` ran on an empty index and the next `add; commit` took both changes under the second message. (#5913 round 2; undone with `git reset --soft HEAD~1`.) Snapshot-and-replay is the last resort:

1. Copy the finished file to `.build/.agents/<task>-<file>.bak` (PowerShell tool — `Copy-Item`).
2. `git checkout -- <file>` to return it to `HEAD`.
3. Re-apply **only** change A with `Edit` (a `Read` first — the checkout invalidates the harness's file state).
4. `git commit -F <msg> -- <paths-for-A>` — the explicit pathspec form commits those paths only, no staging step.
5. Copy the snapshot back over the file, then `git commit -F <msg2> -- <paths-for-B>`.
6. `git status --short` to confirm the tree is clean and nothing was left behind.

Cheaper than reordering the work, and it keeps each commit's diff reviewable on its own. Used on #5761 to separate a dependency-pin rescope from an unrelated removal, both in `Directory.Packages.props`.

### Merging master into a feature PR — recurring conflict recipes

**Before resolving "conflicts" GitHub reports, check whether the local branch already has master.** GitHub
compares the *pushed* head, so a branch merged with master locally but not yet pushed still shows conflicts.
`git fetch origin master`, then `git merge-base --is-ancestor FETCH_HEAD HEAD` (exit 0 = already contained):
pushing is then the whole fix. (#5707: the PR showed conflicts while the local branch was 158 commits ahead of
the pushed one and 0 behind master.)

**After resolving one conflicted file, list what is still unmerged before building or committing:**
`git diff --name-only --diff-filter=U`. The merge output names every conflict, but the one you went to resolve is
rarely the only one; `PublicAPI.Unshipped.txt` conflicts alongside almost any branch that adds API. A build
launched on the half-resolved tree compiles conflict markers, and the commit refuses with "unresolved conflict".
(#6110, 2026-12-01: `SqlServerFunctionsTests.cs` resolved and a test run launched while `PublicAPI.Unshipped.txt`
still held markers.)

**After merging master into a branch that adds a provider to an existing group, run the tests the merge brought in on
the new provider before pushing.** Master's new tests were written against the group's old members; on this branch an
`IncludeDataSources(AllAccess)` test also runs on `Access.LibRed.*`, which nobody on master could run. List the merge's
new methods (`git diff HEAD^1 HEAD -U0 --output=<file> -- Tests/`, then `Grep` `^\+\s+public (async Task|void) \w+\(`)
and run them on the new configs. (#5956, 2026-11-10: 2 of #6203's 261 cases failed on LibRed — a bool parameter stored
as -1, a DISTINCT sort-key flip.)

**The mirror: a PR that adds a member to an `All<Family>` constant changes the gates of every open PR too.** Master's
own gates get narrowed in that PR; an unmerged branch's gates cannot be, and turn red at its next master merge. Before
merging such a PR, list open PRs whose diff names the constant (`gh pr list --repo linq2db/linq2db --state open --json
number`, then `gh pr diff <n> --patch` and grep `TestProvName.All<Family>\b`) and leave a note on each. (#5956 → #6170:
`AllAccess` gained the LibRed contexts, and 14 of #6170's `ThrowsCannotBeConverted(AllAccess)` refusal gates failed on
LibRed, which runs those queries.)

**A conflict with a merged PR that solved part of the same problem is a design overlap, not a text conflict.** Resolve
it, then find out which of the branch's own rules master still needs before keeping them. Run the branch's tests on
merged master alone, on the merged branch, and on the merged branch with one rule switched off at a time
(`worktree-probe-arms.ps1 -MutateFile`, with `-ExpectTests` naming the tests the answer rests on). A rule whose removal
turns nothing red goes, and so does public API that only served it. A rule can also hide a gap that a simpler one
closes, so trace the test that does turn red before keeping the rule for it. (#6185, 2026-12-19: #6444 had taken over
most of its cache rules. 13 arms cut the source change from 402 added lines to 351 and removed a new member of a public
interface.)

When syncing `origin/master` into a long-lived feature PR — or when merging a batch of sibling PRs one
after another so each inherits the previous ones — these collisions recur:

- **Check mergeability before pushing a follow-up onto a branch that is behind master.** Run `git merge-tree --write-tree --name-only origin/master HEAD` first; a conflict there — typically `PublicAPI.Unshipped.txt`, where both sides add lines at the top — means the push turns a mergeable PR into a conflicting one, and `azp-run.ps1` then refuses `/azp run`. Merge master into the same push instead of discovering it at trigger time. (Surfaced on #5946: a review-fix commit adding an `ErrorHelper` constant to a branch 20 commits behind master cost a second merge-and-push before `test-all` could start.)

- **A file both sides touched can auto-merge cleanly and still not compile — compute that set and build before pushing.** The `SqlProviderFlags` ordinal case below is one instance of a general hazard: git merges by hunk, so two *disjoint* refactors of the same type splice together with no conflict and no marker. Enumerate the at-risk set before pushing — `git diff --name-only $(git merge-base HEAD origin/master) origin/master` intersected with the same against `HEAD` — and build the projects it names. When the intersection is only the files that already conflicted, there is nothing left to check; anything beyond them is a silent-splice candidate. A build is not enough when master rewrote what the branch relies on: also run the branch's tests that cover the intersected files, and `Grep` the branch's added lines and the PR body for members master deleted since the merge-base (the `-` side of `git diff <merge-base> origin/master`). (#6033: the build passed because a writer-less `QueryInfo.Context` survived #5673; the tests failed, and an added comment kept citing the removed `ConvertSkipTake`.) (Surfaced merging the 6.5.0 milestone: on #5873 `Tests/Tests.Analyzers/AnalyzerVerifier.cs` took master's `editorConfig` injection *and* the branch's extracted `RunAsync(source, withLinqToDB, referenceAssemblies, expected)` — the parameter was used at the call site but never threaded through the signature, so `CS0103` reddened both `Build and pack` and `Analyzer tests` for a full CI round. On #5877 the same intersection returned only the one conflicted file, and that push was green first try.)

- **A ban master added since the branch point fails the merged branch in Release only.** Run `git log --oneline $(git merge-base HEAD origin/master)..origin/master -- Source/BannedSymbols.txt Tests/BannedSymbols.txt`. When it lists anything, grep the branch's own added lines for the newly banned members, and rewrite them in the merge commit with the replacement the ban message names. Spell it exactly as the message does: `Shouldly.Should.Throw`, never a bare `Should.Throw` inside `Tests.*`, where it binds to `Tests.Should` (CS0117). Then build the edited project with `-c Release -f net10.0` before handing over the push. The textual merge is clean, and a Debug build passes. (#5901: #6330 banned `Assert.Throws` after the branch was cut. The branch's 9 calls were rewritten in the sync merge, and the first rewrite used bare `Should.Throw`, costing a 7-minute build.)

- **A test master renamed, moved or deleted, while the branch added attributes to it, resolves to master's test plus the branch's attribute lines.** In a rename conflict (`HEAD` holds `[Attr]` + the old signature, master the new `[Test(Description = …)]` + signature), keep master's lines and insert the branch's attribute lines, with their comments, just above master's signature. For a modify/delete conflict on a test file master retired, find where each test went with `git grep -n "issues/<n>" origin/master -- Tests` (the retired file's tests carry their issue URL in `Description`), move the branch's lines to the new site, then `git rm` the old file. Both are mechanical across many files, so script them and leave anything that does not match the pattern for hand resolution. When both sides appended members at the same place (end of a fixture), keep both blocks with the shared closing brace between them. (2026-12-03: a private branch's master merge met #6463's `Issue<N>` retirement in 16 test files carrying the branch's rejection-mark attributes.)

- **A conflict in `Build/licenses/generated/THIRD-PARTY-NOTICES.*.txt` is never resolved by hand.** Resolve `components.json` and the prose first, `git checkout --theirs` the generated file, then run `third-party-notices.ps1 -Action generate` and `-Action check`. (#6162 × #6163: both PRs retired a `Redist/` component; the regenerated file came out as master's SQL CE change on top of the branch's HANA removal.)

- **A provider group the branch split widens again with every master merge.** When the branch narrows a group, such as `AllAccess` → `AllNativeAccess` once it adds a provider to `AllAccess`, master's new tests still use the old name, so their auto-merged lines silently include the added provider. Only conflicted lines get looked at. After the merge, list the incoming lines that use the old name with `git diff -U0 <pre-merge> <merge> -- Tests`, and decide each by running it on the added provider. An exclusion or expected failure it passes narrows to the split group; one it fails keeps the old name. Includes and behaviour branches are checked in the same run. (#5969: 56 incoming `AllAccess` lines, 25 narrowed, 14 kept, three includes narrowed; one kept group was the #6193 concat loop, which ran the test host out of memory on LibRed.) The converse hits a branch that merges such a split from master: its own gates on the widened group now cover the added provider, with no conflict to flag it. After the merge, diff `Tests/Base/TestProvName.cs` between the old and new merge base, `git grep` the branch's added lines (`git diff -U0 <new-merge-base> HEAD -- Tests`) for each group whose value changed, and run those tests on the added provider. (#6257: two #6215 Jet gates on `AllAccess` tripped "passed but gated" on LibRed after #5956; narrowed to `AllNativeAccess`.) A branch that changes a provider's SQL has the same blind spot for master's *new* gates on that provider: after each master merge, list the incoming gate lines that name its groups (`git diff -U0 <pre-merge> <merge> -- Tests`) and run them on that provider. (#6257: #6463's `AllAccessLibRed` gate on `ComposedViewsWithGroupedOuterJoins` passed under the branch's `IsNestedJoinsSupported = false`.)

- **After resolving, read every hunk of each conflicted file that reverts master's side.** `git diff origin/master -- <file>` after the merge shows exactly what the branch keeps against master, so a resolution that took the branch's line over a later master change shows up as a revert there. That includes a rename, a widened list or a new `#if` arm, none of which looked related while the conflict was being resolved. On a branch that drops a TFM, master's incoming `#if NET<N>_OR_GREATER` arms get inventoried rather than stripped: when `NET<N>` is gone, its arm's content usually belongs in the netstandard2.0 `#else`, which is the asset that runtime resolves now. (#5942: a merge brought back master's pre-#5996 `sqlserver2016.cmd` slnx item, and stripping a merged `NET8_0_OR_GREATER` arm left the netstandard2.0 SAP HANA probe list without the `.Net.v*` client names.)

- **`git checkout --theirs/--ours -- <file>` takes that side's *whole* file, not just the conflicted hunks.** The other side's clean hunks in the same file vanish without a trace (`git diff MERGE_HEAD -- <file>` comes back empty). Resolve the markers by hand. If it already happened, `git checkout -m -- <file>` recreates the conflict. Use `--theirs` only for files whose whole content is meant to come from one side (generated files, trampolines). (#6145: `UpsertBuilder.cs` lost the branch's `TryGetRootMappingSchema` hunk.)

- **A conflict-free forward merge needs no worktree.** Merging a synced parent into a stacked child whose worktree is gone (or was never made) is three plumbing calls: `git merge-tree --write-tree <child-sha> <parent-sha>` (prints the tree, or names the conflicts and exits 1), `git commit-tree <tree> -p <child-sha> -p <parent-sha> -m "Merge … into <child>"`, then `git push origin <new-sha>:refs/heads/<child>`. That is a fast-forward of the child, so no force is involved. Nothing is checked out or built, so apply the both-sides-touched check above to the files the merge reports as auto-merged (`--messages` lists them), and let the push's CI build be the build check. Fall back to a worktree when there is a conflict to resolve. (2026-10-16, #5956: two forward merges in the .NET 11 stack, the first with one `CreateData.cs` auto-merge, its GitHub build gate green 6/6.)
- **Sibling analyzer PRs collide on every additive rule registry — resolve in rule-id order.** Two PRs each adding a diagnostic conflict on `Source/LinqToDB.Analyzers/AnalyzerReleases.Unshipped.md` (shipped `L2DB1xxx`) or `Source/CodeGenerators/AnalyzerReleases.Unshipped.md` (repo-internal `LINQ2DB0xxx`), *plus* the rule table in `Source/LinqToDB/readme.md` and both the table and the per-rule prose section in `Source/LinqToDB.Analyzers.CodeFixes/readme.md`. All four are pure both-sides appends: keep both sides, ordered by rule id, and confirm the ids themselves don't collide — they normally don't, because each PR reserves its own block. (Surfaced merging the 6.5.0 milestone: #5870's `L2DB1003`/`L2DB1004` + `LINQ2DB0002`/`0003` collided with #5873's `L2DB1002` across three files, then with #5877's `LINQ2DB0004`–`0006` across one.) **When two open PRs do claim the same id, each keeps a contiguous block:** the PR that renumbers moves its whole block past the other's, and the two sessions agree the split before either commits. Build any id quoted in a message from `Rule.Id`, so a renumber is a descriptor edit plus test markup. (#6145 × #6151: both claimed `LINQ2DB0007`; #6151 kept 0007–0009, #6145 moved to 0010/0011.)
- **`LinqOptions` (positional record) params: update all five sites.** A master-vs-PR collision on its parameter list (both sides add options before the trailing param) recurs on most option-adding PRs. Keeping *all* new params means updating, consistently: (1) the **primary constructor** param list, (2) the **copy constructor** assignments, (3) the **`ConfigurationID`** hash `.Add(...)` calls, (4) **`PublicAPI.Unshipped.txt`** (the full ctor signature *and* the `Deconstruct` signature, in source param order), and (5) the **binary-compat shim** — the `Deconstruct` shim's trailing `out _` discard count must equal the number of params added after the shim's last named one. A Release `net10.0` build of `Source/LinqToDB/LinqToDB.csproj` validates both the ctor/Deconstruct arity and the RS0016 PublicAPI match. (Surfaced on PR #5450: master added `PreferClientCalculation`, the PR added `DefaultEagerLoadingStrategy` + `ImplicitCollectionLoading`.)
- **A merge that inserts a parameter *ahead* of an existing optional one breaks positional callers silently — convert them to named arguments.** When resolving a method-signature conflict by keeping params from both sides (e.g. the PR's pre-build `adjustArguments` hook *and* master's post-build `transform` hook on `TranslateWindowFunction`), an auto-merged caller that passed a *later* argument **positionally** now binds it to the wrong slot. A Release build catches it only when the types differ; a same-type mis-bind compiles and runs wrong. After such a merge, audit every caller of the widened method and switch later positional args to **named** (`transform: f => …`). (Surfaced syncing PR #5468: master's `TranslateRowNumber` passed its ROW_NUMBER-cast lambda positionally, which would have bound to `adjustArguments` after the merge added it ahead of `transform`.)
- **Merging an end-appended serialized enum keeps the master side's members first.** Enums whose ordinals are serialized over the LinqService wire (`QueryElementType`, etc.) get new members appended at the end on both sides. When master and a feature branch both append, order the resolution as *master's members first, then the branch's* — never interleave — so master's already-shipped ordinals don't shift. (Surfaced syncing PR #5468: master's `SqlCteField`/`SqlCteTableField` placed before the PR's `SqlKeepClause`.)
- **`SqlProviderFlags` property + `[DataMember(Order=N)]` collision — keep master's ordinal, renumber the branch's.** When master and a feature branch both add a `SqlProviderFlags` property with `[DataMember(Order = N)]`, they collide on the same `N` (the next free ordinal at each side's branch point). Resolution: keep master's property at its `N`, and renumber the branch's new flag(s) to the next genuinely-free ordinal — `Grep` `DataMember\(Order = ` across the file first (a pre-existing high ordinal may already occupy `N+1`). The same conflict recurs at the `GetHashCode` and `Equals` bodies (both sides add their flag to the XOR / `&&` chain): keep both, order-independent. `PublicAPI.Unshipped.txt` collides as a pure both-sides addition — keep both additive blocks, drop only the `<<<`/`===`/`>>>` markers. **Then verify the resolution instead of eyeballing it: `git diff origin/master -- Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` must show *only* your side's lines as additions, with master's untouched.** Retyping or re-indenting entries while clearing the markers can silently alter the other side's text, and these lines are long, near-identical API signatures differing by one type name — exactly what a visual check slides over. (Surfaced syncing #5725: resolving the both-sides block rewrote master's `WithMaxSqlLengthForBatch(…) -> LinqToDB.Data.BulkCopyOptions!` as `-> LinqToDB.DataOptions!`; the `git diff` caught it before the merge commit, nothing else would have until CI.) A Release `net10.0` build of `Source/LinqToDB/LinqToDB.csproj` validates the result (and catches an MA0029 if the new flag added a second `.Where`). (Surfaced syncing PR #5643: master's `IsDistinctOnSupported` and the PR's `IsUpdateOutputSupported`/`IsAffectedRowsCountSupported` all claimed `Order = 75`.) **The collision does not always present as a conflict, so treat it as a post-merge check rather than a resolution step.** When the two properties land in different regions of the file, git auto-merges cleanly, and the duplicate ordinal then survives a green Release build *and* a green non-remote test run — nothing local reads the ordinals. protobuf-net refuses to build the contract at runtime, so every remote call fails: the fingerprint is a `test-all` where roughly a third of all tests fail, all of them `.LinqService`, all `Grpc.Core.RpcException : Status(StatusCode="Unknown", Detail="Exception was thrown by handler.")`, with the server-side frame in `ProtoBufMarshallerFactory.ContextualSerialize`. After *any* master merge touching `SqlProviderFlags`, assert it directly instead of trusting the absence of conflict markers — `grep -oE 'DataMember\(Order = [0-9]+\)' Source/LinqToDB/Internal/SqlProvider/SqlProviderFlags.cs | grep -oE '[0-9]+' | sort -n | uniq -d` must print nothing. (Surfaced syncing #5725: the branch's `SupportsPredicateInFunctionValuePosition` and master's newer `IsUpdateOutputRowsSupported` both at `Order = 77`, auto-merged without a conflict → build 23183, 218882 failures. Renumbering to the next free ordinal fixed it; confirmed red→green by putting `77` back and re-running two `.LinqService` tests.)
- **`BuildFlags` / `ProjectFlags` members added on both sides collide on the same bit — keep both, renumber the incoming one.** Both are `[Flags]` builder enums whose new members take the next free `1 << N`, so two PRs that each add one conflict in `BuildFlags.cs`, `ProjectFlags.cs` (members *and* the modifier list in the type's `<summary>`) and `ProjectFlagExtensions.cs` (one `Is…` helper each). Keep both sides and move the incoming member to the next free bit in each enum. The bit values are free to change: `ExpressionBuildVisitor.GetProjectFlags` maps `BuildFlags` to `ProjectFlags` by name, and nothing serializes them. Then build `Source/LinqToDB/LinqToDB.csproj -c Release -f net10.0`, where the `ProjectFlags` analyzer (`LINQ2DB0004` / `LINQ2DB0005`) checks the purpose/modifier split against `GetProjectFlags`. (#6581 × #6577, 2026-12-18: the branch's `ForLoadWith` / `RowReadLater` and master's `ForJoinedProjection` both took `BuildFlags` 1<<12 and `ProjectFlags` 1<<14; `ForJoinedProjection` moved to 1<<14 / 1<<16.)
- **After release prep empties `PublicAPI.Unshipped.txt`, take master's file plus only the branch's own entries.** `/release-publicapi` moves Unshipped into Shipped, so master's side of the conflict is empty while the branch's side carries every entry it inherited from earlier master merges; the "keep both" rule above would re-add shipped members. The branch's own lines are the `+` lines of `git diff $(git merge-base HEAD MERGE_HEAD) HEAD -- Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt`. Write master's file plus those lines (keep its BOM and CRLF), confirm `git diff origin/master -- Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` shows only them, then run the Release `net10.0` build. (Surfaced syncing #5949 after the 6.5.1 prep, #6114: master's side was `#nullable enable` alone, the branch's side about 60 shipped entries plus its own 4.)
- **A branch forked before the corpus-submodule migration (#5735) collides on the root trampolines.** Master turned root `AGENTS.md` / `CLAUDE.md` into pointers into the `.claude/` submodule and deleted the in-repo `.agents/` tree, so any older branch hits these in sequence. **(1) `AGENTS.md` conflicts** — resolve with `git checkout --theirs -- AGENTS.md`; master's trampoline always wins, those files are marked *do not edit*. If the branch had added a *rule* to its copy, that rule moves to the corpus (`.claude/AGENTS.md`, pushed to the agents repo) — never back into the trampoline; check whether `.github/copilot-instructions.md` already carries it before assuming it's lost. **(2) `.githooks/pre-commit` accepts the merge commit** — since #6692 a staged `.claude` gitlink or `AGENTS.md` / `CLAUDE.md` that equals the merged branch's version (`MERGE_HEAD`) passes, so taking master's entries needs no `--no-verify`. The merge brings that hook into a branch older than #6692 too, as long as `.githooks/pre-commit` itself merged cleanly. If the hook still refuses, the staged entry differs from master's: compare `git ls-files -s -- AGENTS.md CLAUDE.md .claude` with `git ls-tree origin/master -- AGENTS.md CLAUDE.md .claude` and take master's. (Before #6692 both were false positives that needed `--no-verify`: #5678, #6642.) **(3) The branch's own `.agents/**` edits become modify/delete conflicts.** Keep master's deletion (`git rm` the paths). Before that, save the branch's changes with `git diff MERGE_HEAD...HEAD --output=<file> -- .agents`, and port them into `.claude/` under the defer-until-merge rule ([`agent-rules.md`](agent-rules.md) → *The corpus is a submodule*). Check the conflict list for source files master *moved* in the meantime as well: they also show as modify/delete, and the branch's hunk has to be re-applied at the new path by hand. (Surfaced syncing #5707: four `.agents/` files, plus `Commands/HelpCommand.cs`, which master had moved to `Commands/Help/`.)
