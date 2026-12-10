# Boundary check (CHECK_ARCH)

**Status:** active · **As of:** 2026-12-09 · **Built by:** a Claude Code session

## The ask (plain language)
The module map (`ARCHITECTURE.md`, its "May depend on" column) only helps agents if a tool enforces it. Add an optional
check step `CHECK_ARCH` to `.slickrails/config.sh`: empty = off, set = it runs in pre-push and in CI like typecheck and
tests. The stack adapters only SUGGEST a tool (never install it). Old code has violations: show per stack how only NEW
violations fail. A missing tool is its own message with the fix, not a red test.

## Decisions
- **Where it runs:** pre-push (label "Boundaries"), the local gate (`templates/gate/pre-receive`, step "boundaries"
  after the tests, same missing-tool message) and the CI building block (`ci-stacks/checks.yml`, after the tests).
  Empty `CHECK_ARCH` skips it. Repos from before this change have no line: `${CHECK_ARCH:-}`, so they push as before.
- **Not in the Stop gate / session check.** The gate has a fixed deadline (270 s) and shares its "already green" record
  with pre-push; a third command in that record would make the gate and the push disagree about what is green. A
  boundary violation is caught at the latest on push and in CI, and the module map is in the rules block agents read.
  A team that wants the agent told early adds it: `CHECK_SESSION="$CHECK_TYPECHECK && $CHECK_TEST && $CHECK_ARCH"`.
  Consequence: pre-push runs `CHECK_ARCH` every time, outside the "already green" shortcut (it is cheap, static analysis).
- **Suggest, never install.** `<stack>_arch` (stacks/node.sh, php.sh, python.sh) prints one line; `slickrails status`
  shows it under "Boundary check: off". It shows whenever the check is off (the map decides what to enforce, and the
  suggestion is one line); with the check on, status shows the command instead. Stacks without a fitting tool (Go, Rust,
  Ruby, JVM, Swift, generic) suggest nothing. Nothing writes `CHECK_ARCH`.
- **Missing tool:** `slickrails_arch_missing` (templates/env.sh) knows depcruise, lint-imports, deptrac. A missing one
  prints "lint-imports not found — pip install import-linter (dev dependency …)" and "Blocked — Boundaries could not run
  (the tool is missing, this is no red test)". The push is blocked, as for any missing tool; a tool that answers 127 goes
  the generic `slickrails_tool_missing` way. CI prints a hint on any failure of the step.
  Only a bare call from the repo root is judged (`lint-imports`, `npx --no-install depcruise …`, `vendor/bin/deptrac …`,
  also through `sh .slickrails/php-check.sh`). A command that changes into a subfolder (`(cd web && …)`) or names the
  tool by its path (`.venv/bin/lint-imports`) just runs; if it cannot start, the generic 126/127 message applies. The
  push review found the first version blocking every push for an installed tool in a subfolder.
- **`npx --no-install`** in the Node suggestion: npx without `--no-install` downloads the tool when it is absent, which is no
  install command to the package check. `--no-install` makes a missing tool fail instead (and `slickrails_arch_missing`
  names the fix).
- **Where the fixtures live:** `tests/fixtures/boundary/{python,node,php}`, not under `examples/` — every folder there is
  rebuilt by `scripts/build-examples.sh` as a full kit install, which would bury a four-file demo.

## Only new violations fail (legacy code)
Each fixture has one deliberate violation (`domain` imports `infra`); red without the baseline, green with it.

| Stack | Command (`CHECK_ARCH`) | Baseline |
|---|---|---|
| TypeScript/JS | `npx --no-install depcruise src --config .dependency-cruiser.cjs --ignore-known` | write it once: `npx --no-install depcruise src --config .dependency-cruiser.cjs --baseline` → `.dependency-cruiser-known-violations.json` (older versions: `depcruise-baseline`); commit it. Alternative without a baseline file: eslint-plugin-boundaries with `warn` for old folders |
| PHP | `sh .slickrails/php-check.sh vendor/bin/deptrac analyse --no-progress` | `vendor/bin/deptrac analyse --formatter=baseline --output=deptrac.baseline.yaml` (it exits 1 while violations exist; the file is still written), then `imports: [deptrac.baseline.yaml]` in `deptrac.yaml` |
| PHP (Pest) | none: `arch()` tests under `tests/` run with `CHECK_TEST` | `->ignoring('App\Domain\Order')` on the expectation, a comment saying why |
| Python | `lint-imports` | `ignore_imports = a.b -> c.d` in the contract (or one contract with `exceptions`), reviewed like code |

