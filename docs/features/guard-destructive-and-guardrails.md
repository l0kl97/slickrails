# Bash guard: destructive commands and write-protected guardrails

**Status:** active · **As of:** 2026-10-29 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
The maintainer looked at Code Guardian (Provimedia, a paid skill package for Claude Code/Codex) and asked whether buying it
would help improve slickrails. The answer was no: its public technical docs show the architecture, the detection
rules are not public and could not be copied anyway. Two ideas from those docs were taken over, built from scratch:
"hard blocks for deletion, deploy and migration" and "write protection for the gate scripts and the settings that
hold permissions". The maintainer: "setzt das bitte um … keinen Code Bloat … effizienz und sicherheit".

## Decisions
- **One script, not two.** `bash-guard.sh` looks at `tool_name`: Bash calls are checked for bypasses, writes to
  guardrail files and destructive commands; edit tools only for their `file_path`. A second hook script would mean a
  second install/merge/doctor path for the same idea.
- **Block, not ask.** Claude Code could answer `permissionDecision: "ask"`, Codex cannot be relied on to; exit 2 works
  for both. The human's way out: run the command themselves (`! <command>` in Claude Code, which is not hooked) or
  start the session with `SLICKRAILS_ALLOW_DESTRUCTIVE=1`. Guardrail writes use the existing `SLICKRAILS_ALLOW_BYPASS=1`
  (they are a bypass).
- **What counts as destructive** is limited to things that lose work or data with no easy undo: `git reset --hard`,
  `git clean -f`, `git push --force` (`--force-with-lease` stays allowed, except onto main/master), `git checkout/restore`
  of everything (`--staged` only unstages and passes), `rm -r` on `/ ~ $HOME . .. * .git`, framework database resets,
  `DROP`/`TRUNCATE` through a database client. `rm -rf node_modules`, `git branch -D` (reflog) and ordinary migrations
  pass: a guard that blocks daily work gets switched off.
- **Which files are guardrails:** `.slickrails/*.sh` (incl. `config.sh`, which decides what the checks run),
  `.githooks/`, git's own hook folder (`.git/hooks/`, wherever `--git-common-dir` puts it),
  `.claude/settings(.local).json`, `.codex/hooks.json`. Not `rules.md` and `review-learnings.md`: they
  are meant to be edited, by agents too. Not `.github/workflows/`: changing CI is normal work and is visible in review.
- **Quoted text:** bypass and git checks keep ignoring quoted text (commit messages). Paths and SQL often sit in quotes,
  so the guardrail/rm/SQL checks run on a second scan that keeps quotes, split into simple commands; a write only counts
  when the command word itself writes (`rm`, `cp`, `tee`, `sed -i`, …) or a `>` points at the file.
- **The hooks-off override (SLI-343):** a hook bypass is a hook bypass, except where it protects the checker. Review
  roles (slickfab) fetch, check out and add worktrees of a foreign PR with the hooks switched off for that one command,
  so that PR's hooks never run on their machine. The guard therefore lets a hooks-path override through (`-c`, or
  `GIT_CONFIG_PARAMETERS` / `GIT_CONFIG_KEY_<n>` in the environment, any case, any value) when every git command it
  applies to is `fetch`, `clone`, `checkout`, `switch`, `worktree`, `status`, `log`, `diff`, `show`, `ls-remote`,
  `rev-parse`, `cat-file` or `merge-base`: none of them can commit or push in the run itself. `commit`, `push`, `merge`, `rebase`, `am`,
  `cherry-pick`, `revert`, `tag` and everything not on the list stay blocked (unknown = blocked). The subcommand is the
  first word after git's own options (`-C <path>`, `-c <k=v>`, `--git-dir`, `--work-tree`, `--namespace`, `--no-pager`, ...);
  the environment forms (also exported earlier on the line) apply to every git command of the line.
  **Only the bare form is allowed (an allowlist).** With the override, no variable is assigned anywhere on the line
  (inline, `export`/`declare`/`typeset`/`readonly`, `env X=y git ...`), except the hooksPath forms themselves
  (`GIT_CONFIG_PARAMETERS`, `GIT_CONFIG_KEY_<n>`, `GIT_CONFIG_VALUE_<n>`, `GIT_CONFIG_COUNT`, naming only hooksPath;
  the count not larger than the keys). Even an unrelated `FOO=1 make && git -c ... fetch` is blocked: strict on purpose.
  Git's options before the subcommand are an allowlist too: `-C <dir>`, `--git-dir`, `--work-tree`, `--no-pager`, `-P`
  and `-c core.hooksPath=...`; any other `-c`, `--config-env`, `--exec-path`, `--namespace`, `--bare`, ... blocks. Why:
  config, variables and options change what an allowed read command runs (`core.fsmonitor`, `filter.*.smudge` on
  checkout, `core.sshCommand`, `GIT_ALLOW_PROTOCOL=ext`, `--exec-path`/`GIT_EXEC_PATH`, `GIT_CONFIG_GLOBAL`, `HOME`,
  `PATH`, pagers, editors), and git passes the override on to those programs, so one that commits would run without
  hooks. Reviewers need only the bare form.
  Two exceptions inside the list: `clone`'s own `-c`/`--config` and `--template` after the subcommand are blocked (git writes it into the
  new repo's config, so every later commit there runs without hooks; the override BEFORE `clone` applies to that run
  only), and `fetch`/`clone`/`ls-remote` with an option that runs a program (`--upload-pack`, `--receive-pack`,
  `--exec`, abbreviations of them, `-u` for clone/ls-remote), since that program inherits the override. A quoted key
  (`-c "core.hooksPath=..."`) counts like an unquoted one, found at the option itself in the quote-keeping scan, so a
  commit message that only mentions the setting still passes.
