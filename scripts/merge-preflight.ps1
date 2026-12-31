#!/usr/bin/env pwsh
<#
Compare a PR head with the base commits it lacks: what an `--admin` merge of a tested but `BEHIND` head would put
together untested. Read-only: writes nothing to GitHub, moves no branch. It fetches the PR head and its base.

merge-gate.ps1 answers "may this PR be merged"; this script answers "may this head be merged without a sync".

Why this script exists
----------------------
The checks before such a merge (missing base commits, shared files, trial merge, `[ActiveIssue]` gates, memory notes)
were typed by hand for every merge, and a part of them again right before and right after it. (#6729, 2026-12-31)

Usage (PowerShell tool, from the primary clone or a worktree):

    .claude/scripts/merge-preflight.ps1 -Pr 6729                          # before asking to merge
    .claude/scripts/merge-preflight.ps1 -Pr 6729 -Since <baseHead>        # right before the merge: only what landed since
    .claude/scripts/merge-preflight.ps1 -Pr 6729 -Since <baseHead>        # after it: what landed before the merge commit
    .claude/scripts/merge-preflight.ps1 -Pr 6729 -MemoryDir <path>        # also list notes that name the PR or its issues

Contract
--------
  -Pr        <int>    linq2db/linq2db PR number
  -Since     <sha>    the `baseHead` of an earlier run; `commits` and `sharedFiles` then cover only newer base commits
  -MemoryDir <path>   folder of *.md notes to search for the PR's number and the issues it closes

For a merged PR the base is the parent of its merge commit, so the output describes what the merge met.

Output: one JSON object on stdout.

  { "pr": 6729, "state": "OPEN", "head": "<sha>", "base": "master", "baseHead": "<sha>", "mergeBase": "<sha>",
    "since": null, "prFiles": 3,
    "commits": [ { "sha": "e7a8408f4", "subject": "...", "source": true, "sharedFiles": [] } ],
    "sharedFiles": [],
    "trialMerge": { "clean": true, "tree": "<sha>", "conflicts": [] },
    "mergedTreeEqualsTrial": null,
    "gateLines": [ { "change": "+", "path": "Tests/...", "text": "[ActiveIssue(1)]" } ],
    "memory": [ { "file": "note.md", "line": 19, "text": "..." } ] }

`source`: the commit changes a file under Source/, so it can fix a bug that one of the PR's gates pins.
`gateLines`: `[ActiveIssue` lines the PR adds or removes. gates-fixed-on-base.ps1 tells which of them are stale.
`mergedTreeEqualsTrial`: merged PRs only; false means the merge commit isn't the plain merge of head and base.
`memory`: null without -MemoryDir.

Exit codes: 0 = no shared file, clean trial merge, no gate line; 4 = at least one of them needs reading; 1 = error.
Exit 0 is not a test result: a base commit can still affect the PR through a file the PR doesn't change.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][int] $Pr,
    [string] $Since,
    [string] $MemoryDir,
    [string] $Repo = 'linq2db/linq2db'
)

$ErrorActionPreference = 'Stop'
$global:ScriptBaseName = 'merge-preflight'
. "$PSScriptRoot/_shared.ps1"

function Read-Git([string[]]$ArgumentList) {
    $r = Invoke-Git -ArgumentList $ArgumentList
    if (-not $r.ok) { Exit-WithError "git $($ArgumentList[0]) failed: $($r.error)" }
    return $r.stdout.Trim()
}

function Split-Lines([string]$Text) {
    return , @($Text -split '\r?\n' | Where-Object { $_ })
}

if ($MemoryDir -and -not (Test-Path -LiteralPath $MemoryDir -PathType Container)) {
    Exit-WithError "-MemoryDir not found: $MemoryDir" -NextAction 'pass an existing folder, or drop -MemoryDir'
}

$view = Invoke-GhRead -Json -ArgumentList @('pr', 'view', "$Pr", '--repo', $Repo, '--json', 'state,headRefOid,baseRefName,mergeCommit,closingIssuesReferences')
if (-not $view.ok) { Exit-WithError "pr view failed: $($view.error)" }
$prData = $view.data
$head   = [string]$prData.headRefOid

[void](Read-Git @('fetch', '-q', 'origin', $prData.baseRefName, "refs/pull/$Pr/head"))
if (-not (Invoke-Git -ArgumentList @('cat-file', '-e', "$head^{commit}")).ok) {
    Exit-WithError "PR head $head not fetched yet" -NextAction 're-run: refs/pull/<n>/head lags a push by a few seconds'
}

$mergeCommit = if ($prData.state -eq 'MERGED') { [string]$prData.mergeCommit.oid } else { $null }
$baseHead    = Read-Git @('rev-parse', '--verify', ($mergeCommit ? "$mergeCommit^1" : "origin/$($prData.baseRefName)"))
$mergeBase   = Read-Git @('merge-base', $baseHead, $head)

