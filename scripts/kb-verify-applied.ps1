#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Compare the envelopes a /kb-refresh run applied with what the knowledge base holds now.

.DESCRIPTION
    `apply-fences` reports what it wrote, not what survived: two applies running at once, or a glob that matches an
    already applied file, can undo a write without any error. Run this before advancing a cursor. Envelopes are read
    in the order they were moved to -AppliedDir (file time), so a later write to the same file or field wins.

    Checked: every artifact body, every INDEX-PATCH field and every AUDIT-NOTE (by its first 120 characters). Also
    duplicate ids in the three indexes.

.PARAMETER AppliedDir  Directory kb-apply-envelopes.ps1 moved the envelopes to (`moveTo`).
.PARAMETER Filter      File name filter, default `*.txt`. Use the run prefix when the directory holds more than one run.

.OUTPUTS
    One JSON object: { ok, envelopes, artifacts, patches, notes, problems[] }. Exit 1 when a problem is found.
#>
[CmdletBinding()]
param(
	[Parameter(Mandatory)][string]$AppliedDir,
	[string]$Filter = '*.txt'
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_shared.ps1"
$global:ScriptBaseName = 'kb-verify-applied'

$kb    = Join-Path (Resolve-Path "$PSScriptRoot/..").Path 'knowledge-base'
$utf8  = [System.Text.UTF8Encoding]::new($false)
$files = @(Get-ChildItem -LiteralPath $AppliedDir -Filter $Filter -File | Sort-Object LastWriteTimeUtc, Name)
if ($files.Count -eq 0) { Exit-WithError "no envelope matches '$Filter' in $AppliedDir" }

$problems = [System.Collections.Generic.List[string]]::new()
$index = @{}
foreach ($name in 'detected-issues/index.json', 'github/issues-index.json', 'github/prs-index.json', 'github/discussions-index.json') {
	$path = Join-Path $kb $name
	if (-not (Test-Path -LiteralPath $path)) { continue }
	$rows = @{}
	foreach ($entry in (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -DateKind String)) {
		if ($rows.ContainsKey([string]$entry.id)) { $problems.Add("duplicate id $($entry.id) in $name") }
		$rows[[string]$entry.id] = $entry
	}
	$index[$name] = $rows
}
$log = [System.IO.File]::ReadAllText((Join-Path $kb 'state/audit-log.md'), $utf8).Replace("`r`n", "`n")

$bodies = @{}; $fields = @{}; $patches = 0; $notes = 0
foreach ($file in $files) {
	$text = [System.IO.File]::ReadAllText($file.FullName, $utf8).Replace("`r`n", "`n")
	foreach ($m in [regex]::Matches($text, '(?ms)^=== ARTIFACT: ([^\n]+?) ===\n(.*?)\n=== END ARTIFACT ===')) { $bodies[$m.Groups[1].Value] = @($file.Name, $m.Groups[2].Value) }
	foreach ($m in [regex]::Matches($text, '(?ms)^=== INDEX-PATCH: ([^\n]+?) ===\n(.*?)\n=== END INDEX-PATCH ===')) {
		$patches++
		$patch = $m.Groups[2].Value | ConvertFrom-Json -DateKind String
		$id    = [string]($patch.op -eq 'upsert' ? $patch.entry.id : $patch.id)
		$key   = "$($m.Groups[1].Value)|$id"
		if ($patch.op -eq 'delete') { $fields[$key] = $null; continue }
		if ($patch.op -eq 'upsert' -or -not $fields[$key]) { $fields[$key] = @{} }
		$values = $patch.op -eq 'upsert' ? $patch.entry : $patch.patch
		foreach ($property in $values.PSObject.Properties) { $fields[$key][$property.Name] = @($file.Name, (ConvertTo-Json $property.Value -Compress -Depth 6)) }
	}
	foreach ($m in [regex]::Matches($text, '(?ms)^=== AUDIT-NOTE ===\n(.*?)\n=== END AUDIT-NOTE ===')) {
		$notes++
		$note = $m.Groups[1].Value.Trim()
		if (-not $log.Contains($note.Substring(0, [Math]::Min(120, $note.Length)))) { $problems.Add("audit note of $($file.Name) is not in state/audit-log.md") }
	}
}
foreach ($key in $fields.Keys) {
	$name, $id = $key.Split('|', 2)
	$have = $index[$name]?[$id]
	if ($null -eq $fields[$key]) { if ($have) { $problems.Add("$name $id should be deleted") }; continue }
	if (-not $have) { $problems.Add("$name $id is missing"); continue }
	foreach ($field in $fields[$key].Keys) {
		$from, $want = $fields[$key][$field]
		if ((ConvertTo-Json $have.$field -Compress -Depth 6) -cne $want) { $problems.Add("$name $id.$field differs from $from") }
	}
}
foreach ($rel in $bodies.Keys) {
	$path = Join-Path $kb $rel
	if (-not (Test-Path -LiteralPath $path)) { $problems.Add("$rel is missing (from $($bodies[$rel][0]))"); continue }
	if ([System.IO.File]::ReadAllText($path, $utf8).Replace("`r`n", "`n").TrimEnd() -cne $bodies[$rel][1].TrimEnd()) { $problems.Add("$rel differs from $($bodies[$rel][0])") }
}

Write-JsonOutput ([ordered]@{ ok = $problems.Count -eq 0; envelopes = $files.Count; artifacts = $bodies.Count; patches = $patches; notes = $notes; problems = @($problems) })
if ($problems.Count) { exit 1 }
