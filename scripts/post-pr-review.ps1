#!/usr/bin/env pwsh
<#
Post a PENDING pull request review on linq2db/linq2db in one go.

Why this wrapper exists
-----------------------
`gh api --method POST repos/.../pulls/<n>/reviews` creates the review and its
line-level comments in a single call, but it cannot carry **file-level**
comments (DraftPullRequestReviewComment schema lacks subject_type, 422) and
it cannot carry **replies to existing threads** (no in_reply_to_id in the
comments[] schema). File-level comments must be attached after creation via
the GraphQL `addPullRequestReviewThread` mutation; reply-to-thread comments
attached to a pending review go through `addPullRequestReviewComment`
scoped by `pullRequestReviewId` + `inReplyTo`. That means a review with K
file-level findings and R reply follow-ups needs 1 + K + R separate
gh invocations, each of which re-triggers the permission prompt if the
exact command isn't allowlisted.

This script does all of that in one pwsh process:
  1. Read the review manifest (body, line / file / reply comments).
  2. POST the pending review (line comments inside, no `event` field).
  3. Attach each file-level finding via GraphQL, in parallel.
  4. Attach each thread reply via GraphQL (scoped to the pending review), in parallel.
  5. Emit a single JSON result to stdout.

Single permission rule suffices:
  Bash(pwsh -NoProfile -File .claude/scripts/post-pr-review.ps1 *)

Two ways to supply the manifest
-------------------------------
  (1) `-ManifestScript <path>` — a PowerShell script that returns a hashtable
      (or pscustomobject) with the fields below. This is the preferred path
      for `/review-pr` and `/verify-review`: the caller writes one `.ps1`
      with here-string comment bodies (no JSON escaping), and the wrapper
      dot-sources it. Compared to the old "one .md file per comment +
      bodyFile refs" pattern, this collapses 1+N+M file writes down to 1
      manifest-script file for a review of N line + M file/reply comments.
  (2) JSON on stdin — legacy path, still accepted. Useful for shell
      heredocs or when the manifest is already serialised.

Manifest schema
---------------
{
  "pr":       5414,                          // required, int
  "commitId": "24bb14ee9d...",               // required, full PR head SHA
  "owner":    "linq2db",                     // optional, default "linq2db"
  "repo":     "linq2db",                     // optional, default "linq2db"
  "body":     "…review body markdown…",      // required — or bodyFile instead
  "bodyFile": ".build/.agents/review-5414.md",
  "lineComments": [
    { "path": "Source/...cs", "line": 42, "side": "RIGHT", "startLine": 40, "startSide": "RIGHT", "body": "…" }
  ],
  "fileComments": [
    { "path": "...", "body": "…" }
  ],
  "replyComments": [
    // inReplyTo must be the GraphQL node ID of the existing review comment
    // (e.g. PRRC_kwDOxxx...). The REST /pulls/<n>/comments endpoint returns
    // it as `node_id`. Replies are scoped to the new pending review so they
    // stay hidden until the user submits the draft.
    { "inReplyTo": "PRRC_kwDO...", "body": "…" }
  ],
  "appendToReview": "PRR_kwDO...",            // optional — add fileComments[] / replyComments[] to this
                                              // existing PENDING review instead of creating one; no body,
                                              // no lineComments[] (a body edit submits the review)
  "concurrency": 5,
  "verify":     true,                         // optional, default false
  "allowStaleCommit": false                   // optional — post although commitId is not the PR's current head
}

`commitId` must be the PR's current head. Anchors are validated against the
current diff, so a stale commitId stops the run before anything is written
unless `allowStaleCommit` is set.

`-CheckOnly` reads the manifest, runs every check up to the first write (head,
review body, line and file comments) and stops: nothing is posted, and stdout carries
{ ok, checkOnly, pr, commitId, lineComments, fileComments, replyComments } with
the counts. Run it before any other write of the same round. (#6430: five
threads were resolved before a bad anchor stopped the review.)

When `verify` is true, after posting the script fetches the stored review
body and line comments back from GitHub and byte-compares each against
what was sent. Mismatches surface in the output's `verify` block and
trigger exit code 2. Useful for catching encoding round-trips that
silently corrupt non-ASCII content (e.g. the stdin-UTF-8 bug that posted
`ΓÇö` instead of `—`). File-level comments and thread replies are checked
on every run from the body each GraphQL mutation echoes back: a mismatch
sets that entry's `ok` / `bodyOk` to false and exits 2.