$range = @($baseHead, "^$head")
$sinceSha = $null
if ($Since) {
    $r = Invoke-Git -ArgumentList @('rev-parse', '--verify', "$Since^{commit}")
    if (-not $r.ok) { Exit-WithError "cannot resolve -Since ${Since}: $($r.error)" }
    $sinceSha = $r.stdout.Trim()
    if (-not (Invoke-Git -ArgumentList @('merge-base', '--is-ancestor', $sinceSha, $baseHead)).ok) {
        Exit-WithError "-Since $Since is not an ancestor of the base $baseHead" -NextAction 'pass the baseHead printed by an earlier run'
    }
    $range += "^$sinceSha"
}

# --no-renames: a rename lists both paths, so an edit of the old path on the other side counts as shared.
$prFiles = Split-Lines (Read-Git @('-c', 'core.quotePath=false', 'diff', '--name-only', '--no-renames', $mergeBase, $head))
$prSet   = [System.Collections.Generic.HashSet[string]]::new([string[]]$prFiles)

$log = Read-Git (@('-c', 'core.quotePath=false', 'log', '--first-parent', '-m', '--no-renames', '--name-only', '--format=%x01%h%x09%s') + $range)
$commits = @($log -split "`u{1}" | Where-Object { $_.Trim() } | ForEach-Object {
    $lines = Split-Lines $_
    $sha, $subject = $lines[0] -split "`t", 2
    $files = @($lines | Select-Object -Skip 1)
    [ordered]@{
        sha         = $sha
        subject     = $subject
        source      = [bool]@($files | Where-Object { $_.StartsWith('Source/') }).Count
        sharedFiles = @($files | Where-Object { $prSet.Contains($_) })
    }
})
$shared = @($commits | ForEach-Object { $_.sharedFiles } | Sort-Object -Unique)

# Exit 1 is a conflict, not an error: the tree is still printed, followed by the conflicting paths.
$trial = Invoke-Git -ArgumentList @('-c', 'core.quotePath=false', 'merge-tree', '--write-tree', '--name-only', '--no-messages', $baseHead, $head)
if ($trial.code -notin 0, 1) { Exit-WithError "merge-tree failed: $($trial.error)" }
$trialLines = Split-Lines $trial.stdout
$trialTree  = $trialLines[0]

function Limit-Text([string]$Text, [int]$Max) {
    return $Text.Length -gt $Max ? $Text.Substring(0, $Max) + '…' : $Text
}

$gateLines = [System.Collections.Generic.List[object]]::new()
$oldPath = $newPath = $null
foreach ($l in (Read-Git @('-c', 'core.quotePath=false', 'diff', '-U0', '--no-renames', $mergeBase, $head, '--', 'Tests/')) -split '\r?\n') {
    if     ($l -match '^--- (?:a/)?(.+?)\t?$')            { $oldPath = $Matches[1] }
    elseif ($l -match '^\+\+\+ (?:b/)?(.+?)\t?$')         { $newPath = $Matches[1] }
    elseif ($l -match '^([+-])\s*(\[.*\bActiveIssue\b.*)$') {
        $gateLines.Add([ordered]@{ change = $Matches[1]; path = ($Matches[1] -eq '+' ? $newPath : $oldPath); text = (Limit-Text $Matches[2].Trim() 120) })
    }
}

$memory = $null
if ($MemoryDir) {
    $numbers = @($Pr) + @($prData.closingIssuesReferences | Where-Object { $_ } | ForEach-Object { $_.number })
    # Digit boundaries: a bare 6728 also matches inside 4294967289.
    $pattern = "(?<!\d)(?:$($numbers -join '|'))(?!\d)"
    $memory  = @(Get-ChildItem -LiteralPath $MemoryDir -Filter '*.md' -File | Select-String -Pattern $pattern | ForEach-Object {
        [ordered]@{ file = $_.Filename; line = $_.LineNumber; text = (Limit-Text $_.Line.Trim() 300) }
    })
}

Write-JsonOutput ([ordered]@{
    pr                    = $Pr
    state                 = [string]$prData.state
    head                  = $head
    base                  = [string]$prData.baseRefName
    baseHead              = $baseHead
    mergeBase             = $mergeBase
    since                 = $sinceSha
    prFiles               = $prFiles.Count
    commits               = $commits
    sharedFiles           = $shared
    trialMerge            = [ordered]@{ clean = ($trial.code -eq 0); tree = $trialTree; conflicts = @($trialLines | Select-Object -Skip 1) }
    mergedTreeEqualsTrial = $mergeCommit ? ((Read-Git @('rev-parse', "$mergeCommit^{tree}")) -eq $trialTree) : $null
    gateLines             = @($gateLines)
    memory                = $memory
})
exit (($shared.Count -or $trial.code -ne 0 -or $gateLines.Count) ? 4 : 0)
