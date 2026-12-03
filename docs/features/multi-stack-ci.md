# CI for several stacks

**Status:** active · **As of:** 2026-12-03 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
From SLI-306: "`init` setzt für ein Repo mit mehreren Stacks eine `ci.yml` aus den Bausteinen der erkannten Adapter
zusammen: Setup und Cache je Stack, Befehle im richtigen Ordner." (For a repo with several stacks, init puts a
`ci.yml` together from the detected adapters' pieces: setup and cache per stack, commands in the right folder.)
Behind it: since SLI-304 slickrails finds several stacks and code in folders, but CI only set up the root's stack
(init warned) or, with code only in folders, installed no `ci.yml` at all. A Python backend with a real frontend in
`web/` and Laravel in `laravel/` with frontend tests are the cases to cover. Also from the code review of 2 Dec: the
checks block, nearly the same in all eight `ci-*.yml`, is to be kept once in the composed CI.

## Decisions
- **One job, pieces in a row.** The composed `ci.yml` is the head (checkout, setup check), then each stack's piece in
  the order of `STACKS` (setup, cache, install, lint/build, with `working-directory` set to its folder), then the
  checks from `.slickrails/config.sh` once. The checks already run each folder's command there
  (`(cd web && …)`), so CI and hooks stay one set of commands. Rejected: one job per stack (each job would need every
  stack set up, because `CHECK_TEST` runs all of them; or `config.sh` split per stack, which the hooks do not know).
- **Pieces are YAML files, not shell.** `templates/workflows/ci-stacks/<stack>.yml`, found by the stack's name (no
  adapter part names it); `head.yml` and `checks.yml` are shared. Placeholders `__STACK__` (label for step names),
  `__WD__` (the folder, quoted when it has a space or another sign) and `__DIR__/` (the folder in paths, nothing for
  the root) are replaced as plain text (awk `index`, no regex), lines starting with `##` are notes for the kit.
  Rejected: heredocs in `stacks/<name>.sh` (YAML inside shell quoting, and every adapter file would grow).
- **Laravel with frontend tests:** PHP's piece builds Laravel's Vite assets when the folder has a `package-lock.json`.
  When Node is a stack in the same folder, Node's piece installs and builds there, so PHP's piece leaves that part out
  (`## unless node here` … `## end unless`). A frontend in a folder of its own does not change PHP's piece.
- **Swift** needs macOS: its piece has the note `## runs-on: macos-15`, and the whole job runs there. Swift on the
  runner brings everything else (Node, Python, PHP setups work on macOS too).
- **Which repos:** only those with more than one stack. One stack in the root gets its template as before (byte for
  byte, `tests/init-baseline.sh`); one stack only in a folder keeps what SLI-304/305 decided (PHP: `ci-php.yml`, which
  finds its folder; others: no `ci.yml` and a warning).
- **A stack without a piece** (a new adapter that has none yet): no half CI. init falls back to the old behaviour,
  the root's template with its warning, and says which stack has no piece.
- **A folder with `:` or `#` in its name** (`web: app`, `web #2`): YAML would read `: ` as a mapping (the whole
  workflow invalid) and ` #` as a comment (a cache path cut off). Same fallback as a stack without a piece, and init
  names the folder. Rejected: quoting every placeholder in the pieces (each piece and each place would need it).
- **Every piece sets up its stack, not every piece has a step of its own.** Swift's piece is only the runner note,
  JVM's and Ruby's are only the setup action: their typecheck and tests come from `config.sh`, as in the one-stack
  templates.
- **The composed file's origin in the manifest** is `templates/workflows/ci-stacks`. It is not a `ci-<stack>.yml`, so
  `stacks_recorded` never reads a stack from it (several stacks are recorded in `SLICKRAILS_STACKS` anyway). An
  unedited composed `ci.yml` is updated when the stacks or the pieces change; an edited one is kept.
- **An existing `ci.yml` is not overwritten**, also not the unedited one-stack template an earlier install put there
  for a repo with several stacks: `place` treats another template as the team's choice and puts the new one next to it
  as `ci.yml.slickrails-new`. The same holds the other way round when a folder is gone, with one consequence: the
  kept `ci.yml` still sets up that folder, so its steps fail and CI turns red. init warns about every
  `working-directory` of `ci.yml` that does not exist ("sets up web/, which is gone"): move `ci.yml.slickrails-new`
  over it or take those steps out. Rejected for this ticket:
  making `ci-*.yml` and the composed file one template family (it would also replace a one-stack template when the
  stack changes, which `place` deliberately does not).
- **The checks block** exists once in `checks.yml`. The eight one-stack templates still have their own copy: making
  them from the pieces too would touch the byte-for-byte proof, the manifest and the examples (see open items).

## Where it lives
- `stacks/lib.sh`: `stacks_ci` (puts the file together; `STACKS_CI_MISSING`), `stacks_piece` (one piece, placeholders,
  notes, `## unless … here`).
- `templates/workflows/ci-stacks/`: `head.yml`, `checks.yml`, one piece per stack.
- `install.sh`, section "workflows": several stacks → `stacks_ci` → `place … templates/workflows/ci-stacks`; the
  warnings `STACKS_CI_MISSING`, `STACKS_CI_ODD`, and the one for a `working-directory` that is gone.

## How to test it
1. `sh tests/run.sh`, section "CI for several stacks (SLI-306)": every adapter's piece sets up in its folder; Python
   plus `web/` (pnpm, step run in `web/`), Laravel plus frontend tests in `laravel/` (no `Build assets`), Laravel plus
   `frontend/`; macOS with Swift; Node's package-manager step equals `ci-node.yml`'s; the folder in every cache path
   and action input (written out per stack in `MS_PATHS`); error cases: a stack without a piece, the team's own
   `ci.yml`, folders named `web: app` and `web #2`, a folder that is gone.
2. The byte-for-byte proof (section "init baseline") stays green: one-stack repos are unchanged.
3. By hand: in a repo with `pyproject.toml`, `tests/` and `web/package.json` with a `test` script, run
   `slickrails init` and read `.github/workflows/ci.yml`.

## Limits & open items
- Not run on GitHub yet: the tests run each step's script locally and parse the YAML; the actions' inputs
  (`cache-dependency-path` with a folder, `workspaces` for rust-cache, `working-directory` for setup-ruby) are
  from their docs.
- The one-stack templates keep their own checks block (about 45 lines that could go): a separate change, it touches
  the baseline, the manifest and `examples/`.
- Upgrading a repo that already has the one-stack template from an earlier install: the composed CI lands as
  `ci.yml.slickrails-new` and must be moved by hand (see Decisions).
- One stack only in a folder (other than PHP) still gets no `ci.yml`; `stacks_ci` could serve it, but the ticket keeps
  one-stack repos as they are.

## History
- 2026-12-03: created (SLI-306).
- 2026-12-03, review of PR #46: (1) the tests checked the folder only on `run:` steps; taking `__DIR__/` out of the
  go/python/jvm/node cache paths or the folder out of rust's `workspaces` and ruby's `working-directory` stayed green
  (6 of 6 mutations survived). Fix: `MS_PATHS` names each such place per stack; each of the 6 mutations is now red.
  (2) A folder named `a: b` made the YAML invalid, `x #y` cut a cache path: fallback with a warning. (3) A folder that
  is gone left a red CI without a word: init now names it. (4) `<name>_ci_steps` removed, the piece is found by the
  stack's name.
