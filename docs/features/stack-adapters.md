# Stack adapters

**Status:** active · **As of:** 2026-12-03 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
From SLI-304 (part 1 of 2 of SLI-303, "PHP/Laravel ergänzen und Erkennung so umbauen, dass nur geladen wird, was ein
Repo nutzt"): "slickrails erkennt pro Repo alle genutzten Stacks und installiert nur deren Checks. Heute gibt es einen
einzigen `STACK`-Wert, und nur der Root wird geprüft. Dieser Teil baut den Mechanismus." (slickrails finds every stack
a repo uses and installs only their checks. Today there is one `STACK` value and only the root is looked at.) Behind
it: slickrails is to be used at a company whose Laravel code lives under `laravel/`, and a TypeScript project must not
run PHP checks or vice versa. PHP itself comes in part 2.

## Decisions
- **One adapter per stack** in `stacks/<name>.sh` (python, swift, go, rust, ruby, jvm, node, generic), each with the
  same parts: `detect`, `typecheck`, `test`, `audit` (the Dependabot ecosystem), plus its CI piece
  `templates/workflows/ci-stacks/<name>.yml` (since SLI-329; before, a `<name>_ci` part named a whole CI template).
  Without a piece a stack gets no CI. `stacks/lib.sh` finds the stacks a repo uses and builds the commands. Rejected: keeping the stacks as `case`
  branches in `install.sh` (every new stack touches three places, and nothing says which parts a stack has).
- **The git hooks stay as they are.** `config.sh` gets each stack's command joined with `&&`, a folder's as
  `(cd web && pnpm run --if-present test)`. The hooks run `config.sh` and know nothing of adapters, so an unused
  adapter is neither installed nor run, and no hook got slower. Rejected: per-stack keys in `config.sh` that the hooks
  loop over (a change to every installed hook, the tool contract and the dogfood copies).
- **Proof first:** `tests/init-baseline.sh` lists what `init` writes into a TypeScript/pnpm repo, `examples/python`
  and an empty repo; the lists in `tests/fixtures/init-baseline/` were written with the installer from before the
  adapters (commit 960c492). A one-stack repo gets the same bytes as before.
- **Where it looks:** the root and the folders one level down. Not: hidden folders, `node_modules`, `vendor`,
  `android`/`ios` (a mobile app's native shells: React Native or Flutter got a gradle test that always fails), a name
  starting with `-` (cd would read it as an option). A folder with a space is quoted, `(cd 'my app' && …)`; one with a
  quote, `$`, a backtick, a backslash, a tab or a newline is not added but named (`config.sh` cannot hold it safely, the tool
  contract promises no `$`). A stack in the root is not looked for again in a folder; the same stack in two folders
  checks the first and names the other.
- **Helper files do not count** ("Beiwerk"): an adapter says "found, but nothing to check" for a `package.json`
  without `test`/`typecheck` script, Python without `tests/`, a Gemfile without `spec/`/`test/`, an Xcode project
  without `Package.swift`. Such a find counts only when no stack with checks is found. In the root it still makes the
  repo that stack (as before the adapters, so a new Python project without tests keeps its Python CI), except a
  `package.json` next to any other stack: that one is the other stack's helper (Prettier, Vite for Laravel's assets).
  Before, this rule existed only for Python plus Prettier. Found by the local AI review: the first version dropped a
  root Python project as soon as `frontend/` had tests.
- **Several stacks in the root are both checked.** Before, a `package.json` with a `test` script won over Python with
  `tests/`; now both run (the old test was changed to say so).