A read-back that fails is not a mismatch. It is retried while the error is
transient; when it still fails, the entry gets `ok: null`, `unchecked: true`
and the error, `verify.ok` is null, and the script exits 3. The review exists:
read it again, don't post it again. (#5900: a TLS timeout looked like a
mismatch.)

Output (stdout, single JSON object): { reviewId, nodeId, url, lineComments[],
fileThreads[], replyComments[], verify? }.

Exit codes
----------
  0 = review created; every file thread + reply attached; verify (if requested) clean
      (with -CheckOnly: the checks passed, nothing was posted)
  1 = hard failure (review creation failed, bad input, gh missing, etc.)
  2 = review created but >=1 file thread / reply attach failed, or verify found a mismatch
  3 = review created and everything attached, but verify could not read all of it back; no mismatch found
#>

param([string]$ManifestScript, [string]$ManifestFile, [switch]$CheckOnly)

$global:ScriptBaseName = 'post-pr-review'
. "$PSScriptRoot/_shared.ps1"

function Read-Manifest {
    param([string]$ManifestScript, [string]$ManifestFile)
    if ($ManifestScript) {
        if (-not (Test-Path -LiteralPath $ManifestScript)) {
            Exit-WithError "ManifestScript not found: $ManifestScript"
        }
        try {
            $obj = & $ManifestScript
        } catch {
            Exit-WithError "ManifestScript execution failed: $($_.Exception.Message)"
        }
        # `&` on a .ps1 may emit multiple objects when the script has extra
        # statements; take the last one, which is the manifest hashtable.
        if ($obj -is [array]) { $obj = $obj[-1] }
        if ($obj -is [hashtable]) { $obj = [pscustomobject]$obj }
        if (-not ($obj -is [pscustomobject])) {
            Exit-WithError "ManifestScript must return a hashtable or pscustomobject; got $($obj.GetType().FullName)"
        }
        return $obj
    }
    return Read-ManifestFromFileOrStdin -ManifestFile $ManifestFile
}

function Resolve-Body {
    param($Item, [string]$Label)
    if ($Item.body -is [string] -and $Item.body.Length -gt 0) { return $Item.body }
    if ($Item.bodyFile -is [string] -and $Item.bodyFile.Length -gt 0) {
        try {
            return (Get-Content -Raw -Encoding utf8 -LiteralPath $Item.bodyFile)
        } catch {
            Exit-WithError "${Label}: failed to read bodyFile=$($Item.bodyFile): $($_.Exception.Message)"
        }
    }
    Exit-WithError "${Label}: missing body (provide either `"body`" or `"bodyFile`")"
}

$m = Read-Manifest -ManifestScript $ManifestScript -ManifestFile $ManifestFile

if (-not (Test-IsInteger $m.pr) -or [long]$m.pr -le 0) { Exit-WithError 'pr (integer) required' }
$pr = [int]$m.pr
$commitId = $m.commitId
if (-not ($commitId -is [string]) -or $commitId.Length -lt 7) { Exit-WithError 'commitId (string) required' }

$owner = if ($m.owner) { [string]$m.owner } else { 'linq2db' }
$repo  = if ($m.repo)  { [string]$m.repo }  else { 'linq2db' }
$concurrency = if ((Test-IsInteger $m.concurrency) -and [long]$m.concurrency -gt 0) { [int]$m.concurrency } else { 5 }

# Anchors are validated against the PR's current diff below, while the review is created on commitId: a head that
# moved since the manifest was written validates one set of lines and posts on another. Stop before any write.
$prInfo = Invoke-GhJson -ArgumentList @('api', "repos/$owner/$repo/pulls/$pr")
if (-not $prInfo.ok) { Exit-WithError "failed to read the PR head: $($prInfo.error)" }
$headSha = [string]$prInfo.data.head.sha
if (-not $headSha.StartsWith($commitId, [System.StringComparison]::OrdinalIgnoreCase) -and -not $m.allowStaleCommit) {
    Exit-WithError "commitId $commitId is not the PR head $headSha - nothing was posted. Re-check the findings against the new head and re-anchor them, or set allowStaleCommit = `$true to post on the older commit."
}

