# Work plan: feature-regression-tests-sweep — Regression tests for open bug issues lacking tests

**Tier:** M  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** feature/regression-tests-sweep
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

On 2026-12-02, 372 open issues (306 typed Bug, 66 untyped) carried no `status: has-tests` label (GraphQL dump, `.build/.agents/regtests/candidates.json`). Most of them have no test in `Tests/` that exercises the reported behaviour (`scan-existing.ps1`: 75 of 372 have any textual reference, and many of those only *exclude* the affected provider). A PR that fixes one of these bugs as a side effect changes no test outcome, so the fix goes unnoticed and the issue stays open. Conversely, issues already fixed on master stay open with no milestone. Triage (`manifest.json`, after hand review) classified the 372 as: 204 testable, 56 has-existing-test (ActiveIssue-gated or pinned to the buggy result), 2 existing-passing (6138, 6148), 47 pending-pr, 4 relink (5593, 6406, 6425, 6426), 3 review, 39 not-testable, 17 not-a-bug.

## P2 Success criteria

- SC-1 Every `testable` row ends in exactly one terminal state: (a) **gated** — one new test in a feature fixture, `[Test(Description = "<issue url>")]`, failing on master on the measured providers and gated by `[ActiveIssue(<n>, Configuration(s) = <measured set>, ErrorTypeName/ErrorMessage = <pin>)]` whose pin matches the issue's reported symptom; (b) **fixed** — the new test passes on master and SC-2 holds; (c) **cannot-reproduce** — no test, reason recorded (repro does not fail, or fails only with a symptom unrelated to the issue after one rework).  → TO-1
- SC-2 Every fixed verdict (from SC-1b, and the 2 existing-passing rows) is attributed: the test passes alone; it fails at the fix commit's first parent **with the issue's symptom** and passes at the fix commit. No transition, or a parent failure of another kind → the row returns to SC-1 (rework once, else cannot-reproduce); the issue is not closed.  → TO-2
- SC-3 The 4 relink rows end with a test that flips when the issue is fixed and cites the issue: 6406 Floor runs on SQLite.MS under a pinned gate; 6426 LastIndexOf2/3 assert the C# result, the five excluded providers are un-excluded, and every provider that fails is gated with a pin; 6425 gates name 6425 (or the row drops to review on a #6498 conflict); 5593's existing gate at `MergeTests.Types.cs:344`, which pins #5593's symptom under #5591's number, is re-pointed to 5593. `OrmBattleTests.cs:1653` is left untouched (P10).  → TO-3
- SC-4 No pre-existing test changes outcome except the E-3 tests: CI test-all on the PR shows no failures outside the added and E-3 tests, and the added tests are green or Inconclusive on every CI configuration.  → TO-4
- SC-5 GitHub writes match the manifest, and run only after the sweep PR merges: `status: has-tests` added / `status: needs-tests` removed for gated, fixed, relink and has-existing-test rows; fixed rows get the fix PR's milestone, a comment naming the fix PR and the sweep PR, and are closed; nothing else changes.  → TO-5
- SC-6 Every gated test carries a control that shows the assertion can pass: it passes on at least one provider the issue does not affect (chosen from the D-4 base set, so it is always run), or it asserts via `AssertQuery` against LINQ-to-Objects; a row with neither, or whose control fails for an unrelated reason (control then dropped), is listed in the PR body as "expected value unverified".  → TO-6

## P3 Constraints & anti-goals (M/L)

- No edit under `Source/` — test-only change. A product bug found while writing a test is gated, never fixed here.
- No change to the shared `Tests/Model` entities or to existing tests' assertions, except the E-3 rows. New test-local entities live in the fixture beside the test.
- No `Issue<N>`-named types, methods or files; the issue lives in `Description` only. Layout per testing.md → *Test layout* (one call per line, query syntax for joins, `AssertQuery`, no `#region`).
- Every DML test runs on `CreateLocalTable` data or inside a rolled-back transaction, so a gated buggy statement cannot damage shared tables.
- No test for a `pending-pr` row (47 issues whose open PR already adds the test — user decision 2026-12-02).
- No baselines edits by hand; new SQL baselines come from CI.
- Writers do not build or run: one build per batch is owned by the orchestrating session (no concurrent builds in one worktree).

## P4 Unknowns (M/L)

