#!/usr/bin/env pwsh
<#
One-shot PR context loader for the review skills.

Why this wrapper exists
-----------------------
`/review-pr` and `/verify-review` both open with a ~10-call parallel batch of
`gh api` + `git` queries (PR metadata, reviews, review comments, issue
comments, closing-issues GraphQL, fetch, diff --stat, diff --name-status,
log, log --format=%B). Each unique command string is its own permission
prompt, so the allowlist rules didn't amortise. This script folds the whole
batch into one pwsh process with one allowlist rule:

    Bash(pwsh -NoProfile -File .claude/scripts/pr-context.ps1 *)

It also performs the one-level linked-issue scan (regex across PR body,
commit messages, conversation comments, review bodies, review comments)
and fan-out fetches the linked issues + their comments in parallel.

Input — two forms (preferred first)
-----------------------------------

(1) Named parameters (preferred — single allowlist-friendly command line):

      pwsh -NoProfile -File .claude/scripts/pr-context.ps1 -Pr 5503

    Optional named parameters:
      -Owner <name>             — default "linq2db"
      -Repo <name|owner/repo>   — default "linq2db"; accepts "owner/repo" form
      -BaseRef <ref>            — default "origin/master"
      -NoFetch                  — switch; skip `git fetch` (caller already fetched)
      -LinkedConcurrency <int>  — default 6
      -OutFile <path>           — write the JSON there and print one summary line
                                  instead (see Output below); use it from the
                                  PowerShell tool, which cannot redirect stdout

(2) Stdin JSON (legacy, still accepted — heredoc form):

      pwsh -NoProfile -File .claude/scripts/pr-context.ps1 <<'EOF'
      { "pr": 5503 }
      EOF

    JSON manifest shape:
      {
        "pr":        5414,            // required, int
        "owner":     "linq2db",       // optional, default "linq2db"
        "repo":      "linq2db",       // optional, default "linq2db". Also accepts "owner/repo"
        "baseRef":   "origin/master", // optional
        "fetchHead": true,            // optional, default true
        "linkedConcurrency": 6,       // optional, default 6
        "outFile":   ".build/.agents/pr5414-context.json"  // optional
      }

Output (stdout, single JSON object): see the review skills' expected shape —
  { pr, currentUser, reviews, reviewComments, issueComments, reviewThreads,
    closingIssues, linkedRefs, linkedIssues, diffStat, nameStatus, commits,
    baseRef, headRef, headSha }
With -OutFile that object goes to the file, and stdout carries one line:
  { ok, outFile, bytes, headSha, bodyFile, reviews, reviewComments, reviewThreads,
    issueComments, changedFiles, commits } (the last six are counts).
-OutFile also writes the PR body as plain text to `bodyFile` (the out-file path
with `.body.md` for its extension). In the JSON it is one long string line,
which `Grep` reports as an omitted long line.

