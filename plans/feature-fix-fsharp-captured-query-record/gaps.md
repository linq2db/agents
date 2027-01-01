# Gap ledger — feature/fix-fsharp-captured-query-record (#6830)

## Round 1 — reviewed HEAD ce52a226d

### Attribution

- **MIN001** — GAP-02 — `P10` entry 3 ("no guard for very deep trees … on master too") compared only the query stage; nobody ran the new stages, where conditions are balanced after the interceptor call — — — preventable: yes
- **MIN002** — GAP-02 — `P10` entry 2 ("a captured chained group join gives the same SQL as before") generalised a probe of `for r in q` to every position and every tail — — — preventable: partly
- **SUG001** — GAP-05 — SC-1 and SC-2 name only the record and the nested lambda, while E-1 runs every rewrite of the visitor at every stage — G-01 — preventable: yes

### Aggregate

All three findings share one cause: E-1 runs an existing visitor at more stages, but the plan examined only the constructs and the stage named in the bug. Two `P10` entries then turned one measured case into a general "same as master". A Tier M plan would have prevented the most. `work-plan.md` requires that tier when `P1` names more than one failure mode, and this `P1` names two errors and several positions.

### Recommended durable fixes

- GAP-02 × 2, GAP-05 × 1 → `scripts/work-plan.ps1`, `-Action validate` — warn when a Tier S plan names more than three files in `P6`.
- GAP-02 × 2, GAP-05 × 1 → `skills/work-plan/SKILL.md` step 5 — new question: does the change run an existing visitor, rewrite or interceptor at more stages or on more inputs? List every rewrite × every new stage, and what each stage's tree has already been through.
- GAP-02 × 1 → `docs/code-design.md` and the recursion rule in `agents/code-reviewer.md` — a visitor over a user's expression tree inherits `ExpressionVisitorBase`, never the BCL `ExpressionVisitor`.

### Corpus trace

- MIN001 · rule: `docs/work-plan.md` (a "pre-existing" claim cites a master run of that shape) · why it did not fire: the validate check looks for words such as "unprobed" next to "master", so a bare "on master too" passes · correction: the rules above · recurs: `plans/fix-ydb-round-decimal-precision/gaps.md` MIN011, `plans/issue-6000-fix-nested-fromsql-cache/gaps.md` MIN007, `plans/issue-5611-fix-division-bitwise-semantics/gaps.md` MIN003
- MIN002 · rule: `docs/work-plan.md` (an obligation or a `P10` line for each position a node can stand in) · why it did not fire: it is newer than the plan and sits in `P8`, which Tier S omits · correction: the tier warning · recurs: #6743 MIN001 and MIN002
- SUG001 · rule: the same, and the tier rule · why it did not fire: no script checks the tier · correction: the tier warning · recurs: #5893
