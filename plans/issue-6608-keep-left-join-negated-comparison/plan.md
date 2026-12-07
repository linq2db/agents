# Work plan: issue-6608-keep-left-join-negated-comparison — keep a LEFT JOIN under a comparison that accepts NULL

**Tier:** L  ·  **Status:** approved  ·  **Approved-at:** 2026-12-07 (user, after A-1 and critic round 2)  ·  **Branch:** issue/6608-keep-left-join-negated-comparison
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`CorrectLeftJoins` (`SelectQueryOptimizerVisitor.cs:3597`) turns a LEFT JOIN into an INNER JOIN when `IsStrictCondition` (`:3646`) finds a WHERE conjunct, or an ON conjunct of a later INNER JOIN, that rejects the NULL-extended row. For `ExprExpr` it accepts `=`, `>` and `<` (`:3671`) and never reads `UnknownAsValue`. An ordering comparison with `UnknownAsValue == true` reduces under `CompareNulls.LikeClr` to `a > b OR a IS NULL OR b IS NULL` (`SqlPredicate.cs:527-537`), which the NULL-extended row satisfies. After the join became INNER the column is non-nullable, so `Reduce` drops the `IS NULL` arm too and the rows are lost.

Measured on `origin/master` `50e1a763f` (2026-12-07, SQLite.MS, Access.Ace.OleDb, Access.LibRed.Mdb, direct and `.LinqService`): `where !(v <= 20)` over `Parent` left-joined to `Child` returns 16 rows where LINQ to Objects returns 17; the same predicate in the ON of a following INNER JOIN returns 16 of 17 (SQLite.MS, LibRed). `where string.Compare(name, "A") < 0` over `Parent` left-joined to `Person` returns 0 rows where 3 are due. Master SQL of the first shape: `INNER JOIN … WHERE [k_1].[V] > 5`. Issue #6608.

## P2 Success criteria

- SC-1 A negated `<=` / `>=` on a left-joined column in WHERE keeps the unmatched rows, with the column on either side. → TO-1
- SC-2 The same predicate in the ON of a later INNER JOIN keeps them too. → TO-2
- SC-3 `string.Compare(column, value) < 0` on a left-joined column keeps them. → TO-3
- SC-4 A plain `>` / `<` still turns the LEFT JOIN into an INNER JOIN, and so does `=`, also on a nullable column. → TO-4, TO-5
- SC-5 Under `CompareNulls.LikeSql` and `LikeSqlExceptParameters` nothing changes: a negated comparison still turns the LEFT JOIN into an INNER JOIN. → TO-6

## P3 Constraints & anti-goals (M/L)

- No change for `=`: with the other side non-nullable, which `IsStrictCondition` requires, `Reduce` adds no `IS NULL` arm whatever `UnknownAsValue` is (`SqlPredicate.cs:485-526`).
- `>=` and `<=` stay outside the accepted set: adding them is a new optimization with its own baseline churn, not this defect.
- No public API change (`IsStrictCondition` is private).
- User-visible delta: queries of the P1 shapes return the unmatched rows they lost since 6.0.0. That includes a non-nullable member of a left-joined entity, `!(c.ChildID <= 20)`, where LINQ to Objects throws (P10 L-2).

## P4 Unknowns (M/L)

