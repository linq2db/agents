# Gap ledger — issue/6459-fix-nested-condition (PR #6461)

No plan on the branch (external contribution). Attributions name the block that would have carried each finding.

## Round 1 — reviewed HEAD db4cda859

- **BLK001** (Blocker) — GAP-03 — needed a P7 row for the tests exercising VisitSqlConditionExpression's nested-condition fold and their [ActiveIssue] gates; ConditionalTests.cs:279/290/300 are gated on #6255, not the closing #6459, so the closing-issue gate grep misses them; #6255 (open, body names the gated tests) and KB SQL-AST/issues.md:26 carried it; secondary GAP-08 (no database-backed run) — G-01 — preventable: yes
- **SUG001** (Suggestion) — GAP-03 — needed a P7 row for the sibling rewrite arms in VisitSqlConditionExpression, which return VisitReplacement(NotifyReplaced(new, element)); #6255 noted the missing NotifyReplaced at the old swap site; secondary GAP-01 (no corpus text states the optimizer-visitor rewrite protocol) — — — preventable: partly
- **NIT001** (Nit) — GAP-07 — testing.md Test layout rule 1 and copilot-instructions.md:41 exist; no plan meant no conventions embed and no test-diff-sweep G-01 record — G-01 — preventable: yes

### Aggregate

2 of 3 findings are P7 impact-map misses with one shared root: no search for open issues on the same optimizer rule (#6255). NIT001 is a known convention that never reached the author.

### Recommended durable fixes

- GAP-03 x2 → work-plan/SKILL.md scout brief and review-pr/SKILL.md step 2c: besides `ActiveIssue(<closing issue>`, search open issues and the area KB issues.md for the edited method/rule, and grep `[ActiveIssue(` on the tests exercising the edited path whatever issue they carry.
- GAP-01 x1 → code-design.md rule or an Internal/SqlProvider rubric module: a rewrite in SqlExpressionOptimizerVisitor returns VisitReplacement(NotifyReplaced(new, old)), never a bare new node.
- GAP-07 x1 → .github/copilot-instructions.md: one line on running test-diff-sweep.ps1 before push, plus the "enumerate existing tests on the path and their gates" rule.

### Continuity

First round; recurs the class of plans/issue-5955-clickhouse-datetime64-coercion/gaps.md BLK001 (stale ActiveIssue gate), whose fix keyed the grep on the issue number rather than the code path.
