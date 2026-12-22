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

## Round 3 — reviewed HEAD 3ebba1e91 (fixed in 2df00ccac)

No plan on the branch; attribution is against the blocks a Tier M plan would have carried. Commits under review: 0541a3c16, a228c7209.

- **MIN003** (guard silently skipped a settable reference field that is non-null on a fresh instance: SqlWhereClause.SearchCondition, SqlHavingClause.SearchCondition) — GAP-05 — needed a P8 TO-n stating the guard's invariant as accounting (every enumerated field yields a check or sits on a named exemption), proven red by dropping SqlWhereClause.Cleanup's `Predicates.Clear()`; a228c7209 closed the `if (!TryChange(...)) continue;` route that round 2's MIN001 named only under `if (freshValue == null || field.FieldType.IsValueType)` (PooledVisitorCleanupTests.cs:218 at a228c7209), so every other field still reached the bare `continue`; the carve-out rested on a comment from d0a892927 (:297-298, such fields are "constructed with it … not walk state"). Secondary GAP-06-shape: the named-exclusion rule (testing.md, 0478a73) was in place two weeks earlier — — — preventable: yes
- **MIN004** (TryAddItem returned true when the invoked Push/Add added nothing, so the sample equalled a reset field: SharedSubtreeVisitor._bindings) — GAP-05 — needed a P8 TO-n requiring every perturbation to be visible before the reset runs; this is a false success, not a decline: a check was registered, and `SameAsFresh(null, <empty collection>)` is true with or without the reset; `ParameterBindings.Push(list, list)` returns true for two empty lists; the readonly-collection caller already tested `Count(usedValue) > before` (:194 at a228c7209), the TryChange caller (:323) did not; the pool entered the guard's domain only with a228c7209's widening — — — preventable: partly (one mutation per decline route would not reach a route that reports success)
- **NIT002** (SqlWhereClause.Cleanup / SqlHavingClause.Cleanup kept SearchCondition.IsOr on the pooled scratch query; no query known to break) — GAP-03 — needed a P7 row listing every mutable member of every object SelectQuery.Cleanup reaches, clauses and their SqlSearchCondition included; 0541a3c16 reset SelectQuery's own fields and SqlSelectClause.OptimizeDistinct, stopped one level above SqlSearchCondition, and its message claims "A returned instance now equals a fresh one". Secondary GAP-05: the guard that should have refuted that claim had the MIN003 hole — — — preventable: yes

## Aggregate (round 3)

All 3 trace to blocks a Tier M plan would have required (P8 ×2, P7 ×1). Dominant class GAP-05, third round in a row on the same guard. Each round closed the routes its finding named; none made the guard prove that it had covered every field. 2df00ccac makes it prove that: a field that adds no check fails as "not checked" (catches MIN003 directly, and NIT002 through it), and every check has to fail before the reset runs (catches MIN004).

Why the earlier rules did not prevent it:

- **Round 1's rule (0478a73) was in place and was not followed for MIN003.** It already said an unsupported kind fails or sits on a named exclusion list with a reason. The carve-out was an unnamed exclusion, justified only by a code comment. The rule's closed list ("value, reference, collection, delegate") made "reference" look covered, because reference fields that start null were sampled.
- **Round 2's rule (d1b976f, 2026-12-18 00:20) landed 34 minutes after a228c7209 was committed (2026-12-17 23:46).** It could not have guided that commit, and no guard edit was committed between it and 3ebba1e91. For MIN003 it is untested, not failed: its text covers the route exactly.
- **Round 2 did not apply its own rule to the fix it recorded.** Its ledger cites a228c7209 as the "do" example, and testing.md:924 quotes that commit's `stale.Add($"{name}: cannot sample {type}")` without the condition that still skipped fields. By reading, the step the rule asks for (run once with every decline branch failing) would have listed both SearchCondition fields. No record shows it was run.
- **Neither round's enumerating-guard rule covers MIN004.** Both are about declining to check; MIN004 checked and could not fail. The nearest rule, testing.md:920 (c29ddc5, 2026-11-07: use an input the leaked state answers differently), was in place, but it is worded for a follow-up query, not a guard's sample.

Not established: whether a cold code-reviewer pass (definition-of-done.md:31) ran on a228c7209 before its push, and which mutations were run on it beyond the `_predicate` / `_currentSources` one its message names.

## Recommended durable fixes (round 3)

The durable fix is the mechanism in the guard, not another rule. One existing rule needs a correction, because its wording misses MIN004 and its example quotes the defective fix. No new rule, and no change to rubric-tests.md, pr-and-push.md or definition-of-done.md.

1. docs/testing.md:924 — replace the list of decline branches with the two invariants the guard enforces itself, so the bullet gets shorter: (a) accounting at the one loop over members: compare the check count before and after each member, and fail any member that added none unless it is on a named exemption list; (b) run every check once before the cleanup call and require each to report stale. Replace the `stale.Add(… cannot sample …)` example with the 2df00ccac loop (`if (checks.Count == before) checks.Add(… "not checked")`), and cite MIN003 and MIN004.

## Continuity with rounds 1 and 2

- All three round-2 fixes landed in agents d1b976f: testing.md:922-926, rubric-tests.md:70, pr-and-push.md:68 with definition-of-done.md:34. All were absent when 0541a3c16 and a228c7209 were written.
- Round 2's rubric line was in place for this review. Whether it prompted MIN003 / MIN004 is not established.
- Round 2's OOS001 fix (domain from the mechanism) brought the SelectQuery pool and the expression-visitor pools into the guard, which is how the real fields behind MIN003 and MIN004 became reachable. The wider domain met sampler code written for the narrower one.
- The set claims recur for a third round: SUG001 "covered automatically", MIN002 "every static pool", now a228c7209's "skips no field" and "The one exemption is ExpressionVisitorBase._baseVisit". With the accounting, the test checks the field claim itself.
- NIT001's class did not recur among this round's findings.

## Corpus trace (round 3)

- MIN003 · rule: docs/testing.md:922-924 (0478a73, reworded in d1b976f) · why not fired: the 0478a73 form was present, but a code comment from d0a892927 declared these fields "not walk state" and its closed kind list read as met; the d1b976f form landed after the commit, and its example quotes the defective fix · correction: fix 1 · recurs: this file round 1 SUG001, round 2 MIN001; plans/issue-cli-impersonation-scope/gaps.md:118 MIN012
- MIN004 · rule: docs/testing.md:920 (c29ddc5) in spirit; none for a guard's sample that never differs from the reset state · why not fired: :920 is worded for a follow-up query after a failure; :922-924 and rubric-tests.md:70 cover declines only · correction: fix 1, part (b) · recurs: the vacuous-check class in plans/feature-net11-support/gaps.md:11 MIN010 and plans/signalr-redesign/gaps.md:97 MIN019; new on this PR
- NIT002 · rule: docs/testing.md:923 (derive the domain from the mechanism, d1b976f) for the set of pools; none for how deep a product Cleanup must reach · why not fired: it landed after 0541a3c16, and the guard meant to enumerate nested state skipped SearchCondition · correction: none beyond 2df00ccac, since the guard now walks into SearchCondition and checks IsOr · recurs: this file round 2 OOS001
