# Work plan: feature-docs-sql-samples — Docs sample control: compiled C#/F# samples with generated SQL per database

**Tier:** L  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** feature/docs-sql-samples
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Tier L because it spans DOCS and BUILD (two workflows). No product code changes. Follow-up branches: `feature/docs-cli-reference` (independent), `feature/docs-article-rewrite` (stacked on this one, converts the remaining articles).

## P1 Problem

- Documentation samples are typed by hand twice, as C# and as SQL, and nothing compares the two with linq2db. The window functions article shows SQL for SQLite only (`window-functions-(analytic-functions).md`: "the SQL in this article is what `LINQ To DB` generates for SQLite").
- The landing page shows SQL for five databases, but it is pasted from a generator that is not compiled where it lives (`docs/tools/sql-demo/SqlDemoGenerator.cs`), has to be copied into `Tests.Playground` to run, and is run by no CI job. A linq2db change that alters the SQL leaves the page wrong, and every check stays green.
- No page shows an F# sample beside the C# one, and no check would notice the two drifting apart.
- Nothing proves that the shown SQL runs on the named database.

## P2 Success criteria

- SC-1 A docs article shows a sample with one include line, and the control offers C#, F# and SQL with a database picker. → TO-1, TO-2
- SC-2 The database list comes from the sample, else from its article's class (`[Article]`, A-1), else from `_sampleDatabases` in `docfx.json`. → TO-3
- SC-3 A database that does not support the sample shows the placeholder text (the sample's own, or the default), and the generator fails when that database does translate it. → TO-4
- SC-4 The generator fails on: a missing F# twin without a reason, a C#/F# SQL difference without a reason, a stated difference that no longer exists, a duplicate id, a sample no page uses, an unknown database, a database that refuses a sample without being marked, a text that the page would change (A-4). → TO-5
- SC-5 For the five current databases the landing page shows the SQL it shows today, whitespace aside, except the Temp Table pane, whose hand-written comments go away, and any pane marked `KnownIssue` (D-8), each listed in P10. → TO-6
- SC-6 Every sample runs on every database it lists: the SQL sent equals the SQL shown, and the C# and F# versions return equal rows, at least one (a sample without an F# version has only the SQL check, P10). → TO-7
- SC-7 Both checks run in CI: the offline one on every pull request; the live one on pull requests that touch the samples, on the pull request into `release` (so before a tag exists), and before a deploy. → TO-8
- SC-8 The control works with the keyboard, remembers language and database across pages, and keeps a preference when a sample lacks that database. With JavaScript off, an article shows every variant with a label, and the landing demo switches language, tab and database through its radios. → TO-2
- SC-9 A database that the generator renders but the server refuses is never shown as working: it carries a known-issue marker with an issue link, and the live run fails once the server accepts it. → TO-10
- SC-10 SQL for databases other than a sample's first one does not enter the site's search index. → TO-11

## P3 Constraints & anti-goals (M/L)

- No change under `Source/` or `Tests/`. An engine or F# package defect found on the way is reported and gets its own PR.
- Nothing new is packed or published: the sample projects are not packable, and generated includes are gitignored.
- `docs/build.ps1` stays runnable offline after the first docfx download: rendering opens no connection.
- `docs/build.ps1 -ArticlesOnly` stays a matter of seconds once the samples are built.
- The site keeps working without JavaScript. The landing demo stays usable there through its CSS-only radios, as now.
- Existing URLs and anchors do not change in this PR.
- Workflows use GitHub-owned actions only, pinned by SHA (repository policy).

## P4 Unknowns (M/L)

- U-1 Does an include work inside the landing page's HTML blocks, in an article and in a list item? — resolved-by probe: docfx built all three to the same `<pre><code class="lang-…">` markup (scratch site with the pinned docfx, 2026-12-25)
- U-2 Does a missing include fail the build? — resolved-by probe: docfx warns `include-not-found`; CI runs `-WarningsAsErrors`
- U-3 Is F# highlighted by the docfx theme? — resolved-by scout: the bundled highlight.js (`es-SW5M7S7F.min.js`) registers `fsharp`
- U-4 How do the extra SQL variants stay out of the search index? — resolved-by scout: the pinned docfx skips an element with a `data-search-ignore` attribute (`ExtractSearchIndex.ExtractTextFromNode`); `data-searchable="false"` has no effect (probed)
- U-5 Does F# translate association, CTE, `Sql.Window`, merge, upsert and temp table samples? — resolved-by probe: yes offline on PostgreSQL, MySQL, Oracle, SQLite, DuckDB and Firebird dialects against the 2026-12-17 build (`Merge` is refused on MySQL and SQLite, as in C#); on SQL Server only sub-query and CTE samples were rendered; ClickHouse was not (the script lacked a driver dependency). TO-5 and TO-7 cover all eight
- U-6 Do F# overloaded window functions compile with a plain lambda? — resolved-by probe: no (FS0041 on `Sum`); `fun w -> w.PartitionBy(x) :> IDefinedFunction` with `open type LinqToDB.WindowFunctionBuilder` compiles and translates. `RowNumber`, `NTile` and `Lag` need no cast; `Count` with an empty window was probed with one. The article says so once
- U-7 Is any F# translation gap caused by linq2db? — resolved-by probe: yes, one. A captured query that projects a record with its fields out of declaration order loses a sub-query over it from the SQL: `FSharpQueryExpressionInterceptor.ProcessExpression` rewrites the `Query` stage only (`:417`) and skips `ExposedQuery`, where a captured query becomes visible. Fields written in declaration order (alphabetical for anonymous records) avoid it. The CTE sample writes them in order; the defect is reported to the user, fixed in its own PR if they agree
- U-8 Does `CreateTempTable` run through a capture connection? — resolved-by probe: yes on six dialects, four commands each (create, insert, select, drop)
- U-9 Is the captured temp table SQL true for databases with a provider-specific bulk copy? — resolved-by scout: no. A real SQL Server connection uses `SqlBulkCopy` and sends no `INSERT`, so the sample lists SQLite only, as the page does today
- U-10 Can aliases be normalized without hiding a real difference? — resolved-by design: aliases are renamed by order of first appearance, an injective mapping, so two texts are equal afterwards only if they differ in alias names alone. An alias is recognised by position, not by name: a table alias where it is declared after a table or sub-query, a column only under a qualifier whose sub-query declares it. That failed for a CTE without a column list (ClickHouse), whose uses are not traced back to it: its column aliases are compared as written (A-4). A real column with the same name as an alias is left alone; TO-9 tests it
- U-11 Do the six servers fit one hosted runner's memory? — resolved-by design: not measured. The first run on the draft PR decides; if they do not fit, Oracle moves to a second named job, not a matrix, because a skipped matrix job reports under its unexpanded name
- U-13 Do the sample projects compile with the repository's signing? — resolved-by scout: no. `Directory.Build.props:57` signs every project, and unsigned drivers then raise CS8002, which `Tests/linq2db.Providers.props:5` suppresses and `Examples/Directory.Build.props:5` avoids by `SignAssembly=False`. E-1 does the latter
- U-14 Can the generator be built in the `docs` job in Release? — resolved-by scout: only with `-p:RunAnalyzersDuringBuild=false -p:EnforceCodeStyleInBuild=false`, as the existing F# pre-build (`docs/build.ps1:111`), because the props of E-1 do not reach the referenced linq2db projects
- U-15 How are identity columns seeded with known ids on eight databases? — resolved-by design: tables are new, so single-row inserts in id order give 1..n; ClickHouse has no identity and is seeded by `BulkCopy` with `KeepIdentity` and `BulkCopyType.MultipleRows`, the only mode that writes the id there (`MultipleRowsHelper.cs:44`; the provider-specific one skips the column, `ClickHouseBulkCopy.cs:164`). The seeder reads the ids back and fails on a mismatch, so a wrong assumption cannot pass
- U-12 Does SQL rendered offline for a pinned dialect version equal what a live server gets? — resolved-by design: the live run uses the same pinned dialects (no `AutoDetect`), and TO-7 compares the texts

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Samples are compiled projects, rendered to include files

- **chosen:** `docs/samples/{CSharp,FSharp,Generator}`; the generator writes `docs/source/samples/<article>/<sample>.md`, an article includes it.
- **rejected:** a docfx plugin or Markdig extension — needs a fork change and a linq2db reference inside docfx; committed generated files — they drift, and review shows noise; NUnit tests under `Tests/` — couples docs to the test harness and its providers.
- **why this:** docfx already fails on a missing include, and the compiler checks the samples.
- **failure mode of the choice:** a build of docfx alone, without `build.ps1`, finds no includes. `docs/README.md` states the order.

### D-2 — Rendering is offline, running is separate

- **chosen:** the default run writes includes, `--check` does the same validation and writes nothing, both with pinned dialects and a capture connection; `--live` runs the samples against servers.
- **rejected:** generating SQL from live servers in the docs build — the Windows docs job has no Linux containers, and a local docs build would need six databases; no live run — nothing would prove the SQL runs.
- **why this:** SQL generation needs no server, so only the proof needs one.
- **failure mode of the choice:** a PR that touches only `Source/` skips the live job and can merge SQL no server has seen. The pull request into `release` runs it whatever it changes, before the tag exists, when a fix is still possible. The run before a deploy repeats it on the tag; a container that failed to start is cured by re-running that job.

### D-3 — What is shown is what is sent

- **chosen:** a query sample's SQL comes from `IExpressionQuery.GetSqlQueries` with `InlineParameters`; an executing sample's from the capture connection. The live run records the commands and compares them with the shown text.
- **rejected:** everything through the capture connection — an empty reader makes some materializers throw; hand-written SQL with a comparison — two sources again.
- **why this:** the first is the documented `ToSqlQuery` path, and the second already serves the Upsert tab.
- **failure mode of the choice:** a query that runs several statements (eager loading) has more than one text; the generator joins them in order, and the live comparison covers it.

### D-4 — C# and F# are compared by normalized SQL

- **chosen:** compare per listed database, after renaming table and derived-column aliases by order of appearance; the column aliases of a CTE without a column list stay as written (A-4). A sample may state a reason for a difference; the control then shows F#'s own SQL, and the generator fails once the texts agree.
- **rejected:** comparing result rows only — misses a sub-query that runs separately, which is exactly U-7; comparing raw text — F# names aliases `after_1`, `Item1`.
- **why this:** it is the validity check the user asked for.
- **failure mode of the choice:** a linq2db change can make the two diverge in a PR that touches neither sample. That PR's `build` job fails with the two texts in the log.

### D-5 — The control is custom markup, not docfx tabs

- **chosen:** plain panes with `data-lang` / `data-db`, a toolbar added by `main.js`, state in `localStorage`.
- **rejected:** docfx dependent tabs (`#tab/sql/mysql`) — they repeat the C# pane per database, cannot fall back when a sample lacks a database, and offer no picker.
- **why this:** one pane markup serves the articles and the landing demo. Without JavaScript the two differ: article panes stack with labels; on the landing page the existing CSS radios choose the pane (8 tabs, 5 databases, plus a new C#/F# pair), because stacking them there would give about 50 panes.
- **failure mode of the choice:** a flash of stacked panes before the script runs. `@media (scripting: enabled)` hides all but the first pane until then, so if `main.js` fails to load an article still shows the C# code but offers no SQL (P10).

### D-6 — Sample projects opt out of the repository's analyzers

- **chosen:** `docs/samples/Directory.Build.props` imports the root file, sets `TargetFrameworks` to `$(LatestTargetFramework)`, turns analyzers and doc files off, and keeps compiler warnings as errors.
- **rejected:** analyzers on — naming, culture and async rules would bend displayed code; a separate solution — `build.yml` would not compile it.
- **why this:** sample code is written for readers; compiler warnings still count.
- **failure mode of the choice:** a sample may show code that linq2db's own `L2DB1xxx` rules report. Accepted, see P10.

### D-7 — The live run resets state around every sample that changes data

- **chosen:** the runner creates the shop tables with `CreateTable<T>` from the C# model and seeds them from one shared data set (U-15). Query samples share that state. Before each run of an executing sample, for C# and for F# separately, the tables are dropped, created and seeded again, and after it their contents are the result that is compared, or the rows that the sample returns (A-6).
- **rejected:** a transaction rolled back — ClickHouse has none, and DDL commits implicitly on MySQL and Oracle; a schema per language — not available on SQLite or Firebird; hand-written DDL per database — eight scripts to maintain.
- **why this:** it is the same on all eight databases and uses linq2db alone.
- **comparison:** rows are compared as a multiset, since a sample without `ORDER BY` has no order. Values are matched by member name, by position when the F# sample returns a tuple; `option` and `Nullable` compare as null or value.
- **failure mode of the choice:** an executing sample costs two extra schema rebuilds per database. There are two of them on five databases in this PR, and Temp Table on SQLite.

### D-8 — A server's refusal is a known issue, not an unsupported database

- **chosen:** the attribute has `Unsupported` (linq2db refuses the sample; checked offline) and `KnownIssue` (linq2db renders it, the server refuses it; needs an issue link and a fragment of the expected server error; checked live). Any other failure of a marked sample, such as a lost connection or a failed table creation, still fails the run. Both show a placeholder instead of SQL.
- **rejected:** dropping the database from the sample's list — hides the defect from the reader; showing the SQL anyway — SC-6 would be false.
- **why this:** only Upsert and the SQL Server merge were ever run on a server (`SqlDemoGenerator.cs:285-288`), so such a case is likely.
- **failure mode of the choice:** the marker can become a habit. Each one needs an issue, and I report it to the user before adding it.

## P6 Edit-points

- E-1 `docs/samples/Directory.Build.props` — new: target framework, not packable, analyzers off (D-6), `SignAssembly=False` and no `Source/Shared/*.cs`, both as `Examples/Directory.Build.props` (U-13)
- E-2 `docs/samples/CSharp/**` — new: `ShopDb` model, seed data, `SampleAttribute`, one file per article (`Landing.cs`, `WindowFunctions.cs`)
- E-3 `docs/samples/FSharp/**` — new: the model as records, the same samples, paired by id
- E-4 `docs/samples/Generator/**` — new: registry and validation, dialect list, capture connection, SQL layout, alias normalizer, include writer, `--check`, `--live`
- E-5 `linq2db.slnx` — add the three projects to the docs solution folder
- E-6 `docs/Docs.csproj` — exclude `source/samples/**` from the globbed items
- E-7 `docs/source/docfx.json` — `_sampleDatabases` in `globalMetadata`
- E-8 `docs/source/.gitignore` — ignore `samples`
- E-9 `docs/build.ps1` — run the generator before docfx in both modes, built with `-c Release` and the F# pre-build's two analyzer flags (U-14), after that pre-build in the full mode; clean `docs/source/samples` first
- E-10 `docs/source/templates/custom/public/main.js`, `docs/source/templates/custom/public/main.css` — the control, and the landing demo on the same markup
- E-11 `.github/workflows/build.yml` — `--check` after "Build solution"
- E-12 `.github/workflows/docs.yml` — a `samples` output of the change detection, the "Run samples" Linux job with its own spelled-out `if` (routes in P7), `deploy` needs both jobs' success, the header comment
- E-13 `Build/CI/docs-sample-databases.sh` — new: starts the servers in parallel and waits for them
- E-14 `docs/source/index.md` — the demo's panes become includes; the F# option
- E-15 `docs/source/documentation/sql/window-functions-(analytic-functions).md` — samples become includes on the shop model
- E-16 `docs/tools/sql-demo/**` — removed, replaced by E-4
- E-17 `docs/README.md` — how to add a sample, the attribute's parameters, local live runs; drops the `tools/sql-demo` pointer

## P7 Impact map (M/L)

- `linq2db.slnx` consumers: `build.yml` "Build solution" and "Pack solution", `Build/Azure/pipelines/templates/build-job.yml` — the new projects build there in Release on Windows; `IsPackable=false` keeps them out of the pack — covered by E-1, E-5
- `Directory.Build.props:231` — `TargetFrameworks` defaults to every library TFM; overridden for the samples — covered by E-1
- `Directory.Build.props` `Compile Include="Source/Shared/*.cs"` — would reach the two new C# projects; removed there, as in `Examples/` — covered by E-1
- `Directory.Packages.props:156-190,236-237` — every driver needed (ClickHouse.Driver, Firebird, SqlClient, Sqlite, MySqlConnector, Npgsql, Oracle Core, DuckDB full, FSharp.Core) already has a version — out-of-scope
- `docs/Docs.csproj` — globs `docs/**` for Solution Explorer and would list the generated includes — covered by E-6
- `docs/source/docfx.json` content globs — `api/**`, `documentation/**`, `toc.yml`, `*.md`: `samples/**` matches none, so includes are not published as pages — out-of-scope
- `docs/build.ps1` callers — `docs.yml` "Build site", the release prep's docs build, contributors: same command line, one more step — covered by E-9
- `docs/source/docfx.articles.json` — written beside `docfx.json` by every `-ArticlesOnly` run (A-1); gitignored, and no content glob of `docfx.json` matches it — covered by E-8, E-9
- `docs.yml` change detection — already matches `docs/`, so a samples-only PR builds the site; the live job needs its own narrower output — covered by E-12
- `docs.yml` `deploy` condition — names `needs.build.result` only; must also require the live job's success on both deploying routes, release and dispatch — covered by E-12
- `docs.yml` route: pull request touching `docs/samples/`, `docs/source/docfx.json`, `Build/CI/docs-sample-databases.sh` or a script that the job uses (`docker-liveness.sh`, `docker-pull.sh`, `free-disk-space.sh`, `mssql-wait.sh`), `Directory.Packages.props` or `docs.yml` — live job runs — covered by E-12
- `docs.yml` route: pull request into `release`, any files — live job runs — covered by E-12
- `docs.yml` route: any other pull request — live job skipped; it is not a required check, and a skipped job satisfies one — covered by E-12
- `docs.yml` route: `changes` fails — live job runs, as the build does — covered by E-12
- `docs.yml` route: release, or dispatch with `deploy` — runs only when `latest` answers true, like the build; `deploy` waits for both. When it answers false all three are skipped — covered by E-12
- `docs.yml` route: dispatch without `deploy`, with or without `guard_tag` — live job runs beside the build, nothing deploys — covered by E-12
- `docs.yml` route: re-run of failed jobs — `deploy` sees the re-run's results, and a re-run of `deploy` alone keeps the earlier ones — covered by E-12
- `docs.yml` implicit `success()` — skipped `changes` or `latest` would skip the live job; its `if` starts with `!cancelled()` like the two existing ones — covered by E-12
- `main.css:996-998` — comment points at `SqlHtml.MaxWidth in docs/tools/sql-demo` — covered by E-10
- `main.js` scroll observer — selects `pre > code, pre.demo-code`; the demo's `pre.demo-code` disappears, `pre > code` still matches — covered by E-10
- `main.css` `.hljs` colours — light theme only, so the demo's dark palette (`.code-*`) must be applied to highlighted code inside `.demo-container` — covered by E-10
- `.claude/scripts/release-notes-draft.ps1` — edits `index.md` between `rn:latest` markers, which stay — out-of-scope
- `.claude/docs/**`, `.claude/skills/**`, `.claude/scripts/**` — searched `sql-demo`, `SqlDemoGenerator`: no hits — out-of-scope
- `Build/**`, `*.props`, `.github/**`, `Tests/**` — searched `docs/` and `Docs.csproj`: only `docs.yml`, a test comment and the analyzer docs test read the folder — out-of-scope
- `Layout sweep` job — reports added `#region` and one-line chains in C# as errors, F# excluded; samples use `// <sample>` markers and one call per line — covered by E-2, E-4
- Links into the window functions article, `analyzers/L2DB1001.md` among them — every heading is kept; docfx reports `InvalidBookmark` otherwise — covered by E-15

## P8 Test obligations (M/L)

- TO-1 `docs/build.ps1 -WarningsAsErrors` succeeds, and every include of the landing page and the article renders its panes — providers: n/a — proof: characterization
- TO-2 The control in Edge and Firefox on the served site: C#, F#, SQL, picker, keyboard only, remembered choice on a second page, a sample without the chosen database, light, dark and 375 px; an article with JavaScript off (all panes, labelled); the landing demo with JavaScript off (radios switch language, tab and database); both with `main.js` blocked (C# readable, landing radios work) — providers: n/a — proof: characterization
- TO-3 A sample with no database list, whose article has none either, renders `_sampleDatabases`; changing that list changes the output, and a sample or an article with its own list keeps it — providers: n/a — proof: control
- TO-4 Merge on MySQL and SQLite shows the placeholder; marking PostgreSQL as unsupported makes `--check` fail — providers: offline dialects — proof: control
- TO-5 One mutation per SC-4 failure, each making `--check` fail with its own message: F# twin removed, F# filter changed, stated difference that no longer exists, duplicate id, unused sample, unknown database, refusal not marked, a string, a `--` comment or a string that reads like a long `VALUES` list that the layout would change — providers: offline dialects — proof: control
- TO-6 The generated landing SQL equals the text committed on master after removing whitespace and markup, for all 7 generated tabs on 5 databases, except panes marked `KnownIssue` — providers: offline dialects — proof: characterization
- TO-7 `--live` passes on every listed database; each of these mutations makes it fail: a changed shown text, a changed F# filter, the reset before the F# upsert removed (the quantity is added twice), a seeded id off by one, a filter that matches no row, and two that leave the SQL equal and change only the F# rows: two result members swapped after reading, and one row duplicated; for a sample that returns the rows it read (A-6), one row removed after reading and a join that finds nothing — providers: SQL Server, PostgreSQL, MySQL, Oracle, SQLite, ClickHouse, DuckDB, Firebird — proof: control
- TO-8 The routes of P7. Run for real: the draft PR (`build` runs `--check`, `docs` runs the live job). Evaluated as a truth table over the job conditions, since they need a tag, a merge or a manual run: dispatch without `deploy`, other PR, PR into `release`, failed `changes`, release and deploying dispatch with `latest` true and false, `deploy` with either job failed — providers: n/a — proof: control
- TO-9 The normalizer: two texts that differ in alias names are equal; texts that differ in a column, a swapped alias use, a join condition, or a real column named like an alias are not; each quoting style once (`[]`, `""`, backticks, unquoted) — providers: n/a — proof: control
- TO-10 A `KnownIssue` marker on a database that runs the sample makes `--live` fail, and so does one whose expected error does not match the actual failure (forced by a sample over a table the seeder does not create); one without an issue link or an expected error makes `--check` fail; a marked sample shows its placeholder — providers: SQLite, SQL Server (`range-offset`, the one marked sample) — proof: control
- TO-11 After a full build, `index.json` contains a text unique to a sample's C# pane and does not contain one unique to its MySQL pane; without `data-search-ignore` it does — providers: n/a — proof: control

## P9 Verification gates

- G-01: blocked — CI: the docs build and the live run on all eight databases for `ef5f9b82f`, the commit of A-6. Before it, pass (2027-01-01) at `794ad444c`, docs run 53068126162: "Build docs" green; "Run samples" SQL Server 18, PostgreSQL 18, MySQL 16, Oracle 20, SQLite 17, ClickHouse 10, DuckDB 11, Firebird 10 samples, 0 errors, the same counts as before A-4. The mutations for A-4 are in its proof. What follows was measured at or before `9256495e5`.
  Controls run by the implementing session on 2026-12-25 against the tree of `bb2afb499`, read back from its log; the site checks repeated on the site CI built for `b61511b39` (docs run 51853231658).
  — TO-1: CI `docs/build.ps1 -WarningsAsErrors`: 0 warnings, 21 samples good; green again at `9256495e5` (docs run 53051730516). `-ArticlesOnly`: after a full build it takes 18 s and gives 0 warnings; both pages have all their panes (2027-01-01, a Windows server).
  — TO-2: the click test (28 lines) passes in Edge and Firefox. Read on screenshots: the article without JavaScript and with `main.js` blocked, the landing page without JavaScript (Firefox); the landing page with `main.js` blocked, dark, and 375 px for both pages, without a page-wide scrollbar (Edge). Every button and picker takes focus and shows the browser's focus ring. Keys were not pressed (P10).
  — TO-3: a changed default list moves only the samples that name none. TO-4, TO-5: 10 mutations, each with its own message, exit 1. TO-7, TO-10: 7 live breaks on SQLite and SQL Server, among them the resets between the C# and F# runs, plus a seed id mismatch; each reported, no error about another sample. The placeholders of `range-offset` (SQL Server), Merge (MySQL, SQLite), `IGNORE NULLS` and the missing F# Merge are on the built pages.
  — TO-6: 33 of 33 SQL panes of master's landing page are on the CI-built one. TO-9: `SqlNormalizerCheck` runs in every generation.
  — TO-8: 13 event routes and 8 path cases as a truth table; the pull request route ran for real.
  — TO-11: on the full `index.json` (2510 pages) the C# text and the first database's SQL are present, the MySQL SQL and placeholder are not.
  — TO-7 on CI: SQL Server 18, PostgreSQL 18, MySQL 16, Oracle 20, SQLite 17, ClickHouse 10, DuckDB 11, Firebird 10 samples, 0 errors; all six containers fit one runner (U-11). At `9256495e5`: the same counts, 0 errors (run 53051730516); `--check` runs in "Build and pack" (run 53051730529).
- G-02: n/a — nothing under `Source/` or `Tests/` changes; there is no baselines branch.
- G-03: n/a — no public surface.
- G-04: n/a — no public surface.
- G-05: n/a — the samples target one framework; no library code changes.
- G-06: pass (2027-01-01) — every changed file belongs to an edit-point (`-Action reconcile`: 38 covered, 0 unplanned).
- G-07: pass (2027-01-01) — nothing under `Tests/Tests.Playground` in the diff.
- G-08: n/a — no core change.
- G-09: pass (2027-01-01) — code-reviewer on the whole diff at `9256495e5`, then code-reviewer on `9256495e5..794ad444c` and on `ebd69eeb0` (the commit of A-5), then code-reviewer on fable on the fix of A-6; what it led to was read by critic round 8; covers: A-1, A-2, A-3, A-4, A-5, A-6. No blocker or major since the first read.
- G-10: pass (2027-01-01) — the description was read against `794ad444c` and corrected.

## P10 Adjudicated (M/L)

- The Temp Table tab stays on SQLite: other providers bulk copy without SQL (U-9), so a text for them would be untrue.
- The F# window samples carry `:> IDefinedFunction` on overloaded functions: F# overload resolution needs it (U-6), and hiding it would show code that does not compile.
- linq2db's own analyzers do not run on the samples: they load through the repository set that D-6 turns off, and review reads the samples anyway.
- With `main.js` blocked an article offers no SQL: the C# code stays readable, and the same script drives the site's other custom controls, so this adds no new dependency.
- The landing page keeps its five databases. ClickHouse, DuckDB and Firebird appear only in samples that list them, which in this PR are the window function samples.
- A pull request that changes only `Source/` does not run the live job: 10 to 15 minutes on every engine pull request buys little, since `--check` already compares C# with F# there and the pull request into `release` runs it.
- A sample that renders but is refused by a server is reported to the user first and marked `KnownIssue` with an issue link (D-8). It is never dropped from the list silently.
- The live run does not exercise the insert branch of the landing Merge: both of its source rows match seeded products. Its SQL is accepted by the server all the same, and identity triggers (Oracle, Firebird) would replace the id it supplies.
- The landing Merge has no F# version, so nothing compares its resulting rows: the live run checks only that the shown SQL is sent and accepted. The defect behind it is fixed by [#6870](https://github.com/linq2db/linq2db/pull/6870); the F# version is added after that merges. `NoFSharp` has no check that the reason still holds, unlike `KnownIssue`: it is one sample, and the text says what does not work.
- The live run uses `mysql:latest` and `clickhouse/clickhouse-server:latest`, and a deploy waits for it. An image that breaks the script or a sample after a tag exists would block the deploy of that tag. Raised in the review of 2027-01-01 and left as it is by the maintainer: the problem does not exist yet.
- The landing demo's radios and CSS rules are checked by nothing: a database added to `_sampleDatabases` without them has a pane that nobody can open. `docs/README.md` lists the steps; tying the generator to the page's markup is not worth it.
- F# readers are told about `linq2db.FSharp` and `UseFSharp()`, and all readers about inlined values, in the next PR (#6821), which has the pages for it.
- The next PR (#6821) inherits the checks of A-4 when it merges this branch. By reading its samples at `7d03dc91c`: no string has a line break, a backslash or an apostrophe, and no CTE sample lists ClickHouse. Whether one of its queries returns no rows shows only in its live run.
- A backslash before a quote is refused on every database, also where it is no escape (`'C:\'` on SQL Server): a loud error, and no sample has one.
- "Shown is sent" has one exception: a long `VALUES` list is cut to its first and last rows (Temp Table shows `(1), (2), …, (500)`). The token comparison runs on the cut text, and only the rows that "…" stands for are not compared (A-6). Two long lists in one command and a `--` comment that ends with a blank are refused: loud, and no sample has one.
- Two queries that swap the names of columns which a sub-query only passes on can compare as equal. The class comment says so, no sample has the shape, and the live run compares the rows. Decided by the maintainer on 2027-01-01, against tracing such columns too. `TOP … WITH TIES` in a sub-query would be reported as a difference: loud, and no sample has it.
- SQL is opened per sample and not remembered; only the language and the database are (SC-8). Copilot asked for a shared SQL view; the maintainer kept it: a reader who opens one sample's SQL still sees code in the others.
- Not checked by hand: walking the control with real key presses (the buttons and the picker are native elements in document order, and take focus), and a manual run of the docs workflow without `deploy` (its conditions are in the truth table).

## P11 Amendments (M/L)

- **A-1 (2026-12-25, implementation).**
  - The landing Merge has no F# version (`NoFSharp`). `{ target with … }` in `UpdateWhenMatched` also sets the columns it copies, the identity key among them, while the same expression in `Update` does not. It is a defect of the F# package's rewriter (`RewriteUpdate` in `FSharpQueryExpressionInterceptor.fs` handles only `Update`), not of the engine, and is out of this pull request (no `Source/` change here); the F# pane says what does not work.
  - Added to D-1's parameters: a class-level `[Article(name)]` with `Databases` and `SqlWidth`, so an article's list is written once; `NoFSharp` is text for the reader, not an internal reason.
  - TO-9 runs inside the generator on every generation (`SqlNormalizerCheck`), not once by hand.
  - E-1 sets the singular `TargetFramework`: `dotnet run` asks for a framework when only `TargetFrameworks` is set.
  - `docs-sample-databases.sh` (E-13) writes the connection strings file too, so ports and passwords are in one place.
  - `build.ps1 -ArticlesOnly` writes its configuration to `docs/source/docfx.articles.json` (gitignored): docfx resolves `~/` from the folder of the configuration file, so the includes were not found from `.build/`.
  - `range-offset` carries a `KnownIssue` for SQL Server ([#6707](https://github.com/linq2db/linq2db/issues/6707)): `RANGE` with a value offset is generated, and the server refuses it.
  - re-derives: SC-2 and TO-3 (three levels of database lists), SC-6 and TO-7 (Merge has no rows to compare, P10), D-1 (its parameters), D-8 (used once, for `range-offset`), P7 (the `docfx.articles.json` row).
- **A-2 (2027-01-01, reconciliation of `b61511b39`).** The sample projects turn analyzers off with `RunAnalyzers` instead of `RunAnalyzersDuringBuild` (E-1): the Azure build passes the latter as a global property, which a project file cannot override, and the samples then broke rules such as one type per file. A-1 was implemented in `bb2afb499`; this in `b61511b39`.
  - re-derives: D-6 (analyzers off, compiler warnings still errors: unchanged, only the property differs), U-14 (the two command-line flags of E-9 are still needed, because the properties of E-1 do not reach the referenced linq2db projects), P7's `linq2db.slnx` row (the Azure build is the consumer that failed; it is green at `b61511b39`).
- **A-3 (2027-01-01, merge of master 926409b7f, `9256495e5`).** No conflict. Master renamed the .NET Framework target to a property, changed the framework folder in the docfx reference list, removed one package row and added solution folders. It also brought engine changes that can alter SQL (#6722, #6725, #6712, #6453, #6448, #6711, #6836).
  - re-derives: U-12, TO-1 and TO-7 for the merged engine, by the runs at `9256495e5` in G-01: the docs build generates every sample and compares C# with F#, and the live job runs them. P7's configuration rows hold: searched the merge's changes to `docs/`, `Build/CI/`, `.github/`, `Directory.Packages.props` and `linq2db.slnx`, and `net462` in the files of this branch, no hit.

- **A-4 (2027-01-01, fixes of the review at `9256495e5`, implemented in `794ad444c`).** The review found no wrong content on the pages, but gaps in the checks:
  - `SqlLayout.FindProblem` (new, called for every shown command in every generation): the laid-out text has the same tokens as the command, and a command with a backslash before a quote is refused, because neither the layout nor the tokenizer sees where such a string ends. Until now nothing compared the text on the page with the text that is sent. `SqlLayoutCheck` holds its cases.
  - The normalizer keeps the select list open after `CASE WHEN`, `WITHIN GROUP` and `DISTINCT ON`, and compares the column aliases of a CTE without a column list as written. Five cases are added to `SqlNormalizerCheck`.
  - On a database with a known issue the C# and F# SQL are compared too; only the display is replaced.
  - Live run: a sample without rows is an error, a failure outside the run of a sample names it and the next sample still runs, and a row that is null or an F# option is compared as a value.
  - `range-offset` lists SQL Server last, so the SQL view starts with PostgreSQL and the search index has its SQL (SC-10: the first database is the indexed one).
  - `docs.yml`: the live job also runs for the four scripts it shares with the provider tests.
  - Article: three sentences corrected. `docs/README.md`: new article, landing demo, `SqlDiffers`, the ignored file for connection strings, the deploy's condition, and an example that returns rows. `main.css`: two unused rules removed.
  - re-derives: SC-4 and TO-5 (one more generator failure), D-4, U-10 and TO-9 (the alias rules, by the new cases), D-3 and SC-6 (what is shown is what is sent, now for the laid-out text too), D-8 (a known issue hides the SQL, not a difference), D-7's comparison rule (`option` and null rows), TO-7 (no rows is a failure), P7's route for pull requests and TO-8 (four more files), SC-10 and TO-11 (the indexed pane of `range-offset`).
  - classes: an alias that is renamed while its uses are not traced: the CTE was the reachable member, and an unqualified alias in `ORDER BY` or `GROUP BY` is the second, for which no case is known. A third, found by probes of the code review: a column that a sub-query only passes on (`SELECT s.Total FROM (…) s`), see P10. A sample whose first database shows a note: `range-offset` was the only one, and no check keeps it so.
  - proof: on the tree of `794ad444c` before it was committed: `--check` 21 samples good; live SQLite 17 and DuckDB 11 samples, 0 errors. Nine mutations, each caught by its own message: the backslash rule removed, the token comparison removed, a ClickHouse sample with an escaped quote, `CASE WHEN` / `WITHIN GROUP` / `DISTINCT ON` reverted, the CTE rule reverted, the CTE column list ignored, an F# sample that differs on a known-issue database, a sample without rows, a sample that throws outside its run (all others still ran). Null and option rows: the row comparison alone, called with such rows, threw on a null row and described an option by its properties before, and compares both as values now. Workflow pattern, run alone on 14 paths: 9 start the live job, 5 do not. First SQL pane of `range-offset.md`: PostgreSQL, without `data-search-ignore`. Full docs build, run before the last correction of the backslash rule: 0 errors; the docs build of the commit repeats it.

- **A-5 (2027-01-01, Copilot's comments and the code review of A-4, `ebd69eeb0`).** `main.js`: a choice made on the page wins over the stored one, so it also holds when storage is readable but full. Two sentences of the article reordered. The limit of the comparison is stated in the class comment of `SqlNormalizer`.
  - re-derives: SC-8 and D-5 (what is remembered is unchanged; an open page keeps its own choice instead of taking over one made in another tab, until the page is left: the next page takes the last choice saved).
  - proof: the `picked` object of the real `main.js` run in Node against a storage that works, one that refuses writes and one that is missing, and as two tabs over one storage: 3 of 10 checks failed before the change (two for a full storage, one for the open tab), none after.
  - critic: round 7.

- **A-6 (2027-01-01, Copilot's second review of `ebd69eeb0`, implemented in `ef5f9b82f`).** Three gaps in the checks, all confirmed; no page changes:
  - `SqlLayout.FindProblem` compares the text as the page shows it, the cut `VALUES` list included, instead of an uncut variant. Before, a string over several lines that reads like a long list lost lines unnoticed.
  - The tokenizer takes a `--` comment as one token. Before, wrapping could move its text onto a line that runs.
  - A sample that runs its query itself returns the rows, and the live run compares those. Temp Table returned nothing, so the unchanged shop was compared and SC-6 was not true for it. Every sample whose method is not declared to return `IQueryable` starts from a fresh shop and leaves one, and a result that is not enumerable, such as a number, is refused. Not caught, and no sample has it: a text as the result (its characters count as rows), and a method declared `IQueryable` that changes data and returns null (without an F# version its changes reach the next sample).
  - The live run reads the rows of a query sample from the query itself. Before, it put `Queryable.Cast<object>` on top, which linq2db translated too. This concerns every query sample on all eight databases.
  - re-derives: SC-6, D-7 and TO-7 (what is compared), SC-4 and TO-5 (two more texts that are refused), P10's line on the cut list. In #6821 the samples of `TempTables.cs` return nothing either and need the same change; its queue note says so.
  - classes: a command sample whose result is thrown away. In this PR Temp Table is the only one that reads; Merge and Upsert change the shop, which is compared (Merge has no F# version, P10).
  - proof: on the tree of the fix before it was committed, on a Windows server: `--check` 21 samples good; live SQLite 17 and DuckDB 11 samples, 0 errors. The two refused layout cases fail on the code of `ebd69eeb0`, and there an F# Temp Table that removes a row after reading passes the live run. With the fix that sample fails (7 and 6 rows), and so does a join that finds nothing. An upsert that also returns the stock passes, and without the reset it fails (quantity 8 and 13); one that returns a number is refused. The other six databases run in the live job of the commit (G-01).
  - critic: round 8.

## P12 Critic verdict (M/L)

- **Round 1 (2026-12-25, plan-critic on fable): `weak`.** No disproof of the design; six gaps, all accepted:
  1. The live gate ran only where nothing could be fixed, and one route had an obligation → live run on the pull request into `release`, a P7 row per route, TO-8 as a route table.
  2. E-1 did not compile with signing, and E-9 named no configuration or analyzer flags → U-13, U-14, E-1, E-9.
  3. No state isolation, comparison rule or schema creation for the live run → D-7, U-15, TO-7 mutations.
  4. No rule for a sample that renders but the server refuses → D-8, SC-9, TO-10, P10.
  5. Two descriptions of the page without JavaScript → SC-8, D-5, TO-2 cells, P10.
  6. The search index claim had no obligation → SC-10, TO-11.
  Leads: an alias named like a real column → U-10, TO-9; a skipped matrix job's name → U-11.
- **Round 2 (2026-12-25, same critic): `weak`.** Round 1 closed in full; four gaps in the new text, all accepted:
  A. The ClickHouse seed works in one bulk copy mode only → U-15 names it.
  B. `KnownIssue` could not tell a server refusal from another failure → D-8 pins the expected error, TO-10.
  C. D-8 contradicted SC-5 and TO-6 → both except marked panes.
  D. No mutation reached the row comparison alone → two in TO-7.
  Lead: the Merge insert branch is not exercised → P10.
- **Round 3 (2026-12-25, same critic): `holds`.** A-D and the lead closed, no contradiction. Its note on TO-10 is taken: the mismatch arm needs a forced server failure.
  Not checked by any round: Oracle v12's identity path, runner memory (U-11), image versions against the pinned dialects, `GetSqlQueries` text against sent text (TO-7 settles it).
- **Round 4 (2027-01-01, plan-critic on fable, on A-1 to A-3 and P9): `weak`.** No design block refuted, A-2 holds. Nine gaps in the records, all accepted:
  1. A-1 re-derived nothing, and Merge without F# left SC-6 and TO-7 untrue → A-1 `re-derives`, SC-6, P10.
  2. `NoFSharp` cannot go stale loudly and cited no fix → #6870, P10.
  3. SC-2 and TO-3 knew two levels of database lists → three.
  4. `-ArticlesOnly` had no recorded run after its configuration moved → G-01, P7 row.
  5. A-3 did not search `Source/` → A-3 names the engine changes and the runs that cover them.
  6. TO-2 cells without a run → run, except key presses (P10).
  7. The manual run of the workflow was an obligation nobody ran → truth table (TO-8), P10.
  8. TO-10 named SQLite only → SQL Server added; the placeholders were read on the built pages.
  9. The TO-7 cell did not name the resets → G-01.
  Leads handed to the code review: a C#/F# difference on a known-issue database is not reported (`SqlGenerator.cs:77`); no focus style of the control's own.
- **Round 5 (2027-01-01, same model, on A-4 and the answers to round 4): `weak`.** Nothing refuted; seven objections, all accepted:
  1. The rule for escaped quotes missed a string that ends with one and is followed by another string → any backslash before a quote is refused, with a case.
  2. G-01 said `pass` for evidence older than A-4 → blocked until the live run of the commit.
  3. Claims without a proof → null and option rows, the workflow pattern and the first SQL pane of `range-offset` are in A-4's proof.
  4. The line-break rule had no case of its own → removed: the token comparison covers the harmful case, and a string that stays as it is passes.
  5. `re-derives` missed SC-4, TO-5, D-4 and TO-8, and named no classes → added.
  6. Nothing on what #6821 inherits → P10.
  7. A case that guarded nothing → removed; the refused backslash is stated in P10.
- **Round 6 (2027-01-01, same model, on A-4 and the answers to round 5): `holds`.** All seven closed in the plan and in the code. One note, taken: the cut `VALUES` list → P10. Read only: the mutations and the runs are the implementing session's own.
- **Round 7 (2027-01-01, same model, on A-5): `weak`.** The script change is sound in every state walked; gaps in the records only, all accepted:
  1. The claim about two tabs had no check, and read as if it outlived the page → two checks, A-5 reworded.
  2. G-09 named a range without the commit of A-5 → the commit was read on its own, no findings.
  3. A-5 said that it had no critic round → this one.
- **Round 7, second pass (2027-01-01, same model, on the corrections): `holds`.** All four objections closed; the script before the fix was compared with the one at `794ad444c` and is the same. Real browser behaviour (back/forward cache) was not checked.
- **Round 8 (2027-01-01, plan-critic on fable, on A-6 and its code): `weak`.** No disproof, the code is right for every sample of this PR; four gaps in the records, all accepted:
  1. The change on the query path was not recorded, and SQLite alone does not prove it → A-6, G-01 waits for all eight databases.
  2. A text as the result is not refused → A-6.
  3. The reset goes by the declared return type, so a method declared `IQueryable` that changes data escapes it → A-6.
  4. TO-5 did not list the new refusals → added.
- **Round 8, second pass (2027-01-01, same model, on the corrections): `holds`.** All four objections closed. It ran nothing: the results in A-6 are the implementing session's own.
