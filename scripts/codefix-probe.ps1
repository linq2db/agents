<#
Run one linq2db.Analyzers rule and its code fix on small C# cases, in-process, on one or more refs.

Why this script exists
----------------------
Reviewing a code fix means asking "is it offered here, and what does it write?" for dozens of small
sources, on the head and on the code before the fix. As NUnit fixtures that costs a build per arm.
This compiles the sources of `Source/LinqToDB.Analyzers` and `Source/LinqToDB.Analyzers.CodeFixes`
with the Roslyn that pwsh ships and applies the fix on an AdhocWorkspace: no `dotnet build`, no test
host, nothing written to the tree. (#6430 round 7, 2026-12-25: 8 shapes of a "hold the fix back" check
compared before and after the fix.)

It doesn't replace the fixtures: no Fix-All, no trivia check, and Roslyn is the version pwsh ships, not
the one the package is compiled against. It doesn't run the rewritten query either.

Usage (PowerShell tool, so that arrays bind):

    & .claude/scripts/codefix-probe.ps1 -Id L2DB1005 -CasesFile .build/.agents/cases.ps1 -Ref <before sha>,<head sha>

  -Id         diagnostic id. The analyzer and the code fix are found by it.
  -CasesFile  .ps1 that returns an ordered dictionary: case name -> statements put into the template.
              Or @{ Template = '...'; Cases = [ordered]@{ ... } }, with /*CASE*/ in the template.
              It runs as code: write it yourself, never take it from a PR.
  -Ref        git refs, or `worktree` for the files on disk (the default).
  -Only       case-sensitive regex over a case's name and statements; the other cases are not run (skipped counts them).
  -Action     equivalence key of the one action to look at. Default: every offered action.
  -RepoRoot   linq2db clone or worktree. Default: the current directory.
  -Linq2Db    linq2db package version the cases compile against (from the NuGet cache, net10.0). Default: the newest release.

A long case list is slow on a loaded machine. After a change to the code fix, first run the cases that the changed code can
reach with -Only, then the whole list in the background. (#6430 round 11: 277 cases took over 45 minutes at 100% CPU, and
only nine of them had the shape that the change was about.)

Give every case list a control for each expected answer: one case that must be offered and one that must not.

Default template: `ITable<Row> t, u`, `IQueryable<Row> s`, `bool f` as parameters; the method returns `object?`.
In the cases file, write "${h}?.X()" in a double-quoted string: PowerShell 7 reads "$h?" as a variable named `h?`.

Output (stdout, JSON):
    { id, roslyn, linq2db, skipped, refs: [ { ref, sha } ], differ: [ <case names whose answer changes between refs> ],
      cases: { <name>: { <ref>: "OFFERED <key> => <changed lines>" | "OFFERED, BROKEN (<CS id>) <key> => ..." |
               "HELD BACK" | "NOT REPORTED" | "BAD SOURCE <error>" | "THREW <message>" } } }
Exit 1 when a ref doesn't compile, or when a case is BAD SOURCE or THREW (the JSON is still written).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Id,
    [Parameter(Mandatory)][string]$CasesFile,
    [string[]]$Ref = @('worktree'),
    [string]$Only,
    [string]$Action,
    [string]$RepoRoot,
    [string]$Linq2Db
)

$ErrorActionPreference = 'Stop'
$global:ScriptBaseName = 'codefix-probe'
. "$PSScriptRoot/_shared.ps1"

$repo = if ($RepoRoot) { (Resolve-Path -LiteralPath $RepoRoot).ProviderPath } else { (Get-Location -PSProvider FileSystem).ProviderPath }
$folders = 'Source/LinqToDB.Analyzers', 'Source/LinqToDB.Analyzers.CodeFixes'
$arms = @($Ref | ForEach-Object { $_.Split(',', [StringSplitOptions]::RemoveEmptyEntries) } | ForEach-Object { $_.Trim() })

