# Hook correctness: pushed-SHA guard, .env renames, exact review verdict

**Status:** active · **As of:** 2027-01-02 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
Improvement plan, point 2, from the Codex audit and Claude's cross-check: three proven gaps in the Git hooks
and the review wrapper. "green before push" did not describe what was pushed; renaming a file onto `.env`
slipped past the secret-file block; a reviewer answering `VERDICT: PASS but actually FAIL: …` counted as PASS
and a crashed or garbled review disappeared silently.

## Decisions
- **pre-push reads the stdin ref tuples** and blocks when the pushed commit is not HEAD or when tracked files are uncommitted (decision E4). Deletions are skipped, tags are peeled to their commit. Rejected: an isolated checkout per pushed SHA with dependency install — minutes per push, the guard closes the proven case in ~30 ms.
- **pre-commit** looks at destination paths (`ACMRT`, `-z`), so renames and type changes onto `.env*` are blocked.
- **ai-review.sh**: with `jq`, `claude -p --output-format json --json-schema` returns the verdict as a schema-checked field (`--max-turns 3`); without it, or from a CLI that returns no structured output, the first line must be exactly `VERDICT: PASS|FAIL`. Everything else is an `ERROR` line, never a PASS. Per decision E3 a failed or invalid review warns and lets the push proceed (`REVIEW_ON_ERROR="warn"`, default) or blocks it (`"block"`). Rejected: fail-closed by default (a network or login hiccup would train people to bypass the hook).
- **Self-review round 1** (fresh reviewer on `e7d9018`, findings reproduced first, then): untracked files now count as "dirty" (a new test file nobody added is exactly the "green locally, red in CI" case); tag pushes on older commits only note instead of blocking (releases are tagged on older commits), branches other than HEAD stay blocked ("one branch at a time"); `ai-review.sh` has a deadline (`REVIEW_TIMEOUT`, default 120 s, watcher process because macOS has no `timeout`) and exits 3 for "unreviewed" so pre-push says "AI review did NOT run" instead of "All green"; `REVIEW_ON_ERROR` is case-insensitive and unknown values mean block; `.env` matching is case-insensitive; FAIL without findings and reviewer stderr are shown.
- Rejected in that round: `.envrc`/other secret file names (pre-existing scope, not point 2); `grep -z` for filenames with newlines (only a false positive, not portable); removing the explicit zero-SHA branch (clarity); fixing the template's file mode (install.sh chmods; pre-existing); handling a leading blank line or markdown fence in the text protocol (fails safe as ERROR); prompt-injection that semantically persuades the model (inherent, not testable without model runs — unverified).
- Removed the duplicated performance sentence from the review prompt.
- `.githooks/pre-push` is this repo's own variant and was not touched; `.githooks/pre-commit` and `.slickrails/ai-review.sh` are synced with the templates.

## Where it lives
- `templates/hooks/pre-push` — stdin guard · `templates/hooks/pre-commit` — destination paths · `templates/ai-review.sh` — verdict protocol
- `install.sh` — writes `REVIEW_ON_ERROR="warn"` into new `config.sh`
- `tests/run.sh` — hook edge cases and the review protocol with stub reviewers (text and structured)
- `tests/benchmark/cases/{pc-rename-env,pp-red-head-green-worktree,rv-pass-but-fail}` — known-miss markers deleted

## How to test it
1. `sh tests/run.sh` — expect 56 passed (incl. the benchmark L1 check).
2. `sh tests/benchmark/run.sh` — expect `caught 7/10 faults, false positives 0/8 controls, known-miss 3`.
3. `env BENCH_MODEL=<model id> BENCH_AI=1 sh tests/benchmark/run.sh --layer L2` — the real `claude` through the structured-output path.

