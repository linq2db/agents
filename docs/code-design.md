## Codebase design invariants

Design-level facts about what linq2db *is* as a library. These are invariants agents should preserve and reviewers should enforce — they describe the product, not the review workflow. Operational rules for how agents *act* on the codebase live in [`agent-rules.md`](agent-rules.md) → Agent Guardrails.

### Public API is a contract

Types, method signatures, and observable generated SQL in non-`Internal.*` namespaces under `Source/LinqToDB/` are a stability contract for downstream consumers. Don't modify them without a clear, explicit reason — new major-release milestone, documented breaking change, or a namespace-placement fix (see below).

The ApiCompat baseline files at `Source/**/CompatibilitySuppressions.xml` are the enforcement mechanism. Any surface change — add, modify, or remove — requires regenerating them (e.g. `dotnet pack -p:ApiCompatGenerateSuppressionFile=true`, or run the `api-baselines` skill).

### Provider-called core methods are public, not internal

When a provider's SQL builder/optimizer (`YdbSqlBuilder`, any `*SqlBuilder` / `*SqlOptimizer`) calls a *new* method on shared core — `OptimizationContext`, the SQL AST, optimizer/builder base classes — declare that method **`public`**, even when the only in-tree caller lives in the same assembly. Out-of-tree / external providers consume the same surface and need the entry point; `internal` locks them out. (A new public method then needs a `PublicAPI.Unshipped.txt` entry per the contract above.)

### Behavior is part of the public-API contract

The "stability contract" in **Public API is a contract** above covers types and signatures. It ALSO covers observable behavior of long-standing public methods — particularly the ones with a documented combination of in-memory C# and SQL behavior (`Sql.Concat`, `Sql.ConcatStrings*`, similar `Sql.*` helpers). User code has been written against the existing semantics, and a refactor that reshapes an internal pipeline must NOT shift the behavior of these methods even when the refactor's internal symmetry argues for it.

When a refactor seems to require a behavior change on such an API:

- Restore the pre-refactor behavior in the same PR. Don't accept the break with a release-notes callout — the callout doesn't save user code that already relied on the old semantics.
- The PR's design-symmetry / unification argument is not enough; the asymmetry lives inside the implementation, and the implementation can absorb it without exposing it to callers.
- If a behavior change is genuinely necessary, file it as a separate proposal with its own design review, milestone, and migration documentation.

This applies most strongly to APIs that have been public since v1.0 / older majors and have user code behind them. Newer APIs (added in the current major) have less downstream surface and the cost of a behavior change is lower.

**`[Obsolete]` does not unfreeze behavior.** A public method marked `[Obsolete]` stays callable by downstream code until it is actually removed — its observable behavior is as frozen as any other public API. When an *internal* caller (e.g. a member mapping in `Linq/Expressions.cs`) needs corrected behavior, do **not** edit the obsolete method's body: add a private copy with the fix and repoint the internal callers at it, leaving the public method untouched. (Done in #5577: public `ConvertToCaseCompareTo`'s null-returning body stayed frozen; the member mappings moved to a BCL-faithful private `ConvertToCaseCompareToImpl`. That private impl is **gone as of #5613** — `string.CompareTo` moved to a member translator — so don't expect to find it; the public `ConvertToCaseCompareTo` still stands in `Linq/Expressions.cs:1074`, which is the point: the frozen public method outlived the internal workaround.)