$appendTo = if ($m.appendToReview -is [string]) { [string]$m.appendToReview } else { '' }

$lineComments = @()
if ($m.lineComments) { $lineComments = @($m.lineComments) }
$fileComments = @()
if ($m.fileComments) { $fileComments = @($m.fileComments) }
$replyComments = @()
if ($m.replyComments) { $replyComments = @($m.replyComments) }

if ($appendTo) {
    # A pending review's body cannot change without submitting it (PUT submits), and REST cannot add a line
    # comment to an existing review, so append mode carries file threads and thread replies only.
    if ($m.body -or $m.bodyFile) { Exit-WithError 'appendToReview: the pending body cannot change without submitting the review - drop body/bodyFile, and put the addition in a fileComments[] entry whose first line says what it replaces' }
    if ($lineComments.Count -gt 0) { Exit-WithError 'appendToReview: lineComments[] cannot be added to an existing review - use replyComments[] on a thread or fileComments[]' }
    if ($fileComments.Count + $replyComments.Count -eq 0) { Exit-WithError 'appendToReview: nothing to append - supply fileComments[] or replyComments[]' }
    $reviewQuery = 'query($id:ID!){ node(id:$id){ ... on PullRequestReview { state databaseId url } } }'
    $rq = Invoke-GhJson @('api','graphql','-f',"query=$reviewQuery",'-F',"id=$appendTo")
    if (-not $rq.ok) { Exit-WithError "appendToReview: cannot read review $appendTo - $($rq.error)" }
    $existing = $rq.data.data.node
    if (-not $existing -or $existing.state -ne 'PENDING') { Exit-WithError "appendToReview: review $appendTo is not PENDING (state: $($existing.state)) - nothing was posted" }
    $body = $null
} else {
    $body = Resolve-Body -Item $m -Label 'review body'
}

# Build the REST payload. Line comments go inside; file comments attach via GraphQL after.
$comments = @()
for ($i = 0; $i -lt $lineComments.Count; $i++) {
    $lc = $lineComments[$i]
    if (-not ($lc.path -is [string])) { Exit-WithError "lineComments[$i]: missing path" }
    if (-not (Test-IsInteger $lc.line)) { Exit-WithError "lineComments[$i]: missing line (integer)" }
    $b = Resolve-Body -Item $lc -Label "lineComments[$i]"
    $side = if ($lc.side) { [string]$lc.side } else { 'RIGHT' }
    $c = [ordered]@{
        path = [string]$lc.path
        line = [int]$lc.line
        side = $side
        body = $b
    }
    if (Test-IsInteger $lc.startLine) {
        $c.start_line = [int]$lc.startLine
        $c.start_side = if ($lc.startSide) { [string]$lc.startSide } else { $side }
    }
    $comments += [pscustomobject]$c
}

