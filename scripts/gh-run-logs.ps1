#!/usr/bin/env pwsh
<#
Download a GitHub Actions run's job logs to disk and report where they landed.
The GitHub counterpart to `azp-build-failures.ps1`, and the fetch half of
`ci-test-verdicts.ps1`.

Why this script exists
----------------------
Triaging a red `tests [all]` round means getting from "run N failed" to a set of
log files on disk that `ci-test-verdicts.ps1 -Dir` can parse. `gh run view
--log-failed` stream-errors on a run this size, so the working recipe is a
two-step `gh api` dance - list jobs, then fetch each job's log - which was
documented as prose in two places (this script's sibling header, and
`ci-tests.md` -> *Reading failed CI test runs*) and hand-rolled per session.
Documenting a multi-step sequence is the evidence it keeps being retyped, so it
is codified here: one allowlisted call, no per-job `>` redirect to miss the
allowlist, and JSON out that names every file written.

Note the asymmetry with Azure: `azp-build-failures.ps1` *parses* failures out of
the log, because Azure's log ids need a timeline walk to reach. Here the parsing
belongs to `ci-test-verdicts.ps1`, which reads both CI systems' logs with one
grammar - this script only fetches.

Invoke directly via the PowerShell tool (preferred), NOT wrapped in Bash:

    .claude\scripts\gh-run-logs.ps1 -RunId 35018401682
    .claude\scripts\gh-run-logs.ps1 -RunId 35018401682 -Conclusion all
    .claude\scripts\gh-run-logs.ps1 -RunId 35018401682 -JobFilter SQLite

Then:

    .claude\scripts\ci-test-verdicts.ps1 -Dir .build/.agents/gh-35018401682 -Format table

Contract
--------
  -RunId       <long>    required; the Actions run id (the number in /actions/runs/<id>)
  -Repo        <string>  default 'linq2db/linq2db'
  -Conclusion  <string>  'failure' (default) | 'all' | any job conclusion GitHub reports
                         ('success', 'cancelled', 'skipped', ...). A green job's log is the
                         only place a HOLDING gate quotes the failure it holds against, so
                         `-Conclusion all` is what you want when harvesting declarations
                         rather than triaging failures (see ci-test-verdicts.ps1 ->
                         "Harvesting what a holding gate hides").
  -JobFilter   <string>  optional case-insensitive substring on the job name
  -Attempt     <int>     optional run attempt. Default: the latest attempt, falling back to
                         earlier attempts when the latest matches no job - a re-run still in
                         flight lists its re-run jobs without a conclusion, which otherwise
                         hides the failures that made the run red. `attempt` in the output
                         says which one was read.
  -WriteDir    <path>    default '.build/.agents/gh-<RunId>'

Output: one JSON object on stdout. Logs persist under WriteDir for Read / Grep.

  {
    "runId": 35018401682,
    "repo": "linq2db/linq2db",
    "attempt": 1,
    "runStatus": "completed",
    "runConclusion": "failure",
    "conclusionFilter": "failure",
    "logsDir": ".build/.agents/gh-35018401682",
    "jobsMatched": 6,
    "jobsFetched": 6,
    "jobs": [ { "id": 104551977299, "name": "tests / Win g_SqlCE",
                "conclusion": "failure", "path": "...", "bytes": 4499584, "reused": false } ],
    "failed": [ { "id": ..., "name": ..., "error": "..." } ]
  }

`runStatus` / `runConclusion` are the run's own (latest attempt); `conclusionFilter` echoes
-Conclusion. `jobsMatched: 0` with `runConclusion: success` means there is nothing to triage,
not a failed fetch.

Logs are fetched five at a time. A log already in WriteDir for the same job id is reused
(`reused: true`); the id is kept beside it in `<leg>.log.id`. When a re-run replaces a leg's log,
the earlier one is kept as `<leg>.log.<old job id>`, which the `*.log` readers skip.

A job whose log GitHub has already expired (they age out) lands in `failed` with
the API error rather than aborting the run - a partial fetch is still useful.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][long] $RunId,
    [string] $Repo       = 'linq2db/linq2db',
    [string] $Conclusion = 'failure',
    [string] $JobFilter,
    [int]    $Attempt,
    [string] $WriteDir
)

$ErrorActionPreference = 'Stop'

$global:ScriptBaseName = 'gh-run-logs'
. "$PSScriptRoot/_shared.ps1"

if (-not $WriteDir) { $WriteDir = Join-Path '.build/.agents' "gh-$RunId" }
if (-not (Test-Path $WriteDir)) { New-Item -ItemType Directory -Path $WriteDir -Force | Out-Null }

$WriteDir = (Resolve-Path $WriteDir).Path

