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
