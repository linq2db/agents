# Work plan: issue-read-explicit-member-key — read the key and identity of an explicit interface member

**Tier:** M  ·  **Status:** implementing  ·  **Approved-at:** 2026-12-25, by the task (prove the cause, fix it if the risk allows); the user approved the commit and the PR after the result, and has not read the plan  ·  **Branch:** issue/read-explicit-member-key (commit f501b0a59d)
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`[PrimaryKey]` and `[Identity]` on an explicit interface implementation are ignored without an error. The constructor of `ColumnDescriptor` reads each of them only when `MemberName` has no dot (`Source/LinqToDB/Mapping/ColumnDescriptor.cs:95` identity, `:114` key). The test is meant for nested columns (`Details.Version`), but the CLR name of an explicit implementation is `Namespace.IVer.Version`, so it has dots too. `[Column("Id", IsPrimaryKey = true)]` on the same member works, because that value is read before the test.

Measured on `origin/master` dcf7ee156e, SQLite (Microsoft) and DuckDB, scratch probe `.build/.agents/keyprobe` in this worktree (`out-master.txt`). Five failure modes, the same on both providers:

1. **The key is missing.** `interface IVer { int Version { get; set; } }`, `class Row : IVer { [PrimaryKey] [Column("Id")] int IVer.Version { get; set; } [Column] public string Name { get; set; } }`. `db.Update(row)` throws `There are no fields to update in the type 'Row'. No PK is defined or all fields are keys`; `InsertOrReplace`, `Upsert`, the entity `Update` builder, `UpdateOptimistic` and `Merge().OnTargetKey()` throw their own no-key errors. `CreateTable` writes no `PRIMARY KEY`.
2. **Half of a composite key is used, and rows are lost.** With `[PrimaryKey(0)] public int Id` and `[PrimaryKey(1)] [Column("Tenant")] int IVer.Version`, over rows (1,10) (1,20) (2,10): `db.Delete` of (1,10) runs `DELETE FROM [Pair] WHERE [Id] = @Id` and removes **two** rows; the same model with an ordinary `Tenant` removes one. `db.Update` of (1,10) targets both rows too, and only the table's own constraint stops it.
3. **A query returns too few rows.** `from a in t from b in t.LeftJoin(b => b.Id == a.Id) select a.Name` over the same rows gives 3 rows instead of 5: `Id` alone is taken for a unique key, and the join is removed. Entity comparison `a == b` compares `Id` only and gives 5 pairs instead of 3.
4. **The identity is sent.** `[PrimaryKey, Identity] [Column("Id")] int IVer.Version`: `Insert` writes `[Id] = @IVer_Version`, so two inserts with an unset id store 0 twice; `CreateTable` writes a plain `INTEGER` column.

5. **A set-based statement changes too many rows.** `t.Where(…).OrderBy(…).Take(1).Set(x => x.Name, "!").Update()` over the composite key joins the limited rows back to the table by the key; with half of it, one selected row updates **two** (found by the critic, then measured on both providers).

All five are the same for a member inherited from a base class.

## P2 Success criteria

- SC-1 `ColumnDescriptor` of an explicit interface implementation reports `[PrimaryKey]` with its order and `[Identity]` with `SkipOnInsert` and `SkipOnUpdate`, on the entity's own member and on one inherited from a base class. → TO-1
- SC-2 With a single explicit key, `db.Update` changes and `db.Delete` removes the one row with that key, whatever its other columns hold (own and inherited). → TO-2, TO-10
- SC-3 With a composite key of an ordinary and an explicit member, `db.Delete` and `db.Update` touch only the row whose whole key matches (own and inherited). → TO-3, TO-4
- SC-4 A `LEFT JOIN` on one part of that composite key is not removed as a join on a unique key. → TO-5
- SC-5 An explicit identity column is not sent by `Insert`, and `InsertWithInt32Identity` returns the id under which the row is stored (own and inherited). → TO-6
- SC-6 A nested column keeps ignoring `[PrimaryKey]` and `[Identity]` of the nested class's member, whether the column is declared on the type or on the member that holds the object. (Attributes on the holder are never read: the lookup asks for the last member of the path, `MemberAccessor.cs:51`.) → TO-7
- SC-7 A dynamic column keeps its key and identity, and one with a `[Column]` attribute (`HasColumnName`) whose name has a dot gets them as well. → TO-8
- SC-9 A set-based update that joins its rows back by the key uses the whole composite key. → TO-11
- SC-8 No existing test changes its result or its SQL. → TO-9

