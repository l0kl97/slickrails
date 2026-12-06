# Workflow templates: hardened

**Status:** active · **As of:** 2026-12-02 · **Built by:** Atlas with Claude Code

## The ask (plain language)
From an outside code review (findings B4, B1, B5, B8, B9, B10, B14, confirmed on the code): "The workflow templates
should run the same in organisation and private repos, scan the whole PR, have only the rights they need, and count
the PR size correctly." The worst one: `security.yml` used gitleaks-action, which stops in an organisation repo
without a paid licence, so the required `gitleaks` check was red forever and blocked every merge.

SLI-350 asks to keep the default CI secret rules enabled, catch secrets introduced during merge conflict resolution
without reporting secrets already on the base, and reject invalid PR size limits such as `8oo`.
The follow-up asks CI to keep merged false-positive exceptions and prevent a PR from suppressing its own findings
through changes to `.gitleaks.toml` or `.gitleaksignore`.
The second review asks CI to ignore inline allow comments, handle octopus merges explicitly, and restore trusted
exceptions for weekly and manual scans.

## Decisions
- **gitleaks CLI instead of gitleaks-action.** The action needs `GITLEAKS_LICENSE` for organisations and lists only the
  first 30 commits of a PR through the API. The CLI needs neither licence nor token. Version and SHA256 are pinned in
  the step (`VERSION`, `SHA256`): no `curl | sh`, a changed download fails the job. Rejected: passing
  `GITLEAKS_LICENSE` through (still a paid licence, still 30 commits).
- **Range:** PR `base.sha..head.sha` (every commit of the PR, however many); push `before..sha`; schedule, manual
  dispatch, a first push (no or zero `before`) and a force push (`before` is not in the clone) the whole history. A secret already on main does not make every PR red; the push and the
  weekly run catch it.
- **The range is checked with `git rev-list` first:** gitleaks says "no leaks found" (exit 0) for a range git cannot
  resolve (seen with 8.30.1).
- **CI reads scanner policy from a trusted commit.** For a PR this is `pull_request.base.sha`, and for a push this is
  `before` when it resolves. Weekly scans and manual runs on the default branch use the scanned commit's policy.
  CI copies both policy files from that commit with `git show`. The temporary TOML
  keeps the config's top-level rules and allowlists and replaces its `extend` settings with `useDefault = true`.
  This overrides `useDefault = false` and `disabledRules` and keeps extension paths and URLs out of CI. Put any
  rules or exceptions needed in CI in the base `.gitleaks.toml` or `.gitleaksignore`. CI disables inline
  `gitleaks:allow` comments with `--ignore-gitleaks-allow`. Without a trusted policy commit, CI uses the built-in rules
  alone, including when a manual run selects another ref.
- **CI scans the Git history from a temporary directory.** Gitleaks also reads `.gitleaksignore` from its source
  directory when given an explicit ignore path. The temporary directory lets CI provide only trusted fingerprints,
  or an empty ignore file when the trusted commit has none. Local pre-commit uses the developer's config and an independent
  staged pattern scan.
- **Merge patches use `-m --diff-merges=remerge`.** Git compares two-parent merges to its automatic merge result.
  The scan sees edits made during resolution and skips changes inherited from the base parent. Git produces no
  remerge patch for a merge with three or more parents. In a PR or push range (new commits) CI fails with the
  octopus merge's SHA, so nothing is skipped silently. A full-history scan (schedule, manual run, first push, a
  force push with an unknown base) meets old history: a second gitleaks run scans only the octopus merges
  (`--min-parents=3`) against their first parent, and CI prints a notice per merge. That run may report what the
  other parents brought; the alternative, skipping them, could hide a secret only the merge introduced, and an
  octopus merge anywhere in history would otherwise keep the weekly scan red for good. The main run excludes them
  (`--max-parents=2`). The test suite runs this step with the first python that has `tomllib` (3.13, 3.12, 3.11,
  then `python3`) and skips the scan cases with one SKIP line when there is none; the workflow itself runs on
  ubuntu-latest (python 3.12).
- **`permissions: contents: read` at the top of every workflow.** Older repos and organisations hand out a write token
  by default; dependency install scripts would get it. Only `claude-review.yml` (job level) and
  `security-review-ai.yml` write, to comment.
- **Only steps that get a secret are pinned to a commit** (`claude-code-action@<sha> # v1.0.292`, which is what `v1`
  pointed to). The rest stays on major tags, as before; Dependabot updates both forms.
