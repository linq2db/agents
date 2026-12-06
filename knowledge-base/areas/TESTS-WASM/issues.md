---
area: TESTS-WASM
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# TESTS-WASM -- GitHub themes

## Open themes
- **Client-side provider loading breaks under WASM** -- the remote client builds a client-side mapping schema, and for PostgreSQL, MySqlConnector, ClickHouse.Driver and DuckDB that creates a provider adapter which loads an ADO.NET assembly the browser bundle does not ship. Gated by `ClientLoadsProviderAssembly` (`[ActiveIssue(6167)]`). Open: #6167. Predecessor, resolved: #5158.
- **Reflection-based JSON and trimming** -- the HttpClient client serializes with reflection-based System.Text.Json while suppressing trim and AOT warnings, so the TrimFull and NoReflectionJson bundles fail (`ClientFailsUnderFullTrimming`, `ClientFailsWithoutReflectionJson`, both `[ActiveIssue(6168)]`). Fixing #6168 exposes #6167 on the LoadsProviderAssembly rows, so the cases must be split then. General AOT stripping context: #4018.
- **Provider matrix keys** -- a configuration name containing a slash never reaches the server route: `DB2.z/OS` gets HTTP 404 (#6176), and the matrix uses `DB2.zOS` as a workaround. Open: #6176. The Sybase provider-selection defect in the same matrix is resolved (see below).

## Resolved themes
- **Remote client loading data providers in the browser** -- moving provider-specific code into ProviderAdapters made the Remote component load ADO.NET providers on the client. Fixed by #5158 (merged 2025-11-28, commit 316d415).
- **Sync APIs blocking the single-threaded runtime** -- the remote context sync APIs block or throw under WASM (`PlatformNotSupportedException`, "Cannot wait on monitors"). Tracked by #4618 (closed 2025-09-09; the index records no closing commit). `Program.cs` works around it by calling `InitHttpClientAsync` first.
- **WASM runtime test coverage** -- #5159 asked for WASM runtime tests to catch #5158-style regressions. Closed 2026-10-27 by #6178 (merged the same day, "Fixes #5159"), which added the `Tests.Wasm` harness and the `wasm-tests` CI job.
- **Sybase provider selection regression** -- `SybaseTools.GetDataProvider` ignored the requested `SybaseProvider` and returned the managed provider (#6177, regression from #5228). Closed 2026-11-13 (the index records no closing PR).
- **Fixture gates need SetUp or TearDown** -- `[ActiveIssue]` / `[ThrowsWhen]` rewrote a result only when the fixture had a `[SetUp]` or `[TearDown]` (#6174). Closed 2026-11-30 (the index records no closing PR). `WasmRuntimeTests` carries an empty `[SetUp]` (`WasmRuntimeTests.cs:78`) from the earlier workaround; that workaround is not re-verified against the fix in this refresh.

## Active discussions
- [Problem Running LinqToDb.Remote.Grpc query in blazor wasm hosted](https://github.com/linq2db/linq2db/discussions/4617) -- [Q&A] Blazor WASM hosted client using the gRPC remote transport fails with `PlatformNotSupportedException` ("Cannot wait on monitors"); the thread that led to #4618. Index area tag is REMOTE-CLIENT; classified here by content.

## Stats
- Open issues: 3 (#6167, #6168, #6176)
- Closed issues: 4 (#4618, #5159, #6174, #6177)
- Open PRs: 0
- Total PRs: 2 (#5158, #6178)
- Discussions: 1 (#4617)
- Last fetched: 2026-12-06

<details><summary>Coverage</summary>

- Index entries scanned: 6240 (3245 issues + 2699 PRs + 296 discussions), keyword and item-number screen (carried from the 2026-11-11 build; the index was not rescanned in this refresh)
- Themes extracted: 8 (3 open, 5 resolved)
- Citations: 12 distinct item numbers (#4018, #4617, #4618, #5158, #5159, #5228, #6167, #6168, #6174, #6176, #6177, #6178), same set as the 2026-11-11 artifact
- Status changes this refresh: #6174 and #6177 closed, moved to Resolved
</details>
