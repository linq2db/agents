## Review conventions

Shared vocabulary for `/review-pr` and `/verify-review` and their subagents. Any rule here is authoritative — the skills and subagents should reference this file rather than restate the rules inline.

### Severity

| ID   | Name       | Use when… |
|------|------------|-----------|
| BLK  | Blocker    | Correctness bug, data loss, security hole, broken public API outside `LinqToDB.Internal.*` (unless overridden by milestone — see `api-surface-classification.md`), broken build, crash. |
| MAJ  | Major      | Wrong behavior in a real scenario, misleading SQL for a supported provider, missing test for a fix that clearly needs one, missing XML doc on a new public (non-`Internal.*`) member, new public API with no test. |
| MIN  | Minor      | Design or maintainability issue, confusing naming, dead code, scope creep. |
| SUG  | Suggestion | Non-blocking alternative approach, refactor idea. |
| NIT  | Nit        | Style, typos, XML-doc wording. |

**A PR that only changes an already-broken shape's *failure mode* is not automatically a blocker on that PR.** Before assigning BLK to a silent-wrong-data finding, run the shape on `master`. If master is broken too — it throws, emits invalid SQL, or returns the same wrong answer — then no *working* behaviour regressed, and BLK overstates it however bad the new failure mode looks. The loud-to-silent transition is still real and still worth recording (a visible error becoming a wrong answer is a genuine downgrade), but when the correct fix needs a capability the PR doesn't have, the disposition is a **tracking issue**, and the finding may not belong in the review at all. Reserve BLK for a defect the PR itself introduces into a path that previously worked. (Surfaced on #5701: a trailing `join` after chained F# groupJoins silently returned 2 of 4 rows where master raised `SQLiteException: no such column`. Proposed as BLK; the maintainer's answer was *"why blocker/post anything? it is just another issue to fix later"* — it became #5794 plus an `[ActiveIssue]`-gated regression test, with nothing posted on the PR.) This is the severity counterpart to the *fix-it-here vs track-it-separately* test in [`acting-on-findings.md`](acting-on-findings.md) → *Once a review finding is reproduced*: that rule decides **where** the fix goes, this one decides **how loud** the finding is.

**`master` is the wrong baseline when the code you are comparing against is itself unreleased — check with `git tag --contains <sha>`.** The rule above says to run the shape on `master`, which silently assumes `master` is what users have. On an active milestone it often isn't: a guard, a fix or a refactor merged earlier in the same cycle can be the very thing the PR is reacting to, and then "differs from `master`" and "differs from the last release" are different questions with different severities. One lookup settles it — an empty `git tag --contains <sha>` means the code has never shipped, so the release baseline is its parent, not `master`. Sanity-check the command against a known-old commit in the same call batch, because a broken invocation also returns nothing. Where the two baselines disagree, say which one each finding is measured against; a defect that restores released behaviour is not a regression however bad it looks next to `master`. (Surfaced on #5844: two findings turned on this. One was a genuine regression against both baselines; the other reproduced 6.4.0 exactly and differed only from an unreleased guard, which moved it off blocker territory entirely.)

### Finding IDs

- Form: `<SEV><NNN>` — severity abbreviation followed by a zero-padded 3-digit number.
- Regex for parsing anywhere in text: `\b(BLK|MAJ|MIN|SUG|NIT)(\d{3})\b`.
- Numbering is **independent per severity** (e.g. `BLK001`, `BLK002`, `MAJ001`, `NIT001`).
- IDs are **unique across all reviews on a PR** — `/verify-review` must continue numbering, not restart.

### ID-continuation floor

Used by `/verify-review` (and by `/review-pr` when it finds prior reviews of its own on the PR).

1. Fetch all reviews on the PR authored by the current GitHub user (`gh api user --jq .login`) plus all their review comments **and their plain issue comments** (`issueComments[]`) — a self-review summary is sometimes posted as an ordinary PR comment rather than a formal review, and its finding IDs must feed the floor too.
2. Regex-scan every review body, every review comment body, **and every own issue-comment body** for finding IDs.
3. Per severity, compute `max(NNN)` across all matches.
4. The floor for that severity in the next review is `max + 1`. If no prior matches for a severity, floor is `001`.
5. **Raise the floor above other agentic reviewers' IDs too.** A review whose body opens with the agentic-review disclaimer uses the same `MIN` / `SUG` / … ID space, whoever posted it. If you count only `currentUser`'s reviews, the next ID can collide with one another reviewer already spent on a different defect, and a reply or audit line citing that ID becomes ambiguous. Include those reviews' bodies and line comments in steps 2–3. (#5983: igor-tkachev's agentic review held MIN008, MIN009 and SUG002, so a `currentUser`-only floor of MIN008 would have reissued MIN008.)
6. **Scan the branch's gap ledger too.** `.claude/plans/<key>/gaps.md` keeps every finding ID of earlier rounds, including ones that were fixed or withdrawn during the walk and so never reached GitHub. A floor computed from posted text alone can reissue such an ID, and the ledger then holds two different findings under it. (#5983 round 3: round 2 had used `SUG005` internally for a withdrawn `JOIN … ON` obligation; the new gate finding had to be renamed `SUG006`.)

