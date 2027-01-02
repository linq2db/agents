#!/usr/bin/env pwsh
# Work-plan scaffolding and validation.
#
#   -Action init       scaffold .claude/plans/<key>/plan.md from the template
#   -Action validate   schema completeness; ok=false with per-block errors (-Done: the exit check —
#                      a still-pending gate and a TO-n with no test named in G-01 become errors;
#                      -Summary: counts and errors only; with reconcile, counts instead of the authorized / covered lists)
#   -Action gates      derive the applicable definition-of-done gate subset from P6
#   -Action reconcile  report changed files that no P6 edit-point authorizes
#   -Action gap-report render .claude/plans/<key>/gaps.md as counts + dominant class
#   -Action section    read the plan by P-block: no -Section / -Match lists every block's id, heading and
#                      line range; -Section P10,P11 returns those blocks' lines; -Match <regex> returns the
#                      text around each hit (-Context chars either side), in -Section's blocks or the whole
#                      plan. Lines are cut into -MaxLineChars chunks (L<n>: / L<n>+:), so a persisted result
#                      pages with Read
#
# Schema and block semantics: .claude/docs/work-plan.md
#
# The plan lives in the corpus submodule, so every path here resolves relative to
# this script, never to the caller's working directory — a worktree has its own
# .claude/ checkout and the plan must land in the one the caller is actually using.

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('init', 'validate', 'gates', 'reconcile', 'gap-report', 'section')]
    [string] $Action,

    [string] $Key,
    [ValidateSet('S', 'M', 'L')]
    [string] $Tier = 'M',
    [string] $Title,
    [string] $Branch,
    [string] $Base = 'origin/master',

    # Where the *code* lives. Defaults to the clone that owns this corpus, but branch work
    # happens in a worktree (agent-rules -> Creating a new branch), and the plan lives in the
    # corpus either way -- so without this, -Reconcile diffs a tree that has none of the changes
    # and reports a clean zero.
    [string] $RepoRoot,

    # reconcile only: the ref whose changes are reconciled. A review reads a PR from the primary clone without
    # checking it out, so pass the fetched PR ref (origin/pr/<n>); the working tree is consulted only for HEAD.
    [string] $Head = 'HEAD',

    [switch] $Force,

    # validate only: the exit check run before the diff's adversarial read (definition-of-done G-09). An amend
    # mid-implementation legitimately has pending gates, so without it they stay warnings.
    [switch] $Done,

    # validate only: emit counts and errors, not the edit-point list or the warnings — a Tier L plan's full output
    # overflows a tool-output cap.
    [switch] $Summary,

    # section only: block ids (-File hands 'P10,P11' over as one string, the PowerShell tool as an array; both work), a case-insensitive
    # regex, the characters kept either side of a hit, and the chunk size for long lines (0 = no cut).
    [string[]] $Section,
    [string] $Match,
    [int] $Context = 240,
    [int] $MaxLineChars = 1500,

    # Directory holding <key>/plan.md. Defaults to the corpus plans/ folder. Embargoed work keeps its plan in a
    # gitignored folder instead (work-plan SKILL -> Embargoed work), because the corpus is public.
    [string] $PlansRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. "$PSScriptRoot/_shared.ps1"

$global:ScriptBaseName = 'work-plan'

$CorpusRoot   = (Resolve-Path "$PSScriptRoot/..").Path
$PlansRoot    = if ($PlansRoot) { [IO.Path]::GetFullPath($PlansRoot) } else { Join-Path $CorpusRoot 'plans' }
$TemplatePath = Join-Path $CorpusRoot 'docs/work-plan-template.md'

# ---------------------------------------------------------------- helpers

function Get-RepoRoot {
    # The linq2db checkout that owns this corpus: one level above .claude/.
    return (Resolve-Path "$CorpusRoot/..").Path
}

function Get-CurrentBranch {
    param([string] $RepoRoot)
    $r = Invoke-Process -FilePath 'git' -ArgumentList @('-C', $RepoRoot, 'rev-parse', '--abbrev-ref', 'HEAD')
    if (-not $r.ok) { return $null }
    return $r.stdout.Trim()
}

# The fold-in check reads the plan's branch, which the clone it runs from need not have checked out: run from the
# primary clone, HEAD is master (#5708 round-4 ledger: the check named a master commit). An explicit -Head wins;
# otherwise the worktree that has the plan's Branch checked out, then the branch ref itself.
function Resolve-PlanBranchHead {
    param([string] $RepoRoot, [string[]] $Lines)
    if ([string]::IsNullOrWhiteSpace($RepoRoot)) { return $null }
    $planBranch = $null
    foreach ($l in $Lines) { if ($l -match '\*\*Branch:\*\*\s*([^\s`]+)') { $planBranch = $Matches[1]; break } }
    if ($Head -ne 'HEAD' -or [string]::IsNullOrWhiteSpace($planBranch) -or (Get-CurrentBranch -RepoRoot $RepoRoot) -eq $planBranch) {
        return [pscustomobject]@{ root = $RepoRoot; head = $Head; branch = $planBranch; missing = $false }
    }
    $wt = Invoke-Process -FilePath 'git' -ArgumentList @('-C', $RepoRoot, 'worktree', 'list', '--porcelain')
    if ($wt.ok) {
        $path = $null
        foreach ($w in ($wt.stdout -split "`n")) {
            $w = $w.Trim()
            if ($w.StartsWith('worktree ')) { $path = $w.Substring(9) }
            elseif ($w -eq "branch refs/heads/$planBranch" -and $path) {
                return [pscustomobject]@{ root = $path; head = 'HEAD'; branch = $planBranch; missing = $false }
            }
        }
    }
    foreach ($ref in @("refs/heads/$planBranch", "refs/remotes/origin/$planBranch")) {
        $v = Invoke-Process -FilePath 'git' -ArgumentList @('-C', $RepoRoot, 'rev-parse', '--verify', '--quiet', $ref)
        if ($v.ok -and -not [string]::IsNullOrWhiteSpace($v.stdout)) {
            return [pscustomobject]@{ root = $RepoRoot; head = $ref; branch = $planBranch; missing = $false }
        }
    }
    return [pscustomobject]@{ root = $RepoRoot; head = $Head; branch = $planBranch; missing = $true }
}

function ConvertTo-Key {
    param([string] $BranchName)
    if ([string]::IsNullOrWhiteSpace($BranchName)) { return $null }
    return ($BranchName -replace '[/\\]', '-').Trim()
}

function Resolve-Key {
    param([string] $Explicit, [string] $RepoRoot)
    if (-not [string]::IsNullOrWhiteSpace($Explicit)) { return (ConvertTo-Key $Explicit) }
    $b = Get-CurrentBranch -RepoRoot $RepoRoot
    if ([string]::IsNullOrWhiteSpace($b) -or $b -eq 'HEAD') {
        Exit-WithError -Message 'cannot derive a plan key: not on a named branch' `
                       -NextAction 'pass -Key <branch-or-key>'
    }
    if ($b -in @('master', 'main')) {
        Exit-WithError -Message "refusing to derive a plan key from '$b'" `
                       -NextAction 'create a work branch first, or pass -Key <key> explicitly'
    }
    return (ConvertTo-Key $b)
}

function Get-PlanPath {
    param([string] $PlanKey)
    return (Join-Path (Join-Path $PlansRoot $PlanKey) 'plan.md')
}

function Read-PlanLines {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        Exit-WithError -Message "no plan at $Path" -NextAction 'run -Action init first'
    }
    return @([System.IO.File]::ReadAllLines($Path))
}

# Split the plan into ordered blocks: @{ id = 'P7'; heading = '...'; lines = @() }
function Split-PlanBlocks {
    param([string[]] $Lines)
    $blocks  = @()
    $current = $null
    foreach ($line in $Lines) {
        if ($line -match '^##\s+(P\d+)\b(.*)$') {
            if ($null -ne $current) { $blocks += $current }
            $current = [ordered]@{ id = $Matches[1]; heading = $Matches[2].Trim(); lines = @() }
        }
        elseif ($null -ne $current) {
            $current.lines += $line
        }
    }
    if ($null -ne $current) { $blocks += $current }
    return @($blocks)
}

function Get-Block {
    param($Blocks, [string] $Id)
    foreach ($b in $Blocks) { if ($b.id -eq $Id) { return $b } }
    return $null
}

# Content bullets of a block, ignoring blanks, comments and placeholders.
function Get-BlockRows {
    param($Block)
    if ($null -eq $Block) { return @() }
    $rows = @()
    foreach ($l in $Block.lines) {
        $t = $l.Trim()
        if ($t -eq '') { continue }
        if ($t.StartsWith('<!--')) { continue }
        if ($t -match '^_None') { continue }
        if ($t -match '^_Not yet') { continue }
        $rows += $t
    }
    return @($rows)
}

function Test-BlockHasContent {
    # A single-row block returns unwrapped, and `.Count` on a bare string throws
    # under StrictMode — wrap before counting.
    param($Block)
    return (@(Get-BlockRows -Block $Block).Count -gt 0)
}

# ---------------------------------------------------------------- init

function Invoke-Init {
    param([string] $PlanKey, [string] $RepoRoot)

    if (-not (Test-Path -LiteralPath $TemplatePath)) {
        Exit-WithError -Message "template not found at $TemplatePath"
    }

    $planPath = Get-PlanPath -PlanKey $PlanKey
    if ((Test-Path -LiteralPath $planPath) -and -not $Force) {
        Exit-WithError -Message "a plan already exists at $planPath" `
                       -NextAction 'amend the existing plan instead of re-initialising, or pass -Force to overwrite'
    }

    $raw   = [System.IO.File]::ReadAllText($TemplatePath)
    $start = $raw.IndexOf('<!-- TEMPLATE-BEGIN -->')
    $end   = $raw.IndexOf('<!-- TEMPLATE-END -->')
    if ($start -lt 0 -or $end -lt 0 -or $end -le $start) {
        Exit-WithError -Message 'template markers missing or malformed in work-plan-template.md'
    }
    $start = $start + '<!-- TEMPLATE-BEGIN -->'.Length
    $body  = $raw.Substring($start, $end - $start).Trim()

    $branchName = $Branch
    if ([string]::IsNullOrWhiteSpace($branchName)) {
        $branchName = Get-CurrentBranch -RepoRoot $RepoRoot
    }
    $planTitle = $Title
    if ([string]::IsNullOrWhiteSpace($planTitle)) { $planTitle = $PlanKey }

    $body = $body.Replace('{{KEY}}', $PlanKey)
    $body = $body.Replace('{{TITLE}}', $planTitle)
    $body = $body.Replace('{{TIER}}', $Tier)
    $body = $body.Replace('{{BRANCH}}', ($branchName ?? '—'))

    # Tier S carries only P1/P2/P6/P9 — drop the (M/L) blocks rather than
    # shipping a plan full of empty headings.
    $dropped = @()
    if ($Tier -eq 'S') {
        $keep    = @('P1', 'P2', 'P6', 'P9')
        $lines   = @($body -split "`n")
        $out     = @()
        $skip    = $false
        foreach ($l in $lines) {
            if ($l -match '^##\s+(P\d+)\b') {
                $id   = $Matches[1]
                $skip = ($keep -notcontains $id)
                if ($skip) { $dropped += $id }
            }
            if (-not $skip) { $out += $l }
        }
        $body = ($out -join "`n").TrimEnd()

        # P8 is gone, so a criterion maps to the gate that observes it.
        $body = $body.Replace('each maps to a TO-n in P8', 'each maps to the G-nn gate in P9 that observes it')
        $body = $body.Replace('→ TO-1', '→ G-01')
    }

    $dir = Split-Path -Parent $planPath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($planPath, $body + "`n", (New-Object System.Text.UTF8Encoding $false))

    Write-JsonOutput ([ordered]@{
        ok           = $true
        action       = 'init'
        key          = $PlanKey
        tier         = $Tier
        path         = $planPath
        branch       = $branchName
        droppedBlocks = @($dropped)
        nextAction   = 'fill every `fill:` marker, then run -Action validate'
    })
}

# ---------------------------------------------------------------- validate

