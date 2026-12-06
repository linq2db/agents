---
area: PROV-SAPHANA
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# PROV-SAPHANA -- GitHub themes

## Open themes

- **Positional parameter binding order in Sql.TableExpression** -- #6415 (open, opened 2026-11-19) reports that `Sql.TableExpression` binds positional parameters in argument order rather than text order. The report names SAP HANA, Access and Informix, so it is not HANA-only. It recurs the positional-ordering problem closed earlier under Resolved themes (#1528 / PR #1530). Singleton, kept because it is open and provider-labelled. Open: #6415.
- **Identity-guard and test-comment accuracy** -- #6302 (open, opened 2026-11-11) reports that comments on the SAP HANA identity guard claim every provider has the same check, which is not the case. Singleton, kept because it is open and provider-labelled (`area: tests`). Open: #6302.
- **KeyedQuery detail-side Take/Skip on HANA** -- eager-load detail queries with Take/Skip emit a `LATERAL` correlated to a literal key set, which HANA rejects ("non-field expression with LATERAL"). Open: #5940. Related open cross-provider item: #3015 (CTE support across providers, PROV-ORACLE in the index, labelled `provider: sap-hana`). Earlier APPLY/LATERAL enablement is under Resolved themes.
- **Array column types** -- HANA array columns are not mapped (`Cannot convert value 'System.Byte[]' to type 'System.String[]'`). Open: #3302 (index tags it GLOBAL; labels `provider: sap-hana`, `status: has-pr`) and PR #3303 "[SAP HANA] Arrays Support" (open, draft, PROV-SAPHANA). Original question: discussion #3301 (closed, GLOBAL). Two items only, below the three-item cluster threshold; kept because both are open.
- **Stored procedure name escaping** -- #1740 "Linq To DB should escape procedure name (new API needed)" (open; index tags it GLOBAL; labels `provider: sap-hana`, `area: extensions`). Singleton; kept because it is open and provider-labelled.

## Resolved themes

- **Client probing on the netstandard2.0 and net8+ builds** -- #6076 (closed 2026-11-25) reported that the netstandard2.0 build of linq2db probed only `Sap.Data.Hana.Core.v2.1` and so missed the .NET 8 client `Sap.Data.Hana.Net.v8.0`. Fix PR #6083 was closed unmerged on 2026-11-25, the same day as #6076; the index records no merged PR that closed #6076. Merged PR #6162 (2026-10-28) changed the .NET-side probe list to include v10.0 and sourced the client from SAP's NuGet packages (see Client assembly loading below). Cited: #6076, PR #6083, PR #6162.
- **SQL feature enablement for HANA 2 (APPLY, TOP, CTE, UPDATE FROM, LATERAL)** -- CROSS/OUTER APPLY (#3154, SQL-AST in index), TOP in subqueries (#1779), CTE (#3099), UPDATE FROM (#3196), LATERAL support for SAP HANA/MySQL (PR #3165, closed unmerged 2024-06-08). Closing PR ids for #1779, #3099, #3196 are not recorded in the index.
- **Parameter binding and ordering** -- "Parameter/Column not bound" and positional-parameter ordering: #1528 fixed by PR #1530 ("requires all parameters ordered"); #1685 (Sql.Expression with positional parameters) closed. PR #2423 (SAP HANA native provider parameters fix, severity critical) is a later parameter fix. Recurs under the open theme on positional parameter binding order (#6415).
- **Nullable mapping and identity values** -- PR #1684 (mapper expression with nullable columns on SAP HANA) and PR #2742 (wrong identity returned on SapHana).
- **Client assembly loading and client versions** -- #239 (cannot load Sap.Data.Hana.dll) fixed by PR #1157 (GAC load, merged 2018-06-02). An earlier PR #629 was closed unmerged on 2018-05-19. PR #1384 (ODP.NET GAC discovery); #1385 (DbProviderFactories support for more providers, closed) and PR #1961 (refactoring of ADO.NET provider integration code); #4886 (newer HANA assembly versions, GLOBAL in index); PR #4887 (support for v6/v8 clients); #5535 (NU5019 HintPath, closed); fixed by PR #5565 (merged 2026-06-02), which resolves scaffold-package Redist references without SolutionDir. Client sourcing changed in #5862 (closed 2026-10-28) and PR #6162 (merged 2026-10-28); the .NET-side client now comes from SAP's `Sap.Data.Hana.Net.v6.0` / `v8.0` / `v10.0` NuGet packages, the probe includes v10.0, and the v4.5 assembly is no longer packed. Redist/SapHana no longer ships the .NET-side binaries.
- **CI and test enablement** -- PR #2720 (enable SAP HANA on CI), PR #4566 (update deps, fix saphana scripts), PR #4361 (HANA docker fixes, GLOBAL in index), PR #1872 (Azure DevOps HANA support, INFRA in index), PR #2323 (update SAP HANA tests to use the latest provider).
- **Closed issues sharing the hana keyword (sample)** -- #13, #154, #239, #1462, #1528, #2443, #3719, #1779.

## Active discussions

- No active discussions. (#4270 "Linq2DB still support SAP HANA ?" is closed, category General.)

## Stats

- Open issues: 3 PROV-SAPHANA-tagged (#5940, #6302, #6415); index-derived. Label count: 6 open issues carry `provider: sap-hana` (adds #1740, #3015, #3302, tagged to other areas); index-derived.
- Closed issues: 15 PROV-SAPHANA-tagged (18 tagged in total; #5862, #5535, #6076 among the closed); index-derived.
- Open PRs: 1 (#3303, draft); index-derived.
- Total PRs: 18 PROV-SAPHANA-tagged (15 merged, 2 closed unmerged: #629 and #6083, 1 open: #3303); index-derived.
- Discussions: 1 (#4270, closed); index-derived.
- Last fetched: 2026-12-06 (incremental refresh)

<details><summary>Coverage</summary>

- PROV-SAPHANA-tagged index entries: 18 issues + 18 PRs + 1 discussion (index-derived, by area tag). Label-only `provider: sap-hana` entries: 16 issues + 2 PRs (index-derived). Cited items with other area tags: #1740, #3015, #3302, #3301, #3154, #4886, #5565, #3165 (PROV-MYSQL).
- Themes extracted: 12 (5 open + 7 resolved).
- Changes this run (state wording and Stats only): PR #6083 reworded from draft to closed unmerged on 2026-11-25. PR #629 stated as closed unmerged 2018-05-19 and PR #1157 as merged 2018-06-02. PR #3165 stated as closed unmerged 2024-06-08. PR #5565 stated as merged 2026-06-02. Stats recomputed from the index. No themes moved. No citations dropped.
- Considered and not added: #3398 (SAP Anywhere Database, a different product); #5569, #5725, #5817, #6201, #5994, #698 (HANA mentioned only in body text, no HANA theme); #4682 (generic title "SAP HANA improvements", no theme text to anchor it); #1759 (release 2.7.3); #887 (HANA 2.0 SP2, closed 2017, GLOBAL, single item).
</details>
