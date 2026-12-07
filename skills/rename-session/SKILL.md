---
name: rename-session
description: 'Rename the desktop session to "PR #<pr> (#<issue>): <title>" from the branch''s linq2db PR. Use on "/rename-session", "rename the session", "переіменуй сесію", "назви сесію за PR"; also run it unasked right after `gh pr create` opens a PR for this session''s branch.'
---

# /rename-session

Give this session a title that names its pull request, the issues it closes and the PR title, e.g.
`PR #6563 (#6562): Keyed eager load: take the VALUES join when the terminal Select reads a reshaped row`.
The user runs many sessions in parallel, one per PR or issue, and finds them in the sidebar by these numbers.

## When to run

- The user asks for it: `/rename-session`, "rename the session", "переіменуй сесію", optionally naming a PR or issue number.
- Right after `gh pr create` succeeds for this session's branch. A title from before the PR existed (an issue slug, a worktree name) is stale by then, so rename without asking and mention the new title in one line.
- Not for renaming *other* sessions, and not when no PR or issue can be found (step 4 says what to do then).

## Steps

1. **Find the PR.** Take the first that applies:
   - a PR number the user named;
   - the PR the app bound to this session — `mcp__ccd_pr__get_status` (`session_id: "self"`; load it with `ToolSearch` when it is deferred), field `pr.number`;
   - the PR of the current branch — `git branch --show-current`, then
     `gh pr view <branch> --repo linq2db/linq2db --json number,title,closingIssuesReferences`.

   Fetch `number`, `title` and `closingIssuesReferences` for it with the `gh pr view <n> …` call above when you only have the number.
2. **Find the issues.** Use `closingIssuesReferences` (the `Fixes #n` / `Closes #n` links), in the order GitHub returns them. GitHub fills it only for PRs into the default branch, so when it is empty — e.g. a stacked PR — fall back to the branch name: `issue/<n>-…` names issue `<n>`. An issue in another repository is written `owner/repo#n`.
3. **Compose the title** from the PR title exactly as stored on GitHub — not translated, not shortened, since the user searches the sidebar by it:

   | Found | Title |
   |---|---|
   | PR and one issue | `PR #6563 (#6562): <PR title>` |
   | PR and several issues | `PR #6563 (#6562, #6570): <PR title>` |
   | PR, no issue | `PR #6563: <PR title>` |
   | issue, no PR yet | `#6562: <issue title>` (`gh issue view <n> --repo linq2db/linq2db --json title`) — the issue comes from the user or the branch name |

4. **Nothing found** (no PR, no issue number in the request or the branch): don't invent a title. Say which lookups came back empty and ask for the PR or issue number.
5. **Rename** with `mcp__ccd_session_mgmt__set_session_title`, `session_id: "self"`, `title: <composed title>`. The tool is deferred in most sessions: load it first with `ToolSearch` (`select:mcp__ccd_session_mgmt__set_session_title`). If the user set the current title by hand, the app asks them to approve the change; that is expected, not an error. If `ToolSearch` finds no such tool (a CLI session, not the desktop app), there is nothing to call: report the composed title in one line for the user to apply, and stop.
6. **Report** old and new title in one line (the tool result carries both).

## Don'ts

- Don't edit the PR or the issue (title, body, labels) to make the session title fit — this skill only reads GitHub.
- Don't rename another session. If the user asks for that, find it with `mcp__ccd_session_mgmt__list_sessions` and pass its `sessionId`, but only on an explicit request naming it.
- Don't add prefixes, emoji, status words ("WIP", "draft") or a branch name to the title; the format above is the whole title.
