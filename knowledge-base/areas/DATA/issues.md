---
area: DATA
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# DATA -- GitHub themes

## Open themes

- **BulkCopy timeout and options configuration** -- Where BulkCopy settings are configured and whether they take effect. Live items: #4660 (open, BulkCopyOptions cannot be set once for the whole context) and #6001 (open, BulkCopy timeout falls back to the driver default instead of the documented infinite timeout). Closed items with the same shape: #4341 (closed, UseBulkCopyTimeout helpers do not touch options), #418 (closed 2020-07-30, BulkCopy should honour the connection CommandTimeout, fixed by PR #2383 merged 2020-07-30), #5829 (closed 2026-09-02, MaxParametersForBatch can only lower the limit), and CommandTimeout property changes: PR #1356 (merged 2018-10-25, synchronizes CommandTimeout properties, fixes #1354) and PR #1670 (merged 2019-04-13, changes the behaviour of CommandTimeout properties, fixes #1668). The theme stays open while #4660 and #6001 are open.
- **Concurrent use and thread safety of DataConnection** -- Races and misuse of one DataConnection or DataContext across threads or overlapping calls. Live item: PR #4420 (open, draft) adds a concurrency check that throws when a DataConnection is used on multiple threads or in overlapping calls. Resolved neighbours: #1398 (concurrent Merge gives incorrect data, closed 2018-11-17), PR #2945 (merged 2021-04-17, improves thread-safety by publishing references atomically), PR #4426 (merged 2024-02-17, rare NRE in tracing caused by race conditions). Open because PR #4420 is open.
- **Single open PRs (no theme yet)** -- #6625 (open, fixes #6569) moves the RetryPolicyBase per-execution state into each execution: today a policy instance passed to UseRetryPolicy is shared by every connection made from those options, so executions on other connections reset a retry loop in progress. #6624 (open, fixes #6570) reads DefaultConfiguration, DefaultDataProvider and the DataProviders list from DefaultSettings in the DataConnection static constructor, which runs before a settings object assigned later in code is visible on .NET, so only its connection strings were registered.

## Resolved themes

- **Merge API** -- Multiple bugs and edge cases fixed across versions. Recent: #5476 (Merge API unusable, closed 2026-04-24), #5181 (PGSQL Merge with unused source, closed 2025-11-26, fixed by PR #5205 merged 2025-11-26), #4971 (entity inheritance, closed 2025-06-29, fixed by PR #4983 merged 2025-06-29), #4338 (joins with Merge, closed 2024-07-14), #2843 (invalid SQL for UpdateWhenMatched on PK-only tables, closed 2021-03-02, fixed by PR #2861 merged 2021-03-02).
- **BulkCopy operations** -- Error handling, type mapping, async support, and options scoping. Examples: #4672 (NodaTime Period, closed 2024-10-17), #4461 (CLOB, closed 2024-03-25), #4534 (async cancellation, closed 2024-06-18), #1541 (BulkCopyOptions reused across tables, closed 2019-01-16). KeepIdentity: #1036 (closed 2018-03-26, fixed by PR #1037 merged 2018-03-26, which enables options.KeepIdentity for many providers).
- **InsertWithOutput variants** -- Correctness issues with aggregates, joins, and output routing. Examples: #5192 (COALESCE dropped from InsertWithOutputAsync over an aggregate of a left join, closed 2025-11-26), #3983 (InsertWithOutputIntoAsync does not work correctly, closed 2023-02-22), #3834 (column name mismatches, closed 2022-12-02).
- **Async API surface** -- Missing or broken async overloads, cancellation and transaction methods. Examples: #1540 (async transaction methods, closed 2019-04-03, fixed by PR #1582 merged 2019-04-03), #2901 (BeginTransactionAsync cast failure, closed 2021-03-20), #3171 (missing async Query overloads, closed 2025-09-09; the closed-unmerged PR #2589 of 2020-11-06 proposed QueryAsync extensions), #4534 (SelectAsync ignores cancellation token overrides, closed 2024-06-18, fixed by PR #4535 merged 2024-06-18). Further PRs: #838 (merged 2017-09-10, additional async extensions), #1448 (merged 2018-12-06, CommandBehavior selection for async reader queries, part of #1185 closed 2020-12-15), #4578 (merged 2024-07-18, obsoletes ContinueOnCapturedContext, part of #4475).
- **Stored procedure output parameters and rebinding** -- Output and return values, parameter rebinding after execution (sync and async), and multiple result sets from procedures. PRs: #188 (merged 2015-03-22, RebindParameters for output and input-output parameters after the call), #489 (merged 2016-12-01, parameter value update for ReturnValue), #369 (merged 2016-12-11, ExecuteProc<T> extension), #1231 (merged 2018-07-19, parameter rebinding for async execution, fixes #1223 closed 2018-07-19), #1834 (closed unmerged 2019-08-05, multiple result set support), #1844 (merged 2019-08-07, same feature resubmitted), #2412 (merged 2020-08-17, async overloads and parameter rebind fixes for stored procedure APIs, fixes #1501 closed 2020-08-17).
- **Retry policy coverage** -- RetryPolicy behaviour across connection paths. PRs: #745 (merged 2017-06-22, WIP feature retry policy II), #1232 (merged 2018-07-18, RetryPolicy bug fix, fixes #1174), #2724 (merged 2020-12-21, retry policy applied to all DataConnection constructors and external connections, fixes #2672).
- **Tracing and trace events** -- Trace steps, timing and connection-tracing behaviour. PRs: #1367 (closed unmerged 2018-10-27, DST-safe query execution time calculation), #1368 (merged 2018-10-27, Stopwatch for measuring intervals, same subject as #1367), #3011 (merged 2021-05-30, Completed trace steps, fixes #3010), #3364 (merged 2022-03-07, transaction trace, fixes #3076), #4072 (merged 2023-04-16, DataConnection.DefaultOnTraceConnection property), #4978 (merged 2025-06-20, configuration string tracing).
- **DataConnection open and command hooks** -- Events and extension points around connection open and command execution. PRs: #1372 (merged 2018-10-29, DataConnection.OnConnectionOpened event, fixes #1113), #1607 (merged 2019-02-16, OnBeforeConnectionOpen and async events, fixes #1604), #1699 (merged 2019-04-25, extension point for DbCommand ExecuteScalar, ExecuteNonQuery and ExecuteReader), #1827 (merged 2019-07-25, virtual command execute methods on DataConnection), #3590 (merged 2022-06-05, error reporting for connection open, fixes #861).
- **DataConnection construction, cloning and default settings** -- PRs: #183 (merged 2015-03-11, create a DataConnection from provider name and connection string), #916 (merged 2017-11-18, configuration problems, fixes #906), #2176 (merged 2020-04-13, cloning copies the OnEntityCreated delegate, fixes #2169), the #4027 default-settings sequence: #4028 (merged 2023-03-15, fix for #4027), #4034 (merged 2023-03-15, reverts #4028), #4035 (merged 2023-03-16, fix for #4034, DefaultSettings read timing), #4881 (merged 2025-03-26, obsoletes DataContext and DataConnection constructors, fixes #3940), #4885 (merged 2025-03-26, ConfigurationID uses EnsureConnection(connect: false)).
- **Caching of SQL and mapping schemas** -- PRs: #863 (merged 2017-09-28, caching issue fix for #862), #2496 (merged 2020-10-08, MappingSchema MemoryCache added to DataConnection), #5791 (merged 2026-08-18, provider parameter name no longer written back onto the cached statement). Related issue: #2377 (closed 2020-08-17, Merge operations reuse stale cached SQL).
- **Dispose semantics and async disposal** -- PRs: #2906 (merged 2021-03-22, operation type in trace events and more async disposable support, fixes #2898), #3864 (merged 2022-12-06, no explicit transaction rollback on dispose, fixes #3863), #4900 (merged 2025-04-08, disposed checks on IDataContext implementations, fixes #4320), #5047 (merged 2025-07-28, second DataContext.Dispose call, fixes #5041).

