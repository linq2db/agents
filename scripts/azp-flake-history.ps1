#!/usr/bin/env pwsh
<#
Find which recent failed Azure DevOps builds (default `test-all`) failed a given test or error — the
Azure counterpart of gh-flake-history.ps1.

Why this script exists
----------------------
"Did this test fail on other PRs, and since when?" on Azure meant listing failed builds by hand and
running azp-build-failures.ps1 on each one. A session on #6582 hand-rolled that parallel sweep twice
(11 builds, then 27) to date the onset of `TestExpressionVisitorHops(10)`. Azure has no check-run
annotations to read cheaply, so each build's failed task logs are still downloaded; they are parsed in
parallel and deleted afterwards unless -KeepLogs is passed.

Invoke directly via the PowerShell tool (preferred), NOT wrapped in Bash:

    .claude\scripts\azp-flake-history.ps1 -TestRegex 'TestExpressionVisitorHops'
    .claude\scripts\azp-flake-history.ps1 -TestRegex '.' -MessageRegex 'Timeout expired' -Count 60
    .claude\scripts\azp-flake-history.ps1 -TestRegex 'MultipleConnections' -Definition test-sqlite

Contract
--------
  -TestRegex    <string>  regex over the failing test name; mandatory
  -MessageRegex <string>  regex over the failure message; default '.'
  -TaskRegex    <string>  regex over the task name ("Tests (.NET 11): SQL Server 2016"); default '.'
  -Definition   <string>  pipeline name; default 'test-all'
  -Count        <int>     failed builds to scan, newest first; default 30
  -ThrottleLimit <int>    parallel azp-build-failures.ps1 processes; default 6
  -KeepLogs               keep each build's logs under .build/.agents/azp-flake-<buildId>

Output: one JSON object on stdout.

  {
    "definition": "test-all", "buildsScanned": 30, "oldestBuild": "2026-11-17T14:44:32Z",
    "hits": [ { "buildId": 26496, "queueTime": "...", "branch": "refs/pull/6461/merge",
                "task": "Tests (.NET 11): SQL Server 2016", "test": "TestExpressionVisitorHops(10)",
                "message": "System.InsufficientExecutionStackException : ..." } ],
    "buildsWithHits": [ 26496, 26509 ],
    "errors": [ "build 26502: failed to fetch timeline ..." ]
  }

Only builds whose result is `failed` are listed, so a build a rerun turned green is not scanned. The
first hit in time is the onset; check which PR that build tested before correlating with master merge
dates — the culprit's own pre-merge run is often the first red (ci-tests.md).
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $TestRegex,
    [string] $MessageRegex  = '.',
    [string] $TaskRegex     = '.',
    [string] $Definition    = 'test-all',
    [int]    $Count         = 30,
    [int]    $ThrottleLimit = 6,
    [switch] $KeepLogs
)

$ErrorActionPreference = 'Stop'

$global:ScriptBaseName = 'azp-flake-history'
. "$PSScriptRoot/_shared.ps1"

$api = 'https://dev.azure.com/linq2db/linq2db/_apis/build'

try {
    $def = (Invoke-RestMethod -Uri "$api/definitions?name=$([uri]::EscapeDataString($Definition))&api-version=7.1").value |
        Select-Object -First 1
}
catch { Exit-WithError "failed to resolve definition '$Definition': $_" }

if (-not $def) { Exit-WithError "no pipeline named '$Definition'" -NextAction 'list them: gh api "https://dev.azure.com/linq2db/linq2db/_apis/build/definitions?api-version=7.1" --jq ".value[].name"' }

try {
    $builds = @((Invoke-RestMethod -Uri "$api/builds?definitions=$($def.id)&resultFilter=failed&queryOrder=queueTimeDescending&`$top=$Count&api-version=7.1").value)
}
catch { Exit-WithError "failed to list builds of '$Definition': $_" }

$failuresScript = Join-Path $PSScriptRoot 'azp-build-failures.ps1'
$repoRoot       = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path

$results = $builds | ForEach-Object -ThrottleLimit $ThrottleLimit -Parallel {
    $id  = $_.id
    $dir = Join-Path $using:repoRoot ".build/.agents/azp-flake-$id"
    $raw = & pwsh -NoProfile -File $using:failuresScript -BuildId $id -WriteDir $dir 2>&1
    if (-not $using:KeepLogs) { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }

    try   { [pscustomobject]@{ id = $id; data = (($raw | Out-String) | ConvertFrom-Json); error = $null } }
    catch { [pscustomobject]@{ id = $id; data = $null; error = "build ${id}: $((($raw | Out-String).Trim() -split "`n")[0])" } }
}

$hits   = [System.Collections.Generic.List[object]]::new()
$errors = [System.Collections.Generic.List[string]]::new()

foreach ($r in $results) {
    if ($r.error) { $errors.Add($r.error); continue }

    foreach ($task in @($r.data.tasks) | Where-Object { $_.name -match $TaskRegex }) {
        foreach ($f in @($task.failures) | Where-Object { $_.test -match $TestRegex -and $_.errorMessage -match $MessageRegex }) {
            $hits.Add([pscustomobject][ordered]@{
                buildId   = $r.id
                queueTime = $r.data.build.queueTime
                branch    = $r.data.build.sourceBranch
                task      = $task.name
                test      = $f.test
                message   = $f.errorMessage
            })
        }
    }
}

Write-JsonOutput ([ordered]@{
    definition     = $Definition
    buildsScanned  = $builds.Count
    oldestBuild    = ($builds | Sort-Object queueTime | Select-Object -First 1).queueTime
    hits           = @($hits | Sort-Object queueTime -Descending)
    buildsWithHits = @($hits | Select-Object -ExpandProperty buildId -Unique | Sort-Object -Descending)
    errors         = $errors
})
