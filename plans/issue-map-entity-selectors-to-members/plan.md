# Work plan: issue-map-entity-selectors-to-members — Entity-builder Set/Ignore selectors through an interface or an override

**Tier:** M  ·  **Status:** implementing  ·  **Approved-at:** 2026-12-24 (user: "b, a" — option B of D-3, the fix stays in this branch only; after round-2 `weak` with objections folded in)  ·  **Branch:** issue/map-entity-selectors-to-members (commit fad9f24c2c, linq2db#6778; the PR also carries plan `issue-fix-explicit-interface-columns`)
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

In the entity-builder overloads of `Update`, `Insert` and `Upsert`, a `Set` or `Ignore` selector is silently ignored when the lambda names the column by a member other than the entity's own: an interface member (a lambda in a generic method with an interface constraint), or the base declaration of an overridden property (the compiler always names that one). The statement then writes the item's own value.

Measured on unmodified `origin/master` `71cab9a256` (net11.0, `-c Testing`) with a console probe over in-process databases. Item value 7, stored value 1, `Set(…, () => 42)`. Each shape ran 24 combinations: `Update` and `Insert` on SQLite; `Upsert` root and per-branch, over an existing and a missing row, on SQLite and DuckDB; `Upsert` lowered to MERGE (bulk source, `SkipInsert`) on DuckDB.

- `where T : class, IRow => x => x.Version`, property on the entity, on its base class, or on a base class from another assembly: 7 instead of 42, and `Ignore` still writes 7. All 24. The same for `x => ((IRow)x).Version` without generics.
- `x => x.Version` where the entity overrides a `virtual` or `abstract` base property, no generics: the same, all 24.
- `x => x.Info.Version` where `Info` is an interface member or an overridden property, `Version` being a property or a field: the same, all 24.
- Control, `x => x.Version` naming the entity's own property: correct, all 24.

The classic `table.Where(…).Set(selector, () => 42).Update()` writes 42 for every one of these selectors.

Cause: `EntityBuilderParser.Canonicalise` (`EntityBuilderParser.cs:76`) only replaces the parameter. `EntitySetterBuilder.IsIgnored` / `FindOverride` (`EntitySetterBuilder.cs:172`, `:187`) then compare the selector structurally with `cd.GetMemberAccessExpression(entityParameter)`, which names the entity's own member. `IRow.Version` and `Base.Version` are different members, so nothing matches and nothing is reported.

## P2 Success criteria

- SC-1 Through an interface constraint, `Set` writes the given value and `Ignore` leaves the column alone, in `Update`, `Insert` and `Upsert` (both branches, native and MERGE). → TO-1, TO-2, TO-3, TO-4
- SC-2 The same through an overridden property without generics. → TO-1, TO-2, TO-3, TO-4
- SC-3 The interface may be implemented by a non-virtual property of a base class from another assembly. → TO-5
- SC-4 A nested column is found when its owner is an interface member or an overridden property, whether the leaf is a property or a field, and when the leaf itself is named through an interface. → TO-6
- SC-5 A selector that names no column behaves as decided in D-3, and the mapping itself never throws for it. → TO-7
- SC-6 Selectors that matched before build the same SQL. → TO-8
- SC-7 A property hidden with a `new` property of the same type, selected through the base class, reaches the hiding property's column, as in the classic `Set`. → TO-9
- SC-8 An interface member implemented explicitly is found wherever the statement itself can be built. → TO-10

## P3 Constraints & anti-goals (M/L)

- No public API change outside `LinqToDB.Internal` (E-8 declares one internal constant); no change to `ReflectionExtensions` or to any other shared helper.
- Existing baselines do not move.
- Not in this change, each measured on master:
  - `Upsert(…, u => u.Match((t, s) => t.Id == s.Id))` with `Id` named through an interface or an override: see L-2.
  - `Update` / `Insert` of an entity whose column is an explicit interface implementation throws `Instance property or field with name IVer not found`, with no selector at all (`b => b`): `SplitMemberPath` splits `IVer.Version` at the dot. An explicit implementation inherited from a base class throws in `GetMemberAccessExpression`.
  - A conversion around the member (`Set(x => x.Version, () => (int?)42)` over an `int` member) is silently ignored. Open PR #6268 fixes that in the same `Canonicalise`.
- User-visible deltas vs master:
  - `Set` / `Ignore` selectors that were ignored now take effect. Where the effect is an error for a directly named column, it is now the same error: ignoring the key column in `Upsert`, or every column in `Update`.
  - SC-7: the call that finds an overriding property also finds a hiding one of the same type.
  - A `Set` whose selector names no column fails instead of being ignored (D-3).
- No shipped prose states the old behaviour: `IEntityInsertSpec`, `IEntityUpdateSpec`, `IUpsertSpec` and the branch specs say "target column" and nothing about how it is named (searched `Source/LinqToDB/Linq/I*Spec.cs`).

  - A `Set` through a `[ColumnAlias]` member is one of them (L-5).

## P4 Unknowns (M/L)

"Mapped" below: the probe applied the rule of D-1 / D-2 to the selector and passed it to the unmodified library.

- U-1 Do `Insert` and `Upsert` have the defect, or only `Update`? — resolved-by probe: all three, native and MERGE (P1)
- U-2 Does `GetImplementation` resolve every implicit implementation? — resolved-by probe: no. It returns `null` when the property comes from a non-virtual base in another assembly, because the interface map then points at a compiler-made proxy without a property. `EqualsTo(property, interfaceMember, entityType)` returns true for it
- U-3 Does the rule pick the right member for every shape? — resolved-by probe, mapped, 24 of 24 correct each: own, base, external base, get-only, generic and inherited interface, interface on a virtual base, explicit cast to the interface and to the base class, override (direct, base constraint, abstract), nested owner (interface, override) with a property leaf and with a field leaf, nested leaf through an interface, `new` of the same type
- U-4 Explicit implementation on the entity itself? — resolved-by probe: mapped, 19 of 24 correct, among them every native `Upsert` and every `Ignore`; `Set` in `Update` / `Insert` / MERGE still hits the separate dot-splitting error (P3)
- U-5 Can the rule throw or match by accident for a cast to an unrelated type? — resolved-by probe: `((IVer)(object)x).Version` and `((Other)(object)x).Version`, where `Other` is an unrelated class with a `Version` of its own, both stay unmapped. `GetMemberEx` looks up by name, so the check that the member's type is assignable from the owner's type has to come first
- U-6 Dynamic columns: does a `Sql.Property` selector still match? — resolved-by probe: `Sql.Property<int>(x, "Version")` in a generic method was correct on master and mapped
- U-7 Do value lambdas `(t, s) => t.Version + s.Version` through the interface work? — resolved-by probe: yes on master already; the query builder resolves them
- U-8 A `new` property of another type (`string` over `int`)? — resolved-by probe: `GetMemberEx` prefers the property of the same type, so the hidden one stays and nothing matches, as on master, on all routes. The classic `Set` writes the `string` column. Recorded as L-1
- U-9 Should a selector that names no column be reported? — resolved-by user 2026-12-24: option B of D-3
- U-10 Can the hidden base property itself be a column, so that the rule redirects a selector that matched on master? — resolved-by code: no. `GetPublicInstanceValueMembers` (`ReflectionExtensions.cs:35-58`) and `TypeAccessor<T>.GetTypeMembers` keep one member per name, the most derived one
- U-12 An interface property implemented by a base class of another assembly, beside a `new` property of another type on the entity? — resolved-by probe: `EqualsTo` alone picks the hiding `string` property; with the property-type condition the selector stays unmapped, as on master, and no other shape changes
- U-13 Is a private explicit implementation in a base class, or a column of a derived TPH type, harmless for the check of D-3? — resolved-by probe: no. `GetMemberAccessExpression` throws `Member … not found in type …` for it, also when the statement skips the column and master therefore worked (A-2)
- U-14 VB `Property RowVersion … Implements IVer.Version`? — resolved-by probe: `EqualsTo` needs an equal name and misses it, `GetImplementation` finds it. The classic `Set` throws for it (A-2)
- U-11 A `Sql.Property` selector of a column the mapping does not declare? — resolved-by probe: on master `Set` is ignored in `Update`, `Insert` and `Upsert`, with and without `[DynamicColumnsStore]`; the classic `Set` writes the column

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — Map the selector once, in `Canonicalise`, owner first

- **chosen:** `Canonicalise` returns the selector rewritten to the entity's own members. The owner is mapped before the leaf and for every member access, so `x.Info.Version` maps `Info` also when `Version` is a field. Comparison code stays as it is.
- **rejected:** comparing members loosely in `IsIgnored` / `FindOverride` — the same rule in two loops and a walk over two chains at once, and #5650's `ResolveColumns` would need a third copy. Mapping in each builder — three call sites for one rule.
- **why this:** all four calls (`EntityBuilderParser.cs:50`, `:53`, `UpsertBuilder.cs:488`, `:491`) go through it, and so will `Fetch` and `UseConcurrencyField` of #5650.
- **failure mode of the choice:** #6268 and #5650 edit the same method. Whichever merges later applies the mapping to the body left after #6268's unwrapping, and drops #5650's conditional `UseEntityMembers`.

### D-2 — How the own member is found

- **chosen:** first, the member's declaring type must be assignable from the owner's type; otherwise the selector stays as written. Then, for a property of a class: `owner.Type.GetMemberEx(property)`. The same for an owner type that is an interface, which may redeclare an inherited member. For a property of an interface on any other owner: `GetImplementation(owner.Type, property)`; if that finds none, the owner type's public instance property with a getter for which `EqualsTo(property, owner.Type)` holds. An array owner is left alone: `GetInterfaceMap` throws for its generic interfaces. No implementation found: the selector stays as written, so that the D-3 error shows it with its cast. The same when the result has another type than the selector (a covariant interface); the type of an owner may differ, since nothing is assigned to it. Fields are not looked up, only their owner is mapped.
- **rejected:** `GetMemberOverride` + `GetImplementation` alone, the pair #5650 uses. `GetImplementation` misses a base class from another assembly (U-2) and throws for a foreign interface; `GetMemberOverride` leaves `new` unmatched. Extending `GetImplementation` — shared by associations, expression methods and interface queries. `EqualsTo` alone for interface members (this plan until A-2) — goes by name and misses U-14. `EqualsTo` for class members too (the first version of this plan) — with a `new` property of another type two properties satisfy it and reflection order decides.
- **why this:** `GetMemberAccessExpression` builds the other side of the comparison with `instance.Type.GetMemberEx(column member)`, so both sides pick a class member by one call. `EqualsTo` is what `TableContext.GetField` (`TableBuilder.TableContext.cs:450`) uses for an interface member in a query.
- **failure mode of the choice:** L-1, L-3, L-4, L-5 and L-8: a `Set` fails, an `Ignore` stays ignored as on master. L-6: `EqualsTo` going by name.

### D-3 — A selector that names no column: `Set` fails, `Ignore` stays silent

"Names no column" means: no column of the entity descriptor has the mapped selector as its member access. A key or a skipped column counts as a match, so `Set` on the key in `Update` stays without effect, as on master. Such selectors are `x => x.NotAColumn`, `x => x.Version + 1`, a whole nested object `x => x.Info`, an interface property that only forwards to a column of another name, a cast to an unrelated type, an undeclared dynamic column (U-11), and until #6268 a conversion around the member. Master ignores every measured one, for `Set` and `Ignore`. The classic `Set` writes the undeclared dynamic column and throws for the others measured.

- **rejected, option A:** keep master's silence. No code. A `Set` with such a selector still loses the user's value.
- **chosen, option B (user, 2026-12-24):** `Set` fails with an error naming the selector, before any command is sent; `Ignore` stays silent, since ignoring a member that is not a column asks for nothing. The descriptor is needed, so the check is one method in `EntitySetterBuilder`, called by the three builders after `Parse`. For a column the entity type has no accessible member for, the check does not build an access expression, which mostly throws (U-13), and no selector counts as naming the column (L-7); the error is a `BuildSequenceResult.Error` with a text in `ErrorHelper`. Changes shipped behaviour for code that has such a `Set` today, for example generic code that sets a member some entities do not map. No order with #6268 is needed: an error replaces a lost value, and #6268 later turns the conversion case into a write.
- **rejected, option C:** both fail. Also breaks generic code that ignores members not mapped on every entity.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/EntityBuilderParser.cs:Canonicalise` — maps the body through a new private `ToEntityMember`; summary updated.
- E-2 `Source/LinqToDB/Internal/Linq/Builder/EntitySetterBuilder.cs:BuildInsertSetter` — comment only: it states that `Canonicalise` equals `fieldLambda.GetBody(entityParameter)`. Also the check of D-3, a new method.
- E-3 `Tests/Linq/Update/EntityBuilderSelectorTests.cs` — new fixture; the three statements share one selector path and one set of models.
- E-4 `Source/LinqToDB/Internal/Linq/Builder/EntityUpdateBuilder.cs` — calls the check.
- E-5 `Source/LinqToDB/Internal/Linq/Builder/EntityInsertBuilder.cs` — calls the check.
- E-6 `Source/LinqToDB/Internal/Linq/Builder/UpsertBuilder.cs` — calls the check for the root and both branches, before the native / MERGE split.
- E-7 `Source/LinqToDB/Internal/Common/ErrorHelper.cs` — the error text.
- E-8 `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — declares the constant of E-7 (A-1).
- E-9 `Tests/VisualBasic/Tests.vb` — a model whose property implements an interface member under another name (A-2).

## P7 Impact map (M/L)

- `Source/LinqToDB/Internal/Linq/Builder/EntityBuilderParser.cs:50`, `:53` — `Set` / `Ignore` of standalone Insert, Update and the Upsert branches; `git grep Canonicalise` over `Source` and `Tests` finds these and the next row only — covered by E-1
- `Source/LinqToDB/Internal/Linq/Builder/UpsertBuilder.cs:488`, `:491` — root `Set` / `Ignore` of Upsert — covered by E-1
- `Source/LinqToDB/Internal/Linq/Builder/EntitySetterBuilder.cs:57`, `:60`, `:111`, `:114`, `:117` — readers of the canonical form for Insert, Update and MERGE; compare structurally, unchanged — covered by E-1
- `Source/LinqToDB/Internal/Linq/Builder/UpsertBuilder.cs:129`, `:136-137`, `:150`, `:162-163` — readers on the native Upsert path, unchanged — covered by E-1
- `Source/LinqToDB/Internal/Linq/Builder/EntitySetterBuilder.cs:51` — comment repeats the old definition of `Canonicalise`; `UpsertBuilder.cs:120-126` describes the shape only and stays true — covered by E-2
- `Source/LinqToDB/Internal/Linq/Builder/UpsertBuilder.cs:583` `TryParseMatchColumns` — builds its own paths with `RebaseRoot`, never calls `Canonicalise` — deferred: not a `Set` / `Ignore` selector, L-2
- `Source/LinqToDB/Internal/Linq/Builder/EntitySetterBuilder.cs:138` `SplitMemberPath` — splits an explicit implementation's name — deferred: fails without any selector, follow-up (P3)
- `Source/LinqToDB/Internal/Linq/Builder/Visitors/ExposeExpressionVisitor.cs:347` `HandleSqlProperty` — turns `Sql.Property` into a member access before the parser runs; a real column gives its own `MemberInfo`, a dynamic one a `DynamicColumnInfo` whose reflected type is the entity, which `GetMemberEx` returns as is (U-6, U-11) — out-of-scope
- `Source/LinqToDB/Internal/Extensions/ReflectionExtensions.cs` `GetImplementation`, `EqualsTo`, `GetMemberEx` — called, not changed; their other callers are untouched — out-of-scope
- Open PR #6268 — edits `Canonicalise` (drops conversions) and `BuildBindings`; composes with E-1, textual conflict expected — deferred: whoever merges second applies both to the body
- Branch `issue/5650-entity-update-concurrency-fetch` @`bd8a5135d6` — its `ToEntityMember` / `UseEntityMembers` become redundant; its rule misses U-2's shape and nested owners, so `Set` / `Ignore` there still drop silently for them. On 2026-12-24 its session reported an uncommitted fix of these two and of the conversion case in its worktree — deferred: by the user's decision the mapping stays in this branch and is removed from #5650 after the merge
- Query cache — the configure lambda is part of the compared expression as before; the mapping runs at build time — out-of-scope
- Remote context — builders run on the client and send the finished statement; no contract carries a selector — out-of-scope

## P8 Test obligations (M/L)

All in `EntityBuilderSelectorTests`. The behaviour is decided in the shared builder, so SQLite, direct and remote; DuckDB carries the MERGE lowering that SQLite does not have. In every arm the item, stored and set values differ.

- TO-1 `Update`: `Set` and `Ignore` through an interface constraint, through an explicit cast to the interface, through `as`, and through an overridden property. The mutations "the cast stays" and "`as` stays" turn those arms red — providers: AllSQLite — proof: red→green
- TO-2 `Insert`: `Set` and `Ignore` through an interface constraint and an overridden property — providers: AllSQLite — proof: red→green
- TO-3 `Upsert` native: the same four, at the root and in the branches, each over a missing and an existing row — providers: AllSQLite — proof: red→green
- TO-4 `Upsert` lowered to MERGE (bulk source): the same four over a missing and an existing row — providers: AllDuckDB — proof: red→green
- TO-5 base class from another assembly (`Tests.Model.PersonBaseExternal` with `IMappedId`): `Set` and `Ignore` in `Update`; the mutation "`GetImplementation` only" turns it red. A second entity hides the property with a `new` one of another type: `Ignore` through the interface leaves that column in the statement; the mutation "any property type counts" turns it red (control, green on master) — providers: AllSQLite — proof: red→green
- TO-6 nested column in `Update`, `Set` and `Ignore`: owner an interface member, owner an overridden property, each with a property leaf and a field leaf; a leaf named through an interface, and an owner that is a member of a covariant interface (the mutation "an owner keeps its type" turns it red). The mutation "map only properties" turns the field arms red, "map only the outermost member" the owner arms — providers: AllSQLite — proof: red→green
- TO-7 selectors that name no column. `Set` fails with the text that names the selector: a `[NotColumn]` member in `Update`, `Insert`, and each of the three `Upsert` lists (root, insert branch, update branch); in `Update` also an undeclared dynamic column, a cast to an unrelated interface, and a cast to an unrelated class with a property of the column's name. No error: `Set` on the key in `Update`, a root `Set` on a `SkipOnInsert` column in `Upsert`, `Ignore` of a `[NotColumn]` member, and `Ignore` of an interface member of an array (the mutation "arrays are looked up" turns it red), and `Ignore` of an interface member whose only property on the entity has no getter (the mutation "no getter condition" turns it red). `Set` through a covariant interface fails with the same text; the mutation "any property type counts" turns it red. The mutation "no assignability check" turns both cast arms red — providers: AllSQLite — proof: red→green
- TO-8 existing fixtures `EntityUpdateTests`, `EntityInsertTests`, `UpsertTests`, `FluentDynamicMappingTests`, `InterfaceTests`: green, baselines unchanged against a master run — providers: SQLite.MS, DuckDB — proof: characterization
- TO-9 a property hidden with `new` of the same type, through a base-class constraint: `Set` and `Ignore` in `Update` — providers: AllSQLite — proof: red→green
- TO-11 an interface member implemented under another name (VB): `Set` and `Ignore` in `Update`; the mutation "`EqualsTo` only" turns it red — providers: AllSQLite — proof: red→green
- TO-12 the entity type is itself an interface that redeclares members of the interface the selector uses: `Set` and `Ignore` in `Update`; the mutation "interfaces are looked up in the map" turns it red — providers: AllSQLite — proof: red→green
- TO-13 an entity with a skipped column that is a private explicit implementation of its base class: `Set` of a nested column listed after it writes the value, `Set` of a `[NotColumn]` member fails with the D-3 text. The same over an inheritance base whose derived type has a skipped nested column. The mutation "no accessibility check" turns both red (only the second since A-4), "every nested path is accessible" the second — providers: AllSQLite — proof: red→green
- TO-10 an explicitly implemented interface property as a column, declared on the entity and inherited from a base class, next to a public property of the same name: `Set` and `Ignore` in `Update`, `Insert`, native `Upsert` and a MERGE; the mutation "`EqualsTo` only" turns it red — providers: AllSQLite, AllDuckDB — proof: red→green (A-4)

## P9 Verification gates

- G-01: pass — `EntityBuilderSelectorTests` on SQLite.MS, SQLite.Classic and DuckDB, direct and remote, `-c Testing` net11.0: 115 passed, 0 failed. The same tests on the unmodified `71cab9a256` library: 96 failed, 19 passed. The 19 are three `CreateDatabase` rows and the controls `Ignore_InterfaceMemberWithoutColumnAndGetter`, `Update_IgnoreInterfaceMemberBesideHidingColumn`, `Ignore_WithoutColumn`, `Set_ColumnTheStatementSkips`. Each mutation below was one switch in a copy of the library, run over the whole fixture on SQLite.MS and DuckDB; with no switch on, everything passed. After the last edit of `FindImplementation` the six switches of the mapping's lookup and type conditions were run again, the others were not: their code did not change.
  - TO-1 `Update_InterfaceMember`, `Update_CastToInterface`, `Update_AsInterface`, `Update_OverriddenProperty`: mutation "the cast stays" → `Update_CastToInterface`, `Update_AsInterface`, `Update_NestedColumnNamedThroughInterface`; "`as` stays" → `Update_AsInterface` alone; "class members are not mapped" → all six override and hidden-property tests; "`Ignore` is not mapped" → every test with an `Ignore` in `Insert`, `Update` or a branch.
  - TO-2 `Insert_InterfaceMember`, `Insert_OverriddenProperty`: "`Ignore` is not mapped" → both.
  - TO-3 `Upsert_InterfaceMember`, `Upsert_OverriddenProperty` (`atRoot` both ways): "`Ignore` is not mapped" → the branch arms; "root `Ignore` is not mapped" → the root arms.
  - TO-4 `UpsertAsMerge_InterfaceMember`, `UpsertAsMerge_OverriddenProperty`: the same two mutations.
  - TO-5 `Update_InterfaceMemberOfExternalBase`, `Update_IgnoreInterfaceMemberBesideHidingColumn`: "`GetImplementation` only" → the first; "any property type counts" → the second.
  - TO-6 `Update_NestedColumnOfInterfaceMember`, `Update_NestedColumnOfOverriddenProperty`, `Update_NestedColumnNamedThroughInterface`, `Update_NestedColumnOfCovariantInterfaceMember`: "map only properties" → the first two; "map only the outermost member" → these and the fourth; "the cast stays" → the third; "an owner keeps its type" → the fourth alone.
  - TO-7 `Set_WithoutColumn_Throws`, `Ignore_WithoutColumn`, `Set_ColumnTheStatementSkips`, `Ignore_InterfaceMemberWithoutColumnAndGetter`: "no assignability check", "any property type counts", and the check left out of `Update`, of `Insert`, of the `Upsert` root, insert branch and update branch (five switches) → the first; "`Ignore` is checked too" and "arrays are looked up" → the second; "a key is no column" and "a `SkipOnInsert` column is no column" → the third; "no getter condition" → the fourth alone.
  - TO-8 existing fixtures plus `InheritanceTests` and `IntervalTranslationTests`, SQLite.MS and DuckDB: 1133 total, 1054 passed, 79 skipped, 0 failed, the same as on the unmodified library.
  - TO-9 `Update_HiddenProperty`: "class members are not mapped" → red.
  - TO-10 `Upsert_ExplicitImplementation` and TO-11 `Update_InterfaceMemberImplementedUnderAnotherName`: "`EqualsTo` only" → both.
  - TO-12 `Update_InterfaceEntity`: "interfaces are looked up in the map" → red.
  - TO-13 `Set_BesidePrivateColumnOfBaseClass`, `Set_BesideColumnOfDerivedType`: "no accessibility check" → both; "every nested path is accessible" → the second.
  - `test-diff-sweep.ps1 -Repo . -IncludeWorkingTree`: chains 6 (two calls or a direct assertion on one line, as in `EntityUpdateTests`), nestedChains 0, narrowedSets 26, narrowedWithoutReason 26 (the reason is in the class remarks), attributePadding 1 (aligned with the neighbouring rows), issueNamedMembers 0, localModels 0, trailingWhitespace 0, the rest 0.
  - After the rebase onto `dcf7ee156e` (2026-12-25): the numbers are in plan `issue-fix-explicit-interface-columns`, P9. Swept with `test-diff-sweep.ps1 -Repo .` at `fad9f24c2c`: chains 8, nestedChains 0, narrowedSets 36.
- G-02: pass — after A-4 the whole SQLite.MS suite and the DML fixtures on DuckDB, with the numbers in plan `issue-fix-explicit-interface-columns`, G-01 and G-02. Before it, baselines of the TO-8 fixtures written with the unmodified library and with the fix: 548 files each, no difference. The new fixture adds files only.
- G-03: n/a — the one new declaration is in `LinqToDB.Internal` (E-8, A-1).
- G-05: pass — `LinqToDB.csproj -c Release -p:RunApiAnalyzersDuringBuild=true`, all target frameworks: 0 warnings, 0 errors. `Tests.csproj -c Release` for net10.0 and net462: 0 warnings, 0 errors.
- G-06: pass — `style-sweep.ps1 -Repo .` finds nothing, `git diff --check` is clean; every changed line belongs to an edit-point.
- G-07: pass — `git status` lists the nine files of P6 only.
- G-09: pass — adversarial read (a971c602b86135b8d) of the diff over `71cab9a256`, three rounds, P12 rounds 3 to 5; its findings are fixed or recorded, the form after round 5 was checked with its probes, not read again. A-4 was read in round 6. Commits `6f7daa2ad6` and `fad9f24c2c` hold the same hunks (compared per file). covers: A-1..A-4

## P10 Adjudicated (M/L)

- L-1 A property hidden with `new` of **another** type, selected through the base class, is ignored as on master (U-8). It is a different property of a different type, and `Set` could not bind its value.
- L-2 `Match` with a key named through an interface or an override is not recognised as the primary key (measured on master). The statement goes to MERGE: `The LINQ expression could not be converted to SQL` on SQLite, correct rows on DuckDB. `BuildUpdateSetter` compares the same unmapped key (`EntitySetterBuilder.cs:111`), so the key also stays in the MERGE `UPDATE SET`; the comment there says Oracle rejects that with ORA-38104 (not run). The same before and after this change; a follow-up. No issue exists for it.
- L-3 A field hidden with a `new` field, selected through the base class, is ignored as on master: fields cannot be overridden or declared by an interface, so they are not looked up.
- L-4 A non-public overridden property: `GetMemberEx` searches public properties. `TypeAccessor<T>.GetTypeMembers` lists public members and explicit interface implementations only, so such a property is not a column by attribute (read, not run).

- L-5 A `[ColumnAlias]` member: the mapping has no descriptor, so it does not know aliases. `Set` through one was ignored on master and is now the D-3 error; `Ignore` is ignored as on master. `Sql.Property` with the alias name works, and so does the classic `Set` (measured). A follow-up.
- L-6 An F# type whose explicit interface member reads another column than the one of its own name: the selector reaches the column of the interface member's name, as the classic `Set` does (measured). `EqualsTo` cannot tell this from the case of U-2.
- L-7 A column of a derived type of a TPH base does not count as named by any selector, although a cast names it: the D-3 error. The statements do not match a selector to such a column either: a written one fails on master already, with no selector, a skipped one loses the value without a word, and so does a written dynamic column of a derived type, where the classic `Set` writes the value (all measured). A private explicit implementation of a base class was here too until A-4.
- L-8 A covariant interface (`IHas<object>` over a `string` property): `Set` is the D-3 error and `Ignore` is ignored as on master. The value has the interface's type and does not bind to the member. #6268 converts the value in `BuildBindings`; once it is in, the type condition in `Canonicalise` can go. The same error for a nested column whose owner is a member of a covariant interface and is implemented by a base class of another assembly: `EqualsTo` does not match the two (measured); master ignored it.
- L-9 A user-defined conversion operator on a nested owner, `((IVer)(Other)x.Info).Version`, is dropped, and the selector names `Info.Version` (measured). The classic `Set` refuses it.

## P11 Amendments (M/L)

- A-1 (2026-12-24) — adds E-8. The plan took an `ErrorHelper` constant as needing no public API entry. A Release build with `-p:RunApiAnalyzersDuringBuild=true` failed on it with RS0016, and the neighbouring constants are declared in the same file. One line, no behaviour.
  - re-derives: P6 only. P7: none - searched `PublicAPI.*.txt` for `ErrorHelper`: every constant sits in the shared file, none in a per-TFM one.
- A-2 (2026-12-24) — after the adversarial read of the diff (P12 round 3): changes D-2 (`GetImplementation` before `EqualsTo`, `EqualsTo` over public properties only, interface and array owners, `as`), the check of D-3 (columns the entity type cannot name), TO-1, TO-5, TO-7; adds E-9, TO-11 … TO-13, U-13, U-14, L-5 … L-7.
  - re-derives: P7: none - searched `Source` for `GetImplementation(` and `UnwrapUnary(`: the diff adds a call of each and changes nothing in them, their other callers are untouched.
  - conventions: the VB model sits in the VB test project next to its other entities, everything else in the plan's own fixture. `testing.md` → *Test layout* read. Swept with `test-diff-sweep.ps1 -Repo . -IncludeWorkingTree` on `71cab9a256` plus the working tree: chains 6, nestedChains 0, narrowedSets 26, narrowedWithoutReason 26, attributePadding 1, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0.
- A-3 (2026-12-24) — after the reads of A-2 and of the first form of A-3 (P12 rounds 4 and 5): changes D-2 (getter condition; the type condition moved from the `EqualsTo` loop to `Canonicalise`; an interface owner goes through `GetMemberEx`), D-3 (wording), TO-5, TO-6, TO-7, TO-12, TO-13, L-7; adds L-8, L-9.
  - re-derives: P7: none - searched the diff: no new callee, `EqualsTo` and `GetMemberEx` were called before.
  - conventions: `testing.md` → *Test layout* read. Swept with `test-diff-sweep.ps1 -Repo . -IncludeWorkingTree` on `71cab9a256` plus the working tree: chains 6, nestedChains 0, narrowedSets 26, narrowedWithoutReason 26, attributePadding 1, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0.
- A-4 (2026-12-24) — after the fix of plan `issue-fix-explicit-interface-columns`, developed in the same working tree: the statements now write a column that is an explicit implementation, declared on the entity or inherited. Changes D-2 (`FindImplementation` ends with a search of the base classes, after `EqualsTo`: a proxy accessor of the entity wins over an explicit implementation further up), the check of D-3 (it asks `ColumnDescriptorExtensions.FindMember` of that plan instead of `GetMemberEx`), TO-10, TO-13, L-7. This branch needs that fix: without it `FindMember` does not exist and TO-10 fails with no selector at all.
  - re-derives: P7: the row of `SplitMemberPath` is closed by the other plan; otherwise none - searched `Source` for `GetImplementation(`: one more call in the same method.
  - conventions: `testing.md` → *Test layout* read. Sweep counts: see the other plan's G-01, one run over the shared working tree.

## P12 Critic verdict (M/L)

Round 1 (fable, 2026-12-24, before approval): **weak**. D-1 and the choice of `EqualsTo` over `GetImplementation` stand. It searched every reader of `Set` / `Ignore` in `Source` and confirmed that all go through `Canonicalise`.

1. A nested leaf that is a field keeps its owner unmapped, and a failed leaf drops a mapped owner. — upheld, measured. D-1 maps the owner of every member access; SC-4 and TO-6 have field arms.
2. More than one property of the owner's type can satisfy `EqualsTo`; reflection order decides, and a selector that matched on master may be redirected. — upheld for class members: D-2 now uses `GetMemberEx`. The redirect cannot happen (U-10). The interface side was first left as a limit, see round 2.
3. U-8 is a prediction, not a probe, and says nothing about the native Upsert route. — upheld; measured on all routes with the new rule, L-1.
4. No test fails alone for the non-public lookup, the removed cast, the unrelated interface, or an interface leaf. — upheld: TO-10, TO-1 (cast), TO-7 (independent of D-3), TO-6.
5. Option B of D-3 does not define "names no column" for key and skipped columns, and does not mention undeclared dynamic columns or the order with #6268. — upheld: defined in D-3, U-11 measured, no order needed; the check moved out of the parser (E-4 … E-7).
6. `Match` through an interface leaves the key in the MERGE `UPDATE SET`; Oracle rejects that. — upheld as a limit, L-2.

Round 2 (fable, delta, 2026-12-24): **weak**. The rule survives: no input found that makes it throw or redirects a selector that matched on master.

1. TO-7's unrelated-class arm cannot fail as written. — upheld: it asserts the value, and is a control under option A.
2. The interface lookup may pick a `new` property of another type; `Ignore` would then drop that column silently. — upheld: property-type condition added to D-2, measured (U-12), arm in TO-5.
3. Option B's definition has clauses without a test, and its check builds the access expression of skipped columns, which can throw for an explicit implementation inherited from a base class. — upheld: arms in TO-7; the check stops at the first match, and explicit implementations come last in the member list, so only an unknown selector reaches such a column. **Wrong**, see round 3 item 1.
4. Two shapes that stay ignored had no entry. — upheld: L-3, L-4.

Not re-attacked after round 2: the property-type condition of D-2, TO-5's second entity, TO-7, L-3, L-4.

Round 3 (opus, adversarial read of the diff, 2026-12-24): **weak**. A-1 **holds**: the line matches the constant, the shared file is right, nothing else public was added.

1. The check of D-3 throws for a skipped column whose member the entity type does not expose. A `Set` of a nested or dynamic column, which are listed after it, worked on master and failed. For a TPH base the error named an unrelated member. — upheld, measured: A-2, TO-13.
2. `EqualsTo` throws `NullReferenceException` for a setter-only property of the same name, also under `Ignore`. — upheld, measured: explicit implementations are now found by `GetImplementation`, so `EqualsTo` sees public properties only (A-2, TO-5). **Not enough**, see round 4 item 1.
3. `as`, a VB implementation under another name and a `[ColumnAlias]` member are not recognised, and `Set` says they name no column. — upheld for the first two: A-2, TO-1, TO-11. The alias is L-5.
4. An F# record's redirecting interface member reaches another column. — L-6, the limit of `EqualsTo`, same as the classic `Set`.
5. `Set_WithoutColumn_Throws` had no data source, so its cases shared one table in parallel, and its selector assertion was satisfied by the expression dump. — upheld: one test per data source, the whole sentence asserted.
6. The summary of `FindImplementation` was true for a base class of another assembly only. — upheld: rewritten.

Round 4 (opus, read of A-2, 2026-12-24): **weak**. A-2 **weak**: the shapes it was written for work, no selector that took effect before lost it or moved, but item 1 breaks SC-5.

1. A public property without a getter (an override or a `new` one) over a base class that implements the interface still gives `NullReferenceException`. — upheld, measured: getter condition back, A-3, TO-7.
2. A skipped column of a private base member can be named, through the interface; `Set` on it is an error while any other skipped column is silent. — the statement would lose the value, so the error stays: L-7. Matching such a column by its member was tried and taken back, see round 5.
3. `GetImplementation` accepts a property of another type for a covariant interface, and an `object` value then ends in a bare `ArgumentException`. — upheld, measured: A-3, TO-7, L-8.
4. A written dynamic column of a derived TPH type gets the D-3 error, and L-7 denied it. — L-7 corrected, a follow-up.
5. An interface entity that redeclares an inherited member is not mapped. — upheld, measured: A-3, TO-12.
6. Four statements were false: "no selector can name them", "arrays have no interface map", round 3 item 2 as closed, one new callee in A-2. — upheld, corrected in the code, the test comment and here.

Round 5 (opus, read of the first form of A-3, 2026-12-24): **weak**.

1. Matching a column without an access expression by its member lets a `Set` on a written dynamic column of a derived type be lost silently again, takes two unmapped members for columns, and throws for a column without a getter. — upheld, measured: the branch is gone, such columns are L-7.
2. The property-type condition also applied to an owner, so a nested path through a covariant interface stopped working. — upheld, measured: the condition moved to `Canonicalise`, TO-6.
3. An interface entity that redeclares a member with another type reaches the wrong column under `Ignore`. — upheld, measured: the same condition covers it.
4. L-7, L-8, D-2 and D-3 did not describe that code. — corrected.

Not re-attacked after round 5: the type condition in `Canonicalise` and its removal from the `EqualsTo` loop. The reader's own probes of rounds 2 to 5 were run again on the final form: every item upheld above is gone, and no exception type appears that master does not throw for the same input. The loop condition had become a duplicate: without it the fixture stays green, and the one shape left for it, an owner hidden by a property of another type, cannot be mapped on master either (`AmbiguousMatchException` with no selector).

Round 6 (fable, 2026-12-24, on the implemented delta, covers: A-4): **holds**. It walked re-implementation in a middle class and on the entity, a proxy accessor, a hidden public property, covariant interfaces, value-type, interface and abstract owners, and found no shape where the base-class search returns another member than the interface call runs. net462 was read, not run.