# --- Anchor pre-validation -------------------------------------------------
# The REST review-create is ATOMIC: one lineComments[] entry whose line falls
# outside a GitHub-visible diff hunk rejects the WHOLE review with HTTP 422
# "Line could not be resolved", losing every other comment in the batch. Local
# `git diff` is not a safe proxy — GitHub's rename-aware PR diff exposes fewer
# lines than a local full-add rendering of a renamed file. So resolve the real
# hunk ranges from the API and fail fast, naming the offenders, before any write.
#
# File comments attach after the review exists, and GitHub answers one on a file outside the diff with a null thread.
if ($comments.Count + $fileComments.Count -gt 0) {
    $prFiles = @()
    $page = 1
    while ($true) {
        $fr = Invoke-GhJson -ArgumentList @('api', "repos/$owner/$repo/pulls/$pr/files?per_page=100&page=$page")
        if (-not $fr.ok) { Exit-WithError "failed to fetch PR files for anchor validation: $($fr.error)" }
        $batch = @($fr.data)
        $prFiles += $batch
        if ($batch.Count -lt 100) { break }
        $page++
        if ($page -gt 30) { break }
    }

    $rangesByPath = @{}
    $noPatch      = @{}
    foreach ($f in $prFiles) {
        $ranges = @()
        # GitHub omits `patch` for a file whose diff is too large; such a file takes no line comment.
        if (-not $f.patch -and $f.changes -gt 0) { $noPatch[[string]$f.filename] = $true }
        if ($f.patch) {
            foreach ($mm in [regex]::Matches([string]$f.patch, '@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@')) {
                $from = [int]$mm.Groups[1].Value
                $len  = if ($mm.Groups[2].Success) { [int]$mm.Groups[2].Value } else { 1 }
                # Parenthesise the end expression: PowerShell's comma binds tighter than `+`,
                # so `@($from, $from + $len - 1)` would parse as `($from, $from) + $len - 1`.
                if ($len -gt 0) { $ranges += ,@($from, ($from + $len - 1)) }
            }
        }
        $rangesByPath[[string]$f.filename] = $ranges
    }

    $anchorErrors = @()
    for ($i = 0; $i -lt $comments.Count; $i++) {
        $c = $comments[$i]
        if (-not $rangesByPath.ContainsKey($c.path)) {
            $anchorErrors += "lineComments[$i] ($($c.path):$($c.line)): path is not in the PR diff — route this finding to the review body"
            continue
        }
        if ($noPatch.ContainsKey($c.path)) {
            $anchorErrors += "lineComments[$i] ($($c.path):$($c.line)): GitHub omitted this file's patch (diff too large), so it takes no line comment — route this finding to fileComments[] and cite the line in its body"
            continue
        }
        $ranges = $rangesByPath[$c.path]
        foreach ($probe in @(
            @{ label = 'line';       value = $c.line },
            @{ label = 'start_line'; value = $(if ($c.PSObject.Properties['start_line']) { $c.start_line } else { $null }) }
        )) {
            if ($null -eq $probe.value) { continue }
            $hit = $false
            foreach ($r in $ranges) { if ($probe.value -ge $r[0] -and $probe.value -le $r[1]) { $hit = $true; break } }
            if (-not $hit) {
                $shown = ($ranges | ForEach-Object { "$($_[0])-$($_[1])" }) -join ', '
                if (-not $shown) { $shown = '(no hunks)' }
                $anchorErrors += "lineComments[$i] ($($c.path)): $($probe.label) $($probe.value) is outside the PR's diff hunks [$shown]"
            }
        }
    }

    for ($i = 0; $i -lt $fileComments.Count; $i++) {
        $fc = $fileComments[$i]
        if (-not ($fc.path -is [string])) {
            $anchorErrors += "fileComments[$i]: missing path"
            continue
        }
        $null = Resolve-Body -Item $fc -Label "fileComments[$i]"
        # GitHub lists at most 3000 files, so a path missing from a list that long proves nothing.
        if ($prFiles.Count -lt 3000 -and -not $rangesByPath.ContainsKey([string]$fc.path)) {
            $anchorErrors += "fileComments[$i] ($($fc.path)): path is not in the PR diff — route this finding to the review body"
        }
    }

    if ($anchorErrors.Count -gt 0) {
        Exit-WithError ("anchor validation failed — nothing was posted:`n  " + ($anchorErrors -join "`n  "))
    }
}

if ($CheckOnly) {
    Write-JsonOutput ([ordered]@{
        ok = $true; checkOnly = $true; pr = $pr; commitId = $commitId
        lineComments = @($comments).Count; fileComments = @($fileComments).Count; replyComments = @($replyComments).Count
    })
    exit 0
}

if ($appendTo) {
    $reviewId = $existing.databaseId
    $nodeId   = $appendTo
    $url      = $existing.url
} else {
    $payload = [pscustomobject]@{
        commit_id = $commitId
        body = $body
        comments = $comments
    }

    $payloadJson = $payload | ConvertTo-Json -Depth 100 -Compress

    $createRes = Invoke-GhJson -ArgumentList @(
        'api','--method','POST',"repos/$owner/$repo/pulls/$pr/reviews",'--input','-'
    ) -StdinInput $payloadJson
    if (-not $createRes.ok) { Exit-WithError "failed to create review: $($createRes.error)" }

    $review = $createRes.data
    $reviewId = $review.id
    $nodeId = $review.node_id
    $url = $review.html_url
    if (-not $reviewId -or -not $nodeId) {
        Exit-WithError "review response missing id/node_id:`n$(($review | ConvertTo-Json -Depth 100))"
    }
}

