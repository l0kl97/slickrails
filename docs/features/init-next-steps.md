# Next steps at the end of init

**Status:** active · **As of:** 2026-11-28 · **Built by:** Atlas with Claude Code

## The ask (plain language)
SLI-185 (spec SLI-180, "productive in 5 minutes"): "The 'Next steps' block at the end of `slickrails init` names
exactly what is still missing in this repo, in the right order. Nobody has to search the README, and nobody believes
the hooks are active when they are not." Found in a trial run on 27.11. (kit 1.6.0, four throwaway repos): gitleaks,
`slickrails protect` and the CLAUDE.md block were missing from the output, and in the Husky case "hooks NOT active"
was one warning lost in the middle of the text.

## Decisions
- Steps depend on the machine and the repo, checked at the end of the run: `command -v gitleaks`, `command -v gh`,
  a `github.com` origin, `core.hooksPath`. A step that does not apply is not printed.
- Order: config → gitleaks (before the first commit, it scans commits) → agent rules block → commit → protect
  ("after the first push": protection needs `main` on GitHub) → optional items → trust dialog → fresh clones → slickfab.
- Foreign `core.hooksPath`: the normal steps stay (minus the commit step), and the output ENDS with the "NOT active"
  block. Rejected: dropping all other steps — config, gitleaks and the agent rules still apply, and the slickfab line
  is expected there (SLI-219). The commit command moves into the block, after "chain them in first".
- Husky line: Husky 9 sets `core.hooksPath=.husky/_` and runs `.husky/<hook>` with `sh -e` and the hook's arguments,
  so appending `sh .githooks/<hook> "$@"` to `.husky/<hook>` chains each slickrails hook next to Husky's own. A leading
  newline protects a last line without one. The folder comes from `core.hooksPath` (`<dir>/_` → `<dir>`, Husky 5-8's
  `<dir>` as is), so Husky in a monorepo subfolder is served too. Each hook is appended only when its call is not
  there yet (the line is safe to rerun; a comment that mentions it does not count), and a hook file it creates gets
  `#!/bin/sh` and `+x`: Husky 5-8 lets git run `.husky/<hook>` directly, and git skips a file that is not executable.
  An existing hook file keeps its mode (no `mode change` in the user's diff). Other managers get the generic sentence; switching
  (`git config core.hooksPath .githooks`) is named as the alternative that turns the other hooks off.
- Chained counts as active only when all four hooks are: `hooks_unchained` (install.sh, top) is the one check for
  doctor and init. Per hook, `<dir>/<hook>` needs a line that calls `.githooks/<hook>` before any `#`, and for a path
  ending in `/_` the hook in the folder above counts too (Husky 9). It returns the hooks that are missing. All there:
  init prints the normal commit step and no "NOT active". Some missing: init says "NOT active", names them
  ("NOT chained: commit-msg, pre-push, post-merge") and prints the line, which adds only what is missing; doctor
  reports a PROBLEM with the same names. "Fresh clones" is printed only when `core.hooksPath` is
  `.githooks`; otherwise the guard leaves it alone and the promise would be wrong.
- The printed commit commands are real text, not `<placeholders>`, and are tested by running them as printed. The
  update command gets a `What:` line: with only title and `Why:` it failed the commit-msg hook on any update over 30
  changed lines.
- What gitleaks adds is said concretely: without it the pre-commit hook only knows the key formats in its pattern
  list (OpenAI, AWS, GitHub, Slack, Google, private keys).

## Where it lives
- `install.sh`, end of the file: `step`, `hooks_off_close`, the update summary; `.gitignore` and Playwright texts in
  their sections.
- `scripts/status.sh`: branch name in the header (`symbolic-ref` first).
- `tests/run.sh`, section "init's next steps match the repo (SLI-185)".

## How to test it
1. `sh tests/run.sh` — the SLI-185 section runs each situation: no gitleaks / gitleaks, GitHub remote with and without
   `gh`, no remote, Husky (first install and update; the line run twice; an update after chaining; doctor on a
   chained Husky 9; half chained and comment-only Husky; Husky 8 with `.husky`; Husky in a subfolder), agent rules and trust step, the commit commands run as printed,
   the small texts. `path_without` builds a PATH without gitleaks and gh, so the tests do not depend on the machine.
2. By hand: `slickrails init` in a fresh repo without gitleaks, then with `git remote add origin https://github.com/a/b`.

## Limits & open items
- Chaining is detected by text (each hook has a non-comment line with `.githooks/<hook>`), not by running the hook
  ("not verified that it runs"). A hook that ends in `exit 0` or `exec …` before the appended call never reaches it
  and still counts as chained; so does `echo .githooks/pre-commit`. A `.husky/pre-push` that reads stdin before the appended call leaves the slickrails pre-push hook without
  the refs it reads.
- A `#` inside a string before the call (`echo "#1" && sh .githooks/pre-commit`) makes that line a comment for the
  check: the hook counts as not chained and the Husky line appends the call once more. That is the safe direction
  (the hook runs twice, it is never skipped).

## History
- 2026-11-28: created (SLI-185)
- 2026-11-28, review: run twice, the Husky line chained every hook twice, and every update said "NOT active" again
  and printed the line once more (init only knew `.githooks` as active). With Husky 5-8 (`core.hooksPath=.husky`)
  the hooks it created were not executable and git skipped them silently; with Husky in a subfolder it wrote to the
  root `.husky/`. doctor called a chained Husky 9 a problem (it searched only `.husky/_`). The "Fresh clones" step
  promised the hooks come on with another manager in place. Fix: a grep guard per hook, shebang and `+x` for new
  files, the folder from `core.hooksPath`, `hooks_chained` shared by doctor and init, "Fresh clones" only with
  `.githooks`. A test for each, red first.
- 2026-11-28, review round 2: half chained counted as chained. `hooks_chained` was true as soon as any file in the
  Husky folder mentioned `.githooks`, a comment too; with only `.husky/pre-commit` chained, init said nothing and
  doctor said ok while commit-msg, pre-push and post-merge did not run. The line also ran `chmod +x` on existing hook
  files (`mode change 100644 => 100755` in the user's diff). Fix: `hooks_unchained` checks each of the four hooks for
  a real call and names the missing ones (init: "NOT active" plus the line; doctor: PROBLEM); the line ignores
  comments too, and `chmod +x` only for a file it creates. Tests (half chained, comment only, 644 stays), red first.
- 2026-11-28, review round 3: the hint for other hook managers left out `post-merge`, which doctor now asks for, and
  named `.husky/_/<hook>` for Husky 9. It names all four hooks and the folder the hooks run from.
