# Work plan: issue-5865-validate-limited-derived-join — route the element form to the keyed strategy, and reject the shape nothing can express

**Tier:** L  ·  **Status:** implementing  ·  **Approved-at:** —  ·  **Branch:** issue/5865-validate-limited-derived-join
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Closes [#5865](https://github.com/linq2db/linq2db/issues/5865). Tier **L**: one edit is in
`Source/LinqToDB/Internal/SqlQuery/Visitors/` — a `paths:` match for `.claude/rules/cross-cutting-core.md`.

## P1 Problem

Sybase ASE applies a derived table's `TOP` to the **whole joined result** rather than to the derived
table. linq2db models this as `SqlProviderFlags.IsJoinDerivedTableWithTakeInvalid`
(`Internal/SqlProvider/SqlProviderFlags.cs:87`, set only by `SybaseDataProvider.cs:56`), and
`SqlQueryValidatorVisitor.VisitSqlJoinedTable` (`:355`) rejects it — but the condition reads
`element.Table.Source`, i.e. only the **joined** side. A limited derived table in the `FROM` clause
was examined by nothing.

Measured at the database level, raw SQL through `AdoNetCore.AseClient` against the `sybase`
container (`.build/.agents/issue5865-raw.txt`; two parents, three children, parent 2 has two):

| # | shape | rows | correct |
|---|---|---|---|
| A | `FROM (SELECT TOP 1 …) m INNER JOIN CH c ON m.Id = c.ParentId` | **1** | 2 |
| B | control — same shape, `TOP` removed | 2 | 2 |
| C | `FROM PR p INNER JOIN (SELECT TOP 1 …) m ON …` (the shape already rejected) | 1 | 1 |
| D | `FROM (SELECT TOP 1 …) m` — no join | 1 | 1 |
| E | `FROM (SELECT TOP 1 …) m, CH c WHERE m.Id = c.ParentId` (comma join) | **1** | 2 |
| F | `WHERE c.ParentId IN (SELECT TOP 1 …)` | — | `AseException: Incorrect syntax near the keyword 'TOP'` |
| G | A, with the derived table wrapped in one more plain `SELECT` | **1** | 2 |

B fixes the expected value empirically. D shows the defect needs a second source; E shows a comma
join triggers it too; F and G show ASE offers no rewrite that both limits the parent and joins to
details — **except** the one measured below.

The user-visible consequence is the element form of eager loading.
`db.Parent.Where(p => p.ParentID == id).LoadWith(p => p.Children).First()` builds its detail preamble
in `ProcessEagerLoadingExpression` (`Internal/Linq/Builder/ExpressionBuilder.EagerLoadDefault.cs:98-133`)
as `parent.SelectDistinct().SelectMany(p => p.Children, (m, d) => new KeyDetailEnvelope(key, d))`,
and the cloned parent still carries `First()`'s `TOP 1` — exactly shape **A**. Reproduced locally on
`Sybase.Managed` (`.build/.agents/issue5865-plain.txt`): `Children = 1` where SQLite returns 2. The
**non-compiled** form reproduces too, which #5865 lists as *not verified*.

Two corrections to #5865's own account, both traced in source:

1. *"the preamble is not run through the validator"* is **wrong**. `BuildPreambleQueryAttached`
   (`ExpressionBuilder.EagerLoad.cs:369`) → `BuildQuery` → `SqlProviderHelper.IsValidQuery`
   (`ExpressionBuilder.cs:297`). The preamble is validated; the *rule* did not describe the shape.
2. The exception a user actually sees comes from earlier still. `Query{T}.cs:222` sets
   `validateSubqueries = IsApplyJoinSupported`, false on Sybase, so pass 1 replaces every eager load
   with an error and pass 2 re-runs with validation on; there `SelectManyBuilder.cs:146` →
   `IsSupportedSubquery` → the build-time simulation at `ExpressionBuilder.SqlBuilder.cs:207-225`
   refuses, and `BuildSequence` throws from inside `ProcessEagerLoadingExpression`.

### Why the queryable form survives, and what that measurement bought

`LoadWith(…).Take(1).ToList()` returns the correct rows on Sybase. Traced SQL
(`.build/.agents/issue5865-sql.txt`) shows why: it emits
`FROM (SELECT DISTINCT [t1].[ParentID] FROM (SELECT TOP 1 …) [t1]) [m_1] INNER JOIN [Child]` — two
levels, the join source unlimited. `First()` collapses to one level because `QueryHelper.IsLimitedToOneRecord`
recurses through a single derived source (`QueryHelper.cs:2284`) and matches `TakeValue: SqlValue { Value: 1 }`,
so `OptimizeDistinct` (`SelectQueryOptimizerVisitor.cs:1422`) drops the DISTINCT as redundant and
`MoveSubQueryUp` merges what is left. This is what makes `D-2`'s depth-1 predicate a decision rather
than an accident, and it is pinned by `TO-5`.

## P2 Success criteria

- **SC-1** The element form of eager loading returns the **full** detail collection on a provider with
  `IsJoinDerivedTableWithTakeInvalid` — compiled, non-compiled, sync, async, direct and remote. → TO-1, TO-2
- **SC-2** The queryable form (`Take(1).ToList()`), which is correct today, stays correct. → TO-3
- **SC-3** A query whose `FROM` clause holds a limited derived table **and** a second source (a join on
  that table source, or a sibling table) is rejected with
  `ErrorHelper.Sybase.Error_JoinToDerivedTableWithTakeInvalid` instead of returning short results. → TO-4
- **SC-4** No behaviour change on any provider that leaves the flag `false`. → TO-6
- **SC-5** The Sybase suite shows no failure that is not either pre-existing at the branch point or a
  test converted to `[ThrowsForProvider]` here. → TO-7

### Reconciliation against #5865's stated scope

#5865 asked for two things: the shape **rejected**, and *"a different strategy is selected"*. Both are
delivered — the second by `D-1`, which is what the first draft of this plan wrongly recorded as
impossible. No narrowing to disclose.

## P3 Constraints & anti-goals (M/L)

1. Public API outside `LinqToDB.Internal.*` unchanged; no signature changes, so no
   `PublicAPI.Unshipped.txt` entry and no `CompatibilitySuppressions.xml` refresh.
2. Generated SQL for providers that leave the flag `false` must not change — every edit is inside that
   flag's own `if`.
3. Anti-goal: **do not special-case general optimizer simplifications for one provider.** See `D-3`.
4. Do not weaken or delete the existing `VisitSqlJoinedTable` rule; 17 `[ThrowsForProvider]` sites rest on it.
5. No `[ActiveIssue]` gates and no provider exclusions as a remedy — a declared refusal is the house pattern.

## P4 Unknowns (M/L)

- **U-1** Does Sybase mis-handle a **FROM**-side limited derived table? — resolved-by probe: **yes**, arm A vs control B.
- **U-2** Does it need a `JOIN`, or any second source? — resolved-by probe: **any**; arm E (comma FROM) is equally wrong, arm D is correct.
- **U-3** Is a multi-table `FROM` reachable from real LINQ? — resolved-by **instrumentation**, not reasoning: a logging build over the whole Sybase suite recorded the rule firing 127× with one table and one join, 4× with one table and two joins, and **8× with `Tables.Count == 2` and no joins**. The comma-FROM arm is live, not defensive code.
- **U-4** Is the preamble validated today? — resolved-by source trace: **yes**; see `P1`. Refutes #5865's stated cause.
- **U-5** Does `KeyedQuery` work on Sybase? — resolved-by probe (`.build/.agents/issue5865-keyed.txt`): **yes**. `WithKeyedLoadStrategy()` *and* `WithUnionLoadStrategy()` both return the correct `Children = 2` for the element form. The 37 blanket `TestProvName.AllSybase` exclusions in `EagerLoadingStrategyKeyedQueryTests` sit next to `AllAccess` with no comment and had never been measured. This is the finding the whole design turns on, and it came from a critic objection (`P12` O-3).
- **U-6** Is `ResolveStrategy`'s condition too narrow — does some element-form shape miss the remap? — resolved-by probe: **no**. `IsLimited` logs identically (`True, False, True, False`) for a shape that is fixed and one that still fails, so it is not what separates them.
- **U-7** Then why does `Issue4596Test` still fail? — resolved-by probe on the fallback chain: `declined KeyedQuery reason=ComplexParentReference`, exactly twice (its two contexts). The remap fires, `KeyedQuery` declines at its documented limit, the chain falls back to `Default`, and the validator refuses. Designed behaviour, not a gap.
- **U-8** Cover `SkipValue` too? — resolved-by review: **yes, via `IsLimited`**. `SelectQueryExtensions.IsLimited` (`:56`) is `TakeValue is not null or SkipValue is not null`, it is the codebase's own name for this concept, it is already used in this very file (`SqlQueryValidatorVisitor.cs:206`), and it matches the error message's own wording — *"JOIN to limited recordset"*. (Raised by the user; the first draft hand-rolled `Select.TakeValue != null` at both sites.)
- **U-9** Does the new `FROM`-side check pre-empt another rule's message? — resolved-by measurement: **it did**. `DoubleOrderBy` reported the Sybase TOP message instead of `Error_OrderBy_in_Derived`. Fixed by `D-4`.

## P5 Decisions (M/L)

### D-1 — Remap `Default → KeyedQuery` in `ResolveStrategy` when the query is limited

- **chosen:** three lines in `ExpressionBuilder.ResolveStrategy`, beside the existing
  `CteUnion → KeyedQuery` remap: if the strategy is `Default`, the provider sets the flag, and
  `buildContext is FirstSingleBuilder.FirstSingleContext`, use `KeyedQuery`. It carries parent keys
  instead of joining, so the offending shape is never built.
- **narrowed in review from `buildContext.SelectQuery.IsLimited` to the element-operator context**
  (`P12` R-1, `P11` A-6). `IsLimited` also caught `LoadWith(…).Take(n)`, which does **not** produce the
  offending shape, and the keyed strategy writes the parent keys out as an N-way `UNION ALL` derived
  table — so `Take(300)` exhausted ASE's procedure cache where the merge base returned every detail up
  to `Take(1000)`. The discriminator is structural, not a heuristic: measured, `First()`/`Single()` build
  a `FirstSingleContext` and `Take(n)` a `TakeSkipContext`. Preferred over the available alternative of
  testing `TakeValue` for `SqlValue` vs `SqlParameter`, which holds only while `ParameterizeTakeSkip` is on.
- **rejected: set `SelectQuery.DoNotRemove` on the cloned parent from the eager-load builder.** Implemented
  and then withdrawn on the user's steer — *"просто не давай схлопувати підзапити в потрібному місці"*. It
  pokes one AST node from the builder to steer an optimizer decision made elsewhere.
- **rejected: guard the merge in `SelectQueryOptimizerVisitor.IsMovingUpValid`.** Implemented and
  **measured insufficient**: instrumentation showed the guard firing (twice) and the shape reappearing
  anyway, because `OptimizeDistinct` then strips the DISTINCT off the surviving wrapper — `IsLimitedToOneRecord`
  recurses into the limited inner query — after which the wrapper is trivial and is inlined on a later pass.
  Holding the shape would take a second guard inside `OptimizeDistinct`, i.e. two general simplifications
  specialised for one provider (`P3` anti-goal 3).
- **rejected: emit a different SQL shape for Sybase.** Probes F and G refute both rewrites.
- **why this:** it is what #5865 asked for, it lives where strategy remapping already lives, it needs no
  optimizer surgery, and `KeyedQuery` is measured working on Sybase (`U-5`).
- **failure mode of the choice:** when `KeyedQuery` itself declines (`ComplexParentReference`), the chain
  falls back to `Default` and the query is refused rather than silently wrong. Observed once in the suite
  (`Issue4596Test`, `U-7`). And the keyed path is itself bounded on Sybase: with no `VALUES`, its key
  table is an N-way `UNION ALL` whose SQL text grows with the key count, so an element-operator query is
  safe (one key) but anything routed here with hundreds of keys would hit the procedure cache — which is
  exactly why the remap is confined to the element operators.

### D-2 — Extend the validator rule to the `FROM` side, at depth 1 only

- **chosen:** in `VisitSqlFromClause`, fire when the flag is set and some `SqlTableSource` in
  `element.Tables` is a limited `SelectQuery` while the `FROM` clause has a second source (that table
  source carries joins, or `Tables.Count > 1`). Leave `VisitSqlJoinedTable` untouched.
- **rejected: `VisitSqlTableSource`.** More local, but a table source cannot see its siblings, so it
  cannot express `U-2`'s comma-join arm — which `U-3` measured firing 8 times.
- **rejected: walking through wrappers to find a limited query at any depth.** It would reject the
  queryable form, which is correct today (`P1`, *Why the queryable form survives*). Depth 1 is the point.
- **why this:** the flag's own doc says *"any JOIN to subquery which has TOP"* — "any" already claims
  both sides; the rule under-implemented its own contract.
- **failure mode of the choice:** a query correct by accident — outer cardinality already ≤ the limit —
  now throws. Two tests moved to a declared refusal; both are `EXISTS`-shaped, and review measured that
  `EXISTS` is **not** invariant under this defect, so for those two the refusal is a correctness fix
  rather than a cost. See `P10`.

### D-3 — Keep the optimizer untouched

- **chosen:** revert both optimizer experiments; `SelectQueryOptimizerVisitor.cs` is unchanged against HEAD.
- **why this:** the two simplifications involved (`OptimizeDistinct`'s redundant-DISTINCT drop and
  `MoveSubQueryUp`'s merge) are correct everywhere; the shape they jointly produce is only wrong on one
  provider, and the strategy choice is a cheaper and more honest place to express that.
- **failure mode of the choice:** a hand-written `FROM (limited) JOIN` query still reaches the provider
  and is refused rather than rewritten. That is `D-2`'s job and is the correct outcome per probes F/G.

### D-4 — Run the new check after the descent, guarded on `IsValid`

- **chosen:** place it after `base.VisitSqlFromClause`, under `if (IsValid && …)`.
- **rejected:** an early return at the top of the method, which is where it was first written.
- **why this:** a source already refused for its own reason keeps reporting that reason. It fixes the
  `DoubleOrderBy` message flip (`U-9`) and subsumes the critic's `_fakeJoin` objection (`P12` O-4): the
  APPLY check runs during the descent and short-circuits, so a synthesised join never reaches this rule.
- **failure mode of the choice:** rule precedence is now positional. A future reordering of the descent
  would silently change which message a doubly-invalid query reports.

## P6 Edit-points

- **E-1** `Internal/Linq/Builder/ExpressionBuilder.EagerLoad.cs:ResolveStrategy` — `Default → KeyedQuery`
  remap + XML doc restating it. → TO-1, TO-2, TO-3
- **E-2** `Internal/SqlQuery/Visitors/SqlQueryValidatorVisitor.cs` — `HasJoinedLimitedDerivedTable` helper
  + the guarded call at the end of `VisitSqlFromClause`. → TO-4, TO-5, TO-6
- **E-3** `Internal/SqlProvider/SqlProviderFlags.cs:IsJoinDerivedTableWithTakeInvalid` — XML doc restates
  SC-3: either side of the join, and a multi-table `FROM`. → TO-4
- **E-4** `Tests/Linq/Linq/CompileTests.cs`, `CompileTestsAsync.cs` — drop the Sybase exclusions from
  `ElementFormLoadWithTest`, `ElementFormLoadWithThenLoadTest`, `ElementFormLoadWithAsyncTest`. → TO-1
- **E-5** `Tests/Linq/Linq/EagerLoadingTests.cs` — `ElementFormLoadWithReturnsAllDetails` and
  `LimitedFormLoadWithReturnsAllDetails`. → TO-2, TO-3
- **E-6** `Tests/Linq/Linq/WhereTests.cs:Issue_SubQueryFilter1/2`,
  `Tests/Linq/Linq/QueryableAssociationTests.cs:Issue4596Test` — `[ThrowsForProvider]`. → TO-7
- **E-7** `Tests/Linq/Linq/JoinToLimitedTests.cs` — `JoinFromLimited`, `CrossJoinFromLimited`: the
  fixtures that make the rule's two arms sensitive to the defect rather than merely to its refusal. → TO-5
- **E-8** `Tests/Linq/Linq/EagerLoadingStrategyKeyedQueryTests.cs` — remove the 37 Sybase
  exclusions. → TO-8

## P7 Impact map (M/L)

| Row | Verdict |
|---|---|
| **Writers of `IsJoinDerivedTableWithTakeInvalid`** — `Grep` over `Source/`: declaration + `GetHashCode`/`Equals`, `SybaseDataProvider.cs:56` (only `= true`), `SqlQueryValidatorVisitor.cs:355` (only reader before this branch). | covered by E-1/E-2/E-3 — blast radius is Sybase only |
| **Callers of `SqlProviderHelper.IsValidQuery`** — `ExpressionBuilder.cs:297`, `ExpressionBuilder.SqlBuilder.cs:217`, `BasicSqlOptimizer.cs:1196`, `SelectQueryOptimizerVisitor.cs:3747/3760/3773/3802`. Every one already branches on `false`; a stricter rule makes them decline more often, never mis-handle a new value. | covered by E-2. Note the critic's correction (`P12` O-5): declining there **keeps** the join, which is then refused at `:297` — a stricter validator cannot turn a wrong query into a correct one, only into a refusal |
| **Callers of `ResolveStrategy`** — `CompleteEagerLoadingExpressions` only, once per expression set. Its result feeds the `CteUnion → KeyedQuery → Default` chain, which already handles a declining strategy. | covered by E-1; the decline path is exercised by `Issue4596Test` (`U-7`) |
| **`ThrowsForProvider` sites bound to `Error_JoinToDerivedTableWithTakeInvalid`** — 17 before this branch across `Issue461Tests` (×4), `JoinToLimitedTests` (×2), `DefaultIfEmptyTests` (×2), `AssociationTests`, `ConvertExpressionTests`, `ElementOperationTests`, `SelectTests`, `SelectScalarTests`, `SelectQueryTests`, `InsertTests` (×2), `UpdateFromTests`. A **wider** rule cannot stop them throwing. | out-of-scope; re-verified by TO-7 |
| **Sites bound to `Error_OUTER_Joins`** — the negative subjects at risk from a message flip, ~25 across `ElementOperationTests`, `ConvertExpressionTests`, `EagerLoadingTests`, `ConditionalTests`, `ConcatUnionTests`, `GroupByTests`, `JoinTests`, `StringJoinTests`, … | covered by D-4 and by TO-7's diff, which shows none of them moved |
| **Serialized / wire shapes** — `SqlProviderFlags` is `[DataMember]`-annotated and crosses `LinqService`; no member added, removed or reordered, only an existing flag's interpretation widens, and both ends run the same build. `.LinqService` contexts are in every run below. | out-of-scope |
| **Baselines** — `BaselinesPath` is CI-only. Sybase SQL changes for every element-form eager load (now keyed) and for shapes the optimizer no longer builds. | covered by G-02 — the PR's baselines branch is the artifact |

## P8 Test obligations (M/L)

- **TO-1** *(SC-1, red→green)* `CompileTests.ElementFormLoadWithTest`, `…ThenLoadTest`,
  `CompileTestsAsync.ElementFormLoadWithAsyncTest` with the Sybase exclusion removed. Red arm observed
  **for the right reason** before the fix: `Has.Count.EqualTo(2)` → got 1, not an exception.
- **TO-2** *(SC-1, red→green)* `EagerLoadingTests.ElementFormLoadWithReturnsAllDetails` — the plain,
  non-compiled shape #5865 lists as not verified. Same red arm.
- **TO-3** *(SC-2, control)* `EagerLoadingTests.LimitedFormLoadWithReturnsAllDetails` — the queryable
  form on **Sybase**. Discriminating input: it is the shape whose two-level SQL is correct today, so a
  predicate that walked through wrappers (`D-2` rejected alternative) reddens it while TO-1/TO-2 stay green.
- **TO-4** *(SC-3, red→green)* the `FROM`-side rejection itself, via `Issue_SubQueryFilter1/2` and
  `Issue4596Test` under `[ThrowsForProvider]`. Red arm = the queries succeed silently before the change.
- **TO-5** *(SC-3, red→green)* `JoinToLimitedTests.JoinFromLimited` and `CrossJoinFromLimited` — the
  join arm and the comma-`FROM` arm (`Tables.Count > 1`, no joins), each reading **two** rows out of a
  source limited to one, so a TOP escalated to the joined result returns one. Both carry
  `Assert.That(exp.Count(), Is.EqualTo(2))` on the expected side so the fixture fails loudly if the
  seed data ever stops discriminating. **Mutation recorded:** with the rule commented out, both fail on
  `Expected and result lists are different. Length` — a data mismatch, not a missing exception.
- **TO-6** *(SC-4, control)* the same fixtures plus `ElementFormLoadWithReturnsAllDetails` on
  `SQLite.MS` / `SQLite.MS.LinqService` return full data. **Mutation recorded:** deleting the
  `_providerFlags.IsJoinDerivedTableWithTakeInvalid` conjunct reddens all six SQLite cases with the
  rule's own exception; restoring it returns 8/8 green. The guard is therefore load-bearing and
  confined to the flag.
- **TO-7** *(SC-5, characterization)* full `Sybase.Managed` suite before and after, diffed by test id.
- **TO-8** *(new, characterization)* `EagerLoadingStrategyKeyedQueryTests` on Sybase, whose 37 blanket
  exclusions this branch removes because `D-1` makes Sybase depend on that strategy: **76/76 pass**.
- **TO-9** *(new, red→green; review R-1)* `EagerLoadingTests.LimitedFormLoadWithManyParents` — 300 masters
  × 2 details, `LoadWith(…).Take(300).ToList()`, asserting 300 masters and 600 details. The parent count
  is the discriminating input: it must stay above ASE's procedure-cache threshold (~240 keys measured),
  or the fixture passes under either strategy. **Mutation recorded:** restoring `IsLimited` in place of
  the `FirstSingleContext` test reddens it with `AseException: There is not enough procedure cache to run
  this procedure, trigger, or SQL batch` — the review's reported error verbatim — and the narrowed
  condition returns it to green. Carries no `OrderBy`: that lands in the preamble's derived table, which
  Sybase refuses under `Error_OrderBy_in_Derived` for its own, pre-existing reason, and the count
  assertions need no ordering.

## P9 Verification gates

Recorded against the working tree as of the final Sybase run; re-derive before the PR.

- `G-01`: **pass, with one gap named below** — TO-1/TO-2/TO-3: 25/25 on `Sybase.Managed` + `SQLite.MS`,
  both direct and `.LinqService`. TO-4: green via `[ThrowsForProvider]`. TO-5 and TO-6: green with
  their mutations recorded. TO-7: below. TO-8: 76/76.
  **Gap:** no single full-suite run contains *both* the fix and the un-gating — the two attempts were
  eaten by a Sybase stall (see `P10`). The strongest evidence is the clean 8785/12 full run plus the
  76/76 and 1007/1007 focused runs on top of it. CI is the first place all of it runs together.
- `G-02`: **blocked** — baselines are CI-only; the PR's baselines branch is the artifact.
- `G-03`: n/a — no new public surface.
- `G-04`: n/a — no API surface change.
- `G-05`: **pass** — `dotnet build Source/LinqToDB/LinqToDB.csproj -c Release -f net10.0` and
  `-f netstandard2.0` both succeed (needs `-p:NuGetAudit=false`; `Microsoft.Build.Tasks.Git` 10.0.301
  carries an advisory that fails restore under warnings-as-errors, unrelated to this branch).
- `G-06`: **pass** — `SelectQueryOptimizerVisitor.cs` reverted to HEAD; no unrelated reformatting.
- `G-07`: **pass** — `Tests/Tests.Playground/TestTemplate.cs` must be reverted before staging (currently dirty).
- `G-08`: **pass** — cross-cutting core change resting on red→green plus two full-suite diffs.
- `G-09`: — not yet run.

**TO-7 result.** Baseline (branch point): 8775 total, 12 failed — all `ContainsTests`, the recorded
pre-existing Sybase set. Final: 8785 total, 18 failed. Diff by test id: **6 new, 0 gone**, being
`Issue_SubQueryFilter1`, `Issue_SubQueryFilter2` and `Issue4596Test`, each on `Sybase.Managed` and
`Sybase.Managed.LinqService` — all three converted to `[ThrowsForProvider]` by `E-6`. Intermediate
measurements on the way: validator alone 49 failed (37 new); after `D-4` 47; after `D-1` 18.

## P10 Adjudicated (M/L)

- **Refusing the two `EXISTS`-shaped queries is a correctness fix, and this entry previously said the
  opposite.** `Issue_SubQueryFilter1/2` put a `First()` subquery beside another `FROM` source. The
  earlier text argued the escalated `TOP` is harmless there because only emptiness matters and ASE
  cannot empty a non-empty set — **refuted** in review (`P12` R-2) with a measured ASE counter-example:
  with `P(1,2,3)` and `E(1,'A'),(2,'B'),(3,'B')`, `EXISTS(SELECT * FROM E e, (SELECT TOP 1 id FROM P) t
  WHERE e.name='B' AND e.id=t.id)` returns **true** where the correct answer is **false**, because ASE
  does not apply the `TOP` before the join predicate. So `EXISTS` is not invariant, the refusal is
  required rather than merely conservative, and the "exempt `EXISTS` later" idea the old wording invited
  would reintroduce wrong answers. The invariance claim was reasoned, never run — the failure mode
  [`evidence-discipline.md`](../../docs/evidence-discipline.md) names for a rationale written for one's
  own design choice.
  What survives from the old entry is the coverage observation, which was measured: `AssertQuery` skips
  its comparison when both sides are empty (`TestBase.AssertQuery.cs:465`), and here `Patient` has 1 row,
  `Any(John)` is false, `Any(Tester)` is true and both queries return 1 row — so the tests did compare
  real data, but with one `Patient` row a correct and a mangled plan give the same answer, so they never
  covered the shape. `JoinToLimitedTests` does.
- **The 37 `EagerLoadingStrategyKeyedQueryTests` Sybase exclusions are removed in this branch.** They
  sat beside `AllAccess` with no comment and had never been measured; with `D-1` making Sybase depend
  on the keyed strategy, zero coverage was not tenable. Measured 76/76 green (TO-8). Removed with one
  `replace_all`, not by hand; `IsCteSupported` at `:1740` names Sybase for a real reason (no CTE) and
  is untouched.
- **`Issue4596Test` is refused, not fixed.** `KeyedQuery` declines it (`ComplexParentReference`) and no
  strategy can express it on Sybase. Fixing `KeyedQuery`'s parent-reference limit is out of scope.
- **Sybase stalls, and it is not this branch.** Two full-suite runs froze at ~93 % (8288/8863) with the
  heartbeat stuck and one DML test marked `[slow] still running after 8m` — `UpdateTestWhere`, then
  `Enumerable_Upsert` — the second on a **freshly created** container, so leftover locks from killed
  runs are ruled out. The maintainer confirms it is a known condition of this container. Attribution
  was settled by isolation rather than a control run: `Tests.xUpdate` alone is 1007/1007 in 72 s and
  the newly enabled fixture alone is 76/76. Likewise `Issue4596Test`, which hung twice when run alone
  earlier, completes 2/2 in 2m06s on the clean container — nothing reproducible to compare against
  `master`, so no such comparison was made.

## P11 Amendments (M/L)

- **A-1** `E-1` replaced the plan's original single-edit design after `U-5` measured `KeyedQuery` working
  on Sybase. The first design refused the element form outright and converted 18 test methods to
  `[ThrowsForProvider]`; the user chose the strategy-remap direction when offered the two. `P2`'s
  criteria were rewritten from "is rejected" to "returns the full collection", and the disclosure that
  #5865's second clause was unimplementable was withdrawn.
- **A-2** `D-3` — both optimizer approaches (`DoNotRemove` from the builder; the `IsMovingUpValid` guard)
  were implemented, measured, and **abandoned**, not deferred. The `IsMovingUpValid` guard is refuted by
  measurement, not by preference: it fires and the shape reappears.
- **A-3** `U-8` — both new sites moved from `Select.TakeValue != null` to `SelectQueryExtensions.IsLimited`
  on the user's prompt. The pre-existing `VisitSqlJoinedTable:355` check still uses the hand-rolled form;
  left alone deliberately (an unmodified line, and the divergent input — `Skip` in a Sybase derived
  table — is unreachable), but the asymmetry is now in one rule and should be raised in review.

- **A-4** `E-7` added after the user pushed back on `P10`'s claim that the two `EXISTS` tests were
  adequate coverage — *"тоді треба зробити тест чутливим"*. Those two were thought unable to be made
  sensitive, on an `EXISTS`-invariance argument review later refuted (`P12` R-2); either way the
  sensitivity belonged on the shape itself, so it was moved to two new fixtures over
  the shape itself, each with a guard against the seed data drifting into an insensitive state.
- **A-5** `E-8` added on the user's decision — *"якщо вони почали працювати, то так"* — after `U-5`
  measured the keyed strategy working on Sybase. `TO-8` is its verification.

- **A-6** `D-1` narrowed from `IsLimited` to `FirstSingleBuilder.FirstSingleContext` in response to
  review R-1, with `TO-9` as its guard. `E-1` is unchanged as an edit-point; the condition inside it is.
- **A-7** `P10`'s `EXISTS` entry and `D-2`'s failure mode rewritten after review R-2 refuted the
  invariance argument they rested on. The entry now reads the other way: the refusal is required.
- **A-8** Two master merges landed on this branch while it waited for review (2026-12-07, 2026-12-09;
  196 then 13 commits). The first had three conflicts, all in test files; resolution is in that merge
  commit's message. Of note for a future reader: master narrowed the Access exclusion in
  `EagerLoadingStrategyKeyedQueryTests` to `AllNativeAccess` and added four **new** tests there that
  exclude Sybase themselves — those four are master's behaviour and were deliberately left alone
  ([`AGENTS.md`](../../AGENTS.md) → stay in scope). Also: `LatestTargetFramework` is now `net11.0`, so
  `-c Testing` no longer builds `net10.0`.

## P12 Critic verdict (M/L)

**weak** (`plan-critic`, run on a different model). Objections and dispositions:

- **O-1 — the exception's path was described wrongly.** Accepted; `P1` now carries the two-pass build and
  the `SelectManyBuilder` simulation. `SC` outcomes were unaffected.
- **O-2 — `P1` row G over-generalised, and no `P8` row guarded the Sybase-side symmetry.** Accepted;
  `TO-3` now requires the queryable-form control, which had been added ad hoc.
- **O-3 — the `KeyedQuery` rejection rested on a false premise.** Accepted, and it turned out to be the
  most valuable objection in the review: probe F says nothing about `KeyedQuery`, which never emits `TOP`
  in a subquery. Measuring it (`U-5`) changed the whole design.
- **O-4 — the predicate counted `_fakeJoin`.** Accepted; resolved structurally by `D-4` rather than by a
  special case.
- **O-5 — `U-5`'s "bonus" was inverted.** Accepted; `P7` row 2 now states that a stricter validator can
  only produce a refusal.
- **O-6 — counts and paths wrong** (3 Sybase-excluded methods not 4; 17 sites not 15; the `.trx` path).
  Accepted and corrected throughout.
- **O-7 — `TO-1`/`TO-2` conflated engine-level and provider-level.** Accepted; obligations rewritten.
- **O-8 — the dispatch premise was stale and a `ProbeLog` debug hook was in the tree.** Accepted; all
  instrumentation is removed and `git diff Source/` shows three files.

## PR review round 1 (2026-10-10 / 2026-10-12, both agentic)

All three findings accepted and fixed on 2026-12-09; measured, not reasoned.

- **R-1 — MAJ001 (igor-tkachev):** `IsLimited` also caught `LoadWith(…).Take(n)`, routing a correct query
  into the keyed strategy, whose Sybase key table is an N-way `UNION ALL`. Reported: `Take(300)` throws
  on procedure cache where the merge base returned every detail up to `Take(1000)`. Reproduced here
  verbatim by mutation. Fixed by `A-6`'s narrowing; guarded by `TO-9`. Of the two remedies the finding
  offered, the element-operator restriction was taken rather than "let Default build and fall back",
  because `Default`'s refusal arrives as a throw from `SelectManyBuilder`, not as the `null` the fallback
  loop reads — so that route would need the dispatcher taught a new terminal transition as well.
- **R-2 — MIN002 (igor-tkachev):** the `EXISTS`-invariance claim in the `WhereTests` comment is false,
  shown with an ASE counter-example. Comment replaced with the finding's own suggestion; `P10` and `D-2`
  rewritten (`A-7`). This is the one finding that made the branch's position *stronger*.
- **R-3 — MIN001 (MaceWindu):** new value assertions used NUnit `Assert.That`; the repo standard is
  Shouldly. Converted in `JoinToLimitedTests` (which also gained the `using`) and in the two
  `EagerLoadingTests` fixtures; the two `Assert.EnterMultipleScope()` blocks became plain Shouldly
  chains, matching what master's own new tests in that file do.

After the fixes: 370/370 on `Sybase.Managed` + `SQLite.MS`, both direct and `.LinqService`.

## CI round 2 (2026-12-09, first full matrix over fix + un-gating + round-1 fixes)

Azure `test-all` [26942](https://dev.azure.com/linq2db/linq2db/_build/results?buildId=26942) is green —
258 710 passed, 0 failed — but proves only SQL Server and the CLI: its `Lin` job is an 8-second no-op now
that the Linux providers run on GitHub Actions. **Read both halves; the Azure green alone would have
reported this branch as clear.** The provider matrix is GHA run
[48277087014](https://github.com/linq2db/linq2db/actions/runs/48277087014) (`tests #5900`), and it is red on
1 leg of 26 with exactly 2 failures.

- **C-1 — `JoinTests.SqlLinqCrossJoinSubQuery` (`Sybase.Managed`, `Sybase.Managed.LinqService`).** Not a
  regression: the test carried `[ActiveIssue(5895, ErrorMessage = "Assert.That(resultList,
  Has.Count.EqualTo(expectedList.Count))")]`, i.e. it was gated on *the silent truncation this branch
  refuses*, with #5895's own measurement in `Details` ("returns 10 rows where 70 are due"). `D-2`'s
  FROM-side rule turns that assertion failure into
  `ErrorHelper.Sybase.Error_JoinToDerivedTableWithTakeInvalid`, so the gate's expected message stopped
  matching. Converted to a declared refusal (`ThrowsForProvider`), keeping the measurement as a comment.
  #5895 is #5865's sibling — same root, filed separately — and the PR now claims it: the refusal is the
  only resolution ASE admits, since it has no window function to page with and clearing
  `IsDerivedTableTakeSupported` stops the query translating at all (both facts measured in #5895 itself).
- **C-2 — `Layout sweep` (`build` workflow, run
  [48276351761](https://github.com/linq2db/linq2db/actions/runs/48276351761)) fails on `-FailOn
  chains,regionBlocks`,** all hits on this branch's own added lines: two `#region` blocks
  (`EagerLoadingTests`, `JoinToLimitedTests`) and seven one-line call chains. Plus two non-blocking
  `issueNamedMembers` warnings on `Issue5865Master` / `Issue5865Detail`, which is testing.md's *Naming in
  a feature fixture* rule. Fixed: regions removed (the region title folded into the comment so "FROM
  side" survives), chains split one call per line, types renamed `ManyParentsMaster` /
  `ManyParentsDetail`. The two limited FROM-side sources in `JoinToLimitedTests` are hoisted into locals
  rather than split inside the `from` clause, which query syntax cannot indent sanely.
  **Gate obligation added:** `test-diff-sweep.ps1 -IncludeWorkingTree` must read 0 on `chains`,
  `regionBlocks` and `issueNamedMembers` before a push. It was never run on this branch — the sweep is an
  author-side gate in definition-of-done.md, and CI is what caught it.

Left alone deliberately: 37 `narrowedWithoutReason` warnings on the
`[DataSources(TestProvName.AllNativeAccess)]` lines in `EagerLoadingStrategyKeyedQueryTests`. Those are
the sites `A-5` un-gated — the diff only removed `AllSybase` from them. Master never carried a reason for
the Access exclusion and the fixture has no note explaining it, so a reason line here would be invented
rather than recorded. Non-blocking category.

What the red leg also cost: its `Rebase test baselines branch` step is skipped on a failure, so run
48277087014 produced no `baselines/pr_5900` update. Baselines need a green `test-all`.

After C-1/C-2: `SQLite.MS` 19/19 and `Sybase.Managed` 20/20 over the six touched tests, each name
confirmed `passed` in the detailed log rather than inferred from a green summary.

## Review round 2 (2026-12-09, MaceWindu + igor-tkachev, relayed by the desktop CI monitor)

Both reviews are agentic, and they contradict each other on one point — so every claim below was
re-derived locally before acting on it. Three inline threads (MIN001 Shouldly, MAJ001 the
`LoadWith(...).Take(n)` remap, MIN002 the `WhereTests` EXISTS comment) were already closed by
`4eb5f7fd1f`; confirmed by `git blame` on the lines each names, then replied in-thread and resolved. Two
points from the review *summaries* were still open:

- **R-1 — the control's comment stated a provider fact that is false.**
  `LimitedFormLoadWithReturnsAllDetails` said Sybase "handles correctly" the two-level
  `FROM (SELECT DISTINCT ... (SELECT TOP n ...)) JOIN` shape. It does not: ASE does not keep that `TOP`
  local either, so the detail preamble over-fetches, and the answer survives only because details of
  parents that were never loaded are dropped on attach. Comment rewritten to say that. The suggested
  *Sybase control test* stays declined, for the reason igor gave: it would pin the over-fetch, which is
  not the behaviour this branch owns.
- **R-2 — #5939's three `Select_KeyedQuery_*IsPerParent` fixtures: `AllSybase` removed on measurement.**
  One review holds a per-parent limit inexpressible on a provider with neither APPLY nor window
  functions — and Sybase does declare `IsWindowFunctionsSupported = false`, so that premise applies to
  it; the other measured 10/10 passing with the exclusion removed. Settled by running it rather than by
  picking a reviewer: with `AllSybase` dropped from the three `[DataSources]` parameters,
  `EagerLoadingStrategyKeyedQueryTests` is 122/122 on `Sybase.Managed` and 126/126 on `SQLite.MS`, and
  all ten Sybase cases appear as `passed` in the detailed log — `Select_KeyedQuery_DetailTakeIsPerParent`
  under `Default`, `KeyedQuery` *and* `CteUnion`, both association fixtures direct and over
  `LinqService`. The fixtures can disagree: each compares per-parent `Take(2)` content company by
  company, so a limit escalated to the whole batch fails them. `AllNativeAccess` left in place — no
  evidence either way there, and Access is outside this branch.

Open question left by R-2, recorded rather than resolved: *what* shape ASE actually executes for a
per-parent `Take` without APPLY or window functions was not traced. The un-gating rests on the
measurement, not on a mechanism — so if these three fixtures ever regress on Sybase, start by dumping
their SQL rather than assuming the gate was removed carelessly.

Commit `5c6ab212`. The matrix in flight at the time (Azure 26956, GHA
[48338688960](https://github.com/linq2db/linq2db/actions/runs/48338688960)) predates it, so `test-all`
was re-triggered on the new head.

## CI round 3 (2026-12-23) — the batch shape the FROM-side rule also refuses

`tests #5900` run [51322652175](https://github.com/linq2db/linq2db/actions/runs/51322652175) on head
`08e2e58ec2` is red on one leg with exactly one failing fixture:
`QueryBatchTests.ExplicitBatchReadsEachPart` on `Sybase.Managed` and `Sybase.Managed.LinqService` — 710
cases over 226 sites in the `Lin u_YdbSybase` log, one `failure` group, the other 706 sites gate-holds.
`LinqToDBException: The LINQ expression could not be converted to SQL`, additional details `Feature not
supported by database: database has issue with JOIN to limited recordset`, raised out of
`QueryBatch.ExecuteAsync` (`QueryBatch.cs:305`).

**Attributed against an artifact, not by reasoning.** `git log -S 'ExplicitBatchReadsEachPart'` puts the
test in `b7df54065a` (#6299). The same `Lin u_YdbSybase` leg of run
[51314686639](https://github.com/linq2db/linq2db/actions/runs/51314686639) — a round on a branch without
`D-2` — is `success`, and the test appears there neither as failed nor as skipped while the fixture's
sources are in that branch, so it passes on master and the red is this branch's. MTP lists only failed and
skipped tests, so absence from a green log *is* what passing looks like — but it only means that once the
fixture has been confirmed present, which is the step that turns the inference into evidence.

**Mechanism.** `QueryBatch.BuildQuery` (`QueryBatch.cs:504`) projects every part into one nested
`ValueTuple`, so a batch is a single statement. Two parts that read one entity with `First()` therefore
stand as two limited derived tables side by side in one `FROM` — `element.Tables.Count > 1`, exactly
`D-2`'s `hasSiblingSource` branch, and a shape `VisitSqlJoinedTable` never saw. No eager loading is
involved: the batch root is FROM-less, which is why the test already excluded `AllNativeAccess`.

**Not narrowed, declared.** For this shape the escalated `TOP` is demonstrably harmless — `TOP 1` beside
`TOP 1` in a FROM-less root is a one-row cross product, and the master-green leg above shows the asserted
values coming back. The validator still cannot act on that: it reads a `FROM` clause, not cardinalities,
and the same shape with an inner `ORDER BY` or a `TOP n` changes *which* rows survive. Narrowing the rule
to "harmless pairs" means re-deriving #5895's defect from inside the validator, so the refusal stands and
the test declares it with `[ThrowsForProvider]`, beside the sibling `StrictValueReadsReadAsThePartAlone`
that already declared the join form. `QueryBatch`'s own XML doc (`QueryBatch.cs:218`, `:282`) already names
`LinqToDBException` for "the provider cannot translate the parts as one statement", so no published
contract moved. The capability loss — a Sybase batch with two or more entity parts — is carried by
[#6757](https://github.com/linq2db/linq2db/issues/6757) (Task, Backlog), which proposes running the refused
parts as round-trips of their own and records both fix candidates with their costs.

Local verification stopped half-way on purpose: `SQLite.MS` is 5/5 on the fixture; the Sybase half was left
to CI because the Docker daemon on this machine would not start, and that was said rather than papered over.

## Review round 3 (2026-12-23, igor-tkachev, agentic and self-declared non-authoritative)

Two nits, both accepted:

- **NIT001 — a comment named the wrong flag.** `JoinTests.cs:1872` read `IsDerivedTableTakeSupported is
  cleared`; the rule this branch adds keys off `IsJoinDerivedTableWithTakeInvalid`, which is *set*.
  Corrected.
- **NIT002 — nine of the forty Access exclusions are idle.** Round 2 left the `narrowedWithoutReason`
  warnings on the bare `[DataSources(TestProvName.AllNativeAccess)]` lines alone; a later round filled all
  forty sites with one scripted reason line ("the keyed strategy builds the parent keys as a FROM-less
  `SELECT … UNION ALL`, which native Access rejects"). Measured against the ACE run taken with the
  exclusions lifted, that reason holds for 31 members and is idle for 9 — the `Fallback` / `EmptyMaster` /
  `NestedTwoLevel` / orphan-FK cases, where the keyed strategy never writes the key table at all. Exclusion
  *and* reason line removed on those nine by script (`drop-idle-access-exclusion.ps1`: bottom-up, BOM and
  CRLF preserved explicitly, throwing rather than guessing on an unrecognised attribute form);
  `narrowedSets` 40 → 31.

**A reason line is a claim about a gate, and a gate nobody measured may not be doing anything.** The nine
idle exclusions are the cost of round 2's decision to annotate rather than measure — the annotation made
the sweep green while leaving nine tests excluded from a provider they pass on. The order that works is
measure, then annotate what the measurement says.

That measurement has a stated limit: it covers **ACE through ODBC only** — the Jet ODBC driver is absent
locally (`IM002`) — while `AllNativeAccess` also covers MDB and both OLE DB variants. The four Access legs
of the next round were named as the confirmation, with the rule that a red leg gets its exclusion back
carrying the reason that actually applies. They came back green.

Commits `d13060a45c` (the batch refusal) and `fa002a1a84` (both nits). The round on `fa002a1a84` — Azure
[27604](https://dev.azure.com/linq2db/linq2db/_build/results?buildId=27604), GHA `build`
[51395790496](https://github.com/linq2db/linq2db/actions/runs/51395790496), `tests #5900`
[51396264473](https://github.com/linq2db/linq2db/actions/runs/51396264473) — is green throughout, with
`tests [all]` reporting *All legs passed*. The PR sits at `MERGEABLE / BLOCKED`, blocked on review alone.
