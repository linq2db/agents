# Gap ledger — PR #6448 (issues/5706), no plan

## Round 1 — reviewed HEAD a886a53ec64023babd7b6671d1ae215c51026dac (2026-11-30, review 6105383668)

### Attribution

- **MIN001** (DB-less standalone `OracleForUpdateTests` fixture) — GAP-07 — P8 must declare each TO-n's fixture/data source/proof mode; testing.md:833 and :798 (#6435) not embedded; second class GAP-01 (:798 phrased for provider-invariant tests); round-1 MIN003 of the prior reviewer asked for this move and was accepted half-done — G-09 — preventable: partly
- **MIN002** (parameterised `SubQueryHint` overload remarks promise FOR UPDATE rendered as `FOR UPDATE(x)`) — GAP-03 — P7 recogniser row per `SubQueryHint` overload and its builder admitted by `IsForUpdate` (work-plan.md:170) — G-03 — preventable: yes
- **SUG001** (`LockingModes` cannot fail on OF or mode suffix) — GAP-05 — TO-n red inputs (drop OF, drop suffix) + G-01 mutation record — G-01 — preventable: yes
- **SUG002** (contention tests hang if NOWAIT/SKIP LOCKED dropped) — GAP-05 — TO-n red input must be the dropped mode token, not only the dropped clause — G-01 — preventable: partly
- **SUG003** (LoadWith rejection documented, untested) — GAP-05 — TO-n for each rejection a D-n doc claim states — G-03 — preventable: yes
- **SUG004** (`RejectUnsupportedShapes` lacks scalar/IN/APPLY) — GAP-05 — P8 enumerates every nesting position the nested walk reaches; second class GAP-03 — G-01 — preventable: yes
- **SUG005** (MERGE USING source rejected, docs list only INSERT/UPDATE/DELETE) — GAP-03 — P7 row per SqlStatement kind reaching `PrepareRootQuery` — G-03 — preventable: yes
- **NIT001** (attribute column not padded) — GAP-07 — code-design.md:497 not embedded; no detector (sweep check 13 needs an already-padded attribute) — G-09 — preventable: partly
- **NIT002** (missing blank line) — GAP-07 — Test layout not embedded; second class GAP-08 (sweep `memberSpacing` hits it, never run) — G-01 — preventable: yes
- **NIT003** (one-line / lambda-nested chains, redundant `System.`) — GAP-07 — testing.md:687 rule 1; sweep misses continuation-line chains — G-01 — preventable: partly
- **NIT004** (three calls on one continuation line) — GAP-07 — same rule 1; sweep misses `:187` — G-01 — preventable: partly
- **NIT005** (one-line `from … join … select`) — GAP-07 — testing.md:747 rule 2 not embedded; no sweep check, not in copilot-instructions — G-09 — preventable: partly

Review notes (not counted as findings):
- NOTE-1 (no server run on 173a5f3ac / a886a53ec) — GAP-08 — DoD:11 / G-01 re-run after a Source change — G-01 — preventable: yes
- NOTE-2 (only Oracle.*.Managed ran the new tests) — GAP-02 — "executes on all Oracle providers" checkable against the baselines PR; DoD:12 — G-01 — preventable: yes

### Aggregate

12 of 12 findings trace to blocks a Tier M plan would have required: 6 convention embed (GAP-07), 4 P8 obligations that could not go red (GAP-05), 2 P7 enumerations (GAP-03). Systemic pattern outside the plan mechanism: with no plan, the prior reviewer's round-1 findings acted as the plan, and every gap in their class lists passed straight through (SUG004 shape list, SUG005 DML list, MIN002 doc directive, SUG002 contention spec, MIN001 accepted half-done) — 5 of 12.

### Recommended durable fixes

1. `agents/code-reviewer.md` rubric rule (+ `docs/acting-on-findings.md` counterpart): a class finding enumerates the class's members from code, or labels its list "examples — enumerate the rest"; a re-review marks it fixed only after checking the class.
2. `scripts/test-diff-sweep.ps1`: rule-1 check on continuation lines (and trailing `().Sql`); check 13 flags unpadded attributes beside padded members; new checks for rule 2 (join on one line) and a non-TestBase `[TestFixture]` building `new DataConnection(… "Data Source=unused")`.
3. `.github/copilot-instructions.md` *Testing* (linq2db repo): inline rule 2, the provider-specific-SQL-test-in-`<Provider>Tests` rule, and the substring-assertion-must-fail-against-pre-fix-SQL rule.

### Corpus trace

- MIN001 — `docs/testing.md:798` add the provider-specific case (`<Provider>Tests`, `[IncludeDataSources(true, All<X>)]`, assert `LastQuery`/`ToSqlQuery`).
- MIN002 — `docs/acting-on-findings.md:51` extend to sibling overloads and their `Sql.QueryExtension` builders.
- SUG001 — `docs/testing.md` *When a substring assertion is vacuous*: a token that also appears elsewhere in the statement pins nothing; anchor on the clause or `EndsWith`.
- SUG002 — `docs/testing.md` *Tests that pass but catch nothing*: a test whose regression blocks sets a short `CommandTimeout` on the blocked side.
- SUG003 — `docs/definition-of-done.md:16`: every throw/rejection a remark promises is pinned by a test.
- SUG004 — `docs/testing.md:839`: a rejection walk over the query tree gets one case per nesting position.
- SUG005 — covered by fix 1.
- NIT001 / NIT003 / NIT004 — `scripts/test-diff-sweep.ps1` (fix 2); `docs/testing.md:687` continuation-line example.
- NIT002 — detector exists; delivery only.
- NIT005 — fixes 2 and 3.
- Delivery: the rules the PR follows are exactly those inlined in `.github/copilot-instructions.md`; the ones it breaks are not. Consistent with the author's agent seeing only that file (unproven).
