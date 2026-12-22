---
area: CORE
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# CORE -- GitHub themes

## Open themes

- **Parameter naming and sizing** -- a generated parameter can claim the name of an explicitly named `DataParameter` first, which renames the explicit one (#6040, open). Earlier parameter work is merged or closed: #1628 (parameter size support, merged 2019-03-09) and #5493 (duplicate parameter optimization, closed unmerged 2026-10-17). The parameter-name normalization in #4146 (merged 2023-06-07) is the merged precedent on the naming side.

- **Query cache: raw SQL and captured-argument reuse** -- cached work built from raw SQL formats or closures is reused where it should be rebuilt: `CompiledQuery` keeps the first build's raw SQL format or closure arguments (#6045, open), and `[SqlQueryDependent]` values that are Equals-equal but render differently share one cache entry (#6059, open). The attribute's custom expression comparison came in #1467 (merged 2018-12-14). Open PR #6033 (not CORE-tagged in the index) caches command text for constant TAKE/SKIP, which widens the reuse path. Related merged PR: #6008 (merged 2026-10-19, skips raw SQL arguments the format never references).

- **CompiledQuery API surface gaps** -- `IgnoreFilters(filterKeys)` ignores every key when the keys are a `List<string>` (#6352, open), and the `IQueryExpressionInterceptor` Query / ExposedQuery stages are not applied to compiled queries (#6353, open). The raw SQL and closure-argument side of the same API is #6045 above. Earlier CompiledQuery fixes that landed: #5813 (merged 2026-08-25, interceptor support on custom IDataContext and a compiled query over ToList()) and #5844 (merged 2026-09-08, a compiled query composed with LoadWith losing parameter values).

- **SQL function and expression rendering** -- `Sql.*` helpers and operator rendering lose semantics on some providers. Bitwise NOT drops the parentheses around a compound operand (`~(a & b)` renders `~a & b`, #6340, open). `Sql.Stuff` returns the replacement text instead of NULL for a NULL input on AltStuff providers (#6414, open). `Sql.ZeroPad` truncates numbers longer than the width on Lpad-based providers and Sybase (#6416, open).

- **Value conversion and MappingSchema configuration** -- two open items. The default DateTime-to-string converter uses a 12-hour clock (22:30 becomes 10:30, #6387, open), and `MappingSchema` ConfigurationID ignores providers registered through `SetGenericConvertProvider` (#6395, open). Both sit in the conversion layer that merged PR #6442 (merged 2026-11-30) also touched. Below the three-item threshold; kept together because they share that layer.

- **DML shape: partial update, UPDATE `Set` overloads and insert options** -- partial update landed in #2186 (merged 2020-04-27). #2203 (merged 2020-05-01) and #2230 (merged 2020-05-30) resubmitted it, and #2230 describes itself as resubmitting a reverted PR for #2185. WIP inserts in #2231 closed unmerged on 2020-05-23. Multi-table insert landed in #2914 (merged 2021-04-08, fixes #2831). Open: draft #3798 adds `Set()` overloads for UPDATE, e.g. `t.Update(old => new T { A = 1, B = 2 })`. Closed unmerged: #1597 (skip specific column values on insert, closed 2019-02-08) and #4239 (`InsertWhenNotMatched` for a constant value, closed 2024-09-24).

## Resolved themes

- **TFM matrix and netstandard2.0 asset on modern runtimes** -- .NET 11 support landed with #5942 (drops net8/net9, merged 2026-11-12) and #5944 (raises C# to 15, enables runtime async on net11.0, merged 2026-11-12). The netstandard2.0 asset, which modern runtimes also load, had recognition and translation gaps. C# 14 span `Contains` rejected (#6067, closed 2026-11-14, fixed by #6074, merged 2026-11-14). `TrimStart()`/`TrimEnd()` no-arg and char overloads not translated (#6075, closed 2026-11-14, fixed by #6082, merged 2026-11-14). The SAP HANA .NET 8 client probe (#6076, closed 2026-11-25): the PR that carried its fix, #6083, was closed unmerged on 2026-11-25, so the index records no merged fix for #6076.

- **Query cache served stale SQL** -- nested `FromSqlScalar`/`FromSql`/`Sql.Expr` inside a query returned cached SQL for another shape (#6000, closed 2026-10-16; fixed by #6003, merged 2026-10-16). `Sql.Expr(FormattableString)` was rebuilt on every execution because the registered format was compared by reference (#5857, closed 2026-10-16). A cached-query mutation in the IN-to-EXISTS conversion corrupted later executions (fixed by #6007, merged 2026-10-13).

- **x86 .NET Framework hosts that unmask FP exceptions** -- JIT faults in provider code using NaN/Infinity constants (#6051, closed 2026-10-19), fixed by #6058 (merged 2026-10-19). A QueryCache crash on the same hosts was fixed by #6053 (merged 2026-10-15).

- **Type support additions (historical)** -- NodaTime support (#1432, closed 2020-08-08), `nvarchar(max)` AddScalarType (#1555, closed 2019-03-09), and `DATETIME(2)FROMPARTS` in MERGE (#3644, closed 2024-07-28). All closed; the only shared trait is the `area: types` label.

- **Value-to-text conversion** -- boxed values are converted to text with the invariant culture (#6442, merged 2026-11-30). Precedent for the converter-layer open items above.

- **Temp table API** -- temp-table creation and disposal changes, all merged: XML docs for the temp table API (#1147, merged 2018-05-13), a class constraint on `CreateTempTable` (#2407, merged 2020-08-14), `TempTable` DisposeAsync improvements for #2925 (#2935, merged 2021-04-08), and statement header and footer support for temp table creation (#5025, merged 2025-09-10).

- **DataContext and DataConnection lifecycle and configuration** -- connection ownership, disposal and configuration changes, all merged except #2924. Overriding DataConnection creation in DataContext (#2175, merged 2020-04-13, fixes #2146). Closing the connection through DataContext (#1896, merged 2019-10-02, fixes #1891). A virtualized `DataContext.Dispose` (#2860, merged 2021-03-02, fixes #2853). Releasing the connection on DataContext transaction disposal (#4471, merged 2024-04-06, fixes #4457). The DataContext constructor bug (#3592, merged 2022-05-31, fixes #3591). A `CommandTimeout` property on DataContext (#2051, merged 2020-01-25, fixes #2047). Connection and command unwrapping under RetryPolicy (#2343, merged 2020-07-13, fixes #2342). The opposite change, not releasing the connection on a persistent context (#2924), closed unmerged on 2021-04-05.

- **Async APIs, cancellation and transaction options** -- `BeginTransactionAsync` on DataConnection and DataContext (#1538, merged 2019-01-19). A ConfigureAwait option (#1784, merged 2019-07-04, fixes #1366). Cancellation tokens passed through DataContextTransaction to BeginTransactionAsync (#2096, merged 2020-02-29). `IAsyncDisposable` for DataContextTransaction (#3855, merged 2022-12-05). Task.Run and CancellationToken cleanup (#4577, merged 2024-07-18). The BeginTransaction behaviour documentation (#5061, merged 2025-08-01).

- **Public API compatibility and obsolescence** -- breaking changes and their repairs. Explicit breaking changes to the fluent configuration API (#3942, merged 2023-01-31). The old-style LoadWithAsTable API restored for backward compatibility (#2248, merged 2020-06-13). `SetFieldReaderExpression` added to restore compatibility (#5020, merged 2025-07-16). Long-obsoleted APIs removed (#4781, merged 2025-01-19).

- **Eager loading (LoadWith)** -- `ToString` on ILoadWithQueryable returns the base query SQL (#2337, merged 2020-07-09, fixes #2336). NRT annotations on eager load APIs (#3924, merged 2023-01-25, fixes #3910). Implicit eager-load transaction options for DataConnection and DataContext (#6456, merged 2026-11-26). The compiled-query LoadWith fix is #5844 above.

- **Extension hooks, tracing and per-call options** -- third-party query provider handling for common extensions (#1122, merged 2018-04-30). `OnTraceConnection` for tracing the DataContext's connection (#1131, merged 2018-05-05). The `OnEntityCreated` documentation (#2291, merged 2020-06-24, closes #2274). `UseOptions` / `UseMappingSchema` for temporary changes to IDataContext options with automatic restoration (#4861, merged 2025-07-08).

## Active discussions
- No active discussions.

## Singletons (below theme threshold)

- #6487 (build TPH descriptor graphs without ambient state, plus an explicit hierarchy-type resolver for descriptor callbacks, open). #6489 (recursive CTE nullability walk is ~N^M when columns reference each other across many recursive branches, open). #6549 (a predicate `[Sql.Extension]` over an aggregate is placed inside the GROUP BY subquery, open). #6571 (`dotnet pack` on Linux fails because Directory.Build.props references `Nuget/icon.png` while the folder is `NuGet`, open; the only earlier packaging change in the index is SourceLink, #1256, merged 2018-08-05).
- #6299 (explicit query batch API over QueryBatch: CreateQueryBatch, AddRequest, AddStreamRequest; merged 2026-12-15, part of #1404 per its summary, which closed 2026-12-15). It builds on #6111 (QueryBatch: several reads as one command, merged 2026-12-07).

## Stats
- Open issues: 11 (index-derived: area CORE tag)
- Closed issues: 3
- Open PRs: 1 (#3798 draft)
- Total PRs: 78 (66 merged, 11 closed unmerged, 1 open)
- Discussions: 0
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries cited: 80 (23 issues + 57 PRs + 0 discussions). 62 of them carry the CORE tag. 18 are cited for their subject and carry another area tag in the index (PRs #6033, #6003, #6008, #6058, #6074, #6082, #6083, #5942, #5944; issues #6040, #6045, #6059, #5857, #6000, #6051, #6067, #6075, #6076). The index tag is lossy, so they stay cited.
- CORE-tagged entries in the indexes: 92 (14 issues + 78 PRs).
- Fetched items reviewed for CORE membership: the 74 entries of `.build/.agents/r1207-newly-tagged-CORE.txt`. 43 are cited in themes, #5493 was already cited, and 30 routine fixes are counted in Stats only.
- Discussions were not re-read in this run; the count of 0 is carried from the previous file.
- Themes extracted: 17 (6 open, 11 resolved), plus one singleton group.
- Refresh 2026-12-18 (window from 2026-12-06): Corrected #6299 (merged 2026-12-15), #1404 (closed 2026-12-15), #6111 (merged 2026-12-07). Stats open PR count not touched, helper computes it.

</details>
