---
area: TESTS-LINQ
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# TESTS-LINQ -- GitHub themes

## Open themes
- **Query-cache and row-order dependence in tests** -- tests that assume process-wide query-cache state or a row order the provider does not guarantee. Still open: #6673 (PivotDynamicTests.CompiledPivotOverAValueSetItHolds fails when another parallel test calls Query.ClearCaches(); the test lacks [QueryCacheTest]), with the draft #6681 that runs the query-cache-dependent tests in the exclusive lane; #6708 (GroupByTests.Simple14 compares nested lists by position but its Parent query has no ORDER BY; it failed in all four SAP HANA contexts of the test-all run of #6697). Resolved within this theme: #6620 (merged 2026-12-08) fixed a DataParameter name flip in ParameterTests.DataParameterNullNameAndExplicitNameMixed, where the query cache reused another test's query; #6702 proposed [QueryCacheTest] on the remaining query-cache-dependent tests and closed unmerged.

- **Regression tests for expression-translation bugs** -- targeted regression tests for reported translation issues. Tests often stay in draft until the related code fix lands. Still open as drafts: #5308 (regression tests for several issues, among them #5303 and #5296) and #5293 (tests for #5267). #6685 (draft) adds DML and comparison tests over an outer-joined CTE, a follow-up to #6510. Drafts closed without merge and merged tests are listed under Resolved themes.
- **Set operations over a (T?)null branch (open part)** -- Union, Intersect and Except where one branch is a null (T?)null projection and the other an optional object. Still open: #6183 (Union, Intersect and Except return wrong rows for a query-written null test against a (T?)null branch) and #6187 (reading a member of the optional object after Union or Intersect with a null branch throws; follow-up to #6156 and #6159).
- **Gate hygiene in Tests/Linq** -- [ActiveIssue] gates that outlive their fix or fail on some hosts. Still open: #6331 (the gate on InheritanceTests.TestSubTreeSelectionWithoutDefaultDiscriminator pins one discriminator value in its expected message, but which unmapped value is hit first depends on the row order the provider returns; updated 2026-11-14). Only one open item; kept as a theme because the gate-removal pattern recurs (see Resolved themes).

## Resolved themes
- **Gate hygiene (resolved part)** -- #6296 removed the stale Access #6203 gates from two ORDER BY predicate tests (merged 2026-11-11). #6164 (SQLite #2107 DateTimeRoundtrip_*Utc gates fail on non-UTC hosts) closed 2026-11-24. #6596 gated OuterJoinedSiblingProjectionOverValues on Access for #6534 (merged 2026-12-07); #6613 reverted that gate the same day (merged 2026-12-07), because #6597 fixed the test on Access.
- **Test-suite stability (11 items)** -- gate and flake hygiene in the LINQ test suite. #5641 removed the [NonParallelizable] markers and their justifying comments across the test suite (merged 2026-06-21). #5912 fixed a flaky test, ParameterReuse_ImpureExpression_CostDoesNotGrowPerBuild, in Tests/Linq/Linq/JoinTests.cs (merged 2026-09-12). #5908 stopped executing the 101-join JoinTests.StackOverflow test (merged 2026-09-12). #6015 removed [ActiveIssue] gates that the test-all run reported as gate-too-wide, because the gated tests now pass (merged 2026-10-10). #6097 rewrote Issue4199Test1/2 to the issue's repro and dropped the gate; the old tests queried a table that does not exist and never reproduced #4199. Closes #4199 (merged 2026-10-21). #6135 gated the four DataContextTests.TestNullConfiguration_* tests on SQLite.Classic (merged 2026-10-29). #6048 gated the PostgreSQL remote Issue5972_UInt64 case to runs that write baselines (merged 2026-10-15). #6160 removed redundant PreLoadSQLite_BaseDirectory assignments (merged 2026-10-28; issue #5906 closed). #6632 kept the CancelCommandInterceptor tests' command running until it is cancelled, fixing "Command wasn't cancelled" on the Lin c_PostgreSQL2 leg (merged 2026-12-08). #6633 made [NonParallelizable] tests start only after every CreateDatabase case of the run has finished (merged 2026-12-12). #6657 cut the DB2 provider-specific bulk copy test from 100 001 to 10 001 rows, fixing the transaction-log-full failure (merged 2026-12-15).
- **Regression tests for translation bugs (resolved part)** -- #6060 added the Union regression test over columns that share a value converter class (merged 2026-10-16) for #6052; the defect itself was fixed by #5978 (6.5.1). #6104 locked client-side evaluation of a captured collection's Count (merged 2026-10-22; regression tests for #5557). Closed without merge: #5508 (for #5125), #5524 (for #5441), #5391 (for #5390) and #5345 (for #5340).
- **Set operations over a (T?)null branch (fixed part)** -- #6156 (closed 2026-11-10) reported Union and Intersect of an optional object against a (T?)null branch throwing "Could not decide which ..."; the null-branch fix is #6159 (merged 2026-11-10).
- **Test layout (Issue<N> fixtures)** -- #6463 retired the legacy Issue test layout: tests moved out of Tests/Linq/UserTests/IssueTests.cs and the catch-all Tests/Linq/Linq/IssueTests.cs into the feature fixtures that own the behaviour, and Issue-named tests and types were renamed for what they check (merged 2026-11-27).

## Active discussions
None.

## Stats
- Open issues: 2 (index-derived: area TESTS-LINQ tag)
- Closed issues: 0
- Open PRs: 7 (#3991 draft, #4392 draft, #5293 draft, #5308 draft, #6681 draft, #6685 draft, #6708)
- Total PRs: 134 (83 merged, 44 closed unmerged, 7 open)
- Discussions: 0
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries scanned: 6543 (3442 issues + 2805 PRs + 296 discussions), filtered by area tag, Tests/Linq linked_files and title or summary keywords
- Themes extracted: 9 (4 open, 5 resolved)
- Refresh 2026-12-18 (window from 2026-12-06): Corrected #6296 (merged 2026-11-11) and #6164 (closed 2026-11-24); moved both and #6596/#6613 into a resolved gate-hygiene part; added open theme Query-cache and row-order dependence in tests (6673, 6681, 6708, 6620, 6702); placed 6685 in the regression theme; added 6632, 6633, 6657 to test-suite stability; all 11 delta items placed.

</details>
