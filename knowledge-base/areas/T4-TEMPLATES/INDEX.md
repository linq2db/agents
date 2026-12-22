---
area: T4-TEMPLATES
kind: area-index
sources: [code]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
coverage_tier_1: 4/4
coverage_tier_2: 11/11
---

# T4-TEMPLATES

Design-time T4 scaffold templates shipped to NuGet consumers via the `linq2db.t4models` package (`NuGet/t4models/linq2db.t4models.csproj`). These files are `.ttinclude` fragments — they have no standalone entry point. A consumer creates a `.tt` file in their project that includes the relevant provider-specific root include (e.g., `LinqToDB.SqlServer.ttinclude` from `NuGet/SqlServer/`), which in turn chains into this folder's generic includes. At T4-host execution time (Visual Studio or Rider), the template runs synchronously and emits a `.generated.cs` file into the project tree.

This is the **legacy** scaffold path. The modern alternative is the `dotnet linq2db scaffold` CLI (see [SCAFFOLD area](../SCAFFOLD/INDEX.md)).

## Subsystems

### Core chain (required)

| File | Role |
|---|---|
| `LinqToDB.Tools.ttinclude` | Bottom layer. Loads `linq2db.dll`, `linq2db.Scaffold.dll`, and `Microsoft.Bcl.AsyncInterfaces.dll` into the T4 AppDomain via `<#@ assembly #>` directives; supplies `GetProviderToolsPath` and `LoadAssembly` helpers for provider-specific includes that need extra native DLLs (e.g., MySqlConnector). Handles assembly-resolve fallback for version mismatches (`AppDomain.CurrentDomain.AssemblyResolve`). |
| `T4Model.ttinclude` | Abstract model framework. Includes `LinqToDB.Tools.ttinclude`; imports `LinqToDB.Tools.ModelGeneration`; instantiates `ModelGenerator<Table,Procedure>` backed by a `ModelSource`. Defines the concrete partial classes (`Class`, `Property`, `Field`, `Event`, `Method`, `Attribute`, `Table`, `ForeignKey`, `Procedure`, `Namespace`) that the T4 host compiles into the transformation class. Exposes `GenerateModel()`, `BeforeGenerateModel`, `WriteProperty`, `WriteField`, `WriteEvent`, `WriteAttribute`, `SetPropertyValueAction`. |
| `DataModel.ttinclude` | Database-specific model surface. Includes `T4Model.ttinclude`; imports `LinqToDB.SchemaProvider`. Wraps `ModelGenerator` properties with C#-property surface for `NamespaceName`, `DataContextName`, `BaseDataContextClass`, `EnforceModelNullability`, pluralization flags, normalization hooks (`ToValidName`, `ConvertToCompilable`, `NormalizeName`), schema-load options (`GetSchemaOptions`), `LoadServerMetadata`, `LoadMetadata`, `GetTable`, `GetColumn`, `GetFK`, `GetProcedure`. Defines the `Column` partial extending `Property` and `IColumn`. |
| `LinqToDB.ttinclude` | Top-level entry for most provider includes. Includes `DataModel.ttinclude`; sets `BaseDataContextClass` default to `"LinqToDB.Data.DataConnection"`; hooks `BeforeGenerateModel` to call `GenerateTypesFromMetadata()`. Exposes generation flags (`GenerateDataOptionsConstructors`, `GenerateFindExtensions`, `GenerateSchemaAsType`, `GenerateViews`, `GenerateDbTypes`, `IsCompactColumns`, `GenerateSqlServerDecimalOverflowProtection`, etc.) and provider-specific callbacks (`GenerateProviderSpecificTable`, `GenerateProcedureDbType`). |

### Optional add-ons

These are included by consumers on demand after including a provider root:

| File | Attach point | Role |
|---|---|---|
| `NotifyPropertyChanged.ttinclude` | `T4Model.ttinclude` | Hooks `BeforeGenerateModel`; calls `ModelGenerator.NotifyPropertyChangedImplementation<…>()`. Adds `IsNotifying` / `Dependents` to `Property` via `INotifyingPropertyProperty`. Exposes `ImplementNotifyPropertyChanging`, `SkipNotifyPropertyChangedImplementation`. |
| `ObsoleteAttributes.ttinclude` | `LinqToDB.ttinclude` | Hooks `BeforeGenerateLinqToDBModel` and `AfterGenerateLinqToDBModel` to parse `[Obsolete…]` markers in DB object descriptions and inject `[Obsolete]` attributes on generated table classes and their references in the DataContext. |
| `DataAnnotations.ttinclude` | `T4Model.ttinclude` | Hooks `BeforeGenerateModel`; walks the model tree and injects `[Display]`, `[Required]`, `[StringLength]` etc. on properties using `LinqToDB.Tools.ModelGeneration.ModelGenerator.ToStringLiteral`. |
| `MultipleFiles.ttinclude` | None (standalone, VS-only) | Provides `SaveOutput(string fileName)` and `SyncProject()` using `EnvDTE` to split generated output into multiple `.cs` files and keep the VS project item tree in sync. Not usable in Rider or MSBuild-driven T4. |
| `Humanizer.ttinclude` | None (post-include) | Replaces `ToPlural`/`ToSingular`/`ToValidName` delegates with Humanizer-backed implementations (`Pluralize`, `Singularize`, `Pascalize`); sets `NormalizeNames = true`. |
| `PluralizationService.ttinclude` | `DataModel.ttinclude` | Alternative to `Humanizer.ttinclude`; uses `System.Data.Entity.Design.PluralizationServices.PluralizationService` (EF5-era, .NET Framework only) plus a hand-coded English dictionary for edge cases. |
| `EditableObject.ttinclude` | `T4Model.ttinclude` | Hooks `BeforeGenerateModel` to call `ModelGenerator.EditableObjectImplementation<MemberGroup,Method,Property,Field>()`; extends `Property` as `IEditableObjectProperty` adding `IsEditable` (bool) and `IsDirtyText` (string, default `"{0} != {1}"`); provides `EditableProperty` subclass with `IsEditable = true`. Wires `SetPropertyValueAction` to handle the `"IsEditable"` property name dynamically. |
| `Equatable.ttinclude` | `T4Model.ttinclude`, `DataModel.ttinclude` | Hooks `BeforeGenerateModel`; calls `EquatableImpl()`, which walks all non-static `Class` nodes where `IsEquatable == true`, filters properties via `EqualityPropertiesFilter` (default: primary-key `Column` instances), and injects `IEquatable<T>` with a private static `IEqualityComparer<T>` field using `ComparerBuilder.GetEqualityComparer<T>()` from `LinqToDB.Tools.Comparers`, plus `Equals(T)`, `GetHashCode()` override, and `Equals(object)` override. Exposes `static bool DefaultEquatable = true` and a configurable `EqualityPropertiesFilter` delegate. Extends `Class` partial with `public bool IsEquatable`. |
| `NotifyDataErrorInfo.ttinclude` | `T4Model.ttinclude`, `Validation.ttinclude` | Thin shim: includes `T4Model.ttinclude` and `Validation.ttinclude` (which itself pulls in `NotifyPropertyChanged.ttinclude`); hooks `BeforeGenerateModel` to call `ModelGenerator.NotifyDataErrorInfoImplementation<MemberGroup,Method,Property,Field,Event,Attribute>()`. Generation logic lives entirely in `linq2db.Scaffold.dll`. |
| `Validation.ttinclude` | `NotifyPropertyChanged.ttinclude` | Includes `NotifyPropertyChanged.ttinclude` (not just `T4Model.ttinclude`); hooks `BeforeGenerateModel` to call `ModelGenerator.ValidationImplementation<Class,MemberGroup,Method,Field,Attribute>()`; extends `Property` as `IPropertyValidation` adding `CustomValidation` (bool), `ValidateProperty` (bool), and a write-only `Validate` setter that sets both. Depends on `NotifyPropertyChanged.ttinclude` — validation always carries notify-property-changed support. |

## Composition graph