## P3 Constraints & anti-goals (M/L)

- No new public API: `ColumnDescriptor` and `MemberAccessor` are public, so the new test is a local variable, not a property.
- Nested columns keep master's behaviour. Whether `[PrimaryKey]` on a nested member should mean anything is a separate question.
- `EntityDescriptor.cs:529` (a member without `[Column]` whose name has a dot is not a column) and `:577` (a type-level `[Column("Id", "Ns.IVer.Version")]` is read as a path) are not changed, see P10 L-1 and L-2.
- `[Column(IsPrimaryKey = …)]` / `[Column(IsIdentity = …)]` keep winning over the separate attributes: those branches are not touched, so there is no obligation for them.
- No change in the worktree of the branch `issue/map-entity-selectors-to-members`; this branch stands on `origin/master` alone.

**Known limits**

- `Merge()` and `Upsert` for a key that is **inherited** as an explicit member still throw `Member 'Int32 IVer.Version' not found in type '…'`, as they do on master with `[Column(IsPrimaryKey = true)]`. The other branch fixes that (its commit 6f7daa2ad6, `FindMember` in `ColumnDescriptorExtensions`). Without this change `Upsert` already throws the same message, and `Merge` throws its no-key error when the explicit member is the whole key.
- **`Merge().OnTargetKey()` with `DeleteWhenMatched()` or `UpdateWhenMatched(setter)` over an inherited explicit member that is a *part* of the key runs on master and throws the message above after this change** (found by the diff read, then measured on DuckDB). Master matches on the other part of the key: it deletes or updates two rows of the probe instead of one, and is right only when that part alone is unique. With the other branch's lookup and this change together the statement runs and matches on the whole key (`out-combo.txt`, no `not found in type` left in the grid). So this change should be merged after `issue/map-entity-selectors-to-members`, or with it.
- **An OData `DataService` (.NET Framework) whose context has a table with its only key on an explicit member lists that table now, and `$metadata` answers 500** (`Unable to find property 'Ns.IVer.Version' on type …`); on master the table was left out and `$metadata` worked. Queries of other sets do not change. The defect is older than this change: on master `$metadata` fails the same way for a table with an ordinary key and any explicit column, and for `[Column(IsPrimaryKey = true)]` (measured with an in-process `IDataServiceHost`). See L-4.
- A keyed dynamic column with a dot in its name gains `Update`, `Delete` and `InsertOrReplace`; the entity `Update` builder, `UpdateOptimistic` and `Merge` keep throwing for it, as they do for a dynamic column without a dot (`Dyn ab` in the probe).

**User-visible deltas vs master**, only for a column that is an explicit interface implementation, or a dynamic column with a dot in its name, and that carries `[PrimaryKey]` or `[Identity]` without `IsPrimaryKey` / `IsIdentity` in `[Column]`:

- `Update`, `InsertOrReplace`, `Upsert`, the entity `Update` builder, `UpdateOptimistic` and `Merge().OnTargetKey()` find the key instead of throwing.
- `Delete(row)` matches by key. For an entity that had no key at all it compared every column, so a row whose other columns differ was kept and is now deleted.
- `Delete` / `Update` / `InsertOrReplace` with a composite key use the whole key instead of a part of it.
- `CreateTable` writes the column into `PRIMARY KEY` and as an identity.
- `Insert` and `BulkCopy` (without `KeepIdentity`) do not send the identity column: a value set by the client is not stored any more, the database assigns one.
- The identity column is skipped by `Update` and is not nullable.
- Grouping by, comparing and ordering by an entity, `Contains(entity)`, eager loading and the removal of an unneeded `LEFT JOIN` use the key.
- A set-based `Update` / `Delete` that joins its rows back to the table correlates on the whole key instead of on a part of it, or instead of on every column.
- `GetKeyEqualityComparer` and `EntityMap` of LinqToDB.Tools compare such entities by key instead of by every column, and the OData `DataService` (.NET Framework) lists a table whose only key was the ignored one, which breaks its `$metadata` (known limits).

