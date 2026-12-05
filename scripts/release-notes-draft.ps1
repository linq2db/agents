#!/usr/bin/env pwsh
<#
release-notes-draft.ps1 — deterministic plumbing for the release-notes
automation (`/release-notes` skill).

This script does NOT compose prose. The agent writes the user-facing change
text (per the provider-claim-verification discipline) and hands it to this
script as manifest fields; the script wraps it in the draft scaffolding,
writes the per-PR draft file idempotently, harvests drafts at release time,
and generates the version's release-notes page of the docs site.

Draft store: one file per PR at `<corpus>/release-notes/<pr>.md` (corpus =
this script's parent directory). The script writes files only — it never
commits or pushes; the skill owns the corpus git step.

Actions
-------

  find        Locate the PR's draft file and parse its state.
              In:  -Pr <n>
              Out: { ok, present, path?, state: { lastSha, omit,
                     includeBrief, markerVersion } }

  upsert      Create or overwrite the draft file. An absent lastSha is
              looked up (PR head); a verified write deletes the manifest.
              In:  -ManifestFile { pr, lastSha?, omit, includeBrief,
                                   fullText, briefText }
              Out: { ok, path, lastSha, created|patched, verify: { ok,
                     sentLength, storedLength } }

  harvest     Collect every milestone PR's draft (flags + full + brief text).
              In:  -Milestone <ver> [-PlanFile <path>] [-Repo] [-Version]
              Out (stdout): counts + harvestFile path
              File: .build/.agents/release-<ver>-notes-harvest.json
                    { items[]: { pr, hasDraft, omit, includeBrief, lastSha,
                                 fullText, briefText, linkedIssues[] } }

  apply-docs  Generate docs/source/documentation/release-notes/<version>.md in a
              linq2db checkout (idempotent — full-page rebuild), then rebuild
              that folder's toc.yml and index.md from the version pages present
              and point the home page's "What's new" link (between the
              rn:latest markers of docs/source/index.md) at the highest
              version. Deep dives come from the manifest, then from
              release-notes/<pr>.deepdive.md files, then from the existing page
              (carried forward). Writes a diff of the page; commits nothing.
              Refuses a checkout without release-notes/toc.yml or index.md
              (an older release line): run it against a master worktree.
              In:  -ManifestFile { version, prBullets[], [deepDives[]], [releaseDate] }
                   [-RepoRoot <linq2db checkout>, default: current directory]
                   [-ReleaseDate yyyy-MM-dd] (else the existing page's, else today UTC)
                     prBullets[]: { pr, [issue], component, changeType, text,
                                    [url] }
                     deepDives[]: { pr, heading, body }
              Out: { ok, page, pageAction, diffPath, bulletCount,
                     deepDiveCount, carriedForwardDeepDives, releaseDate,
                     latest, landingUpdated }

  rebuild-nav Regenerate toc.yml, index.md (current release, previous releases
              of the current major, older majors as cards, with the pages'
              release dates) and the home page's "What's new" link from the
              version pages present — e.g. after correcting a releaseDate.
              In:  [-RepoRoot <linq2db checkout>]
              Out: { ok, latest, landingUpdated }

  omit        Persist an omit decision: upsert an omit-flagged, prose-less draft
              file per PR (head SHA looked up per PR).
              In:  -Prs <n>[,<n>…] [-Repo]
              Out: { ok, results[]: { pr, ok, path, created } }

  build-manifest  Turn the harvested drafts into the cumulative apply-docs
              manifest. Parses each non-omitted draft's full text:
              `**<Component> — <type>**` headers (type: ⚠ Breaking changes /
              Added / Improved / Fixed) over `- ` bullets, and a
              `**Provider bullets**` block of `- **<Component>** — <text>`
              bullets (type Fixed; a text starting `known limitation:` goes to
              "Known limitations"). Indented continuation lines and code fences
              stay with their bullet.
              In:  -Milestone <ver> [-Version]   (run harvest first)
              Out: { ok, manifestFile, bulletCount, components{} } — exit 1 on
                   any unparseable draft, listing them in errors[]
              File: .build/.agents/release-<ver>-apply-docs.json

  sweep-plan  Find milestone PRs missing a draft file and/or missing from
              the version's release-notes page (orphan sweep — catches
              user-merged PRs). A page that does not exist yet covers nothing.
              In:  -Milestone <ver> [-PlanFile] [-RepoRoot] [-Repo] [-Version]
              Out (stdout): counts + sweepFile path
              File: .build/.agents/release-<ver>-notes-sweep.json
                    { missingDraft[]: { pr, title, url },
                      missingDocs[]:  { pr, title, url, hasDraft, omit } }

Conventions: `.claude/docs/script-authoring.md`.
Marker scheme mirrors `release-state.ps1` (start/end + machine block).
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('find','upsert','harvest','apply-docs','rebuild-nav','sweep-plan','omit','build-manifest')]
    [string]$Action,

    [int]$Pr,
    [int[]]$Prs,
    [string]$Milestone,
    [string]$Repo = 'linq2db/linq2db',
    [string]$Version,
    [string]$ManifestFile,
    [string]$PlanFile,
    [string]$RepoRoot,
    [string]$ReleaseDate
)

$global:ScriptBaseName = 'release-notes-draft'
. "$PSScriptRoot/_shared.ps1"

if (-not $Version) { $Version = $Milestone }

# -- constants ---------------------------------------------------------------