`reviewComments[]` carry `node_id` (the GraphQL id a `replyComments[]` entry's
`inReplyTo` needs) and `in_reply_to_id` (null on a thread's first comment, the
first comment's id on every reply). `issueComments[]` carry `id`.

Audit projection (reads a prior -OutFile result; no gh, no git):

      pwsh -NoProfile -File .claude/scripts/pr-context.ps1 -From .build/.agents/pr5503-context.json -AuditSummary [-NewBodiesOnly] [-OutFile <path>]

    With -OutFile the object goes to the file and stdout carries one summary line
    (before #5995 round 4 the flag was silently ignored here).

    One JSON object: { ok, action, pr, headSha, currentUser, ownPendingReviewId,
    idFloor, openOwnBodyItems[], auditScope, reviews[], replyOnlyReviews, threads[],
    otherReviewBodies[], issueCommentAuthors, ownIssueComments[] }.
      `reviews[]`  — { id, user, own, state, submittedAt, commitId, bodyChars,
                     findingIds[], threads }; a body-less review that opens no
                     thread only carries replies and is counted in replyOnlyReviews.
      `threads[]`  — every thread joined to its first comment: { threadId,
                     isResolved, resolvedBy, firstCommentId, nodeId, reviewId,
                     author, own, path, line, outdated, findingIds[], replies,
                     lastReplyBy, excerpt }.
      `otherReviewBodies[]` — other authors' non-empty bodies, the claims step 2b
                     audits: { ids[], user, state, commitId, body[] } (lines; badge
                     markup and HTML comments stripped; identical bodies merged).
      `omittedReviewBodies[]` — with -NewBodiesOnly, { id, user, submittedAt } of the
                     bodies submitted before your last submitted review, which are
                     then not in otherReviewBodies. For a later round whose earlier
                     rounds audited them. Empty without the switch, and when you have
                     no submitted review. A body edited after your review is omitted
                     too: the API gives no edit time. (#6677: 40 KB of old bodies.)
      `idFloor`    — next ID per severity from your own posted text (reviews, review
                     comments, issue comments) and other agentic reviewers' reviews
                     and line comments (body carries "Agentic review"). The branch's
                     gap ledger is not in the context JSON: fold
                     .claude/plans/<key>/gaps.md in separately.
      `openOwnBodyItems[]` — { id, reviewId, submittedAt, title }: your body-section
                     findings (`- [ ] **ID** — …`) still unchecked in the newest own
                     review that lists them. Brief them as already raised.
      `auditScope` — { otherOpenThreads, resolvedByOthers, otherReviewBodies }.

Diff-prep projection (reads a prior -OutFile result; no gh, and git only with
-OwnDeltaBase) — `/review-pr` step 5b's manifest and step 6's rubric path list from
`nameStatus`:

      pwsh -NoProfile -File .claude/scripts/pr-context.ps1 -From .build/.agents/pr5503-context.json -DiffPrep [-Companion <path>,<path>] [-OwnDeltaBase <ref>]

    -OwnDeltaBase scopes a stacked PR to its own delta: changed paths come from
    `git diff --name-only <ref> <headSha>` and the manifest's baseRef is <ref>, so the
    cached diffs and `_base/` bodies hold no parent hunks.

    Writes `.build/.agents/pr<n>-diff-prep.json` (files = changed paths + companions,
    writeDir `.build/.agents/pr<n>`, include base/diff/styleScan, plus content when
    a -Companion is given) and
    `.build/.agents/pr<n>-rubric-paths.txt` (changed paths only, one per line, the
    -PathsFile for review-rubric-modules.ps1). Does not touch the writeDir; clear it
    first per step 5b. Prints { ok, action, pr, changed, manifestFiles, manifest, rubricPaths }.

`reviewThreads[]` is the databaseId → thread.id map needed by `/verify-review`
step 7 and `/review-pr` step 2b (which thread-disposition action to take per
prior line/file comment based on thread state + resolver identity). Each entry
is `{ threadId, isResolved, resolvedBy, firstCommentId }`, matching the GraphQL
`reviewThreads.nodes[*]` shape. The query paginates the thread cursor to the
last page (heavily-reviewed PRs exceed 100 threads), so no open thread in the
tail is dropped. `resolvedBy` is the GitHub login of the user who resolved the
thread, or `null` when the thread is open.

Exit codes
----------
  0 = success
  1 = hard failure (invalid stdin, gh/git command failed, etc.). When `pr` is an
      issue number, the error says so and `next_action` lists the PRs referencing it.
      A gh read that fails on a transient error is tried three times first; the git
      fetch is not retried.
#>

param(
    [int]$Pr = 0,
    [string]$Owner,
    [string]$Repo,
    [string]$BaseRef,
    [switch]$NoFetch,
    [int]$LinkedConcurrency = 0,
    [string]$ManifestFile,
    [string]$OutFile,
    [string]$From,
    [switch]$AuditSummary,
    [switch]$NewBodiesOnly,
    [switch]$DiffPrep,
    [string[]]$Companion = @(),
    [string]$OwnDeltaBase
)

$global:ScriptBaseName = 'pr-context'
. "$PSScriptRoot/_shared.ps1"

# -File passes `-Companion a,b` as the single string "a,b" (#6110).
$Companion = @($Companion | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

# A -From file left by an earlier session reads as current: #6615 round 5 projected one that lacked the last own
# review. Compare its head with the local PR ref (no network) and warn on stderr, keeping stdout's JSON intact.
function Write-StaleContextWarning($Doc) {
    $n   = [int]$Doc.pr.number
    $ref = git rev-parse --verify --quiet "refs/remotes/origin/pr/$n" 2>$null
    if ($ref -and $Doc.headSha -and ([string]$ref).Trim() -ne [string]$Doc.headSha) {
        [Console]::Error.WriteLine("pr-context: WARNING -From file is for head $($Doc.headSha), origin/pr/$n is $(([string]$ref).Trim()). Reload with -Pr $n -OutFile <path> (stdout is not the file).")
    }
}

if ($NewBodiesOnly -and -not $AuditSummary) { Exit-WithError -Message '-NewBodiesOnly needs -AuditSummary' -NextAction 'pass -From <path> -AuditSummary -NewBodiesOnly' }

# Diff-prep projection: every multi-pass review rebuilt this manifest by hand from nameStatus (#5673).
if ($DiffPrep) {
    if (-not $From) { Exit-WithError -Message '-DiffPrep needs -From <context json>' -NextAction 'load once with -Pr <n> -OutFile <path>, then pass -From <path> -DiffPrep' }
    if ($AuditSummary) { Exit-WithError -Message '-DiffPrep and -AuditSummary are separate projections' -NextAction 'run them as two calls' }
    if (-not (Test-Path -LiteralPath $From)) { Exit-WithError -Message "-From file not found: $From" -NextAction 'run the load with -Pr <n> -OutFile <path> first' }
    $doc     = Get-Content -Raw -LiteralPath $From | ConvertFrom-Json
    Write-StaleContextWarning $doc
    $prNum   = [int]$doc.pr.number
    if ($prNum -le 0) { $prNum = [int]$doc.pr }
    if ($OwnDeltaBase) {
        $changed = @(git diff --name-only $OwnDeltaBase ([string]$doc.headSha) | Where-Object { $_ } | Sort-Object -Unique)
        if ($LASTEXITCODE -ne 0) { Exit-WithError -Message "git diff --name-only failed for -OwnDeltaBase $OwnDeltaBase" -NextAction 'fetch the parent PR head and pass the merge base with the PR head' }
    } else {
        $changed = @($doc.nameStatus | ForEach-Object { $_.path } | Where-Object { $_ } | Sort-Object -Unique)
    }
    $files   = @(@($changed) + @($Companion | Where-Object { $_ }) | Sort-Object -Unique)
    $dir         = '.build/.agents'
    $manifest    = "$dir/pr$prNum-diff-prep.json"
    $rubricPaths = "$dir/pr$prNum-rubric-paths.txt"
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $prep = [ordered]@{
        pr       = $prNum
        files    = $files
        writeDir = "$dir/pr$prNum"
        # an out-of-diff companion has no diff, so only content brings its body in
        include  = [ordered]@{ content = ($Companion.Count -gt 0); base = $true; diff = $true; styleScan = $true }
    }
    if ($OwnDeltaBase) { $prep['baseRef'] = $OwnDeltaBase }
    $prep | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $manifest -Encoding utf8NoBOM
    $changed | Set-Content -LiteralPath $rubricPaths -Encoding utf8NoBOM
    [ordered]@{ ok = $true; action = 'diff-prep'; pr = $prNum; changed = $changed.Count; manifestFiles = $files.Count; manifest = $manifest; rubricPaths = $rubricPaths } | ConvertTo-Json -Compress
    exit 0
}

# Audit projection: the prior-review picture /review-pr step 2b and /verify-review steps 2-3 start from, read from a
# saved -OutFile result with no network. The whole JSON is 100-300 KB, and on #5943 it took four hand-written
# projections to get this far.
if ($From -or $AuditSummary) {
    if (-not ($From -and $AuditSummary)) {
        Exit-WithError -Message '-From and -AuditSummary go together' -NextAction 'load once with -Pr <n> -OutFile <path>, then pass -From <path> -AuditSummary'
    }
    if (-not (Test-Path -LiteralPath $From)) { Exit-WithError -Message "-From file not found: $From" -NextAction 'run the load with -Pr <n> -OutFile <path> first' }
    $doc = Get-Content -Raw -LiteralPath $From | ConvertFrom-Json
    Write-StaleContextWarning $doc
    $me  = [string]$doc.currentUser

    $idRx = [regex]'\b(BLK|MAJ|MIN|SUG|NIT)(\d{3})\b'
    function Get-FindingIds([string]$Text) { @($idRx.Matches($Text) | ForEach-Object { $_.Value } | Select-Object -Unique) }
    function Get-Excerpt([string]$Text) { $t = ($Text -replace '\s+', ' ').Trim(); if ($t.Length -gt 200) { $t.Substring(0, 200) + '...' } else { $t } }
    function Format-When($v) {
        if ($v -is [datetime] -or $v -is [datetimeoffset]) { return $v.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
        return $v
    }
    function Get-Short([string]$Sha) { if ($Sha -and $Sha.Length -gt 10) { $Sha.Substring(0, 10) } else { $Sha } }

    $comments = @($doc.reviewComments)
    $byId = @{}
    foreach ($c in $comments) { $byId[[string]$c.id] = $c }

    $threads = foreach ($t in @($doc.reviewThreads)) {
        $first   = $byId[[string]$t.firstCommentId]
        $replies = @($comments | Where-Object { [string]$_.in_reply_to_id -eq [string]$t.firstCommentId } | Sort-Object { [datetime]$_.created_at })
        [ordered]@{
            threadId       = $t.threadId
            isResolved     = $t.isResolved
            resolvedBy     = $t.resolvedBy
            firstCommentId = $t.firstCommentId
            nodeId         = if ($first) { $first.node_id } else { $null }
            reviewId       = if ($first) { $first.pull_request_review_id } else { $null }
            author         = if ($first) { $first.user } else { $null }
            own            = [bool]($first -and $first.user -eq $me)
            path           = if ($first) { $first.path } else { $null }
            line           = if ($first) { if ($null -ne $first.line) { $first.line } else { $first.original_line } } else { $null }
            outdated       = [bool]($first -and $null -eq $first.line)
            findingIds     = @(if ($first) { Get-FindingIds $first.body })
            replies        = $replies.Count
            lastReplyBy    = if ($replies.Count -gt 0) { $replies[-1].user } else { $null }
            excerpt        = if ($first) { Get-Excerpt $first.body } else { $null }
        }
    }
    $threads = @($threads)

    # A review with no body that opens no thread only carries replies; it is counted, not listed.
    $replyOnly = 0
    $reviews = foreach ($r in @($doc.reviews)) {
        $opened = @($threads | Where-Object { $_.reviewId -eq $r.id }).Count
        if ($r.user -ne $me -and -not ([string]$r.body).Trim() -and $opened -eq 0) { $replyOnly++; continue }
        [ordered]@{
            id          = $r.id
            user        = $r.user
            own         = ($r.user -eq $me)
            state       = $r.state
            submittedAt = Format-When $r.submitted_at
            commitId    = Get-Short $r.commit_id
            bodyChars   = ([string]$r.body).Length
            findingIds  = @(Get-FindingIds $r.body)
            threads     = $opened
        }
    }
    $reviews = @($reviews)

    # Another author's review body is audited as a claim list, so it is returned whole; Copilot's <picture> badges
    # and HTML comments carry no claim and are most of its size. Identical bodies (a bot's "unable to review"
    # notice) collapse into one entry listing every review id. The body is an array of lines, so a result persisted
    # past the tool-output cap still pages with Read.
    $lastOwnReview = if ($NewBodiesOnly) {
        $doc.reviews | Where-Object { $_.user -eq $me -and $_.submitted_at } | ForEach-Object { [datetime]$_.submitted_at } | Sort-Object | Select-Object -Last 1
    }
    $omittedBodies = [System.Collections.Generic.List[object]]::new()
    $otherBodies   = [ordered]@{}
    foreach ($r in @($doc.reviews | Where-Object { $_.user -ne $me -and ([string]$_.body).Trim() })) {
        if ($lastOwnReview -and $r.submitted_at -and [datetime]$r.submitted_at -lt $lastOwnReview) {
            $omittedBodies.Add([ordered]@{ id = $r.id; user = $r.user; submittedAt = Format-When $r.submitted_at })
            continue
        }
        $body = [regex]::Replace([string]$r.body, '(?s)<picture>.*?</picture>|<!--.*?-->', '')
        $body = ($body -replace '(\r?\n){3,}', "`n`n").Trim()
        $key  = "$($r.user)`n$body"
        if ($otherBodies.Contains($key)) { $otherBodies[$key].ids += $r.id; continue }
        $otherBodies[$key] = [ordered]@{ ids = @($r.id); user = $r.user; state = $r.state; commitId = Get-Short $r.commit_id; body = @($body -split '\r?\n') }
    }
    $otherBodies = @($otherBodies.Values)

    # ID-continuation floor from posted text only (review-conventions.md): own review bodies, own review comments and
    # own issue comments, plus other agentic reviewers' reviews and their line comments (rule 5: they share the ID
    # space; #5673 had igor-tkachev's MAJ010/MAJ011 over an own-only floor of MAJ010). A follow-up review can omit the
    # disclaimer, so a review also counts when it or one of its line comments carries a bold finding ID. The branch's
    # gap ledger is not in the context JSON; fold it in separately.
    $boldIdRx   = '\*\*(?:(?:Blocker|Major|Minor|Suggestion|Nit) · )?(?:BLK|MAJ|MIN|SUG|NIT)\d{3}\*\*'
    $agenticIds = @($doc.reviews | Where-Object {
        $rid = $_.id
        $_.user -ne $me -and ([string]$_.body -match 'Agentic review' -or [string]$_.body -match $boldIdRx -or
            @($comments | Where-Object { $_.pull_request_review_id -eq $rid -and [string]$_.body -match $boldIdRx }).Count -gt 0)
    } | ForEach-Object { $_.id })
    $ownText = @()
    $ownText += @($doc.reviews | Where-Object { $_.user -eq $me -or $agenticIds -contains $_.id } | ForEach-Object { [string]$_.body })
    $ownText += @($comments | Where-Object { $_.user -eq $me -or $agenticIds -contains $_.pull_request_review_id } | ForEach-Object { [string]$_.body })
    $ownIssue = @($doc.issueComments | Where-Object { $_.user -eq $me })
    $ownText += @($ownIssue | ForEach-Object { [string]$_.body })

    # Own body-section findings still unchecked in the newest own review that lists them. A body item has no thread,
    # so nothing else surfaces it to a new round, which then re-files it under a new ID (#5673: NIT005 = NIT001).
    $bodyItemRx = [regex]'(?m)^\s*- \[( |x)\] (?:\*\*)?(BLK|MAJ|MIN|SUG|NIT)(\d{3})(?:\*\*)? *[—-] *(.*)$'
    $itemState  = [ordered]@{}
    foreach ($r in @($doc.reviews | Where-Object { $_.user -eq $me -and $_.submitted_at } | Sort-Object { [datetime]$_.submitted_at })) {
        foreach ($m in $bodyItemRx.Matches([string]$r.body)) {
            $id = $m.Groups[2].Value + $m.Groups[3].Value
            $itemState[$id] = [ordered]@{ id = $id; open = ($m.Groups[1].Value -eq ' '); reviewId = $r.id; submittedAt = Format-When $r.submitted_at; title = Get-Excerpt $m.Groups[4].Value }
        }
    }
    $openOwnBodyItems = @($itemState.Values | Where-Object { $_.open } | ForEach-Object { $_.Remove('open'); $_ })
    $floor = [ordered]@{}
    foreach ($sev in 'BLK', 'MAJ', 'MIN', 'SUG', 'NIT') {
        $max = 0
        foreach ($m in $idRx.Matches(($ownText -join "`n"))) { if ($m.Groups[1].Value -eq $sev) { $max = [Math]::Max($max, [int]$m.Groups[2].Value) } }
        $floor[$sev] = '{0}{1:000}' -f $sev, ($max + 1)
    }

    $authors = [ordered]@{}
    foreach ($g in (@($doc.issueComments) | Group-Object user | Sort-Object Count -Descending)) { $authors[$g.Name] = $g.Count }

    $pending = @($reviews | Where-Object { $_.own -and $_.state -eq 'PENDING' })

    Write-JsonOutput ([ordered]@{
        ok                 = $true
        action             = 'audit-summary'
        pr                 = $doc.pr.number
        headSha            = $doc.headSha
        currentUser        = $me
        ownPendingReviewId = if ($pending.Count -gt 0) { $pending[0].id } else { $null }
        idFloor            = $floor
        openOwnBodyItems   = $openOwnBodyItems
        auditScope         = [ordered]@{
            otherOpenThreads     = @($threads | Where-Object { -not $_.own -and -not $_.isResolved }).Count
            resolvedByOthers     = @($threads | Where-Object { $_.isResolved -and $_.resolvedBy -ne $me }).Count
            otherReviewBodies    = @($otherBodies).Count
        }
        reviews            = $reviews
        replyOnlyReviews   = $replyOnly
        threads            = $threads
        otherReviewBodies  = @($otherBodies)
        omittedReviewBodies = $omittedBodies.ToArray()
        issueCommentAuthors = $authors
        ownIssueComments   = @($ownIssue | ForEach-Object { [ordered]@{ id = $_.id; findingIds = @(Get-FindingIds $_.body); excerpt = Get-Excerpt $_.body } })
    }) -OutFile $OutFile -Summary ([ordered]@{
        action             = 'audit-summary'
        ownPendingReviewId = if ($pending.Count -gt 0) { $pending[0].id } else { $null }
        threads            = $threads.Count
        otherOpenThreads   = @($threads | Where-Object { -not $_.own -and -not $_.isResolved }).Count
        otherReviewBodies  = @($otherBodies).Count
        omittedReviewBodies = $omittedBodies.Count
    })
    return
}

$m = if ($Pr -gt 0) {
    [PSCustomObject]@{
        pr                = $Pr
        owner             = $Owner
        repo              = $Repo
        baseRef           = $BaseRef
        fetchHead         = -not $NoFetch.IsPresent
        linkedConcurrency = $LinkedConcurrency
        outFile           = $OutFile
    }
} else {
    Read-ManifestFromFileOrStdin -ManifestFile $ManifestFile
}

if (-not (Test-IsInteger $m.pr) -or [long]$m.pr -le 0) { Exit-WithError 'pr (positive integer) required' }
$pr = [int]$m.pr

# Accept `repo` in either bare form ("linq2db") or "owner/repo" form ("linq2db/linq2db").
# An explicit `owner` overrides the prefix when both are provided. Without this, a caller
# passing `repo: "linq2db/linq2db"` silently produced `repoFull = "linq2db/linq2db/linq2db"`,
# and gh emitted a misleading "error connecting to linq2db" against the malformed argument.
$rawRepo = if ($m.repo) { [string]$m.repo } else { '' }
if ($rawRepo -and $rawRepo.Contains('/')) {
    $segments = $rawRepo -split '/'
    if ($segments.Count -ne 2 -or -not $segments[0] -or -not $segments[1]) {
        Exit-WithError "repo must be a bare repo name (e.g. 'linq2db') or 'owner/repo' (got '$rawRepo')"
    }
    $owner = if ($m.owner) { [string]$m.owner } else { $segments[0] }
    $repo  = $segments[1]
} else {
    $owner = if ($m.owner) { [string]$m.owner } else { 'linq2db' }
    $repo  = if ($rawRepo)  { $rawRepo }              else { 'linq2db' }
}
$repoFull = "$owner/$repo"
$baseRef = if ($m.baseRef) { [string]$m.baseRef } else { 'origin/master' }
$headRef = "origin/pr/$pr"
$fetchHead = ($null -eq $m.fetchHead) -or ([bool]$m.fetchHead)
$linkedConcurrency = if ((Test-IsInteger $m.linkedConcurrency) -and [long]$m.linkedConcurrency -gt 0) { [int]$m.linkedConcurrency } else { 6 }
$outFile = if ($OutFile) { $OutFile } elseif ($m.outFile) { [string]$m.outFile } else { $null }

# Everything except the git work that depends on the fetch can run in parallel.
# Fire them all as thread jobs, including the fetch itself.

$root = $PSScriptRoot

$jobs = @{}

# Keep the base ref fresh alongside the PR-head fetch. Without a base refresh, a
# stale `origin/master` produces a wrong baseRef...headRef diff (inflated file
# list, wrong hunks), and the caller ends up re-running after a manual fetch.
#
# Both refspecs go through a single `git fetch` invocation so we don't contend
# on `.git/*.lock` with a second concurrent fetch against the same repo.
#
# The PR-head refspec is force-prefixed (`+`). A force-pushed PR head - rebase,
# amend, squash - is not a fast-forward of a cached `origin/pr/<n>`, so without
# the `+` git rejects that refspec and the whole fetch fails, taking the script
# down with it (exit 1, empty output). Nothing needs this ref append-only: it is
# a review cache that should always track the PR's current head.
$baseBranch = if ($baseRef -match '^origin/(.+)$') { $Matches[1] } else { $null }
$fetchArgs = @('fetch', 'origin')
if ($fetchHead)                 { $fetchArgs += "+refs/pull/$pr/head:refs/remotes/origin/pr/$pr" }
if ($fetchHead -and $baseBranch) { $fetchArgs += $baseBranch }
$jobs.fetch = if ($fetchArgs.Count -gt 2) {
    Start-ThreadJob -ScriptBlock {
        . "$using:root/_shared.ps1"
        Invoke-Git $using:fetchArgs
    }
} else { $null }

$jobs.prMeta = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    Invoke-GhRead -Json @(
        'pr','view',"$using:pr",
        '--repo',$using:repoFull,
        '--json','number,title,body,baseRefName,headRefName,headRefOid,milestone,labels,state,isDraft,url,mergeable,additions,deletions,changedFiles,author,createdAt,mergedAt,closedAt'
    )
}
$jobs.reviews = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    Invoke-GhRead -Json @('api',"repos/$using:repoFull/pulls/$using:pr/reviews",'--paginate')
}
$jobs.reviewComments = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    Invoke-GhRead -Json @('api',"repos/$using:repoFull/pulls/$using:pr/comments",'--paginate')
}
$jobs.issueComments = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    Invoke-GhRead -Json @('api',"repos/$using:repoFull/issues/$using:pr/comments",'--paginate')
}
$jobs.user = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    Invoke-GhRead @('api','user','--jq','.login')
}
$jobs.closingIssues = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    # Pass owner/repo as GraphQL variables rather than splicing them into the
    # query string — defends against any future non-default owner/repo value
    # containing quotes or backslashes.
    $query = 'query($o:String!,$r:String!,$n:Int!){ repository(owner:$o,name:$r){ pullRequest(number:$n){ closingIssuesReferences(first:20){ nodes{ number } } } } }'
    Invoke-GhRead -Json @('api','graphql','-F',"o=$using:owner",'-F',"r=$using:repo",'-F',"n=$using:pr",'-f',"query=$query")
}
$jobs.reviewThreads = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    # databaseId → thread.id map. `/verify-review` step 7 decides per-thread
    # resolve actions against `isResolved`; pairing it with the first comment's
    # databaseId lets the caller go REST comment_id → GraphQL thread_id in one
    # lookup. MUST paginate: heavily-reviewed PRs exceed 100 threads (#5468 had
    # 120+), and a single first:100 page silently drops the tail — where the
    # still-open threads frequently are. Loop the cursor to the last page.
    $query = 'query($o:String!,$r:String!,$n:Int!,$after:String){ repository(owner:$o,name:$r){ pullRequest(number:$n){ reviewThreads(first:100, after:$after){ pageInfo{ hasNextPage endCursor } nodes{ id isResolved resolvedBy{ login } comments(first:1){ nodes{ databaseId } } } } } } }'
    $all   = @()
    $after = $null
    for ($page = 0; $page -lt 200; $page++) {
        $args = @('api','graphql','-F',"o=$using:owner",'-F',"r=$using:repo",'-F',"n=$using:pr",'-f',"query=$query")
        if ($after) { $args += @('-f',"after=$after") }
        $res = Invoke-GhRead -Json $args
        if (-not $res.ok) { return $res }
        $threads = $res.data.data.repository.pullRequest.reviewThreads
        if ($threads.nodes) { $all += $threads.nodes }
        if (-not $threads.pageInfo.hasNextPage) { break }
        $after = [string]$threads.pageInfo.endCursor
    }
    [pscustomobject]@{ ok = $true; data = $all; error = $null }
}

