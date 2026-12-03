# Fewer false alarms in commit-msg and pre-commit

**Status:** active · **As of:** 2026-11-27 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
Linear SLI-177, part of the spec SLI-171 "Hooks without false alarms": "The two commit hooks only fire when something
is really missing or a secret is really in there. Small commits with a lockfile change need no novel, and a word like
`disk-encryption…plugin` is no key." Behind it: a hook that is red for no reason gets bypassed, and then it
protects nothing.

Acceptance criteria, in short: lockfiles, snapshots, minified files, source maps and binaries don't count toward the
commit-msg threshold, and the threshold is set in `config.sh` (good-first-issue 5 in LAUNCH.md); a printed
placeholder (`Why: <…>`) is no body; `sk-` anchored at a word boundary, `+++ b/<path>` headers excluded; gitleaks via
`gitleaks git --staged`, exit 1 = finding, other exits = a yellow warning with stderr; the message names the tool; the
benchmark stays at 11/12 caught and 0 false positives or gets better.

## Decisions
- **What counts as generated** is decided by the base name: `*.lock`, `*.lockb`, `*.lock.json`, `package-lock.json`,
  `pnpm-lock.yaml`, `npm-shrinkwrap.json`, `go.sum`, `*.snap`, `*.min.<ext>`, `*.map`; binaries have no line count
  anyway. Lockfiles with a dash are named one by one: a pattern `*-lock.<ext>` would also skip `use-lock.ts`. The issue
  said `*lock*`; taken literally it would also skip `clock.js` or `blocklist.ts`, real code, so the list names the
  lockfile shapes instead (a test holds `clock.js` as counting).
- **Paths read with `--numstat -z --no-renames`**: unquoted (non-ASCII, spaces) and one plain path per file. Without
  `-z` git quotes `café/…` and the end-of-name match breaks (the same trap pre-commit hit with `.env`).
- **Threshold order:** `SLICKRAILS_COMMIT_BODY_MIN` (one commit) > `COMMIT_BODY_MIN` in `.slickrails/config.sh` (the
  repo) > 30. A non-number is named and the default applies; blocking every commit over a typo would be a false alarm
  of its own. commit-msg now sources `config.sh` like pre-commit already did.
