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