**Field name (when computing from `pr-context.ps1` output).** Each entry in `reviews[]` / `reviewComments[]` carries the author login as a **flat `user`** field (the script flattens `user.login` → `user`). Filter with `$_.user -eq $currentUser` — **not** `author.login` or `user.login`, both of which are absent on these objects and silently match nothing, yielding floor `1` on every severity. That is a reproduced cause of ID collisions when re-reviewing a PR the current user already reviewed (surfaced on PR #5450: a fresh `/review-pr` reused `MIN001` / `NIT001` already spent by prior reviews). Also scan `reviewComments[].body`, not just review bodies — findings posted as line / file comments carry their IDs there, not in the review body.

### Checkbox semantics

All notes and all body-section findings carry a GitHub task-list checkbox. Per-line and per-file comments do **not** carry a checkbox — the thread-resolved state plays that role.

| State | Meaning |
|-------|---------|
| `[ ]` | Open — not yet addressed. |
| `[x]` | Fully addressed. Set by `/verify-review` after it confirms the fix. |
| `[~]` | Partially or incorrectly addressed. Set by `/verify-review`; a follow-up finding is posted separately. |

### Notes vs findings

- **Note** — an informational item in the review body header, not tied to a severity. Always a checkbox. Example: "API baselines need a refresh."
  - **Never** emit a note (or any other review output) describing a merge / sync with `master` or any other upstream branch, including mentioning which already-merged PRs are absorbed through that merge. Routine branch maintenance is not in scope — the diff that comes with it was already reviewed when it landed on `master`. This applies even if the merge brought in substantial content, conflict resolutions, or visibly changed the PR's file list.
- **Finding** — an issue identified in the PR. Has a severity and an ID. Location is one of:
  - **Per-line** — attached to a file+line via a review comment. No checkbox.
  - **Per-file** — attached to a file (no specific line) via a file-level review comment. No checkbox.
  - **Body-section** — placed in the review body under the appropriate severity heading. Has a checkbox.

### Audience — write for a human reader with only GitHub

Review bodies and comment bodies are rendered on the GitHub PR page for a maintainer who has a shell, `git`, `gh`, and the repo — **not** Claude Code, not the skill files, and not the `.claude/docs/*.md` instruction set. Every sentence you write must be actionable at that level.

- **Don't tell the reader to run a skill.** `/api-baselines`, `/review-pr`, `/verify-review`, etc. only work inside a Claude Code session. Instead describe the underlying action in plain tooling terms — e.g. "regenerate `Source/**/CompatibilitySuppressions.xml` by running `dotnet pack -p:ApiCompatGenerateSuppressionFile=true` under `Source/`".
- **Don't cite `.claude/docs/...` paths as authority.** The reader may not have access to those files and will not open them to resolve a finding. If the underlying rule comes from a design invariant, restate the rule itself ("public API is a stability contract") rather than pointing at the doc that documents it. Acceptable references in comment bodies are: repo-root paths a maintainer would actually open (`Source/...`, `Tests/...`, `Directory.Build.props`), commit SHAs on the PR, line ranges on changed files, linked issue / PR numbers, and primary-source URLs (vendor docs, RFCs).
- **Don't reference subagent names or internal tooling.** `code-reviewer`, `baselines-reviewer`, `diff-reader.ps1`, `verify-lines.ps1`, `post-pr-review.ps1`, `_shared.ps1`, `writeDir`, `.build/.agents/...` are all internal to the review pipeline and meaningless on GitHub.
- **Keep meta-structure internal.** The ID-continuation floor, the "per-severity numbering" explanation, the "audit of structural vs. textual suggestions" tally — these are bookkeeping for the next agent run, not for the human reader. Never surface them in the review body.

If you catch yourself writing "run the X skill" or "per `.claude/docs/Y`", stop and rewrite the sentence as a direct instruction or a self-contained rule restatement.

### Completeness — never suppress findings to manage noise

Every legitimate finding gets emitted at its true severity. Do not propose, accept, or implement mechanisms that drop findings to make a review easier to scan: no noise budgets, no "70% silence" rules, no "limit Minor findings to N per PR", no "skip nits when total findings > X".

When a review feels long, the levers are *better severity classification* (correctly demoting a misclassified MAJ to MIN), *better grouping* (cluster related findings under a parent heading), or *better dedup* (merge findings that say the same thing). Never *omission* — masking real issues to manage attention trades visible noise for invisible escapes.

When the user says a review is too long, ask: are the findings *wrong / duplicate*, or just *numerous*? Only the former is the reviewer's problem to fix.

### A finding you measured and found inert gets dropped, not demoted

*Completeness* above forbids omitting **legitimate** findings. This rule is about what happens one step
later, when a finding has been probed and the probe came back empty: the structural claim holds, but the
consequence you predicted does not occur on any input the corpus or a constructed probe can produce. The
tempting move is to post it at a reduced severity — "real invariant break, no demonstrated effect, MIN" —
which reads as rigour and is not. It spends the author's attention on a change nobody can justify, and it
teaches the reader that this reviewer's severities are negotiable rather than evidential.

Drop it. Say what you measured, in the walk, and move on. If the tightening is genuinely desirable it will
resurface attached to a defect that reproduces.

This does **not** license dropping a finding you merely failed to *investigate* — an unprobed claim is not
an inert one, and the `acting-on-findings.md` → *A suggestion you are about to accept is a claim too* rule already
requires the run. The gate is evidence of absence, not absence of evidence. (Surfaced on #5737: a
descriptor/alias-suppression scope break was verified real, its fix measured behaviour-neutral across all
125 captured baselines with 208 tests green, and was proposed for posting at MIN. The maintainer's call was
*"no reason to fix/keep it if it is not proved"*.)

### On a branch without a plan, a finding's Fix names its class and its mutation

When the PR has no work plan, the posted finding is the only design artifact its author receives, and a fix written to the instance shown tends to miss its siblings. So each finding's `Fix:` names two things: the **class** the fix must cover (the other bound of a range, the dependency's per-build behaviour, the sync sibling of an async change, every site building the same URL, every dispatch path to an overridable member), and the **mutation** its regression test must go red under. (#6014 round 2: 7 of 11 findings were gaps in the commits that fixed round-1 findings — signatures restored but not dispatch, the lower bound validated but not the upper, a test with no recorded mutation.)

### Test code in a `suggestion` follows the test-layout rules

Authors apply a suggestion as written, and repeat its form in the sibling tests. So before posting one that holds test code, check it against [`testing.md`](testing.md) → *Test layout* and *State the reason at the attribute*. The `Layout sweep` CI job fails on one-line method chains, `#region` blocks and narrowed provider sets without a reason. A call after a closing bracket counts as a chain: write `)` and `.Any(…)` on separate lines. (#6333: a suggested `).Any(x => …)` was copied into three tests, and the sweep failed on them in the next round.)

### A finding's subject must be in-tree

An inaccuracy in a **commit message** or a **review-thread reply** is not a finding, even when it is
demonstrably false and even when the identical claim *is* a finding one file over. Commit messages age out
of view, resolved threads are read once, and neither is something a future maintainer navigates to; a
source comment carrying the same false statement persists for whoever next opens the method. So raise the
in-tree instance and let the out-of-tree one go.

The tell that you are on the wrong side of this line is a "Fix:" that reads *amend the message* or *post a
correcting reply* rather than *change these lines*. On a PR authored by someone else the cost is worse than
noise — amending a commit message means force-pushing their branch, which needs its own go-ahead for a
change nobody will read.

This is scoped to the artifact, not the claim: it does not license ignoring a false statement in a
**PR body** that the release notes will be drawn from, nor in a doc, readme or XML doc comment — those are
in-tree or consumer-facing and stay reviewable. (Surfaced on #5850: the same false account of which call
sites swallow a failed `TryBuildSequence` appeared in a source comment and in the commit message that
introduced it. The comment fix was accepted and pushed; the commit-message finding was rejected.)

### A defect outside the diff: search for its issue before raising it

Before presenting a defect the PR doesn't touch — a sibling site of the class the PR fixes, a gap spotted
while reading surrounding code — search open issues for it: `gh issue list --repo linq2db/linq2db --search
"<symbol or file>" --state open`, and again for the PR's linked issue number, which sibling issues
usually cite ("same class as #N"). When one exists, report the defect as tracked by it instead of asking how to
handle it. This applies to inline reviews too, not only `/review-pr`. (Surfaced on #6074: the
`TrimStart()` / `TrimEnd()` gate was raised as a new finding while #6075, filed in the PR's own first
session and citing #6067, already tracked it.)
Search for the error text before writing another probe for it, too. (#6859: a third probe was running when
#5837 turned up.)

### Formatting on PR-touched lines — and untouched lines the PR made inconsistent

"Don't reformat unrelated code" forbids touching lines the task doesn't modify; it does **not** suppress review findings on lines the PR itself adds or modifies. On PR-introduced lines, flag trailing whitespace, 3+ consecutive blank lines, mixed tabs/spaces that visibly misalign, or indentation not matching the enclosing scope; the fix is a one-line ```suggestion. **An inconsistency the PR *creates* on an untouched line is also in scope** — when the PR changes line A and that makes untouched line B inconsistent with it, B is reviewable, routed to a **file-level** comment since GitHub rejects a line comment outside a diff hunk. Read the rule as "don't go looking for pre-existing problems", not "never mention an unmodified line". (#5750) **A re-indented master line is a PR-modified line**: a one-line chain moved under a new `if`, for example, is in scope, and "only re-indented" is no reason to clear it. (#5969 round 4, NIT006.)

### Output body structure

Review body sections, in order. Omit any section that has no items.

The review **must** lead with the agentic-review disclaimer block below — it is not optional and not abbreviatable. It sets reader expectations before any finding.

```
> [!IMPORTANT]
> **Agentic review — treat with care.** This review was produced by an LLM agent rather than a human reviewer, and is **not** the final word: the PR will also receive a human review, so this complements — rather than replaces — human judgement. Individual findings can be wrong, overconfident, or miss context a human would catch. Feel free to disagree, dismiss, or ask for clarification on any finding — the agent's judgement is not authoritative. Findings are starting points for discussion, not verdicts.

## Review notes
- [ ] <open note>
- [x] <satisfied note>

## Prior-review audit
- **Fixed** · <author> — <claim, ≤1 line> (<thread link / "summary">)
- **Inaccurate** · <author> — <claim> — <correct reading>
- **Still actual** · <author> — <claim> (carried into findings below as <ID>)

## Findings (not tied to a specific line)
### Blockers (BLK)
- [ ] **BLK001** — <title>
  Why: <why>
  Fix: <fix>
### Major (MAJ)
### Minor (MIN)
### Suggestion (SUG)
### Nit (NIT)

## Out-of-scope observations
- **<title>** — <description>

## Baselines
<from baselines-reviewer output, or a single line when skipped / missing>
```

The `## Prior-review audit` section is populated from the step-2b audit of prior reviews by **other** authors (bots + humans) — see [`review-pr/SKILL.md`](../skills/review-pr/SKILL.md) → *2b. Audit prior reviewer claims (bot + human)*. One line per audited inline thread and per audited review-body-summary claim, prefixed with its verdict (`Fixed` / `Inaccurate` / `Still actual`) and the author. Omit the section entirely when there are no prior reviews from other authors to audit. Still-actual items are also carried into the interactive walk as fixable items (see `review-orchestration.md` → **interactive mode**), so the user can resolve a prior reviewer's open finding in-session. Do **not** re-post another author's finding under a new finding ID (that duplicates their open review) — the audit line is its record; when you surface an *equivalent own* finding, cite its ID on the audit line so the reader can follow it down.

The `## Out-of-scope observations` section is populated from `code-reviewer`'s `out_of_scope_observations[]` output and only appears when that array is non-empty. Entries have no severity, no checkbox, and no line anchor — they are FYI observations about behavior that exists on `master` without the PR, surfaced because a reviewer might find them useful context. See `.claude/agents/code-reviewer.md` → **Scope discipline** for what qualifies.

`/verify-review` prepends a verification-update section before the above when posting a follow-up review — see that skill's body template.

The severity headings in the review body spell out each abbreviation (`### Blockers (BLK)`, `### Major (MAJ)`, etc.), so a human reader on GitHub can decode the finding IDs without access to this doc. Per-line and per-file comments additionally carry the spelled-out severity inline, since they render without a parent section header.

**No overall verdict line.** The body carries the mandated disclaimer, then the sections in the template above — nothing else. Do not open or close a review with a one-line summary judgement of the change ("Verdict: sound change, one minor inconsistency", "LGTM apart from…", "solid work overall"). Three reasons: the mandated disclaimer already ends *"Findings are starting points for discussion, not verdicts"*, so a verdict line contradicts the block directly above it; a favourable one-liner launders the PR's own framing into the review's voice, which is the one thing a reviewer is there not to do (see `.claude/agents/code-reviewer.md` → rule 1, *a PR's own root-cause account is a claim*); and it invites the reader to skip the findings. Summary **counts** (N line comments, K body findings by severity, baselines status) are a different thing and belong in the pre-post preview shown to the user, not in the posted body. (Surfaced on the #5757 retrospective review, which opened *"Verdict: sound change, one minor internal inconsistency"* on a PR whose own body said the root cause was never isolated — the user's objection, *"what is sound about it when it heals symptom, not cause"*, was aimed at that line.)