$fetchRes         = if ($jobs.fetch) { Receive-Job $jobs.fetch -Wait; Remove-Job $jobs.fetch } else { [pscustomobject]@{ ok = $true; stdout = '' } }
$prMetaRes        = Receive-Job $jobs.prMeta -Wait;        Remove-Job $jobs.prMeta
$reviewsRes       = Receive-Job $jobs.reviews -Wait;       Remove-Job $jobs.reviews
$reviewCommentsRes= Receive-Job $jobs.reviewComments -Wait;Remove-Job $jobs.reviewComments
$issueCommentsRes = Receive-Job $jobs.issueComments -Wait; Remove-Job $jobs.issueComments
$userRes          = Receive-Job $jobs.user -Wait;          Remove-Job $jobs.user
$closingRes       = Receive-Job $jobs.closingIssues -Wait; Remove-Job $jobs.closingIssues
$reviewThreadsRes = Receive-Job $jobs.reviewThreads -Wait; Remove-Job $jobs.reviewThreads

# An issue number is the commonest wrong input (`/review-pr #<issue>` reads like a PR
# reference), and it surfaces as a bare `couldn't find remote ref refs/pull/<n>/head`.
# When the PR lookup failed, check whether <n> is an issue and name the PRs that reference it.
if (-not $prMetaRes.ok) {
    $query = 'query($o:String!,$r:String!,$n:Int!){ repository(owner:$o,name:$r){ issueOrPullRequest(number:$n){ __typename ... on Issue { timelineItems(first:50, itemTypes:[CROSS_REFERENCED_EVENT, CONNECTED_EVENT]){ nodes{ ... on CrossReferencedEvent { source { ... on PullRequest { number state headRefName } } } ... on ConnectedEvent { subject { ... on PullRequest { number state headRefName } } } } } } } } }'
    $kindRes = Invoke-GhRead -Json @('api','graphql','-F',"o=$owner",'-F',"r=$repo",'-F',"n=$pr",'-f',"query=$query")
    $item    = if ($kindRes.ok) { $kindRes.data.data.repository.issueOrPullRequest } else { $null }
    if ($item -and $item.__typename -eq 'Issue') {
        $linkedPrs = @($item.timelineItems.nodes |
            ForEach-Object { if ($_.source.number) { $_.source } elseif ($_.subject.number) { $_.subject } } |
            Sort-Object -Property number -Unique)
        $list = ($linkedPrs | ForEach-Object { "#$($_.number) ($($_.state), $($_.headRefName))" }) -join ', '
        $hint = if ($linkedPrs.Count) { "re-run with -Pr set to one of: $list" } else { "no pull request references #$pr" }
        Exit-WithError -Message "#$pr in $repoFull is an issue, not a pull request" -NextAction $hint
    }
}

