# Gap ledger — feature/fix-repeated-subquery-insert (PR #6863)

## Round 1 — reviewed HEAD 7c05cc79d8f68c71b1744f410a2a98c66e876178

MAJ, MIN and SUG rows are the review of 2026-12-27, CI rows the full provider run of the same head, CRIT001 critic round 9 (2026-12-28).

- **MAJ001** (several columns of a limited sub-query with ties) — GAP-02 — P10 "any row is a right answer" is an argument without a measurement and holds for one column only; no probe had a secondary index, so both copies always read the same row — — — preventable: yes
- **MAJ002** (Firebird 5 identity insert returns null) — GAP-02 — no P4 row asks how each provider returns a key from INSERT … SELECT; the probe log had `identity-1 = []`, but the comparison with master skips equal results — G-01 — preventable: yes
- **MAJ003** (identity table name too long for Firebird 2.5 / 3) — GAP-07 — `testing.md` › Test layout has the 20-character rule, the author didn't have it at hand and no script checks it — G-01 — preventable: yes
- **MIN001** (`Throws.Exception` in TO-12) — GAP-07 — `testing.md` requires the message, but its first lines offer the bare form; critic rounds 6 and 7 reported it and only the MySQL arm was changed — G-01 — preventable: yes
- **SUG001** (MySQL message blames the database) — GAP-10 — wording that no plan block specified; copied from the neighbouring constant — — — preventable: no
- **SUG002** (no test for the MySQL refusal of a new row) — GAP-05 — D-4's failure mode names the case, TO-9 used an existing row only; critic round 6 asked for it and got a P10 line — G-01 — preventable: yes
- **CI001** (insert through a derived class's table) — GAP-02 — U-5 answered "filters are disabled for the target", true for query filters only: the discriminator predicate is added to the target's query anyway; P7 has no row for `InheritanceTests.cs` — G-01 — preventable: yes
- **CI002** (TO-13 on Oracle, ORA-38101) — GAP-02 — the shape was never measured on Oracle; critic round 7 named it as an unmeasured lead and a run on MySQL alone closed it — G-01 — preventable: yes
- **CI003** (YDB refuses the alias `Name.First`) — GAP-02 — U-6 says "not measured" for YDB and still ends "resolved-by probe"; both YDB runs stopped at CREATE TABLE — G-01 — preventable: yes
- **CRIT001** (identity tests insert the same value twice) — GAP-05 — TO-4 names no input that separates the new key from the previous one — G-01 — preventable: partly

GAP-02 dominates (5 of 10): each time the plan recorded an answer that its evidence didn't cover. Critic rounds had already named five of the ten (MAJ001, MAJ003, MIN001, SUG002, CI002); each was closed with a P10 line, for one provider or assertion only, or was not recorded in P12.

Recommended durable fixes:

1. `docs/work-plan.md`, *An unprobed lead is not carried to review*: P12 lists every objection, an objection about a set is closed per member, missing coverage of new behaviour is closed by a test and not by a P10 line, and a P10 line that answers a wrong-value objection cites a measurement.
2. `scripts/test-diff-sweep.ps1`: flag `Throws.Exception` without a message check, and identity entities with a table name over 20 characters; reword the lines of `testing.md` that offer the bare `Throws.Exception`.
3. `scripts/ci-lib-probe.ps1`: print the cases that gave the same value on every build instead of only counting them.

## Round 2 — reviewed HEAD 4d9b2c711643bf913496104b90d9283e1eb49cf5

Review of igor-tkachev, 2026-12-30. Both findings were confirmed and fixed in A-7.

## Attribution

- **igor-MAJ001** (Sybase and SQL Server 2005: the join of the update half became repeated scalars, "with the same result") — GAP-02 — P3 ("with the same rows") and P10 ("with the same result") state an equivalence that no P4 row asks about. Every sub-query that the upsert cases of probe3 and probe5 and the source look-ups of TO-6 read filters by a unique key, so none found two rows, the one input that separates a LEFT JOIN from a scalar. U-1 had already recorded that both dialects render the UPDATE's FROM, which contradicts D-3's "the join can't be rendered"; D-3 rejected the provider flag as "new surface for two old dialects", without a measurement — — — preventable: yes
- **igor-MIN001** (MySQL refuses a sub-query used once that reads the updated row by its own key) — GAP-02 — P1 ("folds it back into a scalar when it is used once"), P3 ("No SQL change for a sub-query used once") and D-3 ("so its SQL doesn't change") take single use as always folded. No probe had a single use that reads the target row: `up-once*` filters by a captured id, `up-corr`, `oth-corr`, `corr-*` and `self-row-*` all use it twice. D-4 and P10 therefore record the repeated form only, and the description and the message repeat that — G-10 — preventable: yes

Notes on the rows:

- MAJ001 contests a P10 entry, but it is not counted as `reviewer-disagrees-with-P10`: the entry's reason was a checkable claim that was false, and A-7 withdrew it.
- MAJ001 has no gate. The shape had no baseline on master, so G-02 showed only added files, and TO-6 asserts values that are equal on both sides. TO-8 checks for the kept join but left out these two dialects.
- MIN001: P9 has no G-10 row, the check of the PR text against the plan. It would not have been enough, because the text matched the plan and the plan had the gap.

## Aggregate

Both findings are GAP-02, and both go back to one decision: D-3 chose one behaviour for all one-command providers and rejected the provider flag. That cost Sybase and SQL Server 2005 their join. The target-row condition added for those same two dialects then took the fold away from MySQL. An intermediate build without that condition had already stored the right values on MySQL for the repeated form (`out13-main-probe5`, `corr-single-key-3` = 20, `corr-single-3` = 20), and P10 said so ("The fold would give the right value there"). The one change that would have prevented the most: when a rule for provider X takes working behaviour from provider Y, probe a condition per provider before the loss goes into P10. That covers MAJ001 and the repeated half of MIN001; the single use also needed a probe of its own.

## Recommended durable fixes

All three were agreed on 2026-12-30 and written.

- GAP-02 × 2 → `docs/work-plan.md`, P10, the entries "accepts a regression of released behaviour" and "accepts a correct result becomes wrong" (`:346-347`) — extend them to "a query that worked becomes refused, or loses its join": when the loss on one provider exists for the sake of another, the entry names the condition per provider (a flag) that was tried and its result. "New surface" alone is no reason. If the condition works, the choice is the user's.
- GAP-02 × 1 (MAJ001) → `agents/plan-critic.md:148` (a P3 deviation that claims equal rows), and one sentence in `docs/work-plan.md`, P3, "User-visible deltas vs master" (`:82`) — add the row count as an axis beside NULL: a change between a join and a scalar sub-query is probed with no, one and two matching rows, on master and on the branch, on each provider named. The P3 line names the inputs that were measured.
- GAP-02 × 1 (MIN001) → `skills/work-plan/SKILL.md` step 5, the closed-list rule — a new throw keyed on a state ("a setter still reads a join") is a closed list too: P7 lists the shapes that reach that state on master. Here that means used once or more, reads the target row or not, the target's own table or another, the row present or new. Each has its result on master and on the branch, and the PR text and the message are written from that table.

## Corpus trace

- igor-MAJ001 · rule: `agents/plan-critic.md:148`, since 2026-10-17 · why it did not fire: it is in the critic's file only, and the only axis it names is a NULL operand under each `CompareNulls` mode. P12 lists no objection to the sentence in any of the nine rounds; round 1 had P3 and P10 rewritten on this very point (whether Sybase keeps the join), and only the join was checked. Whether a critic looked at it and left it out can't be determined · correction: `agents/plan-critic.md:148` and `docs/work-plan.md:82` — the row-count axis · recurs: issue-5932 `gaps.md:196` (the source of that rule), and round 1 MAJ001 of this ledger
- igor-MAJ001 (the code comment "An upsert sent as one command has no FROM that could hold a join") · rule: `agents/plan-critic.md`, vector 8, "check each decision against the plan's own findings" · why it did not fire: U-1 names `BuildInsertOrUpdateQueryAsUpdateInsert` with both dialects, but P7 has no row for it. The conflict was treated as settled by P10's "same result" · correction: none beyond the first durable fix; the rule is clear and was not applied · recurs: —
- igor-MIN001 · rule: `docs/definition-of-done.md:35` ("a change that … adds a throw in a shared builder lists the shapes it newly admits") and `docs/work-plan.md:82` (the list of user-visible deltas) · why it did not fire: the first speaks of a shared builder, and this throw is in `MySqlSqlBuilder`. It also applies at PR time, and P9 has no G-10 row. P3's delta list has no line for MySQL's new refusals at all · correction: `skills/work-plan/SKILL.md` step 5 — the third durable fix · recurs: issue-6727 `gaps.md` MIN002 (a description that repeats P10's gap); round 1 SUG002 of this ledger (another unlisted case of the same D-4 refusal)
- igor-MIN001 (the refusal of the repeated form, accepted although the fold was measured right) · rule: `docs/work-plan.md:347`, since 2026-12-26 · why it did not fire: it speaks of a correct result that becomes wrong, not of one that becomes refused. The remedy that worked was recorded in P10 as a reason to wait for another issue, not put to the user · correction: `docs/work-plan.md:346-347` — the first durable fix · recurs: —

## Continuity with round 1

- **Round 1 MAJ001 recurs as igor-MAJ001:** a P10 sentence that calls two forms equal by argument, with probe data that can't tell them apart. Then it was "any row is a right answer" with no secondary index; now it is "the same result" with no second matching row. The fix of round 1 landed (`docs/work-plan.md`, "What counts as disposing of an objection"). It missed for two reasons: it covers only P10 entries that answer a wrong-value objection, and it was not applied to the P10 entries that already existed.
- **Round 1 SUG002 recurs as igor-MIN001:** the reach of D-4's refusal was again found by a reviewer, one shape further. A-3 added the new row that SUG002 named, and critic round 6 the repeated own-row form; neither round listed all shapes that reach the refusal.
- The other two fixes of round 1 landed as well (`anyExceptionAssertions` and `longIdentityTables` in `test-diff-sweep.ps1`; equal values listed by `ci-lib-probe.ps1`). They have no bearing on these findings.

## Round 3 — reviewed HEAD cd232a828b929d1312712a41757aaf39cf55c8f5

Review of 2026-12-31 (`code-reviewer`, two passes over `1807a67cb` and `a0fd5d9a6`), fixed in A-8. CRIT002 is critic round 13.

- **MIN010** (MySQL stores a wrong value when a folded sub-query reads a column set before it) — GAP-02 — critic round 12 named the left-to-right assignment, and P12 closed it as "also for a plain column and on master, not changed here". No probe had such a setter, and the previous head refused the statement, so A-7 turned a refusal into a wrong value — G-01 — preventable: yes
- **SUG030** (a declared key of raw SQL counts as unique) — GAP-02 — A-1 states that raw SQL is excluded; the check was read, not run, and the public constructor of `SqlRawSqlTable` leaves the table type unset — G-01 — preventable: yes
- **MIN030** (no test of the MySQL 5.7 refusal) — GAP-05 — A-7 took 5.7 out of three tests and put nothing in their place — G-01 — preventable: yes
- **SUG031** (no test of an identity insert from several rows on Firebird 5) — GAP-05 — A-2 records the measurement, TO-14 has one row per insert — G-01 — preventable: yes
- **MIN031, NIT030** (reasons above two provider lists name the wrong cause) — GAP-10 — wording — — — preventable: no
- **SUG032** (two refusals of P10 missing in the PR text) — GAP-10 — P10 was extended by A-7, the "Not covered" list was not compared with it — — — preventable: yes
- **CRIT002** (refusing the order can't be worked around in `Upsert`) — GAP-01 — the first version of A-8 assumed that the user controls the order of the setters — — — preventable: yes, by the critic round before the push, which found it

GAP-02 and GAP-05 dominate. MIN010 is the third time in this ledger that an objection of a critic round was closed with a sentence instead of a measurement (MAJ001 and CI002 of round 1). The rule that a P10 or P12 line answering a wrong-value objection cites a measurement exists since round 1 and was not applied to "also on master": that comparison was never run for the new shape.

## Round 4 — reviewed HEAD cd232a828b929d1312712a41757aaf39cf55c8f5

Review of 2026-12-31 (igor-tkachev), fixed in A-9.

- **SUG001** (a folded sub-query names the updated row by its table, where the statement gives it an alias) — GAP-02 — U-3 measured the refusal and named its cause before the first edit, and P10 closed it as an issue of its own; nobody linked the two that existed, #6876 and #6877, and A-7 then folded associations as well, so more upserts reached it — G-01 — preventable: yes, by weighing the cost of the fix (one condition) when P10 was written