- **Existing installs:** the installer widens an existing guard entry with matcher `Bash` to the template's matcher and
  writes only when such an entry exists (no reformatting of untouched files). Codex's template stays `Bash`.

## Where it lives
- `templates/bash-guard.sh` (copied to `.slickrails/bash-guard.sh`) — the checks.
- `templates/claude-settings.json` — matcher `Bash|Edit|Write|MultiEdit|NotebookEdit`.
- `install.sh` `widen_guard_matcher` — upgrade of a Bash-only entry.
- `tests/run.sh` section "the guard, round 2" — every pattern with a pass control next to it.

## How to test it
1. `sh tests/run.sh` — the guard cases (`bash-guard: …`) and `installer: an old Bash-only guard is widened …`.
2. By hand: `printf '{"tool_name":"Bash","tool_input":{"command":"git reset --hard"}}' | sh .slickrails/bash-guard.sh; echo $?` → 2.

## Limits & open items
- Pattern-based: a destructive command inside a script, an alias or a variable is not seen; neither is a write through
  an interpreter (`python -c`, `node -e`). CI and branch protection stay the boundary.
- A path is folded before the guardrail match (`/./` and `//` become `/`), so `.git//hooks` and `.git/./hooks` are
  the folder. Not seen: a symlink to `.git` (`ln -s ../.git h/g`, then a write to `h/g/hooks/…`), `cd`, variables,
  globs and `$(git rev-parse …)` — the same pattern-based limit as for `.githooks`.
- Codex's `apply_patch` edits are not hooked; the widened Claude matcher is tested against JSON fixtures, not yet in a
  real Claude Code session.
- git's hook folder outside `./.git/hooks` (worktree, separate git dir) is matched in the spelling git gives for it
  (and its symlink-free form; on Windows also the drive-letter form `cygpath -m` gives, D:/a/x/.git next to /d/a/x/.git);
  a drive letter in another case (d:/ instead of D:/) is not seen; the same folder through another symlink (`/var` vs. `/private/var` on macOS) or a
  path relative to it is not seen. Copying a file out of a guardrail folder is blocked like any `cp` that names one.
- Known limit (same before SLI-343): a wrapper that takes the git command as a string, `sh -c 'git -c core.hooksPath=/dev/null commit -m x'`
  or `bash -c "..."`, is not looked into. Other config that runs a program (`core.sshCommand`, `core.fsmonitor`, aliases) is not judged.
- Known limit: a program already set in the repo's or user's git config (`core.pager`, `core.fsmonitor` and the like) still runs under the bare form and inherits the switch-off, whether it was written by an earlier `git config` call or by editing `.git/config` directly, which the guard cannot see either; so does a file the same line writes and git reads without a variable (e.g. `-C` into a folder whose `.git/config` the line writes).
- Known limit: a key built from a shell variable (`K=core.hooks; git -c ${K}Path=/dev/null commit -m x`) is not seen; a pattern guard cannot evaluate the shell. Split words (`core.hooks\Path`, `core.hooks"P"ath`) are: the override check reads a copy of the line with backslashes and quotes deleted.
- Known false block (fails safe): a commit message that contains the literal option form, `git commit -m 'explain -c core.hooksPath=/dev/null'`,
  is blocked, because the quoted-key check reads the quote-keeping scan. Rephrase the message.
