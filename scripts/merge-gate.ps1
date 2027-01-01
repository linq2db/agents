#!/usr/bin/env pwsh
<#
Check the merge gate of a linq2db PR (docs/merge-gates.md): the rules every merge must pass,
whoever runs it. Read-only: never writes to GitHub.

Why this script exists
----------------------
2026-12-14..16: agents merged #6517, #6527, #6528, #6529 and #6671 with no milestone, no
approval and their baselines PRs left open. `--admin` bypasses master's protection, so the
gate has to be checked by whoever merges, and checked the same way every time.

Invoke via the PowerShell tool:

    .claude/scripts/merge-gate.ps1 -Pr 6617            # before the merge, on the head about to merge
    .claude/scripts/merge-gate.ps1 -Pr 6617 -NoCi      # same, CI not judged (the merge step waits for it)
    .claude/scripts/merge-gate.ps1 -Pr 6617 -Post      # after the merge: baselines merged, milestone set
    .claude/scripts/merge-gate.ps1 -Pr 6617 -Audit     # a merged PR, every rule as of its merge

Contract
--------
  -Pr     <int>     linq2db/linq2db PR number
  -NoCi             don't judge CI (pre-merge only)
  -BodyFile <path>  the commit message the merge will pass with `gh pr merge --body-file <path>`; checked for
                    closing keywords instead of the branch's commit messages (pre-merge only)
  -Post             the PR must be merged; checks milestone and baselines only
  -Audit            the PR must be merged; checks every rule with the reviews and dismissals made
                    before the merge, and the milestone of the version master had then
  -Repo   <path>    clone used for the patch comparison (default: the cwd's git toplevel).
                    Fetches only refs/remotes/origin/master and refs/remotes/origin/pr/<n> there.

Exit 0 = pass, 1 = the gate fails (see `missing`), 2 = the check itself failed.

Output: one JSON object on stdout.

  { "pr": 6617, "mode": "pre", "pass": false, "head": "<sha>", "author": "...",
    "milestone": null, "nextMilestone": "6.7.0",
    "shipped": true, "shippedFiles": [...], "enginePaths": true, "engineFiles": [...],
    "required": [ "maintainer approval", "sdanyliv approval" ],
    "approvals": [ { "login": "sdanyliv", "maintainer": true, "commit": "<sha>", "dismissed": true, "valid": true } ],
    "changesRequestedBy": [], "ci": { "state": "green", "failed": [], "pending": [], "held": [] },
    "baselines": [ { "number": 2350, "state": "OPEN", "mergeable": "MERGEABLE" } ],
    "missing": [ { "code": "milestone", "message": "..." } ],
    "recommendations": [ "..." ] }

`missing[].code`: draft | milestone | closing-keyword | ci | changes-requested | approval | approval-engine | baselines |
not-merged.
`ci.held`: workflow runs of a fork PR that wait for a maintainer's *Approve and run* and never ran on the head. GitHub can
leave them out of the PR's checks, so they are read from the head's check suites. (#6576: the gate passed with `build` held.)
`closing-keyword`: a squash merge copies the branch's commit messages to master, so a `Fixes #<n>` left in one closes
the issue although the PR body doesn't. Only open issues count. (#5901 closed #5787 this way.)
An approval counts when it was made on a commit whose own shipped-code patch (measured from its
merge base with master, comment-only and blank lines ignored) equals the head's: a sync from master
or a test/doc change keeps it, also after GitHub dismissed it on the push.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][int] $Pr,
    [switch] $NoCi,
    [switch] $Post,
    [switch] $Audit,
    [string] $BodyFile,
    [string] $Repo
)

$ErrorActionPreference = 'Stop'
$global:ScriptBaseName = 'merge-gate'
. "$PSScriptRoot/_shared.ps1"

if ($Post -and $Audit) { Exit-WithError 'pass -Post or -Audit, not both' -Code 2 }
if ($BodyFile -and ($Post -or $Audit)) { Exit-WithError '-BodyFile is for the check before the merge' -Code 2 }
if ($BodyFile -and -not (Test-Path -LiteralPath $BodyFile -PathType Leaf)) { Exit-WithError "-BodyFile not found: $BodyFile" -Code 2 }

