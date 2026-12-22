---
area: PROV-SQLITE
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# PROV-SQLITE -- GitHub themes

## Open themes

- **DateTime/duration arithmetic** -- SQLite cannot translate DateTime/DateTimeOffset addition or subtraction of an explicitly declared duration. Open issue #5930 (nullable DateTime minus TimeSpan throws LinqToDBException in 6.5.0); the fix is open PR #5931 (translates declared-duration arithmetic incl. nullable operands, predicates and remote queries; preserves DateTimeOffset offsets through duration arithmetic and Sql.DateAdd/AddX; title now also covers invariant parameters, updated 2026-11-10). Same area as earlier date bugs: #998 (DateAdd with table data), #1688 with PRs #1689 and #1691 (DateDiff / AddDate), #4904 (DateTime.MaxValue comparison), #2346 and #4038 (Ticks/Int64 wrapping). DateTimeOffset difference measured on the local reading rather than the instant: #5797 (names Oracle and SQLite Classic; area tag EXPR-TRANS), with PR #5892 closed unmerged (GLOBAL tag; it proposed the cross-provider fix, its index title is about binding DateTimeOffset as invariant ISO text). New: #6407 (AddMonths/AddYears roll past month end, so Jan 31 + 1 month gives Mar 3), #6408 (date + TimeSpan is rendered as a plain + between date and span text) and #6410 (TimeSpan/TimeOnly comparisons cast to Time and compare only the hour).
- **DateTimeOffset storage, reads and DateTime() wrapping** -- several open items show DateTime/DateTimeOffset values going wrong around the SQLite DATETIME() wrapper and the read path: #1855 (DateTimeOffset queries generate incorrect SQL), #2432 (linq2db.SQLite.MS problems caused by wrapping values in DateTime()), #6031 (DateTimeOffset columns read through GetDateTime, offset lost, MaxValue throws), #2107 (BulkInsert does not set UTC), #6071 (text to date/time casts return wrong results on SQLite, Informix and return no rows on YDB), #6081 (a date column IN a list of datetime columns misses a match that == finds), #6409 (DateTimeOffset Contains on a captured list misses rows, literal is .fff, parameter is not). Related: #3766 (DateTimeOffset primary key) and the DateTimeOffset arithmetic in PR #5931. **Sub-millisecond ticks are still truncated**: DateTime/DateTimeOffset render with `.fff`, so values lose sub-ms ticks on write, and rows stored at full precision (e.g. by Microsoft.Data.Sqlite) misclassify in comparisons, because strftime rounds while `.fff` truncates. PR #5682 proposed appending sub-ms digits. It was closed unmerged on 2026-07-13: maintainers asked for an upfront design covering #1855, #2107, #2432 and #3766, and for a permanent opt-in provider option with `.fff` staying the default, because the change alters stored text and breaks matching against existing rows.
- **DateTimeOffset as primary key** -- single open item #3766 (SQLite.Classic with DateTimeOffset primary key). No open PR; also cited in the DateTimeOffset storage theme above.
- **Microsoft.Data.Sqlite (SQLite.MS) provider runtime** -- problems specific to the Microsoft.Data.Sqlite provider: #4446 (AOT: Method not found for SqliteConnection.ClearAllPools), #6028 (grouped MAX(CASE ... THEN string ELSE NULL END) throws String -> Byte[] on the second, cached execution), #6204 (AutoDetect ignores the DbConnection type and picks SQLite.Classic for a Microsoft.Data.Sqlite connection), plus the SQLite.MS items #2432 and #6031 cited in the DateTimeOffset theme.
- **Join, apply and table-valued function gaps** -- SQL features SQLite lacks, which linq2db has to emulate or cannot yet translate: #1224 (emulate FULL OUTER JOIN for databases without it), #4988 ([SQLite] add apply translation), #5396 (emulate Lateral/Apply join support for SQLite or other providers), #3408 (json_each / json_tree table-valued functions), #6224 (nullable association with Take(1) and an outer-keyed LEFT JOIN fails with "no such column").
- **Numeric affinity and integer arithmetic** -- SQLite type affinity leaks into arithmetic and mapping: #5611 (decimal division renders as integer division because CAST(x AS Decimal) keeps NUMERIC affinity; open draft PR #6450 carries the integer division, signed bitwise and SQLite decimal division value fixes on the #5611 branch), #6072 (integer Sql.Degrees overloads keep the fraction in SQL where the engine DEGREES returns a float; also DuckDB), #3899 (SQLite unsigned integers mapping), #5973 (ulong.MaxValue literal fails on SQLite, SQL Server, Sybase and Firebird; cross-provider, MAPPING tag). New: #6406 (SQLite.MS Math.Floor returns one less for negative whole numbers). #6663 (SQLite Math.Round of a double just below a midpoint rounds up, so 0.49999999999999994 gives 1).
- **Metadata loading and configuration** -- open Q&A on this surface: discussion #3126 (relative path for LoadSQLiteMetadata) and #4985 (PRAGMA table functions joined with sqlite_master). Removing the PreLoadSQLite_BaseDirectory setting (#5906) closed 2026-10-28; see Resolved.
- **Dynamic columns through FromQuery** -- single open item #2953: dynamic column mappings are not applied to results of IDataContext.FromQuery(...). Singleton.
- **Literal and string function rendering** -- SQL literals and string functions that render differently from the same value passed as a parameter, or that SQLite evaluates unexpectedly: #6405 (Sql.ZeroPad puts a parameter or column width inside a string literal, SQLite and SQL Server), #6412 (Sql.CharIndex with an empty substring returns 1 in SQL but 0 on the client, SQLite and DuckDB), #6424 (float literals are written with 9 digits and differ from the same float as a parameter), #6428 (a string literal containing \0 is rendered as a + chain, which SQLite evaluates as a number).
- **Skip, Take and ORDER BY in DML and CTE bodies** -- Skip and Take handling in DELETE, UPDATE and INSERT statements and in CTE bodies: #6411 (Skip without Take is silently dropped from DELETE, INSERT...SELECT and CTE bodies, on SQLite, YDB, Access and Sybase), #6419 (Take and Skip are lost when Delete() rewrites a joined query into a correlated EXISTS), #6602 (open PR by dirtyvanity: drop ORDER BY from unlimited UPDATE on SQLite).
- **Guid read on SQLite** -- #6519 (F# Guid option column fails to read a blob-stored Guid on SQLite with "Unrecognized Guid format"). Singleton; the Guid mapping resolved theme below covers the earlier fixes.
- **Tooling and test items tagged to this area** -- the area tag is lossy here and these are not SQLite provider code: #6348 (flaky test CombinedRenderHoldsChildMonitors, where the sequential run completes while the combined one is parked), #6367 (CLI query read-only SQL guard misreads where SQLite and DuckDB comments end).

