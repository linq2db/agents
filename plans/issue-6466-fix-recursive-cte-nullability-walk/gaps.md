# Gap ledger — issue-6466-fix-recursive-cte-nullability-walk

## Round 1 — reviewed HEAD b519aecab

### Attribution

- **SUG001** (test arm cannot go red) — GAP-05 — P8 TO-4 accepted the 3-branch arm as "does not discriminate" (relabel instead of reseed; the plan knew the first walked branch is `int?` and returns early, so the reset is never reached); second class GAP-08: G-01 recorded "TO-4 red 1/2 under scratch mutation" and still marked the gate `pass`; TO-4 was a critic fold-in, not re-critiqued (P12) — G-01 — preventable: yes
- **OBS001** (out-of-scope observation promoted to a probe, no defect) — GAP-02 — D-2's failure mode and critic round 1 covered only the propagation axis (OR vs `IfAllParametersNullable`), not the structural one D-2's mechanism implies: a branch column that is itself a set-operator column; U-9's "nested `Union` + `Concat` body" fixture recorded neither where the nesting sat nor that it survived translation — — — preventable: partly

### Aggregate

Two findings, two classes (GAP-05 ×1, GAP-02 ×1): no systemic pattern. SUG001 is the sharper miss — the plan measured the defect and relabelled it instead of reseeding; the rule against it (`docs/work-plan.md` → *A recorded mutation that stays green on a provider inside the `TO-n`'s own scope is a seed change*) is worded for providers only, and this arm was a `[Values]` case. The plan was written after the tests, so P8 described the shipped test. OBS001 cost one probe round and found no defect; the probe is kept as `RecursiveNestedSetOperationColumnNullability`.

### Recommended durable fixes

- GAP-05 → `docs/work-plan.md` (the seed-change rule): widen "on a provider inside the `TO-n`'s own scope" to "on any case inside the `TO-n`'s scope: a provider, or a `[Values]` / `[TestCase]` arm"; `scripts/work-plan.ps1 -Action validate`: warn when a `TO-n` / `G-01` row records an arm that "does not discriminate" / "stays green" / "red k/n" with k < n and no `A-n` reseed.
- GAP-02 → `agents/plan-critic.md` (*Attack the failure surface the decision does not state*): add a sixth shape — a decision that keys per-node state while walking a node's children owes the input where a child is a node of the same kind (a set operator inside a branch, a CTE inside a CTE), with a probe that confirms the nesting survives translation.

## Corpus trace

- SUG001 · rule: `docs/work-plan.md` seed-change rule; also *a missing row is a seed change, not a P10 entry* and *controls added late in response to a critic get the least scrutiny* · why it did not fire: the rule is worded for providers; the arm was a `[Values(1, 3)]` case on one provider; plan written after the tests; TO-4 a non-re-critiqued fold-in; `validate` has no check · correction: widen the rule, add the `validate` warning · recurs: `plans/issue-6192-fix-distinctby-distinct-on-limited/gaps.md` (#6197 SUG001, mutant green in scope relabelled "characterization elsewhere"; that round's fix landed scoped to providers).
- OBS001 · rule: `agents/plan-critic.md` *Attack the failure surface the decision does not state*; `docs/evidence-discipline.md` *reachability precedes reproduction* · why it did not fire: the five shapes do not include a decision's mechanism applied to a nested instance of its own subject; U-9's nested fixture was credited without evidence the nesting reached a recursive branch · correction: add the self-nesting shape · recurs: —