$Owner       = 'linq2db'
$Name        = 'linq2db'
$MainRepo    = "$Owner/$Name"
$BaselinesRepo = "$Owner/linq2db.baselines"
$EngineOwner = 'sdanyliv'
$EngineRegex = '^Source/LinqToDB/Internal/(Expressions|Linq/Builder|SqlQuery)/'
$ShippedPathspecs = @(
    ':(glob)Source/**', ':(glob)NuGet/**',
    ':(exclude,glob)**/PublicAPI*.txt', ':(exclude,glob)**/CompatibilitySuppressions.xml', ':(exclude,glob)**/*.md'
)

function Test-ShippedPath([string]$path) {
    return $path -cmatch '^(Source|NuGet)/' -and $path -notmatch '(^|/)PublicAPI[^/]*\.txt$|(^|/)CompatibilitySuppressions\.xml$|\.md$'
}

function Read-Gh([string[]]$ArgumentList, [switch]$Json) {
    $r = Invoke-GhRead -ArgumentList $ArgumentList -Json:$Json
    if (-not $r.ok) { Exit-WithError "gh $($ArgumentList[0..1] -join ' ') failed: $($r.error)" -Code 2 }
    if ($Json) { return $r.data }
    return $r.stdout
}

# The milestone of the next release: <Version> of Directory.Build.props at $ref.
function Get-NextMilestone([string]$ref) {
    $b64 = Read-Gh @('api', "repos/$MainRepo/contents/Directory.Build.props?ref=$ref", '--jq', '.content')
    $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($b64 -replace '\s', '')))
    if ($text -notmatch '<Version>\s*([^<\s]+)\s*</Version>') { Exit-WithError "no <Version> in Directory.Build.props at $ref" -Code 2 }
    return $Matches[1]
}

$permissionCache = @{}
function Test-Maintainer([string]$login) {
    if (-not $permissionCache.ContainsKey($login)) {
        $r = Invoke-GhRead -ArgumentList @('api', "repos/$MainRepo/collaborators/$login/permission", '--jq', '.permission')
        $permissionCache[$login] = $r.ok -and $r.stdout.Trim() -in 'admin', 'maintain', 'write'
    }
    return $permissionCache[$login]
}

#region data

$query = @'
query($owner: String!, $name: String!, $n: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $n) {
      number title url state isDraft mergedAt headRefOid baseRefName
      author { login } mergedBy { login } milestone { title } mergeCommit { oid }
      closingIssuesReferences(first: 50) { nodes { number repository { nameWithOwner } } }
      reviews(first: 100, states: [APPROVED, CHANGES_REQUESTED, DISMISSED]) {
        pageInfo { hasNextPage }
        nodes { id state submittedAt author { login } commit { oid } }
      }
      timelineItems(first: 100, itemTypes: [REVIEW_DISMISSED_EVENT]) {
        pageInfo { hasNextPage }
        nodes { ... on ReviewDismissedEvent { createdAt previousReviewState review { id } } }
      }
    }
  }
}
'@
$data = Read-Gh -Json @('api', 'graphql', '-f', "query=$query", '-f', "owner=$Owner", '-f', "name=$Name", '-F', "n=$Pr")
$view = $data.data.repository.pullRequest
if (-not $view) { Exit-WithError "PR #$Pr not found in $MainRepo" -Code 2 }
# Every reply in a thread is a COMMENTED review, so the query asks for the deciding states only. (#6430: 128 reviews, and
# the approval was past the first 100.) A second page of deciding reviews would hide the newest ones: refuse to judge.
if ($view.reviews.pageInfo.hasNextPage -or $view.timelineItems.pageInfo.hasNextPage) {
    Exit-WithError "PR #$Pr has more than 100 deciding reviews or dismissals; this check reads only the first 100" -Code 2
}

$merged = $view.state -eq 'MERGED'
$mode   = if ($Audit) { 'audit' } elseif ($Post) { 'post' } else { 'pre' }
if ($mode -ne 'pre' -and -not $merged) {
    Write-JsonOutput -InputObject ([ordered]@{ pr = $Pr; mode = $mode; pass = $false; state = $view.state
        missing = @([ordered]@{ code = 'not-merged'; message = "PR is $($view.state), not merged" }) })
    exit 1
}
if ($mode -eq 'pre' -and $view.state -ne 'OPEN') { Exit-WithError "PR #$Pr is $($view.state); use -Post or -Audit for a merged PR" -Code 2 }

