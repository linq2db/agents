# Work plan: feature-fix-fsharp-captured-query-record — F# rewrites skip everything but the raw query

**Tier:** S  ·  **Status:** approved  ·  **Approved-at:** 2026-12-26  ·  **Branch:** feature/fix-fsharp-captured-query-record
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`FSharpQueryExpressionInterceptor.ProcessExpression` rewrites F# constructs only at the `Query` stage. An F# construct that joins the tree later is never rewritten, and the query throws: `InvalidCastException` (`MethodCallExpression1` to `LambdaExpression`) for a nested lambda, "could not be converted to SQL" for a reordered record. Repro: hold `query { for c in children do select { Total = …; ChildID = …; ParentID = … } }` (record fields out of declaration order, or a lambda nested in the query that captures an outer range variable) in a variable and use that variable inside another query. `ToSqlQuery` doesn't throw, and its text silently lacks the sub-query. The same happens for an `[<ExpressionMethod>]` body, an association's `QueryExpressionMethod` and a query filter.

## P2 Success criteria

- SC-1 A captured query with a reordered record returns the expected rows on SQLite, ClickHouse and YDB (or the known correlated sub-query refusal)  → G-01
- SC-2 The same for a correlated lambda in a captured query, an expression method, an association query and a query filter, both filter forms  → G-01
- SC-3 A captured value and a value read by a filter are read again on every execution (0, 25, 0), so the rewrite doesn't freeze them in the query cache  → G-01
- SC-4 No existing F# test changes its result or SQL  → G-01, G-02
- SC-5 A function filter with thousands of conditions builds on a small stack, as on master, with the default number of thread hops (A-2; limits in P10)  → G-01
- SC-6 A captured chain of group joins used in a sub-query returns the expected rows; master can't translate it (A-2)  → G-01

## P6 Edit-points

