#!/usr/bin/env pwsh
<#
Self-test of test-diff-sweep.ps1's raw-string handling: text inside a multi-line C# raw string literal
(`"""` ... `"""`, also `$"""` and `$$""""`) is data, not code, so the layout checks must not report it.

    pwsh -NoProfile -File .claude/scripts/test-diff-sweep.selftest.ps1

It builds a throw-away git repository with an empty `Tests/RawStringFixture.cs` as the base and
`testdata/test-diff-sweep.raw-strings.fixture.cs` as the head, sweeps the head and expects exactly the two chains
written outside any string (fixture lines 9 and 26), none of the lookalikes inside the raw strings (lines 12-20), and
the sweep must still report a chain placed right after a raw string closes. Exit code 0 = pass, 1 = fail.
It also leaves one changed and one untracked file uncommitted and expects both in `uncommittedNotSwept`, unless
-IncludeWorkingTree sweeps them.
Re-run it after touching `Get-RawStringLines` or the sweep's per-line checks.

A second head file, `testdata/test-diff-sweep.lambda-chains.fixture.cs`, checks `Test-LambdaRootChain`: a chain rooted
at a lambda's own parameter (lines 7-8) goes to `chains`, while a nested chain that is not (lines 9-11) stays in
`nestedChains`.

A third, `testdata/test-diff-sweep.any-exception.fixture.cs`, checks `anyExceptionAssertions` (bare `Throws.Exception` on lines 36
and 42, none of the constrained ones) and `longIdentityTables` (lines 8 and 20, not the short table name or the class without identity).

A fourth, `testdata/test-diff-sweep.long-columns.fixture.cs`, checks `longColumnsOnAccess`: the 64-bit columns of tests
that reach Access (lines 11, 40 and 47, the last with its rows inline below the call), not those of a test excluding it (also in a wrapped list) or stored as another type.

A fifth, `testdata/test-diff-sweep.cited-values.fixture.cs`, checks `issueCitedValues` (lines 9 and 15, not a list whose comment names no
issue, one with the issue only in the test's description or opening the comment with its URL, a plain `[Values]` or values that are not an enum's).

A sixth, `testdata/test-diff-sweep.wrong-result-exclusions.fixture.cs`, checks `issueCitedExclusions`: an exclusion that cites an issue
(line 7) or describes a wrong result without one (lines 12 and 17), not one for a refusal, a wrong result only in the XML doc, or a whitelist.

A seventh, `testdata/test-diff-sweep.incomplete-reasons.fixture.cs`, checks `incompleteReasons` (lines 6, 14 and 26, not a reason that names an
included database, names none, speaks for "the rest", or names the excluded ones of a `[DataSources]`) and `longIdentityTables` on positional records (line 28 only).
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$sweep   = Join-Path $PSScriptRoot 'test-diff-sweep.ps1'
$fixture = Join-Path $PSScriptRoot 'testdata/test-diff-sweep.raw-strings.fixture.cs'
$lambdas = Join-Path $PSScriptRoot 'testdata/test-diff-sweep.lambda-chains.fixture.cs'
$anyExc  = Join-Path $PSScriptRoot 'testdata/test-diff-sweep.any-exception.fixture.cs'
$longs   = Join-Path $PSScriptRoot 'testdata/test-diff-sweep.long-columns.fixture.cs'
$cited   = Join-Path $PSScriptRoot 'testdata/test-diff-sweep.cited-values.fixture.cs'
$wrong   = Join-Path $PSScriptRoot 'testdata/test-diff-sweep.wrong-result-exclusions.fixture.cs'
$reasons = Join-Path $PSScriptRoot 'testdata/test-diff-sweep.incomplete-reasons.fixture.cs'
$dir     = Join-Path ([IO.Path]::GetTempPath()) ("sweep-selftest-" + [guid]::NewGuid().ToString('N'))
$failed  = $false

function Assert-Lines([string] $name, [int[]] $actual, [int[]] $expected) {
	$a = ($actual | Sort-Object) -join ','
	$e = ($expected | Sort-Object) -join ','
	if ($a -eq $e) { Write-Host "ok   $name [$a]" }
	else { Write-Host "FAIL ${name}: expected [$e], got [$a]"; $script:failed = $true }
}

