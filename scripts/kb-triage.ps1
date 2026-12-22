#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Set the status of detected-issues entries, one or many, in one call: index, item file and audit log.

.DESCRIPTION
    The write step of /kb-issues for `accepted`, `wontfix`, `dismissed`, `triaged` and `duplicate-of`. The index goes
    through kb-state.ps1 (`apply-fences`, `append-audit`). An item file keeps its status either in the front matter
    (`status: open`, the 2026-05 entries) or on the `**Status**: open` line; both are handled. A reason is appended
    under `## Resolution` with today's date.

    Every entry is checked before the first write, so a bad id or a missing reason changes nothing.

.PARAMETER ManifestFile  JSON file: { "entries": [ { "ids": ["DI-0042", ...], "status": "dismissed", "reason": "..." } ] }
    status    accepted | wontfix | dismissed | triaged | duplicate-of
    reason    required for wontfix and dismissed, optional otherwise
    ghIssue   required for accepted: the issue number
    canonical required for duplicate-of: DI-NNNN or gh#NNNN
.PARAMETER DryRun        Check the manifest and report the counts; write nothing.

.OUTPUTS
    One JSON object: { ok, dryRun, changed, byStatus, remainingOpen }. Exit 1 on any problem.
#>
[CmdletBinding()]
param(
	[Parameter(Mandatory)][string]$ManifestFile,
	[switch]$DryRun
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_shared.ps1"
$global:ScriptBaseName = 'kb-triage'

$kb    = Join-Path (Resolve-Path "$PSScriptRoot/..").Path 'knowledge-base'
$utf8  = [System.Text.UTF8Encoding]::new($false)
$today = (Get-Date).ToString('yyyy-MM-dd')

if (-not (Test-Path -LiteralPath $ManifestFile)) { Exit-WithError "manifest not found: $ManifestFile" }
$manifest = Get-Content -LiteralPath $ManifestFile -Raw | ConvertFrom-Json
if (-not $manifest.entries) { Exit-WithError 'manifest has no entries' }

function Read-Index {
	$byId = @{}
	foreach ($entry in (Get-Content -LiteralPath (Join-Path $kb 'detected-issues/index.json') -Raw | ConvertFrom-Json)) { $byId[[string]$entry.id] = $entry }
	return $byId
}

$index    = Read-Index
$problems = [System.Collections.Generic.List[string]]::new()
$work     = [ordered]@{}

foreach ($group in $manifest.entries) {
	$status = [string]$group.status
	$reason = ([string]$group.reason).Trim()
	$ids    = @($group.ids | ForEach-Object { [string]$_ })

	if ($ids.Count -eq 0)                                              { $problems.Add("a '$status' group has no ids"); continue }
	if ($status -notin 'accepted', 'wontfix', 'dismissed', 'triaged', 'duplicate-of') { $problems.Add("unknown status '$status'"); continue }
	if ($status -in 'wontfix', 'dismissed' -and -not $reason)          { $problems.Add("$($ids[0]): '$status' needs a reason") }
	if ($status -eq 'accepted' -and -not (Test-IsInteger $group.ghIssue)) { $problems.Add("$($ids[0]): 'accepted' needs ghIssue") }
	if ($status -eq 'duplicate-of') {
		$canonical = [string]$group.canonical
		if ($canonical -notmatch '^(DI-\d{4,}|gh#\d+)$')                   { $problems.Add("$($ids[0]): canonical must be DI-NNNN or gh#NNNN") }
		elseif ($canonical -like 'DI-*' -and -not $index[$canonical])      { $problems.Add("$($ids[0]): canonical $canonical is not in the index") }
		elseif ($canonical -in $ids)                                       { $problems.Add("$canonical cannot be a duplicate of itself") }
		$status = "duplicate-of:$canonical"
		if (-not $reason) { $reason = "Duplicate of $canonical." }
	}

	foreach ($id in $ids) {
		if ($work.Contains($id)) { $problems.Add("$id is listed twice"); continue }
		if (-not $index[$id])    { $problems.Add("$id is not in the index"); continue }
		if ($index[$id].status -notin 'open', 'triaged') { $problems.Add("$id is already '$($index[$id].status)'"); continue }

		$path = Join-Path $kb "detected-issues/items/$id.md"
		if (-not (Test-Path -LiteralPath $path)) { $problems.Add("$id has no item file"); continue }

		$text  = [System.IO.File]::ReadAllText($path, $utf8)
		$label = $status -eq 'accepted' ? "accepted (#$($group.ghIssue))" : $status
		$new   = [regex]::new('(?m)^status: [^\r\n]+').Replace($text, "status: $status", 1)
		$new   = [regex]::new('\*\*Status\*\*: [^\r\n*]+').Replace($new, "**Status**: $label", 1)
		if ($text -notmatch '(?m)^status: [^\r\n]+|\*\*Status\*\*: [^\r\n*]+') { $problems.Add("$id has no status line"); continue }

		if ($reason) {
			$nl  = $text.Contains("`r`n") ? "`r`n" : "`n"
			$new = $new.TrimEnd() + $nl + $nl
			if ($text -notmatch '(?m)^## Resolution\s*$') { $new += "## Resolution$nl$nl" }
			$new += "$reason ($today)$nl"
		}

		$work[$id] = [pscustomobject]@{ status = $status; reason = $reason; ghIssue = $group.ghIssue; path = $path; text = $new }
	}
}

if ($problems.Count) { Exit-WithError "nothing written: $($problems -join '; ')" }

$byStatus = [ordered]@{}
$work.Values | Group-Object status | ForEach-Object { $byStatus[$_.Name] = $_.Count }

function Invoke-KbState($Body) {
	$file = Join-Path ([System.IO.Path]::GetTempPath()) "kb-triage-$PID.json"
	try {
		[System.IO.File]::WriteAllText($file, ($Body | ConvertTo-Json -Depth 6), $utf8)
		$r = Invoke-Process -FilePath 'pwsh' -ArgumentList @('-NoProfile', '-File', "$PSScriptRoot/kb-state.ps1", '-ManifestFile', $file)
		if (-not $r.ok) { Exit-WithError "kb-state $($Body.op): $($r.error)" }
		$result = $r.stdout | ConvertFrom-Json
		if (-not $result.ok) { Exit-WithError "kb-state $($Body.op): $($result.gateFailures -join '; ')" }
	}
	finally { Remove-Item -LiteralPath $file -Force -ErrorAction Ignore }
}

if (-not $DryRun) {
	$fences = foreach ($id in $work.Keys) {
		$patch = [ordered]@{ status = $work[$id].status }
		if ($work[$id].status -eq 'accepted') { $patch['gh_issue'] = [int]$work[$id].ghIssue }
		"=== INDEX-PATCH: detected-issues/index.json ===`n$([ordered]@{ op = 'update'; id = $id; patch = $patch } | ConvertTo-Json -Compress -Depth 4)`n=== END INDEX-PATCH ==="
	}
	$sha = (Invoke-Git @('rev-parse', 'HEAD')).stdout.Trim()
	Invoke-KbState ([ordered]@{ op = 'apply-fences'; agentOutput = "=== KB-INDEXER OUTPUT v1 ===`n$($fences -join "`n")`n=== END KB-INDEXER OUTPUT ===`n"; currentSha = $sha })

	foreach ($id in $work.Keys) { [System.IO.File]::WriteAllText($work[$id].path, $work[$id].text, $utf8) }

	$lines = $work.GetEnumerator() | Group-Object { "$($_.Value.status)|$($_.Value.ghIssue)|$($_.Value.reason)" } | ForEach-Object {
		$first = $_.Group[0].Value
		"$($_.Group.Key -join ', ') → $($first.status)$($first.status -eq 'accepted' ? " (#$($first.ghIssue))" : '')$($first.reason ? " (reason: $($first.reason))" : '')"
	}
	Invoke-KbState ([ordered]@{ op = 'append-audit'; event = 'kb-issues triage'; lines = @($lines) })

	$index = Read-Index
	$bad   = @($work.Keys | Where-Object { $index[$_].status -ne $work[$_].status })
	if ($bad.Count) { Exit-WithError "index not updated for: $($bad -join ', ')" }
}

[ordered]@{
	ok            = $true
	dryRun        = [bool]$DryRun
	changed       = $DryRun ? 0 : $work.Count
	byStatus      = $byStatus
	remainingOpen = @($index.Values | Where-Object status -eq 'open').Count
} | ConvertTo-Json -Depth 4
