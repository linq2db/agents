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

-Incoming: the opposite direction
---------------------------------
The base can gain gates on defects the PR fixes. They merge without a conflict and then fail `test-all`
with "Test passed but is marked with [ActiveIssue]". (#6151, 2026-12-19: four of #6587's gates, three of
them on issues the PR never named.)

    .claude\scripts\gates-fixed-on-base.ps1 -Pr 6151 -Incoming
    .claude\scripts\gates-fixed-on-base.ps1 -Pr 6151 -Incoming -Since 50e1a763f

It lists the `[ActiveIssue(<n>` lines the base added since the branch point. -Since names that point; the
default is the merge base of the PR's pushed head, so run it before pushing the merge or pass -Since after.
    { pr, base, since, gatedIssues, candidates: [ { issue, title, state, closedByThisPr, mentionsPr,
      gates: [ { at: "<path>:<line>", test, inPrFile } ] } ], others: [ "<issue> <title>" ] }
`candidates` are issues this PR closes, issues whose text names the PR, and issues with a gate in a test file
the PR changes. `others` is everything else, titles only: read them too, since a gate on a defect the PR fixes
can sit in any file. The script cannot tell whether the PR fixes a defect. Run the candidate tests on the merged
tree to find out. `test` is null when no test method follows the gate; a gate line the base only moved or
re-worded is listed too.

A gate may cite a pull request number instead of an issue (`[ActiveIssue(1239)]` in InsertTests.cs). Such a gate counts in
`gatedIssues` and is left out of the lists. (#5931: `issue(number:)` failed the whole query on it.)

Exit codes: 0 = no stale gate (no candidate with -Incoming), 4 = some found, 1 = error.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][int]$Pr,
    [string]$Head,
    [switch]$Incoming,
    [string]$Since,
    [string]$Repo = 'linq2db/linq2db'
)

$global:ScriptBaseName = 'gates-fixed-on-base'
. "$PSScriptRoot/_shared.ps1"

$owner, $name = $Repo.Split('/')

if ($Since -and -not $Incoming) { Exit-WithError '-Since needs -Incoming' -NextAction 'add -Incoming, or drop -Since' }
if ($Head -and $Incoming) { Exit-WithError '-Head and -Incoming are exclusive' -NextAction '-Incoming reads the base branch; pass -Since <branch point> instead' }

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