# --allow-escape-sequences keeps the runner's ANSI colouring, which ci-test-verdicts.ps1 strips
# itself - stripping here instead would lose the failed/skipped markers it keys on.
function Get-MatchedJobs([int] $n) {
    $listed = Invoke-GhRead -Json -ArgumentList @(
        'api', "repos/$Repo/actions/runs/$RunId/attempts/$n/jobs?per_page=100", '--paginate',
        '--jq', '[.jobs[] | {id, name, conclusion}]'
    )

    if (-not $listed.ok) { Exit-WithError "gh api jobs (attempt $n) failed: $($listed.error)" }

    $matched = @($listed.data)

    if ($Conclusion -ne 'all') {
        $matched = @($matched | Where-Object { $_.conclusion -eq $Conclusion })
    }

    if ($JobFilter) {
        $matched = @($matched | Where-Object { $_.name -match [regex]::Escape($JobFilter) })
    }

    return ,$matched
}

$run = Invoke-GhRead -Json -ArgumentList @('api', "repos/$Repo/actions/runs/$RunId", '--jq', '{run_attempt,status,conclusion}')
if (-not $run.ok) { Exit-WithError "gh api run failed: $($run.error)" }

if ($Attempt -gt 0) {
    $jobs = Get-MatchedJobs $Attempt
}
else {
    $Attempt = [int]$run.data.run_attempt
    $jobs    = Get-MatchedJobs $Attempt

    while ($jobs.Count -eq 0 -and $Attempt -gt 1) {
        $Attempt--
        $jobs = Get-MatchedJobs $Attempt
    }
}

$shared = "$PSScriptRoot/_shared.ps1"

$results = @($jobs | ForEach-Object -ThrottleLimit 5 -Parallel {
    $job = $_
    . $using:shared

    # The job name carries '/' and spaces ("tests / Lin p_MySQL"); collapse to a filename that
    # survives both filesystems and stays recognisable in a Grep result. The readers take the leg
    # name from it, so the job id goes into a side file instead.
    $safe   = (($job.name -replace '[^A-Za-z0-9_-]', '-') -replace '-+', '-').Trim('-')
    $path   = Join-Path $using:WriteDir "$safe.log"
    $idFile = "$path.id"

    try {
        $savedId = if ((Test-Path -LiteralPath $path) -and (Test-Path -LiteralPath $idFile)) { [System.IO.File]::ReadAllText($idFile).Trim() }
        $reused  = $savedId -eq "$($job.id)"

        if (-not $reused) {
            $endpoint = "repos/$($using:Repo)/actions/jobs/$($job.id)/logs"
            $log      = Invoke-GhRead -ArgumentList @('api', $endpoint, '--allow-escape-sequences')

            # A gh that predates the flag rejects it - and passes the escapes through without it (gh 2.89.0).
            if (-not $log.ok -and $log.error -match 'unknown flag: --allow-escape-sequences') {
                $log = Invoke-GhRead -ArgumentList @('api', $endpoint)
            }

            if (-not $log.ok) { throw $log.error }

            # Moved into place whole: another session may be reading this folder.
            $temp = "$path.tmp-$PID-$($job.id)"
            [System.IO.File]::WriteAllText($temp, $log.stdout, [System.Text.UTF8Encoding]::new($false))

            if ($savedId) { Move-Item -LiteralPath $path -Destination "$path.$savedId" -Force -ErrorAction Stop }
            if (Test-Path -LiteralPath $idFile) { Remove-Item -LiteralPath $idFile -Force -ErrorAction Stop }
            Move-Item -LiteralPath $temp -Destination $path -Force -ErrorAction Stop

            # Only a finished job's log is final.
            if ($job.conclusion) { [System.IO.File]::WriteAllText($idFile, "$($job.id)") }
        }

        [pscustomobject]@{
            ok         = $true
            id         = $job.id
            name       = $job.name
            conclusion = $job.conclusion
            path       = $path
            bytes      = (Get-Item -LiteralPath $path).Length
            reused     = $reused
        }
    }
    catch {
        [pscustomobject]@{ ok = $false; id = $job.id; name = $job.name; error = "$_" }
    }
})

$fetched = @($results | Where-Object ok      | Sort-Object id | Select-Object id, name, conclusion, path, bytes, reused)
$failed  = @($results | Where-Object { -not $_.ok } | Sort-Object id | Select-Object id, name, error)

Write-JsonOutput ([ordered]@{
    runId            = $RunId
    repo             = $Repo
    attempt          = $Attempt
    runStatus        = $run.data.status
    runConclusion    = $run.data.conclusion
    conclusionFilter = $Conclusion
    logsDir          = $WriteDir
    jobsMatched      = $jobs.Count
    jobsFetched      = $fetched.Count
    jobs             = $fetched
    failed           = $failed
})
