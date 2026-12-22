#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Build a KB-indexer envelope by splicing an edits file into an area's existing INDEX.md or issues.md.

.DESCRIPTION
    Used by the /kb-refresh indexer agents instead of re-emitting the whole file: area indexes run up to 320 KB, and
    re-typing one is slow and silently drops or rewords text. The agent writes only its edits; this script applies
    them to the file in the knowledge base, sets the frontmatter and writes the envelope kb-apply-envelopes.ps1 takes.
    It reads the knowledge base and never writes to it. Nothing is written when any edit fails.

    Edits file: blocks that start with a `%%` line at column 0 and end with `%%END`.

        %%AFTER                 insert the text after the line that holds the anchor
        <anchor>
        %%TEXT
        <new lines>
        %%REPLACE               replace the anchor text
        <old text>
        %%TEXT
        <new text>
        %%TIER1 12/12           -Kind index: new coverage_tier_1 / _2 frontmatter values
        %%TIER2 90/90
        %%CONFIDENCE medium     new confidence value
        %%COVERAGE              -Kind index, required: appended inside the Coverage block
        %%NOTE                  -Kind issues, required: one line on what the refresh changed
        %%RAW                   further fences (AUDIT-NOTE, DEFERRED-COVERAGE, ...), each with its own closer
        %%END

    An anchor must occur exactly once in the file at the moment its block is applied (blocks apply in order).
    `@@SEMI@@`, `@@AMP@@` and `@@PIPE@@` become `;`, `&` and `|`: a Bash hook rejects those characters in heredocs.

    -Kind issues also recomputes `## Stats` from the github/*-index.json files.

.PARAMETER Area     Area code, e.g. SQL-AST.
.PARAMETER Edits    Path of the edits file.
.PARAMETER OutFile  Envelope to write, under .build/.agents/.
.PARAMETER Kind     index (areas/<Area>/INDEX.md) or issues (areas/<Area>/issues.md). Default index.
.PARAMETER Sha      last_verified_sha. Default: origin/master.
.PARAMETER Since    -Kind issues: start date of the refresh window, named in the note line.
.PARAMETER Delta    -Kind issues: JSON array of delta items (`id`); the ones the result does not cite are reported.

.OUTPUTS
    One JSON object: { ok, area, kind, edits, charsBefore, charsAfter, outFile, warnings[], uncited[] }.
    On failure exit 1 with one stderr line per bad block.
#>
[CmdletBinding()]
param(
	[Parameter(Mandatory)][string]$Area,
	[Parameter(Mandatory)][string]$Edits,
	[Parameter(Mandatory)][string]$OutFile,
	[ValidateSet('index', 'issues')][string]$Kind = 'index',
	[string]$Sha,
	[string]$Since,
	[string]$Delta
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_shared.ps1"
$global:ScriptBaseName = 'kb-splice-edits'

$utf8   = [System.Text.UTF8Encoding]::new($false)
$kbRoot = Join-Path (Resolve-Path "$PSScriptRoot/..").Path 'knowledge-base'
$rel    = "areas/$Area/$($Kind -eq 'index' ? 'INDEX.md' : 'issues.md')"
$source = Join-Path $kbRoot $rel
$today  = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')

if (-not (Test-Path -LiteralPath $source)) { Exit-WithError "no $rel in the knowledge base" -NextAction 'check the area code against docs/kb-areas.md' }
if (-not (Test-Path -LiteralPath $Edits))  { Exit-WithError "edits file not found: $Edits" -NextAction 'write the edits file first' }
if (-not $Sha) {
	$Sha = "$(& git rev-parse origin/master 2>$null)".Trim()
	if ($LASTEXITCODE -ne 0 -or -not $Sha) { Exit-WithError 'cannot resolve origin/master' -NextAction 'pass -Sha <commit>' }
}

$state    = @{ text = [System.IO.File]::ReadAllText($source, $utf8).Replace("`r`n", "`n").TrimEnd() }
$before   = $state.text.Length
$editText = [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $Edits).Path, $utf8).Replace("`r`n", "`n").Replace('@@SEMI@@', ';').Replace('@@AMP@@', '&').Replace('@@PIPE@@', '|')
$failures = [System.Collections.Generic.List[string]]::new()
$warnings = [System.Collections.Generic.List[string]]::new()
$front    = [ordered]@{ last_verified = $today; last_verified_sha = $Sha }
$appended = $null; $raw = ''; $applied = 0

$kinds   = 'AFTER|REPLACE|COVERAGE|NOTE|RAW|TIER1|TIER2|CONFIDENCE'
$pattern = "(?ms)^%%(?<k>$kinds)\b[ ]*(?<arg>[^\n]*)\n(?<b>.*?)(?=^%%(?:$kinds|END)\b|\z)"
foreach ($m in [regex]::Matches($editText, $pattern)) {
	$name = $m.Groups['k'].Value; $body = $m.Groups['b'].Value; $value = $m.Groups['arg'].Value.Trim()
	switch ($name) {
		'COVERAGE'   { if ($Kind -ne 'index') { $failures.Add('%%COVERAGE is for -Kind index; use %%NOTE') } else { $appended = $body.Trim("`n") } }
		'NOTE'       { if ($Kind -ne 'issues') { $failures.Add('%%NOTE is for -Kind issues; use %%COVERAGE') } else { $appended = $body.Trim() -replace '\s*\n\s*', ' ' } }
		'RAW'        { $raw += $body.Trim("`n") + "`n`n" }
		'CONFIDENCE' { if ($value -notin 'high', 'medium', 'low') { $failures.Add("confidence must be high|medium|low (got '$value')") } else { $front['confidence'] = $value } }
		{ $_ -in 'TIER1', 'TIER2' } {
			$field = "coverage_tier_$($name.Substring(4))"
			if ($value -notmatch '^(\d+)/(\d+)$') { $failures.Add("%%$name must be N/M (got '$value')"); break }
			if ([int]$Matches[1] -gt [int]$Matches[2]) { $failures.Add("%%$name numerator exceeds the denominator ($value)"); break }
			$visited = [int]$Matches[1]
			$old = [regex]::Match($state.text, "(?m)^${field}: (\d+)/(\d+)")
			if ($old.Success -and $visited -lt [int]$old.Groups[1].Value) { $warnings.Add("$field goes down, $($old.Groups[1].Value) to ${visited}: right only when files were deleted") }
			$front[$field] = $value
		}
		{ $_ -in 'AFTER', 'REPLACE' } {
			$parts = [regex]::Split($body, '(?m)^%%TEXT[ ]*\n', 2)
			if ($parts.Count -ne 2) { $failures.Add("%%$name block without %%TEXT: $($body.Substring(0, [Math]::Min(80, $body.Length)).Trim())"); break }
			$anchor = $parts[0].TrimEnd("`n"); $new = $parts[1].TrimEnd("`n")
			if (-not $anchor) { $failures.Add("%%$name block with an empty anchor"); break }
			$hits = ($state.text.Length - $state.text.Replace($anchor, '').Length) / $anchor.Length
			if ($hits -ne 1) { $failures.Add("%%$name anchor found $hits times, need exactly 1: $($anchor.Substring(0, [Math]::Min(120, $anchor.Length)))"); break }
			$at = $state.text.IndexOf($anchor, [StringComparison]::Ordinal); $end = $at + $anchor.Length
			if ($name -eq 'REPLACE') { $state.text = $state.text.Substring(0, $at) + $new + $state.text.Substring($end) }
			else {
				$eol = $state.text.IndexOf("`n", $end)
				if ($eol -lt 0) { $eol = $state.text.Length }
				$state.text = $state.text.Substring(0, $eol) + "`n" + $new + $state.text.Substring($eol)
			}
			$applied++
		}
	}
}

if (-not $appended) { $failures.Add($Kind -eq 'index' ? 'no %%COVERAGE block' : 'no %%NOTE block (one line: what this refresh changed)') }
else {
	if ($Kind -eq 'issues') { $appended = "- Refresh $today$($Since ? " (window from $Since)" : ''): $appended" }
	$close = $state.text.LastIndexOf('</details>')
	if ($close -lt 0) { $failures.Add("$rel has no </details> to append to") }
	else { $state.text = $state.text.Substring(0, $close).TrimEnd() + ($Kind -eq 'index' ? "`n`n" : "`n") + $appended + "`n`n" + $state.text.Substring($close) }
}

if ($Kind -eq 'issues') {
	function Get-IndexItems([string]$File) {
		$all = Get-Content -LiteralPath (Join-Path $kbRoot "github/$File") -Raw | ConvertFrom-Json
		foreach ($entry in $all) { if ($entry.area -eq $Area) { $entry } }
	}
	$issues = @(Get-IndexItems 'issues-index.json' | Where-Object { -not $_.is_pr })
	$prs    = @(Get-IndexItems 'prs-index.json')
	$talks  = @(Get-IndexItems 'discussions-index.json')
	$openPr = @($prs | Where-Object state -EQ 'open' | Sort-Object { [int]$_.id })
	$merged = @($prs | Where-Object merged_at).Count
	$list   = if ($openPr.Count -gt 0 -and $openPr.Count -le 15) { ' (' + (($openPr | ForEach-Object { "#$($_.id)$($_.draft ? ' draft' : '')" }) -join ', ') + ')' } else { '' }
	$stats  = @(
		'## Stats'
		"- Open issues: $(@($issues | Where-Object state -EQ 'open').Count) (index-derived: area $Area tag)"
		"- Closed issues: $(@($issues | Where-Object state -EQ 'closed').Count)"
		"- Open PRs: $($openPr.Count)$list"
		"- Total PRs: $($prs.Count) ($merged merged, $($prs.Count - $merged - $openPr.Count) closed unmerged, $($openPr.Count) open)"
		"- Discussions: $($talks.Count)"
		"- Last fetched: $today"
	) -join "`n"
	$section = [regex]'(?ms)^## Stats\n.*?(?=^<details|^## |\z)'
	$found   = $section.Matches($state.text).Count
	if ($found -ne 1) { $failures.Add("## Stats section found $found times, need exactly 1") }
	else { $state.text = $section.Replace($state.text, [System.Text.RegularExpressions.MatchEvaluator] { param($x) "$stats`n`n" }) }
}

$fmEnd = $state.text.IndexOf("`n---", 4)
if (-not $state.text.StartsWith("---`n") -or $fmEnd -lt 0) { $failures.Add("$rel has no frontmatter") }
else {
	$fm = $state.text.Substring(0, $fmEnd)
	foreach ($field in $front.Keys) {
		$rx = [regex]"(?m)^${field}: .*$"
		if (-not $rx.IsMatch($fm)) { $failures.Add("frontmatter has no $field"); continue }
		$fm = $rx.Replace($fm, "${field}: $($front[$field])", 1)
	}
	$state.text = $fm + $state.text.Substring($fmEnd)
}
if ([regex]::IsMatch($state.text, '(?m)^=== ')) { $failures.Add("a body line starts with '=== ' and would break the envelope") }
if ($editText -match '[^\x00-\x7F]') { $failures.Add('non-ASCII character in the edits file (the KB is ASCII: write -- for a dash)') }

if ($failures.Count) { Exit-WithError ("nothing written:`n - " + ($failures -join "`n - ")) -NextAction 'fix the edits file and run the same command again' }

$envelope = "=== KB-INDEXER OUTPUT v1 ===`n`n=== ARTIFACT: $rel ===`n$($state.text)`n=== END ARTIFACT ===`n`n$raw=== END KB-INDEXER OUTPUT ===`n"
$target   = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)
[void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($target))
[System.IO.File]::WriteAllText($target, $envelope, $utf8)

$uncited = @()
if ($Kind -eq 'issues' -and $Delta) {
	$items   = Get-Content -LiteralPath $Delta -Raw | ConvertFrom-Json
	$uncited = @(foreach ($item in $items) { if ($state.text -notmatch "#$($item.id)\b") { [int]$item.id } })
}
Write-JsonOutput ([ordered]@{
	ok = $true; area = $Area; kind = $Kind; edits = $applied; charsBefore = $before; charsAfter = $state.text.Length
	outFile = $OutFile; warnings = @($warnings); uncited = $uncited
})