- U-1 Can affected providers be run locally? — resolved-by probe: `docker ps -a` 2026-12-02 lists containers for PostgreSQL 9.2–19, MySQL 5.7/8, MariaDB, SQL Server 2017–2025, Oracle 11–23, DB2, Informix 14, Firebird 2.5–6, ClickHouse, YDB, SAP HANA 2, Sybase; Access/SqlCe/SQLite/DuckDB are file-based. User authorised start/stop per batch.
- U-2 Does a passing test really reproduce the bug? — resolved-by design: SC-2's symptom-matched fail→pass transition.
- U-3 Order-dependent passes — resolved-by design: each fixed candidate is re-run alone (testing.md → *A pass in a suite run is not evidence until the test is run alone*).
- U-4 Can old commits build today's test? — resolved-by design: two-point check first; bisect fallback per `historical-bisect.md` (pre-MTP `--provider` gap before 2026-06-17, `-p:TreatWarningsAsErrors=false -p:NoWarn=CS9336`); a transplant that needs adaptation must still fail with the issue's symptom at the parent (SC-2), otherwise no attribution.
- U-5 Gate scope for `[DataSources]` rows on configurations not run locally — resolved-by design: D-4.
- U-6 Does `[ActiveIssue]` without a pin match any failure? — resolved-by read: `Tests/Base/Attributes/ActiveIssueAttribute.cs:241,286-289` (critic round 1) — yes, so D-1 makes the pin mandatory.
- U-7 Gate form outside Tests/Linq — resolved-by read (critic round 2): `Tests/Tests.Scaffold.Harness/ActiveIssueAttribute.cs:30,33,60-69` has `Arguments`, `ErrorType` and `ErrorMessage` (ordinal `Contains`, no patterns); `Details` is only appended to the reference text (`:42`). Scaffold/CLI gates set `ErrorType` and/or `ErrorMessage` (D-1).
- U-8 Do the has-existing-test rows still fail as declared? — resolved-by design (critic round 2): a positive per-row record is required — an Inconclusive verdict whose message starts `[ActiveIssue] Known issue (` and contains `issues/<n>` followed by a non-digit (`Details` may follow the URL, `ActiveIssueAttribute.cs:169,287`), from the leg that runs the project (Azure test-all on this PR for Tests/Linq and EF, parsed with `ci-test-verdicts.ps1`; GitHub `build.yml` for Tests.Scaffold `:398` and Tests.Wasm `:426-440`). A row with no such record (skipped, `SkipCI`, no CI leg for its configuration) gets no `has-tests` and is listed in the PR body. 5925/5940/6045/6502 pin the buggy result by assertion; their record is a pass on CI plus the hand-read in `P7`.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Gate failing tests with a pinned, narrowed `[ActiveIssue]`

- **chosen:** a test failing on master gets `[ActiveIssue(<n>, Configuration(s) = <measured failing set>, ErrorTypeName = …, ErrorMessage = …)]`; the pin is mandatory and must match the issue's reported symptom: an exception → `ErrorTypeName` + `ErrorMessage`; a Shouldly wrong value → `ErrorTypeName = "Shouldly.ShouldAssertException"` + a message fragment valid in both Shouldly forms; an NUnit / `AssertQuery` / `AreEqual` mismatch → `ErrorMessage` only (NUnit messages carry no type name, `ActiveIssueAttribute.cs:135-136`), and the fragment must carry the expected or actual value, never a generic word such as "Expected:"; scaffold/CLI harness gates → `ErrorType` / `ErrorMessage` (U-7). A measured failure that differs from the reported symptom is not gated: the test is reworked once, then the row is cannot-reproduce.
- **rejected:** excluding failing providers from `[DataSources]` — never reached, so a fix goes unnoticed; an unpinned gate — matches any failure (U-6), so a broken repro is permanently Inconclusive.
- **why this:** `[ActiveIssue]` turns a pass into a failure ("Test passed but is marked") — the fix-detection signal.
- **failure mode of the choice:** a pin that is too narrow fails when an engine change rewords the error; that surfaces as a red, i.e. visible, not silent.

### D-2 — Write in batches on disjoint files, verify with one build + one run per batch

