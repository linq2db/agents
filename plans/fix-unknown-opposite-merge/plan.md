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
- SC-2 In the two SQL modes, a negated AND of a nullable comparison and its opposite returns no row with a NULL operand. → TO-1
- SC-6 The same holds when the condition is selected first and negated by an outer filter. → TO-7
- SC-3 With a NULL parameter, `LikeSqlExceptParameters` still returns every row (`IS NULL OR IS NOT NULL`), and `LikeSql` returns none. → TO-3
- SC-4 `LikeClr` returns the same rows with the same SQL as before. → TO-5, TO-9
- SC-5 The pair is still folded where neither operand can be NULL: a NOT NULL column, or a column guarded by `IS NOT NULL` in the same condition. → TO-6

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
- U-8 Can a plain AND keep folding to FALSE, since UNKNOWN and FALSE select the same rows in a filter? No. `Select(p => new { p.Id, B = p.V == 3 && p.V != 3 }).Where(x => !x.B)` folds `B` in the inner query, and the NOT comes later, so NULL rows are returned. A first prototype with that exception kept three such shapes wrong; the control `B = p.V == 3 && p.W == 1` excludes NULL rows. — resolved-by probe
- U-9 `Select(p => !(p.V == 3 && p.V != 3))` materialized on the client gives true for a NULL row. The control without an opposite pair gives the same, because a selected condition is read as two-valued. — resolved-by probe
- U-10 Does the second prototype return the expected rows for the shapes of `q1`-`q4`, with the `LikeClr` SQL identical to master and `V == null || V == 3 || V != 3` still without a `WHERE`? Yes, on SQLite.MS: every filter shape is right in both SQL modes, the `LikeClr` output of all four probes is identical to master, and that query has no `WHERE`. — resolved-by probe
- U-11 Do a condition compared with a condition (`(V <> 3) = (Id = 1)`) and a row comparison lose their filter too? Yes, on master and on the second prototype; both render directly on SQLite. D-1 covers them. Does the third prototype return the right rows for `q1`-`q5`, with the `LikeClr` SQL unchanged? Yes, on SQLite.MS: every filter shape is right in both SQL modes, and the `LikeClr` output of all five probes is identical to master. — resolved-by probe
- U-7 Do the modes reach providers other than SQLite the same way? ClickHouse and YDB run most of the test suite in `LikeSql` (`TestExtensions.cs:13`), so their baselines can change. — resolved-by scout

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — the guard lives in `OptimizeSimilarFlat` and looks at the operands

- **chosen:** after a merge that produced the opposite constant, `OptimizeSimilarFlat` keeps the pair when the mode isn't `LikeClr` and either predicate can be UNKNOWN for a NULL operand. This applies to OR and AND alike. The check reads operand nullability itself, goes into `NOT`, nested conditions and operands that are conditions, counts a row as nullable when any of its values is, and treats `x` as not NULL beside `x IS NULL` in an OR or `x IS NOT NULL` in an AND.
- **rejected:** `ISqlPredicate.CanBeUnknown(…, false)` — it answers false for a comparison that carries `UnknownAsValue`, and `Reduce` applies that marker in `LikeClr` only. Measured: `string.Compare`, `CompareTo`, `E == A || !(E == A)` and a double negation stay wrong.
- **rejected:** `ISqlPredicate.CanBeUnknown(…, true)` for comparisons — for `<>` it asks for two nullable operands.
- **rejected:** the check inside `TryMerge` — it has no access to the null mode, and its signature is public. Without the mode it would stop `LikeClr` from folding `Like` and `IN` pairs (U-5).
- **rejected:** folding the pair to `V IS NOT NULL` — only right for a single nullable operand, and a new rewrite in a bug fix.
- **why this:** the visitor holds the mode and the nullability context, and it is the only caller of the live overload.
- **failure mode of the choice:** a new caller of `SimilarityMerger` gets the old fold. There is none today (U-1).
### D-2 — an AND of a nullable opposite pair is no longer folded either

- **chosen:** in the SQL modes `V = 3 AND V <> 3` over a nullable `V` stays as written, also in a plain `WHERE`.
- **rejected:** folding it to FALSE outside another predicate — wrong once the condition moves under a NOT (U-8).
- **rejected:** folding it only directly under `WHERE` / `HAVING` / `ON` — correct, but needs new state in the visitor for a query that can't return a row anyway.
- **why this:** one rule for both operators, with no position to get wrong.
- **failure mode of the choice:** a plain `WHERE V = 3 AND V <> 3` renders as written instead of `1 = 0`. The rows are the same (none).
## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/SqlProvider/SqlExpressionOptimizerVisitor.cs:OptimizeSimilarFlat` — reject the merge per D-1, through one private helper `IsUnknownLost`.
- E-2 `Tests/Linq/Linq/CompareWithNullTests.cs` — the tests of P8.

