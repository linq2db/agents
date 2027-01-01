# Work plan: feature-docs-cli-reference — CLI articles with a generated option reference; T4 is not obsolete

**Tier:** M  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** feature/docs-cli-reference
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Independent of `feature/docs-sql-samples`. `feature/docs-article-rewrite` later moves these pages into its "Tools" section.

## P1 Problem

- `docs/source/documentation/cli-help.txt` is console output pasted by hand (2,125 lines, about half of them the naming JSON repeated per option). Nothing regenerates it, and it is linked as the reference of the `scaffold` command.
- `cli.md` lists `help`, `scaffold` and `template` only. The tool also has `query`, `execute`, `schema`, `config-init`, `credentials`, `mcp` and `skill` (`LinqToDBCliController.cs`).
- `cli.md` has wrong statements: the tool runs on .NET Core 3.1 (:92, :406, against "Requires .NET 10" at :30), `ScaffoldInterceptors` comes from `linq2db.Tools` (:113; it is in `Source/LinqToDB.Scaffold`), `--custmize` (:115, :128), and a `Column` constructor without `Ordinal` (:201, :254).
- About 450 lines of `cli.md` are hand-copied schema and model classes. The API reference already documents that assembly (`docfx.json`, `linq2db.Scaffold`).
- T4 templates are called obsolete (`documentation/toc.yml:11`, `existing-db.md:7`, `NuGet/README.T4.model.md:69`), which the maintainers decided against.
- `t4.md` states wrong defaults: `EnableNullableReferenceTypes = true` (it is `false`, `ModelGenerator.cs:80`), `GetDataOptionsMethod = "GetDataOptions({0})"` (it is unset), and the `UseSchemaOnly` comment is inverted (`GetSchemaOptions.cs`, last member). `Source/LinqToDB.Templates/README.md` repeats them.

## P2 Success criteria

- SC-1 Every command and option of the tool is on a page of the site, with its type, default, allowed values, JSON path, conflicts and language limits. → TO-1
- SC-2 A change to a command or option that is not reflected in the committed pages fails the `cli-tests` job on all three operating systems. → TO-2
- SC-3 `cli-help.txt` is gone, and `/documentation/cli.html` and `/articles/cli.html` lead to the new overview. → TO-3
- SC-4 No text says that T4 templates are obsolete, except the renamed-file `#warning` lines and the release notes. → TO-4
- SC-5 The T4 option lists in `t4.md` and the templates readme state the real defaults and include every option of the generator, whether a class or a `.ttinclude` file declares it. → TO-5
- SC-6 Every C# sample on the customization page compiles against `linq2db.Scaffold`. → TO-6
- SC-7 The site builds with no docfx warning, and every metadata string shows on its page exactly as written, `@local`, `<name>` and `a|b` included. → TO-7, TO-8

## P3 Constraints & anti-goals (M/L)

- No change to what the tool does or prints. Wrong help text found on the way is fixed only as text of an option, never as behaviour.
- `https://linq2db.github.io/documentation/cli.html` keeps working: shipped packages link to it.
- The `uid: cli` and `uid: scaffold-t4` cross-references keep resolving.
- The 4.0.0 release notes and the `#warning` lines about renamed `.ttinclude` files stay; only the SAP HANA one, which names MySQL, is corrected.
- Published release notes are not edited.

## P4 Unknowns (M/L)

