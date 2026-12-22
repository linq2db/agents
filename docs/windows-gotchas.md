# Windows gotchas — Claude Code tool specifics

Claude-Code-tool-specific Windows gotchas. The tool-neutral git / gh / docker / dotnet / PowerShell gotchas any agent or contributor hits on Windows live in [`windows-dev-gotchas.md`](windows-dev-gotchas.md); this overlay covers the two that are specific to Claude Code's harness — the `Glob` tool and the Bash-permission allowlist.

## `Glob` may return empty for documented paths on Windows

The Claude Code `Glob` tool can return "No files found" for paths the file system actually contains. Symptom: an agent that globbed for a `.claude/scripts/<name>.ps1` named in `agent-rules.md` got an empty result and reimplemented the script's job with raw `gh pr comment --body-file` instead of using the existing helper. The script existed on disk; Glob just didn't find it.

**A large share of those misses had a single cause, now removed: `Glob` does not traverse a symlink used as a *path component*.** Measured 2026-07-31, while `.claude` was still a symlink to `.agents/`: `Glob(".claude/skills/*/SKILL.md")` → 0 files, `Glob(".agents/skills/*/SKILL.md")` → 35, and passing the symlink as the `path` *root* (rather than inside the pattern) worked. `Read` and `Grep` resolved the link either way, which is why the failures looked arbitrary. The corpus is now a real directory at `.claude/`, so documented `.claude/...` patterns glob normally — this is also *why* corpus paths are spelled `.claude/` everywhere rather than behind a compatibility symlink. Don't reintroduce one.

When CLAUDE.md / a SKILL / `agent-rules.md` mentions a specific script or doc path:

1. **`Read` the documented path directly first.** If the file exists, use it.
2. **If `Read` errors with "file not found"**, then trust the Glob result and proceed without it.
3. **Don't reimplement a documented-but-Glob-missing helper.** The reimplementation usually misses guardrails the original encodes (verification, encoding-safety, body-file discipline). Surfaced 2026-05-10: `.claude/scripts/azp-run.ps1` was reimplemented manually after Glob missed it.

Glob is fine for discovery patterns (`Source/**/*.cs`) in the primary clone; the trap is when the documentation has already named a specific path and Glob "doesn't find" it — or when globbing inside a worktree (next).

**Worktree paths are a second Glob blind spot — even for discovery patterns.** `Glob` with a `path` argument pointing at a linked `git worktree` (e.g. `path: "C:\GitHub\<clone>.<slug>"`) can return "No files found" for files that exist there — including plain discovery patterns like `Source/**/*.xml`, not just documentation-named single paths. Confirmed on #5687: `Glob("Source/**/CompatibilitySuppressions.xml", path=<worktree>)` returned empty while the same pattern in the primary clone found both files, and a direct `Read` of the worktree file succeeded. When globbing inside a worktree comes back empty, `Read` a known path (or run the glob in the primary clone and map the relative path across) before concluding the files are absent. The narrowest observed form is a `path` set to a worktree's **`.claude/` root**. In a desktop-app worktree on #5943, `Glob("plans/<key>/*", path=<worktree>/.claude)` and `Glob("docs/review-posting.md", path=<worktree>/.claude)` returned nothing. The same files were found with `path` at a subdirectory (`<worktree>/.claude/docs`), and from the worktree root as `.claude/plans/<key>/*`.