## P7 Impact map (M/L)

- `SqlExpressionOptimizerVisitor.cs:927-928` — only live caller of `TryMerge` (searched `TryMerge(` and `SimilarityMerger` over `Source/` and `Tests/`) — covered by E-1
- `SqlExpressionOptimizerVisitor.cs:1040,1073` `OptimizeSimilarForSearch` — public, no live caller (U-1) — deferred: dead in this repo; its fold has the same flaw and has to be fixed before the commented-out call is enabled
- `SqlExpressionConvertVisitor` — derives from the optimizer visitor and runs the same method at render time, so it gets the guard — covered by E-1
- Provider `*SqlExpressionConvertVisitor` classes — inherit it; none overrides `OptimizeSimilarFlat`, which is private — covered by E-1
- `SimilarityMerger.cs:27-60` `IS NULL` with `IS NOT NULL` — `IsNull.CanBeUnknown` is always false, so it keeps folding — out-of-scope
- `SimilarityMerger.cs:62-126` same operator on both sides — no opposite constant, not touched by the guard; PR #6650 changes these lines and doesn't conflict with E-1 — out-of-scope
- Clauses that pass through the visitor: `WHERE`, join `ON`, `HAVING`, `EXISTS`, a filtered `COUNT`, a selected condition, `CASE`, `DELETE` and `UPDATE` — all wrong today, measured except `UPDATE` — covered by E-1
- Remote context — a remote host optimizes with its own options; no wire change — out-of-scope
- PR #6713 (`fix/fold-enum-case-values`) — edits the same file, `VisitExprExprPredicate` area; two of its fuzz cases stay wrong until this fix is merged — out-of-scope
- ClickHouse and YDB baselines — these providers run in `LikeSql` (U-7) — covered by E-1

## P8 Test obligations (M/L)

Each test uses a local table with a nullable and a NOT NULL `int` column, and compares the returned ids with literal expected ids from P1.

- TO-1 Conditions `V == 3 || V != 3`, `V > 3 || !(V > 3)`, `V == W || V != W`, `!(V == 3 && V != 3)`, the group `(V == 3 && W == 1) || !(V == 3 && W == 1)`, and the group `(V != 3 && Id > 0) || !(V != 3 && Id > 0)` return no row for which they are UNKNOWN, for `LikeSql` and `LikeSqlExceptParameters`. One assertion per condition. Mutation for the last group: send nested conditions to `CanBeUnknown(…, true)`. — providers: all (`[DataSources]`) — proof: red→green
- TO-2 `Id == 5 || Id != 5` over the nullable side of a `LEFT JOIN` on a plain key returns only matched rows, in both SQL modes. — providers: all (`[DataSources]`) — proof: red→green
- TO-3 `V == p || V != p` with the query cache on, in both orders `3, null, 3` and `null, 3, null`: `p = 3` returns no NULL row in either mode; `p = null` returns none in `LikeSql` and every row in `LikeSqlExceptParameters`. The last arm passes on master too. — providers: all (`[DataSources]`) — proof: red→green
- TO-4 `Delete(V == 3 || V != 3)` leaves the rows with a NULL `V`, read back from the table. — providers: all (`[DataSources]`) — proof: red→green
- TO-5 In `LikeClr` the TO-1 conditions return every row. — providers: all (`[DataSources]`), the mode is set explicitly — proof: characterization
- TO-6 SQL shape, both SQL modes: no `WHERE` for `Id == 3 || Id != 3` and for `V == null || V == 3 || V != 3`; `1 = 0` for `(V == null || V > 3) && !(V == null || V > 3)`, the witness for null checks in a nested condition; one `IS NOT NULL` and no `OR` for `V != null && (V == 3 || V != 3)`. Mutations: always keep the pair; drop the null checks of the condition. — providers: SQLite — proof: control
- TO-7 `Select(new { Id, B = V == 3 && V != 3 }).Where(x => !x.B)` returns no row with a NULL `V`, in both SQL modes. — providers: all (`[DataSources]`) — proof: red→green
- TO-8 `string.Compare(S, "a") > 0 || string.Compare(S, "a") <= 0` and, for a nullable mapped enum, `E == A || !(E == A)` return no row with a NULL operand, in both SQL modes. Mutation: `CanBeUnknown(…, false)` instead of the operand check. — providers: all (`[DataSources]`) — proof: red→green
- TO-10 `(V != 3) == (Id == 1) || (V != 3) != (Id == 1)` returns no row with a NULL `V`, in both SQL modes. — providers: SQLite, where the comparison renders without a `CASE` — proof: red→green
- TO-11 `Sql.Row(V, Id) == Sql.Row(3, 1) || Sql.Row(V, Id) != Sql.Row(3, 1)` doesn't return the row `(NULL, 1)`, in both SQL modes. — providers: SQLite and PostgreSQL, which compare rows natively — proof: red→green
- TO-9 SQL shape in `LikeClr`: `V == 3 || V != 3` and the group condition of TO-1 render no `WHERE`. Mutation: drop the `LikeClr` early return. (`StartsWith` is no use here: that pair keeps its `WHERE` on SQLite on master too.) — providers: SQLite — proof: control