$DraftMarkerPrefix = '<!-- release-notes:draft:'      # version-agnostic find anchor
$DraftStart   = '<!-- release-notes:draft:v1:start -->'
$DraftEnd     = '<!-- release-notes:draft:v1:end -->'
$FullStart    = '<!-- rn:full:start -->'
$FullEnd      = '<!-- rn:full:end -->'
$BriefStart   = '<!-- rn:brief:start -->'
$BriefEnd     = '<!-- rn:brief:end -->'
$StateStart   = '<!-- release-notes:state'
$OmitLabel    = '**Omit from release notes**'
$BriefLabel   = '**Include in the GitHub release highlights**'
$MarkerVersion = 1

# -- paths -------------------------------------------------------------------

function Get-WorkDir {
    $dir = Join-Path (Get-Location) '.build/.agents'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return $dir
}

function Get-DraftPath {
    param([int]$PrNumber)
    return Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'release-notes') "$PrNumber.md"
}

# -- draft body parse/build --------------------------------------------------

function Get-BetweenMarkers {
    param([string]$Body, [string]$Open, [string]$Close)
    if (-not $Body) { return $null }
    $a = $Body.IndexOf($Open, [System.StringComparison]::Ordinal)
    if ($a -lt 0) { return $null }
    $a += $Open.Length
    $b = $Body.IndexOf($Close, $a, [System.StringComparison]::Ordinal)
    if ($b -lt 0) { return $null }
    return $Body.Substring($a, $b - $a).Trim("`r","`n")
}

# Parse the draft body into a state object. The checkboxes are authoritative
# for the flags (the maintainer may have ticked them by hand);
# the embedded JSON is authoritative for lastSha.
function Read-DraftState {
    param([string]$Body)
    $state = [ordered]@{ lastSha = $null; omit = $false; includeBrief = $false; markerVersion = $MarkerVersion }
    if (-not $Body) { return $state }

    # checkbox flags
    $omitRx  = [regex]::Escape($OmitLabel)
    $briefRx = [regex]::Escape($BriefLabel)
    if ($Body -match "(?m)^\s*-\s*\[(?<m>[ xX])\]\s*$omitRx")  { $state.omit         = ($Matches['m'] -match '[xX]') }
    if ($Body -match "(?m)^\s*-\s*\[(?<m>[ xX])\]\s*$briefRx") { $state.includeBrief = ($Matches['m'] -match '[xX]') }

    # machine block (JSON inside the HTML comment); lastSha + markerVersion
    $stateBlock = Get-BetweenMarkers -Body $Body -Open $StateStart -Close '-->'
    if ($stateBlock) {
        try {
            $j = $stateBlock | ConvertFrom-Json -Depth 20
            if ($j.lastSha) { $state.lastSha = [string]$j.lastSha }
            if ($j.markerVersion) { $state.markerVersion = [int]$j.markerVersion }
        } catch { }
    }
    return $state
}

function Build-DraftBody {
    param(
        [int]$PrNumber, [string]$LastSha, [bool]$Omit, [bool]$IncludeBrief,
        [string]$FullText, [string]$BriefText
    )
    $omitMark  = if ($Omit)         { 'x' } else { ' ' }
    $briefMark = if ($IncludeBrief) { 'x' } else { ' ' }
    $shortSha  = if ($LastSha -and $LastSha.Length -ge 7) { $LastSha.Substring(0,7) } else { [string]$LastSha }
    $full  = if ($FullText)  { $FullText.Trim("`r","`n") }  else { '_(none — nothing user-facing in this PR)_' }
    $brief = if ($BriefText) { $BriefText.Trim("`r","`n") } else { '_(none)_' }
    $stateJson = ([pscustomobject]@{
        lastSha       = $LastSha
        omit          = $Omit
        includeBrief  = $IncludeBrief
        markerVersion = $MarkerVersion
    } | ConvertTo-Json -Compress)

    $lines = [System.Collections.Generic.List[string]]::new()
    [void]$lines.Add($DraftStart)
    [void]$lines.Add('## 📝 Release-notes draft')
    [void]$lines.Add('')
    [void]$lines.Add("<sub>🤖 User-facing summary for [#$PrNumber](https://github.com/$Repo/pull/$PrNumber), maintained by ``/release-notes``. Tick the boxes to control how it ships; the text is regenerated when new commits land (the maintainer confirms every change).</sub>")
    [void]$lines.Add('')
    [void]$lines.Add("- [$omitMark] $OmitLabel (exclude from both the release-notes page and the GitHub release highlights)")
    [void]$lines.Add("- [$briefMark] $BriefLabel (the brief release-page notes)")
    [void]$lines.Add('')
    [void]$lines.Add('### Full release notes (docs)')
    [void]$lines.Add($FullStart)
    [void]$lines.Add($full)
    [void]$lines.Add($FullEnd)
    [void]$lines.Add('')
    [void]$lines.Add('### GitHub release highlight (brief)')
    [void]$lines.Add($BriefStart)
    [void]$lines.Add($brief)
    [void]$lines.Add($BriefEnd)
    [void]$lines.Add('')
    [void]$lines.Add('---')
    [void]$lines.Add("<sub>Generated from commit ``$shortSha``.</sub>")
    [void]$lines.Add("$StateStart")
    [void]$lines.Add($stateJson)
    [void]$lines.Add('-->')
    [void]$lines.Add($DraftEnd)
    return ($lines -join "`n")
}

# -- draft file read/write ---------------------------------------------------

# Line endings are normalised on read: a checkout with core.autocrlf yields CRLF.
function Read-DraftFile {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path, [System.Text.UTF8Encoding]::new($false)).Replace("`r`n", "`n").TrimEnd("`n")
}

function Find-Draft {
    param([int]$PrNumber)
    $path = Get-DraftPath -PrNumber $PrNumber
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $body = Read-DraftFile -Path $path
    if (-not $body.Contains($DraftMarkerPrefix)) { Exit-WithError "draft file has no '$DraftMarkerPrefix' marker: $path" }
    return [pscustomobject]@{ path = $path; body = $body }
}