$lineCommentResults = foreach ($lc in $lineComments) {
    [pscustomobject]@{ path = [string]$lc.path; line = [int]$lc.line; ok = $true }
}

# `foreach` over a zero-element list yields $null, not @(). Coerce for output.
if ($null -eq $lineCommentResults) { $lineCommentResults = @() }

# Attach each file-level finding as its own thread via GraphQL.
$mutation = @'
mutation($rid:ID!, $path:String!, $body:String!) {
  addPullRequestReviewThread(input:{
    pullRequestReviewId: $rid,
    subjectType: FILE,
    path: $path,
    body: $body
  }) {
    thread {
      id
      comments(first:1) { nodes { databaseId body } }
    }
  }
}
'@

$root = $PSScriptRoot
$fileThreadResults = @()
if ($fileComments.Count -gt 0) {
    $payloads = @()
    for ($i = 0; $i -lt $fileComments.Count; $i++) {
        $fc = $fileComments[$i]
        if (-not ($fc.path -is [string])) {
            $fileThreadResults += [pscustomobject]@{ path = $fc.path; ok = $false; error = "fileComments[$i]: missing path" }
            continue
        }
        $b = Resolve-Body -Item $fc -Label "fileComments[$i]"
        $payloads += [pscustomobject]@{ path = [string]$fc.path; body = $b }
    }

    $results = $payloads | ForEach-Object -ThrottleLimit $concurrency -Parallel {
        . "$using:root/_shared.ps1"
        $fc = $_
        $res = Invoke-GhJson @(
            'api','graphql',
            '-f',"query=$using:mutation",
            '-F',"rid=$using:nodeId",
            '-f',"path=$($fc.path)",
            '-f',"body=$($fc.body)"
        )
        if (-not $res.ok) {
            return [pscustomobject]@{ path = $fc.path; ok = $false; error = $res.error }
        }
        $thread = $res.data.data.addPullRequestReviewThread.thread
        $tid = $thread.id
        $first = if ($thread.comments.nodes -and $thread.comments.nodes.Count -gt 0) { $thread.comments.nodes[0] } else { $null }
        $dbId = if ($first) { $first.databaseId } else { $null }
        if (-not $tid) {
            return [pscustomobject]@{ path = $fc.path; ok = $false; error = "unexpected response: $($res.data | ConvertTo-Json -Depth 10 -Compress)" }
        }
        # GitHub echoes the stored body; a mismatch is the encoding regression `verify` exists for.
        $stored = if ($first) { [string]$first.body } else { '' }
        $bodyOk = ($stored -replace "`r`n", "`n") -ceq ($fc.body -replace "`r`n", "`n")
        return [pscustomobject]@{ path = $fc.path; ok = $bodyOk; threadId = $tid; databaseId = $dbId; bodyOk = $bodyOk }
    }
    $fileThreadResults += $results
}

# Attach each thread-reply follow-up as a pending comment scoped to the new
# review. `addPullRequestReviewComment` with both `pullRequestReviewId` (the
# new pending review) and `inReplyTo` (the existing comment) is the only
# mechanism that keeps the reply invisible until the user submits the draft
# — the REST /reviews comments[] schema has no in_reply_to_id field, and
# the dedicated /replies endpoint posts immediately (outside any draft).
$replyMutation = @'
mutation($rid:ID!, $cid:ID!, $body:String!) {
  addPullRequestReviewComment(input:{
    pullRequestReviewId: $rid,
    inReplyTo: $cid,
    body: $body
  }) {
    comment {
      id
      databaseId
      body
    }
  }
}
'@