- U-1 Does the metadata hold everything the help prints? — resolved-by scout: yes. `HelpCommand.WriteOptionHelp` reads only `CliOption`, its subclasses and `CliCommand.GetIncompatibleOptions`
- U-2 Can the metadata differ between operating systems? — resolved-by scout: values do not (`new-line` has the literal default "value of Environment.NewLine"). Line endings can, because verbatim help strings take the source file's: `*.cs` is `eol=crlf`, but the generator normalizes to `\n` anyway, and the comparison ignores line endings, as `*.md` is `text=auto`
- U-3 Would an `[Explicit]` writer test run in CI? — resolved-by design: not relied on. CI passes `--filter "TestCategory != SkipCI"`, and whether a filter selects explicit tests is adapter configuration. One test compares, and writes only when `LINQ2DB_UPDATE_CLI_DOCS` is set
- U-4 Can the test find the repository in CI? — resolved-by scout: `AnalyzerDocumentationTests.FindRepoRoot` does the same from the test output folder; `cli-tests` runs from a checkout
- U-5 Can articles link to the scaffold API? — resolved-by scout: yes, `xref:linq2db.Scaffold::<type>`, the form `L2DB1002.md:134` uses
- U-6 Is any option undocumented in the metadata itself? — resolved-by scout: `max_uppercase_word_length` is parsed (`NamingCliOption.cs`) and printed in defaults, but missing from `NAMING_HELP`. E-3 adds the line, so the help and the page both get it
- U-7 Which text shapes do the metadata strings have? — resolved-by scout: too many to classify. Beside prose and lists there are an unmarked C# block with `EntityMappingBuilder<T>` (`ScaffoldCommand.Options.cs:631-649`), pseudo-JSON with `|` and `//` (`:1447-1466` and 13 siblings), multi-line `Help` (`:1152`, `:1163`), multi-line examples (`:422-434`), and `<name>`, `a|b`, `${NAME}` in plain help (`CredentialsCommand.cs:46-102`). D-5 therefore classifies nothing
- U-8 Do the escapes of D-5 survive the pinned docfx? — resolved-by probe (2026-12-25, scratch site): yes. The `fluent-entity-type-helpers` text in `<pre>`, with its blank lines, tabs and `<T>`, came back character for character. Of eight single-line strings (`@local`, `linq2db/<name>`, `${NAME}`, `a|b`, `[string]: string`, `[text](url)`, `C:\temp\*.cs`, leading `#`, `-` and `1.`, entities, a URL), HTML escaping alone broke five and caused two link warnings; a backslash before every punctuation character kept all eight, without a warning

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — The reference is generated from metadata and committed

- **chosen:** `Tests/LinqToDB.CLI/CliReferenceDocsTests.cs` renders one page per command from `LinqToDBCliController.Commands` and compares it with the committed file.
- **rejected:** converting `help` output — loses structure and wraps by console width; generating during the docs build — the docs job would build the CLI with every provider, and a contributor's preview would need it; a hand-written reference — the present problem.
- **why this:** a reviewer sees the documentation change in the same PR as the option change, and the test project already has access to the internals.
- **failure mode of the choice:** a contributor who changes an option gets a red `cli-tests` job. The failure message names the variable and the command that regenerate the pages.

### D-2 — Naming options share one table

- **chosen:** the 18 naming options link to one "Naming options" section with the property list, and one table shows each option's defaults for the default and the T4 mode.
- **rejected:** a JSON block per option — about 1,000 lines that differ in two or three values.
- **why this:** the differences are what a reader looks for.
- **failure mode of the choice:** an option with help text of its own would be hidden. The generator fails when the detailed help of all naming options is not one and the same text.

### D-3 — Scaffold model classes are linked, not copied

- **chosen:** the customization page explains the stages and shows samples, and links to the API reference for every model and schema class.
- **rejected:** correcting the copies — they drift again.
- **why this:** the API pages are built from source on every docs build.
- **failure mode of the choice:** a reader has to follow links for a member list; the API pages have summaries for these types only where the source has them.

### D-4 — T4 stays documented as supported

