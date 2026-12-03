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

## The probe (CI run 46946592477, 2026-12-02)
A temporary step before the suite timed the suite's building blocks on the Windows runner, in the default temp
folder (C:) and in the runner's temp folder (D:), each with Defender's real-time scan on and off:

| Per call | C: | D: | C:, Defender off | D:, Defender off |
|---|---|---|---|---|
| `git init` + 2× `git config` | 172 ms | 150 ms | 164 ms | 152 ms |
| `cp -R` of a small repo | 40 ms | 30 ms | 38 ms | 29 ms |
| `/usr/bin/true` | 20 ms | 20 ms | 19 ms | 20 ms |
| `node -e 0` | 572 ms ² | 72 ms | 71 ms | 71 ms |
| `install.sh` in a fresh repo | 3588 ms | 3468 ms | 3426 ms | 3461 ms |

² the first node start of the job (cold cache), not the folder.

- **Defender is not the lever:** its real-time scan is already off on GitHub's Windows runners
  (`RealTimeProtectionEnabled: False` before the step switched anything).
- **The temp folder is not the lever:** C: and D: differ by a few percent.
- **What is left is the price of a process start under Git Bash** (about 20 ms for the emptiest program, about 50 ms
  for git). `install.sh` starts a few hundred processes, so it costs 3.5 s instead of 0.5 s on Linux. That price
  can only fall by starting fewer processes in the shipped scripts, which this issue does not touch.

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
- **The Windows job runs the suite in three parts side by side** (`SLICKRAILS_TESTS_SHARD=k/3`), in the same job.
  The suite is bound by process starts, not by one core, and the runner has four cores; three parts leave one core
  of headroom for the tests that wait on deadlines.
  - *Not* several Windows jobs in the matrix: branch protection requires the check `ci (windows-latest)` by name,
    every extra job pays the runner setup again, and the parts would no longer share one log.
  - *Not* leaving sections out on Windows or reusing installed repos instead of running `install.sh`: both lose
    Windows coverage (see the measurement: no single section is the problem).
  - *Not* making the shipped scripts start fewer processes: out of scope (nothing that ships changes here).
- **How a section finds its part:** biggest first, each block (a section plus the ones marked as needing it) goes to
  the part with the fewest lines so far. Lines stand in for runtime: no timing table to maintain, and a new section
  lands somewhere on its own. The closing "done" section (tally, exit code) is in every part, otherwise a part would
  end on the exit code of whatever ran last.
  - The first version placed blocks in file order. On Windows (run 47007811889) that gave parts of 481, 575 and
    977 s: the installer-heavy sections near each other in the file all landed in part 3, and lines overrate the
    cheap text checks (`workflow templates, hardened`: 127 lines, 5 s) against sections full of installer runs.
    Replayed against that run's per-section times, biggest-first gives 776/617/632 s; a weight from installer calls
    or command lines did no better (checked: 705–880 s for the slowest part).
- **Windows limit 25 minutes, not 20:** the slowest part takes about 13 minutes, and the runner varies by up to
  1.5× (see the measurement); a green run on a slow runner must not be cut off.
- **Sections are not all independent.** Run one by one in a throwaway clone (2026-12-03), 13 of 45 sections did not
  pass on their own: they use functions, variables or the test repo of the section above (`K17`, `PH_BIN`, the hook
  repo of "pre-commit", `SC`, `gj`, `RB_ON`, `DEPFIX`, the gate repos, `NODE_CI`). Such a section says
  `(needs the section above)` in its header and stays in that section's part; that gives blocks (PHP 1+2, the hook
  chain pre-commit … session-check, installer honesty 1–3 with guard round 2 and package check, …). Untangling them
  would mean rewriting large parts of the suite. Two helpers used far away from their section moved before the
  sections instead: `cfg_line` (the SLI-324 tests at the end use it) and, in (b), the gate helpers.
- **Nothing may drop out silently.** A missing variable stops a part loudly (`set -u`); a missing *function* only
  prints "command not found" and its tests vanish without a FAIL (seen for `gj`: 68 calls, 0 failures). So the
  selection test from (b) now also checks each part: no function a part calls may be defined only in a section the
  part leaves out. Counter-check: with the marker of "the guard, round 2" removed it fails with `missing: gj guard
  protect`. Further selection tests: the three parts together are exactly the whole suite, every part ends with
  "done", a wrong part (`0/3`, `4/3`, `3`, …) stops with exit 2, a red test in a part makes the run red.
