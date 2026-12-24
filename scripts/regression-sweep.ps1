<#
The mechanical steps of a regression-test sweep: regression tests for open bug issues that have none
(skill `regression-sweep`).

Why this script exists
----------------------
PR #6587 (2026-12, 218 issues) ran each of these steps as a scratch script, several of them many times:
listing the candidates, cutting triage and write batches so that no two writers share a file, building
the run filter, flattening per-provider runs into one verdict per test and context, bundling a file's
tests with their results for the gating pass, and finally applying the labels, milestones and closes
after the merge. Rewritten by hand each round, the run filter and the label pass each went wrong once
(a test missed from the filter; eight closed milestones reported as applied).

Actions
-------
Every action reads and writes under -Dir (the sweep's scratch folder, `.build/.agents/regression-sweep-<slug>/`).

  candidates            Open issues typed Bug or untyped without `status: has-tests` -> candidates.json (with
                        createdAt) and candidates-meta.json (snapshotAt); every test-file reference to one of them
                        (URL, `ActiveIssue(<n>`, `Issue<n>`, `#<n>`) -> existing.json. -RepoRoot: the tree to scan.
                        -Baseline <earlier candidates.json>: also list the candidates it lacks (`new`), for the
                        re-check before review. Use a fresh -Dir for that run: it overwrites candidates.json.
  triage-batches        A candidate with an `[ActiveIssue(<n>)]` or a `Description = ".../issues/<n>"` goes to
                        covered.json; the rest to triage/in-NN.json, -BatchSize per file.
  merge-triage          triage/out-*.json + covered.json -> manifest.json, with class counts. A re-run keeps the
                        class of every row already in the manifest (listed under `classKept` where triage differs)
                        and its reviewNote / extraFiles / pendingPr fields.
  open-pr-overlap       For each `testable` row with an open linked PR: does that PR's diff already add a test
                        citing the issue? A row whose PR does becomes class `pending-pr` (with `pendingPr`) in
                        manifest.json; openpr-overlap.json keeps the detail. A PR that adds a test without citing the
                        issue is listed under `uncitedTest`, and a diff that cannot be read under `diffFailed`; both
                        rows are left alone.
  write-batches         `testable` rows -> write/wBB-C.json. All rows of one target file land in one chunk, so
                        parallel writers never share a file; Tests/Linq first, other projects last.
  filter                written/<Batch>-*.json (+ -Extra "Fixture.Test,...") -> filter-<Batch>.txt, the MTP
                        filter with CreateDatabase first. `duplicateNames`: one method name written in two files of
                        the batch; results are keyed by method name, so rename one before running.
  results               run-<Batch>-<wave>.json (worktree-test.ps1 -PerProvider -OutFile output; -Wave "a,b" picks
                        waves, default all) -> results-<Batch>.json and .txt: one line per test and context,
                        `failed` (from the uncapped failedTests, message when captured), `known-issue` with the
                        issue a holding gate names (read from each provider's log), or `passed-or-absent`.
  gate-inputs           One bundle per target file: gate/<Batch>-<path>.json = { file, rows, written, results }, named
                        from the file's path under Tests/. -Relink "<n>|<Fixture>|<Test>|<file>,..." adds tests the
                        batch did not write. The gating agent writes its answer to gate/<Batch>-<path>.out.json.
  attribution-candidates  For -Issues "<n>,...": merged PRs cross-referenced from each issue, and master commits
                        whose message names #<n> -> attribution-candidates.json. Read failures are reported per issue.
  ci-cases              ci-test-verdicts.json (-Verdicts) + leg logs (-GhLogs, -AzLogs) -> ci-cases/<Test>.md:
                        every case that is not a holding gate (failure, signature-mismatch, gate-too-wide,
                        gate-collision, host-failure), each with the failure text of its own argument case. A case
                        whose arguments contain `)` is not found (ci-test-verdicts cuts its args there): its
                        `actual` is shown instead. Text from another leg's log is marked as such.
  plan                  After the merge: derive the GitHub writes from the merged tree and write plan.json.
  apply                 Execute plan.json against the issues' current state, then re-read every planned issue.
  verify                Re-read every planned issue against plan.json, writing nothing.

plan / apply / verify take -ManifestFile (JSON; every list is optional):

  { "commit": "<squash sha>", "sweepPr": 6587,
    "fixed": [ { "number": 4708, "milestone": "6.4.0", "pr": "#5647",          // or "how": "<what was measured>"
                 "test": "<method>" } ],                                       // test: only when the test does not cite the issue
    "held": [ 5963 ],                // no write, whatever else the row is
    "extraRows": [ 6593 ],           // in scope though not in manifest.json (issues filed after the snapshot)
    "assertionPinned": [ 5925 ],     // existing tests that pin the buggy result: their CI pass is the record
    "recordWaived": [ 6404 ],        // gated rows the user accepted without a CI record
    "verdictsFiles": [ "<ci-test-verdicts.json>" ], "logDirs": [ "<raw log dir>" ] }

Rows (`plan`): `held` wins over everything. A `fixed` entry whose issue still has a gate the commit adds is
`fixed-but-gated` (no write; a row with any gated test is gated, never fixed). One already closed as a duplicate or not
planned is `fixed-closed-otherwise` (no write). An `[ActiveIssue(<n>)]` the commit adds is
a gated row (`relink` when the manifest says so), labelled only with a CI record (a holding gate naming `issues/<n>`
in a verdicts file or raw log) or a `recordWaived` entry. A manifest `has-existing-test` row needs the same record.
Writes: `status: has-tests` added and `status: needs-tests` removed on every labelled row; an open fixed row also gets
its milestone, a comment naming the fix and the sweep PR, and is closed; a closed fixed row gets its milestone and
labels only. The test named in a comment is the one the commit added, falling back to any test citing the issue.

`apply` is safe to re-run: it reads each issue first and skips every effect already present, a comment included (same
body by the same user). Order per issue: labels, milestone, comment, close. An issue planned to close that someone
else closed since `plan` (closed, without our comment) gets neither milestone nor comment and is listed under
`closedSincePlan`. A fixed row with no test name gets no action. After exit 4, re-run `plan`, show the user what is
left, then `apply`.

Usage (PowerShell tool):

    .claude\scripts\regression-sweep.ps1 -Action candidates -Dir .build/.agents/regression-sweep-2027-01
    .claude\scripts\regression-sweep.ps1 -Action filter -Dir <dir> -Batch w03 -Extra "MathFunctionTests.Floor"
    .claude\scripts\regression-sweep.ps1 -Action plan -Dir <dir> -ManifestFile <dir>/after-merge.json

Output (stdout, JSON): a summary per action; `plan` / `apply` / `verify` list what needs a look.
Exit codes: 0 = done, 4 = `apply` / `verify` found a planned effect missing, 1 = error.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('candidates', 'triage-batches', 'merge-triage', 'open-pr-overlap', 'write-batches', 'filter', 'results',
                 'gate-inputs', 'attribution-candidates', 'ci-cases', 'plan', 'apply', 'verify')]
    [string]$Action,
    [Parameter(Mandatory)][string]$Dir,
    [string]$RepoRoot,
    [string]$Repo = 'linq2db/linq2db',
    [string]$Baseline,
    [int]$BatchSize = 20,
    [int]$ChunkSize = 5,
    [int]$ChunksPerBatch = 5,
    [string]$Batch,
    [string]$ResultsBatch,
    [string]$Wave,
    [string]$Extra,
    [string]$Relink,
    [string]$Issues,
    [string]$Verdicts,
    [string]$GhLogs,
    [string]$AzLogs,
    [int]$CaseLines = 14,
    [string]$ManifestFile
)