if (-not $fetchRes.ok)          { Exit-WithError "git fetch failed: $($fetchRes.error)" }
if (-not $prMetaRes.ok)         { Exit-WithError "gh pr view ($repoFull#$pr) failed: $($prMetaRes.error)" }
if (-not $reviewsRes.ok)        { Exit-WithError "gh pulls/reviews ($repoFull#$pr) failed: $($reviewsRes.error)" }
if (-not $reviewCommentsRes.ok) { Exit-WithError "gh pulls/comments ($repoFull#$pr) failed: $($reviewCommentsRes.error)" }
if (-not $issueCommentsRes.ok)  { Exit-WithError "gh issues/comments ($repoFull#$pr) failed: $($issueCommentsRes.error)" }
if (-not $userRes.ok)           { Exit-WithError "gh api user failed: $($userRes.error)" }
if (-not $closingRes.ok)        { Exit-WithError "closing-issues GraphQL ($repoFull#$pr) failed: $($closingRes.error)" }
if (-not $reviewThreadsRes.ok)  { Exit-WithError "review-threads GraphQL ($repoFull#$pr) failed: $($reviewThreadsRes.error)" }

$prMeta = $prMetaRes.data
$reviewsRaw = @($reviewsRes.data)
$reviewCommentsRaw = @($reviewCommentsRes.data)
$issueCommentsRaw = @($issueCommentsRes.data)
$currentUser = $userRes.stdout.Trim()

