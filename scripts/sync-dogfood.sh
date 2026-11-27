#!/bin/sh
# slickrails: bring the kit's own guardrail copies level with templates/ (what the 'dogfood' test compares).
#
# Only a human runs this. The copies under .githooks/, .slickrails/, .claude/ and .codex/ are the guardrails of this
# very repo; the Bash guard keeps agents from writing them, on purpose. An agent changes templates/ and asks; the
# human reads the diff and runs:  sh scripts/sync-dogfood.sh
# Afterwards `git diff` shows exactly what changed in the copies.

set -eu
cd "$(dirname "$0")/.."

cp templates/hooks/pre-commit      .githooks/pre-commit
cp templates/hooks/pre-push        .githooks/pre-push
cp templates/hooks/commit-msg      .githooks/commit-msg
cp templates/hooks/post-merge      .githooks/post-merge
cp templates/session-check.sh      .slickrails/session-check.sh
cp templates/ai-review.sh          .slickrails/ai-review.sh
cp templates/bash-guard.sh         .slickrails/bash-guard.sh
cp templates/dep-check.sh          .slickrails/dep-check.sh
[ ! -f templates/env.sh ] || cp templates/env.sh .slickrails/env.sh   # comes with SLI-175
cp templates/claude-settings.json  .claude/settings.json
cp templates/codex-hooks.json      .codex/hooks.json
chmod +x .githooks/pre-commit .githooks/pre-push .githooks/commit-msg .githooks/post-merge \
         .slickrails/session-check.sh .slickrails/ai-review.sh .slickrails/bash-guard.sh .slickrails/dep-check.sh

echo "sync-dogfood: copies updated from templates/ — check with: git diff --stat"
