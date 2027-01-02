# Changelog

All notable changes to slickrails are documented here.
Format: [Keep a Changelog](https://keepachangelog.com/), versioning: [SemVer](https://semver.org/).

## [Unreleased]

## [1.10.0] — 2027-01-02

Upgrade: `slickrails upgrade`, then `slickrails init` in each project. No new settings, nothing to switch on. What you
will notice:
- The Bash guard is slower: about 225 ms per command instead of 140 on a Mac, about 300 ms with a heredoc. On a
  Windows CI runner (Git Bash), measured: about 4.1 s per command instead of 2.4, about 5.5 s with a heredoc. The
  calls we measured stay inside the hook's 10 s timeout; making the guard faster is the next release's work.
- A command over 32768 bytes is blocked at once. Write the content to a file and pass the file.
- New blocks: every command the Bash guard's checks block in 1.9.0 and 1.9.1 (the same guard) is still blocked, and
  more are now: hidden spellings (`g\it`, `/bin/rm`, `'rm'`, `>|` onto a guardrail file), and a heredoc line that is
  itself such a command, for example in a commit message written with a heredoc. Write that text to a file and pass
  the file (`git commit -F <file>`).
- Package check: a private registry or mirror is recognised by its host when it is set in the `.npmrc` of the folder
  or the home folder, or in `~/.config/pip/pip.conf`, `~/.pip/pip.conf` or `/etc/pip.conf`, so package names meant
  for it are no longer sent to the public registry from there; pip's index switches no longer end the check for npm.
  Settings files in other places (among them pip's own folder on macOS and a virtual environment's) and other ways
  of setting a registry are not fully honoured yet, so a private package name can still reach the public registry
  there.

### Security
- pre-push always hands the AI review its base, empty included: a `SLICKRAILS_REVIEW_BASE=HEAD` in the pusher's
  environment emptied the diff of a new branch, and the push went out as "nothing to review".
- AI review: a missing temp dir is an ERROR that `REVIEW_ON_ERROR="block"` stops (it exited "not reviewed" before),
  and `REVIEW_TIMEOUT=0` counts as unset instead of killing every reviewer at once.
- A push to several branches with different review bases (a new branch next to an existing one included) is blocked
  while the AI review is on: one review cannot show what each of them gets, so push them one at a time. Before, the
  oldest base was taken, and a check one target had and HEAD took back could go unreviewed.
- commit-msg: the diff that `git commit -v` (or `commit.verbose`) puts below the scissors line no longer counts as
  commit text, and neither does any text below the first scissors line, which git drops with `-v` and the scissors
  cleanup (with `--cleanup=verbatim` the block says to write Why and What above it).
- AI review base: a push onto a branch whose tip HEAD does not build on (a rebase, a branch that went its own way,
  the default branch itself pushed there) is reviewed from the fork point of that tip and HEAD, so everything the
  target gains is shown, what main gained since included. A force push back to an older state is reviewed against
  the old tip, so what it removes shows as deletions; a push that resets one of several targets is blocked (push
  them one at a time), and a target without shared history is "not reviewed", which `REVIEW_ON_ERROR=block` stops.
- commit-msg: a comment string of letters (`core.commentString=NOTE`) is honoured, so git's comments and the
  `-v` diff below its scissors line do not count as commit text.
- Setup check: `python3` runs isolated (`-I`), so a `json.py` in the checkout is never imported; node is asked
  first, `NaN` and `Infinity` are no valid JSON, and jq is no fallback any more: without node and python3 the agent
  settings are not judged, and the check says so.
- Package check: php's own `-d <setting>` before `composer.phar` is no longer read as composer's working folder.
- Package check: `pip install --no-index` never asks PyPI, whatever extra indexes are named.
- Package check: pip set to ask no index by itself (`PIP_NO_INDEX`, or `no-index` in a pip config file, read as pip
  reads it) never asks PyPI either; `pip --isolated`, which ignores those, and uv are still looked up.
- commit-msg: `core.commentChar` and `core.commentString` are one setting, as in git: the value read last wins, so a
  global `commentString` no longer beats a `commentChar` in the repo.
- The local gate: an exported `REVIEW_CLI` and `REVIEW_ON_ERROR` win over `config.sh`, as in pre-push.
- Package check: the public registry named on the command line, `--extra-index-url`, uv's `--index`, npm aliases
  (`foo@npm:pkg`), `python -mpip` and php options before `composer.phar` no longer skip the check; a
  `SLICKRAILS_DEP_MIN_DAYS` that is no number falls back to 30 days instead of letting every package through.
- Package check: the public registry's host is compared in any case (`PyPI.org`, `Registry.npmjs.org`), also with a
  login part, a trailing dot or no scheme, and the old PyPI host and npm's yarn mirror count as public, on the command
  line and in `.npmrc`/pip settings; a pip.conf header
  with text after it (`[freeze] note`) is read as pip reads it.
- Package check: pip's and uv's index switches (no index, index URL, default index) count only for pip and uv.
  npm and its relatives know only their registry switch and still install from the npm registry with the others, so
  such a switch ended the check and a package published today went through unchecked.
- Package check: the registry in the `.npmrc` of the folder or the home folder, `NPM_CONFIG_REGISTRY`,
  `PIP_INDEX_URL`, `UV_INDEX_URL`, `UV_DEFAULT_INDEX`, `~/.config/pip/pip.conf`, `~/.pip/pip.conf` and
  `/etc/pip.conf` is judged by its host, as on the command line. A private registry or mirror whose address holds a
  public registry's name elsewhere (in another host, in its path, in the login part) counted as public, and its
  package names were sent to the public registry. `test.pypi.org` there now counts as a private index, as on the
  command line. Settings files in other places (among them pip's own folder on macOS and a virtual environment's)
  and other ways of setting a registry are not fully honoured yet, so a private package name can still reach the
  public registry there.
- Bash guard: the command scan reads a word the way the shell does, so four spellings no longer hide a command from
  the checks: a backslash inside a word (`g\it`, `--no-\verify`, `r\m`), a heredoc delimiter with `-` or `.`
  (`cat <<EOF-1`, which hid every line after it), a `>|` or `>&` redirect onto a guardrail file, and a command name with
  a path or in quotes (`/bin/rm`, `'rm'`, `/usr/bin/sed -i`, `/usr/bin/psql`). Quoted plain words (`--no-'verify'`,
  `"--no-verify"`, `'git'`) and paths split by quotes (`.git''hooks`) are read without their quotes.
  A `<<` opens a heredoc only where the shell reads one, so an array index or list (`a[1<<2]=5`, `a=(x<<y)`) and a
  heredoc inside a one-line `$( )` no longer hide the lines after them; an escaped `'` inside `$'..'` no longer
  hides the rest of the line; zsh's `>!` and `=rm` are read like `>|` and `rm`. The command position also holds after
  `time -p`, at the start of a backtick and after `function NAME` or `coproc`, so `a[1<<2]=5` there hides nothing.
- Bash guard: lines read as a heredoc body still go through the critical checks (hooks bypass, `SLICKRAILS_SKIP`,
  `core.hooksPath`, a forced push onto main, writes onto guardrail files and `.git/config`) and the destructive ones
  (git reset --hard, git clean -f, a forced push, rm -r on home or the repo, DROP TABLE, a database reset), so a
  heredoc delimiter read wrong hides none of them. `SLICKRAILS_ALLOW_BYPASS` and `SLICKRAILS_ALLOW_DESTRUCTIVE` each
  let only their own kind through, also when a body holds both. A body line that is such a command itself is blocked; write the text to a file and
  pass the file instead (`git commit -F <file>`). Prose that mentions a command passes.
- Bash guard: the scan and checks of 1.9.0 run unchanged as a pass of their own, and the guard blocks when either
  pass blocks. Where the new scan reads a heredoc differently from bash or zsh (a few rare constructs), nothing
  1.9.0 blocked gets through, but after such a line only 1.9.0's checks apply; 1.9.0's false blocks stay.
- Bash guard: a hook that runs past its timeout does not block, so a command over 32768 bytes is blocked before any
  scan, with the way out (write the content to a file and use the file); then the 1.9.0 pass runs and blocks at
  once, then the package check, exactly as in 1.9.0 (on 1.9.0's reading, in order), and the new scan and the
  heredoc net beside it: the package check runs in the background and its verdict still comes first, so the guard
  takes the longer of the two, not their sum. The command reader no longer slows down with the square of a long heredoc or line (3000 lines:
  14 s before, now blocked at once as too large; 100 KB of `a[1<<2]=5`: 14 s on 1.9.0, past the timeout, now
  blocked at once).
- Bash guard: the two passes cost time on every command. Each guard call takes about 225 ms instead of 140 on a Mac
  (median of 20 typical commands), about 300 ms instead of 140 with a heredoc; on a Windows CI runner about 4.1 s
  instead of 2.4 (median of 12 calls each, same runner), about 5.5 s with a heredoc, because each program the guard
  starts costs far more there and it now starts about twice as many. Making it faster with the same checks is planned
  for the next release.
- Package check: in 1.9.1 and earlier a Bash guard call with an install command could run past the hook's 10 s
  timeout on a slow machine such as a Windows runner (the guard spends a few seconds before the check, which had 7 s
  of its own), and a hook past its timeout does not block. Now the lookups end 8 s after the guard started, at the
  latest about 9 s with whole seconds. When the guard has no temporary folder and runs the check in the foreground,
  its other checks still follow the lookups, so there the lookups end 6 s after the start and the guard after about
  9.5 s. A package not looked up in time passes as "not checked", as with a registry that does not answer.

### Changed
- Kit CI only, nothing that ships changes: Windows runs the suite in ten parts instead of six. Measured from the part
  logs, the suite takes about 7400 s there, and with eight parts one part ran past the 25-minute limit, because the
  replay of the 512 commands 1.9.0's tests saw blocked took 729 s in one test. That replay is now two sections of 256, and the
  weights come from measured CI runs. `ci (windows-latest)` now also wants each part's own result, so a part that
  never got a runner or was cancelled cannot leave it green.

### Fixed
- The hooks' PATH: a check in a folder (`(cd web && pnpm test)`) asks the login shell for its tool, and doctor names
  `pnpm` instead of `cd`; where `sleep` takes whole seconds only, the login shell is no longer killed at once.
- Setup check: a `config.sh` with a shell syntax error and agent settings that are no valid JSON are problems.

### Docs
- README (en and de): the package check no longer says that private registries are left alone in general. A private
  registry or mirror is recognised by its host when it is set in the `.npmrc` of the folder or the home folder, or in
  `~/.config/pip/pip.conf`, `~/.pip/pip.conf` or `/etc/pip.conf`; settings files in other places (among them pip's
  own folder on macOS and a virtual environment's) and other ways of setting a registry are not fully honoured yet,
  so a private package name can still reach the public registry there. "Honest limits"
  says that slickrails is a help, not a sandbox.
- Dossiers: the package check's deadlines as the code sets them (7 s on its own, 8 s from the guard's start, 6 s in
  the guard's foreground fallback); known limits of the guard and the package check are named as classes, and the
  gaps still open are listed as open. The CI dossier says how to tell a part that waited for a runner from one that
  failed.

## [1.9.1] — 2027-01-01

Upgrade: `slickrails upgrade`, then `slickrails init` in each project. A bug-fix release: no new settings, nothing to
switch on. The Bash guard is unchanged from 1.9.0.

### Fixed
- pre-push: an exported `REVIEW_CLI` (e.g. `REVIEW_CLI=codex git push`) and `REVIEW_ON_ERROR` now win over the value
  in `config.sh`, as documented. Sourcing the config overwrote them, so the AI review ran with the config's CLI and
  error mode.
- The local gate (`slickrails gate init`) now runs the boundary check: step "boundaries" with `CHECK_ARCH` after the
  tests (empty = off), with the same message as pre-push when a known tool is not installed. Before, a boundary
  violation that a direct push blocks went through the gate. The gate builds PATH for the tool as pre-push does
  (`SLICKRAILS_EXTRA_PATH`, known tool folders), so a tool pre-push finds is not "missing" there.
- `init --with-architecture` keeps anything named `ARCHITECTURE.md`: a folder (the template used to land inside it,
  over an `architecture.md` there) or a link, dangling ones too, with the "exists" message.
- Boundary-check docs: the dependency-cruiser baseline is written with `npx --no-install depcruise … --baseline`, so npx
  never fetches the tool past the package check.
- PHP app in a folder (e.g. `laravel/`): the boundary-check suggestion names `../.slickrails/php-check.sh`, where the
  helper is from inside that folder, and the missing-tool lookup knows that form.

### Known limits
- Bash guard: a `$` that only ends a quoted pattern (`grep -c "foo$"`, `grep -v 'done$' | cut -c1`) next to any
  `-c` is still read as `$'..'` and blocked as a hooks bypass. Telling the two apart means reading the quotes as the
  shell does, and a command that an inner shell reads a second time reads them differently.
- Bash guard: every revision checkout or restore with `-C` in front (also `git -C <folder> checkout --detach <rev>`)
  is still blocked, even where the same command without `-C` passes. What git touches there cannot be followed
  without rebuilding how the shell and git read the words.

## [1.9.0] — 2026-12-09

Upgrade: `slickrails upgrade`, then `slickrails init` in each project. Nothing changes until you opt in: the module map is
only recommended, and the boundary check stays off while `CHECK_ARCH` is empty.

### Added
- Architecture layer, first step: `templates/architecture.md` (en and de), a one-screen module map (a few deep modules,
  interface, path, allowed dependencies; rules: go through the interface, test at the interface, merge pass-through
  modules). `slickrails init` only recommends it (one line, when the repo has no `ARCHITECTURE.md`); `--with-architecture`
  copies it and never overwrites an existing file. The rules block in CLAUDE.md / AGENTS.md gets one line: read it before
  changes across module boundaries. `slickrails status` and `doctor` show "Module map: present / missing" as information,
  never as a problem. Nothing is enforced. Existing projects keep their rules block as it is (init never rewrites it):
  add the line by hand if you want it (SLI-406).
- Boundary check, optional: `CHECK_ARCH` in `.slickrails/config.sh` (empty = off; new installs get the empty line, older
  config files work as they are). It runs in pre-push ("Boundaries") and in the CI building block, not in the Stop gate
  (reason in the dossier). The stack adapters only suggest a tool, shown by `slickrails status` while the check is off:
  dependency-cruiser (Node; `npx --no-install`, so nothing is fetched past the package check), deptrac or Pest `arch()` (PHP),
  import-linter (Python); no fitting tool, no suggestion. A missing tool gets its own message with the install command
  and still blocks the push. `status` and `doctor` show "Boundary check: on / off". Fixtures with one violation per stack
  (red without baseline, green with it) in `tests/fixtures/boundary/`; dossier `docs/features/boundary-check.md` shows
  how only new violations fail (SLI-407).

## [1.8.3] — 2026-12-07

Upgrade: `slickrails upgrade`, then `slickrails init` in each project.

### Security
- The Bash guard's hooks-off review form (`git -c core.hooksPath=/dev/null <subcommand> …`) checked the words after the
  subcommand only for their characters, so `show HEAD:x --output=<file>` (also abbreviated, also with `-C`) let git write
  any file, such as `.git/config`, and `--ext-diff` / `--textconv` / `cat-file --filters` start programs. Options are now an
  allowlist per subcommand (exact whole words, nothing else starting with `-`; words after `--` must not start with `-`);
  `diff` takes no absolute or `..` path (it would read arbitrary files); `worktree` only `add`, `list`, `remove`, `prune`.
  Review forms such as `status --short`, `diff --quiet`, `worktree add --detach`, `checkout -- <file>`, log/diff ranges
  keep working. The destination of `worktree add` / `worktree remove` and `clone` (git writes the foreign revision there, e.g.
  `~/.config/git/config` or `.claude/settings.json`) must be one plain relative name or `.slickfab-review-*` / `.slickfab-verify-*`; absolute
  paths, `~`, any `/`, `..` and other leading-dot names are blocked. `worktree remove` takes only those two names (git finds
  the worktree by path suffix), and `fetch`, `checkout`, `switch` take no `--force`, nor `fetch` a `+` refspec (SLI-361).

## [1.8.2] — 2026-12-06

Upgrade: `slickrails upgrade`, then `slickrails init` in each project.

### Changed
- The Bash guard accepts one `-C <plain path>` right after the hooks-off override for `status`, `log`, `diff`, `show`,
  `rev-parse`, `ls-files`, `cat-file` and `merge-base`, so review roles can check a foreign worktree without running
  its hooks. No colon or `..` in the path, never for fetch, clone, checkout, switch or worktree. `ls-files` now also passes in
  the plain form (SLI-356).
- Kit CI only, nothing that ships changes: the six Windows test parts are balanced by measured seconds per section
  (`tests/section-weights`) instead of lines, and the package check no longer rides on the installer-honesty chain,
  so no part is estimated above ~12 minutes (SLI-357).

## [1.8.1] — 2026-12-06

Upgrade: `slickrails upgrade`, then `slickrails init` in each project (security workflow and guard comment), and
`slickrails gate init` again where a local push gate is set up.

### Changed
- Files the installer ships (`templates/`, and the examples built from it) name no internal ticket IDs;
  a test keeps it that way. Only a comment in the Bash guard changes.

### Fixed
- `slickrails gate init` clears stale push transport overrides and verifies the staged pre-receive hook
  through the configured `gate` remote before replacing the live hook. The gate skips base lookups when
  review is off and applies `REVIEW_ON_ERROR` when the reviewer is missing or a base lookup uses up the
  checks deadline (SLI-351). Existing gates need `slickrails gate init` once more after `slickrails upgrade`.
- CI secret scanning uses gitleaks' built-in rules and the base commit's allowlists and fingerprint ignores.
  Weekly and manual scans of the default branch use that branch's policy. Inline `gitleaks:allow` comments no
  longer suppress CI findings. CI catches secrets added during two-parent merge resolution and fails with a clear
  diagnostic when a PR or push range contains an octopus merge; full-history scans (weekly, manual, first push)
  scan old octopus merges against their first parent and print a notice instead. The suite skips the scan cases
  with a SKIP line when no python with `tomllib` is installed.
  The PR size action rejects invalid `max` inputs (SLI-350).

## [1.8.0] — 2026-12-06

### Added
- `slickrails doctor` warns when checkout hooks or `.slickrails/config.sh` differ from the default
  branch, without changing its exit status. `SECURITY.md` shows how to review foreign PRs with Git
  hooks disabled per command (SLI-338).

### Fixed
- Kit CI runs the macOS test suite in three parallel jobs to avoid the full-suite step timeout. The
  `ci (macos-15)` check passes only when all three parts succeed (SLI-349).
- The Bash guard checks Git output options across subcommands, including reflog and abbreviated options. It blocks
  output to guardrails or their parent directories, and blocks Git directory overrides with output or revision-based
  checkout and restore. Revision-based path selection also blocks `--no-overlay` and indirect pathspecs (SLI-344).
- The guard lets one literal hooks-off form through (SLI-343), so review roles can fetch and check out a foreign PR
  without running its hooks: `git -c core.hooksPath=/dev/null <fetch|clone|checkout|switch|worktree|status|log|diff|
  show|ls-remote|rev-parse|cat-file|merge-base> <plain words>`, joined by ` && ` if needed. Checked on the raw
  command: no quotes, `$`, backslash, variables or other options (`-C`, `--git-dir`, `--no-pager`, pipes, `;`); for
  fetch/clone/ls-remote no `-u`, `--u*`, `--r*`, `--e*`, `--t*`, `-c`, `--c*` words, also bundled (`-lu`), and no
  `<helper>::<address>` URL, and only `https://` may put a colon before the first slash (an unknown `<scheme>://`
  runs `git-remote-<scheme>` from PATH, `<host>:<path>` and `ssh://` run ssh; SLI-346) (program options, templates, clone config, remote helpers from PATH, and git's prefixes of
  them; `fetch --unshallow` is blocked too). Every other spelling of the key stays blocked, and now also: any case,
  quoted, split by a backslash or quotes, `--config-env`, `GIT_CONFIG_*` variables, and `$'..'` next to a config
  option or variable. `git config core.hookspath` in another case no longer slips past the config rules. Needs the
  installed copies refreshed.
- Package checks handle more npm options with values, including `--tag`, `--omit`, `--include`, and
  `--fetch-timeout`, and keep quoted values such as `--prefix "my app"` together. Leading npm version
  flags allow the install check to run, including when `--no-version` cancels `-v` (SLI-341).
- Package checks recognise Python interpreter flags before `-m pip`, including `python3 -I`,
  `python -X utf8`, and clusters such as `python3 -Im pip`. Quoted requirements with spaces
  such as `"requests >= 2"` are checked by name (SLI-341).
- Package checks cover `npm --loglevel`, `pnpm --reporter` and `uv --python-preference` with values before
  the subcommand, Yarn Classic's `yarn global add`, and executable paths and versioned pip commands such as
  `.venv/bin/pip install` and `pip3.12 install` (SLI-341). Non-install commands make no registry requests or
  missing-curl notes.
- The Bash guard ignores relative `XDG_CACHE_HOME` values and recognises drive-qualified Windows hook paths
  with mixed case throughout the path (SLI-341). Refresh installed copies with `slickrails upgrade`, then
  `slickrails init` in each project.
- Kit Stop gate (SLI-331): a maintainer config patch runs shell lint and suite part `1/6` within the hook's
  deadline. Pre-push and CI still cover the full suite.
- The guard's once-per-session note also comes without a `session_id` in the hook JSON and outside a repository
  (SLI-332): the host process stands for the session, and outside a repo the marker goes to
  `~/.cache/slickrails/` (nothing is created in the current folder). Before, the first session without a
  `session_id` used the note up for good, and outside a repo there was none.
- The package check catches more ways around it (SLI-335): options before the subcommand of pip, uv and poetry
  (`pip -q install`, `uv --quiet add`, `poetry -C sub add`), `yarn workspace <name> add`, and a `cd` in front
  (`cd sub && composer require …` reads `sub/composer.json`, `cd web && npm install …` reads `web/.npmrc`);
  `composer -dapp` reads `app/composer.json`. One list of value options per tool for before and after the
  subcommand, so `pnpm add -F web x` no longer looks `web` up as a package (yarn's own `-C`/`-F`, caret and
  fixed, take no value). Needs the installed copies refreshed.
- Hook notes at exit 0 reach the agent and the human (SLI-334): the guard's "hooks switched on (core.hooksPath)",
  the package check's "not checked" and "check the spelling" and the Stop gate's warnings when it lets a session end
  ("the checks did NOT run", "blocked 3 times", docs-only "nothing to check") went to stderr, which a host only logs
  when a hook exits 0. They are hook JSON on stdout now (`systemMessage`, for the guard also `additionalContext`); on
  a block they ride along with the reason. The Stop gate takes the missing program's name as a value, not from its
  own message's wording. The guard also knows a separate git dir's hook folder with a lower-case drive letter
  (`d:/…/.git/hooks`, Windows). Needs the installed copies refreshed (`slickrails upgrade`,
  then `slickrails init` in each project).
- `slickrails doctor` no longer reports "core.hooksPath is not set" as a problem when the slickrails hooks are
  chained through git's default hook folder (`.git/hooks`, where lefthook, pre-commit and others put theirs and
  where `init` since 1.7.0 leaves `core.hooksPath` alone). It reads that folder like a hook manager in
  `core.hooksPath`: all four hooks chained is ok, a missing one is named as a problem, a comment that mentions
  `.githooks` is no call. Without hooks of another tool there, a missing `core.hooksPath` stays a problem (SLI-330).
  Also with `CI` set, hooks of another tool in `.git/hooks` that do not call all four are a problem with exit 1
  (before: a warning with exit 0), as with another hook manager in `core.hooksPath`
- The kit's own test suite (SLI-336): a section that reads a variable or calls a function only another, unmarked
  section sets is now named before the merge (`tests/section-deps.awk`, part of `sh tests/run.sh`, about 0.3 s), not
  when a part of the split Windows run breaks in CI by chance; also through a helper before the first section, and
  when a section reads a variable before it sets it itself. The README header test no longer passes when both images
  are no PNG, and the kit's CI gives a job whose OS is not known yet 30 minutes instead of 15. Marking a draft PR
  ready no longer ends with no CI run: the skipped draft run of the kit's CI cancelled the real one (concurrency
  group per draft state)

### Changed
- The kit's own CI (SLI-340, nothing that ships changes): Windows runs the suite as six jobs on their own runners
  (`windows part 1/6` to `6/6`, `SLICKRAILS_TESTS_SHARD=k/6`) instead of three parts side by side on one runner, which
  had grown to 29:40 of the 30-minute limit. The required check `ci (windows-latest)` stays: a collector job, green
  only when all six parts are, skipped in a draft like the rest. A part has a 25-minute limit

## [1.7.0] — 2026-12-03

### Contract
- New: [docs/guides/for-tools.md](docs/guides/for-tools.md) names what tools that read slickrails (first of them
  slickfab) can rely on: `.slickrails/config.sh` (sourceable with `sh` without output or side effects, one literal
  `KEY="value"` per line, the keys `CHECK_TYPECHECK`, `CHECK_TEST` and `CHECK_LINT_STAGED` always there),
  `.githooks/` with `core.hooksPath`, `.slickrails/review-learnings.md` and the guardrail paths. These change only
  with a major version, and every change to them is listed here under "Contract"
- New in the contract: `SLICKRAILS_EXTRA_PATH` in `config.sh` and `.slickrails/env.sh` with
  `slickrails_path "<check>" ...`, so a tool that runs the checks outside the hooks gets the hooks' PATH (SLI-175)
- `tests/run.sh` checks the `config.sh` the installer writes for every stack against that contract

### Added
- AI review rule for every stack (SLI-308): a change that takes access away from existing users (a new or stricter
  role, policy, gate, middleware, guard, row-level security or permission config) is a finding unless the diff, the
  PR description, the commit messages or the dossier say how they keep or get it (migration, seed, role assignment,
  feature flag) or that the exclusion is intended. New features and loosenings are no finding. In the local review
  (claude, codex, gate) and in `claude-review.yml`; the local review now also reads the push's commit messages
  (limit: those messages, like the PR description, come from the author under review, so an agent can claim there
  that an exclusion is intended; the human checks that claim)
- The package check knows composer (SLI-307): `composer require` and `composer global require` (also `req`/`r`,
  `-n` or `-d <dir>` before the subcommand, `php composer.phar`; `composer.json` read in the `-d` folder) are looked
  up on Packagist like `npm install` on npm: a package younger than `SLICKRAILS_DEP_MIN_DAYS` with fewer than 1000
  downloads last month is blocked, a name not on Packagist only noted; a repository on the command line or in
  `composer.json` and an unreachable Packagist let the install through, with a note. npm, pnpm, yarn and bun installs are also caught with global flags before
  the subcommand (`npm --silent install`, `pnpm -C web add`), and a quoted env prefix no longer hides a command.
- Self-check (SLI-309): `slickrails init` and `slickrails status` list per stack whether a test, typecheck and start
  command is there and can run locally (tool on PATH, dependencies installed, configuration there; nothing is run,
  no network): `ok`, `not runnable` with the reason and fix, `not set up` (Larastan without `phpstan.neon`, TypeScript
  without a `typecheck` script; an empty `CHECK_TEST`/`CHECK_TYPECHECK`, with the command to add; or the placeholder
  test script `npm init` writes, which only fails) or `missing`
  with how to add it. PHP looks for the tool itself (`vendor/bin/phpunit`, `vendor/bin/phpstan`,
  `vendor/autoload.php` for artisan) and for composer when a `composer.lock` is audited. `status --porcelain` gets
  `selfcheck_gaps` and `selfcheck_open`. A stack init already recorded that has a command now while `CHECK_TEST`/`CHECK_TYPECHECK` is
  empty (Python that got `tests/`) is named with the command to add; nothing is added by itself
- Stack adapters (`stacks/`, SLI-304): `init` finds every stack a repo uses, in the root and one folder down, and
  writes each one's checks into `config.sh` (`python3 -m pytest -q && (cd web && pnpm run --if-present test)`; a
  folder with a space quoted, one with a quote or `$` named instead). A `package.json` without `test`/`typecheck`
  script next to another stack, Python without `tests/` and the like do not count as stacks. One stack in the root
  gets exactly what it got before (pinned by `tests/init-baseline.sh`); the git hooks are unchanged. CI keeps the
  root's template and warns when the repo has more stacks; code only in a folder gets no `ci.yml`, with a warning.
  Python with `tests/` plus a `package.json` with a `test` script now runs both, not only the Node tests
