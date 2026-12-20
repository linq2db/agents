#!/usr/bin/env pwsh
<#
Whole-diff structural scan of a PR's baselines branch.

Why this wrapper exists
-----------------------
`/review-pr` step 8 rule 4 requires the *parent skill* (not the
`baselines-reviewer` subagent) to ground the baselines section in its own
measurements: headline A/M/D counts from the three-dot range, a net-line
split so cosmetic churn is separated from real SQL, a per-file delta for the
structural signal the PR's mechanism would move, and a provider histogram
bounding the blast radius. The subagent's grouped summary is sample-based and
has repeatedly under-reported these.

Hand-rolling the scan means several `git diff` calls plus throwaway analysis
scripts on every review. This does it in one call.

The rename map is the part that generalises: it normalises every parameter
identifier on both sides of each changed line-pair and byte-compares the
result, which turns "this change is name-only" from an author's claim into a
measurement — `mismatches` is 0 exactly when nothing but identifiers moved.

Invocation
----------
    pwsh -NoProfile -File .claude/scripts/baselines-pr-scan.ps1 -Pr 5733

Run it in the background on a branch with thousands of files: 7,220 files took
longer than the 2-minute foreground default. (#6277)

Parameters
----------
  -Pr <int>            required — PR number, resolves branch `baselines/pr_<n>`
  -Clone <path>        default `../linq2db.baselines`, else the primary clone's
                       sibling (so it also resolves from a worktree)
  -BaseRef <ref>       default `origin/master`
  -ParentPr <int>      for a stacked PR: the parent PR whose `baselines/pr_<parent>`
                       branch carries deltas this branch inherits. See
                       `parentInherited` below.
  -Signal <regex>      default `^\s*DECLARE\s` — the structural signal counted
                       per file on the added and removed sides. Override for a
                       mechanism whose fingerprint is not a parameter DECLARE
                       (e.g. `^\s*ORDER BY` , `\bas \[c\d+\]`).
  -IdentifierPrefixes  default `@:?$` — characters that introduce a parameter
                       identifier across providers. Used by the normaliser.
  -StripWrapper <fn>   a SQL function name (e.g. `toDateTime64`). Each changed
                       line pair is compared again with every `<fn>(inner, …last)`
                       call replaced by `inner`, nested calls included; see
                       `wrapper` below. Omitted: `wrapper` is null.
  -StripRegex <re>     a regex removed from both sides of each modified file's
                       change-block before they are compared again (e.g. `\$` for
                       a YDB parameter-sigil change); see `strip` below. Omitted:
                       `strip` is null.
  -SourceRepo <path>   default: the linq2db checkout this script sits in. Read
                       with -SourceRef for `staleKeys`.
  -SourceRef <ref>     default `origin/pr/<Pr>` — the PR head whose `Tests/` tree
                       `staleKeys` checks the added test names against.
  -SinceCommit <sha>   a commit on the branch: the newest commit of the previous CI
                       run, as listed now by `git log <BaseRef>..origin/baselines/pr_<n>`
                       (CI replays earlier runs' commits when it recreates the branch,
                       so take the sha from the current listing, not an old one). See
                       `since` below. Omitted: `since` is null.
  -NoFetch             skip the `git fetch` of the baselines branch.
  -MaxRenameTests <int> default 40 — cap on test names listed per rename.
  -MaxAddedTests <int>  default 60 — cap on `addedTests.tests` entries listed.
  -OutFile <path>      write the JSON there and print one compact line
                       ({ ok, outFile, bytes, status, counts, inherited }), so
                       the scan runs once and the file is queried after.

Output (stdout, single JSON object)
-----------------------------------
  {
    "status": "ok" | "branch_missing",
    "branch": "baselines/pr_5733",
    "branchTip":  { "sha": "...", "dateIso": "...", "subject": "..." },
    "counts": { "added": 0, "modified": 1335, "deleted": 0 },
    "lines":  { "added": 6784, "removed": 6784,
                "netZeroFiles": 1335, "netPositiveFiles": 0, "netNegativeFiles": 0 },
    "netPositive": [ { "file": "...", "add": 9, "del": 3 }, ... ],
    "netNegative": [ ... ],
    "permutation": { "pureFiles": 158, "impureFiles": 9,
                     "impure": [ { "file": "...", "onlyAdded": [ "..." ],
                                   "onlyRemoved": [ "..." ] } ] },
    "signal": { "pattern": "^\\s*DECLARE\\s", "added": 2267, "removed": 2267,
                "filesWithDelta": [ { "file": "...", "added": 4, "removed": 2 } ] },
    "casts":  { "prefix":  { "added": 547, "removed": 494 },
                "postfix": { "added": 66,  "removed": 309 },
                "perFileLosses": [ { "file": "...", "prefixNet": 0, "postfixNet": -3 } ] },
    "providers": [ { "provider": "SQLite.Classic", "files": 41 }, ... ],
    "inherited": { "files": 175, "samples": [ "..." ] },
    "addedTests": { "universe": 68,
                    "tests": [ { "test": "Tests.Linq.X.Y", "providers": 63,
                                 "missing": [ "ClickHouse.Driver", "..." ] } ] },
    "decimalFacets": { "checked": 4210, "violationCount": 0,
                       "violations": [ { "file": "...", "facet": "Decimal(32, 3)",
                                         "reason": "precision 32 > DB2 max 31" } ] },
    "statementParity": { "groups": 610, "deviatingCount": 2,
                         "deviating": [ { "test": "Tests.Linq.X.Y(False)", "mode": 3, "providers": 41,
                                          "deviating": [ { "provider": "DB2", "count": 4 } ] } ] },
    "renames": {
      "mismatches": 0,
      "mismatchSamples": [ { "file": "...", "old": "...", "new": "..." } ],
      "map": [ { "from": "ValueStr", "to": "param_1", "hits": 3150,
                 "providers": 40, "tests": [ "..." ] } ]
    }
  }

`aliases` ({ aliasOnlyFiles, otherFiles, otherSamples }) answers "is this drift only column
aliases?", which `renames` cannot: an alias has no identifier prefix, so every alias rename is a
mismatch there. A modified file is alias-only when both sides of its change-block read the same
with identifiers collapsed and `as <alias>` dropped; `otherFiles` = 0 means the delta renames
columns and changes nothing else.

`wrapper` ({ function, pairs, wrapperOnlyPairs, otherPairs, otherSamples }) answers "does this
delta only add or remove a wrapping call?", which `permutation` and `renames` cannot: a wrap
rewrites every line it touches. `pairs` counts the line pairs of symmetric change-blocks, and
`otherPairs` the ones that still differ once the wrapper is stripped. Those carry a real change,
such as a literal written at another precision inside the wrap. (#6116: 653 of 659 pairs were
wrap-only, and the 6 left were the review's defect.)

`strip` ({ pattern, stripOnlyFiles, otherFiles, otherSamples }) answers "is this drift only the
text the pattern matches?" for a change no other field normalises. A modified file is strip-only
when its removed and added lines read the same, in order, once the pattern is deleted from both;
`otherFiles` lists the rest. (#6257: `\$` showed that 1445 of 1446 YDB files only lost the
parameter sigil, and the one left was the PR's change.)

`parens` ({ parenOnlyFiles, otherFiles, openRemoved, openAdded, otherSamples }) answers "does
this delta only add or drop parentheses?", which `permutation` and `renames` cannot: a dropped
pair rewrites the line. A modified file is paren-only when its two sides are the same multiset
of lines once `(`, `)` and whitespace are removed. `openRemoved` / `openAdded` count the `(` on
each side of those files, so the direction shows. Paren-only is not harmless by itself — moving
a pair can change what an operator binds — so read a sample per shape before calling it inert.
(#6146: all 261 modified files dropped the pair around a `||` chain under a comparison.)

`staleKeys` ({ ref, sha, status, files, tests }) lists added tests whose fixture class or method no
longer exists in `Tests/` at -SourceRef. The default ref is fetched first unless -NoFetch: with
-NoFetch, compare `sha` with the PR head, since a stale local ref flags every newer test. A baselines branch only gains files across CI runs, so
a test renamed, moved or deleted after an earlier run keeps its old baselines there. Those are
stale keys, an action item. `status: ref_missing` means -SourceRef did not resolve, so nothing
was checked. A method name that still occurs anywhere under `Tests/` is not flagged, so an empty
list is a bound, not proof. (#6146: 16 `Issue5984Tests` files from before the tests moved.)

`uncaptured` ({ ref, status, methods, tests: [ { method, file } ] }) lists the `public void` / `Task`
methods the PR adds under `Tests/` (the diff from `merge-base(origin/master, -SourceRef)` to
-SourceRef) whose name has no baseline file anywhere in the branch tree and did not exist before
the PR. `addedTests` cannot show these: it only sees tests with at least one added file. Each entry
is a lead: a test that should record SQL but switched capture off (a `UseTracing` callback that
does not forward to `DataConnection.DefaultOnTraceConnection`, a `DisableBaseline` scope), a test
that throws everywhere, or a public helper that is not a test. `methods` counts the added public
methods checked. (#6285: `ParentReadsOnlyTheKey` had no baseline on any provider while its six
sibling tests had 62-66 each.)

`modified` ({ providers, tests }) is the provider and test histogram over the *modified* files
only; `providers` above counts added and modified together, so a delta dominated by new tests
hides which providers' existing SQL moved. Test name = file name up to the first `(`.

`since` (only with -SinceCommit; { commit, status, counts, tests }) is the round delta: what the
latest CI run(s) changed on the branch after that commit, grouped per status and test with the
providers that changed. `status: commit_missing` means the sha did not resolve in the clone.
(#6157 round 3: hand-rolled twice; the round delta was 4 tests added and one Access test
returning to master's SQL.)

`renames.mismatches` counts changed line-pairs that still differ after
identifier normalisation — i.e. real SQL changes. A non-zero value means the
delta is NOT name-only, and `mismatchSamples` shows the first few.

`permutation` answers the question a reorder-dominated delta actually turns on:
`pureFiles` is the count whose two sides are the same multiset of lines (a pure
reorder — no column added, dropped, retyped or rewritten), and `impure[]` lists
the rest with the lines unique to each side. Note a pure reorder scores as
thousands of `renames.mismatches`, so the two fields answer different questions
and a high mismatch count is not evidence of a content change on its own.

`inherited` counts delta paths that are byte-identical to current `$BaseRef`.
These are paths in the three-dot name-status but absent from a two-dot
name-only diff. Their content came from another PR's baselines merged into
baselines master after this branch was cut, so they are not this PR's work.
Subtract them before attributing the delta. A zero does NOT rule out lag on
the PR-branch side (see review-pr step 8).

`parentInherited` (only with -ParentPr; { parent, status, files, samples, own }) covers the
same lag one level up. For a PR stacked on another, the branch also carries the parent's
whole baselines delta. These are the delta paths, not already `inherited`, that are
byte-identical between `baselines/pr_<parent>` and this branch. `own` holds the A/M/D counts
left once both sets are subtracted. The per-file scans (lines, permutation, signal, casts,
renames, aliases, wrapper, decimalFacets, statementParity) skip these paths too. `counts`,
`providers` and `addedTests` still cover the whole delta. (#6194: 32,977 delta files,
32,229 inherited, 394 from #6186, 354 its own, matching a hand-rolled set difference on the
same refs.) `status: branch_missing` means the parent's
branch was not found, so nothing was subtracted.

`addedTests` covers every test that has at least one *added* file; the test
name is the file name up to the first `(`. For each test it lists the
providers that have no baseline for it anywhere in the branch tree, so a
pre-existing baseline counts as coverage. The reference set is the
`universe`: every provider that has at least one added file. Most of the time
a missing provider means the test threw or was excluded there, so compare it
with the test's `[ThrowsFor*]` / `[DataSources]` attributes. A provider whose
whole leg failed adds no files at all, so it is absent from the universe as
well. Cross-check the universe against the CI matrix. Only tests missing at
least one provider are listed.

`decimalFacets` checks every decimal type written on an added line — `Decimal(p, s)`,
DB2's `Decimal(value, p, s)`, YDB's `Decimal('value', p, s)`, ClickHouse's
`toDecimalNN(value, s)` — against the provider's maximum precision (from its folder
name) and for scale above precision. Zero violations bounds a "no facet exceeds a
provider's limit" claim over the whole delta, not a sample.

`statementParity` groups the added `.sql` files of one test case across providers
(the file name without its provider argument) and counts the commands each logs: the
blank-line-separated chunks holding a statement keyword at column 0. A provider off the
case's most common count took another path (a split batch, an emulation, an extra round
trip) or stopped part-way: read it.
`deviating` lists at most 25 cases; `deviatingCount` is the total.

Note: comparisons are Ordinal throughout. A case-only rename (`@Usage` ->
`@usage`) is a real rename and PowerShell's default case-insensitive `-ne`
would silently drop it — see `.claude/docs/script-authoring.md` → Gotchas.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][int] $Pr,
    [string]   $Clone,
    [string]   $BaseRef            = 'origin/master',
    [int]      $ParentPr,
    [string]   $Signal            = '^\s*DECLARE\s',
    [string]   $IdentifierPrefixes = '@:?$',
    [string]   $StripWrapper,
    [string]   $StripRegex,
    [string]   $SourceRepo,
    [string]   $SourceRef,
    [string]   $SinceCommit,
    [switch]   $NoFetch,
    [int]      $MaxRenameTests     = 40,
    [int]      $MaxImpureFiles     = 25,
    [int]      $MaxAddedTests      = 60,
    [string]   $OutFile
)

. "$PSScriptRoot/_shared.ps1"
$global:ScriptBaseName = 'baselines-pr-scan'

$Clone = Resolve-BaselinesClone -Path $Clone
if (-not (Test-Path -LiteralPath $Clone)) {
    Exit-WithError -Message "baselines clone not found at '$Clone'" `
        -NextAction "clone https://github.com/linq2db/linq2db.baselines.git to '$Clone', or pass -Clone <path>"
}

$branch    = "baselines/pr_$Pr"
$remoteRef = "origin/$branch"

function Git {
    param([string[]]$GitArgs, [switch]$AllowFail)
    # Invoke-Process returns { ok, stdout, stderr, code, error } — lowercase.
    $r = Invoke-Process -FilePath 'git' -ArgumentList (@('-C', $Clone) + $GitArgs)
    if ($r.code -ne 0 -and -not $AllowFail) {
        Exit-WithError -Message "git $($GitArgs -join ' ') failed: $($r.stderr.Trim())"
    }
    return $r
}

if (-not $NoFetch) { [void](Git -GitArgs @('fetch', 'origin', $branch) -AllowFail) }

$verify = Git -GitArgs @('rev-parse', '--verify', '--quiet', $remoteRef) -AllowFail
if ($verify.code -ne 0 -or -not $verify.stdout.Trim()) {
    Write-JsonOutput -InputObject ([ordered]@{ status = 'branch_missing'; branch = $branch }) -OutFile $OutFile -Summary ([ordered]@{ status = 'branch_missing' })
    exit 0
}

$tip = (Git -GitArgs @('log', '-1', '--format=%H%x1f%cI%x1f%s', $remoteRef)).stdout.Trim() -split "`u{001f}"
$range = "$BaseRef...$remoteRef"

# ---- name-status -----------------------------------------------------------
$counts     = @{ added = 0; modified = 0; deleted = 0 }
$providers  = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
$deltaPaths = [System.Collections.Generic.List[string]]::new()
# test name -> providers that have an added baseline for it
$addedByTest   = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$addedUniverse = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
$addedPaths    = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
$deltaStatus   = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
$modifiedByProvider = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
$modifiedByTest     = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)

foreach ($line in ((Git -GitArgs @('diff', '--name-status', $range)).stdout -split "`n")) {
    if (-not $line.Trim()) { continue }
    $parts = $line.TrimEnd("`r") -split "`t"
    $path  = $parts[-1]
    $p     = ($path -split '/')[0]
    switch ($parts[0].Substring(0, 1)) {
        'A' {
            $counts.added++
            $test = (($path -split '/')[-1] -replace '\(.*$', '')
            if (-not $addedByTest.ContainsKey($test)) {
                $addedByTest[$test] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            }
            [void]$addedByTest[$test].Add($p)
            [void]$addedUniverse.Add($p)
            [void]$addedPaths.Add($path)
        }
        'D' { $counts.deleted++ }
        'M' {
            $counts.modified++
            $mt = (($path -split '/')[-1] -replace '\(.*$', '')
            if (-not $modifiedByProvider.ContainsKey($p))  { $modifiedByProvider[$p] = 0 }
            if (-not $modifiedByTest.ContainsKey($mt))     { $modifiedByTest[$mt]     = 0 }
            $modifiedByProvider[$p]++
            $modifiedByTest[$mt]++
        }
    }
    $deltaPaths.Add($path)
    $deltaStatus[$path] = $parts[0].Substring(0, 1)
    if (-not $providers.ContainsKey($p)) { $providers[$p] = 0 }
    $providers[$p]++
}

# ---- inherited: delta paths byte-identical to current $BaseRef ---------------
# A two-dot diff is used here only as a filter over paths, never as the diff to read.
$twoDot = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
foreach ($l in ((Git -GitArgs @('diff', '--name-only', $BaseRef, $remoteRef)).stdout -split "`n")) {
    if ($l.Trim()) { [void]$twoDot.Add($l.TrimEnd("`r")) }
}
$inherited = @($deltaPaths | Where-Object { -not $twoDot.Contains($_) })

# ---- parentInherited: delta paths byte-identical to the parent PR's branch --
$parentInherited = $null
$parentExcluded  = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
if ($ParentPr) {
    $parentRef = "origin/baselines/pr_$ParentPr"
    if (-not $NoFetch) { [void](Git -GitArgs @('fetch', 'origin', "+refs/heads/baselines/pr_${ParentPr}:refs/remotes/$parentRef") -AllowFail) }

    $pv = Git -GitArgs @('rev-parse', '--verify', '--quiet', $parentRef) -AllowFail
    if ($pv.code -ne 0 -or -not $pv.stdout.Trim()) {
        $parentInherited = [ordered]@{ parent = $ParentPr; status = 'branch_missing' }
    } else {
        $vsParent = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($l in ((Git -GitArgs @('diff', '--name-only', $parentRef, $remoteRef)).stdout -split "`n")) {
            if ($l.Trim()) { [void]$vsParent.Add($l.TrimEnd("`r")) }
        }

        $own = [ordered]@{ added = 0; modified = 0; deleted = 0 }
        foreach ($path in $deltaPaths) {
            if (-not $twoDot.Contains($path)) { continue }
            if (-not $vsParent.Contains($path)) { [void]$parentExcluded.Add($path); continue }
            switch ($deltaStatus[$path]) { 'A' { $own.added++ } 'M' { $own.modified++ } 'D' { $own.deleted++ } }
        }

        $parentInherited = [ordered]@{
            parent  = $ParentPr
            status  = 'ok'
            files   = $parentExcluded.Count
            samples = @($parentExcluded | Select-Object -First 25)
            own     = $own
        }
    }
}

# A test can gain a baseline on only some providers because it already had one elsewhere, e.g. a
# provider exclusion was just dropped. Count every baseline the test has anywhere in the branch tree,
# not only the added ones, so that case doesn't read as dozens of missing providers.
if ($addedByTest.Count -gt 0) {
    foreach ($l in ((Git -GitArgs @('ls-tree', '-r', '--name-only', $remoteRef)).stdout -split "`n")) {
        if (-not $l.Trim()) { continue }
        $l    = $l.TrimEnd("`r")
        $test = (($l -split '/')[-1] -replace '\(.*$', '')
        if ($addedByTest.ContainsKey($test)) { [void]$addedByTest[$test].Add(($l -split '/')[0]) }
    }
}

$addedTests = @()
foreach ($t in ($addedByTest.Keys | Sort-Object)) {
    $have    = $addedByTest[$t]
    $missing = @($addedUniverse | Where-Object { -not $have.Contains($_) } | Sort-Object)
    if ($missing.Count -eq 0) { continue }
    $addedTests += [pscustomobject]@{ test = $t; providers = $have.Count; missing = $missing }
}

# ---- staleKeys: added tests whose class or method is gone at the PR head -----
if (-not $SourceRepo) { $SourceRepo = (Resolve-Path -LiteralPath "$PSScriptRoot/../..").Path }
if (-not $SourceRef)  { $SourceRef  = "origin/pr/$Pr" }

function SrcGit([string[]]$GitArgs) { Invoke-Process -FilePath 'git' -ArgumentList (@('-C', $SourceRepo) + $GitArgs) }

$staleKeys = [ordered]@{ ref = $SourceRef; sha = $null; status = 'ok'; files = 0; tests = @() }
if ($addedByTest.Count -gt 0) {
    # A local PR ref left from an earlier review flags every test added since as stale (#6197: 266 false positives).
    if (-not $NoFetch -and -not $PSBoundParameters.ContainsKey('SourceRef')) {
        [void](SrcGit @('fetch', 'origin', "+refs/pull/${Pr}/head:refs/remotes/origin/pr/$Pr"))
    }
    $rv = SrcGit @('rev-parse', '--verify', '--quiet', $SourceRef)
    if ($rv.code -ne 0 -or -not $rv.stdout.Trim()) {
        $staleKeys.status = 'ref_missing'
    } else {
        $staleKeys.sha = $rv.stdout.Trim()
        $classes = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        $cg = SrcGit @('grep', '-h', '-o', '-E', '\bclass\s+[A-Za-z_][A-Za-z0-9_]*', $SourceRef, '--', 'Tests')
        foreach ($m in [regex]::Matches($cg.stdout, 'class\s+([A-Za-z_][A-Za-z0-9_]*)')) { [void]$classes.Add($m.Groups[1].Value) }

        # test name -> (class, method); NUnit spells a nested fixture `Outer+Inner`
        $parsed = @{}
        foreach ($t in $addedByTest.Keys) {
            $seg = $t -split '\.'
            if ($seg.Count -lt 2) { continue }
            $parsed[$t] = @{ class = ($seg[-2] -split '\+')[-1]; method = $seg[-1] }
        }

        # Method names are checked only for tests whose class survives, in batches to stay under the command-line limit.
        $methods = @($parsed.Values | Where-Object { $classes.Contains($_.class) } | ForEach-Object { $_.method } | Sort-Object -Unique)
        $foundMethods = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        for ($b = 0; $b -lt $methods.Count; $b += 200) {
            $batch = $methods[$b..([Math]::Min($b + 199, $methods.Count - 1))]
            $gargs = @('grep', '-h', '-o', '-w', '-F')
            foreach ($mn in $batch) { $gargs += @('-e', $mn) }
            $mg = SrcGit ($gargs + @($SourceRef, '--', 'Tests'))
            foreach ($l in ($mg.stdout -split "`n")) { if ($l.Trim()) { [void]$foundMethods.Add($l.Trim()) } }
        }

        $fileCount = @{}
        foreach ($path in $addedPaths) {
            $t = (($path -split '/')[-1] -replace '\(.*$', '')
            if (-not $fileCount.ContainsKey($t)) { $fileCount[$t] = 0 }
            $fileCount[$t]++
        }

        $stale = @()
        foreach ($t in ($parsed.Keys | Sort-Object)) {
            $p = $parsed[$t]
            $why = if (-not $classes.Contains($p.class)) { 'class missing' } elseif (-not $foundMethods.Contains($p.method)) { 'method missing' }
            if ($why) { $stale += [pscustomobject]@{ test = $t; reason = $why; files = $fileCount[$t] } }
        }
        $staleKeys.files = [int](($stale | Measure-Object -Property files -Sum).Sum)
        $staleKeys.tests = @($stale | Select-Object -First $MaxAddedTests)
    }
}

# ---- uncaptured: methods the PR adds under Tests/ with no baseline anywhere -----
# `addedTests` only sees tests with at least one added file, so a test that never writes a baseline
# (a non-forwarding UseTracing callback, DisableBaseline, a test that never reaches SQL) is invisible to it.
$uncaptured = [ordered]@{ ref = $SourceRef; status = 'ok'; methods = 0; tests = @() }
$ur = SrcGit @('rev-parse', '--verify', '--quiet', $SourceRef)
$ub = SrcGit @('merge-base', 'origin/master', $SourceRef)
if ($ur.code -ne 0 -or -not $ur.stdout.Trim() -or $ub.code -ne 0 -or -not $ub.stdout.Trim()) {
    $uncaptured.status = 'ref_missing'
} else {
    $srcDiff = (SrcGit @('diff', '-U0', $ub.stdout.Trim(), $ur.stdout.Trim(), '--', 'Tests/*.cs')).stdout
    $methRe  = [regex]::new('^\+\s*public\s+(?:async\s+)?(?:void|Task|ValueTask)(?:<[^>]+>)?\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(')
    $added   = [ordered]@{}
    $curFile = $null
    foreach ($l in ($srcDiff -split "`n")) {
        if ($l.StartsWith('+++ b/')) { $curFile = $l.Substring(6).TrimEnd("`r"); continue }
        $mm = $methRe.Match($l)
        if ($mm.Success -and -not $added.Contains($mm.Groups[1].Value)) { $added[$mm.Groups[1].Value] = $curFile }
    }
    $uncaptured.methods = $added.Count
    if ($added.Count -gt 0) {
        $captured = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($l in ((Git -GitArgs @('ls-tree', '-r', '--name-only', $remoteRef)).stdout -split "`n")) {
            if (-not $l.Trim()) { continue }
            [void]$captured.Add(((($l.TrimEnd("`r") -split '/')[-1] -replace '\(.*$', '') -split '\.')[-1])
        }
        # A method name that existed before the PR (an overload, a renamed sibling) is not new.
        $baseNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        $names = @($added.Keys | Where-Object { -not $captured.Contains($_) })
        for ($b = 0; $b -lt $names.Count; $b += 200) {
            $gargs = @('grep', '-h', '-o', '-w', '-F')
            foreach ($mn in $names[$b..([Math]::Min($b + 199, $names.Count - 1))]) { $gargs += @('-e', $mn) }
            $bg = SrcGit ($gargs + @($ub.stdout.Trim(), '--', 'Tests'))
            foreach ($l in ($bg.stdout -split "`n")) { if ($l.Trim()) { [void]$baseNames.Add($l.Trim()) } }
        }
        $uncaptured.tests = @($names | Where-Object { -not $baseNames.Contains($_) } |
            ForEach-Object { [pscustomobject]@{ method = $_; file = $added[$_] } } | Select-Object -First $MaxAddedTests)
    }
}

# ---- per-file line / signal / rename analysis over the -U0 diff ------------
# --text: a baseline holding control characters is otherwise diffed as binary and scans as empty (#5913: MergeTests.TestMergeTypes on ClickHouse).
$diff = (Git -GitArgs @('diff', '--text', '-U0', $range)).stdout

$signalRe = [regex]::new($Signal)
$normRe   = [regex]::new("(?<=[$([regex]::Escape($IdentifierPrefixes))])[A-Za-z_][A-Za-z0-9_]*")

# Casts are spelled two ways, and a sweep that knows only one under-reports without saying so:
# most providers write CAST(x AS T), while PostgreSQL and DuckDB write x::T. Counted apart so a
# "no cast lost" claim is checked against the dialect the provider actually emits - matching only
# CAST( on a PostgreSQL-heavy diff returns a confident, specific, wrong answer.
$castPrefixRe  = [regex]::new('CAST\s*\(', 'IgnoreCase')
$castPostfixRe = [regex]::new('::\w+')

$stats           = [System.Collections.Generic.List[object]]::new()
$renameMap       = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$mismatchCount   = 0
$mismatchSamples = [System.Collections.Generic.List[object]]::new()
$impure          = [System.Collections.Generic.List[object]]::new()
$pureCount       = 0

# A column reorder and a column rewrite are indistinguishable in every count above: both give a
# net-zero line delta and a symmetric change-block, and `renames.mismatches` reports a reorder as
# thousands of mismatches because the normalised line pairs genuinely differ. Comparing the two
# sides as *multisets* is the only check that answers "did any line's content actually change",
# which is the question a reorder-dominated delta turns on.
$trailingCommaRe = [regex]::new(',\s*$')

# Decimal facets on added lines, checked against what each provider accepts. A reviewer comparing 2000+ added files
# across providers by hand wrote ~30 throwaway scripts for this and the statement count below (#5959 round 8).
# Forms: `Decimal(p, s)` / `NUMERIC(p,s)` / `x::decimal(p, s)`, DB2 `Decimal(value, p, s)`, YDB `Decimal('value', p, s)`.
$decimalFacetRe = [regex]::new("(?i)\b(?:decimal|numeric|number|dec)\s*\(\s*(?:(?:'[^']*'|-?[\d.]+)\s*,\s*)?(\d+)\s*,\s*(\d+)\s*\)")
# ClickHouse names the family, so only the scale is written: `toDecimal64('value', s)`.
$chDecimalRe    = [regex]::new("toDecimal(32|64|128|256)\s*\(\s*(?:'[^']*'|[^,()]+)\s*,\s*(\d+)\s*\)")
$chFamilyMax    = @{ '32' = 9; '64' = 18; '128' = 38; '256' = 76 }

# Largest decimal precision a provider accepts; 0 = not checked (precision < scale is still flagged).
function Get-DecimalMax([string]$Provider) {
    switch -Regex ($Provider) {
        '^DB2'                              { return 31 }
        '^Informix'                         { return 32 }
        '^YDB'                              { return 35 }
        '^Firebird\.(2\.5|3)$'              { return 18 }
        '^Firebird'                         { return 38 }
        '^(MySql|MySqlConnector|MariaDB)'   { return 65 }
        '^PostgreSQL'                       { return 1000 }
        '^Access'                           { return 28 }
        '^(SqlServer|Sybase|Oracle|SapHana|DuckDB|SqlCe)' { return 38 }
        default                             { return 0 }
    }
}

# A baseline separates the commands it logs with blank lines. A chunk holding a statement keyword at column 0 is one
# command: `WITH … SELECT` is one chunk, and YDB's `$CTE_1 = SELECT …;` prologue chunk holds none, so neither double-counts.
$statementRe     = [regex]::new('^(?:SELECT|INSERT|UPDATE|DELETE|MERGE|WITH|CREATE|DROP|TRUNCATE|UPSERT|REPLACE|ALTER)\b')
$facetChecked    = 0
$facetViolations = [System.Collections.Generic.List[object]]::new()
$statementCounts = [System.Collections.Generic.List[object]]::new()

# Column aliases have no identifier prefix, so `renames` scores every alias rename as a mismatch (#6091: 6421 of them,
# all name-only). A file is alias-only when its two sides read the same once every identifier is collapsed to one token
# and every `as <alias>` is dropped. Compared over the whole change-block, not per line, so an alias that re-wraps a line
# still counts. Kept verbatim, because they are not names a query chose: an all-uppercase keyword, a function name (a word
# before `(`), the type after an uppercase `AS` (CAST), `DECLARE` / `SET` parameter lines and `--` comments - collapsing
# those hid a parameter retype (#5640: `NVarChar` -> `Text`). linq2db writes an alias with a lowercase `as`.
$aliasClauseRe   = [regex]::new('\bas\s+(\[[^\]]*\]|"[^"]*"|`[^`]*`|[A-Za-z_][A-Za-z0-9_]*)')
$aliasTokenRe    = [regex]::new('\[[^\]]*\]|"[^"]*"|`[^`]*`|''[^'']*''[A-Za-z]?|[A-Za-z_][A-Za-z0-9_]*|[0-9][0-9.]*|\S')
$aliasVerbatimRe = [regex]::new('^\s*(DECLARE|SET)\b')
$aliasOnlyCount  = 0
$aliasOther      = [System.Collections.Generic.List[object]]::new()

function Get-AliasShape([System.Collections.Generic.List[string]]$Lines) {
    $tokens = [System.Collections.Generic.List[string]]::new()
    foreach ($line in $Lines) {
        if ($script:aliasVerbatimRe.IsMatch($line)) { $tokens.Add($line.Trim()); continue }

        $code = $line; $comment = $null
        $at = $line.IndexOf('--')
        if ($at -ge 0) { $code = $line.Substring(0, $at); $comment = $line.Substring($at).Trim() }

        $code    = $script:aliasClauseRe.Replace($code, '')
        $found = $script:aliasTokenRe.Matches($code)
        for ($i = 0; $i -lt $found.Count; $i++) {
            $t    = $found[$i].Value
            $next = if ($i + 1 -lt $found.Count) { $found[$i + 1].Value } else { '' }
            $prev = if ($i -gt 0) { $found[$i - 1].Value } else { '' }
            if ($t -eq ',') { continue }
            if ($t -cmatch '^[A-Z][A-Z_]+$' -or $next -eq '(' -or $prev -ceq 'AS') { $tokens.Add($t) }
            elseif ($t -match '^(\[|"|`|[A-Za-z_])') { $tokens.Add('X') }
            else { $tokens.Add($t) }
        }
        if ($comment) { $tokens.Add($comment) }
    }
    return ($tokens -join ' ')
}

$parenStripRe     = [regex]::new('[()\s]')
$parenOnlyCount   = 0
$parenOpenAdded   = 0
$parenOpenRemoved = 0
$parenOther       = [System.Collections.Generic.List[string]]::new()

$wrapperPairs   = 0
$wrapperOther   = 0
$wrapperSamples = [System.Collections.Generic.List[object]]::new()

$stripRe        = if ($StripRegex) { [regex]::new($StripRegex) } else { $null }
$stripOnlyCount = 0
$stripOther     = [System.Collections.Generic.List[string]]::new()

# Replaces each `<fn>(inner, last)` with `inner`, innermost call first, so a nested wrap collapses too. A call with no
# top-level comma is kept, under a placeholder name so the loop terminates. Quotes are honoured: a comma or parenthesis
# inside a string literal does not count.
function Remove-Wrapper([string]$Text, [string]$Fn) {
    $open = "$Fn("; $hold = "`u{0001}("
    while ($true) {
        $i = $Text.LastIndexOf($open, [System.StringComparison]::Ordinal)
        if ($i -lt 0) { break }
        $start = $i + $open.Length
        $depth = 1; $inStr = $false; $j = $start; $lastComma = -1
        while ($j -lt $Text.Length -and $depth -gt 0) {
            $c = $Text[$j]
            if ($inStr) { if ($c -eq "'") { $inStr = $false } }
            elseif ($c -eq "'") { $inStr = $true }
            elseif ($c -eq '(') { $depth++ }
            elseif ($c -eq ')') { $depth-- }
            elseif ($c -eq ',' -and $depth -eq 1) { $lastComma = $j }
            $j++
        }
        if ($depth -ne 0 -or $lastComma -lt 0) {
            $Text = $Text.Substring(0, $i) + $hold + $Text.Substring($start)
            continue
        }
        $Text = $Text.Substring(0, $i) + $Text.Substring($start, $lastComma - $start).Trim() + $Text.Substring($j)
    }
    return $Text.Replace($hold, $open)
}

$curFile = $null
$add = [System.Collections.Generic.List[string]]::new()
$del = [System.Collections.Generic.List[string]]::new()

function Flush-File {
    param([string]$File, $Added, $Removed)
    if (-not $File) { return }

    $fileProvider = ($File -split '/')[0]
    $maxPrecision = Get-DecimalMax $fileProvider
    foreach ($l in $Added) {
        foreach ($m in $script:decimalFacetRe.Matches($l)) {
            $script:facetChecked++
            $fp = [int]$m.Groups[1].Value; $fs = [int]$m.Groups[2].Value
            $why = if ($maxPrecision -gt 0 -and $fp -gt $maxPrecision) { "precision $fp > $fileProvider max $maxPrecision" }
                   elseif ($fs -gt $fp)                                { "scale $fs > precision $fp" }
            if ($why) { $script:facetViolations.Add([pscustomobject]@{ file = $File; facet = $m.Value; reason = $why }) }
        }
        foreach ($m in $script:chDecimalRe.Matches($l)) {
            $script:facetChecked++
            $cap = $script:chFamilyMax[$m.Groups[1].Value]
            if ([int]$m.Groups[2].Value -gt $cap) {
                $script:facetViolations.Add([pscustomobject]@{ file = $File; facet = $m.Value; reason = "scale $($m.Groups[2].Value) > Decimal$($m.Groups[1].Value) max $cap" })
            }
        }
    }

    if ($script:addedPaths.Contains($File) -and $File.EndsWith('.sql')) {
        $fileName = ($File -split '/')[-1] -replace '\.sql$', ''
        # The test key drops the provider, the first argument in the file name, so every provider's file of one case groups.
        $key = if ($fileName -match '^([^(]+)\(([^,)]*)(.*)\)$') { "$($Matches[1])($($Matches[3].TrimStart(',')))" } else { $fileName }
        $count = 0; $chunkHasStatement = $false
        foreach ($l in @($Added) + '') {
            if (-not $l.Trim()) { if ($chunkHasStatement) { $count++ }; $chunkHasStatement = $false }
            elseif ($script:statementRe.IsMatch($l)) { $chunkHasStatement = $true }
        }
        $script:statementCounts.Add([pscustomobject]@{ key = $key; provider = $fileProvider; count = $count })
    }

    $sigAdd = 0; $sigDel = 0
    foreach ($l in $Added)   { if ($signalRe.IsMatch($l)) { $sigAdd++ } }
    foreach ($l in $Removed) { if ($signalRe.IsMatch($l)) { $sigDel++ } }

    $preAdd = 0; $preDel = 0; $postAdd = 0; $postDel = 0
    foreach ($l in $Added)   { $preAdd += $castPrefixRe.Matches($l).Count; $postAdd += $castPostfixRe.Matches($l).Count }
    foreach ($l in $Removed) { $preDel += $castPrefixRe.Matches($l).Count; $postDel += $castPostfixRe.Matches($l).Count }

    # Trailing commas are stripped before comparing: a column moving to or from the last position
    # in a SELECT list gains or loses one without its content changing.
    $normA  = @($Added   | ForEach-Object { $script:trailingCommaRe.Replace($_.Trim(), '') } | Sort-Object)
    $normD  = @($Removed | ForEach-Object { $script:trailingCommaRe.Replace($_.Trim(), '') } | Sort-Object)
    $isPerm = [string]::Equals(($normA -join "`n"), ($normD -join "`n"), [System.StringComparison]::Ordinal)

    if ($isPerm) {
        $script:pureCount++
    }
    elseif ($script:impure.Count -lt $script:MaxImpureFiles) {
        $script:impure.Add([pscustomobject]@{
            file        = $File
            onlyAdded   = @($normA | Where-Object { $normD -notcontains $_ })
            onlyRemoved = @($normD | Where-Object { $normA -notcontains $_ })
        })
    }

    if ($Added.Count -gt 0 -and $Removed.Count -gt 0) {
        $shapeA = Get-AliasShape $Added
        $shapeD = Get-AliasShape $Removed
        if ([string]::Equals($shapeA, $shapeD, [System.StringComparison]::Ordinal)) { $script:aliasOnlyCount++ }
        else { $script:aliasOther.Add($File) }

        $parA = @($Added   | ForEach-Object { $script:parenStripRe.Replace($_, '') } | Sort-Object)
        $parD = @($Removed | ForEach-Object { $script:parenStripRe.Replace($_, '') } | Sort-Object)
        if ([string]::Equals(($parA -join "`n"), ($parD -join "`n"), [System.StringComparison]::Ordinal)) {
            $script:parenOnlyCount++
            foreach ($l in $Added)   { $script:parenOpenAdded   += ([regex]::Matches($l, '\(')).Count }
            foreach ($l in $Removed) { $script:parenOpenRemoved += ([regex]::Matches($l, '\(')).Count }
        }
        else { $script:parenOther.Add($File) }
    }

    if ($script:stripRe -and -not $script:addedPaths.Contains($File)) {
        $sA = ($Added   | ForEach-Object { $script:stripRe.Replace($_, '') }) -join "`n"
        $sD = ($Removed | ForEach-Object { $script:stripRe.Replace($_, '') }) -join "`n"
        if ([string]::Equals($sA, $sD, [System.StringComparison]::Ordinal)) { $script:stripOnlyCount++ }
        else { $script:stripOther.Add($File) }
    }

    $script:stats.Add([pscustomobject]@{
        file = $File; add = $Added.Count; del = $Removed.Count
        sigAdd = $sigAdd; sigDel = $sigDel
        castPreAdd = $preAdd; castPreDel = $preDel; castPostAdd = $postAdd; castPostDel = $postDel
        isPermutation = $isPerm
    })

    # Rename extraction only makes sense on a symmetric change-block.
    if ($Added.Count -ne $Removed.Count) { return }

    $provider = ($File -split '/')[0]
    $test     = (($File -split '/')[-1] -replace '\(.*$', '')

    for ($i = 0; $i -lt $Added.Count; $i++) {
        $a = $Added[$i]; $d = $Removed[$i]
        if ($script:StripWrapper) {
            $script:wrapperPairs++
            if (-not [string]::Equals((Remove-Wrapper $a $script:StripWrapper), (Remove-Wrapper $d $script:StripWrapper), [System.StringComparison]::Ordinal)) {
                $script:wrapperOther++
                if ($script:wrapperSamples.Count -lt 25) {
                    $script:wrapperSamples.Add([pscustomobject]@{ file = $File; old = $d; new = $a })
                }
            }
        }
        if ([string]::Equals($script:normRe.Replace($a, 'X'), $script:normRe.Replace($d, 'X'), [System.StringComparison]::Ordinal)) {
            $am = $script:normRe.Matches($a); $dm = $script:normRe.Matches($d)
            if ($am.Count -ne $dm.Count) { continue }
            for ($k = 0; $k -lt $am.Count; $k++) {
                # Ordinal on purpose: a case-only rename is a real rename.
                if ([string]::Equals($dm[$k].Value, $am[$k].Value, [System.StringComparison]::Ordinal)) { continue }
                $key = "$($dm[$k].Value)`u{001f}$($am[$k].Value)"
                if (-not $script:renameMap.ContainsKey($key)) {
                    $script:renameMap[$key] = [pscustomobject]@{
                        from  = $dm[$k].Value
                        to    = $am[$k].Value
                        hits  = 0
                        provs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
                        tests = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
                    }
                }
                $e = $script:renameMap[$key]
                $e.hits++
                [void]$e.provs.Add($provider)
                [void]$e.tests.Add($test)
            }
        }
        else {
            $script:mismatchCount++
            if ($script:mismatchSamples.Count -lt 25) {
                $script:mismatchSamples.Add([pscustomobject]@{ file = $File; old = $d; new = $a })
            }
        }
    }
}

foreach ($line in ($diff -split "`n")) {
    $line = $line.TrimEnd("`r")
    if ($line.StartsWith('diff --git ')) {
        Flush-File -File $curFile -Added $add -Removed $del
        $curFile = ($line -split ' b/', 2)[-1]
        if ($parentExcluded.Contains($curFile)) { $curFile = $null }
        $add = [System.Collections.Generic.List[string]]::new()
        $del = [System.Collections.Generic.List[string]]::new()
        continue
    }
    if (-not $curFile) { continue }
    if ($line.StartsWith('+++') -or $line.StartsWith('---') -or
        $line.StartsWith('@@')  -or $line.StartsWith('index ')) { continue }
    if     ($line.StartsWith('+')) { $add.Add($line.Substring(1)) }
    elseif ($line.StartsWith('-')) { $del.Add($line.Substring(1)) }
}
Flush-File -File $curFile -Added $add -Removed $del

# ---- assemble --------------------------------------------------------------
$netPositive = @(); $netNegative = @(); $netZero = 0
foreach ($s in $stats) {
    if     ($s.add -gt $s.del) { $netPositive += [pscustomobject]@{ file = $s.file; add = $s.add; del = $s.del } }
    elseif ($s.add -lt $s.del) { $netNegative += [pscustomobject]@{ file = $s.file; add = $s.add; del = $s.del } }
    else                       { $netZero++ }
}

$sigFiles = @()
foreach ($s in $stats) {
    if ($s.sigAdd -ne $s.sigDel) {
        $sigFiles += [pscustomobject]@{ file = $s.file; added = $s.sigAdd; removed = $s.sigDel }
    }
}

$castLosses = @()
foreach ($s in $stats) {
    $preNet  = $s.castPreAdd  - $s.castPreDel
    $postNet = $s.castPostAdd - $s.castPostDel
    if ($preNet -lt 0 -or $postNet -lt 0) {
        $castLosses += [pscustomobject]@{ file = $s.file; prefixNet = $preNet; postfixNet = $postNet }
    }
}

$renames = @()
foreach ($e in ($renameMap.Values | Sort-Object -Property hits -Descending)) {
    $renames += [pscustomobject]@{
        from      = $e.from
        to        = $e.to
        hits      = $e.hits
        providers = $e.provs.Count
        tests     = @($e.tests | Sort-Object | Select-Object -First $MaxRenameTests)
    }
}

# A provider whose added file for a test case has a different statement count from the case's most common one
# either took another code path (an extra round trip, a split batch, an emulation) or failed part-way.
$parityGroups = 0
$parity       = @()
foreach ($g in ($statementCounts | Group-Object key)) {
    if ($g.Count -lt 2) { continue }
    $parityGroups++
    $mode = ($g.Group | Group-Object count | Sort-Object Count -Descending | Select-Object -First 1).Name
    $off  = @($g.Group | Where-Object { [string]$_.count -ne $mode } | ForEach-Object { [pscustomobject]@{ provider = $_.provider; count = $_.count } })
    if ($off.Count -gt 0) { $parity += [pscustomobject]@{ test = $g.Name; mode = [int]$mode; providers = $g.Count; deviating = $off } }
}

$providerList = @()
foreach ($k in ($providers.Keys | Sort-Object { -$providers[$_] }, { $_ })) {
    $providerList += [pscustomobject]@{ provider = $k; files = $providers[$k] }
}

$modified = [ordered]@{
    providers = @($modifiedByProvider.Keys | Sort-Object { -$modifiedByProvider[$_] }, { $_ } | ForEach-Object { [pscustomobject]@{ provider = $_; files = $modifiedByProvider[$_] } })
    tests     = @($modifiedByTest.Keys     | Sort-Object { -$modifiedByTest[$_] },     { $_ } | ForEach-Object { [pscustomobject]@{ test = $_; files = $modifiedByTest[$_] } })
}

$since = $null
if ($SinceCommit) {
    $sv = Git -GitArgs @('rev-parse', '--verify', '--quiet', "$SinceCommit^{commit}") -AllowFail
    if ($sv.code -ne 0 -or -not $sv.stdout.Trim()) {
        $since = [ordered]@{ commit = $SinceCommit; status = 'commit_missing' }
    } else {
        $sinceCounts = @{ A = 0; M = 0; D = 0 }
        $sinceGroups = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
        foreach ($l in ((Git -GitArgs @('diff', '--name-status', $SinceCommit, $remoteRef)).stdout -split "`n")) {
            if (-not $l.Trim()) { continue }
            $sp = $l.TrimEnd("`r") -split "`t"
            $st = $sp[0].Substring(0, 1)
            if ($sinceCounts.ContainsKey($st)) { $sinceCounts[$st]++ }
            $key = "$st`t" + (($sp[-1] -split '/')[-1] -replace '\(.*$', '')
            if (-not $sinceGroups.ContainsKey($key)) {
                $sinceGroups[$key] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            }
            [void]$sinceGroups[$key].Add(($sp[-1] -split '/')[0])
        }
        $since = [ordered]@{
            commit = $SinceCommit
            status = 'ok'
            counts = [ordered]@{ added = $sinceCounts.A; modified = $sinceCounts.M; deleted = $sinceCounts.D }
            tests  = @($sinceGroups.Keys | Sort-Object | ForEach-Object {
                $kp = $_ -split "`t"
                [pscustomobject]@{ status = $kp[0]; test = $kp[1]; providers = $sinceGroups[$_].Count; providerList = @($sinceGroups[$_] | Sort-Object) }
            } | Select-Object -First $MaxAddedTests)
        }
    }
}

$result = [ordered]@{
    status    = 'ok'
    branch    = $branch
    range     = $range
    branchTip = [ordered]@{ sha = $tip[0]; dateIso = $tip[1]; subject = $tip[2] }
    counts    = [ordered]@{ added = $counts.added; modified = $counts.modified; deleted = $counts.deleted }
    lines     = [ordered]@{
        added            = ($stats | Measure-Object -Property add -Sum).Sum
        removed          = ($stats | Measure-Object -Property del -Sum).Sum
        netZeroFiles     = $netZero
        netPositiveFiles = $netPositive.Count
        netNegativeFiles = $netNegative.Count
    }
    netPositive = $netPositive
    netNegative = $netNegative
    permutation = [ordered]@{
        pureFiles   = $pureCount
        impureFiles = ($stats.Count - $pureCount)
        impure      = $impure
    }
    signal      = [ordered]@{
        pattern        = $Signal
        added          = ($stats | Measure-Object -Property sigAdd -Sum).Sum
        removed        = ($stats | Measure-Object -Property sigDel -Sum).Sum
        filesWithDelta = $sigFiles
    }
    casts     = [ordered]@{
        prefix  = [ordered]@{
            added   = ($stats | Measure-Object -Property castPreAdd  -Sum).Sum
            removed = ($stats | Measure-Object -Property castPreDel  -Sum).Sum
        }
        postfix = [ordered]@{
            added   = ($stats | Measure-Object -Property castPostAdd -Sum).Sum
            removed = ($stats | Measure-Object -Property castPostDel -Sum).Sum
        }
        perFileLosses = $castLosses
    }
    providers = $providerList
    modified  = $modified
    since     = $since
    inherited = [ordered]@{
        files   = $inherited.Count
        samples = @($inherited | Select-Object -First 25)
    }
    parentInherited = $parentInherited
    addedTests = [ordered]@{
        universe = $addedUniverse.Count
        tests    = @($addedTests | Select-Object -First $MaxAddedTests)
    }
    decimalFacets = [ordered]@{
        checked        = $facetChecked
        violationCount = $facetViolations.Count
        violations     = @($facetViolations | Select-Object -First 25)
    }
    statementParity = [ordered]@{
        groups         = $parityGroups
        deviatingCount = $parity.Count
        deviating      = @($parity | Sort-Object { -$_.deviating.Count } | Select-Object -First 25)
    }
    renames   = [ordered]@{
        mismatches      = $mismatchCount
        mismatchSamples = @($mismatchSamples)
        map             = $renames
    }
    aliases   = [ordered]@{
        aliasOnlyFiles = $aliasOnlyCount
        otherFiles     = $aliasOther.Count
        otherSamples   = @($aliasOther | Select-Object -First 25)
    }
    parens    = [ordered]@{
        parenOnlyFiles = $parenOnlyCount
        otherFiles     = $parenOther.Count
        openRemoved    = $parenOpenRemoved
        openAdded      = $parenOpenAdded
        otherSamples   = @($parenOther | Select-Object -First 25)
    }
    staleKeys = $staleKeys
    uncaptured = $uncaptured
    wrapper   = if ($StripWrapper) {
        [ordered]@{
            function         = $StripWrapper
            pairs            = $wrapperPairs
            wrapperOnlyPairs = $wrapperPairs - $wrapperOther
            otherPairs       = $wrapperOther
            otherSamples     = @($wrapperSamples)
        }
    } else { $null }
    strip     = if ($StripRegex) {
        [ordered]@{
            pattern        = $StripRegex
            stripOnlyFiles = $stripOnlyCount
            otherFiles     = $stripOther.Count
            otherSamples   = @($stripOther | Select-Object -First 25)
        }
    } else { $null }
}

Write-JsonOutput -InputObject $result -Depth 6 -OutFile $OutFile -Summary ([ordered]@{
    status    = 'ok'
    counts    = $result.counts
    inherited = $inherited.Count
    parentInherited = if ($parentInherited) { [ordered]@{ files = $parentInherited.files; own = $parentInherited.own } } else { $null }
    staleKeys = [ordered]@{ status = $staleKeys.status; files = $staleKeys.files }
    uncaptured = [ordered]@{ status = $uncaptured.status; tests = @($uncaptured.tests).Count }
})
