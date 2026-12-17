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

  candidates            Open issues typed Bug or untyped without `status: has-tests` -> candidates.json; every
                        test-file reference to one of them (URL, `ActiveIssue(<n>`, `Issue<n>`, `#<n>`) ->
                        existing.json. -RepoRoot: the tree to scan (default: this clone).
  triage-batches        A candidate with an `[ActiveIssue(<n>)]` or a `Description = ".../issues/<n>"` goes to
                        covered.json; the rest to triage/in-NN.json, -BatchSize per file.
  merge-triage          triage/out-*.json + covered.json -> manifest.json, with class counts.
  open-pr-overlap       For each `testable` row with an open linked PR: does that PR's diff already add a test
                        citing the issue? -> openpr-overlap.json.
  write-batches         `testable` rows -> write/wBB-C.json. All rows of one target file land in one chunk, so
                        parallel writers never share a file; Tests/Linq first, other projects last.
  filter                written/<Batch>-*.json (+ -Extra "Fixture.Test,...") -> filter-<Batch>.txt, the MTP
                        filter with CreateDatabase first.
  results               run-<Batch>-*.json (worktree-test.ps1 -PerProvider -OutFile output) -> results-<Batch>.json
                        and .txt: one line per test and context, `failed` with the first message lines, or
                        `passed-or-absent`.
  gate-inputs           One bundle per target file: gate/<Batch>-<Fixture>.json = { file, rows, written, results }.
                        -Relink "<n>|<Fixture>|<Test>|<file>,..." adds tests the batch did not write.
  attribution-candidates  For -Issues "<n>,...": merged PRs cross-referenced from each issue, and master commits
                        whose message names #<n> -> attribution-candidates.json.
  ci-cases              ci-test-verdicts.json (-Verdicts) + GitHub leg logs (-GhLogs) [+ Azure logs (-AzLogs)]
                        -> ci-cases/<Test>.md: every non-holding case with its failure text.
  plan                  After the merge: derive the GitHub writes from the merged tree and write plan.json.
  apply                 Execute plan.json, then re-read every planned issue.
  verify                Re-read every planned issue against plan.json, writing nothing.

plan / apply / verify take -ManifestFile (JSON):

  { "commit": "<squash sha>", "sweepPr": 6587,
    "fixed": [ { "number": 4708, "milestone": "6.4.0", "pr": "#5647",          // or "how": "<what was measured>"
                 "test": "<method>" } ],                                       // test: only when the test does not cite the issue
    "held": [ 5963 ],                // no write
    "extraRows": [ 6593 ],           // in scope though not in manifest.json (issues filed after the snapshot)
    "assertionPinned": [ 5925 ],     // existing tests that pin the buggy result: their CI pass is the record
    "verdictsFiles": [ "<ci-test-verdicts.json>" ], "logDirs": [ "<raw log dir>" ] }

Rows (`plan`): an `[ActiveIssue(<n>)]` the commit adds is a gated row (`relink` when the manifest says so); `fixed`
rows come from the manifest file; a manifest `has-existing-test` row is labelled only with a CI record, i.e. a
holding gate naming `issues/<n>` in a verdicts file or raw log. Writes: `status: has-tests` added and
`status: needs-tests` removed on every labelled row; an open fixed row also gets its milestone, a comment naming
the fix and the sweep PR, and is closed; a closed fixed row gets its milestone and labels only.

Usage (PowerShell tool):

    .claude\scripts\regression-sweep.ps1 -Action candidates -Dir .build/.agents/regression-sweep-2027-01
    .claude\scripts\regression-sweep.ps1 -Action filter -Dir <dir> -Batch w03 -Extra "MathFunctionTests.Floor"
    .claude\scripts\regression-sweep.ps1 -Action plan -Dir <dir> -ManifestFile <dir>/phase7.json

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
    [int]$BatchSize = 20,
    [int]$ChunkSize = 5,
    [int]$ChunksPerBatch = 5,
    [string]$Batch,
    [string]$ResultsBatch,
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

