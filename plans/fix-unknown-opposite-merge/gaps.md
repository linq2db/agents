# Gap ledger: PR #6749

## Round 1 — reviewed HEAD 38d16e1fb6c43a20682692daacf64ec8de5baa08

## Attribution

- **MIN001** (operand and predicate kinds the UNKNOWN check hands to `CanBeUnknown` / `CanBeNullable`) — GAP-03 — `P7` at review time lists the callers of `TryMerge` and the SQL clauses, but no predicate or operand kinds: no row for the two default arms of the new check or the type-keyed answers behind them; secondary GAP-05, no `TO-n` over `BETWEEN`, `IN` or a condition inside another expression — — — preventable: yes
  - What the default arms relied on: `Between.CanBeUnknown` and `InList.CanBeUnknown` ask plain `CanBeNullable`; `SqlRowExpression.CanBeNullable` is true only when all values are nullable; `SqlSearchCondition.CanBeNullable` is always `false`, and conditionals, casts and columns pass that on. A list of kinds would have shown every shape of the finding.
  - Not GAP-05: TO-10 and TO-11 pin the two shapes critic round 2 named; `P8` could not hold the others because `P7` never listed them.
  - Gates: none would have caught it. `G-01` ran one mutation per clause, and a default arm that delegates isn't a clause. `G-09` ran; the artifacts don't say whether it saw this shape.

## Aggregate

One finding, one class (GAP-03): a mechanism, not a distribution. The check decides by node type, two critic rounds each found kinds it missed, and each answer patched the kinds named instead of listing the rest. A `P7` table of every predicate and expression kind that can hold a condition or a row would have prevented it.

## Recommended durable fixes

- GAP-03 × 1 → `work-plan/SKILL.md` step 5: extend the closed-list rule from "a switch whose default rejects" to "a classifier whose default arm delegates". `P7` lists every implementor of the method the default arm calls, with the answer read from its body.
- GAP-03 × 1 → `plan-critic.md`, the operand vector: widen "a design that wraps one operand" to "wraps or classifies"; name a `SqlSearchCondition` below a conditional, a cast or a selected column, and a `SqlRowExpression` in every operand slot of every predicate kind.
- GAP-05 × 1 (secondary) → `work-plan.ps1 -Action validate`: warn when a `P12` response to a `weak` round names a `TO-n` that no later round names and no `not re-attacked` line lists.
- `rules/engine-edits.md`: one line saying that `SqlSearchCondition.CanBeNullable` is always false for callers and that a row is NULL only when all its values are.