## Resolved themes

- **DateTime/DateTimeOffset in SQLite** -- closed #378, #338, #998, #2346, #4038, #4904; DateDiff/AddDate via #1688 with PRs #1689 and #1691; PR #5987 (merged 2026-10-09) fixed date differences regressed in 6.5.0 and translates date shifts on SQLite, Firebird, Oracle and YDB. Sub-millisecond tick rendering is NOT fixed: PR #5682 was closed unmerged, see the open DateTimeOffset storage theme.
- **Schema/Scaffolding** -- closed #784, #930, #934, #1269, #2099, #3330, #4117 (Schema API for Microsoft.Data.Sqlite), #4449, #4736, #4802 (0 tables read via the Microsoft provider). Fixes: PR #5117 (primary key detection, fixes #5014), PR #5122 (pragma-based metadata queries) and PR #5606 (deterministic table/view ordering in the schema provider, closed 2026-06-14).
- **Metadata loading and configuration** -- #5906 (investigate removing the PreLoadSQLite_BaseDirectory setting) closed 2026-10-28; PR #6160 (remove redundant PreLoadSQLite_BaseDirectory assignments) merged 2026-10-28.
- **SQL precedence in string.Join** -- #5984 closed 2026-11-05, fixed by PR #6146 (merged 2026-11-05; parenthesizes arithmetic operands of the concatenation operator). Precedence test coverage across all providers is tracked in open #6243.
- **Guid mapping** -- closed #159, #1878, #4295, #4808; PRs #3580 (Guid mapping fix) and #5380 (do not type Guid values explicitly). Discussions #4296 and #4500 closed.
- **Type mapping and conversion** -- closed #1279 (char mapping), #1960 (CreateTable SQL type), #2354 (double.MaxValue rounding), #3129 (decimal separator on read-back), #3067 (custom type over byte array); PRs #925 and #1291 (char parameters on Microsoft.Data.Sqlite).
- **Bulk operations** -- closed #330, #2844 (inefficient bulk update SQL from in-memory collection), #5282 (InsertWithIdentity returns incorrect value).
- **Connection, packaging and runtime** -- closed #21, #512, #199, #374, #261, #346, #1493, #4170 (Xamarin/Android DllNotFound), #4512 (Interop.dll delete on multi-targeting); PRs #502 (System.Data.Sqlite on Mono), #1253 (linq2db.sqlite.ms NuGet), #5636 and #5638 (Release build CVE suppression).
- **Compiled queries and interceptors** -- closed #4365 (CompiledQuery did not call IEntityServiceInterceptor.EntityCreated).
- **Query generation** -- PR #5146 (SQLite alias naming issue), closed 2026-10-02. #6102 (zero-column VALUES source rendered an empty select list, SELECT WHERE 1 = 0), closed 2026-12-01; the index records no closing PR.
- **Test infrastructure** -- PR #5698 (SQLite and DuckDB tests against in-memory databases), PR #5634 (isolate and restore tests that mutate the global Common.Convert converter), PR #6135 (merged 2026-10-29; gates TestNullConfiguration tests on SQLite.Classic). #6164 (SQLite #2107 DateTimeRoundtrip_*Utc test gates fail on non-UTC hosts) closed 2026-11-24 by PR #6434 (merged 2026-11-24, keeps the gates valid on non-UTC hosts).
- **Trace output** -- PR #6198 (merged 2026-11-10) names SQLite, DuckDB and ClickHouse parameter types in the trace DECLARE block.

