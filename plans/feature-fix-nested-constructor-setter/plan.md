# Work plan: feature-fix-nested-constructor-setter — a nested object built with its constructor is written

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-28  ·  **Branch:** feature/fix-nested-constructor-setter
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

A column group mapped to a nested object (`[Column("First", "Name.First")]`) can be set as a whole. When the setter builds that object with its constructor, as an F# record always does, the values are dropped: `Update(fun r -> { r with Name = { First = "x"; Last = "y" } })` leaves both columns as they were, and an insert writes NULL. When every value of the statement is dropped, it fails with "Update query has no setters defined".

`UpdateBuilder.ParseSet` pairs the field's assignments with the value's assignments only; constructor arguments are in `Parameters`.

Measured on master, SQLite, 2026-12-26, for `Update`, `Set`, `Insert`, insert from a query and `InsertOrUpdate`.

## P2 Success criteria

- SC-1 a nested object built with its constructor is written by `Update`, `Set`, `Insert`, insert from a query, `InsertOrUpdate` and `Merge`, C# and F#, at any depth  → TO-1
- SC-2 fields of a nested F# record that differ in case only reach their own columns, set one by one or copied whole  → TO-2
- SC-3 when a constructor call also has an initializer for the same member, the initializer wins, for the entity itself too, also when the member is inherited  → TO-3
- SC-4 an argument that belongs to no column is refused when a column would be left without its value; so is a value created by a method  → TO-4
- SC-5 a nested constructor in an output projection returns its values  → TO-5
- SC-6 a copy of a whole nested value gives the same SQL as before  → TO-6

## P3 Constraints & anti-goals

- A nested member initializer, a whole value of another row, `null` and a captured object give the same SQL as before.
- No public API change.

## P4 Unknowns

- U-1 Is a constructor argument's member known here? — resolved-by probe: yes; for an F# record the interceptor finds it by position
- U-2 Do C# positional records work as nested objects at all? — resolved-by probe: no, reading needs a parameterless constructor; same on master
- U-4 Does the parser see an F# copy of a nested record (`{ r with Name = { r.Name with Middle = "y" } }`) as a constructor call? — resolved-by test run: no, F# reads `r.Name` through a block variable used once per kept field, and the interceptor unpacked only blocks whose variables are used once; hence D-3
- U-3 Does refusing every unmatched argument break something that worked? — resolved-by probe: yes, a constructor call whose initializer sets every column; hence D-2

## P5 Decisions

### D-1 — pair arguments with fields in `ParseSet`

