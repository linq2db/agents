#!/usr/bin/env pwsh
<#
Runs test-diff-sweep.ps1 and style-sweep.ps1 over the lines a pull request adds and reports their
mechanical hits as GitHub Actions warnings, plus a step summary. Used by linq2db's `build.yml` job
`Layout sweep`; non-blocking except for the categories passed in -FailOn.

Why this script exists
----------------------
Both sweeps are author-side gates in definition-of-done.md, so they fire only for an author whose agent
loads this corpus and runs them. A plan-less branch from anyone else reaches review with the same layout
nits round after round. (#6444: one-line chains or misaligned columns in three consecutive review rounds,
each fixed by hand at the cited sites only.) Running the sweeps in CI puts them in front of every author.

Only the categories that are mechanical layout rules are reported. Categories that need judgement
(narrowed provider sets, nested chains, local models, gates) stay review-time leads; a review reads them.
A narrowed set with no reason line is the exception: the sweep only checks that a `//` line naming an
excluded family is there, and CI is the one channel that reaches a plan-less author (#6563 NIT001).

Usage
-----
    pwsh -NoProfile -File .claude/scripts/ci-layout-annotations.ps1 [-Repo <dir>] [-Base <ref>] [-Ref <ref>] [-Max <n>]

  -Repo   the linq2db checkout (default: current directory).
  -Base   compared against through the merge base (default: origin/master).
  -Ref    the commit to sweep (default: HEAD; in CI the pull request's merge commit). The working tree is not read:
          for an uncommitted change pass the commit that `git stash create` prints.
  -Max    warnings printed as annotations (default 50, GitHub's per-job display limit); the summary lists all.
  -FailOn categories that fail the job: their hits print as `::error` and the script exits 2. Default none.
          `build.yml` passes `chains,regionBlocks`: the non-blocking warning alone did not stop one-line chains
          from recurring (#6586 NIT001, the seventh recurrence across reviewed branches), nor an added #region
          that the job had annotated (#6563 NIT002).

The `Layout sweep` job checks out linq2db/agents `master`, not the gitlink. A sweep fix pushed to the corpus
applies to every PR at its next run: re-run the failed leg (`gh run rerun <run> --failed`), with no linq2db
commit (#6299).

Writes `::warning file=…,line=…,title=…::…` lines to stdout and, when GITHUB_STEP_SUMMARY is set, a markdown
table of every hit to that file. Exit codes: 0 = swept, no -FailOn hit; 1 = a sweep failed to run;
2 = a -FailOn category hit.
#>

[CmdletBinding()]
param(
	[Alias('RepoRoot')][string]$Repo = '.',
	[string]$Base = 'origin/master',
	[string]$Ref  = 'HEAD',
	[int]   $Max  = 50,
	# Generated scaffold output and F# sources: the layout rules are written for hand-written C#.
	[string]$Exclude = '^Tests/(FSharp\.Scaffold|Tests\.T4)/|\.generated\.cs$|\.fs$',
	[int]   $SummaryRows = 300,
	[string[]]$FailOn = @()
)

$ErrorActionPreference = 'Stop'

# category -> rule text shown in the warning. Order is the report order.
$testRules = [ordered]@{
	chains                         = 'One call per line in a method chain (testing.md, Test layout rule 1).'
	continuationChains             = 'A continuation line carries a second call (testing.md, Test layout rule 1).'
	oneLineQueries                 = 'Query syntax: put each join / from on its own line (testing.md, Test layout rule 2).'
	attributePadding               = 'Padded attribute misses its neighbour''s column (code-design.md, column-aligned formatting).'
	memberSpacing                  = 'Leave a blank line between members.'
	regionBlocks                   = 'No #region in test code (testing.md, Test layout).'
	trailingWhitespace             = 'Trailing whitespace.'
	invisibleChars                 = 'Invisible or control character in source.'
	issueNamedMembers              = 'Name tests and types for the behaviour; put the issue in [Test(Description = ...)] (testing.md, Naming in a feature fixture).'
	cacheMissOutsideQueryCacheTest = 'GetCacheMissCount() needs [QueryCacheTest] (testing.md, Testing query cache HIT / MISS).'
	tracingWithoutDefault          = 'UseTracing callback does not call DataConnection.DefaultOnTraceConnection, so no baseline is written (testing.md, Baselines).'
	shouldlySubjectGates           = 'Gate ErrorMessage is the asserted expression, which CI never prints (testing.md, Gating an assertion failure).'
	keylessLocalTables             = 'CreateLocalTable on a keyless class fails on YDB (testing.md, YDB requires a primary key).'
	longColumnsOnAccess            = 'CreateLocalTable with a 64-bit integer column fails on Access (testing.md, Access has no 64-bit integer column).'
	narrowedWithoutReason          = 'Narrowed provider set without a // line naming why each excluded family is out (testing.md, State the reason at the attribute).'
	incompleteReasons              = 'The reason names none of the databases that run, or leaves some unnamed; say why each one is out (testing.md, State the reason at the attribute).'
	issueCitedExclusions           = 'Narrowed provider set whose reason cites an issue: a wrong result is gated with [ActiveIssue(<n>, Configurations = ...)], not excluded (testing.md).'
}
$styleRules = [ordered]@{
	misaligned_column      = 'Name column breaks the block''s alignment (code-design.md, column-aligned formatting).'
	trailing_whitespace    = 'Trailing whitespace.'
	mixed_indent           = 'Spaces before a tab in the indent.'
	three_plus_blank_lines = 'Three or more consecutive blank lines.'
}

function Invoke-Sweep([string]$Script, [string[]]$Arguments) {
	$out = & pwsh -NoProfile -File (Join-Path $PSScriptRoot $Script) @Arguments
	if ($LASTEXITCODE -ne 0) {
		[Console]::Error.WriteLine("$Script failed (exit $LASTEXITCODE): $($out -join "`n")")
		exit 1
	}
	return ($out -join "`n") | ConvertFrom-Json
}

function Format-Value([string]$s) {
	# GitHub workflow-command escaping for the message and property values.
	return $s.Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A').Replace(':', '%3A').Replace(',', '%2C')
}

$hits = [System.Collections.Generic.List[object]]::new()

$tests = Invoke-Sweep 'test-diff-sweep.ps1' @('-Repo', $Repo, '-Base', $Base, '-Ref', $Ref)
foreach ($category in $testRules.Keys) {
	foreach ($h in @($tests.$category)) {
		if ($null -eq $h) { continue }
		$hits.Add([pscustomobject]@{
			file     = ($h.file -replace '\\', '/')
			line     = $h.line
			category = $category
			rule     = $testRules[$category]
			text     = [string]($h.text ?? $h.name ?? $h.errorMessage ?? $h.attribute ?? '')
		})
	}
}

$style = Invoke-Sweep 'style-sweep.ps1' @('-Repo', $Repo, '-Base', $Base, '-Ref', $Ref)
foreach ($h in @($style.findings)) {
	if ($null -eq $h -or -not $styleRules.Contains([string]$h.kind)) { continue }
	$file = $h.path -replace '\\', '/'
	# Both sweeps report trailing whitespace under Tests/; keep the test sweep's entry.
	if ($h.kind -eq 'trailing_whitespace' -and @($hits | Where-Object { $_.category -eq 'trailingWhitespace' -and $_.file -eq $file -and $_.line -eq $h.line }).Count -gt 0) { continue }
	$hits.Add([pscustomobject]@{
		file     = $file
		line     = $h.line
		category = [string]$h.kind
		rule     = $styleRules[[string]$h.kind]
		text     = [string]($h.snippet ?? '')
	})
}

$hits = [System.Collections.Generic.List[object]]@($hits | Where-Object { $_.file -notmatch $Exclude })

$FailOn  = @($FailOn | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$failing = @($hits | Where-Object { $FailOn -contains $_.category })

# failing hits first, so the per-job annotation cap never hides them behind warnings
$shown = 0
foreach ($h in @($failing) + @($hits | Where-Object { $FailOn -notcontains $_.category })) {
	if ($shown -ge $Max) { break }
	$level = if ($FailOn -contains $h.category) { 'error' } else { 'warning' }
	$props = "file=$(Format-Value $h.file)"
	if ($h.line) { $props += ",line=$($h.line)" }
	$props += ",title=$(Format-Value "Layout: $($h.category)")"
	$msg = $h.rule.Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A')
	[Console]::Out.WriteLine("::$level $props::$msg")
	$shown++
}

$summary = [System.Text.StringBuilder]::new()
[void]$summary.AppendLine('### Layout sweep')
[void]$summary.AppendLine()
if ($hits.Count -eq 0) {
	# An empty diff is not a clean result: locally it usually means that the change is not committed yet. (#6912)
	$numstat  = @(git -C $Repo diff --numstat "$Base...$Ref")
	$diffRead = $LASTEXITCODE -eq 0
	$added    = ($numstat | ForEach-Object { ($_ -split "`t")[0] } | Where-Object { $_ -match '^\d+$' } | Measure-Object -Sum).Sum
	if ($diffRead -and -not $added) {
		[void]$summary.AppendLine("Nothing to sweep: $Ref adds no lines compared with $Base. Uncommitted changes are not read; pass the commit that ``git stash create`` prints as -Ref.")
	}
	else {
		[void]$summary.AppendLine('No layout hits on the lines this pull request adds.')
	}
}
else {
	[void]$summary.AppendLine("$($hits.Count) hit(s) on the lines this pull request adds. Each is a lead: read it before changing anything.")
	[void]$summary.AppendLine()
	[void]$summary.AppendLine('| File | Line | Check | Rule |')
	[void]$summary.AppendLine('|---|---|---|---|')
	foreach ($h in ($hits | Select-Object -First $SummaryRows)) {
		$rule = $h.rule.Replace('|', '\|')
		[void]$summary.AppendLine("| ``$($h.file)`` | $($h.line) | $($h.category) | $rule |")
	}
	if ($hits.Count -gt $SummaryRows) {
		[void]$summary.AppendLine()
		[void]$summary.AppendLine("…and $($hits.Count - $SummaryRows) more. Run ``.claude/scripts/ci-layout-annotations.ps1`` locally for the full list.")
	}
}

if ($env:GITHUB_STEP_SUMMARY) {
	Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $summary.ToString()
}
else {
	[Console]::Out.WriteLine($summary.ToString())
}

if ($failing.Count -gt 0) {
	[Console]::Error.WriteLine("$($failing.Count) hit(s) in failing categories ($($FailOn -join ', ')). Fix them: .claude/tools/chain-split splits one-line chains from a test-diff-sweep.ps1 report (testing.md -> Test layout).")
	exit 2
}

exit 0