## P4 Unknowns (M/L)

- U-1 Is the dot test the only cause? The flag form `[Column("Id", IsPrimaryKey = true)]` on the same members gives the wanted SQL and rows for every probed operation except the known limit, and differs from the attribute form only in the skipped branch — resolved-by probe (`OwnFlag`, `InhFlag`, `IdFlag` against `OwnAttr`, `InhAttr`, `IdOwn` in `out-master.txt`)
- U-2 Does `MappingSchema.GetAttribute<PrimaryKeyAttribute>(entityType, memberInfo)` find the attribute on a private explicit member, also on one declared in a base class? `[Column]` is found there by the same lookup (`InhFlag` is mapped and keyed), and `EntityDescriptor.cs:523-525` asks for the two attributes the same way — resolved-by probe (`InhFlag` descriptor), and TO-1's inherited arm runs the two lookups themselves
- U-3 Is `!MemberAccessor.IsComplex` the right test? No: `IsComplex` is also set for every dynamic column (`MemberAccessor.cs:210`, `:234`), and `[PrimaryKey]` / `[Identity]` on a dynamic column `ab` work on master (`Dyn ab` descriptor: `Id[PK-1 ID noins noupd]`), so that test would take them away — resolved-by probe
- U-4 Can a nested path end in a dynamic member, so that `IsComplex && !IsDynamicColumnProperty` calls it not nested? The path constructor (`MemberAccessor.cs:36-46`) resolves every part with `ExpressionHelper.PropertyOrField`, which returns CLR members only — resolved-by scout
- U-5 Which producers reach the constructor with a name that has a dot? `EntityDescriptor.cs:514` (own `[Column]`), `:590` (path), `:580` (no dot), `:532` (dotted names skipped at `:529`; dynamic members arrive at `:514` and `:532` too), `:904` (the member that stores the dynamic columns; harmless, it is never a column of a statement), `TableBuilder.TableContext.cs:516` (a dynamic column built on demand from `Sql.Property`) — resolved-by scout (`new ColumnDescriptor(` across `Source`: 6 hits)
- U-6 Do attributes on the interface's own property reach the explicit implementation, which would key many more entities? No: `[PrimaryKey]` on `IVer.Version` with a bare `[Column("Id")]` implementation gives no key, the attribute cache looks up members by the dotted name (`MappingAttributesCache` → `GetMemberEx`), so only an attribute written on the implementation itself, or attached to it by fluent mapping or a custom reader, is affected — resolved-by scout
- U-7 Does any entity in the repository carry the ignored attribute? A scan of `Tests`, `Source` and `Examples` saw 339 explicit members, 33 with attributes, none with `PrimaryKey` or `Identity`; no `Sql.Property` / `Property<T>` call has a literal name with a dot — resolved-by probe (`.build/.agents/keyprobe/scan.py`)
- U-8 Does any operation that works on master stop working? Yes, in four cases. An insert of a second row with the same key is refused by the new `PRIMARY KEY` of a table made by `CreateTable` (`InsertAll2x0`), and a value set by hand on an `[Identity]` member is no longer sent; both are what the attribute asks for, and an ordinary member does the same. `Merge().OnTargetKey()` over an inherited part of a composite key throws until the other branch is merged, and an OData service gets a table that breaks its `$metadata`; both are in the known limits of P3 — resolved-by probe (`regress.py` over `out-master.txt` / `out-fixed.txt` / `out-combo.txt`, and the `odata` probe)
- U-10 Do set-based statements read the key? Yes, with a composite key they correlate on half of it on master (failure mode 5), and on the whole key after the fix, with the same SQL as the ordinary model — resolved-by probe (`Set update left`, `Set delete left`, `Set update take` in `out-master.txt` / `out-fixed.txt`)
- U-11 F# implements interfaces explicitly only: do its members get the attributes read? No, F# emits methods and no property for them: `FSharp.Core.dll` has no non-public property with a dotted name — resolved-by probe (reflection over its types)
- U-9 Do Entity Framework Core and F# readers go through the skipped branch? `EFCoreMetadataReader` sets `IsPrimaryKey` and `IsIdentity` on `ColumnAttribute` itself, so the branch is not reached — resolved-by scout (`git grep IsPrimaryKey Source/LinqToDB.EntityFrameworkCore`)

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — fix, not only report

