# Work plan: feature-fix-repeated-subquery-insert — Repeated scalar sub-query in Value / Into inserts and InsertOrUpdate

**Tier:** L  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** feature/fix-repeated-subquery-insert
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

A scalar sub-query in a setter is attached as an `OUTER APPLY` to the FROM of the setter's query (`FirstSingleBuilder.CreateJoin`). The optimizer folds it back into a scalar when it is used once. Used twice, it stays a join, and two statement kinds then go wrong. Measured on master 2a1a7481b (CI library, `ci-lib-probe.ps1`), on SQLite, DuckDB, SqlCe, Access (LibRed and ACE), PostgreSQL 9.2 / 18, MySQL 8, Firebird 5, Oracle 11 / 23, DB2, Informix, Sybase, SQL Server 2022, the 2005 dialect on that server, SAP HANA, ClickHouse:

- **(A) `target.Value(…).Value(…).Insert()`, `db.Into(target).Value(…)`, `AsValueInsertable()`** insert one row per existing target row: 3 rows for a target of 3, none for an empty one, no error. Everywhere, without exception. `INSERT INTO Lg (K, V, V2) SELECT @K, x.Value, x.Value FROM Lg t1 LEFT JOIN It x ON …`. The same values through `Insert(() => new T { … })` insert one row. `InsertWithOutput` on the chain also names a missing alias (`t1.K`). On SqlCe one use is enough (`control-once` = 3 rows).
- **(B) `InsertOrUpdate` / `Upsert`** render their setters without the FROM, so the SQL names an alias that isn't there. Most providers refuse it. **MySQL stores a wrong value without an error**, because it writes the column bare: `ON DUPLICATE KEY UPDATE Value = Coalesce(Value, 1) + Coalesce(Value, 1)` reads the target's own column (60 stored, 20 is right; the insert half stores 2, 20 is right).
- **(C) A complex-type member**: `query.Into(target).Value(x => x.Name, x => new FullName { First = sub, Last = sub })` throws "Table not found", because `UpdateBuilder.ParseSet` builds the value with the target's context instead of the source's.
- **(D) `Upsert(….Update(v => v.When(…)))` whose condition uses a `SingleOrDefault()` over a key twice** throws "Table '[…]' not found" on every provider except native Access, before any SQL. The optimizer replaces the joined columns only inside the statement's `SelectQuery` (`EnsureReferencesCorrected`); `SqlInsertOrUpdateStatement.UpdateWhere` stands outside it, keeps the old column, and the join then looks unused and is removed. An explicit key selector (`Update.Keys`, built with `createColumns: false`) stands outside the query in the same way: LibRed and SqlCe throw the same error (probe5 `key-sel`).

## P2 Success criteria

- SC-1 A `Value` / `Into` / `AsValueInsertable` insert with a repeated sub-query inserts exactly one row with the right values, into an empty target and into one that has rows. → TO-1, TO-2
- SC-2 The same chain works with `InsertWithOutput` and with an identity target. → TO-3, TO-4
- SC-3 A complex-type member set from a repeated sub-query stores the right values, with a target-only insert (one row) and with a source query (one row per source row). → TO-5
- SC-4 `InsertOrUpdate` / `Upsert` with a repeated sub-query (one column, several columns, an aggregate) in the insert half, the update half, both, the key or `When` store the right value or, where the server has no such syntax, are refused; never a wrong value. → TO-6, TO-7
- SC-5 A statement that runs as separate UPDATE and INSERT commands keeps the SQL of a sub-query used only by the UPDATE. → TO-8
- SC-6 On MySQL a join left over in an `InsertOrUpdate` is refused instead of read from the target. → TO-9

## P3 Constraints & anti-goals (M/L)

- No SQL change for a sub-query used once, for `Insert(() => new T { … })`, for `query.Into(target)` with scalar members, for UPDATE, DELETE, MERGE.
- No change to public API outside `LinqToDB.Internal`: two additions there, listed in `PublicAPI.Unshipped.txt` (`ErrorHelper.MySql.Error_JoinInUpsertSetter`, `QueryHelper.IsUsedBySetters`). No new `SqlProviderFlags` member.
- `BasicSqlOptimizer.FinalizeInsert` is not touched.
- User-visible changes to state in the PR: extra rows are gone (A); MySQL wrong values are gone (B); native Access refuses the (A) shape ("Provider does not support subqueries in a SELECT without a FROM clause"), as it already does for one use, where it inserted wrong rows.
- Sybase and the SQL Server 2005 dialect render the FROM of the UPDATE half, so a sub-query used only there works through a join on master. It becomes repeated scalars, with the same rows. These are the two places where working SQL text changes (P10).

