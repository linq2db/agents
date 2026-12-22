# Brief: kb-github-curator in a /kb-refresh run (`github-themes`)

The prompt gives you: one or more areas (do them one after another), currentSha, the date of the previous refresh and the run prefix `<P>`. Run from the linq2db root. This brief replaces the output part of [`kb-github-curator.md`](../kb-github-curator.md): you write an **edits file** per area and run a helper. Never re-type `issues.md`.

Inputs per area, written by `kb-refresh-inputs.ps1`:

- `.claude/knowledge-base/areas/<AREA>/issues.md` -- read it in full
- `.build/.agents/<P>-themein-<AREA>.json` -- new and changed issues / PRs with state and previous state; can be empty
- `.build/.agents/<P>-themeref-<AREA>.txt` -- current state of every item the file cites, the moved ones marked CHANGED

## Do

1. **Correct every stated state** that no longer matches themeref (open, draft, merged, closed), with the date. A theme whose open issues are all closed moves to `## Resolved themes`, naming the closing PR when the inputs show it. An open PR never sits under a resolved theme.
2. **Place every themein item**: in the theme it belongs to, else in a new theme when three or more items share a topic, else as a single line in the closest place the file uses for those. One short clause each, in the file's own style and link format. An item whose area tag looks wrong is placed, and named in the AUDIT-NOTE.
3. Keep every existing citation. Remove one only when it is plainly in the wrong area, and say so in the AUDIT-NOTE.
4. Say only what the title, summary or excerpt supports: describe a PR from its current title and excerpt, not from the old sentence. Link a PR to an issue only when the text names it.
5. When the file says the area has no related issues, replace that with the standard sections. Leave `## Stats` alone: the helper computes it.

## Edits file: `.build/.agents/<P>-themeedits-<AREA>.txt`

`%%REPLACE` / `%%AFTER` blocks as in [`kb-refresh-brief-architect.md`](kb-refresh-brief-architect.md) → *Edits file*, then:

```
%%NOTE
<one line: what changed in this refresh, plus any delta item you did not place and why>
%%RAW
=== AUDIT-NOTE ===
<area, citations added, themes added or moved, anything uncertain>
=== END AUDIT-NOTE ===
%%END
```

`%%NOTE` is required. Then run, and fix the edits file until it reports `ok` with an empty `uncited`:

`pwsh -NoProfile -File .claude/scripts/kb-splice-edits.ps1 -Kind issues -Area <AREA> -Sha <currentSha> -Since <previous refresh date> -Edits .build/.agents/<P>-themeedits-<AREA>.txt -Delta .build/.agents/<P>-themein-<AREA>.json -OutFile .build/.agents/<P>-theme-<AREA>.txt`

Shell limits: as in [`kb-refresh-brief-architect.md`](kb-refresh-brief-architect.md) → *Shell limits*.

## Return

One line per area: the helper's result, themes added or moved to resolved, anything uncertain or blocked. Do not paste the file.
