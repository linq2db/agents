# Work plan: issue-6608-keep-left-join-negated-comparison — keep a LEFT JOIN under a comparison that accepts NULL

**Tier:** L  ·  **Status:** approved  ·  **Approved-at:** 2026-12-07 (user, after critic round 1)  ·  **Branch:** issue/6608-keep-left-join-negated-comparison
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`CorrectLeftJoins` (`SelectQueryOptimizerVisitor.cs:3597`) turns a LEFT JOIN into an INNER JOIN when `IsStrictCondition` (`:3646`) finds a WHERE conjunct, or an ON conjunct of a later INNER JOIN, that rejects the NULL-extended row. For `ExprExpr` it accepts `=`, `>` and `<` (`:3671`) and never reads `UnknownAsValue`. An ordering comparison with `UnknownAsValue == true` reduces under `CompareNulls.LikeClr` to `a > b OR a IS NULL OR b IS NULL` (`SqlPredicate.cs:527-537`), which the NULL-extended row satisfies. After the join became INNER the column is non-nullable, so `Reduce` drops the `IS NULL` arm too and the rows are lost.

Measured on `origin/master` `50e1a763f` (2026-12-07, SQLite.MS, Access.Ace.OleDb, Access.LibRed.Mdb, direct and `.LinqService`): `where !(v <= 20)` over `Parent` left-joined to `Child` returns 16 rows where LINQ to Objects returns 17; the same predicate in the ON of a following INNER JOIN returns 16 of 17 (SQLite.MS, LibRed). `where string.Compare(name, "A") < 0` over `Parent` left-joined to `Person` returns 0 rows where 3 are due. Master SQL of the first shape: `INNER JOIN … WHERE [k_1].[V] > 5`. Issue #6608.

## P2 Success criteria

- SC-1 A negated `<=` / `>=` on a left-joined column in WHERE keeps the unmatched rows, with the column on either side. → TO-1
- SC-2 The same predicate in the ON of a later INNER JOIN keeps them too. → TO-2
- SC-3 `string.Compare(column, value) < 0` on a left-joined column keeps them. → TO-3
- SC-4 A plain `>` / `<` still turns the LEFT JOIN into an INNER JOIN, and so does `=`, also on a nullable column. → TO-4, TO-5

## P3 Constraints & anti-goals (M/L)

- No change for `=`: with the other side non-nullable, which `IsStrictCondition` requires, `Reduce` adds no `IS NULL` arm whatever `UnknownAsValue` is (`SqlPredicate.cs:485-526`).
- `>=` and `<=` stay outside the accepted set: adding them is a new optimization with its own baseline churn, not this defect.
- No public API change (`IsStrictCondition` is private static).
- User-visible delta: queries of the P1 shapes return the unmatched rows they lost since 6.0.0. That includes a non-nullable member of a left-joined entity, `!(c.ChildID <= 20)`, where LINQ to Objects throws (P10 L-2).

## P4 Unknowns (M/L)

- U-1 Which ordering comparisons reach `IsStrictCondition` with `UnknownAsValue == true`? `ExprExpr.Invert` (`SqlPredicate.cs:368-374`) and `ConvertStringCompare` with one nullable side (`SqlExpressionOptimizerVisitor.cs:2692-2707`), both measured (P1). `PredicateExtensions.AddGreater` / `AddLess` (`:36`, `:46`) also set it, but only `AccessSqlOptimizer.cs:183,206` (a count expression) and `SqlExpressionConvertVisitor.cs:690` (convert pass) pass the live option; `SqlExpressionFactoryExtensions.Greater` / `Less` pass `false` (`:547`, `:557`). `CorrectLeftJoins` runs in the select optimizer's loop (`:366`), where predicates are not reduced yet — resolved-by probe
- U-2 Does the candidate fix restore the rows? Measured on SQLite.MS, Access.Ace.OleDb, Access.LibRed.Mdb: WHERE and string forms return all rows; the next-join form renders `LEFT JOIN [Child] … INNER JOIN [Parent] [p2] ON … AND ([v].[ChildID] > 20 OR [v].[ChildID] IS NULL)` and returns 17 — resolved-by probe
- U-3 Can native Access run the next-join form? No: "JOIN expression not supported" on Access.Ace.OleDb both on master and with the candidate, so it is an engine limit of the ON shape, not of the fix — resolved-by probe
- U-4 Can `AssertQuery` check the string form? No: its expected side reads `string.Compare(a, b)` as `a.CompareTo(b)` and guards a null `a` with `default(int)`, so it expects 0 rows where .NET gives 3 (measured) — resolved-by probe
- U-5 Which existing baselines move? Only queries with a left-joined non-nullable column under an ordering comparison that carries `UnknownAsValue == true`; they go from INNER JOIN to LEFT JOIN plus an `IS NULL` arm. No existing test changed its result in `JoinTests`, `JoinOptimizeTests`, `LeftJoinTests`, `AssociationTests` and every `*DefaultIfEmpty*` test on SQLite.MS with the fix (584 tests, 0 failed, 3 skipped). Baselines are not counted locally; G-02 reads the branch's CI baselines delta and maps each modified file to such a comparison, and a modified file without one is a design miss — resolved-by user answer (2026-12-07: the CI baselines delta is enough)
- U-6 What does the fix do to a non-nullable member of a left-joined entity? Measured on SQLite.MS, direct and `.LinqService`: master returns 16 rows for `!(c.ChildID <= 20)` and 17 for the equivalent `!(c.ChildID < 21)`; with the fix both return 17 — resolved-by probe

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — require `UnknownAsValue != true` for `>` and `<`