- A stack that appears after the install (SLI-304, part 2): `slickrails status` names it ("new since the last init"),
  and `slickrails init` adds its commands behind the existing `CHECK_TYPECHECK`/`CHECK_TEST` in `config.sh`, keeping
  every other value; a check the team removed is not put back (`SLICKRAILS_STACKS` records what init set up). A
  `CHECK_*` line in another form is left alone and the command to add is printed. An install by an older kit (manifest
  below 1.7.0, or none) is "unknown": init adds no check there, it only records the stacks found now and says so.
  This requires a minor bump to 1.7.0 at release (`ADAPTERS_SINCE` in `stacks/lib.sh`)
- PHP/Laravel stack (SLI-305, part 1): `composer.json` makes a repo PHP, in the root or a folder like `laravel/`;
  Laravel's own `package.json` (Vite, no tests) does not make it Node. Tests run `php artisan test` (else
  `vendor/bin/phpunit`), the typecheck `composer analyse` (else `vendor/bin/phpstan` with a `phpstan.neon`); Larastan
  without a config gets no typecheck but a line in `config.sh` and in init's output. Pre-commit (`CHECK_LINT_STAGED`,
  behind an existing value) runs `php -l` and `pint --test` on the staged PHP files and blocks a PHPStan baseline that
  grows. A missing php or pint in pre-commit is one yellow line; a missing php or composer in pre-push is red, with the
  fix (`.slickrails/php-check.sh`). CI, `composer audit` and the example follow in parts 2 and 3
