---
area: SCAFFOLD
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# SCAFFOLD -- GitHub themes

## Open themes

- **Naming and identifier control** -- Requests to shape generated names: aliased table and class names (#3739, open), dropping the leading `t` prefix from table classes (#3786, open), and removing the schema segment from generated names (#4211, open). A related defect, all-lowercase entity class names raising CS8981 under the SDK's default warning level (#6486, open), sits in the same family. Closed precedents: #3578 and #3583 (drop database name from schema by default; closed 2022-05-27), #3673 (DefaultSchema option; closed 2022-08-29), #6346 (culture-invariant ModelGenerator name normalization, PR merged 2026-11-29).

- **Member and type shape customization** -- Requests to override generated member shapes: declarative column type overrides (#3603, open), generic return types for functions (#4282, open), `required` modifier on generated properties (#4901, open), and inheritance-friendly output (#4583, open). All sit in the code-generator epic cluster. Nullability of generated associations is a related pair: #6462 (open) reports that a composite foreign key with a nullable column makes the association required, and open PR #6600 makes the association optional when any composite foreign key column is nullable.

- **Generated-file output and T4 parity** -- Custom code generation hooks (#3682, open), file header comments (#4096, open), and features missing versus the T4 BaseDataContextClass template (#4713, open). A related defect, CodeAttribute ambiguous reference (#4384, open), is tagged needs-tests and area: types. CLI handling of T4 template compile errors (crash instead of a diagnostic) was fixed by PR #6036, merged 2026-11-28 (see Resolved).

- **Database object coverage at scale** -- Sequence configuration (#3749, open) and model combination for databases with many tables, functions and procedures (#5620, open). ClickHouse scaffold support is requested in open discussion #5089.

- **SQL Server procedure return value mapping (follow-up open)** -- With `--mssql-enable-return-value-parameter`, the procedure's `@return` was generated as a `ParameterDirection.Output` parameter, so every wrapper failed with "too many arguments" (pre-existing since PR #3098). Fixed as ReturnValue in PR #6026 (merged 2026-10-12, head branch issue/4718-mssql-return-value). Issue #4718 (area tag PROV-FIREBIRD, scaffold label) is open in the index: a generated stored procedure call method with extra parameters. Its index state is open while PR #6026 is merged; GitHub state not re-checked.

## Resolved themes

- **T4 to CLI migration and CLI option fixes** -- Early CLI defects in help text and option parsing (#3567, #3612, #3678) and the invalid T4 output from the CLI (#3564, fixed by PR #3566, merged 2022-05-20) closed during 2022. Transformation option parsing and help were fixed in PR #3723 (merged 2022-08-21). CLI crash on T4 template compilation errors was replaced by a diagnostic in PR #6036 (merged 2026-11-28).
- **Scaffold framework rewrite and association naming** -- The new scaffolding framework landed via PR #3098 (2022-04-29). Later association and backreference naming defects (#3810, #3762, #4061) are closed, with the naming fix in PR #4087 (merged 2023-04-25).
- **SQLite and PostgreSQL metadata gaps** -- SQLite primary key metadata for without-rowid tables (#5014, closed 2025-09-06, status has-pr), foreign keys without referenced columns (#5116, closed 2025-09-06, needs-tests still tagged), and PostgreSQL duplicate identity with nextval defaults (#5628, closed 2026-06-27).
- **Generated-code test coverage** -- Generated code was checked only against committed golden baselines that CI does not regenerate. Issue #6021 (labels area: tests, area: scaffold) asked for a harness that feeds a predefined schema through the generator, compiles the generated C# and F# and executes it, for SQLite, SQL Server and PostgreSQL profiles. Closed by PR #6037, merged 2026-11-30 (head feature/6021-scaffold-codegen-harness, base master); issue #6021 closed 2026-11-30. The index tags #6037 as FSHARP, so the SCAFFOLD tag is lossy for this theme.
- **F# code generation** -- Long-standing request for F# output from the scaffolder: #1553 (opened 2019, closed 2026-11-28; labels area: T4, area: fsharp, area: scaffold) asked whether F# records can be generated. PR #5707 (merged 2026-11-28, head branch feature/1553-fsharp-codegen) adds F# data-model generation to the CLI scaffolder (`--target-language f#`, AST and code-generation path only; the T4 template mode stays C#-only). The index tags #5707 as FSHARP, so the SCAFFOLD tag is lossy for this theme.

## Active discussions

- [Linq2Db.Cli scaffold for ClickHouse](https://github.com/linq2db/linq2db/discussions/5089) -- [Q&A] `-p ClickHouse` rejected as an unknown provider value; asks whether scaffold supports ClickHouse.
- [Scaffolding TypeScript support](https://github.com/linq2db/linq2db/discussions/5148) -- [Q&A] Feedback on the new scaffolding tool and questions on the v6 migration.
- [Is there an option to generate Context in a separate folder from generated entities?](https://github.com/linq2db/linq2db/discussions/5374) -- [Q&A] Asks for a separate output folder or project for the context class.
- [Version 6 migration Q&A](https://github.com/linq2db/linq2db/discussions/5023) -- [General] Central thread for v6 migration questions (linq2db.AspNet renamed to linq2db.Extensions; some T4 nugets renamed or discontinued).

## Stats

- Open issues: 15 (index-derived: state open, area SCAFFOLD; #3603, #3682, #3739, #3749, #3786, #4096, #4211, #4282, #4384, #4583, #4713, #4901, #5620, #6462, #6486)
- Closed issues: 78 (index-derived: state closed, area SCAFFOLD)
- Open PRs: 1 (index-derived: #6600, area SCAFFOLD)
- Total PRs: 55 (index-derived: area SCAFFOLD; 52 merged, 2 closed unmerged, 1 open)
- Discussions: 14 (4 open) (index-derived: area SCAFFOLD in discussions index)
- Last fetched: 2026-12-06 (carried from prior run, not re-derived)

<details><summary>Coverage</summary>

- Index entries scanned: 162 (93 issues + 55 PRs + 14 discussions, all tagged SCAFFOLD) plus cross-tagged items cited (#1553 T4-TEMPLATES, #4718 PROV-FIREBIRD, #5707 and #6037 FSHARP)
- Themes extracted: 10 (5 open + 5 resolved)
- Window 2026-11-11 to 2026-12-06: new issues #6462 and #6486; new PRs #6346 (merged) and #6600 (open); #6021 closed; #6036 and #6037 merged; #1553 closed and #5707 merged 2026-11-28
</details>
