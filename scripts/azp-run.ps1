<#
Post `/azp run <pipeline>` (or `/azp list`) as a PR comment to trigger
Azure Pipelines.

Why this script exists
----------------------
Posting `/azp run test-all` directly via `gh pr comment --body "/azp run test-all"`
is a Windows Git Bash trap: MSYS rewrites the leading `/` into
`C:/Program Files/Git/...` before `gh` sees the value, and the comment lands
on GitHub silently corrupted (no error, just a mangled body that does not
trigger CI). See `.claude/docs/agent-rules.md` -> `Windows Git Bash gotchas`.

This script forwards the body via stdin (`--body-file -`), which is not
subject to MSYS path conversion. The slash literal is internal to the script,
never crossing the bash -> exe boundary as a CLI argument, so the failure
mode cannot fire.

Invoke directly via the PowerShell tool (preferred), NOT wrapped in Bash:

    .claude\scripts\azp-run.ps1 -Pr 5467
    .claude\scripts\azp-run.ps1 -Pr 5467 -Pipeline test-sqlite
    .claude\scripts\azp-run.ps1 -Pr 5467 -Pipeline test-access,test-mysql
    .claude\scripts\azp-run.ps1 -Pr 5467 -Pipeline list

Start it with `run_in_background`: the waits below can exceed the tool's 120 s foreground limit. (#6749)

`-Pipeline list` posts `/azp list` (every pipeline registered on the repo);
any other value posts `/azp run <value>`. Azure Pipelines parses one command
per comment, so several pipelines mean several comments - pass them as a list
and the script posts one comment each, in order.

Triggering too soon after a push silently does nothing
------------------------------------------------------
A `/azp run` comment posted in the same breath as a `git push` can be accepted
by GitHub and still never start a run: Azure resolves the trigger against the
PR head it knows about, and immediately after a push that view has not caught
up. The comment posts fine, no error appears anywhere, and the pipeline simply
never registers - which looks identical to a successful trigger unless someone
checks the PR's checks afterwards.

This is not specific to `test-all`. It applies to every pipeline this script can
trigger - `test-sqlite`, `test-sqlserver`, any `test-<provider>` - because the
cause is the push/trigger race, not the pipeline. Observed on #5614, where a
`test-all` trigger posted seconds after the push produced a comment URL and no
run at all, while the same command a few minutes later worked.

A PR that conflicts with its base is refused every time, whatever the delay: Azure
builds refs/pull/<n>/merge, which does not exist for a conflicting PR, and the bot answers
with the misleading `the pull request was updated after the run command was issued.
Review the pull request again and issue a new run command`. On #6003 three triggers were
refused this way (settle 180 s included) until master was merged into the branch. So the
script first reads `mergeable` and refuses to post on CONFLICTING - merge the base
branch, push, then trigger. (#5725 drew the same message on two triggers and started on a
third after `-SettleSeconds 180`; whether that was a conflict-free PR still being
evaluated was not established, so the longer settle remains the advice after a push.)

