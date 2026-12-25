# Work plan: issue-fix-explicit-interface-columns — Entity-builder statements fail for a column whose member name contains a dot

**Tier:** M  ·  **Status:** implementing  ·  **Approved-at:** 2026-12-24 (user: "Do this task here" on the task card; critic's `weak` folded in)  ·  **Branch:** issue/map-entity-selectors-to-members (one PR with that plan, linq2db#6778; commit 6f7daa2ad6)
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

No issue. #4715 has a similar title but is about reading and fluent mapping.

## P1 Problem

On `origin/master` `71cab9a256`, SQLite and DuckDB, no selector given (`b => b`). Measured with a scratch console program:

- A column that is an explicit interface implementation of the entity, `[Column("Version")] int IVer.Version { get; set; }`: `table.Update(item, b => b)`, `table.Insert(item, b => b)` and a bulk `table.Upsert(items, b => b)` (MERGE) throw `Instance property or field with name IVer not found on type Own`. Single-row `Upsert`, `Merge()`, `db.Update`, `db.Insert` and reading work.
- A dynamic column named `a.b`: the same three throw `Instance property or field with name a not found`. Single-row `Upsert`, `db.Update` and `db.Insert` work.
- An explicit implementation inherited from a base class: the same three, single-row `Upsert` and `Merge()` throw `Member 'Int32 IVer.Version' not found in type 'Inh'`. `db.Update`, `db.Insert` and reading work.

- A TPH discriminator that is an inherited explicit implementation: `OfType<T>()` and `x is T` throw the same text. One declared on the entity itself works.

Two causes. `EntitySetterBuilder.SplitMemberPath` splits every `MemberName` at the dots, although only a nested column's name is a path. `ColumnDescriptorExtensions.GetMemberAccessExpression` looks the member up on the instance type, and reflection does not list a base class's private members there.

## P2 Success criteria

- SC-1 `Update`, `Insert` and a bulk `Upsert` write the item's value to a column that is an explicit implementation, and leave a public property of the same name and a nested neighbour their own columns. → TO-1, TO-2, TO-3
- SC-2 The same statements, single-row `Upsert` and `Merge()` do so when the implementation is inherited. → TO-1, TO-2, TO-3, TO-4
- SC-4 `Update` and `Insert` write a dynamic column with a dot in its name. → TO-5
- SC-3 Nested columns, flat columns and every statement that worked before build the same SQL. → TO-6

## P3 Constraints & anti-goals (M/L)

- No change to `GetMemberEx`: about every member lookup in the library goes through it.
- No change to the mapping. `[PrimaryKey]` and `[Identity]` on an explicit implementation are not read (`ColumnDescriptor.cs:95`, `:114` test for a dot), so such an entity has no key; `[Column(IsPrimaryKey = true)]` works. A follow-up: it changes which entities have a key.
- A TPH base with a column of a derived type stays unsupported in these statements, whatever the member's name. So does `Merge()` over a derived TPH entity.
- A dynamic column in a bulk `Upsert` or a `Merge()` from a client-side source throws `Dynamic column getter is not to be called` whatever its name is (measured with `Extra` and with `a.b`). A second cause, a follow-up.
- `Set` / `Ignore` selectors for such a column need the mapping of `issue/map-entity-selectors-to-members`; the tests here use none.
- User-visible deltas vs master: the statements of P1 no longer throw, and neither does a type test over an inherited explicit discriminator. A MERGE lambda may read an `internal` or `protected` member of a base class, column or not, where a public one works (U-5). Nothing that works changes.

## P4 Unknowns (M/L)

- U-1 Which statements and shapes fail? — resolved-by probe: eleven entity shapes with eight operations each, and two discriminator shapes, on the unmodified library; P1 lists every failure that is not a P3 item
- U-2 Does the member name carry dots besides the interface name? — resolved-by probe: `IGen<Arg>.Version` fails and is not nested; the generic argument's namespace adds more dots. The fix does not parse the name
- U-3 Is `IsComplex` exactly "nested path or dynamic column"? — resolved-by scout: set in the path constructor of `MemberAccessor` (`:32`), which `EntityDescriptor.SetColumn` calls for a dotted `ColumnAttribute.MemberName`, and for the getter and the setter of a dynamic column (`:210`, `:234`); `TableContext.cs:452` uses the same pair of conditions; the comment in `GetMemberAccessExpression` relies on the same
- U-4 Can `GetMemberEx` return null while the declaring type is assignable from the instance type, other than for a private base member? — resolved-by scout: it returns the member itself, a public property of that name, or a public field of that name, so only a non-public member of a base class remains. `TypeAccessor` lists public members and private implementations of interface properties (explicit ones, and VB ones under a name without a dot) only
- U-5 Which code reaches the new branch of `Project`, and can a value change without an error? — resolved-by probe: a library with a mark in that branch, 115 ordinary queries (six kinds of DTO source, eight of an entity, joins) over `internal` members of a base class: no hit, the same results and SQL as master. 19 MERGE lambdas: 15 hits, each in a lambda that failed on master; now 6 of them write the right value, the others fail like the same lambda with a public member. No value changed

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Which names are paths

- **chosen:** the rule `GetMemberAccessExpression` already has: `MemberAccessor.IsComplex` and not a dynamic column. Everything else is one segment.
- **rejected:** building the bindings from the member access expression instead of the name — a rewrite of `BuildBindings` for the same result. Splitting at the last dot only — wrong for nested paths deeper than two and for a generic argument.
- **why this:** the two methods describe the same column in one loop, and MERGE took this rule in #5543 for the same reason.
- **failure mode of the choice:** a new kind of `MemberAccessor` with `IsComplex` that is not a path would need the same exception here, in `GetMemberAccessExpression` and in `TableContext.GetField`.

### D-2 — Where an inherited implementation is found

- **chosen:** in a helper of `GetMemberAccessExpression`, `FindMember`, which the check of `issue/map-entity-selectors-to-members` uses too: when the instance type does not list the member but the member's declaring type is assignable from it, the member itself is used.
- **rejected:** in `GetMemberEx` — see P3. In each builder — fourteen call sites.
- **why this:** `Expression.MakeMemberAccess` accepts a member of a base type, and the classic statements read such a column through the same member.
- **failure mode of the choice:** a caller that relied on the exception for a base member. None does: no caller catches it.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/EntitySetterBuilder.cs:SplitMemberPath` — takes the column; D-1
- E-2 `Source/LinqToDB/Internal/Mapping/ColumnDescriptorExtensions.cs:GetMemberAccessExpression` — D-2
- E-3 `Tests/Linq/Update/EntityBuilderMemberNameTests.cs` — new fixture
- E-4 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.SqlBuilder.cs:Project` — A-1
- E-5 `Tests/Linq/Linq/InterfaceTests.cs` — the discriminator test (A-1)

## P7 Impact map (M/L)

- `Source/LinqToDB/Internal/Linq/Builder/EntitySetterBuilder.cs:72`, `:126` — the only callers of `SplitMemberPath`: standalone Insert, Update and both MERGE branches of Upsert — covered by E-1
- `Source/LinqToDB/Internal/Linq/Builder/UpsertBuilder.cs:132-171` — native Upsert; reads `GetMemberAccessExpression` only — covered by E-2
- `Source/LinqToDB/Internal/Linq/Builder/MergeBuilder.On.cs:77`, `MergeBuilder.UpdateWhenMatched.cs:59`, `MergeBuilder.UpdateWhenMatchedThenDelete.cs:61` — implicit MERGE setters and key — covered by E-2
- `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.SqlBuilder.cs:807`, `ExpressionBuildVisitor.cs:6009` — type tests over a TPH base with an inherited explicit discriminator, which threw; covered by E-2, TO-7
- `Source/LinqToDB/Internal/Linq/Builder/EntityConstructorBase.cs:112`, `:180` — tells the two kinds of names apart by the dot in `MemberInfo.Name`; reading works — out-of-scope
- `Source/LinqToDB/Internal/Linq/Builder/ParametersContext.cs:123` — uses the column name for a parameter when the member name has a dot; right for all kinds — out-of-scope
- `Source/LinqToDB/Mapping/ColumnDescriptor.cs:95`, `:114` — key and identity attributes — deferred: P3, follow-up
- `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.SqlBuilder.cs:1622` — the `MemberInit` branch with the same rule, left as is (A-1) — out-of-scope
- `Source/LinqToDB/Internal/Linq/Builder/TableLikeQueryContext.cs` — projects a path from the target or source row in one step, so MERGE lambdas reach the new branch; other contexts resolve a path member by member, U-5 (A-1) — covered by E-4
- Branch `issue/map-entity-selectors-to-members` — no textual overlap. Its `GetSetWithoutColumnError` counts a column `GetMemberEx` does not find as not named; after E-2 the statement writes an inherited implementation, so that check and its comment are out of date — deferred: amended there

## P8 Test obligations (M/L)

The item's value is decided in the shared builders, so SQLite, direct and remote; DuckDB where a statement is a MERGE. Stored and item values differ, and every row is read back.

The explicit member implements a generic interface, so its name has dots in the type argument too. Next to it stand a public property of the same simple name with another value and another column, and a nested column.

- TO-1 `Update`: the explicit implementation declared on the entity and an inherited one — providers: AllSQLite — proof: red→green
- TO-2 `Insert`: the same two — providers: AllSQLite — proof: red→green
- TO-3 bulk `Upsert`: the same two over a present and a missing row — providers: AllDuckDB — proof: red→green
- TO-4 single-row `Upsert` over a present and a missing row, and `Merge()`, for the inherited one; the own one is a control, green on master — providers: AllSQLite, AllDuckDB — proof: red→green
- TO-5 `Update` and `Insert` of a dynamic column with a dot in its name — providers: AllSQLite — proof: red→green
- TO-7 `OfType<T>()` and `x is T` over an inherited explicit discriminator — providers: DataSources — proof: red→green
- TO-6 existing fixtures `EntityUpdateTests`, `EntityInsertTests`, `UpsertTests`, `MergeTests`, `InterfaceTests`, `ExplicitInterfaceTests`: green, baselines unchanged against a master run — providers: SQLite.MS, DuckDB — proof: characterization

## P9 Verification gates

- G-01: pass — library sha1 ADE76D90.
  - `EntityBuilderMemberNameTests`, `EntityBuilderSelectorTests`, `InterfaceTests` on SQLite.MS, SQLite.Classic and DuckDB, direct and remote: 294 total, 293 passed, 1 skipped (`ColumnMapping_InheritedImplicitHiddenColumn`, skipped before too).
  - On the unmodified library the two new sets give 24 failures of 30 on SQLite.MS and DuckDB; the 6 that pass are `CreateDatabase` and the controls of TO-3 and TO-4 for a member declared on the entity. The failures name the two causes of P1 only.
  - The whole suite on SQLite.MS: 15328 passed, 603 skipped, 0 failed. On the unmodified library 68 failures, all in tests added by the two branches.
  - TO-1 `Update_ExplicitMember`: red → green.
  - TO-2 `Insert_ExplicitMember`: red → green.
  - TO-3 `UpsertAsMerge_ExplicitMember`: red → green.
  - TO-4 `Upsert_ExplicitMember`, `Merge_ExplicitMember`: the inherited arm red → green, the own one green on both.
  - TO-5 `Update_DynamicColumnWithDottedName`, `Insert_DynamicColumnWithDottedName`: red → green.
  - TO-6 the named fixtures: green, inside the whole-suite run and the DuckDB run of G-02.
  - TO-7 `ExplicitInterfaceMemberOfBaseClassAsDiscriminator`: red → green.
  - net462, SQLite.MS and SQLite.Classic: 162 of 162. DuckDB is not part of the net462 build, so MERGE did not run there.
  - `test-diff-sweep.ps1 -Repo . -IncludeWorkingTree`: chains 8, nestedChains 0, narrowedSets 36, narrowedWithoutReason 35 (the reason is in the class remarks), issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0.
  - After the rebase onto `dcf7ee156e` (2026-12-25), commits `6f7daa2ad6` and `fad9f24c2c`, every hunk unchanged:
  - The whole suite on SQLite.MS in five disjoint parts, 16003 tests: 15402 passed, 601 skipped, 0 failed. DML fixtures on DuckDB: 806 passed, 44 skipped, 0 failed.
  - SQL baselines of the SQLite.MS suite against the run before the rebase: 7225 files identical; the 62 others outside the new tests equal the `linq2db.baselines` master files.
  - Swept with `test-diff-sweep.ps1 -Repo .` at `fad9f24c2c`: chains 8, nestedChains 0, narrowedSets 36, the counts of the tree before the rebase.
- G-02: pass — SQL baselines written with the unmodified library and with the fix, compared byte by byte: 7221 files of the whole SQLite.MS suite and 304 of the DML fixtures on DuckDB, no difference. The new tests add 34 files.
- G-03: n/a — no public declaration changes.
- G-05: pass — `LinqToDB.csproj -c Release -p:RunApiAnalyzersDuringBuild=true`, all target frameworks: 0 warnings, 0 errors. `Tests.csproj -c Release` for net10.0 and net462: 0 warnings, 0 errors.
- G-06: pass — `style-sweep.ps1` finds nothing, `git diff --check` is clean.
- G-07: pass — `git status` lists the files of P6 of the two plans only.
- G-09: pass — adversarial read (plan-critic on fable) of the implemented diff, P12 round 2; commits `6f7daa2ad6` and `fad9f24c2c` hold the same hunks (compared per file); its findings are fixed or measured. covers: A-1

## P10 Adjudicated (M/L)

## P11 Amendments (M/L)

- A-1 (2026-12-24, found by the probe after E-1 and E-2): a MERGE over an inherited implementation still failed, now with `The LINQ expression 'x.source.IVer.Version' could not be converted to SQL`. The rows of a MERGE are read through `ExpressionBuilder.Project`, whose `ContextRefExpression` branch also uses `GetMemberEx` and handles a member of a derived type only. The `MemberInit` branch of the same method already takes a member whose declaring type is a base of the body's type. New edit-point E-4: the same condition in the `ContextRefExpression` branch, for class members only. Also adds U-5, TO-7 and E-5. Round 1's "later stages" point was read, not measured, and missed this.
  - re-derives: P4 U-5; P7 row of `Project`; P8 TO-7.
  - conventions: `testing.md` → *Test layout* read. Swept with `test-diff-sweep.ps1 -Repo . -IncludeWorkingTree` on `71cab9a256` plus the working tree, which holds the other branch's fixture too: chains 8, nestedChains 0, narrowedSets 36, narrowedWithoutReason 35 (the reason is in the class remarks), issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0.

## P12 Critic verdict (M/L)

Round 1 (fable, 2026-12-24, before the first source edit): **weak**. D-1 and D-2 survived: no column was found on which the rule and the split disagree in a working statement, and `GetMemberEx` is null with an assignable declaring type for a private base member only.

1. SC-1 promised a dotted dynamic column in a bulk `Upsert`, no obligation covered it, and `Merge()` failed there for another reason. — upheld, measured: it fails with any name. SC-1 narrowed, SC-4 added, P3 limit.
2. The tests could not tell the explicit member from a public one of the same simple name, and had no generic interface. — upheld: both are in the test rows now.
3. The discriminator row contradicted P3 and had no probe. — upheld: measured on master, P1, P3 and P7 corrected.
4. After E-2 the check of the other branch reports a written column as not named. — upheld: P7, amended there.
5. U-4 left out VB implementations. — upheld: reworded, same conclusion.

Round 2 (fable, 2026-12-24, on the implemented diff, covers: A-1): **weak**. No wrong column found in `FindMember`, `GetMemberPath` or `Project`.

1. The new branch of `Project` also takes `internal` and `protected` base members of ordinary queries, and a value computed on the client might become `null` without an error. — refuted by measurement for the named shapes and 113 more: ordinary queries do not reach the branch. The MERGE delta was not listed: P3, U-5.
2. "Reached only where the method gave up before" does not show that giving up meant failing. — upheld as a gap in the evidence, closed by U-5.
3. No test for the discriminator. — upheld: TO-7.
4. The nested neighbour had the explicit column's value, so a swap stayed green. — upheld: it has its own value now.