$author  = [string]$view.author.login
$head    = [string]$view.headRefOid
$cutoff  = if ($merged -and $mode -eq 'audit') { ([datetime]$view.mergedAt).ToUniversalTime() } else { [datetime]::MaxValue }

$versionRef = 'master'
if ($merged) { $versionRef = (Read-Gh @('api', "repos/$MainRepo/commits/$($view.mergeCommit.oid)", '--jq', '.parents[0].sha')).Trim() }
$nextMilestone = Get-NextMilestone $versionRef

$missing         = [System.Collections.Generic.List[object]]::new()
$recommendations = [System.Collections.Generic.List[string]]::new()
function Add-Missing([string]$code, [string]$message) { $missing.Add([ordered]@{ code = $code; message = $message }) }

#endregion

#region milestone

$milestone = if ($view.milestone) { [string]$view.milestone.title } else { $null }
if ($milestone -ne $nextMilestone) {
    $now = if ($milestone) { "is on '$milestone'" } else { 'has no milestone' }
    Add-Missing 'milestone' "PR $now; a merge belongs to the next release '$nextMilestone'"
}

#endregion

#region closing keywords

if ($mode -eq 'pre') {
    # closingIssuesReferences holds what the PR body closes (or a manual link), never a commit message's keyword.
    $closedByPr = @($view.closingIssuesReferences.nodes | Where-Object { $_.repository.nameWithOwner -eq $MainRepo } | ForEach-Object { [long]$_.number })
    $messages = if ($BodyFile) {
        [pscustomobject]@{ source = '-BodyFile'; text = [string](Get-Content -LiteralPath $BodyFile -Raw) }
    } else {
        # GitHub leaves merge commits out of the squash message.
        (Read-Gh @('api', "repos/$MainRepo/pulls/$Pr/commits?per_page=100", '--paginate', '--jq',
            '.[] | select((.parents | length) < 2) | {source: .sha[0:9], text: .commit.message} | tojson')) -split "`r?`n" |
            Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json }
    }
    $closingRegex = '(?i)\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):?\s+(?:linq2db/linq2db#|https://github\.com/linq2db/linq2db/issues/|GH-|#)(\d+)\b'
    $leftovers = @(foreach ($m in @($messages)) {
        foreach ($k in [regex]::Matches($m.text, $closingRegex)) { [pscustomobject]@{ issue = [long]$k.Groups[1].Value; source = $m.source; keyword = $k.Value } }
    })
    foreach ($g in @($leftovers | Where-Object { $_.issue -notin $closedByPr } | Group-Object issue)) {
        $i = Invoke-GhRead -Json -ArgumentList @('api', "repos/$MainRepo/issues/$($g.Name)")
        if (-not $i.ok) {
            if ($i.error -match 'HTTP 404') { continue }
            Exit-WithError "reading issue #$($g.Name) failed: $($i.error)" -Code 2
        }
        if ($i.data.state -ne 'open' -or $i.data.pull_request) { continue }
        $where = @($g.Group | ForEach-Object { "'$($_.keyword)' in $($_.source)" } | Select-Object -Unique) -join ', '
        Add-Missing 'closing-keyword' ("the merge would close #$($g.Name), which the PR body doesn't close: $where. Merge with a message " +
            "without that keyword (gh pr merge --body-file <path>, checked here with -BodyFile <path>), or add the keyword to the PR body")
    }
}

#endregion

#region baselines

$blRaw = Read-Gh -Json @('pr', 'list', '--repo', $BaselinesRepo, '--head', "baselines/pr_$Pr", '--state', 'all',
    '--json', 'number,state,isDraft,mergeable,url')
