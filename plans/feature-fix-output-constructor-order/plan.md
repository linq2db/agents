# Work plan: feature-fix-output-constructor-order — Output clause returns the columns the projection reads

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-28  ·  **Branch:** feature/fix-output-constructor-order
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`InsertWithOutput`, `UpdateWithOutput`, `DeleteWithOutput` and `MergeWithOutput` put returned values into the wrong members, usually without an error. Measured on master with SQLite:

| Projection | Master |
|---|---|
| `new { X = d.ID, Y = d.ID, d.A }` | `A` gets the ID, silently |
| `new { X = d.ID + 1, Y = d.ID + 1, d.A }` | `A` gets the sum, silently |
| `new { d.B, Row = d, d.A }` | `FormatException` |
| a class whose constructor takes the columns in another order | `FormatException`, or silently wrong when the types convert |
| a class with a nested object | nested values shifted, silently |
| an inheritance root | key and discriminator swapped: wrong type, or #5838's exception |
| a derived table, or an abstract type inside the hierarchy | `NotSupportedException` |
| a hierarchy whose default type is a derived class | delete right, update puts one type's column into another, insert throws |
| `new { }` | empty clause, a syntax error |

Cause: two walks have to agree and don't. `ParseSetter` + `InitializeSetExpressions` list the columns of the clause, while `FinalizeProjection` → `ToColumns` numbers the columns the reader reads. `ToColumns` numbers a repeated path once, follows the final constructor call, and sees the discriminator the inheritance code reads first; the other walk knows none of that.

## P2 Success criteria

- SC-1 every projection in the P1 table returns each value in its own member  → TO-1, TO-2, TO-3, TO-4
- SC-2 the same for `MergeWithOutput`  → TO-5
- SC-3 a projection the statement can't return (a method without translation, a collection, also one unrelated to the row) is refused with `LinqToDBException` before anything is executed  → TO-6
- SC-4 a projection without columns still returns one row per affected row  → TO-7

## P3 Constraints & anti-goals

- The SQL text of a projection that worked stays the same, except that a repeated column is returned once.
- `…WithOutputInto` and `InsertWithOutputQuery` don't change: they have no second walk.
- No public API change; `SqlOutputClause` and the remote format stay as they are.

## P4 Unknowns

- U-1 When can the list be filled? — resolved-by probe: when the columns are numbered (`FinalizeProjection`). After it, late-built constructors (default or abstract inheritance types) have numbered columns of the context's own query; `SetRunQuery` is later than `Finalize`, which removes the `INSERTED` / `DELETED` markers
- U-2 Can the numbered columns belong to more than one query? — resolved-by probe: yes, for late-built constructors and for untranslated parts; D-1 moves every column into one query before numbering, D-2 refuses the untranslated parts
- U-3 Does the clause need a column when the projection reads none? — resolved-by probe: a constant is a column of its own; `new { }` has none and needs the filler
- U-4 Do value converters, mapped enums, nullable defaults and captured values still read the same? — resolved-by probe: the shapes that were right on master give the same SQL and values, among them converters, mapped enums, `new { d.ID, Tag = "x", V = local, d.A }` on SQLite and DuckDB
- U-5 Do eager loads reach the clause? — resolved-by probe: a collection unrelated to the row has no context reference and would run as a query before the statement, or take the CTE-union finalizer; refused like on master

## P5 Decisions

### D-1 — the clause is filled from the finalized projection

- **chosen:** the builders mark the clause; `FinalizeProjection` moves the projection's columns into one new query, numbers them there and makes that query's columns the clause
- **rejected:** sort the columns of the first walk by the constructor's parameters — covers one row of the P1 table; repeated columns and the discriminator stay wrong
- **rejected:** give every occurrence its own column (`asNew`) — the order still depends on two walks
- **why this:** one walk decides both the numbers and the list, so they can't differ; `InsertWithOutputQuery` already renders its clause from the columns of the body
- **rejected:** fill the clause after numbering, in `BuildQuery` (first version) — late-built constructors number columns in another query, so delete and update over a default derived type failed
- **failure mode of the choice:** a column of a table the statement doesn't read is moved, too; the SQL builder then refuses it ("Table not found"), as for a to-one association on master

### D-2 — an untranslated part is refused while the projection is built

- **chosen:** `BuildOutputProjection` throws the usual translation error when a context reference is left in the projection; `FinalizeProjection` returns it for a collection
- **rejected:** evaluate client methods on the returned row — possible later, a feature with its own tests
- **why this:** master refused the same shapes, through the walk that is removed
- **failure mode of the choice:** the message prints the whole projection, where master named the method

### D-3 — the default type reuses the columns the root already reads

