# Gap ledger: PR #6754 (issue/6679-fix-cte-column-nullability)

## Round 1 — reviewed HEAD 91af896298eed88ba4d4091ea7336a7ea8290d4f

No plan on this branch. By path (`Source/LinqToDB/**/SqlQuery/**`) the change is Tier L, so the findings are attributed to the blocks that should have existed.

- **BLK001** (calculation over a CTE loses COALESCE) — GAP-03 — no plan; needed a `P7` row per consumer of `NullabilityContext.CanBeNull` for a CTE field, split by the question asked ("NULL in this query" vs "NULL as declared", `NullabilityContext.NonQuery`); secondary GAP-05: no test obligation for a calculation over a left-joined CTE with a join in its body — — — preventable: yes
- **BLK002** (association over a CTE returns extra rows) — GAP-03 — no plan; needed a `P7` row for the both-NULL arm of a comparison whose operand is an association key read from a CTE, covering `TryCreateAssociation` / `ExtractNotNullCheck`; secondary GAP-05: no test obligation for a collection association over such a CTE with a NULL foreign key — — — preventable: partly

### Aggregate

Both findings are impact-map misses. The PR corrected what a shared function answers, and two callers were right on master only because the old answer was imprecise. #5831 did the same for set-operation branches, and #5983 then had to add the branch walk to `CanBeNullAsDeclared`.

### Recommended durable fixes

1. `rules/engine-edits.md`, *Facts that wrong fixes here have missed*: `NullabilityContext` answers two questions, and a join newly seen by `CanBeNull` changes the answers to both. Grep `NullabilityContext.NonQuery`; probe a calculation and a collection association over the shape, with a missed row and a NULL foreign key, on master, on the branch and as `AsSubQuery`.
2. `skills/work-plan/SKILL.md`, caller sweep: widen it from typing helpers to any shared question helper, one `P7` row per caller, and include gates on related issues that run through the changed function.
3. `docs/definition-of-done.md`, the two items that bind a branch without a plan: add `Internal/SqlQuery` to the paths that require the adversarial read, and a calculation and an association over an outer-joined source to the probe shapes.
4. `agents/code-reviewer.md`, the CTE nullability probe list: add a calculation over a column of a left-joined CTE and a collection association keyed on a CTE column.
