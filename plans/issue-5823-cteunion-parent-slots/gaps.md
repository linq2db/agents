# Gap ledger — issue/5823-cteunion-parent-slots (PR #6285)

## Round 1 — reviewed HEAD 297487d7c

No work plan on this branch; attribution is to the block a Tier M plan would have required.

- **MAJ001** (ParentReadsOnlyTheKey asserts readers == 1 on non-CTE providers) — GAP-05 — P8 TO-n for the one-reader claim needed a `providers:` scope with one arm per side of ResolveStrategy's CteUnion→KeyedQuery remap (ExpressionBuilder.EagerLoad.cs:551); author ran only CTE-capable providers; secondary GAP-02 (assumption contradicted by the fixture's IsCteSupported idiom) — G-01 — preventable: yes
- **MAJ002** (ParentReadsCheckedAggregate lacks [ThrowsRequiresCorrelatedSubquery]) — GAP-02 — P8 row comparing gates with same-shape sibling Select_Union_ScalarAndCollection (:483-484); plan-critic.md:61 vector covers it; no run touched YDB/ClickHouse — G-01 — preventable: yes
- **MIN001** (ParentReadsCheckedAggregate never asserts row count) — GAP-10 — test-prose weakness no design block carries; caught only by exit-side read (test-review-checklist.md:127) — G-09 — preventable: partly
- **NIT001** (new tests exclude AllAccess; master switched to AllNativeAccess) — GAP-10 — convention changed by #5956 (2026-11-15) after the head commit (2026-11-09); catch point is the master merge (definition-of-done.md:30) — — — preventable: no

### Aggregate
2/4 (both Majors) trace to plan blocks: a provider-scoped P8 obligation spanning the fixture's capability split, and the critic's sibling-gate comparison. Shared mechanism: new tests copied sibling *bodies* but not their provider-capability idioms, and the local run had no provider on the other side of either capability. The rule exists reviewer-side (rubric-tests.md, test-review-checklist.md:53) and plan-side (plan-critic.md:61) only — not author-side.

### Recommended durable fixes (unapplied)
1. testing.md (near :913/:921) + agents/test-writer.md: a new [DataSources] test in an existing fixture copies the closest same-shape sibling's capability idioms — fixture-helper expected values (`IsCteSupported(context) ? 1 : 2`) and [ThrowsForProvider]-family gates with variant — and the local run names a provider on each side of the capability.
2. testing.md → *Assertions that pass on nothing* (:1343): author-side twin of test-review-checklist.md:127 — pin `result.Count` before a per-row loop over a query result.
3. NIT001: none (definition-of-done.md:30 covers it).

### Corpus trace
- MAJ001: plan-side work-plan.md:178/:234 and exit-side definition-of-done.md:12 (landed 2026-11-25, after the commit); no author-facing doc says an eager-load reader count depends on the strategy remap. Recurs: plans/issue-5932-mark-optional-row-values/gaps.md:120,:180.
- MAJ002: rubric-tests.md (since ae3fe8f) and plan-critic.md:61 (since baa2446) — neither runs for a planless author; testing.md names only Except/Intersect and apply-join instances; test-writer.md has no gate-mirroring step. Recurs: plans/issue-6024-fix-oracle11-isnotnull-validator/gaps.md:7.
- MIN001: test-review-checklist.md:127 reviewer-side only; testing.md:1343 lacks the per-row-loop case.
- NIT001: no rule missing.

## Round 2 — reviewed HEAD 447061cdb

Still no work plan. Round 1's four findings fixed in 447061cdb.

- **MIN002** (ParentReadsOnlyTheKey counts readers through UseTracing, so it writes no baselines) — GAP-01 — no block named the requirement that a new test stays recorded by the harness, and no rule stated it at either authoring commit (297487d7c, 447061cdb); testing.md:1341 and test-diff-sweep check 18 `tracingWithoutDefault` landed in corpus 213a6d7, after the fix commit; a P8 TO-n mirroring the counting sibling (EagerLoadingStrategyUnionTests.cs:1002-1031, `SelectQueryCounter` + `AddInterceptor`) would have prevented it — the test is the fixture's only UseTracing site against 16 SelectQueryCounter sites; the PR body deferred baselines to test-all and nothing read them back — G-02 — preventable: partly

### Aggregate
3/5 findings across both rounds (MAJ001, MAJ002, MIN002) trace to a missing P8 obligation that mirrors the closest fixture sibling. One shape: a new test departs from its sibling in something provider-conditional or harness-facing. Round 1's correction (testing.md:930, test-writer.md:91, corpus e99272c) covers gates and expected values but not the counting instrument.

