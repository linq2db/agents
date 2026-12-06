---
area: CORE
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: medium
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# CORE -- GitHub themes

## Open themes

- **Parameter naming and sizing** -- a generated parameter can claim the name of an explicitly named `DataParameter` first, which renames the explicit one (#6040, open). Earlier parameter work is closed (#1628 parameter size, #5493 duplicate parameter optimization).
- **Query cache: raw SQL and captured-argument reuse** -- cached work built from raw SQL formats or closures is reused where it should be rebuilt: `CompiledQuery` keeps the first build's raw SQL format or closure arguments (#6045), and `[SqlQueryDependent]` values that are Equals-equal but render differently share one cache entry (#6059). Open PR #6033 caches command text for constant TAKE/SKIP, which widens the reuse path. Related closed PR: #6008 (skip raw SQL arguments the format never references).
- **CompiledQuery API surface gaps** -- `IgnoreFilters(filterKeys)` ignores every key when the keys are a `List<string>` (#6352), and the `IQueryExpressionInterceptor` Query / ExposedQuery stages are not applied to compiled queries (#6353). The raw SQL and closure-argument side of the same API is #6045 above.
- **SQL function and expression rendering** -- `Sql.*` helpers and operator rendering lose semantics on some providers: bitwise NOT drops the parentheses around a compound operand (`~(a & b)` renders `~a & b`, #6340); `Sql.Stuff` returns the replacement text instead of NULL for a NULL input on AltStuff providers (#6414); `Sql.ZeroPad` truncates numbers longer than the width on Lpad-based providers and Sybase (#6416).
- **Value conversion and MappingSchema configuration** -- two open items: the default DateTime-to-string converter uses a 12-hour clock (22:30 becomes 10:30, #6387), and `MappingSchema` ConfigurationID ignores providers registered through `SetGenericConvertProvider` (#6395). Both sit in the conversion layer that closed PR #6442 also touched. Below the three-item threshold; kept together because they share that layer.
- **Singletons (below theme threshold)** -- #6487 (build TPH descriptor graphs without ambient state, plus an explicit hierarchy-type resolver for descriptor callbacks); #6489 (recursive CTE nullability walk is ~N^M when columns reference each other across many recursive branches); #6549 (a predicate `[Sql.Extension]` over an aggregate is placed inside the GROUP BY subquery); #6571 (`dotnet pack` on Linux fails because Directory.Build.props references `Nuget/icon.png` while the folder is `NuGet`).

## Resolved themes

- **TFM matrix and netstandard2.0 asset on modern runtimes** -- .NET 11 support landed with #5942 (drops net8/net9, closed 2026-11-12) and #5944 (raises C# to 15, enables runtime async on net11.0). The netstandard2.0 asset, which modern runtimes also load, had recognition and translation gaps, all now closed: C# 14 span `Contains` rejected (#6067, fixed by #6074), `TrimStart()`/`TrimEnd()` no-arg and char overloads not translated (#6075, fixed by #6082), and the SAP HANA .NET 8 client probe (#6076, fixed by #6083).
- **Query cache served stale SQL** -- nested `FromSqlScalar`/`FromSql`/`Sql.Expr` inside a query returned cached SQL for another shape (#6000, closed; fixed by #6003). `Sql.Expr(FormattableString)` was rebuilt on every execution because the registered format was compared by reference (#5857, closed). A cached-query mutation in the IN-to-EXISTS conversion corrupted later executions (#6007, closed).
- **x86 .NET Framework hosts that unmask FP exceptions** -- JIT faults in provider code using NaN/Infinity constants (#6051, closed), and a QueryCache crash on the same hosts (#6053, closed). The JIT-fault fix is #6058 (closed).
- **Type support additions (historical)** -- NodaTime support (#1432), `nvarchar(max)` AddScalarType (#1555), and `DATETIME(2)FROMPARTS` in MERGE (#3644). All closed; the only shared trait is the `area: types` label.
- **Value-to-text conversion** -- boxed values are converted to text with the invariant culture (#6442, closed). Precedent for the converter-layer open items above.

## Active discussions

- No active discussions.

## Stats

- Open issues: 14 (#6040, #6045, #6059, #6340, #6352, #6353, #6387, #6395, #6414, #6416, #6487, #6489, #6549, #6571)
- Closed issues: 9 (#1432, #1555, #3644, #5857, #6000, #6051, #6067, #6075, #6076)
- Open PRs: 1 (#6033)
- Total PRs: 14 (1 open; 13 closed: #1628, #5493, #5942, #5944, #6003, #6007, #6008, #6053, #6058, #6074, #6082, #6083, #6442)
- Discussions: 0
- Last fetched: 2026-12-06

<details><summary>Coverage</summary>

- Index entries cited: 37 (23 issues + 14 PRs + 0 discussions). CORE-tagged entries in the indexes: 18 (14 issues + 4 PRs). Several cited items (#6040, #6045, #6059, #6000 and others) carry a different area tag in the index; they stay cited because the index tag is lossy.
- Fetched items reviewed for CORE membership: the 12 entries of kb-r1206-gh-CORE.txt (11 issues, 1 PR).
- Query-cache themes rely on the index CORE tags; by path the cache code sits under LINQ / EXPR-TRANS. Borderline, kept because the index tags them CORE.
- Themes extracted: 10 (5 open, 5 resolved), plus one singleton group.
</details>