- PHP/Laravel stack, part 2 (SLI-305): `ci-php.yml` (PHP setup, Composer cache, `working-directory` when the code is in
  a folder like `laravel/`), `security-php.yml` with `composer audit`, a local `composer audit` when `composer.lock` changed
  against the upstream (a new branch: against origin's default branch; no remote: always), its exit code
  decides with abandoned packages reported, its JSON names the packages (red on an advisory, a package on composer's
  malware filter list or in cooldown; offline, a timeout or abandoned packages are said,
  not red, as is a composer too old for `audit`; a timeout stops what composer started too; skipped in CI); CI finds
  the PHP folder by init's rule and leaves code style to the pre-commit hook; no `security-php.yml` when a workflow of the repo's own already runs `composer audit`, a PHP section in `.slickrails/rules.md` (no new PHPStan baseline entries, Blade
  `{!! !!}` with user data is a finding) and a Dependabot entry for Composer in the PHP folder. Only in PHP repos:
  every other repo gets byte for byte what it got before
- PHP/Laravel stack, part 3 (SLI-305): `examples/php-laravel/`, a Laravel-shaped app with its code in `laravel/`, a
  feature with PHPUnit tests and a filled-in dossier; the stack list in the READMEs and `docs/guides/stacks.md`
- CI for several stacks (SLI-306): a repo with more than one stack (Python plus a frontend in `web/`, Laravel in
  `laravel/` with frontend tests, PHP next to Go) gets one `ci.yml` put together from each adapter's CI piece
  (`templates/workflows/ci-stacks/<name>.yml`): every stack is set up, cached and installed in
  its folder, then the checks from `config.sh` run once. Laravel's asset build is left out when Node is a stack in the
  same folder (no second `npm ci`); with Swift the job runs on macOS. The warning "sets up … in the root only" is
  gone for these repos. A stack without a piece keeps the old behaviour with a warning naming it. An edited or the team's own `ci.yml` is not overwritten: the composed
  one goes next to it as `ci.yml.slickrails-new` (an unedited one of the kit is replaced, see SLI-328 below).
  When a folder an edited `ci.yml` sets up is gone, init says so (those steps fail, CI turns red). A folder with `:` or
  `#` in its name keeps the old behaviour, with a warning naming it (YAML would break on it)
- One source for CI (SLI-329): a one-stack repo's `ci.yml` is put together from the same pieces as for several stacks;
  the eight `templates/workflows/ci-<stack>.yml` and their eight copies of the checks step are gone (the checks step is
  in the kit once, `ci-stacks/checks.yml`). The new file differs from the old template: its head names the stack and
  that init put it together, step names carry the stack (`Install (python)`), steps have `working-directory: .`, the
  timeout is 30 minutes, Node builds before the checks, Go keys its cache on `go.sum`, and PHP in a folder is set up
  there at init (no search step). The manifest names the piece (`templates/workflows/ci-stacks/<stack>.yml`)
- CI templates are one family (SLI-328): `slickrails upgrade` replaces a `ci.yml` that is still the unedited file of
  any CI template of the kit — an earlier release's `ci-<stack>.yml` (found by `templates/release-hashes`, also in a
  1.4.0/1.5.0 repo without a manifest), one put together from a piece, or the one for several stacks — with the one
  that fits the repo now, also when a second stack came since. It says "updated (it was the unchanged file of
  slickrails 1.4.0)" or "(… unchanged since the last install)", instead of "came from another template" or "origin
  unknown". One changed line makes it the team's: it stays, the new one goes next to it as `ci.yml.slickrails-new`,
  and the message says it was edited. When the one-stack `ci.yml` gives way to the one for several stacks, init
  records the stack it had set up in `SLICKRAILS_STACKS` (the manifest's CI line no longer names it), so `status`
  still names a stack init could not add, and says so ("config.sh: recorded the stack the old ci.yml set up"). An
  unedited composed `ci.yml` whose folder is gone is replaced, and init names the folder CI no longer sets up
- `slickrails init` ends its next steps with one optional line pointing at slickfab, a step-by-step process
  (spec, tickets, TDD, review) on top of the checks in `.slickrails/config.sh`
- `examples/node-pnpm` and `examples/python`: two mini repos set up with the current kit, each with a filled-in
  feature dossier; `examples/README.md` walks through a blocked secret commit and a blocked red push. Their kit files
  come from `scripts/build-examples.sh`, and a test fails when they fall behind the kit. `bootstrap.sh` leaves them out
- `CHECK_SESSION_DOCS_ONLY` in `config.sh`: when a session changed documentation only, the Stop gate runs the
  typecheck instead of the tests. Off by default (repos that build their Markdown); `pre-push` ignores it
- Hooks started from an app (Claude Code from a launcher, Codex, GitHub Desktop) did not find tools that only the
  shell profile puts on PATH (standalone pnpm, nvm, volta, mise) and reported "checks are red". The Stop gate,
  `pre-push` and `pre-commit` now build their PATH via `.slickrails/env.sh`: known tool directories at the end of PATH
  (a tool already there wins), else the interactive login shell's PATH (bounded by `SLICKRAILS_LOGIN_SHELL_TIMEOUT`,
  cached per repo), plus `SLICKRAILS_EXTRA_PATH` in `config.sh` for anything else. `slickrails doctor` says for each
  check whether its tool would be found in such a hook