```
[user .tt file]
    └── <#@ include #> NuGet/<Provider>/LinqToDB.<Provider>.ttinclude
            └── <#@ include #> LinqToDB.ttinclude
                    └── <#@ include #> DataModel.ttinclude
                            └── <#@ include #> T4Model.ttinclude
                                    └── <#@ include #> LinqToDB.Tools.ttinclude
                                            loads: linq2db.dll, linq2db.Scaffold.dll

[user .tt file] (optional add-ons)
    ├── <#@ include #> NotifyPropertyChanged.ttinclude  → includes T4Model.ttinclude
    ├── <#@ include #> ObsoleteAttributes.ttinclude     → includes LinqToDB.ttinclude
    ├── <#@ include #> DataAnnotations.ttinclude        → includes T4Model.ttinclude
    ├── <#@ include #> MultipleFiles.ttinclude          (standalone, VS EnvDTE)
    ├── <#@ include #> Humanizer.ttinclude              (standalone, requires Humanizer.dll)
    ├── <#@ include #> PluralizationService.ttinclude   → includes DataModel.ttinclude
    ├── <#@ include #> EditableObject.ttinclude         → includes T4Model.ttinclude
    ├── <#@ include #> Equatable.ttinclude              → includes T4Model.ttinclude + DataModel.ttinclude
    ├── <#@ include #> Validation.ttinclude             → includes NotifyPropertyChanged.ttinclude
    └── <#@ include #> NotifyDataErrorInfo.ttinclude    → includes T4Model.ttinclude + Validation.ttinclude
```

All provider-specific includes (e.g., `NuGet/SqlServer/LinqToDB.SqlServer.ttinclude`) sit outside this folder; they supply `Load<Provider>Metadata(…)` which calls through to `LinqToDB.SchemaProvider` via `ModelGenerator.LoadServerMetadata<ForeignKey,Column>(dataConnection)`.

## Key types

These types live in `LinqToDB.Tools.ModelGeneration` (in `linq2db.Scaffold.dll`), not in this folder. The T4 templates import the namespace and the partial classes in this folder extend the base generics:

| Type | Source (cross-area) | Role |
|---|---|---|
| `ModelGenerator<TTable,TProcedure>` | SCAFFOLD / `ModelGeneration/ModelGenerator.cs` | Orchestrator: loads schema, builds model tree, drives code emission. The templates expose its properties as top-level template members. |
| `ModelSource<,>` / `Namespace<>` | SCAFFOLD / `ModelGeneration/` | Root of the in-memory code model tree. |
| `ITable` | SCAFFOLD / `ModelGeneration/` | Interface implemented by `T4Model.ttinclude`'s `Table` partial class. |
| `IColumn` | SCAFFOLD / `ModelGeneration/` | Interface implemented by `DataModel.ttinclude`'s `Column` partial class. |
| `IForeignKey` | SCAFFOLD / `ModelGeneration/` | Interface implemented by `T4Model.ttinclude`'s `ForeignKey` partial. |
| `IProcedure<>` | SCAFFOLD / `ModelGeneration/` | Interface implemented by `T4Model.ttinclude`'s `Procedure` partial. |
| `GetSchemaOptions` | `LinqToDB.SchemaProvider` | Exposes table/view/procedure filter options; surfaced as `GetSchemaOptions` property in `DataModel.ttinclude`. |
| `IEditableObjectProperty` | SCAFFOLD / `ModelGeneration/` | Interface implemented by `EditableObject.ttinclude`'s `Property` partial; requires `IsEditable` and `IsDirtyText`. |
| `IPropertyValidation` | SCAFFOLD / `ModelGeneration/` | Interface implemented by `Validation.ttinclude`'s `Property` partial; requires `CustomValidation` and `ValidateProperty`. |
| `ComparerBuilder` | `LinqToDB.Tools.Comparers` | Used by `Equatable.ttinclude` to generate `IEqualityComparer<T>` instances from property selectors. |

The `T4Model.ttinclude`'s concrete partial classes (`Table`, `Column`, `ForeignKey`, `Procedure`, `Class`, `Property`, `Field`, `Method`, `Attribute`, `Event`, `MemberGroup`) are the template-side extension points — they are `partial` so consumers can add members in their own `.tt` files.

## Files (Tier 1 / Tier 2)

**Tier 1** (read in full this run):