## Limits & open items
- An up-to-date push never calls the hook (git sends no refs) — nothing to check then.
- The dirty-tree rule can block a push with unrelated uncommitted or untracked files; the message lists them and names the fix, `SLICKRAILS_SKIP=1` is the documented exception. Ignored files are not looked at (an ignored `.env` can still influence local tests).
- Every pushed branch must point to HEAD (only HEAD is checked), so a push of several branches, `git push --all`
  included, is blocked when any of them points elsewhere; with the AI review on, the targets must also share one
  review base and hold no reset (below). Non-commit objects (blob tags) are skipped. Windows Git Bash / CRLF is untested. Without `jq` only the text protocol runs, and the structured-output tests in `tests/run.sh` are skipped.
- One push to several branches gets one review, so with the AI review on they must share one base: targets with
  different bases (a new branch next to an existing one included) or a reset among them are blocked, "push the
  targets one at a time". Without the AI review such a push goes out; tags and deletions do not count.
- commit-msg reads the comment prefix as current git does. Before git 2.45 `core.commentString` is ignored by git,
  the hook still reads it.
- Waiting for Codex acceptance: nothing in this point touches Codex hooks; the Git hooks apply to Codex sessions too, which is not verified under a Codex run.

## History
- 2026-10-20: created (plan point 2). Benchmark L1 4/10 → 7/10 faults, 0/8 false positives.
- 2026-10-20: found while self-reviewing plan point 3: the review deadline used a watcher process (`sleep $REVIEW_TIMEOUT`) that outlived every review (one orphaned `sleep 120` per push) → `ai-review.sh` now polls the reviewer (TERM, then KILL) and leaves nothing behind; test "a finished review leaves no watcher process behind".
- 2026-10-20: symptom: the Stop hook turned red on "REVIEW_ON_ERROR=block turns an invalid answer into a block" right after `install.sh` started writing `REVIEW_ON_ERROR="warn"` into `config.sh` → cause: sourcing `config.sh` overwrote an exported `REVIEW_ON_ERROR` → fix: the exported value wins over the config (one-off override), suite back to 45 passed.
- 2026-10-21: incident during the 1.3.0 release push. Symptom: `git push` from a linked worktree ran the kit's suite through pre-push, and the suite's `git init` / `git commit` / `git push` landed in the REAL repository: `core.bare=true`, a test identity (`slickrails Tests`) that then authored real commits, test branches and tags, fake push URLs, and test commits pushed to the real GitHub remote (`main`, two branches, two tags). Cause: git exports `GIT_DIR` (and friends) to hooks, and `run_check` passed them on to `CHECK_TEST`; every git command in a check then addressed the hook's repository instead of the one it created. The kit's other layers did not catch it because the push that was blocked had already done the damage while running its checks. Fix: `run_check` (pre-push) and the staged lint (pre-commit) run without those variables; `tests/run.sh` clears them at the top. Test (red first, with the old hook: `user.name=leak-probe, core.bare=true`): "pre-push: checks run without git's hook environment".
- 2026-10-22 (PR #13, Windows): a structured review verdict read with jq on Windows was "PASS\r" and therefore an ERROR → `\r` is stripped from jq's output in `ai-review.sh` (test with a CRLF jq stand-in, red first). The Bash guard already coped with CRLF; a test keeps it that way.
- 2026-10-29: symptom: "pre-commit: blocks staged secret" red on a machine with gitleaks 8.30 (green in CI, which has no local gitleaks) → cause: with gitleaks installed the hook skipped its own patterns, and gitleaks judges by entropy, so a low-entropy `sk-…` key passed → fix: the patterns always run, gitleaks on top; test "a key gitleaks lets through is still caught by the patterns" (gitleaks stub, red on every machine before the fix).
- 2026-11-12 (1.6.0): deleting a remote branch ran the whole suite and the AI review (the deletion was skipped in the
  ref loop, the checks below it ran anyway; seen while cleaning up six merged branches, about 3 minutes each) →
  a push of nothing but deletions exits before the checks. And the suite ran twice for one state (Stop gate, then
  pre-push) → pre-push reads and writes the Stop gate's record of the last green tree + commands
  (`.git/slickrails-last-ok`); only with a clean tree and without a separate `CHECK_SESSION`.
- 2026-12-03 (SLI-323, external review of 2 December): six more places where a hook said green for something it did
  not check.
  - A5: the Stop gate ran `T && S`; a `CHECK_TEST` ending in `|| true` turned a red typecheck green, and that green went
    into the cache pre-push trusts → both run `( T ) && ( S )`; the changed text changes the cache key, so old entries
    no longer count.
  - A12: `status.showUntrackedFiles=no` hid untracked files from the Stop gate and pre-push, and a failing `git status`
    read as a clean tree in pre-push → `--untracked-files=normal`; a failing status blocks.
  - A6: the tag exception looked at the local ref, so `git push origin tag:refs/heads/x` skipped the HEAD check → the
    push target decides (`refs/tags/*`).
  - A7: the AI review guessed its base (upstream, origin/main) → pre-push hands it the remote SHA of the push target
    (`SLICKRAILS_REVIEW_BASE`) when that commit is here.
  - A10: no base, no reviewer CLI or no `ai-review.sh` (with `CHECK_PREPUSH_REVIEW=1`) ended in "All green" → "not
    reviewed" (exit 3); `REVIEW_ON_ERROR=block` stops the push. An empty diff still passes quietly.
  - A14: the size limit only cut at a file header, so one big file, or the last one, was sent whole → files go in
    whole while the total fits; the first that does not fit and all after it are left out and named.
- 2026-12-03 (review of PR #47, finding 2): symptom: `CHECK_TEST="pnpm test # unit only"` made the Stop gate say
  "checks are red" and block. Cause: A5's `( T ) && ( S )` put the comment in front of the closing parenthesis, which
  it commented out — a syntax error (exit 2). Fix: each closing parenthesis starts its own line, in the Stop gate and
  in pre-push's cache key alike (a green Stop gate still spares the push its run). Test: a `#` comment in both checks.
- 2026-12-03 (review of PR #47, finding 6): the A15 test only watched the clock (≤ 9 s); a package check with a fixed
  `--max-time 3` again (the state before A15) also ended in 9 s and passed. The curl stand-in now writes down each
  request's `--max-time`; the test wants one cut below 3 s and none above. The mutation is red now.
- 2026-12-10: symptom: `REVIEW_CLI=codex git push` in a repo whose `config.sh` sets `REVIEW_CLI="claude"` reviewed
  with claude, although the environment is documented to win (one-off override); an exported `REVIEW_ON_ERROR=block`
  was lost the same way. Cause: pre-push sources `config.sh`, whose assignment overwrites the exported variable, and
  `ai-review.sh` runs as a child that only sees the config value (pre-push kept `REVIEW_ON_ERROR` for its own message
  only). Fix: pre-push saves both before sourcing and exports them again afterwards. Tests: config names claude and
  warn; the environment's codex reviews the push, its block stops an errored review. Open: `REVIEW_PROFILE`,
  `REVIEW_TIMEOUT` and `REVIEW_MAX_KB` are documented as `config.sh` settings only, so they still lose to it.
- 2026-12-10 (outside review, review environment): four ways the push review saw less than it should.
  (1) Symptom: `SLICKRAILS_REVIEW_BASE=HEAD git push -u origin feat` went out as "nothing to review". Cause: pre-push
  only set the variable when it knew a remote tip, so on a new branch ai-review.sh took the pusher's value; HEAD
  gave an empty diff. Fix: pre-push always sets it, empty included (empty = ai-review.sh picks upstream or main).
  An empty diff against a base the caller computed stays "nothing to review": it means the target already has HEAD.
  (2) Symptom: without a temp dir (`TMPDIR=/nonexistent`) the review exited 3, so pre-push let the push through
  even with `REVIEW_ON_ERROR="block"`. Fix: that is an ERROR like the others and goes through `not_reviewed`.
  (3) Symptom: `REVIEW_TIMEOUT=0` killed every reviewer at once, so each review was "not reviewed" (with warn: a
  FAIL became a push). Fix: 0 counts as unset (120 s), like a value that is no number.
  (4) Symptom: after a rebase and a force push the review diffed against the remote's old tip and got everything
  main gained since; a push of HEAD to two branches took the last tip read as base, so commits only the other
  branch was missing went unreviewed. Fix: pre-push takes a remote tip only when HEAD builds on it, the oldest
  (merge base) of several, and leaves the base to ai-review.sh when one ref has none; tag refs do not count.
  Not here: an agent setting review variables in front of `git push` is the Bash guard's to stop.
- 2026-12-10 (outside review): symptom: `git commit -v -e -m wip` (or `commit.verbose`) on a 40-line change passed
  commit-msg. Cause: git appends the diff below a scissors line to the message file before the hook runs, and
  every diff line counted as commit text. Fix: the hook cuts the file at the scissors line, as git does.
- 2026-12-10 (local AI review of the fix above): a new branch pushed together with an existing one made pre-push
  drop the existing one's base, so a HEAD equal to its upstream got an empty diff. A ref without a usable tip now
  only leaves the base to ai-review.sh when no ref has one. commit-msg cut at any scissors-like line; now only at
  git's own, which is followed by its comment line (a look-alike kept by `--cleanup=verbatim` is text).
  Second round: a force push onto a branch whose tip HEAD does not build on (a release branch that went its own way)
  dropped that tip, and with HEAD equal to its upstream the review saw an empty diff. Such a tip now gives the default
  branch as base, which also keeps the rebase case free of what main gained. commit-msg reads the message line by
  line with one line of look-ahead instead of holding a big `-v` diff in memory.
- 2026-12-10 (local AI review, third round): (1) Symptom: pushing the default branch itself (HEAD = main = its
  upstream) onto a release branch that went its own way gave an empty review, because the default branch as base is
  HEAD. Fix: when the default branch already holds HEAD, the base is the fork point of HEAD and that tip; the rebase
  case keeps the default branch, so it still sees only the branch's own change. (2) commit-msg and the scissors
  line: git cuts at the first exact scissors line, whoever wrote it, with `-v` and with the scissors cleanup, and
  with `-v --no-status` it writes no line or comment of its own. That file is byte for byte the one a
  `--cleanup=verbatim` commit keeps whole, and the hook cannot see the options. Decision (the maintainer): always
  cut at the first exact scissors line, so text that git drops never counts. The rare block in the verbatim case
  says why and to write Why and What above the line. Tests: `-v` and `-v --no-status` with an own scissors line are
  blocked; the verbatim case is blocked with that message, and Why and What above the line pass.
- 2026-12-10 (local AI review, fourth round, decided by the maintainer): (1) Symptom: a branch on the newer main,
  force pushed onto a release branch that forked before main gained a file, was reviewed against the default branch,
  so that file went to the release branch unseen. Decision: complete before quiet. The base for any remote tip is
  the fork point of that tip and HEAD (the tip itself when HEAD builds on it), HEAD = main included; after a rebase
  the review now also shows what main gained since, on purpose. (2) Symptom: with `core.commentString=NOTE` git's
  comments and scissors line start with `NOTE`, so they and the `-v` diff counted as commit text. Fix: commit-msg
  reads the prefix from `core.commentString` (or `core.commentChar`) and drops lines that start with it, matched
  as text; `auto` or unset keeps the punctuation rule. Tests: the rebase test expects main's file too; a push onto a
  branch that forked before main moved shows main's file; `commit -v` with `NOTE` is blocked.
- 2026-12-10 (local AI review, fifth round, decided by the maintainer): symptom: a force push that resets a branch to
  an older state (HEAD is an ancestor of its tip) had its fork point at HEAD, so the review saw an empty diff and not
  what goes away. Fix: then pre-push hands the tip itself as base, and ai-review.sh diffs `BASE..HEAD` instead of
  `BASE...HEAD` when HEAD is behind the base, so removed files show as deletions. Test: a push back to the parent of
  the release tip shows `rel.txt` as a deleted file. Checked and not reproduced in the same round: a private
  `index-url` in pip.conf plus `--extra-index-url` on the command line already makes no PyPI request (the private
  primary index skips the lookup before any option counts); the test stays as a guard.
- 2026-12-11 (local AI review, sixth round, decided by the maintainer: block in doubt, no new base logic): (1) a
  known target tip without shared history gave no fork point, and the review fell back to the upstream, an empty
  diff. Now it is an error, "NOT reviewed": `REVIEW_ON_ERROR=block` stops the push, warn reports it as not reviewed.
  (2) Two targets reset in one push merged into one base at HEAD, an empty diff. Now a push that sets at least one
  of several targets back to an older state is blocked: push them one at a time. A normal push to several targets
  is unchanged. (3) The `BASE..HEAD` diff of the fifth round also applied to a base ai-review.sh picked itself, so
  main's later changes looked like removals on a new branch behind origin/main. Now only a base handed in by the
  caller gets it. Limit, decided: there is no separate review per target of one push; one base covers all of them,
  and where it cannot (a reset among several), the push is blocked.
- 2026-12-11 (local AI review, seventh round, decided by the maintainer; the last round for this change): (1) the
  `BASE..HEAD` diff applied to the default tip the gate hands in for a new branch, so main's later changes looked
  like removals. Now only pre-push says a push is a reset (`SLICKRAILS_REVIEW_RESET=1`); the gate always clears it.
  (2) With `core.commentString` or `core.commentChar` set, only that prefix counts for comments and the scissors
  line (a `#` line is text git keeps); unset it is `#`; `auto` keeps the punctuation rule. Tests: a handed-in
  default tip ahead of HEAD finds nothing to review; with `NOTE` a `#`-scissors line cuts nothing. Not built, for a
  follow-up: one base for several targets can hide a change taken back on one of them (the limit above).
- 2026-12-11 (local AI review, eighth round, released by the maintainer): symptom: with `core.commentString=NOTE`
  globally and `core.commentChar=#` in the repo, git writes `#` comments, but the hook looked for `NOTE` and counted
  git's comments and the `-v` diff as commit text. Cause: the hook preferred `commentString`, while in git both keys
  are one setting and the value read last wins (git-config help: "these two variables are aliases of each other").
  Fix: the hook lists both keys with `git config --get-regexp`, which gives them in git's read order (system, global,
  repo, worktree, `-c`; within a file the later line), and takes the last value; `auto` is read in any case, as git
  does. Tests: global `commentString` against `commentChar` in the repo, the other way round, both keys in one file,
  and `auto`/`Auto` in the repo against a global string; a real body still passes. Not built (limit, follow-up): one
  review base for several targets of one push.
- 2027-01-01 (local AI review of the push, maintainer's decision: fix it small instead of skipping it again): symptom:
  a push to two branches was reviewed against the older of their bases. If one target had a check the other lacked
  and HEAD took it back, the diff against the older base did not show the removal ("nothing to review"). Cause: one
  base for several targets, the oldest one, cannot show each target's own change. Fix: with the AI review on,
  targets with different bases are blocked like a reset among several targets (one block, one message: push them
  one at a time); the oldest-base merge goes away. The same base or one target is reviewed as before, the review off
  leaves such a push alone. Tests: the case from the finding, two targets with different bases and a new branch next
  to an existing one are blocked; two targets at the same tip and the review off go out. The two tests of the
  oldest-base rule became block tests.
- 2027-01-02 (docs, before 1.10.0): the limits said that pushing several branches is blocked, which the paragraph
  below it contradicted -> every pushed branch must point to HEAD, and with the AI review on the targets must also
  share one review base and hold no reset.
