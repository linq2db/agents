---
area: PROV-YDB
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: high
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# PROV-YDB -- GitHub themes

## Open themes
- **YDB type system strictness** -- YDB's strict type semantics surface gaps in linq2db's type inference and code generation. Decimal facet mismatches in COALESCE/CAST/arithmetic (#5591, open), SDK decimal unpacking overflow (#5592, open, upstream Ydb.Sdk), null parameters lacking a concrete type (#5594, open), and non-nullable string expressions inferred nullable on output (#5595, open). The same decimal-facet class recurs in newer shapes: Math.Floor/Ceiling/Truncate computed through Double lose digits (#6041, open), and a decimal mapped with Precision but no Scale is bound as Decimal(P, 0) and rejects fractional values (#6063, open). The captured IN list beside an aggregate written at the schema's default scale (#6064, cross-area PROV-CLICKHOUSE, closed 2026-10-22) and the ROUND emulation overflow (#5943, merged 2026-10-22) are both closed or merged and sit under resolved. The same scale-cutting class appears on ClickHouse, where a decimal literal beside a stored column is cut to the column's scale (#6369, open, cross-area PROV-CLICKHOUSE).

- **Date, time and interval conversions** -- Timestamp--Date and Interval--Int64 conversions are missing on YDB and surface in merge-types round-trips (#5593, open). Native interval columns need TimeSpan members and comparisons (#5759, open, cross-area SQL-AST). Date-shift translation for YDB landed in #5987 (merged 2026-10-09, cross-area PROV-ORACLE; see resolved). A text-to-date/time cast returns no rows on YDB and is wrong on SQLite and Informix (#6071, open, cross-area labels; index area PROV-SQLITE). A DateTimeOffset or Kind = Local DateTime mapped to Date, Date32 or DateTz renders as a literal for a different day than the provider's parameter for the same value; the parameter path converts to UTC before taking the day (#6368, open).

- **SQL ordering and optimizer scope** -- Three separate issues affect query shape. A CTE's inner ORDER BY is not preserved in the outer SELECT (#5596, open), which breaks result ordering. A DDL-only [PrimaryKey], added only to satisfy YDB's mandatory-PK DDL requirement, is treated as a unique key by the optimizer (#5597, open), which silently drops projected columns on GROUP BY. A grouped query ordered by its key, with that key projected only inside an expression, renders ORDER BY on a column missing from the select list, which YDB rejects (#6503, open).

- **Unsupported correlated subqueries** -- For providers that cannot run correlated subqueries (YDB and ClickHouse), linq2db does not reliably detect and reject them, which surfaces as a generic "could not be converted to SQL" error or as wrong SQL (#5590, open, cross-area PROV-CLICKHOUSE). Merged #5574 (merged 2026-06-04, cross-area SQL-AST) covers the expression-position case. #5590 stays open for the general detection gap. The same generic refusal hides the provider's reason when the refused construct sits in a projection filtered through AsSubQuery(): on YDB, a LAG with a default argument reports only the comparison as unconvertible (#6080, open, cross-area LINQ).

- **Schema reads and DDL generation** -- One undescribable object fails the entire YDB schema read (flaky SchemeError) (#5745, open). Identifiers that match YQL type keywords are not quoted, which produces invalid DDL (#5749, open).

- **Schema read race** -- Reading the YDB schema while another connection drops tables could fail with SchemeError. #5763 (merged 2026-11-06) bumps Ydb.Sdk to 0.38.0 and skips tables dropped between the table listing and the per-table describe. The undescribable-object failure stays open in #5745 (open), so this theme stays open until #5745 closes.

- **LEFT JOIN predicate placement** -- With SqlProviderFlags.IsComplexJoinConditionSupported = false (YDB), SelectQueryOptimizerVisitor.MoveJoinConditionsToWhere moves a LEFT JOIN ON predicate that reads only the outer side into WHERE, which drops outer rows. A discriminator that an association declared on a derived TPH type adds to the ON clause triggers it (#6148, open). Fix attempt #6157 was closed unmerged on 2026-11-05. PR #6257 (cross-area GLOBAL, merged 2026-11-30) refs #6148 and does not fix it; it keeps outer-dependent predicates in ON when complex join conditions are unsupported.

- **NULL semantics** -- NULL is mishandled on YDB in three shapes. An untyped null parameter is rejected (#5594, open). Sql.Substring and Sql.Left with a NULL length probably return the rest of the string instead of NULL, and Sql.Stuff may share it (#6262, open, not yet verified). A cached direct query keeps the NULL check on a System.Data.Linq.Binary comparison that the remote (.LinqService) context drops (#6202, open).

- **Reader and transaction lifecycle** -- On YDB, an exception thrown while rows are materialized inside a transaction does not reach the caller. Closing the reader then throws YdbDataReader was closed during transaction, which hides the original error (#6289, open). Single item so far.

## Resolved themes
- **F# record-copy update behavior** -- F# { record with ... } emitted every column including the PK, which YDB rejects. Resolved: #5598 (closed 2026-06-27) via PR #5627 (merged 2026-06-27) sets only the changed columns.
- **Provider bring-up and test enablement** -- The experimental YDB provider landed in stages: preview (#5218, merged 2025-12-04, from the #4954 split (closed unmerged 2026-06-07), with #5129 (closed unmerged 2025-09-13), #5136 (merged 2025-11-11), #5137, #5138, #5139 and #5141 (all merged 2025-10-02) and #5140 (merged 2025-10-14)), then the schema API, NuGet bump and test enablement in #5564 (merged 2026-06-15).
- **Test-suite stability on YDB** -- Keyless local test tables fixed by #5583 (merged 2026-06-05) and #5589 (merged 2026-06-08), with PKs added and a deterministic Issue5549 baseline. TakeSkipJoin gated for the YDB 26.1.1.20 optimizer regression (#5705, merged 2026-07-10). In-memory PDisks cut YDB test time by about 42% (#5756, merged 2026-08-11). Merged UpdateOptimisticWithRefresh (#5643, merged 2026-08-30, fixes #4194, closed 2026-08-30) is tagged to this area. The table-dropped schema test is excluded from baselines because its statement order varies per run (#6259, cross-area TESTS-INFRA, merged 2026-11-06).
- **Dateparts and date-shift translation** -- Unsupported dateparts return null instead of throwing NotImplementedException (#5335, closed unmerged 2026-08-19). Date differences regressed in 6.5.0 were fixed and date shifts translated on SQLite, Firebird, Oracle and YDB (#5987, merged 2026-10-09, cross-area PROV-ORACLE).
- **Decimal facet fixes** -- #5943 widens the scaled intermediate in the YDB ROUND emulation, so Math.Round(x, p) over a decimal column no longer fails when the scaled value exceeds the declared precision (merged 2026-10-22). #6064 writes captured IN-list values beside an aggregate at the column's scale instead of the schema default (closed 2026-10-22, cross-area PROV-CLICKHOUSE).
- **Transport retry on YDB** -- #6199 retries ClientTransportCancelled only for idempotent operations when enableRetryIdempotence is set, with equal-jitter backoff (merged 2026-11-04).

## Active discussions
- No active discussions.

## Stats
- Open issues: 17 (index-derived: issues-index, area PROV-YDB, state open)
- Closed issues: 1 (index-derived: #5598)
- Open PRs: 0 (index-derived: prs-index, area PROV-YDB, none open)
- Total PRs: 20 (index-derived: prs-index, area PROV-YDB)
- Discussions: 0 (carried over; discussions index not read in this run)
- Last fetched: 2026-12-06

Cross-area YDB items cited above but not counted in Stats: #4194 (closed 2026-08-30, MAPPING), #5590 (open, PROV-CLICKHOUSE), #5759 (open, SQL-AST), #5574 (merged 2026-06-04, SQL-AST), #5582 (merged 2026-06-04, SQL-AST), #5599 (closed 2026-07-06, PROV-SQLCE), #5987 (merged 2026-10-09, PROV-ORACLE), #6064 (closed 2026-10-22, PROV-CLICKHOUSE), #6071 (open, PROV-SQLITE), #6080 (open, LINQ), #6257 (merged 2026-11-30, GLOBAL), #6259 (merged 2026-11-06, TESTS-INFRA), #6369 (open, PROV-CLICKHOUSE).

<details><summary>Coverage</summary>

- Index entries scanned: 38 (18 issues + 20 PRs + 0 discussions) area-tagged, plus 13 cross-area YDB items
- Delta 2026-12-06: new open PROV-YDB issues #6368 and #6503 added to Date/time and SQL ordering themes; #6289 re-indexed (still open, still a single-item theme)
- Regen 2026-12-06 (state census): every issue/PR citation checked against issues-index.json and prs-index.json; #6257 corrected from open to merged 2026-11-30; #5335 corrected to closed unmerged; #5574, #5582, #5987 and #6064 dates added; "Schema read race" moved to open themes because #5745 stays open inside it
- Delta 2026-11-11: new open PROV-YDB issues #6148, #6202, #6262, #6289; new PROV-YDB PRs #6157 (closed unmerged) and #6199 (merged); #5943 merged and #6064 closed, moved to resolved; #5763 merged, moved to resolved
- Themes extracted: 15 (9 open, 6 resolved)
</details>
