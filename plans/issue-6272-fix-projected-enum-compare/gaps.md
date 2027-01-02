# Gap ledger: issue-6272-fix-projected-enum-compare

## Round 1 — reviewed HEAD 466207b6a

- **MAJ001** (direct cast with constant returned wrong rows, `ExpressionBuildVisitor.cs:2861`) — GAP-03 — U-4 and P7 mapped E-1's consumers by searching the flag, so `ConvertEnumConversion` got no row: it never reads the flag, keys on the raw `left.NodeType is Convert`, and for this cast runs only once E-1 lets the operand build; second class GAP-05, since no TO put the cast and the constant in one predicate until TO-19 and TO-20 — — — preventable: yes
- **MAJ002** (`DistinctBy` test without its sibling's gate, `EnumMappingTests.cs:2602`) — GAP-07 — TO-16 had no sibling comparison; `testing.md:540` requires a new test to inherit a same-mechanism sibling's measured gate or run the provider, but the step-4 embed reduces that to gates a TO adds, and the critic vector compares only siblings in the same fixture — — — preventable: yes
- **MIN002** (union tests on bare `[DataSources]`, `EnumMappingTests.cs:2513`) — GAP-07 — same rule on TO-13 and TO-14; the code was correct, and the only gap was the measurement A-1 later made on Access.Ace.OleDb and Firebird.2.5 — — — preventable: yes
- **NIT001** (field alignment, `ParametersContext.cs:402`) — GAP-10 — the alignment column exists only once both field declarations are typed — — — preventable: no

## Aggregate

GAP-07 is the most frequent class (2 of 4). GAP-03 (1 of 4) matters most, because it is the only wrong-results finding: the map was keyed on the flag name, and the critic searched by the same key.

Unestablished: whether step 4 embedded *A narrowed provider set is a claim* (if it was, the two GAP-07 rows become GAP-06), and whether the scouts had the rule at `work-plan/SKILL.md:107`, which landed about three hours before the plan commit.

## Recommended durable fixes

- GAP-07 × 2 → `skills/work-plan/SKILL.md:71` (step 4 embed): add that a new bare `[DataSources]` test inherits a same-mechanism sibling's measured gates or runs those providers.
- GAP-07 × 2 → `agents/plan-critic.md:55`: widen "same-shape tests in that fixture" to the home fixture of each operator or load strategy the test exercises, and state that a bare `[DataSources]` is in scope.
- GAP-03 × 1 → `skills/work-plan/SKILL.md:107` (reword): extend the trigger to branches that key on the raw input expression and run once the operand builds, and require a flag-gated change to sweep the consuming methods as well as the flag's setters and readers.

## Round 2 — reviewed HEAD 2f77524bd

- **SUG001** (E-2's widened arm, `ParametersContext.cs:290`, fires for any two different enums; unpinned for the unregistered case) — GAP-05 — D-2's failure mode named the case, but P8 never turned it into a TO; TO-24's `DtoGender` has the same MapValues as `Gender` and covers a constant only, so it cannot go red. Second class GAP-02: the consequence was recorded in prose and never measured; `DirectCastToEnumWithOtherMapValuesEqualParameter` shows master returning 0 rows instead of 1 (`CAST([p].[Gender] AS NVarChar(255)) = 'Female'`), so E-2 also fixes a bug outside the feature — — — preventable: yes

### Aggregate

1 finding: GAP-05, second class GAP-02. A D-block failure mode stated in prose with no discriminating TO, next to a sibling TO whose fixture coincides with the intended case.

### Recommended durable fix

- GAP-05 → `docs/work-plan.md` P8 semantics and an `agents/plan-critic.md` attack vector: every "failure mode of the choice" line maps to a TO whose fixture discriminates the failing input from the intended one (measured red/green), or says why none is needed; the critic checks that a sibling TO's fixture does not coincide with the intended case.

### Continuity with round 1

- GAP-05 recurs: round 1's MAJ001 also lacked an obligation next to a TO that existed but did not discriminate (closed by TO-19/TO-20).
- GAP-03, GAP-07 and GAP-10 do not recur.

## Round 3 — reviewed HEAD 6d69aeb09

- **MAJ003** (TO-37 #6298 gate red on strict providers, `EnumMappingTests.cs:2918`) — GAP-02 — A-4 pinned TO-35..TO-38 on bare `[DataSources]` with one declared failure from a SQLite.MS-only measurement, while G-01 already recorded the head SQL as `CAST([Gender] AS INTEGER) = @gender` with `'F'`, an int-vs-string compare a strict server rejects; second class GAP-08: G-01 recorded `pass` with "left to `test-all`" in its sub-bullets, which `work-plan.ps1` validates only on the head line and one spelling; no CI ran TO-37 (6d69aeb09 never built: Linux legs ran 89c474425, Windows restore failed without #6295) — G-01 — preventable: yes

### Aggregate

1 finding, GAP-02 (second class GAP-08): a known-issue gate claimed for every provider from one provider's measurement, against the plan's own recorded SQL and with a strict-provider container already in use.

### Recommended durable fix

- GAP-02 → `docs/testing.md` *Gating an assertion failure* (embedded by `skills/work-plan/SKILL.md:73`): an unscoped `[ActiveIssue]` on bare `[DataSources]` is measured on one strictly typed provider and one file DB before pinning; a recorded mismatched-type compare (`CAST(col AS Int) = 'F'`) predicts a server error, so scope the gate or use `no-declaration:`.
- GAP-08 → `scripts/work-plan.ps1` -Validate: fold G-01 sub-bullets into the "left to CI" check and match "left to `test-all`" / "pending"; warn on a bare-`[DataSources]` P8 row measured on SQLite only with no reason.

### Continuity with rounds 1-2

- GAP-02 recurs from round 2's second class (SUG001), in the same #6298 area: a cross-provider claim stated from one provider.
- Round 1's GAP-07 fix (sibling gate inheritance) landed but does not cover a new gate's reach.
- Round 2's recommended P8/critic rule ("sibling fixture does not coincide") was not found in `docs/work-plan.md` or `agents/plan-critic.md`; unverified whether it landed under other wording.

## Round 4 — reviewed HEAD 47905b5b9

- **MAJ001** (E-9 folds an inlined parameter against enum literals to `1 = 0`) — GAP-03 — P7's E-9 row counts `TryEvaluateNoParameters` callers, not the operands and partners that reach `TryEvaluateAsProviderValue`'s `result is Enum` key: no row for an unregistered enum, an inlined parameter, or an enum `SqlValue` literal kept by `SetValueToSqlConverter`; TO-27..TO-33 all use the registered `ApiGender`. Second class GAP-02: P10 recorded only the opposite direction, unmeasured. Critic round 3 (delta on A-2) existed; the partner census (`plan-critic.md:154-155`) was not applied to E-9 — — — preventable: yes
- **MIN001** (E-3 matches `p.Gender.Equals((object)ApiGender.Female)` on the plain column) — GAP-02 — D-3 assumed its `IsDefaultMappedTo` gate selects only the projected cast and never checked that the uncast column satisfies it; TO-18's twin with `ApiGender` would have settled it. Second class GAP-05: TO-18 pins only the unrelated-enum half. The gate vector (`plan-critic.md:136`) was applied only to the unrelated-enum direction — — — preventable: yes
- **SUG101** (TO-30 never sends a null `ApiGender?`) — GAP-05 — TO-30 names Nullable but has no null value as a discriminating input, so E-8's nullable null path had no obligation that could go red — — — preventable: yes
- **REG001** (E-8 converts every column-less parameter; a selected `ApiGender` parameter sends `'F'` and cannot read it back; raw SQL `{gender}` goes from 1 to `'F'`) — GAP-03 — P7's E-8 row counts registrations, not consumers of the no-descriptor branch; projection, raw SQL and read-back have no row. E-8 entered through A-2 with no D-n, so no reach line existed; critic vectors `plan-critic.md:145,152,157` (substitute value per consumer, naming `Sql.AsSql`) were not applied in round 3 — — — preventable: yes

### Aggregate

Three of four findings (MAJ001, SUG101, REG001) sit in E-8/E-9, added by A-2 with "D-1..D-3 stand" and no new D-n, so no failure-mode or reach line existed for the critic vectors to attack; P7 filled the gap with symbol-keyed rows. Dominant class GAP-03 (2 of 4), then GAP-02 and GAP-05 (1 each). The rule "an amendment that adds an edit-point with a new predicate must add its own D-n" exists nowhere in the corpus; the #5932 ledger recommended it (`plans/issue-5932-mark-optional-row-values/gaps.md:259`).

### Recommended durable fixes

- GAP-03 ×2, GAP-05 ×1 → `docs/work-plan.md` P11 semantics plus `work-plan.ps1 -Action validate`: an `A-n` adding an `E-n` with a predicate outside every existing D-n's scope must carry a new D-n (chosen / failure mode / reach); "D-n stand" is rejected when the `A-n` cites a new `E-n`.
- GAP-03 ×2 → `skills/work-plan/SKILL.md:101`: widen the per-admitted-kind trigger to any `E-n` predicate keyed on a type or an absence (`result is Enum`, no column descriptor), owing one P7 row per consumer (comparison, projection / `Sql.AsSql`, raw SQL, read-back) and per partner (column, parameter inlined and not, literal), registered and unregistered.
- GAP-02 ×1 → `agents/plan-critic.md:136`: a gate keyed on a registration is also satisfied by the uncast form of the intended subject; demand a twin TO-n in that direction.

### Continuity with rounds 1-3

- GAP-03 recurs from round 1 MAJ001: P7 counted a symbol (flag name, then callers, then registrations) rather than the population reaching the branch.
- GAP-05 recurs from round 2 SUG001: a D-n failure mode with no discriminating TO-n (D-3 now, D-2 then); `plan-critic.md:131` covers only inputs a failure-mode line names, and MIN001's input was never named.
- GAP-02 recurs from rounds 2-3: an outcome stated in P10 or a D-n without a probe.
- Round 3's GAP-02 fix (`docs/testing.md`, 4a02833) landed; no round-4 finding falls in its scope.
- Correction to A-2: critic round 3 was a delta on A-2; A-2's "No critic round on this amendment" is stale.

## Round 5 — reviewed HEAD 8025303f4

- **MAJ001** (mirrored and projected inline-array `Contains` sent `@api = 1`, `ExpressionBuildVisitor.cs:5716` `ConvertInPredicate`) — GAP-03 — D-4's reach line and P7's `ConvertInPredicate` NewArrayInit row (plan.md:116) listed IN shapes only where the searched value is the cast. `ConvertCompareExpression` was given both operand orders (`TryCompareInRegisteredEnum` with the arguments swapped, the TO-25 precedent from critic round 2), but the IN arm was not. P7's column-less-consumer row (:117) said that removing E-8 left every column-less consumer on master's ordinal. It did not record that master's `ConvertInPredicate` passes a descriptor from the value to the items only, so a value searched among E-1 pass-through items gets no descriptor. The projected form has been latent since U-4/P7's `Contains` row (TO-7 and TO-26 search the cast). E-8 hid it in A-2..A-5, and A-6 exposed it again. Second class GAP-05: TO-7, TO-26, TO-54 and TO-55 all search the cast — — — preventable: yes
- **MIN001** (`Sql.Constant` / `Sql.Parameter` lost inside `CastRegisteredEnum`, `ExpressionBuildVisitor.cs:5396`) — GAP-03 — P7's "E-14's partners" row (plan.md:118) lists the partner expressions (column cast, conditional/CASE, nullable cast, IN list, converter) but not the spellings of the client value a wrapping rewrite has to preserve. `ExpressionHelpers.MoveValueMarkerOutside` already existed on master, with callers at `DateFunctionsTranslatorBase.cs:781,1046`, so a search for how other rewrites wrap a client value would have found the convention. SKILL.md:103's partner list ("parameter inlined and not, literal") landed after A-6 and does not name value markers — — — preventable: partly
- **MIN002** (test comments claim master behaviour on DB2 / Jet, measured only on Firebird.5 / ACE) — GAP-10 — The DB2 and Jet failures first appeared in `test-all` 25700 on `fee066169`, after A-6. Against the A-6 plan the comment wording is a prose finding with no block to carry it. Measured against A-7 it would be GAP-06, since A-7 embeds *A narrowed provider set is a claim*. Critic round 13 had already named these comments as review-round-5 items, so the review re-found a known item rather than a miss — — — preventable: no
- **MIN003** (E-11 checked a `CanBeConstant` value once at build time and a cache hit skipped the check, `ExpressionBuildVisitor.cs:4270`) — GAP-02 — E-11 (plan.md:93) asserted that "a constant is checked once at build time" is safe. The plan already held the contrary fact: D-4's rejected line (critic round 8, TO-52) says a value read off a constant instance is not in the cache key. P4 had no row on how E-11's build-time `EvaluateExpression` reaches the cache key, which `work-plan/SKILL.md:143` has required since 2026-10-11. Critic round 12 raised exactly this case, and the answer was TO-75 "green". Second class GAP-05: TO-75's two queries had different shapes, so it could not hit the cache, although the plan already had the cache-hit pin idiom in TO-68 (`[QueryCacheTest]`, miss count) — — — preventable: yes
- **SUG001** (conversion message duplicated in `ExpressionBuildVisitor.ThrowIfOtherEnum` and `ConvertBuilder.cs:30`) — GAP-07 — The rule exists at `agents/code-reviewer.md:262` (new message literals go in `ErrorHelper`; a firm recommendation when the same literal appears at more than one site). Step 4 (`work-plan/SKILL.md:67-77`) embeds only `testing.md`, cross-cutting-core and analyzer sections, never review-rubric code conventions. A-6's `conventions:` line names *Test layout* only. E-11's own text ("fails as an unconvertible value does") points at the copied literal — — — preventable: yes
- **SUG002** (`ReconcileEnumValues`' two-enum branch, `SqlExpressionOptimizerVisitor.cs:189`, had no reaching test after E-14) — GAP-05 — The branch's only obligations, TO-50 and TO-51 (plan.md:170), have the proof "characterization (critic round 7 traced the red; not run before the fix)". `work-plan.md:154` says a characterization proves no new behaviour, so the branch never had an obligation that could go red. E-14 landed in the same round, upstream of it, and rerouted both inputs, which went unnoticed because no mutation was recorded in G-01. A-8's mutation leaves TO-50 green and only TO-78 red — — — preventable: yes
- **SUG003** (E-9 also fixes an unregistered enum, `(p.ID > 2 ? Gender.Female : Gender.Male) == gender` inlined, 0 rows on master) — GAP-03 — P7's E-9 row (plan.md:113) still counts `TryEvaluateNoParameters` callers. Round 4's MAJ001 named "no row for an unregistered enum" against this exact row. A-6 revised E-9 but its `re-derives:` line does not list that row, so the unregistered partner (and its release-note beneficiary) never got a row or a TO-n. Same shape as round 2's SUG001 (E-2 fixing a bug outside the feature) — — — preventable: yes
- **NIT001** (one-line chains in `ShuffledRegisteredEnumComparesAsNumericCast`, `EnumMappingTests.cs:3343`) — GAP-08 — A-6's `conventions:` line ("swept … no hits") was recorded before the round-12 tests (`36afe9926`). The round-12 G-01 row (plan.md:241) has no sweep count, although `work-plan/SKILL.md:318` and `definition-of-done.md:11` require one on the implemented tree. When A-7 did run the sweep it found chains 8 / nestedChains 1 and deferred them as "review items" instead of fixing them — G-01 — preventable: yes
- **NIT002** (one-line chains in `EqualsInstanceValueCheckedPerInstance`, `EnumMappingTests.cs:3430`) — GAP-08 — The same skipped implemented-tree sweep after the round-12 tests, and the same A-7 deferral of recorded hits — G-01 — preventable: yes
- **NIT003** (stale TO-50 / TO-51 comments after E-14, `EnumMappingTests.cs:2945`, `:2981`) — GAP-05 — Same root as SUG002. The comments describe the E-9 two-enum path that E-14 stopped these tests from reaching, and nothing showed it because TO-50/TO-51 were never red-proved. Second class GAP-10 for the wording itself — — — preventable: partly

### Aggregate

Of the 10 findings, GAP-03 has 3 (MAJ001, MIN001, SUG003), GAP-05 and GAP-08 have 2 each, and GAP-02, GAP-07 and GAP-10 have 1 each. All three GAP-03 findings are the same population miss on E-14 and E-9. P7 counted the partners of a rewrite but not which side of a two-sided consumer the value sits on (MAJ001), how the value is spelled (MIN001), or the unregistered enum the round-4 ledger had already named for row 113 (SUG003). The single most useful change is to extend the population rule at `work-plan/SKILL.md:103` to cover operand position and value spelling, and to require any amendment that touches an `E-n` to re-derive that `E-n`'s existing P7 row. That would have prevented MAJ001, MIN001 and SUG003, and probably MIN003 too, because the cache-key question is a property of the value spelling.

### Recommended durable fixes

- GAP-03 × 3 → `skills/work-plan/SKILL.md:103` (scout brief) — add to the partner census (1) operand position for every two-sided consumer: binary left/right, IN searched value vs list item (master's `ConvertInPredicate` passes a descriptor from the value to the items only), `Equals` receiver vs argument; and (2) value spellings a wrapping rewrite must preserve (`Sql.Constant`, `Sql.Parameter`, inlined; cite `ExpressionHelpers.MoveValueMarkerOutside`). Also state that an `A-n` revising an `E-n` re-derives that `E-n`'s existing P7 row against the census.
- GAP-05 × 2 → `docs/work-plan.md` P8 proof modes (next to :153-158) — a new branch whose only obligation is `characterization` has no obligation and needs a `control` with a G-01 mutation record. An amendment that adds an `E-n` upstream of an existing branch (E-14 ahead of E-9) re-runs that branch's mutation, and the branch's TO comments are re-derived with it.
- GAP-08 × 2 → `scripts/work-plan.ps1 -Action validate` plus `definition-of-done.md:11` — fail G-01 when its newest sweep count predates the newest commit or `P12` round that adds `TO-n` tests, and treat sweep hits recorded as "review items" as keeping G-01 open rather than satisfied.

### Continuity with rounds 1-4

- GAP-03 recurs (rounds 1, 4, 5): P7 counts a symbol or one spelling (flag name, callers, registrations, and now one operand order) instead of the population reaching the branch. Round 4's fix landed at `SKILL.md:103` (`3c4f232`, 2026-11-15 18:51), 21 minutes after the A-6 plan commit (`20adef8`, 18:30). No amendment before this round applied it to this plan, and A-8's `re-derives:` still omits the E-9 row (plan.md:113).
- GAP-05 recurs (rounds 1, 2, 4, 5): an obligation that exists but cannot go red. This round it appears twice: a `characterization` label on a new branch (TO-50/TO-51), and a cache-sensitive TO whose two queries never hit the cache (TO-75, MIN003's second class).
- GAP-02 recurs (rounds 2, 3, 4, 5): the plan asserted an outcome it held contrary evidence for (D-4's cache-key line against E-11). The governing rule (`SKILL.md:143`, `plan-critic.md:117`) predates the plan.
- GAP-08 recurs from round 3's second class: a gate stamped at a head earlier than the code it is supposed to cover.
- GAP-07 recurs from round 1 with a different rule: round 1 was a `testing.md` gate-inheritance rule (since embedded at `SKILL.md:73`); this round it is the `code-reviewer.md:262` `ErrorHelper` rubric rule, which step 4 does not embed.
- Round 4's P11 rule ("an `A-n` adding an `E-n` carries its own `D-n`") landed at `docs/work-plan.md:290`. D-4 exists for E-14, and no round-5 finding comes from a missing D-n.
- Not attributed: the reverted `=`/`<>` limit on E-7/E-9's provider-value retry (recorded in P10) and the Firebird/DB2 CASE-of-two-parameters gap (#6335, pre-existing). Neither is a finding.

## Round 6 — reviewed HEAD 829948e87

- **MIN001** (`((ApiEnum)x).Equals(api)`, typed `api`, cast with no column sent the ordinal) — GAP-03 — P7's `Equals(object)` row (plan.md:126) and TO-82 list the boxed-`E` spellings and the column-backed receiver. They have no row for a typed `E` argument against a column-less cast receiver, which E-14's `==` path handles but the `Equals` arm did not route to; second class GAP-02: P10:305 already recorded the column-less-receiver `Equals` as "unprobed" and no obligation followed — — — preventable: yes
- **MIN002** (projected cast over an expression with no column compared `'F'` with a number, silently 0 rows) — GAP-03 — D-1's "failure mode of the choice" names only the breadth of `ForKeys`. P7's column-less-consumer rows (plan.md:120-121) and TO-22 / TO-28..TO-33 cover the direct cast written in the predicate, never the projected form, where the pass-through has no descriptor to type the other side. P10:312 is the A-10 line that closes it; second class GAP-05, since no TO had a column-less projected cast as input until `ProjectedColumnLessEnumCast*Throws` — — — preventable: yes
- **MIN003** (`(ApiEnum)Sql.Constant(nullableValue)` internal error; `(byte)` cast around the marker ignored) — GAP-03 — A-9's MIN003 fix and TO-81 cover a marker over a plain `int`. P7's marker row (plan.md:128) names the wraps but not the casts or nullable underlying types a marker can sit under. Critic round 15 listed the `(byte)` narrowing as "open" in P11 and TO-81 never gained it; second class GAP-05 (TO-81 `int`-only) — — — preventable: yes
- **MIN004** (`Contains` failed for `ImmutableArray` struct collections and for a null list) — GAP-03 — P7's inline-`object`-list row (plan.md:127) and TO-80 enumerate `object[]`, `List<object>` and an inline array. They have no row for the collection-shape population: struct collections, null reference lists. Critic round 16 found the struct case after A-9, so `SearchAsRegisteredEnum` was written once and reshaped — — — preventable: partly
- **MIN005** (PR description described removed code, omitted behaviour changes) — GAP-07 — `pr-and-push.md:60` (*After every successful push: PR body check*) is a per-push append of a `## Follow-up commit` section. Nothing makes the body reconcile with the head when an amendment removes an `E-n` (E-3, E-8 and E-13 were removed, E-7 / E-9 split off) or adds an accepted behaviour change (`(object)1` now throws, P11 A-9). No P9 gate or P-block row carries the description — — — preventable: yes
- **SUG001** (CASE / evaluator fold needed its own tests; moved to #6713) — GAP-04 — E-7..E-9 entered via A-2 inside this PR, though TO-79 and round 5's SUG003 already showed a standalone effect for an unregistered enum, which `AGENTS.md` ("A distinct shared-engine fix … gets its own branch/PR", standalone-effect test) makes a separate PR. P5 has no separability question at A-2 or A-8, and the fold shipped without its own tests until the split — — — preventable: yes
- **SUG002** (no test for a byte-based enum or a nullable column) — GAP-05 — every `ProjectedEnumCast*` / `DirectEnumCast*` TO runs on `ApiGender` over the `char` `Person.Gender` column. P8 has no row for the underlying-type axis (byte enum) or the nullable-column axis, so no TO could go red for either; second class GAP-03: P7's partner census (E-14's partners row, plan.md:121) lists none of those axes. Same shape as round 4's SUG101 (nullable never sent) — — — preventable: yes
- **NIT001** (test layout) — GAP-08 — G-01 recorded the `test-diff-sweep.ps1` run at `1ce6d983b` with nestedChains 7, narrowedSets 6, continuationChains 4 and judged every hit "not a violation" (plan.md:289). If NIT001 is one of those hits, the gate ran and its hits were dismissed, as round 5's NIT001/NIT002 deferral. The finding text was not supplied beyond "test layout", so this cannot be confirmed — G-01 — preventable: partly
- **igor-MIN004** (igor-tkachev's MIN004: a literal of another type in `Equals(object)` on a registered enum not refused while a captured one was) — GAP-03 — E-11 (plan.md:94) decides a literal "once at build time", and A-9's E-16 turns a value of non-value type into `E?` by its static type. Neither enumerates {literal, captured, instance-held, marker-wrapped} × {`E`, other enum, string, int, null}. TO-83 pins one cell, `(object)1`. This is the third round in which a check keyed on one spelling of the value (A-8 and A-9 class lines) missed another; second class GAP-05 — — — preventable: yes
- **CI-LibRed** (`tests [all]`: Access LibRed red on `ProjectedEnumCastDistinctBy`, gate `AllAccess` vs `AllNativeAccess`) — GAP-06 — `testing.md` *A narrowed provider set is a claim* and the sibling-gate rule are in step 4's embedded baseline (`SKILL.md:73`, per round 1's fix). The set was copied approximately from `DistinctByMethodTests.cs:102` (`AllNativeAccess, SqlCe, Sybase, MySql57, FirebirdLess3`) at A-1 instead of verbatim. Second class GAP-08: G-01 for A-1 ran Access.Ace.OleDb only, and A-9 recorded LibRed as "not run" (plan.md:361) until A-10 — G-01 — preventable: yes
- **PROBE001** (`Sql.Constant` inside `Equals(object)` sent as a parameter on a plain enum column, a regression vs master) — GAP-02 — A-8's E-11 wrap hides the marker from `MoveValueMarkerOutside`. P7:128 recorded this as "deferred: unprobed", while stating in the same row that "E-11's wrap is master-reachable for the plain column". That is a checkable regression against master, deferred on a reason that is not a reason. Critic round 15 raised it and the lead stayed open — — — preventable: yes
- **PROBE002** (`new object[] { "F" }.Contains((object)(ApiGender)p.Gender)` returned a row where C# matches none) — GAP-03 — E-17 (plan.md:100) and P7:127 define the guard as "each client element of non-value type … an element of another enum throws". The item-type population is enums only, so a string or int item passes through the column's converter. Same root as igor's MIN004, in the list arm — — — preventable: yes

### Aggregate

12 findings: GAP-03 has 6 (MIN001, MIN002, MIN003, MIN004, igor MIN004, the `object[] { "F" }` probe), and GAP-02, GAP-04, GAP-05, GAP-06, GAP-07 and GAP-08 have 1 each. The GAP-03 rows share one cause. A check or rewrite is defined for the spellings the author had in mind (boxed `E`, `object[]`, an `int` marker, an enum item), and P7 enumerates the cases by symbol rather than as value spelling × static type × collection shape. P11's own `class:` lines for A-8, A-9 and A-10 all say "keyed on one spelling", so this is the plan's known repeating defect. The single change with the largest effect is a mandatory matrix in the scout brief for any `E-n` whose predicate keys on a value's type: owed one P7 row and one TO per cell of {literal, captured, instance-held, marker-wrapped} × {the target type, another enum, a non-enum, null} × {scalar, array, struct collection, null list}, plus the underlying-type and nullable axes.

### Recommended durable fixes

- GAP-03 × 6, GAP-05 × 1 (SUG002), GAP-02 × 1 (probe 1) → the scout brief in `skills/work-plan/SKILL.md:114` — extend the partner census (round 5's fix, which landed) with a value-spelling × static-type × collection-shape matrix for any `E-n` whose predicate keys on a value's type or enum identity (nullable and underlying-type axes included). Also add: a P7 row marked `deferred: unprobed` for a path that master can already reach is not a valid deferral, because the comparison against master is the probe.
- GAP-06 × 1, GAP-08 × 1 → `docs/testing.md` *A narrowed provider set is a claim* — add a do/don't example: a gate taken from a sibling is copied verbatim (`AllNativeAccess`, not the near-synonym `AllAccess`), and `AllAccess` / `AllNativeAccess` / LibRed are three different sets. Pair it with a G-01 rule that a new `[ThrowsCannotBeConverted]` set is run on one provider inside it and one outside before the push.
- GAP-04 × 1, GAP-07 × 1 → `docs/work-plan.md` P5/P11 semantics — an `A-n` that adds an `E-n` outside the originating feature's observable effect carries a separability line (standalone effect: yes/no, a PR when yes). A PR-description reconcile row is added to P9 at each amendment that removes an `E-n` or accepts a behaviour change.

### Continuity with rounds 1-5

- GAP-03 recurs for the fourth time (rounds 1, 4, 5, 6). Round 5's recommended fix (partner census plus value spellings, `SKILL.md:114`) landed and is present. It named marker and operand-position spellings but not the static-type and collection-shape axes. So the correction targets the census's scope, not its absence.
- GAP-06 recurs from round 1's MAJ002 (`DistinctBy` without its sibling's gate). A-1's fix copied the set approximately, and round 1's recommended embed landed. The remaining defect is verbatim copying and an out-of-set run.
- GAP-05 recurs (rounds 1, 2, 4, 5, 6): an obligation with one fixture (`ApiGender` over `char`, `int` marker, `(object)1`) that cannot go red for the neighbouring input. Round 4's SUG101 (nullable never sent) is the same axis as this round's SUG002.
- GAP-02 recurs (rounds 2-6). The "unprobed" P10/P7 lines (P10:305, P7:128) were written knowingly and then surfaced as findings. Round 5's GAP-02 (MIN003) had the same shape: contrary evidence already held in the plan.
- GAP-08 recurs from rounds 3 and 5: sweep hits recorded as "judged not violations" or gates stamped before the last code. NIT001's attribution is unconfirmed (finding text not supplied).
- GAP-04, GAP-07 (a different rule from round 5's `ErrorHelper` one) and the PR-body defect are new classes in this ledger. GAP-04 ties to round 5's SUG003 (unregistered-enum fix inside this PR).
- No GAP-01 or GAP-09 findings: every file touched had an `E-n` or `P11` amendment. The A-10 fixes went into `ExpressionBuildVisitor.cs` and `EnumMappingTests.cs`, both with `E-n`.
- Added after the attributor's run: NIT001 was most likely the two one-line chains A-9's tests added (`test-diff-sweep.ps1 -Ref 829948e87`: chains 2, both absent at `1ce6d983b`). A-9 never ran the sweep, so G-01's sweep was skipped rather than dismissed; the GAP-08 class stands.

## Round 7 — reviewed HEAD dc23e93f9

`plan.md:nnn` references are to the file when this entry was written; lines from P9 on have moved since. Attribution is against the plan as it stood before A-11.

- **PROBE101** (conditional with a registered-cast arm, `FormatException` on a query that works on master) — GAP-03 — U-4 and P7 (plan.md:37, :131-133) list the setters and readers of `ForKeys`, not the expressions that place a second operand beside E-1's retyped column, so a `?:` arm got no row; D-4's reach line (:80) even names "a cast nested inside a CASE or `??`" as not reached. P3 (:26) promised unchanged projection materialisation, and nobody re-checked it once `x.G == api` inside a selected conditional became translatable. Second class GAP-05: TO-59 (:206) has a literal `Male` arm and searches `Female`, so it never tests the value written for the client arm, and no TO selects the conditional — — — preventable: yes
- **PROBE102** (composite comparison holding the cast) — GAP-03 — P7's `JoinBuilder` row (plan.md:132) is closed as "covered by E-1, measured by TO-15", and TO-15 joins one cast column to another. No row covers a constructor key or an `Equals` of two anonymous objects, where the client member is built without the column — — — preventable: yes
- **PROBE103** (`(object)e` searched in an inline boxed array of casts) — GAP-03 — P7 has the mirrored typed list (plan.md:147, TO-76) and the inline `object` list searched for the column (:152, TO-80 / TO-84), but not their cross: a mirrored list with boxed items. The operand-position census and the boxing axis were each applied, never multiplied — — — preventable: yes
- **PROBE104** (`ToString()` over the cast named the stored member) — GAP-03 — No P7 row names a member translator as a consumer of the retyped column; `ToString` and `Convert.*` appear nowhere in the plan before A-11. Second class GAP-05: `ApiGender` has the same names and order as `Gender`, so only a reordered enum can show the wrong name, and TO-72's `ShuffledGender` (:210) runs through comparisons only — — — preventable: yes
- **PROBE105** (set operation of the cast and a client branch) — GAP-03 — P7's column-less row (plan.md:145, TO-45) covers a set-operation column holding a parameter, and TO-12 (:169) a `Concat` of cast with cast. The mixed pair has no row, although D-4 rejected E-13 (:76) because a set-operation column compared later went wrong — — — preventable: yes
- **PROBE106** (the cast read as a number) — GAP-03 — No P7 row for a numeric `Convert` over the retyped column, nor for an int column cast to `E` as the partner. P1 (plan.md:8) quotes `(int)p.Gender == 1` as a failing tree, and the plan never separated the compiler's form of `==` from a user's int cast. — — — preventable: yes
- **PROBE107** (join of the cast with client rows, remote too) — GAP-03 — P7's column-less row (plan.md:145) lists `EnumerableBuilder` and closes it with "all keep master's ordinal — covered by E-14". It never asks what that ordinal is then compared with, and E-14 rewrites only a client value inside the comparison, not a VALUES field — — — preventable: yes
- **CRITIC205** (wider `E` value truncated into the source enum) — GAP-03 — E-14 / D-4 have no row for an `E` value the source enum's underlying type cannot hold; P10 (plan.md:353) covers only a value with no counterpart (`(ApiGender)99`). Round 6's SUG002 raised the underlying-type axis, but A-10 tested only the safe direction (`byte` onto `int`), and `SKILL.md:115` names only the `byte`-based enum. Second class GAP-05 — — — preventable: yes
- **CRITIC206** (cast searched among `E` numbers of a subquery) — GAP-03 — U-4 (plan.md:37) names `ContainsBuilder.cs:169,193,209`, but P7 (:131) marks `Contains` "measured — covered by E-1" on client-list tests only (TO-7, TO-26). The sites were counted; the kinds of list that reach them were not — — — preventable: yes
- **CRITIC201** (one CASE, list or `??` over two registered columns stored differently) — GAP-03 — P7's partner rows (plan.md:146-147) name "a column cast" as one partner and never split it by how the column is stored. Nearly every fixture uses the `char`-mapped `Gender`, so no TO brings two storage forms together — — — preventable: partly
- **CRITIC202** (cast over a value read from several places) — GAP-02 — A-10 (plan.md:420) made the pass-through depend on `GetColumnDescriptorForComparedValue(...) != null`, and P10 (:359) states the premise that a column descriptor is enough to type the other side. Nobody checked that one descriptor speaks for every source of a set operation, CTE, `?:`, `??` or aggregate. A-10 carries no D-n for the condition, and its `re-derives:` (:422) omits E-1, P5 and P7. Second class GAP-03 — — — preventable: partly
- **CRITIC203** (a column with no descriptor taken as stored alike) — GAP-02 — Same unchecked A-10 premise from the other side: it asks whether the whole value has a descriptor, never whether one of its sources (client rows, raw SQL) has none. Second class GAP-03 — — — preventable: partly
- **PROBE108** (differing schema defaults of `S` and `S?`) — GAP-03 — No plan row lists storage by schema default, or a default registered for one of `S` / `S?` only. The plan already knew the default lookup is nullable-sensitive: TO-30 (plan.md:187) exists because E-8 had to unwrap `Nullable`. Second class GAP-02 — — — preventable: partly
- **CRITIC204** (the same defaults with no column behind the cast) — GAP-03 — Same missing storage row as PROBE108. The column-less partner rows (plan.md:146, TO-28..TO-33) all run on schemas where `S` and `S?` write the same value — — — preventable: partly
- **PROBE109** (behind `Distinct` / `Concat` a client `S` value converted to `E`, regression against master) — GAP-03 — P7's only E-2 row (plan.md:137) counts callers of `ApplyConversions` and says E-2 alters only its input. It has no row for where the descriptor comes from; behind `Distinct` or a set operation it is the projected member's, typed `E`, so the arm runs in reverse. Second class GAP-05: D-2 (:61) named the breadth, and TO-11 / TO-12 only read the column back — — — preventable: yes
- **PROC001** (D-2's failure mode named PROBE109's breadth and no test followed) — GAP-05 — D-2 (plan.md:61) says any two different enums convert, registered or not. After round 2 raised this, A-3 added TO-34 (:191) for the unregistered pair only, the direction where the breadth helps. The registered pair in reverse got no TO-n or P10 line — — — preventable: yes
- **SUG7-tests** (R7-SUG001..SUG004, tests that could not fail) — GAP-05 — TO-59 searched the wrong value and ran `??` over a non-nullable column; TO-77's `Sql.Parameter` arms were recorded as "guard only" (plan.md:214) and kept; the column-less throws were type-only; the null boxed list had no arm. Critic round 16 had already named three of the four areas (type-only assertions, `Sql.Parameter` arms, null lists) and left them "open, not re-checked this round" (:569), against `docs/work-plan.md:412` — — — preventable: yes

### Aggregate

17 findings: GAP-03 has 13, GAP-02 has 2 (CRITIC202, CRITIC203) and GAP-05 has 2 (PROC001, SUG7-tests). 12 are preventable: yes, 5 partly.

One cause is shared by 15 of the 17, all but PROC001 and SUG7-tests: E-1 hands on a column whose CLR type is `E` while its value stays in `S`'s stored form. The plan mapped the sites that set or read the flag, not the consumers that put a second value beside that column. D-1's failure-mode line (plan.md:53) looked only at a consumer reading the CLR type, never at how the other operand is written. PROBE109 is the mirror case: a descriptor typed `E` meets a value of `S`.

The findings form two layers:
- **Missing consumer or partner** (PROBE101..PROBE107, CRITIC205, CRITIC206, PROBE109): one consumer census before approval would have found these.
- **Missing storage form** (CRITIC201..CRITIC204, PROBE108): these need a second axis, how each column stores the enum, which no corpus rule asks of a census over enum values.

The change with the largest effect is running A-11's shape probe (master, head and the in-memory answer, over a consumer list) when a pass-through is first proposed, not at review round 7.

### Recommended durable fixes

- GAP-03 × 10 (PROBE101..PROBE107, PROBE109, CRITIC205, CRITIC206) → `skills/work-plan/SKILL.md:115` — add a trigger for an `E-n` that changes an expression's CLR type but keeps its stored value (retype, pass-through, dropped cast). It owes a run probe, not a symbol search: each consumer against master, head, the plain-column twin and LINQ to Objects. Extend the consumer list with `?:` / `??` arms (compared and selected), composite keys, the other branch of a set operation, client rows, a `Contains` subquery, boxed items, member translators (`ToString`, `Convert.*`), numeric casts, and a descriptor that belongs to a projected member. Name the wider underlying type beside the `byte` one.
- GAP-03 × 3, GAP-02 × 2 (CRITIC201..CRITIC204, PROBE108) → `skills/work-plan/SKILL.md:115`, mirrored at `agents/plan-critic.md:164` — add a storage axis to the matrix: `MapValue` text and integer, by-name schema default, value converter, `DataParameter` converter, number held as text, default registered for only one of `S` / `S?`; plus one cell with two columns stored differently and one with a source that has no descriptor. A condition of the form "has a column descriptor" must say what it means for a value with several sources.
- GAP-05 × 2, GAP-02 × 2 (PROC001, SUG7-tests, CRITIC202, CRITIC203) → `agents/plan-critic.md:189` and `scripts/work-plan.ps1 -Action validate` — `:189` fires only on a code-spanned input in a failure-mode line; make it fire on a population stated in prose too ("any two different enums"), with one TO-n or P10 line per direction. In `validate`, warn when an `A-n` changes an existing `E-n`'s condition but its `re-derives:` omits that `E-n` or P7, and when a P12 outcome still reads "open" at `-Done`.

### Continuity with rounds 1-6

- **GAP-03 recurs for the fifth time** (rounds 1, 4, 5, 6, 7), with the same mechanism as round 1's MAJ001: a consumer that runs only once E-1 lets the operand build. Round 1's fix is at `SKILL.md:125`; it asks for a list of methods consuming the operand, not for what the other operand holds.
- **Round 4's per-consumer census** landed on 2026-11-15 (`3c4f232`), before A-8..A-10. Its trigger fired when A-10 changed E-1's condition to an absence ("no column descriptor"), but A-10 re-derived neither E-1 nor its P7 rows. So the rule existed and was not applied, and its consumer list lacks most of this round's consumers.
- **Round 4's rule that a new predicate carries its own D-n** (`docs/work-plan.md:363`) landed. It is worded for a new `E-n`, so A-10's changed condition on E-1 did not trigger it.
- **Round 5's operand-position and spelling census** landed at `SKILL.md:115`. PROBE103 is a product of two axes it lists separately.
- **Round 6's value matrix** landed on 2026-12-21 01:08 (`ba05313`): after critic round 16 and A-10, but before the reviewed head was built (20:05). It was first applied in this round, as the axes of A-11's probe, and is what surfaced the probe findings. Its axes describe the client value, not the column's storage, which left the second layer to critic rounds 17-31. Its other fixes (verbatim sibling gates, separability, PR-body reconcile) also landed, and none of those defects recurs.
- **CRITIC205 recurs from round 6's SUG002** (underlying-type axis): the obligation was added in the safe direction only.
- **PROC001 and PROBE109 recur from round 2's SUG001**: same line, same arm (E-2 / D-2). Round 2's recommended rule (every failure-mode line maps to a discriminating TO-n) had not landed in that form; the nearest rule, `plan-critic.md:189`, covers code-spanned inputs only. Round 4's continuity note reported the same limit.
- **GAP-05 recurs** (rounds 1, 2, 4, 5, 6, 7). Round 5's rule that a new branch whose only obligation is `characterization` has no obligation was not found in `docs/work-plan.md`, `plan-critic.md` or `work-plan.ps1`; TO-59 was such a row.
- **GAP-02 recurs** (rounds 2-7), again as a premise written into P10 without a probe.
- **Open critic objections reaching review** recur from round 6's PROBE001 (an open round-15 lead), now with the round-16 test leads. The rule at `docs/work-plan.md:412` dates from 2026-10-15. The stricter wording (`b6987c1`, 2026-12-28) landed after these leads were left open, so this round does not test it.
- GAP-04, GAP-06, GAP-07, GAP-08 and GAP-10 do not recur as first classes. No GAP-01 or GAP-09.

## Round 8 — reviewed HEAD dc117266c

`plan.md:nnn` references are to the committed plan before A-13. Attribution is against that version. PROC801, PROC802 and CRITIC801 are defects of this round's own drafts, caught before any push.

- **igor-MAJ003** (selected `Equals` on a registered cast fails with `must be reducible node`) — GAP-03 — P7's `Equals(object)` row (plan.md:151, from A-9) lists receivers, values and directions but not where the call stands, so a selected call and an eager load have no row and TO-82 / TO-83 (:217) test filters only. A-11's consumer row (:153) names "comparison operator" as an axis but no selected `Equals`, so "no cell that master answers is lost" (:455) was claimed over a set without it. Second class GAP-08: the reviewer posted the defect as MIN005 on 2026-12-22, a week before `b4e065c6f`, and neither the committed plan nor the round 7 ledger mentions it — — — preventable: yes
- **igor-MIN006** (both arms of every conditional visited a second time) — GAP-03 — E-31 (plan.md:118) runs when neither arm is a registered-enum column, which also admits every conditional without an enum; no P7 row names that population, and no D-n or cost line covers it. The comment in `VisitConditional` (`ExpressionBuildVisitor.cs:2274` at the reviewed head) already said the arms must not be re-visited, with the measured cost. Critic round 24 (:704) found the same cost in the sibling E-32 and it was fixed there only. Second class GAP-08: A-11 was pushed with G-09 "blocked", with no code-reviewer read (:364) — G-09 — preventable: yes
- **igor-NIT001** (`StoresEnumNumbers` cached by column only) — GAP-03 — E-27 (plan.md:115) chose the per-column cache in critic round 19, when the enum passed in was the column's own. E-34 (:122) later added `AreStoredDifferently`, which passes another column's descriptor with the first column's enum, and A-11's `re-derives:` line does not name E-27. No query was found whose rows depend on it — — — preventable: partly
- **PROC801** (first fix conditioned on "either side is an enum") — GAP-03 — The draft condition had no row for a plain or unregistered enum, the population it would have moved from SQL to the client, and no decision with a failure-mode line. The narrower test (registered onto another enum) was already the condition of E-16 (plan.md:100). Critic round 33 caught it by reading — — — preventable: yes
- **PROC802** (second fix conditioned on `SqlPathExpression`) — GAP-02 — The draft assumed the failed comparison comes back in one shape and did not list what the fallback can return; `(E)null` for a projected cast is the second. Eager loading had been named as uncovered in critic round 33, before this version was written. TO-106 and the round's probe caught it — — — preventable: yes
- **CRITIC801** (half of the cells expect `false` on every row, the `Distinct` cell cannot fail) — GAP-05 — The first test had no cell with a true and a false row for each shape, so a constant `false` passed. `Distinct` kept the row's key, so removing it changed nothing. Critic rounds 34 and 35 caught it; negated, two-cast and comparison-only `Distinct` arms were added — — — preventable: yes

### Aggregate

GAP-03 has 4 of the 6 findings; GAP-02 and GAP-05 have 1 each. 5 are preventable: yes, 1 partly (igor-NIT001). None was unpreventable.

The common cause of the GAP-03 rows is a condition or helper written for the registered cast in a filter, without listing what else reaches it: a selected call, a conditional with no enum, another column's descriptor, a plain enum.

The most useful single change is to compare `Equals` with `==` in every place a comparison can stand. `==` already had the step `Equals` lacked, and copying that step is the final fix. Starting there would have prevented igor-MAJ003 and both dropped fixes.

Two of the three reviewer findings also had a warning on record before the push: MIN005 on the PR, and the code comment against re-visiting the arms.

### Recommended durable fixes

- GAP-03 × 2, GAP-02 × 1 (igor-MAJ003, PROC801, PROC802) → `docs/acting-on-findings.md:77`. The rule "attack a fix's own new condition" exists and was not applied before the first two drafts. Add the missing first step: when a sibling spelling (`==` beside `Equals`) handles the same input correctly, find the step it takes and reuse it before inventing a condition, and run both spellings filtered, selected and in an eager load. The census at `skills/work-plan/SKILL.md:115` also exists and already lists "projection" and "registered and unregistered"; it was not applied to the `Equals` row, so it needs no new text.
- GAP-08 as second class × 2 (igor-MAJ003, igor-MIN006) → `docs/definition-of-done.md:32`. The rule that an amendment pushed to an open PR gets a code-reviewer pass first exists (2026-11-24) and was not applied to A-11. Add that the same `G-09` line lists every open finding of every reviewer on the PR, by ID, with its outcome. The re-query of reviews before the first push also exists, at `skills/review-pr/SKILL.md:894` (2026-11-12), but it is in the review skill and leaves no record in the plan.
- GAP-03 × 1 (igor-MIN006) → `agents/plan-critic.md:154`. The rule on repeated visits exists (2026-12-20, before E-31), but it starts only from an anti-goal that calls the visit a constant cost. E-31 said "its arms are visited again" in P6 and made no cost claim. Make it start from any `E-n` that visits a child again: name the populations that pay for it and measure visits at three depths.

No new rule is proposed for the other two. CRITIC801 is covered word for word by `agents/plan-critic.md:101` ("a true and a false row for a boolean"), and the critic applied it before the push. igor-NIT001 is a single miss: the nearest text, the "seventh" case at `docs/work-plan.md:384`, covers a new caller of a query-cache key helper, not of a helper with its own cache.

### Continuity with rounds 1-7

- **GAP-03 recurs for the sixth time** (rounds 1, 4, 5, 6, 7, 8). This time the missing axis is the place of the call (filter, selected value, eager load), not the value or the storage. Round 4's per-consumer census (2026-11-15) already named projection, before A-9 wrote the `Equals` row.
- **igor-MAJ003 has the same root as round 6's MIN001 and igor-MIN004**: `Equals` handled apart from `==`, and missing what `==` does. The reviewer dates the regression for a nullable `E` value to `0d0c103d7`, which is round 6's own fix (A-10).
- **Round 7 missed MIN005.** Its ledger has no row for it, although it was posted on the head that round reviewed. This is the second time open knowledge reached the next review as a finding, after round 6's PROBE001; that one was at least recorded in the plan.
- **igor-MIN006 is new in kind**: the first cost finding in this ledger. It repeats a known pattern, a fix applied to one of two siblings (E-32 but not E-31).
- **Round 4's rule that a new condition carries its own decision** (`docs/work-plan.md:365`) exists and was not applied to E-31, nor to the first two drafts of E-35.
- **GAP-05 recurs** (rounds 1, 2, 4, 5, 6, 7, 8), but for the first time only in a draft: the critic found it before the push. The same holds for GAP-02 (rounds 2-8). For these two classes the process worked, at the cost of three critic rounds.
- GAP-04, GAP-06, GAP-07 and GAP-10 do not occur. No GAP-01 or GAP-09. GAP-08 appears only as a second class.

### Later drafts of the same round (E-38 to E-42, critic rounds 36-43, code-reviewer)

- **PROC803** (an ordering answered by the stored value in a filter, three versions) — GAP-02 — Each version decided "within a filter" by a different flag and missed another way into the projection: a call, a cached subquery, `Distinct`. Critic rounds 36-38 found them by reading. Resolved by the user's decision to refuse the ordering everywhere — — — preventable: yes
- **PROC804** (a function's argument given the stored value, three versions) — GAP-03 — The first version marked extension calls only. Member translators, `string.Format`, group keys and set functions were found one critic round at a time (39-42), because the ways a function's argument gets built were never listed first. The list that ended it is P7's function row — — — preventable: yes
- **PROC805** (a key of `ROW_NUMBER` refused, `ProjectedEnumCastDistinctBy` red) — GAP-05 — The first set-function rule had no control for a function that only partitions by the cast. An existing test caught it — — — preventable: yes
- **PROC806** (the drafts said that the pushed head calculated `(E)x + 1` with the stored value) — GAP-08 — The defect belonged to an earlier version of E-39, not to the pushed head. Found by reading which arms fail on the head, just before the push question — — — preventable: yes
- **PROC807** (three new rules without effect, and one, `1.4 == (double)(E)x`, without a test) — GAP-05 — The new conditions got no mutation until the plan validator asked for the line. The mutations found all four in one run; three rules were removed, the fourth got two arms — — — preventable: yes

The common cause of PROC803 and PROC804: a rule was written for the shape at hand, and the critic supplied the census of the others. Listing the consumers first (the per-consumer census of round 4) would have saved about five critic rounds.

## Round 9 — CI on HEAD 4a38fa563

- **CI901** (`RegisteredEnumEqualsInSelect`, `DistinctNullObject`, red on the four native Access legs) — GAP-05 — TO-106 names `[DataSources]`, but its measured set has no native Access configuration, although Access.Ace runs locally and earlier amendments used it. The shape's constants give `SELECT DISTINCT 0, False`, which Jet and ACE cannot run (#6955). The product code was right — — — preventable: yes

One finding, no aggregate. A round that adds `[DataSources]` tests with constants in the select list should run them once on Access.Ace.Odbc or Access.Ace.OleDb before the push.

## Round 10 — reviewed HEAD 55af6c823

- **MAJ007** (a number read deeper in a compared operand, `(long)((E)x & e) == 2L`, ran on the stored value, `ExpressionBuildVisitor.cs` `VisitUnary`) — GAP-05 — E-40, the rule that prevents it, was withdrawn under A-14 because its mutation changed no test and none of 20 probed shapes. All of them had an `int` outer conversion, which `RestoreCompare` strips before the flag is set, so none could have shown a difference — — — preventable: yes
- **MAJ008** (a selected ordering over a column with integer `MapValue`s compared the mapped number) — GAP-05 — TO-110 pins the selected ordering on a text column only, and P10 stated "the client answers a selected one" for every storage — — — preventable: yes
- **SUG200** (no test for a sort or group key over stored numbers, which the description states) — GAP-05 — E-38's exemption had its control in filters and projections, not in key position — — — preventable: yes
- **NIT200** (two `SelectMany` calls in method syntax) — GAP-10 — no sweep category lists it — — — preventable: no
- **NIT007** (parameter alignment) — GAP-10 — the columns exist only once the longer type is written — — — preventable: no
- **PROC1001** (the first version of E-43 asked another conversion than the reader, the second refused nullable casts) — GAP-03 — The check was written from the observed symptom, not from `ToReadExpression`. Critic round 45 found the first by reading, the probe over nullable casts the second — — — preventable: yes
- **PROC1002** (TO-112, TO-116 and TO-117 had no red run) — GAP-08 — The validator asked for it under A-14; the run was left for later — — — preventable: yes

The common cause of MAJ007 and MAJ008: the probe set varied the shape of the expression, not the storage of the column and the type of the number. A rule about stored values needs one probe column per storage (text, E's numbers, other numbers by `MapValue`, other numbers by a converter) and one outer conversion besides `int`.
