# Audit-agents per-check rules

Per-check rules invoked from [`/audit-agents`](../skills/audit-agents/SKILL.md) → step 2 ("Run the checks"). The skill's orchestration (enumerate corpus → run checks → assemble report → offer patches → report) lives in the SKILL.md; the rules below are the body of step 2.

Each check produces zero or more finding records of the shape defined in the SKILL.md ("Run the checks" intro). Run them in parallel where possible; checks are mostly independent.

## 2a. Dead-reference check

**Markdown links: run `pwsh -NoProfile -File .claude/scripts/check-corpus-links.ps1`** rather than resolving them by hand. It walks every tracked `.md`, handles both corpus link conventions (superproject-relative `.claude/docs/foo.md` and file-relative `../AGENTS.md`), and returns `{ checked, skipped, broken: [{ file, target, line }] }`. Targets owned by the superproject (`Source/**`, `linq2db.slnx`, `CONTRIBUTING.md`, …) come back as `skipped`, not broken — they legitimately don't exist in a standalone corpus clone.

Two known-noisy classes in its `broken` list, both pre-existing rather than new drift: KB area files link `INDEX.md` siblings that were never generated, and `](url)` / `](<sampleUrl>)` placeholders inside prose parse as links. **Compare the count against the previous run instead of expecting zero** — a jump is the signal.

**Section references: run `pwsh -NoProfile -File .claude/scripts/check-corpus-anchors.ps1`.** The link script resolves the *file* half only; this one resolves every `<doc>.md → *Section*` / `→ **Lead-in**` reference against the target doc's headings and bold spans, and returns `{ checked, skipped, broken: [{ file, line, doc, name }] }`. `plans/` and `knowledge-base/` are skipped (`-IncludeFrozen` scans them). Expect zero: a hit is a renamed or relocated section, fixed by retargeting the reference to wherever the rule now lives.

For the reference kinds the scripts don't cover — `@path` imports in the root `CLAUDE.md` trampoline (check the exact path; see §2b), bare `path]` references, and inline `file:line` citations in `.md` / `.ps1` — resolve against the repo root by hand. Skip external URLs (`http://`, `https://`, `mailto:`) and absolute paths outside the repo.

