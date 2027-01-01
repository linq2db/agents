# Gap ledger — PR #6766 (issue/6734-fix-cte-field-mapping), no plan

## Round 1 — reviewed HEAD 54055a24caeee8281058dfa90d61a083d842449a (2026-12-31, review 6579791014)

The branch has no plan and no recorded gate results, so every row names the block that would have carried the finding.

### Attribution

- **SUG001** (key column twice in the CTE after `LoadWith` plus an operator, key on a base class) — GAP-02 — absent `P4` row for `FindColumnField`: which reads of one body column does it not recognize. Second class GAP-05: no test crosses `LoadWith`, an operator and a base-class key — — — preventable: partly
- **SUG002** (`KeyedQuery` left out of `CollectionOverLeftJoinedCte`) — GAP-07 — `testing.md` → *The rule covers every axis of a test*; the arm was dropped from `[Values]` instead of gated. Second class GAP-05 — G-01 — preventable: yes
- **NIT001** (comment lacks the reason for the plain-column guard) — GAP-10 — comment wording; no plan block carries which reason a comment states — — — preventable: no

### Corpus trace

- SUG001: `work-plan.md` `P4` asks what else fits a phrase, not what should match and does not. No plan was written, so no row was owed.
- SUG002: `testing.md` had the rule for every axis, but no form for an arm that throws on every provider, and `test-diff-sweep.ps1` did not read `[Values]`. Second occurrence: `plans/fix-6541-distinct-eager-key/gaps.md` MIN001.
- NIT001: nothing in the corpus would have prevented it.

### Applied

- `docs/testing.md`: the `[ThrowsWhen]` form for an arm that throws on every provider (SUG002).
- `scripts/test-diff-sweep.ps1`: the `issueCitedValues` category (SUG002).
