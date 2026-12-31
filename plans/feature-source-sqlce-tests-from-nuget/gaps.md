# Gap ledger: feature-source-sqlce-tests-from-nuget

## Round 1 — reviewed HEAD 4a76a4887

### Attribution

- **MIN001** (CRT comment, `Tests/SqlCe.Runtime.props:5-6`) — GAP-10 — prose slip: the sentence was written during implementation and the plan holds the correct fact. U-7 limits "private copy is checked but never used here" to this machine and says a runner without the MSI is unknown; D-1's failure mode and P10 L-4 name the WinSxS CRT as a prerequisite. The comment dropped that qualifier, as P3's delta line also does. E-1 announces no comment, so no critic round saw the wording; the same prerequisite in E-11 was corrected in rounds 2 and 3 because its text was in the plan. — G-09 (ran as `/code-review medium`, did not raise it) — preventable: partly
- **NIT001** (setup comment omits the net462 GAC exception, `Tests/Linq/TestsInitialization.cs:173`) — GAP-10 — prose slip: SC-3, U-3 and P10 L-2 all state the exception, and the comment left it out. E-4 authorized "update the comment at :173-174 if it still describes the old source", a position with no pointer to SC-3 or L-2. — G-09 (ran as `/code-review medium`, did not raise it) — preventable: partly
- **NIT002** (`linq2db.slnx` does not list `Tests/SqlCe.Runtime.props`) — GAP-03 — the P7 row for `linq2db.slnx:117-118` searched only `sqlce\.ps1`, the file being removed. No row lists where E-1's new file has to be registered, although D-1 names `SQLite.Runtime.props` as its model and a search for that name returns `linq2db.slnx`. — — — preventable: yes
- **OBS001** (`.oss-scanner/Dockerfile` builds `Tests.csproj` on Linux) — GAP-03 — P7 has no row for who builds the project that E-2 edits. The nearest row searched `tests.yml` only, and critic rounds 1 and 10 checked build hosts only in `tests.yml` and `build-job.yml`. `git grep "Tests/Linq/Tests.csproj"` returns `.oss-scanner/Dockerfile:45,62`, on master since 2026-11-09 (#6287). An observation: what was preventable is the missing row and its unrun check, not a known failure. — — — preventable: yes
- **OBS002** (`.claude/scripts/ci-lib-probe.ps1` loads SQL CE from the MSI) — GAP-10 — the script did not exist at plan time: it landed on 2026-12-25 (corpus `d0067f7`), after plan approval on 2026-12-21 and the implementing commit `4a76a4887` on 2026-12-22. — — — preventable: no

### Aggregate

GAP-10 × 3, GAP-03 × 2; no finding against D-1..D-5 or a test obligation. The GAP-10 rows are two different things: one script that postdates the plan, and two comments that state a plan fact without its qualifier (MIN001, NIT001). Both GAP-03 rows have one shape: P7 mapped the files and strings being removed, but not the surroundings of what was added or edited (where a new shared file is registered, who else builds the edited project). Two changes would have prevented two findings each: a scout question for added files and edited projects (NIT002, OBS001), and a P6 rule for comments that state a mechanism (MIN001, NIT001).

### Recommended durable fixes

- GAP-03 × 2 → the scout brief in `work-plan/SKILL.md` step 5: "Does the change add a shared file, or edit a project file? For a new file, `git grep` the name of the existing file it is modelled on and give each hit (solution items, imports) a P7 row. For an edited project, `git grep` its path over the whole tree, dot-directories and Dockerfiles included, and list each builder with its OS and configuration."
- GAP-10 × 2 (MIN001, NIT001; recurs in the ledgers of `fix-ydb-round-decimal-precision`, `feature-optional-member-translations` and `issue-5951-enforce-source-mapping-schema`) → `work-plan.md` → *P6 Edit-points*: extend the "position is not a specification" and doc-block rules to code and build-file comments that state a runtime mechanism. The `E-n` names the `U-n` / `SC-n` / `L-n` the comment restates, and the written comment is compared with that row, qualifiers included, before `G-09` reads `pass`.