- **chosen:** fix it in this branch.
- **rejected:** report the defect and leave it, because entities change their key — the entities that change are exactly those whose author wrote `[PrimaryKey]` or `[Identity]` on the column, and today they get an exception, or (composite key) lost rows and missing query rows.
- **rejected:** throw when the attribute is found on such a member — a loud refusal of a declaration that has one clear meaning, and it would break entities that are only read today.
- **why this:** the state after the fix is not new. It is the state `[Column("Id", IsPrimaryKey = true, IsIdentity = true)]` gives on the same member today, measured on the same operations (U-1).
- **failure mode of the choice:** an entity with `[Identity]` on an explicit member over a table whose column is **not** an identity stops sending the value, and the insert fails or stores the column's default. The same declaration on an ordinary member does the same.

### D-2 — what "nested" means

- **chosen:** a local `isNestedColumn = MemberAccessor.IsComplex && !MemberInfo.IsDynamicColumnProperty`, used by both conditions in the constructor.
- **rejected:** `!MemberAccessor.IsComplex` — takes the key from every dynamic column (U-3). Separating input: a dynamic column without a dot in its name, TO-8.
- **rejected:** `MemberName has no dot || !MemberAccessor.IsComplex` — changes explicit members only and leaves a dynamic column with a dot in its name without its key, for the same wrong reason in the same line. Separating input: the dynamic column with a dot, TO-8.
- **rejected:** reading the attributes for nested columns too — changes entities outside this defect. Separating input: TO-7.
- **why this:** it is the test the other readers of the distinction already use: `TableBuilder.TableContext.cs:452-453` and `ColumnDescriptorExtensions.GetMemberAccessExpression`.
- **failure mode of the choice:** a third copy of the two-part test. A shared property on `MemberAccessor` would be new public API, and an internal extension would touch the two other files for no change in behaviour.

## P6 Edit-points

- E-1 `Source/LinqToDB/Mapping/ColumnDescriptor.cs:ColumnDescriptor` — the two dot tests (`:95`, `:114`) become a test for a nested column (D-2).
- E-2 `Tests/Linq/Linq/ExplicitInterfaceTests.cs:ExplicitInterfaceTests` — models and tests TO-1 … TO-7, TO-10, TO-11.
- E-3 `Tests/Linq/Mapping/FluentDynamicMappingTests.cs:FluentDynamicMappingTests` — test TO-8.

## P7 Impact map (M/L)

