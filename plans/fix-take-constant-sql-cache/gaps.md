# Gap ledger — PR #6033 (fix/take-constant-sql-cache)

## Round 1 — reviewed HEAD 0902c16e4352200dfc0ae9723476850c675c583f

No plan on the branch; each row names the block that would have carried the finding.

- **BLK001** (tests read QueryInfo.Context, dead since #5673) — GAP-08 — merge 0902c16e4 brought #5673 into both edited files plus QueryInfo.cs / DataConnection.QueryRunner.cs that the tests observe; no G-01 re-run; DoD:28 keys only on the branch's test files, which #5673 did not touch; secondary GAP-05: null/same-instance arms lack a non-null guard so they pass vacuously — G-01 — preventable: yes
- **MIN001** (comment cites removed ConvertSkipTake) — GAP-10 — ConvertSkipTake existed when 2e36cb223 wrote the comment; #5673 removed it later; plain-text comment, no cref, no build catches it — — — preventable: partly
- **SUG001** (PR body describes the pre-#5673 pipeline) — GAP-08 — DoD:29 body refresh not walked after the merge push; no A-n to hang it on without a plan — — — preventable: partly

## Aggregate
2 of 3 trace to blocks a Tier M plan would require (G-01 re-run after an E-n-touching commit; body refresh after a base change); 1 honest GAP-10. Shared cause: merging #5673's render-pipeline rewrite into a branch written against the old pipeline, pushed without re-running anything.

## Recommended durable fixes
1. definition-of-done.md:28 — trigger the merged-tree re-run when master touches any file the branch changes, or a file declaring a member the branch's tests read; then re-walk item 29 against the body.
2. pr-and-push.md:292 — the both-sides-touched check adds: run the branch's tests covering the intersected files; Grep the branch's added lines and PR body for members master deleted since the merge-base.
3. testing.md:1076 — a ShouldBeSameAs over two reads of a nullable cached slot passes when both are null: assert ShouldNotBeNull first; a "renders per execution" arm needs a positive control, not a bare null.

## Corpus trace
- BLK001 — DoD:28 / pr-and-push.md:292 / testing.md:1076 did not fire (test-file-only trigger; build-only check; no non-null guard). Recurs: plans/issue-5797-fix-zoned-difference/gaps.md:23, plans/feature-access-libred/gaps.md:12.
- MIN001 — pr-and-push.md:30 binds the deleting author, not the merging branch.
- SUG001 — DoD:29 is written around follow-up commits and A-n; a merge-only push prompts nobody.

## Continuity
First round on this branch.

## Round 3 — reviewed HEAD 91d4f7b10f

Posted as review 6499103678, CHANGES_REQUESTED. No plan on the branch; each row names the block that would have carried the finding.

- **BLK002** (cached First/Single misses NULL-stored values) — GAP-02 — needed a `P4` row "with the forced per-execution render gone, no other part of the statement depends on a parameter value", probed with a value that binds NULL. The PR body asserted it instead ("so the text cannot change between executions"), and that reasoning covers only the TAKE/SKIP node. The lead was seen: 6d28499942 (2026-10-17) says the `Single()` queries are now cached with the generic Binary comparison and concludes "the results are the same" from that one test, then disables the YDB baseline; #6202 records "the mechanism was not traced". Second class GAP-05: every new test varies the count, none varies a compared value — — — preventable: partly
- **SUG002** (PR body says the generated SQL does not change) — GAP-08 — the `G-02` result never reached the body (`definition-of-done.md:34`). The "879 byte-identical" sentence dates from the PR's opening (2026-10-12) and its provider set is not stated. The 2026-12-20 review named the two modified YDB files; the body was edited on 2026-12-22 for round 1's SUG001 and kept the sentence. Its "cannot change" half is BLK002's GAP-02 — G-02 — preventable: yes
- **SUG003** (hints test on SQL Server only) — GAP-05 — needed a `P8` `TO-n` whose `providers:` scope is every provider that lists `TakeHints.Percent`, Access included. The comment from 6db91b7e92 gives availability as the reason, but LibRed "needs no driver install and no container" (`Build/Azure/pipelines/templates/test-matrix.yml:516`) and CI has Access legs. Second class GAP-07: `testing.md:694` — G-01 — preventable: yes

### Aggregate

3 of 3 findings trace to blocks a Tier M plan would have required (`P4`, `P9`/`G-02`, `P8`). The classes are flat, but BLK002 and SUG002 share one cause: a fact proved for the TAKE/SKIP node was stated for the whole statement. The single change that helps most is a `P4` row listing what the per-execution render did for the rest of the statement. It would have raised BLK002's class and removed the false half of SUG002. BLK002 is `partly` because the row must also think of a non-nullable CLR type that binds NULL.

### Recommended durable fixes

- GAP-02 × 1 → `rules/engine-edits.md` (binds branches without a plan) — an edit that lets a command be reused also removes its per-run render. List what that render did for the rest of the statement, and run each twice with the parameter going between a value and NULL, including non-nullable CLR types that bind NULL (`[MapValue(null)]`, a `ValueConverter` returning null).
- GAP-08 × 1 → `definition-of-done.md:34` — a body sentence about baselines names its provider set and lists every modified existing file on the CI baselines branch. It is re-checked on any body edit, not only the sentence a finding named.
- GAP-05 × 1 → `testing.md:694` — "cannot be run here" is not a reason to narrow: widen the attribute and let the CI leg run it. `test-diff-sweep.ps1:784` can flag that wording, since any `//` line above the attribute now passes.

### Corpus trace

- BLK002 · rule: `work-plan/SKILL.md:126`, `definition-of-done.md:34` (relaxed routing condition) · why it did not fire: the first is keyed on building a new node in an optimizer pass; the second names a shared builder and was added 2026-12-11, two months after the change · correction: `rules/engine-edits.md`, fix 1 · recurs: none found in the ledgers searched
- SUG002 · rule: `definition-of-done.md:34` ("every other factual claim in the body") · why it did not fire: the body was refreshed only for the parts SUG001 named, and the 2026-12-20 pass listed the YDB files without comparing them to the body; `verify-review/SKILL.md` has no such step · correction: `definition-of-done.md:34`, fix 2 · recurs: round 1 SUG001 here; `issue-5922-remove-mapmember-shadows/gaps.md:31`
- SUG003 · rule: `testing.md:694` (a reason must be a measured failure) · why it did not fire: the author added a reason line, so the form was met and the sweep passes any comment; the rule never says availability is not a reason · correction: `testing.md:694` and the sweep, fix 3 · recurs: `feature-between-bound-descriptor/gaps.md:10`, `issue-5955-clickhouse-datetime64-coercion/gaps.md:42`

### Continuity

- Round 1's three findings are closed: BLK001 and MIN001 fixed, SUG001 answered by the 2026-12-22 body edit. SUG002 is the same gate missing again on the same body.
- Round 1's three recommendations landed: `definition-of-done.md:32`, `pr-and-push.md:385`, `testing.md:1293`. None targets this round's causes.
- Round 2 (verification posted 2026-12-20, same HEAD) has no ledger section. It stated it did not re-check the whole PR. It attributed the YDB NULL check to #6202 and called the baselines "nothing unusual". It also ran the `TakeSkipTests` rows on Access.Ace.OleDb and edited comments in that file (0892c35f5f), but left the "cannot be run here" comment.
- "Already wrong on master for `ToList()`" was the ground for treating #6202 as not caused by this PR. The same is true of BLK002, where the PR still turned correct queries wrong.
- Not established: whether #6202 and BLK002 go through the same code path. Both appear when the per-execution render is gone, but #6202 does not explain why YDB differs from SQLite.