## P4 Unknowns (M/L)

- U-1 Does any provider render the FROM of an `InsertOrUpdate`? — yes, where the UPDATE is separate: emulation (`UpsertBuilder.WillEmulateInsertOrUpdate`: Access, SqlCe, Informix, PostgreSQL 9.2 / 9.3, SAP HANA with diverging halves, `When` on MySQL, Sybase, SQL Server 2005, Firebird 2.5) and `BuildInsertOrUpdateQueryAsUpdateInsert` (SQL Server 2005, Sybase). Never in the INSERT half. — resolved-by scout + probe
- U-2 Do kept joins work there today? — yes for a sub-query used only by the UPDATE or `When`: `oth-upd`, `oth-corr`, `oth-when-upd` on LibRed, `up-upd`, `up-row`, `up-corr` on PostgreSQL 9.2, Informix and HANA, `oth-when` on SqlCe (which has no scalar sub-queries, so a fold would break it). Every shape where the INSERT half uses the join fails. — resolved-by probe
- U-3 Is a folded sub-query that refers to the target row written correctly? — MySQL yes (`` `y`.`K` = `ItID`.`ParentId` ``, value right). SQLite, PostgreSQL 18, SQL Server 2022, Oracle 23, Firebird 5 write the table name where the target has an alias, so they refuse it already for one use (`SqlInsertOrUpdateStatement.GetTableSource` returns `noAlias = true`). DB2 and the SQL Server 2005 dialect do the same (`UPDATE ItID SET … (SELECT … = ItID.ParentId) FROM ItID t1`: "could not be bound"). A separate defect (P10). — resolved-by probe
- U-4 Which providers have already folded every reference? — only native Access (`deduplicate: true`). Sybase and SQL Server 2005 keep the join and are right for one column (`oth-upd`, `upd-first` on 2005); Sybase refuses `upd-max` ("You cannot use a derived table in the FROM clause of an UPDATE"), which the fold fixes. A folded single use already runs on both (`up-once-upd` = 10). — resolved-by probe5 (the first version of this row named Sybase wrongly; critic round 1)
- U-5 Does the empty source lose anything of the target? — hints, table options, names and temporal clauses live on the `SqlTable`, taken from `Into`; tags and query hints go through the builder; filters are disabled for the target. The mapping schema and translation modifier are kept by the `SelectContext(parent, body, innerContext, selectQuery, isSubQuery)` constructor (`SelectContext.cs:57`). — resolved-by scout + reading
- U-6 YDB: the probe table had no primary key, so (A) is not measured. YDB rewrites scalar sub-queries into CTEs (`YdbSqlOptimizer.MoveScalarSubQueriesToCte`) for UPDATE items only, and the initializer form gives it the same statement shape. `InsertOrUpdate` is not supported. — resolved-by probe (TO-1 runs on YDB; a gate needs a measured failure)
- U-7 A native upsert statement whose fold is refused by `IsValidQuery`, the one-record check or the provider's sub-query rules — the join stays and the outcome is today's: refused by the server, and by D-4 on MySQL. — resolved-by reading
- U-8 Where does the `When` failure of (D) come from? — not `JoinsOptimizer` (same failure with `UseOptimizeJoins(false)`), not `RemoveNonUsedOuterJoins` (EXISTS only); `ResolveWeakJoins` after the uncorrected `UpdateWhere`. — resolved-by probe5 `nojo-*` + reading; the fix run is the proof
- U-9 Does the join still stand as an unconditional OUTER APPLY when the fold looks at it? — yes, when the fold runs before `OptimizeApplyJoin` in the join loop. After it, a sub-query over a key is a LEFT JOIN with its condition moved into ON. — resolved-by reading (critic round 1)

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — `Value` gives an insert without a source query its own empty one

- **chosen:** in `InsertBuilder.Value`, when `Into` is the sequence itself, replace `QuerySequence` and the statement's `SelectQuery` once by a `SelectContext` over the target's context with a new empty `SelectQuery`.
- **rejected:** in `BasicSqlOptimizer.FinalizeInsert`, dropping the target from the FROM — the join hangs on the target's table source, and `OUTPUT` columns are already bound to it. In `Into` / `ExtractSequence` — changes `db.Into(t).Insert()` with no values, which reads the source row.
- **why this:** the initializer form does the same since #5420, so both forms give the same statement.
- **failure mode of the choice:** a value that legitimately reads the target's row would lose it. `Value` lambdas on `ITable` / `IValueInsertable` take no parameter, so none can.

