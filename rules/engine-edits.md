---
paths:
  - "Source/LinqToDB/**/*.cs"
---

# Editing the engine (`Source/LinqToDB`)

Before the first edit:

- **List the existing tests that exercise the path**, and read the KB area's `issues.md` / `tech-debt.md`.
- **Offer the root-cause fix** next to a prescribed mechanical one, with its trade-offs.
- **Repairing dead or broken code:** its body and its conditions are both in scope.
- **A fix in shared core gets a provider-agnostic core test**, not only the consumer's repro.

Facts that wrong fixes here have missed:

- **Async DML builds the sync expression.** Matching the sync `Update` / `Insert` / `Delete` method infos already covers the async overloads.
- **`SqlExpressionConvertVisitor` runs twice**, the second time per select clause with no enclosing statement. It visits children first, so a provider hook sees operands already lowered.
- **The query-cache key is taken before any builder runs.** A captured value that a builder evaluates needs `MarkAsValue` or `[SqlQueryDependent]`, or the next execution reuses the old value.
- **A literal can be a parameter in one place and folded in another** (`flag && r.Active == flag`, with a value converter on `Active`). The parameter takes it out of the cache key, so the folded use needs its own compare. Test a cache change with the same literal in both places, and with `flag && <column>`: a bare `flag ? a : b` is simplified before the key is made. (#6185)
- **Letting a command be cached also removes its render per execution.** That render turned `= @p` into `IS NULL` for a parameter bound as NULL. Run each affected query once with a value and once with NULL, and include a non-nullable CLR type that binds NULL: an enum member with `[MapValue(null)]`, or a `ValueConverter` that returns null.
- **A parameter accessor turns a null into `default(T)` when a nullable value is converted to a non-nullable type** (`CorrectAccessorExpression`, #820). That is harmless in a guarded filter, but a setter stores the 0. Test setters with a null variable. (#6805)
- **`BuildConstant` can drop the conversion around a literal**, including an `Expression.Convert` with its own method. It does so when `ValueToSqlConverter` can't write the converted type (an enum) but can write the original one. The same goes for any immutable expression, such as `"1".Length`. A variable keeps the conversion. Evaluate the conversion of every value that passes `CanBeConstant` before building it, and test setters with a literal, an immutable call and a variable. (#6268)
- **`BuildSequenceResult.Error` inside a projection is a fallback signal, not a failure.** Throw when the fallback would lose information.
- **Recognising a constant by its value has two traps.** `TryEvaluateExpressionForServer` does not read a `SqlUnaryExpression`, so `-0` is not seen as a zero. `DefaultValue.GetValue` returns what the application registered, not the CLR default: use `GetDefaultValue()` from `ReflectionExtensions`. (#6955)
- **A computed expression's `DataType` comes from the mapping schema**, not from its operands.
- **A join's context carries the first source's mapping schema.** Ask the table's own context instead.
- **An inlined parameter is written as a bare literal, and its value is not known at build time.** "It may be an integer in SQL" is enough to add a redundant cast, not to type a result.
- **`DbDataType.WithPrecisionScale` and `WithDataType` keep `DbType`**, and the SQL builder writes `DbType` first. When the type comes from the mapping schema, clear it with `WithDbType(null)`.
- **`Select.IsDistinct` is not only `Distinct()`.** `DistinctByBuilder` sets it together with `DistinctOn`, and `SetOperationBuilder` sets it for an emulated `Except` / `Intersect`. List the writers before keying on it.
- **`CanBeNullable` hides two kinds of NULL.** `SqlSearchCondition` answers false although the condition can be UNKNOWN, and columns, casts and conditionals pass that on. `SqlRowExpression` answers true only when all its values are nullable, but one NULL value makes a comparison UNKNOWN. `QueryHelper.CanBeNullableOrUnknown` looks at the top node only. It also answers true for some values that are never NULL: `SqlConditionExpression` recognises a null check only when the guarded branch is exactly the tested expression, so `j == null ? 0 : j.Val` reads as nullable. That is harmless for an extra sort key, but not a reason to throw.
- **`NullabilityContext` answers two questions: "NULL in this query" and "NULL as declared".** The second is asked with `NullabilityContext.NonQuery` (`CanBeNullAsDeclared`, `ExtractNotNullCheck`), so letting `CanBeNull` see one more join changes that answer too. Before such a change, grep `NullabilityContext.NonQuery`. Then run a calculation and a collection association over the shape on master, on the branch and as `AsSubQuery`, with a missed row and a NULL foreign key in the data. (#6754: a calculation lost its `COALESCE`, and an association matched children with a NULL key.)
- **Unwrapping a column down to a `SqlField` does not prove a plain column.** A column read through a correlated `FirstOrDefault()` ends in one too.
- **A column of a CTE ends in a `SqlCteTableField`, which is a `SqlFieldBase` but no `SqlField`.** `QueryHelper.GetUnderlyingField` returns null for it, and `SequenceHelper.GetTableOrCteContext(builder, path)` finds nothing for a member of a CTE, so code that reads null as "not a column" goes wrong without an error. SQL Server can update and merge into a CTE: test a changed setter path with a CTE as the target, and with a CTE joined with its own table. (#6870)
- **One `SqlSearchCondition` instance can stand in two places**, for example when a join condition reads a selected condition twice. A fold that is right only for one position (a filter, below a null check) must work on a copy. Test it with a join condition that reads the column once directly and once below a NOT. (#6749, #6898)
- **An aggregate whose argument reads only outer columns is computed in the outer query.** `(SELECT MAX(outer.x) FROM Child …)` collapses the outer query to one row on SQLite, and DuckDB refuses it. So a change that turns an inlined constant into a column of an outer query breaks a nested `Max` / `Sum` over that value alone, although master was right. Test that shape with data where every row matches, and with an argument that also reads a column of the nested query. (#6735) Not every database does this: Access and Oracle 11 compute such an aggregate in the nested query, and MySQL 5.7 and MariaDB do so inside a filter, so master is right there. A fix that reads the outer column through a derived table adds a correlation level, which these four refuse (`SupportedCorrelatedSubqueriesLevel = 1`). Run such a fix on them too. (#6735 round 2: 16 of 29 queries that were right on Oracle 11 were refused, and the new tests ran on SQLite and DuckDB only.)
- **A context that answers `BuildPurpose.Traverse` with its own path stops every walk that steps only through `PassThroughContext`**, such as `IsReferenceTo`.
- **`QueryHelper.EnumerateAccessibleSources(query)` also returns the tables inside nested sources, and never a row further out.** So "the expression reads one of these sources" does not mean "it reads an outer row". Test which of the queries between the current one and the target own the source. Check it with a filter inside a nested source and with a join inside a nested query. (#6824: the first got an unwanted rewrite, the second missed a needed one and returned wrong rows.)

Details and more cases: `Grep` `^### ` in [`../docs/architecture.md`](../docs/architecture.md), and *Before coding — situational checklist* in [`../docs/bug-investigation.md`](../docs/bug-investigation.md).