Not exercised by a test, measured by the probe only: `HAVING`, `EXISTS`, `Count(predicate)`, a selected condition, a string column. They reach the same method.

## P9 Verification gates

- G-01: pass for the local part (2026-12-23, the diff of `38d16e1fb` on `3e689662a`, `Testing`/net11.0); the ClickHouse and YDB baselines diff from `test-all` is recorded under G-02.
  - Providers, remote cases included, 0 failed: SQLite.MS, DuckDB, SqlCe, Access.Ace.OleDb, Access.LibRed.Mdb, ClickHouse.Octonica, YDB, PostgreSQL.18, SqlServer.2022, MySql.5.7, Oracle.19.Managed, Firebird.5, DB2, Informix.DB2, Sybase.Managed.
  - Tests: TO-1 and TO-8 `OppositeComparisonsKeepUnknown`, TO-2 `OppositeComparisonsOverOuterJoin`, TO-3 `OppositeComparisonsWithParameter`, TO-4 `OppositeComparisonsInDelete`, TO-5 `OppositeComparisonsAreTrueLikeClr`, TO-6 `OppositeComparisonsFoldWithoutNull`, TO-7 `OppositeComparisonsNegatedAfterSelect`, TO-9 `OppositeComparisonsFoldLikeClr`, TO-10 and TO-11 `OppositeComparisonsOfConditionsAndRows`.
  - Red without the fix, on SQLite.MS (36 cases, `worktree-probe-arms.ps1`): 28 red, every case of TO-1, TO-2, TO-3, TO-4, TO-7, TO-8, TO-10 and TO-11. TO-5, TO-6 and TO-9 are green there, as declared.
  - Mutations, one per clause of the check, each red: always keep the pair, drop the null checks of the condition, drop those of a nested condition (TO-6); drop the `LikeClr` early return (TO-5, TO-9); `CanBeUnknown(…, false)` for a comparison, and nested conditions sent to `CanBeUnknown(…, true)` (TO-1, TO-8, TO-10, TO-11 tests); a condition as operand sent to `CanBeUnknown(…, true)` (TO-10); a row judged as a whole (TO-11); keep folding a plain AND (TO-7).
  - `test-diff-sweep.ps1` on `38d16e1fb`: narrowedSets 3, each with its reason; every other count 0.
- G-02: — (pending) — baselines come from `test-all` on PR #6749.
- G-05: pass — Release on the tree of `38d16e1fb`: `Source/LinqToDB` netstandard2.0 and `Tests/Linq` net10.0, 0 warnings, 0 errors.
- G-06: pass — the diff is E-1 and E-2 only; `style-sweep.ps1`: 0 findings.
- G-07: pass — `git status` shows the two files of P6 and nothing else.
- G-09: pass — `code-reviewer` over the working-tree diff: no BLK or MAJ, its small fixes applied. `38d16e1fb` differs from the tree after them by three test comments. covers: A-1.

## P10 Adjudicated (M/L)

- `OptimizeSimilarForSearch` keeps the old fold: it is unreachable (U-1), and a change there can't be tested through a query.
- In the SQL modes these return the same rows as on master with other SQL (D-2): a plain `V = 3 AND V <> 3` and `NOT (V = 3 OR V <> 3)` lose their `1 = 0`, and `Any` over the latter runs an `EXISTS` instead of `SELECT 0`.
- In the SQL modes a selected `V == 3 && V != 3` renders a `CASE` instead of `0`, with the same value.
- The pair also stays, with the same rows, beside a comparison that already rejects NULL (`V > 0 AND (V = 3 OR V <> 3)`) and for a NOT NULL column against a nullable parameter with a value (`Id = @p OR Id <> @p`). The check looks at null checks and declared nullability only.
- In `LikeClr` a row pair still folds to TRUE. C# compares a NULL value like any other, so TRUE is the C# answer.
- The pair renders as written (`V = 3 OR V <> 3`), not as `V IS NOT NULL` (D-1).

## P11 Amendments (M/L)

- A-1 (2026-12-23, implementation) — TO-1 loses the double-negated ordering condition: `Id == Id` is a compiler warning (CS1718) in a test. TO-8 covers the same marker through `string.Compare`. The TO-8 conditions sit in the TO-1 test, and TO-10 and TO-11 share one test on SQLite and PostgreSQL.

## P12 Critic verdict (M/L)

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