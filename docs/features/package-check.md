# Package check before an agent installs a dependency

**Status:** active · **As of:** 2027-01-02 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
From the Code Guardian comparison (see `guard-destructive-and-guardrails.md`): Code Guardian advertises a reputation
check before a new dependency, but its public docs only show `npm audit`. AI agents install packages by name, and a
name the model made up is how slopsquatting gets in: someone registers the made-up name and waits. Dependabot and
`npm audit` only look after the fact. The maintainer: build it, without code bloat, efficient and safe.
The check protects agents from made-up package names; it is no protection against someone who wants to get around it
on purpose.
2027-01-02, the maintainer: the check must never make the guard run past its hook timeout of 10 s, because a hook
past its timeout does not block at all. Count the check's time from the guard's start, not from the check's own.

## Decisions
- **Part of the Bash guard, not a new hook.** `bash-guard.sh` calls `dep-check.sh` only when a simple command starts
  with a package manager; no new hook entry, no new merge path in the installer, the same human way out.
- **One signal blocks:** the package was first published less than 30 days ago (`SLICKRAILS_DEP_MIN_DAYS`) and, on
  npm, had fewer than 1000 downloads last week (one small request settles most installs; the full registry document
  of a popular package is megabytes). That is the attack: a made-up name someone has registered since.
- **"Not on the registry" only points it out** (changed 2026-10-29, first version blocked it): the install fails by
  itself, so blocking protects nothing, while workspace packages of a monorepo and packages from private registries
  (`.npmrc`, `.yarnrc.yml`, `pyproject.toml` sources, …) are not on the public registry either and were blocked by
  mistake. Reading every tool's registry config to tell them apart would be code that never ends.
- No name-similarity list against popular packages: it needs a data file that ages, and a typosquat is almost always
  young and unused, which the age signal catches.
- **Fail open** when curl is missing or a registry does not answer (3 s per request; all lookups end 7 s after the
  check's own start when it runs on its own, 8 s after the guard's start when the guard calls it, 6 s after the
  guard's start in the guard's foreground fallback, see below): no network is no
  reason to stop work. The guard relays the note with the names it could not check. If there are packages to check
  and curl is missing, `dep-check.sh` exits 3 and the guard gives one note per session (SLI-176, SLI-341).
  A crash of `dep-check.sh` does not block.
- **The time counts from the guard's start** (2027-01-02): `bash-guard.sh` notes its start (`date +%s`) and hands it
  to `dep-check.sh` as `SLICKRAILS_GUARD_START`, in the background call and in the foreground one. It always sets the
  value itself, so an inherited one is replaced, and the checked command is data on stdin, never run, so it cannot
  set it. With a start that is a whole number without a leading zero and not in the future, the lookups end 8 s
  after it (each request at most 3 s and what is left); with none, or an invalid, leading-zero or future one,
  `dep-check.sh` keeps its own 7 s. What is not looked up in time passes as "not checked". Worst case in the
  background call: 8 s plus up to 1 s from whole seconds, under the 10 s. In the foreground call (no temporary
  folder) the new scan and the safety net run after the lookups (up to about 2.3 s on Windows), so the guard hands a
  start 2 s earlier: the lookups end 6 s after the real start (about 7 s with whole seconds) and the guard after
  about 9.5 s. That path has less margin than the background one.
- **Scope:** names on the command line of `npm/pnpm/bun install|i|add`, `yarn add`, Yarn Classic's `yarn global add`, `pip install`,
  `python -m pip install`, `uv add`, `uv pip install`, `poetry add`, `composer require`, `composer global require` (also `req`/`r`, global flags like `-n` before the subcommand, and
  `php [path/]composer.phar …`). Global flags before the subcommand count for npm/pnpm/yarn/bun too
  (`npm --silent install`, `npm -g i`, `pnpm -C web add`, `yarn --cwd web add`), and env prefixes (`VAR=x`, also
  quoted) are dropped before. Not: lockfile installs, `-r`/`-c` files, local paths,
  URLs, git sources. A new version of an existing package is not "young".
