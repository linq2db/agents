<#
.SYNOPSIS
  Normalize + apply a batch of KB-INDEXER envelope files (the /kb-refresh capture loop).

.DESCRIPTION
  For each file matching the manifest `glob`, this script:
    1. Normalizes recurring indexer-agent envelope drift in place (each variant makes
       kb-state.ps1 apply-fences reject or silently under-apply the file):
       - `@@SEMI@@` / `@@AMP@@` / `@@PIPE@@` -> `;` / `&` / `|` (agents write these
         placeholders because a Bash PreToolUse hook rejects the raw characters in heredocs);
       - opening marker missing or missing its `v1` -> `=== KB-INDEXER OUTPUT v1 ===`;
         stray `=== END KB-INDEXER OUTPUT v1 ===` -> `=== END KB-INDEXER OUTPUT ===`;
         closing marker missing -> appended;
       - `=== ARTIFACT: ... ===` blocks without `=== END ARTIFACT ===` -> closer inserted
         before the next fence header (unclosed artifacts apply as 0 artifacts, ok=true);
       - a `DEFERRED-COVERAGE` body written as `<path> -- <reason>` lines -> the JSON
         `{"files":[{path,reason}]}` form apply-fences parses;
       - a `DEFERRED-COVERAGE` / `-CLEAR` block closed by `=== END ARTIFACT ===` -> its own
         `=== END DEFERRED-COVERAGE[-CLEAR] ===` (otherwise the block is skipped: ok=true, 0 cleared);
       - a `DEFERRED-COVERAGE-CLEAR` body written as plain path lines -> `{"paths":[...]}`;
       - an `ARTIFACT` / `INDEX-PATCH` path prefixed `.claude/knowledge-base/` -> KB-relative;
       - a `COVERAGE-SUMMARY` wrapped inside an `ARTIFACT` fence -> a bare
         `COVERAGE-SUMMARY` fence (otherwise it writes a stray file into the KB);
       - an `INDEX-PATCH` block holding several one-line patches -> one block per patch.
    2. Runs `kb-state.ps1 apply-fences` on it.
    3. Compares the artifacts and patches applied with the blocks in the file: a mismatch is ok=false.
    4. Collects a per-file result line { file, ok, artifacts, patches, gate }.

  With "requireComplete" a file without its opening or closing marker is reported as `incomplete` and left alone
  instead of repaired: its agent is probably still writing it.

  Applies SEQUENTIALLY by design: issues/prs/discussions INDEX-PATCH envelopes all
  target one shared `github/*-index.json`, and concurrent apply races/loses patches.
  apply-fences itself is cheap (the agents are the slow part), so sequential apply of
  a whole batch costs seconds and sidesteps the shared-index race entirely. Per-area
  ARTIFACT envelopes (INDEX.md / issues.md) would be parallel-safe, but sequential is
  used uniformly for simplicity and safety.

  Invoked by hand ~7x during a single full /kb-refresh sweep before being codified.

.INPUT (JSON manifest via -ManifestFile or stdin)
  { "glob": ".build/.agents/kb-refresh-arch-*.txt" }   # required
  { "glob": "...", "deleteApplied": true }              # optional: rm each file after ok apply
  { "glob": "...", "requireComplete": true }            # optional: skip a file that is still being written
  { "glob": "...", "moveTo": ".build/.agents/applied" } # optional: move each file away after ok apply, so no later
                                                        #   glob re-applies it; input of kb-verify-applied.ps1

.OUTPUT (JSON)
  { "ok": <all applied cleanly>, "count": N, "results": [ {file, ok, artifacts, patches, gate, gateFailures?}, ... ] }
  A glob matching no file is an error (exit 1): a relative glob resolves against the current directory.
#>
param([string]$ManifestFile)

$ErrorActionPreference = 'Stop'

if ($ManifestFile) {
    $raw = [System.IO.File]::ReadAllText($ManifestFile, [System.Text.UTF8Encoding]::new($false))
} else {
    $raw = [Console]::In.ReadToEnd()
}
$m = $raw | ConvertFrom-Json
if (-not $m.glob) { Write-Output (@{ ok = $false; error = 'glob required' } | ConvertTo-Json -Compress); exit 1 }

