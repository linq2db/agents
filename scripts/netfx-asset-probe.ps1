#!/usr/bin/env pwsh
<#
Run a probe snippet against real linq2db assets on the .NET Framework runtime and compare the answers.

Why this script exists
----------------------
A .NET Framework app below linq2db's .NET Framework target loads `lib/netstandard2.0`, where every
`#if NETFRAMEWORK` arm is missing. No CI leg runs that pair, and `worktree-test.ps1 -LinqToDBAsset netstandard2.0`
runs on modern .NET, so neither shows a fault of the .NET Framework runtime or of a .NET Framework client. This
script loads each asset in its own Windows PowerShell process (CLR 4.x) and runs the same probe there.
Policy: `.claude/docs/code-design.md` -> "Removing or bumping the lowest TFM". (#6755)

Contract
--------
Windows only. Input (named parameters):
  -Probe       <file>   required; a .ps1 run under Windows PowerShell 5.1 (ASCII, or UTF-8 with BOM). It sees:
                          $asm    the loaded linq2db assembly
                          $cache  the NuGet package folder
                          Get-InnermostError <ErrorRecord>   "Type: message" of the innermost exception
                        Each output object becomes one line. Don't print the asset name: lines are compared
                        between arms. Catch an expected exception and print it; an uncaught one ends the arm
                        and is its last line, "THROWS ...".
  -Asset       <list>   comma-separated lib folders of the released package; default net462,netstandard2.0.
                        The first arm is the control the others are compared with
  -Version     <v>      released package version, default: the newest stable one in the NuGet cache
  -Dll         <list>   comma-separated name=path arms for built DLLs, e.g. fixed=<worktree>/.build/.../linq2db.dll
  -Pin         <list>   comma-separated package=version pins for dependencies; others take the newest stable cached one
  -ConsumerTfm <tfm>    the app's TFM, which decides the dependency assets (net462 ignores a net47 asset); default net462

Dependencies come from the NuGet cache; nothing is downloaded. An assembly that isn't there fails to load, as in
an app that doesn't reference the package, so read `resolved` before calling an exception a fault.

Output (stdout, single JSON object):
  { "ok": true, "control": "net462", "arms": [ { "arm", "dll", "framework", "clr", "threw", "sameAsControl",
    "resolved": [ paths under the cache ], "lines": [ ... ] } ] }
Two arms that agree prove nothing unless some arm can disagree: include one that shows the fault.

Exit codes: 0 = every arm ran (a throwing probe included); 1 = bad input, a probe that doesn't parse, or
  an arm whose process or DLL didn't load.
#>

[CmdletBinding()]
param(
    [string] $Probe,
    [string[]] $Asset = @('net462', 'netstandard2.0'),
    [string] $Version,
    [string[]] $Dll = @(),
    [string[]] $Pin = @(),
    [string] $ConsumerTfm = 'net462',

    # internal: set only on the Windows PowerShell child
    [string] $HostDll,
    [string] $HostCache
)

# --------------------------------------------------------------- child: Windows PowerShell 5.1 syntax only

if ($HostDll) {
    $ErrorActionPreference = 'Stop'
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
    $cache = $HostCache

    $script:tfms = @('net481', 'net48', 'net472', 'net471', 'net47', 'net462', 'net461', 'net46', 'net452', 'net451', 'net45', 'net40')
    $script:tfms = @($script:tfms[[array]::IndexOf($script:tfms, $ConsumerTfm)..($script:tfms.Count - 1)]) + 'netstandard2.0'
    $script:pins = @{}
    foreach ($p in ($Pin -join ',').Split([char[]]',', [StringSplitOptions]::RemoveEmptyEntries)) {
        $script:pins[$p.Split('=')[0].Trim()] = $p.Split('=')[1].Trim()
    }
    $script:resolved = @()

    [AppDomain]::CurrentDomain.add_AssemblyResolve([ResolveEventHandler] {
        param($s, $e)
        $name = ($e.Name -split ',')[0]
        foreach ($a in [AppDomain]::CurrentDomain.GetAssemblies()) { if ($a.GetName().Name -eq $name) { return $a } }
        $dir = Join-Path $cache $name.ToLowerInvariant()
        if (-not (Test-Path $dir)) { return $null }
        if ($script:pins.ContainsKey($name)) { $versions = @($script:pins[$name]) }
        else {
            $versions = @(Get-ChildItem $dir -Directory | Where-Object { $_.Name -match '^\d+(\.\d+){1,3}$' } |
                Sort-Object { [version]$_.Name } -Descending | ForEach-Object { $_.Name })
        }
        foreach ($v in $versions) {
            foreach ($tfm in $script:tfms) {
                $f = Join-Path $dir "$v\lib\$tfm\$name.dll"
                if (Test-Path $f) {
                    $script:resolved += $f.Substring($cache.Length + 1).Replace('\', '/')
                    return [Reflection.Assembly]::LoadFrom($f)
                }
            }
        }
        return $null
    })

    function Get-InnermostError($ErrorRecord) {
        $x = $ErrorRecord.Exception
        while ($x.InnerException) { $x = $x.InnerException }
        "$($x.GetType().Name): $($x.Message)"
    }

    try {
        $asm = [Reflection.Assembly]::LoadFrom($HostDll)
        $fw  = $asm.GetCustomAttributes([Runtime.Versioning.TargetFrameworkAttribute], $false)[0].FrameworkName
    }
    catch { [Console]::Error.WriteLine("cannot load ${HostDll}: $(Get-InnermostError $_)"); exit 3 }

    # a probe that does not parse would throw the same line in every arm and read as agreement
    $parseErrors = $null
    [void][Management.Automation.Language.Parser]::ParseFile($Probe, [ref]$null, [ref]$parseErrors)
    if ($parseErrors) { [Console]::Error.WriteLine("the probe does not parse under Windows PowerShell: line $($parseErrors[0].Extent.StartLineNumber): $($parseErrors[0].Message)"); exit 3 }

    $lines = New-Object System.Collections.ArrayList
    $threw = $false
    try { . $Probe | ForEach-Object { [void]$lines.Add([string]$_) } }
    catch { $threw = $true; [void]$lines.Add("THROWS $(Get-InnermostError $_)") }

    $result = @{ framework = $fw; clr = [string][Environment]::Version; threw = $threw; resolved = @($script:resolved); lines = @($lines) }
    [Console]::Out.WriteLine('##result ' + ($result | ConvertTo-Json -Depth 3 -Compress))
    exit 0
}

# --------------------------------------------------------------- parent: pwsh, but 5.1 parses the whole file, so 5.1 syntax here too

. "$PSScriptRoot/_shared.ps1"
$ErrorActionPreference = 'Stop'
$global:ScriptBaseName = 'netfx-asset-probe'

function Split-List([string[]] $Values) {
    return , @(($Values -join ',').Split(',', [StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { $_.Trim() })
}

if (-not $IsWindows) { Exit-WithError 'needs Windows PowerShell and the .NET Framework runtime' }
if (-not $Probe -or -not (Test-Path -LiteralPath $Probe)) { Exit-WithError "no probe file at '$Probe'" -NextAction 'pass -Probe <file.ps1>' }
$Probe = (Resolve-Path -LiteralPath $Probe).Path
if ($ConsumerTfm -notin 'net481', 'net48', 'net472', 'net471', 'net47', 'net462', 'net461') { Exit-WithError "-ConsumerTfm '$ConsumerTfm' is not net461..net481" }
foreach ($p in (Split-List $Pin)) { if ($p -notmatch '^[^=]+=[^=]+$') { Exit-WithError "-Pin entry '$p' is not package=version" } }

$cache   = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $env:USERPROFILE '.nuget/packages' }
$cache   = [IO.Path]::GetFullPath($cache).TrimEnd('\')
$arms    = @()
$folders = Split-List $Asset

if ($folders.Count -gt 0) {
    $package = Join-Path $cache 'linq2db'
    if (-not $Version) {
        $Version = Get-ChildItem $package -Directory -ErrorAction Ignore | Where-Object Name -match '^\d+(\.\d+){1,3}$' |
            Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1 -ExpandProperty Name
        if (-not $Version) { Exit-WithError "no linq2db package in $cache" -NextAction 'restore a project that references linq2db, or pass only -Dll with -Asset ""' }
    }
    foreach ($f in $folders) { $arms += [ordered]@{ arm = $f; dll = (Join-Path $package "$Version/lib/$f/linq2db.dll") } }
}
foreach ($d in (Split-List $Dll)) {
    if ($d -notmatch '^([^=]+)=(.+)$') { Exit-WithError "-Dll entry '$d' is not name=path" }
    $arms += [ordered]@{ arm = $Matches[1]; dll = [IO.Path]::GetFullPath($Matches[2], $PWD.Path) }
}
if ($arms.Count -eq 0) { Exit-WithError 'no arm to run' -NextAction 'pass -Asset and/or -Dll' }
foreach ($a in $arms) {
    if (-not (Test-Path -LiteralPath $a.dll)) { Exit-WithError "arm '$($a.arm)': no file at $($a.dll)" -NextAction 'restore that package version, or fix the path' }
}

$shared = "$PSScriptRoot/_shared.ps1"
$self   = $PSCommandPath
$pins   = $Pin -join ','
# -Parallel returns in completion order, so results are put back by arm
$runs = $arms | ForEach-Object -ThrottleLimit 4 -Parallel {
    . $using:shared
    $argList = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $using:self,
        '-Probe', $using:Probe, '-ConsumerTfm', $using:ConsumerTfm, '-HostDll', $_.dll, '-HostCache', $using:cache)
    if ($using:pins) { $argList += @('-Pin', $using:pins) }
    [pscustomobject]@{ arm = $_.arm; run = (Invoke-Process -FilePath 'powershell.exe' -ArgumentList $argList) }
}

$out     = @()
$control = $null
foreach ($a in $arms) {
    $run  = ($runs | Where-Object arm -eq $a.arm | Select-Object -First 1).run
    $line = $run.stdout -split "`r?`n" | Where-Object { $_.StartsWith('##result ') } | Select-Object -Last 1
    if (-not $run.ok -or -not $line) { Exit-WithError "arm '$($a.arm)' did not run (exit $($run.code)): $(($run.stderr + $run.stdout).Trim())" }
    $r     = $line.Substring(9) | ConvertFrom-Json
    $lines = @($r.lines)
    $text  = $lines -join "`n"
    if ($null -eq $control) { $control = $text }
    $out += [ordered]@{
        arm           = $a.arm
        dll           = $a.dll.Replace('\', '/')
        framework     = $r.framework
        clr           = $r.clr
        threw         = $r.threw
        sameAsControl = [string]::Equals($text, $control, [StringComparison]::Ordinal)
        resolved      = @($r.resolved)
        lines         = $lines
    }
}

Write-JsonOutput ([ordered]@{ ok = $true; control = $arms[0].arm; arms = $out })
