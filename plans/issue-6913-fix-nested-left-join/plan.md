# Work plan: issue-6913-fix-nested-left-join — outer join lost when operators follow `DefaultIfEmpty` inside a `SelectMany`

**Tier:** L  ·  **Status:** implementing  ·  **Approved-at:** user, after critic round 2  ·  **Branch:** issue/6913-fix-nested-left-join
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

An F# `leftOuterJoin` followed by another join is emitted as `INNER JOIN`, so unmatched rows disappear without an error, with and without `UseFSharp()` ([#6913](https://github.com/linq2db/linq2db/issues/6913)). F# nests everything after `for o in os do` inside the collection selector: `X.SelectMany(a => a.Item2.GroupJoin(..).SelectMany(..), (a, r) => r)` with `Item2 = os.DefaultIfEmpty()`. Under a `SelectMany`, `DefaultIfEmptyBuilder` emits no join, only a `DefaultIfEmptyContext`, and `SelectManyBuilder` makes the join outer when it finds that context at the top of the collection. `Select`, `Join`, `GroupJoin` and `SelectMany` return a `SelectContext`, which hides it. The same cause gives [#5794](https://github.com/linq2db/linq2db/issues/5794) (F# trailing `join`) and [#6666](https://github.com/linq2db/linq2db/issues/6666) (C# `Select` after `DefaultIfEmpty()`). [dotnet/fsharp#20903](https://github.com/dotnet/fsharp/pull/20903) would have changed the tree F# builds and was closed without merging.

## P2 Success criteria

- SC-1 The queries of #6913 return the unmatched rows, with and without `UseFSharp()` → TO-1, TO-2
- SC-2 `Select`, `Join`, `GroupJoin` and `SelectMany` after `DefaultIfEmpty()` or `LeftJoin(pred)` inside a collection keep the unmatched rows → TO-3, TO-4
- SC-3 A collection whose outer join is hidden and whose operators cannot be moved throws instead of returning fewer rows → TO-5
- SC-4 A collection whose outer join is visible today keeps its SQL → TO-6
- SC-5 An uncorrelated chain is a plain `LEFT JOIN`, without `APPLY` or `LATERAL` → TO-7

## P3 Constraints & anti-goals (M/L)

- No public API outside `LinqToDB.Internal.*` changes.
- `Where` or `Skip` as the only operator after `DefaultIfEmpty()` is a different defect (extra rows) and keeps its behaviour here.
- The eager-load half of #6666 is not touched.
- User-visible: a hidden outer join with an operator that cannot be moved (`Take`, `Distinct`, `OrderBy`, `GroupBy`, set operations, indexed overloads, joins with a comparer) threw nothing and lost rows; it now throws.

## P4 Unknowns (M/L)

- U-1 Does a reference to the already built source survive `TryBuildSequence`? — resolved-by scout: `SourceAnchorContext` in `DistinctByBuilder` solves it for `Subquery`; the aggregate root needs the same answer
- U-2 Does Roslyn accept the pair as `ValueTuple` on every target framework? — resolved-by scout: `JoinBuilder.BuildTupleSelector` already builds it
- U-3 Does the walk have to look through an association member? — resolved-by scout: `ExpandToRoot` would create the association a second time, so associations end the walk and build as today
- U-4 Can the root build its own join below a hiding operator (for example under `AsCte`), so that a refusal by operator name is false? — resolved-by scout: yes, so the refusal reads a mark the root's builder sets on `BuildInfo`

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — move the operators out of the collection in `SelectManyBuilder`

- **chosen:** `s.SelectMany(a => root(a).Op(..), (a, r) => g(a, r))` becomes `s.SelectMany(a => root(a), (a, x) => (a, x)).Op(..).Select(p => g(p.Item1, p.Item2))`
- **rejected:** look for the context through `SelectContext` too — not enough, because a filter or a join above it would then be evaluated inside the outer join and the default row would still be lost or kept wrongly
- **rejected:** extend the F# flatten — leaves C# (#6666) and plain `DataConnection` use of F# broken
- **why this:** it is the LINQ definition of the query, and deeper levels go through the same builder
- **failure mode of the choice:** a query that builds today through the hidden form gets different SQL

