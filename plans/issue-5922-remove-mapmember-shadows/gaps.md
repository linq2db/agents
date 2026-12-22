# Gap ledger: issue-5922-remove-mapmember-shadows

## Round 1 — reviewed HEAD 99c200db6

### Attribution

- **MIN003** (TO-9 could not fail) — GAP-02 — D-5's rejected alternative ("1.15 @1 AwayFromZero: C# 1.1, decimal 1.2") and TO-9's `separates:` line rest on arithmetic nobody ran; critic round 1 objection 2 introduced it and the plan adopted it unprobed. One `dotnet fsi` line refutes it (.NET scales 1.15 to the exact tie 11.5 → 1.2), and a probe of the mutant SQL shows the second false premise (`POWER(10, int)` returns double, so the PostgreSQL away formula never sees the numeric cast). Second class GAP-08: G-01 recorded "TO-9: pass; the mutation run is not recorded in this plan", which `work-plan.md:200` treats as an unverified control. The #6263 DB2 to-even divergence is pre-existing engine behaviour the corrected test exposed. `-Validate` could not warn: `$mutationRx` (`work-plan.ps1:459`) matches only `` mutation "…" `` / `` mutation `…` ``, and TO-9 (also TO-13, TO-15) uses `proof: control (mutation: …)` — G-01 — preventable: yes
- **SUG001** (two analyzer branches with no fixture) — GAP-05 — TO-2 / TO-4 were written from P2's criteria, not from D-2 / D-3's clauses: D-3's "case-insensitive" has no separating case (TO-2's dotted case `SQLite.MS` → `SQLite` matches in case), and D-2's "any `M(...)` whose section cannot be resolved is 0009" never got a field table with no section key. `work-plan.md:196-198` (since `bb6931a`) requires a per-branch sweep with a denominator in G-01 for an analyzer `E-n`; the G-01 TO-1..TO-4 rows list fixture names only — G-01 — preventable: yes
- **NIT001** (misaligned parameter column in `MemberMapShadowAnalyzer.Report`) — GAP-10 — single-line layout is not something a plan block carries; the rule exists (`code-design.md:413`) and no gate checks alignment — — — preventable: no
- **NIT002** (one-line `.Where(...).ToArray()` in `RoundValuesFor`) — GAP-06 — `testing.md` → *Test layout* was embedded in every amendment, and `test-diff-sweep` flagged this site (A-5 conventions line, G-01 sweep row), but it was dispositioned "review item" instead of fixed. Second class GAP-08: `definition-of-done.md:11` makes a sweep hit on branch test code a branch finding — G-01 — preventable: yes
- **DROP-1** (Oracle `0.5D` BINARY_DOUBLE literal in the to-even midpoint arm) — not-a-gap: dropped-after-probe — A-6: `MathRoundDecimalHeadroom` and `Math.Round(d) / 3` stay exact on Oracle.23.Managed — — — preventable: n/a
- **DROP-2** (DB2 `v * 0.5` overflow near DECIMAL(31)) — not-a-gap: dropped-after-probe — A-6: master's `Int(FLOOR(v))` overflows earlier (from `3000000000.5`), so not a regression — — — preventable: n/a
- **DROP-3** (Access decimal scaled by a Double `10 ^ p`) — not-a-gap: dropped-after-probe — A-6: measured exact on ACE OLE DB and ODBC — — — preventable: n/a
- **DROP-4** (TO-15 WHERE-cell SQL assertion) — not-a-gap: dropped-after-probe — refuted, the constant comparison folds client-side (A-6, TO-15); the lead was invited by unprobed plan text (TO-15's "assert the SQL in both cells", P10's "the WHERE carries a parameter"), corrected in A-6 — — — preventable: n/a
- **CRIT4-L4** (YDB `Unicode::Substring` NULL count in untouched `Sql.Substring` / `Sql.Left` / `Sql.Stuff`, filed #6262) — not-a-gap: out-of-plan-scope — P3's anti-goal ("no conversion of other members' attributes") states its reason; the sibling sweep `plan-critic.md:34` asks for after a single-site fix was done by the critic, not the author — — — preventable: n/a

### Aggregate

Four real findings in four classes (GAP-02, GAP-05, GAP-06, GAP-10): the distribution is flat. The three preventable ones share a pattern: the corpus rule already existed (`work-plan.md:200` control mutations, `:196-198` analyzer branch denominator, `definition-of-done.md:11` sweep hits), and the plan's own G-01 wrote the shortfall down ("mutation run is not recorded", fixture lists with no denominator, "review item") while still reading `pass`. Enforcement, not prose, would have caught them: a `work-plan.ps1 -Validate -Done` that refuses a G-01 `pass` self-reporting an unrun control mutation or an open sweep hit would have surfaced MIN003 and NIT002 before review. Critic round 4 objections 1 and 3 have a separate root: A-5 adopted commits made without an amendment, so TO-16 / TO-12 / P10 lagged the code until the critic read it.

### Recommended durable fixes

- GAP-02 / GAP-08 (MIN003; latent in TO-13 / TO-15) → `work-plan.ps1 -Validate` (backs `work-plan.md` → *A control obligation records the mutation*, `:200`): widen `$mutationRx` (`work-plan.ps1:459`) to the `mutation: <prose>` form, and under `-Done` error on a `proof: control` TO-n whose G-01 row has no recorded red (or says "not recorded"). Also error under `-Done` on a G-01 sweep line that leaves a hit as "review item" (`definition-of-done.md:11`).
- GAP-05 (SUG001) → `work-plan.ps1 -Validate` (backs `work-plan.md:198`): when an `E-n` path is under `Source/CodeGenerators/`, require the G-01 row to carry an "N branches, M uncovered" line. #5814's ledger recommended the prose rule; this branch shows prose alone does not bind.
- GAP-02 (MIN003's seed) → `plan-critic.md:100` (shared-virtual-port vector): its worked example ("#5922 round 1: … `Math.Round(1.15, 1, AwayFromZero)` from C#'s 1.1 to 1.2", added in `604b17d`) is false by A-6's measurement. Replace it with a measured case (e.g. `1.005 @2`, where C# gives 1.00), and add to vector `:84`: a `separates:` row's expected values are computed (`dotnet fsi`, or a SQL probe of the mutant), never reasoned.

## Round 2 — reviewed HEAD 0203ba1c9

### Attribution

- **MIN004** (PR body's baseline list omits column-argument `Sql.Truncate` and SQLite `Sql.Right`) — GAP-02 — SC-13 ("`Sql.Truncate` on every provider"), TO-16's zero-diff list for `Truncate1` / `Truncate2` and D-6's "keeps column-argument SQL byte-identical" were never measured. U-7 was resolved by scout reading and covers only the node's type and flags, not alias, parentheses or derived-table wrapping. The critics reworked TO-16 twice by reading (round 2 objection 2, round 4 objection 1, and round 4 "could not run anything"), and the same unmeasured reading produced the false SQLite `Remove1` row in TO-16 (c). The PR body inherited the list. G-01's TO-14 row ran `Truncate1` / `Truncate2` on all 16 local providers, so the SQL was produced before the body was written and never diffed. Second class GAP-08: G-02 was still pending, with TO-16 "blocked on G-02 (CI … in flight)" — G-02 — preventable: yes
- **MIN005** (LINQ2DB0009 guards only the member-map side) — GAP-01 — SC-4 names two drift shapes, both on the map side ("no entries collected, or an entry whose section cannot be resolved"), and TO-4 mirrors it. D-1 resolves three anchors but specifies the bail-out for `Expressions` only. D-2 rejects name matching because "a rename silently retires the rule", and that reasoning was never applied to D-1's other two anchors or the `Register*` name list. `authoring-analyzers.md:271` and `plan-critic.md:148` now state this rule. The rule landed 2026-10-26 (`777b9ec`), after approval. Second classes: GAP-07, because A-5 and A-6 embedded only `testing.md` and the plan cites `authoring-analyzers.md` only at P3 for the no-code-fix rule; GAP-08, because the `work-plan.md:198` branch census was never recorded and the silent guards at `MemberMapShadowAnalyzer.cs:113,340` are branches it would list — G-01 — preventable: yes
- **SUG002** (no test separates PostgreSQL's numeric route) — GAP-05 — A-6 relabelled TO-9 `characterization` and wrote "The planned control cannot be built" after trying three rows {1.15 @1, 2.675 @2, 1.005 @2}. The separating row (`1.4999999999999998` at p=0) was outside that sample. `work-plan.md:160` (landed 2026-10-31) already says a mutant measured green inside the obligation's scope "is a seed change, never a relabel". TO-9 still carries its false `separates:` clause. A-6 had no P12 round to contest the negative. Second class GAP-06 — G-01 — preventable: yes
- **NIT003** (`SqlDecimalOnClient` / `SqlDoubleOnClient` name columns rendered to SQL) — GAP-10 — no plan block carries a test's column names. The name fits A-1's master-side description ("`SqlTruncateOverloads`' client cells are red→green"). It stopped fitting once D-6's translator existed and took column arguments to SQL — — — preventable: no
- **OBS-1** (PostgreSQL double `FLOOR(v + 0.5)`, filed #6266) — GAP-03 — A-4 named the defective form ("In double the addition itself rounds") and fixed `RoundAwayFromZeroByMagnitude`, but its `re-derives:` omits P7 and no search for the form was recorded. P7's override row lists PostgreSQL `:273,297` as covered, and the form sits at `PostgreSQLMemberTranslator.cs:308,313,321,332`. This is not `out-of-plan-scope`: P3's PostgreSQL anti-goal covers the ToEven `decimal` cast only, and SC-15's provider list states no deferral or reason. Access was the same miss, caught by the external reviewer in A-5 (`bdc4a2ff7`). The rule exists at `plan-critic.md:34`, but no critic round covered A-4 — — — preventable: yes
- **DROP-5** (Oracle `0.5D` CASE promotion, re-raise of Round 1 DROP-1) — not-a-gap: dropped-after-probe — A-6 had probed Oracle.23.Managed only and noted "other Oracle versions were not probed"; this round is green on all Oracle legs with values above 2^53 — — — preventable: n/a
- **DROP-6** (stale DB2 residue baseline) — not-a-gap: dropped-after-probe — gated on #6263; P10: "`MathRoundResidueDoubleKeepsDoubleRoute`'s to-even column is gated `[ActiveIssue(6263)]` on AllDB2 (A-6)" — — — preventable: n/a
- **DROP-7** (`Sql.Right` out of range on other providers) — not-a-gap: reviewer-disagrees-with-P10 — finding: out-of-range `Sql.Right` on providers other than Oracle / SQLite; P10: "`Sql.Right` with n < 0 or n > len keeps each engine's own answer on providers whose emulation is not rewritten … — pre-existing"; the user kept P10 — — — preventable: n/a
- **DROP-8** (DuckDB `SqlRoundDecimalOverloads` absence) — not-a-gap: reviewer-disagrees-with-P10 — finding: DuckDB absent from the test's results; P10: "DuckDB rejects `ROUND(DECIMAL, <column>)` … `SqlRoundDecimalOverloads` carries a `ThrowsForProvider` gate for DuckDB"; the user kept P10 — — — preventable: n/a

### Aggregate

The five attributed findings fall in five classes (GAP-01, 02, 03, 05, 10), so the distribution is flat and no single block is at fault. The shared cause is that amendments do not get the scrutiny the original plan got. For three findings (MIN005, SUG002, OBS-1) the corpus already held the rule, and it never reached the amendment that needed it: A-4 and A-6 had no P12 round, and A-5 and A-6 embedded only `testing.md`. Running a P12 delta on A-6 and completing the G-01 analyzer census before the push is the single change most likely to have caught both MIN005 and SUG002. MIN004 is separate: it is an unmeasured zero-diff prediction that a PR body repeated as fact.

### Recommended durable fixes

- GAP-07 under GAP-01 × 1 (MIN005) → `work-plan/SKILL.md` step 4 embed, and the amendment `conventions:` line — when an `E-n` is under `Source/CodeGenerators/`, embed `authoring-analyzers.md` → *Designing a "read X, not Y" rule*. The skill has no reference to that doc (grepped). Do not add a new anchor rule: `authoring-analyzers.md:271` and `plan-critic.md:148` already state it.
- GAP-02 × 1 (MIN004) → `plan-critic.md:132` — add that a zero-diff list is a prediction too: when a member moves mechanism (attribute or map to translator), it needs a measured local SQL diff for one provider per emulation route before the plan or PR body states it.
- GAP-05 × 1 (SUG002) → `work-plan.ps1:486` — remove "or relabel the proof", which contradicts `work-plan.md:160`, and warn on a `characterization` row that keeps a `separates:` clause. TO-9 is the live example.

### Continuity

- **MIN003 recurs as SUG002:** same test, same missing separation. A-6 fixed the false premise, then relabelled the obligation instead of finding a separating input.
- **SUG001 recurs as MIN005:** same analyzer and same 0009 surface. A-6 added fixtures for the two branches the reviewer named and no census, which is the failure `work-plan.md:198` describes.
- **DROP-1 recurs as DROP-5,** now closed by the Oracle CI legs.
- **NIT002 stale record:** A-6 fixed `RoundValuesFor`, but G-01's sweep line still says "review item", so `-Done` still fails.
- **Round 1 recommendation 1 (control mutations and sweep hits) landed in a different form:** `$mutationRx` (`work-plan.ps1:459`) was not widened. A parallel prose-mutation check (`:475-489`) and the sweep check (`:493`) were added instead. This plan is unapplied: TO-13 and TO-15 still have no recorded red.
- **Round 1 recommendation 2 (analyzer census) landed** at `work-plan.ps1:501` and `work-plan.md:198`. This plan is unapplied: G-01 has no "N branches, M uncovered" line.
- **Round 1 recommendation 3 (critic example and computed `separates:` rows) landed** at `plan-critic.md:84,100`. It never ran on this plan's latest amendment, because A-6 has no P12 round.
- **Round 1's aggregate point about amendments lagging the code is open again:** P11 ends at A-6, while SC-4, SC-13 and TO-16 still carry the statements this round disproved.

## Round 3 — reviewed HEAD `2f6fe9c63`

### Attribution

- **MIN003** (registrations recognised by 8 literal method names, guarded only by a whole-set `registrations.IsEmpty`) — GAP-06 — A-7's E-1 line claims a renamed `Register*` method no longer leaves a clean build, but `MemberMapShadowAnalyzer.cs:374` fires only when every name is gone; no TO-4 fixture renames one name while the others collect, and no P10 line states the limit. A-7's `conventions:` line records `authoring-analyzers.md` → *Designing a "read X, not Y" rule* as read; its anchor clause (`:294`) asks for a fixture or a stated limit per string-matched name, and was applied to the type anchor and the whole set only. Second class GAP-07: A-10 (`f554f1855`) added four more names under a `conventions:` line embedding only `testing.md`, though `work-plan/SKILL.md:72` requires the analyzer embed; critic round 9 accepted recognition fixtures, not rename fixtures. igor-tkachev's 2026-11-09 review at `685bef665` raised it and appears nowhere in P11 — — — preventable: yes
- **NIT001** (the `AssertQueryWithinDelta` comment names PostgreSQL and SQLite only) — GAP-10 — the plan's A-10 P10 line names Jet and ACE (measured), but was widened answering critic round 9, 35 s after the code commit, and no round read the comment and the P10 line together; prose floor — — — preventable: no
- **NIT002** (`#region` blocks around the analyzer tests) — GAP-07 — the regions date from `724178d0a` (2026-10-25), when `testing.md:651` (*Test Patterns*) already banned them, but every plan embed was *Test layout* plus *A narrowed provider set is a claim*; step 4 names the region rule only since `0ed32d2` (2026-11-27), and A-10's `conventions:` line kept the old list. Second class GAP-08: `test-diff-sweep.ps1 -Ref 075f7a5c2` reproduces A-10's recorded counts and also reports `regionBlocks: 8`, which the record dropped; `work-plan.ps1:663-692`'s category-completeness check reads only G-01, and its date gate misses `- (A-n)` labels — G-01 — preventable: yes

### Aggregate

Three findings, three classes (GAP-06, GAP-07, GAP-10): flat for the third round running. Every rule needed existed before the code: `authoring-analyzers.md:294`, `testing.md:651`, `plan-critic.md:174`. The recurring shape is a fix or record coarser than the rule: a whole-set check for a per-name anchor (MIN003), a sweep record listing remembered categories rather than emitted ones (NIT002), a widened P10 line without the comment that restates it (NIT001).

### Recommended durable fixes

1. GAP-07 / GAP-08 (NIT002) → `work-plan.ps1:663-692`: take the latest sweep record from G-01 or a P11 `conventions:` line, accept `- (A-n)` labels at `:683`, and add the category-completeness check to amend mode (`:879-899`).
2. GAP-06 (MIN003) → `authoring-analyzers.md:294` and `plan-critic.md:178`: a do/don't for name anchors — do: per string-matched name, a drift fixture renaming that one name and expecting 0009 while the others collect; don't: a whole-set `IsEmpty` check, or a fixture that removes the name from the analyzer's list (proves recognition, not drift). Cite #5922 round 3. Also enforce in `work-plan.ps1` that an amendment touching a `Source/CodeGenerators/` edit-point cites `authoring-analyzers.md` on its `conventions:` line.
3. MIN003's unrecorded external review → `work-plan/SKILL.md` amend mode / *After merging master*: list PR reviews and comments newer than the last amendment and record a disposition for each in P11.

### Continuity

- Round 2 MIN005 recurs as MIN003: same 0009 registration side; round 2 named the `Register*` name list as an anchor, A-7 answered with a whole-set check, A-10 widened the list under it.
- Round 2 recommendation 1 (analyzer embed, `work-plan/SKILL.md:72`) landed and was not applied by A-10; no validator checks it.
- Round 2 recommendations 2 and 3 landed and held.
- Round 1 NIT002 (sweep hit deferred as a "review item") recurs one step further: this hit was not recorded at all.
- Round 1's analyzer-census recommendation is unapplied after A-10: G-01's census is A-7's.
- Edits written in answer to a critic round get no further scrutiny (NIT001's P10 line, A-10's half of MIN003).

### Corpus trace

- MIN003 · rule: `authoring-analyzers.md:294`, `plan-critic.md:178` · why it did not fire: read and applied to the whole set; the clause has no name-anchor example · correction: fix 2 · recurs: round 2 MIN005
- NIT001 · rule: `plan-critic.md:174` · why it did not fire: P10 widened after the last critic round · correction: none durable (prose floor) · recurs: round 2 NIT003
- NIT002 · rule: `testing.md:651`, `work-plan/SKILL.md:73`, `test-diff-sweep.ps1:75` · why it did not fire: outside the embedded section until `0ed32d2`; A-10 kept the old list and recorded categories from memory; the validator does not read P11 sweep records · correction: fix 1 · recurs: #5969 round 3, #5708 round 4

## Round 4 — reviewed HEAD `ae38447ec` (fixes in `a85e4871c`)

### Attribution

- **SUG003** (TO-7's DuckDB and YDB.LinqService gates covered the precision-less cells too) — GAP-06 — the plan scoped the gate to the cell (A-1 `plan.md:360`, TO-7 `:249`); `[ThrowsForProvider]` cannot target one projection column, so the code gated the whole method and P10 (`:336`) followed the code; A-5 put the YDB gate on the same method, and its P10 line (`:330`) names a failure only the `r.P` cells produce; second class GAP-02 (A-5 never measured which cells failed, DuckDB is local) — G-01 — preventable: yes
- **NIT004** (the `AreEqualToRows` comment does not cite #6593) — GAP-10 — #6593 was filed ~17 h after `0e7148e89` wrote the comment; the number reached the plan (P9, P12) before the `ae38447ec` push but not the code — — — preventable: partly
- **BLK-1** (main agent: `[ActiveIssue(6055)]` on a closed issue; the defect is #6056) — GAP-08 — merge `c9f03b984` brought #6057 (`bd7625fbf`), which closed #6055 and moved `Round29`/`31`/`34` to #6056 in `MathFunctionTests.cs` (E-24, P7 `:231-232`); the merge got no `A-n`, so `work-plan/SKILL.md:374`'s read of master's change to a P7 file never ran, and P10 `:330` still read "#6055 (open)"; the pinned `ErrorMessage` kept the gate Inconclusive; second class GAP-03 (A-10 recorded the dependency as P11 prose, not a P7 row re-run at each merge) — — — preventable: yes
- **CI-1** (`0e7148e89`: TO-7/11/18/22 red on Sybase.Managed net11.0) — GAP-03 — A-10's .NET 11 P7 row (`:235`) looked for exact double→decimal only where the SQL routes through a double, never in a driver's decode of values read back, which `AssertQuery`'s expected side uses; the net11 runs skipped Sybase.Managed, one of G-01's 16 local providers; second class GAP-07 (`testing.md:946`, landed 2026-11-28, is not in the step-4 embed list) — G-01 — preventable: partly
- **CI-2** (`799024814`: #6588's `Layout sweep` fails on the analyzer fixture-source chain) — GAP-10 — the hit was accepted by `file:line` four times (A-5, A-7, A-10, A-11) as `definition-of-done.md:11` allows; #6588 then made `chains` fail CI — — — preventable: no

### Aggregate

Flat for the fourth round: GAP-06, GAP-08, GAP-03, two GAP-10. SUG003 and BLK-1 share a theme: a test gate added once (A-1, A-5) whose P10 description drifted from the truth (method scope vs the cell TO-7 named; "#6055 (open)" after a merge closed it) and was never re-checked. One P7 row per added gate, naming its unit and its issue's state and re-run at every master merge, would have contradicted both P10 lines.

### Recommended durable fixes

1. GAP-06 (SUG003; also round 2 DROP-8) → `testing.md:134` *Gate per engine and per case*: a do/don't for projection cells — don't gate a method because one column of a multi-column projection fails (the healthy columns fail with it and never report "passed but marked"); move the failing columns into their own gated method. Mirror it in `plan-critic.md`: a P10 line describing a gate names its unit, and the unit matches the cited `TO-n`.
2. GAP-08 (BLK-1) → `work-plan.ps1 -Validate`: error when the branch has a merge from `origin/master` newer than its latest `A-n`; extend `work-plan/SKILL.md:180` from gates on the issue being fixed to every `[ActiveIssue(N)]` the branch adds — each gets a P7 row whose merge-time re-run checks `gh issue view N --json state`, and on a closed issue runs the gated test on the merged tree, then re-points or removes the gate.
3. GAP-03 (CI-1) → `work-plan/SKILL.md:73` embed list: add `testing.md` → *Cross-provider gotchas for new tests* when a `TO-n` asserts values read back from a `[DataSources]` table; when a P7 row names a TFM behaviour change, the affected `TO-n` run on that TFM on every local provider, not a sample.

### Continuity

- Round 2 DROP-8 returns as SUG003: round 2 dropped "DuckDB absent from `SqlRoundDecimalOverloads`" as `not-a-gap: reviewer-disagrees-with-P10`, but P10 `:336` was coarser than the TO-7 row it rests on. A `reviewer-disagrees-with-P10` drop should check the P10 line's scope against the finding's.
- #6057's ledger BLK001 (`plans/issue-6055-remote-binary-dbdatatype/gaps.md:5`) returns mirrored as BLK-1: the same `Round29`–`35` gates and 6055/6056 split; its fix (`work-plan/SKILL.md:180`) covers only gates on the issue a branch fixes.
- Round 1's amendments-lag-the-code point is back: `c9f03b984`, `0e7148e89`, `799024814`, `a85e4871c` got P9 rows and P12 "not re-attacked" notes but no `A-n`, though `definition-of-done.md:14` asks for one on CI-triage commits; the missing merge `A-n` is how BLK-1's re-walk was skipped.
- Round 3's three recommendations landed and held (no round-4 finding touches the analyzer).
- The "fixture source text" exemption, recorded four times and never backed by a rule, broke on #6588 (CI-2).

## Corpus trace

- SUG003 · rule: `testing.md:134`, `:1150-1152`, plan `:249` / `:360` · why it did not fire: both `testing.md` rules name `[Values]` / `[ValueSource]` arms only; cells of one query fail together and stay hidden; `test-diff-sweep.ps1:108` (`throwsGates`) checks only that G-01 ran each gated provider · correction: fix 1 · recurs: round 2 DROP-8
- NIT004 · rule: none for carrying a later-filed issue number back to code · correction: none durable · recurs: —
- BLK-1 · rule: `work-plan/SKILL.md:180`, `:374`, `definition-of-done.md:32`, `review-pr/SKILL.md:160` · why it did not fire: `:180` covers only the fixed issue; `c9f03b984` got no `A-n`, so `:374` never ran; the pinned message kept the gate Inconclusive · correction: fix 2 · recurs: `plans/issue-6055-remote-binary-dbdatatype/gaps.md:5`, `plans/issue-5955-clickhouse-datetime64-coercion/gaps.md` BLK001
- CI-1 · rule: `testing.md:946` (2026-11-28) · why it did not fire: landed after A-10's net11 row and is not in `work-plan/SKILL.md:73`'s embed list · correction: fix 3 · recurs: #6057 (`RemoteExpressionTypeTests`, `testing.md:948`)
- CI-2 · rule: `definition-of-done.md:11`, `:28` · why it did not fire: no rule exempted fixture source text; the exemption was the author's own · correction: none needed (CI now enforces) · recurs: —

## Round 5 — reviewed HEAD `e1467787f` (plus the pending merge of master 2b8fa60ae)

### Attribution

- **BLK-1** (the merge brought `[ActiveIssue]` gates on #6398, #6361, #6362, #6373 that this PR's code fixes) — GAP-03 — no P7 row lists the open issues whose defects the branch fixes; P7 `:231` names only `[DataSources]` exclusions, and the gate searches in A-10 (`plan.md:447`) and A-12 (`:464`, `:466`) cover 5922 / 6055 / 6056 and gates the branch adds or already held; all four issues date from 2026-11-19, before A-10 (2026-11-27), and #6398, linked in the PR body that day, appears nowhere in the plan while its own body names #6361 and #6373 as related; second class GAP-10: the gates reached master only on 2026-12-17 (`b869aa5ff`), so a P7 row would have made their removal a listed merge step, not avoided it — G-01 — preventable: partly
- **MIN006** (`RoundAwayFromZeroNegativeValues` compares `Digits` exactly; Jet/ACE returns it through a Double on .NET 11) — GAP-10 — the test did not exist for this plan until `b869aa5ff` merged on 2026-12-17, 12 days after A-12; the fact it trips on was already in P10 `:342` ("Jet and ACE behave the same through their Double `Round` / `Int`"), which makes it findable at the post-merge re-walk but not before; upstream, #6587's gate pinned the `Whole` assertion, which throws before `Digits` is compared — — — preventable: partly
- **SUG004** (PR body closes #5922 and #6398 only, though the code also fixes #6361, #6362, #6373) — GAP-03 — the same missing P7 row as BLK-1: D-5 records each defect (Access sign `plan.md:153`, the map form "wrong … for any p outside 1..6" `:151`, ClickHouse doubles `:156`) but none is matched to an open issue; the body's defect list was written 2026-10-26, before the issues existed, and no amendment after 2026-11-19 re-matched it — — — preventable: yes
- **NIT005** (`TranslateRoundToEven` comment justifies `value * 0.5` with DuckDB's DECIMAL division) — GAP-03 — A-9's `re-derives:` (`plan.md:441`) says D-5's "multiplies" rationale "no longer holds on DuckDB's decimal route", but no P7 row or E-6 edit names the code comment that restates it, and D-5 itself (`:155`) still carries the old sentence; critic round 7 found that `re-derives:` line incomplete and did not raise the comment — — — preventable: yes
- **NIT006** (duplicate comment blocks, one narrating history, on two un-gated Access tests) — GAP-10 — prose written while resolving the merge; #6587 put one comment above the gate and a reason line below `[Test]`, and dropping the gate left the two together; no plan block carries test comment wording — — — preventable: no

### Aggregate

GAP-03 dominates for the first time (3 of 5); the other two are GAP-10. The plan recorded what the branch changes but not who else depends on it: which open issues the fixes resolve (BLK-1, SUG004), and which comment restates a rationale an amendment withdrew (NIT005). The single most useful change is one P7 row per open issue the branch fixes, refreshed at each master merge. It would have prevented SUG004 and turned BLK-1 into a listed merge step. BLK-1 was still caught before the push, during the sync.

### Recommended durable fixes

1. GAP-03 × 2 (BLK-1, SUG004) → `work-plan/SKILL.md:379` *After merging master*, with the same request in the message at `work-plan.ps1:1237` — the sibling-issue search at `SKILL.md:187` is a plan-time step, so it needs a merge-time repeat: search issues opened since the last `A-n` for the edited methods, and grep the `[ActiveIssue(` lines the merge added to test files that P6 / P7 name. Each issue the branch fixes gets a P7 row and a `Fixes #<n>` in the PR body. Add this direction to `pr-and-push.md:28`, which covers only gates the PR itself adds.
2. GAP-03 × 1 (NIT005) → `work-plan.md:373` — add code comments to what a `re-derives:` line must name. When an `A-n` withdraws a `D-n` rationale, grep the `E-n` files for comments restating it, list each as `file:line`, and rewrite the comment and the `D-n` text in the same amendment.
3. GAP-10 × 1 (MIN006) → `testing.md` → *Gating an assertion failure* — in a gated test, assertions after the pinned one are never evaluated, so they stay unmeasured until the gate drops. Measure each one when writing the gate, on the newest TFM too. Add Jet / ACE beside Sybase.Managed at `testing.md:1019`, because a rounded decimal comes back through a Double there.

### Continuity

- Round 4 BLK-1 returns from the other side: then the branch's own gate named an issue master had closed, now master's gates name issues the branch fixes.
- Round 4 recommendation 2 landed (`SKILL.md:185`, `work-plan.ps1:1209-1240`), but both texts cover only the issue being fixed and gates the branch adds.
- Round 4 recommendation 3 landed (`SKILL.md:73`). Its "run on that TFM on every local provider" is scoped to the plan's own `TO-n`, so a test arriving from master (MIN006) is outside it.
- The sibling-issue rule (`SKILL.md:187`, `review-pr/SKILL.md:158`) landed 2026-11-29 (`db1b082`), after A-10 and A-11. A-12 (2026-12-05) and review round 4 both came later and neither records applying it.
- Rounds 1 and 2's point about amendments lagging the code recurs in NIT005: A-9 recorded that the rationale had changed and left both places that state it.
- The sweep that added the gates (`plans/feature-regression-tests-sweep/plan.md:101`) matched fix PRs by `closingIssuesReferences`, so it could tie #6151 only to #6398. Its P10 (`:144`) leaves gate removal to the fix PR's author, and #6151's timeline shows no reference from #6587.

### Corpus trace

- BLK-1 · rule: `work-plan/SKILL.md:187`, `review-pr/SKILL.md:158`, `:160`, `pr-and-push.md:28` · why it did not fire: `:187` is a plan-time step that landed after approval, and *After merging master* re-runs only searches P7 already records; `gates-fixed-on-base.ps1` reads only `[ActiveIssue]` lines the PR adds and reports only closed issues, while these four are master's and open · correction: fix 1 · recurs: round 4 BLK-1, `plans/issue-6459-fix-nested-condition/gaps.md:7`, `plans/issue-5955-clickhouse-datetime64-coercion/gaps.md:9`, `plans/issue-6055-remote-binary-dbdatatype/gaps.md:5`
- MIN006 · rule: `testing.md:945` (exact double→decimal on .NET 11), `:1019` (Sybase.Managed only) · why it did not fire: `:945` covers a test edited to absorb a runtime change, `:1019` does not name Jet / ACE, and no rule says that assertions behind a gated one are unmeasured · correction: fix 3 · recurs: round 4 CI-1 (same runtime change, another provider)
- SUG004 · rule: `review-pr/SKILL.md:158` ("`Fixes #<sibling>` added to the ask") · why it did not fire: it is tied to finding a gate, and no gate existed before 2026-12-17; nothing asks the author to match the body's defect list against issues filed after the PR opened · correction: fix 1 · recurs: —
- NIT005 · rule: `plan-critic.md:178` (2026-10-27), `:146` (2026-10-20) · why it did not fire: both predate A-9 but live only in the critic's file; the author-side rule, `work-plan.md:373`, lists `SC-n` / `U-n` / `TO-n` / `D-n` and no code comments, and critic round 7 did not apply `:178` to the base form it read · correction: fix 2 · recurs: round 3 NIT001 (a comment and its plan line out of step)
- NIT006 · rule: `code-design.md:533-535` · why it did not fire: the text was written during merge resolution; `regression-sweep/SKILL.md:343` ("An ungated regression test's line says the defect is fixed there") also invites a history note, and the first resolution read "took a negative value one unit low; fixed" · correction: `regression-sweep/SKILL.md:343` — state the current behaviour the test guards, in one block, and merge the gate's comment into it when the gate goes · recurs: `plans/feature-regression-tests-sweep/gaps.md` R2-STALE (its correction is the source of the "fixed" wording)
