---
area: MAPPING
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
coverage_tier_1: 3/3
coverage_tier_2: 46/46
---

# MAPPING -- POCO <-> table/column metadata + the per-context conversion graph

`Source/LinqToDB/Mapping/**` is the metadata layer that turns a user POCO into the column/table/association descriptors consumed by [EXPR-TRANS](../EXPR-TRANS/INDEX.md) (translation), [LINQ](../LINQ/INDEX.md) (materialization), and [DATA](../DATA/INDEX.md) (parameter binding). Two entangled responsibilities live here:

1. **Schema metadata.** `MappingSchema` is the per-context registry: type -> `EntityDescriptor` -> `ColumnDescriptor[]` + `AssociationDescriptor[]`, plus `InheritanceMapping`, dynamic-column accessors, query filters, fluent vs attribute-driven mapping. The attributes themselves (Column/Table/Association/PrimaryKey/Identity/MapValue/...) are also defined here -- they are the public surface that user code annotates POCOs with, and the `Mapping/Builder/`-flavored fluent equivalent (`FluentMappingBuilder` -> `EntityMappingBuilder<T>` -> `PropertyMappingBuilder<TEntity,TProperty>`) builds the same attribute objects via lambdas.
2. **Type-conversion graph.** `MappingSchema` also owns the value-conversion pipeline: a multi-layer `Schemas[]` stack of `MappingSchemaInfo` records each holding a converter dictionary keyed by `(DbDataType from, DbDataType to, ConversionType)`. `GetConvertExpression` / `GetConverter` / `SetConvertExpression` / `SetConverter` walk that stack with type-simplification fallback (Simplify drops DbType -> precision/scale -> length -> DataType). This subsumes both client-side enum/string conversions and the `T -> DataParameter` lambdas used at parameter binding time. `IValueConverter` (and the `ValueConverterAttribute` per-column override) sits on top as the user-facing convert-on-this-column knob.

`MappingSchema` instances form a layered chain: a `MappingSchema(provider, baseSchemas)` snapshots its bases into `Schemas[]` (highest priority first), and lookups (`GetDataType`, `GetCanBeNull`, `GetConvertInfo`, `GetAttribute<T>`) walk that array. `MappingSchema.Default` is a `LockedMappingSchema` (defined in `Internal.Mapping`, out of this area) seeded with the built-in scalar types and the `ValueToSqlConverter` defaults. `CombineSchemas(ms1, ms2)` is the shared cache key the rest of the library uses to fold a connection-level schema into a provider-level schema without leaking N^2 instances.

`MappingSchema` implements `IEquatable<MappingSchema>`; equality is based on `ConfigurationID` (`MappingSchema.cs:1941-1963`). `ValueToSqlConverter` similarly implements `IEquatable<ValueToSqlConverter>` (`ValueToSqlConverter.cs:331-351`).

## Key types