- Without jq and node the raw JSON is matched: edit-tool paths are still caught, quoted-text handling is coarser.

## History
- 2026-10-29: created
- 2026-10-29: symptom (found by the real claude review of the PR stack): `git push origin feat` with `rm -f tmp.txt` on the next line was blocked as a forced push, `git checkout feat` + `ls .` as discarding every change → cause: the scanner joined all lines into one, so `[^|;&]*` ran from one command into the next → fix: one output line per command line (a trailing `\` or an open quote continues); tests for both, and that `--no-verify`/`--force` after a line continuation are still blocked.
- 2026-10-29: symptom (full real claude review of the stack): `psql -c "BEGIN; DROP TABLE users"` passed → cause: commands were split on `;` inside quotes too, so the DROP landed in a piece without psql → fix: the scanner ends a simple command only at a separator outside quotes.
- 2026-10-29: symptom (full real claude review): `rm -rf .slickrails`, `mv .slickrails /tmp/x`, `rm -rf .claude` passed → cause: the write protection matched single files only → fix: the folders count as a whole (at the start of a word); adding a file elsewhere under `.claude/` still passes.
- 2026-10-29: symptom (full real claude review): a commit message with `> .slickrails/config.sh` inside quotes was blocked, and a real redirect onto a quoted path with a space was missed → cause: the redirect check ran on the scan that keeps quoted text, and a target ended at the first space → fix: a redir scan prints only targets of > outside quotes, quoted targets whole.
- 2026-10-29: symptom (full real claude review): `git restore --staged --worktree .` passed, `git restore -S .` was blocked → cause: the unstage exemption looked for the word --staged only → fix: --staged/-S without --worktree/-W unstages, anything else on `.` discards.
- 2026-10-29: symptom (real claude review): `git restore --staged a; git restore .` and `rm -rf .slickrails/*` passed → cause: the unstage exemption looked at the whole line, and a glob matched neither the folder nor the file form → fix: discarding is judged per simple command; a glob in a guardrail folder counts as the folder unless it ends in a foreign extension.
- 2026-11-02: symptom (real claude review): `rm -rf "$HOME"/` and `rm -rf "$HOME"/*` passed → cause: the target pattern allowed quotes only around the whole target → fix: the rm command is matched with its quotes taken out.
- 2026-12-03: symptom (the maintainer reading the guard before the dogfood sync): an agent could put an executable file into `.git/hooks` (`cp x .git/hooks/pre-commit`, a redirect, a Write) and the guard let it through; from then on the switch-on in a fresh clone only gives a one-time note ("another tool's hooks") and never sets `core.hooksPath`, so the slickrails hooks stay off in that clone for good → cause: git's own hook folder was not among the guardrail files (GUARD_PATH/GUARD_WORD knew `.githooks`, not `.git/hooks`) → fix: writing into `.git/hooks/` counts as writing a guardrail, through the shell and the edit tools; where the folder is not `./.git/hooks` (a worktree, a separate git dir) its absolute path from `git rev-parse --git-common-dir` counts too (not `--git-path hooks`, which follows `core.hooksPath`). Reading, listing and copying out of it still pass; a folder that only starts like it (`hooks-old`) is not it.
- 2026-12-03: symptom (follow-up of the entry above): with another tool's hooks in `.git/hooks` the guard's note told the agent to call `.githooks/<hook>` from them, a write the guard now blocks → cause: the note was written when the agent could still edit `.git/hooks` → fix: the note says the guard does not allow it and asks the agent to have the human add `sh .githooks/<hook> "$@"` to each hook there.
- 2026-12-03: symptom (review of PR #47, finding 4): `cp x .git//hooks/pre-commit` and `cp x .git/./hooks/pre-commit`
  passed, while `./.githooks//pre-commit` was blocked → cause: `.git/hooks` is two path segments and the match took
  them as written → fix: commands, redirect targets and edit-tool paths are folded (`/./`, `//` → `/`) before the
  guardrail match; reading `.git//hooks/…` still passes. The symlink route stays a known limit.
- 2026-12-03: symptom (windows CI of PR #47, run 47061034024): writing into the hook folder of a separate git dir passed
  on Windows only (three tests red, every `.git/hooks` form in the repo green) → cause: git.exe prints the folder as
  `D:/a/x/gh-sep.d`, the guard took its absolute path from the MSYS shell's `pwd` (`/d/a/x/gh-sep.d`), so a command or
  edit-tool path in git's spelling never matched → fix: where `cygpath` exists, the `cygpath -m` form of each spelling
  counts too; elsewhere nothing changes. A stand-in `cygpath` in tests/run.sh makes the case red on macOS/Linux.
- 2026-12-03 (SLI-334, comment): symptom: a separate git dir's hook folder written with a lower-case drive letter
  (`d:/a/x/.git/hooks`) was not recognised on Windows → cause: the pattern held the drive letter as `cygpath -m`
  prints it (upper case), and Windows paths ignore case → fix: the drive letter of each spelling matches in either
  case (`[Dd]:`); tests with the stand-in `cygpath`, command and edit tool.
- 2026-12-04 (SLI-343): symptom: reviewers in a slickrails repo could not run `git -c core.hooksPath=/dev/null fetch`
  or `checkout` (blocked), so they could not look at a foreign PR without running its hooks; and the same bypass through
  `GIT_CONFIG_COUNT/KEY_0/VALUE_0` or `GIT_CONFIG_PARAMETERS`, or with the key in lower case (`core.hookspath`), was not
  blocked at all -> cause: one rule blocked the text `core.hooksPath=` for every subcommand, matched case-sensitively, and
  the environment forms were never looked at -> fix: the override is judged per git command against the read-only list
  above; the environment forms and any key case are covered. Tests for each subcommand, the options before it, mixed
  lines and the environment forms.
- 2026-12-04 (SLI-343, review): symptom: `git clone -c core.hooksPath=/dev/null u z && cd z && git commit -m x`,
  `git -c core.hooksPath=/dev/null fetch --upload-pack='git commit -m x' .` and `git -c "core.hooksPath=/dev/null" commit -m x`
  all passed -> cause: clone is on the read-only list but stores its own `-c` in the new repo; an option that runs a program
  inherits the override; the key check read quote-stripped text -> fix: an override after `clone` and the program-running
  options are blocked, the `-c`/`--config` forms are also recognised with a quoted key. Tests for each, plus a commit
  message that mentions the setting (still passes).
- 2026-12-04 (SLI-341): symptom — a Windows hook path such as `D:/A/.GIT/HOOKS` passed the guard.
  Cause — only the drive letter matched either case. Fix — match ASCII letters in either case throughout
  the drive-qualified hook folder. Tests use the stand-in `cygpath` for a copy, a redirect and a Write.
- 2026-12-04 (SLI-343, re-review): symptom: `git -c"core.hooksPath=/dev/null" commit -m x` (quote glued to `-c`) passed -> cause:
  the quoted-key check wanted whitespace after `-c` -> fix: whitespace after `-c` / `--config` is optional. Tests, double- and single-quoted.
- 2026-12-04 (SLI-343, maintainer): symptom: `git -c core.hooksPath=/dev/null -c core.fsmonitor='git commit -qm x' status`
  (also `filter.x.smudge` on checkout, `core.sshCommand` on fetch, `GIT_SSH_COMMAND`, `GIT_PAGER`, a second key in
  `GIT_CONFIG_PARAMETERS`) committed without hooks -> cause: allowed read commands start programs through other config and
  variables, and those inherit the override -> fix: with the override only the bare form passes (rule above); the old
  `-c a=b -c core.hooksPath=...` allow case now blocks.
- 2026-12-04 (SLI-343, adversarial review): symptom: `GIT_ALLOW_PROTOCOL=ext git -c ... ls-remote "ext::sh -c ..."`,
  `git --exec-path=/tmp/ep -c ... ls-remote https://x/y` (also `GIT_EXEC_PATH`), `GIT_CONFIG_GLOBAL=g`, `HOME`, `PATH=/evil:$PATH`
  and `clone --template` ran a program under the override -> cause: the rule listed variables and skipped every
  unknown option, so anything not listed got through -> fix: allowlists instead: no variable on the line except the
  hooksPath forms, and only `-C`, `--git-dir`, `--work-tree`, `--no-pager`, `-P`, `-c core.hooksPath=` before the
  subcommand; `clone --template` is blocked.
- 2026-12-04 (SLI-343, review): symptom: `git -c core.hooks\Path=/dev/null commit -m x` (also `core.hooksPat\h`, `core.hooks"P"ath`,
  `'core.hooks'Path`, `core.hooksPath"="...`, and `GIT_CONFIG_KEY_0=core.hooks\Path`) committed without its hook -> cause: the
  detection gate read the raw text, but the shell joins those pieces into the key, so the line was neither judged nor
  blocked -> fix: the override check (gate, hooksPath-only rule for env keys and -c values, option allowlist) works on a
  copy of the line with every backslash and quote deleted; the -c anchoring keeps a commit message that only mentions the
  setting at exit 0.
