#!/usr/bin/env pwsh
<#
List every framework type and member that netstandard2.0 libraries reference and a given .NET Framework
version does not have.

Why this script exists
----------------------
.NET Framework 4.6.1 to 4.7.1 load netstandard2.0 libraries through shims, but lack part of the API that
netstandard2.0 promises. A call to such a member compiles, and throws MissingMethodException at runtime. No CI
leg runs the netstandard2.0 build on an old .NET Framework, so only a scan finds it. It found the one such call
in 12 libraries, `Enumerable.Append` in the Oracle CASE conversion (#6755).

Contract
--------
  -LibRoot <path>    required; folder searched recursively for the built netstandard2.0 DLLs
  -Version <list>    comma-separated .NET Framework versions, default 'v4.6.2,v4.7,v4.7.2'. Include a later one as
                     the control: a member missing from every version points at the scan, not at the library
  -Filter  <glob>    DLL names, default 'linq2db*.dll'
  -ShimDir <path>    the SDK's net461 shims, default: from the newest installed SDK that has them

Needs Windows with the reference assemblies (targeting pack) of each version installed.

Output (JSON):
  { "libRoot": "...", "shimDir": "...",
    "results": [ { "version": "v4.7", "library": "linq2db.dll", "checked": 8097,
                   "missing": [ "MEMBER System.Linq.Enumerable::Append`1(...)" ] } ] }

Covers references to the `netstandard` facade only: types from NuGet packages are not checked. A DLL without any
such reference (a net4x or net10.0 build) is an error, because its empty result would read as clean.

    .claude\scripts\netfx-api-scan.ps1 -LibRoot <folder> -Version v4.7,v4.7.2
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $LibRoot,
    [string] $Version = 'v4.6.2,v4.7,v4.7.2',
    [string] $Filter  = 'linq2db*.dll',
    [string] $ShimDir
)

$ErrorActionPreference = 'Stop'

$global:ScriptBaseName = 'netfx-api-scan'
. "$PSScriptRoot/_shared.ps1"

if (-not (Test-Path -LiteralPath $LibRoot -PathType Container)) { Exit-WithError "directory not found: $LibRoot" }

$libs = @(Get-ChildItem -LiteralPath $LibRoot -Recurse -File -Filter $Filter)
if ($libs.Count -eq 0) { Exit-WithError "no '$Filter' under $LibRoot" }

if (-not $ShimDir) {
    $ShimDir = Get-ChildItem "$env:ProgramFiles\dotnet\sdk" -Directory |
        Sort-Object { [version]($_.Name -replace '-.*$') } -Descending |
        ForEach-Object { Join-Path $_.FullName 'Microsoft\Microsoft.NET.Build.Extensions\net461\lib' } |
        Where-Object { Test-Path -LiteralPath $_ } |
        Select-Object -First 1
}
$shims = @($ShimDir ? (Get-ChildItem -LiteralPath $ShimDir -Filter *.dll).FullName : @())
if ($shims.Count -eq 0) { Exit-WithError "no net461 shims found ('$ShimDir')" -NextAction 'pass -ShimDir <sdk>\Microsoft\Microsoft.NET.Build.Extensions\net461\lib' }