$baselines = @($blRaw | ForEach-Object { [ordered]@{ number = [long]$_.number; state = [string]$_.state; isDraft = [bool]$_.isDraft; mergeable = [string]$_.mergeable; url = [string]$_.url } })
foreach ($b in @($baselines | Where-Object { $_.state -eq 'OPEN' })) {
    if ($mode -eq 'pre') {
        if ($b.mergeable -eq 'CONFLICTING') {
            Add-Missing 'baselines' "baselines PR #$($b.number) conflicts: rebase it with rebase-baselines-branch.ps1 -Pr $Pr (-DryRun first)"
        } else {
            $recommendations.Add("baselines PR #$($b.number): read its diff first; right after this PR, merge it (gh pr ready + gh pr merge --squash on $BaselinesRepo), or close it if it only undoes a newer baseline (merge-gates.md, merge sequence step 3)")
        }
    } else {
        Add-Missing 'baselines' "baselines PR #$($b.number) is still open: ready it and squash-merge it, or close it if it only undoes a newer baseline (merge-gates.md, merge sequence step 3)"
    }
}

#endregion

if ($mode -eq 'post') {
    Write-JsonOutput -InputObject ([ordered]@{
        pr = $Pr; mode = $mode; pass = ($missing.Count -eq 0); head = $head; author = $author
        mergedBy = [string]$view.mergedBy.login; mergedAt = $view.mergedAt
        milestone = $milestone; nextMilestone = $nextMilestone; baselines = $baselines
        missing = $missing; recommendations = $recommendations
    })
    exit ($missing.Count -eq 0 ? 0 : 1)
}

#region draft and files

if ($mode -eq 'pre' -and $view.isDraft) { Add-Missing 'draft' 'PR is a draft' }

$files = @((Read-Gh @('api', "repos/$MainRepo/pulls/$Pr/files?per_page=100", '--paginate', '--jq', '.[] | .filename, (.previous_filename // empty)')) -split "`r?`n" |
    Where-Object { $_ } | Sort-Object -Unique -CaseSensitive)
$shippedFiles = @($files | Where-Object { Test-ShippedPath $_ })
$engineFiles  = @($shippedFiles | Where-Object { $_ -cmatch $EngineRegex })

#endregion

#region reviews

$dismissedAs = @{}
foreach ($e in @($view.timelineItems.nodes)) {
    if ($e.review -and ([datetime]$e.createdAt).ToUniversalTime() -lt $cutoff) { $dismissedAs[$e.review.id] = [string]$e.previousReviewState }
}

# Latest deciding review per reviewer: APPROVED / CHANGES_REQUESTED, a dismissal keeps the state it had.
$latest = @{}
foreach ($r in @($view.reviews.nodes | Sort-Object { ([datetime]$_.submittedAt).ToUniversalTime() })) {
    if (-not $r.author -or -not $r.submittedAt) { continue }
    if (([datetime]$r.submittedAt).ToUniversalTime() -ge $cutoff) { continue }
    $state = [string]$r.state
    $dismissed = $false
    if ($state -eq 'DISMISSED') { $dismissed = $true; $state = $dismissedAs[$r.id] }
    if ($state -notin 'APPROVED', 'CHANGES_REQUESTED') { continue }
    $latest[[string]$r.author.login] = [pscustomobject]@{ login = [string]$r.author.login; state = $state; dismissed = $dismissed; commit = [string]$r.commit.oid }
}

$changesRequestedBy = @($latest.Values | Where-Object { $_.state -eq 'CHANGES_REQUESTED' -and -not $_.dismissed -and $_.login -ne $author -and (Test-Maintainer $_.login) } | ForEach-Object login)
if ($changesRequestedBy.Count) { Add-Missing 'changes-requested' "open change request from $($changesRequestedBy -join ', ')" }

# The repo for the patch comparison, fetched once when an approval sits on an older commit.
$repoRoot = $Repo
$fetched  = $false
function Initialize-Repo {
    if ($script:fetched) { return }
    if (-not $script:repoRoot) {
        $t = Invoke-Git -ArgumentList @('rev-parse', '--show-toplevel') -WorkingDirectory $PWD.Path
        if (-not $t.ok) { Exit-WithError 'not in a git clone' -Code 2 -NextAction 'run from the linq2db clone or pass -Repo <path>' }
        $script:repoRoot = $t.stdout.Trim()
    }
    $f = Invoke-Git -WorkingDirectory $script:repoRoot -ArgumentList @('fetch', '--quiet', '--no-tags', '--no-recurse-submodules', 'origin',
        '+refs/heads/master:refs/remotes/origin/master', "+refs/pull/${Pr}/head:refs/remotes/origin/pr/$Pr")
    if (-not $f.ok) { Exit-WithError "git fetch failed: $($f.error)" -Code 2 }
    $script:fetched = $true
}

