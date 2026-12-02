# Windows CI: the test suite well under 20 minutes

**Status:** active · **As of:** 2026-12-02 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
SLI-317: the kit's test suite (`tests/run.sh`) takes 27 to 30 minutes on Windows (Git Bash) in CI, about 4 on
Linux. With the PHP tests of SLI-305 it hit the 30-minute timeout; PR #33 raised it to 45 as a stopgap. Goal: the
Windows run well under 20 minutes, without Windows-only bugs going unnoticed (line endings, PATH under Git Bash,
characters Windows forbids in file names). Measure first, then pick the lever. Nothing may drop out silently,
Linux and macOS must not get slower, `sh tests/run.sh` and `SLICKRAILS_TESTS=fast` work as before. Then lower the
Windows timeout again. Only the tests and the CI of this repo change, nothing that ships.

## Measured: where the Windows time goes (2026-12-02)
Source: the CI logs of main, which stamp every output line. A test's time is the gap to the previous PASS/FAIL
line, summed per section of `tests/run.sh` (section = its `# ---- … ----` header). Run A is 67e0e67 (#31, the
current suite), run B is 864b4d8 (#29, before the PHP CI tests); both are the same runner type on the same day.

| Section | Tests | Win A (s) | Linux A (s) | Win/Linux | Win B (s) | Linux B (s) |
|---|---|---|---|---|---|---|
| stack and package manager detection (SLI-190) | 72 | 118 | 13 | 9× | 212 | 13 |
| package check (slopsquatting) | 75 | 105 | 10 | 10× | 171 | 10 |
| PHP/Laravel adapter, part 2: CI | 52 | 90 | 35 | 3× | – | – |
| installer honesty round 2 + the guard round 2 ¹ | 111 | 89 | 5 | 18× | 139 | 5 |
| stack added after init (SLI-304 part 2) | 17 | 69 | 9 | 8× | 122 | 7 |
| init's next steps (SLI-185) | 29 | 69 | 17 | 4× | 87 | 16 |
| installer | 42 | 66 | 9 | 7× | 114 | 9 |
| installer honesty round 3 (no jq) | 21 | 54 | 11 | 5× | 92 | 9 |
| PHP/Laravel adapter, part 1 | 32 | 51 | 21 | 2× | 76 | 17 |
| gate, round 2 | 26 | 49 | 17 | 3× | 68 | 17 |
| installer honesty (hook manager, settings, guard, doctor) | 57 | 48 | 7 | 7× | 79 | 6 |
| Node CI template: package manager like init (SLI-211) | 4 | 44 | 5 | 9× | 68 | 5 |
| local gate | 25 | 42 | 16 | 3× | 57 | 16 |
| Codex parity | 34 | 37 | 4 | 9× | 59 | 3 |
| seeded-bug benchmark | 1 | 35 | 4 | 9× | 56 | 3 |
| ai-review | 38 | 34 | 3 | 11× | 50 | 3 |
| stack adapters (SLI-304) | 21 | 30 | 5 | 6× | 52 | 3 |
| contract for tools (config.sh) | 18 | 27 | 4 | 7× | 43 | 3 |
| session-check, round 2 | 16 | 24 | 11 | 2× | 32 | 11 |
| bootstrap | 16 | 20 | 2 | 10× | 33 | 2 |
| upgrade (sparse) | 20 | 19 | 3 | 6× | 29 | 3 |
| CLI | 24 | 16 | 1 | 16× | 26 | 1 |
| 22 smaller sections | 128 | 64 | 11 | 6× | 89 | 9 |
| **Whole suite** | 844 | **1200** | **224** | **5×** | **1760** | **174** |

¹ The log lines of the two sections could not be told apart reliably, so they are counted together.

What the table says:
- **No single section is the problem.** The biggest takes 10 % of the run; the top ten together about 60 %.
  Skipping a few sections on Windows would not reach the goal without dropping a large part of the Windows coverage.
- **The cost is process starts, not waiting.** Sections that mostly wait (sleeps, timeouts: local gate, gate
  round 2, session-check round 2, PHP part 1 with its composer timeout) are only 2–3× slower than on Linux. Sections
  that run many short commands are 7–18× slower. The slowest single tests are the ones that run the installer many
  times (`ci-node.yml picks the same package manager as init on every fixture` 42 s, `benchmark L1` 35 s); one
  `install.sh` run costs about 4–5 s on Windows and 0.5 s on Linux.
- **The runner varies a lot.** Run B, with less to do, took 1760 s, run A 1200 s. A plan has to hold on a slow
  runner too: on one like B the current suite would take about 30 minutes.

## Decisions
- **The suite leaves the repository it lives in alone, and checks that itself** (built first, after an incident while
  this issue was worked on, see History). `tests/run.sh` starts in its temp folder `$WORK`, not where it was called,
  takes a snapshot of its own repository and checks it in the closing "done" section: local config and HEAD must be
  unchanged, and no new branch or tag may point to a commit the repository did not have at the start (`git rev-list
  --all` at the start). Any of that is a FAIL that names it, so the run is red.
  - Left out is what other worktrees of a shared repository do in normal work while the suite runs (a pre-push takes
    5–10 minutes), or a correct push would turn red: branches checked out in another worktree (new or not, with or
    without new commits), branches and tags they add on existing commits (a new PR worktree) or delete (a backup
    branch, `git tag -d`), commits on their branches, `branch.<name>.*` tracking config
    (a first `git push -u`), the shared stash. Proposed by the project lead after the first version compared all
    branch names; the pre-push AI review had already flagged config and stash. The worktree rule came on the first
    evening: another session created `sli-178-mdx-comment` from a freshly fetched main and committed on it while this
    branch's pre-push ran, and the run turned red (894 passed, 1 failed).
  - The price, on purpose: a test that only sets a branch or tag on a commit that already existed goes unnoticed.
    What a misplaced test does in practice — commit (new commit, HEAD moves), merge, set config — is still caught.
  - Tested on a fake kit (a scratch repo as `KIT_DIR`): a branch or a tag on a new commit, a push URL and a commit
    each make the run red; a run that leaves it alone stays green, and so does one during which branches and tags
    are added on existing commits or deleted, tracking config and a stash appear, or another worktree creates a
    branch and commits on it; the suite does not start in it.
  - Proof on the real suite (2026-12-02, in a throwaway clone without remote): a mutant that lets the post-merge
    tests work in the kit repository (`cd "$KIT_DIR"` for that section, the shape of the incident) made the suite
    red: `FAIL own repository: a test changed …/kit (- before, + after): - 28ff7c4… + 81fd262… new refs on commits
    made during the run: refs/heads/feat-x`, 891 passed, 3 failed, exit 1 (run on the version with the rules above;
    the first version, comparing all branch names, was just as red).
- **`SLICKRAILS_TESTS=fast` broke off since SLI-324** (found by the project lead): the new gate tests at the end call
  `gate_repo` and `$GATE_SH`, defined only in "local gate (", which fast leaves out; with `set -u` the run stopped
  there (744 passed, 3 failed, exit 1). The gate helpers now sit with the other helpers before the first section
  (749 passed, 0 failed). A new selection test keeps the whole class out: no function that the fast selection calls
  may be defined only in a section fast leaves out.
- **The macOS job did not hang in the suite; it waited for its runner** (added to SLI-317 by the project lead: macOS
  often ran into the 15-minute timeout without a log, e.g. #36 and #40). Measured from the API for the last 100 CI
  runs (2026-12-02): every macOS job cancelled after ~900 s had *no runner* and *no step* (6 such jobs; 6 more had no
  runner yet when a newer push replaced them after 39–824 s); no job that got a runner ever reached the limit. Successful macOS jobs very often waited about 10 minutes between creation and
  "Set up job" (e.g. 20:28:13 → 20:38:18, 19:53:48 → 20:03:53), the suite itself takes 4–8 minutes. Reading:
  GitHub's first attempt to get a macOS runner fails and the second comes ~10 minutes later; a job whose second
  attempt is later than 15 minutes is cut off, and that wait counts towards `timeout-minutes`.
  - The macOS job now has 30 minutes (second attempt + suite), and its test step its own 12 minutes, so a real hang
    in the suite still stops early and with a log. Linux keeps 15.
  - Not done: anything against the wait itself (that is GitHub's side), or fewer macOS jobs; if the wait shows up
    over 20 minutes, macOS could run only on pushes to main and on ready PRs once more.
<!-- the Windows speed-up decisions follow after the probe -->

## Where it lives
- `tests/run.sh` — `kit_repo_state` and `cd "$WORK"` after the preamble, the comparison in "done", its tests in the
  section "the suite leaves the repository it lives in alone"
- `tests/run.sh` — the suite
- `.github/workflows/ci.yml` — the Windows job; the macOS job's and test step's time limits

## How to test it
1. `sh tests/run.sh` and `SLICKRAILS_TESTS=fast sh tests/run.sh` locally: green, same tests as before.
2. CI: the Windows job of a non-draft PR; its duration is on the run page.

## Limits & open items
- The own-repository check does not see a branch or tag set on a commit that already existed, a test that checks a
  branch out in a worktree of its own, commits on branches other than the checked-out one, `branch.*` config or the
  stash (see Decisions). Still red by mistake: another session that, during the run, makes a new commit and puts a
  new tag, or a branch it does not check out, on it (the message names the ref).

## History
- 2026-12-02: created (SLI-317), measurement from the main CI logs
- 2026-12-03: the own-repository check turned a pre-push red because another session created a branch and committed
  on it during the run. Branches checked out in another worktree no longer count (Decisions)
- 2026-12-02: macOS jobs cut off at 15 minutes without a log. Cause: no runner yet (the wait counts towards the
  limit), not a hang in the suite. Job limit 30 minutes, test step 12 minutes (Decisions)
- 2026-12-02: `SLICKRAILS_TESTS=fast` broke off at the SLI-324 gate tests (helpers defined in a left-out section);
  helpers moved before the sections, selection test added (Decisions)
- 2026-12-02, incident while building the parts: single sections of the suite (and a first, ungrouped split) were
  started with the kit's own worktree as working directory. Symptom: the hook tests committed, merged, branched and
  tagged there, pushed test commits to this PR's branch, and set `remote.origin.pushurl` in the shared git config to
  a temp folder (for some minutes pushes of every worktree went there). Cause: many sections work in the directory a
  section above left them in (`new_repo hook-repo` in "pre-commit", `cd "$KIT_DIR"` in "init output is unchanged");
  cut out, they inherit the caller's directory, and nothing in the suite noticed. Fix: push URL, branches and tags
  removed by hand, the branch restored by a commit on top; the suite now starts in `$WORK` and fails when its own
  repository changed (Decisions).