- **chosen:** the members of the value are its assignments, then the parameters whose member has no assignment, compared with `EqualsTo` (C# names an inherited member through its declaring class); the entity binding interceptor maps a constructor call first
- **rejected:** turn arguments into assignments in `SqlGenericConstructorExpression` — every reader of `Parameters` (materialization, comparison) would see another shape
- **rejected:** skip the interceptor — two fields that differ in case get one member, and one column gets the other's value (probed)
- **rejected:** run the interceptor on every value (the first version) — it rebuilds a copied whole value as a constructor call and matches it by name: a column got another one's value, and an unmapped member overwrote its column with NULL (probed)
- **why this:** `ParseSet` is the only place that splits a nested value into columns
- **failure mode of the choice:** a constructor that stores something else than its argument (`First = first.Trim()`) is written with the argument, as the top-level constructor setters already do

### D-2 — an argument without a member

- **chosen:** refused when some column of the object is left without a value and an argument has no member, or a member without a column; accepted when all have one. A static method is refused: it may change its arguments, and master lost them. In an output projection both sides are the same expression, so there a method is fine and only an argument without a member is refused
- **rejected:** ignore it — that is the silent loss of P1
- **rejected:** refuse always — breaks U-3
- **failure mode of the choice:** a constructor with an unrelated argument and a column left out on purpose is refused, and so is an argument of another type than its member (`int` for `int?`); the message names the argument and the way out

### D-3 — a nested copy

- **chosen:** the F# interceptor inlines a block variable used more than once when its value is a chain of member reads from a lambda parameter
- **rejected:** inline every block variable — a value with a function call would be evaluated once per use
- **why this:** reading a member path again gives the same column
- **failure mode of the choice:** a copy of a computed record (`{ (if c then a else b) with … }`) stays a block and is evaluated on the client, or refused in a setter, as on master

### D-4 — YDB insert from a query

- **chosen:** the select is aliased with the target's column names, as the comment on `SetInsertAliases` says; it used the member names, which hold a dot for a nested member, and YDB refuses that
- **rejected:** exclude YDB from the tests — inserting a nested object from a query would stay broken there
- **failure mode of the choice:** the YDB SQL of an insert from a query changes for every renamed column

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/UpdateBuilder.cs:ParseSet` — D-1 and D-2; `ParseSetter` takes its members the same way (SC-3)
- E-4 `Source/LinqToDB/Internal/Common/ErrorHelper.cs` — two messages
- E-2 `Tests/Linq/Update/NestedConstructorSetterTests.cs` — new fixture
- E-3 `Tests/FSharp/NestedRecordTest.fs`, `Tests/FSharp/Tests.FSharp.fsproj`, `Tests/Linq/Linq/FSharpTests.cs` — F# tests

- E-5 `Source/LinqToDB.FSharp/FSharpQueryExpressionInterceptor.fs:VisitBlock` — D-3
- E-6 `Source/LinqToDB/Internal/DataProvider/Ydb/YdbSqlOptimizer.cs:SetInsertAliases` — D-4

## P7 Impact map

- `UpdateBuilder.cs:702`, `:711` — `ParseSetter`, for every setter lambda of update, insert, `InsertOrUpdate`, merge and output — covered by E-1
- `UpdateBuilder.cs:984` — `Set(field, value)` — covered by E-1
- `InsertBuilder.cs:570` — `Value(field, value)` — covered by E-1
- `ExpressionBuilder.SqlBuilder.cs:1522`, `EntityConstructorBase.cs:985` — the other two places that run the interceptor, both for projections; a constructor that went through one of them is mapped by position already, and a second pass finds the same members — covered by E-1
- Projections with a nested F# copy: they ran on the client part and read the replaced column too; now that column is not read. Probed on SQLite — covered by E-5
- YDB baselines of inserts from a query into renamed columns change their aliases — covered by E-6
- `EntitySetterBuilder.cs` — nested values with assignments only — covered by E-1
- Branch `feature/fix-fsharp-record-copy-setters` edits `ParseSetter` in the same file: a small conflict for whichever lands second — deferred: resolved at that merge

## P8 Test obligations

- TO-1 `NestedConstructorSetterTests` `Update`, `Set`, `Insert`, `InsertFromQuery`, `InsertOrUpdate`, `Merge`, and the F# twins incl. a two-level record — providers: all, every merge provider for the merge — proof: red→green; `FSharpTests.UpdateFieldOfNestedRecord`, mutation `record-copy-not-inlined`; the inserts from a query on YDB, red before E-6
- TO-2 F# update of a nested record with fields `id` / `Id` — providers: all — proof: red→green, mutation: no interceptor
- TO-3 `InitializerWinsOverArgument`, entity and nested object, one member inherited — providers: all — proof: red→green, mutations `argument-beside-initializer`, `initializer-same-reflected-member`, `pair-same-reflected-member`
- TO-5 `Output`: a nested constructor in the projection, and an argument without a member refused — providers: the ones that return updated rows — proof: red→green, mutation `output-parameter-accepted`
- TO-6 `CopyOfWholeValue`, and the F# twins `CopyNestedRecord`, `CopyNestedRecordWithNamesThatDifferInCase` — providers: all — proof: control, mutation `interceptor-on-whole-value`
- TO-4 `ArgumentWithoutMember`: refused with a column left out, accepted with all set, and `ValueFromMethod` — providers: all — proof: red→green for the first half, control for the second; mutations: no refusal, refuse always, `argument-without-column-accepted`, `method-accepted`

## P9 Verification gates

- G-01: pass, 2026-12-28, on `c6f6bb0e5` plus the diff — `NestedConstructorSetterTests` (TO-1, TO-3 … TO-6) and seven tests in `FSharpTests` (TO-1, TO-2, TO-6): 274 cases, 232 red on master, all green with the fix (SQLite.MS, DuckDB, ClickHouse.Driver, SqlServer.2022, Oracle.23.Managed, PostgreSQL.18, Firebird.5, YDB, direct and remote); 11 mutations, each caught. `test-diff-sweep.ps1` at `ca0b8338d`: one narrowed set, its reason is above `[Test]`, every other count 0
- G-02: (pending) — baselines of the CI run
- G-03: n/a — no public member added or changed
- G-04: n/a — no public member added or changed
- G-05: pass — Release build of `Tests/Linq` (net10.0) without warnings on 2026-12-27, before the last edit to E-5 and the tests; the final code is built in Release by the CI run
- G-06: pass — `style-sweep.ps1` at `ca0b8338d`: 0 findings
- G-07: pass — nothing under `Tests/Tests.Playground` changed
- G-08: n/a
- G-09: pass — independent read of the final diff, 2026-12-27: holds

## P10 Adjudicated

- `{ r.Name with first = … }` of a nested record whose fields differ in case only throws, as on master.

## P11 Amendments

_None._

## P12 Critic verdict

**Current verdict: weak**

**Round 1 (2026-12-26, `fable`) — weak.** The refusal rule held. The lead, found by the independent read of the diff as well and reproduced: the interceptor ran on whole values and broke copies that master wrote correctly (D-1, TO-6). Other objections: output paths and the unchanged paths had no test (TO-5, TO-6), SC-2 and SC-3 were worded wider than the code (reworded; SC-3 now covers the entity), the message named nothing (E-4), TO-4 pinned the exception type only (pinned to the message). The diff read also found inherited members and an argument whose member has no column. The F# tests cover `Update`, `Set`, `Insert` and insert from a query; `InsertOrUpdate` and `Merge` are covered in C#, and both languages reach the same parser.
