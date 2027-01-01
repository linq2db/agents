# Gap ledger: issue-5843-compare-cache-constants-by-content

## Round 1 — reviewed HEAD 3d76063f294b3d867b9c04efbd6b8ab514cb1076

Self-review `/review-pr` 2026-10-30. Finding set: MIN001 (review) plus the critic-round-6/7 objections its fix surfaced (all fixed in `e6faf999a` except CR7-2, deferred to #6206).

## Attribution

- **MIN001** — GAP-03 — P7 had no row for a site that skips its own compare of a kept constant because it relies on the key's reference compare; D-1 *why this* names the side effect ("a kept array becomes a placeholder and stops being reference-compared") as a benefit, and P7's `ReplaceParameterizedAndClosures` row (`ExpressionCacheManager.cs:458,465-477`) maps it only to its producer, never to its consumers. The plan's own scout pattern `ShouldRemoveConstantFromCache|MarkAsValue` (P7 *Searches*) matches `ExpressionBuilder.QueryBuilder.cs:428` at `3d76063f2`, so the row was one search hit away. Second chance, missed (GAP-02): A-2's `class:` line enumerated "members by placeholdering consumer" and closed the other side with "`c` non-scalar: the key never held it by value" — critic-supplied, unprobed, and contradicted by the plan's own P1 ("a kept array constant compared by reference", `EqualsToVisitor.cs:304-312`) and P10 row 1. TO-15 exercised `RegisterExtensionAccessors` only as a placeholder *producer*. — — — preventable: yes
- **CR6-1** (critic round 6 objection 1) — GAP-03 — same missing P7 class: no row for `[SqlQueryDependent]` arguments (skipped at `ExpressionBuilder.QueryBuilder.cs:473-478`; their compare skipped once placeholdered, `EqualsToVisitor.cs:322-342`). P7's `EqualsToVisitor` row cites only `:19,304-312`. `SKILL.md:117` (sweep readers of an attribute) did not fire because the design never touched the attribute. — — — preventable: partly (a relies-on-the-key sweep catches the class, but this instance sits in `EqualsToVisitor`'s method-call branch, which no planned pattern — `\.EqualsTo\(` included — lands on)
- **CR6-2** (critic round 6 objection 2) — GAP-03 — no P7 row for reuse of a build-time extension translation (`ExpressionBuildVisitor.cs:1349-1353,1381`), a no-own-compare consumer keyed by content equality. A-1 had already learned `ExpressionEqualityComparer` conflates distinct equal arrays (the vector at `plan-critic.md:107` came from it) but scoped the sweep to D-2(a), never asking "where else does the builder memoize under `ExpressionEqualityComparer`?" — — — preventable: partly
- **CR7-1** (critic round 7 objection 1) — GAP-02 — A-3's E-7 design assumed compared accessor roots are `MainExpression` instances by reference; checkable and unchecked: P1 itself cites `ExpressionBuilder.SqlBuilder.cs:418-477` → `RegisterSqlValue` `:473`, which registers the post-`ApplyConversions` wrapper. Secondary GAP-05 aspect: TO-16…18 all use unconverted `int[]`, so no obligation could separate it. Caught by the critic before review — the mechanism worked. — — — preventable: partly
- **CR7-2** (critic round 7 objection 2, deferred) — not-a-gap: out-of-plan-scope — P10 entry "(A-3, critic round 7 objection 2)" carries a reason (unchanged from master, hand-built constants only) and the tracking issue #6206. P7's parameter-entry row (`ExpressionCacheManager.cs:509-511`) gives a reason scoped only to the drop filter, not placeholdering; the P10 entry is what carries the deferral.

## Aggregate