Proposed fix (mechanical when the file was renamed and there's one plausible new target; creative when ambiguous): suggest the new path or ask.

## 2b. Trampoline-drift check

The corpus is a git submodule at `.claude/`, so linq2db's root `AGENTS.md` and `CLAUDE.md` are the only corpus-dependent files *outside* the corpus — and the only place its load order can rot silently, since a corpus commit can't touch them. Check three things:

- **Every `@` import in the root `CLAUDE.md` resolves** — a `@.claude/<path>` naming a file the corpus no longer has means that content stopped loading. Error, mechanical fix (retarget or drop the import).
- **The import set matches what the corpus declares.** `.claude/CLAUDE.md` states the always-loaded set (`.claude/AGENTS.md`, `.claude/CLAUDE.md`, `.claude/docs/agent-rules.md`); the trampoline must carry exactly those, in that order. A corpus file added to that declaration without the matching trampoline edit is an error — it reads as loaded and isn't. Note the fix needs a **linq2db** commit, not a corpus one.
- **Neither trampoline carries substantive rules.** They are pointers: a heading, the import list, a do-not-edit note. Normative content there is invisible to the corpus's own history and to `/audit-agents`' other checks — flag it as an error with the fix being "move it into the corpus".

Also confirm `.github/copilot-instructions.md` is **self-contained** — GitHub-side Copilot review reads the linq2db repo, where submodule content isn't checked out, so a rule it must honour has to be inline rather than behind a `.claude/` link. A pointer for humans is fine; a pointer standing in for the rule is a warning.

## 2c. Template-gap check

For each `.claude/skills/*/SKILL.md`:

- Frontmatter exists and contains `name:` and `description:`.
- H1 (`# <name>`) exists.
- A section with any of these headings exists: "When to run", "When to use", "Trigger", "Scope".
- A section with any of these exists: "Steps", "Workflow", "Procedure".

Missing frontmatter field → error. Missing H1 → error. Missing "When to run"-ish → warning. Missing "Steps"-ish → warning. Missing "Don'ts" / "Don't" / "Do not" (a numbered `N. Do not …` step heading counts) → info.

For agents (`.claude/agents/*.md`) the frontmatter must contain `name`, `description`, `tools`, and `model`. The body should contain an "Inputs" or "When invoked" section. Flag missing frontmatter fields as error; missing body sections are info-level at most.

**Subagent model checks (extension of frontmatter validation):**

- **`model:` set explicitly.** Field missing or empty → error. Every subagent pins its model so it doesn't silently inherit the parent's model — leaving it unset leaks model selection between contexts and makes audit/cost analysis fragile.
- **Recognized short name.** `model:` value not in `{opus, sonnet, haiku, fable}` → error. Specific full IDs like `claude-sonnet-4-6` pin to a point release that ages out; suggest the short name in the proposed fix unless the user explicitly indicates they want version-pinning.
- **Model fit** (warning, `fixKind: creative`). Convention: `opus` for heavy synthesis (`code-reviewer`, `review-gap-attributor`), `sonnet` as default for moderate analysis (`baselines-reviewer`, `test-writer`, `kb-research`, `kb-architect`, `kb-historian`, `kb-issue-detector`), `haiku` for narrow execution (`test-runner`, `kb-github-curator`), `fable` **only** for an independent adversarial channel whose value depends on *not* sharing the author's priors (`plan-critic` attacks the author's plan; `goal-checker` judges a PR's premise apart from the session that will review or write it). Flag when the assignment looks off — e.g. a review / audit / synthesis subagent (description contains "review", "audit", "judgment", "compare") pinned to `haiku`, or a pure-execution subagent (description is dominated by "run", "fetch", "execute" without a synthesis step) pinned to `opus`. Flag `fable` on an authoring or breadth agent: the point of that pin is the model *difference*, not extra capability, so it earns nothing outside a cross-model critique. The user owns the call; surface as creative so they can keep, change, or override.
- **Cross-model pins are host-dependent.** `plan-critic`'s effective model is chosen per host tool and stored in `.claude/plans/config.json`, and `goal-checker`'s in `skills/goal-check/config.json`; each frontmatter value is the Claude Code default, not a universal one. Don't flag a mismatch between either file and the frontmatter — the skill passes the model explicitly on dispatch, which is what actually applies. Either file's value is also allowed to be `never` or `ask` instead of a model id (see [`work-plan.md`](work-plan.md) → *Settings* and the `goal-check` skill's model step), so a config carrying no model pin is a user preference, not a defect — and both are gitignored, so on most clones they are absent entirely.

Proposed fix for missing-section / scaffold gaps: mechanical — suggest the scaffold of the missing section pulled from the median existing skill. The body still needs the author's content (creative).

## 2d. Duplicated-rule check

Grep-and-compare. For each of the following "canonical rule" patterns, find every occurrence and check for wording divergence:

- Branch-naming rules (who owns them: `AGENTS.md` → *Creating a new branch* states the schema; `.claude/docs/agent-rules.md` → *Creating a new branch* points at it). If both state the *schema* with different words, flag as duplicated-rule; if one is the authoritative statement and the other is a one-line pointer, that's fine.
- Commit / push / PR approval rules.
- Bash chaining / permission-friendly patterns.
- GitHub content-editing guardrails.
- Memory system rules.
- Build-server / process-kill prohibitions (no `dotnet build-server shutdown`, no bulk `Stop-Process` on `dotnet` / MSBuild / VBCSCompiler / `csc`) — and, generally, any rule a `PreToolUse` hook enforces: a doc that still *recommends* the blocked command is a contradiction even though the hook makes it harmless. Grep for the command itself, not the rule's wording — the 2026-10-10 audit missed six such recipes because none of them shared phrasing with the prohibition.

This is not a full-text dedup — it's a fixed list of "rules that must live in one place". Update the list in this doc when a new cross-cutting rule appears. Proposed fix: creative — propose canonical location + pointer in the other file; user confirms.

**Contradiction, not just divergence.** The check above catches the *same* rule worded differently. Also flag the harder case: two rules that **conflict** — one doc says "always X", another says "prefer not-X" in the same circumstance, or a rule and its cross-referenced detail doc have drifted to opposite guidance. A contradiction is more dangerous than a duplicate (the agent can't satisfy both) and won't surface as near-identical text, so a grep for shared phrasing misses it — compare the *guidance*, not the wording. Surface both locations and the conflict; **fixKind: creative** — the user decides which wins.

**Layers above the corpus.** Contradictions are not only corpus-internal. Also compare the corpus against (a) the user-global `CLAUDE.md` (read-only — the audit reports, the user decides which layer moves) and (b) the auditing agent's **own harness system prompt**, which is in its context. Two shapes: a corpus rule that **conflicts** with a higher layer (Anthropic's worked example: a base "leave documentation as appropriate" vs a skill's "DO NOT add comments" — the model spends effort reconciling them), and a corpus rule that merely **restates** the harness (the deleted *Batch independent tool calls*, 2026-10-13) — pure always-loaded cost. Quote both texts in the finding. **fixKind:** creative.

**Boundary smell (info).** While scanning, flag a doc or `CLAUDE.md` section that reaches deep into a *neighboring* subsystem's internals it isn't about — e.g. the branching section restating SQL-AST invariants, or a skill doc embedding another skill's procedure. This usually means a rule landed in the wrong file; propose relocating it to the owning doc with a pointer left behind. Distinct from the duplicated / contradiction cases above — here the content may be correct but mis-placed. (Don't over-fire: a one-line pointer into another doc is the intended pattern, not a smell.)

## 2e. Retired-path check

`Grep` the corpus for path-ish tokens (`Source/\S+`, `Tests/\S+`, `Build/\S+`, `Data/\S+`, `.claude/\S+`) and check each against `Glob`. Flag tokens that look like paths and don't resolve. Skip ones inside code fences that are illustrative examples (common pattern: `Source/LinqToDB/...` as a placeholder). **`.claude/…` tokens only resolve when the submodule is populated** — in a fresh clone or a non-bootstrapped worktree every corpus path reads as retired, so confirm `.claude/AGENTS.md` exists before trusting a batch of `.claude/` findings.

**Names, not only paths.** A rule can keep recommending an API that a linq2db PR removed, and no path check sees it. Collect the backticked identifiers that docs, rubrics and agents tell the reader to *use*: test attributes and their properties, test-harness helpers, `SqlProviderFlags` members, MSBuild properties, workflow inputs. Look each one up with `git grep -w <name> origin/master`. No hit is a finding, unless the text itself calls the name removed or historical. (2026-12-19: `testing.md` and a rubric rule still demanded `RequiresBaselines`, removed by #6061 in October, and that day's audit had passed both files.)

Distinguish: a path that never existed (probably an example) vs. a path that clearly used to exist. Heuristic: if the parent directory exists and the filename has the standard repo shape (`<PascalCase>.cs`, `<kebab>.md`), it's likely a real retired path.

Proposed fix: mechanical when a rename with one plausible target; creative otherwise.

## 2f. Terminology-drift check

`Grep` for each glossary-listed variant (`sub-agent`, `slash command`, `user-initiated`, `database driver`, `DB adapter`, and the off-convention product-name casings `linq to db` / `LINQ to DB` outside code fences — the convention is `Linq To DB`). Flag occurrences. Proposed fix: mechanical single-word replacement, but skip flagging legitimate uses inside code fences or when the variant is in a quoted user prompt / external tool name.

## 2g. Refactor-candidate check

Line-count-driven, with stricter thresholds for the **always-loaded payload** — `CLAUDE.md` plus every doc reachable via `@import` chain from it. Those bytes are paid on every conversation, so a 100-line CLAUDE.md or a 250-line auto-imported doc deserves a louder signal than a fat skill that only loads when invoked.

**Always-loaded (warning, fixKind: creative):**

- `CLAUDE.md` over 100 lines — propose moving verbose sections into focused `.claude/docs/<topic>.md` files, leaving one-line pointers in their place. Sections already shaped as a single-line pointer don't count toward the budget; focus the proposal on the long-form sections that drive the count up.
- Any doc reachable via `@<path>` from `CLAUDE.md` over 250 lines (e.g. `.claude/docs/agent-rules.md`) — propose splitting by topic. Keep the most-referenced sections inline; move lower-traffic sections (large recipes, niche gotchas, single-use procedures) into focused docs and replace with a pointer.

For each always-loaded oversize finding, propose a concrete split (which sections move where, what pointer stays). The `proposedFix` is the per-section breakdown rather than a single unified diff — the user picks how aggressive to be.

**Aggregate always-loaded footprint (info, fixKind: manual-only):** independent of any single-file threshold, also compute and **report** the total size of the always-loaded payload — `CLAUDE.md` plus every doc reachable via the `@import` chain from it (currently the root `CLAUDE.md` trampoline + `.claude/AGENTS.md` + `.claude/CLAUDE.md` + `.claude/docs/agent-rules.md`) — in both lines and KB. Every conversation pays this on startup, so the cumulative number is the signal even when each file is individually under budget. Emit an info finding when the total exceeds **60 KB** (🟡) and a warning when it exceeds **90 KB** (🔴) — these match the `chores` *Context budget* thresholds. (2026-10-10: ~86 KB across the four files after a shrink from 97 KB — watch, not green.) The fix is the same per-section relocation as the single-file findings, applied across whichever always-loaded file is the largest contributor; surface the number so growth is trackable run-over-run, don't propose a specific diff.

**Measured startup tokens (info, opt-in: two short paid requests).** Only when the user picks it, here or in `/chores`. Run `.claude/scripts/startup-tokens.ps1`, compare with the record below, name what grew, and propose replacing the record with the new numbers. Compare runs on the same model only. `-Settings '<json>'` shows what a settings change would save before making it. The totals include the user's own memory index and skills. (2026-12-23, `claude-opus-5-6`: repo 61,504, empty folder 26,833, repo adds 34,671.)

**Skill / agent description budget (info, fixKind: creative).** Every skill's and agent's `description` is in the always-loaded listing, so it is paid like `CLAUDE.md`. Run `pwsh -NoProfile -File .claude/scripts/skill-descriptions.ps1`: report the total (chars and estimated tokens) beside the always-loaded footprint above, and list each description over **300 characters** with a proposed shortening that keeps what the skill does, when to use it, and its trigger phrases. A sub-skill dispatched by name from an orchestrator (the `release-*` set) needs no trigger phrasing. (2026-10-13: 17.6 k chars, ≈6.8 k tokens, 28 over budget, after the release set went 6,965 → 2,250.)

**Per-skill / per-script (info, fixKind: manual-only):**

- `SKILL.md` over 250 lines — suggest factoring shared procedure into `.claude/docs/`.
- Two skills whose procedures overlap by more than half (heuristic: share > 50% of H3 section titles) — suggest a shared doc.
- `.ps1` over 300 lines with no helper functions in `_shared.ps1` — suggest extracting.
- `.claude/docs/*.md` referenced by exactly one skill — suggest inlining.

Per-skill / per-script findings stay manual-only — log the candidate with a one-line rationale, don't propose a specific patch.

## 2h. Memory-promotion check

Inspect the user's auto-memory store for entries whose content would help every agent on this codebase, not only the current user. Promote those into `.claude/` so the rule lives where it can be reviewed, version-controlled, and applied to other contributors' agent sessions (Claude / Codex / Copilot); leave personal memories where they are.

**Locate the memory directory.** Read the path from this session's `# auto memory` system-prompt section. If the directory doesn't exist or `MEMORY.md` is absent / empty, skip the check entirely (zero findings — never fabricate candidates).

**Per-entry triage.** For each pointer in `MEMORY.md`, `Read` the linked memory file. Read the frontmatter `type:` plus the body. Classify by type:

| Type | Promotion candidate? | Heuristic |
|---|---|---|
| `user` | Never. | User-personal by definition (role, knowledge profile, preferred response style). Promoting these is a category error — they describe one human, not the codebase. |
| `feedback` | Sometimes. | Project-truthy when the rule is **incident-driven** ("we got burned when…", "CI rejects X because…", "`dotnet test` needs `--project` under MTP…") or **tooling-driven** (shape-of-tool requirements that any agent on this repo would hit). Personal when the rule is a **preference** ("I like terse responses", "no apologies"). The `**Why:**` line is the strongest signal — incidents and tool failures generalise; tastes don't. |
| `project` | Sometimes. | Project-truthy when the fact is **durable and codebase-relevant** — a milestone driving prioritisation, a stakeholder ask shaping scope, a long-running initiative. Skip when the fact is **conversation-scoped** ("currently fixing #5414") or about the user's own queue. |
| `reference` | Sometimes. | Project-truthy when the pointer is to a **project-shared resource** — a Linear board, dashboard, or wiki for *this* repo / service. Skip when it's a **personal tool** the user uses to organise their own work. |

**Per candidate, propose a target location.** Match content shape to the canonical destination — the user picks, but lead with a concrete suggestion:

| Memory shape | Likely destination |
|---|---|
| Workflow rule with **Why:** + **How to apply:** (mid-task discipline, agent guardrail) | `.claude/docs/agent-rules.md` (new bullet under the matching section) |
| Architecture / design fact about the codebase | `.claude/docs/architecture.md` or `.claude/docs/code-design.md` |
| Skill-specific rule that only applies inside one skill's flow | the relevant `.claude/skills/<name>/SKILL.md` (its `Don'ts` or workflow section) |
| Cross-cutting external resource pointer | `CLAUDE.md` (top-level reference list) or the most relevant doc |
| Subagent-level rule | the subagent's `.claude/agents/<name>.md` |

**Severity:** info. **fixKind:** creative — promotion always needs a voice rewrite (first-person → imperative, "I" → "the agent", drop user names) and a placement decision the audit can't make alone. Surface the proposal; don't auto-apply.

**The audit never edits the memory file.** Promotion is a one-way copy: write the rephrased rule into `.claude/`; the user decides separately whether to keep, rewrite, or `/forget` the memory entry. Removing memory is the user's prerogative — even when the same content has just been promoted to project level.

## 2i. Wordiness check

Surface prose that could be tightened without losing operational meaning. Scope: `CLAUDE.md`, `.claude/docs/*.md`, `.claude/skills/*/SKILL.md`, `.claude/agents/*.md`. Triggers:

- **Multi-restatement.** Same fact introduced 2+ ways within one section ("The rule. / The principle. / The why. / The how. / The example.") — collapse to one statement + at most one example.
- **Paragraph where bullets fit.** Three or more sequential sentences each carrying one independent rule — refactor to a bulleted list.
- **Motivation preamble.** A multi-sentence context paragraph preceding a self-explanatory rule. The motivation belongs in a `**Why:**` line; the wind-up does not.
- **Restating example.** An example that paraphrases the prior paragraph rather than illustrating a separate case.
- **Soft hedges with no exception.** "typically" / "generally" / "usually" / "mostly" / "in most cases" that don't carve out an actual exception — delete, or replace with the concrete case.
- **Redundant pointer.** A "see also [other doc]" added immediately after content already linked once in the same section.

**Severity:** info. **fixKind:** creative — wordiness rewrites are judgment calls. Surface candidates with a 2-3 line proposal naming where the cut would land and what stays. Never auto-shrink — operational meaning is easy to lose if the cut moves a load-bearing clause.

**Skip when:**

- File total length is under 100 lines and there's no other refactor-candidate finding on it (small docs aren't worth nitpicking).
- The verbose section is an incident-trace example ("Surfaced 2026-05-15 on PR #5521 — …"). Those carry context that wouldn't survive compression.
- The file is a `.claude/docs/release/*.md` per-package note (intentionally factual, accrues per release).

## 2j. Stale-model-workaround check

`Grep` the corpus for rules whose stated justification is compensating for a model *limitation* — phrasings like "the model can't", "the model tends to", "to stop the agent from", "because Claude / the LLM is bad at", "models often fail to", "guard against the agent". The premise is the large-codebases insight (Anthropic): instructions written to work around an older model's weakness can become constraints once the model improves, so they deserve periodic re-test.

**This is the lowest-confidence check — keep the bar high.** A rule is a candidate only when *both* hold:

- Its rationale is explicitly a model-capability compensation (not a domain fact, repo convention, or external-tool constraint — those don't expire with model upgrades).
- A more capable current model plausibly no longer needs it, OR the workaround visibly costs something (extra steps, suppressed capability, forbidden-by-default behavior).

Do **not** flag: incident-driven rules ("we got burned when…"), tool-shape requirements (`gh --body-file`, MSYS path-mangling, allowlist syntax), or codebase invariants (column-aligned formatting, cross-cutting internals). Those are stable regardless of model.

**Severity:** info. **fixKind:** creative — never propose deletion. The finding is a prompt to *re-test the underlying assumption against the current model*; surface the rule, name the model-era premise, and suggest a concrete cheap experiment to confirm whether it still holds. The user decides whether to relax, keep, or annotate it. When kept, suggest dating it ("verified still needed against <model> on <date>") so the next audit can skip re-litigating it.

## 2l. Stale-command check

Run `pwsh -NoProfile -File .claude/scripts/check-corpus-commands.ps1`. For every `.claude/scripts/<name>.ps1 -Param …` in a tracked `.md` / `.ps1` / `.js` it checks that the script exists and that each `-Param` binds to its `param()` block (exactly or as a unique prefix, as PowerShell binds it), and that every `Skill('<name>')` names a corpus skill. `Build/…/scripts/` paths belong to the superproject and are skipped; `plans/` and `knowledge-base/` too (`-IncludeFrozen`). Its `unknownSlash` list — backticked `/name` mentions matching no corpus skill — is informational: most are Claude Code built-ins or user-level skills.

Expect zero `broken`. **Severity:** error — following the instruction fails. **fixKind:** mechanical when the param block has one plausible match (the 2026-10-13 first run found `-ProjectPath` where the script declares `-SolutionPath`), creative otherwise. The prompt-audit inspiration ranks stale paths and stale commands first for the same reason: a broken instruction costs a failed call every time it is followed.

## 2m. Older-model prompting style

Prompt **form** written for older models, which current models follow more literally than intended (Anthropic, *Reducing cost and improving performance*, 2026-09, and the Claude Code `prompt-audit` it describes). `Grep` for:

- **Emphasis inflation** — all-caps `MUST` / `NEVER` / `ALWAYS` / `CRITICAL` / `IMPORTANT` used as emphasis rather than as a defined severity term; report density per file, not every hit.
- **Thoroughness rituals** — "be maximally thorough", "double-check", "verify twice", "re-read everything before answering".
- **Forced scratchpads** — "think step by step", "write your reasoning first", "before answering, list…" where the step adds nothing the model would not do.
- **Emphasis by repetition** — the same rule stated in several files so it "sticks" (older models needed it; now it is cost, and a drift risk — overlaps §2d).
- **Stale few-shot examples** — an example whose identifiers, paths or output shape no longer match the current code or script contract.

**Do not flag** a capitalised word that is a defined term (`MAJ`, `MIN` severities; `MUST` inside a quoted RFC-style spec), Claude Code's documented thinking keywords, or a repeated rule that is a deliberate one-line trigger pointing at its owning doc (the `agent-rules.md` pattern).

**Severity:** info. **fixKind:** creative — propose the plainer form; never mass-rewrite, since some emphasis marks a rule that was genuinely broken in practice (check the rule's incident note before softening it).

## 2n. Overdue-corpus-edit check

A corpus edit that documents a linq2db PR waits until that PR merges, and the parked edit is easily forgotten. `Grep` `deferred: corpus` in `.claude/plans/*/plan.md`; a row that landed reads `deferred: landed …` and does not match. For each plan find its PR (the plan key is the branch name with `/` as `-`) and read its state from the KB's `github/prs-index.json` or `gh pr view`. A row whose PR has merged is a finding. Name the files the row lists, and whether the edit already landed under another commit: then only the row needs updating.

**Severity:** warning. **fixKind:** creative: the parked text is checked against master before it lands ([`pr-and-push.md`](pr-and-push.md) → *On PR merge*).

## 2o. Ineffective always-loaded rule

Scope: the always-loaded set only (§2g), where every line is paid for in every conversation. A rule is a candidate when removing it would probably change nothing:

- **Default behaviour.** The agent does it without being told, or the harness prompt already says it (§2d).
- **Bare pointer.** The line only names a rule in another always-loaded file and adds nothing to it.
- **Outdated premise.** The stated reason no longer holds (a prompt that no longer appears, a tool that changed). Check the premise by running it.
- **Pointer nobody follows.** Count, in recent transcripts, the sessions that met the trigger and those that opened the target. A low rate for a rule that matters means moving its key lines to where the work happens (a `paths:` rule, a skill step), not deleting it.

**Do not flag** a rule that cites an incident. Look at the commit that added it too (`git -C .claude log -S '<phrase>'`), because the incident is often recorded only there.

**Severity:** info. **fixKind:** creative. "The agent does this anyway" is a judgement, not a measurement: say so in the finding, and give the bytes saved.

## 2k. Stale-memory-reference check

A read-only companion to the 2h memory-promotion check. Where 2h asks "should this memory be promoted into `.claude/`?", this check asks "does this memory still describe reality?" — auto-memory entries (and recalled-memory `<system-reminder>` blocks) reflect what was true when written, and a memory that names a file, function, flag, path, or identifier that has since been renamed or removed will actively mislead.

**Locate the memory directory** the same way as 2h (read the path from this session's `# auto memory` system-prompt section). If absent / empty, skip entirely (zero findings).

**Per-entry resolution.** For each pointer in `MEMORY.md`, `Read` the linked file and extract concrete repo references — backticked or path-shaped tokens: file paths (`Source/…`, `Tests/…`, `.claude/…`), type / method / member names, MSBuild property or feature-flag names, skill / agent names. For each, verify it still exists: `Glob` for paths, `Grep` for identifiers (scope the search to the plausible area to keep it cheap). Flag the memory entry when a load-bearing reference no longer resolves.

**Distinguish** a genuinely retired reference from an illustrative or historical one — a memory describing a *past* incident ("#5513 was…") legitimately names artifacts that may be gone; only flag when the memory is stated as *current* guidance whose anchor has moved.

**Severity:** info. **fixKind:** manual-only — the audit never edits, deletes, or rewrites memory (same hard boundary as 2h). Surface the entry, name the dangling reference, and note the likely current target if there's an obvious rename. The user decides whether to update the memory, `/forget` it, or leave it. Do not auto-patch and do not route through any memory-writing path.
