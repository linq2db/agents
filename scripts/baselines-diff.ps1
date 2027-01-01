#!/usr/bin/env pwsh
<#
One-shot baselines diff reader for the `baselines-reviewer` subagent.

Why this wrapper exists
-----------------------
Baselines lives in a sibling clone at `../linq2db.baselines`. The reviewer
needs the changed-file list, the per-file diff body, and the path parsed
into `(provider, test, params)` per the grammar in
`.claude/docs/baselines-repo-layout.md`. Running that as raw Bash fires
`git -C ../linq2db.baselines …` once per file, each triggering its own
permission prompt. This script answers everything in one call:

    Bash(pwsh -NoProfile -File .claude/scripts/baselines-diff.ps1 *)

Input — two forms (preferred first)
-----------------------------------

(1) Named parameters (preferred — single allowlist-friendly command line):

      pwsh -NoProfile -File .claude/scripts/baselines-diff.ps1 -Pr 5414

    Optional named parameters:
      -BaselinesPath <path>     — default "../linq2db.baselines", else the primary
                                  clone's sibling (so it also resolves from a worktree)
      -Branch <name>            — default "baselines/pr_<pr>"
      -BaseRef <ref>            — default "origin/master"
      -MaxDiffBytes <int>       — per-file diff truncation; 0 = no limit
      -Fetch                    — switch; fetch the baselines branch before diffing
      -BaselineOwner <name>     — owner of baselines repo on GitHub
      -BaselineRepo <name>      — baselines repo name on GitHub
      -HeadRef <ref>            — default "origin/pr/<pr>"; the PR head in the linq2db
                                  checkout the script runs from, for the orphan check
      -OutFile <path>           — write the JSON (often several MB) there and print one
                                  summary line instead: { ok, outFile, bytes, status,
                                  branchTip, counts, testGroups, patterns, orphans,
                                  branchWriteWindow }

    Projection mode (reads a prior -OutFile result; no git, no fetch; prints text). The
    -OutFile JSON is a single multi-MB line that Read / Grep cannot page; read it this way:
      -From <path>              — the -OutFile JSON to read
      -Select <spec>            — digest: header (branch and base tips, counts, review and
                                  compare URLs, write window), then every pattern grouped
                                  deleted / modified / added, one line each:
                                  testBase | providerCount | [archetypes] | patternHash
                                  | netDelta | lastWritten, plus its providers, families
                                  of 3+ collapsed to `Family.* (n)`.
                                  regressionCandidates | sizeOutliers | archetype:<name>
                                  | testBase:<regex>: one line per pattern:
                                  testBase | sampleProvider | providerCount | sampleStatus
                                  | [archetypes] | patternHash
                                  statements | statements:<testBase regex>: each distinct
                                  INSERT / UPDATE / DELETE / MERGE command of the ADDED files
                                  once, on one line, with its tests and providers. Identifier
                                  quoting, literals and parameter names don't count as a
                                  difference. `[reads its target]` marks an INSERT that also
                                  selects from the table it fills: legitimate for a copy
                                  within one table, wrong for a plain Value insert. Modified
                                  files hold no whole command: read them with digest
                                  -WithDiff. (#6863: 1,207 added files, about 230 commands)
      -WithDiff                 — with -Select, also the sample's +/- lines
      -MaxDiffLines <int>       — cap on -WithDiff lines per pattern; 0 = no cap. Default 12
                                  for digest, no cap otherwise
      -CompareTo <path>         — a second -OutFile JSON; prints archetype hits gained
                                  and lost from it to -From (gate for an archetype edit)

    Own-set compare mode (with -Pr; no gh):
      -CompareTips <old>,<new>  — has the PR's own baselines set changed between two tips of
                                  its branch? Per tip: merge-base with -BaseRef, then path and
                                  new blob from `git diff --raw --no-renames <merge-base> <tip>`.
                                  A moved tip often only rebased onto baselines master, and a
                                  tip-to-tip diff then shows other PRs' files (#6438). Prints
                                  { status = "compared", old/new = { tip, mergeBase, files },
                                  differenceCount, differences[] = { path, old, new },
                                  changePatterns[], withoutDiff[] }; a blob of all zeros
                                  means the PR doesn't change the file on that side.
                                  Empty differences: nothing new to read.
                                  `changePatterns` groups the differing files by test and
                                  normalised old-to-new SQL change, as below, plus
                                  `fileCount`. `withoutDiff` names files that are the same
                                  at both tips although the PR's set differs (master took
                                  the change over). With -OutFile, read every change with
                                  -From <path> -Select digest -WithDiff -MaxDiffLines 0
                                  instead of diffing the blob pairs (#6749: 108 files).

    Pass a Windows path through -BaselinesPath, never through the stdin JSON: its
    backslashes are JSON escapes, and the call dies with "Bad JSON escape sequence".

(2) Stdin JSON (legacy, still accepted — heredoc form). JSON manifest shape:

      {
        "baselinesPath":  "../linq2db.baselines",   // optional, default
        "pr":             5414,                      // required, used to derive branch
        "branch":         "baselines/pr_5414",       // optional, default "baselines/pr_<pr>"
        "baseRef":        "origin/master",           // optional
        "maxDiffBytes":   16384,                     // optional — per-file diff truncation; 0 = no limit
        "fetch":          false,                     // optional, default false — caller already fetched
        "baselineOwner":  "linq2db",                 // optional — owner of baselines repo on GitHub
        "baselineRepo":   "linq2db.baselines",       // optional — baselines repo name on GitHub
        "headRef":        "origin/pr/5414",          // optional — PR head for the orphan check
        "outFile":        ".build/.agents/pr5414-baselines-diff.json"  // optional — see -OutFile
      }

Output (stdout, single JSON object): { status, pr, branch, baseRef,
branchTip, baseTip, baselineRepo, baselineBranchUrl, baselineCompareUrl,
baselineReview, counts, summary, testGroupSummary[], changePatterns[],
sizeOutliers[], regressionCandidates[], orphanCheck, orphans[], sql[],
metrics[], unknown[], testGroups }.
`status` is `changed`, `empty` (the branch exists but changes no file against the merge-base:
nothing to review, same fields as `changed`) or `branch_missing`. When
status == "branch_missing", only the header fields plus an all-zero
`counts` are emitted; the rest are omitted.
  `branchTip` — { sha, committed }: the commit of `origin/<branch>` this run
    diffed, resolved once; every git call reads it and `baseTip.sha` instead of
    the ref names. Pin spot reads to it (`git show <branchTip.sha>:<path>`): the
    clone is shared across sessions, and another session's fetch moves the ref.
  `baseTip` — { sha }: the commit `baseRef` resolved to.
  `baselineRepo` — "owner/name" of the baselines repo on GitHub.
  `baselineBranchUrl` — https://github.com/<repo>/tree/<branch>.
  `baselineCompareUrl` — compare view master...branch.
  `baselineReview` — metadata on the baselines repo PR for this branch, or
    null when none exists / gh lookup failed. Shape:
    { number, state, url, title }. Prefers the open PR; falls back to the
    most recently updated closed/merged PR for branch history.
  `summary` — bucket sizes + sorted provider / TFM lists:
    { sqlCount, metricsCount, unknownCount, testGroupCount,
      providers:[...], tfms:[...] }.
  `testGroupSummary` — one entry per logical test, sorted by entry count desc
    then provider count desc then test name asc:
    [{ test, providerCount, entryCount }, ...]. Lets the caller rank groups
    without reading the full `testGroups` map.
  `changePatterns` — SQL entries grouped by (testBase, normalisedDiffHash).
    One entry per distinct change pattern; providers sharing that pattern are
    rolled up into a list. Sorted by providerCount desc, then testBase asc.
    Each entry: { testBase, patternHash, providerCount, providers[],
    sampleProvider, samplePath, sampleDiff, sampleDiffTruncated,
    sampleStatus, sampleUrl, status }.
    Fingerprint is computed from +/- lines only (context dropped) after
    normalising identifier quoting, parameter prefixes, and short alias
    forms — see `Get-DiffFingerprint` in `_shared.ps1`. Divergent providers
    on the same test surface as separate entries with the same `testBase`,
    which is the signal to compare samples manually. Each entry also
    carries `sampleStatus` (the first-seen git status: A/M/D/...) and
    `sampleUrl` (GitHub blob URL on the baselines branch, or null when the
    sample entry is a deletion).
  `testGroups[key]` — gains `providerCount` / `entryCount` alongside the full
    `providers` and `entries` arrays so a consumer that already holds the map
    doesn't need to re-count.
  `sizeOutliers` — top-20 patterns ranked by absolute net byte delta. Surfaces
    tests whose PR shape grew (or shrank) dramatically vs master, including
    single-provider rare patterns the providerCount-sorted main list hides.
    Threshold: include a pattern if `|netDelta| >= 200` bytes OR an extreme
    `growthRatio` — `>= 3.0` for growth, or `<= 0.33` for shrink (the latter
    only when `removedBytes > 0`, so single-line additions don't trivially
    flag). Each entry mirrors the `changePatterns[]` row plus `netDelta`,
    `addedBytes`, `removedBytes`, `growthRatio`, `addedLines`, `removedLines`,
    `regressionArchetypes`.
  `regressionCandidates` — every pattern where the heuristic archetype scan
    flagged at least one suspect shape on the + side that doesn't appear on
    the - side. Archetypes:
      `nested-<func>` — LCase/Lower/Coalesce/Trim wrap around itself.
      `literal-is-null` — testing a SqlValue literal for NULL.
      `subtract-vs-zero` — `x - n <op> 0` algebraic identity not folded.
      `concat-is-null-not-pushed-down` — `(col + literal) IS NULL` not pushed
        to `col IS NULL`.
      `new-case-when-is-null` — null-propagation CASE scaffold bolted on.
      `coalesce-around-literal-fn` — Coalesce wrap around a function call
        whose args are all numeric/string literals (typically annotation-
        driven, validate with user rather than auto-suspect).
      `expression-replaced-by-operands` — a CASE/IIF on the - side replaced by
        the bare columns it chose between. The only archetype for SQL getting
        *simpler*: the work moved to the client, which changes what DISTINCT
        sees and leaves a predicate untranslatable.
      `null-routing-changed` — a column bare on the - side wrapped as
        `Coalesce(col, <literal>)` (or Nvl / IfNull / IsNull, IIF(col IS NULL,
        lit, col), CASE WHEN col IS NULL THEN lit ELSE col END) on the + side. Equal for some predicates
        and not others when the column comes from a missing outer-joined row.
    The reviewer must classify each — suspect or expected-with-rationale —
    before returning. No cap; the list is the worklist.
  Each `changePatterns[]` entry also carries `sizeMetrics` (the per-pattern
    byte/line deltas) and `regressionArchetypes` (string array of archetype
    names, empty when none fired).
  `lastWritten` / `oldestWritten` — on each `changePatterns[]` entry, the newest
    and oldest time a run wrote one of the pattern's files on the branch;
    `lastWritten` on each `sql[]` entry too. Author time: a replayed (rebased)
    run commit keeps its run's author time but takes a new committer time. A
    file older than the PR head's last code commit describes SQL the head may no
    longer emit. `summary.branchWriteWindow` = { first, last } over the branch.
  `orphans` — test groups whose method name no longer occurs anywhere under
    `Tests/` at `orphanCheck.headRef`: renamed or deleted tests, whose files no
    run will rewrite. Each entry: { test, entryCount, providerCount, statuses,
    samplePath, sampleUrl, lastWritten }. Checked by name in the linq2db
    checkout the script runs from (any language, any file), so a changed
    signature under the same name is not caught. `orphanCheck` = { headRef, ok,
    methodsChecked, error }; when the head ref does not resolve, `ok` is false
    and `orphans` is empty. The -OutFile summary line and the digest header then print
    `not checked: <error>` in place of the count, because 0 would read as "none". (#6277)

Exit codes
----------
  0 = success
  1 = hard failure
#>

param(
    [int]$Pr = 0,
    [string]$BaselinesPath,
    [string]$Branch,
    [string]$BaseRef,
    [int]$MaxDiffBytes = -1,
    [switch]$Fetch,
    [string]$BaselineOwner,
    [string]$BaselineRepo,
    [string]$HeadRef,
    [string]$ManifestFile,
    [string]$OutFile,
    [string]$From,
    [string]$Select,
    [string]$CompareTo,
    [switch]$WithDiff,
    [int]$MaxDiffLines = -1,
    [string[]]$CompareTips
)

$global:ScriptBaseName = 'baselines-diff'
. "$PSScriptRoot/_shared.ps1"

# Projection mode: read a prior -OutFile result instead of diffing. The file is
# one multi-MB JSON line that Grep / Read cannot page through, so readers kept
# writing throwaway scripts to project it.
if ($From) {
    if (-not (Test-Path -LiteralPath $From)) { Exit-WithError "-From file not found: $From" }
    if (-not $Select -and -not $CompareTo) { Exit-WithError '-From needs -Select and/or -CompareTo' }
    $doc = Get-Content -Raw -LiteralPath $From | ConvertFrom-Json
    $lineCap = if ($MaxDiffLines -ge 0) { $MaxDiffLines } elseif ($Select -eq 'digest') { 12 } else { 0 }

    function Get-PatternKey($p) { "$($p.testBase) | $($p.sampleProvider) | $($p.patternHash)" }
    function Format-SampleDiff($p) {
        if (-not ($WithDiff -and $p.sampleDiff)) { return }
        $lines = @($p.sampleDiff -split "`n" | Where-Object { $_ -match '^[-+]' -and $_ -notmatch '^(\+\+\+|---) ' })
        $shown = if ($lineCap -gt 0) { @($lines | Select-Object -First $lineCap) } else { $lines }
        $shown | ForEach-Object { "    $($_.TrimEnd("`r"))" }
        if ($shown.Count -lt $lines.Count) { "    ... $($lines.Count - $shown.Count) more line(s): -Select 'testBase:<regex>' -WithDiff -MaxDiffLines 0" }
    }
    function Format-Pattern($p) {
        "$($p.testBase) | $($p.sampleProvider) | $($p.providerCount) | $($p.sampleStatus) | [$(@($p.regressionArchetypes) -join ',')] | $($p.patternHash)"
        Format-SampleDiff $p
    }
    # ConvertFrom-Json turns ISO timestamps into DateTime values of mixed kinds, which print in local culture and zone.
    function Format-When($v) {
        if ($v -is [datetime] -or $v -is [datetimeoffset]) { return $v.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
        return [string]$v
    }
    # A provider family of three or more collapses to `Family.* (n)`: the full list is in the JSON.
    function Format-Providers($p, [int]$total) {
        $names = @($p.providers)
        if ($total -gt 0 -and $names.Count -eq $total) { return "every touched provider ($total)" }
        $parts = foreach ($g in ($names | Group-Object { ($_ -split '\.')[0] } | Sort-Object Name)) {
            if ($g.Count -gt 2) { "$($g.Name).* ($($g.Count))" } else { $g.Group }
        }
        return (@($parts) -join ', ')
    }

    if ($doc.status -eq 'compared') {
        if ($CompareTo -or $Select -match '^(regressionCandidates|sizeOutliers|statements)') { Exit-WithError 'a -CompareTips result has only: digest | archetype:<name> | testBase:<regex>' }
        if ($null -eq $doc.PSObject.Properties['changePatterns']) { Exit-WithError 'this -CompareTips result predates changePatterns, rerun it' }
        if ($Select -eq 'digest') {
            "# $($doc.branch): $($doc.old.tip) ($($doc.old.files) files) -> $($doc.new.tip) ($($doc.new.files) files)"
            "# differences=$($doc.differenceCount) patterns=$(@($doc.changePatterns).Count) withoutDiff=$(@($doc.withoutDiff).Count)"
            foreach ($path in @($doc.withoutDiff)) { "#   no diff between the tips: $path" }
            '## testBase | fileCount | providerCount | sampleStatus | [archetypes] | patternHash | netDelta'
            foreach ($p in @($doc.changePatterns)) {
                "$($p.testBase) | $($p.fileCount) | $($p.providerCount) | $($p.sampleStatus) | [$(@($p.regressionArchetypes) -join ',')] | $($p.patternHash) | $($p.sizeMetrics.netDelta)"
                "    $(Format-Providers $p 0)"
                Format-SampleDiff $p
            }
            return
        }
    }

    # The whole branch on one screen: header, then every pattern grouped by status, deletions and modifications first.
    if ($Select -eq 'digest') {
        $tip = if ($doc.branchTip) { "@ $($doc.branchTip.sha) (committed $(Format-When $doc.branchTip.committed))" } else { '@ <tip not recorded: the -OutFile predates branchTip, rerun the diff>' }
        $base = if ($doc.baseTip) { "@ $($doc.baseTip.sha)" } else { '' }
        "# $($doc.branch) $tip vs $($doc.baseRef) $base"
        "# status: $($doc.status)"
        if ($doc.status -eq 'empty' -and $doc.baselineReview) { "# review: $($doc.baselineRepo)#$($doc.baselineReview.number) $($doc.baselineReview.state) $($doc.baselineReview.url)" }
        if ($doc.status -ne 'changed') { return }
        $c = $doc.counts
        $s = $doc.summary
        "# files: added=$($c.added) modified=$($c.modified) deleted=$($c.deleted) renamed=$($c.renamed) other=$($c.other) | sql=$($s.sqlCount) metrics=$($s.metricsCount) unknown=$($s.unknownCount)"
        "# testGroups=$($s.testGroupCount) patterns=$(@($doc.changePatterns).Count) regressionCandidates=$(@($doc.regressionCandidates).Count) sizeOutliers=$(@($doc.sizeOutliers).Count) orphans=$(if ($doc.orphanCheck -and -not $doc.orphanCheck.ok) { "not checked: $($doc.orphanCheck.error)" } else { $s.orphanCount })"
        if ($doc.baselineReview) { "# review: $($doc.baselineRepo)#$($doc.baselineReview.number) $($doc.baselineReview.state) $($doc.baselineReview.url)" }
        "# compare: $($doc.baselineCompareUrl)"
        "# written: $(Format-When $s.branchWriteWindow.first) .. $(Format-When $s.branchWriteWindow.last)"
        $total = @($s.providers).Count
        $sections = [ordered]@{ D = 'deleted'; M = 'modified'; A = 'added'; '?' = 'other' }
        $byStatus = @($doc.changePatterns) | Group-Object { $k = ([string]$_.sampleStatus).Substring(0, 1); if ($sections.Contains($k)) { $k } else { '?' } } -AsHashTable
        foreach ($k in $sections.Keys) {
            if (-not $byStatus -or -not $byStatus.ContainsKey($k)) { continue }
            ''
            "## $($sections[$k]): $($byStatus[$k].Count) pattern(s) - testBase | providerCount | [archetypes] | patternHash | netDelta | lastWritten"
            foreach ($p in $byStatus[$k]) {
                "$($p.testBase) | $($p.providerCount) | [$(@($p.regressionArchetypes) -join ',')] | $($p.patternHash) | $($p.sizeMetrics.netDelta) | $(Format-When $p.lastWritten)"
                "    $(Format-Providers $p $total)"
                Format-SampleDiff $p
            }
        }
        return
    }

    # The added files as distinct commands. A pattern compares whole files, so one new test over seventy providers gives
    # dozens of patterns that repeat the same few commands.
    if ($Select -match '^statements(:(?<rx>.+))?$') {
        $rx = if ($Matches['rx']) { $Matches['rx'] } else { '.' }
        $writes = '(?m)^\s*(INSERT|UPDATE|DELETE|MERGE|UPSERT|REPLACE|ALTER TABLE .+\s(UPDATE|DELETE))\b'
        $picked = @($doc.sql | Where-Object { ($_.namespace ? "$($_.namespace)." : '') + "$($_.class).$($_.method)" -match $rx })
        $added = @($picked | Where-Object { $_.status -eq 'A' })
        $shapes = [ordered]@{}
        $commands = 0
        $without = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $added) {
            $body = (@($s.diff -split "`n" | Where-Object { $_.StartsWith('+') -and -not $_.StartsWith('+++ ') } | ForEach-Object { $_.Substring(1).TrimEnd("`r").TrimStart([char]0xFEFF) }) -join "`n")
            # every command starts with a `-- <provider> <dialect>` line
            $found = @([regex]::Split($body, "(?m)^(?=-- $([regex]::Escape($s.provider))\b)") | Where-Object { $_ -match $writes })
            if ($found.Count -eq 0) { $without.Add($s.path); continue }
            foreach ($command in $found) {
                $commands++
                $sqlText = $command -replace '(?m)^(-- .*|DECLARE\s.*|SET\s{2,}\S+\s*=.*)$', ''
                $line = ($sqlText -replace '[\[\]"`]', '' -replace '\s+', ' ').Trim()
                $key = $line -replace "(?<!\w)[NEU]?'(?:[^']|'')*'u?", "'?'" -replace '(?<![\w@:])[@:$](?!CTE_)\w+', '@p' -replace '(?<![\w.])\d+(\.\d+)?\b', '#'
                if (-not $shapes.Contains($key)) {
                    $selfRead = $false
                    if ($line -match '\bINSERT INTO (?<target>\S+)(?<rest>.*)$') {
                        $selfRead = $Matches['rest'] -match "\b(FROM|JOIN) $([regex]::Escape($Matches['target']))(?![\w.])"
                    }
                    $shapes[$key] = @{ sample = $line; selfRead = $selfRead; count = 0; providers = [System.Collections.Generic.SortedSet[string]]::new(); tests = [System.Collections.Generic.SortedSet[string]]::new() }
                }
                $shape = $shapes[$key]
                $shape.count++
                [void]$shape.providers.Add($s.provider)
                [void]$shape.tests.Add("$($s.class).$($s.method)")
            }
        }
        $truncated = @($added | Where-Object { $_.diffTruncated })
        "# added files=$($added.Count) commands=$commands distinct=$($shapes.Count) readsItsTarget=$(@($shapes.Values | Where-Object { $_.selfRead }).Count) | not covered: $($picked.Count - $added.Count) file(s) not added (digest -WithDiff), $($without.Count) without a write command, $($truncated.Count) truncated (rerun the diff with -MaxDiffBytes 0)"
        foreach ($path in $without) { "#   no write command: $path" }
        foreach ($s in $truncated) { "#   truncated: $($s.path)" }
        foreach ($shape in ($shapes.Values | Sort-Object { @($_.tests)[0] }, { $_.sample })) {
            "## $(@($shape.tests) -join ', ') | $(Format-Providers $shape 0) | $($shape.count)$(if ($shape.selfRead) { ' [reads its target]' })"
            $shape.sample
        }
        return
    }

    if ($Select) {
        $rows = switch -Regex ($Select) {
            '^regressionCandidates$' { @($doc.regressionCandidates) }
            '^sizeOutliers$'         { @($doc.sizeOutliers) }
            '^archetype:(.+)$'       { $a = $Matches[1]; @($doc.changePatterns | Where-Object { @($_.regressionArchetypes) -contains $a }) }
            '^testBase:(.+)$'        { $rx = $Matches[1]; @($doc.changePatterns | Where-Object { $_.testBase -match $rx }) }
            default { Exit-WithError "-Select: expected digest | statements[:<regex>] | regressionCandidates | sizeOutliers | archetype:<name> | testBase:<regex>, got '$Select'" }
        }
        "# $($rows.Count) pattern(s): testBase | sampleProvider | providerCount | sampleStatus | [archetypes] | patternHash"
        $rows | ForEach-Object { Format-Pattern $_ }
    }

    if ($CompareTo) {
        if (-not (Test-Path -LiteralPath $CompareTo)) { Exit-WithError "-CompareTo file not found: $CompareTo" }
        $prior = Get-Content -Raw -LiteralPath $CompareTo | ConvertFrom-Json
        $hits = { param($d) $h = @{}; foreach ($p in $d.changePatterns) { foreach ($a in @($p.regressionArchetypes)) { $h["$a :: $(Get-PatternKey $p)"] = 1 } }; $h }
        $now = & $hits $doc
        $was = & $hits $prior
        "# archetype hits: prior=$($was.Count) current=$($now.Count)"
        '# gained:'
        $now.Keys | Where-Object { -not $was.ContainsKey($_) } | Sort-Object
        '# lost:'
        $was.Keys | Where-Object { -not $now.ContainsKey($_) } | Sort-Object
    }
    return
}

# Parse an SQL baseline path per .claude/docs/baselines-repo-layout.md.
# Shape: <Provider>/<ns1>/.../<ClassName>/<full.ns.Class>.<Method>(<params>).sql
# Returns $null for paths that don't fit (flagged as unknown).
function ConvertFrom-SqlPath {
    param([string]$p)
    if (-not $p.EndsWith('.sql')) { return $null }
    $slashIdx = $p.IndexOf('/')
    if ($slashIdx -le 0) { return $null }
    $provider = $p.Substring(0, $slashIdx)
    $rest = $p.Substring($slashIdx + 1)

    $lastSlash = $rest.LastIndexOf('/')
    if ($lastSlash -lt 0) { return $null }
    $filename = $rest.Substring($lastSlash + 1)

    # A parameterized fixture names its arguments before the method — `Ns.Class(False).Method(Provider).sql` — so
    # the first `(` belongs to the class; splitting there would fold every method of the fixture into one testBase.
    $fixture = [regex]::Match($filename, '^(?<cls>[^()]+)(?<fix>\([^()]*\))\.(?<method>[^.()]+)\((?<params>.*)\)')
    if ($fixture.Success) {
        $method    = $fixture.Groups['method'].Value
        $paramsRaw = $fixture.Groups['params'].Value
        $clsPlain  = $fixture.Groups['cls'].Value
        $classFQN  = $clsPlain + $fixture.Groups['fix'].Value
        $classDot  = $clsPlain.LastIndexOf('.')
        $className = if ($classDot -lt 0) { $classFQN } else { $classFQN.Substring($classDot + 1) }
        $namespace = if ($classDot -lt 0) { '' } else { $clsPlain.Substring(0, $classDot) }
    }
    else {
        $openParen = $filename.IndexOf('(')
        $closeParen = $filename.LastIndexOf(')')
        if ($openParen -lt 0 -or $closeParen -lt 0 -or $closeParen -lt $openParen) { return $null }
        $before = $filename.Substring(0, $openParen)
        $paramsRaw = $filename.Substring($openParen + 1, $closeParen - $openParen - 1)

        $lastDot = $before.LastIndexOf('.')
        if ($lastDot -lt 0) { return $null }
        $method = $before.Substring($lastDot + 1)
        $classFQN = $before.Substring(0, $lastDot)
        $classDot = $classFQN.LastIndexOf('.')
        $className = if ($classDot -lt 0) { $classFQN } else { $classFQN.Substring($classDot + 1) }
        $namespace = if ($classDot -lt 0) { '' } else { $classFQN.Substring(0, $classDot) }
    }

    # Statement form — PS unwraps @() in a single-expression if/else into $null.
    $params = @()
    if ($paramsRaw.Length -gt 0) {
        $params = @(($paramsRaw -split ',') | ForEach-Object { $_.Trim() })
    }

    return [pscustomobject]@{
        provider = $provider
        namespace = $namespace
        class = $className
        method = $method
        params = $params
        testKey = "$classFQN.$method($paramsRaw)"
        testBase = "$classFQN.$method"
    }
}

# Metrics baselines: <TFM>/<Provider>.<OS>.Metrics.txt.
function ConvertFrom-MetricsPath {
    param([string]$p)
    if (-not $p.EndsWith('.Metrics.txt')) { return $null }
    $parts = $p -split '/'
    if ($parts.Length -ne 2) { return $null }
    $tfm = $parts[0]
    $basename = $parts[1].Substring(0, $parts[1].Length - '.Metrics.txt'.Length)
    $lastDot = $basename.LastIndexOf('.')
    if ($lastDot -lt 0) { return $null }
    $os = $basename.Substring($lastDot + 1)
    $provider = $basename.Substring(0, $lastDot)
    return [pscustomobject]@{ tfm = $tfm; provider = $provider; os = $os }
}

function Get-TruncatedDiff {
    param([string]$body, [int]$limit)
    if (-not $limit -or $limit -le 0) { return @{ body = $body; truncated = $false } }
    $totalBytes = [System.Text.Encoding]::UTF8.GetByteCount($body)
    if ($totalBytes -le $limit) { return @{ body = $body; truncated = $false } }
    $cut = Get-Utf8SafeTruncate -Text $body -MaxBytes $limit
    return @{
        body = "$cut`n… [truncated; total $totalBytes bytes, showing first $limit]"
        truncated = $true
    }
}

# Split a unified diff body into added / removed line text (drops @@ headers
# and context lines). Used by the size-metric and archetype detectors below.
function Split-DiffSides {
    param([string]$Diff)
    $added = New-Object System.Collections.Generic.List[string]
    $removed = New-Object System.Collections.Generic.List[string]
    if (-not $Diff) { return @{ added = ''; removed = '' } }
    foreach ($line in ($Diff -split "`n")) {
        if ($line.Length -eq 0) { continue }
        $c = $line[0]
        if ($c -eq '+' -and -not $line.StartsWith('+++')) {
            $added.Add($line.Substring(1)) | Out-Null
        } elseif ($c -eq '-' -and -not $line.StartsWith('---')) {
            $removed.Add($line.Substring(1)) | Out-Null
        }
    }
    return @{
        added       = ($added -join "`n")
        removed     = ($removed -join "`n")
        addedLines  = $added.Count
        removedLines = $removed.Count
    }
}

# Per-pattern size deltas. Net byte / line growth from master to PR. Used to
# rank `sizeOutliers[]` so single-test SQL blowups (e.g. 1 line → nested CASE
# scaffold) surface even when only one provider is affected.
function Get-PatternSizeMetrics {
    param([hashtable]$Sides)
    $addedBytes = [System.Text.Encoding]::UTF8.GetByteCount([string]$Sides.added)
    $removedBytes = [System.Text.Encoding]::UTF8.GetByteCount([string]$Sides.removed)
    $net = $addedBytes - $removedBytes
    $ratio = if ($removedBytes -gt 0) { [math]::Round([double]$addedBytes / [double]$removedBytes, 2) } else { [double]$addedBytes }
    return [ordered]@{
        addedBytes   = $addedBytes
        removedBytes = $removedBytes
        netDelta     = $net
        growthRatio  = $ratio
        addedLines   = [int]$Sides.addedLines
        removedLines = [int]$Sides.removedLines
    }
}

# Heuristic scan for SQL-shape regression archetypes that hide inside an
# otherwise-expected diff. Each archetype that fires returns one entry with
# `name` (machine label) and `snippet` (short evidence cut from the +/- side).
# The reviewer agent treats every flagged pattern as a must-classify item —
# either move it to `changed_suspect`, or carry an explicit per-entry note
# explaining why the archetype is correct in this PR's context.
#
# Conservative on purpose: each archetype requires the pattern to appear on
# the + side AND be absent (or strictly less prevalent) on the - side, so
# pure stylistic shuffles don't trip the detectors.
function Get-RegressionArchetypes {
    param([hashtable]$Sides)
    $added = [string]$Sides.added
    $removed = [string]$Sides.removed
    if (-not $added) { return @() }

    $hits = New-Object System.Collections.Generic.List[object]

    # 1. Nested same-function calls — `LCase(LCase(...))`, `Lower(...Lower(...))`,
    #    `Coalesce(Coalesce(...))` etc. Function-call wraps are idempotent for
    #    these and should collapse at the optimizer.
    #
    #    Pattern requires the inner open to appear before any closing paren of
    #    the outer call, so sibling calls like `Coalesce(a, '') + Coalesce(b, '')`
    #    don't fire. `[^)]` is a coarse approximation — a nested subexpression
    #    `Foo(x)` between the two opens would break the match, accepting the
    #    occasional false negative in exchange for killing the dominant false
    #    positive class (sibling sequential calls).
    $nestFuncs = @('Lower','LCase','Upper','UCase','Coalesce','Trim','LTrim','RTrim')
    foreach ($fn in $nestFuncs) {
        $pattern = "(?i)\b$fn\s*\([^)]{0,200}\b$fn\s*\("
        $addedHits = [regex]::Matches($added, $pattern).Count
        $removedHits = [regex]::Matches($removed, $pattern).Count
        if ($addedHits -gt $removedHits) {
            $m = [regex]::Match($added, $pattern)
            $hits.Add([ordered]@{
                name = "nested-$($fn.ToLower())"
                snippet = Get-Utf8SafeTruncate -Text ($m.Value) -MaxBytes 180
            }) | Out-Null
            break
        }
    }

    # 2. Literal IS NULL — testing a SqlValue string literal against NULL.
    #    Statically false / true; the optimizer should fold it. Catches the
    #    Sybase concat fallback that wraps every operand in IS NULL including
    #    compile-time constants.
    $litPattern = "(?i)\b[N]?'[^']*'\s+IS\s+NULL"
    $litAdded = [regex]::Matches($added, $litPattern).Count
    $litRemoved = [regex]::Matches($removed, $litPattern).Count
    if ($litAdded -gt $litRemoved) {
        $m = [regex]::Match($added, $litPattern)
        $hits.Add([ordered]@{
            name = 'literal-is-null'
            snippet = Get-Utf8SafeTruncate -Text ($m.Value) -MaxBytes 180
        }) | Out-Null
    }

    # 3. Subtraction-against-zero — `x - n <op> 0` where master had `x <op> n`.
    #    Algebraic identity not folded. SqlServer `LEN(... + '.') - 1 <> 0`
    #    case (#5529).
    $subPattern = '-\s*\d+\s*(?:<>|<=|>=|=|<|>)\s*0\b'
    if (($added -match $subPattern) -and -not ($removed -match $subPattern)) {
        $m = [regex]::Match($added, '\S+\s*' + $subPattern)
        $snippet = if ($m.Success) { $m.Value } else { '- N <op> 0' }
        $hits.Add([ordered]@{
            name = 'subtract-vs-zero'
            snippet = Get-Utf8SafeTruncate -Text $snippet -MaxBytes 180
        }) | Out-Null
    }

    # 4. Concat IS NULL — `(col + literal) IS NULL` where master had
    #    `col IS NULL`. SqlServer `+` is null-propagating so the literal-side
    #    of the concat doesn't change the IS NULL semantics; optimizer should
    #    push IS NULL down to the column. SqlServer LengthTest1 case (#5529).
    $concatNullPattern = '\([^()]{1,80}\+[^()]{1,80}\)\s+IS\s+NULL'
    if (($added -match $concatNullPattern) -and -not ($removed -match $concatNullPattern)) {
        $m = [regex]::Match($added, $concatNullPattern)
        $hits.Add([ordered]@{
            name = 'concat-is-null-not-pushed-down'
            snippet = Get-Utf8SafeTruncate -Text ($m.Value) -MaxBytes 180
        }) | Out-Null
    }

    # 5. New `CASE WHEN ... IS NULL ... THEN NULL` scaffolds that don't
    #    appear on the - side. Catches null-propagation fallbacks bolted on
    #    in the PR (Sybase MakeDateTime case, #5530).
    $casePattern = '(?i)CASE\s+WHEN[\s\S]{0,200}\bIS\s+NULL\b[\s\S]{0,400}\bTHEN\s+NULL\b'
    $caseAdded = [regex]::Matches($added, $casePattern).Count
    $caseRemoved = [regex]::Matches($removed, $casePattern).Count
    if ($caseAdded -gt $caseRemoved) {
        $m = [regex]::Match($added, $casePattern)
        $hits.Add([ordered]@{
            name = 'new-case-when-is-null'
            snippet = Get-Utf8SafeTruncate -Text ($m.Value) -MaxBytes 180
        }) | Out-Null
    }

    # 6. `Coalesce(<fn(only-literal-args)>, '<literal>')` — Coalesce wrap
    #    added around a function call whose arguments are all numeric or
    #    string literals (no column reference). Typically expected — it's a
    #    consequence of the function's nullability annotation (e.g.
    #    `SqlFn.Space(int?)` declared `string?` for the negative-arg edge
    #    case) and static null analysis can't see that the actual call
    #    site uses a positive literal. The reviewer should surface this for
    #    user validation rather than auto-classify as suspect; if the
    #    annotation is genuinely too loose it's a separate annotation-bug
    #    discussion, not a translator bug. See SpaceTest in PR #5504.
    $coalLitFnPattern = "(?i)\bCoalesce\s*\(\s*\b\w+\s*\(\s*(?:\d+|[N]?'[^']*')(?:\s*,\s*(?:\d+|[N]?'[^']*'))*\s*\)\s*,\s*[N]?'[^']*'\s*\)"
    $coalLitFnAdded = [regex]::Matches($added, $coalLitFnPattern).Count
    $coalLitFnRemoved = [regex]::Matches($removed, $coalLitFnPattern).Count
    if ($coalLitFnAdded -gt $coalLitFnRemoved) {
        $m = [regex]::Match($added, $coalLitFnPattern)
        $hits.Add([ordered]@{
            name = 'coalesce-around-literal-fn'
            snippet = Get-Utf8SafeTruncate -Text ($m.Value) -MaxBytes 180
        }) | Out-Null
    }

    # 7. A computed expression on the - side replaced by the bare columns it
    #    was computed from. Every archetype above detects SQL getting *more*
    #    complex; this one detects it getting *simpler* because the work moved
    #    to the client, and what the database stopped computing is invisible to
    #    a casual read of the diff — "shorter SQL" reads as an improvement.
    #    It is not: under a set operation DISTINCT then dedupes the operands
    #    rather than the value that was chosen, and in a predicate there is no
    #    client-side fallback at all, so the query stops translating.
    #    ValueConversionTests.ConditionUnionTest case (#5750), where an IIF over
    #    two converted columns became the three columns it chose between — ten
    #    rows where three were selected, and a sibling WHERE that threw.
    #
    #    A genuine optimizer simplification fires here too. That is a correct
    #    hit to classify as expected-with-rationale, not a false positive: a
    #    fold the database stops doing is worth a sentence either way.
    $foldPattern = '(?i)(?:\bCASE\s+WHEN\b|\bIIF\s*\()'
    $foldRemoved = [regex]::Matches($removed, $foldPattern).Count
    $foldAdded = [regex]::Matches($added, $foldPattern).Count
    if ($foldRemoved -gt $foldAdded) {
        # Quoting differs per provider - [t].[Col], t."Col", `t`.`Col`, t.Col.
        $colRefPattern = '(?:\[[^\]\r\n]{1,64}\]|"[^"\r\n]{1,64}"|`[^`\r\n]{1,64}`|\b\w{1,64})\.(?:\[[^\]\r\n]{1,64}\]|"[^"\r\n]{1,64}"|`[^`\r\n]{1,64}`|\b\w{1,64})'
        $removedCols = @([regex]::Matches($removed, $colRefPattern) | ForEach-Object { $_.Value.ToLowerInvariant() } | Select-Object -Unique)
        # Two or more, so a single column surviving an unrelated rewrite is not
        # enough: the shape being caught is a construct's operands turning up
        # in its place.
        $carried = @([regex]::Matches($added, $colRefPattern) | ForEach-Object { $_.Value } | Where-Object { $removedCols -contains $_.ToLowerInvariant() } | Select-Object -Unique)
        if ($carried.Count -ge 2) {
            $hits.Add([ordered]@{
                name = 'expression-replaced-by-operands'
                snippet = Get-Utf8SafeTruncate -Text ($carried -join ', ') -MaxBytes 180
            }) | Out-Null
        }
    }

    # 8. A column the - side used bare now wrapped as Coalesce(col, literal).
    #    For a column from a missing outer-joined row this moves NULL from
    #    "comparison is unknown" to "compare the default", which agrees with
    #    the old SQL for some operators and not others. CalculatedColumnTests.ExpressionColumnUsingExpressionAssociation case
    #    (#5983): `CASE WHEN h.Levels > 1` -> `Coalesce(h.Levels, 0) > 1`, equal
    #    for `> 1` and different for `< 1`. Providers spell the wrap differently
    #    (Informix Nvl, Access IIF(x IS NULL, 0, x)); all spellings count.
    $nrCol = '(?<col>(?:\[[^\]\r\n]{1,64}\]|"[^"\r\n]{1,64}"|`[^`\r\n]{1,64}`|\b\w{1,64})\.(?:\[[^\]\r\n]{1,64}\]|"[^"\r\n]{1,64}"|`[^`\r\n]{1,64}`|\b\w{1,64}))'
    $nrLit = '(?:-?\d+(?:\.\d+)?|[N]?''[^'']*''|TRUE|FALSE)'
    $coalColPattern = '(?i)\b(?:Coalesce|Nvl|IfNull|IsNull)\s*\(\s*' + $nrCol + '\s*,\s*' + $nrLit + '\s*\)' +
                      '|\bIIF\s*\(\s*' + $nrCol + '\s+IS\s+NULL\s*,\s*' + $nrLit + '\s*,\s*\k<col>\s*\)' +
                      '|\bCASE\s+WHEN\s+' + $nrCol + '\s+IS\s+NULL\s+THEN\s+' + $nrLit + '\s+ELSE\s+\k<col>\s+END'
    $removedCoal = @([regex]::Matches($removed, $coalColPattern) | ForEach-Object { $_.Groups['col'].Value.ToLowerInvariant() })
    $rerouted = @([regex]::Matches($added, $coalColPattern) | Where-Object {
        $col = $_.Groups['col'].Value
        ($removedCoal -notcontains $col.ToLowerInvariant()) -and ($removed.IndexOf($col, [StringComparison]::OrdinalIgnoreCase) -ge 0)
    } | ForEach-Object { $_.Value } | Select-Object -Unique)
    if ($rerouted.Count -gt 0) {
        $hits.Add([ordered]@{
            name = 'null-routing-changed'
            snippet = Get-Utf8SafeTruncate -Text ($rerouted -join ', ') -MaxBytes 180
        }) | Out-Null
    }

    return ,$hits.ToArray()
}

$m = if ($Pr -gt 0) {
    [PSCustomObject]@{
        pr             = $Pr
        baselinesPath  = $BaselinesPath
        branch         = $Branch
        baseRef        = $BaseRef
        maxDiffBytes   = if ($MaxDiffBytes -ge 0) { $MaxDiffBytes } else { $null }
        fetch          = $Fetch.IsPresent
        baselineOwner  = $BaselineOwner
        baselineRepo   = $BaselineRepo
        headRef        = $HeadRef
    }
} else {
    Read-ManifestFromFileOrStdin -ManifestFile $ManifestFile
}

if (-not (Test-IsInteger $m.pr) -or [long]$m.pr -le 0) { Exit-WithError 'pr (positive integer) required' }
$pr = [int]$m.pr
$clonePath = Resolve-BaselinesClone -Path ([string]$m.baselinesPath)
$branch = if ($m.branch) { [string]$m.branch } else { "baselines/pr_$pr" }
$baseRef = if ($m.baseRef) { [string]$m.baseRef } else { 'origin/master' }
$remoteRef = "origin/$branch"
$maxDiffBytes = if (Test-IsInteger $m.maxDiffBytes) { [int]$m.maxDiffBytes } else { 16384 }
$baselineOwner = if ($m.baselineOwner) { [string]$m.baselineOwner } else { 'linq2db' }
$baselineRepoName = if ($m.baselineRepo) { [string]$m.baselineRepo } else { 'linq2db.baselines' }
$baselineRepoFull = "${baselineOwner}/${baselineRepoName}"
$prHeadRef = if ($m.headRef) { [string]$m.headRef } else { "origin/pr/$pr" }
$outFile = if ($OutFile) { $OutFile } elseif ($m.outFile) { [string]$m.outFile } else { $null }
$baselineBranchUrl = "https://github.com/${baselineRepoFull}/tree/${branch}"
$baselineCompareUrl = "https://github.com/${baselineRepoFull}/compare/master...${branch}"

# URL encoder for path segments — GitHub blob URLs handle `/` as separator
# but need encoding on other special characters (parentheses, spaces, etc.).
function ConvertTo-GitHubBlobPath {
    param([Parameter(Mandatory)][string]$Path)
    $parts = $Path -split '/'
    $encoded = $parts | ForEach-Object { [System.Uri]::EscapeDataString($_) }
    return ($encoded -join '/')
}

if ($m.fetch) {
    $f = Invoke-Git @('-C',$clonePath,'fetch','origin')
    if (-not $f.ok) { Exit-WithError "git fetch ${clonePath}: $($f.error)" }
}

if ($CompareTips) {
    # `pwsh -File` passes `a,b` as one string; the PowerShell tool passes an array.
    $tips = @($CompareTips | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($tips.Count -ne 2) { Exit-WithError "-CompareTips takes two commits, <old>,<new>; got $($tips.Count)" }
    $sides = foreach ($t in $tips) {
        $mb = Invoke-Git @('-C',$clonePath,'merge-base',$baseRef,$t)
        if (-not $mb.ok) { Exit-WithError "git merge-base $baseRef ${t}: $($mb.error)" -NextAction "fetch the baselines clone (-Fetch) or check the sha" }
        $mbSha = $mb.stdout.Trim()
        $d = Invoke-Git @('-C',$clonePath,'-c','core.quotePath=false','diff','--raw','--no-abbrev','--no-renames',$mbSha,$t)
        if (-not $d.ok) { Exit-WithError "git diff --raw $mbSha ${t}: $($d.error)" }
        $set = @{}
        foreach ($line in ($d.stdout -split "`r?`n")) {
            if ($line -match '^:\S+ \S+ \S+ (\S+) \S+\t(.+)$') { $set[$Matches[2]] = $Matches[1] }
        }
        [pscustomobject]@{ tip = $t; mergeBase = $mbSha; set = $set }
    }
    $absent = '0' * 40
    $paths = @($sides[0].set.Keys) + @($sides[1].set.Keys) | Sort-Object -Unique
    $differences = @(foreach ($p in $paths) {
        $o = $sides[0].set[$p] ?? $absent
        $n = $sides[1].set[$p] ?? $absent
        if ($o -ne $n) { [pscustomobject]@{ path = $p; old = $o; new = $n } }
    })

    # The bodies come tip to tip, limited to the differing paths. Chunked, because a Windows command line ends at 32K.
    $bodies = @{}
    $chunk = [System.Collections.Generic.List[string]]::new()
    $chunkLength = 0
    for ($i = 0; $i -le $differences.Count; $i++) {
        $path = if ($i -lt $differences.Count) { $differences[$i].path } else { $null }
        if ($chunk.Count -gt 0 -and ($null -eq $path -or $chunkLength + $path.Length -gt 24000)) {
            $d = Invoke-Git (@('--literal-pathspecs','-C',$clonePath,'-c','core.quotePath=false','diff','--text','--no-renames',$sides[0].tip,$sides[1].tip,'--') + $chunk)
            if (-not $d.ok) { Exit-WithError "git diff $($sides[0].tip) $($sides[1].tip): $($d.error)" }
            $part = Split-DiffByFile -DiffText $d.stdout
            foreach ($k in $part.Keys) { $bodies[$k] = $part[$k] }
            $chunk.Clear()
            $chunkLength = 0
        }
        if ($null -ne $path) { $chunk.Add($path); $chunkLength += $path.Length + 3 }
    }

    $patternMap = @{}
    $withoutDiff = [System.Collections.Generic.List[string]]::new()
    foreach ($x in $differences) {
        $body = $bodies[$x.path]
        if (-not $body) { $withoutDiff.Add($x.path); continue }
        $parsed = ConvertFrom-SqlPath $x.path
        $testBase = if ($parsed) { $parsed.testBase } else { $x.path }
        $provider = if ($parsed) { $parsed.provider } else { ($x.path -split '/')[0] }
        $hash = Get-ShortHash -Text (Get-DiffFingerprint -Body $body)
        $key = "${testBase}::${hash}"
        if (-not $patternMap.ContainsKey($key)) {
            $diffSides = Split-DiffSides -Diff $body
            $sample = Get-TruncatedDiff -body $body -limit $maxDiffBytes
            $patternMap[$key] = [pscustomobject]@{
                testBase             = $testBase
                patternHash          = $hash
                fileCount            = 0
                providerCount        = 0
                providers            = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
                sampleProvider       = $provider
                samplePath           = $x.path
                sampleStatus         = if ($body -match '(?m)^new file mode ') { 'A' } elseif ($body -match '(?m)^deleted file mode ') { 'D' } else { 'M' }
                sampleDiff           = $sample.body
                sampleDiffTruncated  = $sample.truncated
                sizeMetrics          = Get-PatternSizeMetrics -Sides $diffSides
                regressionArchetypes = @(Get-RegressionArchetypes -Sides $diffSides | ForEach-Object { $_.name })
            }
        }
        $patternMap[$key].fileCount++
        [void]$patternMap[$key].providers.Add($provider)
    }
    foreach ($v in $patternMap.Values) {
        $v.providerCount = $v.providers.Count
        $v.providers = @($v.providers)
    }
    $patterns = @($patternMap.Values | Sort-Object -Property @{ Expression = 'providerCount'; Descending = $true }, testBase, patternHash)

    Write-JsonOutput ([pscustomobject]@{
        status          = 'compared'
        pr              = $pr
        branch          = $branch
        baseRef         = $baseRef
        old             = [pscustomobject]@{ tip = $sides[0].tip; mergeBase = $sides[0].mergeBase; files = $sides[0].set.Count }
        new             = [pscustomobject]@{ tip = $sides[1].tip; mergeBase = $sides[1].mergeBase; files = $sides[1].set.Count }
        differenceCount = $differences.Count
        differences     = $differences
        changePatterns  = $patterns
        withoutDiff     = @($withoutDiff)
    }) -OutFile $outFile -Summary ([ordered]@{ status = 'compared'; differenceCount = $differences.Count; patternCount = $patterns.Count; withoutDiff = $withoutDiff.Count })
    return
}

# Look up the baselines-repo PR for this branch. Open PR is preferred; fall
# back to the most recently updated closed/merged one so reviewers still get
# a link for history when the branch has already been merged. Non-fatal on
# failure — gh may be offline or unauthorised; we just emit null.
function Find-BaselineReview {
    param([string]$Owner, [string]$Repo, [string]$Head)
    $args = @(
        'pr','list',
        '--repo', "${Owner}/${Repo}",
        '--head', $Head,
        '--state','all',
        '--json','number,state,url,title,updatedAt'
    )
    $res = Invoke-GhJson -ArgumentList $args
    if (-not $res.ok) { return $null }
    $prs = @($res.data)
    if ($prs.Count -eq 0) { return $null }
    $open = $prs | Where-Object { $_.state -eq 'OPEN' }
    $pick = if ($open) { $open | Sort-Object -Property updatedAt -Descending | Select-Object -First 1 }
            else       { $prs  | Sort-Object -Property updatedAt -Descending | Select-Object -First 1 }
    return [pscustomobject]@{
        number = [int]$pick.number
        state = [string]$pick.state
        url = [string]$pick.url
        title = [string]$pick.title
    }
}

$baselineReview = Find-BaselineReview -Owner $baselineOwner -Repo $baselineRepoName -Head $branch

$rev = Invoke-Git @('-C',$clonePath,'rev-parse','--verify',"refs/remotes/$remoteRef")
if (-not $rev.ok) {
    Write-JsonOutput ([pscustomobject]@{
        status = 'branch_missing'
        pr = $pr
        branch = $branch
        baseRef = $baseRef
        baselineRepo = $baselineRepoFull
        baselineBranchUrl = $baselineBranchUrl
        baselineCompareUrl = $baselineCompareUrl
        baselineReview = $baselineReview
        counts = [pscustomobject]@{ added = 0; modified = 0; deleted = 0; renamed = 0; other = 0 }
    }) -OutFile $outFile -Summary ([ordered]@{ status = 'branch_missing' })
    return
}

# Every git call below reads these two SHAs, not the ref names. The clone is shared across sessions, so another session's
# fetch can move `origin/baselines/pr_<n>` between two of our calls (#5943: a CI leg committed mid-review).
$branchTipSha = $rev.stdout.Trim()
$baseRev = Invoke-Git @('-C',$clonePath,'rev-parse','--verify',"$baseRef^{commit}")
if (-not $baseRev.ok) { Exit-WithError "git rev-parse ${baseRef}: $($baseRev.error)" }
$baseTipSha = $baseRev.stdout.Trim()
$tipDate = Invoke-Git @('-C',$clonePath,'show','-s','--format=%cI',$branchTipSha)
$branchTip = [pscustomobject]@{ sha = $branchTipSha; committed = if ($tipDate.ok) { $tipDate.stdout.Trim() } else { $null } }
$baseTip = [pscustomobject]@{ sha = $baseTipSha }

$nameStatusRes = Invoke-Git @('-C',$clonePath,'diff','--name-status',"$baseTipSha...$branchTipSha")
if (-not $nameStatusRes.ok) { Exit-WithError "git diff --name-status: $($nameStatusRes.error)" }

$entries = @()
foreach ($line in ($nameStatusRes.stdout -split "`n")) {
    if (-not $line) { continue }
    $parts = $line -split "`t"
    $status = $parts[0]
    if ($status.StartsWith('R') -or $status.StartsWith('C')) {
        $entries += [pscustomobject]@{ status = $status; oldPath = $parts[1]; path = $parts[2] }
    } else {
        $entries += [pscustomobject]@{ status = $status; path = $parts[1] }
    }
}

$counts = [ordered]@{ added = 0; modified = 0; deleted = 0; renamed = 0; other = 0 }
foreach ($e in $entries) {
    $s = $e.status[0]
    switch ($s) {
        'A' { $counts.added++ }
        'M' { $counts.modified++ }
        'D' { $counts.deleted++ }
        'R' { $counts.renamed++ }
        default { $counts.other++ }
    }
}

# One `git diff` for the whole range — no pathspec. Listing every changed
# path on the command line blows past ENAMETOOLONG on large baseline PRs.
$diffBodies = @{}
if ($entries.Count -gt 0) {
    # --text: a baseline holding control characters is otherwise diffed as binary, an empty body (#5913).
    $diffRes = Invoke-Git @('-C',$clonePath,'diff','--text',"$baseTipSha...$branchTipSha")
    if (-not $diffRes.ok) { Exit-WithError "git diff (bodies): $($diffRes.error)" }
    $diffBodies = Split-DiffByFile -DiffText $diffRes.stdout
}

# When a run last wrote each path on the branch, by author time. `git log` lists newest first,
# so the first time a path appears is its last write.
$lastWritten = @{}
if ($entries.Count -gt 0) {
    $logRes = Invoke-Git @('-C',$clonePath,'log','--name-only','--format=@@%aI',"$baseTipSha..$branchTipSha")
    if ($logRes.ok) {
        $when = $null
        foreach ($line in ($logRes.stdout -split "`n")) {
            $l = $line.TrimEnd("`r")
            if ($l.StartsWith('@@')) { $when = $l.Substring(2); continue }
            if ($l -and $when -and -not $lastWritten.ContainsKey($l)) { $lastWritten[$l] = $when }
        }
    }
}

function Get-WriteWindow([string[]]$Paths) {
    $times = @($Paths | Where-Object { $lastWritten.ContainsKey($_) } | ForEach-Object { [datetimeoffset]$lastWritten[$_] } | Sort-Object)
    if ($times.Count -eq 0) { return @{ oldest = $null; newest = $null } }
    return @{ oldest = $times[0].ToString('o'); newest = $times[-1].ToString('o') }
}

$sql = @()
$metrics = @()
$unknown = @()
$groupMap = @{}

foreach ($e in $entries) {
    $rawDiff = if ($diffBodies.ContainsKey($e.path)) { $diffBodies[$e.path] } else { '' }
    $trunc = Get-TruncatedDiff -body $rawDiff -limit $maxDiffBytes
    $diff = $trunc.body
    $diffTruncated = $trunc.truncated

    if ($e.path.EndsWith('.sql')) {
        $parsed = ConvertFrom-SqlPath -p $e.path
        if (-not $parsed) {
            $unknown += [pscustomobject]@{ path = $e.path; status = $e.status; reason = 'SQL path does not match grammar' }
            continue
        }
        $sql += [pscustomobject]@{
            path = $e.path
            status = $e.status
            provider = $parsed.provider
            namespace = $parsed.namespace
            class = $parsed.class
            method = $parsed.method
            params = $parsed.params
            testKey = $parsed.testKey
            diff = $diff
            rawDiff = $rawDiff
            diffTruncated = $diffTruncated
            lastWritten = if ($lastWritten.ContainsKey($e.path)) { $lastWritten[$e.path] } else { $null }
        }

        if (-not $groupMap.ContainsKey($parsed.testBase)) {
            $groupMap[$parsed.testBase] = @{
                test = $parsed.testBase
                providers = [System.Collections.Generic.HashSet[string]]::new()
                entries = @()
            }
        }
        [void]$groupMap[$parsed.testBase].providers.Add($parsed.provider)
        $groupMap[$parsed.testBase].entries += [pscustomobject]@{
            provider = $parsed.provider
            params = $parsed.params
            status = $e.status
            path = $e.path
        }
        continue
    }

    if ($e.path.EndsWith('.Metrics.txt')) {
        $parsed = ConvertFrom-MetricsPath -p $e.path
        if (-not $parsed) {
            $unknown += [pscustomobject]@{ path = $e.path; status = $e.status; reason = 'Metrics path does not match grammar' }
            continue
        }
        $metrics += [pscustomobject]@{
            path = $e.path
            status = $e.status
            tfm = $parsed.tfm
            provider = $parsed.provider
            os = $parsed.os
            diff = $diff
            diffTruncated = $diffTruncated
        }
        continue
    }

    if ($e.path.EndsWith('.sql.other')) {
        # Written by Tests/Base/BaselinesWriter.cs when a test's direct (DataConnection)
        # and remote (LinqService) runs emit different SQL -> the test FAILED with
        # "Baselines for remote context doesn't match direct access baselines".
        # Not inert/removable. Known pre-existing carve-out: Oracle entries tracked as #5513.
        $unknown += [pscustomobject]@{ path = $e.path; status = $e.status; reason = 'direct-vs-remote SQL mismatch (.sql.other) - test FAILED; see testing.md (#5513 carve-out)' }
        continue
    }

    $unknown += [pscustomobject]@{ path = $e.path; status = $e.status; reason = 'unrecognised baseline path' }
}

# Build changePatterns: one entry per unique (testBase, normalisedDiffHash).
# sql[] already has raw `diff` bodies — normalise each, hash, and fold entries
# with the same key together. Keeps the first-seen provider as the sample.
$patternMap = [ordered]@{}
foreach ($s in $sql) {
    $fingerprint = Get-DiffFingerprint -Body $s.diff
    $hash = Get-ShortHash -Text $fingerprint
    $classFQN = if ($s.namespace) { "$($s.namespace).$($s.class)" } else { $s.class }
    $testBase = "$classFQN.$($s.method)"
    $key = "${testBase}::${hash}"
    if (-not $patternMap.Contains($key)) {
        $patternMap[$key] = [pscustomobject]@{
            testBase = $testBase
            patternHash = $hash
            providers = [System.Collections.Generic.List[string]]::new()
            sampleProvider = $s.provider
            samplePath = $s.path
            sampleDiff = $s.diff
            sampleRawDiff = $s.rawDiff
            sampleDiffTruncated = [bool]$s.diffTruncated
            sampleStatus = [string]$s.status
            statuses = [System.Collections.Generic.HashSet[string]]::new()
            paths = [System.Collections.Generic.List[string]]::new()
        }
    }
    [void]$patternMap[$key].providers.Add($s.provider)
    [void]$patternMap[$key].statuses.Add($s.status)
    $patternMap[$key].paths.Add($s.path)
}
$changePatterns = @()
foreach ($val in $patternMap.Values) {
    $providersSorted = @($val.providers | Sort-Object -Unique)
    $statusList = @($val.statuses | Sort-Object)
    $statusLabel = if ($statusList.Count -eq 1) { $statusList[0] } else { ($statusList -join ',') }
    # Only produce a blob URL for samples that still exist on the branch.
    # Deletions (status 'D') return 404 at /blob/ so emit null instead.
    $sampleUrl = $null
    $statusHead = if ($val.sampleStatus) { $val.sampleStatus[0] } else { '' }
    if ($statusHead -and $statusHead -ne 'D') {
        $sampleUrl = "https://github.com/${baselineRepoFull}/blob/${branch}/$(ConvertTo-GitHubBlobPath -Path $val.samplePath)"
    }
    # Compute size/archetype metrics from the **raw** (pre-truncation) diff
    # so large diffs whose body got clipped to `maxDiffBytes` still produce
    # accurate byte counts and archetype matches — the truncated `sampleDiff`
    # is only the emitted text. Without this, sizeOutliers[]/regressionCandidates[]
    # would under-count exactly the cases they're meant to surface.
    $sides = Split-DiffSides -Diff $val.sampleRawDiff
    $sizeMetrics = Get-PatternSizeMetrics -Sides $sides
    $archetypes = Get-RegressionArchetypes -Sides $sides
    $window = Get-WriteWindow -Paths $val.paths.ToArray()
    $changePatterns += [pscustomobject]@{
        testBase = $val.testBase
        patternHash = $val.patternHash
        providerCount = $providersSorted.Count
        providers = $providersSorted
        sampleProvider = $val.sampleProvider
        samplePath = $val.samplePath
        sampleDiff = $val.sampleDiff
        sampleDiffTruncated = $val.sampleDiffTruncated
        sampleStatus = $val.sampleStatus
        sampleUrl = $sampleUrl
        status = $statusLabel
        sizeMetrics = [pscustomobject]$sizeMetrics
        regressionArchetypes = @($archetypes | ForEach-Object { $_.name })
        lastWritten = $window.newest
        oldestWritten = $window.oldest
    }
}
$changePatterns = @($changePatterns | Sort-Object -Property @{ Expression = 'providerCount'; Descending = $true }, @{ Expression = 'testBase'; Descending = $false })

# `sizeOutliers[]` — top N patterns by absolute net byte delta. Surfaces the
# tests where PR shape is dramatically larger or smaller than master, even
# when only one provider is affected (rare-pattern outlier). Threshold:
# include a pattern if `|netDelta| >= 200` bytes OR growth/shrink ratio is
# >= 3.0 or <= 0.33, capped at 20 entries. Sort key is the absolute delta
# so big shrinks rank alongside big growths.
$sizeOutliers = @()
foreach ($p in $changePatterns) {
    $sm = $p.sizeMetrics
    if (-not $sm) { continue }
    $net = [int]$sm.netDelta
    $absNet = [math]::Abs($net)
    $ratio = [double]$sm.growthRatio
    $extremeRatio = ($sm.removedBytes -gt 0 -and ($ratio -ge 3.0 -or ($ratio -gt 0 -and $ratio -le 0.33)))
    if ($absNet -ge 200 -or $extremeRatio) {
        $sizeOutliers += [pscustomobject]@{
            testBase = $p.testBase
            patternHash = $p.patternHash
            providerCount = $p.providerCount
            sampleProvider = $p.sampleProvider
            samplePath = $p.samplePath
            sampleUrl = $p.sampleUrl
            sampleStatus = $p.sampleStatus
            netDelta = $net
            absNetDelta = $absNet
            addedBytes = [int]$sm.addedBytes
            removedBytes = [int]$sm.removedBytes
            growthRatio = $ratio
            addedLines = [int]$sm.addedLines
            removedLines = [int]$sm.removedLines
            regressionArchetypes = $p.regressionArchetypes
        }
    }
}
$sizeOutliers = @($sizeOutliers | Sort-Object -Property @{ Expression = 'absNetDelta'; Descending = $true }, @{ Expression = 'growthRatio'; Descending = $true } | Select-Object -First 20)

# `regressionCandidates[]` — every pattern where any archetype fired. The
# agent MUST classify each (suspect or expected-with-rationale) before
# returning. No cap — the list is the worklist.
$regressionCandidates = @()
foreach ($p in $changePatterns) {
    if (-not $p.regressionArchetypes -or $p.regressionArchetypes.Count -eq 0) { continue }
    $regressionCandidates += [pscustomobject]@{
        testBase = $p.testBase
        patternHash = $p.patternHash
        providerCount = $p.providerCount
        providers = $p.providers
        sampleProvider = $p.sampleProvider
        samplePath = $p.samplePath
        sampleUrl = $p.sampleUrl
        sampleStatus = $p.sampleStatus
        sampleDiff = $p.sampleDiff
        sampleDiffTruncated = $p.sampleDiffTruncated
        archetypes = $p.regressionArchetypes
        sizeMetrics = $p.sizeMetrics
    }
}

$testGroups = [ordered]@{}
$testGroupSummary = @()
foreach ($key in ($groupMap.Keys | Sort-Object)) {
    $b = $groupMap[$key]
    $providersSorted = @($b.providers | Sort-Object)
    $entriesSorted = @($b.entries | Sort-Object -Property provider)
    $testGroups[$key] = [pscustomobject]@{
        test = $b.test
        providerCount = $providersSorted.Count
        entryCount = $entriesSorted.Count
        providers = $providersSorted
        entries = $entriesSorted
    }
    $testGroupSummary += [pscustomobject]@{
        test = $b.test
        providerCount = $providersSorted.Count
        entryCount = $entriesSorted.Count
    }
}
# Rank-order: largest groups first so a caller reading only the head of the
# persisted output sees the biggest work items.
$testGroupSummary = @($testGroupSummary | Sort-Object -Property @{ Expression = 'entryCount'; Descending = $true }, @{ Expression = 'providerCount'; Descending = $true }, @{ Expression = 'test'; Descending = $false })

# Test groups whose method no longer exists at the PR head. One `git grep -o -w -F` per batch
# of names, in the linq2db checkout the script runs from; a batch keeps the command line short.
$orphanCheck = [ordered]@{ headRef = $prHeadRef; ok = $false; methodsChecked = 0; error = $null }
$orphans = @()
$methodNames = @($groupMap.Keys | ForEach-Object { ($_ -split '\.')[-1] } | Where-Object { $_ } | Sort-Object -Unique)
$cwd = (Get-Location).Path
$headOk = Invoke-Git -ArgumentList @('rev-parse','--verify','--quiet',"$prHeadRef^{commit}") -WorkingDirectory $cwd
if (-not $headOk.ok) {
    $orphanCheck.error = "$prHeadRef does not resolve in $cwd; fetch it (pr-context.ps1 does) or pass -HeadRef"
}
elseif ($methodNames.Count -gt 0) {
    $found = [System.Collections.Generic.HashSet[string]]::new()
    $grepError = $null
    for ($i = 0; $i -lt $methodNames.Count; $i += 200) {
        $grepArgs = @('grep','-h','-o','-w','-F')
        foreach ($n in $methodNames[$i..([Math]::Min($i + 199, $methodNames.Count - 1))]) { $grepArgs += @('-e', $n) }
        $grepArgs += @($prHeadRef, '--', 'Tests/')
        $g = Invoke-Git -ArgumentList $grepArgs -WorkingDirectory $cwd
        # git grep exits 1 when nothing matched; anything else non-zero is a real failure.
        if (-not $g.ok -and $g.code -ne 1) { $grepError = $g.error; break }
        foreach ($line in ($g.stdout -split "`n")) { $t = $line.Trim(); if ($t) { [void]$found.Add($t) } }
    }

    if ($grepError) {
        $orphanCheck.error = "git grep: $grepError"
    }
    else {
        $orphanCheck.ok = $true
        $orphanCheck.methodsChecked = $methodNames.Count
        foreach ($key in ($groupMap.Keys | Sort-Object)) {
            if ($found.Contains(($key -split '\.')[-1])) { continue }
            $g = $groupMap[$key]
            $paths = @($g.entries | ForEach-Object { $_.path })
            $sample = @($g.entries | Where-Object { $_.status[0] -ne 'D' } | Select-Object -First 1)
            $orphans += [pscustomobject]@{
                test          = $key
                entryCount    = @($g.entries).Count
                providerCount = $g.providers.Count
                statuses      = @($g.entries | ForEach-Object { [string]$_.status[0] } | Sort-Object -Unique)
                samplePath    = if ($sample) { $sample[0].path } else { $paths[0] }
                sampleUrl     = if ($sample) { "https://github.com/${baselineRepoFull}/blob/${branch}/$(ConvertTo-GitHubBlobPath -Path $sample[0].path)" } else { $null }
                lastWritten   = (Get-WriteWindow -Paths $paths).newest
            }
        }
    }
}
else {
    $orphanCheck.ok = $true
}

# Orientation summary — precomputed so callers don't have to reparse the blob
# (e.g. via an ad-hoc `pwsh -Command "...ConvertFrom-Json..."` probe) just to
# know how big each bucket is or which providers / TFMs are touched.
$providerSet = [System.Collections.Generic.HashSet[string]]::new()
foreach ($s in $sql) { if ($s.provider) { [void]$providerSet.Add($s.provider) } }
foreach ($mm in $metrics) { if ($mm.provider) { [void]$providerSet.Add($mm.provider) } }
$tfmSet = [System.Collections.Generic.HashSet[string]]::new()
foreach ($mm in $metrics) { if ($mm.tfm) { [void]$tfmSet.Add($mm.tfm) } }

$branchWindow = Get-WriteWindow -Paths @($lastWritten.Keys)

$summary = [pscustomobject]@{
    sqlCount          = $sql.Count
    metricsCount      = $metrics.Count
    unknownCount      = $unknown.Count
    testGroupCount    = $testGroups.Keys.Count
    orphanCount       = $orphans.Count
    providers         = @($providerSet | Sort-Object)
    tfms              = @($tfmSet | Sort-Object)
    branchWriteWindow = [pscustomobject]@{ first = $branchWindow.oldest; last = $branchWindow.newest }
}

$resultStatus = if ($entries.Count -eq 0) { 'empty' } else { 'changed' }

Write-JsonOutput ([pscustomobject]@{
    status = $resultStatus
    pr = $pr
    branch = $branch
    baseRef = $baseRef
    branchTip = $branchTip
    baseTip = $baseTip
    baselineRepo = $baselineRepoFull
    baselineBranchUrl = $baselineBranchUrl
    baselineCompareUrl = $baselineCompareUrl
    baselineReview = $baselineReview
    counts = [pscustomobject]$counts
    summary = $summary
    testGroupSummary = @($testGroupSummary)
    changePatterns = @($changePatterns)
    sizeOutliers = @($sizeOutliers)
    regressionCandidates = @($regressionCandidates)
    orphanCheck = [pscustomobject]$orphanCheck
    orphans = @($orphans)
    # Strip `rawDiff` from emitted sql entries — it's the unbounded pre-
    # truncation body kept around for accurate size/archetype metrics on
    # `changePatterns[]`, but emitting it would bypass the `maxDiffBytes`
    # budget and bloat stdout on baseline-heavy PRs. Truncated `diff` stays.
    sql = @($sql | ForEach-Object { $_ | Select-Object * -ExcludeProperty rawDiff })
    metrics = @($metrics)
    unknown = @($unknown)
    testGroups = [pscustomobject]$testGroups
}) -OutFile $outFile -Summary ([ordered]@{
    status            = $resultStatus
    branchTip         = $branchTipSha
    counts            = [pscustomobject]$counts
    testGroups        = $testGroups.Keys.Count
    patterns          = $changePatterns.Count
    orphans           = if ($orphanCheck.ok) { $orphans.Count } else { "not checked: $($orphanCheck.error)" }
    branchWriteWindow = $summary.branchWriteWindow
})
