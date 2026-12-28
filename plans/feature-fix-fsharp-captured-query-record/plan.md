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

## P6 Edit-points

- E-1 `Source/LinqToDB.FSharp/FSharpQueryExpressionInterceptor.fs:ProcessExpression` — runs the rewrite visitor at every stage instead of only `Query`
- E-2 `Tests/FSharp/RewriteStageTests.fs`, `Tests/FSharp/Tests.FSharp.fsproj` — new: one F# query per stage
- E-3 `Tests/Linq/Linq/FSharpTests.cs` — five tests over E-2 on every provider

## P9 Verification gates

- G-01: pass, 2026-12-26, on `c6f6bb0e5` plus the diff — `FSharpTests.CapturedQueryWithReorderedRecord`, `CapturedQueryWithCorrelatedLambda`, `ExpressionMethodWithCorrelatedLambda`, `AssociationQueryWithCorrelatedLambda`, `QueryFilterWithCorrelatedLambda`: 36 cases red on master, all green with the fix (SQLite.MS, ClickHouse.Driver, YDB, direct and remote). The 12 skipped cases are two tests gated on #5790 and #5794 before this branch. `test-diff-sweep.ps1`: 6 chains and 3 nested chains, all F# `(query { … }).ToArray()` or short `Any` / `Where` predicates in the style of the neighbouring F# tests; 5 throws gates, the correlated sub-query attribute; every other count 0
- G-02: pass, 2026-12-27 - full CI green; baselines [linq2db.baselines#2465](https://github.com/linq2db/linq2db.baselines/pull/2465) read: 424 files: five new tests, each a new file per provider; the 13 changed files are GroupByTests.Simple14 from #6708 on master
- G-03: n/a — no public member added or changed
- G-04: n/a — no public member added or changed
- G-05: pass — Release build of `Tests/Linq` (net10.0) without warnings; the change uses no new API, other targets by CI
- G-06: pass — the diff touches only the lines of E-1..E-3
- G-07: pass — nothing under `Tests/Tests.Playground` changed
- G-09: pass — `code-reviewer`, 2026-12-26: no regression; answered in A-1

## P10 Adjudicated

- Shapes that a stage exposes after the interceptor ran still throw as on master (probed on SQLite, one process per arm): an expression method or a captured query inside an association query or a query filter, and a calculated column with a nested lambda when the whole entity is selected. `AssociationHelper.cs:63` and `TableBuilder.cs:206` call the interceptor before the expose, `TableBuilder.cs:159` after it but exposes nothing again, and `ExpressionBuilder.Generation.cs:35` never calls it. A fix changes those stages for every interceptor, so it is the user's call. Stated in the PR text.
- A captured chained group join gives the same SQL as before (SQLite, PostgreSQL and SQL Server dialects). One with a correlated inner sequence is expected to be refused like the direct query (#5790); not probed.
- The rewrite visitor has no guard for very deep trees. That holds for the query stage on master too.

## P11 Amendments

- A-1 (review of the diff, 2026-12-26) — P1 named an error that the tests never showed; corrected from the run on master. P10 lists the shapes that stay uncovered. class: every call of `IQueryExpressionInterceptor.ProcessExpression` and its order to `ExposeExpression`, listed in P10.
