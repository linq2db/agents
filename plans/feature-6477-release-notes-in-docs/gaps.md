# Gap ledger: feature-6477-release-notes-in-docs

## Round 1 — reviewed HEAD eeabca1b1ebb797d705d8e2bd089cba3e86ad512

All five findings were fixed on the branch: MIN001 in `238f1e6e9`, the others in `cd4ad0f59`. Two more lines of NIT002's kind (`2.9.6.md:32`, `5.0.0.md:425`) escaped the review's per-line count and were found afterwards by `docs-page-sweep.ps1`; fixed in `b7116ddc8`.

## Attribution

- **MIN001** (version guard skipped a deploying dispatch) — GAP-02 — `P2` SC-8 ("dispatch behaviour unchanged") and `P5` D-9 ("manual override") kept `workflow_dispatch` outside the guard on an unchecked premise, that a lower tag's tree has no guard anyway. U-13 and the `P7` row on old release lines probed only `v6.6.0` and `v5.4.1.9`, and no row asks about a tag from 6.7.0 on, whose tree carries the `latest` job. Not a dispute with `P10`, which accepts old tags' unguarded `docs.yml`: these tags are not in that set. Secondary GAP-05: TO-8's event table has a dispatch `deploy=true` row but takes its expected value from SC-8, and the live dispatches all used `deploy=false` — G-09 — preventable: yes
- **MIN002** (`<T>` outside code dropped as an HTML tag) — GAP-01 — SC-1 and SC-3 define "preserved" and "clean" over markdown source only. No criterion says the rendered page shows the text, and `P4` has no unknown on how docfx treats raw `<…>` in wiki prose, although critic round 1 asked the same question for `@mention`. TO-1 compares source with source, the lint tests the span-stripped text only for `<a name=`, and TO-4's script froze `<[^>]+>` as a protected token, so a fix in the wording pass would have been reported as a violation — — — preventable: yes
- **MIN003** (three dead external links) — GAP-05 — TO-3's link arm accepts any `https?:` target without resolving it, and SC-2 / TO-2 cover only bookmarks, xrefs and file links. TO-15 states that docfx does not check absolute URLs but closes the gap only for this PR's own new URLs. The exemption has no `P10` entry — — — preventable: yes
- **NIT001** (no space between the overview's blocks) — GAP-05 — the A-2 (2) overview redesign got no obligation that reads the layout. TO-11's recorded result is that the Edge and Firefox screenshots are identical, which stays green when both show the same missing space. It is visible in the PR's own screenshot — — — preventable: partly
- **NIT002** (broken code spans, a doubled and a missing word) — GAP-05 — TO-4 is a characterization that leaves wording to the user's review, and no `TO-n` looks for damaged text. All five defects are already in the mechanical split `3e3f7eeef`. TO-4's script also protects every code span, so repairing a broken backtick pair would have been a violation — — — preventable: partly

## Aggregate

The dominant class is GAP-05 (3 of 5). With MIN002 (GAP-01) it is one pattern: four of the five findings come from checks that compared source with source, or one screenshot with another, and never read the published page as a reader would. The migration checks proved "same as the wiki", so every defect the wiki already had passed, and TO-4 froze two kinds of them. MIN001 is separate: an accepted risk was reasoned from tags that existed at plan time, not from the tags this PR starts producing. Nothing is GAP-10: every finding was visible in the wiki text, the repository or the PR's own screenshot.

## Durable fixes

Applied 2026-12-14, user-approved:

- MIN002, MIN003, NIT002 → `docs/work-plan.md` `P8`: migrated markdown owes checks on the published page.
- NIT001 → `docs/work-plan.md` `P8`: a screenshot obligation names what is read from the image.
- MIN001 → `agents/plan-critic.md` vector 3 (route × ref population for a publishing job) and `skills/work-plan/SKILL.md` step 4 (embed `docs/github-actions.md` for a workflow edit-point). `skills/release-postpublish/SKILL.md` step 3 said a dispatch skips the guard, which `238f1e6e9` makes false.

## Corpus trace

- MIN001 · rule: `docs/github-actions.md` → *Which copy of a workflow runs, and against which ref* · why it did not fire: step 4 of `skills/work-plan/SKILL.md` had no trigger for `.github/workflows/` edit-points · recurs: `plans/feature-docs-in-repo/gaps.md` MAJ001 (same `docs.yml`, an event route left out of the job conditions), whose recommended critic vector and step-4 embed had not been applied
- MIN002 · rule: `docs/review-rubric/rubric-docs-site.md` rule 36 (docfx passes raw HTML through unchecked) · why it did not fire: a reviewer module that plan authoring never loads, and it speaks of hand-written HTML, not `<T>` in prose · recurs: —
- MIN003 · rule: `agents/plan-critic.md` (an integrity check that exempts a target kind is `weak`) · why it did not fire: critic rounds 3 and 4 judged D-5's allow-set by link form; the rule sits only in the critic, so the author never met it · recurs: no earlier ledger row
- NIT001 · rule: none said what a screenshot must be read for · recurs: the shape of `plans/feature-docs-site-reorganization/gaps.md` MIN003
- NIT002 · rule: none for proofreading migrated text · why: TO-4 guards against the pass changing too much, and nothing guarded against it changing too little · recurs: —
