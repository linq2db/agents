# Gap ledger: feature-bump-netfx-net47 (PR #6755)

## Round 1 — reviewed HEAD ed7adfcc4 (2026-12-27)

- **MAJ001** (Access GUID literal throws on the netstandard2.0 asset under .NET Framework) — GAP-02 — P7 named both sites and deferred them as "reasoned from the comment, unprobed; same reason and owner as the row above"; that was a P4 unknown and needed a probe, and #6756 doesn't mention the literal — — — preventable: yes
- **MIN001** (PR body's section on apps that stay on net462 is incomplete) — GAP-03 — P7's netstandard2.0 inventory records no search and no gate list, so it has no row for `System.Data.Linq.Binary`, the Informix client choice or the `DbProviderFactories` fallback; second class GAP-08 for the LINQ to SQL attributes, `SqlMethods.Like` and `DataService`, which P7 did say were "listed in the PR body" — — — preventable: partly
- **SUG001** (PR body's list of places that still spell the framework name is incomplete) — GAP-08 — every missing entry was already in E-6, E-10, E-14 or TO-7; the PR-body item of `definition-of-done.md` was not walked and P9 has no row for it — — — preventable: partly
- **MAJ002** (ClickHouse bulk copy stores `System.Byte[]` on the netstandard2.0 asset under .NET Framework) — GAP-03 — found by the critic round for A-7, not by the review: `ClickHouseDataProvider.cs:230` is a `#if NETFRAMEWORK` workaround that no P7 row names — — — preventable: yes

## Round 2 — reviewed HEAD 1351d2182 (2026-12-28)

- **MIN002** (Oracle `CASE` calls `Enumerable.Append`, which .NET Framework has from 4.7.1 only) — GAP-03 — the P7 census row said that `EnumerablePolyfills.cs:7` follows the API surface, although U-1 had measured that 4.7 lacks the method — — — preventable: yes
- **MIN003** (ClickHouse workaround tied to the runtime, while the fault belongs to the driver version) — GAP-02 — A-8 states that the driver takes bytes on modern .NET, and TO-13 measured that with driver 1.5.0 only — — — preventable: yes

## Round 3 — reviewed HEAD 0b9504a37 (2026-12-29), the maintainer's manual review

- **SUG002** (T4 templates and single-target projects spell the framework instead of using the `TargetFrameworks.props` properties) — GAP-08 — the plan listed the templates as "still spelled out" without checking whether the T4 host expands MSBuild properties there; it does — — — preventable: yes
- **SUG003** (comments, messages and docs name a framework version where it doesn't matter, so each bump has to touch them) — GAP-08 — the rename replaced `net462` with `net47` in place; no rule asks for neutral wording — — — preventable: yes
- **SUG004** (nothing says when the ignored baseline frameworks can be removed) — GAP-03 — P7 lists the added items without their removal condition — — — preventable: yes

## Round 4 — reviewed HEAD 27d3eba33 (2026-12-30), review by igor-tkachev

- **MIN001** (net462 apps no longer read `app.config` without startup code, and the docs still said that .NET Framework does) — GAP-02 — the P7 inventory row said "supplied by linq2db.Compat" without a probe: Compat has the section type, but nothing assigns it — — — preventable: yes
- **NIT002** (the ClickHouse conversion also covers command parameters) — GAP-08 — E-19 edits `SetParameter`, which both paths use, but SC-10 and the PR body named bulk copy only — — — preventable: yes
- **SUG003** (Remote.Wcf on net462 should be listed as a breaking change) — GAP-08 — P10 and the PR body had the fact, not marked as breaking — — — preventable: partly

### Aggregate

Rounds 1 and 2: GAP-03 leads with three of six. All six concern what P7 knew, or should have known, about the framework move. A site-by-site census of the `#if NETFRAMEWORK` gates, with the netstandard2.0 arm run on .NET Framework, prevents both code defects and about half of MIN001. A recorded gate for the PR body prevents SUG001 and the other half of MIN001.

### Recommended durable fixes

- `docs/code-design.md` → *Raising the .NET Framework floor*: check the API surface with a scan, not by reading. Resolve every framework reference of the built netstandard2.0 libraries against the reference assemblies of the old floor, with a later version as the control. It found MIN002 as the only hit in 12 libraries and takes under a minute.
- `docs/code-design.md` → *Raising the .NET Framework floor*: one classified line per hit of the gate search. For every `#if NETFRAMEWORK` whose other arm differs, run the netstandard2.0 arm on .NET Framework with the released package. The section names provider discovery as "the likely loss" and its proof creates provider adapters only, so it would miss MAJ001 and MAJ002 again.
- `docs/definition-of-done.md` (PR-body item) and the gate table in `docs/work-plan.md`: give the item a `G-nn` id so that P9 must record it. Its check: every P7 or P10 row that says "listed in the PR body" has its line there, and every "still spelled / not covered" list matches the rows it summarises.
- `docs/work-plan.md` and `scripts/work-plan.ps1`: a P7 `deferred:` row whose reason says "unprobed" or "reasoned" is a P4 unknown and needs a probe before approval. "Same owner as the row above" counts only when that issue names the item.
- `agents/code-reviewer.md`: add `NETFRAMEWORK` with a differing other arm to the gates it checks; it lists `!NETSTANDARD2_0` and `SUPPORTS_*` only.
