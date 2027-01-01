#!/usr/bin/env pwsh
#requires -Version 7
<#
Search every open repository security advisory, its comments included, for a regular expression.

Why this script exists
----------------------
A bug found during other work must be matched against every open advisory before it goes into a public issue
(create-issue, step 2). Titles and descriptions are not enough: the technical details are in the comments, which take one
request per advisory. This script reads them all in parallel, retries failed requests, and prints only the advisories that
match.

Invoke directly via the PowerShell tool, with run_in_background:

    .claude/scripts/advisory-search.ps1 -Pattern '<function>|<file name>|<kind of fault>'

Search for the function, its file and the kind of fault, not for your title. Leave out common API and SQL names (string.Join,
Coalesce): the sample programs of the advisories use them, and about 70 of 222 advisories matched that way (#6450). A match is a
lead: read that advisory's comments before deciding whether the root cause is the same.

The output is undisclosed. Don't copy it into the corpus, a public issue or a pull request. The script writes nothing to disk.

Contract
--------
  -Pattern  <string>  required; .NET regular expression, case-insensitive, matched line by line
  -MaxLines <int>     matching lines to print per advisory, default 4
  -Throttle <int>     parallel requests, default 24
  -Repo     <string>  default 'linq2db/linq2db'

Output: one JSON object on stdout.

  {
    "ok": true, "open": 3, "searched": 3,
    "failed": [],
    "matches": [ { "id": "GHSA-...", "state": "triage", "severity": "low", "title": "...", "lineCount": 7, "lines": [ "..." ] } ]
  }

"Open" is every state except published and closed. `ok: false` with exit code 2 means that some comments could not be read:
those advisories are not searched, which is not "no match". Run it again.
#>

[CmdletBinding()]
param(
	[Parameter(Mandatory)][string] $Pattern,
	[ValidateRange(1, 100)][int]   $MaxLines = 4,
	[ValidateRange(1, 32)][int]    $Throttle = 24,
	[string] $Repo = 'linq2db/linq2db'
)

$ErrorActionPreference = 'Stop'

$global:ScriptBaseName = 'advisory-search'
. "$PSScriptRoot/_shared.ps1"

try { [void][regex]::new($Pattern) }
catch { Exit-WithError "invalid -Pattern: $($_.Exception.InnerException.Message)" -NextAction 'pass a valid .NET regular expression' }

$list = Invoke-GhRead -ArgumentList @(
	'api', "repos/$Repo/security-advisories?per_page=100", '--paginate',
	'--jq', '.[] | select(.state != "published" and .state != "closed") | {ghsa_id, state, severity, summary, description}'
)

if (-not $list.ok) { Exit-WithError "listing the advisories of $Repo failed: $($list.error)" }

$open = @(foreach ($line in $list.stdout -split '\r?\n') { if ($line) { $line | ConvertFrom-Json } })

$results = @($open | ForEach-Object -ThrottleLimit $Throttle -Parallel {
	$advisory = $_
	$comments = @()
	$read     = $false

	foreach ($attempt in 1..4) {
		$comments = @(gh api "repos/$using:Repo/security-advisories/$($advisory.ghsa_id)/comments" --paginate --jq '.[].body' 2>$null)
		if ($LASTEXITCODE -eq 0) { $read = $true; break }
		Start-Sleep -Seconds (2 * $attempt)
	}

	$text = @("$($advisory.summary)" -split '\r?\n') + @("$($advisory.description)" -split '\r?\n') + $(if ($read) { $comments })

	[pscustomobject]@{
		Advisory = $advisory
		Read     = $read
		Hits     = @($text | Where-Object { $_ -match $using:Pattern } | ForEach-Object { $_.Trim() } | Select-Object -Unique)
	}
})

$failed  = @($results | Where-Object { -not $_.Read } | ForEach-Object { $_.Advisory.ghsa_id })
$found   = @($results | Where-Object { $_.Hits.Count -gt 0 } | Sort-Object { $_.Advisory.ghsa_id } | ForEach-Object {
	[ordered]@{
		id        = $_.Advisory.ghsa_id
		state     = $_.Advisory.state
		severity  = $_.Advisory.severity
		title     = $_.Advisory.summary
		lineCount = $_.Hits.Count
		lines     = @($_.Hits | Select-Object -First $MaxLines | ForEach-Object { $_.Substring(0, [Math]::Min(260, $_.Length)) })
	}
})

Write-JsonOutput ([ordered]@{
	ok       = $failed.Count -eq 0
	open     = $open.Count
	searched = $results.Count - $failed.Count
	failed   = $failed
	matches  = $found
})

if ($failed.Count -gt 0) { exit 2 }
