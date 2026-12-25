# Work plan: feature-fix-fsharp-captured-query-record — F# rewrites skip everything but the raw query

**Tier:** S  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** feature/fix-fsharp-captured-query-record
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`FSharpQueryExpressionInterceptor.ProcessExpression` rewrites F# constructs only at the `Query` stage. An F# construct that joins the tree later is never rewritten, and the query throws `must be reducible node` when it runs. Repro: hold `query { for c in children do select { Total = …; ChildID = …; ParentID = … } }` (record fields out of declaration order, or a lambda nested in the query that captures an outer range variable) in a variable and use that variable inside another query. `ToSqlQuery` doesn't throw, and its text silently lacks the sub-query. The same happens for an `[<ExpressionMethod>]` body, an association's `QueryExpressionMethod` and a query filter.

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

- G-01: — (pending: red on master and green with the fix, SQLite.MS, ClickHouse.Driver and YDB; queued)
- G-02: — (pending: baselines of the CI run)
- G-03: n/a — no public member added or changed
- G-04: n/a — no public member added or changed
- G-05: — (pending: CI builds every target; the change uses no new API)
- G-06: pass — the diff touches only the lines of E-1..E-3
- G-07: pass — nothing under `Tests/Tests.Playground` changed