$refRoot  = "${env:ProgramFiles(x86)}\Reference Assemblies\Microsoft\Framework\.NETFramework"
$versions = @($Version.Split(',', [StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { $_.Trim() })
foreach ($v in $versions) {
    if (-not (Test-Path -LiteralPath "$refRoot\$v\mscorlib.dll")) {
        Exit-WithError "no reference assemblies for $v" -NextAction "install its targeting pack, or pass -Version with some of: $((Get-ChildItem $refRoot -Directory -Name) -join ', ')"
    }
}

Add-Type -ReferencedAssemblies System.Reflection.Metadata, System.Collections.Immutable, System.Collections, System.Linq, System.Runtime -TypeDefinition @'
using System; using System.Collections.Generic; using System.Collections.Immutable; using System.IO; using System.Linq;
using System.Reflection.Metadata; using System.Reflection.PortableExecutable;

public class Names : ISignatureTypeProvider<string, object>
{
	public static string TR(MetadataReader r, TypeReferenceHandle h) { var t = r.GetTypeReference(h); var n = r.GetString(t.Name);
		if (t.ResolutionScope.Kind == HandleKind.TypeReference) return TR(r, (TypeReferenceHandle)t.ResolutionScope) + "+" + n;
		var ns = r.GetString(t.Namespace); return ns == "" ? n : ns + "." + n; }
	public static string TD(MetadataReader r, TypeDefinitionHandle h) { var t = r.GetTypeDefinition(h); var n = r.GetString(t.Name);
		if (!t.GetDeclaringType().IsNil) return TD(r, t.GetDeclaringType()) + "+" + n;
		var ns = r.GetString(t.Namespace); return ns == "" ? n : ns + "." + n; }
	public string GetArrayType(string e, ArrayShape s) { return e + "[" + s.Rank + "]"; }
	public string GetByReferenceType(string e) { return e + "&"; }
	public string GetFunctionPointerType(MethodSignature<string> s) { return "fnptr"; }
	public string GetGenericInstantiation(string g, ImmutableArray<string> a) { return g + "<" + string.Join(",", a) + ">"; }
	public string GetGenericMethodParameter(object c, int i) { return "!!" + i; }
	public string GetGenericTypeParameter(object c, int i) { return "!" + i; }
	public string GetModifiedType(string m, string u, bool req) { return u; }
	public string GetPinnedType(string e) { return e; }
	public string GetPointerType(string e) { return e + "*"; }
	public string GetPrimitiveType(PrimitiveTypeCode c) { return "System." + c; }
	public string GetSZArrayType(string e) { return e + "[]"; }
	public string GetTypeFromDefinition(MetadataReader r, TypeDefinitionHandle h, byte k) { return TD(r, h); }
	public string GetTypeFromReference(MetadataReader r, TypeReferenceHandle h, byte k) { return TR(r, h); }
	public string GetTypeFromSpecification(MetadataReader r, object c, TypeSpecificationHandle h, byte k) { return r.GetTypeSpecification(h).DecodeSignature(this, c); }
}

public class Framework
{
	static readonly Names P = new Names();
	readonly Dictionary<string, HashSet<string>> members = new Dictionary<string, HashSet<string>>();
	readonly Dictionary<string, List<string>> bases = new Dictionary<string, List<string>>();
	static string Strip(string t) { var i = t.IndexOf('<'); return i < 0 ? t : t.Substring(0, i); }
	static string Sig(MethodSignature<string> s) { return "`" + s.GenericParameterCount + "(" + string.Join(",", s.ParameterTypes) + "):" + s.ReturnType; }
	static string Base(MetadataReader r, EntityHandle h) { return h.IsNil ? null : h.Kind == HandleKind.TypeReference ? Names.TR(r, (TypeReferenceHandle)h) : h.Kind == HandleKind.TypeDefinition ? Names.TD(r, (TypeDefinitionHandle)h) : Strip(P.GetTypeFromSpecification(r, null, (TypeSpecificationHandle)h, 0)); }

	public int Load(IEnumerable<string> files)
	{
		foreach (var f in files) using (var pe = new PEReader(File.OpenRead(f)))
		{
			if (!pe.HasMetadata) continue;
			var r = pe.GetMetadataReader();
			foreach (var h in r.TypeDefinitions)
			{
				var t = r.GetTypeDefinition(h); var n = Names.TD(r, h);
				HashSet<string> m; if (!members.TryGetValue(n, out m)) { members[n] = m = new HashSet<string>(); bases[n] = new List<string>(); }
				foreach (var mh in t.GetMethods()) { var d = r.GetMethodDefinition(mh); m.Add(r.GetString(d.Name) + Sig(d.DecodeSignature(P, null))); }
				foreach (var fh in t.GetFields()) { var d = r.GetFieldDefinition(fh); m.Add(r.GetString(d.Name) + ":" + d.DecodeSignature(P, null)); }
				var b = Base(r, t.BaseType); if (b != null) bases[n].Add(b);
				foreach (var ih in t.GetInterfaceImplementations()) bases[n].Add(Base(r, r.GetInterfaceImplementation(ih).Interface));
			}
		}
		return members.Count;
	}

	bool Has(string t, string m) { HashSet<string> s; if (!members.TryGetValue(t, out s)) return false; return s.Contains(m) || bases[t].Any(b => Has(b, m)); }

	public int Checked;

	public List<string> Missing(string lib)
	{
		var res = new List<string>(); var n = 0;
		using (var pe = new PEReader(File.OpenRead(lib)))
		{
			var r = pe.GetMetadataReader();
			Func<TypeReferenceHandle, bool> std = null;
			std = h => { var s = r.GetTypeReference(h).ResolutionScope; return s.Kind == HandleKind.TypeReference ? std((TypeReferenceHandle)s) : s.Kind == HandleKind.AssemblyReference && r.GetString(r.GetAssemblyReference((AssemblyReferenceHandle)s).Name) == "netstandard"; };
			var stdTypes = new HashSet<string>(r.TypeReferences.Where(std).Select(h => Names.TR(r, h)));
			foreach (var t in stdTypes) { n++; if (!members.ContainsKey(t)) res.Add("TYPE   " + t); }
			foreach (var h in r.MemberReferences)
			{
				var m = r.GetMemberReference(h); string t;
				if (m.Parent.Kind == HandleKind.TypeReference) t = Names.TR(r, (TypeReferenceHandle)m.Parent);
				else if (m.Parent.Kind == HandleKind.TypeSpecification) t = Strip(P.GetTypeFromSpecification(r, null, (TypeSpecificationHandle)m.Parent, 0));
				else continue;
				if (!stdTypes.Contains(t) || !members.ContainsKey(t)) continue;
				n++;
				var k = r.GetString(m.Name) + (m.GetKind() == MemberReferenceKind.Method ? Sig(m.DecodeMethodSignature(P, null)) : ":" + m.DecodeFieldSignature(P, null));
				if (!Has(t, k)) res.Add("MEMBER " + t + "::" + k);
			}
		}
		Checked = n;
		return res.Distinct().OrderBy(x => x).ToList();
	}
}
'@

$results = foreach ($v in $versions) {
    $fw = [Framework]::new()
    [void]$fw.Load([string[]]@((Get-ChildItem -LiteralPath "$refRoot\$v" -Filter *.dll).FullName + $shims))

    foreach ($lib in $libs) {
        $missing = @($fw.Missing($lib.FullName))
        if ($fw.Checked -eq 0) { Exit-WithError "$($lib.FullName) has no reference to netstandard, so nothing was checked" -NextAction 'point -LibRoot at the netstandard2.0 build output' }

        [pscustomobject]@{
            version = $v
            library = $lib.Name
            checked = $fw.Checked
            missing = $missing
        }
    }
}

Write-JsonOutput ([ordered]@{
    libRoot = (Resolve-Path -LiteralPath $LibRoot).Path
    shimDir = $ShimDir
    results = @($results)
})