| File | Notes |
|---|---|
| `Source/LinqToDB.Templates/LinqToDB.ttinclude` | Top of the per-provider include chain |
| `Source/LinqToDB.Templates/DataModel.ttinclude` | DB model surface, schema loading hooks |
| `Source/LinqToDB.Templates/LinqToDB.Tools.ttinclude` | Assembly bootstrap layer |
| `Source/LinqToDB.Templates/T4Model.ttinclude` | Abstract model framework, all partial types |

**Tier 2** (sampled — all read):

| File | Read? | Notes |
|---|---|---|
| `Source/LinqToDB.Templates/NotifyPropertyChanged.ttinclude` | Yes | INotifyPropertyChanged support |
| `Source/LinqToDB.Templates/ObsoleteAttributes.ttinclude` | Yes | [Obsolete] injection from DB descriptions |
| `Source/LinqToDB.Templates/DataAnnotations.ttinclude` | Yes (partial) | [Display]/[Required] injection |
| `Source/LinqToDB.Templates/MultipleFiles.ttinclude` | Yes | VS EnvDTE multi-file split |
| `Source/LinqToDB.Templates/Humanizer.ttinclude` | Yes | Humanizer pluralization delegate swap |
| `Source/LinqToDB.Templates/PluralizationService.ttinclude` | Yes | EF5-era pluralization alternative |
| `Source/LinqToDB.Templates/README.md` | Yes | Consumer-facing usage doc; docs link now `documentation/t4.html` |
| `Source/LinqToDB.Templates/EditableObject.ttinclude` | Yes | IEditableObject via `EditableObjectImplementation`; `EditableProperty` subclass; `SetPropertyValueAction` wiring |
| `Source/LinqToDB.Templates/Equatable.ttinclude` | Yes | IEquatable<T> via `ComparerBuilder`; default filter: PK columns; configurable via `EqualityPropertiesFilter` |
| `Source/LinqToDB.Templates/NotifyDataErrorInfo.ttinclude` | Yes | Thin shim over `NotifyDataErrorInfoImplementation`; depends on `Validation.ttinclude` |
| `Source/LinqToDB.Templates/Validation.ttinclude` | Yes | `ValidationImplementation`; `IPropertyValidation` on `Property`; depends on `NotifyPropertyChanged.ttinclude` |

## Inbound / outbound dependencies

**Inbound**: Provider-specific NuGet packages (`NuGet/SqlServer/`, `NuGet/MySql/`, etc.) ship provider-specific `.ttinclude` files that chain into this folder's core includes. `Tests/Tests.T4.Nugets/` validates the packaged templates end-to-end.

**Outbound**:
- `linq2db.Scaffold.dll` (built from SCAFFOLD area): `LinqToDB.Tools.ModelGeneration.ModelGenerator<,>`, `ModelSource`, all `I*` interfaces including `IEditableObjectProperty`, `IPropertyValidation`.
- `linq2db.dll`: `LinqToDB.Data.DataConnection`, `LinqToDB.SchemaProvider.GetSchemaOptions`, `LinqToDB.Internal.SqlProvider`, `LinqToDB.Internal.SqlQuery`.
- `LinqToDB.Tools.Comparers` (in `linq2db.Scaffold.dll`): `ComparerBuilder.GetEqualityComparer<T>()`, consumed by `Equatable.ttinclude`.
- `Humanizer.dll` (optional): consumed by `Humanizer.ttinclude`.
- `NuGet/NuGet.csproj` staging: also references `System.Text.Json` directly so a patched version (not the vulnerable one pulled transitively by `Oracle.ManagedDataAccess`, GHSA-jhxf-6qff-p2jg) is bundled in the T4 packages' `tools/` folder.
- `System.Data.Entity.Design` (.NET Framework only): consumed by `PluralizationService.ttinclude`.
- `EnvDTE` (VS SDK, optional): consumed by `MultipleFiles.ttinclude`.

## Packaging

`NuGet/t4models/linq2db.t4models.csproj` packs this folder's `.ttinclude` files as NuGet content (`contentFiles\any\any\LinqToDB.Templates\` and `content\LinqToDB.Templates\`). The `tools\` folder in the NuGet package carries pre-built provider DLLs (`linq2db.dll`, `linq2db.Scaffold.dll`, all provider clients) so the T4 host can resolve them without a full project build. The `$(LinqToDBT4SharedTools)` MSBuild property in the `<#@ assembly #>` directives resolves to this `tools\` path at template-expansion time.

