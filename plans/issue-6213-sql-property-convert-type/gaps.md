# Gap ledger — PR 6268 (issue/6213-sql-property-convert-type, no work plan)

## Round 1 — reviewed HEAD b30089e14e9494314d638688dbb9d4b0d6df7316

No plan exists on this branch, so each row names the absent block that would have carried the finding. No `P9` results exist.

- **MAJ001** (this review) — GAP-03 — needed a `P7` row for the readers of the shape `HandleSqlProperty` emits: `EntityBuilderParser.cs:76` `Canonicalise` plus `EntitySetterBuilder.cs:172,187` `IsIgnored`/`FindOverride` and their `UpsertBuilder.cs:128,135` callers, which match by `ExpressionEqualityComparer`; `UpsertBuilder.cs:120` names `Sql.Property` as a selector shape, so a tree-wide search of the touched call reaches it; the row also needed a `P3` delta for "master throws, head drops silently" and a probe; second class `GAP-05`, no `TO-n` on `.Set`/`.Ignore` with `T` differing from the member — — — preventable: partly (the sweep finds the site, but the PR's and igor's Upsert/EntityInsert/EntityUpdate class runs were green because no existing test has that selector shape, so only a per-reader probe exposes it)
- **MIN001** (igor) — GAP-02 — needed a `P4` row probing the guard's whole domain at `ExposeExpressionVisitor.cs:355` (`T` value or reference, by member value or reference): #6213 states the requirement as "converted to `T` when the types differ", so it was named, and the PR body and code comment instead assert that reference `T` must keep the plain access because of `Sql.Property<object>` over `int`, which a master probe of the shapes that actually need it (`.Equals`, `DynamicGoesBanana2`) would have tested; the alternative outcome is a `P10`/`P3` line deferring `object` with a reason — — — preventable: yes
- **MIN002** (igor) — GAP-07 — rule exists at `testing.md:583` (added 2026-10-17 in `ed602b5`, before the PR's 2026-11-08 commit), and no step 4 embed of *Test layout* (`work-plan/SKILL.md:70`, triggered by a `P6` edit-point under `Tests/`) put it in front of the author; neither `CONTRIBUTING.md` nor `.github/copilot-instructions.md` carries it, and the rule lives only in the agent corpus an external contributor has no reason to read — — — preventable: yes
- **NIT001** (this review) — GAP-07 — rule exists at `testing.md:598` (added 2026-10-12 in `406f742`), finding at `Issue6213Tests.cs:39`; same absent step 4 embed as MIN002 and the same absence from contributor-facing docs — — — preventable: yes
- **NIT001** (igor) — GAP-05 — needed a `P8` obligation per surface `Sql.Property<T>` reaches: `TO-n` for `Set(...).Update()` and `Value(...).Insert()`; the PR's three tests at `Issue6213Tests.cs:29,44,58` cover only the three read shapes in #6213 — — — preventable: yes

## Aggregate

3 of 5 findings trace to blocks a Tier M plan would have required (`P7`, `P4`, `P8`). The other 2 trace to the step 4 convention embed; both share one cause: the house test rules never reach a contributor outside the agent corpus.

## Recommended durable fixes

- GAP-07 × 2 → `CONTRIBUTING.md`: state the two test-layout rules (no new `Issue<N>Tests.cs`, one call per line in a chain).
- GAP-03 × 1 → scout brief in `work-plan/SKILL.md` step 5: when an edit changes the node a rewrite emits, list every reader that matches that output structurally, and probe each input that throws on master and now gets through.
- GAP-05 × 1 → `testing.md` *Test layout* or `P8` semantics in `work-plan.md`: a fix to a rewrite shared by read and write paths owes one `TO-n` per path kind.

## Round 2 — reviewed HEAD d90d0708d8ed672c1ba8b4f331e0c928c63eba6c

No plan exists on this branch, so each row names the absent block that would have carried the finding. No `P9` results exist. The engine code behind the first three findings comes from two fix commits written after Round 1: 91ae5b50a5 (2026-12-20) and da9c815cc8 (2026-12-23).

- **igor-MIN003** (igor, still open) — GAP-02 — needed a `P4` row asking what `(U)Sql.Property<T>(x, m)` returns when the conversion to `T` changes the value: #6213 names the behaviour ("converted to `T`", see Round 1 MIN001), but 91ae5b50a5 asserted "A cast applies to the member rather than to T" for every `T`, from the two cases that need it (`(int)` over `object`, `(int?)` over a NULL `int`); da9c815cc8 carried that into `CastPropertyMember` (`ExposeExpressionVisitor.cs:1043-1060`), while its own split-cast arm (`:1067-1077`) does go through `T`; second class GAP-05, `ExchangeRate.Data` seeds `Usd` only as 10 and 30 (`DynamicColumnsTests.cs:1068-1069`), so no cast test could see the lost conversion — — — preventable: yes
- **MIN004** (this review) — GAP-03 — needed a `P7` row for `ParseSet` (`UpdateBuilder.cs:593`), which strips only an outermost `Convert` from a field selector and serves both `.Set` (`UpdateBuilder.cs:959`) and `.Value` (`InsertBuilder.cs:570`): da9c815cc8 taught `Canonicalise` (`EntityBuilderParser.cs:88-90`) that an `[ExpressionMethod]` expansion arrives inside `Sql.Alias`, but no other consumer of a selector got the same treatment, and Round 1's MAJ001 reader list omitted `ParseSet` too; second class GAP-05, wrapped selectors are tested only on entity builders (`EntityUpdateTests.cs:167`, `UpsertTests.Single.cs:217`) and `.Set(...).Update()` / `.Value(...).Insert()` only unwrapped (`DynamicColumnsTests.cs:1302`, `:1328`) — — — preventable: yes
- **MIN005** (this review) — GAP-05 — needed a `P8` `TO-n` for nested `Sql.Property` with `T` different from the member type: 91ae5b50a5 added the boxing and, in the same commit, `SqlPropertyThroughBoxedStructMember` (`DynamicColumnsTests.cs:1359-1369`), so the nested reader was known, but the test uses `Sql.Property<decimal>` over a `decimal` member; in that cell the fallback `DynamicColumnInfo`, typed by `T` (`MemberHelper.cs:150`), already matches the column type, so the test cannot go red for this defect; second class GAP-03, no `P7` row for `HandleSqlProperty` as a reader of its own output through its first argument (`ExposeExpressionVisitor.cs:368`) — — — preventable: partly (the shape was in hand and still got the one `T` that agrees; the rule that forces a separating input, `work-plan.md:266`, binds only `control` rows of a plan)
- **SUG001** (this review) — GAP-05 — needed a `P8` `TO-n` per column kind (flat, nested, dynamic) for the changed `Canonicalise` / `BuildBindings`: the comment at `EntitySetterBuilder.cs:51-55` names nested and dynamic columns as shapes the match key must cover, and the test files the PR edited already hold both models (`EntityUpdateTests.cs:338`, `:394`; `EntityInsertTests.cs:267`, `:323`; `UpsertTests.Single.cs:777`, `:821`), yet all converted-selector tests use flat columns — — — preventable: yes

### Aggregate

4 of 4 findings trace to blocks a Tier M plan would have required: `P4` ×1, `P7` ×1, `P8` ×2. The common shape is a missing cross, not a missing idea. The fixes tested wrappers, setters, nested calls and casts one at a time, and left out wrapper × plain setter, nested call × different `T`, cast × a value `T` changes, and converted selector × nested or dynamic column. The rules that ask for most of these crosses were already in the corpus, but in plan-only documents, and both fix commits were made on a branch with no plan. The single change with the widest effect is to make the reader sweep at `work-plan/SKILL.md:124` bind a fix commit on a plan-less branch, with those axes named. That covers three of the four (igor-MIN003, MIN004, MIN005).

### Recommended durable fixes

- GAP-02 × 1, GAP-03 × 1, GAP-05 × 1 (igor-MIN003, MIN004, MIN005) → `docs/acting-on-findings.md`, beside `:59` and `:67`: a fix that changes the node a rewrite emits, or teaches one reader a new wrapper, runs the reader sweep at `skills/work-plan/SKILL.md:124`, plan or no plan, and covers readers outside the diff. Precedent for the wording: `:25` ("plan or no plan").
- Same three findings → `skills/work-plan/SKILL.md:124`, extend rather than duplicate: (a) readers include code that strips or type-tests `Convert`, not only `ExpressionEqualityComparer` lookups, and the rewrite itself when it visits its own arguments; (b) every reader, setters included, is probed directly and behind an `[ExpressionMethod]`; (c) beside the NULL row, probe a row whose value the conversion changes (10.7 read as `int`), with `T` different from the member at each nesting level.
- GAP-05 × 1 (SUG001) → `docs/work-plan.md:196`: split "an entity-builder selector" into flat, nested and dynamic columns, the author-side twin of `agents/code-reviewer.md:199-202`.

### Continuity

- Round 1 MAJ001 (GAP-03, readers of the shape `HandleSqlProperty` emits) recurs as MIN004, and as the second class of MIN005. Its fix covered every path through `Canonicalise`, as the finding asked. The reader that does not go through `Canonicalise` was not in Round 1's list.
- Round 1 MIN001 (igor, GAP-02, the conversion to `T` probed on part of its domain) recurs as igor-MIN003. Round 1 left out reference `T`; its fix then dropped value-typed `T` under a cast.
- Round 1 NIT001 (igor, GAP-05, one `TO-n` per surface) recurs as MIN005 and SUG001. The surfaces it named (`Set`, `Value`) are now tested; the crosses are not.
- Round 1 MIN002 and NIT001 of this review (GAP-07) do not recur.
- All three Round 1 recommendations landed before either fix commit. The reader sweep (`SKILL.md:124`, first part) and the per-path-kind rule (`work-plan.md:196`) landed in c074913e, 2026-11-08 21:50. The contributor rules are at `CONTRIBUTING.md:361-362` (#6274, 2026-11-08) and `.github/copilot-instructions.md:46`. The GAP-07 fix went where its reader looks and held; the other two went to plan-only documents, and their classes came back.
- The corpus cites a "#6268 round 3" (`SKILL.md:124`, `bug-investigation.md:86`) that has no round in this ledger. The defects fixed in da9c815cc8 (`.ToString()` over NULL, widening casts, wrapped entity-builder selectors) were never attributed.

### Corpus trace

- igor-MIN003 · rule: `docs/work-plan.md:266` ("a cell under a narrowing conversion a fractional input", 217b0aaa, 2026-10-19), repeated for the critic at `agents/plan-critic.md:101`; `docs/acting-on-findings.md:71` (attack a fix's own new condition, since 2026-11-01) · why it did not fire: the first two bind a plan's controls and its critic, and `docs/testing.md` has no equivalent for someone just writing a test; `:71` is worded around guards, and this fix changed what a cast applies to; `SKILL.md:124` as later extended asks for a NULL row only, the one input this code gets right · correction: fix 2(c) · recurs: Round 1 MIN001; `fix-ydb-round-decimal-precision/gaps.md:189` (MIN017, `(int)F` tested on `F = 1` only)
- MIN004 · rule: `skills/work-plan/SKILL.md:124` first part; `docs/acting-on-findings.md:59` (probe sibling parameters) and `:65` (fix every site of a pattern); `docs/definition-of-done.md:34` (a plan-less branch probes each consumer of a shared builder, 6e109b5b, 2026-12-03) · why it did not fire: `SKILL.md:124` is a plan step and describes equality lookups, while `ParseSet` peels a node; `:59` speaks of parameters of one call; `:65` limits the search to the branch diff, which does not contain `UpdateBuilder.cs`; the DoD list names materialization, `Select` / `Where`, aggregates, eager load and set operations, not setters, and sits under the PR-body item; the `Sql.Alias` clause of `SKILL.md:124` landed in 679189e6, 1 h 43 min after da9c815cc8, and applies the wrapper to operators only · correction: fixes 1 and 2(a), 2(b) · recurs: Round 1 MAJ001; `issue-6303-fix-interceptor-cache-key/gaps.md:80` (SUG006, one site of a pattern fixed)
- MIN005 · rule: `agents/plan-critic.md:160` (list every shape the compiler can hand a tree reader, including a nested construction and a `Convert` for an `object`-typed member, 7c8336c9, 2026-10-11) · why it did not fire: it is a question for the plan critic only; the own-output rules at `docs/code-design.md:303` and `:322` cover rewrites that run in repeated passes, not one that visits its own nested call; no rule says a type-conversion test needs `T` different from the member · correction: fix 2(a) and 2(c) · recurs: Round 1 NIT001 (igor); `issue-6466-fix-recursive-cte-nullability-walk/gaps.md:22` (a mechanism applied to a nested instance of its own subject)
- SUG001 · rule: `agents/code-reviewer.md:199-202` (nested and dynamic columns, implementation and tests, since 2026-07-06); `docs/work-plan.md:196`; `docs/acting-on-findings.md:89` (red on master and green on the PR is a test the PR owes) · why it did not fire: the first is a reviewer rubric with no author-side twin; `work-plan.md:196` counts an entity-builder selector as one path kind; `SKILL.md:93` lists dynamic columns only for a new public API; igor's 2026-12-22 review had probed dynamic columns in entity-builder `.Set` / `.Ignore` as throwing on master and working on the head, but it stayed a review note · correction: fix 3 · recurs: Round 1 NIT001 (igor); `feature-5717-dml-output-as-source/gaps.md:7` (MIN005, no test read a dynamic column)
- All four · rule: `docs/definition-of-done.md:31` (adversarial read, binding on a plan-less branch that edits `Internal/Linq/Builder`) · why it did not fire: it is timed "before the PR opens", and its clause for pushes to an open PR is keyed to a plan's `A-n`, so by its text a plan-less fix commit on an open PR falls between the two · correction: covered in practice by fix 1; the DoD wording is a smaller follow-up · recurs: `feature-1553-fsharp-codegen/gaps.md:93` (a landed rule "never reached the planless round-1 fix commits")

### Not established

- Which corpus files the sessions behind 91ae5b50a5 and da9c815cc8 loaded. The "why it did not fire" entries come from each rule's text, location and date, not from a transcript.
- Whether a plan existed locally for either fix. `code-design.md:301` mentions a critic on #6268, so one ran on some design, but no plan for this key is in the corpus.
- Whether `SqlPropertyThroughBoxedStructMember` is red or green on master. Its inability to catch MIN005 is my reading of the code; I ran nothing.

## Round 3 — reviewed HEAD ba93ae97a6a586f78a6c9c0511c70be7afc19936 (split, local snapshot)

No plan exists on this branch, so each row names the absent block that would have carried the finding. No `P9` results exist. After a `rescope` verdict of the goal check, the conversion of boxed setter values was cut out by hand (now draft PR 6919). All three findings are leftovers of that cut, found before the push and fixed in 329270c9c.

- **MAJ001** (this review) — GAP-03 — needed a `P7` row for the removed conversion, listing every condition that sends values into it: the arm `fieldExpression.Type == typeof(object)` of `ParseSet` (`UpdateBuilder.cs:718` at ba93ae97a) feeds `ConvertSetterValue`, whose `object` branch (`:598`) was removed while the arm stayed, so a boxed `long` was cast straight to an `int` column and threw where master works; the arm (610fd7498, 2026-12-25) is older than the conversion it came to rely on (b43d87bde, 2026-12-27), so neither a symbol search nor a revert of b43d87bde points at it; second class GAP-05, ba93ae97a had a statement of the failing shape, `.Set(x => (object)(long)x.Rank!, rank)` with a boxed `long` (`DynamicColumnsTests.cs:1603`), and it was deleted together with the feature's test around it — — — preventable: yes (the sweep of the conditions finds the arm; keeping that one statement turns red without a sweep)
- **SUG001** (this review) — GAP-03 — needed the same `P7` row to list the tests that assert the removed behaviour: the other boxed-value tests left the file, `BoxedCurrentTimeInUpdateSetterIsBuiltLikeUnboxed` did not — — — preventable: yes
- **NIT001** (this review) — GAP-03 — needed the same `P7` row to list the comments that explain the edited condition (`UpdateBuilder.cs:714-724` at ba93ae97a) — — — preventable: partly (the sweep that reads the condition reads its comment, but the comment names no removed symbol, so a search does not find it)

### Aggregate

3 of 3 findings trace to one block a Tier M plan would have required: a `P7` impact map of the removal itself. The cut was treated as deleting code, not as a change with its own consumers. Nobody listed what fed the removed conversion, which of its tests also held shapes that work on master, or which comments described it. One written removal step would have covered all three.

### Recommended durable fixes

- GAP-03 × 3 → `skills/split-pr/SKILL.md`, a new section on taking a feature out of the originating PR, with an exception at `:199`, which forbids the removal outside stacked mode:
  - (a) For each removed method or branch, list the conditions that route values into it, whatever commit added them. Each one goes, or names the shape that still needs it, with a probe on master and on the reduced version.
  - (b) Before deleting a test with the feature, run its statements on master. Those that pass there stay, split out of a mixed test; the rest move to the new PR.
  - (c) Search the remaining tests, and the comments of every edited function, for the removed behaviour.
- Same three findings → one-line pointers to that section from `skills/goal-check/SKILL.md:81-89` (no disposition covers reducing the PR after a `rescope`) and `docs/acting-on-findings.md:120` (says to cut scope, not how to do it safely). A removal done by hand reaches those texts first.

### Continuity

- All three Round 2 recommendations landed in f653161 (2026-12-24), before the code of this round was written: `docs/acting-on-findings.md:73`, `skills/work-plan/SKILL.md:125`, `docs/work-plan.md:198`. None applies here: they cover a change to the node a rewrite emits, and this round removed the consumer of a value.
- GAP-03 recurs for the third round, each time from another side: readers of the emitted shape (Round 1 MAJ001), a reader outside `Canonicalise` (Round 2 MIN004), producers for a removed consumer (this round). `ParseSet` is the site in Rounds 2 and 3.
- GAP-05 recurs only as the second class of MAJ001, and in a new form: the discriminating input existed and was deleted.
- `docs/acting-on-findings.md:79` cites a "#6268 MAJ002" about the same `ParseSet` condition. It has no row in this ledger.

### Corpus trace

- MAJ001, sweep of conditions · rule: none for removing or splitting out a feature · nearest: `skills/split-pr/SKILL.md:69-71` asks for a re-check "for references to anything left behind", but in the new branch and by reference, and the arm references nothing removed; `:149-152` (stacked mode) restores whole source files, which does not fit a file where the PR keeps other changes; `docs/acting-on-findings.md:75` ("Declining is a removal") is worded for query builders and predicate probes; `:77` (deleting any one disjunct must turn a test red) would have exposed the arm, but binds the clause just written, and this one was kept · correction: fix (a)
- MAJ001, tests of inputs that work on master · rule: none · nearest: `skills/split-pr/SKILL.md:150` says to drop the removed fixes' tests, with no check for statements that pass on master · correction: fix (b)
- SUG001 · rule: `skills/split-pr/SKILL.md:150` · why it did not fire: stacked mode only, and it gives no way to find the tests · correction: fix (c)
- NIT001 · rule: `skills/split-pr/SKILL.md:87` (adapt the prose) · why it did not fire: it covers prose copied into the new PR · correction: fix (c)

### Not established

- Whether the deleted statement at `DynamicColumnsTests.cs:1603` passes on master by itself. It is inferred from the finding, which describes the same shape; it was not run alone.
- Whether `BoxedCurrentTimeInUpdateSetterIsBuiltLikeUnboxed` was red or green in the draft.
- The draft was never committed. The session that made the cut did not run `/split-pr`; which corpus files it had loaded was not checked.
- What the review between Round 2 and this one found (the "MAJ002" above). It is not attributed here.

## Round 4 — reviewed HEAD 329270c9c2894619e3afdd558562ed8fb0b4672e

No plan exists on this branch, so the row names the absent block that would have carried the finding. No `P9` results exist.

- **MAJ006** (igor, also the red `Lin u_YdbSybase` leg) — GAP-05 — needed a `P8` obligation to run a changed setter on a provider that rejects a parameter of another numeric type: 329270c9c added `BoxedValueOfSelectorTypeInUpdateSetter`, but the test did not run on YDB before the push, and the databases that passed convert `bigint` to `int` on assignment; second class GAP-03, no `P7` row for what types the parameter once `ParseSet` strips the cast that master moved onto the value — — — preventable: yes

### Aggregate

1 of 1 finding traces to blocks a Tier M plan would have required (`P8`, `P7`). `ParseSet` is the site for the third round in a row.

### Recommended durable fixes

- GAP-05 × 1 → `docs/testing.md`: a change to how a setter's value or parameter is typed runs on YDB before the push, because most databases convert the mismatch silently.

### Notes for the next change here

- Going back to master's form, with the cast left on the column, is not a fix: the column's value converter is skipped, and an insert on YDB crashes casting `SqlCastExpression` to `SqlField`. Both were run.
- Round 3 left open whether the boxed statement passes on master. It does, on YDB too.

## Round 5 — reviewed HEAD c4a89b7769768af399d5870f12ca0ebda50e4f28

No plan exists on this branch, so the row names the absent block that would have carried the finding. No `P9` results exist.

- **MAJ007** (igor) — GAP-03 — needed a `P7` row listing every caller of `ConvertSetterValue`: 196468d66 fixed the loop in `ParseSet` and left its first branch, and `EntitySetterBuilder.BuildBindings` (entity Insert, Update and Upsert) with the same unchecked conversion; second class GAP-05, the new tests covered only the boxed selector and no out-of-range value through a plain one — — — preventable: yes

### Aggregate

1 of 1 finding traces to blocks a Tier M plan would have required (`P7`, `P8`). The setter conversion is the site for the fourth round in a row; the check now lives in the shared helper instead of one caller.

### Recommended durable fixes

- GAP-03 × 1 → a fix to one caller of a shared conversion lists the other callers and says why each doesn't need it.

### Notes for the next change here

- A conversion with a method stays on the value until the entity builder binds its source item. `ResolveNumberConversions` runs after that, because before it a value over the source item doesn't look computable on the client.
- Still unchecked: enum to number, enum to enum and `char` columns, and `double` into `float`, which gives infinity.