### D-2 — `ParseSet` gets the value's context apart from the field's

- **chosen:** the overload called by `Value` and the private method take a value context; the other callers pass the context they pass today.
- **rejected:** building the complex value in `Value` before calling `ParseSet` — repeats the constructor matching.
- **why this:** D-1 alone leaves a complex member's sub-query joined to the target.
- **failure mode of the choice:** a caller passes the wrong one of the two. Only one call site differs.

### D-3 — The optimizer folds a scalar sub-query of an `InsertOrUpdate` whose join would be lost, before the APPLY is converted

- **chosen:** a separate step, `MoveUpsertJoinToSubQuery`, first in the join loop of `OptimizeJoins`. It takes an unconditional `OUTER APPLY` of the statement's own query and replaces every reference with a scalar when the statement is one command (`!WillEmulateInsertOrUpdate`), or when the INSERT half reads the join (`QueryHelper.IsUsedBySetters`). One column used once is left to `MoveSingleOuterJoinToSubQuery`, so its SQL doesn't change. It keeps the one-record, update-table, aggregate (`IsCountSubQuerySupported`) and `IsValidQuery` checks. A sub-query that reads the target row stays a join (`IsDependsOnOuterSources`): only the update half can read it, SQL Server 2005 and Sybase render that join, and a sub-query there would name the target by its table name (U-3). A sub-query with several columns stays a join too when any query in its FROM tree has a DISTINCT or a set operation, or when the tree has both a GROUP BY and an ORDER BY (`IsSameRowPerColumn`): every copy keeps one column, fewer columns have other distinct rows, and `SqlQueryOrderByOptimizer.CanRemoveOrderBy` drops the order of a query that is left with only an aggregate, at every level.
- **rejected:** listing the single shapes that go wrong at the top level (the first two versions of the several-column condition) — critic rounds 5 and 6 each found one more, the last one level down. The rule refuses more than it has to (a nested `Distinct()` measured right, probe13), but each refusal is master's behaviour. Relaxing the gates inside `MoveSingleOuterJoinToSubQuery` (the first version of this plan) — it runs after `OptimizeApplyJoin`, which has already turned a sub-query over a key into a LEFT JOIN with a condition, and it is shared with every other statement. Fold for every `InsertOrUpdate` — breaks `oth-when` on SqlCe and turns working joins into repeated scalars on LibRed, PostgreSQL 9.2, Informix, HANA (U-2). A separate query per half at build time — one `SelectQuery` serves both halves in the AST, the serializer and `DmlServiceBase`. Turning leftover joins into scalars at finalization — by then they are flattened into table joins that depend on each other. A provider flag for "renders the update's FROM" — new surface for two old dialects.
- **why this:** the join can't be rendered, so repeating the scalar is the only correct form.
- **failure mode of the choice:** the sub-query runs once per reference; a non-deterministic one (`Guid.NewGuid()`, `FirstOrDefault()` without an order) can differ between references. Today it doesn't run at all on one-command providers.

### D-4 — MySQL refuses an `InsertOrUpdate` whose setter still reads a join

- **chosen:** `MySqlSqlBuilder.BuildInsertOrUpdateQuery` throws `LinqToDBException` when an insert or update setter reads a source that is still joined.
- **rejected:** refusing any leftover join — a join read only by an explicit key selector renders correctly (critic round 1). In the shared builder for all providers — the others already refuse with the server's error, and SQL Server 2005 / Sybase render the join.
- **why this:** the only provider that turns the lost join into a wrong value. An association read in an update setter is the shape left (`up-assoc`: 30 stored, 10 is right).
- **failure mode of the choice:** the statement is refused before it is known whether the row exists, so an upsert that would only insert, and was right on master, is refused too (probe3 `up-assoc-1-50`, probe5 `corr-single-key-50`). A repeated sub-query that reads the updated row itself by its key was right on master in both cases, because the bare column names that row (`V = V + V`, probe13 `self-row-*`), and is refused too; SQLite, DuckDB and PostgreSQL 18 refuse it on master. A leftover join read by something else than a setter is still written without a table. `UpdateWhere` on MySQL goes through emulation, which has a FROM.

