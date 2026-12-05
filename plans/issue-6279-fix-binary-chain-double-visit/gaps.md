# Gap ledger: issue-6279-fix-binary-chain-double-visit

## Round 1 — reviewed HEAD 1b430ff15

- **MIN001** (probe cache stores answers taken during a recursive CTE build) — GAP-02 — U-2 dispositioned `IsUnderRecursiveBuild` (`ExpressionBuildVisitor.cs:533`) as "gates cache registration only", but it is `_translationCache`'s own store guard against mid-recursive-build answers; U-12 named CTE fields (`QueryHelper.cs:482-513`) as time-dependent state and closed on D-2 (placeholders only excluded, a CTE field is a placeholder) and TO-5, whose input set (TO-4) has no `CteTests`; secondary GAP-05: TO-5's mutation control proves the instrument can diverge, not that its input set reaches the risky state; the G-01 recursive-CTE exception was fixed inside E-1 without reopening U-12 — G-01 — preventable: yes

### Aggregate

One finding, GAP-02: a P4 row named the hazard and handed it to a mechanical check whose input set did not reach it; U-2 set aside the sibling cache's store guard. Adding `CteTests` to TO-5 would have surfaced the 4 divergences before review. Recurs: `plans/issue-4314-exact-reflection-binding/gaps.md:7` (GAP-02, probe corpus could not produce the breaking shape); its correction (`plan-critic.md:65`) was present and was met with a synthetic mutation standing in for coverage.

Measured after the ledger: copying `_translationCache`'s guard (`IsUnderRecursiveBuild(expr)`) leaves the 4 divergences, because it matches only the CTE reference, not a member over it. The guard was evidence of the hazard, not its fix. The first fix (`4cd6a7d73`) stopped storing during any CTE body build (`IsRecursiveBuild`); the G-09 read and critic round 6 showed it left chains inside CTE bodies exponential and missed the proxy-build window. `65be2b303` then dropped `[null/null]` answers (A-3), which critic round 7 refuted (a composite operand answers with its other column while the CTE field is unresolved; measured 8 divergences) and which made widened-column chains exponential (211 MB at depth 16). The final fix, `a3939e302` (A-4), keys the cache on a descriptor-state version that the only builder writer of `SqlCteField.Column` bumps.

### Recommended durable fixes

- `agents/plan-critic.md:65` — a mutation does not count as evidence of input-set coverage; for each state a P4 row names as its risk, require a named fixture driving that state, also for rows closed "covered by TO-n".
- `skills/work-plan/SKILL.md` step 5 — when a design adds a cache next to an existing one, list each store guard of the existing cache as a P7 row, and probe its state against the new cache's own keys.
- `docs/work-plan.md` P9/P11 — when a temporary instrument finds a defect in a state a P4 row named, reopen the row and add that state's fixture to the obligation's input set before recording the gate `pass`.
