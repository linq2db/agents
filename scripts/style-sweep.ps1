#!/usr/bin/env pwsh
<#
Author-side style sweep: the same `Find-StyleIssues` checks `diff-reader.ps1`'s styleScan runs for a reviewer
(trailing_whitespace, three_plus_blank_lines, mixed_indent, misaligned_column), plus member_spacing, over the lines a branch adds,
before it is pushed.

Why this script exists
----------------------
The styleScan reads a pushed ref (`origin/pr/<n>`), so it fires first at review. An author's G-09 pass over an
uncommitted tree has no ref to point it at, and code-design.md -> *Column-aligned formatting is intentional*
has no other detector: a block re-padded by hand for one renamed member is the usual miss. (#6299 NIT001-004:
four misaligned blocks in new files, all reported by the reviewer's styleScan, none caught before push.)

Usage
-----
    pwsh -NoProfile -File .claude/scripts/style-sweep.ps1 [-Repo <dir>] [-Base <ref>] [-Ref <ref>] [-OutFile <path>]

  -Repo   the linq2db checkout or worktree (default: current directory).
  -Base   compared against through the merge base (default: origin/master). For a stacked branch pass the
          parent's merge base, as test-diff-sweep.ps1 does.
  -Ref    a commit to sweep instead of the working tree (default: the working tree, uncommitted edits included).
  -Paths  pathspecs to sweep (default: Source Tests; only *.cs / *.vb files are read).

Output: { base, ref, files, findings: [{ path, kind, line, lineEnd?, snippet? }], counts: { <kind>: n } }.
Only findings on a line the branch adds or changes are reported; pre-existing noise in a touched file is not.
A misaligned_column hit names the one line whose name column breaks its block's majority column: re-pad the
block. Record the count in the plan's P9 (G-09) row; 0 is the expected value before push, and a hit you keep
needs its reason there.

member_spacing: an added member, or the comment or attribute above it, directly after a `}` at the same indent, with no
blank line between them. test-diff-sweep.ps1's memberSpacing reads Tests/ only and skips a leading comment. (#6677 NIT002.)
Measured: `-Base 1db51060c -Ref d33253b00` (#6677) 1 hit, NIT002; `-Base origin/master~300 -Ref origin/master` 29, mostly test fixtures.

Measured: `-Base a17402ef1 -Ref origin/pr/6299` 4 hits, the four misaligned_column the review raised;
`-Base origin/master~30 -Ref origin/master` 147 (91 misaligned_column, 56 trailing_whitespace), most of them in
fixtures #6463 moved, so a hit is a lead to read, not a verdict.

Exit codes: 0 = success (findings or not), 1 = hard failure.
#>

[CmdletBinding()]
param(
	[string]  $Repo = '.',
	[string]  $Base = 'origin/master',
	[string]  $Ref,
	[string[]]$Paths = @('Source', 'Tests'),
	[string]  $OutFile
)

$global:ScriptBaseName = 'style-sweep'
. "$PSScriptRoot/_shared.ps1"

$repoPath = (Resolve-Path -LiteralPath $Repo).Path

$target = if ($Ref) { $Ref } else { 'HEAD' }
$mb = Invoke-Git -ArgumentList @('merge-base', $Base, $target) -WorkingDirectory $repoPath
if (-not $mb.ok) { Exit-WithError "merge-base $Base $target failed: $($mb.error)" }
$mergeBase = $mb.stdout.Trim()

$diffArgs = @('diff', '--unified=0', '--no-color', '--diff-filter=AMR', $mergeBase)
if ($Ref) { $diffArgs += $Ref }
$diffArgs += '--'
$diffArgs += $Paths
$diff = Invoke-Git -ArgumentList $diffArgs -WorkingDirectory $repoPath
if (-not $diff.ok) { Exit-WithError "git diff failed: $($diff.error)" }

$hunks    = ConvertFrom-UnifiedDiffHunks -DiffText $diff.stdout
$findings = [System.Collections.Generic.List[object]]::new()
$files    = 0

foreach ($path in @($hunks.Keys | Sort-Object)) {
	if ($path -notmatch '\.(cs|vb)$') { continue }
	$ranges = @($hunks[$path])
	if ($ranges.Count -eq 0) { continue }

	if ($Ref) {
		$show = Invoke-Git -ArgumentList @('show', "${Ref}:$path") -WorkingDirectory $repoPath
		if (-not $show.ok) { continue }
		$body = $show.stdout
	} else {
		$full = Join-Path $repoPath $path
		if (-not (Test-Path -LiteralPath $full)) { continue }
		$body = [System.IO.File]::ReadAllText($full)
	}
	$files++

	foreach ($f in @(Find-StyleIssues -Body ($body -replace "`r`n", "`n"))) {
		$start = [int]$f.line
		$end   = if ($f.PSObject.Properties['lineEnd'] -and $f.lineEnd) { [int]$f.lineEnd } else { $start }
		if (-not (Test-RangeInHunks -Hunks $ranges -Line $start -LineEnd $end)) { continue }

		$entry = [ordered]@{ path = $path; kind = $f.kind; line = $start }
		if ($end -ne $start)                                         { $entry.lineEnd = $end }
		if ($f.PSObject.Properties['snippet'] -and $f.snippet)       { $entry.snippet = [string]$f.snippet }
		$findings.Add([pscustomobject]$entry)
	}

	if ($path -notmatch '\.cs$' -or $path -match '\.generated\.cs$|^Tests/Tests\.T4/') { continue }

	$text = ($body -replace "`r`n", "`n") -split "`n"
	for ($n = 1; $n -lt $text.Count; $n++) {
		if ($text[$n - 1] -notmatch '^(\t+)\}$') { continue }
		$indent = $Matches[1]
		$k = $n
		while ($k -lt $text.Count -and $text[$k] -match "^$indent(?://|\[)") { $k++ }
		if ($k -ge $text.Count -or $text[$k] -notmatch "^$indent(?:public|private|protected|internal|static|sealed|async|override|abstract|virtual|readonly|const)\b") { continue }
		if (-not (Test-RangeInHunks -Hunks $ranges -Line ($n + 1) -LineEnd ($n + 1))) { continue }
		$findings.Add([pscustomobject][ordered]@{ path = $path; kind = 'member_spacing'; line = $n + 1; snippet = $text[$n].Trim() })
	}
}

$counts = [ordered]@{}
foreach ($g in @($findings | Group-Object kind)) { $counts[$g.Name] = $g.Count }

$result = [ordered]@{
	base     = "$mergeBase ($Base)"
	ref      = if ($Ref) { $Ref } else { 'working tree' }
	files    = $files
	findings = @($findings)
	counts   = $counts
}

Write-JsonOutput -InputObject $result -OutFile $OutFile -Summary ([ordered]@{ files = $files; findings = $findings.Count })
