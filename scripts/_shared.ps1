<#
Shared helpers for review scripts (pr-context, diff-reader, verify-lines,
baselines-diff, post-pr-review). Keeps each script small and makes their
Bash-call surface uniform:

    pwsh -NoProfile -File .claude/scripts/<name>.ps1 <<'EOF' … EOF

One permission rule per script, JSON in on stdin, JSON out on stdout.
Nothing here performs writes to the filesystem or the GitHub API beyond
what the caller explicitly asks for.

See `.claude/docs/agent-rules.md` → **PowerShell Core scripts for complex
operations** for the invocation pattern, contract, and the pwsh-specific
gotchas (`$using:` nesting, empty-array unwrap, integer coercion).
#>

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

function Exit-WithError {
    # $NextAction is an optional machine-readable remediation hint. When set it
    # is emitted as a second stderr line with a stable `next_action:` prefix so
    # the calling agent can self-correct (re-invoke with the fix) instead of
    # only reporting the failure. Keep it a concrete, actionable instruction —
    # "pass -ManifestFile <path>", not "check your input".
    param([string]$Message, [int]$Code = 1, [string]$NextAction)
    $name = if ($global:ScriptBaseName) { $global:ScriptBaseName } else { 'script' }
    [Console]::Error.WriteLine("${name}: $Message")
    if ($NextAction) { [Console]::Error.WriteLine("${name}: next_action: $NextAction") }
    exit $Code
}

# NOTE: `exit` inside `Start-ThreadJob` / `ForEach-Object -Parallel` terminates
# only that runspace, not the parent script. Do not call Exit-WithError from
# inside a parallel block — instead return an object with an error field and
# let the parent check it after joining.

# Run a child process with optional stdin, returning a result object. All
# external `gh` / `git` calls go through this so stdio handling stays uniform.
# Stdout/stderr are read asynchronously to prevent pipe-buffer deadlocks.
function Invoke-Process {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [string]$StdinInput,
        [string]$WorkingDirectory
    )
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FilePath
    foreach ($a in $ArgumentList) { [void]$psi.ArgumentList.Add([string]$a) }
    $psi.RedirectStandardInput  = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.UseShellExecute = $false
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding  = [System.Text.UTF8Encoding]::new($false)
    # Without this, StandardInput.Write(string) encodes via the system code page
    # (cp1252 on Windows), which mangles any non-ASCII character in the payload
    # — em-dash, non-breaking space, anything Unicode. gh then forwards the
    # corrupted bytes to GitHub, which rejects with 400 "Problems parsing JSON".
    $psi.StandardInputEncoding  = [System.Text.UTF8Encoding]::new($false)
    if ($WorkingDirectory) { $psi.WorkingDirectory = $WorkingDirectory }

    try {
        $p = [System.Diagnostics.Process]::Start($psi)
    } catch {
        return [pscustomobject]@{ ok = $false; stdout = ''; stderr = ''; code = -1; error = "spawn ${FilePath}: $($_.Exception.Message)" }
    }

    $stdinErr = $null
    try {
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        if ($null -ne $StdinInput) {
            try { $p.StandardInput.Write($StdinInput) }
            catch { $stdinErr = "stdin write failed: $($_.Exception.Message)" }
        }
        try { $p.StandardInput.Close() } catch { }

        $p.WaitForExit()
        $stdout = $outTask.GetAwaiter().GetResult()
        $stderr = $errTask.GetAwaiter().GetResult()
        $code = $p.ExitCode
    } finally {
        $p.Dispose()
    }

    $ok = ($code -eq 0)
    $err = if (-not $ok) {
        $msg = (($stderr + $stdout)).Trim()
        if ($stdinErr) { $msg = if ($msg) { "${stdinErr}`n$msg" } else { $stdinErr } }
        if (-not $msg) { "$FilePath exited $code" } else { $msg }
    } else { $null }

    return [pscustomobject]@{ ok = $ok; stdout = $stdout; stderr = $stderr; code = $code; error = $err }
}

function Invoke-Gh {
    param([string[]]$ArgumentList, [string]$StdinInput)
    return Invoke-Process -FilePath 'gh' -ArgumentList $ArgumentList -StdinInput $StdinInput
}