- `Source/LinqToDB/Mapping/ColumnDescriptor.cs:95,114` — the only two readers of `[Identity]` / `[PrimaryKey]` that test for a dot (`Grep "IndexOf\('\.'|Contains\('\.'" Source/LinqToDB/Mapping`: these two, `EntityDescriptor.cs:529` and `:577`) — covered by E-1
- `Source/LinqToDB/Mapping/EntityDescriptor.cs:529` — an explicit member with `[PrimaryKey]` / `[Identity]` and **no** `[Column]` is not a column at all — deferred: P10 L-1, its column name would be the dotted CLR name
- `Source/LinqToDB/Mapping/EntityDescriptor.cs:577` — `[Column("Id", "Ns.IVer.Version")]` on the type is split into a path and throws `Instance property or field with name … not found` — deferred: P10 L-2, a loud error and another feature
- `Source/LinqToDB/Internal/Linq/Builder/TableBuilder.TableContext.cs:419,452`, `Source/LinqToDB/Internal/Mapping/ColumnDescriptorExtensions.cs:58`, `Source/LinqToDB/Internal/Linq/Builder/EntityConstructorBase.cs:112-174` — other readers that tell nested from explicit members, by `IsComplex` or by a lookup that falls back; they do not read the key — out-of-scope
- `Source/LinqToDB/Internal/Linq/Builder/EntitySetterBuilder.cs:70,124` — tells them apart wrongly on master for entity builders, fixed on the branch `issue/map-entity-selectors-to-members` — out-of-scope
- Statements that read the key: `QueryRunner.Update.cs:72`, `QueryRunner.Delete.cs:50`, `QueryRunner.InsertOrReplace.cs:88`, `UpsertBuilder.cs:76`, `EntityUpdateBuilder.cs:52`, `InsertOrUpdateBuilder.cs:72`, `MergeBuilder.On.cs:73`, `ConcurrencyExtensions.cs:48` — each reads `IsPrimaryKey` of the descriptor or `SqlTable.GetKeys`, the same state the flag form gives today — covered by E-1
- Queries that read the key: `EntityConstructorBase.cs:69` (grouping, eager loading keys, comparison, ordering, `Contains`), `QueryHelper.cs:1953` (unique keys for the join removal) — covered by E-1
- SQL-level key readers: `BasicSqlOptimizer.cs:277`, `:314`, `:357`, `:945`, `:1925` (the updated or deleted table joined back to its rows, row setters), `BasicSqlBuilder.cs:3063`, `SqlExpressionConvertVisitor.cs:938` (an entity in an `IN` list), `SelectQueryOptimizerVisitor.cs:3396` (the not-null marker), `SelectQuery.cs:202`, `SqlCteTable.cs:102` (keys of a subquery and a CTE), `SqlCeSqlOptimizer.cs:112` — covered by E-1
- Readers of `IsIdentity` / `SkipOnInsert` / `SkipOnUpdate`: `QueryRunner.Insert.cs:63`, `QueryRunner.InsertWithIdentity.cs:67`, `MultipleRowsHelper.cs`, `BulkCopyReader.cs` and every `*BulkCopy.cs`, `LegacyMergeExtensions.cs` — covered by E-1
- `CREATE TABLE`: `BasicSqlBuilder.cs:1746-1861` and the overrides for ClickHouse, DuckDB, YDB, Informix and PostgreSQL read `SqlField.IsPrimaryKey` / `IsIdentity` copied from the descriptor (`SqlField.cs`, `SqlTable.cs:308-375`) — covered by E-1
- `Source/LinqToDB/Internal/Remote/LinqServiceSerializer.cs:937` — serializes the flags of a `SqlField`, no new value or shape; client and server of one version agree, as both read the same attributes — covered by E-1
- `Source/LinqToDB/Remote/DataService.cs:103`, `Source/LinqToDB/Tools/DataExtensions.cs:51`, `Source/LinqToDB.Tools/EntityServices/EntityMap.cs:67`, `Source/LinqToDB.Tools/MappingSchemaExtensions.cs:72`, `Source/LinqToDB.Identity/Extensions.cs:20` — read `IsPrimaryKey` of the descriptor; `DataService` starts to list such a table and the two comparers of LinqToDB.Tools switch from every column to the key, see the deltas in P3 — covered by E-1
- `Source/LinqToDB.LINQPad/Drivers/StaticSchemaGenerator.cs:143` — reads the attributes itself, without the dot test — out-of-scope
- `Source/LinqToDB/Mapping/ColumnDescriptor.cs` constructor, subclass or second copy of the guards — Localized — searched `new ColumnDescriptor(`, `: ColumnDescriptor` and `HasAttribute<IdentityAttribute` across `Source`, no other reader of the two attributes with a dot test
- Existing tests over the path — `InterfaceTests` (explicit columns), `ExplicitInterfaceTests`, `MergeTests.ComplexProperty`, `ComplexTests`, `EntityInsertTests` / `EntityUpdateTests` / `UpsertTests` (nested columns), `DynamicColumnsTests`, `FluentDynamicMappingTests`, `FluentMappingTests`, `MappingSchemaTests` — covered by E-1

