#!/bin/sh
# slickrails: bring the kit's own guardrail copies level with templates/ (what the 'dogfood' test compares).
#
# Only a human runs this. The copies under .githooks/, .slickrails/, .claude/ and .codex/ are the guardrails of this
# very repo; the Bash guard keeps agents from writing them, on purpose. An agent changes templates/ and asks; the
# human reads the diff and runs:  sh scripts/sync-dogfood.sh
# Afterwards `git diff` shows exactly what changed in the copies.
# `--list` prints the pairs (template:copy) and copies nothing; tests/run.sh checks they match the dogfood test's.

set -eu
cd "$(dirname "$0")/.."

PAIRS="hooks/pre-commit:.githooks/pre-commit hooks/pre-push:.githooks/pre-push hooks/commit-msg:.githooks/commit-msg
       hooks/post-merge:.githooks/post-merge session-check.sh:.slickrails/session-check.sh
       ai-review.sh:.slickrails/ai-review.sh bash-guard.sh:.slickrails/bash-guard.sh dep-check.sh:.slickrails/dep-check.sh
       claude-settings.json:.claude/settings.json codex-hooks.json:.codex/hooks.json"

case "${1:-}" in
  --list) printf '%s\n' $PAIRS; exit 0;;
  "") ;;
  *) echo "sync-dogfood: unknown argument '$1' (none copies, --list prints the pairs)" >&2; exit 2;;
esac

for PAIR in $PAIRS; do
  cp "templates/${PAIR%%:*}" "${PAIR#*:}"   # into the existing file: keeps its mode (the hooks stay executable)
done

echo "sync-dogfood: copies updated from templates/ — check with: git diff --stat"
