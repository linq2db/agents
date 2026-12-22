---
area: SQL-PROVIDER
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# SQL-PROVIDER -- GitHub themes

## Open themes

- **Identifier quotation and escaping edge cases** -- Multiple providers lack proper identifier quotation logic, causing SQL errors when identifiers contain special characters. General issue (#1510, open) tracks cross-provider gaps; Access-specific issue (#3893, open) addresses backtick and reserved-character escaping per SQL/OLE DB standard. #6022 (open) extends the class: seven providers pass a name through verbatim when it already starts with their opening quote, and nine wrap a name without escaping an embedded closing quote. With identifier names taken as runtime strings this is an injection vector. #6023 (closed 2026-11-04) is the Sybase builder variant: `SybaseSqlBuilder.Convert` checks the builder own `Name` before reading `value[0]`, so an empty field name throws. PR #6039 (external, merged 2026-11-04) fixed the empty-name case with a regression test. Issues: #1510, #3893, #6022, #6023. PRs: #6039.

- **Operator precedence and SQL generation** -- SQL expression precedence table at `Source/LinqToDB/SqlQuery/Precedence.cs` is hardcoded and applied uniformly across all providers, but each SQL dialect defines its own operator precedence. Mismatch causes unnecessary brackets in generated SQL. TODO comment acknowledged but no prior tracking. #5527 (open) is the tracking issue. Draft PR #6427 (open, "Provider-driven SQL operator precedence", stacked on #6450) is the provider-specific precedence work in progress. Issues: #5527. PRs: #6427 (open).

- **Complete INSERT and UPSERT operations coverage** -- Epic issue (#2558, open) tracking design and incremental implementation of various INSERT forms including UPSERT, excluding bulk operations. Aims to translate merge API calls to provider-specific UPSERT variants (e.g., `INSERT ... ON DUPLICATE KEY UPDATE` for MySQL, `INSERT ... ON CONFLICT` for PostgreSQL, native MERGE for SQL Server). The extension point for INSERT SQL generation before the VALUES clause (#4973, closed 2025-07-08) was added by PR #4999 (merged 2025-07-08). Phase 1 of #5717 (PR #5982, closed without merge on 2026-10-24) was the change that targeted exposing `INSERT ... RETURNING` rows as a composable PostgreSQL source; #5717 itself is still open. Issues: #2558, #4973, #5717 (open). PRs: #4999, #5982 (closed unmerged).

- **DDL and schema management helper extensions** -- Three related requests, all open: table-existence detection (#506) seeks efficient check without full schema enumeration; comprehensive CreateTable type coverage (#749) needs test suite covering all supported column types per provider; convenience helpers (#1201) request ColumnExists/AddColumn fluent extensions replacing try-catch patterns. Issues: #506, #749, #1201.

- **Advanced SQL features (Regex)** -- Regex support (#698, open) needs translation of LINQ Regex.IsMatch to provider-specific regex operators (LIKE for SQLite, REGEXP for MySQL/PostgreSQL, REGEXP_LIKE for Oracle, etc.). An earlier WIP attempt (PR #720, "[WIP] implement regex") was closed unmerged on 2018-04-07. Issues: #698. PRs: #720 (closed unmerged).

- **Sql.Function attribute generics support** -- Feature request (#326, open) to allow provider-specific function overloads based on generic type parameters. Currently Sql.Function supports per-provider and per-TFM selection but not per-generic-instantiation, requiring users to create multiple concrete wrapper methods instead of one generic template. Related: #5953 (open) -- a `Sql.Property` name computed from a lambda parameter fails with an undiagnosed exception, which blocks the natural spelling for per-entry predicates. Issues: #326, #5953.

- **Date/time literal, cast and comparison typing** -- Date/time values reach SQL with the wrong type or precision on several providers. A literal compared with a coarser column loses its sub-second part (#5997, open). MySQL `CAST(x AS DATETIME)` ignores precision (#6049, open). A Sybase UNION of a `date` column with a `datetime` value truncates the datetime to midnight (#6050, open). SQL Server writes a literal beside a computed datetime as `DATETIME2FROMPARTS`, and a stored value read back then fails to match (#6078, open). SQLite and ClickHouse miss a match when a date column is compared IN a list of datetime columns (#6081, open). Text-to-date/time casts are wrong on SQLite and Informix and return no rows on YDB (#6071, open). Sybase raises on a DateTime built from NULL parts (#6088, open). ClickHouse epoch functions need DateTime64 operands; PR #5959 (merged 2026-10-22) coerces them. SQLite DateTimeOffset arithmetic that keeps offsets is PR #5931 (open). Earlier typing fixes: DATEDIFF return type on some databases (PR #5350, merged 2026-02-27) and default DDL generation for DataType.Date and precision-without-scale types (PR #5392, merged 2026-03-03). Issues: #5997, #6049, #6050, #6071, #6078, #6081, #6088. PRs: #5350, #5392, #5931 (open), #5959.

- **Decimal scale in literals and parameters** -- Decimal literals and parameters take the wrong scale. SqlCe compares a decimal literal at the other operand scale, so 1.004 matches a decimal(18,2) value of 1.00 where a parameter does not (#6062, open). YDB writes a decimal mapped with Precision but no Scale through a Decimal(P, 0) parameter, so fractional values fail on a parameterized write (#6063, open). A captured IN list beside an aggregate over a finer decimal column is written at the mapping schema default scale (#6064, closed 2026-10-22). The cause is the same in each: the scale comes from the schema default rather than the operand or the column. A precision/scale extraction helper that mishandled 0 values was fixed in PR #5387 (merged 2026-02-28). Issues: #6062, #6063, #6064. PRs: #5387.

- **DbDataType lost when expressions are rebuilt, serialized or typed by a default** -- The node DbDataType (DataType, length, precision, scale) is dropped in four places. A Transform-mode visitor that rebuilds a SqlBinaryExpression keeps only the CLR type, so a non-mandatory narrowing cast is folded away (#6056, open). LinqServiceSerializer sends binary and unary nodes with the CLR type only, so remote SQL differs from direct SQL and YDB can produce invalid SQL; fixed in PR #6057 (merged 2026-11-29; issue #6055 closed 2026-11-29). Attribute-built SQL takes the mapping schema default for the CLR type of the member (#6044, closed 2026-12-17; see also the attribute-built SQL theme below). IN values are typed through SUM and type-changing casts (#6079, closed 2026-12-17). Issues: #6044, #6055, #6056, #6079. PRs: #6057.

- **Query-cache SQL reuse with captured values** -- Cached SQL is replayed when a value that changes the text is not part of the cache key. A compiled query reuses its first build when a raw SQL format or closure argument changes (#6045, open). `[SqlQueryDependent]` values that are Equals-equal but render differently share one entry (#6059, open). A cached second execution of a grouped `MAX(CASE ... THEN string ...)` maps the column as byte[] (#6028, open). Queries with a constant TAKE/SKIP are rebuilt on every execution; PR #6033 (open) caches their command text. Earlier fixes on the same attribute: duplicate-expression detection for `[SqlQueryDependent]` (PR #903, merged 2017-11-05) and the Collate argument (PR #2872, merged 2021-03-05). The nested FromSql/Sql.Expr case is resolved (see Resolved themes). Issues: #6028, #6045, #6059. PRs: #903, #2872, #6033 (open).

- **Numeric function and conversion precision** -- Numeric values lose precision or are truncated during translation. YDB Math.Floor, Math.Ceiling and Math.Truncate over decimal go through Double and return the wrong integer for values with more than 15 to 17 significant digits (#6041, open). The integer Sql.Degrees overloads keep the fraction in SQL where the DEGREES function of the engine returns a float (#6072, open). A narrowing cast to int over a double, followed by a widening back, is dropped before SQL is built (#6070, open). YDB ROUND emulation that overflows the declared precision is fixed in PR #5943 (merged 2026-10-22). A decimal overload of Power was added earlier for #4528 (PR #4635, merged 2024-10-11). Issues: #6041, #6070, #6072. PRs: #4635, #5943.

- **Nullable comparisons and three-valued logic** -- Nullable operands change the result in SQL where C# keeps the row or value. A boolean member built from a nullable comparison and negated in a later filter dropped the rows where the compared value is NULL; PR #6121 (merged 2026-11-10) keeps them, and PR #6119 (closed unmerged 2026-10-23) carries the same title. A nullable equality ORed with another condition evaluates to UNKNOWN on DB2 when compared as a value (#6065, open). A nullable inline-array Contains converted to a string returns NULL where C# returns "False" (#6066, open). Open PR #6656 (keep a row's null check out of the window function beside it, fixes #6621): an IS NULL check overrode its siblings inside a window function, so COUNT(r.N1 == null ? 1 : null) OVER () became COUNT(NULL) OVER (). Issues: #6065, #6066. PRs: #6119 (closed unmerged), #6121, #6656 (open).

- **Attribute-built SQL argument and type handling** -- The Sql.FunctionAttribute, Sql.ExpressionAttribute and expression-parameter paths had argument mapping, nullability default and parameter handling defects. ArgIndices mapping by Sql.ExpressionAttribute was fixed in PR #4872 (merged 2025-03-15). IsNullable defaults for Sql.FunctionAttribute were fixed in PR #4911 (merged 2025-04-09). Parameter handling for custom function arguments was improved in PR #2870 (merged 2021-03-25). Attribute-built SQL still takes the mapping schema default type for the CLR type of the member rather than the type of the value (#6044, closed 2026-12-17). Open PR #6619 (a column's converter applied to an array parameter of a generic Sql.Extension, fixes #4562): the converter was not applied to the second array argument of Sql.Ext.PostgreSQL().Overlaps. Issues: #6044. PRs: #2870, #4872, #4911.

- **UPDATE statement shaping for providers without UPDATE FROM** -- UPDATE OUTPUT SQL generation (PR #3716, merged 2022-08-22) and the UPDATE transformation for providers that do not support UPDATE FROM (PR #5414, merged 2026-04-20) are the merged work. PR #6553 (merged 2026-12-13, "Lifted UPDATE setters: drop the dangling projection and validate the coalescing", fixes #6531) addresses two defects in moving an OUTER APPLY sub-query out of the UPDATE FROM and into a SET sub-query. Open since the last pass: #6639 (SQLite and PostgreSQL: an UPDATE row setter from a query with a non-key LEFT JOIN, beside a LEFT JOIN scalar setter, fails with "Table not found"), #6664 (Sql.Row naming one column twice fails in an UPDATE setter on SQLite and PostgreSQL), and open PR #6642 (keep UPDATE fallbacks over a LEFT JOIN and match keyless rows with NULL columns, fixes #6241 and #6421). DML RETURNING/OUTPUT as a query source is tracked under the INSERT and UPSERT theme (#5717, #5982). PRs: #3716, #5414, #6553, #6642 (open).

## Resolved themes

- **Provider customization barriers (mostly addressed)** -- Long-standing issue: ISqlBuilder and related builder classes were internal, blocking custom provider extensions. Made public via #58 (closed 2014-01-24), #144 (closed 2015-01-06), #156 (closed 2015-01-12), #347 (closed 2017-03-09), and PR #182 (merged 2015-03-11). A later refactoring PR (#4948, "Remove ISqlBuilder") is closed unmerged on 2026-05-10 per the index, so the index does not confirm that the ISqlBuilder interface was removed. Issues: #58, #144, #156, #347. PRs: #182, #4948 (closed unmerged).

- **Type mapping and conversion edge cases** -- Historical issues with TimeSpan/DateTimeOffset literal generation (#149, closed 2014-12-23), anonymous type filtering (#2769, closed 2021-01-16), string/nullable coercion (#2746, closed 2021-01-01), custom type mappings (#3821, closed 2022-11-20). Most resolved case-by-case via converter overrides or type-specific builder fixes. Issues: #149, #2769, #2746, #3821.

- **ASP.NET Core DI registration problems** -- Multiple context registration (#3527, closed 2022-05-27; #4077, closed 2023-04-20; #4326, closed 2024-01-31), scoped lifetime issues (#2507, closed 2020-10-06; #3623, closed 2022-06-23), and DataOptions type selection bugs (#5024, closed 2025-07-18; #5041, closed 2025-07-28). Fixed incrementally through RC cycles and preview versions, now stabilized. Fixed via PR #4406 (merged 2024-01-31). Issues: #2507, #3527, #3623, #4077, #4326, #5024, #5041. PRs: #4406.

- **Nested raw SQL in the query cache (stale SQL)** -- A FromSql, FromSqlScalar or Sql.Expr call nested in a query reused the first execution SQL, because the cache compared its raw-SQL argument structurally while the builder evaluated the format at build time. Fixed by PR #6003 (merged 2026-10-16), closing #6000 and #5857 (both closed 2026-10-16). Related fixes: PR #6007 (merged 2026-10-13) stops IN-to-EXISTS conversion from mutating the cached query, and PR #6008 (merged 2026-10-19) drops raw SQL arguments the format never references (Sybase rejected them). Issues: #5857, #6000. PRs: #6003, #6007, #6008.

- **Oracle 11 column-subquery validator false positive** -- The validator rejected `IS NOT NULL` on a column subquery own table as a parent reference, before any SQL was sent. Closed by #6024 (closed 2026-10-12) and fixed by PR #6027 (merged 2026-10-12). Issues: #6024. PRs: #6027.

- **PIVOT/UNPIVOT support** -- Feature request #1475 for native PIVOT/UNPIVOT. Closed 2026-12-02 with PR #5708 (merged 2026-12-02; the PR title references #1475). The PR adds `SelectDynamic`, `Pivot` and `Unpivot`, lowered to portable SQL on every provider; native PIVOT/UNPIVOT emission was measured on DuckDB, SQL Server 2017 and Oracle 23 and was not implemented in that PR. Issues: #1475. PRs: #5708.

- **Optimizer visitor rewrites that changed results** -- Fixes in the SQL expression and join optimizers, all merged: a disabled wrong optimization (PR #5074, merged 2025-08-06); a JoinsOptimizer crash on a left join to a grouping with a computed key (PR #5802, merged 2026-08-25); null folding in one traversal for single-predicate search conditions (PR #5909, merged 2026-09-12); a predicate used as a value reduced after its slot decides on the fold (PR #6201, merged 2026-10-31); a concat kept as written when no literal needs folding (PR #6136, merged 2026-11-04); and nested conditional simplification that could return the unnegated inner result (PR #6461, merged 2026-12-02). PRs: #5074, #5802, #5909, #6136, #6201, #6461.

## Active discussions
No active discussions in this area.

## Unclustered recent items
Not themed: below the three-item threshold or outside the recurring topics above. Listed so they stay visible.
- #6019 -- DB2 recursive CTE anchor double-casts a DateTime literal.
- #6031 -- SQLite DateTimeOffset columns read through GetDateTime; offset lost, MaxValue throws.
- #6032 -- Access: uncorrelated TOP 1 ORDER BY column subquery with nested correlated subquery returns per-row wrong values.
- #6034 -- Decorrelate apply joins over set operations.
- #6040 -- Explicitly named DataParameter is renamed when a generated parameter claims its name first.
- #6047 -- Access: GroupBy(...).Select(aggregate).Contains(value) puts the aggregate in WHERE.
- PR #5949 -- Gate PostgreSQL FILTER on the 9.5 dialect tier (merged 2026-10-26).
- PR #6333 -- Remove unreferenced LEFT JOINs from EXISTS subqueries (open; cites #2815).
- PR #6498 -- CharIndex / IndexOf with a start position: 0 for a missing match, NULL for a NULL argument (open draft, stacked on #6450).

## Stats
- Open issues: 14 (index-derived: area SQL-PROVIDER tag)
- Closed issues: 38
- Open PRs: 7 (#6033, #6333, #6427 draft, #6498 draft, #6619, #6642, #6656)
- Total PRs: 79 (57 merged, 15 closed unmerged, 7 open)
- Discussions: 0
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries scanned: 126 (50 issues + 76 PRs + 0 discussions, by area tag)
- Fetched items screened by content: 128 (63 issues + 65 PRs) from kb-refresh-fetch-issues.json and kb-refresh-fetch-prs.json
- Themes extracted: 21 (14 open + 7 resolved)
- Unclustered recent items: 9
- Refresh 2026-12-18 (window from 2026-12-06): Refresh 2026-12-18: #6044, #6079 closed 2026-12-17 and PR #6553 merged 2026-12-13 corrected, 6 delta items placed (UPDATE setters, attribute-built SQL, nullable comparisons).

</details>
