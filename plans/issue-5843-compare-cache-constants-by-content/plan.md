# Work plan: issue-5843-compare-cache-constants-by-content — Compare every value read while a query is built

**Tier:** M  ·  **Status:** implemented, not committed  ·  **Approved-at:** 2026-12-31 (user: "the new design, with clocks left as on master")  ·  **Branch:** issue/5843-compare-cache-constants-by-content
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Issue: [#5843](https://github.com/linq2db/linq2db/issues/5843) · PR [#6185](https://github.com/linq2db/linq2db/pull/6185) · milestone 6.7.0 · base `origin/master` e7a8408f4.

This is a new plan pass. The two earlier designs and their 18 amendments are in this file's history, last at agents commit `494a5b6d`:

1. A compare for folded values with rules about which constants the key may lose (up to `311f0fd29`).
2. Literal or parameter decided by what the key determines, `IsImmutableVisitor` tightened (up to `4378d5758`). It grew to about 930 product lines, with clock rules in `ExpressionBuildVisitor`. On 2026-12-31 the user rejected it as "monkeypatching" and asked for a new design together with a second model.

## P1 Problem

`ExpressionBuilder.BuildConstant` evaluates a client-side expression while the query is built and registers `(SqlValue, accessor)` (`ExpressionBuilder.SqlBuilder.cs:479`). `BuildQueryCacheCompareInfo` turns a registration into a compare at cache lookup, but only when the `SqlValue` is still in the final SQL. The optimizer folds many of them away (`true AND p.ID = 2` becomes `p.ID = 2`). Such a value decided the SQL, and nothing compares it.

- **Wrong rows on master, compiler-built:** `static readonly int[] _ids = {2}`, `Where(p => _ids[0] > 0 && p.ID == 2)`; after `_ids[0] = 0` the query still returns `[2]`. The same with a mutable field of a `static readonly` object.
- **Wrong rows on master, compiler-built, value still in the SQL:** `static readonly byte[] _bin`, `Where(p => p.Bin == _bin)`, then a change in place. The compare holds the same array object, so it always matches.
- **Wrong rows on master, hand-built:** a member of a constant object, with a fresh object that has another value.
- **Needless rebuild, the issue:** `Constant(ids)[0] > 0` with an equal new array misses the cache, because the key compares arrays by reference.
- **A second cause of wrong rows on master:** a compare takes every constant its accessor reads out of the key. Another reader of that constant (an extension builder, a LINQ-level fold) then has no protection.

## P2 Success criteria

- SC-1 A value that was read while the query was built and then folded out of the SQL is compared at lookup: a changed value gives the new rows. → TO-1
- SC-2 Repeating a query with an unchanged value, or with an equal new array, finds the cached query. → TO-2
- SC-3 A compare takes no constant out of the key, so another reader of the same constant keeps its protection. → TO-3
- SC-4 The key holds the contents an array had when the query was built, also after the caller changes the array. → TO-4
- SC-5 A bare constant that a parameter replaced (`Skip(1)`, `Skip(2)`) still shares one query. → TO-5
- SC-6 A folded constant whose type the key leaves out (an object with its own SQL converter, null-checked) is compared. → TO-6
- SC-7 A value converted to a `DataParameter` finds the cached query although every evaluation creates a new object. → TO-7
- SC-8 No SQL text changes against master, clocks included. → TO-9, G-02
- SC-9 A collection that is written into the SQL is compared with the contents it had when the query was built. → TO-8
- SC-10 A literal that is a parameter in one place and a folded value in another is compared, wherever the folded part is translated (A-2). → TO-11
- SC-11 Two literals compared with a converted column still share one query (A-2). → TO-12

## P3 Constraints & anti-goals (M/L)

- `IsImmutableVisitor`, `ParametersContext`, `BuildFlags` and the provider translators stay as on master: the choice between a literal and a parameter is not touched. `ExpressionBuildVisitor` only records which constants it uses (D-4, A-2).
- No public API change, no SQL change.
- Clocks stay as on master: a literal on modern .NET, which misses the cache whenever it changes, and a parameter on .NET Framework (user, 2026-12-31).
- No rule per value type, provider or query shape.
- User-visible deltas vs master: no stale rows after a folded value changed (P1, D-4); a hit for an equal new array and for a literal converted to `DataParameter`; the new misses of L-8, L-9 and L-11; nothing else.

## P4 Unknowns (M/L)

- U-1 Can parameters replace the compares altogether ("`CanBeConstant` should return false for such arrays", sdanyliv, 2026-11-10)? — resolved-by probe and by the branch history: that change alone gives 13 wrong results on SQLite.MS, because a parameter takes a constant out of the key while the build also read it. Closing them led to design 2 and its clock rules, since a parameter gets a type the literal did not have.
- U-2 Why did design 1 need its rules about constants leaving the key? — resolved-by reading A-1 to A-8: every one of its defects came from a compare taking a constant out of the key (A-2, A-3, A-4, A-6) or from recognising a compare that already exists (A-1, A-8). D-1 has neither.
- U-3 Does comparing arrays by content reach user collections? — resolved-by reading (critic round 1): only arrays and collections the mapping schema calls scalar stay in the key (`ExpressionCacheHelpers.cs:10-24`). Others are placeholders and never get there.
- U-4 Is a constant that the compare accepts as unchanged always the same in SQL? — resolved-by D-1's shape: values still in the SQL are compared exactly as on master.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Compare every value read at build time, and leave the key alone

- **chosen:** `BuildQueryCacheCompareInfo` registers a compare for every `_bySqlValueCompare` entry, except a constant of the key that is no longer in the SQL. A constant that a parameter took out of the key is not such an exception when the query uses its value elsewhere (D-4). No compare adds to `nonComparable`. The compared value is a snapshot (`GetValueSnapshot`, as `MarkAsValue` takes one already).
- **why this:** both causes in P1 are removed where they arise. The rule names no value type and no reader.
- **rejected:** parameters instead of literals (design 2, U-1). About 930 product lines, SQL text changes, and new rules each time a provider treats a parameter's type differently.
- **rejected:** compares that take constants out of the key, with exceptions (design 1). Measured again as a prototype: 8 wrong-row cells on SQLite.MS, 3 of them not on master.
- **rejected:** a helper that decides whether the key already determines a value, to skip its compare. The critic found two accessors it accepted wrongly (`1.0 / c` for `0.0` and `-0.0`, a `[ThreadStatic]` field). Without it the code is 30 lines shorter and one compiled delegate is added per folded non-constant value.
- **failure mode:** a changed value costs one rebuild per new value, where design 2 reused the query.

### D-2 — The key compares collections by content and keeps its own copy of an array

- **chosen:** the constant arm of `EqualsToVisitor` falls back to `CompareValues` for two `ICollection` values, and `ReplaceParameterizedAndClosures` puts a clone of a kept array into the cached tree.
- **rejected:** a content compare without the clone. The caller changes the array in place, and an equal new array then matches a query built from other contents (TO-4).
- **failure mode:** comparing a long constant array costs time per element, for queries built by hand only. Cost: G-04. The compare walks the elements flat, so a multi-dimensional array is left out and still compared by reference, and both values must have the same runtime type (TO-10).

### D-3 — `CompareValues` compares two `DataParameter` objects by type and value

- **chosen:** `DbDataType` and `Value`, which is all that `BuildConstant` takes from one.
- **rejected:** `Equals` on `DataParameter`. It is a public mutable class.
- **failure mode:** a parameter that differs only in name or direction counts as equal. No reader of either was found (critic round 1).

### D-4 — Record which constants the query uses, and compare a used one that a parameter took out of the key (A-2)

- **chosen:** `BuildConstant` records every bare constant it builds (`RegisterConstantUse`). A translation made only to look ahead forgets its uses: the first pass of `HandleBinaryComparison`, `SuggestColumnDescriptor`, the conversion attempt of `TakeSkipBuilder`. Each place that stores a translation keeps the uses behind it (`KeepConstantUses`), because the second pass reads the stored one.
- **rejected:** dropping the registration in those places. `r.Level == 1`, `1 + r.Level` and a conditional of literals stopped sharing a query (measured).
- **rejected:** forgetting without keeping. A compared sub-query, a projected column, a member, a mapped function and an association argument stayed stale (measured).
- **failure mode:** a new store in `ExpressionBuildVisitor` without the keep makes its constants stale again. An extra keep costs one rebuild per literal, never wrong rows.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/ExpressionCacheManager.cs:BuildQueryCacheCompareInfo` — D-1; `PrepareComparedAccessor`, `IsKeyConstant`
- E-2 `Source/LinqToDB/Internal/Linq/ExpressionCacheManager.cs:ReplaceParameterizedAndClosures` — D-2, the clone
- E-3 `Source/LinqToDB/Internal/Expressions/ExpressionVisitors/EqualsToVisitor.cs:EqualsToX` — D-2, the constant arm
- E-4 `Source/LinqToDB/Internal/Expressions/ExpressionEqualityComparer.cs:CompareValues` — D-3
- E-5 `Tests/Linq/Linq/ExpressionTests.cs` — the obligations in P8
- E-7 `Source/LinqToDB/Internal/Linq/ExpressionCacheManager.cs:RegisterConstantUse` — D-4, with `ForgetConstantUses`, `KeepConstantUses`, `IsConstantUsed` (A-2)
- E-8 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.SqlBuilder.cs:BuildConstant` — D-4, the record (A-2)
- E-9 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuildVisitor.cs:KeepConstantUses` — D-4: forget in `HandleBinaryComparison` and `SuggestColumnDescriptor`; keep in `MakeWithCache`, `HandleSubquery`, `TranslateMember`, `ConvertExtension`, `TryCreateAssociation` (A-2)
- E-10 `Source/LinqToDB/Internal/Linq/Builder/TakeSkipBuilder.cs:BuildMethodCall` — D-4, forget when a parameter replaces the value (A-2)
- E-11 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.QueryBuilder.cs:RegisterExtensionAccessors` — a comment only (A-2)
- E-6 `Tests/Linq/Linq/QueryFilterTests.cs` — two gated repros of [#6235](https://github.com/linq2db/linq2db/issues/6235), kept from the earlier design

## P7 Impact map (M/L)

- `CompareValues` callers: `ExpressionCacheManager.cs:736` (every compiled compare) and `EqualsToVisitor.cs:375` (two `ICollection` values, never a `DataParameter`) — covered by E-3, E-4
- `ExpressionEqualityComparer.CompareConstant` has its own copy of the rules (`:544-577`) and does not call `CompareValues` — out-of-scope
- `_byValueCompare` producers, whose constants now stay in the key: `MathMemberTranslatorBase.cs:222,232`, `StringMemberTranslatorBase.cs:543,547`, `BuildTimeArgumentReader.cs:45`, `ExpressionBuilder.QueryBuilder.cs:490,582`, `ExpressionCacheManager.cs:842` — covered by E-1; `StringTrimTests` and the Trim tests of TO-2 check the hits
- `nonComparable` writers that remain: parameter entries (`:543-546`), duplicate-parameter checks (`:624-625`), `[SqlQueryDependent]` checks (`:771`, whose argument has its own check) — out-of-scope, as on master
- Second `FinalizeQueryCacheInformation` pass and dynamic accessor trees: each pass transforms the original tree and clones again; lookups are keyed by the original nodes — covered by E-2
- `BuildTimeArgumentReader.cs:44` and `ExpressionBuilder.QueryBuilder.cs:578` skip constants the key keeps, and rely on the key comparing them — covered by E-2, E-3
- (A-2) Stores that a second pass reads: `_translationCache` in `MakeWithCache`, `HandleSubquery`, `TranslateMember` (which covers `HandleMember`) and `ConvertExtension`, `_associations` in `TryCreateAssociation` — covered by E-9, one mutation each (G-09). `VisitMember` stores what `MakeWithCache` returned, also in a recursive build, where only the keep at the end of `MakeWithCache` covers it (read, not reproduced). `Sql.Alias` stores without a keep: it is internal and wraps row numbers only — out-of-scope. `Sql.Parameter`, `Sql.Constant` and the `HandleValue` store hold no use of a bare constant — out-of-scope. `_columnCache` holds translations made elsewhere — out-of-scope
- SQL text, baselines: the code records uses and changes no translation. The baselines of design 2 go back to master's (G-02) — covered by E-1

## P8 Test obligations (M/L)

All in `ExpressionTests.cs`, `[QueryCacheTest]`, providers: AllSQLite, because the cache is the same code for every provider.

- TO-1 Folded values that change: `FoldedStaticArrayElementSeesMutation`, `FoldedStaticFieldSeesMutation`, `FoldedConstantMemberSeesNewInstance`, `FoldedStaticStructPropertySeesMutation`, `FoldedToStringSeesCulture`, `FoldedValueSeesStaticState` and the other `Folded*` cells — providers: AllSQLite — proof: red→green
- TO-2 Unchanged and equal values hit: the repeat in `AssertSeesMutation`, `FoldedConstantArrayElementHitsOnEqualArray`, `FoldedConstantArrayNullCheckHitsOnEqualArray`, `TrimOverEqualConstantCharArraysHitsCache` — providers: AllSQLite — proof: red→green for the array cells
- TO-3 Another reader of a compared constant: `FoldedScalarNullCheckKeepsConstantInKey`, `FoldedScalarBesideSurvivingValueKeepsConstantInKey`, `FoldedScalarBesideExtensionArgumentKeepsCompare`, `ConstantArrayElementBesideExtensionArgument`, `ConstantArrayElementsOverSharedNode`, `QueryFilterFoldedElementBesideDependentArgument`; `ExpressionsTests.ExpressionMethodWithNullableBooleanParameter` — providers: AllSQLite, the last one all — proof: red→green where master is wrong, a mutation elsewhere
- TO-4 `ConstantArrayChangedInPlaceBesideEqualArray` — providers: AllSQLite — proof: control (mutation `live-array-in-key`)
- TO-5 `TakeSkipTests`, `FoldedConstantBesideSkipParameter` — providers: AllSQLite — proof: control (mutation `dropped-constant-compared`)
- TO-6 `FoldedObjectConstantNullCheck` — providers: AllSQLite — proof: red→green, mutation `any-constant-in-key`
- TO-7 `ConstantConvertedToDataParameterReusesQuery` — providers: AllSQLite — proof: red→green
- TO-8 `StaticBinaryLiteralSeesMutation` — providers: AllSQLite — proof: red→green, mutation `live-value-in-compare`
- TO-10 `ConstantArrayOfAnotherShape`: the same elements in another shape are another value — providers: AllSQLite — proof: control (mutation `shape-not-compared`)
- TO-11 `FoldedLiteralBesideConvertedParameter`, `FoldedLiteralInStoredTranslation` (ten places), `FoldedSharedConstantBesideSkipParameter` (A-2) — providers: AllSQLite — proof: red→green, mutations of G-09
- TO-12 `LiteralBesideConvertedColumnReusesQuery` (A-2) — providers: AllSQLite — proof: control (mutation `look-ahead-counts`)
- TO-9 `StackUseTests.LargeOrFilterInSmallStackThread` (design 1 overflowed here) — providers: all with a server — proof: characterization

## P9 Verification gates

- [x] G-01 The final code on SQLite.MS and DuckDB, net11.0: 1,431 passed, 0 failed. After the type check in the key, the cache fixtures again on SQLite.MS: 596 passed, 0 failed.
- [x] G-02 Baselines against master on `2e0e443e0`: 709 files added, 0 changed, 0 deleted. 497 of the added files are left over from tests of design 2.
- [x] G-03 Mutations, each red: `live-array-in-key` 3, `collection-by-reference` 11, `folded-not-compared` 15, `dropped-constant-compared` 15, `compare-leaves-key` 13, `data-parameter-by-reference` 1, `any-constant-in-key` 1, `shape-not-compared` 1, `type-not-compared` 1, `live-value-in-compare` 1. Master: 31 red.
- [x] G-04 Lookup cost, SQLite.MS, best of 12 rounds on a busy PC (master / new): plain filter 378 / 334 us, five literals 531 / 450, folded static member 439 / 357, the same bytes allocated; equal new array of 3 items 10,422 / 355 us; constant array of 10,000 items 411 / 1,202 us and 12 / 492 KB.
- [x] G-05 Local only, before the shape check and the snapshot: net462 SQLite.MS 822 passed; SqlCe, Access ACE 507; DB2, Informix 372; SAP HANA 225; 0 failed.
- [x] G-06 Eight NAS databases, the same code as G-05 (PostgreSQL 16, SQL Server 2019, MySQL 8, Oracle 11, Firebird 3, Sybase, ClickHouse, DuckDB; `ConstantTests`, `CachingTests`, `ParameterTests` and the named ones): 1,571 passed, 0 failed, equal to master.
- [x] G-07 Release builds with analyzers: Tests net10.0 and net462 clean on `ff9240df2`, library netstandard2.0 clean before the type check; layout check clean.
- [x] G-08 A-2 on SQLite.MS, net11.0: cache, parameter, conversion, `Skip`/`Take` and query filter fixtures, 1,067 passed, 0 failed. The PR head before it fails 12 cells: `FoldedLiteralBesideConvertedParameter`, the ten places, `FoldedSharedConstantBesideSkipParameter`. `byte[200000]` lookup: master 2.6 ms, before 31.0 ms, now 3.0 ms.
- [x] G-09 Mutations of A-2, each red: `shared-constant-skipped` 9, `look-ahead-counts` 16, `take-skip-counts` 15, `stored-uses-forgotten` 8, `use-not-required` 16; one keep removed at a time: `mapped-function-forgotten` 1, `association-forgotten` 1, `translated-member-forgotten` 1, `subquery-forgotten` 2, `context-value-forgotten` 3 (green at first; `LimitedColumn`, `CteColumn` and `UnionColumn` were added for it).
- [x] G-10 Library probes, master / A-2, SQLite.MS: eleven shapes with wrong rows on master, all right. Sharing as on master, except L-11.

## P10 Adjudicated (M/L)

- L-1 A clock beside a column misses the cache whenever it changes, on modern .NET. As on master; the user chose to leave it (2026-12-31).
- L-2 Superseded by D-4 (A-2): it said that only hand-built queries share a constant between a parameter and another reader. An `[ExpressionMethod]` with the body `flag && r.Active == flag` does it too.
- L-3 `Constant(a)[0]` with an equal first and another second element misses the cache, because the key compares the whole array. A rebuild, no wrong rows.
- L-4 `0.0` and `-0.0` count as equal inside a constant array, as `Equals` sees them. Hand-built queries only; read, not run.
- L-5 Duplicate-parameter checks and extension compares run before the compares of D-1, so a guard does not protect a value they read. As on master (critic round 1, point 5).
- L-6 A folded value that can no longer be read makes the lookup throw where master returned the cached rows. A new build throws for the same query (critic round 1, point 5; read, not run). For `_owner.Owned != null && p.Id == _owner.Owned.Value` both throw, master in the lookup and the new code in the build (measured).
- L-8 `_on || p.Time < DateTime.UtcNow` or `_off && …` with a `static readonly` flag misses the cache on every execution, on modern .NET and where the provider has no function for that clock. Master finds the cached query. The rows are right. Measured on DuckDB: 5 misses in 5 against 0; with a captured flag, or with the clock in the SQL, master misses 5 in 5 too; with `?:` neither does (critic round 2). The same on DuckDB for `OrderBy(clock)`, a client method compared with or subtracted from a clock in a projection, and a clock column of a `Concat` that a later `Select` drops. Accepted (user, 2027-01-01).
- L-9 A folded value converted to a reference type without value equality, other than `DataParameter`, misses on every execution (critic round 2; read, not run).
- L-7 The key holds a live reference to a collection that the mapping schema calls scalar and that is not an array, and to what is inside an array (inner arrays, mutable objects). Hand-built queries only, as on master.
- L-11 One miss per literal where master shares the query, with the right rows: ordering by a projected literal, and `Trim`, `Length` or `Abs` of a literal compared with a converted column (measured). A hand-built `TrimEnd` with the same characters in another order misses once too (accepted by the user, 2027-01-01).
- L-10 A converter that puts the caller's array into a `DataParameter` hides a change in place: both parameters hold the same array. As on master (critic round 3; read, not run).

## P11 Amendments (M/L)

- A-1 (2026-12-31) Merges of master on the branch: `5b52ac983`, `d7494c7e7`, `4993aaa98`, `39dbdac65`, `48cb01a07`, `b2ab955bb`, `bdfd625d9`, `4378d5758` with master `e7a8408f4`, `f967fb193` with master `3244eb039` (one scaffolding commit, no shared file), `2e0e443e0` with master `926409b7f` (#6722 rounding, #6755 .NET Framework target 4.7; no file of this plan), and `29953a0ac` with master `71ca1d00a` (#6724 `Sql.Right`; no conflict, no file of this plan). `ff9240df2` moves two test fields into the `#if` of their test: CI failed on CA1823 in the net462 Release build, because G-07 had covered net10.0 only. The redesign is `f711553ec`, tested before the last merge, and the diff against master holds only the edit-points. The branch gates on #6235 only, which is still open.

- A-2 (2027-01-01, `12ee7faff`) Review round on `2e0e443e0`. D-4, E-7 to E-11, SC-10, SC-11, TO-11, TO-12 and L-11 are new; D-1, P3, L-2 and L-8 corrected. Also: `CompareValues` compares two `byte[]` with `SequenceEqual` (E-4). Comparing element by element took 31.0 ms for 200,000 bytes on SQLite, master 2.5 to 3.1 ms, now 2.8 to 3.2 ms. Five comments corrected.
  - class: a constant that a parameter took out of the key and that has another reader. Searched in `ExpressionBuildVisitor.cs`: `_translationCache`, `_associations`, `_columnCache`, `RegisterTranslatedSql(`. Every store is in the P7 row (A-2), with a keep or with the reason it needs none.
  - re-derives: P7 (the row on stores), P8 (TO-11, TO-12; TO-5 keeps its premise, a count alone is no use), P10 (L-2, L-8, L-11), D-1, P3; P4: none new - every claim of D-4 was probed on the built library or is marked as read.
  - conventions: *Test layout* read again; `test-diff-sweep.ps1 -IncludeWorkingTree` on the branch: 36 one-line chains in the new tests, all split. Every narrowed provider set has its reason line. The three nested ones are from the earlier rounds. Sweep: chains 0, nestedChains 3, narrowedSets 50, narrowedWithoutReason 0, issueCitedExclusions 0, issueCitedValues 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0.
  - mutations: on the tree of A-2, SQLite.MS: `live-array-in-key` red (3), `collection-by-reference` red (11), `folded-not-compared` red (16), `dropped-constant-compared` red (16), `compare-leaves-key` red (8), `data-parameter-by-reference` red (1), `any-constant-in-key` red (1), `shape-not-compared` red (1), `type-not-compared` red (1), `live-value-in-compare` red (1). `compare-leaves-key` was 13 in G-03: D-4 now protects the other five (`FoldedScalar*`, `ExpressionMethodWithNullableBooleanParameter`) too, and with both off (`compare-leaves-key-without-uses`) they are red (25). A test of a literal beside a projection was written and removed: nothing turned it red.

## P12 Critic verdict (M/L)
- Round 1 (2026-12-31, fable, three design rounds on prototypes and one on the implemented code): `weak`. No wrong rows in queries the compiler builds.
  - The skip helper accepted two accessors it must not: removed (D-1).
  - `FoldedConditionGuardsUnreadableElement` passed for another reason than its comment said: rewritten, and removed later, because master passes the new form too (measured).
  - Order of the checks, throwing compares, cost of long arrays: L-5, L-6, G-04.
- Round 2 (2026-12-31, fable, read only, the code without the helper): no wrong rows in queries the compiler builds.
  - Arrays of another shape matched: fixed (D-2, TO-10).
  - Two new misses: L-8, L-9.
  - Two comments said more than the code: corrected.
- After round 2, own measurements: the master arm showed two tests that prove nothing (removed), the surviving mutation led to TO-6 in its present form, and a probe found the live `byte[]` (SC-9, TO-8). The critic had reported no wrong rows for it.
- Round 3 (2026-12-31, fable, read only, the shape check and the snapshot): nothing on the snapshot. A one-dimensional array followed by a multi-dimensional one under a base-typed constant still matched: fixed by comparing the runtime types (D-2, TO-10). Live references that remain: L-7, L-10.
  - Not re-read by the critic: the type check.
- Rounds 4 to 7 (2027-01-01, fable, read only, on A-2), each `weak`, each objection probed:
  - Round 4, dropped registrations: lost sharing beside a converted column. Replaced by D-4.
  - Round 5, uses without keep: a compared sub-query stayed stale. Keeps added to three stores.
  - Round 6: two more stores (`TranslateMember`, `ConvertExtension`), and test places that proved nothing. Confirmed: a bare `flag ? a : b` is simplified before the key is made, so two places passed on master. My own probe found the association argument.
  - Round 7: no common stale shape left. The recursive build (P7) is covered by reading only; the loss of sharing is L-11.
  - Not settled: whether `ExpressionBuilder.HasTranslation`, which translates only to test, costs sharing somewhere.