function Invoke-GhJson {
    param([string[]]$ArgumentList, [string]$StdinInput)
    $r = Invoke-Gh -ArgumentList $ArgumentList -StdinInput $StdinInput
    if (-not $r.ok) { return $r }
    try {
        $data = $r.stdout | ConvertFrom-Json -Depth 100
        return [pscustomobject]@{ ok = $true; data = $data }
    } catch {
        $snippet = if ($r.stdout.Length -gt 500) { $r.stdout.Substring(0, 500) } else { $r.stdout }
        return [pscustomobject]@{ ok = $false; error = "gh output is not JSON: $($_.Exception.Message)`nraw: $snippet" }
    }
}

# GitHub sometimes answers a write with a 5xx or an empty body (gh: "unexpected end of JSON input") and applies
# it anyway, or not. A writer that sees one of these re-reads whether the write landed before retrying it.
# A dropped connection surfaces as Go's transport error `Put "<url>": unexpected EOF` or just `EOF` (#6014), a connection that
# never opened as `net/http: TLS handshake timeout` (#6282), and a reset on Windows as `wsarecv: ... forcibly closed by the remote host` (#6847).
function Test-GhTransientError {
    param([string]$Message)
    if (-not $Message) { return $false }
    return $Message -match 'HTTP 5\d\d|unexpected end of JSON input|unexpected EOF|: EOF\b|Something went wrong while executing your query|timed out|TLS handshake timeout|connection reset|forcibly closed by the remote host'
}

# A gh call that only reads, tried up to three times while the error is transient. Never use it for a write.
function Invoke-GhRead {
    param([string[]]$ArgumentList, [switch]$Json)
    for ($attempt = 1; ; $attempt++) {
        $r = if ($Json) { Invoke-GhJson $ArgumentList } else { Invoke-Gh $ArgumentList }
        if ($r.ok -or $attempt -ge 3 -or -not (Test-GhTransientError $r.error)) { return $r }
        Start-Sleep -Seconds (2 * $attempt)
    }
}

# Runs in the caller's PowerShell location unless told otherwise. A child process inherits the process directory, which
# Set-Location does not move, so a script run from a worktree used to query the primary clone (#6691).
function Invoke-Git {
    param([string[]]$ArgumentList, [string]$WorkingDirectory)
    if (-not $WorkingDirectory) {
        $location = (Get-Location -PSProvider FileSystem).ProviderPath
        if (Test-Path -LiteralPath $location) { $WorkingDirectory = $location }
    }
    return Invoke-Process -FilePath 'git' -ArgumentList $ArgumentList -WorkingDirectory $WorkingDirectory
}

# PR items of an org project board ("PR Review Queue" = 8), optionally only those in the given Status lanes.
# Each item: { number, title, status }. Needs the read:project scope.
function Get-ProjectPullRequests {
    param([int]$Project = 8, [string]$Owner = 'linq2db', [string]$Repo = 'linq2db/linq2db', [string[]]$Status)
    $items = Invoke-GhRead -Json -ArgumentList @('project', 'item-list', "$Project", '--owner', $Owner, '--limit', '1000', '--format', 'json')
    if (-not $items.ok) { Exit-WithError "project item-list failed: $($items.error)" -NextAction 'check `gh auth status` has the read:project scope (`gh auth refresh -s read:project`)' }
    return , @($items.data.items | Where-Object {
        $_.content.type -eq 'PullRequest' -and $_.content.repository -eq $Repo -and (-not $Status -or $_.status -in $Status)
    } | ForEach-Object { [pscustomobject]@{ number = [long]$_.content.number; title = [string]$_.content.title; status = [string]$_.status } })
}

