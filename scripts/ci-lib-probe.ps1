#!/usr/bin/env pwsh
#requires -Version 7
<#
Run one C# file of queries on two or more linq2db.dll builds and on several databases, and compare the outputs.

Why this script exists
----------------------
"Works on master, throws on the PR" can be settled on CI binaries, without a local build (evidence-discipline.md ->
"The same recipe can run the queries on a real server"). Each probe used to rebuild the same loader by hand, and most
of that time went into the drivers: native parts, their dependencies, the order they load in. This script holds that
part. The queries stay yours.

Usage (via the PowerShell tool, from the linq2db checkout):

    .claude/scripts/ci-linq2db-lib.ps1 -RunId <PR build run>     -OutDir .build/.agents/pr6695/head
    .claude/scripts/ci-linq2db-lib.ps1 -RunId <master build run> -OutDir .build/.agents/pr6695/base
    .claude/scripts/ci-lib-probe.ps1 -Libs 'base=.build/.agents/pr6695/base,head=.build/.agents/pr6695/head' `
        -Probe .build/.agents/pr6695/probe.cs -Providers 'SqlCe,SqlServer.2022,Informix.DB2' -OutDir .build/.agents/pr6695/out

-Libs       name=folder pairs, each folder holding a linq2db.dll. The first one is what the others are compared with.
            A released version works too, to see whether a defect is already in a release: pass its folder in the NuGet cache,
            e.g. 'master=<folder>,r660=<home>/.nuget/packages/linq2db/6.6.0/lib/net10.0'. A release can lack a provider, and
            its run is then `ok: false`: 6.0.0 has no DuckDB. (#6950)
-Probe      a C# file with this entry point (its own `using` lines at the top):

                public static class Probe
                {
                    public static void Run(string provider, LinqToDB.DataOptions options, string id) { … }
                }

            Print one line per case with `ProbeCase.Run("name", () => <value or list>)`: it prints the value, or
            THROWS with the server's error, and goes on. End every table name with `id` and drop the tables in a
            `finally`: `id` is random, so parallel runs don't collide, and it reads ID in the output. Include a case
            that must pass on every build and, when there is one, a case that is known to differ.
            A case name can't contain ` = `: the run stops there. The table splits each line at the first one, so such cases
            would overwrite each other. (#6749)
            In a CompiledQuery, write `db.GetTable<T>().TableName(_name)` inside the lambda, with the name in a static
            field. A helper method that returns the table fails there on every build with "The LINQ expression could not
            be converted to SQL", which reads like a library error.
            An association reads its table under the mapped name: `.TableName(…)` on the outer query doesn't reach it. For a
            probe with associations, map fixed table names and run it on file databases only. (#6732: "no such table" on
            every build, and the probe had to be written again.)
            To capture the SQL, read `TraceInfo.SqlText`. `TraceInfo.CommandText` is null for ordinary queries. (#5900)
            Inside a transaction the first traced text is `BeginTransaction`, not your statement: keep the
            DELETE / UPDATE / INSERT texts, or the SQL of the builds is never compared. (#6742)
            Read the printed SQL before you conclude that a shape works: the optimizer can remove the join
            that the case was meant to test, such as a self-join on the key. (#6958)
            Firebird: `DROP TABLE` in the `finally` can fail with "object in use". Close the connection, call
            `FbConnection.ClearAllPools()` and drop on a new connection. Drop only the tables that end with this run's
            `id`: a cleanup by name prefix also drops the tables of a parallel run. (#6033) Drop with
            `db.DropTable<T>(name)`: a raw `DROP TABLE` with an unquoted name doesn't find the table, and it stays on the
            server. (#6936)
            Sybase: a mapped insert of a decimal into a text column is refused, so fill such a column with plain SQL. Put a
            decimal division last or in a probe of its own: one broke the connection on both builds, which lost every case
            after it and left the tables behind. (#6033)
-Providers  configuration names as in DataProviders.json. SqlCe, SQLite.MS, DuckDB, Access.LibRed.Accdb and
            Access.Ace.Odbc run on a new empty file that is deleted afterwards. The others use the connection string of
            that name from UserDataProviders.json, then DataProviders.json: start and reserve those servers first.
            YDB creates a table only when it has a primary key: map one on every table of the probe.
-Config     another file of that shape to read the connection strings from.
-Package    extra NuGet package ids to load, for a provider this script has no list for.
-Throttle / -TimeoutSeconds   processes at a time and the limit of each one. Default 4 and 120, or 2 and 500 when the CPU load
            is 90% or more at the start (Windows only; elsewhere pass them on a busy machine). `limits` in the output has the
            values used. (#6145: at 100% all four runs timed out on 120 s, with empty logs.) A run over the limit is killed before its `finally`, so its tables stay on the server: its log ends with
            their name suffix. Drop them. (#6723: 24 of 36 runs were killed, and one left a table on SQL Server.)

Driver packages come from the NuGet cache, in the version Directory.Packages.props pins when it is there, else the
newest. Each build and provider runs in its own process, at normal priority: on a full machine a short low-priority one never gets to run.

Probes run on the runtime of the `pwsh` that starts them, now .NET 11. When a result depends on the driver or the BCL (decimal,
money, dates), repeat it on .NET 10 before reporting it, in a scratch project as described in `evidence-discipline.md`. (#5900:
decimal keys failed on .NET 11 only)

Every log starts with `# linq2db <version>, <provider class>, linq2db.dll <hash> <file time>`, the build that really ran. A
local build has a plain version such as `6.7.0`, so only the hash (first 8 digits of the SHA-256) tells two of them apart;
`libs[]` has it too (#6743). A run on another build than the one asked for is `ok: false`. The comparison leaves that line out. (#6581: one log of the PR build was a copy of the master
result, and nothing in it showed which build had run.)

