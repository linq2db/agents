# Gap ledger — issue/6303-fix-interceptor-cache-key (PR #6444)

## Round 1 — reviewed HEAD 8cfd32eb8f0e6fe7a3a8a38b97c3a779e919c202

No work plan on this branch (no-plan); no P9 record. Attribution names the block a Tier L plan would have needed (query-cache keying across three context types + remote, new public API).

- **MIN001** (#4266 snapshot only for the exact base `[SqlQueryDependent]`) — GAP-02 — unprobed assumption "a subclass has a custom ObjectsEqual that expects its own collection type", encoded as `attribute.GetType() == typeof(SqlQueryDependentAttribute)` (`ExpressionCacheManager.cs` diff :207-215); a P4 row with a sealed no-override subclass mutated in place returns [1, 2] (pr6444-proofs.md P1); second class GAP-05, no TO-n with a user-defined subclass — — — preventable: partly
- **MIN002** (`IInterceptorCacheKey` doc omits null-key meaning, read time, breach consequence) — GAP-01 — no D-n for the new public contract named what `null` means; the meaning lives only in `HasUntrustedQueryInterceptor`'s `is not IInterceptorCacheKey` (`InterceptorInternalExtensions.cs:134-142`), which EF Core and F# rely on; breach consequence is in the PR body's Cons, not the doc; second class GAP-08, `definition-of-done.md:14` had no D-n to check against — G-03 — preventable: yes
- **MIN003** (remote configuration-ID resets / UseOptions restore have no failing test) — GAP-05 — P8 needed a TO-n per context-type edit (`RemoteDataContextBase` Remove reset, scope restore), each proven by a mutation reverting that edit; the covering tests are `IncludeDataSources(false, …)`; mutation A turns no query-interceptor arm red, mutation B one (proofs P2) — G-01 — preventable: yes
- **SUG001** (per-stage invocation contract missing on `IQueryExpressionInterceptor`; `IEntityBindingInterceptor` contract absent) — GAP-03 — P7 had no row for each extension-point interface whose invocation frequency changes, carrying the per-stage delta; the PR body's "Interceptor without a key" list was that delta, only the keyed remark reached `IQueryExpressionInterceptor.cs:8-11`, `IEntityBindingInterceptor.cs` not in the diff; second class GAP-08 (`definition-of-done.md:14`) — G-03 — preventable: yes
- **SUG002** (no `IEntityBindingInterceptor` add/remove after the ID is computed) — GAP-05 — `IsTranslationInterceptor` admits two entries (`InterceptorInternalExtensions.cs:75`); `work-plan.md:164` gives each admitted entry a TO-n + removal mutation; only `IQueryExpressionInterceptor` is tested after the ID is computed; mutation turns 6/6 ported arms red (proofs P3) — G-01 — preventable: yes
- **SUG003** (`HasPlainValueEquality` guard untested) — GAP-05 — closed type-keyed admission predicate; rejected side (struct whose IEquatable<T>.Equals differs from Equals(object)) needed a TO-n + mutation (`work-plan/SKILL.md:99`, `work-plan.md:164`); code "taken from #6314" without #6314's `BakedStructValueComparedAsBefore`, which goes red under the mutation (proofs P4) — G-01 — preventable: yes
- **SUG004** (nothing pins that default EF Core and F# interceptors stay keyed) — GAP-05 — the body claim "EF Core's default setup is keyed and pays nothing" needed a TO-n per built-in implementer of the opt-out (cache-miss or QueryFilter-stage call count); `CustomImplementationRewritesAreNotShared` covers only the keyless side — G-01 — preventable: yes
- **NIT001** (`InterceptorsTests.cs` one-line/nested chains; new `#region`) — GAP-08 — `test-diff-sweep.ps1` gate at `definition-of-done.md:11` applies plan or not; at head it reports 14 chains + 11 nested in this file (every cited site but 1941), so not run or hits ignored; second class GAP-07, `#region` rule (`testing.md:641`) has no detector — G-01 — preventable: partly
- **NIT002** (`CachingTests.cs` chains, nested DataOptions, one-line query syntax, Description #4266 vs #5810) — GAP-08 — sweep reports all 11 chains + 3 nested; one-line query syntax (`testing.md:703`, rule 2) has no detector; wrong Description number is a prose slip (GAP-10 part) — G-01 — preventable: partly
- **NIT003** (one-line chain `CompileTests.cs:1274`) — GAP-08 — the sweep reports exactly this line (pr6444-testsweep.json) — G-01 — preventable: yes

### Aggregate

10 of 10 trace to blocks a Tier L plan or a plan-independent DoD gate would have required; none GAP-10 (only NIT002's Description slip is prose). Dominant class GAP-05 ×4 (MIN003, SUG002, SUG003, SUG004): a two-sided predicate or per-context edit with a red-capable test on one side or one context only (keyless vs keyed opt-out, IsTranslationInterceptor's two entries, HasPlainValueEquality's rejected side, remote reset/restore).

Highest-yield plan-independent change: when a branch is an alternative to, or ports code from, another open PR, walk that PR's review threads and carry over the tests and out-of-diff docs added in response — would have prevented MIN003, SUG001, SUG002, SUG003; #6314 had all four answers by 2026-11-19 (igor-tkachev replies 4627025625, 4627026260; `BakedStructValueComparedAsBefore`), while 19 of #6444's 22 commits are dated 11-19..11-22.

Goal-level rescope traces to P1 scope: bundling #4266/#5810 breaks `AGENTS.md:72` (separable fix → own PR).

### Continuity with #6314

| #6314 review finding / fix | Recurs on #6444 as |
|---|---|
| MIN001 remote arms; igor's measured reply 4627025625 (remote query-interceptor arms stay green with remote reset reverted → added `AddAndRemoveEntityBindingInterceptor`) | MIN003 + SUG002 |
| SUG002 `IEntityBindingInterceptor` contract; fixed on #6314 by remarks on `ConvertConstructorExpression` (4627026260) | SUG001 (second half) |
| SUG003 per-execution contract on `IQueryExpressionInterceptor` | SUG001 (first half) |
| #6314's own `BakedStructValueComparedAsBefore` | SUG003 |

#6444 took #6314's code answers (translation-only reset, self-join accessor sharing, typed comparison) but not the tests / out-of-diff docs that pinned them; `CommandInterceptorKeepsCachedQuery` not ported either.

None of the three #6314-ledger durable fixes landed (fix 1: no "extension point's / invocation frequency / declaration doc" in `skills/work-plan/SKILL.md`, `code-design.md:105` still facades only; fix 2: no "sibling type / context type / in parallel" in `agents/plan-critic.md`; fix 3: no alignment-drift / blank-line category in `test-diff-sweep.ps1`). Fixes 1–2 are plan-time and could not fire on a plan-less branch; fix 2 is also insufficient as worded — "one TO-n per sibling type" is satisfied by remote arms of query-interceptor tests, which igor's measurement and mutation A show stay green; only an interceptor whose output is not re-checked (entity binding) or a scope-restore test witnesses the key.

### Recommended durable fixes

- GAP-05 ×4 (MIN003, SUG002, SUG003, SUG004) → `docs/work-plan.md` P8 next to `:164`, mirrored as a `plan-critic.md` vector: every entry of a trust / opt-out / admission predicate gets a TO-n on both sides, built-in implementers included; every per-context-type edit of a cache key / reset / restore gets a TO-n proven by a mutation reverting that context's edit; a test whose rewrite is re-validated on a cache hit does not witness the key.
- Continuity ×4 (MIN003, SUG001, SUG002, SUG003) → `skills/work-plan/SKILL.md:93`, mirrored in `definition-of-done.md` so it binds a plan-less branch: when a branch is an alternative to, or ports code from, another open PR, list that PR's review findings with resolutions and the tests/docs added in response, each a row `applies` / `n/a: <reason>`; ported code brings its tests.
- GAP-03/GAP-01 ×2 (SUG001, MIN002) → `docs/code-design.md:105`/`:111` (re-proposes #6314 fix 1): the written semantic contract (invocation points, frequency) also applies when a change alters an existing static interception point's invocation frequency, per stage on the interface doc; a trust / opt-out interface's doc states what its default / null value means, when it is read, and what a broken contract does; `definition-of-done.md:14` checks the doc against that.

## Corpus trace

- MIN001 · rule: `skills/work-plan/SKILL.md:137` (sweep a public attribute's declarers; user-defined declarer gets a TO-n) · why not: no plan; rule covers declarers, not subclasses; author's comment shows the override case was considered but implemented as a type-identity check that also catches no-override subclasses · correction: `SKILL.md:137` — when code branches on a public non-sealed type's runtime type to detect an override, key on the overridden member, and give a no-override user subclass a TO-n · recurs: #6003 round 2
- MIN002 · rule: `docs/code-design.md:111` (extension point states its query-cache behaviour; scoped to proposed points); `definition-of-done.md:14` · why not: no D-n; downside reached PR body Cons, not doc; null meaning never written · correction: durable fix 3 · recurs: issue-v6-regression-long-alias/gaps.md:11; #6008 SUG002/SUG003
- MIN003 · rule: `docs/work-plan.md:164` (recognisers); `agents/plan-critic.md:62` (`IncludeDataSources(false, …)` runs no .LinqService case) · why not: no plan; no rule ties a per-context-type edit to a mutation-proven arm · correction: durable fix 1 · recurs: fix-6303-interceptor-cache/gaps.md:11 (MIN001); its fix at `:25` did not land and is insufficient as worded
- SUG001 · rule: `docs/code-design.md:105` (facades only) · why not: static interception point out of scope; author wrote only the keyed case; #6314 remarks not carried over · correction: durable fix 3 · recurs: fix-6303-interceptor-cache/gaps.md:8-9; fix 1 at `:24` did not land
- SUG002 · rule: `docs/work-plan.md:164` · why not: no plan; only entity-binding test registers before first query; #6314's test not ported · correction: durable fixes 1, 2 · recurs: #6316 SUG001; #6314 MIN001 follow-up
- SUG003 · rule: `skills/work-plan/SKILL.md:99`; `docs/work-plan.md:164` · why not: no plan; ported from #6314 without its pinning test · correction: durable fix 2 · recurs: #6197
- SUG004 · rule: `docs/work-plan.md:164`; `definition-of-done.md:28` (body claims checked against code — wording, not test coverage) · why not: no plan; no rule asks for a test of a cost claim on a built-in implementer · correction: durable fix 1 · recurs: —
- NIT001/NIT002/NIT003 · rule: `docs/testing.md:655`, `:703`, `:641`; `definition-of-done.md:11` · why not: sweep reports 26 chains + 14 nested at head, so not run or not acted on; unknown whether the author's session loaded this corpus; `#region`, one-line query syntax and nested site 1941 have no detector · correction (optional): `test-diff-sweep.ps1` category for an added `#region` under `Tests/` · recurs: fix-6303-interceptor-cache/gaps.md:15; issue-v6-regression-long-alias/gaps.md:52
- goal-level rescope · rule: `AGENTS.md:72`; `skills/work-plan/SKILL.md:93` · why not: no plan · correction: none new · recurs: —

## Round 3 — reviewed HEAD 679bde314118a0cab1b2d04b99547584326f60b8

Fresh pass after round 2 (MaceWindu, `de1da5b39`, no ledger written) and igor-tkachev's two agentic rounds (MIN004, SUG005, both fixed). No work plan on this branch (no-plan); no P9 record. Posted as review 6114230991 (COMMENT).

- **SUG006** (EF Core default interceptor keyed only on the exact `LinqToDBForEFToolsImplDefault` type) — GAP-02 — unprobed assumption at `LinqToDBForEFToolsDataConnection.cs:58-59` ("a custom implementation may depend on more"), encoded as `Implementation.GetType() == typeof(LinqToDBForEFToolsImplDefault)` at `:108` (9b64cb882); `ImplDefault.TransformExpression` calls back into no `Implementation` member; second class GAP-03: df9b62021 fixed round-1 MIN001's identical exact-type override test in `ExpressionCacheManager.cs` (`HasCustomObjectsEqual`) without sweeping the branch's other `GetType() == typeof(` site — — — preventable: partly (deliberate perf/safety trade a plan could have adjudicated into P10)
- **SUG007** (`QueryCache` value `Query<T>` → `Query<T>[]` while `entry.Size` stays 1) — GAP-01 — P2 never stated that `SizeLimit` (1000) bounds cached queries per `T`, so the cardinality change at `CompiledTable{T}.cs:125-137` (4e31bbd90) had no criterion to break; second class GAP-03: P7 needed a row for the entry's size/eviction accounting when a cache value goes from one item to many — — — preventable: partly (no corpus rule names the bound)
- **NIT005** (`QueryCacheCompareInfo.cs:38` `_more` one column short) — GAP-07 — rule exists (`code-design.md:497-499`, `definition-of-done.md:25`); the author-side `style-sweep.ps1` (`definition-of-done.md:28`) landed in 9b69ddb on 2026-11-28, after 4e31bbd90 (2026-11-20); reviewer-side styleScan flagged it this round — G-09 — preventable: partly
- **NIT006** (`[Values(ExpressionKind…)]` lines one column short at `InterceptorsTests.cs:1754`, 1874, 2045, 2261, 2289, 2318, 2649) — GAP-07 — same chain as NIT005; lines from 43012f224, 9b64cb882, df9b62021, all before `style-sweep.ps1`; styleScan flags 6 of 7, missing `:2318` because `Get-BlockMisalignment` skips blocks under 3 lines (`_shared.ps1:385`) — G-09 — preventable: partly (6 of 7 detectable today)
- **NIT007** (`CachingTests.cs:486` one-line chain added by 5ca356e27) — GAP-08 — the `test-diff-sweep.ps1` gate (`definition-of-done.md:11`) binds plan or not and existed when the line was written (2255788, 2026-10-19); its chain pattern matches the line; the same round hand-fixed round-2 NIT004 (`BothChains`) without re-running the sweep — G-01 — preventable: yes

### Aggregate

5 findings, no plan. 2 (SUG006, SUG007) trace to blocks a Tier M/L plan would have required: a P4 probe / the `skills/work-plan/SKILL.md:140` override rule's TO-n, and a P2 cache-bound criterion. 3 (NIT005–NIT007) trace to mechanical DoD sweeps that bind plan-less branches; only the chain sweep existed when its line was written.

### Continuity

- Test/source layout is the third round running: round 1 NIT001–NIT003 (GAP-08), round 2 NIT004, round 3 NIT005–NIT007. Each round's fixes were made by hand per cited site; the sweep was never run over the new delta. Round 1 recorded it as unknown whether the author's session loads this corpus, so author-side rules may not reach this author.
- SUG006 is round-1 MIN001's shape (exact runtime-type test as override detection) at a sibling site. MIN001's fix applied the round-1 correction (`SKILL.md:137` → now `:140`) to one site only.
- None of round 1's three recommended durable fixes is needed for this round's findings; their status is unchanged.

### Recommended durable fixes

- GAP-07/GAP-08 ×3 (NIT005, NIT006, NIT007) → run `test-diff-sweep.ps1` (`chains`, `nestedChains`) and `style-sweep.ps1` (`misaligned_column`) as a non-blocking linq2db PR check on added lines, since a plan-less branch whose author doesn't load the corpus never runs them (linq2db commit + corpus); and in `scripts/_shared.ps1:385` flag a 2-line block where one line is off by one column.
- GAP-02/GAP-03 ×1 (SUG006) → `docs/acting-on-findings.md`, mirrored in `code-reviewer.md`'s finding guidance: a fix for a code-pattern finding greps the diff for the pattern and fixes every site in the same commit; a reviewer raising one lists every site.
- GAP-01 ×1 (SUG007) → `agents/plan-critic.md` vector and a `skills/work-plan/SKILL.md` scout-brief line: when an edit changes a cache entry's value from one item to many, P2 states the cache's memory bound and P7 lists the entry's `Size` / eviction accounting.

## Corpus trace — round 3

- SUG006 · rule: `skills/work-plan/SKILL.md:140` (detect an override by the overridden member; no-override user subclass gets a TO-n) · why not: plan-time rule, branch has no plan; MIN001's fix applied it to one site and no rule asks a finding's fix to sweep for siblings; rounds 1–2 did not raise `:108` either · correction: `docs/acting-on-findings.md` pattern-sweep rule · recurs: this ledger's round-1 MIN001; #6003 round 2
- SUG007 · rule: none (no corpus text mentions `SizeLimit`, `entry.Size` or cache-entry cardinality) · why not: no rule · correction: `agents/plan-critic.md` cardinality vector · recurs: —
- NIT005/NIT006 · rule: `docs/code-design.md:497-499`; `definition-of-done.md:25`, `:28` · why not: author-side sweep landed after the lines; 2-line blocks undetected; reviewer styleScan likely listed most lines at round 1 and they were not raised (unverified) · correction: durable fix 1 · recurs: #6299 NIT001–NIT004
- NIT007 · rule: `docs/testing.md:687`; `definition-of-done.md:11`; `.github/copilot-instructions.md:41` · why not: sweep not run over 5ca356e27; corpus reach to the author unknown · correction: durable fix 1 · recurs: round-1 NIT001–NIT003, round-2 NIT004

## Round 4 — reviewed HEAD 1526eb564586ddfd21d9c49483887e494f14f98f

There is no work plan on this branch (no-plan) and no P9 record. Each row names the block that a Tier L plan would have needed to carry the finding.

- **MIN005** (compiled cache hit skips the #4266 `DependentValuesMatch`) — GAP-03 — no P7 row for reuse paths that skip their own compare because the key covers the value: `TryReuse` returns early at `Query{T}.cs:60-61`, so the compiled path depends on the `CompiledTable` key alone, whose `DependentArgumentValues` holds the caller's live collection and matches it by `ReferenceEquals` once the hash matches; `work-plan.md:143` asks for this holder row; second class GAP-05: `SqlQueryDependentCollection_ChangedInPlace_CompiledQuery` changes {1,2} to {3,4}, which moves the hash, so it is green with or without the check — G-01 — preventable: partly (a P7 row exposes the path; seeing the equal-hash hole still takes the identity-match question)
- **MIN006** (`SqlTypeFunctionAttribute` snapshots only an inline parameterless lambda) — GAP-02 — unprobed premise written as a code comment at `SqlFn.cs:166-167` ("a lambda gives a new delegate to every query"); the `ReferenceEquals` shortcut at `:173` and the inline-lambda-only snapshot at `:183` rest on it; one P4 probe (a `Func<SqlType<T>>` in a variable, captured size changed) refutes it; second class GAP-03: no holder row listing argument shapes (inline lambda, variable/field delegate, compiled argument) — — — preventable: yes
- **MIN007** (`GetInterfaceMapEx` empty-map fallback gives `FindIndex` -1, then `IndexOutOfRange` in the ctor) — GAP-02 — 6d3688656 (round-3 SUG006 fix) assumed the interface map always contains `TransformExpression`, while the helper returns an empty stub on NativeAOT/CoreRT (`ReflectionExtensions.cs:518-519`); a planned branch would have recorded the review fix as an `A-n` with a P4 row on the helper's failure outcome mapped to the unkeyed side; second class GAP-05: no TO-n reaches the not-found arm (AOT only, a P10 note was the realistic home) — — — preventable: yes
- **SUG008** (`IQueryExpressionInterceptor` remarks name only the `Query` stage as per-execution) — GAP-03 — no census of `ProcessExpression(` call sites by `ExpressionKind`; the remark omits the master-unchanged per-execution function-filter `QueryFilter` accessor (`TableBuilder.cs:173-212`) and `AssociationExpression` (`AssociationHelper.cs:57-70`); an earlier draft (round-1 SUG003 reply) named both and df9b62021 dropped them; second class GAP-08 (`definition-of-done.md:16`) — G-03 — preventable: yes
- **NIT008** (~26 narrowed `[IncludeDataSources]` cache tests with no reason line) — GAP-08 — the `test-diff-sweep.ps1` gate (`definition-of-done.md:11`) binds plan-less branches and reports these in `narrowedWithoutReason`; the category (42fbe7e, 2026-11-08) and rule (`testing.md:625`, 2255788) predate the first narrowed set (43012f224, 2026-11-18); second class GAP-07: unknown whether the author's session loads the corpus — G-01 — preventable: yes

### Aggregate

5 findings, no plan. 4 of 5 trace to blocks a Tier L plan would have required (P7 holder/reuse-path row, P4 premise probe, `A-n` + P4 row for a review fix, P7 call-site census); NIT008 to a mechanical DoD sweep that binds plan-less branches. Classes spread flat (GAP-03 ×2, GAP-02 ×2, GAP-08 ×1). Two threads recur: MIN005 and MIN006 share one shape (a cache comparison short-circuits on the identity of a caller-owned value — "same instance, changed state"); MIN007 and SUG008 sit in commits that answered earlier review findings (6d3688656, df9b62021).

### Recommended durable fixes

1. GAP-03/GAP-02 ×2 (MIN005, MIN006) → `skills/work-plan/SKILL.md:136` scout brief, mirrored in `docs/query-cache-mechanics.md:81`: widen the trigger to a check added for a value the key or a comparer holds by reference; list every reuse path that skips the check because the key covers the value, and every identity shortcut over a caller-owned collection or delegate; probe each with the same instance in changed state (equal-hash mutation {0,397}→{1,0}; delegate in a variable with changed captured state). Note at `:81` that a mutation that changes the key proves the key, not a copy check.
2. GAP-02 (MIN007) → `skills/work-plan/SKILL.md:142`, mirrored in `docs/acting-on-findings.md:63`: reflection-based override detection maps a not-found / unsupported-runtime result (the `GetInterfaceMapEx` empty stub) to the unshared/unkeyed side, and the fix says which side it takes.
3. GAP-03 (SUG008) → `docs/code-design.md:124`: the per-stage list comes from a grep of the interface method's call sites by stage, including stages the change leaves as on master; a review-fix rewrite keeps every stage the previous draft named unless a measurement refutes it.
4. NIT008 → `docs/testing.md:611-613`: a narrow query-cache test still states its reason; `docs/review-rubric/rubric-tests.md:69`: add "except a `narrowedWithoutReason` hit — see `:86`".

## Corpus trace — round 4

- MIN005 · rule: `skills/work-plan/SKILL.md:136`, `docs/work-plan.md:143` · did not fire: plan-time rules, no plan; `:136`'s trigger is "takes a constant out of the key / weakens its compare", while this PR adds a check beside an unchanged key; its "mutated in place" probe does not ask for an equal-hash mutation; master's `DependentArgumentValues.cs:9-16` comment reads as if the key were sound; `query-cache-mechanics.md:81` endorses a key-changing mutation · correction: fix 1 · recurs: #5843 gaps.md:9, :32; this ledger's round-1 MIN001
- MIN006 · rule: `docs/work-plan.md:143` · did not fire: plan-time rule, no plan; the author's comment states the false premise as fact; `plan-critic.md:201` covers only the opposite failure of a `ReferenceEquals` key · correction: fix 1 · recurs: —
- MIN007 · rule: `docs/acting-on-findings.md:63`, `:23`; `skills/work-plan/SKILL.md:142` · did not fire: the fix followed `:142`, which is silent on how the lookup fails; `BannedSymbols.txt:248-249` routes to `GetInterfaceMapEx` without its empty-stub contract · correction: fix 2 · recurs: round-1 MIN001 → round-3 SUG006 → round-4 MIN007
- SUG008 · rule: `docs/code-design.md:124`, `definition-of-done.md:16` · did not fire: "per stage" read as the changed stages only; draft wording trimmed in df9b62021 · correction: fix 3 · recurs: round-1 SUG001; fix-6303-interceptor-cache/gaps.md:8-9
- NIT008 · rule: `docs/testing.md:625`, `definition-of-done.md:11` · did not fire: sweep not run or not acted on; `testing.md:611-613` reads as an exemption; the CI layout sweep leaves narrowed sets out by design; reviewer side, `rubric-tests.md:69` (neighbour convention) until `:86` landed (b51106a, 2026-11-29) · correction: fix 4 · recurs: fix-object-to-string-invariant/gaps.md:8; issue-5843-compare-cache-constants-by-content/gaps.md:61; feature-query-batches/gaps.md:30

## Continuity — round 4

- All six durable fixes recommended in rounds 1 and 3 have landed; none of round 3's findings recurs.
- Override detection, third generation: round-1 MIN001 → round-3 SUG006 → round-4 MIN007; each fix closed the reported shape and brought a new condition no one attacked.
- Per-stage interceptor contract, second time: round-1 SUG001 → round-4 SUG008; round 1's rule landed and was applied only to the changed stages.
- #4266 coverage: round-1 MIN001 (snapshot by attribute type) and MIN005 (a reuse path that never runs the check) both sit in d3e730046's design.
- Test-layout nits four rounds running; round 4's category existed since round 1 and surfaced only once the reviewer rubric changed.

## Round 5 — reviewed HEAD 16c719c3cc17a0ba2df86646c8ba9f31eb99860e

No work plan on the branch (no-plan), so no P9 record. Each row names the block a Tier L plan would have needed to carry the finding. Round delta `16c719c3c` (2026-11-30 20:08 UTC) answered round-4 MIN005, MIN007, SUG008 and NIT008; its `TryReuse` line (`Query{T}.cs:62`) is the round-4 MIN005 `suggestion` block applied verbatim. Posted as review 6121131498 (COMMENT).

- **MIN008** (compiled hit checks the dependent value against the candidate's own build tree; a rebuild under an equal key serves `IN (1,0)` for {0,397}) — GAP-02 — the premise that a key match means the candidate's build-tree argument is the caller's argument was never probed: `CompiledTable.GetInfo` republishes `[new, ...old]` under an equal key and `MemoryCache.SetEntry` (`TryUpdate`) keeps the old key object; second class GAP-05: the `sameHash` arm (`CachingTests.cs:456-457`) never rebuilds under an existing key — — — preventable: partly (the round-4 MIN005 probe is the cheap version and passes; the rebuild sequence takes the key-object question)
- **MIN009** (`IQueryExpressionInterceptor.cs:28-30` "insert per-instance values as parameters" is wrong for a keyed interceptor) — GAP-02 — advice stated for every interceptor holds only on the unkeyed side; a keyed QueryFilter rewrite is baked (`TableBuilder.cs:157-160`), contradicting the PR's own `IInterceptorCacheKey.cs:19-20`; second class GAP-05: the remark's only witness uses the unkeyed `PersonLimitInterceptor` — — — preventable: yes
- **MIN010** (a compiled query ignores a changed extension-builder argument, `MaxOf(values)`, new list or in place) — GAP-03 — no P7 row for the readers of `CompareInfo.ComparisionFunctions`: the #6225 copy compare is read only by `Revalidate` (`Query.cs:135-142`) and the LINQ compare, while the compiled fast path (`Query{T}.cs:61-62`) got only `DependentValuesMatch`, one of `Revalidate`'s three checks; second class GAP-05: `ExtensionArgument_CollectionChangedInPlace` has no compiled arm — — — preventable: yes (one `Grep` of `ComparisionFunctions` readers; same hole as #5843 R2-2)
- **SUG009** (`sameHash` arm discriminates only while `DependentArgumentValues.GetHashCode` keeps its constants) — GAP-10 — test-comment finding no design block carries; the collision pair came from the round-4 review's posted test without a note that it pins the formula — — — preventable: no

### Aggregate

4 findings, no plan. GAP-02 ×2, GAP-03 ×1, GAP-10 ×1. MIN008 and MIN010's in-place arms sit on a line the round-4 review wrote itself: its MIN005 `suggestion` was measured only on the reported shape, copied one of `Revalidate`'s three checks into the fast path, and never asked which object the check reads. The single change that would have prevented both: a reviewer-posted logic `suggestion` owes the same attack as a fix written during a walk, including the sibling path's full check set.

### Recommended durable fixes

1. Reviewer suggestion ×2 (MIN008, MIN010) → `docs/acting-on-findings.md` (attack a walk fix's own new condition), mirrored in `agents/code-reviewer.md`: a `suggestion` that changes logic is a fix written during a walk. When it adds a check to a path that skips a sibling path's checks, list the sibling's full check set (`Revalidate`: dynamic accessors, `ComparisionFunctions`, `DependentValuesMatch`) and cover each or name the one left out; state whether the check compares against the current call's argument or the candidate's build tree.
2. GAP-02 + GAP-10 (MIN008, SUG009) → `docs/query-cache-mechanics.md` item 3 (round-4 text): a check behind the key compares with the current call's argument; probe it with a rebuild under an equal key as well as a single equal-hash mutation, since the cache keeps the first key object (`MemoryCache.SetEntry` → `TryUpdate`). A collision-pair test names the hash formula it pins, and the formula points back to the test.
3. GAP-02 (MIN009) → `docs/code-design.md` (per-stage contract / opt-out docs): usage advice on an interface that has an opt-out or trust interface is stated per side, checked against the opt-out interface's own contract text, and backed by a test on each side.

## Corpus trace — round 5

- MIN008 · rule: `docs/acting-on-findings.md` (attack a walk fix's own new condition); `docs/query-cache-mechanics.md` item 3; `agents/code-reviewer.md` · why it did not fire: the fix was the round-4 review's own `suggestion`, measured on the reported shape only; the acting-on-findings rule reads as binding a fix we commit, not a suggestion we post; the query-cache-mechanics text landed in 45d9eb0, 13 minutes after 16c719c3c, and as worded prescribes the single equal-hash mutation this residual survives · correction: fixes 1 and 2 · recurs: round-4 MIN005 here; `plans/issue-6000-fix-nested-fromsql-cache/gaps.md` (each compiled-path fix closed its cell and the next review found the adjacent one)
- MIN009 · rule: `docs/code-design.md` (per-stage contract; opt-out doc states its null meaning) · why it did not fire: it covers the call contract and the opt-out's meaning, not advice on the base interface; the remark answered a keyless-side cost (igor's SUG005); rounds 3 and 4 both missed it · correction: fix 3 · recurs: round-1 MIN002 / SUG001 (opt-out contract docs), round-1 GAP-05 one-side testing
- MIN010 · rule: `agents/plan-critic.md` (shared construction does not show the result is read on that path; #5843 R2-2); `skills/work-plan/SKILL.md` (list every reuse path that returns before the new check) · why it did not fire: plan-time rules, no plan; round-4 MIN005 named only `DependentValuesMatch` · correction: fix 1 · recurs: `plans/issue-5843-compare-cache-constants-by-content/gaps.md` R2-2; round-4 MIN005 here
- SUG009 · rule: none (`docs/testing.md` has no rule on tests coupled to a hash formula) · correction: fix 2 · recurs: —

## Continuity — round 5

- Review-fix residuals, second chain: round-4 MIN005 → round-5 MIN008 and MIN010 (in-place arms), all on the compiled `TryReuse` path. The first chain (round-1 MIN001 → round-3 SUG006 → round-4 MIN007) was author-written fixes; this one is review-written: 16c719c3c applied the round-4 `suggestion` verbatim.
- MIN010's new-list arms repeat #5843 R2-2 (the compiled path builds `CompareInfo` but never reads it); that ledger's fix is plan-time only and could not fire on a plan-less branch.
- Round 4's four corpus corrections landed (45d9eb0) after 16c719c3c; the `query-cache-mechanics.md` item-3 text is insufficient as worded — the `sameHash` arm satisfies it and MIN008 survives it.
- MIN009 sits in 5ca356e27, covered by rounds 3 and 4: a reviewer-side miss across two rounds.
- Round-4 MIN007, SUG008 and NIT008 landed without residual.
