# Review gap ledger — fix/pooled-visitor-reset (#6586)

No plan on the branch; attribution is against the blocks a Tier M plan would have carried.

## Round 1 — reviewed HEAD 72fff741b

- **SUG001** (guard skips delegate-typed walk fields: `Sample` returns null) — GAP-05 — needed a P8 TO-n with one recorded mutation per field-type class the guard samples and per decline route (`Sample` → null → `TryChange` skips, PooledVisitorCleanupTests.cs:231); mutation used by the fix: drop SqlQueryFindVisitor `_findFunc = null!`. Secondary: P3 delta for the body's "a pool added later is covered automatically" — — — preventable: yes
- **NIT001** (one-line method chains, lines 36, 55, 60, 67, 68, 94, 161, 167, 173, 202) — GAP-08 — plan-less branch still bound by definition-of-done.md:11 (run test-diff-sweep.ps1 before pushing Tests/ edits); CI Layout sweep is continue-on-error so it stayed green. Secondary: GAP-07 — G-01 — preventable: yes

## Aggregate

No dominant class (GAP-05 ×1, GAP-08 ×1). Shared root: plan-less multi-file branch opened as a PR without the definition-of-done exit checks (:11 sweep, :31 cold code-reviewer pass).

## Recommended durable fixes

1. docs/testing.md, *silently guards nothing* list (near :863 / :876): enumerating guards (reflection over types/fields/pools) must not silently skip a member type — fail or name an exclusion with a reason; record one red mutation per member-type class (value, reference, collection, delegate); a "covered automatically" claim needs those mutations. Cross-link authoring-analyzers.md:302. Cite #6586 SUG001.
2. linq2db .github/workflows/build.yml:246 + definition-of-done.md:28: make Layout sweep fail (or comment on the PR) for chains / nestedChains on added Tests/ lines; the non-blocking annotation has not stopped recurrences (7th+).

## Corpus trace

- SUG001 · rule: testing.md:863 (skip routes each get a case), :876 (ObjectPool cleanup checks), authoring-analyzers.md:302 · why not fired: no plan P8; :863 worded for provider/scope invariants; :302 lives in an analyzer doc · correction: fix 1 · recurs: plans/issue-cli-impersonation-scope/gaps.md:76 MIN012
- NIT001 · rule: testing.md:701 rule 1, definition-of-done.md:11, tools/chain-split · why not fired: :11 self-policed on plan-less branches; CI job continue-on-error · correction: fix 2 · recurs: feature-tph-fix-descriptor-publication/gaps.md:21, issue-6303-fix-interceptor-cache-key/gaps.md:79, feature-1475-pivot-unpivot/gaps.md:132, #6577 NIT001, #6444

## Round 2 — reviewed HEAD d54b02659 (fixed in 0541a3c16 + a228c7209)

No plan on the branch; attribution is against the blocks a Tier M plan would have carried. OOS001 is the out-of-scope observation promoted and fixed in this round.

- **MIN001** (guard still skipped fields it could not sample: interface, non-primitive struct, some Nullable<T>, single-member enum, unfillable readonly collection, generic pool holder rejecting object) — GAP-05 — needed a P8 TO-n that makes every decline route fail and runs once, with one recorded red mutation per route; routes at a20c13335: `if (!TryChange(...)) continue;`, `Sample` → null for abstract/interface, readonly collection with failed `TryAddItem`, enum `FirstOrDefault` → null, non-primitive `Nullable` → null, generic close `catch (ArgumentException) { continue; }`; round 1's TO covered only the delegate `Sample` → null route; proving mutation: drop MovingOuterPredicateVisitor.Cleanup's `_predicate`/`_currentSources` resets. Secondary GAP-06-shape: testing.md:922 existed when a20c13335 was written — — — preventable: yes
- **MIN002** (stale/overclaiming PR body: `_correcting`/`_currentSetOperator` headline, `HasSelectQuery`/`_isOr` called leaks, "every static pool … covered automatically", "4 of 20") — GAP-02 — needed a P1 where each named leak has a read-after-reset proof and a P3 delta per set claim; the headline went stale when #6158 merged (~5 h after the PR opened) and 1a7e81f0c brought it in. Secondary GAP-08: definition-of-done.md:34 not walked on the d54b02659 push (no G-id on a plan-less branch) — — — preventable: partly
- **OOS001** (guard covered only QueryElementVisitor pools; widened to all 49 linq2db ObjectPool<T> it found SelectQuery.Cleanup (QueryPool) keeping 10 fields + SqlSelectClause.OptimizeDistinct, and FinalizeExpressionVisitor._constructRun) — GAP-03 — needed a P7 row listing the pool domain by mechanism (`ObjectPool<>` field type: 59 hits in 32 files), not by the base type the bug was seen on; the `QueryElementVisitor` filter is itself a decline route (see MIN001) — — — preventable: yes

