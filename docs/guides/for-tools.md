# For tools that read slickrails

Some tools work inside repos that use slickrails and rely on parts of it: they run the same checks as the hooks,
switch the hooks on in new worktrees, or add review learnings. slickfab (the dispatcher, its worktree script and its
roles) is the first of them. This page names what such a tool can rely on.

**The promise:** everything listed under "Stable" changes only with a new major version of slickrails, and every
change to it is named in the CHANGELOG under the heading "Contract". New optional keys or files can come in a minor
version; they are added here when they become part of the contract. Anything not listed here (other keys in
`config.sh`, the hooks' output, file names under `.slickrails/` not named below) can change in any release.

`tests/run.sh` (section "contract for tools that read slickrails") checks the `config.sh` part for every stack the
installer knows.

## Stable

### `.slickrails/config.sh`

- **Where:** `.slickrails/config.sh` in the repo root. The installer writes it once and never overwrites it; the team
  may edit it. The one later change: when a stack appears after the install, `slickrails init` adds its commands to
  `CHECK_TYPECHECK`/`CHECK_TEST` (and a PHP stack's `CHECK_LINT_STAGED`) with `&&` behind the existing value and records the stacks in `SLICKRAILS_STACKS`
  (`"<stack>:<folder> ..."`, folder `.` = root, a space as `%20`). It is written when init finds several stacks or a
  stack in a folder; when the repo already has its own `.github/workflows/ci.yml`; for one root stack without a CI
  template of the kit (PHP); on the first init of an install by
  a kit before 1.7.0 (then only the record, no check is added); and after init added a new stack's checks. A stack
  whose checks init could not add (a `CHECK_*` line in the team's own form) is not recorded, so `slickrails status`
  keeps naming it. A one-stack repo with the kit's CI template has no such line.
- **How the hooks read it:** sourced with POSIX `sh` (`. .slickrails/config.sh`). Sourcing it prints nothing and creates
  no files: it only sets variables.
- **Format, as the installer writes it:** one `KEY="value"` assignment per line. `CHECK_*` values are literal: no
  `$`, no backticks. A tool may read the file as text instead of running it (slickfab does, so that a config cannot
  inject code), for example line by line with `^\s*KEY=(.*)$` and shell-style unquoting.
- **Keys that are always there:**

  | Key | Meaning |
  |---|---|
  | `CHECK_TYPECHECK` | Typecheck or build command for the whole repo. Empty = none. |
  | `CHECK_TEST` | Test command for the whole repo. Empty = none. |
  | `CHECK_LINT_STAGED` | Lint command for the staged files, run by `pre-commit`. Empty = none. Not a whole-repo check. |

  All commands run in the repo root with `sh -c`. With several stacks or code in a folder the installer joins the
  stacks' commands with `&&` and wraps a folder's in `(cd <folder> && …)`, the folder in single quotes when its name
  has a space. A PHP stack's commands go through `.slickrails/php-check.sh` (`(cd laravel && sh
  ../.slickrails/php-check.sh php artisan test)`; `CHECK_LINT_STAGED="sh .slickrails/php-check.sh staged laravel"`,
  run in the root), which says when php or composer is missing; a PHP `CHECK_TYPECHECK` starts with `sh
  .slickrails/php-check.sh audit` (composer audit; it calls the network only when `composer.lock` changed against the upstream, and skips
  itself without `composer.lock` and in CI). A note the installer could not turn into a check
  (PHPStan without its config) is a `#` comment line at the end. `CHECK_TYPECHECK` and `CHECK_TEST` are what `pre-push`, the Stop
  gate and CI run; a tool that wants "the project's checks" runs these two, in this order, and skips empty ones.
- **Name keys, don't match a prefix:** `config.sh` holds other `CHECK_*` keys that are not commands to run as checks
  (`CHECK_PREPUSH_REVIEW="1"` is an on/off switch, `CHECK_SESSION` overrides only the Stop gate). Reading "every
  non-empty `CHECK_*`" picks those up too.
- **Edited files:** since the team may edit `config.sh`, a reader must cope with a missing key, an empty file or a
  line it cannot parse, and say so instead of guessing. The guarantees above describe what the installer writes.

### `.githooks/` and `core.hooksPath`

- The git hooks live in `.githooks/` (`pre-commit`, `commit-msg`, `pre-push`, `post-merge`) and are active when
  `core.hooksPath` is `.githooks`.
- `core.hooksPath` is local git config and does not travel with a clone or into a new worktree. slickrails switches
  the hooks on when `.githooks/pre-commit` exists and `core.hooksPath` is empty (`git config core.hooksPath
  .githooks`), and never over a value someone else set (another hook manager). A tool that creates clones or
  worktrees should follow the same rule.

### `.slickrails/review-learnings.md`

- Every AI review reads this file verbatim. Adding a dated line under `## Learnings` (waive or tighten a finding
  type) is the supported way to change what reviews report. A tool may propose such lines; the file stays human
  owned.

### The guardrail paths

- The guardrails are everything under `.githooks/`, the `*.sh` files directly in `.slickrails/` (which includes
  `config.sh`), `.claude/settings.json`, `.claude/settings.local.json` and `.codex/hooks.json`. The Bash guard
  blocks agents from changing or deleting these files, and from removing `.slickrails/` as a whole. The other files
  in `.slickrails/` (`rules.md`, `review-learnings.md`, `STATUS.md`) are not guarded. A tool that decides on its own
  what an agent may merge can still treat all of `.slickrails/` as sensitive.

### The hook `PATH`: `SLICKRAILS_EXTRA_PATH` and `.slickrails/env.sh`

The hooks build their own `PATH`, so that a check finds the same tools in a hook started by an app (no shell
profile), in a GUI git client and in a terminal. A tool that runs the checks outside the hooks (slickfab's worktree
baseline and post-merge check) gets the same result with the same setup.

- **`SLICKRAILS_EXTRA_PATH`** in `config.sh`: optional, colon-separated directories that go in front of `PATH`
  before the checks run. A tool that reads `config.sh` as text sets it in its own environment before the next step.
- **`.slickrails/env.sh`**: sourced with POSIX `sh`, in the repo root, after `config.sh`. Sourcing it prints nothing
  and changes nothing; it defines `slickrails_path`. `slickrails_path "<check>" ...` takes the check commands about to
  run (one argument per check), extends and exports `PATH`, prints nothing and always returns 0:

  ```sh
  . .slickrails/env.sh
  slickrails_path "$CHECK_TYPECHECK" "$CHECK_TEST"
  ```

  It can take a few seconds the first time (it may ask the user's login shell); other function names in the file
  and its environment switches are not part of the contract.

`tests/hook-path.sh` runs the hooks with this setup and calls `slickrails_path` the way a tool would.