### Recommended durable fixes (unapplied)
1. testing.md:930 + agents/test-writer.md:91: add a third bullet to the sibling-mirroring rule — count readers/commands with the instrument the siblings use (`SelectQueryCounter` + `db.AddInterceptor`); a test that must use `UseTracing` forwards to `DataConnection.DefaultOnTraceConnection` (link testing.md:1341).
2. baselines-pr-scan.ps1 + definition-of-done.md *Baselines reviewed*: cross-reference the `[Test]` methods the PR adds against `addedTests` and report each new non-throwing test with zero baseline files on every provider — catches every capture-off cause (`UseTracing`, `DisableBaseline`, a scope).
3. acting-on-findings.md: a harness-level trap fixed at the user's request gets a corpus rule in the same session (#6456's `Traced` forwarding, plans/issue-4053-eager-load-transaction-option/plan.md:182, 2026-11-25, got its rule only after the next occurrence).

### Corpus trace
- MIN002: testing.md:1341 and test-diff-sweep check 18 (213a6d7) did not exist at either authoring commit; master's Tests/ has ~45 `UseTracing(` sites teaching the non-forwarding form; the author saw "local runs did not write baselines" and attributed it to local config; rubric-tests.md and test-writer.md say nothing about tracing. Reviewer side: round 1 missed it (no check existed); round 2's direct review also skipped the sweep, which flags it as `tracingWithoutDefault` at :4039. Recurs: #6133 (5afb1c095), #6456 (plans/issue-4053-eager-load-transaction-option/plan.md:182).

## Continuity
- Round-1 recommendations 1 and 2 landed in corpus e99272c (testing.md:930, testing.md:1366, test-writer.md:91), two minutes after 447061cdb; the fix met them only because the review forced it.
- MIN002 was present at 297487d7c, the commit round 1 reviewed; round 1 missed it for lack of a rule. Same author habit both rounds: siblings' bodies copied, their conditional idioms (gates, expected values, the counting instrument) not.

## Round 3 — reviewed HEAD 5d4b7baafa

Fable review, 2026-11-29. Attributed against the branch's plan (fce804a), which existed only in the worktree's corpus: rounds 1–2 treated the branch as planless and should be re-read against it.

- **BLK001** (synthesizeParent fires for a table-rooted parent whose reader holds no placeholder, EagerLoadUnion.cs:834-835) — GAP-02 — P4 U-1 probed the swapped `mainPlaceholders` producer only at its lookup reader (reader vs finalized placeholders in `SetupCteUnionQuery`), never at the second reader, the `emitParentBranch`/`synthesizeParent` count test E-1 rewrote; the separating input is a parent member that reads no column (`X = 1`, a captured variable) beside an uncorrelated child. Second class GAP-05: TO-1…TO-7 all correlate on `d.CompanyId == c.Id`, so no TO-n reaches the `allDependencies.Count == 0` arm (work-plan.md:212/:214). Third GAP-08: P9 G-09 is a critic read of the first version's diff, and :834 took its shipped form in the redesign that was not re-read — G-09 — preventable: yes
- **NIT002** (`#region What the parent row reads`, EagerLoadingStrategyUnionTests.cs:3866) — GAP-07 — step 4 embedded only testing.md → *Test layout*; the region rule is testing.md:654 under *Test Patterns*, and work-plan/SKILL.md:73 started naming it only in 0ed32d2 (2026-11-27), after approval. Second class GAP-08: the `regionBlocks` detector reached the worktree corpus at d2590cc before review-fix commits 447061cdb and 5e757383d1, neither of which has a P11 amendment or a sweep record — G-01 — preventable: yes
- **NIT003** (stale comments at EagerLoadUnion.cs:221-225 "GetList(0)" and :1290-1292 "no scalar columns, no parent branch") — GAP-03 — P7 swept the removed path by symbol name only (P7 row 1), which fixed the three comments naming the harvester (:1031, :1477, :1494); no row grepped the edited file for the behaviour words D-2 (constant-0 key) and E-1 (parent-branch predicate) change. Second class GAP-08: no G-09 read of the shipped diff — G-09 — preventable: partly
- **NIT004** (`[DataSources(true, AllNativeAccess, AllFirebirdLess3)]` on the 7 new tests with no reason line) — GAP-07 — TO-1 scoped them "as the fixture's tests", using inheritance as the reason; step 4 never embedded testing.md → *A narrowed provider set is a claim* / *State the reason at the attribute* (:579, :605), required beside *Test layout* by work-plan/SKILL.md:73 since c1abc15. Measured afterwards: Firebird 2.5 passes 7/7 (one reader count needed its KeyedQuery fallback), native Access fails the 7 correlated ones. Second class GAP-08: `narrowedWithoutReason` listed all seven, P9 G-01 records no sweep, and 447061cdb rewrote the attributes without an amendment — G-01 — preventable: yes

Baselines note (COUNT(*) sharing an int carrier slot): no defect; master shares it the same way in `Select_Union_ScalarAndCollection`.