### Changed
- The README (en + de) opens with the brand header, in a light and a dark variant that follow the reader's theme;
  the trailer sits right below it. `assets/social-preview.png` (1280×640) is ready for the repository's social preview
- The README (en + de) is up to date with everything since 1.6.0: several stacks and code one folder down in the
  Quickstart, the self-check before `init`'s next steps, the hooks' own PATH (`.slickrails/env.sh`, `SLICKRAILS_EXTRA_PATH`),
  `ci.yml` put together from the kit's pieces, Composer/Packagist in the package check, `security-php.yml` and `composer-audit`, `protect` that stops instead
  of lowering an existing protection (`REPLACE=1`), what a single stack in a folder and Dependabot do not cover yet,
  the commit-msg threshold leaving lockfiles and generated files out, and the Windows CI in three parts
- The kit's own CI and PR-size check skip draft PRs and run when a PR is marked ready for review (fewer red runs
  while work is in progress). Only this repo's workflows changed: what `init` installs for users still checks drafts,
  and the security workflow (gitleaks, audit) still runs on drafts here too.
- The end of `slickrails init` names what is still missing in this repo (SLI-185): gitleaks (install command and
  what the hook misses without it), `slickrails protect` with a GitHub remote (without `gh`: how to install it and
  log in), the slickrails block in `CLAUDE.md` and `AGENTS.md`, and what declining the agents' trust dialog costs
  (no Stop gate, no Bash guard). The printed commit commands carry real text instead of `<placeholders>`; the update
  command gets a `What:` line, so it passes the commit-msg hook on a large update
