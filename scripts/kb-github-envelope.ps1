#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Turn a kb-fetch-github.ps1 result into an INDEX-PATCH envelope for github/issues-index.json or prs-index.json.

.DESCRIPTION
    The mechanical half of /kb-refresh's issues / prs sources, so no agent has to transcribe the items. An item the
    index already holds keeps its area. A new one takes -AreaMap, else a single `provider: <x>` label; a new PR falls
    back to GLOBAL (kb-tag-pr-areas.ps1 re-tags it from its diff), a new issue is reported in `unmapped` and the
    envelope is not written until -AreaMap covers it.

.PARAMETER Source     issues or prs.
.PARAMETER FetchFile  JSON written by kb-fetch-github.ps1.
.PARAMETER OutFile    Envelope to write.
.PARAMETER DeltaFile  JSON to write: the items that are new or changed state, title, draft or merge status
                      (`{ id, area, was }`), the input of kb-refresh-inputs.ps1 -Action themes. Label, milestone and
                      comment touches are left out: they do not change an area's themes.
.PARAMETER AreaMap    `<id>=<AREA>` pairs, comma-separated, for new issues without one provider label.

.OUTPUTS
    One JSON object: { ok, source, items, patches, new[], stateChanges[], unmapped[], written }.
    Exit 2 when `unmapped` is not empty: classify those and run again.