# The baselines clone is a sibling of the *primary* clone, so the cwd-relative
# `../linq2db.baselines` is wrong from a worktree that is not itself a sibling
# (the desktop app's `.claude/worktrees/<name>/`). An explicit path wins; then the
# cwd-relative default; then the primary clone's sibling.
function Resolve-BaselinesClone {
    param([string]$Path)
    if ($Path) { return $Path }
    $default = '../linq2db.baselines'
    if (Test-Path -LiteralPath $default) { return $default }
    $r = Invoke-Git -ArgumentList @('rev-parse', '--path-format=absolute', '--git-common-dir')
    if ($r.ok) {
        $candidate = Join-Path (Split-Path -Parent (Split-Path -Parent $r.stdout.Trim())) 'linq2db.baselines'
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    return $default
}

# `ConvertFrom-Json` parses numeric values as [int64]/[long], not [int32]. A
# plain `-is [int]` check therefore fails for any JSON-sourced number. Use
# these helpers wherever validating or coercing integer manifest fields.
function Test-IsInteger {
    param($Value)
    # ulong: the LineNumber of a Select-String match, which a manifest may look its comment lines up with.
    return ($Value -is [int]) -or ($Value -is [long]) -or ($Value -is [byte]) -or ($Value -is [short]) -or ($Value -is [ulong])
}

function Read-StdinText {
    # Stdin on Windows defaults to the OEM codepage (CP437/850), which mangles
    # UTF-8 bytes — em-dashes show up as `ΓÇö` on GitHub. Force UTF-8 so
    # non-ASCII characters in heredoc manifests round-trip correctly.
    [Console]::InputEncoding = [System.Text.Encoding]::UTF8
    return [Console]::In.ReadToEnd()
}

function Read-StdinJson {
    $raw = Read-StdinText
    if (-not $raw -or -not $raw.Trim()) {
        Exit-WithError 'no manifest JSON on stdin' -NextAction 'pipe the manifest JSON on stdin, or write it to a file and pass -ManifestFile <path>'
    }
    try {
        return $raw | ConvertFrom-Json -Depth 100
    } catch {
        Exit-WithError "invalid JSON on stdin: $($_.Exception.Message)" -NextAction 'the parse error names the offending token — fix the manifest JSON and re-invoke'
    }
}

# Read a JSON manifest from either a file path or stdin. Prefer the file
# path when supplied — invocations like `pwsh -File script.ps1 -ManifestFile
# .build/.agents/foo.json` are a single allowlist-friendly command, whereas
# stdin pipes / heredocs create novel command strings that miss the script's
# `Bash(pwsh -NoProfile -File <path> *)` allowlist match. Stdin remains the
# fallback for legacy callers and shell heredocs that already work.
function Read-ManifestFromFileOrStdin {
    param([string]$ManifestFile)
    if ($ManifestFile) {
        if (-not (Test-Path -LiteralPath $ManifestFile)) {
            Exit-WithError "manifest file not found: $ManifestFile" -NextAction "write the manifest JSON to $ManifestFile (under .build/.agents/) before re-invoking"
        }
        $raw = Get-Content -Raw -LiteralPath $ManifestFile
        if (-not $raw -or -not $raw.Trim()) {
            Exit-WithError "manifest file is empty: $ManifestFile" -NextAction "write non-empty JSON to $ManifestFile before re-invoking"
        }
        try {
            return $raw | ConvertFrom-Json -Depth 100
        } catch {
            Exit-WithError "invalid JSON in ${ManifestFile}: $($_.Exception.Message)" -NextAction "the parse error names the offending token — fix the JSON in $ManifestFile and re-invoke"
        }
    }
    return Read-StdinJson
}

# Write-JsonOutput: emit JSON on stdout with a trailing newline. Depth is
# generous so deeply nested structures (e.g. linked issues with comments)
# serialize in full.
#
# With -OutFile the JSON goes to that file instead (UTF-8 without BOM, parent
# directory created) and stdout carries one compact line - { ok, outFile,
# bytes } plus the -Summary entries. stdout here is [Console]::Out, not the
# PowerShell pipeline, so a script invoked in-process (the PowerShell tool's
# `& script.ps1 | Out-File`) cannot be redirected and writes the whole payload
# into the caller's context.
function Write-JsonOutput {
    param(
        [Parameter(Mandatory)]$InputObject,
        [int]$Depth = 100,
        [string]$OutFile,
        [System.Collections.IDictionary]$Summary
    )
    $json = $InputObject | ConvertTo-Json -Depth $Depth
    if (-not $OutFile) {
        [Console]::Out.WriteLine($json)
        return
    }

    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)
    $dir  = [System.IO.Path]::GetDirectoryName($full)
    if ($dir) { [void][System.IO.Directory]::CreateDirectory($dir) }
    [System.IO.File]::WriteAllText($full, $json, [System.Text.UTF8Encoding]::new($false))

    $line = [ordered]@{ ok = $true; outFile = $full; bytes = ([System.IO.FileInfo]::new($full)).Length }
    if ($Summary) { foreach ($k in $Summary.Keys) { $line[$k] = $Summary[$k] } }
    [Console]::Out.WriteLine(($line | ConvertTo-Json -Depth 5 -Compress))
}