| Type | Role | File |
|---|---|---|
| `MappingSchema` | Per-context registry: attribute lookup, conversion graph, scalar-type table, `EntityDescriptor` cache (inheritance-root-aware, see subsystem 2) | `MappingSchema.cs` |
| `EntityDescriptor` | Per-type table: name parts, columns, associations, inheritance (incl. the inheritance root's private graph of member descriptors), dynamic columns, query filters | `EntityDescriptor.cs` |
| `ColumnDescriptor` | Per-column: storage, DataType/DbType/Length/Precision/Scale, IsIdentity/IsPrimaryKey/CanBeNull, value converter, optional `DurationUnit`, lambda factories for `GetDbValueLambda` / `GetDbParamLambda` / `GetProviderValue` | `ColumnDescriptor.cs` |
| `AssociationDescriptor` | Per-association: this/other keys, predicate or query expression, storage, alias, nullability inference | `AssociationDescriptor.cs` |
| `InheritanceMapping` | Discriminator value -> concrete `Type` + reference to discriminator `ColumnDescriptor` | `InheritanceMapping.cs` |
| `EntityQueryFilter` | Descriptor for one named, keyed query filter (predicate or `IQueryable`-transform delegate); `EntityDescriptor.QueryFilters` is the ordered, AND-combined set assembled from `[QueryFilter]` attributes | `EntityQueryFilter.cs` |
| `MappingAttribute` (abstract) | Base class for every mapping attribute; carries `Configuration` (provider name filter) and `GetObjectID()` (mapping-schema config-id contributor) | `MappingAttribute.cs` |
| `DurationAttribute` / `DurationUnit` | Opt-in declaration that a `TimeSpan` / `TimeSpan?` column stores a duration in a given unit (`Nanosecond`..`Day`); fluent form `PropertyMappingBuilder.HasDuration(unit)`; consumed by `ColumnDescriptor` (auto-converter) and by translation | `DurationAttribute.cs`, `DurationUnit.cs` |
| `FluentMappingBuilder` / `EntityMappingBuilder<T>` / `PropertyMappingBuilder<T,P>` | Lambda-driven attribute synthesis; `Build()` registers a `FluentMetadataReader` (in `Internal.Mapping`) on the schema | `FluentMappingBuilder.cs`, `EntityMappingBuilder.cs`, `PropertyMappingBuilder.cs` |
| `ValueToSqlConverter` | Per-type `Action<StringBuilder, DbDataType, DataOptions, object>` table for inlining literals into SQL (used by SQL-PROVIDER builders for constants/scalars); implements `IEquatable<ValueToSqlConverter>` | `ValueToSqlConverter.cs` |
| `IValueConverter` / `ValueConverter<TModel,TProvider>` / `ValueConverterFunc<,>` | User-defined per-column conversion lambdas, opt-in via `ValueConverterAttribute` | `IValueConverter.cs`, `ValueConverter.cs`, `ValueConverterFunc.cs`, `ValueConverterAttribute.cs` |
| `IEntityChangeDescriptor` / `IColumnChangeDescriptor` | Mutation surfaces handed to `EntityDescriptorCreatedCallback` so users (and EF interop) can rewrite descriptors after construction | `IEntityChangeDescriptor.cs`, `IColumnChangeDescriptor.cs` |
| `MapValue` / `MapValueAttribute` | Enum value <-> database value bidirectional mapping; multiple per field allowed | `MapValue.cs`, `MapValueAttribute.cs` |
| `SkipBaseAttribute` / `SkipValuesByListAttribute` / `SkipValuesOnInsert/UpdateAttribute` / `SkipModification` | Abstract + value-list-driven skip-on-insert/update predicates, aggregated into `ColumnDescriptor.SkipModificationFlags` | `SkipBaseAttribute.cs`, `SkipValuesByListAttribute.cs`, `SkipValuesOn{Insert,Update}Attribute.cs`, `SkipModification.cs` |
| `OptimisticLockPropertyAttribute` / `OptimisticLockPropertyBaseAttribute` / `VersionBehavior` | Concurrency-column update strategies (`Auto` / `AutoIncrement` / `Guid`); used by `LinqToDB.Concurrency.ConcurrencyExtensions` | `OptimisticLockPropertyAttribute.cs`, `OptimisticLockPropertyBaseAttribute.cs`, `VersionBehavior.cs` |
| `DefaultValue` (static) / `DefaultValue<T>` | Per-type default-value table substituted for `null` reads; seeded for primitives, populated lazily for enums via `GetMapValues` | `DefaultValue.cs` |
| `IGenericInfoProvider` | Extensibility point for adding generic-type conversions (e.g. `IEnumerable<T> -> ImmutableList<T>`); registered with `MappingSchema.SetGenericConvertProvider(typeof(MyProvider<>))` | `IGenericInfoProvider.cs` |
| `IToSqlConverter` | Marker interface for objects that know how to render themselves to `ISqlExpression` directly | `IToSqlConverter.cs` |
| `SqlQueryDependentAttribute` | Base for per-parameter cache-compare overrides on custom SQL function parameters. `ObjectsEqual` compares `RawSqlString` by format, `FormattableString` by format + arguments (via `FormattableStringHelper.AreEqual`, recursing through `ObjectsEqual`), and sequences element-wise | `SqlQueryDependentAttribute.cs` |
| `SqlQueryDependentParamsAttribute` | **Deprecated (v7 removal).** Subclass of `SqlQueryDependentAttribute` applied to parameters of custom SQL function methods; forces per-parameter client-side expression evaluation before SQL generation. Superseded by the default structural cache-compare path. | `SqlQueryDependentParamsAttribute.cs` |

## Files (Tier 1 / Tier 2)

### Tier 1 (read in full, sets `area: MAPPING` ownership)

- `Source/LinqToDB/Mapping/MappingSchema.cs`
- `Source/LinqToDB/Mapping/EntityDescriptor.cs`
- `Source/LinqToDB/Mapping/ColumnDescriptor.cs`

### Tier 2 (read; mapping attributes + descriptors + builders + value-conversion plumbing)

- Descriptors / interfaces: `AssociationDescriptor.cs`, `EntityQueryFilter.cs`, `InheritanceMapping.cs`, `IColumnChangeDescriptor.cs`, `IEntityChangeDescriptor.cs`, `IGenericInfoProvider.cs`, `IValueConverter.cs`, `IToSqlConverter.cs`, `MappingAttribute.cs`, `MapValue.cs`
- Mapping attributes: `TableAttribute.cs`, `ColumnAttribute.cs`, `ColumnAliasAttribute.cs`, `NotColumnAttribute.cs`, `PrimaryKeyAttribute.cs`, `IdentityAttribute.cs`, `AssociationAttribute.cs`, `InheritanceMappingAttribute.cs`, `DataTypeAttribute.cs`, `NullableAttribute.cs`, `NotNullAttribute.cs`, `ScalarTypeAttribute.cs`, `SequenceNameAttribute.cs`, `MapValueAttribute.cs`, `DynamicColumnsStoreAttribute.cs`, `DynamicColumnAccessorAttribute.cs`, `OptimisticLockPropertyAttribute.cs`, `OptimisticLockPropertyBaseAttribute.cs`, `QueryFilterAttribute.cs` (**named/keyed filters, `AllowMultiple = true`**), `ResultSetIndexAttribute.cs`, `ServerSideOnlyAttribute.cs`, `IsQueryableAttribute.cs`, `SkipBaseAttribute.cs`, `SkipValuesByListAttribute.cs`, `SkipValuesOnInsertAttribute.cs`, `SkipValuesOnUpdateAttribute.cs`, `SqlQueryDependentAttribute.cs`, `SqlQueryDependentParamsAttribute.cs` (**[Obsolete] as of PR #5526 -- scheduled for v7 removal**), `ValueConverterAttribute.cs`, `DurationAttribute.cs` (**new: declares the storage unit of a TimeSpan column**)
- Fluent builder: `FluentMappingBuilder.cs`, `EntityMappingBuilder.cs`, `PropertyMappingBuilder.cs`
- Value layer: `ValueConverter.cs`, `ValueConverterFunc.cs`, `ValueToSqlConverter.cs`, `DefaultValue.cs`, `ConversionType.cs`, `SkipModification.cs`, `VersionBehavior.cs`, `DurationUnit.cs` (**new enum**)

### Tier 3

None matched (no generated/build artifacts under `Source/LinqToDB/Mapping/`).

## Subsystems

### 1. `MappingSchema` registry + `Schemas[]` stack

Constructed via `new MappingSchema(string? configuration, params MappingSchema[]? schemas)` (`MappingSchema.cs:119`). The constructor flattens the bases into a deduped `MappingSchemaInfo[] Schemas` array (`MappingSchema.cs:158-183`); `Schemas[0]` is the schema own writable layer, the rest are read-only ancestors. The single-base fast path uses a C# 14 list pattern (`case [var ms]:`) and array spread (`.. ms.Schemas`) (`MappingSchema.cs:141-156`). Every get method (`GetDefaultValue`, `GetCanBeNull`, `GetDataType`, `GetMapValues`, `GetAttribute<T>`, `GetConvertInfo`) walks the array front-to-back; every set method writes into `Schemas[0]` under `_syncRoot` (a `System.Threading.Lock`, net9+, `MappingSchema.cs:190`) and calls `ResetID()` so the cached `ConfigurationID` is recomputed (`MappingSchema.cs:1391-1403`). `CombineSchemas(ms1, ms2)` (`MappingSchema.cs:52-66`) memoises the (locked, locked) -> combined schema, which is how the connection-level schema fuses with the provider locked schema without exploding allocations across queries.

`ConfigurationList` and `ColumnNameComparer` both use the C# 14 `field` keyword for lazy initialisation of the backing field (`MappingSchema.cs:1411`, `MappingSchema.cs:1808`).

`MappingSchema.Default` is a singleton `LockedMappingSchema` (`Internal.Mapping`, out of this area) initialised in the nested `DefaultMappingSchema` ctor (`MappingSchema.cs:1446-1492`): it seeds the scalar-type table (`AddScalarType(typeof(string), DataType.NVarChar)`, etc.), registers `DBNull -> object?` and `DateTime -> string` converters, and primes `ValueToSqlConverter`. Provider-specific schemas (e.g. `SqlServerMappingSchema`) extend `LockedMappingSchema` and chain off `Default`.

The `DateOnly -> string` default converter is no longer registered under `#if SUPPORTS_DATEONLY`. Modern runtimes also load the netstandard2.0 build, which cannot name `DateOnly` at compile time (#6077), so the `DefaultMappingSchema` ctor now calls local `SetDateOnlyToStringConverter()` (`MappingSchema.cs:~1488-1519`). It resolves `Type.GetType("System.DateOnly")` at runtime (returns if absent), binds a delegate to the compiled generic `FormatInvariantDate<T>` (`T : IFormattable`, format `yyyy-MM-dd`, invariant culture), wraps it as `Expression.Invoke(Constant(func), p)` so it stays an invoked delegate (client-side, same shape `SetConverter<DateOnly,string>` stores), writes it straight into `Schemas[0].SetConvertInfo` under `_syncRoot` plus `ResetID()`, then derives the nullable companion via `SetNullableConversion`. Delegate is precompiled so a user-set expression compiler does not run inside the `MappingSchema` type initializer.

### 2. `EntityDescriptor` construction

`EntityDescriptor.Init` (`EntityDescriptor.cs:278-410`) is the single hot path that produces an entity column/association set:

1. Reads `[Table]` from the schema -> seeds `Name = SqlObjectName(name, server, database, schema)`, `TableOptions`, `IsColumnAttributeRequired`.
2. Calls `InitQueryFilters` (`EntityDescriptor.cs:190-276`), which builds `EntityDescriptor.QueryFilters` (`EntityDescriptor.cs:166-184`) -- an ordered set of *named* filters. `[QueryFilter]` now allows multiple instances per entity (`QueryFilterAttribute.cs:17-30`, `FilterKey` addresses each one); `InitQueryFilters` walks the type hierarchy base->derived (`ApplyHierarchy` local function) and applies each class's own attributes in declaration order, so a derived class's entry overwrites an inherited entry under the same key, and an attribute whose `FilterLambda`/`FilterFunc` are both `null` tombstones (removes) an inherited entry. All surviving entries are AND-combined at query time. `QueryFilterLambda` / `QueryFilterFunc` remain as legacy single-slot accessors mirroring the empty-string (default) key's entry.
3. `InitializeDynamicColumnsAccessors` (`EntityDescriptor.cs:488-665`) inspects `[DynamicColumnsStore]` / `[DynamicColumnAccessor]` and synthesises three lambdas -- getter, setter, and a storage-initializer that lazily news the `Dictionary<string,object>` on first write. These are persisted on `EntityDescriptor` so the LINQ side can compile them into materializers.
4. Iterates `TypeAccessor.Members` (concat with `MappingSchema.GetDynamicColumns(ObjectType)`):
   - `[Association]` -> constructs `AssociationDescriptor` from the attribute keys / predicate / query / storage / setter.
   - `[Column]` -> for each `ColumnAttribute` with distinct `MemberName`, either constructs a `ColumnDescriptor` directly or queues a class-level redirect (the `attrs` list, used when `MemberName` resolves a nested path like "Residence.Street"). See `SetColumn` (`EntityDescriptor.cs:299-328`).
   - No column attribute, but `MappingSchema.IsScalarType(member.Type)` is true OR the member has `[Identity]` / `[PrimaryKey]` / `[Nullable]` -> still creates a `ColumnDescriptor` (implicit-mapping path; suppressed by `IsColumnAttributeRequired`, except for the `[Identity]` / `[PrimaryKey]` / `[Nullable]` triggers). The `[Nullable]` trigger is new: a non-scalar member explicitly annotated nullable is now mapped as a column, and `EntityDescriptor.IsColumnAttributeRequired` / `TableAttribute.IsColumnAttributeRequired` XML docs list `[Nullable]` or `[NotNull]` among the attributes that make a member explicit. Explicit interface implementation members (name contains `.`, e.g. `ITuple.Length` on a `ValueTuple`) are skipped as infrastructure, not data columns (`EntityDescriptor.cs:367-370`).
   - `[ColumnAlias]` -> registered in `_aliases`.
   - `[ExpressionMethod(IsColumn = true)]` -> tracked in `CalculatedMembers`.
5. Type-level `[Column]` attributes are applied last (`EntityDescriptor.cs:283-291`), letting class-level overrides win over member-level ones for the same path.
6. `InitInheritanceMapping` (`EntityDescriptor.cs:462-588`, now longer -- line numbers drifted) collects `[InheritanceMapping]` attrs, picks the column flagged `IsDiscriminator = true`, and sorts most-specific first. **The root now builds the descriptors of the mapped types itself** instead of calling `MappingSchema.GetEntityDescriptor(m.Type, ...)` and then setting `ed.InheritanceRoot` on a possibly-already-cached (thread-visible) instance. It allocates a private `MemberBuild` (`Members` dictionary + the descriptor-created callback), builds each mapped type once (`merged` set -- a type mapped under several discriminator codes is merged once) through `BuildMember`, which calls the new private ctor `EntityDescriptor(schema, type, callback, inheritanceRoot: this)` and then invokes the callback (`build.OnEntityDescriptorCreated ?? MappingSchema.EntityDescriptorCreatedCallback`). The resulting dictionary is published as `_inheritanceMembers` (`TryGetInheritanceMember`) once the root's graph is complete, so a mapped type's descriptor is never visible before its hierarchy-level state (`InheritanceRoot`, value siblings) is set. Sibling columns are merged by **member identity** (`AlreadyMapped`, `MemberInfo.EqualsTo`, `EntityDescriptor.cs:496-508`), not by name alone: a same-named-but-distinct member from a sibling TPH type is kept apart in `InheritanceSiblingColumns` (internal, `EntityDescriptor.cs:141-148`) rather than dropped, and if it shares a physical column name with an already-merged column it is collected in a local `valueSiblings` map and, after the loop, installed on the merged column in one shot via `ColumnDescriptor.SetValueSiblings(ColumnDescriptor[])` (replaces the former incremental `AddValueSibling`, which mutated an already-published column) -- see subsystem 3 for how the write side consumes this.

**Re-entrancy guard for inheritance roots.** A root is cached only when the `GetOrCreate` factory returns, but a descriptor-created callback (run while the root is under construction, and for each member in `BuildMember`) may itself call `GetEntityDescriptor` for the root or a mapped type. A `[ThreadStatic]` stack of `RootBuild(root, schemaId, outer)` records (`EnterRootBuild` / `ExitRootBuild` / `FindRootBuild`, and the `RootBuildScope` disposable that clears `_memberBuild` and pops on return or throw) tracks roots being built on this thread. `EntityDescriptor.TryGetFromRootBeingBuilt(schema, type, schemaId, out ed)` serves the root itself, a member already built (`TryGetInheritanceMember`), or a member of a root still mid-`MemberBuild` (built on demand through `BuildMember`, if the type is in the root's `_inheritanceMappings`) -- without caching, because the graph is incomplete. `FindInheritanceRootType(schema, type)` (internal static) walks the unbroken chain of bases carrying `[InheritanceMapping]` to the topmost one (same test as `HasInheritanceMapping`).

`EntityDescriptor` instances are cached per `(Type, schemaConfigId)` in `EntityDescriptorsCache` (`MappingSchema.cs:1835-1857`). Cache invalidation is implicit -- `ResetID` bumps `ConfigurationID`, and the next `GetEntityDescriptor` call sees a cache miss. `MappingSchema.GetEntityDescriptor` is now a three-step lookup: (1) `EntityDescriptorsCache.TryGetValue` fast path; (2) `EntityDescriptor.TryGetFromRootBeingBuilt` for callbacks re-entering during a root build; (3) `GetOrCreate` whose factory first checks whether `type` is mapped by an inheritance root not currently being built -- if so it asks the *root's* descriptor (`GetEntityDescriptor(rootType, callback).TryGetInheritanceMember(type, ...)`) and returns the member from the root's graph (its callback already ran in `BuildMember`) -- and otherwise builds a fresh descriptor. When the freshly built descriptor is itself a root (`ReferenceEquals(edNew.InheritanceRoot, edNew)`) and a callback exists, the factory wraps the callback invocation in `EnterRootBuild`/`ExitRootBuild` (try/finally) so re-entrant reads during the root's own callback hit the guard. Net effect: all descriptors of one hierarchy come from one privately-built, fully-wired graph, closing a race where another thread could build lambdas from a member descriptor before its siblings were attached.

`EntityDescriptor.FindColumnDescriptor(MemberInfo)` (`EntityDescriptor.cs:~606-626`) no longer scans `Columns` linearly: it lazily builds a `Dictionary<MemberInfo, ColumnDescriptor>` (`_columnsByMember`, via `LazyInitializer.EnsureInitialized` and `BuildColumnsByMember`, first-wins through `TryAdd` to mirror the old `FirstOrDefault`). The query builder calls it once per column per generic assignment, so the linear scan was quadratic on wide entities (#5719).

`EntityDescriptor.FindAssociationDescriptor(MemberInfo)` (`EntityDescriptor.cs:~633-636`) still scans `Associations` linearly, but now matches with `MemberInfo.EqualsTo(memberInfo, ObjectType)`, i.e. member identity is compared relative to the entity type rather than the declaring/reflected type alone, so an inherited association member looked up through a derived entity resolves.

### 3. `ColumnDescriptor` construction + lambda compilation

Constructor (`ColumnDescriptor.cs:32-148`) resolves column metadata from three sources in priority order: explicit `ColumnAttribute` properties, the schema `GetDataType(MemberType)` / `GetUnderlyingDataType`, then per-member fallbacks (`[DataType]`, `[Nullable]`, nullability annotations, `[PrimaryKey]`, `[Sequence]`, `[ValueConverter]`, `[Duration]`, `[Skip*]`).

**Duration columns.** After `[ValueConverter]` resolution the ctor reads `[Duration]` (`mappingSchema.GetAttribute<DurationAttribute>`, `ColumnDescriptor.cs:~144`). When present it (a) throws `LinqToDBException` if a `ValueConverter` is also declared -- a unit and a hand-written converter are two competing definitions of the stored form (the SQL is built on the unit, the value is read through the converter), so the pair is refused rather than letting one silently win; (b) assigns `ValueConverter = CreateDurationConverter(MemberType, unit)`, throwing `LinqToDBException` when the member is not `TimeSpan` / `TimeSpan?`; (c) sets the new public `ColumnDescriptor.DurationUnit` (`DurationUnit?`, null = not declared). `CreateDurationConverter` (`ColumnDescriptor.cs:~183-217`) uses `SqlIntervalUnits.TryGetTicksRatio(SqlIntervalType.ToIntervalUnit(unit), ...)` (`Internal.SqlQuery`) and returns a `ValueConverter<TimeSpan,long>` (or `<TimeSpan?,long?>` with `handlesNulls: true`) doing `checked` ticks <-> unit arithmetic, so overflow throws rather than wrapping; sub-unit precision truncates on write. Duration semantics are strictly opt-in: an undecorated `TimeSpan` column keeps its provider-defined meaning (e.g. time-of-day on `TIME` columns). `DurationAttribute` (`AllowMultiple = true`, `Inherited = true`, field/property only; `GetObjectID()` = `.{Configuration}.{Unit}.`) can be set through `PropertyMappingBuilder.HasDuration(DurationUnit)` or mapping-schema configuration. `DurationUnit` members, finest to coarsest: `Nanosecond`, `Tick`, `Microsecond`, `Millisecond`, `Second`, `Minute`, `Hour`, `Day` (no week/month/year; ordering of the underlying values carries no arithmetic meaning). `Nanosecond` is the only sub-tick unit: documented as not server-computable (no lowering does the division, as integer rounding of negatives differs per provider), so SQL member access and cross-unit comparison/membership on such a column is refused while plain projection is computed client-side.

`HasValuesToSkipOnInsert` / `HasValuesToSkipOnUpdate` now test `Affects.HasFlag(SkipModification.X)` instead of a bitmask `!= 0` (behaviour-neutral).

`GetDbDataType(completeDataType)` (`ColumnDescriptor.cs:414-430`) resolves the DB type from `ValueConverter?.ToProviderExpression.Body.Type` when a `[ValueConverter]` is present (`:427`), rather than from `MemberType` -- a converter-backed member with no DB type of its own (e.g. an F# `decimal option`) picks up the provider type of its *converted* value instead of failing to resolve. This also makes a duration column resolve to `long` / `long?` as its provider type.

**`[ValueConverter]` identity.** `ValueConverterAttribute.GetObjectID()` (`ValueConverterAttribute.cs:~41-86`) used to be `.{Configuration}.{ConverterType id}.`. It now appends a `GetConverterID(ValueConverter)` segment (converter type id, `HandlesNulls`, and an id for each of `ToProviderExpression` / `FromProviderExpression`) so two schemas converting one member differently do not share a mapping-cache identity (otherwise whichever reached the caches first converted for both). `GetLambdaID` identifies a lambda by its text after substituting captured variables by their values (`TryEvaluateCapturedValue`), and appends the identity of every `Delegate` found (captured or constant), so one helper delegate invoked with different arguments yields different ids. Formatting uses `string.Create(CultureInfo.InvariantCulture, ...)`.

Lazily-compiled lambda factories (`ColumnDescriptor.cs:518-856`, tail now extends to ~`:965`):

- `GetOriginalValueLambda()` -- `obj => obj.Member`, the raw extractor without conversion.
- `GetDbParamLambda()` -- full pipeline: extractor -> discriminator-default substitution -> `ApplyConversions(getterExpr, dbDataType, includingEnum: true)`. The `static ApplyConversions` (`ColumnDescriptor.cs:668-767`) is the canonical CLR value -> provider value pipeline (type-prep converter -> user `IValueConverter` -> registered `T -> DataParameter` lambda, with enum->underlying fallback). Reused by EXPR-TRANS for inline expression rewrites.
- `GetDbValueLambda()` -- same but unwraps `DataParameter.Value`.
- `GetProviderValue(object)` -- compiles `GetDbValueLambda` into a `Func<object,object>`, cached in `_getter`. For inheritance-mapped columns (`HasInheritanceMapping`), the cast target widens from the concrete entity type to the member's *declaring* type when that declaring type is shared by multiple concrete subtypes (`ColumnDescriptor.cs:805-812`) -- otherwise a base-typed (mixed) insert would exclude sibling subtypes and write the default for them. The compiled getter then checks `TypeIs(obj, entityType)`: on a match it reads the member directly, otherwise it walks any registered value siblings (`_valueSiblings`, now a `ColumnDescriptor[]` installed once by the inheritance root through `internal SetValueSiblings(ColumnDescriptor[])`, formerly a mutable `List` fed by `AddValueSibling`) via a `TypeIs` chain, reading the sibling member whose declaring type matches the row's runtime type, falling back to `GetDefaultDbValueExpression()` (`ColumnDescriptor.cs:795-856`). **Sibling value-type unification (new).** A sibling may map a member of a different CLR type onto the same physical column (e.g. `int` beside this column's `long`). The getter now collects `(siblingType, siblingExpr)` pairs first, computes a common `valueType` (this column's getter type, lifted via `AsNullable()` when any sibling expression is nullable/reference and the base type is not, so a sibling NULL is written as NULL rather than as this column's default), then coerces the primary getter, the default `elseExpr` and every sibling branch to it through the new private `ConvertDbValue(Expression, Type)` helper (`MappingSchema.GetConvertExpression(from, to, conversionType: ConversionType.ToDatabase)` applied via `InternalExtensions.ApplyLambdaToExpression`; no-op when types already match). Declaring-type widening and the value-sibling chain are mutually exclusive on a given physical column in current TPH models -- flagged as a revisit-then item at `ColumnDescriptor.cs:825-831` if a future mapping ever needs both.

### 4. Type-conversion graph (`GetConverter` / `SetConvertExpression`)

`GetConverter(DbDataType from, DbDataType to, bool create, ConversionType conversionType)` (`MappingSchema.cs:895-1025`) walks `Schemas[]` via the inner local function `TryFindExistingConversion` (`MappingSchema.cs:1003-1024`), simplifying both endpoints via `Simplify` (drop `DbType` -> drop `Precision/Scale` -> drop `Length` -> drop `DataType`) on misses, then nullable-unwrap fallbacks, then defers to `ConvertInfo.Default.Create`.

`SetConvertExpression(fromType, toType, expr, addNullCheck)` (`MappingSchema.cs:565-589`) wraps with `AddNullCheck` when set and `to != DataParameter`, then `SetNullableConversion` derives a `T? -> DataParameter` companion on demand.

`ConversionType` splits the converter table into `Common` / `ToDatabase` / `FromDatabase`; lookups try the requested band then fall through to `Common`.

Two additional helper methods on `MappingSchema` support expression-level conversion:
- `GenerateSafeConvert(Type fromType, Type type)` (`MappingSchema.cs:780-813`) -- builds a null-safe conversion lambda for use in materializers.
- `GenerateConvertedValueExpression(object? value, Type type)` (`MappingSchema.cs:815-829`) -- produces a constant-or-converted `Expression` for a given runtime value.

### 5. `ValueToSqlConverter` -- literal inlining

`ValueToSqlConverter` holds `Action<StringBuilder, DbDataType, DataOptions, object>` per type; SQL-PROVIDER builders use it to inline constants. `SetDefaults` (`ValueToSqlConverter.cs:41-77`) registers: `bool`, `char`, all signed/unsigned integer types (`sbyte`..`ulong`), `float`, `double`, `decimal`, `DateTime`, `string`, `Guid`, the full `SqlTypes` suite (`SqlBoolean`, `SqlByte`, `SqlInt16`, `SqlInt32`, `SqlInt64`, `SqlSingle`, `SqlDouble`, `SqlDecimal`, `SqlMoney`, `SqlDateTime`, `SqlString`, `SqlChars`, `SqlGuid`), and `DateOnly` (under `SUPPORTS_DATEONLY`). Provider overrides cascade via `BaseConverters`.

Dispatch in `TryConvertImpl` (`ValueToSqlConverter.cs:188-239`) is fast-path: for primitive types (`TypeCode.Boolean`..`TypeCode.String`) cached per-type delegate fields (`_booleanConverter`, `_int32Converter`, etc.) are used without a dictionary lookup. `SetConverter(Type, ConverterType?)` accepts `null` to remove an existing converter (`ValueToSqlConverter.cs:254-289`).

`CanConvert(DbDataType, DataOptions, object?)` (`ValueToSqlConverter.cs:183-186`) provides a check-only path without writing to a `StringBuilder`.

### 6. Fluent builder

`FluentMappingBuilder` accumulates `Type -> List<MappingAttribute>` and `MemberInfo -> List<MappingAttribute>`; `Build()` packages them into a `FluentMetadataReader` pushed onto the schema reader chain via `MappingSchema.AddMetadataReader`. `EntityMappingBuilder<TEntity>` / `PropertyMappingBuilder<TEntity,TProperty>` synthesise attribute objects from member-accessor expressions. `EntityMappingBuilder.SetAttribute` (`EntityMappingBuilder.cs:725-753`) is the merge operation. `EntityMappingBuilder<TEntity>.HasQueryFilter` (`EntityMappingBuilder.cs:509-651`) has keyless overloads (targeting the `DefaultQueryFilterKey = ""` slot) and keyed overloads (`HasQueryFilter(string filterKey, ...)`) that each emit a `QueryFilterAttribute { FilterKey = filterKey, ... }`; passing a `null` filter/filterFunc to a keyed overload emits a key-only tombstone attribute that `EntityDescriptor.InitQueryFilters` uses to remove an inherited entry. `PropertyMappingBuilder.HasDuration(DurationUnit)` (`PropertyMappingBuilder.cs:~285-296`) adds a `DurationAttribute` via `HasAttribute`.

## Interactions

- **METADATA -> MAPPING.** `Source/LinqToDB/Metadata/**` provides `IMetadataReader`. `MappingSchema.AddMetadataReader` (`MappingSchema.cs:1162-1183`) prepends a reader; `_cache`/`_firstOnlyCache` memoise per-`(type, member, attrType)` filtered-by-`ConfigurationList` results.
- **MAPPING -> EXPR-TRANS.** Translation looks up `dataContext.MappingSchema.GetEntityDescriptor(type)`; `EntityDescriptor.this[memberName]` and `FindColumnDescriptor(MemberInfo)` are the lookup APIs. `ColumnDescriptor.DurationUnit` is what duration-aware translation reads to build SQL on the declared unit.
- **MAPPING -> LINQ.** Materialization compiles column readers from `ColumnDescriptor.GetDbDataType` + `FromDatabase` converters, and uses `EntityDescriptor.InheritanceMapping` for discriminator dispatch. `EntityDescriptor.QueryFilters` (keyed, AND-combined) is read by `IgnoreFiltersBuilder` / `FilterIgnoreScope` (`Internal.Linq.Builder`, see [LINQ area](../LINQ/INDEX.md)) to apply or selectively suppress filters per query.
- **MAPPING -> DATA.** `DataConnection`/`DataParameter` paths call `ColumnDescriptor.GetDbParamLambda()` (or static `ApplyConversions`) at execution time.
- **MAPPING -> SQL-PROVIDER.** SQL builders consume `MappingSchema.ValueToSqlConverter` and `GetDataType` / `ColumnDescriptor.DataType` / `DbType`.

## Inbound / outbound dependencies

### Inbound (who reads MAPPING)

- `LinqToDB.Internal.Linq.Builder.*` -- entity descriptor lookup, association resolution, column reader compilation, keyed query-filter application (`IgnoreFiltersBuilder`, `FilterIgnoreScope`).
- `LinqToDB.Data.*` -- parameter binding via `ColumnDescriptor.GetDbParamLambda`.
- `LinqToDB.Internal.SqlProvider.*` -- `ValueToSqlConverter`; `GetDataType` for type rendering.
- `LinqToDB.Concurrency.ConcurrencyExtensions` -- `OptimisticLockPropertyAttribute`.
- EF interop -- `IEntityChangeDescriptor` / `IColumnChangeDescriptor` + `EntityDescriptorCreatedCallback` (callbacks may now re-enter `GetEntityDescriptor` for an inheritance root or its mapped types while the root is under construction -- served by the root-build guard, subsystem 2).

### Outbound (what MAPPING reads)

- `LinqToDB.Metadata.IMetadataReader`.
- `LinqToDB.Internal.Conversion.ConvertInfo` / `Converter`.
- `LinqToDB.Internal.Mapping.MappingSchemaInfo` / `LockedMappingSchemaInfo` / `LockedMappingSchema` / `FluentMetadataReader`.
- `LinqToDB.Reflection.TypeAccessor` / `MemberAccessor`.
- `LinqToDB.SqlQuery.SqlObjectName` / `SqlDataType` / `DbDataType`.
- `LinqToDB.Internal.SqlQuery.SqlIntervalUnits` / `SqlIntervalType` -- duration unit -> tick ratio for the auto-generated duration converter.
- `LinqToDB.Common.Configuration` flags.
- `LinqToDB.Internal.Common` (`FormattableStringHelper`, used by `SqlQueryDependentAttribute`).

## Known issues / debt

- **`ColumnAliasAttribute` admits cycles** (`ColumnAliasAttribute.cs:5-12`). Alias-to-alias chains can loop into stack overflow; null `MemberName` throws lazily in `EntityDescriptor.Init`. No cycle detection in `EntityDescriptor.this[memberName]`.
- **`MappingSchema.GetMapValues` returns `null` for non-enum types** (`MappingSchema.cs:1766-1793`). `TODO: v7: make it throw for non-enum type`. Several call sites defensively `null!`-suppress.
- **`EntityDescriptor.Init` mutation interleaving.** Member-level then type-level passes; `SetColumn` remove+re-add couples the passes.
- **`ConfigurationID` recomputation cost.** `ResetID` clears `_configurationID`; the next read re-hashes every layer (O(layers)).
- **`SetDefaultValue` enum branch lazily mutates `Schemas[0]` from inside `GetDefaultValue`** (`MappingSchema.cs:243-274`); same pattern in `GetCanBeNull` (`:300-331`).
- **`SqlQueryDependentParamsAttribute` is deprecated** (`SqlQueryDependentParamsAttribute.cs:27`). Marked `[Obsolete]` in PR #5526; scheduled for removal in v7. Its `ExpressionsEqual<TContext>` / `SplitExpression` overrides are unsafe when the parameter expression captures outer-scope transparent identifiers in multi-level eager-loaded projections (issue #5154). The default structural cache-compare path now covers the intended use cases.
- **TPH sibling-column value writing assumes declaring-type widening and value-siblings are mutually exclusive** (`ColumnDescriptor.cs:825-831`). A future mapping that combines both on one physical column (an inherited member shared by all subtypes *and* distinct value-sibling members) would make the value-sibling branch unreachable, silently writing the default for non-primary sibling rows. Not yet hit by any model; flagged in-code as a revisit-then item.
- **`[Duration]` write path truncates sub-unit precision** (e.g. 1.5 s into a `Second` column stores 1) and the generated converter uses `checked` arithmetic, so extreme values throw `OverflowException` at conversion time rather than wrapping. `[Duration]` plus an explicit `[ValueConverter]` on one member is rejected at descriptor construction.
- **Inheritance-root build re-entrancy state is thread-static** (`EntityDescriptor._rootBuilds`, `[ThreadStatic]`, `RS0030` pragma). The guard only covers descriptor-created callbacks that run synchronously on the building thread; a callback that hops threads while a root is being built does not see it.

## See also

- [`architecture.md`](../../architecture.md) -- pipeline overview.
- [`code-design.md`](../../code-design.md) -- public-API contract.
- [METADATA area](../METADATA/INDEX.md) -- sources of `MappingAttribute` instances.
- [EXPR-TRANS area](../EXPR-TRANS/INDEX.md) -- primary consumer of `EntityDescriptor` / `ColumnDescriptor`.
- [LINQ area](../LINQ/INDEX.md) -- materialization / column-reader compilation site; also the keyed query-filter application site (`IgnoreFiltersBuilder`).

## Pointers

- New mapping attribute? Inherit `MappingAttribute`, override `GetObjectID()` (deterministic across runs), apply `[AttributeUsage(..., AllowMultiple = true)]` if multiple-per-target makes sense, pick up the `Configuration` filter pattern (`PrimaryKeyAttribute.cs:48-51`).
- Adding a built-in conversion? Extend the `DefaultMappingSchema` ctor (`MappingSchema.cs:1446-1492`) with `SetConverter<TFrom,TTo>(...)`; `SetNullableConversion` derives the `T? -> DataParameter` companion.
- Adding a per-column knob? Add a property to `ColumnAttribute`, an accessor on `ColumnDescriptor`, read it during the ctor -- the Has*() pattern distinguishes user-set from type-default.
- Wrong DataType / nullability? Walk the precedence in `ColumnDescriptor` ctor; for nullability `[Column].CanBeNull` -> `[Nullable]` -> NRT analysis -> `IsIdentity` -> schema `GetCanBeNull` (`ColumnDescriptor.cs:150-166`).
- Touching `EntityDescriptor.Init`? The two-pass member-then-type ordering is load-bearing.
- Adding a keyed query filter? Use `EntityMappingBuilder<T>.HasQueryFilter(filterKey, ...)`; passing `filter: null`/`filterFunc: null` removes (tombstones) a previously-registered key. The empty string is the default (anonymous) slot mirrored by `EntityDescriptor.QueryFilterLambda` / `QueryFilterFunc`.
- Touching TPH sibling-column writes? `ColumnDescriptor.SetValueSiblings` / `GetProviderValue`'s declaring-type-widening logic assume the two paths never combine on one physical column (`ColumnDescriptor.cs:825-831`) -- verify that invariant still holds before changing either. Value siblings must be installed by the inheritance root before the column is reachable by other threads -- do not reintroduce incremental registration.
- Touching inheritance descriptor construction? Mapped types' descriptors are built by the root (`BuildMember`) and handed out via `MappingSchema.GetEntityDescriptor`'s root-aware path; do not construct them through the plain cache factory, and keep `TryGetFromRootBeingBuilt` consistent with `MemberBuild` state.
- Custom `SqlQueryDependentAttribute` subclass? `ObjectsEqual` already handles `RawSqlString`, `FormattableString` (format + args compared recursively, `Internal.Common.FormattableStringHelper`) and `IEnumerable` -- override only for other types.
- Storing a `TimeSpan` as an integral duration? Declare `[Duration(DurationUnit.X)]` (or `HasDuration`); do not also add a `[ValueConverter]`. Adding a unit means extending `DurationUnit` and the `SqlIntervalUnits` ratio table.

<details><summary>Coverage</summary>

Tier 1: 3/3 visited (read in full): `MappingSchema.cs`, `EntityDescriptor.cs`, `ColumnDescriptor.cs`.

Tier 2: 46/46 visited. One file read partially (repetitive registration code): `ValueToSqlConverter.cs`. All others read in full, including `EntityQueryFilter.cs` (new file, added this run) and `PropertyMappingBuilder.cs` (now read in full). `DurationAttribute.cs` and `DurationUnit.cs` added and read in full (this delta).

Tier 3: 0/0.

Read (prior run -- delta):
- `Source/LinqToDB/Mapping/SqlQueryDependentParamsAttribute.cs` -- `[Obsolete]` annotation added at class level (`:27`) with message scheduling removal in v7 and pointing to issue #5154; XML `<remarks>` documenting the deprecation reason (unsafe transparent-identifier capture in multi-level eager-loaded projections). No logic changes -- `ExpressionsEqual<TContext>` / `SplitExpression` overrides unchanged.

Read (this run -- delta):
- `Source/LinqToDB/Mapping/MappingSchema.cs` -- `MappingSchema` now implements `IEquatable<MappingSchema>` (equality by `ConfigurationID`, `MappingSchema.cs:1941-1963`); `_syncRoot` field changed from `object` to `System.Threading.Lock` (net9+, `:190`); `ConfigurationList` and `ColumnNameComparer` use C# 14 `field` keyword for lazy init (`:1411`, `:1808`); constructor single-base fast-path uses list pattern + array spread (`:141-156`); `GetConverter` inner lookup extracted to local function `TryFindExistingConversion` (`:1003-1024`); public helpers `GenerateSafeConvert` (`:780-813`) and `GenerateConvertedValueExpression` (`:815-829`) confirmed present.
- `Source/LinqToDB/Mapping/ValueToSqlConverter.cs` -- `ValueToSqlConverter` now implements `IEquatable<ValueToSqlConverter>` (`:331-351`); `SetDefaults` covers the full primitive + SqlTypes suite including `bool`/`char`/all numerics/`SqlBoolean`..`SqlGuid`/`DateOnly` (`:41-77`), broader than prior description; `SetConverter` accepts `null` to remove a converter (`:254-289`); `CanConvert(DbDataType, DataOptions, object?)` check-only overload added (`:183-186`); `TryConvertImpl` dispatches primitives via cached per-type delegate fields for zero-dictionary-lookup fast path (`:200-224`).

Read (this run -- delta):
- `Source/LinqToDB/Mapping/ColumnDescriptor.cs` -- `GetDbDataType` now resolves the DB type from `ValueConverter.ToProviderExpression.Body.Type` when a `[ValueConverter]` is present (`:427`), instead of always from `MemberType`; new `_valueSiblings` field + `internal AddValueSibling(ColumnDescriptor)` (`:781-788`); `GetProviderValue` widens the cast target to the member's declaring type for inheritance-mapped columns shared across concrete subtypes (`:805-812`) and, on a `TypeIs` miss, walks registered value siblings via a `TypeIs` chain before falling back to the column default (`:817-848`) -- see MAPPING subsystem 3.
- `Source/LinqToDB/Mapping/EntityDescriptor.cs` -- `QueryFilterLambda`/`QueryFilterFunc` are now legacy single-slot mirrors of a new keyed `QueryFilters` (`IReadOnlyList<EntityQueryFilter>`) built by new `InitQueryFilters` (`:190-276`), which walks the type hierarchy base->derived and AND-combines named `[QueryFilter]` entries (derived overwrites/tombstones inherited by key); `Init`'s implicit-mapping branch now skips explicit interface implementation members, e.g. `ITuple.Length` (`:367-370`); `InitInheritanceMapping` merges sibling TPH columns by member identity (`AlreadyMapped`, `:496-508`) instead of by name alone, tracks unmerged same-named siblings in new internal `InheritanceSiblingColumns` (`:141-148`), and wires same-physical-column siblings onto the merged column via `ColumnDescriptor.AddValueSibling` (`:518-546`).
- `Source/LinqToDB/Mapping/EntityMappingBuilder.cs` -- `HasQueryFilter` overload set gains a `filterKey` parameter (new internal `DefaultQueryFilterKey = ""` const, `:509`); keyed overloads (`:579-651`) emit `QueryFilterAttribute { FilterKey, FilterLambda/FilterFunc }`, and passing a `null` filter/filterFunc to a keyed overload emits a key-only tombstone attribute; the pre-existing keyless overloads now delegate to the keyed ones with `DefaultQueryFilterKey`.
- `Source/LinqToDB/Mapping/EntityQueryFilter.cs` -- new file. Sealed `EntityQueryFilter` class (`FilterKey`, `FilterLambda`, `FilterFunc`) is the runtime record for one named filter entry, constructed by `EntityDescriptor.InitQueryFilters` from `QueryFilterAttribute` instances.
- `Source/LinqToDB/Mapping/PropertyMappingBuilder.cs` -- `IsExpression<TR>` now rebases the lambda's parameter from `TEntity` to the member's `ReflectedType` when the property lives on a nested/complex type (e.g. `c => c.Address.Postcode`), so materialization-time substitution binds to the correct root instead of throwing in `ExposeExpressionVisitor.ConvertMemberExpression`.
- `Source/LinqToDB/Mapping/QueryFilterAttribute.cs` -- new `FilterKey` property (`:17-30`) identifies a named filter slot (empty/`null` = default slot); `GetObjectID()` length-prefixes `FilterKey` in the id string (`:52-57`) so a key containing `.` cannot collide with segment boundaries; XML doc updated to describe multiple-instance (`AllowMultiple = true`), AND-combined, keyed filters.

Read (this run -- delta):
- `Source/LinqToDB/Mapping/ColumnDescriptor.cs` (M) -- ctor reads `[Duration]`: rejects it together with a `ValueConverter` and on non-`TimeSpan` members (`LinqToDBException`), otherwise installs a generated `checked` ticks<->unit converter via new `CreateDurationConverter` and exposes new `DurationUnit? DurationUnit` property; `HasValuesToSkipOnInsert/Update` use `HasFlag`.
- `Source/LinqToDB/Mapping/DurationAttribute.cs` (A) -- new `DurationAttribute(DurationUnit)` mapping attribute (field/property, `AllowMultiple`, inherited); `GetObjectID()` = `.{Configuration}.{Unit}.`.
- `Source/LinqToDB/Mapping/DurationUnit.cs` (A) -- new enum `Nanosecond, Tick, Microsecond, Millisecond, Second, Minute, Hour, Day`; `Nanosecond` documented as not server-computable.
- `Source/LinqToDB/Mapping/EntityDescriptor.cs` (M) -- `FindColumnDescriptor(MemberInfo)` backed by lazily built `Dictionary<MemberInfo, ColumnDescriptor>` (`_columnsByMember`, first-wins) instead of a linear scan (#5719).
- `Source/LinqToDB/Mapping/EntityMappingBuilder.cs` (M) -- `HasTableOptions` flag test switched to `HasFlag` (behaviour-neutral).
- `Source/LinqToDB/Mapping/IsQueryableAttribute.cs` (M) -- body-less class declaration (`: Attribute;`); no behaviour change.
- `Source/LinqToDB/Mapping/MappingSchema.cs` (M) -- `GetMapValues` enum-field filter switched to `HasFlag`; no behaviour change.
- `Source/LinqToDB/Mapping/PropertyMappingBuilder.cs` (M) -- new `HasDuration(DurationUnit)` fluent method adding a `DurationAttribute`.

Read (this run -- delta):
- `Source/LinqToDB/Mapping/SqlQueryDependentAttribute.cs` (M) -- `ObjectsEqual` gains a `FormattableString` branch (`FormattableStringHelper.AreEqual(fs1, fs2, ObjectsEqual)`, new `using LinqToDB.Internal.Common`) so interpolated-string arguments compare by format and arguments in expression-tree cache comparison. XML doc updated.

Read (this run -- delta):
- `Source/LinqToDB/Mapping/EntityDescriptor.cs` (M) -- `FindAssociationDescriptor` matches via `EqualsTo(memberInfo, ObjectType)` (type-relative member identity) instead of plain `EqualsTo(memberInfo)`.
- `Source/LinqToDB/Mapping/MappingSchema.cs` (M) -- `DateOnly -> string` default converter moved from `#if SUPPORTS_DATEONLY` to runtime-resolved `SetDateOnlyToStringConverter()` + `FormatInvariantDate<T>` in the `DefaultMappingSchema` ctor (#6077), so the netstandard2.0 asset on modern runtimes still registers it.
- `Source/LinqToDB/Mapping/ValueConverterAttribute.cs` (M) -- `GetObjectID()` now includes the converter instance identity (`GetConverterID`/`GetLambdaID`: type, `HandlesNulls`, to/from expressions with captured values and delegates resolved), preventing cache-identity collisions between schemas converting one member differently.

Read (this run -- delta, 2026-12-06, cursor 1732302e..50e1a763):
- `Source/LinqToDB/Mapping/EntityDescriptor.cs` (M, +200) -- inheritance roots now build their mapped types descriptors privately (`MemberBuild`, `BuildMember`, new private ctor with `inheritanceRoot`), publish them as `_inheritanceMembers` (`TryGetInheritanceMember`), and collect same-physical-column siblings into a local map installed via `ColumnDescriptor.SetValueSiblings` (replaces `AddValueSibling`); new `[ThreadStatic]` `RootBuild` stack (`EnterRootBuild`/`ExitRootBuild`/`FindRootBuild`/`RootBuildScope`) + `TryGetFromRootBeingBuilt` + `FindInheritanceRootType` guard re-entrant descriptor-created callbacks; implicit-mapping branch also triggers on `[Nullable]`; XML doc of the explicit-attribute list mentions `[Nullable]`/`[NotNull]`.
- `Source/LinqToDB/Mapping/MappingSchema.cs` (M, +50) -- `GetEntityDescriptor` reworked: cache `TryGetValue` fast path, `TryGetFromRootBeingBuilt` re-entrancy path, and a `GetOrCreate` factory that resolves inheritance-mapped types from their root graph and wraps a root own callback in `EnterRootBuild`/`ExitRootBuild`.
- `Source/LinqToDB/Mapping/ColumnDescriptor.cs` (M, +38) -- `_valueSiblings` is now `ColumnDescriptor[]` set once via `SetValueSiblings` (was `List` + `AddValueSibling`); `GetProviderValue` unifies sibling value types: computes a common (possibly nullable-lifted) value type and coerces getter, default and sibling branches through new `ConvertDbValue` (ToDatabase conversion).
- `Source/LinqToDB/Mapping/SqlQueryDependentAttribute.cs` (M) -- XML doc only (`context` param description on the expression-compare hook); no behaviour change.
- `Source/LinqToDB/Mapping/TableAttribute.cs` (M) -- XML doc only: `IsColumnAttributeRequired` list now mentions `[Nullable]` / `[NotNull]`.

</details>