- **chosen:** in `IsStrictCondition`, accept `Equal` as today, and `Greater` / `Less` only when `UnknownAsValue != true`.
- **rejected:** evaluate the reduced predicate on a NULL row — the general answer, but it needs `LinqOptions` and an evaluation context in a static helper that runs on every join of every query.
- **rejected:** key the check on `CompareNulls.LikeClr` as well, so that LikeSql keeps the INNER JOIN for an inverted comparison — same plumbing, and it only saves an optimization.
- **rejected:** share one helper with #6597's `IsNullRejecting` now — that PR is open and approved; the accepted operator sets also differ (`>=` / `<=`), see P3.
- **why this:** `UnknownAsValue == true` is exactly the state in which a NULL operand satisfies the comparison.
- **failure mode of the choice:** under `CompareNulls.LikeSql` an inverted comparison keeps a LEFT JOIN that could be INNER: same rows, possibly a slower plan.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/SqlQuery/Visitors/SelectQueryOptimizerVisitor.cs:IsStrictCondition` — D-1
- E-2 `Tests/Linq/Linq/JoinTests.cs` — four tests after `LeftJoinRemoval` (TO-1 … TO-4)

## P7 Impact map (M/L)

- `SelectQueryOptimizerVisitor.cs:3615` and `:3623` — the only calls of `IsStrictCondition` (searched `IsStrictCondition|CorrectLeftJoins` over `Source/`): WHERE and a later INNER JOIN's ON — covered by E-1
- `SelectQueryOptimizerVisitor.cs:366` — the only call of `CorrectLeftJoins`, in the per-query loop, so the fix reaches SELECT, subqueries, EXISTS, UPDATE and DELETE sources alike — covered by E-1
- `SelectQueryOptimizerVisitor.cs:3655-3667`, the `IS NOT NULL` arm of the same function — rejects the NULL-extended row by itself, no `UnknownAsValue` — out-of-scope
- Sibling predicate tests over ordering operators (searched `Operator\.(Greater|Less)\b` over `Internal/SqlQuery` and `Internal/SqlProvider`): the other hits build, invert, evaluate or render predicates; none decides that a NULL row is rejected. `GetMatchedRowMarker` (`:3096`) does, accepts `=` only on master, and gets the same check in #6597 — out-of-scope
- `UnknownAsValue` readers (searched `UnknownAsValue` over `Source/`): `SqlPredicate.Reduce`, `SqlExpressionConvertVisitor.cs:780-838`, `SqlExpressionOptimizerVisitor.cs:1949-2007`, `SimilarityMerger.cs:56-117`, the provider convert visitors — they now also see these predicates over a column that stays nullable, the state they already handle under any LEFT JOIN that was not converted — out-of-scope
- Tests asserting a join type (searched `JoinType\.Inner` over `Tests/Linq/Linq`): `JoinTests.LeftJoinRemoval` (`=`), `JoinOptimizeTests.cs:202` (`o5.OrderID > 1000`, not inverted) — covered by E-1 (unchanged result, TO-5)
- Gates (searched `ActiveIssue\(6608` over `Tests/`): none — out-of-scope
- Open PRs on the same file: #6597 edits `:3091-3140` of the same visitor, not this function; its tests are in `JoinOptimizeTests.cs` — out-of-scope

## P8 Test obligations (M/L)

Conventions embedded: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure*.

- TO-1 `JoinTests.LeftJoinKeptByNegatedComparison`: `!(v <= 20)`, `!(v >= 20)`, `!(20 <= v)` and the entity form `!((int?)c.ChildID <= 20)` over `Parent` left-joined to `Child` — discriminating input: the parent without children — providers: all (`[DataSources]`) — proof: red→green (arm 1 red on master; arm 2 red under the mutation that checks `Greater` only; arms 3 and 4 are characterization, no mutation of E-1 separates them)
- TO-2 `JoinTests.LeftJoinKeptByNegatedComparisonInNextJoin`: the predicate in the ON of a following INNER JOIN — providers: all except native Access (U-3) — proof: red→green
- TO-3 `JoinTests.LeftJoinKeptByStringCompare`: `string.Compare(name, "A") < 0` and `string.Compare("A", name) > 0`; every `FirstName` sorts after "A", so only the parents without a person match; explicit expected side (U-4) — providers: all — proof: red→green (3 rows due, 0 on master)
- TO-4 `JoinTests.LeftJoinReplacedByComparison`: `v > 20`, `v < 20` and `v == 21` still give only INNER joins — providers: all — proof: control (mutations: drop `Greater`, drop `Less`, apply the `UnknownAsValue` check to `Equal`; each turns its own arm red)
- TO-5 `JoinTests.LeftJoinRemoval` stays green: `=` still gives only INNER joins — providers: all — proof: characterization

## P9 Verification gates

- G-01: pass — `worktree-test.ps1`, net11.0 Testing, uncommitted tree on `50e1a763f` (2026-12-07). Final code: TO-1 `LeftJoinKeptByNegatedComparison`, TO-2 `LeftJoinKeptByNegatedComparisonInNextJoin`, TO-3 `LeftJoinKeptByStringCompare`, TO-4 `LeftJoinReplacedByComparison`, TO-5 `LeftJoinRemoval`: 53/53 on SQLite.MS, Access.Ace.OleDb, Access.LibRed.Mdb, DuckDB, SqlCe. Same condition in its probe spelling, before TO-4's `==` arm: green on ClickHouse.Driver, ClickHouse.MySql, Oracle.11.Managed, Sybase.Managed, YDB, PostgreSQL.17, MySqlConnector.8.0, Firebird.5, SqlServer.2022.MS, DB2. Not measured: ClickHouse.Octonica (the client rejects the server's compression) and Informix.DB2 (connection error 08001), both already failing in `CreateDatabase`; SAP HANA not started — CI. Mutations on SQLite.MS: master's condition → TO-1, TO-2, TO-3 red; check on `Greater` only → TO-1 arm 2 and TO-3 red; drop `Greater` → TO-4 `greater` red; drop `Less` → TO-4 `less` red; check on `Equal` too → TO-4 `equal` red (five local providers). `LeftJoinRemoval` stays green under that last one, so TO-5 alone does not pin `=`. Sweep of the working tree before the last arms: every category 0 except narrowedSets 1 (TO-2, reason stated) and handDuplicatedAreEqual 1 (TO-3, U-4); re-run before the commit
- G-02: — (pending)
- G-05: — (pending)
- G-06: — (pending)
- G-07: — (pending)
- G-08: — (pending)
- G-09: — (pending)

## P10 Adjudicated (M/L)

- L-1 Under `CompareNulls.LikeSql` an inverted comparison no longer converts the join (D-1's failure mode). Accepted: results do not change, and the exact test needs options the helper does not have. #6597's P10 L-1 makes the same choice.
- L-2 `!(c.ChildID <= 20)` over a left-joined entity keeps the unmatched rows, although LINQ to Objects throws there and `AssertQuery`'s expected side (a null member read as 0) would drop them. Accepted: `!(c.ChildID < 21)`, the same condition, already keeps them on master (U-6).

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

- Round 1 (fable, 2026-12-07): **weak**. No wrong result: every producer of `UnknownAsValue == true` on `>` / `<` it found is measured or unreachable, and `=` needs no check. Objections, all answered: (1) a non-nullable member of a left-joined entity also changes → U-6, P3, L-2; (2) U-5 understated the risk → 584 existing tests run, none changed; the baselines count stays with CI; (3) TO-2's provider set was measured on two providers → ten server configurations run; (4) U-1's third producer was cited wrong → U-1; (5) no mutation pinned `=` → its proposed one left `LeftJoinRemoval` green, so TO-4 gained an `==` arm; (6) TO-3 and TO-1 each lacked an operand order → arms added; (7) TO-1 named no mutation → named. Not re-attacked: the rewritten TO-1, TO-3, TO-4, U-1, U-6 and L-2. Its separate note, not this defect: the `IS NOT NULL` arm (`:3663`) returns from the whole loop, a missed optimization only.