Fixing an old violation = delete its baseline line. A baseline that only grows is a review smell.

## Package check (criterion 6)
The suggested dev dependencies (dependency-cruiser, eslint-plugin-boundaries, import-linter, deptrac/deptrac) are
installed by name (`npm i -D`, `pip install`, `composer require --dev`), which `templates/dep-check.sh` checks through the
Bash guard: nothing in this change installs them, so nothing bypasses it. Verified by `tests/run.sh` (package check
section): each install command is blocked (exit 2) for a young, little-used look-alike with stubbed registries, and the
registry was asked. The one gap was `npx` (not an install command): hence `--no-install`, asserted by a test.

## Where it lives
- `templates/hooks/pre-push` — the "Boundaries" step; `templates/gate/pre-receive` — the gate's "boundaries" step; `templates/env.sh` — `slickrails_arch_missing`.
- `templates/workflows/ci-stacks/checks.yml` — the CI step. `install.sh` — `CHECK_ARCH=""` in new config.sh, doctor line.
- `stacks/lib.sh` (`stacks_arch_hint`), `stacks/{node,php,python}.sh` (`<stack>_arch`), `scripts/status.sh` — "Boundary check" row.
- `tests/fixtures/boundary/` — the fixtures; `tests/run.sh` — sections "boundary check" and the package check additions.

## How to test it
1. In a repo: `CHECK_ARCH="lint-imports"` in `.slickrails/config.sh`; `git push` runs it as "Boundaries".
2. Without the tool installed: the message with the fix, push blocked.
3. `slickrails status` / `doctor`: "Boundary check" on/off, one suggestion line while off.
4. Fixtures with the real tools: `cd tests/fixtures/boundary/python && lint-imports` (red), `--config .importlinter.baseline` (green);
   `cd node && npx --no-install depcruise src --config .dependency-cruiser.cjs` (red), `--ignore-known known-violations.json` (green);
   `cd php && deptrac analyse` (red), `--config-file=deptrac.with-baseline.yaml` (green). `php/pest/` holds the Pest form.
5. Suite: `SLICKRAILS_TESTS_SHARD=k/3 sh tests/run.sh` in a throwaway clone. The kit suite needs none of the tools; the
   real-tool checks run only where the tool is on PATH.

## Limits & open items
- The suite's real-tool checks are skipped in CI (no tool installed). A CI job would need `pip install import-linter`,
  `npm i dependency-cruiser`, `composer require deptrac/deptrac` (network, so not added here).
- eslint-plugin-boundaries and Pest are named, not wired; only the three commands above run as `CHECK_ARCH`.
- `slickrails_arch_missing` knows three tools; others get the generic missing-tool message.

## History
- 2026-12-09: created
- 2026-12-09 (1.9.1, second opinion on 1.9.0, checked by the lead). Symptom → cause → fix; each with a red test first:
  - A boundary violation that a direct push blocks went through `slickrails gate init`'s gate. Cause: the gate's
    `run_checks` ran setup, typecheck, tests and the review, not `CHECK_ARCH`. Fix: step "boundaries" after the tests
    (empty = off); a known tool that is missing gets the pre-push message from `slickrails_arch_missing` (env.sh of the
    pushed commit, not when it is a link), exit 16.
  - Review of that fix: the gate looked the tool up on the PATH it was given, while pre-push builds PATH with
    `slickrails_path` (`SLICKRAILS_EXTRA_PATH`, known folders such as `~/.local/bin`, login shell); a tool pre-push
    finds was "missing" in the gate. Fix: the boundaries step calls `slickrails_path` after reading env.sh. The link
    guard on env.sh got its own test (an env.sh linked outside the commit is not read).
  - `init --with-architecture` with a folder named `ARCHITECTURE.md` copied the template into it (over an
    `architecture.md` there) and said "+ ARCHITECTURE.md"; a dangling link was written through. Cause: only `-f` was
    checked. Fix: anything of that name (`-e` or `-L`) is kept, with the "exists" message.
  - The baseline line here called depcruise through npx without `--no-install`, which fetches the tool past the package check when no
    local binary exists. Fix: `npx --no-install`, here and in "How to test it"; a test keeps any npx call without it out of this file.
  - Laravel in `laravel/`: status suggested `sh .slickrails/php-check.sh …` to run inside that folder, where the helper is
    not. Cause: `php_arch` ignored its folder. Fix: `php_helper "$1"` (`../.slickrails/php-check.sh`) like the other PHP
    commands; `slickrails_arch_missing` also strips that prefix. Test: status for Laravel in `laravel/`.
