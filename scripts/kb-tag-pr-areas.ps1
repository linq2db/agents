<#
.SYNOPSIS
  Re-tag GLOBAL pull requests in the KB PR index by the files each PR changed (/kb-refresh, after the PR index update).

.DESCRIPTION
  The curator classifies an item by labels, body-cited paths and title keywords. linq2db PRs rarely carry
  provider labels and rarely cite paths in the body, so most PRs land in GLOBAL even though their diff says
  exactly which area they touch. This script reads each selected PR's changed files from GitHub (GraphQL,
  batched), maps every file to ONE owning area with the kb-areas.md rules kb-map-areas.ps1 uses (most
  specific area wins; catch-alls INTERNAL-API / LINQ / CORE last), and picks the area with the most changed
  lines, in tiers: specific areas first; BUILD and INTERNAL-API (the `Internal/**` catch-all) only when no
  specific area is touched; TESTS-* and AGENTS-INFRA only when nothing else is -- so a fix plus its
  regression test, a version bump or an instruction-doc edit is tagged by the fix. Ties go to kb-areas owner
  order. Release PRs (base `release`, or titled "Release x.y") stay GLOBAL. Excluded and unmapped paths are
  ignored; a PR with no mapped file stays GLOBAL.

  Writes a KB-indexer envelope of `update` INDEX-PATCH ops on github/prs-index.json (area only), applied
  with kb-apply-envelopes.ps1 like any indexer output. Read-only towards the KB itself.

.INPUT (JSON manifest via -ManifestFile or stdin)
  { "outFile": ".build/.agents/kb-refresh-r<MMDD>-prtags.txt" }   # required
  { ..., "area": "GLOBAL" }        # optional: re-tag entries currently in this area (default GLOBAL)
  { ..., "ids": [6057, 6074] }     # optional: only these PR ids (still must be in `area`)
  { ..., "batch": 40 }             # optional: PRs per GraphQL query (default 40)

.OUTPUT (JSON)
  { "ok": true, "selected": N, "retagged": N, "unchanged": N, "truncated": [ids with >100 files],
    "byArea": { "EXPR-TRANS": 12, ... }, "outFile": "..." }
#>
param([string]$ManifestFile)

. "$PSScriptRoot/_shared.ps1"

$raw = if ($ManifestFile) { [System.IO.File]::ReadAllText($ManifestFile) } else { [Console]::In.ReadToEnd() }
$m = $raw | ConvertFrom-Json
if (-not $m.outFile) { Exit-WithError 'outFile required' }

$repoRoot  = (git -C $PSScriptRoot/../.. rev-parse --show-toplevel).Trim()
$kbRoot    = Join-Path $repoRoot '.claude/knowledge-base'
$kb        = Read-KbAreas (Join-Path $repoRoot '.claude/docs/kb-areas.md')
$fromArea  = if ($m.area) { [string]$m.area } else { 'GLOBAL' }
$batchSize = if ($m.batch) { [int]$m.batch } else { 40 }

$index    = Get-Content -Raw (Join-Path $kbRoot 'github/prs-index.json') | ConvertFrom-Json
$selected = @($index | Where-Object { $_.area -eq $fromArea -and $_.is_pr -ne $false })
if ($m.ids) { $want = @($m.ids | ForEach-Object { [int]$_ }); $selected = @($selected | Where-Object { [int]$_.id -in $want }) }

function Get-OwnerArea([string]$Path) {
	$hit = Get-KbAreaHits $kb $Path
	# Older PRs predate the core library's move into Source/LinqToDB/: it lived directly under Source/ (Source/Linq/...).
	if ($hit.Count -eq 0 -and $Path -match '^Source/(?!LinqToDB)(.+)$') { $hit = Get-KbAreaHits $kb "Source/LinqToDB/$($Matches[1])" }
	if ($hit.Count -eq 0) { return $null }
	@($kb.OwnerOrder | Where-Object { $_ -in $hit })[0]
}