$replyCommentResults = @()
if ($replyComments.Count -gt 0) {
    $replyPayloads = @()
    for ($i = 0; $i -lt $replyComments.Count; $i++) {
        $rc = $replyComments[$i]
        if (-not ($rc.inReplyTo -is [string]) -or $rc.inReplyTo.Length -eq 0) {
            $replyCommentResults += [pscustomobject]@{ inReplyTo = $rc.inReplyTo; ok = $false; error = "replyComments[$i]: missing inReplyTo (GraphQL node ID, e.g. PRRC_kwDO...)" }
            continue
        }
        $b = Resolve-Body -Item $rc -Label "replyComments[$i]"
        $replyPayloads += [pscustomobject]@{ inReplyTo = [string]$rc.inReplyTo; body = $b }
    }

    $results = $replyPayloads | ForEach-Object -ThrottleLimit $concurrency -Parallel {
        . "$using:root/_shared.ps1"
        $rc = $_
        $res = Invoke-GhJson @(
            'api','graphql',
            '-f',"query=$using:replyMutation",
            '-F',"rid=$using:nodeId",
            '-f',"cid=$($rc.inReplyTo)",
            '-f',"body=$($rc.body)"
        )
        if (-not $res.ok) {
            return [pscustomobject]@{ inReplyTo = $rc.inReplyTo; ok = $false; error = $res.error }
        }
        $comment = $res.data.data.addPullRequestReviewComment.comment
        $cid = $comment.id
        $dbId = $comment.databaseId
        if (-not $cid) {
            return [pscustomobject]@{ inReplyTo = $rc.inReplyTo; ok = $false; error = "unexpected response: $($res.data | ConvertTo-Json -Depth 10 -Compress)" }
        }
        $bodyOk = (([string]$comment.body) -replace "`r`n", "`n") -ceq ($rc.body -replace "`r`n", "`n")
        return [pscustomobject]@{ inReplyTo = $rc.inReplyTo; ok = $bodyOk; commentId = $cid; databaseId = $dbId; bodyOk = $bodyOk }
    }
    $replyCommentResults += $results
}

