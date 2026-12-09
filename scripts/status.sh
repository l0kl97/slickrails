#!/bin/sh
# slickrails status — one screen on where a repo stands with the standard.
#   slickrails status            health (doctor's checks, summarised), checks, reviewer, rules, dossiers; offline
#   slickrails status --github   plus the last CI run of this branch and branch protection on main (needs gh)
# Read-only: config.sh is read as text, never run; doctor does the checking, this only sums it up.
# Exit: 0 = shown (even with problems; `slickrails doctor` is the one that fails), 1 = not a slickrails repo.

set -u

KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
GITHUB=0; PORCELAIN=0
case "${1:-}" in --github) GITHUB=1;; --porcelain) PORCELAIN=1;; esac

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [ -z "$ROOT" ] || [ ! -f "$ROOT/.slickrails/config.sh" ]; then
  [ "$PORCELAIN" = "1" ] && { echo "installed=0"; exit 0; }
  echo "slickrails status: not installed here (no .slickrails/config.sh) — run: slickrails init" >&2
  exit 1
fi
cd "$ROOT" || exit 1

row() { printf '  %-10s %s\n' "$1" "$2"; }
cfg() { sed -n "s/^[[:space:]]*$1=[\"']\{0,1\}\([^\"']*\)[\"']\{0,1\}[[:space:]]*\$/\1/p" .slickrails/config.sh | tail -n 1; }
SF=".slickrails/STATUS.md"; [ -f "$SF" ] || SF="SLICKRAILS-STATUS.md"
GATE_FILE="$(git rev-parse --git-dir)/slickrails-last-gate"   # written by the Stop gate; missing until it first ran
# "<mark>\t<rule>" per row of the status table (rule 10)
# the feature dossiers, one path per line (README and the template are not dossiers)
dossiers() { for D in docs/features/*.md; do case "$D" in *'*'*|*/README.md|*/_TEMPLATE.md) ;; *) printf '%s\n' "$D";; esac; done; }
rules() { [ -f "$SF" ] && awk -F'|' '$2 ~ /^ *[0-9]+ *$/ { gsub(/^ +| +$/, "", $3); gsub(/ /, "", $4); print $4 "\t" $3 }' "$SF"; }

