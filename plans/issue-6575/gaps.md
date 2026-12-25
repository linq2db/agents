# Gap ledger — issue/6575 (#6576)

No work plan on this branch (external contributor), so there are no `P9` gate results. Each row names the block that would have carried the finding.

## Round 1 — reviewed HEAD 1a849cea51cf28d2bd5d86ee4f705c5518e73b97

- **SUG001** (suggestion) — GAP-03 — missing `P7` row: a parity table of `ExpressionEqualityComparer` against `EqualsToVisitor` by switch arm; the latter compares the `ChangeTypeExpression` operand under the bindings (`EqualsToVisitor.cs:114-116`), the former still calls `a.Equals(b)` (`ExpressionEqualityComparer.cs:488`), and `b5c4d14b13` fixed the same class only for kinds without their own arm (`:494`) — — — preventable: yes
- **SUG002** (suggestion) — GAP-05 — missing `P8` `TO-n` for `e5fe40033a`: a comparison-count test with the mutation "drop `|| bindings.AreIdentical`" (`ExpressionEqualityComparer.cs:406`); the skip changes the cost and not the answer, so no equality assertion can go red — — — preventable: yes
- **SUG003** (suggestion) — GAP-03 — missing `P7` row for the consumers that act on an "equal" answer: `SequenceHelper.ConvertTheSameWay` decides whether set-operation branches share one reading; on master `Concat` returned `[10, 10]` instead of `[10, 1]`, and no obligation asked for a query-level pin — — — preventable: partly
- **NIT001** (nit) — GAP-10 — the missing information is the maintainer's decision in this review to have a duplicate from `7ec71d5306` (2024-05-29) removed here; a plan would have left it alone under the unrelated-cleanup rule — — — preventable: no
- **igor-tkachev-MAJ001** (major, another reviewer, fixed in `e5fe40033a`) — GAP-03 — missing `P7` row for the skip condition that `478781f634` narrowed; `EqualsToVisitor.cs:29` already had the right one from #6258 — — — preventable: yes

### Aggregate

Dominant class GAP-03 (3 of 5). linq2db has two parallel expression comparers, and the PR brought scope bindings into one without comparing it with the other, which already had them. One parity table would have prevented SUG001 and igor-tkachev-MAJ001.

### Applied corrections

- GAP-03 → `skills/review-pr/SKILL.md` (cache-comparison file list) and `skills/work-plan/SKILL.md` step 5 (clause-parity table): a change to bindings or shared-node handling in one comparer is compared with the other.
- GAP-05 → `agents/code-reviewer.md` rule 3: a finding that adds or widens a skip asks for a work-count test and names its mutation.
- GAP-03 → `docs/review-rubric/rubric-tests.md`: a comparer fix is probed with a query for each consumer that acts on "equal".

### Continuity

- igor-tkachev-MAJ001 repeats #6258 MAJ001 (`plans/fix-lambda-parameter-binding-cache/gaps.md`), also about shared nodes under open bindings. #6258 put the right condition into `EqualsToVisitor`, and nothing recorded that the other comparer needs the same one.
- SUG002 repeats the class of `plans/issue-5738-scope-reference-correction/gaps.md`, whose lesson went to the plan side only.
- The gap from #6460 SUG001, a comparer test in one direction only, did not recur: the new tests cover equal and unequal pairs in both argument orders.