- With another hook manager in `core.hooksPath` (Husky and others), `init` and an update end with a loud
  "NOT active" block instead of a commit step, with the one line that chains the slickrails hooks into Husky's folder
  (taken from `core.hooksPath`, also in a subfolder; safe to run twice; a hook it creates is executable, for Husky
  5-8; an existing one keeps its mode). Once all four hooks are chained, `init` sees it like `doctor` does and no
  longer says "NOT active"; with only some chained, both name the missing ones (a comment that mentions `.githooks`
  is no call). The hint for other hook managers names all four hooks, `post-merge` too (doctor asks for it), and for
  Husky 9 the folder its hooks run from (`.husky/<hook>`, not `.husky/_/`)
- The Playwright warning names the command that adds it for the project's package manager and the rerun of `init`
- `slickrails doctor` reports an empty `CHECK_TEST` (and a `config.sh` without any check) as a problem with exit 1,
  no longer as a warning. This hits existing repos without a test command, with no change on their side: yarn/bun
  projects with only a typecheck, Python without `tests/`, Swift with only an `.xcodeproj`, Ruby without
  `spec/`/`test/`. Hooks and CI do not run `doctor`; `bootstrap.sh` does, names the problem and still ends with
  exit 0 (see SLI-213 under Fixed)
- With several lockfiles and no `packageManager` field, the Node CI template now takes bun before yarn before pnpm
  (it took pnpm first). Upgrade note: a repo with `pnpm-lock.yaml` and a leftover `bun.lockb` or `yarn.lock` gets
  `bun install --frozen-lockfile` (or yarn) in CI after `slickrails upgrade` and `slickrails init`, and that run can
  fail. Delete the stale lockfile, or set `packageManager` (e.g. `"pnpm@10.0.0"`) in `package.json`
- `bootstrap.sh` no longer fails when the closing `doctor` finds problems in the current project: the kit is
  installed, so the install ends with exit 0 and the closing line points to the problems. A failed clone or link
  still fails (SLI-213)
- `slickrails init` writes Dependabot entries only for the ecosystems the repo has: npm with a `package.json` or
  a Node lockfile, pip with a Python dependency file, github-actions when `.github/workflows/` has files. Before, npm
  and pip were always listed and ran red in repos without them. On an update, an unedited `dependabot.yml` (the full
  file of 1.4.0–1.6.0 or another variant) is replaced by the fitting one; an edited one stays, and the fitting version
  lands next to it as `.slickrails-new`
- The kit's own CI (SLI-317, nothing that ships changes): Windows runs the suite in three parts side by side
  (`SLICKRAILS_TESTS_SHARD=k/3`; each section in exactly one part, sections that need the one above stay with it),
  with a 30-minute limit instead of 45; macOS gets room for its runner wait and its own limit for the test step. The
  suite now fails when a test changes the repository it lives in (config, HEAD, new branches or tags), its git
  cannot push to https or ssh (`GIT_ALLOW_PROTOCOL=file`), long stop-gate deadlines in tests apply on Windows only, and
  `SLICKRAILS_TESTS=fast` is green again (the SLI-324 gate tests failed there: their helpers sat in a left-out section)
- `pre-commit` runs `gitleaks git --staged` where gitleaks has it (`protect` is deprecated) and says which tool
  blocked: gitleaks or the pattern scan
- `commit-msg`: a placeholder left as printed (`Why: <…>`) is no body (the installer's first-commit command now
  carries a real why + what, so it passes as printed); the threshold can be set per repo with
  `COMMIT_BODY_MIN` in `.slickrails/config.sh` (`SLICKRAILS_COMMIT_BODY_MIN` still wins for a single commit)
- Seeded-bug benchmark: two new controls (`pc-sk-inside-word`, `cm-lockfile-two-liner`), now 0/12 false positives
- `slickrails init` ignores `.claude/worktrees/`, and the Stop gate leaves other worktrees inside the repo out of
  "something changed" and of its state key: a file changed in an agent's worktree no longer invalidates the green cache
- Fewer false alarms in the commit hooks (SLI-177). `commit-msg` no longer counts lockfiles, snapshots, minified
  files, source maps or binaries toward its threshold, so a two-line fix with a lockfile update needs no body.
  `pre-commit` anchors the `sk-` pattern at a word boundary (`disk-encryption…` is no key) and ignores the diff's file
  headers

### Fixed
- Hooks no longer report green for what they did not check (SLI-323, external review): Stop gate and pre-push run
  `( CHECK_TYPECHECK ) && ( CHECK_TEST )`, so a `CHECK_TEST` ending in `|| true` cannot green a red typecheck (old
  cache entries no longer count; a `# comment` at the end of a check stays a comment, each `)` starts a line); both see untracked files whatever `status.showUntrackedFiles` says, and a failing
  `git status` blocks pre-push; only a push TO `refs/tags/*` gets the tag exception; the AI review diffs against the
  push target's remote SHA; no base, no reviewer CLI or a missing `ai-review.sh` is "not reviewed" instead of "All
  green" (`REVIEW_ON_ERROR=block` stops it); the review's size limit also leaves out one big or the last file; the
  package check cuts each request to what is left of its budget; a push to the local gate leaves the checks to the
  gate; hooks of another tool in `.git/hooks` keep `core.hooksPath` unset (init and the guard say how to chain them),
  and the guard blocks writing there however the path is spelled (`.git//hooks`, `.git/./hooks`);
  the pattern scan knows `sk-proj-`, `sk-ant-` and `sk-svcacct-` keys; commit-msg skips only real source maps; a 5 MB file in the diff no
  longer stalls the review's size cut for minutes under macOS awk (it buffered every line of every file)
- A program that is missing is no red test any more (SLI-176): a check that ends with exit 127 (not found) or 126 (not
  executable) names the program, the hook's PATH and the fix (`SLICKRAILS_EXTRA_PATH`, `corepack enable` when
  `package.json` names a `packageManager`) instead of "checks are red". The Stop gate blocks once, then lets the
  session end with a loud warning; pre-push and pre-commit's staged lint stay red, with the same message. pre-commit without gitleaks says "only the pattern scan runs";
  the Bash guard without jq and node and the package check without curl say so once per session, never red. The
  guard's notes (these two and how to chain hooks in `.git/hooks`) are hook JSON on stdout — `systemMessage` for the
  human, `additionalContext` for the agent — since stderr of a hook that exits 0 reaches neither. The
  guard reads the hook JSON with one jq call instead of four
- The warning that `ci.yml` sets up a folder which is gone fired for a team's own `ci.yml` too, e.g. one with a second
  checkout into `shared/` or a `build/` a step makes (SLI-329). It now looks only at the `ci.yml` init put together
- `slickrails doctor` (and `status`, which calls it) no longer starts programs of the checked repo (SLI-333): the
  PATH check uses the kit's own `templates/env.sh`, never the repo's `.slickrails/env.sh` (a copy that differs gets a
  WARN; `slickrails init` offers the kit's version), and `SLICKRAILS_EXTRA_PATH` from the repo's config.sh no longer
  goes on the PATH the check runs with. doctor only looks for a check's tool in its folders (`[ -f ] && [ -x ]`,
  symlinks and `..` resolved, relative ones from the repo root) and never starts it; a hit in a folder of the repo,
  such as `node_modules/.bin`, is an `ok` line marked "repo folder, not run by doctor", not a WARN. An absolute path such as `/tmp/x` is still the repo's choice; doctor only tests that a file there is executable.
  doctor still runs git in the repo and, for a missing tool, your login shell with the repo as working directory.
  A kit without `templates/env.sh` now says "kit env.sh missing, PATH probe skipped" instead of a wrong "differs"
