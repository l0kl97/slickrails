#!/bin/sh
# slickrails setup check — runs in CI (a step of the `ci` job) and fails when the repo's guardrail setup is missing
# or empty: the git hooks, a config.sh that checks something, the agents' session hooks. A broken setup is otherwise
# silent: every hook "passes" because nothing is there to run.
#
# What it cannot see: whether a developer's clone has the hooks switched on (core.hooksPath is local git config and
# is never cloned) — `slickrails doctor` checks that on the machine.
# Way out (loud, deliberate): the repository variable SLICKRAILS_SETUP_CHECK=warn reports without failing, =off skips.

cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" || exit 1

MODE="$(printf '%s' "${SLICKRAILS_SETUP_CHECK:-block}" | tr '[:upper:]' '[:lower:]')"
case "$MODE" in
  off) echo "slickrails setup check: skipped (SLICKRAILS_SETUP_CHECK=off)"; exit 0;;
  warn|block) ;;
  *) echo "slickrails setup check: SLICKRAILS_SETUP_CHECK='$MODE' is not understood (block | warn | off) — checking with block" >&2; MODE=block;;
esac

PROBLEMS=0
problem() { echo "  PROBLEM  $*"; PROBLEMS=$((PROBLEMS + 1)); }
okay()    { echo "  ok       $*"; }

echo "slickrails setup check:"
for H in pre-commit pre-push commit-msg; do
  if [ ! -s ".githooks/$H" ]; then problem ".githooks/$H is missing or empty — run 'slickrails init'"
  # git skips a hook without the executable bit, silently (the bit comes from the index: git update-index --chmod=+x)
  elif [ ! -x ".githooks/$H" ]; then problem ".githooks/$H is not executable — git skips it: git update-index --chmod=+x .githooks/$H"
  else okay ".githooks/$H"; fi
done

# config.sh is read as text, never run: a check counts when its value is not empty. sh -n only parses it: a syntax
# error the hooks would stop at is no setup either.
CFG=".slickrails/config.sh"
if [ ! -f "$CFG" ]; then
  problem "$CFG is missing — run 'slickrails init'"
elif ! sh -n "$CFG" 2>/dev/null; then
  problem "$CFG has a shell syntax error — the hooks cannot read it (see: sh -n $CFG)"
elif grep -Eq '^[[:space:]]*(CHECK_TYPECHECK|CHECK_TEST|CHECK_SESSION)=("[^"]+"|'"'"'[^'"'"']+'"'"'|[^"'"'"'[:space:]#][^[:space:]#]*)' "$CFG"; then
  okay "$CFG defines checks"
else
  problem "$CFG checks nothing (CHECK_TYPECHECK, CHECK_TEST and CHECK_SESSION are empty) — every hook would pass"
fi

# valid_json <file>: true when a strict JSON parser at hand (node, python3, jq) reads it; without one it is not judged.
# It runs in the checkout: python3 -I (isolated) imports no json.py from there. NaN and Infinity are no JSON, but
# python3 and jq read them as numbers: python3 is told to refuse them, and jq (last, one document, not two) rejects
# any number that is NaN or infinite, which also refuses a literal too big for a double, such as 1e999.
valid_json() {
  if command -v node >/dev/null 2>&1; then node -e 'JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))' "$1" >/dev/null 2>&1
  elif command -v python3 >/dev/null 2>&1; then
    python3 -I -c 'import json, sys
def no_constant(name): raise ValueError(name)
with open(sys.argv[1], encoding="utf-8") as f: json.load(f, parse_constant=no_constant)' "$1" >/dev/null 2>&1
  elif command -v jq >/dev/null 2>&1; then
    jq -e -s 'length == 1 and ([.. | numbers | select(isnan or isinfinite)] | length == 0)' "$1" >/dev/null 2>&1
  else return 0; fi
}

# the agents' session hooks: at least one agent must have the Stop gate and the Bash guard, in a file it can parse
# (an agent ignores settings that are no valid JSON, a merge conflict left in them, and runs none of their hooks)
AGENTS=""; NOT_JSON=""
for F in .claude/settings.json .codex/hooks.json; do
  [ -f "$F" ] && grep -q 'session-check\.sh' "$F" && grep -q 'bash-guard\.sh' "$F" || continue
  if valid_json "$F"; then AGENTS="$AGENTS $F"; else NOT_JSON="$NOT_JSON $F"; fi
done
if [ -n "$AGENTS" ]; then okay "agent session hooks in$AGENTS"
else problem "no agent session hooks (.claude/settings.json or .codex/hooks.json with session-check.sh and bash-guard.sh)${NOT_JSON:+ — no valid JSON:$NOT_JSON}"; fi
for S in session-check.sh bash-guard.sh; do
  [ -s ".slickrails/$S" ] || problem ".slickrails/$S is missing or empty"
done

if [ "$PROBLEMS" -eq 0 ]; then echo "slickrails setup check: ok"; exit 0; fi
if [ "$MODE" = "warn" ]; then
  echo "slickrails setup check: $PROBLEMS problem(s), reported only (SLICKRAILS_SETUP_CHECK=warn)"; exit 0
fi
echo "slickrails setup check: $PROBLEMS problem(s) — the guardrails of this repo are not in place."
echo "Fix them with 'slickrails init' (it never overwrites), or set the repository variable SLICKRAILS_SETUP_CHECK=warn."
exit 1
