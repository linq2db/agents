#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Write the per-agent input files of a /kb-refresh run, so an indexer reads a slice instead of a whole index.

.DESCRIPTION
    -Action detector   Per group of areas, for kb-issue-detector (run after kb-map-areas.ps1 with "owned": true):
                         <prefix>-owned-<GROUP>.txt   changed files the group owns: area TAB status TAB path
                         <prefix>-di-<GROUP>.json     detected-issue entries whose files are among them
                         <prefix>-gh-<GROUP>.json     open issues of the group's areas (id, title, area)
    -Action themes     Per area, for kb-github-curator (run after the index envelopes and PR tags are applied):
                         <prefix>-themein-<AREA>.json new and changed items, with state and previous state
                         <prefix>-themeref-<AREA>.txt index state of every item the area's issues.md cites
                       An area with no new item is included when an item its issues.md cites changed state.

.PARAMETER Prefix   Run prefix, e.g. `kb-refresh-r1218`. Files go to .build/.agents/.
.PARAMETER Groups   -Action detector: `NAME=AREA+AREA;NAME=AREA`. A group `NAME=AREA*2` is split into NAME1 and NAME2.
.PARAMETER Delta    -Action themes: the -DeltaFile outputs of kb-github-envelope.ps1, comma-separated.

.OUTPUTS
    One JSON object: { ok, action, groups|areas: [ ... counts ... ], missing[] }.
