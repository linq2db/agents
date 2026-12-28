# Work plan: feature-fix-entity-setters-without-set-accessor — entity setters for members without a set accessor

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-27  ·  **Branch:** feature/fix-entity-setters-without-set-accessor
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`table.Update(item, u => u)`, `table.Insert(item, i => i)` and the merge form of `Upsert` build their setter with `Expression.Bind`. That factory refuses a member without a set accessor, so an entity with get-only properties fails before any SQL is built: "Property 'Int32 Id' has no 'set' accessor". It hits every F# record without `[<CLIMutable>]` and every C# class with a primary constructor and get-only properties.

Measured on master, SQLite, 2026-12-26: both `Update` and `Insert` throw for a class and for an F# record. SQLite refuses the merge form for every type, so that part is measured by TO-3 on SQL Server, Oracle, PostgreSQL and Firebird. The single-row `Upsert` that needs no merge, and the optimistic update and delete helpers, work.

## P2 Success criteria

- SC-1 `Update(item, …)` with and without `Set` / `Ignore` works for an entity with get-only members  → TO-1
- SC-2 `Insert(item, …)`: the same  → TO-2
- SC-3 `Upsert` of a list, which is lowered to a merge: the same  → TO-3
- SC-4 nested complex columns still reach their own column  → TO-4

## P3 Constraints & anti-goals

- SQL text and column order of entities that work today don't change.
- No change of `SqlGenericConstructorExpression` or of the setter parser.
- No public API change.

## P4 Unknowns

- U-1 Does a later stage turn the constructor back into `Expression.Bind`? — resolved-by probe: the statements run; `EntityConstructorBase.cs:595` binds only when a row is materialized
- U-2 Which flags did the conversion from `MemberBinding` give the assignments? — resolved-by reading `SqlGenericConstructorExpression.cs:160-195`: `isMandatory: true, isLoaded: false`, and a nested constructor of the member's type for `MemberMemberBinding`; the new code writes the same

## P5 Decisions

### D-1 — build the constructor expression directly

- **chosen:** `EntitySetterBuilder.BuildConstructor` returns `SqlGenericConstructorExpression` with its assignments, one nested constructor per complex member
- **rejected:** bind through a fake `MemberInfo` with a setter, as `DynamicColumnInfo` does — the parser matches members by `MemberInfo`, so the fake would have to be resolved back
- **rejected:** use constructor parameters for such entities — an entity setter names columns, and not every column is a constructor parameter
- **why this:** the bindings were only an intermediate form that `SqlGenericConstructorExpression` unpacked at once; nothing ran them
- **failure mode of the choice:** the flags must stay equal to the ones of the binding constructor (U-2)

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/EntitySetterBuilder.cs:BuildBindings` — replaced by `BuildConstructor`, used by `BuildInsertSetter` and `BuildUpdateSetter`
- E-3 `Tests/FSharp/UpdateTest.fs`, `Tests/Linq/Linq/FSharpTests.cs` — an F# record
- E-2 `Tests/Linq/Update/EntityUpdateTests.cs`, `Tests/Linq/Update/EntityInsertTests.cs`, `Tests/Linq/Update/UpsertTests.Enumerable.cs` — tests

## P7 Impact map

- `EntityInsertBuilder.cs:51` — `Insert(item, …)` — covered by E-1
- `EntityUpdateBuilder.cs:73` — `Update(item, …)` — covered by E-1
- `UpsertBuilder.cs:337`, `:355` — the merge form of `Upsert` — covered by E-1
- `UpsertBuilder.cs:129-165` — `InsertOrUpdate` form of `Upsert`: uses `FindOverride` / `IsIgnored` only, no bindings — out-of-scope
- `ConcurrencyExtensions.cs:326` — binds the lock columns of an optimistic operation; its row version columns have a setter or the call is refused earlier; the helpers work for a get-only entity (probe) — out-of-scope
- `UpdateBuilder.ParseSet` / `ParseSetter` — read `Assignments` with `MemberInfo`, for which E-1 gives the same values as before — covered by E-1
- Open pull request #6268 edits the same line for `Sql.Property` setters: a small conflict for whichever lands second — deferred: resolved at that merge

## P8 Test obligations

- TO-1 `EntityUpdateTests.GetOnlyMembers`: a plain update, and one with `Set` and `Ignore` — providers: all, direct and remote — proof: red→green
- TO-2 `EntityInsertTests.GetOnlyMembers`: the same for insert — providers: all, direct and remote — proof: red→green
- TO-3 `UpsertTests.Enumerable_Upsert_GetOnlyMembers` — providers: every one that has `InsertOrUpdate`, with the refusal asserted where the merge form isn't supported — proof: red→green on SQL Server 2022, Oracle 23, PostgreSQL 18 and Firebird 5; characterization on the providers that refuse it
- TO-5 `FSharpTests.InsertAndUpdateRecordObject`: an F# record, plain and with `Set` / `Ignore` — providers: all, direct and remote — proof: red→green (also probed on SQLite)
- TO-6 `EntityUpdateTests.NestedGetOnlyMembers`: get-only members of a nested object — providers: all, direct and remote — proof: red→green (also probed on SQLite)
- TO-4 the existing nested tests of `EntityUpdateTests` and `EntityInsertTests` — providers: all — proof: characterization

## P9 Verification gates

- G-01: pass, 2026-12-27, on `c6f6bb0e5` plus the diff — `EntityUpdateTests.GetOnlyMembers` (TO-1), `EntityInsertTests.GetOnlyMembers` (TO-2), `UpsertTests.Enumerable_Upsert_GetOnlyMembers` (TO-3), `Update_NestedColumn`, `Insert_NestedColumn` and the dynamic column tests (TO-4), `InsertAndUpdateRecordObject` (TO-5), `NestedGetOnlyMembers` (TO-6): 94 cases, 74 red on master, all green with the fix (SQLite.MS, DuckDB, ClickHouse.Driver, SqlServer.2022, Oracle.23.Managed, PostgreSQL.18, Firebird.5, YDB, direct and remote). Creating the Firebird database failed once in the master run, not in the fix run. `test-diff-sweep.ps1` at `340f3d786`: 1 nested chain (`UpdateTest.fs:161`, F#, in the style of its neighbours), 1 throws gate (`UpsertTests.Enumerable.cs:105`, the merge form a provider refuses); every other count 0
- G-02: pass, 2026-12-28 - full CI green; baselines [linq2db.baselines#2474](https://github.com/linq2db/linq2db.baselines/pull/2474) read: 323 new files, none changed
- G-03: n/a — no public member added or changed
- G-04: n/a — no public member added or changed
- G-05: pass — Release build of `Tests/Linq` (net10.0) without warnings; the change uses no new API, other targets by CI
- G-06: pass — the diff touches only the lines of the edit-points; `style-sweep.ps1` at `340f3d786`: 0 findings
- G-07: pass — nothing under `Tests/Tests.Playground` changed
- G-08: n/a
- G-09: pass — `code-reviewer`, 2026-12-26: answered in P12 round 1

## P10 Adjudicated

- The older nested tests run on SQLite only; TO-6 runs everywhere. When a provider that wasn't run locally fails it on CI, it is fixed here if the cause is small, else gated with an issue.

## P11 Amendments

_None._

## P12 Critic verdict

**Current verdict: weak**

**Round 1 (2026-12-26, `fable`) — weak.** The new constructor was found equal to the old one, and no other entry point binds a member of the user's entity. Objections: the red run of the merge form has to come from a provider that merges (P1, TO-3), and the plan lagged the tree by two tests (TO-5, TO-6, E-3). The independent read of the diff found no defect in the source.
