# Work plan: feature-docs-api-frameworks — API reference: all frameworks on one page, one EF Core section

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-07  ·  **Branch:** feature/docs-api-frameworks
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Was stacked on `infra/update-docfx`, PR #6610 (the docfx pin `linq2db-20261207-40f0a83`, which has the options used here); #6610 merged 2026-12-07 and the base is now `master`. Milestone 6.7.0. User decision 2026-12-07: option "c" (frameworks, picker, implementing types, one EF Core section with redirects).

## P1 Problem

The API reference shows one target framework per package (net11.0), so a net462 / netstandard2.0 / net10.0 user cannot see which members exist for them. EF Core is three separate sections (`api/linq2db.efcore.3`, `.10`, `.11`) with the same 20 pages each. Interface pages do not list implementing types.

## P2 Success criteria

- SC-1 A multi-targeted package's API page carries an `Applies to` line naming every framework it exists in, with net11.0 content as the default. → TO-1
- SC-2 The site has one EF Core section, `api/linq2db.efcore/`, whose pages name EF Core 3.1 / 10 / 11 without frameworks; `toc.yml` has one EF Core entry. → TO-2
- SC-3 (withdrawn by A-4) Each of the 60 published `api/linq2db.efcore.{3,10,11}/*.html` content pages still resolves: it lands on the matching new page with that EF Core version picked and the member anchor kept. → TO-3, TO-4
- SC-4 The navbar has the framework picker on the pages of every multi-framework package, and the EF Core picker on EF Core pages. → TO-5
- SC-5 `docs/build.ps1 -WarningsAsErrors` passes on the `docs.yml` runner inside its 120-minute limit. → TO-6
- SC-6 URLs of every API page outside the EF Core sections are unchanged, member anchors included. → TO-7
- SC-7 An interface page lists the types that implement it. → TO-8

## P3 Constraints & anti-goals (M/L)

- No change to product code (A-1 excepts the build files of E-7 to E-9), `docs/build.ps1`, `docs.yml`, `filter.yml` (A-2 excepts E-10), or the docfx pin (the parent branch owns it).
- No PDF output and no moniker sections in articles; neither was asked for.
- The F# entry stays on its single netstandard2.0 assembly, and WCF on its only framework, net462.

## P4 Unknowns (M/L)

- U-1 Do the three EF Core page sets differ? — resolved-by probe: `linq2db.github.io` HEAD tree, 20 content pages in each of `.3`, `.10`, `.11`, identical once the `linq2db.EntityFrameworkCore.EF<n>--` prefix is removed.
- U-2 How are member anchors spelled? — resolved-by probe: published EF3 `LinqToDBForEFTools` page has `linq2db_EntityFrameworkCore_EF3__LinqToDB_EntityFrameworkCore_LinqToDBForEFTools_…`; `api/linq2db.identity`, an assembly outside `assemblyUids`, has plain `LinqToDB_Identity_…`. So the new anchor is the old one minus `linq2db_EntityFrameworkCore_EF<n>__`.
- U-3 Would git track stubs under `docs/source/redirects/api/`? — resolved-by probe: no, `git check-ignore` reports `docs/source/.gitignore:1:api`. Fixed by E-4.
- U-4 Memory and time of compiling every framework on the CI runner — resolved-by docfx session report (not measured here, earlier version of the docfx work, linq2db d6f8e9f06): 0 warnings, 5-8 GB peak, metadata 6-8 min. TO-6 settles it for the pinned build.
- U-5 How does a link pick an EF Core version? — resolved-by scout: docfx-json-reference.md at tag `linq2db-20261207-40f0a83`, `_enableApiAppliesToPicker`: the axis name in lower case with dashes, so `?ef-core=ef3`.
- U-6 Frameworks per project — resolved-by scout: `Build/TargetFrameworks.props:7-19`; libraries `net462;netstandard2.0;net10.0;net11.0`, HttpClient.Server `net10.0;net11.0`, WCF `net462`, EF3 `netstandard2.0;net462`, EF10 `net10.0`, EF11 `net11.0`.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — metadata entries copied from the docfx session's measured config

