# Gap ledger: feature-fix-fsharp-record-copy-setters

## Round 1 — reviewed HEAD 50d8e023cadf2217d4a8a43943a1ab5596dc5598

### Attribution

- **MAJ001** (an update over a CTE loses a value projected below it) — GAP-03 — `P7` searched only the `ParseSetter(` call sites and has no row for the helpers and node types D-2 relies on: `QueryHelper.GetUnderlyingField` returns null for a `SqlCteTableField`, and `IsUnchanged` / `ReadsTarget` / `ReadsField` took that for a member without a column. Known at plan time: the field type is on master since #5450, and `UpdateWithOutputTests.UpdateOverCteWithMultiTableQuery` writes through a CTE. Also GAP-05: no `TO-n` has a CTE target — — — preventable: yes
- **MAJ002** (a CTE joined with its own table updates the other table) — GAP-02 — `P12` round 2 closed the critic's point with "a CTE in a join stays refused as on master (probed)", a result for one shape generalised to every CTE join; no `P4` row asks what else fits "the one table of the updated type" in D-5. Also GAP-05: TO-10 has no CTE arm — — — preventable: yes
- **MIN001** (join tests run on three databases with a reason that is wrong for most of the others) — GAP-07 — TO-6 and TO-10 name SQLite, SQL Server and PostgreSQL without a reason, and the plan has no `conventions:` line, so *A narrowed provider set is a claim* was never recorded as loaded — G-01 — preventable: yes
- **MIN002** (identity tests run only on SQLite and SQL Server; seven databases refuse the statement on master) — GAP-08 — TO-1, TO-4 and TO-5 name every provider; the tests ran on one or two and G-01 recorded a pass — G-01 — preventable: yes
- **MIN003** (PR text incomplete) — GAP-07 — `P3` has no "User-visible deltas vs master" list, so nothing carried D-4's ignored projected value or `P10`'s `ON UPDATE` line into the PR text; the conflict with #6882 could not be known, that PR was opened later — — — preventable: partly
- **MIN004** (F# merge and `InsertOrUpdate` tests check rows only) — GAP-08 — TO-1 and TO-3 ask for the `SET` text; the F# helpers assert rows, and G-01 recorded both as passed — G-01 — preventable: yes
- **SUG001** (F# fields that differ in case: no test for `InsertOrUpdate` and `Insert … select`) — GAP-05 — D-7 names them as wrong on master, TO-12 covers only `Update` and a merge; no critic read A-3, which added both — G-01 — preventable: yes
- **SUG002** (constructor plus initializer, first rows of an ordered query, key-only table with a member without a column) — GAP-05 — no `TO-n` for three branches; D-3's last step "then the setter as written" also contradicts D-4, which leaves a member without a column out — G-01 — preventable: yes
- **SUG003** (swapped columns tested on SQLite and PostgreSQL only; wrong on MySQL) — GAP-07 — the comment gave a true reason for two databases while the attribute left out all but two; the MySQL defect is on master too (#6972) — G-01 — preventable: yes
- **SUG004** (no-change arm of `Merge` and `InsertOrUpdate` has no `SET` check) — GAP-08 — TO-7 says that all three keep the key out of `SET`; the tests checked it for `Update` only — G-01 — preventable: yes
- **SUG005** (a merge that changes nothing and matches on a non-key column is still refused by Oracle) — GAP-02 — D-3 assumes that the match condition uses the key; neither its failure-mode line nor `P10` names the case — — — preventable: yes, as a `P10` line
- **FB-NAME001** (identity table name too long for Firebird 3 and Oracle 11; this round's own test edit, not the PR as reviewed) — GAP-07 — `testing.md` limits such a name to 20 characters; nothing in the rule on widening a provider set points there, and the sweep's check misses positional records — G-01 — preventable: yes

### Aggregate

Eleven findings and one defect of the round itself: GAP-07 × 4, GAP-08 × 3, GAP-02 × 2, GAP-05 × 2, GAP-03 × 1. Both majors share one cause: a CTE as the update target was never on the plan's list of shapes, although the repository already had tests for it. The largest group is about tests that did less than their `TO-n` while G-01 recorded a pass.

### Recommended durable fixes (applied 2027-01-02)

1. `docs/work-plan.md`, the G-01 rule: before "pass", compare the test's provider attribute with the `TO-n`'s `providers:`, and each thing the `TO-n` says it asserts with an assertion in the test (MIN002, MIN004, SUG004).
2. `scripts/test-diff-sweep.ps1`: report an `[IncludeDataSources]` whose reason names only excluded databases or says "and others"; make `longIdentityTables` read positional records (MIN001, SUG003, FB-NAME001).
3. `rules/engine-edits.md`: a CTE column ends in `SqlCteTableField`, which is no `SqlField`; `GetUnderlyingField` and `GetTableOrCteContext(builder, path)` return null for a member of a CTE, and SQL Server can update and merge into one (MAJ001, MAJ002).
