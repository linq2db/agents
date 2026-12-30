# Work plan: issue-6719-fix-registered-enum-column — Columns of an enum that maps onto another enum

**Tier:** L  ·  **Status:** implementing  ·  **Approved-at:** 2026-12-30 (user, after critic round 4; A-1 with the commit)  ·  **Branch:** issue/6719-fix-registered-enum-column
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Terms: `S` is an enum with a database mapping (`[MapValue("M")] Male`), `E` an enum that maps onto it, by `SetDefaultFromEnumType(typeof(E), typeof(S))` or by its own `[MapValue(S.Female)]`. The base is `origin/master` `13143020e`, moved to `b1f8ff5b4` before the commit. Pull request: [#6925](https://github.com/linq2db/linq2db/pull/6925).

## P1 Problem

[#6719](https://github.com/linq2db/linq2db/issues/6719) and its [comment](https://github.com/linq2db/linq2db/issues/6719#issuecomment-8188071429): a column declared as `E` is not treated as a column of `S`. linq2db follows only the first step, `E` to `S`, and stops at an enum that no provider knows how to store.

- **Type.** `CreateTable` gives the column `INTEGER`, while literals and the multi-row copy of `CreateLocalTable` send the text `'F'`. SQLite stores the text and a table created this way reads every row as the first member; DuckDB refuses the insert.
- **Value.** A captured `E` value beside the column is sent as its number: `.Set(r => r.Kind, r => api)` and `db.Insert(row)` store `1` where `'F'` belongs, and `r.Kind == api` finds nothing on SQLite and throws on DuckDB. A column therefore holds numbers or codes depending on how the value was written.
- **Nullable.** An `E?` column never finds the registration, so even a literal stores `1`.
- **No type at all.** An `E` mapped by its own enum-valued `MapValue`s fails with "Database column type cannot be determined automatically".
- **Number and NULL mappings.** When `S` maps onto numbers (`[MapValue(10)]`) or has a `[MapValue(null)]` member, converting between `E` and `S` throws.

Measured on master: 168 of 212 cases (`CreateDatabase` included) of the new fixture are red on SQLite.MS and DuckDB, in 28 of its 36 test methods.

## P2 Success criteria

- SC-1 A table created from an `E` / `E?` column has the column type that `S` / `S?` gives, and rows written through it round-trip, with and without `[Column]` attributes; `E?` follows `E`, whether it is registered too or not. → TO-1, TO-2, TO-3, TO-17
- SC-2 Every write path stores the code of `S`: setters, values, entity and projected inserts, upsert, merge, bulk copy. → TO-4, TO-5, TO-6, TO-7
- SC-3 A filter by a client value (captured, literal, compiled, in a list, joined, compared with a number) returns the rows that the same filter over an `S` column returns. → TO-8, TO-20
- SC-4 Inheritance discriminators of type `E` and `E?` are written, filtered and read by code, over a chain of three enums as well. → TO-9, TO-10, TO-37
- SC-5 A client value beside an `E` column in one SQL value (conditional, coalesce, set operation over a projection) is written as the column's code and reads back. → TO-11, TO-12
- SC-6 `S` stored as numbers, by name or without mappings, and `E` mapped by its own `MapValue`s, round-trip; so does a member of `S` that maps to `NULL`. → TO-13, TO-14
- SC-7 `ToString()` of an `E` or `E?` column stored as text answers with `E`'s member names, also for a member that `S` does not have. → TO-15, TO-31, TO-38
- SC-9 Members correspond by number, a chain is followed to its last enum, and a number the last enum cannot hold is refused. → TO-21, TO-22
- SC-10 A value without a column, and the two public mapping methods, answer as on master. → TO-23, TO-24
- SC-11 A member of a raw SQL parameter object is sent as a member of type `S` is. → TO-25, TO-39
- SC-8 Mappings that say something else win: a value converter, a converter between `E` and `S` registered in the schema or globally, a data type or a `DataParameter` converter registered for `S`; two enums that name each other do not loop. → TO-16, TO-18, TO-32, TO-33, TO-35, TO-36, TO-39, TO-40, TO-41

## P3 Constraints & anti-goals (M/L)

- A value without a column (`Sql.AsSql(api)`, a raw SQL argument) is sent as on master. `.claude/docs/dead-ends.md` › *mapping a column-less registered-enum parameter by where it is built* records why.
- `Converter.GetDefaultMappingFromEnumType` and the static `ColumnDescriptor.ApplyConversions(MappingSchema, …)`, both public, answer as on master. The public instance members `ApplyConversions(Expression, …)`, `GetDbDataType`, `GetConvertedDbDataType`, `DataType` and `CanBeNull` of a column of `E` answer as for a column of `S`: that is the fix.
- New public API only in `LinqToDB.Internal.*`: `ConvertBuilder.GetMappedEnum` and `GetMappedEnumConverter`, which a provider's mapping schema calls (`code-design.md` › *Provider-called core methods are public*). The other helpers are `internal`.
- SQL of enums that do not map onto another enum is unchanged; no existing baseline moves.
- **The mapping wins (maintainer's decision).** linq2db does not look at what the database holds. A column that does not match the mapping, such as an integer column under an enum mapped to text, is an error of the mapping: it gets no support, no test and no fallback, and it does not hold the fix back to a major version. Such a column can have worked by accident for variables, and stops working. The release note has one line: change the column, or register the enum as `int` (an `E` with its own `MapValue`s ignores a registration, on master too, TO-36; there a value converter does it).
- **Rows that the bug wrote.** A text column, which matches the mapping, can hold `'1'` where master wrote a variable. Master finds such a row by a variable but throws when it reads the row; after the fix it is not found either. These rows need an `UPDATE` to the code; the release note says so.
- **User-visible delta: a number cast to `E` beside a client value.** `Select(r => new { K = (E)r.IntColumn }).Concat(… new { K = api })` sends numbers on both sides on master. After the fix the client value is a code: strict databases refuse the query and SQLite returns a wrong member, as for `S` (P10).
## P4 Unknowns (M/L)

- U-1 Does the exact model of the issue fail as described? No: it is worse on creation (`INTEGER` column, text inserted), not only on reading. — resolved-by probe (master, SQLite.MS and DuckDB)
- U-2 Does the remote context read `E?`? The server asked the default mapping of `E?` and got `int?`, so `'F'` was parsed as a number. Fixed by E-7. — resolved-by probe
- U-3 Can `E` be converted to an `S` with number `MapValue`s? The general converter goes through the number and looks it up as a `MapValue` ("Cannot convert value '1: System.Int32'"). It also breaks reading. Fixed by E-1's converter. SQLite returns `long`, which does not match `MapValue(int)`, so the reader converts the number first (E-4). — resolved-by probe
- U-4 `S` with a `[MapValue(null)]` member: master throws on every read (8 of 8 cases). With the fix it round-trips. Filtering by that member finds nothing on a direct connection and differs from the remote context, and a plain `S` column does the same. — resolved-by probe with an `S` column as the reference
- U-5 `cond ? api : r.Kind`: master throws on SQLite and DuckDB; with the column fix alone SQLite returned a wrong member. Fixed by E-6. — resolved-by probe
- U-6 Which descriptor does a member of an anonymous type or DTO bring? Its own: `GetEntityDescriptor(type).FindColumnDescriptor(member)`, whose type is set in the constructor when there is no `[Column]`. Following the chain only in `GetDbDataType` left the parameter typed `Int32` with the value `'F'` (five servers threw). Fixed by E-2 in the constructor. — resolved-by probe
- U-7 Which other query shapes answer differently for an `E` and an `S` column? 40 shapes run through both, direct and remote: 75 of 162 cases differ on master and 23 with the prototype. Of those 23, seven are the scalar set operations of P10, four are the exception of U-9 thrown on the server instead of the client, and twelve answer exactly as on master. — resolved-by probe (scratch `RegisteredEnumParityProbe`, SQLite.MS and DuckDB; the first 33 shapes also on five servers)
- U-8 Does Oracle need more? Its schema has its own `decimal` to enum conversion with the same second step (E-5). — resolved-by scout, then a run on Oracle.19.Managed
- U-9 An undefined member (`(E)99`) selected into an anonymous type is written as the text `'99'` and throws `LinqToDBConvertException` when it is read. A plain `S` column answers with the same exception, direct and remote (P10). — resolved-by probe with an `S` column as the reference
- U-10 Does the change combine with [#6277](https://github.com/linq2db/linq2db/pull/6277)? Yes: on a trial merge with `b4e065c6f` all of `EnumMappingTests` and the new fixture pass on SQLite.MS and DuckDB except `RegisteredEnumCastNestedUnmappedLiteralDistinct` on SQLite.MS direct, which is U-9 (P10). — resolved-by probe (trial merge, one conflict in `VisitConditional`, both parts kept)
- U-11 Do raw SQL parameter objects change? Yes: their members have a descriptor, so E-2 changed the type while the value kept its first step. With the type of the code, Oracle, MySQL and SQL Server cut the name `Female` to `F`, which is the right code only by coincidence. Fixed by E-11. — resolved-by critic round 1 and a probe; on master a parameter object finds its row in a text column on none of six databases; after E-11 `E` and `E?` answer as `S` on all seven
- U-13 Which shapes named by the critic differ? 23 more shapes on six databases: `GetValueOrDefault` with and without an argument (fixed by E-10), `NULLIF`, an in-memory list inside `Any`, and a sub-query arm of a conditional (as on master, P10). `Between`, `Lag` with a default, DML output, eager loading, deep conditionals and nested set operations agree with `S`. — resolved-by probe (scratch `RegisteredEnumParityProbe2`)
- U-15 Does a value converter win everywhere? Not in `GetValueOrDefault()`, which wrote a code beside the converter's column; fixed in E-10. `ToString()` over a converter column answers the same with and without a registration. — resolved-by probe
- U-16 What does a data type registered for `S` do? With `[Column]` a column of `E` already took it on master. Without, the column was typed as a number while text was sent; fixed in E-2, both now equal `S`. — resolved-by probe
- U-17 What does a member of `E` that `S` lacks do? `(E)7` is stored as the text `7`, on master and with the fix, for an entity, a variable and a literal, and reading it throws, as for `S`. `ToString()` answers its name, on master `7`. — resolved-by probe

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — A column of `E` is a column of `S`

- **chosen:** type, value, nullability and reading of the column follow the chain of enum mappings to its end. The rule is applied where a column descriptor is present.
- **rejected:** resolving the chain inside `GetDefaultMappingFromEnumType` — it is public, also decides values without a column, and on PostgreSQL would send a raw enum for `E?`; recorded dead end. Refusing such columns with an error — a chain of enums is what the registration asks for, and part of it works today.
- **why this:** it has a reference to test against: the same query over an `S` column.
- **failure mode of the choice:** a client value that reaches SQL beside the column without its descriptor is still sent as a number. U-7 is the search for such places.

### D-2 — `E?` columns are included

- **chosen:** `E?` always follows `E`'s mapping. A registration of `E?` itself is not asked for once `E` maps onto an enum.
- **rejected:** honouring a registration of `E?` apart from `E` — one enum would have two storage forms, and every place where a value meets a column of the other nullability has to know which; it was built and removed. Leaving `E?` numeric — then `Kind` and `Optional` of one row store different things, and `r.Kind == r.Optional` compares a code with a number.
- **why this:** one rule for a row. The reader already accepts codes for `E?`.
- **failure mode of the choice:** a registration of `E?` onto something else beside `E` onto `S` is ignored, where master honours it for `E?`. Two storage forms of one enum are a contradictory mapping (P10).

### D-3 — Between `E` and `S`, members with the same number correspond

- **chosen:** `GetMappedEnumConverter` casts, unless a registered converter or a `MapValue` relates the two enums. Used only for columns, literals typed as `E`, and the reader.
- **rejected:** changing `ConvertBuilder.GetConverter` for every enum pair — values without a column would then send a number silently where they throw today.
- **why this:** it is what the general converter already does whenever `S` has no number `MapValue`s.
- **failure mode of the choice:** two enums with the same names and different numbers correspond by number, which is master's behaviour for text mappings (TO-21). A number outside the range of `S`'s underlying type would be cut to another member, so the conversion is checked and throws `OverflowException` (TO-22), as #6277 refuses it for casts. #6277 converts a C# cast `(E)column`, always by number; this rule converts storage, where a `MapValue` that names the other enum wins. The two differ on purpose for an enum with its own `MapValue`s.

### D-4 — A client arm of a conditional is visited again with the other arm's column

- **chosen:** only when no descriptor is in scope, the type maps onto another enum, and exactly one arm has a column.
- **rejected:** suggesting a descriptor before visiting, as coalesce does — it visits both arms once more for every conditional, a known cost on nested ones. Refusing the shape — the literal form works on master.
- **why this:** the second visit happens only for the shape that needs it, and only on the client arm.
- **cost:** a client arm is visited at most twice at any depth: the second visit has a descriptor in scope, so nothing inside it is visited again, and an outer conditional finds the column of the inner one. Two shapes with four levels agree with `S` (U-13).
- **failure mode of the choice:** an arm that is a sub-query selecting a client value keeps its number, as on master (P10).

### D-5 — `Kind.ToString()` compares with the stored values

- **chosen:** `GetStoredValues` lists the database values of a member through the chain. An enum without a chain does not call it, so alias members keep master's SQL.
- **rejected:** leaving it — the column becomes text, and the translation then returns the stored code instead of the member name.
- **why this:** the existing `CASE` stays; only the source of its values changes.
- **failure mode of the choice:** a stored value that no member of `E` maps to falls to the default branch and is answered as it is, as today. A member without a counterpart is stored as its number and answers its name (U-17, TO-31).

### D-6 — Where the chain of a column's type ends

- **chosen:** `GetStorageEnum` stops before an enum with a data type of its own and at an enum with its own `DataParameter` converter. The data type registered for the next enum is then the type of the column; the converter leaves the type as on master.
- **rejected:** following the chain regardless — a `SetDataType(typeof(S), …)` that master already honours for a `[Column]` of `E` would be lost.
- **why this:** both are explicit statements about the column, and master honours both for `E` with `[Column]`.
- **failure mode of the choice:** with a `DataParameter` converter on `E` the created column keeps its number type, as on master (P10).

## P6 Edit-points

- E-1 `Source/LinqToDB/Internal/Conversion/ConvertBuilder.cs:GetMappedEnum` — new internal helpers beside `GetDefaultMappingFromEnumType`: `GetMappedEnum`, `GetEnumStorageType`, `GetMappedEnumConverter`, `ChangeToMappedEnum`, `ChangeToLastMappedEnum`, `GetStoredValues`, `HasNullMember`, `CorrespondByNumber` (asks the schema and the static `Converter` for a registered converter, for the enums and their nullable forms)
- E-2 `Source/LinqToDB/Mapping/ColumnDescriptor.cs:ColumnDescriptor` — constructor type, `AnalyzeCanBeNull`, `GetDbDataType`, `GetConvertedDbDataType` and the private `ApplyConversions` follow the chain; the public static overload does not. The type stops where D-6 says. `GetConvertedDbDataType` looks for a `DataParameter` converter at every enum of the chain
- E-3 `Source/LinqToDB/Internal/Extensions/MappingExtensions.cs:GetSqlValue` — literals typed as `E` / `E?` become the last enum of the chain
- E-4 `Source/LinqToDB/Internal/Expressions/ConvertFromDataReaderExpression.cs:ConvertToMappedType` — a value is read as `S` is, then converted; `NULL` becomes the member that maps to it
- E-5 `Source/LinqToDB/Internal/DataProvider/Oracle/OracleMappingSchema.cs:TryGetConvertExpression` — the second step uses the converter of E-1
- E-6 `Source/LinqToDB/Internal/Linq/Builder/ExpressionBuildVisitor.cs:VisitConditional` — D-4
- E-7 `Source/LinqToDB/Remote/LinqService.cs:ProcessDataReaderWrapper` — the field type of `E?` is `S?`
- E-8 `Source/LinqToDB/Internal/DataProvider/Translation/ConvertMemberTranslatorDefault.cs:ConvertToString` — D-5
- E-10 `Source/LinqToDB/Internal/DataProvider/Translation/ProviderMemberTranslatorDefault.cs:ProcessGetValueOrDefault` — the default beside a column of `E?` without a value converter is written in the column's terms
- E-11 `Source/LinqToDB/Data/CommandInfo.cs:GetDataParameters` — a member of type `E` is converted through the chain before the step that `S` takes; a `DataParameter` converter of an enum on the way is used
- E-12 `Source/LinqToDB/PublicAPI/PublicAPI.Unshipped.txt` — the two public helpers of E-1
- E-9 `Tests/Linq/Linq/RegisteredEnumColumnTests.cs:RegisteredEnumColumnTests` — new fixture
- E-13 `Source/LinqToDB/Internal/DataProvider/DB2/DB2SqlExpressionConvertVisitor.cs:ConvertConversion` — a bound parameter keeps its cast to a text type with a length or to a type with a precision (A-2)
- E-14 `Tests/Linq/Linq/ConcatUnionTests.cs:ConcatParameterBesideSizedColumn` — new test for E-13

## P7 Impact map (M/L)

- `ColumnDescriptor.ApplyConversions` (instance) callers `EnumerableContext.cs:240`, `ExpressionBuilder.SqlBuilder.cs:446`, `ParametersContext.cs:311,334`, `ColumnDescriptor.GetDbParamLambda` — searched `\.ApplyConversions\(` in `Source`; all have a column — covered by E-2
- `ColumnDescriptor.ApplyConversions` (static) callers `EnumerableContext.cs:242`, `ExpressionBuilder.SqlBuilder.cs:452`, `ParametersContext.cs:338,342` — values without a column, `isColumn: false` keeps master's path — out-of-scope
- `GetConvertedDbDataType` readers: `BulkCopyReader.cs:102,262`, `ClickHouseBulkCopy.cs:168,279,392`, `FirebirdBulkCopy.cs:45`, `OracleBulkCopy.cs:387,425`, `OracleProviderAdapter.cs:384`, `ProviderMemberTranslatorDefault.cs:203,215` — searched `GetConvertedDbDataType\(` in `Source`; each gets what an `S` column gives — covered by E-2
- `GetDefaultMappingFromEnumType` readers — searched in `Source`: `ConvertFromDataReaderExpression.cs:106` (E-4), `MappingExtensions.cs:48` (E-3), `LinqService.cs:390` (E-7), `OracleMappingSchema.cs:158` (E-5), `ColumnDescriptor.cs:540,824` (E-2) — covered by E-2
- `GetDefaultMappingFromEnumType` readers left alone: `MappingExtensions.cs:79` (`TryConvertToSql`, receives `S` after E-3), `MappingSchema.EnumToValue`, `ParametersContext.cs:483` (asks only whether a mapping exists), `ExpressionBuildVisitor.cs:3087` (a cast to `E`, the subject of #6277) — out-of-scope
- `CommandInfo.cs:1725` (raw SQL parameter objects): the value takes one step, the type comes from the descriptor that E-2 changes — covered by E-11
- Producers of a `SqlValue` that holds `E` itself, typed by its column: `ProviderMemberTranslatorDefault.cs:141` — searched `GetDefaultValue\(|new SqlValue\(` in the builder, translators and SQL provider; `AggregateFunctionsMemberTranslatorBase.cs:372` is a sum — covered by E-10
- `ColumnDescriptor.CalculateDbDataType` (public) with its caller `EnumerableContext.cs:109`: an in-memory list of `E` without a descriptor — deferred: as on master (P10)
- `MappingSchema.GetSqlValue(Type, …)` callers: `ExpressionBuildVisitor.cs:5630`, `ExpressionBuilder.SqlBuilder.cs:472,708`, `SqlObjectExpression.cs:39` — searched `\.GetSqlValue\(`; the first passes a number of any type for `(double)r.Kind == 1.0`, so only an enum value is cast — covered by E-3
- `GetMapValues` readers — searched in `Source`: `ConvertMemberTranslatorDefault.cs:371` (E-8), `ExpressionBuildVisitor.cs:5613` (`(int)column` compared with a number, right for an `E` column, measured by the parity shapes), `MappingSchema.cs:255,312,1725`, `DefaultValue.cs:58` (answer for one enum, the chain is followed by the caller) — covered by E-8
- `ColumnDescriptor.CanBeNull` — a column of `E` whose `S` has a `NULL` member becomes nullable: `CREATE TABLE`, the nullability of predicates — covered by E-2
- Members of anonymous types and DTOs bring a descriptor of their own: `ExpressionBuildVisitor.VisitMemberAssignment`, `VisitSqlGenericAssignment`, `VisitSqlGenericParameter` (`:752,775,818`) — a client value selected into such a member becomes the code, as for `S` — covered by E-2
- Other places where a client value meets a column: coalesce (`:4136`), comparison (`:4932`), `IN` (`:5869`), conditional comparison (`:5660`) already suggest the descriptor — searched `UsingSuggestedDescriptor|UsingColumnDescriptorBeside`; the conditional did not — covered by E-6
- `SetOperationBuilder.InitializeProjections` pairs a client value with a column after both are built — a scalar `Union` / `Concat` fails as on master — deferred: a value without a column (P10)
- Remote contract: `LinqServiceResult.FieldTypes` carries a type name, `S?` instead of `int?` for `E?`; no shape changes — covered by E-7
- `DataType.Enum` columns (native PostgreSQL enums) skip enum conversion — searched `DataType\.Enum\b`; `E` is sent raw, as on master — deferred: P10
- Integrations: `LinqToDBForEFToolsImplDefault.cs:429` adds converters and scalar types per enum, never a registration onto another enum; LINQPad and Scaffold only generate enums — searched `IsEnum|EnumToValue` outside `Internal` — out-of-scope
- Tests with a registration: `ComplexTests2.cs:167`, `ConverterInsertTests.cs:100,106`, all onto `string`; enum-valued `MapValue`s: `ConvertTests.cs:338` (conversion only) — searched `SetDefaultFromEnumType` and `MapValue\([A-Z]\w*\.` in `Tests` — out-of-scope
- Open work on the same code: #6277 changes `VisitConditional` at the same line for a cast arm, one text conflict, both parts are needed; it changes neither `ColumnDescriptor.cs` nor `GetDefaultMappingFromEnumType` — searched its diff and `.claude/plans/` — covered by E-6
- Stores that `CorrespondByNumber` reads (A-1): the static `Converter` is written only by `Converter.SetConverter` (`Converter.cs:113`); a schema gets generated converters for an enum pair only from `GetConverter<E, S>()` (`MappingSchema.cs:544`, P10); the `TryGetConvertExpression` overrides (Oracle, SQL Server) answer for no enum pair — searched `SetConvertInfo|TryGetConvertExpression|SetConverter` in `Source` — covered by E-1
- Casts that reach the new branch of `DB2SqlExpressionConvertVisitor.ConvertConversion` (A-2): a bound parameter (`IsQueryParameter`), bare and not `NULL`able or under a `SqlNullabilityExpression`, cast to `Char` / `NChar` / `VarChar` / `NVarChar` with a length or to a type with a precision. A target of type `string` with another argument returns one line above, a bare parameter that can be `NULL` (every `string`) already took the base cast, a column has a type. An inlined parameter is a `SqlParameter` too, and DB2 accepts the function over its literal, so it keeps master's SQL. Without the branch DB2 refuses all four text types over a `char`, `VARCHAR` over an `int`, `decimal`, numeric enum, `Char(1)` over a `bool`, and `DECIMAL(?, 10, 2)` (measured, direct and remote), so no working query changes; the baselines of master hold no DB2 file with such a call over a parameter. No class derives from the visitor — covered by E-13
- Prose: no page under `docs/`, `Source/Skills/` or a readme names `SetDefaultFromEnumType` — searched — out-of-scope

## P8 Test obligations (M/L)

All in `RegisteredEnumColumnTests`. Codes are asserted through a text column over the same table, so a value written wrong and read back wrong cannot pass.

- TO-1 `CreatedTableRoundTrips`: the table is created from `E` / `E?`, codes and members both asserted — providers: `[DataSources]` — proof: red→green
- TO-2 `ColumnWithoutAttributesRoundTrips`: the same without `[Column]`, the constructor's path — providers: `[DataSources]` — proof: red→green
- TO-3 `ColumnTypeFollowsTheDatabaseEnum`: the types of `E` / `E?` equal those of `S` / `S?` — providers: none, mapping only — proof: red→green
- Cells of the red→green rows that are green on master, kept as guards: writes of a literal into a non-nullable column, writes and filters of `null`, filters by a non-nullable literal.
- TO-21 `ChainAndNumbersDecideTheCode`: a pair with equal names and swapped numbers (a by-name rule answers the other code), and three enums in a row (one step too few or too many answers a number) — providers: `[DataSources]` — proof: red→green
- TO-22 `NumberTheDatabaseEnumCannotHoldIsRefused`: a `long` whose low 32 bits are another member, as a variable and a literal; red (finds that member) with an unchecked conversion — providers: `[DataSources]` — proof: control
- TO-23 `ValueWithoutAColumnKeepsItsNumber`: the parameter value of `Sql.AsSql(api)`, not what is read back, because the reader accepts both — providers: `[IncludeDataSources(TestProvName.AllSQLite)]`, the rule has no provider part — proof: control
- TO-24 `PublicMappingOfTheEnumIsItsFirstStep`: both public methods — providers: none, mapping only — proof: control
- TO-25 `ParameterObjectSendsTheCode`: `E` and `E?` in a raw query, with codes that are not the first letter of the member name — providers: `[DataSources(false)]` — proof: red→green
- TO-26 `OtherOptionalStorageRoundTrips`: `E?` over number `MapValue`s, own `MapValue`s and plain numbers — providers: `[DataSources]` — proof: red→green
- TO-27 `DefaultOfAnOptionalColumnIsACode`: `GetValueOrDefault()`, with a variable, with a literal, each selected and in a filter; the filters catch a number that the reader would accept — providers: `[DataSources]` — proof: red→green
- TO-4 `WriteStoresTheCode`: ten shapes (`Set` with a variable, value, literal, `null`; `Update` with an initializer and an entity; `Insert` with an entity, initializer, `Value`, and from a query) — providers: `[DataSources]` — proof: red→green
- TO-5 `InsertOrUpdateStoresTheCode`: `InsertOrReplace` and `InsertOrUpdate`, both branches — providers: `[InsertOrUpdateDataSources]` — proof: red→green
- TO-6 `MergeStoresTheCode`: client rows as the source, update and insert branches — providers: `[MergeDataContextSource]` — proof: red→green
- TO-7 `BulkCopyStoresTheCode`: every `BulkCopyType` — providers: `[DataSources(false)]`, bulk copy needs a `DataConnection` — proof: red→green
- TO-8 `FilterByAClientValue`: ten shapes, each over one matching and one other row — providers: `[DataSources]` — proof: red→green
- TO-42 `JoinInMemoryRows`: a join with two client rows whose ids differ from those of the table, moved out of TO-8 — providers: `[DataSources]` without native Access, which refuses the `SELECT` without `FROM` that such rows need — proof: red→green
- TO-43 `ConcatUnionTests.ConcatParameterBesideSizedColumn`: captured `char` values beside `NChar(1)`, `Char(1)` and `VarChar(5)` columns, a `string` beside `Char(3)`, a `decimal` beside `Decimal(10, 2)`, over a plain mapping, with bound and with inlined parameters — providers: `[DataSources]` — proof: red→green on DB2 with bound parameters, characterization elsewhere. `NVarChar` was measured on DB2 by a probe only (P10). Rows cannot show that the inlined case keeps master's SQL; its DB2 baseline does
- TO-9 `DiscriminatorStoresTheCode`: discriminator of type `E` — providers: `[DataSources]` — proof: red→green
- TO-10 `NullableDiscriminatorStoresTheCode`: discriminator of type `E?`, which goes through `GetSqlValue` — providers: `[DataSources]` — proof: red→green
- TO-11 `ProjectedClientValueReadsBack`: conditional with a variable, a literal, mirrored, nested; coalesce; and, as the symmetry guard, a value without a column — providers: `[DataSources]` — proof: red→green
- TO-12 `SetOperationReadsBack`: a client value in the second branch of a `Concat` over an anonymous type; the table is created from `S`, so the column has the type the mapping gives it — providers: `[DataSources]` — proof: red→green, except SQLite.MS direct, where the reader accepts a number too; the text columns of the other tests pin the code
- TO-13 `OtherStorageRoundTrips`: `S` stored as `MapValue` numbers (10 / 20, unlike the ordinals), by name, as plain numbers; `E` with its own `MapValue`s in another order — providers: `[DataSources]` — proof: red→green
- TO-14 `NullMemberRoundTrips`: the table created from `E` and from text; the member that maps to `NULL` — providers: `[DataSources]` — proof: red→green
- TO-15 `ToStringAnswersTheMemberName`: `ToString()` of an `E` with its own `MapValue`s, where the name of `S`'s member differs, and of one stored by name, selected and in a filter — providers: `[DataSources]` — proof: red→green
- TO-16 `ValueConverterWinsOverTheRegistration`: stores 101 and reads back, and `GetValueOrDefault()` in a filter; red when the constructor does not ask for the converter, and when E-10 does not, there only on databases that refuse a `CASE` of two types — providers: `[DataSources]` — proof: control
- TO-17 `NullableFollowsTheEnum`: writes, reads and filters whose value has the other nullability, with `E?` registered onto `S?` as well and without — providers: `[DataSources]` — proof: red→green
- TO-18 `MutualRegistrationTerminates`: two enums registered onto each other; the mapping is read on another thread with a 30 s limit, so a missing visited set fails the test instead of hanging the run (the thread then spins until the run ends) — providers: none, mapping only — proof: control
- TO-31 `ToStringOfAMemberWithoutACounterpart` — providers: `[DataSources]` — proof: red→green
- TO-32 `RegisteredConverterDecidesTheCode`: a converter that swaps the members, registered for every direction and, as a pair, for `ToDatabase` and `FromDatabase` only; variable, entity and literal — providers: `[DataSources]` — proof: red→green
- TO-33 `DataTypeOfTheDatabaseEnumIsUsed`: `E`, `E?`, `S` and `S?` without `[Column]`, `S` registered as `NVarChar` — providers: none, mapping only — proof: red→green
- TO-19 `EnumMappingTests` of #6277 on a trial merge — providers: SQLite.MS and DuckDB, the two that separate a silent wrong value from a type error — proof: characterization
- TO-20 `CompareWithANumber`: `(int)`, `(long)`, `(double)` of the column with a literal; the `double` one threw in the first prototype — providers: `[DataSources]` — proof: control
- TO-35 `ParameterConverterKeepsTheTypeOfTheColumn`: the stop of D-6 at a `DataParameter` converter — providers: none, mapping only — proof: control
- TO-36 `OwnValuesWinOverARegistration` — providers: none, mapping only — proof: characterization
- TO-37 `DiscriminatorFollowsTheChain`: discriminators over three enums, where one step answers the middle enum — providers: `[DataSources]` — proof: red→green
- TO-38 `ToStringOfAnOptionalColumnAnswersTheMemberName`: the `E?` half of SC-7 — providers: `[DataSources]` — proof: red→green
- TO-39 `ParameterObjectUsesTheConverterOfTheDatabaseEnum`: a `DataParameter` converter registered for `S` only, and for the middle one of three enums whose last enum has other codes — providers: `[DataSources(false)]` without ClickHouse, which has no parameters in such a query — proof: red→green
- TO-40 `ParameterConverterOfTheDatabaseEnumDecidesTheType`: the column type of `E` equals that of `S` with that converter, over three enums as well — providers: none, mapping only — proof: red→green
- TO-41 `GlobalConverterDecidesTheCode`: a converter set by `Converter.SetConverter` that swaps the members, on a pair of enums no other test uses — providers: `[DataSources]` — proof: red→green

## P9 Verification gates

G-01 runs on SQLite.MS, DuckDB, PostgreSQL, Firebird, Oracle (for E-5), MySql.8.0 and SQL Server.

- G-01: blocked — CI (`test-all` on `16bf25ab5`). On `775c5a412` Azure was green and seven GitHub legs were red: native Access (4), Firebird 2.5 and DB2 are A-2; SQL CE on net11.0 could not load its native library on the runner (69 cases, net462 green). A-2 on the uncommitted tree: `ConcatParameterBesideSizedColumn` (TO-43), `SetOperationReadsBack` (TO-12) and `JoinInMemoryRows` (TO-42) pass on SQLite.MS, DuckDB, PostgreSQL.18, Firebird.2.5, Firebird.4, MySql.8.0, Oracle.11.Managed, Sybase.Managed, ClickHouse.Driver, DB2, SqlCe, Access.Ace.OleDb, Access.Ace.Odbc and Access.LibRed.Accdb, direct and remote (TO-42 without native Access). On DB2 all of `RegisteredEnumColumnTests`, `ConcatUnionTests` and `ConvertTests`: 778 cases, 87 skipped, 6 red with and without A-2 because their gates expect a server text that this machine's code page hides; green in CI. Before A-2: `RegisteredEnumColumnTests` holds TO-1 to TO-18, TO-20 to TO-27, TO-31 to TO-33 and TO-35 to TO-41 (TO-1, TO-2, TO-3, TO-4, TO-5, TO-6, TO-7, TO-8, TO-9, TO-10, TO-11, TO-12, TO-13, TO-14, TO-15, TO-16, TO-17, TO-18, TO-20, TO-21, TO-22, TO-23, TO-24, TO-25, TO-26, TO-27, TO-31, TO-32, TO-33, TO-35, TO-36, TO-37, TO-38, TO-39, TO-40, TO-41). The final fixture passes on SQLite.MS, DuckDB, PostgreSQL.18, MySql.8.0, SqlServer.2025.MS, Firebird.4 and Access.LibRed.Accdb. On YDB, ClickHouse.Driver, Oracle.11.Managed and Sybase.Managed it passed with the same product code, before round 5 extended TO-32, TO-39 and TO-40. Direct and remote contexts. On the committed tree (base `b1f8ff5b4`) the fixture, `EnumMappingTests` and `PreferClientCalculationTests` pass on SQLite.MS, DuckDB and Access.LibRed.Accdb: 1,448 cases, 18 skipped. Red on master: 168 of 212 cases on SQLite.MS and DuckDB. The tests of A-1 were red without its fixes. TO-19: a trial merge with #6277 (`b4e065c6f`) ran `EnumMappingTests` and this fixture on SQLite.MS and DuckDB, 2,299 cases, 20 skipped, one failure: `RegisteredEnumCastNestedUnmappedLiteralDistinct` on SQLite.MS, expected (P10). DB2, Informix, SAP HANA, SQL CE and native Access: not run, left to CI. `test-diff-sweep.ps1` on the implemented tree: chains 0, regionBlocks 0, narrowedSets 3 (TO-23 has no provider part, TO-25 and TO-39 exclude ClickHouse; each with its reason in the file), localModels 2 (enums that no shared model has), all other categories 0.
- G-02: blocked — CI writes the baselines
- G-03: pass — `ConvertBuilder.GetMappedEnum` and `GetMappedEnumConverter`, both `Internal`, documented and in `PublicAPI.Unshipped.txt`; the build has no other undeclared member
- G-04: n/a — no shipped member changes
- G-05: pass — Release build of `LinqToDB.csproj` for all target frameworks and of `Tests.csproj` for net10.0, no errors; after A-2 again for netstandard2.0 and net10.0
- G-06: pass — `git diff --check` clean, no line outside the edit-points
- G-07: pass — nothing under `Tests/Tests.Playground`
- G-08: pass — P7, and four critic rounds on the shared paths, one on A-1, two on A-2
- G-09: pass — `code-reviewer` on the uncommitted diff before the first push; its findings are A-1 and the P10 line on `GetConverter`. The code of A-1 itself was read by critic round 5, that of A-2 by rounds 6 and 7. `style-sweep.ps1`: three `misaligned_column` hits in the fixture (`:121`, `:122`, `:633`), all aligned as groups by nullability
- G-10: pass — the text of [#6925](https://github.com/linq2db/linq2db/pull/6925) was written from this plan and the committed tree; its lists of changed and unchanged behaviour are those of P3 and P10

## P10 Adjudicated (M/L)

- **A scalar `Union` / `Concat` of a column with a client value** (`t.Select(r => r.Kind).Union(t.Select(r => api))`) fails as on master: an exception on every provider except SQLite direct, which returns `Male,Male,Female`. The client value has no column when it is built; the recorded dead end explains why it cannot be mapped there. Through an anonymous type it works (TO-12).
- **A client value that meets the column without its descriptor** keeps its number, as on master: a function argument such as `Sql.NullIf`, an in-memory list inside `Any`, a sub-query arm of a conditional. Measured the same on master and with the fix over a column of codes. Follow-up issue after this one.
- **A registration of `E?` alone**, or onto something else than `E`'s enum: ignored for columns when `E` maps onto an enum (D-2), and as on master when it does not. The contradictory pair (`E` onto `S`, `E?` onto a number) gets no test: it is an error of the mapping, like P3's mismatched column.
- **A value converter and `GetValueOrDefault()`**: the default is written without the converter, as on master, with and without a registration. An existing bug of its own.
- **A `DataParameter` converter on `E`** (D-6): the created column has the type master gives it.
- **A number cast to `E` beside a client value in a set operation** (P3): the cast has no code in the database to agree with, and a plain `S` answers the same.
- **`ToString()` of an enum stored as numbers** answers the stored number, for `S` too.
- **By-name `S?`** (`SetDefaultFromEnumType(typeof(S), typeof(string))` with a nullable column) writes the number. Existing behaviour of `S?` itself, decided on #6277 to be a follow-up of its own; an `E?` onto such an `S` behaves the same.
- **Filtering by the member that maps to `NULL`** finds nothing on a direct connection. A plain `S` column does the same (U-4).
- **DB2, other types over a bound parameter** (A-2): `RTrim(Char(?))` for a number converted to a string works (measured), so it stays. A `Guid` in a `VarChar(36)` column cannot be read back on DB2 at all, with and without a set operation.
- **DB2, a date or time with a precision over a bound parameter** (A-2): the branch covers it, no test does. Master writes `TimeStamp(?, p, 0)`, and `TIMESTAMP` takes at most two arguments, so no working query changes (read, not run).
- **A `char` in an `NVarChar(5)` column on DuckDB** cannot be inserted over the remote context, on master as well, so TO-43 has no such column.
- **`DataType.Enum` columns** of type `E` send `E` raw, as on master: a native enum type needs a value of the enum the driver knows, and nobody asked for a chain there.
- **An undefined member selected into an anonymous type** (`new { K = (E)99 }`) throws on reading, as it does for `S` (U-9). That is a change on a direct connection: for `cond ? (E)99 : api`, two client values without a column between them, master sends numbers and SQLite and DuckDB return `Female,99`; the remote context throws there on master too. An undefined member alone throws on master as well. A test of #6277 that relies on that mix (`RegisteredEnumCastNestedUnmappedLiteralDistinct`, SQLite.MS direct) has to change in whichever pull request merges second.
- **Two enums with equal names and different numbers** correspond by number (D-3).
- **`GetConverter<E, S>()` called by the user** leaves the generated converter in the schema object it was called on, and from then on it counts there as a registered one: the pair is converted by the general converter, as on master, without the overflow check of D-3. For an `S` with text codes the stored codes stay the same, for an `S` with number codes the call itself throws and leaves nothing behind (both measured on SQLite.MS and DuckDB).
- **A `DataParameter` converter and a discriminator, `ToString()` or `GetValueOrDefault()`**: a discriminator value, the comparisons of `ToString()` and the default of `GetValueOrDefault()` are written without the converter, for a plain `S` too (read in `GetSqlValue` and `GetStoredValues`, not run). Values, entities, literals and filters by a literal do use it, also when it belongs to the middle one of three enums, and store what master stores (measured on SQLite.MS and DuckDB).

## P11 Amendments (M/L)

- A-1 (2026-12-30, the diff review before the first push) — three places where the implementation did less than D-1, D-3 and SC-8 say; no decision changes.
  - Implemented in `775c5a412`, together with the rest of the plan.
  - A converter set by the static `Converter.SetConverter` was ignored and the members corresponded by number, a regression from master: E-1, TO-41.
  - `GetSqlValue` took one step, so a discriminator over three enums found no rows on SQLite and threw on DuckDB: E-3, TO-37.
  - A `DataParameter` converter registered for `S` was found for a column value, not for the column type and not for a member of a parameter object: E-2, E-11, TO-39, TO-40.
  - Each new test was red without these fixes, 11 of 208 cases on SQLite.MS and DuckDB, and all 208 passed with them. TO-38, the nullable half of TO-32 and what round 5 added to TO-32, TO-39 and TO-40 passed without a further code change.
  re-derives: P1 (count), P2 (SC-4, SC-7, SC-8, SC-11), P6 (E-1, E-2, E-3, E-11), P7 (stores of converters), P8 (TO-32, TO-37, TO-38, TO-39, TO-40, TO-41), P10 (`GetConverter`, discriminator)
  class: places that take a step of the chain or ask for a converter — searched `GetMappedEnum\(|GetMappedEnumConverter\(|ChangeToMappedEnum\(|typeof\(DataParameter\)` in `Source`; every caller follows the chain to its end or stops where D-6 says, except the three places in P10
  conventions: Test layout and *A narrowed provider set is a claim* embedded; `test-diff-sweep.ps1` on the working tree: chains 0, nestedChains 0, narrowedSets 3, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 2, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0

- A-2 (2026-12-30, the first CI run) — three tests were red: two were wrong, the third found a defect of DB2 that is on master too. No decision changes.
  - Implemented in `16bf25ab5`.
  - Native Access refused the join with client rows inside TO-8: moved to TO-42 without native Access.
  - Firebird 2.5 padded the client value of TO-12 to the `CHAR(1)` of the mapping, because the test stored codes in a `VARCHAR(20)` column; the table is created from `S` now (P3: the column has to match the mapping).
  - DB2 refused TO-12 with SQLSTATE 42884: the cast of a bound parameter to a type with a length or a precision was written as `CHAR(?, 1)` or `DECIMAL(?, 10, 2)`, and an untyped marker does not decide the overload. A `Concat` of any `char` or `decimal(10, 2)` column with a captured value fails so on master. E-13, TO-43.
  re-derives: P6 (E-13, E-14), P7 (casts on DB2), P8 (TO-8, TO-12, TO-42, TO-43), P10 (DB2, DuckDB)
  class: type functions that DB2's convert visitor builds over a parameter — the three calls of `ConvertConversion`: with a length and with a precision changed, `RTrim(Char(?))` measured and left; `ElapsedTicks` in the same file already casts its parameter
  conventions: Test layout, *A narrowed provider set is a claim* and *Cross-provider gotchas for new tests* embedded; `test-diff-sweep.ps1` on the working tree: chains 0, nestedChains 0, narrowedSets 4, narrowedWithoutReason 0, issueCitedExclusions 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 2, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0

## P12 Critic verdict (M/L)

**Current verdict: weak** (round 7, on A-2). It found no query that works on DB2 and changes, and no defect in the code; its three points are answered below, and no code changed after it.

Rounds 1 to 4 ended with **holds** (plan-critic on fable). The rounds in order:

**refuted** (round 1). It kept D-1 and showed that all reading goes through the function E-4 edits. Objections and what changed:

- Raw SQL parameter objects change although P3 and P7 said they do not — confirmed by a probe; E-11, TO-25, U-11.
- `GetValueOrDefault()` writes a number beside the text column — confirmed; E-10, TO-27.
- D-2 understated what breaks for `E?`, and P3 the rows written before the upgrade — confirmed, and it applies to `E` as well; P3, D-2, U-12.
- The reader ignored a registration of `E?` — confirmed by reading; E-4, TO-17.
- Old numbers on Oracle would not be read — not confirmed: they are read (U-12).
- A wider underlying type was cut to another member — confirmed; D-3, TO-22.
- D-4 had an unowned failure and no depth probe — measured; D-4, U-13, P10.
- Tests that could not fail or lacked a discriminating input — TO-15, TO-17, TO-18, TO-21 to TO-26; green cells and G-01's providers are named.
- E-8 changed the SQL of alias members — confirmed; D-5.
- A cast and a client value in a `Concat` regress from master — confirmed; P3, P10.
- Helpers that a provider calls should be public — accepted; P3, E-12.

**weak** (round 2, same critic). It found the path of enums without a chain untouched at every edit-point. Objections and what changed:

- The registration of `E?` on its own was keyed by the value's type — confirmed, seven shapes regressed from master; E-1, E-2, E-4, E-6, E-7, U-14, TO-29, TO-30.
- P10 hid a regression for `E?` behind "as on master" — accepted; P3, P10.
- `GetStorageEnum`'s stops and the converter arm had no decision and no test, and a data type registered for `S` was lost without `[Column]` — confirmed; D-6, U-16, TO-32, TO-33.
- A value converter lost in `GetValueOrDefault()` — confirmed; E-10, U-15, TO-16. In `ToString()` — not confirmed.
- `ToString()` of an `E?` column would answer the code — not confirmed: it answers the name (`Female`, on master `F`).
- Text rows that hold `'1'` had no migration note — accepted; P3. Master cannot read them either.
- Changed answers of public instance members were not named — accepted; P3.
- TO-18 and TO-27 could not go red, and a member without a counterpart had no test — accepted; TO-18, TO-27, TO-31.

**weak** (round 3, same critic). It checked every new call site and found the path of enums without a chain unchanged. Objections and what changed:

- `E?` alone registered onto an enum would write codes and not read them — confirmed, it even threw; E-1, E-2, E-4, U-18, TO-34.
- A registration as `int` does not help an `E` with its own `MapValue`s — confirmed; P3, TO-36.
- P10 named only the cast for number codes registered apart — accepted; P10.
- The `DataParameter` stop had no test, TO-16 and TO-18 had unstated limits, P7 named an old parameter — accepted; TO-35, TO-16, TO-18, P7.

**After round 3** the maintainer decided that a column which does not match its mapping is a user error (P3). What rounds 1 to 3 asked for only to keep integer columns working is removed again: the separate registration of `E?` (the former U-12, U-14, U-18, TO-28, TO-29, TO-30, TO-34) and its code.

**holds** (round 4, same critic). It found no code defect and the removal complete, and walked every correct mapping and the path without a chain. Three text points, all changed: the `int` advice in P3 (own `MapValue`s), the untested contradictory pair (P10), the count in P1 (measured again with the final fixture).

**Round 5 (2026-12-30, A-1, uncommitted tree on `13143020e`) — weak**

The tree was committed as `775c5a412`: the same product code on a newer base, plus the test cases named below.

It walked the four edits of A-1 and found the path of enums without a chain equal to master. Objections and what changed:

- A converter registered for one `ConversionType` would be used for variables and not for literals, and no test registers one — not confirmed: variable, entity, literal and filter agree, where on master only the literal followed the converter; TO-32 now registers such a pair.
- A `DataParameter` converter on the middle one of three enums has no test, and a literal would be written with the codes of the last enum — the literal is not confirmed: it stores the converter's value, as a variable does and as on master. TO-39 and TO-40 have the three-enum case now. A discriminator, `ToString()` and `GetValueOrDefault()` ignore the converter, for `S` as well; P10.
- The P10 line on `GetConverter<E, S>()` was imprecise — accepted; P10.
- P7 had no row for the stores that `HasConverter` reads — accepted; P7.
- P7 lists `FirebirdSqlExpressionConvertVisitor.cs:299`, which calls the generic overload — accepted, removed from the row.

**Round 6 (2026-12-30, A-2, uncommitted tree on `775c5a412`) — refuted**, for one sentence of P7 and one condition of E-13. Objections and what changed:

- An inlined parameter is a `SqlParameter` too, and DB2 accepts master's SQL for it — confirmed by a probe; E-13 asks for `IsQueryParameter`, TO-43 has both arms, P7 is rewritten.
- `VARCHAR(?, n)` was only assumed to be refused — measured: refused, like `CHAR(?, n)`. The exception for `string` was dead or kept the refused call; removed.
- Other value types and the sibling calls had no disposition — measured: `int`, `decimal`, `bool` and numeric enums beside text columns fail on master and pass now, `RTrim(Char(?))` works, `DECIMAL(?, p, s)` is refused; E-13 covers it, P7, P10.
- TO-43 had no `NVarChar` column — P10 (DuckDB cannot insert it); probed on DB2.
- TO-42 had lost one of its two client rows — both are back, with ids that show the join goes by `Kind`.
- TO-12 has no text column any more — accepted as a note in TO-12.

**Round 7 (same day, same critic, the revised A-2) — weak**

- A date or time with a precision has no test — P10.
- Rows do not show that the inlined case is left alone — accepted; TO-43 names the DB2 baseline.
- The `decimal` column had not run yet — G-01 has the runs.