### D-5 — Column corrections reach `UpdateWhere` and the match keys

- **chosen:** `EnsureReferencesCorrected` also visits `SqlInsertOrUpdateStatement.UpdateWhere` and the value of each item of `Update.Keys` when the corrected query is the statement's own. A key taken from the insert setters holds a column of that query, which the visit leaves as it is.
- **rejected:** keeping the join alive in `ResolveWeakJoins` — the condition would still name a column that no longer exists.
- **why this:** the setters are corrected through the same pass; the condition was left out when `When` was added.
- **failure mode of the choice:** a correction that applies only inside the query changes the condition too. Both read the same sources, so there is no such correction.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Linq/Builder/InsertBuilder.cs:Value.BuildMethodCall` — D-1; pass the source context to `ParseSet`.
- E-2 `Source/LinqToDB/Internal/Linq/Builder/UpdateBuilder.cs:ParseSet` — D-2, both overloads and the private callers.
- E-3 `Source/LinqToDB/Internal/SqlQuery/Visitors/SelectQueryOptimizerVisitor.cs` — D-3 (`OptimizeJoins` + new `MoveUpsertJoinToSubQuery`; the column replacement at the end of `MoveSingleOuterJoinToSubQuery` moved into `ReplaceColumnsWithSubQueries`) and D-5 (`EnsureReferencesCorrected`).
- E-4 `Source/LinqToDB/Internal/DataProvider/MySql/MySqlSqlBuilder.cs:BuildInsertOrUpdateQuery` — D-4.
- E-5 `Source/LinqToDB/Internal/Common/ErrorHelper.cs:MySql` — the message of D-4.
- E-6 `Tests/Linq/Update/InsertTests.cs` — TO-1, TO-2, TO-4 … TO-6, TO-8 … TO-13.
- E-7 `Tests/Linq/Update/UpsertTests.Single.cs` — TO-7.
- E-8 `Source/LinqToDB/Internal/SqlQuery/QueryHelper.cs:IsUsedBySetters` — new helper of D-3 and D-4; public, because a provider's builder calls it.
- E-9 `Tests/Linq/Update/InsertWithOutputTests.cs` — TO-3.
- E-10 `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — E-5 and E-8.

## P7 Impact map (M/L)

- `InsertBuilder.cs:35,365,414,429,472` — readers of `QuerySequence`; `:414` and `:429` need it to be the statement's query, which D-1 keeps — covered by E-1
- `InsertBuilder.cs:226,240,270` — read `sequence.MappingSchema` / `CreateRef(sequence)` after the swap; the constructor of U-5 keeps the target's schema — covered by E-1
- `InsertBuilder.cs:451` — `InsertContext.SelectQuery` stays the target's query, as in the initializer form — out-of-scope
- `InsertBuilder.cs:111` — `Insert()` with no values reads the source; no `Value` call, so no swap — out-of-scope
- `UpdateBuilder.cs:615,677,686,959` — private `ParseSet` callers, same context for both arguments — covered by E-2
- `BasicSqlOptimizer.cs:121-142`, `BasicSqlBuilder.cs:613,643,1276` — an empty FROM gives `VALUES`, as the initializer form already does — out-of-scope
- `ClickHouseSqlBuilder.cs:488` — `VALUES` form drops a `WITH`; same for the initializer form — out-of-scope
- `MultiInsertBuilder`, `MergeBuilder`, `DeleteBuilder`, `InsertOrUpdateBuilder.cs:38,46,97` — call `ParseSetter`, unchanged — out-of-scope
- `SelectQueryOptimizerVisitor.cs:4081,4116` — the two call sites of E-3; `:4116` runs only for providers without APPLY or without conditionless joins — covered by E-3
- `SelectQueryOptimizerVisitor.cs:MoveSingleOuterJoinToSubQuery` — behaviour unchanged, only its tail is extracted; every other statement still goes through it alone — covered by E-3
- `SelectQueryOptimizerVisitor.cs:EnsureReferencesCorrected` callers — all statements; the new visit runs only for `SqlInsertOrUpdateStatement` — covered by E-3
- `ExpressionBuilder.SqlBuilder.cs:205-221` — the build-time check optimizes a clone of the bare `SelectQuery`, so the root is no `InsertOrUpdate` and the fold doesn't run; it is what refuses `upd-first` on Sybase, before and after — out-of-scope
- `SelectQueryOptimizerVisitor.cs:566` — `_updateTable` is not reset after the statement; the check at `:4732` stays — out-of-scope
- `DmlServiceBase.cs:101-209` — clones the statement; the INSERT step has no FROM, so it needs D-3's second condition; the UPDATE and SELECT steps keep theirs — covered by E-3
- `UpsertBuilder.cs:725` — `WillEmulateInsertOrUpdate` is the shared answer; the optimizer runs before the scenario is built and the statement already has its keys and `UpdateWhere` — covered by E-3
- `LinqServiceSerializer.cs:2888` — a remote context optimizes on the server from the same statement — out-of-scope
- `QueryRunner.InsertOrReplace.cs:47` — parameters only — out-of-scope
- `Tests/Linq/Update/MergeTests.Issues.cs:993` `MergeSubquery` — sub-query in the key, used by `Insert.Items` and `Update.Keys`, passes today because the same item is counted once; TO-6 has the key case — covered by E-3
- `MySqlSqlBuilder.cs:361` — covered by E-4

