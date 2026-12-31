# Gap ledger: issue-5865-validate-limited-derived-join (PR #5900)

## Round of 2026-12-30 — reviewed HEAD 15bd95d2f (author commit 2593cb879)

The plan has no entry for the keyed-strategy change: its last commit is `943caa0` (2026-12-24), and `98dc2947c` and `2593cb879` came later. `work-plan.ps1 -Action reconcile` reports 8 unplanned files and 4 unamended commits.

## Attribution

- **igor-MAJ005** (null-safe join over a nullable foreign key) — GAP-09 — `98dc2947c` changed `ExpressionBuilder.EagerLoadKeyedQuery.cs`, which has no `E-n` and no `P11` entry; an amendment would have had to re-derive `P3` item 2 and `SC-4` (no SQL or behaviour change where the flag is `false`), which this commit makes untrue on every provider, and compare the new join SQL with master's; second class GAP-08: `G-02` stayed "blocked", while the extra `IS NULL` arm was visible in the baselines PR — G-02 — preventable: yes
- **MAJ006** (row rebuild reads the key of an absent parent) — GAP-02 — `P4` `U-5` settled "does `KeyedQuery` work on Sybase?" with one probe over an existing parent, and `D-1` made it the default for `First()` on that basis; no `P4` or `P7` row asked which queries already fail under that strategy (an absent optional parent threw on master when it was opted into); second class GAP-09: `98dc2947c` fixed the sibling MAJ002 with no amendment, so no `class:` line listed both readers of `keyExpression` (`MainKeyExpression` and the `GetList` call) — — — preventable: partly
- **MIN006** (short and enum keys not covered) — GAP-05 — `P8` ends at `TO-9`, so there is no `TO-n` for the key types that `98dc2947c` admits by unwrapping the conversion (`int`, `long`, `short`, enum); `2593cb879` added the enum test, `short` is still missing; second class GAP-09, as the obligation would have come with the missing amendment — G-01 — preventable: yes
- **SUG001** (#6767 also fixed, no test and no `Fixes` line) — GAP-09 — the fix is in the unplanned file, so the `P7` search for open issues about the edited code never ran; #6767 was filed on 2026-12-24, three days before `98dc2947c`, and names `SetKeysFromBuffer` and `SetKeyExtractorFromBuffer`, so it is not GAP-10 — G-10 — preventable: yes
- **SUG002** (plain-equality test also passes under Default) — GAP-07 — the rule is in `testing.md` (a keyed eager-load test needs a key the keyed strategy accepts), but with no amendment there was no `conventions:` line, and `work-plan/SKILL.md` does not name that section among those to embed; the test asserts two or more statements, no `IS NULL` and the rows, and Default meets all three; second class GAP-05 — G-01 — preventable: yes
- **SUG003** (Sybase `First()` with `d.MasterId!.Value` is refused) — GAP-09 — `2593cb879` added `IsKeyColumn` in the unplanned file with no `D-n`, no census of what it declines and no line for the user-visible change; `D-1`'s failure mode already says that a declined keyed query on Sybase is refused, but the commit message says only "keep falling back to Default, as on master"; `ListQuery_NullableForeignKey_ValueOfNullableKey` runs `ToList()`, never `First()` — G-10 — preventable: yes

## Aggregate

GAP-09 dominates: 3 of 6, and the second class of two more. The plan covered a Sybase-only remap and a validator rule. The review answers then widened the keyed strategy for every provider, and the plan stayed frozen. An amendment for `98dc2947c` before its push would have prevented the most findings: the key types it newly admits, every reader of the parent key, and the SQL compared with master. MAJ006 is the exception: its Sybase half was already in the approved design, because `D-1` made an opt-in strategy the default after one probe.

## Recommended durable fixes

- GAP-09 × 3 → run `work-plan.ps1 -Action reconcile` at push time on a branch that has a plan (a hook, plus a step in `docs/pr-and-push.md`). The prose rule in `definition-of-done.md` exists since 2026-11-03 and did not fire.
- GAP-02 × 1 → `skills/work-plan/SKILL.md` step 5 and `agents/plan-critic.md` vector 1: when a decision makes an opt-in path the default, list what already fails on that path and probe each on master.
- GAP-07 × 1, GAP-05 × 1 → `skills/work-plan/SKILL.md`: embed the keyed eager-load section of `testing.md` when a `TO-n` concerns a loading strategy; each newly accepted key type gets its own `TO-n`.

## Round of 2026-12-30, second — reviewed HEAD f6ff7e417 (author commits 595a85a88, f6ff7e417)

The plan is still frozen at `943caa0`; both commits are unplanned. Attributed by the reviewing session, without the `review-gap-attributor` agent.

## Attribution

- **MAJ007** (`!=` over a widened key) — GAP-05 — no `TO-n` crosses the comparison operators with the converted keys that `98dc2947c` admitted; the new tests use `!=` only with an `int` key and an `int` column; second class GAP-09 — G-01 — preventable: yes
- **MAJ008** (NULL key left out although the correlated join is used) — GAP-02 — the statement "an absent key has no children" was settled for the `IN` form only; `canUseContains` stays true after `BuildKeyColumnDetailSequence` refuses it; second class GAP-05 (no test of the key below a negation) — — — preventable: partly
- **MIN007** (NULL stored in a nullable key column) — GAP-09 — no amendment lists the two sources of a NULL key, an absent row and a stored NULL; the code comment describes only the first — — — preventable: yes
- **MIN008** (enum and `decimal?` casts still read 0) — GAP-05 — the cast forms were not listed; #6769 names the general case — G-01 — preventable: yes
- **MAJ009** (a strongly typed id as key throws on Sybase) — GAP-02 — `U-5` settled "does `KeyedQuery` work on Sybase?" without asking which key types that strategy refuses; same cause as MAJ006 of the previous round — — — preventable: yes
- **SUG004** (description) — GAP-09 — follows from the missing amendment — G-10 — preventable: yes

## Aggregate

GAP-05, GAP-02 and GAP-09 with two findings each. The fix of MAJ006 was tested with the queries of the finding, not with the grid that the mechanism spans: operator × key type × source of the NULL × form of the child query.

## Recommended durable fixes

- GAP-02 × 2 → the fix recommended in the previous round (probe what already fails on an opt-in path before making it the default) would also have found MAJ009. Not applied yet.
- GAP-05 × 2 → `docs/testing.md`, keyed eager-load section: a change to key handling is tested with `==` and `!=`, a widened key, an absent parent and a stored NULL.

## Round of 2026-12-30, third — reviewed HEAD 1b831a10e (author commits d1feb485a, 1b831a10e)

Attributed by the reviewing session, without the `review-gap-attributor` agent.

## Attribution

- **MAJ010** (a strongly typed id converted on the mapping schema throws on Sybase) — GAP-05 — the obligation from MAJ009 was tested with one mapping, a converter on the column; no `TO-n` lists the other ways to map such an id (`SetConverter<T, DataParameter>`, `AddScalarType`); second class GAP-02, the same open question of `U-5` as MAJ006 and MAJ009 — G-01 — preventable: yes
- **MIN009** (a converter that handles nulls turns the key of an absent parent into a value) — GAP-05 — the two sources of a NULL key, an absent row and a stored NULL, were not crossed with the converter's `HandlesNulls` — G-01 — preventable: yes

## Aggregate

GAP-05 for both. Both findings are untested cells of one grid: how the key is converted × source of the NULL.

## Continuity

- MAJ010 is the third round in a row in which a key that `KeyedQuery` can't load turned into an error on Sybase (MAJ006, MAJ009, MAJ010). The fix recommended in the first round, listing what already fails on an opt-in path before making it the default, is applied since `93b2185` (2026-12-30), after this design was made.
- The grid recommended in the second round is in `docs/testing.md` since `1d41cb7`. It lacked one axis, added with this correction: where the converter is (column, schema, both) and whether it handles nulls.

## Round of 2026-12-31 — reviewed HEAD 5d7b83a54 (one author commit)

The plan is still frozen at `943caa0`. Attributed by the reviewing session, without the `review-gap-attributor` agent.

## Attribution

- **MAJ011** (a decimal or money key with a fraction finds no children on Sybase with .NET 11) — GAP-02 — `U-5` settled "does `KeyedQuery` work on Sybase?" without asking whether a key survives being read and sent back; the driver's misread `numeric` was already public as #6593 — — — preventable: yes
- **MAJ012** (a class id throws for an absent parent) — GAP-05 — the test of MAJ010 uses a struct id only, and no `TO-n` crosses struct and class ids with an absent parent — G-01 — preventable: yes
- **MIN010** (a null that the schema converter stores as a value loses the children) — GAP-05 — the fix of MIN009 was tested with a column converter only; `docs/testing.md` has the axis "converter on the column, the schema, both" since the previous round — G-01 — preventable: yes
- **MIN011** (an enum stored as the second of two `MapValue`s) — GAP-02 — the design never states that the stored value and the value sent back have to be the same — — — preventable: yes
- **SUG005** (the null check calls the converter with null) — GAP-10 — no contract said that a converter with `handlesNulls` may still fail on null; found only by running such a converter — — — preventable: no

## Aggregate

GAP-02 and GAP-05 with two findings each. All five have one cause: the key makes a round trip through the client value. The tests cover it one mapping at a time, and each round finds the next mapping that doesn't survive it.

## Continuity

- Fourth round in a row with a key that `KeyedQuery` can't load on Sybase (MAJ006, MAJ009, MAJ010, now MAJ011, MAJ012, MIN010, MIN011). This round's review proposes a different approach for the first time: read the stored value and send it back unchanged.

## Recommended durable fixes

- GAP-02 × 2, GAP-05 × 2 → `docs/testing.md`, keyed eager-load section: add the axes "class or struct id" and "a value that changes when it is read and written back" (decimal with a fraction, an enum with two `MapValue`s).
