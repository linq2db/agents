# Brief: kb-architect in a /kb-refresh run (`delta` and `coverage-fill`)

The prompt gives you: area, mode, currentSha, previous cursor, run prefix `<P>` (for example `kb-refresh-r1218`) and, for `coverage-fill`, `targetFiles`. Run from the linq2db root. This brief replaces the output part of [`kb-architect.md`](../kb-architect.md): you write an **edits file** and run a helper. Never re-type the existing INDEX.md.

## Do

1. Read the existing `.claude/knowledge-base/areas/<AREA>/INDEX.md`. Over 100 KB, read the headings, the sections the change touches and the last coverage entry.
2. `delta`: read the change of every file in `.build/.agents/kb-refresh-files-<AREA>.txt` (status TAB path) with `git diff <previous>..<currentSha> -- <path>`. Read new source files in full, and every file of `...-<AREA>-owned.txt` when the prompt names that list. A scan is enough for generated files, docs pages, large test fixtures and files another area owns, but say "scanned" for them. `coverage-fill`: read every target file in full, no sampling.
3. Correct the claims the change made wrong (`%%REPLACE`) and add new types, files and behaviours to the section they belong to. Describe the code as it now is, not the PR. Where an override was removed, read what the base class does instead.
4. Check every `file:line` you write against the file itself.

## Edits file: `.build/.agents/<P>-edits-<AREA>.txt`

```
%%AFTER
<text that occurs exactly once in INDEX.md>
%%TEXT
<new lines, inserted after the line that holds the anchor>
%%REPLACE
<text that occurs exactly once>
%%TEXT
<its replacement>
%%TIER2 90/90
%%COVERAGE
Read (this run -- delta, sha <short currentSha>, previous cursor <short previous>):
- `<path>` (M) -- <one line: what changed>
%%RAW
=== AUDIT-NOTE ===
<optional: contradictions resolved, anything uncertain>
=== END AUDIT-NOTE ===
%%END
```

- `%%COVERAGE` is required. List every changed file; group near-identical ones with their count.
- `%%TIER1` / `%%TIER2` only when files were added or deleted, or a coverage-fill read new ones. REPLACE the same numbers in the body, never raise them above the files really read, and leave a saturated count alone (label those files as re-visits).
- Files you did not read go into `%%RAW` as `=== DEFERRED-COVERAGE: <AREA> ===`, `{"files":[{"path":"...","reason":"budget"}]}`, `=== END DEFERRED-COVERAGE ===`. A coverage-fill clears its files with `=== DEFERRED-COVERAGE-CLEAR: <AREA> ===`, `{"paths":["..."]}` (the key is `paths`), `=== END DEFERRED-COVERAGE-CLEAR ===`.

Then run, and fix the edits file until it reports `ok`:

`pwsh -NoProfile -File .claude/scripts/kb-splice-edits.ps1 -Area <AREA> -Sha <currentSha> -Edits .build/.agents/<P>-edits-<AREA>.txt -OutFile .build/.agents/<P>-arch-<AREA>.txt`

## Shell limits

- Repo-relative paths only, for everything you write. Write only under `.build/.agents/`, never under `.claude/`.
- One command per Bash call. A hook rejects semicolon, ampersand and pipe inside heredoc bodies: write `@@SEMI@@`, `@@AMP@@`, `@@PIPE@@` (converted back, also inside anchors) instead of rewording.
- Quoted heredocs (`cat > file <<'EOF'`, then `cat >> file <<'EOF'`), several small appends: a large one fails with `ENAMETOOLONG`.
- ASCII only, `--` for dashes. No builds, no tests, no `gh`.

## Return

At most 5 lines per area: the helper's result, how many changed files you read in full / scanned / deferred, anything blocked or uncertain. "Blocked because X" is a valid result; a claim you did not check is not. Do not paste the envelope.
