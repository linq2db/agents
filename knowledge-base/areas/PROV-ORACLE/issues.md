---
area: PROV-ORACLE
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# PROV-ORACLE -- GitHub themes

## Open themes

- **Bulk copy and LOB size** -- Oracle bulk copy keeps coming back to large values and missing batching. Open: #1880 (default OracleBulkCopy implementation), #2365 (CLOB failure), #2892 (array binding for CommandInfo/BulkCopy), #2960 (BulkCopy returning inserted IDs, now tagged GLOBAL in the index, still open, kept here). Related: #1918 (stream into Oracle BLOB). Discussion #5009 reports NCLOB values over 32767 chars failing in BulkCopy.
- **Stored procedure and collection parameters** -- Passing collections or PL/SQL-side values as parameters is still unsupported. Open: #1605 (array parameters in stored procedures, needs tests), #1645 (table value parameters for stored procedures), #3740 (PL/SQL function returning boolean with input parameters, PR linked).
- **Dialects, version targeting and identity DDL** -- Dialect selection per Oracle version and native identity DDL. Open: #1879 (Oracle 12+ dialect), #5425 (Oracle23SqlBuilder with updated flags, Oracle 23 table value constructors under investigation), #1010 (GUID as identity column). Open PRs: #4683 (more Oracle dialects), #5773 (native Oracle 12 identity DDL).
- **Functions, analytic and CTE support** -- Oracle-specific function and window/CTE gaps. Open: #1882 (Translate function), #2863 (analytic functions in GROUP BY queries), #3015 (UPDATE CTE support across providers, Oracle included), #4224 (LISTAGG / StringAggregate extension), #5851 (a constant WITHIN GROUP or Oracle KEEP (DENSE_RANK) sort key still reaches the server verbatim, tagged SQL-AST), #6401 (string.Join on Oracle and DB2 leaves arithmetic operands of || unparenthesized), #6573 (Oracle 11: a window function with `Take` and no `OrderBy` is computed after ROWNUM, over the limited rows). #6607 (draft PR, fixes #6322) reads the charset through TRIM, UPPER and LOWER when unifying VARCHAR2 and NVARCHAR2 operands on Oracle.
- **Boolean and date/time translation** -- Oracle has no boolean column type and its date arithmetic differs from other providers. Open: PR #3754 (add Oracle boolean type support), #5797 (DateTimeOffset difference measured on the local reading instead of the instant, Oracle and SQLite Classic), PR #5892 (closed unmerged; binds DateTimeOffset on SQLite Classic as invariant ISO text, and fixes #5797 and #3766), #5965 (sub-day date functions over DATE or low-precision operands fail, Oracle is one of the listed providers), #6147 (TIMESTAMP WITH TIME ZONE read as DateTimeOffset is one hour off in the repeated DST fall-back hour), #6499 (DateTime.TimeOfDay drops the fraction of a second and cannot be compared with a TimeSpan), #6500 (chained month, quarter and year shifts grow the SQL geometrically).
- **Row locking, temp tables and large-list filtering** -- Query hints and temp-table strategy for Oracle. Open: #5706 (FOR UPDATE row-locking hint API, PR #5811 closed with a reference to it), #5601 (prefer private temporary tables over global temporary tables for large-list filters). Open PR #6448 adds the same FOR UPDATE hint API. Discussion #5702 asks about FOR UPDATE.
- **Correlated subqueries on Oracle 11/12** -- Correlation bugs in column-position subqueries, UPDATE and grouped derived tables, after the #5413 and #6024 fixes. Open: #6175 (Oracle 12: a grouped aggregate translated into a correlated derived table returns the uncorrelated result for every group, without an error), #6241 (Oracle 11: UPDATE of a row from a DefaultIfEmpty subquery with a fallback writes NULL instead of the fallback value), #6536 (FirstOrDefault of a projection reading an outer source: the ROW_NUMBER LEFT JOIN references the outer table out of scope).
- **UPDATE row-setter and DefaultIfEmpty fallbacks** -- An UPDATE or a read whose source is a LEFT JOIN or a DefaultIfEmpty subquery loses the fallback value or treats the unmatched row as present. Open: #6421 (UPDATE over LEFT JOIN on a key stores NULL instead of the setter's fallback, on GetAlternativeUpdate providers), #6531 (closed 2026-12-13, UPDATE row-setter coalescing left dangling columns and skipped provider validation), #6534 (Access / Oracle 11: DefaultIfEmpty reads the constant row-exists marker of an unmatched row as present), #6241 (Oracle 11: UPDATE from a DefaultIfEmpty subquery writes NULL instead of the fallback value).
- **Regressions and CI** -- Upgrade regressions and Oracle CI parity. Open: #5360 (Oracle errors since upgrade to V6.2 from 5.x, needs tests).

