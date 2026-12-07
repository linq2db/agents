# External-repo paths and anchors

Paths and references used by the release skills. Pre-seeded with known defaults; updated as the skill learns user-specific values.

## Sibling clones

| Repo | Path | Purpose | Verified |
|------|------|---------|----------|
| `linq2db` | `../linq2db` | primary product repo (a separate sibling clone from the one the agent runs in) | conventional |
| `agents` | mounted at `.claude/` | the agent-instruction corpus, as a submodule of this clone; corpus commits go here, never to a linq2db branch | fixed |
| `linq2db.baselines` | `../linq2db.baselines` | test result baselines; read by `/review-pr`, reset by `/release-publish` step 3 | conventional |
| `linq2db/docs` | `../linq2db.docs` | **retired** documentation source repo — no release step uses it. The docs moved into linq2db under `docs/` (#6265); `.github/workflows/docs.yml` deploys them to the published site, `linq2db/linq2db.github.io` (no local clone needed), when the GitHub release is published — `/release-postpublish` step 3 | retired 6.6.0 |
| `MaceWindu/docfx` | `c:/GitHub/docfx` | fork providing the custom docfx build pinned by URL + SHA-256 in linq2db's `docs/docfx-version.json`; branch **`custom/linq2db-full`** is upstream `main` plus dotnet/docfx#11090, #11219, #11264, the fork's multi-framework work and `linq2db-build.yml`; Roslyn is upstream's own. A `linq2db-<yyyymmdd>-<sha7>` tag publishes `docfx.zip` + `docfx.zip.sha256` as a release asset of that tag. Re-synced by `/release-deps` step 1c | verified 6.6.0 |
| `linq2db.wiki` | `../linq2db.wiki` | the GitHub wiki — development notes only since 6.7.0. No release step writes it: release notes live on the docs site (*Release notes location* below). Its old release-notes pages stay as redirect stubs, because shipped packages link to them. Cloning on Windows: [`windows-dev-gotchas.md`](../windows-dev-gotchas.md) → *Cloning the `linq2db.wiki` repo*. | — |

If a recorded path doesn't exist on disk, the skill asks the user once and updates this table.

`release-prefetch.ps1 -SkipFresh` means *skip tasks whose plan is already fresh* — it does **not** force re-discovery. Use `-FreshnessMin 0` for that.

## Release-notes component / change-type mapping

How `/release-notes` buckets a PR into the page structure. Accrued as the skill learns; start heuristic:

- **Component** (`## <Component>` group): `LinqToDB` by default; `LinqToDB CLI` when the PR touches `Source/LinqToDB.Tools` / CLI paths; provider-specific components when the change is provider-scoped. Confirm ambiguous cases with the user.
  - **Feature spanning core + an integration (EF / provider):** assign by *where the public API lives* — verify via which package's `PublicAPI.*.txt` declares it. A core API usable standalone (its entries are under `Source/LinqToDB/PublicAPI/…`) → `LinqToDB`; the integration/forwarding half → the integration component (`LinqToDB for EntityFramework`, a provider, …). **Split into per-component bullets** rather than filing the whole PR under the integration. (e.g. #5525 named query filters: the `HasQueryFilter(key,…)` / `IgnoreFilters(keys)` API is core `LinqToDB`; the EF-Core-10 keyed-filter forwarding is `LinqToDB for EntityFramework`.)
- **Change type** (sub-group): from PR labels — `breaking-change` → ⚠ Breaking, `enhancement` / `feature` → Added, `bug` → Fixed; otherwise ask. Order within a component: Breaking, Added, Improved, Fixed.

## Release notes location

One docs-site page per release, in the linq2db repo: `docs/source/documentation/release-notes/<version>.md`, published as `https://linq2db.github.io/documentation/release-notes/<version>.html` — the URL `<PackageReleaseNotes>` (`Directory.Build.props`) and the GitHub release body (`build-job.yml`) link. Prereleases are sections of their final release's page. The folder's `toc.yml` and `index.md` and the home page's "What's new" link (`docs/source/index.md`, between the `rn:latest` markers) are rebuilt by `release-notes-draft.ps1 -Action apply-docs`, which `/release-notes` runs at release prep into the prep worktree. `/release-notes-validate` and `sweep-plan` read the page from that checkout (`-RepoRoot`) or a git ref (`-Ref`). History back to 1.0.7.3 was migrated from the wiki in #6477; the wiki pages `Releases-and-Roadmap`, `Linq-To-DB-6`, `Release-Notes-3.0.0`, `Release-Notes-2.0.0` and `Archived-Release-Notes` are frozen.

## GitHub release template anchor

Use `v6.0.0` as the canonical template for GitHub release creation:

- URL: `https://github.com/linq2db/linq2db/releases/tag/v6.0.0`
- Why: preserves the auto-generated **New Contributors** section. That section is produced by `gh release create --generate-notes`; releases created without the flag are missing it.
- When creating a release in `/release-postpublish` step 2, pass `--generate-notes` to ensure the contributors section appears.

## User-specific paths

Filled on first run. Not committed if user-private (mirror to user auto-memory if necessary).

- **Local NuGet server (`user-local.nuget-server`):** machine-specific (do not commit) — stored in user auto-memory. Recorded shape: `{ingestionFolder, feedUrl, wakeProtocol, ingestionIndicator}`. Generic behavior contract: drop `.nupkg` into the ingestion folder, the server consumes + removes them in ~10s; folder emptiness = ingestion complete.
- **Self-hosted fuget server (`user-local.fuget-server`):** machine-specific (do not commit) — stored in user auto-memory. Generic behavior contract: drop-in replacement for `https://www.fuget.org` (used as `-FugetBase` override by [`/release-deps`](../../skills/release-deps/SKILL.md) Fuget API-diff procedure — see [`nuget-package-notes.md`](./nuget-package-notes.md) → *Cross-package procedures*).
