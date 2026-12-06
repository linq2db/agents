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
- **F# output for the scaffolder** -- the CLI scaffolder F# data-model work is in draft [#5707](https://github.com/linq2db/linq2db/pull/5707) (`scaffold --target-language f#`, AST and code-generation path only; the T4 template mode stays C#-only). The draft test harness [#6037](https://github.com/linq2db/linq2db/pull/6037) is stacked on that branch. The original question was closed on 2026-11-28 (see Resolved themes).
- **Template customization errors** -- draft [#6036](https://github.com/linq2db/linq2db/pull/6036) fixes `scaffold --customize <template.tt>` crashing with a NullReferenceException (exit -2) on a compile error in the template control blocks. The compiler diagnostics are reported after `T4 compilation failed:` with exit code -3. Single item so far.
- **Golden output regenerated only by hand** -- [#6021](https://github.com/linq2db/linq2db/issues/6021) notes that scaffolder output is checked only against committed goldens (`Tests/Tests.T4/Cli/**`, regenerated manually through the T4 `RunCliTool()` templates), which CI never regenerates. Draft [#6037](https://github.com/linq2db/linq2db/pull/6037) adds a schema -> generate -> compile -> execute harness for C# and F#.
- **Culture-dependent generated names** -- [#6471](https://github.com/linq2db/linq2db/issues/6471) (open, filed 2026-11-25) reports that the Humanizer.ttinclude and PluralizationService.ttinclude naming includes change letter case with the current culture, so under `tr-TR` generated names contain a dotted capital I or a dotless i. [#6346](https://github.com/linq2db/linq2db/pull/6346) fixes only the default `ModelGenerator.ToValidNameDefault` path; these includes still have the issue. Single item so far.

## Resolved themes
- **F# record generation question** -- [#1553](https://github.com/linq2db/linq2db/issues/1553) (closed 2026-11-28; no closing PR recorded in the index) asked whether the T4 generator can emit F# records. The T4 template mode stays C#-only; F# scaffolder output is tracked in the open F# theme above.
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
- Open issues: 4 (area-tagged: #2037, #5183, #6471; cross-referenced: #6021)
- Closed issues: 68 (67 area-tagged, including #1553 closed 2026-11-28; cross-referenced: #5861)
- Open PRs: 3 (cross-referenced, all draft: #5707, #6036, #6037)
- Total PRs: 28 (24 area-tagged + 4 cross-referenced: #5707, #6036, #6037, #6163)
- Discussions: 1
- Last fetched: 2026-12-06

<details><summary>Coverage</summary>

- Index entries scanned: 101 (72 issues + 28 PRs + 1 discussion)
- Themes extracted: 18 (6 open, 12 resolved)
</details>
