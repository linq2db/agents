#!/usr/bin/env pwsh
<#
List the open linq2db PRs that may be picked up for review automatically (docs/merge-gates.md ->
"Review candidates"). Read-only.

A PR is a candidate when either rule holds:

  milestone  it is on the next-release milestone (<Version> of master's Directory.Build.props)
             and is not a draft
  lane       its Status on org Project #8 "PR Review Queue" is 'In Review' or 'Waiting For Review',
             draft or not. `needsReady: true` means the PR is still a draft: review it as one,
             the maintainer marks it ready after their own review.

Invoke via the PowerShell tool (or `pwsh -NoProfile -File` from another script):

    .claude/scripts/review-candidates.ps1
    .claude/scripts/review-candidates.ps1 -Exclude 6585,6581

Contract
--------
  -Exclude <string>  comma-separated PR numbers to leave out (a review queue's own list)

Output: one JSON object on stdout.

  { "nextMilestone": "6.7.0", "viewer": "<login>", "count": 2,
    "candidates": [
      { "number": 6612, "title": "...", "url": "...", "author": "...", "isDraft": false,
        "rules": [ "milestone", "lane" ], "lane": "In Review", "milestone": "6.7.0",
        "reviewDecision": "REVIEW_REQUIRED", "needsReady": false,
        "viewerLastReview": "COMMENTED" } ] }

Sorted by number, oldest first.
#>

[CmdletBinding()]
param(
    [string] $Exclude
)

$ErrorActionPreference = 'Stop'
$global:ScriptBaseName = 'review-candidates'
. "$PSScriptRoot/_shared.ps1"

$MainRepo = 'linq2db/linq2db'
$Lanes    = @('In Review', 'Waiting For Review')

$excluded = @()
if ($Exclude) { $excluded = @($Exclude.Split(',', [StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { [long]$_.Trim().TrimStart('#') }) }

$b64 = Invoke-GhRead -ArgumentList @('api', "repos/$MainRepo/contents/Directory.Build.props?ref=master", '--jq', '.content')
if (-not $b64.ok) { Exit-WithError "reading Directory.Build.props failed: $($b64.error)" }
$props = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($b64.stdout -replace '\s', '')))
if ($props -notmatch '<Version>\s*([^<\s]+)\s*</Version>') { Exit-WithError 'no <Version> in Directory.Build.props on master' }
$nextMilestone = $Matches[1]

$viewer = Invoke-GhRead -ArgumentList @('api', 'user', '--jq', '.login')
if (-not $viewer.ok) { Exit-WithError "gh api user failed: $($viewer.error)" }
$viewer = $viewer.stdout.Trim()

$open = Invoke-GhRead -Json -ArgumentList @('pr', 'list', '--repo', $MainRepo, '--state', 'open', '--limit', '500',
    '--json', 'number,title,url,author,isDraft,milestone,reviewDecision,latestReviews')
if (-not $open.ok) { Exit-WithError "pr list failed: $($open.error)" }

$laneOf = @{}
foreach ($i in (Get-ProjectPullRequests -Repo $MainRepo -Status $Lanes)) { $laneOf[$i.number] = $i.status }

$candidates = @(foreach ($p in @($open.data | Sort-Object number)) {
    $n = [long]$p.number
    if ($n -in $excluded) { continue }
    $milestone = if ($p.milestone) { [string]$p.milestone.title } else { $null }
    $rules = @()
    if ($milestone -eq $nextMilestone -and -not $p.isDraft) { $rules += 'milestone' }
    if ($laneOf.ContainsKey($n))                            { $rules += 'lane' }
    if (-not $rules.Count) { continue }

    $mine = @($p.latestReviews | Where-Object { $_.author.login -eq $viewer }) | Select-Object -First 1
    [ordered]@{
        number             = $n
        title              = [string]$p.title
        url                = [string]$p.url
        author             = [string]$p.author.login
        isDraft            = [bool]$p.isDraft
        rules              = $rules
        lane               = $laneOf[$n]
        milestone          = $milestone
        reviewDecision     = [string]$p.reviewDecision
        needsReady         = [bool]$p.isDraft
        viewerLastReview   = if ($mine) { [string]$mine.state } else { $null }
    }
})

Write-JsonOutput -InputObject ([ordered]@{
    nextMilestone = $nextMilestone
    viewer        = $viewer
    count         = $candidates.Count
    candidates    = $candidates
})
