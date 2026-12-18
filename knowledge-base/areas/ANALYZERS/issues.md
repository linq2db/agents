---
area: ANALYZERS
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# ANALYZERS -- GitHub themes

## Open themes
- **No open user-facing analyzer work** -- As of the 2026-12-06 refresh no open issue is classified to ANALYZERS, and no open PR changes analyzer rule behaviour. Known follow-ups are wiki-level limits, not tracked issues: L2DB1002 reads the unit only from the member attribute (no mapping-schema or IMetadataReader routes), and L2DB1001 withholds its code fix on return-type mismatch unless `apply_fix_on_return_type_mismatch` is set.
- **Boundary: repo-internal analyzer rules (not user-facing)** -- The internal rule host (`Source/CodeGenerators`, LINQ2DB0001 onward) carries the repo-only rules. The index tags two open draft PRs as ANALYZERS: #6145 (adds LINQ2DB0010: build steps must read the source sequence's MappingSchema; fixes #5951) and #6151 (adds LINQ2DB0007-0009: a MapMember entry shadowing a member translator or attribute; fixes #5922, and its body also cites #6398). Issues #5922 and #5951 remain open (tagged EXPR-TRANS in the index). #5814 (internal analyzer for unsatisfiable ProjectFlags) is closed and implemented by #5877. Listed for awareness; not counted in Stats.
- **Boundary: agent-skill documentation naming an analyzer code** -- The skill work moved from #5376 (closed 2026-11-20 without merge; it named L2DB2001 as its link target) to #6430 (open, not a draft, updated 2026-12-03). #6430 ships `skills/linq2db/SKILL.md` in the NuGet package and points to analyzer L2DB1005. Its subject is the skill, not analyzer behaviour; not counted here.

## Resolved themes
- **Analyzer rule pages move to the docs site (documentation only)** -- PR #6599 (merged 2026-12-17) is part 2 of 3 of #6477 (wiki to docs site). It moves the L2DB1001 to L2DB1004 rule pages from the wiki to `docs/source/documentation/analyzers/`, changing only their links plus one sentence in L2DB1002. It was stacked on #6595, merged 2026-12-15. No rule behaviour change.
- **Shipping the rules to consumers** -- PR #5703 created `Source/LinqToDB.Analyzers` and `Source/LinqToDB.Analyzers.CodeFixes` with the first rule (first named LINQ2DB1001). PR #5720 moved delivery to a separate `linq2db.Analyzers` package that linq2db depends on (EFCore / EFCore.Analyzers shape). PR #5770 added the `LinqToDB.csproj` ProjectReference to CodeFixes. PR #5743 (6.4.0 release blocker, "Restore analyzer delivery through the linq2db.FSharp package") restored delivery for the F# package. All merged; the delivery invariant is asserted by `Build/Azure/scripts/verify-analyzer-delivery.ps1` on packed nuspecs.
- **Legacy window API migration (L2DB1001)** -- Introduced by #5703. Flags `Sql.Ext` analytic chains containing `.Over()` and offers a code fix rewriting them to `Sql.Window` while preserving comments and formatting. Fix covers ranking, aggregates, Lead/Lag, value functions, Oracle KEEP and more; shapes with no `Sql.Window` equivalent are reported without a fix. Reference: wiki L2DB1001. No separate GH issue beyond #5703. #6669 (merged 2026-12-18) stops the code fix from offering a call that does not bind: with apply_fix_on_return_type_mismatch set, and also without it against linq2db older than 6.4.0, the fix could write a call that does not compile.
- **Server-side-only contract (L2DB1003 / L2DB1004)** -- Issue #5788 (closed) noted that nothing checked a server-side-only stub's marker, so a missed marker surfaced as a runtime `ServerSideOnlyException` in user code. PR #5870 (merged 2026-09-08) added the rules: L2DB1003 (declare a server-side-only stub, or implement it; option `unmarked_stub_exception_types`) and L2DB1004 (a server-side-only stub should throw `ServerSideOnlyException`; option `allowed_exception_types`). Auto-memory records a dead-end titled "#5870 ServerSideOnly markers inert"; not re-verified here.
- **Duration unit mismatch (L2DB1002)** -- Issue #5779 (closed) reported that `==` between a `[Duration(DurationUnit.Second)]` member and a constant such as `TimeSpan.FromSeconds(1.5)` silently returns no rows. PR #5873 (merged 2026-09-08) added L2DB1002. No code fix by design, since the intended value cannot be inferred. Known limits: member-attribute-only unit read; fires inside any expression tree, so it is wrong for other LINQ providers or in-memory `Compile()`.
- **CI analyzer re-enable** -- Issue #5883 (closed, BUILD) reported that CI ran with `with_analyzers: false` after its stated blocker had cleared. PR #6130 (merged 2026-10-24) re-enabled Roslyn analyzers on PR and master CI. Before it, analyzer violations merged green and surfaced only at release prep (#6114: MA0008, NUnit4001). The blocker, dotnet/roslyn#80621, is in Visual Studio 2026 18.3 (Roslyn 5.3).
- **Meziantou.Analyzer version bump** -- PR #6321 (closed, merged 2026-11-13) moved Meziantou.Analyzer from 3.0.231 to 3.0.339, split from the NuGet update #6318 because of its code churn. It makes MA0226-MA0242 and MA0244 errors and turns off some others. Repo build hygiene, not a linq2db analyzer rule.

## Active discussions
- None. No entry in discussions-index.json matched analyzer keywords.

## Stats
- Open issues: 0 (index-derived: area ANALYZERS tag)
- Closed issues: 0
- Open PRs: 3 (#6145 draft, #6151 draft, #6430)
- Total PRs: 13 (8 merged, 2 closed unmerged, 3 open)
- Discussions: 0
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries scanned: 6240 (3245 issues + 2699 PRs + 296 discussions) in the full pass; this refresh checked the six delta items (#6321, #5376, #6145, #6430, #6151, #6599) and the current state of #5922, #5951, #5779, #5788 and #5883 directly in the indexes
- Themes extracted: 6 resolved, 1 open docs theme, 0 open user-facing, 2 boundary notes
- Refresh 2026-12-18 (window from 2026-12-06): Delta #6599 state corrected from draft to merged 2026-12-17 and its stacking note updated for #6595 (merged 2026-12-15); delta #6669 placed in the L2DB1001 resolved theme; no theme added or moved.

</details>
