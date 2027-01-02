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
- SC-5 (A-2) Two `DataOptions` that share one `ConnectionOptions` with cached settings and differ in `UseEnableContextSchemaEdit` each get what they ask for, whichever creates the first connection. → TO-5

## P3 Constraints & anti-goals (M/L)

- No public API change. The cached fields are `internal`, and nothing outside the two edited source files uses them.
- `ConnectionOptions` equality and `ConfigurationID` don't change: the cache isn't part of either.
- No SQL or baseline change.
- No lock on the connection-creation path. Two threads may still both resolve the settings; each publishes a complete object and either one is valid.
- Not in this change: the unsynchronised `int? _configurationID` of the option sets, and the settings that `ConnectionOptions.Default` keeps after `DefaultConfiguration` changes.

**User-visible deltas vs master:** the race is gone, and:

- With `UseConnection`, `UseTransaction` or `UseConnectionFactory`, `UseEnableContextSchemaEdit(true)` no longer affects other options derived from the same instance with the flag off. On master they silently got a private schema copy, because the flag was written into the shared `ConnectionOptions`. No shipped documentation describes that.
- (A-2) The same with cached settings. On master the connection that resolved the settings decided for all later ones: `UseEnableContextSchemaEdit(true)` was ignored when a connection without it came first, and it was forced on the others when it came first. Without a private copy, an edit of `db.MappingSchema` is an edit of the provider's schema: before the schema is first used it changes the mapping of every connection of that provider; after that it throws `MappingSchema '…' is locked`, and the change is in the provider's schema all the same (probed on SQLite.MS). Code that relied on a copy it got only because other options came first now gets that too. `new DataOptions()` without connection settings uses the process-wide `ConnectionOptions.Default`, so the form in the 5.0.0 release notes, `new DataOptions().UseEnableContextSchemaEdit(true)`, was affected.

## P4 Unknowns (M/L)

- U-1 Moving the cached fields could change record equality: no, `Equals` and `GetHashCode` are hand-written on `ConfigurationID` — resolved-by scout (`Source/LinqToDB/Data/ConnectionOptions.cs`, region *IEquatable implementation*)
- U-2 A `with` copy could carry a stale cache: no, the hand-written copy constructor doesn't copy the cache, before or after — resolved-by scout (same file, copy constructor)
- U-3 The caller can still see null settings after the fix when no race happens: no, every branch that saves assigns the provider, its schema and a connection string or throws; `ConfigurationString` falls back to the provider name — resolved-by scout (`DataConnection.Configuration.cs`, `Apply`)
- U-4 The half-written state produces exactly the reported exceptions: provider only gives the #6328 stack, provider + schema gives its second failure — resolved-by probe (6.6.0, fields set by reflection)

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — one immutable object behind one `volatile` field

- **chosen:** `ConnectionOptions.ResolvedSettings`, an immutable record with the four resolved values (A-2: the schema-edit flag is no longer one of them, D-2), assigned once to `volatile SavedSettings`; the reader copies the reference to a local once.
- **rejected:** keep the fields and write `SavedDataProvider` last with `Volatile.Write` — smaller diff, but the order is a rule every later edit has to keep, and a new cached value can break it unnoticed. No test tells the two apart: both are correct today.
- **rejected:** a lock around the resolving path — it serialises user callbacks (`DataProviderFactory`) and isn't needed, because resolving twice is harmless.
- **why this:** a half-written state can't be represented.
- **failure mode of the choice:** one extra allocation per options instance that creates a connection; a mutable member added to the record later would bring the problem back.

### D-2 — the schema-edit flag is read from the connection's own options (A-2)

- **chosen:** `Apply` computes `options.MappingSchema == null && dataConnection.Options.LinqOptions.EnableContextSchemaEdit` once, before the cached branch, and both branches use it. The cached schema is the one without the private copy, as before.
- **rejected:** cache the flag next to the settings (the first version, and master) — the flag belongs to `LinqOptions`, and the cache sits in `ConnectionOptions`, which options with another flag share.
- **rejected:** copy `ConnectionOptions` when the flag changes — it loses the cache and changes what `WithOptions` shares, for one flag.
- **failure mode of the choice:** a context whose `Options` isn't assigned before `Apply` would read the wrong flag. The constructor assigns it first (`DataConnection.cs:498`). `DataOptions.Apply(DataConnection)` is public, so it can also be called on an existing connection; it then reads that connection's current options, as the resolving path on master does.
- **reach:** every `DataConnection` created from options.

