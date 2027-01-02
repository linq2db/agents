# Work plan: issue-6336-fix-apply-in-join-condition — move a compared subquery out of outer join conditions on Oracle

**Tier:** L  ·  **Status:** implemented  ·  **Approved-at:** 2026-12-26 (the user, "Затверджую план")  ·  **Branch:** issue/6336-fix-apply-in-join-condition
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Tier L: the change is confined to the Oracle provider, but it rewrites the SQL of queries that already work there, and its scope is the user's choice. Base: `c6f6bb0e53`. "Prototype" below is E-1 … E-4 built in a scratch copy of `Source/` (gitignored `.build/.agents/src`); nothing in the repository was edited. An earlier design (a guard in the shared `SelectQueryOptimizerVisitor`) went through critic rounds 1–5 and is replaced by this one; it is a rejected alternative in D-1.

## P1 Problem

#6336: on Oracle 12+ this query fails with `ORA-01799: a column may not be outer-joined to a subquery`:

```csharp
from p  in db.Parent
from d  in db.Child.Select(x => new { x.ParentID }).Concat(from x in db.Child where p.ParentID == x.ParentID select new { x.ParentID })
from d2 in db.Child.Where(x => x.ParentID == d.ParentID).DefaultIfEmpty().Take(1)
from p2 in db.Parent.Where(x => x.ParentID == d2.ParentID).DefaultIfEmpty()
select new { p.ParentID, Other = (int?)p2.ParentID };
```

```sql
-- master: a scalar subquery inside the ON of an outer join
FROM P p CROSS APPLY ( … UNION ALL … ) d LEFT JOIN P p2 ON p2.ParentID = ( SELECT x.ParentID FROM C x WHERE x.ParentID = d.ParentID FETCH NEXT 1 ROWS ONLY )
-- wanted: the subquery is a column of a derived table, the ON compares two columns
FROM ( SELECT /*+ NO_MERGE */ ( SELECT x.ParentID … FETCH NEXT 1 ROWS ONLY ) as c1, … FROM P p CROSS APPLY ( … ) d ) t LEFT JOIN P p2 ON p2.ParentID = t.c1
```

Three ways lead a scalar subquery into the ON of an outer join (read in the code and traced in a scratch build):

1. **The optimizer merges a derived table whose column is a subquery.** `MoveSingleOuterJoinToSubQuery` (`SelectQueryOptimizerVisitor.cs:4655`) turns a one-row `OUTER APPLY` into a column, `MoveSubQueryUp` (`:2287`) or `JoinMoveSubQueryUp` (`:3020`) merges the derived table and substitutes the column where it is read. This is #6336, and also `let m = ….Max(…)` read by a later `LeftJoin`.
2. **`OptimizeApplyJoin` (`:1742`) turns `Where(x => x.Id == <subquery>).DefaultIfEmpty()` into a LEFT JOIN**, predicate included.
3. **The user writes it there**: `LeftJoin(c => c.Id == <subquery>)`, `FullJoin`, `RightJoin`, `join … on <subquery> equals …`, a filtered association.

What the server does with it (780 hand-written statements: 26 forms of the condition, three join kinds, plain / EXISTS / IN, with and without an APPLY; expected rows from PostgreSQL 16):

