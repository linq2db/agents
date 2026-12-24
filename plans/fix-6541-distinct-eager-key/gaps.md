# Gap ledger — PR #6550 (fix/6541-distinct-eager-key), no plan

## Round 1 — reviewed HEAD adcf103214520055aaf12a8fb1999a2bd6f1fe9f (2026-12-24, review 6500917009)

The branch has no plan and no recorded gate results, so every row is attributed against the block that would have carried it.

### Attribution

- **BLK001** (`IsReferenceTo` stops at the DISTINCT sub-query) — GAP-08 — the reader and its test reached master in aab4588076 (#6343, 12-13), after the last source commit c378e47f92 (12-02); the merge adcf103214 (12-14) brought them in, and no Tests leg ran on the merged head. `definition-of-done.md:32` applied but asked only for the branch's own tests — G-01 — preventable: partly
- **MAJ001** (DISTINCT ON treated as DISTINCT) — GAP-02 — absent `P4` row "what else sets `Select.IsDistinct`": `DistinctByBuilder` sets it together with `DistinctOn`, and `SetOperationBuilder` sets it too. Second class GAP-05: no `TO-n` for `DistinctBy` with `LoadWith` — — — preventable: yes
- **MAJ002** (plain column read through `FirstOrDefault()`) — GAP-02 — absent `P4` row "which computed values translate to a plain field": `IsComputedDistinctValue` decides by "the underlying SQL is not a `SqlField`", and a correlated `FirstOrDefault()` over a column ends in one — — — preventable: partly
- **MIN001** (tests leave a strategy out because of closed issues) — GAP-07 — the failing arm was dropped from the `Strategies` list instead of gated, so nothing went red when the fix arrived — — — preventable: partly
- **MIN002** (`[ActiveIssue]` without a number) — GAP-07 — `testing.md` → a gate references an issue that outlives the PR — — — preventable: yes
- **MIN003** (four `ShouldAllBe` checks pass on an empty array) — GAP-05 — needed a `TO-n` that names what proves the assertion fired; the exact rule was only in `test-review-checklist.md:127` — — — preventable: yes
- **MIN004** (PR body differs from the code and the baselines) — GAP-08 — the PR-body item of `definition-of-done.md` was not walked after the later pushes — — — preventable: yes
- **SUG001** (align with `RowSetBoundCallMaterializer`) — GAP-10 — that type reached master on 12-18 (#6577), after the last commit here — — — preventable: no
- **SUG002** (own test tables instead of the common models) — GAP-07 — `testing.md` → *Test layout*; the sweep reports them under `localModels`, no record that it was run — G-01 — preventable: yes
- **SUG003** (fixed shapes without a test) — GAP-05 — needed one `TO-n` per member of the "computed value" set; a mutation that disables the scalar-row path survives — — — preventable: partly
- **NIT001** (comments promise more than the code does) — GAP-10 — no design block carries this — — — preventable: no
- **NIT002** (repeated condition next to its helper) — GAP-08 — no record of a read of the diff — G-09 — preventable: partly
- **NIT003** (one-line chains inside a projection) — GAP-07 — `test-diff-sweep.ps1` skips a chain nested in the lambda of a line that starts with `.` — G-01 — preventable: partly

### Aggregate

8 of 13 findings trace to blocks a Tier M plan would have required: 2 to `P4`, 2 to `P8`, 4 to the conventions embedded at step 4. 3 trace to checks not run or not recorded, 2 to nothing a plan carries. Both majors are GAP-02, and one `P4` search on the two facts the fix keys on (who sets `Select.IsDistinct`, what counts as a plain column) covers them. The blocker is a separate case: master moved under a finished branch.

### Durable fixes

Applied with this ledger:

- `rules/engine-edits.md` — three engine facts: the other writers of `Select.IsDistinct`; a `SqlField` under a column can come from a correlated sub-query; a context that answers `Traverse` with its own path stops walks through `PassThroughContext` (BLK001, MAJ001, MAJ002).
- `docs/definition-of-done.md` — the whole `Tests/Linq` on SQLite.MS after a master merge when a shared builder context changed (BLK001).
- `docs/testing.md` — `ShouldAllBe` named next to the per-row loop (MIN003).

Not applied: detectors for a chain nested in a continuation line's lambda (NIT003) and for an `[ActiveIssue]` without a number (MIN002) in `scripts/test-diff-sweep.ps1`, and a look-up of issues cited in test comments in `scripts/gates-fixed-on-base.ps1` (MIN001).

### Found after the review

- #6550 and #6581 don't work together although git reports no conflict: `CollectListedValues` walks into a `SqlErrorExpression`, which #6581 lets through. Only running both PRs' tests on the merged tree showed it. Stacking was suggested in the PR.
