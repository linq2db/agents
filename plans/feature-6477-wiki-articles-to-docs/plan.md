# Work plan: feature-6477-wiki-articles-to-docs — wiki articles and migration guides move to the docs site (#6477, PR 3 of 3)

**Tier:** L  ·  **Status:** approved  ·  **Approved-at:** 2026-12-05 (user, after critic round 1)  ·  **Branch:** feature/6477-wiki-articles-to-docs
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Stacked on PR 1 (#6595, `feature/6477-release-notes-in-docs`, head 7f4f77cf9: release notes under `docs/source/documentation/release-notes/`). Independent of PR 2 (#6599, analyzer pages; it owns every `wiki/L2DB…` link). Tier L: three areas (library source strings, docs site, `CONTRIBUTING.md`).

## P1 Problem

User docs still live on the wiki, or link to it, after PR 1 and PR 2: the v4 / v5 / v6 migration guides exist only as wiki pages (`Version-4-Migration`, `Migration-to-v5`, `Migration-to-v6`) and the site's release pages link them (`documentation/release-notes/4.0.0.md:63,258,295`, `5.0.0.md:13`, `documentation/general/interceptors.md:332`); `How-can-I-help` (contributing, testing a release candidate) exists only on the wiki and `CONTRIBUTING.md:331` links its `#testing-how-to` anchor; three `ObjectDisposedException` messages send users to `wiki/Managing-data-connection` (`Source/LinqToDB/Data/DataConnection.cs:1940`, `DataContext.cs:431`, `Remote/RemoteDataContextBase.cs:621`), and `Source/LinqToDB/Data/BulkCopyType.cs:6` links the dead `wiki/Bulk-Copy`. #6477 makes the wiki dev-notes only after 6.7.0, so these must point at the site first.

## P2 Success criteria

- SC-1 `4.0.0.md` and `5.0.0.md` each end with a `## Migration guide` section carrying the wiki guide (wiki commit `fdf0036`), corrected where its names, samples or wording were wrong (A-1); `6.0.0.md`'s `## Important Migration Notes` carries the v6 guide's three items; the guides' internal links resolve on the site.  → TO-1, TO-2
- SC-2 No `linq2db/linq2db/wiki/(Version-4-Migration|Migration-to-v5|Migration-to-v6|How-can-i-help|Managing-data-connection|Bulk-Copy)` link remains in the branch; each former link points at its site equivalent.  → TO-3
- SC-3 `CONTRIBUTING.md` has a "How you can help" section with the wiki page's content that still holds (MyGet → the Azure Artifacts feed the README names); testing a release candidate means trying the prerelease packages and opening an issue, and nothing in the file refers to a testers team (A-1).  → TO-4
- SC-4 The three disposed messages read `IDataContext is disposed, see https://linq2db.github.io/documentation/general/managing-data-connection.html`, the URL resolves to a page in the build, and the `BulkCopyType` doc link points at `https://linq2db.github.io/documentation/sql/bulk-copy.html`.  → TO-5
- SC-5 Every other wiki article in #6477's list (FAQ, Tutorials, Issue-reporting, SQL-Features, Introduction, Home's database list, Managing-data-connection) is shown covered by its site page, so nothing else moves.  → TO-6
- SC-6 `./docs/build.ps1 -WarningsAsErrors` 0 warnings locally and on CI; Release build of `Source/LinqToDB` clean.  → TO-2, TO-7

## P3 Constraints & anti-goals (M/L)

- Migration guide text stays the wiki's phrasing (no rewriting); typos, wrong API names, samples that do not compile and text the host page already has are fixed (A-1). Other edits limited to heading levels, anchors, links, code fences and the blank lines the release-page lint requires (D-2).
- No exception type, constructor or condition changes — only the message string; no public API change.
- No change to release-page content outside the inserted guides, the five link rewrites and the older copies of A-1's defects (`4.0.0.md:281`, `5.0.0.md:213-244`); no change to the release-notes generator (old pages are ordinary files).
- The wiki is not edited here (stubs are #6477's post-6.7.0 task).
- `Source/**/readme.md`, analyzer files, `AnalyzerReleases.*` are PR 2's — not touched.

## P4 Unknowns (M/L)

- U-1 Do the site pages already cover FAQ, Tutorials, Issue-reporting, SQL-Features, Introduction, Home's database list and Managing-data-connection? — resolved-by scout (author, 2026-12-05, wiki clone `fdf0036` vs the PR 1 tree): `documentation/faq.md` contains the wiki FAQ's only item verbatim plus four more; `general/video.md` = Tutorials (https links); `project/issue-reporting.md` = Issue-reporting plus a provider-version line; SQL-Features is a link list to pages all present under `documentation/sql/`; Introduction's text and App.config sample are superseded by `README.md` (included by `get-started/overview.md`); every database on Home is in `general/databases.md`'s table; `general/managing-data-connection.md` is a copy-edited version (word diff shows wording only). Measured by TO-6.
- U-2 Does anything assert the disposed message text? — resolved-by scout: `git grep "Managing-data-connection|IDataContext is disposed"` over `Tests/` and `Source/` — only the three throw sites; no test, no baseline.
- U-3 Do the guides' headings collide with the host page's? — resolved-by probe in TO-2: Markdig GitHub auto-ids, duplicates get `-1`; a guide anchor that resolves to an earlier same-named heading is not an `InvalidBookmark`, so TO-2 also checks each rewritten anchor's target text.
- U-5 Content the site lacks (critic round 1, full reads of each pair): (a) `general/managing-data-connection.md` drops the wiki's "So we do not recommend you to set this property to `true`" (`KeepConnectionAlive`); (b) Home's "Haven't found your database? Check this issue" (#1014) is on no docs page (only `.github/ISSUE_TEMPLATE/config.yml:5`); (c) Introduction's first sample (`SqlServerTools.CreateDataConnection(ConnectionString)` with a `Categories` query) has no counterpart in `README.md` / `get-started/**`. FAQ, Tutorials, Issue-reporting, SQL-Features and the database table hold. — resolved-by user answer (2026-12-05): (a) left out — the property setter it names is `[Obsolete]` (`DataContext.cs:208`, removal in v7) and the user chose not to restate it; (b) ported — one line under the table of `general/databases.md` (E-9); (c) dropped — `README.md`'s samples cover connection setup with the current API
- U-4 Where on `6.0.0.md` does the v6 guide go? — resolved-by scout: `6.0.0.md:425` `## Important Migration Notes` (four `###` items, none about Oracle / SQLite options or `IDynamicProviderAdapter`); `:1305-1319` "Changes to `DBTools` classes" states the global-options removal and the `*Tools.GetDataProvider` signature change generically (critic round 1), so the v6 items are concrete examples of it and cross-link it (D-2). `IDynamicProviderAdapter.CreateConnection` is current (`Source/LinqToDB/Internal/DataProvider/IDynamicProviderAdapter.cs:43`).

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Guides as sections of their release pages

- **chosen:** `## Migration guide` appended to `4.0.0.md` and `5.0.0.md` (after the last stage section); v6's items appended to `6.0.0.md`'s existing `## Important Migration Notes` as `### Data provider changes` / `### IDynamicProviderAdapter changes`. Page links ("check this document") become `#migration-guide`; `interceptors.md:332` → `../release-notes/4.0.0.md#migration-to-interceptors`.
- **rejected:** separate `documentation/migration/v4.md` pages — #6477's decision (user, 2026-12-03) is sections of the release pages; a second `## Migration guide` on 6.0.0 — the page already has the section for exactly this.
- **why this:** one place per major's changes; the release page is what packages and the overview link.
- **failure mode of the choice:** release pages get long (4.0.0 +~200 lines); "In this article" lists only H2, so the guide's sub-sections are reachable through its own mini-TOC (kept, D-2).

### D-2 — Text verbatim, structure adapted

- **chosen:** wiki text as is; headings shifted so the guide sits under its H2 with no skipped level (v4: `###` / `####` unchanged under `## Migration guide`, its two `#####` under `### Migration from ADO.NET interfaces` — `Version-4-Migration.md:51,94` — become `####`, and the Firebird block's `#####` / `######` shift so no level is skipped; v5: `#` → `###`, `##` → `####`, `###` → `#####`; a blank line after every heading — `Version-4-Migration.md:51-52,94-95` have body text directly under the heading); the mini-TOC kept with anchors corrected to the ids docfx generates on the host page (lower case, collision suffixes); v4's "release notes" link → in-page `#interceptors`; v6's indented code → fenced `cs` blocks (indented code under a list would render as text); on 6.0.0 the v6 items are written as `### Data provider changes` (Oracle and SQLite as **bold** lead-ins, not headings, so the existing `### Oracle` / `### SQLite` under `## Database-specific Changes` keep their ids) and `### IDynamicProviderAdapter changes`, and the first links "Changes to `DBTools` classes" (`6.0.0.md:1305`), which states the same change generically. The v5 mini-TOC's `#fluent-mapping-changes` becomes `#fluent-mapping-changes-1` (collides with `5.0.0.md:179`).
- **rejected:** dropping the mini-TOCs (H3+ are hidden from "In this article" on release pages, so they are the only sub-navigation); a wording pass (not asked; PR 1's pass covered release notes only).
- **failure mode of the choice:** a corrected anchor that matches an earlier same-named heading of the host page lands in the wrong place without a docfx warning (U-3) — TO-2 checks targets.

- **changed by A-1:** the wiki's phrasing is kept, its errors are not: typos, wrong API names and the sample that does not compile are corrected, and the v5 fluent example links the page's own copy. **rejected:** removing the host page's copy instead (release notes describe the change there). **failure mode:** a reader of the guide follows one link to the example. **reach:** E-1, E-2, E-3.

### D-3 — How-can-I-help into CONTRIBUTING.md

- **chosen:** a `## How you can help` section (before the release steps) with the wiki's list and a `### Testing a release candidate` subsection; MyGet → the Azure Artifacts dev feed (`README.md:18`'s link); the wiki's "read this guide" link to `CONTRIBUTING.md` itself becomes "read the sections above"; `:331` → `#testing-a-release-candidate`.
- **rejected:** a site page under `documentation/project/` — `contrib.md` already includes `CONTRIBUTING.md`, so the section reaches the site too.
- **failure mode of the choice:** the "Invite me to testers team" process may be stale — kept as written (P3, text verbatim apart from the feed).

- **changed by A-1:** the testers process is not kept, because no testers team exists; trying the prerelease packages and opening an issue replaces it. **rejected:** reviving the team (user, 2026-12-14). **failure mode:** nobody is notified of a release candidate. **reach:** E-5.

### D-4 — Site URLs in source

- **chosen:** absolute `https://linq2db.github.io/documentation/general/managing-data-connection.html` in the three messages (one literal each, as today); `BulkCopyType` doc → `https://linq2db.github.io/documentation/sql/bulk-copy.html`.
- **rejected:** a shared constant (three literals today, no other consumer; a constant changes nothing observable).
- **failure mode of the choice:** the URL 404s until the 6.7.0 docs deploy (same window as PR 1 / PR 2 accepted); shipped versions keep the wiki URL until its stub.

## P6 Edit-points

- E-1 `docs/source/documentation/release-notes/4.0.0.md` — `## Migration guide` appended (wiki `Version-4-Migration`), API names and typos corrected, `:281` too (A-1); `:63`, `:258`, `:295` links → `#migration-guide` / `#migration-to-interceptors`.
- E-2 `docs/source/documentation/release-notes/5.0.0.md` — `## Migration guide` appended (wiki `Migration-to-v5`), its fluent example replaced by a link to `#fluent-mapping-changes`, whose sample is corrected at `:213-244` (A-1); `:13` link → `#migration-guide`.
- E-3 `docs/source/documentation/release-notes/6.0.0.md` — `## Important Migration Notes` gains the v6 guide's items.
- E-4 `docs/source/documentation/general/interceptors.md:332` — link → `../release-notes/4.0.0.md#migration-to-interceptors`.
- E-5 `CONTRIBUTING.md` — `## How you can help` section without the testers process, the label item and the z/OS item; the release steps drop `@testers` (A-1).
- E-6 `Source/LinqToDB/Data/DataConnection.cs:1940`, `Source/LinqToDB/DataContext.cs:431`, `Source/LinqToDB/Remote/RemoteDataContextBase.cs:621` — message URL.
- E-7 `Source/LinqToDB/Data/BulkCopyType.cs:6` — doc link URL.
- E-9 `docs/source/documentation/general/databases.md` — line under the table: a database not listed → issue #1014 (U-5 (b)).

## P7 Impact map (M/L)

- Wiki links (searched `linq2db/linq2db/wiki` across the PR 1 tree excl. `.claude/`): `CONTRIBUTING.md:331` (E-5), `BulkCopyType.cs:6` (E-7), 3 disposed messages (E-6), `interceptors.md:332` (E-4), `4.0.0.md:63,258,295` (E-1), `5.0.0.md:13` (E-2) — covered; `L2DB` rows in readmes / analyzers / `AnalyzerReleases` / `6.4.0.md:115` — out-of-scope: PR 2 (#6599) rewrites them
- Disposed message consumers (searched `Managing-data-connection|IDataContext is disposed` in `Tests/`, `Source/`): none besides the throw sites — covered by E-6
- `documentation/project/contrib.md` includes `CONTRIBUTING.md` — covered by E-5 (the new section appears on the site; its anchors must resolve there too, TO-2)
- Release-page lint (`rn-lint.ps1`, PR 1 scratch): H2 `Migration guide` is not stage-like, no skipped levels by D-2 — covered by E-1, E-2, E-3 (checked by TO-1)
- PR 1 plan P10 line "Links … to wiki/Version-4-Migration, wiki/Migration-to-v5 … stay wiki links in this PR (PR 3 moves their targets)" — covered by E-1, E-2, E-4 (discharged)
- Site pages for the other wiki articles (U-1) — out-of-scope: already covered, TO-6 records it
- KB / corpus mentions of these wiki pages (`release/external-repos.md:14`, KB mirrors) — out-of-scope: generic dev-wiki statements / `/kb-refresh`

## P8 Test obligations (M/L)

- TO-1 `C:\GitHub\linq2db.claude\.build\.agents\6477-release-notes-scripts\rn-lint.ps1 -Dir <worktree>\docs\source\documentation\release-notes -Only 4.0.0,5.0.0,6.0.0`: 0 violations (the script is PR 1's scratch, not in the tree, and its default `-Dir` is PR 1's old layout, so `-Dir` is mandatory); control: the verbatim v4 import (before D-2's level fix) is reported H3 → H5 at the two `#####` lines — providers: n/a — proof: control
- TO-2 `./docs/build.ps1 -WarningsAsErrors` 0 warnings (every new anchor and relative link resolves, `contrib.html` included); plus, per rewritten anchor (the guides' mini-TOC entries, `#migration-guide`, `#migration-to-interceptors`, `#interceptors` → `4.0.0.md:291`, `#fluent-mapping-changes-1` → the guide's `Fluent Mapping Changes`, not `5.0.0.md:179`'s `Fluent mapping changes`, `#testing-a-release-candidate` on `contrib.html`), the built HTML's element with that id carries the expected heading text, and every heading id of 6.0.0 that existed on 7f4f77cf9 is unchanged; control: a planted `](#no-such-anchor)` fails the build — providers: n/a — proof: control
- TO-3 `git grep -n -i "linq2db/wiki"` on the branch excl. `.claude/`, minus lines matching `wiki/L2DB\d+` (PR 2's), returns 0 (also catches the v4 guide's `wiki/Releases-and-Roadmap#interceptors`); on 7f4f77cf9 it returns the 10 P1 lines — providers: n/a — proof: control
- TO-4 `CONTRIBUTING.md` contains each item of the wiki page (list items 1-4; the testing steps are A-1's two), no `MyGet`, no `testers` team, no link to a label and no link to itself; `contrib.html` in the build has the section — providers: n/a — proof: characterization
- TO-5 Release build `dotnet build Source/LinqToDB/LinqToDB.csproj -c Release -f net10.0` clean; the three message strings equal the SC-4 text (grep); `managing-data-connection.html` and `sql/bulk-copy.html` exist in the built `_site` — providers: n/a — proof: characterization
- TO-6 Delta table for U-1, one row per wiki article: wiki page → site page, each piece of wiki content absent from the site with its disposition (ported here / dropped with reason, per the user's answers on U-5) and the comparison used; recorded in G-01 and the PR body — providers: n/a — proof: characterization
- TO-7 CI `docs` and `build` legs green on the PR head — providers: n/a — proof: characterization
- TO-8 (A-1) `.claude/scripts/docs-page-sweep.ps1 -Base origin/feature/6477-release-notes-in-docs -Links` returns no finding; control: at `4cf57434c` it lists `5.0.0.md:554` and `:558` — providers: n/a — proof: control
- TO-9 (A-1) The corrected v5 fluent sample, taken from the page with its `SetConvertExpression(...)` placeholder filled in, compiles against the `linq2db` 5.0.0 package; control: the wiki's version does not — providers: n/a — proof: control
- TO-10 (A-1) Every capitalised identifier in the code blocks, and every identifier in the code spans, of the two guides and the v6 items (comments and strings stripped) is found by `git grep -w` in `Source` at the old or the new release (`v3.7.0` / `v4.0.0`, `v4.0.0` / `v5.0.0`, `v5.0.0` / `v6.0.0`), or is a sample or third-party name; an old-code name is found at the old release and a new-code name at the new one. Presence anywhere in `Source` only: signatures are not compared, and a parameter name that exists elsewhere passes (`inherited` did), so parameter names are read by hand. Control: at `531ddfe30` it lists `LinqToDbConnectionOptionsBuilder` — providers: n/a — proof: control

## P9 Verification gates

- G-01: pass (local, 2026-12-05; CI pending a push):
  - TO-1: `rn-lint.ps1 -Dir …\documentation\release-notes -Only 4.0.0,5.0.0,6.0.0` (array argument; a comma string matched 0 files at first) — 3 files, 0 violations after one fix (missing blank line before `## API Removals/Changes` on 6.0.0). Control: 4.0.0 with the two v4 headings back at `#####` → `4.0.0:507 skipped heading level (H3 -> H5)`.
  - TO-2: full `docs/build.ps1 -WarningsAsErrors` 0 warnings (`pr3-docs.log`); `pr3-anchors.ps1` on the built HTML — 17/17 ids carry the expected heading text, incl. 4.0.0 `#interceptors` → "Interceptors", 5.0.0 `#fluent-mapping-changes-1` → "Fluent Mapping Changes" and `#fluent-mapping-changes` → "Fluent mapping changes" (case-exact), 6.0.0 `#changes-to-dbtools-classes`, `contrib.html#testing-a-release-candidate`; 6.0.0 has no `data-provider-changes-*` / `idynamicprovideradapter-changes-*` suffixed id, so the insert shifted no existing id. The planted-anchor control came later, in review round 1 (red, below).
  - TO-3: `git grep -i linq2db/wiki` excl. `.claude/` minus `wiki/L2DB\d+` → 2 lines, both `ServerSideOnlyContractAnalyzer.cs:57,67` (`"…/wiki/" + id`, PR 2's, the filter misses the concatenated form); no other wiki link.
  - TO-4: `CONTRIBUTING.md` 9/9 items, `MyGet` absent, no self-link; `contrib.html` has both ids.
  - TO-5: `dotnet build Source/LinqToDB/LinqToDB.csproj -c Release -f net10.0` 0 warnings, 0 errors (`pr3-release.log`); the 3 messages and the `BulkCopyType` link carry the new URLs (grep 1 each); `_site` has `general/managing-data-connection.html`, `sql/bulk-copy.html`; `databases.html` links #1014. Live site (2026-12-05): both new URLs 404, `articles/general/managing-data-connection.html` 200 — the P10 window is measured.
  - TO-6: delta table — FAQ → `faq.md` (none missing); Tutorials → `general/video.md` (none); Issue-reporting → `project/issue-reporting.md` (none); SQL-Features → `sql/*` (none); Home databases → `general/databases.md` (none) + "Haven't found your database?" #1014 → ported; Introduction → `README.md` via `get-started/overview.md` — quick `SqlServerTools.CreateDataConnection` sample → dropped (user, README covers connection setup); Managing-data-connection → `general/managing-data-connection.md` (wording only) — `KeepConnectionAlive` "we do not recommend" sentence → left out (user; the setter is `[Obsolete]`).
  - Deviation: the v6 guide's two-line mini-TOC is not carried (its items now sit inside an existing section whose H3 entries are listed by the section itself).
- G-05: pass — message strings only; TO-5's Release build (net10.0); no API used.
- G-06: pass — diff = E-1…E-9 only (10 files).
- G-07: pass — no `Tests/Tests.Playground/` change.
- G-01, review round 1 (`531ddfe30`, 2026-12-14): TO-1 0 violations on 3 files. TO-2 `docs/build.ps1 -WarningsAsErrors` 0 warnings; 8 anchors carry the expected heading, incl. `5.0.0#fluent-mapping-changes` (the guide's new link) and `contrib#testing-a-release-candidate`. TO-3 at `4cf57434c`: only `L2DB` links. TO-4: holds as reworded. TO-7: pending, no completed `docs` / `build` run on `6529d5007`. TO-8: no finding; control red (2 at `4cf57434c`). TO-9: the corrected sample (its `SetConvertExpression(...)` placeholder filled in) builds against `linq2db` 5.0.0 with 0 errors; control red, the wiki's version fails with CS1002. TO-1 and TO-10 re-run at `6529d5007`: 0 violations; 120 + 37 + 18 names, no linq2db name missing. TO-2 at `6529d5007`: docfx content build over the API metadata of the `531ddfe30` build, `--warningsAsErrors`, 0 warnings; no source file changed in between. TO-2 control red at `6529d5007`: a planted `](#no-such-anchor)` fails that build. TO-10's control red at `531ddfe30` (`LinqToDbConnectionOptionsBuilder`, renamed `LinqToDB…` between `v4.0.0-preview.10` and `rc.1`), fixed in `d78e049f5`; the rest with no hit are sample names, MiniProfiler's types, `LangVersion` and the `DBTools` placeholder. Read by hand: `inherit` (`v4.0.0` `IMetadataReader.cs:9-10`, corrected in `6529d5007`), `autoCommitOnDispose`, `MappingAttribute[]` (`v5.0.0` `IMetadataReader.cs:16,23`), `CancellationToken` (`v3.7.0` `DataConnection.Async.cs:216,252`).
- G-09: pass — adversarial read (plan-critic, fable) of `4cf57434c..6529d5007`, every hunk of the 4 files; one nit, `4.0.0.md:499` (P10). covers: A-1. The own diff before A-1 was read in review round 1 at `4cf57434c` (direct read, no subagent).

## P10 Adjudicated (M/L)

- Shipped packages keep `wiki/Managing-data-connection` in the disposed message until the post-6.7.0 wiki stub (#6477 Task 4); the new URL 404s until the 6.7.0 docs deploy, as in PR 1 / PR 2.
- The guides keep the wiki's phrasing, so awkward grammar stays where the meaning is clear; typos, wrong names, broken samples and repeated text do not (narrowed by A-1).
- `4.0.0.md:287,417,449` keep `LinqToDbConnectionOptions*`: they are release notes of 4.0 previews, where the class had that name; the rename came with `rc.1`.
- `4.0.0.md:520-545` repeats the `UnwrapProfilerInterceptor` of `:182-207`: kept, because the guide shows it beside the v3 code it replaces; the v5 copy had no such contrast.
- `4.0.0.md:436-445` (Preview 1 text, from #6595) has a sample that does not compile (`command` undefined, nothing returned): not a copy of a guide defect, left out of A-1.
- `4.0.0.md:499` repeats half of `:498` (`IDataRecord`): the wiki's wording, correct, kept.
- `README.md:4` has a badge for the `good first issue` label, which does not exist: on master, not in this PR's files.
- The PR body's 5.0.0, 4.0.0, 6.0.0 and contributing screenshots predate `531ddfe30`; the body says so.

## P11 Amendments (M/L)

- A-1 (2026-12-14, review round 1 of #6603 at `4cf57434c`; user decisions; fixed in `531ddfe30`) — (1) MIN001: no `testers` team exists, two linked labels answer 404 and #734 closed in 2018, so the contributor section drops all of them and the release steps drop `@testers`; replaces D-3's "kept as written". (2) MIN002: `MappingAttributes[]`, `CancellationTask`, `IDbTransaction -> IDbTransaction`, `LinqToDbConnectionOptionsBuilder` in the v5 guide (found by TO-10 after the first fix commit, fixed in `d78e049f5`), `inherited` for `inherit` (critic round 2, fixed in `6529d5007`) and the v5 fluent sample (instance field set in a static constructor, missing dot) are corrected, the older copies on the pages too. (3) SUG001: the v5 guide's fluent example repeated `5.0.0.md:179-250`; it links that section; replaces D-2's "text verbatim" for the block. (4) NIT001: typos, two damaged lines, a missing blank line. (5) Merge `4cf57434c` brought the parent up to `b7116ddc8`: no conflict, the own diff stayed 10 files +518/-10, no `[ActiveIssue]` gates on this branch.
  - re-derives: SC-1, SC-3, P3 (two lines), E-1, E-2, E-5, TO-4, P10; D-2 and D-3 (their "changed by A-1" lines). P4 / P7: no row changes, the link census and the include of `CONTRIBUTING.md` hold.
  - class: (MIN001, MIN002) `git grep` over `docs`, `README.md`, `CONTRIBUTING.md` and `Source/**/*.md` at `531ddfe30` for `labels/<name>` links to the two labels, `@testers`, `testers team`, `MappingAttributes[]`, `CancellationTask`, an `X -> X` replacement pair, an instance `MappingSchema` field and a bare `Build();` line: 0 hits; the label names without the URL form: `README.md:4` (P10); TO-10: 1 hit, fixed; (SUG001) text a guide shares with its host page: 5.0.0 none left, 4.0.0 the MiniProfiler interceptor (P10); `LinqToDbConnectionOptions*` elsewhere: 3.2.3, 3.3.0, 3.4.0, 3.4.3 (right for 3.x) and 4.0.0 `:287,417,449` (P10); (NIT001) `docs-page-sweep.ps1` over the own diff: 0, and a read of every added line.

## P12 Critic verdict (M/L)

- Round 1 (fable, 2026-12-05): **weak**. Searched: `linq2db/wiki|linq2db\.wiki` -i over the tree (a URL census covering XML docs, messages, analyzers, CLI, LINQPad, nuspec, docs, Build, `.github` — exactly P7's rows), `wiki|IDataContext is disposed|myget` excl. tests / analyzers, test assertions on the disposed exception (type / `ObjectName` only), the corpus for the page names, a heading census of 4.0.0 / 5.0.0 / 6.0.0 against the guides, full reads of `rn-lint.ps1`, `docs.yml`, `build.ps1`, `docfx.json`, `contrib.md` and every wiki / site pair. Held: P7's link census, U-2, D-3's include premise (`contrib.md:4`), `docs.yml:64` triggers on `CONTRIBUTING.md`. Objections → responses: v4 skips H3 → H5 (`:51`, `:94`) and has text under headings — D-2 / P3 admit the level fix and lint blank lines, TO-1's control is that skip; TO-1's instrument is out of tree with a stale default `-Dir` — path, `-Dir`, `-Only` pinned; inserting on 6.0.0 would shift `### Oracle` / `### SQLite` ids — bold lead-ins, TO-2 asserts 6.0.0's existing ids unchanged; v5 `fluent-mapping-changes` collision — named, TO-2 checks the target; TO-6 was pre-answered and three gaps exist — U-5 + a delta table with dispositions; U-4 missed `:1305` — cross-link; TO-3 too narrow and case-sensitive — widened; D-3 self-link — reworded, TO-4 checks it; `#testing-a-release-candidate` added to TO-2. Leads: the live-site 404 claim (D-4 / P10) — probe before the PR body states it; U-3's no-warning premise is inherited from PR 1. Not re-attacked: these rewrites.
- Round 2 (fable, A-1 delta with the diff 4cf57434c..d78e049f5, 2026-12-14): **weak**, no fix refuted. Held: every MIN002 correction and the `rc.1` rename against the tags; the v4 tables, the v5 and v6 items; the removed v5 example lost nothing; CONTRIBUTING reads as a complete process. Objections and response: G-09 claimed A-1 from a read made before it → re-recorded after a read of the fix diff; `inherited` is `inherit` in v4 → fixed in `6529d5007`, TO-10 widened and its blind spot stated; the MiniProfiler block repeats on 4.0.0, `README.md:4` names a missing label, a Preview 1 sample does not compile → P10; TO-1 / TO-2 / TO-10 had no run at the head → re-run; TO-9 hid the filled placeholder → stated. Not re-attacked: these wording and record changes.