- **CI** (decided with the lead): exactly one stack in the root gets its CI template as before (until SLI-329: now
  its `ci.yml` is put together from the same pieces as for several stacks, see the history). With a stack in the
  root plus more (a second root stack, a frontend in a folder), the root's template stays — with several root stacks
  the one that would have won before (the last in `STACK_ORDER`) — and init warns that it sets up only that stack but
  runs every check in `config.sh`. Code only in a folder gets no `ci.yml`, with a warning; CI for a folder is SLI-305.
  Rejected for now: a `ci.yml` composed from adapter pieces (too big for this PR). Built later in SLI-306
  (`docs/features/multi-stack-ci.md`): several stacks now get one composed `ci.yml`, without the warning.
- **Dependabot:** every adapter's `audit` part looks at the root's files, counted as a stack or not: a `package.json`
  for Prettier still has real dependencies. Same entries as before.
- **The adapters live in the kit.** `stacks/` comes with `bootstrap.sh`, with `slickrails upgrade` (also from an old
  install, whose sparse file lists `/*`) and with the Homebrew formula (installs the whole tree); the npm shim clones
  the kit. `install.sh` stops if `stacks/lib.sh` is missing.
- **The session check is unchanged** (decided with the lead): a hint there would change `.slickrails/session-check.sh`
  in every repo. A stack that comes later is named by `slickrails status` instead (part 2, its own PR for size).
