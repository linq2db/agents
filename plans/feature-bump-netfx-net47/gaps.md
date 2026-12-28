# Gap ledger: feature-bump-netfx-net47 (PR #6755)

## Round 1 — reviewed HEAD ed7adfcc4 (2026-12-27)

- **MAJ001** (Access GUID literal throws on the netstandard2.0 asset under .NET Framework) — GAP-02 — P7 named both sites and deferred them as "reasoned from the comment, unprobed; same reason and owner as the row above"; that was a P4 unknown and needed a probe, and #6756 doesn't mention the literal — — — preventable: yes
- **MIN001** (PR body's section on apps that stay on net462 is incomplete) — GAP-03 — P7's netstandard2.0 inventory records no search and no gate list, so it has no row for `System.Data.Linq.Binary`, the Informix client choice or the `DbProviderFactories` fallback; second class GAP-08 for the LINQ to SQL attributes, `SqlMethods.Like` and `DataService`, which P7 did say were "listed in the PR body" — — — preventable: partly
- **SUG001** (PR body's list of places that still spell the framework name is incomplete) — GAP-08 — every missing entry was already in E-6, E-10, E-14 or TO-7; the PR-body item of `definition-of-done.md` was not walked and P9 has no row for it — — — preventable: partly
- **MAJ002** (ClickHouse bulk copy stores `System.Byte[]` on the netstandard2.0 asset under .NET Framework) — GAP-03 — found by the critic round for A-7, not by the review: `ClickHouseDataProvider.cs:230` is a `#if NETFRAMEWORK` workaround that no P7 row names — — — preventable: yes

### Aggregate

GAP-03 leads with two of four. All four concern what P7 knew, or should have known, about the framework move. A site-by-site census of the `#if NETFRAMEWORK` gates, with the netstandard2.0 arm run on .NET Framework, prevents both code defects and about half of MIN001. A recorded gate for the PR body prevents SUG001 and the other half of MIN001.

### Recommended durable fixes

- `docs/code-design.md` → *Raising the .NET Framework floor*: one classified line per hit of the gate search. For every `#if NETFRAMEWORK` whose other arm differs, run the netstandard2.0 arm on .NET Framework with the released package. The section names provider discovery as "the likely loss" and its proof creates provider adapters only, so it would miss MAJ001 and MAJ002 again.
- `docs/definition-of-done.md` (PR-body item) and the gate table in `docs/work-plan.md`: give the item a `G-nn` id so that P9 must record it. Its check: every P7 or P10 row that says "listed in the PR body" has its line there, and every "still spelled / not covered" list matches the rows it summarises.
- `docs/work-plan.md` and `scripts/work-plan.ps1`: a P7 `deferred:` row whose reason says "unprobed" or "reasoned" is a P4 unknown and needs a probe before approval. "Same owner as the row above" counts only when that issue names the item.
- `agents/code-reviewer.md`: add `NETFRAMEWORK` with a differing other arm to the gates it checks; it lists `!NETSTANDARD2_0` and `SUPPORTS_*` only.