$stateScript = Join-Path $PSScriptRoot 'kb-state.ps1'
if (-not (Test-Path $stateScript)) { Write-Output (@{ ok = $false; error = "kb-state.ps1 not found next to this script" } | ConvertTo-Json -Compress); exit 1 }

function Repair-Envelope([string]$t) {
    $t = $t.Replace('@@SEMI@@', ';').Replace('@@AMP@@', '&').Replace('@@PIPE@@', '|')
    $t = [regex]::Replace($t, '(?m)^=== KB-INDEXER OUTPUT( v\d+)? ===', '=== KB-INDEXER OUTPUT v1 ===')
    $t = [regex]::Replace($t, '(?m)^=== END KB-INDEXER OUTPUT v\d+ ===', '=== END KB-INDEXER OUTPUT ===')
    if ($t -notmatch '(?m)^=== KB-INDEXER OUTPUT v1 ===') { $t = "=== KB-INDEXER OUTPUT v1 ===`n" + $t }
    if ($t -notmatch '(?m)^=== END KB-INDEXER OUTPUT ===') { $t = $t.TrimEnd() + "`n=== END KB-INDEXER OUTPUT ===`n" }

    $t = [regex]::Replace($t, '(?m)^(=== (?:ARTIFACT|INDEX-PATCH|INDEX-WRITE): )\.claude/knowledge-base/', '$1')
    $t = [regex]::Replace($t, '(?ms)^(?<open>=== INDEX-PATCH: [^\r\n]+ ===)\r?\n(?<body>.*?)^=== END INDEX-PATCH ===', {
        param($p)
        $rows = @($p.Groups['body'].Value -split '\r?\n' | Where-Object { $_.Trim() })
        if ($rows.Count -lt 2 -or @($rows | Where-Object { $_ -notmatch '^\{"op":.*\}\s*$' }).Count) { return $p.Value }
        (@($rows | ForEach-Object { "$($p.Groups['open'].Value)`n$_`n=== END INDEX-PATCH ===" }) -join "`n")
    })
    $t = [regex]::Replace($t, '(?ms)^=== ARTIFACT: [^\r\n]+ ===\r?\n(=== COVERAGE-SUMMARY ===\r?\n.*?)\r?\n=== END ARTIFACT ===', {
        param($c) $c.Groups[1].Value.TrimEnd() + "`n=== END COVERAGE-SUMMARY ==="
    })
    $t = [regex]::Replace($t, '(?ms)^(=== DEFERRED-COVERAGE(?:-CLEAR)?: [^\r\n=]+? ===\r?\n(?:(?!^=== ).)*?)^=== END ARTIFACT ===', {
        param($d) $kind = if ($d.Value -match '^=== DEFERRED-COVERAGE-CLEAR: ') { 'DEFERRED-COVERAGE-CLEAR' } else { 'DEFERRED-COVERAGE' }
        $d.Groups[1].Value + "=== END $kind ==="
    })
    $t = [regex]::Replace($t, '(?ms)^(?<open>=== DEFERRED-COVERAGE-CLEAR: [^\r\n=]+? ===\r?\n)(?<body>.*?)(?<close>\r?\n=== END DEFERRED-COVERAGE-CLEAR ===)', {
        param($d)
        if ($d.Groups['body'].Value.TrimStart().StartsWith('{')) { return $d.Value }
        $paths = @($d.Groups['body'].Value -split '\r?\n' | ForEach-Object { $_.Trim().TrimStart('-', '*', ' ').Trim('`') } | Where-Object { $_ })
        $d.Groups['open'].Value + (@{ paths = $paths } | ConvertTo-Json -Depth 3 -Compress) + $d.Groups['close'].Value
    })

    if ([regex]::Matches($t, '(?m)^=== ARTIFACT: ').Count -gt [regex]::Matches($t, '(?m)^=== END ARTIFACT ===').Count) {
        $t = [regex]::Replace($t, '(?ms)(^=== ARTIFACT: [^\r\n]+ ===\r?\n.*?)(?=^=== (?:ARTIFACT: |END KB-INDEXER OUTPUT ===|AUDIT-NOTE ===|DEFERRED-COVERAGE|INDEX-PATCH|COVERAGE-SUMMARY|UNCLASSIFIED-FILE))', {
            param($a)
            if ($a.Value -match '(?m)^=== END ARTIFACT ===') { $a.Value } else { $a.Value.TrimEnd() + "`n=== END ARTIFACT ===`n" }
        })
    }

    [regex]::Replace($t, '(?ms)^(?<open>=== DEFERRED-COVERAGE: [^\r\n=]+? ===\r?\n)(?<body>.*?)(?<close>\r?\n=== END DEFERRED-COVERAGE ===)', {
        param($d)
        if ($d.Groups['body'].Value.TrimStart().StartsWith('{')) { return $d.Value }
        $entries = foreach ($l in ($d.Groups['body'].Value -split '\r?\n' | Where-Object { $_.Trim() })) {
            $p = $l -split '\s+--\s+', 2
            [ordered]@{ path = $p[0].Trim(); reason = if ($p.Count -gt 1) { $p[1].Trim() } else { 'budget' } }
        }
        $d.Groups['open'].Value + (@{ files = @($entries) } | ConvertTo-Json -Depth 4 -Compress) + $d.Groups['close'].Value
    })
}

