#!/usr/bin/env pwsh
<#
Parse downloaded CI test logs into one per-case verdict table, for both CI systems.

Why this script exists
----------------------
Answering "which tests failed, on which providers, and how" from a `test-all` round means
parsing the same runner output over and over. On #5882 that produced six throwaway parsers in
one session — one to classify failures, one to pull the expected-vs-actual out of an
[ActiveIssue] mismatch, one to list a single test's providers, one to find gated tests that
still ran, and two more. They all read the same two line shapes.

The shapes, after stripping the leading ISO timestamp and ANSI escapes:

    failed  <Test>("<provider>"[,<args>]) [(<duration>)]
      <message line>
    skipped <Test>("<provider>"[,<args>]) [(<duration>)]
      <message line>

A test without a provider argument (`failed Foo (5ms)`, `failed Foo(1,True) (5ms)`) is parsed too, with
provider `-`. A quoted first argument that is not a provider name (`Foo("Header")`) lands in the provider
column as it is. Before this, such cases were silently dropped from the table.

and, for a case the ActiveIssue attribute rewrote, the message line is one of:

    [ActiveIssue] Test passed but is marked with [ActiveIssue] (<details>).      -> gate-too-wide
    [ActiveIssue] Expected <T> with message matching '<pat>' for <d>, but found: -> signature-mismatch
    [ActiveIssue] Expected <T> for <d>, but found:                               -> signature-mismatch
    [ActiveIssue] Expected any failure for <d>, but found:                       -> signature-mismatch
    [ActiveIssue] More than one equally specific [ActiveIssue] applies to '<p>'  -> gate-collision
    [ActiveIssue] Known issue (<details>), still failing as expected:            -> gate-holds

The message clause is optional because `ErrorMessage` is: a gate declaring only `ErrorTypeName`, or
neither, still mismatches its signature and must not be read as an ordinary regression.

Anything else on a `failed` line is an ordinary `failure`.

A leg can also go red with no failing case at all: the test host itself fails after the tests ran,
and every case line reads as a holding gate. The per-case parse is blind to that, so each
`Test run summary: Failed!` block is checked too — when its `failed:` count exceeds the non-holding cases
parsed since the previous summary block, one `host-failure` row is emitted carrying the first
`##[error][Failed] …` line.
`details` is prefixed `x86-oom:` when that line is NUnit's `OutOfMemoryException` in result
serialization, the known intermittent 32-bit address-space failure — not PR-introduced.