$closingIssues = @()
$nodes = $closingRes.data.data.repository.pullRequest.closingIssuesReferences.nodes
if ($nodes) {
    foreach ($n in $nodes) {
        if (Test-IsInteger $n.number) { $closingIssues += [int]$n.number }
    }
}

$reviewThreads = @()
$threadNodes = $reviewThreadsRes.data
if ($threadNodes) {
    foreach ($t in $threadNodes) {
        $firstId = $null
        if ($t.comments -and $t.comments.nodes -and $t.comments.nodes.Count -gt 0) {
            $firstId = $t.comments.nodes[0].databaseId
        }
        $resolvedBy = if ($t.resolvedBy -and $t.resolvedBy.login) { [string]$t.resolvedBy.login } else { $null }
        $reviewThreads += [pscustomobject]@{
            threadId       = [string]$t.id
            isResolved     = [bool]$t.isResolved
            resolvedBy     = $resolvedBy
            firstCommentId = $firstId
        }
    }
}

# Git queries that depend on the fetch completing.
$gitJobs = @{}
$gitJobs.stat = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    Invoke-Git @('diff','--stat',"$using:baseRef...$using:headRef")
}
$gitJobs.nameStatus = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    Invoke-Git @('diff','--name-status',"$using:baseRef...$using:headRef")
}
$gitJobs.log = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    Invoke-Git @('log','--no-merges','--format=%H%x1f%ai%x1f%an%x1f%s',"$using:baseRef..$using:headRef")
}
$gitJobs.logBody = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    Invoke-Git @('log','--no-merges','--format=%H%x1e%B%x1d',"$using:baseRef..$using:headRef")
}
$gitJobs.headSha = Start-ThreadJob -ScriptBlock {
    . "$using:root/_shared.ps1"
    Invoke-Git @('rev-parse',$using:headRef)
}