## Aggregate (round 2)

All 3 trace to blocks a Tier M plan would have required (P8, P1/P3, P7). MIN001 and OOS001 share one root: the guard's domain (which pools) and its decline routes (which fields) were both drawn from the case at hand, not from the mechanism. Second round in a row of the same class on this PR, and the round-1 rule (testing.md:922, agents 0478a73) was already in place when the round-1 fix was written: the correction targets the rule's wording, not its existence.

## Recommended durable fixes (round 2)

1. docs/testing.md:922, merged with the decline-route sub-bullet at :907: derive an enumerating guard's domain from the mechanism (field type `ObjectPool<>`), not the subject's base type; every decline branch (set filter, generic close, sampler, change, fill) adds a named failure or sits on a named exemption with a reason; replace the closed "value, reference, collection, delegate" list with "the kinds that reach the decline branches when the guard runs once with every branch failing"; do/don't from a228c7209 (`if (!TryChange(...)) continue;` vs `stale.Add($"{name}: cannot sample {type}")`).
2. docs/review-rubric/rubric-tests.md (no enumerating-guard line today): in a reflection guard, a `continue` / `return null` / swallowed `catch` in a filter, closer or sampler is a finding unless it records a failure or a named exemption.
3. docs/pr-and-push.md:66 and docs/definition-of-done.md:34: a master merge that changes a member the body's Problem names triggers a re-check, on the merged tree, of each defect the body names; a body's list of defects is checked member by member (each named field shown read before it is overwritten).

## Continuity with round 1

- Round-1 fix 1 landed (agents 0478a73, testing.md:922) 2 h 12 min before a20c13335 and did not stop MIN001: it named one decline route and closed the kind list at four, so adding delegates met it word for word.
- Round-1 fix 2 landed (build.yml `-FailOn chains,…`); NIT001's class did not recur.
- Round-1 SUG001's secondary (body "covered automatically") had no durable fix and recurred inside MIN002.

## Corpus trace (round 2)

- MIN001 · rule: docs/testing.md:922 (0478a73), :907 · why not fired: :922 names one route and a closed four-kind list; :907's route wording sits under another bullet; no plan TO-n; no rubric line for a cold read · correction: fixes 1, 2 · recurs: this file round 1 SUG001; plans/issue-cli-impersonation-scope/gaps.md:118 MIN012; plans/issue-5788-server-side-only-contract-analyzers/gaps.md:79 MIN002
- MIN002 · rule: docs/definition-of-done.md:34 (11e1c80), docs/pr-and-push.md:66 (4b704f7) · why not fired: :34 has no G-id on a plan-less branch; :66 fires only on TFM/test-count changes · correction: fix 3 · recurs: round-1 SUG001 secondary; #6615, #6003
- OOS001 · rule: skills/work-plan/SKILL.md:108, docs/testing.md:908 · why not fired: no plan, no scout; :108 worded for `is A or B` / `case` in Source/, not a test's reflection filter · correction: fix 1 · recurs: #6448-era SUG004/SUG005 cited at testing.md:908
