# Work plan: feature-fix-fsharp-record-copy-setters — unchanged columns in constructor setters

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-27  ·  **Branch:** feature/fix-fsharp-record-copy-setters
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

A setter that builds the entity through its constructor has to pass every column: an F# copy-and-update expression `{ row with Price = 2 }`, or a C# positional record `new Product(row.Id, row.Name, 2)`. linq2db writes every argument to `SET`, so `[Id] = [t].[Id]` is there too.

Measured on 2026-12-25 with F# records:

- `Merge … UpdateWhenMatched(fun target source -> { target with Price = source.Price })`: SQL Server refuses with "Cannot update identity column 'Id'", Oracle with ORA-38104 (identity key and plain key). PostgreSQL 18 and Firebird 5 accept it and rewrite every column.
- `InsertOrUpdate(…, fun p -> { p with Cost = 5m })`: Oracle refuses with ORA-38104.
- `Update(fun p -> { p with Price = 2 })` over a `[<CLIMutable>]` record: every column incl. the identity is in `SET`; SQL Server refuses.
- A class with a constructor (the shape of a C# positional record), SQLite: `SET [Id] = [P].[Id], [Name] = [P].[Name], [Price] = 7`.

A plain `Update` over a normal F# record is handled today by `FSharpRewriteVisitor.RewriteUpdate` (#5627), which compares the argument with the lambda parameter only. Over a projection that is wrong, silently: `t.Select(fun a -> { a with Name = "zz" }).Update(fun r -> { r with Price = 5 })` writes only `Price` and loses `Name` (measured, SQLite). The same query over the constructor class writes both.

## P2 Success criteria

- SC-1 `UpdateWhenMatched` / `UpdateWhenMatchedThenDelete` / `UpdateWhenNotMatchedBySource` with a record copy don't assign the unchanged columns and change the right row  → TO-1, TO-2
- SC-2 `InsertOrUpdate` with a record copy: the same  → TO-3
- SC-3 `Update` and `UpdateWithOutput` with a copy of a `[<CLIMutable>]` record and of a C# positional record: the same  → TO-4, TO-5
- SC-4 An argument that reads anything but its own target column is still written: a projected value, another row of the same table, another column  → TO-6
- SC-5 A copy that changes nothing stays a valid statement and assigns no primary key, identity or read-only column while the table has another one; never a column that master's F# rewrite left out  → TO-7
- SC-6 The existing F# record tests stay green; a copy that changes nothing no longer assigns identity and skip-on-update columns (D-3), which is the only `SET` difference for F# `Update` over a table  → TO-8
- SC-7 A copy of an entity with members that have no column (`[NotColumn]`, an association) updates its columns through `Update` and `Merge`; a value for such a member that the setter does not read from the row it updates is refused, not dropped  → TO-9
- SC-8 `Update` over a join that builds the entity from one table's columns finds that table; from two tables of the updated type, or from grouped rows, it is refused  → TO-10

- SC-12 `Update` and `Merge` whose target is a CTE follow the same rules: a value projected over the CTE is written, unchanged columns are left out, and an update over a join that builds the entity from a CTE is refused  → TO-14 (A-4)
- SC-9 Comparing an argument leaves the value that is written alone: a projected value keeps its column's converter and type  → TO-11
- SC-10 An F# record whose fields differ in case only is updated and merged field by field  → TO-12
- SC-11 A member that is an object of several columns is unchanged when each of its columns is  → TO-13

## P3 Constraints & anti-goals

- `MemberInit` setters (`new Product { Id = p.Id }`) keep every assignment: there the user can leave a column out, so writing it is a choice.
- `Insert`, `MultiInsert`, `INSERT … SELECT`, output projections (`outputExpression`, `OUTPUT INTO`) keep every argument.
- No public API change. No change of the query-cache key.

**User-visible deltas vs master** (A-4)

- A C# setter with a constructor writes fewer columns (`Update`, `UpdateWithOutput`, `InsertOrUpdate`, `Merge`). A trigger that tests `UPDATE(column)` no longer sees the others, and MySQL / MariaDB stamp an `ON UPDATE CURRENT_TIMESTAMP` column that the setter only passes through, as they do for a `Set` chain.
- A copy that changes nothing assigns the columns that are neither a key nor an identity and may be updated (D-3). Statements that a database refused on master because of an identity, or on YDB because of a key, now run.
- A member without a column: a setter that passes the row's own value works; a value projected into it below the update is ignored.
- F# `Update` over a projection writes the projected value, which was lost. F# `Update` over `Skip` / `Take` runs on MySQL and MariaDB, which refuse the `Set` chain F# was rewritten to. Measured with the two C# forms, the `Set` chain and the setter; no F# test.
- F# records whose fields differ in case only: `InsertOrUpdate`, `Insert … select`, `Merge` and output projections use the field's position.
- `Update(setter)` over a join that builds the entity finds its table. With two tables of that type, a CTE over that type, or grouped rows it throws "Cannot find target table"; F# ran the first one and lost the value.

## P4 Unknowns

- U-1 Does the target column of a merge setter resolve to the same `SqlField` object on both sides (`TargetPropAccess.Id` vs `TargetContextRef.Id`)? — resolved-by probe (DuckDB): yes for `UpdateWhenMatched` with a list, table, `UsingTarget` and subquery source
- U-2 Can a setter over a projection reach the builder at all, i.e. is SC-4 real? — resolved-by probe: yes, see P1
- U-3 Does building an argument early to compare it leave joins or columns behind? — resolved-by probe (SQLite, DuckDB): no extra join or column for `Take`, `Distinct`, `Skip` below the update, a merge with a subquery source, a correlated subquery; the unused constant of the `Take` shape disappears from the derived table. Only a member read whose member is the parameter's own member is built
- U-4 What does `t.Member` look like in `UpdateWhenNotMatchedBySource`? — resolved-by reading: `PrepareSelfTargetLambda` replaces it with a `ContextRefExpression` over a private context, so no member read is left; `TableLikeQueryContext.IsSelfTargetMember` recognises it (E-9)
- U-5 Can a value read through a subquery resolve to the target's own field and still differ from it? — resolved-by probe: yes, `other.Select(o => r.Name).FirstOrDefault()` is NULL when no row matches. So D-2 requires the field's table to be in the `FROM` of every derived table on the way
- U-6 Which F# shapes that `RewriteUpdate` handled does the core not handle? — resolved-by probe, both arms: a `[<NotColumn>]` field, and an update over a join that builds the record (the `Set` chain finds its target table from the assigned member) → D-4, D-5. A record with a private representation fails on master as well, already in `Where`

## P5 Decisions

### D-1 — fix in the core setter parser, not in the F# rewrite

- **chosen:** `UpdateBuilder` drops an unchanged constructor argument after `ParseGenericConstructor`; `RewriteUpdate` is deleted
- **rejected:** extend `RewriteUpdate` to merge and `InsertOrUpdate` — these have no `Set` chain to rewrite to, a record has no settable members for a `MemberInit`, and a `SqlGenericConstructorExpression` in the raw tree would be compared by the query cache without its captured values being tracked
- **rejected:** drop primary key and identity columns from every setter — silently ignores a key the user does change
- **why this:** the failure is not about F#: a C# positional record fails the same way. Only the builder can tell a read of the target column from a projected value of the same name
- **failure mode of the choice:** SQL text of C# setters with constructors changes (fewer `SET` items); a false "unchanged" would lose an update silently, hence D-2

### D-2 — "unchanged" is decided on resolved SQL

- **chosen:** the argument is a read of the parameter's own member. It is unchanged when the target member and the argument build to the same `SqlField` instance, directly or through derived tables whose own `FROM` contains it (no set operators). A by-source merge has the target row only, so there `IsSelfTargetMember` is enough
- **rejected:** compare the argument with the lambda parameter — loses projected values (P1)
- **why this:** a second reference to the same table has its own `SqlField` instances, a projected value is another expression, a correlated subquery fails the `FROM` test (U-5)
- **failure mode of the choice:** a shape that resolves differently keeps today's behaviour, i.e. a redundant assignment, never a lost one

### D-3 — a copy that changes nothing

- **chosen:** keep the arguments of columns that may be assigned (no primary key, no identity, `IsUpdatable`); when none is left, those that are no key and no identity; then those that are no key; then every column, which leaves only members without a column out (A-4, before: the setter as written, which threw for such a member)
- **rejected:** drop them all — "Update query has no setters defined" / an empty `SET`
- **rejected:** all non-key columns, as `RewriteUpdate` did — SQL Server refuses an identity or rowversion column
- **failure mode of the choice:** a table with nothing but key, identity and read-only columns still fails on a database that refuses to assign them

### D-4 — members without a column

- **chosen:** an association, or a member that builds to no column, is left out when the argument reads it from the updated row itself. Each caller names that row: `sourceRef` for `Update(setter)`, the target path for `Update(target, setter)` and no row at all when the target is joined by its key, the target table for `InsertOrUpdate`, `TargetPropAccess` for the two matched merge operations; by-source uses `IsSelfTargetMember`
- **rejected:** leave out any argument for such a member — `{ target with Note = source.Note }` would lose the value silently
- **rejected:** keep them all — a constructor cannot leave them out, so such records could not be updated (they can be on master, F# only)
- **failure mode of the choice:** a value from elsewhere throws "could not be converted to SQL", as on master. A value projected below the update into such a member (`Select(a => new R(…, "note")).Update(r => new R(…, r.Note))`) is passed through and ignored: it has no column, F# on master does the same, and refusing it would break those queries

### D-5 — the target table of an update over a join

- **chosen:** when the sequence itself is no table, `Update(setter)` takes the one table of the updated type that the projected columns come from; with two such tables, or when a `GROUP BY` lies between, it stays "Cannot find target table"
- **rejected:** no lookup — F# `Update` over a join that rebuilds the record works on master through the `Set` chain, and would stop working
- **rejected:** the table of the first changed member, as the `Set` chain does — for `{ a with Name = b.Name }` over a self-join it depends on which field the setter changes
- **failure mode of the choice:** the refused shape ran on master and lost `Name` silently; now it is an error

### D-8 — a CTE as the target (A-4)

- **chosen:** a column of the target is a `SqlFieldBase`, so a `SqlCteTableField` is compared by instance like a `SqlField`, and the key, identity and read-only flags come from the table column behind it. A CTE column that the CTE computes has no flags, so only the last step of D-3 assigns it. In `FindProjectedTable` a CTE of the updated type refuses the update, alone or beside another table
- **rejected:** resolve a CTE column to its table column for the comparison as well — two references to one CTE would become equal, and the other row's value would be lost
- **rejected:** take the CTE as the target of an update over a join — of the databases tried, only SQL Server can update a CTE, and master refuses this shape on all of them. Tried in this round and taken back
- **rejected:** leave a CTE column that is read through a derived table out of the comparison — `Take` after a projection or a join, and a filter on a CTE over a CTE, then assign the identity again (measured on SQL Server 2022)
- **rejected:** a cycle guard in `GetTableField` — a CTE that reads only itself never finishes building on master either (SQL Server: no answer in 120 s, SQLite: stack overflow), so no test can reach the guard
- **failure mode of the choice:** a copy without changes over a CTE that has nothing but its key and computed columns assigns all of them, and SQL Server refuses it, as on master

### D-6 — how the argument is built for the comparison

- **chosen:** under the target column's descriptor and with the flags of `InitializeSetExpressions`. A derived table keeps the first translation of its column, so the early build is the one that is written
- **rejected:** build it without a descriptor (the first version) — a captured value projected through a derived table was stored without its converter
- **rejected:** roll the build back with `CreateSnapshot` — the column stays in the derived table, and `DISTINCT` keeps it
- **failure mode of the choice:** a setter build that starts to use another flag has to change here too

### D-7 — constructor parameter to member

- **chosen:** `ParseSetterConstructor` passes the parsed constructor through the entity binding interceptor, as `ExpressionBuilder.Project` does; both `ParseSetter` and E-1 use it
- **rejected:** only in E-1 — `InsertOrUpdate`, `Insert … select` and `InsertWhenNotMatched` assigned one column twice or the wrong one on master, for the same reason
- **failure mode of the choice:** `Insert(fun () -> …)` builds its record in a `SelectContext` before it reaches the parser and stays wrong, as on master (P10)

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/UpdateBuilder.cs:ParseUpdateSetter` — new: `ParseSetter` for a statement that updates the row its setter reads, without the unchanged constructor arguments (D-2, D-3)
- E-2 `Source/LinqToDB/Internal/Linq/Builder/UpdateBuilder.cs:BuildMethodCall` — `QueryableSetter` and `QueryableTarget` use E-1
- E-3 `Source/LinqToDB/Internal/Linq/Builder/InsertOrUpdateBuilder.cs:BuildMethodCall` — the update setter uses E-1
- E-4 `Source/LinqToDB/Internal/Linq/Builder/MergeBuilder.UpdateWhenMatched.cs`, `MergeBuilder.UpdateWhenMatchedThenDelete.cs`, `MergeBuilder.UpdateWhenNotMatchedBySource.cs` — use E-1
- E-5 `Source/LinqToDB.FSharp/FSharpQueryExpressionInterceptor.fs:RewriteUpdate` — deleted with its two call sites and the mapping schema parameter of the visitor
- E-6 `Tests/FSharp/UpdateTest.fs`, `Tests/Linq/Linq/FSharpTests.cs` — F# tests of SC-1 … SC-5
- E-7 `Tests/Linq/Update/ConstructorSetterTests.cs` — new fixture, C# positional records: one subject across `Update`, `InsertOrUpdate` and `Merge`
- E-8 `Source/LinqToDB/Internal/Linq/Builder/UpdateBuilder.cs:FindProjectedTable` — new, used by the `QueryableSetter` case (D-5)
- E-10 `Source/LinqToDB/Internal/Linq/Builder/UpdateBuilder.cs:ParseSetterConstructor` — new, used by `ParseSetter` and E-1 (D-7)
- E-9 `Source/LinqToDB/Internal/Linq/Builder/TableLikeQueryContext.cs:IsSelfTargetMember` — new
- E-11 `Source/LinqToDB/Internal/Linq/Builder/UpdateBuilder.cs:GetTableField` — new; `IsUnchanged`, `ReadsTarget`, `ReadsField`, `RemoveUnchangedParameters` and E-8 know CTE columns (D-8, A-4)

## P7 Impact map

Searched `ParseSetter(` across `Source/LinqToDB` (19 call sites):

- `UpdateBuilder.cs:145`, `:238` — `Update` / `UpdateWithOutput` / `UpdateWithOutputInto`, own row and separate target — covered by E-2
- `InsertOrUpdateBuilder.cs:46` — covered by E-3; `:38` (insert values), `:97` (keys) — out-of-scope, every value is needed
- `MergeBuilder.UpdateWhenMatched.cs:42`, `…ThenDelete.cs:45`, `UpdateWhenNotMatchedBySource.cs:35` — covered by E-4
- `MergeBuilder.InsertWhenNotMatched.cs:52`, `InsertBuilder.cs` (6), `MultiInsertBuilder.cs:112` — inserts — out-of-scope
- `DeleteBuilder.cs:95/194`, `UpdateBuilder.cs:295/882`, `InsertBuilder.cs:247/375`, `MergeBuilder.cs:102`, `MergeBuilder.MergeContext.cs:86` — output projections — out-of-scope
- `EntitySetterBuilder.cs`, `EntityUpdateBuilder.cs:87` (upsert and entity update) — build `SqlGenericConstructorExpression` with assignments and no constructor parameters, so E-1 leaves them alone — out-of-scope
- `ConcurrencyExtensions.cs:84` — a `Set` chain — out-of-scope
- `FSharpEntityBindingInterceptor.isRecord` / `TryMapMembersToConstructor` — `RewriteUpdate` was one of two users; the interceptor itself still uses both — covered by E-5
- Constructor parameter → member for F# records without `TryMapMembersToConstructor`: `SqlGenericConstructorExpression.FindMember` (name, case-insensitive, same type), the way `Insert` of a record already works (`InsertRecordFromSetterLambda`); `static let` members don't shift it (TO-8) — covered by E-1
- Fields `RewriteUpdate` dropped without looking at them: `[<NotColumn>]` — covered by D-4; association — covered by D-4; private representation — fails on master too, before the setter — out-of-scope
- Shapes where the `Set` chain found a target table and the setter path does not: `join … select <new record>` (D-5); `join … select a` resolves to the table on both paths (TO-10) — covered by E-8
- `CompiledQuery`, query cache: the decision reads mapping and the built SQL only, no value; a captured price is read again on every execution (probed) — out-of-scope
- Remote context: the statement is built on the client by the same code (TO-1 … TO-6 with `includeLinqService`) — covered by E-1
- Open branch `feature/fix-fsharp-captured-query-record` edits `ProcessExpression` in the same F# file: a one-line conflict with E-5 for whichever lands second — out-of-scope
- `ParseSetter` with a constructor parsed through the interceptor (D-7): the insert, output and merge-insert callers above get the positional map for F# records; without an interceptor, or for any other type, `ConvertConstructorExpression` returns its input — covered by E-10
- `SubQueryContext` and `TableLikeQueryContext` keep the first translation of a member per context (`ExpressionBuildVisitor.MakeWithCache`, no descriptor in the key), so E-1 builds what `InitializeSetExpressions` would (D-6) — covered by E-1
- (A-4) Searched `SqlCteTableField`, `GetUnderlyingField(` and `GetTableOrCteContext(` in `Source/LinqToDB`: a CTE column is a `SqlFieldBase` and no `SqlField`, so `GetUnderlyingField` returns null for it, and `GetTableOrCteContext(builder, path)` finds nothing for a member of a CTE. The three helpers of D-2 and E-8 relied on both — covered by E-11
- (A-4) SQL Server is the only database that updates a table through a CTE (`UpdateWithOutputTests.UpdateOverCteWithMultiTableQuery`, `MergeTests.IQueryableSource.cs:51`); the refusal in E-8 is decided while the query is built, the same on every provider — covered by E-11
- `docs/samples` of #6809 has no F# version of its merge sample because of this defect — deferred: restored there once this lands

## P8 Test obligations

- TO-1 F# `Merge().UpdateWhenMatched` with an identity key: row changed, `SET` has only the changed column; and `UpdateWhenMatchedThenDelete`, `UpdateWhenNotMatchedBySource` — providers: every merge provider, the two others where supported — proof: red→green (SQL Server, Oracle)
- TO-2 C# positional record: `UpdateWhenMatched((t, s) => new R(t.Id, t.Name, s.Price))` — providers: every merge provider — proof: red→green (SQL Server, Oracle)
- TO-3 F# and C# `InsertOrUpdate` with a copy, plain key — providers: all — proof: red→green (Oracle; `SET` text on SQLite)
- TO-4 F# `Update` of a `[<CLIMutable>]` record with an identity key — providers: all that update — proof: red→green (SQL Server; `SET` text on SQLite)
- TO-5 C# `Update` and `UpdateWithOutput` of a positional record with an identity key — providers: all that update / with output — proof: red→green (SQL Server; `SET` text on SQLite)
- TO-6 `Select(a => new R(a.Id, "zz", a.Price)).Update(r => new R(r.Id, r.Name, 5))` writes both columns, C# and F#; a self-join that passes the other row's column writes it; `new R(r.Id, r.Other, …)` with swapped columns writes them — providers: SQLite, SQL Server, PostgreSQL — proof: red→green for F# over a projection, control for the rest (mutations: compare by the lambda parameter only; by member name only; without the `FROM` test of U-5)
- TO-7 a copy that changes nothing: `Update`, `InsertOrUpdate`, `Merge` keep the key out of `SET` and the row as it was — providers: SQLite, SQL Server, Oracle, YDB (`Update`) — proof: red→green for merge and `InsertOrUpdate`, characterization for `Update`
- TO-8 the existing `FSharpTests.UpdateRecordCopy*`, `UpdateNoOpRecordCopy*`, `UpdateWithStaticLet` stay green without `RewriteUpdate` — providers: SQLite, YDB — proof: characterization

- TO-9 a record with a `[NotColumn]` member and an association: `Update` sets its columns (F#, C#); a merge that passes the source's value for the `[NotColumn]` member throws (C#) — providers: SQLite, SQL Server — proof: red→green for C#, characterization for F#, control for the merge (mutation: drop without the row test)
- TO-10 `Update` over a join that builds the entity from one table, with a changed column: both columns are written to the right row (F#, C#); from two tables of the type it throws — providers: SQLite, SQL Server, PostgreSQL — proof: red→green

- TO-11 a captured value projected through a derived table into a column with a converter: `Update` and `Merge`, two values in a row — providers: SQLite, SQL Server, PostgreSQL; every merge provider — proof: control (green on master), mutation: no descriptor
- TO-12 `Update` of each of three fields that differ in case only, and a merge that updates one and inserts a row — providers: all; every merge provider — proof: red→green for the merge, characterization for `Update`, mutation: no positional map
- TO-13 a record in a record: a change beside it leaves its columns out, a copy that changes nothing keeps them, a merge takes the inner record of another row; a value projected below the update into an inner field is written (`UpdateKeepsProjectedNestedValue`) — providers: all; every merge provider — proof: characterization, two mutations
- TO-14 a CTE as the target: a projected value is written; identity and a computed column stay out of a copy without changes; swapped columns; the other row of the same CTE; a CTE over a CTE; a merge into a CTE; the first rows of a projected or joined CTE; a CTE joined with its own table, in both orders, or with a table of another class is refused (A-4) — providers: SQL Server 2008+, the refusal on SQLite — proof: red→green against the reviewed head `50d8e023c`, control for swapped columns, the other row and the nested CTE
- TO-15 a constructor with an initializer part; the first rows of an ordered query; a key-only table with a member without a column (A-4) — providers: all, all that update an identity table, SQLite — proof: control, control, red→green against the reviewed head

## P9 Verification gates

- G-01: pass, 2026-12-27, on `c6f6bb0e5` plus the diff (459 cases, 186 red on master, 22 mutations, each caught), and again 2027-01-02 for A-4 on `50d8e023c` plus the diff of A-4. TO-1 — `MergeRecordCopy`, `MergeBySourceRecordCopy`, `MergeThenDeleteSetsOnlyChangedColumn`, `MergeBySourceSetsOnlyChangedColumn`, `MergeBySourceLeavesIdentityOut`; TO-2 — `MergeSetsOnlyChangedColumn`, `MergeLeavesIdentityOut`; TO-3 — `InsertOrUpdateRecordCopy`, `InsertOrUpdateSetsOnlyChangedColumn`; TO-4 — `UpdateMutableRecordCopy`; TO-5 — `UpdateSetsOnlyChangedColumn`, `UpdateLeavesIdentityOut`, `UpdateWithOutputSetsOnlyChangedColumn`; TO-6 — `UpdateKeepsProjectedValue`, `UpdateRecordCopyOverProjection`, `UpdateKeepsValueOfOtherRow`, `UpdateKeepsSwappedColumns`, `UpdateKeepsOwnColumnReadThroughSubquery`; TO-7 — `UpdateWithoutChangesLeavesKeyOut`, `UpdateWithoutChangesPrefersColumnThatIsNoKey`, `UpdateWithoutChangesPrefersIdentityToKey`, and the arm without changes of the TO-2 and TO-3 tests; TO-8 — `UpdateRecordCopy*`, `UpdateNoOpRecordCopy*`, `UpdateWithStaticLet`; TO-9 — `UpdateLeavesOutMemberWithoutColumn`, `UpdateLeavesOutAssociation`, `UpdateRefusesOtherValueWithoutColumn`, `MergeRefusesSourceValueWithoutColumn`, `MergeLeavesOutMemberWithoutColumn`; TO-10 — `UpdateKeepsValueProjectedOverJoin`, `UpdateRecordCopyOverJoin`, `UpdateRefusesProjectionOfTwoTargets`, `UpdateRefusesGroupedRows`; TO-11 — `UpdateConvertsProjectedValue`, `MergeConvertsProjectedValue`; TO-12 — `UpdateFieldsThatDifferInCase`, `MergeFieldsThatDifferInCase`, `InsertOrUpdateFieldsThatDifferInCase`, `InsertFromQueryFieldsThatDifferInCase`; TO-13 — `UpdateRecordInRecord`, `MergeRecordInRecordOfOtherRow`, `UpdateKeepsProjectedNestedValue`; TO-14 — `UpdateOfCteLeavesIdentityOut`, `UpdateOfCteKeepsProjectedValue`, `UpdateOfCteLeavesComputedColumnOut`, `UpdateOfCteKeepsSwappedColumns`, `UpdateOfCteKeepsValueOfOtherRow`, `UpdateOfNestedCteSetsChangedColumn`, `UpdateOfFirstCteRowsLeavesIdentityOut`, `MergeIntoCteLeavesIdentityOut`, `UpdateRefusesProjectionOfJoinedCte`, `UpdateRefusesProjectionOfCteJoinedWithOtherClass`; TO-15 — `UpdateKeepsInitializedMember`, `UpdateOfFirstRowsLeavesIdentityOut`, `UpdateWithoutChangesAssignsKeyOfKeyOnlyTable`.
  - Runs for A-4, direct and remote, green. On the final tree: SQLite, DuckDB, SQL CE and Access 298 / 298; SQL Server 2017 and 2025 with the existing tests that update through a CTE 300 / 300. On the same product code, with two tests less: SQL Server 2019, PostgreSQL 10 and 17, Firebird 3, YDB, MySQL 5.7 and 8, MariaDB, Oracle 11 and 19, DB2, Informix, SAP HANA, Sybase, ClickHouse. `UpdateKeepsSwappedColumns` is gated on MySQL and MariaDB (#6972). `test-diff-sweep.ps1` at `059b40ee2`: chains 3 (F#, in the style of the file), narrowedSets 34, each with a reason, every other count 0 (named in A-4). Mutations: A-4.
- G-02: pass for the run on `3a9aeb5b3` — CI baselines linq2db.baselines#2482: 2,039 files added, none changed or deleted. The `test-all` run on `059b40ee2` (GitHub 53266564962, Azure 28395) is pending.
- G-03: n/a — no public member added or changed
- G-04: n/a — no public member added or changed
- G-05: pass — Release build of `Tests/Linq` (net10.0) without compiler or analyzer warnings, 2027-01-02, on the A-4 tree
- G-06: pass — `style-sweep.ps1` on the A-4 tree: 1 finding, the attribute of a positional record parameter, nothing to align with; the CI layout check exits 0
- G-07: pass — nothing under `Tests/Tests.Playground` changed
- G-08: n/a
- G-09: pass — independent read of the diff, 2026-12-26: two defects, fixed in A-3. `code-reviewer` on `50d8e023c`, 2027-01-02, answered in A-4; adversarial read (plan-critic, `fable`) of the A-4 product code on `50d8e023c` plus the diff, 2027-01-02: no wrong write (P12 round 4). `Source/` at `059b40ee2` is identical to the tree that was read; two tests added after the read (`UpdateOfFirstCteRowsLeavesIdentityOut`, `UpdateRefusesProjectionOfCteJoinedWithOtherClass`) are backed by M1 and M4. covers: A-1..A-4
- G-10: pass — the PR text was read against `059b40ee2`, P3 and P10, 2027-01-02

## P10 Adjudicated

- A merge whose setter copies the *source* row (`fun target source -> { source with … }`) still assigns the key: it asks for the source's values, and they are not known to be equal for a custom match condition.
- C# `Update(row => new R(…))` with unchanged columns gets a shorter `SET` list. Triggers that test `UPDATE(column)`, and `ON UPDATE` rules, no longer see the untouched columns; F# `Update` has worked this way since #5627.
- `InsertOrUpdate` of an entity with a member without a column still throws, the same on master (run on SQLite, `71ca1d00a` and this branch: "The LINQ expression 'x.Note' could not be converted to SQL"): the insert setter cannot assign that member. Not part of SC-7.
- `Update` over a self-join that projects the other row's column (D-5) throws where F# lost the value on master. The `Set` chain, and `Update(target, setter)` with the record spelled out, update that shape (probed, SQLite and DuckDB). `Update(target, fun x -> { x.row with … })` throws "Specified method is not supported" on master as well (not investigated).

- L-1 (A-4) A merge that changes nothing and whose match condition reads a non-key column assigns that column, and Oracle refuses it (ORA-38104), the same as master (measured on Oracle 19). Leaving the operation out would change the number of affected rows.
- L-2 (A-4) The Sybase `UPDATE` leaves its target out of `FROM` when the join reads the same table through another class; a `Set` chain fails the same way on master (measured on Sybase ASE). The two tests with that shape leave Sybase out.
- L-3 (A-4) A constructor parameter whose type or name differs from its member (`int?` for an `int` member) is ignored without an error, in `Update` and `Insert`, the same on master (measured on SQLite). Needs an issue of its own.
- L-4 (A-4) MySQL and MariaDB assign from left to right, so a setter that swaps two columns writes one value twice, the same on master: [#6972](https://github.com/linq2db/linq2db/issues/6972), gated in `UpdateKeepsSwappedColumns`.
- Not fixed here, wrong on master as well (probed, SQLite): `Insert(fun () -> …)` of an F# record whose fields differ in case only ([#6845](https://github.com/linq2db/linq2db/issues/6845)); and a value for an inner record that is written with its constructor, which has a pull request of its own.
- `FindProjectedTable` over the other operators that collapse rows (critic round 3, probed on SQLite and DuckDB): `Concat` and `Take` over a join are refused; `Distinct` is accepted and joins the derived table by key; a projection that replaces the key itself runs into the key constraint, as it does without a join on master.

## P11 Amendments

- A-1 (critic round 1 and the two-arm probe) — SC-6 narrowed, SC-7 and SC-8 added; U-1 … U-6 answered; D-2 states the row and the derived-table rule; D-4 and D-5 new; E-7 is a fixture of its own, E-8 and E-9 new; TO-6 has three mutations, TO-9 and TO-10 new.
- A-2 (critic round 2) — D-3 has tiers; D-4 names the row per overload and states what happens to a projected value without a column; D-5 refuses grouped rows; SC-5, SC-7, SC-8 worded accordingly; P10 has the `InsertOrUpdate` limit and the spelling for a self-join. TO-7, TO-9 and TO-10 gained a test for every clause that had none: a table whose only free column is skip-on-update, another member of the row, a source association, each `Update(target, setter)` overload, a column of a joined table of another type, a joined group. 14 mutations, `.build/.agents/mutations.json`.

- A-3 (independent read of the diff and critic round 3) — two wrong writes found and fixed: D-6 (value converter lost) and D-7 (fields that differ in case); SC-11 restores what F# `Update` did for a nested record. SC-9 … SC-11, TO-11 … TO-13 and E-10 are new. Tests for the clauses round 3 found bare: the third tier of D-3, a merge that keeps the row's own `[NotColumn]` member or association (matched, by source, then delete), a projected value without a column, an `ITable` target found in a projection. 22 mutations, one of them on Oracle.
- A-4 (2027-01-02, review round 1 on `50d8e023c`, which merged master into the branch without conflicts) — two wrong writes found and fixed. Over a CTE, a value projected below the update was lost, because a CTE column is no `SqlField` and counted as a member without a column. A CTE joined with its own table was not counted as a second target, so the other table was updated and its key overwritten. New: SC-12, D-8, E-11, TO-14, TO-15, L-1 … L-4, the list of user-visible changes in P3. D-3's last step keeps every column instead of the setter as written.
  - Provider sets: the sets of TO-1 … TO-13 were reviewed. Tests that check rows run on every database that can run the statement, each exclusion measured. Tests that check only a `SET` list or a refusal made while the query is built stay on one or two databases and say so; the three merge tests of TO-9 are among them. The statement with an identity assigned to itself is refused on master by SQL Server, DB2, Informix, Sybase, YDB, SQL CE and Access, not by SQL Server alone. TO-1, TO-3 and TO-7 check the `SET` list in every arm.
  - class: every use of `SqlField` as "the target's column" on the path of E-1 and E-8 (`GetUnderlyingField`, `is SqlField`, `GetTableOrCteContext`): five places in `UpdateBuilder.cs` (`IsUnchanged`, `ReadsTarget`, `ReadsField` twice, `FindProjectedTable`), all changed. Its other five calls of `GetTableOrCteContext` take a whole row or belong to the `Set` chain and stay. `TableLikeQueryContext` and `InsertOrUpdateBuilder` have none.
  - re-derives: SC-4, SC-8, D-3, D-5, P3, P7 (A-4 rows), P8 TO-6, TO-7, TO-10, TO-14, TO-15. The statement of critic round 2 that a CTE in a join stays refused was true for the probed shape only.
  - conventions: *Test layout* and *A narrowed provider set is a claim* (`testing.md`) read; `test-diff-sweep.ps1` on the A-4 working tree: chains 3 (F#, in the style of the file), narrowedSets 34, each with a reason; nestedChains 0, narrowedWithoutReason 0, issueCitedExclusions 0, issueCitedValues 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0.
  - implemented in `059b40ee2`.
  - mutations: M1 … M5 red, none survived, on SQLite and SQL Server 2019. Unmutated 56 / 56 and 62 / 62: M1, the CTE step of `ReadsField` removed: `UpdateOfFirstCteRowsLeavesIdentityOut` fails, 4 cases. M2, `GetTableField` returns null: 13 cases fail in `MergeIntoCteLeavesIdentityOut`, `UpdateOfCteLeavesIdentityOut`, `UpdateOfCteLeavesComputedColumnOut`, `UpdateOfNestedCteSetsChangedColumn`, `UpdateWithoutChangesLeavesKeyOut`, `UpdateWithoutChangesPrefersColumnThatIsNoKey` and `UpdateWithoutChangesPrefersIdentityToKey`. M3, a column without flags counts as one that may be assigned: `UpdateOfCteLeavesComputedColumnOut` fails, 2 cases. M4, the refusal of a CTE in `FindProjectedTable` removed: `UpdateRefusesProjectionOfCteJoinedWithOtherClass` fails, 2 cases. M5, the last step of D-3 returns the setter as written: `UpdateWithoutChangesAssignsKeyOfKeyOnlyTable` fails, 2 cases.

## P12 Critic verdict
**Current verdict: weak** (round 5), all objections answered in A-4

**Round 1 (2026-12-25, `fable`, whole plan) — refuted**

Objections: by-source merges go through `PrepareSelfTargetLambda`, so no own-member read is recognisable (U-4, E-9); D-2 didn't say which expression is the row (D-4); a correlated subquery can return the target's own column as NULL (U-5); deleting `RewriteUpdate` loses its drop of members without a column (D-4); D-3 contradicted SC-6 (narrowed); U-3 had no evidence (probed); TO-6 lacked mutations (added). All answered in A-1.

**Round 2 (2026-12-25, `fable`, A-1) — refuted**

Narrowly. D-3's fallback assigned a key that master left out (tiers); D-4's row was wrong for `Update(target, setter)` (named per overload); `FindProjectedTable` accepted a grouped query and sent invalid SQL (probed on SQLite and DuckDB, refused now); a CTE in a join stays refused as on master (probed). D-2 held. Answered in A-2; runs on SQL Server, Oracle and the mutations are G-01.

**Round 3 (2026-12-26, `fable`, A-2 and its implementation) — weak**

No lost update and no unstated new error. Open objections were missing tests (third tier of D-3, the merge arm of SC-7, D-4's projected value, an `ITable` target) and one unprobed class, the operators besides `GROUP BY` that collapse rows. The tests are added and the class is probed (P10), both in A-3. The independent read of the diff attacked the same code and found the two defects that A-3 fixes, so A-3's D-6 and D-7 rest on their probes, tests and mutations; no critic has read them.

**Round 4 (2027-01-02, `fable`, D-6, D-7 and the code of A-4 before its commit) — holds**

A read of the code without conclusions from the author. No lost update and no write to the wrong table. D-6 and D-7 hold, with no shape found that worked on master and changes. Objections and what became of them:

- `GetTableField` has no cycle guard: probed on SQL Server and SQLite, a CTE that reads only itself never finishes building on master either (D-8, rejected alternative).
- The last step of D-3 assigns computed CTE columns too: the same on master, stated as D-8's failure mode.
- No test for a CTE over a CTE, for swapped columns or for the other row of a CTE: probed on SQL Server, all right, and added (TO-14). A recursive CTE as the target is refused by SQL Server itself (measured).
- D-6, not traced: a member of several columns read through an association, and the order of constructor arguments and initializers. The second has a test (TO-15, `UpdateKeepsInitializedMember`).

**Round 5 (2027-01-02, `fable`, the text of A-4, its tests and a simplification tried on the way) — weak**

No wrong write and no unstated new error in the committed code. Objections and what became of them:

- The refusal of a joined CTE had no test that only it decides, and the derived-table step of `ReadsField` had none at all: both mutations stayed green. Dropping the two was tried. A wider probe showed that three shapes need the step, and the joined CTE can be updated on SQL Server only, so both are back as round 4 read them, each with its test (`UpdateRefusesProjectionOfCteJoinedWithOtherClass`, `UpdateOfFirstCteRowsLeavesIdentityOut`).
- "Every database that can run the statement" was too much: A-4 now says which tests stay narrow. The reason at `UpdateWithoutChangesPrefersIdentityToKey` named the wrong database and is corrected.
- Round 4 left two D-6 points open. Probed on SQLite and DuckDB against master: a member of several columns read through an association is refused on both builds, directly, projected and through a derived table; a constructor with an initializer over a derived table, with a converter, writes the right row on both.
- D-8 and the P3 list are worded as the code behaves. L-2 is #6992; L-3 gets an issue of its own, drafted in this round.
- L-1: leaving the column of a match condition out of the copy that changes nothing was not considered. It needs the condition inside the setter parser and helps one database in a statement that changes nothing, so it stays a limit. `InsertOrUpdate` with a key selector over a non-key column was not measured.
