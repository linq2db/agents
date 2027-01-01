# Work plan: issue-6955-fix-access-distinct-false — Access: DISTINCT over constants 0 and False

**Tier:** L  ·  **Status:** implemented  ·  **Approved-at:** 2026-12-31 (user, after round 3 `holds`)  ·  **Branch:** issue/6955-fix-access-distinct-false
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

[#6955](https://github.com/linq2db/linq2db/issues/6955). Native Access (Jet and ACE, ODBC and OLE DB) mishandles a `SELECT DISTINCT` whose list has a constant zero and a constant `False`. Measured on master `e7a8408f4`, `Access.Ace.Odbc`:

- `db.T.Select(p => new { A = 0, B = false }).Distinct()` → `SELECT DISTINCT 0, False` → throws `Reserved error (|)` (OLE DB: `Conversion failed because the Int16 data value overflowed …`).
- `… new { B = false, A = 0 } …` → `SELECT DISTINCT False, 0` → a garbage number without an error in some runs (`A = 5111808`).

The defect is the engine's: plain SQL shows it on all four drivers. The reach is wider than the issue says (all measured, master CI library):

- **The `False` is often not written by the user.** `ids.Contains(p.Id)` over an empty captured list, `p.Id == nullInt`, `p.Name == nullString`, `p.Name == null` on a non-nullable column and `Sql.Constant(false)` all render `False`.
- **The constants may sit in a derived table.** `Select(…).Take(2).Distinct()`, `AsSubQuery().Distinct()`, a join or a left join to a sub-query: `SELECT DISTINCT [t1].[A], [t1].[B] FROM (SELECT TOP 2 0 as [A], False as [B] …) [t1]` fails too, also when only one of the two constants is nested.
- **`GroupBy` over constants without an aggregate** becomes `SELECT DISTINCT 0, False` and fails.
- **Inlined parameters** (`InlineParameters = true`) render the same literals.

## P2 Success criteria

- SC-1 Every P1 shape returns the row(s) LINQ to Objects gives, on `Access.Ace.Odbc` and `Access.Ace.OleDb`, direct and remote  → TO-1, TO-2, TO-3, TO-4, TO-5, TO-6
- SC-2 On native Access the constant `False` of such a query renders as `CBool(False)` at the place where the constant stands, and nothing else in the statement changes  → TO-7
- SC-3 A `DISTINCT` list without a constant zero (`1, False`), without a constant `False` (`0, True`), with a query parameter in either place, or with a `False` that is already cast (set operations), and any query without `DISTINCT`, keep master's SQL  → TO-7, TO-8
- SC-6 The shapes of D-4, which work on master, return the same rows with `CBool(False)`  → TO-9
- SC-4 `Access.LibRed` keeps master's SQL  → TO-7
- SC-5 `Take(2).Distinct().OrderBy(x => x.B)` keeps working on both drivers: no `ORDER BY clause conflicts with DISTINCT`  → TO-3

## P3 Constraints & anti-goals (M/L)

- SQL text changes only for a `DISTINCT` list with a constant zero and a constant `False` (`code-design.md` → *Generated SQL changes only when it gets better*). A few of those lists work today because of what reads them; D-4 names them and says why they change too. No existing baseline moves: in master's `Access.Ace.Odbc` baselines only six files have a boolean constant together with `SELECT DISTINCT` (`GroupByTests`), all of them `True`.
- No change to `BasicSqlBuilder`, the AST or another provider.
- The cached statement is not modified: the builder only reads it.
- User-visible delta: the shapes of P1 return rows instead of throwing or returning a garbage number, on native Access only.

## P4 Unknowns (M/L)

- U-1 Which literals trigger the engine defect? — resolved-by probe (plain SQL, all four drivers): `0`, `0.0`, `0E0`, `-0`, `0 + 0`, `1 - 1` with `False`, `(False)`, `NOT True` or `1 = 0`. Right: `1`, `-1`, `0.5`, `65536`, `''`, `'0'`, a date, `CLng(0)`, `CDbl(0)`, `IIF(False, 0, NULL)`, `Id * 0`, `CVar(?)` with `False`; and `0` with `True`, `CBool(False)`, `IIF(False, False, NULL)`, `Id = 9`, `CVar(?)`.
- U-2 Does `CBool(False)` fix it where the constant is nested? — resolved-by probe (four drivers): right inside `TOP 2`, a plain derived table, two levels, an inner join and a left join; with `ORDER BY (t.b) DESC` too. In a left join the unmatched rows still read `False`, not NULL, as with the bare constant, so `IsAccessBuggyLeftJoinConstantNullability` stays true.
- U-3 Is wrapping the outer column (`CBool([t1].[B])`) an option? — resolved-by probe: it fixes the value, but `ORDER BY [t1].[B]` then fails with "conflicts with DISTINCT" on all four drivers, and linq2db emits that shape (`SELECT DISTINCT [t1].[B], [t1].[A] … ORDER BY ([t1].[B]) DESC`, for a captured empty list with `Take`, `Distinct`, `OrderBy`). Rejected in D-1.
- U-4 Are the constants `SqlValue` when the builder runs? — resolved-by scout: not always. With inlined parameters they are `SqlParameter` with `IsQueryParameter == false`, written as a literal at `BasicSqlBuilder.cs:3575-3594`; `-Sql.Constant(0)` is a unary expression and renders `-0`. The expression evaluator is the one reader that answers more than `SqlValue` (`QueryHelper.Evaluate.cs:113-146`), so D-2 uses it.
- U-5 Does a query parameter evaluate as well? — resolved-by scout: yes, `SqlParameterCast` is transparent to the evaluation (`QueryHelper.Evaluate.cs:315-320`), and the SQL would then depend on the value of the first run. `HasQueryParameter()` (`QueryHelper.cs:2311`) excludes it; `CVar(?)` is right in the engine (U-1).
- U-6 Is the `DISTINCT` list written before the derived tables it reads? — resolved-by scout: yes, `BuildSelectClause` writes the list and `FROM` follows (`BasicSqlBuilder.cs:870-885`); derived tables are built by a new builder that gets the parent in its constructor (`:40`, `:318`, `CreateSqlBuilder`).
- U-7 Do set operations need the same? — resolved-by probe: no, `FixSetOperationValues` already writes `CBool(False)` in their branches, and `SELECT DISTINCT … FROM (… UNION ALL …)` is right even with bare constants.
- U-8 `GROUP BY` over nested constants (`GROUP BY t.a, t.b`)? — resolved-by probe: right on all four drivers; linq2db writes no constant in `GROUP BY` itself (measured: a derived table, or `DISTINCT` when there is no aggregate).
- U-10 A correlated `DISTINCT` sub-query that reads constants of an outer derived table, which is written earlier (`EXISTS(SELECT DISTINCT t.a, t.b …)`, `IN (SELECT DISTINCT t.a …)`)? — resolved-by reasoning: it needs no `CBool`. A scalar or `IN` sub-query has one column, Access has no lateral join, and linq2db removes `DISTINCT` and the plain columns from an `EXISTS` sub-query (`SelectQueryOptimizerVisitor.cs:4955-4991`). A `DISTINCT` derived table inside a correlated sub-query could hold such a list in theory; no linq2db shape that gives it is known. The probe (four drivers) shows only that these statements do not throw; it cannot see a wrong value.
- U-11 `SELECT DISTINCT 0, CBool(False), COUNT(*) … GROUP BY`? — resolved-by probe: right on all four drivers; the bare `False` fails.
- U-9 Can the test runner reach native Access? — resolved-by probe: `Access.Ace.Odbc` and `Access.Ace.OleDb` run on this PC (job 3762, 161 tests); Jet is x86 only and runs in CI.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Write `CBool(False)` where the constant stands, chosen while the `DISTINCT` list is written

- **chosen:** `AccessSqlBuilderBase` overrides `BuildDistinctModifier`, which `BuildSelectClause` calls only for a `DISTINCT` query. It follows each column through derived tables to the expression it reads, and when the list has a constant zero, it remembers the expressions that are a constant `False` (by reference, in a set that nested builders share). `BuildColumnExpression` writes such an expression as `CBool(…)`.
- **rejected:** key on the `DISTINCT` list only, in `BuildColumnExpression` (the issue's fix candidate) — misses every nested shape of P1.
- **rejected:** `CBool([t1].[B])` on the outer column — breaks `ORDER BY` under `DISTINCT` (U-3).
- **rejected:** always write `False` as `CBool(False)` (mapping schema or every select list) — longer SQL in queries that work, and it moves baselines.
- **rejected:** a mandatory `SqlCastExpression` added in `AccessSqlOptimizer.Finalize`, as `FixSetOperationValues` does — reasoned, unprobed: it runs once, before the parameter values are known, so an empty captured list or a null variable is not a constant yet.
- **rejected:** `AccessSqlExpressionConvertVisitor`, which already keys on `Select.IsDistinct` (`:547-577`) and does run with the parameter values (`ScenarioCommandRenderer.cs:225-246`) — it would have to replace a column of another select (the derived table) while it visits the outer one, and it runs twice, the second time per clause without the enclosing statement.
- **rejected:** wrap the zero (`CLng(0)`) — changes the column's type for `decimal` / `double` constants.
- **why this:** the builder sees the literals as they are written, after the last optimize and convert pass, and it can mark a constant of a nested select without changing the AST.
- **failure mode of the choice:** the set must be filled before the derived table is written. That holds for the select list and `FROM` (U-6); a correlated `DISTINCT` sub-query reads a source written earlier and is not marked, but linq2db is not known to write such a list (U-10). The mark is the expression object of the inner column (`col.Expression`, `BasicSqlBuilder.cs:950-954`), not what is left after unwrapping it; TO-8 has an arm for that.

### D-2 — What counts as "constant zero" and "constant False"

- **chosen:** the expression has no query parameter and evaluates for the server; it is `False` when the value is `bool` false and the expression is not already a cast; it is a zero when the value is not a `bool` and equals the default of its type (`DefaultValue.GetValue(value.GetType())`).
- **rejected:** a list of numeric types — misses an enum or a converted value, which fail as well.
- **why this:** an extra wrap is harmless, a missed one is an exception or a garbage number.
- **failure mode of the choice:** `Guid.Empty` or `TimeSpan.Zero` in the list also triggers the wrap although it is harmless there. On ODBC both are sent as `?` and fail for another reason (`Unknown SQL type - 0`, master too).

### D-4 — The working consumers of such a list change too

- **chosen:** the mark does not look at who reads the `DISTINCT` list. These shapes return right rows on master and gain `CBool(False)`: `Distinct().Count()` over a list with a key, `Distinct().Insert(…)`, and `Take(2).Distinct().OrderBy(B).ThenBy(Id)`.
- **rejected:** keep their text by looking at the outer query — the same derived table fails when a join reads it (`Distinct join`), so the condition would list consumers, and a missed one is an exception or a silent garbage number.
- **why this:** the rows are the same with `CBool(False)` (measured for the count and the insert source on all four drivers), and which consumers work is an accident of the engine.
- **failure mode of the choice:** seven more characters in queries that work.

### D-3 — Access.LibRed opts out with a `protected virtual bool`

- **chosen:** `IsDistinctFalseConstantSupported`, `false` in the base and `true` in `AccessLibRedSqlBuilder`, as `IsCaseExpressionSupported` and `IsCommentSupported` do.
- **rejected:** the code in both native builders — duplicated.
- **why this:** LibRed is right in all P1 shapes (measured), so its SQL must not change.
- **failure mode of the choice:** one more virtual member in `LinqToDB.Internal`.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/DataProvider/Access/AccessSqlBuilderBase.cs:BuildDistinctModifier,BuildColumnExpression` — new override and helper of D-1 / D-2, the shared set in the nested-builder constructor, the virtual of D-3
- E-2 `Source/LinqToDB/Internal/DataProvider/Access/AccessLibRedSqlBuilder.cs:IsDistinctFalseConstantSupported` — `true`
- E-3 `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — the new members
- E-4 `Tests/Linq/Linq/DistinctTests.cs` — TO-1 … TO-6
- E-5 `Tests/Linq/DataProvider/AccessTests.cs` — TO-7, TO-8, TO-9

## P7 Impact map (M/L)

- `BasicSqlBuilder.cs:878-879` — only caller of `BuildDistinctModifier`; other overrides are DuckDB and PostgreSQL — searched `BuildDistinctModifier` in `Source/LinqToDB` — covered by E-1
- `BasicSqlBuilder.cs:954,987,1095` — callers of `BuildColumnExpression`: select list, `OUTPUT` list, update set; the set is empty unless a `DISTINCT` list was written before — searched `BuildColumnExpression` in `Source/LinqToDB` — covered by E-1
- `AccessODBCSqlBuilder.cs:20`, `AccessOleDbSqlBuilder.cs:17`, `AccessLibRedSqlBuilder.cs:18` — nested-builder constructors, all call `base(parentBuilder)` — searched `AccessSqlBuilderBase` and `Access\w+SqlBuilder` in `Source/LinqToDB` — covered by E-1
- `AccessLibRedSqlBuilder` — inherits the arm and is right today in all P1 shapes (measured) — searched `: AccessSqlBuilderBase` — covered by E-2
- `DistinctBuilder.cs:34`, `DistinctByBuilder.cs:433`, `SetOperationBuilder.cs:950`, `SelectQueryOptimizerVisitor.cs:1253,2368,4643` — writers of `IsDistinct`; the builder reads the result, whoever set it — searched `IsDistinct\s*=` in `Source/LinqToDB` — covered by E-1
- `BasicSqlOptimizer.cs:601-635` (`FixSetOperationValues`) — already casts the constants of set-operation branches; no double `CBool`, either because of D-2's cast clause or because the converted `CBool` function does not evaluate (unproved, settled by TO-8's mutation) — searched `FixSetOperationValues` — covered by E-1
- `BasicSqlBuilder.cs:2598` (`BuildOrderByClause`) — drops constant keys of the same level, not nested ones; the column reference stays as on master — searched `BuildOrderByClause` — out-of-scope
- `AccessMappingSchema.cs:29` — writes `True` / `False`; unchanged — searched `typeof(bool)` in the Access folder — out-of-scope
- Other providers' `False` literal under `DISTINCT` — the engine defect is Jet / ACE only; SQLite and LibRed measured right in every P1 shape — searched by probe — out-of-scope
- `Sql.Expr<int>("0")` and other raw SQL text — the builder cannot know its value — deferred: raw SQL is the user's text (P10)
- Open PRs and plans on this edit-point — searched `CBool`, `DISTINCT.*False` and `AccessSqlBuilderBase` in `.claude/plans`: `issue-5527-provider-operator-precedence` (PR #6427) removes `BuildBinaryExpression` from the same class, no overlap; PR #6277 avoids the constant pair in one test — out-of-scope
- `[ActiveIssue(6955)]` gates — searched `ActiveIssue\(6955` in `Tests` at the base: none; re-run at every master merge — out-of-scope

## P8 Test obligations (M/L)

conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Constant vs parameter arguments in test queries*

- TO-1 `Distinct()` over `{ 0, false }`, `{ Id, 0, false }`, `0L`, `0m`, `0d`, an enum zero and `-Sql.Constant(0)` returns the LINQ to Objects rows — providers: `[DataSources]` — proof: red→green
- TO-2 the same with a `False` that only the parameter value gives: empty captured list, null variable, null check of a non-nullable column — providers: `[DataSources]` — proof: red→green
- TO-3 nested: `Take(2).Distinct()`, both column orders, with and without `OrderBy` on the boolean, with a literal `false` and with an empty captured list — providers: `[DataSources]`, before push also run on one provider without a boolean type — proof: red→green
- TO-4 only one constant nested: `Distinct()` over an inner join to a `Take` sub-query with the `false`, and with the `0` (no left join here: its unmatched rows read differently per provider, see TO-8) — providers: `[DataSources]`, before push also run on one provider without a boolean type — proof: red→green
- TO-5 `GroupBy` over `{ 0, false }` returning the key — providers: `[DataSources]` — proof: red→green
- TO-6 `InlineParameters()` with a captured `0` and `false` — providers: `[DataSources]` — proof: red→green
- TO-7 SQL text: `CBool(False)` once in `{ false, 0 }` (the silent case) and inside the derived table of the nested case; no `CBool` in `{ 1, false }`, `{ 0, true }`, `{ 0, false }` without `Distinct`, or on LibRed — providers: `[IncludeDataSources(true, TestProvName.AllAccess)]` — proof: red→green for the first two, control for the rest (mutations: drop the zero test, drop the LibRed opt-out)
- TO-8 SQL text and rows, direct and remote: the nested case with `(bool?)false` under `Take` and the left join to a sub-query with the `false` (both `CBool(False)` in the derived table); controls that keep master's text: `{ zeroVar, false }` and `{ 0, falseVar }` with captured variables, and `Concat(…).Distinct()` with one `CBool(False)` per branch, not two — providers: `[IncludeDataSources(true, TestProvName.AllAccess)]` — proof: red→green for the first two, control for the rest (mutations: drop `HasQueryParameter`, drop the cast test, remember the unwrapped expression). If "drop the cast test" stays green, remove the clause from the code and D-2 and correct P7 (`FixSetOperationValues`). If "remember the unwrapped expression" stays green, find another producer of a wrapped inner column; if there is none, record that in P10
- TO-9 the working shapes of D-4, rows and `CBool(False)` in the text: `Distinct().Count()` over a list with a key, `Distinct().Insert(…)`, `Take(2).Distinct().OrderBy(B).ThenBy(Id)` — providers: `[IncludeDataSources(true, TestProvName.AllAccess)]` — proof: control for the rows (green on master and on the branch), red→green for the text on native Access

## P9 Verification gates

- G-01: blocked — CI `test-all` (Azure build 28322, GitHub run 53144550717) for Jet and every provider not named here; the rest passed: TO-1 `DistinctZeroAndFalse`, `DistinctZeroOfOtherTypesAndFalse`; TO-2 `DistinctZeroAndAlwaysFalsePredicate`; TO-3 `DistinctZeroAndFalseFromSubQuery`, `DistinctZeroAndFalseFromSubQueryOrderBy`; TO-4 `DistinctZeroAndFalseFromJoinedSubQuery`; TO-5 `GroupByZeroAndFalse`; TO-6 `DistinctInlinedZeroAndFalse`; TO-7 `DistinctFalseBesideZeroIsCast`, `DistinctFalseWithoutConstantZeroIsNotCast`; TO-8 `DistinctFalseBesideZeroIsCastInLeftJoin`, `DistinctFalseWithoutConstantZeroIsNotCast`, `DistinctFalseOfSetOperationIsCastOnce`; TO-9 `DistinctFalseBesideZeroReadByOtherQuery`. Master 42 of 98 red, all on native Access; branch at base `3244eb039` 98 of 98 green on Access.Ace.Odbc, Access.Ace.OleDb, Access.LibRed.Mdb, SQLite.MS, 18 of 18 on Oracle 19, 16 of 16 on Sybase.Managed. Mutations red: zero test, `HasQueryParameter`, negation, LibRed opt-out; "unwrapped expression" green (A-7). On base `926409b7f`: 132 of 132 on those four plus SqlCe and DuckDB, direct and `.LinqService` in one process; after the round 4 test arm 82 of 82 on the three Access providers. `test-diff-sweep.ps1`: 0 chains, 0 narrowed sets without a reason
- G-02: blocked — CI `test-all` (same run): the baselines branch does not exist yet; expected are the new tests, and `CBool(False)` only on native Access
- G-03: pass — 3 entries in `PublicAPI.Unshipped.txt`, all `LinqToDB.Internal.*`; the property is covered by the LibRed arm of TO-7
- G-04: n/a — members added only, nothing shipped removed or changed; the refresh is a release task
- G-05: pass — Release build of `Source/LinqToDB` for netstandard2.0 (same source, base `3244eb039`) and of `Tests/Linq` for net10.0 on base `926409b7f`, exit 0
- G-06: pass — `git diff --check` clean; the only other lines touched are the re-aligned property block of `AccessLibRedSqlBuilder.cs`
- G-07: pass — 5 files on the branch, none under `Tests/Tests.Playground`
- G-09: pass — code-reviewer on the working tree before the commit, 2 findings, both fixed (A-5, A-6); then adversarial read (plan-critic, round 4) of the source and the amendments at `3b09e22df`; covers: A-1..A-8; `style-sweep.ps1` 0 findings. The test arm added after it was not read by an agent
- G-10: pass — body of #6974 read against `ed34a9f22` and this plan

## P10 Adjudicated (M/L)

- The mark is the inner column's expression, not the unwrapped node, although no test separates the two (A-7): the builder gets exactly that object.
- Raw SQL text (`Sql.Expr<int>("0")`, `FromSql`) beside a constant `False` still fails: the text is the user's, and the builder does not parse it.
- Arithmetic, logic or a comparison over constants of a derived table (`Take(2).Select(x => new { A = x.A * 2, B = !x.B }).Distinct()`, A-4) is not handled: nobody has a reason to write it, and a cast of the computed outer column can conflict with `ORDER BY`.
- `CBool(False)` appears also when the "zero" is a `Guid.Empty` or a similar default value (D-2): harmless, and rarer than a missed wrap. The same holds for a zero under a cast (`CLng(0)` is right in the engine, U-1), because the evaluator looks through casts.

## P11 Amendments (M/L)

- A-1 (2027-01-01, implementation) E-1, D-2, U-4: the evaluator does not read a unary expression, so `-0` was not seen as a zero (TO-1 red with the fix). The walk to the constant also steps through a negation, direct (`-Sql.Constant(0)`) and over a nested column (`-x.A`, added to TO-3).
- A-2 (2027-01-01, implementation; reason corrected after round 4) D-2, P7, TO-8: the "not already a cast" clause was never written, so the mutation "drop the cast test" is void. `Concat(…).Distinct()` keeps one `CBool` per branch because the walk stops at a column of a query with set operators. `Distinct().Concat(Distinct())` keeps one because the list reads the converted `CBool` itself, a function, which does not evaluate; that arm was added to `DistinctFalseOfSetOperationIsCastOnce` in `ed34a9f22`.
- A-3 (2027-01-01, implementation) TO-9: the ordered `Take` shape has two casts, because the `ORDER BY` key is a second column of the sub-query.
- A-5 (2027-01-01, code review) D-2: the zero test compares with the CLR default (`GetDefaultValue()`), not with `DefaultValue.GetValue`, which an application can change (`DefaultValue<int>.Value = -1` would bring the defect back). No test: the setting is process-wide.
- A-6 (2027-01-01, code review) TO-4: gated on Sybase, which rejects a join to a limited derived table (`SqlQueryValidatorVisitor.cs:360`), as `JoinToLimitedTests.InnerJoinLimited` is.
- A-7 (2027-01-01, implementation) TO-8: "remember the unwrapped expression" stays green, with `(bool?)false` and with `Sql.AsNullable(false)` under `Take`; no producer of a wrapped inner constant was found (P10).
- A-8 (2027-01-01, probe on four drivers) right in the engine, so not handled: a scalar sub-query returning a constant, `UNION` / `UNION ALL` branches over nested constants, and a list with one constant and a set-operation column.
- A-4 (2027-01-01, probe on four drivers) P10: a computed column over nested constants still fails when it uses operators (`t.a * 2`, `t.d - 1`, `NOT t.c`, `t.d = 2`); functions (`Abs(0)`, `Len('')`, `IIF(…)`) are right.

## P12 Critic verdict (M/L)

**Round 1 (fable, 2026-12-31): refuted** — on P3 and the obligations; the D-1 mechanism survived. It read the four builders, `QueryHelper.Evaluate.cs`, the callers of `BuildDistinctModifier` / `BuildColumnExpression`, the per-run convert path and the probe logs; it did not check the baseline census pattern, the OLE DB / Jet logs, or a `SqlValue` shared between two columns.

- P3 claimed that only broken queries change, but three measured shapes that work gain `CBool(False)` → P3 and SC-3 corrected, D-4 added.
- D-1's reason was false (a per-run convert exists) and the convert visitor was not listed → reason corrected, alternative added.
- D-2 clauses had no control (query parameter, existing cast, cast zero) → TO-8, P10.
- Reference identity had one test route → TO-8 (nullable inner column, remote SQL).
- Correlated source written earlier → probed, right in the engine (U-10).
- Bare `[DataSources]` over a left join → TO-4 uses an inner join, the left join moved to TO-8.
- Lead: `COUNT(*)` with `GROUP BY` → probed (U-11).

**Round 2 (fable, 2026-12-31): weak** — no changed result and no P1 shape left broken; D-4 covers the changed text; the obligations were short. It did not check the ACE OLE DB / Jet ODBC logs of probe 8, the baseline census pattern, or the node kind of a set-operation value at build time.

- D-4's working shapes had no obligation that asserts rows through linq2db → TO-9.
- The "not already a cast" clause may never run → outcome decided in advance in TO-8, P7 marked as unproved.
- The `(bool?)false` arm may not separate the wrapped from the unwrapped expression → outcome decided in advance in TO-8.
- U-10's probe cannot see a wrong value → U-10 and D-1 give the structural reason.
- Carried over: `[DataSources]` rests on SQLite and LibRed only → TO-3 and TO-4 also run on one provider without a boolean type before push.

**Round 3 (fable, 2026-12-31): holds** — every round 2 objection is closed, no new false claim. It could not check whether the unique-key removal in `OptimizeDistinct` drops the `DISTINCT` of TO-9's count on the test model; the text assertion shows it either way.

- linq2db never writes a `DISTINCT` list inside `EXISTS` → dropped from D-4 and TO-9, U-10 reworded.
- The run on a provider without a boolean type stood only in P12 → moved into TO-3 and TO-4.

**Round 4 (fable, 2027-01-01, on A-1..A-8 and the source of `3b09e22df`): weak** — A-1 holds: the negation step only widens the zero detection, and both shapes it adds fail on master and are right with the cast. A-4, A-5, A-6 and A-8 are true to the code and the logs; A-3 and the mutation runs of A-7 were not checked.

- A-2 gave the wrong reason for the green set-operation control, and the shape that rests on it had no test → A-2 reworded, `Distinct().Concat(Distinct())` arm added.
- P10 did not name comparisons, A-6 cited a wrong line → both corrected.