A PR whose head is behind master is refused too: results from a stale branch don't reflect
what will be validated at merge, and a stacked PR can be conflict-free against its own base
while the stack conflicts with master - the mergeable check cannot see that. Sync first
(stacked: sync the parent with master, then merge the parent forward), push, trigger.
Hit twice on 2026-10-13 in different sessions (#6037 on the #5707 stack, after #6025 landed).

Hence four behaviours below, the last three defeatable:
  mergeable check       wait for GitHub to compute `mergeable` (UNKNOWN right after a
                        push) and exit 2 without posting when it is CONFLICTING
  master sync check     exit 3 without posting when the PR head lacks master's tip
                        commit (-AllowStale to trigger anyway)
  -SettleSeconds        pause before posting (default 5) so the push lands first
  -VerifyTimeoutSeconds poll the PR's checks afterwards until the pipeline shows
                        up - on a re-run, with a build id other than the one it
                        had before (default 60); exit non-zero when it never does, so a
                        silent no-op surfaces as a failure the caller can retry
                        rather than as a comment URL that means nothing. A check can
                        register long after the run starts, so before calling it a
                        no-op it also looks for an Azure build of that pipeline
                        queued since the trigger, then for the bot's "successfully
                        started" reply; either counts as started (exit 0). It also
                        looks for a failed build of that
                        pipeline on refs/pull/<n>/merge carrying validationResults:
                        that is a YAML validation error, which the bot reports only
                        as "Azure Pipelines failed to run 1 pipeline(s)" - not a
                        conflict and not the push race, so a retry cannot help. The
                        script prints the reason and exits 4.

Output: prints one new comment URL per line on stdout, then a verification
line per pipeline - `azp-run: '<name>' started (buildId <n>).` when the check
URL carries the Azure build id, ready for `azp-wait.ps1 -BuildId` - and
`azp-run: '<name>' GitHub run <id>` for the `tests (comment)` dispatch. On a PR
the main-suite provider legs run in that GitHub run, not in the Azure build (whose
main-suite steps are skipped), so a green Azure build alone does not prove the tests
ran. The GitHub run is attributed to master's commit, so it is matched by its title
(`tests #<n>`) and by creation time after the comment. Non-zero exit on the
first `gh` failure, leaving the already-posted triggers in place (a partially
triggered run is visible in the URLs printed before the error), or when
verification times out. Exit 2, with nothing posted, when the PR conflicts with its base;
exit 3, with nothing posted, when the PR head is behind master; exit 4 when Azure
refused the pipeline's YAML (the reason is on stderr); exit 5 when only the GitHub half
started: Azure refused the comment, but `tests (comment)` took it. (#6881: reported as
"no run started, re-run", which would have started a second Oracle run.)

`-BranchMatrix` (with `test-all`) also dispatches `tests.yml` on the PR's own branch with
`surface=[all]`, before posting. The `tests (comment)` run uses master's copy of the
workflow, so a branch that changes the matrix, the TFMs or the SDK pin (#5942 and its
stack) is exercised only by that second run.

When the PR changes `tests.yml` itself, the comment run tests the PR's code with a workflow
that doesn't fit it. Then the dispatched run also gets the PR's baselines branch and number,
and the comment run is cancelled as soon as it is found. Its `tests [all]` status on the PR
stays red until the merge. (#6755: master's copy still published net462 after the bump to net47.)
#>

param(
    [Parameter(Mandatory)][int]$Pr,
    [string[]]$Pipeline = @('test-all'),
    [string]$Repo = 'linq2db/linq2db',
    [int]$SettleSeconds = 5,
    [int]$VerifyTimeoutSeconds = 60,
    [switch]$AllowStale,
    [switch]$BranchMatrix
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

# `pwsh -File … -Pipeline a,b` binds one string 'a,b'. Posted as one `/azp run a,b`, Azure starts both
# but tests-comment.yml reads only the first token and skips the GitHub legs (#6161).
$Pipeline = @($Pipeline | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

# Returns the checks currently on the PR as { name, url }. Empty on any gh failure: the caller treats that
# as "not seen yet" and keeps polling, so a transient gh hiccup does not read as a failed trigger.
function Get-Checks {
    $json = gh pr view $Pr --repo $Repo --json statusCheckRollup --jq '[.statusCheckRollup[] | {name, url: (.detailsUrl // .targetUrl)}]' 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $json) { return @() }
    try { return @($json | ConvertFrom-Json) } catch { return @() }
}

# A pipeline named `test-all` surfaces as `test-all` plus per-leg `test-all (Lin SQLite)` entries.
function Get-PipelineChecks([string]$name, [object[]]$checks) {
    return @($checks | Where-Object { $_.name -eq $name -or $_.name -like "$name (*" })
}

function Get-BuildId([object[]]$pipelineChecks) {
    foreach ($c in $pipelineChecks) {
        if ($c.url -match 'buildId=(\d+)') { return $Matches[1] }
    }
    return $null
}

if ($SettleSeconds -gt 0) {
    Start-Sleep -Seconds $SettleSeconds
}

# GitHub computes mergeability lazily, so UNKNOWN is normal for a while after a push.
$mergeable = 'UNKNOWN'
for ($i = 0; $i -lt 12 -and $mergeable -eq 'UNKNOWN'; $i++) {
    if ($i -gt 0) { Start-Sleep -Seconds 5 }
    $mergeable = gh pr view $Pr --repo $Repo --json mergeable --jq .mergeable 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $mergeable) { $mergeable = 'UNKNOWN' }
}
if ($mergeable -eq 'CONFLICTING') {
    [Console]::Error.WriteLine("azp-run: PR #$Pr conflicts with its base branch - Azure would refuse the run. Merge the base branch, push, then trigger again.")
    exit 2
}

if (-not $AllowStale) {
    $head   = gh pr view $Pr --repo $Repo --json headRefOid --jq .headRefOid
    $behind = gh api "repos/$Repo/compare/master...$head" --jq .behind_by
    if ($LASTEXITCODE -eq 0 -and [int]$behind -gt 0) {
        [Console]::Error.WriteLine("azp-run: PR #$Pr head is $behind commit(s) behind master. Sync with master first (stacked PR: sync the parent, then merge it forward), push, then trigger again; -AllowStale to trigger anyway.")
        gh api "repos/$Repo/compare/$head...master" --jq '.commits[] | "  " + .sha[0:9] + " " + (.commit.message | split("\n")[0])' |
            ForEach-Object { [Console]::Error.WriteLine($_) }
        exit 3
    }
}

$ownWorkflow = $false

# The comment path runs master's tests.yml; a branch that changes the matrix or the SDK needs its own copy run.
if ($BranchMatrix -and $Pipeline -contains 'test-all') {
    $headRef = gh pr view $Pr --repo $Repo --json headRefName --jq .headRefName
    $files   = @(gh api --paginate "repos/$Repo/pulls/$Pr/files?per_page=100" --jq '.[].filename')
    if ($LASTEXITCODE -ne 0) {
        [Console]::Error.WriteLine("azp-run: could not list the files of PR #$Pr, nothing was started.")
        exit $LASTEXITCODE
    }
    $ownWorkflow = $files -contains '.github/workflows/tests.yml'

    $inputs = @('-f', 'surface=[all]')
    # Only one of the two runs may push baselines: the comment run does, unless it gets cancelled below.
    if ($ownWorkflow) { $inputs += @('-f', "baselines_branch=baselines/pr_$Pr", '-f', "pr=$Pr") }
    $url = gh workflow run tests.yml --repo $Repo --ref $headRef @inputs 2>&1
    if ($LASTEXITCODE -ne 0) {
        [Console]::Error.WriteLine("azp-run: branch-matrix dispatch on '$headRef' failed: $url")
        exit $LASTEXITCODE
    }
    Write-Output "azp-run: 'tests [all]' on $headRef dispatched: $url"
}

$notStarted = @()
$githubOnly  = @()
$invalid     = @()
$claimedRuns = @{}
# The `run-name` in tests-comment.yml; keep the two in step. Another PR's comment run started in the same seconds is
# otherwise indistinguishable by time (#6427: 45027273744 reported instead of 45027283461). It was the PR's title until
# #6485 changed it, and no run was found after that (#6438).
$runTitle    = "tests #$Pr"

# A pipeline whose YAML fails validation never gets a check, but Azure still records a failed build on the PR's
# merge ref carrying the reason in validationResults; the bot only answers "failed to run 1 pipeline(s)".
function Get-RefusedBuild([string]$name, [datetime]$since) {
    try {
        $builds = Invoke-RestMethod "https://dev.azure.com/linq2db/linq2db/_apis/build/builds?branchName=refs/pull/$Pr/merge&`$top=10&queryOrder=queueTimeDescending&api-version=7.0"
    }
    catch { return $null }
    return @($builds.value | Where-Object {
        $_.definition.name -eq $name -and
        ([datetime]$_.queueTime).ToUniversalTime() -ge $since -and
        @($_.validationResults | Where-Object { $_.result -eq 'error' }).Count -gt 0
    })[0]
}

# The PR check can register well after the run starts (#5640: the bot replied "successfully started" 14 s after the
# trigger, the check had not appeared at 60 s), so "no check" alone is not "no run" - re-running then queues a
# duplicate. Evidence in order: an Azure build of the pipeline queued since the trigger (gives the build id), then
# the bot's "successfully started" reply.
function Get-QueuedBuild([string]$name, [datetime]$since) {
    try {
        $builds = Invoke-RestMethod "https://dev.azure.com/linq2db/linq2db/_apis/build/builds?branchName=refs/pull/$Pr/merge&`$top=10&queryOrder=queueTimeDescending&api-version=7.0"
    }
    catch { return $null }
    return @($builds.value | Where-Object {
        $_.definition.name -eq $name -and
        ([datetime]$_.queueTime).ToUniversalTime() -ge $since -and
        @($_.validationResults | Where-Object { $_.result -eq 'error' }).Count -eq 0
    })[0]
}

function Test-BotStarted([datetime]$since) {
    $json = gh api "repos/$Repo/issues/$Pr/comments?since=$($since.ToString('yyyy-MM-ddTHH:mm:ssZ'))&per_page=100" --jq '[.[] | {login: .user.login, createdAt: .created_at, started: (.body | test("successfully started running"))}]' 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $json) { return $false }
    return @(@($json | ConvertFrom-Json) | Where-Object {
        $_.login -like 'azure-pipelines*' -and $_.started -and ([datetime]$_.createdAt).ToUniversalTime() -ge $since
    }).Count -gt 0
}

# GitHub `tests (comment)` runs created at or after $since and not yet reported for an earlier pipeline.
# Every PR comment starts a `tests (comment)` run, the Azure bot's replies included, and those end `skipped`:
# taking the earliest one by time reported a skipped neighbour as the run (#6161: 40371420237 instead of
# 40371438419). So skip `skipped` runs, and give a still-queued neighbour a few seconds to settle.
function Get-DispatchRun([datetime]$since) {
    for ($attempt = 0; $attempt -lt 6; $attempt++) {
        if ($attempt -gt 0) { Start-Sleep -Seconds 5 }
        # The azure-pipelines bot's "started" reply is itself an issue_comment and dispatches a run that ends skipped,
        # but is still queued or in authorize when we look; only a human-triggered run can be ours.
        $json = gh api "repos/$Repo/actions/workflows/tests-comment.yml/runs?per_page=10" --jq '[.workflow_runs[] | {databaseId: .id, createdAt: .created_at, status, conclusion, actor: .triggering_actor.login, title: .display_title}]' 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $json) { return $null }
        $runs = @(@($json | ConvertFrom-Json) |
            Where-Object { ([datetime]$_.createdAt).ToUniversalTime() -ge $since -and -not $claimedRuns.ContainsKey([string]$_.databaseId) -and $_.conclusion -ne 'skipped' -and $_.actor -notlike '*`[bot`]' -and $_.title -ceq $runTitle } |
            Sort-Object { [datetime]$_.createdAt })
        # A queued run may still end `skipped`; prefer one that has started.
        $live = @($runs | Where-Object { $_.status -eq 'in_progress' -or $_.status -eq 'completed' })
        if ($live.Count -gt 0) { return $live[0] }
    }
    return @($runs)[0]
}

