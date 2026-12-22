# Brief: kb-issue-detector in a /kb-refresh run (`delta`)

The prompt gives you: GROUP, its areas, a block of DI ids, currentSha, previous cursor, today's date and the run prefix `<P>`. Run from the linq2db root. Inputs, written by `kb-refresh-inputs.ps1`:

- `.build/.agents/<P>-owned-<GROUP>.txt` -- the changed files you own (area TAB status TAB path)
- `.build/.agents/<P>-di-<GROUP>.json` -- index entries that point at those files
- `.build/.agents/<P>-gh-<GROUP>.json` -- open GitHub issues of your areas; an issue filed since the last refresh is missing from it
- [`kb-issue-categories.md`](../../docs/kb-issue-categories.md) -- the pattern catalog

## Do

1. **Existing entries first.** For every `open` entry, grep the current file for the flagged text. Still there: `update` with `last_seen_sha`, `last_seen_at` and `files` at the corrected line. Really gone: `update` with `status: fixed`. Never change a non-`open` status, but report a `fixed` entry whose text is still in the file. Match several TODOs in one file by their text, not by order.
2. **Reading pass, required** for every added or modified `.cs` source file: the diff plus enough of the surrounding file to judge it, against every catalog pattern and the reading-based ones (unguarded casts, swallowed errors, sync-over-async, wrong null handling, duplicated logic, unexplained values). Grep-only is fine for docs, baselines, generated and project files. In test fixtures look for TODOs, ignored tests without an issue, tests that assert nothing and swallowed exceptions; an `[ActiveIssue]` with a number is tracked, not a finding.
3. A new entry needs something the changed code adds or leaves in a changed hunk, a concrete consequence and a quoted excerpt. Read the callers before flagging `high` or `med`, and before calling two providers inconsistent: the caller must reach both. Unconfirmed: `confidence: low`, with the reason. Zero new entries is a valid result.
4. Covered by an open GitHub issue: `source: cross`, `gh_issue: <n>`, `status: triaged`.
5. Patch only entries whose files are in your owned list.

## Output: `.build/.agents/<P>-det-<GROUP>.txt`

First line `=== KB-INDEXER OUTPUT v1 ===`, last line `=== END KB-INDEXER OUTPUT ===`. One block per patch, its body one line of JSON:

```
=== INDEX-PATCH: detected-issues/index.json ===
{"op":"update","id":"DI-0001","patch":{"last_seen_sha":"<currentSha>","last_seen_at":"<today>","files":["Source/X.cs:12"]}}
=== END INDEX-PATCH ===
```

A new entry is an `=== ARTIFACT: detected-issues/items/DI-NNNN.md ===` block (shape in [`kb-issue-detector.md`](../kb-issue-detector.md)) closed by `=== END ARTIFACT ===`, plus a patch with `"op":"upsert"` (there is no `create`) and every entry field. Take ids from your block only, in order. End with one `=== AUDIT-NOTE ===` ... `=== END AUDIT-NOTE ===` naming the files that got the reading pass, the grep-only ones and the ones not covered.

Shell limits: as in [`kb-refresh-brief-architect.md`](kb-refresh-brief-architect.md) → *Shell limits*.

## Return

At most 6 lines: counts (refreshed / fixed / new), each new id with severity and a one-line title, files read / grep-only / not covered, anything blocked. Do not paste the envelope.
