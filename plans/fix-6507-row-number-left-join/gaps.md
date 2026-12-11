# Gap ledger — fix/6507-row-number-left-join (#6512)

## Round 1 — reviewed HEAD 3fe87a36ea4f6e781bc24d1b08e47cab14524909

No work plan on this branch (another author's PR); each finding is attributed to the block a plan would have carried.

- **MAJ001** (client call chained on a window call translated in SQL in every Extract) — GAP-02 — absent P4 row probing a client call made directly on a window call (`FirstValue(...).ToString()`); second class GAP-03: no P7 row for `SelectBuilder.cs:39`, the Select-input Extract that makes it a no-join regression — — — preventable: partly
- **SUG001** (#6577's ten projection-shape / Extract-consumer tests not ported) — GAP-05 — absent P8 obligation on the projection-shape axis and the other Extract consumers; the concrete port list is GAP-10 (#6577 postdates the tests) — — — preventable: partly
- **NIT001** (builder chain inside a lambda argument on one line) — GAP-07 — chain-split keeps argument-nested chains on one line by design and test-diff-sweep calls lambda-body chains possibly fine, so the line survived the fixer run (a505e0506) — G-01 — preventable: partly

### Aggregate
All three trace to blocks a Tier M plan would require (P4 shape probe, P8 shape-axis obligation, conventions embed + G-01 triage); each only partly preventable because the bearing corpus text postdates the code or exempts/omits the shape. MAJ001 and SUG001 share one root: the shapes around a window call at the Extract boundary were never enumerated.

### Corpus trace
- MAJ001 · `architecture.md:45-49`, `plan-critic.md:121-123` · the wrapper list omits a client method called on the match; the probe recipe's `ToString()` has no window behind it; `architecture.md:49` and `review-orchestration.md:164` vouch for #6512 by name · recurs: `plans/issue-6507-materialize-window-in-subquery/gaps.md:9` (#6577 MAJ001 / BLK001).
- SUG001 · `plan-critic.md:121`, `architecture.md:49` · no rule names the Extract consumers as a test axis · recurs: same file, GAP-05.
- NIT001 · `testing.md:706` rule 1, `test-diff-sweep.ps1:132-133,153-159`, `tools/chain-split/Program.cs:5` · the tools exempt lambda-argument chains · recurs: `plans/issue-6507-materialize-window-in-subquery/gaps.md:12`, `plans/feature-1475-pivot-unpivot/gaps.md:132`.