$owner, $name = $Repo.Split('/')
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
function Get-IssueStates([int[]]$Numbers) {
    $result = @{}
    for ($i = 0; $i -lt $Numbers.Count; $i += 50) {
        $chunk  = $Numbers[$i..([Math]::Min($i + 49, $Numbers.Count - 1))]
        $fields = ($chunk | ForEach-Object { "i${_}: issue(number: $_) { number state stateReason title milestone { title } labels(first: 40) { nodes { name } } }" }) -join ' '
        $q = Invoke-GhRead -Json -ArgumentList @('api', 'graphql', '-f', "query=query { repository(owner: `"$owner`", name: `"$name`") { $fields } }")
        if (-not $q.ok) { Exit-WithError "graphql failed: $($q.error)" }
        foreach ($p in $q.data.data.repository.PSObject.Properties) {
            $v = $p.Value
            if (-not $v) { continue }
            $result[[int]$v.number] = [pscustomobject]@{
                number = [int]$v.number; state = $v.state; title = $v.title
                milestone = $v.milestone.title; labels = @($v.labels.nodes.name)
            }
        }
    }
    return $result
}

switch ($Action) {

'candidates' {
    $query = 'query($endCursor:String){repository(owner:"' + $owner + '",name:"' + $name + '"){issues(states:OPEN,first:100,after:$endCursor){pageInfo{hasNextPage endCursor} nodes{number title issueType{name} labels(first:30){nodes{name}}}}}}'
    $r = Invoke-GhRead -ArgumentList @('api', 'graphql', '--paginate', '-f', "query=$query", '--jq', '.data.repository.issues.nodes[] | {number, title, type: (.issueType.name // "none"), labels: [.labels.nodes[].name]}')
    if (-not $r.ok) { Exit-WithError "graphql failed: $($r.error)" }
    $all = @($r.stdout -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json })

    $candidates = @($all | Where-Object { $_.type -in 'Bug', 'none' -and $_.labels -notcontains 'status: has-tests' } | Sort-Object number)
    Write-JsonFile $candidates (Join-Path $Dir 'candidates.json')
    $set = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($c in $candidates) { [void]$set.Add([int]$c.number) }

    $patterns = @(
        @{ kind = 'url';         rx = [regex]'linq2db/linq2db/(?:issues|pull|discussions)/(\d{2,5})' }
        @{ kind = 'activeIssue'; rx = [regex]'ActiveIssue\(\s*(\d{2,5})' }
        @{ kind = 'identifier';  rx = [regex]'(?i)Issue_?(\d{3,5})(?!\d)' }
        @{ kind = 'hash';        rx = [regex]'#(\d{3,5})(?!\d)' }
    )
    $hits = @{}
    $files = Get-ChildItem -Path (Join-Path $RepoRoot 'Tests') -Recurse -File -Include *.cs, *.fs, *.vb |
        Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' }
    foreach ($f in $files) {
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

    Write-JsonOutput ([ordered]@{
        candidates = $candidates.Count
        bug        = @($candidates | Where-Object type -eq 'Bug').Count
        untyped    = @($candidates | Where-Object type -eq 'none').Count
        referenced = $hits.Count
        strong     = @($hits.Keys | Where-Object { $hits[$_] | Where-Object kind -in 'url', 'activeIssue', 'identifier' }).Count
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
    Write-JsonFile $sorted (Join-Path $Dir 'manifest.json')
    $classes = [ordered]@{}
    foreach ($g in ($sorted | Group-Object class | Sort-Object Count -Descending)) { $classes[$g.Name] = $g.Count }
    $testable = @($sorted | Where-Object class -eq 'testable')
    Write-JsonOutput ([ordered]@{
        rows = $sorted.Count; classes = $classes; duplicates = $dupes; brokenOutputs = $broken
        missing = @($inputs.Keys | Where-Object { -not $seen.ContainsKey($_) } | Sort-Object)
        testableWithOpenPr = @($testable | Where-Object { $_.linkedPrs | Where-Object { "$($_.state)" -match 'OPEN' } }).Count
        testablePossiblyFixed = @($testable | Where-Object possiblyFixed).Count
    })
}

'open-pr-overlap' {
    $manifest = Read-Json (Join-Path $Dir 'manifest.json')
    $rows = @($manifest | Where-Object { $_.class -eq 'testable' -and ($_.linkedPrs | Where-Object { "$($_.state)" -match 'OPEN' }) })
    $diffs = @{}
    $out = foreach ($r in $rows) {
        $n = [int]$r.number
        $prs = @($r.linkedPrs | Where-Object { "$($_.state)" -match 'OPEN' } | ForEach-Object { [int]$_.number } | Sort-Object -Unique)
        $withTest = foreach ($p in $prs) {
            if (-not $diffs.ContainsKey($p)) {
                $d = Invoke-GhRead -ArgumentList @('pr', 'diff', "$p", '--repo', $Repo, '--patch')
                $diffs[$p] = if ($d.ok) { $d.stdout } else { '' }
            }
            $inTest = $false
            foreach ($line in $diffs[$p] -split "`n") {
                if ($line -like 'diff --git*') { $inTest = $line -match ' b/Tests/'; continue }
                if ($inTest -and $line.StartsWith('+') -and $line -match "(issues/$n\b|ActiveIssue\(\s*$n\b|#$n\b)") { $p; break }
            }
        }
        [pscustomobject]@{ number = $n; openPrs = $prs; prWithTest = @($withTest) }
    }
    Write-JsonFile @($out) (Join-Path $Dir 'openpr-overlap.json')
    Write-JsonOutput ([ordered]@{
        openPrRows   = @($out).Count
        alreadyTested = @($out | Where-Object { $_.prWithTest.Count } | ForEach-Object { [ordered]@{ number = $_.number; prs = $_.prWithTest } })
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
    $names = [System.Collections.Generic.List[string]]::new()
    foreach ($f in Get-ChildItem (Join-Path $Dir 'written') -Filter "$Batch-*.json") {
        foreach ($r in (Get-Content $f -Raw | ConvertFrom-Json)) {
            if ($r.status -eq 'written' -and $r.fixture -and $r.test) { $names.Add("$($r.fixture).$($r.test)") }
        }
    }
    foreach ($e in (Split-List $Extra)) { $names.Add($e) }
    $unique = @($names | Sort-Object -Unique)
    if (-not $unique.Count) { Exit-WithError "no written test for batch $Batch" -NextAction 'check written/<batch>-*.json' }
    $filter = (@('FullyQualifiedName~CreateData.CreateDatabase') + ($unique | ForEach-Object { "FullyQualifiedName~.$_" })) -join '|'
    $path = Join-Path $Dir "filter-$Batch.txt"
    Set-Content $path $filter -Encoding utf8 -NoNewline
    Write-JsonOutput ([ordered]@{ filter = $path; tests = $unique.Count; length = $filter.Length; expectTests = @($unique | ForEach-Object { $_.Split('.')[-1] }) })
}

'results' {
    if (-not $Batch) { Exit-WithError '-Batch is required' }
    $filter = (Get-Content (Join-Path $Dir "filter-$Batch.txt") -Raw) -replace '^FullyQualifiedName~CreateData\.CreateDatabase\|', ''
    $tests  = @($filter -split '\|' | ForEach-Object { ($_ -replace '^FullyQualifiedName~\.', '') -replace '^.*\.', '' } | Sort-Object -Unique)
    $out = [System.Collections.Generic.List[object]]::new()
    $runs = @(Get-ChildItem $Dir -Filter "run-$Batch-*.json")
    if (-not $runs.Count) { Exit-WithError "no run-$Batch-*.json in $Dir" -NextAction 'run worktree-test.ps1 -PerProvider -OutFile <dir>/run-<batch>-<wave>.json' }
    foreach ($f in $runs) {
        $r = Get-Content $f -Raw | ConvertFrom-Json
        foreach ($p in $r.providers) {
            $res = $p.result
            if (-not $res.summary) { $out.Add([pscustomobject]@{ test = '*'; context = $p.provider; outcome = 'no-run'; message = "$($res.hint)" }); continue }
            $failedCtx = @{}
            foreach ($x in $res.failures) {
                $t   = $x.test -replace '\(.*$', ''
                $ctx = ([regex]::Match($x.test, '\("([^"]+)"')).Groups[1].Value
                $failedCtx["$t|$ctx"] = $true
                $out.Add([pscustomobject]@{ test = $t; context = $ctx; outcome = 'failed'; message = (($x.message | Select-Object -First 6) -join ' / ') })
            }
            $missing = @($res.missingTests)
            foreach ($t in $tests) {
                if ($missing -contains $t) { continue }
                foreach ($ctx in @($p.provider, "$($p.provider).LinqService")) {
                    if (-not $failedCtx.ContainsKey("$t|$ctx")) { $out.Add([pscustomobject]@{ test = $t; context = $ctx; outcome = 'passed-or-absent'; message = '' }) }
                }
            }
        }
    }
    $sorted = @($out | Sort-Object test, context)
    Write-JsonFile $sorted (Join-Path $Dir "results-$Batch.json")
    $sorted | ForEach-Object {
        $m = if ($_.message) { $_.message.Substring(0, [Math]::Min(220, $_.message.Length)) } else { '' }
        '{0} | {1} | {2} | {3}' -f $_.test, $_.context, $_.outcome, $m
    } | Set-Content (Join-Path $Dir "results-$Batch.txt") -Encoding utf8
    Write-JsonOutput ([ordered]@{
        records = $sorted.Count; failed = @($sorted | Where-Object outcome -eq 'failed').Count
        noRun   = @($sorted | Where-Object outcome -eq 'no-run' | ForEach-Object context)
        neverRan = @($tests | Where-Object { $t = $_; -not ($sorted | Where-Object { $_.test -eq $t }) })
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
        $fixture = [System.IO.Path]::GetFileNameWithoutExtension($g.Name)
        $tests   = @($g.Group.test | Sort-Object -Unique)
        $nums    = @($g.Group.number | ForEach-Object { [int]$_ } | Sort-Object -Unique)
        $bundle  = [ordered]@{
            file    = $g.Name
            rows    = @($manifest | Where-Object { $nums -contains [int]$_.number } | Select-Object number, title, reason, repro, reviewNote, providers)
            written = @($g.Group)
            results = @($results | Where-Object { $tests -contains ($_ -split ' \| ')[0] })
        }
        $path = Join-Path $gdir "$Batch-$fixture.json"
        Write-JsonFile $bundle $path
        [ordered]@{ bundle = $path; tests = $tests.Count; resultLines = $bundle.results.Count }
    }
    Write-JsonOutput ([ordered]@{ bundles = @($made) })
}

'attribution-candidates' {
    $nums = @(Split-List $Issues | ForEach-Object { [int]$_ })
    if (-not $nums.Count) { Exit-WithError '-Issues is required' }
    $out = foreach ($n in $nums) {
        $x = Invoke-GhRead -ArgumentList @('api', "repos/$Repo/issues/$n/timeline", '--paginate', '--jq', '.[] | select(.event == "cross-referenced") | .source.issue | select(.pull_request.merged_at != null) | {number, title, merged: .pull_request.merged_at}')
        $prs = @(if ($x.ok) { $x.stdout -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json } })
        $log = Invoke-Git -WorkingDirectory $RepoRoot -ArgumentList @('log', 'origin/master', '--first-parent', '--format=%H|%cs|%s', '-E', "--grep=#$n\b")
        $commits = @(if ($log.ok) { $log.stdout -split "`n" | Where-Object { $_ } | ForEach-Object { $p = $_ -split '\|', 3; [ordered]@{ sha = $p[0]; date = $p[1]; subject = $p[2] } } })
        [ordered]@{ number = $n; xrefPrs = $prs; commits = $commits }
    }
    Write-JsonFile @($out) (Join-Path $Dir 'attribution-candidates.json')
    Write-JsonOutput ([ordered]@{ issues = @($out) })
}

'ci-cases' {
    if (-not $Verdicts -or -not $GhLogs) { Exit-WithError '-Verdicts and -GhLogs are required' -NextAction 'run ci-test-verdicts.ps1 over gh-run-logs.ps1 output first' }
    $cdir = Join-Path $Dir 'ci-cases'
    New-Item -ItemType Directory -Force $cdir | Out-Null
    $cache = @{}
    function Get-LogLines([string]$Path) {
        if (-not $cache.ContainsKey($Path)) {
            $cache[$Path] = @([System.IO.File]::ReadLines($Path) | ForEach-Object { ($_ -replace '\x1b\[[\d;]*m', '') -replace '^\d{4}-\d\d-\d\dT[\d:.]+Z ?', '' })
        }
        return $cache[$Path]
    }
    function Get-Block([string]$Path, [string]$Test, [string]$Provider) {
        $l = Get-LogLines $Path
        $pat = '^\s*failed ' + [regex]::Escape($Test) + '\(.*' + [regex]::Escape('"' + $Provider + '"')
        for ($i = 0; $i -lt $l.Count; $i++) {
            if ($l[$i] -notmatch $pat) { continue }
            $end = [Math]::Min($l.Count - 1, $i + $CaseLines)
            $blk = for ($k = $i + 1; $k -le $end; $k++) { if ($l[$k] -match '^\s*(failed|passed|skipped) \w' -or $l[$k] -match '^\s+(at |\d\)\s+at )') { break }; $l[$k] }
            return ($blk -join "`n")
        }
        return '(block not found)'
    }
    $v = Get-Content $Verdicts -Raw | ConvertFrom-Json
    $cases = [System.Collections.Generic.List[object]]::new()
    foreach ($r in ($v | Where-Object { $_.verdict -in 'signature-mismatch', 'failure', 'gate-too-wide' })) {
        $log = @(Get-ChildItem $GhLogs -Filter '*.log' | Where-Object { $_.BaseName -like "*$($r.leg)*" } | Select-Object -First 1)
        $txt = if ($r.verdict -eq 'gate-too-wide') { '(passed)' } elseif ($log.Count) { Get-Block $log[0].FullName $r.test $r.provider } else { "(no log for leg $($r.leg))" }
        $cases.Add([pscustomobject]@{ test = $r.test; provider = $r.provider; leg = $r.leg; verdict = $r.verdict; args = $r.args; details = $r.details; text = $txt })
    }
    if ($AzLogs) {
        foreach ($f in Get-ChildItem $AzLogs -Filter '*.log') {
            $l = Get-LogLines $f.FullName
            foreach ($line in $l) {
                $m = [regex]::Match($line, '^\s*failed (\w+)\(.*?"([^"]+)"')
                if (-not $m.Success) { continue }
                $t = $m.Groups[1].Value; $p = $m.Groups[2].Value
                if ($cases | Where-Object { $_.test -eq $t -and $_.provider -eq $p }) { continue }
                $txt = Get-Block $f.FullName $t $p
                $cases.Add([pscustomobject]@{ test = $t; provider = $p; leg = "Azure-$($f.BaseName)"; verdict = ($txt -match 'Test passed but is marked') ? 'gate-too-wide' : 'signature-mismatch'; args = ''; details = ''; text = $txt })
            }
        }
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
        Set-Content (Join-Path $cdir "$($g.Name).md") $md.ToString() -Encoding utf8
        [ordered]@{ test = $g.Name; verdicts = (@($g.Group.verdict | Sort-Object -Unique) -join '+'); providers = @($g.Group.provider | Sort-Object -Unique).Count }
    }
    Write-JsonOutput ([ordered]@{ dir = $cdir; cases = $cases.Count; tests = @($index) })
}

'plan' {
    $m = Read-ManifestFromFileOrStdin -ManifestFile $ManifestFile
    if (-not $m.commit -or -not $m.sweepPr) { Exit-WithError 'manifest needs commit and sweepPr' }
    $commit = [string]$m.commit; $sweepPr = [int]$m.sweepPr
    $hasTests = 'status: has-tests'; $needsTests = 'status: needs-tests'

    $fixed = @{}
    foreach ($f in @($m.fixed)) { $fixed[[int]$f.number] = $f }
    $held  = @($m.held | ForEach-Object { [int]$_ })
    # Not `$extra`: names are case-insensitive, and the [string] -Extra parameter would flatten the list.
    $extraRows = @($m.extraRows | ForEach-Object { [int]$_ })

    $manifest = Read-Json (Join-Path $Dir 'manifest.json')
    $byNumber = @{}
    foreach ($r in $manifest) { $byNumber[[int]$r.number] = $r }

    $diff = Invoke-Git -WorkingDirectory $RepoRoot -ArgumentList @('show', '--format=', '--unified=0', $commit, '--', 'Tests')
    if (-not $diff.ok) { Exit-WithError "git show $commit failed: $($diff.error)" -NextAction 'fetch origin master first' }
    $added = @($diff.stdout -split "`n" | Where-Object { $_.StartsWith('+') -and -not $_.StartsWith('+++') })
    $gated = @($added | ForEach-Object { [regex]::Matches($_, 'ActiveIssue\(\s*(\d+)') } | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Unique)
    $cited = @($added | ForEach-Object { [regex]::Matches($_, 'github\.com/linq2db/linq2db/issues/(\d+)') } | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Unique)

    # Test name per issue: the first method declared within 8 lines after `issues/<n>`.
    $testName = @{}
    $grep = Invoke-Git -WorkingDirectory $RepoRoot -ArgumentList @('grep', '-n', '-E', 'github\.com/linq2db/linq2db/issues/[0-9]+', $commit, '--', 'Tests')
    $files = @{}
    foreach ($g in ($grep.stdout -split "`n")) {
        if ($g -notmatch '^[^:]+:(?<path>[^:]+):(?<line>\d+):(?<text>.*)$') { continue }
        $path = $Matches.path; $line = [int]$Matches.line; $text = $Matches.text
        foreach ($mm in [regex]::Matches($text, 'issues/(\d+)')) {
            $n = [int]$mm.Groups[1].Value
            if ($testName.ContainsKey($n)) { continue }
            if (-not $files.ContainsKey($path)) { $files[$path] = @((Invoke-Git -WorkingDirectory $RepoRoot -ArgumentList @('show', "${commit}:$path")).stdout -split "`n") }
            $lines = $files[$path]
            for ($k = $line; $k -lt [Math]::Min($line + 8, $lines.Count); $k++) {
                if ($lines[$k] -match '\b(?:void|Task|let|member)\s+(?:\w+\.)?(\w+)\s*\(') { $testName[$n] = $Matches[1]; break }
            }
        }
    }
    foreach ($k in $fixed.Keys) { if ($fixed[$k].test) { $testName[$k] = [string]$fixed[$k].test } }

    # U-8 records: a holding gate naming issues/<n> followed by a non-digit.
    $record = @{}
    foreach ($vf in @($m.verdictsFiles)) {
        foreach ($row in (Get-Content $vf -Raw | ConvertFrom-Json)) {
            if ($row.verdict -ne 'gate-holds') { continue }
            foreach ($mm in [regex]::Matches("$($row.details) $($row.message)", 'issues/(\d+)(?!\d)')) { $record[[int]$mm.Groups[1].Value] = $true }
        }
    }
    foreach ($d in @($m.logDirs)) {
        foreach ($hit in (Select-String -Path (Join-Path $d '*.log') -Pattern 'Known issue \(https://github\.com/linq2db/linq2db/issues/(\d+)(?!\d)' -AllMatches)) {
            foreach ($mm in $hit.Matches) { $record[[int]$mm.Groups[1].Value] = $true }
        }
    }
    foreach ($n in @($m.assertionPinned)) { $record[[int]$n] = $true }

    $existing = @($manifest | Where-Object class -eq 'has-existing-test' | ForEach-Object { [int]$_.number })
    $all      = @(($gated + $cited + $existing + [int[]]@($fixed.Keys)) | Sort-Object -Unique)
    $state    = Get-IssueStates $all

    $actions = [System.Collections.Generic.List[object]]::new()
    $rows    = [System.Collections.Generic.List[object]]::new()
    foreach ($n in $all) {
        $s = $state[$n]; $row = $byNumber[$n]
        $kind = if ($fixed.ContainsKey($n)) { 'fixed' }
            elseif ($held -contains $n) { 'held' }
            elseif ($gated -contains $n) { ($row -and $row.class -eq 'relink') ? 'relink' : 'gated' }
            elseif ($existing -contains $n) { $record[$n] ? 'has-existing-test' : 'existing-no-record' }
            else { 'cited-ungated' }
        $inScope = [bool]($row -or $extraRows -contains $n)
        $rows.Add([pscustomobject]@{ number = $n; kind = $kind; state = $s.state; milestone = $s.milestone; inScope = $inScope; test = $testName[$n]; title = $s.title })

        if (-not $s -or -not $inScope -or $kind -notin 'fixed', 'gated', 'relink', 'has-existing-test') { continue }
        if ($kind -ne 'fixed' -and $s.state -ne 'OPEN') { continue }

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
                $test = $testName[$n] ? " (``$($testName[$n])``)" : ''
                $a.comment = ($cited -contains $n) ?
                    "Fixed in $($f.milestone)$by$how. Regression test added in #$sweepPr$test." :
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
        milestones = @($actions | Where-Object milestone | ForEach-Object { "#$($_.number) -> $($_.milestone)" })
        labelRemovals = @($actions | Where-Object { $_.removeLabels.Count } | ForEach-Object { $_.number })
        comments = @($actions | Where-Object comment | ForEach-Object { "#$($_.number): $($_.comment)" })
        attention = [ordered]@{
            gatedNotOpen     = @($rows | Where-Object { $_.kind -in 'gated', 'relink' -and $_.state -ne 'OPEN' } | ForEach-Object { "#$($_.number) $($_.state)" })
            gatedOutOfScope  = @($rows | Where-Object { $_.kind -in 'gated', 'relink' -and -not $_.inScope } | ForEach-Object number)
            citedUngated     = @($rows | Where-Object kind -eq 'cited-ungated' | ForEach-Object { "#$($_.number) $($_.state)" })
            existingNoRecord = @($rows | Where-Object kind -eq 'existing-no-record' | ForEach-Object { "#$($_.number) $($_.state)" })
            held             = @($rows | Where-Object kind -eq 'held' | ForEach-Object { "#$($_.number) $($_.state) gated=$($gated -contains $_.number)" })
            fixedNoTestName  = @($rows | Where-Object { $_.kind -eq 'fixed' -and -not $_.test } | ForEach-Object number)
            missingIssue     = @($all | Where-Object { -not $state[$_] })
        }
    })
}

{ $_ -in 'apply', 'verify' } {
    $plan = Read-Json (Join-Path $Dir 'plan.json')
    $failed = [System.Collections.Generic.List[object]]::new()
    if ($Action -eq 'apply') {
        $ms = Invoke-GhRead -ArgumentList @('api', "repos/$Repo/milestones?state=all&per_page=100", '--paginate', '--jq', '.[] | [.title, .number] | @tsv')
        if (-not $ms.ok) { Exit-WithError "milestones: $($ms.error)" }
        $milestoneNumber = @{}
        foreach ($l in ($ms.stdout -split "`n" | Where-Object { $_ })) { $t, $num = $l.Split("`t"); $milestoneNumber[$t] = $num }

        foreach ($a in $plan.actions) {
            $n = [int]$a.number
            $steps = [System.Collections.Generic.List[object]]::new()
            if ($a.comment) { $steps.Add(@('api', '-X', 'POST', "repos/$Repo/issues/$n/comments", '-f', "body=$($a.comment)")) }
            foreach ($l in @($a.addLabels)) { if ($l) { $steps.Add(@('api', '-X', 'POST', "repos/$Repo/issues/$n/labels", '-f', "labels[]=$l")) } }
            foreach ($l in @($a.removeLabels)) { if ($l) { $steps.Add(@('api', '-X', 'DELETE', "repos/$Repo/issues/$n/labels/$([uri]::EscapeDataString($l))")) } }
            # `gh issue edit --milestone` resolves open milestones only; the REST number takes a closed one too.
            if ($a.milestone) {
                if (-not $milestoneNumber.ContainsKey($a.milestone)) { $failed.Add([ordered]@{ number = $n; error = "no milestone $($a.milestone)" }); continue }
                $steps.Add(@('api', '-X', 'PATCH', "repos/$Repo/issues/$n", '-F', "milestone=$($milestoneNumber[$a.milestone])"))
            }
            if ($a.close) { $steps.Add(@('api', '-X', 'PATCH', "repos/$Repo/issues/$n", '-f', 'state=closed', '-f', 'state_reason=completed')) }
            foreach ($s in $steps) {
                $r = Invoke-Gh -ArgumentList $s
                if (-not $r.ok) { $failed.Add([ordered]@{ number = $n; step = ($s -join ' '); error = $r.error }); break }
            }
        }
    }

    $after = Get-IssueStates ([int[]]@($plan.actions | ForEach-Object { [int]$_.number }))
    $gaps = @(foreach ($a in $plan.actions) {
        $s = $after[[int]$a.number]
        $missing = @()
        foreach ($l in @($a.addLabels))    { if ($l -and $s.labels -notcontains $l) { $missing += "+$l" } }
        foreach ($l in @($a.removeLabels)) { if ($l -and $s.labels -contains $l)    { $missing += "-$l" } }
        if ($a.milestone -and $s.milestone -ne $a.milestone) { $missing += "milestone $($a.milestone)" }
        if ($a.close -and $s.state -ne 'CLOSED')            { $missing += 'close' }
        if ($missing) { [ordered]@{ number = [int]$a.number; missing = $missing } }
    })
    Write-JsonOutput ([ordered]@{ action = $Action; planned = @($plan.actions).Count; failed = $failed; gaps = $gaps })
    exit (($failed.Count -or $gaps.Count) ? 4 : 0)
}
}