#>
[CmdletBinding()]
param(
	[Parameter(Mandatory)][ValidateSet('issues', 'prs')][string]$Source,
	[Parameter(Mandatory)][string]$FetchFile,
	[Parameter(Mandatory)][string]$OutFile,
	[Parameter(Mandatory)][string]$DeltaFile,
	[string]$AreaMap = ''
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_shared.ps1"
$global:ScriptBaseName = 'kb-github-envelope'

$corpus = (Resolve-Path "$PSScriptRoot/..").Path
$isPr   = $Source -eq 'prs'
$fetch  = Get-Content -LiteralPath $FetchFile -Raw | ConvertFrom-Json -DateKind String
if (-not $fetch.ok) { Exit-WithError "$FetchFile is not a successful fetch (status '$($fetch.status)')" }
$index  = Get-Content -LiteralPath "$corpus/knowledge-base/github/$Source-index.json" -Raw | ConvertFrom-Json -DateKind String
$known  = @{}; foreach ($entry in $index) { $known[[string]$entry.id] = $entry }
$areas  = (Read-KbAreas "$corpus/docs/kb-areas.md").Areas

$mapped = @{}
foreach ($pair in $AreaMap.Split(',', [StringSplitOptions]::RemoveEmptyEntries)) {
	$id, $code = $pair.Split('=') | ForEach-Object { $_.Trim() }
	if ($code -ne 'GLOBAL' -and -not $areas.Contains($code)) { Exit-WithError "-AreaMap: '$code' is not an area code" -NextAction 'use a code from docs/kb-areas.md or GLOBAL' }
	$mapped[$id] = $code
}
$providers = @{
	'access' = 'PROV-ACCESS'; 'clickhouse' = 'PROV-CLICKHOUSE'; 'db2' = 'PROV-DB2'; 'duckdb' = 'PROV-DUCKDB'
	'firebird' = 'PROV-FIREBIRD'; 'informix' = 'PROV-INFORMIX'; 'mysql' = 'PROV-MYSQL'; 'mariadb' = 'PROV-MYSQL'
	'oracle' = 'PROV-ORACLE'; 'postgresql' = 'PROV-POSTGRES'; 'sap-hana' = 'PROV-SAPHANA'; 'sqlce' = 'PROV-SQLCE'
	'sqlite' = 'PROV-SQLITE'; 'mssql' = 'PROV-SQLSERVER'; 'sybase' = 'PROV-SYBASE'; 'ydb' = 'PROV-YDB'
}

# The KB is ASCII: common typographic characters are mapped, anything else becomes '?'.
function ConvertTo-Ascii([string]$Text) {
	if (-not $Text) { return $Text }
	foreach ($pair in @(0x2026, '...'), @(0x2192, '->'), @(0x2014, '--'), @(0x2013, '-'), @(0x2019, "'"), @(0x2018, "'"), @(0x201C, '"'), @(0x201D, '"'), @(0x00A0, ' ')) {
		$Text = $Text.Replace([string][char]$pair[0], $pair[1])
	}
	[regex]::Replace($Text, '[^\x00-\x7F]', '?')
}

# First line of prose in the body: headings, fences, comments, list items and "Label:" lines are skipped.
function Get-Lead([string]$Body) {
	foreach ($line in $Body.Split("`n")) {
		$text = $line.Trim()
		if (-not $text -or $text -match '^(#|```|<!--|-\s|\*\s|>)' -or $text.EndsWith(':')) { continue }
		$text = $text.Replace('`', '').Replace('*', '')
		return $text.Length -gt 270 ? $text.Substring(0, 267) + '...' : $text
	}
	''
}

$envelope = [System.Text.StringBuilder]::new("=== KB-INDEXER OUTPUT v1 ===`n`n")
$new = @(); $changes = @(); $unmapped = @(); $delta = @(); $patches = 0
foreach ($item in $fetch.items) {
	$id  = [string]$item.id
	$old = $known[$id]
	$area = $mapped[$id] ?? $old.area
	if (-not $area) {
		$fromLabels = @($item.labels | Where-Object { $_ -match '^provider:\s*(.+)$' } | ForEach-Object { $providers[($_ -replace '^provider:\s*').ToLowerInvariant()] } | Where-Object { $_ } | Select-Object -Unique)
		$area = $fromLabels.Count -eq 1 ? $fromLabels[0] : ($isPr ? 'GLOBAL' : $null)
	}
	if (-not $area) { $unmapped += [ordered]@{ id = [int]$id; title = $item.title; labels = @($item.labels) }; continue }

	$title = ConvertTo-Ascii $item.title
	$body  = ConvertTo-Ascii $item.body_excerpt
	$lead  = Get-Lead "$body"
	if ($isPr) { $lead = "[$($item.merged_at ? 'merged' : $item.state -eq 'closed' ? 'closed' : $item.draft ? 'draft' : 'open')] $lead" }
	$entry = [ordered]@{
		id = [int]$id; title = $title; state = $item.state; area = $area; labels = @($item.labels | ForEach-Object { ConvertTo-Ascii $_ })
		user = $item.user; created_at = $item.created_at; updated_at = $item.updated_at; closed_at = $item.closed_at
	}
	if ($isPr) { $entry.merged_at = $item.merged_at; $entry.head_ref = $item.head_ref; $entry.base_ref = $item.base_ref; $entry.draft = [bool]$item.draft }
	$entry.url = $item.url; $entry.is_pr = $isPr
	$entry.linked_files = @([regex]::Matches("$body", '(?:Source|Tests|Build)/[\w./-]+\.(?:cs|csproj|md|json|ps1)') | ForEach-Object Value | Select-Object -Unique -First 10)
	$entry.summary = $lead; $entry.body_excerpt = $body

	if (-not $old) { $new += [ordered]@{ id = [int]$id; area = $area; title = $title } }
	elseif ($old.state -ne $item.state) { $changes += [ordered]@{ id = [int]$id; area = $area; from = $old.state; to = $item.state } }
	if (-not $old -or $old.state -ne $item.state -or $old.title -cne $title -or ($isPr -and ([bool]$old.draft -ne $entry.draft -or "$($old.merged_at)" -ne "$($item.merged_at)"))) {
		$delta += [ordered]@{ id = [int]$id; area = $area; was = $old ? $old.state : 'new' }
	}
	$json = [ordered]@{ op = 'upsert'; entry = $entry } | ConvertTo-Json -Compress -Depth 6
	[void]$envelope.Append("=== INDEX-PATCH: github/$Source-index.json ===`n$json`n=== END INDEX-PATCH ===`n`n"); $patches++
}
[void]$envelope.Append("=== END KB-INDEXER OUTPUT ===`n")

$written = $unmapped.Count -eq 0
if ($written) {
	$utf8 = [System.Text.UTF8Encoding]::new($false)
	foreach ($pair in @($OutFile, $envelope.ToString()), @($DeltaFile, (ConvertTo-Json @($delta) -Depth 3))) {
		$path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($pair[0])
		[void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path))
		[System.IO.File]::WriteAllText($path, $pair[1], $utf8)
	}
}
Write-JsonOutput ([ordered]@{
	ok = $written; source = $Source; items = @($fetch.items).Count; patches = $patches; delta = $delta.Count
	new = $new; stateChanges = $changes; unmapped = $unmapped; written = $written
})
if (-not $written) { exit 2 }
