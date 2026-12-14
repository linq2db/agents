#!/usr/bin/env pwsh
<#
Reader-side sweep of documentation pages: finds text that docfx publishes damaged without a warning, on the lines a
branch adds. `docs/build.ps1 -WarningsAsErrors` resolves links and xrefs inside the site and reports none of these.

Kinds
-----
  lostTag         a raw tag that is not HTML, such as `Nullable<T>` outside a code span: the page drops the `<T>`
  unbalancedCode  a run of backticks with no closing run of the same length in its paragraph, at most one per line. The
                  run named can be the last one only: the damage often starts earlier, at an escaped backtick
  doubledWord     the same word twice in a row outside code
  deadLink        an external link that answers 404 / 410 or whose host does not resolve (only with -Links)
  unverifiedLink  an external link that answers anything else but 200 (only with -Links); sites that refuse scripts
                  answer 403 here, so open it by hand

Usage
-----
    pwsh -NoProfile -File .claude/scripts/docs-page-sweep.ps1 [-Repo <dir>] [-Base <ref>] [-Ref <ref>] [-Links]
                                                              [-Paths <p>,<p>] [-OutFile <path>]

  -Repo   the linq2db checkout or worktree (default: current directory).
  -Base   compared against through the merge base (default: origin/master). For a stacked branch pass the parent branch.
  -Ref    a commit to sweep instead of the working tree.
  -Links  also request every distinct external link. Only counted, not requested: links to linq2db
          issues, pull requests and milestones (`issueLinks`; the release notes have 2,000), and to the live site
          (`siteLinks`; a page the branch adds is not there yet, so check that its file exists).
  -Paths  pathspecs to sweep (default: docs/source README.md CONTRIBUTING.md; only *.md files are read).

Output: { base, ref, files, findings: [{ path, kind, line, text }], counts: { <kind>: n }, links?: { requested, issueLinks, siteLinks } }.
A doubledWord hit is a lead to read; the other kinds are defects unless the page means it.

Measured on #6595: `-Ref eeabca1b1 -Links` lists its review's MIN002, MIN003 and NIT002 (4 lostTag, 4 unbalancedCode,
1 doubledWord, 3 deadLink) and two unbalancedCode the review missed (2.9.6, 5.0.0); `-Ref 3361d16ca -Links` lists only
those two, plus 3 unverifiedLink in both.

Exit codes: 0 = success (findings or not), 1 = hard failure.
#>

[CmdletBinding()]
param(
	[string]  $Repo = '.',
	[string]  $Base = 'origin/master',
	[string]  $Ref,
	[switch]  $Links,
	[string[]]$Paths = @('docs/source', 'README.md', 'CONTRIBUTING.md'),
	[string]  $OutFile
)

$global:ScriptBaseName = 'docs-page-sweep'
. "$PSScriptRoot/_shared.ps1"

# `pwsh -File ... -Paths a,b` binds one string.
$Paths = @($Paths | ForEach-Object { $_ -split ',' } | Where-Object { $_ })

$htmlTags = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
	'a', 'abbr', 'address', 'article', 'aside', 'audio', 'b', 'blockquote', 'br', 'button', 'caption', 'cite', 'code', 'col',
	'colgroup', 'dd', 'del', 'details', 'dfn', 'div', 'dl', 'dt', 'em', 'figcaption', 'figure', 'footer', 'form', 'h1', 'h2',
	'h3', 'h4', 'h5', 'h6', 'header', 'hr', 'i', 'iframe', 'img', 'input', 'ins', 'kbd', 'label', 'li', 'link', 'main', 'mark',
	'meta', 'nav', 'ol', 'option', 'p', 'path', 'picture', 'pre', 'q', 's', 'samp', 'script', 'section', 'select', 'small',
	'source', 'span', 'strong', 'style', 'sub', 'summary', 'sup', 'svg', 'table', 'tbody', 'td', 'template', 'textarea', 'tfoot',
	'th', 'thead', 'time', 'tr', 'u', 'ul', 'var', 'video'))

# A tag as CommonMark reads it. `<int, string>` is not one, so the page shows it.
$tagRx  = [regex]'(?<!\\)</?([A-Za-z][A-Za-z0-9-]*)(?:\s+[A-Za-z_:][\w.:-]*(?:\s*=\s*(?:"[^"]*"|''[^'']*''|[^\s"''=<>`]+))?)*\s*/?>'
$wordRx = [regex]'(?i)(?<![\p{L}\p{N}_])(\p{L}{2,})\s+\1(?![\p{L}\p{N}_])'
$urlRx  = [regex]'https?://[^\s<>"`\]]+'
$mark   = [string][char]1

