# Work plan: feature-docs-article-rewrite — Articles on the shop model, new topics, one table of contents

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-26  ·  **Branch:** feature/docs-article-rewrite
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Stacked on `feature/docs-sql-samples` (#6809), with `feature/docs-cli-reference` (#6810) merged in. Documentation only: no change under `Source/` except `Source/LinqToDB/readme.md`, which is packed as text.

## P1 Problem

Read and compared with the code on 2026-12-25:

- Samples that don't compile: `metrics.md` (`IActivity` members, namespace, `UseSQLiteMicrosoft`), `interceptors.md` (`.WithInterceptor`, which is `UseInterceptor`), `faq.md`, `asp-dotnet-core/index.md`.
- Samples that do something else than the text says: `cte.md` counts employees with the same manager as "subordinates"; the LEFT JOIN samples of `join-operators.md` filter the nullable side in `where`, which makes them inner joins, and the FULL JOIN one becomes a right join the same way.
- Claims that are out of date: by-source merge operations "SQL Server only" (PostgreSQL 17 and Firebird 5 have them); `bulk-copy.md` names `<Provider>Tools.DefaultBulkCopyType`, which is gone; DuckDB and YDB are missing from the support tables.
- `README.md` and `Source/LinqToDB/readme.md` show `Value()` with its result discarded, so the insert loses the value.
- No article on: mapping configuration (#6476), associations (#6478 wrote a draft elsewhere), eager loading, insert / update / delete / upsert, OUTPUT / RETURNING, temp tables and `ExpressionMethod` (#6474), F#.
- Every article uses another data model, mostly Northwind, and SQL typed by hand for one database.

## P2 Success criteria

- SC-1 Every page of the documentation section except release notes, analyzers, CLI and T4 uses the shop model in its code; `README.md` is no page of the section any more (D-5)  → TO-1
- SC-2 Every query or data-changing sample that Linq To DB translates is an include of the sample control, in C# and F#, or states why there is no F# version  → TO-2
- SC-3 C# and F# code that is not a sample of the control (configuration, interceptors, metrics, ASP.NET Core) comes from a compiled file of `docs/samples` too  → TO-3
- SC-4 No URL that exists on master stops working: a page keeps its path or has a redirect stub, and an anchor that `Source/` links to stays  → TO-4
- SC-5 A page exists for each missing topic of P1, listed in the table of contents  → TO-5
- SC-6 Each support table row is backed by a provider flag, a SQL builder or a provider test, named in P7  → TO-6
- SC-7 The defects named in P1 are gone, and a search for each removed name in `documentation/` outside `release-notes/` finds nothing  → TO-7
- SC-8 The site builds without warnings, and prose says "Linq To DB"  → TO-8

## P3 Constraints & anti-goals

- The release notes and the analyzer pages keep their text. `6.0.0.md` is corrected only where its sample doesn't compile.
- Text on how the engine works internally belongs to the developer wiki, not here.
- No product code change. A defect found on the way is reported and gets its own pull request; the sample states the gap until then.
- `sql/merge/merge-api-migration` keeps its URL: an `[Obsolete]` message of the library links to it.
- One commit per section of the table of contents, so that review can go section by section.

## P4 Unknowns

- U-1 Does a table of contents with inline sections that point into several folders render as one tree? — resolved-by TO-8 (the rendered navigation of an articles-only build), before the first section is written
- U-2 Which samples have no F# version? — resolved-by the generator: it fails without one or a stated reason
- U-3 Which of the eight databases refuse a sample? — resolved-by the generator (offline refusal) and the "Run samples" job (server refusal)

## P5 Decisions

### D-1 — pages keep their paths; only the table of contents is regrouped

- **chosen:** `documentation/toc.yml` lists the sections inline and points at the files where they are. New pages go into the folder that fits (`general/`, `sql/`, `how-to/`, `get-started/`)
- **rejected:** folders that mirror the sections — moves about 15 URLs for no gain to the reader, each needing a stub
- **failure mode of the choice:** a path doesn't tell the section, e.g. `sql/bulk-copy` under "Changing data"

### D-2 — the merge pages become two, plus migration

- **chosen:** `merge/merge-api.md` (tutorial with samples) and `merge/merge-api-description.md` (reference: operations, match rules, support per database). `merge-api-background.md` becomes a stub that points to the first; what is still true in it moves there
- **rejected:** one page — the reference tables are longer than the tutorial

### D-3 — associations are written new, not copied from #6478

- **chosen:** an own article on the shop model; #6478 and #6479 are named in the pull request, and the user decides whether to close them
- **rejected:** merging #6478 first — its samples use another model and no control

### D-4 — configuration code is compiled in the sample project and included by docfx

- **chosen:** `docs/samples/CSharp/Snippets/*.cs`, included with docfx's own `[!code-csharp[](~/../samples/…#id)]`, which takes the same `// <id>` markers as the control. ASP.NET Core comes from a framework reference; other packages only if `Directory.Packages.props` has them already
- **rejected:** a scratch compile of extracted blocks before review — master's blocks are fragments, so it needs the same references plus wrapping rules, and the blocks go stale again afterwards
- **rejected:** hand-written blocks — how P1 came about
- **failure mode of the choice:** a block that needs a package the repository doesn't have (OpenTelemetry exporters) stays hand-written; TO-2's list names each one with its reason

### D-5 — the overview page stops including `README.md`

- **chosen:** `get-started/overview.md` becomes a quick start of its own on the shop model; the install page is merged into it and becomes a stub. `README.md` and the packed `Source/LinqToDB/readme.md` can't use the control, keep their model, and only get their errors fixed
- **rejected:** keep the include — the first page a reader opens would be the only one with another model and hand-written samples

## P6 Edit-points

- E-1 `docs/source/documentation/toc.yml` and the section `toc.yml` files — D-1
- E-2 `docs/samples/CSharp/Articles/*.cs`, `docs/samples/FSharp/Articles/*.fs`, `docs/samples/FSharp/DocsSamples.FSharp.fsproj` — samples: joins, cte, eager loading, associations, query hints, modify, output, bulk copy, merge, temp tables, expression method, extending, F#; the samples of temp tables and output return the rows they read, and the one line of text in the landing sample `expression-method` (A-6, A-7)
- E-12 `docs/samples/CSharp/Snippets/*.cs`, `docs/samples/CSharp/DocsSamples.CSharp.csproj` — compiled configuration code (D-4)
- E-3 `docs/samples/CSharp/ShopDb.cs`, `docs/samples/CSharp/ShopData.cs`, `docs/samples/FSharp/ShopDb.fs` — only if a topic needs a column the shop lacks
- E-4 `docs/source/documentation/get-started/**` — quick start, ASP.NET Core with minimal hosting, existing database, sample data model, F#
- E-5 `docs/source/documentation/general/**` — databases, connections, interceptors, metrics
- E-6 `docs/source/documentation/how-to/**` — mapping configuration, associations, enum and value mapping, `ExpressionMethod`, custom SQL
- E-7 `docs/source/documentation/sql/**` — joins, eager loading, CTE, query hints, modify, output, bulk copy, merge, temp tables
- E-8 `docs/source/documentation/faq.md`, `docs/source/documentation/index.md`, `docs/source/documentation/links.md`, `docs/source/documentation/project/**`
- E-9 `README.md`, `Source/LinqToDB/readme.md` — the discarded `Value()` result, undefined names, obsolete constructor
- E-10 `docs/source/redirects/**` — a stub per removed page
- E-11 `docs/source/documentation/release-notes/6.0.0.md` — the namespace in its metrics sample
- E-13 `docs/samples/CSharp/SampleAttributes.cs`, `docs/samples/Generator/*.cs` — `NoRows`, nested rows in the live run (A-2); merged with the parent's checks of returned rows and shown text (A-6); four more checks: an empty sample, an F# snippet file that the project doesn't compile, a sample without a result that changes nothing, a block comment as one token (A-7)
- E-14 `docs/samples/FSharp/Snippets/*.fs`, `docs/README.md` — compiled code of the F# page, and how to add such code (D-4)
- E-15 `docs/source/documentation/release-notes/2.0.0.md`, `docs/source/documentation/release-notes/2.2.0.md`, `docs/source/documentation/release-notes/4.0.0.md`, `docs/source/index.md` — links to renamed anchors and moved pages (A-2)

## P7 Impact map

- `Source/**` links with an anchor: `faq.html#how-can-i-use-sql-server-spatial-types` from `SqlServerTools.cs:56,66`, `SystemDataSqlServerAttributeReader.cs:23`, `SqlServerProviderDetector.cs:48,64` — the heading keeps its text — covered by E-8, TO-4
- `Source/**` links to pages: `managing-data-connection.html` in three exception messages (`DataContext.cs:462`, `DataConnection.cs:1940`, `RemoteDataContextBase.cs:621`), `bulk-copy.html` (`BulkCopyType.cs:6`), the merge migration page (`LegacyMergeExtensions.cs:16`), `L2DB1xxx` help links — paths stay, D-1 — covered by E-1, TO-4
- Packed readmes that link to pages: `Source/LinqToDB.EntityFrameworkCore/README.md`, `Source/LinqToDB.Extensions/readme.md`, `NuGet/README.T4*.md` — paths stay — covered by E-1, TO-4
- Tests that read a table of contents: `Tests/LinqToDB.CLI/CliReferenceDocsTests.cs:102` (`cli/toc.yml`), `Tests/Tests.Analyzers/AnalyzerDocumentationTests.cs:131` (`analyzers/toc.yml`) — both files stay as they are, only the top file refers to them — out-of-scope
- `docs/source/redirects/articles/**` (26 stubs from the time before `documentation/`) — `merge-api-background.html` there points at a page D-2 removes; it is re-pointed, no stub leads to a stub — covered by E-10, TO-4
- `docs/source/documentation/analyzers/L2DB1001.md` links into the window functions article — path and headings unchanged — out-of-scope
- `docs/source/index.md` links to article paths — covered by E-15, TO-4
- `.claude/scripts/release-notes-draft.ps1` writes `release-notes/toc.yml` and `index.md` — neither changes shape — out-of-scope
- `docs/samples/Generator` fails on a sample no page includes, so samples and page of a section land in one commit — covered by E-2
- Open pull requests on the same files: #6668 (`bulk-copy.md`), #6478 (associations), #6479 — listed in the pull request; whichever lands second resolves — deferred: they are not merged
- The same search again (A-7): #6581 (`teach-linq2db-convert-custom-net-code-to-sql.md`: `ServerSideOnly`, `PreferServerSide`), #6574 (`KeepIdentity` in the merge reference), #6733 (`NullsPosition` in the window functions) — listed in the pull request — deferred: they are not merged
- #6755, merged into the parent on 2026-12-31, drops `net462`: an application on 4.6.2 gets the `netstandard2.0` asset, which doesn't read `app.config` — covered by E-5 (A-7)
- Facts of the pages rewritten in place (A-7): searched the prose of every old page at `b196640f1` that lost lines, page by page, for a fact, limit or table row without a counterpart. Kept or brought back: the limits of statements with a CTE, the synchronous `BulkCopyAsync`, the lifetime of `AddLinqToDBContext`, `IndexHint` on MySQL, binary columns in a merge from a list, the type of an `NpgsqlInet` column in a PostgreSQL copy (`PostgreSQLSqlBuilder.cs:143-146` has no name for that type, so `PostgreSQLBulkCopy.cs:137` throws). Dropped as no mapping name: `Access.Odbc`, which only `AccessProviderDetector.cs:160,170` reads, to choose the provider. `Access.OleDb`, the name of an internal mapping schema (`AccessMappingSchema.cs:106`), has no constant in `ProviderName` and stays out of the table — covered by E-4, E-5, E-7
- Consumers of the parent's stricter checks (A-6, A-7): every sample of E-2 that returns nothing, and every snippet file of E-14 — covered by E-2, TO-3
- Support tables, sources: `SqlProviderFlags` initialisers per provider, `MergeTests` data-source attributes, `CteContextSource`, `*BulkCopy.cs` — covered by E-5, E-7, TO-6

## P8 Test obligations

- TO-1 a search for the old models' names (`Northwind`, `Employee`, `CategoryID`, `ProductID`, `Supplier`, `Person`, `Patient`, `NorthwindDB`) in `documentation/` outside the excluded folders finds nothing — providers: n/a — proof: red→green
- TO-2 the generator's `--check` on the samples; and a script that lists every fenced `cs`, `csharp`, `fsharp`, `vb` and `sql` block left in `documentation/` outside the excluded folders: each is on a short list with its reason, no `sql` block without one — providers: offline dialects of eight databases — proof: control (a query pasted into a page is reported)
- TO-3 the sample projects build, and the generator fails for a page that includes a snippet that is missing or empty (A-5; docfx shows an empty block without a warning); for an empty sample; for an F# snippet file that the project doesn't compile; and the live run fails for a sample without a result that leaves the shop as it was, in C# and in F# (A-7) — providers: n/a, the live half on SQLite and DuckDB — proof: control
- TO-4 a script over master's and this branch's list of pages, stubs included: every path of master exists or has a stub, every stub's target is a page and not a stub, and every `linq2db.github.io` link in `Source/`, `NuGet/`, `README.md` and `Directory.Build.props` resolves, anchor included, in the built site — providers: n/a — proof: control (a removed stub and a renamed heading each make it fail)
- TO-5 a list of P1's missing topics with their pages: each page is in the table of contents and has at least one sample; and every `.md` is in a table of contents — providers: n/a — proof: red→green
- TO-6 for each support table, the list of databases equals the one derived from the source named in P7 — providers: n/a — proof: characterization
- TO-9 (A-7) every statement that review round 1 corrected has a row in the table under A-7, with evidence of the matching kind: the SQL builder or provider class, the vendor's page, the package's page, or an F# attempt that was compiled and run. It fails for a row without a source, or when the source says something else — providers: the ones each statement names — proof: red→green; the look-up turned two rows red: `LibRed.Ado` is no beta since 2027-01-01, and `NpgsqlInet` needs a type
- TO-7 searches for the names in P1 — providers: n/a — proof: red→green
- TO-8 `docs/build.ps1 -WarningsAsErrors`; the rendered navigation shows the sections as one tree (screenshot); a search for `LINQ To DB` / `LINQ to DB` in prose outside `release-notes/` finds nothing; the "Run samples" job on the pull request — providers: all eight — proof: characterization, red→green for the wording

## P9 Verification gates

- G-01: pass (docs form of it) — all 87 samples pass the offline check; a live run on all eight databases passed for every sample; TO-1, TO-2, TO-4, TO-5, TO-7, TO-8 by script on the built articles, 0 findings. TO-2 red mutant: a query pasted into `cte.md` is reported. TO-3 red mutants: marker renamed, snippet empty, marker not closed, file name wrong, all four fail. TO-4 red mutants: a removed stub and a renamed heading are reported. TO-6: tables compared with the provider sources by the reviewers of A-3. Not run locally: `docs/build.ps1 -WarningsAsErrors` with the API pages, which the "Build docs" job of #6821 runs
- G-01 (A-6, A-7, 2027-01-02): pass for what runs without a server; blocked — CI "Run samples" and "Build docs" of the push for the rest. TO-2 and TO-3: the offline check passes all 88 samples on eight databases, live DuckDB 18 and SQLite 68, 0 errors (job 4323, on the tree with the fixes of both critic reads except one sentence added later to the merge reference). TO-3 red mutants: an empty sample, an F# snippet file not in the project, `update-set` changing nothing in C# and in F# — all four reported (job 4299). TO-9: the F# reasons by a probe on SQLite and DuckDB plus the offline SQL of six databases (job 4289); the rest from the table under A-7. The sentences added after job 4323 (binary columns in a merge, `NpgsqlInet`, no beta) are text only. Not verified: the server limits of Oracle, ClickHouse, Firebird, MySQL, PostgreSQL and SQL Server on the new samples `lock-oracle`, `temp-tables` and `output`, which only the CI job runs
- G-06: pass — documentation and samples only; `README.md` and `Source/LinqToDB/readme.md` changed only where they were wrong
- G-07: pass — nothing under `Tests/Tests.Playground/`
- G-09: pass — three reviewers read all pages against the source, 63 findings, each accepted one confirmed in the source (A-3); covers: A-1..A-5. Review round 1, `code-reviewer` × 3 on the merged tree `f9ac87a23` (a local commit of `7d03dc91c` + `ef5f9b82f`): 23 findings. adversarial read (`fable`) of the merge resolution and of the fixes on the local commit `2a37b85f4`: 6 points, 4 applied. The text edits that answered it and critic round 2 were checked one by one against the source and read by nobody else: they are in the table under A-7; covers: A-1..A-7
- G-10: pass — the description read against `030501b20` (2027-01-02). The round was pushed as `a98e084d8` (merge of the parent, same tree as the reviewed `f9ac87a23`) and `030501b20` (the fixes)

## P10 Adjudicated

- (A-7) The live run doesn't compare the order of rows, and a wide line inside a string or a block comment fails the layout check by itself. Both are loud or named in `docs/README.md`, and no sample needs them.
- (A-7) Four sentences say "parameter" without naming ClickHouse, which writes every value as text. The result is the same and the value is escaped there too; the page with the rule names it.
- (A-7) `BulkCopyAsync` also blocks on other paths (Oracle with `AlternativeBulkCopy.InsertInto`, old clients of MySQL and SAP HANA). The page names the five databases where `ProviderSpecific` always does.
- (A-7) The F# versions of `associations/query`, `expression-method/column`, `changing-data/update-ignore`, `changing-data/upsert-many` and `merge/setter` wait for #6830, #6846, #6859 and #6870. Each of those pull requests adds the sample or leaves it to the queue note.
- T4 and CLI pages are done in #6810 and only move in the table of contents.
- `Source/LinqToDB/Data/BulkCopyType.cs:12` names the removed `[PROVIDER]Tools.DefaultBulkCopyType` in its XML documentation, which the API reference shows. It is under `Source/`, so it goes to the user as a finding, not into this branch.
- #6475 (provider FAQ) stays open: it needs an answer per provider, not a rewrite.

## P11 Amendments

- A-1 (critic round 1) — two claims of P1 corrected; D-4 replaced: snippets are compiled and included, not compiled once from the pages; D-5 new; P7 lists the links with anchors, the packed readmes, the two tests and the old stubs; TO-1 … TO-5 and TO-8 name an instrument that can fail; E-12 new.
- A-2 (implementation, 2026-12-26) — U-1 resolved: the inline sections render as one tree with the current page highlighted (articles-only build, screenshots). `links.md` is merged into `general/video.md` with a stub; the section `toc.yml` files are gone, as nothing reads them. New generator setting `NoRows` for a sample whose shape can't be read from the capture connection's row of NULLs (`docs/samples/Generator`, `SampleAttributes.cs`; joins E-2). `docs/samples/CSharp` references `LinqToDB.Extensions`, `LinqToDB.Tools` and the ASP.NET Core framework (E-12). Three anchors that older release notes link to were renamed; the links in `2.0.0.md` and `4.0.0.md` follow, their text stays.
- A-3 (fact check, 2026-12-26) — a probe on SQLite refuted "without a key `Delete(entity)` doesn't work" (it compares every column), so TO-6 is widened: every page is read against the source by a reviewer that didn't write it, and each accepted finding is confirmed in the source before the page changes.
- A-4 (before the pull request, 2026-12-26) — E-13 … E-15 name the files that A-2 only described. The branch has one merge commit, `b196640f1`, which brings in #6810: its pages are only listed in the table of contents. `reconcile` also lists the files of #6809 and #6810, on which the branch is stacked; their own plans cover them.
- A-5 (control run, 2026-12-26) — TO-3's control refuted its instrument: docfx renders an empty block for a missing snippet and warns about nothing. The generator now checks every `[!code…]` include (file, marker, content) and reports snippets that no page shows (E-13).
- A-6 (sync with the parent, 2027-01-02) — merge commit `a98e084d8`, no `[ActiveIssue]` gate on the branch or used by it: merges `feature/docs-sql-samples` at `ef5f9b82f`, with master up to `b7eaed325`. Conflicts in `docs/README.md`, `LiveRun.cs`, `SqlGenerator.cs`, `existing-db.md` and `query-extensions.md`: both sides kept, nested rows and `NoRows` of this branch inside the parent's comparison of returned rows. The parent now refuses a live sample that returns no rows, so the samples of temp tables and output return theirs as `IEnumerable`, in both languages. New sample `query-hints/lock-oracle` and a section on the Oracle locks that the merge brought (#6448). `sample-model.md` says that the samples show values inline while a connection sends parameters, and the quick start pages a composed query.
  - re-derives: P7 (the consumers of the stricter checks; the searches for open pull requests and for `Source/` links repeated over the files of the merge, #6755 is the one hit), SC-2 and TO-2 (88 samples), TO-8 (the live job compares returned rows now).
- A-7 (review round 1, 2027-01-02) — 23 findings, all fixed; numbers as in `gaps.md`. Finding 10 ended differently than first decided: the F# version of `merge/setter` also writes the matched key, which Oracle refuses (ORA-38104), so the sample was taken out again and only its reason corrected. The critic's read of the fixes brought four more corrections: no exclusion of an `Insert` from a CTE on DB2 (`CteTests.cs:2375` runs it), values as text where a database takes no parameters, the startup code of `linq2db.Compat`, and the comment of the landing sample `expression-method`.
  - class: 1 `app.config|web.config` — 1 page, fixed; both readmes say it already. 2, 14, 15 packages and frameworks — the 15 rows of `databases.md`, 3 fixed. 3 `parameter` in statements about values — 4 pages: the rule stands in full under "How values are written" of the custom SQL page, fixed; the other 4 sentences (`sample-model.md:29`, `teach-linq2db…:18`, `window-functions…:61`, `mapping.md:71`) speak of the usual case and stay (P10). 4, 18 minimum versions — `cte.md`, `join-operators.md`, both fixed. 5, 6, 16, 17 facts lost in the rewrite — the prose of every old page that lost lines, 6 hits with the binary columns of a merge and `NpgsqlInet`, all fixed (P7). 7 samples without a result — the live run now checks every one, 0 hits left. 8, 9, 10 `NoFSharp` — 9 samples, 7 tried in F#, 5 reasons corrected; not tried: `left-operator` (F# has `leftOuterJoin`) and the parent's landing merge (#6870). 11 `TRUNCATE` — 1 page, fixed. 12 `let` — 2 hits more in the landing samples, fixed. 13 remote contexts — 1 page, fixed. 19, 20 checks of the generator — every file and marker the pages include. 21 lists of databases against the provider flag — `materialized` only. 22, 23 contributor text — `docs/README.md`, `SampleAttributes.cs`, fixed.
  - evidence (TO-9), one row per statement:

    | Statement | Evidence |
    |---|---|
    | `app.config` is read on .NET Framework 4.7+ only | `DataConnection.Configuration.cs:44`, `Source/LinqToDB.Compat/README.md` |
    | `LibRed.Ado` needs .NET 10, no beta | `AccessProvider.cs:21`; nuget.org/packages/LibRed.Ado: 11.0.0 of 2027-01-01, `net10.0` |
    | Constants and bulk copy rows are text; ClickHouse takes no parameters | `MultipleRowsHelper.cs:79`, `ClickHouseSqlOptimizer.cs:23` |
    | ClickHouse: `enable_materialized_cte`, 26.3 | clickhouse.com/docs/reference/statements/select/with; clickhouse.com/blog/clickhouse-release-26-03 |
    | `Insert` / `Update` / `Delete` with a CTE | `CteTests.cs:611,652,682,2369-2375`, #3015 |
    | `BulkCopyAsync` blocks on five databases | `*BulkCopy.cs`: no asynchronous write (`OracleBulkCopy.cs:155`) |
    | F# reasons | probe job 4289, sample job 4298 |
    | `Truncate` is `DELETE` on six databases | no override of `BasicSqlBuilder.BuildTruncateTable` there |
    | One `SUM` with and without `let` | probe job 4289, six databases |
    | Interceptors in a remote context | invoked in `DataConnection` only |
    | SAP HANA client per framework | nuget.org/profiles/SAP-SE: `Sap.Data.Hana.Net.v8.0`, `.v10.0`; `SapHanaProviderAdapter.cs:32-35` |
    | `Microsoft.SqlServer.Compact` for .NET Framework | nuget.org/packages/Microsoft.SqlServer.Compact: 4.0.8876.1, .NET Framework 4.0 |
    | `AddLinqToDBContext` is `Scoped` by default | the method's signature |
    | `IndexHint` and `TableHint` on MySQL | `MySqlSqlBuilder.cs:610-620` |
    | SQLite `RIGHT JOIN`, `FULL JOIN` | sqlite.org/releaselog/3_39_0.html, item 1 |
    | Binary columns in a merge from a list | the old page; `MergeTests.Types.cs:73-75` leaves them out on the three databases |
  - mutations: empty sample red, unlisted F# snippet file red, `update-set` without a change red in C# and in F#, at the tree of job 4299. No product code.
  - re-derives: P7 (four rows), TO-3 (three more refusals), TO-6 (stays for the tables) and TO-9 (new, for the statements beside them), U-2 (a stated reason is no proof: 7 of 9 were tried), D-4 (an F# snippet file has to be in the project).
  - The pull request's description follows in the same push: the table claim on DuckDB and YDB, the samples without F# and their pull requests, and the overlaps with #6581, #6574 and #6733.

## P12 Critic verdict

**Current verdict: weak, answered**

**Round 1 (2026-12-26, `fable`) — weak**

No disproof of D-1; gaps in P7 (anchors and pages linked from `Source/`, tests that read a table of contents), obligations that could not fail for their criterion (TO-1, TO-2, TO-5, TO-8), no reference set for D-4's scratch compile, the overview page's include of `README.md` undecided, two wrong claims in P1. All answered in A-1.

**Round 2 (2027-01-02, `fable`, the delta of A-6 and A-7) — weak**

Counts and provider lists matched the tree. Five objections, all answered in A-7: the drop of the `inet` / `cidr` row had evidence about other .NET types (the row is back); a wrong citation for `Access.Odbc`; two pages missing in the class search for parameters; TO-9 could not fail (the evidence table is new, and filling it found the `LibRed.Ado` release); G-09 claimed a read of edits made after it.
