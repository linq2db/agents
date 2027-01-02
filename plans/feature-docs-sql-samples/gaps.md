# Review gaps: feature-docs-sql-samples

## Round 1 (PR #6809, reviewed head `9256495e5`, 2027-01-01)

### Attribution

- **MAJ001** (floating image tags in front of the deploy) — GAP-02 — D-2's failure mode assumes that a failure on a tag is cured by a re-run; no `P4` row asks which inputs of the job can move after the tag exists. Left as it is by the maintainer, P10 — preventable: yes
- **MIN001** (the shown SQL is never compared with the sent SQL) — GAP-05 — TO-7's "changed shown text" cannot see the layout, which runs after the compared text; E-4 names the layout with no `D-n` and no `TO-n` — G-01 — preventable: yes
- **MIN002** (aliases lost after `CASE WHEN`, `WITHIN GROUP`) — GAP-05 — TO-9 has no arm with a clause word inside a select list — G-01 — preventable: yes
- **MIN003** (null or option row) — GAP-05 — D-7 promises it; TO-7 has rows with members only — G-01 — preventable: yes
- **MIN004** (a failure without the sample's name stops the database) — GAP-01 — no criterion says that a live failure names its sample — G-09 — preventable: partly
- **MIN005** (path filter misses sourced scripts) — GAP-03 — the P7 row lists the new files, not what they use, and TO-8 took its expected answers from that row — G-01 — preventable: yes
- **MIN006** (article sentence untrue for four databases) — GAP-05 — no `TO-n` reads the article's sentences against the panes — G-01 — preventable: yes
- **MIN007** (landing demo steps lost) — GAP-03 — P7 searched who points at `sql-demo`, not what its readme documents — G-09 — preventable: yes
- **SUG001** (no C#/F# comparison on a known-issue database) — GAP-05 — D-8 came after critic round 1 and was not crossed with D-4 — G-01 — preventable: yes
- **SUG002** (no rows compare as equal; the README example has none) — GAP-05, then GAP-07 — "equal rows" never says that there must be any — G-01 — preventable: yes
- **SUG003** (swapped CTE columns compare as equal) — GAP-02, then GAP-05 — U-10 closed "by design" with a claim nobody probed — G-01 — preventable: yes
- **SUG004** (`range-offset` opens with a note) — GAP-01 — no criterion says that a sample opens with SQL; A-1 added the marker without re-deriving SC-10 — G-09 — preventable: yes
- **SUG005** (connection strings in a file git does not ignore) — GAP-01 — no block says where a contributor's file goes — G-09 — preventable: yes
- **SUG006** (steps for a new article missing) — GAP-05 — no `TO-n` follows the README's steps — G-01 — preventable: yes
- **SUG007** (`SqlDiffers` reason is not shown) — GAP-10 — wording — G-09 — preventable: partly
- **SUG008** (F# package not mentioned) — GAP-01 — no criterion says what an F# reader has to know; in #6821 — preventable: yes
- **NIT001**, **NIT002**, **NIT003** (three sentences) — GAP-10 — wording — G-09 — preventable: partly, partly, no
- **NIT004** (unused style rules) — GAP-03 — no P7 row for classes that lose their last user — G-09 — preventable: yes
- **OOS001** (inlined values) — GAP-01 — D-3's failure mode does not say what a default connection sends; one sentence in #6821 — preventable: partly

### Aggregate

GAP-05 dominates (7 of 21), then GAP-01 ×5, GAP-10 ×4, GAP-03 ×3, GAP-02 ×2. Two clusters: checks that were not checked themselves (MIN001-003, SUG001-003), and hand-written text that nobody compared with the code (MIN006, SUG005-007, NIT001-003 and the README half of SUG002).

### Recommended durable fixes (status: applied 2027-01-01, rules only)

The validate warning of fix 1 was left out: it would fire on 26 of the 31 plans that edit documentation. It was added later the same day at the maintainer's request, with a start date that keeps older plans silent (see `plans/feature-docs-cli-reference/gaps.md`, fix 1). Fix 2 has no validate check either.

1. Documentation edit-points (MIN006, SUG002, SUG005-007, NIT001-003) → `docs/work-plan.md` and `work-plan.ps1` validate: name contributor readmes and site articles in the rule on checking statements, add "follow the documented steps once, the example included; a file they create is ignored by git", and warn when `P6` edits such a file and no `TO-n` covers its statements.
2. Tools that check other things (MIN001-003, SUG001-003) → `docs/work-plan.md` and `work-plan.ps1` validate: ask for the branch census of any repository tool that parses, compares or validates, not only under `Source/CodeGenerators/`; every comparison gets an arm with empty input. "Resolved by design" is not a resolution for a claim about what a check accepts.
3. Impact map (MIN005, MIN007, NIT004) → `skills/work-plan/SKILL.md` step 5: for a path filter, list everything the job runs, sourced scripts included; for a deleted page, tool or markup, say where each section of its readme and each rule that loses its last user goes.

## Round 2 (Copilot's second review, head `ebd69eeb0`, 2027-01-01)

- **The cut `VALUES` list is not checked** — GAP-02 — round 6 of the critic saw it, and P10 accepted it without asking what else the cut can hit — G-01 — preventable: yes
- **A `--` comment is not one token** — GAP-05 — A-4 gave the layout check cases for strings only; no list of the lexical forms of SQL — G-01 — preventable: yes
- **Temp Table compares the unchanged shop** — GAP-05 — D-7 knew samples that return a query and samples that change data, and Temp Table does neither; SC-6 was marked as met by counts of samples — G-01 — preventable: yes

Aggregate: GAP-05 ×2, GAP-02 ×1, the same cluster as in round 1: checks that were not checked themselves. Fix 2 above covers it (a branch census of every tool that compares); A-4 was written before that rule. No new rule.