# The body split into paragraphs: { line (1-based start), text }. Front matter and code fences are left out.
function Get-Paragraphs([string]$Body) {
	$out   = [System.Collections.Generic.List[object]]::new()
	$buf   = [System.Collections.Generic.List[string]]::new()
	$start = 0
	$fence = $null
	$lines = $Body -split "`n"
	$i     = 0
	if ($lines[0].Trim() -eq '---') {
		for ($i = 1; $i -lt $lines.Count -and $lines[$i].Trim() -ne '---'; $i++) { }
		$i++
	}
	for (; $i -le $lines.Count; $i++) {
		$line = if ($i -lt $lines.Count) { $lines[$i] } else { '' }
		$isFence = $line -match '^\s*(?:[-*+>]\s+|\d+[.)]\s+)*(`{3,}|~{3,})([^`]*)$'
		$run     = if ($isFence) { $Matches[1] } else { $null }
		$tail    = if ($isFence) { $Matches[2] } else { $null }
		if ($fence) {
			if ($isFence -and $run[0] -eq $fence[0] -and $run.Length -ge $fence.Length -and -not $tail.Trim()) { $fence = $null }
			continue
		}
		$breaks = $isFence -or -not $line.Trim() -or $line -match '^\s*(?:[-*+]\s|\d+[.)]\s|#{1,6}\s|\||>)'
		if ($breaks -and $buf.Count) {
			$out.Add([pscustomobject]@{ line = $start; text = $buf -join "`n" })
			$buf.Clear()
		}
		if ($isFence)          { $fence = $run; continue }
		if (-not $line.Trim()) { continue }
		if (-not $buf.Count)   { $start = $i + 1 }
		$buf.Add($line)
	}
	return , $out
}

