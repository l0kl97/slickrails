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
  that can run hooks while you work in the foreign checkout.
- Run the installed `slickrails doctor` to see which hook or config paths
  differ from the locally available default branch. The warning is informational.
  Once a hostile checkout's hooks have run, slickrails provides no protection
  against their effects.
- The CI secret scan reads `.gitleaks.toml` from the checked-out PR. A PR that
  brings its own config without `[extend] useDefault = true` can drop the
  built-in rules for its own scan, and a secret that first appears in a merge
  commit's conflict resolution is not scanned. Both are planned for 1.8.1.
- The push gate (`slickrails gate`) runs its `pre-receive` through Git's hook
  lookup. Since 1.8.1, `slickrails gate init` pins the gate repository's
  `core.hooksPath` to its own `hooks` folder and fails unless the hook
  rejects a probe push, so a global `core.hooksPath` no longer switches it
  off. Gates set up before 1.8.1 need `slickrails gate init` once more.
