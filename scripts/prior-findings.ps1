#!/usr/bin/env pwsh
<#
Collect the current user's prior findings on a PR - `/verify-review` step 3 - from the
context `pr-context.ps1 -OutFile` saved, and hand them to the verify-mode `code-reviewer`.

Why this script exists
----------------------
Step 3 is a parse, not a judgement: which of our review comments and body lines carry a
finding ID, which thread each one lives in and whether it is resolved, what the author
replied, which body checkboxes are still open, and the next free ID per severity. By hand it
was a fresh builder script every round, and its reply matching (same path and line, a later
id) breaks once a thread spans rounds. `in_reply_to_id` makes it exact.

    pwsh -NoProfile -File .claude/scripts/prior-findings.ps1 -Pr 5987

Input (named parameters)
------------------------
  -Pr <n>               required
  -ContextFile <path>   default .build/.agents/pr<n>-context.json; must come from a
                        pr-context.ps1 that emits `in_reply_to_id`
  -OutFile <path>       default .build/.agents/pr<n>-prior-findings.json
  -User <login>         default: the context's `currentUser`

Output
------
The JSON goes to -OutFile; stdout carries one summary line (see Write-JsonOutput).
  {
    pr, user, prAuthor, headSha,
    latestOwnReview:  { id, state, submitted_at, commit_id } | null,
    latestOwnRound:   { kind: review|issue-comment, id, at, commit_id, commit_inferred } | null,
                                                  // the newest round, a review or a PR comment carrying
                                                  //   finding checkboxes; a comment's commit_id is the
                                                  //   newest PR commit dated before it (inferred; the
                                                  //   context's commits[] omits master-sync merges, so
                                                  //   it is exact only over the PR's own files) - the
                                                  //   base for the verify round's `_since` delta
    pendingOwnReview: { id, commit_id } | null,   // replaced, never PUT - verify-review step 2
    gapsLedger:       <path> | null,              // .claude/plans/<headRefName, / -> ->/gaps.md, folded into the floors
    idFloor:   { BLK, MAJ, MIN, SUG, NIT },       // max ID per severity in our reviews and in other
                                                  //   agentic reviews (body carries the disclaimer) + 1
    idFloorOwn: { ... },                          // the same, from our reviews only
    agenticReviewers: [ <login> ],                // other users whose agentic reviews raised the floor
    findings:  [ {
      id, severity, number,
      location: { kind: line|file|body|issue-comment, review_id, review_state, comment_id, node_id,
                  thread_id, thread_resolved, resolved_by, path, line, original_line, commit_id,
                  commit_inferred },              // issue-comment: a round posted as a PR comment;
                                                  //   no checkbox flip path (apply-verify-writes edits reviews)
      checkbox,                                   // body / issue-comment findings only: ' ' | 'x' | '~'
      original_text,
      replies: [ { user, id, created_at, body } ],
      alsoAt:  [ <earlier location> ]             // the same ID posted before; newest wins
    } ],
    openIds:        [ <id> ], // still open: a line / file finding whose thread is unresolved, a body /
                              //   issue-comment finding not checked [x]; also on the summary line, so a
                              //   verify round needs no projection of findings[] to know what to verify
    unnumbered:     [ ... ],  // our thread-starting comments with no ID (out-of-scope notes, FYIs)
    openNotes:      [ { review_id | comment_id, text } ], // unchecked checkboxes that carry no ID
    unparsedIds:    [ <id> ], // IDs our checkbox lines name that are in no entry of findings[]: read those lines
    authorComments: [ { id, created_at, body } ]  // PR-author conversation comments after latestOwnRound
  }

An ID counts as a finding where it opens a comment (`**Major · MAJ001**`) or a body
checkbox line (`- [ ] **MAJ001** —`). A checkbox line that opens with the ID in plain text
(`- [x] MAJ001 — fixed`) is normally the status of a finding posted elsewhere. When the ID was
never posted in one of the first two forms, the line is the finding: the oldest such line gives
the location and the text, the newest the checkbox, the later ones go to alsoAt. (#6581: 14
findings of three rounds, fixed and reported in the body without bold, were dropped.)
An ID mentioned in prose still raises the floor.