# Write the draft file + byte-verify the re-read content.
function Write-Draft {
    param([int]$PrNumber, [string]$Body)
    $path = Get-DraftPath -PrNumber $PrNumber
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $created = -not (Test-Path -LiteralPath $path)
    [System.IO.File]::WriteAllText($path, "$Body`n", [System.Text.UTF8Encoding]::new($false))
    $stored = Read-DraftFile -Path $path
    return [pscustomobject]@{
        path         = $path
        created      = $created
        verifyOk     = ($stored -ceq $Body)
        sentLength   = [System.Text.Encoding]::UTF8.GetByteCount($Body)
        storedLength = [System.Text.Encoding]::UTF8.GetByteCount($stored)
    }
}

# -- merged-PR listing (for harvest / sweep) ---------------------------------

function Get-MergedMilestonePRs {
    param([string]$RepoFull, [string]$Title)
    $r = Invoke-GhJson -ArgumentList @(
        'pr','list','--repo',$RepoFull,
        '--state','closed',
        '--search', "is:pr is:merged milestone:`"$Title`"",
        '--limit','500',
        '--json','number,title,body,url,closingIssuesReferences'
    )
    if (-not $r.ok) { Exit-WithError "merged PR list failed: $($r.error)" }
    return @($r.data)
}

# Resolve the PR list for harvest/sweep: from a plan file (audit output) if
# given, else by listing merged milestone PRs.
function Resolve-MilestonePRs {
    param([string]$RepoFull, [string]$Title, [string]$Plan)
    if ($Plan) {
        if (-not (Test-Path -LiteralPath $Plan)) { Exit-WithError "plan file not found: $Plan" }
        $p = (Get-Content -Raw -LiteralPath $Plan) | ConvertFrom-Json -Depth 100
        $byPr = @{}
        foreach ($it in @($p.items)) {
            if (-not $it.prNumber) { continue }
            $n = [int]$it.prNumber
            if (-not $byPr.ContainsKey($n)) {
                $byPr[$n] = [pscustomobject]@{ number = $n; title = $it.title; url = $it.url; linkedIssues = @() }
            }
            if ($it.issueNumber) { $byPr[$n].linkedIssues = @(@($byPr[$n].linkedIssues) + [int]$it.issueNumber | Sort-Object -Unique) }
        }
        return @($byPr.Values)
    }
    $prs = Get-MergedMilestonePRs -RepoFull $RepoFull -Title $Title
    $out = @()
    foreach ($pr in $prs) {
        $out += [pscustomobject]@{
            number       = [int]$pr.number
            title        = [string]$pr.title
            url          = [string]$pr.url
            linkedIssues = @(Get-PrLinkedIssues -Pr $pr)
        }
    }
    return $out
}

# -- docs release-notes page generation --------------------------------------

$ChangeTypeOrder = @('Breaking','Added','Improved','Fixed','Changed','Removed','Other')

# Component grouping order: all project (linq2db package) areas sort before any
# database / provider area. Within each band components sort alphabetically.
#   0   = LinqToDB core (always first)
#   100 = other linq2db packages (EntityFrameworkCore, LINQPad, ...)
#   300 = linq2db CLI (last project area)
#   1000= database / provider areas (Access, ClickHouse, Oracle, SQLite, ...)
function Get-ComponentRank {
    param([string]$Name)
    if ($Name -ieq 'LinqToDB') { return 0 }
    if ($Name -ieq 'LinqToDB CLI' -or $Name -ieq 'linq2db.cli') { return 300 }
    if ($Name -imatch '^(LinqToDB|linq2db)') { return 100 }
    # Project areas whose header doesn't start with LinqToDB/linq2db need an explicit rank,
    # otherwise they fall into the 1000 database bucket and sort in among the providers.
    if ($Name -ieq 'Analyzers') { return 400 }
    return 1000
}

function Get-ChangeTypeRank {
    param([string]$Name)
    for ($i = 0; $i -lt $ChangeTypeOrder.Count; $i++) { if ($Name -ieq $ChangeTypeOrder[$i]) { return $i } }
    return $ChangeTypeOrder.Count
}

# docfx heading id (Markdig AutoIdentifiers, GitHub mode): lowercase, drop everything that isn't a
# letter / digit / space / hyphen / underscore, then spaces -> hyphens (separators are NOT collapsed,
# e.g. "A / B" -> "a--b"). A wrong id is caught by the docs build (InvalidBookmark, -WarningsAsErrors).
function Get-HeadingAnchor {
    param([string]$Heading)
    $s = ([string]$Heading).ToLowerInvariant()
    $s = [regex]::Replace($s, '[^\p{L}\p{Nd} _-]', '')
    return ($s -replace ' ', '-')
}

# Build the version page (front matter + H1, components H2, change types H3, deep dives H2).
$EnUs = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')

# 'yyyy-MM-dd' -> 'November 18, 2026'
function Format-ReleaseDate {
    param([string]$Iso, [string]$Format = 'MMMM d, yyyy')
    return ([datetime]::ParseExact($Iso, 'yyyy-MM-dd', $EnUs)).ToString($Format, $EnUs)
}

# `releaseDate:` front-matter value of a page (or $null)
function Get-PageReleaseDate {
    param([string]$Text)
    if ($Text -match '(?m)^releaseDate:\s*(\d{4}-\d{2}-\d{2})\s*$') { return $Matches[1] }
    return $null
}

function Build-VersionPage {
    param([string]$Ver, $PrBullets, $DeepDives, [string]$ReleaseDate)
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($l in @('---', "uid: release-notes-$Ver", "title: Release $Ver", "releaseDate: $ReleaseDate", '---', '', "# Release $Ver", '',
        "<p class=""release-date"">Released $(Format-ReleaseDate $ReleaseDate)</p>", '')) { [void]$lines.Add($l) }

    # map PR -> deep-dive anchor, so a bullet whose PR has a deep-dive gets a
    # "See [details](#anchor) below" link.
    $deepDiveAnchorByPr = @{}
    foreach ($d in @($DeepDives)) {
        $deepDiveAnchorByPr[[int]$d.pr] = (Get-HeadingAnchor $d.heading)
    }

    # group bullets by component, then change type
    $byComp = @{}
    foreach ($b in @($PrBullets)) {
        $comp = if ($b.component) { [string]$b.component } else { 'LinqToDB' }
        $ct   = if ($b.changeType) { [string]$b.changeType } else { 'Other' }
        if (-not $byComp.ContainsKey($comp)) { $byComp[$comp] = @{} }
        if (-not $byComp[$comp].ContainsKey($ct)) { $byComp[$comp][$ct] = @() }
        $byComp[$comp][$ct] += $b
    }

    $comps = @($byComp.Keys) | Sort-Object @{Expression={Get-ComponentRank $_}}, @{Expression={$_}}
    foreach ($comp in $comps) {
        [void]$lines.Add("## $comp")
        [void]$lines.Add('')
        $cts = @($byComp[$comp].Keys) | Sort-Object @{Expression={Get-ChangeTypeRank $_}}, @{Expression={$_}}
        foreach ($ct in $cts) {
            $label = if ($ct -ieq 'Breaking') { '### ⚠ Breaking changes' } else { "### $ct" }
            [void]$lines.Add($label)
            [void]$lines.Add('')
            # -Stable: several bullets can share one PR number (a PR spanning two change types, or
            # two separate findings from one PR). Sort-Object is unstable by default, so equal keys
            # would come out in arbitrary order and a regenerate would reshuffle already-published
            # bullets — churn in the diff and loss of the authored sequence.
            $bullets = @($byComp[$comp][$ct]) | Sort-Object -Stable @{Expression={[int]$_.pr}}
            foreach ($b in $bullets) {
                $ref = if ($b.url) { "[#$($b.pr)]($($b.url))" } else { "[#$($b.pr)](https://github.com/$Repo/issues/$($b.pr))" }
                $txt = ([string]$b.text).Trim()
                # The anchor map is keyed by PR, so every bullet of a deep-dive PR would get the link.
                # A PR can also carry an unrelated bullet (e.g. a Fixed side effect alongside its Added
                # feature); linking that one points the reader at a spotlight about something else.
                # Per-bullet noDeepDiveLink opts out.
                $skipLink = $b.PSObject.Properties['noDeepDiveLink'] -and [bool]$b.noDeepDiveLink
                if (-not $skipLink -and $deepDiveAnchorByPr.ContainsKey([int]$b.pr)) {
                    $txt = $txt.TrimEnd() + " See [details](#$($deepDiveAnchorByPr[[int]$b.pr])) below."
                }
                # A bullet ending in a code fence would get the citation glued onto the closing ```,
                # which breaks the fence; put it on its own continuation line instead.
                if ($txt -match '```\s*$') { [void]$lines.Add("- $txt`n`n  ($ref)") }
                else                       { [void]$lines.Add("- $txt ($ref)") }
            }
            [void]$lines.Add('')
        }
    }

    foreach ($d in (@($DeepDives) | Sort-Object @{Expression={[int]$_.pr}})) {
        [void]$lines.Add("<!-- rn:deepdive:#$($d.pr) -->")
        [void]$lines.Add('')
        # deep-dive spotlight at H2 (component-level peer); its body uses H3 and below
        [void]$lines.Add("## $($d.heading)")
        [void]$lines.Add('')
        [void]$lines.Add((([string]$d.body).Trim("`r","`n")))
        [void]$lines.Add('')
    }
    return (($lines -join "`n").TrimEnd() + "`n")
}