- **A stack that comes later** (part 2): `init` must tell a new stack from one the team took out of the checks, so it
  records what it set up: `SLICKRAILS_STACKS="python:. node:web"` in `config.sh`, written only for several stacks or
  a folder (a one-stack `config.sh` stays byte for byte as before; there the manifest's CI origin names the stack,
  no CI means none). Without a manifest (an old install) nobody knows, and nothing is called new. A new stack's
  commands go behind the existing `CHECK_TYPECHECK`/`CHECK_TEST` with `&&`; every other value stays. A line in another
  form than `KEY="..."` (single quotes, a comment behind it, twice) is left alone, and init prints what to add; that
  stack then gets nothing added and is not recorded, so `status` keeps naming it (half a stack would come back as
  "new" with its other half added twice).
  Rejected: rewriting `config.sh` from the detection (loses the team's values), or adding a check line per stack
  (the hooks know only `CHECK_TYPECHECK`/`CHECK_TEST`).
- **Installs by a kit before the adapters are "unknown"** (decided with the lead, after the local AI review): such a
  kit looked only at the root and picked one stack, so its manifest says nothing about folders, and a team may have
  left a folder out on purpose (`pnpm -r test`). The manifest's kit version decides: below `ADAPTERS_SINCE` (1.7.0),
  unreadable, or no manifest → unknown, never "new". Then `init` adds no check, writes `SLICKRAILS_STACKS` with the
  stacks found now and says so in one line; `status` shows "recorded stacks: unknown — slickrails init records them".
  This needs the release to be at least 1.7.0 (CHANGELOG): a test checks it against the `v*` tags (every tag without
  `stacks/lib.sh` below `ADAPTERS_SINCE`, every tag with it at or above), so a release as 1.6.1 turns it red.
  Rejected: (2) writing `SLICKRAILS_STACKS` on every install, which would break the byte-for-byte promise for
  one-stack repos; (3) counting only new root stacks without a record, which keeps the baseline but misses exactly the
  case behind SLI-303 (a `laravel/` folder that comes later) and still misreads old root picks (Python plus Node).

## Where it lives
- `stacks/lib.sh`: `STACK_ORDER`, `stacks_detect` (STACKS, STACKS_WEAK, STACKS_ALSO, STACKS_ODD), `stacks_label`,
  `stacks_names`, `stacks_commands`, `stacks_dir` (folders are kept with spaces as `%20`); part 2: `stacks_recorded`,
  `stacks_new`, `stacks_record`, `stacks_append`, `stacks_add`.
- `scripts/status.sh`: the "Stacks" row and "new since the last init".
- `stacks/<name>.sh`: the adapters; `stacks/node.sh` also picks the package manager (`node_prepare`).
- `install.sh`, sections "stack detection", ".slickrails" (config.sh) and "workflows" (CI, Dependabot, Playwright).
- `tests/init-baseline.sh`, `tests/fixtures/init-baseline/`: the proof.
- `tests/run.sh`: sections "init output is unchanged …", "stack adapters: …", the stack tests in "stack and package
  manager detection", the `stacks/` checks in "bootstrap" and "upgrade (sparse)".

## How to test it
1. `sh tests/run.sh` — the `init baseline:`, `stacks:` and `stack:` lines, `bootstrap: the clone has the stack
   adapters`, `upgrade: an install from before the stack adapters gets stacks/`.
2. By hand: a repo with `pyproject.toml`, `tests/` and `web/package.json` with a `test` script, then
   `slickrails init` → "Detected stacks: python, node in web/", `CHECK_TEST="python3 -m pytest -q && (cd web && npm
   test --if-present)"`, `ci.yml` is `ci-python.yml`, and a `CI:` warning that it does not set up `web/`.
3. A repo with only `api/go.mod` → `(cd api && go test ./...)`, no `ci.yml`, a `CI:` warning.
4. Part 2: init a pnpm repo, change `CHECK_TEST`, add `api/go.mod` → `slickrails status` says "new since the last
   init: go in api/"; `slickrails init` → `CHECK_TEST="<yours> && (cd api && go test ./...)"`, the rest unchanged.

## Limits & open items
- One folder level only; a workspace like `apps/web/package.json` is not found (point `CHECK_TEST` at the workspace
  runner, as before).
- One folder per stack; a second folder with the same stack is named, not checked.
- CI does not set up stacks outside the root (SLI-305 for code in a folder).
- Dependabot and `security.yml` still look at the root only.
- A stack that comes later is named by `slickrails status`, not by the session check; a stack that moved to another
  folder is not seen as new.

## History
- 2026-12-02: created (SLI-304, part 1): adapters, several stacks, folders, helper files, CI warnings.
- 2026-12-02: local AI review of the first push. Symptom: a Python root without `tests/` next to a `frontend/` with
  tests lost its stack and `ci-python.yml` silently; a folder `-legacy` became `(cd -legacy && …)`. Cause: the root's
  fallback ran only when no stack at all was found; the folder filter allowed a leading `-`. Fix: the root keeps its
  stack next to folder stacks (except a helper `package.json`), dropped root files are named, `-` folders are skipped
  (commit "a root stack without checks stays …"). Then, from the lead: folders with spaces are quoted, names with a
  quote or `$` are named instead of written into `config.sh`.
- 2026-12-02: lead's review of PR #27: `android/`/`ios/` counted as stacks (React Native got `(cd android &&
  ./gradlew test)`, Flutter `gradle test`) → skipped; a newline in a folder name broke init → named like a quote; a
  kit without `stacks/` now says "run slickrails upgrade". A test each, plus a yarn frontend without typecheck.
- 2026-12-02: the Windows CI of PR #27 was red: every file of all three baselines differed. Cause: a Windows checkout
  (core.autocrlf) has CRLF fixtures and templates, and the baseline hashed raw bytes. Fix: `tests/init-baseline.sh`
  hashes without `\r` (also the `.gitignore` prep), leaves out the manifest's hash column (the bytes as installed,
  checked per file anyway), and `tests/run.sh` compares the fixtures without `\r`. Fixtures rewritten for the
  manifest line only, with the installer from 960c492; no `.gitattributes`.
- 2026-12-02: part 2 (own PR for size): `slickrails status` names a stack that came after init, `init` adds its checks
  behind the team's values (`SLICKRAILS_STACKS`).
- 2026-12-02: local AI review of part 2: a folder `R&D` or `a|b` went into `SLICKRAILS_STACKS`, and the `sed` that
  rewrites it on a later init broke `config.sh` (and stopped init halfway). Fix: `&` and `|` join the names that are
  named instead of taken (one list in `stacks_detect`); the rewrite only writes when `sed` succeeded. A test.
- 2026-12-02: local AI review of part 2: a repo with its own `ci.yml` has no CI line in the manifest, which read as
  "no stack", so the root stack was new on every init and its check was added again. Fix: init records the stack when
  a `ci.yml` is already there; an older install with its own `ci.yml` and no record is unknown and left alone. A test.
- 2026-12-02: local AI review of part 2: an install by the kit before the adapters would have had folder stacks
  added as "new" on its first init after the upgrade. Fix: such installs are unknown (manifest version below 1.7.0,
  unreadable or missing); init only records the stacks. Tests for an old kit, no manifest, no version.
- 2026-12-02: review of PR #28 (rails-review-sli-304): a stack whose check init could not add (the team's own
  `CHECK_TEST` form) was still recorded, so `status` stopped naming it. Fix: per stack, nothing is added and nothing
  recorded when a line it needs is in the team's form. Plus a test of `ADAPTERS_SINCE` against the release tags, and
  `for-tools.md` names every case that writes `SLICKRAILS_STACKS`.
- 2026-12-02: nits from the re-review of PR #28: for a new stack whose `CHECK_*` line is in the team's own form,
  `status` says "add by hand (CHECK_TEST in your own form)" instead of "slickrails init adds them" (a test); the
  version test uses `stacks_version_lt` from `stacks/lib.sh` instead of a copy.
- 2026-12-02: local AI review after the rebase onto main: a `config.sh` without a final newline got the record
  glued onto its last line (`REVIEW_ON_ERROR="block"# The stacks ...`), which broke sourcing. Fix: `stacks_record`
  adds the missing newline first. A test.
