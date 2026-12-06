---
area: DOCS
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# DOCS -- GitHub themes

## Open themes
- **Site publishing mechanism (track)** -- the docfx site lives in the repository (#6265 merged 2026-11-10, moved out of linq2db/docs), and the site reorganization with landing page and SQL demo landed in #6482 (merged 2026-12-03). Publishing still pushes the built output to linq2db/linq2db.github.io with an SSH deploy key. #6267 (open) evaluates GitHub Pages' Actions publishing as the replacement. One open item, so this is a track rather than a cluster. Sample: #6267.
- **Readers cannot find the answer in the docs** -- eight open requests ask for a topic the published articles or README do not make findable: query logging setup (#4645), a comparison with Entity Framework (#4288, discussion), guidance for writing a new data provider (#4555, discussion), disabling back references in JSON scaffolding (#4432, discussion), a separate folder for the generated context (#5374, discussion), the README change-tracking reference (#5722, discussion), a provider-specific issues FAQ (#6475, new in this refresh) and a wiki article on mappings configuration and mappings from other ORM or custom sources (#6476, new in this refresh). Sample: #4645, #4555, #6475, #6476.
- **XML doc text that disagrees with runtime behaviour** -- the BulkCopy timeout XML doc promises an infinite timeout, but with default settings the driver default applies (#6001, open, tagged area: bulk-copy). The API reference is generated from these comments, so the wrong promise reaches the site. Sample: #6001.
- **In-repo articles carry a wrong code sample** -- the broken links and garbled paragraph in the merge, CLI and metrics articles were fixed by #6300 (closed 2026-11-11, see Resolved themes). The remaining wrong API call is in the window-function article, which uses Sql.Ext where Sql.Window is the API: open PR #6488 (sdanyliv, opened 2026-11-26, updated 2026-11-29) fixes it. One open item, so this is a track. Sample: #6488.

## Resolved themes
- **Broken links and stale README pointers** -- a 404 link in the README (#2616, 2020), the general docs link pointing at the Linq2DbTools repository (#4141, closed 2025-12-15), "Document Link Broken" (#5494, closed 2026-10-26) and broken links plus a garbled paragraph in the in-repo merge, CLI and metrics articles (#6300, closed 2026-11-11, fixed by PR #6309, merged 2026-11-11, which also corrected the API call in those articles). Sample: #2616, #4141, #5494, #6300.
- **Doc text that contradicted the code** -- wrong T4 README information (#1500), the CLI include-tables example (#4388), copy-pasted IsNotNull and IsNullable summaries (#4941) and the DontEscapeLowercaseIdentifiers doc comments (#2830). Sample: #4388, #4941.
- **Documentation requests closed with new text** -- fluent mapping (#4484), EF Core provider-specific options (#5830, closed 2026-08-29) and the BeginTransaction behaviour for DataContext (PR #5061, fixes #5059). Sample: #4484, #5830, #5061.
- **Usage questions routed to the documentation label (2013-2019)** -- 59 closed issues carry the area: documentation label, most of them usage questions answered in the thread (for example #384, #650 and #1379, how to do group by). Sample: #1379, #650, #1674.
- **Docfx build warnings** -- docfx warnings fixed by PR #3998 (2023) and PR #4787 (2025), then the Source-side warnings behind the in-repo docs build fixed by PR #6264 (2026). Sample: #3998, #4787, #6264.
- **README upkeep** -- badge reorganisation (PR #2184), code formatting (PR #3294), the NuGet readme (PR #3457, fixes #3335), TIP block separation (PR #5046), the JetBrains section (PR #5448) and the F# sample (PR #4804). Sample: #5046, #5448, #3457.
- **CONTRIBUTING.md rules and links** -- typo and link fixes (PRs #1031, #2748, #3077) and the test-layout rules (PR #6274, merged 2026-11-08). Sample: #3077, #6274.
- **Site moved into the repository (2026)** -- the docs moved out of linq2db/docs by PR #6265 (merged 2026-11-10). The site reorganization, landing page and SQL demo followed in PR #6482 (merged 2026-12-03, port of linq2db/docs#59). The decision is recorded in [decisions.md](decisions.md). Sample: #6265, #6264, #6482.

## Active discussions
- [[Docs] Comparison with Entity Framework](https://github.com/linq2db/linq2db/discussions/4288) -- [General] asks for a comparison with Entity Framework in the docs.
- [linq2db CLI, Json scaffolding ignore table back references on indexes?](https://github.com/linq2db/linq2db/discussions/4432) -- [Q&A] no documentation found for disabling back references on indexes in JSON scaffolding.
- [Documentation for creating new data provider or extending existing](https://github.com/linq2db/linq2db/discussions/4555) -- [Q&A] asks for guidance on writing a new provider or extending an existing one.
- [Is there an option to generate Context in a separate folder from generated entities?](https://github.com/linq2db/linq2db/discussions/5374) -- [Q&A] asks for a scaffold option that the scaffold docs do not show.
- [About Change-Tracking](https://github.com/linq2db/linq2db/discussions/5722) -- [General] asks where the change-tracking plug-in mentioned in the README is.

## Stats
- Open issues: 5 cited in the themes above (#4645, #6001, #6267, #6475, #6476); 6 cited in the file including #4707 (open, Not themed). Index-derived: each cited state is read from the issues index.
- Closed issues: 16 cited (#384, #650, #1379, #1500, #1674, #2616, #2830, #3335, #4141, #4388, #4484, #4941, #5059, #5494, #5830, #6300); #6300 closed 2026-11-11. Index-derived.
- Open PRs: 1 cited (#6488, DOCS tag). Index-derived: the PR index holds 1 open PR with area DOCS (#6488).
- Total PRs: 23 cited (index-derived): 20 merged, 2 closed unmerged (#5376 closed 2026-11-20, #5693 closed 2026-07-31), 1 open (#6488).
- Discussions: 5 open cited in Active discussions (#4288, #4432, #4555, #5374, #5722); also #4703 (open) and #4491, #4774 (closed) cited in Not themed. Index-derived.
- Index-wide counts (index-derived, not limited to the cited set): issues index has 66 entries carrying the area: documentation label (6 open, 60 closed; 62 at the prior full scan); the DOCS area tag covers 5 issues (3 open) and 6 PRs (1 open). Area tags are lossy, so these are context, not the theme count.
- Last fetched: 2026-12-06

<details><summary>Coverage</summary>

- Index entries scanned: 6247 (3247 issues + 2700 PRs + 293 discussions) at the prior full scan. This refresh is delta-only: 6 items read from the index (#6300, #6309, #6475, #6476, #6482, #6488). Prior run: 6240 (3245 + 2699 + 296) ; the discussion count is now taken from the category field, so it differs from the earlier total.
- Content keyword matches: 194 in the prior full scan, plus #6300 in an earlier delta (195), plus #6309, #6475, #6476, #6482 and #6488 in this delta (200). No full keyword re-scan was run.
- Themes extracted: 4 open, 8 resolved.
- Items classified by content, not by the area tag: DOCS-tagged #5494, #6264, #6265, #6267, #6274, #6300, #6309, #6475, #6476, #6482 and #6488, plus GLOBAL-, EFCORE- and DATA-tagged documentation items.
- Not themed: #5376 (closed unmerged 2026-11-20, PR with the documentation label, AGENTS-INFRA, ships an agent skill in the NuGet package) ; #5736 and #5693 (agent-corpus docs, not site content) ; #5786 (LINQPad driver docs) ; #4707 and #4703 (PostgreSQL ltree mapping, not docs) ; #4491 and #4774 (closed discussions that cite the docs only as context) ; #5516 (BUILD gating PR).
</details>