- **chosen:** `cut-write-batches.ps1` partitions testable rows so every target file belongs to exactly one writer chunk; ~5 chunks per verification batch (10 batches; batch 10 = non-Tests/Linq projects). Writers are general-purpose agents on `writer-brief.md` (no build, no run, no `[ActiveIssue]`); then one `Testing` build and one filtered run per batch.
- **rejected:** per-test write→build→run (~200 builds); `test-writer` agent (writes one test at a time and may run its own build, `test-writer.md:10,122`).
- **why this:** the user asked for tests first, verification after, to cut edit/build cycles.
- **failure mode of the choice:** one compile error blocks the batch build; fixed in one pass before the run.

### D-3 — Attribute fixed issues cheapest-first

- **chosen:** candidate PR from the issue timeline / `git log --grep "#<n>"` → two-point check (merge commit vs first parent) on the row's reported provider, with the parent failure compared to the issue's symptom; shared bisect (release tags, then first-parent merges) only when no candidate is confirmed.
- **rejected:** per-issue full bisect — a cold Tests/Linq build exceeds 10 min, times ~log2(range) per issue.
- **why this:** most fixes are linked to their issue; two builds prove the transition.
- **failure mode of the choice:** a mislinked candidate passes at both points or fails with another symptom → bisect fallback; never a wrong attribution.

### D-4 — Provider coverage: local measured set, CI decides the rest

- **chosen:** each batch runs locally on the rows' reported providers plus a fixed local base set: SQLite.MS, SQLite.Classic, DuckDB, Access.Ace.OleDb, SqlCe, PostgreSQL 18, SQL Server 2022, `MySqlConnector.8.0` — each with its `.LinqService` variant via `[DataSources]`/`IncludeDataSources(true, …)`. Gates name the measured failing set. Then CI test-all; a "passed but marked" or a pin mismatch on a configuration not run locally narrows/widens the gate in a second CI round. Budget: 2 CI rounds, then stop and ask. One `Debug -f net462` build + filtered run of the gated tests before the PR is marked ready (the attribute has no TFM targeting, `ActiveIssueAttribute.cs:108`).
- **rejected:** running every local container per batch (~40 configs × 10 batches); gating on reasoning without a measurement.
- **why this:** CI is the full matrix; local runs prove the symptom and the pins.
- **reported-provider expansion:** before each batch run, the rows' free-text `providers` are mapped by hand to configuration names (`TestProvName`/`ProviderName` constants, checked against the locally resolved `UserDataProviders.json` via `/test-providers`); the mapping is recorded per row.
- **control provider:** a specific-provider row's `[IncludeDataSources]` also names one unaffected provider from the base set that supports the feature — `TestProvName.AllSQLite` by default; when SQLite is affected or lacks the feature, the first unaffected of DuckDB, `TestProvName.AllPostgreSQL`, `TestProvName.AllSqlServer`. Provider-specific API rows use `AssertQuery` or land in "expected value unverified". A control that fails for a reason unrelated to the issue is removed and the row marked unverified — it never sends the row to cannot-reproduce.
- **remote variants:** `IncludeDataSources(true, …)` / `DataSources(true…)` default form includes `.LinqService`; a row drops remote only when the API has no remote path (transactions, bulk copy, schema) and says so in its note.
- **`["all"]` rows:** when every base-set provider fails with the same symptom, the gate is unscoped (no `Configuration`) with the pin; otherwise it names the measured configurations.
- **failure mode of the choice:** extra CI rounds when a bug spans configs not in the base set; bounded by the budget.

## P6 Edit-points

- E-1 `Tests/Linq/**/*.cs` — new test methods (and fixture-local entities) per testable row; a new feature-named fixture file only where no fixture covers the feature; `[ActiveIssue]` gates per D-1.
- E-2 `Tests/EntityFrameworkCore/**/*.cs` `Tests/FSharp/**/*.fs` `Tests/Tests.Scaffold/**/*.cs` `Tests/LinqToDB.CLI/**/*.cs` — new tests for the rows whose bug lives in those projects (batch 10).
- E-3 `Tests/Linq/Linq/MathFunctionTests.cs:Floor` `Tests/Linq/Linq/StringFunctionTests.cs:IndexOf3,LastIndexOf2,LastIndexOf3` `Tests/Linq/Update/MergeTests.Types.cs` — relink per SC-3; applied after batch 1's writers finish (MathFunctionTests and StringFunctionTests are batch-1 writer targets).

