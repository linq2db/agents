# Gap ledger — issue/6507-materialize-window-in-subquery (#6577)

## Round 1 — reviewed HEAD 0f5e9e0ab7e218bb3805135fa932bb32028540e0

## Attribution

No work plan exists on `issue/6507-materialize-window-in-subquery`, and there are no `P9` gate results. Each finding below is attributed to the plan block that would have carried it.

- **MAJ001** — GAP-02 — absent `P4`: the design assumed that the expression defining a window member is the call itself, and the gate `value is MethodCallExpression` (`SubQueryContext.cs:202`) depends on that. It needed one `P4` row, with a probe, for each parent node that can wrap the call: `Convert`, arithmetic, comparison and conditional. Second class is GAP-05: no `TO-n` covered a wrapped shape, and all 14 new tests use bare calls — — preventable: yes
  - The per-shape rule already exists at `.claude/skills/work-plan/SKILL.md:150-155` ("Conversions above and below the match") and `.claude/agents/plan-critic.md:116-123`. A plan pass would have produced the cast row. The arithmetic, comparison and conditional parents are not named in either list, so only the cast instance was directly preventable; the class was preventable.
  - This is not GAP-04. The finding measured 80/80 green with the gate widened at the same layer, so the altitude (`SubQueryContext` instead of #6512's `VisitMethodCall`) was correct. Only the shape coverage was missing.
- **NIT001** — GAP-07 — absent conventions embed and `G-01` sweep: the rule `.claude/docs/testing.md:701` (Test layout rule 1) exists, but nothing put it in front of the author. The mechanical detector `test-diff-sweep.ps1` (DoD `G-01`, `definition-of-done.md:11`) and the fixer `.claude/tools/chain-split` both exist and were never run on this branch. Most lines came from #6512's tests and were apparently treated as already-reviewed code — G-01 — preventable: yes

## Aggregate

Both findings (2 of 2) trace to blocks a Tier M plan would have required: a `P4` shape row plus a `TO-n` for MAJ001, and a conventions embed plus a `G-01` sweep for NIT001. Neither needs a new rule. Both rules already exist in the corpus, but only on paths that a branch without a plan never loads: `work-plan/SKILL.md` and `plan-critic.md` for the shape list, and the `G-01` sweep that the plan and DoD trigger for test layout. The one change that would have prevented the most is getting the shape list to an author working without a plan: next to the builder code it governs, and in the review rubric. Rule 1 already reaches anyone who opens `testing.md`.

## Recommended durable fixes

- GAP-02 × 1 → `work-plan/SKILL.md:151` and `plan-critic.md:117` — widen "conversions above the match" to any operator parent (`Convert`, arithmetic, comparison, conditional, coalesce). Name a gate keyed on the root node type (`value is MethodCallExpression`) as the tell, with `Find(value, …)` as the do-form. Add the same list as one line in `.claude/docs/architecture.md` near the Extract/`SubQueryContext` description, so a branch without a plan meets it.
- GAP-07 × 1 → `.claude/docs/testing.md` → *Test layout* preamble (line 699) — tests ported from another PR or branch are new test code in this diff. Run `test-diff-sweep.ps1` and `chain-split` on them before push, the same as for hand-written tests.

## Corpus trace

- MAJ001 · rule: `.claude/skills/work-plan/SKILL.md:150-155`, `.claude/agents/plan-critic.md:116-123` · why it did not fire: both are plan-time texts, there was no `/work-plan` run on this branch, and neither `architecture.md` nor `code-reviewer.md` carries the shape list. Even where loaded, the list names only conversions, not arithmetic, comparison or conditional parents. The PR's own call-site comment (`SubQueryContext.cs:102-105`) and the PR body ("any untranslated scalar call") describe the intent rather than the gate, which hid the gap from the author's self-check. Whether the author's Claude Code session loaded the linq2db/agents corpus at all cannot be determined from the artifacts · correction: `work-plan/SKILL.md:151` and `plan-critic.md:117` — generalize to any parent operator; `architecture.md` — one line at the Extract/`SubQueryContext` description · recurs: `.claude/plans/feature-1475-pivot-unpivot/gaps.md:125` (MIN310, cast chain, GAP-02) and `:49-52`. That round's recommendation did land, at `SKILL.md:148-157` and `plan-critic.md:116`. It missed here because it only reaches plan-time work and lists conversions only.
- NIT001 · rule: `.claude/docs/testing.md:701` (rule 1), detector `test-diff-sweep.ps1`, fixer `.claude/tools/chain-split` · why it did not fire: no plan meant no conventions embed and no `G-01` record. The lines were ported from #6512 (unmerged), and the "new test code" scope at `testing.md:699` does not say that ported tests count · correction: `testing.md:699` — state that tests ported from another branch or PR are new code, sweep them before push · recurs: `feature-1475-pivot-unpivot/gaps.md:132` (NIT-CHAINS), `feature-1553-fsharp-codegen/gaps.md:53` (NIT207), `feature-1404-query-batch/gaps.md:91` (NIT002). In those rounds the rule was embedded or swept and then ignored. Here nothing ran at all.