$statRes       = Receive-Job $gitJobs.stat -Wait;       Remove-Job $gitJobs.stat
$nameStatusRes = Receive-Job $gitJobs.nameStatus -Wait; Remove-Job $gitJobs.nameStatus
$logRes        = Receive-Job $gitJobs.log -Wait;        Remove-Job $gitJobs.log
$logBodyRes    = Receive-Job $gitJobs.logBody -Wait;    Remove-Job $gitJobs.logBody
$headShaRes    = Receive-Job $gitJobs.headSha -Wait;    Remove-Job $gitJobs.headSha

if (-not $statRes.ok)       { Exit-WithError "git diff --stat failed: $($statRes.error)" }
if (-not $nameStatusRes.ok) { Exit-WithError "git diff --name-status failed: $($nameStatusRes.error)" }
if (-not $logRes.ok)        { Exit-WithError "git log failed: $($logRes.error)" }
if (-not $logBodyRes.ok)    { Exit-WithError "git log (bodies) failed: $($logBodyRes.error)" }
if (-not $headShaRes.ok)    { Exit-WithError "git rev-parse $headRef failed: $($headShaRes.error)" }

$diffStat = $statRes.stdout.TrimEnd()

$nameStatus = @()
foreach ($line in ($nameStatusRes.stdout -split "`n")) {
    if (-not $line) { continue }
    $parts = $line -split "`t"
    $status = $parts[0]
    if ($status.StartsWith('R') -or $status.StartsWith('C')) {
        $nameStatus += [pscustomobject]@{ status = $status; oldPath = $parts[1]; path = $parts[2] }
    } else {
        $nameStatus += [pscustomobject]@{ status = $status; path = $parts[1] }
    }
}

