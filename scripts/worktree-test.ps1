#!/usr/bin/env pwsh
<#
Build and run a test project inside a **worktree** and return a parsed pass/fail
summary, in one allowlisted pwsh call.

Why this script exists
----------------------
Running a PR's *own* new tests can't go through `/test` + `test-runner`: those
tests don't exist in the primary clone, and `test-runner` is Bash-only so it
can't `Set-Location` into the worktree (see `.claude/docs/worktree.md` ->
"Reviewing / verifying a PR's own new tests"). The hand-rolled alternative is a
`Set-Location <worktree>; dotnet test --project ... > <abs log>` one-liner that
has to be retyped per TFM / filter / provider, and gets three details wrong on a
regular basis:

  1. `Set-Location` and `dotnet` MUST be one invocation - the PowerShell tool's
     cwd does not survive between calls, so a separate `Set-Location` silently
     leaves the build running against the primary clone.
  2. The log redirect MUST be an absolute path - the run's cwd is the worktree,
     so a relative `>` lands in the wrong tree.
  3. MTP prints only *failed* / *skipped* tests per-test; the pass count exists
     only in the `Test run summary:` block, so "N passed" has to be parsed out
     rather than eyeballed.

This script does all three and returns the summary as JSON, so the caller never
has to grep the log to find out what happened.

Contract
--------