- `slickrails protect` no longer drops "a new push dismisses the approval" (`dismiss_stale_reviews`) and "the last
  push needs an approval" (`require_last_push_approval`) without a word when it runs without `CODEOWNER_REVIEWS=1`
  (SLI-327): both are on the list of what the run would lower, so it stops and names them; `REPLACE=1` replaces on purpose
- The `config.sh` comment that `init` writes no longer lists `.mdx` as documentation for `CHECK_SESSION_DOCS_ONLY`:
  the Stop gate leaves `.mdx` out on purpose (compiled JSX), so the comment promised a shortcut it never took
- Workflow templates hardened (SLI-322): `security.yml` runs the gitleaks CLI (8.30.1, download checked against its
  SHA256) instead of gitleaks-action, which failed in every organisation repo without a paid `GITLEAKS_LICENSE` and
  scanned only the first 30 commits of a PR. It now scans the PR's own commits (`base..head`), a push's commits, or
  the whole history on schedule, first push or force push; an unknown head is red. Every workflow has `permissions: contents: read`
  at the top (only the AI reviews get more). `claude-code-action` is pinned to a commit (`# v1.0.292`). PR size
  counts from the merge base (`BASE...HEAD`), so a main that grew since the branch started no longer counts, and a
  failed `git diff` is red instead of "0 lines". `security-review-ai.yml` also runs on `ready_for_review`
- `slickrails protect` no longer lowers an existing branch protection without a word (SLI-321). The PUT replaces the
  whole protection, so a team's two approvals or push restrictions went to 0 and null while the read-back still said
  "as requested". Now the script reads the protection first; if the run would drop approvals, code-owner reviews,
  limits on who may dismiss reviews, the PR requirement, push restrictions, a branch lock (read-only), admin
  enforcement or a required check, it stops, lists them and sends nothing. `REPLACE=1` replaces on purpose; an
  unprotected branch runs as before. A plain `ci` now required as its matrix entries (`ci (ubuntu-latest)`) is not a
  loss; any other check the run leaves out is, e.g. `size` with `REQUIRE_PR=0` — then `REPLACE=1`. Every GitHub
  call of the script (repo lookup, read, PUT, read-back, check runs) has a 30 s deadline in wall-clock time
- `slickrails protect` requires `composer-audit` when `security-php.yml` is installed: a red Composer audit blocked
  nothing before (SLI-321). With `REQUIRE_PR=0` it no longer requires `size`, which only runs on pull requests, and
  says how a commit gets its checks (through a pull request; the kit's CI runs on PRs and on pushes to main/master)
- Small fixes from an external review (SLI-324): `doctor` (and `status`, `bootstrap`) probes the guard and
  pre-commit only when they are the kit's own bytes, so it never runs a foreign clone's code; npm and pnpm without a
  `test` script get an empty `CHECK_TEST` and the warning instead of a test command that runs nothing; `package.json`
  is read as text, not with `require`; the smoke workflow uses the project's package manager (it was always red in
  pnpm, yarn and bun repos); Python CI caches and audits by `requirements*.txt`/`pyproject.toml` like the detection;
  `gate init` checks the gate remote's effective push URL; the PHP pre-commit blocks when pint would check an
  unstaged working copy; the CI setup check fails on git hooks without the executable bit
- `slickrails upgrade` keeps `examples/` out of installs made by `bootstrap.sh` before the examples existed, with one
  run, also when the old CLI does the upgrade: `install.sh` (`version`, which upgrade calls after the pull, and
  `init`) brings the kit's sparse-checkout file to the list `bootstrap.sh` writes today and applies it, with one line
  of output (on stderr, so `$(slickrails version)` stays the version) only when it does. Only the list an earlier
  `bootstrap.sh` wrote is replaced; a sparse file of one's own stays. A kit the user cannot write keeps its old
  sparse file with one line of message, and the next run tries again. A full clone stays a full clone. Staged changes in the kit, or changes under the
  directories that would go, stop it before anything changes (with a message, exit 1) instead of being dropped.
  `scripts/build-examples.sh` names an invalid target (a file, or a path that cannot be created) and `mkdir`'s reason
  instead of ending with a bare `mkdir` error
- Upgrade from an install before 1.6.0 (no manifest): the kit ships the hashes of every released template
  (`templates/release-hashes`, generated from the release tags by `scripts/release-hashes.sh`), so a file that is still
  a release's unedited template is replaced instead of getting a `.slickrails-new`. A kept file is called "changed by
  you" (the manifest knows it) or "origin unknown" (no manifest), and the manifest records the kit version per file,
  only for files that have it
- `slickrails doctor` and `slickrails status` count open `.slickrails-new` files and name the next step (diff, take
  it, delete it); `init` adds `*.slickrails-new` to `.gitignore`, so `git add -A` leaves them out
- `slickrails init` on an existing install ends with an update summary (replaced / kept / open) instead of the
  first-install steps
- Stack detection: a Python repo with a `package.json` only for tooling (no `test` or `typecheck` script) is checked
  as Python (`pytest`), no longer as a Node project whose checks run nothing. `requirements-dev.txt` and other
  `requirements*.txt` count as Python too
- The `packageManager` field in `package.json` decides the package manager, ahead of the lockfiles; several lockfiles
  without it are warned about, with the choice named. Without node, `package.json` scripts are read as text
- The installer warns when it writes a `config.sh` with a typecheck but an empty `CHECK_TEST` (a yarn/bun project
  without a `test` script), in the words `doctor` uses
- The Node CI template (`ci-node.yml`) picks the package manager like `slickrails init`: the `packageManager` field
  in `package.json` first (npm, pnpm, yarn or bun; any other value is ignored), then the lockfiles in init's order
  (bun before yarn before pnpm), else npm. It went by lockfile only, pnpm first, so with several lockfiles the
  local hooks and CI could run different package managers
- `scripts/status.sh` on a branch without a commit printed its header over two lines ("HEAD" and "?"); it now names
  the branch
- A `.gitignore` that `init` creates is reported as created, no longer as "extended"
- `slickrails doctor` with Husky 9 (`core.hooksPath=.husky/_`) finds slickrails hooks chained into `.husky/<hook>`;
  it searched only `.husky/_` and reported them as a problem
- Codex hooks outside a git repository (or without `git` on the `PATH`) end quietly with exit 0 instead of failing
  on `sh "/.slickrails/…"` (SLI-210)
- `slickrails init` replaces the old Codex hook commands in `.codex/hooks.json` (exactly the pre-SLI-210 template
  text) with the new ones, so existing installs get that fix; a hook command the team wrote itself stays untouched
- A gitleaks failure (bad config, crash) was reported as "secrets found". `pre-commit` now calls it a finding only
  when gitleaks says `leaks found`; a fatal error (gitleaks ends it with exit 1 too, e.g. a broken `.gitleaks.toml`)
  still blocks, as "gitleaks failed" with its own message; any other exit is a yellow warning, and the pattern scan
  still runs

### Docs
- The docs say what the kit does (SLI-325): the GitHub AI review is advisory (it comments, it does not block a
  merge) in the README, `SLICKRAILS.md` and the team guide; a PR that weakens its own checks passes on green unless a
  reviewer is required (`CODEOWNERS` + `CODEOWNER_REVIEWS=1`); the workflows do not support the merge queue
  (`merge_group`); the stop gate lets a session go after three blocks or at its deadline. `init` installs the new
  `SLICKRAILS.md`
- README (en and de): "After init" walks through the next steps `init` prints (config, gitleaks, the agent rules
  block, the first commit, `slickrails protect`, the trust dialog and what declining it costs, fresh clones) and
  replaces "Three things the installer cannot do". New chapters: "Upgrade" (`slickrails upgrade` + `slickrails init`,
  what to do with a `.slickrails-new`, installs before 1.6.0), "Existing repos" (Husky, other hook managers,
  lefthook and hooks in `.git/hooks`, your own CI and `REQUIRED_CHECKS`, monorepos) and "slickrails + slickfab"
- README.de.md now has the same chapters and links as README.md (the file table, "What you get", reviews, status
  mod, comparison, principles, requirements). "Woher die Ideen kommen" and "Update-Strategie" are gone: no-mistakes stays
  in the local gate paragraph, git-lrc in the comparison, the update path is in "Upgrade". A test checks that both files keep the same chapters and links

## [1.6.0] — 2026-11-12

From a scan of the kit after 1.5.0 ("what can we improve, where are the gaps"), with evidence from releasing 1.5.0
itself, and from a look at what pr-agent does for its reviews.

