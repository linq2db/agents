# Gap ledger: PR #6736, branch issue/6496-keep-group-order-by

## Round 1 — reviewed HEAD ea2f71b0b

No work plan on the branch. Each row names the block a plan would have needed.

- **MIN001** (test leaves out three databases for a known wrong result) — GAP-07 — needed a P8 line for `docs/testing.md` "A provider that returns a wrong result is gated on its issue, not excluded" — G-01 — preventable: yes
- **SUG-insert-tests** (no INSERT ... SELECT test) — GAP-05 — needed one TO-n per path kind, with a limited and an unlimited insert — G-01 — preventable: yes
- **SUG-eager-tests** (no test for eager-loaded groups and a DefaultIfEmpty() lateral) — GAP-03 — needed a P7 consumer row for eager-loaded collections; second class GAP-05 for the lateral — G-01 — preventable: yes
- **SUG001** (description leaves out eager loading and INSERT ... SELECT) — GAP-03 — same missing P7 row; second class GAP-01 for INSERT ... SELECT — G-10 — preventable: yes
- **SUG002** (described refusals without a test, the Informix one not reproduced) — GAP-05 — needed one TO-n per refusal with the measured message; second class GAP-02 for the exact Informix query — G-01 — preventable: yes
- **igor-NIT001** (comment contradicts the early return for a limited query) — GAP-10 — comment wording, visible only in the finished diff — — — preventable: no

Aggregate: GAP-03 x2, GAP-05 x2, GAP-07 x1, GAP-10 x1. Four findings share one cause: nothing links each changed shape or refusal to its line in the description and its test.

Recommended (both applied with this ledger):
1. `docs/definition-of-done.md`, "The PR body matches the code": add INSERT ... SELECT with and without a limit, a MERGE source and a DefaultIfEmpty() lateral to the shape list; name optimizer visitors in its trigger; each "Behaviour change" line, refusals included, names its test or says "untested" and why.
2. `scripts/test-diff-sweep.ps1`, `issueCitedExclusions`: also report an exclusion whose reason describes a wrong result (lose, lost, wrong, drops, ignores) without an issue number. Measure the noise on `origin/master~300...origin/master` first.