The context must be of the PR's current head: a file left by an earlier round lists old findings and lacks the newest
ones, and nothing in the output showed it (#6581 round 28). The script reads the head from GitHub and stops when it
differs. `contextAgeMinutes` in the summary line covers the other case, reviews posted on an unchanged head.

Exit codes
----------
  0 = success
  1 = hard failure (missing or too old context file, context of another head, head not readable)
#>

param(
    [Parameter(Mandatory)][int]$Pr,
    [string]$ContextFile,
    [string]$OutFile,
    [string]$User
)

$global:ScriptBaseName = 'prior-findings'
. "$PSScriptRoot/_shared.ps1"

if (-not $ContextFile) { $ContextFile = ".build/.agents/pr$Pr-context.json" }
if (-not $OutFile)     { $OutFile     = ".build/.agents/pr$Pr-prior-findings.json" }

if (-not (Test-Path -LiteralPath $ContextFile -PathType Leaf)) {
    Exit-WithError "context file not found: $ContextFile" -NextAction "run pr-context.ps1 -Pr $Pr -OutFile $ContextFile first"
}

$contextPath = (Resolve-Path -LiteralPath $ContextFile).Path
$ctx = [System.IO.File]::ReadAllText($contextPath, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json -Depth 100

$comments = @($ctx.reviewComments)
if ($comments.Count -gt 0 -and -not ($comments[0].PSObject.Properties.Name -contains 'in_reply_to_id')) {
    Exit-WithError "context file predates in_reply_to_id: $ContextFile" -NextAction "re-run pr-context.ps1 -Pr $Pr -OutFile $ContextFile"
}

$prRepo = if ([string]$ctx.pr.url -match 'github\.com/([^/]+/[^/]+)/pull/') { $Matches[1] } else { 'linq2db/linq2db' }
$live = Invoke-GhRead @('api', "repos/$prRepo/pulls/$Pr", '--jq', '.head.sha')
if (-not $live.ok) { Exit-WithError "cannot read the current head of #${Pr}: $($live.error)" -NextAction 'check gh auth status, then run this again' }
$liveHead = [regex]::Match([string]$live.stdout, '[0-9a-f]{40}').Value
if ($liveHead -ne [string]$ctx.headSha) {
    Exit-WithError "context file is of head $($ctx.headSha), the PR is at ${liveHead}: $ContextFile" -NextAction "re-run pr-context.ps1 -Pr $Pr -OutFile $ContextFile"
}
$contextAge = [int]([datetime]::UtcNow - (Get-Item -LiteralPath $contextPath).LastWriteTimeUtc).TotalMinutes

if (-not $User) { $User = [string]$ctx.currentUser }
if (-not $User) { Exit-WithError 'no -User given and the context carries no currentUser' }

$prAuthor = [string]$ctx.pr.author.login

$idRegex    = [regex]'\b(BLK|MAJ|MIN|SUG|NIT)(\d{3})\b'
$severities = 'BLK', 'MAJ', 'MIN', 'SUG', 'NIT'
$maxBySev   = @{}
foreach ($s in $severities) { $maxBySev[$s] = 0 }

function Add-Ids([string]$Text) {
    if (-not $Text) { return }
    foreach ($m in $idRegex.Matches($Text)) {
        $n = [int]$m.Groups[2].Value
        if ($n -gt $maxBySev[$m.Groups[1].Value]) { $maxBySev[$m.Groups[1].Value] = $n }
    }
}

function Get-Time($Value) {
    if (-not $Value) { return [datetimeoffset]::MaxValue }
    return [datetimeoffset]$Value
}

$threadByFirst = @{}
foreach ($t in @($ctx.reviewThreads)) {
    if ($null -ne $t.firstCommentId) { $threadByFirst[[long]$t.firstCommentId] = $t }
}

$reviewById = @{}
foreach ($r in @($ctx.reviews)) { $reviewById[[long]$r.id] = $r }

$ownReviews = @($ctx.reviews | Where-Object { $_.user -eq $User })

$repliesByParent = @{}
foreach ($c in $comments) {
    if ($null -eq $c.in_reply_to_id) { continue }
    $key = [long]$c.in_reply_to_id
    if (-not $repliesByParent.ContainsKey($key)) { $repliesByParent[$key] = [System.Collections.Generic.List[object]]::new() }
    $repliesByParent[$key].Add([ordered]@{ user = $c.user; id = $c.id; created_at = $c.created_at; body = [string]$c.body })
}

$candidates = [System.Collections.Generic.List[object]]::new()
$unnumbered = [System.Collections.Generic.List[object]]::new()
$openNotes  = [System.Collections.Generic.List[object]]::new()

foreach ($c in ($comments | Where-Object { $_.user -eq $User } | Sort-Object { [long]$_.id })) {
    $body = [string]$c.body
    Add-Ids $body

    if ($null -ne $c.in_reply_to_id) { continue }

    $thread = $threadByFirst[[long]$c.id]
    $review = $reviewById[[long]$c.pull_request_review_id]

    $location = [ordered]@{
        kind            = if ($c.subject_type -eq 'file') { 'file' } else { 'line' }
        review_id       = $c.pull_request_review_id
        review_state    = if ($review) { $review.state } else { $null }
        comment_id      = $c.id
        node_id         = $c.node_id
        thread_id       = if ($thread) { $thread.threadId } else { $null }
        thread_resolved = if ($thread) { [bool]$thread.isResolved } else { $null }
        resolved_by     = if ($thread) { $thread.resolvedBy } else { $null }
        path            = $c.path
        line            = $c.line
        original_line   = $c.original_line
        commit_id       = $c.commit_id
    }

    # Assigned, not taken from an if/else expression, which unrolls an empty array to $null.
    $replies = @()
    if ($repliesByParent.ContainsKey([long]$c.id)) { $replies = @($repliesByParent[[long]$c.id]) }
    $first    = ($body -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
    $idMatch  = if ($first) { $idRegex.Match($first) } else { $null }

    if ($idMatch -and $idMatch.Success) {
        $candidates.Add([ordered]@{
            id            = $idMatch.Value
            severity      = $idMatch.Groups[1].Value
            number        = [int]$idMatch.Groups[2].Value
            time          = Get-Time $c.created_at
            location      = $location
            checkbox      = $null
            original_text = $body
            replies       = $replies
        })
    }
    else {
        $unnumbered.Add([ordered]@{
            label         = if ($first) { $first.Substring(0, [Math]::Min(100, $first.Length)) } else { '' }
            location      = $location
            original_text = $body
            replies       = $replies
        })
    }
}

$checkboxLine = [regex]'^\s*- \[( |x|X|~)\] (.*)$'
$findingStart = [regex]'^\*\*(BLK|MAJ|MIN|SUG|NIT)(\d{3})\*\*'
$plainStart   = [regex]'^(BLK|MAJ|MIN|SUG|NIT)(\d{3})\b'
$plainLines   = [System.Collections.Generic.List[object]]::new()
$listedIds    = [System.Collections.Generic.HashSet[string]]::new()

function Read-CheckboxFindings([string]$Body, $Location, $Time, $Note) {
    $lines = $Body -split "`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $cb = $checkboxLine.Match($lines[$i].TrimEnd("`r"))
        if (-not $cb.Success) { continue }

        # A checkbox item runs on over its indented continuation lines (Why / Fix / sub-bullets).
        $text = [System.Text.StringBuilder]::new($lines[$i].TrimEnd("`r"))
        for ($j = $i + 1; $j -lt $lines.Count; $j++) {
            $next = $lines[$j].TrimEnd("`r")
            if (-not $next.Trim() -or $next -notmatch '^\s') { break }
            [void]$text.Append("`n").Append($next)
        }

        $state = $cb.Groups[1].Value.ToLowerInvariant()
        $id    = $findingStart.Match($cb.Groups[2].Value)
        $list  = $candidates

        foreach ($m in $idRegex.Matches($cb.Groups[2].Value)) { [void]$listedIds.Add($m.Value) }

        if (-not $id.Success) {
            $id   = $plainStart.Match($cb.Groups[2].Value)
            $list = $plainLines
        }

        if ($id.Success) {
            $list.Add([ordered]@{
                id            = "$($id.Groups[1].Value)$($id.Groups[2].Value)"
                severity      = $id.Groups[1].Value
                number        = [int]$id.Groups[2].Value
                time          = $Time
                location      = $Location
                checkbox      = $state
                original_text = $text.ToString()
                replies       = @()
            })
        }
        elseif ($state -eq ' ') {
            $entry = [ordered]@{}
            foreach ($k in $Note.Keys) { $entry[$k] = $Note[$k] }
            $entry.text = $text.ToString()
            $openNotes.Add($entry)
        }
    }
}

foreach ($r in $ownReviews) {
    $body = [string]$r.body
    Add-Ids $body
    if (-not $body) { continue }

    Read-CheckboxFindings $body ([ordered]@{ kind = 'body'; review_id = $r.id; review_state = $r.state; commit_id = $r.commit_id }) (Get-Time $r.submitted_at) ([ordered]@{ review_id = $r.id })
}

# A round can be posted as a PR conversation comment instead of a review (#6194 rounds 2-3). Its
# checkboxes are findings like a review body's; the head it reviewed is inferred from the commit list.
$commitTimes = @($ctx.commits | Where-Object { $_.date } |
    ForEach-Object { [pscustomobject]@{ sha = $_.sha; at = [datetimeoffset]$_.date } } | Sort-Object at)

function Get-HeadAt($Time) {
    $at = @($commitTimes | Where-Object { $_.at -le $Time })
    if ($at.Count -gt 0) { return $at[-1].sha }
    return $null
}

$roundMarker   = [regex]'(?m)^\s*- \[( |x|X|~)\] \*\*(BLK|MAJ|MIN|SUG|NIT)\d{3}\*\*'
$roundComments = [System.Collections.Generic.List[object]]::new()

foreach ($c in @($ctx.issueComments | Where-Object { $_.user -eq $User })) {
    $body = [string]$c.body
    Add-Ids $body
    if (-not $roundMarker.IsMatch($body)) { continue }

    $time = Get-Time $c.created_at
    $head = Get-HeadAt $time
    $roundComments.Add([pscustomobject]@{ id = $c.id; at = $time; commit_id = $head })

    Read-CheckboxFindings $body ([ordered]@{ kind = 'issue-comment'; comment_id = $c.id; commit_id = $head; commit_inferred = $true }) $time ([ordered]@{ comment_id = $c.id })
}

# One entry per ID: the most recent location is the one to act on, earlier ones ride along.
$findings = foreach ($group in ($candidates | Group-Object { $_.id })) {
    $ordered = @($group.Group | Sort-Object { $_.time } -Descending)
    $primary = $ordered[0]
    $entry = [ordered]@{}
    foreach ($k in $primary.Keys) { if ($k -ne 'time') { $entry[$k] = $primary[$k] } }
    $entry.alsoAt = @($ordered | Select-Object -Skip 1 | ForEach-Object { $_.location })
    $entry
}

# An ID that only plain checkbox lines carry: the oldest line is the finding, the later ones are its status.
$postedIds = @($candidates | ForEach-Object { $_.id })
$findings  = @($findings) + @(foreach ($group in ($plainLines | Where-Object { $postedIds -notcontains $_.id } | Group-Object { $_.id })) {
    $ordered = @($group.Group | Sort-Object { $_.time })
    $primary = $ordered[0]
    $entry = [ordered]@{}
    foreach ($k in $primary.Keys) { if ($k -ne 'time') { $entry[$k] = $primary[$k] } }
    $entry.checkbox = $ordered[-1].checkbox
    $entry.alsoAt = @($ordered | Select-Object -Skip 1 | ForEach-Object { $_.location })
    $entry
})
$foundIds    = @($findings | ForEach-Object { $_.id })
$unparsedIds = @($listedIds | Where-Object { $foundIds -notcontains $_ } | Sort-Object)
$severityRank = @{ BLK = 0; MAJ = 1; MIN = 2; SUG = 3; NIT = 4 }
$findings = @($findings | Sort-Object { $severityRank[$_.severity] }, { $_.number })

# The branch's gap ledger cites every ID a round spent, including ones whose comments were since edited away.
$planKey    = ([string]$ctx.pr.headRefName) -replace '/', '-'
$gapsLedger = if ($planKey) { Join-Path $PSScriptRoot "../plans/$planKey/gaps.md" } else { $null }
if ($gapsLedger -and (Test-Path -LiteralPath $gapsLedger -PathType Leaf)) {
    $gapsLedger = (Resolve-Path -LiteralPath $gapsLedger).Path
    # Only a row's own anchor counts: Corpus-trace lines cite other branches' ledgers ("Recurs: …/gaps.md MIN024").
    $ledgerIds = [System.IO.File]::ReadAllLines($gapsLedger) |
        Where-Object { $_ -match '^\s*-\s*\*\*((?:BLK|MAJ|MIN|SUG|NIT)\d{3})\*\*' } |
        ForEach-Object { $Matches[1] }
    Add-Ids ($ledgerIds -join "`n")
}
else { $gapsLedger = $null }

$idFloorOwn = [ordered]@{}
foreach ($s in $severities) { $idFloorOwn[$s] = $maxBySev[$s] + 1 }

# Other agentic reviewers share the ID space (review-conventions.md -> ID-continuation floor, rule 5):
# a floor from our reviews alone can reissue an ID another agent already spent (#5673: igor's MIN023 / SUG016).
$agenticMarker  = 'Agentic review'
$agenticReviews = @($ctx.reviews | Where-Object { $_.user -ne $User -and ([string]$_.body).Contains($agenticMarker) })
$agenticIds     = @{}
foreach ($r in $agenticReviews) { $agenticIds[[long]$r.id] = $true; Add-Ids ([string]$r.body) }
foreach ($c in $comments) {
    if ($c.user -ne $User -and $null -ne $c.pull_request_review_id -and $agenticIds.ContainsKey([long]$c.pull_request_review_id)) {
        Add-Ids ([string]$c.body)
    }
}

$idFloor = [ordered]@{}
foreach ($s in $severities) { $idFloor[$s] = $maxBySev[$s] + 1 }

$submitted = @($ownReviews | Where-Object { $_.submitted_at } | Sort-Object { [datetimeoffset]$_.submitted_at } -Descending)
$latest    = if ($submitted.Count -gt 0) { $submitted[0] } else { $null }
$pending   = @($ownReviews | Where-Object { $_.state -eq 'PENDING' }) | Select-Object -First 1

$rounds = @(@(
    @($submitted | ForEach-Object { [ordered]@{ kind = 'review'; id = $_.id; at = [datetimeoffset]$_.submitted_at; commit_id = $_.commit_id; commit_inferred = $false } })
    @($roundComments | ForEach-Object { [ordered]@{ kind = 'issue-comment'; id = $_.id; at = $_.at; commit_id = $_.commit_id; commit_inferred = $true } })
) | Sort-Object { $_.at } -Descending)
$latestRound = if ($rounds.Count -gt 0) { $rounds[0] } else { $null }

$openIds = @($findings | Where-Object {
    if ($_.location.kind -in 'line', 'file') { -not $_.location.thread_resolved } else { $_.checkbox -ne 'x' }
} | ForEach-Object { $_.id })

$since = if ($latestRound) { $latestRound.at } else { [datetimeoffset]::MinValue }
$authorComments = @($ctx.issueComments |
    Where-Object { $_.user -eq $prAuthor -and $_.created_at -and [datetimeoffset]$_.created_at -gt $since } |
    ForEach-Object { [ordered]@{ id = $_.id; created_at = $_.created_at; body = [string]$_.body } })

Write-JsonOutput ([ordered]@{
    pr               = $Pr
    user             = $User
    prAuthor         = $prAuthor
    headSha          = $ctx.headSha
    latestOwnReview  = if ($latest) { [ordered]@{ id = $latest.id; state = $latest.state; submitted_at = $latest.submitted_at; commit_id = $latest.commit_id } } else { $null }
    latestOwnRound   = if ($latestRound) { [ordered]@{ kind = $latestRound.kind; id = $latestRound.id; at = $latestRound.at.ToString('o'); commit_id = $latestRound.commit_id; commit_inferred = $latestRound.commit_inferred } } else { $null }
    pendingOwnReview = if ($pending) { [ordered]@{ id = $pending.id; commit_id = $pending.commit_id } } else { $null }
    gapsLedger       = $gapsLedger
    idFloor          = $idFloor
    idFloorOwn       = $idFloorOwn
    agenticReviewers = @($agenticReviews | ForEach-Object { $_.user } | Select-Object -Unique)
    findings         = @($findings)
    openIds          = $openIds
    unnumbered       = @($unnumbered)
    openNotes        = @($openNotes)
    unparsedIds      = $unparsedIds
    authorComments   = $authorComments
}) -OutFile $OutFile -Summary ([ordered]@{
    findings         = @($findings).Count
    lineOrFile       = @($findings | Where-Object { $_.location.kind -in 'line', 'file' }).Count
    body             = @($findings | Where-Object { $_.location.kind -eq 'body' }).Count
    issueComment     = @($findings | Where-Object { $_.location.kind -eq 'issue-comment' }).Count
    openIds          = $openIds -join ' '
    latestOwnRound   = if ($latestRound) { "$($latestRound.kind) $($latestRound.id) @ $($latestRound.commit_id)" } else { $null }
    unnumbered       = $unnumbered.Count
    openNotes        = $openNotes.Count
    unparsedIds      = $unparsedIds -join ' '
    authorComments   = $authorComments.Count
    idFloor          = ($severities | ForEach-Object { "$_$($idFloor[$_].ToString('000'))" }) -join ' '
    pendingOwnReview = if ($pending) { $pending.id } else { $null }
    contextAgeMinutes = $contextAge
})
