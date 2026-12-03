# Hooks build their own PATH

**Status:** active · **As of:** 2026-11-27 · **Built by:** Atlas with Claude Code (SLI-175, spec SLI-171)

## The ask (plain language)
"Stop gate, pre-push and pre-commit find package managers and tools even when the hook starts from an environment
without a shell profile (Claude Code from Herdr, GitHub Desktop, Codex). Benefit: the most common false alarm goes
away without anyone editing `config.sh` by hand."

Background (spec SLI-171): in a Node project of the maintainer the Stop hook was red because `pnpm` was not on the hook's PATH; the
message "checks are red" looked like a test failure. A dry run in a fresh pnpm repo showed the same on the first push
(`sh: pnpm: command not found`), and `slickrails doctor` had said nothing before.

## Decisions
- **One shared file, `.slickrails/env.sh`, sourced by every hook** after `config.sh` (session-check.sh, pre-push,
  pre-commit). Not a wrapper in the hook commands of `.claude/settings.json` / `.codex/hooks.json`: the logic sits in
  the scripts both agents run, so Claude Code and Codex behave the same without touching their hook files.
- **Known places go to the end of PATH**, only if they exist and are missing: a tool already on PATH always wins.
  Order: `$PNPM_HOME`, `~/Library/pnpm`, `~/.local/share/pnpm`, `~/.volta/bin`, mise shims, the newest nvm node,
  the newest fnm node (`$FNM_DIR`, default `~/.local/share/fnm`), `~/.bun/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `~/.cargo/bin`, `~/.local/bin`,
  `~/.npm-global/bin`. Versions are compared as numbers (v20 over v9).
- **Login shell only as a fallback**: when the first word of a check the hook is about to run is still not found,
  the hook asks `$SHELL -ilc` for its PATH (interactive, because standalone pnpm's PATH line sits in `~/.zshrc`, which
  `zsh -lc` does not read). At most `SLICKRAILS_LOGIN_SHELL_TIMEOUT` seconds (default 3); a hanging profile is
  stopped and the hook goes on. The hook waits for the login shell to end (no early exit on the marker line: one
  loop, nothing left running behind it in the normal case). Only a marked line of the output counts (profiles print things). The result is
  cached per repository (`<git-common-dir>/slickrails-login-path`); when the cache does not resolve the tool (installed
  since), the login shell is asked again.
- **`SLICKRAILS_EXTRA_PATH` in `config.sh`** goes in front of PATH: it is set on purpose, so it may override.
- **`SLICKRAILS_KNOWN_DIRS` (environment)** replaces the list of known places when it is set: colon-separated
  directories, empty = none. Without it a test cannot say "php is not installed anywhere": the hook would find php
  in `/opt/homebrew/bin` or `/usr/local/bin` again. A test and emergency switch, not a feature.
- **gitleaks alone never starts the login shell** (pre-commit): it is optional, and every commit of a machine without
  it would pay the timeout. It is found in the known places (Homebrew) though.
- **`slickrails doctor`** resolves the first word of each `CHECK_*` with the same env.sh under
  `env -i HOME SHELL PATH=/usr/bin:/bin` and names the path, or warns with the way out. A WARN, not a PROBLEM: the real
  host may hand over more than `env -i`. `config.sh` stays text: the values are read with sed, never run.
- **A program that is really missing is no red test (SLI-176).** A check that ends with exit 127 (not found) or 126
  (not executable) could not run. Stop gate and pre-push say so with the program's name, the hook's PATH and the fix
  (`SLICKRAILS_EXTRA_PATH`; `corepack enable` when `package.json` names a `packageManager`) instead of "checks are red".
  The name is the first word of a check that PATH does not resolve, else it comes from the shell's own message
  (`x: command not found`, `x: not found`, `command not found: x`, `x: Permission denied`). Shared in env.sh as
  `slickrails_tool_missing`.
- **The Stop gate blocks once for a missing program, then lets the session end with a loud warning** (decided
  2026-11-28, same pattern as the timeout): after one block the agent has seen the fix and can apply it; more blocks
  change nothing when it may not install the program, they only hold the session. The blocks file records the program
  (`<key> 3 tool:<name>`), so the next stop at that state warns "the checks did NOT run" instead of "still red".
  **pre-push stays hard:** a missing program there is red, with the same message. So does pre-commit's staged lint
  (`CHECK_LINT_STAGED`): "lint could not run" with the program and the fix, the commit stays blocked (review of PR #47).
- **Nothing security-related is skipped silently.** pre-commit without gitleaks prints one yellow line per commit
  ("only the pattern scan runs"). The Bash guard without jq and node, and the package check without curl
  (`dep-check.sh` exits 3, the guard writes the note), say so at most once per session: the marker
  `<git-common-dir>/slickrails-hint-<name>` holds the hook JSON's `session_id`. Never red: the guard still matches the
  raw JSON, and no network is no reason to stop work.
- **The guard's notes are hook JSON on stdout, not stderr** (decided 2026-12-03, review of PR #47): stderr of a
  PreToolUse hook that exits 0 reaches neither Claude nor the human (Claude Code hooks reference: "Claude never sees
  stderr from a hook that exits 0"; Codex reads the same JSON shape and ignores plain stdout). On exit 0 the guard
  prints `{"systemMessage": …, "hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": …}}`:
  `systemMessage` for the human, `additionalContext` for the agent, no `permissionDecision` (the call keeps its
  normal permission prompt). On a block (exit 2) the notes join the block reason on stderr, which the agent reads.
  The marker is written only after the note went out. The JSON is escaped in sh/sed/awk, because one of the notes is
  that jq and node are missing. Every way out goes through `leave <rc>`; an EXIT trap was rejected (bash as `sh`
  runs it in the forked side of a pipeline too).
- The guard parses the hook JSON with one `jq` call instead of four (tool, path, command; like the node branch), and
  strips the `\r` a Windows jq puts at the line ends of tool and path.
- Rejected: editing the user's shell profile; a `prepare` script; writing absolute paths into `config.sh`
  (breaks on the next machine).

## Where it lives
- `templates/env.sh` → `.slickrails/env.sh`: `slickrails_path <check>...` builds PATH; `slickrails_resolve` for doctor
- `templates/session-check.sh`, `templates/hooks/pre-push`, `templates/hooks/pre-commit`: source it before the checks
- `install.sh`: places env.sh; doctor's "would the checks run in a hook" lines; the `#SLICKRAILS_EXTRA_PATH` hint in a
  new `config.sh`
