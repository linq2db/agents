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
- E-10 `NuGet/README.T4.model.md`, `NuGet/readme.T4.txt` — the "Obsoletion Note" becomes a short comparison
- E-11 `README.md`, `Source/LinqToDB/readme.md` — T4 beside the CLI at :154 and in the same sentence of the package readme at :171
- E-12 `NuGet/SapHana/LinqToDB.SapHana.Tools.ttinclude` — the warning names SAP HANA
- E-13 `Source/LinqToDB.CLI/readme.md` — link to the new page, typos
- E-14 `docs/README.md` — how to regenerate the reference
- E-15 `docs/source/templates/custom/public/main.css` — wrapping for `pre.cli-help`

## P7 Impact map (M/L)

- `/documentation/cli.html` readers: `Source/LinqToDB.CLI/readme.md:10` and every published `linq2db.cli` package page — covered by E-5, E-13
- `/documentation/t4.html` readers: `NuGet/README.T4.model.md:11`, `readme.T4.txt:21`, templates readme — the page does not move — out-of-scope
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
- `.claude/docs/release/**`, `.claude/skills/**` — searched `cli-help`, `documentation/cli`: only knowledge base pages describe the old layout; they are refreshed by `/kb-refresh` — deferred: not part of a linq2db PR

## P8 Test obligations (M/L)

- TO-1 The rendered pages cover the registry: every command except `help` has a page, and every option of it a heading with a non-empty type line — providers: n/a — proof: characterization
- TO-2 The comparison test: red after changing one help text, one default, one enum value and one naming option's detailed help, and after adding a stray page; green (except for the naming mutation, which must keep failing) after regeneration. A unit test beside it pins both escapes on `<T>`, `a|b`, `@local`, `*x*`, a backtick, `[x]`, `\`, `&` and a multi-line string, and is red when either escape is removed — providers: n/a — proof: control
- TO-3 In the built site `documentation/cli.html` and `articles/cli.html` redirect to `documentation/cli/index.html`, and `cli-help.txt` is absent — providers: n/a — proof: characterization
- TO-4 A case-insensitive search for `(T4|templates?).{0,80}(obsolet|deprecat)`, its reverse, and `Obsoletion Note` over `docs/source/`, `NuGet/`, `README.md` and `Source/**/*.md` has hits only under `documentation/release-notes/` (2.0.0, 4.0.0, 5.0.0, 5.3.0, 6.0.0 today), and also hits master at `toc.yml:11`, `existing-db.md:7` and `README.T4.model.md:69` — providers: n/a — proof: red→green
- TO-5 A script compares each documented T4 option and default with the declarations in `ModelGenerator`, `GetSchemaOptions`, `Source/LinqToDB.Templates/*.ttinclude` and `NuGet/**/*.ttinclude`; run once, both ways round (undocumented options, wrong defaults) — providers: n/a — proof: red→green
- TO-6 The customization samples are compiled once in a scratch project against `linq2db.Scaffold` — providers: n/a — proof: red→green
- TO-7 `docs/build.ps1 -WarningsAsErrors` succeeds; the credentials and scaffold reference pages are read in the browser — providers: n/a — proof: characterization
- TO-8 For every command, each string field of the metadata is found in the text content of the built page: multi-line fields exactly, line endings aside; single-line fields with whitespace collapsed. Without the escaping, `EntityMappingBuilder<T>` and `<name>` are missing. A one-time local script in `.build/.agents/`, because no CI job has both the site and the tool; the standing proof is the unit test of TO-2 — providers: n/a — proof: control

## P9 Verification gates

- G-01: — (pending)

## P10 Adjudicated (M/L)

- `/documentation/cli-help.txt` gets no redirect: a text file cannot redirect, and its copy under `/articles/` has been gone since the site was reorganized.
- Section anchors of the old `cli.md` do not survive: its content is now on several pages, and the stub opens the overview.
- The staleness test covers the metadata only. The general help (32-bit and 64-bit installs, `DB2CODEPAGE`, examples) and which option applies to which `credentials` operation exist in code, not in metadata; the hand-written pages describe them and can go stale.
- The generated pages repeat shared options (`--config`, `--profile`, the connection options) per command, as `help <command>` does: a reader looks at one command at a time.

## P11 Amendments (M/L)

_None._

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
