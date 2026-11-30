# Gap ledger — issue-6035-fix-correlated-distinct-count

## Round 1 — reviewed HEAD c1da0e0b8 (probed on merge-with-master 84c43db03), 2026-11-30

- **BLK001** (AllAccess refusal gates red on LibRed) — GAP-10 — d5f5c9378 (#5956, 2026-11-15) added Access.LibRed.* to TestProvName.AllAccess and introduced AllNativeAccess after every measurement (A-2, A-4 G-01 Access.Ace.OleDb, approval 2026-11-06); secondary GAP-08 under definition-of-done.md:32 (merged-tree re-run), which had no readiness declaration to fire on — — — preventable: no
- **NIT001** (DistinctCountOfClientOnlyValueRefuses uses ShouldThrow) — GAP-10 — testing.md:5-11 NUnit Throws form landed in 62b6f2a (#6330, 2026-11-15); sites came in 18af18415 (2026-11-04) when the corpus endorsed Action.ShouldThrow — — — preventable: no
- **NIT002** (DistinctCountOfClientValueOverOtherColumnRefuses uses ShouldThrow) — GAP-10 — same rule arrival; sites came in 979a9f2ae (2026-11-06, A-4 TO-14) — — — preventable: no
- **NIT003** (DistinctCountOfMemberAndEagerLoad nested expected-side chain) — GAP-06 — A-4 conventions line embeds Test layout one-call-per-line, whose own "not this" example is this shape; secondary GAP-08: A-4 G-01 records no test-diff-sweep.ps1 run (definition-of-done.md:11) — G-01 — preventable: yes

### Aggregate

3 of 4 GAP-10: master or the corpus changed while the branch sat idle (2026-11-06 → review). One preventable finding (NIT003, skipped sweep re-run in A-4). No systemic plan fix; residual cost is staleness — re-sweep and merged-tree run before reviewing or resuming an idle branch.

### Recommended durable fixes

- GAP-10 × 1 (BLK001) → docs/pr-and-push.md:282 mirror sentence: a PR that adds a member to an All<Family> constant sweeps open PRs whose diffs gate on that constant; docs/definition-of-done.md:32 example naming Tests/Base/TestProvName.cs (#5956 → #6170).
- GAP-06 × 1 (NIT003) → scripts/work-plan.ps1:1173: the stale-sweep check is date-gated to amendments from 2026-11-28; widen it to any plan with a P6 Tests/ row under review or resume, or drop the gate.
- GAP-10 × 2 (NIT001, NIT002) → none (rule, retirement note and shouldlyThrowAssertions detector already exist).

### Corpus trace

- BLK001 · rule: definition-of-done.md:32, pr-and-push.md:282 (forward direction only) · why it did not fire: no readiness declaration between #5956 and review; #5956 narrowed master's own gates but cannot see an unmerged PR's · correction: pr-and-push.md:282 / adding-provider.md open-PR sweep; DoD:32 example · recurs: adding-provider.md:162 (#5969 gates re-measured only after rebase)
- NIT001/NIT002 · rule: testing.md:5-11 · why it did not fire: code predates the rule; corpus then recommended Action.ShouldThrow · correction: none · recurs: plans/feature-1475-pivot-unpivot/gaps.md:134, plans/feature-5717-dml-output-as-source/gaps.md:38
- NIT003 · rule: testing.md:687-692, definition-of-done.md:11 · why it did not fire: embedded but unchecked; A-3's sweep record predates 979a9f2ae; work-plan.ps1 guard grandfathers pre-2026-11-28 plans · correction: work-plan.ps1:1173 · recurs: plans/feature-1475-pivot-unpivot/gaps.md:132, :222
