# PHP/Laravel stack

**Status:** active · **As of:** 2026-12-02 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
From SLI-305 (part 2 of SLI-303): "PHP/Laravel ist der erste neue Adapter auf dem Mechanismus aus SLI-304. Damit wird
slickrails in Laravel-Repos […] einsetzbar." (PHP/Laravel is the first new adapter on the mechanism of SLI-304, so
slickrails can be used in Laravel repos.) The company behind the ask keeps its Laravel code under `laravel/`; one of
its repos has Larastan installed but no `phpstan.neon` and no `analyse` script, another is Composer only, for
`npm-asset/*`.

The ticket is cut into three PRs (agreed with the lead): 1. detection, pre-commit/pre-push and the cases where a tool
is missing; 2. CI with `working-directory`, `composer audit` in its own `security-php.yml` and locally in
`php-check.sh`, Dependabot for Composer, the baseline rule and the Blade finding as a PHP section in `rules.md`
(`security.yml`, `dep-check.sh` and `ai-review.sh` unchanged); 3. `examples/php-laravel/` and trial runs against the reference
repos. This dossier grows with each part.

## Decisions
- **Detection** (`stacks/php.sh`): `composer.json` makes PHP; `artisan` (Laravel) or a `phpunit.xml[.dist]` gives it
  something to check. A `composer.json` alone (packages, `npm-asset/*`) is a helper file like Python without `tests/`:
  in the root it still makes the repo PHP (with nothing to run, said by init), next to another stack it is named.
  Laravel's own `package.json` (Vite, Tailwind, no `test` script) is a helper of PHP, as the one for Prettier is of
  Python, in the root and in `laravel/`.
- **Commands** in `config.sh`, chosen at init (editable): typecheck `composer analyse` when composer.json has that
  script, else `vendor/bin/phpstan analyse --no-progress` when there is a `phpstan.neon[.dist]`, else none; tests
  `php artisan test`, else `vendor/bin/phpunit`.
- **Larastan without a config** (seen in a reference repo): no typecheck that cannot run, but a comment line in `config.sh` and a warning
  from init ("PHPStan/Larastan is installed, but there is no phpstan.neon …"). Adapters got an optional part
  `<name>_note` for that.
- **Every PHP command goes through `.slickrails/php-check.sh`** (`templates/php-check.sh`, installed only with PHP):
  `(cd laravel && sh ../.slickrails/php-check.sh php artisan test)`. Without it a missing php is a bare
  "command not found" and the hook says only "tests is red". With it: "php not found in the hook PATH — … (fix: …)".
  Rejected: inline guards in `config.sh` (long, and `(cd x && command -v php || …)` reads wrong when `cd` fails).