# Parse the output of `git diff --unified=0 A...B -- <paths>` into per-file
# right-side hunk ranges. Returns a hashtable: path -> @(@{startLine; endLine}).
# A hunk with newcount == 0 is a pure-deletion (no added lines on the right
# side) and is dropped so only ranges containing post-change lines are tracked.
function ConvertFrom-UnifiedDiffHunks {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$DiffText)
    $hunks = @{}
    if (-not $DiffText) { return $hunks }
    $current = $null
    foreach ($line in $DiffText -split "`n") {
        if ($line.StartsWith('diff --git ')) {
            if ($line -match ' b/(.+)$') { $current = $Matches[1] } else { $current = $null }
            if ($current -and -not $hunks.ContainsKey($current)) { $hunks[$current] = @() }
            continue
        }
        if ($line.StartsWith('+++ ')) {
            # git ends the header with a TAB when the path contains a space
            if ($line -match '^\+\+\+ b/(.+?)\t?$') {
                $current = $Matches[1]
                if (-not $hunks.ContainsKey($current)) { $hunks[$current] = @() }
            }
            continue
        }
        if ($current -and $line.StartsWith('@@')) {
            if ($line -match '@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@') {
                $start = [int]$Matches[1]
                $count = if ($Matches[2]) { [int]$Matches[2] } else { 1 }
                if ($count -eq 0) { continue }
                $hunks[$current] += [pscustomobject]@{ startLine = $start; endLine = $start + $count - 1 }
            }
        }
    }
    return $hunks
}

# Split a multi-file `git diff` output into { path -> full per-file diff body }.
# Each value includes its `diff --git` header so the caller can stream it back
# without having to rebuild one.
function Split-DiffByFile {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$DiffText)
    $files = @{}
    if (-not $DiffText) { return $files }
    $currentPath = $null
    $buf = [System.Collections.Generic.List[string]]::new()
    foreach ($line in $DiffText -split "`n") {
        if ($line.StartsWith('diff --git ')) {
            if ($currentPath) { $files[$currentPath] = ($buf -join "`n") }
            if ($line -match ' b/(.+)$') { $currentPath = $Matches[1] } else { $currentPath = $null }
            $buf = [System.Collections.Generic.List[string]]::new()
            [void]$buf.Add($line)
        } elseif ($currentPath) {
            [void]$buf.Add($line)
        }
    }
    if ($currentPath) { $files[$currentPath] = ($buf -join "`n") }
    return $files
}