### Added
- The Bash guard switches the git hooks on in a fresh clone (an agent's first tool call; only in its own repository,
  never over another hook manager's path)
- Update path: `.slickrails/manifest` records what the installer placed; `slickrails init` again replaces the files
  nobody edited and keeps the edited ones (`.slickrails-new` next to them). `slickrails status` names an install from
  another kit version
- `security.yml` audits pnpm, Go (`govulncheck`), Rust (`cargo audit`) and Ruby (`bundler-audit`) too
- The local review hands a failed review's findings to the next review of the branch, names the sensitive areas a
  diff touches (CI workflows, migrations, auth, payments, infrastructure, the guardrails) and leaves lockfiles,
  minified files and source maps out

### Changed
- Every stack's CI runs the checks from `.slickrails/config.sh`, the same commands as the hooks; an empty
  `CHECK_TEST` is red. Lint, format and build steps stay in the template
- All actions in the workflow templates are on their current major version; a test keeps them level with the kit's
  own workflows
- `pre-push` does not run typecheck and tests again for a state the Stop gate just saw green (and the other way round)
- The local review diffs against the default branch after a rebase or an amend, and limits itself: only what the
  diff introduces, no speculation without a code path, at most 6 findings
- A diff over `REVIEW_MAX_KB` (default 300) is cut at a file boundary; a PASS for the rest is reported as an ERROR,
  not as a pass

### Fixed
- Deleting a remote branch ran the whole suite and the AI review
- `slickrails protect` expected the pull-request-only `size` check on a branch's own commits and said so on every run
- README, launch notes and roadmap described an older state (unpublished npm/Homebrew installs, branch protection
  "never run on a real host")

## [1.5.0] — 2026-11-12

From an outside review of 1.4.0, read from the view of a company where people without an engineering background
ship code through agents: the hard boundary belongs on the server, a broken setup must not be silent, and the
guardrails should say what happens after the merge.

### Added
- Rulebook chapters "After the merge: the deploy layer" (feature flags, preview environments, staged rollout,
  rollback, error monitoring) and "Access: agents never hold production keys", English and German — recommendations,
  nothing is installed
- Setup check in CI: the `ci` job of every stack template runs `.slickrails/setup-check.sh` and fails when the git
  hooks, the checks in `config.sh` or the agents' session hooks are missing or empty (a broken setup was silent:
  every hook passed). Repository variable `SLICKRAILS_SETUP_CHECK=warn|off` is the way out
- `.github/CODEOWNERS` template for sensitive paths (auth, payments, migrations, infrastructure, the guardrails),
  placed fully commented out; enforced with `CODEOWNER_REVIEWS=1 slickrails protect`
- `CODEOWNER_REVIEWS=1 slickrails protect`: every PR needs one approving review, from a code owner where it touches
  their paths; a new push dismisses the approval. Needs a second person (nobody approves their own PR)

### Changed
- `slickrails protect` requires pull requests on main (0 approving reviews, so a solo developer merges their own PR;
  `REQUIRE_PR=0` opts out). Before, a commit whose checks had passed could still be pushed straight to main
- `slickrails protect` takes the required check names from the branch's last check runs: a matrix job reports
  `ci (ubuntu-latest)` and never `ci`, which blocked every merge. `REQUIRED_CHECKS="a; b"` names them directly (`;`, since a matrix name can contain a comma)
- `bootstrap.sh` clones without the README media (`assets/`, `demo/`, about 6 MB) by sparse checkout. The sources of the README media (motion pipeline with its own `package.json`, VHS
  tape, header renderer) left this repo; the rendered GIFs stay for the README

### Fixed
- `bootstrap.sh` builds a fresh clone next to the install dir and moves it into place when the checkout is complete;
  an install with a `.git` but no files (interrupted checkout) is checked out on the next run
- `bootstrap.sh` creates a `SLICKRAILS_BIN` that does not exist yet instead of linking into `~/.local/bin`
- Tests: the package check without jq and node clears registry settings of the host and says why it failed

## [1.4.0] — 2026-11-05

First public release. The history before it lives in a private repository; the feature dossiers in
`docs/features/` keep the why of every change, and older entries below cite commits from that history.

### Added
- A 20-second trailer at the top of the README (`assets/slickrails-trailer.mp4`)
- The Bash guard blocks commands that destroy work or data (`git reset --hard`, `git clean -f`, `git push --force`, any forced push onto main/master, `git checkout/restore .`, `rm -r` on `/ ~ $HOME . .. * .git`, `migrate:fresh`/`db:drop`/`prisma migrate reset`/…, `DROP`/`TRUNCATE` through a database client); the human runs them or sets `SLICKRAILS_ALLOW_DESTRUCTIVE=1`
- Write protection for the guardrail files (`.slickrails/*.sh`, `.githooks/`, `.claude/settings(.local).json`, `.codex/hooks.json`): shell writes are blocked for both agents, Claude Code's edit tools too (the guard's matcher is now `Bash|Edit|Write|MultiEdit|NotebookEdit`; re-running the installer widens an existing Bash-only entry)
- Package check (`.slickrails/dep-check.sh`, called by the Bash guard): an agent's `npm/pnpm/yarn/bun add|install <name>`, `pip install`, `uv add`, `poetry add` is blocked when the package was first published less than 30 days ago (npm: with fewer than 1000 downloads last week); a name that is not on npm/PyPI is pointed out, private registries and workspace packages are left alone; fails open without network; `SLICKRAILS_ALLOW_NEW_DEPS=1`
- `slickrails doctor` probes the installed hooks instead of only finding them: the Bash guard must block a `--no-verify` probe and let `git status` through, pre-commit must block a staged test key (run in a scratch repo)
- Local AI review with the user's own CLI: `REVIEW_CLI` = auto (claude, else codex) | claude | codex; Codex runs `codex exec` read-only and without a stored session (found on PATH or in the ChatGPT app on macOS). No API key, no GitHub App
- Setup follows what is installed: when the installer writes `config.sh` it turns the pre-push review on with the claude or codex CLI it finds (`--agent codex` prefers codex), says so when it finds neither; `--review auto|claude|codex|off` or `SLICKRAILS_REVIEW`. `slickrails doctor` points out an off review when a reviewer CLI is there