## P8 Test obligations (M/L)

- TO-1 The descriptor of `[PrimaryKey(1)]` and of `[PrimaryKey, Identity]` on an explicit member, own and inherited: `IsPrimaryKey`, `PrimaryKeyOrder` 1, `IsIdentity`, `SkipOnInsert`, `SkipOnUpdate`. Each arm is a separate case, so own and inherited go red apart — providers: none, `GetEntityDescriptor` runs before any provider — proof: red→green
- TO-2 `db.Update` with a single explicit key (own, inherited), entry `QueryRunner.Update.cs:72`: rows (1,a) (2,b), update of 1 to z leaves (1,z) (2,b). Master throws `There are no fields to update` — providers: `[DataSources]`, run here on SQLite.MS and DuckDB, direct and `.LinqService` — proof: red→green
- TO-3 `db.Delete` with a composite key (own, inherited), entry `QueryRunner.Delete.cs:50`: over (1,10) (1,20) (2,10), delete of (1,10) leaves (1,20) (2,10). The table is created by an ordinary model, so the statement alone decides; with the key halved only (2,10) is left — providers: `[DataSources]`, run here on SQLite.MS and DuckDB, direct and `.LinqService` — proof: red→green
- TO-4 `db.Update` with the same composite key: update of (1,20) to z leaves (1,10,a) (1,20,z) (2,10,c); with the key halved the statement also hits (1,10) and sets its `Tenant` to 20, a constraint violation or two equal rows — providers: `[DataSources]`, run here on SQLite.MS and DuckDB, direct and `.LinqService` — proof: red→green
- TO-5 `LEFT JOIN` on `Id` only, over the same rows (own, inherited): the names come back as a, a, b, b, c; with the key halved the join is removed and a, b, c come back — providers: `[DataSources]`, run here on SQLite.MS and DuckDB, direct and `.LinqService` — proof: red→green
- TO-6 `InsertWithInt32Identity` with an explicit identity (own, inherited), entry `QueryRunner.InsertWithIdentity.cs:67`: two rows with an id of 0 on the client; the returned ids differ and each reads its own row. Master stores 0 twice — providers: `[DataSources(TestProvName.AllClickHouse)]` (ClickHouse has no identity), run here on SQLite.MS and DuckDB, direct and `.LinqService` — proof: red→green
- TO-7 `[PrimaryKey, Identity]` on the nested class's member, the column declared on the type (`[Column("Version", "Details.Version")]`) and on the holder (`[Column("Version", ".Version")]`): neither key nor identity, two separate cases; mutations "nested-key" and "nested-identity" (one condition each always true) turn both cases red — providers: none, descriptor only — proof: control
- TO-8 A dynamic column named `Some.ID2` with `HasColumnName`, `IsPrimaryKey()` and `IsIdentity()`: key and identity, red on master. The guard for a name without a dot is the existing `HasAttribute2`, `Property2`, `HasPrimaryKey2`, `HasIdentity2`, red under mutation "complex-only" (`IsComplex` alone) — providers: none, descriptor only — proof: red→green
- TO-10 `db.Delete` with a single explicit key (own, inherited), the passed row has another `Name` than the stored one: the row goes. Master compares every column and deletes nothing — providers: `[DataSources]`, run here on SQLite.MS and DuckDB, direct and `.LinqService` — proof: red→green
- TO-11 `Where(Id == 1).OrderBy(Name).Take(1).Set(Name, "z").Update()` over the composite key (own, inherited), entry `BasicSqlOptimizer.cs:277`: only (1,10) changes; with the key halved (1,20) changes as well — providers: SQLite and DuckDB, which join the limited rows back by the key, direct and `.LinqService` — proof: red→green
- TO-9 The fixtures of the last P7 row, and one full `Tests/Linq` run on SQLite.MS, on the unmodified and on the fixed library: same results, same SQL baselines apart from the new tests — providers: SQLite.MS (the change sits before the SQL is built, so one provider shows a changed descriptor), direct and `.LinqService` — proof: characterization

