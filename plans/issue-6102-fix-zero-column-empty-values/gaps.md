# Gap ledger — issue/6102-fix-zero-column-empty-values (PR #6441)

No work plan on this branch (external contributor). Attribution names the block a plan would have carried.

## Round 1 — reviewed HEAD 08cb11444ec0b866cec691f832540aa0e8f46bf8

- **SUG001** (exclusions + gate variant) — GAP-07 — absent P8 TO-n provider scope for the three #6102 tests: widen to bare [DataSources], measure each exclusion, pick the ThrowsRequiresCorrelatedSubquery variant per query shape; the copied list at EnumerableSourceTests.cs:1068-1123 is the sibling-without-measured-reason case testing.md rejects (copy sources EmptyValues :772, EmptyValuesWithTypeSpecificUsage :792, EmptySubQuery :838, all bare); secondary GAP-05, CI ran build only — G-01 — preventable: partly (the class was preventable; the per-provider outcomes — DB2 count 0 #6548, native Access every count, ClickHouse non-simple gate — needed a run)
- **SUG001-fold** (AssertQuery) — GAP-01 — testing.md Test layout rule 3 names a hand-duplicated AreEqual, not a hand-computed row count (result.Length.ShouldBe(Person.Count() * count)); no rule covers this shape — — — preventable: no
- **OOS-6548** (DB2 empty source without FROM) — not-a-gap — out-of-plan-scope: pre-existing on master; a P7 out-of-scope row for DB2SqlBuilderBase (no FakeTable / BuildEmptyValuesFrom override) would have recorded the deferral — — — preventable: n/a

### Aggregate

1 of 2 findings is a gap; both trace to blocks a Tier S/M plan would have required (P8 provider scope, P7 deferral row). Single cause: the new tests copied the fixture's bare exclusion lists and the adjacent test's gate variant, and no test run measured them.

### Recommended durable fixes (not applied)

1. testing.md (ThrowsRequiresCorrelatedSubquery variant rule): key the variant on the operator, not its position — correlated Any/All → simple: true; a correlated Count / scalar aggregate → default, in a Where filter as well as a projection.
2. testing.md Test layout rule 3: a hand-computed expected row count is the same duplication; use AssertQuery(query). Scalar roots stay exempt.
3. .github/copilot-instructions.md (narrowed-set rule): a sibling's exclusion list with no reason line is not a reason for a new test.

Applied on the branch instead of posted: commit a7f30c46d (narrowed lists to AllNativeAccess + DB2, non-simple gate on the Count test, AssertQuery).