`NuGet/NuGet.csproj` is the build-support project that resolves and stages all provider client DLLs into `$(TargetDir)` so they can be bundled into the `tools\` folder. It targets `net462` / `x64` and references: `MySqlConnector`, `ClickHouse.Driver`, `AdoNetCore.AseClient`, `Humanizer.Core`, `FirebirdSql.Data.FirebirdClient`, `Oracle.ManagedDataAccess`, `Npgsql`, `System.Data.SQLite`, `Microsoft.Data.SqlClient`, `IBM.Data.DB.Provider`, and `Microsoft.SqlServer.Compact` (SQL CE, now a `PackageReference` with `GeneratePathProperty`; the amd64/x86 native globs come from `$(PkgMicrosoft_SqlServer_Compact)\NativeBinaries` under `amd64` / `x86`, replacing the former `Redist\SqlCe` HintPath and native folders). A `CheckSqlCeNatives` target (`BeforeTargets="CopyFilesToOutputDirectory"`) raises an error when the matching native glob is empty, because an unrestored `$(PkgMicrosoft_SqlServer_Compact)` otherwise empties the globs silently.
`Sap.Data.Hana.v4.5` is no longer referenced or bundled: `NuGet/NuGet.csproj`, `NuGet/t4models/linq2db.t4models.csproj` and `NuGet/SapHana/linq2db.SapHana.csproj` dropped it, so the SapHana package ships only `System.Data.Odbc.dll`; the native HANA ADO.NET client must be installed by the consumer (it registers for .NET Framework) -- see `NuGet/README.md` (`LinqToDBT4SapHanaClientPath`) and `NuGet/SapHana/CopyMe.SapHana.tt.txt`. Earlier Redist HintPaths used `$(MSBuildThisFileDirectory)..` (not `$(SolutionDir)`) so the project resolves in single-project packs as well as full-solution builds (PR #5565). `NuGet/Directory.Build.props` sets `ResolveAssemblyWarnOrErrorOnTargetArchitectureMismatch=None` to suppress MSB3270 (x64 NuGet.dll referenced by AnyCPU projects) (PR #5580).
The SQLite native library is now sourced from `SQLitePCLRaw.lib.e_sqlite3` (previously `SourceGear.sqlite3`): `NuGet/NuGet.csproj` references it with `GeneratePathProperty`, and `NuGet/t4models/linq2db.t4models.csproj` and `NuGet/SQLite/linq2db.SQLite.csproj` pack `e_sqlite3.dll` from `$(ToolsPath)/runtimes/win-x64`, `win-x86` and `win-arm64` under `native/` (previously `$(ToolsPath)/sds/runtimes/...`) into `tools\runtimes\<rid>\native`, plus a co-located x64 copy under `tools\` for the T4 host. Licensing: `NuGet/Directory.Build.props` also adds, for every project except `NuGet` (keyed on `$(MSBuildProjectName)`), two `None` pack items for `Build/licenses/generated/THIRD-PARTY-NOTICES.$(MSBuildProjectName).txt` at package root and `tools\THIRD-PARTY-NOTICES.txt`, because each T4 package redistributes third-party provider binaries not covered by its MIT expression. `NuGet/README.T4.md` and `NuGet/readme.T4.txt` gained a licensing notice pointing at that file.

Folders populated only while `NuGet/NuGet.csproj` builds (after a packaging project's static item globs are evaluated) are packed through a pack-time target ordered `BeforeTargets="_GetPackageFiles"`: `IncludeToolsFoldersInPack` in `NuGet/t4models/linq2db.t4models.csproj` (`clidriver/`, `amd64/`, `x64/`), `IncludeClidriverInPack` in `NuGet/DB2/linq2db.DB2.csproj` and `NuGet/Informix/linq2db.Informix.csproj`, and `IncludeNativesInPack` in `NuGet/SqlCe/linq2db.SqlCe.csproj` (`amd64/`). These targets now add ordinary `None` items with `Pack="true"` and a `PackagePath` (the DB2/t4models targets previously injected `_PackageFiles` items with a `%(RecursiveDir)` `PackagePath`) and each has an `Error` guard on a sentinel file (`clidriver/bin/db2cli.dll`, `amd64/sqlceme40.dll`, `x64/SqlServerSpatial170.dll`) that fails the pack with "build NuGet/NuGet.csproj first" instead of producing a package with a silently empty folder.

## Known issues / debt

- `MultipleFiles.ttinclude` depends on `EnvDTE`, which is Visual Studio-only. It does not work under Rider's T4 host or MSBuild-driven T4. No Rider-compatible alternative is provided.
- `PluralizationService.ttinclude` references `System.Data.Entity.Design` — an EF5 artifact not available on .NET Core/.NET 5+. It is effectively .NET Framework only. `Humanizer.ttinclude` is the recommended cross-platform replacement.
- `Validation.ttinclude` has a hard dependency on `NotifyPropertyChanged.ttinclude`. Consumers wanting only validation without INotifyPropertyChanged cannot include `Validation.ttinclude` in isolation — they get the full notify-property-changed machinery as a side effect.
- The legacy ModelGeneration layer (`linq2db.Scaffold.dll`) is retained solely for T4 back-compat. The modern CLI scaffold path (`dotnet linq2db scaffold`) uses a separate code model. Any new capability added to the CLI scaffold is not automatically surfaced in T4 templates.
- Assembly resolution uses `AppDomain` APIs (`AssemblyResolve`, `Assembly.LoadFrom`), which are not supported in .NET single-file deployments or AOT contexts — this is by design since T4 templates run at design time, but limits future hosting options.
- The SapHana T4 package no longer bundles the native `Sap.Data.Hana.v4.5` client, so a template using the native ADO.NET provider requires a locally installed SAP HANA client (Windows-only); only the ODBC route is self-contained.

## See also

- [SCAFFOLD area](../SCAFFOLD/INDEX.md) — modern CLI scaffold flow; `ModelGeneration/` subdirectory is the shared runtime that T4 templates also use.
- [architecture/overview.md](../../architecture/overview.md) — overall pipeline; T4 is the legacy design-time scaffold entry point.
- `NuGet/t4models/linq2db.t4models.csproj` — packaging definition.
- `NuGet/NuGet.csproj` -- build-support project that stages provider DLLs for the T4 tools folder.
- `Tests/Tests.T4.Nugets/` — integration tests for the NuGet content layout.
- [linq2db T4 Models docs](https://linq2db.github.io/documentation/t4.html) — external consumer reference (mirrored in `README.md`).

<details><summary>Coverage</summary>

Tier 1 (4/4): `LinqToDB.ttinclude`, `DataModel.ttinclude`, `LinqToDB.Tools.ttinclude`, `T4Model.ttinclude` — all read in full.

Tier 2 (11/11): `NotifyPropertyChanged.ttinclude` (read), `ObsoleteAttributes.ttinclude` (read), `DataAnnotations.ttinclude` (partial read — first 30 lines sufficient to confirm pattern), `MultipleFiles.ttinclude` (read), `Humanizer.ttinclude` (read), `PluralizationService.ttinclude` (read — first 20 lines), `README.md` (read in full).

Read (this run): `EditableObject.ttinclude` (read in full — hooks `EditableObjectImplementation`, extends `Property` as `IEditableObjectProperty`, provides `EditableProperty` subclass), `Equatable.ttinclude` (read in full — hooks `EquatableImpl`, injects `IEquatable<T>` with `ComparerBuilder`-backed comparer on PK-column filter, extends `Class` with `IsEquatable`), `NotifyDataErrorInfo.ttinclude` (read in full — thin shim over `NotifyDataErrorInfoImplementation`, depends on `Validation.ttinclude`), `Validation.ttinclude` (read in full — hooks `ValidationImplementation`, extends `Property` as `IPropertyValidation`, depends on `NotifyPropertyChanged.ttinclude`).

Tier 3: none.

Read (this run -- delta):
- `NuGet/NuGet.csproj`: build-support project staging provider client DLLs for the T4 tools folder; Redist HintPaths fixed from `$(SolutionDir)` to `$(MSBuildThisFileDirectory)..` (PR #5565) enabling single-project packs; provider set includes `ClickHouse.Driver`.
- `NuGet/Directory.Build.props`: new file (PR #5580); suppresses MSB3270 architecture-mismatch warning (`ResolveAssemblyWarnOrErrorOnTargetArchitectureMismatch=None`) for the x64 NuGet.csproj build.
- `NuGet/Directory.Build.props` (re-read): now also packs per-project `THIRD-PARTY-NOTICES` files (package root and `tools\`) for all projects except `NuGet`.
- `NuGet/NuGet.csproj`: `SourceGear.sqlite3` package reference replaced by `SQLitePCLRaw.lib.e_sqlite3`.
- `NuGet/t4models/linq2db.t4models.csproj`, `NuGet/SQLite/linq2db.SQLite.csproj`: `e_sqlite3.dll` pack sources moved from `$(ToolsPath)/sds/runtimes/...` to `$(ToolsPath)/runtimes/...`.
- `NuGet/README.T4.md`, `NuGet/readme.T4.txt`: licensing notice added (third-party client assemblies in `tools`, see `THIRD-PARTY-NOTICES.txt`).
- `Source/LinqToDB.Templates/LinqToDB.ttinclude`: new `GenerateSqlServerDecimalOverflowProtection` flag forwarding to `ModelGenerator.GenerateSqlServerDecimalOverflowProtection`.

Read (this run -- delta, 2026-11-11, f90c5bcfb):
- `NuGet/NuGet.csproj`: SQL CE moved from Redist HintPath to `Microsoft.SqlServer.Compact` PackageReference (`GeneratePathProperty`); added `CheckSqlCeNatives` error target; removed the `Sap.Data.Hana.v4.5` Redist reference.
- `NuGet/t4models/linq2db.t4models.csproj`: `IncludeClidriverInPack` replaced by `IncludeToolsFoldersInPack` (clidriver, amd64, x64 via `None Include` with sentinel `Error` guards); static `amd64/**`, `x64/**` and `Sap.Data.Hana.v4.5.dll` items removed.
- `NuGet/DB2/linq2db.DB2.csproj`: `IncludeClidriverInPack` switched from `_PackageFiles` injection to `None Include` with sentinel `Error` guard.
- `NuGet/Informix/linq2db.Informix.csproj`: static clidriver glob replaced by a new `IncludeClidriverInPack` target (same pattern as DB2).
- `NuGet/SqlCe/linq2db.SqlCe.csproj`: static `amd64/**` glob replaced by new `IncludeNativesInPack` target with `sqlceme40.dll` guard.
- `NuGet/SapHana/linq2db.SapHana.csproj`: `Sap.Data.Hana.v4.5.dll` no longer packed (ODBC only).
- `NuGet/SapHana/CopyMe.SapHana.tt.txt`: comment notes the native ADO.NET provider needs the SAP HANA client installed.
- `NuGet/README.md`: `LinqToDBT4SapHanaClientPath` now documented as the `System.Data.Odbc` client folder, native HANA client not bundled.
- `NuGet/README.T4.md`, `NuGet/README.T4.model.md`, `NuGet/readme.T4.txt`, `Source/LinqToDB.Templates/README.md`: docs links lowercased to `articles/t4.html` and `articles/general/video.html` (and `T4.htm` fixed to `t4.html`).

Read (this run -- delta, 2026-12-06, 50e1a763f):
- `NuGet/README.T4.md`, `NuGet/README.T4.model.md`, `NuGet/readme.T4.txt`, `Source/LinqToDB.Templates/README.md`: docs links moved from `linq2db.github.io/articles/t4.html` (and `articles/general/video.html`) to `linq2db.github.io/documentation/t4.html` (and `documentation/general/video.html`); doc-site reorganization only, no template change. Tier-2 row and See-also link updated in place.
- `NuGet/omnisharp.json`: script `defaultTargetFramework` raised from `net8.0` to `net10.0`.

Read (this run -- delta, sha 1db51060c, previous cursor 50e1a763f):
- `NuGet/NuGet.csproj` (M) -- read the diff in full: added `<PackageReference Include="System.Text.Json" />` after `Oracle.ManagedDataAccess`, with a GHSA-jhxf-6qff-p2jg comment.

</details>