- **chosen:** build the default type from the table as before, then replace the expression of every member the root's constructor also reads
- **rejected:** build it from the root's constructor alone, as the other types are — an association declared on the default type is not in that constructor, so `LoadWith` lost it, and a constructor parameter matched a sibling's column of the same name and read NULL (found by an independent read, confirmed by probe)
- **why this:** the root's columns carry the `INSERTED` / `DELETED` marker and the set operation's position, the table's own don't
- **limits, from a second independent read, confirmed by probe:** only the same member (a hidden or overridden one can have another type or column) and only SQL columns (the raw SQL reader maps each type's columns itself); nested objects are matched member by member
- **failure mode of the choice:** a member only the default type reads keeps the table's expression, as on master

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.QueryBuilder.cs:BuildOutputProjection` — new, with `ToOutputColumns`, called by `FinalizeProjection` in place of the usual finalizer
- E-2 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.cs:BuildQuery` — passes the marked clause to `FinalizeProjection`
- E-3 `Source/LinqToDB/Internal/Linq/Builder/UpdateBuilder.cs:MakeExpression` — the first walk removed
- E-4 `Source/LinqToDB/Internal/Linq/Builder/DeleteBuilder.cs:MakeExpression` — the same
- E-5 `Source/LinqToDB/Internal/Linq/Builder/InsertBuilder.cs:MakeExpression` — the same
- E-6 `Source/LinqToDB/Internal/Linq/Builder/MergeBuilder.MergeContext.cs:MakeExpression` — the same
- E-7 `Tests/Linq/Update/OutputProjectionTests.cs:OutputProjectionTests` — new fixture
- E-8 `Tests/Linq/Update/MergeTests.WithOutput.cs:MergeWithOutputRepeatedColumn` — new test
- E-9 `Tests/Linq/Linq/InheritanceTests.cs:InsertWithOutputOverInheritanceRoot` — gate of #5838 removed; `OutputOverInheritanceTables`, `OutputWithDefaultDiscriminator`, `OutputOverAbstractIntermediateType`, `ConcatWithDefaultDiscriminator`, `LoadWithOnDefaultType`, `DefaultTypeConstructorSharesParameterName`, `DefaultTypeHidesMember`, `RawSqlDefaultTypeMapsMemberToOwnColumn` added
- E-10 `Source/LinqToDB/Internal/SqlQuery/SqlExtensions.cs:OutputClause` — covers `SqlMergeStatement`
- E-11 `Source/LinqToDB/Internal/Linq/Builder/EntityConstructorBase.cs:TryConstructFullEntity` — the default type of a hierarchy is still built from the table, but `ReuseColumns` takes each member the root already reads from the root (D-3)

## P7 Impact map

- Writers of `OutputColumns`, searched across `Source/LinqToDB`: the four builders, `BasicSqlBuilder.BuildDataModificationCteBody` (its own list from the body), the serializer and the visitors, which copy the list — covered by E-1
- Readers of `OutputColumns`: `BasicSqlBuilder.BuildOutputSubclause`, `SqlExpressionConvertVisitor.VisitSqlOutputClause` (folds predicates to values), `LinqService.ProcessDataReaderWrapper` (types by position, so the list has to match the reader) — covered by E-1
- `SqlStatement.OutputClause` with a table (`…OutputInto`): `OutputColumns` stays null there, `OutputItems` is used — out-of-scope
- `BasicSqlOptimizer.cs:696` and `DuckDBSqlOptimizer.cs:212` rewrite the clause for providers without special tables; they run in `Finalize`, after the clause is filled — covered by E-2
- Readers of `SqlExtensions.OutputClause`, searched across `Source/LinqToDB`: insert, update and delete builders (typed statements) and `DuckDBSqlOptimizer.InlineParametersInOutputClause`, which names merge and got null for it: a captured value in `MergeWithOutput` failed on DuckDB and works now — covered by E-10
- `EntityConstructorBase.TryConstructFullEntity` builds constructors while the projection is finalized — covered by E-1. The default type was built from the plain table, which has no `INSERTED` / `DELETED` marker, so SQL Server refused the statement — covered by E-11
- Other callers of `TryConstructFullEntity` with a default derived type: ordinary selects. Probes on SQL Server and SQLite, before and after E-11: same SQL and rows for the root, a filtered root, the row read twice, a CTE, a sub-query, a left join, `OfType`, a compiled query, `LoadWith` and constructor parameters; a hierarchy entered through an abstract type inside it keeps its own branch — covered by E-11
- `Concat` over such a hierarchy threw `ArgumentOutOfRangeException` on master for the same reason (the default type read the table, not the set operation's columns) and works now — covered by E-11
- `FinalizeProjection` for eager-load children: no clause is passed — out-of-scope
- Other callers of `ParseSetter` / `InitializeSetExpressions` (setters, `OutputInto`), unchanged — out-of-scope
- Eager-load child queries re-enter `BuildQuery` with a select statement, which has no output clause — out-of-scope
- Baselines: `RETURNING` / `OUTPUT` lists of inheritance roots change order, repeated columns disappear — covered by E-1
- Open PRs on these files: #6145 (`DeleteBuilder`, `InsertBuilder`), #6268 (`UpdateBuilder`), and the constructor-setter fix (`UpdateBuilder.ParseSetter`), all in other methods — out-of-scope

## P8 Test obligations

- TO-1 `DeleteRepeatedColumn`, `InsertRepeatedColumn`, `UpdateRepeatedColumn`, `DeleteRepeatedExpression` — providers: those that return rows, direct and remote; expressions without YDB — proof: red→green, mutation `first-column-only`
- TO-2 `DeleteEntityBesideMember`, `DeleteNullableObject` — providers: the same — proof: red→green
- TO-3 `ConstructorOrder`, `ConstructorOrderNested`: insert, update and delete — providers: the same without MariaDB, which has no `UPDATE … RETURNING` — proof: red→green
- TO-4 `InsertWithOutputOverInheritanceRoot` (gate of #5838 removed), `OutputOverInheritanceTables`, `OutputWithDefaultDiscriminator`, `OutputOverAbstractIntermediateType` — providers: `FeatureUpdateOutput` — proof: red→green, mutations `columns-not-moved`, `default-type-from-table`
- TO-8 `ConcatWithDefaultDiscriminator` — providers: all — proof: red→green, mutation `default-type-from-table`
- TO-9 `LoadWithOnDefaultType`, `DefaultTypeConstructorSharesParameterName` — providers: all — proof: control for the alternative D-3 rejects
- TO-10 `DefaultTypeHidesMember` — providers: all — proof: control, mutation `hidden-member-reused`
- TO-11 `RawSqlDefaultTypeMapsMemberToOwnColumn` — providers: SQLite — proof: control, mutation `reader-column-reused`
- TO-5 `MergeWithOutputRepeatedColumn` — providers: `SIMPLE_OUTPUT` — proof: red→green, mutation `merge-not-filled`; `MergeWithOutputCapturedValue`, two values in a row, pins the inlining on DuckDB; `MergeWithOutputProjected` is the control
- TO-6 `ClientMethod`: insert, update and delete refused with the translation error, the row untouched — proof: control, mutation `context-left-accepted`; `Collection`, of the row and unrelated to it, mutation `collection-accepted` — providers: all that return rows
- TO-7 `NoColumns` (`new { }`) — providers: all that return rows, without YDB, which returns columns only — proof: red→green, mutation `no-filler-column`

## P9 Verification gates

- G-01: pass, 2026-12-28, on `6fbd7a393` plus the diff — `OutputProjectionTests` (TO-1, TO-2, TO-3, TO-6, TO-7), `InheritanceTests` (TO-4, TO-8, TO-9, TO-10, TO-11) and `MergeTests` (TO-5): 363 cases, 216 red on master, all green with the fix (SQLite.MS, DuckDB, SqlServer.2022, PostgreSQL.18, Firebird.4, Firebird.5, MariaDB.11, YDB, direct and remote). Each mutation caught: `first-column-only`, `no-filler-column`, `context-left-accepted`, `collection-accepted`, `columns-not-moved`, `merge-not-filled`, `default-type-from-table`, `hidden-member-reused`, `reader-column-reused`. `test-diff-sweep.ps1` at `84b5d03a4`: 13 one-line type assertions, narrowed sets with a reason or a named feature list, one YDB gate measured, every other count 0
- G-02: (pending) — baselines of the CI run
- G-03: n/a — no public member added or changed
- G-04: n/a — no public member added or changed
- G-05: pass — Release build of `Tests/Linq` (net10.0) without warnings on 2026-12-27, before the last change to E-11 and its tests; the final code is built in Release by the CI run
- G-06: pass — `style-sweep.ps1` at `84b5d03a4`: 0 findings
- G-07: pass — nothing under `Tests/Tests.Playground` changed
- G-08: n/a
- G-09: pass — independent reads of the diff, 2026-12-26 and 2026-12-27: the defects they found are fixed and have tests

## P10 Adjudicated

- `InsertWithOutput(entity)` over an inheritance root with a derived instance typed `object` throws "No coercion operator" on master and with the fix: building the setter fails, not the output.
- `LoadWith` through a cast to the default type loads the association only for the type's own code; a row that gets the default type because its code is unknown keeps null, on master too (probed 2026-12-28).
- Client methods stay refused. Evaluating them on the returned row is a feature of its own.

## P11 Amendments

_None._

## P12 Critic verdict

**Current verdict: weak**

Round 1 (Fable 5.2): refuted. The clause of a merge was never filled; late-built inheritance constructors read another query; the filler had no input that reached it; the refusal tests checked the exception type only. All four were confirmed by probe or by reading and changed D-1, E-1, E-2, E-10, TO-4 to TO-7. The mixed-projection comparison it asked for is in U-4.

Round 2 (Fable 5.2): weak, the design held. The captured value of a merge had no test (`MergeWithOutputCapturedValue` added); the builders' own correction to a query of theirs was dead code (removed, both probes unchanged); `NoColumns` and `OutputWithDefaultDiscriminator` need a run on an `OUTPUT` provider (SQL Server 2022 is in G-01). An independent diff read by the same model found a delete of two rows on Firebird before 5 (split).

The first full run was red for `OutputWithDefaultDiscriminator` on SQL Server, which neither round had measured: E-11. The first E-11 built the default type from the root's constructor; an independent read (Fable 5.2) refuted it, and D-3 replaced it. A second read found two regressions in the first D-3 (hidden members threw, raw SQL read the root's column); its limits come from there.
