---
name: year-bump
description: Bump the copyright year in linq2db, the agents corpus and linq2db/docker, and sweep for notices the site list misses. Use when the user says "year-bump", "/year-bump", "bump the copyright year", or from /chores and /release-verify when the year is behind. The diff is user-confirmed.
---

# year-bump

Moves the project's own copyright notices to the new year. Done around each New Year.

## Arguments

- *(none)* — the full run below: every site, one branch per repo.
- `<year>` — overrides the target year.
- `in <worktree>` — **release-prep mode**, used by [`/release-verify`](../release-verify/SKILL.md) step 2. See the last section.

## Sites

| Repo | File | What |
|---|---|---|
| linq2db | `Directory.Build.props` | `<Copyright>` — feeds every nuspec, the assembly attribute and the LINQPad About tab |
| linq2db | `MIT-LICENSE.txt` | the first line |
| linq2db | `docs/source/docfx.json` | `_appFooter` |
| agents (`.claude/`) | `MIT-LICENSE.txt` | the first line |
| linq2db/docker | `LICENSE` | the copyright line |

A range keeps its start year and only its end moves; a single year is replaced.

**Leave alone** — the year is someone else's, or a fact:

- `Build/licenses/**` — third-party notices, taken from package metadata.
- `Examples/**/wwwroot/lib/**` — vendored libraries.
- The ORMBattle header in `Tests/Linq/OrmBattle/OrmBattleTests.cs`.
- Release dates in release notes, dated comments, dates in tests.
- Product names and ids: `windows-<year>`, SQL Server, Visual Studio, `IL2026` / `CA2026`.

## Steps

### 1. Target year

In December, next year; otherwise the current year.

### 2. Sweep

`git fetch origin master`, then from Git Bash:

```bash
git grep -noIiE "(copyright|©|\(c\)).{0,30}(19|20)[0-9]{2}([-–](19|20)[0-9]{2})?" <ref> -- . ":!Build/licenses" ":!Data" ":(exclude,glob)**/wwwroot/lib/**"
```

with `<ref>` = `origin/master`. Keep `-o`: vendored files hold megabyte-long lines. Run it in `.claude` and in the docker clone too — the superproject grep does not enter either. An own notice that is not in *Sites* is bumped **and** added to the table.

**Sibling repos, public only:** `gh repo list linq2db --no-archived --visibility public --json name,licenseInfo`, then read each root licence. Never sweep, edit or name a private repo: security-advisory forks carry the same licence, and this file is public.

### 3. Present the diff

One `<repo> <file>  <old> -> <new>` row per site, then wait for explicit confirmation. If every site is already at the target year, say so and stop.

### 4. Apply

- **linq2db:** branch `infra/year-bump-<year>` from `origin/master`, in a worktree (`agent-rules.md` → *Creating a new branch*). One line per file; keep encoding, BOM and line endings.
- **agents:** a corpus commit in the submodule.
- **docker:** the same branch name in an existing local clone of `linq2db/docker`, and its own PR. Ask for the clone's path if it is unknown. With no clone, report the site as pending; do not clone silently.

Commit, push and PR each need the user's request.

### 5. Verify

After committing, run the step 2 sweep with `<ref>` = `HEAD` in each repo: no own notice is below the target year. Not `origin/master`, which keeps the old year until the merge. Check that `docfx.json` still parses with `ConvertFrom-Json` in pwsh; it holds `//` comments, which strict JSON parsers reject.

## Release-prep mode (`in <worktree>`)

1. Run the step 2 sweep in `<worktree>` with **no** `<ref>`, so it reads the files on disk.
2. Present the diff for the linq2db sites only and wait for confirmation.
3. Edit those files in `<worktree>`. No branch, commit or PR: the edits go into the release-prep commit.
4. Report whether the agents and docker licences still need a normal `/year-bump` run.
