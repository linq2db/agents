<#
release-notes-audit.ps1 — release-notes coverage audit. Builds the
milestone-item pair list (issue ↔ closing-PR), reads the version's
release-notes page (docs/source/documentation/release-notes/<ver>.md), and
computes which items are covered by an explicit `#N` mention.

Action:

  audit       Inputs:  -Milestone <ver>
                       [-Repo <owner/repo>]                  (default: linq2db/linq2db)
                       [-Version <ver>]                      (defaults to -Milestone: plan-file naming and page name)
                       [-RepoRoot <linq2db checkout>]        (default: current directory)
                       [-Ref <git ref>]                      (read the page at this ref instead of the working tree)
              Output:  {
                ok, milestone, notes: { page: { source, present, length } },
                items[]: { issueNumber, prNumber, title, labels[], inNotes, matched, suggestion },
                counts: { total, covered, gaps }
              }

Pairing rules:
  - Each merged PR is paired with every issue it closes (PR's
    `closingIssuesReferences` GraphQL field + body regex
    `(Fixes|Closes|Resolves)\s*#<n>`).
  - Issues not paired with a merged PR become standalone rows.
  - PRs not paired with any milestone issue become standalone rows.

Coverage rule: a row is covered iff the page text contains `#<issueNumber>`
or `#<prNumber>` as a whole token (regex `(?<![\w])#<n>(?![\d])`).

Conventions: `.claude/docs/script-authoring.md`.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('audit')]
    [string]$Action,

    [Parameter(Mandatory)][string]$Milestone,
    [string]$Repo = 'linq2db/linq2db',
    [string]$Version,
    [string]$RepoRoot,
    [string]$Ref
)

$global:ScriptBaseName = 'release-notes-audit'
. (Join-Path $PSScriptRoot '_shared.ps1')

if (-not $Version) { $Version = $Milestone }

# -- paths -------------------------------------------------------------------

function Get-WorkDir {
    $dir = Join-Path (Get-Location) '.build/.agents'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return $dir
}

function Get-PlanFilePath {
    param([string]$Ver)
    return (Join-Path (Get-WorkDir) "release-$Ver-notes-plan.json")
}

# -- milestone resolution ----------------------------------------------------

function Get-Milestone {
    param([string]$Title, [string]$Repo)
    $r = Invoke-GhJson -ArgumentList @(
        'api', "repos/$Repo/milestones?state=all&per_page=100", '--paginate'
    )
    if (-not $r.ok) { Exit-WithError "milestone lookup failed: $($r.error)" }
    foreach ($m in $r.data) {
        if ($m.title -eq $Title) { return $m }
    }
    return $null
}

# -- listings ----------------------------------------------------------------

# Merged PRs on the milestone. We use `gh pr list` (GraphQL-backed) so we get
# the `closingIssuesReferences` field natively. Per-PR pagination is built-in.
function Get-MergedMilestonePRs {
    param([string]$Repo, [string]$Title)
    # gh pr list supports --search syntax for milestone filtering.
    # `is:merged` ensures we get only merged PRs (not closed-but-not-merged).
    $r = Invoke-GhJson -ArgumentList @(
        'pr','list','--repo',$Repo,
        '--state','closed',
        '--search', "is:pr is:merged milestone:`"$Title`"",
        '--limit','500',
        '--json','number,title,body,labels,mergedAt,author,url,closingIssuesReferences'
    )
    if (-not $r.ok) { Exit-WithError "merged PR list failed: $($r.error)" }
    return @($r.data)
}

# Closed issues on the milestone (not PRs).
function Get-ClosedMilestoneIssues {
    param([string]$Repo, [string]$Title)
    $r = Invoke-GhJson -ArgumentList @(
        'issue','list','--repo',$Repo,
        '--state','closed',
        '--search', "is:issue milestone:`"$Title`"",
        '--limit','500',
        '--json','number,title,labels,closedAt,author,url'
    )
    if (-not $r.ok) { Exit-WithError "closed issue list failed: $($r.error)" }
    return @($r.data)
}

# -- pairing -----------------------------------------------------------------

# Get-IssueRefsFromBody / Get-PrLinkedIssues live in _shared.ps1 (shared with
# release-notes-draft.ps1 + milestone-consistency.ps1).

