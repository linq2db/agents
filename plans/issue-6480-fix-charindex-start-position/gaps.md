# Gap ledger: issue-6480-fix-charindex-start-position

## Round 1 — reviewed HEAD a099e4272c68075853bf1a4f99b2a9a14853d807

Attributed against the plan as it stood before A-4.

## Attribution

- **MAJ001** (MySQL 5.7 answers 0 for a NULL start) — GAP-08 — P7's `NullWhenArgumentIsNull` row called `Locate` "reasoned, unprobed" and sent it to TO-3 in G-01, and P10 held the pre-decided fix; TO-3 is `[DataSources]`, so its scope included 5.7 and the plan lacked no entry; G-01 ran MySQL 8.0 only (two clients, one engine) and was recorded `pass 2026-11-27 (local; CI test-all pending on the pushed head)`, then the CI run went red on both 5.7 legs and nobody read it back into P9; second class GAP-02: P7 named the family "MySQL", not the two server versions, although `MySqlDataProvider` already splits 5.7 from 8.0 — G-01 — preventable: yes
- **SUG001** (multiplication test uses the neutral start 1) — GAP-05 — TO-8's row for `CharIndexWithStartUnderMultiplication` names no discriminating input; start 1 did discriminate on the SAP HANA template it was written for (`Locate(…) + {2}` adds 1), but D-3 removed that template and D-1's `PositionFromStart` adds `start - 1`, which is 0 there; TO-8 was widened to every provider as `characterization` without re-deriving the input — G-01 — preventable: yes
- **SUG002** (`missingFiltered` arm has no missing match) — GAP-05 — TO-3 itself specifies `Where(CharIndex("o", MiddleName) == 0)`; the only non-NULL `MiddleName` in the seed is "Ko", which contains "o", so the predicate is true on no row and only the NULL half is witnessed; the arm was folded in to answer objection 5 of the A-1 critic delta, and G-01 records no mutation against it — G-01 — preventable: yes
- **SUG003** (one of four `LastIndexOf` mappings with a start is tested) — GAP-05 — P7's consumer row lists all four (`Expressions.cs:517`, `:519`, `:522`, `:524`), while SC-4 and TO-6 name only `LastIndexOf(s, n)`, the string overload at `:517`; TO-4 and TO-5 did cover string and `char` for `IndexOf` — G-01 — preventable: yes
- **NIT001** (two Access gates with the same message and details) — GAP-06 — P3 embeds `testing.md` *Gating an assertion failure*, which says providers that share one reason share one gate; the LibRed gate was added as "its own aligned row" while answering the G-09 read, and no later read covered that edit — G-09 — preventable: partly
- **PROBE001** (SAP HANA searches from the end for a negative start) — GAP-05 — TO-9 names `start = -1` but no discriminating input; the test searched "J", which occurs at most once in every `FirstName`, so a search from the end gives the same answer; second class GAP-02: SC-8 and P10 say the limit is measured and gated per provider, and nobody asked why SAP HANA passed without a gate — G-01 — preventable: partly

## Aggregate

GAP-05 ×4, GAP-08 ×1, GAP-06 ×1. There is no GAP-10: every finding could be seen from the plan, the seed data or a CI run that already existed. The dominant cause is a `P8` row that names a test but not the input that lets it fail. TO-1 and TO-2 carry a `discriminating:` clause and drew no finding; TO-3, TO-8 and TO-9 carry none and drew three. SUG003 is the related case, a set listed in P7 and only partly carried into P8. The only severe finding, MAJ001, has a different cause: the design was right and included its own fallback, but a gate with an unread CI half was recorded as a pass.

**Continuity with the A-4 critic round:** it found the SUG001 shape again, a start of 1 held in a variable and in a conditional in `CharIndexWithStartOverNull`. The A-4 class search matched literal starts only.

**Systemic fix: enforcement, not a new rule.** The corpus already had a rule for five of the six findings when this branch was written; SUG003 is the exception.

## Recommended durable fixes

- GAP-05 ×3 (SUG001, SUG002, PROBE001) → `scripts/work-plan.ps1` `-Action validate`: warn on every `TO-n` row with neither `discriminating:` nor `separates:`, and make it an error when the row cites an `A-n`. Include `proof: characterization` rows whose SQL a `D-n` changes.
- GAP-08 ×1 (MAJ001) → `scripts/work-plan.ps1:465`: the check matches only `deferred` and `left to CI`, so "CI test-all pending" passed. Add `pending`. `plans/issue-6272-fix-projected-enum-compare/gaps.md:50` already recommended this.
- GAP-05 ×1 (SUG003) → `docs/work-plan.md:190`: widen "each admitted entry gets its own `TO-n`" from recogniser rows to the consumer rows of a mapping table (`Expressions.cs`, attribute overloads). Each listed line gets an arm, or a reason why a sibling covers it.
- MAJ001, PROBE001 → `docs/code-design.md`, the native string-search table: add MySQL 5.7 `LOCATE` (answers 0 for a NULL start) and SAP HANA `LOCATE` (a negative start searches from the end).
- NIT001 → `docs/testing.md:141`: a do/don't example that widens the existing gate when message and details are the same.