# Deep-dive blocks of an existing version page (<!-- rn:deepdive:#n --> + H2 heading + body up to
# the next deep-dive marker or the end of the page). Their bodies are never in the per-PR drafts,
# so a regenerate from a manifest that omits them would delete them; Do-ApplyDocs carries them.
function Get-ExistingDeepDives {
    param([string]$PageText)
    $text = $PageText.Replace("`r`n", "`n")
    $out = @()
    $rx = [regex]'(?s)<!-- rn:deepdive:#(?<pr>\d+) -->\n+## (?<h>[^\n]+)\n(?<body>.*?)(?=\n<!-- rn:deepdive:#|\z)'
    foreach ($dm in $rx.Matches($text)) {
        $out += [pscustomobject]@{ pr = [int]$dm.Groups['pr'].Value; heading = $dm.Groups['h'].Value.Trim(); body = $dm.Groups['body'].Value.Trim("`n") }
    }
    return $out
}

# Deep dives written ahead of the release: release-notes/<pr>.deepdive.md beside the drafts,
# first heading line = the deep-dive heading, the rest = its body.
function Get-DeepDiveFiles {
    param([int[]]$PrNumbers)
    $dir = Join-Path (Split-Path -Parent $PSScriptRoot) 'release-notes'
    $out = @()
    foreach ($n in $PrNumbers) {
        $path = Join-Path $dir "$n.deepdive.md"
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $text = [System.IO.File]::ReadAllText($path, [System.Text.UTF8Encoding]::new($false)).Replace("`r`n", "`n").Trim("`n")
        if ($text -notmatch '(?s)^#{1,6} (?<h>[^\n]+)\n(?<body>.*)$') { Exit-WithError "deep-dive file has no heading on its first line: $path" }
        $out += [pscustomobject]@{ pr = $n; heading = $Matches.h.Trim(); body = $Matches.body.Trim("`n") }
    }
    return $out
}

