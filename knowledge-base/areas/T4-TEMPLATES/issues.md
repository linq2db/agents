---
area: T4-TEMPLATES
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: high
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# T4-TEMPLATES -- GitHub themes

## Open themes
- **Schema metadata exposure** -- [#2037](https://github.com/linq2db/linq2db/issues/2037) requests exposing unique constraint metadata to the T4 model generator (AlternateKey attribute).
- **Modern C# syntax** -- [#5183](https://github.com/linq2db/linq2db/issues/5183) requests file-scoped namespace support in generated T4 scaffold output.
- **Culture-dependent generated names** -- [#6471](https://github.com/linq2db/linq2db/issues/6471) (open, filed 2026-11-25) reports that the Humanizer.ttinclude and PluralizationService.ttinclude naming includes change letter case with the current culture, so under `tr-TR` generated names contain a dotted capital I or a dotless i. [#6346](https://github.com/linq2db/linq2db/pull/6346) (merged 2026-11-29) fixes only the default `ModelGenerator.ToValidNameDefault` path; these includes still have the issue. Single item so far.

## Resolved themes
- **F# output for the scaffolder** -- F# data-model work for the CLI scaffolder (`scaffold --target-language f#`, AST and code-generation path only) landed in [#5707](https://github.com/linq2db/linq2db/pull/5707) (merged 2026-11-28). The test harness [#6037](https://github.com/linq2db/linq2db/pull/6037) (merged 2026-11-30) covers C# and F#. The T4 template mode stays C#-only. The original question is [#1553](https://github.com/linq2db/linq2db/issues/1553) (closed 2026-11-28; see the item below).
- **Golden output regenerated only by hand** -- [#6021](https://github.com/linq2db/linq2db/issues/6021) (closed 2026-11-30) noted that scaffolder output is checked only against committed goldens (`Tests/Tests.T4/Cli/**`, regenerated manually through the T4 `RunCliTool()` templates), which CI never regenerates. The schema -> generate -> compile -> execute harness for C# and F# landed in [#6037](https://github.com/linq2db/linq2db/pull/6037) (merged 2026-11-30).
- **Template customization errors** -- [#6036](https://github.com/linq2db/linq2db/pull/6036) (merged 2026-11-28) fixes `scaffold --customize <template.tt>` crashing with a NullReferenceException (exit -2) on a compile error in the template control blocks. The compiler diagnostics are reported after `T4 compilation failed:` with exit code -3. Single item so far.
- **F# record generation question** -- [#1553](https://github.com/linq2db/linq2db/issues/1553) (closed 2026-11-28) asked whether the T4 generator can emit F# records. The T4 template mode stays C#-only. PR [#5707](https://github.com/linq2db/linq2db/pull/5707), whose title references #1553, merged the same day (2026-11-28); the index records no separate closing-PR link.
- **table** -- 10 closed issues share this keyword. Sample: #1161, #1191, #1450, #1451, #1640, #1586, #2168, #2752.
- **generated** -- 7 closed issues share this keyword. Sample: #1236, #1479, #1515, #1551, #2629, #1165, #4375.
- **stored** -- 7 closed issues share this keyword. Sample: #244, #1236, #1062, #1451, #1479, #2256, #399.
- **generation** -- 7 closed issues share this keyword. Sample: #1161, #1295, #1427, #1667, #2168, #761, #2791.
- **generate** -- 7 closed issues share this keyword. Sample: #1162, #1062, #1115, #1490, #2049, #2679, #2485.
- **name** -- 7 closed issues share this keyword. Sample: #1161, #1191, #1295, #1515, #1516, #1633, #2168.
- **postgresql** -- 6 closed issues share this keyword. Sample: #871, #1191, #1919, #2485, #3563, #4854.
- **template** -- 6 closed issues share this keyword. Sample: #1427, #1550, #1551, #1866, #1897, #2485.
- **code** -- 6 closed issues share this keyword. Sample: #871, #1191, #1489, #2633, #3374, #4375.
- **generates** -- 5 closed issues share this keyword. Sample: #1191, #1450, #1919, #3374, #4854.
- **t4models NuGet binaries** -- [#5861](https://github.com/linq2db/linq2db/issues/5861) (closed 2026-10-27) moved the SQL Server Compact binaries shipped by linq2db.SqlCe and linq2db.t4models from the hand-copied Redist/SqlCe folder to the Microsoft.SqlServer.Compact NuGet package. Closing PR: [#6163](https://github.com/linq2db/linq2db/pull/6163).

## Active discussions
- No active discussions.

## Stats
(All counts below are index-derived: issues-index.json, prs-index.json, discussions-index.json, filtered by area T4-TEMPLATES plus the cross-referenced numbers cited above.)
- Open issues: 3 (area-tagged: #2037, #5183, #6471; #6021 is closed)
- Closed issues: 69 (67 area-tagged, including #1553 closed 2026-11-28; cross-referenced closed: #5861, #6021)
- Open PRs: 0 (no open PR in the index for this area; cross-referenced #5707, #6036, #6037, #6163, #6346 are all merged)
- Total PRs: 29 (24 area-tagged + 5 cross-referenced: #5707, #6036, #6037, #6163, #6346)
- Discussions: 1 (area-tagged: #4367, closed)
- Last fetched: 2026-12-06

<details><summary>Coverage</summary>

- Index entries scanned: 102 (72 issues + 29 PRs + 1 discussion)
- Themes extracted: 18 (3 open, 15 resolved)
</details>