- `tests/hook-path.sh` (sourced by `tests/run.sh`, runs alone too)

## How to test it
1. `sh tests/hook-path.sh` (alone, ~15 s) or `sh tests/run.sh` (everything). Missing programs: the block
   "a tool that is really missing" in `tests/hook-path.sh`; guard and package check without jq/node/curl in
   `tests/run.sh` ("SLI-176").
2. By hand: in a repo with `CHECK_TEST="pnpm run test"` and pnpm only in `~/.zshrc`:
   `printf '{}' | env -i HOME="$HOME" SHELL="$SHELL" PATH=/usr/bin:/bin sh .slickrails/session-check.sh` → green.
3. `slickrails doctor` lists `CHECK_TEST: pnpm -> …` or a WARN naming `SLICKRAILS_EXTRA_PATH`.

## Limits & open items
- A login shell whose `$PATH` is not colon-separated (fish prints a list) adds nothing; known places and
  `SLICKRAILS_EXTRA_PATH` still work.
- Without `$SHELL` in the hook's environment there is no login-shell fallback.
- Only the first word of a check is checked (`pnpm test && tsc`: `tsc` is not looked up on its own). The Stop gate
  hands `CHECK_TYPECHECK` and `CHECK_TEST` over as two checks, so both first words count.
- fnm only under `$FNM_DIR` (default `~/.local/share/fnm`). Older places (`~/Library/Application Support/fnm`,
  `~/.fnm`) are found through the login shell: once up to the timeout, then cached.
- A login shell that ignores TERM is not waited for past the timeout, but it keeps running after the hook.
- pre-push does not keep the check's output, so a program missing deeper inside a check (the first word is found) is
  named "a program the check calls"; the shell's own line stands right above it. The Stop gate names it.
- A test suite whose own result is exit 126 or 127 is read as "could not run". Rare, and the message shows the output.
- Outside a git repository the guard has no place for its once-per-session marker and gives no note.

## History
- 2026-11-27: created (SLI-175). Symptom: Stop gate and pre-push red with `pnpm: command not found` when started from
  an app. Cause: no hook built PATH; everything inherited the host's PATH without the shell profile. Fix: env.sh.
- 2026-12-02: after the rebase onto the PHP adapter (SLI-305) four PHP tests were red. Symptom: "without php" and
  "without pint" still found them; the first commit failed and left Bad.php staged for the tests after it. Cause:
  env.sh appends `/opt/homebrew/bin` and `/usr/local/bin` again, which the test had taken out of PATH. Fix:
  `SLICKRAILS_KNOWN_DIRS` replaces the known places; the PHP commit tests set it empty.
- 2026-12-03: review of PR #44. Symptom: Stop gate red (`command not found`) when `CHECK_TYPECHECK` used a tool from
  `/usr/bin` and `CHECK_TEST` one that only the login shell knows. Cause: the gate joined both into one line and
  env.sh looks at the first word only. Fix: the gate passes the checks one by one. Also: fnm only under `$FNM_DIR`,
  the login-shell loop without the marker check and the `sleep 1` fallback; new tests for a login shell that ignores
  TERM, an invalid timeout, relative PATH entries, a stale cache and fnm.
- 2026-12-03: missing programs (SLI-176). Symptom: a check that ends with 127 (`pnpm: command not found`) read
  "checks are red" and blocked three times like a failing test; without gitleaks, jq/node or curl the scan, the parser
  or the package check was skipped without a word. Cause: the hooks did not tell "could not run" from "red".
  Fix: `slickrails_tool_missing` in env.sh, one block then a loud warning in the Stop gate, a red with name and fix in
  pre-push, a yellow gitleaks line in pre-commit, once-per-session notes in the guard; the guard's four jq calls
  became one.
- 2026-12-03: review of PR #47, finding 1. Symptom: the guard's notes (hooks of another tool in `.git/hooks`, no
  jq/node, no curl) were never seen — neither the agent nor the human got "ask the human to add sh .githooks/<hook>",
  and the session's one note was used up anyway. Cause: they went to stderr with exit 0, which the host only writes
  to its debug log, and the marker was written before the note. Fix: hook JSON on stdout (`systemMessage` +
  `additionalContext`), on a block along with the reason on stderr, the marker after the output. Tests read the JSON.
- 2026-12-03: review of PR #47, finding 3. Symptom: `CHECK_LINT_STAGED="pnpm lint-staged"` without pnpm in the hook
  PATH said "Blocked — lint is red." Cause: pre-commit did not use `slickrails_tool_missing`, the spec's "every hook"
  had only reached the Stop gate and pre-push. Fix: the same check in pre-commit; tests for 127, 126 and a real red.
