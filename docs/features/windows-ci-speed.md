# Windows CI: the test suite well under 20 minutes

**Status:** active · **As of:** 2027-01-02 · **Built by:** the maintainer with Claude Code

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

## Measured again (SLI-340, 2026-12-03)
SLI-340 asked: the Windows run is at 29:03 of 30 minutes again (PR 52) and blocks release 1.7.0; back under 20, and
stay there as the suite grows. Rebalance or go to four parts, whichever the measurement says.

Run 47183091695 on a5c3215 (1251 tests, three parts side by side in one job), same method as above:

| Part | Ends after | Most expensive sections (s) |
|---|---|---|
| 1/3 | 29:40 | package check 390, self-check SLI-309 301, installer honesty round 2 282, round 3 201, round 1 199 |
| 2/3 | 28:38 | gate round 2 (with the benchmark after it) 367, stack added after init 272, PHP CI 209, installer 187 |
| 3/3 | 21:43 | stack detection 401, CI for several stacks 190, session-check round 2 135, Node CI template 125 |

Together 80 minutes of part time, up from 64 on 7519306 (1107 tests). No single section is the problem, the whole
suite got slower. Lines predict runtime badly (installer honesty round 2: 52 lines, 282 s). Even perfectly balanced,
three parts would end at ~27 minutes. Four parts would be ~20 if a fourth part cost nothing, but on 4 cores it does:
the suite is process starts, so parts on one runner slow each other down. On 12-02 the whole suite alone took 1200 s
for 844 tests (1.4 s a test); three parts side by side spent 2.5 to 3.8 s a test.