# Rebuild toc.yml + index.md of the release-notes folder from the version pages present, and point the
# home page's "What's new" link at the highest version. Returns @{ latest; landingUpdated }.
function Update-ReleaseNotesNav {
    param([string]$Root)
    $dir = Join-Path $Root 'docs/source/documentation/release-notes'
    $enc = [System.Text.UTF8Encoding]::new($false)
    $vers = @(Get-ChildItem -LiteralPath $dir -Filter '*.md' | Where-Object { $_.BaseName -match '^\d+(\.\d+)+$' } |
        ForEach-Object { $_.BaseName } | Sort-Object { [version]$_ } -Descending)
    $latest = $vers[0]
    $majors = @($vers | Group-Object { $_.Split('.')[0] } | Sort-Object { [int]$_.Name } -Descending)

    # every page needs a valid releaseDate; check all before writing anything
    $dates = @{}
    foreach ($v in $vers) {
        $dates[$v] = Get-PageReleaseDate ([System.IO.File]::ReadAllText((Join-Path $dir "$v.md"), $enc))
        if (-not $dates[$v]) { Exit-WithError "$v.md has no 'releaseDate: yyyy-MM-dd' front-matter line" }
        [void](Format-ReleaseDate $dates[$v])   # throws on an impossible date
    }

    $toc = [System.Collections.Generic.List[string]]::new()
    $toc.Add('- name: Overview'); $toc.Add('  href: index.md')
    $first = $true
    foreach ($g in $majors) {
        $toc.Add("- name: $($g.Name).x")
        if ($first) { $toc.Add('  expanded: true'); $first = $false }
        $toc.Add('  items:')
        foreach ($v in $g.Group) { $toc.Add("  - name: $v"); $toc.Add("    href: $v.md") }
    }
    [System.IO.File]::WriteAllText((Join-Path $dir 'toc.yml'), (($toc -join "`n") + "`n"), $enc)

    # overview: the current major as "Current" + "Previous Releases", older majors as cards under "Older Versions"
    $dateSpan = { param($v) if ($dates[$v]) { "<span class=""release-date"">$(Format-ReleaseDate $dates[$v])</span>" } else { '' } }
    $idx = [System.Collections.Generic.List[string]]::new()
    foreach ($l in @('---', 'uid: release-notes', 'title: Release Notes', '_disableNextArticle: true', '---', '', '# Release Notes', '', '## Current', '',
        '<div class="release-current">',
        "<a href=""$latest.md"" class=""release-current-version"">$latest</a>",
        (& $dateSpan $latest),
        '</div>')) { $idx.Add($l) }
    $current = @($majors[0].Group | Select-Object -Skip 1)
    if ($current.Count) {
        $idx.Add(''); $idx.Add('## Previous Releases'); $idx.Add(''); $idx.Add('<ul class="release-list">')
        foreach ($v in $current) { $idx.Add("<li><a href=""$v.md"">$v</a> $(& $dateSpan $v)</li>") }
        $idx.Add('</ul>')
    }
    if ($majors.Count -gt 1) {
        $idx.Add(''); $idx.Add('## Older Versions'); $idx.Add(''); $idx.Add('<div class="row g-4 my-2 release-majors">')
        foreach ($g in ($majors | Select-Object -Skip 1)) {
            $known = @($g.Group | Where-Object { $dates[$_] } | ForEach-Object { $dates[$_] } | Sort-Object)
            $range = ''
            if ($known.Count) {
                $from = Format-ReleaseDate $known[0] 'MMMM yyyy'; $to = Format-ReleaseDate $known[-1] 'MMMM yyyy'
                $range = if ($from -ceq $to) { $from } else { "$from – $to" }
            }
            $idx.Add('<div class="col-md-6 col-xl-4">'); $idx.Add('<div class="card h-100">'); $idx.Add('<div class="card-body">')
            $idx.Add("<h3 id=""version-$($g.Name)"" class=""h5 card-title no-anchor"">Version $($g.Name)</h3>")
            if ($range) { $idx.Add("<p class=""card-subtitle mb-3 release-date"">$range</p>") }
            $idx.Add('<ul class="release-list">')
            foreach ($v in $g.Group) { $idx.Add("<li><a href=""$v.md"">$v</a> $(& $dateSpan $v)</li>") }
            $idx.Add('</ul>'); $idx.Add('</div>'); $idx.Add('</div>'); $idx.Add('</div>')
        }
        $idx.Add('</div>')
    }
    [System.IO.File]::WriteAllText((Join-Path $dir 'index.md'), (($idx -join "`n") + "`n"), $enc)

    $landingPath = Join-Path $Root 'docs/source/index.md'
    $landing = [System.IO.File]::ReadAllText($landingPath, $enc)
    $rx = [regex]'(?s)(<!-- rn:latest:start -->\r?\n).*?(\r?\n<!-- rn:latest:end -->)'
    if (-not $rx.IsMatch($landing)) { Exit-WithError "rn:latest markers not found in $landingPath" }
    $link = "<a href=""documentation/release-notes/$latest.md"" class=""btn btn-link px-0""><i class=""bi bi-megaphone""></i> What's new</a>"
    $updated = $rx.Replace($landing, { param($m) $m.Groups[1].Value + $link + $m.Groups[2].Value }, 1)
    $changed = $updated -cne $landing
    if ($changed) { [System.IO.File]::WriteAllText($landingPath, $updated, $enc) }
    return [pscustomobject]@{ latest = $latest; landingUpdated = $changed }
}

# -- actions -----------------------------------------------------------------

