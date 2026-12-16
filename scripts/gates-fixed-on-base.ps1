<#
List the `[ActiveIssue]` gates a PR adds whose issue is already closed - the gates that land on
master stale when the PR merges.

Why this script exists
----------------------
A PR that adds regression tests gated on open issues can sit for days while master fixes some of
those issues. A green `test-all` on the PR head proves nothing about that: the head predates the
fix. Merging it - `--admin` on a tested head included - puts gates on master whose issue is closed
and whose test now passes. Finding them by hand is three steps per base commit (its PR, the issues
it closes, a grep of the PR's gates) and was run twice in one round on #6587 (2026-12-16), which
found five stale gates (#6506 #6508 #6513 #6524 #6525).

What it does
------------
1. Reads the PR's head sha and base branch, fetches both.
2. Collects the issue numbers of the `[ActiveIssue(<n>` lines the PR adds (diff of merge-base..head).
3. Asks GitHub in one GraphQL call per 100 issues for each issue's state and the PRs that closed it.
4. For each closed issue: the gate locations on the head, and whether each closing PR's merge
   commit is already in the head (`inHead: false` means the head needs a sync before the gate can
   be dropped and its test proven).

Pass -Head to check a local ref instead of the PR head - a worktree's HEAD after a local merge of
the base, before pushing.

Usage (PowerShell tool, from the primary clone or a worktree):

    .claude\scripts\gates-fixed-on-base.ps1 -Pr 6587
    .claude\scripts\gates-fixed-on-base.ps1 -Pr 6587 -Head HEAD

Output (stdout, JSON):
    { pr, head, base, gatedIssues, stale: [ { issue, stateReason, closedBy: [ { pr, inHead } ],
      gates: [ "<path>:<line>" ] } ] }

Exit codes: 0 = no stale gate, 4 = stale gates found, 1 = error.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][int]$Pr,
    [string]$Head,
    [string]$Repo = 'linq2db/linq2db'
)

$global:ScriptBaseName = 'gates-fixed-on-base'
. "$PSScriptRoot/_shared.ps1"

$owner, $name = $Repo.Split('/')

$view = Invoke-GhRead -Json -ArgumentList @('pr', 'view', "$Pr", '--repo', $Repo, '--json', 'headRefOid,baseRefName')
if (-not $view.ok) { Exit-WithError "pr view failed: $($view.error)" }
$baseRef = "origin/$($view.data.baseRefName)"

$f = Invoke-Git -ArgumentList @('fetch', '-q', 'origin', $view.data.baseRefName, "refs/pull/$Pr/head")
if (-not $f.ok) { Exit-WithError "fetch failed: $($f.error)" }

$headSha = if ($Head) {
    $r = Invoke-Git -ArgumentList @('rev-parse', $Head)
    if (-not $r.ok) { Exit-WithError "cannot resolve -Head ${Head}: $($r.error)" }
    $r.stdout.Trim()
} else {
    $r = Invoke-Git -ArgumentList @('cat-file', '-e', $view.data.headRefOid)
    if (-not $r.ok) { Exit-WithError "PR head $($view.data.headRefOid) not fetched yet" -NextAction 're-run: refs/pull/<n>/head lags a push by a few seconds' }
    $view.data.headRefOid
}

$mb = Invoke-Git -ArgumentList @('merge-base', $baseRef, $headSha)
if (-not $mb.ok) { Exit-WithError "merge-base failed: $($mb.error)" }
$mergeBase = $mb.stdout.Trim()

$diff = Invoke-Git -ArgumentList @('diff', '-U0', $mergeBase, $headSha, '--', 'Tests/')
if (-not $diff.ok) { Exit-WithError "diff failed: $($diff.error)" }
$issues = @([regex]::Matches($diff.stdout, '(?m)^\+.*\[ActiveIssue\((\d+)') | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Unique)

$stale = [System.Collections.Generic.List[object]]::new()
for ($i = 0; $i -lt $issues.Count; $i += 100) {
    $chunk = $issues[$i..([Math]::Min($i + 99, $issues.Count - 1))]
    $fields = ($chunk | ForEach-Object { "i${_}: issue(number: $_) { number state stateReason closedByPullRequestsReferences(first: 5, includeClosedPrs: true) { nodes { number merged mergeCommit { oid } } } }" }) -join ' '
    $query = "query { repository(owner: `"$owner`", name: `"$name`") { $fields } }"
    $q = Invoke-GhRead -Json -ArgumentList @('api', 'graphql', '-f', "query=$query")
    if (-not $q.ok) { Exit-WithError "graphql failed: $($q.error)" }

    foreach ($p in $q.data.data.repository.PSObject.Properties) {
        $issue = $p.Value
        if (-not $issue -or $issue.state -ne 'CLOSED') { continue }

        # Unmerged references (the PR itself, a competing fix) closed nothing.
        $closedBy = @($issue.closedByPullRequestsReferences.nodes | Where-Object { $_.merged -and $_.mergeCommit } | ForEach-Object {
            $inHead = (Invoke-Git -ArgumentList @('merge-base', '--is-ancestor', $_.mergeCommit.oid, $headSha)).ok
            [ordered]@{ pr = [int]$_.number; inHead = $inHead }
        })

        $g = Invoke-Git -ArgumentList @('grep', '-n', "ActiveIssue($($issue.number)[,)]", $headSha, '--', 'Tests/')
        $gates = @($g.stdout -split "`n" | Where-Object { $_ } | ForEach-Object {
            $parts = $_.Split(':')
            "$($parts[1]):$($parts[2])"
        })

        $stale.Add([ordered]@{ issue = [int]$issue.number; stateReason = [string]$issue.stateReason; closedBy = $closedBy; gates = $gates })
    }
}

Write-JsonOutput ([ordered]@{
    pr          = $Pr
    head        = $headSha
    base        = $baseRef
    gatedIssues = $issues.Count
    stale       = @($stale | Sort-Object { $_.issue })
})
exit ($stale.Count ? 4 : 0)
