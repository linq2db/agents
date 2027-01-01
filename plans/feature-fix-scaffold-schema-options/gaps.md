# Gap ledger — feature/fix-scaffold-schema-options (#6827)

## Round 1 — reviewed HEAD a4f5c5062

Attributed against the plan as committed in `40a857b` (2026-12-26), which held A-1 and A-2 only.

### Attribution

- **SUG001** — GAP-01 — `P3` has no "User-visible deltas vs master" list, so the public `SchemaOptions.UseSafeSchemaLoad`, interceptor classes and JSON option files had no line to copy into the PR text; second class GAP-02: D-1 says "the only change users see is the CLI's default mode and an explicit `--safe-schema-only`", and A-2's search covered only the option's spelling in `Tests/`, `Build/` and `.claude/scripts/` — G-10 — preventable: yes
- **BASE001** — GAP-02 — D-2 keeps the fallback and names only procedures with temporary tables; no `P4` row asked which procedures of the test database end in the `catch` of `GetProcedureSchema`, and the `P7` row for `generate.ps1` relies on `SchemaOnlyProceduresMatchFullSchema`, which compares `TableTypeTestProc` with itself once the describe call has fallen back; second class GAP-05: TO-3 and TO-4 use one procedure without parameters — G-02 (no row in `P9`) — preventable: yes
- **PROBE001** — GAP-02 — D-1 makes the describe path the default and says only that the two modes "can" differ; no `P4` row compared them per column type, and the `P7` row for `generate.ps1` takes "both modes agree" from a test database whose procedures return no `nvarchar(max)` column — — — preventable: partly
- **OTHER001** — GAP-01 — `P1` lists two broken options; SC-2 turns the first into a check of every option, but only for registration, and nothing asks whether each option has the effect its help states; `P7` has no row that puts the other options out of scope — — — preventable: partly
- **OOS001** — GAP-03 — `P7` has no row for the option that E-1 registers, only for `safe-schema-only`; a search of `docs/source/` for `IgnoreSystemHistoryTables` finds the wrong option name in `release-notes/6.4.0.md:177`, while `P1` cites only the 4.4.0 notes — — — preventable: yes

### Aggregate

GAP-02 ×2, GAP-01 ×2, GAP-03 ×1, no GAP-10: every fact was in the code, the docs or the test database at plan time. The two GAP-02 findings are the ones in the core library, and they share one cause. D-1 moves the default to another existing path, and the plan proved that the path is chosen, not what it does with each parameter and column type. Listing what fails or differs on that path before approval would have prevented the most: BASE001 fully and PROBE001 in part.

### Recommended durable fixes

- GAP-02 × 2 → `skills/work-plan/SKILL.md` step 5, the paragraph "When a decision makes an opt-in path the default" — add two things to list: the existing fixtures that end in the path's `catch` or fallback, found by tracing a run over all of them, and the path's result per data type compared with the old default. An existing test closes the row only if the trace shows that each arm took its own path.
- GAP-01 × 1, GAP-03 × 1 → `scripts/work-plan.ps1`, `-Action validate` — warn when a Tier M/L plan with a `Source/` edit-point has no "User-visible deltas vs master" list in `P3`. The rule in `docs/work-plan.md` also asks for a search of `docs/source/` per line, which finds OOS001.
- BASE001 and SUG001, second line of defence → `scripts/work-plan.ps1`, `-Action validate -Done` — an error for each gate that `-Action gates` calls applicable and that has no row in `P9`. Today only a row marked `(pending)` fails. This plan still has no G-02, G-04 or G-10 row, and `validate -Done` doesn't say so.

### Corpus trace

- SUG001 · rule: `docs/work-plan.md` ("User-visible deltas vs master") and `docs/definition-of-done.md` (G-10) · why it did not fire: both are older than the plan, but no script checks that the list or the gate row exists · correction: the second and third fix · recurs: `plans/issue-5922-right-translator/gaps.md` igor-SUG001, `plans/issue-5922-truncate-translator/gaps.md` igor-SUG001, `plans/issue-5772-identifier-quoting/gaps.md` MIN003, `plans/issue-6398-fix-sql-rounding/gaps.md` SUG204 (no row in `P9` either)
- BASE001 · rule: `skills/work-plan/SKILL.md` and `agents/plan-critic.md` (list the known failures and fallback branches of a path made default); `agents/plan-critic.md` (a cited test must discriminate) · why it did not fire: the first two came with `93b2185` on 2026-12-30, after the plan; the third was in force, and critic round 1 raised the fallback only as a help text that overstates · correction: the first fix, because the rule doesn't ask which inputs reach a swallowed error · recurs: `plans/issue-5865-validate-limited-derived-join/gaps.md` MAJ006, `plans/feature-1404-query-batch/gaps.md` MAJ002
- BASE001, gate part · rule: `docs/definition-of-done.md` (G-02) · why it did not fire: the baselines PR was opened after the plan was committed, and no G-02 row, not even a pending one, recorded that the review was owed · correction: the third fix · recurs: `plans/issue-5932-mark-optional-row-values/gaps.md` (`P9` without a G-02 row)
- PROBE001 · rule: the same as BASE001 · why it did not fire: too new, and it lists failures, gates and fallbacks, not a result that is silently wrong for one type · correction: the first fix, its per-type comparison · recurs: `plans/feature-1404-query-batch/gaps.md` MAJ002 (the newly default path handles a result differently, and the test input can't show it)
- OTHER001 · rule: none found that asks for the sibling options of a broken option · why it did not fire: no rule · correction: none proposed, one case · recurs: —
- OOS001 · rule: `docs/definition-of-done.md` (the docs site still matches the code) · why it did not fire: added with `882b940` on 2026-12-31, after the plan · correction: the second fix makes the search part of the plan · recurs: `plans/issue-6701-fix-window-nulls-outer-join/gaps.md` SUG001 (no `P7` row for user documentation)