function Invoke-Validate {
    param([string] $PlanKey, [string] $RepoRoot)

    $planPath = Get-PlanPath -PlanKey $PlanKey
    $lines    = Read-PlanLines -Path $planPath
    $blocks   = Split-PlanBlocks -Lines $lines
    $present  = @($blocks | ForEach-Object { $_.id })

    $errors   = @()
    $warnings = @()

    # Header: tier + status.
    $planTier   = $null
    $planStatus = $null
    foreach ($l in $lines) {
        if ($l -match '\*\*Tier:\*\*\s*([SML])\b')            { $planTier   = $Matches[1] }
        if ($l -match '\*\*Status:\*\*\s*([A-Za-z-]+)')        { $planStatus = $Matches[1] }
        if ($null -ne $planTier -and $null -ne $planStatus)    { break }
    }
    if ($null -eq $planTier) {
        $errors += 'header: no `**Tier:** S|M|L` found on the metadata line'
        $planTier = 'M'
    }

    # Unfilled markers.
    $fillCount = 0
    foreach ($l in $lines) { if ($l -match '<!--\s*fill:') { $fillCount++ } }
    if ($fillCount -gt 0) {
        # Single-quoted: a backtick before a letter is an escape in a
        # double-quoted string, so "`fill:`" would emit a form-feed.
        $errors += ('{0} unfilled fill: marker(s) remain - a filled block deletes its marker' -f $fillCount)
    }

    # Required blocks per tier.
    $required = @('P1', 'P2', 'P6', 'P9')
    if ($planTier -ne 'S') {
        $required = @('P1', 'P2', 'P3', 'P4', 'P5', 'P6', 'P7', 'P8', 'P9', 'P10', 'P11', 'P12')
    }
    foreach ($id in $required) {
        if ($present -notcontains $id) { $errors += "$id : block missing (required at Tier $planTier)" }
    }

    # P1/P2/P6 must actually say something.
    foreach ($id in @('P1', 'P2', 'P6')) {
        $b = Get-Block -Blocks $blocks -Id $id
        if ($null -ne $b -and -not (Test-BlockHasContent -Block $b)) {
            $errors += "$id : block is empty"
        }
    }

    # P2 rows are SC-n and should name a TO-n that P8 defines; Tier S has no P8, so a G-nn gate instead.
    $p2      = Get-Block -Blocks $blocks -Id 'P2'
    $p8Ids   = @(Get-BlockRows -Block (Get-Block -Blocks $blocks -Id 'P8') |
        Where-Object { $_ -match '^-\s*[*_]{0,2}(TO-\d+)' } | ForEach-Object { $Matches[1] })
    foreach ($row in (Get-BlockRows -Block $p2)) {
        if ($row -notmatch 'SC-\d+') { $errors += "P2 : row does not carry an SC-n id -- $row" }
        elseif ($planTier -eq 'S') {
            if ($row -match 'TO-\d+')       { $warnings += "P2 : SC row names a TO-n, but Tier S has no P8 -- map it to a G-nn gate -- $row" }
            elseif ($row -notmatch 'G-\d+') { $warnings += "P2 : SC row names no G-nn gate (Tier S has no P8) -- $row" }
        }
        elseif ($row -notmatch 'TO-\d+') { $warnings += "P2 : SC row names no TO-n obligation -- $row" }
        else {
            foreach ($m in [regex]::Matches($row, 'TO-\d+')) {
                if ($p8Ids -notcontains $m.Value) { $warnings += "P2 : SC row names $($m.Value), which P8 does not define -- $row" }
            }
        }
    }

    # P4: no OPEN row survives approval.
    $p4 = Get-Block -Blocks $blocks -Id 'P4'
    foreach ($row in (Get-BlockRows -Block $p4)) {
        # -cmatch, not -match: PowerShell compares case-insensitively by default, so the plain English
        # word "open" in a row's prose ("the open #5788 branch reserves ...") reads as the OPEN marker
        # and fails an otherwise-resolved unknown. The marker is uppercase by schema.
        if ($row -cmatch '\bOPEN\b') { $errors += "P4 : an OPEN unknown may not survive approval -- $row" }
        elseif ($row -match '^-\s' -and $row -notmatch 'resolved-by') {
            $errors += "P4 : row ends in neither `resolved-by ...` nor OPEN -- $row"
        }
    }

    # P6 rows: E-n <path> — what changes.
    $p6         = Get-Block -Blocks $blocks -Id 'P6'
    $editPoints = @()
    # Only bullet rows are edit-points. A block may also carry explanatory prose
    # -- a note on why something was dropped, a scoping caveat -- and demanding
    # an E-n id from a paragraph produces a diagnostic that reads as a malformed
    # edit-point. Same shape as the P8 rule below.
    # An edit-point row *leads* with its E-n id. A bullet that doesn't is prose --
    # a dropped-scope note, a caveat -- and demanding an id from it produces a
    # diagnostic that reads as a malformed edit-point. Same rule as P8's TO-n.
    foreach ($row in (Get-BlockRows -Block $p6)) {
        if ($row -notmatch '^-\s*[*_]{0,2}E-\d+') { continue }
        if ($row -match '`([^`]+)`') { $editPoints += $Matches[1] }
        else { $warnings += "P6 : row names no backticked path -- $row" }
    }
    if ($editPoints.Count -eq 0) { $errors += 'P6 : no edit-point row found (a row must lead with `- E-<n>`)' }

    # Tier S is for three files at most. Every path of a row counts: one row can hold two. (#6830: four files at Tier S,
    # and the three review findings all sat in what P7 and P8 would have asked.)
    if ($planTier -eq 'S') {
        $tierFiles = @(Get-BlockRows -Block $p6 | Where-Object { $_ -match '^-\s*[*_]{0,2}E-\d+' } |
            ForEach-Object { [regex]::Matches($_, '`((?:[^`:/\s]+/)+[^`:/\s]+\.\w+)(?=[`:])') } |
            ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        if ($tierFiles.Count -gt 3) {
            $warnings += "P6 : a Tier S plan names $($tierFiles.Count) files, and the tier is for three at most -- take Tier M (work-plan.md, the tier table)"
        }
    }

    # P7 rows each carry exactly one verdict.
    $p7 = Get-Block -Blocks $blocks -Id 'P7'
    foreach ($row in (Get-BlockRows -Block $p7)) {
        if ($row -notmatch '^-\s') { continue }
        $hasVerdict = ($row -match 'covered by E-\d+') -or
                      ($row -match 'deferred:') -or
                      ($row -match 'out-of-scope') -or
                      ($row -match 'Localized\b.*searched')
        if (-not $hasVerdict) {
            $errors += "P7 : row carries no verdict (covered by E-n | deferred: <reason> | out-of-scope | Localized - searched ...) -- $row"
        }
        if ($row -match '^\-\s*Localized' -and $row -notmatch 'searched') {
            $errors += "P7 : a bare 'Localized' with no named search is invalid -- $row"
        }
        # work-plan.md -> P7: an unprobed deferral is an open P4 question, and a borrowed owner has to name the item
        # (#6755 MAJ001). A P10 L-n accepts the limit in writing, so a row naming one is settled.
        if ($row -match '(?i)deferred:(.*)$') {
            $reason = $Matches[1]
            if ($reason -match '(?i)\b(unprobed|not (been )?probed|reasoned)\b' -and $row -notmatch '\bL-\d+\b') {
                $warnings += "P7 : deferred without a probe -- probe it as a P4 row, or name the P10 L-n that accepts the limit -- $row"
            }
            if ($reason -match '(?i)\bowner as the (row|one|item)s? above\b' -and $reason -notmatch '#\d+') {
                $warnings += "P7 : borrows the owner of another row -- cite the issue, and check that it names this item -- $row"
            }
        }
    }

    # P8 rows declare a proof mode.
    $p8 = Get-Block -Blocks $blocks -Id 'P8'
    # Only rows that *lead* with a TO-n id are obligations. A prose bullet that
    # merely references one (a symmetry note, a gating caveat) is not, and must
    # not be asked for a proof mode. Emphasis markers are tolerated on both the
    # id and the mode -- `- **TO-1** ... proof: **red-green**` is valid, and
    # rejecting it produces a diagnostic that reads as a missing declaration.
    # Amendment dates, for rules that apply only to amendments from a cutoff on.
    $amendDates = @{}
    $p11ForDates = Get-Block -Blocks $blocks -Id 'P11'
    if ($null -ne $p11ForDates) {
        foreach ($l in $p11ForDates.lines) {
            if ($l -match '^-\s+(?:\*\*)?(A-\d+)\b[^(\n]*\((\d{4}-\d{2}-\d{2})') { $amendDates[$Matches[1]] = $Matches[2] }
        }
    }

    foreach ($row in (Get-BlockRows -Block $p8)) {
        if ($row -notmatch '^-\s*[*_]{0,2}TO-\d+') { continue }
        if ($row -notmatch 'proof:\s*[*_]{0,2}\s*(red.{0,3}green|control|characterization)') {
            $errors += "P8 : row declares no proof mode (red-green | control | characterization) -- $row"
        }
        # A bad Edit can splice the next bullet onto this one; the merged row still has a proof mode (#6197 A-8).
        # Both fields must repeat: a per-arm `— proof:` alone is legitimate (issue-6099 TO-7).
        if ([regex]::Matches($row, '— proof:').Count -gt 1 -and [regex]::Matches($row, '— providers:').Count -gt 1) {
            $warnings += "P8 : row carries two '— providers:' and two '— proof:' fields -- two bullets merged? -- $row"
        }
        # work-plan.md -> P8: an unscoped obligation defaults to SQLite and the types its author thought of.
        # An amendment's obligation is the one a review round then finds red on an unrun provider (#5959 rounds
        # 4 and 7), so for amendments from 2026-10-21 the scope is required.
        if ($row -notmatch 'providers:') {
            $msg = "P8 : row names no providers: scope -- $row"
            $byAmendment = [regex]::Matches($row, '\bA-\d+\b') | Where-Object { $amendDates[$_.Value] -ge '2026-10-21' }
            if ($byAmendment) { $errors += $msg } else { $warnings += $msg }
        }
        # work-plan.md -> P9 G-01: a family left to CI needs its reason; "every other provider (CI)" names none
        # (#5969 A-13: Firebird had a stopped container and went red on the next review's CI).
        elseif ($row -match '(?i)\bevery other provider\b[^—]*\bCI\b') {
            $msg = "P8 : row leaves 'every other provider' to CI -- name the container providers left out and why (work-plan.md -> P9 G-01) -- $row"
            $byAmendment = [regex]::Matches($row, '\bA-\d+\b') | Where-Object { $amendDates[$_.Value] -ge '2026-11-17' }
            if ($byAmendment) { $errors += $msg } else { $warnings += $msg }
        }
    }

    # work-plan.md -> P8: a plan that edits user-facing text checks its statements against the code. #6810: none of six
    # new guides had such an obligation, and 17 of the 31 review findings were in them. The dates keep older plans silent:
    # without them it fires on most plans that edit documentation. Tier S has no P8, so there a P2 or P9 row says it.
    $textCutoff = '2027-01-02'
    $approvedAt = [regex]::Match(($lines -join "`n"), '\*\*Approved-at:\*\*\s*(\d{4}-\d{2}-\d{2})')
    # work-plan.md -> P8: an authorized edit that no obligation covers can be dropped with every check green (#6427: two
    # of them were never made). One line for all rows: of 135 plans, 12 mapped every edit-point when this was added, so
    # it is an error only under -Done and from the cutoff on. Tier S has no P8.
    if ($planTier -ne 'S' -and $null -ne $p6 -and $null -ne $p8) {
        $p8Text  = $p8.lines -join "`n"
        $mapped  = [System.Collections.Generic.HashSet[int]]::new()
        foreach ($m in [regex]::Matches($p8Text, '\bE-(\d+)(?:\s*(?:\u2026|\.{2,3}|\u2013|-)\s*E-(\d+))?')) {
            $first = [int]$m.Groups[1].Value
            $last  = if ($m.Groups[2].Success) { [int]$m.Groups[2].Value } else { $first }
            for ($n = $first; $n -le $last; $n++) { $null = $mapped.Add($n) }
        }
        # a row with its continuation lines
        $editRows = [System.Collections.Generic.List[string]]::new()
        foreach ($l in $p6.lines) {
            if ($l -match '^-\s*[*_]{0,2}E-\d+') { $editRows.Add($l) }
            elseif ($l -match '^-\s' -or $l -match '^\s*<!--') { $editRows.Add('') }
            elseif ($editRows.Count -gt 0) { $editRows[$editRows.Count - 1] += " $l" }
        }
        $bare     = @()
        $late     = @()
        $mustMap  = $approvedAt.Success -and $approvedAt.Groups[1].Value -ge '2027-01-03'
        foreach ($row in $editRows) {
            if ($row -notmatch '^-\s*[*_]{0,2}E-(\d+)') { continue }
            $number = [int]$Matches[1]
            if ($mapped.Contains($number) -or $row -match '\bTO-\d+' -or $row -match '(?i)\bno TO\s*:\s*\S') { continue }
            if ($row -match '(?i)\bwithdrawn\b|revert(ed)? to master|equals (the stack and )?master|not edited') { continue }
            $bare += "E-$number"
            if ([regex]::Matches($row, '\bA-\d+\b') | Where-Object { $amendDates[$_.Value] -ge '2027-01-03' }) { $late += "E-$number" }
        }
        # an older plan owes only the rows a late amendment brought in
        $owed = if (-not $Done) { @() } elseif ($mustMap) { $bare } else { $late }
        foreach ($group in @(@{ rows = @($owed); error = $true }, @{ rows = @($bare | Where-Object { $owed -notcontains $_ }); error = $false })) {
            if ($group.rows.Count -eq 0) { continue }
            $msg = "P8 : no obligation covers $($group.rows -join ', ') -- name the E-n in a TO-n row, or write 'no TO: <reason>' in the E-n row (work-plan.md -> P8)"
            if ($group.error) { $errors += $msg } else { $warnings += $msg }
        }
    }
    $textByAmendment = $false
    $textPaths  = @(foreach ($row in (Get-BlockRows -Block $p6)) {
        if ($row -notmatch '^-\s*[*_]{0,2}E-\d+') { continue }
        $byAmendment = [regex]::Matches($row, '\bA-\d+\b') | Where-Object { $amendDates[$_.Value] -ge $textCutoff }
        if ($approvedAt.Success -and $approvedAt.Groups[1].Value -lt $textCutoff -and -not $byAmendment) { continue }
        $rowText = @(Get-RowPaths -Row $row | ForEach-Object { $_ -replace ':\d.*$', '' } |
            Where-Object { $_ -match '^(docs/source/.*(\.md|/|\*)|Source/Skills/.*|Source/.*/(readme|SKILL)\.md|NuGet/.*\.md)$' })
        if ($rowText.Count -gt 0 -and $byAmendment) { $textByAmendment = $true }
        $rowText
    })
    if ($textPaths.Count -gt 0) {
        $proofRows = if ($planTier -eq 'S') { @(Get-BlockRows -Block $p2) + @(Get-BlockRows -Block (Get-Block -Blocks $blocks -Id 'P9')) }
                     else { @(Get-BlockRows -Block $p8 | Where-Object { $_ -match '^-\s*[*_]{0,2}TO-\d+' }) }
        if (-not ($proofRows -match 'against the code')) {
            $where = if ($planTier -eq 'S') { 'P2 or P9 row' } else { 'TO-n' }
            $msg   = "P8 : P6 edits user-facing text ($(@($textPaths | Select-Object -Unique -First 3) -join ', ')) but no $where checks its statements 'against the code' -- add one, in those words (work-plan.md -> P8)"
            # a plan with no approval date may be an old one, so it only gets the warning
            $dated = ($approvedAt.Success -and $approvedAt.Groups[1].Value -ge $textCutoff) -or $textByAmendment
            if ($Done -and $dated) { $errors += $msg } else { $warnings += $msg }
        }
    }

    # P9 gate results.
    $p9 = Get-Block -Blocks $blocks -Id 'P9'
    foreach ($row in (Get-BlockRows -Block $p9)) {
        # Only a bullet that opens with a gate id carries a result; a wrapped continuation line citing a gate is prose.
        if ($row -notmatch '^-\s+[`*]*G-\d+') { continue }
        if ($row -match '\(pending\)') {
            # work-plan.md -> P9: a gate left with no result is a fail, not an omission.
            if ($Done) { $errors += "P9 : gate still pending at the exit check -- $row" }
            else       { $warnings += "P9 : gate still pending -- $row" }
            continue
        }
        if ($row -notmatch '(pass|fail|n/a|skipped|blocked)') {
            $errors += "P9 : gate carries no result -- $row"
        }
        # A run left to CI has not passed yet, and the CI run that settles it is usually the next review's
        # (#5959 round 7: all three blockers sat in a G-01 written "pass, ... deferred to CI").
        if ($row -match '^-\s*[*_]{0,2}G-01\b[^:]*:\s*[*_]{0,2}pass\b' -and $row -match '(?i)\bdeferred\b|\bleft to CI\b') {
            $msg = "P9 : G-01 claims a pass but defers part of it to CI -- write 'blocked - CI <run>' until the run is read -- $row"
            $rowDate = [regex]::Match($row, '\b(\d{4}-\d{2}-\d{2})\b')
            if ($Done -and $rowDate.Success -and $rowDate.Groups[1].Value -ge '2026-10-21') { $errors += $msg } else { $warnings += $msg }
        }
        # A skipped/blocked gate must name what is therefore unverified. Test the
        # text *after* the result word — the gate id's own colon would otherwise
        # satisfy a naive "has a separator" check.
        if ($row -match '\b(skipped|blocked)\b(.*)$') {
            $tail = $Matches[2].Trim().TrimStart('-', [char]0x2014, ':').Trim()
            if ($tail.Length -lt 10) {
                $errors += "P9 : a $($Matches[1]) gate must name what is therefore unverified -- $row"
            }
        }
    }

    # An applicable gate with no row at all was never looked at, and nothing above sees it. #6827: no G-02, G-04 or
    # G-10 row, and the unread baselines held a finding. An error for plans approved from 2027-01-01.
    if ($Done) {
        $recorded = @(Get-BlockRows -Block $p9 | Where-Object { $_ -match '^-\s+[`*_]*G-\d+' } |
            ForEach-Object { [regex]::Matches(($_ -split ':', 2)[0], 'G-\d+') } | ForEach-Object { $_.Value })
        $missing  = @((Get-PlanGates -Lines $lines -Blocks $blocks).gates | Where-Object { $_.applies -and $recorded -notcontains $_.id })
        $approved = [regex]::Match(($lines -join "`n"), '\*\*Approved-at:\*\*\s*(\d{4}-\d{2}-\d{2})')
        foreach ($g in $missing) {
            $msg = "P9 : $($g.id) applies ($($g.why)) but has no row -- $($g.name): record its result"
            if ($approved.Success -and $approved.Groups[1].Value -ge '2027-01-01') { $errors += $msg } else { $warnings += $msg }
        }
    }

    # work-plan.md -> P3: the PR body's behaviour section is built from this list. #6827: without it, a flipped public
    # property and JSON option files were missing from the PR text.
    if ($planTier -ne 'S') {
        $editsSource = @(Get-BlockRows -Block (Get-Block -Blocks $blocks -Id 'P6') | ForEach-Object { Get-RowPaths -Row $_ } |
            Where-Object { $_ -match '^Source/' -and $_ -notmatch '\.md$' }).Count -gt 0
        $p3Text      = @(Get-BlockRows -Block (Get-Block -Blocks $blocks -Id 'P3')) -join "`n"
        if ($editsSource -and $p3Text -notmatch '(?i)user-visible (delta|change)') {
            $warnings += "P3 : P6 edits Source/ but there is no 'User-visible deltas vs master' list -- add one line per change a user can see, or 'none' with the reason (work-plan.md -> P3)"
        }
    }

    # G-01 names a test per TO-n: a run total counts tests, so an obligation with no test reads as covered
    # (work-plan.md -> P9). The entry is the G-01 row plus its continuation lines up to the next gate, since
    # per-obligation results are usually nested bullets. Only a pass/fail claim is checked.
    $g01Rows = @()
    $inG01   = $false
    foreach ($row in (Get-BlockRows -Block $p9)) {
        if ($row -match '^-\s*[*_]{0,2}G-(\d+)') { $inG01 = ($Matches[1] -eq '01') }
        if ($inG01) { $g01Rows += $row }
    }
    $g01 = $g01Rows -join "`n"
    # `TO-6a/6b/6c` and `TO-4a/b` name every listed obligation, not only the first (#4314)
    $g01 = [regex]::Replace($g01, 'TO-(\d+)([a-z])((?:/(?:\d+)?[a-z])+)', {
        param($m)
        $n   = $m.Groups[1].Value
        $ids = @("TO-$n$($m.Groups[2].Value)")
        foreach ($part in $m.Groups[3].Value.Split('/', [StringSplitOptions]::RemoveEmptyEntries)) {
            $ids += if ($part -match '^\d') { "TO-$part" } else { "TO-$n$part" }
        }
        $ids -join ' '
    })
    # A plan whose product is test coverage (work-plan.md -> "On a plan whose product is test coverage"): P6 edits
    # Tests/ and nothing under Source/, and a P2 criterion says a regression turns a test red. Its tests are worth
    # only the reds they can produce, so the mutation checks below are errors at every validate there, not only at
    # -Done, and reconcile forwards the P9 ones (#6037 round 2: two P8-named mutations stood unrun for six weeks
    # behind a warning). Corpus-only and CI-only plans edit no Tests/ and stay out.
    $p2Block      = Get-Block -Blocks $blocks -Id 'P2'
    $p6EditRows   = @(if ($null -ne $p6) { $p6.lines | Where-Object { $_ -match '^-\s+(?:\*\*)?E-\d+' } })
    $coveragePlan = $p6EditRows.Count -gt 0 -and
        @($p6EditRows | Where-Object { $_ -match '\bSource/' }).Count -eq 0 -and
        @($p6EditRows | Where-Object { $_ -match '\bTests/' }).Count -gt 0 -and
        $null -ne $p2Block -and (@($p2Block.lines) -join "`n") -match '(?i)\bturns?\b[^.\n]{0,60}\bred\b'
    if ($g01 -match '\b(pass|fail)\b' -and $g01 -notmatch '\(pending\)') {
        if ($coveragePlan -and $g01 -match '(?i)\bnot mutation-proven\b') {
            $errors += "P9 : G-01 waives mutation proof in one line ('not mutation-proven') on a coverage plan -- record each TO-n's red (work-plan.md -> P8 proof modes)"
        }
        foreach ($row in (Get-BlockRows -Block $p8)) {
            if ($row -notmatch '^-\s*[*_]{0,2}(TO-\d+[a-z]?)') { continue }
            $to = $Matches[1]
            if ($g01 -notmatch "(?<![\w-])$([regex]::Escape($to))(?!\w)") {
                $msg = "P9 : G-01 names no test for $to -- record one row per TO-n with its test method"
                if ($Done) { $errors += $msg } else { $warnings += $msg }
            }
        }

        # A mutation P8 names must have a recorded red in G-01: a named mutation nobody ran is a claim, not a
        # control (work-plan.md -> "A control obligation records the mutation").
        # both "mutation `x`" and "mutation: `x`" occur in plans (#6037 used only the colon form)
        $mutationRx = '[Mm]utations?:?\s+(?:"([^"]+)"|`([^`]+)`(?:\s*(?:\u2192|->)\s*`([^`]+)`)?)'
        $waiverBlock = Get-Block -Blocks $blocks -Id 'P10'
        $waiverRows  = if ($null -ne $waiverBlock) { @($waiverBlock.lines) } else { @() }
        foreach ($row in (Get-BlockRows -Block $p8)) {
            if ($row -notmatch '^-\s*[*_]{0,2}(TO-\d+[a-z]?)') { continue }
            $to   = $Matches[1]
            $seen = [System.Collections.Generic.HashSet[string]]::new()
            foreach ($m in [regex]::Matches($row, $mutationRx)) {
                $name = if ($m.Groups[1].Success) { $m.Groups[1].Value }
                        elseif ($m.Groups[3].Success) { "$($m.Groups[2].Value)`` $([char]0x2192) ``$($m.Groups[3].Value)" }
                        else { $m.Groups[2].Value }
                $toRx   = "(?<![\w-])$([regex]::Escape($to))(?!\w)"
                $waived = @($waiverRows | Where-Object { $_ -match $toRx -and $_.IndexOf($name, [StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count -gt 0
                if ($seen.Add($name) -and -not $waived -and $g01.IndexOf($name, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
                    $msg = "P9 : G-01 records no run of $to's mutation '$name' -- name the red it produced, or drop the claim"
                    if ($Done -or $coveragePlan) { $errors += $msg } else { $warnings += $msg }
                }
            }
        }

        # A `proof: control` obligation needs its red on record even when P8 names the mutation in prose, which the
        # check above cannot see, and a G-01 row that itself says the run is missing is not a pass. #6151: TO-9 read
        # "pass; the mutation run is not recorded", and its mutant was later measured green.
        # one entry per bullet, continuation lines folded in: a red-arm note wrapped onto the next line belongs to
        # the TO-n its bullet names (#5956: a "not run" on a continuation line slipped past this check)
        $g01Lines = @()
        foreach ($l in @($g01 -split "`r?`n")) {
            if ($g01Lines.Count -eq 0 -or $l -match '^\s*-\s') { $g01Lines += $l }
            else { $g01Lines[$g01Lines.Count - 1] += ' ' + $l.Trim() }
        }
        foreach ($row in (Get-BlockRows -Block $p8)) {
            if ($row -notmatch '^-\s*[*_]{0,2}(TO-\d+[a-z]?)') { continue }
            $to = $Matches[1]
            if ($row -match '(?i)proof:\s*characterization' -and $row -match '(?i)\bseparates:') {
                $warnings += "P8 : $to is proof: characterization but keeps a separates: clause -- a characterization separates nothing; find an input that does, or drop the clause"
            }
            if ($coveragePlan -and $row -match '(?i)proof:\s*characterization' -and $row -notmatch '(?i)\bmutat') {
                $errors += "P8 : $to is proof: characterization on a coverage plan but names no mutation -- name the generator / harness change it must catch, and record its red in G-01"
            }
            if ($row -notmatch '(?i)proof:\s*control') { continue }
            $toRx   = "(?<![\w-])$([regex]::Escape($to))(?!\w)"
            $joined = (@($g01Lines | Where-Object { $_ -match $toRx }) -join ' ')
            # "not run" counts only inside the clause naming this TO (up to the next ';' or sentence end): a
            # summary line naming several TOs often says another provider was not run (#6277 A-8, TO-78).
            $clauses = (@([regex]::Matches($joined, "$toRx[^;]*?(?=;|\.\s|$)") | ForEach-Object { $_.Value }) -join ' ')
            # ...except in the TO's own bullet, where every clause is about it: `proof: control; mutation (…) not
            # run` hid twenty unrun controls behind the ';' (#6037 G-01 round 3)
            $ownRx  = "^\s*-\s*[*_]{0,2}$([regex]::Escape($to))(?!\w)"
            $ownGap = @($g01Lines | Where-Object { $_ -match $ownRx -and $_ -match '(?i)\bnot (recorded|run)\b' }).Count -gt 0
            if ($joined.Length -gt 0 -and ($ownGap -or $clauses -match '(?i)\bnot (recorded|run)\b' -or $joined -notmatch '(?i)\b(red|mutant|mutation)')) {
                $msg = "P9 : $to is proof: control but its G-01 row records no red mutant run -- run the mutation and record the red"
                if ($Done) { $errors += $msg } else { $warnings += $msg }
            }
        }

        # A case inside a TO's scope that a recorded mutation leaves green is a seed change, never a relabel
        # (work-plan.md -> "A recorded mutation that stays green on any case"). #6490 SUG001: TO-4 read "the 3-branch
        # case does not discriminate", G-01 "red 1/2", and the arm shipped unchanged. Clause-scoped like the check
        # above, so one G-01 summary line naming several TOs does not charge a partial red to all of them.
        $p11Block = Get-Block -Blocks $blocks -Id 'P11'
        $p11Rows  = if ($null -ne $p11Block) { @($p11Block.lines) } else { @() }
        foreach ($row in (Get-BlockRows -Block $p8)) {
            if ($row -notmatch '^-\s*[*_]{0,2}(TO-\d+[a-z]?)') { continue }
            $to      = $Matches[1]
            $toRx    = "(?<![\w-])$([regex]::Escape($to))(?!\w)"
            $joined  = (@($g01Lines | Where-Object { $_ -match $toRx }) -join ' ')
            $clauses = (@([regex]::Matches($joined, "$toRx[^;]*?(?=;|\.\s|$)") | ForEach-Object { $_.Value }) -join ' ')
            $text    = "$row $clauses"
            $partial = @([regex]::Matches($text, '(?i)\bred\s+(\d+)\s*/\s*(\d+)') | Where-Object { [int]$_.Groups[1].Value -lt [int]$_.Groups[2].Value }).Count -gt 0
            # "stays green under" and a bare "does not discriminate" mostly describe another TO or a rejected input
            # (measured over the plan corpus on 2026-11-29: 5 of 6 such hits), so only a case / arm counts
            if (-not $partial -and $text -notmatch '(?i)\b(case|arm)\b[^.;]{0,40}\b(does not|cannot|doesn''t) discriminate\b') { continue }
            $reseeded = @($p11Rows | Where-Object { $_ -match $toRx -and $_ -match '(?i)\b(re)?seed' }).Count -gt 0
            if (-not $reseeded) {
                $warnings += "P8 : $to records a case its mutation leaves green (a partial red or 'does not discriminate') and no P11 amendment reseeds it -- change the seed so every case goes red, or drop the case (work-plan.md -> seed change, never a relabel)"
            }
        }

        # A sweep hit on branch test code is a branch finding (definition-of-done.md), not a deferral. #6151: G-01
        # recorded a one-line chain as "review item" and passed; review then raised it. #5969: the same deferral
        # reworded ("open, dispositioned in the round-1 review walk") passed the literal match, and five of the
        # round's nine findings were defects the plan had recorded and handed to the review this way. #5708: "the
        # rest predate A-19 and are dispositioned in A-19" passed, and A-19 had named its own 84 chains review items.
        $deferralRx = '(?i)\breview items?\b|\breview walk\b|\bopen for the review\b|\bcarried to (the )?(round-\d+ )?review\b|\bleft (open )?for (the )?review\b|\bdispositioned in (the (round-\d+ )?review|A-\d+)\b'
        # "cleared" passes only with the disposition it cites (a review finding id or the user's call), and never on
        # a "re-indent" reason: a re-indented line is PR-modified (review-conventions.md). #5969 round 4: "cleared in
        # round 1 (re-indents / no chain)" carried two real chains through three amendments.
        $citedRx    = '\b(BLK|MAJ|MIN|SUG|NIT)\d{3}\b|(?i)\buser\b'
        $deferred   = @($g01Lines | Where-Object {
            $_ -match $deferralRx -and (
                $_ -notmatch '(?i)\b(fixed|cleared|resolved)\b' -or
                $_ -match '(?i)\bre-?indent' -or
                ($_ -match '(?i)\bcleared\b' -and $_ -notmatch '(?i)\b(fixed|resolved)\b' -and $_ -notmatch $citedRx))
        })
        if ($deferred.Count -gt 0) {
            $msg = "P9 : G-01 hands an open item to the review ('$(($deferred[0] -replace '\s+', ' ').Substring(0, [Math]::Min(80, ($deferred[0] -replace '\s+', ' ').Length)))…') -- fix it on the branch, give it a TO-n, or record why it is not a finding"
            if ($Done) { $errors += $msg } else { $warnings += $msg }
        }
        # The same deferral in an amendment or a critic round is warned, not refused: P12 keeps round history, and
        # an objection recorded open there may have been answered by a later round.
        foreach ($blockId in 'P11', 'P12') {
            $blk = Get-Block -Blocks $blocks -Id $blockId
            if ($null -eq $blk) { continue }
            $hits = @($blk.lines | Where-Object { $_ -match $deferralRx -and $_ -notmatch '(?i)\b(fixed|cleared|resolved|answered)\b' })
            if ($hits.Count -gt 0) {
                $warnings += "$($blockId) : $($hits.Count) line(s) hand an item to the review rather than to a TO-n, a P7 deferred: row or P10 (work-plan.md) -- e.g. '$((($hits[0] -replace '\s+', ' ').Trim()).Substring(0, [Math]::Min(80, (($hits[0] -replace '\s+', ' ').Trim()).Length)))…'"
            }
        }

        # An analyzer edit-point owes a per-branch fixture census with a denominator (work-plan.md). #6151: two
        # MemberMapShadowAnalyzer branches had no fixture while G-01 listed fixture names only.
        $analyzerRows = @(if ($null -ne $p6) { $p6.lines | Where-Object { $_ -match '^-\s+(?:\*\*)?E-\d+' -and $_ -match 'Source/CodeGenerators/\S*\.cs\b' } })
        if ($analyzerRows.Count -gt 0 -and $g01 -notmatch '(?i)\b\d+\s+branch(es)?\b[^\n]*\b\d+\s+uncovered\b') {
            $msg = "P9 : P6 edits an analyzer under Source/CodeGenerators/ but G-01 records no 'N branches, M uncovered' census -- map each analyzer branch to a fixture"
            if ($Done) { $errors += $msg } else { $warnings += $msg }
        }
    }

    # On a planned branch that edited Tests/, G-01 records test-diff-sweep.ps1's counts on the implemented tree
    # (definition-of-done.md). #6061: the sweep first ran after two review rounds, which drew four layout findings.
    # Not keyed on a pass/fail word in G-01: that plan's rows said "green" and "passed".
    $p6TestRows = @(if ($null -ne $p6) { $p6.lines | Where-Object { $_ -match '^-\s+(?:\*\*)?E-\d+' -and $_ -match '`Tests/|\bTests/Linq/' } })
    # Also an error at Tier M/L once an amendment post-dates 2026-10-28, when this check landed: #6111's warning
    # stood unheeded through A-4, and two round-2 layout findings were what the sweep lists.
    if ($g01Rows.Count -gt 0 -and $p6TestRows.Count -gt 0 -and $g01 -notmatch 'test-diff-sweep') {
        $msg = "P9 : P6 edits Tests/ but G-01 records no test-diff-sweep.ps1 counts on the implemented tree -- run it before the commit and cite its counts"
        $p11Block = Get-Block -Blocks $blocks -Id 'P11'
        $lateAmendment = $planTier -ne 'S' -and $null -ne $p11Block -and @(
            [regex]::Matches(($p11Block.lines -join "`n"), '(?m)^-\s+(?:\*\*)?A-\d+\s*\((\d{4}-\d{2}-\d{2})') |
                Where-Object { $_.Groups[1].Value -gt '2026-10-28' }).Count -gt 0
        if ($Done -or $lateAmendment) { $errors += $msg } else { $warnings += $msg }
    }

    # A sweep scoped to one amendment's delta never sees an earlier amendment's tests, and a hit handed to the
    # review instead of fixed is a known defect shipped. #6111: every sweep ran with -Base <amendment sha> or
    # -Base HEAD, so A-4's chain sat unswept until A-12, which recorded it as a review item (round 3 NIT002/NIT003).
    if ($g01Rows.Count -gt 0 -and $p6TestRows.Count -gt 0 -and $g01 -match 'test-diff-sweep') {
        $p11ForSweep = Get-Block -Blocks $blocks -Id 'P11'
        $sweepTexts  = @($g01) + @(if ($null -ne $p11ForSweep) { $p11ForSweep.lines | Where-Object { $_ -match '(?i)\bconventions:' } })
        $narrowBase  = @($sweepTexts | Where-Object { $_ -match '(?i)test-diff-sweep[^\n]*-Base\s+(?!origin/master\b)[^\s`]+' })
        if ($narrowBase.Count -gt 0) {
            $warnings += "P9 : a test-diff-sweep record uses a -Base other than the merge base -- on a planned branch sweep origin/master...HEAD so earlier amendments' tests are covered"
        }
        # A hit waived as older than the amendment is the same deferral (definition-of-done.md: never waived as
        # "outside this plan"). #5913 A-8: "they predate A-8 and are not touched by it" set 57 chains aside; review NIT002.
        $deferred = @($sweepTexts | Where-Object { $_ -match '(?i)(named|carried|deferred|left) as (?:a )?review items?|\bpredate[sd]?\s+(A-\d+|this amendment|the amendment)\b|\bnot touched by (it|this amendment|A-\d+)\b|\boutside (this|the) (plan|amendment)\b' })
        if ($deferred.Count -gt 0) {
            $msg = "P9 : a test-diff-sweep hit is recorded as a review item instead of fixed -- fix it on the branch or record why it is not a violation"
            if ($Done) { $errors += $msg } else { $warnings += $msg }
        }
    }

    # A doc edit-point restates D-n contract points; G-03 recorded as "docs present" checks none of them.
    # #6111: G-03 was recorded once at approval and never re-derived through eleven amendments, so D-5's
    # "beyond seven, use the anonymous form" never reached the docs (round 3 SUG008). Warn only.
    $p6DocRows = @(if ($null -ne $p6) { $p6.lines | Where-Object { $_ -match '^-\s+(?:\*\*)?E-\d+' -and $_ -match '(?i)XML doc|<summary>|<remarks>|\bremarks\b|<exception>' } })
    if ($p6DocRows.Count -gt 0) {
        $g03Rows = @()
        $inG03   = $false
        foreach ($row in (Get-BlockRows -Block $p9)) {
            if ($row -match '^-\s*[*_]{0,2}G-(\d+)') { $inG03 = ($Matches[1] -eq '03') }
            if ($inG03) { $g03Rows += $row }
        }
        $g03 = $g03Rows -join "`n"
        if ($g03Rows.Count -gt 0 -and $g03 -notmatch '\b(?:D|A)-\d+\b') {
            $warnings += "P9 : P6 has doc edit-points but G-03 names no D-n / A-n contract point -- record which documented contracts the docs were checked against"
        }
    }

    # The latest G-01 sweep record names every category test-diff-sweep.ps1 reports, zeros included. #5969 round 3:
    # the records listed chains and narrowed sets while the sweep flagged a type-only Shouldly gate under
    # typeOnlyShouldlyGates, and the gate survived two review rounds. The category list is read from the sweep
    # script's output block, so a new category is enforced without editing this check. Only records belonging to
    # an amendment dated from 2026-11-16, when the check landed, are held to it.
    $sweepScript = Join-Path $PSScriptRoot 'test-diff-sweep.ps1'
    $sweepCats   = @()
    if (Test-Path -LiteralPath $sweepScript) {
        $outBlock = [regex]::Match([System.IO.File]::ReadAllText($sweepScript), '(?s)\[ordered\]@\{(.*?)\}\s*\|\s*ConvertTo-Json')
        $sweepCats = @(if ($outBlock.Success) {
            [regex]::Matches($outBlock.Groups[1].Value, '(?m)^\s*(\w+)\s*=\s*@\(') | ForEach-Object { $_.Groups[1].Value }
        })
    }
    # A category added to the sweep is owed only by records dated from its arrival; keylessLocalTables, added
    # without a date, failed #5708's A-24 written the same day.
    $sweepCatSince = @{ throwsGates = '2026-11-30'; limitationGates = '2026-12-15'; anyExceptionAssertions = '2026-12-29'; longIdentityTables = '2026-12-29'; longColumnsOnAccess = '2026-12-30'; issueCitedValues = '2027-01-02'; incompleteReasons = '2027-01-03' }
    $sweepCatsAt = { param([string]$date) @($sweepCats | Where-Object { -not $sweepCatSince.ContainsKey($_) -or ($date -and $date -ge $sweepCatSince[$_]) }) }
    if ($g01Rows.Count -gt 0 -and $sweepCats.Count -gt 0) {
        $sweepRecs = @()
        foreach ($l in @($g01 -split "`r?`n")) {
            if ($sweepRecs.Count -eq 0 -or $l -match '^\s*-\s') { $sweepRecs += $l }
            else { $sweepRecs[$sweepRecs.Count - 1] += ' ' + $l.Trim() }
        }
        $sweepRecs = @($sweepRecs | Where-Object { $_ -match 'test-diff-sweep' })
        if ($sweepCats.Count -gt 0 -and $sweepRecs.Count -gt 0) {
            $last    = $sweepRecs[$sweepRecs.Count - 1]
            $p11Dated = Get-Block -Blocks $blocks -Id 'P11'
            $p11Text = if ($null -ne $p11Dated) { @($p11Dated.lines) -join "`n" } else { '' }
            # "- A-7 …" and "- (A-7) …" both label a record (#5922 round 3: the parenthesised form never matched)
            $aDate   = if ($last -match '^\s*-\s+\(?(A-\d+)\b' -and $p11Text -match "(?m)^-\s+(?:\*\*)?$($Matches[1])\s*\((\d{4}-\d{2}-\d{2})") { $Matches[1] } else { $null }
            if ($null -ne $aDate -and $aDate -ge '2026-11-16') {
                $missing = @((& $sweepCatsAt $aDate) | Where-Object { $last -notmatch "\b$_\b" })
                if ($missing.Count -gt 0) {
                    $msg = "P9 : the latest G-01 test-diff-sweep record omits categories $($missing -join ', ') -- cite every category the sweep reports, zeros included"
                    if ($Done) { $errors += $msg } else { $warnings += $msg }
                }
            }
        }
    }

    # P10 entries need a reason.
    $p10 = Get-Block -Blocks $blocks -Id 'P10'
    foreach ($row in (Get-BlockRows -Block $p10)) {
        if ($row -notmatch '^-\s') { continue }
        if ($row.Length -lt 40 -and $row -notmatch '—|--|because|measured') {
            $warnings += "P10 : entry looks reasonless, and a reasonless entry suppresses nothing -- $row"
        }
    }

    # work-plan.md -> P10: accepting a change against released behaviour needs a probe. One warning for the block (#6723).
    $unprobed = @(Get-BlockRows -Block $p10 | Where-Object {
        $_ -match '^-\s' -and
        $_ -match '(?i)\b(unprobed|not (been )?(probed|measured)|unmeasured|reasoned|inherent)\b' -and
        $_ -match '(?i)\b(master|regress\w*|shipped|released)\b' })
    if ($unprobed.Count -gt 0) {
        $first = $unprobed[0].Substring(0, [Math]::Min(120, $unprobed[0].Length))
        $warnings += "P10 : $($unprobed.Count) entry(ies) that compare with master call something unprobed, not measured, reasoned or inherent -- check that an input on which the old and the new form can differ was run, or move that part to P4 -- e.g. '$first'"
    }

    # The same claim without any run named: "on master too", "the same SQL as before". (#6830: two such entries were wrong.)
    $uncited = @(Get-BlockRows -Block $p10 | Where-Object {
        $_ -match '^-\s' -and
        $_ -match '(?i)\b(on master (too|as well)|as on master|same as (on )?master|same\b[^.;]{0,60}\bas before)\b' -and
        ($_ -replace '(?i)\b(unprobed|unmeasured|not (been )?(probed|measured|run))\b') -notmatch '(?i)\b(probed?|probes|measured|ran|reran|run|runs|tests?|tested|baselines?|reproduced|verified|checked|bisect\w*)\b|`[0-9a-f]{7,40}`' })
    if ($uncited.Count -gt 0) {
        $first = $uncited[0].Substring(0, [Math]::Min(120, $uncited[0].Length))
        $warnings += "P10 : $($uncited.Count) entry(ies) say the same as master or as before and name no run -- run that exact shape on master and say so, or move the claim to P4 -- e.g. '$first'"
    }

    # P10 ids: a cited `L-n` must be defined by a P10 entry. A promised P10 line that an edit never wrote reads
    # exactly like one that exists (#5943: D-12 cited a narrow-family entry for two rounds; it had been spliced away).
    $p10Ids = @()
    if ($null -ne $p10) {
        $p10Ids = @($p10.lines | ForEach-Object { if ($_ -match '^-\s+(?:\*\*)?(L-\d+)\b') { $Matches[1] } })
    }
    $otherLines = @($blocks | Where-Object { $_.id -ne 'P10' } | ForEach-Object { $_.lines })
    $cited = @($otherLines | ForEach-Object { [regex]::Matches($_, '\bL-\d+\b') | ForEach-Object { $_.Value } } | Sort-Object -Unique)
    foreach ($id in $cited) {
        if ($p10Ids -notcontains $id) { $errors += "P10 : $id is cited but no P10 entry defines it (``- $id ...``)" }
    }
    if ($p10Ids.Count -gt 0) {
        $p12Block = Get-Block -Blocks $blocks -Id 'P12'
        $p12Lines = if ($null -ne $p12Block) { $p12Block.lines } else { @() }
        foreach ($l in $p12Lines) {
            if ($l -match '(?i)Changed:[^\n]*\bP10\b' -and $l -notmatch '\bL-\d+\b') {
                $warnings += "P12 : a disposition adds P10 lines without naming their L-n ids -- $($l.Substring(0, [Math]::Min(120, $l.Length)))"
            }
        }
    }

    # P11 — an amendment that supersedes a D-n or adds a public type is a new plan pass: it must carry a
    # `re-derives:` line, and P12 must record a critic round that names it. The prose rule alone did not stop
    # #5708's A-13/A-14 (9 of 22 review findings), so entries dated from 2026-10-11 fail; older ones warn.
    $p11 = Get-Block -Blocks $blocks -Id 'P11'
    $p12Text = (Get-Block -Blocks $blocks -Id 'P12')
    $p12Text = if ($null -ne $p12Text) { $p12Text.lines -join "`n" } else { '' }
    # A "not re-attacked: `sha`" sentence waives a commit; it is not a round. #5708 A-24 was named in P12 only there
    # ("message format and test-only"), and both review round 6 findings sat in its two commits.
    $p12Rounds = [regex]::Replace($p12Text, '(?im)not re-attacked\b[^\n]*', '')
    if ($null -ne $p11) {
        $entries = @()
        $current = $null
        foreach ($l in $p11.lines) {
            # bold optional: most plans write `- A-n (date, note) —`, which a bold-only match skipped entirely.
            # Long plans write `### A-n — <title> (date, …)`, which the bullet-only match skipped: every P11 check
            # below was blind to #5956's A-24..A-27, and A-26 reached review with no re-derives: line and no critic
            # round; round 3's three findings all came from it.
            if ($l -match '^(?:-\s+(?:\*\*)?|#{3,6}\s+)(A-\d+)\b') {
                if ($null -ne $current) { $entries += $current }
                $current = [ordered]@{ id = $Matches[1]; text = $l }
            }
            elseif ($null -ne $current) { $current.text += "`n" + $l }
        }
        if ($null -ne $current) { $entries += $current }

        foreach ($e in $entries) {
            $isNewPass = $e.text -match '(?i)\bsupersedes\b[^.\n]*\bD-\d+' -or $e.text -match '(?i)\b(new|adds? a) public type\b'
            if (-not $isNewPass) { continue }

            $missing = @()
            if ($e.text -notmatch '(?i)re-derives:') { $missing += 're-derives: line' }
            if ($p12Text -notmatch "\b$([regex]::Escape($e.id))\b") { $missing += 'P12 critic round naming it' }
            if ($missing.Count -eq 0) { continue }

            $msg = "P11 : $($e.id) supersedes a decision or adds a public type but has no $($missing -join ' and ') -- it is a new plan pass"
            $dated = [regex]::Match($e.text, '\((\d{4}-\d{2}-\d{2})[,)]')
            if ($dated.Success -and $dated.Groups[1].Value -ge '2026-10-11') { $errors += $msg } else { $warnings += $msg }
        }

        # An amendment that adds edit-points (a P6 row citing it) changed what the impact map and test list must
        # cover, so it owes a `re-derives:` line too. #6003 and #5959: most review findings sat in mechanisms
        # such amendments brought in without re-walking P4/P7/P8.
        $p6Lines = (Get-Block -Blocks $blocks -Id 'P6')
        $p6Lines = if ($null -ne $p6Lines) { $p6Lines.lines } else { @() }
        $p6Text  = $p6Lines -join "`n"

        # An amendment also adds edit-points when it names a `Source/…` / `Tests/…` path P6 never lists: without
        # that, an amendment escapes every check below just by not adding its E-n row (#6157 A-4 / A-5).
        $unlistedPaths = {
            param($text, [string]$prefix = '(?:Source|Tests)/')
            @([regex]::Matches($text, '`(' + $prefix + '[^`\s:]+)`') |
                ForEach-Object { $_.Groups[1].Value } |
                Where-Object { $p6Text -notmatch [regex]::Escape($_) } |
                Select-Object -Unique)
        }
        # Returns 'cited' (a P6 row cites the entry), 'path' (it only names an unlisted path) or $null. The path
        # trigger is newer, so it fails only entries dated from 2026-11-02 and warns before that.
        $addsEditPoints = {
            param($e, [string]$prefix = '(?:Source|Tests)/')
            $idPattern = "\b$([regex]::Escape($e.id))\b"
            $cited = $p6Lines | Where-Object {
                $_ -match '^-\s+(?:\*\*)?E-\d+' -and $_ -match $idPattern -and ($prefix -eq '(?:Source|Tests)/' -or $_ -match '`Tests/|\bTests/Linq/')
            }
            if ($cited) { 'cited' }
            elseif (@(& $unlistedPaths $e.text $prefix).Count -gt 0) { 'path' }
        }
        $isError = {
            param($e, $trigger, [string]$cutoff)
            if ($trigger -eq 'path' -and $cutoff -lt '2026-11-02') { $cutoff = '2026-11-02' }
            if ($trigger -eq 'tests' -and $cutoff -lt '2026-11-07') { $cutoff = '2026-11-07' }
            $dated = [regex]::Match($e.text, '\((\d{4}-\d{2}-\d{2})[,)]')
            $dated.Success -and $dated.Groups[1].Value -ge $cutoff
        }
        $because = {
            param($trigger)
            switch ($trigger) {
                'path'  { 'it names a path P6 does not list' }
                'tests' { 'it adds TO-n rows and P6 edits Tests/' }
                default { 'a P6 row cites it' }
            }
        }

        foreach ($e in $entries) {
            $trigger = & $addsEditPoints $e
            if (-not $trigger) { continue }
            if ($e.text -match '(?i)re-derives:') { continue }

            $msg = "P11 : $($e.id) adds edit-points ($(& $because $trigger)) but has no re-derives: line -- re-walk P4/P7/P8 for what it brought in"
            if (& $isError $e $trigger '2026-10-16') { $errors += $msg } else { $warnings += $msg }
        }

        # The `re-derives:` line alone records an intention, not a re-walk: #5959's A-8/A-9 named only P6/P8/P9,
        # had no critic round, and 4 of round 5's 5 code findings sat in what they brought in. So an amendment
        # adding edit-points must also cite a P4/P7 row (or `P7: none - <searched>`) and be named by a P12 round.
        foreach ($e in $entries) {
            $idPattern = "\b$([regex]::Escape($e.id))\b"
            $trigger   = & $addsEditPoints $e
            if (-not $trigger) { continue }

            $missing = @()
            # Naming P7 is not re-walking it: #6145's A-6 named it and added no row, and four regressions sat in the
            # consumers nobody listed. A row the entry brought in carries its "(A-n)" tag.
            $namesP7 = @([regex]::Matches($e.text, '(?i)re-derives:[^\n]*') | Where-Object { $_.Value -match '\bP7\b' }).Count -gt 0
            if ($namesP7 -and $e.text -notmatch '(?i)\bP7\s*:\s*(none|searched|no row)\b') {
                $p7Block = Get-Block -Blocks $blocks -Id 'P7'
                $p7Own   = @(if ($null -ne $p7Block) { $p7Block.lines | Where-Object { $_ -match "\($([regex]::Escape($e.id))\b" } })
                if ($p7Own.Count -eq 0) {
                    $msg = "P11 : $($e.id) names P7 on its re-derives: line but P7 has no row tagged ($($e.id)) -- add the rows, or write 'P7: none - <searched>' in the entry"
                    if (& $isError $e $trigger '2026-12-21') { $errors += $msg } else { $warnings += $msg }
                }
            }

            # any occurrence counts: prose in the entry may mention the token before the real line (#6162 A-5)
            $reDerives = [regex]::Matches($e.text, '(?i)re-derives:[^\n]*') | Where-Object { $_.Value -match '\b(P4|P7|U-\d+|R-\d+)\b' }
            if (-not $reDerives) { $missing += 'a P4/P7 row in its re-derives: line' }
            $cutoff    = '2026-10-19'
            if ($p12Text -notmatch $idPattern) { $missing += 'a P12 critic round naming it' }
            elseif ($p12Rounds -notmatch $idPattern) {
                # named only inside a "not re-attacked" waiver: errors from 2026-11-29, older entries warn
                $missing += 'a P12 critic round naming it (a "not re-attacked" mention waives a commit of an attacked A-n, it is not a round for the A-n''s own edit-points)'
                $cutoff   = '2026-11-29'
            }
            if ($missing.Count -eq 0) { continue }

            $msg = "P11 : $($e.id) adds edit-points ($(& $because $trigger)) but lacks $($missing -join ' and ') -- the re-walk and its critique are what catch a dropped clause"
            if (& $isError $e $trigger $cutoff) { $errors += $msg } else { $warnings += $msg }
        }

        # "D-1..D-3 stand" on an amendment that adds edit-points leaves the new E-n with no failure-mode or reach line
        # for the critic to attack (#6277 A-2: three of review round 4's four findings sat in its E-8/E-9). Such an
        # amendment needs a P5 decision that names it. Warn only: some edit-points genuinely fall under an existing D-n.
        $p5Text = (Get-Block -Blocks $blocks -Id 'P5')
        $p5Text = if ($null -ne $p5Text) { $p5Text.lines -join "`n" } else { '' }
        foreach ($e in $entries) {
            if (-not (& $addsEditPoints $e) -and $e.text -notmatch '\bE-\d+\b') { continue }
            if ($e.text -notmatch '(?i)\bD-\d+(\s*(\.\.|-|–)\s*D-\d+)?\s+stands?\b') { continue }
            if ($p5Text -match "\b$([regex]::Escape($e.id))\b") { continue }

            $warnings += "P11 : $($e.id) adds edit-points but says the existing decisions stand, and no P5 decision names it -- give a new predicate its own D-n (chosen / failure mode / reach)"
        }

        # An amendment can change a planned mechanism without P6 citing it: it carries a `re-derives:` line, names an
        # E-n in its own text, or names a P6 file by bare file name. #6157 A-9 did all three, no critic round named it,
        # and both of review round 2's majors sat in what it changed. Errors from 2026-11-03; older entries warn.
        # A line that says `none` and names no planned item is no change (#6726 A-3, the record of a conflict-free merge).
        foreach ($e in $entries) {
            if (& $addsEditPoints $e) { continue }
            if ($p12Text -match "\b$([regex]::Escape($e.id))\b") { continue }

            $reasons = @()
            $changing = @([regex]::Matches($e.text, '(?i)re-derives:([^\n]*)') |
                ForEach-Object { $_.Groups[1].Value } |
                Where-Object { $_ -notmatch '(?i)^\s*none\s*([-–—.,;(]|$)' -or $_ -match '\b(SC|U|D|E|TO|R|L)-\d+' })
            if ($changing.Count -gt 0) { $reasons += 'a re-derives: line' }
            if ($e.text -match '\bE-\d+\b') { $reasons += 'an E-n named in its text' }
            $bareFiles = @([regex]::Matches($e.text, '`([A-Za-z0-9_.{}]+\.(?:cs|fs|vb|ps1|props|targets|csproj))(?::[\d-]+)?`') |
                ForEach-Object { $_.Groups[1].Value } |
                Where-Object { $p6Text -match [regex]::Escape($_) } |
                Select-Object -Unique)
            if ($bareFiles.Count -gt 0) { $reasons += "a P6 file by name ($($bareFiles -join ', '))" }
            if ($reasons.Count -eq 0) { continue }

            $msg = "P11 : $($e.id) changes a planned mechanism ($($reasons -join ', ')) but no P12 critic round names it -- dispatch the critic on the delta"
            $dated = [regex]::Match($e.text, '\((\d{4}-\d{2}-\d{2})[,)]')
            if ($dated.Success -and $dated.Groups[1].Value -ge '2026-11-03') { $errors += $msg } else { $warnings += $msg }
        }

        # An amendment that cites an E-n with no P6 row: -Action reconcile is the only other check that sees it, and only
        # after the edit landed (#6556: A-5 / A-6 cited E-24 for three files; reconcile flagged them at A-7). Errors from
        # 2026-12-01.
        $p6Ids = @($p6Lines | ForEach-Object { [regex]::Match($_, '^-\s+(?:\*\*)?(E-\d+)').Groups[1].Value } | Where-Object { $_ })
        if ($p6Ids.Count -gt 0) {
            foreach ($e in $entries) {
                $unknown = @([regex]::Matches($e.text, '\bE-\d+\b') | ForEach-Object { $_.Value } | Sort-Object -Unique |
                    Where-Object { $p6Ids -notcontains $_ })
                if ($unknown.Count -eq 0) { continue }
                $msg   = "P11 : $($e.id) cites $($unknown -join ', ') but P6 has no such row -- add the E-n row to P6; until then -Action reconcile reports its files as unplanned"
                $dated = [regex]::Match($e.text, '\((\d{4}-\d{2}-\d{2})[,)]')
                if ($dated.Success -and $dated.Groups[1].Value -ge '2026-12-01') { $errors += $msg } else { $warnings += $msg }
            }
        }

        # An amendment that changes a condition in product code can empty the controls recorded before it. work-plan.md
        # has the rule, and #6824's A-9 changed an exception without it: three of the round's findings (MIN004, MIN005,
        # SUG001) were tests that no recorded mutation turned red any more. The entry carries a `mutations:` line.
        # Errors from 2026-12-31. A line that says "pending" passes until -Done.
        $p9Text      = Get-Block -Blocks $blocks -Id 'P9'
        $p9Text      = if ($null -ne $p9Text) { $p9Text.lines -join "`n" } else { '' }
        $sourceIds   = @($p6Lines | Where-Object { $_ -match '^-\s+(?:\*\*)?E-\d+' -and $_ -match '\bSource/' } |
            ForEach-Object { [regex]::Match($_, 'E-\d+').Value })
        if ($sourceIds.Count -gt 0 -and $p9Text -match '(?i)\bmutations?\b|\bmutants?\b') {
            foreach ($e in $entries) {
                $cited = @([regex]::Matches($e.text, '\bE-\d+\b') | ForEach-Object { $_.Value } | Where-Object { $sourceIds -contains $_ })
                if ($cited.Count -eq 0) { continue }
                # the record lines quote test-layout terms, not the change
                $prose = [regex]::Replace($e.text, '(?im)^\s*(?:-\s+)?(?:conventions|class|re-derives|mutations):[^\n]*', '')
                if ($prose -notmatch '(?i)\b(?:conditions?|predicates?|guards?|early returns?|short-circuits?|refus(?:es|ed|al)|admits?|admitted)\b') { continue }

                $record = [regex]::Match($e.text, '(?im)^\s*(?:-\s+)?mutations:[^\n]*').Value
                $msg    = $null
                if (-not $record) {
                    $msg = "P11 : $($e.id) changes a condition in product code ($(($cited | Select-Object -Unique) -join ', ')) and G-01 records mutations, but it has no mutations: line -- run each recorded mutation again on the amended tree and give its result, or say why the change doesn't reach it"
                }
                elseif ($record -match '(?i)\bpending\b') {
                    if ($Done) { $errors += "P11 : $($e.id)'s mutations: line is still pending at the exit check" }
                    else { $warnings += "P11 : $($e.id)'s mutations: line is pending" }
                    continue
                }
                elseif ($record -notmatch '(?i)\bred\b|\bsurviv|\bgreen\b|\bnot reached\b') {
                    $msg = "P11 : $($e.id)'s mutations: line gives no result -- write red / survived for each mutation run again, and 'not reached' with the reason for the others"
                }
                if (-not $msg) { continue }
                $dated = [regex]::Match($e.text, '\((\d{4}-\d{2}-\d{2})[,)]')
                if ($dated.Success -and $dated.Groups[1].Value -ge '2026-12-31') { $errors += $msg } else { $warnings += $msg }
            }
        }

        # An amendment adding test edit-points owes the amend-mode step 4 record: the *Test layout* embed and a sweep
        # of the branch's test diff. #5943 rounds 2, 4 and 5 drew layout nits from amendment-added tests; by round 5
        # the step existed in the skill and still was not run, so its record is now checked.
        foreach ($e in $entries) {
            # A Tests/ path anywhere on the row counts: an E-n leading with a source file can still add tests (#5943 E-39).
            $trigger = & $addsEditPoints $e 'Tests/'
            # Tests added inside an E-n that cites no A-n escape the trigger above (#6111 A-3 / A-4 into E-9):
            # adding or re-deriving TO-n rows on a plan that edits Tests/ counts too.
            if (-not $trigger -and $p6TestRows.Count -gt 0 -and
                ($e.text -match '(?i)\bnew\b[^.\n]{0,40}\bTO-\d+' -or $e.text -match '(?i)re-derives:[^\n]*\bTO-\d+')) {
                $trigger = 'tests'
            }
            if (-not $trigger) { continue }
            if ($e.text -match '(?i)\bconventions:') {
                # A conventions: line that cites no sweep ("held by hand") is not the record. #6111 A-7 added two
                # one-line chains under such a line; the review found them (round 3 NIT002). Errors from 2026-11-22.
                $convLine = [regex]::Match($e.text, '(?im)\bconventions:[^\n]*').Value
                if ($convLine -notmatch 'test-diff-sweep') {
                    $msg = "P11 : $($e.id) has a conventions: line that cites no test-diff-sweep.ps1 run -- run the sweep and cite its counts per category"
                    if (& $isError $e $trigger '2026-11-22') { $errors += $msg } else { $warnings += $msg }
                }
                # The sweep record in an amendment names every category too, as G-01's does: a record kept in P11 was
                # never read by the G-01 check (#5922 round 3: A-10's record dropped regionBlocks, 8 hits, and the review
                # found them). Errors from 2026-11-28.
                elseif ($sweepCats.Count -gt 0) {
                    $eDate       = [regex]::Match($e.text, '\((\d{4}-\d{2}-\d{2})[,)]').Groups[1].Value
                    $missingCats = @((& $sweepCatsAt $eDate) | Where-Object { $convLine -notmatch "\b$_\b" })
                    if ($missingCats.Count -gt 0) {
                        $msg = "P11 : $($e.id)'s conventions: line omits test-diff-sweep categories $($missingCats -join ', ') -- cite every category the sweep reports, zeros included"
                        if (& $isError $e $trigger '2026-11-28') { $errors += $msg } else { $warnings += $msg }
                    }
                }
                # A count of narrowed sets "without a reason" waved through with one blanket explanation hides the
                # real misses among them. #6111 A-13: "40 narrowed sets without a reason … multi-line signatures"
                # covered two SQLite-only tests with no reason at all (round 4 NIT004; rounds 1-2 MIN004 / MIN007).
                # Each hit must be named, so fewer test names than the count fails. Errors from 2026-11-27.
                $narrowed = [regex]::Match($convLine, '(?i)\b(\d+)\s+narrowed sets?\b[^;]*?\bwithout (?:a )?reason')
                if ($narrowed.Success -and [int]$narrowed.Groups[1].Value -gt 0) {
                    $named = @([regex]::Matches($convLine, '`([A-Z][A-Za-z0-9_]+)`') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
                    if ($named.Count -lt [int]$narrowed.Groups[1].Value) {
                        $msg = "P11 : $($e.id) records $($narrowed.Groups[1].Value) narrowed set(s) without a reason but names $($named.Count) test(s) -- give each hit's reason on the line above its attribute, or list each test by name with the reason it already has"
                        if (& $isError $e $trigger '2026-11-27') { $errors += $msg } else { $warnings += $msg }
                    }
                }
                # An added Throws* gate owes the gating sections in the embed: #5708 A-24 embedded Test layout only, and
                # TO-59's default [ThrowsRequiresCorrelatedSubquery] failed six ClickHouse contexts (round 6).
                $gates = [regex]::Match($convLine, '\bthrowsGates\s*[:=]?\s*(\d+)')
                if ($gates.Success -and [int]$gates.Groups[1].Value -gt 0) {
                    $omitted = @(@('narrowed provider set', 'Gating an assertion failure', 'sibling''s capability idioms') |
                        Where-Object { $convLine -notmatch "(?i)$([regex]::Escape($_))" })
                    if ($omitted.Count -gt 0) {
                        $msg = "P11 : $($e.id) adds $($gates.Groups[1].Value) Throws* gate(s) but its conventions: line does not embed testing.md -> $($omitted -join ' / ') -- embed them and match each gate's providers against G-01's runs"
                        if (& $isError $e $trigger '2026-11-29') { $errors += $msg } else { $warnings += $msg }
                    }
                }
                continue
            }

            $msg = "P11 : $($e.id) adds test edit-points ($(& $because $trigger)) but has no conventions: line -- record the Test layout embed and the sweep of the branch's test diff"
            if (& $isError $e $trigger '2026-10-19') { $errors += $msg } else { $warnings += $msg }
        }

        # An amendment touching an analyzer edit-point owes the work-plan skill's step 4 embed of authoring-analyzers.md
        # (*Designing a "read X, not Y" rule*). #5922 round 3: A-10 added four string-matched registration names under a
        # conventions: line embedding testing.md only, and a single rename stayed silent (MIN003). Errors from 2026-11-28.
        $analyzerIds = @($p6Lines | Where-Object { $_ -match '^-\s+(?:\*\*)?(E-\d+)' -and $_ -match 'Source/CodeGenerators/' } |
            ForEach-Object { [regex]::Match($_, 'E-\d+').Value })
        if ($analyzerIds.Count -gt 0) {
            $analyzerRx = '(?:' + (($analyzerIds | ForEach-Object { "\b$([regex]::Escape($_))\b" }) -join '|') + '|Source/CodeGenerators/)'
            foreach ($e in $entries) {
                if ($e.text -notmatch $analyzerRx) { continue }
                if ($e.text -match '(?i)conventions:[^\n]*authoring-analyzers') { continue }
                $msg = "P11 : $($e.id) touches an analyzer edit-point but its conventions: line does not cite authoring-analyzers.md -- embed *Designing a `"read X, not Y`" rule* and record it"
                $dated = [regex]::Match($e.text, '\((\d{4}-\d{2}-\d{2})[,)]')
                if ($dated.Success -and $dated.Groups[1].Value -ge '2026-11-28') { $errors += $msg } else { $warnings += $msg }
            }
        }

        # An amendment that fixes a master bug here changes behaviour outside the feature, so P3's user-visible
        # deltas list must change with it. #6111: A-3 … A-6 each took "fix it here" without re-deriving P3, which stayed
        # false until A-12 (round 3 SUG011). Warn only, from 2026-11-22.
        foreach ($e in $entries) {
            if ($e.text -notmatch '(?i)master bug|fix it here|fixes? (?:it )?here\b') { continue }
            $dated = [regex]::Match($e.text, '\((\d{4}-\d{2}-\d{2})[,)]')
            if (-not ($dated.Success -and $dated.Groups[1].Value -ge '2026-11-22')) { continue }
            $reLine = [regex]::Match($e.text, '(?im)re-derives:[^\n]*').Value
            if ($reLine -match '\bP3\b') { continue }
            $warnings += "P11 : $($e.id) fixes a master bug here but its re-derives: line does not name P3 -- add the behaviour change to P3's user-visible deltas"
        }

        # An amendment answering a review finding fixes the instance it was shown unless it enumerates the class
        # (plan-critic.md vector 8). #6178 round 3: A-6 moved the route into the contract file and updated one of
        # the two comments describing that file. Warn from 2026-10-28; older entries predate the rule.
        foreach ($e in $entries) {
            # Also another reviewer's review cited by login or id (#6111 A-4: "igor-tkachev's review (5692750948 …)").
            if ($e.text -notmatch "(?i)/review-pr|/verify-review|/code-review|review round|[\w-]+'s review\b|\breview \(?\d{9,}") { continue }
            if ($e.text -match '(?im)^\s*(?:-\s+)?class:') { continue }
            $dated = [regex]::Match($e.text, '\((\d{4}-\d{2}-\d{2})[,)]')
            if (-not ($dated.Success -and $dated.Groups[1].Value -ge '2026-10-28')) { continue }
            $warnings += "P11 : $($e.id) answers a review finding but has no class: line -- name the search that enumerates every sibling and close or carry each"
        }

        # One class: line per amendment is not one class search per finding. #6299: A-11 fixed six findings and its
        # class: line named four; the unnamed MIN003's sibling (TO-12's `Throw<Exception>`) and the one-phrase
        # `git grep "fewer result sets"` for NIT002 both shipped as round-1 findings (MIN004, SUG001). Warn per
        # finding id the entry names but its class: lines do not, and per class: line whose only search is one
        # unalternated `git grep` literal. From 2026-11-28; older entries predate the rule.
        foreach ($e in $entries) {
            # A G-09 amendment lists its findings as `- MIN003 (fix here): …` without citing a review (#6299 A-11).
            $answersReview = $e.text -match "(?i)/review-pr|/verify-review|/code-review|review round|[\w-]+'s review\b|\breview \(?\d{9,}" `
                -or $e.text -match '(?m)^\s*-\s+(?:BLK|MAJ|MIN|SUG|NIT)\d{3} \('
            if (-not $answersReview) { continue }
            $classLines = @([regex]::Matches($e.text, '(?im)^\s*(?:-\s+)?class:[^\n]*') | ForEach-Object { $_.Value })
            if ($classLines.Count -eq 0) { continue }
            $dated = [regex]::Match($e.text, '\((\d{4}-\d{2}-\d{2})[,)]')
            if (-not ($dated.Success -and $dated.Groups[1].Value -ge '2026-11-28')) { continue }

            $classText = $classLines -join "`n"
            $named     = @([regex]::Matches($e.text, '\b(?:BLK|MAJ|MIN|SUG|NIT)\d{3}\b') | ForEach-Object { $_.Value } | Sort-Object -Unique)
            $missing   = @($named | Where-Object { $classText -notmatch "\b$_\b" })
            if ($missing.Count -gt 0) {
                $warnings += "P11 : $($e.id) names $($missing -join ', ') but no class: line covers them -- add a ``(<ID>)`` clause with the search for each finding's siblings"
            }

            foreach ($cl in $classLines) {
                $greps = @([regex]::Matches($cl, 'git grep[^`]*'))
                if ($greps.Count -ne 1) { continue }
                if ($cl -match '(?i)\b(?:sweep|test-diff-sweep|style-sweep|census|every|each)\b') { continue }
                if ($greps[0].Value -match '\||-E\b|-P\b|\\\(|\[') { continue }
                $warnings += "P11 : $($e.id)'s class: line searches one literal phrase ($($greps[0].Value.Trim())) -- unless the finding is that wording itself, search its shape, not its text"
            }
        }
    }

    # P12 verdict — an error at Tier L, a warning at Tier M.
    #
    # Rounds are recorded chronologically, so the FIRST verdict word in the block is the OLDEST one. A plan
    # that was refuted in round 1 and holds in round 5 would otherwise report 'refuted' forever, which reads
    # as the standing state and is wrong. An explicit `**Current verdict: <word>**` line wins when present;
    # otherwise fall back to the last verdict word in the block, not the first. (#5788 ran five rounds.)
    $p12     = Get-Block -Blocks $blocks -Id 'P12'
    $verdict = $null
    if ($null -ne $p12) {
        foreach ($l in $p12.lines) {
            if ($l.Trim().StartsWith('<!--')) { continue }
            if ($l -match 'Current verdict:\s*\**\s*(holds|weak|refuted|waived)') { $verdict = $Matches[1]; break }
        }

        if ($null -eq $verdict) {
            # A round heading carries that round's verdict; prose inside a round can name any verdict word, so the
            # any-line scan below misread a two-round `weak` plan as `holds` (feature-release-tests-github).
            # A bold round (`**Round 2 (delta) — holds** (prose…)`) carries its verdict inside the bold span; a
            # markdown-heading round (`### Round 1 — <scope> — weak (note)`) after the heading's last dash. Heading
            # rounds used to fall through to the any-line scan, which read `holds` from "census holds" (#5906). The
            # highest-numbered round wins, not the last in file order: rounds are not always appended.
            # Verdict-first rounds (`weak — round 3 (delta A-4), …`) are the third shape (#5969: eight rounds, read as
            # `holds` and then `refuted` from prose while the last round was `weak`).
            $rounds   = @($p12.lines | Where-Object { $_ -match '^(\*\*|#{2,6}\s+)Round \d+' -or $_ -match '^`?(holds|weak|refuted)`?\s*[—-]+\s*round \d+' })
            $topRound = -1
            foreach ($l in $rounds) {
                $null = $l -match 'Round (\d+)'
                $n    = [int]$Matches[1]
                $v    = $null
                if     ($l -match '^\*\*Round \d+[^*]*[—-]\s*`?(holds|weak|refuted)\b')           { $v = $Matches[1] }
                elseif ($l -match '^#{2,6}\s+Round \d+.*[—-]\s*`?(holds|weak|refuted)\b[^—]*$')   { $v = $Matches[1] }
                elseif ($l -match '^`?(holds|weak|refuted)`?\s*[—-]+\s*round \d+')                  { $v = $Matches[1] }
                if ($null -ne $v -and $n -ge $topRound) { $verdict = $v; $topRound = $n }
            }
            if ($rounds.Count -ge 2) {
                $warnings += 'P12 : several critic rounds but no `**Current verdict: <word>**` line -- add one at the top of P12'
            }
            if ($rounds.Count -ge 1 -and $null -eq $verdict) {
                $warnings += 'P12 : round headings found but none ends in a verdict word -- the verdict below is guessed from prose'
            }
        }

        if ($null -eq $verdict) {
            foreach ($l in $p12.lines) {
                # Skip the block's own fill comment — it names all three verdict
                # words in its instructions and would otherwise read as a verdict.
                if ($l.Trim().StartsWith('<!--')) { continue }
                if ($l -match 'waived-by-user')           { $verdict = 'waived' }
                elseif ($l -match '\b(holds|weak|refuted)\b') { $verdict = $Matches[1] }
            }
        }
    }
    if ($null -eq $verdict -and $planTier -ne 'S') {
        $msg = 'P12 : no critic verdict recorded (holds | weak | refuted | waived-by-user: <reason>)'
        if ($planTier -eq 'L') { $errors += $msg } else { $warnings += $msg }
    }

    # A design change recorded as still awaiting its critic round. A user decision that rewrites a D-n in place gets
    # no A-n, so the A-n checks above cannot see it (#6197: D-5's final variant said "re-attacked by the next delta
    # round", no round followed, and two review findings sat in exactly that design). work-plan.md -> P12.
    # The explicit `Pending critic round:` marker errors under -Done; the free-prose forms only warn, because older
    # rounds keep such prose after the round that answered it.
    if ($null -ne $p12 -and $planTier -ne 'S') {
        foreach ($l in $p12.lines) {
            if ($l.Trim().StartsWith('<!--')) { continue }
            $short = $l.Trim().Substring(0, [Math]::Min(120, $l.Trim().Length))
            if ($l -match '^\s*(-\s+)?\**Pending critic round:') {
                $msg = "P12 : design change awaiting its critic round -- run the delta round, then replace the marker with the round's heading -- $short"
                if ($Done) { $errors += $msg } else { $warnings += $msg }
            }
            elseif ($l -match '(?i)\bnot yet attacked\b|re-attacked by the next (delta )?round') {
                $warnings += "P12 : prose says a design change is not yet attacked -- if no later round answered it, mark it ``Pending critic round:`` -- $short"
            }
        }
    }

    # Edit-point commits after the last critic-reviewed commit. A critic objection folded in after the verdict is
    # design no critic attacked, and it gets no A-n of its own (#5959 round 7: all four code findings sat in two
    # such fold-ins; #5708 round 4: six of thirteen). Implementation commits look the same to git, so each one must
    # be named in P12 -- under the round whose delta it answers, or as "not re-attacked: `<sha>`" -- and an unnamed
    # one fails -Done; work-plan.md -> P12 says how to record each one.
    $foldIn = if ($null -ne $p12) { Resolve-PlanBranchHead -RepoRoot $RepoRoot -Lines $lines } else { $null }
    if ($null -ne $p12 -and $null -ne $foldIn -and $foldIn.missing) {
        $warnings += "P12 : the fold-in check found no worktree or ref for the plan's branch $($foldIn.branch) -- pass -RepoRoot <worktree> or -Head <ref>"
    }
    if ($null -ne $p12 -and $null -ne $foldIn -and -not $foldIn.missing) {
        $foldRoot = $foldIn.root
        $foldHead = $foldIn.head
        # Rounds are not always appended, so the reviewed commit is the newest backticked sha by commit date, not the
        # last one in file order (#6197: rounds were prepended and the oldest round's sha was picked).
        $reviewedSha  = $null
        $reviewedTime = [long]-1
        $shas = @($p12.lines | ForEach-Object { [regex]::Matches($_, '`([0-9a-f]{7,40})`') | ForEach-Object { $_.Groups[1].Value } } | Sort-Object -Unique)
        foreach ($sha in $shas) {
            $t = Invoke-Process -FilePath 'git' -ArgumentList @('-C', $foldRoot, 'log', '-1', '--format=%ct', $sha, '--')
            if ($t.ok -and $t.stdout.Trim() -match '^\d+$' -and [long]$t.stdout.Trim() -gt $reviewedTime) {
                $reviewedTime = [long]$t.stdout.Trim()
                $reviewedSha  = $sha
            }
        }
        foreach ($l in $p12.lines) {
            if ($l -match '^(#{2,6}\s+|\*\*)Delta round\b' -and $l -notmatch '`[0-9a-f]{7,40}`') {
                $warnings += "P12 : round heading names no backticked reviewed sha -- the fold-in check cannot date it -- $($l.Trim().Substring(0, [Math]::Min(120, $l.Trim().Length)))"
            }
        }
        $p6ForPaths = Get-Block -Blocks $blocks -Id 'P6'
        $paths = @()
        if ($null -ne $p6ForPaths) {
            $paths = @($p6ForPaths.lines | ForEach-Object { [regex]::Matches($_, '`((?:Source|Tests)/[^`:\s]+)') | ForEach-Object { $_.Groups[1].Value } } | Sort-Object -Unique)
        }
        if ($null -ne $reviewedSha -and $paths.Count -gt 0) {
            # The branch's own commits only: a master merge and the commits it brings in are not fold-ins.
            $r = Invoke-Process -FilePath 'git' -ArgumentList (@('-C', $foldRoot, 'log', '--first-parent', '--no-merges', '--format=%H', "$reviewedSha..$foldHead", '--') + $paths)
            if ($r.ok -and -not [string]::IsNullOrWhiteSpace($r.stdout)) {
                $after   = @($r.stdout -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() })
                $unnamed = @($after | Where-Object { $full = $_; -not ($shas | Where-Object { $full.StartsWith($_) }) } | ForEach-Object { $_.Substring(0, 9) })
                if ($unnamed.Count -gt 0) {
                    $msg = "P12 : $($unnamed.Count) edit-point commit(s) after the last critic-reviewed commit $reviewedSha are named nowhere in P12 ($($unnamed -join ', ')) -- " +
                           'name each under the round whose delta answers it, or as "not re-attacked: `<sha>`"; a fold-in of a critic objection needs a delta round'
                    if ($Done) { $errors += $msg } else { $warnings += $msg }
                }
            }
        }
    }

    # A sweep record vouches only for the tree it ran on. #5708 round 5 NIT002: A-23's record said "on the final A-23
    # tree", TO-56 was reworked and committed after it without a re-run, and two one-line chains shipped. A G-01 /
    # conventions: sweep record names the swept commit as a backticked sha, and -Done fails when a branch commit
    # touching a P6 Tests/ path is newer. Not date-gated: an idle plan resumed or reviewed later is where an unswept
    # commit hides (#6170: A-4 dated 2026-11-05, its commit left unswept, NIT003 at review).
    $p11Fresh   = Get-Block -Blocks $blocks -Id 'P11'
    $newestDate = if ($null -ne $p11Fresh) {
        @([regex]::Matches(($p11Fresh.lines -join "`n"), '(?m)^-\s+(?:\*\*)?A-\d+\s*\((\d{4}-\d{2}-\d{2})') | ForEach-Object { $_.Groups[1].Value } | Sort-Object | Select-Object -Last 1)
    } else { $null }
    if ($p6TestRows.Count -gt 0 -and $g01 -match 'test-diff-sweep' -and $null -ne $foldIn -and -not $foldIn.missing) {
        $recTexts = @(@($g01 -split "`r?`n") | Where-Object { $_ -match 'test-diff-sweep' }) +
                    @($p11Fresh.lines | Where-Object { $_ -match '(?i)\bconventions:' -and $_ -match 'test-diff-sweep' })
        $sweptSha  = $null
        $sweptTime = [long]-1
        # A sweep record also names its head as a range (`origin/master...<sha>`), the form the sweep prints as its base.
        foreach ($sha in @($recTexts | ForEach-Object { [regex]::Matches($_, '`(?:[^`\s]*\.\.\.?)?([0-9a-f]{7,40})`') | ForEach-Object { $_.Groups[1].Value } } | Sort-Object -Unique)) {
            $t = Invoke-Process -FilePath 'git' -ArgumentList @('-C', $foldIn.root, 'log', '-1', '--format=%ct', $sha, '--')
            if ($t.ok -and $t.stdout.Trim() -match '^\d+$' -and [long]$t.stdout.Trim() -gt $sweptTime) {
                $sweptTime = [long]$t.stdout.Trim()
                $sweptSha  = $sha
            }
        }
        $testPaths = @($p6TestRows | ForEach-Object { [regex]::Matches($_, '`(Tests/[^`:\s]+)') | ForEach-Object { $_.Groups[1].Value } } | Sort-Object -Unique)
        if ($null -eq $sweptSha) {
            $msg = "P9 : no test-diff-sweep record names the swept commit -- cite it as a backticked sha so a later Tests/ commit can be told from the swept tree"
            if ($Done) { $errors += $msg } else { $warnings += $msg }
        }
        elseif ($testPaths.Count -gt 0) {
            $r = Invoke-Process -FilePath 'git' -ArgumentList (@('-C', $foldIn.root, 'log', '--first-parent', '--no-merges', '--format=%h', "$sweptSha..$($foldIn.head)", '--') + $testPaths)
            if ($r.ok -and -not [string]::IsNullOrWhiteSpace($r.stdout)) {
                $newer = @($r.stdout -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() })
                $msg = "P9 : $($newer.Count) commit(s) touching Tests/ are newer than the last swept commit $sweptSha ($($newer -join ', ')) -- re-run test-diff-sweep.ps1 and record its counts at the new head"
                if ($Done) { $errors += $msg } else { $warnings += $msg }
            }
        }
    }

    # A merge into the branch (master, or a stacked parent) brings code no amendment re-walked. work-plan/SKILL.md ->
    # *After merging master* asks for an A-n that re-reads what the merge changed in files P7 names; without one the
    # re-walk never runs (#5922 round 4 BLK-1: merge c9f03b984 brought #6057, which closed the #6055 the branch's own
    # gate named, and no A-n recorded the merge). Each first-parent merge dated from 2026-12-05, when this check
    # landed, must be named as a backticked sha in P11; -Done fails otherwise.
    if ($planTier -ne 'S' -and $null -ne $foldIn -and -not $foldIn.missing) {
        $p11Merge = Get-Block -Blocks $blocks -Id 'P11'
        $p11Shas  = if ($null -ne $p11Merge) {
            @($p11Merge.lines | ForEach-Object { [regex]::Matches($_, '`([0-9a-f]{7,40})`') | ForEach-Object { $_.Groups[1].Value } } | Sort-Object -Unique)
        } else { @() }
        $r = Invoke-Process -FilePath 'git' -ArgumentList @('-C', $foldIn.root, 'log', '--first-parent', '--merges', '--format=%H %cs', "origin/master..$($foldIn.head)", '--')
        if ($r.ok -and -not [string]::IsNullOrWhiteSpace($r.stdout)) {
            $unrecorded = @($r.stdout -split "`n" | Where-Object { $_.Trim() } | ForEach-Object {
                $parts = $_.Trim() -split ' '
                if ($parts.Count -ge 2 -and $parts[1] -ge '2026-12-05') {
                    $full = $parts[0]
                    if (-not ($p11Shas | Where-Object { $full.StartsWith($_) })) { $full.Substring(0, 9) }
                }
            })
            if ($unrecorded.Count -gt 0) {
                $msg = "P11 : $($unrecorded.Count) merge commit(s) on the branch are named in no amendment ($($unrecorded -join ', ')) -- record each in an A-n: re-read what the merge changed in files P7 names, re-check the state of every [ActiveIssue] issue the branch gates on, and drop the [ActiveIssue] gates the merge added for defects the branch fixes"
                if ($Done) { $errors += $msg } else { $warnings += $msg }
            }
        }
    }

    # A G-09 pass vouches only for the diff its code-reviewer pass read. #6285: G-09 read "pass" on the critic's read
    # of the first version's diff, the redesign was not re-read, and review found a blocker in it. Once the newest
    # amendment is dated from 2026-11-29, when this check landed, a G-09 pass names a code-reviewer read and the
    # backticked sha it read, and -Done fails when a branch commit touching any P6 path is newer. Every P6 path, not
    # only Source/: #6482's docs-only ecc2e311b went unread because its paths were all under docs/.
    if ($planTier -ne 'S' -and $null -ne $newestDate -and "$newestDate" -ge '2026-11-29' -and $null -ne $foldIn -and -not $foldIn.missing) {
        $g09Rows = @()
        $inG09   = $false
        foreach ($row in (Get-BlockRows -Block $p9)) {
            if ($row -match '^-\s*[*_]{0,2}G-(\d+)') { $inG09 = ($Matches[1] -eq '09') }
            if ($inG09) { $g09Rows += $row }
        }
        $g09 = $g09Rows -join "`n"
        if ($g09 -match '^-\s*[*_]{0,2}G-09[*_]{0,2}:?\s*[*_]{0,2}pass\b') {
            $readSha  = $null
            $readTime = [long]-1
            foreach ($sha in @([regex]::Matches($g09, '`([0-9a-f]{7,40})`') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)) {
                $t = Invoke-Process -FilePath 'git' -ArgumentList @('-C', $foldIn.root, 'log', '-1', '--format=%ct', $sha, '--')
                if ($t.ok -and $t.stdout.Trim() -match '^\d+$' -and [long]$t.stdout.Trim() -gt $readTime) {
                    $readTime = [long]$t.stdout.Trim()
                    $readSha  = $sha
                }
            }
            $sourcePaths = @()
            if ($null -ne $p6) {
                $sourcePaths = @($p6.lines | ForEach-Object { [regex]::Matches($_, '`([A-Za-z0-9_.][^`:\s]*/[^`:\s]*)`?') | ForEach-Object { $_.Groups[1].Value } } | Sort-Object -Unique)
            }
            # the doc defines G-09 as an adversarial read of the diff: the code-reviewer agent, or another agent's diff read
            # recorded as "adversarial read (<agent>)"; a critic round on the plan is neither
            if ($g09 -notmatch '(?i)code-reviewer|adversarial read \(') {
                $msg = "P9 : G-09 passes on no diff read -- a P12 critic round reads the plan, not the shipped diff; record the code-reviewer or 'adversarial read (<agent>)' pass that read it, or blocked"
                if ($Done) { $errors += $msg } else { $warnings += $msg }
            }
            elseif ($null -eq $readSha) {
                $msg = "P9 : G-09 names no backticked sha its code-reviewer pass read -- cite it so a later commit to a P6 path can be told from the reviewed tree"
                if ($Done) { $errors += $msg } else { $warnings += $msg }
            }
            elseif ($sourcePaths.Count -gt 0) {
                $r = Invoke-Process -FilePath 'git' -ArgumentList (@('-C', $foldIn.root, 'log', '--first-parent', '--no-merges', '--format=%h', "$readSha..$($foldIn.head)", '--') + $sourcePaths)
                if ($r.ok -and -not [string]::IsNullOrWhiteSpace($r.stdout)) {
                    $newer = @($r.stdout -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() })
                    $msg = "P9 : $($newer.Count) commit(s) touching P6 paths are newer than G-09's reviewed commit $readSha ($($newer -join ', ')) -- give them a code-reviewer read, or record G-09 blocked"
                    if ($Done) { $errors += $msg } else { $warnings += $msg }
                }
            }
        }
    }

    # A G-09 read of an uncommitted tree cites the base sha, so the commit check above cannot see amendments made in
    # that tree afterwards. #6564: G-09 read the tree before A-1..A-3, A-3 added a registration site, and review found
    # its missing hit test. From 2026-12-02 a G-09 pass names the amendments its read covered (`covers: A-1..A-n`, or
    # `covers: none`), and -Done fails when P11 has a later one.
    if ($planTier -ne 'S' -and $null -ne $newestDate -and "$newestDate" -ge '2026-12-02' -and $null -ne $p11Fresh) {
        $g09Text = (@(Get-BlockRows -Block $p9) | Where-Object { $_ -match '^-\s*[*_]{0,2}G-09' }) -join "`n"
        if ($g09Text -match '^-\s*[*_]{0,2}G-09[*_]{0,2}:?\s*[*_]{0,2}pass\b') {
            $p11Max = @([regex]::Matches(($p11Fresh.lines -join "`n"), '(?m)^-\s+(?:\*\*)?A-(\d+)') | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object | Select-Object -Last 1)
            if ($p11Max.Count -gt 0 -and $p11Max[0] -gt 0) {
                $covered = -1
                if ($g09Text -match '(?i)covers:\s*none\b') { $covered = 0 }
                elseif ($g09Text -match '(?i)covers:\s*([^;\r\n]+)') {
                    $covered = @([regex]::Matches($Matches[1], 'A-(\d+)') | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object | Select-Object -Last 1)[0]
                    if ($null -eq $covered) { $covered = -1 }
                }
                if ($covered -lt $p11Max[0]) {
                    $have = if ($covered -lt 0) { 'names no covers: list' } elseif ($covered -eq 0) { 'covers no amendment' } else { "covers through A-$covered" }
                    $msg  = "P9 : G-09's code-reviewer read $have, but P11 runs to A-$($p11Max[0]) -- re-read the amended diff and record covers: A-1..A-$($p11Max[0]), or record G-09 blocked"
                    if ($Done) { $errors += $msg } else { $warnings += $msg }
                }
            }
        }
    }

    $ok = ($errors.Count -eq 0)

    if ($Summary) {
        Write-JsonOutput ([ordered]@{
            ok         = $ok
            action     = 'validate'
            key        = $PlanKey
            tier       = $planTier
            status     = $planStatus
            verdict    = $verdict
            editPoints = $editPoints.Count
            warnings   = $warnings.Count
            errors     = @($errors)
        })
        if (-not $ok) { exit 1 }
        return
    }

    Write-JsonOutput ([ordered]@{
        ok         = $ok
        action     = 'validate'
        key        = $PlanKey
        path       = $planPath
        tier       = $planTier
        status     = $planStatus
        verdict    = $verdict
        editPoints = @($editPoints)
        errors     = @($errors)
        warnings   = @($warnings)
    })
    if (-not $ok) { exit 1 }
}

function Expand-BraceList {
    param([string] $Token)

    $m = [regex]::Match($Token, '\{([^{}]*,[^{}]*)\}')
    if (-not $m.Success) { return @($Token) }

    $head = $Token.Substring(0, $m.Index)
    $tail = $Token.Substring($m.Index + $m.Length)
    return @($m.Groups[1].Value.Split(',') | ForEach-Object { Expand-BraceList ($head + $_.Trim() + $tail) })
}

# Every path-like backticked token in a P6 row, so one E-n may list several files. A row with
# none falls back to its first backticked token, which is what this used to read for every row.
function Get-RowPaths {
    param([string] $Row)

    # a `{a,b}` brace list names several paths; -Reconcile matches literal paths only (#5956: 98 false "unplanned")
    $tokens = @([regex]::Matches($Row, '`([^`]+)`') | ForEach-Object { Expand-BraceList $_.Groups[1].Value })
    # a quoted command is not a path, though `git diff origin/master` has a slash (#6723: false "vanished"). Don't
    # filter on spaces instead: `Data/Create Scripts/x.sql` is a real path.
    $tokens = @($tokens | Where-Object { $_ -notmatch '^(git|gh|dotnet|pwsh|node)\s' })
    $paths  = @($tokens | Where-Object { $_ -match '/' -or $_ -match '^[\w.\-]+\.(cs|csproj|fsproj|vbproj|props|targets|json|md|slnx|slnf|txt|yml|yaml|ps1|xml|cmd)(:.*)?$' -or $_ -match '^\.(editorconfig|gitattributes|gitignore|gitmodules|runsettings)$' })
    if ($paths.Count -gt 0) { return $paths }
    if ($tokens.Count -gt 0) { return @($tokens[0]) }
    return @()
}

# ---------------------------------------------------------------- gates

# The gates of definition-of-done.md with whether P6 makes each applicable; shared by -Action gates and validate -Done.
function Get-PlanGates {
    param([string[]] $Lines, [object[]] $Blocks)

    $p6 = Get-Block -Blocks $Blocks -Id 'P6'

    $paths = @()
    foreach ($row in (Get-BlockRows -Block $p6)) {
        $paths += @(Get-RowPaths -Row $row)
    }

    # Markdown is excluded from the SQL / public-API / TFM heuristics below: a readme.md or an
    # AnalyzerReleases.*.md ships inside a package but cannot move emitted SQL, add public surface or
    # change a build. Only .md is excluded - PublicAPI.*.txt and csproj/props still count, which is why
    # this is not a "code files only" filter. (A readme-only touch of Source/LinqToDB/ was applying
    # G-02/G-03/G-04 on #5779, an analyzer-assembly change that can do none of the three.)
    $buildPaths    = @($paths | Where-Object { $_ -notmatch '\.md$' })

    # Roslyn components - the shipped analyzers, their code fixes, and the internal generator - live under
    # Source/ and outside Internal/, which is exactly the shape $touchesPublic keys on, but they are not the
    # shipped library: they carry no PublicAPI.*.txt and no CompatibilitySuppressions.xml
    # (RunApiAnalyzersDuringBuild is false in Source/Analyzers.Common.props), an analyzer's public members are
    # not API surface at all (agents/code-reviewer.md), and they run at compile time so they cannot emit SQL.
    # Tests/Tests.Analyzers is their test project and belongs to the same set: DB-free, single-TFM, run by a
    # plain `dotnet test` outside the provider matrix, and it emits no baselines.
    $roslynComponent = '^(Source/(LinqToDB\.Analyzers(\.CodeFixes)?|CodeGenerators)|Tests/Tests\.Analyzers)/'
    $productPaths    = @($buildPaths | Where-Object { $_ -notmatch $roslynComponent })

    # $touchesSource deliberately still counts a Roslyn component: those projects target netstandard2.0, so
    # G-05's portable-TFM build applies to them as much as to the library.
    $touchesSource = @($buildPaths   | Where-Object { $_ -match '^Source/' }).Count -gt 0
    $touchesTests  = @($buildPaths   | Where-Object { $_ -match '^Tests/' }).Count -gt 0
    $touchesCore   = @($productPaths | Where-Object { $_ -match 'SqlQuery/|Translation/|IDataProvider|SqlBuilder|SqlOptimizer' }).Count -gt 0
    $touchesPublic = @($productPaths | Where-Object { $_ -match '^Source/' -and $_ -notmatch 'Internal' }).Count -gt 0
    $movesSql      = @($productPaths | Where-Object { $_ -match '^(Source|Tests)/' }).Count -gt 0

    # G-09 keys on tier rather than on paths: a Tier S change is mechanical by definition (a version pin,
    # an [ActiveIssue] enable, a doc-only edit), so an adversarial read of its diff spends a subagent call
    # confirming what the diff already shows. An absent or unparseable tier leaves this at M and the gate
    # applies - the failure direction that costs one call rather than a maintainer's review round.
    $planTier = 'M'
    foreach ($l in $Lines) { if ($l -match '\*\*Tier:\*\*\s*([SML])\b') { $planTier = $Matches[1]; break } }
    $needsReview   = $planTier -ne 'S'

    $gates = @()
    $gates += [ordered]@{ id = 'G-01'; name = 'Tests pass via /test, declared proof mode observed'; applies = $true;           why = 'always' }
    $gates += [ordered]@{ id = 'G-02'; name = 'Baselines reviewed, not just regenerated';           applies = $movesSql;        why = 'the change can move emitted SQL' }
    $gates += [ordered]@{ id = 'G-03'; name = 'New public surface accounted for';                   applies = $touchesPublic;   why = 'a non-Internal path is in P6' }
    $gates += [ordered]@{ id = 'G-04'; name = 'API baselines refreshed via /api-baselines';         applies = $touchesPublic;   why = 'a non-Internal path is in P6' }
    $gates += [ordered]@{ id = 'G-05'; name = 'Builds on the portable TFMs';                        applies = $touchesSource;   why = 'Testing config is net10.0-only' }
    $gates += [ordered]@{ id = 'G-06'; name = 'No unrelated reformatting / renames';                applies = $true;            why = 'always' }
    $gates += [ordered]@{ id = 'G-07'; name = 'No playground scratch staged';                       applies = $true;            why = 'always' }
    $gates += [ordered]@{ id = 'G-08'; name = 'Cross-cutting core change surfaced, proven by test'; applies = $touchesCore;     why = 'P6 touches shared engine code' }
    $gates += [ordered]@{ id = 'G-09'; name = 'Diff got an adversarial read before the PR opened';  applies = $needsReview;     why = "plan is Tier $planTier" }
    $gates += [ordered]@{ id = 'G-10'; name = 'PR body matches the code and the plan';               applies = $true;            why = 'always; blocked until the PR exists' }

    return [pscustomobject]@{ paths = @($paths); gates = @($gates) }
}

function Invoke-Gates {
    param([string] $PlanKey)

    $lines    = Read-PlanLines -Path (Get-PlanPath -PlanKey $PlanKey)
    $planned  = Get-PlanGates -Lines $lines -Blocks (Split-PlanBlocks -Lines $lines)
    $gates    = $planned.gates

    Write-JsonOutput ([ordered]@{
        ok          = $true
        action      = 'gates'
        key         = $PlanKey
        editPoints  = @($planned.paths)
        applicable  = @($gates | Where-Object { $_.applies } | ForEach-Object { $_.id })
        gates       = @($gates)
        definedIn   = '.claude/docs/definition-of-done.md'
    })
}

# ---------------------------------------------------------------- reconcile

function Invoke-Reconcile {
    param([string] $PlanKey, [string] $RepoRoot)

    $planPath = Get-PlanPath -PlanKey $PlanKey
    $lines    = Read-PlanLines -Path $planPath
    $blocks   = Split-PlanBlocks -Lines $lines
    $p6       = Get-Block -Blocks $blocks -Id 'P6'

    $authorized = @()
    # The edit-point's own file per live row: a row whose file has left the diff names code the branch no longer
    # carries (#6133: a stack merge removed six edit-points' files and nothing reported it for 23 days). Rows that
    # are withdrawn, or that restore master's text, are expected to have no diff.
    $expected = @()
    foreach ($row in (Get-BlockRows -Block $p6)) {
        # Strip a :Symbol suffix — the authorization is per file.
        $rowPaths = @(Get-RowPaths -Row $row | ForEach-Object { ($_ -split ':')[0].Trim() })
        $authorized += $rowPaths
        if ($row -match '(?i)\bwithdrawn\b|revert(ed)? to master|equals (the stack and )?master|not edited') { continue }
        $own = @($rowPaths | Where-Object { $_ -match '/' }) | Select-Object -First 1
        if ($own) {
            $eid = if ($row -match '^\s*-\s*(E-\d+)') { $Matches[1] } else { '' }
            $expected += [pscustomobject]@{ id = $eid; path = $own }
        }
    }

    $r = Invoke-Process -FilePath 'git' -ArgumentList @('-C', $RepoRoot, 'diff', '--name-only', "$Base...$Head")
    if (-not $r.ok) {
        Exit-WithError -Message "git diff $Base...$Head failed: $($r.stderr.Trim())" `
                       -NextAction 'run git fetch origin master, or pass -Base <ref> / -Head <ref>'
    }
    $changed = @($r.stdout -split "`r?`n" | Where-Object { $_.Trim() -ne '' })

    # Fold in the working tree before the emptiness check: the exit checks run before the first commit, when
    # every change is still uncommitted (#4314).
    # -z: plain porcelain quotes a path containing a space ("Data/Create Scripts/x.sql"), which then matches
    # no P6 path and reads as unplanned (#6161). NUL-separated entries are unquoted; a rename or copy is
    # followed by its source path as a separate entry, which is skipped.
    $w = if ($Head -eq 'HEAD') { Invoke-Process -FilePath 'git' -ArgumentList @('-C', $RepoRoot, 'status', '--porcelain', '-z', '--untracked-files=all') } else { $null }
    if ($w -and $w.ok) {
        $entries = @($w.stdout -split "`0")
        for ($i = 0; $i -lt $entries.Count; $i++) {
            $l = $entries[$i]
            if ($l.Length -lt 4) { continue }
            $p = $l.Substring(3)
            if ($l[0] -eq 'R' -or $l[0] -eq 'C') { $i++ }
            if ($p -ne '' -and $changed -notcontains $p) { $changed += $p }
        }
    }

    # An empty diff against a plan with edit-points is a wrong tree, not a clean branch: the primary clone on
    # master reports zero and reads as "nothing unplanned". (#5983 round 3.)
    if ($changed.Count -eq 0 -and $authorized.Count -gt 0) {
        Exit-WithError -Message "no changes between $Base and $Head in $RepoRoot, but the plan authorizes $($authorized.Count) edit-points" `
                       -NextAction 'pass -RepoRoot <worktree>, or -Head origin/pr/<n> after fetching the PR ref'
    }

    # The corpus is a separate repo; a plan edit is never linq2db work. Match the
    # bare gitlink too — the superproject reports it as `.claude`, not `.claude/`.
    $changed = @($changed | Where-Object { $_ -notmatch '^\.claude(/|$)' })

    $unplanned = @()
    $matched   = @()
    foreach ($f in $changed) {
        $hit = $false
        foreach ($a in $authorized) {
            if ($a -eq '') { continue }
            # a `**` glob (`Tests/X/**/File.fs`) matches nested paths (#5707: 7 goldens false "unplanned")
            if ($f -eq $a -or $f.EndsWith($a) -or $a.EndsWith($f) -or $f.StartsWith($a.TrimEnd('*')) -or
                ($a.Contains('*') -and $f -like ($a -replace '\*\*/', '*'))) { $hit = $true; break }
        }
        if ($hit) { $matched += $f } else { $unplanned += $f }
    }

    $vanished = @()
    foreach ($e in $expected) {
        $a   = $e.path
        $hit = $false
        foreach ($f in $changed) {
            if ($f -eq $a -or $f.EndsWith($a) -or $a.EndsWith($f) -or $f.StartsWith($a.TrimEnd('*')) -or
                ($a.Contains('*') -and $f -like ($a -replace '\*\*/', '*'))) { $hit = $true; break }
        }
        if (-not $hit) { $vanished += ('{0} {1}' -f $e.id, $a).Trim() }
    }

    # The file check passes a commit whose files already have an E-n, so a change made without the plan goes
    # unseen when it stays inside authorized files (#6482: ecc2e311b added a light theme and three main.js
    # behaviours under E-18/E-19, and review found four defects an amendment's sweeps would have caught). Flag
    # every branch commit touching an authorized file that is newer than the newest branch commit P11 or P12 cites
    # (P12 names commits a critic round answered or waived).
    $unamended = @()
    $p11 = Get-Block -Blocks $blocks -Id 'P11'
    $p12 = Get-Block -Blocks $blocks -Id 'P12'
    if ($null -ne $p11 -and $matched.Count -gt 0) {
        $branch = Invoke-Process -FilePath 'git' -ArgumentList @('-C', $RepoRoot, 'log', '--first-parent', '--no-merges', '--format=%H', "$Base..$Head")
        $touch  = Invoke-Process -FilePath 'git' -ArgumentList (@('-C', $RepoRoot, 'log', '--first-parent', '--no-merges', '--format=%H', "$Base..$Head", '--') + $matched)
        if ($branch.ok -and $touch.ok) {
            $commits  = @($branch.stdout -split "`r?`n" | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() })
            $touching = @($touch.stdout -split "`r?`n" | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() })
            $citeText = ($p11.lines -join "`n") + "`n" + $(if ($null -ne $p12) { $p12.lines -join "`n" } else { '' })
            $cited    = @([regex]::Matches($citeText, '\b[0-9a-f]{7,40}\b') | ForEach-Object { $_.Value } | Sort-Object -Unique)
            $newest   = -1
            for ($i = 0; $i -lt $commits.Count; $i++) {
                $c = $commits[$i]
                if (@($cited | Where-Object { $c.StartsWith($_) }).Count -gt 0) { $newest = $i; break }
            }
            # No cited branch commit: nothing dates the plan against the branch, so the check cannot apply.
            if ($newest -gt 0) {
                $unamended = @($commits[0..($newest - 1)] | Where-Object { $touching -contains $_ } | ForEach-Object { $_.Substring(0, 9) })
            }
        }
    }

    # The file check cannot see an amendment that skipped its own obligations (no conventions: line, no critic
    # round, no sweep counts); validate reports them, but nothing ran validate before a push (#6037: A-7's three
    # validate errors stood while its merge commit was pushed). Carry validate's P9/P11 errors here.
    $planErrors = @()
    $v = Invoke-Process -FilePath 'pwsh' -ArgumentList @('-NoProfile', '-File', $PSCommandPath, '-Action', 'validate', '-Key', $PlanKey)
    if ($v.stdout) {
        $parsed = $v.stdout | ConvertFrom-Json -ErrorAction SilentlyContinue
        if ($parsed) { $planErrors = @($parsed.errors | Where-Object { $_ -match '^P(9|11) :' }) }
    }

    $ok = ($unplanned.Count -eq 0 -and $vanished.Count -eq 0 -and $unamended.Count -eq 0 -and $planErrors.Count -eq 0)
    $report = [ordered]@{
        ok         = $ok
        action     = 'reconcile'
        key        = $PlanKey
        base       = $Base
        considered = $changed.Count
        authorized = @($authorized)
        covered    = @($matched)
        unplanned  = @($unplanned)
        vanished   = @($vanished)
        unamended  = @($unamended)
        planErrors = @($planErrors)
        nextAction = if ($unplanned.Count -gt 0) { 'add an E-n row to P6 for each unplanned file and record the rationale in P11 — an amendment voids that part of the approval' }
                     elseif ($unamended.Count -gt 0) { 'each unamended commit changes authorized files after the newest commit P11 or P12 cites: record what it changed in an A-n that names its sha (run the amendment''s sweeps and critic round), or name it in an existing A-n if it only implements that amendment' }
                     elseif ($vanished.Count -gt 0) { 'each vanished edit-point names a file this diff no longer changes: find the commit that moved it (often a master or stacked-base merge), then re-derive the decisions that rest on it and withdraw the row in a P11 amendment. On a stacked branch pass -Base <parent branch>, or the parent''s files read as present' }
                     elseif ($planErrors.Count -gt 0) { 'resolve the P9/P11 validate errors before pushing: they mark an amendment whose obligations were skipped' }
                     else { $null }
    }
    if ($Summary) {
        $report.authorized = $authorized.Count
        $report.covered    = @($matched).Count
    }
    Write-JsonOutput $report
    if (-not $ok) { exit 1 }
}

# ---------------------------------------------------------------- gap-report

function Invoke-GapReport {
    param([string] $PlanKey)

    $gapsPath = Join-Path (Join-Path $PlansRoot $PlanKey) 'gaps.md'
    if (-not (Test-Path -LiteralPath $gapsPath)) {
        Exit-WithError -Message "no gap ledger at $gapsPath" `
                       -NextAction 'run review-gap-attributor after a review and write its output there'
    }

    $lines    = @([System.IO.File]::ReadAllLines($gapsPath))
    $rows     = @()
    $unparsed = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $t = $lines[$i].Trim()
        # The label may hold two levels of nested parentheses (`DisableBaseline(disable: false)`,
        # `CAST(x AS NVarChar(Max))`, #6194); a row the pattern still misses is reported, not dropped (#6061: two such
        # rows vanished from the aggregate without a word).
        if ($t -notmatch '^-\s+\*\*([A-Za-z0-9_-]+)\*\*(?:\s*\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\))?\s*[-—]+\s*(.+)$') {
            # Looser than the ID class above, so an ID shape it rejects is reported, not dropped (#5942: `NOTE-EF_MYSQL`;
            # #6277 round 6: IDs with a space, `**igor-tkachev MIN004**`, slipped past a no-space fallback too).
            if ($lines[$i] -match '^-\s+\*\*[^*]+\*\*') { $unparsed += $t }
            continue
        }
        $id   = $Matches[1]
        $rest = $Matches[2]

        $cls         = $null
        $gate        = $null
        $preventable = $null
        if ($rest -match '^not-a-gap:\s*([a-z0-9-]+)') {
            $cls = 'not-a-gap: ' + $Matches[1]
        }
        elseif ($rest -match '(GAP-\d+)') {
            $cls = $Matches[1]
            # The gate is the segment just before `preventable:`, which may carry a note (`G-02 (never ran)`); a G-nn
            # cited in the reasoning is not it (#6178: rows with gate `—` reported G-01).
            if ($rest -match '\s[-—]+\s+\(?(G-\d+[a-z]*)(?:(?!\s[-—]+\s).)*\s[-—]+\s+preventable:') { $gate = $Matches[1] }
            elseif ($rest -match '\bGate:\s*(G-\d+[a-z]*)')                                    { $gate = $Matches[1] }
            if ($rest -match 'preventable:\s*(yes|partly|no)')       { $preventable = $Matches[1] }

            # The spec keeps the gate and verdict on the row line, but a row that moved them into an indented
            # `- Gate: … — preventable: …` sub-bullet (round 8 of #5959) is read from there rather than reported null.
            if ($null -eq $preventable) {
                for ($j = $i + 1; $j -lt $lines.Count -and $lines[$j] -match '^\s+\S'; $j++) {
                    if ($lines[$j] -notmatch '^\s+-\s+Gate:\s*(.*)$') { continue }
                    $tail = $Matches[1]
                    $gate = if ($tail -match '^(G-\d+)') { $Matches[1] } else { $null }
                    if ($tail -match 'preventable:\s*(yes|partly|no)') { $preventable = $Matches[1] }
                    break
                }
            }
        }
        else { continue }

        $rows += [ordered]@{ id = $id; class = $cls; gate = $gate; preventable = $preventable }
    }

    if ($rows.Count -eq 0) {
        Exit-WithError -Message "no parseable attribution rows in $gapsPath" `
                       -NextAction 'each row must read: - **<ID>** - <GAP-nn> - <detail> - <G-nn | -> - preventable: yes|partly|no'
    }

    $byClass = @{}
    foreach ($r in $rows) {
        if (-not $byClass.ContainsKey($r.class)) { $byClass[$r.class] = 0 }
        $byClass[$r.class] = $byClass[$r.class] + 1
    }
    $counts = @($byClass.GetEnumerator() | Sort-Object -Property Value -Descending |
        ForEach-Object { [ordered]@{ class = $_.Key; count = $_.Value } })

    # The dominant class ignores the not-a-gap outcomes: those are findings about
    # the adjudication, not about the design pass. GAP-10 is excluded from the
    # ranking unless it *strictly* outnumbers every actionable class - it is the
    # floor, so on a tie the class someone can actually act on wins. Ties among
    # actionable classes break by id so the output is deterministic.
    $unpreventable = @($rows | Where-Object { $_.class -eq 'GAP-10' }).Count
    $actionable    = @($counts | Where-Object { $_.class -like 'GAP-*' -and $_.class -ne 'GAP-10' } |
        Sort-Object -Property @{ Expression = 'count'; Descending = $true }, @{ Expression = 'class'; Descending = $false })

    $dominant = $null
    if ($actionable.Count -gt 0) { $dominant = $actionable[0].class }
    if ($unpreventable -gt 0 -and ($actionable.Count -eq 0 -or $unpreventable -gt $actionable[0].count)) {
        $dominant = 'GAP-10'
    }

    $ratio = if ($rows.Count -gt 0) { [math]::Round($unpreventable / $rows.Count, 2) } else { 0 }

    $signal = $null
    if ($ratio -ge 0.6) {
        $signal = 'GAP-10 dominates - the design pass is not earning its cost on this shape of work. Cut the ceremony rather than defending it.'
    }

    Write-JsonOutput ([ordered]@{
        ok                 = $true
        action             = 'gap-report'
        key                = $PlanKey
        path               = $gapsPath
        findings           = $rows.Count
        dominantClass      = $dominant
        unpreventableRatio = $ratio
        calibrationSignal  = $signal
        counts             = @($counts)
        rows               = @($rows)
        unparsedRows       = @($unparsed)
    })
}

# ---------------------------------------------------------------- section

# A Tier L plan runs to hundreds of KB, in lines of several KB that Read truncates and Grep returns whole (#5943: two
# agents in one review fell back to ad-hoc substring extraction, one probing for a plan-section script that did not exist).
function Invoke-Section {
    param([string] $PlanKey)

    $path  = Get-PlanPath -PlanKey $PlanKey
    $lines = Read-PlanLines -Path $path

    $index = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^##\s+(P\d+)\b(.*)$') {
            if ($index.Count -gt 0) { $index[-1].endLine = $i }
            $index += [ordered]@{ id = $Matches[1]; heading = $Matches[2].Trim(); startLine = $i + 1; endLine = $lines.Count; chars = 0 }
        }
    }
    foreach ($b in $index) {
        for ($n = $b.startLine; $n -le $b.endLine; $n++) { $b.chars += $lines[$n - 1].Length }
    }

    $wanted = @()
    if (-not [string]::IsNullOrWhiteSpace($Section -join ',')) {
        $wanted = @(($Section -join ',').Split(',', [StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { $_.Trim().ToUpperInvariant() })
        $known  = @($index | ForEach-Object { $_.id })
        $bad    = @($wanted | Where-Object { $known -notcontains $_ })
        if ($bad.Count -gt 0) {
            Exit-WithError -Message "no block $($bad -join ', ') in $path" -NextAction "pass -Section with ids from: $($known -join ', ')"
        }
    }
    $blocks = if ($wanted.Count -gt 0) { @($index | Where-Object { $wanted -contains $_.id }) } else { @($index) }

    $result = [ordered]@{ ok = $true; action = 'section'; key = $PlanKey; path = $path; sections = @($blocks) }

    if ($wanted.Count -eq 0 -and [string]::IsNullOrWhiteSpace($Match)) {
        Write-JsonOutput $result
        return
    }

    $numbers = if ($wanted.Count -gt 0) {
        @($blocks | ForEach-Object { $_.startLine..$_.endLine })
    } else {
        @(1..$lines.Count)
    }

    if (-not [string]::IsNullOrWhiteSpace($Match)) {
        try { $rx = [regex]::new($Match, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
        catch { Exit-WithError -Message "-Match is not a valid regex: $($_.Exception.Message)" -NextAction 'escape the pattern, or pass a plain word' }

        $hits = @()
        foreach ($n in $numbers) {
            $text = $lines[$n - 1]
            $id   = 'header'
            foreach ($b in $index) { if ($n -ge $b.startLine -and $n -le $b.endLine) { $id = $b.id } }
            # Hits whose windows overlap on one line merge into one snippet.
            $windows = @()
            foreach ($m in $rx.Matches($text)) {
                $s = [Math]::Max(0, $m.Index - $Context)
                $e = [Math]::Min($text.Length, $m.Index + $m.Length + $Context)
                if ($windows.Count -gt 0 -and $s -le $windows[-1][1]) { $windows[-1][1] = [Math]::Max($windows[-1][1], $e) }
                else { $windows += , @($s, $e) }
            }
            foreach ($w in $windows) {
                $pre  = if ($w[0] -gt 0) { '...' } else { '' }
                $post = if ($w[1] -lt $text.Length) { '...' } else { '' }
                $hits += "L$n [$id]: $pre$($text.Substring($w[0], $w[1] - $w[0]))$post"
            }
        }
        $result.matchCount = $hits.Count
        $result.matches    = @($hits)
        Write-JsonOutput $result
        return
    }

    $out = @()
    foreach ($n in $numbers) {
        $text = $lines[$n - 1]
        if ($MaxLineChars -le 0 -or $text.Length -le $MaxLineChars) { $out += "L${n}: $text"; continue }
        for ($o = 0; $o -lt $text.Length; $o += $MaxLineChars) {
            $tag   = if ($o -eq 0) { "L${n}" } else { "L${n}+" }
            $out  += "${tag}: $($text.Substring($o, [Math]::Min($MaxLineChars, $text.Length - $o)))"
        }
    }
    $result.lines = @($out)
    Write-JsonOutput $result
}

# ---------------------------------------------------------------- dispatch

$repoRoot = if ([string]::IsNullOrWhiteSpace($RepoRoot)) { Get-RepoRoot } else { (Resolve-Path $RepoRoot).Path }
$planKey  = Resolve-Key -Explicit $Key -RepoRoot $repoRoot

switch ($Action) {
    'init'      { Invoke-Init      -PlanKey $planKey -RepoRoot $repoRoot }
    'validate'  { Invoke-Validate  -PlanKey $planKey -RepoRoot $repoRoot }
    'gates'     { Invoke-Gates     -PlanKey $planKey }
    'reconcile'  { Invoke-Reconcile  -PlanKey $planKey -RepoRoot $repoRoot }
    'gap-report' { Invoke-GapReport  -PlanKey $planKey }
    'section'    { Invoke-Section    -PlanKey $planKey }
}

# without it a caller's $LASTEXITCODE keeps its previous value, or stays $null, after a success
exit 0
