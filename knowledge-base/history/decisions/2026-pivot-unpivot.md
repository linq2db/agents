---
area: GLOBAL
kind: decision
sources: [git]
confidence: medium
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# PIVOT / UNPIVOT operators with native and portable lowering

## Context
Issue #1475 requested Pivot and Unpivot LINQ operators.

## Decision
Commit `11da4ffd8` (#5708) added `LinqExtensions.Pivot` / `Unpivot` (`IPivotBuilder`, `UnpivotNulls`), `SqlPivotTable` / `SqlUnpivotTable` AST nodes, `PivotBuilder` / `UnpivotBuilder`, native emission in `BasicSqlBuilder`, and `LinqServiceSerializer` round-trip. Native PIVOT/UNPIVOT is emitted where `SqlProviderFlags` (`IsPivotSupported`, `IsMultiColumnPivotSupported`, `IsUnpivotSupported`, `IsMultiValueUnpivotSupported`) allow it (SQL Server, Oracle, DuckDB). Elsewhere Unpivot lowers to UNION ALL and Pivot to GROUP BY with conditional aggregation.

## Why
Per the commit body: portable lowering keeps the operators usable on providers without native support, in direct and remote contexts. SQL Server requires bracketed IN-list values, so `BuildPivotInValue` is virtual and overridden in `SqlServerSqlBuilder`. The v1 native path covers single-aggregate/single-FOR pivot and single-value unpivot, and more complex shapes lower to portable SQL.

## Consequences
- New public API and two new AST node types.
- Portable Pivot supports a composite key via a ValueTuple selector (up to 7 keys).
- Follow-up `833592d6b` (#6583) declares YDB and Firebird 2.5 limits for three PIVOT tests.

## Sources
- Commit `11da4ffd8` -- PIVOT / UNPIVOT support (#1475) (#5708) (MaceWindu, 2026-12-02)
- Commit `833592d6b` -- Tests: declare the YDB and Firebird 2.5 limits three PIVOT tests hit (#6583) (Svyatoslav Danyliv, 2026-12-03)