function Do-Find {
    if (-not $Pr) { Exit-WithError '-Pr required for find' }
    $c = Find-Draft -PrNumber $Pr
    if (-not $c) {
        Write-JsonOutput ([ordered]@{ ok = $true; action = 'find'; pr = $Pr; present = $false; state = $null })
        return
    }
    $state = Read-DraftState -Body $c.body
    Write-JsonOutput ([ordered]@{
        ok = $true; action = 'find'; pr = $Pr; present = $true
        path = $c.path; state = $state
    })
}

function Do-Upsert {
    $m = Read-ManifestFromFileOrStdin -ManifestFile $ManifestFile
    if (-not (Test-IsInteger $m.pr) -or [long]$m.pr -le 0) { Exit-WithError 'manifest.pr (positive int) required' }
    $prNum = [int]$m.pr
    $lastSha = [string]$m.lastSha
    if (-not $lastSha) {
        $sha = Invoke-Gh -ArgumentList @('pr','view',[string]$prNum,'--repo',$Repo,'--json','headRefOid','--jq','.headRefOid')
        if (-not $sha.ok) { Exit-WithError "head lookup failed for #${prNum}: $($sha.error)" -NextAction 'set manifest.lastSha to the PR head SHA and re-invoke' }
        $lastSha = $sha.stdout.Trim()
    }
    $omit = [bool]$m.omit
    $includeBrief = [bool]$m.includeBrief
    $fullText  = [string]$m.fullText
    $briefText = [string]$m.briefText

    $body = Build-DraftBody -PrNumber $prNum -LastSha $lastSha -Omit $omit -IncludeBrief $includeBrief -FullText $fullText -BriefText $briefText
    $res  = Write-Draft -PrNumber $prNum -Body $body
    if ($res.verifyOk -and $ManifestFile) { Remove-Item -LiteralPath $ManifestFile -ErrorAction SilentlyContinue }
    Write-JsonOutput ([ordered]@{
        ok = $res.verifyOk; action = 'upsert'; pr = $prNum; path = $res.path; lastSha = $lastSha
        patched = -not $res.created; created = $res.created
        verify = [ordered]@{ ok = $res.verifyOk; sentLength = $res.sentLength; storedLength = $res.storedLength }
    })
    if (-not $res.verifyOk) { exit 2 }
}

function Do-Omit {
    $list = @($Prs | Where-Object { $_ -gt 0 })
    if (-not $list) { Exit-WithError '-Prs <n>[,<n>…] required for omit' }
    $results = New-Object 'System.Collections.Generic.List[object]'
    foreach ($n in $list) {
        $sha = Invoke-Gh -ArgumentList @('pr','view',[string]$n,'--repo',$Repo,'--json','headRefOid','--jq','.headRefOid')
        if (-not $sha.ok) { $results.Add([ordered]@{ pr = $n; ok = $false; error = "head lookup failed: $($sha.error)" }) | Out-Null; continue }
        $body = Build-DraftBody -PrNumber $n -LastSha $sha.stdout.Trim() -Omit $true -IncludeBrief $false -FullText '' -BriefText ''
        $res  = Write-Draft -PrNumber $n -Body $body
        $results.Add([ordered]@{ pr = $n; ok = $res.verifyOk; path = $res.path; created = $res.created }) | Out-Null
    }
    $allOk = -not ($results | Where-Object { -not $_.ok })
    Write-JsonOutput ([ordered]@{ ok = $allOk; action = 'omit'; results = $results.ToArray() })
    if (-not $allOk) { exit 1 }
}

function Do-BuildManifest {
    if (-not $Version) { Exit-WithError '-Milestone (or -Version) required for build-manifest' }
    $harvestPath = Join-Path (Get-WorkDir) "release-$Version-notes-harvest.json"
    if (-not (Test-Path -LiteralPath $harvestPath)) { Exit-WithError "harvest file not found: $harvestPath — run -Action harvest first" }
    $h = [System.IO.File]::ReadAllText($harvestPath, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
    $typeMap = @{ '⚠ Breaking changes' = 'Breaking'; 'Added' = 'Added'; 'Improved' = 'Improved'; 'Fixed' = 'Fixed' }
    $bullets = New-Object 'System.Collections.Generic.List[object]'
    $errors  = New-Object 'System.Collections.Generic.List[string]'

    $flush = {
        param($prNum, $comp, $type, $buf)
        if (-not $buf) { return }
        $text = (($buf -join "`n").TrimEnd()) -replace '^- ', ''
        if ($comp -eq '*provider*') {
            if ($text -notmatch '^\*\*(?<c>[^*]+)\*\* — (?<t>[\s\S]*)$') { $errors.Add("#${prNum}: provider bullet not '- **<Component>** — <text>'"); return }
            $comp = $Matches.c; $text = $Matches.t
            if ($text -match '^known limitation: (?<t>[\s\S]*)$') { $type = 'Known limitations'; $text = $Matches.t }
            $text = $text.Substring(0, 1).ToUpperInvariant() + $text.Substring(1)
        }
        if (-not $comp -or -not $type) { $errors.Add("#${prNum}: bullet outside a component header"); return }
        $bullets.Add([ordered]@{ pr = $prNum; component = $comp; changeType = $type; text = $text; url = "https://github.com/$Repo/pull/$prNum" }) | Out-Null
    }

    foreach ($it in @($h.items) | Where-Object { $_.hasDraft -and -not $_.omit }) {
        $prNum = [int]$it.pr; $comp = $null; $type = $null; $buf = $null
        foreach ($line in ([string]$it.fullText -split "`r?`n")) {
            if ($line -match '^\*\*Provider bullets\*\*\s*$') {
                & $flush $prNum $comp $type $buf; $buf = $null; $comp = '*provider*'; $type = 'Fixed'; continue
            }
            if ($line -match '^\*\*(?<c>.+?) — (?<t>.+?)\*\*\s*$') {
                & $flush $prNum $comp $type $buf; $buf = $null
                $comp = $Matches.c; $type = $typeMap[$Matches.t]
                if (-not $type) { $errors.Add("#${prNum}: unknown change type '$($Matches.t)'") }
                continue
            }
            if ($line -match '^- ') { & $flush $prNum $comp $type $buf; $buf = @($line); continue }
            if ($null -ne $buf) { $buf += $line }
            elseif ($line.Trim()) { $errors.Add("#${prNum}: text outside a bullet: $line") }
        }
        & $flush $prNum $comp $type $buf
    }

    if ($errors.Count) {
        Write-JsonOutput ([ordered]@{ ok = $false; action = 'build-manifest'; errors = $errors.ToArray() })
        exit 1
    }
    $manifest = [ordered]@{ version = $Version; prBullets = $bullets.ToArray(); deepDives = @() }
    $manifestPath = Join-Path (Get-WorkDir) "release-$Version-apply-docs.json"
    [System.IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 10), [System.Text.UTF8Encoding]::new($false))
    $byComp = [ordered]@{}
    foreach ($b in $bullets) { $byComp[$b.component] = 1 + [int]$byComp[$b.component] }
    Write-JsonOutput ([ordered]@{ ok = $true; action = 'build-manifest'; manifestFile = $manifestPath; bulletCount = $bullets.Count; components = $byComp })
}