-Table      build names in column order, e.g. 'base,head'. Writes <OutDir>/table.txt: for each provider one row per case, one column
            per build. The cases that gave the same value on every build follow below it, one line each with that value: the same
            wrong value on every build is a result too. (#6863: an insert that returned no identity on any build was only counted.)
            A name that isn't in -Libs is read from the log an earlier run left in the same -OutDir, so a new head can
            be compared without running the old builds again. Its column is marked `earlier log`: keep the probe unchanged between
            the two runs. (#6581: seven rounds each had a table script of their own.)
            When the probe itself compares with the expected value and returns exactly `right` for a match, the table also lists,
            for each later build, the cases that are right on the first one and not there. (#6735: that list was made by hand
            four times.)
            Only what `ProbeCase` printed is a case, unless the probe never calls it. Of a value with several lines, such as SQL,
            the table compares the first line only: `differences` has the others. (#6744: 25 cases were counted as 34.)

Output is a single JSON document: { ok, limits, libs[], runs[], differences[], table }. A run is { lib, provider, ok, timedOut, version,
log }, and `log` has the whole output. `ok: false` means that the run did not finish or ran another build, so it is "not
tested", never "same".
A difference is { provider, lib, onlyInFirst[], onlyHere[] }. The number of an expression in an error text, `(#-412531623)`, is
new in every process: the comparison and the table read it as `(#)`. `table` is the path of the table, or null. Exit codes: 0 = every run finished, 2 = some did not.
#>

[CmdletBinding(DefaultParameterSetName = 'Parent')]
param(
	[Parameter(Mandatory, ParameterSetName = 'Parent')][string]$Libs,
	[Parameter(Mandatory)][string]$Probe,
	[Parameter(Mandatory, ParameterSetName = 'Parent')][string]$Providers,
	[Parameter(Mandatory)][string]$OutDir,
	[string]$Config,
	[string]$Package,
	[Parameter(ParameterSetName = 'Parent')][string]$Table,
	[Parameter(ParameterSetName = 'Parent')][int]$Throttle       = 4,
	[Parameter(ParameterSetName = 'Parent')][int]$TimeoutSeconds = 120,

	# Set by the script itself for the process of one build and one provider.
	[Parameter(Mandatory, ParameterSetName = 'Child')][string]$LibDir,
	[Parameter(Mandatory, ParameterSetName = 'Child')][string]$Provider,
	[Parameter(Mandatory, ParameterSetName = 'Child')][string]$Id
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_shared.ps1"

$scratchProviders = 'SqlCe', 'SQLite.MS', 'DuckDB', 'Access.LibRed.Accdb', 'Access.Ace.Odbc'

function Split-List([string]$Value)
{
	@($Value.Split(',', [StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Get-ConnectionEntry([string]$Name)
{
	$files = if ($Config) { @($Config) } else { @('UserDataProviders.json', 'DataProviders.json') }
	foreach ($file in $files | Where-Object { Test-Path $_ })
	{
		$json = Get-Content -Raw $file | ConvertFrom-Json -AsHashtable
		foreach ($section in 'MyConnectionStrings', 'LocalConnectionStrings', 'CommonConnectionStrings')
		{
			$connections = if ($json[$section]) { $json[$section]['Connections'] }
			if ($connections -and $connections[$Name] -and $connections[$Name]['ConnectionString']) { return $connections[$Name] }
		}
	}
}

# The lines of a log that two builds can be compared by. What comes before the header is the compiler's: it can quote
# source lines of the probe there (CS9236). (#6744)
function Get-ComparableLines([string]$Log)
{
	$lines  = [string[]]@(Get-Content $Log)
	$header = [array]::FindIndex($lines, [Predicate[string]]{ $args[0] -like '# linq2db *' })
	@($lines | Select-Object -Skip ($header + 1) | Where-Object { $_ -notlike "# cases`t*" } | ForEach-Object { $_ -replace '\(#-?\d+\)', '(#)' })
}

# The names ProbeCase printed. None for a probe that prints its own lines, and for a log from before the list existed.
function Get-CaseNames([string]$Log)
{
	@(Get-Content $Log | Where-Object { $_ -like "# cases`t*" } | ForEach-Object { ($_ -replace '\(#-?\d+\)', '(#)').Split("`t") | Select-Object -Skip 1 })
}

# The start of a value. For a translation error, its details, because every one starts with the same sentence.
function Get-TableCell([string]$Value)
{
	if ($Value -match "^(THROWS \w+): .*Additional details: '(.+)") { $Value = "$($Matches[1]): $($Matches[2])" }
	$Value.Length -le 60 ? $Value : $Value.Substring(0, 59) + '…'
}

function Write-Table([string[]]$ProviderNames, [string[]]$Columns, [object[]]$Results, [string]$Path)
{
	$lines = foreach ($p in $ProviderNames)
	{
		"##### $p"
		$cases  = [ordered]@{}
		$tested = @(foreach ($column in $Columns)
		{
			$log    = "$(Split-Path $Path)/$p-$column.log"
			$run    = $Results | Where-Object { $_.provider -eq $p -and $_.lib -eq $column }
			$text   = (Test-Path $log) ? (Get-Content -Raw $log) : ''
			$header = [regex]::Match($text, '(?m)^# linq2db (\S+), ').Groups[1].Value
			$dll    = [regex]::Match($text, '(?m)^# linq2db .*, linq2db\.dll (\S+) ').Groups[1].Value
			$isDone = $header -and ($run ? $run.ok : $text -notmatch '(?m)^(TIMED OUT|RUN FAILED|WRONG BUILD)')
			"  $column = " + ($text ? "$($header)$($dll ? " ($dll)" : '')$($run ? '' : ', earlier log')$($isDone ? '' : ', NOT TESTED - the run did not finish')" : 'NOT TESTED - no log')
			if (-not $isDone) { continue }
			$printed = @(Get-CaseNames $log)
			foreach ($line in Get-ComparableLines $log)
			{
				if ($line -notmatch '^(.+?) = (?!= )(.*)$') { continue }
				if ($printed.Count -and $Matches[1] -cnotin $printed) { continue }
				if (-not $cases.Contains($Matches[1])) { $cases[$Matches[1]] = @{} }
				$cases[$Matches[1]][$column] = $Matches[2]
			}
			[pscustomobject]@{ column = $column }
		})
		$tested | Where-Object { $_ -is [string] }
		$names = @($tested | Where-Object { $_ -isnot [string] } | ForEach-Object column)
		if ($names.Count -eq 0) { continue }

		$same = [System.Collections.Generic.List[string]]::new()
		$rows = @(foreach ($case in $cases.Keys)
		{
			$values = @($names | ForEach-Object { $cases[$case].Contains($_) ? $cases[$case][$_] : '(no such case)' })
			$isSame = @($values | Select-Object -Unique).Count -eq 1
			if ($isSame -and $values[0] -notlike 'THROWS*') { $same.Add(("    {0,-32} {1}" -f $case, (Get-TableCell $values[0])).TrimEnd()); continue }
			"  {0} {1,-32} {2}" -f ($isSame ? ' ' : '*'), $case, (@($values | ForEach-Object { '{0,-62}' -f (Get-TableCell $_) }) -join '').TrimEnd()
		})
		"  $($cases.Count) cases, $($cases.Count - $rows.Count) with the same value on every build, listed last; * = the builds differ"
		foreach ($other in $names | Select-Object -Skip 1)
		{
			$lost = @($cases.Keys | Where-Object { $cases[$_][$names[0]] -ceq 'right' -and $cases[$_][$other] -cne 'right' })
			if ($lost.Count) { "  right on $($names[0]), not on $($other) ($($lost.Count)): $($lost -join '; ')" }
		}
		if ($rows.Count) { "    {0,-32} {1}" -f 'case', (@($names | ForEach-Object { '{0,-62}' -f $_ }) -join '').TrimEnd(); $rows }
		if ($same.Count) { '    same on every build:'; $same }
	}
	[IO.File]::WriteAllLines($Path, [string[]]@($lines))
}

if ($PSCmdlet.ParameterSetName -eq 'Parent')
{
	if (-not (Test-Path $Probe)) { Exit-WithError "no probe file $Probe" -NextAction 'write the C# file first' }
	if ($Config -and -not (Test-Path $Config)) { Exit-WithError "no config file $Config" -NextAction 'pass an existing -Config, or drop it' }

	$libList = @(foreach ($pair in Split-List $Libs)
	{
		$name, $dir = $pair -split '=', 2
		if (-not $dir -or -not (Test-Path "$dir/linq2db.dll")) { Exit-WithError "no linq2db.dll for '$pair'" -NextAction "pass -Libs 'name=folder,…'; ci-linq2db-lib.ps1 fills such a folder" }
		$dir = (Resolve-Path $dir).Path
		[pscustomobject]@{ name = $name; dir = $dir; productVersion = (Get-Item "$dir/linq2db.dll").VersionInfo.ProductVersion; hash = (Get-FileHash "$dir/linq2db.dll" -Algorithm SHA256).Hash.Substring(0, 8).ToLowerInvariant() }
	})
	$providerList = Split-List $Providers

	foreach ($name in $providerList | Where-Object { $_ -notin $scratchProviders })
	{
		if (-not (Get-ConnectionEntry $name)) { Exit-WithError "no connection string named '$name'" -NextAction 'use a name from DataProviders.json, or pass -Config' }
	}

	New-Item -ItemType Directory -Force $OutDir | Out-Null
	$outFull   = (Resolve-Path $OutDir).Path
	$probeFull = (Resolve-Path $Probe).Path
	$pwsh      = (Get-Process -Id $PID).Path

	$cpuLoad = $IsWindows ? [int](Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average : $null
	if ($cpuLoad -ge 90)
	{
		if (-not $PSBoundParameters.ContainsKey('Throttle'))       { $Throttle       = 2 }
		if (-not $PSBoundParameters.ContainsKey('TimeoutSeconds')) { $TimeoutSeconds = 500 }
	}

	$runs = @(foreach ($p in $providerList) { foreach ($lib in $libList) {
		[pscustomobject]@{ lib = $lib.name; dir = $lib.dir; version = $lib.productVersion; hash = $lib.hash; provider = $p; id = 'P' + [guid]::NewGuid().ToString('N').Substring(0, 7).ToUpperInvariant() }
	} })

	$results = @($runs | ForEach-Object -ThrottleLimit $Throttle -Parallel {
		$run  = $_
		$log  = "$using:outFull/$($run.provider)-$($run.lib).log"
		$info = [Diagnostics.ProcessStartInfo]::new($using:pwsh)
		$info.RedirectStandardOutput = $info.RedirectStandardError = $true
		$info.StandardOutputEncoding = $info.StandardErrorEncoding = [Text.Encoding]::UTF8
		$info.CreateNoWindow         = $true
		$info.WorkingDirectory       = (Get-Location).Path
		$arguments = @('-NoProfile', '-NonInteractive', '-File', $using:PSCommandPath, '-LibDir', $run.dir, '-Provider', $run.provider, '-Id', $run.id, '-Probe', $using:probeFull, '-OutDir', $using:outFull)
		if ($using:Config)  { $arguments += '-Config',  $using:Config }
		if ($using:Package) { $arguments += '-Package', $using:Package }
		$arguments | ForEach-Object { $info.ArgumentList.Add($_) }

		$process  = [Diagnostics.Process]::Start($info)
		$stdout   = $process.StandardOutput.ReadToEndAsync()
		$stderr   = $process.StandardError.ReadToEndAsync()
		$finished = $process.WaitForExit($using:TimeoutSeconds * 1000)
		if (-not $finished) { $process.Kill($true); $process.WaitForExit(); Remove-Item "$using:outFull/$($run.provider)-$($run.id).*" -Force -ErrorAction Ignore }

		$text = ($stdout.Result + $stderr.Result).Replace($run.id, 'ID')
		if (-not $finished) { $text += "TIMED OUT after $($using:TimeoutSeconds) s, its table names end with $($run.id)`n" }
		$version = [regex]::Match($text, '(?m)^# linq2db (\S+), ').Groups[1].Value
		$hash    = [regex]::Match($text, '(?m)^# linq2db .*, linq2db\.dll (\S+) ').Groups[1].Value
		$isAsked = $version -eq $run.version -and $hash -eq $run.hash
		if ($version -and -not $isAsked) { $text += "WRONG BUILD: $version $hash ran, $($run.version) $($run.hash) was asked for`n" }
		[IO.File]::WriteAllText($log, $text)

		[pscustomobject]@{ lib = $run.lib; provider = $run.provider; ok = $finished -and $process.ExitCode -eq 0 -and $isAsked; timedOut = -not $finished; version = $version; log = $log }
	})

	$differences = @(foreach ($p in $providerList)
	{
		$first = $results | Where-Object { $_.provider -eq $p -and $_.lib -eq $libList[0].name }
		foreach ($other in $results | Where-Object { $_.provider -eq $p -and $_.lib -ne $libList[0].name })
		{
			if (-not $first.ok -or -not $other.ok) { continue }
			$diff = @(Compare-Object (Get-ComparableLines $first.log) (Get-ComparableLines $other.log) -CaseSensitive)
			if ($diff.Count -eq 0) { continue }
			[pscustomobject]@{
				provider    = $p
				lib         = $other.lib
				onlyInFirst = @($diff | Where-Object SideIndicator -eq '<=' | ForEach-Object InputObject)
				onlyHere    = @($diff | Where-Object SideIndicator -eq '=>' | ForEach-Object InputObject)
			}
		}
	})

	$tableFile = $null
	if ($Table)
	{
		$tableFile = "$outFull/table.txt"
		Write-Table -ProviderNames $providerList -Columns (Split-List $Table) -Results $results -Path $tableFile
	}

	$ok = -not ($results | Where-Object { -not $_.ok })
	Write-JsonOutput ([pscustomobject]@{
		ok          = $ok
		limits      = [pscustomobject]@{ throttle = $Throttle; timeoutSeconds = $TimeoutSeconds; cpuLoad = $cpuLoad }
		libs        = @($libList | Select-Object name, productVersion)
		runs        = @($results | Sort-Object provider, lib)
		differences = $differences
		table       = $tableFile
	})
	exit ($ok ? 0 : 2)
}

# One build, one provider -------------------------------------------------------------------------------------------

[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$cache = $env:NUGET_PACKAGES ? $env:NUGET_PACKAGES : "$HOME/.nuget/packages"
$pins  = (Test-Path 'Directory.Packages.props') ? (Get-Content -Raw 'Directory.Packages.props') : ''

# Finds what a driver references and nobody loaded: the package named like the assembly, in the version Import-Package
# would take, else the lowest one that is high enough, as NuGet would. The runtime can ask for the driver itself, from
# another thread and before Import-Package loads it. Two versions with one assembly version then fail with "A different
# copy of assembly … is already loaded", so both must pick the same file. (#6033: Microsoft.Data.SqlClient 7.1.1 and 7.1.2)
# In C#, because a driver can ask from a thread without a PowerShell runspace.
Add-Type -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.Loader;
using System.Text.RegularExpressions;

public static class NuGetCache
{
    static string _root;
    static string _pins;

    static readonly ConcurrentDictionary<string, string> _imported = new(StringComparer.OrdinalIgnoreCase);

    public static void Resolve(string root, string pins)
    {
        _root = root;
        _pins = pins;
        AssemblyLoadContext.Default.Resolving += Load;
    }

    // The folder Import-Package loads from: the pinned version, else the newest.
    public static string Import(string id)
    {
        var folder = Pinned(id) ?? Folders(id).LastOrDefault().dir;
        if (folder != null) _imported[id] = folder;
        return folder;
    }

    static (string dir, Version version)[] Folders(string id)
    {
        var package = Path.Combine(_root, id.ToLowerInvariant());
        return !Directory.Exists(package) ? new (string, Version)[0] : Directory.GetDirectories(package)
            .Select(d => (dir: d, version: Parse(Path.GetFileName(d))))
            .OrderBy(d => d.version)
            .ToArray();
    }

    static string Pinned(string id)
    {
        var pinned = Regex.Matches(_pins, "Include=\"" + Regex.Escape(id) + "\"[^>]*Version=\"([^\"]+)\"", RegexOptions.IgnoreCase).Select(m => m.Groups[1].Value).ToList();
        return Folders(id).LastOrDefault(d => pinned.Contains(Path.GetFileName(d.dir), StringComparer.OrdinalIgnoreCase)).dir;
    }

    static Assembly Load(AssemblyLoadContext context, AssemblyName name)
    {
        // Only the build under test: the cache holds a released linq2db, which then runs in its place.
        if (name.Name == "linq2db") return null;

        var folders = Folders(name.Name);
        var fitting = folders.Where(d => name.Version == null || d.version >= new Version(name.Version.Major, name.Version.Minor, Math.Max(0, name.Version.Build))).ToList();
        var pinned  = Pinned(name.Name);
        var best    = _imported.TryGetValue(name.Name, out var imported) ? imported
            : fitting.Any(d => d.dir == pinned) ? pinned
            : fitting.Concat(folders.AsEnumerable().Reverse()).FirstOrDefault().dir;
        var lib  = best == null ? null : LibFolder(best);
        var file = lib  == null ? null : Path.Combine(lib, name.Name + ".dll");
        return file != null && File.Exists(file) ? context.LoadFromAssemblyPath(file) : null;
    }

    public static Version Parse(string text)
    {
        return Version.TryParse(text.Split('-')[0], out var v) ? new Version(v.Major, v.Minor, Math.Max(0, v.Build), Math.Max(0, v.Revision)) : new Version(0, 0, 0, 0);
    }

    public static string LibFolder(string package)
    {
        foreach (var parent in new[] { "runtimes/win/lib", "lib" })
        {
            var path = Path.Combine(package, parent);
            if (!Directory.Exists(path)) continue;

            var best = Directory.GetDirectories(path)
                .Select(d => (dir: d, rank: Rank(Path.GetFileName(d))))
                .Where(d => d.rank > 0)
                .OrderByDescending(d => d.rank)
                .FirstOrDefault().dir;
            if (best != null) return best;
        }
        return null;
    }

    static int Rank(string tfm)
    {
        if (tfm.StartsWith("netstandard2.")) return tfm == "netstandard2.1" ? 2 : 1;
        return tfm.StartsWith("net") && Version.TryParse(tfm.Substring(3), out var v) && v.Major >= 5 && v.Major <= Environment.Version.Major ? 10 + v.Major : 0;
    }
}

public static class ProbeError
{
    public static string Describe(Exception ex)
    {
        while (ex.InnerException != null) ex = ex.InnerException;
        return "RUN FAILED " + ex.GetType().Name + ": " + ex.Message + Environment.NewLine + ex.StackTrace;
    }
}
'@
[NuGetCache]::Resolve($cache, $pins)

function Get-PackageFolder([string]$PackageId)
{
	$folder = [NuGetCache]::Import($PackageId)
	if (-not $folder) { throw "package $PackageId is not in $cache" }
	$folder
}

function Import-Package([string]$PackageId)
{
	$folder = Get-PackageFolder $PackageId
	Get-ChildItem "$folder/runtimes/win-x64/native" -Filter '*.dll' -ErrorAction Ignore | ForEach-Object { [void][Runtime.InteropServices.NativeLibrary]::Load($_.FullName) }
	$lib = [NuGetCache]::LibFolder($folder)
	if ($lib) { Get-ChildItem $lib -Filter '*.dll' | ForEach-Object { [void][Reflection.Assembly]::LoadFrom($_.FullName) } }
}

$libRed   = 'LibRed.Core', 'LibRed.Engine', 'LibRed.Sql', 'LibRed.Ado'
$scratch  = "$OutDir/$Provider-$Id"
$isAccess = $Provider -in 'Access.LibRed.Accdb', 'Access.Ace.Odbc'
$exitCode = 0

try
{
	$packages, $connection, $driver = switch -Regex ($Provider)
	{
		# LibRed also creates the file for the ODBC driver, which can't create one.
		'^Access\.LibRed\.Accdb$' { $libRed, "Data Source=$scratch.accdb", $null; break }
		'^Access\.Ace\.Odbc$'     { $libRed, "Driver={Microsoft Access Driver (*.mdb, *.accdb)};Dbq=$scratch.accdb;ExtendedAnsiSQL=1", $null; break }
		'^SqlCe$'                 { @(), "Data Source=$scratch.sdf", $null; break }
		'^SQLite\.MS$'            { ('SQLitePCLRaw.core', 'SQLitePCLRaw.provider.e_sqlite3', 'SQLitePCLRaw.config.e_sqlite3', 'SQLitePCLRaw.lib.e_sqlite3', 'Microsoft.Data.Sqlite.Core'), "Data Source=$scratch.sqlite;Pooling=False", 'SQLite.MS'; break }
		'^DuckDB$'                { ('DuckDB.NET.Bindings.Full', 'DuckDB.NET.Data.Full'), "Data Source=$scratch.duckdb", 'DuckDB'; break }
		default
		{
			$entry = Get-ConnectionEntry $Provider
			$list  = switch -Regex ($Provider)
			{
				'^SqlServer\..*\.MS$'                 { 'Microsoft.Data.SqlClient.SNI.runtime', 'Microsoft.Data.SqlClient'; break }
				'^SqlServer\.'                        { 'runtime.win-x64.runtime.native.System.Data.SqlClient.sni', 'System.Data.SqlClient'; break }
				'^(MySqlConnector\.|MariaDB\.|ClickHouse\.MySql$)' { 'MySqlConnector'; break }
				'^ClickHouse\.Driver$'                { 'ClickHouse.Driver'; break }
				'^MySql\.'                            { 'MySql.Data'; break }
				'^PostgreSQL\.'                       { 'Npgsql'; break }
				'^Oracle\..*Managed$'                 { 'Oracle.ManagedDataAccess.Core'; break }
				'^Firebird\.'                         { 'FirebirdSql.Data.FirebirdClient'; break }
				'^Sybase\.Managed$'                   { 'AdoNetCore.AseClient'; break }
				'^(DB2|Informix\.DB2)$'               { 'Net.IBM.Data.Db2'; break }
				'^SapHana\.Native$'                   { 'Sap.Data.Hana.Net.v10.0'; break }
				'^YDB$'                               { 'Ydb.Sdk'; break }
				default { if (-not $Package) { throw "no driver list for $Provider, pass -Package" } }
			}
			@($list), $entry['ConnectionString'], $entry['Provider']
		}
	}

	if ('Net.IBM.Data.Db2' -in $packages)
	{
		# Before the driver loads. The Windows client can still garble an error text; the error code is right.
		$env:PATH        = "$(Get-PackageFolder 'Net.IBM.Data.Db2')/buildTransitive/clidriver/bin;$env:PATH"
		$env:DB2CODEPAGE = '1208'
		if ($Provider -eq 'Informix.DB2') { $env:DELIMIDENT = 'Y' }
	}

	@($packages) + @(Split-List $Package) | Where-Object { $_ } | ForEach-Object { Import-Package $_ }

	if ($Provider -eq 'SQLite.MS')       { [SQLitePCL.Batteries_V2]::Init() }
	if ($Provider -eq 'Access.Ace.Odbc') { [void][Reflection.Assembly]::Load('System.Data.Odbc') }
	if ($Provider -eq 'SqlCe')
	{
		# The Private assembly: the Desktop one reports "Native components … not loaded".
		$sqlCe = "$env:ProgramFiles/Microsoft SQL Server Compact Edition/v4.0/Private"
		[void][Runtime.InteropServices.NativeLibrary]::Load("$sqlCe/amd64/sqlceme40.dll")
		[void][Reflection.Assembly]::LoadFrom("$sqlCe/System.Data.SqlServerCe.dll")
		$engine = [Data.SqlServerCe.SqlCeEngine]::new($connection)
		try { $engine.CreateDatabase() } finally { $engine.Dispose() }
	}

	[void][Reflection.Assembly]::LoadFrom("$LibDir/linq2db.dll")

	$createAccess = $isAccess ? 'LinqToDB.DataProvider.Access.AccessTools.CreateDatabase(path, LinqToDB.DataProvider.Access.AccessProvider.LibRed);' : ''
	$source = (Get-Content -Raw $Probe) + @"

public static class ProbeCase
{
	internal static readonly System.Collections.Concurrent.ConcurrentQueue<string> Names = new System.Collections.Concurrent.ConcurrentQueue<string>();

	public static void Run(string name, System.Func<object> value)
	{
		if (name.Contains(" = ")) throw new System.ArgumentException("The case name '" + name + "' contains ' = ', which separates a name from its value. Rename the case.");
		string text;
		try
		{
			text = Format(value());
		}
		catch (System.Exception ex)
		{
			while (ex.InnerException != null) ex = ex.InnerException;
			text = "THROWS " + ex.GetType().Name + ": " + ex.Message.Replace("\r", "").Replace("\n", " ");
		}
		Names.Enqueue(name);
		System.Console.WriteLine(name + " = " + text);
	}

	static string Format(object value)
	{
		if (value is null)   return "null";
		if (value is string) return (string)value;
		if (value is System.Collections.IEnumerable list) return "[" + string.Join("; ", System.Linq.Enumerable.Select(System.Linq.Enumerable.Cast<object>(list), Format)) + "]";
		return System.Convert.ToString(value, System.Globalization.CultureInfo.InvariantCulture);
	}
}

public static class ProbeHost
{
	public static void Run(string name, string connectionString, string provider, string path, string id)
	{
		$createAccess
		LinqToDB.Data.DataConnection.SetConnectionStrings(new[] { new LinqToDB.Configuration.ConnectionStringSettings(name, connectionString, string.IsNullOrEmpty(provider) ? null : provider) });
		var options = LinqToDB.DataOptionsExtensions.UseConfiguration(new LinqToDB.DataOptions(), name);
		var library = typeof(LinqToDB.Data.DataConnection).Assembly;
		var version = System.Reflection.CustomAttributeExtensions.GetCustomAttribute<System.Reflection.AssemblyInformationalVersionAttribute>(library).InformationalVersion;
		var file    = library.Location;
		var hash    = System.Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.IO.File.ReadAllBytes(file))).Substring(0, 8).ToLowerInvariant();
		var time    = System.IO.File.GetLastWriteTimeUtc(file).ToString("yyyy-MM-dd HH:mm", System.Globalization.CultureInfo.InvariantCulture);
		using (var db = new LinqToDB.Data.DataConnection(options))
			System.Console.WriteLine("# linq2db " + version + ", " + db.DataProvider.GetType().Name + ", linq2db.dll " + hash + " " + time + " UTC");
		Probe.Run(name, options, id);
		if (!ProbeCase.Names.IsEmpty) System.Console.WriteLine("# cases\t" + string.Join("\t", ProbeCase.Names));
	}
}
"@
	# The reference assemblies pwsh ships: its loaded runtime assemblies fail with CS1069 on List<>.
	$references = @("$LibDir/linq2db.dll") + @(Get-ChildItem "$PSHOME/ref" -Filter '*.dll' | ForEach-Object FullName)
	Add-Type -TypeDefinition $source -ReferencedAssemblies $references -IgnoreWarnings -WarningAction SilentlyContinue

	[ProbeHost]::Run($Provider, $connection, $driver, "$scratch.accdb", $Id)
}
catch
{
	$exitCode = 1
	# In C#: PowerShell can't read any property of FbException, whose SqlState and SQLSTATE differ only in casing.
	[ProbeError]::Describe($_.Exception)
}
finally
{
	[GC]::Collect()
	[GC]::WaitForPendingFinalizers()
	Get-ChildItem $OutDir -Filter "$Provider-$Id.*" | ForEach-Object { try { Remove-Item $_.FullName -Force } catch { [Console]::Error.WriteLine("left $($_.TargetObject)") } }
}
exit $exitCode