if (-not (Test-Path -LiteralPath $CasesFile)) { Exit-WithError "cases file not found: $CasesFile" -NextAction 'write a .ps1 that returns [ordered]@{ name = statements }' }
$given    = & (Resolve-Path -LiteralPath $CasesFile).ProviderPath
$template = "using System;`nusing System.Linq;`nusing LinqToDB;`n#nullable enable`nclass Row { public int Id; }`nclass C`n{`n`tobject? M(ITable<Row> t, ITable<Row> u, IQueryable<Row> s, bool f)`n`t{`n`t`t/*CASE*/`n`t`treturn null;`n`t}`n}`n"
$caseList = $given
if ($given -is [System.Collections.IDictionary] -and $given.Contains('Cases')) {
    $caseList = $given['Cases']
    if ($given.Contains('Template')) { $template = $given['Template'] }
}
if ($caseList -isnot [System.Collections.IDictionary] -or $caseList.Count -eq 0) { Exit-WithError 'the cases file returned no cases' -NextAction 'return [ordered]@{ name = statements }' }
if (-not $template.Contains('/*CASE*/')) { Exit-WithError 'the template has no /*CASE*/ placeholder' }
$skipped = 0
if ($Only) {
    $kept = [ordered]@{}
    foreach ($name in $caseList.Keys) { if ("$name`n$($caseList[$name])" -cmatch $Only) { $kept["$name"] = $caseList[$name] } }
    if ($kept.Count -eq 0) { Exit-WithError "-Only '$Only' matches none of the $($caseList.Count) cases" -NextAction 'check the regex against the case names and statements' }
    $skipped  = $caseList.Count - $kept.Count
    $caseList = $kept
}

# Roslyn itself comes from pwsh. The workspaces layer has to be the same version, from the NuGet cache.
$packages = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $HOME '.nuget/packages' }
Add-Type -Path (Join-Path $PSHOME 'Microsoft.CodeAnalysis.dll')
Add-Type -Path (Join-Path $PSHOME 'Microsoft.CodeAnalysis.CSharp.dll')
$roslyn = [Microsoft.CodeAnalysis.SyntaxTree].Assembly.GetName().Version.ToString(3)

function Get-LibFolder([string]$Package, [string]$Version) {
    $root = Join-Path $packages $Package
    if (-not $Version) {
        $Version = Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Where-Object Name -match '^\d+(\.\d+)+$' |
            Sort-Object { [version]$_.Name } | Select-Object -Last 1 -ExpandProperty Name
    }
    $lib = if ($Version) { Join-Path $root "$Version/lib" }
    if (-not $lib -or -not (Test-Path -LiteralPath $lib)) {
        Exit-WithError "$Package $Version is not in the NuGet cache" -NextAction "restore a scratch project that references $Package $Version"
    }
    # Highest netX.0, else netstandard2.0.
    $dirs = @(Get-ChildItem -LiteralPath $lib -Directory | Where-Object Name -match '^net\d+\.0$' | Where-Object { [int]($_.Name -replace '^net|\.0$') -le [Environment]::Version.Major } | Sort-Object { [int]($_.Name -replace '^net|\.0$') })
    if ($dirs) { return $dirs[-1].FullName }
    return Join-Path $lib 'netstandard2.0'
}

$extra = @()
foreach ($p in 'microsoft.codeanalysis.workspaces.common', 'microsoft.codeanalysis.csharp.workspaces') {
    $extra += Get-ChildItem -LiteralPath (Get-LibFolder $p $roslyn) -Filter 'Microsoft.CodeAnalysis*.dll' -File
}
foreach ($p in 'attributedmodel', 'convention', 'hosting', 'runtime', 'typedparts') {
    $extra += Get-ChildItem -LiteralPath (Get-LibFolder "system.composition.$p") -Filter '*.dll' -File
}
foreach ($dll in $extra) { [void][Reflection.Assembly]::LoadFrom($dll.FullName) }

$versionDir = if ($Linq2Db) { $Linq2Db } else {
    Get-ChildItem -LiteralPath (Join-Path $packages 'linq2db') -Directory -ErrorAction SilentlyContinue | Where-Object Name -match '^\d+(\.\d+)+$' |
        Sort-Object { [version]$_.Name } | Select-Object -Last 1 -ExpandProperty Name
}
$linq2dbDll = Join-Path $packages "linq2db/$versionDir/lib/net10.0/linq2db.dll"
if (-not $versionDir -or -not (Test-Path -LiteralPath $linq2dbDll)) { Exit-WithError "no net10.0 linq2db.dll in the NuGet cache for version '$versionDir'" -NextAction 'pass -Linq2Db <a version in ~/.nuget/packages/linq2db>' }

$runtime = @(([AppContext]::GetData('TRUSTED_PLATFORM_ASSEMBLIES') -split [IO.Path]::PathSeparator) |
    Where-Object { [IO.Path]::GetFileName($_) -match '^(System|netstandard|mscorlib|Microsoft\.CSharp|Microsoft\.Win32)' })