**…nor does it unfreeze dispatch.** A `public virtual` member kept `[Obsolete]` for compatibility must still be called on every path it governed in the shipped version, or be removed outright. Keeping the signature while a new path bypasses it turns the compile error an override would have hit into a silent behaviour change: an override that validated or authorized now applies to some callers only. This is about members user code calls or overrides. A remote-transport wire member (a hub method, a service-contract operation) is not kept `[Obsolete]` at all: its only caller is a same-version peer, so it is removed (see **Remote client and server are always the same version**). (#6014: the `LinqToDBHub.*Async` virtuals were first restored as `[Obsolete]` and then removed for that reason.)

### Generated SQL changes only when it gets better

A refactoring or a performance fix that leaves a query's rows alone may change its SQL text only when the new text is better: shorter, simpler or faster. Fix a longer or merely different form back to the old text instead of accepting it with a new pin, and compare old and new text for every changed shape. A longer form that avoids repeated work counts as better. (#6343: Access computes `MIN(x)` once in a subquery instead of twice.)

The same goes for a defect fix: a shape whose rows were already right keeps its old text. A fix that also rewrites such shapes lists them in the plan's `D-n`, and either keeps the old text or gives the reason. (#6722: the midpoint `CASE` for doubles on MySQL also replaced a `ROUND` over a `DECIMAL` column, which was right.)

### Shipped packages don't pin vulnerable transitive dependencies

A package that *declares* its dependencies gets no direct `PackageReference` added only to lift a vulnerable transitive one — that becomes a new dependency of the package, and consumers who need the fix pin it themselves. Pin where the dependency ships *inside* the artifact (`linq2db.cli`, the T4 packages, the `.lpx`) — the consumer cannot pin there — and freely in test and example projects. An advisory whose patched version is not on nuget.org yet gets a `NuGetAuditSuppress` in `Directory.Packages.props`. The older `Newtonsoft.Json` / `System.Text.Json` "transitive vulnerable packages" pins in `Source/LinqToDB.Remote.*` predate this rule. (#6043.)

### Member-mapping bodies are the local-evaluation definition

A BCL method mapped via `Expressions.MapMember` / a `[Sql.Extension]` method has *two* roles: the SQL builder translates the call to an AST node (e.g. `string.Compare`/`CompareTo` → `SqlCompareToExpression`), and the mapping's **managed body / lambda is the local-evaluation fallback**. The expose pass can expand these mappings, and the test harness `AssertQuery` (plus any genuine client-side evaluation) then runs the expanded form as LINQ-to-objects. So the managed body MUST faithfully reproduce the original BCL method's semantics — including null handling — not just "something the SQL builder ignores".

A body that diverges passes for years while only the SQL path runs, then breaks the moment expose expands it into local evaluation. Concrete case (#5577): `ConvertToCaseCompareTo` returned `null` when an operand was null, which `string.Compare` never does; once the always-expand expose change made `AssertQuery` evaluate it in-memory, the `null` collapsed to `0` via null-propagation and flipped comparisons. Verify both paths: SQL correctness **and** in-memory equivalence.

### No visitor build-flag state crosses the translator → builder boundary

A member translator translates its own arguments by calling `ITranslationContext.Translate`, which re-enters the
builder — and that re-entry passes a **hardcoded `BuildFlags.None`** (`ExpressionBuildVisitor.cs`,
`TranslationContext.Translate`). Only the `TranslationFlags` argument and the resulting `BuildPurpose` survive;
every `BuildFlags` bit the outer visitor held is dropped.

So a scoped `using (CombineBuildFlags(...))` in the visitor is invisible to anything a translator does, and any
state that must reach a nested translation has to be passed at that call explicitly. The failure mode is quiet:
the outer frame is configured correctly, the nested frame re-derives its own answer from the node, and the two
disagree. `BuildFlags.ResetPrevious` is a second, separate flag-clearing shape (`CombineFlags`), and
`UsingBuildFlags(BuildFlags.None)` a third — a bit that must survive must be handled at all of them.

(Established 2026-09-14 on the `PreferClientCalculation` nesting fix: the option re-armed inside
`Sql.ToNullable`'s argument translation, making the widener decline and collapsing a SQL `NULL` to `default(T)` —
linq2db#5923. A guard held in the visitor could not reach the nested frame; it had to be passed at the re-entry.)

### A `MapMember` entry shadows a member-translator registration for the same member

`Expressions.MapMember` and the member-translator registry (`TranslationRegistration` / `*MemberTranslatorBase`) are **not** alternatives that coexist — the map wins. `ExposeExpressionVisitor.VisitMethodCall` calls `ConvertMethod(node)` (`ExposeExpressionVisitor.cs:154`) and re-visits the rewritten node during the **expose** pass, which runs before `ExpressionBuildVisitor.VisitMethodCall` ever reaches its `TranslateMember` gate. So a member present in both places never reaches the registry, and its registration is dead code that reads as live.

**When you add a translator registration for a member, remove that member from the `MapMember` table** (or don't add the registration). Leaving both is silently inert: it costs nothing until something makes the two paths behave *differently*, at which point the member follows the map and the difference is invisible in the registration you were reading.

Distinguish a shadow from a **cooperative chain**, which is intended and must not be "cleaned up": the tell is whether the map's *target* is the registered member. `string.Compare` → `s1.CompareTo(s2)` → the `CompareTo` registration, `Sql.ConvertTo<string>.From(Guid)` → `p.ToString()` → `GuidMemberTranslatorBase`, and `T.Parse` → `Sql.ConvertTo<T>.From` are all chains — the map expands *into* something the registry handles. A shadow maps the same member the registry already claims.

**Retire, don't add: a member that needs provider-specific SQL gets a translator override, not a new `MapMember` entry or `[Sql.Expression]` / `[Sql.Extension]` builder.** Attribute builders and member mapping are the mechanisms linq2db is moving away from. When a change touches a member that still uses them, convert that member to a translator — base registration, protected virtual, per-provider overrides — and delete its attributes, builders and map entries rather than adding to them (#5922, maintainer direction).

**`Math.*` and `Sql.*` members carry different contracts, so they must not share one translator virtual.** `Math.Round` promises .NET semantics; `Sql.Round` / `Sql.RoundToEven` promise the database's. A provider emulation that belongs to the `Sql` form — a `double`→`decimal` round-trip, a native `Round` — moved into a virtual that `Math.*` also reaches silently changes the `Math.*` result: residue doubles round differently (`1.15 @1` away from zero is `1.1` in C#, `1.2` through numeric), and a decimal cast can overflow. Give the `Sql.*` form its own virtual, delegating to the shared one by default, and port the emulation there (#5922 critic round 1).

Measured 2026-09-14 at `7577b4bfb`: exactly one shadow in the common table (`Expressions.cs:493-661`) — `Math.Pow` (`:626` → `Sql.Power`) makes `MathMemberTranslatorBase.cs:103` dead, so `Math.Pow` translates via the `Sql.Power` registration at `:104` while `Math.Abs` goes through the registry directly. The `string`, `ConvertTo`, `Parse` and `ToString` regions are disjoint from their translators. The **12 provider-specific `MapMember` sections** (`Expressions.cs:670-1001`) have *not* been swept for the same overlap.

### Classify a call by its translation, never by its attributes

Whether a call is a window function, an aggregate, server-side only or anything else is decided by its **translation**, not by its declaration. A member translator — a `*MemberTranslatorBase` registration and its per-provider overrides, e.g. each provider's `WindowFunctionsMemberTranslator` — may turn a call into any SQL (a window function, an aggregate, a subquery, a plain expression) or decline it, and the answer can differ by provider and by argument. Translated members carry no `[Sql.Expression]` / `[Sql.Extension]` attribute, or one that no longer describes them: attributes are being retired (see above).

So builder logic that needs to know what a call *is* translates it and inspects the SQL: `QueryHelper.IsWindowFunction`, `QueryHelper.ContainsAggregationOrWindowFunction`, the `SqlFlags` of the placeholder's `Sql`. **Never classify a call by `GetExpressionAttribute(...)`** (`IsWindowFunction`, `IsAggregate`, `PreferServerSide`, `ServerSideOnly`) **or by the method's declaring type** (`typeof(WindowFunctionBuilder)`, `Sql.Ext`). The existing attribute reads in `ExpressionBuildVisitor` (`ConvertExtension`, `MappedFunctionAllowsClientCalculation`), `ExpressionBuilder.QueryBuilder` and `ExpressionTreeOptimizationContext` translate attribute-mapped members or make older client/server decisions; don't extend them to new decisions.

A translation made only to inspect its result runs inside `Builder.CreateSnapshot()` and is `Accept()`ed only when the result is kept. A dropped translation that is not rolled back stays in the build cache, and a later caller reads SQL for a call it would have left on the client.

(#6577 review round 2: #6512 recognised window calls by `WindowFunctionBuilder` / `IsWindowFunction` / `IsAggregate`; #6577's first gate translated whole members and dropped the results without a rollback, so a `bool.ToString()` after a `Where` ran in SQL — BLK001.)

### `DbType` carries the column type and nothing else

`ColumnAttribute.DbType` is emitted **verbatim** by `BasicSqlBuilder.BuildCreateTableStatement` in place of the built type, which makes it tempting to smuggle other column-definition syntax through it — an identity clause, a default, a constraint. That is **not supported**: the value must be the type alone. Anything else works only for as long as nothing else in the builder writes to the same slot, and silently produces unparseable DDL the moment something does.

So a mapping that spells such syntax in `DbType` is a defect in the mapping, not a compatibility burden on the builder: don't add sniffing (a `Contains("IDENTITY")` guard or similar) to tolerate it, and don't treat breaking it as a regression needing a deprecation path. Fix the mapping to use the real facility — `IsIdentity` / `[Identity]`, a default-value attribute, an explicit constraint. (Established 2026-08-26 on #5773: `OracleTests.ItentityColumnTable` carried `IsIdentity = true` *and* `DbType = "NUMBER GENERATED BY DEFAULT AS IDENTITY …"`; once the Oracle 12 builder began emitting the identity clause itself the column got it twice and `CREATE TABLE` stopped parsing — `ORA-00907`, `ORA-03076` on 23c. Maintainer: *"dbType must contain only type and putting to it unrelated attributes is not supported"*.)

The engine also does not *read* type facets out of `DbType`: a column declared only as `DbType = "Decimal(30,15)"` has null `Precision`/`Scale` on its `DbDataType`, and code that sizes intermediates falls back to the mapping-schema defaults. That is a known gap, deferred to the v7 mapping redesign — users declare `Precision`/`Scale` (the scaffolder emits them beside `DbType`). Don't add `DbType` parsing, and don't add decline-or-throw logic for a `DbType`-only column; record the limit and move on. A critic or reviewer demanding either is out of scope. (2026-10-14, #5943: three critic rounds drove a `Decimal(p,s)` parser into YDB's `ROUND`, implemented and green; the maintainer reverted it — *"we almost don't support type inference from dbtype and having it as known gap is fine"*.)

### Calculated columns may also be physical columns; entity construction must not double-emit

A calculated column (`ExpressionMethodAttribute.IsColumn=true`, in `EntityDescriptor.CalculatedMembers`) can simultaneously be a mapped **physical** column. Fluent `EntityMappingBuilder.Property(x)` forces this — it calls `.IsColumn()`, registering a `ColumnAttribute` — whereas `.Member(x)` attaches attributes *without* mapping a column. So `.Property(e => e.X).HasAttribute(new ExpressionMethodAttribute(...) { IsColumn = true })` makes `X` both a physical column and a calculated member; `.Member(...)` makes it calculated-only.

Entity construction must emit each such member **once**: `BuildGenericFromMembers` (in `EntityConstructorBase`) excludes members present in `CalculatedMembers` from the physical-column assignments, because `BuildCalculatedColumns` emits the expanded substitution for them. Use `MemberInfoComparer.Instance` for any `MemberInfo` set here — `column.MemberInfo` can carry a different `ReflectedType` than the `CalculatedMembers` entry, so default equality misses the match. Skipping this dedup emits a bogus physical column read alongside the calculated expression (#5540: PostgreSQL `42703 column … does not exist`; the v6 blanket `ConvertExpressionTree(fullEntity)` pass used to mask it by rewriting the stray read).

### Cross-cutting internals are shared

The SQL AST (`Source/LinqToDB/SqlQuery/` and `Source/LinqToDB/Internal/SqlQuery/`), the `IDataProvider` interface, and the translator interfaces under `Source/LinqToDB/Linq/Translation/` are consumed by every database provider in the repo. A fix scoped to one provider or one test shouldn't reshape them — the blast radius is the whole product. When a local task seems to need a cross-cutting change, surface the question explicitly rather than making the change silently.

**`ITranslationContext` is the exception for adding a capability.** It is not user-implemented: its only implementation is the sealed `ExpressionBuildVisitor.TranslationContext`. A capability a translator needs goes on it as a member, next to `UsingColumnDescriptor`, and never on a side interface that the translator reaches through an `is … ? … : null` cast. A failed cast silently turns the capability off. Saying so in the PR is still required; routing around the interface is not. The blast-radius rule above covers the interfaces users implement, such as `IMemberTranslator`. (#6438 MIN001: `IComparedValueTranslationContext`, maintainer review.)

### A proposed cross-cutting core capability needs a beneficiary survey

When a task leads to proposing a new core seam (interface, hook, extension point), don't justify it by the driving case alone — sweep for existing code exhibiting the same gap (grep for the workaround pattern, e.g. `MappingSchema.Default` fallbacks) and existing/potential issues it addresses (KB github indexes + `gh search issues`), and fold that adoption analysis into the design artifact. A core change justified only by one consumer is a workaround wearing a design's coat. (#5675)

### Extension points come in two kinds: static interception and a maintained dynamic facade

When designing an extension point, choose its kind deliberately:

- A **static interception point** embeds user logic at a fixed place in the pipeline. Examples: query filters, value converters, `ICommandInterceptor`.
- A **dynamic facade** is a public API that linq2db provides **and maintains** over a churning internal, such as the shape of a query or modification being built. The team absorbs internal churn behind it, so users never touch `Internal.*`.

Never offer the raw SQL AST as the contract. `DataConnection.ProcessQuery` is the cautionary case: a public signature made of `Internal` types breaks its users on every minor.

A facade earns the word "maintained" only with all of these:
- **Public types only.** It speaks LINQ lambdas and the public mapping descriptors, never `ISqlExpression` / `SqlStatement`.
- **A written semantic contract.** It states the invocation points, the ordering, and how often it is invoked.
- **A conformance test matrix** that every refactor must keep green.
- **A deprecation window**, with changes made only at a major release.
- **Dogfooding.** The declarative built-ins are implemented *on top of* the facade, which proves it is sufficient.
- **A downstream compatibility suite**, where public libraries built on our extensibility are registered. It tests their latest published versions against the current build.

**Every proposed extension point states its query-cache behaviour, or names its downside.** It is cache-friendly when both of these hold:
1. Its decisions depend only on cache-key inputs (configuration id, query flags, expression shape).
2. Its runtime data (tenant, user, clock) reaches SQL as parameters.

Anything else must name its cost:
- a cache-variant key multiplies cache entries;
- a per-query cache opt-out means full translation on every execution;
- a hook that returns a rewritten statement loses command caching.

(Maintainer framing on the 2026-10-25 write-side extension proposal.)

**A change to an existing interception point's invocation frequency owes the same written contract.** When a change makes an interceptor run more or less often, or on reuse where it ran only at translation, its interface doc states, per stage, when it is called and when it is not. **An opt-out or trust interface's doc states what its default or `null` value means, when the value is read, and what a broken contract does.** Neither belongs only in a PR body: an implementer reads the interface. (#6444: `IQueryExpressionInterceptor` documented only the keyed case after its stages started running on reuse, and `IInterceptorCacheKey` left out that a `null` key is still trusted. #6314 SUG002 / SUG003 were the same gap.) Build the per-stage list from a search of the interface method's call sites by stage, including the stages the change leaves as on master: a doc that says when a method "is called when executed" is read as complete. A review-fix rewrite keeps every stage the previous draft named unless a measurement refutes it. (#6444 SUG008: the rewrite dropped the function-filter `QueryFilter` and `AssociationExpression` stages, which run on every LINQ lookup.) **Usage advice on an interface that has an opt-out or trust interface is stated for each side**, checked against the opt-out interface's own contract text, and backed by a test on each side: what saves queries on one side can share another instance's value on the other. (#6444 MIN009: "insert per-instance values as parameters" held only without `IInterceptorCacheKey`; a keyed interceptor's `QueryFilter` rewrite is baked into the cached query, so a second context got the first instance's value. The only test used an unkeyed interceptor.)

### Don't grow core builder API for a helper-only fix

A fix scoped to a helper / peripheral API (e.g. `ToSqlQuery`'s by-name `Query<T>` round-trip) must not expand core builder surface (`ISqlBuilder` / `BasicSqlBuilder`) to serve it — threading a new flag/parameter through the shared builder for one convenience path fails the cost/benefit test. If the fix genuinely needs new core surface, drop or narrow it instead. (User call on #5657: an export-scoping `ForGetSqlText` seam on `ISqlBuilder` was rejected — "if we need to add api changes to sqlbuilder then we will not use this fix for helper API"; the peripheral behavior was left as-is.) This is the API-surface counterpart of the general "propose minimal, let the user expand" preference.

### Companion interfaces to public contracts stay public, in the contract's namespace

An opt-in companion interface extending an existing public contract (e.g. a schema-aware extension of `IMetadataReader`) defaults to **public, in the same namespace as the contract it extends** — not `LinqToDB.Internal.*`, and not `InternalsVisibleTo` (the repo uses none). An extension seam that third parties may implement has no value hidden; it is part of the same contract surface. (User decision on #5675, overriding a proposed `Internal.Metadata` placement: "no value in hiding it".) This does not soften the SQL AST rule below — AST construction types are *not* extension seams and MUST stay in `LinqToDB.Internal.SqlQuery`.

**Count the implementors before adding a parallel interface beside a shipped one.** `ITranslationContext` is public but implemented only inside linq2db (`ExpressionBuildVisitor.TranslationContext`) and handed *to* translators, so a signal it must carry becomes a member on it, not a parallel internal interface the code casts to; `IMemberTranslator` is user-implemented (#5347) and is not changed. The new member still needs its `PublicAPI.Unshipped.txt` line and may need a `CP0006` suppression — state that, but it is no reason for a parallel type. (Maintainer ruling 2026-09-15, replacing an `IOptionalDeclineSink`; reapplied 2026-10-31 on #5843 as a `MarkAsNonParameter` overload.)

### Never `InternalsVisibleTo` — widen to public in an `Internal.*` namespace

linq2db deliberately carries **no** `[assembly: InternalsVisibleTo(...)]`, and none should be added — not even to give tests access to an `internal` type. IVT makes a member look reachable from a test while it stays unavailable to real consumers, so the test proves something about an accessibility level the product doesn't offer.

When a test needs an `internal` cache or primitive, either widen the type to `public` inside its `Internal.*` use-at-your-own-risk namespace (`QueryCache` is a `public sealed class` in `LinqToDB.Internal.Linq` for exactly this reason — add the `PublicAPI.Unshipped.txt` entries), or expose a purpose-built public diagnostic such as `Tools.GetCacheEntryCounts()`. This is the same reasoning as **Provider-called core methods are public, not internal** above, arriving from the test side.

The rule covers every project in the repo, tools included, and both spellings: an `<InternalsVisibleTo Include="…" />` item in a `.csproj` and an `[assembly: InternalsVisibleTo(...)]` attribute. A project with no `Internal.*` namespace and no PublicAPI analyzer, such as `linq2db.CLI`, which removes `PublicApiAnalyzers`, makes the member `public` with nothing else to update. The CLI already does this for `QueryExecutionExecutor` and `ICliEnvironment`. (#5995: an IVT for `linq2db.CLI.Tests` passed three review rounds.)

### Propose the minimal API surface first

When adding public API, propose the **minimal viable surface** — the one or two methods that satisfy the cited issue — then list the *possible* further overloads and ask which to keep before writing them. Do not build out full symmetric overload sets (sync × async × `IDataContext` × `IQueryable` × projected × non-projected × update × delete) up front.

Over-building costs review rounds and `PublicAPI.Unshipped.txt` churn, and the surplus gets cut: 16 proposed `ConcurrencyExtensions` overloads on #5642 were trimmed to 4 (update write-back only) over three rounds, each group questioned in turn. **Don't grow core builder API for a helper-only fix** above is the same preference applied to core surface.

**Options, generators and provider defaults nobody asked for wait for a request.** When a fix tempts a new knob, ship the slice the task needs and offer the knob as a deferred follow-up; when something is deliberately left out, the readme states the limit and invites a feature request. This bounds surface, not defects — a real defect is still fixed in full. (#5640 review walk, 2026-10-11: a Guid v7 generator option, `IdentityOptions` beyond `SchemaVersion`, and a DB2 4K-page key-length default were all declined; the readme states that only `SchemaVersion` is honoured.)

### A member that desugars to what the caller could already write is an alias — keep only what the language cannot express

The rule above bounds how much surface to propose; this one names the surface that should never have been proposed. When an API member's implementation is "build the expression the user would have written by hand", it buys characters and costs a public contract. Keep the part that carries something C# genuinely cannot: type **erasure** (differently-typed generic lambdas in one `params` array), or **inference** the caller cannot recover (type arguments of a generic type reached through a static member — unnameable for an anonymous type, which is why a factory-lambda parameter exists at all). Delete the rest.

Three costs that make an alias worse than neutral, all of them real on the case below: a convenience overload accepting a broader type than its body supports turns a **compile error into a runtime throw**; a wrapper that "helpfully" reshapes its argument becomes a *second* mechanism for one behaviour, which then needs its own tests and its own row in a design record; and every member is a `PublicAPI.Unshipped.txt` line plus a doc comment that has to stay true.

(#1475 paid this twice. `IPivotBuilder` was deleted at design time once its SQL measured byte-identical to a hand-written `GroupBy` + ternary. The `PivotCell.Sum/Min/Max/Avg/Count` wrappers survived that pass as "one mechanism and five conveniences" and were deleted a milestone later on the same argument: ~50 lines of reflection re-deriving what the compiler resolves in `rows => rows.Sum(x => x.Amount)`, `Sum`/`Avg` throwing `LinqToDBException` where the lambda form is a compile error, a redundant nullability mechanism, and 18 `PublicAPI.Unshipped.txt` lines where 5 do. The erasure carrier and the factory lambda stayed — those are the two things the language cannot do.)

### No public overload that callers can reach only by spelling out its type arguments

A generic overload whose type arguments cannot be inferred from the call — `user.Roles<AppRole, string>()`, where the receiver says nothing about `AppRole` — is not added: nobody wants to write the type list at every call, and the overload buys nothing over the user's own code. Document how users declare the typed member themselves instead (for navigations: association properties on their own subclass). Maintainer, #5640 review round 8.

### New API parameters take the weakest useful type

For a **new** public API parameter, prefer the weakest useful type — `IEnumerable<T>` over `T[]` — and fold an optional second dimension into `params` so two overloads collapse into one. Materialize to an array inside the method for query-cache stability.

An **already-shipped** parameter type can't change (an existing `params Type[]` overload stays), but a new sibling is free to use the weaker type. On #5525 this collapsed `IgnoreFilters(string[])` + `IgnoreFilters(string[], Type[])` into a single `IgnoreFilters(IEnumerable<string> filterKeys, params Type[] entityTypes)`.

### Annotate new public API with JetBrains contracts: `[InstantHandle]` and `[Pure]`

A delegate or `IEnumerable<T>` parameter that the method enumerates or invokes before it returns, and never stores, carries `[InstantHandle]` — without it ReSharper/Rider warn about captured and modified closures at every call site. A parameter that *is* stored for later (a name factory kept in a template and invoked at build time) must not carry it. A method that returns a new instance and leaves its receiver unchanged carries `[Pure]`, so discarding the result is an IDE warning rather than a silently dropped step — the shape that bites is an immutable builder chain inside a `Func`, where `c.Cell(a); return c.Cell(b);` loses the first call. LINQ operators already carry `[Pure, LinqTunnel]`. (#5708: `SelectDynamic`'s `nameSelector` and `PivotCells.Cell`.)

### Throw when a provider can't honour the contract — don't degrade to best-effort

When a provider cannot honour an API's documented contract, make the API **throw / report unsupported** for that provider rather than silently falling back to a best-effort heuristic. A path that can't guarantee the contract returns misleading results, which is worse than an explicit failure.

Prefer the **broad** throw over the narrow one: on #5643 `UpdateOptimisticWithRefresh`, a no-rowcount `SELECT` fallback mutated the entity yet returned the documented `0`-means-concurrency-failure sentinel, and the verify-by-written-columns fallback was itself unreliable (async ClickHouse mutations read pre-apply). The resolution was to throw `LinqToDBException` — *before* executing any `UPDATE` — whenever the provider supports neither `OUTPUT`/`RETURNING` nor a reliable affected-rows count, deleting the whole best-effort path. Maintainer: *"such databases too broken to use concurrency api — we shouldn't try to do best-effort when it is not guaranteed."*

### Refuse a query whose rows can't be guaranteed

When the engine can't guarantee a query's result, throw instead of returning wrong or duplicate rows, also in a minor release and also when the query happened to work before. *Behavior is part of the public-API contract* protects correct results, not rows the engine can't vouch for. Shapes that are provably correct must keep working: list them, measure them on master, and exempt them. (#6581: `Distinct()` over a value computed on the client is refused, except when the row already holds every column the value reads, or when a nested `Distinct()` ends in a list.)

### A CLR type in a user-facing message is spelled as C# writes it

Format a `Type` in an exception message with `type.DisplayName(fullName: false)` (`Internal/Extensions/SharedTypeExtensions.cs`), which gives `DateTime?`, `decimal?` and `List<int>`. `Type.ToString()` and a `{0}` placeholder over a `Type` give `` System.Nullable`1[System.DateTime] ``, and `Type.Name` gives `` Nullable`1 `` / `` Row`1 ``: none is what the caller wrote (#5708 round 6: `Error_NoDynamicColumnsStore` used `Type.Name`). Test the message with a nullable or generic type, since a plain class (`Uri`) hides the difference. (#5708 round 5: `Error_PivotCellType` over `Get<DateTime?>`.)

### Classify a driver exception by type *name*, never by `is` — the remote path re-wraps it

`DmlServiceBase.IsTableNotFoundExceptionCore` and anything else that recognises a driver's error must match with **`TypeOrMessageContains(exception, "SomeException")`**, not `exception is SomeException`. The remote (`LinqService`) transport wraps every exception — `Grpc.Core.RpcException : Status(Detail="System.InvalidOperationException: …")` — so a concrete-type test matches on the direct path and silently fails on the remote one. `TypeOrMessageContains` exists for exactly this, and its sibling `HResultMatches` says so in its own doc comment ("the remote-transport message wrapper").

The failure shape is what makes this expensive: the direct half of the suite is green, so the provider looks fine and the remote failures look like a *remote* defect. On #5956 a `exception is InvalidOperationException` arm accounted for **~1 100 of a first run's 1 440 failures** — 84% — and the direct-context count never moved across the fix. Two corollaries:

- **Run the remote contexts before drawing any conclusion about a new provider.** A triage that starts from the direct failures, or from a run that excludes `.LinqService`, reports a provider in far worse shape than it is.
- **Exception *type* is not a layer boundary for an embedded engine.** A managed in-process engine raises BCL types from its own code — LibRed throws bare `NotSupportedException` and `InvalidOperationException` — so a BCL exception is not evidence the failure is linq2db's. Read the stack before attributing it. (Same PR: `Cannot UPDATE/DELETE the derived table` was read as linq2db refusing to lower an update; the stack said `LibRed.Engine.Execution.StatementExecutor.TargetTable`.)

The test-side counterpart is already covered — see [`testing.md`](testing.md) → *`[ThrowsForProvider]` covers the `.LinqService` context, and tolerates the remote wrapper*.

### Provider adapters read driver members through `TypeMapper` wrappers, never reflection

A `*ProviderAdapter` reaches a driver member by declaring a `[Wrapper]` class — plus a `[Wrapper]` enum for a driver enum, members and values copied from the driver — and building the accessor with `typeMapper.Type<W>().Member(p => p.X).BuildGetter<DbParameter>()` / `BuildSetter`. Not a hand-built `Expression.Property` over `Type.GetProperty(name)`, and no other reflection. Precedents: `SqlCeProviderAdapter`, `MySqlProviderAdapter`, `YdbProviderAdapter`. (Maintainer review on #6198.)

### A TFM gate may withhold a feature, never recognition of unchanged source

The `netstandard2.0` asset is not only a .NET Framework / legacy build. **Modern runtimes load it too**, in two ways:
- an app references linq2db through a netstandard2.0 library (#6067: a net10 / net48 project);
- every time the lowest modern TFM is removed, apps still on that runtime fall back to ns2.0. Dropping net6 did this to net6/7 apps, and dropping net8/9 does it to theirs.

So code behind `#if NETx_0_OR_GREATER` / `SUPPORTS_*` / `ADO_*` (or `#if !NETSTANDARD2_0`) is code those apps lose. Decide what that costs by class:

| Class | Example | Policy |
|---|---|---|
| **Hard fail**: source that compiles against *every* supported TFM (net462 included) throws at runtime on the ns2.0 asset, because a modern compiler or BCL binds it to a different member or a driver returns a different type for it | #6067: C# 14 compiles `array.Contains(x)` to `MemoryExtensions.Contains(ReadOnlySpan<T>.op_Implicit(array), x)`, recognised only under `#if NET8_0_OR_GREATER`. Npgsql 10 returning `DateOnly` for a `date` column read into `DateTime`, converted only under `SUPPORTS_DATEONLY` | **Must work on ns2.0** |
| **Provider discovery**: a gate on assembly names, probe lists, factory lookup | SAP HANA probing only `Sap.Data.Hana.Core.v2.1` on ns2.0 | **Make it work on ns2.0**: costs nothing, saves a "provider not found" |
| **Feature parity**: opt-in modern types and APIs | `DateOnly`/`TimeOnly`, `DistinctBy`/`LeftJoin`, `Half`/`Int128`, async ADO overloads | **Gate freely**; ns2.0 support only on user request. A user can usually close the gap with `MappingSchema` converters |

The test for the first row: *would the same source compile on net462?* If it does and works on the net build, the ns2.0 build must not throw on it.

**Fix shape:** recognise the shape at runtime instead of compiling it out. Match the member by name and the declaring type by `FullName`, not `typeof` (`ValueTaskToTaskMapper.cs`, `ExpressionBuildVisitor`'s `op_Implicit` / `` "ReadOnlySpan`1" `` pattern), or resolve the type with `Type.GetType` and build the expression by reflection (`SqlServerDataProvider`'s `System.Text.Json` branch). A type that ns2.0 polyfills internally (`Index`, `Range`, `IsExternalInit`) is *not* the BCL type on a modern runtime, so it too must be matched by name.

**Verification.** CI never runs the ns2.0 asset, so a fix is green on every leg before *and* after the change. Prove it red locally with `worktree-test.ps1 -LinqToDBAsset netstandard2.0 -Tfm net10.0`, which runs the tests against linq2db built with the ns2.0 define set; see [`testing.md`](testing.md) → *Running against the netstandard2.0 asset*. No CI leg for the ns2.0 asset is planned: on modern runtimes it is low-priority support logic, so a review suggestion to add one is declined, not filed as an issue (#6092).

#### NativeAOT is a satellite-package target, not a core one

Only packages that declare `IsAotCompatible` are AOT targets: `LinqToDB.Extensions` and the `LinqToDB.Remote.*` clients and servers (small, or meant to run in WebAssembly). Core `LinqToDB` declares neither `IsAotCompatible` nor `IsTrimmable`, and making it compatible needs extensive annotation work. AOT fixes in past release notes were best-effort, not a support commitment. So a failure mode that exists only under NativeAOT in core (a value-type `MakeGenericMethod`, a reflection lookup the AOT compiler can't see) is not a review finding or plan objection by itself. (#6092 critic round 3)

#### Removing or bumping the lowest TFM

A change that removes or raises a modern TFM in `<TargetFrameworks>`, or narrows a feature macro in `Directory.Build.props`, moves a population of apps onto the ns2.0 asset. Before it merges:

1. **List** the gates those apps lose: `.claude/scripts/tfm-gate-inventory.ps1` prints every TFM-gated block in `Source/` by file and macro.
2. **Classify** each by the table above. Most are feature parity; only the first two rows need work.
3. **Sweep**: run `Tests/Linq` on SQLite with `-LinqToDBAsset netstandard2.0`. A `MissingMethodException` is a feature-parity gap (the tests call net-only API); any other red is a candidate hard fail.
4. **Record** the result (classified hard fails and provider items, or "none") in the PR body, and file each actionable item as its own issue.
5. **Sweep the non-code places that name the TFM**, which no build fails on: `docs/source/docfx.json` and `toc.yml` (a metadata entry for a deleted project fails the docs build's `-WarningsAsErrors`), every packed `readme.md` (`git grep -n -E "net(8|9)\.0|\.NET (8|9)" -- "*.md"`, with the TFM's numbers), the buckets of `Data/Setup Scripts/UserDataProviders.json` and `UserDataProviders.json.template`, and comments in `Directory.Packages.props`. The PR's `docs` workflow must be green, not only `build`. (#5942: all three were found by review, the docfx one after the docs job had been red for days.)
6. **Ignore the dropped TFM in package validation, and regenerate the API baselines in the same PR.** CI packs with validation, so this can't wait for the release. Add the TFM to `PackageValidationBaselineFrameworkToIgnore` in every project whose pack reports it, then run `/api-baselines`. EF3, EF10 and EF11 share one `CompatibilitySuppressions.xml`, so a row only one of them needs fails the other two: ignore the TFM in that project instead of keeping the row. Until a release with the new TFM becomes `BaselineVersion`, the new asset is compared only with the package's other assets. (#6755)

**Raising the .NET Framework floor does the same to .NET Framework apps below it**: they move from the .NET Framework asset to ns2.0. Steps 2 and 4–6 apply, with these differences:

- The gates to list are `#if NETFRAMEWORK`, `#if !NETFRAMEWORK` and `#if !NETSTANDARD2_0`: `git grep -n -E "NETFRAMEWORK|NETSTANDARD2_0" -- Source`.
- Provider discovery is the likely loss, because .NET Framework clients have their own assembly names and are often installed on the machine only. `Assembly.Load` with a short name doesn't search the GAC, and the `DbProviderFactories` fallback in `Tools.TryLoadAssembly` is compiled out of ns2.0.
- **A workaround for .NET Framework is the other loss, and it can store wrong data.** Write one classified line per hit of that grep. A guard whose other arm does something different (a literal converter, a bulk copy value conversion, attribute equality) is a hard fail candidate until its ns2.0 arm has run on .NET Framework; a comment saying why the arm exists is not a measurement. (#6755: `Guid` literals threw on Access, and ClickHouse bulk copy stored a `byte[]` as the text `System.Byte[]`. The inventory had listed the first as "unprobed" and missed the second.)
- **A default that only the .NET Framework build assigns is the third loss.** A companion package that has the type doesn't replace it: check what assigns the value in ns2.0, and run an app without extra code. Then correct the docs that say .NET Framework needs none. (#6755: `DataConnection.DefaultSettings` is null in ns2.0, so `app.config` is not read. The plan had "supplied by linq2db.Compat", which only has the section class.)
- Prove both on the .NET Framework runtime with the real DLLs: `.claude/scripts/netfx-asset-probe.ps1 -Probe <snippet.ps1>` runs one snippet with the released `net4x` and `netstandard2.0` assets, plus a built DLL through `-Dll`. It needs no database: create each provider adapter, or call the converter. The `net4x` arm is the control, and a faulty arm has to disagree with it. (#6756: SAP HANA and DB2 worked on the first and failed on the second.) `worktree-test.ps1 -LinqToDBAsset netstandard2.0` can't show these faults, because it runs on modern .NET.
- A package whose only target is .NET Framework stops installing (`NU1202`). Name it in the PR body.
- **Scan the API surface, don't read for it.** `.claude/scripts/netfx-api-scan.ps1 -LibRoot <folder with the built netstandard2.0 DLLs> -Version v4.6.2,v4.7,v4.7.2` lists every framework member the libraries reference that a .NET Framework version lacks. The later version is the control. (#6755: 4.6.2 to 4.7.0 have no `Enumerable.Append`, which the Oracle `CASE` conversion called in the ns2.0 build.)

**Any TFM bump: take the name from one place.** A literal that means "our .NET Framework target" or "the lowest supported .NET" is replaced by its property, not by the next version number:

- Project files and T4 templates use the `Build/TargetFrameworks.props` properties. The Visual Studio T4 host expands `$(Property)` in directives and in the argument of `Host.ResolveAssemblyReference(...)`, not in other code of a template, so build the whole path inside that call.
- A GitHub workflow uses its `NETFX_TFM` env variable, and gets one when it has none. The Azure templates use `netfx_tfm`.
- Comments, messages and docs say `NETFX` or `.NET` unless the version is the point (what a package or an API supports, a list of real targets).
- Finish with `git grep -n <new name>` over the whole repo, `.github/` included, and give a reason for each literal left. "It is a CI file" is not one. (#6755: the maintainer's review had to ask for each of these, and `build.yml` still had a literal after the first round.)

#### Adding a .NET major TFM: re-check the ban lists

RS0030 bans by documentation ID, so **per overload**. An ID without a parameter list (`M:N.T.Method`) matches nothing and raises no error, so list each overload's full signature, with generic methods spelled ``` M:N.T.Method``1(System.Action) ```. (#6330: measured on BannedApiAnalyzers 5.6.0; eleven parameterless IDs flagged none of 19 banned calls.) A new .NET major adds overloads and C# overload resolution often prefers them: .NET 9's `params ReadOnlySpan<object?>` twins moved every 4+-argument `string.Format` off the banned `object[]` overload, silently. A change that adds a .NET major to `<TargetFrameworks>` (net10 → net11) must, before it merges:

1. **List** the gaps: `.claude/scripts/banned-api-overloads.ps1 -RefDir <new ref pack> -BaselineRefDir <previous ref pack>` (`<dotnet>\packs\Microsoft.NETCore.App.Ref\<ver>\ref\net<N>.0`) prints, for every banned member in every tracked `BannedSymbols.txt`, the same-name overloads no entry covers; `newInTarget` marks the ones the new TFM added.
2. **Classify** each `newInTarget` gap: the same hazard as its banned twin (culture-sensitive formatting or parsing, current-culture comparison, a reflection invoke that skips `TargetInvocationException` unwrapping) → ban it beside the twin with the same message; the sanctioned alternative the message names (`IFormatProvider`, `StringComparison`, `char` / `Rune`) → leave it. Older gaps of the same hazard count too: the check first ran on the .NET 11 PR ([#5942](https://github.com/linq2db/linq2db/pull/5942)), which is what found the .NET 9 span twins.
3. **Build** `-c Release` for the new TFM, so each added ban either passes or exposes the call sites that already bind to the new overload.
4. **Record** the added entries, or "none", in the PR body.

#### Adding a .NET major TFM: code already gated on it has never compiled

An `#if NET<N>_0_OR_GREATER` block that reaches master before TFM N is in `<TargetFrameworks>` is compiled, and run, for the first time by the PR that adds N. Treat every such block as untested: list them (`git grep -n "NET<N>_0_OR_GREATER" origin/master -- Source`) and give each one a test in that PR before trusting it. (#5942: master's `Queryable.FullJoin` arm never matched, because .NET 11 ships `FullJoin` only with an optional comparer, so every call has six arguments, and it left both join sides non-nullable.)

#### Bumping the SDK or the latest TFM: update the scanner image

`.oss-scanner/Dockerfile` builds the image for the OSS Scanner, and no CI job builds it, so a bump leaves it broken with every check green. A change to the SDK major in `global.json` or to `LatestTargetFramework` in `Build/TargetFrameworks.props` updates it in the same PR:

1. **The base image** (`FROM mcr.microsoft.com/dotnet/sdk:<N>.0`) satisfies `global.json`.
2. **The latest TFM** is spelled three times: the bucket of the inline `UserDataProviders.json` (`NET<N>0`), the `Tests/Testing/net<N>.0` path in `linq2db-oss-test`, and the comment above the scripts. `-c Testing` builds only that TFM, so an old path does not exist.
3. **Build the image** from the root of a clean checkout (`docker build --progress=plain --output type=cacheonly -f .oss-scanner/Dockerfile .`) and read the smoke run in its log: a failing smoke test prints a warning and does not fail the build. `cacheonly` runs every step without saving the 7 GB image, which can take longer than the smoke run. When the image was not built, the PR body says so.

(#5942 moved the repo to .NET 11 and left the image on .NET 10; found seven weeks later.)

#### net11.0 runtime-async needs a separate browser-wasm build

The root `Directory.Build.targets` compiles every net11.0 target with `runtime-async=on`. Mono, the default browser-wasm runtime and so every Blazor WebAssembly app unless it sets `UseMonoRuntime=false`, cannot run those methods (`Runtime Async is not supported on this platform`, or `InvalidProgramException`). A package a browser app can load therefore sets `PackBrowserWasmAsset=true` and ships a second net11.0 build, without runtime-async, at `runtimes/browser-wasm/lib/net11.0`. Today that is `linq2db` and the `Remote.HttpClient.Client`, `Remote.SignalR.Client` and `Remote.Grpc` packages, and `Build/Azure/scripts/verify-browser-wasm-asset.ps1` checks them after pack. NuGet cannot tell Mono from CoreCLR, so CoreCLR browser apps load the same build. The browser asset is permanent design, not a workaround awaiting Mono: Mono is not expected to gain runtime async, so don't propose re-verifying Mono to drop it.

Two consequences. A new browser-reachable package, or the first `async` method in one that lacks the property (`Extensions`, `Compat`, `Tools` have none today), needs `PackBrowserWasmAsset` and an entry in the verify script. A repo project that consumes linq2db for a browser app passes `BrowserWasmAssetBuild=true` on every edge to it, or globally, because the SDK adds transitive project references bare. (#5944)

#### Comments in `BannedSymbols.txt` are `//` lines, never `#`

The banned-API analyzer starts a comment at `//` **anywhere on a line**, and has no `#` comment. A `# avoid culture-dependent calls` line is read as a symbol that resolves to nothing, and is ignored. A `# https://github.com/...` header is cut at the URL's `//` to the symbol `# https:`. Two such headers are then the same symbol, and every TFM's Release build fails with `RS0031: The symbol '' is listed multiple times`, reported at the **older** header's line. Write section headers as `// ...` lines; a URL is fine there, because the line is already a comment. (#4314: a new `# https://github.com/linq2db/linq2db/issues/4314` header broke the build at the existing `# https://…/5188` line.)

### `IsDependsOnSources` ignore-set doesn't cover field/column refs

`QueryHelper.IsDependsOnSources(expr, onSources, sourcesToIgnore:)` applies `sourcesToIgnore` only on the **direct `ISqlTableSource`-element** match path. The `SqlField` / `SqlColumn` paths — how predicates actually reference tables — check `OnSources.Contains(field.Table)` / `Contains(column.Parent)` **without** consulting `sourcesToIgnore`. So `sourcesToIgnore` does *not* subtract a table a predicate reaches through a field, and `IsDependsOnSources(pred, [t], sourcesToIgnore: [t])` still returns true.

To ask "does this expression depend on any source *outside* a given subtree" — e.g. is a join predicate purely right-side, in `SelectQueryOptimizerVisitor.MoveJoinConditionsToWhere` — use **`QueryHelper.IsDependsOnOuterSources(expr, currentSources: <subtree sources>)`**, which collects `field.Table` / `column.Parent` and excepts `currentSources` at the field level. Reaching for `IsDependsOnSources(..., sourcesToIgnore:)` here is a dead end.

### Interchangeable columns are compared by how they are read, not by mapping schema

Code that lets one column stand in for another (merging a self-join, reusing a key, sharing a union slot) must not compare the two `MappingSchema`s. Schema equality is `ConfigurationID`, so any difference counts, also one unrelated to the column. `CreateTempTable` with its own mapping adds a schema that differs only in metadata, and a whole-schema check then turns the optimization off wherever that schema meets the context's own.

Compare what the reader applies: `ColumnDescriptor.ReadsLike` for two descriptors of one member, `MappingSchema.ReadsLike(other, type)` for one type. A value is read as its column's type and then converted to the requested type, both with the column's schema, so check both types; a cast such as `(int)enumColumn` makes them differ. Set-operation pairing has its own limits: [`dead-ends.md`](dead-ends.md) → *reading set-operation branches through each handle's own schema by schema identity*. (#6145, which adds both `ReadsLike` methods: four whole-schema checks kept self-joins that master removes.)

### A `SqlParameter` is shared by every usage — change one usage through a per-usage node

`ParametersContext` reuses one `SqlParameter` instance for every usage of a captured value, so a property set on that instance applies to all of them. Setting `IsQueryParameter = false` to inline the value at one position also inlines it in every other usage, such as a WHERE predicate on the same variable. That loses parameterization and plan reuse, and on a Transform pass it writes into the cached statement. Change a single usage by replacing the node at that position:

- cast: `QueryHelper.EnsureParameterCast`
- inline: `QueryHelper.MarkAsNonQueryParameters` / `SqlParameter.WithIsQueryParameter(false)`, whose copy keeps `AccessorId`, so `SqlParameterValues` still resolves its value per execution

Then rebuild the parent node. Reviewer consequence: flag any assignment to a `SqlParameter`'s `IsQueryParameter` (or other properties) inside a visitor or convert override. `ConvertCoalesceToBinaryFunc(supportsParameters: false)` still does this in place and is the known exception. (#5978: an Informix CASE inlining fix mutated the shared parameter; Copilot caught it, and `InformixTests.DateParameterInCaseStaysBoundElsewhere` pins the WHERE usage.)

### `is SqlParameter` also matches an inlined value

With `InlineParameters`, a captured value stays a `SqlParameter` with `IsQueryParameter = false` until the SQL builder writes it as a literal. A convert-visitor rule whose reason is the bound marker (the server cannot type `?`, the driver binds by position) therefore matches `SqlParameter { IsQueryParameter: true }`, after `QueryHelper.UnwrapNullablity`. Without that condition it also rewrites the SQL of literals, which the server accepts. Rows don't show the difference, so test the inlined case too and compare its SQL. (#6925: DB2 refuses `CHAR(?, 1)` and accepts `Char('F', 1)`; the first version of the fix changed both.)

### `SetDefaultFromEnumType` is keyed on the exact type — unwrap `Nullable` before asking

`Converter.GetDefaultMappingFromEnumType(schema, typeof(T?))` passes the nullable type on to `GetDefaultFromEnumType`, so a registration for `T` is missed and the answer falls back to the underlying type (`int?`). A caller that needs the registration unwraps first, as `ExpressionBuildVisitor.VisitUnary` and `ExpressionBuildVisitor.TryGetRegisteredEnumCast` do. (#6277: an `ApiGender?` parameter reached the database as its ordinal while `ApiGender` was mapped.)

### Convert-visitor overrides run per node — no allocation on the no-op path

A `Convert*` / `Visit*` override in a provider's `SqlExpressionConvertVisitor` runs for every node of its type in every query, and almost every call is a no-op. Decide whether the rewrite applies with an allocation-free pass over the node's existing children. Allocate arrays or lists, or rebuild the node, only once the rewrite is known to apply. Collecting the children into a fresh array before deciding is a per-node cost on every query. (#5978: `ConvertSqlCaseExpression` copied every CASE's results into an array before checking for the one shape it rewrites.)

### A visitor over the user's expression tree inherits `ExpressionVisitorBase`

`LinqToDB.Internal.Expressions.ExpressionVisitorBase` is public and its `Visit` goes through `StackGuard`, so a deep tree continues on another thread or ends in `InsufficientExecutionStackException`, which can be caught. A visitor that inherits the BCL `ExpressionVisitor` ends the process with a stack overflow instead. This holds for the add-on packages too. The base also visits Linq To DB's own nodes (`ChangeTypeExpression` and others) through typed methods: they no longer reach a `VisitExtension` override, so check that the visitor may descend into them. (#6830: the F# visitor inherited the BCL class, and a query filter with thousands of conditions ended the process.) A handler around a nested `Visit` that falls back on any exception must let `InsufficientExecutionStackException` through; otherwise a deep tree can silently get the fallback result. (#6830, read from the code, not run: the fallback of the F# group-join flatten is a shape that loses rows.)

### The BCL visitor rejects an operand whose type changed

`ExpressionVisitor.VisitUnary` and `VisitBinary` validate the node they rebuild. When the visited operand has another type, they can throw `InvalidOperationException`: *"Rewriting child expression from type … is not allowed"* or *"Rewritten expression calls operator method …"*. `node.Update(...)` has no such check and resolves the conversion again, so an override that retypes an operand on purpose returns `node.Update(visitedOperand)` instead of calling `base`. `Expression.Lambda`, `New` and `Bind` validate types as well.

So a query whose rewritten operand has another type may never have worked. Run it on master before calling it a regression. (#6268: a critic and the session both read `(int)Sql.Property<object>(x, "Usd")` over a `decimal` member as a plain numeric cast on master. It threw there.)

### A rewrite the projection finalizer can re-enter must recognise its own output

Projection finalization (`ExpressionBuilder.QueryBuilder.cs`) loops `Visit` + `TranslateExpression` until the result is reference-equal to the input, so any rewrite installed where that visitor can re-enter is applied **once per pass**, not once. A non-idempotent one grows the tree each pass and dies as a `Stack overflow` inside `ExpressionEqualityComparer.GetHashCode` — which reads as an unrelated hashing bug. Make the rewrite return early on its own output; an existing marker is the cheap carrier (`MarkerExpression.PreferClientSide` around the result, plus an early return when it is already set — stripped before materialization). Verify convergence with a full run, not a single query: the growth only shows once the loop iterates. (#5929)

### An optimizer-visitor rewrite returns `VisitReplacement(NotifyReplaced(new, old))`

A `Visit*` override in `SqlExpressionOptimizerVisitor` that builds a new node returns it through `VisitReplacement(NotifyReplaced(newNode, element))`, never bare. `NotifyReplaced` records the replacement in `SqlQueryVisitor`'s transformation info, which keeps a shared element pointing at the new node. `VisitReplacement` re-visits the new node, so the remaining folds apply to it. A bare return skips both. Returning an existing child (`element.TrueValue`) needs neither.

```csharp
// not this
return new SqlConditionExpression(nested.Condition, a, b);

// this
var newConditionExpression = new SqlConditionExpression(nested.Condition, a, b);
return VisitReplacement(NotifyReplaced(newConditionExpression, element));
```

The output must still not match the rewrite's own condition, or the re-visit recurses (next section). (#6461 SUG001: the nested-condition fold returned a bare node, following the pre-PR swap arm, which #6255 had already flagged.)

### A convert-visitor rewrite must not match its own output

`SqlExpressionConvertVisitor` visits a replaced node again (`VisitSqlBinaryExpression` / `VisitSqlUnaryExpression`: `Visit(Optimize(NotifyReplaced(new, old)))`), so a `Convert*` override whose output still satisfies its own condition recurses until the stack overflows, which kills the test host instead of failing a test. Shape the output so the key cannot fire on it: a function or a template, a node with another operation string (`//`, `DIV`), or an inner node typed so the condition reads false — a `ulong`-typed operator under `CAST(… AS SIGNED)`, a decimal-typed `/` under `Trunc(…)`. Key on `SystemType`, not `DataType`: LINQ-built binaries carry `DataType.Undefined`, and the remote serializer keeps only `SystemType` for binary and unary nodes. (#6427: the `IntegerDivide` hook and the MySQL / YDB signed-bitwise lowering.)

The output must not fire the rewrite again in a **parent** whose operand it is, either: checking the replaced node alone does not cover the enclosing node that visits it next. (#6450: SQLite cast the already-`REAL` dividend of a nested division a second time.)

**A hook whose default says "the dialect already gives the C# semantics" is checked per CLR type in its key against the provider's mapped DB type.** `SystemType` decides what C# means; the resolved `DataType` decides what the server does — `ulong` renders as bare `Decimal` on most providers, and an `int` member can be stored as `DECIMAL`. "Key on `SystemType`" above governs the rewrite's own key, not whether storage can be ignored. (#6450: the default-`null` providers were asserted to truncate from the CLR type alone; `ulong` and `DECIMAL`-stored `int` division kept the fraction there.)

**A normalization every provider must see runs before the provider dispatch, not in a base arm.** Provider `ConvertSql*Expression` overrides rewrite operators before calling base (Access `BAND`, ClickHouse `bitAnd`, DB2 / Firebird / SAP HANA `BITNOT`, …), so a fix in the base `& | ^` or `~` arm never reaches them. Put it in `VisitSqlBinaryExpression` / `VisitSqlUnaryExpression` ahead of the `ConvertSql*Expression` call, with a virtual for the providers that opt out. And never return a re-visited node carrying a cast that a provider strips (Access drops integer casts in `ConvertConversion`): the cast comes back on every pass, which is the same recursion as above — hand the cast operands to the hook instead. (#6450: critic rounds 1 and 3 refuted per-arm placement; the stripped-cast loop was caught before the first run.)

### An emulation of a native function owns its NULL and edge semantics

Wrapping a native function in an emulation (`CharIndex` with a start over `Substring`, `IndexOf` over `CharIndex`) inherits what the native call does with NULL and with out-of-range input, and that differs per provider. Measured on #6498 for the string searches:

| Native call | NULL argument / out-of-range input |
|---|---|
| Sybase ASE `charindex(sub, str)` | answers **0**, not NULL, when either argument is NULL (so does a `Substring` tail that went NULL) |
| SqlCe / Informix `CHARINDEX(sub, str, start)` | ignores a NULL start and searches from 1 |
| Access `InStr(start, str, sub)` (ACE and LibRed) | NULL start raises *Invalid use of Null*; a start below 1 raises *Invalid procedure call* |
| DB2 `LOCATE`, Firebird `POSITION` | refuse a start below 1; DB2 `LOCATE` / `SUBSTR` count bytes on a non-ASCII value (#6495) |
| YDB `Unicode::Find(str, sub[, pos])` | the needle must be non-optional — an `IF(… IS NULL, NULL, …)` guard does not narrow its type, so wrap it as `Coalesce(sub, ''u)`; the result is `Uint64?`, so `… - 1` on a miss wraps and fails mapping to `int` — `CAST(… AS Int32)` first |

So state the emulation's contract (0 for no match, NULL for any NULL argument) and test each clause on every provider that emulates it — a native answer is a hypothesis until a NULL-argument row has run there. The guard the engine uses is `NullWhenArgumentIsNull`, applied only to arguments that can be NULL.

### A template that wraps a nullable operand declares its nullability

A `SqlExpression` template built without a nullability type gets `ParametersNullabilityType.Undefined` and is not nullable through its operands, so `x IS NULL` over it folds to false. Give any template over operands `ParametersNullabilityType.IfAnyParameterNullable` — a wrapper, and an operator template such as MySQL's `{0} DIV {1}` too. (#6427: YDB's `BitCast(… AS Int32)` over a nullable column turned `(a | n) IS NULL` into `false`.) A rule written from one instance is swept across the same change's sibling sites. (#6450: the rule was written for YDB's wrapper while the MySQL `DIV` template, reused for every integer `/`, still had `Undefined`.)

A captured parameter always counts as nullable, so `IfAnyParameterNullable` over one adds a needless NULL check to every comparison. Where the other operand is a `SqlValue` or a `SqlParameter` that is not expected to be NULL (a zone name, a format), use `SameAsFirstParameter`, and `IfAnyParameterNullable` when it is computed. On YDB the choice also decides whether the value is unwrapped, so a bad constant fails loudly instead of answering NULL. (#5913: `SqlExpressionConvertVisitor.ZoneConversion`.)

### Internal AST APIs trust NRT — validation lives in factory extensions

Constructors and `Modify` methods on types under `LinqToDB.Internal.SqlQuery.*` (and peer internal AST namespaces) do **not** carry null / empty argument guards. Validation is the job of the factory extensions (`SqlExpressionFactoryExtensions.Concat`, peers) that provide the validated entry point for broader use; bare AST ctors trust callers to respect `<Nullable>enable</Nullable>` and pass sane parameters. Adding the same guard on the ctor duplicates the check at no benefit and adds noise NRT analysis would have already surfaced.

Reviewer consequence: do **not** flag missing constructor / `Modify` null-or-empty guards on a new AST type as a defect — `SqlConcatExpression`, `SqlCoalesceExpression`, and the rest of the peers follow this convention by design. Exception: when a caller path is genuinely unverified (data off the wire with no schema validation, etc.), surface the concern at the *caller*, not the AST type itself.

**Translators build nodes through the factory, never with a bare AST constructor.** A member translator creates its SQL through the `ISqlExpressionFactory` extensions (`SqlExpressionFactoryExtensions.Binary`, `Add`, `Mod`, peers), not with `new SqlBinaryExpression(…)`. When no overload takes the parameter you need, such as a precedence, add the overload to the extensions class and have the existing one delegate to it; don't bypass the factory at the call site. (#5969: `Binary(…, int precedence)` for native Access `^`.)

### Version-aware translators: derive a subclass, don't parameterize

When provider behavior depends on the database version, the repo's convention is to **create a version-specific translator subclass** and dispatch on `Version` in the data provider's `CreateMemberTranslator()`. Do **not** parameterize the base translator constructor with a feature flag — that's not how the codebase is structured.

Canonical pattern (SqlServer; same shape used by MySql 8/MariaDB):

```csharp
// In <Provider>DataProvider.cs:
protected override IMemberTranslator CreateMemberTranslator() => Version switch
{
    >= SqlServerVersion.v2022 => new SqlServer2022MemberTranslator(),
    >= SqlServerVersion.v2017 => new SqlServer2017MemberTranslator(),
    >= SqlServerVersion.v2016 => new SqlServer2016MemberTranslator(),
    ...
    _                         => new SqlServerMemberTranslator(),
};

// Source/LinqToDB/Internal/DataProvider/SqlServer/Translation/SqlServer2022MemberTranslator.cs:
public class SqlServer2022MemberTranslator : SqlServer2017MemberTranslator
{
    protected override IMemberTranslator CreateStringMemberTranslator() => new SqlServer2022StringMemberTranslator();

    protected class SqlServer2022StringMemberTranslator : SqlServer2017StringMemberTranslator
    {
        // override the methods that gained 2022 support
    }
}
```

Each subclass inherits everything from its lower-version parent and only overrides the methods whose translation actually changed in that version. When two providers gained the same capability in equivalent versions (e.g. MySQL 8 + MariaDB 10 both got `REGEXP_REPLACE`), the data provider's switch can route both versions to the same subclass — no need to create a dedicated subclass that just inherits with no body. A `MariaDB10MemberTranslator : MySql80MemberTranslator {}` empty-body class is non-idiomatic; collapse it into `MySql80 or MariaDB10 => new MySql80MemberTranslator()` in the dispatch instead.

### Access provider internals are LibRed's base too

The public Access provider classes (`AccessSqlExpressionConvertVisitor` and its siblings) are also the base of the LibRed managed-Access provider, which supports SQL native Jet/ACE lacks — window functions among it. An override that native Access cannot reach because `AccessDataProvider` flags the feature off is therefore not dead code: don't flag it as unreachable in review, and don't remove it. (#6203 NIT-1: `VisitSqlWindowOrderItem` with `IsWindowFunctionsSupported = false`.)

### Never branch provider logic on `ContextName`

`IDataContext.ContextName` defaults to `DataProvider.Name` but is **user-settable**, so it is not a provider identifier. Never branch provider or capability logic on it — no `ContextName.StartsWith("SqlServer")`-style matching, no capability lists keyed by context name. A renamed or custom-named context silently takes the wrong branch, with no error to show for it.

For a per-provider capability use a `SqlProviderFlags` bool (`dc.SqlProviderFlags.X`, and see the next section); for provider identity use the name on `IDataProvider`. (Applied on #5643: a `ConcurrencyOutputSupport` list keyed off `ContextName` was replaced by `SqlProviderFlags.IsUpdateOutputSupported`.)

### Shared code asks the SQL builder for provider syntax

Engine code shared across providers must not hard-code provider SQL syntax — parameter prefixes (`@`, `:`, `$`), positional `?`, identifier quoting. Ask the builder (`ConvertInline(name, ConvertType.NameToQueryParameter)` and the other `ConvertType`s) and `SqlProviderFlags` (`IsParameterOrderDependent`); a provider that accepts an alternate syntax overrides a virtual on its builder. (#6003: an unreferenced-argument check matched a fixed `@`/`:`/`?` list; reworked to `BasicSqlBuilder.IsParameterReferenced`, with PostgreSQL adding Npgsql's `@name`.)

### Dialect operator precedence lives in the builder's precedence table

The SQL builder decides every bracket from its dialect's `SqlPrecedenceTable` (`BasicSqlBuilder.PrecedenceTable`): one entry per operator string, prefix operator, predicate kind and template class. Operator AST nodes carry no precedence. When a provider ranks an operator differently, change its table entry (`SqlPrecedenceTable.Default.With(...)`, or `WithOrderedArithmetic()` for the usual order: prefix `-` above `* / %` above `+ -`, left to right. Measure it first: on SQL Server and SQL CE a prefix minus sits at the `+ -` level, and on Access `MOD` sits below `* /`) — don't add a precedence argument to a node, override a `Build*` emit method, or re-emit an operator under another precedence in a convert visitor. A version that ranks operators differently gets its own builder type (`PostgreSQL92SqlBuilder`). A `[Sql.Expression]` template's `Precedence` is its outer class: the builder brackets an argument below it. It also reads the template text around a placeholder: an operand of a `::` cast is bracketed, a whole item of a call (`f({0}, {1})`) renders bare, and a `-` before an argument that starts with a minus is separated from it. A placeholder under any other operator that binds tighter than the declared class is the template's job (`({0}) ^ 2`). When a dialect ranks an operator that templates of a class may hold above that class's entry (`~` in a `Unary` template on T-SQL, `@>` in a `Comparison` template on PostgreSQL), add a `SqlPrecedenceKeys.Template(<class>)` entry: check every class entry of a new table against every operator a template of that class can hold. (#6427, which replaced the `GetPrecedence` hook #6146 used.)

### A per-provider capability is a `SqlProviderFlags` bool plus a probing guard test

When a feature needs to know whether a provider supports something, expose it as a `SqlProviderFlags` bool set per-provider **and** add a test that probes the provider's actual runtime behaviour and asserts the flag equals the probe result. An unenforced flag is rejected — maintainer: *"adding flag when it is not enforced on implementation is not a good idea"* — because a bool nothing verifies drifts as providers change, silently. The probing test makes divergence fail loudly.

Adding a flag means updating, in `SqlProviderFlags.cs`: the property (`[DataMember(Order = N)]`, next free order), the `GetHashCode` chain, and the `Equals` chain — plus a `PublicAPI.Unshipped.txt` get/set entry. Then set it `= true` in each supporting provider's `*DataProvider` constructor. `IsUpdateOutputSupported` is the worked example.

### Moving a correctness transform to a shared stage needs a provider opt-out

A fold / cast / wrapper that exists because *most* providers reject the bare form is usually applied where a provider can still escape it — a convert visitor a provider overrides, a builder hook it replaces. Moving it earlier (to translation, or to a shared base) makes it **unconditional**, and providers that accepted the bare form start receiving output they don't need. Add a capability property alongside the transform and let those providers opt out, defaulting it to the conservative value so only providers with *evidence* opt out. Maintainer: *"I prefer to not have this case garbage generated if it is not needed."*

The evidence bar for opting a provider in is a green, value-asserting test on `master` showing the bare form worked there — not an inference that its type system looks permissive. Opting in on a guess trades redundant SQL for wrong SQL.

`IsMinMaxOverBooleanSupported` on `AggregateFunctionsMemberTranslatorBase` is the worked example (#5725): the `MIN`/`MAX`-over-boolean 1/0 fold moved out of `SqlExpressionConvertVisitor.ConvertSqlExtendedFunction` — which ClickHouse overrode and returned from without calling `base`, so the fold had never run there — into the translation stage, where nothing could escape it. ClickHouse's `Bool` is `UInt8`, so `max` applies to a comparison directly, and the relocation bought it a `CASE` for no gain. The flag defaults `false` (keep folding) and ClickHouse alone opts in. Related: [*A per-provider capability is a `SqlProviderFlags` bool plus a probing guard test*](#a-per-provider-capability-is-a-sqlproviderflags-bool-plus-a-probing-guard-test) — prefer a `protected virtual` on the translator base when the capability is consulted only at translation and needs no wire representation.

### Don't pioneer a provider feature with no cross-provider precedent

Before building a provider-specific translation, grep the other providers' translators for the same member or feature. Precedent → mirror it. No precedent → surface that and default to **not** building it.

Firebird 6 server-side `DateTime.ToString(format)` (`CAST … FORMAT`) was dropped on exactly this ground — no provider translates arbitrary date format strings server-side, every one falls back to client-side, so doing it for one provider would be a no-precedent, format-token-mapping lift with no cross-provider value. Maintainer: *"if it is not implemented by other providers - don't do it."* This is the provider-feature form of preferring the least-invasive resolution.

**Extra SQL text has built-in injection points — use them before an interceptor or raw SQL.** For a locking clause, an end-of-query fragment or a statement prefix, check `db.QueryHints` / `db.NextQueryHints` (appended after the final SQL, or prepended with a `**` prefix — `BasicSqlBuilder.ApplyQueryHints`), the `QueryHint` / `SubQueryHint` scopes and `TagQuery` before proposing a command interceptor, a custom provider or raw SQL. (#5706: Oracle `FOR UPDATE` drew an interceptor-plus-`TagQuery` design and a raw-SQL one before `NextQueryHints.Add(...)` was pointed out.)

### A cross-provider capability found mid-PR becomes its own feature request

When work on a provider-scoped PR surfaces a capability that really spans providers, keep the PR provider-scoped and file the capability separately — describing the new API, which providers support it server-side, and the fallback. Firebird 6's `GEN_UUID(7)` suggested UUIDv7 support during #5483/#5485, but `Guid.CreateVersion7()` + a `Sql.NewGuid7` API is cross-provider; it was split out as #5646. This mirrors the *distinct shared-engine fix gets its own branch/PR* rule in [`AGENTS.md`](../AGENTS.md), applied to features rather than fixes.

### Use `MemberHelper.MethodOf` for expression-tree `MethodInfo` capture

When a translator needs a `System.Reflection.MethodInfo` to construct an `Expression.Call(method, args)` node (e.g. wrapping an accessor expression, or matching a target method in a rewrite), the codebase uses `LinqToDB.Expressions.MemberHelper`:

```csharp
static readonly MethodInfo _stringTrimEndCharArrayMethodInfo =
    MemberHelper.MethodOf<string>(s => s.TrimEnd((char[])null!));

static readonly MethodInfo _toValueMethodInfo =
    MemberHelper.MethodOfGeneric<Sql.IAggregateFunction<string, string>>(f => f.ToValue());
```

**A reflected BCL method goes in `Methods.System`** (`Internal/Reflection/Methods.cs`, beside `Object_ToString` and `String_ObjectsConcat`), whether it builds or matches a call; a private `static readonly` field like `_toValueMethodInfo` above is for a member of the consuming class or a linq2db-specific API. `_stringTrimEndCharArrayMethodInfo` and other existing private BCL fields are legacy, not precedent. (#6442 SUG001: `Convert.ToString(object, IFormatProvider)` captured as a private field in `ConvertBuilder`.)

`MethodOf(() => Foo(arg))` for static or instance methods reachable via expression; `MethodOf<T>(t => t.Foo())` when an instance receiver of type `T` is needed; `MethodOfGeneric<T>` strips the generic instantiation off the result. Don't roll raw `typeof(X).GetMethod(name, BindingFlags.NonPublic | BindingFlags.Static)!` — it's fragile, doesn't give compile-time validation that the method exists with the expected signature, and isn't the codebase pattern.

When **matching** a method-call node's identity (rather than constructing a call), register the `MethodInfo` in the shared `Methods.LinqToDB.*` registry (`Internal/Reflection/Methods.cs`, captured via the same `MemberHelper.MethodOf*` helpers) and compare with `node.IsSameGenericMethod(Methods.LinqToDB.…)` — the idiom used throughout the builders (`Methods.LinqToDB.ApplyModifierInternal`, etc.). Don't hand-roll `node.Method.DeclaringType == typeof(X) && node.Method.Name == nameof(...)`: string-by-name matching is fragile (no signature/arity check, breaks on overloads) and isn't the codebase pattern. Inside a nested `Methods.LinqToDB.*` class, fully-qualify the captured method with `global::LinqToDB.Sql.…` — a bare `LinqToDB.Sql` binds to the enclosing `Methods.LinqToDB` class, not the root namespace.

**In `Source/LinqToDB.FSharp`, a `GetMethod` on an F#-declared type needs `BindingFlags.NonPublic`.** The F# project reflects directly rather than through `MemberHelper`, and F# compiles the members of a `type private` / `type internal` as **assembly**-visible in IL even when the member itself is declared public — so the default `GetMethod(name)` binding (Public | Instance | Static) returns `null`. Pass `BindingFlags.Static ||| BindingFlags.Public ||| BindingFlags.NonPublic` explicitly. The failure is loud but badly misattributed: in a `static let` the resulting `nonNull` throws inside the type initializer, so *every* test that touches the assembly fails with `TypeInitializationException` pointing at an unrelated entry point (`FSharpQueryExpressionInterceptor.Instance`), which reads as a broken assembly rather than a null lookup. (Cost a full red cycle on #5701's `FreeVarMarker.Get`.)

### Check `Internal/Extensions` before writing a private type-shape helper

`LinqToDB.Internal.Extensions.NullableTypeExtensions` already carries `MakeNullable()`, `AsNullable()`, `UnwrapNullableType()`, `UnwrappedNullableType`, `IsNullableType` and `IsNullableOrReferenceType`, so a local `static Type MakeNullable(Type)` or `static bool IsNonNullableValueType(Type)` is a re-derivation of one of them — often as its negation, which is what makes the duplicate hard to spot by name. Same instinct as the `MemberHelper.MethodOf*` rule above: the reuse candidate is in `Internal/`, and a file outside that namespace reaches it with a `using`, not a reimplementation. (#5708 shipped both of those before review caught them.)

**The same holds for a `DataType` membership predicate.** `QueryHelper.IsDecimal` (and, from #6186, `QueryHelper.IsUnicode`) are the shared spellings. Before writing `DataType is A or B or C` inline, `git grep` the token set; a private local copy elsewhere is an extraction candidate for `QueryHelper`. (#6186: the Unicode test was spelled twice in the PR while `SqlExpressionOptimizerVisitor` held a local `IsUnicode`.)

**And for a CLR-type predicate.** `Internal/Extensions/NumberTypeExtensions` holds the numeric family as extension properties on `Type`, all nullable-unwrapping: `IsNumberType`, `IsIntegerType`, `IsFloatType` (which includes `decimal`) and `IsSignedNumberType` (which includes the floating types). A local helper over CLR numeric types is one of them or a composition of them, such as `IsIntegerType && IsSignedNumberType`. (#6450: SQLite `IsFloating`, YDB `UnsignedOf` and MySQL `IsSignedInteger` were written locally.)

**And for NULL.** A value that reaches SQL is NULL when it is `null`, `DBNull` or a null `INullable` (`SqlString.Null`), and `Internal/Common/Utils`'s `IsNullValue` extension tests all three; the value writer renders each as `NULL`. A NULL check on a provider or literal value goes through it, never `is DBNull` or `== null` alone, or a converter that returns the third spelling renders `x = NULL`. (A predicates fix used `IsNullValue` at five sites and a hand-written `is DBNull` at the sixth.)

**And for a predicate your own change writes twice.** When a change adds the same loop or predicate at a second site, extract the helper there, not at review. Re-check when a redesign commit adds sites: it copies from the first design's helper, and the copies drift in form before anyone compares them. (#6532 SUG002: `07d81cd53` copied `IsFromLessMergeCloning`'s "subquery column used more than once" loop into two new methods.)

**The mirror: don't add a general-looking helper on a framework type for one local need.** An extension on a linq2db builder reads as API even when it is `internal`, and it invites uses it was never designed for; mirror the private predicate the file already has and branch inline, even if that breaks a fluent chain. (#5640, 2026-09-19: `HasKeyLength(this PropertyMappingBuilder<…>, int?)` was rejected in favour of a sibling `IsStringKey<TKey>()` beside the existing `IsAutoIncrementKey<TKey>()` and a plain `if` in `DefaultMappings.cs`.)

### A reference-identity set over `Expression` needs the comparer spelled out

`new HashSet<Expression>()` / `new Dictionary<Expression, …>()` does **not** give you reference identity. `EqualityComparer<Expression>.Default` defers to the node's own `Equals`, and thirteen types under `Source/LinqToDB/Internal/Expressions/` override it — `ChangeTypeExpression`, `ConstantPlaceholderExpression`, `ContextRefExpression`, `DefaultValueExpression`, `SqlAdjustTypeExpression`, `SqlAggregateLifterExpression`, `SqlEagerLoadExpression`, `SqlGenericConstructorExpression`, `SqlGenericParamAccessExpression`, `SqlPathExpression`, `SqlPlaceholderExpression`, `SqlQueryRootExpression`, `SqlReaderIsNullExpression`. For those, membership is **structural**, and some are aggressively so: `ConstantPlaceholderExpression.Equals` compares only `ConstantType`, so any two placeholders of the same type are equal.

When the question you're asking is "is this the same node object", pass the in-repo comparer: `new HashSet<Expression>(Utils.ObjectReferenceEqualityComparer<Expression>.Default)` (`LinqToDB.Internal.Common`, `Internal/Common/Utils.cs`). Used verbatim that way in `Internal/Expressions/InternalExtensions.cs` and `Internal/Linq/Builder/DistinctBuilder.cs`. `System.Runtime.CompilerServices.ReferenceEqualityComparer` is .NET 5+, so it is not available on the `net47` / `netstandard2.0` legs.

Structural membership where identity was meant is silent — the set behaves correctly for the ordinary nodes and diverges only for those thirteen — so it won't show up in tests aimed at anything else. (Surfaced on #5841, where the extension-argument tracking set was created without the comparer.)

### `CanBeEvaluatedOnClient` does not reject every extension node

`ExpressionTreeOptimizationContext.CanBeEvaluatedOnClient` is often relied on to mean "no linq2db-internal node got in here", and it mostly does — `CanBeEvaluatedOnClientCheckVisitorBase` explicitly refuses `ContextRefExpression`, `SqlPlaceholderExpression`, `SqlQueryRootExpression`, `SqlGenericConstructorExpression`, `SqlEagerLoadExpression`, `SqlGenericParamAccessExpression` and `SqlErrorExpression`. But its `VisitExtension` fallback only sets `CanBeEvaluated = false` when the node's **`CanReduce` is `false`**; a reducible node has its `Reduce()` visited instead and can pass. `ConstantPlaceholderExpression`, `DefaultValueExpression` and `SqlAdjustTypeExpression` all reduce.

So "this path is unreachable because `CanBeEvaluatedOnClient` filters those nodes out" is not a sound argument for the reducible ones — check `CanReduce` before relying on it. (A subagent's reachability rationale on #5841 rested on the blanket reading and was wrong; the conclusion happened to survive for unrelated reasons.)

### C# 14 `extension(...)` blocks defeat signature-based searches

Extension members are increasingly declared inside an `extension(<Type> <param>)` block rather than as `static M(this <Type> x)`, so any search built on the `this`-parameter shape misses them completely. `git grep "Unwrap(this Expression"` and `git grep "static Expression? Unwrap"` both return nothing for `InternalExtensions.Unwrap`, which exists and is called across the tree. Search the **bare member name** first (`git grep -ln Unwrap`) and narrow afterwards. The failure mode is silent and actively misleading — an empty result reads as "no such member" — and it will spread as more of the codebase adopts the syntax. (Cost six consecutive failed searches in one `code-reviewer` pass on #5801, all hunting the same symbol; one broad `-ln` search would have replaced all of them.)

### SQL AST types live in `LinqToDB.Internal.SqlQuery`

The SQL query tree building blocks — `SqlFrameClause`, `SqlKeepClause`, `SqlExtendedFunction`, `SqlFrameBoundary`, `SqlSearchCondition`, and every other AST node used only during query construction, translation, and rendering — are library-internal. They are not part of the stable public surface. New AST types MUST go in the `LinqToDB.Internal.SqlQuery` namespace.

A handful of legacy AST classes still live under the public `LinqToDB.SqlQuery` namespace; some carry a `// TODO: v7 - move to internal namespace` marker acknowledging the debt. When a PR modifies one of those legacy AST types' signatures and ApiCompat flags it as a breaking public-API change, the correct fix is to **move the class to `LinqToDB.Internal.SqlQuery` in the same PR** — that repays the pre-existing design debt and removes the apparent public-API breakage in one step. Do **not** target a major-release milestone for what is really just internal AST evolution, and do not add the signature change to the suppression baseline as if it were an intentional public-API break.

This rule refines the `/review-pr` classification in [`api-surface-classification.md`](api-surface-classification.md): a `modified` or `removed` entry whose symbol is in `LinqToDB.SqlQuery` and targets a SQL AST type should be reviewed as a namespace-placement finding (fix: move to `Internal.SqlQuery`), not as a milestone-gated public-API-break BLK.

### LinqService has no cross-version wire contract

A mixed-version LinqService deployment — client and server on different builds of the same major — is **not** a supported configuration. Client and server are expected to be the same build, so the serialized layout in `Internal/Remote/LinqServiceSerializer.cs` carries no compatibility obligation across 6.x releases: changing, adding, or removing a field's token in the stream is not a breaking change, and no legacy placeholder is warranted to preserve an older payload's shape.

**This contradicts comments in the codebase, which is why it needs stating here.** Several `QueryElementType` members carry a `// TODO: appended here for v6.x LinqService wire-compat (enum ordinals are serialized as int)` marker. That rationale is inaccurate. The real reason those members are tail-appended is the **public-enum ABI**: `QueryElementType` is public API, so inserting mid-enum renumbers every later member and trips ApiCompat `CP0011`. The constraint is real; the stated reason for it is not. Treat a wire-compat argument sourced from those comments as unfounded — on PR #5723 it produced a bot finding, and an agent review rated it a blocker, before the maintainer corrected the premise.

### A wrong user mapping is the user's error, not an engine gap

A property mapped without the `DataType` its server column needs (a `DateTime` column with no `DataType = DataType.DateTime`, so linq2db types it from the schema default) is a configuration mistake. Don't propose engine support to compensate for it, and decline review findings that ask for it. The reverse matters as much: before arguing that a regression needs fixing, state whether the repro's mapping is correct — when it is and linq2db loses the declared type on the way (an untyped `COALESCE`, a window function typed from its CLR type), that is an engine bug. (#5959)

### One raw SQL format uses one parameter reference style

A `FromSql` / `Sql.Expr` format that mixes `{n}` items with positional (`?`) or provider-named (`@p`) markers is not supported in general: renumbering `{n}` (`BasicSqlOptimizer.NormalizeExpressions`) or dropping an unreferenced argument cannot know which argument a literal marker binds. Users pick one style. Don't add engine support for mixed formats, and decline review findings that ask for it; existing best-effort behaviour (order-dependent providers keep unreferenced arguments, a `DataParameter` is never dropped) stays as it is. (#6008: `Sql.Expr("({1} * 0 + ?)", a, b)` loses `a` on Access, identically on master.)

### Quoting and escaping identifiers is the engine's job

A name linq2db emits as an identifier is quoted and escaped by the provider's SQL builder. Don't put a call-site validation layer in front of it, and don't write a doc caveat telling callers to pre-sanitize: a name that cannot be emitted safely is a quoting defect to fix ([#6022](https://github.com/linq2db/linq2db/issues/6022)), not input to reject. A value that only ever becomes an alias needs no check at all — `IIdentifierService.CorrectAlias` reduces every alias to `[A-Za-z0-9_]`. Runtime-string APIs (`Sql.Property`, `TableName`/`SchemaName`, `Unpivot(params string[])`) are where a quoting gap turns into injection, so they set the bar. (#5708)

### Provider keyword lists are text resources with a source header

Reserved-word and keyword lists live in `Source/LinqToDB/Resources/*.txt` (embedded by `LinqToDB.csproj`'s `Resources\*.txt`), one word per line, and are loaded into sets at runtime by `ReservedWords.cs`, which skips `#` lines. The first line names the source and the server version the list reflects, as `ReservedWordsFirebird.txt` does: `# Version 2.5, Source: <url>`. A list measured on a server rather than taken from documentation says so there, with the server version. Don't put such a list in a provider's builder as a literal; a list that must not join the reserved words (because it would quote columns too) still gets its own resource and set. (#6652, maintainer review.)

### Per-provider column facets: a `DataTypeAttribute` added with `HasAttribute`

When a type has no DDL rendering on some providers, fix it at the mapping layer, not in the provider SQL builders (a builder change alters DDL for every user of that provider): `.Property(x => x.M).HasAttribute(new DataTypeAttribute(dt) { Configuration = ProviderName.X })`, with `dt` read from that provider's own `BuildDataTypeFromDataType`, pinned per **dialect** when siblings differ (`DB2.LUW` vs `DB2.zOS`). Two look-alikes fail silently:
- `Entity<T>(config).Property(...).HasDataType(...)` (and every `SetColumn`-based verb) **mutates the unscoped attribute** instead of adding a scoped one — the last value applies to **every** provider, so a per-provider table reads green on most legs (#3136, `Issue3136Test` is `[ActiveIssue]`).
- A configuration-scoped `ColumnAttribute` **replaces** the unscoped one on that provider (`EntityDescriptor` takes the first per member, scoped first), so a later unscoped rename, length or nullability silently stops applying there. `DataTypeAttribute` is consulted only when the column left `DataType` undefined (`ColumnDescriptor`), so it composes instead.

**Type-level values — a type's NULL default, its value range — belong to `MappingSchema`, not to provider SQL converters.** A provider override in a convert visitor (`ConvertDefaultValue` clamping dates per provider) is an interim seam that exists only because the mapping API cannot yet hold a default per `DbDataType`: it lets the reader and the SQL disagree (reader `0001-01-01`, SQL `1753-01-01`) and silently overrides a user's `SetDefaultValue` in SQL only. Flag type knowledge a change puts into a converter or builder, and accept the seam only with a cited tracking issue. (#5983 → #5999; the `TODO: #5999` in `SqlExpressionConvertVisitor.ConvertDefaultValue`.)

### Library-supplied mapping uses sub-attributes, never a synthetic `ColumnAttribute`

When library code adjusts a member's mapping — a metadata reader, a convention, an integration package — it emits the narrow attribute for the one facet it means (`NullableAttribute`, `DataTypeAttribute`, `ValueConverterAttribute`, …), not a `ColumnAttribute`. `EntityDescriptor` uses only the first `ColumnAttribute` per member, so a synthetic one shadows the user's own `[Column]` — name, `DataType`, `Length` — wherever reader order puts it first ([#4701](https://github.com/linq2db/linq2db/issues/4701); #5707, where the F# option reader's `ColumnAttribute(CanBeNull = true)` dropped a user's `Length`). The other half is the loader's job: column-metadata loading must treat each such sub-attribute as marking a column, so the swap never changes which members are mapped — `[Nullable]` / `[NotNull]` mark a column under `IsColumnAttributeRequired` like `[PrimaryKey]` / `[Identity]` (#5707).

### Column-aligned formatting is intentional

Large blocks of the codebase use column-aligned formatting — property declarations line their `{ get; }` up at the same column, constructor parameters line their defaults up at the same column, constant declarations line their `=` up at the same column. This is deliberate house style, not accidental. Preserve it when editing; match the existing alignment of surrounding code rather than reformatting it to a narrower width.

When you *do* edit an aligned block, align each `=` / `=>` to the longest left-hand side **within its contiguous same-kind subgroup** — declarations of one type form a subgroup independent of an adjacent block of another type (a `var` group and a `List<T>?` group align to *different* columns even with no blank line between them), a bare assignment aligns with the variable-declaration block it sits directly above/below, and a `switch`-expression's arms align their `=>` one space past the longest pattern. A lone declaration takes a single space; a group that loses a member re-collapses to the new longest LHS. The common defect is an `=`/`=>` sitting one column off its neighbours — fix it by adding/removing the one space, never by stripping the alignment.

After an `Edit` inside an aligned block, `Grep` the block and compare the `=>` / `=` / `{ get; }` columns: the `Read` display's line-number-and-tab prefix hides a one-column drift. For a temporary mutation, anchor `old_string` on the mutated line alone — an anchor that runs into the next line's padding re-pads that line on the way in and again on the restore. (#5959: an added `switch` arm one column short, and a mutation edit that stripped a space from the neighbouring arm.)

Formatting is only worth flagging when it is clearly broken — three or more consecutive blank lines, mixed tabs and spaces that cause visible misalignment, indentation that doesn't match the enclosing scope. The positive alignment style is never the bug.

### Comments justify decisions, not mechanics

- **Write a comment only for what the code cannot say: a non-obvious decision, a rejected alternative, a constraint that isn't visible locally.** A change that follows an established pattern in the same file gets **no** comment — the pattern is the explanation. Don't narrate what the line does, and don't turn a commit message's rationale into an inline comment; the commit message already holds it. The tell that a comment is unwanted: it explains *why this line exists* when the neighbouring code already answers that. This codebase's comment density is **low**, so the default for a small, pattern-following change is zero comments. (#5614: a one-line `_visited = null;` in a `Cleanup()` method whose sibling class already did the same got a three-line comment about pooling and retention — *"we have established visitor cleanup pattern and never comment trivial code like that"*.)
- **A warranted comment is one to three lines.** Passing the "non-obvious decision" test is not a licence to write the case for it. Keep the conclusion and the constraint a future edit could break; drop how it was diagnosed, what was tried first, why the alternatives lost, and any background theory — that belongs in the commit message and PR body, which already carry it and which nobody re-reads on every visit to the file. Two objective tells that it has gone too far: the comment needs a blank `//` line to separate paragraphs, or it is longer than the code it explains. (#5858)
- **If the rationale already lives in a tracked artifact, the file gets the change and no comment.** When the why is already in the issue you filed, the commit message, or the PR body, an in-file restatement — even one that does justify a decision — is a second copy of a fact with one owner — and it is the copy that silently goes stale, because nothing re-checks a comment when the issue is closed. Applies with full force to build / CI / setup scripts, whose whole content is decisions: a pinned version, a disabled setting, a skipped step gets the pin and stops. The tell is that you can name the issue number the comment is paraphrasing. Keep only what a reader of *this file* cannot get anywhere else — a structural mapping that the surrounding lines don't spell out, for instance. (#5882: a two-line comment on `mariadb:12` explaining that MariaDB 13 adds `UPDATE … RETURNING` and to unpin once #5933 lands — *"what is the value of comment talking about returning support, remove this useless comment"*. The adjacent `# mariadb:12 -> MariaDB.11 (port 3316)` stayed: it maps an image to a provider config, which nothing else in the file says.)
- **A comment in linq2db source or tests never cites a work-plan id (`TO-n`, `A-n`, `D-n`, `E-n`, `L-n`).** Plans live in the agent-instruction corpus, not in this repo, so a maintainer reading `// TO-12: …` has nothing to resolve it against, and the id is meaningless the moment the plan is archived. State the behaviour the id stood for — the sentence after the colon usually already does — and leave the id in the plan's `G-01` rows, where it belongs. Issue numbers are fine: they resolve. (#6145 review round 1: 25 plan ids stripped from `BuildContextMappingSchemaAnalyzerTests`; `ProjectFlagsAnalyzerTests` still carries 19 from an earlier branch.)

### TODO markers signal deferred cleanup, not bugs

Comments of the form `// TODO: ... v<N>` or `// FIXME: ... in next major` are an intentional project convention for flagging code that's known to need cleanup or removal in a specific future major release. They're tracked manually rather than via an issue tracker because they only need to be acted on at a major-version boundary.

Don't flag these as scope-creep, stray comments, or "uncommitted thinking-aloud edits" — even when the wording is informal (`// ??? TODO: remove Flags in v7` is a real example). When a PR introduces a new TODO marker that follows this shape, treat it as part of the deferred-cleanup ledger.

**A new `TODO` that defers real work, with no major version in it, names its tracking issue:** `// TODO: use logger (#6954)`. When no issue exists, offer to file one before adding the comment. The `v<N>` markers above need none, and older markers without a number aren't findings. (#6518)

The narrower case — `// TODO: v7 - move to internal namespace` markers on legacy SQL AST types — is covered above under **SQL AST types live in `LinqToDB.Internal.SqlQuery`**.

### Invariant checks in `Source/` throw in every build — no `Debug.Assert`

`Source/` has no `Debug.Assert`. An invariant worth checking is worth checking in the Release build users run, so it throws (`InvalidOperationException`, or `LinqToDBException` with cause and remediation per the section below). An invariant that cannot fail is not checked at all. `Debug.Assert` is compiled out of Release, so a violation passes silently in production. (#6454 NIT002: `ColumnDescriptor.SetValueSiblings` added the first one; a second call would silently replace the siblings in Release.)

### Re-entrancy state: `[ThreadStatic]` under a scoped exception, not `AsyncLocal` plus a thread id

State that guards synchronous re-entrancy is per call stack by definition. Examples are "this object is being built on this stack" and a recursion depth. `[ThreadStatic]` is banned in `Source/BannedSymbols.txt` with no stated reason; the usual one is that thread-local state breaks across `await`. Code with no `await` between push and pop is a case that reason does not cover.

- **Use `[ThreadStatic]` under a scoped `#pragma warning disable RS0030`** with a one-line justification at the field, and push and pop in `try`/`finally`.
- **Don't substitute `AsyncLocal`.** It flows into every task and timer the guarded code starts, so another thread sees an entry that is still in progress. The usual patch, a stored `Environment.CurrentManagedThreadId` plus an "ended" flag, re-creates `[ThreadStatic]` by hand and leaves thread identity in non-threading code.
- **First ask whether the state is needed at all.** A design that never writes to a published object, or one that passes the in-progress object explicitly, needs neither. (#6454 SUG002, follow-up design [#6487](https://github.com/linq2db/linq2db/issues/6487).)

### Exceptions carry cause + remediation; don't collapse specifics into a generic message

linq2db is a library a developer debugs at 2 a.m. through a stack trace, so a thrown exception's message is the primary diagnostic. When adding or editing a `throw`, the message should convey what failed, enough context to see why (the offending member / type / SQL fragment / provider), and — where there is a real one — the remediation. The anti-pattern to avoid is **swallowing a specific failure into a generic one**: catching a precise reason ("this member can't be translated because the subquery is correlated and provider X doesn't support it") and re-throwing it as a bare "conversion error" discards exactly the signal the user needs and makes a fixable usage error look like an engine bug. (linq2db has live instances of this — correlated-subquery reasons collapsing into a generic conversion message — currently parked as deferred work.) Preserve the inner exception / specific reason rather than flattening it.

### Interpolate exception messages with a plain `$"…"`

The house form is `throw new LinqToDBException($"…{symbol}…")` — used across `DataExtensions`, `DataContext`, `Sql.TableFunctionAttribute` and elsewhere. Do **not** reach for `FormattableString.Invariant($"…")`: it appears nowhere in `Source/LinqToDB`, so introducing it makes the site look like it has a culture concern the neighbours don't. Message interpolation here is type names, member names and SQL fragments, none of which format culture-sensitively, and the Release-only analyzer set does not require an `IFormatProvider` for them.

### A code identifier inside a message string goes through `nameof`

Exception and diagnostic text that names a method, type or attribute spells it `$"{nameof(LinqExtensions.SelectDynamic)} …"` / `{nameof(DynamicColumnsStoreAttribute)}`, never as a bare literal — a rename or a removal then breaks the build instead of silently leaving a message that points at something no longer there. `TableBuilder.TableContext.cs:129` is the established shape. Applies equally to the query-marker *"… is a query marker and must not be invoked directly"* messages, which name their own method. English prose that happens to coincide with a feature name (*"a pivot needs at least one cell template"*) is not an identifier and stays plain. Rendered text is unchanged either way, so a test pinning the message does not move. (#5708.)

### A new user-facing message text is an `ErrorHelper` constant

A fixed message text the PR adds to a `throw` is a `const string` in `LinqToDB.Internal.Common.ErrorHelper`, in the provider's nested class (`ErrorHelper.Oracle`, `ErrorHelper.Sybase`, …) when the text is provider-specific, and both the throw sites and the tests use the constant (`ErrorHelper.Error_OUTER_Joins` in `ThrowsRequiredOuterJoinsAttribute` is the shape). A text thrown from several sites then cannot drift, and a test asserting the constant goes red when a site throws a different reason than it means to, where a fragment shared by related errors does not. Inline literals still exist under `Internal/DataProvider` (12 on master against 17 `ErrorHelper` references); don't add to them. The reviewer rubric's error-message hygiene rule (b) carries the same convention. (#6448 MIN005: seven new Oracle FOR UPDATE texts inline, one of them shared by three sites through a private const. The third ledger with this miss, after #1475 and #6272: the rule existed only in the reviewer rubric.)

### Prefer `??` over `Nullable<T>.GetValueOrDefault(fallback)`

When an option falls back to a provider default, write the null-coalesce: `helper.Options.BulkCopyOptions.MaxParametersForBatch ?? maxParameters`. The `GetValueOrDefault(fallback)` overload expresses the same thing with more ceremony, and reads as though something more than a null check is happening. Maintainer, 2026-08-31, on #5828: *"GetValueOrDefault use - replace with ??, no need to introduce overcomplicated syntax."* Applies to the fallback overload specifically — parameterless `GetValueOrDefault()` on a nullable is a different operation and is fine where the `default(T)` result is what you want.

### Don't wrap runtime arithmetic in `unchecked`

No project sets `CheckForOverflowUnderflow`, so integer arithmetic already wraps; `unchecked(hash * 397 + …)` is a no-op — write the bare expression. `unchecked` is still needed for *constant* expressions, which the compiler checks regardless (e.g. `unchecked((int)0xFFFFFFFF)`). Maintainer, 2026-10-09, on #6003: *"we don't use checked builds, so … unchecked operator is noop"*.

### An add-on package's settings are a `DataOptions` option set

A setting of a linq2db add-on package (Identity, an integration, a provider extension) is an `IOptionSet` record carried on `DataOptions`, set with a `Use…` extension and read with `Context.Options.FindOrDefault(XOptions.Default)` — not a DI `IOptions<>`, not a constructor parameter, not a virtual to override. `DataOptions` is the library's configuration pattern; the option set needs no constructor changes on the consuming types and reaches a remote context through the client's options. Maintainer, #5640: *"DataOptions is our main configuration pattern"* (`LinqToDBIdentityOptions` / `UseIdentityDatabaseCascadeDelete()`). Two mechanics `QueryTraceOptions` shows: a parameterless constructor alongside the positional one, for `WithOptions<TSet>`'s `new()` constraint; and `Equals` / `GetHashCode` overridden, because the record's generated equality would also compare the cached `_configurationID` field.

### An option's XML doc lives in three places

A `BulkCopyOptions` / `LinqOptions` property is documented on the record's `<param>` **and** on both fluent extensions — for `MaxSqlLengthForBatch` that is `DataOptionsExtensions.WithMaxSqlLengthForBatch` and `UseBulkCopyMaxSqlLengthForBatch` — and the three copies are kept byte-identical. So any wording change to an option's documentation is a three-site edit, and a divergence between the copies is itself a defect worth flagging. `Grep` the block's first sentence before editing to find all three; `Edit` with `replace_all` covers the two that share `DataOptionsExtensions.cs`. Note the indentation differs between the files — one tab in the record's file-scoped namespace, two in `DataOptionsExtensions.cs`. (Three separate doc findings on #5828 were each a three-site edit.)

### Prefer types that make invalid states unrepresentable

The library is `<Nullable>enable</Nullable>` and type-safe by design; lean into it. When a new API or internal structure has a "this combination is illegal" rule, prefer encoding it in the type — a non-nullable field, a discriminated shape, a required ctor parameter, an enum over loose bools — rather than a runtime guard plus a comment. Fewer reachable invalid states means fewer defensive guards, fewer "can this be null here?" review questions, and less of the defensive bloat that accretes when correctness is enforced by convention instead of by the compiler. This is the constructive flip side of **Internal AST APIs trust NRT** above: bare AST ctors can skip guards precisely because the surrounding types already make the bad states hard to construct.

### Oversized files carry an agent-comprehension cost, not just a style one

Very large source files (multi-thousand-line builders, optimizers, AST visitors) are harder for an agent to reason about correctly: comprehension and edit accuracy degrade as a single file grows, and a partial read invites the "looks done but missed a branch" failure. This is **not** a mandate to split existing files — the column-aligned, large-file house style is intentional and churn for its own sake is unwelcome (see **Column-aligned formatting is intentional**). It's a tie-breaker: when genuinely new, separable logic is added, prefer a new focused file / partial over growing an already-huge one; and when a fix inside a giant file needs the surrounding method understood, read the whole method, not a window. A heuristic, never a metric to enforce.

### Read back only the columns you consume

When reading values back from a modifying statement — `OUTPUT` / `RETURNING`, or a follow-up `SELECT` — project **only** the columns the caller will actually use, built from the target column set (`new T { col = src.col, … }`); don't select the whole row and then discard all but a few. Over-fetching is wasteful and obscures intent.

### Tuples only when tuples are what's under test

A multi-field tuple used as an internal carrier gets a **record** instead. Maintainer, 2026-08-20: *"we use tuples only when we need to test tuples."* The cost of the tuple is positional access at every read site — `result.Item5`, `result.Item3` — which says nothing about what the value is, and which a reader has to resolve by counting the declaration's type arguments.

The give-away that a tuple has outgrown its place is arity plus distance: constructed in one method and read in another, three or more fields, or a `null` element that needs a cast to disambiguate the overload. Converting also tends to surface latent sloppiness that the tuple's shape was hiding — a `Tuple<…, DbParameter[], Exception?>` whose every construction actually passed `(DbParameter[]?)null` with a `!` suppression becomes an honest `DbParameter[]?` on the record, and the suppressions and casts disappear with it. (Applied on #5614 to `ConcurrentRunner`'s five-wide `Tuple<TParam, TResult, string, DbParameter[], Exception?>`, which became `ConcurrentRunOutcome<TParam, TResult>` with named members.)

This is about carriers, not about `ValueTuple` in general: a two-field local return, a deconstructed `(context, isRemote)` helper result, and any test whose subject *is* tuple mapping are all fine as tuples.

### Remote client and server are always the same version

linq2db does not support a `LinqService` client and server of different versions. A change to the remote wire format therefore needs no tolerant reader for an older peer's text, no format chosen because an older peer can parse it, and no mixed-version note in the PR, the plan or the release notes. Pick the compact form the neighbouring types use (ticks for `TimeOnly`, as for `TimeSpan`; numbers, not verbose text) and read exactly what the same version writes. (#6439: a `TimeOnly` fix was first written as `ToString("O")` "because an older peer reads it", then with a fallback reader for the old `HH:mm` text; both were rejected for ticks.)