function Do-Harvest {
    if (-not $Milestone) { Exit-WithError '-Milestone required for harvest' }
    $prs = Resolve-MilestonePRs -RepoFull $Repo -Title $Milestone -Plan $PlanFile
    $items = New-Object 'System.Collections.Generic.List[object]'
    foreach ($pr in $prs) {
        $c = Find-Draft -PrNumber ([int]$pr.number)
        if (-not $c) {
            $items.Add([ordered]@{
                pr = [int]$pr.number; title = $pr.title; hasDraft = $false
                omit = $false; includeBrief = $false; lastSha = $null
                fullText = $null; briefText = $null; linkedIssues = @($pr.linkedIssues)
            }) | Out-Null
            continue
        }
        $state = Read-DraftState -Body $c.body
        $items.Add([ordered]@{
            pr = [int]$pr.number; title = $pr.title; hasDraft = $true
            omit = $state.omit; includeBrief = $state.includeBrief; lastSha = $state.lastSha
            fullText  = (Get-BetweenMarkers -Body $c.body -Open $FullStart  -Close $FullEnd)
            briefText = (Get-BetweenMarkers -Body $c.body -Open $BriefStart -Close $BriefEnd)
            linkedIssues = @($pr.linkedIssues)
        }) | Out-Null
    }
    $harvestPath = Join-Path (Get-WorkDir) "release-$Version-notes-harvest.json"
    $payload = [ordered]@{ ok = $true; action = 'harvest'; milestone = $Milestone; harvestFile = $harvestPath; items = $items.ToArray() }
    [System.IO.File]::WriteAllText($harvestPath, ($payload | ConvertTo-Json -Depth 100), [System.Text.UTF8Encoding]::new($false))
    $briefCount = @($items | Where-Object { $_.includeBrief -and -not $_.omit }).Count
    Write-JsonOutput ([ordered]@{
        ok = $true; action = 'harvest'; milestone = $Milestone; harvestFile = $harvestPath
        counts = [ordered]@{ total = $items.Count; withDraft = @($items | Where-Object { $_.hasDraft }).Count; brief = $briefCount; omitted = @($items | Where-Object { $_.omit }).Count }
    })
}

function Get-RepoRoot {
    $root = if ($RepoRoot) { $RepoRoot } else { (Get-Location).Path }
    return (Resolve-Path -LiteralPath $root).Path
}

function Do-ApplyDocs {
    $m = Read-ManifestFromFileOrStdin -ManifestFile $ManifestFile
    $ver = if ($m.version) { [string]$m.version } else { $Version }
    if (-not $ver) { Exit-WithError 'manifest.version (or -Version) required' }
    if ($ver -notmatch '^\d+(\.\d+)+$') { Exit-WithError "version '$ver' is not a release version (digits and dots)" }
    $root = Get-RepoRoot
    $dir  = Join-Path $root 'docs/source/documentation/release-notes'
    foreach ($need in 'toc.yml', 'index.md') {
        if (-not (Test-Path -LiteralPath (Join-Path $dir $need))) {
            Exit-WithError "$(Join-Path $dir $need) not found — this checkout predates the release-notes pages (an older release line?); run apply-docs against a master worktree"
        }
    }
    $pagePath = Join-Path $dir "$ver.md"
    $enc = [System.Text.UTF8Encoding]::new($false)
    $existed = Test-Path -LiteralPath $pagePath
    $oldText = if ($existed) { [System.IO.File]::ReadAllText($pagePath, $enc) } else { '' }

    # deep dives: manifest first, then <pr>.deepdive.md files, then the existing page (carried forward)
    $manifestDeepDives = @($m.deepDives | Where-Object { $_ })
    $have = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($d in $manifestDeepDives) { [void]$have.Add([int]$d.pr) }
    $fileDeepDives = @(Get-DeepDiveFiles -PrNumbers @(@($m.prBullets) | ForEach-Object { [int]$_.pr } | Sort-Object -Unique) | Where-Object { -not $have.Contains([int]$_.pr) })
    foreach ($d in $fileDeepDives) { [void]$have.Add([int]$d.pr) }
    $carried = @(Get-ExistingDeepDives -PageText $oldText | Where-Object { -not $have.Contains([int]$_.pr) })
    $deepDives = @($manifestDeepDives + $fileDeepDives + $carried)

    # release date: manifest / -ReleaseDate, else the existing page's, else today (UTC) — the prep date, which can
    # precede the NuGet publish by a day or two; correct it with -ReleaseDate if the release slips
    $date = if ($ReleaseDate) { $ReleaseDate } elseif ($m.PSObject.Properties['releaseDate'] -and $m.releaseDate) { [string]$m.releaseDate } else { Get-PageReleaseDate $oldText }
    if (-not $date) { $date = [datetime]::UtcNow.ToString('yyyy-MM-dd') }
    if ($date -notmatch '^\d{4}-\d{2}-\d{2}$') { Exit-WithError "release date '$date' is not yyyy-MM-dd" }

    $page = Build-VersionPage -Ver $ver -PrBullets $m.prBullets -DeepDives $deepDives -ReleaseDate $date
    [System.IO.File]::WriteAllText($pagePath, $page, $enc)

    # diff of the page (a new page diffs against an empty file)
    $before = Join-Path (Get-WorkDir) "release-$ver-docs.before.md"
    [System.IO.File]::WriteAllText($before, $oldText.Replace("`r`n", "`n"), $enc)
    $diff = Invoke-Git -ArgumentList @('diff','--no-index','--no-color','--', $before, $pagePath) -WorkingDirectory $root
    $diffPath = Join-Path (Get-WorkDir) "release-$ver-docs.diff"
    [System.IO.File]::WriteAllText($diffPath, [string]$diff.stdout, $enc)
    Remove-Item -LiteralPath $before -Force

    $nav = Update-ReleaseNotesNav -Root $root
    Write-JsonOutput ([ordered]@{
        ok = $true; action = 'apply-docs'; page = $pagePath
        pageAction = $(if (-not $existed) { 'created' } elseif ($oldText.Replace("`r`n", "`n") -ceq $page) { 'unchanged' } else { 'replaced' })
        diffPath = $diffPath; bulletCount = @($m.prBullets).Count; deepDiveCount = $deepDives.Count
        carriedForwardDeepDives = $carried.Count; releaseDate = $date; latest = $nav.latest; landingUpdated = $nav.landingUpdated
    })
}