$files     = @{}
$truncated = [System.Collections.Generic.List[int]]::new()
for ($i = 0; $i -lt $selected.Count; $i += $batchSize) {
	$chunk = $selected[$i..([Math]::Min($i + $batchSize, $selected.Count) - 1)]
	$parts = foreach ($p in $chunk) { "p$($p.id): pullRequest(number: $($p.id)) { number baseRefName files(first: 100) { totalCount nodes { path additions deletions } } }" }
	$query = 'query { repository(owner: "linq2db", name: "linq2db") { ' + ($parts -join ' ') + ' } }'
	$r = Invoke-Gh -ArgumentList @('api', 'graphql', '-f', "query=$query")
	# A partial GraphQL error (one number no longer resolves) still returns the other PRs in `data`.
	if (-not $r.ok -and -not $r.stdout) { Exit-WithError "graphql batch at $i failed: $($r.error)" }
	$repo = ($r.stdout | ConvertFrom-Json -Depth 20).data.repository
	if (-not $repo) { Exit-WithError "graphql batch at $i returned no data: $($r.error)" }
	foreach ($prop in $repo.PSObject.Properties) {
		$pr = $prop.Value
		if (-not $pr) { continue }
		$files[[int]$pr.number] = [pscustomobject]@{ base = $pr.baseRefName; nodes = @($pr.files.nodes) }
		if ($pr.files.totalCount -gt 100) { $truncated.Add([int]$pr.number) }
	}
}

$patches = [System.Collections.Generic.List[string]]::new()
$byArea  = [ordered]@{}
$unchanged = 0
$release   = 0
foreach ($p in $selected) {
	$info = $files[[int]$p.id]
	if (-not $info) { $unchanged++; continue }
	# A release PR carries the whole release's diff: it belongs to no single area.
	if ($info.base -eq 'release' -or $p.title -match '^\s*(Release|Version)\s+v?\d') { $release++; $unchanged++; continue }
	$counts = @{}
	foreach ($f in $info.nodes) {
		$a = Get-OwnerArea $f.path
		if ($a) { $counts[$a] = [Math]::Max(1, [int]$f.additions + [int]$f.deletions) + [int]$counts[$a] }
	}
	# Tiers: a specific area beats BUILD (version / package bumps ride along) and the INTERNAL-API catch-all,
	# which beat incidental test / agent-doc edits.
	$code = @($counts.Keys | Where-Object { $_ -notin 'INTERNAL-API', 'BUILD', 'AGENTS-INFRA' -and $_ -notlike 'TESTS-*' })
	if ($code.Count -eq 0) { $code = @($counts.Keys | Where-Object { $_ -in 'INTERNAL-API', 'BUILD' }) }
	if ($code.Count -eq 0) { $code = @($counts.Keys) }
	if ($code.Count -eq 0) { $unchanged++; continue }
	$top  = ($code | ForEach-Object { $counts[$_] } | Measure-Object -Maximum).Maximum
	$area = @($kb.OwnerOrder | Where-Object { $_ -in $code -and $counts[$_] -eq $top })[0]
	if ($area -eq $p.area) { $unchanged++; continue }
	$byArea[$area] = 1 + [int]$byArea[$area]
	$patches.Add((@{ op = 'update'; id = [int]$p.id; patch = @{ area = $area } } | ConvertTo-Json -Compress -Depth 4))
}

$sb = [System.Text.StringBuilder]::new()
[void]$sb.AppendLine('=== KB-INDEXER OUTPUT v1 ===')
foreach ($patch in $patches) {
	[void]$sb.AppendLine('=== INDEX-PATCH: github/prs-index.json ===').AppendLine($patch).AppendLine('=== END INDEX-PATCH ===')
}
[void]$sb.AppendLine('=== AUDIT-NOTE ===')
[void]$sb.AppendLine("kb-tag-pr-areas:$($selected.Count) PRs in $fromArea, $($patches.Count) re-tagged by changed files, $unchanged left ($release release PRs, the rest with no mapped file). " +
	"By area: $(($byArea.Keys | ForEach-Object { "$_ $($byArea[$_])" }) -join ', '). " +
	"Files capped at 100 for: $(if ($truncated.Count) { $truncated -join ', ' } else { 'none' }).")
[void]$sb.AppendLine('=== END AUDIT-NOTE ===')
[void]$sb.AppendLine('=== END KB-INDEXER OUTPUT ===')
$out = Join-Path $repoRoot $m.outFile
[System.IO.File]::WriteAllText($out, $sb.ToString(), [System.Text.UTF8Encoding]::new($false))

[ordered]@{
	ok        = $true
	selected  = $selected.Count
	retagged  = $patches.Count
	unchanged = $unchanged
	release   = $release
	truncated = @($truncated)
	byArea    = $byArea
	outFile   = $m.outFile
} | ConvertTo-Json -Depth 4