# Replaces code spans with a placeholder of the same length; returns the text and the offsets of unclosed runs.
function Remove-CodeSpans([string]$Text) {
	$chars = $Text.ToCharArray()
	$open  = [System.Collections.Generic.List[int]]::new()
	$runs  = @([regex]::Matches($Text, '(?<!`)`+(?!`)') | Where-Object { $_.Index -eq 0 -or $Text[$_.Index - 1] -ne '\' })
	for ($r = 0; $r -lt $runs.Count; $r++) {
		$close = -1
		for ($n = $r + 1; $n -lt $runs.Count; $n++) { if ($runs[$n].Length -eq $runs[$r].Length) { $close = $n; break } }
		if ($close -lt 0) { $open.Add($runs[$r].Index); continue }
		for ($c = $runs[$r].Index; $c -lt $runs[$close].Index + $runs[$close].Length; $c++) { if ($chars[$c] -ne "`n") { $chars[$c] = [char]1 } }
		$r = $close
	}
	return @{ text = [string]::new($chars); open = $open }
}

$repoPath = (Resolve-Path -LiteralPath $Repo).Path
$target   = if ($Ref) { $Ref } else { 'HEAD' }
$mb = Invoke-Git -ArgumentList @('merge-base', $Base, $target) -WorkingDirectory $repoPath
if (-not $mb.ok) { Exit-WithError "merge-base $Base $target failed: $($mb.error)" }
$mergeBase = $mb.stdout.Trim()

$diffArgs = @('diff', '--unified=0', '--no-color', '--diff-filter=AMR', $mergeBase)
if ($Ref) { $diffArgs += $Ref }
$diffArgs += '--'
$diffArgs += $Paths
$diff = Invoke-Git -ArgumentList $diffArgs -WorkingDirectory $repoPath
if (-not $diff.ok) { Exit-WithError "git diff failed: $($diff.error)" }

$hunks      = ConvertFrom-UnifiedDiffHunks -DiffText $diff.stdout
$findings   = [System.Collections.Generic.List[object]]::new()
$urls       = [ordered]@{}
$issueLinks = 0
$siteLinks  = 0
$files      = 0

foreach ($path in @($hunks.Keys | Sort-Object)) {
	if ($path -notmatch '\.md$') { continue }
	$ranges = @($hunks[$path])
	if ($ranges.Count -eq 0) { continue }

	if ($Ref) {
		$show = Invoke-Git -ArgumentList @('show', "${Ref}:$path") -WorkingDirectory $repoPath
		if (-not $show.ok) { Exit-WithError "git show ${Ref}:$path failed: $($show.error)" }
		$body = $show.stdout
	} else {
		$full = Join-Path $repoPath $path
		if (-not (Test-Path -LiteralPath $full)) { continue }
		$body = [System.IO.File]::ReadAllText($full)
	}
	$files++

	foreach ($p in (Get-Paragraphs (($body -replace "`r`n", "`n").TrimStart([char]0xFEFF)))) {
		$code = Remove-CodeSpans $p.text
		$hits = [System.Collections.Generic.List[object]]::new()
		foreach ($at in $code.open) { $hits.Add(@('unbalancedCode', $at, 60)) }
		foreach ($m in $tagRx.Matches($code.text)) {
			$name = $m.Groups[1].Value
			if (-not $htmlTags.Contains($name)) { $hits.Add(@('lostTag', $m.Index, $m.Length)) }
		}
		# attributes repeat words (`class="btn btn-link"`), so tags are blanked first
		$prose = $tagRx.Replace($code.text, { param($m) $mark * $m.Length })
		foreach ($m in $wordRx.Matches($prose)) { $hits.Add(@('doubledWord', $m.Index, $m.Length)) }

		$seen = @{}
		foreach ($h in $hits) {
			$line = $p.line + ($p.text.Substring(0, $h[1]) -split "`n").Count - 1
			if (-not (Test-RangeInHunks -Hunks $ranges -Line $line -LineEnd $line)) { continue }
			if ($h[0] -eq 'unbalancedCode') { if ($seen[$line]) { continue }; $seen[$line] = $true }
			$from = [Math]::Max(0, $h[1] - 30)
			$text = $p.text.Substring($from, [Math]::Min($p.text.Length - $from, $h[1] - $from + $h[2] + 10)) -replace '\s+', ' '
			$findings.Add([pscustomobject][ordered]@{ path = $path; kind = $h[0]; line = $line; text = $text })
		}

		foreach ($m in $urlRx.Matches($code.text.Replace($mark, '`'))) {
			$line = $p.line + ($p.text.Substring(0, $m.Index) -split "`n").Count - 1
			if (-not (Test-RangeInHunks -Hunks $ranges -Line $line -LineEnd $line)) { continue }
			$url = $m.Value.TrimEnd('.', ',', ';', ':', "'", '*')
			# `[text](url)`: the closing parenthesis is not part of the target unless the URL opened one
			while ($url.Contains(')') -and ($url.Split(')').Count -gt $url.Split('(').Count)) { $url = $url.Substring(0, $url.LastIndexOf(')')).TrimEnd('.', ',', ';') }
			if ($url -match '^https://github\.com/linq2db/linq2db/(issues|pull|milestone)/\d+') { $issueLinks++; continue }
			if ($url -match '^https://linq2db\.github\.io/') { $siteLinks++; continue }
			if (-not $urls.Contains($url)) { $urls[$url] = @{ path = $path; line = $line } }
		}
	}
}

if ($Links) {
	$answers = @($urls.Keys) | ForEach-Object -ThrottleLimit 6 -Parallel {
		$url    = $_
		$status = 'error'
		# some servers refuse HEAD, so anything but 200 is asked again with GET
		foreach ($method in 'Head', 'Get') {
			try { $status = [string][int](Invoke-WebRequest $url -Method $method -SkipHttpErrorCheck -TimeoutSec 40 -MaximumRedirection 10 -UserAgent 'Mozilla/5.0').StatusCode }
			catch [System.Net.Http.HttpRequestException] { $status = if ("$_" -match 'No such host|not known') { 'no such host' } else { 'error' } }
			catch { $status = 'error' }
			if ($status -eq '200') { break }
		}
		[pscustomobject]@{ url = $url; status = $status }
	}
	foreach ($a in @($answers | Where-Object status -ne '200' | Sort-Object url)) {
		$kind = if ($a.status -in '404', '410', 'no such host') { 'deadLink' } else { 'unverifiedLink' }
		$findings.Add([pscustomobject][ordered]@{ path = $urls[$a.url].path; kind = $kind; line = $urls[$a.url].line; text = "$($a.status) $($a.url)" })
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
if ($Links) { $result.links = [ordered]@{ requested = $urls.Count; issueLinks = $issueLinks; siteLinks = $siteLinks } }

Write-JsonOutput -InputObject $result -OutFile $OutFile -Summary ([ordered]@{ files = $files; findings = $findings.Count })
