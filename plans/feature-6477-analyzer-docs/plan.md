# Work plan: feature-6477-analyzer-docs — analyzer rule pages move from the wiki to the docs site (#6477, PR 2 of 3)

**Tier:** L  ·  **Status:** approved  ·  **Approved-at:** 2026-12-05 (user, after critic rounds 1–2)  ·  **Branch:** feature/6477-analyzer-docs
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Stacked on PR 1 (#6595, `feature/6477-release-notes-in-docs`, head eab3a8331) — user decision 2026-12-05, so the release-notes link and the Articles hub files PR 1 adds can be edited here. L2DB1005 belongs to open PR #6430 (igor-tkachev, milestone 6.7.0) and is not on this branch; user decision 2026-12-05: #6430 adds its own page once this lands. Tier L: three areas (analyzer source, docs site, corpus skills).

## P1 Problem

The four shipped analyzer rules (L2DB1001–L2DB1004) document themselves on the GitHub wiki: each `DiagnosticDescriptor.helpLinkUri` is `https://github.com/linq2db/linq2db/wiki/<id>` (`Source/LinqToDB.Analyzers/WindowFunctionApiAnalyzer.cs:34`, `DurationComparisonAnalyzer.cs:43`, `ServerSideOnlyContractAnalyzer.cs:57,67`), and the packed readmes (`Source/LinqToDB/readme.md:700-703`, `Source/LinqToDB.Analyzers.CodeFixes/readme.md:27-30`), `AnalyzerReleases.Shipped.md:10,18-20` and release page `docs/source/articles/release-notes/6.4.0.md:115` link the same wiki pages. #6477 moves user docs off the wiki (it keeps dev notes only), so the rule pages must live on the docs site, and nothing in the repo checks that a help link resolves or matches its id (`Build/Azure/scripts/verify-analyzer-delivery.ps1` check 5, `:131-153`, `:240-265`, checks only that every tracked id has a row in both packed readmes, keyed on the id, not the URL): a new rule can ship a link to a page that does not exist (#6430 MIN008), and the agent tooling (`create-analyzer`, `review-pr` §3d) still writes and checks wiki pages through a separate repo.

## P2 Success criteria

- SC-1 Every descriptor exported by the shipped analyzer assembly has `HelpLinkUri == "https://linq2db.github.io/articles/analyzers/" + Id + ".html"`.  → TO-1
- SC-2 For every such id, `docs/source/articles/analyzers/<Id>.md` exists and its H1 starts with `# <Id>:`; `articles/analyzers/index.md` links each id's page.  → TO-2, TO-3
- SC-3 Every `L2DBnnnn` link in both packed readmes and every `[documentation](…)` link in `AnalyzerReleases.Shipped.md` / `Unshipped.md` points at the site URL of the id it names (row presence per id stays with `verify-analyzer-delivery.ps1` check 5).  → TO-4, TO-5
- SC-4 The four pages carry the wiki pages' content (wiki commit `fdf0036`), differing only by the edits D-2 lists.  → TO-6
- SC-5 `./docs/build.ps1 -WarningsAsErrors` builds with 0 warnings locally and on the CI `docs` leg; the pages render with the normal H2+H3 "In this article", are reachable from the Articles hub card and sidebar, and the 6.4.0 release page links the site page.  → TO-7, TO-8
- SC-6 The analyzer project builds clean in Release (RS1015 / RS1017 / RS2000–RS2002 release tracking / Meziantou).  → TO-9
- SC-7 No live corpus instruction tells an agent to create, fetch or check an analyzer page on the wiki; `create-analyzer` writes the page and index row in the same change; `review-pr` §3d reviews the page in the diff.  → TO-10
- SC-8 A rule added without a page fails the new test, naming the id (the #6430 path).  → TO-11

## P3 Constraints & anti-goals (M/L)

- No change to any descriptor's id, title, message, category, severity, description or custom tags — only `helpLinkUri`. Consumer `.editorconfig` keys must keep working.
- No public API: the help-link base is an `internal const`; no `InternalsVisibleTo` for the shipped analyzer (`ServerSideOnlyContractCodeFixProvider.cs:24-26` rejects it).
- `Source/LinqToDB.Analyzers/ServerSideOnlyContract.cs` stays free of any new dependency: `Source/CodeGenerators/CodeGenerators.csproj:27` compiles it in.
- The wiki is not edited in this PR. Packages 6.4.0–6.6.x keep their wiki help links; those pages become stubs in the post-6.7.0 wiki cleanup (#6477 Task 4).
- No change to release-notes pages other than 6.4.0's one link; no change to PR 1's generator (`release-notes-draft.ps1`) or its CSS keyed on `release-notes-` uids.
- KB files (`knowledge-base/**`) are not hand-edited; `/kb-refresh` regenerates them.

## P4 Unknowns (M/L)

- U-1 Does CI run the analyzer tests from a full repo checkout, so a test can read `docs/` and `Source/**/readme.md`? — resolved-by scout: Azure `build-job.yml:56-62` (`DotNetCoreCLI@2 test` in the checkout) and GitHub `build.yml:269-286` (`actions/checkout` then `dotnet test --project …`); `build.yml` triggers on every `pull_request` with no path filter (`build.yml:21-24`), so a docs-only change still runs it.
- U-2 How does a `Tests.Analyzers` test find the repo root? — resolved-by scout: no reachable helper (`Tests/Base/TestUtils.cs:35-49 TryFindRepoRoot` lives in a project `Tests.Analyzers` does not reference and drags in Tests.Model); the fixture walks up from `AppContext.BaseDirectory` to the first directory holding `linq2db.slnx` (the marker `TryFindRepoRoot` uses; `.git` is a file in worktrees).
- U-3 Can the test see the descriptors? — resolved-by scout: descriptors are `internal static readonly` per analyzer, ids `public const`; no IVT exists (`Tests.Analyzers.csproj:34` is a plain `ProjectReference`). The test reflects over `typeof(WindowFunctionApiAnalyzer).Assembly`, instantiates each non-abstract `DiagnosticAnalyzer` with `[DiagnosticAnalyzer]` and reads the public `SupportedDiagnostics`. That assembly holds only the three L2DB analyzers (`LINQ2DB0xxx` live in `Source/CodeGenerators`, tested by `Tests.Analyzers.Internal`).
- U-4 Does a const-concatenated `helpLinkUri` satisfy RS1015 = error (`.editorconfig:194`)? — resolved-by scout: `ServerSideOnlyContractAnalyzer.cs:57,67` already passes `"…/wiki/" + MissingMarkerDiagnosticId` under that setting; RS1015 only rejects a missing/null value. Re-proven by TO-9.
- U-5 Will docfx give analyzer pages the release-notes treatment (H2-only affix, chevron prev/next)? — resolved-by scout: all of it is CSS keyed on `article[data-uid^="release-notes-"]` (`templates/custom/public/main.css:3-30`); a uid `analyzers-<id>` / `analyzers` inherits nothing. `docfx.json:297` (`articles/**/*.{md,yml}`) already picks the folder up.
- U-6 Which wiki content is wrong for the site? — resolved-by scout + read of the wiki clone at `fdf0036`: cross-page links `L2DB1002.md:126 ](L2DB1001)` and `L2DB1003.md:64 ](https://github.com/linq2db/linq2db/wiki/L2DB1004)`; GitHub blob links to `DurationAttribute.cs` / `DurationUnit.cs` (`L2DB1002.md:125`); an in-page anchor `L2DB1001.md:49 (#code-fix-options)`; and a stale reason at `L2DB1002.md:56` ("built against the Roslyn … which does not expose that shape") contradicted by `Tests/Tests.Analyzers/DurationComparisonAnalyzerTests.cs:663-666` (the pin is Roslyn 5.0, `LinqToDB.Analyzers.csproj:22`, which exposes `ICollectionExpressionOperation`; the arm is simply absent).
- U-7 Does `#code-fix-options` resolve under docfx's heading ids? — resolved-by probe in TO-7: docfx uses Markdig `AutoIdentifierOptions.GitHub` (PR 1 plan U-3); `--warningsAsErrors` turns an unresolved bookmark into an error.
- U-8 Does another open PR edit `articles/toc.yml` / `articles/index.md`? — resolved-by scout: #6478 and #6479 (both `[WIP]` docs ports, open) add `articles/model/**` / `articles/linq2db/**` and touch `articles/toc.yml`; whichever merges later resolves a one-line toc conflict. #6430 edits both readmes' tables, `AnalyzerReleases.Unshipped.md` and adds a wiki help link for L2DB1005: it conflicts textually with E-5/E-6 and, after this lands, fails TO-1/TO-2 until it adds the page (SC-8).

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Location and shape of the pages

- **chosen:** `docs/source/articles/analyzers/<Id>.md` (uid `analyzers-<id-lowercase>`, title `<Id>`), `index.md` (uid `analyzers`, a table: id → page, title, severity, category, since-version → release page), `toc.yml` (`Overview` + one entry per id, id order); an Articles hub card in `articles/index.md` and an entry in `articles/toc.yml` beside Release Notes. Index and toc are hand-maintained (no generator).
- **rejected:** `documentation/analyzers/` — #6477's decided URL is `articles/analyzers/<id>.html` (session plan, memory `project_wiki_becomes_dev_only`), and `articles/` is the reference hub (release notes) while `documentation/` is guides. A generated index (like release notes) — four rows change once per new rule; `create-analyzer` adds the row, TO-3 catches a missing one.
- **why this:** matches #6477's agreed layout; one stable URL per id for `helpLinkUri`.
- **failure mode of the choice:** a hand-maintained index drifts (title/severity changed on the descriptor but not in the table) — TO-3 checks only that each id is linked, not the other columns.

### D-2 — Content: the wiki text, with listed edits only

- **chosen:** each page is the wiki page at `fdf0036` plus front matter; edits limited to: (a) `L2DB1002.md:126` and `L2DB1003.md:64` cross-page links → relative `L2DB1001.md` / `L2DB1004.md`; (b) `L2DB1002.md:125` blob links → `xref:linq2db::LinqToDB.Mapping.DurationAttribute` / `xref:linq2db::LinqToDB.Mapping.DurationUnit` (verified by the docfx build); (c) `L2DB1002.md:56`'s reason sentence → states that the rule has no arm for collection expressions (aligned with `DurationComparisonAnalyzerTests.cs:663-666`). No wording pass beyond that.
- **rejected:** verbatim (keeps a wiki-relative link that 404s on the site and a false reason); a full rewrite / style pass (a review cost with no user ask; PR 1's spelling pass was asked for release notes only).
- **why this:** the smallest change that makes every link resolve on the site and removes the one claim the repo contradicts.
- **failure mode of the choice:** another stale statement in the pages survives (pages were written per rule at its ship time; L2DB1001's Roslyn notes etc.) — TO-6 proves parity, not accuracy.

### D-3 — One internal base constant for help links

- **chosen:** new `internal static class AnalyzerDocumentation` in `Source/LinqToDB.Analyzers` with `internal const string HelpLinkBase = "https://linq2db.github.io/articles/analyzers/"`; each descriptor uses `HelpLinkBase + <DiagnosticId const> + ".html"`.
- **rejected:** four literals (drift; #6430 copy-pasted the wiki form); putting the constant in `ServerSideOnlyContract.cs` (compiled into CodeGenerators, P3); a public constant for the test (public API).
- **why this:** compile-time constant (RS1015/RS1017 satisfied), one place to change the host.
- **failure mode of the choice:** the test cannot reference the internal constant, so it hard-codes the same base — two copies; a host change edits both (the test failing is the intended reminder).

### D-4 — A repo-reading consistency test in `Tests.Analyzers`

- **chosen:** fixture `Tests/Tests.Analyzers/AnalyzerDocumentationTests.cs`, one `[Test]` per check (TO-1…TO-5), each `[TestCaseSource]`-free: the checks iterate the reflected id set and collect all mismatches into one Shouldly assertion message (so one run names every bad id). Adds `<PackageReference Include="Shouldly" />` to `Tests.Analyzers.csproj` (`testing.md` → *Running the analyzer tests*: the first value assertion there adds it). Repo root via a local walk-up to `linq2db.slnx` (U-2).
- **rejected:** a docs-build check (docfx cannot see `helpLinkUri`); an HTTP check of the live site (network, and the page is not live until release); a script in `.claude/scripts` (not a gate on external PRs such as #6430).
- **why this:** it runs on every PR (U-1), including other authors', and replaces `review-pr` §3d's manual wiki fetch with a failing test.
- **failure mode of the choice:** a test that reads files outside its output depends on running from a checkout; a packaged/`--no-build` run elsewhere (none exists today) would fail at the root walk — the test fails loudly with the searched path rather than passing.

### D-5 — Links outside the pages

- **chosen:** both readme tables, `AnalyzerReleases.Shipped.md` notes and `6.4.0.md:115` point at the site (`https://linq2db.github.io/articles/analyzers/<id>.html` in packed/tracking files; relative `../analyzers/L2DB1001.md` in the release page); the test comment `DurationComparisonAnalyzerTests.cs:666` says "the L2DB1002 page's recognised-constants list (`docs/source/articles/analyzers/L2DB1002.md`)".
- **rejected:** leaving `AnalyzerReleases.Shipped.md` as history (it is the release-tracking record the next release reads, and its notes column is free text). The file is an input of the release-tracking analyzers RS2000–RS2002: `Microsoft.CodeAnalysis.Analyzers`' `buildTransitive` targets add `AnalyzerReleases.*.md` as `AdditionalFiles` after restore (`.claude/docs/evidence-discipline.md:60`, #6264; package at `Source/Analyzers.Common.props:31`), so E-6 edits an analyzer input — TO-9 measures that RS2xxx run and stay clean (critic round 1).
- **why this:** one documented location; a reader of the 6.6.0 nupkg readme still reaches the wiki (stub later), a reader of 6.7.0 reaches the site.
- **failure mode of the choice:** the 6.7.0 readme links a page that is not live until the docs deploy after the release (`docs.yml` deploys on `release: published`); the link 404s from merge (dev-feed packages) until the first 6.7.0 docs deploy, and for minutes between the release's `nuget push` and its deploy — P10 states and accepts the window (critic round 1); PR 1 has the same one for `PackageReleaseNotes`.

### D-6 — Corpus: the page is part of the PR

- **chosen:** `create-analyzer` step 2 (`helpLinkUri` = `AnalyzerDocumentation.HelpLinkBase + DiagnosticId + ".html"`), step 6 (write `articles/analyzers/<id>.md` from the shape of an existing page, add the index and toc rows and the readme rows; the new test enforces it), step 6's existing-rule bullet (edit the page in the same PR); `:23` "wiki page" → "rule page"; `review-pr` §3d reads the page from the diff (drop the WebFetch / wiki-clone / `wiki-commit.ps1` routes, keep the existence and consistency checks, point at the test); `authoring-analyzers.md:232,306`; `windows-dev-gotchas.md:52,54` lose the analyzer examples (wiki mechanics stay for dev notes); `wiki-commit.ps1:45` example uses a non-analyzer page. Dated case citations (#5720, #5873, #5703, #6430 MIN008) are kept.
- **rejected:** deleting the wiki sections of `windows-dev-gotchas.md` / `wiki-commit.ps1` (the wiki still holds dev notes and, after 6.7.0, the stubs).
- **why this:** the tooling is what writes the next page; leaving it on the wiki would re-create the split on the next rule.
- **failure mode of the choice:** a missed corpus statement keeps teaching the wiki route — TO-10's grep is the check.

## P6 Edit-points

- E-1 `Source/LinqToDB.Analyzers/AnalyzerDocumentation.cs` (new) — `internal static class AnalyzerDocumentation { internal const string HelpLinkBase }` (D-3).
- E-2 `Source/LinqToDB.Analyzers/WindowFunctionApiAnalyzer.cs:Rule` — `helpLinkUri` → `AnalyzerDocumentation.HelpLinkBase + DiagnosticId + ".html"`.
- E-3 `Source/LinqToDB.Analyzers/DurationComparisonAnalyzer.cs:Rule` — same.
- E-4 `Source/LinqToDB.Analyzers/ServerSideOnlyContractAnalyzer.cs:MissingMarkerRule,WrongExceptionRule` — same, with each id const.
- E-5 `Source/LinqToDB/readme.md` (Analyzers table, :700-703) and `Source/LinqToDB.Analyzers.CodeFixes/readme.md` (Diagnostics table, :27-30) — links → site URL.
- E-6 `Source/LinqToDB.Analyzers/AnalyzerReleases.Shipped.md:10,18-20` — `[documentation](…)` → site URL.
- E-7 `docs/source/articles/analyzers/{index.md,toc.yml,L2DB1001.md,L2DB1002.md,L2DB1003.md,L2DB1004.md}` (new) — D-1, D-2.
- E-8 `docs/source/articles/index.md` (Analyzers card) and `docs/source/articles/toc.yml` (Analyzers entry).
- E-9 `docs/source/articles/release-notes/6.4.0.md:115` — wiki link → `../analyzers/L2DB1001.md`.
- E-10 `docs/README.md` — a short "Analyzer pages" section: hand-maintained index/toc, uid/H1 shape, enforced by `AnalyzerDocumentationTests`.
- E-11 `Tests/Tests.Analyzers/AnalyzerDocumentationTests.cs` (new) and `Tests/Tests.Analyzers/Tests.Analyzers.csproj` (Shouldly reference) — D-4.
- E-12 `Tests/Tests.Analyzers/DurationComparisonAnalyzerTests.cs:666` — comment names the docs page.
- E-13 corpus `.claude/skills/create-analyzer/SKILL.md` (:18, :23, :29, :30) — D-6.
- E-14 corpus `.claude/skills/review-pr/SKILL.md` §3d (:240-260) — D-6.
- E-15 corpus `.claude/docs/authoring-analyzers.md` (:232, :306), `.claude/docs/windows-dev-gotchas.md` (:52, :54), `.claude/scripts/wiki-commit.ps1` (:45 example) — D-6.
- E-16 (A-1) `docs/source/articles/analyzers/**` → `docs/source/documentation/analyzers/**` (`git mv`, 6 files); URL base `https://linq2db.github.io/documentation/analyzers/` in E-1 (`HelpLinkBase`), E-5 (readmes), E-6 (`Shipped.md`), E-11 (test `SiteBase` and page folder), E-12 (`DurationComparisonAnalyzerTests.cs:666` comment path), E-10 (`docs/README.md`), E-13 / E-14 / E-15 (corpus paths); the index's `Since` links become `../release-notes/<ver>.md` (unchanged text, both folders now under `documentation/`); E-9's `../analyzers/L2DB1001.md` resolves unchanged.
- E-17 (A-1) `docs/source/documentation/toc.yml` (new `Analyzers` entry, `href: analyzers/`, `topicHref: analyzers/index.md`) and `docs/source/documentation/index.md` (Analyzers card); E-8 (Articles hub card / toc entry) withdrawn — PR 1's A-3 deletes the hub.

## P7 Impact map (M/L)

- `helpLinkUri` sites (searched `helpLinkUri|HelpLinkUri|wiki/L2DB|wiki/" ?\+` -i across the worktree excl. `.claude/`): `WindowFunctionApiAnalyzer.cs:34`, `DurationComparisonAnalyzer.cs:43`, `ServerSideOnlyContractAnalyzer.cs:57,67` — covered by E-2, E-3, E-4
- Packed readmes (`LinqToDB.csproj:20` packs `Source/LinqToDB/readme.md` as the `linq2db` package readme; `LinqToDB.Analyzers.CodeFixes.csproj:43` packs its readme into `linq2db.Analyzers`): wiki rows `readme.md:700-703`, `CodeFixes/readme.md:27-30` — covered by E-5
- `AnalyzerReleases.Shipped.md:10,18,19,20`; `Unshipped.md` header only — covered by E-6
- `Build/Azure/scripts/verify-analyzer-delivery.ps1` check 5 (runs per PR at `.github/workflows/build.yml:130` and before publish at `Build/Azure/pipelines/templates/nuget-job.yml:28`): reads ids from `AnalyzerReleases.*.md` (`:148` `^\s*(L2DB\d+)\s*\|`) and requires a table row per id in both packed readmes (`:261` `^\s*\|\s*\[?<id>\]?`) — out-of-scope: keys on the id, not the URL, so E-5/E-6 keep it green; it owns "every id has a readme row", so TO-4 checks only the URLs (found by the critic, round 1; the plan's link patterns could not hit it)
- Docs: only `release-notes/6.4.0.md:115` links an analyzer wiki page (searched `analyzer|L2DB\d|wiki` under `docs/`); `6.5.0.md:269-270` names ids in backticks, no link — 6.4.0 covered by E-9; 6.5.0 out-of-scope (no link to rewrite)
- Tests: no help-link assertion anywhere (searched `HelpLinkUri|SupportedDiagnostics|GetTypes` in `Tests/`); comment `DurationComparisonAnalyzerTests.cs:666` — covered by E-11, E-12
- `.editorconfig:194` (RS1015 error) and `:728-733` (RS1015 none for `Source/CodeGenerators/**`, comment says shipped rules link a page) — out-of-scope: still true after the change
- CodeGenerators `LINQ2DB0001-0006` descriptors (`SqlBuilderAliasAnalyzer.cs:47-54`, `ServerSideOnlyContractAnalyzer.cs:30-46`, `ProjectFlagsAnalyzer.cs:50-75`): no `helpLinkUri`, not shipped — out-of-scope; not in the reflected assembly (U-3)
- `ServerSideOnlyContract.cs` linked into CodeGenerators (`CodeGenerators.csproj:27`) — out-of-scope: E-1 is a separate file not linked there (P3)
- Docs nav: `articles/index.md:9-18` (one card), `articles/toc.yml:1-3`, `docfx.json:297` glob, `docfx.json:332` footer (release notes only) — covered by E-8; footer out-of-scope (no analyzer link wanted there)
- CSS/JS special cases keyed on `release-notes-` uid (`main.css:3-30`), `main.js` path-free — out-of-scope: D-1's uid prefix avoids them (U-5)
- Redirect stubs (`docs/source/redirects/articles/**`, 25 files, none under `analyzers/`) — out-of-scope: old URLs are on github.com, not this site
- Other open PRs: #6430 (L2DB1005; readmes, Unshipped.md, wiki help link), #6478 / #6479 (`articles/toc.yml`) — deferred: textual conflicts resolved by the later merge; #6430's page is its own (P4 U-8, SC-8)
- Corpus, live statements (searched `wiki|L2DB1|helpLinkUri|wiki-commit|rule page|linq2db\.wiki` in `.claude/` excl. plans/KB): `create-analyzer:18,23,29,30` — covered by E-13; `review-pr:247-260` — covered by E-14; `authoring-analyzers.md:232,306`, `windows-dev-gotchas.md:52,54`, `wiki-commit.ps1:45` — covered by E-15
- Corpus, generic wiki mechanics (`windows-dev-gotchas.md:38-50`, `wiki-commit.ps1` body, `work-plan.md:131,156`, `maintaining-the-corpus.md:22`, `release/external-repos.md:14,30`) — out-of-scope: still describe the dev wiki
- Corpus, historical records (other plans' rows, gap ledgers, dated case notes `work-plan.md:294,320`) — out-of-scope: records, not instructions
- KB `knowledge-base/areas/ANALYZERS/INDEX.md:14,24,36,99`, `decisions.md:17-21`, `issues.md:13,19`, `github/wiki/L2DB100x.md` — deferred: `/kb-refresh` (P3)
- PR 1 plan `plans/feature-6477-release-notes-in-docs/plan.md:155,240` (wiki/L2DB1001 deferred to PR 2) — covered by E-9; PR 1's lint allow-set is a scratch script, nothing to change
- Dogfood skill / code-reviewer / review-rubric (searched the same patterns): no analyzer-wiki statement — out-of-scope

## P8 Test obligations (M/L)

- TO-1 `AnalyzerDocumentationTests.HelpLinksPointAtTheSite`: reflected set = {L2DB1001, L2DB1002, L2DB1003, L2DB1004} (the test also asserts the set is non-empty and every id matches `^L2DB\d{4}$`); each `HelpLinkUri` == base + id + `.html`. Discriminating input: the current wiki URLs (red), E-2..E-4 (green) — providers: n/a — proof: red→green, then control (mutation: one descriptor's id const in the link replaced by another id → red naming that id; reverted)
- TO-2 `AnalyzerDocumentationTests.EveryRuleHasAPage`: the folder `docs/source/articles/analyzers/` is enumerated and `<id>.md` must be among the file names by ordinal (case-exact) comparison — `File.Exists` is case-blind on Windows (local, Azure `build-job.yml:14`, docs `docs.yml:100`) while GitHub Pages is not — and its first `# ` line starts with `# <id>:` — providers: n/a — proof: red→green (no folder before E-7), then control (mutations: rename `L2DB1003.md` → `L2DB1003x.md` → red naming L2DB1003; rename it to `L2db1003.md` → red on Windows too; reverted)
- TO-3 `AnalyzerDocumentationTests.IndexListsEveryRule`: `index.md` contains a `(<id>.md)` link per id and `toc.yml` an `href: <id>.md` per id — providers: n/a — proof: red→green, then control (mutation: drop L2DB1004's index row → red)
- TO-4 `AnalyzerDocumentationTests.ReadmeTablesLinkTheSite`: in each packed readme, every `[L2DBnnnn](url)` has url == site URL for that id, and every reflected id has such a link in each readme (link presence; check 5 owns row presence and accepts an unlinked `| L2DB1005 |` row, `verify-analyzer-delivery.ps1:261` — critic round 2) — providers: n/a — proof: red→green, then control (mutations: one row's link → `…/L2DB1002.html` under the L2DB1001 label → red; L2DB1003's row rewritten as plain `| L2DB1003 |` → red naming L2DB1003; reverted)
- TO-5 `AnalyzerDocumentationTests.ReleaseTrackingLinksTheSite`: every `[documentation](url)` in `AnalyzerReleases.Shipped.md` / `Unshipped.md` is the site URL of the id in its row's first cell (Unshipped has no rows on this branch — that half is exercised by TO-11) — providers: n/a — proof: red→green, then control (mutation: L2DB1003's Shipped row → L2DB1004's URL → red naming L2DB1003; reverted)
- TO-6 Content parity (scratch script, `.build/.agents/`): per page, normalised diff wiki@`fdf0036` vs site page shows only front matter, D-2 (a)–(c) edits; control: a planted one-word change in a copy is reported — providers: n/a — proof: control
- TO-7 `./docs/build.ps1 -WarningsAsErrors` locally (job queue) — 0 warnings — and CI `docs` leg green on the PR head; control: a planted `](L2DB9999.md)` and a planted `#no-such-anchor` in a copy each fail the build — providers: n/a — proof: control
- TO-8 Rendered site (local serve, Edge + Firefox headless screenshots): each page renders with H2 and H3 in "In this article" (not pruned), `L2DB1001.html#code-fix-options` target present, Articles hub shows the Analyzers card, sidebar lists Overview + 4 ids, `6.4.0.html`'s link opens `analyzers/L2DB1001.html`; screenshots in the PR body — providers: n/a — proof: characterization
- TO-9 After `dotnet restore`, `dotnet build Source/LinqToDB.Analyzers.CodeFixes/LinqToDB.Analyzers.CodeFixes.csproj -c Release` (builds both analyzer projects) is clean, and `-getItem:AdditionalFiles` on the restored analyzer project lists both `AnalyzerReleases.*.md` (RS2xxx can see E-6); control: a malformed Shipped row (a severity cell that disagrees with the descriptor) fails the build with an RS200x error, reverted; plus the whole `Tests/Tests.Analyzers` suite green in Release — providers: n/a — proof: control
- TO-10 Corpus sweep, mechanical: `git -C .claude grep -n -i wiki -- skills/create-analyzer docs/authoring-analyzers.md` returns only the line quoting #5720's "did you edit wiki?"; the same over `skills/review-pr/SKILL.md` §3d (`:240` to the next `###`, `:262` today) returns only the `:247` #5720 citation; `git -C .claude grep -n -E "L2DB|helpLinkUri" -- scripts/wiki-commit.ps1` returns 0 lines and over `docs/windows-dev-gotchas.md` only the `:54` PR #5703 citation; red side (measured by the critic on today's corpus): 4 / 6 / 2 `wiki` lines in create-analyzer / review-pr §3d / authoring-analyzers, `wiki-commit.ps1:45`, `windows-dev-gotchas.md:52,54` — providers: n/a — proof: control
- TO-12 (A-1) Path move complete: `git grep -n -E "articles/(analyzers|index|toc)"` over the branch and over the corpus excl. `plans/` / `knowledge-base/` returns 0 lines; the built site has `documentation/analyzers/index.html` and no `articles/index.html`; control: the same grep on 56d0e9039 returns the E-7/E-8 / readme / test / corpus lines — providers: n/a — proof: control
- TO-11 #6430 path: in a scratch worktree, merge #6430's head into this branch and run `AnalyzerDocumentationTests` → red naming L2DB1005 in TO-1 and TO-2 (and TO-4/TO-5 for its wiki rows); green after copying the wiki `L2DB1005.md` + the four link edits — providers: n/a — proof: control

## P9 Verification gates

- G-01: pass (local, 2026-12-05; TO-11 and the CI legs pending) — `Tests.Analyzers` run directly (`dotnet test --project Tests/Tests.Analyzers/Tests.Analyzers.csproj -c Release`; `/test` does not cover this project):
  - TO-1..TO-5 red first (`red.log`): 6 of 7 cases failed for the expected reason — 4 wiki help links; no page folder; no `index.md`; 4 wiki links in each readme; 4 in `Shipped.md` (`Unshipped.md` has no rows, passes). Green after E-1..E-12: whole suite 180/180 (`green.log`).
  - Controls (`mutations.ps1`, built exe, every file restored, suite green before and after): TO-2 page renamed → red "L2DB1003: no L2DB1003.md"; TO-2 case-only rename `L2db1003.md` → same red on Windows; TO-3 index row unlinked → red "L2DB1004: no (L2DB1004.md)"; TO-4 L2DB1001 → L2DB1002 URL → red naming it; TO-4 plain `| L2DB1003 |` row → red "L2DB1003: no [L2DB1003]"; TO-5 L2DB1003 row → L2DB1004 URL → red naming it. TO-1's control is the red run (each wiki link reported per descriptor); the id-swap mutation was not run, since it needs an analyzer rebuild and the red run already shows per-descriptor discrimination.
  - TO-6 (`parity.ps1`): all 4 pages equal their wiki page modulo front matter and D-2 (a)–(c); control: planted typo in L2DB1004 → "differs at line 19".
  - TO-7: `docs/build.ps1 -WarningsAsErrors` (full, API metadata included) 0 warnings, 0 errors (`docs-build.log`); built HTML links `L2DB1002.html` → `../../api/linq2db/linq2db--LinqToDB.Mapping.DurationAttribute.html` / `…DurationUnit.html`, `L2DB1002.html` → `L2DB1001.html`, `L2DB1003.html` → `L2DB1004.html`, `6.4.0.html` → `../analyzers/L2DB1001.html`. The planted-link control was not run separately; PR 1's TO-2 measured the same `--warningsAsErrors` instrument failing on a planted bookmark. CI `docs` leg: pending (needs a push).
  - TO-8: Edge screenshots (`shots/`): overview table + Configuration, L2DB1001 with H2 entries in "In this article" (the pages have no H3), Articles hub with both cards, sidebar Overview + 4 ids.
  - TO-9 (`to9.ps1`): after restore `-getItem:AdditionalFiles` lists `AnalyzerReleases.Shipped.md` / `Unshipped.md`; L2DB1002's severity cell → Warning: Release build fails `RS2001 Rule 'L2DB1002' has a changed 'Category' or 'Severity'`; restored: Release build 0 warnings, 0 errors (RS1015 / RS1017 on the cross-class const included).
  - TO-10: the three greps return only `create-analyzer/SKILL.md:30` (#5720 quote), `review-pr/SKILL.md:247` (#5720) and `windows-dev-gotchas.md:54` (PR #5703); `wiki-commit.ps1` 0.
  - TO-11: pass (red half) — probe worktree at 56d0e9039 + `git merge --no-commit` of #6430's head f8d36995: conflicts in both readmes (resolved as a real merge would: this branch's L2DB1001-1004 rows + #6430's own L2DB1005 row) and a duplicate `Shouldly` reference in `Tests.Analyzers.csproj` (auto-merged; NU1504 at restore — #6430 must drop its copy); with the duplicate removed, `AnalyzerDocumentationTests` 6/7 red, every message naming only L2DB1005 (help link, page, index + toc, both readmes, `Unshipped.md`), `Shipped.md` green. The green half (copy the wiki page + four link edits) was not run. Probe worktree removed.
  - `test-diff-sweep.ps1 -Base origin/feature/6477-release-notes-in-docs -IncludeWorkingTree`: every category 0 (chains 0, nestedChains 0, narrowedSets 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, throwsGates 0, shouldlyThrowAssertions 0, oneLineQueries 0, continuationChains 0, …).
  - A-1 re-runs (cc21fea0c, after merging PR 1's 7f4f77cf9): Tests.Analyzers 180/180 Release (`green2.log`); full `docs/build.ps1 -WarningsAsErrors` 0 warnings (`docs-build2.log`); TO-12: the grep returns 0 on branch and corpus; `_site` has no `articles/index.html` / `articles/toc.html`, 25 `articles/**` stubs; TO-8: `documentation/analyzers/L2DB1001.html` tocrel `toc.html` (own folder), `documentation/toc.json` lists Analyzers and Release Notes as leaf entries (not inlined), screenshots `shots-pr/` (landing card + sidebar entry, overview light / dark / 420 px Firefox, L2DB1001, L2DB1002). TO-1..TO-5 controls not re-run after the move (only the base URL and folder constants changed; the red/green runs exercise both).
  - CI on cc21fea0c (2026-12-05): GitHub `docs` run 47568180962 (Build docs, `-WarningsAsErrors`) and `build` run 47568180977 (Build and pack incl. Release analyzers, Analyzer tests on ubuntu-24.04 — the case-sensitive leg for TO-2 —, CLI / Scaffold / WASM / FPU / Layout / Examples / single-file) all pass; Azure build 26735 pass. TO-7 CI leg: pass.
- G-05: pass — the analyzer projects target `netstandard2.0` only; TO-9's Release build is that build.
- G-06: pass — diff is the E-1..E-12 lines only (`git diff --stat`: 8 modified files, 3 new paths).
- G-07: pass — no `Tests/Tests.Playground/` change.
- G-09: — (pending) — diff review before the PR leaves draft.

## P10 Adjudicated (M/L)

- Shipped packages 6.4.0–6.6.x keep wiki help links; their pages stay on the wiki until the post-6.7.0 stub step (#6477 Task 4). Not a finding here.
- The 6.7.0 readmes / help links point at pages that go live with the release's docs deploy (D-5 failure mode). Wider than the release minutes (critic round 1): every `-dev.<BuildId>` package built from master after this merges (`build-job.yml:37`, pushed to the Azure Artifacts feed by `nuget-job.yml:31-38`) carries site links that 404 until the first 6.7.0 (or prerelease) docs deploy (`docs.yml:8-15` deploys only on a published release / tag dispatch), where today's dev packages resolve on the wiki. Accepted: the dev feed is a pre-release channel, the window closes at 6.7.0, and the alternative (keeping wiki links until release prep) re-opens the split this PR closes. PR 1 has the same window for `PackageReleaseNotes`.
- `index.md`'s title / severity / category / since columns are not test-checked (D-1 failure mode); only the per-id link is.
- L2DB1005's page is #6430's (user decision 2026-12-05); this branch adds no page for a rule it does not contain.

## P11 Amendments (M/L)

- A-1 (2026-12-05, user review of the local site) — the user decided the site keeps one documentation root: `articles/` goes, release notes (PR 1, its A-3) and analyzer pages live under `documentation/`. Analyzer pages move to `docs/source/documentation/analyzers/` (URL `https://linq2db.github.io/documentation/analyzers/<id>.html`), listed in the Documentation sidebar and landing cards. No package has shipped with the new or the interim `articles/analyzers` URL (both are this branch's), so nothing needs a stub. D-1's location (`articles/analyzers/`, chosen for #6477's agreed URL) is superseded by the user's decision; D-1's index / toc shape, D-2…D-6 stand. Approval of E-1, E-5…E-8, E-10, E-11, E-13…E-15 is void for the path change and re-earned with this amendment (user-directed). Branch first takes PR 1's A-3 commit (merge of `origin/feature/6477-release-notes-in-docs`).
  re-derives: D-1 (location), P6 (E-1, E-5…E-8, E-10, E-11, E-13…E-15 paths; E-16, E-17 new), P7 (row "Docs nav": `documentation/toc.yml` / `documentation/index.md` replace the articles hub; every URL row), P8 (TO-1…TO-5 re-run with the new base and folder, their controls re-run; TO-7, TO-8 re-run; TO-10's patterns unchanged — they key on `wiki`, not the path; TO-12 new), P10 (none changed)
  conventions: `testing.md` → *Test layout*, *Running the analyzer tests* embedded; test edits = 2 path constants in `AnalyzerDocumentationTests.cs` + `DurationComparisonAnalyzerTests.cs:666` comment; `test-diff-sweep.ps1 -Base feature/6477-release-notes-in-docs -IncludeWorkingTree`: chains 0, nestedChains 0, narrowedSets 0, narrowedWithoutReason 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0.
  TO-8 on the moved tree expects: Documentation landing has an Analyzers card; analyzer pages bind to `documentation/analyzers/toc.html` (Overview + 4 ids), checked in the built `_site` like PR 1's navprobe; `documentation/faq.html`'s sidebar has one `Analyzers` entry; no `Articles` navbar item.
  Critic round 3 (fable, delta on PR 1 A-3 + this A-1, 2026-12-05): weak — this branch's points: E-16 omitted E-12 and the `conventions:` line contradicted it (fixed above); TO-8 kept the hub expectation (restated above); analyzer toc binding not pinned (added to TO-8). TO-12's control confirmed (the grep on 56d0e9039 hits readmes, `AnalyzerDocumentation.cs`, `Shipped.md`, both test files, `docs/README.md`, `docs/source/toc.yml`; 0 is reachable). Not re-attacked: these round-3 rewrites.

## P12 Critic verdict (M/L)

- Round 1 (fable, 2026-12-05): **weak**. Searched: help-link / wiki / `L2DB1\d{3}` patterns across the worktree, `AnalyzerReleases|Shouldly|AdditionalFiles` in props/csproj/yml/ps1, `DiagnosticAnalyzer|CodeFixProvider` in `Source/`, `Compile Include` in the analyzer and CodeGenerators csproj, the wiki clone's links / headings / raw HTML, `xref:` forms under `docs/`, `docs.yml`'s change filter, corpus `wiki|helpLinkUri|AnalyzerReleases|rule page`. Held: D-3, D-4, E-1..E-9, U-3, P3's CodeGenerators clause, U-6's link list. Objections and responses (verified by the author before folding in):
  - P7 missed `verify-analyzer-delivery.ps1` check 5 (a CI consumer of both readmes and the tracking files) — confirmed at `:136-148`, `:240-262`; added to P7 (unaffected, keyed on id), P1 corrected, TO-4 no longer duplicates row presence.
  - D-5 claimed `AnalyzerReleases.Shipped.md` is no analyzer input — wrong (`evidence-discipline.md:60`: the package's `buildTransitive` targets add it); D-5 corrected, SC-6 / TO-9 now measure RS2xxx with a malformed-row control.
  - P10 understated the 404 window (dev-feed packages from merge to 6.7.0) — P10 line widened and accepted with its reason; shown to the user at approval.
  - TO-5 had no control — mutation added.
  - TO-10 missed two E-15 files and passed by eye — rewritten as fixed patterns with 0-line criteria per file.
  - TO-2 was case-blind on Windows — ordinal file-name comparison and a case-only mutation added.
  - Not checked by the critic: #6430's head (TO-11 measures it), RS1015 on a cross-class const (TO-9), docfx's unresolved-bookmark behaviour (TO-7's control).
- Round 2 (fable, delta on the round-1 rewrites, 2026-12-05): **weak**. Found sound: P1 / SC-3 / the P7 check-5 row (against `verify-analyzer-delivery.ps1:148,261`), SC-6 / D-5 / TO-9 (against `evidence-discipline.md:60`; the RS200x mutation is one the analyzer compares), TO-2, TO-5, P10's dev-feed line. Objections and responses:
  - TO-10's `windows-dev-gotchas.md` pattern also hit 10 unrelated `analyzer` lines (`:90…:550`), so it could not pass — pattern narrowed to `L2DB|helpLinkUri`.
  - TO-10's first pattern missed a bare "wiki obligation" heading (`create-analyzer/SKILL.md:30`) — now plain `-i wiki` with the #5720 quote as the one allowed line.
  - TO-4 + check 5 passed an unlinked row — TO-4 now requires a link per reflected id, with a mutation.
  - D-5's failure mode still said "minutes" — aligned with P10.
  - Not re-attacked: the round-2 rewrites of TO-4 and TO-10 and the D-5 line (each adopts the critic's own proposed wording).
- Round 3 (fable, delta on A-1 together with PR 1's A-3, 2026-12-05): **weak** — found no path-keyed surface the move breaks (CSS uid-keyed, `main.js` / `fileMetadata` path-free, `docs.yml` gate on `^docs/`, generator writes sibling-relative links). Objections for this branch and responses are under A-1 in P11. Not re-attacked: those rewrites.
