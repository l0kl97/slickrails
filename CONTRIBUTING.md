# Contributing to slickrails

Thanks for wanting to make AI-built codebases safer. A few ground rules keep
this repo easy to maintain:

## Language

**English is the source of truth.** Every user-facing text lives in English
first. German translations are a courtesy and live next to the originals
(`README.de.md`, `SLICKRAILS.de.md`, `templates/de/`). If you change an
English file that has a German sibling, update the sibling too — or say so in
the PR so a maintainer can.

## Before you open a PR

1. Run the test suite: `sh tests/run.sh` — it must be green. (`SLICKRAILS_TESTS=fast` runs a quicker part;
   meant for the session check, pre-push and CI always run everything.)
2. This repo dogfoods itself: the slickrails hooks are active here. Your
   commit will be checked for secrets, and larger commits need a body
   explaining *why* and *what*.
3. Keep PRs small (rule 12 applies to us too: < ~800 changed lines).
4. Shell code is POSIX `sh` — no bashisms. `shellcheck` runs in CI.
5. The suite needs the release tags (`git fetch --tags`): it installs old
   releases and checks `templates/release-hashes`. After tagging a release,
   regenerate that file (`sh scripts/release-hashes.sh > templates/release-hashes`)
   so upgrades from that release replace its unedited files.
6. Other tools rely on parts of slickrails (`.slickrails/config.sh`, `.githooks/`,
   review learnings): [docs/guides/for-tools.md](docs/guides/for-tools.md). A change
   to anything listed there as stable needs a major version and a CHANGELOG entry
   under "Contract".
7. Changed a template or `install.sh`? Rebuild the examples with
   `sh scripts/build-examples.sh` and commit the result; the test suite fails
   until the examples match the kit.

## Dogfood copies: only humans, after reading the diff

The kit's own guardrails (`.githooks/`, `.slickrails/`, `.claude/`, `.codex/`) are copies of `templates/`. Agents
may not write them, and there is deliberately no script that does it for them. When a template changes, the
`dogfood` test is red until a maintainer reads `git diff templates/` and types the matching lines:

```sh
cp templates/hooks/pre-commit .githooks/pre-commit
cp templates/hooks/pre-push .githooks/pre-push
cp templates/hooks/commit-msg .githooks/commit-msg
cp templates/hooks/post-merge .githooks/post-merge
cp templates/session-check.sh .slickrails/session-check.sh
cp templates/ai-review.sh .slickrails/ai-review.sh
cp templates/bash-guard.sh .slickrails/bash-guard.sh
cp templates/dep-check.sh .slickrails/dep-check.sh
cp templates/env.sh .slickrails/env.sh
cp templates/claude-settings.json .claude/settings.json
cp templates/codex-hooks.json .codex/hooks.json
```

The pairs are `DOG_PAIRS` in `tests/run.sh`; keep this list in step with it.

## What makes a good contribution

- New stack adapters (Go, Rust, Ruby, PHP, JVM) for `install.sh` + a CI template
- New agent integrations (the session-rules block should work everywhere)
- Test scenarios for edge cases the suite doesn't cover yet
- Translations (the `templates/de/` structure generalizes to any language)

## What we will say no to

- Anything that adds a daemon, a required cloud service, or telemetry.
  slickrails stays local, inspectable shell + YAML.
- Checks that cannot be overridden. Every guardrail keeps a loud,
  deliberate escape hatch.