try {
	New-Item -ItemType Directory -Path "$dir/Tests" | Out-Null
	git -C $dir init -q -b master
	git -C $dir config user.email selftest@example.invalid
	git -C $dir config user.name selftest
	Set-Content -LiteralPath "$dir/Tests/RawStringFixture.cs" -Value '// base'
	git -C $dir add -A
	git -C $dir commit -q -m base
	git -C $dir update-ref refs/remotes/origin/master HEAD
	Copy-Item -LiteralPath $fixture -Destination "$dir/Tests/RawStringFixture.cs"
	Copy-Item -LiteralPath $lambdas -Destination "$dir/Tests/LambdaChainFixture.cs"
	Copy-Item -LiteralPath $anyExc -Destination "$dir/Tests/AnyExceptionFixture.cs"
	Copy-Item -LiteralPath $longs -Destination "$dir/Tests/LongColumnFixture.cs"
	Copy-Item -LiteralPath $cited -Destination "$dir/Tests/CitedValuesFixture.cs"
	Copy-Item -LiteralPath $wrong -Destination "$dir/Tests/WrongResultFixture.cs"
	Copy-Item -LiteralPath $reasons -Destination "$dir/Tests/IncompleteReasonFixture.cs"
	git -C $dir add -A
	git -C $dir commit -q -m head

	$json = & pwsh -NoProfile -File $sweep -Repo $dir -Base origin/master
	$r    = ($json -join "`n") | ConvertFrom-Json
	$raw  = { param($hits) @($hits | Where-Object { $_.file -like '*RawStringFixture.cs' } | ForEach-Object { $_.line }) }
	$lam  = { param($hits) @($hits | Where-Object { $_.file -like '*LambdaChainFixture.cs' } | ForEach-Object { $_.line }) }
	Assert-Lines 'chains outside raw strings' (& $raw $r.chains) @(9, 26)
	Assert-Lines 'nestedChains' (& $raw $r.nestedChains) @()
	Assert-Lines 'continuationChains' (& $raw $r.continuationChains) @()
	Assert-Lines 'lambda-rooted chains' (& $lam $r.chains) @(7, 8)
	Assert-Lines 'other nested chains' (& $lam $r.nestedChains) @(9, 10, 11)
	Assert-Lines 'bare Throws.Exception' @($r.anyExceptionAssertions | Where-Object { $_.file -like '*AnyExceptionFixture.cs' } | ForEach-Object { $_.line }) @(36, 42)
	Assert-Lines 'long identity table names' @($r.longIdentityTables | Where-Object { $_.file -like '*AnyExceptionFixture.cs' } | ForEach-Object { $_.line }) @(8, 20)
	Assert-Lines 'long identity table names of positional records' @($r.longIdentityTables | Where-Object { $_.file -like '*IncompleteReasonFixture.cs' } | ForEach-Object { $_.line }) @(28)
	Assert-Lines 'incomplete reasons' @($r.incompleteReasons | Where-Object { $_.file -like '*IncompleteReasonFixture.cs' } | ForEach-Object { $_.line }) @(6, 14, 26)
	Assert-Lines '64-bit columns on Access' @($r.longColumnsOnAccess | ForEach-Object { $_.line }) @(11, 40, 47)
	Assert-Lines 'enum values left out for an issue' @($r.issueCitedValues | ForEach-Object { $_.line }) @(9, 15)
	Assert-Lines 'exclusions for a wrong result' @($r.issueCitedExclusions | Where-Object { $_.file -like '*WrongResultFixture.cs' } | ForEach-Object { $_.line }) @(7, 12, 17)
	Assert-Lines 'clean tree: files not swept' @($r.uncommittedNotSwept.Count) @(0)

	Add-Content -LiteralPath "$dir/Tests/LambdaChainFixture.cs" -Value '// changed'
	Set-Content -LiteralPath "$dir/Tests/New.cs" -Value '// new'
	$r = ((& pwsh -NoProfile -File $sweep -Repo $dir -Base origin/master) -join "`n") | ConvertFrom-Json
	Assert-Lines 'dirty tree: files not swept' @($r.uncommittedNotSwept.Count) @(2)
	$r = ((& pwsh -NoProfile -File $sweep -Repo $dir -Base origin/master -IncludeWorkingTree) -join "`n") | ConvertFrom-Json
	Assert-Lines 'dirty tree with -IncludeWorkingTree' @($r.uncommittedNotSwept.Count) @(0)
	$s = & pwsh -NoProfile -File $sweep -Repo $dir -Base origin/master -Summary
	if ($s -match 'NOT SWEPT: 2 ' -and $s -notmatch 'uncommittedNotSwept') { Write-Host 'ok   summary names the files not swept' } else { Write-Host "FAIL summary: $s"; $failed = $true }
}
finally {
	Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failed) { exit 1 }
Write-Host 'test-diff-sweep raw-string self-test passed'
