<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/header.png">
  <source media="(prefers-color-scheme: light)" srcset="assets/header-light.png">
  <img src="assets/header.png" alt="slickrails: guardrails for AI-built codebases" width="100%">
</picture>

<p align="center">
  <a href="assets/slickrails-trailer.mp4"><img src="assets/slickrails-trailer.jpg" alt="slickrails trailer: your AI agent says it is done, slickrails checks" width="100%"></a>
  <br><sub><a href="assets/slickrails-trailer.mp4">▶ Watch the trailer (20 s)</a></sub>
</p>

**Guardrails for AI-built codebases.** Everyone on your team can build
now; slickrails makes it safe to ship what they build. One command
pulls an enforced engineering standard into any repo: git hooks, GitHub
Actions, branch protection, AI review, and a documentation layer that
preserves the *why* behind AI-generated code, so a developer two months
later isn't staring at a two-line commit wondering what happened.

No daemon, no cloud account, no telemetry. Just inspectable POSIX shell
and YAML you can read in an afternoon.

> Deutsch? [README.de.md](README.de.md) · Regelwerk: [SLICKRAILS.de.md](SLICKRAILS.de.md)

## The problem

<p align="center">
  <img src="assets/motion/out/chaos-to-rails.gif" alt="Tangled lines snap onto three green rails; a dot passes the hooks, tests and review stations." width="100%">
</p>

AI coding tools turned everyone into a builder, including people who
have never written software. That's the point. But it creates a failure
mode no linter catches: the intent, decisions, and test path of a
feature live in a chat history that's gone tomorrow. Add the classic
AI-code pitfalls (insecure defaults, happy-path-only tests,
unreviewable 2,000-line PRs, code written as if it runs in a vacuum)
and you get fast code with no one left who understands it.

slickrails catches the mechanical failures with deterministic hooks
that can't be talked out of it, and assigns the judgment calls to fresh
AI reviewers with no author bias.

## Quickstart

```sh
# One line: installs the kit to ~/.slickrails and puts `slickrails` on PATH
curl -fsSL https://raw.githubusercontent.com/l0kl97/slickrails/main/bootstrap.sh | sh

cd your-project
slickrails init                      # or: slickrails init --lang de
```

<p align="center">
  <img src="demo/slickrails-demo.gif" alt="Demo: a committed secret is blocked, a push with red tests is blocked, the fixed push goes out green" width="100%">
</p>

Prefer not to pipe curl into sh? Clone and run `sh slickrails/install.sh`
from your project for the same result. An npm wrapper and a Homebrew
formula are prepared in the repo, not published yet.