$caseRefs   = [string[]]($runtime + $linq2dbDll)
$probeRefs  = @($runtime) + @("$PSHOME/Microsoft.CodeAnalysis.dll", "$PSHOME/Microsoft.CodeAnalysis.CSharp.dll") + @($extra.FullName) |
    Group-Object { [IO.Path]::GetFileName($_) } | ForEach-Object { [Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile($_.Group[0]) }

$driver = @'
#nullable enable
using System.Collections.Immutable;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CodeActions;
using Microsoft.CodeAnalysis.CodeFixes;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.Diagnostics;
using Microsoft.CodeAnalysis.Text;

public static class CodeFixProbeDriver
{
	static IEnumerable<T> Create<T>() => typeof(CodeFixProbeDriver).Assembly.GetTypes()
		.Where(t => !t.IsAbstract && typeof(T).IsAssignableFrom(t)).Select(t => (T)Activator.CreateInstance(t)!);

	static readonly Dictionary<string, MetadataReference> _references = new();

	static MetadataReference Reference(string path)
		=> _references.TryGetValue(path, out var r) ? r : _references[path] = MetadataReference.CreateFromFile(path);

	public static string? Missing(string id)
		=> !Create<DiagnosticAnalyzer>().Any(a => a.SupportedDiagnostics.Any(d => d.Id == id)) ? "analyzer"
		:  !Create<CodeFixProvider>().Any(f => f.FixableDiagnosticIds.Contains(id))            ? "code fix"
		:  null;

	static List<Diagnostic> Errors(Compilation c) => c.GetDiagnostics().Where(d => d.Severity == DiagnosticSeverity.Error).ToList();

	public static string Run(string source, string id, string? key, string[] references)
	{
		using var ws = new AdhocWorkspace();
		var project  = ws.AddProject(ProjectInfo.Create(ProjectId.CreateNewId(), VersionStamp.Default, "P", "P", LanguageNames.CSharp,
			compilationOptions: new CSharpCompilationOptions(OutputKind.DynamicallyLinkedLibrary, allowUnsafe: true),
			parseOptions: new CSharpParseOptions(LanguageVersion.Preview),
			metadataReferences: references.Select(Reference)));
		var doc    = ws.AddDocument(project.Id, "T.cs", SourceText.From(source));
		var comp   = doc.Project.GetCompilationAsync().Result!;
		var errors = Errors(comp);
		if (errors.Count > 0) return "BAD SOURCE " + errors[0];

		var analyzers = Create<DiagnosticAnalyzer>().Where(a => a.SupportedDiagnostics.Any(d => d.Id == id)).ToImmutableArray();
		var all       = comp.WithAnalyzers(analyzers).GetAnalyzerDiagnosticsAsync().Result;
		var crash     = all.FirstOrDefault(d => d.Id == "AD0001");
		if (crash is not null) return "THREW " + crash.GetMessage();

		var diags = all.Where(d => d.Id == id).OrderBy(d => d.Location.SourceSpan.Start).ToList();
		if (diags.Count == 0) return "NOT REPORTED";

		var actions = new List<CodeAction>();
		foreach (var fix in Create<CodeFixProvider>().Where(f => f.FixableDiagnosticIds.Contains(id)))
			fix.RegisterCodeFixesAsync(new CodeFixContext(doc, diags[0], (a, _) => actions.Add(a), CancellationToken.None)).Wait();

		var note    = diags.Count > 1 ? " [first of " + diags.Count + " diagnostics]" : "";
		var results = new List<string>();
		var before  = source.Split('\n').Select(l => l.Trim()).ToHashSet();
		foreach (var action in actions.Where(a => key is null || a.EquivalenceKey == key))
		{
			var op    = action.GetOperationsAsync(CancellationToken.None).Result.OfType<ApplyChangesOperation>().Single();
			var after = op.ChangedSolution.GetDocument(doc.Id)!;
			var bad   = Errors(after.Project.GetCompilationAsync().Result!);
			var lines = after.GetTextAsync().Result.ToString().Split('\n').Select(l => l.Trim()).Where(l => l.Length > 0 && !before.Contains(l));
			results.Add((bad.Count > 0 ? "OFFERED, BROKEN (" + bad[0].Id + ") " : "OFFERED ") + action.EquivalenceKey + " => " + string.Join(" ", lines));
		}

		return (results.Count == 0 ? "HELD BACK" : string.Join(" || ", results)) + note;
	}
}
'@
$globals = 'global using System; global using System.Collections.Generic; global using System.IO; global using System.Linq; global using System.Threading; global using System.Threading.Tasks;'

$parse   = [Microsoft.CodeAnalysis.CSharp.CSharpParseOptions]::Default.WithLanguageVersion([Microsoft.CodeAnalysis.CSharp.LanguageVersion]::Preview)
$options = [Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new([Microsoft.CodeAnalysis.OutputKind]::DynamicallyLinkedLibrary).WithNullableContextOptions([Microsoft.CodeAnalysis.NullableContextOptions]::Enable)

$refRows  = @()
$answers  = [ordered]@{}
$failed   = $false
foreach ($name in $caseList.Keys) { $answers["$name"] = [ordered]@{} }

foreach ($arm in $arms) {
    $sources = [ordered]@{}
    $sha     = $null
    if ($arm -ceq 'worktree') {
        foreach ($folder in $folders) {
            foreach ($file in Get-ChildItem -Path (Join-Path $repo $folder) -Filter '*.cs' -File -ErrorAction SilentlyContinue) { $sources["$folder/$($file.Name)"] = [IO.File]::ReadAllText($file.FullName) }
        }
    }
    else {
        $resolved = Invoke-Git -WorkingDirectory $repo -ArgumentList @('rev-parse', '--verify', "$arm^{commit}")
        if (-not $resolved.ok) { Exit-WithError "unknown ref '$arm' in $repo" -NextAction 'fetch it first, e.g. git fetch origin refs/pull/<n>/head, and pass the sha' }
        $sha    = $resolved.stdout.Trim()
        $listed = Invoke-Git -WorkingDirectory $repo -ArgumentList (@('ls-tree', '--name-only', $sha) + @($folders | ForEach-Object { "$_/" }))
        foreach ($path in ($listed.stdout -split '\r?\n' | Where-Object { $_ -clike '*.cs' })) { $sources[$path] = (Invoke-Git -WorkingDirectory $repo -ArgumentList @('show', "${sha}:$path")).stdout }
    }
    if ($sources.Count -eq 0) { Exit-WithError "no analyzer sources on '$arm' under $repo" -NextAction 'pass -RepoRoot <linq2db clone or worktree>' }

    $trees  = @([Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText($globals, $parse), [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText($driver, $parse, 'driver.cs'))
    $trees += foreach ($path in $sources.Keys) { [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText($sources[$path], $parse, $path) }
    $build  = [Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create("Probe$([Guid]::NewGuid().ToString('N'))", [Microsoft.CodeAnalysis.SyntaxTree[]]$trees, [Microsoft.CodeAnalysis.MetadataReference[]]$probeRefs, $options)
    $image  = [IO.MemoryStream]::new()
    $emit   = $build.Emit($image)
    if (-not $emit.Success) {
        $first = @($emit.Diagnostics | Where-Object Severity -eq 'Error' | Select-Object -First 8 | ForEach-Object { "$_" }) -join "`n"
        Exit-WithError "the analyzer sources on '$arm' don't compile:`n$first"
    }
    $probe   = [Reflection.Assembly]::Load($image.ToArray()).GetType('CodeFixProbeDriver')
    $missing = $probe.GetMethod('Missing').Invoke($null, @($Id))
    if ($missing) { Exit-WithError "'$arm' has no $missing for $Id" }

    $refRows += [ordered]@{ ref = $arm; sha = $sha }
    $key      = if ($Action) { $Action } else { $null }
    foreach ($name in $caseList.Keys) {
        $source = $template.Replace('/*CASE*/', [string]$caseList[$name])
        $answer = try { $probe.GetMethod('Run').Invoke($null, @($source, $Id, $key, $caseRefs)) } catch { "THREW $($_.Exception.GetBaseException().Message)" }
        if ($answer -cmatch '^(BAD SOURCE|THREW)') { $failed = $true }
        $answers["$name"][$arm] = $answer
    }
}

$differ = @($answers.Keys | Where-Object { @($answers[$_].Values | Sort-Object -Unique -CaseSensitive).Count -gt 1 })
Write-JsonOutput ([ordered]@{ id = $Id; roslyn = $roslyn; linq2db = $versionDir; skipped = $skipped; refs = $refRows; differ = $differ; cases = $answers })
if ($failed) { exit 1 }