### D-2 — refuse what cannot be moved

- **chosen:** throw when an outer join was requested, the root is hidden and the operators cannot be moved
- **rejected:** build as today — silently returns fewer rows
- **why this:** a wrong result without an error is the defect being fixed
- **failure mode of the choice:** a query whose lost rows nobody noticed starts to throw

### D-3 — remove the F# flatten

- **chosen:** delete `TryFlattenNestedGroupJoin` and `FlattenInvariantException` once the core handles the tree
- **rejected:** keep it as a first pass — two rewrites of one shape, and the F# one refuses correlated sequences (#5790) that the core one can translate
- **why this:** one implementation
- **failure mode of the choice:** the SQL of existing F# chains changes in aliases

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/OuterJoinCollection.cs:OuterJoinCollection` — new: finds the root and rebuilds the query with the operators moved out
- E-2 `Source/LinqToDB/Internal/Linq/Builder/SelectManyBuilder.cs:BuildMethodCall` — uses E-1 before building the collection; refuses a hidden root
- E-3 `Source/LinqToDB/Internal/Linq/Builder/SourceAnchorContext.cs:SourceAnchorContext` — moved out of `DistinctByBuilder.cs`; also answers for the aggregate root
- E-4 `Source/LinqToDB/Internal/Linq/Builder/DistinctByBuilder.cs:SourceAnchorContext` — nested class removed
- E-5 `Source/LinqToDB/Internal/Linq/Builder/BuildInfo.cs:RequestOuterJoin` — new mark, passed up the `SequenceInfo` chain
- E-6 `Source/LinqToDB/Internal/Linq/Builder/DefaultIfEmptyBuilder.cs:BuildMethodCall` — sets the mark where it leaves the join to the caller
- E-7 `Source/LinqToDB/Internal/Linq/Builder/AllJoinsBuilder.cs:BuildMethodCall` — sets the mark for outer joins
- E-8 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuilder.cs:ExpandToRoot` — private to internal
- E-9 `Source/LinqToDB/Internal/Common/ErrorHelper.cs:Error_OuterJoin_HiddenByOperator` — new message
- E-10 `Source/LinqToDB.FSharp/FSharpQueryExpressionInterceptor.fs:TryFlattenNestedGroupJoin` — removed, with `FlattenInvariantException`
- E-11 `Tests/Linq/Linq/DefaultIfEmptyTests.cs` — new tests
- E-12 `Tests/FSharp/LeftJoinTests.fs` — new tests, comments about the flatten
- E-13 `Tests/Linq/Linq/FSharpTests.cs` — drivers; gates of #5794 and #5790

## P7 Impact map (M/L)

