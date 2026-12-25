# Gap ledger — fix-6345-ef-core-stop-mapping-members-t (PR #6658)

## Round 1 — reviewed HEAD 39def88271b5ce4aa02e3a4eb8e3275c03e6cc06

No plan on this branch (external contribution). Attribution is made against the absent artifact: each finding names the block that would have carried it.

### Attribution

- **BLK001** — GAP-10 — master's `[ActiveIssue(6345)]` gates came with `b869aa5ff3` (#6587) on 2026-12-17, after the PR opened on 2026-12-12; a `P7` row "grep `ActiveIssue(6345`" could only hit on its re-run at a master merge. The avoidable half is in the sweep: its plan listed #6658 on 2026-12-13 as a fix PR over a gated issue. — G-01 — preventable: partly
- **MAJ001** — GAP-02 — needed a `P4` row testing the premise of the `P5` choice "no attribute, rather than rendering the constant": that linq2db translates every dropped member itself. PostgreSQL `string.Join` over an array column has no such translation. Also GAP-03: no `P7` row listed the members that lose their template with their replacement. — — — preventable: yes
- **MIN002** — GAP-05 — needed `P8` rows with a red→green proof on captured values; two of the tests use columns, which the member translators handle before the attribute lookup. Also GAP-10 for the third, a duplicate of a master test written on 2026-12-14. — G-01 — preventable: yes
- **MIN003** — GAP-03 — needed a `P7` row "every step that discards part of EF's translation before the template is built"; `UnwrapConverted` drops a `COALESCE` default ahead of the new check. — — — preventable: yes
- **NIT001** — GAP-07 — the Shouldly rule is in `.github/copilot-instructions.md`, not in `CONTRIBUTING.md`, the document a human contributor is sent to. — G-09 — preventable: partly

### Aggregate

No dominant class. 3 of 5 findings (MAJ001, MIN002, MIN003) trace to blocks a Tier M plan would have required.

MAJ001 and MIN003 share a root. The comment on #6345 named two causes and allowed "return no attribute", and both the fix and the review of 2026-12-14 stayed inside that frame. That review dumped the lost templates and judged them by text, so it concluded that nothing working was lost; `string.Join` had a wrong-looking template that still returned right rows. The most useful single check is a before/after **result** run for each member whose mapping is dropped or shortened.

### Recommended durable fixes (not applied)

- GAP-02 × 1, GAP-03 × 1 → `skills/work-plan/SKILL.md`, *When the design removes a component*, and the no-plan deltas list in `docs/definition-of-done.md`: when a mapping source starts to decline members, list each member it stops mapping and each step that discards part of the source translation, and run each on its provider before and after. A template that looks wrong can still return correct rows.
- GAP-10 × 1 → `skills/regression-sweep/SKILL.md`, phase 8 step 3: before the merge, re-run `open-pr-overlap` for every issue already gated, not only for new ones. If an open PR closes a gated issue, mark the row `pending-pr` or offer to tell that PR's author.
- GAP-07 × 1 → linq2db `CONTRIBUTING.md`: "use Shouldly for value assertions".

### Recurs in

- BLK001: `plans/Issue-6352`, `plans/issue-5922-remove-mapmember-shadows`, `plans/issue-5955-clickhouse-datetime64-coercion`, `plans/issue-6459-fix-nested-condition`
- MAJ001: `plans/issue-5922-remove-mapmember-shadows`
- MIN002: `plans/issue-5922-remove-mapmember-shadows`, `plans/issue-6466-fix-recursive-cte-nullability-walk`, `plans/issue-5932-mark-optional-row-values`
- NIT001: `plans/feature-identity-migration`, `plans/signalr-redesign`

`PgFunctionExpression` argument names (#6811) are not attributed: out of scope, tracked separately.