# Cancels the comment run of a PR that changes tests.yml; the dispatched run replaces it.
function Stop-CommentRun([string]$name, [datetime]$since, [object]$run) {
    if (-not $ownWorkflow -or $name -ne 'test-all') { return }
    if (-not $run) { $run = Get-DispatchRun $since }
    if ($run) {
        gh run cancel $run.databaseId --repo $Repo 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Output "azp-run: cancelled GitHub run $($run.databaseId): it uses master's tests.yml, which this PR changes."
            return
        }
    }
    [Console]::Error.WriteLine("azp-run: the 'tests (comment)' run was not cancelled. Cancel it by hand: it uses master's tests.yml and pushes to the same baselines branch.")
}

foreach ($name in $Pipeline) {
    $body = if ($name -eq 'list') { '/azp list' } else { "/azp run $name" }
    $postedAt = (Get-Date).ToUniversalTime().AddSeconds(-5)

    # Checks already present before the trigger are not evidence this trigger worked.
    $before = if ($name -eq 'list') { @() } else { Get-Checks }

    $body | gh pr comment $Pr --repo $Repo --body-file -
    if ($LASTEXITCODE -ne 0) {
        [Console]::Error.WriteLine("azp-run: gh pr comment failed for '$name' with exit $LASTEXITCODE")
        exit $LASTEXITCODE
    }

    # `/azp list` answers with a comment rather than a run, so there is nothing to verify.
    if ($name -eq 'list' -or $VerifyTimeoutSeconds -le 0) { continue }

    # A re-run replaces the pipeline's checks with a new build id, so a re-trigger is verified by that change.
    $priorChecks  = Get-PipelineChecks $name $before
    $priorBuildId = Get-BuildId $priorChecks
    if ($priorChecks.Count -gt 0 -and -not $priorBuildId) {
        Write-Output "azp-run: '$name' already had checks on this PR before the trigger, without a build id to compare; not verifying."
        continue
    }

    $deadline = (Get-Date).AddSeconds($VerifyTimeoutSeconds)
    $started  = @()

    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 5
        $started = Get-PipelineChecks $name (Get-Checks)
        if ($started.Count -gt 0 -and (-not $priorBuildId -or (Get-BuildId $started) -ne $priorBuildId)) { break }
        $started = @()
    }

    if ($started.Count -gt 0) {
        $buildId = Get-BuildId $started
        if ($buildId) { Write-Output "azp-run: '$name' started (buildId $buildId)." }
        else          { Write-Output "azp-run: '$name' started." }

        $dispatch = Get-DispatchRun $postedAt
        if ($dispatch) {
            $claimedRuns[[string]$dispatch.databaseId] = $true
            Write-Output "azp-run: '$name' GitHub run $($dispatch.databaseId)."
        }
        else {
            Write-Output "azp-run: '$name' no GitHub 'tests (comment)' run found yet - check gh run list --workflow tests-comment.yml."
        }
        Stop-CommentRun $name $postedAt $dispatch
    }
    else {
        $refused = Get-RefusedBuild $name $postedAt
        if ($refused) {
            $invalid += $name
            $why = (@($refused.validationResults | ForEach-Object { $_.message }) | Select-Object -Unique) -join ' | '
            [Console]::Error.WriteLine("azp-run: '$name' was refused - the pipeline YAML failed validation (Azure build $($refused.id)): $why A retry will not help; fix the template on the branch.")
        }
        elseif ($queued = Get-QueuedBuild $name $postedAt) {
            Write-Output "azp-run: '$name' started (buildId $($queued.id)); its PR check has not registered yet - do not re-run."
            Stop-CommentRun $name $postedAt $null
        }
        elseif (Test-BotStarted $postedAt) {
            Write-Output "azp-run: '$name' started (azure-pipelines confirmed); no build id or PR check yet - do not re-run."
            Stop-CommentRun $name $postedAt $null
        }
        elseif ($dispatch = Get-DispatchRun $postedAt) {
            $githubOnly += $name
            $claimedRuns[[string]$dispatch.databaseId] = $true
            Write-Output "azp-run: '$name' GitHub run $($dispatch.databaseId) ($($dispatch.status))."
            [Console]::Error.WriteLine("azp-run: '$name' did not start on Azure - see the azure-pipelines bot's reply on the PR. The GitHub run above did start. Trigger again only if the Azure legs are needed: that starts a second GitHub run, and only test-all cancels the first.")
            Stop-CommentRun $name $postedAt $dispatch
        }
        else {
            $notStarted += $name
            [Console]::Error.WriteLine("azp-run: '$name' did not register a check within $VerifyTimeoutSeconds s and neither Azure nor the bot reports a run - the comment posted but no run started. Re-run this trigger.")
        }
    }
}

if ($invalid.Count -gt 0)    { exit 4 }
if ($notStarted.Count -gt 0) { exit 1 }
if ($githubOnly.Count -gt 0) { exit 5 }
exit 0
