# Gap ledger — PR #6615 (issue/6542-keyed-key-column)

No work plan on this branch. Each row names the block a plan would have carried; tier would have been L (EXPR-TRANS + INTERNAL-API).

## Round 1 — reviewed HEAD 3781d4d19 (review 6305448440, 2026-12-11)

- **DES001** (LoadWith / Select-less chains VALUES → IN; collation-equal children lost, #6635) — GAP-02 — producer of the bucketing key swapped from the VALUES row's parent key to the child's own FK under CLR equality, needed a `P4` disagreeing-input probe (`work-plan.md:100`); the body checked it by SQL census only (`work-plan.md:286`). Second class GAP-01: no `P3` anti-goal kept master's terminal-Select routing — G-02 — preventable: yes
- **DES002** (correlated `AsCte()` body becomes a build error everywhere; one master-working shape breaks) — GAP-01 — no `P1`/`P2` names the change; needed a `P5` "split per AGENTS.md:72" alternative and a master probe of the shapes it breaks — G-08 — preventable: yes
- **BLK001** (own test `Select_KeyedQuery_DistinctByOverFilter` red on PostgreSQL 9.2, #6636) — GAP-08 — `definition-of-done.md:12` binds without a plan; the leg was red in two runs and PostgreSQL 9.2 fell between the body's "run locally" and "left to CI" lists — G-01 — preventable: yes
- **RVW001** (SqlQueryExtensions rollback untested; body claims "tags and extensions") — GAP-05 — a two-member set needs one test per member (`work-plan.md:214`); the mutation that removes `RemoveRange` turns the added test red — G-01 — preventable: yes
- **RVW002** (comment and body: the check "reads the SQL that will run") — GAP-02 — a build-time predicate used as a proxy for the run (`work-plan.md:70`); #6636 is a later rewrite of exactly that kind — — — preventable: partly
- **SUG001** (refusals HasSetOperators, Take/Skip, RightApply/FullApply untested; body claims "each refusal") — GAP-05 — an enumerated set in a decision is an obligation checklist (`work-plan.md:216`); the HasSetOperators blocker (#6653/#6654) surfaced only in review — G-01 — preventable: partly
- **SUG002** (#6538 SQLite wrong result handled by narrowing to two providers) — GAP-07 — `testing.md:646` exists but nothing put it in front of the author; the reason line cites #6538, so the sweep's `hasReason` passes it — — — preventable: yes
- **MIN001** (30+ narrowed sets without a reason; AllSybase contradicts green Sybase runs) — GAP-08 — the CI Layout sweep annotated `narrowedWithoutReason` on 3781d4d19, but `build.yml:264` makes it warning-only — G-01 — preventable: yes

### Aggregate

Flat: GAP-02 ×2, GAP-05 ×2, GAP-08 ×2, GAP-01 ×1, GAP-07 ×1; no GAP-10 primary. Every row maps to a block a Tier L plan requires; BLK001 and MIN001 were also covered by plan-independent definition-of-done gates that were missed. The two design findings share one shape: a ride-along change neither linked issue needs. Three findings (RVW001, RVW002, SUG001) are PR-body sentences quantifying over a set or a pipeline stage, written from intent.

### Corpus trace (proposed corrections, not applied)

1. `docs/definition-of-done.md:34` — a body sentence that quantifies over a set ("each refusal", "tags and extensions", "under every strategy") names one test per member or the untested member with its reason; a sentence naming the stage a check reads cites the pipeline point. (RVW001, SUG001, RVW002; recurs: issue-6303 SUG004, feature-1404 MIN007, feature-1475 SUG201)
2. `docs/definition-of-done.md:34` + `AGENTS.md:72` — when a change relaxes a routing condition or adds a throw in a shared builder, list the newly admitted shapes the linked issues don't need; each stays on master's path, is split out, or gets a master-vs-branch probe with a disagreeing input (eager-load keys: equal under DB collation, unequal in CLR). Tell for AGENTS.md:72: a test of the change that runs outside the originating feature means the fix is separable. (DES001, DES002; recurs: issue-6303)
3. linq2db `.github/workflows/build.yml:264` — add `narrowedWithoutReason` to `-FailOn` (MIN001; sixth recurrence: feature-1404 NIT004, feature-1475, fix-ydb-round-decimal-precision ×2, feature-query-batches). The Layout sweep reads only the PR's added lines, so the ~60 unreasoned master siblings in the same fixture would not fail it.
4. `scripts/test-diff-sweep.ps1` — new category: a narrowed set whose reason line cites an issue number (a wrong-result exclusion that should be `[ActiveIssue(<n>, Configurations = …)]`). (SUG002; recurs: issue-6326 SUG001)
5. `docs/definition-of-done.md:12` — the "run locally" and "left to CI" lists together enumerate every configured provider family; anything else is reported as unrun. (BLK001)

Not determined: whether the author's agent loads the linq2db corpus; whether PostgreSQL 9.2 was in the local "21 providers"; which shape made the CTE error necessary.
