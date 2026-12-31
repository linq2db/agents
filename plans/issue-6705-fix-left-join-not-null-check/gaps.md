## Round 1 — reviewed HEAD 391788a366

Paths: `RemoveDuplicates` below is `Source/LinqToDB/Internal/SqlProvider/JoinsOptimizer.RemoveDuplicates.cs` (identical on `origin/master` and on the head). Corpus lines are as of 2026-12-31.

## Attribution

- **BLK001** (self left join on the key plus a comparison of two different columns loses its whole condition) — GAP-02 — P7's later-passes row names `RemoveDuplicates` but closes it as "covered by E-1: the paths every existing strict conversion takes", and no P4 row checks that this path is right for a join whose check has folded away. D-1's failure mode already says every newly converted join loses its check to the fold. The self-join arm refuses a referenced join only when it is LEFT; for an INNER join it moves the remaining condition to WHERE and remaps its columns. Secondary GAP-05: no TO-n has a self-join with a second ON comparison, and TO-7's DELETE joins another table. The defect of the plain INNER form was first described in #6852, after this head — — — preventable: partly
- **BLK002** (converted INNER JOIN merged into an earlier LEFT JOIN of the same table, which stays LEFT) — GAP-02 — Same P7 row and same unprobed premise. P3 states one direction only, "a duplicate join on the same key may merge into the converted one"; the converted join merging into an earlier LEFT one has no P4 row. `IsDepended` allows the merge once nothing outside SELECT / GROUP BY / ORDER BY refers to the join, and the folded check was that reference. Secondary GAP-05: TO-4 merges the checked join into an INNER one, and TO-5 filters on the first of its two joins — — — preventable: yes

## Aggregate

Both findings are GAP-02 with one cause. The impact map found the right pass and dismissed it by precedent ("existing strict conversions already go there") instead of running it. The precedent fails twice: the usual strict predicate stays in WHERE and keeps the join referenced, while this check folds away; and a plain INNER JOIN of either shape is already wrong on master (#6852, #6860), so matching master's INNER JOIN proves nothing. A P4 probe per join-type branch of `RemoveDuplicates`, comparing rows with LINQ to Objects and with `UseOptimizeJoins(false)`, would have found both. None of the three critic rounds lists `JoinsOptimizer` under "Searched" in P12.

## Recommended durable fixes

- GAP-02 × 2 → `skills/work-plan/SKILL.md` step 5, scout questions: when a change makes an optimizer decision fire on more inputs, or lets a predicate fold away, list each later pass that tests the changed property or the reference the predicate provided. "Existing conversions take the same path" closes a row only with a probe where the new input differs from the old one.
- GAP-02 × 2, GAP-05 × 2 → `agents/plan-critic.md:42`, the join-type sentence: name `JoinsOptimizer.RemoveDuplicates` as a consumer, with a self-join on the key plus a comparison of two different columns, and both orders of two joins to one table, with an unmatched row in the data.
- `docs/evidence-discipline.md:303`: extend "fold" to "fold, merge or join removal".
- `skills/review-pr/SKILL.md`, companion files: for a PR that changes when a join becomes INNER, read `JoinsOptimizer.RemoveDuplicates.cs` too.