## P8 Test obligations (M/L)

- TO-1 `InsertValueRepeatingSubquery` and `InsertValueRepeatingSubqueryFirst`: `Value` twice with one `SingleOrDefault` sub-query, and with `FirstOrDefault` over one and over different columns, into an empty target (master: 0 rows) and into one with rows; asserts all rows of the target — providers: all, native Access `ThrowsForProvider`, for `First` Sybase too (master refuses it as well; the initializer form with `FirstOrDefault`, `Count`, `Max` works on all others, probe8, Firebird and YDB not measured) — proof: red→green
- TO-2 `InsertIntoRepeatingSubquery`: the same through `db.Into(target)` and `AsValueInsertable()`, empty target — providers: all, native Access `ThrowsForProvider` — proof: red→green
- TO-3 `InsertValueWithOutputRepeatingSubquery`: `InsertWithOutput` returns the one row — providers: the set of the sibling `InsertWithOutput` tests — proof: red→green
- TO-4 `InsertValueWithIdentityRepeatingSubquery`: empty identity target, one row with the returned key — providers: all but ClickHouse (no identity) and Oracle, native Access `ThrowsForProvider`; Oracle refuses `INSERT … SELECT … RETURNING` in the initializer form too — proof: red→green
- TO-5 `InsertValueComplexTypeRepeatingSubquery`: target-only (master: 0 rows into an empty target) and `query.Into(target)` (master: throws) — providers: all, native Access `ThrowsForProvider` for the first — proof: red→green
- TO-6 `InsertOrUpdateRepeatingSubqueryInInsert`, `…InUpdate`, `…InKey`: each half and the key, with the row absent and present, with a sub-query value and with none (the fallback), one column, several columns of one row, an aggregate — providers: `InsertOrUpdateDataSources`; exclusions only with a measured failure (SqlCe: no scalar sub-queries; DuckDB: none in `DO UPDATE SET`; Sybase: none in `VALUES`; native Access). SQL Server 2005: none in `VALUES` either, as the existing tests record; `up-once-1-50` ran its dialect on a 2022 server and says nothing about it. `InsertOrUpdateRepeatingSubqueryFirstInInsert` has `FirstOrDefault()` over two different columns, without Informix, which refuses a limited scalar sub-query (`IsSubQueryTakeSupported`, U-7) — proof: red→green
- TO-7 `Single_Set_RepeatingSubquery` and `Single_ConditionalUpdate_When_RepeatingSubquery` (a `SingleOrDefault` over a key, the shape of (D)) — providers: `Set` as TO-6; `When` all but DuckDB, native Access and SqlCe included (both run it as separate commands) — proof: red→green
- TO-8 `InsertOrUpdateRepeatingSubqueryInUpdateKeepsJoin`: other source table, update half only; asserts the value and that the UPDATE names the source table once — providers: LibRed, PostgreSQL 9.2 / 9.3 (Informix also names it in its EXISTS, so it has the value check of TO-6 only) — proof: control (mutation: drop D-3's condition, the assertion goes red)
- TO-11 `InsertOrUpdateRepeatingSubqueryOverTargetInUpdate`: two columns from a sub-query that reads the target row, with a match and with none — providers: those that write the update half with a FROM (LibRed, Informix, PostgreSQL 9.2 / 9.3, SAP HANA, SQL Server 2005, Sybase); the others refuse it before and after, SqlCe has no scalar sub-queries, the native Access driver crashes on the shape with every build (probe3), Firebird 2.5 not measured — proof: control (works on master; without D-3's condition red on SQL Server 2005 and Sybase, probe5 `corr-*`; the other four never reach the condition)
- TO-9 `InsertOrUpdateAssociationInUpdate`: for an association and for a repeated sub-query over the target's own table that reads the updated row, MySQL throws `LinqToDBException` and the row keeps its value (master: wrong value, 60 stored for the sub-query); the same statement with a constant setter succeeds — providers: MySQL, MariaDB, direct only (a remote context wraps the server's exception) — proof: red→green
- TO-12 `InsertOrUpdateRepeatingSubqueryOverSeveralColumns`: two columns of a `Distinct()` with an order and `Skip`, of an ordered `GroupBy`, of one nested under `Take` and under `AsSubQuery()`, and of a `Concat` under `SingleOrDefault()`, in the insert half; the statement is refused and no row is stored — providers: SQLite, LibRed, MySQL, MariaDB — proof: control (without D-3's condition on several columns every shape stores a wrong row on LibRed, all but the `Concat` on SQLite; probe10, probe11, critic round 6; on MySQL it is D-4's check of the insert setters that refuses)
- TO-13 `InsertOrUpdateRepeatingSubqueryOverGroupedQuery`: three columns of a `GroupBy` without an order, and one column of a `Distinct()` used twice, are still copied — providers: `InsertOrUpdateDataSources` without native Access, SqlCe, Sybase and SQL Server 2005 (no sub-query in `VALUES`) — proof: red→green; red too when the condition covers one column or every `GroupBy`
- TO-10 `InsertOrUpdateRepeatingSubqueryInKeySelector`: an explicit key selector that uses a `SingleOrDefault` over a key twice, row absent and present — providers: `InsertOrUpdateDataSources`, a gate needs a measured failure — proof: red→green on LibRed and SqlCe (probe5 `key-sel`); a statement that doesn't render the key value can't witness it

## P9 Verification gates

- G-01: blocked — waits for the full provider run in CI. Final tree, Testing, net11.0, SQLite.MS, DuckDB, SqlCe, Access.LibRed.Accdb, Access.Ace.OleDb with their remote contexts: 446 passed, 0 failed, 0 skipped, with the related existing tests. TO-1 `InsertValueRepeatingSubquery`, `InsertValueRepeatingSubqueryFirst`; TO-2 `InsertIntoRepeatingSubquery`; TO-3 `InsertValueWithOutputRepeatingSubquery`; TO-4 `InsertValueWithIdentityRepeatingSubquery`; TO-5 `InsertValueComplexTypeRepeatingSubquery`; TO-6 `InsertOrUpdateRepeatingSubqueryInInsert`, `InsertOrUpdateRepeatingSubqueryInUpdate`, `InsertOrUpdateRepeatingSubqueryInKey`, `InsertOrUpdateRepeatingSubqueryFirstInInsert`; TO-7 `Single_Set_RepeatingSubquery`, `Single_ConditionalUpdate_When_RepeatingSubquery`; TO-8 `InsertOrUpdateRepeatingSubqueryInUpdateKeepsJoin`; TO-10 `InsertOrUpdateRepeatingSubqueryInKeySelector`; TO-11 `InsertOrUpdateRepeatingSubqueryOverTargetInUpdate` (LibRed here); TO-12 `InsertOrUpdateRepeatingSubqueryOverSeveralColumns`; TO-13 `InsertOrUpdateRepeatingSubqueryOverGroupedQuery`. TO-9 `InsertOrUpdateAssociationInUpdate`, TO-6, TO-12 and TO-13 also ran on MySqlConnector.8.0: 91 passed, 0 failed. Probes 3, 4, 5, 8, 10 and 11, master against the final build: nothing that was right on master changed its result on SQLite, DuckDB, LibRed, PostgreSQL 9.2 / 18, Oracle 11, DB2, Informix, Sybase, SQL Server 2022 and its 2005 dialect. On MySQL 8 the only such change is D-4's refusal when the row is new. Those runs had the narrower condition on several columns; with the final one, probe13 (every stored row compared with the plain SELECT) on SQLite, DuckDB, LibRed, MySQL 8 and PostgreSQL 18 stores no wrong row. Firebird 5, Oracle 23, SAP HANA and ClickHouse were measured before the condition was added. `test-diff-sweep.ps1` at `7c05cc79d`: chains 0, nestedChains 0, narrowedSets 6 (narrowedWithoutReason 0), throwsGates 6, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0
- G-02: blocked — baselines need CI on the PR
- G-03: pass — two `LinqToDB.Internal` additions, listed in `PublicAPI.Unshipped.txt`, used by TO-9 and TO-6; the Release build reports nothing
- G-04: n/a — additions only, no shipped member changes
- G-05: pass — final tree: `dotnet build Source/LinqToDB/LinqToDB.csproj -c Release -f netstandard2.0` and `Tests/Linq/Tests.csproj -c Release -f net10.0`, 0 warnings, 0 errors
- G-06: pass — only the files of P6; the tail of `MoveSingleOuterJoinToSubQuery` moved into `ReplaceColumnsWithSubQueries`, which the new step shares
- G-07: pass — nothing under `Tests/Tests.Playground`
- G-08: pass — `SelectQueryOptimizerVisitor` changes only for `SqlInsertOrUpdateStatement`; each new test is red on master or, by probe, without the condition it pins
- G-09: pass — `code-reviewer` read the diff on 2026-12-27; critic rounds 5 to 7 read what changed after it. `style-sweep.ps1` 0
- PR: [#6863](https://github.com/linq2db/linq2db/pull/6863), draft, merges before [#6743](https://github.com/linq2db/linq2db/pull/6743)

## P10 Adjudicated (M/L)

- A folded sub-query runs once per reference. The join has no place in a one-command upsert, so the choice is this or a refusal.
- Sybase and SQL Server 2005 dialect: a sub-query over another table, used only in the update half, changes from one join to repeated scalars, with the same result. Keeping the join would need a provider flag for "renders the update's FROM", and the insert half needs the fold on both anyway. The change also makes two refused shapes work: an aggregate on Sybase, the target's own table on 2005 ("The table is ambiguous" on master).
- Two `FirstOrDefault()` calls without an order become two `LIMIT 1` sub-queries, which may pick different rows. Without an order any row is a right answer, and on one-command providers the statement was refused before.
- A sub-query that refers to the target row is refused by SQLite, PostgreSQL, SQL Server, Oracle, Firebird and DB2, once or repeated, before and after (U-3). Its cause is the alias lookup, not the join: own issue. On MySQL a repeated one is refused by D-4 (master: an error, or a wrong value when the sub-query reads the target's own table). The fold would give the right value there, but it breaks SQL Server 2005 and Sybase, where the join works; once the alias lookup is fixed, the condition can go.
- An association read in an update setter stays refused, now on MySQL too, also when the row is new, where master inserted it correctly: its join is a table join, not a sub-query. Own issue.
- Native Access refuses (A). It refuses the initializer form and a single use as well.
- `First()` and `Single()` build a `CROSS APPLY` (`FirstSingleBuilder.cs:340`), which has to drop or fail the row when nothing is found. A scalar would store NULL instead, so the fold doesn't take them: used twice in a one-command upsert they stay refused, as on master.
- Several columns of one sub-query that has a `Distinct()`, a set operation or an ordered `GroupBy` anywhere in its FROM tree stay refused where the join can't be written, as on master. The body of a CTE is not part of that tree: it keeps all its columns, so each copy reads the same rows (measured with a distinct, grouped, limited and union body on SQLite and DuckDB, critic round 7). The `code-reviewer` found that the fold stored a wrong row for them (probe10: SQLite and LibRed stored `20/b` where the row is `10/b`, LibRed `10/10` where it is `10/a`); critic round 5 found the grouped one (probe11: `20/b` where it is `20/c`), round 6 the nested grouped one (`30/b` where it is `30/0`). The lost ORDER BY is a defect of its own, on master in a plain SELECT too, fixed by the open [#6736](https://github.com/linq2db/linq2db/pull/6736); once that is merged, the grouped condition can go. Wrapping the query first would not help as it stands: `MoveToSubQuery` leaves LIMIT outside and moves ORDER BY inside.

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

- Round 1 (2026-12-27, fable): **refuted**. Seven objections, checked against the logs and the code:
  - U-4, P3 and P10 said that Sybase had already folded; it keeps the join — rewritten.
  - `When` with a `SingleOrDefault` over a key used twice fails before any SQL — new (D), D-5, TO-7.
  - The fold ran after `OptimizeApplyJoin`, where the join is a LEFT JOIN with a condition — D-3 rewritten as a step of its own before it.
  - D-4 refused a join read only by a key selector — narrowed to setters.
  - Several columns, aggregates and two unordered `FirstOrDefault()` had no obligation or limit — TO-6, P10.
  - The `JOIN` count of TO-8 is wrong for Informix — provider list narrowed.
  - E-7 named a file that doesn't exist — fixed.
- Round 2 (2026-12-27, fable): **refuted**, on coverage; D-1, D-3, D-4 and D-5 held, and objections 1-4, 6 and 7 of round 1 are settled:
  - The two additions to `LinqToDB.Internal` were missing from `PublicAPI.Unshipped.txt` — E-10, P3, G-03.
  - The key selector stands outside the query like `When` — D-5 widened, TO-10.
  - SQL Server 2005, native Access and SqlCe were excluded without a measured failure — TO-6 and TO-7 run them; TO-1, TO-2, TO-4 and TO-5 assert the refusal of native Access.
  - Different columns of one row and `FirstOrDefault()` were untested in an upsert — TO-6.
  - `First()` / `Single()` and the build-time check had no line — P10, P7.
- Round 3 (2026-12-27, fable, delta of round 2's changes): **refuted**, on test gates; the key visit of D-5 held, nothing else of the statement stands outside the query:
  - Informix refuses a `FirstOrDefault()` in the insert half — moved to a test of its own, without Informix.
  - Sybase refuses the `FirstOrDefault()` insert — split off, `ThrowsForProvider`.
  - The local SQL Server 2005 runs are the dialect on a 2022 server — exclusions restored; round 2's objection was wrong.
  - TO-10 had no measurement — probe5 `key-sel` on master, five file databases.
  - SqlCe in `Single_ConditionalUpdate_When_RepeatingSubquery` is expected to pass by reading; the first test run decides.
- Between rounds (2026-12-27), found by the probe run with the built fix (probe5 on the SQL Server 2005 dialect), not by a critic: the fold took a working case away, a repeated sub-query that reads the target row in the update half — D-3's condition, U-3, P10, TO-11.
- Round 4 (2026-12-27, fable, delta: D-3's condition and TO-11): **weak**. The condition held; no shape found that it breaks against master.
  - MySQL's refusal of a repeated sub-query that reads the target row had no test — TO-9.
  - TO-11's comment and exclusions were not all measured — comment and TO-11 reworded; Firebird 2.5 stays unmeasured.
  - Sharing a query in a local replaced every sub-query written twice in place — both spellings are kept in TO-6.
  - The condition was measured only through the build without it — probe5 `corr-*` runs again on the new build (SQL Server 2005, Sybase, MySQL).
- Diff read (2026-12-27, `code-reviewer`, before the push): the fold stored a row that isn't in the source for several columns of a `Distinct()` or a set operation — D-3's condition on several columns, TO-12, P10. The refusal test ran on remote contexts, which wrap the exception — TO-9.
- Round 5 (2026-12-27, fable, delta: the condition on several columns): **refuted**. It missed a grouped query with an order — added, TO-12. The wording for set operations was too wide (`FirstOrDefault()` over one still works) — D-3, P10.
- Round 6 (2026-12-27, fable, delta: the condition with the grouped case, D-4's wording, gates): **refuted**. The other shapes and everything that was right on master held:
  - A grouped query one level below the top lost its order in a copy (measured on SQLite, DuckDB, LibRed) — D-3's rule now covers the whole FROM tree, TO-12.
  - D-4's check of the insert setters had no test — TO-12 runs on MySQL and MariaDB.
  - D-4's refusal of a new row was missing from P10, and of a sub-query over the updated row itself from D-4 — both added, the second measured (probe13).
  - Nothing kept the condition from growing too wide — TO-13.
  - G-08 claimed more than was run — reworded.
- Round 7 (2026-12-27, fable, delta: `IsSameRowPerColumn`, TO-12, TO-13, wording; committed as `7c05cc79d`): **weak**, on evidence only. The rule held: about 40 more shapes (window functions, CTEs, joins, APPLY, HAVING, aggregates, sub-queries in columns and predicates) on SQLite, DuckDB and LibRed, no wrong row, nothing refused that was right on master:
  - TO-12 accepted any exception on MySQL — it asserts D-4's message there.
  - P10 said "at any level", but a CTE body isn't walked — reworded, with the measurement.
  - TO-12 on MySQL and TO-13 on a server had not run — run, G-01.
