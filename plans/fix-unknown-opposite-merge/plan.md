# Work plan: fix-unknown-opposite-merge — keep UNKNOWN when a comparison is merged with its opposite

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-23  ·  **Branch:** fix/unknown-opposite-merge
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

With `CompareNulls.LikeSql` or `LikeSqlExceptParameters`, a comparison with NULL is UNKNOWN, so `V = 3 OR V <> 3` doesn't select a row whose `V` is NULL. The optimizer merges the pair into TRUE and drops the condition, so those rows are returned.

Measured on SQLite.MS over rows (Id, V, W): (1, NULL, NULL), (2, 3, NULL), (3, NULL, 1), (4, 3, 1), (5, 5, 5), (6, 1, 7), same result in both modes:

| Query | Wrong SQL | Rows returned | Rows expected |
|---|---|---|---|
| `Where(p => p.V == 3 \|\| p.V != 3)` | no `WHERE` | 1-6 | 2, 4, 5, 6 |
| `Where(p => p.V > 3 \|\| !(p.V > 3))` | no `WHERE` | 1-6 | 2, 4, 5, 6 |
| `Where(p => p.V == p.W \|\| p.V != p.W)` | no `WHERE` | 1-6 | 4, 5, 6 |
| `Where(p => !(p.V == 3 && p.V != 3))` | no `WHERE` | 1-6 | 2, 4, 5, 6 |
| `Delete(p => p.V == 3 \|\| p.V != 3)` | no `WHERE` | all six rows deleted | rows 1 and 3 stay |
| `LeftJoin(b => b.Id == a.Id + 3)`, `where b.Id == 5 \|\| b.Id != 5` | no `WHERE` | 6 | 3 |

Pairs built by `string.Compare` / `CompareTo`, by a nullable enum under NOT, and by a group `(V = 3 AND W = 1) OR NOT (V = 3 AND W = 1)` fold the same way. The fold is also wrong in join conditions, `EXISTS`, `HAVING`, `Count(predicate)` and a selected condition.

Cause: `SimilarityMerger.TryMerge` turns `P` and `NOT P` into TRUE for OR and FALSE for AND, which holds only when `P` can't be UNKNOWN. TRUE in place of UNKNOWN always adds rows. FALSE in place of UNKNOWN is wrong only where an enclosing NOT turns it into TRUE.

## P2 Success criteria

- SC-1 In the two SQL modes, an OR of a nullable comparison and its opposite returns no row with a NULL operand. → TO-1, TO-2, TO-4, TO-8
- SC-2 In the two SQL modes, a negated AND of a nullable comparison and its opposite returns no row with a NULL operand, also when the same selected condition is read a second time without the NOT. → TO-1, TO-18, TO-20
- SC-6 The same holds when the condition is selected first and negated by an outer filter. → TO-7
- SC-7 (A-2) SC-1 and SC-2 also hold when the NULL sits in a `BETWEEN` bound or an `IN` list value that is a row, and when an operand is a condition used as a value: a conditional with comparison branches, also a selected one, and a cast. A selected plain comparison is a known value (U-14), so its pair returns every row. → TO-12, TO-13, TO-15, TO-16
- SC-8 (A-5, A-7, A-9) An AND of a comparison and its opposite that only filters rows still renders as FALSE, as on master, also below an even number of NOTs in the conditions of a `MERGE`, an upsert and a conditional insert, in the condition of a conditional and in the `FILTER` of an aggregate; an OR of them below an odd number renders as TRUE. A selected pair has the value its two comparisons have. → TO-17, TO-19, TO-21, TO-22, TO-23
- SC-3 With a NULL parameter, `LikeSqlExceptParameters` still returns every row (`IS NULL OR IS NOT NULL`), and `LikeSql` returns none. → TO-3
- SC-4 `LikeClr` returns the same rows with the same SQL as before. → TO-5, TO-9
- SC-5 The pair is still folded where neither operand can be NULL: a NOT NULL column, a column guarded by `IS NOT NULL` in the same condition, a condition used as a value that can't be UNKNOWN, or an operand declared with `Sql.AsNotNull`. → TO-6, TO-14

## P3 Constraints & anti-goals (M/L)