- **chosen:** `"targetFrameworks": "*"`, `"defaultFramework": "net11.0"`, `"variantIgnore": ["attributes", "inheritdoc"]` in the entries that set `properties.TargetFramework` today, which is removed from them; one EF Core entry with the `EF Core` axis (`ef3`, `ef10`, `ef11`, default `ef11`) and `"variantIgnore": ["documentation", "attributes"]`.
- **rejected:** an explicit framework list — it would need an edit on every TFM change.
- **why this:** the metadata entries were already measured on linq2db, with an earlier docfx build. The picker, the implementing-types option and the redirects were not part of that measurement; TO-3 to TO-8 cover them.
- **failure mode of the choice:** `defaultFramework` still names a TFM, so dropping net11.0 gives a `TargetFrameworkNotFound` warning, which fails CI visibly.

### D-2 — 60 static redirect stubs that pick the version (withdrawn by A-4)

- **chosen:** one stub per old page under `docs/source/redirects/api/linq2db.efcore.<n>/`, in the existing stub shape, to `../linq2db.efcore/<page>.html?ef-core=ef<n>`; the script also removes `linq2db_EntityFrameworkCore_EF<n>__` from the hash.
- **rejected:** a `404.html` that rewrites the URL — it answers with HTTP 404, so search engines drop the page instead of following it, and it departs from the convention in `docs/README.md`.
- **why this:** the site's documented redirect convention, and GitHub Pages has no server-side redirects.
- **failure mode of the choice:** the picked version stays picked for the reader's next pages, as docfx carries a link's choice on. That is what an EF Core 3 link meant, and the picker is visible to undo it.

### D-3 — the EF Core assembly stays out of `assemblyUids`

- **chosen:** plain UIDs, so files are `api/linq2db.efcore/LinqToDB.EntityFrameworkCore.<Type>.html`.
- **rejected:** adding `linq2db.EntityFrameworkCore` to `assemblyUids` — nothing else documented references it and its namespaces (`LinqToDB.EntityFrameworkCore`, `.Internal`) are declared by no other documented assembly, per the published page list.
- **why this:** same treatment as `LinqToDB.Identity`.
- **failure mode of the choice:** a type later added to a shared namespace such as `LinqToDB` in that assembly would collide with the rule the `assemblyUids` comment states.

## P6 Edit-points

- E-1 `docs/source/docfx.json` — `metadata` — the framework options of D-1, one EF Core entry instead of three, and the two comments above the first entry that describe `assemblyUidOverride` and "one target framework per project"; the `assemblyUids` comment, which names `LinqToDB.Identity` as the only deliberate absentee, gains the EF Core assembly (D-3).
- E-2 `docs/source/docfx.json` — `build` — `_enableApiAppliesToPicker`, `_disableApiAppliesToFrameworks`, `_enableApiImplementingTypes`; the redirects resource also takes `api/**/*.html`, with its comment.
- E-3 `docs/source/toc.yml` — one entry "Linq To DB for Entity Framework Core" → `api/linq2db.efcore/`.
- E-4 (withdrawn) `docs/source/.gitignore` — `api` → `/api`, so `redirects/api` is tracked.
- E-5 (withdrawn) `docs/source/redirects/api/` — 60 stubs per D-2, generated once by a throwaway script.
- E-6 `docs/README.md` — the EF Core override paragraph, the redirects paragraph (version and anchor rewrite), and "When can this go away" (it now also needs `targetFrameworks`, `axes` and the template options released).
- E-7 `Source/LinqToDB.Analyzers/LinqToDB.Analyzers.csproj` — A-1: the `TreatAsLocalProperty` attribute and its comment removed.
- E-8 `Source/LinqToDB.Analyzers.CodeFixes/LinqToDB.Analyzers.CodeFixes.csproj` — A-1: same as E-7.
- E-9 `Source/Analyzers.Common.props` — A-1: the comment on the `ArtifactsPivots` override; the override stays.
- E-10 `docs/source/filter.yml` — A-2: an exclude rule for `^System\.Runtime\.InteropServices\._` types.

## P7 Impact map (M/L)

