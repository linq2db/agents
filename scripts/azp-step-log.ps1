<#
Download a named build step's raw log from an Azure DevOps build on the linq2db
project, to disk, for follow-up Read / Grep. Complements azp-build-failures.ps1:
that script targets *failed* test / build steps; this one fetches ANY step's log
by name — including a *succeeded* diagnostic step whose value is its stdout (e.g.
a CI probe that prints a summary block), which the failures script never surfaces.

Saves doing the timeline -> log-id -> download -> Grep dance by hand (which also
drags in a `curl … | python` compound + bare `python -c`, both prompt-prone).

The `dev.azure.com/linq2db` build API is publicly readable (no auth). The script:
  1. /timeline                 -> Task records whose name contains -StepName
  2. /logs/<id> for each match -> raw log, saved under -WriteDir

A step's log only exists once the step has started; a pending / queued step is
reported (with its state) but yields no logPath — the script does not fail on it.

A step usually exists once per matrix leg (job). Every match is fetched, and the file name starts
with the leg: `win-a-sqlserver2014-tests-netfx-sql-server-2014.log`. Two matches of the same name in
one leg (the x86 twin of a step, usually skipped) also get their result and a number.

Invoke directly via the PowerShell tool (preferred), NOT wrapped in Bash:

    .claude\scripts\azp-step-log.ps1 -BuildId 22116 -StepName 'RAM disk'
    .claude\scripts\azp-step-log.ps1 -BuildId 22116 -StepName 'RAM disk' -WriteDir .build/.agents/azp-22116

Output: single JSON document on stdout with the matched steps' leg / name / state /
result and on-disk log paths. Grep the persisted log for the content you need.
#>

param(
    [Parameter(Mandatory)][int]$BuildId,
    [Parameter(Mandatory)][string]$StepName,
    [string]$WriteDir,
    [string]$Org = 'linq2db',
    [string]$Project = '0dcc414b-ea54-451e-a54f-d63f05367c4b'
)

$global:ScriptBaseName = 'azp-step-log'
. "$PSScriptRoot/_shared.ps1"

if (-not $WriteDir) {
    $WriteDir = ".build/.agents/azp-$BuildId"
}
New-Item -ItemType Directory -Force -Path $WriteDir | Out-Null

$baseUrl = "https://dev.azure.com/$Org/$Project/_apis/build/builds/$BuildId"

function ConvertTo-Slug {
    param([string]$Name)
    $s = $Name.ToLowerInvariant()
    $s = $s -replace '[^a-z0-9]+', '-'
    return $s.Trim('-')
}

try {
    $timeline = Invoke-RestMethod -Uri "$baseUrl/timeline?api-version=7.1"
}
catch {
    Exit-WithError "failed to fetch timeline for build ${BuildId}: $_"
}

$byId = @{}
foreach ($r in $timeline.records) { $byId[$r.id] = $r }

function Get-LegName($Record) {
    $r = $Record
    while ($r -and $r.type -ne 'Job') { $r = $r.parentId ? $byId[$r.parentId] : $null }
    return $r ? $r.name : ''
}

$needle = $StepName.ToLowerInvariant()
$matched = @($timeline.records |
    Where-Object { $_.type -eq 'Task' -and $_.name -and $_.name.ToLowerInvariant().Contains($needle) })

if ($matched.Count -eq 0) {
    Exit-WithError "no timeline step matches '$StepName' in build ${BuildId} (step may not exist, or the build hasn't reached it)"
}

$withLog = @($matched | Where-Object { $_.log -and $_.log.url })
if ($withLog.Count -eq 0) {
    # Step(s) matched but no log yet (pending / not started). Report state, don't fail.
    Write-JsonOutput ([pscustomobject]@{
        buildId  = $BuildId
        stepName = $StepName
        logsDir  = $WriteDir
        steps    = @($matched | ForEach-Object { [pscustomobject]@{ leg = Get-LegName $_; name = $_.name; state = $_.state; result = $_.result; logPath = $null } })
        note     = 'matched step(s) have no log yet (pending / not started)'
    })
    exit 0
}

# A leg can carry several steps with the SAME name - one skipped on one TFM and run on
# another shows up twice. Writing both to one path made the last one win, and the loser was usually the
# one with the output: on #5882 a `skipped` duplicate overwrote the `succeeded` log for
# "Tests (NETFX): SQL Server 2008", leaving an empty file that reads as "this leg never ran the test".
# Counted up front so that when a name collides, EVERY copy is suffixed - leaving one of them on the
# bare path would just move the trap to whoever guesses that path.
$slugCount = @{}
foreach ($rec in $withLog) {
    $s = ConvertTo-Slug -Name "$(Get-LegName $rec) $($rec.name)"
    $slugCount[$s] = 1 + ($slugCount[$s] ?? 0)
}

$results = @()
$slugIndex = @{}
foreach ($rec in $withLog) {
    $leg  = Get-LegName $rec
    $slug = ConvertTo-Slug -Name "$leg $($rec.name)"

    if ($slugCount[$slug] -gt 1) {
        $slugIndex[$slug] = 1 + ($slugIndex[$slug] ?? 0)
        $slug             = "$slug-$($rec.result ?? 'unknown')-$($slugIndex[$slug])"
    }

    $results += [pscustomobject]@{
        leg     = $leg
        name    = $rec.name
        state   = $rec.state
        result  = $rec.result
        logPath = Join-Path $WriteDir "$slug.log"
        url     = $rec.log.url
    }
}

$failed = @($results | ForEach-Object -ThrottleLimit 6 -Parallel {
    try   { Invoke-WebRequest -Uri $_.url -OutFile $_.logPath -UseBasicParsing | Out-Null }
    catch { "'$($_.leg)' / '$($_.name)': $($_.Exception.Message)" }
})
if ($failed.Count -gt 0) { Exit-WithError "log fetch failed for step $($failed -join '; ')" }

Write-JsonOutput ([pscustomobject]@{
    buildId  = $BuildId
    stepName = $StepName
    logsDir  = $WriteDir
    steps    = @($results | Select-Object leg, name, state, result, logPath)
})
