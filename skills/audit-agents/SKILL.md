---
name: audit-agents
description: Audit the linq2db `.claude/` corpus and the AGENTS.md / CLAUDE.md / copilot-instructions.md entry points for duplicated rules, dead references, terminology drift, retired paths, SKILL template gaps, trampoline drift and corpus-worthy memory. Severity-ordered report; patches only after confirmation.
---

# /audit-agents

User-triggered static audit of the `.claude/` tree and the per-agent entry points. Treats agent instructions as code that can rot: duplicated rules drift apart, links break when files move, terminology slides ("agent" → "subagent" → "sub-agent"), and skills miss sections that make them harder to invoke consistently. This skill doesn't guess at intent — it enumerates observable problems and asks before touching anything.

## Scope

**In-scope.** Everything under `.claude/` plus the repo-root per-agent entry points:

- `AGENTS.md` — canonical shared contributor core; read natively by Codex, imported by Claude, referenced by Copilot.
- `CLAUDE.md` — Claude Code entry point; imports `AGENTS.md` + the Claude overlay at session start.
- `.github/copilot-instructions.md` — Copilot entry point; points at `AGENTS.md`.
- `.claude/docs/*.md` — long-form references imported by skills/agents.
- `.claude/agents/*.md` — subagent contracts.
- `.claude/skills/*/SKILL.md` — user-triggered skills.
- `.claude/scripts/*.ps1` — PowerShell helpers called by skills.
- `.claude/settings.local.json` — gitignored personal settings (audit for *presence* only, not content).

**Read-only inspection.** The user-level auto-memory directory referenced under this session's `# auto memory` system-prompt section. The audit reads `MEMORY.md` and the pointed-to memory files to surface **promotion candidates** — entries whose content is project-truthy and would benefit other agents on this codebase if lifted into `.claude/`. Never edit, delete, or rewrite memory files; the user owns that surface.

**Out of scope.** Project code (`Source/`, `Tests/`), other repo metadata (`.github/`, `Build/`, `Data/`), and the baselines clone at `../linq2db.baselines`. The audit doesn't second-guess the product itself — only the instructions the agent uses to work on it.

## Shared reference material

- **Agent rules** (branching, Bash, GitHub content): `.claude/docs/agent-rules.md`
- **Claude Code setup** (`.claude/` layout, submodule mechanics, settings precedence): `.claude/docs/claude-setup.md`

## When to run

Only when the user explicitly asks to audit / lint / review the `.claude/` instructions. Do not invoke during unrelated work, even if you notice drift.

Reasonable cadence: once every few weeks, or after a batch of skill/doc changes lands. Running it back-to-back produces a near-empty report — a finding lingering through two audits is the signal that the fix is harder than it looks, not that the skill is under-reporting.

## What counts as a finding

The check categories, reported with a per-finding severity (**error** / **warning** / **info**):