GAP-03 dominates (3 of 4). One class: the design weakened the cache key's compare of a kept collection (placeholder), and the impact map enumerated who *produces* placeholders but never who *relied on* the key's reference compare instead of having its own — the `RegisterExtensionAccessors` skip, the `[SqlQueryDependent]` skip in `EqualsToVisitor`, the reused extension translation. A-2 reached the class but closed the non-scalar side with an unprobed claim, so the single gap produced the review finding and both round-6 objections. One plan-time scout question — *"which sites skip their own compare because the key covers this constant?"* — prevents 3 of 4. No gate could have caught any: every P9 row passes, and the over-invalidation sweep asserts only `GetCacheMissCount` (a stale result needs a result-asserting test), so none is GAP-08.

## Recommended durable fixes

- GAP-03 ×3 → `work-plan/SKILL.md` step 5 scout brief (no such rule; nearest are `:127` values entering the key and `:139` reference-identity consumers) — add: "When a decision removes a constant from the cache key or weakens how the key compares it (placeholder, `nonComparable`), sweep every site that skips its own compare because the key covers that constant — `ShouldRemoveConstantFromCache` call sites whose true branch skips, `EqualsToVisitor` branches that skip on a placeholder, builder memoization keyed by `ExpressionEqualityComparer` — with a P7 row each and a distinct-equal-array + mutated-array probe." Cite #5843 A-3.
- GAP-03 ×3 (critic side) → `plan-critic.md:108` (vector exists but attacks only "every consumer that placeholders") — add the mirror: attack every consumer that *relied* on the key's compare of the constant now placeholdered.
- GAP-02 ×1 (+ MIN001's second cause) → `work-plan.md:269` (`class:` line semantics) — a class line that excludes a member with a "never"/"cannot" claim must back it with a probe or `file:line` like a P4 claim, and for a two-party mechanism must enumerate both sides (weakener and reliant). A-2's "the key never held it by value" fails both.

## Round 2 — reviewed HEAD 67236bc784863a70058c15d8ec8b6c2c6b456ac7

The round-2 self-review `/review-pr` made no line-level findings. It made three out-of-scope observations, all verified before disposition. R2-1 is fixed by A-4 / E-9 (uncommitted over `67236bc78`). R2-2 is fixed in the plan text (P7 compiled-query row). R2-3 was dropped because measurement refuted it, so it gets no attribution.

## Attribution

- **R2-1** — GAP-02 — A-3's E-7 rested on an assumption: every kept compare's source is a `MainExpression` node, matched by reference. When E-8 answered critic round 7 objection 1, it fixed only one way that assumption breaks, the `ApplyConversions` wrapper on `BuildConstant`'s input. Nobody listed the callers that build a new node before `HandleValue` → `BuildConstant`. That check was cheap and was never run. `HandleValue\(|BuildConstant\(` over `Source/LinqToDB` returns 22 hits, and only one builds a node: `ExpressionBuildVisitor.cs:3684`, fed by `:3678-3682` `HandleBinaryLogical`. P7 *Searches* already had `HandleValue\(` (critic round 2), but it was used only to confirm `BuildConstant` has one producer (P7 row 1), never to check whether the node passed in is a `MainExpression` node. Secondary GAP-03: P7 had no `HandleBinaryLogical` row until A-4. Two chances were missed. First, `work-plan.md:90` already says a claim about "which shapes reach consumer X" must list the producers upstream of X. It never applied here, because no `U-n` carried the claim: it lived in A-3's E-7 text and in P12 round 7's "Holds: roots are reference-keyed `MainExpression` instances for leaf and unconverted accessors", and that qualifier itself left the gap open. Second, E-8 was folded in after a critic verdict and no critic round attacked it (P12 round 7: "Not re-dispatched"). `work-plan.md:285` asks for a delta round on such fold-ins before the next review. Secondary GAP-05, the same shape as CR7-1: TO-19 covered only the conversion producer, and no obligation covered a merged multi-item chain until TO-20/21. — — — preventable: yes
- **R2-2** — GAP-02 — The P7 compiled-query row (`CompiledTable{T}.cs` / `DependentArgumentValues.cs`) said compiled queries "get the same restored compares — covered by E-1". That is true of building the compares and was never checked for reading them. `Query.Compare`, the only reader of `CompareInfo`, is called only from `QueryCache.cs:361,446`, and `CompiledTable<T>.GetInfo` (`:63-79`) looks queries up by its own key. The row dates from the first plan commit (`6bad02e`, 2026-10-27). It survived seven critic rounds and round 1. Round 7 even recorded "compiled queries share `MainExpression`" as holding, which checks the same build side again. Two existing rules covered this shape: `plan-critic.md:36` (a `covered by E-n` claim needs the `E-n` to actually cover it) and `work-plan.md:86` (write and read are separate stages; probe the one the claim depends on). Neither bound it, because `:86` is scoped to `resolved-by probe` `U-n` rows and this claim sat in a P7 row. It affects plan text and PR scope only; no code changed. — — — preventable: yes

## Aggregate

Both attributed findings are GAP-02, and both have the same shape. The plan checked one side of a two-sided mechanism and assumed the other. For R2-1, the checked side was what `BuildConstant` registers and the assumed side was what node reaches it. For R2-2, the checked side was that compiled queries build the compares and the assumed side was that something reads them. The repo already has rules for both sides (`work-plan.md:86` write-vs-read, `work-plan.md:90` list the producers upstream), but both are scoped to `P4` rows, and this plan carried both claims elsewhere (a P7 row, an amendment's mechanism text). The one change that would have prevented both: make those two rules apply to any checkable mechanism claim, wherever in the plan it sits. R2-3 was refuted by measurement and is not attributed. Every P9 row passes, and no gate was applicable to either finding, so there is no GAP-08.

## Recommended durable fixes

- GAP-02 ×2 → `docs/work-plan.md:86` and `:90` (both currently apply only to `U-n` rows) — extend them to P7 `covered by` rows and to the mechanism text of an `A-n` / `E-n`. A row saying "path B shares X, so it gets Y" must cite the `file:line` where Y is *read* on path B. An edit-point whose correctness rests on "every node reaching X is Y" must list the producers, here `HandleValue\(|BuildConstant\(`: 22 hits, 1 that builds its own node. Cite #5843 R2-1/R2-2.
- GAP-02 ×1 (R2-1) → `docs/work-plan.md:269` (its `class:` rule is scoped to "an amendment that answers a review finding") — extend it to a critic objection answered with a new `E-n`. E-8 fixed CR7-1 for one instance and had no class line of its own. A class line would have forced the producer sweep that found `HandleBinaryLogical`. The `:285` rule (delta round on fold-ins) is the backstop and already exists; it was not applied to E-8.
- GAP-02 ×1 (R2-2) → `agents/plan-critic.md:36` — add to the existing `covered by E-n` check: when coverage is argued from a shared producer ("compiled queries share `ExpressionBuilder` / `MainExpression`"), the critic demands the call site where the result is consulted on that path. Shared construction does not show the result is read there.

## Continuity with round 1

- **All three round-1 durable fixes landed** in corpus commit `ebca187` (2026-10-30): the scout rule at `skills/work-plan/SKILL.md:117`, the relying-side half of vector 8 at `agents/plan-critic.md:108`, and the backing rule for `class:` exclusions at `docs/work-plan.md:269`.
- **GAP-03 (round 1 ×3, sites relying on the key's compare) does not recur.** R2-1's P7 miss is secondary, and its mechanism is different: a compare whose source is missing from E-7's roots, not a site with no compare of its own.
- **GAP-02 recurs, and R2-1 is the same instance class as CR7-1.**
  - The assumption is the same: compared sources are `MainExpression` nodes by reference. R2-1 is a second way that assumption breaks.
  - The secondary GAP-05 recurs too: one obligation per producer that breaks the assumption, written after each one is found.
  - Round 1 attributed CR7-1 but recommended no durable fix for it. Its one GAP-02 fix targeted A-2's `class:` exclusion (MIN001), which is a different shape. So this recurrence is not a fix that failed to land; that class never got a fix. The first two recommendations above are that fix.
- **R2-2 is a new GAP-02 member, latent since the first plan commit.** It is not a recurrence of any round-1 finding.

## Round 3 — reviewed HEAD 7d8fa97523f12da90b510dcc6814112d8b755802

Round-3 self-review `/review-pr` 2026-11-03 over `950ebd3a0` + `7d8fa9752`. The code pass found nothing. Both findings are in `7d8fa9752`, a CI-triage commit (tests only, 2026-11-02, GH run 41247088188) that went in with no `P11` entry. A-7 / E-20 / TO-27 were written afterwards, at this review's scope gate. Critic round 10 raised both findings against the A-7 delta. The author fixed both on the branch (`G-01 (A-7)`), and nothing was posted.

## Attribution

- **MIN001** (TO-27 gates pin type only) — GAP-06 — `testing.md:96` (*Gating an assertion failure*) allows `ErrorTypeName = "Shouldly.ShouldAssertException"` alone and says to pin a message only "when the type alone is too broad", with no criterion; A-7's conventions line embedded that section and still concluded the rule "does not apply", and `:84`'s sibling-assertion warning was not connected to a body with two `ShouldBe`s. Second class GAP-09: `QueryFilterTests.cs` had no `E-n` until E-20, so the rule never reached the author when the code was written. Dormant GAP-07: `skills/work-plan/SKILL.md:70` has required embedding *Gating an assertion failure* since `a68358f` (2026-10-18), and A-6's conventions line left it out. The corpus precedent was 31/31 Shouldly-typed gates pinning `ErrorMessage`, surfaced only by critic round 10's `git grep ShouldAssertException`; `test-diff-sweep.ps1:162` matches a Shouldly gate only when it has an `ErrorMessage`, so a type-only gate is invisible to G-01's instrument — — — preventable: partly
- **NIT001** (`AllSQLiteBase` without a reason line; 4 one-line chains at `QueryFilterTests.cs:1277,1280,1288,1291`) — GAP-09 — `7d8fa9752` added 46 lines to `QueryFilterTests.cs`, a file with no `E-n` in `P6` and no `P11` entry; `-Reconcile` has no commit or push trigger (it runs only from `/work-plan check` and the `review-pr/SKILL.md:178` scope gate, where it fired and produced A-7), and unlike #6208's `0af703ad3` the edit was outside `P6`'s files, so the file-keyed check would have failed if run. Both rules were already embedded by A-6's conventions line (*Test layout*, *A narrowed provider set is a claim*). Second class GAP-08: `definition-of-done.md:11` requires `test-diff-sweep.ps1 -IncludeWorkingTree` before a push touching `Tests/`; no pre-push run is recorded, and the review-time run (`-Base ddfe4547d`) reported exactly these 4 chains and 2 bare narrowed sets — G-01 — preventable: yes

## Aggregate

No design-pass gap this round: the product code pass found nothing, and neither finding involves a `P5` / `P7` / `P4` artifact. Both are test-convention misses in one CI-triage commit made outside `/work-plan`. GAP-09 is the shared root (NIT001 primary, MIN001 secondary). A reconcile-and-amend step before a CI-triage push on a planned branch would have prevented NIT001; MIN001 survived an embedded rule because the rule's trigger ("too broad") gives no criterion.

## Recommended durable fixes

- GAP-09 ×2 (NIT001 primary, MIN001 secondary) → `definition-of-done.md:11` — on a planned branch, every push, CI-triage pushes included, runs `work-plan.ps1 -Action reconcile -Head HEAD` and writes the `A-n` with its conventions line before the commit. `review-pr/SKILL.md:178` catches the miss only at the next review. Cite #5843 `7d8fa9752`, the second CI-triage commit with no amendment after #6208 `0af703ad3`.
- GAP-06 ×1 (MIN001) → `testing.md:96` (*Gating an assertion failure*) — replace "when the type alone is too broad" with a criterion: a type-only `ShouldAssertException` gate is acceptable only when the body has a single Shouldly assertion; with two or more, pin the gated assertion's expected value (`should be{0}[2]{1}but was`), or a failure of the other assertion also reads Inconclusive. Cite TO-27 and A-7's "does not apply".
- GAP-06 ×1 (MIN001, mechanical) → `test-diff-sweep.ps1:162` — also report an added `[ActiveIssue]` / `[ThrowsForProvider]` naming `Shouldly` with no `ErrorMessage`, so G-01's sweep sees the type-only gate it now skips.

## Continuity with rounds 1–2

- **Round-2 durable fixes landed:** `docs/work-plan.md:92` (P7 `covered by` rows and `A-n` / `E-n` mechanism text), `docs/work-plan.md:286` (`class:` line for a critic objection answered with a new `E-n`), `agents/plan-critic.md:36` (shared-producer read-site demand). Round 1's three were confirmed landed in round 2.
- **GAP-02 and GAP-03 do not recur.** Neither the round-3 code pass nor critic round 10 found a mechanism gap; round 10 held A-7's mechanism (`QueryFilterAttribute.cs:56` → `FluentMetadataReader.cs:109` → `MappingSchema.cs:1145`).
- **GAP-09 is new on this plan, not to the corpus.** Same shape as #6208 MIN002 (a CI-triage commit, no `P11` entry). #6208's recommendation (a round-1 pre-dispatch reconcile covering CI-triage commits) landed at `review-pr/SKILL.md:178` and produced A-7 here, but it is a review-time detector; the upstream half (amend before the push) had no destination, which the first fix above supplies.
- **The gating rule recurs as a weak spot across plans.** #5955 MIN004 (GAP-07) got the embed rule at `skills/work-plan/SKILL.md:70`; this round shows embedding is not enough while `testing.md:96`'s trigger has no criterion.


## Round 4 — reviewed HEAD bdfd625d96087f0d3c2ab2db84c241ee61a3ad43

Self-review `/review-pr` 2026-12-30 with a goal check (`rescope` for the clock rule only), together with igor-tkachev's review 6555628311. Written by the author, without the attribution agent. Rounds between 3 and this one have no entry. The three findings are answered by A-16; igor-tkachev's comment 8230742544 and the two gaps below it by A-17.

## Attribution

- **igor-tkachev, clock in a function** — GAP-02 — A-15 listed the places in a filter where the clock stayed a literal (function, `Between`, `In`) and knew that master sends a parameter there on .NET Framework. The reason, "providers rejected the parameter (A-12)", came from CI failures of a selected clock. Nobody ran a clock inside a function of a filter; when A-16 did, every provider accepted it. — — — preventable: yes
- **SUG010** (array changed in place beside an extension argument had no test) — GAP-05 — the P7 row of `GetValueSnapshot` says "covered by E-28", with no test obligation that fails without the copy. The PR text called it untestable without a hand-built tree; one more execution in an existing test reaches it. — — — preventable: yes
- **Own finding, clock in a conditional with a `DATE` branch** (lost rows on DuckDB and DB2) — GAP-02 — A-14 allowed the parameter "only beside a plain `DateTime` column" and tested the column directly beside the clock. The column can also stand outside a conditional whose other branch is a `DATE`. The impact map didn't list who else passes a descriptor down to `HandleValue`. — — — preventable: yes
- **igor-tkachev, clock in a selected date difference** — GAP-02 — A-16 kept every projection literal because of A-12's failures, which were a clock selected on its own. The difference is a number, and a captured variable in the same place already worked on 14 databases; nobody had run it. — — — preventable: yes
- **Critic round 34, a test arm that proved nothing, and a rule without a red test** — GAP-05 — the first tests of A-17 had no arm that fails when other functions of a projection get the parameter too. — — — preventable: yes
- **Critic round 34, a column declared by `DbType` only** — GAP-02 — E-42 excludes such a column directly beside the clock, E-50 did not repeat the condition for functions. No wrong row was found. — — — preventable: yes
- **Critic round 36, a computed `DATE` typed as `DateTime`** (lost rows on DuckDB, DB2 and SAP HANA, on the PR head already) — GAP-02 — E-47 trusted the CLR type of the other side. Its tests had only a plain column behind the calculation; `t.Time.Date` on DB2 is one member access away. — — — preventable: yes
- **Critic rounds 37 and 38, a column passed on without its value** (an extension's next argument, the operands of `Sql.NullIf`) — GAP-02 — the same as the conditional: the first version of A-18 checked the value beside the clock, and these pass on only the column. — — — preventable: yes

## Aggregate

One root: a limit seen on one shape was written down for a wider one and not tried there. The provider failures were for a selected clock and were applied to filters. "Needs a hand-built tree" was applied to a method that an existing test nearly reached. The conditional is the reverse: a rule tried on one shape was assumed safe for every shape that reaches the same code. The computed `DATE` shows the direction that matters: the rule asked "is there a reason against the parameter?", so everything unknown became one. A-18 asks for proof that it is safe.

## Recommended durable fixes

- GAP-02 ×1 → `docs/work-plan.md` (`class:` line semantics) — a "not covered" item that is a known difference from master carries a run on that very shape, or is marked "not tried".
- GAP-02 ×1 (conditional) → `docs/work-plan.md` (P7) — an edit-point that reads inherited builder state (a descriptor, a flag) lists every visitor that passes that state down, with one test per kind.
- GAP-02 ×2 → `docs/work-plan.md` (constraints) — a rule that leaves a known-safe form names what happens to an input it doesn't recognise, and that has to be the known-safe form.
- GAP-05 ×1 → `docs/work-plan.md` (P7) — a "covered by E-n" row for code without a test names the existing test nearest to it and what stops that test.

## Round 5 — reviewed HEAD 2e0e443e037670ad61bc006af4626e61c1a03af8

Self-review `/review-pr` 2027-01-01 of the redesign (D-1 to D-3), with a goal check (`sound`). Written by the author, without the attribution agent. All findings are answered by A-2.

## Attribution

- **Stale rows for a literal that is a parameter in one place and folded in another** — GAP-02 — L-2 said "hand-built queries only", and the code comment said "the key compares it, or a parameter took its place". Both were reasoned. An `[ExpressionMethod]` that uses its argument twice produces the shape in a compiler-built query; `ExpressionMethodWithNullableBooleanParameter` was one converter away from it. — — — preventable: yes
- **Stored translations** (critic rounds 5 and 6, own probe) — GAP-03 — the first version of D-4 forgot the uses of a first pass and didn't list what the second pass reads instead. The stores were found one or two per round: sub-query, context value, member, then translated member, mapped function, association. — — — preventable: yes
- **Test places that proved nothing** (critic round 6, then the mutation of each store) — GAP-05 — two places were written from reading and never run against the old code. — — — preventable: yes
- **A static `byte[]` compared item by item, 31 ms for 200,000 bytes** — GAP-05 — G-04 measured an `int[]` of 10,000 items and hand-built queries only. D-2 said "for queries built by hand only", but a `static readonly` array is a constant too. — — — preventable: yes
- **New misses on DuckDB beyond L-8** — GAP-02 — L-8 named the one shape that was measured, and the PR text called it the only one. — — — preventable: partly

## Aggregate

The root of round 4 again: a limit seen on one shape was written down for all. Three entries said "only" (hand-built only, one new miss, queries built by hand) without a run on the other shapes. The second cause is a two-pass mechanism changed on one side.

## Recommended durable fixes

- GAP-02 ×2 → `docs/work-plan.md` (P10) — an entry that says "only" names the run that looked for a counterexample, or is marked "not tried".
- GAP-03 ×1 → `docs/work-plan.md` (P7) — an edit that makes a first pass leave no trace lists every place the second pass can answer from without translating again, and has one mutation per place before the first critic round.