## P6 Edit-points

- E-1 `Source/LinqToDB/Data/ConnectionOptions.cs:SavedSettings` — replace the five `Saved*` fields with the record and one volatile field
- E-2 `Source/LinqToDB/Data/DataConnection.Configuration.cs:ConfigurationApplier.Apply` — read the object once; build and assign it once; (A-2) read the schema-edit flag from the connection's options, before the cached branch
- E-3 `Tests/Linq/Data/DataConnectionTests.cs:SharedOptionsFirstUsedConcurrently, EnableContextSchemaEdit*` — five new tests (A-2 adds `EnableContextSchemaEditDiffersInSharedOptions`)

## P7 Impact map (M/L)

- `Saved(DataProvider|MappingSchema|ConnectionString|ConfigurationString|EnableContextSchemaEdit)` searched over all C#, F#, VB and T4 files: 17 hits, all in the two edited source files — covered by E-1, E-2
- `class ConfigurationApplier` searched over `Source/LinqToDB`: `DataContext.cs` and `Remote/RemoteDataContextBase.cs` have their own `Apply`, and neither caches in the options — out-of-scope
- Mutable fields searched over `*Options.cs`: the other option sets only cache `int? _configurationID`, and `DataOptions` fills its six properties with `field ??= X.Default`, one reference each — deferred: a different, unreproduced question; not needed for either issue
- `DefaultDataOptions`, `ConnectionOptionsByConfigurationString` (a `ConcurrentDictionary`) and `ConnectionOptions.Default` (used by every `DataOptions` without connection settings) hand the same instance to every caller — covered by E-1: sharing is intended, and E-1 makes the shared object safe
- `ConfigurationInfo.ConnectionString` clears the provider before it stores the new string, so `SetConnectionString` during connection creation can pair an old provider with a new string — out-of-scope: a different cause, only when the configuration is changed while in use
- Existing tests on the path: `MultipleConnectionsTest`, the test of #6328, covers it by chance only — covered by E-3
- (A-2) `EnableContextSchemaEdit` searched over `Source` at `bd64aacb8`: besides `Apply`, the readers are `DataConnection`'s `Reapply`, and `Apply` / `Reapply` of `DataContext` and `RemoteDataContextBase`; all of them read the context's own options already — covered by E-2, which makes `Apply` do the same
- (A-2) `ConnectionOptions.Default` keeps the settings of the `DefaultConfiguration` that its first connection saw; that setter resets only `DefaultDataOptions` — out-of-scope: a stale cache, with another cause and another fix; a probe is red on master, on the first version and on A-2 alike

## P8 Test obligations (M/L)

- TO-1 `SharedOptionsFirstUsedConcurrently`: per round, one thread creates the first connection from a new options instance and its `DataProviderFactory`, the last user code before the settings are saved, releases a second thread that is spinning; in half of the rounds the factory then waits 1 to 63 spins, because the second thread's lag depends on the machine. Up to 50,000 rounds or 5 seconds, stops at the first null setting or exception (SC-1) — providers: SQLite.MS (options are resolved without a database) — proof: red→green
- TO-2 `EnableContextSchemaEditWithSharedOptions`: two connections from the same options have different schemas, neither is the provider's and an edit of one is not visible in the other (SC-2). Mutations that must turn it red: ignore the flag on the cached path; ignore it on the resolving path; cache the private copy — providers: SQLite.MS — proof: characterization
- TO-3 `EnableContextSchemaEditWithExistingConnection`: options derived with the flag off use the provider's schema after the flag was used on the same `ConnectionOptions` (SC-3) — providers: SQLite.MS — proof: red→green
- TO-4 `EnableContextSchemaEditIgnoredWithMappingSchema`: two connections share one schema instance (SC-4). Mutation that must turn it red: drop the `options.MappingSchema == null` condition — providers: SQLite.MS — proof: characterization

TO-1 depends on thread timing, so without the fix it is red with high probability, not certainty. The first version, two threads in lockstep over 5,000 instances, was green on master's source and was replaced. Measured on released 6.6.0 with the same handover: about 1 % of 780,500 rounds collided, none of 929,000 control rounds with separate options; the final test body failed in 8 of 8 processes, after 28 to 928 rounds.

