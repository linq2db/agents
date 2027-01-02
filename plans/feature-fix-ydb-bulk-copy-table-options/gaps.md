# Gap ledger: feature-fix-ydb-bulk-copy-table-options

## Round 1 — reviewed HEAD efeb3e57c (2027-01-02)

- **MIN001** (the driver misreads a path that starts with the database's name) — GAP-02 — U-3 quoted the driver's condition ("unless the path starts with it") but was closed after varying only the slash of the database; no row asked what else starts with that text (folder `local`, table `localities`), and D-2 relied on it. Also GAP-05: no test name started with the database's name — — — preventable: yes

Corpus: `docs/work-plan.md` P4, "Every phrase by which a mechanism picks its target gets a row", already covers this. Its examples are all query-tree phrases, so it did not come to mind for a string condition inside a driver.