E-1 maps to TO-1 … TO-11, E-2 to TO-1 … TO-7, TO-10 and TO-11, E-3 to TO-8.

## P9 Verification gates

After the sync with `origin/master` c6f6bb0e53 (three commits, none in the files of P6) the interface and mapping fixtures ran again: SQLite.MS 387 passed, 15 skipped; DuckDB 330 passed, 16 skipped; 0 failed.

All rows: uncommitted tree on `dcf7ee156e`, 2026-12-25. "Master" is the unmodified library (sha1 34a23a15) under the same test assembly, "fixed" is the library with E-1 (sha1 a7e27470).

- G-01: pass (2026-12-25, `dcf7ee156e` + working tree) — run with the built test executable and `--test-progress`, one copy of the output per library, SQLite.MS and DuckDB, direct and `.LinqService`; final sources 86 of 86 green.
  - TO-1 `PrimaryKeyOnExplicitMember`, `IdentityOnExplicitMember`: red on master for the own and the inherited case, green after
  - TO-2 `UpdateByExplicitKey`: red on master (`There are no fields to update`), green after
  - TO-3 `DeleteByExplicitKeyPart`: red on master (only `2/10/c` left), green after
  - TO-4 `UpdateByExplicitKeyPart`: red on master (constraint violation), green after
  - TO-5 `LeftJoinByPartOfExplicitKey`: red on master (3 rows for 5), green after
  - TO-6 `InsertWithExplicitIdentity`: red on master, green after
  - TO-7 `KeyAndIdentityOfNestedMemberAreIgnored`: green on both; mutation "nested-key" (the key condition always true) turns both cases red with (True, False), mutation "nested-identity" (the identity condition always true) both with (False, True)
  - TO-8 `KeyAndIdentityOfDynamicColumnWithDotInName`: red on master, green after; mutation "complex-only" (`IsComplex` alone) turns it red together with `HasAttribute2`, `Property2`, `HasPrimaryKey2`, `HasIdentity2`
  - TO-9 full `Tests/Linq` on SQLite.MS, both libraries, 15960 tests each: 0 failed on the fixed library; the 33 failures on master are the new tests; every other result is the same
  - TO-10 `DeleteByExplicitKey`: red on master, green after
  - TO-11 `UpdateLimitedRowsByExplicitKeyPart`: red on master, green after
  - conventions: `test-diff-sweep.ps1 -Summary` on `f501b0a59d`: chains 0, narrowedSets 2, narrowedWithoutReason 0, localModels 2, every other count 0
  - not run: any provider other than SQLite.MS and DuckDB; the `[DataSources]` tests meet the others in CI
- G-02: pass (2026-12-25, `dcf7ee156e` + working tree) — baselines of the full SQLite.MS run compared byte by byte between the two libraries: 7255 files, 0 changed; 14 added, all of the new tests (they fail on master and write none)
- G-03: pass (2026-12-25) — no new public surface: the change is a local variable in a constructor; Release build of the library with `-p:RunApiAnalyzersDuringBuild=true` has 0 warnings
- G-04: skipped — no public member added, removed or changed
- G-05: pass (2026-12-25, `dcf7ee156e` + working tree) — `Source/LinqToDB/LinqToDB.csproj -c Release` for netstandard2.0, net462, net10.0, net11.0 and `Tests/Linq/Tests.csproj -c Release` for net462, net10.0, net11.0: 0 warnings, 0 errors
- G-06: pass (2026-12-25) — `git diff`: 5 added and 2 removed lines in `ColumnDescriptor.cs`, only additions in the two test files
- G-07: pass (2026-12-25) — nothing under `Tests/Tests.Playground` changed, nothing staged
- G-09: pass (2026-12-25) — code-reviewer read the uncommitted diff on `dcf7ee156e`; covers: none. No defect in the condition. MIN001 (a merge over an inherited part of a composite key stops working) was right: measured, P3 and U-8 corrected. Its open question about `DataService` was measured too: P3, L-4. NIT001 and NIT002 (comments in the tests) applied, SUG001 is in L-1. Only comments of the tests changed after the read.