The installer detects your stack (Node/TypeScript with npm, pnpm, yarn
or bun, Python, Swift, Go, Rust, Ruby, JVM, PHP/Laravel), also several
in one repo and code one folder down (see [Monorepos](#existing-repos)),
is idempotent, and **never
overwrites existing files**: divergent updates land as
`*.slickrails-new` next to the original.
[docs/guides/stacks.md](docs/guides/stacks.md) lists what each stack
gets. To look before you install: [examples/](examples/README.md) has
three small repos set up with the kit, each with a filled-in dossier.

## After init

`init` ends with a numbered list of next steps. It lists only the steps
that apply to this repo and this machine. In order:

1. **Check `.slickrails/config.sh`.** The hooks and CI run these
   commands. Are they right for this repo?
2. **Install gitleaks** (`brew install gitleaks`), if it is missing.
   Without it the pre-commit hook only knows a few key formats (OpenAI,
   AWS, GitHub, Slack, Google, private keys). Other tokens, passwords
   and connection strings get committed unnoticed.
3. **Read the slickrails block in `CLAUDE.md` and `AGENTS.md`** (between
   `slickrails:start` and `slickrails:end`). Your coding agents work by
   these rules. Project-specific review points go in
   `.slickrails/rules.md`.
4. **Commit.** The first commit is big, so the commit-msg hook asks for
   a body. `init` prints a command that passes as printed.
5. **Protect main on GitHub** after the first push:
   `slickrails protect`. It needs `gh` (`gh auth login`); without it,
   `init` says how to install it. Every change then goes through a pull
   request with green checks. Listed when `origin` is on GitHub.
6. **Trust the agent hooks once.** Claude Code asks before it runs new
   project hooks; in Codex you review them with `/hooks`. If you
   decline, they stay off: no Stop gate (the checks before an agent ends
   its turn) and no Bash guard (it stops `--no-verify` and destructive
   commands). The git hooks and CI still run.
7. **Fresh clones.** `core.hooksPath` is local to a clone; git does not
   copy it. An agent's first tool call in a fresh clone switches the
   hooks on. A human runs `git config core.hooksPath .githooks` once.

Between steps 5 and 6 the same list offers optional steps: the AI review on GitHub too
(`slickrails github-review`, see [Requirements](#requirements)), the
status line mod, and slickfab (see
[slickrails + slickfab](#slickrails--slickfab)). If another hook
manager such as Husky owns `core.hooksPath`, `init` ends with a block
that says the slickrails hooks are NOT active and how to chain them
(see [Existing repos](#existing-repos)).

`slickrails doctor` checks your environment and, inside a repo, whether
the hooks are really wired up and answer a probe (the guard must block
`--no-verify`, pre-commit a staged test key). It also warns when
`.githooks/` or `.slickrails/config.sh` differ from the default branch,
for example after checking out a foreign PR (see `SECURITY.md`).
`slickrails status` puts
it on one screen: health, checks, per stack whether agents can test,
typecheck and start it here, the reviewer, which rules are still open, the dossiers, and with `--github` the last CI run and branch
protection. Before its next steps, `init` prints the same per-stack self-check: `ok`,
`not runnable` (with the reason and the fix), `not set up` or `missing`.
It only looks at files and the PATH; nothing is run.

Hooks started from an app (Claude Code from a launcher, Codex, GitHub
Desktop) don't get your shell profile's PATH. They build their own via
`.slickrails/env.sh`: known tool folders (pnpm, nvm, volta, mise) and
the login shell's PATH, plus `SLICKRAILS_EXTRA_PATH` in `config.sh` for
anything else. `doctor` says per check whether a hook would find its tool.

## What you get

| Layer | Mechanism | Catches |
|---|---|---|
| Commit | `pre-commit` hook | secrets, `.env` files |
| Commit | `commit-msg` hook | large commits without a why+what body |
| Push | `pre-push` hook | red typecheck/tests leaving the machine |
| AI session | Stop hook for Claude Code and Codex CLI (+ Bash guard) | sessions claiming "done" while checks are red; `--no-verify` bypasses |
| PR | CI workflow (per stack) | a missing or empty guardrail setup; the same typecheck and tests the hooks run (`.slickrails/config.sh`), plus lint and build where the stack has them |
| PR | Playwright smoke workflow | browser-only bugs unit tests can't see |
| PR | security workflow | leaked secrets in history, vulnerable deps |
| PR | `pr-size.yml` | unreviewable 2,000-line AI mega-PRs |
| Push | local AI review with your own `claude` or `codex` CLI, **the default**: your subscription, no API key, no GitHub App, no Actions minutes (on when setup finds one) | logic errors, injection, races, happy-path tests in the outgoing diff |
| PR (opt-in) | `claude-review.yml` via `slickrails github-review`: the same review server-side, for teams that want it on GitHub too | the same, on every PR; opens with a walkthrough, findings risk-ranked. Advisory: it comments, it does not block a merge |
| Push (opt-in) | local gate: `git push gate <branch>` | the pushed commit is checked in a disposable worktree and forwarded only on green |
| PR (opt-in) | Anthropic security-review action | deep semantic security analysis, line-level comments (trusted PRs only) |
| Merge | `slickrails protect` | direct pushes to main (every change through a PR with green checks; optional code-owner review) |
| After merge | `post-merge` hook | code landing without a dossier or changelog entry |
| Forever | feature dossiers (`docs/features/`) | "nobody remembers why this exists" |

### What lands in the repo

| File in your repo | Purpose |
|---|---|
| `.slickrails/SLICKRAILS.md` | The rulebook (a copy of the standard) |
| `.slickrails/STATUS.md` | Which rules are in place, which are not (rule 10) |
| `.slickrails/config.sh` | The checks for hooks and CI (detected per stack, yours to edit) |
| `.slickrails/env.sh` | The hooks' PATH: finds tools an app-started hook would miss |
| `.slickrails/rules.md` | Project-specific review focus |
| `.slickrails/review-learnings.md` | Team preferences every AI review honors |
| `.slickrails/session-check.sh` | Stop hook script: blocks while checks are red, lets go loudly after 3 blocks |
| `.slickrails/bash-guard.sh` | PreToolUse guard: blocks `--no-verify`/`SLICKRAILS_SKIP=`, writes to the guardrail files and destructive commands (`git reset --hard`, force push, `rm -rf ~`, database resets) |
| `.slickrails/dep-check.sh` | The guard's package check: blocks a package younger than 30 days with little use; a name that does not exist on npm/PyPI/Packagist is only reported (slopsquatting) |
| `.slickrails/ai-review.sh` | Local AI review before every push with your `claude` or `codex` CLI (no API key, no daemon; on when the installer finds one) |
| `.slickrails/setup-check.sh` | Runs in CI: red when hooks, checks or agent hooks are missing or empty |
| `.slickrails/manifest` | What the installer placed; with it, a later `slickrails init` replaces files nobody edited |
| `.claude/settings.json` | Claude Code Stop hook and Bash guard (enforcement, not just instructions) |
| `.codex/hooks.json` | The same for the Codex CLI; new project hooks need one review in Codex (`/hooks`) |
| `.githooks/pre-commit` | Secrets scan, `.env` block, optional lint |
| `.githooks/commit-msg` | A why + what body from about 30 changed lines (lockfiles, snapshots, minified files and source maps don't count; `COMMIT_BODY_MIN` sets it) |
| `.githooks/pre-push` | Typecheck and tests before every push, on what is pushed |
| `.githooks/post-merge` | Reminds you of dossier and changelog after a merge |
| `docs/features/` | Feature dossiers: the ask, decisions, how to test, bugfix history |
| `.github/PULL_REQUEST_TEMPLATE.md` | PR template: why / what / how tested / risks |
| `.github/workflows/ci.yml` | Setup check, the same checks as the hooks (`.slickrails/config.sh`), plus lint and build where the stack has them; put together from the kit's pieces, one file for one stack or several |
| `.github/workflows/smoke.yml` | Playwright browser smoke tests (when Playwright is there) |
| `.github/workflows/security.yml` | gitleaks (the CLI, over every commit of the PR, no licence needed) and the stack's audit (npm, pnpm, pip, Go, Rust, Ruby); PHP repos get `security-php.yml` with `composer audit` |
| `.github/workflows/pr-size.yml` | PR size guard: more than about 800 lines since the merge base blocks (label `size-ok` as the exception) |
| `.github/CODEOWNERS` | Template for sensitive paths, all commented out; takes effect with `CODEOWNER_REVIEWS=1 slickrails protect` |
| `.github/dependabot.yml` | Weekly dependency updates (only for the ecosystems the repo has) |
| `.github/workflows/claude-review.yml` | Optional (`slickrails github-review`): the same AI review server-side on every PR |
| `CLAUDE.md` + `AGENTS.md` (block) | Binding rules for every AI session in the repo |

### Claude Code and Codex CLI, equally strong

<p align="center">
  <img src="assets/motion/out/agent-cant-finish-red.gif" alt="Claude Code and Codex CLI side by side: both say they are done, the Stop hook blocks because tests are red, both fix it and the session may end." width="100%">
</p>

`slickrails init` wires the same Stop gate and Bash guard into both
agents (`--agent claude|codex|both`, default both):
`.claude/settings.json` and `.codex/hooks.json` call the same scripts.

- **Stop gate.** The session cannot end while your checks are red. It
  also looks at committed-but-unpushed work, runs under its own
  deadline, treats a crash as red, and lets a session go after three
  blocks at an unchanged state, loudly. A state it saw green is not
  checked again, by the gate or by `pre-push`.
- **Bash guard.** In a fresh clone it switches the git hooks on (git
  never clones that setting). Blocks `--no-verify`, `git commit -n`,
  `SLICKRAILS_SKIP=` and switching hooks off via `core.hooksPath` in an
  agent's shell commands, and writes to the guardrail files themselves
  (hook scripts, `config.sh`, `.githooks/`, agent hook settings), also
  through Claude Code's edit tools and through git itself (`--output`, a
  checkout or restore from another revision). One plain form for
  reviewing a foreign PR passes: `git -c core.hooksPath=/dev/null` with
  fetch, checkout and other read-only subcommands, plain words and
  `https://` URLs only (read-only subcommands also take one `-C <plain path>`) (see `SECURITY.md`). It stops commands that destroy work
  or data: `git reset --hard`, `git clean -f`, `git push --force`, a
  forced push onto main, discarding every change, `rm -r` on `/ ~ . .git`,
  database resets and `DROP`/`TRUNCATE`. The way out belongs to the
  human: `SLICKRAILS_ALLOW_BYPASS=1` / `SLICKRAILS_ALLOW_DESTRUCTIVE=1`
  in the hook environment, or running the command yourself (`! <command>`).
- **Package check.** Before an agent installs a package by name (npm,
  pnpm, yarn, bun, pip, uv, poetry, composer), the guard asks the registry: a
  package younger than 30 days with little use is blocked (a made-up
  name that someone registered is how slopsquatting gets in); a name
  that is not there at all is pointed out. Workspace packages are left
  alone. A private registry or mirror is recognised by its host when it
  is set in the `.npmrc` of the folder or the home folder, or in
  `~/.config/pip/pip.conf`, `~/.pip/pip.conf` or `/etc/pip.conf`, so
  package names meant for it are not sent to the public registry from
  there. Settings files in other places (among them pip's own folder on
  macOS and a virtual environment's) and other ways of setting a
  registry are not fully honoured yet, so a private package name can
  still reach the public registry there. It fails open without network, and
  `SLICKRAILS_ALLOW_NEW_DEPS=1` is the human's way out.

Optional: `slickrails init --with-architecture` also copies a module-map template to `ARCHITECTURE.md`
(a few deep modules, their interfaces and allowed dependencies; never overwrites an existing file). Without the flag, init only recommends it.

Optional boundary check: set `CHECK_ARCH` in `.slickrails/config.sh` and pre-push and CI enforce your module map.
`slickrails status` suggests a tool for your stack (dependency-cruiser, deptrac or Pest `arch()`, import-linter) and never
installs one. For old code, keep a baseline so only new violations fail (`--ignore-known`, deptrac's baseline,
import-linter's `ignore_imports`); a missing tool blocks the push with the install command. Details:
[`docs/features/boundary-check.md`](docs/features/boundary-check.md).

<p align="center">
  <img src="assets/motion/out/bypass-blocked.gif" alt="An agent's git commit --no-verify is blocked by the Bash guard." width="70%">
</p>

Both were measured against the real CLIs (Claude Code 2.1.x, Codex CLI
0.163.0-alpha): a hook that times out or crashes fails *open* in both,
which is why the gate keeps its own shorter deadline. Details and the
open parts: [docs/guides/agent-parity.md](docs/guides/agent-parity.md).

### Optional: a local gate before origin

```sh
slickrails gate init          # adds a `gate` remote in front of origin
git push gate my-branch       # checked in a disposable worktree, forwarded only on green
```

<p align="center">
  <img src="assets/motion/out/local-gate.gif" alt="A red commit is rejected at the local gate and never reaches origin; a green commit passes through to origin." width="100%">
</p>

The *pushed commit* is checked with your own `.slickrails/config.sh`
(setup, typecheck, tests, boundary check if set, optional AI review), not your working copy.
A red push never reaches the real remote. The idea comes from
[no-mistakes](https://github.com/kunchenguid/no-mistakes), without the
daemon, TUI or agent pipeline. Only pushes made through `gate` are
gated. Details and limits: [docs/features/local-gate.md](docs/features/local-gate.md).

<p align="center">
  <img src="assets/motion/out/secret-blocked.gif" alt="A commit with a secret in the diff is blocked by the pre-commit hook; after the line is removed the commit goes through." width="49%">
  <img src="assets/motion/out/red-push-blocked.gif" alt="A push with failing tests is blocked by the pre-push hook; after the fix the push goes out." width="49%">
</p>

Built a feature without a dossier? `slickrails dossier` drafts one from
the diff. The original ask stays a `[FILL IN]`: it never invents what
it can't know. The PR checks are also available as reusable actions,
`l0kl97/slickrails/actions/pr-size@main` and
`l0kl97/slickrails/actions/claude-review@main`.

The full standard lives in [SLICKRAILS.md](SLICKRAILS.md): 12 rules,
the layer model, and a mapping of the ten classic AI-code pitfalls to
the mechanism that catches each one.

## The part nothing else does: context that survives

Every feature gets a dossier (`docs/features/<slug>.md`) that the AI
session itself writes and maintains: the original ask in plain language,
the decisions made, where the code lives, how to test it, and a bugfix
history. The human builder doesn't need to know how to document.
The rules block that `install.sh` adds to `CLAUDE.md` and `AGENTS.md`
makes it the agent's job, and the commit-msg hook makes thin commit
messages physically impossible for large diffs.

## See it while you work

The `slickrails-status` mod puts one line into Claude Code's status line,
refreshed after every turn, and `/slickrails` prints the whole picture:

```
slickrails ✓ guard · review claude · checks ✓ · 6 rules open
```

```
/plugin marketplace add l0kl97/slickrails
/plugin install slickrails-status@slickrails
```

`slickrails init --status-mod` offers it to everyone who opens the repo
(Claude Code asks each person once). The facts come from
`slickrails status --porcelain`; outside a slickrails repo the line stays
empty.

## Reviews that adapt

Every AI review (the pre-push review with your own `claude` or `codex`,
the opt-in PR workflow, local `/code-review` sessions) honors two files in your repo:
`.slickrails/rules.md` for project rules, and
`.slickrails/review-learnings.md` for accumulated team preferences.
Waive a finding type once and it stays waived; tighten one and it
always fires. `REVIEW_PROFILE` in `config.sh` sets the strictness:
`quiet`, `chill` (default), or `assertive`. Adaptive review, without a
SaaS reading your code.

The local review keeps itself honest and short: it reviews what the
push adds (after a rebase, against the default branch), leaves
lockfiles and minified files out, starts with the findings of its last
round on that branch, and reports at most six. A change that takes
access away from existing users (a stricter role, policy or guard) is a
finding unless it says how they keep it (migration, seed, role
assignment, flag) or that the exclusion is intended. A diff too large to
read in one go (`REVIEW_MAX_KB`) is cut at a file boundary, and a pass
for the part is reported as "not reviewed", never as green.

## Upgrade

```sh
slickrails upgrade        # the kit: git pull in ~/.slickrails
cd your-project
slickrails init           # the repo: brings in the new kit files
```

`slickrails upgrade` needs the kit as a git clone, which the curl line
sets up. Otherwise it says so; then move `~/.slickrails` away (or set
`SLICKRAILS_HOME`) and run the curl line again: it stops when that
folder exists and is not a clone. The
[CHANGELOG](CHANGELOG.md) lists what changed and where you have to act.

`init` in a repo that has slickrails is an update.
`.slickrails/manifest` records what the last install placed. A file
nobody edited is replaced. An edited file is kept, and the new version
lands next to it as `<file>.slickrails-new`. `init` ends with a
summary: replaced, kept, open `.slickrails-new`, and a commit command
that passes the commit-msg hook.

For each open `.slickrails-new`, decide:

- look: `diff F F.slickrails-new`
- take the new version: `mv F.slickrails-new F`
- keep yours: `rm F.slickrails-new`

`init` adds `*.slickrails-new` to `.gitignore`, so `git add -A` leaves
them out. Until you have decided, `slickrails doctor` lists the open
ones and `slickrails status` counts them.

**Installed before 1.6.0?** Those installs have no manifest. `init`
then compares each file with the unedited templates of every release
(1.4.0, 1.5.0, 1.6.0). A file that matches one is replaced. Any other
file is kept as "origin unknown", with a `.slickrails-new` next to it.
After this update the repo has a manifest, and the next update goes by
it.

## Existing repos

`init` is made for repos that already have hooks, CI and config. It
never overwrites a file. What happens with what you have:

- **Husky.** Husky owns `core.hooksPath`, and `init` does not switch
  it. It ends with a block that says the slickrails git hooks are NOT
  active, and prints one line that adds the four slickrails hooks to
  Husky's folder, next to your own. The line is safe to run twice. It
  finds Husky 5 to 9, also in a subfolder. Run `slickrails init` or
  `slickrails doctor` again to see that all four are chained.
- **Another manager in `core.hooksPath`.** `init` names the hooks to
  call from it (`sh .githooks/pre-commit "$@"`, the same for
  commit-msg, pre-push and post-merge). Or switch with
  `git config core.hooksPath .githooks`; the other manager's hooks then
  stop running.
- **lefthook, pre-commit and other hooks in `.git/hooks`.** These
  tools write to `.git/hooks` by default and leave `core.hooksPath`
  empty. When `init` finds executable hooks there (not `*.sample`), it
  leaves `core.hooksPath` alone and names the line to call
  `.githooks/<hook>` from each of them, as for Husky. The agents' guard
  does not switch the hooks on there either. `slickrails doctor` reads
  that folder too: all four chained is ok, a missing one is named.
- **Your own CI.** `init` adds its workflows to `.github/workflows/`.
  An existing file with the same name stays; the kit's version lands
  next to it as `.slickrails-new`. Your own `ci.yml` does not run the
  kit's setup check or the checks from `.slickrails/config.sh` unless
  you add them; the `.slickrails-new` shows the steps.
  `slickrails protect` requires the kit's job names (`ci`, `gitleaks`,
  `audit`, `size`, `smoke` with its workflow, `composer-audit` with
  `security-php.yml`). If your jobs have
  other names, name them: `REQUIRED_CHECKS="build; gitleaks" slickrails protect`.
- **Branch protection you already have.** `slickrails protect` reads it
  first. If the run would lower it (fewer approvals, code-owner reviews,
  push restrictions, a required check and the like), it stops, lists
  what would go and sends nothing. `REPLACE=1` replaces it on purpose.
- **Monorepos.** Run `init` in the repo root. In a subfolder without
  its own `.git`, it starts a new, nested git repo there. `init` finds
  every stack in the root and one folder down (Python plus a frontend
  in `web/`, code under `api/`) and writes each one's checks into
  `.slickrails/config.sh`, a folder's as `(cd web && …)`. A
  `package.json` without a test or typecheck script next to another
  stack does not count. A stack added later: `slickrails status` names
  it, the next `slickrails init` adds its checks behind yours. Deeper workspaces: point `CHECK_TEST` at the
  workspace runner (`pnpm -r test`, `turbo run test`,
  `cargo test --workspace`). With several stacks, init puts one
  `ci.yml` together that sets each stack up in its folder and runs the
  checks once. Not yet: a single stack that lives only in a folder gets
  no `ci.yml` (PHP excepted), just a warning; Dependabot looks only at
  the root (Composer: the PHP folder); and there is no per-package CI
  with path filters.

Rolling it out in a team: [docs/guides/adopt-in-a-team.md](docs/guides/adopt-in-a-team.md).

## slickrails + slickfab

slickrails are the brakes: hooks, CI and reviews that stop a change
that is red or unsafe. [slickfab](https://github.com/l0kl97/slickfab)
is the accelerator: a step-by-step process for coding agents on top of
these checks (spec, tickets, TDD, review). slickfab takes the check
commands from `.slickrails/config.sh`, so both run the same checks.
`init` names slickfab as its last, optional step. What tools like
slickfab can rely on is in [docs/guides/for-tools.md](docs/guides/for-tools.md).

## Measured, not claimed

`tests/benchmark/` seeds known faults into a throwaway repo and checks
whether the kit stops them, next to clean controls that must pass.

| Layer | Result |
|---|---|
| L1 deterministic (hooks, installer, Stop gate, review wrapper) | 11 of 12 seeded faults caught, 0 of 10 clean controls flagged. The miss is a generic API key under the regex fallback; with `gitleaks` installed it is caught |
| L2 real AI review (`BENCH_AI=1`, claude-sonnet-5-5) | 12 of 12 faults, 0 of 6 controls flagged. This layer is at its ceiling and cannot show quality changes yet |
| L3 Codex as reviewer | not run: no Codex review backend exists, the harness reports BLOCKED |

The test suite (`sh tests/run.sh`) runs in CI on every change.
The benchmark is a yardstick for the kit, not a guarantee for your code.
See [docs/features/seeded-bug-benchmark.md](docs/features/seeded-bug-benchmark.md).

## Honest limits

- **Hooks are hints, CI and branch protection are the boundary.** An
  agent that is blocked can edit a hook script (we watched Codex do it).
  The Bash guard stops the common bypasses, not a determined one.
  slickrails is a help, not a sandbox: the guard and the checks catch the
  usual mistakes of an agent at work, known limits remain, and the
  dossiers name them. The package check protects agents from installing
  invented package names, nothing more.
- **A pushed commit brings its own `config.sh`**, like in CI; a commit
  that weakens its checks is judged by the weakened checks.
- **The full suite runs green in GitHub CI on Linux (Ubuntu, git 2.55,
  mawk), macOS and Windows (Git Bash, GNU awk)**, and all three block a
  merge when red. On Git Bash, stopping a hung check takes about a
  second (its `ps` is slow); the Stop gate's default deadline leaves 30 s.
- **Run on a real host once:** `slickrails protect` and the security
  workflow, on the kit's own repo. **Not yet:** the setup actions and
  audit steps of the stack templates (the kit has no such project), the
  interactive Codex trust flow, the local gate against a real GitHub or
  SSH remote.
- Tracked openly in [SLICKRAILS-STATUS.md](SLICKRAILS-STATUS.md).

## How it compares

| | slickrails | husky / pre-commit | no-mistakes | git-lrc | CodeRabbit |
|---|---|---|---|---|---|
| Git hooks | ✓ | ✓ | – | ✓ | – |
| CI / branch protection setup | ✓ | – | – | – | – |
| AI review on PRs | ✓ | – | ✓ | ✓ | ✓ |
| Adaptive learnings / review profiles | ✓ | – | – | ✓ | ✓ |
| AI-session enforcement (Stop hook) | ✓ | – | – | – | – |
| Context docs for AI-built features | ✓ | – | – | – | – |
| Runs without daemon/cloud/account | ✓ | ✓ | – (daemon) | – (cloud) | – (SaaS) |
| Cost | free | free | your API keys | freemium | paid |

## Design principles

1. **Deterministic where possible, AI where necessary.** Mechanical
   checks are hooks; they can't be persuaded. Judgment is done by fresh
   AI instances with no author bias.
2. **Every guardrail has a loud escape hatch, and it belongs to the
   human.** `SLICKRAILS_SKIP=1`, `--no-verify`, the `size-ok` label are
   allowed for you, with the reason on the record. An agent's shell
   commands that try them are blocked by the Bash guard.
3. **Never overwrite, never phone home.** The installer respects
   existing files; nothing leaves your machine.
4. **Gaps are visible.** `.slickrails/STATUS.md` tracks which rules are
   live in each repo. An honest TODO beats silent non-compliance.

## Requirements

macOS, Linux or Windows with Git Bash (Git for Windows), and `git`. Optional but recommended: `gitleaks` for real secrets
scanning (a pattern-based fallback runs without it), `gh` for branch
protection, Node 18+ for Node projects, and the `claude` or `codex` CLI
for the local AI review before every push (the installer turns it on with
whichever it finds; `--review off` to skip, `REVIEW_CLI` in `config.sh` to
pick) and `claude` for `slickrails dossier`. The optional PR review on
GitHub (`slickrails github-review`) needs the [Claude GitHub App](https://github.com/apps/claude) on the repo
and one repo secret: `CLAUDE_CODE_OAUTH_TOKEN` (your Claude subscription;
create it with `claude setup-token`) or `ANTHROPIC_API_KEY`.
`/install-github-app` in Claude Code sets up both; it also opens a pull
request with its own review workflow, which you do not need next to
slickrails'. Without the app the review job fails, it never passes silently. The local AI
review (`claude -p` or `codex exec`) needs neither: it uses your CLI login. Whether your
plan's terms allow automated use of a subscription token in CI is yours
to check (the Action's docs list it; the consumer terms limit automated
use); an API key is the unambiguous choice. The opt-in
`security-review-ai.yml` still needs an API key. A secret shared by
several repos should be an API key: a subscription token belongs to
the person who created it.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Run `sh tests/run.sh` before
opening a PR; this repo dogfoods its own hooks. CI runs it on Linux,
macOS and Windows (there in ten parts, each on its own runner,
[docs/features/windows-ci-speed.md](docs/features/windows-ci-speed.md)).
Stack adapters (Elixir,
Deno, ...) and agent integrations are the most wanted
contributions. [ROADMAP.md](ROADMAP.md) has the plan.

## License

[MIT](LICENSE)
