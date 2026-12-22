---
area: PROV-DUCKDB
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: low
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# PROV-DUCKDB -- GitHub themes

## Open themes
- **Date/time parameter typing and Now translation** -- DuckDB binds untyped parameters, and `now()` returns `TIMESTAMP WITH TIME ZONE`, so mixing a `DateTime` parameter with `Sql.CurrentTimestamp` in one conditional can shift the stored value by the session's UTC offset. Open: [#5977](https://github.com/linq2db/linq2db/issues/5977). Same family as the Now-translation work in [#5518](https://github.com/linq2db/linq2db/pull/5518) (resolved below). Sub-day date functions also fail on the DuckDB server clock and on DATE / low-precision operands, the same bug class as ClickHouse, found on several providers: [#5965](https://github.com/linq2db/linq2db/issues/5965) (cross-provider, tagged SQL-AST). A DateTime parameter inside EXTRACT or + INTERVAL also fails to bind, the same untyped-parameter family: [#6484](https://github.com/linq2db/linq2db/issues/6484). A DateTime parameter compared with a date expression loses its time of day, and the query fails when the same parameter is also compared with a timestamp: [#6659](https://github.com/linq2db/linq2db/issues/6659).
- **Native reader gaps on the netstandard2.0 asset** -- the ns2.0 build registers DuckDB's date/time readers only under `SUPPORTS_DATEONLY`, so a modern runtime that loads the ns2.0 asset cannot read `TIMETZ` into `TimeSpan`. Open: [#6084](https://github.com/linq2db/linq2db/issues/6084). Two items on the TIMETZ / TimeSpan surface: [#6388](https://github.com/linq2db/linq2db/issues/6388) (TimeSpan mapped to TimeTZ silently wraps at 24 hours) is a value-mapping bug on the same type pair. The same TFM-gate pattern shows up in other providers' compatibility issues, which are not counted here.
- **Integer function overloads keep the fraction in SQL** -- the integer `Sql.Degrees` overloads translate to the engine's `DEGREES`, which returns a float on DuckDB and SQLite, so the fraction survives into a SQL comparison. Open: [#6072](https://github.com/linq2db/linq2db/issues/6072). Indexed under PROV-SQLITE and labelled `provider: duckdb`; cited here, not counted in Stats.
- **Decimal rounding with a precision on DuckDB** -- `Math.Round` and `Sql.RoundToEven` with a decimal precision fail on DuckDB in two shapes: a precision computed per row ([#6100](https://github.com/linq2db/linq2db/issues/6100)), and a constant precision on a large decimal that overflows or loses digits ([#6275](https://github.com/linq2db/linq2db/issues/6275)). Both are open; the fix will likely share one rounding translation path.
- **DistinctBy on DISTINCT ON providers (DuckDB and PostgreSQL)** -- DuckDB and PostgreSQL lower `DistinctBy` to `DISTINCT ON`, which makes row choice depend on the ordering that reaches it. Closed 2026-12-08: [#6192](https://github.com/linq2db/linq2db/issues/6192) (ordered and limited sequence returned wrong rows). Open: [#6223](https://github.com/linq2db/linq2db/issues/6223) (ordering lost across a LEFT JOIN grouped by the inner key). The fix is [#6197](https://github.com/linq2db/linq2db/pull/6197), merged 2026-12-08 (DistinctBy row choice after Take/Skip, joins and GroupBy). Earlier lowering work is in [#5630](https://github.com/linq2db/linq2db/pull/5630) (resolved below).
- **Literal typing on DuckDB** -- finite double literals are emitted untyped and parsed by DuckDB as DECIMAL, losing precision. Open: [#6389](https://github.com/linq2db/linq2db/issues/6389). Single open item so far; the time and interval literal side was fixed in [#6329](https://github.com/linq2db/linq2db/pull/6329) (resolved below), on the same literal path.
- **String parameter with a NUL character** -- a string written through a parameter is stored only up to its first NUL, with no error: [#6661](https://github.com/linq2db/linq2db/issues/6661). Single open item.
- **Invalid ORDER BY after GroupBy with a string aggregate** -- an ordering on a non-grouped column before `GroupBy`, with a string aggregate in the projection, stays on the grouped query, and DuckDB rejects the SQL. Open: [#6283](https://github.com/linq2db/linq2db/issues/6283). Single item.
- **Native BulkCopy value typing** -- on the default Appender path, an int member mapped to a BIGINT column is stored corrupted on every row, with no exception: [#6605](https://github.com/linq2db/linq2db/issues/6605). Open PR [#6646](https://github.com/linq2db/linq2db/pull/6646) converts numeric values to the table column type before appending.
- **Remote client on WASM loads provider assemblies** -- the client-side mapping schema for DuckDB (among PostgreSQL, MySqlConnector and ClickHouse) creates the provider adapter, which loads an ADO.NET assembly a WASM client cannot load. Open: [#6167](https://github.com/linq2db/linq2db/issues/6167) (REMOTE-CLIENT, cross-provider).
- **Outer-column reads in correlated subqueries** -- DuckDB refuses a window whose ORDER BY reads an outer column inside a correlated subquery: [#6687](https://github.com/linq2db/linq2db/issues/6687) (open). The LEFT JOIN variant, where DuckDB refuses an ON condition that reads an outer column, is fixed: [#6637](https://github.com/linq2db/linq2db/issues/6637) closed 2026-12-18 by PR [#6640](https://github.com/linq2db/linq2db/pull/6640), merged the same day.

## Resolved themes
- **Now and date translation regressions** -- the Now translation refactor (bare keywords replaced by function-call forms such as `now()` and `current_localtimestamp()`) broke the master build during the #5451 / #5467 merge race; fixed by [#5518](https://github.com/linq2db/linq2db/pull/5518) (merged 2026-05-10).
- **Provider bring-up and native loading** -- DuckDB provider added in [#5451](https://github.com/linq2db/linq2db/pull/5451) (merged 2026-05-10). The x86 native-load guard caught the wrong exception type, which failed both x86 Access jobs on the 6.4.0 release PR; fixed by [#5744](https://github.com/linq2db/linq2db/pull/5744) (merged 2026-08-05).
- **DISTINCT ON lowering for DistinctBy** -- PostgreSQL and DuckDB `DistinctBy` support via `DISTINCT ON` was added in [#5630](https://github.com/linq2db/linq2db/pull/5630) (merged 2026-06-24, closes #2075). The open row-choice follow-ups are under the DistinctBy theme above.
- **In-memory test databases for SQLite and DuckDB** -- the CI and test work that runs the DuckDB suite against an in-memory database and preloads it was split out in [#5698](https://github.com/linq2db/linq2db/pull/5698) (merged 2026-07-10) and [#5710](https://github.com/linq2db/linq2db/pull/5710) (merged 2026-07-13). Test infrastructure only, no provider behaviour change.
- **DECLARE type names in trace and baselines** -- DuckDB parameters printed an empty type in the trace `DECLARE` block (`DECLARE @p -- Int32`) because its builder had no type-name override; fixed with the SQLite and ClickHouse builders in [#6198](https://github.com/linq2db/linq2db/pull/6198) (merged 2026-11-10).
- **DuckDB.NET 1.5.6.1 and time/interval literals** -- the DuckDB.NET upgrade to 1.5.6.1 and the fixes for DuckDB time and interval literals, including `TimeOnly` sub-second fraction formatting, were merged in [#6329](https://github.com/linq2db/linq2db/pull/6329) (merged 2026-11-15). The DuckDB type-test cases that were disabled as provider bugs are re-enabled by the same PR.
- **Sql.Between operand typing** -- [#6438](https://github.com/linq2db/linq2db/pull/6438) (merged 2026-12-14) types Sql.Between and Sql.NotBetween operands the way >= and <= type theirs, so a bound beside a converted or declared-type column is written in the column's stored form. Indexed under PROV-DUCKDB; the PR text notes the same problem on master.

## Active discussions
- None in the PROV-DUCKDB area.

## Stats
- Open issues: 12 (index-derived: area PROV-DUCKDB tag)
- Closed issues: 1
- Open PRs: 1 (#6646)
- Total PRs: 8 (7 merged, 0 closed unmerged, 1 open)
- Discussions: 0
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries scanned: 3245 issues + 2699 PRs + 296 discussions. Filter: DuckDB keyword in title, summary, body excerpt, labels, linked files or area tag. Matches: 14 issues + 14 PRs + 1 discussion (the discussion is EXPR-TRANS, not counted).
- Themes extracted: 8 open, 6 resolved.
- Notes: refresh on 2026-11-11 over the 2026-10-21 to 2026-11-11 window. Kept all three prior open citations (#5977, #6084, #6072), all still open. Added open citations #6100, #6275, #6283, #6192, #6223, #6197, #6167 and #5965. Added resolved citations #5630, #5698, #5710 and #6198. Nothing moved from open to resolved. Not cited: #6200 (PROV-POSTGRES, labelled `provider: duckdb`, CONCAT_WS typing is a general PostgreSQL and DuckDB issue, not DuckDB-specific), #6218 (EXPR-TRANS, DistinctBy in Contains, no DuckDB reference), #5759 (interval members, DuckDB named only as one of four interval types), #5806 (closed, DuckDB only as an accepting provider). Stats count only items tagged PROV-DUCKDB.
- Refresh on 2026-12-06 over the 2026-11-11 to 2026-12-06 window: added open #6388, #6389 and #6484 (PROV-DUCKDB tagged) and resolved #6329 (PR, merged 2026-11-15). Re-checked every prior open citation against the index: all still open, none dropped. #6197 is open but indexed under GLOBAL, so it stays cited and is not counted in Stats. Stats: open issues 5 to 8, total PRs 3 to 4 (+#6329).
- Refresh 2026-12-18 (window from 2026-12-06): Corrected #6192 to closed and #6197 to merged (both 2026-12-08). Added #6438 (resolved), #6605 and #6646 (bulk copy), #6637, #6640 and #6687 (correlated subqueries), #6659 (DateTime parameter), #6661 (NUL in a string parameter). No citation removed.

</details>