$commits = @()
foreach ($line in ($logRes.stdout -split "`n")) {
    if (-not $line) { continue }
    $fields = $line -split [char]0x1f
    $commits += [pscustomobject]@{
        sha     = $fields[0]
        date    = $fields[1]
        author  = $fields[2]
        subject = if ($fields.Length -gt 3) { $fields[3] } else { '' }
        body    = ''
    }
}

# `$logBodyRes.stdout` is a sequence of `<sha>\x1e<body>\x1d` records.
$bodyMap = @{}
foreach ($entry in ($logBodyRes.stdout -split [char]0x1d)) {
    $e = $entry.Trim()
    if (-not $e) { continue }
    $sepIdx = $e.IndexOf([char]0x1e)
    if ($sepIdx -lt 0) { continue }
    $bodyMap[$e.Substring(0, $sepIdx)] = $e.Substring($sepIdx + 1)
}
foreach ($c in $commits) {
    if ($bodyMap.ContainsKey($c.sha)) { $c.body = $bodyMap[$c.sha] } else { $c.body = $c.subject }
}

$headSha = $headShaRes.stdout.Trim()

# Regex-scan for referenced issues/PRs (one level deep).
$textBlobs = @()
$textBlobs += [string]($prMeta.body)
foreach ($c in $commits) { $textBlobs += [string]($c.body) }
foreach ($c in $issueCommentsRaw) { $textBlobs += [string]($c.body) }
foreach ($r in $reviewsRaw) { $textBlobs += [string]($r.body) }
foreach ($c in $reviewCommentsRaw) { $textBlobs += [string]($c.body) }

