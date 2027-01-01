# Gap ledger: PR #6745 (no work plan)

## Round 1 — reviewed HEAD 70823ccbb

No plan on this branch and no `P9` results. Each row names the block a Tier M plan would have needed.

### Attribution

- **igor-MAJ001** (detail ordered by an unpartitioned ranking window) — GAP-02 — needed a `P4` row "which window keys does master order wrongly in a detail without APPLY?", with one probe per window kind (partitioned aggregate, unpartitioned `ROW_NUMBER` / `RANK` / `DENSE_RANK`); the body generalises #6676's `Sql.Window.Count` case to "master returned a wrong order" for every window, and the detail test uses only a partitioned `COUNT` — — — preventable: yes
- **MAJ002** (correlated subqueries that keep their rows) — GAP-03 — needed `P7` rows for the correlated consumers of `OrderByBuilder` (scalar `FirstOrDefault` in `Select` / `Where`, detail with `Take`, `SelectMany` with `Take`, `Contains` with `Take`) on the providers without APPLY, and one for the checks that count subquery levels (`MoveSingleOuterJoinToSubQuery`, `OptimizeApplyJoin`); second class GAP-02, the same untested claim about master — — — preventable: yes
- **MAJ003** (`SelectMany` without `Take`) — GAP-03 — needed the same `P7` consumer list with a `SelectMany` row without `Take`; the new `IsValidForOrderBy` check needed a row for `OptimizeApplyJoin`, which looks for the correlation only in the query it is given — — — preventable: yes
- **MIN001** (description does not match) — GAP-02 — needed a `P3` "User-visible deltas vs master" list with a measured master result per line: points 1 and 2 repeat the untested claim behind MAJ001 to MAJ003, point 3 (`Where` after a window ordering) is a changed shape nobody listed; point 4 is the separate re-check of the description after the last push and CI (G-10), of which there is no record — G-10 — preventable: yes
- **MIN002** (second query of the detail test never runs) — GAP-05 — needed two `P8` obligations, one for the window in `OrderBy` and one for the projected window, each with its own measured provider list; in the combined test the second query cannot go red where the first is declared to throw — G-01 — preventable: yes
- **SUG001** (missing test shapes) — GAP-05 — needed one `TO-n` per consumer shape and per window kind; group 1 follows from the `P7` rows missing for MAJ002 / MAJ003 and the `P4` row missing for igor-MAJ001, group 2 (`Where`, NULLS position, `ConcatenateOrderBy`) from changed or carried-over behaviour with no obligation — G-01 — preventable: yes
- **SUG002** (internal error on `Take(n).Delete()`) — GAP-03 — needed a `P7` row for DML over an ordered and limited source (`OrderBy(window).Take(n).Delete()`), with its result on master and on the branch; the probe would have shown the internal error, but no working query broke, so a planner could have deferred it — — — preventable: partly
- **NIT001** (comment wording) — GAP-10 — "No provider gets a window in ORDER BY" overlooks the exception at lines 105-118 of the same method; no plan block carries that, only a read of the finished diff does — — — preventable: no

### Aggregate

GAP-03 ×3, GAP-02 ×2, GAP-05 ×2, GAP-10 ×1. 7 of 8 findings trace to blocks a Tier M plan would have required. They share one cause: the effect on master was measured on #6676's shape (a detail ordered by a partitioned `COUNT`) and then stated for every window and every consumer on providers without APPLY. One table would have prevented the most: consumer shape × window kind (partitioned / unpartitioned), run on master and on the branch, on at least one provider without APPLY.

### Recommended durable fixes

1. `docs/definition-of-done.md:38`, the shape list for a branch without a plan: add scalar `FirstOrDefault` in `Select` and `Where`, `SelectMany` with and without `Take`, correlated `Contains` with `Take`, `Take(n)` before `Delete` / `Update`. Run them on at least one provider without APPLY, and vary the input that decides whether master is wrong (for a window: with and without `PARTITION BY`). A "master was wrong" line names the inputs it was measured with.
2. `skills/work-plan/SKILL.md:218`, "When a rewrite moves a subquery to another clause": widen it to a rewrite that adds a query level or stops two levels from merging. List the checks that count levels or look for the correlation in one level only, and probe a correlated query on MariaDB, DB2, YDB and Informix.
3. `docs/testing.md:147`, "Assertions after the gated one never run": add that a declared throw (`[ThrowsForProvider]` and the other `Throws*` attributes) ends the test the same way, for good. A test has one refused query; a second one gets its own method and its own measured provider list.

### Corpus trace

- igor-MAJ001, MAJ002, MAJ003, MIN001 points 1 to 3, SUG001 · rule: `docs/definition-of-done.md:38` · why it did not fire: its shape list has no correlated scalar, `SelectMany` or `Contains`, names no input axis for windows, and its throw clause reads as an explicit `throw`, while this refusal is a side effect of a new query level · correction: 1 · recurs: `plans/issue-6701-fix-window-nulls-outer-join/gaps.md:14`, `plans/feature-fix-repeated-subquery-insert/gaps.md:63`, #6581 SUG001 / SUG002
- MAJ002, MAJ003 · rule: `skills/work-plan/SKILL.md:218` · why it did not fire: written on 2026-12-30, after the branch's commits, and it covers a move to another clause, not an added level · correction: 2 · recurs: #6824, #6615
- MIN001 point 4 · rule: `docs/definition-of-done.md:38` is complete; nothing shows that it was applied after the merge push of 2026-12-25 · correction: none
- MIN002 · rule: `docs/testing.md:147` · why it did not fire: written for `[ActiveIssue]` gates that will drop, not for a declared throw · correction: 3 · recurs: #6151
- SUG002 · rule: `agents/code-reviewer.md`, "A new refusal needs a master run", names `Delete` / `Update` · why it did not fire: reviewer-side only · correction: 1 (its DML entry)
- NIT001 · no rule, none needed