#>
[CmdletBinding()]
param(
	[Parameter(Mandatory)][ValidateSet('detector', 'themes')][string]$Action,
	[Parameter(Mandatory)][string]$Prefix,
	[string]$Groups,
	[string]$Delta
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_shared.ps1"
$global:ScriptBaseName = 'kb-refresh-inputs'

$root = (Resolve-Path "$PSScriptRoot/../..").Path
$kb   = Join-Path $root '.claude/knowledge-base'
$dir  = Join-Path $root '.build/.agents'
$utf8 = [System.Text.UTF8Encoding]::new($false)

function Write-Input([string]$Name, [string]$Text) { [System.IO.File]::WriteAllText((Join-Path $dir "$Prefix-$Name"), $Text, $utf8) }
function Read-Index([string]$Name) { , @(Get-Content -LiteralPath (Join-Path $kb $Name) -Raw | ConvertFrom-Json -DateKind String | ForEach-Object { $_ }) }

if ($Action -eq 'detector') {
	if (-not $Groups) { Exit-WithError '-Groups is required for -Action detector' -NextAction "pass -Groups 'SQL=SQL-AST+SQL-PROVIDER;TLINQ=TESTS-LINQ*2'" }
	$detected = Read-Index 'detected-issues/index.json'
	$issues   = Read-Index 'github/issues-index.json'
	$result = @(); $missing = @()
	foreach ($spec in $Groups.Split(';', [StringSplitOptions]::RemoveEmptyEntries)) {
		$name, $list = $spec.Split('=', 2) | ForEach-Object { $_.Trim() }
		$parts = 1
		if ($list -match '^(.*)\*(\d+)$') { $list = $Matches[1]; $parts = [int]$Matches[2] }
		$codes = @($list.Split('+') | ForEach-Object { $_.Trim() })
		$rows = @(foreach ($code in $codes) {
			$file = Join-Path $dir "kb-refresh-files-$code-owned.txt"
			if (-not (Test-Path -LiteralPath $file)) { $missing += $code; continue }
			foreach ($line in [System.IO.File]::ReadAllLines($file)) { if ($line.Trim()) { "$code`t$line" } }
		})
		$size = [int][Math]::Ceiling($rows.Count / $parts)
		for ($i = 0; $i -lt $parts; $i++) {
			$slice = @($rows | Select-Object -Skip ($i * $size) -First $size)
			$group = $parts -eq 1 ? $name : "$name$($i + 1)"
			$paths = [System.Collections.Generic.HashSet[string]]::new([string[]]@($slice | ForEach-Object { $_.Split("`t")[-1] }))
			$mine  = @($detected | Where-Object { @($_.files | Where-Object { $paths.Contains(($_ -replace ':\d+(-\d+)?$')) }).Count -gt 0 })
			$open  = @($issues | Where-Object { $_.state -eq 'open' -and -not $_.is_pr -and $_.area -in $codes } | Select-Object id, title, area)
			Write-Input "owned-$group.txt" (($slice -join "`n") + "`n")
			Write-Input "di-$group.json" (ConvertTo-Json $mine -Depth 6 -AsArray)
			Write-Input "gh-$group.json" (ConvertTo-Json $open -Depth 3 -AsArray)
			$result += [ordered]@{ group = $group; areas = $codes; files = $slice.Count; entries = $mine.Count; openEntries = @($mine | Where-Object status -EQ 'open').Count; openIssues = $open.Count }
		}
	}
	Write-JsonOutput ([ordered]@{ ok = $missing.Count -eq 0; action = $Action; groups = $result; missing = $missing })
	if ($missing.Count) { exit 1 }
	return
}

if (-not $Delta) { Exit-WithError '-Delta is required for -Action themes' -NextAction 'pass the -DeltaFile outputs of kb-github-envelope.ps1' }
$byId = @{}
foreach ($entry in (Read-Index 'github/issues-index.json')) { $byId[[int]$entry.id] = $entry }
foreach ($entry in (Read-Index 'github/prs-index.json')) { $byId[[int]$entry.id] = $entry }
$was = @{}
foreach ($path in $Delta.Split(',', [StringSplitOptions]::RemoveEmptyEntries)) {
	foreach ($entry in (Get-Content -LiteralPath $path.Trim() -Raw | ConvertFrom-Json)) { $was[[int]$entry.id] = $entry.was }
}

function Get-StateText($Entry) {
	$day = { param($x) "$x".Substring(0, 10) }
	if ($Entry.merged_at) { return "merged $(& $day $Entry.merged_at)" }
	if ($Entry.state -eq 'closed') { return $Entry.is_pr ? 'closed unmerged' : "closed $(& $day $Entry.closed_at)" }
	($Entry.is_pr -and $Entry.draft) ? 'open draft' : 'open'
}

$perArea = @{}; $missing = @()
foreach ($id in $was.Keys) {
	$entry = $byId[$id]
	if (-not $entry) { $missing += $id; continue }
	if (-not $perArea.ContainsKey($entry.area)) { $perArea[$entry.area] = [System.Collections.Generic.List[object]]::new() }
	$perArea[$entry.area].Add($entry)
}
$cited = @{}
foreach ($file in Get-ChildItem (Join-Path $kb 'areas/*/issues.md')) {
	$code = $file.Directory.Name
	$cited[$code] = @([regex]::Matches([System.IO.File]::ReadAllText($file.FullName), '#(\d{2,5})\b') | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Unique)
	$moved = @($cited[$code] | Where-Object { $was.ContainsKey($_) -and $was[$_] -ne 'new' })
	if ($moved.Count -and -not $perArea.ContainsKey($code)) { $perArea[$code] = [System.Collections.Generic.List[object]]::new() }
}
$result = @(foreach ($code in ($perArea.Keys | Sort-Object)) {
	$items = @($perArea[$code] | Sort-Object { [int]$_.id } | ForEach-Object {
		$text = "$($_.body_excerpt)"
		[ordered]@{ id = [int]$_.id; kind = $_.is_pr ? 'PR' : 'issue'; state = Get-StateText $_; was = $was[[int]$_.id]; title = $_.title; labels = @($_.labels); summary = $_.summary; excerpt = $text.Substring(0, [Math]::Min(500, $text.Length)) }
	})
	$refs = @($cited[$code] | Where-Object { $byId.ContainsKey($_) })
	$lines = @($refs | ForEach-Object { "#$_ $(Get-StateText $byId[$_])$($was.ContainsKey($_) ? " <- CHANGED since the last refresh (was $($was[$_]))" : '') | $($byId[$_].title)" })
	Write-Input "themein-$code.json" (ConvertTo-Json $items -Depth 4 -AsArray)
	Write-Input "themeref-$code.txt" (($lines -join "`n") + "`n")
	[ordered]@{ area = $code; delta = $items.Count; cited = $refs.Count; citedAndChanged = @($refs | Where-Object { $was.ContainsKey($_) }).Count }
})
Write-JsonOutput ([ordered]@{ ok = $missing.Count -eq 0; action = $Action; areas = $result; missing = @($missing | Sort-Object) })
if ($missing.Count) { exit 1 }
