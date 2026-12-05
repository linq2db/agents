# Splitting a long branch into a review stack of layers

When one branch mixes concerns with different reviewers, it can be split into a stack: layer 1 on `master`, each later layer one commit (or a few) on the one below, the top layer's tree equal to the original branch. This doc is the technique; the PR-shape constraints of a security-advisory fork are in [`pr-and-push.md`](pr-and-push.md) → *Pull requests on a security-advisory private fork*. For moving a few ready commits out of a branch, use `/split-pr` instead.

## Why commit-based splitting fails

Cherry-picking each layer's commits onto `master` in layer order conflicts as soon as a lower layer's commit touched a file an upper layer's commit created (a test added to a fixture an upper layer introduced, a hunk in an upper layer's new class). On one 200-commit branch, 15 of 17 bottom-layer cherry-picks conflicted. A whole-tree `git revert` of the upper layer's commits, newest first, fails the same way: 29 of 42 reverts conflicted, cascading from the aborted ones.

## Peel from the top

Compute each layer's **tree** from the branch tip downward — layer N-1 = layer N minus layer N's content — and commit the trees bottom-up only at the end (`git commit-tree <tree> -p <parent>`; keep the trees under local refs such as `refs/stack/<layer>-tree` meanwhile, since a tree object nothing references is garbage-collected). Every removal starts from a tree that builds, so a failure after a removal names the removed content.

Assign each commit to a layer first, by a named list per layer (unnamed commits default to one layer). Then per file:

1. **Files only the peeled layer touched** → the base version (`git checkout <base> -- <f>`), or removed when the branch added them (`git rm -f`).
2. **Shared source files** → reverse-apply the peeled layer's per-file commit patches, newest first: `git show --format= --binary --output=<p> <c> -- <f>`, then `git apply -R --3way <p>`. Stop a file at its first conflict, resolve by hand, `git add`, continue. This restores text the upper layer rewrote, by construction.
3. **Shared test files** → member-level assembly (below). Don't reverse-apply here: once members of other layers are gone, the patches' context no longer lines up and `--3way` produces nonsense conflicts.

A merge commit's conflict-resolution lines, or a later unnamed commit that edited a line the upper layer introduced, go with the upper layer.

## Member-level assembly of a shared test file

Parse the file (see [`script-authoring.md`](script-authoring.md) → *A C# syntax tree from PowerShell*) and give each member — method, field, helper, nested type; a non-fixture top-level type as a whole — a layer, then write scaffold + members at or below the target layer in file order. Rules that the compiler and the Release analyzers forced, each after a red build:

- **First cut = blame of the declaration line, but that names the *last* commit that touched it.** A member whose name already existed before that commit is older: an upper layer rewrote it in place. Take the lower layer's text from `<commit>^` for it.
- **A member that names a higher-layer member rises with it** (iterate to a fixed point), and a member whose code uses a symbol only a higher layer declares rises too. Keep a symbol fence per layer and grep the layer's diff for it at the end.
- **A non-test helper sits no lower than its lowest user**; otherwise the lower layer keeps a field nothing uses (CA1823 / IDE0052).
- **Attributes:** one written by a named upper-layer commit is dropped from a kept member; one written by an unnamed commit or a merge stays with its method (dropping a rewritten `[Test]` leaves a public non-test method, NUnit1028); one naming an upper-layer symbol is dropped whatever its blame.
- **`using` lines** drop only when added above both the target layer and the layer that created the file, and absent from the base version — a file an upper layer created keeps its scaffold in the lowest layer that has members (removing `using NUnit.Framework;` there broke 224 lines).
- **Directives:** a dropped member can carry the `#if` whose `#endif` sits in the next kept member's leading trivia — remove the orphaned `#endif`, and check the output's `#if` / `#endif` balance.
- A file left with no member at a layer leaves that layer (removed if the branch added it).
- Hunks *inside* a kept member that an upper commit deleted or rewrote are invisible to blame: list the upper layer's deleting hunks per member from each commit's own diff, and rebuild those lines from the commit's parent.

## Moving the layers onto a newer `master`

Merge `master` into the branch tip first (resolve, test, commit). Then move each layer tree with the same resolutions instead of peeling again: make a throwaway commit of the old tree on the old base (`git commit-tree <tree> -p <old base>`), run `git merge-tree --write-tree --name-only <that commit> <new master>`, and resolve the conflicted files in a temporary index (`GIT_INDEX_FILE=<tmp>`, `git read-tree <merged tree>`, `git update-index --cacheinfo`, `git write-tree`). Verify that no layer's own change moved: per file, `git diff <lower> <upper> -- <f> | git patch-id --stable` before and after must match (a differing id with identical added lines is only shifted context).

A clean auto-merge can still be wrong: a file that resets an object's fields merged without the reset of a field `master` had just added. Compare such files with the version that already resolved the same merge (here, the public fix's branch).

## Verifying each layer

Per layer: the top tree equals the branch (`git diff --quiet <tip> <top>`), each layer descends from the one below (`git merge-base --is-ancestor`), the layer's Release builds pass, and its added test methods (methods whose declaration line the layer's diff adds) run by name with `worktree-test.ps1 -ExpectTests`.