- `slickrails status [--github]`: one screen on where a repo stands — health (doctor's checks, summed up, problems named), the configured checks, the reviewer, the open rules from `.slickrails/STATUS.md`, the dossiers; with `--github` the last CI run of the branch and branch protection on main (each `gh` call bounded)

- `slickrails-status`, a Claude Code mod (`mods/`, offered through `.claude-plugin/marketplace.json`): one status line — guard, git hooks, local review, last session checks, open rules — refreshed after every turn, and `/slickrails` for the full status; `slickrails init --status-mod` offers it to the whole team through `.claude/settings.json`
- `slickrails status --porcelain` (key=value, no doctor run, no network) for the mod; the Stop gate records its last result (`.git/slickrails-last-gate`), shown as "Gate" in `slickrails status`
- `slickrails github-review` adds the server-side PR review later (workflow plus the App and secret steps)

### Changed
- The Node CI template caches the package manager's downloads (npm, pnpm, yarn, bun), keyed by the lockfile: runs on main fill the cache, PRs read it (the other stack templates cached already)
- The local AI review before push is the default review; the GitHub PR review (`claude-review.yml`) is opt-in (`--github-review` or `slickrails github-review`), so a fresh install needs no App, no secret and no Actions minutes for it. Rule 6 is "AI review before merge" and counts as in place when the local review runs
- The kit's own CI runs a draft PR on Linux only and the full Linux/macOS/Windows matrix when the PR is ready for review and on main (macOS minutes count 10x in a private repo on the free plan); the new scripts are shellchecked too
- Bundled install: the rulebook and the status live in `.slickrails/` (`SLICKRAILS.md`, `STATUS.md`); an older install's root files are moved there with their edits. The branch-protection script is no longer copied into the repo: `slickrails protect` runs the kit's (an unchanged old copy is removed)
- The installer is quiet: a count of added files (`--verbose` lists them) and only the next steps that apply to this repo

### Fixed
- Local AI review: the claude reviewer ran with every tool and once left a file it had written staged in the repo; it now reviews with Read, Grep and Glob only (codex already ran in its read-only sandbox)
- Local AI review: a diff git cannot build (no merge base, a shallow clone) counted as an empty diff and the push passed silently; it is now an ERROR (found by the real claude review of the script itself)
- pre-commit: with gitleaks installed, a low-entropy key (`sk-…`) slipped through, because the hook's own patterns ran only without gitleaks; they now always run

## [1.3.0] — 2026-10-22

### Added
- README animations (`assets/motion/`): six deterministic HTML scenes rendered to GIF with Playwright and ffmpeg (hero, secret blocked, red push blocked, agent cannot finish red, local gate, bypass blocked); the sources, a render report with sizes and contrast checks, and a test of the scenes are in the repo, the old static hero SVG is gone
- The PR review workflow (`claude-review.yml`) and the composite action `actions/claude-review` accept a Claude subscription token (`CLAUDE_CODE_OAUTH_TOKEN`, from `claude setup-token`) as an alternative to `ANTHROPIC_API_KEY`; the local AI review never needed a key. `security-review-ai.yml` still needs an API key. Not yet run on real GitHub
- `post-merge` hook: close-the-loop reminders after every merge — code changed without a feature dossier or changelog entry gets a loud, non-blocking nudge (inspired by CodeRabbit's post-merge actions, local-first)
- Performance as an explicit review category in all AI reviews (excessive/repeated I/O, N+1 queries — AI-generated code shows ~8x more excessive I/O than human code, per CodeRabbit's AI-vs-human report)
- Validator memory duty in the agent rules block: every caught failure gets appended to `.slickrails/review-learnings.md`
- Opt-in deep security tier: `templates/workflows/security-review-ai.yml` wraps Anthropic's official security-review action (trusted PRs only — not hardened against prompt injection)
- `/security-review` duty for security-sensitive changes and a `docs/CONTEXT.md` vocabulary habit in the agent docs; Claude Code plugin distribution added to the roadmap
- Local gate, the core idea of kunchenguid/no-mistakes without daemon, TUI or agent pipeline (opt-in): `slickrails gate init|status|remove` adds a `gate` remote; `git push gate <branch>` checks the PUSHED commit in a disposable worktree with the project's own checks (setup, typecheck, tests, optional AI review) and forwards to the real remote only on green
- Seeded-bug benchmark (`tests/benchmark/`): seeded faults and clean controls against the template hooks, installer, Stop gate and review wrapper; real-review (L2) and host checks behind `BENCH_AI=1`; a Codex layer that reports BLOCKED until a Codex backend exists
- Codex CLI parity: `.codex/hooks.json` wires the same Stop gate and Bash guard for Codex (`install.sh --agent claude|codex|both`, default both; `slickrails doctor` reports Codex hooks and says that hook trust is not verified); `docs/guides/agent-parity.md`; a real-host check (`tests/benchmark/host/codex-gate.sh`) confirmed against Codex CLI 0.163.0-alpha.10.2
- `.slickrails/bash-guard.sh` (`PreToolUse` on Bash for Claude Code and Codex): blocks `--no-verify`, `git commit -n`, `SLICKRAILS_SKIP=` and switching hooks off via `core.hooksPath`; the way out belongs to the human (`SLICKRAILS_ALLOW_BYPASS=1`)
- `slickrails doctor` also checks the repo: `core.hooksPath` in this clone, executable hooks, an empty `config.sh`, Stop hook and Bash guard configured
- `REVIEW_ON_ERROR` (warn|block) and `REVIEW_TIMEOUT` for the local AI review; `ENFORCE_ADMINS` for the branch-protection script, which now reads the settings back from GitHub

### Changed
- pre-push checks what is pushed: the pushed commit must be HEAD and the working tree clean (tags on older commits only get a note)
- The local AI review takes the verdict from a JSON schema (with jq) or demands exactly `VERDICT: PASS|FAIL`; anything else is an ERROR line, never a PASS (exit 3 = not reviewed; pre-push says so instead of "All green")
- The Stop gate no longer fails open: it also checks committed-but-unpushed work, has its own deadline, treats a crash as red, caches green states and allows 3 blocks per unchanged state
- The installer no longer switches an existing `core.hooksPath` (it says the git hooks are NOT active and records it in `SLICKRAILS-STATUS.md`) and merges the slickrails hooks into an existing `.claude/settings.json` (jq or node)
- The opt-in security workflow pins the action to a commit SHA, scans every commit of a PR and skips fork PRs
- Review walkthroughs are grouped by behavior/flow instead of by file ("code is no longer the bottleneck — understanding is")
- CI: shellcheck excludes deliberate patterns; gitleaks-action bumped to v3

### Fixed
- The setup instructions for the PR review now name the Claude GitHub App (and `/install-github-app`); without it the review job fails no matter which secret is set
- Windows (Git Bash): the full suite is green and the Windows CI job blocks merges. The Stop gate and the local gate stop hung checks with Git Bash's `ps` (no `-A`/`-o`); `bootstrap.sh` installs a small launcher where `ln -s` copies instead of linking (the copied command could not find the kit); `\r` from jq's CRLF output no longer turns a review PASS into an ERROR or breaks the branch-protection read-back
- The Stop gate's deadline counts from the hook's start, like the host's timeout; time spent on git status and the state key used to come on top. A deadline used up before the checks could start does not start them, and a stop signal that gets lost (Git Bash) is re-sent for a bounded time instead of waiting for the checks (also in the local gate)
- Security workflow: the gitleaks job may read pull requests; without it the scan failed with 403 on every PR
- Local gate: with the AI review opted in, a push could pass unreviewed and silently when the real remote's HEAD pointed at a missing branch (a bare remote made with `master` as default that only received `main`). The review base now also falls back to the remote's `main`/`master`, and the review's own messages (e.g. "skipping") appear in the push output
- CI: shellcheck clean again; the gate, its hook and the Bash guard are now part of the shellcheck run; the doctor test no longer inherits `CI=true` from the runner. Linux and macOS green on GitHub; the experimental Windows job is not (see Honest limits in the README)
- The pre-push hook handed git's hook environment (`GIT_DIR` and friends) to the project's checks. From a linked worktree, a test suite that creates its own git repositories wrote into the real one instead (its config, branches, identity, even pushes to the real remote). Checks now run without those variables; the kit's own suite also clears them
- The installer's last "next step" ("commit the changes") produced a commit the commit-msg hook refused (a big first commit needs a body); it now prints a command that passes, and reminds about `core.hooksPath` in other clones and the one-time hook trust of Claude Code / Codex
- A rename onto `.env` (also `.ENV`, or a `.env` below a non-ASCII directory) is blocked by the pre-commit hook
- The branch-protection script no longer claims "main now only accepts PRs"; it reports what GitHub stored
- `slickrails doctor` no longer executes `config.sh`

## [1.2.0] — 2026-08-24

### Added
- `slickrails` CLI (`bin/slickrails`): init, doctor, version, upgrade, dossier, uninstall
- One-line bootstrap installer (`bootstrap.sh`) → `~/.slickrails` + PATH symlink
- npm wrapper package (`npm/`, publish pending) and Homebrew formula template (`packaging/homebrew/`)
- Demo GIF tape + demo-repo script (`demo/`), render pending on `vhs`
- Reusable composite GitHub Actions: `actions/pr-size`, `actions/claude-review`
- Stacks: Go, Rust, Ruby, JVM (detection, local checks, CI templates)
- Node package-manager detection (npm/pnpm/yarn/bun) for local checks and a PM-aware `ci-node.yml`
- Windows (Git Bash) as an experimental CI matrix entry
- Opt-in local pre-push AI review (`.slickrails/ai-review.sh`, `CHECK_PREPUSH_REVIEW="1"`, no daemon)
- `slickrails dossier`: drafts a feature dossier from a diff without inventing unknowns
- Adaptive reviews (CodeRabbit-inspired, local-first): `.slickrails/review-learnings.md` (waive/tighten finding types), `REVIEW_PROFILE` (quiet/chill/assertive), PR reviews open with a walkthrough and risk-ranked findings
- Guides: team adoption, stack matrix (`docs/guides/`)
- `LAUNCH.md`: release checklist, Show HN/Reddit drafts, ten good-first-issue seeds

### Changed
- `install.sh` also installs `.slickrails/ai-review.sh` and writes `CHECK_PREPUSH_REVIEW` into the generated config
- Test suite grown to 25 scenarios (new stacks, PM detection, CLI, bootstrap)

## [1.1.0] — 2026-08-24

### Added
- MIT license, contributing guide, security policy, issue templates
- English as the primary language; German docs preserved (`*.de.md`, `templates/de/`), selectable via `install.sh --lang de`
- Committed test suite (`tests/run.sh`) covering installer and every hook
- CI for the kit itself (shellcheck + test suite)
- `AGENTS.md` support: the session-rules block is written for any coding agent (Claude Code, Codex, Cursor, …), not just Claude
- `install.sh version` command
- `ROADMAP.md`

### Changed
- Kit dogfoods itself: slickrails is installed into its own repository

## [1.0.0] — 2026-08-24

### Added
- The rulebook (`SLICKRAILS.md`, 12 rules) with layered enforcement model
- Git hooks: pre-commit (secrets scan, .env block), commit-msg (body required for large commits), pre-push (typecheck + tests)
- Claude Code Stop hook: sessions cannot claim "done" while checks are red
- GitHub Actions: CI per stack (Node/Python/Swift), Playwright smoke, security scan, AI review, PR size guard, Dependabot
- Feature dossiers (`docs/features/`) for builder organizations: plain-language intent, decisions, test path, bugfix history
- Idempotent installer with stack detection; never overwrites existing files
- Branch protection setup script (gh CLI)
