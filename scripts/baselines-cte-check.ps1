#!/usr/bin/env pwsh
<#
Check the column lists of every CTE in the baseline files that a PR adds or changes.

Why this script exists
----------------------
A PR that changes how CTE columns are registered rewrites thousands of near-identical baselines, and a reader samples
them. The faults such a change can make are mechanical, so this checks all of them (#6766: 12 035 CTEs in 4 912 files).

Checks, for each `WITH name (columns) AS (SELECT ...)`:
  duplicateColumnName   one name occurs twice in the column list (case-insensitive)
  lengthMismatch        the column list and the select list have a different length
  sourceColumnTwice     one plain column, `alias.column`, is selected twice. Not always a fault: two members can map one
                        column with different converters, so read the test before you report it

Not checked, only counted:
  withoutColumnList     files that have only CTEs without a column list, per provider. YDB (`$CTE_1 = SELECT ...`)
                        and ClickHouse write every CTE that way: read a sample of those files
  bodyNotSelect         CTEs whose body doesn't start with SELECT
  unparsed              CTEs with an unbalanced bracket or quote

Input (named parameters)
------------------------
  -Pr            <int>     PR number, used when -Ref is omitted
  -Ref           <string>  commit or ref in the baselines clone; default `origin/baselines/pr_<Pr>`. Pass the
                           `branchTip.sha` of `baselines-diff.ps1` to check the same files that it listed
  -Base          <string>  default `origin/master`; files are taken from `<Base>...<Ref>`
  -BaselinesPath <path>    default: the sibling `linq2db.baselines` clone (`Resolve-BaselinesClone`)

It doesn't fetch. About 20 seconds for 5 000 files.

Output (stdout, one JSON object)
--------------------------------
  { ok, ref, tip, base, files, ctes, withoutColumnList: { provider: files }, bodyNotSelect, unparsed,
    findings: [ { check, test, ctes, providers: [...], sampleFile, sample } ] }

Exit codes
----------
  0  the check ran; read `findings`
  1  bad input or a git failure (see stderr)
#>
[CmdletBinding()]
param(
    [int]$Pr,
    [string]$Ref,
    [string]$Base = 'origin/master',
    [string]$BaselinesPath
)

. "$PSScriptRoot/_shared.ps1"
$global:ScriptBaseName = 'baselines-cte-check'

if (-not $Ref) {
    if (-not $Pr) { Exit-WithError 'no ref to check' -NextAction 'pass -Pr <n> or -Ref <commit>' }
    $Ref = "origin/baselines/pr_$Pr"
}
$BaselinesPath = Resolve-BaselinesClone -Path $BaselinesPath
if (-not (Test-Path -LiteralPath $BaselinesPath)) { Exit-WithError "baselines clone not found: $BaselinesPath" -NextAction 'pass -BaselinesPath <path>' }
$repo = (Resolve-Path -LiteralPath $BaselinesPath).ProviderPath

$tipResult = Invoke-Git -ArgumentList @('rev-parse', '--verify', '--quiet', "$Ref^{commit}") -WorkingDirectory $repo
if (-not $tipResult.ok) { Exit-WithError "ref not found: $Ref" -NextAction 'fetch the baselines clone, or pass an existing -Ref' }
$tip = $tipResult.stdout.Trim()

$diff = Invoke-Git -ArgumentList @('diff', '--name-only', '--no-renames', '--diff-filter=AM', '-z', "$Base...$tip") -WorkingDirectory $repo
if (-not $diff.ok) { Exit-WithError "git diff $Base...$tip failed: $($diff.stderr)" }
$names = @($diff.stdout.Split([char]0, [StringSplitOptions]::RemoveEmptyEntries) | Where-Object { $_.EndsWith('.sql') })

# One process for all files. The sizes in the output are bytes, so it is read as bytes, not through Invoke-Process.
function Read-Blobs([string[]]$Paths) {
    $psi = [System.Diagnostics.ProcessStartInfo]::new('git')
    foreach ($a in '-C', $repo, 'cat-file', '--batch') { $psi.ArgumentList.Add($a) }
    $psi.RedirectStandardInput  = $true
    $psi.RedirectStandardOutput = $true
    $psi.UseShellExecute        = $false
    $psi.StandardInputEncoding  = [System.Text.UTF8Encoding]::new($false)
    $process = [System.Diagnostics.Process]::Start($psi)
    $buffer  = [System.IO.MemoryStream]::new()
    $reading = $process.StandardOutput.BaseStream.CopyToAsync($buffer)
    foreach ($p in $Paths) { $process.StandardInput.Write("${tip}:$p`n") }
    $process.StandardInput.Close()
    [void]$reading.GetAwaiter().GetResult()
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) { Exit-WithError "git cat-file exited with $($process.ExitCode)" }

    $bytes = $buffer.ToArray()
    $utf8  = [System.Text.UTF8Encoding]::new($false)
    $pos   = 0
    foreach ($p in $Paths) {
        $eol  = [Array]::IndexOf($bytes, [byte]10, $pos)
        $head = $utf8.GetString($bytes, $pos, $eol - $pos)
        if ($head -notmatch ' blob (\d+)$') { Exit-WithError "cannot read $p from ${tip}: $head" }
        $size = [int]$Matches[1]
        $utf8.GetString($bytes, $eol + 1, $size).TrimStart([char]0xFEFF)
        $pos = $eol + 1 + $size + 1
    }
}