if ($Incoming) {
    $from = $mergeBase
    if ($Since) {
        $r = Invoke-Git -ArgumentList @('rev-parse', '--verify', "$Since^{commit}")
        if (-not $r.ok) { Exit-WithError "cannot resolve -Since ${Since}: $($r.error)" }
        $from = $r.stdout.Trim()
    }

    $changed = Invoke-Git -ArgumentList @('diff', '--name-only', $mergeBase, $headSha, '--', 'Tests/')
    if (-not $changed.ok) { Exit-WithError "diff failed: $($changed.error)" }
    $prFiles = [System.Collections.Generic.HashSet[string]]::new([string[]]@($changed.stdout -split "`r?`n" | Where-Object { $_ }))

    $diff = Invoke-Git -ArgumentList @('diff', '-U0', $from, $baseRef, '--', 'Tests/')
    if (-not $diff.ok) { Exit-WithError "diff failed: $($diff.error)" }

    # Added gate lines with their line number on the base.
    $hits = [System.Collections.Generic.List[object]]::new()
    $path = $null
    $line = 0
    foreach ($l in $diff.stdout -split "`r?`n") {
        if     ($l.StartsWith('+++ '))                              { $path = $l -match '^\+\+\+ b/(.+?)\t?$' ? $Matches[1] : $null }
        elseif ($l -match '^@@ -\d+(?:,\d+)? \+(\d+)')              { $line = [int]$Matches[1] }
        elseif ($l.StartsWith('+')) {
            if ($path -and $l -match '^\+\s*\[ActiveIssue\((\d+)')  { $hits.Add(@{ issue = [int]$Matches[1]; path = $path; line = $line }) }
            $line++
        }
    }

    # The test a gate belongs to: the first public method after it on the base.
    $texts = @{}
    foreach ($h in $hits) {
        if (-not $texts.ContainsKey($h.path)) {
            $show = Invoke-Git -ArgumentList @('show', "${baseRef}:$($h.path)")
            if (-not $show.ok) { Exit-WithError "cannot read $($h.path) at ${baseRef}: $($show.error)" }
            $texts[$h.path] = $show.stdout -split "`r?`n"
        }
        $h.test = $null
        for ($i = $h.line; $i -lt $texts[$h.path].Count; $i++) {
            if ($texts[$h.path][$i] -match '^\s*public\s+[^=;]*?\b(\w+)\s*(?:<[^>(]*>)?\(') { $h.test = $Matches[1]; break }
        }
    }

    $issues = @($hits | ForEach-Object { $_.issue } | Sort-Object -Unique)
    $candidates = [System.Collections.Generic.List[object]]::new()
    $others     = [System.Collections.Generic.List[string]]::new()
    # 50 per call: bodies and comments are read for a mention of the PR.
    for ($i = 0; $i -lt $issues.Count; $i += 50) {
        $chunk  = $issues[$i..([Math]::Min($i + 49, $issues.Count - 1))]
        $fields = ($chunk | ForEach-Object { "i${_}: issueOrPullRequest(number: $_) { ... on Issue { number title state body comments(last: 20) { nodes { body } } closedByPullRequestsReferences(first: 10, includeClosedPrs: true) { nodes { number } } } }" }) -join ' '
        $q = Invoke-GhRead -Json -ArgumentList @('api', 'graphql', '-f', "query=query { repository(owner: `"$owner`", name: `"$name`") { $fields } }")
        if (-not $q.ok) { Exit-WithError "graphql failed: $($q.error)" }

        foreach ($p in $q.data.data.repository.PSObject.Properties) {
            $issue = $p.Value
            if (-not $issue.number) { continue }

            $bodies   = @($issue.body) + @($issue.comments.nodes | ForEach-Object { $_.body })
            $mentions = [bool]($bodies -match "(?:#|/pull/|/issues/)$Pr\b")
            $closes   = @($issue.closedByPullRequestsReferences.nodes | ForEach-Object { [int]$_.number }) -contains $Pr
            $gates    = @($hits | Where-Object { $_.issue -eq $issue.number } | ForEach-Object {
                [ordered]@{ at = "$($_.path):$($_.line)"; test = $_.test; inPrFile = $prFiles.Contains($_.path) }
            })

            if ($closes -or $mentions -or @($gates | Where-Object { $_.inPrFile }).Count) {
                $candidates.Add([ordered]@{
                    issue          = [int]$issue.number
                    title          = [string]$issue.title
                    state          = [string]$issue.state
                    closedByThisPr = $closes
                    mentionsPr     = $mentions
                    gates          = $gates
                })
            }
            else { $others.Add("$($issue.number) $($issue.title)") }
        }
    }

    Write-JsonOutput ([ordered]@{
        pr          = $Pr
        base        = $baseRef
        since       = $from
        gatedIssues = $issues.Count
        candidates  = @($candidates | Sort-Object { -not $_.closedByThisPr }, { -not $_.mentionsPr }, { $_.issue })
        others      = @($others)
    })
    exit ($candidates.Count ? 4 : 0)
}

$diff = Invoke-Git -ArgumentList @('diff', '-U0', $mergeBase, $headSha, '--', 'Tests/')
if (-not $diff.ok) { Exit-WithError "diff failed: $($diff.error)" }
$issues = @([regex]::Matches($diff.stdout, '(?m)^\+.*\[ActiveIssue\((\d+)') | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Unique)

$stale = [System.Collections.Generic.List[object]]::new()
for ($i = 0; $i -lt $issues.Count; $i += 100) {
    $chunk = $issues[$i..([Math]::Min($i + 99, $issues.Count - 1))]
    $fields = ($chunk | ForEach-Object { "i${_}: issueOrPullRequest(number: $_) { ... on Issue { number state stateReason closedByPullRequestsReferences(first: 5, includeClosedPrs: true) { nodes { number merged mergeCommit { oid } } } } }" }) -join ' '
    $query = "query { repository(owner: `"$owner`", name: `"$name`") { $fields } }"
    $q = Invoke-GhRead -Json -ArgumentList @('api', 'graphql', '-f', "query=$query")
    if (-not $q.ok) { Exit-WithError "graphql failed: $($q.error)" }

    foreach ($p in $q.data.data.repository.PSObject.Properties) {
        $issue = $p.Value
        if (-not $issue.number -or $issue.state -ne 'CLOSED') { continue }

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
