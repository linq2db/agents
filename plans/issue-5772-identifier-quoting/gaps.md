## Round 1 — reviewed HEAD dda437df09

No plan exists for `issue/5772-identifier-quoting`, so there are no `P9` results. Each row names the absent block. The branch would have been Tier L, because it edits `BasicSqlBuilder` and the provider builders. Line numbers in rows are from head ab25e0b2c2.

### Attribution

- **MAJ001** — GAP-03 — needed a `P7` callers row for `BuildObjectName` / `Convert`, which can now throw; `SchemaProviderBase.cs:326` calls it to build command text, outside any per-procedure `try` — — — preventable: yes
- **MIN001** — GAP-03 — same missing `P7` row; `GetPhysicalTableName` (`BasicSqlBuilder.cs:4779`) builds the object name before the table-expression check at `:4781`, so a name the SQL never uses is refused. The branch met the same input: `dda437df09` re-gated `ArrayTests.TestDateOnly` on the refusal of ``ArrayTTable`1`` — — — preventable: yes
- **MIN002** — GAP-03 — needed a `P7` mirrored-sites row per ported builder: does `RequiresQuoting` fire for that provider's own delimiter; Db2's (`DB2SqlBuilderBase.cs:239-251`) does not. Second class GAP-05: the delimiter `TO-n` needed an upper-case input; the gap is on master too — — — preventable: partly
- **MIN003** — GAP-01 — needed the `P3` "User-visible deltas vs master" list, with a line for Db2 non-ASCII quoting and one for Informix reserved-word aliases; the body says only "ported unchanged from #5772". Second class GAP-05: neither delta has a `TO-n` — — — preventable: yes
- **MIN004** — GAP-02 — needed a `P4` row "what does an empty part render as on each routed provider", probed on YDB; the test comment asserts "ignore it" for Firebird, ClickHouse and YDB together — — — preventable: yes
- **SUG001** — GAP-02 — needed a `P4` row separating one `"` from a pair, crossed with statements with and without parameters; the doc comment states only the pair's rewrite. `dda437df09`'s message records a further single-quote observation that never reached the code comment or the PR body — — — preventable: partly
- **SUG002** — GAP-05 — needed a `P8` `TO-n` asserting the escaped fragment per provider, with a wrong-escape mutation; the test ends in `.ToArray()` with no assertion — G-01 — preventable: yes
- **SUG003** — GAP-05 — needed one `TO-n` per (part kind × routed provider); the package test's comment says Firebird "stands in for" Oracle and DB2 — G-01 — preventable: yes
- **SUG004** — GAP-03 — needed a `P7` row listing existing tests whose expected failure moves from the driver to linq2db; `SpecialCharactersInColumnName_Rejected` holds three such names. `dda437df09` edited the neighbouring list and moved only `char "`. Second class GAP-05: no obligation covers `[` — — — preventable: yes
- **SUG005** — GAP-03 — needed a `P7` mirrored-sites row recording, per builder, whether its `DelimitIdentifier` override still differs from the new base default; PostgreSQL's does not — — — preventable: yes
- **NIT001** — GAP-07 — `testing.md:759` (one call per line) was not put in front of the author, since no plan means no embed step — G-01 — preventable: yes
- **NIT002** — GAP-10 — wording of one summary sentence ("Shared by the T-SQL family", `BasicSqlBuilder.cs:4884`); no design block carries it — — — preventable: no

### Aggregate

10 of 12 findings trace to blocks a Tier L plan would have required; NIT001 traces to the plan skill's embed step, and NIT002 to nothing. `GAP-03` dominates with 5 (MAJ001, MIN001, MIN002, SUG004, SUG005), followed by `GAP-02` × 2, `GAP-05` × 2, and `GAP-01`, `GAP-07` and `GAP-10` × 1 each. The cause is two unsearched maps: who calls the shared name builder once it can throw (MAJ001, MIN001, SUG004), and how each ported builder differed from its siblings before and after (MIN002, MIN003, MIN004, SUG005). The single most valuable artifact would have been the per-builder port table (four findings); the caller census bears on three, including the only Major.

### Recommended durable fixes

- GAP-03 × 2, GAP-02 × 1, GAP-01 × 1 → `P7` mirrored-sites bullet, `docs/work-plan.md:146` — when N sibling implementations are unified behind one base helper, add one row per sibling: guards only it had, inputs whose output moves against master, whether its predicate fires for its own special characters, and whether its override still differs from the base default. Each difference is kept, or becomes a `P3` delta with a `TO-n`.
- GAP-03 × 3 → `P7` contract-change bullet, `docs/work-plan.md:148` — add the direction "a shared SQL-builder helper gains a throw". List every caller, including those that render a name without executing or using it (schema provider, scaffolder, table expressions), and every existing gated test whose failure now comes from linq2db. Mirror the caller list in `definition-of-done.md:34`, which also binds a branch with no plan.
- SUG004 → `docs/testing.md:155` — also split a `ValueSource` when a change moves some arguments' failure from the driver to linq2db.

All three applied on 2026-12-28.