**A pattern whose first segment contains a dot is a third blind spot.** `Glob("PostgreSQL.16/**/*.other", path=<dir>)` and `Glob("SqlServer.2022.MS/**/*.sql", path=<dir>)` both returned "No files found" for files that existed, while `**/*TestTypesInsertByMerge*` under the same `path` found them — baselines trees are named after dotted provider names, so this bites every per-provider sweep. Lead the pattern with `**/`, or count with `Get-ChildItem -Recurse`, before treating an empty result as absence. (#6061 stage-3 measurement.)

**A gitignored directory is a fourth blind spot, even passed as the explicit `path`.** `Glob("pr5943/_base/**/YdbMappingSchema.cs", path=<worktree>/.build/.agents)` returned "No files found" for a file the diff cache had just written (#5943). `.build/` is in the root `.gitignore`, so every scratch file, diff cache and context JSON under `.build/.agents/` is invisible to `Glob`. Build its path from what wrote it (a `nameStatus` entry, a script's `outFile`), `Read` it directly, or list the directory with `Get-ChildItem` (or `Get-ChildItem … | Select-Object Name, LastWriteTime` when you need timestamps). **`Grep` shares this blind spot for a directory `path`, but not for a file `path`.** `Grep(path=<worktree>/.build/.agents)` returned "No matches" for a pattern that matched when the same log file was passed as `path` (#6220). Point `Grep` at the file.

## `Grep` context lines can mangle a leading `//`

`Grep` with `-A` / `-B` / `-C` can render a C# line comment's leading slashes as a stray backslash: a source line reading `\t\t// TODO: Remove in v7` came back in the context block as `\t\t\ TODO: Remove in v7`. That reads as a syntax error in a file that compiles, so the natural reaction is to chase a defect that isn't there.

The tell is that the mangled line is in **context** output (`-A`/`-B`/`-C`), not on a matched line, and that the project builds. `Read` the line before treating it as broken — the file content is correct and only the context rendering dropped a character. (Surfaced 2026-08-26 in `LinqExtensions.Update.cs`, one wasted `Read` to disprove.)

## A `$` anchor matches nothing on a CRLF file — and the miss looks like absence

Most tracked sources here are CRLF, and every CI log downloaded from Azure or GitHub Actions is too. `$` sits before the `\n`, so the `\r` is *inside* the match region and any pattern ending in a literal-plus-`$` fails:

```
Grep 'Person t1$'     -> No matches found
Grep '\tPerson t1'    -> 1 match, same file
```

That is the dangerous shape: an empty result indistinguishable from the string genuinely not being there, the same trap `agent-rules.md` records for `git ls-tree` pathspecs and for searching a stale checkout. On #5882 it briefly read as "no other query in this leg selects from Person", which would have changed the diagnosis.

Drop the anchor, or anchor on something that isn't the line end. The same applies to .NET regex in a `.claude/scripts/` helper reading a CRLF file with `(?m)`: `^(?<lead>…)(?<tail>,?)$` found **zero** matches until the tail became `(?=\r?$)`. Use `\r?$` whenever the pattern must anchor.

## `Grep`'s `glob` is anchored at the session's working directory, not at `path` — and the miss looks like absence

A `glob` that contains a `/` is matched against paths relative to the **session's working directory**, not relative to the `path` argument. So `path: .claude` with `glob: agents/*.md` — or `{skills,agents}/**/*.md` — looks under `<cwd>/agents/`, finds nothing, and returns *"No files found"*: the same answer as a genuine absence.

```
path: .claude   glob: {skills,agents}/**/*.md           -> No files found
path: .claude   glob: .claude/{skills,agents}/**/*.md   -> 2 files
path: .claude   glob: **/{skills,agents}/**/*.md        -> 2 files
```

Write the glob relative to the cwd, prefix it with `**/`, or drop the directory part and narrow with `path` alone. A glob with no `/` (`*.md`, `{a,b}.ps1`) matches file names at any depth and is unaffected. (Surfaced 2026-09-30: three false negatives in one session, one of which hid two skills that still restated a rule being changed.)

## `Write` over an existing file writes LF line endings

The `Write` tool writes `\n` endings whatever the file had. Rewriting a CRLF source with it turns every line into a change. Git reports it only as a `LF will be replaced by CRLF` warning, and the diff reads as a whole-file rewrite. Prefer `Edit` for an existing file. After a `Write` over one, convert the endings back to CRLF (`$t -replace "(?<!`r)`n", "`r`n"`, written with the file's original BOM state). (#6037: `CSharpCompiler.cs`.)

Git Bash `sed -i` does the same: it writes LF, so a one-line substitution in a CRLF file turns into a whole-file change with the same warning. Edit such a file with `Edit`, or replace its bytes in a script that keeps the endings. (#6110: `Methods.cs`.)

## An `Edit` that fails "string not found" on a line you just read: re-anchor

`Read` prefixes every line with a number and a tab, so the leading whitespace you see is not the file's, and counting tabs off that display is a coin flip in a tab-indented codebase. The tell is that the failure is *only* about whitespace — the code text is verbatim correct. Trim `old_string` to start at the first non-whitespace character and let the match float; uniqueness almost always survives it. (#5877)

## `git grep -E` has no `\s` — and the miss looks like absence

`git grep -E` uses POSIX ERE, where `\s` is not whitespace, so a pattern such as `[\[,]\s*Name\s*\(` matches nothing and an existence sweep reports "none left" while a hit is sitting in the tree. Use the `Grep` tool (ripgrep, Perl-style classes) for working-tree sweeps, or write `[[:space:]]`; keep `git grep` for searches against a ref. (#6463, 2026-11-26: a leftover `[Issue5351YonConverter(...)]` survived such a sweep and broke the build.)

## `'x.cmd' is not recognized` from the PowerShell tool: current-directory lookup is off

The tool's shell sets `NoDefaultCurrentDirectoryInExePath=1`, so `cmd` does not run a bare script name from the current directory — not after `cd /d`, not with `/d` (AutoRun off), not through `Start-Process -WorkingDirectory`. A `.\` prefix fixes only the top-level call; a `Data/Setup Scripts/*.cmd` then fails at its own `call wait-err`. Clear the variable in the same call:

```powershell
$env:NoDefaultCurrentDirectoryInExePath = $null; cmd /d /c "cd /d ""<Setup Scripts dir>"" && ydb.cmd"
```

(#6686, 2026-12-16: three failed launches of `ydb.cmd`.)

## Permission-friendly Bash patterns

Patterns that triggered prompts in real sessions and the equivalents that don't. The summary in [`agent-rules.md`](agent-rules.md) → *Bash command rules* names the most-hit ones; this is the full table.

| Avoid | Prefer | Why |
|---|---|---|
| `gh api ... > .build/.agents/foo.json` | `gh api ... --jq '...'` for extraction, or let raw output persist + `Read` | `>` redirect creates a novel command string, misses `Bash(gh api *)`. |
| `pwsh -NoProfile -Command "..."` for "just read one field" | `Grep` / `Read` directly | Inline pwsh is never allowlisted safely. |
| `pwsh -NoProfile -NonInteractive -File .claude/scripts/<name>.ps1` | `pwsh -NoProfile -File .claude/scripts/<name>.ps1` | Every script's allowlist is `pwsh -NoProfile -File .claude/scripts/<name>.ps1 *` (exact prefix + space-asterisk). Inserting `-NonInteractive` between `-NoProfile` and `-File` breaks the prefix match and triggers a prompt. Stdin-fed scripts can't prompt anyway. |
| `ls -la ../linq2db.baselines` to "check if clone exists" | `git -C ../linq2db.baselines fetch origin` (errors loudly if missing) | `ls` on documented sibling paths always prompts. |
| `mkdir -p .build/.agents/pr<n>` before a script that takes `writeDir` | Just call the script — it creates the dir itself | Helper scripts under `.claude/scripts/` create their `writeDir` internally. |
| `git fetch refs/pull/<n>/head:...` or `git fetch origin master` after `pr-context.ps1` | Skip — `pr-context.ps1` already bundles both fetches | `pr-context.ps1` sets `fetchHead: true` and refreshes the base ref in one fetch. |
| `git rev-parse origin/pr/<n>` to find the PR head SHA | Read `headSha` from the `pr-context.ps1` output | `headSha` is populated authoritatively from `git rev-parse` inside the script. |
| Scratch scripts at `/tmp/x.ps1` / `~/script.ps1` | Always under `.build/.agents/*.ps1` (allowlisted, gitignored) | Only `.build/.agents/` is whitelisted for scratch invocations. |
| `rm "$T/$B/file.cs"` | A literal path, or `"${T:?}/${B:?}/file.cs"` | Claude Code's own safety check refuses an `rm` whose target is built from variables that could be empty, and no allowlist entry lets it through. (#6110) |
| `gh api ... -f body=@<file>` to PATCH a comment body from a markdown file | Build JSON via pwsh `@{body=Get-Content -Raw <md>} \| ConvertTo-Json -Compress \| Set-Content <json>` then `gh api --method PATCH ... --input <json>`. **For POST replies on review threads (`/pulls/<n>/comments/<id>/replies`) whose body is just `{body: "..."}`, the simpler `gh api ... -F body=@<file>` (capital `F`) form works — gh's `-F` flag interprets `@<file>` as "read file contents", unlike lowercase `-f` which treats `@<file>` as a literal string.** | `-f`'s `@<file>` form is **not** interpreted — it stores the literal string `@<file>` as the body. Same trap as `gh … --body @-` (banned in [`windows-dev-gotchas.md`](windows-dev-gotchas.md)). The `@<file>` shorthand only works on a few specific gh flags (`--body-file`, etc.); for REST PATCH bodies use `--input` with a JSON wrapper file. The capital-`F` form (`-F body=@<file>`) does interpret `@<file>` per gh CLI's documented field-coercion behavior — see `cli.github.com/manual/gh_api` (Type Coercion). |
| `echo '<json>' \| pwsh -File .claude/scripts/<name>.ps1` or `pwsh -File .claude/scripts/<name>.ps1 <<'EOF' ... EOF` to feed a script | Use the script's named-params or `-ManifestFile` form: `pwsh -File .claude/scripts/<name>.ps1 -Pr 5503` (scalar inputs) or `pwsh -File .claude/scripts/<name>.ps1 -ManifestFile <json>` (structured inputs). Write the JSON to `.build/.agents/<script>-<id>.json` first if needed | Stdin pipes / heredocs from Bash create novel command strings that miss the `Bash(pwsh -NoProfile -File <path> *)` allowlist match. Named parameters and `-ManifestFile <path>` keep the invocation a single allowlisted token sequence. Stdin-only invocations from the PowerShell tool (no bash layer) also hang because `[Console]::In.ReadToEnd()` blocks waiting for EOF that never arrives. See [`script-authoring.md`](script-authoring.md) → **Contract** → *Input shape*. |
| `powershell.exe -ExecutionPolicy Bypass -File <script>` | `powershell.exe -NoProfile -File <script>` (script under `.build/.agents/`) | The auto-mode classifier denies `-ExecutionPolicy Bypass` as "Security Weaken"; a locally-created (not downloaded) `.build/.agents/*.ps1` runs under the default policy without it. |
| `Remove-Item -Recurse -Force <a>, <b>, <c>` (comma-separated list) via the PowerShell tool | One path per `Remove-Item` call (several calls in the same script block is fine) | The tool's destructive-path guard evaluates the whole argument list as one path and rejects it with *"Remove-Item on system path '/' is blocked"* — naming a path you never passed. Hit 2026-07-30 clearing three scratch dirs. |
| A `Remove-Item` **anywhere in the same PowerShell call** as a here-string containing markup (`Set-Content … @'<Project …/>'@`) | Split into two calls: write the file in one, delete in another. Use `-LiteralPath` and an explicit `foreach` over a `$items` array when deleting several paths. | The same destructive-path guard scans the **whole command string**, not just `Remove-Item`'s own arguments, so a `/>` inside unrelated here-string content is picked up as the target: *"Remove-Item on system path '/>' is blocked"* — even when the actual argument is a plain `$root` variable. `$ErrorActionPreference='Stop'` then aborts the block *after* the earlier `Set-Content` already ran, leaving a half-applied state. Hit twice on 2026-08-16 scaffolding a throwaway `.csproj` probe. |
| `Remove-Item "$dir/<file>"`, a path built from a variable, in a PowerShell-tool call | Spell the literal path: `Remove-Item -LiteralPath 'C:\…\<file>'`. For a temp file, skip the cleanup | The same guard does not expand the variable, reads the target as `/` and blocks the **whole call**: nothing in it runs. Check what state you expected from the rest before repeating it. (2026-12-20) |
| Running an ad-hoc **SqlCe** ADO.NET probe via the `pwsh` PowerShell tool | `powershell.exe -NoProfile -File <script>` (Windows PowerShell / netfx host) | SqlCe's native engine (`System.Data.SqlServerCe`) fails to load under `pwsh 7` ("Native components … are not loaded"); the netfx host loads it. Access OLE DB (ACE 12/15) works fine in `pwsh`. Ad-hoc probes only — the test process loads SqlCe on any TFM. |
| A `;` inside a quoted `sed` / `awk` script in a **Bash** pipeline — `sed -E "s/^'//; s/x//"` | One `-e` per expression (`sed -E -e "s/^'//" -e "s/x//"`), or reach for `awk -F` / `grep -oE` instead | `check-bash-chain.js` scans the raw command string for `;` chaining and cannot tell a shell separator from one inside a quoted argument, so a perfectly ordinary two-expression `sed` is rejected as *"';' chaining"*. Same whole-string-scanning family as the PowerShell rows below, different hook. |
| A **quoted regex literal** in a PowerShell-tool call — `-replace`, `[regex]::Replace`, `-match` | Write the script to a file with `Write` and invoke it with `pwsh -File`; or assemble the backslash at runtime (`$bs = [string][char]92 + [string][char]92`) and concatenate it into the pattern | Both guard hooks scan the **raw command string** and cannot tell a pattern from a path. `'\\tab\b'` is read as the UNC share `\\tab` and rejected by `block-non-c-drive.js`; a `-replace '\s+',' '` sitting anywhere in the same call as a `Remove-Item` is read as that call's target (*"Remove-Item on system path '\s+' is blocked"*). Neither is a real disk access — but the block **is** the answer, so re-asking through a different API is not the fix; move the pattern out of the command string. Three blocked calls in one session on 2026-09-03. (Same family as the two `Remove-Item` rows above: whole-string scanning, not argument parsing.) |
| A **`Write` / `ExitPlanMode` payload** — not a command — containing a `//./` or `\\` literal, e.g. quoting docker's `open //./pipe/docker_engine` error verbatim into a plan or doc | Elide or describe the path (*"the `npipe:` docker_engine endpoint"*) instead of quoting it; say in the text that it was elided so the next reader doesn't re-add it | `block-non-c-drive.js` scans **file content and tool arguments**, not just Bash command strings, so the rows above read as command-only and don't fire as a warning here. A plan file quoting a docker daemon error was rejected at `ExitPlanMode` with *"network share `\\.`"*, pointing at the plan's `plan` field — which looks like the guard has mis-identified the *file* rather than its text. Hit on #5864. |
| A `<letter>:` bigram inside a `--jq` expression or any quoted argument — `--jq 'map({n: length, f: .[0]})'` | Drop the offending key name (`file` not `f`), or do the grouping in the PowerShell tool over `--jq '.[].path'` output | Same whole-string scan: `f: .[0]` is read as drive spec `F:` and the call is blocked with *"drive spec F:"*. Any single letter followed by a colon does it, so short jq key names are the hazard — `a:`, `d:`, `f:`, `z:`. Hit on #5864 grouping a PR's changed files. |

When data is already on disk (e.g. `diff-reader.ps1`'s `writeDir` cache at `.build/.agents/pr<n>/`), `Read` or `Grep` it directly rather than re-fetching via `git show … | tail | cat -A` — the `Read` tool preserves tabs and trailing whitespace literally for whitespace-byte inspection.

**`Grep` with a *directory* path under `.build/` finds nothing — pass the file path.** `Grep` walks a directory the way ripgrep does, honouring `.gitignore`, and `.build/` is ignored, so a directory search there answers "No matches found" even when the files contain the pattern. A file path is searched regardless. `Glob` the directory first (it does list ignored files), then `Grep` each file. (#5959: two empty `Grep`s over a `gh-run-logs.ps1` log folder before the per-file form found the failures.)

### .NET file APIs ignore `Set-Location` — they follow the *process* working directory

`Set-Location` moves PowerShell's location, which is what cmdlets and native executables honour. It does **not** move the process's current directory, which is what every `System.IO` API resolves relative paths against. In a worktree session that process directory is the **primary clone**, so:

```powershell
Set-Location C:\Worktrees\linq2db\<slug>
[System.IO.File]::ReadAllText('Build\licenses\components.json')   # reads the PRIMARY CLONE's copy
```

The failure is silent when the file exists in both trees and noisy in the worst possible way when it doesn't: a `try { $orig = [System.IO.File]::ReadAllBytes($f) } … finally { [System.IO.File]::WriteAllBytes($f, $orig) }` backup-and-restore throws on the *read*, so the `finally` writes `$null` and **the restore never happens** — leaving the file in its mutated state while the transcript shows a tidy try/finally. That is exactly how a deliberate mutation control (see [`evidence-discipline.md`](evidence-discipline.md) → *To prove an existing test cannot fail*) corrupts the thing it was probing.

Two fixes, both cheap:

- `[System.IO.Directory]::SetCurrentDirectory($root)` immediately after `Set-Location`, when the call must stay inline.
- Absolute paths everywhere in `System.IO` calls — `Join-Path $RepoRoot '…'` — which is the right default for a script that takes a `-RepoRoot` parameter anyway.

Same root cause as [`worktree.md`](worktree.md) → *Run artifacts follow the invoking process's working directory*, seen from the writing side rather than the reading side. (Hit twice on 2026-09-03; the second time it left a generated notices file hand-edited after the control was supposed to have reverted it.)

### `bash` from the PowerShell tool is **WSL** bash, not Git Bash

`& bash <script>` in a PowerShell-tool call resolves to the WSL launcher on `PATH`, not to Git's shell. When no WSL distro is installed (or its disk is gone) it fails with

```
Failed to attach disk 'C:\Users\<u>\AppData\Local\Packages\CanonicalGroupLimited.Ubuntu…\ext4.vhdx'
to WSL2: The system cannot find the file specified.
Error code: Bash/Service/CreateInstance/MountDisk/HCS/ERROR_FILE_NOT_FOUND
```

decoded as wide characters, so it arrives as spaced-out garbage. The dangerous part is what *doesn't* arrive: the script never ran, so a `-x` trace comes back **empty**, which reads as "the script exited early" rather than "the script was never executed". Call Git's shell by full path instead — `& 'C:\Program Files\Git\bin\sh.exe' -x <script>` — or route the whole thing through the Bash tool, which is Git Bash. (Cost a probe cycle and a wrong intermediate conclusion about a git hook bailing out.)

### Allowlist entry syntax and target file

- **The prefix-match wildcard is `<command> *`** — space then asterisk (`Bash(git fetch *)`, `Bash(pwsh -NoProfile -File .claude/scripts/post-pr-review.ps1 *)`). The older `<command>:*` form is obsolete and must not be used in new entries. For an exact-match (no-args) pattern, use no wildcard at all: `Bash(git status)`, not `Bash(git status*)`. Some script headers and doc mentions still show the obsolete `:*` form — correct them when noticed, but never propose a new entry in it.
- **Every `permissions.allow` entry goes in `.claude/settings.local.json`.** This repo maintains no project-wide `.claude/settings.json` and isn't planning one, so the `/fewer-permission-prompts` default of writing to `settings.json` is overridden here — don't create that file even when the skill template says to. Merge into the existing `settings.local.json`, de-duplicate against what's there, and leave unrelated keys in place.

### A blocked `gh api` write is usually a multi-statement script, not the endpoint

The auto-mode classifier hard-denies a `gh api` **write to another user's content** (e.g. `-X PUT …/reviews/<id>`) when the call is embedded in a *multi-statement* script — `$rev = gh api … | ConvertFrom-Json; …; gh api -X PUT …`. An allow rule like `PowerShell(gh api *)` matches only a command that **starts with** `gh api`, so a script starting with `$rev =` matches no rule, the classifier evaluates it, and the external write is denied. Having `Bash(gh api *)` and `PowerShell(gh api *)` allowed does not help.

Split the work: build the payload first (GET, transform, `Set-Content` to `.build/.agents/*.json` — reads and local writes aren't blocked), then perform the write as **one clean single-statement call** — `gh api -X PUT <endpoint> --input <file>`. With a `PowerShell(gh api *)` rule in your allowlist that matches the prefix, so the classifier never runs. Without one, which is the safer setup because the rule also covers every other write, the classifier judges the call by itself: it can still deny it, and then the user runs it or approves it. Watch the cwd: the PowerShell tool runs in the main checkout, so a worktree payload needs the same absolute path on both sides.

Single-statement `gh` writes (`gh api -X PATCH …`, `gh issue comment/close/edit`, `gh label create/edit/delete`) go through fine — the deny is specific to multi-statement writes to another user's content. Prefer one `gh` call per invocation either way. Note `gh` has been observed **missing from the Bash tool's PATH** in some sessions (`gh: command not found` on every call) while working normally through the PowerShell tool, so verify before relying on the Bash form.

### A PowerShell command refused because of text inside a string

"Claude Code couldn't fully check this command against your permission rules" means nothing ran. The check reads text that looks like a PowerShell type, quoted text included: a Markdown link whose label starts with `#` and a number, or words such as `class`, `enum`, `configuration`. The same command gets the same answer again. Write such text with the `Write` / `Edit` tool and keep the PowerShell call for the rest. (#6633: a memory-index edit whose replacement text was a Markdown link.)

### Launch any long run detached, with a hidden window

The Bash tool caps at 600 000 ms (10 min) and **kills** whatever is still running — it took out a full DB2 leg at ~26 min and a capped-cache sweep at ~19 min on #5614, losing both results. Scope is any long `dotnet` invocation, **builds included**: a cold `Tests/Linq/Tests.csproj` build crosses 10 minutes under memory pressure and dies identically. The window must also be hidden — maintainer: *"when run tests, use hidden window, don't make it a visible process"*.

```powershell
Start-Process -FilePath $exe -ArgumentList ... -WindowStyle Hidden `
  -RedirectStandardOutput $log -RedirectStandardError $err -PassThru
```

**The hidden-window rule covers helper processes too** — watchers a hook starts, and probe launches. From node there is no `Start-Process`, and the obvious forms fail: a direct child sits in libuv's kill-on-close job and dies with the hook; pwsh spawned `detached` exits at once; a `detached` cmd gives its `start`ed child a **visible** console. Use a hidden, non-detached `spawn('cmd', ['/c','start','""','/b', …], { windowsHide: true })` — the grandchild silently breaks away from the job and shares cmd's hidden console (`.claude/hooks/arm-test-cap.js`). Check with `(Get-Process -Id <pid>).MainWindowHandle` — `0` means no window.

**Then block on the process rather than polling the log.** `Wait-Process -Id <pid> -Timeout <seconds>` in a single PowerShell-tool call costs one round-trip for the whole run; log polling costs one per check *and* draws no "wasted call" pushback to stop it, because the harness's unchanged-file guard fires for `Read` only. Re-issue the wait if the run outlives the tool's own 600 s cap, and read the log **once** when it returns. Poll only when you genuinely need mid-run progress. `-PassThru` gives the PID for liveness checks.

**The tell that you hit the cap** — rather than OOM or a user cancellation — is a redirected log ending mid-`csc` with no MSBuild error, or with `MSB4166: Child node exited prematurely` / `MSB5021: Terminating the task executable "csc" … because the build was canceled`. Don't go hunting for memory pressure: four consecutive builds died at the same phase on 2026-08-17, ~3 GB of idle MSBuild nodes were killed chasing a memory theory, and the user was asked twice about cancelling — relaunched detached, the same build finished in 1 m 35 s.

Budget: a single linq2db test-exe invocation costs ~4 min even for one test (host startup plus discovery over ~14k tests dominate), and a full single-provider suite ~18 min.

When a large file is read and the `Read` tool **truncates** it (e.g. "showing lines 1-N of M total"), an individual long line can come back misrendered -- a single multi-thousand-char `kb-areas.md` table row returned `**/*.cs` where the real on-disk bytes were `**/*Builder.cs`, and two `Edit` calls failed because the `old_string` didn't match. Before composing an `Edit` `old_string` for a line in a large or truncated file, re-fetch the exact bytes with `Grep` (the matching line) or a targeted `Read` (`offset=<line>, limit=1`) -- don't trust a line copied out of a truncated full-file read.

## Git Bash trigger list

MSYS path-mangling and stdout-decoding bite well-formed `gh` / `git` / `docker` calls. [`agent-rules.md`](agent-rules.md) → *Windows Git Bash gotchas* keeps the three most-hit; this is the full list of one-line triggers, with tool-neutral detail in [`windows-dev-gotchas.md`](windows-dev-gotchas.md):

- `gh api` rejects a leading-slash endpoint (use `gh api user`, never `gh api /user`).
- `gh search issues --repo linq2db/linq2db` returns `[]` even when matches exist — search with `gh issue list --repo linq2db/linq2db --search "<terms>" --state all`: [`issue-search.md`](issue-search.md).
- `git show <ref>:<path>` fails with `ambiguous argument` when `<ref>` contains `/` — use `git ls-tree` + `git cat-file -p` instead.
- **`git ls-tree … -- '<glob>'` does not glob, and an empty result is not absence.** Enumerate with `git diff --name-only <base>...<ref>` or `git ls-files`, then `Grep`: [`windows-dev-gotchas.md`](windows-dev-gotchas.md) → *`git show <ref>:<path>` is path-mangled…*.
- **`gh … --body` is banned.** Always `--body-file <path>` or `--body-file -`; for `/azp run …` use `.claude/scripts/azp-run.ps1`.
- `git fetch <headRefName>` may produce no usable ref or delete the one it made — spell **both** refspec sides in full (the `require-qualified-fetch-refspec.js` hook blocks a bare source): [`windows-dev-gotchas.md`](windows-dev-gotchas.md) → *Fetch a PR head via `refs/pull/<n>/head` into `origin/pr/<n>`*.
- Transient `fatal error — add_item (… errno 1)`: retry once, then treat the Bash tool as unavailable for `git` / `gh` for the session — except a hook-running `git commit` / `push`, which fails the same way from PowerShell: retry it from the *other* tool first (on #6277 three PowerShell-tool commits failed in a row and the same commit then succeeded at once from the Bash tool), then wait and retry; never `--no-verify`. [`windows-dev-gotchas.md`](windows-dev-gotchas.md) → *Transient `fatal error — add_item`…*.
- `docker exec <container> /<path>` mangles the path: prefix with `MSYS_NO_PATHCONV=1` and wrap in `bash -c '…'`.
- Captured `gh` / `git` stdout decodes via the console code page, not UTF-8 — don't capture body-ish output into a pwsh variable; use `Invoke-Gh` helpers, a file roundtrip, or ASCII-only anchors.
- `Glob` returns "No files found" for files that exist: a path documented in CLAUDE.md / a SKILL / `agent-rules.md`, anything under a gitignored directory (`.build/.agents/`, even as the explicit `path`; `Grep` with that directory as `path` misses too — pass the file), and a `path` set to a worktree's `.claude/` root. `Read` the known path directly (or list a gitignored directory with `Get-ChildItem`) before concluding it's missing or reimplementing the helper: *`Glob` may return empty for documented paths on Windows* above.
- A tracked file stays `M` after `git restore` / `git stash` with an identical-looking diff — don't chase it, and don't reach for `--assume-unchanged`: [`windows-dev-gotchas.md`](windows-dev-gotchas.md) → *A file that stays dirty after `git restore`*.
