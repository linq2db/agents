#!/usr/bin/env pwsh
<#
Runs a pack that `worktree-probe-arms.ps1 -PackTo <name>` wrote, on a machine that has a copy of the worktree without `.git`.

Usage, in that copy (no arguments; the pack has them):

    pwsh -NoProfile -File <name>/worktree-probe-arms-packed.ps1

worktree-probe-arms.ps1 swaps Source/ through git. So this script first makes a git repository in the copy, with one commit per
arm from the packed Source/ folders, and then runs worktree-probe-arms.ps1 from the pack as usual. Tests/ is what the copy has.

It replaces Source/ of the folder above the pack, and refuses to run when that folder has a `.git`: it is for throwaway copies.

Leaves in .build/.agents/<name>/ of the copy: result.json (the JSON that worktree-probe-arms.ps1 describes; its `commit` values
are the original ones, its paths are those of this machine), the run logs and the probe logs. Exits with the code of
worktree-probe-arms.ps1.
#>
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_shared.ps1"

$root   = Split-Path -Parent $PSScriptRoot
$name   = Split-Path -Leaf   $PSScriptRoot
$source = Join-Path $root 'Source'

if (Test-Path -LiteralPath (Join-Path $root '.git'))         { Exit-WithError "$root has a .git: it is not a throwaway copy" -NextAction 'run worktree-probe-arms.ps1 there without -PackTo' }
if (-not (Test-Path -LiteralPath "$PSScriptRoot/map.json"))  { Exit-WithError "no pack in $PSScriptRoot" -NextAction 'write one with worktree-probe-arms.ps1 -PackTo <name>' }

$map       = Get-Content -LiteralPath "$PSScriptRoot/map.json"       -Raw | ConvertFrom-Json -AsHashtable
$arguments = Get-Content -LiteralPath "$PSScriptRoot/arguments.json" -Raw | ConvertFrom-Json -AsHashtable

function Invoke-LocalGit
{
	$output = git -C $root -c user.name=probe -c user.email=probe@localhost @args
	if ($LASTEXITCODE -ne 0) { Exit-WithError "git $($args -join ' ') failed" -NextAction 'read the git error above' }
	return $output
}

function Set-Source([string] $zip)
{
	# On a Windows server the delete failed with "The directory is not empty" on every run; one retry was enough. (#6831)
	for ($attempt = 1; $attempt -le 15 -and (Test-Path -LiteralPath $source); $attempt++)
	{
		try   { Remove-Item -LiteralPath $source -Recurse -Force -Confirm:$false }
		catch { if ($attempt -ge 15) { throw }; Start-Sleep -Seconds 1 }
	}
	[IO.Compression.ZipFile]::ExtractToDirectory("$PSScriptRoot/$zip", $root)
	Invoke-LocalGit add --all --force Source
}

Invoke-LocalGit init --quiet
Invoke-LocalGit config core.autocrlf false
Invoke-LocalGit config core.fileMode false
# Keeps every byte: with the repository's own attributes a restored file could come back with other line endings, and a
# multi-line mutation would no longer match it.
New-Item -ItemType Directory -Force "$root/.git/info" | Out-Null
[IO.File]::WriteAllText("$root/.git/info/attributes", "* -text -ident -filter -working-tree-encoding`n")

Set-Source 'source-head.zip'
Invoke-LocalGit add --all --force Tests
Invoke-LocalGit commit --quiet --no-verify -m "head $($map.head)"

foreach ($arm in $map.arms.Values)
{
	Set-Source $arm.source
	$tree   = Invoke-LocalGit write-tree
	$commit = Invoke-LocalGit commit-tree $tree -p HEAD -m "arm $($arm.commit)"
	Invoke-LocalGit update-ref $arm.ref $commit
}
if ($map.arms.Count -gt 0) { Set-Source 'source-head.zip' }

if (Test-Path -LiteralPath "$PSScriptRoot/fix/Source") { Copy-Item -Path "$PSScriptRoot/fix/Source" -Destination $root -Recurse -Force }

$out = Join-Path $root ".build/.agents/$name"
New-Item -ItemType Directory -Force $out | Out-Null

if ($arguments.ProbeLog)
{
	$arguments.ProbeLog = Join-Path $root $arguments.ProbeLog
	$env:PROBE_LOG      = $arguments.ProbeLog
	New-Item -ItemType Directory -Force (Split-Path -Parent $arguments.ProbeLog) | Out-Null
}
if (Test-Path -LiteralPath "$PSScriptRoot/mutations.json") { $arguments.MutateFile = "$PSScriptRoot/mutations.json" }

$global:LASTEXITCODE = 0
& "$PSScriptRoot/worktree-probe-arms.ps1" -Worktree $root -PackMap "$PSScriptRoot/map.json" -OutDir $out -OutFile "$out/result.json" @arguments
exit $LASTEXITCODE
