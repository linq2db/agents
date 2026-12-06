---
area: GLOBAL
kind: decision
sources: [git]
confidence: medium
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# Retire Issue<N> test fixtures and names

## Context
Regression tests lived in `Tests/Linq/UserTests/Issue<N>Tests.cs` and catch-all `IssueTests.cs`, with Issue-named tests, entity types and tables.

## Decision
Commit `b235fd269` (#6463) dissolved the UserTests fixtures (about 5 to 38 per feature area) into the feature fixtures that own the behaviour, renamed Issue-named tests and types for what they check, and cites each issue in `[Test(Description = "<issue url>")]`. `#region Issue NNNN` blocks were removed, and the catch-all `IssueTests.cs` and `Issue1438Tests.cs` were deleted.

## Why
The commit body states the mechanics (bodies moved verbatim, SQL changes only through renamed identifiers) and no separate rationale beyond naming tests for the behaviour they check.

## Consequences
- Renamed entity types carry new table names, kept within 20 characters for Oracle 11 / Firebird < 4 identity DDL.
- Exact duplicates and dead helpers were removed after review.
- Two Informix tests were gated on #6501 because the renames removed an alias clash that previously hid bare keyword aliases.
- Source comments citing renamed tests were updated.

## Sources
- Commit `b235fd269` -- Tests: retire Issue<N> test fixtures and names (#6463) (MaceWindu, 2026-11-27)