- Users of a global `TargetFramework` on the analyzer projects — critic round 2 searched `-f`, `--framework`, `Properties="…TargetFramework`, `SetTargetFramework`: `Directory.Build.targets:21`, `build.yml:111`, `build-job.yml:225`, the `dotnet publish -f` lines of `tests.yml` and `build-job.yml`, `LinqToDB.LINQPad.Pack.csproj:78,85`. All set it on a root project; control that it does not reach a single-framework reference: `Source/CodeGenerators/CodeGenerators.csproj` is referenced from the same `LinqToDB.csproj` and never had the attribute. The attribute came with the docs build (#6265, `fdc08bfe6`) — covered by E-7, E-8, E-9
- `.claude/docs/dead-ends.md:151-155` and `knowledge-base/areas/{ANALYZERS,DOCS}` — searched the corpus for `TreatAsLocalProperty`: the dead end stays true for `properties.TargetFramework` but names the attribute as in use; the KB pages are refreshed by `/kb-refresh` — deferred: landed 2026-12-07 (4bba521); was corpus edit once this merges, on the user's go-ahead

- `docs/source/docfx.json:187,200,213` and `docs/source/toc.yml:33,35,37` — searched `git grep -iE "efcore\.(3|8|9|10|11)/|api/linq2db\.efcore" origin/master`: the only in-repo users of the old paths — covered by E-1, E-3
- `docs/source/.gitignore:1` — searched with `git check-ignore -v --no-index` on a stub path — covered by E-4
- `docs/README.md` (the `assemblyUidOverride` paragraph, redirects, "When can this go away") — read in full — covered by E-6
- xref links into the API from articles — searched `git grep -E "xref:|<xref"` in `docs`: `linq2db::…` UIDs only, unchanged by this plan — out-of-scope
- `docs/source/templates/custom/public/main.js` `fixDropdowns` — critic read docfx `appliesTo.ts:917` at the tag: the picker toggles are `<button>`, and the handler selects only `a[data-bs-toggle="dropdown"]`, so it does not touch them — out-of-scope
- Links to the published API from outside `docs` — critic searched `linq2db\.github\.io/api|api/linq2db\.` repo-wide: `Source/LinqToDB.LINQPad/UI/Settings/LinqToDBTab.xaml:21` (with a member anchor), `README.md:62`, `Source/LinqToDB/readme.md:78`, `Source/LinqToDB/Sql/Readme.md:7`; none is an EF Core path, TO-7 checks they still resolve — out-of-scope
- Open docs PRs #6595, #6599, #6603 — searched `git diff origin/master...<branch>` on `docfx.json`, `toc.yml`, `docs/README.md`: all three edit the redirects comment, the content globs, `_appFooter` and `toc.yml`, with no EF Core paths — deferred: textual conflicts, resolved by whichever merges second
- `.claude/skills/release-postpublish/SKILL.md:177` — searched the corpus for `linq2db\.efcore\.`: states the published URL pattern with `linq2db.efcore.10` — deferred: landed 2026-12-07 (4bba521); was corpus edit once this merges, on the user's go-ahead
- Types the A-2 rule matches — searched every "In other frameworks" block and `Implements` mark of the built site (run 47823679632): `_Attribute` (52 pages), `_Exception` (6), `_MemberInfo` with `_PropertyInfo` (2), all .NET Framework COM interfaces, on 60 pages in all; linq2db declares nothing in that namespace — covered by E-10

## P8 Test obligations (M/L)

Run on the `docs-site` artifact of the PR's `docs.yml` run.

- TO-1 `linq2db--LinqToDB.DataOptions.html` has `Applies to` with .NET 11 first (only `defaultFramework` puts it there; the project lists net462 first), then .NET 10, .NET Standard 2.0 and .NET Framework 4.6.2; the parent branch's artifact has no such line — providers: n/a — proof: red→green
- TO-2 `api/linq2db.efcore/` has the 20 content pages, `api/linq2db.efcore.{3,10,11}` hold only stubs, and `LinqToDBForEFTools` names the three EF Core versions and no framework — providers: n/a — proof: red→green
- TO-3 (withdrawn by A-4) Script over the 60 content paths of the `linq2db.github.io` HEAD tree: the stub exists, its target is the old name minus the prefix, its query is the version of its own directory, the target file exists, and every member id of the old page minus the prefix is an id of the new page (ids that are gone are listed) — providers: n/a — proof: control (mutations, each must fail the script: a deleted stub, a stub pointing at another page, `ef10` under `linq2db.efcore.11/`)
- TO-4 (withdrawn by A-4) Headless browser, per EF Core version: an old URL with a real member anchor ends, after `window.docfx.ready`, on the new page with that version picked and the anchored element not under `[hidden]` — providers: n/a — proof: red→green
- TO-5 Headless browser screenshots of a `linq2db` page and an EF Core page (both pickers), at desktop and phone width, light and dark: the pickers show, open on click and do not break the navbar — providers: n/a — proof: red→green
- TO-6 `docs.yml` "Build docs" passes with `-WarningsAsErrors`; record its duration beside the parent branch's — providers: n/a — proof: characterization
- TO-7 Every `api/**/*.html` path of the parent branch's artifact outside `linq2db.efcore.*` exists in this one with all its member ids; the LINQPad and readme links of P7 resolve, anchor included; added paths (types other frameworks have) are listed — providers: n/a — proof: characterization
- TO-8 The `IDataContext` page lists `DataConnection` and `DataContext` as implementing types; the parent branch's artifact does not. `targetFrameworks` alone already does this, so `_enableApiImplementingTypes` matters only for the F# and WCF pages; if no interface page there changes with it, drop the option — providers: n/a — proof: red→green
- TO-9 (A-1) The `docs.yml` run on a head with E-7 to E-9 passes with `-WarningsAsErrors` (a retargeted analyzer reference logs "Found project reference without a matching metadata reference", which fails it), and the `build` workflow's "Build and pack" and "Analyzer tests" jobs pass on that head — providers: n/a — proof: characterization
- TO-10 (A-2) In the `docs.yml` artifact of `58f835260` or later no API page links to `system.runtime.interopservices._*` or declares a `_[A-Z]…` interface, and the "In other frameworks" blocks of the other 24 pages are the same as in run 47823679632 — providers: n/a — proof: red→green (red: 60 such pages in run 47823679632)

## P9 Verification gates

- G-01: pass. Compared at `f76ad27ad` (run 47818997038) with the parent site (run 47815115046): TO-1 pass, `.NET 11, .NET 10, .NET Standard 2.0, .NET Framework 4.6.2`. TO-2 pass, 20 pages, the old folders hold 20 stubs each. TO-3 pass, 60 pages and 1,540 anchors with 0 defects, each of the 3 mutations reported. TO-4 pass, EF3, EF10 and EF11 land on the visible anchor with their version picked (EF11 on the EF-only site). TO-5 pass at 1400, 1000 (dark) and 400 px; two pickers narrow the search box at 1000 px. TO-6 pass, build job 13 min against 8 min. TO-7 pass, 0 pages and 0 anchors gone, 7 net462-only types added. TO-8 pass, also on the WCF `IWcfLinqService` page, so `_enableApiImplementingTypes` stays. TO-9 pass at `36efa3a88`: docs run 47823679632 and build run 47823679448, with "Build and pack" and "Analyzer tests", succeeded. TO-10: the rule measured on a two-framework probe project with the pinned docfx (`_Attribute` and `_Exception` blocks gone, an `ICloneable` difference kept, 0 warnings); the full-site check waits for the docs run of `58f835260`.
- G-06: pass — diff read in full; only P6 files.
- G-07: pass — nothing under `Tests/Tests.Playground`.
- G-09: blocked — the code-reviewer pass read the working tree that became `f76ad27ad` before the PR opened: no blocker or major; MIN001 and NIT001 (comment wording) fixed, MIN002 became A-1. A-1 (`36efa3a88`, two attributes and three comments) had no code-reviewer pass; plan-critic round 2 read that commit. The PR review of 2026-12-07 read the whole diff at `1c01327a3`, A-1 included: one suggestion, which became A-2. A-2 (`58f835260`, four lines) had no separate reader.

## P10 Adjudicated (M/L)

- `api/linq2db.efcore.<n>/toc.html` and `toc.json` get no stub: they are fragments the old pages loaded, not pages anyone links to.
- F# and WCF pages have no `Applies to` line and no picker: each entry documents a single framework (P3).
- If TO-6 is red on memory or time, the fallback is fewer frameworks per entry (drop net10.0 first), as an amendment; `build.ps1` and `docs.yml` stay as they are.
- The old `api/linq2db.efcore.{3,10,11}` URLs stop working and get no redirects: user decision 2026-12-07 (A-4).
- No `test-all` run on this PR: user decision 2026-12-07, nothing here to test.

## P11 Amendments (M/L)

- A-1 (2026-12-07, diff review MIN002; user approved "a") — #6611 removes `properties.TargetFramework`, so the two `TreatAsLocalProperty` attributes have no user and three comments describe a setting that is gone. The attributes go and the comments are fixed. `ArtifactsPivots` stays: packing may read that output path. The P3 "no product code" line now excepts these three build files.
  re-derives: P3, P6 (E-7, E-8, E-9), P7, P8 (TO-9)
- A-2 (2026-12-07, PR review SUG001; user approved "a") — with every framework documented, 60 of the 84 pages with an "In other frameworks" block had it only for a .NET Framework COM interface (`_Attribute` 52, `_Exception` 6, `_MemberInfo` and `_PropertyInfo` 2). `filter.yml` leaves these interfaces out.
  re-derives: P3, P6 (E-10), P7, P8 (TO-10)
  class: all 87 variants on the 84 pages were listed; four `Binary` members differ only in what the type links to, the rest are real differences. No other hit.
- A-3 (2026-12-07, sync) — merges `1c01327a3` (parent branch) and `ee29dc126` (master, after #6610 merged). Both were clean, the first brought #6596, #6597 and #6613 and the second nothing new in content; none touches a file P7 names, and the branch gates no test.
- A-4 (2026-12-07, user's PR review) — the 60 redirect pages are removed (`e9abac0f5`): not worth the noise. `.gitignore` and the redirects resource in `docfx.json` are back to master's, and `docs/README.md` says API pages get no stubs.
  re-derives: SC-3, D-2, E-2 (redirects part), E-4, E-5, E-6 (redirects paragraph), P7 (the `.gitignore` row), TO-2 (the old folders are gone, not stubs), TO-3, TO-4

## P12 Critic verdict (M/L)

**Round 1 (2026-12-07, fable): `weak`.** No disproof. It searched the published EF3 pages, the EF namespaces and project references, repo-wide links to the API, both `.gitignore` files, `docs/build.ps1`, and the docfx template source at the pinned tag. D-2 and D-3 held against that source.

Objections: TO-1, TO-3, TO-4, TO-5, TO-7 and TO-8 could pass on a wrong result; D-1 overstated what was measured; E-1 missed the `assemblyUids` comment and the removal of `properties.TargetFramework`; P7 missed the links from outside `docs` and misread `fixDropdowns`; SC-4 was too wide for F# and WCF; there was no rule for a red TO-6. All are folded in above.

not re-attacked: the rewritten TO-1, TO-3, TO-4, TO-5, TO-7 and TO-8.

Unverified until a build: new file names and anchors, the version pick end to end, cost and warnings on the pinned docfx, and site size growth (the published repo is 124 MB).

**Round 2 (2026-12-07, fable), A-1: `weak`.** The edits stand: they return both projects to their shape before #6265, and CodeGenerators has always built in that shape. Objections: the P7 search missed most ways to set the property (row rewritten), the knowledge-base hits were not listed (added), and nothing had been built without the attributes. TO-9 settles the last one in CI; no full local docs build, as the box is short on disk.

**Round 3 (2026-12-07, fable), A-2 at `58f835260`: `weak`.** The rule stands: it hides no linq2db API, and the probe shows no inherited member lost. Objections, both folded in: the list of interfaces missed `_PropertyInfo` (P7, TO-10 and A-2 corrected from a count over the whole site), and TO-10 only checked that the other 24 blocks exist (it now compares them; the 60 pages with a COM interface are exactly the 60 whose block shows nothing else, so there is no mixed page). Left to TO-10: the rule with `assemblyUids` set and under `--warningsAsErrors`, which the probe did not cover.

No critic round ran on A-4: it only removes files, by the user's decision.
