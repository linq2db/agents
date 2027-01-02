# Gap ledger — PR #6831 (issue/6328-fix-shared-options-race), Tier M plan

## Round 1 — reviewed HEAD bd64aacb8a2674a6a6c4eff76af51e234c45b60c (2027-01-02)

Attributed against the plan as committed in `a2693f11`, before A-1 and A-2.

## Attribution

- **SUG001** (`EnableContextSchemaEdit` cached in `ConnectionOptions.ResolvedSettings`, so the first connection decides for all `DataOptions` that share it) — GAP-03 — `P3` left the case out with "as on master" and no reason, and no `P7` row covered it: the search was for the `Saved*` fields only, not for the readers of the `LinqOptions` flag, which except for the cached branch of `Apply` all read the context's own options. Second class GAP-05: no `TO-n` with two options that share one `ConnectionOptions` and differ in the flag — — — preventable: yes

## Aggregate

One finding, so there is no distribution to read. The plan knew the case and set it aside. Its own `P7` says that `ConnectionOptions.Default` is shared by every `DataOptions` without connection settings, but that reach was not weighed against the `P3` line. SC-3 and TO-3 fixed and tested the same leak only where nothing is cached. Asking `P3` for a reason would have raised the question before approval.

## Recommended durable fixes

- GAP-03 × 1 → `docs/work-plan.md`, `P3` — a "not in this change" line that leaves a known wrong result in code the plan edits needs what a `P10` entry needs: the reason, who is affected, and the smallest fix tried. "As on master" is not a reason, least of all when the plan fixes the same defect on another path.
- GAP-05 × 1 → `agents/plan-critic.md:177` — add that a `P3` line leaving the case out does not meet the demand for the two-copies `TO-n`. Put a one-line pointer to this rule in `skills/work-plan/SKILL.md` step 5, so the author sees it too.

## Corpus trace

- SUG001 · rule: `agents/plan-critic.md:177` (state derived from one option set but stored on another; it names these `Saved*` slots and demands a `TO-n` with two copies that differ only in the deriving set) · why it did not fire: it is only in the critic's file, with no counterpart in the work-plan skill. The recorded critic round raised the uncached half of the leak (objection 1) and not this one. `P3` had no rule that an exclusion needs a reason; those rules cover `P7` `deferred:` rows and `P10` · correction: the two fixes above; once the PR merges, also change "the `Saved*` slots" in that rule to `ConnectionOptions.SavedSettings` · recurs: the defect shape was seen in #5772's SUG003 child plan (critic round 3, cited in the rule). Related: `plans/issue-5842-fix-compiled-query-loadwith/gaps.md` rounds 1 and 2 (a `P3` exclusion that removed test obligations) asked for a `P3` rule, and none is in `work-plan.md`; `plans/fix-unknown-opposite-merge/gaps.md` round 3 (an accepted loss whose reason did not hold)
