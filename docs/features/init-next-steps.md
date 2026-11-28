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
  newline protects a last line without one. Other managers get the generic sentence; switching
  (`git config core.hooksPath .githooks`) is named as the alternative that turns the other hooks off.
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
   `gh`, no remote, Husky (first install and update), agent rules and trust step, the commit commands run as printed,
   the small texts. `path_without` builds a PATH without gitleaks and gh, so the tests do not depend on the machine.
2. By hand: `slickrails init` in a fresh repo without gitleaks, then with `git remote add origin https://github.com/a/b`.

## Limits & open items
- `slickrails doctor` still reports a Husky setup (`core.hooksPath=.husky/_`) as PROBLEM after the hooks are chained:
  it searches `.husky/_`, while the chained calls are in `.husky/`.
- The "Fresh clones" step says an agent's first tool call switches the hooks on; with another hook manager the guard
  leaves `core.hooksPath` alone.

## History
- 2026-11-28: created (SLI-185)
