#!/usr/bin/env pwsh
<#
Submit a PENDING draft review that `post-pr-review.ps1` created, and check what GitHub stored.

Why this script exists
----------------------
Submitting by hand is five calls that depend on each other: read the review until GitHub stops
answering 404 (it can do that for a moment after the post), compare its commit with the PR head,
submit without a body, read it back, and compare the body length. A hand-written loop took the 404
answer for the review and stopped (#6430, 2026-12-20).

Submitting is public and cannot be undone. Run this only after the user chose the event.

    .claude\scripts\submit-pr-review.ps1 -Pr 6430 -ReviewId 6427871897 -Event COMMENT

Input (named parameters)
------------------------
  -Pr          <int>     required
  -ReviewId    <long>    required; `reviewId` from post-pr-review.ps1
  -Event       <string>  required; COMMENT, REQUEST_CHANGES or APPROVE
  -Owner/-Repo <string>  default linq2db / linq2db
  -MaxWaitSec  <int>     default 30; how long a 404 is taken for GitHub's delay

Output (stdout, one JSON object)
--------------------------------
  { ok, pr, reviewId, event, state, submittedAt, commitId, url, bodyLengthBefore, bodyLengthAfter }

Exit codes
----------
  0  submitted, and the stored body has the length it had as a draft
  1  nothing was submitted: bad input, review not found or not PENDING, or the PR head moved
  2  the submit was sent, but its result is not confirmed or the stored body changed: read the review
     before doing anything else, and never submit it again blindly
#>

[CmdletBinding()]
param(
    [int]$Pr = 0,
    [long]$ReviewId = 0,
    [string]$Event,
    [string]$Owner = 'linq2db',
    [string]$Repo = 'linq2db',
    [int]$MaxWaitSec = 30
)

$global:ScriptBaseName = 'submit-pr-review'
. "$PSScriptRoot/_shared.ps1"

# The submitted event and the state GitHub then reports for it.
$states = @{ COMMENT = 'COMMENTED'; REQUEST_CHANGES = 'CHANGES_REQUESTED'; APPROVE = 'APPROVED' }

if ($Pr -le 0)       { Exit-WithError '-Pr (positive integer) required' }
if ($ReviewId -le 0) { Exit-WithError '-ReviewId (positive integer) required' }
if (-not $Event -or -not $states.ContainsKey($Event)) {
    Exit-WithError '-Event must be COMMENT, REQUEST_CHANGES or APPROVE' -NextAction 'ask the user which event to submit; do not infer it from the severities'
}

$Event     = $Event.ToUpperInvariant()
$pullPath  = "repos/$Owner/$Repo/pulls/$Pr"
$reviewUrl = "$pullPath/reviews/$ReviewId"
$deadline  = [DateTime]::UtcNow.AddSeconds($MaxWaitSec)

while ($true) {
    $draft = Invoke-GhRead @('api', $reviewUrl) -Json
    if ($draft.ok) { break }
    if ($draft.error -notmatch 'HTTP 404|Not Found') { Exit-WithError "cannot read review ${ReviewId}: $($draft.error)" }
    if ([DateTime]::UtcNow -ge $deadline) { Exit-WithError "review $ReviewId is still not found after $MaxWaitSec s - nothing was submitted" }
    Start-Sleep -Seconds 2
}

if ($draft.data.state -ne 'PENDING') { Exit-WithError "review $ReviewId is $($draft.data.state), not PENDING - nothing was submitted" }

$pull = Invoke-GhRead @('api', $pullPath) -Json
if (-not $pull.ok) { Exit-WithError "cannot read the PR head: $($pull.error)" }

$head = [string]$pull.data.head.sha
if ($draft.data.commit_id -ne $head) {
    Exit-WithError "the draft is on $($draft.data.commit_id), the PR head is $head - nothing was submitted" -NextAction 'check the findings against the new head, then delete the draft and post it again'
}

$before = ([string]$draft.data.body).Length

# No `body` field: GitHub then keeps the stored one.
$submit = Invoke-GhJson @('api', '-X', 'POST', "$reviewUrl/events", '-f', "event=$Event")

# The submit can land although gh reports an error, so the stored review decides, never a second submit.
$stored = Invoke-GhRead @('api', $reviewUrl) -Json
if (-not $stored.ok) {
    [Console]::Error.WriteLine("submit-pr-review: the submit was sent, but the review could not be read back: $($stored.error)")
    exit 2
}
if (-not $submit.ok -and $stored.data.state -eq 'PENDING') { Exit-WithError "GitHub refused the submit, the draft is still PENDING: $($submit.error)" }

$after = ([string]$stored.data.body).Length
$ok    = $stored.data.state -eq $states[$Event] -and $after -eq $before

Write-JsonOutput ([ordered]@{
    ok               = $ok
    pr               = $Pr
    reviewId         = $ReviewId
    event            = $Event
    state            = $stored.data.state
    submittedAt      = $stored.data.submitted_at
    commitId         = $stored.data.commit_id
    url              = $stored.data.html_url
    bodyLengthBefore = $before
    bodyLengthAfter  = $after
})

if (-not $ok) { exit 2 }
exit 0