# Optional post-publish round-trip verification. We already have the sent body
# and the resolved per-comment bodies in $comments[*].body — re-fetch from
# GitHub and compare so encoding regressions can't sneak by silently.
# Line endings are normalised to LF before compare: GitHub stores bodies with
# CRLF regardless of what we send, so an exact byte-compare would always fail.
$verifyResult = $null
if ($m.verify -eq $true) {
    function Test-BodyEquals {
        param([string]$A, [string]$B)
        return (($A -replace "`r`n", "`n") -ceq ($B -replace "`r`n", "`n"))
    }

    $verifyBody = $null
    $verifyLineComments = @()
    $verifyOk = $true
    $verifyUnchecked = $false

    $bodyFetch = if ($appendTo) { $null } else { Invoke-GhRead -Json -ArgumentList @(
        'api', "repos/$owner/$repo/pulls/$pr/reviews/$reviewId"
    ) }
    if ($appendTo) {
        # Append mode sends no body; the appended comments are checked through the mutations' echoed bodies.
        $verifyBody = [pscustomobject]@{ ok = $true; skipped = 'appendToReview' }
    } elseif (-not $bodyFetch.ok) {
        $verifyBody = [pscustomobject]@{ ok = $null; unchecked = $true; error = "fetch failed: $($bodyFetch.error)" }
        $verifyUnchecked = $true
    } else {
        $storedBody = [string]$bodyFetch.data.body
        $bodyOk = Test-BodyEquals $storedBody $body
        $verifyBody = [pscustomobject]@{
            ok = $bodyOk
            sentLength = $body.Length
            storedLength = $storedBody.Length
        }
        if (-not $bodyOk) { $verifyOk = $false }
    }

    if ($comments.Count -gt 0) {
        # Use `/reviews/<id>/comments` — review-scoped, available immediately
        # after the REST POST (same transaction). `/pulls/<n>/comments` was
        # tried historically because it returns real `line` values for
        # submitted reviews, but it has a propagation delay measured in
        # seconds/minutes for freshly-posted pending-review comments, so the
        # verify step ran before the comments were indexed and consistently
        # reported "no matching stored comment".
        # The review-scoped endpoint returns `line: null` (the `line` field
        # only materialises once the review is submitted), but it does include
        # `position`, `diff_hunk`, and `body` — which is sufficient: the whole
        # point of this verification is to catch stdio/encoding regressions in
        # the body, and body-match anchoring covers that. When line *is*
        # populated (shouldn't happen for a pending review, but handle it
        # anyway), we prefer that; otherwise we fall back to (path, body).
        $commentFetch = Invoke-GhRead -Json -ArgumentList @(
            'api', '--paginate', "repos/$owner/$repo/pulls/$pr/reviews/$reviewId/comments?per_page=100"
        )
        if (-not $commentFetch.ok) {
            $verifyLineComments = @(foreach ($c in $comments) {
                [pscustomobject]@{ path = $c.path; line = $c.line; ok = $null; unchecked = $true; error = "fetch failed: $($commentFetch.error)" }
            })
            $verifyUnchecked = $true
        } else {
            $thisReview = @($commentFetch.data)
            $buckets         = @{}  # (path, line) -> queue of stored comments with populated line
            $pendingByPath   = @{}  # path -> queue of stored comments where both line + original_line are null
            foreach ($s in $thisReview) {
                $ln = if ($null -ne $s.line) { [int]$s.line }
                       elseif ($null -ne $s.original_line) { [int]$s.original_line }
                       else { $null }
                if ($null -ne $ln) {
                    $key = "$($s.path)|$ln"
                    if (-not $buckets.ContainsKey($key)) { $buckets[$key] = [System.Collections.Queue]::new() }
                    [void]$buckets[$key].Enqueue($s)
                } else {
                    if (-not $pendingByPath.ContainsKey($s.path)) { $pendingByPath[$s.path] = [System.Collections.Queue]::new() }
                    [void]$pendingByPath[$s.path].Enqueue($s)
                }
            }
            $verifyLineComments = foreach ($c in $comments) {
                $key    = "$($c.path)|$([int]$c.line)"
                $s      = $null
                $anchor = $null
                if ($buckets.ContainsKey($key) -and $buckets[$key].Count -gt 0) {
                    $s      = $buckets[$key].Dequeue()
                    $anchor = 'line'
                } elseif ($pendingByPath.ContainsKey($c.path) -and $pendingByPath[$c.path].Count -gt 0) {
                    # Pending-review fallback: scan this path's line-null queue
                    # for an entry whose body matches ours. Non-matches go back
                    # on the queue so subsequent sent comments can try them.
                    $queue     = $pendingByPath[$c.path]
                    $remaining = [System.Collections.Queue]::new()
                    while ($queue.Count -gt 0) {
                        $cand = $queue.Dequeue()
                        if ($null -eq $s -and (Test-BodyEquals ([string]$cand.body) $c.body)) {
                            $s      = $cand
                            $anchor = 'body'
                        } else {
                            [void]$remaining.Enqueue($cand)
                        }
                    }
                    $pendingByPath[$c.path] = $remaining
                }
                if ($null -ne $s) {
                    $stBody = [string]$s.body
                    $cmpOk  = Test-BodyEquals $stBody $c.body
                    [pscustomobject]@{
                        path         = $c.path
                        line         = $c.line
                        ok           = $cmpOk
                        sentLength   = $c.body.Length
                        storedLength = $stBody.Length
                        anchor       = $anchor
                    }
                } else {
                    [pscustomobject]@{
                        path  = $c.path
                        line  = $c.line
                        ok    = $false
                        error = 'no matching stored comment'
                    }
                }
            }
            if (@($verifyLineComments | Where-Object { -not $_.ok }).Count -gt 0) { $verifyOk = $false }
        }
    }

    $verifyResult = [pscustomobject]@{
        ok = if (-not $verifyOk) { $false } elseif ($verifyUnchecked) { $null } else { $true }
        body = $verifyBody
        lineComments = @($verifyLineComments)
    }
}

$outputProps = [ordered]@{
    reviewId = $reviewId
    nodeId = $nodeId
    url = $url
    lineComments = @($lineCommentResults)
    fileThreads = @($fileThreadResults)
    replyComments = @($replyCommentResults)
}
if ($null -ne $verifyResult) { $outputProps.verify = $verifyResult }
$output = [pscustomobject]$outputProps

Write-JsonOutput $output

$fileThreadsFailed = @($fileThreadResults | Where-Object { -not $_.ok }).Count -gt 0
$replyCommentsFailed = @($replyCommentResults | Where-Object { -not $_.ok }).Count -gt 0
$anyFailed = $fileThreadsFailed -or $replyCommentsFailed
$verifyFailed = $null -ne $verifyResult -and $verifyResult.ok -eq $false
$verifyIncomplete = $null -ne $verifyResult -and $null -eq $verifyResult.ok
if ($anyFailed -or $verifyFailed) { exit 2 } elseif ($verifyIncomplete) { exit 3 } else { exit 0 }