- Refused with ORA-01799 when a predicate has a column of the nullable side and a scalar subquery as separate operands (`=`, `<>`, `<`, `BETWEEN`, `LIKE`, `COALESCE(c.x, 0) = (…)`). Oracle 11: always. Oracle 12 and 23: as soon as an APPLY stands **anywhere in the statement** (another UNION branch, an EXISTS, a derived table).
- Not refused, but wrong rows: on 11 for some operands that mix the column with the subquery (29 of the 780 statements, 17 of them FULL JOINs). The list of those 29 is lost; measured again for A-9, plain arithmetic in a LEFT or RIGHT JOIN is right in all 8,438 statements, and wrong are the forms with a function around the subquery (`c.x - COALESCE((…), 33) = 0`, 62 of 148) and those beside or in a FULL JOIN (D-7). A-10: also wrong is anything computed from the subquery on the right side of an operation (`c.x - ((…) + 1) = 0`, `c.x - (…) * 2 = 0`, `c.x - (c.y - (…)) = 0`): the rows without a match are lost. On 12 and 23 none of the 380 statements without an APPLY, where the join is the only one, is wrong, whatever its kind. With a second join Oracle 12 returns wrong rows for 383 of 2,824 generated queries, Oracle 23 for 2 of them.
- Corrected 2026-12-27: this block said that 12 and 23 are wrong for 38 statements with a FULL JOIN alone. PostgreSQL refuses those 38, and the script compared their rows with its error text; with the rows of the hinted derived table as the reference they are right.
- Oracle 18 (A-9, measured on 18.4): wrong rows without an error for a single join as well, unless the condition also compares a column of each side. The subquery's value for the first row is used for every row. Of 500 statements without that equality 207 are wrong on 18 and 101 on 12, none on 23; of 5,880 with it none is wrong on 12, 18 or 23.
- Oracle 12 and 18 (A-10, review 6563854668): also with that equality the comparison with a subquery that has a row limit is ignored when the compared column comes from a derived table with a limit or a `DISTINCT` of its own (7 rows expected, 13 returned). Right on 23. The 5,880 statements of A-9 had only tables on the nullable side.
- Oracle 12 and 18, a defect without any join (A-10, #6959): a selected subquery with a row limit (`FETCH` or `ROWNUM`) that checks a column of the outer row with `IS [NOT] NULL` returns the value of another row, in a plain select list; 12 over one table, 18 over two (for some forms over one). It does not matter where the check stands: `x.a = p.a OR x.a IS NULL AND p.a IS NULL`, `<>` with its NULL checks, a condition of its own, a CASE, an EXISTS. `DECODE(p.a, …)` and `NVL2(p.a, 1, 0)` are right on both, and so is any OR without such a check. On 12 a limited subquery that reads the outer row only inside an EXISTS is wrong with any check.
- Accepted and right: `IN`, `NOT IN`, `EXISTS`, a preserved-side column, a constant, `IS [NOT] NULL`, an INNER JOIN. Corrected for A-10: a comparison with a preserved-side column can be wrong on 12, 18, 19 and 21 when the subquery reads the nullable side and the ON has another filter (MIN003 of the review); master's SQL, not changed here.

## P2 Success criteria

- SC-1 The query of #6336 runs on Oracle 12+ and returns the rows LINQ to Objects returns → TO-1
- SC-2 An outer join (LEFT, RIGHT, FULL) that compares its nullable side with a scalar subquery returns the right rows on every Oracle version, whichever of the three ways of P1 put the subquery there, except for the shapes of SC-5 → TO-2, TO-3, TO-4, TO-5, TO-7, TO-8, TO-14, TO-15, TO-17, TO-19, TO-20, TO-21
- SC-3 The same holds inside a subquery and in UPDATE, DELETE, INSERT and MERGE → TO-6, TO-11, TO-18, TO-20
- SC-4 What Oracle accepts and answers rightly keeps its SQL: INNER JOIN, `EXISTS`, `IN`, a subquery compared only with a constant, null or a preserved-side column → TO-9
- SC-5 The shapes the step cannot improve keep master's SQL, not worse: a subquery that reads both sides of the join, one that reads an outer row in a CROSS APPLY body or under a FULL JOIN, one that reads an outer row and has a query inside in an OUTER APPLY of a nested query (D-10, A-11), a row of several columns, a subquery inside a text template that is not an aggregate, and a join over a recursive reference → TO-10, TO-16, TO-18, TO-41, TO-42
- SC-8 On Oracle 12 and later a condition that also compares a column of each side keeps master's SQL and its rows, in a SELECT whose joins all stand in its own FROM, without an APPLY (D-6, A-9) → TO-23, TO-27; on Oracle 11 a subquery that reads an outer row keeps master's SQL → TO-24, and so does one in arithmetic with the column (D-7) → TO-8
- SC-9 No query that master answers rightly fails or is wrong after the change (A-10; broken before it by `IS NOT NULL` over the outer row on 11 and by a first row over a nullable key on 12 and 18). Nor does a query with the join in an `OUTER APPLY` of a nested query, which master refuses, return or change wrong rows (A-11) → TO-30, TO-32, TO-36, TO-42
- SC-6 No existing Oracle baseline changes, and no other provider's SQL → TO-13
- SC-7 A user's own hints and query names keep their meaning → TO-12

## P3 Constraints & anti-goals (M/L)

- Only files of the Oracle provider change, and one condition of `SqlQueryValidatorVisitor` that only a provider with `IsColumnSubqueryShouldNotContainParentIsNotNull` (Oracle 11) reads (A-10), so the SQL of every other provider is byte-identical.
- No change to the SQL AST, to `IDataProvider`, to `SqlProviderFlags`, to public API or to `PublicAPI.*.txt`.
- #6337 (UPDATE with a row and EXISTS) belongs to another session and branch. Do not touch it.
- No option is added.

**Known limits** (for the PR body's "Not covered"); all same as master unless said otherwise:

- A subquery that reads **both** sides of the join (`c.ChildID == db.Child.Where(y => y.ParentID == p.ParentID && y.ChildID <= c.ChildID).Max(…)`) cannot be a column of either side. ORA-01799 on 11, and on 12 and 23 beside an APPLY; right on 12 and 23 otherwise (8 shapes).
- A subquery that reads the row outside of a CROSS APPLY body it stands in, and one that reads an outer row in the ON of a FULL JOIN: ORA-01799 stays. The derived table would drop the connection (ORA-12537) or return wrong rows (D-5).
- A join in a recursive CTE member whose derived table would have to hold the recursive reference: Oracle does not allow the reference there (ORA-32042), so the subquery stays, SQL as on master. That SQL raises ORA-01799 on 11 and silently returns wrong rows in nine of ten shapes on 12 and in three of ten on 23 — an existing defect of the server.
- A row compared with a subquery (`Sql.Row(c.ParentID, c.ChildID) == (… select Sql.Row(…)).First()`): two columns cannot become one, so it stays. Right on 12 and 23; 18, 19 and 21 return wrong rows (every parent gets the child found for the first one, CI); ORA-01799 beside an APPLY; linq2db refuses it on 11.
- A subquery inside a text template (`[Sql.Expression("CASE WHEN {0} = ANY {1} …")]`) stays unless it is an aggregate: what the text does with the rows is unknown. SQL as on master.
- A text that uses an aggregate as rows: `CASE WHEN EXISTS {0} THEN 1 ELSE 0 END` over `Max()` becomes `EXISTS t.col`, ORA-00906 (TW5), unless the exception of D-6 keeps the subquery (A-9). Master answers it on 12 and 23, where the condition is always true, because an aggregate always has a row. `{0} = ANY {1}` over `Max()` stays right (TW4).
- A user's join hint that names a moved table (`USE_NL(p c)`) follows the table into the derived table (`USE_NL(t.p c)`), where the join it was meant for no longer is.
- Oracle 11 still refuses the exact query of #6336 with linq2db's own "Provider does not support CROSS/OUTER/LATERAL joins": a correlated UNION needs APPLY.
- On Oracle 11 a compared subquery that reads a row outside of the query that holds the join stays, and raises ORA-01799 as on master (N4, A-8). A derived table there cannot see that row (ORA-00904).
- On Oracle 12 and later a view can hide a join from linq2db, and the exception of D-6 then leaves the subquery in the condition: with an APPLY in the view ORA-01799 stays, and with a view that ends with a RIGHT JOIN as the left source Oracle 12 returns wrong rows or drops the connection. Both are as on master. With the derived table all 666 such statements are right on 12 and 23, but a view looks like a table.
- An outer join whose subquery reads the nullable side and is compared with a column of the preserved side keeps its SQL before and after this change (TO-9). On Oracle 12 52 of 756 such statements raise a client exception, on 23 none. With another filter in the ON 12, 18, 19 and 21 return corrupted values (MIN003 of review 6563854668, reproduced on 12 and 18; #6960). Measured remedy, not taken: also move when the subquery reads the nullable side and only the preserved side is compared; the tests of the PR stay green on 12 and both queries of the review are right.
- A RIGHT or FULL JOIN of two derived tables with a result selector: linq2db leaves in the subquery an alias that exists only inside of one of them, ORA-00904 on 12, 18 and 23 as on master (14 of 6,036 generated queries, A-10; #6929, every database).
- On 11 a FULL JOIN after an INNER JOIN, with arithmetic over a subquery in its ON, returns wrong rows before and after the move (12 of 1,300 generated queries; two more raised ORA-01799 before). A defect of its own, #6961.
- On Oracle 12 and later a view can also hide the limit or the `DISTINCT` of A-10.
- On Oracle 12 and later a subquery that reads a row outside of the query with the join and has a query of its own inside (a row limit, a derived table, a UNION) keeps ORA-01799 in an `OUTER APPLY` of a nested query, as on master (D-10, A-11). Some of these queries were right on `34c794f8ce`.
- A first row with a NULL check of the outer row that is still wrong, as on master: 109 of the 2,592 queries of D-8 on 12 and 15 on 18 (#6959; SUG004 of review 6578660414).
- On Oracle 12 and later, where the exception of D-6 keeps the subquery, two forms keep master's error, because linq2db writes a subquery in a comma list without its parentheses: `c.ChildID.In(<subquery>, 11)` (ORA-00907, IN2) and a row of two subqueries (ORA-00920 on 12, ORA-00907 on 23, CR8r). PostgreSQL refuses that SQL too.
- A table that `FOR UPDATE` locks stays out of the derived table (A-7), SQL as on master. Without `OF`, or with `OF` over both tables, the inline form raises ORA-02014 on 12 and 23 and ORA-01799 on 11. With `OF` over the outer table it runs on 12 and 23 with the rows of master, the silent wrong ones of P1 included: of five shapes run with this lock, 23 answers all five, 12 answers four and is wrong for a second left join compared with a subquery over the first joined table; 18 is wrong for the first shape too, a single left join without the equality of D-6 (CI, A-9; #6886); 11 answers one (a mixed operand) and raises ORA-01799 for the rest.
- A subquery that fails for a left row (a division by zero) now fails the query also when another predicate of the ON rules that row out; see the deltas below. On 11, and beside an APPLY, the query already failed with ORA-01799.
- With `OPTIMIZER_IGNORE_HINTS = TRUE` the hint of D-2 has no effect and the server can merge the table back. Probed on 23 with one query: right rows.
- Not measured locally: Oracle 19 and 21 (no containers here); 18.4 is measured since A-9. The gate's `Details` records that CI saw the failure on 12, 18, 19, 21 and 23, so CI is where TO-1 proves them.
- Existing defects this change does not touch, seen on PostgreSQL with master's SQL too: a left join is written before the table its condition reads (`FROM p, c LEFT JOIN o ON o.x = (… s.y …) INNER JOIN s`: "missing FROM-clause entry" there, ORA-00904 on Oracle, also where master stops at ORA-01799 first); chained FULL JOINs guard a member by the key of the first table and lose values; a RIGHT or FULL JOIN whose condition is constant false becomes `JOIN ( … WHERE 1 = 0 ) ON 1=1` and loses the preserved rows; a DELETE compares its target's keys directly and fails with ORA-00904 when the target sits in a derived table.

**User-visible deltas vs master** (Oracle only; 6,972 generated queries, all with a scalar subquery read by a join: 1,324 on 11 and 2,824 on each of 12 and 23):

- Errors become right rows: 911 queries on 11, 336 on 12, 264 on 23.
- Silent wrong rows become right: 383 on 12, 2 on 23.
- **None of these queries is right on master and wrong or failing after the change.** One hand-written shape is, when the statement has a second join: a subquery that itself fails for a row that another predicate of the ON rules out (`p.ParentID != 2 && c.ChildID == <max of ChildID + 0 / (ParentID - 2)>`) returns rows on 12 and 23 on master and raises ORA-01476 with the prototype. PostgreSQL raises the same error for master's SQL: the order of evaluation is not defined. The other way to such a failure, a subquery with two rows, is not reachable: linq2db builds `Single()` there as an APPLY. Repeated with the version before the clean-up of D-3 … D-5 on 14,560 older queries (1,600 on 11, 6,480 on each of 12 and 23): the same.
- Queries that were right get different SQL: 1,335 on 12 and 1,793 on 23, counted under the exception of A-8 (before it 1,468 and 1,926); under A-9 a single join without the equality is in this set again and a statement with several joins and the equality is out of it. Speed changes both ways (U-6): on 20,000 × 60,000 rows a full read is 3–5 times faster, a read of one group or of the first ten rows slower (0.7 → 4.6 ms and 0.4 → 12 ms on 23). D-6 says why they are not left alone.
- An error becomes a wrong result: 116 on 11, 62 on 12, 29 on 23, all with a FULL or RIGHT JOIN. They run into the existing defects above. In the previous version of the step 357 of 368 such queries returned what PostgreSQL returns for master's SQL, and PostgreSQL refuses the other 11.

## P4 Unknowns (M/L)

- U-1 What exactly the server refuses, and where an APPLY has to stand — resolved-by probe: the 780 statements of P1 and about 60 more by hand on 11, 12 and 23.
- U-2 Whether a derived table with the subquery as a column is right — resolved-by probe: **not without a hint**. The same 780 statements with a plain derived table return wrong rows in 174 / 112 / 103 cases on 11 / 12 / 23: the server merges the table back and loses rows for `<>`, `<` and mixed operands. With `/*+ NO_MERGE */` in it: no error and no wrong row in any of the 780 on any version.
- U-3 Which subqueries cannot be computed there — resolved-by probe: 720 statements whose subquery reads an outer row, 240 whose subquery reads only its own row or none, on 12 and 23. The 240 are all right. Of the 720, right in an OUTER APPLY and an EXISTS; in a CROSS APPLY body 22 of 30 per form drop the connection with the hint and 21 of 30 return wrong rows without it; as a SELECT column right on 23, while on 12 a FULL JOIN with anything but `=` drops the connection, including a mixed form that is right on master.
- U-4 Whether the generated SQL is right — resolved-by probe: the generated queries of P3, plus 520 hand-written ones on `Parent` / `Child` (rows compared with PostgreSQL): right on 11 / 12 / 23 in 116 → 260, 347 → 483 and 379 → 495 from master to the prototype. Worse: one, OR3 (P3). The rest are linq2db's own refusals on 11 (the same queries as on master), the limits above, six shapes only PostgreSQL refuses, and a comparison with `COUNT(*) / 2`, where Oracle does not divide integers as PostgreSQL does.
- U-5 Whether DML works — resolved-by probe: 162 statements (UPDATE, DELETE, INSERT, MERGE, with `Take`, through a CTE, control SELECTs), affected rows and stored values against PostgreSQL: right in 35 / 92 / 102 on master and 119 / 155 / 155 with the prototype, none worse. The step runs after `GetAlternativeDelete` / `GetAlternativeUpdate`, so the target is not inside the derived table and no exclusion is needed.
- U-6 Speed — resolved-by probe: `T6336BP` 20,000 and `T6336BC` 60,000 rows, indexed, best of 7, ms, inline / derived with the hint / OUTER APPLY. All rows: 12: 47 / 15 / 56, 23: 59 / 13 / 70. One parent: 0.4 / 0.6 / 0.3, 0.4 / 0.5 / 0.4. One group of 500: 0.6 / 4.1 / 0.7, 0.7 / 4.6 / 0.8. Driven by another table: 0.5 / 0.9 / 0.5, 0.5 / 1.0 / 0.5. First ten: 51 / 14 / 61, 0.4 / 12 / 0.5. EXISTS by key: refused / 0.7 / 0.8, refused / 11 / 0.7. Oracle 11 refuses the inline form; 35, 0.4, 2.5, 0.5, 0.9 and 35 ms with the derived table. One machine, small data.
- U-7 Cost of the step — resolved-by probe: 10, 20 and 40 left joins, each with its own subquery: 1.0, 1.6 and 4.3 ms of 37, 89 and 242 ms; 40 subquery columns read by 40 joins: 3.8 ms of 1,558 ms.
- U-8 Whether existing tests or baselines change — resolved-by probe: the suites of TO-13 with the prototype, on tests that still carry the gate: 1,004 / 1,015 / 1,020 tests on 11 / 12 / 23, 0 / 2 / 2 failures; each of the four is the gated #6336 test (direct and `.LinqService`), which now passes and so breaks its `[ActiveIssue]`. The SQL files the runs wrote: 482 of 489, 522 of 523 and 526 of 527 equal the repository's baselines; the seven on 11 are schema and create-table files that name the local user, the one on 12 and on 23 is the #6336 test, which had none.
- U-9 Whether each condition of E-1 is needed — resolved-by probe: every one switched off in turn, on 11, 12 and 23 with nothing else running on the servers (P8 names the test each breaks). Five conditions of the first version changed no result and were removed: a check for other tables of the same FROM, reuse of a derived table on the joined side, a second visit of CROSS APPLY bodies, a search in the shared optimizer, and a second check for `EXISTS` / `IN`. The SQL of the 6,972 queries stayed the same. The rules added after critic rounds 6 and 7 (one column, only aggregates out of a template, inner queries first, the recursive reference) each have queries that go from right to an error without them, and changed no SQL of the 6,972.
- U-10 Whether the hint survives the later passes and a remote context — resolved-by probe: the visitors copy `SqlQueryExtensions` in every mode (`QueryElementVisitor.cs`); a remote client finalizes the statement itself (`ExpressionBuilder.cs:665`) and `LinqServiceSerializer.cs:1809` sends the extension with its scope, arguments and builder type, as for a user's hint; the `.LinqService` cases of U-8 ran with it.
- U-11 What a user's `SubQueryHint` does on Oracle — resolved-by probe: linq2db ignores it there today (`BuildSubQueryExtensions` is not overridden), with the prototype too, also for the text `NO_MERGE`. `QueryName` and `QueryHint` render as before beside the derived table; table hints follow a moved table (`FULL(p)` becomes `FULL(p_1.p)`, `USE_NL(p c_1)` becomes `USE_NL(p_1.p c_1)`).
- U-12 Whether the planned tests are red on the committed `Parent` / `Child` rows — resolved-by probe: yes, per version in P8.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — One last step in Oracle's own optimizer

- **chosen:** the last thing `TransformStatement` does on every Oracle version is to walk the finished statement and move such subqueries out of the conditions.
- **rejected:** do not merge the derived table in `SelectQueryOptimizerVisitor` (the previous design, behind a provider flag) — measured: it sees way 1 of P1 only; the table it keeps is merged back by the server, so `!=` and mixed operands return wrong rows; on Oracle 12 a query that also has a user-written subquery goes from right to wrong; a DELETE whose target is in the kept table fails and needed an exclusion. It also changes an optimizer that every provider shares.
- **rejected:** turn the LEFT JOIN into `OUTER APPLY` as the last step on 12+ — measured: right rows, but it covers neither RIGHT, FULL nor Oracle 11, and its own APPLY makes the server refuse every other such join in the statement (D-2 of the previous design needed a statement-wide exception for that).
- **rejected:** keep the `OUTER APPLY` in `OptimizeApplyJoin` — covers way 2 only.
- **rejected:** refuse the query with a linq2db error — turns queries that work on 12 and 23 into errors.
- **why this:** at the end every way of P1 has the same form, so one rule covers them, and nothing after it can move the subquery back. `DuckDBSqlOptimizer.MoveOuterReferencesOutOfJoinConditions` is the same pattern.
- **failure mode of the choice:** a future rewrite added after `TransformStatement` would bypass it. Today only `FinalizeUpdate`, `FinalizeInsertOrUpdate` and the parameter ordering follow, and none touches a join (P7).

### D-2 — The derived table carries `/*+ NO_MERGE */`

- **chosen:** linq2db's own query-hint node, the one `NoMergeHint()` creates — a `SqlQueryExtension` with scope `QueryHint`, builder `HintExtensionBuilder` and the text `OracleHints.Hint.NoMerge` — attached to the derived table's `SelectQuery` instead of the statement; `OracleSqlBuilderBase` writes it after that table's `SELECT` with the standard `BuildQueryExtensions`.
- **rejected:** the public `NoMergeHint()` / `QueryHint` as they are — they put the hint on the statement, so it lands in the first `SELECT` of the text and says nothing about the derived table.
- **rejected:** scope `SubQueryHint` — a user's `SubQueryHint` lands on a `SelectQuery` too, so it would start to render on Oracle or need a check to tell the two apart, and PR #6448 uses that scope for its lock. No user call puts a `QueryHint` on a `SelectQuery` (`QueryExtensionBuilder.cs:173`).
- **rejected:** no hint — wrong rows (U-2).
- **rejected:** a `ROWNUM` column, which also stops the merge — right in the one form probed, but it adds a column to the SQL and stops the server from filtering inside the table.
- **rejected:** a new property on `SelectQuery` — an AST change for one provider.
- **why this:** it is Oracle's documented way to say it, and the extension list already travels with the query through cloning.
- **failure mode of the choice:** a server told to ignore hints (Known limits), and a remote client of this version whose linq2db server is older: that server renders the table without the hint.

### D-3 — Which subqueries move

- **chosen:** those of a predicate that also reads, outside of the subquery, a column of the join's nullable side: the joined source for LEFT, everything else for RIGHT, any for FULL. Only a subquery with one column moves. `EXISTS` and `IN` are not entered. A text template is entered, but only an aggregate without GROUP BY moves out of it.
- **rejected:** every scalar subquery in an outer join's condition — measured: right rows too, but it changes the SQL of 95 more hand-written queries (72 on 11), all right on master. An `=` against a constant, null or a preserved-side column is not refused.
- **rejected:** only predicates where the column and the subquery are separate operands, which is exactly what ORA-01799 names — measured: some mixed operands are accepted but return wrong rows on 11 (P1). Those that are right stay since A-9 (D-7).
- **rejected:** without the one-column check — measured: `Sql.Row(…) == (subquery)`, right on 12 and 23 on master, is refused by linq2db (`Inappropriate SqlRow expression`).
- **rejected:** no text template at all — measured: linq2db itself builds `.Day`, `.Second` … of a date as the template `EXTRACT(DAY FROM {0})`, so `c.ChildID == <max date>.Day` keeps ORA-01799 (TMa, TMb).
- **rejected:** every subquery limited to one row (`QueryHelper.IsLimitedToOneRecord`) out of a template — measured: the helper does not look at a join beside a `Take(1)` source, so `CASE WHEN {0} = ANY {1} …` raises ORA-01427 (OAa), and `CASE WHEN EXISTS {0} …` over a `Take(1)` becomes `EXISTS t.col`, ORA-00906 (OAb); both are right on master on 12 and 23. An aggregate always has one row, and a text that asks whether it has rows asks nothing (Known limits). A window function over an aggregate name, `MAX(x) OVER (…)`, is not an aggregate for the helper and stays (TW1–TW3).
- **why this:** it is the smallest rule that leaves neither the error nor the wrong rows, and it needs no list of predicate types.
- **failure mode of the choice:** a mixed operand outside of D-7 that master answers rightly gets the derived table; the rows stay right (S5, AP3, APF).

### D-4 — Where the subquery is computed

- **chosen:** on the joined side when it reads that side only; otherwise in a derived table over the left side, below the joins it does not read, so several subqueries of one row share one table. It does not go below a RIGHT or FULL JOIN. A subquery that reads both sides stays.
- **rejected:** always over the whole left side — same rows, one nested table per join.
- **rejected:** below a RIGHT or FULL JOIN too — measured: wrong rows on all three versions; `Count()` over a row that join NULL-extends is 0, a column computed before it is NULL (HF1, HF2).
- **chosen detail:** the column gets a copy of the subquery. The projection can hold the same instance, and the nesting pass would then rewrite both (ORA-00904, HG1, HG2).
- **chosen detail:** the condition is rebuilt with `Convert`, not changed in place with `Replace`. The projection can hold the same expression around the subquery, `Max() + 1`, and the change in place put the derived table's column there as well: a silent NULL for a value the row has, or ORA-00937 (FV2, FV6; A-4).
- **chosen detail:** inner queries are processed before outer ones, so the copy already has its own joins fixed (CR3: the other order leaves ORA-01799 inside it).
- **failure mode of the choice:** a subquery that the server evaluated per joined row is now evaluated per left row, which is what makes the short reads of U-6 slower. It is also evaluated for left rows that another predicate of the condition rules out, so a subquery that fails for such a row now fails the query (OR3, Known limits).

### D-5 — Three shapes stay as they are

- **chosen:** a subquery that reads an outer row stays in the ON inside a CROSS APPLY body and under a FULL JOIN. It also stays when the derived table would hold the recursive reference of the CTE the query is a member of.
- **rejected:** move it — measured: ORA-12537 (the server process dies) instead of ORA-01799 in the CROSS APPLY body; under a FULL JOIN wrong rows instead of ORA-01799 (HF6, HF8), and on 12 a lost connection for a form that is right on master (U-3). Only the subquery matters: 36 shapes whose *other* tables read the outer row (CROSS APPLY and OUTER APPLY bodies, SELECT columns, all three join kinds) are right on 12 and 23. In a recursive member: ORA-32042, on 23 for seven shapes that are right there on master. The check looks at the part that would be wrapped, the left or the joined side; a member whose reference stays outside of it gets the derived table and is right on all three versions (seven shapes).
- **chosen for Oracle 11 (A-8):** a subquery that reads an outer row stays in every join. A derived table hides that row from it (ORA-00904), so nothing is lost: of 1,324 generated queries none changes its SQL, and of the 681 hand-written ones the two that do fail before and after.
- **failure mode of the choice:** an `Any(…)` over such a FULL JOIN would be right if moved (HF9) and keeps its error.

### D-6 — On every version, except beside an equality of the two sides on 12 and later

Changed 2026-12-28 after review 6524851602 and the CI of `e2090d5ab5` (A-9): the exception of A-8 for the only join was wrong on Oracle 18.

- **all or nothing:** one outer join of the statement without the equality moves the subqueries of all of them.
- **chosen (A-9):** the exception below holds for any number of joins of any kind but APPLY, all in the FROM of the SELECT itself, and needs in every outer join with a compared subquery a predicate `column = column` over both sides, joined by AND.
- **narrowed (A-10, MAJ003 of review 6563854668):** the exception does not hold when a compared subquery has a row limit and the nullable side has a derived table with a limit or a `DISTINCT` (at any depth of its FROM), nor for a compared subquery with a row limit in a FULL JOIN.
- **narrowed (A-11, MAJ003 of review 6578660414):** a `GROUP BY` counts like a limit or a `DISTINCT`. With the equality on an aggregate 12, 18 and 19 return wrong rows or corrupted values (`ArgumentException` in the client), 23 is right. Not narrowed to an equality on an aggregate: the rule would have to look behind the column, and the grouped queries that lose master's SQL stay right.
- **evidence (A-10):** 6,036 generated queries: 25 nullable sides (tables, joins, client collections, UNION, EXCEPT, window functions, `AsSubQuery`, `Take`, `Skip`, `Distinct`, `GroupBy` and mixes of them), LEFT, RIGHT and FULL, keys of both nullabilities, no key, five subqueries, four comparisons. On each of 12, 18 and 23 6,022 are right and 14 keep master's ORA-00904; 1,112 keep master's SQL. Master is right for 3,691 on 12 and 2,116 on 18, and none of them is worse now.
- **rejected (A-10):** the rule of the review, any row limit in the subquery — on 12 it changes the SQL of 167 right queries among the first 1,536, the chosen one of 55, for no gain: in a LEFT or RIGHT JOIN with a table on the nullable side none of the kept ones is wrong. **Rejected, wrongly:** a `GROUP BY` of the nullable side counts as well — the generator had no equality on an aggregate (A-11).
- **evidence, 18:** 14 cases of the PR's tests failed in CI on 18 with the rule of A-8, none on 19, 21, 23, 11 and 12; the version that moves everything (`10f590f106`) was green on 18.
- **evidence, statements:** 5,880 with the equality (six left sides, seven correlations, six operators, eight filters, five join-method hints, five later joins; one join also as RIGHT and FULL) are right on 12, 18 and 23, and PostgreSQL 16 agrees with 23. Without the equality 101 of 500 are wrong on 12 and 207 on 18.
- **evidence, generated queries:** 3,100 with an equality in the condition: 1,040 keep master's SQL because of this rule, all right on 12, 18 and 23. Nine others are wrong on 12 and 18 (two on 23, #6887) with the same SQL under every rule: an INNER JOIN with a subquery in its condition inside an EXISTS, beside a RIGHT JOIN.
- **evidence, FULL and RIGHT joins beside it:** 3,000 statements, before and after the join, some with a subquery of their own: the same rows on 12, 18, 23 and PostgreSQL 16.
- **why AND:** to keep the rule to the form people write. Joined by OR the equality was enough too: 1,088 statements right on 12 and 18. (Rows measured while a test run changes `Parent` and `Child` are not evidence: two such runs showed wrong rows that were gone on an idle server.)
- **evidence, the form around the subquery:** 18 forms beside the equality, among them those that `CompareNulls.LikeClr` renders with `OR … IS NULL`, `BETWEEN`, `IN (…, value)`, `CASE`, an OR with a constant or the left side, 7,086 statements: right on 12 and 18. A client collection as the left side: 1,000, right on both.
- **these equalities count too:** written with `OR … IS NULL` it is right in 4,368 statements on 18 (468 of them on 12 too); with a column of a derived table that is a constant, an expression, an aggregate or a subquery in 2,400 on 12 and 18. So the rule looks neither at nullability nor behind the column.
- **rejected:** the exception of A-8 (one join, any condition) — wrong on 18. The rule of review 6524851602 (every other join is an INNER JOIN of a plain table, any condition) — wrong on 12 and 18, TO-27.
- **rejected:** no exception at all — right everywhere, but selective reads that master answers rightly stay 2.5 to 5 times slower.

The parts of A-8 that stay:

- **chosen:** the statement is a SELECT without a CTE, its own FROM is one source with its joins, no join stands elsewhere in the statement, every source is a plain table, a derived table or a client collection (no `FromSql`, no table expression, no table function), no expression text has a `SELECT` of its own, and no table is locked. Everything else moves as before.
- **evidence, generated queries:** 12 and 23 against PostgreSQL 16, and against the derived table where PostgreSQL refuses the FULL JOIN. 20,925 queries: 27 conditions, three join kinds, 12 pairs of sources and 31 outer forms. 3,335 keep their SQL, over 23 conditions, 8 pairs of sources and 17 outer forms (`Take`, `Skip`, `Distinct`, `GroupBy`, a window function, a `Concat` with a branch without a join, correlated columns, filters), LEFT and FULL. 3,258 of them have the rows of PostgreSQL; it refuses the other 77, all with a FULL JOIN, and those have the rows of the derived table. The generated RIGHT JOINs compare the preserved side, which the step never moves, so the mirrored form is measured with statements.
- **evidence, statements:** 18 forms of the subquery (one table, two tables, EXISTS, IN, UNION, DISTINCT, GROUP BY, FETCH FIRST and others) × 14 conditions × 3 outer filters, 756 per join kind. LEFT, FULL and the mirrored RIGHT JOIN are right in all 2,268 on 12 and on 23.
- **why the SELECT itself:** with the only join in a nested query and master's SQL, 12 and 23 raise ORA-01799 in 81 of 93 queries inside a scalar subquery and in 13 of 15 inside an EXISTS. All 105 inside a derived table are right on both; they move too, to keep the rule to one check.
- **why no CTE:** without this condition 182 of 1,792 queries raise ORA-01799 on 12.
- **why no SQL text:** a text with an APPLY raises ORA-01799 on 12 and 23 (10 of 18 statements for each place it can stand in), and a left source that ends with a RIGHT JOIN returns wrong rows or drops the connection on 12 (8 of 18). The derived table is right for all of them. An APPLY in the text of an expression (`Sql.Expr`) raises ORA-01799 on both in 180 of 216 statements, wherever the text stands (WHERE, select list, ORDER BY); INNER, LEFT, RIGHT and FULL JOIN in such a text are right in all 288.
- **why no table function:** `TABLE(<function>) p LEFT JOIN …` raises ORA-01799 on 12 and 23 in 15 of 18 statements, and in 10 of 36 inside a derived table. The derived table is right in all of them.
- **a client collection** (`SELECT … FROM sys.dual UNION ALL …`) as either source is right in all 270 statements on both, so it does not switch the exception off.
- **why no join elsewhere:** a join in a nested query that is not an APPLY lost nothing in 1,728 queries, but the server's rule is not documented and 12 fails for some of its neighbours, so the condition stays wide.
- **why no lock:** `FOR UPDATE OF` over the joined table fails with master's SQL and works through the derived table (A-7, TO-22).
- **rejected:** the rule of the review, the first join unless it is a FULL JOIN, in a statement without an APPLY and a CTE, over plain tables — measured: Oracle 12 fails (ORA-12537, ORA-00600) for 12 of the generated queries when a FULL JOIN follows, three of which are right with the step, and one run hung. Without a FULL JOIN in the statement six hand-written queries with a later RIGHT JOIN still fail on 12.
- **rejected:** the first join when no FULL or RIGHT JOIN stands in the statement — measured without a loss (635 of the generated queries on 12 would keep their SQL), but it depends on the order of the joins, and the queries that master answers wrongly on 12 are its close neighbours. The user chose the narrow rule.
- **rejected:** only when the statement has an APPLY — it would leave 383 of the 2,824 generated queries silently wrong on Oracle 12 and two on 23. linq2db has one dialect for 12 and later, so it cannot tell 12 from 23, and 18, 19 and 21 are not measured.
- **why this:** right rows before speed, and no new SQL where master's is right for every measured form.
- **failure mode of the choice:** a selective read without the equality is slower than on master, on 23 as well, where master's SQL is right: linq2db has one dialect for 12 and later.

### D-7 — On Oracle 11 arithmetic with the column stays

- **chosen (A-9, narrowed by A-10):** in a LEFT or RIGHT join, a predicate keeps its subquery when one operand is built with `+ - * /` from columns, values and the bare subquery, and the other operand has neither a column of the nullable side nor a subquery. On the right side of an operation the subquery has to stand alone; on the left side it can be nested. A FULL JOIN anywhere in the statement switches this off.
- **evidence (A-10):** 6,400 random expressions up to four operations deep, over two columns of the nullable side, `MAX`, `MIN`, values and a column of the outer table, LEFT and RIGHT, with and without an equality of the two sides, Oracle 23 as the reference: 2,834 have the accepted form and all are right; 1,169 of the others are wrong. 540 generated queries: none is worse than master, 528 right (master 334); the other 12 compare with `!=` against NULL, where the expected rows of the script are those of SQL.
- **evidence:** 5,382 such statements right on 11 (Oracle 23 as the reference), beside INNER, LEFT and CROSS joins, before and after the join, and beside a derived table of the step; 3,056 more in every position (the statement itself, EXISTS, NOT EXISTS, IN, a scalar subquery, a derived table, a CTE, a UNION) and in the forms that `CompareNulls.LikeClr` renders with `OR … IS NULL`; 708 generated queries that keep master's SQL, all with the rows of PostgreSQL; string concatenation, 32 statements.
- **rejected:** every form the server accepts — with `COALESCE` around the subquery 62 of 148 statements with an equality are wrong on 11 (TO-28); after a FULL JOIN 13 of 615 are, and a FULL JOIN itself is wrong or drops the connection in 18 of 18.

### D-8 — A NULL check of the outer row inside a moved subquery is written as a function (A-10)

- **chosen:** `OracleSqlBuilderBase.BuildPredicate` writes `NVL2(x, 1, 0) = 0` (or `= 1`) for `x IS [NOT] NULL` when an enclosing query has an extension of scope `QueryHint`, which only the derived table of D-1 has, and `x` reads a source outside of the query that the check stands in (A-11). A-10 asked for a source of the hinted query, which was wrong both ways: it missed a row further out (MAJ004), and it took the own row of a nested source (MIN006), because `EnumerateAccessibleSources` returns those tables too.
- **why:** without it the move makes right queries wrong. Of 2,592 generated queries with a first row and a NULL check of the outer row, `41c6e9ab1d` is wrong and master right for 156 on 12 and 140 on 18; an INSERT … SELECT that master refuses stored wrong values on both.
- **why in the builder:** there every predicate has its final form, whatever wrote it: `==` and `!=` over nullable columns, a check of the user, a parameter that is NULL, a DML statement whose limit became ROWNUM.
- **evidence:** the same 2,592 queries (eight conditions, three outer sources, one of them NULL-extended, three joined sources, LEFT, RIGHT, FULL): none is worse than master. Right on 12: 2,483 (master 1,220), on 18: 2,577 (1,064), on 23: all. Left wrong, as on master: on 12 the 94 moved ones with the check inside an EXISTS, and on both 15 that keep master's SQL. The grid of D-6 has no wrong row on 12, 18 and 23 with it.
- **rejected (tried first):** `SqlPredicate.IsDistinct` for an equality of the moved copy — it needs the nullability the renderer will see, misses `!=` and a check of the user, and `DECODE` compares CHAR values without padding (critic round 14, code review). **Rejected:** leave such a subquery in the condition — ORA-01799 stays for a nullable key. **Rejected:** write ROWNUM instead of `FETCH` — the same defect.
- **rejected (A-11):** the condition of the review, a source that belongs to none of the queries between the check and the hinted one — it misses a subquery that stands below the derived table and checks a row that stands there too; 12 and 18 are wrong for it as well (TO-38).
- **not here:** the defect also hits every selected `FirstOrDefault()` of this form without a join. An issue of its own, #6959; the fix would be this check without the condition on the hint.

### D-9 — Oracle 11 accepts `IS NOT NULL` over the outer row in the derived table (A-10)

- **chosen:** `SqlQueryValidatorVisitor` does not start the check of `IsColumnSubqueryShouldNotContainParentIsNotNull` for a column of a query with an extension of scope `QueryHint`. Only the step of D-1 gives a nested query one (P7, `QueryExtensionBuilder`).
- **evidence:** 480 generated queries on 11 (eight subqueries with `!= null` over the outer row, also inside an EXISTS, a join, a CASE; five comparisons; LEFT, RIGHT, FULL): `41c6e9ab1d` refuses 408 of them, 34 of which master answers rightly. Now all 480 are right; master is right for 102.
- **rejected:** ask the validator before the move and leave the subquery when it refuses — exactly master's result, 288 ORA-01799 and 78 wrong. The user chose the validator.

### D-10 — In an OUTER APPLY of a nested query a subquery with a query inside stays (A-11)

- **chosen:** a compared subquery that reads a row outside of the query with the join stays in the condition when it has a query of its own inside (a row limit that is not ROWNUM, a derived table, set operators, those of an `IN` included) and the join stands in an `OUTER APPLY` that is not a direct join of a SELECT statement without set operators.
- **why:** the server returns wrong rows for the derived column there on 12, 18 and 23, and a `DELETE` with such a `Count()` deleted every row. Master raises ORA-01799. Found while answering MAJ004, not in the review.
- **evidence:** 1,944 generated nested queries on each of 12, 18 and 23 with new random rows: no wrong rows with the rule except 18 queries that are wrong on master too. On 12 32 of them raise ORA-00600 or ORA-12537, as on `34c794f8ce`; master raises ORA-01799 for them.
- **right without the rule, so moved:** a flat aggregate (TO-43), a plain `EXISTS` or `IN`, a CTE as the source, and the same subquery in an `OUTER APPLY` of the SELECT itself (TO-36).
- **a query inside that is SQL text** (`FromSql` with a `GROUP BY`, a `DISTINCT`, a limit or a UNION) is not seen and moves — measured: 432 of 432 are right on 12, 18 and 23 (three correlations, in an `Any`, a select list and a `DELETE`, four data sets). Such a text cannot read a row outside of itself.
- **wider than the defect:** a derived table that does not read the outer row itself, with the filter outside of it, is right when moved (216 of 216) and stays too. Kept wide: master raises ORA-01799 for all of them, and a narrower rule would have to know which query inside reads the row.
- **rejected:** the `ROWNUM` condition of DML counts as a query inside — measured: 864 of 864 DML statements are right without it (144 cases, two data sets, three versions), and with it 100 of the 144 cases raise ORA-01799 for nothing.
- **rejected:** every subquery that reads an outer row stays there — it loses the flat aggregates (mutation `keepall`).
- **failure mode of the choice:** nested queries that `34c794f8ce` answered rightly raise ORA-01799 again, as on master.

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/DataProvider/Oracle/OracleOuterJoinSubqueries.cs:OracleOuterJoinSubqueries` — new internal static class with the step, about 260 lines. Own to the provider, so no public API line. It takes the version of the dialect (A-8).
- E-2 `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle11SqlOptimizer.cs:TransformStatement` — call it last, after `ReplaceTakeSkipWithRowNum`, with `OracleVersion.v11`.
- E-3 `Source/LinqToDB/Internal/DataProvider/Oracle/Oracle12SqlOptimizer.cs:TransformStatement` — call it last, with `OracleVersion.v12`; this override does not call the 11 one.
- E-4 `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlBuilderBase.cs:StartStatementQueryExtensions` — write the `QueryHint` extensions of a query that is not the top one and has no `QueryName`, through `BuildQueryExtensions`.
- E-5 `Tests/Linq/Linq/JoinTests.cs:OuterApplyCorrelatedThroughUnionAndTakeInJoinCondition` — remove `[ActiveIssue(6336)]` and its comments; add TO-2 … TO-10, TO-14 … TO-17, TO-19, TO-21, TO-23 … TO-26, TO-36 … TO-39, TO-41 and TO-43 beside it.
- E-6 `Tests/Linq/Update/UpdateFromTests.cs:UpdateJoinedOnSubquery` — TO-11, UPDATE; `UpdateFromTests.Row.cs` (#6337) is not touched.
- E-7 `Tests/Linq/Update/DeleteTests.cs:DeleteJoinedOnSubquery` — TO-11, both DELETE arms; TO-20, its DELETE arm; TO-40 and TO-42.
- E-8 `Tests/Linq/Update/MergeTests.Issues.cs:MergeSourceJoinedOnSubquery` — TO-11, MERGE.
- E-9 `Tests/Linq/Update/InsertTests.cs:InsertJoinedOnSubquery` — TO-11, INSERT … SELECT.
- E-10 `Tests/Linq/Linq/CteTests.cs:RecursiveMemberJoinedOnSubquery` — TO-18 and TO-20.
- E-11 `Tests/Linq/Extensions/OracleTests.cs:HintsNameTableMovedToDerivedTable` — TO-12.
- E-12 `Source/LinqToDB/Internal/DataProvider/Oracle/OracleForUpdateHelper.cs:GetLockedSources` — new, returns the tables a lock covers; E-1 reads it (A-7).
- E-13 `Tests/Linq/Extensions/OracleTests.ForUpdate.cs:LockedTableStaysOutOfDerivedTable` — TO-22.
- E-14 `Source/LinqToDB/Internal/SqlQuery/Visitors/SqlQueryValidatorVisitor.cs:VisitSqlColumnExpression` — one condition (D-9, A-10).
- E-15 `Source/LinqToDB/Internal/DataProvider/Oracle/OracleSqlBuilderBase.cs:BuildPredicate` — override (D-8, A-10), with its line in `PublicAPI.Unshipped.txt`.

The heart of E-1 as prototyped (scratch switches removed):

```csharp
public static SqlStatement MoveOutOfConditions(SqlStatement statement)
{
	var queries = new List<(SelectQuery query, bool inCrossApply, CteClause? cte)>();

	CollectQueries(statement, false, null, queries);

	var derived = new HashSet<ISqlTableSource>();

	// inner queries first: an outer one puts a copy of the subquery into its derived table
	for (var i = queries.Count - 1; i >= 0; i--)
	{
		var (query, inCrossApply, cte) = queries[i];

		foreach (var table in query.From.Tables)
			MoveOutOfConditions(table, inCrossApply, cte, derived);
	}

	return derived.Count == 0
		? statement
		: (SqlStatement)new SqlQueryColumnNestingCorrector().CorrectColumnNesting(statement);
}

static void CollectQueries(IQueryElement element, bool inCrossApply, CteClause? cte, List<(SelectQuery query, bool inCrossApply, CteClause? cte)> queries)
{
	element.VisitParentFirst(e =>
	{
		if (!inCrossApply && e is SqlJoinedTable { JoinType: JoinType.CrossApply } apply)
		{
			CollectQueries(apply.Table, true, cte, queries);
			return false;
		}

		if (e is CteClause { Body: { } body } clause)
		{
			CollectQueries(body, inCrossApply, clause, queries);
			return false;
		}

		if (e is SelectQuery query)
			queries.Add((query, inCrossApply, cte));

		return true;
	});
}

static void MoveOutOfConditions(SqlTableSource table, bool inCrossApply, CteClause? cte, HashSet<ISqlTableSource> derived)
{
	for (var i = 0; i < table.Joins.Count; i++)
	{
		var join = table.Joins[i];

		MoveOutOfConditions(join.Table, inCrossApply, cte, derived);

		if (join.JoinType is not (JoinType.Left or JoinType.Right or JoinType.Full))
			continue;

		var joined = QueryHelper.EnumerateAccessibleSources(join.Table).ToList();
		var moved  = new Dictionary<IQueryElement, IQueryElement>();

		foreach (var subQuery in GetComparedSubqueries(join, joined))
		{
			// for a derived column that reads an outer row, the server drops the connection in a CROSS APPLY
			// and returns wrong rows under a FULL JOIN
			if ((inCrossApply || join.JoinType == JoinType.Full)
				&& QueryHelper.IsDependsOnOuterSources(subQuery, currentSources: QueryHelper.EnumerateAccessibleSources(table).ToList()))
			{
				continue;
			}

			SelectQuery target;

			if (!QueryHelper.IsDependsOnSources(subQuery, joined))
			{
				// below the joins the subquery does not read, but not below one that NULL-extends its row
				var count = i;

				while (count > 0
					&& table.Joins[count - 1].JoinType is not (JoinType.Right or JoinType.Full)
					&& !QueryHelper.IsDependsOnSource(subQuery, table.Joins[count - 1].Table))
				{
					count--;
				}

				if (count == 0 && table.Source is SelectQuery source && derived.Contains(source))
				{
					target = source;
				}
				else
				{
					var left = new SqlTableSource(table.Source, table.RawAlias, table.Joins.GetRange(0, count).ToArray());

					if (IsRecursive(left))
						continue;

					target = CreateDerivedTable(left);

					table.Joins.RemoveRange(0, count);
					table.Source = target;

					i -= count;
				}
			}
			else if (!QueryHelper.IsDependsOnSource(subQuery, new SqlTableSource(table.Source, null, table.Joins.GetRange(0, i).ToArray()))
				&& !IsRecursive(join.Table))
			{
				target     = CreateDerivedTable(join.Table);
				join.Table = new SqlTableSource(target, join.Table.RawAlias);
			}
			else
			{
				continue;
			}

			derived.Add(target);

			// a copy: the projection can hold the same instance
			moved.Add(subQuery, target.Select.AddNewColumn(subQuery.CloneQuery()));
		}

		// not in place: the projection can hold the same expression around the subquery too
		if (moved.Count > 0)
			join.Condition = join.Condition.Convert(moved, static (v, e) => v.Context.TryGetValue(e, out var column) ? column : e);
	}

	// a recursive member has to name its own CTE directly in its FROM
	bool IsRecursive(SqlTableSource source) => cte != null
		&& QueryHelper.EnumerateAccessibleSources(source).Any(s => s is SqlCteTable t && t.Cte == cte);
}

// Scalar subqueries of the predicates that also read a column of the join's nullable side outside of them.
// EXISTS and IN are accepted by the server.
static List<SelectQuery> GetComparedSubqueries(SqlJoinedTable join, List<ISqlTableSource> joined)
{
	var result = new List<SelectQuery>();

	join.Condition.VisitParentFirst(e =>
	{
		if (e is SqlSearchCondition or not ISqlPredicate)
			return true;

		var readsColumn = false;

		e.VisitParentFirst(x =>
		{
			switch (x)
			{
				case SelectQuery:
					return false;

				case SqlField         field : readsColumn |= IsNullable(field.Table);   break;
				case SqlCteTableField field : readsColumn |= IsNullable(field.Table);   break;
				case SqlColumn        column: readsColumn |= IsNullable(column.Parent); break;
			}

			return true;
		});

		if (!readsColumn)
			return false;

		CollectSubqueries(e, false);

		return false;
	});

	return result;

	void CollectSubqueries(IQueryElement element, bool inTemplate)
	{
		element.VisitParentFirst(x =>
		{
			switch (x)
			{
				case SqlPredicate.Exists or SqlPredicate.InSubQuery:
					return false;

				case SqlExpression when !inTemplate:
					CollectSubqueries(x, true);
					return false;

				case SelectQuery query:
					// a row has several columns, and the text of a template can need the rows of its subquery
					if (query.Select.Columns.Count == 1 && (!inTemplate || IsAggregate(query)) && !result.Contains(query))
						result.Add(query);

					return false;
			}

			return true;
		});
	}

	static bool IsAggregate(SelectQuery query)
		=> query is { HasGroupBy: false, HasSetOperators: false } && QueryHelper.IsAggregationQuery(query);

	bool IsNullable(ISqlTableSource? source) => source != null && join.JoinType switch
	{
		JoinType.Left  => joined.Contains(source),
		JoinType.Right => !joined.Contains(source),
		_              => true,
	};
}
```

## P7 Impact map (M/L)

- `BasicSqlOptimizer.cs:2488` `FinalizeStatement` — the only caller of `TransformStatement`; after it run `FinalizeUpdate` (empty for Oracle), `FinalizeInsertOrUpdate` (rewrites setters of an upsert, no join), `NormalizeExpressions` for order-dependent parameters only, and `FinalizeDataModificationSources` — covered by E-2, E-3
- `ScenarioCommandRenderer.cs:182` — finalizes the extra statements the DML service builds (upsert emulation, identity SELECT) and skips the main one; if a statement did pass the step twice, no condition would hold a subquery to move, and `DoNotRemove` keeps the table — covered by E-1
- `OracleDataProvider.cs:72`, `:74` — the only places that create the two optimizers; Managed, Native and Devart providers share them — covered by E-2, E-3
- `Oracle12SqlOptimizer : Oracle11SqlOptimizer` — overrides `TransformStatement` without calling the base one, so each needs its own call — covered by E-2, E-3
- `Oracle11SqlOptimizer.ReplaceTakeSkipWithRowNum` — wraps queries with `Take` in derived tables and can add ROWNUM to a WHERE; the step runs after it and sees the final joins — covered by E-2 (TO-6 has a `Take(1)` subquery on 11)
- `GetAlternativeDelete`, `GetAlternativeUpdate` — run before the step, so the target is resolved first — covered by E-2, E-3 (U-5)
- `SqlQueryColumnNestingCorrector` — shared pass that rewrites references to the wrapped source; called as DuckDB, MySql and `SelectQueryOptimizerVisitor` do; not changed. DuckDB skips a statement's root query because the pass does not fix references that a statement holds itself; Oracle's alternative UPDATE and DELETE leave no joined source at that level — covered by E-1 (U-5, TO-11)
- `QueryElementVisitor.cs` — copies `SqlQueryExtensions` of a `SelectQuery` in the Transform and Modify modes; searched `SqlQueryExtensions` in `Internal/SqlQuery/Visitors` — covered by E-1 (U-10)
- `QueryExtensionBuilder.cs:148`, `:173` — user hints: `SubQueryHint` goes to a `SelectQuery`, `QueryHint` to the statement, so scope `QueryHint` on a `SelectQuery` is only ours — covered by E-4 (TO-12)
- `StartStatementQueryExtensions` callers: `BasicSqlBuilder.cs:876`, `:1012`, `:1036`, `:1212` and `OracleSqlBuilderBase.cs:37` — the first call belongs to the top query and collects its hints, later ones write at once; the derived table is always inside a FROM, so never first — covered by E-4 (U-11)
- `LinqServiceSerializer.cs:1809`, `:3154` — sends the finished statement of a remote client, extension included; no new node or property — covered by E-1 (U-10)
- `IsParameterDependentStatement` and re-finalization with parameter values — the statement is finalized once, later passes clone it with its extensions — covered by E-1 (the 520 queries include captured variables; U-8)
- `ExpressionBuilder.cs:669` `IsValidQuery` — runs after the finalization and judges the moved subquery as a column: its nesting level, its own joins that read the outer row (`IsSubqueryWithParentReferenceInJoinConditionSupported`), its `Take` — covered by E-1 (measured: the hand-written queries and statements refused after the change are the ones refused on master, on all three versions; a subquery whose own join reads the outer row is an APPLY before the step and never in the ON, CR1 and CR1i)
- `SqlQueryValidatorVisitor.VisitIsNullPredicate` — the fourth check that `ExpressionBuilder.cs:669` applies to a column and not to a condition; the row above missed it, and it is MIN002 of review 6563854668. The checks of a column's `Take`, of its level and of its joins were run on 11 and 12 with a subquery of each kind: the first two are refused on master too, the third is right after the move — covered by E-14 (A-10)
- Writers of `IS [NOT] NULL` in `BasicSqlBuilder.cs`: `:2855`, and `:3204`, `:3214` for a boolean column, which call `BuildPredicate` again — all pass the override — covered by E-15 (A-10)
- `BasicSqlBuilder.BuildSqlBuilder` (`:307`), `BuildSetOperators` (`:419`) — every nested query and every branch of a set operator gets a builder whose `Statement.ParentStatement` leads to the enclosing query, so the walk of E-15 sees the derived table from any depth — covered by E-15 (A-10)
- `Sql.QueryExtensionScope.QueryHint` on a nested query — two readers now, E-14 and E-15; the only producer is E-1 (searched `QueryExtensionScope.QueryHint` and `SqlQueryExtensions` in `Source/LinqToDB`, confirmed by critic round 14) — covered by E-14, E-15 (A-10)
- `QueryHelper.EnumerateAccessibleSources` and `IsDependsOnOuterSources` — the first returns the tables of nested sources too and never a row further out; the second answers for everything outside of the given sources, whatever query it stands in — covered by E-15 (A-11, TO-36 … TO-38)
- Places an `OUTER APPLY` can stand in when the step runs — a direct join of the SELECT, a derived table, a scalar subquery, a CTE body, a branch of a set operator, DML: only the first is right for a subquery with a query inside — covered by E-1 (A-11, TO-36, TO-41, TO-42)
- `FinalizeSelect` (`BasicSqlOptimizer.cs:522`) — splits a selected `SqlRowExpression` into columns before the step, so a row subquery has two or more columns there — covered by E-1 (the one-column check, TO-16)
- The convert and optimize pass at render time — runs after the step; its `new SelectQuery` sites (`SqlExpressionConvertVisitor.cs:754`, `:757`, `:1403`, `:2621`) build no scalar comparison in an ON — out-of-scope
- `QueryHelper.IsAggregationQuery` (`QueryHelper.cs:1837`) — shared and unchanged; false when a column also reads a field outside of an aggregate; it does not look at GROUP BY or set operators, so E-1 checks both; without either check the query raises ORA-01427 (TW6, TW10) — covered by E-1 (TO-16)
- `SqlQueryCloneVisitor.cs:37` — `Clone()` of a moved subquery that reads a CTE also copies the clause; the SQL goes by name, but the remote serializer refuses the statement with "Unknown object 'CTE(…)'", so E-1 copies with `CloneQuery()`, which shares the clause (A-1) — covered by E-1 (TO-20; measured alone, beside a UNION, counted and selected as well, in SELECT, DELETE and INSERT; UPDATE and MERGE with a CTE raise ORA-00928 on master too)
- `IQueryElement.Replace` / `QueryElementReplacingVisitor` — works in Modify mode, so it changes every holder of a shared node; searched the readers of a join's condition: a projection, a WHERE and an ORDER BY can hold the same expression instance — covered by E-1, which uses the non-mutating `Convert` (A-4, TO-21)
- Producers of a text template around a subquery on Oracle: `OracleMemberTranslator.cs:70`, `:121`, `:259` (`EXTRACT`), `Oracle12SqlExpressionConvertVisitor.cs:17`, `:23` (`TryConvert`), a user's `[Sql.Expression]`, `Sql.Expr` — covered by E-1 (TO-16, TO-19). `SqlFragment` is another node: searched `new SqlFragment(` and `.Fragment(`, its callers pass names, literals or the ORDER BY list of a string aggregate, never a subquery — out-of-scope
- `CteClause` / `SqlCteTable.Cte` — how a query knows that it is a member of a recursive CTE — covered by E-1 (TO-18)
- Three producers of the shape in P1 (`SelectQueryOptimizerVisitor.cs:2287`, `:3020`, `:1742`; `JoinBuilder.cs:183`, `AllJoinsLinqBuilder.cs:132`) — not changed — covered by E-1
- Other providers that refuse a subquery in a non-inner ON — DuckDB (one shape) and Access through ODBC and OLE DB — deferred: their restrictions differ. Measured with TO-3 and TO-4: DuckDB runs both, native Access refuses both, declared in the tests (A-2)
- Tests that touch the shape — searched `6336` in `Tests/` and `Source/`: one gate, `JoinTests.cs` — covered by E-5
- `Tests/Linq/Linq` Oracle baselines — a parser over the 21,238 files finds two subqueries in an outer ON per version, both `EXISTS`, and no scalar one; on nine control files with the shape it finds all nine — covered by E-1 (U-8)
- PR #6448 (Oracle FOR UPDATE, merged 2026-12-27 as 6fbd7a3935) — its first line in both `TransformStatement` overrides runs before the step, and it refuses a lock in a nested query. The earlier text said that neither extension reads the other, which is true and missed the server: a moved table cannot be locked — covered by E-12 (TO-22) (A-7). It refuses any other `SubQueryHint` on Oracle (A-5)
- `OracleDataProvider.cs:71`, `:74` — picks the optimizer by the version of the dialect, `v11` or `v12`; 18, 19, 21 and 23 all use the second one — covered by E-2, E-3 (A-8)
- Readers of the SQL that stays in place on 12 and later: the later passes and the remote serializer see what they see on master, so nothing new reaches them — covered by E-1 (A-8)
- `QueryVisitorExtensions.Find` — visits set operators, CTE bodies, subqueries of the select list and of conditions, so a join anywhere switches the exception off; searched the parts of `SqlSelectStatement` (`SelectQuery`, `With`, `SqlQueryExtensions`) — covered by E-1 (A-8)
- Joins that are not a `SqlJoinedTable` (critic round 12): a table given as text (`SqlTableType.RawSql` from `FromSql`, `SqlTableType.Expression` from `WithTableExpression`, `[Sql.TableExpression]`, `OracleXmlTable`) or a function (`SqlTableType.Function`), and the text of an expression (`SqlExpression`, `SqlFragment`) — covered by E-1, TO-25, TO-26; two tables of one FROM, written with a comma — right on 12 and 23 in a subquery (252 statements and the `sub cross` form), two root sources move; a view — a limit, P3; DML, `MultiInsert` and the upsert are not a `SqlSelectStatement` (A-8)
- Tests that asserted the derived table for one join on 12 and later: `HintsNameTableMovedToDerivedTable`, `LeftJoinComparedWithSubqueryInArithmetic` — both get a second join — covered by E-5, E-11 (A-8)
- Open PRs #6518, #6427 — other lines of `OracleSqlBuilderBase.cs` — out-of-scope
- PR #6817 for #6337 — no shared line since the provider flag is gone — out-of-scope

## P8 Test obligations (M/L)

Rows are checked with `AssertQuery`, on direct and `.LinqService` contexts. "SQL" means the finished query of `GetSelectQuery()` or the text of `ToSqlQuery()`. TO-3 and TO-4 without the UNION are ordinary LINQ and run on every provider (`[DataSources]`), with a gate or a `ThrowsForProvider` only for a measured failure: before the push on SQLite.MS, DuckDB, Access.Ace.Odbc, SqlCe, PostgreSQL, SQL Server and MySQL here, then on the rest in CI (test-all). The rest is about ORA-01799 and the SQL written against it, so it is Oracle only, and the attribute says so. "UNION" means the issue's correlated `Concat` beside the join, which needs an APPLY. All reds below are measured on the committed test rows.

- TO-1 `OuterApplyCorrelatedThroughUnionAndTakeInJoinCondition` without its gate — red on master: ORA-01799 on 12 and 23 — providers: AllOracle12Plus — proof: red→green
- TO-2 `let m = <max of the parent's children>` read by a later `LeftJoin`, `RightJoin` and `FullJoin` — red on master: ORA-01799 on 11; right on 12 and 23; mutation: drop the LEFT, RIGHT or FULL arm of `IsNullable`, and that arm stays red on 11 — providers: AllOracle — proof: red→green
- TO-3 The user's own `c.ParentID == p.ParentID && c.ChildID == <max per parent>` in five spellings: `Where(…).DefaultIfEmpty()`, `from c in t.LeftJoin(…)`, `LeftJoin(inner, predicate, selector)`, `join … on <max> equals … into`, a filtered association; each alone and beside a UNION — red on master: ORA-01799 on 11 alone, on 12 and 23 beside a UNION — providers: all for the first half; the UNION half AllOracle12Plus — proof: red→green
- TO-4 A subquery over the joined source: `Child.Where(c => c.ChildID == <max of its own parent>).LeftJoin(…)`, the same through a `let`, alone and beside a UNION — red on master: ORA-01799 on 11 alone, on 12 and 23 beside a UNION; mutation: skip the joined side, and it stays red — providers: all for the first half; the UNION half AllOracle12Plus — proof: red→green
- TO-5 A joined source with a subquery column read by a later `LeftJoin`, and a joined source with its own `LeftJoin` on such a column — red on master: ORA-01799 on 11, **wrong rows on 12** (17 and 18 expected); right on 23 — providers: AllOracle — proof: red→green
- TO-6 The condition inside a correlated `Max()` over a one-row `Take(1)` source, inside a `Select` column over its own row, and inside an `Any(…)` — red on master: the first ORA-01799 on 12 and 23, the others on 11, 12 and 23 — providers: AllOracle — proof: red→green
- TO-7 `Count()` over a row NULL-extended by an earlier `RightJoin` and `FullJoin`, compared by a later `LeftJoin` — red on master: ORA-01799 on 11; mutation: compute it below that join, and 11, 12 and 23 return wrong rows — providers: AllOracle — proof: red→green
- TO-8 `LeftJoinComparedWithSubqueryInArithmeticKeepsIt` (A-9): a mixed operand, correlated, uncorrelated and beside an inner join; rows, and the subquery is in the condition — red on `e2090d5ab5` — providers: AllOracle — proof: red→green
- TO-9 SQL without a derived table for a left join whose subquery is compared with a constant, with null, with `p.ParentID`, stands in `Any(…)` or in `Contains`, for a `RightJoin` whose subquery is compared with the joined (preserved) side only, and for an `InnerJoin` — green on master; mutations: move every scalar subquery, and the first three arms change; count any column for RIGHT, and that arm changes; enter `IN`, and the `Contains` arm throws InvalidCastException — providers: AllOracle — proof: control
- TO-15 `(<Any of the parent's children> ? c.ChildID : 0) == <max per parent>`, alone and beside a UNION, rows — red on master: ORA-01799 on 11 alone, on 12 and 23 beside a UNION; mutation: enter `EXISTS`, and all three throw InvalidCastException — providers: AllOracle; the UNION half AllOracle12Plus — proof: red→green
- TO-10 SQL as on master for a subquery that reads both sides (rows too on 12 and 23; ORA-01799 declared on 11); not executed, for a `LeftJoin` in a CROSS APPLY body whose subquery reads the outer row, and for a `FullJoin` in a `Select` column whose subquery reads the outer row — green on master; mutations: move it when it reads both sides (ORA-00904 on 12 and 23), drop the CROSS APPLY check (ORA-12537), drop the FULL check (wrong rows); each changes the SQL of its arm — providers: AllOracle for the first arm, AllOracle12Plus for the other two, which linq2db refuses on 11 — proof: control
- TO-11 DML over the first spelling of TO-3, asserting stored values: a DELETE of the parents without a match, an UPDATE of the parent from the child, a MERGE from that source, an INSERT from that query, and a DELETE with the mixed operand of TO-8 — red on master: the first three ORA-01799 on 11, 12 and 23, the INSERT on 11; the last is green, and wrong on all three without the hint — providers: AllOracle — proof: red→green
- TO-12 A `Full` table hint and a `UseNL` query hint with `Sql.TableSpec` still name a table the step moved (`FULL(p_1.p)`), without the equality of D-6 (A-9), and the derived table holds `NO_MERGE` — mutation: drop the hint of the derived table, and it goes red — providers: AllOracle — proof: control
- TO-13 Existing Oracle suites: `JoinTests`, `FullJoinMethodTests`, `LeftJoinTests` and the 99 tests with an outer join and a scalar subquery on 11, 12 and 23; baselines diff empty except the new tests — providers: AllOracle — proof: characterization
- TO-14 The subquery compared and selected in one query over a nested joined source (HG1, HG2), rows — red on master: ORA-01799 on 11; right on 12 and 23; mutation: put the subquery itself, not a copy, into the column, and all three raise ORA-00904 — providers: AllOracle — proof: red→green
- TO-16 SQL as on master and right rows for `Sql.Row(c.ParentID, c.ChildID) == (… select Sql.Row(…)).First()`, for a template `CASE WHEN {0} = ANY {1} THEN 1 ELSE 0 END` over several rows, and for `CASE WHEN EXISTS {0} THEN 1 ELSE 0 END` over a `Take(1)` subquery, and for the first template over a grouped `Max()` and over a UNION ALL of `Max()` and `Min()` — green on master on 12 and 23; mutations: drop the one-column check (LinqToDBException), drop the aggregate check (ORA-01427, ORA-00906), drop its GROUP BY or its set-operator part (ORA-01427) — providers: AllOracle12Plus; on 11 linq2db refuses the first, and the last raises ORA-01799 before and after — proof: control
- TO-19 `c.ChildID == <max DateTimeValue of LinqDataTypes for the parent>.Day`, alone and beside a UNION, rows — red on master: ORA-01799 on 11 alone, on 12 and 23 beside a UNION; mutation: do not enter value templates, and it stays red — providers: AllOracle; the UNION half AllOracle12Plus — proof: red→green
- TO-17 A compared subquery that has such a left join of its own, alone and beside a UNION, rows, one parent without children — red on master: ORA-01799 on 11, 12 and 23; mutation: process outer queries first, and it stays red — providers: AllOracle; the UNION half AllOracle12Plus — proof: red→green
- TO-18 A left join in a recursive CTE member, three arms: (a) the reference is the first source and `c.ChildID` is compared with an uncorrelated `Max()`, rows and SQL as on master — green on 12 and 23; mutation: drop the recursive check, and both raise ORA-32042; (b) the parent is the first source and the reference is joined to it, compared with the parent's `Max()`, rows — red on master: ORA-01799 on 11, wrong rows on 12; right on 23; mutation: skip every recursive member, and it stays red; (c) a `RightJoin` whose joined source is the reference, SQL as on master, not executed; mutation: check the left side only, and the SQL changes — providers: AllOracle12Plus for (a) and (c), AllOracle for (b) — proof: control, red→green, control
- TO-20 The compared `Max()` reads a CTE, alone, and also selected; a DELETE with it — red on master: ORA-01799 on 11 and 12, and on 23 for the DELETE — providers: AllOracle — proof: red→green
- TO-21 `NextID = <max per parent> + 1` of a source, compared by a left join inside a correlated `Take(1).DefaultIfEmpty()` and inside a correlated `Max()`, and selected outside, beside another table, rows — red on master: ORA-01799 on 12 and 23; mutation: change the condition in place, and the first returns NULL for the value and the second raises ORA-00937 — providers: AllOracle12Plus; linq2db refuses the APPLY on 11 — proof: red→green
- TO-22 `FOR UPDATE OF` over the outer table of a left join compared with `Max()`: no `NO_MERGE`, right rows on 12 and 23, gated on 18 (#6886), ORA-01799 on 11; without `OF`: no `NO_MERGE`. `OF` over the joined table: `NO_MERGE`, right rows — mutations: move a locked table (first test red on 11, 12, 23), ignore `OF` (second test red on 11, 12, 23); a lock of the joined table that the subquery reads: no `NO_MERGE`, SQL only, because Oracle refuses both forms; mutation: check only the outer side, and the first test is red on 11, 12, 23 — providers: AllOracle — proof: control for the first, red→green for the second
- TO-23 `OnlyJoinComparedWithSubquery` (A-9): the only join of a SELECT, LEFT, RIGHT and FULL. Four conditions with the equality: rows, no `NO_MERGE`, the subquery is in the condition. Four without it (`??`, `Count()`, a subquery with an `Any(…)` of its own, the equality joined by OR): rows, `NO_MERGE` — the second half red on `e2090d5ab5` on 18, the first on `10f590f106`. Each condition of the exception turns another test red when it is dropped: a CTE — `LeftJoinComparedWithMaxOverCte` (12; 23 accepts it); a second join of the same FROM — `LeftJoinComparedWithSubqueryColumnOfSource` (12) and seven tests beside an APPLY or an inner join (12, 23); a join elsewhere — `LeftJoinComparedWithMaxOverSameLeftJoin` (12, 23); the join of a nested query — `LeftJoinComparedWithSubqueryInsideSubquery`, `LeftJoinComparedWithSubqueryOverFirstRow`, TO-24 (12, 23); a lock — `LockedTableIsJoinedToDerivedTable` (12, 23); DML — `InsertJoinedOnSubquery` (12; 23 accepts it); SQL text — TO-25 (12, 23); a table function — TO-26 (12, 23); the version — 14 cases on 11. Two sources in the root FROM are not pinned by a test — providers: AllOracle12Plus — proof: red→green
- TO-25 `LeftJoinBesideSqlTextComparedWithSubquery`: the only left join of a SELECT with an APPLY in SQL text, in three arms: a `FromSql` source, a `WithTableExpression` source, a `Sql.Expr` filter; rows — each arm red without its condition of D-6 (ORA-01799) — providers: AllOracle12Plus — proof: red→green
- TO-26 `LeftJoinOfTableFunctionComparedWithSubquery`: the only left join, the left source is a table function; rows — red without the condition of D-6 (ORA-01799) — providers: AllOracle12Plus — proof: red→green
- TO-27 `LeftJoinComparedWithSubqueryBesideJoinKeepsIt`: four conditions with the equality before an INNER, LEFT, RIGHT and FULL join, one after it; rows, SQL kept — red on `e2090d5ab5`. `LeftJoinComparedWithSubqueryOverInnerJoinedTable`: no equality, the subquery reads the inner or cross joined table — red on master (A-9) — providers: AllOracle12Plus, AllOracle — proof: red→green
- TO-29 `LeftJoinsComparedWithSubqueriesMoveBoth`: two left joins, one with the equality and one without; rows, and no condition has a subquery (A-9) — providers: AllOracle — proof: red→green
- TO-28 `OuterJoinComparedWithSubqueryInOtherArithmetic`: `??` around the subquery, the column or a second subquery in the other operand, two predicates, a FULL JOIN itself and beside the left join; rows, and `NO_MERGE` on 11 — red on master on 11 (A-9) — providers: AllOracle — proof: red→green
- TO-24 `LeftJoinInsideExistsComparedWithSubqueryOverOuterRow`: a left join inside a correlated `Any(…)` whose compared subquery reads the outer row — rows on 12 and later, ORA-01799 on 11; red on `10f590f106` on 11 (ORA-00904) — providers: AllOracle — proof: red→green
- TO-30 `LeftJoinComparedWithSubqueryCheckingOuterRow` (MIN002): the subquery has `p.Value1 != null`, with `?? 0` and with a plain `==`; rows — red on `41c6e9ab1d` on 11, and on master on 11 — providers: AllOracle — proof: red→green
- TO-31 `OuterJoinOfLimitedSourceComparedWithFirstRow` (MAJ003): LEFT, RIGHT and FULL over a paged source, one with a filter above the page, a `Distinct`, a `GroupBy` of keys and a table joined with a page, compared with the first row, beside the equality, and a page compared with `Skip(1).Max()`; rows, and the subquery moves. Over a table it stays in LEFT and RIGHT, and so does a `Max()` over the page — red on master on 12 and 18 — providers: AllOracle12Plus — proof: red→green
- TO-32 `LeftJoinComparedWithFirstRowCheckingOuterRow` (D-8): two outer tables and the first row, by a nullable key and with `p.Value1 != null` of the user; rows, `NVL2` in the SQL, and `IS NULL` for the subquery's own column — red on `41c6e9ab1d` on 12 and 18 — providers: AllOracle12Plus — proof: red→green
- TO-33 `LeftJoinBesideOuterApplyComparedWithSubquery` (SUG001): the equality beside an OUTER APPLY; rows — red on master (ORA-01799) — providers: AllOracle12Plus — proof: red→green
- TO-34 `LeftJoinComparedOnlyWithSubqueryOfManyValuesKeepsIt` (MIN004): the four templates of TO-16 without the equality, SQL only, because Oracle can refuse them — providers: AllOracle — proof: control
- TO-35 New arms of older tests (A-10): `(c.x - s) * 2` stays on 11 (test of TO-8), `c.x - (s + 1)` and `c.x - (c.x - s)` move on 11 and one of two predicates stays there (test of TO-28, SUG002), a CTE as the joined table (test of TO-20, SUG001), a lock of the joined table beside the equality (`LockedTableIsJoinedToDerivedTable` of TO-22, MIN005) — providers: AllOracle — proof: red→green
- TO-36 `LeftJoinInsideSubqueryComparedWithFirstRowCheckingOuterRow` (MAJ004): the join stands in a correlated `Count` and `Any`, the first row checks a row further out, `!= null` and `== null`; rows and `NVL2` — red on `34c794f8ce` on 12 and 18 — providers: AllOracle12Plus — proof: red→green
- TO-37 `LeftJoinOfFilteredSourceComparedWithSubqueryKeepsNullCheck` (MIN006): a paged source with a filter of its own; rows, the subquery moves, no `NVL2` — red on `34c794f8ce` — providers: AllOracle — proof: red→green
- TO-38 `LeftJoinOfSourceWithFirstRowCheckingItsRow` (D-8): the first row with the check and the row it checks both stand below the derived table; rows and `NVL2` — providers: AllOracle12Plus — proof: red→green
- TO-39 `LeftJoinOfGroupedSourceComparedWithFirstRow` (MAJ003): the equality on a `Count()` of a grouped source, `AsSubQuery` keeps the LEFT JOIN; rows, the subquery moves — red on `34c794f8ce` on 12 and 18 — providers: AllOracle12Plus — proof: red→green
- TO-40 `DeleteTests.DeleteJoinedOnFirstRowCheckingOuterRow` (SUG003): both checks; the rows that are left — providers: AllOracle12Plus — proof: control (only 12 deletes wrong rows without the function)
- TO-41 `LeftJoinInsideNestedApplyComparedWithSubqueryOverOuterRowKeepsIt` (D-10): a first row in an `Any` and in a `Concat`, a grouped subquery, an `IN` over a UNION; SQL only, because Oracle refuses it — providers: AllOracle12Plus — proof: control
- TO-42 `DeleteTests.DeleteByCountOverJoinComparedWithFirstRow` (D-10): ORA-01799 and not a wrong `DELETE` — red on `34c794f8ce` (every row deleted) — providers: AllOracle12Plus, `ThrowsForProvider` on AllOracleManaged — proof: red→green
- TO-43 `LeftJoinInsideNestedApplyComparedWithMaxOverOuterRow` (D-10): a flat `Max()` in the same place; rows, the subquery moves — providers: AllOracle12Plus — proof: control

Not pinned by a test: how many joins the derived table goes below (same rows either way), and the existing and server defects under Known limits.

## P9 Verification gates

The rows describe commit `ff086a8924` (A-7 and A-8, on the merge `33713ac26b` of `6fbd7a3935`), measured on the same tree before it was committed. `e2090d5ab5` then merged `8f45189b6e`, which touches no Oracle code; the new tests and the `FOR UPDATE` tests ran again on it on 11, 12 and 23. Counts of an earlier tree say so.

- G-01: blocked — CI (Oracle 18, 19 and 21 and Access Jet have no local server). Everything that runs here passes. Join, CTE, DML, hint and `FOR UPDATE` suites with the new tests, final code: Oracle 11 1060 tests, 0 failed, 1024 passed, 36 skipped; Oracle 12 1107, 0 failed, 1075 passed, 32 skipped; Oracle 23 1112, 0 failed, 1082 passed, 30 skipped (repeated after the server hung on its process limit, ORA-00020, and was restarted). With master's library, before A-5: 11 44 of 54 new cases fail, 12 38 of 74, 23 30 of 74, and `LeftJoinComparedWithExpressionReadOutside` on 12 and 23. Every run holds the direct and the `.LinqService` contexts in one process. Before A-7, which changes only Oracle: the two `[DataSources]` tests (TO-3, TO-4) also ran on SQLite.MS, DuckDB, SqlCe, PostgreSQL.16 and 9.2, SqlServer.2022.MS, MySqlConnector.8.0 and 5.7, MariaDB.11, Firebird.2.5, 4 and 5, ClickHouse.Driver, Sybase.Managed, Access.LibRed.Accdb, Access.Ace.Odbc, Access.Ace.OleDb, DB2, Informix.DB2, SapHana.Odbc and YDB. Firebird.3 did not run: its server cannot open the database file here. `test-diff-sweep.ps1 -IncludeWorkingTree`: chains 0, nestedChains 0, narrowedSets 29, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 5, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 7 (A-5; the counts of A-8 are in P11), continuationChains 0, oneLineQueries 0, dbLessFixtures 0.
  - A-10, final code: Oracle 11 2,338 passed, 36 skipped; 12 2,413 / 34; 18 2,412 / 38; 23 2,420 / 32; no Oracle test failed (two filters per version; `CreateDatabase("SQLite.MS")` failed three times in one of them because parallel runs of my script wrote one baseline file, no Oracle test did). SQL of the existing tests against `linq2db.baselines`: 736 common files on 12 and 740 on 23 without a difference, 703 on 11 with the seven known ones (user name). Release of the library for every target and of the tests with `RunApiAnalyzersDuringBuild`: 0 warnings, 0 errors. `style-sweep.ps1`: no findings.
  - A-11, commit `a9057818b2` on the merge `10cdb1044d` of master `926409b7fd`: the tests of the PR, 0 failed — Oracle 11 70; 12 150, 2 skipped; 18 150, 6 skipped; 23 150, 2 skipped. The wide suites of A-10 were not repeated; test-all covers them. Library (every target) and `Tests/Linq` (net10.0) in Release with `RunApiAnalyzersDuringBuild`: 0 warnings, 0 errors.
  - TO-1 `JoinTests.OuterApplyCorrelatedThroughUnionAndTakeInJoinCondition` — red on master 12 and 23, green
  - TO-2 `JoinTests.OuterJoinComparedWithEarlierSubquery` — red on master 11, green; mutations `armleft`, `armright`, `armfull` each turn their own case red on 11
  - TO-3 `JoinTests.LeftJoinComparedWithMaxOfParent`, `…BesideApply` — red on master 11, and on 12 and 23, green; mutation `armleft`
  - TO-4 `JoinTests.LeftJoinOfSourceComparedWithItsMax`, `…BesideApply` — red on master, green; mutation `skipjoined`, red on 23
  - TO-5 `JoinTests.LeftJoinComparedWithSubqueryColumnOfSource` — red on master 11 and 12 (wrong rows on 12), green; mutation `armleft`
  - TO-6 `JoinTests.LeftJoinComparedWithSubqueryInsideSubquery`, `LeftJoinComparedWithSubqueryOverFirstRow` — red on master, green; mutation `armleft`
  - TO-7 `JoinTests.LeftJoinComparedWithCountOverNullExtendedRow` — red on master 11, green; mutation `noright` (below a RIGHT or FULL JOIN), both cases red on 12
  - TO-8 `JoinTests.LeftJoinComparedWithSubqueryInArithmeticKeepsIt` — red on `e2090d5ab5`, green; mutation `noarith`, red on 11
  - TO-9 `JoinTests.JoinWithAcceptedSubqueryKeepsIt` — control; mutations `moveall`, `enterin` (23) and `rightall` (12)
  - TO-10 `JoinTests.LeftJoinComparedWithSubqueryOverBothSidesKeepsIt` — control; mutation `both`, red on 11 and 23; `JoinTests.JoinComparedWithSubqueryOverOuterRowKeepsIt` — control; mutations `nocross` (12) and `nofull` (23)
  - TO-11 `UpdateFromTests.UpdateJoinedOnSubquery`, `DeleteTests.DeleteJoinedOnSubquery` (Compared, Arithmetic), `MergeTests.MergeSourceJoinedOnSubquery`, `InsertTests.InsertJoinedOnSubquery` — red on master, green; mutations `armleft`, and `nohint` for Arithmetic
  - TO-12 `OracleTests.HintsNameTableMovedToDerivedTable` — control; mutation `nohint`, red on 11, 12 and 23
  - TO-13 the suites and baselines of G-02 — characterization
  - TO-14 `JoinTests.LeftJoinComparedWithSelectedSubquery` — red on master 11, green; mutation `noclone`, red on 11
  - TO-15 `JoinTests.LeftJoinComparedWithMaxByConditionalColumn`, `…BesideApply` — red on master, green; mutation `enterexists`, red on 11 and 12
  - TO-16 `JoinTests.LeftJoinComparedWithSubqueryOfManyValuesKeepsIt` — control; mutations `nogroup`, `noset` (12) and `aggregate` (23); `LeftJoinComparedWithRowOfSubqueryKeepsIt` — control; mutation `columns` (12); gated on 18, 19 and 21
  - TO-17 `JoinTests.LeftJoinComparedWithMaxOverSameLeftJoin`, `…BesideApply` — red on master, green; mutation `outerfirst`, both red on 23
  - TO-18 `CteTests.RecursiveReferenceJoinedOnSubqueryKeepsIt` — control; mutations `norec` (23) and `recleft` (12); `CteTests.RecursiveMemberJoinedOnSubquery` — red on master 11 and 12, green; mutation `skiprec`, red on 12
  - TO-19 `JoinTests.LeftJoinComparedWithPartOfMaxDate`, `…BesideApply` — red on master, green; mutation `notemplate`, red on 11
  - TO-20 `CteTests.LeftJoinComparedWithMaxOverCte`, `DeleteTests.DeleteJoinedOnSubquery` (OverCte) — red on master, green; mutations `ctecopy` (remote cases only) and `noclone`, red on 11
  - TO-21 `JoinTests.LeftJoinComparedWithExpressionReadOutside` — red on master 12 and 23, green; mutation `inplace`, red on 12
  - TO-22 `OracleTests.LockedTableStaysOutOfDerivedTable` — control, mutations `merged` and `joinside`; `OracleTests.LockedTableIsJoinedToDerivedTable` — red on master (ORA-01799 on 11, ORA-02014 on 12 and 23), green, mutation `nolockof`
  - TO-23 `JoinTests.OnlyJoinComparedWithSubquery` — red on `e2090d5ab5` on 18, green; mutations `eq`, `side` and `or`, red on 18
  - TO-24 `JoinTests.LeftJoinInsideExistsComparedWithSubqueryOverOuterRow` — red on `10f590f106` on 11 (ORA-00904), green; mutations `outer` (11) and `anywhere` (12, 23)
  - TO-25 `JoinTests.LeftJoinBesideSqlTextComparedWithSubquery` — green; mutations `raw`, `tabexpr`, `text`, each red in its own arm on 12 and 23
  - TO-26 `JoinTests.LeftJoinOfTableFunctionComparedWithSubquery` — green; mutation `func`, red on 12 and 23
  - TO-27 `JoinTests.LeftJoinComparedWithSubqueryBesideJoinKeepsIt` — red on `e2090d5ab5`, green; `JoinTests.LeftJoinComparedWithSubqueryOverInnerJoinedTable` — red on master (wrong rows on 12 and 18), green; mutation `eq`, red on 18
  - TO-28 `JoinTests.OuterJoinComparedWithSubqueryInOtherArithmetic` — green; mutations `full`, `other` and `bare`, red on 11
  - TO-29 `JoinTests.LeftJoinsComparedWithSubqueriesMoveBoth` — green; mutation `eq`, red on 18
  - TO-30 `JoinTests.LeftJoinComparedWithSubqueryCheckingOuterRow` — red on `41c6e9ab1d` on 11, green; mutation `valid`, red on 11
  - TO-31 `JoinTests.OuterJoinOfLimitedSourceComparedWithFirstRow` — red on `41c6e9ab1d`, green; mutations `lim`, `deep`, `nested`, `skip` (12), `left`, `right`, `mod`, `fullarm` (18), `anysub`, `anysrc` (23)
  - TO-32 `JoinTests.LeftJoinComparedWithFirstRowCheckingOuterRow` — red on `41c6e9ab1d` on 12 and 18, green; mutations `nvl` (12, 18, 23), `dep` (23)
  - TO-33 `JoinTests.LeftJoinBesideOuterApplyComparedWithSubquery` — green; mutation `oapply`, red on 12
  - TO-34 `JoinTests.LeftJoinComparedOnlyWithSubqueryOfManyValuesKeepsIt` — green; mutations `agg`, `grp`, `set`, red on 11 and 23
  - TO-35 `JoinTests.LeftJoinComparedWithSubqueryInArithmeticKeepsIt`, `OuterJoinComparedWithSubqueryInOtherArithmetic`, `CteTests.LeftJoinComparedWithMaxOverCte`, `OracleTests.LockedTableIsJoinedToDerivedTable` — green; mutations `rany`, `rbare` (11), `ctef` (11, 12), `lock` (12)
  - TO-36 `JoinTests.LeftJoinInsideSubqueryComparedWithFirstRowCheckingOuterRow` — green; mutations `oldnvl` (the condition of A-10), `nonvl`, `noown`, red on 12, 18 and 23
  - TO-37 `JoinTests.LeftJoinOfFilteredSourceComparedWithSubqueryKeepsNullCheck` — green; mutation `oldnvl`, red on 12, 18 and 23
  - TO-38 `JoinTests.LeftJoinOfSourceWithFirstRowCheckingItsRow` — green; mutations `outer` (the condition of the review), `nonvl`, red on 12, 18 and 23
  - TO-39 `JoinTests.LeftJoinOfGroupedSourceComparedWithFirstRow` — green; mutation `nogrp`, red on 12, 18 and 23
  - TO-40 `DeleteTests.DeleteJoinedOnFirstRowCheckingOuterRow` — green; mutations `nonvl` and `limit` (only below a `FETCH`), red on 12
  - TO-41 `JoinTests.LeftJoinInsideNestedApplyComparedWithSubqueryOverOuterRowKeepsIt` — green; mutations `noapt`, `set`, `h-take`, `h-src`, `h-set`, red on 12, 18 and 23
  - TO-42 `DeleteTests.DeleteByCountOverJoinComparedWithFirstRow` — green; mutation `noapt`, red on 12, 18 and 23
  - TO-43 `JoinTests.LeftJoinInsideNestedApplyComparedWithMaxOverOuterRow` — green; mutation `keepall`, red on 12, 18 and 23
  - A-8, one mutation per condition of the exception: `cte`, `dml` (12), `nested`, `chain`, `lock`, `raw`, `anywhere` (12, 23), `v11` (11); each is red in the test that TO-23 names.
  - After A-5 again: `both`, `outerfirst`, `nohint` on 11, `inplace`, `outerfirst` on 12, `both`, `norec` on 23, each red in its test.
  - No mutation (`none`): all new tests green, so the instrumented library itself changes nothing.
- G-02: pass — no existing baseline changes, so there is no changed SQL to judge. 11: 514 files, 482 same as `linq2db.baselines` master, 25 new, 7 differ only by the local user name and its length (`CurrentUser`, `TEST` there, `MANAGED` here); 12: 568 files, 522 same, 46 new; 23: 572 files, 526 same, 46 new. The new files belong to the new tests and to the test of #6336.
- G-03: pass — the new class is internal; A-10 adds one public member, the override `OracleSqlBuilderBase.BuildPredicate` in `LinqToDB.Internal`, recorded in `PublicAPI.Unshipped.txt`
- G-04: n/a — no shipped member changed
- G-05: pass — `Source/LinqToDB/LinqToDB.csproj` in Release for every target framework and `Tests/Linq/Tests.csproj` in Release for net10.0, both with `-p:RunApiAnalyzersDuringBuild=true`: 0 warnings, 0 errors
- G-06: pass — on `e2090d5ab5`: `style-sweep.ps1` no findings; `test-diff-sweep.ps1` narrowedSets 35, narrowedWithoutReason 1, localModels 1, handDuplicatedAreEqual 8, throwsGates 9, every other category 0, each hit judged in A-8. On `e23076a639` (A-10): `style-sweep.ps1` no findings; `test-diff-sweep.ps1` as recorded in A-10; the diff touches no line outside the edit-points
- G-07: pass — nothing under `Tests/Tests.Playground` changed
- G-08: pass — only Oracle provider files under `Source/`; the shared passes it calls (`CloneQuery`, `Convert`, `SqlQueryColumnNestingCorrector`) are unchanged
- G-09: pass — `code-reviewer` on Fable read the uncommitted diff on `c6f6bb0e53` twice: the whole diff (F1–F3, answered by A-4), then the delta of A-4 and the tests (nothing above MIN, answered by A-5). On 2026-12-27 it read the uncommitted diff of A-7 and A-8 on `10f590f106` with the merge of `6fbd7a3935`: no BLK or MAJ, three MIN and one NIT. MIN 1 (an APPLY in the text of an expression) and the table function it named were confirmed on the servers and fixed, MIN 2 (no test for a table expression) is TO-25, MIN 3 and NIT 4 are changed comments. No reviewer has read these last edits; the servers, TO-25 and TO-26 check them. It read A-1..A-8. On 2026-12-28 round 13 (plan-critic on Fable) read the uncommitted diff of A-9 on `e2090d5ab5`; the test arms and gates added after it had no second reader. On 2026-12-31 it read the uncommitted diff of A-10 on `41c6e9ab1d` twice, the second time after critic round 14 had changed D-7 and D-8: no BLK or MAJ, nothing above SUG in the end; it covers: A-1..A-10. A-9 was read by critic round 13 only, and its code is part of the diff read here. That diff is committed as `e23076a639`. On 2027-01-01 `code-reviewer` on Fable read `a9057818b2` (A-11) before its push: round 15.

## P10 Adjudicated (M/L)

_None yet._

## P11 Amendments (M/L)

- A-1 (2026-12-26, TO-20 went red on `.LinqService`) — E-1 copies the moved subquery with `SelectQuery.CloneQuery()` instead of `Clone()`. `Clone()` also copied the `CteClause`, and the remote serializer then threw "Unknown object 'CTE(…)'" for `LeftJoinComparedWithMaxOverCte` and `DeleteJoinedOnSubquery(OverCte)`, which pass on master 23. The edit-point and its scope are the approved ones.
  re-derives: P6 (E-1), P7 (the `SqlQueryCloneVisitor.cs:37` row), P8 (TO-20)
  conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* embedded; `test-diff-sweep.ps1 -IncludeWorkingTree` over the branch: chains 0, nestedChains 0, narrowedSets 29, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 5, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 7, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. The hand-written expectations stand where `AssertQuery` cannot evaluate the query on the client (RIGHT and FULL joins, the selector overload of `LeftJoin`, associations, `Sql.Row`); the gates are the native Access pair and the correlated-subquery refusal of ClickHouse and YDB on TO-3 and TO-4, each seen locally.
- A-2 (2026-12-26, measured while the tests were written) — test shapes that differ from P8:
  - TO-2: `max` is read once per condition. A `let` column read twice is not merged into the ON, so the first version was green on master. RIGHT compares `p.ParentID` with it, LEFT and FULL compare `other.ParentID`.
  - TO-6: the `Take(1)` arm is its own test, `LeftJoinComparedWithSubqueryOverFirstRow`, on AllOracle12Plus; linq2db refuses the shape on 11 ("could not be converted to SQL"), before and after.
  - TO-9: the RIGHT arm reads the preserved column and a subquery over the left side. With a subquery over the joined side linq2db moves the condition into the joined source before the step, so that arm could not fail. It now checks rows as well.
  - TO-14: LEFT only. FULL returns 470 of 476 rows on master 12 and 23 too, a separate defect of a FULL JOIN merged into the outer FROM.
  - TO-3, TO-4: `[ThrowsForProvider]` for native Access, whose drivers refuse a subquery in a left join's ON ("Syntax error in query expression"). Access.LibRed runs both.
  - TO-15: the `Any(…)` reads a grouping. A plain `Any` renders `EXISTS (SELECT *)` with no column, and the step skips such a query even when `EXISTS` is entered, so the first version could not fail.
  re-derives: P7 (the DuckDB and Access row), P8 (TO-2, TO-3, TO-4, TO-6, TO-9, TO-14, TO-15)
  conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* embedded; `test-diff-sweep.ps1 -IncludeWorkingTree` over the branch: chains 0, nestedChains 0, narrowedSets 29, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 5, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 7, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. The hand-written expectations stand where `AssertQuery` cannot evaluate the query on the client (RIGHT and FULL joins, the selector overload of `LeftJoin`, associations, `Sql.Row`); the gates are the native Access pair and the correlated-subquery refusal of ClickHouse and YDB on TO-3 and TO-4, each seen locally.
- A-3 (2026-12-26, round 8, O-45 and O-46) — TO-16 gets two arms, a grouped `Max()` and a UNION ALL of `Max()` and `Min()` in `= ANY {1}`; P3 names the text that uses an aggregate as rows. No edit-point changes.
  re-derives: P3 (Known limits), P7 (the `IsAggregationQuery` row), P8 (TO-16)
  conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* embedded; `test-diff-sweep.ps1 -IncludeWorkingTree` over the branch: chains 0, nestedChains 0, narrowedSets 29, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 5, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 7, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. The hand-written expectations stand where `AssertQuery` cannot evaluate the query on the client (RIGHT and FULL joins, the selector overload of `LeftJoin`, associations, `Sql.Row`); the gates are the native Access pair and the correlated-subquery refusal of ClickHouse and YDB on TO-3 and TO-4, each seen locally.
- A-4 (2026-12-26, the read of the diff, finding F1) — E-1 rebuilds the join's condition with `Convert` instead of changing it in place with `Replace`. `V = Max() + 1`, compared inside a correlated subquery and selected outside, returned NULL instead of 5 on 12 and 23, where master raises ORA-01799; under a correlated `Max()` it raised ORA-00937. TO-21 pins it.
  class: every place where E-1 touches a node that another holder can share. There are two: the subquery itself (copied since D-4) and the expression around it (this entry). `table.Joins`, `table.Source` and `join.Table` belong to one table source. Measured with 112 queries, eight expressions around the subquery in seven shapes, alone and beside a table: 11, 12 and 23 return no wrong rows, and nothing that master answers on 11 and 23 fails; changed in place, five are wrong and five raise ORA-00937 on 12. The generated queries of P3 keep their SQL except three; in 17,486 generated queries 37 differ, and those return the same rows, or fail with the same ORA-00904 (the join order of Known limits), as before this entry.
  The same read corrected tests: the `comparedAndSelected` arm of TO-20 never reached the step and has a new shape whose SQL must hold `NO_MERGE`; the "keeps it" tests (TO-9, TO-10, TO-16, TO-18) also assert that the subquery is still in the condition; TO-10's first arm checks rows on 12+; TO-17 uses `AssertQuery`; the new tests of `OracleTests` use Shouldly.
  re-derives: D-4, P7 (the `Replace` row), P8 (TO-9, TO-10, TO-16, TO-17, TO-18, TO-20, TO-21)
  conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* embedded; `test-diff-sweep.ps1 -IncludeWorkingTree` over the branch: chains 0, nestedChains 0, narrowedSets 29, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 5, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 7, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. The hand-written expectations and the gates are those of A-2.
- A-5 (2026-12-26, round 9) — tests and comments only; E-1 … E-4 keep their code.
  - TO-12: `SubQueryHintIsNotRendered` is removed. It pinned that linq2db ignores a hint it has not implemented for Oracle, and open PR #6448 makes the same call throw ("Oracle only supports FOR UPDATE subquery hints."). E-4 still writes the `QueryHint` scope only.
  - TO-10: the first arm runs on 11 too and declares ORA-01799 there with `[ThrowsForProvider]`, instead of skipping the execution.
  - TO-17: the parents are 2 and 5, so one row has no match.
  - TO-21: both queries also assert `NO_MERGE`, so they cannot pass without the step.
  re-derives: P7 (the PR #6448 row), P8 (TO-10, TO-12, TO-17, TO-21)
  conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* embedded; `test-diff-sweep.ps1 -IncludeWorkingTree` over the branch: chains 0, nestedChains 0, narrowedSets 29, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 5, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 7, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. The hand-written expectations and the gates are those of A-2.
- A-6 (2026-12-26, test-all on `e648ac523e`: Azure 27821 green, GitHub 51959726610 with five red jobs) — tests only.
  - TO-16: the row comparison is its own test, `LeftJoinComparedWithRowOfSubqueryKeepsIt`, with `[ActiveIssue]` on Oracle 18, 19 and 21, which answer the unchanged SQL with wrong rows. 12 and 23 are right.
  - TO-3, TO-4: Access Jet writes "Syntax error. in query expression", so the gates accept both texts.
  - The fifth job, SQL Server 2022/2025, failed only in `StackUseTests.TestSqlVisitorHops(2)`, which linq2db#6822 fixes. The corrections are commit `10f590f106`.
  - Everything else passed on 18, 19, 21 and Jet. Baselines: 165 files added, none changed.
  re-derives: P3 (Known limits), P8 (TO-3, TO-4, TO-16)
  conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* embedded; `test-diff-sweep.ps1 -IncludeWorkingTree` over the branch: chains 0, nestedChains 0, narrowedSets 29, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 5, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 7, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. The hand-written expectations and the gates are those of A-2.
- A-7 (2026-12-27, #6448 merged into master after the PR was marked ready) — E-12, E-13, TO-22.
  - Found by a probe over both changes: `FOR UPDATE OF p."ParentID"` over the join of the issue is right on 12 and 23 with master's SQL, and raised ORA-02014 with the step, because the step put `p` into the derived table. No test of either change saw it.
  - The step now leaves a subquery in place when its derived table would hold a locked table.
  - Round 11 answered: the limit in P3 says that wrong rows stay, TO-22 has an arm for the joined side, and a test comment names the versions.
  - On `c6f6bb0e53` + 6fbd7a3935 + this branch: 1353 tests on 11, 1377 on 12 and on 23, all green; 904 SQL files unchanged, 5 added.
  re-derives: P3 (Known limits), P6 (E-12, E-13), P7 (the #6448 row), P8 (TO-22)
  conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* embedded; `test-diff-sweep.ps1 -IncludeWorkingTree` over the branch: chains 0, nestedChains 0, narrowedSets 29, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 5, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 7, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. The hand-written expectations and the gates are those of A-2. These counts are of `10f590f106`: the sweep refuses to run during a merge, so the two tests of A-7 are swept after the merge commit.
- A-8 (2026-12-27, review 6519444738 of `10f590f106`; the user's decision) — D-5, D-6, E-1 … E-3, SC-8, TO-8, TO-12, TO-23 … TO-26.
  - MAJ001 of the review is A-7. Its own fix, to skip every SELECT with a lock, would lose `OF` over the joined table, which works through the derived table on 11, 12 and 23.
  - MAJ002: many queries that Oracle 12 and later answered rightly got slower. The user chose to keep master's SQL when the join is the only one in the query. The wider rule of the review fails on 12 (D-6).
  - MIN001: on Oracle 11 a subquery that reads an outer row raised ORA-00904 where master raises ORA-01799. It stays now.
  - P1 and D-3 said that 12 and 23 return wrong rows for a FULL JOIN alone. That was an error of the script, corrected there.
  - the Oracle filter with the final code: 1,024 passed on 11 (36 skipped), 1,075 on 12 (32 skipped), 1,082 on 23 (30 skipped), 0 failed; the SQL of 482 / 522 / 526 existing files equals linq2db.baselines, and 7 schema-reading files on 11 differ only in the name of the local user
  - Merges: `33713ac26b` brings `6fbd7a3935` with #6448, the only change in files P7 names (`Oracle11SqlOptimizer.cs`, `Oracle12SqlOptimizer.cs`, `OracleSqlBuilderBase.cs`), which A-7 answers; `e2090d5ab5` brings `8f45189b6e` (tests, `Drop`, CODEOWNERS). Neither adds an `[ActiveIssue]` gate for a defect fixed here.
  - `test-diff-sweep.ps1` over `e2090d5ab5`: narrowedWithoutReason 1 is `LockedTableIsJoinedToDerivedTable`, in the Oracle-only fixture `OracleTests`; localModels 1 is `OracleNumber`, the column of a server function.
  class: (MAJ001) every statement kind that carries a lock and every form of the hint: `GetLockedSources` reads the same hint as the builder, DML cannot reach it (`RemoveDmlLock`). (MAJ002) every statement where the derived table was not needed: the 20,925 generated queries and the 2,268 statements, split by where the join stands and what else the statement holds (D-6). (MIN001) every place where a subquery can read a row outside of the query with the join on 11: a CROSS APPLY and the condition of a FULL JOIN (kept since D-5), EXISTS and scalar subqueries, DML filters; all go through the one flag `keepOuterReaders`.
  re-derives: P1, P2 (SC-8), P3 (Known limits), P5 (D-3, D-5, D-6), P6, P7, P8 (TO-8, TO-12, TO-23 … TO-26)
  conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* embedded; `test-diff-sweep.ps1 -IncludeWorkingTree` over the branch: chains 0, nestedChains 0, narrowedSets 35, narrowedWithoutReason 1, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 8, invisibleChars 0, issueNamedMembers 0, localModels 1, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 9, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. The hand-written expectations and the gates are those of A-2. These counts are of `e2090d5ab5`.

- A-9 (2026-12-28, review 6524851602 of `e2090d5ab5` and the CI of that commit; the user's go-ahead for the local change) — D-6, D-7, E-1, E-5, E-11, E-13, SC-8, TO-8, TO-12, TO-22, TO-23, TO-27, TO-28.
  - CI: 14 cases fail on Oracle 18 only, all with master's SQL that A-8 or A-7 keeps. Oracle 18.4 runs locally now (`oracle18.cmd`).
  - MAJ002 part 1 (an INNER JOIN beside the outer join on 12 and later): kept when the condition compares a column of each side. The forms the review asked for, wrong on master, are in TO-27.
  - MAJ002 part 2 (arithmetic on 11): kept, D-7.
  - TO-12 loses its second join and its equality, so its subquery still moves.
  - Known failures are gated by issues, by the user's decision: TO-22 on Oracle 18 (#6886), the row comparison on 18, 19 and 21 (#6828), and the rows of the recursive reference on 12 and later in a test of its own, `RecursiveReferenceRightJoinedOnSubquery` (#6889). #6887 and #6888 are server defects found with the generated queries, #6894 to #6897 defects of linq2db on every database; no test of this PR reaches them.
  - TO-23 is `OnlyJoinComparedWithSubquery` now, with and without the equality: the second half has to move.
  class: (MAJ002) every statement where the derived table is not needed on a version, and every form of the condition that decides it: the equality (its two operands, its NULL form, a computed column of a derived table), the other joins (kind, position, a compared subquery of their own), the operator, the filters, the forced join method.
  - mutations, each red: 12 and later, on 18 — `eq` (24 cases), `side`, `or` (`OnlyJoinComparedWithSubquery`), `apply` (the tests beside an APPLY), `elsewhere` (nested joins); on 11 — `noarith` (TO-8), `full`, `other`, `bare` (TO-28).
  - the Oracle filter: 11: 2,335 passed, 36 skipped; 12: 2,398 / 32; 18: 2,400 / 32; 23: 2,407 / 30; 0 failed. On 12 the SQL of 522 existing files equals linq2db.baselines.
  - commits `ba14db5634` and `41c6e9ab1d` (merge of `8a940885a6`, no change in files P7 names).
  re-derives: P1, P2 (SC-8), P3, P5 (D-3, D-6, D-7), P8 (TO-8, TO-12, TO-22, TO-23, TO-27, TO-28, TO-29)
  conventions: `testing.md` → *Test layout*, *A narrowed provider set is a claim*, *Gating an assertion failure* and *A new test in an existing fixture copies its sibling's capability idioms* embedded; `test-diff-sweep.ps1` at `41c6e9ab1d`: chains 0, nestedChains 0, narrowedSets 40, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 12, invisibleChars 0, issueNamedMembers 0, localModels 1, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 9, continuationChains 0, oneLineQueries 0, dbLessFixtures 0. The hand-written expectations are those of RIGHT and FULL joins and of a recursive CTE, which `AssertQuery` cannot evaluate. The new gates are assertion failures with an issue each.
- A-10 (2026-12-31, review 6563854668 of `41c6e9ab1d`; the user's go-ahead for the local change) — P1, SC-9, P3, D-6, D-7, D-8, D-9, E-1, E-5, E-7, E-10, E-13, E-14, E-15, TO-8, TO-30 … TO-35.
  - MIN002, a regression on 11: D-9. MAJ003: D-6, with a narrower rule than the review's. MIN003: not taken, Known limits and an issue of its own, #6960. MIN004, MIN005, SUG001, SUG002, NIT001: taken.
  - Found while measuring, not in the review: the arithmetic of D-7 was too wide, and the move exposed right queries to a server defect (D-8).
  - The earlier claims "none is right on master and wrong or failing after the change" (P3) and "all right" (D-6) held for their generators only: none of them had `!= null` over the outer row, a limited source on the nullable side together with a first row, or a nullable key inside a limited subquery.
  class: (MIN003) the other comparisons that the step leaves alone: a constant, NULL, `EXISTS`, `IN`, an INNER JOIN are in P1 and TO-9, no other is known to be wrong. (MIN004, MIN005, SUG001, SUG002, NIT001) every condition of the step was mutated again, the older ones included; the ones without a red test were those of the review and `GROUP BY` of D-6, which is gone. (MIN002) every check that `IsValidQuery` applies to a column and not to a condition: listed in P7 and run. (MAJ003) every kind of nullable side a kept join can have, and every kind of subquery with a limit. (D-8) every form of a correlated condition that triggers the server defect: twenty forms run on 12 and 18.
  mutations: each red: on 11 `valid` (TO-30), `rany`, `rbare` (TO-35), `agg`, `grp`, `set` (TO-34), `ctef` (TO-35); on 12 `lim`, `deep`, `nested`, `skip` (TO-31), `nvl` (TO-32), `lock` (TO-35), `oapply` (TO-33), `ctef`; on 18 `left`, `right`, `mod`, `fullarm`, `skip`, `lim` (TO-31), `nvl`; on 23 `anysub`, `anysrc` (TO-31), `nvl`, `dep` (TO-32). Two conditions of earlier drafts (`GROUP BY` of the joined side, a column on the left side of the arithmetic) had no red test and no wrong row, and are gone.
  re-derives: P1, P2 (SC-6, SC-9), P3, P5 (D-6 … D-9), P7, P8
  conventions: `test-diff-sweep.ps1 -Ref HEAD` on `e23076a639`: chains 2, nestedChains 2, narrowedSets 45, narrowedWithoutReason 0, localModels 1, handDuplicatedAreEqual 12, throwsGates 9; against `41c6e9ab1d` new are only five narrowed sets, each with its reason, and the four chains, all in `OuterJoinOfLimitedSourceComparedWithFirstRow` and its sources (layout only, not changed yet).
  - Committed as `e23076a639`, then `34c794f8ce` merged master `3244eb0390`. The merge changes no file of P6 or P7 and no Oracle code, and adds no gate for a defect of this branch; #6828, #6886 and #6889, which gate tests here, are open. On the merged code the tests of the PR pass: 11 68, 12 130 (2 skipped), 18 126 (6), 23 130 (2), and the library builds in Release for every target framework without a warning. The wide suites of G-01 ran before the merge and were not repeated; test-all covers them.
- A-11 (2027-01-01, review 6578660414 of `34c794f8ce`; the user's go-ahead for the change, the commit and the push) — SC-5, SC-9, P3, D-6, D-8, D-10, E-1, E-5, E-7, E-15, TO-36 … TO-43. Implemented in `a9057818b2`; `10cdb1044d` merges master `926409b7fd`, which changes of P6 only other lines of `PublicAPI.Unshipped.txt`.
  - MAJ004, MIN006: D-8, one condition for both, not the one the review proposed. MAJ003 rest: D-6, the narrowing that A-10 rejected. SUG003: TO-40. SUG004: P3 and the PR description. NIT002: taken; `Layout sweep` is clean.
  - The query posted for MAJ003 does not show the defect here: linq2db writes it as an `OUTER APPLY` with a `HAVING`, right on every version. It shows when the grouped source stays a `LEFT JOIN` (`AsSubQuery`), which TO-39 uses.
  - Found here, not in the review: the wrong `DELETE` of D-10, a defect of this branch (master raises ORA-01799).
  class: (MAJ004, MIN006) every position of the checked row: the query of the check, a source below the derived table, the hinted query, a row further out, in SELECT and DML, each with a test and a mutation. (MAJ003) the other modifiers of a query that `HasModifier` can miss: `HAVING` needs a `GROUP BY`, a UNION and a window function are right in the grid of D-6. (SUG003) the other claims of the comments about DML: `ROWNUM`, 864 statements. (NIT002) `test-diff-sweep.ps1`: chains 0, nestedChains 0. (SUG004) the other counts of wrong queries in D-6 … D-10: each has its line in *Not covered* or *Found on the way* of the description.
  mutations: the new ones are in G-01 (TO-36 … TO-43), each red. Older ones whose condition stands in a method that A-11 changed, run again on `10cdb1044d`, each red: `nocross` (12, 23), `nofull` (23) in TO-10, `v11` (11) in TO-24, `mod`, `deep`, `nested` (12, 18) in TO-31, and a CTE body collected without its clause in TO-18 (12, 23). `nvl`, `dep` of A-10 are replaced by `nonvl`, `oldnvl`. The others are in methods that A-11 does not change (`GetComparedSubqueries`, `AcceptsSubqueries` besides `HasModifier`, the choice of the target, the validator).
  re-derives: P2 (SC-5, SC-9), P3, P5 (D-6, D-8, D-10), P7, P8
  conventions: `test-diff-sweep.ps1 -Ref HEAD` on `10cdb1044d`: chains 0, nestedChains 0, narrowedSets 53, narrowedWithoutReason 0, localModels 1, handDuplicatedAreEqual 12, throwsGates 10, issueCitedExclusions 0, issueCitedValues 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, invisibleChars 0, issueNamedMembers 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0. Against A-10 new are eight narrowed sets and one throws gate. Embedded `testing.md` → *A narrowed provider set is a claim*: the eight tests are Oracle 12+ (one of them every Oracle), because the SQL and the error are Oracle's, and 11 has no `APPLY` and refuses a correlated first row; each says so above the attribute. *Gating an assertion failure*: none gates an assertion. *A new test in an existing fixture copies its sibling's capability idioms*: TO-42 names the exception as the older ORA-01799 gates do, with the message measured on 12, 18 and 23 in G-01; 19 and 21 run in test-all.

## P12 Critic verdict (M/L)

**Current verdict: weak**

### Rounds 1–4 — weak

Fable, read-only; on the merge guard that D-1 now rejects. Objections O-1 … O-20 were answered in that design; the ones that still bind:

- O-7, O-8, O-12 a subquery reaches the ON by more than one way — answered by D-1: the way no longer matters
- O-10 a reader inside `EXISTS` on Oracle 11 — Known limits (N4)
- O-13, O-18 the rule must not catch what Oracle accepts, nor enter `EXISTS` and `IN` — D-3, TO-9
- O-15, O-17, O-20 DML whose target sits in the derived table — answered by U-5: the step runs after the target is resolved; TO-11

### Round 5 — weak

Fable, read-only; on the guard plus a last step to `OUTER APPLY`. Objections:

- O-21 the predicate may be wider or narrower than what the server refuses — answered by measurement: the 780 statements of U-1; D-3
- O-22 a RIGHT or FULL JOIN elsewhere in the statement meets the new APPLY — accepted: that step is gone; HA1 … HA5 are right with the prototype on 11, 12 and 23
- O-23 a condition inside a SELECT column — accepted: HE1 and HE2 are right with the prototype on 12 and 23 (HE2 is refused by linq2db on 11); TO-6
- O-24 tests must assert the SQL where the rows do not differ — accepted: TO-8, TO-9, TO-10
- O-25 claims wider than the evidence — accepted: P1 and P3 rewritten with counts
- O-26 helpers shared between the optimizers need public API — answered: E-1 is internal to the provider
- O-27 (lead) the reason against a last step in the provider no longer holds — accepted: it became D-1

### Round 6 — weak

Fable, read-only; on this design. Objections, each run on 11, 12 and 23 (with 176 more queries than before the round):

- O-28 a compared subquery whose own join reads the outer row may be refused by `IsValidQuery` after the move — not reproduced: linq2db builds an APPLY there before the step (CR1, CR1i); the other forms are right; P7
- O-29 a row compared with a subquery — accepted, a real regression on 12 and 23: only a one-column subquery moves now; D-3, TO-16
- O-30 a compared subquery that has such a join itself — accepted, it kept ORA-01799: inner queries are processed first; D-4, TO-17
- O-31 the other tables of a derived table can read an outer row too — not reproduced in 36 shapes; D-5 now says that only the subquery matters
- O-32 a subquery that fails for a row another predicate rules out — accepted, a user-visible delta: P3, Known limits
- O-33 the hint test on the top query proves nothing — accepted: TO-12 uses a nested query
- O-34 the row tests are narrowed to Oracle without a measured reason — accepted for TO-3 and TO-4; P8 states the reason for the rest
- O-35 INSERT … SELECT, table hints, a control for the baselines parser, a recursive CTE — accepted: TO-11, TO-12, P7; the recursive member was a real regression on 23 and has its own check, D-5, TO-18
- O-36 missing rows of the impact map — accepted: the render-time pass, `FinalizeSelect`, the root query, `IsValidQuery` on 12 and 23; P7

### Round 7 — weak

Fable, read-only; a delta round on the parts new since round 6. The order of processing, the walk over CTE bodies and the list of positions with many rows hold. Objections, each run on 11, 12 and 23 where it names a query (17 more queries, 5 more statements):

- O-37 the one-row helper accepts a source with a join beside a `Take(1)` — accepted, reproduced (ORA-01427 for a query that is right on 12 and 23): only an aggregate moves out of a template now; D-3, TO-16
- O-38 one row does not mean that the text uses it as a value — accepted, reproduced (`EXISTS t.col`): the same change; the separate rule for condition templates became unnecessary and is gone
- O-39 `SqlFragment` and `SqlFunction` can hold a subquery too — `SqlFunction` is entered like any other node, its arguments are values; the callers of `SqlFragment` pass no subquery; P7
- O-40 the recursive check has one test for three clauses — accepted: TO-18 has three arms; Known limits now counts the wrong rows on 23 as well
- O-41 TO-3 and TO-4 on every provider contradict the deferred DuckDB and Access row — accepted: P7 and P8 name the local runs and the CI run
- O-42 the copy of a subquery that reads a CTE points at a copy of the clause — not reproduced: eight queries, a DELETE and an INSERT are right; TO-20
- O-43 `….First().Day` and a row found by its key have no test — measured: the first is right with the step (linq2db puts `EXTRACT` inside the subquery), the second keeps master's SQL; no test of their own

### Round 8 — weak

Fable, read-only; on A-1, A-2 and the parts that round 7 left. A-1 holds on every point: what the copy shares, the nesting pass, a statement cloned again, the recursive check, a CTE body, set operators. TO-2, TO-6, TO-9, TO-14 and TO-18 hold. Objections, measured on 12 and 23:

- O-44 a window function declared as an aggregate has many rows — not reproduced: `Sql.Window` and `Sql.Ext` with `OVER` stay in the condition, rows as on master (TW1–TW3); D-3
- O-45 a text can use an aggregate as rows — reproduced for `EXISTS {0}` (TW5), right for `= ANY` (TW4); accepted as a limit: P3
- O-46 the GROUP BY and set-operator parts of the aggregate check have no test — accepted: TO-16 has two more arms, and each fails with ORA-01427 without its part; that is A-3, attacked by this round before it was written
- O-47 the Access gates name OLE DB too, which P8 does not list — measured: `Access.Ace.Odbc` and `Access.Ace.OleDb` both refuse the first spelling with that text; Jet runs in CI only
- O-48 `[ThrowsRequiresCorrelatedSubquery]` is a claim about ClickHouse and YDB — measured: `ClickHouse.Driver` and YDB both throw it

### Round 9 — weak

Fable, read-only, dispatched as `code-reviewer` on the written diff; on A-4 and on the tests and comments. A-4 holds: `Convert` gives a new identity only to the nodes between the condition's root and a moved subquery, a kept subquery, a column and a table source keep theirs, and the keys compare by reference. Objections:

- O-49 the both-sides test skips its query on 11 without a trace — accepted: A-5, TO-10
- O-50 TO-21 can pass without the step — accepted: A-5
- O-51 `SubQueryHintIsNotRendered` pins an unimplemented hint and meets PR #6448 — accepted, confirmed in that PR's diff: A-5, TO-12
- O-52 TO-17 has no unmatched row — accepted: A-5
- O-53 five comments say less or more than was measured — accepted for four; the comment of the #6336 test is the inherited one

A-5 answers this round, which attacked its content before it was written.

A-6 comes from the CI run, not from a round; it changes no edit-point of `Source/`.

### Round 11 — weak

Fable, read-only; on A-7 and its uncommitted diff. No shape found that works on master or on the branch before the merge and breaks with A-7. Objections:

- O-47 the limit in P3 says that the inline form with `OF` is right, while P1 records wrong rows for that SQL — accepted and measured, five shapes on 11, 12 and 23; P3
- O-48 no test reaches the check of the joined side — accepted: an arm of TO-22, mutation `joinside`
- O-49 a test comment is true on 12 and later only — accepted
- O-50 a column of `OF` that the helper cannot resolve falls back to every source — recorded: nothing moves then, SQL as on master; no test
- O-51 (lead) `OF` over a column read through a nested sub-query of several tables — not verified; the critic expects no regression

### Round 12 — weak

Fable, read-only; on A-8 and its uncommitted diff. No shape found that is worse than on master. Objections:

- O-1 a join inside SQL text or a view is not seen — confirmed on the servers. Text switches the exception off (TO-25, TO-26); a view is a limit in P3.
- O-2 two tables of one FROM are a join without a `SqlJoinedTable` — measured: right on 12 and 23 in 252 statements and in the `sub cross` form of the generated queries; two root sources are not one table and move.
- O-3 TO-23 cannot show four of its mutations — accepted: TO-23 names the test that each condition turns red.
- O-4 the rule for the SELECT itself has no reason — answered with a measurement in D-6: a scalar subquery or an EXISTS raises ORA-01799 in 94 of 108 queries. SC-8, D-6 and the comments say it exactly.
- O-5 the generated queries on 11 cannot show an outer reader — accepted as worded in D-5; the evidence is the two hand-written queries, TO-24 and the DML tests, which are green on 11 after A-8.
- O-6 the outer forms are not named — `Take`, `Skip`, `Distinct`, `GroupBy`, a window function, `Concat` with a branch without a join, columns with a correlated subquery and eight filters were measured, 1,695 queries, all right on 12 and 23. No paging arm: the rule does not read them.
- O-7 the mutations of TO-8 and TO-12 were not repeated with the second join — repeated on 11 and 12: without the hint `HintsNameTableMovedToDerivedTable`, `DeleteJoinedOnSubquery`, `LeftJoinComparedWithSubqueryInArithmetic` and `LeftJoinComparedWithMaxOverCte` are red. It also showed that beside a second join 11 answers the arithmetic test rightly without the hint, so the test now runs both forms.
- O-8 IN2 and CR8r return to master's error without a test — accepted: the defect is in how a subquery in a comma list is written, for every provider, and is outside of this change (P3).

### Round 13 — weak

Fable, read-only; on A-9 and its uncommitted diff. No shape found that breaks with the rule. Objections, measured on 11, 12, 18 and 23:

- O-1 D-7 keeps what P1 calls wrong — accepted: measured again, P1 and D-3 say now which mixed operands are wrong; the test comment is narrower.
- O-2 a kept comparison can render as `… OR … IS NULL` — measured on 11, 12 and 18: right in every such form (D-6, D-7).
- O-3 D-7 names fewer positions than the code keeps — measured in eight positions, LEFT and RIGHT: no wrong row (D-7).
- O-4 19 and 21 are not measured — accepted: the comment names 12, 18 and 23; the legs of 19 and 21 in test-all are the gate for them.
- O-5 conditions without a test — accepted: arms for the two sides, the operands, the operator, every outer join (TO-23, TO-29), the second subquery, a FULL JOIN beside the join, the RIGHT JOIN and two predicates on 11 (TO-8, TO-28). Two root tables stay without a test, as TO-23 says.
- O-6 forms that the rule accepts and D-6 did not name — measured: an OR around the subquery, a client collection on 18; the third table and the NULL-extended one were in the 5,880 statements.
- O-7 stale text — corrected.

### Round 14 — weak

Fable, read-only; on A-10 and its uncommitted diff, together with a `code-reviewer` read (Fable) of the same diff: no BLK or MAJ, three MIN. Both named the same weak place, the first form of D-8. Answers, measured on 11, 12, 18 and 23:

- O-1 to O-4 and MIN-1, SUG-1, SUG-3: `IsDistinct` in the copy has the wrong nullability context, can meet a row, compares CHAR differently and misses `!=` and a check of the user — accepted: replaced by E-15, D-8 rewritten.
- O-5 a limit in a branch of a UNION is not seen — measured: such a joined side is right with master's SQL (D-6, both branches limited).
- O-6 a limit on the preserved side — measured: paged and grouped outer sources over a joined table, none of 72 with a limited subquery is wrong.
- O-7 DML turns the limit into ROWNUM before the step — confirmed: an INSERT stored wrong values on 12 and 18; E-15 does not read the limit, so it is right now.
- O-8, SUG-2 the marker is any query hint — accepted as is, a P7 row says who sets and reads it.
- O-9, MIN-2, MIN-3 assertions — accepted: `NVL2` is asserted, and the page compared with `Max()` checks its rows.
- D-7, not checked by the critic: `c.x + s * c.y` — wrong on 11; led to the random expressions and the present rule.

### Round 15 — weak

`code-reviewer` on Fable, read-only; the diff of `a9057818b2` (A-11): no BLK, no proven MAJ. Answers, measured on 12, 18 and 23 where a server decides:

- F-1 a compared subquery whose filter holds a plain `EXISTS`, `IN` or a CTE, with the outer row read inside, is still moved — measured: right in all 9 runs of each (three data sets, three versions), in an `Any`, a select list and a `DELETE`. A scalar subquery there is refused by linq2db on master too.
- F-2 a first row of DML without an order has only a `ROWNUM` condition and is moved — measured: right in the same 9 runs, and in the 864 statements of D-10.
- F-3 TO-42 names the managed provider only — as every Oracle gate in the repository; no other Oracle client runs in CI.
- F-4 TO-41 has no control that its wrapper moves anything — the mutations are that control: each of the five turns it red.
- F-5, F-6 wording of two comments (19 is wrong too, by the review) and a loose `NVL2(` assertion — accepted as they are; TO-37 asserts the absence.
- A CTE body visited twice through its table — no: `VisitCteClauseReference` does not enter the body.
- Its question about a query inside that is SQL text led to the 432 checks of D-10.
