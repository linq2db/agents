# Gap ledger: issue-6727-fix-conditional-subquery-arms (#6743)

Round 1 has no ledger; it is recorded in the plan's P11 (A-1) and P12.

## Round 2 — reviewed HEAD cc7ff3dcd

### Attribution

- **MAJ001** (`IsQueryChoice` refuses choices that master answers) — GAP-02 — P4 U-5 records a closed answer, "Which conditionals over a context member does E-1 break? Those with a query in an arm whose value is a sequence" and "Values … give the same rows on master and head", resolved by probe6 and probe9; all three shapes contradict it. Master's deleted block asked only `IsCompilable(node)`; D-2 replaced it with several conditions, and no row asks, per condition, which input master answered and only that condition refuses. Shape 1 (the context itself in the test) fails the builder's check of the visited test (`ExposeExpressionVisitor.cs:753`), shape 2 (`[ExpressionMethod]` branches) fails `HasQuery`, which reads the branches before they are expanded (`:754`), shape 3 (a value that holds a query) fails the sequence test (`:750`). The `class:` line of A-1 varies only how the test reads the context, not the type of the conditional or the form of its branches — — — preventable: yes
- **MIN001** (choice between queries in a projection or an eager-loaded list: no test, not in the description) — GAP-05 — P8 has no `TO-n` for either position: TO-8 covers `Contains`, `Count` and a `SelectMany` source, and TO-9 … TO-16 stay in `Where` or a query filter. P2 has no criterion for a choice between queries, and the `re-derives:` line of A-1 leaves P2 out, so nothing asked in which positions the choice must work. Second cause, GAP-02: U-5 says 6.3.0 "refuses all of them" without naming the positions probed, which hid that these two are a regression from 6.3.0. For the description half, P9 has no G-10 row, but that gate compares the description with the plan, and the plan does not name the shape either — G-10 — preventable: yes
- **MIN002** (description omits client-only code around the conditional) — GAP-02 — P10 lists what worked only because the client evaluated it, but only for code inside an arm ("a query followed by client-only code"), and marks the list "Read, not probed"; A-1 then measured that one entry and did not look for its mirror, client-only code around the conditional. `LocalFn(db.Flag ? 0 : t.Count())` is also a value conditional, so it contradicts the same "Values … give the same rows" sentence of U-5 as MAJ001. The description repeats P10, so it has the same gap — — — preventable: partly

### Aggregate

GAP-02 dominates (2 of 3), and both rows trace to one sentence: U-5 answered "which conditionals change" with a closed list taken from the shapes probed so far. MIN001 is the same gap on another axis, the position of the conditional in the query. The single change that would have prevented the most: treat the condition that master used as the reference set, and for each condition of the new rule probe one input that only this condition refuses, on master and on the branch. That covers all of MAJ001. Crossing the same inputs with the positions (filter, projection, eager load, argument of a client method) covers MIN001 and MIN002. No finding is GAP-10: every input could be written when A-1 was.

### Recommended durable fixes

- GAP-02 × 2 → scout brief in `work-plan/SKILL.md` step 5 — when a change replaces a broad condition with a narrower one, P7 lists each condition of the new rule with one input that only it refuses, and the result of that input on master and on the branch; a `U-n` that says "only these shapes change" is not resolved without that table.
- GAP-05 × 1, also MIN002 → P8 semantics in `work-plan.md` — a rule about an expression node has a `TO-n` or a P10 line per position the node can stand in: filter, projection, eager load, set operation, argument of a client method.

### Continuity with round 1

This is the third time that the scope of the same rule was wrong, and the second time that it was too narrow. P12 round 3 found it too wide (every conditional over a context member), so it was limited to conditionals between queries. Round 4 added the check of the visited test. The diff read then found it too narrow (`IEnumerable<T>` branches and filters over captured queries, both answered by master), those shapes were added, and round 5 returned "holds". MAJ001 is three more shapes of that second kind. Each revision added the shapes it was shown. D-2 already names the pattern in its rejected fourth version ("refused … which master answers"). MIN001 and MIN002 are new and do not repeat a round 1 finding.


## Round 4 — reviewed HEAD 2755923b9 (review of igor-tkachev)

### Attribution

- **MIN001** (a chain of conditionals costs time quadratic in its depth) — GAP-02 — P4 has no question about the cost of `VisitConditional` per level, although A-3 made it search both branches of every conditional, twice, and expose can run on each cache hit. P12 round 7 looked at cost, but only at the order of the two checks for one conditional: it moved the full walk in front of the check that stops at the first row — — — preventable: yes

### Recommended durable fix

- GAP-02 × 1 → scout brief in `work-plan/SKILL.md` step 5 — a visitor method that starts a walk of its own subtree gets a `U-n`: what does a nested chain of that node cost, on a cache hit too, compared with master.