## P7 Impact map (M/L)

- Open-PR overlap — searched `openpr-overlap.ps1` (gh pr diff of every open PR linked from a testable row; test-file `+` lines matching `issues/<n>|ActiveIssue(<n>|#<n>`): 47 rows already tested on their PR — out-of-scope (P3); 39 testable rows have an open linked PR without such a test — covered by E-1 (merge-order rule in P10).
- Existing references — searched `scan-existing.ps1` (`linq2db/linq2db/(issues|pull)/<n>`, `ActiveIssue(<n>`, `Issue_?<n>`, `#<n>` over `Tests/**/*.{cs,fs,vb}`): 75 hits; 54 ActiveIssue/Description hits taken as existing; 12 agent-judged hits re-read by hand (5925 `PreferClientCalculationTests.cs:3344`, 5940 `EagerLoadingStrategyKeyedQueryTests.cs:1715`, 6045 `PivotDynamicTests.cs:3337`, 6502 `PivotDynamicTests.cs:1070` pin the buggy result → has-existing-test; 5593, 5751 → testable with spec; 6084–6086 → review; 6406, 6425, 6426 → relink); Description-only 6138 `ExpressionTests.cs:801,836` and 6148 `InheritanceTests.cs:1690` are ungated and green → existing-passing — covered by E-1 / E-3 / D-3.
- Critic round-2 row fixes — searched manifest vs `MergeTests.Types.cs:344-350`, `Tests/FSharp/Tests.FSharp.fsproj` (library, no host) and `Tests/Linq/Linq/FSharpTests.cs:192-227`: 5593 → relink (gate re-point), 6445 → `FSharpTests.cs` + `GeneratedCode.fs` in one Tests/Linq chunk (w08-4), 4877 → not-testable, 6426 adds `OrmBattleTests.cs:1653` — covered by E-1 / E-3.
- Critic round-1 rescan (4-digit number on a line mentioning issue/github/bug) over the 206 testable numbers: no missed existing test — out-of-scope.
- Target-file existence — searched manifest `targetFile` vs disk: 6356 `NullableTests.cs` → `CompareWithNullTests.cs`, 6423 `CompareTests.cs` → `ConvertTests.cs`; `Tests/LinqToDB.CLI/QueryCommandTests.cs` (6367) added to E-2 — covered by E-1 / E-2.
- `StringFunctionTests.cs:1520` `IndexOf3` gates — also touched by open PR #6498 — deferred: the 6425 relink is applied only after reading #6498's diff of that method; on conflict the row drops to review.
- `ActiveIssue` attribute semantics — read `Tests/Base/Attributes/ActiveIssueAttribute.cs:108,241,286-289` and `Tests/Tests.Scaffold.Harness/ActiveIssueAttribute.cs` (gate form for D-1 / U-7) — covered by E-1 / E-2.
- New SQL baselines — generated by CI into linq2db.baselines — out-of-scope (G-02 reviews them).
- `Source/**` — Localized — searched the planned edit surface: E-1..E-3 are all under `Tests/`; no product symbol changes.

## P8 Test obligations (M/L)