- **Pre-commit through `CHECK_LINT_STAGED`** (decided with the lead), not a change to the git hooks: `sh
  .slickrails/php-check.sh staged laravel` runs `php -l` on the staged content of the PHP files and `pint --test` on
  them (the project's `vendor/bin/pint`, else a `pint` on the PATH). Blade templates and `vendor/` are left out.
  Adapters got an optional part `<name>_staged`.
- **A missing tool** (lead, as in SLI-176): in pre-commit no red, one yellow line and on — "php not found in the hook
  PATH — PHP syntax not checked (fix: …)", "pint not found … — PHP code style not checked (fix: …)", once each. In
  pre-push (`CHECK_TEST`, `CHECK_TYPECHECK`) a missing php or composer stays red, with what is missing and the fix;
  a missing `vendor/bin/phpstan` says "run composer install there".
- **The PHPStan baseline** may shrink but not grow (lead): the staged `phpstan-baseline.neon` of the project is
  compared with HEAD's, by the sum of the entries' `count` (or by messages when there are none); more is blocked, also
  without php. A baseline that is new in the commit is not checked (adopting PHPStan starts with one).
- **An existing `CHECK_LINT_STAGED` is kept** (lead): a PHP stack that comes later is added behind it with `&&`, like
  `CHECK_TEST`; a fresh `config.sh` gets the PHP check as its value.
- **A root stack without a CI template** (PHP until part 2) is recorded in `SLICKRAILS_STACKS`: the manifest names a
  one-stack repo's stack by its CI template, and without one a second init would have added PHP's checks again.
  Init warns that there is no CI template for it yet.

- **Part 2 — nothing for stacks a repo does not use** (lead, after the proposal to rewrite the init baselines): SLI-303
  says what is not found is neither installed nor run, and a skipped composer step in a TypeScript repo's
  `security.yml` would contradict it. So the TypeScript, Python and empty-repo baselines stay byte for byte, and no
  template of the existing stacks changes (no dogfood sync):
  - **CI:** `templates/workflows/ci-php.yml`, one template for PHP in the root and in a folder. A first step finds
    the PHP project by init's rule (`php_detect`: `composer.json` plus `artisan` or `phpunit.xml(.dist)`; root
    first, then one folder down in name order, not `android/`, `ios/`, `node_modules/`, `vendor/`, `-*` or a name
    init cannot write; none: the root), so a tooling `composer.json` in the root or a library in `api-client/`
    does not win over `laravel/`; a test checks that the search and init give the same folder. The setup steps run there (`working-directory: ${{
    steps.php.outputs.dir }}`); the checks run `config.sh` from the root as in every template. PHP 8.4 via
    `shivammathur/setup-php`, Composer's download cache keyed by `composer.lock`, `.env.example` → `.env` plus
    `key:generate` for Laravel, the Vite build when there is a `package-lock.json`. No `pint` in CI (review of #30):
    style is the pre-commit hook's, on the staged files; over the whole project, a repo with old style debts would
    be red in CI while its hooks are green. A run script gets the folder through `env:` (`DIR`), never as `${{ }}`
    inside the script. PHP as the only
    stack in a folder gets it (adapter part `<name>_ci_folder`); next to another stack, a folder still gets no CI.
    Rejected: substituting the folder into the template (the file would differ per repo and not be the template;
    it would need `place` with a template name, a manifest entry so an upgrade sees it unchanged, and YAML quoting;
    the lead weighed it again in the review of #30 and kept the runtime search).
  - **`composer audit` in CI:** `templates/workflows/security-php.yml`, its own workflow, installed only with PHP,
    in the PHP folder, also on the weekly schedule, with `--abandoned=report`. Not installed when a workflow of the
    repo's own already runs `composer audit` (init names the file; lead: a second CI audit is noise). Rejected: a step in `security.yml` (every repo gets it) or a
    PHP variant of `security.yml` (a duplicate, and a template change when PHP comes or goes).
  - **`composer audit` locally** (lead, after the local AI review: `CHECK_TYPECHECK` also runs in the Stop gate on
    every agent turn and in CI, and the hooks have no pre-push-only key without a template change): first in
    `CHECK_TYPECHECK` (`php-check.sh audit`), but it only calls Packagist when `composer.lock` differs from the merge
    base with the branch's upstream, committed or not; a branch without upstream (its first push) is compared with
    `origin/HEAD`/`main`/`master` as the Stop gate does (confirmed by the lead: "against HEAD" let a committed lock
    change slip through); with none of them (a repo without remote) every run audits once `composer.lock` exists —
    once too often rather than slipping through. Locally it asks whether THIS change brings
    in a vulnerable dependency; new advisories for dependencies nobody changed are reported by CI
    (`security-php.yml`, also on the schedule) instead of blocking every agent turn for a cause outside the change.
    Unchanged: one plain line, no network. In CI (`CI`/`GITHUB_ACTIONS` set) it is skipped. The exit code is
    the verdict (lead, re-review of #30): composer runs with `COMPOSER_AUDIT_ABANDONED=report`, as CI's flag, so
    abandoned packages do not fail it; exit 0 is green, any other exit with an audit JSON is red and names the
    packages from `advisories`, `filter` (composer 2.11's malware list) and `cooldown`. The JSON
    (`--format=json`) is read with `php -r` and `json_decode`, from its first line starting with `{` (PHP startup
    warnings come before it on stdout), php with `-d display_errors=stderr`; abandoned packages from it are a yellow
    line. No JSON: a network message is yellow, a composer before 2.4 ("audit is not defined") is yellow, exit 0 is
    green, anything else red with the output's first lines. `security-php.yml` passes
    `--abandoned=report`, so there too only advisories and errors are red.
    Packagist out of reach or slower than `SLICKRAILS_COMPOSER_AUDIT_TIMEOUT` (30 s): a yellow line, the push goes on
    (fail open, like the dep-check); no composer is red with the fix. Rejected: a cache of the result in `.git/`.
  - **`dep-check.sh` is unchanged:** a Packagist check of `composer require` (the package check against
    slopsquatting) is not part of SLI-305; "More registries: composer" stays open in the ROADMAP.
  - **Review rules:** a PHP section (`templates/rules-php.md`, German `templates/de/rules-php.md`) is appended to
    `.slickrails/rules.md` only in PHP repos, once (marker `<!-- slickrails:php -->`), behind the team's text: no new
    PHPStan baseline entries, and `{!! … !!}` with user data is a finding. The AI review reads `rules.md`, so
    `ai-review.sh` stays as every repo has it.
  - **Dependabot:** a Composer entry in the PHP folder (`directory: "/laravel"`), behind the variant of the other
    ecosystems. `install.sh` builds the file from `templates/dependabot/composer.yml` and records it as the variant
    `actions-composer[-npm][-pip]` (one template family, so it updates like the others); `place` got an optional
    template name for that. A folder name init cannot write safely is named (as in SLI-304) and gets no entry.

## Where it lives
- `stacks/php.sh`: detect, typecheck (audit first), test, staged, note, ci_folder, audit.
- `templates/workflows/ci-stacks/php.yml` (PHP's CI piece; `ci-php.yml` until SLI-329), `templates/workflows/security-php.yml`, `templates/rules-php.md` (+ `de/`),
  `templates/dependabot/composer.yml`.
- `templates/php-check.sh` → `.slickrails/php-check.sh`: the pre-push guard, `audit`, and the pre-commit check.
- `stacks/lib.sh`: `php` in `STACK_ORDER` (before `node`), `STACKS_STAGED` in `stacks_commands`, `stacks_notes`,
  `stacks_note_config`, `CHECK_LINT_STAGED` in `stacks_add`.
- `install.sh`: `CHECK_LINT_STAGED="$STACKS_STAGED"`, the note lines, the helper placed only for PHP, the record for a
  root stack without CI template, the CI warning; part 2: the CI template for a folder, `security-php.yml`, the
  rules section, the Composer entry for Dependabot (`place` with a template name).
- `tests/run.sh`, sections "PHP/Laravel adapter" and "PHP/Laravel adapter, part 2: CI"; the examples section checks
  `examples/php-laravel/` (built from the kit, its dossier, its checks in `laravel/`).
- `examples/php-laravel/`: the example (part 3), rebuilt by `scripts/build-examples.sh`.

## How to test it
1. `sh tests/run.sh` — the `php:` lines (stand-ins for php, composer and pint; a PATH without them).
2. By hand: a repo with `laravel/composer.json` (script `analyse`), `laravel/artisan`, `laravel/package.json` (Vite):
   `slickrails init` → "Detected stacks: php in laravel/", `CHECK_TEST="(cd laravel && sh ../.slickrails/php-check.sh
   php artisan test)"`, `CHECK_LINT_STAGED="sh .slickrails/php-check.sh staged laravel"`.
3. Stage a PHP file with a syntax error → the commit is blocked; with `PATH` without php → a yellow line, the commit
   goes through. Add an entry to `phpstan-baseline.neon` → blocked; remove one → fine.

4. Part 2: the same repo gets `.github/workflows/ci.yml` = `ci-php.yml`, `security-php.yml`, a PHP section at the
   end of `.slickrails/rules.md` and a Composer entry with `directory: "/laravel"` in `.github/dependabot.yml`; a
   TypeScript repo gets none of them.
5. Part 3: copy `examples/php-laravel/` out, `git init`, `git config core.hooksPath .githooks`, `composer install` in
   `laravel/`; commit a PHP syntax error → blocked; break `Amount::toCents`, commit, push to a bare repo → "Tests is
   red"; revert → the push goes out.

## Limits & open items
- The CI uses PHP 8.4 and SQLite as `phpunit.xml` says; MySQL, Dusk and `npm-asset/*` audits are not in SLI-305.
- A Packagist check in `dep-check.sh` (package age before `composer require`) is open (ROADMAP).
- Laravel tests that need MySQL (an app that opens its database while booting, also for Larastan) stay red in CI
  until the repo sets up a database there; a service container in `ci-php.yml` is not in SLI-305.
- A Laravel repo without `.env.example` gets no `.env` in CI: Larastan and `php artisan test` cannot boot there
  (slickrails' rule: `.env.example` is maintained).
- `php -l` checks the staged content; pint checks the working copy of the staged files (it takes paths).
- Only `phpstan-baseline.neon` in the project's folder is watched (not a `.php` baseline or another name).
- The `analyse` script is found by a text match in `composer.json`.

## History
- 2026-12-02: created (SLI-305, part 1): detection, commands, `php-check.sh`, staged check, baseline check.
- 2026-12-02: review of PR #29. Symptom: a staged file named `and&.php` or `x|y.php` garbled the syntax error
  message or broke it (`sed: bad flag`); `php artisan test` and `composer analyse` without `vendor/` failed with
  PHP's own error. Cause: the file name went unescaped into a `sed` replacement (also the folder prefix for pint);
  only `vendor/bin/*` was checked for vendor/. Fix: the name is put in front of php's lines and the prefix cut with
  the shell, no `sed`; artisan and composer scripts say "vendor/ not found in <dir>/ — run composer install there".
  Tests with a space, `&`, `|` and a folder `my app`.
- 2026-12-02: Windows CI of PR #29 red, 6 PHP tests. Cause (tests, not php-check.sh): the test PATH "without php"
  was a folder of launcher scripts; Git for Windows starts a hook's `sh` from the PATH and needs the real
  `sh.exe` ("cannot spawn .githooks/pre-commit"). That commit then left a file with a syntax error staged, which
  turned the next commits of the same test repo red (pint, baseline). And a file name with `|` cannot exist on NTFS.
  Fix: the PATH loses only php, composer and pint (only folders that hold them are replaced by launchers), and the
  `|` case is skipped on Windows with a SKIP line. php-check.sh itself passed on Git Bash (syntax error and pint
  blocked; names with a space and `&` handed over whole).
- 2026-12-02: part 2 (SLI-305): CI template for the root and a folder, `security-php.yml`, `composer audit` in
  pre-push, PHP review rules in `rules.md`, Dependabot for Composer in the PHP folder. Nothing changes for repos
  without PHP (lead's decision).
- 2026-12-02: local AI review of part 2. Symptom: the audit in `CHECK_TYPECHECK` would call Packagist on every agent
  Stop and every CI run, and turn them red on a new advisory unrelated to the change; abandoned packages (composer
  2.7+, exit 2) were reported as advisories. Fix (lead's decision): local audit only for a changed `composer.lock`,
  skipped in CI; the exit bitmask decides red (advisory) or yellow (abandoned). Tests for each case.
- 2026-12-02: second local AI review of part 2. Symptom: `security-php.yml` was red for abandoned packages alone
  (composer 2.7+ exits 2), unlike the local check; a new branch's first push compared `composer.lock` with HEAD
  and skipped the audit for a lock change already committed. Fix: the workflow reads the bitmask like
  `php-check.sh`; without an upstream the local check compares with origin's default branch (refines the lead's
  "without upstream: HEAD", reported to the lead). Tests for both.
- 2026-12-02: lead's confirmation: without upstream compare with origin's default branch; without any such ref
  (no remote) audit every time instead of comparing with HEAD. Tests: no remote → audited; with an upstream, an
  uncommitted lock change → audited; equal to the upstream → not.
- 2026-12-02: trial run of part 3 on a copy of a Laravel repo with code in a folder and Larastan installed but not
  configured.
  Symptom: `composer audit` reported "No security vulnerability advisories found" and three abandoned packages,
  and the local check blocked with "found advisories". Cause: composer 2.11 fails abandoned packages by default
  (`abandoned=fail`) with exit 1, the code the bitmask reading took for an advisory; `security-php.yml` would have
  been red too. Fix: locally the JSON decides (`--format=json`), CI runs with `--abandoned=report`; init adds no
  `security-php.yml` when the repo's own workflow already runs `composer audit` (all three trial repos have one).
  Tests: abandoned with exit 2 and with exit 1, output that is no JSON, the workflow's flag, an own audit workflow.
- 2026-12-02: review of #30. Symptom: the CI search took the first `composer.json`, init only one with `artisan` or
  `phpunit.xml(.dist)`: a tooling `composer.json` in the root plus `laravel/` set CI up in the root, `api-client/`
  plus `laravel/` in `api-client/`. Fix: the search uses init's rule; a test runs it and `stacks_detect` on five
  layouts and wants the same folder. Also: no `pint` in CI; the folder reaches run scripts through `env:`; a
  composer before 2.4 ("Command "audit" is not defined") is a yellow line, not red; the audit's timeout stops
  the whole process tree as the Stop gate does (composer is a PHP script; a plain `kill` left the php it started
  running, checked against the old code).
- 2026-12-02: re-review of #30 (lead, high). Symptom: with "advisories" empty in the JSON, `php-check.sh` ignored
  the exit code, but composer 2.11 also exits 1 for a package on its filter list (malware, `audit=fail` by default)
  or in cooldown: a malware package passed green locally while `security-php.yml` was red. Fix: the exit code
  decides, with `COMPOSER_AUDIT_ABANDONED=report`; the JSON only names packages (advisories, filter, cooldown,
  abandoned) and is read with `php -r json_decode` instead of grep/sed. Repro tests first (filter and cooldown
  with exit 1 were green): filter → red, cooldown → red, a PHP warning before the JSON plus abandoned → yellow,
  exit 0 without "advisories" → green. Checked against composer 2.11: abandoned only → yellow, an old Guzzle → red.
- 2026-12-02: part 3 (SLI-305): `examples/php-laravel/` (code in `laravel/`, `Amount::toCents` with PHPUnit tests
  and a dossier; built by `scripts/build-examples.sh`, played through by hand: a syntax error blocks the commit, a
  red test the push, after the revert the push goes out). Trial runs of `slickrails init` on copies of three
  reference repos, originals only read:
  - Laravel repo with code in a folder, Larastan configured: "php in laravel/", typecheck `composer analyse`, tests
    `php artisan test`, CI finds `laravel/`. Larastan does not boot without `.env` (the repo has no
    `.env.example`) and a database (the app opens it while booting).
  - Laravel repo with code in a folder, Larastan installed but not configured: the same, no typecheck but the note
    line and warning. Its tests need MySQL ("Connection refused"), out of scope. Its `composer audit`: no
    advisories, three abandoned packages; that run found the composer 2.11 exit code bug (entry above).
  - Composer-only repo in the root (`npm-asset/*`): "php" in the root, `CHECK_TEST` empty with init's warning (CI is
    red until a test command is set, as for every stack).
  - All three: their own `dependabot.yml` is kept (the kit's next to it as `.slickrails-new`), and their own
    workflow already runs `composer audit`, so no `security-php.yml` (see above). Before that fix, the second
    workflow was the duplicate the lead called noise.
  - Also: the reference repos' names stay out of this public dossier (the lead's rule); the earlier mentions here
    are replaced by a description.
- 2026-12-02 (SLI-324, A13 of the external review): the PHP pre-commit gave `php -l` the staged content, but pint
  reads the working copy. A style issue that was staged and fixed only in the working copy (not restaged) passed,
  and the commit took the unfixed file. Now, when pint is there and a staged PHP file has unstaged changes, the
  hook blocks and names the files: restage them (`git add`) or stash the rest (`git stash push --keep-index`).
  Test: a staged UGLY file fixed only in the working copy is blocked.
- 2026-12-03: SLI-329: `ci-php.yml` is gone; PHP's `ci.yml` is put together from its piece, the folder (`laravel/`)
  fixed at init instead of searched in CI. `security-php.yml` keeps its search, still checked against init's rule.