$files = @(Get-ChildItem -Path $m.glob -File -ErrorAction SilentlyContinue | Sort-Object Name)
if ($files.Count -eq 0) { Write-Output (@{ ok = $false; count = 0; error = "no file matches '$($m.glob)' relative to '$((Get-Location).Path)'" } | ConvertTo-Json -Compress); exit 1 }
$results = @()
$allOk = $true

foreach ($f in $files) {
    # 1. normalize envelope drift in place
    $content = [System.IO.File]::ReadAllText($f.FullName, [System.Text.UTF8Encoding]::new($false))
    if ($m.requireComplete -and ($content -notmatch '(?m)^=== KB-INDEXER OUTPUT( v\d+)? ===' -or $content -notmatch '(?m)^=== END KB-INDEXER OUTPUT( v\d+)? ===')) {
        $results += [pscustomobject][ordered]@{ file = $f.Name; ok = $false; incomplete = $true }
        $allOk = $false
        continue
    }
    $normalized = Repair-Envelope $content
    $expected = [regex]::Matches($normalized, '(?m)^=== (?:ARTIFACT|INDEX-PATCH): ').Count
    if ($normalized -ne $content) {
        [System.IO.File]::WriteAllText($f.FullName, $normalized, [System.Text.UTF8Encoding]::new($false))
    }

    # 2. apply-fences (sequential — shared-index safe)
    $applyManifest = @{ op = 'apply-fences'; agentOutputFile = $f.FullName } | ConvertTo-Json -Compress
    $out = $applyManifest | & pwsh -NoProfile -File $stateScript 2>&1 | Out-String

    try {
        $r = $out | ConvertFrom-Json
        $gate = if ($r.gateFailures) { @($r.gateFailures).Count } else { 0 }
        $arts = if ($r.artifacts) { @($r.artifacts).Count } else { 0 }
        $pat = if ($r.indexPatches) { @($r.indexPatches).Count } else { 0 }
        $entry = [ordered]@{ file = $f.Name; ok = [bool]$r.ok; artifacts = $arts; patches = $pat; gate = $gate }
        if ($gate -gt 0) { $entry.gateFailures = @($r.gateFailures) }
        if ($r.ok -and ($arts + $pat) -ne $expected) { $entry.ok = $false; $entry.error = "file has $expected artifact / patch blocks, $($arts + $pat) applied" }
        if (-not $entry.ok) { $allOk = $false }
        elseif ($m.moveTo) {
            [void](New-Item -ItemType Directory -Force -Path $m.moveTo)
            Move-Item -LiteralPath $f.FullName -Destination $m.moveTo -Force
        }
        elseif ($m.deleteApplied) { Remove-Item $f.FullName -Force }
    } catch {
        $entry = [ordered]@{ file = $f.Name; ok = $false; error = "parse failed: $($out.Substring(0, [Math]::Min(300, $out.Length)))" }
        $allOk = $false
    }
    $results += [pscustomobject]$entry
}

Write-Output ([pscustomobject]@{ ok = $allOk; count = $files.Count; results = $results } | ConvertTo-Json -Depth 8)
