---
area: EXPR
kind: issues
sources: [gh-issues, gh-prs, gh-discussions]
confidence: low
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# EXPR -- GitHub themes

## Open themes
- **No recurring theme yet** -- the index holds two EXPR-classified issues, below the 3-item threshold. Open: [#5815](https://github.com/linq2db/linq2db/issues/5815) -- `ITable<T>`-mutating extensions resolve their target with an unconditional `(ITableMutable<T>)` cast; provider-hint table wrappers (`DatabaseSpecificTable<TSource>` and subclasses such as `SQLiteSpecificTable`, `SqlServerSpecificTable`) do not implement `ITableMutable<T>`, so the cast fails at runtime.
- **Singleton PRs, no theme** -- [#6606](https://github.com/linq2db/linq2db/pull/6606) (open) -- SchemaName/DatabaseName/ServerName(null) throw ArgumentException, with the name already set. [#6111](https://github.com/linq2db/linq2db/pull/6111) (merged 2026-12-07) -- QueryBatch: several reads as one command.

## Resolved themes
- No resolved theme. Closed: [#5788](https://github.com/linq2db/linq2db/issues/5788) (closed 2026-09-08) -- request for analyzers that flag a mismatch between a server-side-only implementation and its declared contract. Single item, no theme.

## Active discussions
- None. No EXPR-classified discussions in the index.

## Stats
- Open issues: 1 (index-derived: area EXPR tag)
- Closed issues: 1
- Open PRs: 1 (#6606)
- Total PRs: 49 (41 merged, 7 closed unmerged, 1 open)
- Discussions: 0
- Last fetched: 2026-12-18

<details><summary>Coverage</summary>

- Index entries scanned: 2 (2 issues + 0 PRs + 0 discussions)
- Themes extracted: 0
- Refresh 2026-12-18 (window from 2026-12-06): Added singleton PRs #6606 (open) and #6111 (merged 2026-12-07). Existing citations #5815 open and #5788 closed unchanged.

</details>
