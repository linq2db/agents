# Work plan: issue-6328-fix-shared-options-race — publish cached connection settings in one write

**Tier:** M  ·  **Status:** approved  ·  **Approved-at:** 2026-12-26 (user)  ·  **Branch:** issue/6328-fix-shared-options-race
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

`DataConnection.ConfigurationApplier.Apply` caches the settings it resolves in the shared `ConnectionOptions`, one field at a time: `SavedDataProvider` first, then the mapping schema, the connection string and the configuration name. A reader checks only `SavedDataProvider != null`. A second thread that arrives between those writes builds a `DataConnection` whose `MappingSchema` or `ConnectionString` is null.

Two failure modes, both reproduced from the half-written state (U-4):

- null `MappingSchema`: `NullReferenceException` in `AddMappingSchema` (#6328) or in the `Table<T>` constructor. CI run 51783510467 (`AliasTest2`) has the second one; it fits this cause, but was not proven for that run.
- null `ConnectionString`: the connection can't be opened (second failure of #6328).

It hits the first connections created in parallel from one `DataOptions`. `new DataConnection()` and `new DataConnection("name")` share options process-wide, so they are affected too.

Measured on released linq2db 6.6.0 with a scratch probe, 2 threads: 22,000 rounds gave 15 null schemas and 46 null connection strings; 4,000 control rounds with separate options gave none. #6819 has an independent measurement on master c6f6bb0e53.

## P2 Success criteria

- SC-1 Two threads that create the first connections from one `DataOptions` with a connection string always get a non-null `MappingSchema`, `ConnectionString` and `ConfigurationString`. (With an existing connection, a transaction or a connection factory the connection string is null by design, and nothing is cached.) → TO-1
- SC-2 With `UseEnableContextSchemaEdit(true)`, each connection from shared options still gets its own `MappingSchema`, on the first (resolving) and on the second (cached) path, and doesn't see edits of the other one. → TO-2
- SC-3 The flag of one `DataOptions` doesn't reach another one that shares its `ConnectionOptions`, when nothing is cached (existing connection). → TO-3
- SC-4 With `UseMappingSchema`, the flag is ignored on both paths, as on master. → TO-4

## P3 Constraints & anti-goals (M/L)

- No public API change. The cached fields are `internal`, and nothing outside the two edited source files uses them.
- `ConnectionOptions` equality and `ConfigurationID` don't change: the cache isn't part of either.
- No SQL or baseline change.
- No lock on the connection-creation path. Two threads may still both resolve the settings; each publishes a complete object and either one is valid.
- Not in this change: the unsynchronised `int? _configurationID` of the option sets, and with cached settings, one `ConnectionOptions` instance shared by two `DataOptions` with different `EnableContextSchemaEdit` (the first one's flag wins, as on master).

**User-visible deltas vs master:** the race is gone, and:

- With `UseConnection`, `UseTransaction` or `UseConnectionFactory`, `UseEnableContextSchemaEdit(true)` no longer affects other options derived from the same instance with the flag off. On master they silently got a private schema copy, because the flag was written into the shared `ConnectionOptions`. No shipped documentation describes that.

## P4 Unknowns (M/L)

- U-1 Moving the cached fields could change record equality: no, `Equals` and `GetHashCode` are hand-written on `ConfigurationID` — resolved-by scout (`Source/LinqToDB/Data/ConnectionOptions.cs`, region *IEquatable implementation*)
- U-2 A `with` copy could carry a stale cache: no, the hand-written copy constructor doesn't copy the cache, before or after — resolved-by scout (same file, copy constructor)
- U-3 The caller can still see null settings after the fix when no race happens: no, every branch that saves assigns the provider, its schema and a connection string or throws; `ConfigurationString` falls back to the provider name — resolved-by scout (`DataConnection.Configuration.cs`, `Apply`)
- U-4 The half-written state produces exactly the reported exceptions: provider only gives the #6328 stack, provider + schema gives its second failure — resolved-by probe (6.6.0, fields set by reflection)

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — one immutable object behind one `volatile` field

- **chosen:** `ConnectionOptions.ResolvedSettings`, an immutable record with all five values, assigned once to `volatile SavedSettings`; the reader copies the reference to a local once.
- **rejected:** keep the fields and write `SavedDataProvider` last with `Volatile.Write` — smaller diff, but the order is a rule every later edit has to keep, and a new cached value can break it unnoticed. No test tells the two apart: both are correct today.
- **rejected:** a lock around the resolving path — it serialises user callbacks (`DataProviderFactory`) and isn't needed, because resolving twice is harmless.
- **why this:** a half-written state can't be represented.
- **failure mode of the choice:** one extra allocation per options instance that creates a connection; a mutable member added to the record later would bring the problem back.

## P6 Edit-points

- E-1 `Source/LinqToDB/Data/ConnectionOptions.cs:SavedSettings` — replace the five `Saved*` fields with the record and one volatile field
- E-2 `Source/LinqToDB/Data/DataConnection.Configuration.cs:ConfigurationApplier.Apply` — read the object once; build and assign it once; keep the schema-edit flag in a local
- E-3 `Tests/Linq/Data/DataConnectionTests.cs:SharedOptionsFirstUsedConcurrently, EnableContextSchemaEdit*` — four new tests

## P7 Impact map (M/L)

- `Saved(DataProvider|MappingSchema|ConnectionString|ConfigurationString|EnableContextSchemaEdit)` searched over all C#, F#, VB and T4 files: 17 hits, all in the two edited source files — covered by E-1, E-2
- `class ConfigurationApplier` searched over `Source/LinqToDB`: `DataContext.cs` and `Remote/RemoteDataContextBase.cs` have their own `Apply`, and neither caches in the options — out-of-scope
- Mutable fields searched over `*Options.cs`: the other option sets only cache `int? _configurationID`, and `DataOptions` fills its six properties with `field ??= X.Default`, one reference each — deferred: a different, unreproduced question; not needed for either issue
- `DefaultDataOptions`, `ConnectionOptionsByConfigurationString` (a `ConcurrentDictionary`) and `ConnectionOptions.Default` (used by every `DataOptions` without connection settings) hand the same instance to every caller — covered by E-1: sharing is intended, and E-1 makes the shared object safe
- `ConfigurationInfo.ConnectionString` clears the provider before it stores the new string, so `SetConnectionString` during connection creation can pair an old provider with a new string — out-of-scope: a different cause, only when the configuration is changed while in use
- Existing tests on the path: `MultipleConnectionsTest`, the test of #6328, covers it by chance only — covered by E-3

## P8 Test obligations (M/L)

- TO-1 `SharedOptionsFirstUsedConcurrently`: per round, one thread creates the first connection from a new options instance and its `DataProviderFactory`, the last user code before the settings are saved, releases a second thread that is spinning; in half of the rounds the factory then waits 1 to 63 spins, because the second thread's lag depends on the machine. Up to 50,000 rounds or 5 seconds, stops at the first null setting or exception (SC-1) — providers: SQLite.MS (options are resolved without a database) — proof: red→green
- TO-2 `EnableContextSchemaEditWithSharedOptions`: two connections from the same options have different schemas, neither is the provider's and an edit of one is not visible in the other (SC-2). Mutations that must turn it red: ignore the flag on the cached path; ignore it on the resolving path; cache the private copy — providers: SQLite.MS — proof: characterization
- TO-3 `EnableContextSchemaEditWithExistingConnection`: options derived with the flag off use the provider's schema after the flag was used on the same `ConnectionOptions` (SC-3) — providers: SQLite.MS — proof: red→green
- TO-4 `EnableContextSchemaEditIgnoredWithMappingSchema`: two connections share one schema instance (SC-4). Mutation that must turn it red: drop the `options.MappingSchema == null` condition — providers: SQLite.MS — proof: characterization

TO-1 depends on thread timing, so without the fix it is red with high probability, not certainty. The first version, two threads in lockstep over 5,000 instances, was green on master's source and was replaced. Measured on released 6.6.0 with the same handover: about 1 % of 780,500 rounds collided, none of 929,000 control rounds with separate options; the final test body failed in 8 of 8 processes, after 28 to 928 rounds.

## P9 Verification gates

- G-01: pass — SQLite.MS, `Testing`/net11.0, `worktree-probe-arms.ps1`, the four tests, `MultipleConnectionsTest` and `CreateDatabase`:
  - master's source (`c6f6bb0e5`): TO-1 `SharedOptionsFirstUsedConcurrently` red after 1,014 rounds in 0.01 s (`ConfigurationString`, `ConnectionString`), TO-3 `EnableContextSchemaEditWithExistingConnection` red; the rest green. The fix: all green, TO-1 ran 26,781 rounds in 5 s.
  - mutants, each red on the test named for it: flag ignored on the cached path, on the first path, and the private copy cached -> TO-2 `EnableContextSchemaEditWithSharedOptions`; no `options.MappingSchema == null` condition -> TO-4 `EnableContextSchemaEditIgnoredWithMappingSchema`. In the first of these runs `MultipleConnectionsTest` over remote also failed with an HTTP timeout; not investigated, it passed in the later runs.
  - Release/net10.0: 7 of 7 green, TO-1 all 50,000 rounds in 0.2 s.
  - Not run: net462, other providers (the tests are SQLite.MS only).
  - `test-diff-sweep.ps1` at `b0687fca1`: chains 0, nestedChains 0, narrowedSets 4, narrowedWithoutReason 0, every other category 0.
- G-02: n/a — no SQL change; the new tests run no query.
- G-03: n/a — only `internal` members change.
- G-04: n/a — same.
- G-05: pass — Release with analyzers: `LinqToDB.csproj` netstandard2.0 and `Tests.csproj` net10.0, 0 warnings, 0 errors.
- G-06: pass — three files, only lines of the change; `git diff --check` prints nothing.
- G-07: pass — nothing under `Tests/Tests.Playground/`.
- G-08: pass — rests on the red→green runs of TO-1 and TO-3 in G-01.
- G-09: pass — `code-reviewer` over the uncommitted diff on `c6f6bb0e5`, covers: none: nothing in the two source files, two findings in TO-1, both fixed (the start offset now varies between rounds; a stuck second thread fails the test instead of blocking it). `style-sweep.ps1`: 0 findings.

## P10 Adjudicated (M/L)

_None yet._

## P11 Amendments (M/L)

_None._

## P12 Critic verdict (M/L)

**weak** (2026-12-26, different model; plan and uncommitted diff, nothing built or run). It found no way to get a null or half-written cached setting after the change. Objections and answers:

1. Unlisted change on the paths that cache nothing: the flag no longer sticks to the shared `ConnectionOptions`. Accepted: P3, SC-3, TO-3.
2. `UseMappingSchema` and edit isolation untested. Accepted: SC-4, TO-4, a further assertion in TO-2, two more mutations.
3. TO-1's red run isn't recorded, and the probe's rate was measured elsewhere. It proved right: the lockstep test was green on master's source. TO-1 was redesigned, and G-01 has the red run.
4. Census incomplete (`ConnectionOptions.Default`, lazy defaults, `ConfigurationInfo`). Accepted: P7.
5. `int? _configurationID` may be read half-written, which would be a wrong cache key. Unverified; stays out of this change (P3).
6. P1 overstated the CI failure; SC-1 was too wide. Accepted: both reworded.
