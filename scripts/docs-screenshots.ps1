#!/usr/bin/env pwsh
<#
Headless screenshots of a locally served docs site (docfx `serve`), for PR bodies and visual review.

The caller serves the site first, e.g. from the worktree:
    Start-Process dotnet -ArgumentList '.build/docfx/<sha>/docfx.dll','serve','.build/docs/_site','--port','8477' -PassThru
(note the PID and stop it afterwards — a background tool task's stop leaves the dotnet child running).

What this script encodes (each one cost a session to find, #6477, 2026-12-05):
  - One browser profile per shot (`<outDir>/profile-<name>`) and a time limit per shot. Edge shots that shared one
    `--user-data-dir` hung for over two hours on the second shot.
  - The started msedge is a launcher that exits at once. The browser runs on, spawns more processes after the PNG is
    written, and can take over a minute to exit, which blocks deleting the worktree. After each Edge shot the script
    stops the msedge processes of that shot's own profile, and no others, until two checks in a row find none (#6611).
  - Edge (`--headless=new`) clips pages narrower than ~500 px, so narrow shots use engine `ff` (Firefox, its path read
    from `HKLM:\SOFTWARE\Mozilla\Mozilla Firefox` — never typed, it may live on another drive).
  - Neither browser honours a `#anchor` in the URL, and an iframe wrapper that scrolls or trims by script races the
    capture. For a section deep in a long page give `anchor`: the script writes a static copy of the page beside it
    (`_shot-<name>.html`) with the article content before that heading cut out, screenshots the copy, and deletes it.
    The copy is a different page, so the sidebar does not highlight it — say "section shown alone" in the caption.
  - `--virtual-time-budget=8000` lets docfx's scripts render the navbar, sidebar and affix before the capture.

Checking behaviour (a redirect, a picker, scrolling to an anchor), not just looks (#6611):
  - Put a small test page in the served site that loads the target in an iframe (same origin, so it can read and click
    inside), prints what it finds as text, and shoot that page. Delete it afterwards.
  - Sample over several seconds: docfx scrolls to an anchor up to about a second after the page loads, and one early
    reading looks like a failure. Give the shot enough height (500 px or more), or the printed text scrolls out of it.
  - `msedge --dump-dom` through Start-Process with redirected output returned nothing on this kind of page.
  - Firefox captures a redirect page before it redirects: give it the target URL.

Input: -ManifestFile <path> (JSON):
  {
    "siteRoot":   "C:/Worktrees/linq2db/<wt>/.build/docs/_site",   // required with any anchor shot
    "port":       8477,                                            // required
    "outDir":     ".build/.agents/<task>/shots",                   // required; created
    "timeoutSec": 90,                                              // optional
    "shots": [
      { "name": "overview", "path": "documentation/release-notes/index.html", "width": 1600, "height": 1200 },
      { "name": "overview-dark", "path": "documentation/release-notes/index.html", "width": 1600, "height": 1200, "dark": true },
      { "name": "narrow", "path": "documentation/release-notes/index.html", "width": 420, "height": 1600, "engine": "ff" },
      { "name": "v4-guide", "path": "documentation/release-notes/4.0.0.html", "width": 1600, "height": 1300, "anchor": "migration-guide" }
    ]
  }
  engine: "edge" (default) | "ff"; dark: Edge only (`--force-dark-mode` + preferredColorScheme).

Output (stdout JSON): { ok, outDir, shots: [ { name, file, ok, timedOut, edgeLeft } ] } — ok is false when any shot is missing;
edgeLeft > 0: Edge processes of that shot's profile were still there after 60 s of cleanup.
Read each PNG with the Read tool before using it; a shot can exist and still show the wrong place.

Conventions: `.claude/docs/script-authoring.md`. PR-body image hosting: `.claude/docs/github-authoring.md` → *Images in a PR body*.
#>

[CmdletBinding()]
param(
    [string]$ManifestFile
)

$global:ScriptBaseName = 'docs-screenshots'
. "$PSScriptRoot/_shared.ps1"

$m = Read-ManifestFromFileOrStdin -ManifestFile $ManifestFile
if (-not $m.port)   { Exit-WithError 'manifest.port required' -NextAction 'add "port": <docfx serve port> to the manifest' }
if (-not $m.outDir) { Exit-WithError 'manifest.outDir required' -NextAction 'add "outDir": ".build/.agents/<task>/shots"' }
if (-not $m.shots)  { Exit-WithError 'manifest.shots required' -NextAction 'add a non-empty "shots" array' }

# absolute paths only: [System.IO] resolves relative paths against the process directory, not Set-Location
# (Path.Combine keeps a rooted second argument as is; Join-Path would glue it onto the location)
$outDir  = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine((Get-Location).Path, [string]$m.outDir))
$timeout = if ($m.timeoutSec) { [int]$m.timeoutSec } else { 90 }
$site    = if ($m.siteRoot) { [System.IO.Path]::GetFullPath([System.IO.Path]::Combine((Get-Location).Path, [string]$m.siteRoot)) } else { $null }
New-Item -ItemType Directory -Force $outDir | Out-Null

$edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
$ff   = Get-ChildItem 'HKLM:\SOFTWARE\Mozilla\Mozilla Firefox' -Recurse -ErrorAction SilentlyContinue |
    ForEach-Object { (Get-ItemProperty $_.PSPath).PathToExe } |
    Where-Object { $_ -and $_ -like '*firefox.exe' -and (Test-Path $_) } | Select-Object -First 1

$results = [System.Collections.Generic.List[object]]::new()
foreach ($s in $m.shots) {
    $name   = [string]$s.name
    $path   = ([string]$s.path).TrimStart('/')
    $file   = Join-Path $outDir "$name.png"
    $engine = if ($s.engine) { [string]$s.engine } else { 'edge' }
    $copy   = $null

    if ($s.anchor) {
        if (-not $site) { Exit-WithError "shot '$name' has an anchor but manifest.siteRoot is missing" -NextAction 'add "siteRoot": "<worktree>/.build/docs/_site"' }
        $src  = Join-Path $site ($path.Replace('/', '\'))
        $html = [System.IO.File]::ReadAllText($src)
        $a = [regex]::Match($html, '<article[^>]*>')
        $h = [regex]::Match($html, '<h[1-6][^>]*\bid="' + [regex]::Escape([string]$s.anchor) + '"')
        if (-not $a.Success -or -not $h.Success -or $h.Index -lt $a.Index) { Exit-WithError "shot '$name': no <article> or no heading id '$($s.anchor)' in $path" -NextAction 'check the anchor id in the built HTML' }
        $copy = Join-Path (Split-Path $src) "_shot-$name.html"
        [System.IO.File]::WriteAllText($copy, $html.Substring(0, $a.Index + $a.Length) + "`n" + $html.Substring($h.Index), [System.Text.UTF8Encoding]::new($false))
        $path = (Split-Path $path -Parent).Replace('\', '/') + "/_shot-$name.html"
        $path = $path.TrimStart('/')
    }

    if (Test-Path $file) { Remove-Item $file -Force }
    $prof = Join-Path $outDir "profile-$name"
    New-Item -ItemType Directory -Force $prof | Out-Null
    $url = "http://localhost:$($m.port)/$path"

    if ($engine -eq 'ff') {
        if (-not $ff) { Exit-WithError 'Firefox not found in the registry' -NextAction 'use engine "edge" (width >= 500) or install Firefox' }
        $p = Start-Process -FilePath $ff -ArgumentList @('-headless', '-no-remote', '-profile', $prof, '-screenshot', $file, "--window-size=$($s.width),$($s.height)", $url) -PassThru -WindowStyle Hidden
    } else {
        $edgeArgs = @('--headless=new', '--disable-gpu', "--user-data-dir=$prof", "--window-size=$($s.width),$($s.height)", '--virtual-time-budget=8000', '--hide-scrollbars', "--screenshot=$file")
        if ($s.dark) { $edgeArgs += '--force-dark-mode'; $edgeArgs += '--blink-settings=preferredColorScheme=0' }
        $p = Start-Process -FilePath $edge -ArgumentList ($edgeArgs + $url) -PassThru -WindowStyle Hidden
    }

    $deadline = (Get-Date).AddSeconds($timeout)
    while ((Get-Date) -lt $deadline -and -not ((Test-Path $file) -and $p.HasExited)) { Start-Sleep -Milliseconds 500 }
    $timedOut = -not $p.HasExited
    if ($timedOut) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    $left = 0
    if ($engine -ne 'ff') {
        $mine  = '--user-data-dir="?' + [regex]::Escape($prof) + '(["\\\s]|$)'
        $until = (Get-Date).AddSeconds(60)
        $empty = 0
        do {
            Start-Sleep -Milliseconds 500 # first pass: the PNG can still be flushing
            $procs = @(Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" | Where-Object { $_.CommandLine -match $mine })
            $left  = $procs.Count
            $procs | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
            $empty = if ($left) { 0 } else { $empty + 1 }
        } while ($empty -lt 2 -and (Get-Date) -lt $until)
    }
    if ($copy) { Remove-Item $copy -Force -ErrorAction SilentlyContinue }

    $results.Add([ordered]@{ name = $name; file = $file; ok = (Test-Path $file); timedOut = $timedOut; edgeLeft = $left })
}

Write-JsonOutput ([ordered]@{ ok = -not ($results | Where-Object { -not $_.ok }); outDir = $outDir; shots = $results.ToArray() })
