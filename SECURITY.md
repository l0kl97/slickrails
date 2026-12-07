# Security Policy

slickrails is a set of local shell hooks and GitHub Actions templates. It runs
no daemon, phones no home, and collects no telemetry.

## Reporting a vulnerability

If you find a security issue — e.g. a way to smuggle secrets past the
pre-commit scan, a command-injection vector through `.slickrails/config.sh`,
or a malicious-repo scenario against `install.sh` — please **do not open a
public issue**. Email kontakt@jonahjeschkeit.com with the details and a
reproduction. You will get a response within a week.

## Scope notes

- The fallback secrets scanner (used when `gitleaks` is not installed) is
  pattern-based and intentionally simple; it is a safety net, not a guarantee.
  Install `gitleaks` for real coverage.
- With `core.hooksPath=.githooks`, Git runs hooks from the current checkout,
  including a foreign PR. Those hooks source that checkout's `.slickrails/config.sh`.
  A `post-checkout` hook can run as soon as Git switches to the PR or creates
  its worktree.
- When reviewing a foreign PR, disable hooks for each Git command that fetches
  or checks it out. For example, fetch GitHub PR 123 and choose either checkout
  or a separate worktree:

  ```sh
  git -c core.hooksPath=/dev/null fetch origin pull/123/head
  git -c core.hooksPath=/dev/null checkout --detach FETCH_HEAD
  git -c core.hooksPath=/dev/null worktree add --detach ../pr-123 FETCH_HEAD
  ```

  The override applies only to that command. Keep using it for Git commands
  that can run hooks while you work in the foreign checkout; the agent guard also accepts one `-C <path>` after it for read-only commands such as `status`, `log` and `diff`. It passes only listed options per subcommand (no `--output`, `--ext-diff`, `--textconv`, `--no-index`), because those write files or start programs.
- Run the installed `slickrails doctor` to see which hook or config paths
  differ from the locally available default branch. The warning is informational.
  Once a hostile checkout's hooks have run, slickrails provides no protection
  against their effects.
- Since 1.8.1 the CI secret scan takes `.gitleaks.toml` and `.gitleaksignore`
  from the PR's base commit, keeps gitleaks' built-in rules on and ignores
  inline `gitleaks:allow` comments, so a PR cannot exempt its own secret.
  Merge commits are scanned against Git's automatic merge. Known limit:
  gitleaks' built-in path allowlist skips files named `.gitleaks.toml`, also
  in subfolders.
- The push gate (`slickrails gate`) runs its `pre-receive` through Git's hook
  lookup. Since 1.8.1, `slickrails gate init` pins the gate repository's
  `core.hooksPath` to its own `hooks` folder and fails unless the hook
  rejects a probe push, so a global `core.hooksPath` no longer switches it
  off. Gates set up before 1.8.1 need `slickrails gate init` once more.