- **composer require against Packagist (SLI-307), in `dep-check.sh` itself** (lead decision 2026-12-03, "variant
  A"): Packagist is a third ecosystem in the same pattern as npm and PyPI; a module that only PHP repos get would
  need its own init logic and would not be leaner. The SLI-303 rule "PHP changes no file every repo gets" was about
  SLI-305's scope. Conditions: the branch runs only for `composer require` and `composer global require`; every
  other command asks exactly what it asked before (tested); timeout and failure handling as for npm and PyPI.
  One request (`packagist.org/packages/<vendor>/<name>.json`) gives both signals: blocked when `package.time` is
  younger than `SLICKRAILS_DEP_MIN_DAYS` and the package had fewer than 1000 downloads last month. A version's
  `time` is not used (it comes from the author's composer.json). Platform packages (`php`, `ext-*`, `lib-*`) have no
  slash and are skipped, so are flags and `-d <dir>`; `vendor/pkg:^2`, `=^2`, `@dev` keep the name only.
  `--repository` on the command line or `"repositories"` in `composer.json` (the one in `-d`/`--working-dir <dir>`,
  if given): no Packagist lookup, a note says so.
- **Way out:** the human installs it themselves, or starts the agent with `SLICKRAILS_ALLOW_NEW_DEPS=1`.

## Where it lives
- `templates/dep-check.sh` (→ `.slickrails/dep-check.sh`) — parsing, registry lookups, verdict.
- `templates/bash-guard.sh` — the call at the end.
- `tests/run.sh` section "package check" — a curl stub with fixtures, no network.

## How to test it
1. `sh tests/run.sh` — `package check: …`.
2. Against the real registries:
   `printf 'npm install some-made-up-name-xyz\n' | sh .slickrails/dep-check.sh; echo $?` → the note that the name is
   not on the registry (check the spelling) and exit 0, `npm install lodash` → 0. A name that is not there only
   gets the note (see Decisions); blocking is what a young, little-used package gets, and the suite's young-package
   fixtures (curl stub) show it with exit 2.
   Last run 2026-10-29: lodash, @types/node, left-pad, requests, numpy, flask passed (checked, not skipped);
   made-up names on npm and PyPI were blocked then (before a missing name became a note).

## Limits & open items
- npm, PyPI and Packagist only; cargo, go, gem are not checked. A composer.json with any `repositories` entry turns
  the composer check off for that repo. Laravel repos with asset-packagist (npm-asset) or a private Satis usually have
  one, so the check is off there. Telling which vendor comes from which repository is not possible offline:
  `composer`- and `vcs`-type repositories only name a URL, and which packages live there only a network call shows
  (the Satis `packages.json`, the foreign `composer.json`), which the budget of a few seconds and missing credentials rule out.
  Asking Packagist anyway is no option either: a private name that also exists there as a young package would be
  blocked, although composer installs the private one.
- `npx <pkg>` and `pipx install` are not checked; neither are packages pulled in by a lockfile change in a PR (a CI
  check on new lockfile entries is the obvious next step).
- PyPI has no download numbers in its API, so an old but abandoned package passes.
- The package manager can be spelled with a slash-delimited executable path such as `.venv/bin/pip`, and pip
  and Python 3 accept command spellings such as `pip3.12` and `python3.12`. The package parser treats literal
  single- and double-quoted arguments as one word and takes simple command lines from the Bash guard.
  Shell expansions and executable paths containing whitespace are outside the guard's package-check scope.
- For npm, an unknown option with a separate value before the subcommand makes the parser read the value
  as the subcommand. The `--opt=value` form always lets the parser skip the option and its value together.
- A `cd` earlier in the same Bash call is followed (`cd sub && composer require …` reads `sub/composer.json`,
  `cd web && npm install …` reads `web/.npmrc`), also one inside `( … )` for the commands after it; a folder held in a
  variable (`cd "$D"`) or `cd -` counts as the current one. npm itself takes the project `.npmrc` from the nearest
  folder with a `package.json`; the check only looks in the folder the command runs in.
- pip's own settings (`PIP_NO_INDEX`, `no-index` in pip.conf) are followed for the platform's usual file places
  (Linux/XDG and macOS); the site file is the active virtualenv's (`VIRTUAL_ENV`), a system Python's own prefix is
  not looked up. Lines configparser would reject (inline comments) are read as no setting, so the lookup happens; a
  header with text after it is read as configparser reads it (`[freeze] note` is `[freeze]`). uv's own `UV_NO_INDEX` is not read: uv commands are always looked up.
- Tested against the real registries once by hand; the suite uses fixtures shaped like the real answers.
- A registry setting the check cannot resolve on its own (one that needs the shell or the tool to expand it) counts as
  a private registry, so the package is not looked up.
- Open (the same in 1.9.1): settings files in other places (among them pip's own folder on macOS and a virtual
  environment's) and other ways of setting a registry are not fully honoured yet, so a private package name can
  still reach the public registry there. The other ways: some environment settings and their spellings, settings that
  belong to another tool than the one installing, a setting given only for the one command, and a command-line
  registry that should win over the environment. Recognised since 1.10.0, by its host: a private registry or mirror
  in `NPM_CONFIG_REGISTRY` or the `.npmrc` of the folder or the home folder (npm), and in `PIP_INDEX_URL`,
  `UV_INDEX_URL` or `UV_DEFAULT_INDEX`, else in `~/.config/pip/pip.conf`, `~/.pip/pip.conf` or `/etc/pip.conf`
  (pip and uv), so package names meant for it are not sent to the public registry from there. pip's own no-index
  setting is read from more places, the way pip reads it (see the history, 2026-12-11).
- The check protects agents from made-up package names, nothing more; it is a help, not a sandbox, and no protection
  against someone who wants to get around it on purpose. Unusual spellings of a registry address or switch are known
  gaps.

## History
- 2026-10-29: created
- 2026-10-29: symptom (found by the real claude review): `pip install "made-up>=1"` and `npm install "made-up@<2"` were never checked → cause: tokens with < or > were skipped as redirects before the version was cut off → fix: only a token starting with < or > is a redirect; the specifier test now checks the lookups, not just the exit code.
- 2026-10-29: symptom (full real claude review): an internal package (`@acme/internal-lib` with `@acme:registry` in .npmrc, `pip install --index-url …`) was blocked as "does not exist" → cause: every name was looked up on the public registry → fix: no lookup for another registry on the command line, a scope mapped in .npmrc, or a non-public default registry (npm and pip/uv config).
- 2026-10-29: symptom (full real claude review): workspace packages (`npm install @acme/utils -w apps/web`) and packages from a project index (`[[tool.uv.index]]`, `.yarnrc.yml`) were blocked as "does not exist" → cause: a public-registry 404 was treated as a threat, though the install fails by itself → fix: only a young, little-used package blocks; a missing name is pointed out (see Decisions).
- 2026-10-29: symptom (real claude review): a registry answer without a first-publish date (PyPI without `releases`, npm without `time.created`) blocked the package as "0 days old" → cause: a missing date fell back to today → fix: no date → not checked, with a note.
- 2026-11-02: symptom (real claude review): a package published today passed with a decoy `"created":"2015-…"` in its package.json, and `npm install -f <pkg>` / `pnpm add -w <pkg>` skipped the check → cause: the first "created" anywhere in the packument was taken, and -f/-w counted as value options for every ecosystem → fix: the registry's own field (jq/node, else the last top-level "time" object); value options per ecosystem.
- 2026-12-03 (SLI-323, A15): the budget (7 s) was only checked before each package, so a package started at 6 s
  could still run two 3 s requests and pass the guard's 10 s hook timeout. Fix: before each request the rest of the
  budget is computed and `--max-time` cut to it; with nothing left the package is "not checked".
- 2026-12-03 (SLI-307): `composer require` went through unchecked, so a made-up PHP package name reached the install.
  Added the Packagist branch (see Decisions); tests through the curl stub, no network.
- 2026-12-03 (PR #48, maintainer): `composer req`, `composer r`, `composer -n require` and
  `php composer.phar require` went through unchecked → cause: only `composer require` right after `composer` was
  recognised, and the guard handed no `php …` command to the check → fix: aliases, leading flags and composer.phar
  in `dep-check.sh`, `php` in the guard's filter; `composer remove`/`run` stay unchecked (tests for each form).
- 2026-12-03 (PR #48, maintainer, A3): `B="x y" composer require`, `npm --silent install`, `npm -g i`,
  `pnpm -C web add`, `yarn --cwd web add`, `composer -d sub require` went through unchecked, and `composer require -d
  app` read the `composer.json` of the current folder instead of `app/` → cause: an env value with quotes was not
  dropped, flags were only expected after the subcommand, the repositories check looked at `./composer.json` only →
  fix: the guard drops quoted env values; dep-check skips global flags (and their values) before the subcommand and
  reads `composer.json` in the `-d` folder; a `--registry` before `install` still means no public lookup.
- 2026-12-03 (SLI-334): symptom: the notes "not checked" and "check the spelling" never reached the agent or the
  human → cause: `dep-check.sh` wrote them to stderr and the install went on (exit 0), and a hook's stderr at exit 0
  is only logged → fix: the notes go to dep-check's stdout, the guard hands them out as hook JSON with its own notes
  (on a block they ride along with the reason on stderr). Tests read the guard's stdout.
- 2026-12-03 (SLI-335, follow-up to PR #48): `pip -q install`, `uv --quiet add`, `poetry -C sub add`,
  `yarn workspace <name> add` went through unchecked, and `cd sub && composer require` / `cd web && npm install` read
  the configuration of the current folder (a root `composer.json` with repositories or a root `.npmrc` with another
  registry switched the check off for a subfolder that has neither) → cause: options were only skipped before the
  subcommand for npm-like tools and composer, `yarn workspace` was not known, and the configuration was read where the
  hook runs → fix: one list of value options per tool (`takes_value`), used before and after the subcommand alike (the
  two lists had drifted apart: `pnpm add -F web x` looked `web` up as a package); `yarn workspace <name>` is skipped;
  a `cd` in the same call moves the folder whose `composer.json` / `.npmrc` counts; `composer -dapp` (value glued on)
  reads `app/composer.json`. Counter-tests: `pip -q list`, `uv -q sync`, `poetry -q install`,
  `yarn workspace <name> run` ask nothing.
- 2026-12-03 (SLI-335, review of this PR): symptom: `yarn add -C left-padx` and `yarn add -F left-padx` were no longer
  checked (on main they were) → cause: the shared list of value options counted `-C` and `-F` as taking a folder or
  filter for yarn too, but yarn's `add -C` is `--caret` and `-F` is `--fixed`, without a value, so the package name was
  skipped as their value → fix: yarn has its own list without `-C`/`-F` (yarn names a folder only with `--cwd`);
  `pnpm -C web add x` still skips `web`. Tests for both yarn flags (red first) and for pnpm `-C`.
- 2026-12-04 (SLI-341): symptom — `npm --loglevel silent install X`, `pnpm --reporter silent add X`,
  `uv --python-preference only-system add X`, `yarn global add X`, `.venv/bin/pip install X` and
  `pip3.12 install X` went unchecked. Cause — the option table lacked those three value options, the Yarn
  subcommand matcher omitted `global`, and the guard and package parser expected bare, unversioned tool names
  (or just `pip3` / `python3`). Fix — add the options per tool, recognise Yarn Classic's `global add`, and use
  the executable basename and Python 3 version forms. The check returns before testing for curl when the parser
  finds no package names. Tests cover each form through the guard with stub registries, option values on either
  side of the subcommand, and common commands that should make no registry request or package-check note.
- 2026-12-04 (SLI-341 rework): `npm --tag next install X` and `npm --prefix "my app" install X`
  skipped the check because the option table omitted some values and the parser split quoted arguments on spaces.
  The shared table now covers common [npm config options](https://docs.npmjs.com/cli/v11/using-npm/config/),
  and the parser keeps quoted words together before and after the subcommand. npm's leading `-v` and
  `--version` now skip registry lookups because npm prints its version and exits.
- 2026-12-04 (SLI-341 rework): `python3 -I -m pip install X` and `python -X utf8 -m pip install X` skipped the check
  because the parser expected `-m` immediately after Python. It now consumes
  [Python interpreter options](https://docs.python.org/3/using/cmdline.html) before `-m pip`, including `-X`
  and `-W` with values. Only pip's arguments are scanned for a registry override.
- 2026-12-04 (SLI-341, review): an unclosed quote made the new word splitter drop the whole command, so
  `npm install X "a;b"` (cut at `;` by the guard when jq is missing) went unchecked, where the old splitter still
  checked X → cause: the splitter returned no words for an unclosed quote → fix: it falls back to plain words without
  quotes, so the names before the cut are still checked.
- 2026-12-04 (SLI-341, second rework): `pip install "requests >= 2"` skipped the registry lookup because
  splitting off the version left a trailing space that failed name validation. Name extraction now stops at
  whitespace in all three ecosystems.
- 2026-12-04 (SLI-341, second rework): `npm -v --no-version install X` went unchecked because the parser
  stopped at `-v` before seeing `--no-version`. It now continues past version flags to check install arguments.
- 2026-12-04 (SLI-341, second rework): `python3 -Im pip install X` went unchecked because the parser
  expected a standalone `-m`. A cluster of supported interpreter flags ending in `m` now takes the
  next word as the module.
- 2026-12-04 (SLI-341, second rework): `npm --fetch-timeout 60000 install X` went unchecked because
  the value option table omitted `--fetch-timeout` and the parser read `60000` as the subcommand. The
  table now includes npm's fetch timeout and retry settings, `--maxsockets`, `--node-options`, and
  `--heading`. npm defines `--usage` as a Boolean flag. [npm config reference](https://docs.npmjs.com/cli/v10/using-npm/config/)
- 2026-12-10 (outside review): installs that went unchecked. `--registry=https://registry.npmjs.org` and `-i
  https://pypi.org/simple` named the public registry and were skipped as "another registry"; `--extra-index-url`
  (pip, uv) and uv's `--index` add an index while PyPI stays in play, and were skipped too. Now only an option that
  replaces the registry (`--registry`, `-i`, `--index-url`, `--default-index`) with a value that is not the public
  one skips the check. An npm alias (`foo@npm:pkg`) was dropped for its colon; the package after `npm:` is checked
  now. `python -mpip` (module glued to `-m`) and `php -d memory_limit=-1 composer.phar require` (php options before
  the phar) were not recognised as installs; both are. A `SLICKRAILS_DEP_MIN_DAYS` that is no number made the age
  test error out and let every package through; it falls back to 30 now (0 stays 0, a deliberate choice).
  The public registry is recognised by its host (`https://registry.npmjs.org`, `https://pypi.org`), not by a
  substring: `registry.npmjs.org.corp.test` is another registry.
  Decided, not a gap: with uv `--index` (or `--extra-index-url`) a package the private index serves is still looked up
  on PyPI, and a young public package of the same name blocks the install. That is the dependency-confusion case the
  check exists for; the human installs it or starts the session with `SLICKRAILS_ALLOW_NEW_DEPS=1`.
- 2026-12-10 (local AI review, fourth round): (1) `php -d memory_limit=-1 composer.phar require x` read php's own
  `-d` as composer's working folder (`memory_limit=-1`), missed the `composer.json` here and could check a package
  from a private repository against Packagist. Fix: composer's `-d`/`--working-dir` and `--repository` are looked
  for only from composer's first own word on. Tests: `php -d <setting>` and `php -d<setting> -c <ini>` before the
  phar read the `composer.json` in the current folder. (2) uv `--index`, decided by the maintainer, both sides:
  the check still looks up every name on PyPI, so with a private index the names of internal packages reach PyPI
  (a data flow out); skipping them instead would let a young public namesake in, which is the dependency confusion
  the check exists for. Closed stays closed. The way out for a team whose package names must not leave: install
  without the agent, or start the session with `SLICKRAILS_ALLOW_NEW_DEPS=1` for that install.
- 2026-12-11 (local AI review, seventh round): `pip install --no-index --find-links ./wheels --extra-index-url …`
  sent the internal name to PyPI, though pip uses no index at all with `--no-index`. Now `--no-index` means no
  lookup, whatever extra indexes are named. Test: that command makes no PyPI request.
- 2026-12-11 (local AI review, eighth round, released by the maintainer): with `PIP_NO_INDEX=1` (or `no-index` in a
  pip config file) pip asks no index at all, like `--no-index`, but the check did not see it and sent the internal
  name to PyPI. Cause: only the command line was read. Fix: dep-check reads the setting the way pip's own code does
  (checked against pip's `configuration.py` and `cli/parser.py`): `PIP_NO_INDEX` wins; otherwise the files in pip's
  order (global, user, the active virtualenv's, the one `PIP_CONFIG_FILE` names; the user files only when that names
  no existing file, none at all for `/dev/null`), the last one wins, `[install]` over `[global]`. Values are read as
  pip reads a truth value (1, y, yes, t, true, on, any case); an empty value is unset; `[DEFAULT]` fills the sections
  a file has; a key may start with `--`. Only the literal `pip --isolated` isolates pip's settings (no environment,
  no user files): then the lookup happens. `PIP_ISOLATED_MODE` does not, pip reads it after its settings. uv reads
  none of this and stays checked. Tests: per environment (several truth values), per pip.conf, per
  `PIP_CONFIG_FILE` and per virtualenv without a request; counter-checks without the setting, with `0`/`false`, an
  `[install]` that says no, another command's section, `--isolated` and uv look it up.
- 2026-12-26 (local AI review, ninth round): an indented `no-index = true` (the first key of `[install]`, or one
  as deep as the key before it) was skipped as a continuation line, so the name went to PyPI although pip asks no
  index. Cause: every indented line was read as a continuation. Fix: as configparser, a line continues a value only
  when it is indented deeper than that value's key; blank and comment lines do not end the value. Tests: both
  indented keys make no request; a `no-index` indented under another key, also across a blank and a comment line,
  is part of that value and looked up.
- 2027-01-01 (review of the change, and CI on Linux): symptom: `pip install -i https://PyPI.org/simple <young
  package>`, a `.npmrc` naming `Registry.npmjs.org`, the old PyPI host `pypi.python.org` and npm's mirror
  `registry.yarnpkg.com` were taken for private registries, so the package was not looked up; and a `no-index` under
  `[freeze] note` counted for the section before -> cause: the host was compared as written (host names ignore case),
  only one name per public registry was known, and a header had to end with `]` -> fix: the host is compared in lower
  case, and the other names count as public; a header runs from `[` to the last `]`, as in configparser. Then, from
  reading the change: a login part before the host (`https://user@pypi.org/simple`), a trailing dot (`pypi.org.`) or
  no scheme also made the public registry a private one -> the host is now cut out of the address (no scheme, path,
  login part, port, trailing dots) and compared whole. Tests: each form is looked up; `[install] note` is `[install]`;
  `registry.npmjs.org.corp.test` stays another registry. Also: the pip.conf tests read the runner's `XDG_CONFIG_HOME` on
  Linux CI (pip does too), so the test helper now runs without it. Then the full suite: a comment inside the awk
  program had an apostrophe, which ended the single-quoted program, so dep-check.sh did not parse at all -> the
  comment has no quote now, and a test runs `sh -n` on every shell template.
- 2027-01-01: symptom (local AI review): `npm install --no-index <package>` (also `-i`, `--index-url` with pnpm,
  yarn, bun) went through unchecked -> cause: the option loop treated pip's and uv's index switches as registry
  switches for every tool, but npm and its relatives know only `--registry` and still install from the npm registry
  -> fix: for npm and its relatives the loop looks only at `--registry` and `--registry=`. Tests: each such switch on
  npm and pnpm leaves the check on; a private `--registry` on npm and `--no-index` on pip and uv still make no request.
- 2027-01-02: symptom (local AI review): a private registry or mirror in `.npmrc`, `NPM_CONFIG_REGISTRY` or pip's
  settings whose address holds a public registry's name (`registry.npmjs.org.corp.test`, a mirror path
  `/repository/registry.npmjs.org/`, a login part `registry.npmjs.org@npm.corp.test`) counted as public, so its
  internal package names went to the public registry -> cause: the configured address was matched as a substring, only
  the command line used the host rule -> fix: one shared function judges the configured address by its host with the
  command line's rule; CR, quotes and spaces around the value are dropped first (the quotes before the spaces, as npm
  reads `" https://…"`), so every public spelling is still looked up. `test.pypi.org` in pip's settings now counts as
  private, as it already did on the command line: it is another index, not PyPI. Tests: the name inside another host,
  in the path and in the login part, for npm and PyPI, and a quoted private address with spaces inside the quotes make
  no request; the public hosts in capitals, with a port, a trailing dot, quotes, spaces, a CR, no scheme and empty are
  still looked up.
- 2027-01-02: symptom (measured on a Windows runner): the guard spends about 2.4 to 2.8 s before it starts the
  package check, which then had 7 s of its own (up to about 1 s more with whole seconds) and the guard about 0.1 s
  after it: about 10.9 s in the worst case, past the hook's 10 s timeout, and a hook past its timeout does not block.
  The gap is in 1.9.1 and earlier -> cause: the budget counted from the check's own start -> fix: the guard hands the
  check its own start and the lookups end 8 s after it; an invalid or future start is ignored. Tests: 8 s gone makes
  no request ("not checked", exit 0), 6 s gone gives a lookup 2 s, a future, non-number or empty start is ignored,
  the guard replaces an inherited start in both ways it calls the check, the checked command cannot set it, and a
  slow registry ends at the guard's deadline.
- 2027-01-02 (review of the change): (1) symptom: without a temporary folder the check runs in the foreground and the
  new scan and the safety net follow it, so the guard could still end after about 11.3 s -> fix: there the guard
  hands a start 2 s earlier and keeps those 2 s for them (about 9.3 s). (2) symptom: a start with a leading zero
  passed the number check, and the shell's arithmetic read it as octal: dep-check stopped ("Illegal number", exit 2
  under dash, which the guard takes for a block) or took a much smaller start -> fix: a leading zero is ignored.
  Tests: the foreground call gets the start less 2 s; "0", "00" and a start with a leading zero are ignored; a start
  in dep-check's own second counts (--max-time 3 3 2); the slow-registry test checks the --max-time values too.
- 2027-01-02 (docs, before 1.10.0): the dossier still gave one 7 s budget for all lookups, its how-to expected exit 2
  for a made-up name (a missing name is a note and exit 0 since it stopped blocking), and a limit named a ready-made
  spelling -> the three deadlines (7 s alone, 8 s from the guard's start, 6 s in the foreground fallback) as the code
  sets them, the how-to expects the note, limits are named as classes, and the registry settings that are not fully
  honoured yet are listed as open, in the release text's words.
- 2027-01-02: release review of 1.10.0 -> the foreground figure was recounted after main was merged into the release: the guard's other checks after the lookups take about 9.5 s in all, not 9.3 s; the Limits section and the CHANGELOG say 9.5 s. The recount came in with that merge commit; this line records it.
