# Self-check: can agents check their own work here?

**Status:** active · **As of:** 2026-12-03 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
From SLI-309: „Agenten können ihre Arbeit nur so gut prüfen, wie das Repo es erlaubt. Fehlt ein Testbefehl, ist ein
Typecheck-Werkzeug installiert, aber nicht konfiguriert (z. B. Larastan ohne `phpstan.neon`), oder lässt sich die App
lokal nicht starten, dann läuft jede Prüfung ins Leere. Heute merkt man das erst, wenn ein Hook nichts prüft oder rot
wird.“ (Agents can check their work only as well as the repo allows; today you notice a missing test command, an
unconfigured typecheck tool or an app that does not start only when a hook checks nothing or turns red.) Goal:
`slickrails init` and `slickrails status` say per stack whether test, typecheck and start commands are there and can
run locally, and how to fix what is missing. Added from the external review of 2026-12-02 (A11): a stack init already
recorded that gets a command later (Python without `tests/` at the first init) is named with the command to add.

## Decisions
- **Per stack three lines** (test, typecheck, start), each `ok`, `not runnable` (reason and fix), `not set up` (a
  tool is installed, its configuration is not: Larastan without `phpstan.neon`, TypeScript without a `typecheck`
  script, mypy listed but not run) or `missing` (how to add it). The commands are the adapters' own, so the lines
  say what a fresh `init` would set up; a hand-edited, non-empty `CHECK_*` is not second-guessed.
- **An empty `CHECK_TEST`/`CHECK_TYPECHECK` is never `ok`** (decided by the maintainer, 2026-12-03, review A3). The
  line is `not set up` with the adapter's command to add, and counts in `selfcheck_gaps`. Why: the self-check exists
  to make gaps visible; an `ok` for a command the hooks never run is exactly the false ok it should prevent. A stack
  without a command of its own stays `missing`. Same decision for npm init's placeholder `"test": "echo \"Error: no test
  specified\" && exit 1"` (review A5): it always fails and tests nothing, so the test line is `not set up` (replace
  it with the real command) and a gap. `init` still proposes `npm test --if-present`; only its self-check line changes.
- **Nothing runs.** "Can run" means: the command's tool is on `PATH` (`command -v`, the PATH the hooks get from the
  shell that runs them; composer too when `php-check.sh audit` has a `composer.lock` to audit), dependencies are
  installed (`node_modules/`, `vendor/` with the tool itself in it — `vendor/bin/phpunit`, `vendor/bin/phpstan`,
  `vendor/autoload.php` for artisan, as `php-check.sh` looks for them —, pytest found by `python3`, looked up
  from `/` without importing it, so no code of the repo runs),
  the configuration is there (`tsconfig.json` for `tsc`, `phpunit.xml` for `php artisan test`). Fast (status
  `--porcelain` stays under a second) and offline. Rejected: running the commands with a short timeout (slow, side
  effects, needs the network for some).
- **In the adapters.** Two optional parts per stack: `<name>_start` (the start command: Node's `dev`/`start` script,
  `php artisan serve`, `python3 manage.py runserver`, `go run .`, `cargo run`, `bin/rails server`) and
  `<name>_selfcheck` (Node, PHP, Python: their tools, dependencies, configuration). Without `_selfcheck` a command is
  ok when its first word is on PATH. `stacks/lib.sh` builds the lines. Hooks and `config.sh` are untouched.
- **The wording** of a missing tool is the one `.slickrails/php-check.sh` uses (SLI-176): "… is not installed where git
  hooks find it — install it, check with: command -v …".
- **status --porcelain** gets `selfcheck_gaps=<n>` and `selfcheck_open=<stack>:<folder>:<kind>:<state> …`. Not part
  of the tool contract (`docs/guides/for-tools.md`): the porcelain form is the status mod's and not listed there.
- **A command that came later is named, not added** (A11). For a recorded stack whose `CHECK_TEST`/`CHECK_TYPECHECK`
  is empty while the adapter has a command now, `status` and `init` print the command to add. Not appended: an
  empty value may be the team's choice, and init's rule is that only a new stack adds checks.

## Where it lives
- `stacks/lib.sh` — `stacks_selfcheck`, `stacks_check_one`, `stacks_tool`, `stacks_late`.
- `stacks/node.sh`, `stacks/php.sh`, `stacks/python.sh` — `_start` and `_selfcheck`; `go.sh`, `rust.sh`, `ruby.sh` —
  `_start`.
- `scripts/status.sh` — the "Self-check" row, the late-command hint, the porcelain keys.
- `install.sh` — the self-check block at the end of init's output; the late-command hint on a re-run.
- `tests/run.sh` — section "self-check: can agents check their own work?".

## How to test it
1. `sh tests/run.sh` — `self-check: …` (all there, command missing, tool missing, dependencies missing, config
   missing, not set up, several stacks, init, porcelain, the late command).
2. In an installed repo: `slickrails status`, or `slickrails init` (last block before "Next steps").

## Limits & open items
- A stack that moved to another folder after init is not followed (its `config.sh` command still points to the old
  one); the self-check shows the new folder's lines only.
- PATH: the hooks use the PATH of whatever starts them (a GUI git client may have less). SLI-175 will give the hooks
  their own PATH; the self-check should then look there.
- Node: a `node_modules/` in the root also counts for a Node stack in a folder (right for workspaces; a false ok
  when the root's `node_modules/` belongs to another package, e.g. only Prettier).
- Ruby, Go, Rust, JVM, Swift: tool on PATH only, no dependency check (`bundle check` and the like would run code).

## History
- 2026-12-03: created (SLI-309)
- 2026-12-03: local AI review before the first push: (1) symptom: the pytest check imported `pytest` inside the
  repo, so a `pytest.py` there ran on `slickrails status` → cause: `python3 -c` puts the current folder first on
  sys.path → fix: look it up with `importlib.util.find_spec` from `/`, nothing imported (test red first). (2) symptom:
  a `CHECK_TEST` with quotes inside (`(cd 'my web' && …)`) counted as empty and got the "add it" hint → cause: the
  value was read with a pattern that cannot hold quotes → fix: empty means the last line is `""`, `''` or nothing,
  a comment behind it allowed (test red first).
- 2026-12-03: review of PR #45: (A1) symptom: `typecheck ok` while the hook stopped with "composer not found" →
  cause: composer was looked for only for composer scripts, not for the audit of a `composer.lock` → fix: look for it
  then too. (A2) symptom: `ok` with a `vendor/` that lacks `vendor/bin/phpunit`/`phpstan` → cause: only `vendor/` was
  looked at → fix: look for the tool, and `vendor/autoload.php` for artisan. (A3) symptom: `test ok` under an empty
  `CHECK_TEST` → cause: the line judged the adapter's command, not what the hooks run → fix: `not set up` with the
  command, a gap (decision above). (A5) symptom: `test ok` for npm init's placeholder script, the hook always red →
  cause: any `test` script counted → fix: the placeholder is `not set up`, a gap (same decision). (R1/R2) the `cd /` of the pytest lookup, the venv hint, a missing `phpunit.xml`
  and a missing composer now have tests that fail without them. Tests red first each time.
