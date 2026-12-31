## Round 1 — reviewed HEAD e730c6e09

Reviewer: igor-tkachev, 2026-12-30. Answered by A-8.

## Attribution

- **igor-MAJ001** (a literal argument of `Sql.Truncate` / `Math.Truncate` became a parameter) — GAP-02 — `U-1` named the exact reader, `ExpressionTreeOptimizationContext.cs:404`, and `D-1` concluded that the flag "cannot be reproduced". `P5` lists no attempt to change that reader, which is what E-23 now does. `P3` and `P10` closed the change as "inherent to translator-only members" without rows on a shape where a literal and a parameter can differ. Second class GAP-05: TO-2's `compared` cell compares a bare int column, where both forms return the row — G-01 — preventable: yes
- **igor-MIN001** (PostgreSQL truncates a double through `numeric`, 15 significant digits) — GAP-02 — `P10` stated the loss itself and marked it "reasoned from the map being ported, unprobed", so it was an open `P4` question, not an adjudication. `P5` never considers the one-argument `trunc(double precision)`. Second class GAP-05: TO-1's values cannot show a digit loss. The defect is also on master, so the plan carried it over and did not cause it — G-01 — preventable: yes
- **igor-MIN002** (with `PreferClientCalculation` on, the moved members are computed in SQL) — not-a-gap: reviewer-disagrees-with-P10 — `P10` A-5 has the reason and the measurements. The user kept it on 2026-12-30 (A-8) — — — preventable: n/a
- **igor-SUG001** (removing the map entries changes which calls a `UseMemberTranslator` translator gets, and what `Expressions.ConvertMember` returns) — GAP-01 — the `P3` list of user-visible deltas has no line for user code, although `P1` states the mechanism and E-3 removes the entries. Second class GAP-03: the `P7` rows cover linq2db's own producers and translators only — G-10 — preventable: yes

## Aggregate

Three attributed findings: GAP-02 × 2, GAP-01 × 1. One is not a gap. In both GAP-02 rows the plan had already written the loss down in `P10`, and the entry closed the question instead of opening a probe. Nine critic rounds corrected the evidence and wording around these entries; none contested them before the outside review. A `P10` entry that accepts a change against master needs a probe with an input on which the old and new forms can disagree. That would have prevented both.

## Recommended durable fixes

1. GAP-02 × 2 → `scripts/work-plan.ps1`: validate warns on "unprobed" in a `P7` deferral but not in `P10`. Add the warning for `P10` lines that say "unprobed", "not measured" or "reasoned", or call a change "inherent" or a "same trade-off" without a measurement of the rows.
2. GAP-02 × 1 (igor-MAJ001) → `skills/work-plan/SKILL.md`, step 5: when a change removes an attribute or map entry from a member, list every reader of each flag it carried, and say how the member gives the same answer afterwards.
3. GAP-05 second class × 1 (igor-MAJ001) → `agents/test-writer.md` and `docs/testing.md`: a test of literal against parameter needs a cell that compares with an expression (`col + 0m`), on SQLite.MS.

## Continuity

- First round in this ledger. igor-SUG001 is the third report of the same point on this split, after #6725 SUG001 and #6722 igor-SUG001.
- Both GAP-02 rows repeat round 1 of the #6398 ledger: inherited claims carried as settled text.