# Conservative style scan used by diff-reader.ps1 (callable from parallel
# runspaces because it's defined here and _shared.ps1 is dot-sourced at the
# top of each one). Rules match what agent-rules.md → Agent Guardrails
# actually permits flagging — nothing speculative, nothing that conflicts
# with the repo's intentional column-aligned formatting.
#
#   trailing_whitespace    — line ending in spaces/tabs (including blank
#                            lines that contain only spaces/tabs).
#   three_plus_blank_lines — run of 3+ blank lines.
#   mixed_indent           — leading whitespace that starts with spaces and
#                            then has a tab. Tab-then-spaces is legitimate
#                            column alignment and is intentionally skipped.
#   misaligned_column      — a line in a column-aligned block (same leading
#                            tabs, `<type> <name>` or `<name> = <value>` shape,
#                            at least two lines padded with 2+ spaces) whose
#                            name or `=` column differs from the block's
#                            majority: a rename/retype that was not re-padded.
#                            The alignment itself is never flagged, only a
#                            line that breaks it (#5673, `=` since #6438).
function Find-StyleIssues {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Body)
    $findings = @()
    if (-not $Body) { return $findings }
    $lines = $Body -split "`n"
    $blankRunStart = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        $lineNo = $i + 1
        $isBlank = ($line -match '^\s*$')
        if ($isBlank) {
            if ($blankRunStart -lt 0) { $blankRunStart = $lineNo }
            if ($line.Length -gt 0) {
                $findings += [pscustomobject]@{ kind = 'trailing_whitespace'; line = $lineNo; snippet = $line }
            }
        } else {
            if ($blankRunStart -ge 0) {
                $runLen = $lineNo - $blankRunStart
                if ($runLen -ge 3) {
                    $findings += [pscustomobject]@{ kind = 'three_plus_blank_lines'; line = $blankRunStart; lineEnd = $lineNo - 1 }
                }
                $blankRunStart = -1
            }
            if ($line -match '[ \t]+$') {
                $findings += [pscustomobject]@{ kind = 'trailing_whitespace'; line = $lineNo; snippet = $Matches[0] }
            }
            if ($line -match '^ +\t') {
                $leadMatch = [regex]::Match($line, '^[ \t]+')
                $lead = if ($leadMatch.Success) { $leadMatch.Value } else { '' }
                $findings += [pscustomobject]@{ kind = 'mixed_indent'; line = $lineNo; snippet = $lead }
            }
        }
    }
    if ($blankRunStart -ge 0) {
        $runLen = $lines.Count - $blankRunStart + 1
        if ($runLen -ge 3) {
            $findings += [pscustomobject]@{ kind = 'three_plus_blank_lines'; line = $blankRunStart; lineEnd = $lines.Count }
        }
    }
    $findings += @(Find-MisalignedColumns -Lines $lines)
    return $findings
}

# Blocks of consecutive lines of one shape sharing the same leading tabs: `<type> <name><terminator>` (parameters,
# fields, locals), then `<name> = <value>` (initializers, assignments). A block counts as deliberately aligned when 2+
# of its lines pad the name (or the `=`) with 2+ spaces; a line whose column differs from the block's majority column is
# reported, once even when both shapes catch it. Anything else ends a block.
function Find-MisalignedColumns {
    param([Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Lines)
    $declaration = '^(\t*)(?!(?:where|return|throw|case|goto|yield|await|using|new)\s)(?!.*=>)([^\s/*:].*?)( +)([A-Za-z_@]\w*)\s*(,|\)|;|=.*|\{.*)?\s*$'
    $assignment  = '^(\t*)([A-Za-z_@][\w.]*)( +)(=)(?![=>]).*$'
    $found       = @(Find-MisalignedShape -Lines $Lines -Shape $declaration) + @(Find-MisalignedShape -Lines $Lines -Shape $assignment)
    return @($found | Group-Object line | ForEach-Object { $_.Group[0] } | Sort-Object line)
}

function Find-MisalignedShape {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Lines,
        [Parameter(Mandatory)][string]$Shape
    )
    $out        = @()
    $block      = [System.Collections.Generic.List[object]]::new()
    $prevIndent = $null

    for ($i = 0; $i -le $Lines.Count; $i++) {
        $m = if ($i -lt $Lines.Count) { [regex]::Match($Lines[$i].TrimEnd("`r"), $Shape) } else { $null }
        $indent = if ($m -and $m.Success) { $m.Groups[1].Value } else { $null }

        if ($null -eq $indent -or $indent -ne $prevIndent) {
            $out       += @(Get-BlockMisalignment -Block $block)
            $block.Clear()
        }
        $prevIndent = $indent
        if ($null -eq $indent) { continue }

        [void]$block.Add([pscustomobject]@{
            line = $i + 1
            col  = $indent.Length + $m.Groups[2].Value.Length + $m.Groups[3].Value.Length
            gap  = $m.Groups[3].Value.Length
            name = $m.Groups[4].Value
            text = $m.Value.Trim()
        })
    }
    return $out
}

