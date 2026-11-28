#!/bin/sh
# slickrails: bring the kit's own guardrail copies level with templates/ (what the 'dogfood' test compares).
#
# Only a human runs this. The copies under .githooks/, .slickrails/, .claude/ and .codex/ are the guardrails of this
# very repo; the Bash guard keeps agents from writing them, on purpose. An agent changes templates/ and asks; the
# human reads the diff and runs:  sh scripts/sync-dogfood.sh
# Afterwards `git diff` shows exactly what changed in the copies.

set -eu
cd "$(dirname "$0")/.."

cp templates/session-check.sh      .slickrails/session-check.sh
chmod +x .slickrails/session-check.sh

echo "sync-dogfood: copies updated from templates/ — check with: git diff --stat"
