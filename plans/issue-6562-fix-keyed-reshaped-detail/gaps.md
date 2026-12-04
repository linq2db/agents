# Gap ledger — issue/6562-fix-keyed-reshaped-detail (#6563)

## Round 1 — reviewed HEAD 27de987609bca5f0d26ecb15801b29a9cdd8a47f

No plan on the branch (external contributor). Each finding is attributed to the plan block that would have carried it.

- **MIN001** (gate drops row-preserving Distinct/AsQueryable/AsSubQuery off the Contains path) — GAP-03 — needed a P7 row listing every queryable operator that can sit between the key filter and the terminal Select (the set the new allow-list `TerminalSelectReadsFkRow`, `ExpressionBuilder.EagerLoadKeyedQuery.cs:498-537`, rejects), plus a P2 criterion "a shape on Contains at master stays on Contains unless it threw"; the sibling walker `HasChainLimit` (:462-487) accepts every IsQueryable call. Secondary GAP-05: no TO-n for a row-preserving shape, so G-02 had nothing to move (0 modified baselines) — G-02 — preventable: yes
- **NIT001** (keyed test excludes AllSybase with no reason; the union twin passes on Sybase.Managed) — GAP-07 — needed a P8 TO-n with a providers: scope and its reason, plus G-01's test-diff-sweep.ps1 counts (narrowedWithoutReason); the author copied the fixture-wide bare `AllNativeAccess, AllSybase` list (~40 sibling tests, none with a reason) — G-01 — preventable: yes
- **NIT002** (new #region around the added test) — GAP-08 — the CI Layout sweep (check run 143398057141) annotated regionBlocks at `EagerLoadingStrategyKeyedQueryTests.cs:1709` and `:1779` and passed, because regionBlocks is warning-only; G-01's pre-push sweep would have caught it — G-01 — preventable: yes

### Aggregate

3 findings, each in a different class (GAP-03, GAP-07, GAP-08); all three map to blocks a Tier M plan would have required. The two nits are existing test-layout rules with detectors. They still reach a plan-less external author because CI reports these categories only as warnings, or not at all. MIN001 has no corpus rule: nothing asks for a census of the inputs a new fast-path gate sends to the fallback.

### Recommended durable fixes

- GAP-03 → `agents/plan-critic.md:100` and the `skills/work-plan/SKILL.md` step-5 scout brief: add the mirror of the "narrows an over-broad rejection" vector. When a change puts a new allow-list predicate in front of an existing fast path, the plan needs a census of the shapes the old path accepted, starting from sibling walkers over the same chain, and a test for each class the new gate rejects.
- GAP-08 → linq2db `.github/workflows/build.yml:264`: pass `-FailOn chains,regionBlocks` to `ci-layout-annotations.ps1`. Today it passes no `-FailOn`, contrary to `docs/definition-of-done.md:28` and `scripts/ci-layout-annotations.ps1:26`. Alternatively, correct those two docs.
- GAP-07 → `scripts/ci-layout-annotations.ps1:49-63`: report narrowedWithoutReason as a warning category.

### Corpus trace

- MIN001 · rule: none (`plan-critic.md:84`, `:100`, `code-reviewer.md`, `docs/review-rubric/` checked) · the closest vector covers only the opposite direction, and the PR's "baselines byte-identical" verification rests on tests that never put an operator between the filter and the Select · correction: extend `plan-critic.md:100`; `docs/testing.md`: a strategy-selection change adds one test per newly rejected operator class, since eager-load fixtures assert data, not SQL · recurs: related to #5884's silent KeyedQuery→Default step-down, which CI also missed for the same data-not-SQL reason.
- NIT001 · rule: `docs/testing.md:637`, `:655`; `docs/definition-of-done.md:12` · the fixture's bare exclusions contradict the rule by precedent, and the CI Layout sweep does not report narrowedWithoutReason · correction: `scripts/ci-layout-annotations.ps1` · recurs: #5943, #6285, #6444.
- NIT002 · rule: `docs/testing.md:823` · the fixture wraps every test group in a region, and the CI detector reported the hit without failing · correction: `build.yml:264` `-FailOn` · recurs: #6342, #6285.
