# Gap ledger — PR #6810 (feature-docs-cli-reference)

## Round 1 — reviewed HEAD a4fc066fd482336a49d8be66568406fae0b5c657

Attributed against the plan as committed in `dfbeb588`, before A-1 and A-2. At the review `P9` held only "G-01: — (pending)" and `P11` was empty. All 31 findings were confirmed.

"Guide check" below means one missing obligation: a `TO-n` that checks each statement of the hand-written pages against the code. `docs/work-plan.md:202` has asked for it since 2026-12-14 (`e08e3bd`), eleven days before this plan.

### Attribution

- **MIN001** (regenerate command names no framework) — GAP-02 — The P7 row `cli-tests` says that the tests run on two frameworks, but D-1 and U-3 never ask what the write mode does when two processes run it; no `TO-n` follows the command in docs/README.md either — G-01 — preventable: yes
- **MIN002** (`--new-line` T4 default) — GAP-02 — U-1 asks only if the metadata holds all that the help prints, not if it is true; U-2 quotes the literal "value of Environment.NewLine" and doesn't compare it with ScaffoldOptions.cs:123; TO-1, TO-2 and TO-8 compare the page with the metadata, so a wrong default stays green — G-01 — preventable: yes
- **MIN003** (`--context-name` default) — GAP-02 — Same hole in U-1; the PR's own guide (cli/scaffold.md:39) says "made from the database name by default" while the generated page says MyDataContext, and no `TO-n` compares the two — G-01 — preventable: yes
- **MIN004** (agent skill calls T4 "the older way") — GAP-03 — P7 has no search of open pull requests; the text was in open #6430 since 2026-12-01, so it existed at plan time, and reached the branch with the merge a4fc066fd, which got no `A-n`; secondary GAP-05, because TO-4's pattern (`obsolet`, `deprecat`) doesn't match "older way" and stays green after the merge — G-01 — preventable: partly
- **MIN005** (customization.md: text blocks "have no effect") — GAP-05 — No guide check; TO-6 compiles the C# samples and doesn't read the sentences around them — G-01 — preventable: yes
- **MIN006** (`AddReturnParameter` is in no package) — GAP-05 — TO-5 compares options and defaults, not the methods that t4.md documents, and E-8 names only "defaults, missing options, wording"; the line is old text, t4.md:401 on master — G-01 — preventable: yes
- **MIN007** (T4 output "one file") — GAP-05 — No guide check; t4.md:645, edited in the same PR, says the opposite — G-01 — preventable: yes
- **MIN008** (Informix client in the query commands) — GAP-05 — No guide check; the rule asks on which entry points a statement holds, and this one holds for scaffold only — G-01 — preventable: yes
- **MIN009** (`maxRows` reads as a restriction) — GAP-05 — No guide check; McpQueryTool.cs:163-165 shows that the agent can override it — G-01 — preventable: yes
- **MIN010** (Windows folder and conditions of the local store) — GAP-05 — No guide check; the folder, and that a copy of both files opens the store, were in the tool's readme.md:134, which E-13 edits; the P7 row for CREDENTIALS-CLI.md searched it only for links — G-01 — preventable: yes
- **MIN011** (`@keyring`, `@gpg`, `@vault` not on Windows) — GAP-05 — No guide check; the table in the tool's readme.md:129-132 already lists these stores for Linux and macOS only — G-01 — preventable: yes
- **MIN012** (procedure warning is wrong for `--template t4`) — GAP-05 — No guide check; the statement was never tried for the T4 mode, which the same page recommends at :179 — G-01 — preventable: yes
- **MIN013** (old DB2 assembly name in the help) — GAP-02 — U-1 again; E-3 plans only "the missing naming property, typos the reference makes visible", so no step compares a help text with the code; cli/index.md:76 in the same PR has the right name — G-01 — preventable: yes
- **MIN014** (password in the agent's file) — GAP-05 — No guide check; this is a sample against the promise in mcp.md:9, so the check finds it only if samples count as statements — G-01 — preventable: partly
- **MIN015** (rewritten T4 readme is in no package) — GAP-03 — E-10 and P7 name NuGet/README.T4.model.md, and no row asks who packs it; one search for `readme.t4` in NuGet/*/*.csproj shows that all 14 packages take ../readme.t4.md — G-09 — preventable: yes
- **SUG001** (first update run is red for a new command) — GAP-05 — TO-2 tries changed texts and a stray page, but no missing page in the write mode — G-01 — preventable: yes
- **SUG002** (default folders and system limits of clients) — GAP-05 — No guide check; most of this is missing text, which a check of existing statements finds only in part — G-01 — preventable: partly
- **SUG003** (no `--overwrite` means an error) — GAP-05 — No guide check; "It doesn't replace existing files" leaves out the error at ScaffoldCommand.Execute.cs:192-196 — G-01 — preventable: yes
- **SUG004** (only `config-init` uses the default file) — GAP-05 — No guide check; the sentence is true, the missing part is what the other commands do — G-01 — preventable: partly
- **SUG005** (provider names differ between commands) — GAP-05 — No guide check; missing text, no false sentence — G-01 — preventable: partly
- **SUG006** (`{0}` and `{1}` are inserted raw) — GAP-05 — No guide check; the finding says that the tool's SKILL.md:66 already warns about it, and no step compared the guides with the tool's own texts — G-01 — preventable: partly
- **SUG007** (the `mcp` section is read once) — GAP-05 — No guide check; mcp.md:52 says that the file is read again for every call — G-01 — preventable: yes
- **SUG008** (command for a local tool) — GAP-05 — No `TO-n` follows the MCP setup with the local tool that cli/index.md itself recommends for teams — G-01 — preventable: partly
- **SUG009** (`skill >` needs a folder and writes UTF-16) — GAP-05 — No `TO-n` runs the documented command; one run shows the missing folder, the encoding shows only in Windows PowerShell 5.1 — G-01 — preventable: partly
- **SUG010** (examples that change and add a table are gone) — GAP-03 — D-3 and P10 cover the model classes and the anchors of the old cli.md; no P7 row says where its examples go — G-09 — preventable: yes
- **SUG011** (additional T4 templates missing from the list) — GAP-01 — SC-5 asks for every option, not for every template; TO-5 already reads the folder that holds them — G-01 — preventable: yes
- **SUG012** (list options: separator not stated) — GAP-01 — SC-1 asks for a type but never says that it must show how to write a list; TO-1 accepts any non-empty type line — G-01 — preventable: partly
- **SUG013** (`--max-rows` has no default) — GAP-02 — U-1 again; SC-1 promises a default for every option, and no `TO-n` lists the options that have none — G-01 — preventable: yes
- **NIT001** (chained calls on one line) — GAP-08 — The sweep that G-01 asks for was not recorded; I ran test-diff-sweep.ps1 on a4fc066fd and it reports :100 and :329 under `nestedChains`; 9de5a4fc9 fixed the 8 `chains` hits of the first commit and left the 4 nested ones — G-01 — preventable: yes
- **NIT002** (id `naming-options` twice) — GAP-05 — TO-7 relies on docfx warnings, and the finding shows that a build passes with the id twice; no `TO-n` looks for repeated ids — G-01 — preventable: partly
- **NIT003** (`Find` is not a method of the context) — GAP-05 — No guide check; the sample under the sentence calls `db.Products.FindAsync` — G-01 — preventable: yes

### Aggregate

GAP-05 ×20, GAP-02 ×5, GAP-03 ×3, GAP-01 ×2, GAP-08 ×1. No GAP-10: every fact was in the code, in the PR's own pages or in an open PR at plan time. Preventable: 21 yes, 10 partly.

One cause explains 17 of the 31: the six hand-written guides had no obligation that checks their sentences. The plan put its checks on the generated half (TO-1, TO-2, TO-8) and, for the guides, on the C# samples (TO-6). That single obligation would have prevented the most findings. The next group is the generated half itself: the checks prove that a page equals its metadata, and four findings are metadata that is wrong or incomplete.

**Facts I could not establish:**

- `P9` was empty, so I can't tell which obligations ran. The PR body reports the mutations of TO-2, and runs of the samples for data models, customization and queries. It names no check of the guides' text.
- No adversarial read of the diff (G-09) is recorded, and I can't show whether one ran. I didn't use GAP-08 for the guides, because `P8` lacked the obligation in the first place.
- MIN001 was derived from code and not reproduced. Following the command once might have been green.

### Recommended durable fixes (status: applied 2027-01-01)

1. GAP-05 × 17 → `scripts/work-plan.ps1`, `-Action validate`: when `P6` edits a page under `docs/source/` or a packed readme and no `TO-n` checks its statements against the code, warn, and fail under `-Done`. Name hand-written site guides in `docs/work-plan.md:202`, and say that the check runs on the finished pages, samples and documented commands included. This is the same change as proposed fix 1 in `plans/feature-docs-sql-samples/gaps.md`, so apply it once. I found no such check in the script today.
2. GAP-02 × 4 → `docs/work-plan.md`, beside line 202: "A generated page that equals its source proves the copy, not the truth." The plan lists every hand-written value in the source (defaults, file names, missing defaults) and compares each with the code that uses it. The same paragraph can say that a default that is missing is a hit too.

### Corpus trace

- Guide findings (MIN005, MIN007 to MIN012, MIN014, SUG002 to SUG009, NIT003) · rule: `docs/work-plan.md:202`, and the prose-claim vector at `agents/plan-critic.md:212` · why it did not fire: the rule names the skill, packed readmes and analyzer pages, not site guides; neither the work-plan skill nor the validator mentions it; critic rounds 1 and 2 did not raise it · correction: fix 1 · recurs: `plans/feature-docs-sql-samples/gaps.md` MIN006 and SUG005 to SUG007; that ledger was committed on 2027-01-01, after this plan, so its fix could not have helped here
- Metadata findings (MIN002, MIN003, MIN013, SUG013) · rule: `docs/work-plan.md:202` in spirit ("against the code, not only against its source"), nothing about generated text · why it did not fire: the plan treated the metadata as the code · correction: fix 2 · recurs: the shape of `plans/feature-6477-release-notes-in-docs/gaps.md`, where checks compared source with source
- MIN001, SUG001 · rule: none for a test that also writes files · why it did not fire: no rule · correction: none proposed, one case · recurs: the docs/README.md half is close to SUG006 of `plans/feature-docs-sql-samples/gaps.md`
- MIN004 · rule: `docs/definition-of-done.md`, "The docs site still matches the code" (search open PRs, search again after a merge of master) · why it did not fire: added on 2026-12-31 (`882b940`), after the plan and a few hours before the merge; it also speaks of `docs/source/`, not of the skill · correction: none needed beyond the rule · recurs: —
- MIN015 · rule: `docs/work-plan.md:166` (a row lists every path, packed readmes included) · why it did not fire: it asks for paths, not for which file a package really packs · correction: none proposed, one case · recurs: —
- SUG010 · rule: none in force · why it did not fire: no rule says where the content of a removed page goes · correction: proposed fix 3 in `plans/feature-docs-sql-samples/gaps.md` covers it · recurs: that ledger's MIN007
- NIT001 · rule: `docs/testing.md`, Test layout, and the sweep item in `docs/definition-of-done.md` · why it did not fire: no sweep count was recorded in `P9`, and the follow-up commit fixed only `chains` · correction: none, the rule is complete · recurs: not checked
- NIT002 · rule: `agents/plan-critic.md:206` names a repeated heading id, but only for imported text · why it did not fire: this text is generated · correction: none proposed, one case · recurs: —
- MIN006, SUG011, SUG012 · rule: none specific · why it did not fire: the criteria named options, and these are a method, a list of files and a syntax · correction: fix 1 covers MIN006 · recurs: —
