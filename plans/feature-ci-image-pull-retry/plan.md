# Work plan: feature-ci-image-pull-retry — Retry image pulls in the Linux CI database scripts

**Tier:** M  ·  **Status:** implemented  ·  **Approved-at:** 2026-12-08 (the user asked to implement it directly; the plan text was not presented separately)  ·  **Branch:** feature/ci-image-pull-retry
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

## P1 Problem

GitHub run 48112833515, leg `Lin w_DB2InformixDuckDB` (2026-12-08, #6612): both `docker run` calls of `db2informixduckdb.sh` failed after 15 s each with `Get "https://icr.io/v2/": net/http: request canceled while waiting for connection`. Nothing retried them. The script then polled `docker logs db2` for over 8 minutes ("No such container: db2") and failed the leg with no test run. No issue is filed (user decision, 2026-12-08).

`docker run` pulls on demand without a retry, and none of the setup scripts checks its exit code.

## P2 Success criteria

- SC-1 A pull that fails and then succeeds on a later attempt lets the setup script continue → TO-1
- SC-2 A pull that keeps failing ends the script with exit code 1 before any container that needs the image is waited for → TO-2, TO-3
- SC-3 Every image the 11 scripts start is pulled through the helper, under the same tag → TO-4

## P3 Constraints & anti-goals (M/L)

- Container names, ports, options, image tags and readiness checks stay as they are.
- The SQL Server scripts stay as they are (D-2).
- No change to the Windows scripts or to `Data/Setup Scripts/`.
- Worst added time on a dead registry: 5 attempts and 150 s of pauses for the first failing image, plus the pulls' own timeouts.

## P4 Unknowns (M/L)

- U-1 Is a helper in `Build/CI/` next to the setup scripts at run time on both CI systems? Yes: `tests.yml:304-305` and `build-job.yml:153-159` copy `Build/CI/*` into the same flat `scripts` folder, and `oracle1112.sh:3-4` already sources two helpers from there — resolved-by scout
- U-2 Does the change take startup time away from a readiness budget? No: each image is pulled right before its own `docker run`, the order `docker run` already had, so an earlier container still initialises while the next image is pulled (D-1, after critic round 1) — resolved-by probe (TO-4)
- U-3 Does `exit 1` inside the sourced function end the script? Yes while it is called outside a pipeline or `$( )`; `require_running` relies on the same — resolved-by probe (TO-3)

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — a sourced `pull_image` helper called right before each `docker run`

- **chosen:** `Build/CI/docker-pull.sh` with `pull_image <image>`: `docker pull` (not `-q`, which hides the `Digest:` line that `ci-tests.md` compares between runs), 5 attempts, pauses of 15 / 30 / 45 / 60 s, then `exit 1`. Every `docker run` is preceded by the pull of its image.
- **rejected:** retrying `docker run` itself — a run that fails after creating the container leaves the name taken, so each retry needs a `docker rm`, and the options would have to pass through a wrapper. Pre-pulling in `tests.yml` / `test-workflow-linux.yml` — the image names would live in two places and both CI systems would need it. Pulling all images first — the first container of a leg loses the head start it has today (critic round 1).
- **why this:** the failure is the pull; a pull has no side effects to undo.
- **failure mode of the choice:** the image name is written twice per script, and the two can drift. A drifted name falls back to the old on-demand pull, so it loses the retry and nothing else. A permanent error (removed tag, rate limit) takes about 3 minutes to report.

### D-2 — SQL Server scripts are not changed

- **chosen:** leave `sqlserver.*.sh` alone.
- **rejected:** adding `pull_images` there too — `wait_or_recreate` (`mssql-wait.sh`) already repeats `docker run` twice (3 pulls in total) and stops as soon as the container is not running.
- **why this:** neither half of P1 applies to them.
- **failure mode of the choice:** their retries follow each other without a pause, so a registry outage longer than about 45 s still fails the leg.

## P6 Edit-points

- E-1 `Build/CI/docker-pull.sh:pull_image` — new helper
- E-2 `Build/Azure/scripts/clickhouse.sh` — source the helper, pull before `docker run`
- E-3 `Build/Azure/scripts/db2informixduckdb.sh` — same
- E-4 `Build/Azure/scripts/firebird.sh` — same
- E-5 `Build/Azure/scripts/hana2.sh` — same
- E-6 `Build/Azure/scripts/mysql.sh` — same
- E-7 `Build/Azure/scripts/oracle1112.sh` — same
- E-8 `Build/Azure/scripts/oracle1819.sh` — same
- E-9 `Build/Azure/scripts/oracle2123.sh` — same
- E-10 `Build/Azure/scripts/pgsql1.sh` — pull inside the start loop, replace its "pulled on demand" comment
- E-11 `Build/Azure/scripts/pgsql2.sh` — same as E-10
- E-12 `Build/Azure/scripts/ydbsybase.sh` — same; the Sybase pull comes right before its own `docker run`, so the timing-sensitive block after it is unchanged

## P7 Impact map (M/L)

- `git grep -c "docker run" -- Build/Azure/scripts/*.sh Build/CI/*.sh` at `f3017e02f`: 15 files; 11 are E-2..E-12 — covered by E-2
- the other 4 (`mssql-wait.sh`, `sqlserver.2017_2019.sh`, `sqlserver.2022_2025.sh`, `sqlserver.extras.sh`) — out-of-scope
- `tests.yml:304-305`, `build-job.yml:153-159` — copy `Build/CI/*` by wildcard, no list to extend — out-of-scope
- `linq2db.slnx` — searched `Build/CI`: no entries, so the new file needs none — out-of-scope
- `tests.yml` "Docker Hub login" and Azure `Docker@2` login run before the setup step, so `docker pull` uses the same credentials `docker run` did — out-of-scope
- `Data/Setup Scripts/*.cmd` — local setup, already call `docker pull`, a person sees the error — out-of-scope
- `.claude/plans/` searched for `docker run|docker-liveness|image pull`: #6161's plan records `wait_or_recreate` as identical across the SQL Server scripts; no conflicting decision — out-of-scope

## P8 Test obligations (M/L)

Probe: a stub `docker` and `sleep` on PATH, scripts and helpers copied into one flat folder as CI does.

- TO-1 `pull_image a`, `pull_image b` with `a` failing twice, then succeeding: 3 pulls of `a` with pauses 15, 30, then 1 pull of `b` with no pause, exit 0 — providers: none (shell) — proof: red→green
- TO-2 `db2informixduckdb.sh` with every pull failing: exit 1, no `docker run` and no `docker logs`; with only the Informix pull failing: exit 1 after one `docker run`, no `docker logs`; on master the same outage polls `docker logs` — providers: none (shell) — proof: red→green
- TO-3 each of the 11 scripts with every pull failing: exit 1, 5 pulls, pauses 15, 30, 45, 60 and none after the last, no `docker run` — providers: none (shell) — proof: control; mutation: helper file removed, the script goes on to `docker run`
- TO-4 each of the 11 scripts with pulls succeeding: each `docker run` directly follows the pull of the image it starts — providers: none (shell) — proof: control; mutation: one tag changed in a `pull_image` call
- TO-5 the real legs start their databases — providers: all Linux container legs — proof: characterization

## P9 Verification gates

- G-01: pass — TO-5: GitHub run 48185683782 on `6813e8198`, 2026-12-09: all 11 legs E-2..E-12 feed are green, 32 pulls with a `Digest:` line for 32 `docker run` (ClickHouse 1, PostgreSQL1 6, PostgreSQL2 7, SAPHANA2 1, Oracle1112 2, Oracle1819 2, Oracle2123 2, MySQL 3, Firebird 4, YdbSybase 2, DB2InformixDuckDB 2), 0 failed pulls, so the retry itself ran only in the probe. Probe (`docker`, `sleep` stubbed, scripts in one flat folder) on the uncommitted tree over `f3017e02f`, 2026-12-08: TO-1 `pull a, sleep 15, pull a, sleep 30, pull a, pull b`, exit 0; TO-2 exit 1, 0 runs, 0 logs, and with only Informix failing exit 1, 1 run, 0 logs; master's script in the same outage still polling (82 `docker logs`) when the probe's 100 s limit stopped it; TO-3 all 11 scripts exit 1, 5 pulls, sleeps `15 30 45 60`, 0 runs; TO-3 mutation (helper file removed): red, `oracle1112.sh` goes on to 2 runs; TO-4 all 11 scripts: 32 runs, 0 without a matching pull; TO-4 mutation (`mysql:5.7` tag changed): red, 1 unmatched run
- G-06: pass — diff read: only the pull lines, the source lines and two "pulled on demand" comments
- G-07: n/a — nothing under `Tests/Tests.Playground/`
- G-09: pass — adversarial read (Explore on sonnet) of the uncommitted tree over `f3017e02f`, 2026-12-08: no defects; `-q` dropped after it, when its pointer to `ci-tests.md` showed the digest line is needed. Second read: inline `review-pr` by a session other than the author's, of `6813e8198`, 2026-12-08: no findings, TO-3 and the tag match of TO-4 re-run on all 11 scripts; covers: A-1..A-1

## P10 Adjudicated (M/L)

- The SQL Server scripts don't use the helper: D-2.

## P11 Amendments (M/L)

- A-1 (2026-12-09) master merged twice (`945a1c80b`, `6813e8198`), both without conflicts; neither changes anything under `Build/` or `.github/`, so the design, `P6` and `P7` stand.

## P12 Critic verdict (M/L)

Round 1 (fable, 2026-12-08): **weak**. Impact map complete, no other Linux `docker run` in `Build/**` or `.github/**`. Objections, all taken: (1) nothing pinned the pauses → the probe records `sleep` arguments (TO-1, TO-3); (2) pulling all images first drops the first container's head start, and TO-5 could not show the lost margin → each image is pulled right before its own run; (3) D-2 counted one retry too many → corrected. Not re-attacked: the rewritten D-1, U-2 and TO-1..TO-4.
