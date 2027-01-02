# Gap ledger: issue-6336-fix-apply-in-join-condition (PR #6824)

## Round of 2026-12-30 — reviewed HEAD 41c6e9ab1

## Attribution

- **MAJ003** (exception wrong for a row-limited subquery) — GAP-02 — `D-6` has one measurement of `FETCH FIRST` (kept from `A-8`): 756 statements per join kind, on 12 and 23 only, joined source not named; the `A-9` evidence that includes 18 names neither a row limit in the subquery nor a paged or grouped joined source — — — preventable: partly
- **MIN002** (Oracle 11 validator refusal) — GAP-03 — the `P7` row for `IsValidQuery` lists nesting level, own joins and `Take` for a subquery that becomes a column, but not `IsColumnSubqueryShouldNotContainParentIsNotNull` (11 only); "refused after = refused on master" covers only the generated shapes — — — preventable: yes
- **MIN003** (preserved-side comparison keeps wrong SQL) — GAP-02 — `P1`, `SC-4` and `D-3` call it "accepted and right" from runs on 11, 12 and 23; `A-9` showed that 18 differs, but re-derived the exception and not `SC-4` — — — preventable: partly
- **MIN004** (many-values test misses its code) — GAP-05 — the `TO-16` mutations `nogroup`, `noset`, `aggregate` predate `A-8`, whose early return skips these single-join queries; neither `A-8` nor `A-9` re-derives `TO-16`, and `G-01` still lists them — G-01 — preventable: yes
- **MIN005** (lock check unpinned) — GAP-05 — `TO-23` and `G-01` credit `lock` to `LockedTableIsJoinedToDerivedTable`, measured under `A-8`; `A-9` made the exception need an equality, which this query lacks, and its mutation list omits `lock` — G-01 — preventable: yes
- **SUG001** (two arms without a test) — GAP-05 — `A-9` records one `apply` mutation for two join types; no `TO` has a CTE as the joined table, although `U-9` says that every condition was switched off — G-01 — preventable: yes
- **SUG002** (assertion weaker than its comment) — GAP-05 — `TO-28` asks only for rows and `NO_MERGE` for "two predicates", not that the first subquery stays — G-01 — preventable: yes
- **NIT001** (comment untrue for `Arithmetic`) — GAP-07 — `A-9` added `D-7` without re-deriving `TO-11` or its comment — — — preventable: partly

## Aggregate

GAP-05 × 4, GAP-02 × 2, GAP-03 × 1, GAP-07 × 1. No GAP-10: the facts were available or measurable at plan time. The common cause is amendments: `A-8` and `A-9` changed when the step runs, while earlier proofs (mutations, "right on 12 and 23") stayed as recorded. That covers MIN003, MIN004, MIN005 and part of MAJ003.

## Recommended durable fixes

- GAP-05 × 3 → `scripts/work-plan.ps1` validate: an `A-n` that changes a source condition carries a `mutations:` line that gives each `G-01` mutation as re-run (red, on which head) or not reached, and why. The prose rule (`docs/work-plan.md`, an early return re-runs recorded mutations) exists and nothing checks it.
- GAP-02 × 2 → `agents/plan-critic.md`: when a new server version contradicts a measured claim, every retained claim from the old version set is open until it is re-run there.
- GAP-03 × 1 → `skills/work-plan/SKILL.md`: a rewrite that moves a subquery to another clause lists every validator check and `SqlProviderFlags` member keyed on that position, per version, with one probe each.

## Round of 2026-12-31 — reviewed HEAD 34c794f8c (author commit e23076a63)

## Attribution

- **MAJ003, open in part** (grouped joined side) — GAP-02 — `D-6` (A-10) rejects a `GROUP BY` source with "no kept query with one is wrong"; its evidence doesn't say that the equality was ever on an aggregate, and only that form is wrong (12, 18, 19) — — — preventable: partly
- **MAJ004** (NULL check of a row further out) — GAP-03 — `D-8` and the `BuildSqlBuilder` row of the impact map cover how deep the check stands inside the derived table, not a join that itself stands in a nested query and reads a row outside of the hinted one — — — preventable: yes
- **MIN006** (`NVL2` in ordinary filters) — GAP-03 — `D-8` says "a source of an enclosing query"; that `EnumerateAccessibleSources` also returns tables inside nested sources is not in the map — — — preventable: yes
- **SUG003** (no DML test with a first row and a NULL check) — GAP-05 — `D-8` relies on the `ROWNUM` form of DML, no `TO` covers it — — — preventable: yes
- **SUG004** (known wrong queries missing under *Not covered*) — GAP-07 — `D-8` counts them (94 + 15 on 12, 15 on 18), the description only under *Verification* — — — preventable: yes
- **NIT002** (four chains) — GAP-07 — A-10 records the chains as "layout only, not changed yet", and `Layout sweep` is red on two of them — — — preventable: yes

## Aggregate

GAP-03 × 2, GAP-07 × 2, GAP-02 × 1, GAP-05 × 1. Both majors have the same cause: a rule was proven with a generator whose shapes left out one position (equality on an aggregate, join in a nested query).
