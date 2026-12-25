# Gap ledger — fix/fold-enum-case-values (#6713)

## Round 1 — reviewed HEAD 9427b85efcc60bfe0d532661d2384dfa3e4e6f7b

No work plan; the code is #6277's E-7/E-9 (`plans/issue-6272-fix-projected-enum-compare/plan.md`) split out without one. Tier L by `rules/cross-cutting-core.md` (`**/SqlQuery/**`).

- **MIN001** (test) — GAP-05 — a `P8` `TO-n` with one recorded mutation per `[Values] useCase` arm; the `useCase: true` arm never reached the multi-branch CASE path, because `VisitSqlCaseExpression` rewrites a one-WHEN CASE into a `SqlConditionExpression` first — G-01 — preventable: yes
- **SUG001** (test) — GAP-05 — a `TO-n` per operator the fold handles; `<>` was red on master and untested — — — preventable: yes
- **MAJ001** (regression) — GAP-02 — a `P4` probe of the existing multi-branch CASE fold on the inputs the reconcile lets through, with NULL WHEN conditions (`evidence-discipline.md:278`); 603 baselines added, 0 modified, so G-02 could not show it — — — preventable: yes
- **MAJ002** (regression) — GAP-02 — the same probe in its `CompareNulls` dimension: `<>` with a NULL CASE result answered FALSE under LikeClr — — — preventable: yes
- **MAJ003** (regression) — GAP-02 — the same probe under an outer NOT: a matched WHEN that can be UNKNOWN was emitted bare inside `NOT (… AND …)`; found by the critic — — — preventable: yes
- **MAJ004** (pre-existing) — GAP-03 — a `P7` row per sibling branch of the edited `SqlConditionExpression` arm; the same-value shortcut never compared the other result with the value — — — preventable: partly
- **MAJ005** (pre-existing) — GAP-03 — a `P7` row for the mirrored `IsDistinctPredicate` evaluator arm; the parent plan held it as an unmeasured `P10` and the split dropped it — — — preventable: yes
- **MIN002** (pre-existing, plus a regression of the review's own first fix) — GAP-02 — the `CompareNulls` probe on the two-result fold; the first fix was keyed on one mode with no cell in the other — — — preventable: partly

Not attributed: a suspected value-slot leftover (projection / GROUP BY) was probed on SQLite.MS and PostgreSQL.18 and refuted: a folded condition that can be UNKNOWN is wrapped in `CASE WHEN … THEN 1 ELSE 0 END` (`THEN True ELSE False` on PostgreSQL) when it is selected, so it reads false, not NULL.

Aggregate: GAP-02 × 4, GAP-03 × 2, GAP-05 × 2, GAP-10 × 0. Dominant class: once the reconcile lets an enum comparison succeed, the existing fold master never reached for these inputs was assumed correct, and it is wrong on master for NULL conditions, NULL results and the non-CLR null modes. `evidence-discipline.md:278` fires on "an optimizer SQL difference", and none existed: every baseline was new.

Recommended corrections:
1. `docs/evidence-discipline.md:278`, mirrored in `agents/code-reviewer.md` near `:219`: widen the trigger to "a change that lets an evaluation succeed where master declined, so an existing fold now fires on new inputs"; execute that fold on rows with a NULL WHEN condition and a NULL result, plain and under NOT, in each `CompareNulls` mode. All-added baselines do not clear it.
2. `docs/testing.md` plus a KB SQL-PROVIDER note: a hand-built-AST optimizer test records one mutation per `[Values]` arm; a one-WHEN `SqlCaseExpression` is rewritten to `SqlConditionExpression` before `ProcessComparisonWithCase`; a comparison-fold fix tests `=` and `<>`.
3. `docs/definition-of-done.md:13`: a split from a planned branch carries the parent plan's `P10` and open critic lines that touch the moved code (`pr-and-push.md:26` already asks).

## Round 2 — reviewed HEAD 0bcab3072e227198244cfd01716637c2e7f26b52, fixed in dd712baf2

Not reviewed yet: dd712baf2 itself.

- **MAJ006** (regression) — GAP-02 — the round-1 probe under an outer NOT, for a NULL result with `<>` under LikeSql / LikeSqlExceptParameters; `Compare` answered FALSE for UNKNOWN — — — preventable: yes
- **MAJ007** (pre-existing) — GAP-02 — a negated ordering comparison in the same probe: the inverted comparison's `UnknownAsValue` was not passed to the fold — — — preventable: yes
- **MIN003**, **SUG002** (regression in SQL text) — GAP-02 — a count of CASE expressions kept where master folded; round 1's fix declined more than it had to — — — preventable: yes
- **NIT001** (dead arm) — — — preventable: yes
- **Critic, shared condition** (int: pre-existing; enum: regression) — GAP-03 — a `P7` row for node ownership: a fold that puts one condition into two branches must copy it, because `VisitMode.Modify` reduces in place. `CopyForFold` already existed for this in the convert visitor — — — preventable: yes
- **Critic, `A OR NOT A`** (plain query: pre-existing; enum: regression) — GAP-03 — `SimilarityMerger` folds it to TRUE although it is UNKNOWN for NULL in the SQL-like modes. The user chose a separate PR, merged before #6713 — — — preventable: partly

Aggregate: GAP-02 × 4, GAP-03 × 2. Same dominant class as round 1.

Accepted: six fuzz cases of a negated ordering against an inlined NULL under LikeSqlExceptParameters return all rows (master: none), as the parameterized form does on master.

## Round 3 — reviewed HEAD 41664a0f4 (covers dd712baf2), fixed in 9833c0568

- **NULL rows lost under an outer NOT** (regression, LikeClr) — GAP-02 — the round-1 probe with the compared column as a `CASE` result, under an outer NOT: `!((p.V == 3 ? null : p.V) != p.V)` — — — preventable: yes
- **Comparison used as a value** (enum: regression; int: pre-existing) — GAP-03 — a `P7` row for `IsInsidePredicate`: `Visit` resets it for every non-predicate node, so a comparison inside a `CASE` result, an `== false` operand or an `IN` list folded UNKNOWN to FALSE; found by the critic — — — preventable: yes
- **String-mapped enum ordering** (regression) — GAP-02 — a probe of `<` / `>` whose collation order differs from the .NET order; found by the critic — — — preventable: yes
- **Enum null mark in `ConvertEnumConversion`** (pre-existing; exposed by the PR for `== false`) — GAP-03 — a `P7` row for the producers of `UnknownAsValue`; the plan of the fold looked only at its consumers — — — preventable: partly
- **`CASE` condition that can be UNKNOWN through another `CASE`** (pre-existing; one shape was a regression of this round's first fix) — GAP-02 — the critic's grid of comparisons × contexts — — — preventable: partly
- **`_foldCopyVisitor` not reset** (would fail master's new `PooledVisitorCleanupTests`) — GAP-03 — a `P7` row for `Cleanup` when a field moves to a pooled or owned visitor — — — preventable: yes
- **Untested branches** (test) — GAP-05 — a `TO-n` with a mutation for each: the constant branch of `ConvertEnumConversion` and the ordering refusal in `TryReconcileEnumOperands`, both found by the critic; the `IN` list and a kept fold inside a `CASE` condition — — — preventable: yes

Aggregate: GAP-02 × 3, GAP-03 × 3, GAP-05 × 1. GAP-02 again, as in rounds 1 and 2, now with the context of the comparison (value, NOT, `IN`) as the missing dimension.

Not re-read by a reviewer: the `CASE` clause in `CanConditionBeUnknown`, the `Cleanup` reset and the last test queries. Tests and nine mutations cover them.

Accepted: under LikeClr a multi-branch `CASE` compared with an inlined constant inside `(c ? … : false) == false` can give longer SQL than master, with the same rows.