- **PR size:** `git diff BASE...HEAD` (from the merge base) and `shell: bash`, so pipefail turns a failed diff red.
- **Install step:** no `a && b` — under `bash -e` a failed `tar` left of `&&` did not stop the step (found by the test).

## Where it lives
- `templates/workflows/security.yml`, `.github/workflows/security.yml` — steps "Install gitleaks", "Scan for secrets"
- `templates/workflows/*.yml`, `.github/workflows/*.yml` — top-level `permissions`
- `templates/workflows/claude-review.yml`, `actions/claude-review/action.yml` — pinned `claude-code-action`
- `templates/workflows/pr-size.yml`, `.github/workflows/pr-size.yml`, `actions/pr-size/action.yml` — size count
- `templates/workflows/security-review-ai.yml` — `ready_for_review`
- `tests/run.sh`, section "workflow templates, hardened (SLI-322)"; `wf_step` takes a step out of a workflow file and
  runs it the way GitHub does (`bash -e`, or `bash -eo pipefail` with `shell: bash`)
- `tests/fixtures/init-baseline/*.txt` — rewritten for the changed workflow files only

## How to test it
1. `sh tests/run.sh` — the SLI-322 section: a leak in the 35th commit of a PR is red, a clean PR is green although an
   older commit before its base leaked, schedule and first push scan everything, an unknown commit is red; a download
   with the wrong checksum fails and is not installed; 800 lines since the merge base are green, 801 red, while main
   grew by 900; a failed diff is red. The gitleaks scan needs `gitleaks` on the PATH (else SKIP; the kit's own CI
   installs it on Linux) and Python 3.11+ for parsing base TOML (provided by the Ubuntu runner).
   SLI-350 also checks that a PR config cannot drop default rules, a merge-only secret is caught, a base secret
   stays out of the report, and invalid `max` inputs fail with a clear error.
   The review cases check that base allowlists and fingerprints work, PR changes to either policy file leave the
   new finding visible, and the built-in scan runs with an explicit base extension.
   The second review cases check inline comments on PRs and pushes, the octopus diagnostic, and policy selection
   for full-history scans with real gitleaks in both workflows. The third review cases check that schedule, manual and
   first-push scans pass a clean octopus merge with a notice, still find a secret only the octopus merge added, and
   that PR and push ranges with a new octopus merge stay red.
2. On GitHub: the `gitleaks` job of a PR prints `Scanning <base>..<head>` and the number of commits scanned.

## Limits & open items
- Updating gitleaks is manual: Dependabot does not see `VERSION`/`SHA256` in a `run` step.
- Linux x64 runners only (the download is `linux_x64`).
- Gitleaks' built-in path allowlist still excludes files named `.gitleaks.toml` in subfolders.
- Merge queue (`merge_group`) is still not supported (review finding B16, not part of this change).

## History
- 2026-12-02: created (SLI-322).
- 2026-12-02 (review of #35): a force push to main left `before` unresolvable after the checkout, so the scan stayed
  red, also on a re-run → a base git cannot resolve means the whole history; an unknown head stays red. This repo's
  CI installs the same pinned gitleaks before the suite (Linux), so the scan tests run there instead of SKIP; the
  suite checks that both pins are the same.
- 2026-12-06 (SLI-350): a PR config could suppress findings → gitleaks picked up checkout rules → CI passes an
  explicit default-rules config. Merge-only secrets passed → the Git log omitted merge patches → scan remerge diffs.
  An oversized PR with `max: 8oo` passed → the numeric comparison errored inside `if` → validate the input before
  counting lines.
- 2026-12-06 (SLI-350 review): merged exceptions stopped working and PR fingerprint ignores still took effect
  → CI replaced the config and gitleaks auto-loaded ignores from the checkout
  → CI takes both files from the range base and scans from a temporary source directory.
- 2026-12-06 (SLI-350 second review): inline comments suppressed findings → gitleaks honored inline allows →
  CI disables them. Octopus merge edits went unseen → Git emitted no remerge patch → CI rejects the range with
  the merge's SHA. Weekly exceptions stopped working → there was no range base → weekly runs and manual scans
  of the default branch read policy from the scanned commit and retain the built-in rules.
- 2026-12-06 (SLI-350 third review): one octopus merge in history kept the weekly and first-push scans red for
  good, and the suite failed on a python3 without `tomllib` (macOS ships 3.9) → the octopus check ran on every
  range → it is red only for PR and push ranges; full-history scans scan octopus merges against their first
  parent with a notice. The tests choose a python with `tomllib` or skip with a SKIP line.