# Build pair list. Returns an array of @{issueNumber; prNumber; title; labels; meta...}
function Build-PairList {
    param($MergedPRs, $ClosedIssues)
    # Build issue lookup by number for fast intersection.
    $issuesByNumber = @{}
    foreach ($i in @($ClosedIssues)) {
        $issuesByNumber[[int]$i.number] = $i
    }
    $issuesPaired = [System.Collections.Generic.HashSet[int]]::new()
    $rows = New-Object 'System.Collections.Generic.List[object]'

    foreach ($pr in @($MergedPRs)) {
        # Collect linked issue numbers from both signals (closingIssuesReferences
        # + body regex), then filter to issues that are *in this milestone*.
        $refs = Get-PrLinkedIssues -Pr $pr
        $milestoneLinked = @($refs | Where-Object { $issuesByNumber.ContainsKey($_) })

        if ($milestoneLinked.Count -gt 0) {
            foreach ($issueNum in $milestoneLinked) {
                $issue = $issuesByNumber[$issueNum]
                $rows.Add([ordered]@{
                    issueNumber = [int]$issueNum
                    prNumber    = [int]$pr.number
                    title       = $pr.title
                    issueTitle  = $issue.title
                    labels      = @(@($pr.labels) + @($issue.labels) | ForEach-Object { $_.name } | Sort-Object -Unique)
                    url         = $pr.url
                    issueUrl    = $issue.url
                    kind        = 'pair'
                }) | Out-Null
                [void]$issuesPaired.Add([int]$issueNum)
            }
        } else {
            $rows.Add([ordered]@{
                issueNumber = $null
                prNumber    = [int]$pr.number
                title       = $pr.title
                issueTitle  = $null
                labels      = @($pr.labels | ForEach-Object { $_.name })
                url         = $pr.url
                issueUrl    = $null
                kind        = 'pr-only'
            }) | Out-Null
        }
    }

    # Standalone issues — closed-without-PR.
    foreach ($i in @($ClosedIssues)) {
        if ($issuesPaired.Contains([int]$i.number)) { continue }
        $rows.Add([ordered]@{
            issueNumber = [int]$i.number
            prNumber    = $null
            title       = $i.title
            issueTitle  = $i.title
            labels      = @($i.labels | ForEach-Object { $_.name })
            url         = $i.url
            issueUrl    = $i.url
            kind        = 'issue-only'
        }) | Out-Null
    }
    return $rows.ToArray()
}

# -- release-notes page ------------------------------------------------------

# The version's page in a linq2db checkout, or at a git ref of it (e.g. the prep branch).
function Get-NotesPage {
    param([string]$Ver)
    $root = if ($RepoRoot) { $RepoRoot } else { (Get-Location).Path }
    $rel  = "docs/source/documentation/release-notes/$Ver.md"
    if ($Ref) {
        $r = Invoke-Git -ArgumentList @('show', "${Ref}:$rel") -WorkingDirectory $root
        return [pscustomobject]@{ ok = [bool]$r.ok; source = "${Ref}:$rel"; text = $(if ($r.ok) { [string]$r.stdout } else { '' }) }
    }
    $path = Join-Path $root $rel
    if (-not (Test-Path -LiteralPath $path)) { return [pscustomobject]@{ ok = $false; source = $path; text = '' } }
    return [pscustomobject]@{ ok = $true; source = $path; text = [System.IO.File]::ReadAllText($path, [System.Text.UTF8Encoding]::new($false)) }
}

# -- coverage ----------------------------------------------------------------

# Test-MentionsRef lives in _shared.ps1 (shared coverage-token check).

# -- audit (main) ------------------------------------------------------------

function Do-Audit {
    $m = Get-Milestone -Title $Milestone -Repo $Repo
    if (-not $m) { Exit-WithError "milestone '$Milestone' not found in $Repo" }

    $mergedPRs   = Get-MergedMilestonePRs   -Repo $Repo -Title $Milestone
    $closedIss   = Get-ClosedMilestoneIssues -Repo $Repo -Title $Milestone
    $rows        = Build-PairList -MergedPRs $mergedPRs -ClosedIssues $closedIss

    # The version's release-notes page (written by release-notes-draft.ps1 -Action apply-docs).
    $page = Get-NotesPage -Ver $Version

    $combinedText = ''
    if ($page.ok) { $combinedText += "`n" + $page.text }

    $items = New-Object 'System.Collections.Generic.List[object]'
    $covered = 0
    foreach ($row in $rows) {
        $matched = $null
        $hit = $false
        if ($row.issueNumber -and (Test-MentionsRef -Text $combinedText -N $row.issueNumber)) {
            $matched = "#$($row.issueNumber)"
            $hit = $true
        } elseif ($row.prNumber -and (Test-MentionsRef -Text $combinedText -N $row.prNumber)) {
            $matched = "#$($row.prNumber)"
            $hit = $true
        }
        $suggestion = $null
        if (-not $hit) {
            $what = if ($row.issueNumber) { "issue #$($row.issueNumber)" }
                    elseif ($row.prNumber) { "PR #$($row.prNumber)" }
                    else { 'item' }
            $suggestion = "mention $what"
        }
        if ($hit) { $covered++ }
        $items.Add([ordered]@{
            issueNumber = $row.issueNumber
            prNumber    = $row.prNumber
            title       = $row.title
            issueTitle  = $row.issueTitle
            kind        = $row.kind
            labels      = @($row.labels)
            url         = $row.url
            issueUrl    = $row.issueUrl
            inNotes     = $hit
            matched     = $matched
            suggestion  = $suggestion
        }) | Out-Null
    }

    $planPath = Get-PlanFilePath -Ver $Version
    $payload = [ordered]@{
        ok        = $true
        action    = 'audit'
        planFile  = $planPath
        milestone = @{
            title         = $m.title
            number        = $m.number
            state         = $m.state
            open_issues   = $m.open_issues
            closed_issues = $m.closed_issues
            html_url      = $m.html_url
        }
        notes = @{
            page = @{ source = $page.source; present = $page.ok; length = $page.text.Length }
        }
        items  = $items.ToArray()
        counts = @{
            total   = $items.Count
            covered = $covered
            gaps    = $items.Count - $covered
        }
    }
    [System.IO.File]::WriteAllText(
        $planPath,
        ($payload | ConvertTo-Json -Depth 100),
        [System.Text.UTF8Encoding]::new($false)
    )
    Write-JsonOutput $payload
}

# -- dispatch ----------------------------------------------------------------

switch ($Action) {
    'audit' { Do-Audit }
    default { Exit-WithError "unknown action: $Action" }
}