- TO-5 (A-2) `EnableContextSchemaEditDiffersInSharedOptions`, flag on first and flag off first: two connections from options that share one `ConnectionOptions`; the one with the flag has its own schema, the other one the provider's (SC-5). Mutations that must turn it red: ignore the flag on the cached path; cache the private copy — providers: SQLite.MS — proof: red→green

## P9 Verification gates

- G-01: pass — SQLite.MS, `Testing`/net11.0, `worktree-probe-arms.ps1`, the four tests, `MultipleConnectionsTest` and `CreateDatabase`:
  - master's source (`c6f6bb0e5`): TO-1 `SharedOptionsFirstUsedConcurrently` red after 1,014 rounds in 0.01 s (`ConfigurationString`, `ConnectionString`), TO-3 `EnableContextSchemaEditWithExistingConnection` red; the rest green. The fix: all green, TO-1 ran 26,781 rounds in 5 s.
  - mutants, each red on the test named for it: flag ignored on the cached path, on the first path, and the private copy cached -> TO-2 `EnableContextSchemaEditWithSharedOptions`; no `options.MappingSchema == null` condition -> TO-4 `EnableContextSchemaEditIgnoredWithMappingSchema`. In the first of these runs `MultipleConnectionsTest` over remote also failed with an HTTP timeout; not investigated, it passed in the later runs.
  - Release/net10.0: 7 of 7 green, TO-1 all 50,000 rounds in 0.2 s.
  - Not run: net462, other providers (the tests are SQLite.MS only).
  - A-2, over `bd64aacb8`, Debug/net10.0 on Windows, SQLite.MS: TO-5 red in both orders on master's source (`71ca1d00a`) and on `bd64aacb8`, green with the change, and so are TO-1 to TO-4. TO-1 on master's source: red after 131 rounds; with the change all 50,000 rounds in 0.15 s. Mutations: A-2.
  - `test-diff-sweep.ps1` at `b0687fca1`: chains 0, nestedChains 0, narrowedSets 4, narrowedWithoutReason 0, every other category 0. At `3490aae05` (A-2): narrowedSets 5, every other category 0.
- G-02: n/a — no SQL change; the new tests run no query.
- G-03: n/a — only `internal` members change.
- G-04: n/a — same.
- G-05: pass — A-2: Release with analyzers on the changed tree, `LinqToDB.csproj` netstandard2.0 and `Tests.csproj` net10.0, 0 errors, no compiler or analyzer warning. Before it: Release with analyzers: `LinqToDB.csproj` netstandard2.0 and `Tests.csproj` net10.0, 0 warnings, 0 errors.
- G-06: pass — three files, only lines of the change; `git diff --check` prints nothing.
- G-07: pass — nothing under `Tests/Tests.Playground/`.
- G-08: pass — rests on the red→green runs of TO-1 and TO-3 in G-01.
- G-09: pass — A-2: `code-reviewer` over the whole branch at `bd64aacb8` found SUG001 only; the change that answers it was read by critic round 2. Before it: `code-reviewer` over the uncommitted diff on `c6f6bb0e5`, covers: none: nothing in the two source files, two findings in TO-1, both fixed (the start offset now varies between rounds; a stuck second thread fails the test instead of blocking it). `style-sweep.ps1`: 0 findings.
- G-10: pass — the description was replaced after the push of `3490aae05` and read against that code and this plan: change, tests, behaviour change and verification match.

## P10 Adjudicated (M/L)

_None yet._

## P11 Amendments (M/L)

### A-1 — master merged at `bd64aacb8` (2027-01-01)