## P10 Adjudicated (M/L)

- L-1 An explicit member with `[PrimaryKey]` or `[Identity]` but without `[Column]` stays unmapped (`EntityDescriptor.cs:529`, added by #5450, released in 6.4.0). Mapping it would create a column named `Namespace.IVer.Version`, which no table has, on entities that work today. The documentation of `TableAttribute.IsColumnAttributeRequired`, which says such a member is a column, is stale since then. The same line drops a dynamic column with a dot in its name that has only a bare `PrimaryKeyAttribute` (`HasAttribute(…)`); `Property(…, "Some.ID2")` adds a `[Column]`, so `.IsPrimaryKey()` after it works here and lost the key on master (measured). Filed as linq2db#6793. A query that names `Sql.Property<int>(x, "Some.ID2")` builds the column on demand (`TableBuilder.TableContext.cs:516`) with the same constructor, so that field now has the declared key and identity flags (read, not measured).
- L-2 A type-level `[Column("Id", "Namespace.IVer.Version")]` throws at mapping time, on master and here: a name with dots is read as a path (`EntityDescriptor.cs:577`). It is loud, it has a working form (`[Column]` on the member), and it is not about the key. Filed as linq2db#6792.
- L-3 `Merge()` and `Upsert` over an inherited explicit key still throw `Member '…' not found in type '…'`: the same as master's flag form, fixed by the branch `issue/map-entity-selectors-to-members`. Tests here use no `Merge` and no `Upsert` for that reason.
- L-4 `DataService.GetTypeInfo` publishes a column under its member name, and WCF Data Services looks the property up by that name, so any table with an explicit or a nested column breaks `$metadata` and its own queries (both measured on master). Not fixed here: it needs a decision on the public name of such a property, and it is the same without this change. Filed as linq2db#6794.

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

**Current verdict: weak**

**Round 1 (2026-12-25, plan on `dcf7ee156e`, model fable) — weak**

E-1 with the condition of D-2 stood: no entity was found that works on master and reads, writes or deletes wrong rows, or starts to throw, in a way the flag form does not already. Objections and answers:

1. P7 lacked the SQL-level key readers, `DataService` and the comparers of LinqToDB.Tools; the composite key also breaks set-based statements. Measured, added as failure mode 5, SC-9, TO-11, U-10, one P7 row and two deltas.
2. The holder half of SC-6 / TO-7 could not fail. SC-6 is narrowed to the nested class's member, both cases now go red under a mutation of either condition.
3. "Not nullable" had no arm that could go red. Dropped from SC-1.
4. A dynamic column with a dot but without `[Column]` stays unmapped, and U-5 named `:904` wrongly. SC-7, U-5 and L-1 corrected.
5. The scope of D-2 is the owner's call; the critic did not think it wrong. The operations that such a column does not gain are in the known limits, and the scope is named in the report.
6. The known limit misstated what `Upsert` throws on master. Corrected.
7. The precedence of the `[Column]` flags had no obligation: those branches are untouched, said in P3. `Delete` with changed columns had none: TO-10.
8. F# lead: closed by U-11.

The implementation is `f501b0a59d`: E-1 as this round attacked it, with the tests. Not re-attacked: `f501b0a59d` for TO-7, TO-8, TO-10 and TO-11, which were added or changed after the round. Each has a recorded red run (P9), and the code-reviewer named for each the defect that turns it red.