- U-1 Which ordering comparisons reach `IsStrictCondition` with `UnknownAsValue == true`? `ExprExpr.Invert` (`SqlPredicate.cs:368-374`) and `ConvertStringCompare` with one nullable side (`SqlExpressionOptimizerVisitor.cs:2692-2707`), both measured (P1). `PredicateExtensions.AddGreater` / `AddLess` (`:36`, `:46`) also set it, but only `AccessSqlOptimizer.cs:183,206` (a count expression) and `SqlExpressionConvertVisitor.cs:690` (convert pass) pass the live option; `SqlExpressionFactoryExtensions.Greater` / `Less` pass `false` (`:547`, `:557`). `CorrectLeftJoins` runs in the select optimizer's loop (`:366`), where predicates are not reduced yet — resolved-by probe
- U-2 Does the candidate fix restore the rows? Measured on SQLite.MS, Access.Ace.OleDb, Access.LibRed.Mdb: WHERE and string forms return all rows; the next-join form renders `LEFT JOIN [Child] … INNER JOIN [Parent] [p2] ON … AND ([v].[ChildID] > 20 OR [v].[ChildID] IS NULL)` and returns 17 — resolved-by probe
- U-3 Can native Access run the next-join form? No: "JOIN expression not supported" on Access.Ace.OleDb both on master and with the candidate, so it is an engine limit of the ON shape, not of the fix — resolved-by probe
- U-4 Can `AssertQuery` check the string form? No: its expected side reads `string.Compare(a, b)` as `a.CompareTo(b)` and guards a null `a` with `default(int)`, so it expects 0 rows where .NET gives 3 (measured) — resolved-by probe
- U-5 Which existing baselines move? Only queries with a left-joined non-nullable column under an ordering comparison that carries `UnknownAsValue == true`; they go from INNER JOIN to LEFT JOIN plus an `IS NULL` arm. No existing test changed its result in `JoinTests`, `JoinOptimizeTests`, `LeftJoinTests`, `AssociationTests` and every `*DefaultIfEmpty*` test on SQLite.MS with the fix (584 tests, 0 failed, 3 skipped). Baselines are not counted locally; G-02 reads the branch's CI baselines delta and maps each modified file to such a comparison, and a modified file without one is a design miss — resolved-by user answer (2026-12-07: the CI baselines delta is enough)
- U-6 What does the fix do to a non-nullable member of a left-joined entity? Measured on SQLite.MS, direct and `.LinqService`: master returns 16 rows for `!(c.ChildID <= 20)` and 17 for the equivalent `!(c.ChildID < 21)`; with the fix both return 17 — resolved-by probe
- U-7 Does a LEFT JOIN kept under the LikeSql modes change results? Yes, for DML: with the check on `UnknownAsValue` alone, one UPDATE probe over `!(v <= 20)` updated 0 rows instead of 2 on SQLite.MS and DuckDB. With A-1 the LikeSql modes give master's results. Under LikeClr, with the outer table as the DML target and a primary key on it, SELECT, UPDATE and DELETE all take the unmatched row (SQLite.MS, Access.Ace.OleDb, Access.LibRed.Mdb, DuckDB, SqlCe) — resolved-by probe

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — require `UnknownAsValue != true` for `>` and `<` under `CompareNulls.LikeClr`