### Aggregate

Primary classes: GAP-07 ×2 (NIT002, NIT004), GAP-02 ×1 (BLK001), GAP-03 ×1 (NIT003). Secondary GAP-08 on all four:
- G-01 recorded `pass` with no `test-diff-sweep` counts;
- G-09 recorded `pass` on a critic read of a superseded diff;
- neither review-fix commit (447061cdb, 5e757383d1) has a P11 amendment, so the sweep and amend mode's convention re-embed never ran;
- `work-plan.ps1 -Action validate -Done` fails on the plan today with 7 errors.

The sweep at the reviewed head reports exactly NIT002 and NIT004. BLK001 was raised by this round's code pass, which is the pass G-09 calls for. The single change that would have prevented the most findings (2 certainly, 2 plausibly): run the plan's exit gates on the shipped diff before `gh pr create` and before each push.

### Recommended durable fixes

- GAP-08 ×4 → `docs/pr-and-push.md` → *Creating a PR* / *After every successful push*, and `skills/review-pr/SKILL.md` step 3e: on a planned branch, `validate -Done` passes and the plan commit is pushed into the primary corpus before `gh pr create` and each push; before concluding "no plan", check each `git worktree list` entry's `.claude/plans/<key>/` and `git -C <wt>/.claude log origin/master..master -- plans/<key>`.
- GAP-08 ×2 (BLK001, NIT003) → `scripts/work-plan.ps1 -Action validate -Done`: a G-09 row cites the sha its `code-reviewer` pass read; error when `Source/` commits post-date it or when the row cites only a P12 critic round.
- GAP-02 ×1 (BLK001) → `docs/work-plan.md:96` (P4): a `D-n` that swaps a value's producer lists every reader of it (code and the comments that state what it means) with `file:line`, and probes each with an input on which old and new producers disagree; `:212` (P8): trigger on any builder route keyed on correlation (`allDependencies.Count`, `simplifiedBranches`), in both directions.

### Corpus trace

- BLK001 · rule: `docs/work-plan.md:90`, `:96`, `:212`/`:214` (all predate approval) · why it did not fire: #5823's failures were all lookup misses, so U-1 framed the swap as reader vs finalized and probed only the lookup; `:212` names subquery/aggregate building and runs only uncorrelated→correlated, while #5823's repros and all TO-n are correlated; the untouched comment at :1290-1292 stated the condition the swap widened; G-09 never read the redesign · correction: `docs/work-plan.md:96` and `:212` as above · recurs: `plans/issue-5787-fix-aggregate-execute-fallback/gaps.md:12`.
- NIT002 · rule: `docs/testing.md:654`; embed clause `skills/work-plan/SKILL.md:73` and `regionBlocks` (0ed32d2) · why it did not fire: the rule sits in *Test Patterns*, the embed names *Test layout*; the fixture has 31 regions on master; neither review-fix commit ran the sweep · correction: move the :654 bullet into *Test layout* so the default embed carries it · recurs: `plans/feature-1475-pivot-unpivot/gaps.md:135`, `plans/issue-5922-remove-mapmember-shadows/gaps.md:68`, `plans/issue-6303-fix-interceptor-cache-key/gaps.md:14`.
- NIT003 · rule: `docs/evidence-discipline.md:238` (grep the prose per behaviour word), pointer at `docs/agent-rules.md:100` · why it did not fire: the comment sweep was keyed on removed symbol names · correction: `skills/work-plan/SKILL.md` step 5 scout brief: per `D-n`, grep the edited files' comments for the behaviour words it changes, each hit a P7 row (already recommended at `plans/feature-1404-explicit-query-batch/gaps.md:51`, not landed) · recurs: `plans/feature-1404-explicit-query-batch/gaps.md:20`.
- NIT004 · rule: `docs/testing.md:605`, `:579-593`; embed `skills/work-plan/SKILL.md:73`; sweep `narrowedWithoutReason` · why it did not fire: the embed carried *Test layout* only and TO-1 cited the fixture; G-01 ran no sweep; 447061cdb rewrote the attributes without an amendment; `testing.md:621` (*a copied list over a provider-agnostic fix*) reads as permission to keep an unmeasured sibling list · correction: `docs/testing.md:621`: the exception holds only when the copied list carries a measured reason line at its source · recurs: `plans/feature-baseline-gating-attributes/gaps.md:27`, `plans/feature-1553-fsharp-codegen/gaps.md:51`, `plans/feature-between-bound-descriptor/gaps.md:10`.

### Continuity

Round 2's finding (MIN002, a new test writing no baseline) and round 3's NIT002 / NIT004 are all `test-diff-sweep` categories: the sweep was run by neither the author nor the reviewers before round 3, and every one of them would have been found by it.
