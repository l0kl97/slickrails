# Hooks in a foreign checkout

**Status:** active · **As of:** 2026-12-04 · **Built with:** Codex

## The ask (plain language)

SLI-338 asks slickrails to point out when a checkout uses different Git hooks or
hook configuration from the default branch. Checking out someone else's PR,
including in a linked worktree, can immediately run its `post-checkout` hook.
Document how to fetch and check out that PR without running its hooks.

## Decisions

- The installed `slickrails doctor` does the comparison. A hostile branch can
  replace a hook along with any self-check it contains, so code from the
  checkout cannot vouch for itself.
- Compare against `origin/HEAD` first, then fall back to `main` or `master`
  using refs already present locally. With no remote or usable default ref, the
  comparison stays silent. The warning names the paths and leaves the exit
  status alone. Intentional edits on a feature branch get the same information.
- Doctor compares the files on disk with the local baseline tree. It hashes
  their raw bytes with Git filters disabled and reports a warning if it cannot
  complete the comparison.
- Document `git -c core.hooksPath=/dev/null` for `fetch`, `checkout` and
  `worktree add`. SLI-343 specifies this bare form for the agent guard.

## Where it lives

- `bin/slickrails` dispatches to the installed kit's `install.sh doctor`.
- `SECURITY.md` documents the review commands and the limits of the warning.
- `tests/run.sh` checks Git's checkout behavior and the doctor's output and status.

## How to test it

Run `sh scripts/lint.sh` and `sh tests/run.sh` in a throwaway clone with tags
and its remote removed. The SLI-338 section reproduces the incoming hook's
marker and verifies that the per-command override suppresses it. It also checks
that doctor skips a configured filesystem monitor and clean filter, reports
additions, deletions and an unreadable baseline, and preserves exit codes.
For a missing tree in a partial clone, it checks for one warning and confirms
the configured SSH command never writes its marker.

## Limits & open items

- The comparison depends on local refs, which can be stale. The warning cannot
  undo any code that ran during checkout. The command-line override lasts for
  one Git invocation.
- Checkout conversions such as CRLF line endings can appear as differences
  because the comparison uses the bytes on disk.
- Threat model of the check: what a foreign checkout brings is tracked files
  (hooks, `config.sh`, `.gitattributes`). `.git/config` with its remotes,
  helpers and `core.sshCommand` is the user's own; a PR cannot write it. The
  transport block is defence in depth for Git before 2.45, where
  `GIT_NO_LAZY_FETCH` does nothing. On such Git an empty `GIT_ALLOW_PROTOCOL`
  still lets a remote with an empty helper name through; that remote would
  have to be in the user's own config. On current Git the partial-clone test
  passes without the transport block too, because lazy fetch is already off.

## History

- 2026-12-07 (SLI-361) — symptom: `git -c core.hooksPath=/dev/null show HEAD:x --output=<file>` (also `--out`, `--outp`,
  also in the `-C` form) passed the guard, and git wrote any file (`.git/config`, `~/.zshrc`) = code execution;
  `--ext-diff`, `--textconv` and `cat-file --filters` start programs. Cause: the bare form checked the words after the
  subcommand only for their characters. Fix: an allowlist of options per subcommand (exact whole words; any other word
  starting with `-` is blocked, as is a path word starting with `-` after `--`); `diff` takes no absolute or `..` path
  (git would read arbitrary files, like `--no-index`); `worktree` only `add`, `list`, `remove`, `prune`. The allowlist
  holds the options the review roles use (`status --short`, `diff --quiet`, `worktree add --detach`, log/diff ranges ...).
  Rework: `worktree add <path>`, `worktree remove <path>` and `clone <url> <dir>` took any destination (an absolute
  `~/.config/git`, a relative `.claude` / `.codex`), and git writes the foreign revision there = code execution, the same
  class as `--output`. Now the destination is one plain relative component (`^[A-Za-z0-9_][A-Za-z0-9._-]*$`) or
  `.slickfab-review-*`; absolute, `~`, any `/`, `..` and every other leading-dot name is blocked. `clone` without a
  directory is judged by the name git derives from the URL (last component, `.git` cut off). `--depth=1` stays blocked
  (only `--depth 1` is on the list), now documented by a test.
  Counter-check (read-only, second model): the verifier's `.slickfab-verify-*` worktree was blocked, so it is allowed
  like `.slickfab-review-*`; `worktree remove` takes only those two names, because git finds the worktree by path suffix
  and a plain name could remove one elsewhere; `fetch`, `checkout`, `switch` lost `--force` (overwrites a local branch,
  discards local changes). The release's push review found that a fetch refspec starting with `+` forces the same way;
  it is blocked too. Accepted, not fixed here: what the user's own git config starts (pager, diff drivers,
  fsmonitor, credential helpers) runs the same with or without the override.

- 2026-12-06 (SLI-356) — ask: review roles run read-only Git commands inside the foreign checkout with `-C <path>`.
  Decision: the guard allows one `-C <plain path>` after the override for `status`, `log`, `diff`, `show`, `rev-parse`,
  `ls-files`, `cat-file`, `merge-base`, never for fetch, clone, checkout, switch, worktree.

- 2026-12-04 (SLI-338) — Git ran the incoming PR's hook because the configured
  hooks path is relative to the worktree. Doctor now shows which paths differ,
  and the security policy gives reviewers the per-command override.
- 2026-12-04 (SLI-338 review) — Doctor could start a filesystem monitor when
  reading the Git index or a clean filter when diffing the worktree. It now
  enumerates tree paths and checkout files directly, with fsmonitor disabled
  for each Git command, and reports comparison failures without affecting
  its exit status.
- 2026-12-04 (SLI-338 second review) — With Git older than 2.45, reading a
  missing baseline tree in a partial clone could trigger a fetch. Doctor now
  blocks all Git transports for the comparison and warns if the tree is missing.
