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
- **`slickrails doctor`** resolves the first word of each `CHECK_*` with the kit's own env.sh under
  `env -i HOME SHELL PATH=/usr/bin:/bin` and names the path, or warns with the way out. A WARN, not a PROBLEM: the real
  host may hand over more than `env -i`. What doctor does **not** run from the checked repo (SLI-333):
  - its `.slickrails/env.sh` (a copy that differs from the kit gets a WARN) and its `config.sh` (read as text with sed;
    `sh -n` only parses it);
  - any program from a folder of the repo through `SLICKRAILS_EXTRA_PATH`. That value never goes on the PATH the
    probe runs with, so env.sh's own `awk`/`sed`/`mktemp`/`git` and the login shell's profile cannot be swapped.
    doctor looks into the entries itself (`[ -f dir/word ] && [ -x dir/word ]`, nothing is started), after resolving
    symlinks and `..`; a relative entry (`node_modules/.bin`, `./bin`) counts from the repo root, as in the hooks. A
    hit in a folder of the repo (relative, `$PWD/bin`, `/elsewhere/link-to-repo/bin`, `$PWD/sub/../bin`) is an `ok`
    line that names the source: `CHECK_TEST: vitest -> node_modules/.bin/vitest (repo folder, not run by doctor)`.
    No WARN: the setup works in the hook, and a WARN here would send people to a fix that is already in place.
  - Where the line is: **an absolute path outside the repo is chosen by the repo too.** `SLICKRAILS_EXTRA_PATH="/tmp/x"`
    in a foreign clone points doctor at `/tmp/x`, a folder the repo did not ship but someone could have filled. For
    doctor that is enough, because it only tests whether `/tmp/x/<word>` exists and is executable and never starts
    it; the hooks themselves do start it (that is what the setting is for, and the hooks run the repo's checks
    anyway).
  - Still done in the repo: `git` reads its local state (`rev-parse`, `config`), and the login shell started for a
    missing tool runs with the repo as its working directory (your profile, not the repo's code). The login-path
    cache goes into the repo's git directory, as in the hooks.
- Rejected: editing the user's shell profile; a `prepare` script; writing absolute paths into `config.sh`
  (breaks on the next machine).

## Where it lives
- `templates/env.sh` → `.slickrails/env.sh`: `slickrails_path <check>...` builds PATH; `slickrails_resolve` for doctor
- `templates/session-check.sh`, `templates/hooks/pre-push`, `templates/hooks/pre-commit`: source it before the checks
- `install.sh`: places env.sh; doctor's "would the checks run in a hook" lines; the `#SLICKRAILS_EXTRA_PATH` hint in a
  new `config.sh`
- `tests/hook-path.sh` (sourced by `tests/run.sh`, runs alone too)

## How to test it
1. `sh tests/hook-path.sh` (alone, ~15 s) or `sh tests/run.sh` (everything).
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
- A clearer message for a tool that is really missing (instead of "checks are red") is a sibling issue of SLI-171.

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
- 2026-12-03: SLI-333. Symptom: `slickrails doctor` ran code from the checked repo (an AI review found it in a merged
  diff). Cause: the PATH check sourced the repo's `.slickrails/env.sh`, which belongs to the repo; that breaks the
  rule that doctor runs no foreign code (SLI-324 A1). Fix: doctor sources only the kit's `templates/env.sh`; a repo
  copy that differs gets a WARN and is not run. Test: a repo env.sh that creates a marker file, doctor must not.
- 2026-12-03: SLI-333, review of PR #50. A1, symptom: doctor (and `status`, which calls it) still ran programs of the
  checked repo: `SLICKRAILS_EXTRA_PATH="evilbin"` in config.sh plus `evilbin/awk` created a marker file. Cause:
  doctor handed the value to env.sh, which puts it in front of PATH, with the repo as working directory; env.sh's
  awk/sed/mktemp/git and the login shell then ran from there. Fix (in install.sh, env.sh unchanged): the value never
  reaches env.sh; doctor looks up the first word itself in absolute entries outside the repo (symlinks and `..`
  resolved), every other entry gets a WARN. Tests: `evilbin`, `./evilbin`, `$PWD/evilbin`, `$PWD/sub/../evilbin`,
  a symlink from outside into the repo (no marker, a WARN each, also for a fake login shell whose profile calls a
  tool), and an absolute folder outside that is still found but does not swap doctor's `awk`. A2, symptom: a kit
  without `templates/env.sh` gave a false "env.sh differs" WARN and dropped the PATH check silently. Fix: "kit env.sh
  missing, PATH probe skipped" and no comparison. Test: a kit copy without env.sh.
- 2026-12-03: SLI-333, second review of PR #50, B1 (a regression against main). Symptom: a legitimate
  `SLICKRAILS_EXTRA_PATH="node_modules/.bin"` got two WARNs, "entry is relative, not used" and "vitest is not found
  ... add its directory to SLICKRAILS_EXTRA_PATH", although it is in there and the hooks find it. Cause: the A1 fix
  also left relative and in-repo entries out of doctor's own `[ -x ]` lookup, which starts nothing and so added no
  safety. Fix: doctor looks into those folders too (relative ones from the repo root) and reports a hit as `ok` with
  "(repo folder, not run by doctor)". The A1 protection is unchanged: no repo folder goes on the probe's PATH or
  into the login shell. Tests: `node_modules/.bin` with an executable `vitest` stub (ok line, no WARN, no "not
  found", the stub leaves no marker); the five A1 forms now expect the ok line with the source and still no marker;
  plus a pin that doctor and status start no `core.fsmonitor`, `filter.*` or `diff.external` of the repo's git
  config (with a control that plain `git status` does fire them).