$patchCache = @{}
# The PR's own shipped-code change at a commit, measured from its merge base with master. $null when unavailable.
function Get-ShippedPatch([string]$sha) {
    if ($patchCache.ContainsKey($sha)) { return $patchCache[$sha] }
    Initialize-Repo
    $c = Invoke-Git -WorkingDirectory $repoRoot -ArgumentList @('cat-file', '-e', "$sha^{commit}")
    if (-not $c.ok) { $null = Invoke-Git -WorkingDirectory $repoRoot -ArgumentList @('fetch', '--quiet', '--no-tags', '--no-recurse-submodules', 'origin', $sha) }
    $mb = Invoke-Git -WorkingDirectory $repoRoot -ArgumentList @('merge-base', 'refs/remotes/origin/master', $sha)
    if (-not $mb.ok) { $patchCache[$sha] = $null; return $null }
    $d = Invoke-Git -WorkingDirectory $repoRoot -ArgumentList (@('-c', 'core.quotePath=false', 'diff', '--no-ext-diff', '--no-textconv', '--no-color',
        '--no-renames', '-U0', $mb.stdout.Trim(), $sha, '--') + $ShippedPathspecs)
    if (-not $d.ok) { $patchCache[$sha] = $null; return $null }
    $kept = @($d.stdout -split "`r?`n" | Where-Object {
        $_.StartsWith('diff --git ') -or ($_ -match '^[+-]' -and $_ -notmatch '^(\+\+\+|---) ' -and $_ -notmatch '^[+-]\s*(//.*)?$')
    })
    $patchCache[$sha] = $kept -join "`n"
    return $patchCache[$sha]
}

function Test-ApprovalValid($review) {
    if ($review.commit -eq $head) { return $true }
    $a = Get-ShippedPatch $review.commit
    $b = Get-ShippedPatch $head
    return $null -ne $a -and $null -ne $b -and $a -ceq $b
}

$approvals = @(foreach ($r in @($latest.Values | Where-Object { $_.state -eq 'APPROVED' -and $_.login -ne $author } | Sort-Object login)) {
    $maintainer = Test-Maintainer $r.login
    [ordered]@{ login = $r.login; maintainer = $maintainer; commit = $r.commit; dismissed = $r.dismissed
        valid = $maintainer -and (Test-ApprovalValid $r) }
})
$validLogins = @($approvals | Where-Object { $_.valid } | ForEach-Object { $_.login })

$required = @()
if ($shippedFiles.Count) {
    $required += 'maintainer approval'
    if (-not $validLogins.Count) {
        $stale = @($approvals | Where-Object { $_.maintainer -and -not $_.valid } | ForEach-Object { $_.login })
        $why = if ($stale.Count) { " ($($stale -join ', ') approved an earlier shipped-code change)" } else { '' }
        Add-Missing 'approval' "shipped code changed ($($shippedFiles.Count) file(s)): needs an approval from a maintainer other than $author$why"
    }
    if ($engineFiles.Count -and $author -ne $EngineOwner) {
        $required += "$EngineOwner approval"
        if ($EngineOwner -notin $validLogins) {
            Add-Missing 'approval-engine' "query-engine paths changed ($($engineFiles.Count) file(s)): needs $EngineOwner's approval of this shipped-code change"
        }
    }
} elseif (-not $approvals.Count) {
    $recommendations.Add('no shipped code changed: the author may merge without review, but a maintainer review is still recommended')
}

#endregion

#region ci