function Get-BlockMisalignment {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$Block)
    # A 2-line block has no majority column. It counts as aligned when one line pads with 2+ spaces, and a name
    # column one or two off is drift: report the less-padded line (#6444 NIT006, `InterceptorsTests.cs:2318`).
    if ($Block.Count -eq 2) {
        $a, $b = $Block[0], $Block[1]
        $diff  = [Math]::Abs($a.col - $b.col)
        if ($diff -lt 1 -or $diff -gt 2)                           { return @() }
        if ($a.gap -lt 2 -and $b.gap -lt 2)                        { return @() }
        # A backing field beside its property hangs its `_` one column out on purpose (`_insert` over `Insert`).
        if ($diff -eq 1 -and ($a.name.StartsWith('_') -xor $b.name.StartsWith('_'))) { return @() }
        $off = if ($b.gap -le $a.gap) { $b } else { $a }
        return @([pscustomobject]@{ kind = 'misaligned_column'; line = $off.line; snippet = $off.text })
    }
    if ($Block.Count -lt 3)                                        { return @() }
    if (@($Block | Where-Object { $_.gap -ge 2 }).Count -lt 2)     { return @() }
    $mode = $Block | Group-Object col | Sort-Object Count -Descending | Select-Object -First 1
    if ($mode.Count -lt 2)                                         { return @() }
    return @($Block | Where-Object { $_.col -ne [int]$mode.Name } | ForEach-Object {
        [pscustomobject]@{ kind = 'misaligned_column'; line = $_.line; snippet = $_.text }
    })
}

# Fingerprint a per-file diff body so the same logical change across providers
# collapses to the same string. Focus is the *change* — added and removed
# lines only. Context lines are dropped so that two diffs with identical
# insertions/deletions but slightly different surrounding SQL still group.
#
# Normalisation applied to each +/- line's content, in this order:
#   1. drop SQL comment lines (`-- ...`). Per `baselines-repo-layout.md` the
#      first line of every SQL baseline is `-- <Provider> <ConfigurationName>`,
#      which varies per provider but carries no routing signal — leaving it in
#      the fingerprint fragments otherwise-identical EXISTS/IN cohorts into one
#      pattern per provider.
#   2. parameter prefixes `:p`/`@p`/`$1` → `?p`. Must run before alias
#      normalisation so the alias regex doesn't also devour param names.
#   3. short lowercase alias forms `t1` / `t_1` / `tbl1` / `c_2` / `x_1` /
#      `y1_1` → `ALIAS`. Lookbehind `(?<!\?)` excludes parameter names emitted
#      by step 2. The regex fires even *inside* quoted identifiers, so that a
#      DB2 `"c_2"` and an Oracle `c_2` both normalise toward the same token.
#   4. strip identifier quoting: `"foo"` / `` `foo` `` / `[foo]` → `foo`.
#      Running last unwraps anything that step 3 just turned into `"ALIAS"`,
#      so `"ALIAS"` and bare `ALIAS` compare equal regardless of whether the
#      provider dialect quotes identifiers.
#   5. trim trailing whitespace per line.
#
# Preamble (`diff --git`, `index`, `--- a/…`, `+++ b/…`), `@@` hunk headers,
# and all context lines are dropped entirely.
#
# Intentionally NOT normalised (would risk masking genuine divergence):
# paging syntax (TOP/LIMIT/FETCH/ROWNUM), boolean rendering, N-prefix on
# strings, case of SQL keywords.
function Get-DiffFingerprint {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Body)
    if (-not $Body) { return '' }
    $lines = $Body -split "`n"
    $out = [System.Collections.Generic.List[string]]::new()
    foreach ($line in $lines) {
        if ($line.Length -eq 0) { continue }
        $marker = $line[0]
        # Keep only added/removed lines. Skip preamble lines `--- a/…` /
        # `+++ b/…` which also start with a marker but carry paths.
        if ($marker -ne '+' -and $marker -ne '-') { continue }
        if ($line.StartsWith('--- ') -or $line.StartsWith('+++ ')) { continue }
        $content = $line.Substring(1)
        # Strip a leading UTF-8 BOM (U+FEFF). It prefixes line 1 of every
        # baseline file, and `\s` does not match U+FEFF, so without this the
        # comment-line drop below misses the BOM-prefixed header on line 1 —
        # leaking the per-provider `-- <Provider> <Config>` text into the
        # fingerprint and fragmenting otherwise-identical new-file (A-status)
        # cohorts into one pattern per provider.
        if ($content.Length -gt 0 -and $content[0] -eq [char]0xFEFF) { $content = $content.Substring(1) }
        # Drop SQL comment lines — baselines use `--` only for the
        # per-provider `-- <Provider> <Config>` header (carries no signal).
        if ($content -match '^\s*--') { continue }
        $content = [regex]::Replace($content, '[:@$]([A-Za-z_][A-Za-z0-9_]*|\d+)', '?$1')
        $content = [regex]::Replace($content, '(?<!\?)\b[a-z][a-z0-9]{0,3}_?\d+\b', 'ALIAS')
        # Drop the three identifier-quoting wrappers last. Their contents
        # (already alias-normalised where applicable) come out as plain
        # tokens that compare equal across providers that quote vs don't.
        $content = [regex]::Replace($content, '"([A-Za-z_][A-Za-z0-9_]*)"', '$1')
        $content = [regex]::Replace($content, '`([A-Za-z_][A-Za-z0-9_]*)`', '$1')
        $content = [regex]::Replace($content, '\[([A-Za-z_][A-Za-z0-9_]*)\]', '$1')
        $content = $content -replace '[ \t]+$',''
        # A blank line moving between statement blocks carries no SQL; hashing it splits otherwise-equal patterns.
        if ($content.Length -eq 0) { continue }
        [void]$out.Add("$marker$content")
    }
    return ($out -join "`n")
}