- **why:** the branch was 17 commits behind, and `k_Firebird` was red on `TestExpressionVisitorHops(2)`, a flake that #6822 fixed on master.
- **what the merge changed in files P7 names:** one doc comment in `DataConnection.Configuration.cs` (#6755, on `DefaultSettings`). No conflict.
- **[ActiveIssue] gates:** the branch has none, and no test on master is gated on #6328 or #6819.
- **re-derives:** none - searched the merge's changes to the three files of the branch
- **conventions:** `test-diff-sweep.ps1 -Ref origin/pr/6831 -Summary` chains 0, nestedChains 0, narrowedSets 4, narrowedWithoutReason 0, issueCitedExclusions 0, issueCitedValues 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0
- **approval:** no design change.

### A-2 — review round 1: the schema-edit flag with cached settings (2027-01-02)

- **why:** SUG001, found by the `code-reviewer` pass and separately by the orchestrator. The first version fixed the leak of the flag only where nothing is cached, and left the cached path as on master (P3).
- **change:** D-2, SC-5, TO-5; E-2 reworded; the flag leaves `ResolvedSettings`.
- class: (SUG001) state of one option set cached in another one that is shared. Searched `Saved[A-Za-z]+ *=` and `EnableContextSchemaEdit` over `Source/LinqToDB`: `ResolvedSettings` is the only such cache. Its other four values come from `ConnectionOptions` itself or from the process-wide configuration.
- **standalone effect:** yes, TO-5 is red on master. It stays here because the PR already changes this behaviour for the other half of the cases, in the same lines.
- **re-derives:** P3 (the line that left it out), SC-2, SC-4, D-1, P7 (two rows), TO-2, TO-4, TO-5, G-01, G-05, G-09
- mutations: flag ignored on the cached path red (TO-2, TO-5), flag ignored on the resolving path red (TO-2, TO-3, TO-5), no `options.MappingSchema == null` condition red (TO-4), private copy cached red (TO-2, and TO-5 with the flag on first; with the flag off first nothing private can be cached); all on the uncommitted change over `bd64aacb8`
- **conventions:** `test-diff-sweep.ps1 -Ref 3490aae05 -Summary` chains 0, nestedChains 0, narrowedSets 5, narrowedWithoutReason 0, issueCitedExclusions 0, issueCitedValues 0, shouldlySubjectGates 0, typeOnlyShouldlyGates 0, continuationIndents 0, unanchoredAssertionGates 0, limitationGates 0, narrowedContinuations 0, cacheMissOutsideQueryCacheTest 0, handDuplicatedAreEqual 0, invisibleChars 0, issueNamedMembers 0, localModels 0, attributePadding 0, issueFixtureFiles 0, shouldlyThrowAssertions 0, regionBlocks 0, memberSpacing 0, tracingWithoutDefault 0, trailingWhitespace 0, keylessLocalTables 0, throwsGates 0, continuationChains 0, oneLineQueries 0, dbLessFixtures 0, anyExceptionAssertions 0, longIdentityTables 0, longColumnsOnAccess 0
- **approval:** the user, 2027-01-02. Implemented in `3490aae05`.

## P12 Critic verdict (M/L)

**Current verdict: weak** (round 2; the design and the code hold, its objections were about the record and are answered)

**Round 2 (2027-01-02, A-1 and A-2, Fable; read the uncommitted change over `bd64aacb8`, committed unchanged as `3490aae05`) — weak**

1. P3 left out what an edit without a private copy does. Accepted: probed, P3 reworded.
2. G-05 and G-09 still had the results from before A-2. Accepted: both updated.
3. The fourth mutation had no result. Accepted: red, with the arm named.
4. D-2 called the constructor the only caller, but `DataOptions.Apply(DataConnection)` is public. Accepted: D-2 reworded; no difference to master.
5. The route over `ConnectionOptions.Default` has no test. Measured with a scratch probe: after a connection from `new DataOptions()`, one from `new DataOptions().UseEnableContextSchemaEdit(true)` had the provider's schema on master and on `bd64aacb8`, and its own with the change. Not a test of the suite, because it has to change `DefaultConfiguration` for the whole process.

**Round 1 (2026-12-26) — weak**

**weak** (2026-12-26, different model; plan and uncommitted diff, nothing built or run). It found no way to get a null or half-written cached setting after the change. Objections and answers:

1. Unlisted change on the paths that cache nothing: the flag no longer sticks to the shared `ConnectionOptions`. Accepted: P3, SC-3, TO-3.
2. `UseMappingSchema` and edit isolation untested. Accepted: SC-4, TO-4, a further assertion in TO-2, two more mutations.
3. TO-1's red run isn't recorded, and the probe's rate was measured elsewhere. It proved right: the lockstep test was green on master's source. TO-1 was redesigned, and G-01 has the red run.
4. Census incomplete (`ConnectionOptions.Default`, lazy defaults, `ConfigurationInfo`). Accepted: P7.
5. `int? _configurationID` may be read half-written, which would be a wrong cache key. Unverified; stays out of this change (P3).
6. P1 overstated the CI failure; SC-1 was too wide. Accepted: both reworded.
