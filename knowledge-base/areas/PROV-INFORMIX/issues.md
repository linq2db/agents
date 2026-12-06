---
area: PROV-INFORMIX
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# PROV-INFORMIX -- GitHub themes

## Open themes

- **Procedures schema support** -- #1182. Stored procedure metadata extraction remains incomplete for Informix; schema provider already supports this for MySQL and PostgreSQL but the Informix vendor provider still needs implementation.
- **New provider version support** -- #3517. IBM released a modern Informix.Net.Core provider for .NET Core; feature request to add explicit support for this provider alongside the legacy alternatives (SQLi, IDS, and multiple DB2 providers).
- **Parameter rendering in generated SQL** -- #6397, #6523. Inlined CASE/Nvl parameters render as NULL in commands prepared once (#6397); a CTE with parameterized SKIP/FIRST fails when referenced more than once (#6523). Both open.
- **Identifier quoting of Informix keywords** -- #6501. Table aliases that are Informix keywords (client, transition) are emitted unquoted; open.

## Resolved themes

- **PK/FK metadata extraction** -- #125, #126. Schema provider duplicated PK columns and incorrectly mapped FK constraints; both resolved via vendor schema provider refinement.
- **String truncation on insert/replace** -- #1306, #1307. Data provider raised truncation errors on CHAR column overflow during bulk operations; fixed via data type handling enhancements.
- **Runtime initialization** -- #219. Type initializer errors in web application contexts (vs. console) resolved via provider adapter lifecycle improvements.
- **SQL dialect support gaps** -- #1778 (TOP in subqueries), #1870 (IBM.Data.DB2.Core package support). Closed via dialect-specific translator enhancements and package migration support.
- **Paged CTE eager load host variables** -- #6530. Paged CteUnion eager load failed with "Too many or too few host variables"; closed. The closing PR is not recorded in the index.

## Active discussions

- No active discussions.

## Stats

- Open issues: 5
- Closed issues: 9
- Open PRs: 0
- Total PRs: 10
- Discussions: 0
- Last fetched: 2026-12-06

<details><summary>Coverage</summary>

- Index entries scanned: 24 (14 issues + 10 PRs + 0 discussions)
- Themes extracted: 9 (4 open, 5 resolved)

</details>