Input (named parameters):
  -RepoRoot      <path>    required; the worktree root (absolute)
  -Project       <path>    required; test project, relative to RepoRoot
  -Tfm           <string>  optional; e.g. net10.0 - omit to build every TFM
  -Filter        <string>  optional; passed through to --filter. Rejected (exit 1) when its terms are
                           separated by whitespace instead of '|' / '&' - the usual PowerShell
                           `'A|' + (...) -join '|'` precedence slip, which the test host otherwise
                           reports as an unhandled TestPlatformFormatException at start. Unbalanced
                           parentheses are rejected too, `Name\(` included.
  -Provider      <list>    optional; passed through to --provider (comma list). Base names
                           only: a provider's run includes its `.LinqService` cases, and a
                           `.LinqService` name is refused (see testing.md -> "pass the BASE
                           provider name"). A name without a connection string in the config
                           section the run reads (NETFX / NET100 / NET110) is refused too,
                           before anything builds or runs.
  -Configuration <string>  optional; default Debug. Testing builds only $(LatestTargetFramework), so
                           Testing with another -Tfm is refused (exit 1)
  -LogPath       <path>    optional; absolute path for the captured output.
                           Default: <RepoRoot>/.build/.agents/worktree-test-<project>[-<tfm>]-<pid>-<HHmmssfff>.log.
                           The timestamp matters: several calls from one PowerShell
                           process share the PID, and a later run would overwrite an
                           earlier run's log - the evidence of a failure you still
                           have to read.
  -SerialBuild             optional; build first as its own step, with -m:1
                           -p:UseSharedCompilation=false, to <LogPath>-build.log.
                           Reach for it when a run is killed mid-flight leaving an
                           empty log: on a loaded box the implicit parallel build
                           dies repeatedly where the serial one does not, and
                           splitting the steps makes the next kill diagnosable -
                           which log is empty says which step died. The tests run
                           on that build with `--no-build`. Slower, so it is opt-in.
  -SharedCompilation       optional; with -SerialBuild, builds with
                           -p:UseSharedCompilation=true instead of the default
                           false. Reach for it when the build is killed for LOW
                           MEMORY (as opposed to CS8032 / MSB4166 / a stale
                           server): forcing false spawns a fresh csc.exe that
                           must page in its own multi-GB working set, while the
                           resident VBCSCompiler already has one, so on a starved
                           box false is what gets killed. See
                           `.claude/docs/windows-dev-gotchas.md` -> "A build
                           killed for memory inverts the UseSharedCompilation
                           advice".
  -NoRestore               optional; adds `--no-restore` to the -SerialBuild /
                           -BuildProperty build step. Safe once the worktree has restored at least
                           once, and skips a startup spike that is itself enough
                           to be killed on a starved box.
  -BuildProperty <list>    optional; MSBuild properties as `Name=Value`, each passed as
                           `-p:Name=Value` to a build step of its own (to
                           <LogPath>-build.log), and the tests then run with
                           --no-build: `dotnet test` hands a `-p:` it doesn't
                           recognise to the test platform (testing.md -> "Don't
                           pass MSBuild switches to `dotnet test`"). For a branch
                           whose base predates a package-vulnerability bump on
                           master, restore fails NU1902 / NU1903 until the next
                           master merge: `-BuildProperty NuGetAudit=false`.
                           Comma-separated like -ExpectTests; a value holding a
                           `;` spells it `%3B`. Exclusive with -NoBuild.
  -OutputDetailed         optional; adds `--output Detailed`. MTP routes a test's
                           stdout to the run output only when the test FAILS or is
                           skipped, so a passing probe's `TestContext.Out.WriteLine`
                           / `Console.WriteLine` is generated and then discarded.
                           Pass this whenever the point of the run is to READ
                           something the test printed (generated SQL, a row dump, a
                           caught exception). Without it the usual outcome is a green
                           run with an empty log and a second build to recover the
                           output. See `.claude/docs/testing.md` -> "Capturing a
                           passing test's exception / stack".
  -NoTestProgress          optional; suppress the `--test-progress` flag this script
                           passes by default.
  -NoBuild                 optional; adds `--no-build` and skips any build, reusing the
                           worktree's existing output. For a re-run with another
                           provider or filter after a build already succeeded — the
                           hand-run test exe it replaces loses this script's parsed
                           summary. Exclusive with -SerialBuild. A run against a stale
                           or missing build fails or tests old code; it does not rebuild.
  -LockWaitMinutes <n>     optional, default 30. Two runs over one test output kill each other: every run's startup
                           deletes and re-copies the output's Database folder. So a run waits while another run of
                           this script has the same project, configuration and TFM, reports the wait as
                           `waitedForRunSeconds`, and gives up after <n> minutes with an error naming that run.
                           With -PerProvider each provider takes its own turn. (#6749: two sweeps started side by side
                           locked each other's TestData.MS.sqlite, and three providers ran nothing.)
  -NoCreateDatabase        optional; by default a Tests/Linq or Tests.Playground run with -Filter and
                           -Provider gets `FullyQualifiedName~CreateData.CreateDatabase|` prepended to
                           the filter (reported as `createDatabaseAdded`), since without it every
                           provider test first waits out a 2-minute readiness timeout. This switch
                           keeps the filter as given.
  -ExpectTests   <list>    optional; test METHOD names (no class, no arguments) that
                           must have run. Implies -OutputDetailed, since MTP lists a
                           passed test only in that mode. Any name with no passed /
                           failed / skipped line lands in `missingTests` and fails the
                           run (exit 1). Use it when a broad filter carries a test you
                           just wrote: the summary counts alone cannot show that the
                           new test was among them. A comma-separated string is split,
                           since -File delivers `-ExpectTests A,B` as one element.
                           With -PerProvider the list is checked on every provider, so
                           a test whose data-source attribute leaves a provider out
                           (`IncludeDataSources(AllSQLite)` on a DuckDB leg) is
                           `missingTests` there and fails a run whose tests all passed:
                           name only tests every requested provider runs, or split the
                           call. (#5708 A-27.)
  -LinqToDBAsset <tfm>     optional; `netstandard2.0` only. Runs the tests against
                           linq2db's netstandard2.0 code paths: the asset a modern-
                           runtime app loads once its runtime's TFM is dropped, or
                           when it consumes linq2db through a netstandard2.0 library.
                           Requires -Tfm (a net8+ test TFM). Builds the test project
                           (unless -NoBuild), then builds Source/LinqToDB at -Tfm with
                           the ns2.0 define set (no NET8_0_OR_GREATER / SUPPORTS_* /
                           ADO_*, plus NETSTANDARD2_0). It overlays that linq2db.dll/.pdb
                           onto the test output, runs with --no-build, restores the
                           test output and rebuilds Source/LinqToDB normally.
                           A *simulation*, by necessity: the real ns2.0 binary can't
                           host tests compiled against net8+, whose `with` on a linq2db
                           record calls a covariant `<Clone>$` that ns2.0 lacks. It
                           reproduces every TFM gate. It does not reproduce ns2.0's
                           polyfilled-type identities (`Index`, `Range`, `IsExternalInit`
                           bind to the BCL types here). A test that calls an API the
                           asset lacks fails with MissingMethodException - a feature-
                           parity gap, not a break. CI has no such leg: this is the only
                           way to prove an ns2.0 fix red. See
                           `.claude/docs/code-design.md` -> "A TFM gate may withhold a
                           feature, never recognition of unchanged source".
  -PerProvider             optional; with a -Provider list, runs each provider as its own
                           invocation - its own log and summary - one after another, and
                           prints `{ ok, complete, pending, summary: [ { provider, ok, exitCode,
                           total, failed, failedMethods } ], providers: [ { provider, result } ] }`
                           with each `result` the single-run JSON below. With -OutFile the file is
                           rewritten after every provider: until the last one `complete` and `ok`
                           are false and `pending` names the providers still to run. A failure message is
                           cut to -FailureLines lines (8); raise it when an AssertQuery
                           diff's failing rows sit further down. The first run builds (unless
                           -NoBuild); the rest pass -NoBuild. For a probe or sweep across
                           providers, where a combined run's failures cannot be told apart
                           by provider at a glance and one database is driven by one
                           process at a time. Exclusive with -LogPath. Each base
                           provider's run includes its remote cases and the
                           remote-vs-direct baselines check.
  -OutFile       <path>    optional; write the result JSON there, print one compact line
                           (see below). The way to keep a -PerProvider result.
  -GroupFailures           optional; adds `failureGroups`: every failure (not just the
                           first -MaxFailures) grouped by test METHOD, with a count and
                           the first message line. For triaging a broad sweep, where a
                           few hundred failures fall into a few dozen causes.

`--test-progress` is passed by default, per `.claude/docs/agent-rules.md` ->
"Every hand-run `dotnet test` / test-exe invocation carries `--test-progress`".
Without it there is no heartbeat at `.build/.agents/test-progress.<tfm>.<pid>.json`,
a long run is unobservable, and - worse - the ABSENCE of a heartbeat is the corpus's
own evidence that a run never started, so a flagless run is indistinguishable from a
dead one.

The exception is the bare-NUnit hosts: the DB-free analyzer-fixture projects (`Tests/Tests.Analyzers`,
`Tests/Tests.Analyzers.Internal`, and any future sibling) and the CLI tests (`Tests/LinqToDB.CLI`,
#5991). They host a bare NUnit MTP
runner that does not register the extension, so the option reaches the test
application, which prints its help and exits 5 - surfaced as `Zero tests ran`, which
is byte-identical to the symptom of a bad `--filter`. This script skips the flag
automatically when `-Project` matches `Tests.Analyzers` or `Tests.LinqToDB.CLI`; `-NoTestProgress` forces it
off for anything else. The `testProgress` field in the JSON output reports what was
actually decided, so a `Zero tests ran` result can be checked against it rather than
guessed at.

Output (stdout, single JSON object):
  {
    "ok":        true,               // exitCode 0
    "exitCode":  0,
    "buildFailed": false,            // true when the run never reached the tests
    "repoRoot":  "C:/Worktrees/...",
    "project":   "Tests/.../X.csproj",
    "logPath":   "C:/.../worktree-test-X-net10.0-1234.log",
    "testProgress": true,            // whether --test-progress was actually passed
    "linqToDBAsset": "netstandard2.0", // only with -LinqToDBAsset; the asset the tests ran against
    "summary":   { "total": 186, "failed": 0, "succeeded": 168, "skipped": 18, "duration": "36s 628ms" },
    "failedTests": [ "SomeTest", ... ],
    "failedFullNames": [ "Tests.Linq.AssociationTests.Test2(\"SQLite.MS\")", ... ],
                                     // from the run's TRX report, with the class; failedTests carries the method
                                     // only, which is ambiguous for common names (Test2). Empty when no TRX was
                                     // written (bare-NUnit hosts, where --test-progress is skipped too)
    "failures":  [ { "test": "SomeTest(\"SQLite.MS\")", "message": [ "Shouldly...", ... ] } ],
                                     // first -MaxFailures (20) distinct failures, each with up to
                                     // -FailureLines (8) message lines - stack frames and the
                                     // captured DataConnection trace dropped; read logPath for the SQL
    "missingTests": [ ... ],         // only with -ExpectTests; names that did not run
    "waitedForRunSeconds": 42,       // only when the run waited for another one on the same test output (-LockWaitMinutes)
    "staleBuild": "C:/.../X.cs",     // only with -NoBuild -Tfm; a source newer than every assembly in the test output (stale run)
    "touched": [ "Tests/Tests.Playground/TestTemplate.cs" ],
                                     // Tests.Playground without -NoBuild: modified / untracked sources whose timestamp was
                                     // set to now before the build, so a probe copied in with an old timestamp compiles
    "retriedBuild": true,            // only when the build failed without a compiler error (a dead build node, MSB4242), and
                                     // was run again; the first log is kept beside logPath as *-attempt1.log
    "buildErrors": [ "...: error CS0246: ..." ],
                                     // only when the inline build failed (not with -NoBuild): `dotnet test` drops the
                                     // compiler output, so the script re-runs `dotnet build` into buildLogPath and lists
                                     // the first 10 errors; empty means the reruns failed without a compiler error too
    "failureGroups": [ { "test": "TrimLeft", "count": 2, "message": "LinqToDB.LinqToDBException : ..." } ],
                                     // only with -GroupFailures; one entry per failed method
    "hint":      "..."               // only for a recognised environment failure (NuGet cache lock), or
                                     // failures in a Tests/Linq run whose filter lacks CreateData.CreateDatabase
  }

-OutFile <path> writes that JSON to the file and prints one compact `{ ok, outFile, bytes, summary }` line. With
-PerProvider its `ok` is the runs' verdict (every provider's run ok), not just "file written": a provider whose test
host was stopped mid-run reads `ok:false` there, with its own `ok` / `exitCode` in `summary`. A single run's `ok` is
its verdict too (#6647: it read `ok:true` over a run of zero tests).
Use it to keep a result: with -PerProvider the JSON goes to [Console]::Out, so `*> file` captures nothing
(#5906: two empty result files).

`summary` is null when no `Test run summary:` block was produced (typically a
build failure - check `buildFailed` and read `logPath`).

Exit codes:
  0 = the run completed AND every test passed
  1 = bad input (missing RepoRoot / Project), or the run failed (build break or
      test failures) - inspect the JSON + log
#>

param(
    [Parameter(Mandatory)][string]$RepoRoot,
    [Parameter(Mandatory)][string]$Project,
    [string]$Tfm,
    [string]$Filter,
    [string[]]$Provider,
    [string]$Configuration = 'Debug',
    [string]$LogPath,
    [switch]$SerialBuild,
    [switch]$OutputDetailed,
    [switch]$SharedCompilation,
    [switch]$NoRestore,
    [string[]]$BuildProperty,
    [switch]$NoTestProgress,
    [switch]$NoBuild,
    [switch]$NoCreateDatabase,
    [string[]]$ExpectTests,
    [string]$LinqToDBAsset,
    [switch]$GroupFailures,
    [int]$FailureLines = 8,
    [int]$MaxFailures  = 20,
    [switch]$PerProvider,
    [int]$LockWaitMinutes = 30,
    [string]$OutFile
)

. "$PSScriptRoot/_shared.ps1"

$ErrorActionPreference = 'Stop'

# -File passes `-ExpectTests A,B` as the single string "A,B".
$ExpectTests = @($ExpectTests | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$BuildProperty = @($BuildProperty | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$propArgs      = @($BuildProperty | ForEach-Object { "-p:$_" })

# `'A|' + (@(...) | % { ... }) -join '|'` concatenates before it joins, so the terms arrive space-separated. The test
# host then dies at start (TestPlatformFormatException, exit -532462766), which reads like a host crash (#6185).
if ($Filter -match '[^\s|&(!]\s+(FullyQualifiedName|Name|ClassName|Category|TestCategory)[~=!]') {
    Exit-WithError -Message "-Filter has terms separated by whitespace, not '|' or '&': $Filter" -NextAction "build the term list first, then join it: `$f = `$parts -join '|'"
}

# The NUnit adapter's filter tokenizer reads to the closing parenthesis and never stops at the end of the text, so an
# unbalanced one (`FullyQualifiedName~Test\(`) ends in OutOfMemoryException with zero tests run (#6647).
if ([regex]::Matches($Filter, '\(').Count -ne [regex]::Matches($Filter, '\)').Count) {
    Exit-WithError -Message "-Filter has unbalanced parentheses: $Filter" -NextAction 'drop the parenthesis from the test name: FullyQualifiedName~Class.Method matches every case'
}

# -PerProvider: one run, log and summary per provider, sequentially - a failure is attributed to its provider and each
# provider's database is driven by one process at a time. The first run may build; the rest reuse its output.
$Provider = @($Provider | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
# DataSources adds <provider>.LinqService to every base provider it runs, so a .LinqService name becomes
# <provider>.LinqService.LinqService, which has no connection string: it runs only CreateDatabase (#6116) and adds nothing.
$remote = @($Provider | Where-Object { $_ -like '*.LinqService' })
if ($remote.Count -gt 0) { Exit-WithError -Message "a .LinqService provider is never passed: $($remote -join ', ')" -NextAction 'pass the base provider; its run includes the .LinqService cases' }

# A provider test waits up to 2 minutes for its provider's CreateDatabase (testing.md -> "can also look like a hang"),
# so a filtered provider run without it stalls before running anything (#6472: 14 minutes for one test).
$createDatabaseAdded = $false
if (-not $NoCreateDatabase -and $Filter -and $Provider.Count -gt 0 -and
    $Project -match 'Tests[\\/](Linq[\\/]|Tests\.Playground)' -and $Filter -notmatch 'CreateData\.CreateDatabase') {
    $Filter              = "FullyQualifiedName~CreateData.CreateDatabase|$Filter"
    $createDatabaseAdded = $true
}

# Connection names the test host would see for the section, merged as Tests/Base/Tools/SettingsReader.cs does it: both files,
# then the BasedOn chain, a user BasedOn winning. $null when the files or the section can't be read: the host reports that.
function Get-DefinedConnection([string]$Root, [string]$Section) {
    $options = [System.Text.Json.JsonDocumentOptions]@{ CommentHandling = 'Skip'; AllowTrailingCommas = $true }
    $configs = @(foreach ($name in 'UserDataProviders.json', 'DataProviders.json') {
        # the host takes the nearest file at or above its output directory, so a parent of the worktree counts too
        for ($dir = $Root; $dir; $dir = Split-Path -Parent $dir) {
            $path = Join-Path $dir $name
            if (Test-Path -LiteralPath $path -PathType Leaf) {
                try { [System.Text.Json.JsonDocument]::Parse([System.IO.File]::ReadAllText($path), $options).RootElement } catch { return $null }
                break
            }
        }
    })

    $names = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $seen  = [System.Collections.Generic.HashSet[string]]::new()
    while ($Section) {
        if (-not $seen.Add($Section)) { return $null }
        $next  = $null
        $found = $false
        foreach ($config in $configs) {
            $node = $config.EnumerateObject() | Where-Object { $_.Name -ceq $Section } | Select-Object -Last 1
            if (-not $node) { continue }
            $found = $true
            foreach ($p in $node.Value.EnumerateObject()) {
                if ($p.Name -ceq 'BasedOn' -and -not $next)                          { $next = $p.Value.GetString() }
                if ($p.Name -ceq 'Connections' -and $p.Value.ValueKind -eq 'Object') { foreach ($c in $p.Value.EnumerateObject()) { [void]$names.Add($c.Name) } }
            }
        }
        if (-not $found) { return $null }
        $Section = $next
    }
    return , $names
}

# A provider without a connection string fails every test with "Configuration '<name>' is not defined", which reads like a
# broken change; in a -PerProvider list it surfaces only once its turn comes (#6749: Oracle.23.Managed, after a long queue).
if ($Provider.Count -gt 0 -and (Test-Path -LiteralPath $RepoRoot -PathType Container)) {
    $configRoot = (Resolve-Path -LiteralPath $RepoRoot).Path
    $configTfm  = $Tfm
    if (-not $configTfm -and $Configuration -eq 'Testing') {
        $propsFile = Join-Path $configRoot 'Build/TargetFrameworks.props'
        if ((Test-Path -LiteralPath $propsFile) -and (Get-Content -Raw -LiteralPath $propsFile) -match '<LatestTargetFramework>([^<]+)</LatestTargetFramework>') { $configTfm = $Matches[1] }
    }

    # the section names of TestUtils.GetConfigName; without a TFM the run covers several, so only a name no section has is refused
    $sections = @(if ($configTfm -match '^net4\d')              { 'NETFX' }
                  elseif ($configTfm -match '^net(\d+)\.(\d+)') { "NET$($Matches[1])$($Matches[2])" }
                  elseif (-not $configTfm)                      { 'NETFX', 'NET100', 'NET110' })
    $defined  = @(foreach ($section in $sections) { $set = Get-DefinedConnection $configRoot $section; if ($null -ne $set) { , $set } })

    if ($defined.Count -gt 0) {
        $undefined = @($Provider | Where-Object { $name = $_; -not ($defined | Where-Object { $_.Contains($name) }) })
        if ($undefined.Count -gt 0) {
            # the closest names: same family, e.g. Oracle.19.Managed for Oracle.23.Managed
            $families = @($undefined | ForEach-Object { $_.Split('.')[0] } | Select-Object -Unique)
            $similar  = @($defined | ForEach-Object { $_ } | Where-Object { $_.Split('.')[0] -in $families } | Sort-Object -Unique)
            Exit-WithError -Message "no connection string for $($undefined -join ', ') in section $($sections -join ' / ') of UserDataProviders.json / DataProviders.json" `
                -NextAction $(if ($similar.Count) { "pass a defined provider: $($similar -join ', ')" } else { 'define the connection (/test-providers), or drop the provider' })
        }
    }
}

if ($PerProvider) {
    if ($Provider.Count -lt 1) { Exit-WithError -Message '-PerProvider needs -Provider' -NextAction 'pass -Provider a,b,c' }
    if ($LogPath)             { Exit-WithError -Message '-PerProvider writes one log per provider; drop -LogPath' -NextAction 'omit -LogPath' }

    $passThrough = @()
    foreach ($kv in $PSBoundParameters.GetEnumerator()) {
        if ($kv.Key -in 'Provider', 'PerProvider', 'NoBuild', 'SerialBuild', 'SharedCompilation', 'NoRestore', 'BuildProperty', 'OutFile') { continue }
        if ($kv.Value -is [System.Management.Automation.SwitchParameter]) { if ($kv.Value) { $passThrough += "-$($kv.Key)" } }
        elseif ($kv.Value -is [array]) { $passThrough += "-$($kv.Key)"; $passThrough += ($kv.Value -join ',') }
        else { $passThrough += "-$($kv.Key)"; $passThrough += [string]$kv.Value }
    }

    # `complete` is false until every provider ran, and `ok` with it, so a partial file never reads as a green sweep.
    function Get-PerProviderResult([object[]]$Done) {
        $complete = $Done.Count -eq $Provider.Count
        [ordered]@{
            ok        = $complete -and -not ($Done | Where-Object { -not $_.result.ok })
            complete  = $complete
            pending   = @($Provider | Select-Object -Skip $Done.Count)
            # One line per provider, so a sweep reads at a glance without walking every result.
            summary   = @($Done | ForEach-Object {
                [ordered]@{
                    provider      = $_.provider
                    ok            = [bool]$_.result.ok
                    exitCode      = $_.result.exitCode
                    total         = $_.result.summary.total
                    failed        = $_.result.summary.failed
                    failedMethods = @($_.result.failedTests | ForEach-Object { $_ -replace '\(.*$', '' } | Select-Object -Unique)
                }
            })
            providers = $Done
        }
    }

    # Saved before the first run, over a previous run's file, and after each one: a sweep that is cancelled keeps the
    # providers it finished (#6749: nine results had to be read from the logs).
    function Save-PartialResult([object[]]$Done) {
        if (-not $OutFile) { return }
        $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($full))
        [System.IO.File]::WriteAllText("$full.tmp", ((Get-PerProviderResult $Done) | ConvertTo-Json -Depth 100), [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::Move("$full.tmp", $full, $true)
    }

    $runs = @()
    Save-PartialResult $runs
    for ($i = 0; $i -lt $Provider.Count; $i++) {
        # @() around the whole if: a one-element result unrolls to a string, and splatting a string into a native
        # command passes it character by character.
        $buildArgs = @(if ($i -gt 0 -or $NoBuild) { '-NoBuild' }
                       else { if ($SerialBuild) { '-SerialBuild' }; if ($SharedCompilation) { '-SharedCompilation' }; if ($NoRestore) { '-NoRestore' }
                              if ($BuildProperty.Count) { '-BuildProperty'; $BuildProperty -join ',' } })
        $out  = & pwsh -NoProfile -File $PSCommandPath @passThrough -Provider $Provider[$i] @buildArgs
        $code = $LASTEXITCODE
        $json = ($out | Out-String).Trim()
        $run  = $null
        if ($json) { try { $run = $json | ConvertFrom-Json } catch { $run = $null } }
        if ($null -eq $run) { $run = [pscustomobject]@{ ok = $false; exitCode = $code; error = $(if ($json) { $json } else { 'no JSON output - see the error on stderr above' }) } }
        $runs += [pscustomobject]@{ provider = $Provider[$i]; result = $run }
        Save-PartialResult $runs
        if ($i -eq 0 -and $run.buildFailed) { break }
    }

    # The compact -OutFile line's own `ok` means "file written"; override it with the runs' verdict, or a provider whose
    # test host was stopped (test-cap hook, exit -1/255) still reads ok:true there (#6617: 2 of 1022 tests ran).
    $all = Get-PerProviderResult $runs
    Write-JsonOutput -OutFile $OutFile -Summary @{ ok = $all.ok; summary = $all.summary } -InputObject $all
    exit ($(if ($all.ok) { 0 } else { 1 }))
}

if (-not (Test-Path -LiteralPath $RepoRoot -PathType Container)) {
    Exit-WithError -Message "RepoRoot not found: $RepoRoot" -NextAction 'pass -RepoRoot <absolute worktree path>'
}

$repoFull    = (Resolve-Path -LiteralPath $RepoRoot).Path
$projectFull = Join-Path $repoFull $Project

if (-not (Test-Path -LiteralPath $projectFull -PathType Leaf)) {
    Exit-WithError -Message "Project not found under RepoRoot: $projectFull" -NextAction 'pass -Project <path relative to RepoRoot>'
}

if (-not $LogPath) {
    $logDir = Join-Path $repoFull '.build/.agents'
    if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }
    $stem    = [System.IO.Path]::GetFileNameWithoutExtension($Project)
    $suffix  = if ($Tfm) { "-$Tfm" } else { '' }
    $LogPath = Join-Path $logDir "worktree-test-$stem$suffix-$PID-$(Get-Date -Format 'HHmmssfff').log"
}

if (-not [System.IO.Path]::IsPathRooted($LogPath)) {
    Exit-WithError -Message "LogPath must be absolute (the run's cwd is the worktree): $LogPath" -NextAction 'pass -LogPath <absolute path>'
}

$logParent = Split-Path -Parent $LogPath
if (-not (Test-Path -LiteralPath $logParent)) { New-Item -ItemType Directory -Force -Path $logParent | Out-Null }

$buildLogPath = $null

if ($NoBuild -and $SerialBuild) {
    Exit-WithError -Message '-NoBuild and -SerialBuild are mutually exclusive' -NextAction 'drop one of them'
}

if ($NoBuild -and $BuildProperty.Count) {
    Exit-WithError -Message '-NoBuild and -BuildProperty are mutually exclusive: the properties apply to a build' -NextAction 'drop one of them'
}

if ($LinqToDBAsset -and -not $Tfm) {
    Exit-WithError -Message '-LinqToDBAsset needs -Tfm: the overlay replaces linq2db.dll in one TFM output folder' -NextAction 'pass -Tfm net10.0'
}

if ($LinqToDBAsset -and $LinqToDBAsset -ne 'netstandard2.0') {
    Exit-WithError -Message "-LinqToDBAsset supports netstandard2.0 only, not $LinqToDBAsset" -NextAction 'pass -LinqToDBAsset netstandard2.0'
}

# Tests/Directory.Build.props narrows a Testing build to $(LatestTargetFramework). Any other -Tfm builds nothing,
# and `dotnet test` then prints only "No test projects were found" after the build. (#6581, 2026-12-18)
if ($Configuration -eq 'Testing' -and $Tfm) {
    $tfmProps = Join-Path $repoFull 'Build/TargetFrameworks.props'
    if ((Test-Path -LiteralPath $tfmProps) -and ((Get-Content -Raw -LiteralPath $tfmProps) -match '<LatestTargetFramework>([^<]+)</LatestTargetFramework>') -and $Matches[1] -ne $Tfm) {
        Exit-WithError -Message "-Configuration Testing builds only $($Matches[1]), not $Tfm" -NextAction "pass -Tfm $($Matches[1]), or -Configuration Debug for $Tfm"
    }
}

# One run at a time per test output (see -LockWaitMinutes). A Testing build has one TFM, so -Tfm doesn't separate two outputs there.
$lockName   = (@($Project, $Configuration) + @(if ($Tfm -and $Configuration -ne 'Testing') { $Tfm })) -join '-' -replace '[^\w.-]', '_'
$lockPath   = Join-Path $repoFull ".build/.agents/worktree-test-$lockName.lock"
$lockHolder = "$lockPath.txt"
[void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($lockPath))
$runLock    = $null
$lockClock  = [System.Diagnostics.Stopwatch]::StartNew()
while (-not $runLock) {
    try { $runLock = [System.IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [System.IO.IOException] {
        if ($lockClock.Elapsed.TotalMinutes -ge $LockWaitMinutes) {
            $holder = if (Test-Path -LiteralPath $lockHolder) { (Get-Content -Raw -LiteralPath $lockHolder).Trim() } else { 'unknown' }
            Exit-WithError -Message "another run still uses this test output after $LockWaitMinutes minutes: $holder" -NextAction 'wait for that run, or pass a longer -LockWaitMinutes'
        }
        Start-Sleep -Seconds 2
    }
}
$waitedSeconds = [int]$lockClock.Elapsed.TotalSeconds
[System.IO.File]::WriteAllText($lockHolder, "pid $PID, started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), provider $($Provider -join ','), filter $Filter")

# On by default (see the header). Skipped for the analyzer-fixture projects, whose bare MTP
# runner does not register the extension and answers the flag with its help text + exit 5.
$useTestProgress = (-not $NoTestProgress) -and ($Project -notmatch 'Tests\.Analyzers|Tests\.LinqToDB\.CLI')

# A probe copied into the playground keeps its source file's timestamp (Copy-Item preserves LastWriteTime), and the
# incremental build then skips the compile, so the run executes the previous probe or zero tests (#6444). Touch the
# playground's modified and untracked sources before any build. Playground only: that is where probes are copied in.
$touched = @()
if (-not $NoBuild -and $Project -match 'Tests\.Playground') {
    $changed = & git -C $repoFull status --porcelain --untracked-files=all -- (Split-Path -Parent $projectFull) 2>$null
    foreach ($line in $changed) {
        $rel = $line.Substring(3).Trim('"')
        if ($rel -notmatch '\.(cs|fs|vb)$') { continue }
        $full = Join-Path $repoFull $rel
        if (Test-Path -LiteralPath $full) {
            (Get-Item -LiteralPath $full).LastWriteTimeUtc = [DateTime]::UtcNow
            $touched += $rel
        }
    }
}

# A build that failed before it compiled anything: no error line at all, or only MSB4242 (the SDK resolver lost its
# worker node). One rerun clears it, and without it a queued job loses its place (#4436, #6735).
function Test-FailedBeforeCompiling([string]$BuildLog) {
    return -not (Select-String -LiteralPath $BuildLog -Pattern ': error ' | Where-Object { $_.Line -notmatch ': error MSB4242:' })
}

$retriedBuild = $false

if ($SerialBuild -or $BuildProperty.Count) {
    $buildLogPath = $LogPath -replace '\.log$', '-build.log'
    $buildArgs    = @('build', $projectFull, '-c', $Configuration) + $propArgs
    if ($SerialBuild) {
        # UseSharedCompilation=false is the default because a stale VBCSCompiler is the usual cause of a
        # killed build. Under MEMORY pressure it is backwards - a fresh csc.exe needs its own multi-GB
        # working set while the resident server already has one - hence -SharedCompilation.
        $buildArgs += @('-m:1', $(if ($SharedCompilation) { '-p:UseSharedCompilation=true' } else { '-p:UseSharedCompilation=false' }))
    }
    if ($NoRestore) { $buildArgs += '--no-restore' }
    if ($Tfm) { $buildArgs += @('-f', $Tfm) }

    Push-Location -LiteralPath $repoFull
    try {
        & dotnet @buildArgs *> $buildLogPath
        $buildExit = $LASTEXITCODE
        if ($buildExit -ne 0 -and (Test-FailedBeforeCompiling $buildLogPath)) {
            $retriedBuild = $true
            Copy-Item -LiteralPath $buildLogPath -Destination ($buildLogPath -replace '\.log$', '-attempt1.log') -Force
            & dotnet @buildArgs *> $buildLogPath
            $buildExit = $LASTEXITCODE
        }
    }
    finally {
        Pop-Location
    }

    if ($buildExit -ne 0) {
        [ordered]@{
            ok           = $false
            exitCode     = $buildExit
            buildFailed  = $true
            repoRoot     = $repoFull
            project      = $Project
            logPath      = $buildLogPath
            buildLogPath = $buildLogPath
            testProgress = $useTestProgress
            summary      = $null
            failedTests  = @()
        } | ConvertTo-Json -Depth 5

        $runLock.Dispose()
        exit 1
    }

    # dotnet test would build again, without the properties and in parallel: a passed -SerialBuild was followed by a
    # parallel build that died with MSB4242, and no test ran (#6277)
    $NoBuild = $true
}

function Get-MSBuildProperty([string]$ProjectPath, [string]$Property, [string]$TargetFramework) {
    $value = & dotnet msbuild $ProjectPath "-getProperty:$Property" "-p:Configuration=$Configuration" "-p:TargetFramework=$TargetFramework"
    if ($LASTEXITCODE -ne 0 -or -not $value) {
        Exit-WithError -Message "could not evaluate $Property of $ProjectPath ($TargetFramework)" -NextAction 'check that the project restores'
    }
    return ($value | Select-Object -Last 1).Trim()
}

# The overlay: the test host runs linq2db compiled at the test TFM with the asset TFM's define set (see
# -LinqToDBAsset in the header). The real ns2.0 binary can't be overlaid: tests compiled against net8+ call
# records' covariant `<Clone>$`, which the ns2.0 build doesn't have.
$overlay = $null
if ($LinqToDBAsset) {
    $assetProject = Join-Path $repoFull 'Source/LinqToDB/LinqToDB.csproj'
    if (-not $buildLogPath) { $buildLogPath = $LogPath -replace '\.log$', '-build.log' }

    $assetDefines  = @((Get-MSBuildProperty $assetProject 'DefineConstants' $LinqToDBAsset) -split ';' | Where-Object { $_ })
    # The SDK adds these in a target, after evaluation, so -getProperty doesn't report them.
    $assetDefines += 'NETSTANDARD', 'NETSTANDARD2_0', 'NETSTANDARD1_0_OR_GREATER', 'NETSTANDARD1_1_OR_GREATER', 'NETSTANDARD1_2_OR_GREATER',
                     'NETSTANDARD1_3_OR_GREATER', 'NETSTANDARD1_4_OR_GREATER', 'NETSTANDARD1_5_OR_GREATER', 'NETSTANDARD1_6_OR_GREATER', 'NETSTANDARD2_0_OR_GREATER'

    # Warnings off: the asset's code compiled against the net BCL warns where the real asset doesn't (CS0114 on
    # BulkCopyReader.DisposeAsync - a new slot, which is the asset's actual semantics - and nullable flow).
    $simulateArgs = @('build', $assetProject, '-c', $Configuration, '-f', $Tfm, '-p:BuildProjectReferences=false',
        '-p:TreatWarningsAsErrors=false', '-p:DisableImplicitFrameworkDefines=true', "-p:DefineConstants=$($assetDefines -join '%3B')") + $propArgs
    $restoreArgs  = @('build', $assetProject, '-c', $Configuration, '-f', $Tfm, '-p:BuildProjectReferences=false') + $propArgs

    Push-Location -LiteralPath $repoFull
    try {
        $steps = @(, $simulateArgs)
        if (-not $NoBuild -and -not $SerialBuild) {
            $steps = @(, @('build', $projectFull, '-c', $Configuration, '-f', $Tfm)) + $steps
        }
        foreach ($step in $steps) {
            & dotnet @step *>> $buildLogPath
            if ($LASTEXITCODE -ne 0) {
                [ordered]@{
                    ok            = $false
                    exitCode      = $LASTEXITCODE
                    buildFailed   = $true
                    repoRoot      = $repoFull
                    project       = $Project
                    logPath       = $buildLogPath
                    buildLogPath  = $buildLogPath
                    linqToDBAsset = $LinqToDBAsset
                    summary       = $null
                    failedTests   = @()
                } | ConvertTo-Json -Depth 5
                $runLock.Dispose()
                exit 1
            }
        }

        $assetDll = Get-MSBuildProperty $assetProject 'TargetPath' $Tfm
        $outDir   = Get-MSBuildProperty $projectFull  'TargetDir'  $Tfm
    }
    finally {
        Pop-Location
    }

    $targetDll = Join-Path $outDir (Split-Path -Leaf $assetDll)
    if (-not (Test-Path -LiteralPath $assetDll) -or -not (Test-Path -LiteralPath $targetDll)) {
        Exit-WithError -Message "overlay source or target missing: $assetDll -> $targetDll" -NextAction 'build both projects once without -NoBuild'
    }

    $backupDir = Join-Path (Split-Path -Parent $LogPath) "linqtodb-asset-backup-$PID"
    New-Item -ItemType Directory -Force -Path $backupDir | Out-Null

    $overlay = foreach ($ext in '.dll', '.pdb') {
        $from = [System.IO.Path]::ChangeExtension($assetDll,  $ext)
        $to   = [System.IO.Path]::ChangeExtension($targetDll, $ext)
        if (-not (Test-Path -LiteralPath $from)) { continue }
        $backup = $null
        if (Test-Path -LiteralPath $to) {
            $backup = Join-Path $backupDir (Split-Path -Leaf $to)
            Copy-Item -LiteralPath $to -Destination $backup -Force
        }
        Copy-Item -LiteralPath $from -Destination $to -Force
        [pscustomobject]@{ Target = $to; Backup = $backup }
    }

    $NoBuild = $true
}

$dotnetArgs = @('test', '--project', $projectFull, '-c', $Configuration)
if ($Tfm)      { $dotnetArgs += @('-f', $Tfm) }
if ($Filter)   { $dotnetArgs += @('--filter', $Filter) }
if ($Provider.Count -gt 0) { $dotnetArgs += @('--provider', ($Provider -join ',')) }
if ($OutputDetailed -or $ExpectTests) { $dotnetArgs += @('--output', 'Detailed') }
if ($useTestProgress) { $dotnetArgs += '--test-progress' }

# The console names a failed test by method only; the TRX report carries its class. Gated like --test-progress:
# a bare-NUnit host rejects MTP options.
$trxDir = Join-Path (Split-Path -Parent $LogPath) ([System.IO.Path]::GetFileNameWithoutExtension($LogPath) + '-trx')
if ($useTestProgress) { $dotnetArgs += @('--report-trx', '--report-trx-filename', 'run.trx', '--results-directory', $trxDir) }
if ($NoBuild) { $dotnetArgs += '--no-build' }

# -NoBuild after a failed build runs the previous assembly without saying so (#5673: a failed master-control build
# reported results from stale code). A source newer than the test assembly is reported, not fatal.
$staleBuild = $null
if ($NoBuild -and -not $LinqToDBAsset -and $Tfm) {
    $targetPath = & dotnet msbuild $projectFull '-getProperty:TargetPath' "-p:Configuration=$Configuration" "-p:TargetFramework=$Tfm" 2>$null | Select-Object -Last 1
    if ($LASTEXITCODE -eq 0 -and $targetPath -and (Test-Path -LiteralPath $targetPath.Trim())) {
        # The newest assembly in the output, not the test assembly: a body-only change to a referenced project leaves
        # its reference assembly unchanged, so the build skips recompiling the tests (#5640: a fresh build read stale).
        $builtAt = (Get-ChildItem -LiteralPath (Split-Path -Parent $targetPath.Trim()) -Filter *.dll -File |
            Sort-Object LastWriteTimeUtc -Descending |
            Select-Object -First 1).LastWriteTimeUtc
        $newest  = Get-ChildItem -LiteralPath (Split-Path -Parent $projectFull), (Join-Path $repoFull 'Source') -Recurse -Filter *.cs -File -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch '[\\/](obj|bin)[\\/]' } |
            Sort-Object LastWriteTimeUtc -Descending |
            Select-Object -First 1
        if ($newest -and $newest.LastWriteTimeUtc -gt $builtAt) { $staleBuild = $newest.FullName }
    }
}

# .runsettings is resolved relative to the run's cwd, so it must be looked up in the worktree.
$runSettings = Join-Path $repoFull '.runsettings'
if (Test-Path -LiteralPath $runSettings) { $dotnetArgs += @('--settings', $runSettings) }

Push-Location -LiteralPath $repoFull
try {
    & dotnet @dotnetArgs *> $LogPath
    $exitCode = $LASTEXITCODE
}
finally {
    Pop-Location

    # Put the original asset back, timestamps included, and rebuild Source/LinqToDB's own output, which the
    # simulated build replaced: a later `--no-build` run must not pick the simulation up.
    foreach ($o in @($overlay)) {
        if (-not $o) { continue }
        if ($o.Backup) { Copy-Item -LiteralPath $o.Backup -Destination $o.Target -Force }
        else           { Remove-Item -LiteralPath $o.Target -Force }
    }
    if ($LinqToDBAsset) {
        if ($overlay) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
        Push-Location -LiteralPath $repoFull
        try     { & dotnet @restoreArgs *>> $buildLogPath }
        finally { Pop-Location }
    }
}

# dotnet test (MTP) reports a failed inline build as one line, "Build failed with exit code: 1", and drops the
# compiler output (#6330). Build once more to capture it. When that build passes, the failure was transient, and the
# tests run on its output.
if (-not $NoBuild -and $exitCode -ne 0 -and (Select-String -LiteralPath $LogPath -Pattern '^Build failed' -Quiet)) {
    if (-not $buildLogPath) { $buildLogPath = $LogPath -replace '\.log$', '-build.log' }
    $diagArgs = @('build', $projectFull, '-c', $Configuration, '-nologo')
    if ($Tfm) { $diagArgs += @('-f', $Tfm) }

    Push-Location -LiteralPath $repoFull
    try {
        & dotnet @diagArgs *> $buildLogPath
        $diagExit = $LASTEXITCODE
        if ($diagExit -ne 0 -and (Test-FailedBeforeCompiling $buildLogPath)) {
            & dotnet @diagArgs '-m:2' *> $buildLogPath
            $diagExit = $LASTEXITCODE
        }
        if ($diagExit -eq 0) {
            $retriedBuild = $true
            Copy-Item -LiteralPath $LogPath -Destination ($LogPath -replace '\.log$', '-attempt1.log') -Force
            & dotnet @dotnetArgs '--no-build' *> $LogPath
            $exitCode = $LASTEXITCODE
        }
    }
    finally {
        Pop-Location
    }
}

# On .NET Framework `dotnet test` can answer "No test projects were found" after a finished build, with --no-build too
# (#6185, #5772). Run the built test program itself. Build first: the same message also comes with no build at all, and
# an old program would test old code.
$ranTestExe = $null
if ($Tfm -match '^net4\d' -and $exitCode -ne 0 -and (Select-String -LiteralPath $LogPath -Pattern '^No test projects were found' -Quiet)) {
    Push-Location -LiteralPath $repoFull
    try {
        $exeBuildExit = 0
        if (-not $NoBuild) {
            if (-not $buildLogPath) { $buildLogPath = $LogPath -replace '\.log$', '-build.log' }
            & dotnet build $projectFull -c $Configuration -f $Tfm -nologo *> $buildLogPath
            $exeBuildExit = $LASTEXITCODE
        }
        $testExe = & dotnet msbuild $projectFull '-getProperty:TargetPath' "-p:Configuration=$Configuration" "-p:TargetFramework=$Tfm" 2>$null | Select-Object -Last 1
        if ($exeBuildExit -eq 0 -and $testExe -and (Test-Path -LiteralPath $testExe.Trim())) {
            $ranTestExe = $testExe.Trim()
            # the arguments of `dotnet test` without its own: test --project <p> -c <c> -f <tfm> ... --no-build
            $exeArgs = @($dotnetArgs | Select-Object -Skip 7 | Where-Object { $_ -ne '--no-build' })
            Copy-Item -LiteralPath $LogPath -Destination ($LogPath -replace '\.log$', '-attempt1.log') -Force
            & $ranTestExe @exeArgs *> $LogPath
            $exitCode = $LASTEXITCODE
        }
    }
    finally {
        Pop-Location
    }
}

$summary     = $null
$failedTests = @()
$failures    = @()
$buildFailed = $false
$hint        = $null
$ranTests    = [System.Collections.Generic.HashSet[string]]::new()

if (Test-Path -LiteralPath $LogPath) {
    $lines = [System.IO.File]::ReadAllLines($LogPath)

    if ($lines | Where-Object { $_ -match '^Build failed' }) { $buildFailed = $true }

    # Retrying cannot clear it: the broken package is re-extracted onto a DLL a shared build node holds.
    if ($lines | Where-Object { $_ -match 'NuGet\.targets.*error : Access to the path' }) {
        $hint = 'NuGet cache entry half-extracted and locked by a shared build node; do not retry. Restore into a private cache: .claude/docs/windows-dev-gotchas.md -> "A half-deleted package in the NuGet cache".'
    }

    if (-not $hint -and ($lines | Where-Object { $_ -match 'Incorrect format for TestCaseFilter' })) {
        $hint = 'The test host rejected -Filter (TestPlatformFormatException) before running anything; this is not a host crash. Fix the filter syntax and rerun.'
    }

    $seenFailures  = [System.Collections.Generic.HashSet[string]]::new()
    $failureGroups = [ordered]@{}

    for ($li = 0; $li -lt $lines.Length; $li++) {
        $line = $lines[$li]
        if ($line -match '^failed\s+(\S+)') {
            $failedTests += $Matches[1]
            $method       = $Matches[1] -replace '\(.*$', ''

            if ($GroupFailures) {
                if (-not $failureGroups.Contains($method)) {
                    $first = $null
                    for ($j = $li + 1; $j -lt $lines.Length; $j++) {
                        $m = $lines[$j] -replace '\x1b\[[0-9;]*m', ''
                        if ($m -match '^\S' -or $m -match '^\s+DataConnection:') { break }
                        if ($m -match '^\s+(at |from |--- End of|\d+\)\s+at )' -or $m.Trim() -eq '') { continue }
                        $first = $m.Trim()
                        break
                    }
                    $failureGroups[$method] = [ordered]@{ test = $method; count = 0; message = $first }
                }
                $failureGroups[$method].count++
            }

            # The message block under the failed line, minus stack frames, so the caller need not dig the log.
            $head = ($line -replace '\s+\(\d.*?\)$', '').Substring(7)
            if ($failures.Count -lt $MaxFailures -and $seenFailures.Add($head)) {
                $message = @()
                for ($j = $li + 1; $j -lt $lines.Length -and $message.Count -lt $FailureLines; $j++) {
                    $m = $lines[$j] -replace '\x1b\[[0-9;]*m', ''
                    if ($m -match '^\S' -or $m -match '^\s+DataConnection:') { break }
                    if ($m -match '^\s+(at |from |--- End of|\d+\)\s+at )' -or $m.Trim() -eq '') { continue }
                    $message += $m.Trim()
                }
                # A multi-line Assert.That(() => ...) source can fill the budget before NUnit's outcome lines (#6644).
                if (-not ($message | Where-Object { $_ -match '^(Expected|But was):' })) {
                    for ($j = $li + 1; $j -lt $lines.Length; $j++) {
                        $m = $lines[$j] -replace '\x1b\[[0-9;]*m', ''
                        if ($m -match '^\S' -or $m -match '^\s+DataConnection:') { break }
                        if ($m.Trim() -match '^(Expected|But was):') { $message += $m.Trim() }
                    }
                }
                $failures += [ordered]@{ test = $head; message = @($message) }
            }
        }
        if ($line -match '^\s*(passed|failed|skipped)\s+([^\s(]+)') { [void]$ranTests.Add($Matches[2]) }
    }

    $idx = [array]::FindIndex($lines, [Predicate[string]] { param($l) $l -match '^Test run summary:' })
    if ($idx -ge 0) {
        $fields = @{}
        for ($i = $idx + 1; $i -lt [Math]::Min($idx + 8, $lines.Length); $i++) {
            if ($lines[$i] -match '^\s+(total|failed|succeeded|skipped|duration):\s*(.+?)\s*$') {
                $fields[$Matches[1]] = $Matches[2]
            }
        }
        if ($fields.Count -gt 0) {
            $summary = [ordered]@{
                total     = [int]($fields['total']     ?? 0)
                failed    = [int]($fields['failed']    ?? 0)
                succeeded = [int]($fields['succeeded'] ?? 0)
                skipped   = [int]($fields['skipped']   ?? 0)
                duration  = $fields['duration']
            }
        }
    }
}

$failedFullNames = @()
$trxFile         = Join-Path $trxDir 'run.trx'
if (Test-Path -LiteralPath $trxFile) {
    $trxNs   = @{ t = 'http://microsoft.com/schemas/VisualStudio/TeamTest/2010' }
    $trxXml  = [xml][System.IO.File]::ReadAllText($trxFile)
    $classes = @{}
    foreach ($u in (Select-Xml -Xml $trxXml -XPath '//t:UnitTest' -Namespace $trxNs)) { $classes[$u.Node.id] = $u.Node.TestMethod.className }
    foreach ($r in (Select-Xml -Xml $trxXml -XPath "//t:UnitTestResult[@outcome='Failed']" -Namespace $trxNs)) {
        $failedFullNames += ($classes[$r.Node.testId] + '.' + $r.Node.testName)
    }
}

if (-not $hint -and $failedTests.Count -gt 0 -and $Project -match 'Tests[\\/]Linq[\\/]' -and $Filter -notmatch 'CreateData\.CreateDatabase') {
    $hint = 'Filter has no CreateData.CreateDatabase: a data-dependent failure may be a stale or unseeded test database. Rerun with it before reading the failure as a defect.'
}

if (-not $hint -and $NoBuild -and -not $summary) {
    $hint = '-NoBuild found no runnable build output for this project/TFM/configuration; run once without -NoBuild.'
}

$buildErrors = @()
if ($buildFailed -and -not $NoBuild) {
    $buildErrors = @(Select-String -LiteralPath $buildLogPath -Pattern ': error [A-Z]+\d+:' | ForEach-Object { $_.Line.Trim() } | Select-Object -Unique -First 10)
    if (-not $hint) {
        $hint = if ($buildErrors.Count) { "Build failed; the first compiler errors are in buildErrors, full output in $buildLogPath." }
                else { "Build failed, and the automatic reruns of the build gave no compiler error either: likely the machine (build node, file lock, memory). See $buildLogPath and retry." }
    }
}

# A caller can run this script in its own process (ab-probe.ps1), so the lock doesn't wait for the process to end.
$runLock.Dispose()

$missingTests = @($ExpectTests | Where-Object { $_ -and -not $ranTests.Contains($_) })

$result = [ordered]@{
    ok          = ($exitCode -eq 0) -and $missingTests.Count -eq 0
    exitCode    = $exitCode
    buildFailed = $buildFailed
    repoRoot     = $repoFull
    project      = $Project
    logPath      = $LogPath
    buildLogPath = $buildLogPath
    testProgress = $useTestProgress
    ranTestExe   = $ranTestExe
    createDatabaseAdded = $createDatabaseAdded
    summary      = $summary
    failedTests  = @($failedTests | Select-Object -Unique)
    failedFullNames = @($failedFullNames | Select-Object -Unique)
    failures     = @($failures)
}
if ($ExpectTests) { $result['missingTests'] = $missingTests }
if ($buildFailed -and -not $NoBuild) { $result['buildErrors'] = $buildErrors }
if ($GroupFailures) { $result['failureGroups'] = @($failureGroups.Values) }
if ($LinqToDBAsset) { $result['linqToDBAsset'] = $LinqToDBAsset }
if ($touched.Count) { $result['touched'] = $touched }
if ($waitedSeconds -ge 2) { $result['waitedForRunSeconds'] = $waitedSeconds }
if ($retriedBuild) { $result['retriedBuild'] = $true }
if ($staleBuild)  { $result['staleBuild']   = $staleBuild; if (-not $hint) { $hint = "-NoBuild ran an assembly older than $staleBuild; rebuild (or check the last build log) before trusting this result." } }
if ($hint)        { $result['hint']         = $hint }

if ($OutFile) { Write-JsonOutput -InputObject $result -Depth 5 -OutFile $OutFile -Summary @{ ok = $result.ok; summary = $summary } }
else          { $result | ConvertTo-Json -Depth 5 }

if ($exitCode -ne 0 -or $missingTests.Count -gt 0) { exit 1 }
