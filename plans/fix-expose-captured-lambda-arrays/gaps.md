# Gap ledger: fix-expose-captured-lambda-arrays

## Round 1 — reviewed HEAD bebf283c2943c73756b6de2abc3ff2a879201615

PR #6564, review 6151951373 (COMMENT). One finding.

### Attribution

- **SUG001** (per-element `TryGetLiteralItems` registration has no cache-HIT test or key-type control, `EnumerableSourceTests.AsQueryable.cs:649`) — GAP-05 — A-3 added a second caller of the shared registration (`RegisterSelectors` at `ExpressionBuilder.QueryBuilder.cs:465`, beside the whole-array caller at `:433`), but its P8 re-derive (TO-17..TO-24) and `class:` line list the element routes in the rebuild direction only (TO-18, TO-20, TO-21, all controlled by "element registration skipped"); SC-13 copied SC-4's MISS half and dropped SC-5's HIT half, so D-2's key proof (TO-5/TO-7 with the raw-array control) was never re-pointed at the new call site; TO-16 (A-1, query-filter `Func`) has the same one-direction shape; repeats critic round 1 objection 7, which the round-5 A-3 delta did not re-apply; second class GAP-08: G-09 read the uncommitted tree before A-1..A-3 and was never re-run — G-09 — preventable: yes

Measured at the reviewed HEAD on SQLite.MS: the proposed `…FreshEqualSelectorHits` test passes, and under the control (element registered by reference instead of through `LambdaArrayKey`) it fails 2 misses vs 1 while TO-17 and TO-18 stay green.

### Aggregate

One finding, GAP-05: an amendment brought a new call site into a value-keyed cache mechanism and re-derived obligations in the MISS direction only. The HIT-plus-raw-value-control template already existed on TO-5/TO-7. Missing rule: a registration reached from several call sites needs that key-type control at each site; a shared helper does not let one site's control vouch for another. Secondary: G-09 recorded `pass` against a pre-amendment tree.

### Recommended durable fixes

- GAP-05 → `agents/plan-critic.md`: new attack vector beside `:57` and `:148` — for a cache value registration (`MarkAsValue`, a custom key type) reached from more than one call site, demand per call site a MISS arm and a HIT arm, each with a mutation at that site (skip the registration; register the raw value by reference).
- GAP-05 → `docs/work-plan.md` P11 (`:341`): an amendment that adds a caller to an existing registration or key helper re-derives the `G-01` controls of the `D-n` that chose the key; new MISS-only rows do not discharge the key's HIT obligations.
- GAP-08 (secondary) → `scripts/work-plan.ps1` G-09 staleness check (`:1216-1257`): a G-09 over an uncommitted tree names the `A-n` set it covered; `-Done` fails when a later `A-n` with Source edit-points exists. Inferred from the check's logic, not observed.

### Corpus trace

- SUG001 · rule: none for the HIT direction per call site (`plan-critic.md:57` covers stale-hit arms per context, `:148` over-strict keys only for comparer edits, `:36` read sites; `testing.md:1159-1175` gives HIT idioms without a per-site requirement) · why it did not fire: the round-5 critic saw only the skip-registration control and recorded the registration sound; E-1's "the one registration both paths share" made the helper read as covered · correction: the plan-critic vector and the work-plan.md P11 clause above · recurs: `plans/issue-6272-fix-projected-enum-compare/gaps.md:88` MIN003 (template on one TO, new site without a copy); G-09 part: `plans/issue-6000-fix-nested-fromsql-cache/gaps.md:7` MAJ001.
