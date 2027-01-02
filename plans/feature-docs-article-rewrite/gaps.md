# Review gaps: feature-docs-article-rewrite

## Round 1 (PR #6821, reviewed tree `f9ac87a23` = head `7d03dc91c` + parent `ef5f9b82f`, 2027-01-02)

The ids are the numbers of the findings. Attributed against the plan as committed in `8654792` (Tier M, one critic round, verdict `weak`, G-01 and G-09 `pass`). "Old page" means the page at `b196640f1`, the last commit before the rewrite.

### Attribution

- **1** (`app.config` is read by the .NET Framework 4.7+ asset only) — GAP-03 — the P7 row of open pull requests has no #6755, which was open since 2026-12-24 and made the sentence false for 4.6.2. The missing `linq2db.Compat` for .NET is GAP-05 — G-09 — preventable: partly
- **2** (LibRed.Ado needs .NET 10 and is a beta) — GAP-05 — TO-6 covers support tables only, and A-3 widened it to a read that leaves no record per statement — G-01 — preventable: yes
- **3** (constants and bulk copy rows are text) — GAP-05 — same hole in TO-6 / A-3 — G-01 — preventable: yes
- **4** (ClickHouse needs `enable_materialized_cte`) — GAP-05 — our source shows only that the keyword is written; what the server does needs a run or the vendor's page — G-01 — preventable: partly
- **5** (`Update` / `Delete` with a CTE) — GAP-03 — no P7 row says where the old page's "Known limitations" goes — G-09 — preventable: yes
- **6** (`BulkCopyAsync` is synchronous on some providers) — GAP-03 — a sentence of the old page, lost the same way — G-09 — preventable: yes
- **7** (`update-set` changes no row) — GAP-05 — the live job can't go red for a sample that changes nothing: it compared two unchanged shops — G-01 — preventable: yes
- **8, 9, 10** (wrong reasons for a missing F# version) — GAP-02 — U-2 was closed by the generator, which checks that a reason exists, not that it is true. The first fix of 10 had the same fault: probed on DuckDB only, Oracle refused it — G-01 — preventable: 8 and 10 yes, 9 partly (#6846 was filed after the plan)
- **11** (`TRUNCATE` on SAP HANA) — GAP-05 — TO-6 / A-3; the code decides per provider, not the database — G-01 — preventable: yes
- **12** (`let` advice) — GAP-05 — a claim about the SQL we send, with no sample or probe — G-01 — preventable: yes
- **13** (`IExceptionInterceptor` in a remote context) — GAP-05 — the new sentence names two interceptors, and nobody checked all of them — G-01 — preventable: yes
- **14, 15** (packages of SAP HANA and SQL Server Compact) — GAP-05 — the table is checked for its databases, not for its package names — G-01 — preventable: partly
- **16** (lifetime of `AddLinqToDBContext`) — GAP-03 — a sentence of the old page — G-09 — preventable: yes
- **17** (`IndexHint` on MySQL) — GAP-03 — a table row of the old page — G-09 — preventable: yes
- **18** (SQLite `RIGHT JOIN` since 3.39) — GAP-05 — TO-6 / A-3; true for one of the two joins named — G-01 — preventable: partly
- **19** (F# snippet file that the project doesn't compile) — GAP-05 — D-4 promises compiled snippets, TO-3's mutants never tried an uncompiled file — G-01 — preventable: yes
- **20** (empty sample) — GAP-05 — A-5 added the check for snippets and not for samples — G-01 — preventable: yes
- **21** (`materialized` without DuckDB) — GAP-05 — no `TO-n` compares a sample's databases with the provider flag — G-01 — preventable: yes
- **22** (docs/README: what the live run doesn't compare) — GAP-05 — no `TO-n` covers contributor text — G-01 — preventable: yes
- **23** (a third kind of sample) — GAP-10 — came with the parent's `ef5f9b82f`, after this plan and its checks — G-09 — preventable: no

### Aggregate

GAP-05 × 14, GAP-03 × 5, GAP-02 × 3, GAP-10 × 1. Preventable: 16 yes, 6 partly, 1 no. Three causes explain 20 of the 23:

- **Statements without a recorded check** (2, 3, 4, 8-15, 18, 22). Three reviewers found 63 errors before the pull request and still left nine on the pages. They returned errors, not a list of statements with evidence, so nobody could see what was never checked.
- **Facts lost in the rewrite** (5, 6, 16, 17). D-2 asked "what is still true moves there" for the merge pages only, and all four losses are on other pages. The search of every old page made for A-7 found one more on the merge pages too: binary columns in a merge from a list.
- **Checks not checked themselves** (7, 19, 20). The same cluster as both rounds of #6809.

### Recommended durable fixes

- GAP-05 × 10, GAP-02 × 3 → `docs/work-plan.md`, the rule on a table per statement — a reviewer's list of errors is not that table: the reader returns one row per statement, and P9 records how many statements and how many with evidence. Add what counts as evidence when our source can't settle it: a server run or the vendor's page for what a database does, generated SQL for a claim about SQL, the package's page for a client, a compiled and executed attempt for "doesn't work in F#". Texts that a tool prints on a page are statements too.
- GAP-03 × 4 → `skills/work-plan/SKILL.md`, the question on a deleted page — extend it to a page rewritten in place: list each fact, limit and table row of the old page, and mark it as kept (where), false (evidence) or dropped (reason).
- No third fix: the rules for 1, 7, 19 and 20 exist and are newer than this plan.