- **Placeholder** = a line that is only an optional `Label:` plus `<…>`. `Vec<u8>` inside a sentence still counts.
  The first-commit command the installer printed held such a placeholder (`-m "Why: <the standard for this repo>"`),
  so every fresh install would have been stuck on its first commit. Decision of the rails lead (overrides the
  criterion's wording "refuted if the printed example passes unchanged"): the installer prints a real why + what, and
  a test runs the printed command unchanged in a freshly installed repo and expects the commit to pass. install.sh
  changed on that one line only (SLI-184/185 work at its end).
- **`sk-` boundary:** the character before `sk-` must not be a letter or digit; `_`, `-` and a URL-encoded `=`
  (`%3D`) count as a boundary, so `OPENAI_KEY_sk-…`, `api-sk-…` and `key%3Dsk-…` stay caught. Diff headers are skipped by
  state (from `diff --git` to the first `@@`), not by a `+++` prefix: an added line whose text starts with `++` stays
  in the scan.
- **gitleaks version:** `gitleaks git --help` must name `gitleaks git`; an older gitleaks answers an unknown command
  with its root help (exit 0), so the exit code alone would not tell. Older versions fall back to `protect --staged`.
- **gitleaks exit codes:** 1 with `leaks found` on stderr = finding (block, "gitleaks found…"); 1 without it = a
  fatal gitleaks error (gitleaks 8.30.1 ends a broken `.gitleaks.toml`, a missing `--config` or a non-repo with an FTL
  line and exit 1): block as "gitleaks failed: <the FTL line>", so a tool error stays red but is not called a secret;
  any other non-zero = `WARN — gitleaks did not run
  through (exit N)` with the last 5 lines of its stderr, and the commit goes on through the pattern scan. Yellow only
  when stderr is a terminal (no escape codes in logs). Rejected: blocking on a tool failure (a broken config would
  block every commit for a reason that is not a secret).
- **Tool named in every block:** "gitleaks found…" or "the pattern scan found…".
- **Benchmark:** two new controls that the old hooks fail (`pc-sk-inside-word`, `cm-lockfile-two-liner`), so the
  improvement shows in the number and cannot quietly come back.

## Where it lives
- `templates/hooks/commit-msg` — generated-file filter, placeholder rule, threshold from config.sh
- `templates/hooks/pre-commit` — gitleaks `git`/`protect` choice and exit codes, anchored `sk-`, header skip, messages
- `tests/run.sh` — sections `pre-commit`, `commit-msg` and the first-commit check in "installer honesty"
- `tests/benchmark/cases/pc-sk-inside-word`, `tests/benchmark/cases/cm-lockfile-two-liner`, baseline `deterministic.txt`
- `install.sh` — the printed first-commit command (one line)
- The kit's own `.githooks/commit-msg` and `.githooks/pre-commit` are guarded against agents; a human copies the
  templates over them after reading the diff; the `dogfood` test catches a copy that lags behind

## How to test it
1. `sh tests/run.sh` — the SLI-177 tests are in the pre-commit and commit-msg sections (lockfile repro, placeholder,
   `disk-encryption…pluginxx`, `+++ b/` path, gitleaks new/old/broken stand-ins).
2. `PATH=/usr/bin:/bin sh tests/benchmark/run.sh` (without gitleaks) — expect
   `caught 11/12 faults, false positives 0/12 controls, known-miss 1`.
3. By hand: in a repo with slickrails, change two lines plus `pnpm-lock.yaml`, `git commit -m "bump"` → passes.

## Limits & open items
- A gitleaks failure with exit 1 blocks the commit (as "gitleaks failed"), one with another code only warns. The
  issue asked for a warning on failures; exit 1 cannot be told apart from a finding by the code alone, so it stays red.
- The `sk-` pattern needs 20+ letters/digits right after `sk-`, or one of the prefixes `sk-proj-`, `sk-ant-`,
  `sk-svcacct-` followed by 20+ letters, digits, `_` or `-` (SLI-323). Other shapes are left to gitleaks.
- The installer's generated `config.sh` does not list `COMMIT_BODY_MIN` yet (this change stayed in the hook sources);
  the variable is documented in SLICKRAILS.md.

## History
- 2026-11-27: created (SLI-177, spec SLI-171).
- 2026-11-27: the installer's first-commit command had a `<placeholder>` the new hook refuses → fresh installs stuck on the first commit → real text in install.sh, test runs the printed command unchanged.
- 2026-12-02: review of PR #41 → (1) real gitleaks ends a broken config with exit 1 (FTL), the hook said "found potential secrets"; the test stub used exit 126, which real gitleaks never does → hook reads stderr for `leaks found`, otherwise "gitleaks failed: <FTL line>", stub now exit 1 + FTL. (2) the `*-lock.<ext>` pattern also skipped `use-lock.ts` (fixed in b67fffd, dossier still named it) → list names the lockfiles. (3) the `sk-` boundary let `OPENAI_KEY_sk-…`, `api-sk-…`, `key%3Dsk-…` through → only a letter or digit before `sk-` rules a key out, `%3D` counts as a boundary.
- 2026-12-03 (SLI-323, from the review of PR 41): `sk-proj-…`, `sk-ant-…` and `sk-svcacct-…` keys got through
  the pattern scan (only gitleaks knew them) → the pattern knows the three prefixes. And any `.map` file was skipped by
  the commit-msg threshold (a hand-written `floor.map` too) → only real source maps (`*.js.map`, `*.css.map`, `*.ts.map`
  and the like) count as generated.