function Do-RebuildNav {
    $root = Get-RepoRoot
    if (-not (Test-Path -LiteralPath (Join-Path $root 'docs/source/documentation/release-notes/toc.yml'))) {
        Exit-WithError "no release-notes folder under $root (an older release line?)"
    }
    $nav = Update-ReleaseNotesNav -Root $root
    Write-JsonOutput ([ordered]@{ ok = $true; action = 'rebuild-nav'; latest = $nav.latest; landingUpdated = $nav.landingUpdated })
}

function Do-SweepPlan {
    if (-not $Milestone) { Exit-WithError '-Milestone required for sweep-plan' }
    $prs = Resolve-MilestonePRs -RepoFull $Repo -Title $Milestone -Plan $PlanFile

    # the version's release-notes page in the given checkout; absent = nothing covered yet
    $pagePath = Join-Path (Get-RepoRoot) "docs/source/documentation/release-notes/$Version.md"
    $pageExists = Test-Path -LiteralPath $pagePath
    $pageText = if ($pageExists) { [System.IO.File]::ReadAllText($pagePath, [System.Text.UTF8Encoding]::new($false)) } else { '' }

    $missingDraft = New-Object 'System.Collections.Generic.List[object]'
    $missingDocs  = New-Object 'System.Collections.Generic.List[object]'
    foreach ($pr in $prs) {
        $prNum = [int]$pr.number
        $c = Find-Draft -PrNumber $prNum
        $hasDraft = [bool]$c
        $omit = $false
        if ($c) { $omit = (Read-DraftState -Body $c.body).omit }
        if (-not $hasDraft) {
            $missingDraft.Add([ordered]@{ pr = $prNum; title = $pr.title; url = $pr.url }) | Out-Null
        }
        # page coverage: covered if the PR# or any linked issue# is mentioned
        $covered = (Test-MentionsRef -Text $pageText -N $prNum)
        if (-not $covered) {
            foreach ($iss in @($pr.linkedIssues)) {
                if (Test-MentionsRef -Text $pageText -N ([int]$iss)) { $covered = $true; break }
            }
        }
        if (-not $covered -and -not $omit) {
            $missingDocs.Add([ordered]@{ pr = $prNum; title = $pr.title; url = $pr.url; hasDraft = $hasDraft; omit = $omit }) | Out-Null
        }
    }

    $sweepPath = Join-Path (Get-WorkDir) "release-$Version-notes-sweep.json"
    $payload = [ordered]@{
        ok = $true; action = 'sweep-plan'; milestone = $Milestone; sweepFile = $sweepPath
        page = $pagePath; pageExists = $pageExists
        missingDraft = $missingDraft.ToArray(); missingDocs = $missingDocs.ToArray()
    }
    [System.IO.File]::WriteAllText($sweepPath, ($payload | ConvertTo-Json -Depth 100), [System.Text.UTF8Encoding]::new($false))
    Write-JsonOutput ([ordered]@{
        ok = $true; action = 'sweep-plan'; milestone = $Milestone; sweepFile = $sweepPath
        page = $pagePath; pageExists = $pageExists
        counts = [ordered]@{ total = @($prs).Count; missingDraft = $missingDraft.Count; missingDocs = $missingDocs.Count }
    })
}

# -- dispatch ----------------------------------------------------------------

switch ($Action) {
    'find'       { Do-Find }
    'upsert'     { Do-Upsert }
    'harvest'    { Do-Harvest }
    'apply-docs' { Do-ApplyDocs }
    'rebuild-nav' { Do-RebuildNav }
    'sweep-plan' { Do-SweepPlan }
    'omit'           { Do-Omit }
    'build-manifest' { Do-BuildManifest }
    default      { Exit-WithError "unknown action: $Action" }
}