# The stacks the adapters find now (both forms need them). say/warn are called by stacks/lib.sh; status shows its own
# rows instead
# shellcheck disable=SC2329
say() { :; }
# shellcheck disable=SC2329
warn() { :; }
STACKS_DIR="$KIT_DIR/stacks"; STACKS=""
. "$STACKS_DIR/lib.sh"
stacks_detect
for ST_E in $STACKS; do [ "${ST_E%%:*}" = node ] && node_prepare "$(stacks_dir "${ST_E#*:}")"; done

# --porcelain: key=value lines for the status mod — cheap facts only (no doctor run, no network), so it can run after
# every turn. hooks/guard say "wired", not "probed": `slickrails doctor` probes.
if [ "$PORCELAIN" = "1" ]; then
  HP="$(git config core.hooksPath 2>/dev/null || true)"
  HOOKS=0; { [ "$HP" = ".githooks" ] || { [ -n "$HP" ] && [ -d "$HP" ] && [ "$(cd "$HP" && pwd -P)" = "$(cd .githooks 2>/dev/null && pwd -P)" ]; }; } && HOOKS=1
  GUARD=0; [ -x .slickrails/bash-guard.sh ] && grep -qs 'bash-guard.sh' .claude/settings.json .codex/hooks.json && GUARD=1
  REVIEW=off; [ "$(cfg CHECK_PREPUSH_REVIEW)" = "1" ] && REVIEW="$(cfg REVIEW_CLI)" && REVIEW="${REVIEW:-auto}"
  GATE=none; GATE_AGE=""
  if [ -f "$GATE_FILE" ] && read -r G_RES G_AT < "$GATE_FILE"; then
    GATE="$G_RES"; GATE_AGE=$(( $(date +%s) - ${G_AT:-0} ))
  fi
  R="$(rules)"; R_TOTAL="$(printf '%s\n' "$R" | grep -c . || true)"; R_DONE="$(printf '%s\n' "$R" | grep -c '^☑' || true)"
  N_DOSS="$(dossiers | grep -c . || true)"
  printf 'installed=1\nhooks=%s\nguard=%s\nreview=%s\ngate=%s\ngate_age=%s\nrules_done=%s\nrules_total=%s\nrules_open=%s\ndossiers=%s\n' \
    "$HOOKS" "$GUARD" "$REVIEW" "$GATE" "$GATE_AGE" "$R_DONE" "$R_TOTAL" "$((R_TOTAL - R_DONE))" "$N_DOSS"
  # the self-check: how many lines are not ok, and which ("<stack>:<folder>:<kind>:<broken|unset|missing>")
  stacks_selfcheck "$STACKS"
  printf 'selfcheck_gaps=%s\nselfcheck_open=%s\n' "$SELFCHECK_GAPS" "$SELFCHECK_OPEN"
  exit 0
fi

# symbolic-ref first: on a branch without a commit, rev-parse prints "HEAD" and fails (the header got two lines)
BRANCH="$(git symbolic-ref --short -q HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null || true)"; [ -n "$BRANCH" ] || BRANCH='?'
echo "slickrails status — $(basename "$ROOT") ($BRANCH), kit $(cat "$KIT_DIR/VERSION" 2>/dev/null || echo '?')"
echo ""
# an install from another kit version: say how to update (the manifest's first line names the version)
INST_V="$(sed -n '1s/^# slickrails \([^ ]*\) .*/\1/p' .slickrails/manifest 2>/dev/null)"
[ -n "$INST_V" ] && [ "$INST_V" != "$(cat "$KIT_DIR/VERSION" 2>/dev/null)" ] \
  && row "Kit" "installed with $INST_V — update: slickrails init (files nobody edited are replaced)"
# kit updates that wait next to an edited file: that file is still on an older kit version
N_NEW="$(find . -name '*.slickrails-new' -not -path './.git/*' -not -path '*/node_modules/*' | grep -c . || true)"
[ "$N_NEW" -gt 0 ] && row "Updates" "$N_NEW open .slickrails-new — diff each against your file, then take it (mv) or delete it (list: slickrails doctor)"

# Health: doctor's verdict, counted; problems are named
DOC="$(sh "$KIT_DIR/install.sh" doctor 2>&1 || true)"
N_OK="$(printf '%s\n' "$DOC" | grep -c '^slickrails:   ok ' || true)"
N_PROB="$(printf '%s\n' "$DOC" | grep -c '^slickrails:   PROBLEM ' || true)"
N_WARN="$(printf '%s\n' "$DOC" | grep -c '^slickrails:   WARN ' || true)"
P_WORD="problems"; [ "$N_PROB" = "1" ] && P_WORD="problem"
row "Health" "$N_OK ok, $N_PROB $P_WORD, $N_WARN warnings   (details: slickrails doctor)"
printf '%s\n' "$DOC" | sed -n 's/^slickrails:   PROBLEM  /             ✗ /p'

# What the hooks check, and who reviews
T="$(cfg CHECK_TYPECHECK)"; S="$(cfg CHECK_TEST)"
row "Checks" "typecheck: ${T:-—} · tests: ${S:-—}"
# Stacks: what the adapters find now, and one that came after the last init (its checks are not in config.sh yet)
ST_HAD="$(stacks_recorded)"; ST_NEW=""; [ "$ST_HAD" = "?" ] || ST_NEW="$(stacks_new "$STACKS" "$ST_HAD")"
row "Stacks" "$(stacks_label "$STACKS")"
[ "$ST_HAD" = "?" ] && row "" "recorded stacks: unknown (an older install) — slickrails init records them, it adds no check"
# a new stack whose CHECK_* line is in the team's own form cannot be added by init (stacks_add): say so
for ST_E in $ST_NEW; do
  stacks_commands "$ST_E"; ST_BAD=""
  [ -z "$STACKS_TYPECHECK" ] || stacks_appendable CHECK_TYPECHECK || ST_BAD="CHECK_TYPECHECK"
  [ -z "$STACKS_TEST" ] || stacks_appendable CHECK_TEST || ST_BAD="${ST_BAD:+$ST_BAD, }CHECK_TEST"
  [ -z "$STACKS_STAGED" ] || stacks_appendable CHECK_LINT_STAGED || ST_BAD="${ST_BAD:+$ST_BAD, }CHECK_LINT_STAGED"
  if [ -n "$ST_BAD" ]; then
    row "" "new since the last init: $(stacks_label "$ST_E") — its checks are not in config.sh; add by hand ($ST_BAD in your own form)"
  else
    row "" "new since the last init: $(stacks_label "$ST_E") — its checks are not in config.sh yet; slickrails init adds them (your values stay)"
  fi
done
# a stack init knew that has a command now while its CHECK_* is empty (named, not added)
[ "$ST_HAD" = "?" ] || stacks_late "$STACKS" "$ST_HAD" | while IFS= read -r ST_L; do row "" "$ST_L"; done
# Self-check: can an agent test, typecheck and start each stack here (stacks_selfcheck in stacks/lib.sh)
stacks_selfcheck "$STACKS"
printf '%s' "$SELFCHECK_TEXT" | awk 'NR == 1 { printf "  %-10s %s\n", "Self-check", $0; next } { printf "             %s\n", $0 }'
if [ "$(cfg CHECK_PREPUSH_REVIEW)" = "1" ]; then
  row "Review" "local, before every push: $(cfg REVIEW_CLI | sed 's/^$/auto/') (profile: $(cfg REVIEW_PROFILE | sed 's/^$/chill/'))"
else
  row "Review" "local review off (CHECK_PREPUSH_REVIEW=\"1\" turns it on; claude or codex, no API key)"
fi
if [ -f .github/workflows/claude-review.yml ]; then row "" "PR review on GitHub: on (needs the Claude GitHub App and a secret)"
else row "" "PR review on GitHub: off (server-side, optional: slickrails github-review)"; fi
if [ -f "$GATE_FILE" ] && read -r G_RES G_AT < "$GATE_FILE"; then
  G_MIN=$(( ($(date +%s) - ${G_AT:-0}) / 60 ))
  row "Gate" "last session checks: $G_RES, $G_MIN min ago (the Stop gate of Claude Code / Codex)"
fi

# Rules: the table in the status file (rule 10)
if [ -f "$SF" ]; then
  RULES="$(rules)"
  TOTAL="$(printf '%s\n' "$RULES" | grep -c . || true)"
  DONE="$(printf '%s\n' "$RULES" | grep -c '^☑' || true)"
  row "Rules" "$DONE of $TOTAL in place   ($SF)"
  printf '%s\n' "$RULES" | grep -v '^☑' | cut -f2 | sed 's/^/             ☐ /'
else
  row "Rules" "no status file (.slickrails/STATUS.md) — re-run: slickrails init"
fi

# Module map: a recommendation, never a problem
if [ -f ARCHITECTURE.md ]; then row "Module map" "present (ARCHITECTURE.md)"
else row "Module map" "missing (recommendation: slickrails init --with-architecture)"; fi

# Boundary check (CHECK_ARCH): on/off; when off, one suggestion line per stack that has a fitting tool (never installed)
A="$(cfg CHECK_ARCH)"
if [ -n "$A" ]; then row "Boundary check" "on: $A"
else
  row "Boundary check" "off (CHECK_ARCH is empty)"
  stacks_arch_hint "$STACKS" | while IFS= read -r AH_L; do row "" "suggestion — $AH_L"; done
fi

# Dossiers: the context that survives the chat
DOSS="$(dossiers)"
N_DOSS="$(printf '%s\n' "$DOSS" | grep -c . || true)"
D_LIST="$(printf '%s\n' "$DOSS" | sed 's|.*/||; s|\.md$||' | head -n 6 | tr '\n' ' ')"; [ "$N_DOSS" -gt 6 ] && D_LIST="${D_LIST}…"
row "Dossiers" "$N_DOSS in docs/features/$( [ "$N_DOSS" -gt 0 ] && printf ': %s' "$D_LIST")"

# GitHub, on request: last CI run of this branch, protection on main (each gh call bounded to 15 s)
if [ "$GITHUB" = "1" ]; then
  if ! command -v gh >/dev/null 2>&1; then
    row "GitHub" "gh not found (brew install gh && gh auth login)"
  else
    bounded() { # bounded <out-file> <cmd...>: run with a deadline; exit 124 when it did not finish
      OUTF="$1"; shift; ( "$@" > "$OUTF" 2>/dev/null ) & BP=$!; W=0
      while kill -0 "$BP" 2>/dev/null; do [ "$W" -ge 75 ] && { kill "$BP" 2>/dev/null; return 124; }; sleep 0.2; W=$((W + 1)); done
      wait "$BP"
    }
    TMPF="$(mktemp "${TMPDIR:-/tmp}/slickrails-status.XXXXXX")"; trap 'rm -f "$TMPF"' EXIT
    if bounded "$TMPF" gh run list --branch "$BRANCH" --limit 1 --json workflowName,status,conclusion \
         --jq '.[0] // empty | "\(.workflowName): \(.status) \(.conclusion // "")"'; then
      LAST="$(cat "$TMPF")"; row "GitHub" "last CI on $BRANCH — ${LAST:-no run yet}"
    else
      row "GitHub" "last CI on $BRANCH — could not ask GitHub (gh auth status?)"
    fi
    if bounded "$TMPF" gh api "repos/{owner}/{repo}/branches/main/protection"; then row "" "main is protected"
    else row "" "main protection: none, or not visible to you (slickrails protect)"; fi
  fi
fi
exit 0