## Resolved themes

- **Column-subquery validator over-rejects on Oracle** -- The Oracle query validator rejected valid column-position subqueries. #5413 (subquery in UPDATE, v6 regression) was fixed through PR #5500, which stops falling through to EXISTS when the validator over-rejects column-position scalar subqueries. #6024 (Oracle 11 rejects IS NOT NULL on a column subquery's own table as a parent reference) was fixed by PR #6027 (closed 2026-10-12, merged): source tracking in the query validator no longer treats a column subquery's own table as a parent, and correlation depth is counted through aggregates.
- **Analytic and boolean ORDER BY translation** -- Bad boolean translation in OVER (ORDER BY) was closed on 2026-09-09 as #2842. No closing PR was located in the index. Earlier boolean ORDER BY fix for databases without a boolean type: PR #2891.
- **Bulk copy SQL length limit** -- Issue #5825 requested a higher limit. PR #5827 and PR #5828 (closed 2026-09-09) raised it to 384KB and made it configurable.
- **Date differences** -- PR #5987 (closed 2026-10-09) fixes date differences regressed in 6.5.0 and translates date shifts on Oracle, SQLite, Firebird and YDB. #5436 (closed 2026-05-10) reported DateTimeOffset.Now translated into SQL that is incorrect on Oracle, no closing PR was located in the index.
- **DateTimeOffset time zones** -- PR #5913 (merged 2026-12-08) adds a way to read a value in a named zone (AT TIME ZONE) and makes DateTimeOffset answer time zones the way .NET does. Indexed under PROV-ORACLE; the PR text names no Oracle code path.
- **Correlated UPDATE and COALESCE** -- Issue #5413 was fixed through PRs #5486, #5500, #5507 and #5584 (correlated row-setter UPDATE and column-position scalar subqueries). COALESCE to NVL (PR #5443) was reverted by PR #5490.
- **Parameter creation** -- PR #5600 (closed 2026-08-03) moved parameter creation into the providers.
- **ODP.NET statement cache and CI legs** -- PR #5950 (closed 2026-09-21) disabled the ODP.NET statement cache and moved the Oracle legs to GitHub Actions. #5888 (closed 2026-10-24) pinned NUnit parallelism so the GitHub Actions Oracle legs match Azure. PR #5986 (merged 2026-10-02) fixed the local Oracle 12 setup script for cgroup v2 hosts.
- **Identity schema reading** -- PRs #2046 and #2124 added Oracle identity column support to the schema reader.
- **Pagination and APPLY on 12c+** -- PRs #2065 and #2087 added cross/outer apply and skip/take for Oracle 12c.

## Active discussions

- [config.json "include-tables" regex not working as expected](https://github.com/linq2db/linq2db/discussions/4505) -- [Q&A] Regex for include-tables in a config file does not match as expected.
- [Have you guys seen JOOQ?](https://github.com/linq2db/linq2db/discussions/4942) -- [Ideas] Question about the JOOQ project.
- [Oracle Data Type NCLOB - BulkCopy - more than 32767 chars](https://github.com/linq2db/linq2db/discussions/5009) -- [Q&A] NCLOB values over 32767 chars fail in BulkCopy.
- [FOR UPDATE in Oracle](https://github.com/linq2db/linq2db/discussions/5702) -- [Q&A] How to request FOR UPDATE row locking on Oracle.

## Stats
- Open issues: 27 (index-derived: area PROV-ORACLE tag)
- Closed issues: 144
- Open PRs: 6 (#3754 draft, #4683 draft, #5773 draft, #6448, #6518 draft, #6607 draft)
- Total PRs: 130 (110 merged, 14 closed unmerged, 6 open)
- Discussions: 9
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries scanned: 291 (171 issues + 111 PRs + 9 discussions)
- Themes extracted: 18
- Refresh 2026-12-18 (window from 2026-12-06): #5892 corrected to closed unmerged, with its description now taken from its title and excerpt; #6531 closed 2026-12-13. Added #6607 (draft PR, under Functions) and #5913 (resolved). No citation removed.

</details>
