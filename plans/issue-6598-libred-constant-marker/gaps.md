## Round 1 — reviewed HEAD 1856d1f745522acbe1410aab3f3df173eecf6f5a (2026-12-14)

- **MAJ001** (DISTINCT marker test fails on YDB's key and cannot see the DISTINCT check) — GAP-05 — TO-8 recorded no red of its own: it borrowed TO-6's, which covers TO-1..TO-3, and nothing asked for a failure when `IsDistinct` is dropped; the key column that makes the test discriminate would also have made the YDB rows unique. E-8 copied the sibling's YDB gate while TO-8 named no YDB run, and the red CI run was not read — G-01 — preventable: yes
- **SUG001** (filtered scalar subquery under `DefaultIfEmpty` on LibRed untested) — GAP-10 — the shape was first reported on #6534 on 2026-12-08, after approval and after the PR opened — — — preventable: no

Both fixed in 81ef2764f (A-1). E-8 was added to answer critic round 2, and no later round read it.
