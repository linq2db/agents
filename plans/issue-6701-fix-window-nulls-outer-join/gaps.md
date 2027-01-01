# Gaps — issue-6701-fix-window-nulls-outer-join

## Round 1 — reviewed HEAD 0f3efaba0

### Attribution

- **MIN001** (builder-time refusal also hits sort keys that handle the missing row themselves) — GAP-03 — `P7` has no row for the `CanBeNullable` overrides an OVER key can reach, `SqlConditionExpression.cs:65-85` first; secondary GAP-05: every obligation that reaches the throw through an outer join uses a bare `j.Id` key — — — preventable: yes
- **SUG001** (window-functions page does not mention the RANGE refusals; the PR touched no docs) — GAP-03 — `P7` has no row for user documentation, and `P3` has no "User-visible deltas vs master" list; the page text reached the branch only with merge 0f3efaba0 (#6488), after A-7 — — — preventable: partly

Notes: `U-10` asked why a left-joined key might never be NULL, but only for WHERE filters; a guard inside the key expression was never listed. No gate was skipped.

### Aggregate

Two GAP-03 with different causes, no single systemic fix. One question on D-3 would have led to both: which queries that worked on master now throw, and where do we tell users so?

### Recommended durable fixes

1. `docs/definition-of-done.md`, next to the shipped-skill item: for a change a user can see, a new refusal included, search `docs/source/` for the member and the subject, and open PRs that edit the matching page; update the page in the same PR; repeat after a master merge. Also `docs/work-plan.md:82`: add `docs/source/` to the places each delta line searches. Recurs: `plans/issues-5706/gaps.md:104`, `:124`, whose correction was never written.
2. `skills/work-plan/SKILL.md:111` (rule for a new exception): add the axis for a throw keyed on `CanBeNullable`, expression kinds that answer "nullable" and are never NULL. Also `agents/plan-critic.md:218`: "adds or narrows" becomes "adds, narrows, or gives a new consequence such as a throw".
3. `rules/engine-edits.md:29`: add the other direction. `SqlConditionExpression` recognises a guard only when the guarded branch is exactly the tested expression, so `j == null ? 0 : j.Val` reads as nullable; harmless for an extra sort key, wrong as a reason to throw.

Recurs for MIN001: `plans/fix-unknown-opposite-merge/gaps.md:7`, `plans/feature-fix-repeated-subquery-insert/gaps.md:63`, `plans/issue-5738-scope-reference-correction/gaps.md:8`.
