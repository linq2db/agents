---
area: GLOBAL
kind: decision
sources: [git]
confidence: high
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# Add .NET 11, drop .NET 8 and 9, enable runtime async on net11.0 (BREAKING)

## Context
.NET 11's release coincides with .NET 8 and 9 going end of life. Adding or dropping a .NET version used to mean editing a TFM list in roughly ten project and props files, and a package whose major follows the runtime carried one row per TFM.

## Decision
Commit `c41d1aae1` (#5942) made the supported set net462, netstandard2.0, net10.0 and net11.0. `Build/TargetFrameworks.props` became the single source (ModernTargetFrameworks, LatestTargetFramework, LowestSupportedTargetFramework, Library/Test/Tool lists) and `Directory.Packages.props` collapsed to `$(BandLatest)` / `$(BandLatestForNuget)` rows (about 66 rows down to 24). Commit `80b1e399f` (#5944) raised C# to 15 and enabled runtime async (`runtime-async=on`) on net11.0 and newer, gated by `UseRuntimeAsync` (false for browser-wasm builds).

## Why
Per the commit body: `$(LegacyNetPackageVersion)` tracks the lowest supported runtime (issue 3953) and moves to 10.0.0. Roslyn for Microsoft.CodeAnalysis.CSharp.Workspaces follows the lowest supported SDK, moving from 4.8 (.NET 8) to 5.0 (.NET 10), which also retires the .NET 8 runtime provisioning steps in CI. Runtime async was measured on the built library: net11.0 has 254 methods with the Async flag and no state machines, while other TFMs keep state machines. `Directory.Build.targets` hosts the setting because a props file is evaluated before the project body and a `$(TargetFramework)` condition never fires for single-TFM projects (Tests.SingleFile).

## Consequences
- Consumers on net8.0/net9.0 must use the netstandard2.0 asset or an earlier release.
- Adding a future runtime is two lines in the props files.
- `-p:UseRuntimeAsync=false -t:Rebuild` builds without runtime async (`$(Features)` is not a CoreCompile input).
- A browser-wasm asset without runtime-async ships for browser apps.
- F# LangVersion raised to 11.

## Sources
- Commit `c41d1aae1` -- Add .NET 11 support, drop .NET 8 and 9 (#5942) (MaceWindu, 2026-11-12)
- Commit `80b1e399f` -- Raise C# to 15 and enable runtime async on net11.0 (#5944) (MaceWindu, 2026-11-12)
- File anchors: `Build/TargetFrameworks.props`, `Directory.Packages.props`, `Directory.Build.targets`
