---
area: GLOBAL
kind: decision
sources: [git]
confidence: high
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# Publish to nuget.org via Trusted Publishing from GitHub Actions

## Context
nuget.org API keys now expire after 30 days, and Trusted Publishing has no Azure DevOps support (NuGet/NuGetGallery#10957).

## Decision
Commit `6f07a8f01` (#6350) moved the nuget.org push from Azure's `nuget-job.yml` to a `publish-nuget` job in `build.yml`. The job exchanges the GitHub OIDC token for a short-lived key (inlined NuGet/login v1.2.0 exchange) and runs only on release pushes in the `nuget-org` environment.

## Why
The repo allows GitHub-owned actions only, hence the inlined exchange instead of the NuGet/login action.

## Consequences
- No long-lived nuget.org API key to rotate.
- nuget.org publishing now depends on the GitHub workflow, not Azure.

## Sources
- Commit `6f07a8f01` -- Publish to nuget.org via Trusted Publishing from GitHub Actions (#6350) (MaceWindu, 2026-11-18)