# Short stable hash of an arbitrary string. Used as a grouping key; cryptographic
# strength isn't required. Returns first 16 hex chars of SHA1 (collisions are
# vanishingly unlikely for the cardinalities we group over).
function Get-ShortHash {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try {
        $hashBytes = $sha.ComputeHash($bytes)
    } finally {
        $sha.Dispose()
    }
    $sb = [System.Text.StringBuilder]::new(16)
    for ($i = 0; $i -lt 8; $i++) { [void]$sb.AppendFormat('{0:x2}', $hashBytes[$i]) }
    return $sb.ToString()
}

# Truncate a string to at most `MaxBytes` UTF-8 bytes, backing up to the nearest
# valid code-point boundary so the returned string never contains U+FFFD from a
# mid-sequence cut. A naive byte-slice-then-decode round-trip produces replacement
# characters whenever the cut lands inside a multi-byte sequence, which breaks
# downstream snippet matching and looks corrupted in review output.
#
# Algorithm: in UTF-8, continuation bytes match the pattern 10xxxxxx (high bits
# 0b10, mask 0xC0 → 0x80). The first byte of the NEXT code point after the cut
# must NOT be a continuation byte. Walk $cut backwards while bytes[$cut] is a
# continuation, then return bytes[0..cut-1].
function Get-Utf8SafeTruncate {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text, [Parameter(Mandatory)][int]$MaxBytes)
    if ($MaxBytes -le 0) { return '' }
    if (-not $Text) { return '' }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    if ($bytes.Length -le $MaxBytes) { return $Text }
    $cut = $MaxBytes
    while ($cut -gt 0 -and ($bytes[$cut] -band 0xC0) -eq 0x80) {
        $cut--
    }
    return [System.Text.Encoding]::UTF8.GetString($bytes, 0, $cut)
}

function Test-RangeInHunks {
    param($Hunks, [int]$Line, $LineEnd)
    if (-not $Hunks -or $Hunks.Count -eq 0) { return $false }
    $a = $Line
    $b = if ($null -ne $LineEnd -and (Test-IsInteger $LineEnd) -and [long]$LineEnd -ge $Line) { [int]$LineEnd } else { $Line }
    foreach ($h in $Hunks) {
        if ($a -le $h.endLine -and $b -ge $h.startLine) { return $true }
    }
    return $false
}

# -- PR <-> issue pairing (shared by release-notes-audit, release-notes-draft,
#    milestone-consistency) ------------------------------------------------------

# Issue references in a PR body via Fixes/Closes/Resolves #N patterns.
# Case-insensitive, single or multi-word verb. The closing-keyword set matches
# GitHub's own auto-close grammar (fix/fixes/fixed, close/closes/closed,
# resolve/resolves/resolved).
$script:IssueRefRx = '(?im)\b(?:fix(?:es|ed)?|close[ds]?|resolve[ds]?)\s+#(?<n>\d+)\b'

function Get-IssueRefsFromBody {
    param([string]$Body)
    if (-not $Body) { return @() }
    $refs = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($m in [regex]::Matches($Body, $script:IssueRefRx)) {
        [void]$refs.Add([int]$m.Groups['n'].Value)
    }
    return @($refs)
}

