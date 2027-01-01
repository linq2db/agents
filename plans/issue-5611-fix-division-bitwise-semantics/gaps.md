# Gap ledger — PR #6450 (issue/5611-fix-division-bitwise-semantics)

## Round 1 — reviewed HEAD 8eec2820d (2026-11-24)

No plan on this branch (split out of #6427 without one); attribution names the #6427 block the item came from (`.claude/plans/issue-5527-provider-operator-precedence/plan.md`) or a block only a split plan would have carried.

- **BLK001** (mixedWidths arm red on T-SQL/SqlCe/Sybase) — GAP-02 — split premise "none needs the new precedence mechanism" never probed; arm green in #6427 only via its T-SQL table; local runs had no T-SQL provider; second class GAP-08 (no test-all on the port head before opening) — G-01 — preventable: yes
- **MAJ001** (RangeUnion Additive; `a.Union(b.Except(c))` → `a + b - c`) — GAP-05 — no TO-n for #6390's own counterexample; #6427 P7 "covered by E-17", TO-6 test-defined templates only; classes chosen for #6427's rule kept under master's `Wrap`; second class GAP-02 — — — preventable: yes
- **MIN001** (HANA/Informix `ulong` fractional) — not-a-gap: reviewer-disagrees-with-P10 — A-3 Risk "P10" note (never in the P10 block), reversed by the user in A-5; did not travel to the split body
- **ITEM12** (`ulong` → DECIMAL providers without override) — GAP-02 — E-22 asserted default-`null` providers truncate, keyed on CLR type only; TO-14 `ulong` arm projection-only — G-01 — preventable: yes
- **ITEM13** (DECIMAL-stored `int` on providers without override) — GAP-02 — same E-22 assumption; A-3 Risk covered the override providers only — — — preventable: yes
- **ITEM14** (MySQL `~` on uint/ushort/byte) — not-a-gap: reviewer-disagrees-with-P10 — A-3 Risk recorded `uint` only (GAP-03 residue for the other widths); reversed under A-5
- **MIN002** (MySQL `DIV` template nullability Undefined) — GAP-03 — E-22 reused the interval-only template for every integer `/` without re-checking its construction contract — — — preventable: yes
- **MIN003** (YDB `string.Join` mixed types untested) — GAP-05 — change absent from #6427's plan; "failed on master too" unbacked — G-01 — preventable: yes
- **SUG001** (SQLite local `IsFloating`) — GAP-04 — `NumberTypeExtensions` cited by A-3 itself; reuse rule covers `DataType` predicates only — — — preventable: partly
- **SUG002** (YDB `UnsignedOf` / MySQL `IsSignedInteger`) — GAP-04 — composition of existing `NumberTypeExtensions` members written locally — — — preventable: partly
- **SUG003** (cast-once only in `Component`, not `Composed`) — GAP-03 — A-4 scoped the collapse to one path; second class GAP-08: G-02 recorded "cast once" as pass against contradicting baselines — G-02 — preventable: yes
- **SUG004** (template-class changes untested, HANA `CharIndex*2`) — GAP-05 — "covered by E-17"; TO-6 lacks in-repo template arms — — — preventable: yes
- **SUG005** (`Issue4469Test2` split vestigial) — GAP-01 — testing.md says split for per-arm gates, no inverse rule — — — preventable: partly
- **NIT001** (nested NUnit chain) — GAP-07 — rule exists (testing.md rule 1) but no plan `conventions:` line; second class GAP-08 (sweep lists `nestedChains`) — G-01 — preventable: partly
- **ITEM16** (SQLite cast-of-cast) — GAP-02 — E-27's "does not re-match" checked the node, not a parent whose operand is its output — — — preventable: yes
- **OOS-ISEMPTY** (`isempty((a * b))`) — not-a-gap: reviewer-disagrees-with-P10 — P10 accepted churn, reversed by A-5
- **CORPUS-SCALAR** (testing.md scalar rule stale since #6131) — not-a-gap: out-of-plan-scope — #6099 plan deferred the edit with no owner/trigger

### Aggregate

13 of 17 trace to a plan block; 10 inherited from #6427 blocks (E-22 ×2, E-27, A-3 DIV reuse, A-4 Component, E-17/TO-6 ×2, three reversed carve-outs), 2 split-specific (BLK001, MIN003), 4 code conventions, 1 stale corpus deferral. Dominant: GAP-02 ×4 ("server already does X" / "won't re-match" settled from CLR type or the node itself, unprobed on the differing case); then GAP-05 ×3.

### Recommended durable fixes (proposed, not applied)

1. `pr-and-push.md` port recipe: re-prove a port under its new base (one provider per dialect family incl. T-SQL, or test-all on the port head), probe body premises, carry the parent's carve-outs touching moved code into the port body.
2. `code-design.md` (~:277) + `plan-critic.md`: a "dialect already gives C# semantics" default is checked per CLR type against the provider's mapped DB type; a rewrite must not fire in a parent whose operand is its own output.
3. `work-plan.md` / `work-plan/SKILL.md` operator-table trigger: include a template's declared class; every in-repo template whose class changes gets a TO-n; a closed issue's counterexample goes in verbatim.
4. `code-design.md` (~:281): "a wrapper template" → "any template over operands"; sweep sibling sites when a rule is written from one instance.
5. `code-design.md` (~:388): reuse rule generalized to CLR-type predicates, home `NumberTypeExtensions`.
6. `code-reviewer.md` rubric: a PR-body SQL-shape claim ("once", "no X") is verified by grepping baselines for the forbidden shape.
7. `testing.md` (~:111): removing the gates that justified a split merges the split back or records why not.
8. `test-diff-sweep.ps1` (~:80): qualify the nested-chains note — an NUnit constraint chain in `Assert.That` is a rule-1 defect.
9. `work-plan.md` P7: a `deferred:` corpus edit names the step that executes it.

## Round 2 — reviewed HEAD 62a37af47 (2026-12-28)

Attributed against the plan as committed for A-1 to A-3 (2026-11-26), without A-4. Reviewed head: a local merge of the pull request head `5f23c4f77` with master `8f45189b6`.

- **MAJ001** (`a & ~b` over `ulong` wrong or rejected on SQLite, Informix, Firebird 2.5) — GAP-02 — P4 U-7 asked only whether `18446744073709551615 - x` can be evaluated, and P1 / U-6 measured only a bare `~(ulong)`; no row asked what the base gives for the same `~` under `& \| ^`, so D-4 replaced a form that was right there and P3 lists no such delta; second class GAP-05: TO-9 has the exact shape for `uint`, TO-10 only a bare `ulong` — G-01 — preventable: yes
- **MAJ002** (the same over a `ulong` member stored as Int64) — GAP-02 — D-4 is "keyed on the result only" and no P4 row crosses it with the operand's storage type, although D-3 of the same plan exists because CLR type and storage differ; `code-design.md:343` was in force but its text covers only a hook's "no rewrite" default, not a rewrite that fires where the storage needs none — G-01 — preventable: yes
- **MAJ003** (`~(uint)x` overflows on read for a negative `x`) — GAP-02 — D-4 assumes the operand is within 0..2^32-1 on the server, but `(uint)x` is only a cast to a wider signed type there; it rejected `~x & 4294967295` for "needs bitwise `&`; no `ulong` form" without naming the input on which the two forms differ, and TO-9 / TO-9c run on ID 1 to 12 only — G-01 — preventable: yes
- **MAJ004** (DB2 `ulong` division keeps its fraction) — GAP-02 — U-1 put DB2 in the green set from `(x * 9 + 2) / 4`, whose DB2 quotient has scale 0; a bare dividend has another precision and keeps the fraction, so D-1, E-9a and the comment at `DB2SqlExpressionConvertVisitor.cs:18` generalise one cell, and TO-4 reuses it — G-01 — preventable: yes
- **MIN001** (DECIMAL-stored `int` not cast through a CTE, conditional, scalar sub-query, second Concat branch) — GAP-03 — P7's `GetDbDataTypeImpl` row and U-18 list only arithmetic, function and aggregate operands; no row lists the node kinds that carry another expression's value, and the walk's `_ => false` arm (`SqlExpressionConvertVisitor.cs`, `ReadsNonIntegerStorage`) has neither a TO-n nor a P10 line — — — preventable: yes
- **MIN002** (PostgreSQL `Sum(long) / 2` keeps the fraction in HAVING) — GAP-02 — D-3 tests what a column is stored as, and no P4 row asked what type the server computes for an integer aggregate (`sum(bigint)` is numeric); TO-5's `Sum(X)` cell covers a DECIMAL-stored member only — — — preventable: partly
- **MIN003** (large PostgreSQL `ulong` quotients one too high) — GAP-02 — D-2 rests on "floor equals truncation", which holds for the exact quotient and not for one PostgreSQL has already rounded; no P4 row at the top of the range, and D-2's own Informix note says TO-4 uses small values. The headroom rule at `work-plan/SKILL.md:229` (2026-11-08) was in force — G-01 — preventable: yes
- **MIN004** (`~(-x)` renders `~-x`) — GAP-02 — the A-1 operator table in P7 names this cell ("nested unary, `Wrap(90, 90)` false") and leaves it bare from precedence alone; U-24 measured `~1 - 10` on PostgreSQL but never `~-1`, and `work-plan.md:150` (2026-11-16) asks for a kept test of a bare cell where a sign decides the reading — — — preventable: yes
- **MIN005** (`string.Join` with a NULL non-string first item: a loud failure became a wrong value on SQL Server 2022) — GAP-02 — D-13's reach lists every node the new result type flows to, but no P4 row asked what a read that used to throw now returns, and TO-7 seeds no NULL item; `work-plan/SKILL.md:124` (2026-11-08) asks for that probe. #6492 was filed the day after the commit without a P10 line — — — preventable: yes
- **MIN006** (stale #6492 gate on Access LibRed) — GAP-10 — the gate was created on master on 2026-12-17 (`b869aa5ff`), three weeks after the last plan commit, and arrived only with the review's own merge; `gates-fixed-on-base.ps1 -Incoming` (`pr-and-push.md:30`) is the step for it when that merge is pushed — — — preventable: no
- **MIN007** (Access LibRed missing from the #6469 gates) — GAP-08 — P10 (A-2) and G-01 left LibRed to CI because it was "not configured locally", the head was pushed on 2026-11-27, and nobody read its CI result back into G-01; this review ran LibRed locally from the CI package — G-01 — preventable: yes
- **MIN008** (`UnsignedLongNegationResults` red on Firebird 2.5 / 3) — GAP-02 — U-7 is "resolved-by reasoning" for Firebird as one family and A-1 closed it as "Firebird green" from Firebird 5 alone; the literal 2^64-1 does not parse before version 4, and `work-plan/SKILL.md:207` asks for one provider per dialect tier; second class GAP-08 (CI red not read) — G-01 — preventable: yes
- **MIN009** (`IntegerDivisionLeavesOtherOperandsUncast` cannot fail for its reason) — GAP-05 — TO-5b is `proof: control` over `MoneyValue`, a `decimal` member that D-3's test for an integer member excludes anyway, so the mutation it names cannot turn it red; G-01 records it as green with no red mutant run — G-01 — preventable: yes
- **MIN010** (SAP HANA `Add_Seconds` as double has no test) — GAP-03 — the edit (`e643c6834`) was on the branch before the plan, and P7 has no row for the file because the plan covers "the fix set" only; `work-plan.md:166` asks for a row per surviving file; second class GAP-05 — — — preventable: yes
- **MIN011** (PR body overclaims, omits fixed issues, names old tests) — GAP-08 — P9 has no row for the PR body, although `definition-of-done.md` has asked since 2026-10-17 to re-check it after every push; the update of 2026-11-27 appended a section and left the claims above it. #6340 (2026-11-16) and #6200 (2026-10-29) were findable then; #6662 and #6768 were filed in December — G-10 — preventable: partly
- **MIN012** (five unplanned files, gates pending, no sweep record) — GAP-08 — the head was pushed with G-02 and G-06 to G-09 pending and no recorded `reconcile` or `validate -Done` run; second class GAP-09: the files come from commits older than the plan (`e643c6834`, `91c714f22`, `93ecb370d`) and from a merge resolution, so no amendment named them. G-01's sweep counts name no swept commit — G-09 — preventable: yes
- **SUG001** (no NULL cells for the new nodes, none for `ConcatArrays` precedence) — GAP-05 — P3 embeds the template-nullability rule but only TO-6 (`/`) has a nullable operand, and the D-2 and D-4 templates have none; `ConcatArrays`' new class (`93ecb370d`) has no P7 row or TO-n, although `work-plan.md:150` asks for one per template whose class changes — — — preventable: yes
- **NIT001** (stale comment `StringJoinTests.cs:575`) — GAP-10 — the comment came from master on 2026-12-17 (`b869aa5ff`) with the #6200 gate; the review's merge dropped the gate and kept the text that explained it — — — preventable: no
- **NIT002** (`DateTimeFunctionsTests.cs:2233` does not say why SAP HANA only) — GAP-06 — *A narrowed provider set is a claim* is in the plan's P3 / P8 conventions, but the test (`91c714f22`) is older than the plan, and `narrowedWithoutReason` accepts any comment line above the attribute as a reason — G-01 — preventable: partly
- **NIT003** (extra space `MathFunctionTests.cs:798`) — GAP-08 — a layout slip in `6a6d57cb9`; the diff read (G-09), whose layout scan has reported misaligned columns since 2026-10-29, never ran. The author-side `style-sweep.ps1` came two days after the commit — G-09 — preventable: partly

### Aggregate

GAP-02 dominates with 9 of 20, followed by GAP-08 ×4, GAP-03 ×2, GAP-05 ×2, GAP-10 ×2 and GAP-06 ×1. In seven of the nine (MAJ001 to MAJ004, MIN002, MIN003, MIN008) one convenient cell was measured (a bare `~`, a positive ID, a scale-0 quotient, a small value, Firebird 5) and the result was written down for the whole type or provider family. All three regressions come from D-4: the plan measured where the server's `~` was wrong and never where it was right. The change that would have prevented the most is a P4 grid for any emulated operator, run on the base as well: storage × value range × enclosing operator × dialect tier. It reaches those seven. The second cause is separate: the branch was pushed with most gates open and its CI result was not read back.

### Recommended durable fixes (proposed, not applied)

1. GAP-02 × 7 → the scout brief in `work-plan/SKILL.md` step 5, with a matching attack vector in `plan-critic.md` → when a design replaces or adds an emulation of an operator over a type the server lacks, P4 owes one grid, measured on the base and on the prototype. Its axes: storage of the operand (native, DECIMAL, signed 64-bit, REAL); operand origin (bare column, arithmetic, aggregate); value (negative on the server, top of the range, NULL); enclosing operator; and one provider per dialect tier. A cell the base answers correctly must stay correct or be a P3 delta. Today the parts are scattered (`code-design.md:343`, `plan-critic.md:218`, `work-plan/SKILL.md:207` and `:229`), each with a narrower trigger that this design did not match. (MAJ001 to MAJ004, MIN002, MIN003, MIN008.)
2. GAP-08 × 4, GAP-03 × 1 → `work-plan.ps1` and the pre-push item of `definition-of-done.md` → for a branch with an open pull request, a gate still pending is an error in `-Action reconcile`, not a warning seen only by `validate`. Also match `(pending; …)`: the check at `work-plan.ps1:454` looks for the literal `(pending)`, so by reading, this plan's G-01 "(pending; partial results…)" is not reported even with `-Done`. After the push, G-01 stays `blocked` on the CI run until that run is read. (MIN007, MIN010, MIN011, MIN012, NIT003.)
3. GAP-03 × 1, GAP-02 × 1 → `plan-critic.md:216` → extend the per-node-kind rule to the kinds a walk stops at. A helper that reads through an expression lists every AST node that can carry another expression's value (CTE field, column, each set-operation branch, sub-query, conditional and CASE arms, coalesce, aggregate, parameter), and each default arm needs a TO-n or a P10 line. (MIN001, MIN002.)

### Continuity

All nine round-1 recommendations are in the corpus. They were adopted in `16d3141` on 2026-11-25, one day before this branch's fix commits, so the header "proposed, not applied" on that list is out of date.

| Round-1 recommendation | Where it is now | Round 2 |
|---|---|---|
| 1 re-prove a port on its new base | `pr-and-push.md:26` | Binds before opening only. MIN007 and MIN008 are the same miss (families red in CI) on a follow-up push |
| 2 "dialect already gives C# semantics" checked per storage type | `code-design.md:341`, `:343`; `plan-critic.md:222` | In force, partly missed: it covers a hook's "no rewrite" default, not a rewrite that fires (MAJ002), and asks for the mapped type, not the server's computed type or value range (MAJ004, MIN002, MIN003) |
| 3 a template whose class changes gets a TO-n | `work-plan.md:150`; `work-plan/SKILL.md:235` | In force, missed: the plan covered `CharIndex` and the range operators, not `ConcatArrays`, changed in the same commit (SUG001) |
| 4 any template over operands declares its nullability | `code-design.md:363` | Followed by the new templates; the missing half is the NULL test (SUG001) |
| 5 reuse `NumberTypeExtensions` | `code-design.md:476` | Held, no recurrence |
| 6 SQL-shape claims checked against baselines | `code-reviewer.md:334` | The shape claim did not recur; other body claims did (MIN011) |
| 7 merge a split back once its gates go | `testing.md:155` | Held, `Issue4469Test2` is folded |
| 8 nested constraint chains are a defect | `test-diff-sweep.ps1:170` | Held, no recurrence |
| 9 a deferred corpus edit names its step | `work-plan.md:160` | Not exercised |

Round-1 findings that recur:

- MIN001 of round 1 and ITEM12 (`ulong` division keeps its fraction) → MAJ004 and MIN003: the fix set was built from a probe that could not separate DB2, and from small values.
- ITEM13 (`int` stored as DECIMAL) → MIN001: fixed for a direct member, missed behind a CTE, a condition, a sub-query or a set-operation branch. MIN002 is the same division over a type the server computes.
- ITEM14 (`~` on unsigned types) → MAJ001, MAJ002, MAJ003 and MIN008: all four come from the fix for that item.
- MIN003 of round 1 (`string.Join` over mixed item types untested) → MIN005: the test added for it has no NULL item.
- SUG004 (template-class changes untested) → SUG001: fixed for the instance named, not for its siblings.
- BLK001 (provider families not run before the push) → MIN007 and MIN008.
- The skipped-gate pattern, second class of BLK001, SUG003 and NIT001 in round 1 → MIN007, MIN011, MIN012 and NIT003, now a class of its own.

Not recurring: BLK001's shape itself, MAJ001, MIN002, SUG001, SUG002, SUG003, SUG005, NIT001 and ITEM16 of round 1. Finding ids restart each round, so equal ids in the two sections are different findings.
