# Gap ledger: issue-6398-fix-sql-rounding

Basis:
- Round 1 is attributed against the plan at `0b70280`, round 2 against `c87d2ce`.
- IDs come from the inputs. `MIN001-MIN002-MIN101` is one row because the findings file merges those three under one root and does not say which id is which provider.
- `DB2-MAXPREC` is the attributor's label. The findings file lists that defect without an id, first as an open limit candidate and then as "PROVEN REGRESSION". A-4 fixed it.
- The text behind SUG201 to SUG204 and NIT201 is one line each. Where more was needed, the fix was read (`b0ee260a4..425493e5d`).

## Round 1 — reviewed HEAD b0ee260a4

### Attribution

- **MAJ** (Firebird 2.5 / 3: `v * 0.5` overflows the default decimal) — GAP-02 — D-2's failure mode says the multiplication "could overflow a decimal near its type's maximum on a provider that has no override" and closes it with a DB2 probe alone. No `U-n` asks about Firebird, although U-5 and `P10 L-1` record its default as `Decimal(18,10)`. The local Firebird evidence is Firebird.5, which the review measured as unaffected. Second class GAP-05: TO-9's headroom column is `decimal(18,1)`, which by arithmetic leaves spare digits on Firebird 2.5 / 3, so it could not go red there — G-01 — preventable: yes
- **DB2-MAXPREC** (DB2: `v * 0.5` fails on a full `DECIMAL(31,10)`, id assigned here) — GAP-02 — D-2 says the DB2 case "was probed by the parent … and is not a regression (master's `Int(FLOOR(v))` overflows from `3000000000.5`)". That probe covered midpoints only. `123456789012345678901.3` is not a midpoint, and it works on master and fails on the branch — G-01 — preventable: yes
- **MAJ101** (Access: `Sql.Round` over `Currency` loses the half cent) — GAP-02 — D-1 and D-3 list only what the map form gets wrong ("wrong for negatives and for any p outside 1..6"), and D-5 rejects the map's literal multipliers for that reason. No block asks what the integer scale kept right, which is a `Currency` product. The parent plan's "measured exact on ACE" does not name the column type. `ace.log` shows a Decimal column exact and a Currency column wrong under the same `10 ^ p`. Second class GAP-05: no `TO-n` has a `Money` column — G-01 — preventable: yes
- **MIN001-MIN002-MIN101** (a `double` stored as a decimal takes the magnitude formula on MySQL, ClickHouse and DB2) — GAP-02 — `P10 L-9` and D-4's failure mode assert that a `double` stored as a decimal is "correct either way". The line came unprobed from the parent plan (`plans/issue-5922-remove-mapmember-shadows/plan.md:347`), and one raw query per engine refutes it. D-4 even considered the stored type and rejected it as "not visible to a translator", without probing what follows from that. Second class GAP-05: no `TO-n` has such a column — G-01 — preventable: yes
- **MIN102** (`RoundThroughDecimal` casts back to the column's type, not `double`) — GAP-02 — D-1 calls the port "faithful to the map", and TO-11 describes the cast as going to "the value's `DbDataType`" and labels the result "predicted by reading, not measured". The map cast to the schema's `double`; the two differ for a `REAL` column. D-1 also says PostgreSQL's `Sql.RoundToEven` "need[s] no port", which has the same drift. TO-3's fixture has no `DataType.Single` member — G-02 — preventable: yes
- **MIN201** (`SqlRoundDoubleOverloadsOnClient` runs two of its three cells on the server) — GAP-05 — TO-3 names this test as the proof that the client body is null-safe, but never says which cells evaluate on the client. Its precision is a column, so those cells go to SQL and cannot go red for the stated reason — G-01 — preventable: yes
- **MIN202** (Access null rows left out more widely than measured) — GAP-02 — `P10 L-7` says "which construct fails … is not isolated" and "`Round` over NULL was not measured there", yet TO-2 drops both null rows on that basis. ACE was available: G-01's job 1787 ran on it. A-1's `conventions:` line cites *A narrowed provider set is a claim*, so the second class is GAP-06 — G-01 — preventable: yes
- **MIN203** (no assertion covers the decimal-route ports) — GAP-05 — TO-3 is `characterization` over binary-exact values, on which the decimal and double routes agree, so removing the port stays green. TO-5 and TO-6 hold the separating rows but assert `Math.Round` only — G-01 — preventable: yes
- **SUG201** (the DB2 #6263 gate pins a generic message) — GAP-07 — `testing.md` → *Gating an assertion failure* is required by `work-plan/SKILL.md:73`, but A-1's `conventions:` line embeds only *Test layout* and *A narrowed provider set is a claim*. The pin `Assert.That(exceptExpected, Is.Zero)` names no expected or actual value. The rule text does not name this message form, so embedding it might not have been enough — — — preventable: partly
- **SUG202** (comment on the PostgreSQL residue rows) — GAP-10 — prose floor: no plan block carries a test comment's wording. TO-4 already recorded that the PostgreSQL mutant stayed green on these rows, and that never reached the comment — — — preventable: partly
- **SUG203** (no `float` column test) — GAP-05 — #6373 names `double`/`float`. U-2 lists the `float` registrations, and the P7 "Mirrored sites" row marks them "covered by E-2", but no `TO-n` exercises one — G-01 — preventable: yes
- **SUG204** (PR body has no *Behaviour change* section) — GAP-08 — P3 holds the deltas list and says the section "is built from this list", and `definition-of-done.md:35` has required the match since 2026-10-17. P9 had no row for it, so nothing showed the step was skipped when the PR opened on 2026-12-22 — G-10 (the id exists only since `cb6550f`, 2026-12-27) — preventable: yes
- **NIT201** (MySQL `ROUND` comment too absolute) — GAP-10 — prose floor: one comment's wording, which no plan block carries — — — preventable: no

### Aggregate

GAP-02 dominates with 6 of 13 rows, including both majors and the DB2 regression. GAP-05 follows with 3, GAP-10 with 2, GAP-07 and GAP-08 with 1 each. All six GAP-02 rows are per-provider claims the plan had already written down: "not a regression", "correct either way", "faithful", "not measured". Four came from the #6151 plan as settled text. A-1 declared "no new design", and critic rounds 1 and 2 attacked the split and the LibRed narrowing, not these claims. The most useful single change is to re-open every inherited provider claim at the split, naming the column type, value class and provider versions its probe covered.

### Recommended durable fixes

1. GAP-02 × 6 → `skills/split-pr/SKILL.md:83`, mirrored in `docs/definition-of-done.md:13` — extend "one plan per split branch, derived from the parent's blocks". Every carried `D-n` failure mode and `P10` line saying "not a regression", "correct either way", "faithful", "measured exact" or "not measured" becomes a `P4` row in the new plan. The row names the column storage, the value class (midpoint and non-midpoint) and the provider versions actually probed, or it gets a new probe. `definition-of-done.md:13` already covers only "not measured".
2. GAP-02 × 2 (MAJ, DB2-MAXPREC) → `skills/work-plan/SKILL.md:229` and `docs/provider-decimal-limits.md:25` — the headroom rule asks for a value near the top of "the column's declared range", and TO-9 answered it with one `decimal(18,1)`. Require two cells per provider version: the provider's default decimal and its maximum precision, each with a midpoint and a non-midpoint. Correct the limits table, whose "Others | 38+" row hides that Firebird before version 4 stops at 18.

### Corpus trace

- MAJ · rule: `skills/work-plan/SKILL.md:229` (headroom clause since 2026-11-08) · why it did not fire: the test used one scale and the local run one Firebird version; `provider-decimal-limits.md:25` says "Others 38+", which is wrong for Firebird 2.5 / 3 · correction: fix 2 · recurs: #6151's DuckDB `DECIMAL(18)` overflow (critic round 5 and CI)
- DB2-MAXPREC · rule: `agents/plan-critic.md:185`, `:212` · why it did not fire: the parent's review dropped the lead as "not a regression" on midpoint evidence, and later critics read it as settled · correction: fixes 1 and 2 · recurs: `plans/issue-5922-remove-mapmember-shadows/gaps.md` round 1, DROP-2
- MAJ101 · rule: `agents/plan-critic.md:218` (CLR type by storage type census, since 2026-10-17) · why it did not fire: "measured exact" did not name the column type, so the missing `Currency` cell was invisible · correction: fix 1 · recurs: same ledger, round 1, DROP-3
- MIN001-MIN002-MIN101 · rule: `agents/plan-critic.md:218` ("check both mirrors"), `:211` · why it did not fire: the rule lives in the critic's file and no critic round applied it to the inherited L-9 · correction: fix 1 · recurs: `plans/fix-ydb-round-decimal-precision` (#5943 rounds 4 and 5, cited in `:218` and `:219`)
- MIN102 · rule: `agents/plan-critic.md:218` · why it did not fire: the critic's objection about TO-11 was answered with the label "predicted by reading", not with a probe · correction: fix 1 · recurs: same #5922 ledger, round 2, MIN004 (an unmeasured zero-diff claim)
- MIN201 · rule: none · why it did not fire: nothing says that a test of client evaluation must state which cells stay on the client · correction: `docs/testing.md` — such a test checks that the SQL does not contain the function · recurs: same ledger, round 2, NIT003 (`…OnClient` tests whose columns are rendered to SQL)
- MIN202 · rule: `docs/testing.md:659`, `docs/definition-of-done.md:13` ("not measured" is a lead, since 2026-12-20) · why it did not fire: the exclusion is a row filter in a helper, not a provider attribute, so the sweep cannot see it; the second rule was one day old and is outside the embed list · correction: fix 1 · recurs: —
- MIN203 · rule: `agents/plan-critic.md:101` · why it did not fire: a `characterization` row carries no `separates:` clause to attack · correction: covered by the existing rule; apply it to port `TO-n` rows · recurs: same ledger, round 2, SUG002
- SUG201 · rule: `docs/testing.md:115-137` · why it did not fire: not embedded; the text covers Shouldly messages only, and `test-diff-sweep.ps1` reports no category for `Assert.That(exceptExpected, Is.Zero)` · correction: `docs/testing.md:137` — name this form as too generic and pin `<expected> <> <actual>` instead · recurs: —
- SUG202 · rule: `agents/plan-critic.md:210` · why it did not fire: nobody read TO-4 and the comment together · correction: none (prose floor) · recurs: same ledger, round 3, NIT001
- SUG203 · rule: none · why it did not fire: "covered by E-2" on a P7 row names an edit-point, not a test · correction: none proposed for a single case · recurs: —
- SUG204 · rule: `docs/definition-of-done.md:35` · why it did not fire: it had no gate id, so P9 could not show it missing · correction: already landed as `G-10` in `cb6550f` · recurs: same ledger, round 5, SUG004 (PR body not matched to the plan)
- NIT201 · rule: none needed · why it did not fire: prose · correction: none · recurs: —

## Round 2 — reviewed HEAD 50ada43e2

### Attribution

- **MIN001** (parity form gated on a decimal type, so a decimal column typed `double` overflowed) — GAP-03 — A-4's D-7 records that a value whose type says `double` can be a decimal in the SQL. A-4's `class:` line then searched only the callers of `RoundAwayFromZeroByMagnitude` and `RoundThroughDecimal`. It did not list the gates that call `IsFloatingPoint`, so D-6's new gate in `TranslateRoundToEven`, added by the same amendment, got no P7 row. Second class GAP-05: TO-13 used decimal members, and its only `double` cell was `Sql.RoundToEven(double)`, which Firebird routes through a decimal — G-01 — preventable: yes
- **NIT001** (attribute padding of `DecimalRowAsDouble`) — GAP-08 — `definition-of-done.md:29` (since 2026-11-28) requires `style-sweep.ps1` before the push, with its count recorded beside `G-09`. The plan at `c87d2ce` records no such run. On `50ada43e2` it gives 4 `misaligned_column` hits, two of them on this block (`MathFunctionTests.cs:2899`, `:2900`). It reports the same four lines on the fixed tree `a96116a38`, so a hit would have pointed at the block without proving the defect — G-09 — preventable: partly

### Aggregate

Two findings, two classes, so the distribution says nothing by itself. MIN001 is the one that matters: A-4 recorded that a classifier can be wrong, made one user of it safe, and gated a second mechanism on the same classifier in the same amendment. Listing the callers of `IsFloatingPoint` in A-4's `class:` line would have prevented it. NIT001 is a required check with no recorded run.

### Recommended durable fixes

3. GAP-03 × 1 (MIN001) → `skills/work-plan/SKILL.md:359` (amend, `class:` step) — the critic's half already landed at `agents/plan-critic.md:220` (`89e5c16`, 2026-12-27), so don't add it again there. Add the author's half: when a finding or a `D-n` shows that a classifier (`IsFloatingPoint`, a CLR-type test) can answer wrongly, the `class:` search lists every gate that uses it, including gates the same amendment adds, and states what happens at each on the wrong answer.

### Corpus trace

- MIN001 · rule: `docs/work-plan.md:386` ("the `class:` search names the operation, not the type that holds it", since 2026-12-16), `skills/work-plan/SKILL.md:215` · why it did not fire: A-4 searched two helper names instead of the classifier; critic rounds 4 and 5 attacked D-7 and never tested D-6 against it · correction: fix 3 · recurs: round 1 MIN001-MIN002-MIN101, the same column shape one mechanism over
- NIT001 · rule: `docs/definition-of-done.md:29`, `docs/code-design.md:544` · why it did not fire: A-4 recorded only `test-diff-sweep.ps1`, whose `attributePadding` count was 0 by design because it skips an attribute-only line stacked above a member; nothing in the plan shows that `style-sweep.ps1` was ever run · correction: `scripts/style-sweep.ps1` — handle stacked attributes, so the hit clears once the block is aligned · recurs: #6299 NIT001 to NIT004, cited in the rule

## Continuity

- Round 1 MIN001-MIN002-MIN101 recurs as round 2 MIN001: the same decimal column typed `double`, fixed for away-from-zero rounding and missed for to-even.
- Two leads dropped in round 1 of the #5922 ledger came back as proven regressions. DROP-2 (DB2 overflow near `DECIMAL(31)`) is DB2-MAXPREC; it had tested midpoints only. DROP-3 (Access decimal scaled by `10 ^ p`) is MAJ101; its record did not name the column type. A `dropped-after-probe` row should state the column type and value class it covered.
- Lessons that already landed: `agents/plan-critic.md:220`, `docs/testing.md:974` and `:976`, `docs/dead-ends.md` (exact power of ten on MySQL), `docs/provider-decimal-limits.md:32`, and `G-10`.
- Round 3 (2026-12-28, the PR diff at `a96116a38` and the baselines of `e6d34ca24`) found no defect and one suggestion, not attributed: `RoundFloatToEvenMidpoints` never runs the parity form over a `REAL` operand, because its SQL casts the `float` to double first. The four `style-sweep.ps1` hits left on `a96116a38` (`MathFunctionTests.cs:2988`, `:2989`, `:2998`, `:2999`) were read: both blocks are aligned, so they are false positives.
- The magnitude overflow above 1.8e308 is not attributed: the review listed it as an accepted-limit candidate, and the plan adjudicated it as `P10 L-21`.
- No finding is `not-a-gap`: none contests a P10 entry as a matter of opinion, and none concerns code that P7 deferred with a reason. L-7 and L-9 were corrected as facts by A-4.
