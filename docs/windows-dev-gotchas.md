# Windows tooling gotchas (git / gh / docker / dotnet / PowerShell)

Git Bash (MSYS / MINGW) on Windows rewrites and fails on a handful of `git` / `gh` / `docker` patterns that work fine on POSIX, and PowerShell / dotnet carry their own Windows-specific traps. These apply to **any** agent or contributor working on this repo from Windows. Claude-Code-tool-specific gotchas (the `Glob` tool, the Bash-permission allowlist) live in the overlay [`windows-gotchas.md`](windows-gotchas.md).

> Some entries cite Claude Code helpers (`.claude/scripts/*.ps1`, the PowerShell / Bash tools, `.build/.agents/` scratch). Those describe the Claude path; other agents substitute their own shell / tooling — the underlying git / gh / OS behavior is what each entry is really about.

## A `!` command handed to the user needs forward-slash paths

When an agent hands the user a command to run themselves with the `!` prefix, it runs through Git Bash, which treats an unquoted backslash as an escape: `! git -C C:\Worktrees\linq2db\x push …` reaches git as `C:Worktreeslinq2dbx` and dies with `fatal: cannot change to …`. Spell every Windows path in a `!` suggestion with forward slashes (`C:/Worktrees/linq2db/x`). It works from Bash and PowerShell alike, so there is no reason to emit the backslash form. (Surfaced on #5991, where the handed-over push failed once before the forward-slash form went through.)

## A `gh api` body handed to the user: use `-F` fields, not piped JSON

`'{…}' | gh api -X PUT <endpoint> --input -` run from the user's PowerShell came back `Problems parsing JSON (HTTP 400)` on valid JSON; the cause was not isolated. `-F` takes the pipe out of it, including for nested objects and booleans: `gh api -X PUT <endpoint> -F "parent[flag]=true"`. Handing over anything byte-sensitive through a pipe has the same exposure, so prefer `cmd /c "tool < file"` for a key or a secret. (Surfaced on #6265, creating the `docs` environment.)

## `gh api` endpoints must not start with `/`

MSYS path-mangles a leading slash into `C:/Program Files/Git/...` and `gh` rejects it. Always write `gh api user`, `gh api repos/linq2db/linq2db/pulls/<n>/reviews` — never `gh api /user` or `gh api /repos/...`. GraphQL calls (`gh api graphql`) are unaffected.

## `gh api graphql --paginate` output + query passing

Two traps when paginating a GraphQL connection (e.g. a PR's `reviewThreads`, which exceeds the default `first:100` on heavily-reviewed PRs):

- **`--paginate` emits one JSON object per page**, concatenated. Piping the whole thing to `ConvertFrom-Json` fails with *"Additional text encountered after finished reading JSON content"*. Add `--jq '<filter>'` so `gh` applies the filter **per page** and streams newline-delimited records you parse line-by-line — or paginate the cursor yourself in a script (the `pr-context.ps1` `reviewThreads` job does the latter). The query must expose `pageInfo { hasNextPage endCursor }` and take an `$endCursor: String` variable for `--paginate` to advance — **naming that variable anything else (e.g. `$cursor`) does not error; `--paginate` silently fetches only the first page**, so items on later pages vanish with no signal (on a heavily-reviewed PR the *newest* threads are exactly what's lost).
- **Pass the query via a variable, not `@file`.** `gh api graphql -f query=@path.graphql` does **not** read the file — it sends the literal `@path.graphql`, and the server rejects it with *"Expected one of SCHEMA, SCALAR, TYPE, … actual: DIR_SIGN (\"@\")"*. Read the file into a variable first (`$q = Get-Content path.graphql -Raw`) and pass `-f query=$q`.
- **Don't backslash-escape regex metachars in a `--jq` filter passed through the Bash tool.** A jq `test("…\.cs$")` (or `\\.`) written through the Bash tool on Windows loses the backslash before jq sees it, so jq aborts with *"jq: invalid escape sequence \".\" in string literal"*. Use an unescaped `.` (which matches a literal dot too) or a character class `[.]` instead of `\.`. Applies to any `--jq` regex, not just graphql.
- **From the PowerShell tool, single-quote a `--jq` program or a `--search` query; don't escape inner double quotes.** A double-quoted argument carrying `` `" `` reaches `gh` with a literal backslash: jq aborts at it with *"unexpected token"*, and `--search "\"a b\""` is split into *"unknown arguments ["a" "b\\"]"*. Write `--jq '.[] | select(.user.login == "x")'` and `--search 'a b'` instead. An inline GraphQL query follows the same rule: `-f query='query { repository(owner: "linq2db", …) … }'`, with the inner `"` unescaped. A `\"` there, even inside single quotes, reaches GitHub as a backslash and fails with *"Expected VALUE, actual: UNKNOWN_CHAR"* (#6430). The same holds for any command in the PowerShell tool: a `\"` inside a double-quoted argument (`git grep -n "x\""`) or a double-quoted string around a nested `"$( … )"` can fail to parse before anything runs (*"The string is missing the terminator"*). Single-quote a pattern that contains double quotes, and build such strings with `-f`. (#6713: two calls lost this way.)

## `git show <ref>:<path>` is path-mangled when the ref contains `/`

Git Bash on Windows treats `<ref>:<path>` as a Unix-style `PATH` list (`:`-separated) when both halves look path-ish, so a ref like `issue/5432-fix-cte-aliases` produces `'issue\5432-fix-cte-aliases;Source\LinqToDB\foo.cs'` and dies with `fatal: ambiguous argument`. Single-token refs (a SHA or `master`) usually escape the heuristic. Workaround: read the blob in two allowlist-friendly steps — `git ls-tree <ref> <path>` returns `<mode> blob <sha> <path>`, then `git cat-file -p <sha>` prints the content. Both match `Bash(git *)` and avoid the colon entirely.

**When the point is to *read* files a stale checkout lacks, [`../scripts/ref-file.ps1`](../scripts/ref-file.ps1) wraps those two steps.** `.claude/scripts/ref-file.ps1 -Ref origin/master -Path 'a/Foo.cs,b/Bar.cs'` writes each file under `.build/.agents/` and returns the written paths as JSON to `Read`. It exists because the inline form's blob-sha parse off `<mode> <type> <object>\t<file>` is the part that silently goes wrong, and because it rejects a glob-looking path up front — `git ls-tree -- '<glob>'` does **not** glob and exits 0 with no output, a result indistinguishable from absence. It preserves the blob's LF endings, where a `Set-Content` round-trip rewrites them to CRLF. Text files only.

**To enumerate by pattern, don't use `git ls-tree … -- '<glob>'`.** The pathspec matches literal paths / directory prefixes, so `-- '*Foo*'` exits **0 with no output** even when matching files exist. Enumerate with `git diff --name-only <base>...<ref>` or `git ls-files`, then filter with `Grep`. This bites hardest right after the rule above sends you to `ls-tree`: on #5764 both review subagents hit it in one session, and one concluded "no baseline files exist for either new test" — abandoning an empirical probe — while 100 such files were on the branch.

**A `{`/`}` in the *path* half is a second, independent trap — brace expansion, not the colon heuristic.** linq2db names several generic types' files with braces (`Source/LinqToDB/Internal/Linq/Query{T}.cs`, and its partials), and bash expands `{T}` before git sees it, so an unquoted `git show <sha>:Source/LinqToDB/Internal/Linq/Query{T}.cs` fails on a path that plainly exists. URL-encoding it (`Query%7BT%7D.cs`) does **not** help — git takes the literal `%7B`. Single-quote the whole `<ref>:<path>` argument: `git show 'origin/pr/<n>:Source/LinqToDB/Internal/Linq/Query{T}.cs'`. This bites even when the colon rule above doesn't, since a SHA ref escapes the `PATH` heuristic entirely. (Surfaced on #5850, where a review pass burned a call on the `%7B` form before retrying with quoting.)

## Cloning the `linq2db.wiki` repo — fixed, with a colon-page fallback

**A plain `git clone` of the wiki works as of 2026-07-31.** The one page whose filename held an NTFS-illegal colon was renamed (`linq2db.wiki` `f338e68`), so clone / edit / commit / push behave normally and the long-lived `../linq2db.wiki` clone is a full (non-sparse) checkout.

**Pushing needs a credential helper override in an agent session, and the success case still prints `fatal:`.** The clone's `credential.helper` is `manager` (Git Credential Manager), which cannot prompt when the harness disables interactivity — a plain `git push` dies with `fatal: Cannot prompt because user interactivity has been disabled` / `could not read Username for 'https://github.com'`. Supply `gh`'s credential as a **per-invocation** override rather than changing the user's config:

```
git -C ../linq2db.wiki -c 'credential.helper=!gh auth git-credential' push origin master
```

Read the **exit code and the ref line**, not the presence of `fatal:` — git tries the configured helper first, so a successful push still prints GCM's `fatal: Cannot prompt …` immediately above `e781976..4dabd6b  master -> master`. Treating that line as failure and retrying is the trap. The same override works for any repo whose remote is HTTPS (fetching a public repo needs no auth, which is why only pushes hit this). (Surfaced on #5873, two wiki pushes.)

**If a colon-titled page reappears** (a checkout fails with "invalid path … : …"), rename it — don't `git add` / commit from the failed checkout, where every other page shows as a staged deletion. To commit beside it, use [`wiki-commit.ps1`](../scripts/wiki-commit.ps1) (`-Page <page>.md -MessageFile <path> [-DryRun]`): it bases the commit on `origin/master` and aborts before moving any ref if the diff touches anything but the named page(s). Push stays a separate, separately-approved step.

**Before creating a wiki page for a task** (a dev note; analyzer rule pages live in `docs/source/documentation/analyzers/` since #6477), fetch and check whether it already exists — `git -C ../linq2db.wiki fetch origin` then `git -C ../linq2db.wiki ls-tree origin/master <page>.md`. Pages are often authored out-of-band; drafting one that already exists wastes effort and risks overwriting a maintainer's page. **A PR body's "post-merge follow-up: create wiki page X" bullet is *not* evidence the page is absent** — such follow-up lists are aspirational and frequently lag the already-authored page. Run the `ls-tree` check before telling the user a page doesn't exist; don't infer its status from PR-body prose (an instance of *fetched content is a claim, verify it*). Corrected on PR #5703, where the `LINQ2DB1001` page existed despite the PR body listing it as a to-do.

**Renaming a wiki page** (e.g. its title changed): plain `git mv <old>.md <new>.md` + `git add` + commit works. First `git -C ../linq2db.wiki grep -n "<oldId>" HEAD -- "*.md"` first to catch any *other* page linking the old name (the rename would break those links). Done on PR #5703 (`LINQ2DB1001.md` → `L2DB1001.md`, plus its `helpLinkUri`/editorconfig id references).

## `gh ... --body` is banned

Always use `--body-file <path>` (file) or `--body-file -` (stdin heredoc). Why: any `gh` subcommand (`gh pr comment`, `gh issue comment`, `gh pr create`, `gh issue create`, `gh pr edit`, `gh issue edit`, …) that receives a body whose first token starts with `/` has the leading `/` rewritten to `C:/Program Files/Git/...` before `gh` sees it — the comment posts successfully with a mangled body and there is no error. Symptom seen in the wild: `gh pr comment <n> --body "/azp run test-all"` landed as `C:/Program Files/Git/azp run test-all`, which doesn't trigger Azure Pipelines. The blanket ban removes the entire failure class:

```
gh pr comment <n> --repo <o>/<r> --body-file - <<'BODY'
/azp run test-all
BODY
```

For the most common case — posting an `/azp run …` CI trigger — use `.claude/scripts/azp-run.ps1` (`.claude\scripts\azp-run.ps1 -Pr <n> [-Pipeline <name>[,<name>…]]`); the script feeds the body via stdin and is mangling-immune by construction, and posts one comment per pipeline when given several (Azure parses one command per comment). Invoke it directly via the PowerShell tool, not wrapped in `Bash(pwsh -NoProfile -File …)`. After posting any `--body-file -` body that starts with `/`, verify with `gh api repos/<o>/<r>/issues/comments/<id> --jq '.body'` — the mangling is invisible from `gh pr comment` stdout (it only prints the comment URL).

## `gh ... --body @-` is not the stdin flag

`gh` treats `@-` as a literal body string, not "read from stdin" — `gh issue edit N --body @- <<'BODY' … BODY` silently sets the body to `@-`. The blanket ban above already requires `--body-file -` for stdin and `--body-file <path>` for a file; the `@-` form is called out separately because it looks plausible enough to slip past the ban.

## `gh` prints a `hint:` block on stderr after some read commands

Reads such as `gh pr view`, `gh pr checks`, `gh run view` and `gh api …/pulls/<n>` can add about eight lines that start with `hint: if you need to wait for …` and advertise `gh event listen`. They are not part of the result. Add `2>$null` in a loop or where the output is parsed, and check `$LASTEXITCODE` there, because the redirect hides real errors too. With `2>&1` the hint lands in the parsed output. (#6430, 2026-12-20)

Never add `2>$null` to a write (`gh pr edit`, `gh api -X PATCH`): a failed edit then looks like a success. Read the stored text back after it. (#6185, 2027-01-01: a description edit failed unseen)

## Multi-line `git commit` messages: write to a file + `-F`

The Bash tool is Git Bash (POSIX sh), **not** PowerShell — a PowerShell here-string `git commit -m @'…'@` is not a heredoc there, so the `@'` / `'@` markers leak into the message (mangled subject line `@`, trailing `@` footer), forcing an amend. Bash double-quoted `-m "…"` also command-substitutes backticks (`` `word` `` vanishes). Robust on Windows regardless of shell or content: `Write` the message to `.build/.agents/commit-msg.txt`, then `git commit -F <path>` (and `git commit --amend -F <path>` to fix a botched one). Same trap/fix the `gh … --body-file` rules above address for issue/PR bodies.

Repeated `-m "para"` flags are the simplest Bash-safe multi-paragraph form, but **any body containing `;`, `&&`, `||`, or the name of a hook-banned command must go through `-F <file>`**: a PreToolUse hook sees one opaque command string and cannot tell prose from shell syntax, so a paragraph quoting `CAST(@name AS Decimal(18, 10)); …` fails with `';' chaining`, and a commit message *explaining* a build-server change is blocked by `ban-build-server-shutdown.js`. The same blind spot applies to any tool call whose command string carries prose. (#5723)

**`gh pr create --title` and `gh pr edit --title` have no file option: put a title with backticks in single quotes.** In Bash double quotes the word is run as a command and disappears from the title, and the command still succeeds. Read the title back with `gh pr view <n> --json title`. (#6987: the title lost `Informix` until it was corrected.)

## Fetch a PR head via `refs/pull/<n>/head` into `origin/pr/<n>`

`git fetch origin <headRefName>:refs/remotes/origin/<headRefName>` is fragile — when the head ref isn't tracked by the local remote's fetch refspec (fork PRs, pruned branches, stale refs), the fetch exits 0 but creates no usable ref, and a later `git diff origin/master...origin/<headRefName>` dies with "ambiguous argument". Instead:

```
git fetch origin +refs/pull/<n>/head:refs/remotes/origin/pr/<n>
```

Then diff/log against `origin/pr/<n>` — works for any PR (upstream branch, fork, closed, whatever), never collides with local branch names, and the `pr/<n>` namespace is self-documenting.

**Keep the leading `+`.** Without it a force-pushed or rebased PR head is rejected as `! [rejected] … (non-fast-forward)`, the old `origin/pr/<n>` stays in place, and every later read silently sees the stale branch. In a multi-refspec fetch the other refs still update, so the one rejection is easy to miss. (#5959)

**When you *do* need the branch itself, spell the source side `refs/heads/<branch>` — a bare slashed branch name deletes the destination.** The failure above is a fetch that creates nothing; this one is worse, because it *destroys* something. A branch named `issue/5814-projectflags-condition-analyzer` does not resolve as a source in `git fetch origin <src>:<dst>` — git reads the source as empty and takes the refspec as a **delete** of `<dst>`, printing `- [deleted] (none) -> origin/issue/5814-…` and exiting 0. If a remote-tracking ref was already there, it is now gone, and the next `git grep origin/issue/…` fails with `unable to resolve revision` in a way that looks like the branch never existed. The working form is:

```
git fetch origin refs/heads/<branch>:refs/remotes/origin/<branch>
```

Recovery is just re-running it correctly. Prefer `refs/pull/<n>/head` above whenever a read-only view is enough; reach for the branch form only when you need to `git worktree add` a checkout you will commit to. (Surfaced on #5877, where the malformed refspec deleted the tracking ref seconds after it was created; `git ls-remote --heads origin '*<id>*'` confirmed the branch was alive on the remote and settled it in one call.)

**The short source form isn't just useless — it can be destructive.** Fetching a **named branch** as `git fetch origin <branch>:refs/remotes/origin/<branch>` (source side without the `refs/heads/` prefix) can resolve the source to nothing and report `- [deleted] (none) -> origin/<branch>`, *deleting* the destination tracking ref, while `git ls-remote origin "refs/heads/<branch>"` shows the branch alive at the expected SHA. Always fully qualify both sides: `git fetch origin refs/heads/<branch>:refs/remotes/origin/<branch>`. (Surfaced on #5720 fetching `feature/bundle-analyzers-into-core`, whose head SHA `gh pr view` had just reported.)

**Enforced by `.claude/hooks/require-qualified-fetch-refspec.js`** (wire it under `PreToolUse`, matcher `Bash|PowerShell`, as [`claude-setup.md`](claude-setup.md) describes for the other hooks). It blocks a `git fetch` refspec whose source is not `refs/…`, `HEAD`, a SHA or empty. The rule above was already written down when #5942 (2026-10-25) deleted both `origin/feature/net11-support` and `origin/master` this way, leaving `origin/HEAD` dangling.

## Finding whether an open PR adds a token (`gh search code` indexes only `master`)

`gh search code "<token>" --repo <o>/<r>` searches the **default branch only**, so a token that exists only on an unmerged PR branch (a new convention, a renamed symbol) returns zero matches even though the PR adds it. Two consequences:

- To find *which* open PR introduces a token, list open PRs (`gh pr list --state open --json number,title,author,headRefName`) and scan titles/bodies, then confirm against the actual patch.
- To check whether a specific PR's diff contains a token, **don't** `gh pr diff <n> --patch | grep <token>` — the pipe misses allowlist matching, and `gh pr diff` truncates large diffs (it returned a false `0` count on a 112k-line PR this way). Use the files API, which reads the real per-file patches in one allowlisted call:

```
gh api repos/<o>/<r>/pulls/<n>/files --paginate --jq 'select(.patch != null) | select(.patch | contains("<token>")) | .filename'
```

Files with very large patches have `.patch` omitted by the API (hence the `!= null` guard); for those, read the file at the PR head via `git ls-tree` + `git cat-file` instead. Same rule for bounding output generally: prefer a command's own `--limit` / `--jq` over piping to `| head`, which is a novel command string that misses the allowlist.

### `gh pr view --json files` stops at 100 files, and the truncation looks like a measurement

`gh pr view <n> --json files` returns at most **100** entries with no error, no flag to raise it and nothing in the payload saying it was cut. That makes it dangerous for exactly the thing it is convenient for — bucketing a PR's changed paths to decide what a PR touches — because the answer arrives as a tidy count. On a 282-file PR the first 100 paths were all outside `Source/`, so a triage table read `source=0` and the PR was classified as infra-only; it does touch `Source/`. Same failure shape as the `git ls-tree` pathspec trap: a wrong answer that is indistinguishable from a right one.

**A count of exactly 100 means truncated — re-run paginated**, and prefer the paginated form outright whenever the count feeds a decision:

```
gh api repos/<o>/<r>/pulls/<n>/files --paginate --jq '.[].filename'
```

(Surfaced 2026-09-05 triaging 6.5.0's milestone PRs for release notes; #5614's one `Source/` change turned out to be a whitespace-only edit, so the classification survived — by luck, not by method.)

## Transient `fatal error — add_item` on parallel fork bursts

When several parallel Bash calls launch Git Bash at once, one may die with `fatal error — add_item (… errno 1)`. Retry the specific failed command individually; it almost always succeeds on the next attempt. This is a MSYS cygheap race, not a command error.

It also fires on **sequential, single** Bash calls — not only parallel bursts — and a retry does **not** always clear it (it can fail several times in a row). When it recurs, stop retrying and **route the call through the PowerShell tool** instead (or, for `gh`, the `Invoke-Gh` helpers): that bypasses the Git-Bash/MSYS layer entirely and the command runs clean. (Surfaced on PR #5605: `gh pr checks` failed twice via Bash, then succeeded immediately via the PowerShell tool, as did `post-pr-review.ps1`.)

**For a Claude Code session: retry once, then treat the Bash tool as unavailable for `git` / `gh` for the rest of the session** rather than re-testing it per call. It is not correlated with the command — on the 6.5.0 merge session it killed four separately-issued, well-formed calls spread over two hours while every PowerShell-tool equivalent succeeded first try, so each Bash retry was a round-trip spent re-discovering the same thing. **Except for a `git` command that runs a hook** (`commit`, `push`): the hook spawns `sh.exe`, so it fails the same way from the PowerShell tool. Wait and retry rather than switching tools, and never reach for `--no-verify` — on #6003 it cleared by itself a few minutes later. It can also last far longer: on #5943 a hook-running `git commit` failed five times over about 25 minutes, including after a 3-minute wait, then went through first time. After three failures, stop retrying and hand the commit back to the user **for a terminal outside Claude Code** rather than looping: a `!` command runs through the session's own Bash and dies the same way. When it lasts for hours, every MSYS-dependent git step fails, not just hooks: `push` (its credential helper runs through `sh`), and any `!` command. Two steps still complete despite the error: `git worktree add` (only `post-checkout` fails) and `git merge` (only `post-merge` fails), so check the result (`git log -1`, `git worktree list`) rather than the exit code. A list of `bash.exe` processes is no diagnosis: the statusline spawns short-lived shells continuously, so they read as hung when they are seconds old. (#6194, 2026-10-31: seven hook-running commits and both pushes failed over an evening, the `!` push included; each went through first time from the user's own terminal.)

It also kills `git worktree add`'s `post-checkout` bootstrap (exit 5, `.claude/` left empty — use the manual clone in [`worktree.md`](worktree.md) → *Bootstrapping `.claude/` in a worktree*), and under it a `git push` can surface as `could not read Username for 'https://github.com'` rather than the crash itself. That is not an auth failure: hand the push to the user as a `!` command, same as the three-failure commit rule. (#6220: a commit failed three times, then two pushes failed this way; both went through when the user ran them.)

## `docker exec <container> /<container-side-path>` is path-mangled

Git Bash rewrites `/usr/local/bin/foo` to `C:/Program Files/Git/usr/local/bin/foo` before docker sees it, so any `docker exec` that references a container-side absolute path fails with `stat … no such file or directory`. Workaround: prefix the command with `MSYS_NO_PATHCONV=1` **and** invoke through `bash -c '…'` so the path lives inside a single argument that bypasses the rewrite:

```
MSYS_NO_PATHCONV=1 docker exec firebird50 bash -c '/usr/local/firebird/bin/firebird -z'
```

Commands that don't reference container-side paths (`docker exec firebird50 isql -version`) are unaffected.

## A published container port always accepts connections — `Test-NetConnection` proves nothing

Docker Desktop's port proxy binds the host-side port for the container's whole lifetime, independent of
whether anything inside the container is listening. So `Test-NetConnection localhost -Port 50000` returns
`TcpTestSucceeded: True` for a container whose service crashed at startup, never started, or is still
initializing — the TCP handshake completes against the proxy, not the service. The same applies to
`telnet`, `nc -z`, and any other connect-only check.

To establish that a containerised service is actually up, probe **inside** the container or through its
own protocol:

```
docker exec <container> ss -lntp                    # is anything bound in the container's netns?
docker logs --tail 50 <container>                   # startup complete, or a crash loop?
docker exec <container> db2cli validate -connect …  # the service's own client
```

Hit on 6.4.0 while diagnosing DB2: the port test "confirmed reachability" for hours while the real
failure was client-side (`SQLAllocHandle` failing before any socket was opened). A green connect-only
check is weak evidence at best — don't let it eliminate a hypothesis.

## Native-command stdout is decoded via the console code page, not UTF-8

Capturing `gh` / `git` / other native-command output that may contain non-ASCII (emoji, em-dash, accented letters) into a pwsh variable mangles the bytes before any string op runs — the robot emoji `🤖` (UTF-8 `F0 9F A4 96`) comes back as the literal 4-character sequence `≡ƒñû`, subsequent `.Contains(robot)` / `.Replace(robot, …)` silently misses, and the garbled bytes get round-tripped back to GitHub. **Don't capture body-ish output into a variable for string surgery.** Options in priority order:

1. **Use an existing helper that goes through `Invoke-Gh` from `_shared.ps1`** — it configures the process pipes as UTF-8, so round-trip is clean. For PR body edits specifically, use `.claude/scripts/pr-body-edit.ps1` (manifest-driven, ASCII-anchor insertions, encoding-safe). Do **not** roll an ad-hoc `gh pr view … | pwsh` pipeline. A further trap when hand-rolling: `gh … > .build/.agents/x.json` lands the file in the **Bash tool's cwd**, which may be a **worktree** (e.g. `<worktrees-root>/<slug>`), not the primary clone — so a follow-up reader (a python/pwsh script written via the Write tool to the primary-clone absolute path) fails with `FileNotFound`. `pwsh -File` scripts read stdin manifests and stage under a `workDir` they control, sidestepping this; if you must hand-roll, run `pwd` first and use one consistent absolute path for the round-trip.
2. **File roundtrip.** `gh api repos/<o>/<r>/pulls/<n> --jq '.body' > path` to land raw bytes on disk, then `[System.IO.File]::ReadAllText($path, [System.Text.UTF8Encoding]::new($false))` to read them back as UTF-8. Write the modified body with the same UTF-8-no-BOM encoding and post via `gh pr edit --body-file`. Note: `ReadAllText(path, encoding)` always auto-detects and strips a UTF-8 BOM if one is present — the `encoding` argument is the *fallback* used when no BOM exists, not a "decode without BOM detection" flag. Passing `UTF8Encoding($false)` doesn't skip BOM-stripping; it just controls what encoding to assume for the BOM-less case.
3. **ASCII-only anchors.** When doing any string-match / substitution on content that may have traveled through native-command stdout, anchor on an ASCII-only marker (a plain heading like `"## Summary"`, or a `Co-authored-by:` trailer line) — never on an emoji-bearing line, whose bytes get mangled. Relatedly: pwsh captures multi-line native-command stdout as a **string array**, not a joined string — always `-join "\`n"` (or file roundtrip) before `.Contains` / `.Replace` **or `-split`**. The `-split` case is the one that reads as a disaster rather than a bug: splitting the *array* on a newline yields a single "line", which looks exactly like a body whose newlines were collapsed on the server.

4. **A per-character regex splits surrogate pairs, so intact non-BMP text reports as corrupt.** Verifying a round-tripped body with `[regex]::Matches($s, '[^\x00-\x7F]')` returns the robot emoji `🤖` (U+1F916) as **two** chars, each rendering as `�` — the classic replacement-character signature, from a string that is perfectly intact. Combined with the `-split` artifact above it produces a convincing false report of encoding damage. Check for real damage with `$s.Contains([char]0xFFFD)` (an actual U+FFFD) and for survival with `$s.Contains([char]::ConvertFromUtf32(0x1F916))` — never by eyeballing per-character regex output. (Surfaced on #5870 verifying a PR-body edit: both artifacts fired at once and the body was fine.)
4. **Preview before push.** Whatever the mechanism, dump the candidate body to a file and `Read` it before calling `gh pr edit`. Encoding mistakes are invisible from stdout counts alone.

## PowerShell gotchas

These are PowerShell-specific quirks that bit during `/kb-build` work and recur in any PS-heavy operation:

### Deleting tracked directories: `git rm -r`, not `Remove-Item -Recurse`

The auto-mode permission classifier blocks `Remove-Item -Recurse` on repo directories as irreversible local destruction, even when every file in them is committed. For **tracked** paths use `git -C <repo> rm -r -q -- <dir>…` instead: it is the natural tool, the deletion is staged and reversible (`git restore --staged --worktree`), and it was accepted where the recursive delete was denied. Untracked scratch under `.build/.agents/` is a different case — `Remove-Item` on files you created this session is fine.

### `Select-String` is case-insensitive by default

Unlike `Grep` / `rg`, `Select-String` ignores case unless given `-CaseSensitive`. Filtering build or test output for failures is where this bites: `-Pattern "error [A-Z]{2}"` — meant to catch `error CS0103` / `error MSB1001` — also matches every `Error output` line MTP prints per test, so the result is flooded with noise and the actual diagnostic scrolls off whatever `Select-Object -First N` you applied. Pass `-CaseSensitive` whenever the pattern's discrimination depends on case, and prefer anchoring (`"^failed "`) over bare substrings for run summaries.

### Bracket-named files trigger PS wildcard handling

`Resolve-Path`, `Get-Item`, and `Test-Path` (without `-LiteralPath`) treat `[` and `]` in path arguments as wildcard metacharacters. A file like `[Internal]-Foo.md` (saw this on a wiki article during step 9) is silently skipped — `Get-Item '[Internal]-Foo.md'` returns nothing, no error. Then downstream code that assumes the result is non-null produces 0-byte writes / null derefs.

**Fix**: always use `-LiteralPath` on these cmdlets when the path could contain brackets:

```powershell
Get-Item -LiteralPath '[Internal]-Foo.md'      # works
Get-Item              '[Internal]-Foo.md'      # silently empty
Test-Path -LiteralPath '[Internal]-Foo.md'     # accurate
[System.IO.File]::WriteAllText('C:\path with [brackets]\file.md', $content, $utf8)   # always literal
```

`[System.IO.File]::*` methods take literal paths natively — no `-LiteralPath` analogue needed.

### Scripted bulk edits of tracked sources strip the UTF-8 BOM

`[System.IO.File]::WriteAllText($path, $text)` **without** an encoding argument writes UTF-8 *without* BOM. Most sources in this repo carry a BOM, so a scripted one-attribute edit across N files silently rewrites line 1 of every one of them — the diff shows `2 +--` per file where you expected `1 +-`, and the phantom hunk reaches review. `Set-Content` has the mirror problem for line endings (CRLF on Windows, so an LF-only file — every wiki page — is rewritten wholesale).

Round-trip the bytes instead, and preserve whatever the file already had — hard-coding `UTF8Encoding($true)` is the mirror mistake, because some sources are BOM-less (`Tests/Linq/Linq/StringFunctionTests.cs`, #6498):

```powershell
$bytes  = [System.IO.File]::ReadAllBytes($f)
$hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
$text   = [System.Text.Encoding]::UTF8.GetString($bytes)
if ($hasBom) { $text = $text.Substring(1) }
$text   = $text.Replace($old, $new)                       # no newline literals -> line endings survive
$enc    = New-Object System.Text.UTF8Encoding($hasBom)
[System.IO.File]::WriteAllBytes($f, $enc.GetPreamble() + $enc.GetBytes($text))
```

**Verify with `git diff --stat`, not by eye**: every file should show exactly the line count your transformation changes. A uniform off-by-one across all touched files is the BOM signature. (Surfaced 2026-07-30 adding one `PrivateAssets` attribute to 10 `.csproj` files on #5720 — all ten came back `2 +--`; reverted and redone byte-level.)

**Repairing a strip: take each file's BOM state from the diff, not from the repo-wide convention.** The convention is per file *type*, not global — `.cs` sources carry a BOM, but `Source/LinqToDB/PublicAPI/PublicAPI.*.txt` does not — so a blanket "restore the BOMs I just stripped" over-corrects and *adds* one where none belonged, producing the same phantom line-1 hunk in the opposite direction. The diff is authoritative and directly readable: a stripped BOM shows as `-﻿using System;` → `+using System;` on line 1, an added one as the reverse. Iterate per file until `git diff --cached --stat` shows only the lines your change actually touches. Don't settle it from a census or from memory — [`agent-guardrails.md`](agent-guardrails.md) records a "PublicAPI files are BOM-less" claim that was wrong on 71 of 72 files. (Surfaced on #5643: an identifier rename across 10 files stripped 10 BOMs, and the blanket restore then added one to `PublicAPI.Unshipped.txt`, needing a second correction before the commit.)

### `git grep` cannot match a BOM — read the first three bytes instead

`git grep -l -P "^\xEF\xBB\xBF" <ref> -- '<glob>'` returns **0 matches** over files that do carry a BOM: git normalises the byte-order mark out of what the pattern sees, so the anchored form can never hit. The failure is silent and inverts the answer — an empty result reads as "no file here has a BOM", which is the opposite of the truth in a repo where most sources do. `Grep` has the same limitation, since it is ripgrep over the same content.

Read the bytes:

```powershell
$fs = [System.IO.File]::OpenRead($path); $b = New-Object byte[] 3
[void]$fs.Read($b, 0, 3); $fs.Close()
$hasBom = $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF
```

For a *census* across a directory, loop that over `Get-ChildItem` — one process, no git calls. Do **not** loop `git ls-tree` + `git cat-file` per file to do the same job from a ref: on `Tests/Linq/Linq` (211 files) that shape blew the 120 s tool timeout and had to be abandoned, while the byte read answered in one call. (Surfaced on #5740 checking a reviewer's claim that a new test file's BOM was "not used elsewhere in the repo" — the byte census returned 157 of 211 siblings carrying one, refuting it; the `git grep` attempt had returned 0 and would have appeared to confirm it.)

### A file that stays dirty after `git restore` — mixed line endings in the committed blob

A tracked file can show a permanent one-line `1 +-` diff that `git restore` does not clear and that looks like a no-op change (identical text on both sides). Under `core.autocrlf=true` that means the *committed blob* has an inconsistent line ending on that line — normally a lone CRLF among LFs, left by some earlier editor — so checkout smudges it to CRCRLF and the commit-time normalization can never reproduce the stored bytes. Confirm rather than chase it:

```
git diff --ignore-cr-at-eol --stat -- <path>      # empty output => it is only the EOL
git config --get core.autocrlf                   # true in the affected checkout
```

It is a property of the blob, not of your work: the same file is clean in a checkout with `core.autocrlf=false`, which is why one clone shows it and another doesn't. Leave it unstaged — it is not yours to fix mid-task, and staging it puts a whitespace-only hunk in the diff. Fixing it properly is its own commit (rewrite the line's ending) on `master`, not a rider on a feature branch. (Surfaced 2026-08-18 in the #5614 worktree: `SelectQueryOptimizerVisitor.cs` line 1056, inherited from #5774, survived two `git restore` calls before the EOL check settled it.)

**When the phantom file is one `master` also modified, "leave it unstaged" stops being available.** `git merge origin/master` refuses with *"Your local changes to the following files would be overwritten by merge"* and aborts, and there is no working-tree state that satisfies its safety check — the blob is unrepresentable under the checkout's normalization, so **all** of `git restore`, `git checkout HEAD -- <path>`, `git checkout` with `-c core.autocrlf=false`, and `git stash push -- <path>` leave the file dirty the instant they finish. `git update-index --assume-unchanged` does **not** help either: merge refreshes the index and refuses anyway. The only way forward is to change the blob, i.e. commit the normalization on the branch you are merging into. Check `master`'s copy first (`git grep -c $'\r' origin/master -- <path>`): when it is already clean — the usual case, since the merge is what brings the fixed copy in — that commit contributes nothing to the PR's diff against `master`, which is what makes it acceptable on a feature branch rather than a violation of the paragraph above. Confirm with the user before committing it, and keep it a separate commit with its own message. (Surfaced 2026-08-26 syncing #5643, on the same `SelectQueryOptimizerVisitor.cs` line — four restore strategies were tried before the blob-level fix.)

### `-UseBasicParsing` is deprecated, not removed

`Invoke-WebRequest` and `Invoke-RestMethod` still accept `-UseBasicParsing` in PowerShell Core 7+. It became a no-op (PS Core uses the basic parser by default), but the parameter itself remains for back-compat with PS 5.1 scripts. Verified on pwsh 7.6.1: `(Get-Command Invoke-WebRequest).Parameters.ContainsKey('UseBasicParsing')` returns `True`; a live HTTPS call with the flag returns status 200. When a review flags a `-UseBasicParsing` call as "will throw at runtime", treat as **Inaccurate** unless you can reproduce a `ParameterBindingException` against pwsh 7+. Surfaced 2026-05-14 on PR #5521 (Copilot review comments 3244572156 / 3244572193 / 3244572209).

### `(if ... else ...)` as an expression argument is a parse error

PS5 made `if` usable as an expression (yields a value), but **only as the bare statement**, not when wrapped in parentheses inside a larger expression like a hashtable initializer:

```powershell
# WRONG — parse error: "The term 'if' is not recognized as a name of a cmdlet"
$probes += [pscustomobject]@{ Foo = (if ($x) { 'a' } else { 'b' }) }

# RIGHT — bare if/else evaluates as a value
$probes += [pscustomobject]@{ Foo = if ($x) { 'a' } else { 'b' } }

# RIGHT — extract first
$foo = if ($x) { 'a' } else { 'b' }
$probes += [pscustomobject]@{ Foo = $foo }

# RIGHT (PS7+) — ternary
$probes += [pscustomobject]@{ Foo = $x ? 'a' : 'b' }
```

Note the difference is the parentheses — `(if ...)` is treated as a command-call attempt that fails parsing; bare `if ... else` is recognised as a value-yielding expression.

### One line of native output is a string, not an array

PowerShell returns a native command's output as an array only when it has two or more lines. With one line it is a plain string, and `$out[0]` is its first **character**. `git merge-tree --write-tree` prints one line when the merge is clean and more when it conflicts, so `$tree[0]` works only in the conflict case. Wrap the call: `$out = @(git …)`. (#6677: `git commit-tree $mt[0]` failed with `not a valid object name a`.)

### Single-line JSON breaks `Grep` (line-based matching)

`ConvertTo-Json -Compress` and large JSON pipelines that get serialized through `Set-Content -NoNewline` can produce multi-MB JSON on a single physical line. ripgrep / `Grep` is line-based — searching for `breaking` in a 7.2 MB single-line JSON file silently returns "Found 0 occurrences" because there's only 1 line and the regex matches on line content.

**Fix**: when emitting JSON for later `Grep` use, omit `-Compress` so each field gets its own line:

```powershell
$obj | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $dst -Encoding utf8
```

Or reformat after-the-fact: `Get-Content $compressed -Raw | ConvertFrom-Json | ConvertTo-Json -Depth 100 | Set-Content $pretty`. The size cost is ~10-15% (whitespace), worth it for grep-ability.

For pure regex matching against the in-memory string, `[regex]::Matches($content, $pattern)` works regardless of line structure — useful when the file structure is locked.

### Function-call scoping in nested closures

Functions defined in the outer scope are visible in nested scopes BUT external `$variables` referenced inside the function may not capture as expected when the function runs in a different scope (pipeline / `ForEach-Object` / nested function). When a function references a parent-scope variable that isn't passed as a parameter, behavior is silent-empty: the function runs without error but returns `@()` or `$null`.

**Fix**: pass external state explicitly via parameters:

```powershell
# RISKY — function relies on outer-scope $threshold being visible at call site
function Filter-Items { ($args[0] | Where-Object { $_.Count -gt $threshold }) }

# SAFE — explicit parameter
function Filter-Items {
    param($Items, [int]$Threshold)
    @($Items | Where-Object { $_.Count -gt $Threshold })
}
```

This bit `Build-Themes` during `/kb-build` step 8 — the function returned 0 themes for closed-issue clusters even when 187 closed issues existed, because an outer `$stopWords` reference wasn't reliably captured. Symptom: silent miss-rate, no parse error, no exception. Hard to detect without separate validation tests.

### `Set-Location` does not change the directory .NET APIs and native processes resolve against

`Set-Location` (and `cd`) updates PowerShell's *provider* location. It does **not** update
`[System.Environment]::CurrentDirectory`, which is what .NET file APIs and child processes actually
use. So after `Set-Location <worktree>`, a relative path handed to a .NET method still resolves
against the shell's original directory:

```powershell
Set-Location C:\Worktrees\linq2db\release-6.4.0
[System.IO.Compression.ZipFile]::OpenRead('.build\package\release\pkg.nupkg')
# Could not find a part of the path 'C:\GitHub\linq2db.claude\.build\package\release\pkg.nupkg'
```

**Always pass absolute paths to .NET file APIs** (`[System.IO.*]`, `ZipFile`, `File`, `Directory`).
PowerShell *cmdlets* (`Get-ChildItem`, `Test-Path`, `Copy-Item`) honour the provider location and are
unaffected — which is what makes this confusing: the same relative path works in one call and fails
in the next line. Same root cause as native processes inheriting the wrong working directory (see
`Start-Process -WorkingDirectory`, and the `cmd /c <script>.cmd` case below).

**Order the destructive step last.** This bites hardest in a delete-then-write sequence: on 6.4.0 an
`ExtractToDirectory` with a relative source failed *after* `Remove-Item` had already removed the
target, leaving the LINQPad 5 driver uninstalled rather than replaced. Verify the source resolves
(`Test-Path`) before deleting the destination, or extract to a temp location and swap.

### `Start-Process` pops a console window unless you pass `-NoNewWindow`

`Start-Process` is the natural choice when you need `-WorkingDirectory` *plus* stdout/stderr
redirection *plus* an exit code (`-Wait -PassThru`) — which is why the benchmark and stack-sweep
recipes reach for it. By default it launches a console app in its **own new window**, so every
invocation flashes a window onto the user's desktop; a sweep of N sizes means N windows. Always add
`-NoNewWindow`:

```powershell
Start-Process -FilePath dotnet -ArgumentList 'app.dll','arg' -WorkingDirectory $bin `
    -RedirectStandardOutput $log -RedirectStandardError "$log.err" -Wait -PassThru -NoNewWindow
```

Plain inline invocation (`& dotnet app.dll`) never does this — the window only appears once you move
to `Start-Process`. Surfaced 2026-08-12: the user asked *"why you started to run dotnet processes as
visible windows recently"* after a run of benchmark A/B invocations.

### Method calls on a collection are distributed to its elements (member enumeration)

A PowerShell function returning a collection type unrolls it into the pipeline, so the caller gets
`object[]`, not the original object. Calling a method the *array* doesn't have then silently invokes
it on every **element** instead:

```powershell
function Get-Set { $s = [System.Collections.Generic.HashSet[string]]::new(); ...; return $s }
$a = Get-Set; $b = Get-Set
$a.SetEquals($b)   # "[System.String] does not contain a method named 'SetEquals'" — once per element
```

Return with the unary comma to suppress unrolling: `return ,$s`. The dangerous variant is when the
distributed call *succeeds*: `.Contains()` exists on both `HashSet[string]` and `object[]`, so the
same code silently switches from set semantics to array scanning and still produces a plausible
answer. Hit on 6.4.0 comparing declared-API sets, where it briefly supported a wrong conclusion
before the error on a later line exposed it.

### `Get-ChildItem -Filter` only supports `*` and `?`

The `-Filter` parameter is passed to the FileSystem provider's native search pattern, which accepts ONLY `*` and `?` wildcards. Character classes like `[0-9]`, `[abc]`, ranges, and POSIX-style brackets are treated **literally** — so `-Filter 'pkg.[0-9]*.nupkg'` looks for a file whose name literally starts with `pkg.[0-9]` and silently returns zero matches.

**Fix**: keep `-Filter` broad (only the `*`/`?` patterns it understands) and do the precise filtering in `Where-Object` against `FileInfo.Name`:

```powershell
# WRONG — -Filter treats [0-9] literally; matches nothing
Get-ChildItem -Path $src -Filter 'pkg.[0-9]*.nupkg'

# RIGHT — broad -Filter + regex Where-Object
Get-ChildItem -Path $src -Filter 'pkg.*.nupkg' |
    Where-Object { $_.Name -match '^pkg\.\d.*\.nupkg$' }
```

Bit `NuGet/TestToolLocal.ps1` on PR #5539 round-4: the bracket-class filter would have made every `dotnet tool install` from the local source fail with "Cannot find linq2db.cli pointer nuget". Caught by Copilot before merge, but the failure was silent — no exception, just an empty match. Use the broad-filter + regex pattern when you need character-class precision.

### `Get-ChildItem "dir/name*" -Recurse -Filter x` finds nothing

With `-Recurse`, a wildcard in the last path segment is not expanded to folders first. Together with `-Filter` the call returns no files and no error, although `x` exists under a matching folder. Without `-Filter` it can walk the whole tree under `dir`. Resolve the folders first:

```powershell
# WRONG — 0 results
Get-ChildItem 'dir/pr6145*' -Recurse -Filter linq2db.dll

# RIGHT — 3 results on the same tree
Get-Item 'dir/pr6145*' | Get-ChildItem -Recurse -Filter linq2db.dll
```

A literal folder and `dir/folder/*` both work. (#6145: the empty result was read as "no copy yet", and a download overwrote the library an earlier round had left there.)

### `%USERPROFILE%` is cmd-only — PowerShell passes it literally

cmd.exe expands `%USERPROFILE%` to the actual profile path; PowerShell does NOT — `--tool-path %USERPROFILE%\tools\x86` invoked from a pwsh prompt passes the literal text `%USERPROFILE%\tools\x86`, and the tool / file system tries to use a directory named `%USERPROFILE%`.

**Fix**: don't put `%USERPROFILE%` in docs/help text that pwsh users will read. Use one of:

- **`$env:USERPROFILE`** (PowerShell-only — interpolates inside double quotes: `"$env:USERPROFILE\tools\x86"`)
- **Shell-neutral absolute path** (`C:\tools\linq2db-x86`) — works in both, cheapest for cross-shell docs
- **Explicit shell label** when both are shown (`PowerShell: "$env:USERPROFILE\..."` / `cmd: "%USERPROFILE%\..."`)

Quote any path that may contain spaces. Bit PR #5539 rounds 2 + 4 (Copilot caught it twice — the side-by-side `--tool-path` install recipe initially used `%USERPROFILE%` without naming the shell).

### Clearing an environment variable: `Remove-Item Env:X`, not an empty assignment

`$env:X = ''` and `[Environment]::SetEnvironmentVariable('X', $null)` leave `X` defined as an empty string in child processes; PowerShell passes `$null` to a `string` parameter as `""`. A test or script that treats "variable present" as a filter (`if (value != null)`) then filters on an empty value and silently skips everything — a run that reports success with every test skipped. Remove the variable with `Remove-Item Env:X -ErrorAction SilentlyContinue`; in a tool command an inline `Remove-Item Env:…` can trip a guard hook, so put the reset in a script file. (2026-11-30: two gate runs skipped every corpus test this way, and the stale output files on disk were read as their result.)

### Capturing a script's log: `*>` into a directory that exists, never `| Select-Object -Last N`

- **`./script.ps1 | Select-Object -Last N` loses everything when the script throws.** `-Last` buffers until the pipeline ends, and a terminating error discards the buffer, so a failure comes back with no reason (`docs/build.ps1` printed only `DocFx build failed`).
- **A redirect into a missing directory fails before the script runs** — `Out-File: Could not find a part of the path`. In a fresh worktree `.build\` does not exist yet, and the tool still reports exit 0.
- **Do:** `& ./script.ps1 *> <existing-dir>\<name>.log`, then `Grep` the log; create the directory first if the tree is fresh. (#6300)
- **Not for a corpus script that prints JSON through `Write-JsonOutput`:** called with `&`, it writes past PowerShell's streams, so `*>` leaves an empty file. Read the tool output, or the background task's output file, instead: [`script-authoring.md`](script-authoring.md). (#6651: `worktree-probe-arms.ps1 … *> file` left 0 bytes.)

## NTFS is case-insensitive — a path "created" in the wrong case is the original

Writing `docs/Foo.md` when `docs/foo.md` exists does not create a second file: NTFS opens the existing one, so the write lands in the original and git may then report a case-only rename. The dangerous follow-up is cleanup — an agent that believes it created a stray duplicate and deletes it deletes the original. Before deleting a path you think you just created, check `git ls-files -- <dir>` (or `Glob`) for a case variant, and take paths from `git ls-files` rather than retyping them. (Reported in an external write-up on running Claude Code natively on Windows, 2026; not yet hit in this repo.)

`docs.yml` builds on `windows-2025`, so a link that differs from its target only by case passes CI and then fails on a case-sensitive file system. Files under `docs/source/` are lowercase; keep new ones lowercase.

## IBM.Data.Db2 on Windows with the UTF-8 code page needs `DB2CODEPAGE=1208`

With "Use Unicode UTF-8 for worldwide language support" enabled (`ACP`/`OEMCP` = 65001 under `HKLM\SYSTEM\CurrentControlSet\Control\Nls\CodePage`), IBM's native client cannot derive its codepage and fails before any network activity. Set `DB2CODEPAGE=1208` in the environment of every process using `IBM.Data.Db2` — the test host (`DB2`, `Informix.DB2`), `linq2db.cli`, the LINQPad driver. `IBM.Data.Informix` (CN `Informix`, port 9088) is unaffected; CN `Informix.DB2` (port 9189) is not — don't conflate them.

Symptom: `DB2Exception: ERROR - no error information available` at `DB2ConnPool.Open`, no `SqlState`, nothing in either `db2diag.log`. Isolate IBM from linq2db with `clidriver\bin\db2cli.exe validate -connstring "…" -connect` — `Failed to alloc env handle` without the variable, `[SUCCESS]` with it. Driver version, `clidriver` placement and the server image are **not** the cause. With connections working, `A codepage conversion problem occurred creating this message` hides the real server error — treat it as unknown and get the real message from CI (Linux).

## .NET Framework: a GAC identity wins over the app-base copy, even under `LoadFile`

When an assembly with the same strong-name identity is in the GAC, a net462 process gets the GAC copy from both `Assembly.Load("<simple name>")` and `Assembly.LoadFile(<path to the app-base copy>)`. A test-side preload cannot force the local copy on a machine that has the vendor installer. Measured with SQL CE: the `Microsoft.SqlServer.Compact` package's `System.Data.SqlServerCe.dll` (4.0.0.0, file 4.0.8876.1) next to the exe, and the MSI's GAC copy (4.0.0.0, file 4.0.8902.1) won both ways. Only a machine without the installer (CI) runs the package copy on net462. On .NET there is no GAC, so `LoadFrom` / `LoadFile` load the file named. (#6726.)

## Iterative-build gotchas

Failure modes that surface when running `dotnet build` (or `/test`, or `/release-verify`) in a session:

**`-c Testing` is project-scoped — a solution build fails with `NU1201`** ([`AGENTS.md`](../AGENTS.md) → *Build*). `Testing` makes `linq2db` latest-TFM-only (`$(LatestTargetFramework)`), while `Tests/Tests.Analyzers` targets `$(LowestSupportedTargetFramework)` (net10.0) because it pins the Roslyn-compatible TFM, so the analyzer tests' reference to `linq2db` has no compatible asset. Point `-c Testing` at the project you're iterating on.

**A different `-p:` on the command line invalidates everything — batch property-dependent verifications into one build.** MSBuild treats command-line global properties as part of the build's identity, so changing one (or adding `-p:RunApiAnalyzersDuringBuild=true`, `-p:GenerateLpxArtifacts=false`, a `VersionOverride`-bearing property) forces a full rebuild of the project *and its `ProjectReference` closure* — no incremental reuse of the previous run. On the LINQPad driver that is 9–27 minutes each time, against 25–41 seconds for a same-properties incremental build. So plan the verification set before starting: decide every property-flavoured question you need answered, then run the smallest number of distinct property combinations, rather than discovering them one at a time. Editing *source* between builds is cheap; changing the property set is not. (Surfaced on #5786: four full rebuilds — plain Release, `RunApiAnalyzersDuringBuild=true`, then two more after code changes — where two would have covered the same ground.)

**`MSB4025: The project file could not be loaded. An XML comment cannot contain '--'`.** XML forbids `--` inside `<!-- … -->`, so a `.csproj` / `.fsproj` / `.props` / `.slnx` comment naming a CLI option (`<!-- generated with --equatable-entities -->`, `--nrt`) breaks the load of that project, before any build starts, and of every build that references it. Write the option name without the dashes (`nrt=true`, `target-language f#`). (#5707: both F# compile-gate `.fsproj` files; #1553, three times, in baseline-gate `.fsproj` comments.)

**`error: Access to the path '<dll>' is denied`** (typically `Microsoft.Build.Tasks.Git.dll` or another transient build dep). Root cause: VBCSCompiler / MSBuild server is holding the file from the previous build.

**Never stop, kill or recycle the build server.** The MSBuild node pool and VBCSCompiler are machine-global — `dotnet build-server shutdown`, or `Stop-Process` / `taskkill` on MSBuild, VBCSCompiler, `csc` or `dotnet` in bulk, kills the servers that *other* sessions', worktrees' and the user's own builds are using, and you cannot see those builds, so you can never establish that it is safe. Recover with the ladder instead: (1) retry — the pool usually recovers on its own; (2) `-p:UseSharedCompilation=false` for that invocation (but see *A build killed for memory* below — there it is `=true`); (3) `-m:2`, then `-m:1`; (4) never start a second `dotnet build` while one is still running, the usual cause. If the ladder is exhausted, stop and report what is blocked. **A `Get-Process` listing showing many `dotnet` PIDs is not evidence of a problem**: lingering MSBuild nodes and VBCSCompiler persist ~15 min after any build and are often other sessions' live work. **State this constraint explicitly in subagent prompts when a build is involved** — `test-runner` and friends have Bash access and have run builds.

**A half-deleted package in the NuGet cache fails restore with `NuGet.targets(…): error : Access to the path '<dll>' is denied`.** A package folder that has lost its `.nupkg.metadata` (typically after a manual cache cleanup) is re-extracted on every restore, and the extraction cannot overwrite a DLL that a shared MSBuild node still has loaded. Retrying fails identically until those nodes idle out, and they are not ours to stop. Restore into a private cache for that invocation, with the intact rest of the main cache as a fallback: `$env:NUGET_PACKAGES='<home>\.nuget\packages-<topic>'` plus `-p:RestoreFallbackFolders=<home>\.nuget\packages`; only the broken package is downloaded again. Anything that reads the cache afterwards (`third-party-notices.ps1 -Action harvest`) needs the same `NUGET_PACKAGES`. (#5942: `microsoft.sourcelink.github/10.0.401`, held by six idle SDK-10 nodes.)

**Never infer build success from an exit code that passed through a pipe.** `dotnet build … | grep …` / `| tail` reports the **pipe's** exit status (0 from `grep`/`tail`), not dotnet's, so a real failure — including `MSB1009: project file does not exist` from a wrong path — is swallowed and reads as success. The same holds for a `run_in_background` build's completion notification: a failed Release build (6 `IDE0306` errors) piped to `tail` reported `exit code 0`. Persist the full output (`dotnet build … > <path>`, then `Read` / `Grep` the file), or grep for **both** `Build succeeded` *and* the absence of `: error` / `MSB[0-9]`. Verify the project path resolves before trusting anything: a `dotnet build ".../Tests.Linq.csproj" | tail` returned exit 0 and was reported as "compiles clean" when the real path is `Tests/Linq/Tests.csproj` and the build had failed `MSB1009`.

**A `Build succeeded` can still leave a stale assembly — five routes, five different tells.** The run then measures the *previous* code, which reads as "the fix doesn't work" or "my new test resolves nothing" (`Zero tests ran`, exit 8).
- *Source edited while a build is in flight:* the build writes the DLL after the edit lands, so the source is now older than its output and every later build skips the project. Tell: source `LastWriteTime` earlier than the DLL's. Fix: touch the source (`(Get-Item $f).LastWriteTime = Get-Date`) and rebuild.
- *Files restored from a saved copy:* `Copy-Item` keeps the copy's old `LastWriteTime`, so files put back after building another version are older than that build's output and the next build skips them. Tell: a 2–3 second "success" and the old member names still in a test listing. Fix: touch the restored files, as above. (#6463: an EF base/after listing swap.)
- *Build killed (host memory):* the project is skipped even though its source is newer — the timestamp tell reads clean. Tell: the next build log never mentions the project. Fix: `dotnet build <project> --no-incremental`, then rebuild its dependents.
- *Build failed, run chained with `;`:* `;` doesn't gate, so the run executes the last good binary. Tell: a wide filter reports `total: 1` (just `CreateData.CreateDatabase`). Fix: echo the build verdict into the same output before the run.
- *Success in implausibly little time:* a one-file change to `Tests/Linq` costs tens of seconds; a 5-second "success" compiled nothing. Re-run on a build you watched take a plausible time, with the original filter.

**Settle it directly when the edit adds a named member:** `[bool](Select-String -Path <dll> -Pattern <NewMemberName> -SimpleMatch -Quiet)` — metadata keeps member names as plain strings. A killed build during an A/B probe invalidates every arm measured after it: re-run the arms. (#5750, #5704, #5942, #5959)

**The lock holder is a testhost, not the build server.** When the `Access denied` / `MSB3021` copy failure names `The file is locked by: "linq2db.Tests (<pid>)"`, the holder is an orphaned MTP testhost left over from a cancelled `dotnet test` run, not the build server. Confirm with `Get-Process -Id <pid>`, then `Stop-Process -Id <pid> -Force`, then re-run. The error message names the holding process and PID — that's the discriminator from the build-server case above.

**A run that *appears* hung** (lock, CPU starvation or recursion) → [`testing.md`](testing.md) *Is this run hung?*
**`error MSB3021/MSB3027: There is not enough space on the disk`** during the post-compile copy step. Root cause: `.build/bin/` accumulates ~9 GB per Release build of `linq2db.slnx` and is not pruned between iterations. When iterating against a near-full C: drive (especially with a worktree, which adds a second `.build/bin/`), clean before re-running:

```
Remove-Item -Recurse -Force <repo-root>/.build/bin <repo-root>/.build/obj
```

Don't try to outwait a transient disk-space failure or ignore it as "the build mostly succeeded" — compilation may have passed but the dll-copy step's failure leaves the test project unrunnable until the disk has headroom.

**`MSBUILD : error MSB4166: Child node "<n>" exited prematurely` — three causes, told apart by timing.** An MSBuild child node dies and aborts the build; inside `dotnet test` (which builds before running) that truncates the run mid-suite. Distinct from the clean `MSB3021/MSB3027` above. One that comes with low-memory signals also falls under *A build killed for memory* below — skip the ladder's `=false` step.

| Cause | Tell | Fix |
|---|---|---|
| Disk / memory pressure on the build inside a long `dotnet test` run | Dies part-way through the suite — a full YDB run truncated at ~3.3 k of ~7.9 k tests, twice | Build the test project alone, then `dotnet test … --no-build`: no child nodes, no re-lock of the just-built DLL, faster. The truncating suite then completed (7904 tests). |
| Orphaned `dotnet` / `testhost` processes piling up over back-to-back `dotnet test` cycles on a worktree, until a build exceeds the invocation timeout and its SIGTERM surfaces as `MSB4166` | Earlier runs in the session built in normal time (~3 min); only later ones slow down (PR #5555: the 7th consecutive run timed out) | Build once, iterate with `--no-build` (or the built test executable); when a build is needed, take the ladder (`-m:2`, `-m:1`). Never clear the pileup by killing processes — you cannot tell your orphans from other sessions' live work. |
| Two `run_in_background` build / `dotnet test` tasks you started in the same turn, contending for memory | No progressive slowdown: the *first* concurrent pair fails, early rather than mid-suite, often with no output (#5737; the same build succeeded alone, single-threaded) | Serialize the tasks and add `-m:1` to the `dotnet build` (**not** to `dotnet test` — see [`testing.md`](testing.md) → MSBuild switches are forwarded to the test platform). `BelowNormal` priority keeps the box usable but does not prevent the crash. |

**`MSBUILD : error MSB4223: A node of the required type OutOfProc could not be created` — retry once, then build serially.** It fails at once, before any project builds, so the log holds that one line. One plain retry worked on #6617; on #5956 it failed the same way twice, and `worktree-test.ps1 -SerialBuild` (`-m:1 -p:UseSharedCompilation=false`, an in-proc build) succeeded first time. Never touch the node pool. (#5956 round 3, a probe build in a warm worktree.)

**`error MSB4242: SDK Resolver Failure: "…because the worker node was shut down"` — a plain retry is enough.** Like `MSB4223`, it fails before anything compiles, so the log holds one error line. Unlike `MSB4223`, rerunning the same `dotnet build` succeeded first time (2026-11-20, a cold `Tests/Linq` build in a fresh worktree). If the retry fails the same way, continue up the ladder. Never touch the node pool. It can also hit after a build succeeded: `worktree-probe-arms.ps1` reported an arm `buildFailed` whose `-run-build.log` ends in `Build succeeded`, while its run log shows `MSBuild server unavailable … Falling back to an in-process build` and then `MSB4242` for four projects. A rerun of that arm through `worktree-test.ps1 -SerialBuild` passed. A Release build that died the same way in the same job passed with `-m:1`. (#6584, 2026-12-20)

**A build killed for *memory* inverts the `UseSharedCompilation` advice — reach for `=true`, not `=false`.** Every other rule in this doc and in the `MSB4166` / `CS8032` recovery ladder points at `-p:UseSharedCompilation=false`, because there the enemy is a stale or report-swallowing VBCSCompiler. Under memory pressure that is exactly backwards: `=false` makes MSBuild spawn a **fresh `csc.exe`** which must page in its own multi-GB working set, while the resident VBCSCompiler already has one. On a starved box the fresh process is what gets killed. Discriminator from the other cases: the harness/OS reports *low memory* — this can also surface as an `MSB4166` child-node death (see the `MSB4166` table above), and an `MSB4166` that comes with low-memory signals belongs here, so skip the ladder's `=false` step and go straight to `-m:1` with `=true` — rather than a stale-compiler `CS8032` or `Access denied`, and the kill lands at the **largest** compilation in the graph — for this repo, `Tests/Linq` itself. Fix: `-p:UseSharedCompilation=true`, plus `--no-restore` when the tree has already restored. (Surfaced reviewing #5833 on a box down to 1.7 GB free: roughly fifteen consecutive kills under `-SerialBuild` — which hardcodes `=false` — then success on the first attempt with `=true`.)

**Before treating repeated kills as a futile loop, read the build log — MSBuild is incremental, so they may be *converging*.** A kill leaves every project it already finished built and cached, so successive attempts get further. The tell is a build log whose tail advances between attempts. In the #5833 case the log reached 17 of 18 projects and died only on the last one every time, which is what identified `Tests/Linq`'s own compilation as the memory hog and pointed at the fix above. A retry loop that never advances is a different problem; one that advances is worth continuing.

**A docfx build-only pass is not reliably "minutes" on a loaded box, and can die with `InvalidPreprocessorException: Error running GetOptions function inside template preprocessor: The operation has timed out`.** At `BelowNormal` alongside other builds one mutation-plus-restore pair of passes outran the 10-minute foreground limit, and the second pass hit that timeout with exit `-1`, leaving the previous pass's `_site` in place. Run it in the background and read the exit code before reading the site; a rerun cleared it, and it says nothing about the content. After a full `docs/build.ps1` dies this way, rerun only the build-only pass, at Normal priority: the API metadata is already generated. (Surfaced on #6265; #6488: a BelowNormal full build ran 5 hours before the timeout, the Normal build-only pass took 4.5 minutes.)

## TFM API availability (net47 / netstandard2.0)

The `Testing` configuration builds **only the latest TFM** (`$(LatestTargetFramework)`, net11.0 at the time of writing), so a local `dotnet build -c Testing` (and any single-TFM fast iteration) will **not** catch APIs missing on the older TFMs in `<TargetFrameworks>` (`net47`, `netstandard2.0`). Before pushing source that calls a BCL API / extension method newer than .NET Standard 2.0 (e.g. `Enumerable.ToHashSet`, span overloads, `string.Contains(char)`), build one portable TFM locally first:

```
dotnet build Source/LinqToDB/LinqToDB.csproj -c Release -f netstandard2.0
```

CI's `build` check builds every TFM and otherwise fails with `CS1061 … are you missing a using directive` on the `net47`/`netstandard2.0` leg (`Build Examples (verify)`), costing a full red CI cycle.

**Reading what a polyfill actually compiles to, without a build.** `Meziantou.Polyfill` is a source generator and the repo sets neither `EmitCompilerGeneratedFiles` nor `CompilerGeneratedFilesOutputPath`, so the emitted `.cs` is nowhere on disk. The templates are not manifest resources either — they are static `string` properties on a generated `…__PolyfillContents` type inside `~/.nuget/packages/meziantou.polyfill/<ver>/analyzers/dotnet/cs/Meziantou.Polyfill.dll`, so reflection over that assembly (`Assembly.LoadFrom` → find the type → read `Source_T_System_Threading_Lock` etc.) returns the verbatim source. Use this when a semantic question about a polyfilled type must be settled rather than assumed.

**But never use `Assembly.LoadFrom` to ask *which version* has an API — it answers about whatever is already loaded.** Loader identity is by assembly name, so when the process has any version of that assembly loaded, `LoadFrom(<path to another version>)` silently returns the **loaded** one and reflection then describes the wrong version, confidently and with no error. This bites hardest on `Microsoft.CodeAnalysis.*`, where the whole question is usually "does the version we pin expose type X" and PowerShell has often loaded a newer Roslyn already. Load the bytes instead, which bypasses identity resolution:

```powershell
$asm = [System.Reflection.Assembly]::Load([System.IO.File]::ReadAllBytes($dll))
$asm.GetType('Microsoft.CodeAnalysis.Operations.ICollectionExpressionOperation')
```

Note `Assembly.GetType(string)` returns non-public types too, so check `.IsPublic` when the question is whether *consumers* can use it. And the general form of the lesson: **when the compiler has already answered, believe it over a reflection probe.** (Surfaced on #5873: a `LoadFrom` probe reported `ICollectionExpressionOperation` present in Roslyn 4.8 — it arrives in 4.12 — and that wrong answer was used to contradict a reviewer's correct objection, one turn after a real build had already said `CS0246`. The byte-load reproduces the truth in one call: absent at 4.8.0, public at 4.12.0, and `OperationKind` maxes at 126 vs `CollectionExpression = 127`.)

One settled answer worth not re-deriving: **the `T:System.Threading.Lock` polyfill is `Monitor`-backed and therefore re-entrant**, like the real .NET 9+ type — `private readonly object _lockObject = new();` with `Enter() => Monitor.Enter(_lockObject)`. So recursive acquisition on `net47`/`netstandard2.0` is safe. Caveat: `lock (x)` and `x.EnterScope()` take *different* monitors in the polyfill (the instance vs the inner field), so they are not mutually exclusive — don't mix the two forms on one `Lock` instance.

When the API is genuinely missing on an older TFM, **prefer enabling the matching `Meziantou.Polyfill` entry** in the `<Polyfill>` opt-in list in `Directory.Build.props` over reworking the call — keep the idiomatic BCL form. The polyfill is TFM-conditional (newer TFMs use the real method), and the supported-polyfill ID list is linked in the props header. Reworking the call (`new HashSet<T>(seq, cmp)` instead of `seq.ToHashSet(cmp)`, etc.) is the fallback when no polyfill exists.

**A polyfilled overload escapes `BannedSymbols.txt` on the old TFMs.** On `net47`/`netstandard2.0` the call binds to the generated `PolyfillExtensions` extension, not to the `M:System.<Type>.<Member>` the ban names, and RS0030 does not report inside the generated polyfill bodies either. The ban is therefore enforced only by the net8+ legs of the Release build: multi-targeted code is still caught there, a project that targets only old TFMs (`Remote.Wcf`, EF3) is not. A polyfill can also differ semantically from the API it stands in for — the `GetMethod(string, int, BindingFlags, …)` polyfill matches parameter types exactly, the native net8+ method goes through the coercing default binder. (#4314: banning the `Type[]` reflection-lookup overloads gave 58 RS0030 sites on net10.0 and 51 on net462 — the gap is exactly the polyfill-bound and `#if NET8_0_OR_GREATER` calls.)

**Check that a construct is actually unavailable before you downgrade it for an older TFM.** `System.Index` / `Range` (`[^1]`, `[1..]`) compile on every `Source/` TFM. `Source/LinqToDB` uses `[^1]` throughout. The "avoid `[^1]`" line in [`authoring-analyzers.md`](authoring-analyzers.md) is scoped to the analyzer projects, which have a minimal polyfill list. So before replacing idiomatic syntax "for netstandard2.0", grep the target project for an existing use. One hit settles it. (#5978: `results[^1]` was rewritten to an explicit index on an unchecked assumption and had to be reverted.)

## Analyzers are Release-only — build Release before push when a change can trip one

Roslyn analyzers, banned-API checks, and Meziantou (`MA*`) rules run **only in Release** (`Testing`/`Debug` fast-iteration skips them). CI runs them in its Release solution build only — Azure `build` (`with_analyzers: true`) and the GitHub `Build and pack` job, since [#5883](https://github.com/linq2db/linq2db/issues/5883) — so a violation fails the PR's required `build` check, a 20–40 minute round-trip after the push. Before pushing a change that can plausibly trip an analyzer — new/changed public API, `Equals`/`GetHashCode`, nullable annotations (`[NotNullWhen]` etc.), banned-API-adjacent calls — do one local Release build first:

```
dotnet build Source/LinqToDB/LinqToDB.csproj -c Release -f net10.0
```

(net10.0 alone surfaces most diagnostics, but not all — `NUnit4001` fired only on net462 in 6.5.1, where `MidpointRounding` has two members.) A test-only change needs the same check against `Tests/Linq/Tests.csproj`. Pick the `-f` that compiles the edit: code under `#if NET11_0_OR_GREATER` (or another TFM gate) needs that TFM's Release build — a net10.0 build skips it and passes vacuously. (#6316) Build the other side of the gate too: a field or helper outside the `#if` whose only user is inside it is unused there. (#6185: a field used only by a test under `#if !NETFRAMEWORK` passed the net10.0 build and failed CI with CA1823 on .NET Framework.)

**`LINQ2DB0011` counts every read of a guarded property, `.Count` included.** `Source/CodeGenerators/CutEdgeFollowerAnalyzer.cs` compares the reads of a cut edge (e.g. `SelectQuery.SetOperators`) in a member with its `[CutEdgeFollower(ExpectedReads = …)]`, Release only. A line added beside such a list — a budget charge `ChargeColumnScan(q.SetOperators.Count …)`, a guard — raises the count: update `ExpectedReads` in the same edit, or the Release build fails while Debug passes.

**A clean Release build of `linq2db.slnx` says nothing about `Tests.FpuJit`, `Tests.SingleFile` or `Tests.Playground`.** The solution excludes all three from its Release configuration (`<Build Solution="Release|*" Project="false" />`), so analyzer findings in them show up only in a build of the project itself — CI's FPU-sweep job and the single-file `publish -c Release`. Build the project directly when a change touches one. (#6130: the analyzer inventory needed a separate FpuJit build.)

**A failing project hides the analyzer findings of every project that depends on it.** MSBuild does not compile a project whose reference failed, so a "clean except one error" Release build has not analyzed what sits behind it — on #6321 `Tests.T4` (behind `Tests/Linq`) carried an MA0206 site that only CI reported. After an analyzer bump, take the census in one pass instead: copy `.editorconfig` aside, lower that analyzer's `severity = error` lines to `warning`, build `linq2db.slnx -c Release -p:TreatWarningsAsErrors=false`, restore the file. The build was clean before the bump, so every warning of that analyzer is a new finding, with its exact file:line.

**In a long or queued verification job, build the edited projects in Release first and stop on an error.** The test run uses `Testing`, which reports no analyzer error, so a violation at the end of the job throws away everything before it. Build every edited project, the tests included: `Source/LinqToDB` passing says nothing about a new test. (2026-12-20: one round lost two queued runs, one to `MA0031` on `Count(…) > 1` in the library, the next to `CA2251` on `string.Compare(…) != 0` in a new test. Where the test needs that form, suppress the rule on those lines.)

**Untracked scratch probes fail the pre-push Release build of `Tests/Linq`.** A probe fixture left under `Tests/Linq/` (never committed, so CI never sees it) compiles into the local Release build, and its analyzer findings are errors there — `IDE0200` on a probe's lambda failed it on #5959 while every tracked file was clean. Move the probes out of the project (e.g. into the worktree's `.build/.agents/`) for the Release build and back afterwards, rather than fixing scratch code or reading the red as the branch's.

**PublicAPI RS0016/RS0017 are a *separate* opt-in the Release build above does NOT run.** The `Microsoft.CodeAnalysis.PublicApiAnalyzers` diagnostics — RS0016 (public symbol missing from `PublicAPI.Unshipped.txt`) and RS0017 (entry in the declared API but not in code) — are gated behind `RunApiAnalyzersDuringBuild`, which defaults to **`false`** in `Source/Directory.Build.props`. A plain `dotnet build -c Release` reports **0 errors even when new public members are unregistered**. To surface them locally after adding/removing/renaming public surface, add the flag:

```
dotnet build Source/LinqToDB/LinqToDB.csproj -c Release -f net10.0 -p:RunApiAnalyzersDuringBuild=true
```

Each RS0016 message quotes the exact line to paste into `PublicAPI.Unshipped.txt` (verbatim, incl. the `static ` / `params ` prefixes). Normal PR CI (`build.yml`) runs with the flag **off**; only the `default.yml` build of a PR into `release` turns it on — so missing entries slip through fast iteration and a plain Release build, then fail the release PR's build. (Distinct from `CompatibilitySuppressions.xml` / ApiCompat, handled by `/api-baselines`.)

**A per-TFM `PublicAPI/<tfm>/` folder must equal `$(TargetFramework)` exactly.** The projects add `PublicAPI/$(TargetFramework)/PublicAPI.*.txt` as `AdditionalFiles`, so a folder named `net8.0-windows` is never read for `net8.0-windows7.0`, and entries placed there are silently invisible. `protected` members of a **sealed** public class are not API surface and need no entry. (#5786: the LINQPad driver's `PublicAPI/net8.0-windows/` folder had been ignored for as long as it existed; renaming it made it live.)

**Verifying your own intentional breaking change: grep the API-analyzer build for your symbols, not its error count.** Capture `dotnet build … -c Release -p:RunApiAnalyzersDuringBuild=true > <log> 2>&1` and `Grep` the log for the changed type and member names only — zero hits means the new rows and the `*REMOVED*<old-signature>` rows (copied verbatim from `PublicAPI.Shipped.txt`, which stays untouched) are right, because the global count is dominated by pre-existing intra-release drift. Then regenerate suppressions through `/api-baselines` (pack with `-p:RunAnalyzersDuringBuild=false`): expect one `CP0002` per TFM for a removed member, plus a `CP0006` per TFM for a changed or added interface member — and retarget the milestone to the major release first. (#5677: 761 pre-existing RS0017 drowned the change's own signal.)

## XML doc comments are validated in Release only — including in `Tests/`

Documentation generation is on for Release alone, and it is **not** scoped to the shipping projects (`Directory.Build.props`):

```
<GenerateDocumentationFile Condition="'$(Configuration)' == 'Release'">true</GenerateDocumentationFile>
```

The line's own comment says it is "also required for xml-doc validation". So every doc-comment diagnostic — `CS1574` (unresolvable `cref`), `CS1573` (missing `<param>`), `CS1591` — is invisible to `-c Testing` and to `/test`, and a hard error on CI's Release leg under `TreatWarningsAsErrors`. Two consequences:

- **A cref resolves only against the file's own `using` scope.** A cref naming a type the file doesn't import fails exactly like a cref to a *deleted* type — same `CS1574`, opposite cause (the deletion direction is covered in [`pr-and-push.md`](pr-and-push.md) → *Before deleting a type, member or packaging concept…*). It is easiest to write in a **test** file, which imports `LinqToDB` \ `LinqToDB.Mapping` but rarely `LinqToDB.Linq.Translation` \ `LinqToDB.Internal.*`. **Fully qualify the cref** rather than adding a `using` whose only consumer is a doc comment.
- **The pre-push Release build must target the project you edited.** The `Source/LinqToDB/LinqToDB.csproj` command in the section above structurally cannot see a doc comment under `Tests/`. For a doc-comment change in the test suite:

```
dotnet build Tests/Linq/Tests.csproj -c Release -f net10.0 -p:RunApiAnalyzersDuringBuild=false
```

That matches what PR CI passes — analyzers on, API analyzers off — so the same build also catches the analyzer findings that leg would fail on.

(#5750: a `<see cref="TranslationProviderFlags.CanLowerIntervalShift"/>` added to `IntervalTranslationTests.Arithmetic.cs`, a file with no `using LinqToDB.Linq.Translation;`, passed a full green `test-all` and failed the `build` check with `CS1574` on all four TFMs.)

## Swapping in an old version of one file

To run a test against an older version of a single file (a red check against `master`'s copy), use `git restore --source=<rev> -- <path>`, then `git restore -- <path>` to put the current version back. Don't pipe `git show <rev>:<path>` into `Set-Content`: PowerShell receives the output as an array of lines, and `-NoNewline` joins them into one line, so the file no longer compiles (a red run that fails with `CS1513` at column 6000 of line 1 is this). A `>` redirect re-encodes the file instead.

## Bisecting across SDK upgrades

When checking out historic commits to bisect a regression or to confirm "after which PR did the test start passing", the historic code may compile cleanly on the SDK it was written against but trip newer compiler warnings on the current SDK. Combined with `TreatWarningsAsErrors=true` (the default in `Directory.Build.props`), these warnings become build-blocking errors and the test never runs.

Observed in this repo with `CS9336: The pattern is redundant` when bisecting commits older than .NET SDK 10 — the warning was introduced in a later compiler version and didn't exist when the code was written.

Pass both flags to escape:

```
dotnet test --project ... -p:TreatWarningsAsErrors=false -p:NoWarn=CS9336
```

`TreatWarningsAsErrors=false` is the broad escape; `NoWarn=<id>` silences the specific code so the rest of the warning-as-error policy still surfaces real new issues during the bisect. Add additional IDs as needed when later iterations of the bisect hit different historic-code warnings.

Don't disable the policy in `Directory.Build.props` (it would commit to the bisect worktree and pollute future builds) — pass the flags on the `dotnet test`/`build` command line only.