# Combine both linkage signals for a PR object (from `gh pr ... --json
# closingIssuesReferences,body`): the GraphQL `closingIssuesReferences` field
# plus the body-regex above. Returns @(int...) of unique referenced issue
# numbers. Callers filter to milestone membership themselves.
function Get-PrLinkedIssues {
    param($Pr)
    $refs = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($ci in @($Pr.closingIssuesReferences)) {
        if ($ci.number) { [void]$refs.Add([int]$ci.number) }
    }
    foreach ($n in (Get-IssueRefsFromBody -Body $Pr.body)) {
        [void]$refs.Add($n)
    }
    return @($refs)
}

# Whole-token #N match — avoids matching #1234 against #12345 or partial anchor
# ids. Negative lookbehind on word chars, negative lookahead on digits.
function Test-MentionsRef {
    param([string]$Text, [int]$N)
    if (-not $Text -or -not $N) { return $false }
    return [regex]::IsMatch($Text, "(?<![\w])#$N(?!\d)")
}

# kb-areas.md glob dialect: `**/` = any directory depth, `**` = anything, `*` = within one segment,
# trailing `/` = whole subtree. Parenthesised notes after a glob are ignored (they sit outside the backticks).
function ConvertTo-KbGlobRegex([string]$Glob) {
    $g = $Glob.Trim().TrimStart('/').Replace('\', '/')
    $r = [regex]::Escape($g) -replace '\\\*\\\*/', '(?:.*/)?' -replace '\\\*\\\*', '.*' -replace '\\\*', '[^/]*' -replace '\\\?', '.'
    if ($g.EndsWith('/')) { $r += '.*' }
    '^' + $r + '$'
}

# Parses the area table (column 1 = code, column 2 = backticked globs) and the "Excluded paths" list of
# kb-areas.md. OwnerOrder is the single-owner precedence: specific areas alphabetically, then the catch-alls
# INTERNAL-API, LINQ, CORE -- so a path matched by several areas belongs to the most specific one.
function Read-KbAreas([string]$AreasFile) {
    $lines = Get-Content $AreasFile
    $areas = [ordered]@{}
    foreach ($l in $lines) {
        if ($l -notmatch '^\|\s*`([A-Z0-9-]+)`\s*\|([^|]*)\|') { continue }
        $globs = [regex]::Matches($Matches[2], '`([^`]+)`') | ForEach-Object { $_.Groups[1].Value }
        $areas[$Matches[1]] = @($globs | ForEach-Object { ConvertTo-KbGlobRegex $_ })
    }
    $excluded = @()
    $inExcl = $false
    foreach ($l in $lines) {
        if ($l -match '^## Excluded paths') { $inExcl = $true; continue }
        if ($inExcl -and $l -match '^## ') { break }
        if ($inExcl) { $excluded += [regex]::Matches($l, '`([^`]+)`') | ForEach-Object { ConvertTo-KbGlobRegex $_.Groups[1].Value } }
    }
    $catchAll = @('INTERNAL-API', 'LINQ', 'CORE')
    $ownerOrder = @(@($areas.Keys | Where-Object { $_ -notin $catchAll } | Sort-Object) + @($catchAll | Where-Object { $areas.Contains($_) }))
    [pscustomobject]@{ Areas = $areas; Excluded = $excluded; OwnerOrder = $ownerOrder }
}

# Every area whose globs match the repo-relative path (empty when none does).
function Get-KbAreaHits($Kb, [string]$Path) {
    @($Kb.Areas.Keys | Where-Object { $k = $_; @($Kb.Areas[$k] | Where-Object { $Path -match $_ }).Count -gt 0 })
}

# For parallel fan-out inside a script, dot-source this file again from within
# the `ForEach-Object -Parallel` scriptblock so `Invoke-Gh` / `Invoke-Git` etc.
# are available. The script's own `$PSScriptRoot` should be captured into the
# parallel block with `$using:`:
#
#     $root = $PSScriptRoot
#     $items | ForEach-Object -ThrottleLimit 8 -Parallel {
#         . "$using:root/_shared.ps1"
#         Invoke-Git @('show', "$using:headRef:$_")
#     }
#
# Use forward slashes in the dot-source path — backslashes are literal
# characters in filenames on Linux/macOS and the lookup fails there.
