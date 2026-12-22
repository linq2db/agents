---
area: PROV-INFORMIX
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# PROV-INFORMIX -- GitHub themes

## Open themes

- **Procedures schema support** -- #1182. Stored procedure metadata extraction remains incomplete for Informix; schema provider already supports this for MySQL and PostgreSQL but the Informix vendor provider still needs implementation.
- **New provider version support** -- #3517. IBM released a modern Informix.Net.Core provider for .NET Core; feature request to add explicit support for this provider alongside the legacy alternatives (SQLi, IDS, and multiple DB2 providers).
- **Parameter rendering in generated SQL** -- #6397, #6523. Inlined CASE/Nvl parameters render as NULL in commands prepared once (#6397); a CTE with parameterized SKIP/FIRST fails when referenced more than once (#6523). #6397 and #6523 are open. #6684 (open) is the same inlining gap for a comparison: with CompareNulls.LikeSql and inlined parameters, a column compared with a NULL parameter is sent as col = NULL and rejected instead of returning no rows.
- **Identifier quoting of Informix keywords** -- #6501. Table aliases that are Informix keywords (client, transition) are emitted unquoted; open. PR #6652 (open, fixes #6501) quotes a table alias that is one of 179 Informix keywords.
- **String concatenation written by UPDATE** -- #6645 (open): on Informix, a concatenation over a nullable column is stored blank-padded to about the column width when an UPDATE writes it.
- **COUNT through the DB2 driver** -- #6689 (open): Informix.DB2 returns int.MinValue for a Count over a local string array filtered by string.IsNullOrEmpty, silently, where 2 is expected.

## Resolved themes

- **PK/FK metadata extraction** -- #125, #126. Schema provider duplicated PK columns and incorrectly mapped FK constraints; both resolved via vendor schema provider refinement.
- **String truncation on insert/replace** -- #1306, #1307. Data provider raised truncation errors on CHAR column overflow during bulk operations; fixed via data type handling enhancements.
- **Runtime initialization** -- #219. Type initializer errors in web application contexts (vs. console) resolved via provider adapter lifecycle improvements.
- **SQL dialect support gaps** -- #1778 (TOP in subqueries), #1870 (IBM.Data.DB2.Core package support). Closed via dialect-specific translator enhancements and package migration support.
- **Paged CTE eager load host variables** -- #6530. Paged CteUnion eager load failed with "Too many or too few host variables"; closed. The closing PR is not recorded in the index.

## Active discussions

- No active discussions.

## Stats
- Open issues: 8 (index-derived: area PROV-INFORMIX tag)
- Closed issues: 9
- Open PRs: 1 (#6652)
- Total PRs: 11 (9 merged, 1 closed unmerged, 1 open)
- Discussions: 0
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries scanned: 24 (14 issues + 10 PRs + 0 discussions)
- Themes extracted: 9 (4 open, 5 resolved)
- Refresh 2026-12-18 (window from 2026-12-06): Added PR #6652 to the keyword-alias item (#6501), re-tagged from INFRA. Placed open #6684 in Parameter rendering (same inlined-NULL gap); added open #6645 and #6689 as singleton bullets under Open themes, the form the file already uses for one-item themes (#1182, #3517). No CHANGED items in this area.

</details>