- `Source/LinqToDB/Internal/Linq/Builder/SelectManyBuilder.cs` — the only reader of `GetDefaultIfEmptyContext` that decides a join type — covered by E-2
- `Source/LinqToDB/Internal/Linq/Builder/AllJoinsBuilder.cs` — `LeftJoin(pred)` leaves the join to the same `SelectMany` — covered by E-7
- `Source/LinqToDB/Internal/Linq/Builder/DistinctByBuilder.cs` — the existing user of the anchor context; `DistinctBy` tests run again because the shared class answers one more flag — covered by E-3
- `Source/LinqToDB/Internal/Linq/Builder/JoinBuilder.cs` — a `Join` inner side inside a `SelectMany` inherits the cardinality and the mark; no refusal follows, because the refusal also needs a root found on the outer chain — covered by E-2
- `Source/LinqToDB/Internal/Linq/Builder/CteTableContext.cs` — reads `GetSequenceExpression` as a null check only, so registering the rebuilt expression is harmless — out-of-scope
- `Tests/Linq/Update` — join types inside `UPDATE` / `DELETE` sources can change — covered by E-2
- Draft [#6735](https://github.com/linq2db/linq2db/pull/6735) — edits the same part of `SelectManyBuilder` — deferred: whichever merges second resolves a small conflict

## P8 Test obligations (M/L)

- TO-1 F# chains of #6913, #5794 and fsharp#20903 return the exact rows — providers: all — proof: red→green
- TO-2 the first query of #6913 without `UseFSharp()` returns 5 rows — providers: SQLite, DuckDB (a builder decision) — proof: red→green
- TO-3 one C# test per hiding operator (`Select` to a scalar and to an object, `Join`, `GroupJoin`, `SelectMany`) and per root (`DefaultIfEmpty()`, `DefaultIfEmpty(value)`, `LeftJoin(pred)`) — providers: all — proof: red→green
- TO-4 correlated `Join` and `GroupJoin` (inner source, inner key, composite key) match LINQ to Objects for a NULL key, under each `CompareNulls` mode — providers: all with correlated joins — proof: red→green
- TO-5 `Take` after `Select`, and `RightJoin(pred).Select(..)`, throw and name the operator — providers: SQLite (a builder decision) — proof: red→green
- TO-6 `Take(1)`, `Distinct()` and a `Join` on a key of the default row are right before and after — providers: all — proof: control
- TO-7 the SQL of the uncorrelated chains has `LEFT JOIN` and no `APPLY` / `LATERAL` — providers: SQLite, DuckDB, baselines of the rest — proof: red→green
- TO-8 a captured value inside a moved lambda gives different rows for different values — providers: all — proof: characterization
- TO-9 existing `DefaultIfEmpty`, F# join, `JoinToLimited`, `DistinctBy` and `Update` join tests stay green — providers: SQLite, DuckDB, native Access — proof: characterization

## P9 Verification gates

- G-01: partial — SQLite.MS and DuckDB, direct and remote, 2026-12-30: new and F# tests 536 total, 0 failed, 517 passed, 19 skipped (before the fix 102 failed with the same tests); related join, `DistinctBy` and `Update` tests 1189 total, 0 failed, 41 skipped. Release builds pass: `LinqToDB.csproj` `netstandard2.0` and `net10.0`, `Tests/Linq/Tests.csproj` `net10.0`. Pending: native Access, the other providers (CI)

## P10 Adjudicated (M/L)

- `root.Where(p)` alone and `root.Where(p).Select(f)` can return different rows: the first keeps master's behaviour (the filter lands inside the outer join), and fixing it changes the results of existing C# queries, so it is #6922.
- The left join before an inner join that rejects its unmatched row is now rendered as `LEFT JOIN … INNER JOIN` where master wrote `INNER … INNER` (for example `JoinOnInnerKeyAfterDefaultIfEmptyDropsUnmatchedRows`): same rows. Accepted by the user (2026-12-30); reducing it in `CorrectLeftJoins` is #6921 (Backlog).
- `DefaultIfEmpty()` on the inner side of a `Join` inside a `SelectMany` still loses rows: another cause (the inherited `SourceCardinality`), unchanged by this fix, so it is #6923.

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

- Round 1 (Fable): `refuted`. The lift was found right; refuted were declining unsupported operators back to the path that loses rows, and treating `DefaultIfEmpty` as the only root (`LeftJoin(pred)` leaves its join to the same `SelectMany`). Weak: the source reference under `CreateSubQuery`, no rule for a lifted build that fails halfway, NULL keys of a correlated `Join`, tests that could not be red. Answered by D-2, E-7, E-3, "once lifting starts the error is returned", and TO-4.
- Round 2 (Fable): `weak`. A: refusing by operator name rejects operators that work today. B: the anchor was specified for `GetContext` only. C, E: wrong red / control labels and gaps. D: `RightJoin` / `FullJoin` were lifted without defined semantics. F: over-scoped. Answered by U-4 and E-5 (a mark, not a name list), E-3, P8, D-2 (those two are refused), and P10 (`Where` alone is split out). This version was not reviewed again; the user approved it.
