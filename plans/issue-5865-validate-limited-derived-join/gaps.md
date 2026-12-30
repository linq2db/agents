# Gap ledger: issue-5865-validate-limited-derived-join (PR #5900)

## Round of 2026-12-30 — reviewed HEAD 15bd95d2f (author commit 2593cb879)

The plan has no entry for the keyed-strategy change: its last commit is `943caa0` (2026-12-24), and `98dc2947c` and `2593cb879` came later. `work-plan.ps1 -Action reconcile` reports 8 unplanned files and 4 unamended commits.

## Attribution

- **igor-MAJ005** (null-safe join over a nullable foreign key) — GAP-09 — `98dc2947c` changed `ExpressionBuilder.EagerLoadKeyedQuery.cs`, which has no `E-n` and no `P11` entry; an amendment would have had to re-derive `P3` item 2 and `SC-4` (no SQL or behaviour change where the flag is `false`), which this commit makes untrue on every provider, and compare the new join SQL with master's; second class GAP-08: `G-02` stayed "blocked", while the extra `IS NULL` arm was visible in the baselines PR — G-02 — preventable: yes
- **MAJ006** (row rebuild reads the key of an absent parent) — GAP-02 — `P4` `U-5` settled "does `KeyedQuery` work on Sybase?" with one probe over an existing parent, and `D-1` made it the default for `First()` on that basis; no `P4` or `P7` row asked which queries already fail under that strategy (an absent optional parent threw on master when it was opted into); second class GAP-09: `98dc2947c` fixed the sibling MAJ002 with no amendment, so no `class:` line listed both readers of `keyExpression` (`MainKeyExpression` and the `GetList` call) — — — preventable: partly
- **MIN006** (short and enum keys not covered) — GAP-05 — `P8` ends at `TO-9`, so there is no `TO-n` for the key types that `98dc2947c` admits by unwrapping the conversion (`int`, `long`, `short`, enum); `2593cb879` added the enum test, `short` is still missing; second class GAP-09, as the obligation would have come with the missing amendment — G-01 — preventable: yes
- **SUG001** (#6767 also fixed, no test and no `Fixes` line) — GAP-09 — the fix is in the unplanned file, so the `P7` search for open issues about the edited code never ran; #6767 was filed on 2026-12-24, three days before `98dc2947c`, and names `SetKeysFromBuffer` and `SetKeyExtractorFromBuffer`, so it is not GAP-10 — G-10 — preventable: yes
- **SUG002** (plain-equality test also passes under Default) — GAP-07 — the rule is in `testing.md` (a keyed eager-load test needs a key the keyed strategy accepts), but with no amendment there was no `conventions:` line, and `work-plan/SKILL.md` does not name that section among those to embed; the test asserts two or more statements, no `IS NULL` and the rows, and Default meets all three; second class GAP-05 — G-01 — preventable: yes
- **SUG003** (Sybase `First()` with `d.MasterId!.Value` is refused) — GAP-09 — `2593cb879` added `IsKeyColumn` in the unplanned file with no `D-n`, no census of what it declines and no line for the user-visible change; `D-1`'s failure mode already says that a declined keyed query on Sybase is refused, but the commit message says only "keep falling back to Default, as on master"; `ListQuery_NullableForeignKey_ValueOfNullableKey` runs `ToList()`, never `First()` — G-10 — preventable: yes

## Aggregate

GAP-09 dominates: 3 of 6, and the second class of two more. The plan covered a Sybase-only remap and a validator rule. The review answers then widened the keyed strategy for every provider, and the plan stayed frozen. An amendment for `98dc2947c` before its push would have prevented the most findings: the key types it newly admits, every reader of the parent key, and the SQL compared with master. MAJ006 is the exception: its Sybase half was already in the approved design, because `D-1` made an opt-in strategy the default after one probe.

## Recommended durable fixes

- GAP-09 × 3 → run `work-plan.ps1 -Action reconcile` at push time on a branch that has a plan (a hook, plus a step in `docs/pr-and-push.md`). The prose rule in `definition-of-done.md` exists since 2026-11-03 and did not fire.
- GAP-02 × 1 → `skills/work-plan/SKILL.md` step 5 and `agents/plan-critic.md` vector 1: when a decision makes an opt-in path the default, list what already fails on that path and probe each on master.
- GAP-07 × 1, GAP-05 × 1 → `skills/work-plan/SKILL.md`: embed the keyed eager-load section of `testing.md` when a `TO-n` concerns a loading strategy; each newly accepted key type gets its own `TO-n`.