- Linux and macOS run the suite unchanged in one piece. Locally nothing changes: `sh tests/run.sh` and
  `SLICKRAILS_TESTS=fast` work as before; `SLICKRAILS_TESTS_SHARD` is for CI.

## Result (CI run 47036227807 on 32db6ef, three attempts, 2026-12-03)

| Attempt | Windows job | part 1/3 | part 2/3 | part 3/3 | Linux | macOS |
|---|---|---|---|---|---|---|
| 1 | 14:51 | 14:35 | 13:25 | 13:15 | 5:24 | 7:35 |
| 2 | 14:35 | 14:20 | 13:09 | 13:13 | 6:10 | 7:16 |
| 3 | 12:35 | 12:20 | 11:13 | 11:07 | 4:45 | 7:59 |

All green on all three systems. Before: 27–30 minutes on Windows (and a 45-minute limit). The three parts run
side by side on four cores, so each part is slower than it would be alone; together they take about half the
time of one run. Linux and macOS run the suite as before (their time is the suite plus the runner).

## Where it lives
- `tests/run.sh` — `kit_repo_state` and `cd "$WORK"` after the preamble, the comparison in "done", its tests in the
  section "the suite leaves the repository it lives in alone"
- `tests/run.sh` — the preamble (`SLICKRAILS_TESTS_SHARD`), the `(needs the section above)` markers, the tests in the
  section "test selection"
- `.github/workflows/ci.yml` — step "Test suite (three parts side by side)" and the time limits of the jobs

## How to test it
1. `sh tests/run.sh` and `SLICKRAILS_TESTS=fast sh tests/run.sh` locally: green, same tests as before.
   `SLICKRAILS_TESTS_SHARD=2/3 SLICKRAILS_TESTS_PLAN=1 sh tests/run.sh` lists the sections of part 2.
2. CI: the Windows job of a non-draft PR; its duration is on the run page.

## Limits & open items
- A new section that uses a *variable* or the test repo of the section above must say `(needs the section above)`
  in its header; if it does not, it can land in another part and fail there on Windows CI only (red, not silent).
  Missing functions are caught by the selection test.
- The parts are balanced by line count, not by runtime. If one part grows clearly slower, move or split a section.
- Tests with a short stop-gate deadline (`SLICKRAILS_STOP_DEADLINE_MS`) depend on the runner's load: the time before
  the checks counts too. Where a test needs the check to really run, the deadline is 4–10 s; `st-timeout-red` and
  the process-tree tests keep 200–300 ms, which is right for them (they must end in a block anyway).
- The own-repository check does not see a branch or tag set on a commit that already existed, a test that checks a
  branch out in a worktree of its own, commits on branches other than the checked-out one, `branch.*` config or the
  stash (see Decisions). Still red by mistake: another session that, during the run, makes a new commit and puts a
  new tag, or a branch it does not check out, on it (the message names the ref).

## History
- 2026-12-02: created (SLI-317), measurement from the main CI logs
- 2026-12-03: the first runs with three parts were green once (16:41), then red three times on Windows, each time
  one deadline test (`st-deadline-green`, two session-check tests). Cause: with 200–300 ms, git status and the state
  key on a runner busy with three parts used up the deadline before the check started. Reproduced with a git that
  takes 0.2 s per call; deadlines of those tests raised to 4–10 s, test added. The same runs showed the parts unequal
  in file order (481/575/977 s) → biggest first (Decisions). Lead's review: `path_without` reused its launcher
  folder (counter raised in a subshell) → `mktemp -d`; the helper `ps()` of the SLI-322 tests shadowed the real
  `ps` → `pr_size`, plus a test that no helper is named like a program.
- 2026-12-03: the own-repository check turned a pre-push red because another session created a branch and committed
  on it during the run. Branches checked out in another worktree no longer count (Decisions)
- 2026-12-02: macOS jobs cut off at 15 minutes without a log. Cause: no runner yet (the wait counts towards the
  limit), not a hang in the suite. Job limit 30 minutes, test step 12 minutes (Decisions)
- 2026-12-03: a macOS job still waiting for its runner was cancelled after 15 minutes in a run where Windows went
  red. Likely cause: the matrix cancelled it (fail-fast was on by default). `fail-fast: false`: every run now shows
  all three results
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