$ci = [ordered]@{ state = 'skipped'; failed = @(); pending = @(); held = @() }
if (-not $NoCi) {
    $rollup = Read-Gh -Json @('pr', 'view', "$Pr", '--repo', $MainRepo, '--json', 'statusCheckRollup')
    $rows = foreach ($c in @($rollup.statusCheckRollup)) {
        $isStatus = $c.__typename -eq 'StatusContext'
        $result   = if ($isStatus) { [string]$c.state } elseif ($c.status -eq 'COMPLETED') { [string]$c.conclusion } else { 'PENDING' }
        $at       = if ($c.startedAt) { ([datetime]$c.startedAt).ToUniversalTime() } else { [datetime]::MinValue }
        [pscustomobject]@{ name = ($isStatus ? $c.context : $c.name); result = $result; at = $at }
    }
    # One row per check: the newest, ignoring a run cancelled in favour of another.
    $rows = @($rows | Group-Object name | ForEach-Object {
        $kept = @($_.Group | Where-Object result -ne 'CANCELLED')
        if (-not $kept.Count) { $kept = $_.Group }
        $kept | Sort-Object at -Descending | Select-Object -First 1
    })
    $pending = @($rows | Where-Object result -in 'PENDING', 'EXPECTED', 'QUEUED' | ForEach-Object name)
    $failed  = @($rows | Where-Object result -notin 'PENDING', 'EXPECTED', 'QUEUED', 'SUCCESS', 'NEUTRAL', 'SKIPPED' | ForEach-Object name)

    $suiteQuery = @'
query($owner: String!, $name: String!, $oid: GitObjectID!) {
  repository(owner: $owner, name: $name) {
    object(oid: $oid) { ... on Commit { checkSuites(first: 100) {
      pageInfo { hasNextPage }
      nodes { conclusion workflowRun { databaseId workflow { name } } }
    } } }
  }
}
'@
    $suites = (Read-Gh -Json @('api', 'graphql', '-f', "query=$suiteQuery", '-f', "owner=$Owner", '-f', "name=$Name", '-f', "oid=$head")).data.repository.object.checkSuites
    if ($suites.pageInfo.hasNextPage) { Exit-WithError "head $head has more than 100 check suites; this check reads only the first 100" -Code 2 }
    # A held run doesn't count when another run of the same workflow was let through on this head.
    $held = @($suites.nodes | Where-Object { $_.workflowRun } | Group-Object { $_.workflowRun.workflow.name } |
        Where-Object { -not @($_.Group | Where-Object conclusion -ne 'ACTION_REQUIRED').Count } |
        ForEach-Object { [ordered]@{ workflow = $_.Name; runs = @($_.Group | ForEach-Object { [long]$_.workflowRun.databaseId }) } })

    $ci.state   = if ($failed.Count) { 'red' } elseif ($pending.Count) { 'pending' } elseif ('build' -notin @($rows | ForEach-Object name)) { 'missing' } elseif ($held.Count) { 'held' } else { 'green' }
    $ci.failed  = $failed
    $ci.pending = $pending
    $ci.held    = $held
    switch ($ci.state) {
        'red'     { Add-Missing 'ci' "CI failed on the head: $($failed -join ', ')" }
        'pending' { Add-Missing 'ci' "CI still running on the head: $($pending.Count) check(s)" }
        'missing' { Add-Missing 'ci' "the required Azure 'build' check has no result on the head" }
    }
    # Reported next to any other CI problem.
    if ($held.Count) {
        $list = @($held | ForEach-Object { "$($_.workflow) (run $($_.runs -join ', '))" }) -join ', '
        Add-Missing 'ci' "workflow runs wait for a maintainer's approval on the head: $list; see docs/ci-tests.md, ACTION_REQUIRED"
    }
}

#endregion

$result = [ordered]@{
    pr                 = $Pr
    mode               = $mode
    pass               = ($missing.Count -eq 0)
    head               = $head
    author             = $author
    milestone          = $milestone
    nextMilestone      = $nextMilestone
    shipped            = [bool]$shippedFiles.Count
    shippedFiles       = $shippedFiles
    enginePaths        = [bool]$engineFiles.Count
    engineFiles        = $engineFiles
    required           = $required
    approvals          = $approvals
    changesRequestedBy = $changesRequestedBy
    ci                 = $ci
    baselines          = $baselines
    missing            = $missing
    recommendations    = $recommendations
}
if ($merged) { $result['mergedBy'] = [string]$view.mergedBy.login; $result['mergedAt'] = $view.mergedAt }

Write-JsonOutput -InputObject $result
exit ($missing.Count -eq 0 ? 0 : 1)