# Quoted text and quoted names come first, so a bracket or a comma inside them is skipped.
$tokenRe  = [regex]::new('''[^'']*''|"[^"]*"|`[^`]*`|\[[^\]]*\]|[(),]|(?<=\s)FROM(?=\s)', 'Compiled')
$headerRe = [regex]::new('(?:\bWITH(?:\s+RECURSIVE)?\s+|\)\s*,\s*)(?:[\w$]+|"[^"]+"|`[^`]+`|\[[^\]]+\])\s*\(', 'Compiled')
$asRe     = [regex]::new('\G\s*AS\s*(?:(?:NOT\s+)?MATERIALIZED\s*)?\(', 'Compiled')
# the paging prefix is not a part of the first column
$selectRe = [regex]::new('\G\s*SELECT\s+(?:(?:DISTINCT|ALL)\s+)?(?:TOP\s*(?:\([^)]*\)|\d+)\s+)?(?:(?:SKIP|FIRST)\s+(?:\d+|[@:?]\w*)\s+)*', 'Compiled')
$plainRe  = [regex]::new('^(?:[\w$]+|"[^"]+"|`[^`]+`|\[[^\]]+\])\.(?:[\w$]+|"[^"]+"|`[^`]+`|\[[^\]]+\])$', 'Compiled')

# The comma-separated items from $Start to the bracket that closes the list, or to the FROM of a select list.
# End is the index of that bracket or FROM, -1 when the text ends first.
function Read-List([string]$Text, [int]$Start, [switch]$StopAtFrom) {
    $items = [System.Collections.Generic.List[string]]::new()
    $depth = 0
    $from  = $Start
    for ($m = $tokenRe.Match($Text, $Start); $m.Success; $m = $m.NextMatch()) {
        $end = $false
        switch -CaseSensitive ($m.Value) {
            '('    { $depth++ }
            ')'    { if ($depth -eq 0) { $end = $true } else { $depth-- } }
            ','    { if ($depth -eq 0) { $items.Add($Text.Substring($from, $m.Index - $from).Trim()); $from = $m.Index + 1 } }
            'FROM' { if ($depth -eq 0 -and $StopAtFrom) { $end = $true } }
        }
        if ($end) {
            $items.Add($Text.Substring($from, $m.Index - $from).Trim())
            return [pscustomobject]@{ Items = $items; End = $m.Index }
        }
    }
    return [pscustomobject]@{ Items = $items; End = -1 }
}

$found       = [ordered]@{}
$withoutList = [System.Collections.Generic.SortedDictionary[string, int]]::new([StringComparer]::Ordinal)
$ctes = 0; $bodyNotSelect = 0; $unparsed = 0

function Add-Finding([string]$Check, [string]$File, [string]$Sample) {
    $test = ($File.Substring($File.LastIndexOf('/') + 1) -replace '\(.*$', '') -replace '\.sql$', ''
    $key  = "$Check|$test"
    if (-not $found.Contains($key)) {
        $found[$key] = [ordered]@{ check = $Check; test = $test; ctes = 0; providers = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal); sampleFile = $File; sample = $Sample }
    }
    $found[$key].ctes++
    [void]$found[$key].providers.Add($File.Split('/')[0])
}

$texts = @()
if ($names.Count) { $texts = @(Read-Blobs $names) }
if ($texts.Count -ne $names.Count) { Exit-WithError "read $($texts.Count) texts for $($names.Count) files" }

for ($n = 0; $n -lt $names.Count; $n++) {
    $file = $names[$n]
    $text = $texts[$n]
    $listed = 0

    foreach ($m in $headerRe.Matches($text)) {
        $columns = Read-List $text ($m.Index + $m.Length)
        if ($columns.End -lt 0) { continue }
        $as = $asRe.Match($text, $columns.End + 1)
        # a function call after a bracket and a comma, not a CTE
        if (-not $as.Success) { continue }

        $listed++
        $ctes++
        $columnNames = @($columns.Items)
        $sample      = '(' + ($columnNames -join ', ') + ')'
        $unique      = [System.Collections.Generic.HashSet[string]]::new([string[]]$columnNames, [StringComparer]::OrdinalIgnoreCase)
        if ($unique.Count -ne $columnNames.Count) { Add-Finding 'duplicateColumnName' $file $sample }

        $select = $selectRe.Match($text, $as.Index + $as.Length)
        if (-not $select.Success) { $bodyNotSelect++; continue }
        $selected = Read-List $text ($select.Index + $select.Length) -StopAtFrom
        if ($selected.End -lt 0) { $unparsed++; continue }

        $items = @($selected.Items | ForEach-Object { ($_ -replace '\s+', ' ') -replace '(?i) as \S+$', '' })
        if ($items.Count -ne $columnNames.Count) { Add-Finding 'lengthMismatch' $file "$sample / $($items -join ', ')" }

        $twice = @($items | Where-Object { $plainRe.IsMatch($_) } | Group-Object -CaseSensitive | Where-Object Count -gt 1 | ForEach-Object Name)
        if ($twice.Count) { Add-Finding 'sourceColumnTwice' $file "${sample}: $($twice -join ', ')" }
    }

    if ($listed -eq 0 -and $text -cmatch '(?m)^(?:WITH\s|\$\w+ =\s+SELECT\s)') {
        $provider = $file.Split('/')[0]
        $withoutList[$provider] = $withoutList.ContainsKey($provider) ? $withoutList[$provider] + 1 : 1
    }
}

Write-JsonOutput ([ordered]@{
    ok                = $true
    ref               = $Ref
    tip               = $tip
    base              = $Base
    files             = $names.Count
    ctes              = $ctes
    withoutColumnList = $withoutList
    bodyNotSelect     = $bodyNotSelect
    unparsed          = $unparsed
    findings          = @($found.Values)
})
