# Gap ledger — issue/6458-fix-block-comparison (PR #6460)

No plan on this branch (external contributor). Each finding is attributed to the block a plan would have carried.

## Round 1 — reviewed HEAD da554f123

- **SUG001** (test-coverage) — GAP-01 — a `P2` criterion for the false-positive direction was missing: lambdas whose blocks use same-named parameters in swapped positions must compare unequal. #6458 and the PR body name only the false-negative symptom. The second mode was visible from the code: an unmapped parameter falls back to name+type equality at `ExpressionEqualityComparer.cs:584`, so it is not GAP-10. Secondary: GAP-05 (no `TO-n` for the unreported mode at Tier M). Fixed on the branch in 7e5ef07f6, red 1/4 on 6.5.1, green 8/8 at head — — — preventable: partly

Why only partly: `work-plan.md` → the per-mode `TO-n` rule and its escalation tell fire only when `P1` already names more than one mode. A plan written from this report would have named one. A mechanism-first `P1` (`bug-investigation.md` → *Explain the mechanism before proposing the fix*) would have surfaced both directions.

### Aggregate

1 of 1 findings is GAP-01. An equality or equivalence predicate has two failure modes by construction: equal inputs compare unequal, and unequal inputs compare equal. Reports name the first, because it is the one with a visible symptom. The false positive has none, and it is the more damaging mode for a comparer that keys a cache.

### Recommended durable fixes — applied

- `work-plan.md`: equality / equivalence defects name both directions in `P2`, one `TO-n` each.
- `plan-critic.md`: a mutation (`TO-n`) per direction for equality checks.
- `review-rubric/rubric-tests.md` rule 6: a comparer fix needs a test per direction. This is the rule that reaches plan-less external PRs.

### Corpus trace

- SUG001 · rule: `work-plan.md` per-mode `TO-n` rule · why it did not fire: it triggers only when `P1` names several modes, and the branch had no plan · correction: applied as above · recurs: `plans/feature-fix-concat-param-varchar-type/gaps.md:57` (#6186 round 3, one tested direction of divergence), whose fix at `acting-on-findings.md:19` is scoped to `GetColumnDescriptor` lookups; `plans/issue-5779-analyzer-duration-comparison/gaps.md:16`.