- **chosen:** T4 and the CLI are described side by side: T4 suits Visual Studio on Windows, the CLI works everywhere and gets the new features (F#, for one).
- **rejected:** removing the recommendation of the CLI — the T4 engine's limits are real.
- **why this:** the user's decision is that T4 is not obsolete; its limits remain facts.
- **failure mode of the choice:** none beyond wording. `release-notes/5.3.0.md:50` already records the cancelled obsoletion. `t4.md` links it as "T4 support status", without the words TO-4 searches for.

### D-5 — Metadata strings are escaped, never interpreted

- **chosen:** two escapes, chosen only by whether the string has a line break. Without one, it is markdown text: a backslash goes before every ASCII punctuation character, except the ones listed as harmless in their place (`, ; ' " % ? / (`, a `.` or `)` that does not follow a leading number, a single `-` inside text, a `:` before a space). The list names what is safe, so an unknown character is escaped. With one, it goes verbatim into a `<pre class="cli-help">` that wraps: only `&`, `<` and `>` are HTML-escaped. The only option data in a pipe table is the defaults of the naming options, and those cells go through the first escape too.
- **rejected:** turning lists and samples into markdown — needs a grammar for the shapes in U-7, and a missed one loses text without a warning (`<T>` becomes an HTML tag).
- **why this:** no input can be misread.
- **closed mappings:** an unknown `OptionType`, option subclass, or casing, pluralization or transformation value throws, so a new one turns the test red instead of rendering blank.
- **failure mode of the choice:** lists in long help texts look like console text, not like site lists. Accepted for a reference; the guides are hand-written.

## P6 Edit-points

- E-1 `Tests/LinqToDB.CLI/CliReferenceDocsTests.cs` — new: the renderer, the comparison, the write switch, a check that no page exists without a command
- E-2 `docs/source/documentation/cli/**` — new: `index.md` (`uid: cli`), `scaffold.md`, `customization.md`, `query.md` (query, execute, schema, config-init), `mcp.md` (mcp, skill), `credentials.md`, `toc.yml`; generated `reference/<command>.md`
- E-3 `Source/LinqToDB.CLI/CommandLine/Commands/Scaffold/ScaffoldCommand.Options.cs` — help text only: the missing naming property, typos the reference makes visible
- E-4 `docs/source/documentation/cli.md`, `docs/source/documentation/cli-help.txt` — removed
- E-5 `docs/source/redirects/documentation/cli.html`, `docs/source/redirects/articles/cli.html` — stub for the old page; the older stub points at the new page directly
- E-6 `docs/source/docfx.json` — drop `cli-help.txt`, publish `redirects/documentation/**`
- E-7 `docs/source/documentation/toc.yml`, `docs/source/documentation/index.md` — CLI section and card, "T4 Templates" without "(Obsoleted)"
- E-8 `docs/source/documentation/t4.md`, `Source/LinqToDB.Templates/README.md` — defaults, missing options, wording
- E-9 `docs/source/documentation/get-started/full-dotnet/existing-db.md` — the obsoletion warning becomes a note about both tools
- E-10 `NuGet/README.T4.md`, `NuGet/readme.T4.txt` — the "Obsoletion Note" becomes a short comparison; `NuGet/README.T4.model.md`, which no project packs, is removed (A-2)
- E-11 `README.md`, `Source/LinqToDB/readme.md` — T4 beside the CLI at :154 and in the same sentence of the package readme at :171
- E-12 `NuGet/SapHana/LinqToDB.SapHana.Tools.ttinclude` — the warning names SAP HANA
- E-13 `Source/LinqToDB.CLI/readme.md` — link to the new page, typos
- E-14 `docs/README.md` — how to regenerate the reference
- E-15 `docs/source/templates/custom/public/main.css` — wrapping for `pre.cli-help`
- E-16 `Source/LinqToDB.CLI/CommandLine/Commands/QueryExecution/QueryExecutionCliOptions.cs` — help text only: the default of `--max-rows` (A-2)
- E-17 `Tests/LinqToDB.CLI/QueryCommandTests.cs` — the assertion on that help text (A-2)
- E-18 `Source/Skills/linq2db/references/scaffolding.md` — T4 and the CLI are both supported (A-2); T4 has no templates for DuckDB and YDB (A-3)
- E-19 `docs/source/templates/custom/public/main.js` — the link back above the menu of a section (A-3); its style is in E-15

## P7 Impact map (M/L)

- `/documentation/cli.html` readers: `Source/LinqToDB.CLI/readme.md:10` and every published `linq2db.cli` package page — covered by E-5, E-13
- `/documentation/t4.html` readers: `NuGet/README.T4.md:14`, `readme.T4.txt:21`, templates readme — the page does not move — out-of-scope
- `xref:cli` — `t4.md:6`, `existing-db.md:7`; `xref:scaffold-t4` — `existing-db.md:68`: both uids stay — covered by E-2
- `cli.md` as a file link — `documentation/index.md:49`, `documentation/toc.yml:10` — covered by E-7
- `cli-help.txt` — `docfx.json:290`, `cli.md:49`, and old GitHub issues that link the `/articles/` copy, which is already gone — covered by E-4, E-6
- `docfx.json` redirect resources — the glob takes `articles/**/*.html` only; `documentation/cli.html` must not collide with a generated page, and none has that name once `cli.md` is gone — covered by E-6
- `README.md` — included into the site, so its links are checked there; also the source of the "Overview" article; `Source/LinqToDB/readme.md` repeats the sentence — covered by E-11
- T4 options declared outside the two classes: `Equatable.ttinclude:14,16`, `PluralizationService.ttinclude:13`, `NuGet/*/LinqToDB.*.ttinclude` — covered by E-8
- `main.css` — `feature/docs-sql-samples` edits it too; both add rules, so a conflict is textual at most — covered by E-15
- `Tests/LinqToDB.CLI/CredentialsCliDocsTests.cs` and `ScaffoldTargetLanguageTests.cs` — assert on help text of `credentials` and on option metadata, not on the naming help — out-of-scope
- `Source/LinqToDB.CLI/server.json`, `CREDENTIALS-CLI.md`, the `skill` resource — searched `documentation/cli`: no link — out-of-scope
- `cli-tests` job — builds the test project and runs every test without `SkipCI`, on three systems and two frameworks: the new test runs there with no workflow change — covered by E-1
- `docs.yml` change detection — a PR that changes only an option and its generated page touches `docs/`, so the site is built — out-of-scope
- `Source/Skills/linq2db/references/scaffolding.md` — arrived with the merge `a4fc066fd` (#6430) and called T4 "the older way"; TO-4's pattern doesn't match that wording — covered by E-18 (A-2)
- `NuGet/README.T4.model.md` — searched `README\.T4` in every project, props, targets, solution and script: the 14 T4 packages pack `README.T4.md`, nothing uses the other file — covered by E-10 (A-2)
- `Tests/Tests.Analyzers/SkillContentTests.cs` — size budgets of the skill files — covered by E-18, checked by TO-10 (A-2)
- Hand-written defaults in option metadata — searched every option of every command. `scaffold`: five string options have literals; `--new-line` (T4) and `--context-name` were wrong, `--indent`, `--base-context` and `--association-collection` match the code. Three of its enum options have literal flags, all right: `--target-language`, `--template`, `--context-modifier`. Its other defaults read `ScaffoldOptions`. The other commands have literals only (`--output`, `--if-exists`, `--detail-level`, `--get-tables`, `--get-foreign-keys`, `--max-response-bytes`), all right; `--max-rows` named no default — covered by E-3, E-16 (A-2)
- Readers of the metadata defaults — searched `\.T4Default|\.Default\b` over `Source/LinqToDB.CLI`: only the help printer (`HelpCommand.cs:245-282`), so E-3 and E-16 can't change behaviour — out-of-scope (A-2)
- `.claude/docs/release/**`, `.claude/skills/**` — searched `cli-help`, `documentation/cli`: only knowledge base pages describe the old layout; they are refreshed by `/kb-refresh` — deferred: not part of a linq2db PR
- Sections with a menu of their own — searched `toc.yml` for `topicHref` and `href: <folder>/`: `cli/`, `analyzers/`, `release-notes/` under `documentation/`; the script recognizes them by the address of the menu file, so API pages and the landing page don't match — covered by E-19 (A-3)
- Places that compare T4 with the CLI — `t4.md`, `cli/index.md`, `README.T4.md`, `scaffolding.md` — covered by E-8, E-2, E-10, E-18 (A-3). `README.md`, `Source/LinqToDB/readme.md` and `existing-db.md` name both tools without comparing them or listing databases, so they stay as they are

## P8 Test obligations (M/L)

- TO-1 The rendered pages cover the registry: every command except `help` has a page, and every option of it a heading with a non-empty type line — providers: n/a — proof: characterization
- TO-2 The comparison test: red after changing one help text, one default, one enum value and one naming option's detailed help, and after adding a stray page; green (except for the naming mutation, which must keep failing) after regeneration. A unit test beside it pins both escapes on `<T>`, `a|b`, `@local`, `*x*`, a backtick, `[x]`, `\`, `&` and a multi-line string, and is red when either escape is removed — providers: n/a — proof: control
- TO-3 In the built site `documentation/cli.html` and `articles/cli.html` redirect to `documentation/cli/index.html`, and `cli-help.txt` is absent — providers: n/a — proof: characterization
- TO-4 A case-insensitive search for `(T4|templates?).{0,80}(obsolet|deprecat)`, its reverse, and `Obsoletion Note` over `docs/source/`, `NuGet/`, `README.md` and `Source/**/*.md` has hits only under `documentation/release-notes/` (2.0.0, 4.0.0, 5.0.0, 5.3.0, 6.0.0 today), and also hits master at `toc.yml:11`, `existing-db.md:7` and `README.T4.model.md:69` — providers: n/a — proof: red→green
- TO-5 A script compares each documented T4 option and default with the declarations in `ModelGenerator`, `GetSchemaOptions`, `Source/LinqToDB.Templates/*.ttinclude` and `NuGet/**/*.ttinclude`; run once, both ways round (undocumented options, wrong defaults) — providers: n/a — proof: red→green
- TO-6 The customization samples are compiled once in a scratch project against `linq2db.Scaffold` — providers: n/a — proof: red→green
- TO-7 `docs/build.ps1 -WarningsAsErrors` succeeds; the credentials and scaffold reference pages are read in the browser — providers: n/a — proof: characterization
- TO-8 For every command, each string field of the metadata is found in the text content of the built page: multi-line fields exactly, line endings aside; single-line fields with whitespace collapsed. Without the escaping, `EntityMappingBuilder<T>` and `<name>` are missing. A one-time local script in `.build/.agents/`, because no CI job has both the site and the tool; the standing proof is the unit test of TO-2 — providers: n/a — proof: control

- TO-9 One run with `LINQ2DB_UPDATE_CLI_DOCS` set is green when the page of a command or the whole `reference` folder is missing and when a page without a command exists, and leaves exactly one page per command; without the variable, an extra page fails with a message that says how to regenerate (A-2) — providers: n/a — proof: control
- TO-10 `SkillContentTests` stay green after E-18 (A-2) — providers: n/a — proof: characterization
- TO-11 The "Change or add a table" sample is run once against Northwind (SQLite) in a scratch project, as TO-6: the left-out column is absent and the added table gets a class; its `INTEGER` column is `object` without a `GetTypeMapping` override and `long` with one. Control: the same command without the interceptor has the column and no such table (A-2) — providers: SQLite, because the sample is about the schema model and not about a database — proof: control
- TO-12 In the built site the link is above the menu on pages of the three sections and absent on pages with the documentation menu; on a 400 px screen and in a 420 px high window the link and the filter stay in place while the menu scrolls to its last entry (A-3) — providers: n/a — proof: characterization
- TO-13 Every built-in provider except DuckDB and YDB has a folder with T4 templates under `NuGet/`, and every one is in the provider list of `scaffold` (A-3) — providers: n/a — proof: characterization

## P9 Verification gates

- G-01: pass (2027-01-01, `02c3ff51b`, tested as the working tree on `a4fc066fd`). `dotnet test Tests/LinqToDB.CLI -c Testing`: 584 passed, 0 failed, 154 skipped. Layout: `test-diff-sweep.ps1` at `02c3ff51b`, counts in A-2; `ci-layout-annotations.ps1` on that commit has no hit.
  - TO-1: `EveryOptionHasAHeadingAndAType` and `EveryPageHasACommandAndEveryCommandIsInTheTableOfContents`, green.
  - TO-2: `ReferencePageIsUpToDate`, `SingleLineTextIsEscapedForMarkdown`, `TextWithLineBreaksIsKeptVerbatim`, `InlineRejectsLineBreaks`, green. The mutations were run when the PR was created (its description lists them) and not repeated: the renderer's escapes and comparison are unchanged.
  - TO-3: in the built site `documentation/cli.html` leads to `cli/index.html`, `articles/cli.html` to `../documentation/cli/index.html`; `cli-help.txt` is published 0 times.
  - TO-4: the search has hits under `documentation/release-notes/` only.
  - TO-5: the script over the T4 options finds only differences of notation.
  - TO-6: both blocks of samples on the customization page compile against `linq2db.Scaffold` (0 errors).
  - TO-7: `docs/build.ps1` has 0 errors; the articles pass with `-WarningsAsErrors` has 0 warnings and fails on an added broken link. No id is used twice on the scaffold page. The full build of a remote job can't be strict, because docfx counts the missing git repository as warnings; the *Build docs* check of the PR is strict.
  - TO-8: 911 strings of the metadata found on the built pages. The red control is the probe of U-8 (2026-12-25, not repeated): without the backslash escape, five of eight strings are lost.
  - TO-9: with the page of `mcp` deleted and a stray page added, one update run is green and leaves one page per command; the same with the folder deleted (9 pages). Control, red: with an extra page and without the variable, `EveryPageHasACommandAndEveryCommandIsInTheTableOfContents` fails (1 failed).
  - TO-10: `SkillContentTests` 9 of 9.
  - TO-11: Northwind (SQLite): `Notes` is gone and `AuditLog` is generated; `Id` is `object` without the `GetTypeMapping` override and `long` with it. Control, red: without the interceptor the same checks fail, as `Notes` is there and `AuditLog` is not.
  - TO-10 again at `74e8b87aa`: `SkillContentTests` 9 of 9. No C# file changed in this commit, so the command-line tool tests were not repeated.
  - TO-12: a local site built from the articles with the texts of `74e8b87aa` and its script and style: link on the overview pages of the three sections and on `cli/reference/scaffold.html`, none on `documentation/index.html` and `t4.html`. The 22 pages in folders whose menu is embedded, `get-started/full-dotnet/existing-db.html` for one, name `documentation/toc.html` as their menu, so they get no link (read in the built pages). Release notes at 400x480 and 1100x420: the menu scrolls to its last entry, link and filter stay. API pages were not built; the *Build docs* check of the PR builds them.
  - TO-13: read in the adversarial pass (G-09): only DuckDB and YDB have no folder, and all are in the list of `scaffold`.
- G-02: n/a — no SQL is generated or changed; the edits under `Source/` are option texts of the command-line tool.
- G-03: pass (2027-01-01, `02c3ff51b`, tested as the working tree on `a4fc066fd`) — no public member added or changed: the option classes are internal to `LinqToDB.CLI`.
- G-04: n/a — no public surface changed.
- G-05: pass (2027-01-01, `02c3ff51b`, tested as the working tree on `a4fc066fd`) — `dotnet build Tests/LinqToDB.CLI/Tests.LinqToDB.CLI.csproj -c Release -f net10.0`, which builds `LinqToDB.CLI` too: 0 errors, 18 warnings, all about the missing git repository of a remote job. The tool has no portable target.
- G-06: pass (2027-01-01) — `git diff` read in full: every changed line belongs to a finding or to a regenerated page. `style-sweep.ps1` over the branch: 0 findings.
- G-07: pass (2027-01-01) — nothing under `Tests/Tests.Playground` changed.
- G-09: pass (2027-01-01) — adversarial read (general-purpose) of each of the two review commits, before its push; covers: A-1..A-3. `02c3ff51b` (A-1, A-2), sentence by sentence against the code: 9 problems, all corrected (A-2, "after the critic round"). `74e8b87aa` (A-3): 2 minor problems, both corrected (A-3).
- G-10: pass (2027-01-01) — the description was read against `02c3ff51b` and edited with the push: option texts, T4 readmes, `AddReturnParameter`, a follow-up section. Edited again for `74e8b87aa`: the databases without T4 templates, the link back.

## P10 Adjudicated (M/L)

- `/documentation/cli-help.txt` gets no redirect: a text file cannot redirect, and its copy under `/articles/` has been gone since the site was reorganized.
- Section anchors of the old `cli.md` do not survive: its content is now on several pages, and the stub opens the overview.
- The staleness test covers the metadata only. The general help (32-bit and 64-bit installs, `DB2CODEPAGE`, examples) and which option applies to which `credentials` operation exist in code, not in metadata; the hand-written pages describe them and can go stale.
- The generated pages repeat shared options (`--config`, `--profile`, the connection options) per command, as `help <command>` does: a reader looks at one command at a time.
- No test guards the sentences about databases without T4 templates. Whoever adds a provider without T4 templates updates the four places in P7 (A-3).
- `README.T4.md` and `scaffolding.md` don't name LibRed: the readme lists the Access clients that work, and the skill file stays short. The two site pages name it (A-3).

## P11 Amendments (M/L)

- A-1 (2027-01-01, sync) — merge of master `a4fc066fd`; 16 commits, no conflict, own diff unchanged.
  re-derives: P7 over the files the merge brought in. One hit: the skill reference of #6430 calls T4 "the older way" → E-18, A-2. `README.md`, `Source/LinqToDB/readme.md`, `docfx.json` and `existing-db.md` came in with unrelated changes.
- A-2 (2027-01-01, review round 1 on `a4fc066fd`: 15 minor, 13 suggestions, 3 nits; no review by anybody else) — all fixed here. D-1..D-5 stand. New edit-points E-16, E-17, E-18, a wider E-10, new obligations TO-9, TO-10, TO-11. Approval of these parts is void until the user has seen the diff.
  re-derives: P7 (rows for the skill reference, the unused readme, `SkillContentTests`, the hand-written defaults and the readers of the metadata defaults), P8 (TO-9, TO-10, TO-11), D-1 (the update run also writes missing pages).
  class: wrong or missing default in metadata (MIN002, MIN003, SUG013) — every option of every command (P7): 2 wrong, 1 missing, all fixed.
  class: text that ranks T4 below the CLI as obsolete (MIN004, MIN015) — `T4.{0,120}(older way|replace)` beside TO-4's pattern over `docs/source`, `NuGet`, `README.md`, `Source/**/*.md`: 1 hit, fixed.
  class: statements about the tool that the code contradicts (MIN005, MIN007..MIN014, SUG002..SUG009, NIT003) — every page was read against the code by the review; each hit is fixed on its page.
  class: old assembly name `IBM.Data.DB2.Core.dll` (MIN013) — 1 source hit and its generated page, fixed.
  class: a documented T4 member that no package has (MIN006) — every method in the code blocks of `t4.md` against `Source/LinqToDB.Templates` and `Source/LinqToDB.Scaffold`: 1 hit. `AddReturnParameter` exists only in `Tests/Tests.T4/Databases/SqlServer.ttinclude`; the page now gives its code to paste (the user's choice over shipping it).
  conventions: `testing.md` → *Test layout* embedded; `test-diff-sweep.ps1 -IncludeWorkingTree -Summary` at `a4fc066fd` plus the working tree: chains 0, nestedChains 2, narrowedSets 0, narrowedWithoutReason 0, issueCitedExclusions 0, issueCitedValues 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0. The two nested chains are an argument with `TrimEnd()` and a `SequenceEqual` of two helper calls; neither is an assertion or a query.
  mutations: an extra page without the variable, run again: red. The mutations of TO-2 not reached: the comparison and the escapes are unchanged, and no product condition changed, only help texts.
  measured while checking: an added table whose column has a database type that nothing else uses gets a property of type `object`, because `LegacySchemaProvider` maps only types of loaded columns. The page says so.
  after the critic round: a read of every changed sentence against the code found 9 wrong or unclear ones, all corrected in E-2. They were about quoted passwords, the SAP HANA client and its ODBC driver name, the provider name `Informix`, the password in the MCP sample (now from the credential store), and types of added columns. One rule was missing and is added to `query.md`: a literal brace in a connection string is written twice (`ConnectionSettingsResolver.cs:137`).
  not fixed here: the provider name `Informix` of `query`, `execute`, `schema` and `mcp` can't work: the library resolves it to the DB2 client, but `ExternalProviderLoader` refuses that client first. Run with `IBM.Data.Db2.dll` 10.0.0.400: `Informix` stops with "doesn't contain IfxFactory type", `Informix.DB2` goes on to connect. The page names `Informix.DB2` instead.
  out of scope: `--procedure-types` can't turn a default off; passed to #6827 (the user's choice). Whichever of the two PRs merges second regenerates `reference/scaffold.md`.
- A-3 (2027-01-01, the user's manual review) — two comments: the texts say which databases have no T4 templates, and a section with its own menu gets a link back (the user chose a link above the menu over an entry in each `toc.yml` and over one joint menu). D-1..D-5 stand. New edit-point E-19, wider E-2, E-8, E-10, E-15, E-18, new obligations TO-12, TO-13.
  re-derives: P7 (rows for the sections and for the places that compare the tools), P8 (TO-12, TO-13).
  class: text that compares T4 with the CLI without the databases — the four places in P7, all changed.
  after the adversarial read: on a narrow screen the filter scrolled away with the menu, and "supports all databases" was wrong for DB2 iSeries, a third-party provider that the readme lists for T4. Both corrected.
  conventions: `testing.md` → *Test layout* embedded; no test file changed. `test-diff-sweep.ps1` at `74e8b87aa`: chains 0, nestedChains 2, narrowedSets 0, narrowedWithoutReason 0, issueCitedExclusions 0, issueCitedValues 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0. The two nested chains are those of A-2.

## P12 Critic verdict (M/L)

- **Round 1 (2026-12-25, plan-critic on fable): `refuted`,** on two facts; the design survived. All nine objections accepted:
  1, 2. U-7 was wrong, and other fields have the same shapes → U-7, D-5, SC-7, TO-8, E-15.
  3. The package readme repeats the README sentence → E-11, P7.
  4. T4 options are also declared in templates → SC-5, TO-5, P7.
  5. The naming guard could not reach a private constant → D-2 compares the options with each other, TO-2.
  6. No rule for unknown enum members → D-5 "closed mappings", TO-1.
  7. General help and credentials operations are not metadata → P10.
  8. TO-4 had no exact pattern → TO-4.
  9. TO-3 and P10 disagreed about anchors → TO-3.
- **Round 2 (2026-12-25, plan-critic on fable): `weak`,** six gaps in how D-5 and TO-4 were specified. All accepted:
  1. TO-4's expected hits left out three release notes → TO-4 allows the whole `release-notes/` folder.
  2. The link text of D-4 could match TO-4 → D-4 fixes the wording.
  3. "Escaped" did not say for which syntax, and docfx's behaviour was not measured → D-5 names both escapes, U-8 measures them.
  4. "Whitespace aside" hid lost indentation → TO-8 is exact for multi-line fields.
  5. TO-8 had no home, and nothing standing guarded the escape → TO-8 is a one-time script, TO-2 gains a unit test.
  6. The naming defaults skipped the escape → they no longer do (D-5).
- **Round 3 (2027-01-01, plan-critic on fable, delta A-1 and A-2): `weak`,** no defect in the edits, five gaps in the record. All accepted:
  1. The P7 row on hand-written defaults covered one file and overstated it → every option of every command, and the three literal enum options named.
  2. The MIN006 class line named no search → the method sweep of `t4.md`.
  3. The update run failed when the `reference` folder itself was missing → the test creates it (E-1), TO-9 covers it.
  4. TO-11 named neither its home nor its control, and the `GetTypeMapping` advice on the page was not run → both added to TO-11.
  5. P7 cited the removed readme → `README.T4.md:14`.
- **Round 4 (2027-01-01, plan-critic on fable, delta A-3): `weak`,** no defect in the change, four gaps in the record. All accepted: three more places that name both tools have a disposition (P7), LibRed's absence from two texts is explained (P10), TO-12 covers folders with an embedded menu (P9), and the missing standing check is stated (P10).
