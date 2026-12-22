# Claude Code setup

Claude Code configuration for this project lives under `.claude/` — the single agent-instruction source shared with Codex (`AGENTS.md`) and Copilot. It is a **real directory**, mounted as a git submodule (see *The corpus is a git submodule* below), which is exactly where Claude Code hardcodes discovery of skills / subagents / hooks / rules / settings. Every path in these docs is spelled relative to the linq2db repo root, which is also what an agent's tool calls resolve against.

> **Fresh-clone note.** `git clone` leaves `.claude/` as an **empty directory** unless you pass `--recurse-submodules`; an unpopulated submodule is not a deletion, so `git status` reads clean and the only symptom is that no skills, rules or instructions load. Populate it with `git submodule update --init`, then **`git -C .claude switch master`** — `update --init` checks out the gitlink SHA as a *detached HEAD*, and a corpus commit made there lands on no branch (the refresh hook fast-forwards the content either way, so the detachment is otherwise invisible). Then `git config core.hooksPath .githooks` to enable the auto-refresh and guard hooks. Same trap in a new `git worktree` — see [`worktree.md`](worktree.md) → *Bootstrapping `.claude/` in a worktree*.
>
> **Populating the submodule does not fully repair the session that found it empty — restart the agent.** The two halves behave differently, and only one of them is load-once:
>
> - **The always-loaded instruction set** (the root `CLAUDE.md` trampoline's imports — `AGENTS.md`, `.claude/CLAUDE.md`, `agent-rules.md`) is resolved **once, at session start**, and is *not* re-read when `.claude/` appears. A session that started against an empty corpus keeps running with no project rules however many files land on disk afterwards. This is the load-bearing half: it reads as "the corpus is broken" rather than "restart".
> - **Skill discovery can refresh mid-session** — measured 2026-07-31 in the session that performed the migration: right after `git submodule update --init`, the harness re-issued its skill list from the newly-populated corpus (a deleted skill vanished, reworded descriptions updated) while the always-loaded set stayed on the pre-migration copy. But it is not guaranteed — the reviewer of linq2db#5735 saw a freshly-initialized submodule with all 34 skills present still report `kb-status` as an unknown skill.
>
> So don't reason from either behaviour: restart is the only way to be sure both halves match what's on disk.

- `.claude/skills/<name>/SKILL.md` — project-specific skills invocable as `/<name>`. The full catalogue (one row per skill, with staleness signals for the periodic ones) lives in [`/chores`](../skills/chores/SKILL.md); skills are also visible to Claude Code at session start via the system-reminder list. To know "what runs when", read either of those — don't maintain a parallel list here.
- `.claude/agents/<name>.md` — subagent contracts invoked from skills (e.g. `code-reviewer`, `kb-architect`).
- `.claude/scripts/*.ps1` — PowerShell Core helpers used by skills and subagents (multi-step `gh` / `git` orchestrations live here, not in raw Bash chains). Authoring contract: [`script-authoring.md`](script-authoring.md).
- `.claude/docs/*.md` — reference material linked or imported from `CLAUDE.md`. `agent-rules.md` is auto-imported into every Claude Code session; the others are linked and loaded on demand.
- `.claude/rules/*.md` — path-scoped conditional rules. A rule with a `paths:` frontmatter glob list loads into context only when Claude opens/edits a file matching one of its globs (a rule with no `paths:` loads at session start like `CLAUDE.md`). Use these to auto-surface guidance that only matters for specific source trees — e.g. `cross-cutting-core.md` points at the `code-design.md` AST/translator invariants when editing `Source/LinqToDB/**/SqlQuery/**` or `**/Translation/**`. Frontmatter schema is `paths:`-only (undocumented keys risk a strict parser dropping the rule).
- `.claude/hooks/*` — opt-in PreToolUse / PostToolUse / SessionEnd hooks (`.ps1` and `.js`). **Nothing in the corpus registers them** — there is no committed `settings.json`, so they fire only if you wire them yourself in `.claude/settings.local.json` or `~/.claude/settings.json`. Until then they are inert, which is why the docker-tracking rule in [`agent-rules.md`](agent-rules.md) tells you to verify the state file rather than trust the hook. (Distinct from linq2db's `.githooks/`, which are *git* hooks for the submodule — see below.)
- `.claude/settings.local.json` — **gitignored**. Personal project-level overrides: permissions allowlists, hook wiring, model/effort preferences, env vars. Created on demand; `{}` is a valid starting content.

The project deliberately does **not** commit a `.claude/settings.json`. Hooks, statuslines, and global preferences belong in your user profile (`~/.claude/`), not in the repo. That means nothing in the repo enforces the agent-side rules — compliance depends on you (and any hooks you install personally; see the Bash command rules in `.claude/docs/agent-rules.md`).

Settings precedence: project-local `.claude/settings.local.json` > user-level `~/.claude/settings.json` > Claude Code defaults.

**Any new per-user setting the corpus grows must be gitignored, and this is the precedent to copy.** The corpus is a public repo shared by every clone, so a settings file committed into it ships one person's choices to everyone. Before adding a settings file of your own — a skill's preferences, a per-tool model pin, a workflow toggle — decide whether its content is a *project fact* (belongs in a tracked doc) or *one person's choice* (gitignored, recreated by a first-run prompt). Ask the same question the existing entries already answer: would another maintainer be surprised to inherit this? Add the path to `.claude/.gitignore` **when you create the file**, not after someone notices. (Surfaced 2026-09-01: `/work-plan`'s `plans/config.json` — which critic model, and when the critic runs — was created and committed, so the maintainer's preferences travelled to every clone. The fix was one `.gitignore` line and a `git rm --cached`; the first attempt at it invented a committed-default-plus-local-override split that nobody had asked for. *"if it is user config - it should be gitignored"*.)

## The corpus is a git submodule

`.claude/` is a submodule pointing at [linq2db/agents](https://github.com/linq2db/agents) — the corpus has its own repo and its own history, so corpus churn never touches linq2db's. linq2db tracks only `.gitmodules`, the `.claude` gitlink, `.githooks/`, and two root trampolines.

**`.gitmodules`**

```
[submodule ".claude"]
	path = .claude
	url = https://github.com/linq2db/agents.git
	branch = master
	update = merge
	ignore = all
```

- `branch = master` + `update = merge` are what make the checkout *follow the corpus tip* instead of the recorded gitlink: `git submodule update --remote --merge` fetches `agents/master` and merges it in, and `merge` mode is a no-op when the submodule is already ahead (plain `checkout` mode would detach and **rewind** it).
- `ignore = all` — the gitlink is a bootstrap pointer, not a version pin, so the superproject must not nag about being behind it. `all` is required: `ignore = dirty` still reports *committed* differences from the gitlink and would leave linq2db permanently dirty. It also stops `git add .` from staging a gitlink bump (that needs `git add --force .claude`).
- **What `ignore = all` hides:** new corpus commits, uncommitted corpus edits, and untracked files inside `.claude/`. Superproject `git status` says nothing about the corpus — use `git -C .claude status`, `git submodule summary`, or `git status --ignore-submodules=none` when you need to see it.
- **Never set `submodule.recurse=true`.** `checkout --recurse-submodules` ignores `update = merge`, detaches the submodule and rewinds it to the stale gitlink.

**Hooks** (`.githooks/` in linq2db, enabled per clone with `git config core.hooksPath .githooks`)

- `post-checkout` / `post-merge` / `post-rewrite` → `_refresh-corpus.sh`: fast-forwards `.claude/` to the corpus tip after a branch switch, pull, or rebase. It skips when `.claude/` has uncommitted tracked changes (never clobbers in-flight corpus work) and always exits 0 — a `post-checkout` failure would become the `git checkout`'s exit status. **So one uncommitted corpus edit, from anyone, stops a clone's `.claude/` advancing, with no message.** Before trusting a plan on resume, run `git -C .claude fetch` and check `status -sb`; fast-forward with `merge --ff-only` when behind. (#6265: a plan read and edited 7 commits behind `master`, missing an amendment and two test obligations.)
- `pre-commit`: refuses a staged `.claude` gitlink bump and refuses staged edits to the root `AGENTS.md` / `CLAUDE.md` trampolines. Both are deliberate-action gates, overridable with `git commit --no-verify`.

**Editing the corpus.** Edit files under `.claude/`, then commit **inside** the submodule and push to `agents/master` (`git -C .claude add <pathspec>` / `commit` / `push`). Nothing lands on a linq2db branch and the gitlink stays put. Per-worktree bootstrap: [`worktree.md`](worktree.md) → *Bootstrapping `.claude/` in a worktree*.

**A corpus edit that documents a source PR's new convention waits until that PR merges.** An unmerged PR can still change its commands, flags or approach, and the submodule gives the edit no way to ride the PR's branch anyway. Park the drafted change as a comment on the source PR — the target files, the diff in a `<details>` block, and why it waits — because the PR comment is the durable queue and a session note is not; apply it after the merge. On an explicit maintainer request to land feature-coupled curation with the code, push the corpus commit at merge time instead. (#5614, 2026-08-08: a master sync dropped four such edits; #1553: *"add them to feature pr now"*.)

**Trampolines.** linq2db's root `AGENTS.md` and `CLAUDE.md` are generated pointers into the corpus — Codex reads root `AGENTS.md` natively, and Claude Code's root `CLAUDE.md` carries the whole always-loaded import set (`.claude/AGENTS.md`, `.claude/CLAUDE.md`, `.claude/docs/agent-rules.md`). Imports stay at the superproject root because a *nested* import's resolution root is unspecified. Edit the corpus copies, never the trampolines; adding a new always-loaded file is the one corpus change that also needs a linq2db commit.

**The corpus moves under you in both directions.** The user curates it from other sessions, so an *uncommitted* edit you apply can be silently wiped by their commit or working-tree reset — commit it in the same turn (when asked to) or re-verify it survived; while they are actively curating, prefer *proposing* the edit. The reverse also bites: the checkout **advances**, so a script's contract can gain the capability you are working around, with nothing in your own transcript marking it (the tell is a push reporting a range that starts from a commit you never fetched). An earlier read of a script header is evidence about *when you read it*, not about what the script does now — re-read it, or `git -C .claude log -1 -- <script>`, before hand-rolling a workaround; a third repetition of the same multi-step workaround is the signal to re-check. (#5880)

**A corpus push publishes other sessions' commits too.** Parallel sessions commit into the same clone, and a push carries every local commit below yours. Before `git -C .claude push`, run `git -C .claude log --oneline origin/master..HEAD` and name each commit you didn't author; one that belongs to work still in flight (its session has uncommitted edits in the same area) is the user's call to publish. (2026-10-13: one such commit went out unannounced with a corpus-trim push.)

**A pathspec commit takes the whole file, other sessions' edits included.** In a tree several sessions edit (the corpus, `~/.claude-shared`), read `git diff -- <file>` in one call and commit in the next, so there is a chance to stop. If the diff holds edits you didn't make, commit only your own hunks or ask. (#6197: two review-queue files were committed in the same call that printed their diff size, and another session's changes went in under the wrong message.)

**The corpus index is shared too — commit by pathspec, never the bare index.** A parallel session's bare `git -C .claude commit` takes whatever is staged, yours included. Commit tracked files with `git -C .claude commit -F <msg> -- <paths>` (no separate `add`); a new file is `add`ed and committed by pathspec in back-to-back calls. (#6162: `plan.md` / `gaps.md`, staged one call before the commit, landed in #5843's `e6bc2a4`.)

**A rejected corpus push while another session has uncommitted corpus edits: merge, don't rebase.** `git -C .claude pull --rebase` refuses on a dirty tree, and `--autostash` stashes and restores the other session's file under it. Run `git -C .claude fetch origin master`, check that `git -C .claude diff --name-only HEAD...origin/master` doesn't overlap the dirty files, then `git -C .claude merge --no-edit origin/master` and push. The merge leaves their working-tree files untouched. (#5983 round 5.)

**A dirty, behind primary corpus: work in a scratch checkout.** When `git -C .claude status -sb` shows `behind` and another session's uncommitted files overlap the incoming commits, the merge above refuses and a stash would touch their work. Add a detached checkout of upstream instead — `git -C .claude worktree add --detach .build/.agents/corpus-<id> origin/master` — and read, edit, commit, `merge --no-edit origin/master` and `push origin HEAD:master` there. Run `work-plan.ps1` from it with `-PlansRoot <checkout>/plans`, so plans and scripts are the current ones. Remove it (`git -C .claude worktree remove`) once its pushes land; the primary clone catches up on its user's next pull. (#6037 round 2: two plan commits and the ledger fixes pushed this way, with `plan-critic.md` and `dead-ends.md` dirty in the primary.)

**Your own commit, clean tree: one call.** When the rejected push carries only commits you made, `corpus-push-one.ps1 -Commit <sha>` (once per commit, oldest first) fetches, rebuilds on `origin/master` and pushes, with no merge commit; then `git -C .claude pull --rebase origin master`. Hand-roll the fetch → diff → merge sequence above only when another session's uncommitted edits are in the tree. (#6130: four rejected pushes in one session cost 16 calls and three merge commits.)

## Agent-agnostic corpus guidance lives elsewhere

Guidance that applies to **any** agent maintaining this corpus — authoring long instruction docs ("lost in the middle" placement), the supply-chain risk of editing skills/hooks/agents, and the eval-harness proposal — has moved to [`maintaining-the-corpus.md`](maintaining-the-corpus.md). The rule for treating untrusted fetched agent/editor config as executable is in [`AGENTS.md`](../AGENTS.md) → *Security*. This file keeps only the Claude-Code-specific harness mechanics below.

## Permission allowlist syntax

When adding entries to `permissions.allow` in `.claude/settings.local.json`:

- **Prefix-match wildcard is space-then-asterisk**, not colon-then-asterisk: `Bash(git fetch *)` — *not* `Bash(git fetch:*)`. The `:*` form is obsolete; current Claude Code matching expects ` *`, and the rest of the file already uses ` *` consistently.
- **Exact-match patterns carry no wildcard at all**: `Bash(git status)` — not `Bash(git status*)` and not `Bash(git status:*)`.
- PowerShell-script entries follow the prefix convention: `Bash(pwsh -NoProfile -File .claude/scripts/<name>.ps1 *)`. Inserting `-NonInteractive` between `-NoProfile` and `-File` breaks the prefix match — see [`agent-rules.md`](agent-rules.md) → *Permission-friendly patterns*.
- **PowerShell rules match the invocation as written.** `& .claude/scripts/x.ps1`, `& ./.claude/scripts/x.ps1`, `.claude/scripts/x.ps1` and `pwsh -NoProfile -File .claude/scripts/x.ps1` are four different prefixes, and each one in use needs its own rule.
- **Scanning transcripts for candidates: extract first, group second.** Write the tool calls (project, tool, command) to a JSON file under `.build/.agents/`, then count from that file with plain string splits and a dictionary. One script that did both, splitting commands with regexes, was still running after 10 minutes on 50 sessions (2026-12-19).
- **Allowlist target is `settings.local.json`, always.** This project doesn't commit a `.claude/settings.json` — every allowlist-touching skill (`/fewer-permission-prompts` and any future ones) writes into `.claude/settings.local.json`, even when the skill's own default points at `settings.json`. Do not create `settings.json`. Merge into the existing local file, dedupe against what's already there, and don't reorder unrelated keys.

## Harness mechanics the corpus relies on

A few Claude Code internals that several `.claude/` rules quietly depend on — documented here so the rationale is visible (behaviors observed on the v2.1.x line; re-verify if the harness changes):

- **A background subagent can't show a permission dialog, so a gated action becomes a silent `deny`.** An agent spawned to run in the background that hits a permission-gated tool gets it auto-denied rather than queued for approval. This is *why* [`agent-rules.md`](agent-rules.md) → *Agent guardrails* says to frame subagent prompts to allow failure and to verify subagent output with `git status` — a background agent that "couldn't" may simply have been denied a tool, not actually blocked by the task.
- **Compaction paraphrases; it does not preserve recent turns verbatim.** When context auto-compacts, prior turns are replaced by a summary plus recently-accessed files — in-context recall of an exact string, line number, or decision is lossy afterward. Persist load-bearing facts to disk (`.build/.agents/…`, the knowledge base, a doc) rather than trusting they survive a compaction. This underwrites the *Temp files* rule and the KB's existence.
- **One tool call failing cancels its dependent siblings in the same batch.** Batch only genuinely independent calls in a single turn (the harness system prompt's own batching rule); a dependent call chained into a parallel batch can be cancelled when an earlier sibling errors, so true dependencies stay sequential.
- **`bypassPermissions` still protects `.claude/`, `.git/`, and shell-config paths.** Even with permissions bypassed, edits to those trees stay gated. The guard is keyed on the literal `.claude/` path, which now *is* where the corpus physically lives — so it covers the whole corpus again (under the previous `.claude` → `.agents` symlink layout, an edit addressed to the resolved target slipped past it). Don't lean on it as the only safeguard for corpus edits; it gates the write, it doesn't review it.

A fuller reverse-engineering of these internals (context-management tiers, autocompact buffer, hook return codes) is external write-up territory, not corpus material — the four above are the ones a rule here leans on.
