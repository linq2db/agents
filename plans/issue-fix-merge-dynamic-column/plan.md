# Work plan: issue-fix-merge-dynamic-column — A dynamic column of a client-side collection throws

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-25, by the task (find the cause, fix it here); the user has not read the plan  ·  **Branch:** issue/fix-merge-dynamic-column
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Issue: [#6782](https://github.com/linq2db/linq2db/issues/6782), PR: [#6784](https://github.com/linq2db/linq2db/pull/6784). Found by the work on `issue/fix-explicit-interface-columns` (its P3).

## P1 Problem

On `origin/master` `dcf7ee156e`, with an entity that has `[DynamicColumnsStore] IDictionary<string, object?> Store` and a column declared by `Property(x => Sql.Property<int>(x, "Extra"))`, every read of the column from a client-side collection throws `InvalidOperationException: Dynamic column getter is not to be called.` Measured with a scratch console program on SQLite and DuckDB:

- DuckDB: `table.Merge().Using(items).OnTargetKey().UpdateWhenMatched().InsertWhenNotMatched().Merge()`, a bulk `table.Upsert(items, b => b)`, and a single-row `Upsert(item, b => b.Match(...))` that is lowered to MERGE.
- Both: a query over `items.AsQueryable(db)` that projects, filters by, groups by or concatenates the column, joins the collection to a table, or returns whole entities.

`db.Insert`, `db.Update` and the native single-row `Upsert` write the same items.

Cause, from the stack: `SqlValuesTable.BuildRows` calls the value getter that `EnumerableContext.BuildValueGetter` compiled, and that getter calls `DynamicColumnInfo.DummyGetter`. `EnumerableContext.BuildNullPropagationGetter` makes a CLR member access of every step of the path, and a `DynamicColumnInfo` is not a CLR member.

## P2 Success criteria

- SC-1 `Merge()` from a collection, a bulk `Upsert` and a single-row `Upsert` lowered to MERGE write to a dynamic column the value `db.Insert` writes: the stored one, the type's default when the store has no such key, NULL for a NULL, the converter's result for a converted column. → TO-1, TO-2, TO-3
- SC-2 A query over the collection reads the same values in a projection, a filter and a whole entity. → TO-4, TO-5
- SC-3 The other shapes that reach the same getter work: a column read through a nested member, a column the mapping does not declare, a store behind `[DynamicColumnAccessor]`, `Parameterize()`, a column of a derived type in a TPH collection. → TO-6, TO-7, TO-8, TO-9, TO-10
- SC-4 An item that `db.Insert` refuses is refused with the same error: an entity without a store, a null store, NULL or a value of another type in the store of an `int` column. → TO-11, TO-13
- SC-5 Statements that worked before build the same SQL. → TO-12
- SC-6 In an inheritance hierarchy with a mapping, a column that another type declares is refused as on master and never read from the store of the item. → TO-14

## P3 Constraints & anti-goals (M/L)

- No public API change. No change to `DynamicColumnInfo`, `MemberAccessor` or the store getters.
- What `db.Insert` refuses stays refused, with the same exception: a store that is null, NULL or a value of another type in the store of an `int` column.
- Left as on master, separate defects, each measured:
  - A column read as another type than declared, `Sql.Property<long>(x, "Extra")` over an `int` column: `Expression of type 'System.Int32' cannot be used for return type 'System.Int64'`, over a table too.
  - A converted column in a query over a collection. The row gets the converted value, but the query does not convert it back and does not convert the value it is compared with. A regular column with `HasConversion(v => "#" + v, …)` on `dcf7ee156e`: the projection gives `#a` instead of `a`, `Where(x => x.Code == "a")` finds nothing; a `List<int>` column gives `Cannot convert value '1;2: System.String' to type 'List<int>'`. A dynamic column now does the same. Writing it by `Merge()` and `Upsert` is right (TO-2, TO-3).
  - A dynamic column of a captured object in a projection, `table.Select(t => Sql.Property<int>(obj, "Extra"))`, and of an element of an array written inside a query over a table: the same message, thrown by the row mapper, not by the values table.
- User-visible deltas vs master: the shapes of P1 and SC-3 no longer throw. An entity without a store throws `ArgumentException: Tried getting dynamic column value, without setting dynamic column store on type.` instead of the `InvalidOperationException`; a null store and a NULL in an `int` column throw `NullReferenceException`, a `long` in an `int` column `InvalidCastException`, as `db.Insert` does. A query that reads a converted dynamic column no longer throws and gives the converted value (above, L-1). Nothing that worked changes.

## P4 Unknowns (M/L)

- U-1 Is the dummy getter reached through the values table only? — resolved-by probe: the stack names `BuildRows` for `Merge()`; for the array inside a query it names the row mapper, hence P3
- U-2 Which values does `db.Insert` write for a key that is not in the store? — resolved-by probe: `0` for `int`, NULL for `int?`, NULL for a converted `List<int>`, the first value for an enum; with the prototype `Merge()` and both forms of `Upsert` write the same, in three data sets (full, no keys, NULLs) on DuckDB
- U-3 Does another failure stand behind this one in MERGE? — resolved-by probe: with the prototype all statements of P1 give the rows `db.Insert` and `db.Update` give
- U-4 Can the type of the getter differ from the type of the member access? — resolved-by probe: `DynamicColumnInfo.Equals` ignores the type, so a read as `long`, or as `int?`, finds the `int` column, and a read as `int` finds the `int?` column. All three fail with the same message over a table and over a collection, in a projection, in an anonymous type and in a filter (P3)
- U-5 Is the member of a path step declared by the type of the instance? — resolved-by scout: `MemberHelper.GetSqlPropertyMethodInfo` gives the `DynamicColumnInfo` the type of the expression under the converts, and `GetMemberAccessExpression` uses the declared one only when it equals the instance type
- U-6 Does the remote context use the same getters? — resolved-by scout: `LinqServiceSerializer.cs:829` calls `BuildRows` on the client; TO-1 to TO-5 run there too
- U-7 Is the store selected per configuration? — resolved-by scout: `EntityDescriptor.InitializeDynamicColumnsAccessors` orders the store attributes by configuration, so the getter must come from the descriptor of the query's mapping schema
- U-8 Is a column of a derived type found when it is read through the base type, `IQueryable<Base> q = derivedItems.AsQueryable(db)`? — resolved-by probe: with an inheritance mapping it is refused (D-3); without one the value is read and a converter declared for the derived type is not applied, for a regular column on `dcf7ee156e` too (L-2)
- U-9 Can `Parameterize().Except(...)` and `Inline().Except(...)` name a dynamic column? — resolved-by probe: yes, the mode of that column alone is changed (TO-9)

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Where the store is read

- **chosen:** in `EnumerableContext`, at each step of the path: a dynamic member is read by the getter of its column's `MemberAccessor`, any other member by a member access as before.
- **rejected:** passing the finished getter through `ParametersContext.ReplaceDynamicColumnGetters` — it knows declared columns only, so an undeclared one keeps throwing (separating input: TO-7), and it runs after the conversions are chosen. A working getter in `DynamicColumnInfo` — it has no mapping schema, and the store depends on it (U-7).
- **why this:** `db.Insert` reads through the same `MemberAccessor`, so the values agree by construction, the conversions after it are unchanged, and a NULL in the middle of the path keeps its meaning.
- **failure mode of the choice:** the getter runs once per row and column with the instance expression substituted into it. The expression is a cast of a local variable, so a user getter that mentions it twice costs nothing.

### D-2 — A column the mapping does not declare

- **chosen:** a `MemberAccessor` made for it from the entity's descriptor, so the value comes from the store.
- **rejected:** leaving the old exception — `Sql.Property` reads an undeclared column of a table, and the store has the value.
- **why this:** the two sources of a query answer alike.
- **failure mode of the choice:** a wrong name reads the default instead of failing. A declared column with a key missing from the store does the same. A pivot cell that no row has reads NULL over a collection of materialized pivot rows, on master it threw.

### D-3 — A column of another type of the hierarchy

- **chosen:** a dynamic member that its type does not declare is refused when the inheritance root has a column of this name and the type that owns the column is not the member's type or a base of it. Every step of the path is checked: `Sql.Property<int?>(x, "First").HasValue` asks for the path `First.HasValue`.
- **rejected:** D-2 for it. Measured on SQLite and DuckDB: an item of another type got the value from its store where a table gives NULL, a real property of the derived type read NULL instead of 5, and `UpdateWhenMatched()` without a setter lost the converter of the column. Checking only the last step and only the root's own descriptor — `HasValue`, `.Length`, a cast to a sibling type and a collection of an intermediate type passed it (measured). Reading the column of each type with its own converter — the same is missing for regular columns: `Merge()` and a bulk `Upsert` of such a collection fail on `dcf7ee156e` with `Member 'Code' not found in type 'RTph'`. One change should cover both.
- **why this:** master throws here, and a wrong value is worse than an error.
- **failure mode of the choice:** a TPH collection with a dynamic column in a derived type still cannot be the source of `Merge()` with an implicit update, nor of a bulk `Upsert`. `Sql.Property<int?>((First)x, "First")` works (TO-10). A hierarchy without an inheritance mapping is not seen: a real property of the derived type, read by name through the base type, gives NULL.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/EnumerableContext.cs:BuildNullPropagationGetter`, `:BuildValueGetter` — D-1, D-2: a new private method builds the access of one step; D-3: another one checks the step
- E-2 `Tests/Linq/Update/MergeTests.DynamicColumns.cs` — TO-1
- E-3 `Tests/Linq/Update/UpsertTests.Enumerable.cs` — TO-2, TO-3
- E-4 `Tests/Linq/Linq/EnumerableSourceTests.DynamicColumns.cs` — new part of the fixture: TO-4 to TO-11, TO-13, TO-14

## P7 Impact map (M/L)

- `EnumerableContext.cs:113`, `:218` — the only callers of `BuildValueGetter` and `BuildNullPropagationGetter`, searched over `Source` — covered by E-1
- `EnumerableBuilder.cs:95`, `:140` — the two producers of the context, plain and configured (`Parameterize`, `Inline`) — covered by E-1
- `SqlExpressionConvertVisitor.cs:97`, `SQLiteSqlBuilder.cs:258`, `BasicSqlBuilder.cs:2124`, `BasicSqlBuilder.Merge.cs:253`, `LinqServiceSerializer.cs:829` — every caller of `BuildRows`; they run the getters and do not look into them — covered by E-1
- `ParametersContext.cs:193` `ReplaceDynamicColumnGetters` — the same replacement for parameters, declared columns only — out-of-scope
- `ColumnDescriptor.cs:598`, `:663`, `:877` — `db.Insert` / `db.Update` / bulk copy read through `MemberAccessor` — out-of-scope
- `ExpressionBuildVisitor.cs:2835`, `UnpivotBuilder.cs:207` — make a dynamic member of `PivotCells`, which has a store; they reach the context for materialized pivot rows — covered by E-1
- `EnumerableContextDynamic.cs` and the row mapper — the array inside a query, P3 — deferred: separate cause, follow-up
- `EnumerableParameterizationConfig.cs:42` — compares member paths, reads no value; a selector that names a dynamic column was not reachable before, TO-9 — covered by E-1
- `OracleSqlExpressionConvertVisitor.cs:479`, `QueryElementVisitor.cs:1493` — carry the getters to another `SqlValuesTable`, do not run them — out-of-scope

## P8 Test obligations (M/L)

The value is read on the client before a provider sees it, so SQLite, direct and remote; DuckDB where the statement is a MERGE. Expected values are literals.

- TO-1 `Merge()` from a collection updates one row and inserts one: a value, a NULL, a missing key — providers: AllDuckDB — proof: red→green
- TO-2 bulk `Upsert` over a present and a missing row: `int`, `int?` and a converted column, each with a value, and with the key missing — providers: AllDuckDB — proof: red→green
- TO-3 single-row `Upsert` lowered to MERGE by a `Match` that is not the primary key — providers: AllDuckDB — proof: red→green
- TO-4 a projection and a filter over a collection: `int` and `int?`, with a value, a NULL and a missing key — providers: AllSQLite — proof: red→green
- TO-5 a whole entity read from a collection has the values in its store — providers: AllSQLite — proof: red→green
- TO-6 a column read through a nested member; NULL where the nested object is null — providers: AllSQLite — proof: red→green
- TO-7 an undeclared column — providers: AllSQLite — proof: red→green
- TO-8 a store behind `[DynamicColumnAccessor]` — providers: AllSQLite — proof: red→green
- TO-9 `Parameterize()` binds the value as a parameter; `Inline().Except(...)` binds only the dynamic column it names — providers: AllSQLite — proof: red→green
- TO-10 a TPH collection: the column of one derived type is NULL in the row of the other — providers: AllSQLite — proof: red→green
- TO-11 an entity without a store: the exception of `db.Insert` — providers: AllSQLite — proof: red→green
- TO-13 a null store, NULL and a `long` in the store of an `int` column: `NullReferenceException`, `NullReferenceException` and `InvalidCastException`, from the query and from `db.Insert` — providers: AllSQLite — proof: red→green
- TO-14 a column of another type in a filter: refused, for a plain comparison, for `HasValue`, through a cast to a sibling type and in a collection of a derived type; a column of the base type read through the derived one is read — providers: AllSQLite — proof: red→green, red with D-2 alone too
- TO-12 `MergeTests`, `UpsertTests`, `EnumerableSourceTests` and the dynamic-column fixtures: green, baselines unchanged against a master run — providers: SQLite.MS, DuckDB — proof: characterization

## P9 Verification gates

All rows describe `f6d3c27eb4`, 2026-12-25. Its four files are the tree that was measured over `dcf7ee156e`; G-01, G-02 and G-05 were repeated over `c6f6bb0e53` with the same numbers. The runs without the fix were made over `dcf7ee156e` only.

- G-01: pass — SQLite.MS 566 passed, 2 skipped, 0 failed; DuckDB 775 passed, 7 skipped, 0 failed (net11.0, direct and remote contexts in one process, the fixtures of TO-12 plus `DynamicStoreTests`, `EntityInsertTests`, `EntityUpdateTests`). Run on copies of the test build with `--test-progress`, not through `/test`, because the worktree has no `UserDataProviders.json`; `CreateDatabase` was in the filter. The same tests on the library of `dcf7ee156e`: 26 of 26 new SQLite cases and 6 of 6 new DuckDB cases fail, each with "Dynamic column getter is not to be called". `test-diff-sweep.ps1`: 0 chains, 11 narrowed sets without a line above, all in the new fixture, whose class comment gives the reason.
  - TO-1 `DynamicColumns_SourceCollection`, TO-2 `Enumerable_DynamicColumns`, TO-3 `Single_AsMerge_DynamicColumns`: red→green on DuckDB
  - TO-4 `DynamicColumn_Projection`, `DynamicColumn_Filter`, TO-5 `DynamicColumn_WholeEntity`, TO-6 `DynamicColumn_NestedMember`, TO-7 `DynamicColumn_NotDeclared`, TO-8 `DynamicColumn_StoreAccessor`, TO-9 `DynamicColumn_Parameterize`, `DynamicColumn_ParameterizeOneColumn`, TO-10 `DynamicColumn_DerivedType`, TO-11 `DynamicColumn_WithoutStore`, TO-13 `DynamicColumn_InvalidValue`: red→green on SQLite.MS
  - TO-14 `DynamicColumn_ColumnOfAnotherType`: red→green, and the only red test without D-3. `DynamicColumn_BaseTypeThroughDerived`: red→green, and the only red test when `IsColumnOfAnotherType` does not check the owner of the column
  - TO-12: see G-02
- G-02: pass — no existing baseline changed against a run of `dcf7ee156e`: 197 files on SQLite.MS and 341 on DuckDB are identical; 9 and 3 new files belong to the new tests
- G-03: n/a — no public member added or changed
- G-04: n/a — no public surface changed
- G-05: pass — `dotnet build Source/LinqToDB/LinqToDB.csproj -c Release -p:RunApiAnalyzersDuringBuild=true`, all frameworks, and `Tests/Linq/Tests.csproj -c Release` for net10.0, net462 and net11.0: 0 warnings, 0 errors
- G-06: pass — `style-sweep.ps1`: 4 files, 0 findings; `git diff --check` clean
- G-07: pass — nothing under `Tests/Tests.Playground` changed, nothing staged
- G-08: n/a — one query source, no AST, provider or translator interface changed
- G-09: pass — `code-reviewer`, two reads of the uncommitted tree over `dcf7ee156e`; covers: none. The first read led to D-3, the second to its present form: every step of the path, the columns of the root, the owner of the column. That last form was not read again; the inputs of both reads were probed on it.

## P10 Adjudicated (M/L)

- L-1 A query over a collection gives the converted value of a converted dynamic column and does not find it by the value of the property. Measured for a regular column on `dcf7ee156e` (P3): the defect is in how such a query reads any converted column. Follow-up: [#6783](https://github.com/linq2db/linq2db/issues/6783).
- L-2 A converter that is declared for a derived type is not applied when the query is typed by a base type without inheritance mapping (U-8). Measured on `dcf7ee156e` for a regular `List<int>` property that the base class declares: `No mapping exists from object type List<int>`. The same happens now to a dynamic column. A table applies the converter. For the same reason a real property of the derived type, read by name, gives NULL (D-3). Follow-up together with L-1.
- L-4 D-3: a TPH collection with a dynamic column in a derived type stays unsupported in `Merge()` with an implicit update and in a bulk `Upsert`, as it is for a regular column. Follow-up for both: [#5837](https://github.com/linq2db/linq2db/issues/5837).
- L-3 TO-1 to TO-3 run on DuckDB only. The fix changes where a value is read, not the `SqlValue` that is written. How the other providers write a collection as a MERGE source, NULLs included, is covered by the tests with `[MergeDataContextSource]` and a collection source, such as `MergeTests.Operations.Insert.cs:273`.

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

**Round 1 (2026-12-25, plan and prototype, `plan-critic` on fable) — weak**

No input found that gives a wrong value for a shape P1 to P3 claim. Objections:

1. The refusals of P3 have no obligation. — Changed: SC-4, TO-13, user-visible deltas.
2. lead: a converted column of a derived type read through the base type is not converted; over a table it is. — Probed, right. A regular column on `dcf7ee156e` does the same. Changed: U-8, P10 L-2. The probe also showed L-1, which the plan had described too narrowly. Changed: P3, P10 L-1.
3. U-4 generalises from one pair of types. — Probed `int` read as `int?` and `int?` read as `int`: both fail over a table with the same message. Changed: U-4.
4. A per-column `Except` with a dynamic column was not probed. — Probed, works. Changed: U-9, TO-9, P7.
5. TO-1 has a narrower provider set than its siblings. — Kept. Changed: P10 L-3, P7.
6. lead: the remote contexts were not measured. — G-01 runs them.
