# Gap ledger: PR #6749

## Round 1 — reviewed HEAD 38d16e1fb6c43a20682692daacf64ec8de5baa08

## Attribution

- **MIN001** (operand and predicate kinds the UNKNOWN check hands to `CanBeUnknown` / `CanBeNullable`) — GAP-03 — `P7` at review time lists the callers of `TryMerge` and the SQL clauses, but no predicate or operand kinds: no row for the two default arms of the new check or the type-keyed answers behind them; secondary GAP-05, no `TO-n` over `BETWEEN`, `IN` or a condition inside another expression — — — preventable: yes
  - What the default arms relied on: `Between.CanBeUnknown` and `InList.CanBeUnknown` ask plain `CanBeNullable`; `SqlRowExpression.CanBeNullable` is true only when all values are nullable; `SqlSearchCondition.CanBeNullable` is always `false`, and conditionals, casts and columns pass that on. A list of kinds would have shown every shape of the finding.
  - Not GAP-05: TO-10 and TO-11 pin the two shapes critic round 2 named; `P8` could not hold the others because `P7` never listed them.
  - Gates: none would have caught it. `G-01` ran one mutation per clause, and a default arm that delegates isn't a clause. `G-09` ran; the artifacts don't say whether it saw this shape.

## Aggregate

One finding, one class (GAP-03): a mechanism, not a distribution. The check decides by node type, two critic rounds each found kinds it missed, and each answer patched the kinds named instead of listing the rest. A `P7` table of every predicate and expression kind that can hold a condition or a row would have prevented it.

## Recommended durable fixes

- GAP-03 × 1 → `work-plan/SKILL.md` step 5: extend the closed-list rule from "a switch whose default rejects" to "a classifier whose default arm delegates". `P7` lists every implementor of the method the default arm calls, with the answer read from its body.
- GAP-03 × 1 → `plan-critic.md`, the operand vector: widen "a design that wraps one operand" to "wraps or classifies"; name a `SqlSearchCondition` below a conditional, a cast or a selected column, and a `SqlRowExpression` in every operand slot of every predicate kind.
- GAP-05 × 1 (secondary) → `work-plan.ps1 -Action validate`: warn when a `P12` response to a `weak` round names a `TO-n` that no later round names and no `not re-attacked` line lists.
- `rules/engine-edits.md`: one line saying that `SqlSearchCondition.CanBeNullable` is always false for callers and that a row is NULL only when all its values are.

## Round 2 — review by igor-tkachev on bd90086c384cc621961433759caee50d5e19d79c

## Attribution

- **MAJ001** (an AND pair in a plain filter lost master's `1 = 0`) — GAP-01 — no success criterion says that the SQL may not get longer than master's where the rows are the same; `D-2` named the better variant and rejected it because it "needs new state in the visitor for a query that can't return a row anyway"; `P10` then listed the worse SQL as adjudicated, so no critic round attacked it again — — — preventable: yes
  - The rows were right, and every probe and gate compared rows. The SQL was compared with master only for `LikeClr`.
- **SUG001** (a selected `V == 3 || V != 3` changed from true to false for a NULL `V`) — GAP-05 — U-9 measured the negated AND pair on the client only; no `TO-n` read the value of a selected pair, and neither `P10` nor the PR description named the change — — — preventable: yes
- **MIN001** (`Sql.ToNullable(pair) == null` reaches the loop of #6884) — not a gap of this plan: the loop is on master, the pair only stopped hiding it.

## Aggregate

Two findings, two classes. Both are about what a reader sees apart from the returned ids: the SQL text and a selected value.

## Recommended durable fixes

- GAP-01 × 1 → `work-plan/SKILL.md`, success criteria: a fix that stops an optimization names the queries that keep master's SQL. A rejected alternative that is correct and renders master's SQL needs a reason other than extra state in the code.
- GAP-05 × 1 → `plan-critic.md`: for a change to a condition, ask for one test that selects it, beside those that filter by it.

## Round 3 — second review by igor-tkachev, on 807efb4df0d0d33f0692c592d3476e4c1b8dffd0

## Attribution

- **MAJ001, still open in two places** (an AND pair in a `MERGE` condition, and a pair below a NOT, render longer SQL than on master) — GAP-01 — both were known: `P10` listed them as adjudicated. The reasons were that each clause "would need its own hook", and, in `D-2`, that a flag for "below a NOT" would fold the pair of the original bug. Neither reason held for the design that was built: the clauses share one type test, and the fold runs after the visit, where the number of NOTs is final — — — preventable: yes
  - `P10` was written against the first version of A-5, which used a flag. The design changed twice in the same amendment, and the entries weren't read again.

## Aggregate

One finding, the same class as MAJ001 of round 2: an accepted loss that no longer had a reason.

## Recommended durable fixes

- GAP-01 × 1 → `work-plan/SKILL.md`, amendments: when a decision in `P5` is replaced, read every `P10` entry and every rejected alternative that names it again, and state for each whether its reason still holds.
- `plan-critic.md`: ask for the reason of each `P10` entry that gives up something master has, checked against the current design.

## Round 4 — third review by igor-tkachev, on 1ef87b387b928f899e3881c3e22547aba1efb595

## Attribution

- **MAJ002** (an AND pair as the condition of a conditional inside a filter renders longer SQL than on master) — GAP-01 — known: `P10` listed it, with the reason that the parent of a condition doesn't tell a filter from a value. The slot tells it: a `CASE` branch acts only when its condition is TRUE — — — preventable: yes
- **MIN002** (`(pair ? x : null) == null` loses the rows with a NULL operand) — GAP-05 — on master too, #6930; but the AND form was right on master and became wrong here, and no `TO-n` compared a conditional over a pair with NULL — — — preventable: yes
- **SUG002** (a pair as a sort key orders differently) — GAP-05 — SUG001 of round 2 again: a value of the pair that changed and stood neither in a test nor in the PR description — — — preventable: yes
- **NIT001** (`NOT (a = b)` where master writes `a <> b`) — GAP-01 — the comparison with master looked for a pair that stays, not for the form of what is left — — — preventable: yes
- **critic-9-1** (`Like.Invert` drops the function name) — GAP-03 — `P7` listed no predicate whose `Invert` isn't exact, although the fix calls it on lowered operands — — — preventable: yes

## Aggregate

Three of five are the class of rounds 2 and 3: SQL or a value that differs from master, accepted or not looked for.

## Continuity

- MAJ001 of rounds 2 and 3 is MAJ002 here: the third slot found one at a time. The class search of A-7 covered fields of type `SqlSearchCondition` only; the condition of a conditional is an `ISqlPredicate`.
- Round 3 recommended reading the `P10` reasons again. A-7 did that for the two entries it changed, not for this one.

## Recommended durable fixes

- GAP-01 × 2 → `plan-critic.md`: when a review reopens one `P10` entry, attack every other entry of the same kind in that round.
- GAP-03 × 1 → `plan-critic.md`: for a class search by type, name the base types and interfaces of that type and search those too.