- **chosen:** in `IsStrictCondition`, accept `Equal` as today, and `Greater` / `Less` when `UnknownAsValue != true` or `CompareNulls` is not `LikeClr` (`_dataOptions.LinqOptions`, the options the visitor already holds).
- **rejected:** evaluate the reduced predicate on a NULL row — the general answer, but it needs `LinqOptions` and an evaluation context in a static helper that runs on every join of every query.
- **rejected:** check `UnknownAsValue` alone — the design before A-1; it keeps the LEFT JOIN under LikeSql, where no NULL satisfies the comparison, and that changes UPDATE results (U-7).
- **rejected:** share one helper with #6597's `IsNullRejecting` now — that PR is open and approved; the accepted operator sets also differ (`>=` / `<=`), see P3.
- **why this:** the two conditions together are exactly the state in which `Reduce` adds the `IS NULL` arms (`SqlPredicate.cs:387`, `:441`, `:527-537`).
- **failure mode of the choice:** `CompareNulls` is not sent to a remote server, so a LikeClr client with a LikeSql server keeps the LEFT JOIN while the server adds no `IS NULL` arm (P10 L-3).

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/SqlQuery/Visitors/SelectQueryOptimizerVisitor.cs:IsStrictCondition` — D-1; the method stops being static (A-1)
- E-2 `Tests/Linq/Linq/JoinTests.cs` — five tests after `LeftJoinRemoval` (TO-1 … TO-4, and TO-6 under A-1)

## P7 Impact map (M/L)

- `SelectQueryOptimizerVisitor.cs:3615` and `:3623` — the only calls of `IsStrictCondition` (searched `IsStrictCondition|CorrectLeftJoins` over `Source/`): WHERE and a later INNER JOIN's ON — covered by E-1
- `SelectQueryOptimizerVisitor.cs:366` — the only call of `CorrectLeftJoins`, in the per-query loop, so the fix reaches SELECT, subqueries, EXISTS, UPDATE and DELETE sources alike — covered by E-1
- `SelectQueryOptimizerVisitor.cs:3655-3667`, the `IS NOT NULL` arm of the same function — rejects the NULL-extended row by itself, no `UnknownAsValue` — out-of-scope
- Sibling predicate tests over ordering operators (searched `Operator\.(Greater|Less)\b` over `Internal/SqlQuery` and `Internal/SqlProvider`): the other hits build, invert, evaluate or render predicates; none decides that a NULL row is rejected. `GetMatchedRowMarker` (`:3096`) does, accepts `=` only on master, and gets the same check in #6597 — out-of-scope
- `UnknownAsValue` readers (searched `UnknownAsValue` over `Source/`): `SqlPredicate.Reduce`, `SqlExpressionConvertVisitor.cs:780-838`, `SqlExpressionOptimizerVisitor.cs:1949-2007`, `SimilarityMerger.cs:56-117`, the provider convert visitors — they now also see these predicates over a column that stays nullable, the state they already handle under any LEFT JOIN that was not converted. Re-read for A-1: the UPDATE / DELETE corrections in `BasicSqlOptimizer` depend on the join type, so a kept LEFT JOIN is not neutral there; measured in U-7 — out-of-scope
- Tests asserting a join type (searched `JoinType\.Inner` over `Tests/Linq/Linq`): `JoinTests.LeftJoinRemoval` (`=`), `JoinOptimizeTests.cs:202` (`o5.OrderID > 1000`, not inverted) — covered by E-1 (unchanged result, TO-5)
- Gates (searched `ActiveIssue\(6608` over `Tests/`): none — out-of-scope
- Open PRs on the same file: #6597 edits `:3091-3140` of the same visitor, not this function; its tests are in `JoinOptimizeTests.cs` — out-of-scope

## P8 Test obligations (M/L)

Conventions embedded: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure*.

- TO-1 `JoinTests.LeftJoinKeptByNegatedComparison`: `!(v <= 20)`, `!(v >= 20)`, `!(20 <= v)`, and the entity forms `!((int?)c.ChildID <= 20)` and `!(c.ChildID <= 20)` (L-2, explicit expected side) over `Parent` left-joined to `Child` — discriminating input: the parent without children — providers: all (`[DataSources]`) — proof: red→green (arm 1 red on master; arm 2 red under the mutation that checks `Greater` only; the other arms are characterization)
- TO-2 `JoinTests.LeftJoinKeptByNegatedComparisonInNextJoin`: the predicate in the ON of a following INNER JOIN — providers: all except native Access (U-3) — proof: red→green
- TO-3 `JoinTests.LeftJoinKeptByStringCompare`: `string.Compare(name, "A") < 0` (explicit expected side, U-4) and `string.Compare("A", name) > 0`; every `FirstName` sorts after "A", so only the parents without a person match — providers: all — proof: red→green (3 rows due, 0 on master; the check on `Greater` only reddens arm 1, the check on `Less` only reddens arm 2)
- TO-4 `JoinTests.LeftJoinReplacedByComparison`: `v > 20`, `v < 20` and `v == 21` still give only INNER joins — providers: all — proof: control (mutations: drop `Greater`, drop `Less`, apply the `UnknownAsValue` check to `Equal`; each turns its own arm red)
- TO-5 `JoinTests.LeftJoinRemoval` stays green: `=` still gives only INNER joins — providers: all — proof: characterization
- TO-6 `JoinTests.LeftJoinReplacedByNegatedComparisonWithSqlNulls`: `!(v <= 20)` under `LikeSql` and `LikeSqlExceptParameters` gives only INNER joins and exactly the matched rows — providers: all — proof: control (mutation: drop the `CompareNulls` part; the join-type assertion goes red on five local providers, both modes, direct and `.LinqService`)

## P9 Verification gates

- G-01: pass — `worktree-test.ps1`, net11.0 Testing, uncommitted tree on `50e1a763f` (2026-12-07). Final code: TO-1 `LeftJoinKeptByNegatedComparison`, TO-2 `LeftJoinKeptByNegatedComparisonInNextJoin`, TO-3 `LeftJoinKeptByStringCompare`, TO-4 `LeftJoinReplacedByComparison`, TO-5 `LeftJoinRemoval`: 53/53 on SQLite.MS, Access.Ace.OleDb, Access.LibRed.Mdb, DuckDB, SqlCe. Same condition in its probe spelling, before TO-4's `==` arm: green on ClickHouse.Driver, ClickHouse.MySql, Oracle.11.Managed, Sybase.Managed, YDB, PostgreSQL.17, MySqlConnector.8.0, Firebird.5, SqlServer.2022.MS, DB2. Not measured: ClickHouse.Octonica (the client rejects the server's compression) and Informix.DB2 (connection error 08001), both already failing in `CreateDatabase`; SAP HANA not started — CI. Mutations on SQLite.MS: master's condition → TO-1, TO-2, TO-3 red; check on `Greater` only → TO-1 arm 2 and TO-3 red; drop `Greater` → TO-4 `greater` red; drop `Less` → TO-4 `less` red; check on `Equal` too → TO-4 `equal` red (five local providers). `LeftJoinRemoval` stays green under that last one, so TO-5 alone does not pin `=`. Sweep of the working tree before the last arms: every category 0 except narrowedSets 1 (TO-2, reason stated) and handDuplicatedAreEqual 1 (TO-3, U-4); re-run before the commit. After A-1 and the G-09 fixes: TO-1 … TO-5 and TO-6 `LeftJoinReplacedByNegatedComparisonWithSqlNulls` green on the five local providers (88/88 with the U-7 probe); mutation without the `CompareNulls` part → TO-6 red on all five. The server providers have not run the A-1 code — CI. Final tree after critic round 2: 93/93 on the five local providers, probes included; mutation checking `Less` only → TO-1, TO-2 and TO-3 arm 2 red. `test-diff-sweep.ps1 -IncludeWorkingTree` on that tree, committed as `af3d833f0`: chains 0, nestedChains 0, narrowedSets 1 (TO-2, reason stated), narrowedWithoutReason 0, typeOnlyShouldlyGates 0, shouldlySubjectGates 0, unanchoredAssertionGates 0, throwsGates 0, handDuplicatedAreEqual 3 (TO-1 last arm, TO-3 arm 1, TO-6; each states why at the call)
- G-02: blocked — partial. `baselines/pr_6612` from the run on `af3d833f0` (GitHub run 47825373279): 218 modified files, every one a `JoinOptimizeTests.OuterJoined*` file byte-identical to its state before #6597's baselines, which that run did not include, so no existing baseline moved because of this PR. Not in the branch when read: DB2 / Informix / DuckDB, Access LibRed, SAP HANA, Oracle 18/19, ClickHouse. Finish on the `test-all` of `7a635e271`
- G-05: pass — `dotnet build` Release of `Source/LinqToDB/LinqToDB.csproj` netstandard2.0 and `Tests/Linq/Tests.csproj` net10.0 after A-1, and the tests again on the final tree: 0 warnings, 0 errors each
- G-06: pass — the diff touches `IsStrictCondition` and adds five tests
- G-07: pass — no `Tests/Tests.Playground` change; the scratch probe file is deleted (`git status`: two modified files)
- G-08: pass — cross-cutting change proven by G-01's red→green and mutations
- G-09: blocked — no `code-reviewer` pass has read A-1 or A-2. `code-reviewer` (single pass, focus all) over the uncommitted diff before A-1, committed with A-1 as `af3d833f0`; covers: A-1..A-1 (the A-1 delta by critic round 2 only): no defect; NIT001 (comment named one producer), NIT002 (`AreEqual` where `AssertQuery` works), NIT003 (issue link on the tests) fixed; its UPDATE question led to A-1. The A-1 delta was read by critic round 2, not by a second `code-reviewer` pass. `/review-pr` on `050bb0123` then read the whole diff, A-1 included, directly in the main session without a `code-reviewer` pass, and checked the A-2 rename `7a635e271` it made itself: one finding, the Informix alias

## P10 Adjudicated (M/L)

- L-1 Withdrawn by A-1: it accepted a kept LEFT JOIN under LikeSql on the claim that results do not change, which U-7 disproved.
- L-2 `!(c.ChildID <= 20)` over a left-joined entity keeps the unmatched rows, although LINQ to Objects throws there and `AssertQuery`'s expected side (a null member read as 0) would drop them. Accepted: `!(c.ChildID < 21)`, the same condition, already keeps them on master (U-6).
- L-3 A remote client with `LikeClr` and a server with another `CompareNulls` disagree about a NULL: SELECT returns the matched rows only, and an UPDATE can lose rows as in U-7. By reading, not probed. Accepted: such a pair already answers every nullable comparison by the server's rules.

## P11 Amendments (M/L)

- A-1 (2026-12-07, G-09 review question about UPDATE) — the check also requires `CompareNulls.LikeClr`. The approval of D-1 / E-1 is void and must be re-earned.
  re-derives: P2 (SC-5), P3, P4 (U-7), P5 (D-1), P6 (E-1, E-2), P7 (re-read: same two call sites, no new caller), P8 (TO-6), P9 (G-01, G-05), P10 (L-1)
  class: other P10 / P3 claims that results do not change — searched `results do not change` in this plan, only L-1.
  conventions: `testing.md` Test layout, narrowed provider set, Gating an assertion failure, capability idioms; `test-diff-sweep.ps1 -IncludeWorkingTree`: chains 0, nestedChains 0, narrowedSets 1, narrowedWithoutReason 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 1, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0
- A-2 (2026-12-07, review and CI triage) — merge `050bb0123` brought #6597, #6596 and #6613; `7a635e271` renames the range variable `name` to `n` in TO-3.
  no mechanism change; re-read: P7 (the merge changes `GetMatchedRowMarker` only, with the same `UnknownAsValue != true` check; `IsStrictCondition` and its two callers are untouched), P8 (TO-3: same shape, provider set still all), P9 (G-02)
  cause: Informix rejects the unquoted table alias `name` (#6501), so `LeftJoinKeptByStringCompare` failed on Informix.DB2, direct and `.LinqService`. Measured on the NAS Informix 14: `name` and `client` fail, `n`, `firstName` and `person` work. The rename was not built or run locally — CI. The red LibRed leg of the same run is `OuterJoinedSiblingProjectionOverValues`, fixed by #6597.
  class: gates on this issue — searched `ActiveIssue(6608` over `Tests/` at `7a635e271`, none; the branch adds no `[ActiveIssue]`.
  conventions: `test-diff-sweep.ps1` on `7a635e271`: chains 0, nestedChains 0, narrowedSets 1, narrowedWithoutReason 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 3, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0 (TO-2's set and the three `AreEqual` calls each state their reason)

## P12 Critic verdict (M/L)

- Round 1 (fable, 2026-12-07): **weak**. No wrong result: every producer of `UnknownAsValue == true` on `>` / `<` it found is measured or unreachable, and `=` needs no check. Objections, all answered: (1) a non-nullable member of a left-joined entity also changes → U-6, P3, L-2; (2) U-5 understated the risk → 584 existing tests run, none changed; the baselines count stays with CI; (3) TO-2's provider set was measured on two providers → ten server configurations run; (4) U-1's third producer was cited wrong → U-1; (5) no mutation pinned `=` → its proposed one left `LeftJoinRemoval` green, so TO-4 gained an `==` arm; (6) TO-3 and TO-1 each lacked an operand order → arms added; (7) TO-1 named no mutation → named. Not re-attacked: the rewritten TO-1, TO-3, TO-4, U-1, U-6 and L-2. Its separate note, not this defect: the `IS NOT NULL` arm (`:3663`) returns from the whole loop, a missed optimization only.
- Round 2 (fable, 2026-12-07, A-1 and the rows rewritten after round 1): **weak**. Outside LikeClr the condition is master's; on a direct connection the option read here is the one `Reduce` uses; `_dataOptions` is set whenever `CorrectLeftJoins` runs. Objections, all answered: remote mismatch → D-1, L-3; U-7 named no DML target → U-7, keyed probe; TO-6's row assertion could not fail → exact expected rows; the uncast entity form had no test → TO-1 arm; TO-3 arm 2 had no mutation → recorded; the `UnknownAsValue` readers row assumed a kept LEFT JOIN is neutral → P7. UPDATE results are pinned by the join type (TO-6), not by a committed DML test. Not re-attacked: these last edits.
