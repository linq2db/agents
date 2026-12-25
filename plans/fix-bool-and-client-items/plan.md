# Work plan: fix-bool-and-client-items — Merge the client conditions of a bool `&` chain as AND

**Tier:** S  ·  **Status:** approved (2026-12-19, user)  ·  **Branch:** fix/bool-and-client-items
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Split from [#6185](https://github.com/linq2db/linq2db/pull/6185) (its plan's A-5 / E-10 / TO-22) on 2026-12-19, user's choice. Base `origin/master` 2b8fa60ae.

## P1 Problem

`ids = {1, 0}`; `Where(p => ids[0] > 0 & ids[1] > 0 & p.ID == 2)` returns `[2]` instead of no rows. A bool `And` reaches `HandleBinaryLogical` through `goto case AndAlso`. Its two or more client-evaluable items are merged with `OrElse`, because the test is `NodeType == AndAlso`, while the SQL condition is built as AND. Measured on SQLite.Classic and SQLite.MS on 2026-10-30; re-measured for this branch in G-01.

## P2 Success criteria

- SC-1 A bool `&` chain with two or more client conditions filters as AND: `{1, 0}` returns no rows, `{1, 1}` returns `[2]`. → `WhereTests.LogicalAndOverClientValues`

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuildVisitor.cs:HandleBinaryLogical` — merge the client items with `OrElse` for `Or` / `OrElse` and with `AndAlso` otherwise, the same test the SQL condition below it uses
- E-2 `Tests/Linq/Linq/WhereTests.cs` — `LogicalAndOverClientValues`, `[DataSources]`

## P9 Verification gates

- G-01: pass — `test-all` green on 48c1af7d1 (Azure 27465, GitHub run 50533145827). Local 2026-12-19 over 2b8fa60ae, SQLite.MS direct + `.LinqService`: `WhereTests.LogicalAndOverClientValues` without E-1 2/2 red at its first assertion (`[2]` instead of no rows), with E-1 2/2 green. `test-diff-sweep.ps1 -Base origin/master -IncludeWorkingTree`: 0 in every category
- G-02: pass — baselines PR 2434: 71 new files, all for the new test, none modified or deleted. Every file has `1 = 0` for the first query and `PersonID = 2` for the second
- G-05: pass — `build` green on 48c1af7d1 (Azure 27464, GitHub run 50532958004), portable TFMs included. Local 2026-12-19: `Tests/Linq` Release net10.0 with analyzers, 0 warnings, 0 errors
- G-06: pass — one changed line in `ExpressionBuildVisitor.cs`, one added test
- G-07: pass — no playground files