- TO-1 per batch: `dotnet build Tests/Linq/Tests.csproj -c Testing` green; one `/test` run filtered to the batch's tests — providers: D-4 base set plus each row's reported providers — proof: red→green — each gated test is measured red on master with a failure matching its issue's symptom, then Inconclusive with `[ActiveIssue] Known issue (<n>), still failing as expected` after gating; each passing test goes to TO-2; each row's terminal state (gated / fixed / cannot-reproduce) and measured failure is recorded in manifest.json.
- TO-1b batch 10 (non-Tests/Linq rows): build and run the owning project per row — `Tests/EntityFrameworkCore/Tests.EntityFrameworkCore.EF10.csproj`, `Tests/Tests.Scaffold`, `Tests/LinqToDB.CLI` (bare-NUnit hosts, no `--test-progress`, testing.md → *Running the analyzer tests*); the 6445 F# row runs in Tests/Linq (w08-4) — providers: per row — proof: red→green as TO-1, scaffold/CLI gates pinned with the harness `ErrorType`/`ErrorMessage` (U-7). Scaffold Inconclusive records for U-8 come from the GitHub `build.yml` run's test log.
- TO-2 per fixed candidate (SC-1b and 6138, 6148): solo pass on master; fail at the fix commit's first parent with the issue's symptom; pass at the fix commit — providers: the row's reported provider — proof: red→green.
- TO-3 relink: 6406 `Floor` on SQLite.MS Inconclusive under a pinned gate, green elsewhere; 6426 `LastIndexOf2/3` asserting the C# `LastIndexOf` result, run on the D-4 base set plus DB2, SAP HANA, Access, SqlCe (the un-excluded providers), each failing config gated with a pin; 6425 gates re-pointed; 5593: `MergeTests.Types` `TestMergeTypes` on YDB reports Inconclusive with `issues/5593` after the re-point — providers: D-4 base set + DB2, SAP HANA, Access (OleDb/ODBC), SqlCe, YDB — proof: red→green.
- TO-4 `dotnet build Tests/Linq/Tests.csproj -c Release -f net10.0` and `-c Debug -f net462` green; net462 filtered run of the gated tests; CI `/azp run test-all` with no failures outside added/E-3 tests, ≤2 rounds — providers: CI matrix — proof: characterization (no regression; proves no new behaviour).
- TO-5 `regtests-apply.ps1 -WhatIf` (scratch script under `.build/.agents/regtests/`, written in Phase 7) reviewed by the user after the PR merges, then applied; a re-query of labels/milestones/state diffs empty against the manifest — providers: n/a — proof: characterization.
- TO-6 per gated test: the control named in SC-6 recorded in manifest.json (`control: provider <X> passes` | `AssertQuery` | `unverified`) — providers: as TO-1 — proof: control (mutation: the test itself red on the affected provider, green on the control).

## P9 Verification gates

- G-01: — (pending)
- G-02: — (pending) new SQL baselines from CI test-all reviewed
- G-05: — (pending) applied by choice although `-Action gates` derives n/a: Tests/Linq also targets net462, so `dotnet build Tests/Linq/Tests.csproj -c Debug -f net462` before push (TO-4)
- G-06: — (pending)
- G-07: — (pending)
- G-09: — (pending)

## P10 Adjudicated (M/L)

- Merge order with the 39 open-PR rows: whichever of the sweep PR and a fix PR merges second sees the gate flip ("Test passed but is marked") — that is the intended signal; the sweep PR re-runs CI after its last master merge, and the fix PR's author removes the gate. Textual conflicts in shared fixtures are append-only and resolved by the second to merge.
- Label timing: no GitHub write before the sweep PR merges, so `has-tests` never points at a test that exists only on a branch.
- `not-testable` (38), `not-a-bug` (17), `cannot-reproduce` and "expected value unverified" rows: no label; listed in the PR body for the maintainer.
- `review` rows 6084–6086: existing tests fail only against the netstandard2.0 asset, which no CI leg runs (testing.md → *Running against the netstandard2.0 asset*); left for the maintainer.
- `OrmBattleTests.cs:1653` (`LastIndexOf("t", 1, 3)` on `SqlServer.Northwind*`) is not a 6426 witness and stays untouched: measured in pwsh (critic round 3), those arguments throw `ArgumentOutOfRangeException` in .NET for every string, so there is no C# result to assert and SQL's answer for them is unspecified.
- Rows needing server configuration (e.g. 4877 `max_prepared_transactions=0`) are not-testable, not cannot-reproduce.

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

**Current verdict: refuted** (round 3, on one clause; fixed after the verdict, not re-attacked)

- **Round 3 (fable, delta, 2026-12-02) — refuted** on one clause: SC-3's "6426 treatment" for `OrmBattleTests.cs:1653` was unexecutable (its `LastIndexOf("t",1,3)` throws in .NET; Northwind-only providers absent from TO-3). Weak: 5593 relink had no TO-3 arm and a stale `testName`/`repro`; control provider could fall outside the run set; no rule for a control failing for an unrelated reason; brief/plan mismatch on control default and remote variants, and SQLite-affected rows; U-8 match string too loose (`issues/<n>` prefix, `Details` suffix); TO-1b stale (`Tests/FSharp`, `Arguments` form); stale counts; `["all"]` rows burn CI round 1; message-only pins could be generic. Found sound: 6445 placement, 4877, U-7, `MySqlConnector.8.0`, `build.yml` citations, E-3 sequencing, partition disjointness. Searched: manifest rows, `write/w*.json` incl. `extraFiles`, both `ActiveIssueAttribute.cs`, `ThrowsWhenAttribute.MessageMatches`, `OrmBattleTests.cs`, `NorthwindDataContextAttribute`, `GeneratedCode` callers, project references, `ci-test-verdicts.ps1`, `build.yml:385-444`; pwsh evaluation of the LastIndexOf arguments.
- **Revision after round 3 (not re-attacked):** OrmBattle row → P10, removed from E-3/SC-3; TO-3 5593 arm on YDB, stale fields cleared; SC-6/D-4 control from the base set with fallback order, unrelated control failure → drop control + unverified; one remote-variant rule; unscoped pinned gate when every base provider fails alike; message-only pins must carry a value; U-8 match `issues/<n>` + non-digit; TO-1b refreshed; counts refreshed; writer brief aligned.