| Category | Severity | Description |
|---|---|---|
| **Dead reference** | error | A link / path / `@import` points to a file that doesn't exist. Examples: `.claude/docs/foo.md` referenced from a skill after `foo.md` was renamed; `@.claude/docs/missing.md` at top of `CLAUDE.md`. |
| **Trampoline drift** | error | linq2db's root `AGENTS.md` / `CLAUDE.md` no longer match what the corpus expects of them: an `@` import naming a corpus file that doesn't exist, a missing import from the always-loaded set declared in `.claude/CLAUDE.md`, or substantive rule content living in a trampoline instead of the corpus. The corpus is a submodule, so these two superproject files are the only place its load order can silently rot. See [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2b. |
| **Template gap** | error / warning / info | Required frontmatter or section is missing or wrong. **Skills:** missing `name` / `description` / H1 (error); missing "When to run"-ish or "Steps"-ish (warning); missing "Don'ts" (info). **Agents:** missing `name` / `description` / `tools` / `model` (error); `model` value not in `{opus, sonnet, haiku, fable}` (error); model assignment looks off for the agent's role (warning, creative — see [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2c). |
| **Duplicated rule** | warning | Two or more files restate the same normative rule with different wording. Flag when the content is the same and the wording diverges (otherwise identical copies are fine — the divergence is the problem). Propose consolidating into one canonical location and linking. Also covers **contradictory** rules (two docs giving opposite guidance for the same case — compare guidance, not wording) and a **boundary smell** (a doc reaching into a neighboring subsystem's internals it isn't about). Scope includes the **layers above the corpus** — the user-global `CLAUDE.md` and the auditing agent's own harness system prompt: a corpus rule that conflicts with one, or merely restates the harness, is a finding. See [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2d. |
| **Retired-path ref** | warning | A doc / skill mentions a file path, directory, or code name it tells the reader to use that no longer exists in the repo (not just `.claude/`). Common after refactors that move `Source/LinqToDB.Common → Source/LinqToDB/Internal/Common` etc. |
| **Terminology drift** | info | Inconsistent use of terms that should be uniform across the corpus. Baseline glossary — flag deviations from the left column: `subagent` (not `sub-agent` / `agent` when referring to `.claude/agents/*`); `skill` (not `slash command` when referring to `.claude/skills/*`); `user-triggered` (not `user-initiated`); `Linq To DB` (or `LinqToDB`) in prose, `linq2db` only as an identifier in code/paths — [`github-authoring.md`](../../docs/github-authoring.md) → *Wording discipline*; `provider` (not `database driver` / `DB adapter`). |
| **Refactor candidate** | warning / info | Size or structure smell. **Warning** when an always-loaded file is over budget — `CLAUDE.md` > 100 lines, or any doc reachable via `@import` from it (e.g. `.claude/docs/agent-rules.md`) > 250 lines — because that cost is paid on every conversation. **Info** for: a skill / agent `description` over 300 characters (the listing is always loaded too — `skill-descriptions.ps1`); a single SKILL.md > 250 lines; two skills with > 50% overlapping procedure; a script > 300 lines without a `_shared.ps1` counterpart; a doc that exists only to be imported by one skill (inline it). Always proposals, not errors — the user decides. |
| **Memory promotion candidate** | info | An entry in the user's auto-memory store that records a project-truthy rule, fact, or pointer (workflow convention, codebase decision, project-shared resource) — promotable into `.claude/` so every agent on this codebase benefits, not just this user. Personal memories (preferred response style, role, knowledge profile) are never promotion candidates. See [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2h for the type-by-type triage. |
| **Wordiness** | info | Prose that could be tightened without losing operational meaning. Triggers: same rule restated 2+ ways within one section, multi-sentence motivation preamble before a self-explanatory rule, examples that paraphrase prior text, soft hedges with no real exception, redundant pointers. **fixKind:** creative — propose the cut, let the user direct. See [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2i. |
| **Stale model-era workaround** | info | A rule whose justification is compensating for a *past* model limitation ("the model can't…", "to stop the agent from…", "because Claude tends to…", "models are bad at…") that a current, more capable model may no longer need — and which, left in place, now constrains rather than helps. Surface for **re-test against the current model**, never auto-remove. **fixKind:** creative. See [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2j. |
| **Stale command** | error | A documented `.claude/scripts/<name>.ps1` call names a script or a `-Param` the script does not declare, or a `Skill('<name>')` names no corpus skill — the instruction fails when followed. Mechanical: `check-corpus-commands.ps1`. **fixKind:** mechanical when the script's param block has one plausible match. See [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2l. |
| **Older-model prompting style** | info | Prompt *form* written for older models, which current models follow too literally: all-caps MUST / NEVER / CRITICAL emphasis, "be thorough / double-check / verify twice" rituals, forced "reason step by step first" scratchpads, one rule repeated across files for emphasis, stale few-shot examples. Distinct from §2j, which keys on a rule's stated *rationale*. **fixKind:** creative. See [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2m. |
| **Overdue corpus edit** | warning | A plan of a merged linq2db PR still carries a `deferred: corpus …` row: the edit was parked until the merge and never landed. **fixKind:** creative. See [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2n. |
| **Ineffective always-loaded rule** | info | A rule in the always-loaded set whose removal would probably change nothing: default behaviour, a bare pointer to another always-loaded file, an outdated premise, or a pointer nobody follows. **fixKind:** creative. See [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2o. |
| **Stale memory reference** | info | An auto-memory entry names a file / function / flag / path / identifier that no longer exists in the repo. Read-only: surface so the user can re-validate or `/forget` — the audit never edits memory. **fixKind:** manual-only. See [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2k. |

Out-of-scope non-findings (deliberately skipped): grammar / typos, stylistic preferences (active vs passive), formatting nits that don't affect rendered output. If the user wants those too, they can ask mid-audit; otherwise skip.

## Steps

### 1. Enumerate the corpus

Batched reads — `Glob` / `Read` can run in parallel:

- `Glob` for `.claude/**/*.md` and `.claude/scripts/*.ps1`; read the root entry points `AGENTS.md`, `CLAUDE.md`, and `.github/copilot-instructions.md`.
- Read `.claude/CLAUDE.md`'s declared always-loaded set (the import list the root trampoline is expected to carry) for §2b.

Produce two lists: **prose-files** and **script-files**.

### 2. Run the checks

Checks are mostly independent; run their searches in parallel where you can. Each check produces zero or more finding records of shape:

```json
{
  "id": "<category>-<short-slug>",
  "severity": "error|warning|info",
  "category": "dead-reference|trampoline-drift|template-gap|duplicated-rule|retired-path|terminology-drift|refactor-candidate|memory-promotion-candidate|wordiness|stale-model-workaround|stale-command|older-model-prompting|overdue-corpus-edit|ineffective-rule|stale-memory-reference",
  "location": "<file>:<line-range or section>",
  "summary": "<one line>",
  "details": "<2–5 lines of context>",
  "fixKind": "mechanical|creative|manual-only",
  "proposedFix": "<unified diff, instruction, or null when manual-only>"
}
```

`fixKind` drives how step 4 offers the patch:
- **mechanical** — the fix is a single, obvious edit (broken link to updated path, add missing section header). Show as a diff and offer to apply.
- **creative** — the fix involves a judgment call (how to merge two duplicated rules, which section to promote to the canonical doc). Surface the finding, propose an approach, let the user direct.
- **manual-only** — the fix needs non-local work (reorganize three files, split a skill). Log the finding, don't auto-patch.

Per-check rules (2a Dead-reference, 2b Trampoline-drift, 2c Template-gap, 2d Duplicated-rule, 2e Retired-path, 2f Terminology-drift, 2g Refactor-candidate, 2h Memory-promotion, 2i Wordiness, 2j Stale-model-workaround, 2k Stale-memory-reference, 2l Stale-command, 2m Older-model prompting style, 2n Overdue-corpus-edit, 2o Ineffective always-loaded rule) live in [`audit-agents-checks.md`](../../docs/audit-agents-checks.md). Run them in parallel where possible; each emits zero or more finding records of the shape above.

### 3. Assemble the report

Group findings by severity, then by category within severity. Display as a numbered list so the user can reference findings by number:

```
Audit report (17 findings):

Errors (4)
  1. [dead-reference] .claude/skills/review-pr/SKILL.md:42 → .claude/docs/old-review-docs.md (file missing)
  2. [dead-reference] CLAUDE.md:9 → @.claude/docs/agent-rules.md (file exists; check frontmatter casing)
  3. [trampoline-drift] CLAUDE.md (superproject) imports 2 of 3 files in the always-loaded set: …
  4. [template-gap] .claude/skills/audit-agents/SKILL.md: missing frontmatter `description:`

Warnings (9)
  5. [duplicated-rule] Branch-naming rule restated with diverging wording in CLAUDE.md:38 and agent-rules.md:14
  …

Info (4)
  …
```

Per-finding detail line: one-line summary + `fixKind` tag + path to proposed fix (if any). Keep the top-level list scannable.

### 4. Offer patches

**Per-finding confirmation is the default.** For each finding with `fixKind: "mechanical"`, show:

- The current state (2–5 lines of surrounding context).
- The proposed diff (unified).
- Prompt: "apply / skip / batch-mechanical / abort".
  - `apply` → run the `Edit`, move to next finding.
  - `skip` → note as deferred, move on.
  - `batch-mechanical` → apply *all remaining* mechanical findings without further prompt; still pause for each creative / manual-only.
  - `abort` → stop the loop, leave any already-applied edits in place.

For `fixKind: "creative"`, don't propose a single diff. Instead present 2–3 plausible resolutions and ask the user to pick a direction (or write their own). Once direction is clear, re-frame as a mechanical fix and loop back to the per-finding flow.

For `fixKind: "manual-only"`, log the finding and move on — don't block the loop on user input.

### 5. Report

End with a short summary:
- **Applied:** N findings (by category)
- **Skipped:** M findings (by category) — list IDs so the user can re-audit and revisit
- **Manual-only:** K findings — list IDs
- **Still open:** any finding that surfaced during the loop but wasn't resolved.

Don't commit. Per `.claude/docs/agent-rules.md` → *Git commit rules*, commits need an explicit user request. The audit leaves the working tree staged-or-unstaged for the user to review and commit on their terms — and since the corpus is a submodule, those edits are invisible to the superproject's `git status`, so say explicitly that they are pending in `.claude/`. When the user does ask to commit, the audit commit's subject starts with `audit-agents <YYYY-MM-DD>:` — `/chores` dates the last audit by that subject.

## Don'ts

- Do not run the audit spontaneously or "as a bonus" during unrelated work.
- Do not "fix" a trampoline-drift finding by moving corpus content into the superproject's `AGENTS.md` / `CLAUDE.md`. The trampolines stay pointer-only; the fix goes in the corpus, or (for a genuinely new always-loaded file) in the trampoline's import list alone.
- Do not auto-apply fixes without confirmation — even mechanical ones. The `batch-mechanical` option exists for the user to opt in explicitly.
- Do not flag style / grammar / formatting nits that don't affect rendering or semantic meaning. This skill is scoped to drift and decay, not polish.
- Do not edit, delete, or rewrite anything inside the auto-memory directory. The check in [`audit-agents-checks.md`](../../docs/audit-agents-checks.md) → §2h is read-only — promotion candidates are surfaced as findings; the user decides whether to copy the rule into `.claude/` and whether to clean up the memory entry afterwards.
- Do not promote `user`-type memories. They're personal by definition; lifting them into `.claude/` is a category error.
- Do not commit. Changes stay in the working tree until the user asks.