$global:ScriptBaseName = 'regression-sweep'
. "$PSScriptRoot/_shared.ps1"

# Locals never reuse a parameter's name: names are case-insensitive, and a typed parameter coerces what is stored.
$owner, $repoName = $Repo.Split('/')
if (-not $RepoRoot) { $RepoRoot = (Resolve-Path "$PSScriptRoot/../..").Path }
New-Item -ItemType Directory -Force $Dir | Out-Null

function Split-List([string]$Value) {
    if (-not $Value) { return @() }
    return @($Value.Split(',', [StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}
function Read-Json([string]$Path) {
    if (-not (Test-Path $Path)) { Exit-WithError "missing $Path" -NextAction 'run the action that writes it first' }
    return , (Get-Content $Path -Raw | ConvertFrom-Json)
}
function Write-JsonFile($Object, [string]$Path) {
    ConvertTo-Json -InputObject $Object -Depth 10 | Set-Content $Path -Encoding utf8
}
function Get-NonNull($Value) { return @($Value | Where-Object { $null -ne $_ }) }

# Issue state by number. A number that is a PR or a discussion comes back NOT_FOUND inside an otherwise valid answer,
# and gh exits 1 for it: keep the data, report the misses.
function Get-IssueStates([int[]]$Numbers) {
    $result = @{}
    for ($i = 0; $i -lt $Numbers.Count; $i += 50) {
        $chunk  = $Numbers[$i..([Math]::Min($i + 49, $Numbers.Count - 1))]
        $fields = ($chunk | ForEach-Object { "i${_}: issue(number: $_) { number state stateReason title milestone { title } labels(first: 40) { nodes { name } } }" }) -join ' '
        $q = Invoke-GhRead -ArgumentList @('api', 'graphql', '-f', "query=query { repository(owner: `"$owner`", name: `"$repoName`") { $fields } }")
        $data = $null
        try { $data = $q.stdout | ConvertFrom-Json -Depth 20 } catch { }
        if (-not $data -or -not $data.data) { Exit-WithError "graphql failed: $($q.error)" }
        foreach ($err in @($data.errors)) {
            if ($err -and $err.type -ne 'NOT_FOUND') { Exit-WithError "graphql error: $($err.message)" }
        }
        foreach ($p in $data.data.repository.PSObject.Properties) {
            $v = $p.Value
            if (-not $v) { continue }
            $result[[int]$v.number] = [pscustomobject]@{
                number = [int]$v.number; state = $v.state; stateReason = $v.stateReason; title = $v.title
                milestone = $v.milestone.title; labels = @($v.labels.nodes.name)
            }
        }
    }
    return $result
}

switch ($Action) {

'candidates' {
    $query = 'query($endCursor:String){repository(owner:"' + $owner + '",name:"' + $repoName + '"){issues(states:OPEN,first:100,after:$endCursor){pageInfo{hasNextPage endCursor} nodes{number title createdAt issueType{name} labels(first:30){nodes{name}}}}}}'
    $snapshotAt = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    $r = Invoke-GhRead -ArgumentList @('api', 'graphql', '--paginate', '-f', "query=$query", '--jq', '.data.repository.issues.nodes[] | {number, title, createdAt, type: (.issueType.name // "none"), labels: [.labels.nodes[].name]}')
    if (-not $r.ok) { Exit-WithError "graphql failed: $($r.error)" }
    $all = @($r.stdout -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json })

    $candidates = @($all | Where-Object { $_.type -in 'Bug', 'none' -and $_.labels -notcontains 'status: has-tests' } | Sort-Object number)
    Write-JsonFile $candidates (Join-Path $Dir 'candidates.json')
    Write-JsonFile ([ordered]@{ snapshotAt = $snapshotAt; repoRoot = $RepoRoot }) (Join-Path $Dir 'candidates-meta.json')
    $set = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($c in $candidates) { [void]$set.Add([int]$c.number) }

    $patterns = @(
        @{ kind = 'url';         rx = [regex]'linq2db/linq2db/(?:issues|pull|discussions)/(\d{2,5})' }
        @{ kind = 'activeIssue'; rx = [regex]'ActiveIssue\(\s*(\d{2,5})' }
        @{ kind = 'identifier';  rx = [regex]'(?i)Issue_?(\d{3,5})(?!\d)' }
        @{ kind = 'hash';        rx = [regex]'#(\d{3,5})(?!\d)' }
    )
    $hits = @{}
    $testFiles = Get-ChildItem -Path (Join-Path $RepoRoot 'Tests') -Recurse -File -Include *.cs, *.fs, *.vb |
        Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' }
    foreach ($f in $testFiles) {
        $rel = [System.IO.Path]::GetRelativePath($RepoRoot, $f.FullName) -replace '\\', '/'
        $n = 0
        foreach ($line in [System.IO.File]::ReadLines($f.FullName)) {
            $n++
            foreach ($p in $patterns) {
                foreach ($m in $p.rx.Matches($line)) {
                    $num = [int]$m.Groups[1].Value
                    if (-not $set.Contains($num)) { continue }
                    if (-not $hits.ContainsKey($num)) { $hits[$num] = [System.Collections.Generic.List[object]]::new() }
                    $hits[$num].Add([pscustomobject]@{ file = $rel; line = $n; kind = $p.kind; text = $line.Trim() })
                }
            }
        }
    }
    $existing = [ordered]@{}
    foreach ($k in ($hits.Keys | Sort-Object)) { $existing["$k"] = $hits[$k] }
    Write-JsonFile $existing (Join-Path $Dir 'existing.json')

    $newSince = @()
    if ($Baseline) {
        $old = [System.Collections.Generic.HashSet[int]]::new()
        foreach ($b in (Read-Json $Baseline)) { [void]$old.Add([int]$b.number) }
        $newSince = @($candidates | Where-Object { -not $old.Contains([int]$_.number) } | ForEach-Object { [ordered]@{ number = $_.number; createdAt = $_.createdAt; title = $_.title } })
    }

    Write-JsonOutput ([ordered]@{
        snapshotAt = $snapshotAt
        candidates = $candidates.Count
        bug        = @($candidates | Where-Object type -eq 'Bug').Count
        untyped    = @($candidates | Where-Object type -eq 'none').Count
        referenced = $hits.Count
        strong     = @($hits.Keys | Where-Object { $hits[$_] | Where-Object kind -in 'url', 'activeIssue', 'identifier' }).Count
        new        = $newSince
    })
}

'triage-batches' {
    $candidates = Read-Json (Join-Path $Dir 'candidates.json')
    $existing   = Get-Content (Join-Path $Dir 'existing.json') -Raw | ConvertFrom-Json -AsHashtable
    $covered  = [ordered]@{}
    $toTriage = [System.Collections.Generic.List[object]]::new()
    foreach ($c in $candidates) {
        $h = $existing["$($c.number)"]
        $strong = @($h | Where-Object { $_.kind -eq 'activeIssue' -or ($_.kind -eq 'url' -and $_.text -match 'Description\s*=') })
        if ($strong.Count) { $covered["$($c.number)"] = @($strong | Select-Object file, line, text); continue }
        $toTriage.Add([pscustomobject]@{ number = $c.number; title = $c.title; type = $c.type; labels = @($c.labels); existingRefs = @($h | Select-Object file, line, kind, text) })
    }
    Write-JsonFile $covered (Join-Path $Dir 'covered.json')
    New-Item -ItemType Directory -Force (Join-Path $Dir 'triage') | Out-Null
    $i = 0
    for ($s = 0; $s -lt $toTriage.Count; $s += $BatchSize) {
        $i++
        Write-JsonFile @($toTriage[$s..([Math]::Min($s + $BatchSize, $toTriage.Count) - 1)]) (Join-Path $Dir ('triage/in-{0:d2}.json' -f $i))
    }
    Write-JsonOutput ([ordered]@{ covered = $covered.Count; toTriage = $toTriage.Count; batches = $i })
}

'merge-triage' {
    foreach ($need in 'triage', 'covered.json') {
        if (-not (Test-Path (Join-Path $Dir $need))) { Exit-WithError "missing $need in $Dir" -NextAction 'run -Action triage-batches, then the triage agents' }
    }
    $rows = [System.Collections.Generic.List[object]]::new()
    $inputs = @{}
    foreach ($in in Get-ChildItem (Join-Path $Dir 'triage') -Filter 'in-*.json') {
        foreach ($r in (Get-Content $in -Raw | ConvertFrom-Json)) { $inputs[[int]$r.number] = $in.Name }
    }
    $broken = @()
    foreach ($f in Get-ChildItem (Join-Path $Dir 'triage') -Filter 'out-*.json' | Sort-Object Name) {
        try { $data = Get-Content $f -Raw | ConvertFrom-Json } catch { $broken += $f.Name; continue }
        foreach ($r in $data) { $r | Add-Member -NotePropertyName batch -NotePropertyValue $f.Name -Force; $rows.Add($r) }
    }
    $covered = Get-Content (Join-Path $Dir 'covered.json') -Raw | ConvertFrom-Json -AsHashtable
    foreach ($k in $covered.Keys) {
        $rows.Add([pscustomobject]@{ number = [int]$k; class = 'has-existing-test'; reason = 'strong reference (ActiveIssue / Description URL)'
                                     existingTest = ($covered[$k] | ForEach-Object { "$($_.file):$($_.line)" }) -join '; '; batch = 'covered' })
    }
    $seen = @{}; $dupes = @()
    foreach ($r in $rows) { if ($seen.ContainsKey([int]$r.number)) { $dupes += [int]$r.number } else { $seen[[int]$r.number] = $true } }
    $sorted = @($rows | Sort-Object { [int]$_.number })
    # A re-run (after fixing one broken out-NN.json) keeps what was set after triage: the class of every row already
    # in the manifest (hand review reclassifies between triage classes too) and the hand-set fields.
    $manifestPath = Join-Path $Dir 'manifest.json'
    $carried = 0; $classKept = @()
    if (Test-Path $manifestPath) {
        $old = @{}
        foreach ($o in (Get-Content $manifestPath -Raw | ConvertFrom-Json)) { $old[[int]$o.number] = $o }
        foreach ($r in $sorted) {
            $o = $old[[int]$r.number]
            if (-not $o) { continue }
            $kept = $false
            if ($o.class -and $o.class -ne $r.class) {
                $classKept += [ordered]@{ number = [int]$r.number; kept = $o.class; triage = $r.class }
                $r.class = $o.class; $kept = $true
            }
            foreach ($field in 'reviewNote', 'extraFiles', 'pendingPr') {
                if ($null -ne $o.$field) { $r | Add-Member -NotePropertyName $field -NotePropertyValue $o.$field -Force; $kept = $true }
            }
            if ($kept) { $carried++ }
        }
    }
    Write-JsonFile $sorted $manifestPath
    $classes = [ordered]@{}
    foreach ($g in ($sorted | Group-Object class | Sort-Object Count -Descending)) { $classes[$g.Name] = $g.Count }
    $testable = @($sorted | Where-Object class -eq 'testable')
    Write-JsonOutput ([ordered]@{
        rows = $sorted.Count; classes = $classes; duplicates = $dupes; brokenOutputs = $broken; carriedOver = $carried; classKept = $classKept
        missing = @($inputs.Keys | Where-Object { -not $seen.ContainsKey($_) } | Sort-Object)
        testableWithOpenPr = @($testable | Where-Object { $_.linkedPrs | Where-Object { "$($_.state)" -match 'OPEN' } }).Count
        testablePossiblyFixed = @($testable | Where-Object possiblyFixed).Count
    })
}

'open-pr-overlap' {
    $manifestPath = Join-Path $Dir 'manifest.json'
    $manifest = Read-Json $manifestPath
    # `pending-pr` rows are re-checked too, so a re-run keeps their detail in openpr-overlap.json.
    $rows = @($manifest | Where-Object { $_.class -in 'testable', 'pending-pr' -and ($_.linkedPrs | Where-Object { "$($_.state)" -match 'OPEN' }) })
    $diffs = @{}; $diffFailed = @()
    $out = foreach ($r in $rows) {
        $n = [int]$r.number
        $prs = @($r.linkedPrs | Where-Object { "$($_.state)" -match 'OPEN' } | ForEach-Object { [int]$_.number } | Sort-Object -Unique)
        $uncited = @()
        $withTest = foreach ($p in $prs) {
            if (-not $diffs.ContainsKey($p)) {
                $d = Invoke-GhRead -ArgumentList @('pr', 'diff', "$p", '--repo', $Repo, '--patch')
                $diffs[$p] = if ($d.ok) { $d.stdout } else { $diffFailed += $p; $null }
            }
            if ($null -eq $diffs[$p]) { continue }
            $inTest = $false; $cites = $false; $addsTest = $false
            foreach ($line in $diffs[$p] -split "`n") {
                if ($line -like 'diff --git*') { $inTest = $line -match ' b/Tests/'; continue }
                if (-not $inTest -or -not $line.StartsWith('+')) { continue }
                if ($line -match "(issues/$n\b|ActiveIssue\(\s*$n\b|#$n\b)") { $cites = $true; break }
                if ($line -match '^\+\s*\[(.*\W)?Test(Case|CaseSource)?\b') { $addsTest = $true }
            }
            if ($cites) { $p } elseif ($addsTest) { $uncited += $p }
        }
        [pscustomobject]@{ number = $n; openPrs = $prs; prWithTest = @($withTest); prWithUncitedTest = @($uncited) }
    }
    Write-JsonFile @($out) (Join-Path $Dir 'openpr-overlap.json')

    $marked = @()
    foreach ($o in @($out | Where-Object { $_.prWithTest.Count })) {
        $row = $manifest | Where-Object { [int]$_.number -eq $o.number } | Select-Object -First 1
        $row.class = 'pending-pr'
        $row | Add-Member -NotePropertyName pendingPr -NotePropertyValue @($o.prWithTest) -Force
        $marked += [ordered]@{ number = $o.number; prs = $o.prWithTest }
    }
    if ($marked.Count) { Write-JsonFile @($manifest) $manifestPath }

    $testable = @($manifest | Where-Object class -eq 'testable' | ForEach-Object { [int]$_.number })
    $uncitedTest = @($out | Where-Object { $_.prWithUncitedTest.Count -and $_.number -in $testable } |
        ForEach-Object { [ordered]@{ number = $_.number; prs = $_.prWithUncitedTest } })
    Write-JsonOutput ([ordered]@{
        openPrRows = @($out).Count; markedPendingPr = $marked; uncitedTest = $uncitedTest
        diffFailed = @($diffFailed | Sort-Object -Unique)
    })
}

'write-batches' {
    $manifest = Read-Json (Join-Path $Dir 'manifest.json')
    $rows = @($manifest | Where-Object class -eq 'testable')
    foreach ($r in $rows) { $r.targetFile = (("$($r.targetFile)") -replace '\\', '/') -replace ' .*', '' }
    $groups = @($rows | Group-Object targetFile | Sort-Object @{ e = { $_.Name -notlike 'Tests/Linq/*' } }, @{ e = { $_.Count }; Descending = $true })
    function Pack($gs) {
        $chunks = [System.Collections.Generic.List[object]]::new()
        $cur = [System.Collections.Generic.List[object]]::new()
        foreach ($g in $gs) {
            if ($cur.Count -gt 0 -and $cur.Count + $g.Count -gt $ChunkSize) { $chunks.Add(@($cur)); $cur = [System.Collections.Generic.List[object]]::new() }
            foreach ($r in $g.Group) { $cur.Add($r) }
        }
        if ($cur.Count) { $chunks.Add(@($cur)) }
        return , $chunks
    }
    $linqChunks  = Pack @($groups | Where-Object { $_.Name -like 'Tests/Linq/*' })
    $otherChunks = Pack @($groups | Where-Object { $_.Name -notlike 'Tests/Linq/*' })
    $wdir = Join-Path $Dir 'write'
    New-Item -ItemType Directory -Force $wdir | Out-Null
    $stale = @(Get-ChildItem $wdir -Filter 'w*.json')
    if ($stale.Count) { Exit-WithError "$wdir already holds $($stale.Count) chunk files" -NextAction 'move them aside; a re-cut must not mix with written chunks' }
    $b = 0; $made = @()
    for ($i = 0; $i -lt $linqChunks.Count; $i += $ChunksPerBatch) {
        $b++; $c = 0
        foreach ($chunk in $linqChunks[$i..([Math]::Min($i + $ChunksPerBatch, $linqChunks.Count) - 1)]) {
            $c++; $p = Join-Path $wdir ('w{0:d2}-{1}.json' -f $b, $c); Write-JsonFile @($chunk) $p
            $made += [ordered]@{ chunk = [System.IO.Path]::GetFileNameWithoutExtension($p); rows = @($chunk).Count; files = @(@($chunk).targetFile | Sort-Object -Unique) }
        }
    }
    if ($otherChunks.Count) {
        $b++; $c = 0
        foreach ($chunk in $otherChunks) {
            $c++; $p = Join-Path $wdir ('w{0:d2}-{1}.json' -f $b, $c); Write-JsonFile @($chunk) $p
            $made += [ordered]@{ chunk = [System.IO.Path]::GetFileNameWithoutExtension($p); rows = @($chunk).Count; files = @(@($chunk).targetFile | Sort-Object -Unique) }
        }
    }
    Write-JsonOutput ([ordered]@{ rows = $rows.Count; batches = $b; chunks = $made })
}

'filter' {
    if (-not $Batch) { Exit-WithError '-Batch is required' }
    $written = @()
    foreach ($f in Get-ChildItem (Join-Path $Dir 'written') -Filter "$Batch-*.json") {
        $written += @((Get-Content $f -Raw | ConvertFrom-Json) | Where-Object { $_.status -eq 'written' -and $_.fixture -and $_.test })
    }
    $names = @($written | ForEach-Object { "$($_.fixture).$($_.test)" }) + @(Split-List $Extra)
    $unique = @($names | Sort-Object -Unique)
    if (-not $unique.Count) { Exit-WithError "no written test for batch $Batch" -NextAction 'check written/<batch>-*.json' }
    $duplicateNames = @($written | Group-Object test | Where-Object { @($_.Group.file | ForEach-Object { $_ -replace '\\', '/' } | Sort-Object -Unique).Count -gt 1 } |
        ForEach-Object { [ordered]@{ test = $_.Name; files = @($_.Group.file | Sort-Object -Unique) } })
    $filterText = (@('FullyQualifiedName~CreateData.CreateDatabase') + ($unique | ForEach-Object { "FullyQualifiedName~.$_" })) -join '|'
    $path = Join-Path $Dir "filter-$Batch.txt"
    Set-Content $path $filterText -Encoding utf8 -NoNewline
    Write-JsonOutput ([ordered]@{ filter = $path; tests = $unique.Count; length = $filterText.Length; duplicateNames = $duplicateNames
                                  expectTests = @($unique | ForEach-Object { $_.Split('.')[-1] } | Sort-Object -Unique) })
}

'results' {
    if (-not $Batch) { Exit-WithError '-Batch is required' }
    $filterText = (Get-Content (Join-Path $Dir "filter-$Batch.txt") -Raw) -replace '^FullyQualifiedName~CreateData\.CreateDatabase\|', ''
    $tests  = @($filterText -split '\|' | ForEach-Object { ($_ -replace '^FullyQualifiedName~\.', '') -replace '^.*\.', '' } | Sort-Object -Unique)
    $waves  = @(Split-List $Wave)
    $runs   = @(Get-ChildItem $Dir -Filter "run-$Batch-*.json" | Where-Object { -not $waves.Count -or $waves -contains ($_.BaseName -replace "^run-$([regex]::Escape($Batch))-", '') })
    if (-not $runs.Count) { Exit-WithError "no run-$Batch-*.json in $Dir" -NextAction 'run worktree-test.ps1 -PerProvider -OutFile <dir>/run-<batch>-<wave>.json' }
    $out = [System.Collections.Generic.List[object]]::new()
    $missingLogs = @()
    foreach ($f in $runs) {
        $r = Get-Content $f -Raw | ConvertFrom-Json
        # a cancelled or running sweep: its file names the providers that have no result yet
        foreach ($name in $r.pending) { $out.Add([pscustomobject]@{ test = '*'; context = $name; outcome = 'no-run'; message = "not run yet: $($f.Name) is incomplete" }) }
        foreach ($p in $r.providers) {
            $res = $p.result
            if (-not $res.summary) { $out.Add([pscustomobject]@{ test = '*'; context = $p.provider; outcome = 'no-run'; message = "$($res.hint)" }); continue }
            # Messages per case ("<test>|<context>"): from the log, which holds every failure, else from the captured
            # `failures`, which stop at -MaxFailures.
            $messages = @{}; $texts = @{}
            $lines = @()
            if ($res.logPath -and (Test-Path $res.logPath)) { $lines = [System.IO.File]::ReadAllLines($res.logPath) } else { $missingLogs += $p.provider }
            for ($i = 0; $i -lt $lines.Length; $i++) {
                $l = $lines[$i] -replace '\x1b\[[0-9;]*m', ''
                if ($l -notmatch '^\s*failed\s+(\w+)(?:\((?:"([^"]+)")?)?') { continue }
                $key = "$($Matches[1])|$($Matches[2])"
                # The case's own arguments, so differing [Values] cases stay apart.
                $caseArgs = (($l -replace '^\s*failed\s+\w+', '') -replace '\s+\(\d[^)]*\)\s*$', '').Trim()
                $block = @()
                for ($j = $i + 1; $j -lt $lines.Length -and $block.Count -lt 6; $j++) {
                    $m = $lines[$j] -replace '\x1b\[[0-9;]*m', ''
                    if ($m -match '^\S' -or $m -match '^\s*(failed|passed|skipped)\s+\w' -or $m -match '^\s+DataConnection:') { break }
                    if ($m -match '^\s+(at |from |--- End of|\d+\)\s+at )' -or $m.Trim() -eq '') { continue }
                    $block += $m.Trim()
                }
                $text = $block -join ' / '
                if (-not $messages.ContainsKey($key)) { $messages[$key] = [System.Collections.Generic.List[string]]::new(); $texts[$key] = @{} }
                if (-not $texts[$key].ContainsKey($text)) { $texts[$key][$text] = $true; $messages[$key].Add("$caseArgs $text".Trim()) }
            }
            foreach ($x in $res.failures) {
                $xTest = $x.test -replace '\(.*$', ''
                $xCtx  = ([regex]::Match($x.test, '\("([^"]+)"')).Groups[1].Value
                $key   = "$xTest|$xCtx"
                if (-not $messages.ContainsKey($key)) {
                    $messages[$key] = [System.Collections.Generic.List[string]]::new()
                    $messages[$key].Add((($x.message | Select-Object -First 6) -join ' / '))
                }
            }
            $seen = @{}; $noContext = @{}; $caseCount = @{}
            foreach ($ft in @($res.failedTests)) {
                $t   = $ft -replace '\(.*$', ''
                $ctx = ([regex]::Match($ft, '\("([^"]+)"')).Groups[1].Value
                $caseCount["$t|$ctx"] = 1 + ($caseCount["$t|$ctx"] ?? 0)
            }
            foreach ($ft in @($res.failedTests)) {
                $t   = $ft -replace '\(.*$', ''
                $ctx = ([regex]::Match($ft, '\("([^"]+)"')).Groups[1].Value
                $key = "$t|$ctx"
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = 'failed'
                if (-not $ctx) { $noContext[$t] = $true }
                $msg = $messages[$key] ? ($messages[$key] -join ' || ') : '(no message in the log or the captured failures)'
                $out.Add([pscustomobject]@{ test = $t; context = $ctx; outcome = 'failed'; cases = $caseCount[$key]; issue = $null; message = $msg })
            }
            # A holding gate is a skipped case whose next line names the issue.
            if ($lines.Length) {
                for ($i = 0; $i -lt $lines.Length - 1; $i++) {
                    $l = $lines[$i] -replace '\x1b\[[0-9;]*m', ''
                    if ($l -notmatch '^\s*skipped\s+(\w+)(?:\((?:"([^"]+)")?)?') { continue }
                    $t = $Matches[1]; $ctx = $Matches[2]
                    $next = $lines[$i + 1] -replace '\x1b\[[0-9;]*m', ''
                    $m = [regex]::Match($next, '\[ActiveIssue\] Known issue \(https://github\.com/linq2db/linq2db/issues/(\d+)')
                    if (-not $m.Success -or $seen.ContainsKey("$t|$ctx")) { continue }
                    $seen["$t|$ctx"] = 'known-issue'
                    $out.Add([pscustomobject]@{ test = $t; context = $ctx; outcome = 'known-issue'; issue = [int]$m.Groups[1].Value; message = '' })
                }
            }
            $missing = @($res.missingTests)
            foreach ($t in $tests) {
                # A test without a provider argument has no per-provider contexts to report as passed.
                if ($missing -contains $t -or $noContext[$t]) { continue }
                foreach ($ctx in @($p.provider, "$($p.provider).LinqService")) {
                    if (-not $seen.ContainsKey("$t|$ctx")) { $out.Add([pscustomobject]@{ test = $t; context = $ctx; outcome = 'passed-or-absent'; issue = $null; message = '' }) }
                }
            }
        }
    }
    $sorted = @($out | Sort-Object test, context)
    Write-JsonFile $sorted (Join-Path $Dir "results-$Batch.json")
    $sorted | ForEach-Object {
        $m = if ($_.message) { $_.message.Substring(0, [Math]::Min(800, $_.message.Length)) } elseif ($_.issue) { "issues/$($_.issue)" } else { '' }
        $o = ($_.cases -gt 1) ? "$($_.outcome) x$($_.cases)" : $_.outcome
        '{0} | {1} | {2} | {3}' -f $_.test, $_.context, $o, $m
    } | Set-Content (Join-Path $Dir "results-$Batch.txt") -Encoding utf8
    Write-JsonOutput ([ordered]@{
        runs = @($runs.Name); records = $sorted.Count
        failed = @($sorted | Where-Object outcome -eq 'failed').Count
        knownIssue = @($sorted | Where-Object outcome -eq 'known-issue').Count
        noRun = @($sorted | Where-Object outcome -eq 'no-run' | ForEach-Object context)
        neverRan = @($tests | Where-Object { $t = $_; -not ($sorted | Where-Object { $_.test -eq $t }) })
        logsMissing = @($missingLogs | Sort-Object -Unique)
    })
}

'gate-inputs' {
    if (-not $Batch) { Exit-WithError '-Batch is required' }
    if (-not $ResultsBatch) { $ResultsBatch = $Batch }
    $manifest = Read-Json (Join-Path $Dir 'manifest.json')
    $written  = [System.Collections.Generic.List[object]]::new()
    foreach ($f in Get-ChildItem (Join-Path $Dir 'written') -Filter "$Batch-*.json") { foreach ($w in (Get-Content $f -Raw | ConvertFrom-Json)) { $written.Add($w) } }
    foreach ($r in (Split-List $Relink)) {
        $p = $r -split '\|'
        if ($p.Count -ne 4) { Exit-WithError "bad -Relink entry '$r'" -NextAction 'use "<n>|<Fixture>|<Test>|<file>"' }
        $written.Add([pscustomobject]@{ number = [int]$p[0]; status = 'written'; kind = 'relink'; fixture = $p[1]; test = $p[2]; file = $p[3]; providers = '[DataSources]'; symptom = 'see issue'; control = 'none' })
    }
    $results = Get-Content (Join-Path $Dir "results-$ResultsBatch.txt")
    $gdir = Join-Path $Dir 'gate'
    New-Item -ItemType Directory -Force $gdir | Out-Null
    $made = foreach ($g in ($written | Where-Object status -eq 'written' | Group-Object { $_.file -replace '\\', '/' })) {
        # Named from the path: two fixtures can share a file name in different folders.
        $slug    = (($g.Name -replace '^Tests/', '') -replace '\.(cs|fs|vb)$', '') -replace '[/\\]', '_'
        $tests   = @($g.Group.test | Sort-Object -Unique)
        $nums    = @($g.Group.number | ForEach-Object { [int]$_ } | Sort-Object -Unique)
        $bundle  = [ordered]@{
            file    = $g.Name
            rows    = @($manifest | Where-Object { $nums -contains [int]$_.number } | Select-Object number, title, reason, repro, shapes, resolutions, reviewNote, providers)
            written = @($g.Group)
            results = @($results | Where-Object { $tests -contains ($_ -split ' \| ')[0] })
            answer  = (Join-Path $gdir "$Batch-$slug.out.json")
        }
        $path = Join-Path $gdir "$Batch-$slug.json"
        Write-JsonFile $bundle $path
        [ordered]@{ bundle = $path; answer = $bundle.answer; tests = $tests.Count; resultLines = $bundle.results.Count }
    }
    Write-JsonOutput ([ordered]@{ bundles = @($made) })
}

'attribution-candidates' {
    $nums = @(Split-List $Issues | ForEach-Object { [int]$_ })
    if (-not $nums.Count) { Exit-WithError '-Issues is required' }
    $out = foreach ($n in $nums) {
        $errors = @()
        $x = Invoke-GhRead -ArgumentList @('api', "repos/$Repo/issues/$n/timeline", '--paginate', '--jq', '.[] | select(.event == "cross-referenced") | .source.issue | select(.pull_request.merged_at != null) | {number, title, merged: .pull_request.merged_at}')
        if (-not $x.ok) { $errors += "timeline: $($x.error)" }
        $prs = @(if ($x.ok) { $x.stdout -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json } })
        $log = Invoke-Git -WorkingDirectory $RepoRoot -ArgumentList @('log', 'origin/master', '--first-parent', '--format=%H|%cs|%s', '-E', "--grep=#$n\b")
        if (-not $log.ok) { $errors += "git log: $($log.error)" }
        $commits = @(if ($log.ok) { $log.stdout -split "`n" | Where-Object { $_ } | ForEach-Object { $p = $_ -split '\|', 3; [ordered]@{ sha = $p[0]; date = $p[1]; subject = $p[2] } } })
        [ordered]@{ number = $n; xrefPrs = $prs; commits = $commits; errors = $errors }
    }
    Write-JsonFile @($out) (Join-Path $Dir 'attribution-candidates.json')
    Write-JsonOutput ([ordered]@{ issues = @($out) })
}

'ci-cases' {
    if (-not $Verdicts -or -not ($GhLogs -or $AzLogs)) { Exit-WithError '-Verdicts and -GhLogs and/or -AzLogs are required' -NextAction 'run ci-test-verdicts.ps1 over the fetched leg logs first' }
    $cdir = Join-Path $Dir 'ci-cases'
    New-Item -ItemType Directory -Force $cdir | Out-Null
    $logFiles = @(foreach ($d in @($GhLogs, $AzLogs)) { if ($d) { Get-ChildItem $d -Filter '*.log' -File } })
    $cache = @{}
    function Get-LogLines([string]$Path) {
        if (-not $cache.ContainsKey($Path)) {
            $cache[$Path] = @([System.IO.File]::ReadLines($Path) | ForEach-Object { ($_ -replace '\x1b\[[\d;]*m', '') -replace '^\d{4}-\d\d-\d\dT[\d:.]+Z ?', '' })
        }
        return $cache[$Path]
    }
    # The block under the failed line of this case: test, provider and, for a [Values] case, its arguments.
    function Get-Block([string]$Path, [string]$TestName, [string]$Provider, [string]$CaseArgs) {
        $l = Get-LogLines $Path
        $want = ($CaseArgs -replace '\s', '') -replace '^,', ''
        # The whole argument list, anchored on its parentheses: a bare substring test matches "1" inside "2019".
        $argList = if ($Provider -and $Provider -ne '-') { "`"$Provider`"" + ($want ? ",$want" : '') } else { $want }
        $case = $argList ? "$TestName($argList)" : $TestName
        for ($i = 0; $i -lt $l.Count; $i++) {
            if ($l[$i] -notmatch ('^\s*failed ' + [regex]::Escape($TestName) + '(\(|\s|$)')) { continue }
            # Drop the trailing duration, which is parenthesised too, then compare the whole case.
            $flat = (($l[$i] -replace '\s+\(\d[^)]*\)\s*$', '') -replace '\s', '') -replace '^failed', ''
            if ($flat -ne $case) { continue }
            $end = [Math]::Min($l.Count - 1, $i + $CaseLines)
            $blk = for ($k = $i + 1; $k -le $end; $k++) { if ($l[$k] -match '^\s*(failed|passed|skipped) \w' -or $l[$k] -match '^\s+(at |\d\)\s+at )') { break }; $l[$k] }
            return ($blk -join "`n")
        }
        return $null
    }
    $v = Get-Content $Verdicts -Raw | ConvertFrom-Json
    $cases = [System.Collections.Generic.List[object]]::new()
    foreach ($r in ($v | Where-Object { $_.verdict -ne 'gate-holds' })) {
        $txt = switch ($r.verdict) {
            'gate-too-wide' { '(passed)' }
            'host-failure'  { "(host failure) $($r.actual) $($r.details)" }
            default {
                # ci-test-verdicts names a leg after its log file, minus a `tests-` prefix: match exactly.
                $legLogs = @($logFiles | Where-Object { $_.BaseName -eq $r.leg -or $_.BaseName -eq "tests-$($r.leg)" })
                $found = $null
                foreach ($lf in $legLogs) { $found = Get-Block $lf.FullName $r.test $r.provider $r.args; if ($found) { break } }
                if (-not $found) {
                    # Another leg's text for the same case is a hint, not this leg's failure: say so.
                    foreach ($lf in @($logFiles | Where-Object { $legLogs.FullName -notcontains $_.FullName })) {
                        $other = Get-Block $lf.FullName $r.test $r.provider $r.args
                        if ($other) { $found = "(not in leg $($r.leg)'s log; text from $($lf.BaseName))`n$other"; break }
                    }
                }
                $found ?? "(no failed line for this case in the logs; actual: $($r.actual))"
            }
        }
        $caseTest = ($r.verdict -eq 'host-failure') ? "host-failure.$($r.leg)" : $r.test
        $cases.Add([pscustomobject]@{ test = $caseTest; provider = $r.provider; leg = $r.leg; verdict = $r.verdict; args = $r.args; details = $r.details; text = $txt })
    }
    $index = foreach ($g in ($cases | Group-Object test | Sort-Object Name)) {
        $md = [System.Text.StringBuilder]::new()
        [void]$md.AppendLine("# $($g.Name)")
        $holds = @($v | Where-Object { $_.verdict -eq 'gate-holds' -and $_.test -eq $g.Name } | ForEach-Object provider | Sort-Object -Unique)
        [void]$md.AppendLine("`ngate-holds on CI (keep these covered): " + ($holds.Count ? ($holds -join ', ') : '(none)'))
        foreach ($vg in ($g.Group | Group-Object verdict)) {
            [void]$md.AppendLine("`n## $($vg.Name)")
            foreach ($tg in ($vg.Group | Group-Object { $_.text -replace '\d+(\.\d+)?ms', '' })) {
                $provs = ($tg.Group | ForEach-Object { if ($_.args) { "$($_.provider) [$($_.args)]" } else { $_.provider } } | Sort-Object -Unique) -join ', '
                [void]$md.AppendLine("`n- providers: $provs")
                if ($tg.Group[0].details) { [void]$md.AppendLine("- governing gate: $($tg.Group[0].details)") }
                [void]$md.AppendLine('```'); [void]$md.AppendLine($tg.Group[0].text); [void]$md.AppendLine('```')
            }
        }
        Set-Content -LiteralPath (Join-Path $cdir "$($g.Name).md") -Value $md.ToString() -Encoding utf8
        [ordered]@{ test = $g.Name; verdicts = (@($g.Group.verdict | Sort-Object -Unique) -join '+'); providers = @($g.Group.provider | Sort-Object -Unique).Count }
    }
    Write-JsonOutput ([ordered]@{ dir = $cdir; cases = $cases.Count; tests = @($index) })
}

'plan' {
    $m = Read-ManifestFromFileOrStdin -ManifestFile $ManifestFile
    if (-not $m.commit -or -not $m.sweepPr) { Exit-WithError 'manifest needs commit and sweepPr' -NextAction 'add "commit": "<squash sha>" and "sweepPr": <n>' }
    $commit = [string]$m.commit; $sweepPr = [int]$m.sweepPr
    $hasTests = 'status: has-tests'; $needsTests = 'status: needs-tests'

    $fixed = @{}
    foreach ($f in (Get-NonNull $m.fixed)) {
        if (-not $f.number -or -not $f.milestone) { Exit-WithError "fixed entry without number or milestone: $($f | ConvertTo-Json -Compress)" }
        if (-not $f.pr -and -not $f.how) { Exit-WithError "fixed #$($f.number) needs pr or how" -NextAction 'name the fix PR, or what was measured' }
        $fixed[[int]$f.number] = $f
    }
    $held      = @(Get-NonNull $m.held            | ForEach-Object { [int]$_ })
    $extraRows = @(Get-NonNull $m.extraRows       | ForEach-Object { [int]$_ })
    $waived    = @(Get-NonNull $m.recordWaived    | ForEach-Object { [int]$_ })

    $manifest = Read-Json (Join-Path $Dir 'manifest.json')
    $byNumber = @{}
    foreach ($r in $manifest) { $byNumber[[int]$r.number] = $r }

    $diff = Invoke-Git -WorkingDirectory $RepoRoot -ArgumentList @('show', '--format=', '--unified=0', $commit, '--', 'Tests')
    if (-not $diff.ok) { Exit-WithError "git show $commit failed: $($diff.error)" -NextAction 'fetch origin master first' }
    $added = @(); $addedRanges = @{}; $curFile = $null
    foreach ($line in ($diff.stdout -split "`n")) {
        if ($line.StartsWith('+++ ')) { $curFile = $line -replace '^\+\+\+ b/', ''; continue }
        if ($line -match '^@@ -\S+ \+(\d+)(?:,(\d+))? @@' -and $curFile) {
            $start = [int]$Matches[1]; $len = $Matches[2] ? [int]$Matches[2] : 1
            if ($len -gt 0) { if (-not $addedRanges.ContainsKey($curFile)) { $addedRanges[$curFile] = @() }; $addedRanges[$curFile] += , @($start, ($start + $len - 1)) }
            continue
        }
        if ($line.StartsWith('+') -and -not $line.StartsWith('+++')) { $added += $line }
    }
    $gated = @($added | ForEach-Object { [regex]::Matches($_, 'ActiveIssue\(\s*(\d+)') } | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Unique)
    $cited = @($added | ForEach-Object { [regex]::Matches($_, 'github\.com/linq2db/linq2db/issues/(\d+)') } | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Unique)

    # Test name per issue: the first method declared within 8 lines after `issues/<n>`, preferring a citation the
    # commit added over an older test that cites the same issue.
    $testName = @{}; $testIsAdded = @{}
    $grep = Invoke-Git -WorkingDirectory $RepoRoot -ArgumentList @('grep', '-n', '-E', 'github\.com/linq2db/linq2db/issues/[0-9]+', $commit, '--', 'Tests')
    # git grep exits 1 for "no match" and above 1 for an error.
    if ($grep.code -gt 1) { Exit-WithError "git grep failed: $($grep.error)" }
    $fileLines = @{}
    foreach ($g in ($grep.stdout -split "`n")) {
        if ($g -notmatch '^[^:]+:(?<path>[^:]+):(?<line>\d+):(?<text>.*)$') { continue }
        $path = $Matches.path; $lineNo = [int]$Matches.line; $text = $Matches.text
        $isAdded = $false
        if ($addedRanges.ContainsKey($path)) { foreach ($rg in $addedRanges[$path]) { if ($lineNo -ge $rg[0] -and $lineNo -le $rg[1]) { $isAdded = $true; break } } }
        foreach ($mm in [regex]::Matches($text, 'issues/(\d+)')) {
            $n = [int]$mm.Groups[1].Value
            if ($testName.ContainsKey($n) -and ($testIsAdded[$n] -or -not $isAdded)) { continue }
            if (-not $fileLines.ContainsKey($path)) { $fileLines[$path] = @((Invoke-Git -WorkingDirectory $RepoRoot -ArgumentList @('show', "${commit}:$path")).stdout -split "`n") }
            $lines = $fileLines[$path]
            for ($k = $lineNo; $k -lt [Math]::Min($lineNo + 8, $lines.Count); $k++) {
                if ($lines[$k] -match '\b(?:void|Task|let|member)\s+(?:\w+\.)?(\w+)\s*\(') { $testName[$n] = $Matches[1]; $testIsAdded[$n] = $isAdded; break }
            }
        }
    }
    foreach ($k in $fixed.Keys) {
        if (-not $fixed[$k].test) { continue }
        $testName[$k] = [string]$fixed[$k].test
        $testIsAdded[$k] = $cited -contains $k
    }

    # CI records: a holding gate naming issues/<n> followed by a non-digit.
    $record = @{}
    foreach ($vf in (Get-NonNull $m.verdictsFiles)) {
        if (-not (Test-Path $vf)) { Exit-WithError "verdicts file not found: $vf" }
        foreach ($row in (Get-Content $vf -Raw | ConvertFrom-Json)) {
            if ($row.verdict -ne 'gate-holds') { continue }
            foreach ($mm in [regex]::Matches("$($row.details) $($row.message)", 'issues/(\d+)(?!\d)')) { $record[[int]$mm.Groups[1].Value] = $true }
        }
    }
    foreach ($d in (Get-NonNull $m.logDirs)) {
        if (-not (Test-Path $d)) { Exit-WithError "log dir not found: $d" }
        foreach ($hit in (Select-String -Path (Join-Path $d '*.log') -Pattern 'Known issue \(https://github\.com/linq2db/linq2db/issues/(\d+)(?!\d)' -AllMatches)) {
            foreach ($mm in $hit.Matches) { $record[[int]$mm.Groups[1].Value] = $true }
        }
    }
    foreach ($n in (Get-NonNull $m.assertionPinned)) { $record[[int]$n] = $true }
    foreach ($n in $waived) { $record[$n] = $true }

    $existing = @($manifest | Where-Object class -eq 'has-existing-test' | ForEach-Object { [int]$_.number })
    $all      = @(($gated + $cited + $existing + [int[]]@($fixed.Keys)) | Sort-Object -Unique)
    $state    = Get-IssueStates $all

    $actions = [System.Collections.Generic.List[object]]::new()
    $rows    = [System.Collections.Generic.List[object]]::new()
    foreach ($n in $all) {
        $s = $state[$n]; $row = $byNumber[$n]
        $isGated = $gated -contains $n
        $kind = if ($held -contains $n) { 'held' }
            elseif ($fixed.ContainsKey($n)) {
                if ($isGated) { 'fixed-but-gated' }
                # Closed as a duplicate or not planned: not ours to milestone as fixed.
                elseif ($s -and $s.state -eq 'CLOSED' -and $s.stateReason -and $s.stateReason -ne 'COMPLETED') { 'fixed-closed-otherwise' }
                else { 'fixed' }
            }
            elseif ($isGated) {
                if (-not $record[$n]) { 'gated-no-record' }
                elseif ($row -and $row.class -eq 'relink') { 'relink' }
                else { 'gated' }
            }
            elseif ($existing -contains $n) { $record[$n] ? 'has-existing-test' : 'existing-no-record' }
            else { 'cited-ungated' }
        $inScope = [bool]($row -or $extraRows -contains $n)
        $rows.Add([pscustomobject]@{ number = $n; kind = $kind; state = $s.state; milestone = $s.milestone; inScope = $inScope; test = $testName[$n]; testAdded = [bool]$testIsAdded[$n]; title = $s.title })

        if (-not $s -or -not $inScope -or $kind -notin 'fixed', 'gated', 'relink', 'has-existing-test') { continue }
        if ($kind -ne 'fixed' -and $s.state -ne 'OPEN') { continue }
        # A close comment must name its test; `fixedNoTestName` asks for a `test` entry instead.
        if ($kind -eq 'fixed' -and -not $testName[$n] -and $s.state -eq 'OPEN') { continue }

        $a = [ordered]@{
            number = $n; kind = $kind
            addLabels = @(if ($s.labels -notcontains $hasTests) { $hasTests })
            removeLabels = @(if ($s.labels -contains $needsTests) { $needsTests })
            milestone = $null; comment = $null; close = $false
        }
        if ($kind -eq 'fixed') {
            $f = $fixed[$n]
            if ($s.milestone -ne $f.milestone) { $a.milestone = [string]$f.milestone }
            if ($s.state -eq 'OPEN') {
                $by   = $f.pr  ? " by $($f.pr)" : ''
                $how  = $f.how ? ": $($f.how)" : ''
                $a.comment = ($cited -contains $n -and $testIsAdded[$n]) ?
                    "Fixed in $($f.milestone)$by$how. Regression test added in #${sweepPr}: ``$($testName[$n])``." :
                    "Fixed in $($f.milestone)$by$how. Covered by the existing test ``$($testName[$n])``, attributed in #$sweepPr."
                $a.close = $true
            }
        }
        if ($a.addLabels.Count -or $a.removeLabels.Count -or $a.milestone -or $a.close) { $actions.Add([pscustomobject]$a) }
    }

    Write-JsonFile ([ordered]@{ commit = $commit; sweepPr = $sweepPr; actions = $actions; rows = $rows }) (Join-Path $Dir 'plan.json')
    $byKind = [ordered]@{}
    foreach ($g in ($rows | Group-Object kind)) { $byKind[$g.Name] = $g.Count }
    Write-JsonOutput ([ordered]@{
        plan = (Join-Path $Dir 'plan.json'); rowsByKind = $byKind; actions = $actions.Count
        closes = @($actions | Where-Object close).Count
        milestones = @($actions | Where-Object milestone | ForEach-Object { "#$($_.number): $($state[[int]$_.number].milestone ?? '(none)') -> $($_.milestone)" })
        labelRemovals = @($actions | Where-Object { $_.removeLabels.Count } | ForEach-Object { $_.number })
        comments = @($actions | Where-Object comment | ForEach-Object { "#$($_.number): $($_.comment)" })
        attention = [ordered]@{
            fixedButGated    = @($rows | Where-Object kind -eq 'fixed-but-gated' | ForEach-Object number)
            fixedClosedOtherwise = @($rows | Where-Object kind -eq 'fixed-closed-otherwise' | ForEach-Object number)
            fixedOutOfScope  = @($rows | Where-Object { $_.kind -eq 'fixed' -and -not $_.inScope } | ForEach-Object number)
            fixedNoTestName  = @($rows | Where-Object { $_.kind -eq 'fixed' -and -not $_.test } | ForEach-Object number)
            gatedNoRecord    = @($rows | Where-Object kind -eq 'gated-no-record' | ForEach-Object number)
            gatedNotOpen     = @($rows | Where-Object { $_.kind -in 'gated', 'relink' -and $_.state -ne 'OPEN' } | ForEach-Object { "#$($_.number) $($_.state)" })
            gatedOutOfScope  = @($rows | Where-Object { $_.kind -in 'gated', 'relink' -and -not $_.inScope } | ForEach-Object number)
            citedUngated     = @($rows | Where-Object kind -eq 'cited-ungated' | ForEach-Object { "#$($_.number) $($_.state)" })
            existingNoRecord = @($rows | Where-Object kind -eq 'existing-no-record' | ForEach-Object { "#$($_.number) $($_.state)" })
            held             = @($rows | Where-Object kind -eq 'held' | ForEach-Object { "#$($_.number) $($_.state) gated=$($gated -contains $_.number)" })
            missingIssue     = @($all | Where-Object { -not $state[$_] })
        }
    })
}

{ $_ -in 'apply', 'verify' } {
    $plan = Read-Json (Join-Path $Dir 'plan.json')
    $planned = @(Get-NonNull $plan.actions)
    $numbers = [int[]]@($planned | ForEach-Object { [int]$_.number })
    $failed = [System.Collections.Generic.List[object]]::new()
    $closedSincePlan = [System.Collections.Generic.List[int]]::new()
    $skipped = 0
    if ($Action -eq 'apply' -and $numbers.Count) {
        $ms = Invoke-GhRead -ArgumentList @('api', "repos/$Repo/milestones?state=all&per_page=100", '--paginate', '--jq', '.[] | [.title, .number] | @tsv')
        if (-not $ms.ok) { Exit-WithError "milestones: $($ms.error)" }
        $milestoneNumber = @{}
        foreach ($l in ($ms.stdout -split "`n" | Where-Object { $_ })) { $t, $num = $l.Split("`t"); $milestoneNumber[$t] = $num }
        $me = Invoke-GhRead -ArgumentList @('api', 'user', '--jq', '.login')
        if (-not $me.ok) { Exit-WithError "gh api user: $($me.error)" }
        $login = $me.stdout.Trim()

        # Current state first: a re-run after a partial failure skips what already landed.
        $before = Get-IssueStates $numbers
        foreach ($a in $planned) {
            $n = [int]$a.number; $s = $before[$n]
            $steps = [System.Collections.Generic.List[object]]::new()
            foreach ($l in (Get-NonNull $a.addLabels)) { if ($s.labels -notcontains $l) { $steps.Add(@{ args = @('api', '-X', 'POST', "repos/$Repo/issues/$n/labels", '-f', "labels[]=$l") }) } else { $skipped++ } }
            foreach ($l in (Get-NonNull $a.removeLabels)) { if ($s.labels -contains $l) { $steps.Add(@{ args = @('api', '-X', 'DELETE', "repos/$Repo/issues/$n/labels/$([uri]::EscapeDataString($l))"); goneOk = $true }) } else { $skipped++ } }
            $commented = $false
            if ($a.comment) {
                $c = Invoke-GhRead -ArgumentList @('api', "repos/$Repo/issues/$n/comments", '--paginate', '--jq', ".[] | select(.user.login == `"$login`") | .body")
                if (-not $c.ok) { $failed.Add([ordered]@{ number = $n; error = "comments: $($c.error)" }); continue }
                $commented = $c.stdout -match [regex]::Escape([string]$a.comment)
            }
            # Planned to close, found closed without our comment: someone closed it since `plan` (duplicate, not
            # planned, another fix). Nothing of the plan is ours to add any more, labels included.
            $closedByOther = $a.close -and $s.state -eq 'CLOSED' -and $a.comment -and -not $commented
            if ($closedByOther) { $closedSincePlan.Add($n); continue }
            # `gh issue edit --milestone` resolves open milestones only; the REST number takes a closed one too.
            if ($a.milestone -and $s.milestone -ne $a.milestone -and -not $closedByOther) {
                if (-not $milestoneNumber.ContainsKey($a.milestone)) { $failed.Add([ordered]@{ number = $n; error = "no milestone $($a.milestone)" }); continue }
                $steps.Add(@{ args = @('api', '-X', 'PATCH', "repos/$Repo/issues/$n", '-F', "milestone=$($milestoneNumber[$a.milestone])") })
            }
            if ($a.comment -and -not $closedByOther) {
                if (-not $commented) { $steps.Add(@{ args = @('api', '-X', 'POST', "repos/$Repo/issues/$n/comments", '-f', "body=$($a.comment)") }) } else { $skipped++ }
            }
            if ($a.close -and $s.state -ne 'CLOSED') { $steps.Add(@{ args = @('api', '-X', 'PATCH', "repos/$Repo/issues/$n", '-f', 'state=closed', '-f', 'state_reason=completed') }) }
            foreach ($st in $steps) {
                $r = Invoke-Gh -ArgumentList $st.args
                if ($r.ok) { continue }
                if ($st.goneOk -and $r.error -match 'HTTP 404|Label does not exist') { continue }
                $failed.Add([ordered]@{ number = $n; step = ($st.args -join ' '); error = $r.error })
                break
            }
        }
    }

    $after = if ($numbers.Count) { Get-IssueStates $numbers } else { @{} }
    $gaps = @(foreach ($a in $planned) {
        if ($closedSincePlan -contains [int]$a.number) { continue }
        $s = $after[[int]$a.number]
        $missing = @()
        foreach ($l in (Get-NonNull $a.addLabels))    { if ($s.labels -notcontains $l) { $missing += "+$l" } }
        foreach ($l in (Get-NonNull $a.removeLabels)) { if ($s.labels -contains $l)    { $missing += "-$l" } }
        if ($a.milestone -and $s.milestone -ne $a.milestone) { $missing += "milestone $($a.milestone)" }
        if ($a.close -and $s.state -ne 'CLOSED')            { $missing += 'close' }
        if ($missing) { [ordered]@{ number = [int]$a.number; missing = $missing } }
    })
    Write-JsonOutput ([ordered]@{ action = $Action; planned = $planned.Count; alreadyPresent = $skipped; failed = $failed; gaps = $gaps; closedSincePlan = @($closedSincePlan) })
    exit (($failed.Count -or $gaps.Count -or $closedSincePlan.Count) ? 4 : 0)
}
}