## Active discussions
- [How to use relative path for LoadSQLiteMetadata?](https://github.com/linq2db/linq2db/discussions/3126) -- [Q&A] Path resolution for LoadSQLiteMetadata relative to project directory.
- [SQLite PRAGMA functions JOIN with sqlite_master](https://github.com/linq2db/linq2db/discussions/4985) -- [Q&A] Joining PRAGMA result sets (e.g. pragma_table_info) with sqlite_master for schema introspection.
- [Howto limit to limit characters number in a SQLite text column](https://github.com/linq2db/linq2db/discussions/5120) -- [Q&A] TEXT length constraints; SQLite ignores DbType annotations.

## Stats
- Open issues: 35 (index-derived: area PROV-SQLITE tag)
- Closed issues: 83
- Open PRs: 3 (#5931, #6450 draft, #6602)
- Total PRs: 55 (46 merged, 6 closed unmerged, 3 open)
- Discussions: 12
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries scanned: 170 (117 issues + 41 PRs + 12 discussions)
- Themes extracted: 24 (12 open, 12 resolved)
- Refresh 2026-12-18 (window from 2026-12-06): Corrected #5892 from open to closed unmerged (no close date in the inputs); placed delta items #6663 in numeric affinity theme; #6071 and #6602 already cited, kept.

</details>
