## Round 1 — reviewed HEAD 682b05f72

Reviewer: igor-tkachev, 2026-12-30. Answered by A-6.

## Attribution

- **igor-MAJ001** (the clamp grew every `Stuff` / `Insert` / `Remove` on SQLite and Oracle) — GAP-02 — `P7` had the `AltStuff` row and TO-4 said that its length never exceeds the string, so the clamp does nothing there; `P10` L-7 recorded the growth and accepted it instead of asking for a tail without `Sql.Right` — G-02 — preventable: yes
- **igor-MIN001** (constant `Sql.Right` runs in SQL with `PreferClientCalculation` on) — not-a-gap: reviewer-disagrees-with-P10 — `P10` L-8 has the reason and the user's decision — — — preventable: n/a
- **igor-SUG001** (what a user translator of `Sql.Right` or `Sql.Substring` sees) — GAP-01 — the `P3` list of user-visible deltas had no line for user translators — G-10 — preventable: yes

## Aggregate

Two attributed findings: GAP-02 x 1, GAP-01 x 1. One is not a gap. The plan had the facts for MAJ001 in two places and accepted the growth as a cost.

## Continuity

- First round in this ledger. igor-SUG001 is the same point as in #6722, #6723 and #6725.
