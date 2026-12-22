---
area: GLOBAL
kind: decision
sources: [git]
confidence: high
last_verified: 2026-12-18
last_verified_sha: 1db51060c776ca940e70293a85bfbc2fe7d91a73
---

# Release notes, analyzer pages, migration guides move from the wiki to the docs site

## Context
Follow-up to 2026-docs-site-into-repo (#6477): remaining wiki content was still hosted outside the repository.

## Decision
`2c7696e` (#6595) migrated the five wiki release pages (Releases-and-Roadmap, Linq-To-DB-6, Release-Notes-3.0.0, Release-Notes-2.0.0, Archived-Release-Notes) into one docs page per version (96 pages, 1.0.7.3 to 6.6.0), first under articles/ and then under `docs/source/documentation/release-notes/`, dropping the Articles section. `ddcce6d` (#6599) moved the analyzer rule pages. `4f15106` (#6603) moved the v4/v5/v6 migration guides into the 4.0.0 / 5.0.0 / 6.0.0 release pages and "How-can-I-help" into a "How you can help" section of CONTRIBUTING.md.

## Why
The commit bodies describe the mechanics only (every issue/PR reference, code block and table row of the wiki kept, and the analyzer pages rewritten to state what the rules do, since nobody had compared the wiki text with them). No further rationale is given.

## Consequences
- PackageReleaseNotes, the GitHub release body, footer, home page "What's new" link, README and CONTRIBUTING point at https://linq2db.github.io/documentation/release-notes/.
- Pages carry a release date (nuget.org publish date, or git tag date).
- The docs deploy publishes only the highest version, and the check also covers a manual dispatch, because a dispatch from an older v* tag would delete the release-notes pages of newer versions.
- Release tooling rewrites the home page button between rn:latest markers.

## Sources
- Commit `2c7696e` -- Release notes on the docs site: one page per version, migrated from the wiki (#6595) (MaceWindu, 2026-12-15)
- Commit `ddcce6d` -- Analyzer rule pages move from the wiki to the docs site (#6599) (MaceWindu, 2026-12-17)
- Commit `4f15106` -- Migration guides and contributor notes move from the wiki to the docs (#6603) (MaceWindu, 2026-12-15)