- 2026-12-02: SLI-305, part 1 (PHP, see `php-laravel.md`): two optional adapter parts, `<name>_staged` (a pre-commit
  check of staged files; `stacks_commands` sets `STACKS_STAGED`, a fresh `config.sh` gets it as `CHECK_LINT_STAGED`,
  `stacks_add` appends it) and `<name>_note` (a comment line in `config.sh` and a warning). A root stack without a CI
  template is recorded in `SLICKRAILS_STACKS`, so a second init does not add it again. A root `package.json` without
  scripts next to a weak PHP root is PHP's helper, as next to Python.
- 2026-12-02: SLI-305, part 2: optional adapter part `<name>_ci_folder` — a CI template that finds its folder itself
  (`ci-php.yml`) also serves a repo whose only stack is in a folder; such a repo gets it without the CI warning.
- 2026-12-02 (SLI-324, B13 of the external review): Python is detected by `requirements*.txt` or `pyproject.toml`,
  but `ci-python.yml` let setup-python's pip cache look only for `requirements.txt` (a repo with only
  `requirements-dev.txt` had a red CI), and the pip-audit step in `security.yml` ran only for `requirements.txt`
  or `pyproject.toml`. Now the cache gets `cache-dependency-path` with both patterns, and the audit runs for any
  `requirements*.txt`; without `requirements.txt` and `pyproject.toml` it audits each of them. The init baseline
  fixtures got the new hashes of `security.yml` (all three repos) and the Python `ci.yml`; nothing else changed.
  Tests: the cache keys and the step condition in the templates, the audit step's script run with stand-ins.
- 2026-12-03 (SLI-329): the `<name>_ci` part and the eight `templates/workflows/ci-<stack>.yml` are gone. A repo with
  one stack gets its `ci.yml` put together from the same pieces (`templates/workflows/ci-stacks/<name>.yml`) as one
  with several: set up and install, then the checks from `config.sh` once. A new adapter needs a piece, not a CI
  template; without one the stack gets no CI. The warning about a folder that is gone is only for the `ci.yml` init
  put together, known by its first line alone (a team's own `ci.yml` with that line further down gets none). Tests:
  each stack's `ci.yml` in `OS_CASES` (including Rust's `components: clippy, rustfmt`), the marker in a later line.
