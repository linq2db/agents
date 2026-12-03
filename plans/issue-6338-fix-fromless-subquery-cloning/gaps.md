# Gap ledger — issue/6338-fix-fromless-subquery-cloning (PR #6532)

## Round 1 — reviewed HEAD d2e823277ba8b562e7bd4774a09fc291c6778ffa

No plan: `.claude/plans/issue-6338-fix-fromless-subquery-cloning/` did not exist at review time; no P9 results. Each row names the block that would have carried the finding.

- **SUG001** (body — "Not covered" omits Firebird's 3× / 2× search copies) — GAP-01 — no plan; a `P3` not-covered row per provider/shape whose test asserts a residual copy count > 1 was needed. The information was in hand: `UpdateFromTests.Row.cs:690`/`:723` assert `AllFirebird ? 3 : 1` / `? 2 : 1`, and the comment there names the cause ("without a row SET … every column gets its own subquery"). The body's "Not covered" carries only the analogous SQLite SELECT case. Not GAP-10. — — — preventable: yes
- **SUG002** (line `SelectQueryOptimizerVisitor.cs:4274-4280` — the "subquery column used more than once" loop written three times) — GAP-01 — no plan; a single shared-predicate `P6` edit-point called by all three sites was needed. `IsFromLessMergeCloning` came in 0888aa89c; the 07d81cd53 redesign added `IsClonedNeverEmptyFromLessSource` (:4296) and `TryLiftFromLessApplySource` (:1938) as copies. No corpus rule covers intra-change duplication. — — — preventable: partly
- **NIT001** (body — 22 tests use hand-written `AreEqual` instead of `AssertQuery`; the :458 reason is a cost claim) — GAP-07 — no plan; a `P8` conventions line embedding `testing.md:769` rule 3 with its closed four-exception list was needed. The author knew the rule from parent #6342's NIT003; what never reached them is that only a listed case exempts. Secondary GAP-08: the `G-01` sweep (`handDuplicatedAreEqual`, `test-diff-sweep.ps1:823`) flags all 22 sites and was not run before push. — G-01 — preventable: partly

Out-of-scope FYIs (not findings, no rows): refused-dedup ORDER BY path in `MoveSingleOuterJoinToSubQuery` would be GAP-03 (no `P7` row for the refusal path's sibling branches); INSERT…SELECT exclusion unstated would be GAP-01 (body :16 reasons UPDATE/DELETE only); MERGE-source dedup untested would be GAP-05 (body :69 claim with no `TO-n`).

### Aggregate

3 findings, no plan, 0 GAP-10. All three trace to blocks a Tier M plan would have required (`P3` not-covered row, `P6` shared-helper edit-point, `P8` conventions line). No single systemic fix for the round. NIT001 is the third occurrence of the same class on this stack (#6342 round 1 NIT003, round 2 NIT005/NIT006, this PR NIT001), each time satisfying the letter of the previous correction ("`AssertQuery` or a per-site reason" → one reason comment for 22 sites).

### Recommended durable fixes

- GAP-07 ×1 (NIT001, third recurrence) → `docs/testing.md:769` rule 3 (mirror in `docs/review-rubric/rubric-tests.md`): the four exceptions are the complete list; a "why `AreEqual`" comment exempts only when it names one of them or a new, measured expected-side divergence (as #6121); a cost / "would hit the database" claim is not an exemption. `/review-pr`'s finding text for `handDuplicatedAreEqual` names the four cases instead of offering "or a reason".
- GAP-01 ×1 (SUG001; recurs `plans/issue-6326-keep-correlated-apply/gaps.md:30`) → `docs/testing.md:641`: every residual a PR's tests assert (provider-conditional count > 1, declared copy) appears in the body's "Not covered"; matching `P3` semantics line in `docs/work-plan.md`.
- GAP-01 ×1 (SUG002) → `docs/code-design.md` beside the reuse rules (:431): when a change adds the same predicate/loop at a second site, extract the helper then; re-check when a redesign commit adds sites.

### Corpus trace

- SUG001 · rule: `docs/testing.md:641` · why it did not fire: it governs how each Not-covered item is cited, not whether the list is complete; the Firebird branch exists only inside `Exactly.Times` ternaries · correction: `docs/testing.md:641` + `review-rubric/rubric-tests.md:90` — list every residual a test asserts · recurs: `plans/issue-6326-keep-correlated-apply/gaps.md:30`
- SUG002 · rule: none (`docs/code-design.md:431` covers reuse of existing helpers, not intra-change duplication) · why it did not fire: no rule; 07d81cd53 copied the predicate from 0888aa89c into two new methods · correction: `docs/code-design.md` — extract on the second copy · recurs: —
- NIT001 · rule: `docs/testing.md:769` (rule 3); detector `scripts/test-diff-sweep.ps1:823` · why it did not fire: (1) rule 3 demands a "why" comment only in its navigation-aggregate exception (:773), so any one-line reason reads as a valid exemption; (2) #6342 NIT003 asked for `AssertQuery` with per-site reasons, teaching that a reason suffices; (3) author-side sweep rules don't reach a session that doesn't load the corpus (`issue-6326-keep-correlated-apply/gaps.md:57`) · correction: `docs/testing.md:769` closed exception list; `/review-pr` finding wording for this category · recurs: `plans/issue-6326-keep-correlated-apply/gaps.md:10`, `:32`, `:33`, `:56`; `plans/issue-2815-exists-join-cardinality/gaps.md:8`