- E-1 `Source/LinqToDB.FSharp/FSharpQueryExpressionInterceptor.fs:ProcessExpression` — runs the rewrite visitor at every stage instead of only `Query`
- E-2 `Tests/FSharp/RewriteStageTests.fs`, `Tests/FSharp/Tests.FSharp.fsproj` — new: one F# query per stage
- E-3 `Tests/Linq/Linq/FSharpTests.cs` — five tests over E-2 on every provider; A-2 adds `CapturedChainedGroupJoin` (every provider) and `CapturedChainedGroupJoinFollowedByInnerJoin` (SQLite, gated on #5794)
- E-4 `Source/LinqToDB.FSharp/FSharpQueryExpressionInterceptor.fs:FSharpRewriteVisitor` — A-2: inherits `LinqToDB.Internal.Expressions.ExpressionVisitorBase`, whose `Visit` has a stack guard, instead of the BCL `ExpressionVisitor`; the comment on `VisitExtension` follows. The visitor now also descends into Linq To DB's own nodes that `ExpressionVisitorBase` knows (`ChangeTypeExpression` and others), which `VisitExtension` skipped before
- E-5 `Tests/Linq/Exceptions/StackUseTests.cs` — A-2: `LargeOrQueryFilterInSmallStackThread`, a function filter with 1500 conditions built on a 128 KB stack

## P9 Verification gates

- G-01: pass, 2026-12-26, on `c6f6bb0e5` plus the diff — `FSharpTests.CapturedQueryWithReorderedRecord`, `CapturedQueryWithCorrelatedLambda`, `ExpressionMethodWithCorrelatedLambda`, `AssociationQueryWithCorrelatedLambda`, `QueryFilterWithCorrelatedLambda`: 36 cases red on master, all green with the fix (SQLite.MS, ClickHouse.Driver, YDB, direct and remote). The 12 skipped cases are two tests gated on #5790 and #5794 before this branch. `test-diff-sweep.ps1`: 6 chains and 3 nested chains, all F# `(query { … }).ToArray()` or short `Any` / `Where` predicates in the style of the neighbouring F# tests; 5 throws gates, the correlated sub-query attribute; every other count 0
  A-2, 2027-01-01, on `f71c8b2d8` (after the run only a comment changed; `test-diff-sweep.ps1 -Base origin/master` at `f71c8b2d8`: the counts in A-2) (Release, net10.0, SQLite.MS, direct and remote): `FSharpTests` and `StackUseTests.LargeOr*`: 222 total, 207 passed, 0 failed, 15 skipped. `LargeOrQueryFilterInSmallStackThread`: passes on master and with E-4, ends the test process without E-4. `CapturedChainedGroupJoin`: fails on master ("could not be converted to SQL"), passes here. The #5794 gate fails as it expects, and on master with an SQL error. Other providers and targets: pass, 2027-01-01, CI on `f71c8b2d8` (Azure `test-all` 28331, GitHub run 53147831205), every leg green; `CapturedChainedGroupJoin` ran on every provider, and ClickHouse and YDB refuse the sub-query as the test expects.
- G-02: pass, also for A-2, 2027-01-02, baselines tip `b4ba84e0e4b` after the CI run on `f71c8b2d8`: 478 files, all new, none changed. The 67 that A-2 adds are `CapturedChainedGroupJoin`, one per provider except ClickHouse and YDB, each with two `LEFT JOIN`s. Before A-2: pass, 2026-12-27 - full CI green; baselines [linq2db.baselines#2465](https://github.com/linq2db/linq2db.baselines/pull/2465) read: 424 files: five new tests, each a new file per provider; the 13 changed files are GroupByTests.Simple14 from #6708 on master
- G-03: n/a — no public member added or changed
- G-04: n/a — no public member added or changed
- G-05: pass, also for A-2 — Release build of `Tests/Linq` (net10.0) without warnings; the change uses no new API, other targets by CI
- G-06: pass — the diff touches only the lines of E-1..E-5
- G-07: pass — nothing under `Tests/Tests.Playground` changed
- G-09: pass — `code-reviewer`, 2026-12-26: no regression; answered in A-1. Review round 1 on `ce52a226d`, 2027-01-01: three findings, answered in A-2

## P10 Adjudicated

- Shapes that a stage exposes after the interceptor ran still throw as on master (probed on SQLite, one process per arm): an expression method or a captured query inside an association query or a query filter, and a calculated column with a nested lambda when the whole entity is selected. `AssociationHelper.cs:63` and `TableBuilder.cs:206` call the interceptor before the expose, `TableBuilder.cs:159` after it but exposes nothing again, and `ExpressionBuilder.Generation.cs:35` never calls it. A fix changes those stages for every interceptor, so it is the user's call. Stated in the PR text.
- A captured chained group join used as the source (`for r in q do`) gives the same SQL as before (SQLite, PostgreSQL and SQL Server dialects). Used in a sub-query (`q.Any(…)`, `q.Count(…)`) it fails on master with "could not be converted to SQL" and now returns the right rows; `CapturedChainedGroupJoin` covers it. One with a correlated inner sequence is refused like the direct query (#5790), measured on SQLite.
- A captured chain of group joins followed by a plain `join`, used in a sub-query, returns too few rows. Master fails there with an SQL error ("no such column"). The direct form and `for r in q do` already return too few rows on master. It is the defect of #5794, where the fix belongs; `CapturedChainedGroupJoinFollowedByInnerJoin` is gated on that issue, and the PR text names the shape.
- Deep trees: until A-2 this entry accepted that the rewrite visitor has no stack guard, "as on master". That was wrong. `Query{T}.cs:228` balances long `&&` / `||` chains before it calls the interceptor; for a function filter (`TableBuilder.cs:206-209`) and an association query (`AssociationHelper.cs:63-68`) they are balanced after the call. The interceptor saw the unbalanced condition and the process died of a stack overflow where master worked. Measured on SQLite, without and with E-4: a function filter with 1500 conditions on a 128 KB stack and with 8000 on 1.5 MB, an association query with 15000 on 128 KB. An association query with 4000 worked without the guard too, probably because the build had already moved to another thread's stack.
- Limits of E-4, both measured on a function filter: with `Configuration.TranslationThreadMaxHopCount = -1`, which its documentation describes as turning the protection off, 1500 conditions on a 128 KB stack still overflow; with the default of 5 hops, 60000 conditions throw `InsufficientExecutionStackException`. Master has no such limit in this step, because it balances iteratively; both runs on master were still going without a crash when stopped after 150 s. Accepted: the first is an explicit opt-out, the second can be caught and is far above any real filter. Balancing before the interceptor call would remove both, but it changes those stages in the core library for every interceptor.
- The nested `Visit` calls inside the `with _ -> None` handlers of the visitor can catch the hop-limit exception and walk the subtree again. The outer walk then throws it. Read from the code, not run.
- Descending into `ChangeTypeExpression` changes no result: an expression method whose body type differs from its declared type (`Nullable<int>` / `int`, `int64` / `int`, `seq` / `IQueryable`) and holds a correlated lambda returns the same rows with and without E-4 (SQLite).

## P11 Amendments

- A-1 (review of the diff, 2026-12-26) — P1 named an error that the tests never showed; corrected from the run on master. P10 lists the shapes that stay uncovered. class: every call of `IQueryExpressionInterceptor.ProcessExpression` and its order to `ExposeExpression`, listed in P10.
- A-2 (review round 1, 2027-01-01) — three findings. The rewrite visitor got a stack guard (E-4, E-5, SC-5), with its limits in P10. The join chain in a sub-query got a test (E-3, SC-6). The chain with a trailing `join` got a gated test, and its code is left to #5794. P10 corrected on all three.
  re-derives: P2 (SC-5, SC-6), P6 (E-3, E-4, E-5), P9 (G-01, G-02, G-05, G-09), P10. P7: none - a small plan has no P4, P5 or P7, and the searches are in the class line. E-4 avoids the mechanism of the finding, one frame of the program's stack per nested node, because `ExpressionVisitorBase.Visit` moves to another stack when the current one runs out; E-5 is the control that goes red without it.
  class: a stage that calls `ProcessExpression` before long conditions are balanced. Search: every call of the interceptor's `ProcessExpression` under `Source/LinqToDB` against `BinaryExpressionAggregatorVisitor` (`Query{T}.cs:228`, `ExposeExpressionVisitor.cs:1118`, the latter only with `compactBinary`). Query stage (`Query{T}.cs:240`) and lambda filter (`TableBuilder.cs:154`, `:159`): balanced before the call. Function filter (`TableBuilder.cs:206`) and association query (`AssociationHelper.cs:63`): balanced after it, fixed by E-4. Exposed query (`Query{T}.cs:152`, `:188`): a captured query arrives unbalanced, and E-4 covers the walk of this visitor. Calculated column: never calls the interceptor (first entry of P10).
  conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure*, *A new test in an existing fixture copies its sibling's capability idioms* applied (`CapturedChainedGroupJoin` has the correlated sub-query gate of its siblings; its providers beyond SQLite are checked by CI); `test-diff-sweep.ps1 -Base origin/master -Ref f71c8b2d8`: chains 8, nestedChains 4, narrowedSets 2, narrowedWithoutReason 0, issueCitedExclusions 0, issueCitedValues 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 6, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0

## P12 Critic rounds

### Round 1 — A-2 delta, 2027-01-01 — weak

- E-4 also changes what the visitor descends into; not recorded. Changed: E-4 and a P10 entry with the measurement on both versions.
- E-5's numbers were not measured. Changed: G-01 has the rerun (red without E-4, green with it and on master), Release, net10.0.
- "As on master" is false with hops turned off, and bounded otherwise. Changed: measured, SC-5 narrowed, P10 entry.
- The class line missed the exposed-query stage and described two others wrongly. Changed: the class line lists all seven calls.
- P9 was not updated. Changed: G-01, G-02, G-05, G-06, G-09.
- The hop-limit exception can be caught inside the visitor. Changed: P10 entry.
- The two comments on the gated test disagreed. Changed: the comment in `FSharpTests.cs`.
