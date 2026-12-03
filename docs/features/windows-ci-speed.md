# Windows CI: the test suite well under 20 minutes

**Status:** active · **As of:** 2026-12-03 (SLI-336) · **Built by:** the maintainer with Claude Code

## The ask (plain language)
SLI-317: the kit's test suite (`tests/run.sh`) takes 27 to 30 minutes on Windows (Git Bash) in CI, about 4 on
Linux. With the PHP tests of SLI-305 it hit the 30-minute timeout; PR #33 raised it to 45 as a stopgap. Goal: the
Windows run well under 20 minutes, without Windows-only bugs going unnoticed. Measure first, then pick the lever.
Nothing may drop out silently, Linux and macOS must not get slower, `sh tests/run.sh` and `SLICKRAILS_TESTS=fast`
work as before. Then lower the Windows timeout again. Only the tests and the CI of this repo change.

## Measured (2026-12-02)
Method: the main CI logs stamp every line; a test's time is the gap to the previous PASS/FAIL, summed per section.

| Section (run 67e0e67) | Tests | Windows (s) | Linux (s) |
|---|---|---|---|
| stack and package manager detection (SLI-190) | 72 | 118 | 13 |
| package check (slopsquatting) | 75 | 105 | 10 |
| PHP/Laravel adapter, part 2: CI | 52 | 90 | 35 |
| installer honesty round 2 + the guard round 2 | 111 | 89 | 5 |
| stack added after init (SLI-304 part 2) | 17 | 69 | 9 |
| **Whole suite** | 844 | **1200** | **224** |

No single section is the problem: the biggest is 10 % of the run. The cost is process starts, not waiting: sections
that wait are 2–3× slower than on Linux, those with many short commands 7–18×; the runner itself varies up to 1.5×.
A probe on the runner: Defender is already off, the temp drive differs by a few percent, a process start costs
20–50 ms, `install.sh` 3.5 s instead of 0.5 s.

## Decisions
- **Three parts side by side in the one Windows job** (`SLICKRAILS_TESTS_SHARD=k/3`; four cores, one left for the
  deadline tests). Not more matrix jobs (the required check is `ci (windows-latest)` by name, each job pays setup
  again), not leaving sections out (loses coverage), not fewer processes in shipped scripts (out of scope).
- **Biggest block first, to the part with the fewest lines:** lines stand in for runtime, no timing table to keep.
  File order gave 481/575/977 s. "done" (tally, exit code) is in every part.
- **A red or dead part makes the step red**, and the log names each part's exit code. Under GitHub's `bash -e` a red
  part used to end its group before writing its code; `|| P=$?` keeps it. Tested with a stub suite.
- **Sections that need the one above** say `(needs the section above)` and stay in its part. Helpers used far away
  (`cfg_line`, `path_without`, `wf_step`, `YAML_PARSE`, the gate helpers) sit before the sections.
- **Nothing drops out silently:** a missing variable stops a part (`set -u`); a test checks that no part calls a
  function only a left-out section defines (also `if fn`, `! fn`, `VAR=x fn`, `$(fn)`), that the parts together are
  the whole suite, and that a red test in a part makes it red.
- **The suite keeps out of its own repository:** git in it reaches local paths only (`GIT_ALLOW_PROTOCOL=file`, a
  push to https or ssh is refused), it starts in `$WORK`, and "done" fails if local config or HEAD changed or a new
  branch or tag points to a commit made during the run. What other worktrees do meanwhile does not count.
- **Long stop-gate deadlines only on Windows:** on a loaded runner git status alone used up 300 ms, so the check never
  started; Git Bash gets 4–10 s. Linux and macOS keep 200–300 ms, the long values cost them ~12 s per run.
- **Hidden dependencies between sections are found without running the suite (SLI-336):** `tests/section-deps.awk`
  reads `tests/run.sh` once and names every section that reads a variable or calls a function that only another,
  unmarked block sets (a block = a section plus the ones marked `(needs the section above)`). What the head before
  the first section sets counts everywhere; what a head helper sets, reads or calls (`kit17` sets `$K17`) counts where
  the block calls it, so moving a helper up cannot hide a dependency. A block that reads `$X` before it sets X itself
  is named too when another block sets X (the line that reads it does not see the later assignment). Not uses: `'...'`, `\$X`, quoted here-documents, comments, `X=1 cmd`. It runs in "test selection" of every
  `sh tests/run.sh` (so pre-push and CI too). Chosen after measuring the alternative, each part once on its own:
  that is a second full run (see the table below), the static check takes 0.3 s and also catches what lands in the
  same part only by luck today. On the suite before PR 49 it names exactly the `$K17` that broke part 3.