## Measured again (SLI-357, 2026-12-06)
SLI-357: Windows parts took 18, 12, 5, 7, 3 and 17 minutes on PR 68 (run 47672041972, commit 986badf, six parts by
lines); on PRs 65 and 69 part 1 hit the 25-minute job limit with no failing test. Goal: no part above ~15 minutes,
aim ~12. Method as above (log lines are stamped, a test's time is the gap to the previous PASS/FAIL), the section of
each line found by running the same part locally with a marker after every header and matching test names.

| Part (by lines) | Job | Test steps | Sections that cost most (s) |
|---|---|---|---|
| 1/6 | 18:36 | 1106 s | package check 404, guard round 2 242, honesty round 2 193, round 3 144, honesty 123 |
| 2/6 | 12:45 | 750 s | stack added after init 186, PHP CI 161, installer 133, PHP 1 106 |
| 3/6 | 5:49 | 334 s | adapters 64, contract 49, ai-review 47 |
| 4/6 | 7:40 | 447 s | init's next steps 128, local gate 97, shipped files 66, Codex parity 63 |
| 5/6 | 3:34 | 206 s | hooks against false green 92, small fixes 60 |
| 6/6 | 17:27 | 1034 s | stack detection 282, self-check 265, hooks PATH 256, CI for several stacks 91 |

64.6 minutes of part time over six parts: 10.8 on average, but 18.4 for the slowest. Two causes. (1) Lines predict
badly: the 242 lines of "the guard, round 2" cost as much as the 424 of the package check; every `gj` line of the
bash-guard tests is one `jq`, one `sh` and more, 1.3 s each on Windows (376 of them in part 1: 490 s, against 1.9 s
for a test of the rest). (2) Part 1 was one block: installer honesty, round 2, the guard round 2, the package check
and round 3 were chained by `(needs the section above)`, 1106 s that no assignment of whole blocks can split. The
chain existed because the package check and round 3 call `protect` and read `$PR_OUT`, `$RB_ON` … which the first
honesty section set up (a gh stub, a repo, three variables). PR 69 (run 47681904833, with 36 more guard tests): parts
2, 4, 6 took 13:03, 10:30, 15:28 as jobs, part 1 was still running when this was written.

## Decisions
- **Current (2027-01-02): ten parts, each a job on its own runner** (`windows part k/10`,
  `SLICKRAILS_TESTS_SHARD=k/10`). Measured from the part logs the suite takes about 7400 s on Windows, over 15 minutes
  per part with eight, and with eight one part ran past the 25-minute limit. The replay of the commands 1.9.0 blocks
  is split into two sections of 256 rows each, so no single section or chain is heavier than one part. The weights in
  `tests/section-weights` come only from measured CI runs, never extrapolated. The collector wants each part's own
  result besides the matrix result, so a part that never got a runner or was cancelled turns `ci (windows-latest)`
  red. `tests/run.sh` fails a part estimated above 15 minutes. The items below on six parts are the earlier state,
  kept for the reasoning.
- **Earlier: six parts, each a job on its own runner** (SLI-340; `windows part k/6`, `SLICKRAILS_TESTS_SHARD=k/6`). Neither
  rebalancing nor a fourth part on the same runner gets under 20 (above). On their own runner the parts do not share
  cores. The repository is public, so the extra runners cost no minutes.
- **Earlier: six, not four or five, still split by lines** (lead's goal: the slowest part under 15). First try, four by lines
  (run 47208807219): parts 19:05 · 15:32 · 11:05 · 10:57 (job time with setup), 56:40 together. A part on its own
  runner was ~30 % faster than side by side, not 2× as guessed. Part 1 carried 34 % of the time: lines say little.
  Simulated with the measured section times: by lines, five parts leave the heaviest at 25 % (~14.5–15.5 min),
  six at 22 %. 22 % is the floor anyway: installer honesty 1–3 and the package check are one chain of
  `(needs the section above)` sections, ~13 minutes on one runner. Splitting by measured time would reach that floor
  with five parts too, but needs a timing table to keep current; six parts by lines is one number. Growth goes into
  more parts, not into the limit; below ~13 minutes only splitting that chain helps.
- **Weights by measured seconds, and the chain cut in two** (SLI-357). `tests/section-weights` holds seconds per
  section (key = a part of the header line, like the slow list); the sharder weighs a block by their sum and a section
  without an entry by its lines at the table's average seconds per line, so a new section needs no entry to land in a
  part. An entry that matches no section, or two, stops the run (exit 2), so an outdated table cannot hide. The
  protection helper (`protect_setup`: gh stub, repo, `protect`, `$RB_ON`/`$RB_OFF`) moved into the head, the package
  check lost its `(needs the section above)`: block A = honesty, round 2, guard round 2 (~560 s), block B = package check
  + round 3 (~550 s). Rejected: splitting by file order or a fourth guess at line weights (the chain is the floor, see
  above); splitting "the guard, round 2" further (its `gj` helper is defined in round 2). Result by the table then: six
  parts of 11.4–11.5 minutes of test time each (job ~1 minute more); five parts would be 13.7, seven 9.8. (Earlier
  state; the table was measured again since, see the current decision above.)
  `SLICKRAILS_TESTS_SHARD=k/n SLICKRAILS_TESTS_PLAN=time` prints the estimate for part k.
- **The required check keeps its name.** A job `windows` (it runs on Linux, in seconds) collects the parts. It is
  named like `ci`, `name: ci` with a matrix of one (`os: [windows-latest]`): running, GitHub reports
  `ci (windows-latest)`; skipped in a draft, plain `ci`, as the skipped `ci` matrix does. The first version had the
  fixed name `ci (windows-latest)`: in a draft it was reported under that name as skipped, GitHub counts that as
  passed, and after "ready" on the same commit the PR was mergeable until the parts ended (review of PR 54). It runs
  with `if: always()` and is green only when `needs.windows-part.result` is `success` and every part reports
  `success` as its own output (since 2027-01-02). GitHub counts a skipped required
  check as passed, so a failed, cancelled or skipped part must turn it red, not skip it. A draft skips it like the
  other jobs (the same condition; the concurrency group with the draft state applies to the whole workflow). The part
  jobs use platform-specific names because `slickrails protect` requires every check named `ci (…)`.
- **Three macOS parts, each on its own runner** (SLI-349). Successful macOS runs took 6:54 to 11:13 in the results
  below. On PR 63 the test step reached 15:00 and was cancelled with every test reported so far green. Three parts
  average 5 minutes for the work completed by that cutoff if evenly split. The sharder balances by lines, so the
  slowest part can take longer. The 15-minute step limit leaves room for imbalance and growth, and the 30-minute
  job limit leaves room for setup and the runner waits previously observed at around 10 minutes. Actual shard
  durations await a GitHub run. The collector uses the Windows pattern to preserve `ci (macos-15)` and the draft
  behavior. It also requires a success output from each shard. GitHub Actions has been reported to return a
  successful matrix result when a shard is cancelled before a runner picks it up.
  [GitHub Community report](https://github.com/orgs/community/discussions/211624)
- **Before (SLI-317): three parts side by side in the one Windows job.** Separate jobs were rejected then because of
  the check name (solved by the collector) and setup per job (~1 minute, small against the contention).
- Not leaving sections out (loses coverage), not fewer processes in shipped scripts (out of scope).
- **Biggest block first, to the part with the least weight** (SLI-357: the weight is measured Windows seconds from
  `tests/section-weights`, lines only for a section the table lacks; before, the weight was the line count, "no timing
  table to keep"). File order gave 481/575/977 s. "done" (tally, exit code) is in every part.
- **A red or dead part makes the Windows check red:** since SLI-340 through the collector (above); before, the
  side-by-side step wrote each part's exit code and was tested with a stub suite.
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
- **Time limits:** a Windows part gets 25 minutes (estimated at 15 at most, runner varies 1.5×). A macOS part gets 30 for
  the job and 15 for the test step. Both set `fail-fast: false`, and both collectors have a 5-minute limit. The Linux
  job keeps its 15-minute limit.

## Result (CI run 47097176854 on 7519306, 1107 tests, 2026-12-03; test step, Windows job in brackets)
| Run | Windows | part 1/3 · 2/3 · 3/3 | Linux | macOS |
|---|---|---|---|---|
| PR, attempt 1 | 17:28 (17:39) | 15:29 · 17:25 · 13:38 | 7:13 | 10:02 |
| PR, attempt 2 | 16:35 (16:47) | 14:26 · 16:33 · 12:32 | 5:18 | 6:54 |
| main 323a6b2 / 417b548 | cut off at 45:00 / 44:34 | – | 6:55 / 5:52 | 9:21 / 9:20 |

## Result SLI-340 (job time with setup; the check `ci (windows-latest)` ends right after the slowest part)
| Run | Parts | slowest | Linux | macOS |
|---|---|---|---|---|
| 47208807219, four parts (82a092c) | 19:05 · 15:32 · 11:05 · 10:57 | 19:05 | 7:12 | 10:57 (2nd attempt) |
| 47233823036, six parts (4e95045, 1264 tests) | 12:57 · 9:08 · 7:15 · 7:13 · 5:42 · 5:11 | 12:57 | 7:19 | 11:13 |

## Where it lives
- `tests/run.sh` — preamble (selection, parts, `GIT_ALLOW_PROTOCOL`, own-repository snapshot), sections "test
  selection" and "the suite leaves the repository it lives in alone", the check in "done"
- `tests/section-deps.awk` — the static check for hidden dependencies between sections (SLI-336)
- `.github/workflows/ci.yml` — jobs `windows-part` and `macos-part`, their collectors `windows` and `macos` (the checks
  `ci (windows-latest)` and `ci (macos-15)`), and the time limits

## How to test it
`sh tests/run.sh`, `SLICKRAILS_TESTS=fast sh tests/run.sh`; `SLICKRAILS_TESTS_SHARD=2/3 SLICKRAILS_TESTS_PLAN=1 sh
tests/run.sh` lists part 2; `awk -f tests/section-deps.awk tests/run.sh` lists hidden dependencies (exit 1 if any).
`SLICKRAILS_TESTS_SHARD=2/6 SLICKRAILS_TESTS_PLAN=time sh tests/run.sh` prints the estimated seconds per section of part 2
and its total. **How to measure** (when a part drifts or after big new sections): take the Windows part logs of a CI
run (`gh api repos/<owner>/<repo>/actions/jobs/<id>/logs`) and the plan of each part (`SLICKRAILS_TESTS_SHARD=k/10
SLICKRAILS_TESTS_PLAN=1`). Match each PASS/FAIL/SKIP line to its section by the test's literal name in `tests/run.sh`
(`ok "..."`, `gj ... "..."`), in plan order. A section's seconds run from the last test of the section before it (the
first section of a part: from the start of the test step) to its own last test; the last section of a part runs to the
tally line. This counts work a section does before its first test (a replay that reports once at the end) for that
section. A section with no test in the log has no own time: leave it out of the table (it goes by its lines) and name it
in the table's header as an estimate. Only measured runs, never extrapolated: the guard's timing tests also print a
`TIME` line with each call's milliseconds.
CI: the jobs `windows part 1/10` to `10/10` and `macOS part 1/3` to `3/3` of a non-draft PR each show their own duration.
The workflow tests in `tests/run.sh` check the Windows and macOS matrices and run both collector steps against
success, failure, cancellation, and skip results. They also verify that a missing, cancelled, skipped or failed part
output fails a successful matrix result, on Windows for each of the ten parts.

**A red or cancelled part: wait or cause?** Look at the job first (`gh api repos/<owner>/<repo>/actions/runs/<run>/jobs`):
a part with 0 steps and an empty `runner_name` never got a runner. Both times this was seen, such a job was
cancelled after 15 minutes of waiting, with no log (`BlobNotFound`), and no test ran: that is a runner wait, and
re-running the failed jobs is fine. A part that has steps ran: find the cause in its log before anything is
re-run, and never raise a time limit to make it pass.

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
- Parts are balanced by the weights of `tests/section-weights` (SLI-357), measured once, on Windows: they age. A big
  new section or one with many process starts (`gj` lines) skews a part until the table is refreshed; the suite fails
  a part estimated above 15 minutes. Sections not in the table are weighed by lines (a guess). The floor is the
  biggest block by the table (`SLICKRAILS_TESTS_PLAN=time` shows the estimate per part).
  `section-deps.awk` does not see what a block leaves in the test repo or current directory: the package check now
  runs alone in a part, with its own `protect_setup`; a leftover it silently relied on would show as a red part.
- The collector is red when the run is cancelled (a newer push): that only marks the superseded commit.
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
- 12-03, SLI-340: the test step took 29:03 on PR 52 and was cut off at 30 in the next run; suite at 1251 tests,
  parts 29:40/28:38/21:43 side by side → part jobs on their own runners, collector `ci (windows-latest)`;
  static tests for the names, the draft condition and the collector's verdict. Four by lines left part 1 at 19:05
  (CI on PR 54) → six. Review: the collector's fixed name was reported as a skipped `ci (windows-latest)` in a draft,
  which passes the required check → `name: ci` with a one-entry matrix (skipped it reports `ci`), test.
- 12-06, SLI-349: PR 63's single macOS test step ran out of its 15-minute budget before the full suite finished →
  three shard jobs and a collector that keeps the required name `ci (macos-15)`. Tests cover shard wiring and the
  collector's name and verdict.
- 12-06, SLI-357: Windows parts 18/12/5/7/3/17 minutes (PR 68), part 1 cut off at 25 on PRs 65 and 69 → measured per
  section, one 1106-second chain and lines that mispredict the bash-guard tests → weight table, balance by seconds,
  package check split off the chain (protection helper moved to the head); tests: weights decide, a section missing
  from the table lands in a part, an outdated or ambiguous entry stops the run, no part estimated above 15 minutes.
  Found while splitting: a comment `(guard with …)` in the package check read as a call of `guard` (defined in
  another block) by the selection test → reworded.
- 2027-01-02: Windows parts 1 and 2 ran past the 25-minute limit on the guard rework (and part 1 already took 24
  minutes on main) -> cause: the weight table was a month old; measured again from the part logs, the suite takes
  about 6750 s on Windows (the installer-honesty round 2 alone about 1040 s instead of the 240 in the table), so six
  parts would be about 19 minutes each, and a slow runner crosses 25 -> fix: eight parts; the collector now also wants
  each part's own result, as on macOS, so a part that never got a runner or was cancelled cannot leave `ci
  (windows-latest)` green. Eight parts alone do not shorten part 1: the chain installer honesty -> round 2 -> the
  guard, round 2 still lands in one part and the table still holds the old weights. The guard rework splits that chain
  and brings the measured weights; with both, each part is estimated at about 14 minutes. The 15-minute estimate test
  stays. Tests: eight parts hold every section once and the tally; the collector is red for a missing, cancelled,
  skipped or failed part, or a ninth one.
- 2027-01-02: Windows part 6 of 8 ran past the 25-minute limit on main after the guard rework (20:54 on its PR) ->
  cause: one test replays all 512 commands 1.9.0 blocks (tests/fixtures/guard-blocks-1.9.0.tsv) and took 729 s alone;
  the weight of its section had been extrapolated from the tests before it (460 s for a section that measured about
  1350 s), because the measuring run stopped before it -> fix: the replay in two sections of 256 rows, each with its
  own repo and guard copy (the first checks the fixture holds exactly 512 different rows, each half wants exactly 256,
  so a missing, added or doubled row turns red); ten Windows parts; weights only from measured CI runs, not
  extrapolated.
- 2027-01-02 (later): on the ten-part run, the guard's timing checks went red on Windows at exactly their limits (5 s
  of 5, 9 s of 9), measured in whole seconds -> cause: a guard call with an install command takes about 4.3 s on a
  Windows runner (package check stubbed), and whole seconds cannot tell 4.1 from 5.0 -> fix: the checks time in
  milliseconds and print a TIME line per call; the limits stay. The check that the package check and the new scan run
  side by side compares within the same run instead of against a fixed time: the same command with nothing slow (the
  guard's own time), each slow part alone, and both; both must be 2 s below the two one after the other (alone + alone
  - own time). Mutations: run one after the other, also with 2 s more own time (as on Windows): red; side by side with
  2 s more own time: green. The weights come from the measured ten-part run, the method is under How to measure.
- 2027-01-02 (docs): the Decisions named six parts as current -> the current decision (ten parts, the replay in two
  halves, weights from measured runs, each part's own result in the collector) comes first, the six-part items are
  marked as the earlier state; numbers brought up to date.
- 2027-01-02: macOS part 2/3 was cancelled at exactly 15 minutes with no log, at 09:18 on the ten-part PR's first run
  and again at 12:33 on main after the merge (CET) -> cause: both jobs had 0 steps and no runner (started at
  the time they were created); the other macOS parts had waited 5 to 10 minutes for one, so GitHub gave up waiting,
  the tests never ran -> no code change: the rule "0 steps and no runner = wait, re-run; steps = find the cause" is
  under How to test it.
