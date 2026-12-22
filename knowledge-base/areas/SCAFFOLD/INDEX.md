---
area: SCAFFOLD
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 14/14
coverage_tier_2: 298/298
---

# SCAFFOLD

Model scaffolding library (`linq2db.Scaffold` NuGet package, assembly `linq2db.Scaffold`). Converts a live database connection into C# source code representing the data model. Consumers: [CLI](../CLI/INDEX.md) (`ScaffoldCommand`), [LINQPAD](../LINQPAD/INDEX.md) (`DynamicSchemaGenerator`), and T4 templates (via `ScaffoldOptions.T4()` preset).

TFMs: `net462`, `netstandard2.0`, `net8.0`, `net9.0`, `net10.0` (the csproj now sets `PackageValidationBaselineFrameworkToIgnore` for `net8.0;net9.0` because the baseline package still ships them, and the `PublicAPI/` folder is now `net11.0/` -- the `net8.0`/`net9.0` PublicAPI files were renamed or deleted). Depends on `LinqToDB.Tools` (via `ProjectReference`, now with `PrivateAssets="contentfiles;build"` so the Tools package's content/build assets do not flow to Scaffold consumers) and `Humanizer.Core` (pluralization). Root namespace `LinqToDB`, assembly name `linq2db.Scaffold`.

## Pipeline

The three-phase public entry point lives in `Scaffolder` (`Source/LinqToDB.Scaffold/Scaffold/Scaffolder.cs`):

1. **`LoadDataModel(ISchemaProvider, ITypeMappingProvider) -> DatabaseModel`** -- instantiates `DataModelLoader` and calls `LoadSchema()`.
2. **`GenerateCodeModel(ISqlBuilder, DatabaseModel, IMetadataBuilder?, params ConvertCodeModelVisitor[]) -> CodeFile[]`** -- instantiates `DataModelGenerator` and calls `ConvertToCodeModel()`. Emits CodeModel AST nodes for entities, associations, functions, constructors. Each optional `ConvertCodeModelVisitor` post-processes via `Visit()`.
3. **`GenerateSourceCode(DatabaseModel, params CodeFile[]) -> SourceCodeFile[]`** -- normalizes identifier names, collects naming scopes / import requirements, resolves conflicts, then invokes `ILanguageProvider.GetCodeGenerator(...)` to emit source text. Calls `ScaffoldInterceptors.AfterSourceCodeGenerated(FinalDataModel)` once at the end.

**Language-feature gating.** The `Scaffolder` constructor calls private static `ApplyLanguageFeatures(ILanguageProvider.Features, options)`, which *mutates the passed `ScaffoldOptions`* to disable options the language cannot support: no `MultipleFiles` -> `ClassPerFile=false`, no `TabIndentation` -> tabs in `Indent` replaced by 4 spaces, no `PartialTypes` -> `EntityClassIsPartial=false`, no `PartialMethods` -> both InitDataContext generation options off, no `MultipleConstructors` -> only the typed-options constructor is kept (`HasTypedOptionsConstructor=true`, others false), no `ErrorDirective` -> `GenerateProceduresSchemaError=false`. With `RecordEntities`, `GenerateAssociationExtensions=false` and a set `DataModelOptions.BaseEntityClass` throws `NotSupportedException` (records cannot inherit). C# declares all but `RecordEntities`/`OptionTypes`, so its options are untouched.

## Subsystems

### `Scaffold/` -- Public entry point (16 files)
`Scaffolder` orchestrator, `ScaffoldOptions` (Default/T4 factories with three sub-options: SchemaOptions / DataModelOptions / CodeGenerationOptions), `ScaffoldInterceptors` abstract base, `NoOpScaffoldInterceptors` (internal sealed singleton null-object), `DataModelLoader` (5-file partial), `FinalDataModel`, `SourceCodeFile` `(string FileName, string Code)` final output record, `NameGenerationServices` static helper isolating association-name generation logic for unit-testability, `SqlServerDecimalOverflow` (internal static, namespace `LinqToDB.Scaffold.Internal`) -- see below.

**SQL Server decimal overflow protection (opt-in).** `DataModelOptions.GenerateSqlServerDecimalOverflowProtection` (default `false`, also `false` in `ScaffoldOptions.T4()`) makes the scaffold emit `[GetSqlDecimal]` (`LinqToDB.DataProvider.SqlServer.GetSqlDecimalAttribute`) on `decimal` columns whose precision/scale can exceed CLR `decimal`. Reads through the attribute reduce scale to fit and can round least-significant digits, values above `decimal.MaxValue` still throw. The boundary is defined once in `SqlServerDecimalOverflow.ExceedsClrLimits(int? precision, int? scale)` = `precision >= 29 || scale > 28` (`Scaffold/SqlServerDecimalOverflow.cs`), shared by the new `DataModelLoader` path and the legacy T4 `ModelGenerator` path.

**`DataModelLoader` partial files:**
- `DataModelLoader.DataContext.cs` -- `BuildDataContext()`: creates `DataContextModel` with class name from options or `{DatabaseName}DB`, sets base type to `DataConnection`, populates constructors, adds optional XML-doc summary.
- `DataModelLoader.Entities.cs` -- `BuildEntity()` / `BuildEntityColumns()` / `BuildAssociations()`: maps schema -> DataModel, computes cardinality from PK/FK overlap, delegates name generation to `NameGenerationServices.GenerateAssociationName()`. `BuildEntityColumns` sets `ColumnMetadata.UseGetSqlDecimal` via private `ShouldUseGetSqlDecimal(Column, TypeMapping)`: true only when the option is on, `_schemaProvider.DatabaseOptions is SqlServerDatabaseOptions`, the mapped CLR type equals `WellKnownTypes.System.Decimal` (NRT-insensitive compare) and `SqlServerDecimalOverflow.ExceedsClrLimits` holds for the column precision/scale.
- `DataModelLoader.Functions.cs` -- `BuildAggregateFunction()`/`BuildScalarFunction()`/`BuildTableFunction()`/`BuildStoredProcedure()`: each converts a schema `CallableObject` descendant into its DataModel counterpart. Multi-result stored procedures throw `NotImplementedException`.
- `DataModelLoader.Generic.cs` -- `ProcessObjectName()` strips default schema/database. `GetOrAddAdditionalSchema()` lazily creates `AdditionalSchemaModel` wrapper.

### `Schema/` -- DB schema discovery contracts and adapters (33 files)
`ISchemaProvider` primary contract. `ITypeMappingProvider` for type mapping. `LegacySchemaProvider` adapter over the legacy `IDataProvider.GetSchemaProvider().GetSchema()` API (its `ParseCallable` consistency checks for `IsLoaded` / `ResultTable` on scalar/aggregate functions were rewritten as the equivalent `proc.IsFunction && !proc.IsTableFunction` -- logic-neutral De Morgan simplification). SQL Server `RETURN` value (issue #1897, `EnableSqlServerReturnValue`) is now surfaced as the procedure result: when `_isSqlServer && !proc.IsFunction && _options.EnableSqlServerReturnValue && result is VoidResult`, `ParseCallable` replaces the void result with `new ScalarResult("@return", type, false)` (INT mapped to `WellKnownTypes.System.Int32`) instead of appending an `@return` `ParameterDirection.Output` parameter. Procedures that already have a non-void result are left untouched. `MergedAccessSchemaProvider` for multi-file Access (uses OLE DB as primary source, patches `COUNTER` column nullability + identity from ODBC). `AggregateTypeMappingsProvider` chains multiple `ITypeMappingProvider` instances (first non-null wins).

`LegacySchemaProvider` also gained `_isAccessLibRed` (`providerName == ProviderName.AccessLibRed`), included with the OLE DB / ODBC Access checks in `ParseTable` so Access system tables are skipped for the LibRed provider as well.

**Common DTOs (`Schema/Common/`):** `DatabaseType` `(string? Name, int? Length, int? Precision, int? Scale)`, `TypeMapping` `(IType CLRType, DataType? DataType)`, `Sequence` `(SqlObjectName? Name)` -- sequence load not yet implemented (TODO).

**`DatabaseOptions`** base -- `ScalarFunctionSchemaRequired` (default `false`). `SqlServerDatabaseOptions` overrides to `true`. `DatabaseOptions.Default` singleton. `SqlServerDatabaseOptions` is also the discriminator for decimal-overflow protection.

**Table DTOs (`Schema/Tables/`):** `TableLikeObject` abstract base `(SqlObjectName Name, string? Description, IReadOnlyCollection<Column> Columns, Identity? Identity, PrimaryKey? PrimaryKey)`. `Table`/`View` extend it. `Column` `(Name, Description, DatabaseType Type, bool Nullable, bool Insertable, bool Updatable, int? Ordinal)`. `ForeignKey` `(Name, Source, Target, IReadOnlyList<ForeignKeyColumnMapping> Relation)`. `ForeignKeyColumnMapping` `(SourceColumn, TargetColumn)`. `Identity` `(Column, Sequence?)`. `PrimaryKey` `(Name?, IReadOnlyCollection<string> Columns)` with `GetColumnPositionInKey(Column)`.

**Function DTOs (`Schema/Functions/`):** `CallableObject` base `(CallableKind Kind, SqlObjectName Name, string? Description, IReadOnlyCollection<Parameter> Parameters)`. `CallableKind` enum (ScalarFunction/AggregateFunction/TableFunction/StoredProcedure). `AggregateFunction` with `ScalarResult`. `ScalarFunction` with `Result`. `TableFunction` with `SchemaError?` + `IReadOnlyCollection<ResultColumn>?`. `StoredProcedure` with `SchemaError?` + `IReadOnlyList<IReadOnlyList<ResultColumn>>? ResultSets` + `Result`. `Parameter` `(Name, Description, DatabaseType Type, bool Nullable, ParameterDirection Direction)`. `Result`/`ResultKind` (Void/Tuple/Scalar, Dynamic commented out). `ScalarResult`. `TupleResult` (PostgreSQL tuple-returning). `VoidResult` (-> `object?`). `ResultColumn`.

### `DataModel/` -- Logical model layer (41 files)
`DatabaseModel` root. `DataContextModel`. `EntityModel`. Function model hierarchy (`FunctionModelBase` -> `ScalarFunctionModelBase` -> `ScalarFunctionModel`/`AggregateFunctionModel`, `TableFunctionModelBase` -> `TableFunctionModel`/`StoredProcedureModel`). `TupleModel`+`TupleFieldModel`. `SchemaModelBase`. `DataModelGenerator` (9-file partial). `IDataModelGenerationContext`.

#### DataModel / Context (5 files)
`IDataModelGenerationContext` threaded through all generator partials. `DataModelGenerationContext` is root-context impl. `NestedSchemaGenerationContext` wraps for additional-schema contexts. `FileData` is a `sealed record(CodeFile File, Dictionary<string, ClassGroup> ClassesPerNamespace)` -- carries the per-output-file CodeModel AST node together with a map from namespace name to the `ClassGroup` within that file, used by generator partials to route entity/function class definitions to the correct file and namespace bucket. `CodeGenerationExtensions` provides static AST-builder bridge helpers.

#### DataModel / Entity generation (`DataModelGenerator.Entities.cs`)
`DataModelGenerator` (partial) entity-generation methods -- all private static, called from `ConvertToCodeModel`:
- **`BuildEntities(context, entities, defineEntityClass)`** -- iterates `EntityModel` list. Registers each entity's `ClassBuilder` via `context.RegisterEntityBuilder`, delegates to `BuildEntity`.
- **`BuildEntity(context, entity)`** -- calls metadata builder, emits column properties via `context.DefineProperty`, registers each via `context.RegisterColumnProperty`, then calls `BuildEntityIEquatable` / `BuildEntityContextProperty` / `BuildFindExtensions`.
- **`BuildEntityIEquatable(context, entity)`** -- conditional on `entity.ImplementsIEquatable` + PK columns. Generates a `private static readonly IEqualityComparer<TEntity>` via `ComparerBuilder.GetEqualityComparer(keySelectors[])`. Emits `IEquatable<T>.Equals`, `object.Equals` override, `object.GetHashCode` override in a `DataModelConstants.ENTITY_IEQUATABLE_REGION`.
- **`BuildEntityContextProperty(context, model)`** -- skipped when `model.ContextProperty == null`. Emits an `ITable<TEntity>` property on the data context whose getter calls `DataExtensions.GetTable<TEntity>(this)`.
- **`BuildFindExtensions(context, model)`** -- skipped when no PK. Dispatches to `BuildFindExtension` for all 12 `FindTypes` flag combinations (Find/FindAsync/FindQuery x ByPk/ByRecord x OnTable/OnContext).
- **`BuildFindExtension(context, model, methodType)`** -- generates a single `public static extension` method. The entry guard is now `!model.FindExtensions.HasFlag(methodType)` (was a manual mask compare `(FindExtensions & methodType) != methodType`, same semantics). PK parameter order governed by `OrderFindParametersByColumnOrdinal` (ordinal) vs alphabetical. Filter lambda typed `Expression<Func<TEntity, bool>>`, comparisons ordered by `PrimaryKeyOrder`.
- **Language-dependent shapes in `BuildEntity` / `BuildEntityIEquatable`.** With `LanguageFeatures.RecordEntities`, the entity class gets `Modifiers.Record`. The `object.Equals` override calls `this.Equals(T)` only when `ImplicitInterfaceImplementation` is available, otherwise (F# implements `IEquatable<T>` explicitly, so the call would bind to `object.Equals` and recurse) it calls the static comparer field `IEqualityComparer<T>.Equals(this, obj as T)`.

#### DataModel / language-dependent generation (`LanguageFeatures` consumers)
`DataModelGenerator` partials branch on `context.LanguageProvider.Features` rather than on language identity:
- **`DataModelGenerator.cs` `BuildDataContext`** -- without `ConstructorPropertyInitialization` (F#), additional-schema accessors are computed get-only properties returning `new SchemaContext(ctx)` on access and no `InitSchemas` method is emitted (a constructor `do` call would touch not-yet-initialized `member val` auto-properties). Otherwise the `Default(true)` property + `InitSchemas` assignment path is kept.
- **`DataModelGenerator.DataContext.cs`** -- in the `MappingSchema.CombineSchemas(existing, ctxSchema)` constructor branch the `existing` expression is wrapped with `AST.SuppressNull` unless `NullableFlowAnalysis` holds (F# does not narrow a re-accessed property).
- **`DataModelGenerator.Schemas.cs` `BuildAdditionalSchema`** -- without `NestedTypes` the per-schema wrapper class is marked `Modifiers.Module` (F# forbids nested types in a class).
- **`DataModelGenerator.Functions.{Scalar,Aggregate,Table}.cs`** -- generated function wrapper methods are tagged `Modifiers.SqlTranslated` (aggregate/table/scalar: see `Modifiers` below).
- **`DataModelGenerator.Functions.Procedures.cs`** -- `QueryProc<T>` gets an explicit type argument (the result type) when `LambdaReturnTypeInference` is absent (avoids F# FS0041 overload ambiguity). The async-result wrapper `MainResult` type is `List<T>` instead of `IEnumerable<T>` when `generateToList` and no `ImplicitUpcast` (FS3172). New private helpers `BuildChangeTypeTo` (wraps `Converter.ChangeTypeTo<T>`), `BuildProcedureParameterValue`, `GetFSharpOptionMethod`, `CallFSharpOption`: for `OptionTypes` languages a nullable scalar parameter is unwrapped with `Option.toNullable` / `Option.toObj` before it goes into `DataParameter`, and read-back values are converted through `Nullable<T>` / `string` and re-wrapped with `Option.ofNullable` / `Option.ofObj` (explicit element type argument avoids FS3262). A TODO links issue #6443 (move option handling into mapping infrastructure).

### `CodeModel/AST/` -- Language-agnostic code AST (~80 files)
All nodes implement `ICodeElement`. Marker interfaces: `ICodeExpression`, `ICodeStatement`, `ILValue`, `ITopLevelElement`, `ITypedName`. Abstract bases: `AttributeOwner`, `TypeBase`, `MethodBase`, `CodeTypedName`, `CodeAssignmentBase`, `CodeCallBase`, `CodeThrowBase`, `CodeElementList<T>`. Enums: `BinaryOperation`, `UnaryOperation`, `Modifiers`, `PragmaType`, `CodeParameterDirection`.

Concrete nodes: Declaration (CodeClass/CodeMethod/CodeConstructor/CodeTypeInitializer/CodeProperty/CodeField/CodeParameter/CodeVariable). Structure (CodeFile/CodeNamespace/CodeBlock/CodeRegion). Expressions (CodeConstant/CodeDefault/CodeBinary/CodeUnary/CodeTernary/CodeAsOperator/CodeTypeCast/CodeSuppressNull/CodeAwaitExpression/CodeCallExpression/CodeNew/CodeNewArray/CodeLambda/CodeMember/CodeReference/CodeAssignmentExpression/CodeIndex/CodeNameOf/CodeThis/CodeTypeReference/CodeTypeToken/CodeIdentifier/CodeExternalPropertyOrField). Statements (CodeAssignmentStatement/CodeAwaitStatement/CodeCallStatement/CodeReturn/CodeThrowStatement/CodeThrowExpression). Annotation (CodeAttribute/CodeImport/CodePragma/CodeComment/CodeXmlComment/CodeEmptyLine).

Notable: `CodeUnary` only supports `Not`, `CodeIdentifier` is mutable with `OnChange` event, `TypeBase.ChangeHandler` wired to `IType.SetNameChangeHandler`, `SimpleTrivia` enum attached via `Before`/`After`.

`Modifiers` gained three flags honored only by language generators that need them (public API, `PublicAPI.Unshipped.txt`): `Record` (0x4000, F# `type X = { ... }`), `Module` (0x8000, F# `module X = ...` grouping per-schema types) and `SqlTranslated` (0x10000, marks scalar/table/aggregate function wrappers so F# renders nullable scalar parameters/results as `Nullable<T>` / `string` instead of `'T option`). `CSharpCodeGenerator.Visit(CodeClass)` throws `NotSupportedException` on `Record` or `Module`. Doc-only tweaks in `ILValue`, `ITopLevelElement`, `IGroupElement`, `CodeNameOf`, `CodeVariable` (no behavior change).

#### AST / Groups (9 files)
`IMemberGroup` (`IsEmpty`), `MemberGroup<TMember>` base, concrete `ClassGroup`, `ConstructorGroup`, `FieldGroup`, `MethodGroup`, `PropertyGroup`, `RegionGroup`, `PragmaGroup`. `Field/Property/MethodGroup.TableLayout` bool drives column-aligned output.

### `CodeModel/Builders/` -- Fluent AST construction (15 files)
`CodeBuilder` central factory. `TypeBuilder<TBuilder,TType>` -> `ClassBuilder`. `MethodBaseBuilder<...>` -> `MethodBuilder`/`ConstructorBuilder`/`LambdaMethodBuilder`/`TypeInitializerBuilder`. `PropertyBuilder`, `FieldBuilder`, `BlockBuilder`, `AttributeBuilder`, `XmlDocBuilder`, `NamespaceBuilder`, `RegionBuilder`.

### `CodeModel/CodeGeneration/` -- Emission infrastructure (7 files)
`IndentedWriter` (StringBuilder-backed, indent-tracked). `NameFixOptions` + `NameFixType`. `TableLayoutBuilder` (4-file partial) two-phase Layout+Data column-aligned generator.

### `CodeModel/Comparers/` (2 files)
`CodeIdentifierComparer`, `TypeEqualityComparer` (configurable ignoreNRT/ignoreNullability).

### `CodeModel/Languages/CSharp/` (3 files)
`CSharpLanguageProvider` singleton. `CSharpCodeGenerator` extends `CodeGenerationVisitor<>`, static `KeyWords` set (104). `CSharpNameNormalizationVisitor` fixes `CodeIdentifier` instances in-place.
`CSharpLanguageProvider` now declares a `const LanguageFeatures _features` (all flags except `RecordEntities` / `OptionTypes`) and exposes it as `ILanguageProvider.Features`.

### `CodeModel/Languages/` root -- `ILanguageProvider.Features` + `LanguageFeatures` (new)
`ILanguageProvider` gained `LanguageFeatures Features { get; }` (public API addition, `CompatibilitySuppressions.xml` carries `CP0006` suppressions for it per TFM). `LanguageFeatures` (new `[Flags]` enum, `LanguageFeatures.cs`) has 16 flags: `NestedTypes` (0x1), `NullableFlowAnalysis`, `LambdaReturnTypeInference`, `ImplicitUpcast`, `ImplicitInterfaceImplementation`, `ImplicitDelegateConversion`, `ConstructorPropertyInitialization`, `PartialTypes`, `PartialMethods`, `MultipleConstructors`, `TabIndentation`, `MultipleFiles`, `RecordEntities`, `OptionTypes`, `ErrorDirective`, `LambdaExpressionConversion` (0x8000). Consumers: `Scaffolder.ApplyLanguageFeatures` (option reset), `DataModelLoader.PartialModifier` (`Partial` only with `PartialTypes`, used for context class, tuple result classes, schema wrapper/context classes, result set classes), `DataModelGenerator*` partials, `FluentMetadataBuilder`, `ImportsCollector`. `LanguageProviders.FSharp` (new static property) returns `FSharpLanguageProvider.Instance` -- the `DataOptions.UseFSharp()` (linq2db.FSharp) caveat is in its XML doc.

### `CodeModel/Languages/FSharp/` (3 files, new)
- `FSharpLanguageProvider` (internal sealed singleton): ordinal identifier comparer, F# primitive aliases (`int16`, `float` = `System.Double`, `float32`, `obj`, `unit` for `void`, `nativeint`...), `NRTSupported=true` (F# 9 `| null` annotation when NRT enabled), `FileExtension="fs"`, no missing-XML-doc warning codes, `Features = RecordEntities | OptionTypes` (so no nested types, partial types/methods, multiple constructors, tabs, multiple files, implicit upcast/interface implementation/delegate conversion, lambda return inference or conversion, error directive, nullable flow analysis, constructor property initialization). `GetIdentifiersNormalizer()` -> `FSharpNameNormalizationVisitor`, `GetCodeGenerator(...)` -> `FSharpCodeGenerator`.
- `FSharpCodeGenerator` (~2000 lines, extends `CodeGenerationVisitor<FSharpCodeGenerator>`): own `KeyWords` set (escapes with double backticks at emit time), requires `CodeGenerationOptions.Namespace` (throws `NotSupportedException` otherwise), renders `Modifiers.Record` classes as records (static type initializer and base type / multiple interfaces on a record throw `NotSupportedException`) and `Modifiers.Module` as `module X =`. `IsOptionType(IType)` decides option rendering for nullable scalars (property default `None`, otherwise `Unchecked.defaultof<_>`), the same predicate is mirrored by `FluentMetadataBuilder.DefaultArgType` for `SqlTranslated` methods.
- `FSharpNameNormalizationVisitor` (internal sealed, extends `NoopCodeModelVisitor`): mirrors the C# normalizer (character validity + conflict resolution), keyword escaping is left to the generator.

### `CodeModel/Visitors/` (8 files)
`CodeModelVisitor` 42-case dispatch. `NoopCodeModelVisitor`. `CodeGenerationVisitor`. `ConvertCodeModelVisitor`. Concrete: `ImportsCollector`, `NameScopesCollector`, `ProviderSpecificStructsEqualityFixer`.
`ImportsCollector.Visit(CodeLambda)` now also collects the lambda's `TargetType` imports when the language lacks `ImplicitDelegateConversion` (F# names the delegate type, e.g. `Func<DbDataReader, _>(fun r -> ...)`).

### `CodeModel/Types/` (11 files)
`IType` hierarchy: `RegularType`/`GenericType`/`OpenGenericType`/`ArrayType`/`TypeArgument`. `ITypeParser`/`TypeParser` (its static `_typeCache` is a `ConcurrentDictionary<Type, IType>`, shared by all language providers and safe for concurrent scaffold runs). `WellKnownTypes` registry (now also exposes `WellKnownTypes.System.Decimal` and a new nested `WellKnownTypes.LinqToDB.DataProvider.SqlServer.GetSqlDecimalAttribute`, both public API additions in `PublicAPI.Shipped.txt`). `TypeExtensions.SetNameChangeHandler` walks the type graph.

### `CodeModel/Utils/` (1 file)
`AstExtensions` -- recursive `EnumerateMemberGroups<TGroup>` / `EnumerateMembers<...>`.

### `Naming/` -- Identifier normalization (8 files)
`NamingServices` core. `NameCasing` enum (None/Pascal/CamelCase/SnakeCase/LowerCase/UpperCase/T4CompatPluralized/T4CompatNonPluralized). `Pluralization` enum. `NameTransformation` enum (None/SplitByUnderscore/Association). `NormalizationOptions` (optional-override `_set` pattern, `MergeInto`, `.None` identity). `NameConverterBase` (`NormalizeName`/`GetLastWord` via `StringUtilities.EnumerateCharacters`). `HumanizerNameConverter` (Humanizer.Core Singularize/Pluralize, `"all"` uncountable).

### `Helpers/` (1 file)
`StringUtilities.EnumerateCharacters` yields `(string codePoint, UnicodeCategory)` (surrogate-aware).

### `Metadata/` -- Mapping attribute/fluent generation (10 files)
`IMetadataBuilder`, `MetadataSource` enum (None/Attributes/FluentMapping), `AttributeBasedMetadataBuilder` (eager), `FluentMetadataBuilder` (stateful, emits `FluentMappingBuilder` chain in `Complete`). DTOs: `EntityMetadata`, `ColumnMetadata`, `AssociationMetadata` (legacy `Alias`/`Storage` planned obsolete in v4), `FunctionMetadata`, `TableFunctionMetadata`.

`ColumnMetadata.UseGetSqlDecimal` (new public bool) flags a column for the SQL Server decimal-overflow attribute. `AttributeBasedMetadataBuilder.BuildColumnMetadata` adds `GetSqlDecimalAttribute` to the property via `propertyBuilder.AddAttribute` when set. `FluentMetadataBuilder` per-member storage changed from a single attribute expression to `List<ICodeExpression>?` (null still means `.IsNotColumn()`): the column attribute plus optional `GetSqlDecimalAttribute` are each emitted as a separate `.HasAttribute(...)` call on the member chain, and the last-call terminator logic keys on the last attribute of the last member. Association metadata stores a single-element list.

`FluentMetadataBuilder.BuildFunctionMetadata` now branches on `LanguageFeatures.LambdaExpressionConversion`: without it (F#) and for methods with a return type, the lambda is typed `Expression<Func<TReturn, TFunctionsClass>>` with an `ctx` parameter and the call is `builder.HasAttribute<TFunctionsClass>(ctx => ..., attr)` instead of the untyped `HasAttribute(() => ..., attr)`. `BuildDefaultArgs` goes through new `DefaultArgType`: for `Modifiers.SqlTranslated` methods in `OptionTypes` languages, nullable scalar value types become `Nullable<T>` and nullable `string` becomes non-nullable `string` (mirrors `FSharpCodeGenerator.IsOptionType`).

### `ModelGeneration/` -- Legacy T4-compat generation layer (45 files)
Older framework predating `DataModelGenerator` + CodeModel AST. **Not called by `Scaffolder`**, consumed by T4 templates directly. Namespace `LinqToDB.Tools.ModelGeneration`. See [T4-TEMPLATES](../T4-TEMPLATES/INDEX.md).

19 interfaces (`ITree`, `IClassMember`, `ITypeBase`, `IClass`, `ITable`, `IMemberBase`, `IMemberGroup`, `IField`, `IEvent`, `IMethod`, `IProcedure<TTable>`, `IProperty`, `IColumn`, `IForeignKey`, `IEditableObjectProperty`, `INotifyingPropertyProperty`, `IPropertyValidation`, `IModelSource`, `INamespace`, `IAttribute`), enums `AccessModifier`, `AssociationType`.

Concrete generics: `MemberBase`, `MemberGroup<T>`, `Attribute<T>`, `Class<T>`, `Event<T>`, `Field<T>`, `Method<T>`, `ForeignKey<T>` (extends `Property<T>`), `ModelSource<TModel,TNamespace>`, plus `ModelType`, `NameChangedArgs` `(string OldName, string? NewName)`, `Namespace<T>`, `Parameter` (T4-layer SP parameter, distinct from `Schema/Functions/Parameter.cs`), `Property<T>`, `TableContext<TTable,TProcedure>`, `TypeBase`.

`ModelGenerator` (7 files: base + 6 partials), abstract partial `ModelGenerator` + `ModelGenerator<TTable,TProcedure>`:
- `ModelGenerator.cs` -- base, `GenerateModel()`, static `KeyWords` (80) + replaceable delegates.
- `ModelGenerator.DataModel.cs` -- `LoadServerMetadata` + `LoadMetadata`. `LoadServerMetadata` now captures `dataConnection.DataProvider.Name` into a `private protected string? DataProviderName` (used to detect SQL Server).
- `ModelGenerator.LinqToDB.cs` -- `GenerateTypesFromMetadata` main entry. Public property defaults: `GenerateDataOptionsConstructors`=true, `GenerateFindExtensions`=true, `IsCompactColumns`=true, `IsCompactColumnAliases`=true, `GenerateViews`=true, `GenerateProceduresOnTypedContext`=true, `GenerateNameOf`=true, `GenerateTableRegion`=true, `GenerateSchemaAsType`=false, `SchemaNameSuffix`="Schema", `SchemaDataContextTypeName`="DataContext", `PrefixTableMappingWithSchema`=true, `PrefixTableMappingForDefaultSchema`=false, and new `GenerateSqlServerDecimalOverflowProtection`=false (public, T4-layer mirror of the DataModelOptions flag). When on, `IsSqlServerBuilder()` (`DataProviderName` starts with `ProviderName.SqlServer`) and `ShouldUseGetSqlDecimal(column)` (`BuildType()` is `decimal`/`decimal?` and `SqlServerDecimalOverflow.ExceedsClrLimits`) add `using LinqToDB.DataProvider.SqlServer` and a `GetSqlDecimal` attribute to the column. `BuildColumnComparison` replaceable `Func<...>`, `GetConstructors` replaceable factory.
- `ModelGenerator.NotifyPropertyChanged.cs` -- `INotifyPropertyChanged`/`INotifyPropertyChanging`.
- `ModelGenerator.EditableObject.cs` -- `IEditableObject`.
- `ModelGenerator.NotifyDataErrorInfo.cs` -- `INotifyDataErrorInfo`. **WPF `Application.Current.Dispatcher` baked into generated body.**
- `ModelGenerator.Validation.cs` -- DataAnnotations-based validation.

## Key types

| Type | File | Role |
|---|---|---|
| `Scaffolder` | `Scaffold/Scaffolder.cs:18` | Public 3-method orchestrator |
| `ScaffoldOptions` | `Scaffold/Options/ScaffoldOptions.cs:8` | Root options (Default/T4 factories) |
| `DataModelOptions.GenerateSqlServerDecimalOverflowProtection` | `Scaffold/Options/DataModelOptions.cs` | Opt-in `[GetSqlDecimal]` emission for SQL Server decimal columns |
| `SqlServerDecimalOverflow` | `Scaffold/SqlServerDecimalOverflow.cs` | Internal static `ExceedsClrLimits(precision, scale)` shared by loader and T4 generator |
| `ScaffoldInterceptors` | `Scaffold/Customization/ScaffoldInterceptors.cs:19` | Abstract extensibility base |
| `NoOpScaffoldInterceptors` | `Scaffold/Customization/NoOpScaffoldInterceptors.cs` | Internal null-object default |
| `DataModelLoader` | `Scaffold/DataModel/DataModelLoader.cs:18` | Schema -> DataModel (5-part partial) |
| `NameGenerationServices` | `Scaffold/NameGenerationServices.cs` | Static association-name generation |
| `SourceCodeFile` | `Scaffold/SourceCodeFile.cs` | Final output `(FileName, Code)` |
| `DatabaseModel`/`DataContextModel`/`EntityModel`/`SchemaModelBase` | `DataModel/Model/` | DataModel root + containers |
| `TableFunctionModel`/`TupleModel`/`TupleFieldModel` | `DataModel/Model/Functions/` | Function model variants |
| `ISchemaProvider`/`LegacySchemaProvider` | `Schema/` | DB schema contract + adapter |
| `MergedAccessSchemaProvider` | `Schema/MergedAccessSchemaProvider.cs` | OLE DB + ODBC Access merge |
| `AggregateTypeMappingsProvider` | `Schema/AggregateTypeMappingsProvider.cs` | Chained type-mapping fallback |
| `TableLikeObject`/`Table`/`View`/`Column`/`ForeignKey`/`PrimaryKey`/`Identity` | `Schema/Tables/` | Table schema DTOs |
| `CallableObject`/`ScalarFunction`/`TableFunction`/`StoredProcedure`/`AggregateFunction` | `Schema/Functions/` | Function schema DTOs |
| `Result`/`ScalarResult`/`TupleResult`/`VoidResult`/`ResultColumn` | `Schema/Functions/` | Function result descriptors |
| `DatabaseType`/`TypeMapping`/`DatabaseOptions`/`SqlServerDatabaseOptions` | `Schema/Common/`, `Schema/` | Type and DB option DTOs |
| `DataModelGenerator` | `DataModel/DataModelGenerator.cs:20` | DataModel -> CodeModel AST |
| `FileData` | `DataModel/Context/FileData.cs:12` | Per-output-file context: `sealed record(CodeFile File, Dictionary<string, ClassGroup> ClassesPerNamespace)` |
| `IDataModelGenerationContext`/`DataModelGenerationContext`/`NestedSchemaGenerationContext` | `DataModel/Context/` | Generator context interfaces |
| `ICodeElement`/`CodeIdentifier`/`CodeClass`/`CodeMethod`/`CodeProperty`/`CodeFile` | `CodeModel/AST/` | AST node hierarchy |
| `MemberGroup<TMember>` and concrete groups | `CodeModel/AST/Groups/` | Typed member-group wrappers |
| `CodeBuilder`/`TableLayoutBuilder`/`IndentedWriter` | `CodeModel/Builders+CodeGeneration/` | AST factory + emission |
| `CSharpLanguageProvider`/`CSharpCodeGenerator`/`CSharpNameNormalizationVisitor` | `CodeModel/Languages/CSharp/` | C# language services + emitter |
| `ConvertCodeModelVisitor`/`CodeModelVisitor`/`NoopCodeModelVisitor`/`ImportsCollector`/`NameScopesCollector`/`ProviderSpecificStructsEqualityFixer` | `CodeModel/Visitors/` | AST traversal + rewrite |
| `IType` and impls / `TypeParser` / `WellKnownTypes` | `CodeModel/Types/` | Type system |
| `ILanguageProvider` | `CodeModel/Languages/` | Language services |
| `LanguageFeatures` | `CodeModel/Languages/LanguageFeatures.cs` | Flags enum describing language capabilities (`ILanguageProvider.Features`) |
| `FSharpLanguageProvider`/`FSharpCodeGenerator`/`FSharpNameNormalizationVisitor` | `CodeModel/Languages/FSharp/` | F# language services + emitter (records, modules, option types) |
| `NamingServices` | `Naming/NamingServices.cs` | Identifier normalization orchestrator |
| `HumanizerNameConverter`/`NameConverterBase` | `Naming/` | Pluralization via Humanizer.Core |
| `NormalizationOptions` | `Naming/NormalizationOptions.cs` | Per-element normalization config |
| `NameCasing`/`Pluralization`/`NameTransformation` | `Naming/` | Naming enums |
| `IMetadataBuilder`/`AttributeBasedMetadataBuilder`/`FluentMetadataBuilder` | `Metadata/` | Mapping emission strategies |
| `ColumnMetadata` (`UseGetSqlDecimal`) | `Metadata/Model/ColumnMetadata.cs` | Column mapping DTO, carries the decimal-overflow flag |
| `ModelGenerator`/`ModelGenerator<TTable,TProcedure>` | `ModelGeneration/` | Legacy T4-compat generation root |
| `ModelType`/`TypeBase`/`Namespace<T>`/`Property<T>`/`Parameter`/`TableContext<...>`/`NameChangedArgs` | `ModelGeneration/` | Legacy T4-compat concrete types |

## Test projects (scaffold-and-compile harness, tests, F# baselines)

Three test projects live outside `Source/` but are owned by this area. They verify the scaffolder end to end: schema -> generate -> compile -> load -> execute (or render SQL).

### `Tests/Tests.Scaffold.Harness/` (library, 15 `.cs` files)
`linq2db.Tests.Scaffold.Harness`, TFMs `$(ToolTargetFrameworks)` (single `$(LatestTargetFramework)` under `-c Testing`). References `LinqToDB`, `LinqToDB.Scaffold`, `LinqToDB.FSharp`, `LinqToDB.Tools`, plus `Microsoft.CodeAnalysis.CSharp`, `FSharp.Compiler.Service`, `FSharp.Core`, `Microsoft.Data.Sqlite`, NUnit, Shouldly.

- **Pipeline.** `ScaffoldHarness` (`Tests/Tests.Scaffold.Harness/ScaffoldHarness.cs`): `Build(name, language, profile, schema, configure?, interceptors?, typeMappings?, allowedWarnings?)` = `Generator.Generate` then `Compile`. `TryCompile` returns a `CompileResult` without failing, `Compile` does `Assert.Fail(result.Report())` on any error or non-allowed warning. `GetOrBuild(key, build)` caches a model per process in a `ConcurrentDictionary<string, Lazy<ScaffoldedModel>>` for tests that run in parallel over several contexts.
- **Generator.** `Generator.Generate` (`Generator.cs`) starts from `ScaffoldOptions.Default()`, sets `ContextClassName = "TestDataContext"` and `Namespace = "Gen." + ToIdentifier(name)`, applies the `configure` callback, then runs the three public `Scaffolder` phases: `LoadDataModel(schema, typeMappings.WithParser(languageProvider.TypeParser))`, `GenerateCodeModel(sqlBuilder, dataModel, MetadataBuilders.GetMetadataBuilder(...), new ProviderSpecificStructsEqualityFixer(...))`, `GenerateSourceCode`. The `Scaffolder` gets a `RecordingInterceptors` wrapper. Returns `GeneratedSource(Name, Language, Profile, Options, Schema, Files)` where `Options` is the post-`ApplyLanguageFeatures` copy. `ScaffoldLanguage` enum = `CSharp`/`FSharp` (maps to `LanguageProviders.CSharp`/`FSharp`). `name` must be unique per compiled model (namespace and assembly name derive from it).
- **Input schema.** `TestSchema` (`TestSchema.cs`) implements `ISchemaProvider` over in-memory lists (`Tables`, `Views`, `ForeignKeys`, `Procedures`, `TableFunctions`, `ScalarFunctions`, `AggregateFunctions`, `DefaultSchemas`) with builders `Col`/`Param`/`ResultCol`/`AddTable`/`AddView`/`AddForeignKey` (ordinals auto-assigned). `TestTypeMappings` (`ITypeMappingProvider`) maps database type names (int, bigint, text, nvarchar, decimal, bit, uuid, blob, ...) to CLR types via the language `ITypeParser`, so provider-specific types (`NpgsqlTypes.*`, `Microsoft.SqlServer.Types.*`) are referenced by full name with no assembly reference. `RecordingInterceptors` (internal) delegates to a test `ScaffoldInterceptors` and records the tables/views/foreign keys that survive interception, so smoke creates the database the model was actually generated from (`ToSchema`).
- **`ProviderProfile`** (`ProviderProfile.cs`): static `SQLite` (Microsoft provider, schema `main`), `SqlServer` (v2022, `SqlServerDatabaseOptions.Instance`, `dbo`, maps hierarchyid/geography/geometry), `PostgreSQL` (v15, `public`, maps interval/inet/point/polygon). Carries `DataProvider`, `DatabaseOptions`, `DefaultSchema`, a dummy connection string and `CreateOfflineOptions()` (never opened: `ToSqlQuery()` needs no connection), `CreateSchema()`, `CreateTypeMappings()`. SQL Server and PostgreSQL are generation-only (no database).
- **Compilers.** `CSharpCompiler` (Roslyn, in-memory emit, `warningLevel: 9999`, CS1701/CS1702 suppressed, nullable context from emitted `#nullable` directives) compiles every source with each version in `GeneratedCodeVersions(nullable)` = floor (`CSharp8` if NRT else `CSharp7_3`) then `Latest`. Only the first version emits the assembly, the others only add diagnostics. `FSharpCompiler` (`FSharp.Compiler.Service`, `FSharpChecker.Compile` reached by reflection because all `Create` parameters are `FSharpOption`) writes sources to `scaffold-harness/<assembly>/` under the NUnit work dir, compiles with `--langversion` `9.0` then `latest`, `--checknulls+` or `-` per the `nullable` flag, `--targetprofile:netcore --noframework`, under a global `Lock` (concurrent compiles unsupported), then deletes the directory. `HostReferences` supplies `TRUSTED_PLATFORM_ASSEMBLIES` as the reference set, so generated code compiles against exactly the assemblies it runs with. `CompileResult` treats any error and any warning not in `allowedWarnings` as a failure, `Report()` prints diagnostics plus a numbered source listing, `FailedWith(ids)` renders the stable first line `Compilation failed (ID, ...):` used by `[ActiveIssue]` pins.
- **Loaded model.** `ScaffoldedModel` wraps the loaded assembly: `ContextType`, `FindType`/`GetType` (nested included, ambiguity throws), `PrepareOptions` (adds `UseFSharp()` for F#), `CreateContext` (typed `DataOptions<TContext>` ctor first, then plain `DataOptions`), `GetTables` (`ITable<T>` properties incl. one level of schema-context properties), `GetStaticMethods`/`GetMethod`.
- **`ModelSmoke`** (`ModelSmoke.cs`, the behavioural check, same code for C# and F#): `Run(model, options)` creates tables in SQLite from the *schema* (not the model), inserts `RowCount = 3` deterministic rows per table (row 1 holds NULL in nullable columns, values are distinct per column and table except bool, via an FNV-1a table slot), links foreign keys (`LinkForeignKeys`: injective when the FK is the source PK, shared target otherwise), reads rows back and compares keys, invokes every generated `Find`/`FindAsync`/`FindQuery` method on the last row (`FindMethods`, `InvokeFind`), then structurally checks that every schema foreign key is followed by exactly one forward association and at most one backreference, and that each association loads exactly the rows its keys relate (`LoadWith`). Handles F# records (`FSharpValue.MakeRecord`) and `FSharpOption<>`. Returns `Report(Tables, Rows, FindMethods, Associations)`. `Failure(model, options)` is the negative form: runs smoke in an `IsolatedContext` and returns the failure message, failing the caller if smoke passes. Not detected: wrong schema name, dropped nullable column, lost identity flag.
- **`SqlShape`** (`SqlShape.cs`): offline SQL checks via `ToSqlQuery().Sql` over generated model queries, with expression builders `SelectCall` (scalar function in projection) and `GroupAggregate` (aggregate over `GroupBy(e => 1)`), unwrapping `FSharpOption<>` arguments.
- **Support.** `SqliteTestDb` (private in-memory `SqliteConnection`, optional attached `:memory:` databases emulating schemas, `Options` uses the connection without owning it). `ActiveIssueAttribute` (harness-local copy of the repo policy for projects without provider infrastructure): the test must fail in the declared way (`ErrorType`/`ErrorMessage`, optional `Arguments` such as `FSharp,C1` to target test cases) which yields `Inconclusive`, passing yields `Failure` (remove the attribute), a different failure yields `Failure`.

### `Tests/Tests.Scaffold/` (NUnit exe, 11 `.cs` files)
`linq2db.Tests.Scaffold`, `$(LatestTargetFramework)`, `EnableNUnitRunner` (Microsoft.Testing.Platform with TRX, HangDump and Retry extensions). References the harness plus `Microsoft.Data.SqlClient`, `System.Data.SqlClient`, `Npgsql` and the dotMorten `Microsoft.SqlServer.Types` redist DLL (type resolution for generated SQL Server and PostgreSQL code). Almost every test is parameterized over `[Values] ScaffoldLanguage`, so C# and F# output are verified together.

| Fixture | Covers |
|---|---|
| `HarnessSelfTests` | The harness itself: C#/F# compile errors and warnings fail unless allowed, both F# language versions are checked (`9.0` floor, `latest`), `[ActiveIssue]` outcome policy and compile-failure pins (`CompileResult.FailedWith`), `GeneratedModelLoads`, and negative `ModelSmoke.Failure` cases via `SmokeMutation` interceptors or text-patched generated source (association on wrong column or other FK, missing association, reversed self-reference, one-to-one over non-unique FK, column not in schema, `Find` with dropped predicate or swapped composite keys) |
| `AssociationTests` | One-to-many, nullable FK, one-to-one, self-reference, two FKs to one table (4 associations), composite FK, cross-schema FK (attached db `s2`, qualifier rendered once), `AssociationCollectionAsArray` / `AssociationCollectionType` |
| `AssociationTests` (pin) | `PrimaryKeyIsForeignKeyAssociationName`: PK that is also FK, constraint-name suffix (`...fkey`) must not leak into association property names; `[ActiveIssue(4695)]`. [#4695](https://github.com/linq2db/linq2db/issues/4695) |
| `FindMethodTests` | Each of the 12 `FindTypes` flags yields exactly one method with the expected shape that finds its row, and `OrderFindParametersByColumnOrdinal` ordering of composite-key parameters |
| `IdentifierTests` | Round trip of awkward names (C#/F# keywords, spaces, leading digit, non-ASCII, column named as entity / `Empty` / context), keyword schema, two tables normalizing to one name, view named `Table`. Pins: [#6486](https://github.com/linq2db/linq2db/issues/6486) (all-lowercase class name raises `CS8981`, C#), [#4831](https://github.com/linq2db/linq2db/issues/4831) (view named `Table`, C# `CS0246`) |
| `InterceptorTests` | Every `ScaffoldInterceptors` hook against a control model built without it: `GetTables` / `GetViews` / `GetForeignKeys` / `GetTypeMapping`, `PreprocessEntity` / `PreprocessAssociation` (rename, attribute, cardinality), `AfterSourceCodeGenerated` final names after conflict resolution, procedure/table/scalar/aggregate function filtering and renaming on the SQL Server profile. Pin: [#6519](https://github.com/linq2db/linq2db/issues/6519) (Guid option over blob-stored Guid, F#) |
| `InterceptorTests` (pin) | `CustomAttributeNameConflictWithGeneratedDataType`: custom `RequiredAttribute` added via interceptor with `GenerateDataType` must compile; `[ActiveIssue(4384)]` (DataAnnotations import makes `DataType` ambiguous, CS0104). [#4384](https://github.com/linq2db/linq2db/issues/4384) |
| `MetadataTests` | `MetadataSource.FluentMapping` and `Attributes` produce identical `EntityDescriptor` (name, pk, identity, nullability, type, length, precision, scale), column-name mapping executes |
| `MultiSchemaTests` | Same table name in two schemas (`GenerateSchemaAsType` on/off, `IncludeDatabaseName`), `SchemaMap`, F# module per schema (abstract sealed class, `TableAttribute.Database`), schema-qualified SQL on SQL Server and PostgreSQL offline |
| `NullabilityTests` | NRT on/off round trip: C# `NullabilityInfoContext` states, `int?`, F# `FSharpOption<>`. Zero compiler warnings enforced (CS86xx, FS3261) |
| `OptionMatrixTests` | Six option combinations (C1..C6: NRT x metadata Attributes/Fluent/None x all-find-methods x `GenerateIEquatable` x schema-as-type) for both languages, checks `IEquatable<>`, F# `CustomEquality`, 3 tables, 2 associations, find-method counts (3x2 or 3x12), C# value equality |
| `ProviderCallableTests` | Procedures and functions without execution: parameter directions (out/ref in C#, byref in F#), `MapProcedureResultToEntity`, schema-error handling (`CS1029` in C#, no error directive in F#), `SkipProceduresWithSchemaErrors`, sync/async generation flags, function-call SQL for SQL Server and PostgreSQL via `SqlShape`, tuple-returning scalar function, SQLite UDF `twice` executed. SQL Server and PostgreSQL execution is covered elsewhere (`Tests/Linq/Scaffold/ScaffoldExecutionTests`, per the fixture comment) |
| `ProviderCallableTests` (pin) | `AsyncProcedureOmitsOutputParametersFromSignature`: procedure with input `p1` / output `v1` on PostgreSQL profile, async signature must omit output params; `[ActiveIssue(4718)]`. [#4718](https://github.com/linq2db/linq2db/issues/4718) |
| `ProviderTypeTests` | SQL Server provider types (`SqlInt32` ... `SqlXml`, hierarchyid, geography, geometry) and PostgreSQL types (`NpgsqlInterval`, `NpgsqlInet`, `NpgsqlPoint`, `NpgsqlPolygon`) in generated properties, offline SQL. Pin: [#3749](https://github.com/linq2db/linq2db/issues/3749) (`Identity.Sequence` not emitted as `SequenceName`) |
| `ProviderTypeTests` (pin) | `VectorColumnDimensionSurvivesDefaultScaffold`: SQL Server `vector(n)` columns must keep dimension in `Length` or `DbType` with default options (no `GenerateLength`), else CreateTable emits `VECTOR(0, float32)`; `[ActiveIssue(6447)]`. [#6447](https://github.com/linq2db/linq2db/issues/6447) |

### `Tests/FSharp.Scaffold/` (checked-in F# golden output, compile-only gate)
Eight generated `TestDataDB.fs` baselines plus two `.fsproj` and `generate.ps1`. Regression gate for the CLI scaffolder F# output ([#1553](https://github.com/linq2db/linq2db/issues/1553)): CI only compiles the committed files, it never runs the generator.
- **Production.** `generate.ps1` builds `Source/LinqToDB.CLI` (net10.0, `-c Release`), resolves connection strings by name (`PostgreSQL.16`, `SqlServer.2022`) from `UserDataProviders.json` then `DataProviders.json` (`LocalConnectionStrings`, `CommonConnectionStrings`), uses the on-disk `Data/TestData.sqlite` for SQLite, and runs `dotnet-linq2db scaffold --target-language f# -n Tests.FSharp.Scaffold.<Sub> --context-name TestDataDB` with shared options (equatable entities, all object kinds, all 12 find-method flavours, include datatype/db-type/length/precision/scale, `--load-sproc-schema`, `--add-db-type-to-procedures`, `--prefer-provider-types`). Each provider (SQLite, PostgreSQL, SQLServer with `--mssql-enable-return-value-parameter`) is scaffolded twice: `--nrt true` into `<Provider>/` and `--nrt false` into `NoNrt/<Provider>/`. Two fluent variants (`--metadata fluent`): `SQLiteFluent` and `SqlServerFluent`. Requires the provider Docker containers. After any F# generator change rerun it and commit the diff.
- **Projects.** `Tests.FSharp.Scaffold.fsproj` (`LangVersion` 9, `Nullable` enable, compiles `SQLite`, `SQLiteFluent`, `PostgreSQL`, `SqlServer`, `SqlServerFluent`) and `Tests.FSharp.Scaffold.NoNrt.fsproj` (`Nullable` disable, compiles `NoNrt/SQLite`, `NoNrt/PostgreSQL`, `NoNrt/SqlServer`). Both reference `LinqToDB`, `LinqToDB.FSharp`, `LinqToDB.Tools` (`ComparerBuilder` for equatable entities), `FSharp.Core`, `Npgsql`, `Microsoft.SqlServer.Types` (provider CLR types from `--prefer-provider-types`). One namespace per file (`namespace rec Tests.FSharp.Scaffold[.NoNrt].<Provider>`) so the `TestDataDB` contexts do not collide.
- **What the baselines show** (heads of the `.fs` files read, not the full generated bodies). `TestDataDB (options : DataOptions<TestDataDB>)` inherits `DataConnection`, tables as `member this.X = this.GetTable<T>()`, SQLite entities as F# records with `[<Table>]`, `[<CustomEquality ; NoComparison>]` and per-field `[<Column(...)>]` (nullable columns as `option`), per-schema `<Schema>Schema.DataContext(this)` accessors (SQL Server, PostgreSQL), nullness-clean `| null` forms under NRT (`(obj | null)[]` in the PostgreSQL tuple converter versus `obj[]` in `NoNrt`, `Unchecked.nonNull` only in NRT output). Fluent variants emit `FluentMappingBuilder` chains in `static do` with a `static let _ContextSchema` and `MappingSchema.CombineSchemas` in the base call. These exercise the F# paths documented under `CodeModel/Languages/FSharp/` and `DataModel/` language-dependent generation.

## Files (Tier 1 / Tier 2)

**Tier 1 (14 files -- read in full):** Scaffolder.cs, ScaffoldInterceptors.cs, ScaffoldOptions.cs, SchemaOptions.cs, DataModelOptions.cs (sampled), DataModelLoader.cs, DatabaseModel.cs, EntityModel.cs, DataModelGenerator.cs, ISchemaProvider.cs, LegacySchemaProvider.cs, ICodeElement.cs, CodeElementType.cs, ILanguageProvider.cs.

**Tier 2 (298 / 298 -- 100%):** All files read across batches 1-5, plus the new `Scaffold/SqlServerDecimalOverflow.cs` (delta), the four files added in the 2026-12-06 delta (`LanguageFeatures.cs`, `FSharpCodeGenerator.cs`, `FSharpLanguageProvider.cs`, `FSharpNameNormalizationVisitor.cs`), and the 26 `.cs` files of the scaffold test projects (`Tests/Tests.Scaffold.Harness/` 15, `Tests/Tests.Scaffold/` 11) added in the 2026-12-06 coverage-fill. See Coverage block and `## Test projects`.

## Inbound / outbound dependencies

**Consumers (inbound):**
- [CLI](../CLI/INDEX.md) -- `ScaffoldCommand` constructs `Scaffolder` -> 3-method pipeline.
- [LINQPAD](../LINQPAD/INDEX.md) -- `DynamicSchemaGenerator` constructs `Scaffolder`, `ModelProviderInterceptor` implements `ScaffoldInterceptors`, `DataModelAugmentor` implements `ConvertCodeModelVisitor`.
- T4 templates -- use `ModelGeneration/` layer (legacy, separate from `Scaffolder`).

**Dependencies (outbound):**
- [METADATA / CORE](../METADATA/INDEX.md) -- `LegacySchemaProvider` calls legacy `IDataProvider.GetSchemaProvider().GetSchema()`.
- [SQL-PROVIDER](../SQL-PROVIDER/INDEX.md) -- `Scaffolder.GenerateCodeModel` and `DataModelGenerator` accept `ISqlBuilder` for full function-name generation. `WellKnownTypes` now references `LinqToDB.DataProvider.SqlServer.GetSqlDecimalAttribute` (core SQL Server provider).
- [METADATA attributes](../METADATA/INDEX.md) -- `AttributeBasedMetadataBuilder`/`FluentMetadataBuilder` emit attributes / fluent calls.
- `LinqToDB.Tools` (ProjectReference, `PrivateAssets="contentfiles;build"`), `Humanizer.Core` (PackageReference), `System.Windows` (WPF) for `ModelGenerator.NotifyDataErrorInfo.cs` generated body.

## Known issues / debt

- **VB.NET not implemented** (`LanguageProviders.cs`, TODO). F# support landed (issue #1553): `LanguageProviders.FSharp` / `FSharpLanguageProvider`, `Features = RecordEntities | OptionTypes`; `CSharpLanguageProvider` is the other `ILanguageProvider`. Generated F# code requires the consuming app to call `DataOptions.UseFSharp()` (linq2db.FSharp). F# limits: namespace is mandatory, no `BaseEntityClass`, no association extension methods, no class-per-file, no partial types/methods, single (typed-options) constructor. F# option handling in procedure parameters/results is generated inline rather than via mapping infrastructure (TODO, issue #6443).
- **Logger not yet wired.** `DataModelLoader.MapType:215` and `LegacySchemaProvider.ParseColumn` fall back to `Console.Error.WriteLine`.
- **PostgreSQL legacy API bug workaround** in `LegacySchemaProvider.ParseSchema:94`.
- **SQL Server `@return` is a result, not a parameter** (`LegacySchemaProvider.ParseCallable`, delta): generated stored-procedure wrappers for void SQL Server procedures now return the `RETURN` code via a `ScalarResult` rather than exposing an output parameter. Affects scaffold output shape when `EnableSqlServerReturnValue` is on.
- **MySQL schema type-conflict swallowed** in `LegacySchemaProvider.RegisterType`.
- **`ModelGeneration/` legacy layer retained.** 45 files not wired through `Scaffolder`. `NotifyDataErrorInfo.cs` has WPF dependency baked into generated body.
- **`ISchemaProvider` lacks async overloads** (`ISchemaProvider.cs:6`).
- **`CodeNameOf` argument type not constrained** (`CodeNameOf.cs:13`).
- **`CodeBinary` type inference incomplete** for `Add` (returns left operand type).
- **Inline comment generation unimplemented** in `CSharpCodeGenerator.Visit(CodeComment)`.
- **Dead fields in `CSharpCodeGenerator`** (`_knownTypes`, `_currentImports`) pragma-disabled.
- **`CSharpNameNormalizationVisitor` missing type-parameter-count overload check** (`Visit(CodeMethod):94`).
- **`AssociationMetadata.Alias`/`Storage`** retained for legacy T4 compat, planned obsolete in v4.
- **`Sequence` load not implemented** in schema API.
- **Multi-result stored procedures not supported** -- `DataModelLoader.BuildStoredProcedure` throws `NotImplementedException` for `ResultSets.Count > 1`.
- **`ResultKind.Dynamic`** commented out -- not yet supported.
- **`MergedAccessSchemaProvider.GetProcedures`** has commented-out `|| safeSchemaOnly` (line 53).
- **`BuildFindExtension` duplicate sort block** (`DataModelGenerator.Entities.cs:289`, DI-0783): the `OrderFindParametersByColumnOrdinal` ordinal-sort is applied twice with no intervening by-name path executed, the second `OrderBy` is a no-op residue from an earlier two-sort design.
- **`NormalizeStringName` kept without `[Obsolete]`** (`ModelGenerator.LinqToDB.cs:179`, DI-0784): public method explicitly annotated `// unused: left for backward API compatibility`.
- **Decimal-overflow protection is opt-in and SQL Server only.** `GetSqlDecimal` reduces scale on read (can round least-significant digits) and values above `decimal.MaxValue` still throw. Off by default and off in `ScaffoldOptions.T4()`.

## See also

- [CLI INDEX.md](../CLI/INDEX.md) -- `ScaffoldCommand` usage of this library
- [LINQPAD INDEX.md](../LINQPAD/INDEX.md) -- dynamic driver usage
- [METADATA INDEX.md](../METADATA/INDEX.md) -- `ISchemaProvider` (core-side), `DatabaseSchema` DTOs
- [SQL-PROVIDER INDEX.md](../SQL-PROVIDER/INDEX.md) -- `ISqlBuilder` consumed by `DataModelGenerator`
- [T4-TEMPLATES INDEX.md](../T4-TEMPLATES/INDEX.md) -- T4 templates using `ModelGeneration/` layer

<details><summary>Coverage</summary>

- Tier 1 (visited / total): 14 / 14
- Tier 2 (visited / total): 298 / 298 (100%)

Read across batches 1-5: full `Source/LinqToDB.Scaffold/` source tree -- Scaffold/* + Schema/* + DataModel/* + CodeModel/* + Naming/* + Helpers/* + Metadata/* + ModelGeneration/* (legacy T4-compat layer).

- Tier 3 (skipped, logged): 0

Read (this run -- delta):
- `DataModel/Context/FileData.cs` -- confirmed `sealed record(CodeFile File, Dictionary<string, ClassGroup> ClassesPerNamespace)`; added field-level detail to `## DataModel / Context` and `## Key types`.
- `DataModel/DataModelGenerator.Entities.cs` -- entity-generation partial; documented `BuildEntities`/`BuildEntity`/`BuildEntityIEquatable`/`BuildEntityContextProperty`/`BuildFindExtensions`/`BuildFindExtension` in new `#### DataModel / Entity generation` subsection; flagged duplicate-sort debt (DI-0783).
- `ModelGeneration/ModelGenerator.LinqToDB.cs` -- `GenerateTypesFromMetadata` main entry; added public property default values; flagged `NormalizeStringName` dead-code (DI-0784).
- `PublicAPI/PublicAPI.Shipped.txt` -- release-promotion churn (>256 KB); not read in full. No structural changes to INDEX.md body warranted.

Read (this run -- delta):
- `CodeModel/Types/WellKnownTypes.cs` -- added `System.Decimal` and `LinqToDB.DataProvider.SqlServer.GetSqlDecimalAttribute` descriptors.
- `DataModel/DataModelGenerator.Entities.cs` -- `BuildFindExtension` guard switched to `HasFlag`, no behavior change.
- `LinqToDB.Scaffold.csproj` -- `LinqToDB.Tools` ProjectReference gained `PrivateAssets="contentfiles;build"`.
- `Metadata/AttributeBasedMetadataBuilder.cs` -- adds `GetSqlDecimalAttribute` when `UseGetSqlDecimal`.
- `Metadata/FluentMetadataBuilder.cs` -- member map now holds attribute lists, emits multiple `.HasAttribute` calls.
- `Metadata/Model/ColumnMetadata.cs` -- new `UseGetSqlDecimal` property.
- `ModelGeneration/ModelGenerator.DataModel.cs` -- new `DataProviderName` captured in `LoadServerMetadata`.
- `ModelGeneration/ModelGenerator.LinqToDB.cs` -- new `GenerateSqlServerDecimalOverflowProtection`, `IsSqlServerBuilder`, `ShouldUseGetSqlDecimal` column handling.
- `PublicAPI/PublicAPI.Shipped.txt` -- +10 lines: `UseGetSqlDecimal`, `GenerateSqlServerDecimalOverflowProtection` (two), `WellKnownTypes` additions.
- `Scaffold/DataModel/DataModelLoader.Entities.cs` -- `ShouldUseGetSqlDecimal` sets `ColumnMetadata.UseGetSqlDecimal`.
- `Scaffold/Options/DataModelOptions.cs` -- new `GenerateSqlServerDecimalOverflowProtection` option, rest is doc typo fixes (compability to compatibility).
- `Scaffold/Options/ScaffoldOptions.cs` -- T4 preset sets the new option to `false`.
- `Scaffold/SqlServerDecimalOverflow.cs` (new) -- `ExceedsClrLimits` shared boundary (precision >= 29 or scale > 28).
- `Schema/LegacySchemaProvider.cs` -- `ParseCallable` guard conditions simplified, logic-neutral.

Read (this run -- delta):
- `Schema/LegacySchemaProvider.cs` -- SQL Server `RETURN` value handling changed: `@return` output `Parameter` replaced by `ScalarResult("@return", INT, false)` when the procedure result is `VoidResult`.

Read (this run -- delta):
- `CodeModel/Languages/FSharp/FSharpCodeGenerator.cs` (new, ~2080 lines) -- F# emitter; documented in new `### CodeModel/Languages/FSharp/` section (keywords, records/modules, `IsOptionType`).
- `CodeModel/Languages/FSharp/FSharpLanguageProvider.cs` (new) -- F# provider, aliases, `Features = RecordEntities | OptionTypes`.
- `CodeModel/Languages/FSharp/FSharpNameNormalizationVisitor.cs` (new) -- F# identifier normalization / conflict resolution.
- `CodeModel/Languages/LanguageFeatures.cs` (new) -- 16-flag `[Flags]` enum.
- `CodeModel/Languages/ILanguageProvider.cs` -- new `Features` property.
- `CodeModel/Languages/LanguageProviders.cs` -- new `FSharp` property, VB.NET TODO only (stale F# TODO removed; F# debt bullet corrected in place).
- `CodeModel/Languages/CSharp/CSharpLanguageProvider.cs` -- `_features` const + `Features`.
- `CodeModel/Languages/CSharp/CSharpCodeGenerator.cs` -- `Visit(CodeClass)` throws for `Record` / `Module` modifiers.
- `CodeModel/AST/Basics/Modifiers.cs` -- new `Record`, `Module`, `SqlTranslated`.
- `CodeModel/Visitors/ImportsCollector.cs` -- lambda target type import when no `ImplicitDelegateConversion`.
- `DataModel/DataModelGenerator.cs`, `.DataContext.cs`, `.Entities.cs`, `.Schemas.cs`, `.Functions.Procedures.cs`, `.Functions.Aggregate.cs`, `.Functions.Scalar.cs`, `.Functions.Table.cs` -- feature-driven code shapes (computed schema properties, `SuppressNull`, record entities, module wrappers, explicit `QueryProc<T>`, option conversions, `SqlTranslated` tagging); see `#### DataModel / language-dependent generation`.
- `Scaffold/Scaffolder.cs` -- `ApplyLanguageFeatures` option reset in constructor, new `NotSupportedException` for `BaseEntityClass` on record languages.
- `Scaffold/DataModel/DataModelLoader.cs`, `.DataContext.cs`, `.Functions.cs` -- `PartialModifier` helper replaces hard-coded `Modifiers.Partial`.
- `Metadata/FluentMetadataBuilder.cs` -- typed `HasAttribute<TContext>` lambda for F#, `DefaultArgType`.
- `Schema/LegacySchemaProvider.cs` -- `_isAccessLibRed` in Access system-table skip.
- `ModelGeneration/ModelGenerator.DataModel.cs` -- `char.ToLower/ToUpper` -> `...Invariant` in `ToValidNameDefault` / `NormalizeFragment` (culture-neutral, behavior change only under non-invariant cultures).
- `ModelGeneration/IClassMember.cs` -- empty-body interface -> `;` form, no behavior change.
- 5 files under `CodeModel/AST/` (`ILValue.cs`, `ITopLevelElement.cs`, `CodeNameOf.cs`, `CodeVariable.cs`, `Groups/IGroupElement.cs`), `DataModel/DataModelConstants.cs`, `DataModel/Context/CodeGenerationExtensions.cs`, `DataModel/Context/DataModelGenerationContext.cs` -- XML-doc / comment tweaks only (`<c>this</c>` -> `<see langword="this"/>` etc.), no behavior change.
- `LinqToDB.Scaffold.csproj` -- `PackageValidationBaselineFrameworkToIgnore` for `net8.0;net9.0`.
- `CompatibilitySuppressions.xml` -- regenerated: `CP0006` for `ILanguageProvider.Features` added per TFM, net8.0/net9.0 entries dropped, netstandard2.0 added (generated file, not hand-edited).
- `PublicAPI/PublicAPI.Unshipped.txt` -- +23 lines: `ILanguageProvider.Features`, `LanguageFeatures` members, `Modifiers.Record/Module/SqlTranslated`, `LanguageProviders.FSharp`.
- `PublicAPI/net8.0/PublicAPI.Shipped.txt` -> `PublicAPI/net11.0/PublicAPI.Shipped.txt` (R100), `EntityFrameworkCore/PublicAPI/net8.0/PublicAPI.Unshipped.txt` -> `Scaffold/PublicAPI/net11.0/PublicAPI.Unshipped.txt` (R100), deleted `PublicAPI/net8.0/PublicAPI.Unshipped.txt`, `PublicAPI/net9.0/PublicAPI.Shipped.txt`, `PublicAPI/net9.0/PublicAPI.Unshipped.txt` -- TFM-folder reshuffle, no content change (not read in full).

Read (this run -- coverage-fill, scaffold test projects newly owned by SCAFFOLD; Tier 2 = the 26 `.cs` files, counted in 298 / 298):
- `Tests/Tests.Scaffold.Harness/`: `ActiveIssueAttribute.cs`, `CSharpCompiler.cs`, `CompileResult.cs`, `FSharpCompiler.cs`, `Generator.cs`, `HostReferences.cs`, `ModelSmoke.cs`, `ProviderProfile.cs`, `RecordingInterceptors.cs`, `ScaffoldHarness.cs`, `ScaffoldedModel.cs`, `SqlShape.cs`, `SqliteTestDb.cs`, `TestSchema.cs`, `TestTypeMappings.cs` -- all read in full, documented in `## Test projects`.
- `Tests/Tests.Scaffold/`: `AssociationTests.cs`, `FindMethodTests.cs`, `HarnessSelfTests.cs`, `IdentifierTests.cs`, `InterceptorTests.cs`, `MetadataTests.cs`, `MultiSchemaTests.cs`, `NullabilityTests.cs`, `OptionMatrixTests.cs`, `ProviderCallableTests.cs`, `ProviderTypeTests.cs` -- all read in full, one table row each.
- Supporting files (not in the Tier-2 ratio, read as Tier-3/supporting): `Tests/Tests.Scaffold.Harness/Tests.Scaffold.Harness.csproj`, `Tests/Tests.Scaffold/Tests.Scaffold.csproj`, `Tests/FSharp.Scaffold/Tests.FSharp.Scaffold.fsproj`, `Tests/FSharp.Scaffold/Tests.FSharp.Scaffold.NoNrt.fsproj`, `Tests/FSharp.Scaffold/generate.ps1` (full), and the eight generated baselines `Tests/FSharp.Scaffold/{SQLite,SQLiteFluent,PostgreSQL,SqlServer,SqlServerFluent}/TestDataDB.fs` and `Tests/FSharp.Scaffold/NoNrt/{SQLite,PostgreSQL,SqlServer}/TestDataDB.fs` (first 40-60 lines each: header, opens, context type, start of entities. Generated golden output, bodies not read line by line).

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `Source/LinqToDB.Scaffold/CodeModel/Types/Parser/TypeParser.cs` (M) -- static `_typeCache` Dictionary -> ConcurrentDictionary (thread safety)
- `Tests/Tests.Scaffold/AssociationTests.cs` (M) -- new gated test for FK-suffix leak into association names (#4695)
- `Tests/Tests.Scaffold/InterceptorTests.cs` (M) -- new gated test for DataType ambiguity with custom attribute (#4384)
- `Tests/Tests.Scaffold/ProviderCallableTests.cs` (M) -- new gated test for async procedure output params (#4718)
- `Tests/Tests.Scaffold/ProviderTypeTests.cs` (M) -- new gated test for vector dimension loss (#6447)

</details>
