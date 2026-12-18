---
area: GLOBAL
kind: decision
sources: [git]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# Rules for pull requests from outside contributors

## Context
Pull requests from authors without write access (including AI-generated ones) needed explicit acceptance rules.

## Decision
`2e0323b` (#6671) added rules to CONTRIBUTING.md and a PR template with AI disclosure. Authors without write access open or pick a confirmed issue first and describe reproduction, root cause (naming the mechanism), why the fix belongs there, the regression test, provider impact and verification. At most two open PRs each. Maintainers may close a PR without detailed review when a section is missing, the change cannot be explained or AI use is undisclosed. The PR states AI assistance (none / assisted / generated). Copilot review flags missing sections. README gets a Contributing section, and the root AGENTS.md and CLAUDE.md carry a short pointer block, since they are the only instruction files an agent sees in a fork without the .claude submodule.

## Why
The commit body states the final scope: the rules bind only authors without write access, and maintainers keep their own PR descriptions. Later items stress value over cost, the whole defect class, no unrelated changes and post-merge ownership.

## Consequences
- The PR template requires an AI-assistance field.
- The root pointer files are guarded by a pre-commit hook (the commit used --no-verify on purpose).
- README links CONTRIBUTING.md absolutely because README is also included in the docs site.

## Sources
- Commit `2e0323b` -- Contributing: rules for pull requests from outside contributors (#6671) (Igor Tkachev, 2026-12-14)
