#!/usr/bin/env pwsh
<#
Hot frames of ONE thread of a dotnet-trace speedscope export, for traces of a test host.

Why this script exists
----------------------
A trace of linq2db.Tests.exe is mostly idle threads (NUnit workers, thread-pool waits), so
`dotnet-trace report <trace> topN` and the all-thread sums of speedscope-top.csx rank waits first.
This script picks the profile (thread) whose stacks contain -Marker, normally the test method, and:
  - charges each CPU_TIME / UNMANAGED_CODE_TIME sample to the frame directly beneath it, which gives a
    real exclusive ranking (the pseudo-frames otherwise swallow all self time);
  - ranks the inclusive time of LinqToDB frames;
  - with -Callers <frame substring>, lists the LinqToDB call chains above that frame.
It needs no `dotnet script`. See .claude/docs/measuring-query-build.md -> Profiling with dotnet-trace.

Usage
-----
  dotnet-trace collect --output <t>.nettrace --profile cpu-sampling -- <exe> <args>
  dotnet-trace convert --format Speedscope -o <t> <t>.nettrace
  pwsh -NoProfile -File .claude/scripts/speedscope-thread.ps1 -Path <t>.speedscope.json -Marker <TestMethodName>
       [-Top 45] [-SkipInclusive 0] [-Callers 'StringBuilder.Replace']

-SkipInclusive drops the first N inclusive rows (the harness and pipeline entry frames that sit near 100 %).
The JSON is read whole: a 250 MB export needs about 2 GB of memory.
#>
param(
	[Parameter(Mandatory)][string]$Path,
	[Parameter(Mandatory)][string]$Marker,
	[int]$Top = 45,
	[int]$SkipInclusive = 0,
	[string]$Callers = '')

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;

public static class SpeedscopeThread
{
	public static string Run(string path, string marker, int top, int skipInclusive, string callers)
	{
		using var doc = JsonDocument.Parse(File.ReadAllBytes(path));
		var frames = doc.RootElement.GetProperty("shared").GetProperty("frames").EnumerateArray().Select(f => f.GetProperty("name").GetString() ?? "").ToArray();
		var marked = new HashSet<int>(Enumerable.Range(0, frames.Length).Where(i => frames[i].Contains(marker)));
		var output = new System.Text.StringBuilder();

		foreach (var profile in doc.RootElement.GetProperty("profiles").EnumerateArray())
		{
			var events = profile.GetProperty("events").EnumerateArray().Select(e => (Open: e.GetProperty("type").GetString() == "O", Frame: e.GetProperty("frame").GetInt32(), At: e.GetProperty("at").GetDouble())).ToArray();

			if (!events.Any(e => marked.Contains(e.Frame)))
				continue;

			var incl   = new double[frames.Length];
			var excl   = new double[frames.Length];
			var seen   = new int[frames.Length];
			var stack  = new List<int>();
			var total  = 0.0;
			var chains = new Dictionary<string, double>();

			for (var i = 0; i < events.Length; i++)
			{
				if (i > 0 && stack.Count > 0)
				{
					var d = events[i].At - events[i - 1].At;
					total += d;

					// the pseudo-frames hold the samples: the frame beneath them is the one that ran
					var leaf = stack[^1];
					if (stack.Count > 1 && (frames[leaf] == "CPU_TIME" || frames[leaf] == "UNMANAGED_CODE_TIME"))
						leaf = stack[^2];
					excl[leaf] += d;

					// a recursive frame counts once per sample
					foreach (var f in stack)
						if (seen[f]++ == 0) incl[f] += d;
					foreach (var f in stack)
						seen[f] = 0;

					if (callers.Length > 0)
					{
						var at = stack.FindLastIndex(f => frames[f].Contains(callers));
						if (at > 0)
						{
							var chain = string.Join(" < ", Enumerable.Range(0, at).Reverse().Select(k => frames[stack[k]]).Where(n => n.Contains("LinqToDB")).Take(4).Select(n => n.Length > 110 ? n.Substring(0, 110) : n));
							chains[chain] = (chains.TryGetValue(chain, out var c) ? c : 0) + d;
						}
					}
				}

				if (events[i].Open) stack.Add(events[i].Frame);
				else stack.RemoveAt(stack.Count - 1);
			}

			string Name(int f) => frames[f].Length > 160 ? frames[f].Substring(0, 160) : frames[f];

			output.AppendLine($"thread {profile.GetProperty("name").GetString()} total {total:F0} ms");
			foreach (var c in chains.OrderByDescending(c => c.Value).Take(8))
				output.AppendLine($"{c.Value / total,7:P1}  CALLED FROM {c.Key}");
			output.AppendLine("-- exclusive");
			foreach (var f in Enumerable.Range(0, frames.Length).OrderByDescending(f => excl[f]).Take(25))
				output.AppendLine($"{excl[f] / total,7:P1}  {Name(f)}");
			output.AppendLine("-- inclusive, LinqToDB frames");
			foreach (var f in Enumerable.Range(0, frames.Length).Where(f => frames[f].Contains("LinqToDB")).OrderByDescending(f => incl[f]).Skip(skipInclusive).Take(top))
				output.AppendLine($"{incl[f] / total,7:P1}  {Name(f)}");
		}

		return output.Length == 0 ? $"no thread has a frame containing '{marker}'" : output.ToString();
	}
}
'@ -ReferencedAssemblies System.Text.Json, System.Linq, System.Collections, System.Runtime, System.Memory, netstandard -ErrorAction Stop

[SpeedscopeThread]::Run((Resolve-Path $Path).Path, $Marker, $Top, $SkipInclusive, $Callers)