- **Round 2 (fable, delta, 2026-12-02) — refuted.** Refuting: 5593's spec reproduced #5591 (the existing `ActiveIssue(5591)` gate pins #5593's Timestamp→Date symptom); 6445 targeted a library with no test host (`Tests.FSharp` is called from `FSharpTests.cs:192-227`); U-7 misread the harness attribute (it has `ErrorType`/`ErrorMessage`), leaving scaffold/CLI gates unpinned. Weak: U-8 inferred "still failing" from an absent failure and Azure does not run Scaffold/Wasm; 4877 contradicted P10; SC-6 control unavailable for specific-provider rows; D-1 omitted NUnit/`AssertQuery` message-only pins; 6426's `OrmBattleTests.cs:1653` had no disposition; reported providers are free text; "MySQL 8" ambiguous; worktree `UserDataProviders.json` resolution unverified; 5751's stale `reason`; E-3 sequencing vs batch-1 writers. Searched: manifest census, `write/w*.json` partition (43 chunks, disjoint), both `ActiveIssueAttribute.cs` in full, `Build/**` + `.github/**` test filters, batch-10 project types, `Tests.FSharp` callers, E-3 targets, base-set constant names.
- **Revision after round 2 (not re-attacked):** 5593 → relink (re-point gate, SC-3/E-3); 6445 → FSharpTests.cs chunk; 4877 → not-testable; U-7 corrected, D-1 pin vocabulary incl. message-only and harness forms; U-8 positive per-row record from the owning leg; D-4 provider expansion step, control provider, `MySqlConnector.8.0`; E-3 adds OrmBattleTests.cs and MergeTests.Types.cs, runs after batch-1 writers; 5751 `reason` fixed. Open: worktree `UserDataProviders.json` resolution is verified at batch 1 via `/test-providers` before the first run.

- **Round 1 (fable, 2026-12-02) — refuted.** Objections: TO-3 measured zero cases for 6426 (its tests exclude SQLite, no gate); 5593/5751 had no test spec; P6 missed `Tests/LinqToDB.CLI` and two non-existent targets (6356, 6423); unpinned gates match any failure (`ActiveIssueAttribute.cs:241,286-289`); no control that a gated test can pass; no cannot-reproduce exit; TO-2 accepted any parent failure; `all`-row provider coverage undefined and no CI budget; non-Tests/Linq rows had no build/run obligation and a different gate form; 58 existing rows labelled with no run; SC-4 contradicted E-3; merge-order and label-timing unadjudicated; open-PR count 38 vs 39; no DML isolation; `regtests-apply.ps1` unplanned; write partition unplanned. Searched: manifest census, `existing.json` kinds, loose rescan of `Tests/**`, hazard words in repros, `ActiveIssueAttribute.cs` (both), project references, `StringFunctionTests.cs:1519-1574`, `MathFunctionTests.cs:184`, the two sweep scripts.
- **Revision:** SC-1 terminal states incl. cannot-reproduce; SC-2 symptom-matched parent failure; SC-3/TO-3 un-exclude and full set for 6426; SC-4 narrowed to except E-3; SC-5 after merge; SC-6/TO-6 control; D-1 mandatory pins; D-2 partition script + general-purpose writers; D-4 provider set + 2-round CI budget + net462; E-2 adds CLI, TO-1b per-project; U-6..U-8; P3 DML isolation; P7 target fixes, 6138/6148 → existing-passing, 39 open-PR rows; P10 merge order, label timing.
