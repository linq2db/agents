---
area: GLOBAL
kind: decision
sources: [git]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# QueryBatch and an explicit query-batch builder

## Context
Combined multi-statement execution (see 2026-combined-commands-dbbatch) existed for eager loads and DML but there was no way to ask for several independent reads to run as one command. Part of #1404.

## Decision
`e248f89` (#6111) added `QueryBatch`: several reads of one data context run as one command, with tuple overloads recognised as QueryBatch nodes when nested in a query or compiled. `b7df540` (#6299) added `db.CreateQueryBatch()` returning a `QueryBatchBuilder` (plus `AddRequest` / `AddStreamRequest` in the title) that collects reads from several call sites and runs them with Execute / ExecuteAsync as one `QueryBatch` call over a runtime-built ValueTuple. Parts are registered with `batch.Set(() => query, value => target = value)`, which replaced the earlier Add / Value shape.

## Why
The commit bodies state the gating rationale: combining is observable, not merely faster (a combined eager load runs inside an implicit read-consistency transaction, SQL shape changes, parameters share one scope, and with UseDbBatch the command takes a different ADO.NET path). Hence `LinqOptions.UseCombinedCommands` is off by default in 6.x and planned to default to true in 7. The builder docs state the set of parts is part of the cached query.

## Consequences
- A batch refuses parts whose selector creates a task (for example `items.ToListAsync()`), since such a part started a query outside the batch that nothing observed. Reading an existing task (variable, field, array element, compiled-query argument, `Task.CompletedTask`) is allowed. A cast that calls a user-defined conversion is refused.
- QueryBatch refuses query hints and gives First/Single LINQ semantics. Some providers (Sybase) refuse First in a batch.
- All values are read before the first setter runs: a failure before the setters leaves the batch retryable, a throwing setter ends the run.
- `QueryBatchResult<T>` and `Error_QueryBatch_NotExecuted` were dropped before release.
- Docs state "one command, not one round trip".

## Sources
- Commit `e248f89` -- Add QueryBatch: several reads as one command (#6111) (Svyatoslav Danyliv, 2026-12-07)
- Commit `b7df540` -- Explicit query batch: CreateQueryBatch / AddRequest / AddStreamRequest over QueryBatch (#6299) (Svyatoslav Danyliv, 2026-12-15)