$refRegex = [regex]'(?i)(?:linq2db/linq2db)?#(\d+)|https?://github\.com/linq2db/linq2db/(?:issues|pull)/(\d+)'
$refsFound = [System.Collections.Generic.HashSet[int]]::new()
foreach ($blob in $textBlobs) {
    if (-not $blob) { continue }
    foreach ($match in $refRegex.Matches($blob)) {
        $val = if ($match.Groups[1].Success) { $match.Groups[1].Value } else { $match.Groups[2].Value }
        $n = 0
        if ([int]::TryParse($val, [ref]$n)) { [void]$refsFound.Add($n) }
    }
}
foreach ($n in $closingIssues) { [void]$refsFound.Add($n) }
[void]$refsFound.Remove($pr)
$linkedRefs = @($refsFound | Sort-Object)

# Fan-out linked issue fetches.
$linkedIssues = @()
if ($linkedRefs.Count -gt 0) {
    $linkedIssues = $linkedRefs | ForEach-Object -ThrottleLimit $linkedConcurrency -Parallel {
        . "$using:root/_shared.ps1"
        $num = $_
        $rf = $using:repoFull
        # Across linkedRefs we are already parallel; within a single issue the
        # two gh calls run sequentially — nested `$using:` into a child
        # Start-ThreadJob is not supported.
        $issueRes    = Invoke-GhRead -Json @('api',"repos/$rf/issues/$num")
        $commentsRes = Invoke-GhRead -Json @('api',"repos/$rf/issues/$num/comments",'--paginate')

        if (-not $issueRes.ok) {
            return [pscustomobject]@{ number = $num; error = $issueRes.error }
        }
        $iss = $issueRes.data
        $labels = @()
        if ($iss.labels) {
            foreach ($l in $iss.labels) {
                if ($l -is [string]) { $labels += $l } elseif ($l.name) { $labels += $l.name }
            }
        }
        $comments = @()
        if ($commentsRes.ok -and $commentsRes.data) {
            foreach ($c in $commentsRes.data) {
                $comments += [pscustomobject]@{
                    user = $c.user.login
                    created_at = $c.created_at
                    body = [string]$c.body
                }
            }
        }
        [pscustomobject]@{
            number = $num
            title  = [string]$iss.title
            body   = [string]$iss.body
            state  = [string]$iss.state
            labels = $labels
            milestone = if ($iss.milestone) { $iss.milestone.title } else { $null }
            isPullRequest = [bool]($iss.pull_request)
            comments = $comments
            error = if ($commentsRes.ok) { $null } else { "comments: $($commentsRes.error)" }
        }
    }
}

$reviews = foreach ($r in $reviewsRaw) {
    [pscustomobject]@{
        id = $r.id
        node_id = $r.node_id
        user = $r.user.login
        state = $r.state
        submitted_at = $r.submitted_at
        commit_id = $r.commit_id
        body = [string]$r.body
    }
}

$reviewComments = foreach ($c in $reviewCommentsRaw) {
    [pscustomobject]@{
        id = $c.id
        node_id = $c.node_id
        in_reply_to_id = $c.in_reply_to_id
        created_at = $c.created_at
        user = $c.user.login
        path = $c.path
        line = $c.line
        original_line = $c.original_line
        side = $c.side
        position = $c.position
        commit_id = $c.commit_id
        pull_request_review_id = $c.pull_request_review_id
        subject_type = if ($c.subject_type) { $c.subject_type } else { 'line' }
        body = [string]$c.body
    }
}

$issueComments = foreach ($c in $issueCommentsRaw) {
    [pscustomobject]@{
        id = $c.id
        user = $c.user.login
        created_at = $c.created_at
        body = [string]$c.body
    }
}

$bodyFile = $null
if ($outFile) {
    $bodyFile = [System.IO.Path]::ChangeExtension($outFile, '.body.md')
    [System.IO.File]::WriteAllText([System.IO.Path]::GetFullPath($bodyFile), [string]$prMeta.body, [System.Text.UTF8Encoding]::new($false))
}

Write-JsonOutput ([pscustomobject]@{
    pr = $prMeta
    currentUser = $currentUser
    reviews = @($reviews)
    reviewComments = @($reviewComments)
    issueComments = @($issueComments)
    reviewThreads = @($reviewThreads)
    closingIssues = @($closingIssues)
    linkedRefs = @($linkedRefs)
    linkedIssues = @($linkedIssues)
    diffStat = $diffStat
    nameStatus = @($nameStatus)
    commits = @($commits)
    baseRef = $baseRef
    headRef = $headRef
    headSha = $headSha
}) -OutFile $outFile -Summary ([ordered]@{
    headSha        = $headSha
    bodyFile       = $bodyFile
    reviews        = @($reviews).Count
    reviewComments = @($reviewComments).Count
    reviewThreads  = @($reviewThreads).Count
    issueComments  = @($issueComments).Count
    changedFiles   = @($nameStatus).Count
    commits        = @($commits).Count
})