A leg the hang-dump killed prints no summary block at all, only `Hang dump timeout of '…' expired`,
the tests still running, and `Test application process didn't exit gracefully, exit code is '137'`.
That also yields one `host-failure` row, `actual` naming the hung test and `details` prefixed `hang:`.
(Firebird leg on #6003: 418 holding gates and nothing else until this was parsed.)

A crash with exit code `139` in a leg whose every summary is `Passed!` gets `details` prefixed
`teardown-segv:` — a native crash at process shutdown after all tests reported, not PR-introduced
(ci-tests.md → exit 139; DB2 + Informix + DuckDB leg on #5877, #5884, #6025).

Getting the logs
----------------
Azure : .claude/scripts/azp-build-failures.ps1 -BuildId <n>   (persists to .build/.agents/azp-<n>/)
GitHub: .claude/scripts/gh-run-logs.ps1 -RunId <id>           (persists to .build/.agents/gh-<id>/)
        Fetch-only by design; it wraps the per-job `gh api …/jobs` + `…/logs
        --allow-escape-sequences` pair, because `gh run view --log-failed`
        stream-errors on a run this size. Pass -Conclusion all to include green
        legs (see "Harvesting what a holding gate hides" below).

See `.claude/docs/ci-tests.md` -> *Reading failed CI test runs*.

Usage
-----
    .claude/scripts/ci-test-verdicts.ps1 -Dir .build/.agents/gh-5882,.build/.agents/azp-23600
    .claude/scripts/ci-test-verdicts.ps1 -Dir <dirs> -Test String_PadRight_Translation
    .claude/scripts/ci-test-verdicts.ps1 -Dir <dirs> -Verdict gate-too-wide -Format table

Output: JSON on stdout by default (one object per deduped case), plus the full row set at
<WriteDir>/ci-test-verdicts.json. `<WriteDir>` defaults to `.build/.agents/ci-test-verdicts-<first -Dir leaf>`.
`-Format table` prints a grouped human summary instead.
Each case carries `fixture`, the declaring type from the test's own stack frame (empty when the
log has no frame, e.g. a gate that holds), because the case line names only the method.

Deduping: a leg that retries prints the same case once per attempt, and a case appears in every
leg that ran it. Rows are deduped on fixture+test+args+provider+verdict+actual, so a count here is a
count of distinct outcomes, not of executions.

A provider can appear under two verdicts at once — read before narrowing a gate
-------------------------------------------------------------------------------
The verdict is per test *case*, and `[ActiveIssue]` cannot target a `[Values]` / `[ValueSource]`
argument. So one provider routinely lands under `gate-too-wide` for some argument values and
`gate-holds` for others, and a `gate-too-wide` row on its own does **not** mean the provider passes.

Before narrowing a Configuration or deleting a gate on the strength of a `gate-too-wide` row, group
that test's rows by provider and check whether the same provider also appears under `gate-holds`. If
it does, the fix is to **split the test on the argument that divides them**, not to touch the gate's
provider list.

On #5882 this cost a whole CI round: build 23600 put the same twelve Oracle configs under both
verdicts for `DateTimeOffsetAddTimeSpan` — holding for the null interval, too-wide for the six
non-null ones — the too-wide half was read as "Oracle passes", the gate was deleted, and the null
case came back red in 23608. The MySQL half of the same site failed symmetrically, narrowed onto a
driver the test's own `[DataSources]` excludes.

A second, independent reason, so don't stop at the per-case check: the verdict is also **per
environment**. A green case on one matrix leg is not evidence the test passes anywhere else — it is
evidence about the process that ran it. `Issue3117Test1/2` came back `gate-too-wide` on
`SQLite.Classic.MPM` from a full GitHub run, and the declared `NotImplementedException` reproduced
locally on demand; the failure turns on whether `MiniProfiler.Current` happens to be ambient when
the connection is created, so a narrow local filter fails where the whole fixture passes. **Reproduce
locally before deleting a declaration.** When a gate's outcome turns out to depend on ambient
process-global state at all, no declaration is stable — serialise the bucket (`[NonParallelizable]`)
or exclude the provider, rather than declaring around it.

Harvesting what a holding gate hides
------------------------------------
`-Verdict gate-holds -Format table` prints, per test, the failure each gate is actually holding
against and the providers sharing it. That message is quoted only in the runner output of a leg that
**passed**, so it is invisible to `azp-build-failures.ps1` (failures-only) — pull the green leg's log
with `azp-step-log.ps1` first. This is the evidence source for re-declaring a gate that was migrated
bare, or for validating one whose declaration was carried over from prose.
#>

[CmdletBinding()]
param(
    # Directories holding downloaded *.log files. Pass both CI systems' dirs at once.
    [Parameter(Mandatory)][string[]] $Dir,
    # Only these test methods (exact name, no arguments).
    [string[]] $Test,
    # Only these verdicts. Array parameters also take one comma-joined string, which is what `pwsh -File` passes.
    [string[]] $Verdict,
    [ValidateSet('json', 'table')][string] $Format = 'json',
    [string] $WriteDir
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$Dir     = @($Dir     | ForEach-Object { $_ -split ',' } | ForEach-Object Trim | Where-Object { $_ })
$Test    = @($Test    | ForEach-Object { $_ -split ',' } | ForEach-Object Trim | Where-Object { $_ })
$Verdict = @($Verdict | ForEach-Object { $_ -split ',' } | ForEach-Object Trim | Where-Object { $_ })

$knownVerdicts = 'gate-too-wide', 'signature-mismatch', 'gate-collision', 'gate-holds', 'failure', 'host-failure'
$unknown       = @($Verdict | Where-Object { $knownVerdicts -notcontains $_ })
if ($unknown) { throw "Unknown -Verdict value(s): $($unknown -join ', '). Valid: $($knownVerdicts -join ', ')." }

# Keyed by the first input dir (gh-<run>, azp-<build>), so concurrent sessions do not overwrite each other.
if (-not $WriteDir) { $WriteDir = Join-Path (Get-Location) ".build/.agents/ci-test-verdicts-$(Split-Path -Leaf $Dir[0])" }
if (-not (Test-Path $WriteDir)) { New-Item -ItemType Directory -Path $WriteDir -Force | Out-Null }
$WriteDir = (Resolve-Path -LiteralPath $WriteDir).Path

$esc = [char]27

function Clear-Decoration {
    param([string] $Line)

    if ($null -eq $Line) { return '' }

    return ($Line -replace '^\S+Z\s?', '') -replace "$esc\[[0-9;]*m", ''
}

$testFilter = if ($Test) { '(?:' + (($Test | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')' } else { '[A-Za-z_]\w*' }
# The argument list is optional, and so is its quoted first string: a unit test without a provider argument
# (Foo, Foo(1, True)) reports provider '-', and a quoted first argument that is not a provider name lands in the
# provider column as it is. The duration is optional when the line ends with the argument list: the WASM runner
# (Tests.Wasm) prints none, and its 624 holding-gate lines for #6167 / #6168 were dropped (#6587 Phase 7).
$caseRx     = "^(failed|skipped)\s+($testFilter)(?:\((?:""([^""]*)"")?([^)]*)\))?(?:\s+\(\d|(?<=\))\s*$)"

$rows = [System.Collections.Generic.List[object]]::new()

foreach ($d in $Dir) {
    if (-not (Test-Path $d)) { Write-Error "Log directory not found: $d" }

    foreach ($file in Get-ChildItem -LiteralPath $d -Filter *.log -File) {
        $leg   = $file.BaseName -replace '^tests-', ''
        $lines = [System.IO.File]::ReadAllLines($file.FullName)

        $summaryFailed  = 0
        $summaryPassed  = 0
        $failedAssembly = @()
        $hostError      = ''
        $hangDump       = ''
        $hungTests      = @()
        $hostExitCode   = ''
        # A leg can run one assembly several times, each run's cases printed above its own summary block - so a
        # block's failed count is matched against the cases parsed since the previous block, never the leg's total.
        $blockStart     = $rows.Count
        $blockDeficits  = @()

        for ($i = 0; $i -lt $lines.Length; $i++) {
            $line = Clear-Decoration $lines[$i]

            if ($line -match '^Hang dump timeout of ''([^'']+)'' expired') { $hangDump = $Matches[1]; continue }
            if ($hangDump -and $line -match '^\[\d{2}:\d{2}:\d{2}\]\s+(.+)$') { $hungTests += $Matches[1].Trim(); continue }
            if ($line -match '^Test application process didn''t exit gracefully, exit code is ''(\d+)''') { $hostExitCode = $Matches[1]; continue }

            if ($line -match '^Test run summary: Passed!') { $summaryPassed++; $blockStart = $rows.Count; continue }

            if ($line -match '^Test run summary: (?:Failed|Aborted)!\s*-\s*(.+)$') {
                $assembly    = $Matches[1].Trim()
                $blockFailed = 0
                for ($j = $i + 1; $j -lt [Math]::Min($i + 8, $lines.Length); $j++) {
                    if ((Clear-Decoration $lines[$j]) -match '^\s*failed:\s*(\d+)') { $blockFailed = [int]$Matches[1]; break }
                }
                $summaryFailed += $blockFailed

                $blockParsed = @($rows | Select-Object -Skip $blockStart | Where-Object verdict -ne 'gate-holds' |
                    Sort-Object test, args, provider -Unique).Count
                if ($blockFailed -gt $blockParsed) {
                    $failedAssembly += $assembly
                    $blockDeficits  += "summary failed: $blockFailed, parsed non-holding cases: $blockParsed"
                }

                $blockStart = $rows.Count
                continue
            }

            if (-not $hostError -and $line -match '^##\[error\]\[Failed\]\s*(.+)$') { $hostError = $Matches[1].Trim(); continue }

            if ($line -notmatch $caseRx) { continue }

            $outcome  = $Matches[1]
            $testName = $Matches[2]
            $provider = if ($Matches[3]) { $Matches[3] } else { '-' }
            $args_    = "$($Matches[4])".TrimStart(',')

            $message = Clear-Decoration $lines[[Math]::Min($i + 1, $lines.Length - 1)]

            $kind         = 'failure'
            $details      = ''
            $expectedType = ''
            $expectedText = ''
            $actual       = ''

            if ($message -match '^\s*\[ActiveIssue\] Test passed but is marked with \[ActiveIssue\] \((.*)\)\. If the issue') {
                $kind = 'gate-too-wide'; $details = $Matches[1]
            }
            elseif ($message -match '^\s*\[ActiveIssue\] More than one equally specific \[ActiveIssue\] applies to ''([^'']+)''') {
                $kind = 'gate-collision'; $details = $Matches[1]
            }
            elseif ($message -match '^\s*\[ActiveIssue\] Known issue \((.*)\), still failing as expected') {
                $kind = 'gate-holds'; $details = $Matches[1]

                # The failure the gate is hiding, quoted right after the marker. This is the only place a
                # gate that already holds says what it holds against, and it appears in a *green* leg - so
                # it is the harvest source for re-declaring a gate that was migrated bare.
                for ($j = $i + 2; $j -lt [Math]::Min($i + 12, $lines.Length); $j++) {
                    $candidate = (Clear-Decoration $lines[$j]).Trim()
                    if ($candidate) { $actual = $candidate; break }
                }
            }
            # The message clause is OPTIONAL: ActiveIssueAttribute.Expectation emits four shapes, and a gate
            # declaring only a type (ErrorTypeName with no ErrorMessage) or nothing at all produces
            # "Expected <T> for <d>, but found:" / "Expected any failure for <d>, but found:". Requiring
            # "with message matching" silently dropped both into the `failure` bucket, where they read as
            # ordinary regressions - #5882's Issue4669QueryFilterTest surfaced that way.
            elseif ($message -match '^\s*\[ActiveIssue\] Expected (?:<(?<type>[^>]+)>|(?<anyfail>any failure|a failure))(?: with message matching ''(?<text>.*)'')?(?: for (?<details>.*?))?, but found:\s*$') {
                $kind         = 'signature-mismatch'
                $expectedType = if ($Matches['type']) { $Matches['type'] } else { '(any failure)' }
                $expectedText = $Matches['text']
                $details      = $Matches['details']

                # first non-blank line after "but found:" is what actually happened
                for ($j = $i + 2; $j -lt [Math]::Min($i + 12, $lines.Length); $j++) {
                    $candidate = (Clear-Decoration $lines[$j]).Trim()
                    if ($candidate) { $actual = $candidate; break }
                }
            }
            else {
                $actual = $message.Trim()
            }

            # A LinqToDBException's first line is generic; the rule that fired is on its "Additional details:" line.
            if ($actual -match 'LinqToDBException') {
                for ($j = $i + 2; $j -lt [Math]::Min($i + 80, $lines.Length); $j++) {
                    $candidate = (Clear-Decoration $lines[$j]).Trim()
                    if ($candidate -match '^(?:failed|skipped|passed)\s+\w+\(') { break }
                    if ($candidate -match '^Additional details: (.+)$') { $actual += " | $($Matches[1])"; break }
                }
            }

            # AssertQuery's mismatch starts with a bare "Expected Was" header; the wrong value is the first `!` row.
            if ($actual -match '^Expected\s+Was$') {
                for ($j = $i + 2; $j -lt [Math]::Min($i + 200, $lines.Length); $j++) {
                    $candidate = (Clear-Decoration $lines[$j]).Trim()
                    if ($candidate -match '^(?:failed|skipped|passed)\s+\w+\(') { break }
                    if ($candidate -match '^!\s*(.+)$') { $actual += " | $($Matches[1])"; break }
                }
            }

            if ($outcome -eq 'skipped' -and $kind -eq 'failure') { continue }   # an ordinary NUnit skip

            # The case line names only the method, so `Test1` from two fixtures reads as one site. The declaring
            # fixture is on the test's own stack frame, `at Tests.<...>.<Fixture>.<method>(`, below the message.
            $fixture = ''
            $frameRx = "\bat\s+(Tests\.[\w.+]+)\.$([regex]::Escape($testName))\("
            for ($j = $i + 1; $j -lt [Math]::Min($i + 200, $lines.Length); $j++) {
                $candidate = Clear-Decoration $lines[$j]
                if ($candidate.Trim() -match '^(?:failed|skipped|passed)\s+\w+\(') { break }
                if ($candidate -match $frameRx) { $fixture = $Matches[1]; break }
            }

            $rows.Add([pscustomobject]@{
                verdict      = $kind
                fixture      = $fixture
                test         = $testName
                args         = $args_
                provider     = $provider
                leg          = $leg
                expectedType = $expectedType
                expected     = $expectedText
                actual       = $actual
                details      = $details
            })
        }

        if (($hangDump -or $hostExitCode) -and -not $Test) {
            $tag = if (-not $hangDump -and $hostExitCode -eq '139' -and $summaryPassed -gt 0 -and $summaryFailed -eq 0) { 'teardown-segv: all summaries passed; ' } else { '' }

            $rows.Add([pscustomobject]@{
                verdict      = 'host-failure'
                fixture      = ''
                test         = '(test host)'
                args         = ''
                provider     = ''
                leg          = $leg
                expectedType = ''
                expected     = ''
                actual       = if ($hungTests) { $hungTests -join '; ' } else { $hostError }
                details      = $tag + $(if ($hangDump) { "hang: dump after $hangDump" } else { 'crash' }) + "; exit code $hostExitCode"
            })
        }
        elseif ($blockDeficits -and -not $Test) {
            $tag = if ($hostError -match 'OutOfMemoryException' -and $hostError -match 'NUnit\.Engine') { 'x86-oom: ' } else { '' }

            $rows.Add([pscustomobject]@{
                verdict      = 'host-failure'
                fixture      = ''
                test         = '(test host)'
                args         = ''
                provider     = ''
                leg          = $leg
                expectedType = ''
                expected     = ''
                actual       = $hostError
                details      = "${tag}$($blockDeficits -join '; '); $($failedAssembly -join '; ')"
            })
        }
    }
}

$deduped = $rows | Sort-Object fixture, test, args, provider, verdict, actual -Unique
if ($Verdict) { $deduped = $deduped | Where-Object { $Verdict -contains $_.verdict } }

$jsonPath = Join-Path $WriteDir 'ci-test-verdicts.json'
ConvertTo-Json -InputObject @($deduped) -Depth 4 | Set-Content -LiteralPath $jsonPath -Encoding utf8

if ($Format -eq 'json') {
    ConvertTo-Json -InputObject @($deduped) -Depth 4
    return
}

$siteKey = { if ($_.fixture) { "$($_.fixture).$($_.test)" } else { $_.test } }

"cases: $($deduped.Count)   sites: $(($deduped | Group-Object $siteKey).Count)   written: $jsonPath"
''
foreach ($verdictGroup in $deduped | Group-Object verdict | Sort-Object Name) {
    "=== $($verdictGroup.Name)  [$($verdictGroup.Count)]"

    foreach ($site in $verdictGroup.Group | Group-Object $siteKey | Sort-Object Name) {
        $providers = ($site.Group.provider | Sort-Object -Unique)
        "  {0} ({1} provider configs)" -f $site.Name, $providers.Count
        "      providers: " + ($providers -join ', ')

        if ($verdictGroup.Name -eq 'signature-mismatch') {
            foreach ($shape in $site.Group | Group-Object expectedType, expected, actual) {
                $first = $shape.Group[0]
                if ($first.expected) {
                    "      expected <$($first.expectedType)> matching: $($first.expected)"
                } else {
                    "      expected <$($first.expectedType)>, any message"
                }
                "      actual                                   : $($first.actual)"
            }
        }

        # Only when the caller asked for holding gates: printing the hidden failure for every one of the
        # thousands that hold in a normal run would bury everything else. Asking for it is asking to harvest.
        if ($verdictGroup.Name -eq 'gate-holds' -and $Verdict -contains 'gate-holds') {
            foreach ($shape in $site.Group | Group-Object actual | Sort-Object Name) {
                $shapeProviders = ($shape.Group.provider | Sort-Object -Unique)
                "      holds against ($($shapeProviders.Count)): $($shape.Group[0].actual)"
                "          " + ($shapeProviders -join ', ')
            }
        }
    }

    ''
}
