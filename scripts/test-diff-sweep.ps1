#!/usr/bin/env pwsh
<#
Mechanical sweep of a branch's added test code for the two *Test layout* misses a hand sweep keeps
letting through:

  1. one-line call chains on an added line (`data.Select(r => r.D).ToArray()` inside an assertion) —
     testing.md -> *Test layout*, rule 1;
  2. narrowed provider sets on an added line (`[IncludeDataSources(...)]`, `[DataSources(<exclusions>)]`)
     with the nearest non-attribute line above (from three lines of diff context, so an unchanged comment
     further up shows as blank — open the file), so a missing or stale reason line is visible —
     testing.md -> *A narrowed provider set is a claim* -> *State the reason at the attribute*. For an
     attribute on a parameter line the line above is the signature, so the comment above the method's
     attributes is read instead, and counts as the reason only when it names a provider family the
     attribute names (#6285: seven tests reported on their signature line). A one-line signature under
     `[Test]` with a `[DataSources(<exclusions>)]` gets the same family check on the `//` comment above its
     attributes (#6342: `JoinOptimizeTests.cs:911`, `:993` passed on a mechanism comment). Measured: `dc93e5d22`
     3 hits, the two and `:955`; `origin/master~300...origin/master` 13 more than before (1182 -> 1195), most of
     them real gaps. Widened to `[IncludeDataSources]` it added 176 over 150 commits, so it is not;
  3. Shouldly-assertion gates (`[ActiveIssue]` / `[ThrowsForProvider]` naming `Shouldly`) whose
     `ErrorMessage` is the asserted expression (`records[2].FirstName`) and not a `should ...` clause —
     Shouldly writes the expression only when it can read the test source, so CI never matches it —
     testing.md -> *Gating an assertion failure*. (#6229: written against that rule, caught by the critic.)
  4. Shouldly-assertion gates with no `ErrorMessage` at all, the attribute read to its closing `)]` across
     lines — enough only when the test makes one Shouldly assertion, so read the body —
     testing.md -> *Gating an assertion failure*. (#6185 TO-27: two `ShouldBe`s under a type-only gate.)
  5. continuation lines of a split chain (`\t.Select(...)`) indented more than one tab past the line above —
     the drift a scripted split leaves (#5640 NIT018: two tabs past `passkey.Columns`, its siblings one).
     No written rule fixes the depth and some tests use two tabs after `var x = ...`, so a hit means "check it
     against the sibling chains in the same test". `.cs` files with tab indentation only; a shallower
     continuation (after query syntax or a wrapped argument list) is not reported. Measured over
     `origin/master~300...origin/master`: 9 hits.
  6. gates whose `ErrorMessage` is a rendered value (`{ Id = 1, …`, `[{ …`) not anchored as
     `should be{0}<expected>{1}but` — on an assertion failure that pins the order or value the engine
     happened to return, which another provider in the gate's set need not reproduce, and a gate with no
     `ErrorTypeName` never names `Shouldly`, so checks 3 and 4 cannot see it — testing.md ->
     *Gating an assertion failure*. (#6197 TO-80: pinned DuckDB's actual order; caught by the critic.)
     AssertQuery's `<actual> <> <expected>` form carries the expected value and is not reported. Measured
     over `origin/master~300...origin/master`: 0 hits; the #6197 gate is hit.
  7. provider tokens added on a continuation line of a multi-line provider attribute (`[DataSources(` /
     `[IncludeDataSources(` / `[ActiveIssue(` / `[Throws…(` whose `)]` closes on a later line) — check 2 reads
     only the attribute's opening line, so a provider set narrowed or widened inside the wrapped list never
     reached it. (#5969 critic round 6: 92 such added lines, all seven of an amendment's sites among them,
     tallied by hand.) Reported with the attribute's opening text; read each against its reason line.
     Measured: `origin/pr/5969` 68 hits, the seven sites included (the hand tally also counted shared
     exclusion constants, which are not attributes); `origin/master~300...origin/master` 200.
  8. an added `.GetCacheMissCount(` call in a test whose attribute block and fixture both lack
     `[QueryCacheTest]` — the counter is per entity type, so a parallel test bumps it between the two
     captures — testing.md -> *Testing query cache HIT / MISS*. (#6277: `EqualsTypedRegisteredEnumCheckedPerExecution`,
     off by one on five CI configs, green locally.) The enclosing member is read from the swept file itself; a
     call in a helper is checked at each caller in the same file, and a helper with no caller there is skipped.
  9. an added `AreEqual(` whose first argument is a hand-written LINQ-to-objects copy of the query (an
     added argument line that does not read `db.` / `await`, followed by one that does) — testing.md ->
     *Test layout*, rule 3 asks new tests for `AssertQuery`. Rule 3's exceptions (scalars, object-typed
     rows, aggregates over a navigation) still use `AreEqual`, so read each hit. (#5969 round 4 NIT007:
     four new `WhereTests.Binary*` tests followed the fixture's `AreEqual` form.) Measured: `bcefe37bb` 4 hits,
     the four; `origin/master~300...origin/master` 10, whole-table `AreEqual(T, db.T)` compares among them.
     `AreEqual(<local>, <local>)` is resolved through the two locals' added `var <name> = ...;` initialisers
     (#6342 NIT003: `AreEqual(expected, query)` with both built on earlier lines was invisible). Measured with it:
     `origin/pr/6342` 17 hits, NIT003's three among them; `origin/master~300...origin/master` 60.
     `<query>.ToList().ShouldBe(<expected>)` counts too, on one line or split, when <expected> is a local built with a
     LINQ call and no `db.`, and <query> reads `db.` or a `using var` table made from it (#6427 NIT202). Measured: `b82e6ca53...122ee2f28` 7 hits, `origin/master~25...origin/master` on Tests/Linq/Linq 1.
     Not seen: an expected query written inside the `ShouldBe(` argument.
 11. an added `Issue<N>`-named type or test method (`void` / `Task` / `ValueTask`) in any test file — only the EF
     `IssueModel` and generated `Tests/Tests.T4/` scaffold output are skipped (#6463) — a test
     fixture names members for the behaviour they check and puts the issue in `[Test(Description = ...)]` —
     testing.md -> *Naming in a feature fixture*; test-review-checklist.md -> *`Issue<N>` names in a shared
     feature fixture*. (#6442 MIN001: `Issue6400Table` and its test, added among legacy `Issue4371*` members.)
     Measured: `origin/pr/6442` 2 hits, the two; `origin/master~300...origin/master` 115, most of them old
     members re-added by fixture consolidation before #6463.
 12. `localModels`: a mapped class added to a `Tests/Linq/Linq/` feature fixture with 1-3 columns, every one
     `int` / `string` / `bool` (nullable or not), and no inheritance — the shapes the shared `Parent` / `Child` /
     `Person` models already carry — testing.md -> *Core behaviour is tested on the common models*. A local type
     is right when the test needs a shape the shared models lack (DML on its own rows, a converter-typed or
     case-varying column, specific data), so read each hit. Measured: a 13-commit predicates fix 2 hits, the one
     a review raised among them; `origin/master~300...origin/master` 85.
 13. `attributePadding`: an added padded attribute (`[PrimaryKey      ]`) on a member line whose `]` misses the
     column of the attribute member line next to it — code-design.md -> *Column-aligned formatting is
     intentional*. An attribute-only line stacked above a member is not part of the column. Measured: the same
     predicates fix 4 hits, the four a review raised; `origin/master~300...origin/master` 2, both real
     (`MathFunctionTests.cs:1082`, `:1863`). Also reported: two unpadded attribute member lines whose members
     start on different columns while the block pads its member names (`Id    {`), the miss in #6448 NIT001.
     Measured with it: `origin/pr/6448` 2 hits (NIT001 and `OracleForUpdateExecutionTests.cs:22`, members two
     columns apart); `origin/master~300...origin/master` 30, so read each.
 14. `issueFixtureFiles`: a per-issue `Issue<N>Tests.cs` fixture file the branch adds (or moves into that name) -
     test-review-checklist.md -> *A new or extended per-issue `Issue<N>Tests.cs` fixture*. Check 11 flags the
     `Issue<N>` members inside it, not the file itself. (#6057 MIN001.)
 15. `shouldlyThrowAssertions`: an added Shouldly exception assertion (`.ShouldThrow<T>(`, `.ShouldThrowAsync<T>(`,
     `Should.Throw<T>(`) - testing.md asks for `Assert.That(() => ..., Throws...)`, keeping the fully qualified
     `Shouldly.Should.Throw<T>` for a test that needs the exception object, so read each hit. Measured: #5708 at
     `bf00c3547` 28 hits, the 28 round 4 converted; `origin/master~300...origin/master` 101.
 16. `regionBlocks`: an added `#region` / `#endregion` - testing.md -> *Test layout*. Measured: #5708 at `bf00c3547`
     2, the pair round 4 removed; `origin/master~300...origin/master` 390, mostly moved or regenerated code.
 17. `memberSpacing`: an added attribute or member line directly after a `}` at the same indent, with no blank line
     between the members; `*.generated.cs` and `Tests/Tests.T4/` scaffold output are exempt. (#6133 NIT006, fix-6303
     NIT005.) Measured: `origin/pr/6133` 1 hit, NIT006; `origin/master~300...origin/master` 1, real
     (`TableOptionsTests.cs:23`).
 18. `tracingWithoutDefault`: an added `UseTracing(` whose callback does not call
     `DataConnection.DefaultOnTraceConnection(` within the next 8 lines. The callback replaces the default trace
     handler, which is what writes baselines, so the test records no SQL - testing.md -> *Baselines*. A method-group
     handler that forwards elsewhere is a false positive; read each hit. (#6133.) Measured: see the check's commit.
 19. `trailingWhitespace`: an added line ending in spaces or tabs - definition-of-done.md's `git diff --check` rule,
     detected author-side. A chain split leaves it behind (#5708 round 5 NIT001, three `.Cell("AtY…") ` lines from
     `8f2029f35`; feature-6021 NIT001). Measured: #5708 at `995a3374f` 3 hits, the three; at `4261a941e` 0;
     `origin/master~300...origin/master` 72, most in `Tests/FSharp/`.
 20. `keylessLocalTables`: an added mapped class (`[Table]` above it, or `[Column]` members) with no base type and no
     `PrimaryKey` / `Identity` / `IsPrimaryKey = true` member, passed to an added `CreateLocalTable` (directly or as its
     rows) in a test whose provider attribute can reach YDB - YDB rejects `CREATE TABLE` without a key, on CI's
     `Lin u_YdbSybase` leg - testing.md -> *YDB requires a primary key on every table*. A test gated on YDB elsewhere
     (`[ActiveIssue]`, `[ThrowsForProvider]`) is a false positive, so read each hit. (#6342 MAJ002: `NullableOnlyRow`.)
     Measured: `origin/pr/6342` 1 hit, `NullableOnlyRow`; `origin/master~300...origin/master` 2.
 21. `throwsGates`: an added `[Throws…]` gate attribute (`ThrowsForProvider`, `ThrowsRequiresCorrelatedSubquery`,
     `ThrowsRequiredOuterJoins`, …), with its text. Not a defect: G-01 must name a run on every provider the gate
     covers, since a gate on a provider never run is a guess - testing.md -> *A new test in an existing fixture copies
     its sibling's capability idioms*. (#5708 round 6: TO-59's default `[ThrowsRequiresCorrelatedSubquery]`, run on
     SQLite / DuckDB only, failed six ClickHouse contexts.)
 22. `continuationChains`: an added continuation line (`\t.Where(…)`) carrying a second call at statement level, or a
     call followed by a property hop (`.ToSqlQuery().Sql;`) - testing.md -> *Test layout*, rule 1; check 1 skips
     continuation lines. (#6448 NIT003 / NIT004.) Measured: `origin/pr/6448` 6 hits, the six the review raised;
     `origin/master~300...origin/master` 136, fluent-mapping builders (`.Property(…).HasColumnName(…)`) among them.
 23. `oneLineQueries`: a query-syntax `join` or second `from` on the line of its `from` - testing.md -> *Test layout*,
     rule 2. (#6448 NIT005.) Measured: `origin/pr/6448` 2 hits, the two; `origin/master~300...origin/master` 15.
 24. `dbLessFixtures`: an added `Tests/Linq/` `[TestFixture]` class that does not derive `TestBase` while the same
     file's added lines build their own connection (`new DataConnection(`, `UseConnectionString(`) - testing.md ->
     *A provider-specific SQL test goes in that provider's `TestBase` fixture*. (#6448 MIN001.) Measured:
     `origin/pr/6448` 1 hit, `OracleForUpdateTests`; `origin/master~300...origin/master` 1, a false positive
     (`IdentityStoreVariantTests` derives `TestBase` through `IdentityTestData`), so read each.
 25. `anyExceptionAssertions`: an added bare `Throws.Exception`, with nothing after it on the same or the next line that
     pins the message or the type. It also passes on an unrelated failure - testing.md -> *Any exception accepted*.
     (#6863: an insert refused by Oracle for another reason than the test's.) Measured: `7c05cc79d` 1 hit, that one;
     `origin/master~300...origin/master` 16, all of them bare.
 26. `longIdentityTables`: an added class with `[Identity]` / `[SequenceName]` whose table name (`[Table("x")]` /
     `Name = "x"`, else the class name) is longer than 20 characters - testing.md -> *Naming a test entity's table*. It
     fails only where the test reaches Oracle 11 or Firebird < 4, so read each hit. The members of a positional record are
     read too (#6870), unless the whole record is on one line. A fluent `.IsIdentity()`, a constant
     as the name and a name passed to `CreateLocalTable` are not seen. (#6863: `RepeatingSubqueryIdentity`.) Measured: `7c05cc79d` 1 hit, that one;
     `origin/master~300...origin/master` 4.
 27. `longColumnsOnAccess`: an added mapped class with a `long` / `ulong` column, passed to an added `CreateLocalTable` in a
     test whose `[DataSources]` doesn't exclude Access (or whose `[IncludeDataSources]` names it) - Access has no 64-bit
     integer type, so `CREATE TABLE` fails on every Access leg - testing.md -> *Access has no 64-bit integer column*. A
     column with another `DataType` / `DbType` is skipped. Not seen: a value converter to `long` (#6189), a `long` added to
     an existing class. (#5943, #6189, #6268: each found by the Access legs.) Measured: #6268 at `a8da644d2` 1 hit, the
     column; at `ba93ae97a`, fixed, 0; #5943 at `45e56fa0d` 2; `origin/master~300...origin/master` 0.
 28. `issueCitedValues`: an added `[Values(X.A, X.B)]` on a parameter of enum `X`, in a test whose `//` comment cites an
     issue - an arm left out because it fails is gated instead ([ThrowsWhen], or its own method under [ActiveIssue]) -
     testing.md -> *When the arm throws on every provider*. A comment that opens with the issue's URL names the issue the
     test covers and is skipped. A list kept for another reason is a false positive, so read each hit. (#6766 SUG002;
     fix-6541 MIN001 is the same miss through an array, which is not seen.) Measured: `origin/pr/6766` 1 hit, SUG002;
     `origin/master~300...origin/master` 1, and 8 without the URL rule.
 29. `incompleteReasons`: a narrowed set whose `//` reason leaves databases unnamed ("and others", "some databases", "etc."),
     or an `[IncludeDataSources]` whose reason names databases but none that the attribute includes ("YDB has no UPDATE over
     a join" above SQLite and SQL Server) - it says nothing about the rest that is left out, so widen to `[DataSources]` with
     the named ones excluded. A reason that speaks for "the rest" is complete - testing.md -> *State the reason at the attribute*. (#6870 MIN001: three databases ran, ten
     more could.) Measured: `50d8e023c` 9 hits, all real; `059b40ee2`, fixed, 0; `origin/master~50...origin/master` 0 of 365 sets.

Raw strings
-----------
An added line strictly inside a multi-line C# raw string literal (`"""` ... `"""`, also `$"""` / `$$""""`) is data - the
expected output of a code fix, generated source - and every check skips it, except `trailingWhitespace` and
`invisibleChars` (a stripped trailing space or a raw invisible character changes the string's value). The opening and
the closing line are swept as code. Self-test: `scripts/test-diff-sweep.selftest.ps1`.
(#6430: 38 `chains` hits, all expected code-fix output in `Tests.Analyzers`; no statement-level chain was left.)

Why this script exists
----------------------
`/work-plan` amend step 4 asks for the branch's test diff to be swept against those rules and the result
recorded on the amendment's `conventions:` line. Done by hand it was done as a list of tests the author
remembered touching, and three review rounds on #5943 (2, 5, 6) each found a chain or a reason line in a
test the list omitted. This reads every added line instead.

It reports candidates, not verdicts: a provider-specific translator test with its reason in the test comment
can be fine. A fluent builder chain inside a lambda argument is not (see `chains` below). Read each hit.

Invoke directly via the PowerShell tool:

    .claude\scripts\test-diff-sweep.ps1 -Repo C:\Worktrees\linq2db\<worktree>
    .claude\scripts\test-diff-sweep.ps1 -Repo <path> -Base origin/master -Path Tests/Linq
    .claude\scripts\test-diff-sweep.ps1 -Repo . -Ref origin/pr/5640      # no worktree needed

Contract
--------
  -Repo  <path>    required; the checkout whose branch is swept (a worktree), or any clone with -Ref
  -Base  <ref>     default 'origin/master'; diffed as `<Base>...` (merge base), committed changes only
  -Ref   <ref>     sweep `<Base>...<Ref>` instead of the checkout's HEAD (a PR head, a pushed branch)
  -Path  <path>    default 'Tests/'
  -IncludeWorkingTree  also sweep uncommitted changes (`git diff <merge base of Base and HEAD>`) and untracked
                       files under -Path, every line counted as added; not with -Ref, and refused while a merge is
                       uncommitted (commit it, then -Ref HEAD). Without it (and without -Ref) the
                       uncommitted files that were left out are listed in `uncommittedNotSwept`: an empty result then says
                       nothing about them
  -OutFile <path>  write the JSON there and print one line { ok, outFile, bytes }, as style-sweep.ps1 does
  -Summary         print one line of hit counts instead, every category with zeros included: `chains 0, nestedChains 1, ...`.
                   Paste it into a work plan amendment's `conventions:` line, which needs them all; not with -OutFile

Fixer for `chains` hits: `split-test-chains.ps1 -File <path> -Lines '<n,n,...>'` (read each hit first).

`chains` holds statement-level chains. A chain nested inside parentheses or braces - a call argument,
`new X(new DataOptions().UseConfiguration(...))`, an object initializer - goes to `nestedChains`:
on #5640 those were 35 of 148 hits and none was a layout defect. That holds for `new X(new Y().Z())`
arguments, not for an NUnit constraint chain inside `Assert.That(...)` (`Is.Not.Contains(...).And.Not...`):
that is a testing.md *Test layout* rule-1 defect, so read every `nestedChains` hit for one. (#6450 NIT001.)
The same goes for a query chain inside a projection member's argument (`Sql.Between(table.Where(...).Max(...), ...)`):
testing.md's "a chain inside the projection follows rule 1" makes it a defect. (#6438 NIT001.)
A fluent chain rooted at a lambda's own parameter goes to `chains`, at any depth, so the CI Layout sweep fails on it:
`Sql.Window.DefineWindow(w => w.PartitionBy(...).OrderBy(...))`, `GetDataContext(context, o => o.UseA(...).UseB(...))`,
a `Sql.Ext` / `Sql.Window` / options builder. Chain-split leaves it on the call's line, so split it by hand.
(#6512 NIT001; #6527 NIT001, where four such options chains were filed as `nestedChains` and never read.)

Output: one JSON document — { base, path, uncommittedNotSwept: [file] (not a category), chains: [{file, line, text}], nestedChains: [...],
narrowedSets: [{file, line, attribute, lineAbove, hasReason}], narrowedWithoutReason: [the narrowedSets entries whose
lineAbove is not a comment; a single-provider translator test is exempt, so read them], issueCitedExclusions: [the narrowedSets
entries whose reason cites an issue number, and the [DataSources(...)] exclusions whose // reason describes a wrong result without
one (lose, wrong, drop, ignore, incorrect; #6736 MIN001): an excluded provider that returns a wrong result is gated with
[ActiveIssue(<n>, Configurations = ...)] instead (testing.md; #6615 SUG002, #6326 SUG001). A provider limitation tracked by an
issue is a valid exclusion, so read each], issueCitedValues: [{file, line, text, comment}; check 28],
incompleteReasons: [narrowedSets entries; check 29],
shouldlySubjectGates: [{file, line, errorMessage}],
typeOnlyShouldlyGates: [{file, line, text}], continuationIndents: [{file, line, text, expectedTabs, actualTabs}],
unanchoredAssertionGates: [{file, line, errorMessage}], limitationGates: [{file, line, details}; a gate whose
Details names a missing feature or another defect, which its issue's fix may not remove: read each],
narrowedContinuations: [{file, line, attribute, text}],
cacheMissOutsideQueryCacheTest: [{file, line, test, text}], handDuplicatedAreEqual: [{file, line, text}],
invisibleChars: [{file, line, codepoint}], issueNamedMembers: [{file, line, name}], localModels: [{file, line, name, columns}],
attributePadding: [{file, line, text, column, neighbourColumn}], issueFixtureFiles: [{file}],
shouldlyThrowAssertions: [{file, line, text}], regionBlocks: [{file, line, text}], memberSpacing: [{file, line, text}], tracingWithoutDefault: [{file, line, text}], trailingWhitespace: [{file, line, text}], keylessLocalTables: [{file, line, name}], throwsGates: [{file, line, attribute, text}], continuationChains: [{file, line, text}], oneLineQueries: [{file, line, text}], dbLessFixtures: [{file, line, name}], anyExceptionAssertions: [{file, line, text}], longIdentityTables: [{file, line, name, length}], longColumnsOnAccess: [{file, line, name, text}] }. `invisibleChars` is not test-specific: run with `-Path Source/` to
sweep product code for a raw U+FEFF / U+FFFD / control character a diff renders as nothing (#5991 NIT008).
#>

param(
	[Parameter(Mandatory)][Alias('RepoRoot')][string]$Repo,
	[string]$Base = 'origin/master',
	[string]$Ref,
	[string]$Path = 'Tests/',
	[switch]$IncludeWorkingTree,
	[string]$OutFile,
	[switch]$Summary
)

$global:ScriptBaseName = 'test-diff-sweep'
. "$PSScriptRoot/_shared.ps1"

if (-not (Test-Path -LiteralPath $Repo)) {
	Exit-WithError "repo not found: $Repo" -NextAction 'pass the absolute path of the worktree to sweep'
}

if ($Ref -and $IncludeWorkingTree) {
	Exit-WithError '-Ref and -IncludeWorkingTree are exclusive' -NextAction 'drop one: -Ref sweeps a committed ref, -IncludeWorkingTree the checkout'
}

if ($Summary -and $OutFile) {
	Exit-WithError '-Summary and -OutFile are exclusive' -NextAction 'drop one: -Summary prints the hit counts, -OutFile saves the hits'
}

$range = if ($Ref) { "$Base...$Ref" } else { "$Base..." }

# a diff against the tip of $Base would report what $Base gained since the branch point (#6711)
if ($IncludeWorkingTree) {
	# HEAD is still the pre-merge commit during a merge, so the merge base is the old branch point and every line
	# the merge brings in would be reported as the branch's own (#6151)
	$null = git -C $Repo rev-parse -q --verify MERGE_HEAD

	if ($LASTEXITCODE -eq 0) {
		Exit-WithError "a merge is in progress in $Repo, so -IncludeWorkingTree would report the merged branch's lines as this branch's" -NextAction 'commit the merge, then sweep with -Ref HEAD'
	}

	$range = git -C $Repo merge-base $Base HEAD

	if ($LASTEXITCODE -ne 0) {
		Exit-WithError "git merge-base $Base HEAD failed in $Repo" -NextAction "fetch $Base, or pass -Base <ref> that exists in the repo"
	}
}

$diff  = git -C $Repo diff --histogram -U3 $range -- $Path

if ($LASTEXITCODE -ne 0) {
	Exit-WithError "git diff $range failed in $Repo" -NextAction "fetch $Base, or pass -Base <ref> that exists in the repo"
}

# `git diff` never shows untracked files, and a new test file is the commonest thing to sweep (#4314)
if ($IncludeWorkingTree) {
	$diff = @($diff)
	foreach ($u in @(git -C $Repo ls-files --others --exclude-standard -- $Path)) {
		if ($u -notmatch '\.(cs|vb|fs)$') { continue }
		$diff += "+++ b/$u"
		$diff += '@@ -0,0 +1 @@'
		foreach ($t in (Get-Content -LiteralPath (Join-Path $Repo $u))) { $diff += "+$t" }
	}
}

$file   = ''
$line   = 0
$recent = [System.Collections.Generic.List[string]]::new()
$chains = @()
$nested = @()
$sets   = @()
$gates  = @()
$typeOnly    = @()
$indents     = @()
$unanchored  = @()
$limitations = @()
$citedValues = @()
$continued   = @()
$cacheCalls  = @()
$areEquals   = @()
$invisible   = @()
$issueNamed  = @()
$shouldlyThrows = @()
$regions     = @()
$spacing     = @()
$tracing     = @()
$trailing    = @()
$throwsGates = @()
$contChains  = @()
$oneLineQueries = @()
# check 24: added `[TestFixture]` classes not deriving TestBase, by file, and the files whose added lines build a connection
$fixtureNoBase = @{}
$buildsConn    = @{}
$pendingFixture = $null
# check 18: an added `UseTracing(` callback still looking for its `DefaultOnTraceConnection(` forward
$pendingTrace = $null
$localModels = @()
$padding     = @()
# check 12: an added class declaration in a feature fixture, reported once a mapping attribute follows it
$pendingModel = $null
# check 13: an added padded attribute whose `]` column is still to be compared with the next line
$pendingPad   = $null
$lastPadHit   = -1
# check 9: an added `AreEqual(` opening line and the argument lines added after it
$pendingAreEqual = $null
# check 9: added `var <name> = ...;` initialisers of the current file, and the one still being read
$locals       = @{}
$pendingLocal = $null
# check 9: `using var <name> = ...db...` tables of the current file, for the ShouldBe form
$dbTables     = [System.Collections.Generic.HashSet[string]]::new()
# check 20: added mapped classes without a key, the one still being read, and each file's added lines
$keylessModels = @()
$pendingKeyless = $null
# check 25: an added line ending in a bare `Throws.Exception`, whose next line may still constrain it
$anyException = @()
$pendingAny   = $null
# check 26: added identity classes with a long table name, read together with check 20
$longIdentity = @()
# check 29: narrowed sets whose reason leaves databases unnamed
$incomplete  = @()
$unnamedRx   = '(?i)\band (?:some |several |most )?others\b|\band so on\b|\betc\b|\b(?:some|several|few) (?:databases|providers)\b'
# "Oracle and the rest get it from the same code" speaks for every database that is left out
$coversAllRx = '(?i)\bthe (?:rest|others)\b|\bother (?:databases|providers)\b|\bevery(?:where)? (?:else|other)\b'
# check 27: added mapped classes with a 64-bit integer column, read together with check 20
$longModels   = @()
$addedByFile   = @{}
$pendingGate = $null
# the opening text of a provider attribute whose closing `)]` has not been seen yet, added or context line
$openAttr    = $null
$providerAttrRx = '\[(IncludeDataSources|DataSources|ActiveIssue|Throws\w*)\s*\('

function Get-Tabs([string] $text) { return ([regex]::Match($text, '^\t*')).Length }

# check 13: the column of the first `]` on an attribute-led member line, or -1; an attribute-only line
# (`[ValueConverter(...)]` stacked above the member) is not part of the aligned column
function Get-AttributeClose([string] $text) {
	if ($text -notmatch '^\t*\[[A-Z]') { return -1 }
	$close = $text.IndexOf(']')
	if (-not $text.Substring($close + 1).Trim()) { return -1 }
	return $close
}

# the nearest preceding non-blank line in $recent, without its diff prefix
function Get-PreviousLine {
	for ($i = $recent.Count - 1; $i -ge 0; $i--) {
		$t = $recent[$i] -replace '^[+ ]', ''
		if ($t.Trim()) { return $t }
	}
	return $null
}

# `typeof(X)` / `nameof(X)` / `default(X)` / `sizeof(X)` are operands, not calls: `typeof(X).GetMethod(...)` is one call
# An NUnit constraint (`Throws.TypeOf<T>().With.Message.Contains(...)`) is the one chain testing.md prescribes, not a chain to split.
function Remove-Operands([string] $text) {
	$text = [regex]::Replace($text, '\b(typeof|nameof|default|sizeof)\s*\([^()]*\)', 'x')
	return [regex]::Replace($text, '\b(Throws|Is|Has|Does)\s*\.(?:\s*\w+(?:<[^()]*>)?(?:\s*\([^()]*\))?\s*\.?)+', 'x')
}

# `).Member(` after a call, also across property hops (`(await x).Succeeded.ShouldBeTrue(`, `).Name.Name.ShouldBe(`)
# and generic arguments (`).ShouldBeOfType<U>(`, or `<U<` left open where the type list wraps). #5640: the
# `\)\s*\.\s*[A-Z]\w*\s*\(` form missed 94 such chains.
$chainPattern = '\)(\s*\.\s*\w+)*\s*\.\s*[A-Z]\w*\s*(?:<[^()]*>\s*\(|<[^()]*$|\()'

# bracket depth at each `).Member(` on the line, string literals blanked first; 0 = statement level
function Get-ChainDepths([string] $text) {
	$t = [regex]::Replace($text, '"(?:[^"\\]|\\.)*"', { param($m) '"' + (' ' * ($m.Length - 2)) + '"' })
	$t = Remove-Operands $t
	$depths = @()
	foreach ($m in [regex]::Matches($t, $chainPattern)) {
		$d = 0
		for ($i = 0; $i -le $m.Index; $i++) {
			switch ($t[$i]) { '(' { $d++ } '{' { $d++ } ')' { $d-- } '}' { $d-- } }
		}
		# the `)` of the match closed one level, so the chain itself sits at $d
		$depths += $d
	}
	return $depths
}

# a fluent chain rooted at a lambda's own parameter (`o => o.UseA(…).UseB(…)`, `w => w.PartitionBy(…).OrderBy(…)`):
# a rule-1 defect at any bracket depth, so it goes to `chains`. As `nestedChains` leads they went unread (#6512, #6527 NIT001).
function Test-LambdaRootChain([string] $text) {
	$t = [regex]::Replace($text, '"(?:[^"\\]|\\.)*"', { param($m) '"' + (' ' * ($m.Length - 2)) + '"' })
	$t = Remove-Operands $t
	foreach ($m in [regex]::Matches($t, '\b(?<p>[A-Za-z_]\w*)\s*=>\s*\k<p>\s*\.\s*\w+\s*(?:<[^()]*>\s*)?\(')) {
		# find the `)` closing the first call, then look for `.Member(` right after it
		$d = 0
		for ($i = $m.Index + $m.Length - 1; $i -lt $t.Length; $i++) {
			if ($t[$i] -eq '(') { $d++ }
			elseif ($t[$i] -eq ')') { $d--; if ($d -eq 0) { break } }
		}
		if ($i -lt $t.Length -and $t.Substring($i + 1) -match '^\s*\.\s*[A-Z]\w*\s*(?:<[^()]*>\s*)?\(') { return $true }
	}
	return $false
}

# the nearest preceding line that is not blank and not an attribute (`[Test]`, `[ActiveIssue(...)]`)
function Get-LineAbove {
	for ($i = $recent.Count - 1; $i -ge 0; $i--) {
		$t = ($recent[$i] -replace '^[+ ]', '').Trim()
		if ($t -and $t -notmatch '^\[') { return $t }
	}
	return ''
}

# whether the nearest preceding non-blank line is an attribute (`[Test]`): Get-LineAbove's comment then sits above them
function Test-AttributeDirectlyAbove {
	for ($i = $recent.Count - 1; $i -ge 0; $i--) {
		$t = ($recent[$i] -replace '^[+ ]', '').Trim()
		if ($t) { return $t -match '^\[' }
	}
	return $false
}

# For an attribute on a parameter line (`public void T(` / `[DataSources(…)] string context)`): the comment lines above
# the method's attributes, past its opening line. #6285: Get-LineAbove returned the signature for all seven such tests.
function Get-CommentAboveSignature {
	$comments  = @()
	$signature = $false
	for ($i = $recent.Count - 1; $i -ge 0; $i--) {
		$t = ($recent[$i] -replace '^[+ ]', '').Trim()
		if (-not $t -or $t -match '^\[') { if ($comments.Count -gt 0) { break } else { continue } }
		if (-not $signature -and $t -match '\($') { $signature = $true; continue }
		if ($t -match '^//') { $comments = @($t) + $comments; continue }
		break
	}
	return $comments
}

# provider families: the key matches the attribute's arguments, the value the reason comment
$providerFamilies = [ordered]@{
	Access = 'Access'; SqlCe = 'SqlCe|SQL\s*CE'; Sybase = 'Sybase'; MySql = 'MySql'; MariaDB = 'MariaDB'; Firebird = 'Firebird'
	Oracle = 'Oracle'; PostgreSQL = 'Postgre'; SqlServer = 'SQL\s*Server'; SQLite = 'SQLite'; DB2 = 'DB2'; Informix = 'Informix'
	SapHana = 'SAP\s*HANA|HANA'; ClickHouse = 'ClickHouse'; Ydb = 'YDB'; DuckDB = 'DuckDB'
}

# The 1-based numbers of the lines that lie strictly inside a multi-line C# raw string literal (`"""` ... `"""`,
# also `$"""` / `$$"""`; the opening and the closing line are not included). Their text is data - the expected
# output of a code fix, a generated source - not code, so the layout checks skip it. The scan follows the C# lexical
# grammar enough to not be fooled by a quote in a comment, a char literal or an ordinary / verbatim string.
function Get-RawStringLines([string[]] $lines) {
	$inside   = [System.Collections.Generic.HashSet[int]]::new()
	$rawQuote = 0          # > 0: inside a raw string opened with that many quotes
	$verbatim = $false     # inside a multi-line verbatim string
	$block    = $false     # inside a /* */ comment
	for ($n = 0; $n -lt $lines.Count; $n++) {
		$s = $lines[$n]
		if ($rawQuote -gt 0) { [void]$inside.Add($n + 1) }
		$i = 0
		while ($i -lt $s.Length) {
			if ($rawQuote -gt 0) {
				# the closing delimiter: a run of at least as many quotes as the opening one
				$m = [regex]::Match($s.Substring($i), '"{' + $rawQuote + ',}')
				if (-not $m.Success) { $i = $s.Length; continue }
				$i += $m.Index + $m.Length
				$rawQuote = 0
				# the closing line is code again
				[void]$inside.Remove($n + 1)
				continue
			}
			if ($verbatim) {
				$m = [regex]::Match($s.Substring($i), '^(?:[^"]|"")*"(?!")')
				if (-not $m.Success) { $i = $s.Length; continue }
				$i += $m.Length
				$verbatim = $false
				continue
			}
			if ($block) {
				$k = $s.IndexOf('*/', $i)
				if ($k -lt 0) { $i = $s.Length; continue }
				$i = $k + 2
				$block = $false
				continue
			}
			$c = $s[$i]
			if ($c -eq '/' -and $i + 1 -lt $s.Length -and $s[$i + 1] -eq '/') { break }
			if ($c -eq '/' -and $i + 1 -lt $s.Length -and $s[$i + 1] -eq '*') { $block = $true; $i += 2; continue }
			if ($c -eq "'") {
				$m = [regex]::Match($s.Substring($i), "^'(?:\\(?:u[0-9a-fA-F]{4}|x[0-9a-fA-F]{1,4}|.)|[^\\'])'")
				$i += if ($m.Success) { $m.Length } else { 1 }
				continue
			}
			if ($c -eq '"') {
				$run = [regex]::Match($s.Substring($i), '^"+').Length
				$isVerbatim = ($i -gt 0 -and $s[$i - 1] -eq '@') -or ($i -gt 1 -and $s[$i - 1] -eq '$' -and $s[$i - 2] -eq '@')
				if ($run -ge 3 -and -not $isVerbatim) { $rawQuote = $run; $i += $run; continue }
				if ($run -eq 2 -and -not $isVerbatim) { $i += 2; continue }
				if ($isVerbatim) { $verbatim = $true; $i++; continue }
				# an ordinary string, to its closing quote or the end of the line
				$m = [regex]::Match($s.Substring($i), '^"(?:[^"\\]|\\.)*"?')
				$i += $m.Length
				continue
			}
			$i++
		}
	}
	return ,$inside
}

# the lines of $file as the sweep sees them: the working tree with -IncludeWorkingTree, else the swept ref (HEAD without -Ref)
$rawLinesByFile = @{}
function Get-RawLinesOf([string] $path) {
	if (-not $rawLinesByFile.ContainsKey($path)) {
		$src = if ($IncludeWorkingTree) { @(Get-Content -LiteralPath (Join-Path $Repo $path)) }
			else { @(git -C $Repo show "$(if ($Ref) { $Ref } else { 'HEAD' }):$path") }
		$rawLinesByFile[$path] = if ($path -match '\.cs$' -and ($src -join "`n").Contains('"""')) { Get-RawStringLines $src } else { $null }
	}
	return $rawLinesByFile[$path]
}

foreach ($l in $diff) {
	if ($pendingAny) {
		if ($l -notmatch '^[+ ]\s*\.') { $anyException += $pendingAny }
		$pendingAny = $null
	}
	if ($pendingTrace -and ($l -match '^\+\+\+ ' -or $l -match '^@@ ')) { $tracing += $pendingTrace.hit; $pendingTrace = $null }
	if ($l -match '^\+\+\+ b/(.*?)\t?$') { $file = $Matches[1]; $pendingGate = $null; $openAttr = $null; $pendingModel = $null; $pendingPad = $null; $locals = @{}; $dbTables.Clear(); $pendingLocal = $null; $pendingKeyless = $null; continue }
	if ($l -match '^\+\+\+ ')          { continue }
	if ($l -match '^@@ .*\+(\d+)')    { $line = [int]$Matches[1] - 1; $recent.Clear(); $pendingGate = $null; $openAttr = $null; $pendingModel = $null; $pendingPad = $null; $pendingLocal = $null; $pendingKeyless = $null; continue }
	if ($l.StartsWith('-'))            { continue }

	$line++

	# check 18: the forward has to come within the callback's first lines, added or context
	if ($pendingTrace) {
		$body18 = if ($l.Length -gt 0) { $l.Substring(1) } else { '' }
		if ($body18 -match 'DefaultOnTraceConnection') { $pendingTrace = $null }
		elseif (--$pendingTrace.remaining -le 0) { $tracing += $pendingTrace.hit; $pendingTrace = $null }
	}

	# check 13: the line after a padded attribute, added or context, closes on the same column when it is an attribute line too
	if ($pendingPad) {
		$next  = if ($l.Length -gt 0) { $l.Substring(1) } else { '' }
		$close = Get-AttributeClose $next
		if ($close -ge 0 -and (Get-Tabs $next) -eq $pendingPad.tabs -and $close -ne $pendingPad.column -and -not $pendingPad.reported) {
			$padding += [pscustomobject]@{ file = $pendingPad.file; line = $pendingPad.line; text = $pendingPad.text; column = $pendingPad.column; neighbourColumn = $close }
			$lastPadHit = $pendingPad.line
		}
		$pendingPad = $null
	}

	# check 7: a provider token added inside a provider attribute opened on an earlier line
	$body7 = if ($l.Length -gt 0) { $l.Substring(1) } else { '' }
	if ($openAttr) {
		if ($l.StartsWith('+') -and $body7 -match '\b(TestProvName|ProviderName)\.\w+' -and $body7 -notmatch '^\s*//') {
			$continued += [pscustomobject]@{ file = $file; line = $line; attribute = $openAttr; text = $body7.Trim() }
		}
		if ($body7 -match '\)\]') { $openAttr = $null }
	}
	elseif ($body7 -match $providerAttrRx) {
		$opening = $body7.Substring($body7.IndexOf($Matches[0]))
		if ($opening -notmatch '\)\]') { $openAttr = $opening.Trim() }
	}

	# check 20: the body of an added mapped class, added or context; a class whose closing brace the hunk never shows is dropped
	if ($pendingKeyless -and $pendingKeyless.line -ne $line) {
		$body20 = if ($l.Length -gt 0) { $l.Substring(1) } else { '' }
		# a positional record ends with its last member's line, so that line is read before the record is judged
		$ends20 = $pendingKeyless.positional -and $body20 -match '\)\s*;\s*$'
		if ($ends20) {
			if ($body20 -match '\[[^\]]*\b(PrimaryKey|Identity)\b|\bIsPrimaryKey\s*=\s*true') { $pendingKeyless.keyed = $true }
			if ($body20 -match '\[[^\]]*\bColumn\b')               { $pendingKeyless.mapped = $true }
			if ($body20 -match '^\s*\[[^\]]*\b(Identity|SequenceName)\b') { $pendingKeyless.identity = $true }
		}
		if ($ends20 -or $body20 -match "^\t{$($pendingKeyless.tabs)}\}") {
			if ($pendingKeyless.mapped -and -not $pendingKeyless.keyed) { $keylessModels += $pendingKeyless }
			if ($pendingKeyless.mapped -and $pendingKeyless.longLine) { $longModels += $pendingKeyless }
			if ($pendingKeyless.identity -and $pendingKeyless.table.Length -gt 20) {
				$longIdentity += [pscustomobject]@{ file = $pendingKeyless.file; line = $pendingKeyless.line; name = $pendingKeyless.table; length = $pendingKeyless.table.Length }
			}
			$pendingKeyless = $null
		}
		else {
			if ($body20 -match '\[[^\]]*\b(PrimaryKey|Identity)\b|\bIsPrimaryKey\s*=\s*true') { $pendingKeyless.keyed = $true }
			if ($body20 -match '\[[^\]]*\bColumn\b')               { $pendingKeyless.mapped = $true }
			if ($body20 -match '^\s*\[[^\]]*\b(Identity|SequenceName)\b') { $pendingKeyless.identity = $true }
			# check 27: a 64-bit integer column; one that names another type for the database is not one there
			if (-not $pendingKeyless.longLine -and $body20 -match '^\s*(?:\[.*\]\s*)?public\s+(?:long|ulong)\??\s+\w+\s*(?:\{|;|=(?!>))' -and
				$body20 -notmatch '\bNotColumn\b|\bIsColumn\s*=\s*false|\bDbType\s*=|\bDataType\s*=\s*(?:LinqToDB\.)?DataType\.(?!U?Int64\b)') {
				$pendingKeyless.longLine = $line
				$pendingKeyless.longText = $body20.Trim()
			}
		}
	}

	# a multi-line gate attribute: its `ErrorMessage` may sit on a later line, added or context
	if ($pendingGate) {
		$body = if ($l.Length -gt 0) { $l.Substring(1) } else { '' }
		if ($body -match 'ErrorMessage\s*=') { $pendingGate = $null }
		elseif ($body -match '\)\]')        { $typeOnly += $pendingGate; $pendingGate = $null }
	}

	if ($l.StartsWith('+')) {
		$text = $l.Substring(1)

		# check 19: trailing spaces / tabs (a CR line ending is not one)
		if ($text.TrimEnd("`r") -match '[ \t]+$') {
			$trailing += [pscustomobject]@{ file = $file; line = $line; text = $text.TrimEnd("`r").Trim() }
		}

		# check 10: an invisible character typed raw (control, NBSP, format such as U+FEFF / U+200B, U+FFFD); MA0243 is off repo-wide
		$chars = $text.TrimEnd("`r").ToCharArray()
		for ($ci = 0; $ci -lt $chars.Length; $ci++) {
			$ch = $chars[$ci]
			$n  = [int]$ch
			# the file's own byte-order mark (sources carry one by convention) is not a literal
			if ($n -eq 0xFEFF -and $ci -eq 0 -and $line -eq 1) { continue }
			if (($n -lt 32 -and $n -ne 9) -or ($n -ge 0x7F -and $n -le 0xA0) -or $n -eq 0xFFFD -or [char]::GetUnicodeCategory($ch) -eq [Globalization.UnicodeCategory]::Format) {
				$invisible += [pscustomobject]@{ file = $file; line = $line; codepoint = ('U+{0:X4}' -f $n) }
				break
			}
		}

		# a line inside a multi-line raw string literal is data (expected code-fix output, generated source), not code:
		# trailing whitespace and invisible characters above still count, every layout check below does not
		if ($file -match '\.cs$' -and ($rawLines = Get-RawLinesOf $file) -and $rawLines.Contains($line)) {
			$recent.Add($l)
			if ($recent.Count -gt 40) { $recent.RemoveAt(0) }
			continue
		}

		# check 11: `Issue<N>` names belong only in the EF `IssueModel` and generated T4/CLI scaffold output, whose names
		# come from the database schema - no test file is exempt since #6463 retired the per-issue fixtures; a
		# `_Issue<N>` suffix counts too (#6037: `ViewNamedTable_Issue4831`)
		if ($file -match '\.cs$' -and $file -notmatch '/IssueModel/|^Tests/Tests\.T4/' -and $text -notmatch '^\s*//' -and
			$text -match '\b(?:(?:class|struct|record|enum|interface)\s+|(?:void|(?:Value)?Task(?:<[^()]*>)?)\s+)(?<name>(?:\w+_)?Issue\d+\w*)\b') {
			$issueNamed += [pscustomobject]@{ file = $file; line = $line; name = $Matches['name'] }
		}

		# check 15: an added Shouldly exception assertion, where testing.md asks for `Assert.That(..., Throws...)` unless the
		# test needs the exception object (#5708 round 4: 28 `ShouldThrow` sites, converted after review)
		if ($file -match '\.cs$' -and $text -notmatch '^\s*//' -and $text -match '\.\s*ShouldThrow(?:Async)?\s*<|\bShould\s*\.\s*Throw(?:Async)?\s*<') {
			$shouldlyThrows += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
		}

		# check 25: `Throws.Exception` with no constraint after it; one at the end of the line is judged with the next line
		if ($file -match '\.cs$' -and $text -notmatch '^\s*//' -and [regex]::Replace($text, '"(?:[^"\\]|\\.)*"', '""') -match '\bThrows\s*\.\s*Exception\b(?!\s*\.)') {
			$hit25 = [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
			if ($text -match '\bException\s*$') { $pendingAny = $hit25 } else { $anyException += $hit25 }
		}

		# check 21: an added Throws* gate attribute, listed so G-01 can match its provider set against the providers run
		if ($file -match '\.cs$' -and $text -match '(?:\[|,)\s*(Throws\w*)\s*(?:\(|\]|,)') {
			$throwsGates += [pscustomobject]@{ file = $file; line = $line; attribute = $Matches[1]; text = $text.Trim() }
		}

		# check 16: an added `#region` / `#endregion` in test code (testing.md -> Test layout; #5708 round 4)
		if ($file -match '\.cs$' -and $text -match '^\s*#(?:end)?region\b') {
			$regions += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
		}

		# check 18: an added `UseTracing(` callback replaces the default trace handler, which is what writes the
		# baselines (DataConnection.WriteTraceLine); it must call DataConnection.DefaultOnTraceConnection (#6133)
		if ($file -match '\.cs$' -and $text -notmatch '^\s*//' -and $text -match '\bUseTracing\s*\(' -and $text -notmatch 'DefaultOnTraceConnection') {
			$hit18 = [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
			if ($pendingTrace) { $tracing += $pendingTrace.hit }
			$pendingTrace = [pscustomobject]@{ hit = $hit18; remaining = 8 }
		}

		# check 17: an added attribute or member line straight after a `}` at the same indent - members are
		# separated by a blank line (#6133 NIT006, fix-6303 NIT005)
		# generated output is exempt, and `[Console]::Out` inside an embedded script is not an attribute
		if ($file -match '\.cs$' -and $file -notmatch '\.generated\.cs$|^Tests/Tests\.T4/' -and $recent.Count -gt 0 -and $text -notmatch '\]::' -and
			$text -match '^\t+(\[[A-Z][\w.]*\s*[(\],]|(?:public|private|protected|internal|static|sealed|async|override|readonly|const)\b)') {
			$prevRaw = $recent[$recent.Count - 1] -replace '^[+ ]', ''
			if ($prevRaw.Trim() -eq '}' -and (Get-Tabs $prevRaw) -eq (Get-Tabs $text)) {
				$spacing += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
			}
		}

		# check 12: a small mapped class added to a feature fixture, every column int / string / bool (nullable or not) -
		# the shapes Tests/Model's Parent / Child / Person already carry, so a local copy needs a reason
		if ($file -match '^Tests/Linq/Linq/.*\.cs$' -and [IO.Path]::GetFileName($file) -notmatch 'Issue' -and $text -notmatch '^\s*//') {
			if ($text -match '^\s*(?:(?:public|private|protected|internal|sealed|static|partial|abstract)\s+)*(?:class|record)\s+(?<name>\w+)') {
				# an inheritance hierarchy (a base list, or `[InheritanceMapping]` above) is a shape the shared models lack
				$modelName    = $Matches['name']
				$isHierarchy  = $text -match '\w\s*:\s*\w' -or (@($recent | Select-Object -Last 6 | Where-Object { $_ -match 'InheritanceMapping' }).Count -gt 0)
				$pendingModel = if ($isHierarchy) { $null } else { [pscustomobject]@{ file = $file; line = $line; name = $modelName; tabs = (Get-Tabs $text); columns = 0; simple = $true } }
			}
			elseif ($pendingModel -and $text -match "^\t{$($pendingModel.tabs)}\}") {
				if ($pendingModel.columns -gt 0 -and $pendingModel.columns -le 3 -and $pendingModel.simple) {
					$localModels += [pscustomobject]@{ file = $pendingModel.file; line = $pendingModel.line; name = $pendingModel.name; columns = $pendingModel.columns }
				}
				$pendingModel = $null
			}
			elseif ($pendingModel -and $text -match '\[\s*(PrimaryKey|Column|Identity)\b') {
				$pendingModel.columns++
				if ($text -notmatch '\]\s*public\s+(int|string|bool)\??\s+\w+\s*\{') { $pendingModel.simple = $false }
			}
		}

		# check 13: a padded attribute (`[PrimaryKey ]`) whose `]` misses the column of the attribute line beside it
		if ($file -match '\.cs$' -and $text -match '^\t*\[[A-Z][^\[\]]*?\s+\]\s*\S') {
			$close    = $text.IndexOf(']')
			$prev     = Get-PreviousLine
			$prevOpen = if ($null -ne $prev) { Get-AttributeClose $prev } else { -1 }
			$reported = $false
			if ($prevOpen -ge 0 -and (Get-Tabs $prev) -eq (Get-Tabs $text) -and $prevOpen -ne $close -and $lastPadHit -ne $line - 1) {
				$padding += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim(); column = $close; neighbourColumn = $prevOpen }
				$reported = $true
			}
			if ($reported) { $lastPadHit = $line }
			$pendingPad = [pscustomobject]@{ file = $file; line = $line; text = $text.Trim(); column = $close; tabs = (Get-Tabs $text); reported = ($reported -or $prevOpen -ge 0) }
		}
		# check 13, unpadded: neither attribute is padded, but the member names after them are (`Id    {`), so the
		# block is column-aligned and the `]` columns must agree too (#6448 NIT001)
		elseif ($file -match '\.cs$' -and ($close13 = Get-AttributeClose $text) -ge 0 -and $text.Substring($close13 + 1) -match '^\s*(?:public|private|protected|internal)\b') {
			$prev = Get-PreviousLine
			if ($null -ne $prev -and $prev -notmatch '^\t*\[[A-Z][^\[\]]*?\s+\]\s*\S') {
				$prevClose = Get-AttributeClose $prev
				# padding after the `]` (`[Column]          public int Value`) aligns the members too, so compare where they start
				$start     = $close13 + 1 + ([regex]::Match($text.Substring($close13 + 1), '^\s*')).Length
				$prevStart = if ($prevClose -ge 0) { $prevClose + 1 + ([regex]::Match($prev.Substring($prevClose + 1), '^\s*')).Length } else { -1 }
				if ($prevClose -ge 0 -and $prevStart -ne $start -and (Get-Tabs $prev) -eq (Get-Tabs $text) -and $lastPadHit -ne $line - 1 -and
					($text.Substring($close13 + 1) -match '\S {2,}\S' -or $prev.Substring($prevClose + 1) -match '\S {2,}\S')) {
					$padding += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim(); column = $close13; neighbourColumn = $prevClose }
					$lastPadHit = $line
				}
			}
		}

		# check 23: a query-syntax `join` (or a second `from`) on the line of its `from` - testing.md -> Test layout, rule 2
		if ($file -match '\.cs$' -and $text -notmatch '^\s*//' -and $text -match '\bfrom\s+\w+\s+in\b.*\b(?:join|from)\s+\w+\s+in\b') {
			$oneLineQueries += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
		}

		# check 24: a `[TestFixture]` class with no TestBase base type, and a connection built on an added line of the same file
		if ($file -match '^Tests/Linq/.*\.cs$' -and $text -notmatch '^\s*//') {
			# the first class after `[TestFixture]` is the fixture; a nested entity class below it is not
			if ($text -match '\[\s*TestFixture\b') { $pendingFixture = $file }
			elseif ($pendingFixture -eq $file -and $text -match '^\s*(?:(?:public|internal|sealed|static|partial|abstract)\s+)*class\s+(?<name>\w+)') {
				if ($text -notmatch '\bTestBase\b' -and -not $fixtureNoBase.ContainsKey($file)) {
					$fixtureNoBase[$file] = [pscustomobject]@{ file = $file; line = $line; name = $Matches['name'] }
				}
				$pendingFixture = $null
			}
			if ($text -match '\bnew\s+DataConnection\s*\(|\bUseConnectionString\s*\(') { $buildsConn[$file] = $true }
		}

		if ($file -match '\.cs$' -and $text -notmatch '^\s*//') {
			if (-not $addedByFile.ContainsKey($file)) { $addedByFile[$file] = [System.Collections.Generic.List[object]]::new() }
			$addedByFile[$file].Add([pscustomobject]@{ line = $line; text = $text })

			# check 20: an added mapped class, read to its closing brace below (added or context lines - a renamed class
			# keeps its key on context lines); `[Table]` above it or a `[Column]` member makes it mapped
			if ($text -match '^\s*(?:(?:public|private|protected|internal|sealed|static|partial|abstract)\s+)*(?:class|record)\s+(?<name>\w+)') {
				# a derived class inherits its key from the base, so only a class with no base type (interfaces aside) counts
				$hasBase  = $text -cmatch '\w\s*:\s*(?!I[A-Z])\w'
				$name20   = $Matches['name']
				# `[Table]` only in the attribute block directly above the declaration, not on an earlier class
				$tableAttr = $false
				$table26   = $name20
				for ($i = $recent.Count - 1; $i -ge 0; $i--) {
					$t = ($recent[$i] -replace '^[+ ]', '').Trim()
					if ($t -notmatch '^\[') { break }
					if ($t -match '^\[\s*Table\b') { $tableAttr = $true }
					if ($t -match '^\[\s*Table\s*\((?:\s*|.*\bName\s*=\s*)"([^"]+)"') { $table26 = $Matches[1] }
					# a name given as a constant is not resolved, so the class is not judged
					elseif ($t -match '^\[\s*Table\s*\((?:\s*|.*\bName\s*=\s*)[A-Za-z_][\w.]*\s*[,)]') { $table26 = '' }
				}
				$pendingKeyless = [pscustomobject]@{ file = $file; line = $line; name = $name20; tabs = (Get-Tabs $text); mapped = $tableAttr; keyed = $hasBase; table = $table26; identity = $false; longLine = 0; longText = $null; positional = $text -match '\(\s*$' }
			}

			# check 9: collect `var <name> = ...;` initialisers, read across lines to the statement's `;`
			if ($pendingLocal) {
				$pendingLocal.text += ' ' + $text.Trim()
				if ($text -match ';\s*$') { $locals[$pendingLocal.name] = $pendingLocal.text; $pendingLocal = $null }
			}
			elseif ($text -match '^\s*var\s+(?<name>\w+)\s*=\s*(?<init>.*)$') {
				$pendingLocal = [pscustomobject]@{ name = $Matches['name']; text = $Matches['init'] }
				if ($text -match ';\s*$') { $locals[$pendingLocal.name] = $pendingLocal.text; $pendingLocal = $null }
			}
		}

		# check 9: `AreEqual(<local>, <local>)` - the expected local is built without `db.`, the actual one from it
		if ($text -match '^\s*AreEqual\s*\(\s*(?<a>\w+)\s*,\s*(?<b>\w+)\s*\)\s*;' -and $locals.ContainsKey($Matches['a']) -and $locals.ContainsKey($Matches['b'])) {
			if ($locals[$Matches['a']] -notmatch '\b(db|await)\b' -and $locals[$Matches['b']] -match '\bdb\.\w') {
				$areEquals += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
			}
		}

		# check 9: `<query>.ToList().ShouldBe(<expected>)`; the query's name is on this line or on the chain's first line
		if ($text -match '^\s*using\s+var\s+(?<name>\w+)\s*=.*\bdb\.\w') { $null = $dbTables.Add($Matches['name']) }

		if ($text -match '\.ShouldBe\s*\(\s*(?<a>[A-Za-z_]\w*)\s*[,)]' -and $locals.ContainsKey($Matches['a'])) {
			$expectedInit = $locals[$Matches['a']]
			$head         = $text

			for ($i = $recent.Count - 1; $i -ge 0 -and $head -match '^\s*(\.|$)'; $i--) { $head = $recent[$i] -replace '^[+ ]', '' }

			if ($head -match '^\s*\(?\s*(?:await\s+)?(?<b>[A-Za-z_]\w*)') {
				$actual     = $Matches['b']
				$actualInit = if ($locals.ContainsKey($actual)) { $locals[$actual] } else { $actual }
				$readsDb    = $head -match '\bdb\.\w' -or $actualInit -match '\bdb\.\w' -or
					@([regex]::Matches($actualInit, '\b[A-Za-z_]\w*\b') | Where-Object { $dbTables.Contains($_.Value) }).Count -gt 0
				$linqCall   = $expectedInit -match '\.\s*(Select|SelectMany|Where|OrderBy|OrderByDescending|GroupBy|Join|GroupJoin|Distinct|Union|Concat|Except|Intersect)\s*\(' -or $expectedInit -match '^\s*\(?\s*from\s+\w+\s+in\b'
				$expectedDb = $expectedInit -match '\b(db|await)\b' -or
					@([regex]::Matches($expectedInit, '\b[A-Za-z_]\w*\b') | Where-Object { $dbTables.Contains($_.Value) }).Count -gt 0

				if ($readsDb -and $linqCall -and -not $expectedDb) { $areEquals += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() } }
			}
		}

		# check 9: the expected argument reads no `db.`, the actual argument after it does
		if ($pendingAreEqual -and $text.Trim()) {
			$pendingAreEqual.args += $text.Trim()
			if ($pendingAreEqual.args.Count -eq 2) {
				if ($pendingAreEqual.args[0] -notmatch '\b(db|await)\b' -and $pendingAreEqual.args[1] -match '\bdb\.\w') {
					$areEquals += [pscustomobject]@{ file = $pendingAreEqual.file; line = $pendingAreEqual.line; text = $pendingAreEqual.args[0] }
				}
				$pendingAreEqual = $null
			}
		}
		elseif ($text -match '^\s*AreEqual\s*\(\s*$') {
			$pendingAreEqual = [pscustomobject]@{ file = $file; line = $line; args = @() }
		}
		elseif ($text -match '^\s*AreEqual\s*\((?<a>[^,]+),\s*(?<b>.+)\)\s*;' -and $Matches['a'] -notmatch '\b(db|await)\b' -and $Matches['b'] -match '\bdb\.\w') {
			$areEquals += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
		}

		# a call followed by `.Member(` on the same line, not a continuation line and not a comment
		if ((Remove-Operands $text) -match $chainPattern -and $text -notmatch '^\s*\.' -and $text -notmatch '^\s*//') {
			$hit = [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
			if (@(Get-ChainDepths $text | Where-Object { $_ -le 0 }).Count -gt 0 -or (Test-LambdaRootChain $text)) { $chains += $hit } else { $nested += $hit }
		}

		# check 22: a continuation line carrying more than one call, or a call and a property hop
		# (`.Where(…).AsOracle().ForUpdateNoWaitHint();`, `.ToSqlQuery().Sql;`) - the `^\s*\.` lines skipped above (#6448 NIT003/NIT004)
		if ($file -match '\.cs$' -and $text -match '^\s*\.' -and $text -notmatch '^\s*//') {
			$cont = Remove-Operands $text
			$hop  = [regex]::Replace($cont, '"(?:[^"\\]|\\.)*"', '""') -match '\)\s*\.\s*[A-Z]\w*\s*[;,)]?\s*$'
			if (@(Get-ChainDepths $text | Where-Object { $_ -le 0 }).Count -gt 0 -or $hop) {
				$contChains += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
			}
		}

		# a chain continuation: one tab past a receiver line, at most one past a continuation above it
		if ($file -match '\.cs$' -and $text -match '^\t+\.\s*[A-Za-z_]' -and $text -notmatch '^\t* ') {
			$prev = Get-PreviousLine
			if ($null -ne $prev -and $prev -notmatch '^\t* ' -and $prev -notmatch '[\(\{,]\s*$|=>\s*$') {
				$actual  = Get-Tabs $text
				$prevTab = Get-Tabs $prev
				$isCont  = $prev -match '^\t*\.'
				# over-indentation only: a shallower continuation follows query syntax or a wrapped argument list
				$bad     = $actual -gt $prevTab + 1
				if ($bad) {
					$indents += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim(); expectedTabs = $prevTab + 1; actualTabs = $actual }
				}
			}
		}

		if ($text -match '\[(IncludeDataSources|DataSources)\s*\((?<args>[^\]]*)\)') {
			# every -match below overwrites $Matches
			$attribute  = $Matches[0]
			$attrArgs   = $Matches['args']
			$isNarrowed = $Matches[1] -eq 'IncludeDataSources' -or ($attrArgs -match '\S' -and $attrArgs -notmatch '^\s*(true|false)\s*$')
			# A whitelist of Feature* constants (`FeatureOutputQuery`) names its capability: the providers left out lack it
			# (#6299: five hits on a pattern 190 master tests use without a comment)
			$isFeature  = $Matches[1] -eq 'IncludeDataSources' -and $attrArgs -match '^\s*((true|false)\s*,\s*)?Feature\w+(\s*,\s*Feature\w+)*\s*$'

			if ($isNarrowed) {
				$above     = Get-LineAbove
				$hasReason = [bool]($above -and $above -match '^\s*//') -or $isFeature
				# On a parameter line the line above is the signature. The comment above [Test] usually describes the test,
				# so it counts as the reason only when it names a provider family the attribute names.
				if (-not $hasReason -and $above -match '\($' -and $text -match '\]\s*[\w<>\[\]?,.]+\s+\w+\s*[,)]') {
					$block = (Get-CommentAboveSignature) -join ' '
					if ($block) {
						$above     = $block
						$named     = @($providerFamilies.Keys | Where-Object { $attrArgs -match $_ })
						# "independent of the provider" is a reason that names no family (#6444: 22 false hits)
						$hasReason = $named.Count -eq 0 -or @($named | Where-Object { $block -match $providerFamilies[$_] }).Count -gt 0 -or
							$block -match '(?i)independent of (the )?provider|provider[- ](independent|agnostic)'
					}
				}
				# A one-line signature under [Test] with an exclusion: the comment above the attributes describes the test the
				# same way, so the same family check applies. #6342: two exclusions passed on a mechanism comment naming no
				# provider. Not for [IncludeDataSources]: a whitelist's reason is usually the feature, which names no family.
				elseif ($hasReason -and $attribute -match '^\[DataSources' -and $text -match '^\s*(public|internal|protected|private)\b' -and (Test-AttributeDirectlyAbove)) {
					$block = (Get-CommentAboveSignature | Where-Object { $_ -notmatch '^///' }) -join ' '
					if ($block) {
						$above     = $block
						$named     = @($providerFamilies.Keys | Where-Object { $attrArgs -match $_ })
						$hasReason = $named.Count -eq 0 -or @($named | Where-Object { $block -match $providerFamilies[$_] }).Count -gt 0 -or
							$block -match '(?i)independent of (the )?provider|provider[- ](independent|agnostic)'
					}
				}
				$sets += [pscustomobject]@{
					file      = $file
					line      = $line
					attribute = $attribute
					lineAbove = $above
					hasReason = $hasReason
				}
				# check 29
				if ($hasReason -and -not $isFeature) {
					$reason = @(Get-CommentAboveSignature | Where-Object { $_ -notmatch '^///' }) -join ' '
					if (-not $reason) { $reason = $above }
					$inReason = @($providerFamilies.Keys | Where-Object { $reason -match $providerFamilies[$_] })
					$noneIn   = $attribute -match '^\[IncludeDataSources' -and $reason -notmatch $coversAllRx -and $inReason.Count -gt 0 -and @($inReason | Where-Object { $attrArgs -match $_ }).Count -eq 0
					if ($noneIn -or $reason -match $unnamedRx) {
						$incomplete += [pscustomobject]@{ file = $file; line = $line; attribute = $attribute; lineAbove = $reason }
					}
				}
			}
		}

		# check 28: every argument is a member of the parameter's own enum, so a plain `[Values]` would run them all
		if ($text -match '\[Values\s*\((?<args>[^\])]+)\)\]\s*(?:[\w.]+\.)?(?<type>\w+)\??\s+\w+') {
			$valuesText = $Matches[0]
			$member     = '^(?:\w+\.)*' + $Matches['type'] + '\.\w+$'

			if (@($Matches['args'] -split ',' | Where-Object { $_.Trim() -notmatch $member }).Count -eq 0) {
				$block = (Get-CommentAboveSignature | Where-Object { $_ -notmatch '^///' }) -join ' '

				# a comment that opens with the issue's URL names the issue the test covers, not a reason for a missing value
				if ($block -match '(?<![\w/])(?:linq2db)?#\d{3,}\b|/issues/\d+' -and $block -notmatch '^//\s*https?://') {
					$citedValues += [pscustomobject]@{ file = $file; line = $line; text = $valuesText; comment = $block }
				}
			}
		}

		# a member-access chain starting lower-case (`records[2].FirstName`, `t.Single().Value`) is an expression,
		# not an expected value - values such as `CONVERT(varchar(4), 123)` do not fit the shape
		if ($text -match '\[(ActiveIssue|ThrowsForProvider)\b' -and $text -match 'Shouldly' -and $text -match 'ErrorMessage\s*=\s*"(?<msg>(?:[^"\\]|\\.)*)"') {
			$msg = $Matches['msg'] -replace '\\"', '"'

			if ($msg -notmatch '(?i)\bshould\b' -and $msg -match '^[a-z_]\w*(\.\w+|\[[^\]]*\]|\([^()]*\))*$') {
				$gates += [pscustomobject]@{ file = $file; line = $line; errorMessage = $msg }
			}
		}

		if ($text -match '\[(ActiveIssue|ThrowsForProvider)\b' -and $text -match 'ErrorMessage\s*=\s*"(?<msg>(?:[^"\\]|\\.)*)"') {
			$msg = $Matches['msg'] -replace '\\"', '"'

			# `<actual> <> <expected>` is AssertQuery's message, which carries the expected value too
			if ($msg -match '\{ \w+ = |\[\{' -and $msg -notmatch '(?s)should be\{0\}.*\{1\}but' -and $msg -notmatch ' <> ') {
				$unanchored += [pscustomobject]@{ file = $file; line = $line; errorMessage = $msg }
			}
		}

		# a gate that describes a missing feature or another defect outlives its issue (#6587); Details has its own
		# line in most gates, so the line is matched, not the attribute
		if ($text -match '\bDetails\s*=\s*"(?<det>(?:[^"\\]|\\.)*)"' -and
			$Matches['det'] -match '(?i)\bhas no\b|\bcannot parse\b|\bdoes not support\b|\bno \w+(?: \w+)? support\b|\brejects\b.*\binstead of\b|\b(?:different|another|separate) defect\b') {
			$limitations += [pscustomobject]@{ file = $file; line = $line; details = $text.Trim() }
		}

		# not an attribute line: a gate's `ErrorMessage` may quote the call
		if ($text -match '\.GetCacheMissCount\s*\(' -and $text -notmatch '^\s*(//|\[)') {
			$cacheCalls += [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
		}

		if ($text -match '\[(ActiveIssue|ThrowsForProvider)\b' -and $text -match 'Shouldly' -and $text -notmatch 'ErrorMessage\s*=') {
			$rec = [pscustomobject]@{ file = $file; line = $line; text = $text.Trim() }
			if ($text -match '\)\]') { $typeOnly += $rec } else { $pendingGate = $rec }
		}
	}

	if (-not $l.StartsWith('+')) { $pendingModel = $null }

	$recent.Add($l)
	# room for a long attribute block between a reason comment and its parameter-line [DataSources] (#6553: six lines)
	if ($recent.Count -gt 40) { $recent.RemoveAt(0) }
}
if ($pendingTrace) { $tracing += $pendingTrace.hit; $pendingTrace = $null }
if ($pendingAny) { $anyException += $pendingAny }

# checks 20 and 27: whether an added `CreateLocalTable` creates a table for the class $m in a test whose provider attribute
# passes $reaches, a filter over the attribute's kind ('include' / 'exclude' / 'feature') and its text
$sweptFiles = @{}
function Test-LocalTableReach($m, [scriptblock] $reaches) {
	$added = @($addedByFile[$m.file])
	if (-not ($added.text -match '\bCreateLocalTable\b')) { return $false }
	if (-not $sweptFiles.ContainsKey($m.file)) {
		$sweptFiles[$m.file] = if ($IncludeWorkingTree) { @(Get-Content -LiteralPath (Join-Path $Repo $m.file)) }
			else { @(git -C $Repo show "$(if ($Ref) { $Ref } else { 'HEAD' }):$($m.file)") }
	}
	$src = $sweptFiles[$m.file]
	# the type named on an added `CreateLocalTable` line, or as the element of the rows it is given (`X[] rows`, `new X`,
	# `List<X>`) with a `CreateLocalTable` within the next lines - not the model's own `X[] Data` - in a test whose provider
	# attribute is read from the swept file. Most such local tables sit in tests narrowed to other providers.
	$n = [regex]::Escape($m.name)
	foreach ($u in $added) {
		$create = -1
		if ($u.text -match '\bCreateLocalTable\b' -and $u.text -match "\b$n\b") { $create = $u.line - 1 }
		elseif ($u.text -match "\b$n\s*\[\]|\bnew\s+$n\b|\b(?:List|IEnumerable|IList)<$n>") {
			for ($k = $u.line - 1; $k -le [Math]::Min($src.Count - 1, $u.line + 9); $k++) { if ($src[$k] -match '\bCreateLocalTable\b') { $create = $k; break } }
			# rows written inline, below the call: `db.CreateLocalTable(` / `[` / `new X { … },` (#6268)
			for ($k = $u.line - 2; $create -lt 0 -and $k -ge [Math]::Max(0, $u.line - 5); $k--) { if ($src[$k] -match '\bCreateLocalTable\s*\(\s*(?:\w+,\s*)?(?:\[|new\s*\[\]\s*\{?)?\s*$') { $create = $k } }
		}
		if ($create -lt 0) { continue }
		# the provider attribute of the test holding the `CreateLocalTable` call
		for ($j = $create; $j -ge [Math]::Max(0, $create - 60); $j--) {
			$a    = $src[$j]
			$kind = if ($a -match '\[\s*IncludeDataSources\s*\(') { 'include' }
				elseif ($a -match '\[\s*DataSources\s*[\(\]]') { 'exclude' }
				elseif ($a -match '\[\s*\w+(?:ContextSource|DataSources)\s*[\(\]]') { 'feature' }
			if (-not $kind) { continue }
			# a provider list wrapped over several lines, read to its closing `)]`
			if ($kind -ne 'feature') {
				$a = $a.Substring([regex]::Match($a, '\[\s*(?:Include)?DataSources\b').Index)
				for ($k = $j + 1; $a -match '^\[\s*\w+\s*\(' -and $a -notmatch '\)\s*\]' -and $k -lt [Math]::Min($src.Count, $j + 12); $k++) { $a += ' ' + $src[$k].Trim() }
			}
			if (& $reaches $kind $a) { return $true }
			break
		}
	}
	return $false
}

# check 20: a keyless model whose table a test reaching YDB creates: an `[IncludeDataSources]` naming it, or a
# `[DataSources]` / feature source not excluding it
$keylessTables = @($keylessModels | Where-Object {
	Test-LocalTableReach $_ { param($kind, $a) if ($kind -eq 'include') { $a -match 'Ydb' } else { $a -notmatch 'Ydb' } }
} | ForEach-Object { [pscustomobject]@{ file = $_.file; line = $_.line; name = $_.name } })

# check 27: a 64-bit integer column in a table that a test reaching Access creates. The feature sources (CTE, merge, ...)
# leave Access out, so only `[DataSources]` not excluding it and `[IncludeDataSources]` naming it count
$longColumns = @($longModels | Where-Object {
	Test-LocalTableReach $_ { param($kind, $a) switch ($kind) { 'include' { $a -match 'Access' } 'exclude' { $a -notmatch '\bAll(?:Native)?Access\b' } default { $false } } }
} | ForEach-Object { [pscustomobject]@{ file = $_.file; line = $_.longLine; name = $_.name; text = $_.longText } })
# check 8: read each file once, at the swept state, and look for `[QueryCacheTest]` on the test and its fixture
$signatureRx = '^\s*(?:(?:public|private|protected|internal|static|async|override|virtual|sealed|unsafe)\s+)*(?!(?:return|await|yield|throw|new|else|var)\b)[\w<>\[\],\?\.]+\s+(\w+)\s*(?:<[^()]*>)?\s*\('

# the names of the tests reaching line $idx without `[QueryCacheTest]` on the test or its fixture
function Get-UncoveredTests($src, [int] $idx, [int] $depth) {
	# the enclosing member: shallower than every line passed on the way up, so a local function whose body closed
	# above the call is skipped; a bare `{` sits at its signature's depth and does not count
	$min = Get-Tabs $src[$idx]
	$sig = -1
	for ($i = $idx - 1; $i -ge 0; $i--) {
		if (-not $src[$i].Trim()) { continue }
		$t = Get-Tabs $src[$i]
		if ($t -lt $min -and $src[$i] -match $signatureRx) { $sig = $i; break }
		if ($t -lt $min -and $src[$i].Trim() -ne '{') { $min = $t }
	}
	if ($sig -lt 0) { return @() }
	$name = ([regex]::Match($src[$sig], $signatureRx)).Groups[1].Value

	# the attribute block, wrapped attributes included: up to the blank line or `}` / `;` ending the member above
	$attrs = @()
	for ($i = $sig - 1; $i -ge 0 -and $src[$i].Trim() -and $src[$i] -notmatch '[;{}]\s*$'; $i--) { $attrs += $src[$i] }

	if (-not ($attrs -match '^\s*\[\s*Test(Case\w*)?\b')) {
		if ($depth -ge 2) { return @() }
		$out = @()
		for ($i = 0; $i -lt $src.Count; $i++) {
			if ($i -ne $sig -and $src[$i] -match "\b$name\s*(<[^()]*>)?\s*\(" -and $src[$i] -notmatch '^\s*//') { $out += Get-UncoveredTests $src $i ($depth + 1) }
		}
		return $out | Select-Object -Unique
	}

	if ($attrs -match 'QueryCacheTest') { return @() }
	for ($k = $sig; $k -ge 0; $k--) {
		# the enclosing class, not a nested one declared above the test
		if ($src[$k] -match '\bclass\s+\w+' -and (Get-Tabs $src[$k]) -lt (Get-Tabs $src[$sig])) {
			for ($i = $k - 1; $i -ge 0 -and $src[$i].Trim() -and $src[$i] -notmatch '[;{}]\s*$'; $i--) { if ($src[$i] -match 'QueryCacheTest') { return @() } }
			break
		}
	}
	return @($name)
}

$cacheOutside = @()
$fileText     = @{}
foreach ($c in $cacheCalls) {
	if (-not $fileText.ContainsKey($c.file)) {
		$fileText[$c.file] = if ($IncludeWorkingTree) { @(Get-Content -LiteralPath (Join-Path $Repo $c.file)) }
			else { @(git -C $Repo show "$(if ($Ref) { $Ref } else { 'HEAD' }):$($c.file)") }
	}
	$src = $fileText[$c.file]

	# a call in a helper is checked at each caller in the same file; a helper called from nowhere here is skipped
	foreach ($u in @(Get-UncoveredTests $src ($c.line - 1) 0)) {
		$cacheOutside += [pscustomobject]@{ file = $c.file; line = $c.line; test = $u; text = $c.text }
	}
}

# check 14: a per-issue fixture file the branch adds - `--no-renames` so a fixture moved into such a name counts too
$issueFixtures = @(git -C $Repo diff --name-only --no-renames --diff-filter=A $range -- $Path)
if ($IncludeWorkingTree) { $issueFixtures += @(git -C $Repo ls-files --others --exclude-standard -- $Path) }
$issueFixtures = @($issueFixtures | Where-Object { $_ -match '(^|/)Issue\d+\w*Tests\.(cs|vb|fs)$' } | ForEach-Object { [pscustomobject]@{ file = $_ } })

# check 24: report a TestBase-less fixture only when the same file's added lines build their own connection
$dbLessFixtures = @($fixtureNoBase.Values | Where-Object { $buildsConn.ContainsKey($_.file) } | Sort-Object file)

# a clean result over committed changes only reads as a pass for tests that are not committed yet
$notSwept = @()
if (-not $Ref -and -not $IncludeWorkingTree) {
	$notSwept = @(@(git -C $Repo diff --name-only HEAD -- $Path) + @(git -C $Repo ls-files --others --exclude-standard -- $Path) | Where-Object { $_ -match '\.(cs|vb|fs)$' } | Sort-Object -Unique)
}

# a reason that describes a wrong result: 5 of the 936 exclusions on master at 3244eb039, 3 of them real
$wrongResultRx = '(?i)\b(?:los(?:es?|t|ing)|wrong(?:ly)?|drop(?:s|ped)?|ignor(?:es?|ed|ing)|incorrect(?:ly)?)\b'

# work-plan.ps1 reads the category list by regex from the ordered hashtable below and the ConvertTo-Json that
# closes it: keep that shape, and don't quote the shape in a comment above it.
$json = [ordered]@{
	base                 = $range
	path                 = $Path
	uncommittedNotSwept  = $notSwept
	chains               = @($chains)
	nestedChains         = @($nested)
	narrowedSets         = @($sets)
	narrowedWithoutReason = @($sets | Where-Object { -not $_.hasReason })
	issueCitedExclusions = @($sets | Where-Object { $_.lineAbove -match '(?<![\w/])(?:linq2db)?#\d{3,}\b|/issues/\d+' -or
		($_.attribute -match '^\[DataSources' -and $_.lineAbove -match '^\s*//(?!/)' -and $_.lineAbove -match $wrongResultRx) })
	issueCitedValues = @($citedValues)
	incompleteReasons = @($incomplete)
	shouldlySubjectGates = @($gates)
	typeOnlyShouldlyGates = @($typeOnly)
	continuationIndents  = @($indents)
	unanchoredAssertionGates = @($unanchored)
	limitationGates = @($limitations)
	narrowedContinuations = @($continued)
	cacheMissOutsideQueryCacheTest = @($cacheOutside)
	handDuplicatedAreEqual = @($areEquals)
	invisibleChars = @($invisible)
	issueNamedMembers = @($issueNamed)
	localModels = @($localModels)
	attributePadding = @($padding)
	issueFixtureFiles = @($issueFixtures)
	shouldlyThrowAssertions = @($shouldlyThrows)
	regionBlocks = @($regions)
	memberSpacing = @($spacing)
	tracingWithoutDefault = @($tracing)
	trailingWhitespace = @($trailing)
	keylessLocalTables = @($keylessTables)
	throwsGates = @($throwsGates)
	continuationChains = @($contChains)
	oneLineQueries = @($oneLineQueries)
	dbLessFixtures = @($dbLessFixtures)
	anyExceptionAssertions = @($anyException)
	longIdentityTables = @($longIdentity)
	longColumnsOnAccess = @($longColumns)
} | ConvertTo-Json -Depth 4

if ($Summary) {
	$categories = ($json | ConvertFrom-Json).PSObject.Properties | Where-Object { $_.Name -notin 'base', 'path', 'uncommittedNotSwept' }
	$line = ($categories | ForEach-Object { "$($_.Name) $(@($_.Value).Count)" }) -join ', '
	if ($notSwept.Count -gt 0) { $line += "; NOT SWEPT: $($notSwept.Count) uncommitted file(s), pass -IncludeWorkingTree" }
	$line
	return
}

if (-not $OutFile) {
	$json
	return
}

$full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)
$dir  = [System.IO.Path]::GetDirectoryName($full)
if ($dir) { [void][System.IO.Directory]::CreateDirectory($dir) }
[System.IO.File]::WriteAllText($full, $json, [System.Text.UTF8Encoding]::new($false))
[ordered]@{ ok = $true; outFile = $full; bytes = ([System.IO.FileInfo]::new($full)).Length } | ConvertTo-Json -Compress
