# Work plan: feature-hook-allow-merged-trampolines — pre-commit: let a merge bring the trampolines

**Tier:** S  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** feature/hook-allow-merged-trampolines
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Tier S: one file (`.githooks/pre-commit`), one area, two guards widened by the same rule; the corpus docs that describe the hook follow after the merge, not on this branch.

After the PR merges, a corpus commit (not on this branch: the corpus is shared by every branch, and master's hook refuses until then): claude-setup.md (the `pre-commit` bullet) and pr-and-push.md (*A branch forked before the corpus-submodule migration*, item 2) say that a merge which brings a parent's version passes, and drop the `--no-verify` advice for that case.

## P1 Problem

`.githooks/pre-commit` refuses the commit of a merge that takes another branch's `AGENTS.md` / `CLAUDE.md` or `.claude` gitlink. Guard 2 tests `git diff --cached -- AGENTS.md CLAUDE.md` against `HEAD`, and guard 1 compares the staged gitlink with `HEAD:.claude`; neither reads `MERGE_HEAD`. Since #6671 (`2e0323be87`, 2026-12-14) changed both trampolines on master, every branch that merges master is refused. Measured on #6640's merge of master `4833519988` (2026-12-15): the staged blobs equalled `MERGE_HEAD`'s (`0ad29841d5`, `787cf4a204`), the hook printed "refusing to commit an edit to AGENTS.md / CLAUDE.md", and the merge `dcf4c6daad` went in with `--no-verify`, which also skips guard 1. `pr-and-push.md` → *A branch forked before the corpus-submodule migration* records the same false positive on both guards when #5678 was synced ("the hook has no `MERGE_HEAD` awareness").

## P2 Success criteria

- SC-1 During a merge, a staged `AGENTS.md` / `CLAUDE.md` whose index blob equals that of one of the merged parents (`MERGE_HEAD`, every line for an octopus) commits with the hook running, and so does a staged `.claude` gitlink equal to a merged parent's → G-01
- SC-2 A staged trampoline or gitlink that matches neither `HEAD` nor any merged parent is still refused, in a merge and outside one, with the existing message and the `--no-verify` escape → G-01
- SC-3 A merge that takes the other side's deletion of a trampoline (both index and parent lack it) passes; a deletion in a plain commit is refused → G-01
- SC-4 The script stays POSIX `sh` and runs under Git for Windows' `sh.exe`, the shell the hook runs in here → G-01

## P6 Edit-points

- E-1 `.githooks/pre-commit` — a helper that answers whether a staged path's index entry equals a merged parent's entry for that path, read from `$(git rev-parse --git-path MERGE_HEAD)`; guard 1 and guard 2 skip a path the helper accepts; the header comment says so.

## P9 Verification gates

- G-01: pass — `.build/.agents/hooktest-merge-trampolines.sh` (scratch repo, `core.hooksPath` at a directory holding only the hook, every merge `--no-commit` then `git commit`, as a conflicted merge ends; Git for Windows runs the hook in its `sh.exe`, SC-4). New hook, 10/10 as expected: refused — plain edit of `AGENTS.md`, merge plus a hand edit of `AGENTS.md`, merge plus a hand-set gitlink, plain gitlink bump, plain deletion of `CLAUDE.md`; passed — merge bringing master's trampolines and gitlink (SC-1, both guards), merge bringing master's deletion of `CLAUDE.md` (SC-3), octopus merge whose second parent brings them (two-line `MERGE_HEAD`), merge in a linked worktree (`MERGE_HEAD` under `.git/worktrees/<name>/`), an ordinary commit. Control, master's hook (`613b7690b2`) on the same script: the four merge cases are refused, the other six agree — red→green on exactly the cases SC-1 / SC-3 name. "Merge plus a hand-set gitlink" is refused by guard 1 alone (its trampolines equal master's), so guard 1's exemption is not blanket.
- G-06: pass — `git diff --check origin/master`: clean; the diff touches only `.githooks/pre-commit` (E-1), mode `100755` and LF (`eol=lf`) kept.
- G-07: pass — `git status`: only `.githooks/pre-commit` modified; the scratch repos, hook copies and the script stay under `.build/.agents/`, untracked and ignored.
