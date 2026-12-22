# Gap ledger: issue-fix-window-definition-keys (PR #6677)

## Round 1 — reviewed HEAD d33253b00 (2026-12-19, review 6424181906)

- **MAJ001** (fallback throws on g.Key) — GAP-02 — no P4 row asks whether the replaced node occurs elsewhere in the call; A-5's class line never crosses a fallback trigger with g.Key — — — preventable: yes, A-5's own axes crossed once give the shape
- **MAJ002** (ThenOrBy after Take) — GAP-02 — P7:172 names ThenOrBy as covered by E-14, while D-5 rests on "the subquery the OrderBy made", which ThenOrBy does not make — — — preventable: yes, the refuting condition is in the edited method
- **MAJ003** (CTE or set operation taken for a table row) — GAP-02 — round 13 objections 1 and 5 were answered by reading, not by a master probe — — — preventable: yes, one master probe per named shape
- **MAJ004** (native Access reads the NULL group) — GAP-02 — reviewer disagrees with P10:231; its reason compares with an earlier branch head, though master refuses these forms — — — preventable: yes, A-10 itself says the NULL key matches another group's rows
- **MAJ005** (ROLLUP subtotal reads 0) — GAP-02 — D-2 and D-3 rest on "a group's rows are the rows with its key", false for a subtotal row — — — preventable: partly, no existing rule prompts for grouping kinds
- **MAJ006** (two nested outer joins) — GAP-02 — A-10 speaks of the optional layer in the singular; no row asks which one when there are two — — — preventable: partly, the axis was findable, the right marker is not known yet
- **MIN001** (result depends on member order) — GAP-02 — round 7 objection 3 raised it and was closed on a probe of association joins only — — — preventable: yes, the objection was answered too narrowly
- **MIN002** (ordinal constant beside a window) — GAP-03 — P7 has a row for Sql.Ordinal, none for EnableConstantExpressionInOrderBy — — — preventable: yes, a list of the item kinds the clause can hold
- **MIN003** (keyless inheritance root throws) — GAP-02 — D-3 assumes that every descriptor column is a member of the key's type — — — preventable: partly, only a census of mapping shapes reaches it
- **MIN004** (description misses three changes) — GAP-03 — no row for a provider whose ON takes equalities only; P7:180 is the source of the false "every test under LikeSql"; P3 has no list of deltas against master — G-02 — preventable: yes, TestExtensions.cs shows the option is opt-in
- **SUG001** (TranslationFlags.Expand undocumented) — GAP-03 — the changed contract was known (round 1 objection 6), its doc was in no row — G-03 — preventable: partly, the missing docs predate the branch
- **SUG002** (arms equal a plain COUNT) — GAP-05 — TO-11 records a separating seed for the filtered arms only — G-01 — preventable: yes, the counts follow from the seed
- **SUG003** (comment on the keyed strategy) — GAP-06 — P10:227 already said the strategy returns the group without items — G-01 — preventable: partly, #6615 changed master during the review
- **SUG004** (item tests compare counts) — GAP-05 — TO-16 to TO-18 name no assertion on which items load — G-01 — preventable: yes, two arms have one item per group
- **SUG005** (NULL-keyed items on SQLite only) — GAP-05 — the reason given holds for the expression, not for the statement — G-01 — preventable: yes, the providers' ON support differs
- **SUG006** (fallback tested with Count and Sum only) — GAP-05 — P7:164 names the other aggregates, P8 has an arm for none — G-01 — preventable: yes, the list was already written
- **NIT001** (hand-written expected rows, no reason) — GAP-06 — the reason is in the plan (TO-23), not at the call — G-01 — preventable: yes, testing.md asks for it at the call
- **NIT002** (missing blank line) — GAP-10 — layout of a helper that did not exist at plan time — — — preventable: no

Aggregate: GAP-02 × 8 (all six majors), GAP-05 × 4, GAP-03 × 3, GAP-06 × 2, GAP-10 × 1.
Dominant cause: a mechanism picks its target by a phrase ("the subquery the OrderBy made", "a table row", "the group's rows"), and nobody asked what else fits that phrase.