- Generated SQL doesn't change in `LikeClr`.
- `SimilarityMerger` and `ISimilarityMerger` are public and in `PublicAPI.Shipped.txt`: no signature change.
- User-visible change: in the SQL modes the queries of P1 get their condition back, also in `DELETE` and `UPDATE`.
- Not here: merging a comparison with itself when the two differ in `UnknownAsValue` (#6631, PR #6650), and `LikeSql` with a NULL parameter under a plain NOT (#6256).

## P4 Unknowns (M/L)

- U-1 Is the second `TryMerge` overload (one predicate against a nested list) reachable? No: `OptimizeSimilarForSearch` is called only from `OptimizeSimilarForSinglePredicate`, whose one call is commented out ("it is buggy", `SqlExpressionOptimizerVisitor.cs:867-878`). — resolved-by scout
- U-2 Does the guard see an `IS NOT NULL` in the same condition, so that `V != null && (V == 3 || V != 3)` still becomes `V IS NOT NULL`? Yes, the SQL is unchanged. — resolved-by probe
- U-3 Does the first optimize pass, which may run with an empty nullability context, still fold a NOT NULL column? Yes, `Id = 3 OR Id <> 3` still renders no `WHERE`. — resolved-by probe
- U-4 `LikeSqlExceptParameters` with a NULL parameter: keeping the pair must end in `IS NULL OR IS NOT NULL`. It does: every row in `LikeSqlExceptParameters`, none in `LikeSql`. — resolved-by probe
- U-5 The operand check is true for any nullable comparison, also in `LikeClr`, where the pair is always TRUE. The guard returns early for `LikeClr`, so these pairs keep folding. — resolved-by scout
- U-6 Can rejecting a merge loop? No: a rejected pair leaves the condition unchanged and sets no optimized flag. — resolved-by scout
- U-8 Can a plain AND keep folding to FALSE, since UNKNOWN and FALSE select the same rows in a filter? No. `Select(p => new { p.Id, B = p.V == 3 && p.V != 3 }).Where(x => !x.B)` folds `B` in the inner query, and the NOT comes later, so NULL rows are returned. A first prototype with that exception kept three such shapes wrong; the control `B = p.V == 3 && p.W == 1` excludes NULL rows. D-2 (A-5) folds it only in the condition of a filter, in a copy. — resolved-by probe
- U-9 `Select(p => !(p.V == 3 && p.V != 3))` materialized on the client gives true for a NULL row. The control without an opposite pair gives the same, because a selected condition is read as two-valued. — resolved-by probe
- U-10 Does the second prototype return the expected rows for the shapes of `q1`-`q4`, with the `LikeClr` SQL identical to master and `V == null || V == 3 || V != 3` still without a `WHERE`? Yes, on SQLite.MS: every filter shape is right in both SQL modes, the `LikeClr` output of all four probes is identical to master, and that query has no `WHERE`. — resolved-by probe
- U-11 Do a condition compared with a condition (`(V <> 3) = (Id = 1)`) and a row comparison lose their filter too? Yes, on master and on the second prototype; both render directly on SQLite. D-1 covers them. Does the third prototype return the right rows for `q1`-`q5`, with the `LikeClr` SQL unchanged? Yes, on SQLite.MS: every filter shape is right in both SQL modes, and the `LikeClr` output of all five probes is identical to master. — resolved-by probe
- U-12 Do the shapes of A-2 reach the optimizer with the condition kept as a value, and are they wrong before it? Yes, on SQLite.MS and PostgreSQL 18 at `38d16e1fb`: a conditional renders `CASE WHEN Id = 1 THEN V = 3 ELSE … END`, `Convert.ToInt32(V == 3)` a cast over the comparison, and a pair over each of them, or over a selected conditional, returned all six rows. A pair over `V == 3 ? Id == 2 : Id == 1` folds, and both halves together return all six rows. — resolved-by probe
- U-13 Does the delegate make a chain of selected conditions exponential? — resolved-by probe, result in G-01
- U-14 Can a selected `V == 3` be UNKNOWN for the outer filter? No. It is selected as `CASE WHEN V = 3 THEN 1 ELSE 0 END` on SQLite, also below a `Distinct`, in a CTE and in a `Concat`, and as `True` / `False` on PostgreSQL, so `G || !G` is true for a NULL `V`, and `G || (!G && Id > 0)`, which isn't folded, returns the same six rows. A selected conditional over comparisons stays NULL on both, and on SQLite the two forms differed before D-3 and agree with it. — resolved-by probe
- U-7 Do the modes reach providers other than SQLite the same way? ClickHouse and YDB run most of the test suite in `LikeSql` (`TestExtensions.cs:13`), so their baselines can change. — resolved-by scout

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — the guard lives in `OptimizeSimilarFlat` and looks at the operands

- **chosen:** after a merge that produced the opposite constant, `OptimizeSimilarFlat` keeps the pair when the mode isn't `LikeClr` and either predicate can be UNKNOWN for a NULL operand. This applies to OR and AND alike, wherever the condition stands; D-2 folds an AND pair of a filter afterwards. The check reads operand nullability itself, goes into `NOT`, nested conditions and operands that are conditions, counts a row as nullable when any of its values is, and treats `x` as not NULL beside `x IS NULL` in an OR or `x IS NOT NULL` in an AND.
- **rejected:** `ISqlPredicate.CanBeUnknown(…, false)` — it answers false for a comparison that carries `UnknownAsValue`, and `Reduce` applies that marker in `LikeClr` only. Measured: `string.Compare`, `CompareTo`, `E == A || !(E == A)` and a double negation stay wrong.
- **rejected:** `ISqlPredicate.CanBeUnknown(…, true)` for comparisons — for `<>` it asks for two nullable operands.
- **rejected:** the check inside `TryMerge` — it has no access to the null mode, and its signature is public. Without the mode it would stop `LikeClr` from folding `Like` and `IN` pairs (U-5).
- **rejected:** folding the pair to `V IS NOT NULL` — only right for a single nullable operand, and a new rewrite in a bug fix.
- **why this:** the visitor holds the mode and the nullability context, and it is the only caller of the live overload.
- **failure mode of the choice:** a new caller of `SimilarityMerger` gets the old fold. There is none today (U-1).
### D-2 — an AND of a nullable opposite pair folds only directly in a filter (A-5)

- **chosen:** in the SQL modes `V = 3 AND V <> 3` over a nullable `V` folds to FALSE in the condition of a `WHERE`, a `HAVING` or a join, and in AND/OR conditions nested in it. `IsUnknownLost` records the two predicates of a pair it keeps; after the condition of a clause has been visited, `FoldOppositesInFilter` returns a copy with FALSE for each AND that holds such a pair, and only that clause gets the copy. A-7: it goes into a NOT with the sides swapped, so below an odd number of NOTs an OR pair becomes TRUE and an AND pair stays. It also drops the constants it creates: FALSE leaves an OR and decides an AND, TRUE the other way round, because the condition of a `MERGE`, an upsert or a conditional insert is optimized only once, when the SQL is rendered. It doesn't go into a comparison or a value, so the pair stays as written there. A-7: the clauses are `WHERE`, `HAVING`, a join, the `ON` and the branch conditions of a `MERGE`, the update condition of an upsert and a conditional insert. A-9: also the condition of a conditional (`SqlConditionExpression`, a `CASE` branch) and the `FILTER` of an aggregate or window function. The parent folds that one slot after it was visited, so its results, arguments and `PARTITION BY`, which can be conditions used as a value, are left alone. The fold is exact there wherever the conditional stands: `WHEN` takes its branch only for TRUE, so no reader can tell FALSE from UNKNOWN. A NOT over a single comparison that the fold leaves is inverted, and a group with one member is replaced by it, for the clauses without a next pass. Only a comparison: the operand can be lowered already, and `OVERLAPS` has no inverse (critic round 9).
- **rejected:** folding it to FALSE outside another predicate — wrong once the condition moves under a NOT (U-8).
- **rejected (A-5):** never folding it, as the first four rounds had it. The rows are right, but the SQL is worse than on master: a table is read for a query that can't return a row, and a subquery keeps a column that only the pair read.
- **rejected (A-5):** a flag set by `Visit` that lets `OptimizeSimilarFlat` fold the pair where it stands, the patch of the review and the first version here. `OptimizeSimilarFlat` changes the condition in place or registers a replacement for it, and one instance can stand in two places: a join condition that reads a selected `Never` directly and below a NOT returned the rows with a NULL (critic round 5, reproduced on SQLite; TO-20).
- **rejected (A-5), done in A-7:** also folding an OR pair below a NOT in a filter, where TRUE and UNKNOWN drop the same rows. The objection was to a flag; `FoldOppositesInFilter` runs after the visit, on the finished condition, where the number of NOTs is final. `VisitNotPredicate` visits the inverted condition while it is still inside the NOT, so a flag for "below a NOT" would fold the OR pair that an inverted AND pair becomes, which is the original bug.
- **rejected (A-5):** searching the filter for pairs a second time, as the second version did. It repeated the merge search for every filter: 13 % more memory for a filter of 5 comparisons, 60 % for one of 100.
- **rejected (A-5):** recording the AND condition instead of its two predicates. A condition that is merged into the AND above it is gone, and 3 of 6250 random statements kept the pair or folded it one pass later; with the predicates it is 1 (P10).
- **rejected (A-7):** leaving the constants to the next pass, as in A-5 and the first version of A-7. An upsert's condition has no next pass and kept `Id = 7 OR 1 = 0` and `NOT (1 = 1)` (critic round 8).
- **rejected (A-5):** visiting the folded condition again. The next pass cleans it up: the SQL of 6250 random statements and of 11 shapes with parameters is the same without it.
- **why this:** AND and OR are monotone, and a filter keeps a row only for TRUE, so FALSE and UNKNOWN select the same rows there. A clause belongs to one query, a condition doesn't, so the fold is stored in the clause.
- **failure mode of the choice:** a new rewrite that takes a condition out of a filter and negates it would return the rows with a NULL. Every move found is from filter to filter (critic round 5). A-7: no code negates or moves the condition of a `MERGE`, an upsert or a conditional insert; the SQL builders render it, and `DmlServiceBase` adds an upsert's to the filter of an `UPDATE` (searched `.On`, `.Where`, `.WhereDelete`, `.UpdateWhere` and `.When` over `Source/LinqToDB`).
### D-3 — a condition used as a value reports its nullability only to this check

- **chosen:** `SqlSearchCondition.CanBeNullable` is always false, and columns, casts, conditionals, set operators and functions pass that on. `IsUnknownLost` now asks through a `NullabilityContext` that carries the check as a delegate; under it `SqlSearchCondition.CanBeNullable` answers whether the condition can be UNKNOWN. The delegate context keeps the conditions it found can't be UNKNOWN, so that a chain of selected conditions that read each other twice isn't walked again on every read.
- **a selected comparison (A-4):** `WrapBooleanExpression` selects `V == 3` as `CASE WHEN V = 3 THEN TRUE ELSE FALSE END`, which is never NULL (U-14). The check doesn't know that and keeps the pair until the SQL is rendered, with the same rows and longer SQL than on master.
- **rejected (A-4):** a rule in `NullabilityContext` that recognizes such a selected condition, as `83279bcda` had it. `WrapBooleanExpression` decides it from provider flags the context can't see, so the rule was a second copy of that decision, and a wrong answer folds the pair and returns rows with a NULL. It only made the SQL shorter.
- **rejected:** `SqlSearchCondition.CanBeNullable` answering that for every caller — about 40 callers decide on null checks, `COALESCE` and column types with it, in all modes.
- **rejected:** a walker in `IsUnknownLost` over columns, set operators, CTE fields, casts and conditionals — it repeats `NullabilityContext.CanBeNull` with its cycle guard, and misses every node type it doesn't name.
- **rejected:** overruling a `SqlNullabilityExpression` marked not nullable when only the conditions in it are nullable — nothing creates such a wrapper over a condition (searched `new SqlNullabilityExpression(`, `ApplyNullability(` and `.NotNull(` over `Source/`), and it could overrule a `Sql.AsNotNull` of the user.
- **rejected:** keeping the pair whenever an operand contains a condition — longer SQL for conditions that can't be UNKNOWN.
- **why this:** the existing nullability code does the walk, and nobody else sees a difference.
- **failure mode of the choice:** an expression declared not nullable, like `Sql.Expr<bool>` over a condition, still hides it (P10).

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/SqlProvider/SqlExpressionOptimizerVisitor.cs:OptimizeSimilarFlat` — reject the merge per D-1, through one private helper `IsUnknownLost`. A-5: `IsUnknownLost` records the pairs it keeps in an AND, and `Visit` passes the condition of a filter to `FoldOppositesInFilter` (D-2).
- E-5 (A-9) `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — the override of `VisitSqlExtendedFunction` in `SqlExpressionOptimizerVisitor`.
- E-6 (A-9) `Source/LinqToDB/Internal/SqlQuery/SqlPredicate.cs:Like.Invert` — keep `FunctionName`: a conditional is visited again after the fold, and `NOT (x ILIKE …)` became a case-sensitive `NOT LIKE`.
- E-3 `Source/LinqToDB/Internal/SqlQuery/NullabilityContext.cs` — the delegate of D-3, internal members only.
- E-4 `Source/LinqToDB/Internal/SqlQuery/SqlSearchCondition.cs:CanBeNullable` — ask the context (D-3).
- E-2 `Tests/Linq/Linq/CompareWithNullTests.cs` — the tests of P8.

## P7 Impact map (M/L)

- `SqlExpressionOptimizerVisitor.cs:927-928` — only live caller of `TryMerge` (searched `TryMerge(` and `SimilarityMerger` over `Source/` and `Tests/`) — covered by E-1
- `SqlExpressionOptimizerVisitor.cs:1040,1073` `OptimizeSimilarForSearch` — public, no live caller (U-1) — deferred: dead in this repo; its fold has the same flaw and has to be fixed before the commented-out call is enabled
- Every other caller of `CanBeNullable` / `CanBeNull` (searched `CanBeNullable(` over `Source/`) — no delegate, so `SqlSearchCondition` still answers false — covered by E-3, E-4
- `NullabilityContext` copies made by `WithQuery`, `WithJoinSource`, `WithTransformationInfo` and the override constructor — they carry the delegate, and so does the parent of an override context — covered by E-3
- PR #6754 — edits the CTE arm of `NullabilityContext.CanBeNull` and calls `WithQuery` there, which carries the delegate — out-of-scope
- `SqlExpressionConvertVisitor` — derives from the optimizer visitor and runs the same method at render time, so it gets the guard — covered by E-1
- Provider `*SqlExpressionConvertVisitor` classes — inherit it; none overrides `OptimizeSimilarFlat`, which is private — covered by E-1
- `SimilarityMerger.cs:27-60` `IS NULL` with `IS NOT NULL` — `IsNull.CanBeUnknown` is always false, so it keeps folding — out-of-scope
- `SimilarityMerger.cs:62-126` same operator on both sides — no opposite constant, not touched by the guard; PR #6650 changes these lines and doesn't conflict with E-1 — out-of-scope
- Clauses that pass through the visitor: `WHERE`, join `ON`, `HAVING`, `EXISTS`, a filtered `COUNT`, a selected condition, `CASE`, `DELETE` and `UPDATE` — all wrong today, measured except `UPDATE` — covered by E-1
- Readers of a filter that is FALSE again (A-5): `SelectQueryOptimizerVisitor.cs` `IsFalse` checks, `GetMatchedRowMarker`, `VisitExistsPredicate`, `VisitInSubQueryPredicate` — they see what they see on master for this pair — covered by E-1
- Remote context — a remote host optimizes with its own options; no wire change — out-of-scope
- (A-9) Callers of `Like.Invert` (searched `.Invert(` over `Source/`): `VisitNotPredicate`, the convert visitor's NOT over a reduced predicate, the fold, and `SimilarityMerger`, which now sees `ILIKE` and `NOT ILIKE` as opposites and no longer `ILIKE` and `NOT LIKE` — covered by E-6
- (A-9) Slots of `SqlExtendedFunction`: `FILTER` folds; arguments, `ORDER BY` and `PARTITION BY` tell UNKNOWN from FALSE and keep the pair — covered by E-1
- (A-9) Rewrites of a `CASE` or a conditional compared with a value or NULL — they get the condition after the fold; a branch is taken for the same rows — covered by E-1
- PR #6713 (`fix/fold-enum-case-values`) — edits the same file, `VisitExprExprPredicate` area; two of its fuzz cases stay wrong until this fix is merged — out-of-scope
- ClickHouse and YDB baselines — these providers run in `LikeSql` (U-7) — covered by E-1

## P8 Test obligations (M/L)

Each test uses a local table with a nullable and a NOT NULL `int` column, and compares the returned ids with literal expected ids from P1.

- TO-1 Conditions `V == 3 || V != 3`, `V > 3 || !(V > 3)`, `V == W || V != W`, `!(V == 3 && V != 3)`, the group `(V == 3 && W == 1) || !(V == 3 && W == 1)`, and the group `(V != 3 && Id > 0) || !(V != 3 && Id > 0)` return no row for which they are UNKNOWN, for `LikeSql` and `LikeSqlExceptParameters`. One assertion per condition. Mutation for the last group: send nested conditions to `CanBeUnknown(…, true)`. — providers: all (`[DataSources]`) — proof: red→green
- TO-2 `Id == 5 || Id != 5` over the nullable side of a `LEFT JOIN` on a plain key returns only matched rows, in both SQL modes. — providers: all (`[DataSources]`) — proof: red→green
- TO-3 `V == p || V != p` with the query cache on, in both orders `3, null, 3` and `null, 3, null`: `p = 3` returns no NULL row in either mode; `p = null` returns none in `LikeSql` and every row in `LikeSqlExceptParameters`. The last arm passes on master too. — providers: all (`[DataSources]`) — proof: red→green
- TO-4 `Delete(V == 3 || V != 3)` leaves the rows with a NULL `V`, read back from the table. — providers: all (`[DataSources]`) — proof: red→green
- TO-5 In `LikeClr` the TO-1 conditions return every row. — providers: all (`[DataSources]`), the mode is set explicitly — proof: characterization
- TO-6 SQL shape, both SQL modes: no `WHERE` for `Id == 3 || Id != 3` and for `V == null || V == 3 || V != 3`; no `WHERE` for `!((V == null || V > 3) && !(V == null || V > 3))`, the witness for null checks in a nested condition (A-5 negates it, because without the NOT D-2 folds it anyway); one `IS NOT NULL` and no `OR` for `V != null && (V == 3 || V != 3)`. Mutations: always keep the pair; drop the null checks of the condition. — providers: SQLite — proof: control
- TO-7 `Select(new { Id, B = V == 3 && V != 3 }).Where(x => !x.B)` returns no row with a NULL `V`, in both SQL modes. — providers: all (`[DataSources]`) — proof: red→green
- TO-8 `string.Compare(S, "a") > 0 || string.Compare(S, "a") <= 0` and, for a nullable mapped enum, `E == A || !(E == A)` return no row with a NULL operand, in both SQL modes. Mutation: `CanBeUnknown(…, false)` instead of the operand check. — providers: all (`[DataSources]`) — proof: red→green
- TO-10 `(V != 3) == (Id == 1) || (V != 3) != (Id == 1)` returns no row with a NULL `V`, in both SQL modes. — providers: SQLite, where the comparison renders without a `CASE` — proof: red→green
- TO-11 `Sql.Row(V, Id) == Sql.Row(3, 1) || Sql.Row(V, Id) != Sql.Row(3, 1)` doesn't return the row `(NULL, 1)`, in both SQL modes. — providers: SQLite and PostgreSQL, which compare rows natively — proof: red→green
- TO-12 The TO-10 test also covers a pair over `Id == 1 ? V == 3 : V == 5`, over a conditional with one nullable branch, and over `Convert.ToInt32(V == 3) == 1`, the last also beside `W == null ||` and `W != null &&`. Mutations: ask without the delegate; drop it from the override constructor; drop it from the parent of an override context. — providers: SQLite and PostgreSQL, which render a condition as a value without a `CASE` — proof: red→green
- TO-13 The TO-11 test also covers a pair over a row in either `BETWEEN` bound, over a row value of an `IN` list inside a group, and over a nullable row on the left of both. Mutations: send `BETWEEN`, or `IN`, to `CanBeUnknown(…, true)`; skip the left operand of either. — providers: SQLite and PostgreSQL — proof: red→green
- TO-14 SQL shape, both SQL modes: no `WHERE` for a pair over a selected `Id == 3`, over `V == 3 ? Id == 2 : Id == 1`, and over `Sql.AsNotNull(V) == 3`; the second also returns every row. Mutations: ignore the declared not null; every selected condition can be UNKNOWN. — providers: SQLite — proof: control
- TO-15 For eight selected conditions (`V == 3`, `V != 3`, a selected `V == 3` negated by the next `Select`, `V > 3`, `V != W`, a group, a conditional, and a conditional compared with a condition), the filter `G || !G` returns the same rows as `G || (!G && Id > 0)`, which isn't an opposite pair, in both SQL modes. Expected rows are not literal, because a provider can select UNKNOWN as NULL or as false (U-14). The arms over `V == 3`, `V > 3`, `V != W` and the group select a known value, so they return every row whether the pair is folded or not and can't fail on the check. Mutation: ask without the delegate. — providers: all (`[DataSources]`) — proof: red→green
- TO-16 The TO-15 pair over the selected conditional, with literal rows, when its column stays in a subquery: below a `Distinct`, in a CTE, and in the second branch of a `Concat` whose first branch selects a condition over `Id`. Mutations: ask without the delegate; drop it from the `WithQuery` copy. — providers: SQLite and PostgreSQL; other providers can select a known value for UNKNOWN — proof: red→green. A-4 adds a pair over a selected `V == 3`, which returns every row; that arm is a characterization, green on master too.
- TO-9 SQL shape in `LikeClr`: `V == 3 || V != 3` and the group condition of TO-1 render no `WHERE`. Mutation: drop the `LikeClr` early return. (`StartsWith` is no use here: that pair keeps its `WHERE` on SQLite on master too.) — providers: SQLite — proof: control
- TO-17 (A-5) SQL shape and rows, every mode: a plain pair, one with a parameter, one beside another comparison, one below an OR, a pair inside `Any` and `!Any` leave no `<>`, and neither does a pair that is complete only in a left join's `ON` or that `Having` puts into `HAVING`; the pair below an OR leaves no `1 = 0`; a pair over a selected condition below `AsSubQuery()` leaves `1 = 0` and no selected column. A-7 adds `!(V == 3 || V != 3)` and an AND pair below two NOTs. Mutations: don't fold; drop the `WHERE`, the `HAVING`, the join, the nested conditions, or the step into a NOT. — providers: SQLite — proof: red→green
- TO-18 (A-5) A negated AND pair beside another comparison in a `WHERE`, in a left join's `ON` and in `HAVING` returns no row for which it is UNKNOWN, in both SQL modes. A-7 adds an OR pair below two NOTs. Mutations: fold everything below a filter; don't swap the sides at a NOT; stay negated after a second NOT. — providers: all (`[DataSources]`) — proof: characterization, red with the mutation
- TO-19 (A-5) A selected `V == 3 || V != 3` is false for a NULL `V` in the SQL modes and true in `LikeClr`; a selected `V == 3 && V != 3` is false in every mode. — providers: all (`[DataSources]`) — proof: red→green against master
- TO-20 (A-5) A join condition that reads a selected `V == 3 && V != 3` once below an OR and once below a NOT, in both orders and in a left join, returns no row with a NULL `V`, in both SQL modes. A-7 adds a selected `V == 3 || V != 3`, read once as it is and once below a NOT, in both orders. Mutation: fold in place. — providers: SQLite and PostgreSQL — proof: red→green against master, red with the first version of A-5 too
- TO-21 (A-7) SQL shape and rows, both SQL modes: no `<>` for an AND pair in the `ON` or a `WHEN MATCHED AND` of a `MERGE`, in the update condition of a native upsert, and in the `WHEN` of a conditional insert, and the action isn't run; a `MERGE` with the negated pair updates only the rows for which it is known. The upsert also has `!(V == 3 || V != 3)`, an AND pair below an OR and an OR pair below a NOT beside another comparison, and leaves a constant only where it is the whole condition. `LikeClr` isn't covered: the pair stays in these conditions there, on master too, and the check returns before it is reached. Mutations: drop each clause from the list; keep a constant; let a constant not decide. — providers: DuckDB and PostgreSQL 15+ (`MERGE`), SQLite and PostgreSQL 9.5+ (upsert), Oracle (conditional insert) — proof: red→green against `807efb4df`
- TO-22 (A-9) In a filter, `(V == 3 || V != 3) ? Id > 1 : Id == 1` and the same with `!(V == 3 && V != 3)` take the second branch for a NULL `V`; an AND pair as the condition takes it for every row, and `(V == 3 && V != 3 ? 1 : null) == null` returns every row. Mutation: fold on both sides. — providers: all (`[DataSources]`) — proof: red→green against master for the first two, the last one red at `1ef87b387`
- TO-23 (A-9) A window `Count` with the `FILTER` `Id == 2 || (V == 3 && V != 3)` renders no `<>`, and one with an OR pair doesn't count the rows with a NULL `V`. Mutation: don't fold the `FILTER`. — providers: DuckDB and PostgreSQL 9.5+ — proof: red→green against `1ef87b387`
- TO-17, TO-20 and TO-21 get arms (A-9): an AND pair and a negated OR pair as the condition of a conditional, a pair in its condition and in its second branch, a `CASE` with several branches; a join condition that reads a selected pair once as the condition of a conditional and once below a NOT; an upsert condition that is left with a NOT over one comparison. Mutations: don't fold a conditional; don't fold a `CASE` branch; don't invert. — providers: those of the three tests — proof: red→green against `1ef87b387` for TO-17 and TO-21, control for TO-20
- TO-24 (A-9) A pair beside a case-insensitive `StartsWith` below a NOT, in a `WHERE` and in a conditional with a pair that is complete only with a parameter, and in the `WHEN MATCHED AND` of a `MERGE`, selects row 5 only. Mutation: `Like.Invert` drops the function. — providers: DuckDB and PostgreSQL 15+, which write `ILIKE` and have a `MERGE` — proof: red→green against `1ef87b387`, and red with the mutation

Not exercised by a test, measured by the probe only: an OR pair in `HAVING` or `EXISTS`, `Count(predicate)`, a string column. They reach the same method.

## P9 Verification gates

- G-01: pass for the local part (2026-12-23, the diff of `38d16e1fb` on `3e689662a`, `Testing`/net11.0); the ClickHouse and YDB baselines diff from `test-all` is recorded under G-02.
  - Providers, remote cases included, 0 failed: SQLite.MS, DuckDB, SqlCe, Access.Ace.OleDb, Access.LibRed.Mdb, ClickHouse.Octonica, YDB, PostgreSQL.18, SqlServer.2022, MySql.5.7, Oracle.19.Managed, Firebird.5, DB2, Informix.DB2, Sybase.Managed.
  - Tests: TO-1 and TO-8 `OppositeComparisonsKeepUnknown`, TO-2 `OppositeComparisonsOverOuterJoin`, TO-3 `OppositeComparisonsWithParameter`, TO-4 `OppositeComparisonsInDelete`, TO-5 `OppositeComparisonsAreTrueLikeClr`, TO-6 `OppositeComparisonsFoldWithoutNull`, TO-7 `OppositeComparisonsNegatedAfterSelect`, TO-9 `OppositeComparisonsFoldLikeClr`, TO-10 and TO-11 `OppositeComparisonsOfConditionsAndRows`.
  - Red without the fix, on SQLite.MS (36 cases, `worktree-probe-arms.ps1`): 28 red, every case of TO-1, TO-2, TO-3, TO-4, TO-7, TO-8, TO-10 and TO-11. TO-5, TO-6 and TO-9 are green there, as declared.
  - Mutations, one per clause of the check, each red: always keep the pair, drop the null checks of the condition, drop those of a nested condition (TO-6); drop the `LikeClr` early return (TO-5, TO-9); `CanBeUnknown(…, false)` for a comparison, and nested conditions sent to `CanBeUnknown(…, true)` (TO-1, TO-8, TO-10, TO-11 tests); a condition as operand sent to `CanBeUnknown(…, true)` (TO-10); a row judged as a whole (TO-11); keep folding a plain AND (TO-7).
  - `test-diff-sweep.ps1` on `38d16e1fb`: narrowedSets 3, each with its reason; every other count 0.
- G-01: pass for A-2 (2026-12-25, `83279bcda`, `Testing`/net11.0).
  - Providers, remote cases included, 0 failed, all `OppositeComparisons*` tests: SQLite.MS, PostgreSQL.18, DuckDB, SqlCe, Access.Ace.OleDb, Access.LibRed.Mdb, ClickHouse.Octonica, YDB, SqlServer.2022, MySql.5.7, Oracle.19.Managed, Firebird.5, DB2, Informix.DB2, Sybase.Managed.
  - Tests: TO-12 and TO-13 `OppositeComparisonsOfConditionsAndRows`, TO-14 `OppositeComparisonsFoldWithoutNull`, TO-15 `OppositeComparisonsOfSelectedCondition`, TO-16 `OppositeComparisonsOfConditionInSubquery`.
  - Red at `38d16e1fb` on SQLite.MS (44 cases): 12, all of TO-12, TO-13, TO-15 and TO-16. TO-14 is green there, as declared.
  - Mutations, 22 run, each red. TO-12: ask without the delegate, drop it from the override constructor, drop it from the parent of an override context. TO-13: send `BETWEEN`, or `IN`, to `CanBeUnknown(…, true)`, skip the left operand of either, judge a row as a whole. TO-14: ignore the declared not null, no selected condition is known, always keep the pair, drop the null checks. TO-15: every selected condition is known, one with a NOT is known, one read from inside another condition is known, decide it in the context with the delegate. TO-16: ask without the delegate, drop it from the `WithQuery` copy. The nine mutations of the first round were run again and are red.
  - Wide probe, 35 selected conditions in 9 places against a filter that can't fold, SQLite in both SQL modes and PostgreSQL 18 in `LikeSql`: no wrong fold is left. On master 144 shapes fold wrongly.
  - A selected condition made only of parameters or constants, NULL included (18 conditions, 4 places, 2 filters, both SQL modes, SQLite): 288 of 288 agree.
  - `LikeClr`: the SQL of the shape probe is identical to master.
  - Cost of the delegate (U-13), Release, a chain of 14 selected conditions that read each other twice: 42.1 MB allocated for a nullable column, 39.8 for a NOT NULL one, 82.8 with a `Distinct` on each level, against 39.8, 39.8 and 82.6 at `38d16e1fb`. Without the memory of known conditions: 98.8, 102.5 and 152.3.
  - `test-diff-sweep.ps1` on `83279bcda`, and again on the merge `b7c01a3e4`: narrowedSets 4, each with its reason; nestedChains 10, all `Sql.Row(…)` calls inside a condition; every other count 0. On `5a3f9fd4a` (its files, before the commit): narrowedSets 6, each with its reason; nestedChains 10; every other count 0. On `a2af776c2` (2026-12-31): narrowedSets 11, each with its reason; nestedChains 10; every other count 0.
- G-01: pass for A-4 (2026-12-26, `Testing`/net11.0, before the commit).
  - Providers, remote cases included, all `OppositeComparisons*` tests, 0 failed: SQLite.MS, DuckDB, SqlCe, Access.Ace.OleDb, PostgreSQL.18, ClickHouse.Octonica, YDB. The first YDB run lost its connection in 3 of 32 cases (`ClientTransportCancelled`, `BadSession`); the rerun of all 32 was green.
  - Arms on SQLite.MS (44 cases): 44 green at `b7c01a3e4`, 36 red on master. 43 green with A-4; the other one, a remote case, failed in the gRPC handshake and was green in both provider runs and in every mutation that doesn't break its test.
  - Mutations: 18, each red through the test P8 names for it, `every selected condition can be UNKNOWN` included.
  - Probes on the Release build, SQLite, both SQL modes: 35 selected conditions in 9 places, no wrong rows from the pair; 144 of 144 conditions over parameters and constants; 26 of 26 over nullable enums and ints.
  - Cost of a chain of 14 selected conditions: 42.1 MB for a nullable column, 39.8 for a NOT NULL one, 82.8 with a `Distinct` on each level, as before A-4.
- G-01: pass for A-5 (2026-12-28, `Testing`/net10.0, before the commit, on the tree merged with master `8a940885a`).
  - Providers, remote cases included, 0 failed: all of `CompareWithNullTests` on SQLite.MS, DuckDB and PostgreSQL.18; the `OppositeComparisons*` tests on ClickHouse.Octonica, YDB, SqlServer.2022, Firebird.5, MySql.5.7, Sybase.Managed and Oracle.19.Managed. The servers ran it with a second visit of the folded condition, which was removed afterwards (D-2); SQLite.MS and DuckDB ran the final code. SQL CE, Access, DB2 and Informix are left to `test-all`.
  - Tests: TO-17 `OppositeComparisonsFoldInFilter`, TO-18 `OppositeComparisonsNegatedInFilter`, TO-19 `OppositeComparisonsSelected`, TO-20 `OppositeComparisonsReadTwice`, TO-6 changed in `OppositeComparisonsFoldWithoutNull`.
  - Mutations on SQLite.MS: 27 run, 26 red, each new one through the test P8 names for it (don't fold; record or fold an OR pair too; fold in place; fold everything below a filter; drop the `WHERE`, the `HAVING`, the join, or the nested conditions). The one that stayed green left out the second visit, which was then removed.
  - Random conditions, 250 trees over two nullable columns and the key in 25 places (filters, joins, `HAVING`, `EXISTS`, `IN`, set operators, selected and negated), against an own three-valued evaluation, SQLite, both SQL modes: no wrong row. The same on `bd90086c3`; on master every place has wrong rows.
  - Cost, one filter of 5 to 101 comparisons joined with AND, Release: the same allocations as master within 0.4 %.
- G-01: pass for A-7 (2026-12-30, `Testing`/net11.0, before the commit, on `57872cb2b`).
  - Providers, remote cases included, 0 failed: all of `CompareWithNullTests` on SQLite.MS and DuckDB; the `OppositeComparisons*` tests on PostgreSQL.18, Oracle.19.Managed, SqlServer.2022, MySql.5.7 and ClickHouse.Octonica. The rest is left to `test-all`.
  - Tests: TO-21 `OppositeComparisonsFoldInMerge`, `OppositeComparisonsFoldInUpsert` and `OppositeComparisonsFoldInConditionalInsert`; new arms of TO-17 in `OppositeComparisonsFoldInFilter`, of TO-18 in `OppositeComparisonsNegatedInFilter`, of TO-20 in `OppositeComparisonsReadTwice`.
  - Red at `807efb4df` merged with master, in both SQL modes: `OppositeComparisonsFoldInFilter`, `OppositeComparisonsFoldInUpsert` and `OppositeComparisonsFoldInMerge` on SQLite.MS and DuckDB, the last two on PostgreSQL.18, `OppositeComparisonsFoldInConditionalInsert` on Oracle.19.Managed. The new arms of TO-18 and TO-20 are green there, as declared.
  - Mutations, 16 run, each red through the test P8 names for it: don't step into a NOT, don't swap the sides, stay negated after a second NOT, fold on both sides, record AND pairs only, fold in place, keep a constant, let a constant not decide, never fold; drop the `WHERE`, the `HAVING`, the join, the `ON` of a `MERGE`, its branch, the upsert, the conditional insert. The last seven ran before the fold dropped its constants; the list of clauses is the same.
  - Random conditions, the 250 trees and 25 places of A-5, SQLite, each SQL mode: no wrong row in 6250 statements; 483 are wrong on master. In six places (1693 conditions) no `=` / `<>` pair is left where it could be folded. 328 statements are longer than on master although master's rows are right for this data; the ones read are the kinds P10 lists.
- G-01: pass for A-9 (2026-12-30, `Testing`/net11.0, before the commit, on `1ef87b387`).
  - `OppositeComparisons*`, remote cases included: SQLite.MS, DuckDB and PostgreSQL.18, 188 cases; SqlServer.2022, MySql.5.7, Oracle.19.Managed, Firebird.5, ClickHouse.Octonica, YDB and Sybase.Managed, 310 cases, 0 failed. Two of the 188 failed first, `OppositeComparisonsFoldInFilter` in `LikeClr`: the new `lateBranches` arm asked for SQL without `<>`, but `LikeClr` has added its `IS NULL` before that pair is complete. The rows are right and the SQL is the same at `1ef87b387`. The arm checks the SQL in the SQL modes only now; the test passed again on SQLite.MS after that.
  - Red at `1ef87b387` in both SQL modes: `OppositeComparisonsInConditional`, `OppositeComparisonsFoldInAggregateFilter`, `OppositeComparisonsBesideCaseInsensitiveSearch`, `OppositeComparisonsFoldInFilter`, `OppositeComparisonsFoldInUpsert`. The new arms of TO-20 are green there, as declared.
  - Tests: TO-22 `OppositeComparisonsInConditional`, TO-23 `OppositeComparisonsFoldInAggregateFilter`, TO-24 `OppositeComparisonsBesideCaseInsensitiveSearch`; new arms in `OppositeComparisonsFoldInFilter` (TO-17), `OppositeComparisonsReadTwice` (TO-20) and `OppositeComparisonsFoldInUpsert` (TO-21).
  - Mutations, 6 run, each red through its test: don't fold a conditional, a `CASE` branch or the `FILTER`; don't invert; `Like.Invert` drops the function; fold on both sides.
  - Random conditions, 250 trees in 30 places, SQLite, each SQL mode: of 15000 statements none is wrong only with the fix, 1120 are wrong only on a master build of 2026-12-21. 320 are wrong on both, all of the shape of #6930. The longer statements that were read keep a pair that a NULL operand needs, or one in a branch value.
- G-02: pass for A-9 (`a2af776c2`, 2026-12-31, Azure 28200 / GitHub 52871774946, all legs green): 1774 files, all added, baselines `1ddce1fccdc`. 396 differ from the last run, all in `OppositeComparisons*`, 23 patterns, all read: 178 are new (`OppositeComparisonsInConditional` on 71 providers, ClickHouse and YDB included, `OppositeComparisonsFoldInAggregateFilter` on 12, `OppositeComparisonsBesideCaseInsensitiveSearch` on 6), and in 218 the selected AND pair became the constant false or the statements of the new arms were added. Pass for A-7 (`1ef87b387`, 2026-12-30, Azure 28165 / GitHub 52760957617, all legs green): 1596 files, all added, baselines `3413b5af4c2`. 242 differ from the last run, all in `OppositeComparisons*`, 8 patterns, all read. Pass for `38d16e1fb` (2026-12-24): baselines PR #2448 has 965 files, all added, all of the new tests, ClickHouse and YDB included; no existing baseline changed. Pass for `b7c01a3e4` (2026-12-25, Azure 27731 / GitHub 51783016535): 1141 files, all added. 218 differ from the first run, 176 new and 42 with statements added at the end; all 15 SQL shapes read. Pass for A-4 (`bd90086c3`, 2026-12-27, Azure 27843 / GitHub 52004818091): the same 1141 files, all still added; no existing test changed, ClickHouse and YDB included. 108 differ from the second run, all checked by script: `OppositeComparisonsOfSelectedCondition` on 37 providers (four folded pairs keep the subquery with the unused `CASE`, without a `WHERE`), and the statement of the new arm in `OppositeComparisonsOfConditionInSubquery` on SQLite and PostgreSQL. Providers without a boolean type (SQL Server, Oracle, SAP HANA, Sybase, SQL CE, Firebird 2.5) don't change: they compare the selected value with 1 and 0. The Access.Ace.Odbc leg died in a download before its tests; its re-run is green and changes two more files of `OppositeComparisonsOfSelectedCondition` in the same way (baselines `6e73975e608`), 110 in all. Pass for A-5 (`5a3f9fd4a`, 2026-12-29, on its merge `807efb4df`, Azure 28043 / GitHub 52360703342, all legs green, SQL CE, Access, DB2 and Informix included): 1542 files, all added, baselines `3e608062c00`. 409 differ from the last run: 401 are new, all of TO-17 to TO-20 (`OppositeComparisonsNegatedInFilter` and `OppositeComparisonsSelected` on 71 providers, ClickHouse and YDB included), and 8 are `OppositeComparisonsFoldWithoutNull` on SQLite, whose query A-5 changed; every distinct shape read.
- G-05: pass — Release on the tree of `83279bcda`: `Source/LinqToDB` netstandard2.0 and `Tests/Linq` net10.0, 0 warnings, 0 errors. One query chain in a test was wrapped after it. Again for A-4 (2026-12-26), the same two builds: 0 warnings, 0 errors. Again for A-5 (2026-12-28), on the merged tree: 0 errors, no compiler or analyzer warning. Again for A-7 (2026-12-30), on `57872cb2b`: 0 errors, no compiler or analyzer warning. Again for A-9 (2026-12-30), all frameworks of `Source/LinqToDB` and `Tests/Linq` net10.0: 0 errors, no compiler or analyzer warning.
- G-06: pass — the diff is E-1 to E-4 only; `style-sweep.ps1` with the working tree: 0 findings. The same for A-4, A-5 and A-7. A-9: E-1, E-2, E-5 and E-6 only, 0 findings, and `ci-layout-annotations.ps1` has no hit.
- G-07: pass — `git status` shows the four files of P6 and nothing else. The same for A-4, A-5 and A-7, which change two of them. A-9 changes four files, E-1, E-2, E-5 and E-6.
- G-09: pass — A-1: `code-reviewer`, no BLK or MAJ, its small fixes applied. A-2: `code-reviewer` twice over the diff committed as `83279bcda`, the second time (sonnet) only over the rule for a selected known condition, D-3. No wrong fold that isn't in P10. It suggested dropping that rule for shorter code; kept, because without it the SQL gets longer than master's for a pair over a selected `V == 3`. A-3 is a sync without a line of ours; its two files were read for this plan, not by `code-reviewer`. A-4: `code-reviewer` over the whole diff with that rule removed: no finding in the code or the tests, one in the PR description. It read the version before the answers to critic round 4 (one clause of the memo removed, one test arm added); it had called that clause unnecessary for correctness. It also asked whether merging `x IS NOT NULL AND x = y` can make a kept pair lose rows: 13 shapes over nullable enums and ints on SQLite, in both SQL modes, all right at `b7c01a3e4`, five of them wrong on master. A-5: read by the critic in rounds 5 to 7, on another model, with the code of the first three versions of the fold; the final one, which records the predicates and has no second visit, answers rounds 6 and 7 and was checked by the runs of G-01. A-7: `code-reviewer` (sonnet) over the final diff, with the part that drops constants: no bug found; two comments reworded after it. A-6 and A-8 are syncs without a line of ours. A-9: read by the critic on another model, round 9 over the first version and round 10 over what changed after it; `code-reviewer` was not run. covers: A-1..A-9

## P10 Adjudicated (M/L)

- `OptimizeSimilarForSearch` keeps the old fold: it is unreachable (U-1), and a change there can't be tested through a query.
- `PARTITION BY`, `ORDER BY`, `GROUP BY` and a comparison keep the pair: they tell UNKNOWN from FALSE. A pair used as a sort key now sorts by its three values, as a single comparison does on master (reported by the reviewer).
- `(V == 3 || V != 3 ? 1 : null) == null` still loses the rows with a NULL `V`, as on master: #6930, the rewrite of a conditional compared with NULL. With an AND pair it is right since A-9, because the pair is gone before that rewrite.
- A pair in a branch value of a conditional stays, also when the conditional is a filter: the value of a branch can be read as UNKNOWN (A-9, as the reviewer asked).
- `SqlMergeOperationClause.WhereDelete` is folded with the other conditions of its clause and has no test of its own.
- An AND pair that is found only among repeated copies of the same comparisons can stay in a filter, with the same rows: 1 of 6250 random statements, `!(A == B) && !(A > 3) && ((A == B && A == B) || A <= 3 || A <= 3)` split over two `Where` calls. The same for an OR pair below a NOT (A-7): one of the 250 trees, `!(A <= 3 || (A > 3 || A <= 3) || !(A > 3))`.
- In the SQL modes a selected `V == 3 && V != 3` renders a condition instead of a constant, with the same value, on providers that select a condition without a `CASE`.
- In the SQL modes a selected `V == 3 || V != 3` is false for a NULL `V`; it was the constant true. A selected `V == 3` and a selected `V != 3` are false for that row too (TO-19).
- `Sql.ToNullable(V == 3 && V != 3) == null` in a SQL mode now ends in the rewrite loop of #6884, which a plain `Sql.ToNullable(V == 3) == null` reaches on master. Before, it gave a wrong answer. SQLite and PostgreSQL; measured by the reviewer.
- A pair over a window function that is taken as never NULL, such as `Lag` over an `int`, still folds, also on master. Reported by the reviewer, not measured here.
- The pair also stays, with the same rows, beside a comparison that already rejects NULL (`V > 0 AND (V = 3 OR V <> 3)`) and for a NOT NULL column against a nullable parameter with a value (`Id = @p OR Id <> @p`). The check looks at null checks and declared nullability only.
- In `LikeClr` a row pair still folds to TRUE. C# compares a NULL value like any other, so TRUE is the C# answer.
- The pair renders as written (`V = 3 OR V <> 3`), not as `V IS NOT NULL` (D-1).
- A pair over an expression that the query declares not nullable still folds: `Sql.AsNotNull(V) == 3`, `Sql.Expr<bool>($"({V} = 3)")` (D-3).
- A pair over `V == null ? false : V == 3` stays with the same rows: the check doesn't use the condition of a conditional for its branches.

- A pair over a CTE column whose NULL comes from an outer join inside the CTE still folds, also for a plain nullable column: the CTE arm of `NullabilityContext.CanBeNull` doesn't register the CTE's query. PR #6754 changes that arm.
- A pair over a conditional selected in a `MERGE` source still folds: `TableLikeHelpers` fixes the source field's `CanBeNull` when the query is built and keeps no expression. Wrong rows on PostgreSQL 18, the same on master.
- Longer SQL with the same rows as on master, for a pair over a selected condition with a nullable operand, such as a selected `V == 3`: the pair is dropped only when the SQL is rendered, where the `CASE` is known not to be NULL, so the subquery with the unused `CASE` column stays. Measured on SQLite (D-3, A-4).
- Inside a branch of a set operator the context doesn't remember the conditions it found known, so a chain there is walked again on every read. Cost measured in G-01. That guard has no test that fails without it: only a recursive CTE gives an answer from the cycle guard. It can only cost time, not rows.
- In `LikeSqlExceptParameters` with a NULL parameter, a negated ordering comparison left by the fold (`!(A > p && !(pair))`) selects no row in an upsert or `MERGE` condition and every row in a `WHERE`, which has a next pass. The same at `1ef87b387`; read by the critic, not run. In a `WHERE` and in a conditional the rows and the SQL are master's, which has the same rule for a plain `!(A > p)` (run on SQLite, five shapes).

## P11 Amendments (M/L)

- A-1 (2026-12-23, implementation) — TO-1 loses the double-negated ordering condition: `Id == Id` is a compiler warning (CS1718) in a test. TO-8 covers the same marker through `string.Compare`. The TO-8 conditions sit in the TO-1 test, and TO-10 and TO-11 share one test on SQLite and PostgreSQL.

- A-2 (2026-12-24, review) — the review of PR #6749 found pairs that still folded: a row in a `BETWEEN` bound or an `IN` value, and a condition used as a value. All of them fold on master too. Adds SC-7, D-3, E-3, E-4 and TO-12 to TO-16. re-derives: D-1, SC-5.
  - class: every answer the check delegates to, searched as `CanBeUnknown(` over `SqlPredicate.cs` and `bool CanBeNullable(` over `Source/LinqToDB`. Of the 15 predicate kinds, `Like`, `SearchString`, `Exists`, `True` and `False` stay on the default arm: the first two ask the nullability of each operand and can't take a row, the others are never UNKNOWN. A `SqlSearchCondition` with `CanReturnUnknown` set answers with that value. Of the 40 `CanBeNullable` answers two were wrong for this check: `SqlSearchCondition` (always false, D-3) and `SqlRowExpression` (NULL only when all values are, `IsNullOperand`). `CASE`, `COALESCE`, casts, functions and CTE fields pass on what their operands answer; a scalar subquery is always nullable; one declared not nullable is in P10.

- A-3 (2026-12-25, sync) — `b7c01a3e4` merges five master commits. Of the files in P7 it changes two: `SqlSearchCondition.cs` resets one more field of its pooled null-check visitor (#6586), which the check doesn't use, and `BasicSqlOptimizer.cs` adds row matching with NULL arms for keyless `UPDATE` (#6642), which asks the nullability of fields without the delegate and builds no opposite pair. The branch has no `[ActiveIssue]` gate; the gates the merge adds (#6639, #6641, #6688, #6689) are other defects. The merged tree has not been tested locally, `test-all` covers it.

- A-4 (2026-12-25, review) — the goal check of the second review round returned `rescope` for D-3's rule for a selected known condition: a second copy of the decision `WrapBooleanExpression` makes, in a class that can't see the provider flags it depends on. The user chose to drop that rule and keep the rest of A-2. E-3 loses `IsSelectedAsKnown` and `_insideCondition`; E-2 loses the arm that pinned the shorter SQL (TO-14). The rows of that shape stay covered by TO-15 on every provider, and by a literal arm in TO-16. E-3 also loses the override clause of the memo: the memo belongs to one context instance, so an answer given under overrides never leaves it. No review or comment was posted on the PR. re-derives: D-3, SC-5, TO-14, TO-15.
  - class: every place where the nullability walk repeats a decision of the convert visitor, searched as `WrapBooleanExpression`, `IsSelectedAsKnown` and `_insideCondition` over `Source/`: no other one is left in the diff. The check ignores the `UnknownAsValue` marker, which the convert visitor honours, on purpose (D-1).
  - it also removes a silent clash with PR #6754, which creates a context in the CTE arm of `CanBeNull` and copies only `_visitedColumns`.
  - conventions: `testing.md` → *Test layout*; `test-diff-sweep.ps1` with the working tree: chains 0, nestedChains 10 (all `Sql.Row(…)` calls inside a condition), narrowedSets 4 (each with its reason), narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. No test code is added.
- A-5 (2026-12-28, review by igor-tkachev, changes requested) — MAJ001: in a plain filter the pair lost master's `1 = 0`, with the same rows. D-2 now folds it there, in a copy; E-1 gets `FoldOppositesInFilter`, E-2 the tests TO-17 to TO-20. SUG001: the new value of a selected pair had no test and wasn't in the PR description. MIN001: the loop is #6884, in P10. re-derives: D-1, D-2, U-8, SC-2, SC-6, SC-8, TO-6, TO-7.
  - class: every clause whose condition selects a row only for TRUE, searched as `SqlSearchCondition` fields and properties over `Source/LinqToDB/Internal/SqlQuery`: `SqlWhereClause`, `SqlHavingClause`, `SqlJoinedTable` fold; `SqlMergeOperationClause.Where` and `.WhereDelete`, `SqlMergeStatement.On`, `SqlInsertOrUpdateStatement.UpdateWhere`, `SqlConditionalInsertClause.When`, `SqlExtendedFunction.Filter` and a `CASE` don't, so the pair stays there, with the same rows.
  - conventions: `testing.md` → *Test layout*; `test-diff-sweep.ps1` with the working tree: chains 0, nestedChains 10 (all `Sql.Row(…)` calls inside a condition), narrowedSets 6 (each with its reason), narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0.
- A-6 (2026-12-28, sync) — `807efb4df` merges nine master commits (#6448, #6708, #6711, #6869, #6709, #6453, #6822, #6430, #6747). None changes a file of P7 or of this PR. The branch has no `[ActiveIssue]` gate, and the defects it fixes have none on master. The merged tree was built in Release and tested on SQLite and DuckDB, `test-all` covers the rest.
- A-7 (2026-12-30, second review by igor-tkachev, changes requested) — the pair still stayed in two kinds of filter, with the same rows and longer SQL than on master: a `MERGE` `ON` or `WHEN MATCHED AND`, and a pair below a NOT. Both were in P10. D-2 folds them now: E-1 lists the other clauses that act only on TRUE, and `FoldOppositesInFilter` steps into a NOT with the sides swapped, for which `IsUnknownLost` records OR pairs too. `SimilarityMerger` answers TRUE or FALSE only for a predicate and its exact opposite, so one record serves both. The fold drops its own constants (D-2). E-2 gets TO-21 and new arms in TO-17, TO-18 and TO-20. re-derives: D-2, SC-8, TO-17, TO-18, TO-20.
  - class: every `SqlSearchCondition` property over `Source/LinqToDB/Internal/SqlQuery` (nine): `SqlWhereClause`, `SqlHavingClause`, `SqlJoinedTable.Condition`, `SqlMergeStatement.On`, `SqlMergeOperationClause.Where` and `.WhereDelete`, `SqlInsertOrUpdateStatement.UpdateWhere` and `SqlConditionalInsertClause.When` fold; `SqlExtendedFunction.Filter` doesn't (P10). Predicates that hold a predicate: `Not` is entered; no other kind has one that isn't a value.
  - conventions: `testing.md` → *Test layout*; `test-diff-sweep.ps1` with the working tree: nestedChains 10 (all `Sql.Row(…)` calls inside a condition), narrowedSets 9 (each with its reason), chains 0, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0.
- A-8 (2026-12-30, sync) — `57872cb2b` merges #6712, #6725 and #6918. `1ef87b387` merges #6836, a bulk copy change, after the runs of G-01. No file of P7 or of this PR changes, no conflict. #6712 merges the conditions of a bool `&` chain as AND in `ExpressionBuildVisitor`, before the optimizer.
- A-9 (2026-12-30, third review by igor-tkachev, changes requested) — MAJ002: the condition of a conditional inside a filter kept an AND pair, with the same rows and longer SQL than on master. P10 had left it, because the parent of a condition doesn't tell a filter from a value; the slot does, so the parent folds it (D-2). E-1 folds the condition of a conditional and of a `CASE` branch, and the `FILTER` of a function, E-5 lists the new override, E-6 repairs `Like.Invert`, E-2 gets TO-22 to TO-24 and new arms in TO-17, TO-20 and TO-21. MIN002 is #6930; its AND form is right again. SUG002 is in P10. NIT001: the fold inverts a NOT over one comparison. re-derives: P7, D-2, SC-8, TO-17, TO-20, TO-21.
  - class: every slot that acts only on TRUE, searched as fields and properties of type `SqlSearchCondition` and `ISqlPredicate` over `Source/LinqToDB/Internal/SqlQuery`: the nine of A-7 with `SqlExtendedFunction.Filter`, `SqlConditionExpression.Condition` and `CaseItem.Condition`. All of them fold now. `Not.Predicate` is entered; no other predicate holds one.
  - mutations: the six of G-01 for A-9, on the final `Source/`. The other mutations of A-7 were not run again: their clauses and the constant handling are unchanged, and "fold on both sides" covers the parity.
  - conventions: `testing.md` → *Test layout*; `test-diff-sweep.ps1` on a snapshot of the working tree: nestedChains 10 (all `Sql.Row(…)` calls inside a condition), narrowedSets 11 (each with its reason), chains 0, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0.

## P12 Critic verdict (M/L)

**Current verdict: holds** (round 10)

Critic round 1 (fable, against the design with `CanBeUnknown(…, false)`): **weak**. The placement held. Responses:

1. The check misses comparisons that carry `UnknownAsValue` — confirmed by a probe (five shapes wrong). D-1 changed to an operand check, TO-8 and two TO-1 conditions added.
2. Longer SQL for `V == null || V == 3 || V != 3` — confirmed. D-1 now respects the null checks of the condition, TO-6 pins it. The projected `CASE` is in P10.
3. No obligation for the `LikeClr` early return — TO-9.
4. No arm for a `NOT` that can't be inverted — the group condition in TO-1; it was wrong on master.
5. ClickHouse and YDB baselines not counted — named in G-01, after `test-all`. TO-2 uses a plain join key.
6. TO-3 mixed two proofs and ran without the query cache — both orders with the cache on, and the passing arm is named.

Critic round 2 (fable, against the operand check): **weak**. It found the null-check rule exact in three-valued logic. Responses:

1. An operand that is a condition was still judged by `CanBeUnknown(…, true)` — confirmed by a probe, D-1 and TO-10.
2. A row operand counted as nullable only when all its values are — confirmed, D-1 and TO-11.
3. No witness for two clauses — the all-`<>` group in TO-1 and the nested null check in TO-6.
4. Longer SQL in two more shapes — confirmed, in P10.

Critic round 3 (fable, against A-2: E-1, E-3, E-4): **weak**. It found no wrong fold, no leak of the delegate and no loop. Responses:

1. The overrule of a wrapper marked not nullable has no producer — confirmed by a search, removed.
2. No arm for the delegate in an override context — two arms in TO-12, with a mutation each.
3. No arm for a set-operator branch, a CTE field and a surviving column — TO-16.
4. TO-15 may be green before the change — the first version was wrong: it expected a selected `V == 3` to be UNKNOWN (U-14). Its conditional arm is red at `38d16e1fb`.
5. The AST shapes behind TO-12 and TO-14 weren't measured — they were, in U-12. TO-14 now also checks the rows.
6. No arm for a nullable row on the left — TO-13.
7. Exponential cost over a chain of selected conditions — the context remembers the conditions that can't be UNKNOWN, measured in G-01.
8. D-3's failure mode was missing from P10 and named a wrong example — both fixed.
9. The gates are for the earlier head — run again for A-2.

The answers to round 3 and A-2 are committed as `83279bcda`. Added after round 3, so not seen by the critic: the rule for a selected known condition (D-3, `IsSelectedAsKnown`), the final form of TO-15, and TO-16. `code-reviewer` on another model read the rule and found no wrong fold (G-09). not re-attacked: `83279bcda`, A-3 (sync only)

Critic round 4 (fable, against A-4: E-3, E-2): **weak**. It found no wrong fold: the change only removes a "not nullable" answer. Responses:

1. G-02 said the SQL changes on providers with a native boolean only — wrong, corrected.
2. No run of ClickHouse or YDB, which run existing tests in `LikeSql` — both are in the run of the new tests, and `test-all` is the gate for the existing ones.
3. "Same rows, longer SQL" was measured on SQLite and PostgreSQL only — SqlCe and Access added, both without a boolean type.
4. SC-7's selected comparison had no arm with literal rows — added to TO-16.
5. No mutation for the selected condition that can't be UNKNOWN — added to TO-14.
6. The memo's override clause can't matter — removed. The set-operator clause has no red — P10.
7. G-09 doesn't cover A-4 — `code-reviewer` ran on it.
8. The `class:` line left out `UnknownAsValue` — added.

Critic round 5 (fable, against A-5 with the flag in `Visit`): **refuted**. It found no path that keeps the flag set below a NOT, a comparison or a value, and no move out of a filter. Responses:

1. One condition instance can stand in two places, so a fold decided by position also changes the read below a NOT — confirmed for a join condition (rows 1 and 3 came back in both orders, on the PR head they don't). D-2 changed to a copy, TO-20 added. Its own query, with the reads in a `WHERE`, keeps the subquery and wasn't affected.
2. TO-17's arm `!(V == 3 || V != 3)` can't pass — confirmed by the first run, arm removed, the rejected variant is in D-2 and the SQL in P10.
3. No gate for A-5 — G-01 for A-5.
4. D-1, U-8, SC-2 and P10 were stale, and no criterion said what A-5 promises — corrected, SC-8 added.

Critic round 6 (fable, against the second version of A-5, which copies the filter): **refuted** on one item, by reading. It found the copy, the choice of clauses, the fold itself and the expected rows sound. Responses:

1. A lead beside this check, with the same rows on master — it doesn't need an opposite pair, so it isn't part of this change; filed as #6898.
2. No gate entries for A-5 — G-01, G-05, G-06, G-07 and G-09 added.
3. Clauses without a test that fails without them — the second visit of a folded condition changes no statement, so it was removed. The breakage run also found three weak arms: `HAVING` was folded before it became one, the nested null check of TO-6 was hidden by the new fold, and TO-20 passed with a fold in place. All three queries changed. "Not into a comparison or a value" has no clause of its own in the code: only nested conditions are entered.
4. No P7 row for the readers of a FALSE filter — added.
5. No cost measured — measured: 13 % to 60 % more memory for a long AND. The second search is gone, D-2.

Critic round 7 (fable, against the third version, which recorded the AND conditions): **weak**. It found that a recorded fact can't go stale, doesn't depend on a parameter value and doesn't outlive one run. Responses:

1. The lead of round 6 again — the same answer.
2. A fold missed when a recorded condition is merged into the AND above it — confirmed, 3 of 6250 random statements. D-2 records the predicates now; one statement is left, in P10.
3. A fold missed for a pair that appears only with a parameter value — not confirmed: 11 shapes give master's SQL. TO-17 has an arm for it.

The answers to rounds 5 to 7 and A-5 are committed as `5a3f9fd4a`; `807efb4df` merges master `8a940885a` without a conflict. Added after round 7, so not seen by the critic: the recorded predicates in place of the recorded conditions, and the removed second visit. not re-attacked: `bd90086c3` (A-4, answers round 4), `5a3f9fd4a`, `807efb4df` (sync only)

Critic round 8 (fable, against the first version of A-7: E-1, E-2): **weak**. It found no wrong rows: the sides at a NOT, the new clauses and the shared record hold. Responses:

1. The fold can leave `1 = 0` or `NOT (1 = 1)` in the condition of an upsert, which has no next pass — confirmed by a probe. The fold drops its own constants now (D-2), TO-21 has an arm for each shape.
2. A NULL parameter below a NOT could change the rows — not confirmed: `!(V == p || V != p)` returns no row on the fix, on master and on a build that never folds, for `3, null, 3` and `null, 3, null`.
3. No shared condition with an OR pair — added to TO-20.
4. No mutation for a second NOT that doesn't swap back — "stay negated after a second NOT" in TO-18.
5. `WhereDelete` has no arm of its own — P10.
6. No gate entries for A-7 — G-01, G-05, G-06, G-07 and G-09 added.

Added after round 8, so not seen by the critic: the part of `FoldOppositesInFilter` that drops constants. The random conditions and the mutations of G-01 ran on it, and `code-reviewer` read it (G-09). The answers to round 8 and A-7 are committed as `7bd7b5c2b`. not re-attacked: `7bd7b5c2b`, `57872cb2b` and `1ef87b387` (sync only)

Critic round 9 (fable, against the first version of A-9: E-1, E-2, E-5): **refuted** on one clause, by reading. It found the choice of slots exact, nothing shared changed in place and no loop. Responses:

1. The fold inverted whatever predicate was left below a NOT, and `Like.Invert` loses `ILIKE` — confirmed in the code. The fold inverts a comparison only, E-6 repairs `Like.Invert`, TO-24 added.
2. No test fails without the fold of a `CASE` branch — an arm with a pair that is complete only with a parameter, in TO-17.
3. No gate entries for A-9 — added with the runs.
4. The fold of a conditional stood twice, once per visit mode — one method now, `VisitBranchCondition`.
5. `OVERLAPS` has no inverse and would throw — excluded from the inversion.
6. A NULL parameter in `LikeSqlExceptParameters` differs by clause — P10.

Critic round 10 (fable, over the answers to round 9: `Like.Invert`, the inversion, `VisitBranchCondition`, the tests): **holds**, three suspicions, nothing proven. Responses:

1. An inverted ordering comparison with a NULL parameter selects every row in `LikeSqlExceptParameters` — master's rule for a plain `!(A > p)`; rows and SQL are master's (P10).
2. The fold can hand out a child condition as the root of a clause, where a later change in place would reach a second reader — not confirmed: nine shapes that select and filter by the same condition give master's SQL on SQLite.
3. TO-24 may not reach `Like.Invert` — refuted: the mutation that drops the function is red through it in 6 cases.

Added after round 10: nothing. The `LikeClr` guard of the `lateBranches` arm was in what it read. A-9 is committed as `a2af776c2`, the content rounds 9 and 10 and the runs of G-01 saw.
