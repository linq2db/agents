---
area: PROV-CLICKHOUSE
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# PROV-CLICKHOUSE -- GitHub themes

## Open themes
- **Correlated subqueries** -- ClickHouse cannot run correlated subqueries, and linq2db's detection is still incomplete. #5590 (open) tracks the generic "could not be converted to SQL" and wrong-SQL cases for YDB and ClickHouse. The expression-position rejection landed in #5574 (merged 2026-06-04) and the join-hint work in #5555 (merged 2026-07-08). Gap remains for complex nested cases. #6557 (open) is a date difference against a correlated scalar subquery that nests casts until the stack guard fails. #6641 (open) is an UPDATE over a Distinct() query: the subquery is dropped from the ALTER TABLE UPDATE sent to the server, which rejects it with a syntax error instead of linq2db's Correlated UPDATE error.
- **Type system gaps** -- Array, JSON, tuple and decimal/date type mapping is not covered. #4898 (Array columns) and #4972 ("Unknown type: JSON") remain open; users work around via GetTypeMapping. #5171 (tuples in IN, tagged LINQ) is open. #5789 (Contains over a decimal column matches rows for a truncated probe value) is open. #5914 (DateTimeOffset writes a different day to Date/Date32 than to DateTime/DateTime64) is open. #6044 (attribute-built SQL from Sql.Ext, [Sql.Expression] and [Sql.Function] takes the mapping schema default type instead of the value's type; on ClickHouse an analytic MAX over a whole-second DateTime is typed DateTime64(7), so the DateTime64 coercion is skipped and the server refuses the query) was closed 2026-12-17. #6377 (BulkCopy parses IP strings with IPAddress.Parse, unlike the literal path; open) is the same kind of parse-path divergence. #6688 (open): on ClickHouse, Sql.Window.Lag and Lead over a nullable result type return 0 instead of NULL outside the window, because the argument is rendered as the bare non-Nullable column.
- **Date and time translations** -- Date translations emit SQL that contradicts the declared type, or call DateTime64-only functions on Date values. The 6.5.0 regression #5955 is closed; its fix #5959 is closed (see Resolved). Open: #5961 (three date translations declare a type that contradicts the emitted SQL; updated 2026-11-10) and #6117 (a TimeSpan constant is written as whole seconds, dropping its sub-second part; updated 2026-10-23). The same narrowing pattern shows in literal comparisons: #5997 (a DateTime literal compared with a coarser DateTime column loses its sub-second part on ClickHouse, open; tagged GLOBAL) and #6081 (a date column IN a list of datetime columns misses a match that == finds on SQLite and ClickHouse, open; indexed under PROV-SQLITE). Also open: #6371 (AddDays, AddHours and Sql.DateAdd drop the fractional part of the count), #6372 (TimeOfDay compared with a captured TimeSpan mixes ticks and INTERVAL SECOND) and #6378 (a DateTime or DateOnly constructed in a query uses makeDateTime, which is wrong outside 1970-2106).
- **Decimal typing and arithmetic** -- Decimal values take their type from a default rather than from the value or the column. #5789 (Contains over a decimal column matches rows for a truncated probe value, open) and #6089 (decimal division whose divisor is a missed LEFT JOIN row raises "Decimal convert overflow" on ClickHouse.Driver, open) share one cause family. #6064 (IN list beside an aggregate over a decimal column written at the mapping schema default scale) is closed and moved to Resolved. Open, same pattern: #6369 (a decimal literal beside a stored column is cut to the column's scale; shared with YDB), #6374 (a decimal quotient is cast to the dividend column's scale and loses digits) and #6376 (decimal division drops parentheses around a compound integer divisor). #6470 (a table cannot be created for an int member mapped to DataType.Decimal; open) is the DDL face of the same mapping gap.
- **Mixed numeric operand typing** -- An operand of one numeric type takes the type of the other operand or of a default, so values are rounded, truncated or rejected. #6526 (a fractional value beside a widened integer on the left takes the integer's type, so `x.Int * 0.5` yields 0; closed 2026-12-16), #6543 (a float or double column compared with or multiplied by an integer variable of another type throws "Unsupported Double/Float type mapping"; open) and #6373 (Math.Round AwayFromZero on double and float rounds midpoints to even; open).
- **Contains and string predicates** -- Contains translations diverge on null and on case folding. #6370 (a negated string Contains with a null value drops the WHERE clause; open; tagged ClickHouse and MySQL), #6375 (case-insensitive Contains folds only ASCII letters through positionCaseInsensitive; open) and #5789 (Contains over a decimal column matches rows for a truncated probe value; open) share the predicate-translation path.
- **CI test-run stability** -- #6327 (remote-context commands cancelled after about 19 s make random ClickHouse tests fail; open). Singleton, kept because it affects every remote-context run.
- **Octonica client vs newer ClickHouse servers** -- Octonica.ClickHouseClient breaks on server releases. ClickHouse 26.8.2.7 killed the native TCP session mid-run: #5845 dropped Octonica from the CI job, #5846 (closed, diagnostic) isolated it, and #5860 re-enabled it behind a server-side setting. #5962 fixed the CI leg on ClickHouse 26.9. No item is open; kept as a recurring risk: a server bump can break the Octonica leg again.
- **Schema and DDL** -- CREATE TABLE ignores some linq2db settings and engine choice. #4206 (CreateTable does not respect WithTableExpression) is open. Discussion #4441 (schema provider access levels) is open. Discussion #4402 (CREATE TABLE always in-memory, needs MergeTree engine) is closed. #6504 (ClickHouse 26.11 InsertWithOutput through INSERT ... RETURNING (SELECT ...); open) is the DML-output counterpart.
- **Lightweight DELETE** -- ClickHouse supports DELETE FROM for lightweight deletions, but linq2db uses ALTER TABLE DELETE. #4725 requests native syntax support (open).
- **netstandard2.0 asset on modern runtimes** -- A parameterised insert through ClickHouse.Driver fails on the netstandard2.0 build with an unbound parameter (#6086, open) and passes on net10.0. Other providers' netstandard2.0 reports are tracked under their own areas.

## Resolved themes
- **Octonica client library** -- The Octonica.ClickHouseClient NuGet package (v3.1.8) was incompatible with linq2db (broken in #5460, CI disabled). Updated to v4.1.4 and CI re-enabled in #5608 (merged 2026-06-12). #5845, #5846 and #5860 are closed; see the open Octonica theme.
- **ClickHouse.Driver rename and v1.0 support** -- ClickHouse.Client was renamed to ClickHouse.Driver (#5071, merged 2025-08-11). Driver update #5227 and v1.0 provider support #5401 merged 2026-01-06 and 2026-03-06.
- **IN/NOT IN null handling** -- Non-correlated NOT IN / IN emulation was not null-safe for providers without correlated-subquery support (ClickHouse, YDB). Fixed in #5582 (merged 2026-06-04).
- **Window functions (6.4.0 regression)** -- Multiple window functions in one query generated invalid ClickHouse SQL (#5867, worked in 6.3.0). Closed 2026-09-08; the index links no fix PR.
- **Table hints and FINAL** -- TableHint("FINAL") produced "mtFINAL" without a space (#5444), fixed by #5449 (merged 2026-05-07). Earlier FINAL-hint issue #5155 closed 2025-11-03 with linked PR #5163 closed.
- **CTE + let on ClickHouse** -- Invalid SQL with let plus CTE and a join (#5359) is fixed; regression test #5509 merged 2026-05-06.
- **Temp table inserts** -- Temp table creation broke after ClickHouse.Client 7.0.0 (#4389), fixed by #4393 (merged 2024-01-27). INSERT generated as DEFAULT VALUES SELECT in 6.0.0-rc3 (#5176) closed 2025-11-28.
- **Join hints** -- #5555 (merged 2026-07-08) adds ALL, ANY, SEMI, ANTI and ASOF strictness modifiers and the GLOBAL distribution modifier.
- **Remote context column attributes** -- On a remote context the server ignored configuration-scoped column attributes (#5966, closed 2026-10-09). The index links no fix PR.
- **Decimal IN list scale** -- An IN list beside an aggregate over a decimal column was written at the mapping schema default scale instead of the column's facets (#6064, closed; index date 2026-10-22). The index links no closing PR; #6122 (keep a computed IN operand's server precision, closed 2026-10-23) touches the same IN-operand path, but it is not verified as the fix.
- **6.5.0 datetime function regression** -- #5955 (closed; index date 2026-10-22) was fixed by #5959 (closed; index date 2026-10-23), which coerces date operands to DateTime64 before toUnixTimestamp64Milli and toUnixTimestamp64Nano. #6116 (closed 2026-10-23) extends the coercion to every epoch-function operand. Follow-up regression #6115 (.TimeOfDay on an undeclared DateTime column fails with Code 43, from #5959) is closed.
- **Trace DECLARE parameter type names** -- #6198 (PROV-SQLITE tagged; closed, index date 2026-11-10) names SQLite, DuckDB and ClickHouse parameter types in the trace DECLARE block.
- **Client options and connection** -- #5178 (option to specify HttpClient for ClickHouseProvider.ClickHouseDriver) closed 2025-11-15 with PR #5179 closed the same day. #5162 (connection does not honor the server-side default database) is closed with resolution external.
- **ClickHouse scaffold** -- #5088 (Linq2Db.Cli scaffold for ClickHouse) is closed; the index links no PR. The discussion #5089 is still open (see Active discussions).

## Active discussions
- [Wrap s3Cluster ClickHouse function calls](https://github.com/linq2db/linq2db/discussions/5668) -- [Q&A] TableFunction wrapper for ClickHouse s3Cluster remote table function calls; users need to call native s3Cluster() within INSERT INTO .. SELECT.
- [Force * in insert into select](https://github.com/linq2db/linq2db/discussions/5671) -- [Q&A] INSERT INTO .. SELECT from s3Cluster generates explicit columns instead of * (ClickHouse requires * for certain remote sources).
- [Schema Provider -- Access levels](https://github.com/linq2db/linq2db/discussions/4441) -- [General] Determining which system tables/databases need permission grants to make schema provider work.
- [Linq2Db.Cli scaffold for ClickHouse](https://github.com/linq2db/linq2db/discussions/5089) -- Scaffold support for ClickHouse in Linq2Db.Cli; open.

## Stats
- Open issues: 28 (index-derived: area PROV-CLICKHOUSE tag)
- Closed issues: 19
- Open PRs: 0
- Total PRs: 36 (32 merged, 4 closed unmerged, 0 open)
- Discussions: 4
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries scanned: 6243 (3245 issues + 2699 PRs + 296 discussions); ClickHouse candidates by area tag or content: 44 issues + 34 PRs + 4 discussions, plus content-cited #5997, #6081 and #5089. Stats count area-tagged entries only.
- Themes extracted: 25 (11 open + 14 resolved)
- Changed in this refresh: 16 new citations (#6327, #6369, #6370, #6371, #6372, #6373, #6374, #6375, #6376, #6377, #6378, #6470, #6504, #6526, #6543, #6557); #5914 was already cited. 3 new themes (Mixed numeric operand typing, Contains and string predicates, CI test-run stability). No open citation dropped (all still open in the index); no theme moved to resolved (no new item is closed).
- Dropped on purpose: #5169, #5965, #6167, #4671 (ClickHouse appears only in body or labels; cross-provider, not this area); #3816 (DistinctBy, unrelated); pre-2025 closed issues and PRs (#1796, #3778, #3954, #4066, #3859, #4558 and the 2022-2024 PR batch) carry no open theme and remain in the Stats counts.
- Refresh 2026-12-18 (window from 2026-12-06): Corrected #6044 to closed 2026-12-17 and #6526 to closed 2026-12-16; placed open #6641 under Correlated subqueries and open #6688 under Type system gaps (closest place, no nullable-type theme exists).

</details>
