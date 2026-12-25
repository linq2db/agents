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
- SC-2 The database list comes from the sample, or from `_sampleDatabases` in `docfx.json` when the sample names none. → TO-3
- SC-3 A database that does not support the sample shows the placeholder text (the sample's own, or the default), and the generator fails when that database does translate it. → TO-4
- SC-4 The generator fails on: a missing F# twin without a reason, a C#/F# SQL difference without a reason, a stated difference that no longer exists, a duplicate id, a sample no page uses, an unknown database, a database that refuses a sample without being marked. → TO-5
- SC-5 For the five current databases the landing page shows the SQL it shows today, whitespace aside, except the Temp Table pane, whose hand-written comments go away, and any pane marked `KnownIssue` (D-8), each listed in P10. → TO-6
- SC-6 Every sample runs on every database it lists: the SQL sent equals the SQL shown, and the C# and F# versions return equal rows. → TO-7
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
- U-10 Can aliases be normalized without hiding a real difference? — resolved-by design: aliases are renamed by order of first appearance, an injective mapping, so two texts are equal afterwards only if they differ in alias names alone. An alias is recognised by position, not by name: a table alias where it is declared after a table or sub-query, a column only under a qualifier whose sub-query declares it. A real column with the same name as an alias is left alone; TO-9 tests it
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

- **chosen:** compare per listed database, after renaming table and derived-column aliases by order of appearance. A sample may state a reason for a difference; the control then shows F#'s own SQL, and the generator fails once the texts agree.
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

- **chosen:** the runner creates the shop tables with `CreateTable<T>` from the C# model and seeds them from one shared data set (U-15). Query samples share that state. Before each run of an executing sample, for C# and for F# separately, the tables are dropped, created and seeded again, and after it their contents are the result that is compared.
- **rejected:** a transaction rolled back — ClickHouse has none, and DDL commits implicitly on MySQL and Oracle; a schema per language — not available on SQLite or Firebird; hand-written DDL per database — eight scripts to maintain.
- **why this:** it is the same on all eight databases and uses linq2db alone.
- **comparison:** rows are compared as a multiset, since a sample without `ORDER BY` has no order. Values are matched by member name, by position when the F# sample returns a tuple; `option` and `Nullable` compare as null or value.
- **failure mode of the choice:** an executing sample costs two extra schema rebuilds per database. There are two of them on five databases in this PR.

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
- E-5 `linq2db.slnx` — add the three projects under `/docs/`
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
- `docs.yml` change detection — already matches `docs/`, so a samples-only PR builds the site; the live job needs its own narrower output — covered by E-12
- `docs.yml` `deploy` condition — names `needs.build.result` only; must also require the live job's success on both deploying routes, release and dispatch — covered by E-12
- `docs.yml` route: pull request touching `docs/samples/`, `docs/source/docfx.json`, `Build/CI/docs-sample-databases.sh`, `Directory.Packages.props` or `docs.yml` — live job runs — covered by E-12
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
- TO-3 A sample with no database list renders `_sampleDatabases`; changing that list changes the output, and a sample with its own list keeps it — providers: n/a — proof: control
- TO-4 Merge on MySQL and SQLite shows the placeholder; marking PostgreSQL as unsupported makes `--check` fail — providers: offline dialects — proof: control
- TO-5 One mutation per SC-4 failure, each making `--check` fail with its own message: F# twin removed, F# filter changed, stated difference that no longer exists, duplicate id, unused sample, unknown database, refusal not marked — providers: offline dialects — proof: control
- TO-6 The generated landing SQL equals the text committed on master after removing whitespace and markup, for all 7 generated tabs on 5 databases, except panes marked `KnownIssue` — providers: offline dialects — proof: characterization
- TO-7 `--live` passes on every listed database; each of these mutations makes it fail: a changed shown text, a changed F# filter, the reset before the F# upsert removed (the quantity is added twice), a seeded id off by one, and two that leave the SQL equal and change only the F# rows: two result members swapped after reading, and one row duplicated — providers: SQL Server, PostgreSQL, MySQL, Oracle, SQLite, ClickHouse, DuckDB, Firebird — proof: control
- TO-8 The routes of P7. Run for real: the draft PR (`build` runs `--check`, `docs` runs the live job) and a dispatch on the branch without `deploy`. Evaluated as a truth table over the job conditions, since they need a tag or a merge: other PR, PR into `release`, failed `changes`, release and deploying dispatch with `latest` true and false, `deploy` with either job failed — providers: n/a — proof: control
- TO-9 The normalizer: two texts that differ in alias names are equal; texts that differ in a column, a swapped alias use, a join condition, or a real column named like an alias are not; each quoting style once (`[]`, `""`, backticks, unquoted) — providers: n/a — proof: control
- TO-10 A `KnownIssue` marker on a database that runs the sample makes `--live` fail, and so does one whose expected error does not match the actual failure (forced by a sample over a table the seeder does not create); one without an issue link or an expected error makes `--check` fail; a marked sample shows its placeholder — providers: SQLite — proof: control
- TO-11 After a full build, `index.json` contains a text unique to a sample's C# pane and does not contain one unique to its MySQL pane; without `data-search-ignore` it does — providers: n/a — proof: control

## P9 Verification gates

- G-01: — (pending)

## P10 Adjudicated (M/L)

- The Temp Table tab stays on SQLite: other providers bulk copy without SQL (U-9), so a text for them would be untrue.
- The F# window samples carry `:> IDefinedFunction` on overloaded functions: F# overload resolution needs it (U-6), and hiding it would show code that does not compile.
- linq2db's own analyzers do not run on the samples: they load through the repository set that D-6 turns off, and review reads the samples anyway.
- With `main.js` blocked an article offers no SQL: the C# code stays readable, and the same script drives the site's other custom controls, so this adds no new dependency.
- The landing page keeps its five databases. ClickHouse, DuckDB and Firebird appear only in samples that list them, which in this PR are the window function samples.
- A pull request that changes only `Source/` does not run the live job: 10 to 15 minutes on every engine pull request buys little, since `--check` already compares C# with F# there and the pull request into `release` runs it.
- A sample that renders but is refused by a server is reported to the user first and marked `KnownIssue` with an issue link (D-8). It is never dropped from the list silently.
- The live run does not exercise the insert branch of the landing Merge: both of its source rows match seeded products. Its SQL is accepted by the server all the same, and identity triggers (Oracle, Firebird) would replace the id it supplies.

## P11 Amendments (M/L)

- **A-1 (2026-12-25, implementation).**
  - The landing Merge has no F# version (`NoFSharp`). `{ target with … }` in `UpdateWhenMatched` also sets the columns it copies, the identity key among them, while the same expression in `Update` does not. It is a defect of the F# package's rewriter (`RewriteUpdate` in `FSharpQueryExpressionInterceptor.fs` handles only `Update`), not of the engine, and is out of this pull request (no `Source/` change here); the F# pane says what does not work.
  - Added to D-1's parameters: a class-level `[Article(name)]` with `Databases` and `SqlWidth`, so an article's list is written once; `NoFSharp` is text for the reader, not an internal reason.
  - TO-9 runs inside the generator on every generation (`SqlNormalizerCheck`), not once by hand.
  - E-1 sets the singular `TargetFramework`: `dotnet run` asks for a framework when only `TargetFrameworks` is set.
  - `docs-sample-databases.sh` (E-13) writes the connection strings file too, so ports and passwords are in one place.
  - `build.ps1 -ArticlesOnly` writes its configuration to `docs/source/docfx.articles.json` (gitignored): docfx resolves `~/` from the folder of the configuration file, so the includes were not found from `.build/`.
  - `range-offset` carries a `KnownIssue` for SQL Server ([#6707](https://github.com/linq2db/linq2db/issues/6707)): `RANGE` with a value offset is generated, and the server refuses it.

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
