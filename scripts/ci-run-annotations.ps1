<#
Group the failing tests of a whole GitHub Actions run by test and message, from the check-run
annotations of its failed jobs - no log download.

Why this script exists
----------------------
A red `test-all` run fails a dozen `tests` legs at once, and the question is whether they fail for
one reason. Each leg's annotations list its first failing tests (`ci-tests.md`, *On a red GitHub
Actions run*), but reading 15 legs one by one, then stripping the provider from each test name to
group them, was hand-rolled on #6587 (2026-12-17: 94 annotations on 15 legs, one stale
`[ActiveIssue]` gate). The log route (`gh-run-logs.ps1` + `ci-test-verdicts.ps1`) downloads
~180 MB for the same answer.

What it does
------------
1. Lists the run's jobs whose conclusion is `failure`.
2. Reads each job's check-run annotations.
3. Groups the annotations that name a test by test method (the `("<context>")` argument removed)
   and the first line of the message; each group lists the legs and contexts it hit.
4. Annotations that name no test (`Process completed with exit code 1`, `report-trx` warnings) go
   to `other`, per leg.

Limits: a leg annotates up to 10 failing tests, so `count` is a lower bound. `truncated` names each
leg with more failures (its "N further failures are in the summary table" line) and N: read those
in the leg log when they could differ from the annotated ones. A leg whose only annotation is the `report-trx` "results directory does not exist"
one ran no tests (`ci-tests.md`). Azure legs have no annotations: use `azp-build-failures.ps1`.

Usage (PowerShell tool):

    .claude\scripts\ci-run-annotations.ps1 -RunId 49900235881

Output (stdout, JSON):
    { runId, failedJobs: [ "<leg>" ], groups: [ { test, message, count, legs: [], contexts: [] } ],
      truncated: { "<leg>": <further failures> }, other: [ { leg, level, message } ] }

Exit codes: 0 = done, 1 = error.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][long]$RunId,
    [string]$Repo = 'linq2db/linq2db',
    [int]$MessageLength = 200
)

$global:ScriptBaseName = 'ci-run-annotations'
. "$PSScriptRoot/_shared.ps1"

$run = Invoke-GhRead -Json -ArgumentList @('run', 'view', "$RunId", '--repo', $Repo, '--json', 'jobs')
if (-not $run.ok) { Exit-WithError "run view failed: $($run.error)" }

$failed = @($run.data.jobs | Where-Object { $_.conclusion -eq 'failure' })

$groups = [ordered]@{}
$other     = [System.Collections.Generic.List[object]]::new()
$truncated = [ordered]@{}

foreach ($job in $failed) {
    $a = Invoke-GhRead -Json -ArgumentList @('api', "repos/$Repo/check-runs/$($job.databaseId)/annotations?per_page=100")
    if (-not $a.ok) { Exit-WithError "annotations of job $($job.databaseId) ($($job.name)) failed: $($a.error)" }

    foreach ($ann in @($a.data)) {
        $line = ([string]$ann.message -split "`n")[0]
        if ($line.Length -gt $MessageLength) { $line = $line.Substring(0, $MessageLength) }

        if (-not $ann.title) {
            $further = [regex]::Match($line, '^(\d+) further failures? (?:is|are) in the summary table')
            if ($further.Success) { $truncated[$job.name] = [int]$further.Groups[1].Value }
            $other.Add([ordered]@{ leg = $job.name; level = [string]$ann.annotation_level; message = $line })
            continue
        }

        $m       = [regex]::Match([string]$ann.title, '^(?<test>[^(]+)(?:\((?<args>.*)\))?$')
        $test    = $m.Groups['test'].Value.Trim()
        $context = $m.Groups['args'].Value.Trim('"')
        $key     = "$test`n$line"

        if (-not $groups.Contains($key)) {
            $groups[$key] = [ordered]@{
                test     = $test
                message  = $line
                count    = 0
                legs     = [System.Collections.Generic.SortedSet[string]]::new()
                contexts = [System.Collections.Generic.SortedSet[string]]::new()
            }
        }

        $g = $groups[$key]
        $g.count++
        [void]$g.legs.Add($job.name)
        if ($context) { [void]$g.contexts.Add($context) }
    }
}

Write-JsonOutput ([ordered]@{
    runId      = $RunId
    failedJobs = @($failed | ForEach-Object { $_.name })
    groups     = @($groups.Values | Sort-Object { -$_.count } | ForEach-Object {
        [ordered]@{ test = $_.test; message = $_.message; count = $_.count; legs = @($_.legs); contexts = @($_.contexts) }
    })
    truncated  = $truncated
    other      = @($other)
})
exit 0
