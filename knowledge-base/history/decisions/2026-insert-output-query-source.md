---
area: GLOBAL
kind: decision
sources: [git]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# INSERT ... RETURNING output as a composable query source (PostgreSQL)

## Context
Part of #5717 (discussion #5679): the output of an INSERT could be materialised by InsertWithOutput but not used as a source of a further query.

## Decision
`219fa42` (#6133) added `LinqExtensions.InsertWithOutputQuery` (4 overloads mirroring InsertWithOutput) returning an IQueryable over the inserted rows. The insert is wrapped in AsCte and rendered as a top-level data-modifying CTE, `WITH t AS (INSERT ... RETURNING ...) SELECT/INSERT ... FROM t`, so insert and consumer run as one statement. `CteClause.DataModification` holds the `SqlInsertStatement`. `SqlProviderFlags.IsInsertOutputQuerySupported` is true for PostgreSQL only. Other providers throw `Error_OutputQuery_*` at build.

## Why
A new method name was used because every InsertWithOutput signature the issue proposed already exists with a different return type. The CTE form makes the insert run once however often the output is referenced.

## Consequences
- DB2, SQL Server and UPDATE/DELETE/MERGE sources are left for follow-up.
- A call that does not reach the final SQL throws instead of silently not inserting.
- Eager loading over a data-modifying CTE uses KeyedQuery and skips the implicit load transaction (it was disposed without commit and rolled the insert back).
- The outputExpression overloads were dropped. Remote contexts are not supported (NotSupported_Remote test).
- PostgreSQL below 18 needs CorrectOutputTables applied to the nested INSERT.

## Sources
- Commit `219fa42` -- Support INSERT ... RETURNING output as a composable query source (PostgreSQL) (#6133) (Svyatoslav Danyliv, 2026-12-08)