- **Time limits:** Windows 30 minutes (slowest part ~17.5, runner varies 1.5×). macOS 30 for the job, 15 for the test
  step (it takes 7–10): macOS jobs often wait ~10 minutes for a runner, and that wait counts. `fail-fast: false`.
  The expression's last branch is 30 and Linux names its 15 (SLI-336): a macOS job still waiting for a runner was cut
  off after exactly 15:00, probably by that last branch while `matrix.os` was not resolved (not proven).

## Result (CI run 47097176854 on 7519306, 1107 tests, 2026-12-03; test step, Windows job in brackets)
| Run | Windows | part 1/3 · 2/3 · 3/3 | Linux | macOS |
|---|---|---|---|---|
| PR, attempt 1 | 17:28 (17:39) | 15:29 · 17:25 · 13:38 | 7:13 | 10:02 |
| PR, attempt 2 | 16:35 (16:47) | 14:26 · 16:33 · 12:32 | 5:18 | 6:54 |
| main 323a6b2 / 417b548 | cut off at 45:00 / 44:34 | – | 6:55 / 5:52 | 9:21 / 9:20 |

## Where it lives
- `tests/run.sh` — preamble (selection, parts, `GIT_ALLOW_PROTOCOL`, own-repository snapshot), sections "test
  selection" and "the suite leaves the repository it lives in alone", the check in "done"
- `tests/section-deps.awk` — the static check for hidden dependencies between sections (SLI-336)
- `.github/workflows/ci.yml` — step "Test suite (three parts side by side)", the time limits

## How to test it
`sh tests/run.sh`, `SLICKRAILS_TESTS=fast sh tests/run.sh`; `SLICKRAILS_TESTS_SHARD=2/3 SLICKRAILS_TESTS_PLAN=1 sh
tests/run.sh` lists part 2; `awk -f tests/section-deps.awk tests/run.sh` lists hidden dependencies (exit 1 if any).
CI: the Windows job of a non-draft PR.

## Limits & open items
- A section using a variable or function of another unmarked one is named by `section-deps.awk`. Not seen: a section
  that only uses the test repo, files or current directory the one above left (no variable involved), names built
  at run time (`eval`, `"$VAR"` as a command), a variable set in a subshell, and a bare name in arithmetic
  (`$((N + 1))` without `$`; `$(($N + 1))` is seen). Order inside a block counts for plain lines only: a function the
  block defines is assumed to run after the block's assignments. Such a section still fails in its part (red, not
  silent) and needs the marker.
- The `no-part-tag` flake (a part's line missing from the Windows step's log once, with four suites running at once,
  2026-12-03) did not come back: 0 of 750 stub runs of the step under CPU and process-start load (12× `yes`, 6
  fork loops). Left as is until it can be shown red; the step's verdict comes from the exit-code files anyway.
- Parts are balanced by lines, not runtime; part 2/3 ends 2–4 min after the others (rebalancing: its own topic).
- The own-repository check does not see a branch or tag set on a commit that already existed, or commits on branches
  another worktree has checked out.

## History
- 12-02: created. Single sections run from the kit's worktree pushed to this PR's branch and set a push URL (they
  inherit the caller's directory) → start in `$WORK`, check the repository in "done". `fast` broke off (SLI-324
  helpers in a left-out section) → helpers moved up. macOS cut off at 15 min → runner wait, limits 30/12.
- 12-03: deadline tests red on the loaded Windows runner → longer deadlines, later Windows only; `path_without`
  reused its folder → `mktemp -d`; `ps()` shadowed `ps` → `pr_size`; a red Windows cancelled macOS → `fail-fast`.
- 12-03, review: SLI-309 and SLI-306 used helpers of other sections → moved up; a red Windows part's code was lost
  under `bash -e`, untested → fixed, test; the check did not stop pushes → `GIT_ALLOW_PROTOCOL=file`.
- 12-03, SLI-336: after merges, parts broke on `$K17`, `$NODE_CI` and `ms_yaml` from sections in other parts; the
  plan test only checked that every section runs once → `tests/section-deps.awk` in the suite (finds the old `$K17`
  case, current suite clean). Header size test passed for two non-PNGs → requires a real PNG size. Job limit default
  15 → 30, Linux 15 by name.
- 12-03, SLI-336 review: a head helper that read a section's variable or called a section's function went unnoticed
  (exactly the fix "move the helper up") → what head helpers read and call counts in the calling block, test. A block
  reading `$RC` before its own `RC=` passed when another block set RC → named, test. Found on the way: a `$(...)` in an
  unquoted here-document left the parser one level deep until the next section header (in the head: `nojq_setup`'s
  `for F` was not seen as an assignment) → read as a whole.
- 12-03, PR 53 marked ready: two runs at once (a push still as draft, `ready_for_review`) shared one concurrency
  group; the draft run, whose job is skipped, cancelled the real one, so no CI ran → the group includes the draft
  state (`ci-<ref>-draft-<true|false>`), a newer push still cancels an older run of the same state; test.