## Active discussions
- [How to get records which were failed while bulk copy insert](https://github.com/linq2db/linq2db/discussions/3081) -- [Q&A] Handling failed rows during bulk operations.
- [Is it ok to open another dataconnection inside ProcessQuery?](https://github.com/linq2db/linq2db/discussions/3388) -- [Q&A] Connection lifecycle and interceptor scope.
- [[Update|Insert|Delete]WithOutputIntoOutput](https://github.com/linq2db/linq2db/discussions/3831) -- [Ideas] Chaining output operations.
- [How to write Merge which only updates some columns?](https://github.com/linq2db/linq2db/discussions/4279) -- [Q&A] Selective column updates in MERGE.
- [AsQueryable Paramterization?](https://github.com/linq2db/linq2db/discussions/4421) -- [Q&A] Using InsertWithOutput with AsQueryable client datasets (open).
- [A way to not inline Merge parameters](https://github.com/linq2db/linq2db/discussions/4582) -- [Q&A] Parameter handling in MERGE with custom checks.
- [Options as record type in version 6 is bad idea](https://github.com/linq2db/linq2db/discussions/4704) -- [General] DataOptions record vs class initialization.
- [Tracking the changes](https://github.com/linq2db/linq2db/discussions/4834) -- [Q&A] Identity tracking post-BulkCopy.
- [Still necessary to have two SetConverter](https://github.com/linq2db/linq2db/discussions/5165) -- [Q&A] C# type vs DataParameter converter redundancy.

## Stats
- Open issues: 2 (index-derived: area DATA tag)
- Closed issues: 75
- Open PRs: 5 (#3354 draft, #4420 draft, #6556 draft, #6624, #6625)
- Total PRs: 165 (143 merged, 17 closed unmerged, 5 open)
- Discussions: 9
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries scanned: 249 (77 issues + 163 PRs + 9 discussions), all DATA-tagged
- Themes extracted: 13 (2 open, 11 resolved)
- Newly tagged PRs cited: 47 of 80 (the remaining 33 are counted in Stats only)
- Refresh 2026-12-18 (window from 2026-12-06): Added open delta items #6624 (default settings read timing) and #6625 (retry state per execution) as single open PRs under Open themes; no state changes to existing citations.

</details>
