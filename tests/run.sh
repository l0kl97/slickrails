#!/bin/sh
# slickrails test suite — exercises the installer and every hook end to end.
# Usage: sh tests/run.sh          (from the kit root or anywhere)
# Exit 0 = all green. POSIX sh, no dependencies beyond git + node (for node tests).
#
# Deliberate patterns of this suite, not of the kit's scripts (those stay fully checked in CI):
#   SC2016 stub scripts, JSON and hook commands are written as literal single-quoted text on purpose
#   SC2009 leftover-process checks grep `ps` for a tag unique to this run (the full command line is the point)
#   SC2181 `cmd; [ $? -eq 0 ] && ok || fail` is the suite's assertion idiom, like SC2015 in CI
#   SC2012 `ls` only lists a test repo's files inside a failure message, for the reader
# shellcheck disable=SC2016,SC2009,SC2181,SC2012

set -u

# Run from a git hook (pre-push), git exports GIT_DIR and friends; every `git init` / `git commit` below would then
# write into the kit's own repository instead of the temporary ones (this happened: core.bare=true, test branches,
# test identity and test pushes to the real remote). The suite never uses the caller's repository through them.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
      GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH

# Git Bash: `ln -s` makes a copy unless asked for a native symlink. Several tests build a tool box of symlinks (a PATH
# without jq, a symlinked settings file); on the GitHub runner native symlinks are allowed. No effect elsewhere.
MSYS="${MSYS:+$MSYS }winsymlinks:nativestrict"; export MSYS

# SLICKRAILS_TESTS_KIT_DIR is internal: a selection runs from a temp copy of this file, so it hands down the real kit
# directory (dirname of the copy would point into $TMPDIR). Not meant to be set by hand.
KIT_DIR="${SLICKRAILS_TESTS_KIT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"; unset SLICKRAILS_TESTS_KIT_DIR

# Test selection. SLICKRAILS_TESTS=all (default; pre-push and CI) runs everything. SLICKRAILS_TESTS=fast leaves out
# the sections below: the kit repo's Stop gate has 270 s and lint + the full suite outgrew it (measured in
# docs/features/session-stop-gate.md). Entries are parts of section header lines (`# ---- … ----`); an entry
# that matches no header stops the run, so a renamed section cannot slip back in or out unnoticed.
# SLICKRAILS_TESTS_PLAN=1 prints the headers of the sections a selection runs, without running them.
SLOW_SECTIONS='seeded-bug benchmark
package check:
installer honesty, round 3
local gate (
gate, round 2 ('
case "${SLICKRAILS_TESTS:-all}" in
  all|fast) ;;
  *) echo "tests/run.sh: unknown SLICKRAILS_TESTS=\"$SLICKRAILS_TESTS\" — use all (the default) or fast" >&2; exit 2 ;;
esac
# SLICKRAILS_TESTS_SHARD=k/n runs part k of n: biggest first, each section goes to the part with the least weight so
# far, so the parts together are the whole suite. Weight = measured Windows seconds from tests/section-weights (SLI-357:
# on Windows lines say little, the bash-guard tests start several processes per line); a section the table does not list
# counts by its lines, at the seconds per line the listed sections average. Windows CI runs ten parts, one job each
# (docs/features/windows-ci-speed.md). SLICKRAILS_TESTS_PLAN=time prints the estimated seconds of the part instead.
# A section that uses functions, variables or the test repo of the one above puts "(needs the section above)" in its
# header and goes into the same part; the closing "done" section (tally, exit code) is in every part.
# Read once and unset: the suite's own runs of this file (the selection tests) are never split.
SHARD="${SLICKRAILS_TESTS_SHARD:-}"; unset SLICKRAILS_TESTS_SHARD
SHARD_K=1; SHARD_N=1; SHARD_OK=1
case "$SHARD" in
  '') ;;
  *[!0-9/]*|*/*/*|/*|*/) SHARD_OK= ;;
  */*) SHARD_K="${SHARD%/*}"; SHARD_N="${SHARD#*/}"; [ "$SHARD_K" -ge 1 ] && [ "$SHARD_K" -le "$SHARD_N" ] || SHARD_OK= ;;
  *) SHARD_OK= ;;
esac
[ -n "$SHARD_OK" ] || { echo "tests/run.sh: SLICKRAILS_TESTS_SHARD=\"$SHARD\" is not a part k/n with 1 <= k <= n (e.g. 2/3)" >&2; exit 2; }
if [ "${SLICKRAILS_TESTS:-all}" = fast ] || [ -n "${SLICKRAILS_TESTS_PLAN:-}" ] || [ -n "$SHARD" ]; then
  SEL_FILE="$(mktemp "${TMPDIR:-/tmp}/slickrails-tests-sel.XXXXXX")" || exit 2
  WEIGHTS="$(grep -v '^#' "$KIT_DIR/tests/section-weights" 2>/dev/null | grep . | tr '\n' '|')"
  # one section = its header line up to the next header; the lines before the first header always stay
  if ! awk -v sel="${SLICKRAILS_TESTS:-all}" -v slow="$(printf '%s' "$SLOW_SECTIONS" | tr '\n' '|')" -v k="$SHARD_K" -v parts="$SHARD_N" \
      -v wt="$WEIGHTS" -v rep="$SEL_FILE.time" '
      BEGIN { n = split(slow, s, "|") }
      # first pass: the sections, their header and length in lines, and the blocks (a section and the ones after it that need it)
      NR == FNR { if (/^# ---/) { sec++; hdr[sec] = $0; if ($0 ~ /^# -+ done -+$/) blk[sec] = 0
                                          else blk[sec] = (index($0, "(needs the section above)") && nb) ? nb : ++nb }
                  if (sec) ln[sec] += 1; next }
      !placed { placed = 1
                # weights: a table entry must name exactly one section (an outdated one stops the run, like the slow list)
                nw = split(wt, wl, "|")
                for (i = 1; i <= nw; i++) { t = index(wl[i], "\t"); if (t < 2) continue
                  key = substr(wl[i], t + 1); hit = 0; hj = 0
                  for (j = 1; j <= sec; j++) if (index(hdr[j], key)) { hit++; hj = j }
                  if (hit != 1) { print "tests/run.sh: weight entry \"" key "\" matches " hit " section headers, needs exactly one (tests/section-weights)" > "/dev/stderr"; bad = 1; continue }
                  w[hj] = substr(wl[i], 1, t - 1) + 0; wsum += w[hj]; wlines += ln[hj] }
                perline = wlines ? wsum / wlines : 1
                for (j = 1; j <= sec; j++) if (blk[j]) { est[j] = (j in w) ? w[j] : ln[j] * perline; bsize[blk[j]] += est[j] }
                # biggest block first, each to the part with the least weight so far
                for (i = 1; i <= nb; i++) { b = 0; for (j = 1; j <= nb; j++) if (!part[j] && (!b || bsize[j] > bsize[b])) b = j
                                            best = 1; for (p = 2; p <= parts; p++) if (load[p] < load[best]) best = p
                                            part[b] = best; load[best] += bsize[b] } }
      /^# ---/ { sec2++; skip = (blk[sec2] && part[blk[sec2]] != k)
                 if (sel == "fast") for (i = 1; i <= n; i++) if (index($0, s[i])) { skip = 1; used[i] = 1 }
                 if (!skip) { printf "%d\t%s\n", est[sec2] + 0.5, $0 > rep; total += est[sec2] } }
      !skip { print }
      END { printf "part %d of %d: about %d s (%.1f min) of Windows time, by tests/section-weights and lines\n", k, parts, total + 0.5, total / 60 > rep
            if (sel == "fast") for (i = 1; i <= n; i++) if (!used[i]) { print "tests/run.sh: slow-list entry \"" s[i] "\" matches no section header" > "/dev/stderr"; bad = 1 }
            exit bad ? 2 : 0 }' "$0" "$0" > "$SEL_FILE"; then
    rm -f "$SEL_FILE" "$SEL_FILE.time"; exit 2
  fi
  if [ -n "${SLICKRAILS_TESTS_PLAN:-}" ]; then
    if [ "$SLICKRAILS_TESTS_PLAN" = time ]; then cat "$SEL_FILE.time"; else grep -- '^# ---' "$SEL_FILE"; fi
    rm -f "$SEL_FILE" "$SEL_FILE.time"; exit 0
  fi
  rm -f "$SEL_FILE.time"
  SLICKRAILS_TESTS=all SLICKRAILS_TESTS_KIT_DIR="$KIT_DIR" sh "$SEL_FILE"; SEL_RC=$?
  rm -f "$SEL_FILE"
  [ "${SLICKRAILS_TESTS:-all}" = fast ] && echo "slickrails tests: selection \"fast\" (left out: $(printf '%s' "$SLOW_SECTIONS" | tr '\n' ';')) — pre-push runs them all"
  [ -n "$SHARD" ] && echo "slickrails tests: part $SHARD of the suite"
  exit "$SEL_RC"
fi
# git in the suite reaches local paths only: a push to https or ssh (GitHub) is refused before it leaves the machine
GIT_ALLOW_PROTOCOL="file"; export GIT_ALLOW_PROTOCOL
# The installer turns the local AI review on when it finds claude or codex; the many test repos must not call the
# real CLI on every test push. The tests of that detection set it themselves.
SLICKRAILS_REVIEW=off; export SLICKRAILS_REVIEW
# The caller's review settings (`REVIEW_CLI=codex git push` runs this suite from pre-push) win over config.sh in the
# test repos too; the tests set the ones they need themselves.
unset REVIEW_CLI REVIEW_ON_ERROR REVIEW_PROFILE REVIEW_TIMEOUT REVIEW_MAX_KB
# the PATH the suite started with, for stubs put in front of it (a section may change PATH inside a subshell)
SUITE_PATH="$PATH"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/slickrails-tests.XXXXXX")"
# Tests that look for leftover processes by name use tags unique to this run (PID-based): two suites may
# run at once (e.g. a Stop hook running this suite while another one is started) and must not see each other.
RT_UNIQ="$((100 + $$ % 800))"                                   # REVIEW_TIMEOUT seconds
# sleep durations, about 30 s: a process the kit failed to stop must still be running when the test looks, and
# "stopped in time" must not be confused with "ended by itself" on a slow runner (Git Bash)
TAG_A="30.1$$"; TAG_B="30.2$$"; TAG_C="30.3$$"; TAG_D="30.4$$"; TAG_E="30.5$$"
MS_UNIQ="$((270000 + $$ % 9000))"                               # SLICKRAILS_STOP_DEADLINE_MS
SECS_UNIQ="$(printf '%d.%03d' $((MS_UNIQ / 1000)) $((MS_UNIQ % 1000)))"
trap 'rm -rf "$WORK"' EXIT
# The suite never works in the repository it lives in: it starts in $WORK, and the "done" section compares its own
# repository with this snapshot: local config and HEAD must be unchanged, and no new branch or tag may point to a
# commit the repository did not have at the start (a test made it). Not counted is what other worktrees of a shared
# repository do in normal work while the suite runs: branches checked out in another worktree, branches and tags
# they add on existing commits or delete,
# commits on their branches, branch.<name>.* tracking config (a first `git push -u`), the shared stash.
# (2026-12-02 single sections run from the kit's worktree committed, branched and pushed there and set a push URL;
# see docs/features/windows-ci-speed.md.)
kit_repo_state() {
  git -C "$KIT_DIR" config --local --list | grep -v '^branch\.'
  git -C "$KIT_DIR" rev-parse --symbolic-full-name HEAD; git -C "$KIT_DIR" rev-parse HEAD
} 2>/dev/null
kit_refs() { git -C "$KIT_DIR" for-each-ref --format='%(refname) %(*objectname) %(objectname)' refs/heads refs/tags 2>/dev/null | awk '{ print $1, $2 }'; }
kit_repo_state > "$WORK/kit-state.before"; kit_refs > "$WORK/kit-refs.start"; git -C "$KIT_DIR" rev-list --all > "$WORK/kit-commits.start" 2>/dev/null
cd "$WORK" || exit 2

PASS=0
FAIL=0

# every process's command line with arguments: POSIX ps, or `ps -ef` on Git Bash (whose ps has no -A/-o)
ps_commands() { ps -A -o command= 2>/dev/null || ps -ef 2>/dev/null; }
# how many running processes match <pattern>; "ps-unusable" when nothing can be listed — never a silent 0
running() { PSC="$(ps_commands)"; [ -n "$PSC" ] || { echo "ps-unusable"; return 0; }; printf '%s\n' "$PSC" | grep -c -- "$1"; }
# a stand-in for the ps of Git Bash (MSYS/Cygwin), built from the real ps: no -A/-o; `ps -e` prints
# "PID PPID PGID WINPID TTY UID STIME COMMAND" with a status letter in front of stopped processes; `ps -p` answers
# by exit status. Measured on GitHub's windows-latest runner (PR #13 diagnostics).
make_msys_ps() { # <dir>
  mkdir -p "$1"
  if ! ps -A -o pid= >/dev/null 2>&1; then   # already on Git Bash: the real ps is the one to test against
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v ps)" > "$1/ps"; chmod +x "$1/ps"; return 0
  fi
  cat > "$1/ps" <<MSYSPS
#!/bin/sh
case "\$1" in
  -e) echo "      PID    PPID    PGID     WINPID   TTY         UID    STIME COMMAND"
      "$(command -v ps)" -A -o stat=,pid=,ppid= | awk '{ s = (\$1 ~ /^T/) ? "S" : " "; printf "%s %8s %7s %7s %10s  ?  1000 00:00:00 /usr/bin/x\n", s, \$2, \$3, \$3, \$2 }' ;;
  -p) echo "      PID    PPID    PGID     WINPID   TTY         UID    STIME COMMAND"
      "$(command -v ps)" -p "\$2" -o pid=,ppid= ;;
  *)  echo "ps: unknown option -- \${1#-}" >&2; exit 1 ;;
esac
MSYSPS
  chmod +x "$1/ps"
}

# a stand-in for jq on Windows: a native program that ends every output line with \r\n (measured on the GitHub
# runner); the exit status is the real one
make_crlf_jq() { # <dir>
  mkdir -p "$1"
  cat > "$1/jq" <<CRLFJQ
#!/bin/sh
"$(command -v jq)" "\$@" > "$1/out.\$\$"; RC=\$?
awk '{ printf "%s\r\n", \$0 }' "$1/out.\$\$"; rm -f "$1/out.\$\$"
exit \$RC
CRLFJQ
  chmod +x "$1/jq"
}

ok()   { PASS=$((PASS+1)); printf 'PASS  %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }

# expect <description> <expected-exit> <command...>
expect() {
  DESC="$1"; WANT="$2"; shift 2
  "$@" >/dev/null 2>&1
  GOT=$?
  if [ "$GOT" -eq "$WANT" ]; then ok "$DESC"; else fail "$DESC (exit $GOT, wanted $WANT)"; fi
}

# guard_hint <stdout> <text>: the Bash guard's stdout is exactly one hook JSON for a note — systemMessage for the human,
# hookSpecificOutput.additionalContext for the agent, both carrying <text>, no permission decision. Read with this
# runner's own jq or node, not with the guard's PATH.
guard_hint() {
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$1" | jq -e --arg n "$2" '(keys | sort) == ["hookSpecificOutput","systemMessage"]
      and (.systemMessage | contains($n)) and .hookSpecificOutput.hookEventName == "PreToolUse"
      and (.hookSpecificOutput.additionalContext | contains($n)) and (.hookSpecificOutput | has("permissionDecision") | not)' >/dev/null 2>&1
  elif command -v node >/dev/null 2>&1; then
    printf '%s' "$1" | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>{const o=JSON.parse(d),h=o.hookSpecificOutput||{},n=process.argv[1];
      process.exit(Object.keys(o).sort().join()==="hookSpecificOutput,systemMessage"&&o.systemMessage.includes(n)&&h.hookEventName==="PreToolUse"&&(h.additionalContext||"").includes(n)&&!("permissionDecision" in h)?0:1)})' "$2" >/dev/null 2>&1
  else
    case "$1" in '{"systemMessage":'*"$2"*'"hookEventName":"PreToolUse","additionalContext":'*"$2"*) true;; *) false;; esac
  fi
}
# stop_note <stdout> <text>: the Stop gate's stdout is exactly one hook JSON {"systemMessage": …} carrying <text> — a
# note for the human when it lets the session end (exit 0): stderr of a hook that exits 0 reaches no one (SLI-334).
# A Stop hook has no additionalContext; there is no next turn for the agent. Copied in tests/hook-path.sh (standalone).
stop_note() {
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$1" | jq -e --arg n "$2" '(keys == ["systemMessage"]) and (.systemMessage | contains($n))' >/dev/null 2>&1
  elif command -v node >/dev/null 2>&1; then
    printf '%s' "$1" | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>{const o=JSON.parse(d);
      process.exit(Object.keys(o).join()==="systemMessage"&&o.systemMessage.includes(process.argv[1])?0:1)})' "$2" >/dev/null 2>&1
  else
    case "$1" in '{"systemMessage":"'*"$2"*'"}') true;; *) false;; esac
  fi
}
new_repo() { # new_repo <name> [files-setup-fn]
  R="$WORK/$1"
  rm -rf "$R"; mkdir -p "$R"; cd "$R"
  git init -q
  git config user.email test@slickrails.local
  git config user.name  "slickrails Tests"
}

# The branch protection tests (honesty, package check, round 3) need the gh stub, a repo whose workflows name the checks and
# the helper `protect`; here and not in the first of those sections so a part may run any of them without the others (SLI-357).
protect_setup() { # makes protect-repo (and goes into it) and the gh stub
  new_repo protect-repo
  mkdir -p .github/workflows; : > .github/workflows/security.yml; : > .github/workflows/pr-size.yml
  mkdir -p "$WORK/ghstub"
cat > "$WORK/ghstub/gh" <<'GHSTUB'
#!/bin/sh
case "$*" in
  "repo view"*) [ -n "${GH_SLOW_VIEW:-}" ] && exec sleep 5; echo "o/r";;
  "api -X PUT"*) cat > "$GH_BODY"; echo '{}';;
  "api repos/o/r/branches/main/protection") # before the PUT: the existing protection (GH_EXISTING), after it: the read-back
    [ -n "${GH_SLOW:-}" ] && exec sleep 5
    if [ -f "$GH_BODY" ]; then [ -f "$GH_READBACK" ] && cat "$GH_READBACK" || exit 1
    elif [ -z "${GH_EXISTING:-}" ]; then echo '{"message":"Branch not protected","status":"404"}'; echo "gh: Branch not protected (HTTP 404)" >&2; exit 1
    elif [ -f "$GH_EXISTING" ]; then cat "$GH_EXISTING"
    else echo '{"message":"Resource not accessible by integration","status":"403"}'; echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1; fi;;
  "api repos/o/r/commits/main/check-runs"*) [ -z "${GH_RUNS:-}" ] && exit 0; [ -f "$GH_RUNS" ] && cat "$GH_RUNS" || { echo "HTTP 403: Resource not accessible" >&2; exit 1; };;
  *) exit 1;;
esac
GHSTUB
chmod +x "$WORK/ghstub/gh"
}
protect() { # protect <readback-json|-> [ENV=value...]  -> sets PR_OUT, PR_RC
  RB="$1"; shift
  rm -f "$WORK/gh.body" "$WORK/gh.readback"
  [ "$RB" != "-" ] && printf '%s' "$RB" > "$WORK/gh.readback"
  PR_OUT="$(env GH_BODY="$WORK/gh.body" GH_READBACK="$WORK/gh.readback" PATH="$WORK/ghstub:$PATH" "$@" sh "$KIT_DIR/scripts/setup-branch-protection.sh" 2>&1)"; PR_RC=$?
}
PRR='"required_pull_request_reviews":{"required_approving_review_count":0,"require_code_owner_reviews":false}'
RB_ON='{"required_status_checks":{"strict":true,"contexts":["ci","gitleaks","audit","size"]},"enforce_admins":{"enabled":true},'"$PRR"'}'
RB_OFF='{"required_status_checks":{"strict":true,"contexts":["ci","gitleaks","audit","size"]},"enforce_admins":{"enabled":false},'"$PRR"'}'

# here and not in their sections: later sections far from them use them too (SLI-324, SLI-178, SLI-309, SLI-306),
# and a part of the suite may run without the section that used to define them
SC() { printf '{"stop_hook_active":false}' | sh .slickrails/session-check.sh; }
cfg_line() { grep "^$1=" .slickrails/config.sh; }   # cfg_line <VAR> -> the line config.sh got
# nojq_setup: NOJQ_BASE = a PATH of launchers for the system tools without jq and node, NOJQ_NODE = node alone;
# built once per run by whichever section needs it first. Launchers, not symlinks: on Windows a linked .exe does not
# reliably run away from its DLLs, and Git Bash keeps git in /mingw64/bin, outside /usr/bin
tool_launcher() { printf '#!/bin/sh\nexec "%s" "$@"\n' "$1" > "$2"; chmod +x "$2"; }
nojq_setup() {
  NOJQ_BASE="$WORK/nojq-base"; NOJQ_NODE="$WORK/nojq-node"
  [ -e "$NOJQ_BASE/git" ] && return 0
  mkdir -p "$NOJQ_BASE" "$NOJQ_NODE"
  for F in /usr/bin/* /bin/*; do
    B="${F##*/}"; B="${B%.exe}"
    case "$B" in jq|node|*.dll|*.*) continue;; esac
    [ -f "$F" ] && [ -x "$F" ] && [ ! -e "$NOJQ_BASE/$B" ] && tool_launcher "$F" "$NOJQ_BASE/$B"
  done
  [ -e "$NOJQ_BASE/git" ] || tool_launcher "$(command -v git)" "$NOJQ_BASE/git"
  NODE_BIN="$(command -v node 2>/dev/null || true)"
  [ -n "$NODE_BIN" ] && tool_launcher "$NODE_BIN" "$NOJQ_NODE/node"
  return 0
}
# HP_BASE: the bare PATH an app hands a hook, plus a wrapper for git alone (Git for Windows keeps git outside
# /usr/bin). Here in the shared head because sections in every part of the suite use it; tests/hook-path.sh sets
# the same when it runs on its own.
HP_BASE="/usr/bin:/bin"
case "$(command -v git)" in /usr/bin/git|/bin/git) ;; *)
  mkdir -p "$WORK/hp-gitbin"
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/hp-gitbin/git"; chmod +x "$WORK/hp-gitbin/git"
  HP_BASE="$HP_BASE:$WORK/hp-gitbin";;
esac
# ci_for <stacks label> [file]: the ci.yml (default .github/workflows/ci.yml) is the one init puts together for them
ci_for() { [ "$(head -n 1 "${2:-.github/workflows/ci.yml}" 2>/dev/null)" = "# slickrails: CI for $1, put together by slickrails init from the kit's pieces" ]; }
# kit17: $K17 is a copy of the kit whose VERSION says 1.7.0 (adapters on); built once per run, by whichever section needs it first
kit17() {
  K17="$WORK/kit-1.7"; [ -f "$K17/VERSION" ] && return 0; mkdir -p "$K17"
  ( cd "$KIT_DIR" && tar -cf - --exclude=.git --exclude=./examples --exclude=./demo --exclude=./assets . ) | tar -xf - -C "$K17"
  echo 1.7.0 > "$K17/VERSION"
}
# path_without <tool...>: this PATH, where every directory that holds one of the tools is replaced by launchers for
# its other programs (a machine with gitleaks and gh in /opt/homebrew/bin or /usr/bin keeps the rest of them)
path_without() {
  PW_OUT=""; PW_OLDIFS=$IFS; IFS=:
  for PW_D in $PATH; do
    PW_HAS=0; for PW_T in "$@"; do { [ -x "$PW_D/$PW_T" ] || [ -x "$PW_D/$PW_T.exe" ]; } && PW_HAS=1; done
    if [ "$PW_HAS" = 1 ]; then
      PW_M="$(mktemp -d "$WORK/path-without.XXXXXX")"   # not a counter: a call in $(...) could not keep it
      for PW_F in "$PW_D"/*; do
        PW_B="${PW_F##*/}"; PW_B="${PW_B%.exe}"; PW_SKIP=0
        for PW_T in "$@"; do [ "$PW_B" = "$PW_T" ] && PW_SKIP=1; done
        [ "$PW_SKIP" = 0 ] && [ -f "$PW_F" ] && [ -x "$PW_F" ] && [ ! -e "$PW_M/$PW_B" ] \
          && { printf '#!/bin/sh\nexec "%s" "$@"\n' "$PW_F" > "$PW_M/$PW_B"; chmod +x "$PW_M/$PW_B"; }
      done
      PW_D="$PW_M"
    fi
    PW_OUT="${PW_OUT:+$PW_OUT:}$PW_D"
  done
  IFS=$PW_OLDIFS; printf '%s' "$PW_OUT"
}
# A step taken out of a workflow file and run the way GitHub runs it: `bash -e` by default, `bash -eo pipefail` with
# `shell: bash`. wf_step <file> <step name> writes the script to $WORK/step.sh (the step's fixed env: values exported
# first; ${{ }} values are the caller's to set) and sets WF_SHELL.
wf_step() {
  awk -v n="$2" '
    !s && $0 ~ ("^ *- name: " n "$") { s = 1; d = index($0, "-"); next }
    s { m = match($0, /[^ ]/)
        if (r && (m == 0 || m > ri)) { if (!ind && m) ind = m; print substr($0, ind ? ind : 1); next }
        r = 0; if (m && m <= d) exit
        if ($0 ~ /^ *run: \|$/) { r = 1; ri = m }
        else if (v && m > e) { if ($0 !~ /\$\{\{/) { sub(/^ */, ""); k = $0; sub(/:.*/, "", k); sub(/^[^:]*: */, ""); print "export " k "=\"" $0 "\"" } }
        else v = 0
        if ($0 ~ /^ *env: *$/) { v = 1; e = m } }' "$1" > "$WORK/step.sh"
  WF_SHELL="bash -e"
  awk -v n="$2" '!s && $0 ~ ("^ *- name: " n "$") { s = 1; d = index($0, "-"); next }
    s { m = match($0, /[^ ]/); if (m && m <= d) exit; if ($0 ~ /^ *shell: bash *(#.*)?$/) f = 1 } END { exit !f }' "$1" \
    && WF_SHELL="bash -eo pipefail"
  [ -s "$WORK/step.sh" ]
}
wf_run() { $WF_SHELL "$WORK/step.sh"; } # in the current directory, with the caller's environment
# a YAML parser: python3 with PyYAML, else ruby (its standard library has one; GitHub's macOS runners lack PyYAML)
YAML_PARSE=""
if python3 -c 'import yaml' >/dev/null 2>&1; then YAML_PARSE="python3 -c 'import sys, yaml; yaml.safe_load(open(sys.argv[1]))'"
elif ruby -ryaml -e '' >/dev/null 2>&1; then YAML_PARSE="ruby -ryaml -e 'YAML.load_file(ARGV[0])'"; fi

# the local gate's test repos; here and not in "local gate (": later sections use them too, and fast leaves that one out
GATE_SH="$KIT_DIR/templates/gate.sh"
gate_repo() { # <name> [config lines...]: repo + bare origin, green base on main pushed, gate initialized
  GR="$1"; shift
  new_repo "$GR"
  git init -q --bare "$WORK/$GR-origin.git"
  git remote add origin "$WORK/$GR-origin.git"
  mkdir .slickrails
  printf 'CHECK_TEST="sh ./t.sh"\n' > .slickrails/config.sh
  for L in "$@"; do printf '%s\n' "$L" >> .slickrails/config.sh; done
  printf 'exit 0\n' > t.sh
  git add -A && git commit -qm base
  git branch -M main
  git push -q origin main
  sh "$GATE_SH" init >"$WORK/gate-init.out" 2>&1
}
gate_push() { # <refspec...> -> GP_OUT, GP_RC
  GP_OUT="$(git push gate "$@" 2>&1)"; GP_RC=$?
}
origin_has() { git --git-dir="$WORK/$GR-origin.git" rev-parse -q --verify "$1" >/dev/null 2>&1; }

# The Bash guard as the agent's hook calls it, for installer honesty round 2 (both parts) and the guard round 2: here
# so each of them may run in a part without the others. The guard parses the command with jq (quoted text such as
# commit messages is ignored); jq builds the hook JSON here too, so the sections call it only when jq is there.
gj() { # gj <command-text> <expected-exit> <description> [required message text]
  # the command goes to jq on stdin, not as an argument: Git Bash rewrites arguments of native programs that look
  # like POSIX paths (X=/dev/null ...), backslashes included, so the guard would see a different command than the test
  GJ_OUT="$(printf '%s' "$1" | jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}' | sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"
  GJ_RC=$?
  case "$GJ_OUT" in *"${4:-}"*) GJ_MSG_OK=1;; *) GJ_MSG_OK=0;; esac
  if [ "$GJ_RC" -eq "$2" ] && [ "$GJ_MSG_OK" -eq 1 ]; then ok "bash-guard: $3"
  else fail "bash-guard: $3 (exit $GJ_RC, wanted $2): $GJ_OUT"; fi
}
# The package check tests (both parts, and round 3 without jq) need the curl stub, the registry answers and their
# helpers: here so each of those sections may run in a part without the others. depfix_setup makes the stub and the
# answers the sections share; a section adds its own with fix.
# mainblocks_replay <first> <last>: every Bash command that 1.9.0's suite saw blocked and that 1.9.0's guard blocks
# from a fresh repo, replayed with the same ways out (tests/fixtures/guard-blocks-1.9.0.tsv: bypass-ok,
# destructive-ok, hook JSON), rows <first> to <last> of it. The guard runs alone in a folder (no dep-check next to it,
# so the package check makes no request). Sets MB_N (rows replayed) and MB_MISS (rows that passed).
mainblocks_replay() {
  mkdir -p "$WORK/mainblocks-$1/bin"; cp "$KIT_DIR/templates/bash-guard.sh" "$WORK/mainblocks-$1/bin/guard.sh"
  MB_PWD="$(pwd)"; new_repo "mainblocks-repo-$1"
  MB_N=0; MB_MISS=""
  awk -F'\t' -v a="$1" -v b="$2" '$3 != "" { n++; if (n >= a && n <= b) print }' "$KIT_DIR/tests/fixtures/guard-blocks-1.9.0.tsv" \
    > "$WORK/mainblocks-$1/rows"
  while IFS="$(printf '\t')" read -r MB_B MB_D MB_J; do
    [ -n "$MB_J" ] || continue
    MB_N=$((MB_N + 1))
    printf '%s' "$MB_J" | env SLICKRAILS_ALLOW_BYPASS="$MB_B" SLICKRAILS_ALLOW_DESTRUCTIVE="$MB_D" \
      sh "$WORK/mainblocks-$1/bin/guard.sh" >/dev/null 2>&1
    [ $? -eq 2 ] || MB_MISS="$MB_MISS
  $MB_J"
  done < "$WORK/mainblocks-$1/rows"
  cd "$MB_PWD"
}
depfix_setup() {
  # curl is a stub: answers come from fixture files named after the URL, every request is logged; no network in tests.
  DEPFIX="$WORK/depfix"; mkdir -p "$DEPFIX/bin" "$DEPFIX/home"
  cat > "$DEPFIX/bin/curl" <<'STUB'
#!/bin/sh
OUT=""; URL=""
while [ $# -gt 0 ]; do case "$1" in -o) OUT="$2"; shift;; -w|--max-time|-H) shift;; -*) ;; *) URL="$1";; esac; shift; done
echo "$URL" >> "$DEPFIX/requests.log"
F="$DEPFIX/$(printf '%s' "$URL" | tr '/:@%' '____')"
[ -f "$F.offline" ] && exit 6
if [ -f "$F" ]; then cat "$F" > "${OUT:-/dev/stdout}"; printf 200; else printf 'Not Found' > "${OUT:-/dev/stdout}"; printf 404; fi
STUB
  sed -i.bak "s|\$DEPFIX|$DEPFIX|g" "$DEPFIX/bin/curl" && rm -f "$DEPFIX/bin/curl.bak"; chmod +x "$DEPFIX/bin/curl"
  TODAY="$(date -u +%Y-%m-%d)"
  fix "https://api.npmjs.org/downloads/point/last-week/lodash"            '{"downloads":51234567,"package":"lodash"}'
  fix "https://api.npmjs.org/downloads/point/last-week/@types/node"       '{"downloads":98000000,"package":"@types/node"}'
  fix "https://api.npmjs.org/downloads/point/last-week/tiny-old"          '{"downloads":40,"package":"tiny-old"}'
  fix "https://registry.npmjs.org/tiny-old"                               '{"name":"tiny-old","time":{"created":"2019-03-02T10:00:00.000Z"}}'
  fix "https://api.npmjs.org/downloads/point/last-week/left-padx"         '{"downloads":12,"package":"left-padx"}'
  fix "https://registry.npmjs.org/left-padx"                              "{\"name\":\"left-padx\",\"time\":{\"created\":\"${TODAY}T01:00:00.000Z\"}}"
  fix "https://api.npmjs.org/downloads/point/last-week/react-auth-helperz" '{"error":"package react-auth-helperz not found"}'
  fix "https://pypi.org/pypi/requests/json"  '{"info":{"name":"requests"},"releases":{"0.2.0":[{"upload_time":"2011-02-14T00:00:00"}],"2.32.3":[{"upload_time":"2024-05-29T00:00:00"}]}}'
  fix "https://pypi.org/pypi/flask/json"     '{"info":{"name":"flask"},"releases":{"0.1":[{"upload_time": "2010-04-16T00:00:00"}]}}'
  fix "https://pypi.org/pypi/fresh-helper/json" "{\"info\":{\"name\":\"fresh-helper\"},\"releases\":{\"0.0.1\":[{\"upload_time\":\"${TODAY}T08:00:00\"}]}}"
  fix "https://api.npmjs.org/downloads/point/last-week/decoy-npm" '{"downloads":3,"package":"decoy-npm"}'
  fix "https://registry.npmjs.org/decoy-npm" "{\"name\":\"decoy-npm\",\"versions\":{\"1.0.0\":{\"name\":\"decoy-npm\",\"created\":\"2015-01-01T00:00:00.000Z\",\"time\":{\"created\":\"2015-01-01T00:00:00.000Z\"}}},\"time\":{\"created\":\"${TODAY}T01:00:00.000Z\",\"1.0.0\":\"${TODAY}T01:00:00.000Z\"}}"
  fix "https://pypi.org/pypi/decoy-py/json" "{\"info\":{\"name\":\"decoy-py\",\"description\":\"see \\\"upload_time\\\": \\\"2010-01-01T00:00:00\\\"\"},\"releases\":{\"0.1\":[{\"upload_time\":\"${TODAY}T08:00:00\"}]}}"
  # Packagist (composer require)
  PK="https://packagist.org/packages"
  fix "$PK/monolog/monolog.json"   '{"package":{"name":"monolog\/monolog","time":"2011-09-27T00:35:19+00:00","versions":{"3.0.0":{"time":"2022-05-10T00:00:00+00:00"}},"downloads":{"total":1147302044,"monthly":40197943,"daily":1}}}'
  fix "$PK/phpunit/phpunit.json"   '{"package":{"name":"phpunit\/phpunit","time":"2009-01-01T00:00:00+00:00","versions":{},"downloads":{"total":9,"monthly":9000000,"daily":1}}}'
  fix "$PK/laravel/framework.json" '{"package":{"name":"laravel\/framework","time":"2013-01-10T00:00:00+00:00","versions":{},"downloads":{"total":9,"monthly":8000000,"daily":1}}}'
  fix "$PK/fresh/thing.json"       "{\"package\":{\"name\":\"fresh\\/thing\",\"time\":\"${TODAY}T01:00:00+00:00\",\"versions\":{\"1.0.0\":{\"time\":\"2012-01-01T00:00:00+00:00\"}},\"downloads\":{\"total\":4,\"monthly\":4,\"daily\":0}}}"
  fix "$PK/hot/new.json"           "{\"package\":{\"name\":\"hot\\/new\",\"time\":\"${TODAY}T01:00:00+00:00\",\"versions\":{},\"downloads\":{\"total\":90000,\"monthly\":90000,\"daily\":9000}}}"
  # without jq and node the last "monthly" counts: an author's own "monthly" under versions.*.extra must not win
  fix "$PK/evil/decoy.json"        "{\"package\":{\"name\":\"evil\\/decoy\",\"time\":\"${TODAY}T01:00:00+00:00\",\"versions\":{\"1.0.0\":{\"extra\":{\"monthly\":999999}}},\"downloads\":{\"total\":4,\"monthly\":4,\"daily\":0}}}"
}
fix() { printf '%s' "$2" > "$DEPFIX/$(printf '%s' "$1" | tr '/:@%' '____')"; }
gd() { # gd <command-text> <expected-exit> <description>   -- the bash guard, with the stub curl on PATH
  : > "$DEPFIX/requests.log"; mkdir -p "$DEPFIX/home"
  # pip's user and system config folders follow XDG_CONFIG_HOME / XDG_CONFIG_DIRS (set on CI runners): point them
  # into the fixture, so only the test's own pip.conf counts
  jq -cn --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}' | env -u XDG_CONFIG_HOME XDG_CONFIG_DIRS="$DEPFIX/xdg-none" \
    HOME="$DEPFIX/home" PIP_INDEX_URL='' NPM_CONFIG_REGISTRY='' PATH="$DEPFIX/bin:$PATH" sh "$KIT_DIR/templates/bash-guard.sh" >"$DEPFIX/so" 2>"$DEPFIX/se"
  GD_RC=$?; cat "$DEPFIX/so" "$DEPFIX/se" > "$DEPFIX/out"   # so: stdout alone (hook JSON), out: both
  if [ "$GD_RC" -eq "$2" ]; then ok "package check: $3"; else fail "package check: $3 (exit $GD_RC, wanted $2: $(head -2 "$DEPFIX/out" | tr '\n' ' '))"; fi
}

# ------------------------------------------------------- test selection ----
# The kit's Stop gate previously used SLICKRAILS_TESTS=fast and now runs part 1/6.
# SLICKRAILS_TESTS_PLAN=1 prints the section headers a selection would run, without running them.
PLAN_FAST="$(SLICKRAILS_TESTS=fast SLICKRAILS_TESTS_PLAN=1 sh "$KIT_DIR/tests/run.sh" 2>&1)"; PLAN_RC=$?
PLAN_ALL="$(SLICKRAILS_TESTS=all SLICKRAILS_TESTS_PLAN=1 sh "$KIT_DIR/tests/run.sh" 2>&1)"
[ "$PLAN_RC" -eq 0 ] && printf '%s\n' "$PLAN_FAST" | grep -q -- '- installer -' \
  && printf '%s\n' "$PLAN_FAST" | grep -q -- '- test selection -' \
  && ! printf '%s\n' "$PLAN_FAST" | grep -q -- 'local gate' \
  && ! printf '%s\n' "$PLAN_FAST" | grep -q -- 'package check:' \
  && printf '%s\n' "$PLAN_FAST" | grep -q -- 'session-check in isolation' \
  && printf '%s\n' "$PLAN_ALL" | grep -q -- 'local gate' \
  && [ "$(printf '%s\n' "$PLAN_FAST" | wc -l)" -lt "$(printf '%s\n' "$PLAN_ALL" | wc -l)" ] \
  && ok "test selection: fast leaves out the slow sections, the default runs all of them" \
  || fail "test selection: fast leaves out the slow sections, the default runs all of them ($PLAN_RC: $(printf '%s' "$PLAN_FAST" | head -3 | tr '\n' ' '))"
# fast and the parts leave sections out, so what the remaining ones call must not be defined only in a left-out one:
# a missing variable stops the run (set -u), a missing function only prints "command not found" and its tests vanish
# without a FAIL (the SLI-324 gate tests called gate_repo, defined in "local gate (", which fast leaves out)
sel_funcs() { grep -o '^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*() *{' "$1" | sed 's/^[[:space:]]*//;s/(.*//' | sort -u; }
# a helper named like a program shadows it for the rest of the run (SLI-322's section had a ps(), so every later
# use of ps in a full run got the helper); expect is the suite's own assertion helper, no test runs that program
SHADOW=""
for FN in $(sel_funcs "$KIT_DIR/tests/run.sh"); do
  [ "$FN" = expect ] && continue
  # Windows' own programs do not count: Git Bash has System32 on PATH, case-blind (SC() would "shadow" sc.exe)
  case "$(sh -c 'command -v "$1"' _ "$FN")" in '') ;; */[Ww][Ii][Nn][Dd][Oo][Ww][Ss]/*) ;; *) SHADOW="$SHADOW $FN" ;; esac
done
[ -z "$SHADOW" ] && ok "test selection: no helper function of the suite is named like a program" \
  || fail "test selection: no helper function of the suite is named like a program (shadowed:$SHADOW)"
# sel_missing <suite> <selected text>: the suite's functions that the text calls but does not define itself
sel_missing() {
  sel_funcs "$2" > "$WORK/sel-funcs"
  for FN in $(sel_funcs "$1"); do
    grep -qxF "$FN" "$WORK/sel-funcs" && continue
    grep -Eq "(^|[;&|(!]|then|do|else|if|while|until)[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]()]*[[:space:]]+)*$FN([[:space:];&|]|\$)|\\([[:space:]]*$FN\\)" "$2" \
      && printf ' %s' "$FN"
  done
}
# every way a call can start counts: `! fn` and `if fn` too (a missing fn makes `! fn` true, its test passes silently)
printf 'lost() { :; }\n' > "$WORK/sel-suite"
SEL_BAD=""
for SEL_CALL in 'lost x' 'X="$(lost)"' 'if lost; then :; fi' '[ -d . ] && ! lost x' 'while lost; do :; done' \
                'Y="$(PATH=/p lost x)"' 'A=1 B=2 lost' 'elif lost; then'; do
  printf '%s\n' "$SEL_CALL" > "$WORK/sel-call"
  [ "$(sel_missing "$WORK/sel-suite" "$WORK/sel-call")" = " lost" ] || SEL_BAD="$SEL_BAD [$SEL_CALL]"
done
for SEL_CALL in 'echo lost' '# lost x' 'lostfound x' '  lost) exit 0 ;;' 'S="$(step lost)"'; do
  printf '%s\n' "$SEL_CALL" > "$WORK/sel-call"
  [ -z "$(sel_missing "$WORK/sel-suite" "$WORK/sel-call")" ] || SEL_BAD="$SEL_BAD wrongly:[$SEL_CALL]"
done
[ -z "$SEL_BAD" ] && ok "test selection: a call of a missing function is found however it starts (if, !, VAR=x, \$(...))" \
  || fail "test selection: a call of a missing function is found however it starts (not found:$SEL_BAD)"
for SEL in fast 1/6 2/6 3/6 4/6 5/6 6/6; do
  case "$SEL" in fast) SEL_PLAN="$PLAN_FAST" ;; *) SEL_PLAN="$(SLICKRAILS_TESTS_SHARD=$SEL SLICKRAILS_TESTS_PLAN=1 sh "$KIT_DIR/tests/run.sh" 2>&1)" ;; esac
  printf '%s\n' "$SEL_PLAN" > "$WORK/plan-sel"
  awk 'NR == FNR { want[$0] = 1; next } /^# ---/ { hdr = 1; on = ($0 in want) } !hdr || on' "$WORK/plan-sel" "$KIT_DIR/tests/run.sh" > "$WORK/sel-text"
  SEL_MISSING="$(sel_missing "$KIT_DIR/tests/run.sh" "$WORK/sel-text")"
  [ -z "$SEL_MISSING" ] \
    && ok "test selection: $SEL calls no function that only a left-out section defines" \
    || fail "test selection: $SEL calls no function that only a left-out section defines (missing:$SEL_MISSING)"
done
SEL_OUT="$(SLICKRAILS_TESTS=quick sh "$KIT_DIR/tests/run.sh" 2>&1)"; SEL_RC=$?
[ "$SEL_RC" -eq 2 ] && case "$SEL_OUT" in *"SLICKRAILS_TESTS"*"all"*"fast"*) true;; *) false;; esac \
  && ok "test selection: an unknown selection stops with exit 2 and names the valid ones, it never runs a guess" \
  || fail "test selection: an unknown selection stops with exit 2 and names the valid ones, it never runs a guess ($SEL_RC: $SEL_OUT)"
# The slow list names sections by their header text: a renamed header must break loudly, not slip back in silently.
mkdir -p "$WORK/selection/tests"
sed 's/^# ---- local gate (/# ---- gate on this machine (/' "$KIT_DIR/tests/run.sh" > "$WORK/selection/tests/run.sh"
SEL_OUT="$(SLICKRAILS_TESTS=fast SLICKRAILS_TESTS_PLAN=1 sh "$WORK/selection/tests/run.sh" 2>&1)"; SEL_RC=$?
[ "$SEL_RC" -eq 2 ] && case "$SEL_OUT" in *"local gate"*) true;; *) false;; esac \
  && ok "test selection: a slow-list entry that matches no section header stops the run and names the entry" \
  || fail "test selection: a slow-list entry that matches no section header stops the run and names the entry ($SEL_RC: $SEL_OUT)"
# A red section inside the fast selection must make the whole run red: the selection's exit code is the gate's verdict.
# The fake suite keeps the real preamble (selection logic), gives every slow entry an empty section, then one red one.
mkdir -p "$WORK/selection-red/tests"
{ sed -n '1,/^SLICKRAILS_REVIEW=off; export SLICKRAILS_REVIEW$/p' "$KIT_DIR/tests/run.sh"
  printf '%s\n' "$SLOW_SECTIONS" | while IFS= read -r SLOW; do printf '# ---- %s ----\nexit 0\n' "$SLOW"; done
  printf '# ---- a red section ----\necho "slickrails tests: 0 passed, 1 failed"; exit 1\n'
} > "$WORK/selection-red/tests/run.sh"
SLICKRAILS_TESTS=fast sh "$WORK/selection-red/tests/run.sh" >/dev/null 2>&1; SEL_RC=$?
[ "$SEL_RC" -eq 1 ] \
  && ok "test selection: a red test inside the fast selection makes the run red (exit 1)" \
  || fail "test selection: a red test inside the fast selection makes the run red (exit 1, got $SEL_RC)"
# SLICKRAILS_TESTS_SHARD=k/n (Windows CI runs ten parts, one job each): the parts together are the whole suite,
# every section in exactly one part, so nothing drops out when the suite is split.
PLAN_PARTS="$(for K in 1 2 3 4 5 6 7 8 9 10; do SLICKRAILS_TESTS_SHARD=$K/10 SLICKRAILS_TESTS_PLAN=1 sh "$KIT_DIR/tests/run.sh" 2>&1 | sed '$d'; done)"
PLAN_ONE="$(SLICKRAILS_TESTS_SHARD=1/10 SLICKRAILS_TESTS_PLAN=1 sh "$KIT_DIR/tests/run.sh" 2>&1)"
[ "$(printf '%s\n' "$PLAN_PARTS" | sort)" = "$(printf '%s\n' "$PLAN_ALL" | sed '$d' | sort)" ] \
  && [ "$(printf '%s\n' "$PLAN_ONE" | wc -l)" -gt 3 ] \
  && [ "$(printf '%s\n' "$PLAN_ONE" | wc -l)" -lt "$(printf '%s\n' "$PLAN_ALL" | wc -l)" ] \
  && ok "test selection: the parts 1/10 to 10/10 together run every section exactly once" \
  || fail "test selection: the parts 1/10 to 10/10 together run every section exactly once (twice: $(printf '%s\n' "$PLAN_PARTS" | sort | uniq -d | head -2 | tr '\n' ' '); $(printf '%s\n' "$PLAN_PARTS" | wc -l) vs $(printf '%s\n' "$PLAN_ALL" | wc -l) lines)"
# the last section ("done") prints the tally and sets the exit code: without it a part would end on whatever ran last
DONE_IN=0; for K in 1 2 3 4 5 6 7 8 9 10; do
  SLICKRAILS_TESTS_SHARD=$K/10 SLICKRAILS_TESTS_PLAN=1 sh "$KIT_DIR/tests/run.sh" 2>&1 | tail -1 | grep -q -- '- done -' && DONE_IN=$((DONE_IN + 1))
done
[ "$DONE_IN" -eq 10 ] \
  && ok "test selection: every part ends with the tally section, so each part reports and fails on its own" \
  || fail "test selection: every part ends with the tally section, so each part reports and fails on its own (in $DONE_IN of 10)"
# a section that uses what the one above built says so in its header and goes into the same part
mkdir -p "$WORK/shard-dep/tests"
{ sed -n '1,/^SLICKRAILS_REVIEW=off; export SLICKRAILS_REVIEW$/p' "$KIT_DIR/tests/run.sh"
  printf '# ---- builds a repo ----\n:\n:\n:\n# ---- uses that repo (needs the section above) ----\n:\n# ---- on its own ----\n:\n# ---- done ----\n'
} > "$WORK/shard-dep/tests/run.sh"
SEL_OUT="$(SLICKRAILS_TESTS_SHARD=1/2 SLICKRAILS_TESTS_PLAN=1 sh "$WORK/shard-dep/tests/run.sh" 2>&1)"
case "$SEL_OUT" in *"builds a repo"*"uses that repo"*) ! printf '%s' "$SEL_OUT" | grep -q 'on its own' ;; *) false ;; esac \
  && ok "test selection: a section marked (needs the section above) lands in the same part as that section" \
  || fail "test selection: a section marked (needs the section above) lands in the same part as that section ($SEL_OUT)"
# the biggest sections are placed first, so a big one late in the file does not pile onto a part that is already full
mkdir -p "$WORK/shard-big/tests"
{ sed -n '1,/^SLICKRAILS_REVIEW=off; export SLICKRAILS_REVIEW$/p' "$KIT_DIR/tests/run.sh"
  printf '# ---- small one ----\n:\n:\n# ---- small two ----\n:\n:\n# ---- big one ----\n:\n:\n:\n:\n:\n# ---- done ----\n'
} > "$WORK/shard-big/tests/run.sh"
SEL_OUT="$(SLICKRAILS_TESTS_SHARD=1/2 SLICKRAILS_TESTS_PLAN=1 sh "$WORK/shard-big/tests/run.sh" 2>&1)"
case "$SEL_OUT" in *"big one"*) ! printf '%s' "$SEL_OUT" | grep -q 'small' ;; *) false ;; esac \
  && ok "test selection: the parts are filled biggest section first (two small ones share the other part)" \
  || fail "test selection: the parts are filled biggest section first (two small ones share the other part) ($SEL_OUT)"
# Balance by measured Windows seconds (tests/section-weights), not by lines (SLI-357): the bash-guard tests start several
# processes per line, so a short section can cost more than a long one. A fake suite on the real preamble and a table.
mkdir -p "$WORK/shard-w/tests"
{ sed -n '1,/^SLICKRAILS_REVIEW=off; export SLICKRAILS_REVIEW$/p' "$KIT_DIR/tests/run.sh"
  printf '# ---- slow few lines ----\n:\n# ---- fast many one ----\n:\n:\n:\n:\n:\n# ---- fast many two ----\n:\n:\n:\n:\n:\n# ---- not in the table ----\n:\n:\n:\n# ---- done ----\n'
} > "$WORK/shard-w/tests/run.sh"
printf '# a comment\n300\tslow few lines\n5\tfast many one\n5\tfast many two\n' > "$WORK/shard-w/tests/section-weights"
SEL_OUT="$(SLICKRAILS_TESTS_SHARD=1/2 SLICKRAILS_TESTS_PLAN=1 sh "$WORK/shard-w/tests/run.sh" 2>&1)"
case "$SEL_OUT" in *"slow few lines"*) ! printf '%s' "$SEL_OUT" | grep -q 'fast many' ;; *) false ;; esac \
  && ok "test selection: the parts are balanced by the weights of tests/section-weights, a short slow section outweighs long fast ones" \
  || fail "test selection: the parts are balanced by the weights of tests/section-weights, a short slow section outweighs long fast ones ($SEL_OUT)"
# a section the table does not list still lands in exactly one part (weighed by its lines)
SEL_ALL="$(for K in 1 2; do SLICKRAILS_TESTS_SHARD=$K/2 SLICKRAILS_TESTS_PLAN=1 sh "$WORK/shard-w/tests/run.sh" 2>&1; done)"
[ "$(printf '%s\n' "$SEL_ALL" | grep -c 'not in the table')" -eq 1 ] && [ "$(printf '%s\n' "$SEL_ALL" | grep -c -- '- done -')" -eq 2 ] \
  && ok "test selection: a section missing from the weight table lands in exactly one part" \
  || fail "test selection: a section missing from the weight table lands in exactly one part ($SEL_ALL)"
# the same on the real suite: take one entry out of a copy of the kit's table, the parts still hold every section once
mkdir -p "$WORK/shard-w2/tests"
cp "$KIT_DIR/tests/run.sh" "$WORK/shard-w2/tests/run.sh"
grep -v 'package check: an agent' "$KIT_DIR/tests/section-weights" > "$WORK/shard-w2/tests/section-weights"
SEL_ALL="$(for K in 1 2 3 4 5 6 7 8 9 10; do SLICKRAILS_TESTS_SHARD=$K/10 SLICKRAILS_TESTS_PLAN=1 sh "$WORK/shard-w2/tests/run.sh" 2>&1 | sed '$d'; done)"
[ "$(printf '%s\n' "$SEL_ALL" | sort)" = "$(printf '%s\n' "$PLAN_ALL" | sed '$d' | sort)" ] \
  && ok "test selection: with an entry missing from the real weight table the parts still run every section exactly once" \
  || fail "test selection: with an entry missing from the real weight table the parts still run every section exactly once ($(printf '%s\n' "$SEL_ALL" | wc -l) vs $(printf '%s\n' "$PLAN_ALL" | sed '$d' | wc -l))"
# an entry that names no section (renamed or removed) stops the run, like an outdated slow-list entry; so does one that names two
printf '300\tslow few lines\n9\ta section that was renamed\n' > "$WORK/shard-w/tests/section-weights"
SEL_OUT="$(SLICKRAILS_TESTS_SHARD=1/2 SLICKRAILS_TESTS_PLAN=1 sh "$WORK/shard-w/tests/run.sh" 2>&1)"; SEL_RC=$?
[ "$SEL_RC" -eq 2 ] && case "$SEL_OUT" in *"a section that was renamed"*"matches 0"*) true;; *) false;; esac \
  && ok "test selection: a weight entry that matches no section stops the run (exit 2) and names the entry" \
  || fail "test selection: a weight entry that matches no section stops the run (exit 2) and names the entry ($SEL_RC: $SEL_OUT)"
printf '300\tslow few lines\n9\tfast many\n' > "$WORK/shard-w/tests/section-weights"
SEL_OUT="$(SLICKRAILS_TESTS_SHARD=1/2 SLICKRAILS_TESTS_PLAN=1 sh "$WORK/shard-w/tests/run.sh" 2>&1)"; SEL_RC=$?
[ "$SEL_RC" -eq 2 ] && case "$SEL_OUT" in *"fast many"*"matches 2"*) true;; *) false;; esac \
  && ok "test selection: a weight entry that matches two sections stops the run (exit 2), it would count one of them twice" \
  || fail "test selection: a weight entry that matches two sections stops the run (exit 2), it would count one of them twice ($SEL_RC: $SEL_OUT)"
# the kit's own table is current, and by it no Windows part is estimated above 15 minutes (the goal of SLI-357: about 12)
SEL_OUT="$(SLICKRAILS_TESTS_SHARD=1/6 SLICKRAILS_TESTS_PLAN=1 sh "$KIT_DIR/tests/run.sh" 2>&1 >/dev/null)"; SEL_RC=$?
[ "$SEL_RC" -eq 0 ] && [ -z "$SEL_OUT" ] && [ -s "$KIT_DIR/tests/section-weights" ] \
  && ok "test selection: every entry of the kit's tests/section-weights names exactly one section" \
  || fail "test selection: every entry of the kit's tests/section-weights names exactly one section ($SEL_RC: $SEL_OUT)"
PART_MAX=0; for K in 1 2 3 4 5 6 7 8 9 10; do
  PART_S="$(SLICKRAILS_TESTS_SHARD=$K/10 SLICKRAILS_TESTS_PLAN=time sh "$KIT_DIR/tests/run.sh" 2>&1 | tail -1 | sed -n 's/^part [0-9]* of [0-9]*: about \([0-9]*\) s.*/\1/p')"
  [ -n "$PART_S" ] || PART_S=99999
  [ "$PART_S" -gt "$PART_MAX" ] && PART_MAX="$PART_S"
done
[ "$PART_MAX" -le 900 ] \
  && ok "test selection: by the weight table no Windows part is estimated above 15 minutes (the slowest: $PART_MAX s)" \
  || fail "test selection: by the weight table no Windows part is estimated above 15 minutes (the slowest: $PART_MAX s; split the heaviest block or add a part)"
for BAD in 0/3 4/3 3 x/2 1/0; do
  SEL_OUT="$(SLICKRAILS_TESTS_SHARD=$BAD SLICKRAILS_TESTS_PLAN=1 sh "$KIT_DIR/tests/run.sh" 2>&1)"; SEL_RC=$?
  [ "$SEL_RC" -eq 2 ] && case "$SEL_OUT" in *SLICKRAILS_TESTS_SHARD*) true;; *) false;; esac \
    && ok "test selection: the part \"$BAD\" stops with exit 2, it never runs a guess" \
    || fail "test selection: the part \"$BAD\" stops with exit 2, it never runs a guess ($SEL_RC: $SEL_OUT)"
done
mkdir -p "$WORK/shard-red/tests"
{ sed -n '1,/^SLICKRAILS_REVIEW=off; export SLICKRAILS_REVIEW$/p' "$KIT_DIR/tests/run.sh"
  printf '# ---- a red section ----\necho "slickrails tests: 0 passed, 1 failed"; exit 1\n'
} > "$WORK/shard-red/tests/run.sh"
SLICKRAILS_TESTS_SHARD=1/1 sh "$WORK/shard-red/tests/run.sh" >/dev/null 2>&1; SEL_RC=$?
[ "$SEL_RC" -eq 1 ] \
  && ok "test selection: a red test inside a part makes the run red (exit 1)" \
  || fail "test selection: a red test inside a part makes the run red (exit 1, got $SEL_RC)"
# Which sections share a part depends on line counts, so a section that reads what another, unmarked section set
# only works by luck: a merge shifts the split and the part breaks in CI ($K17, $NODE_CI, ms_yaml; SLI-336).
# tests/section-deps.awk reads the suite once, without running it, and names every such use.
DEPS="$KIT_DIR/tests/section-deps.awk"
deps_of() { printf '%s\n' "$@" > "$WORK/deps-suite.sh"; awk -f "$DEPS" "$WORK/deps-suite.sh" 2>&1; }
DEPS_OUT="$(deps_of '# ---- sets ----' 'X=1' 'f() { :; }' '# ---- reads ----' 'echo "$X"' 'if f; then :; fi')"; DEPS_RC=$?
[ "$DEPS_RC" -eq 1 ] && case "$DEPS_OUT" in *"reads"*'uses $X, set only in: # ---- sets ----'*) true;; *) false;; esac \
  && case "$DEPS_OUT" in *"reads"*"calls f(), defined only in: # ---- sets ----"*) true;; *) false;; esac \
  && ok "test selection: a section that reads \$X or calls f() from another, unmarked section is named (exit 1)" \
  || fail "test selection: a section that reads \$X or calls f() from another, unmarked section is named (exit 1) ($DEPS_RC: $DEPS_OUT)"
DEPS_OUT="$(deps_of '# ---- sets ----' 'X=1' 'f() { :; }' '# ---- reads (needs the section above) ----' 'echo "${X}"' 'f')"; DEPS_RC=$?
[ "$DEPS_RC" -eq 0 ] && [ -z "$DEPS_OUT" ] \
  && ok "test selection: the same use is fine once the section says (needs the section above)" \
  || fail "test selection: the same use is fine once the section says (needs the section above) ($DEPS_RC: $DEPS_OUT)"
DEPS_OUT="$(deps_of 'X=0' 'mk() { Y=1; }' '# ---- sets ----' 'X=1' 'Y=2' '# ---- reads ----' 'mk' 'echo "$X $Y"' '# ---- done ----')"; DEPS_RC=$?
[ "$DEPS_RC" -eq 0 ] && [ -z "$DEPS_OUT" ] \
  && ok "test selection: what the head before the sections sets, or a head helper the section calls, is fine" \
  || fail "test selection: what the head before the sections sets, or a head helper the section calls, is fine ($DEPS_RC: $DEPS_OUT)"
DEPS_OUT="$(deps_of 'mk() { Y=1; }' '# ---- builds ----' 'mk' '# ---- reads ----' 'echo "$Y"')"; DEPS_RC=$?
[ "$DEPS_RC" -eq 1 ] && case "$DEPS_OUT" in *'uses $Y, set only in: # ---- builds ---- mk()'*) true;; *) false;; esac \
  && ok "test selection: a variable a head helper sets counts only where that helper is called (the \$K17 case)" \
  || fail "test selection: a variable a head helper sets counts only where that helper is called (the \$K17 case) ($DEPS_RC: $DEPS_OUT)"
# the fix for such a case is a helper in the head; what that helper reads or calls counts where it is called
DEPS_OUT="$(deps_of 'chk() { echo "$NC"; }' 'run() { blkfn; }' '# ---- a ----' 'NC=f' 'blkfn() { :; }' 'chk' 'run' \
  '# ---- b ----' 'chk' 'run')"; DEPS_RC=$?
[ "$DEPS_RC" -eq 1 ] && [ "$(printf '%s\n' "$DEPS_OUT" | wc -l)" -eq 2 ] \
  && case "$DEPS_OUT" in *'# ---- b ----'*'uses $NC, set only in: # ---- a ----'*) true;; *) false;; esac \
  && case "$DEPS_OUT" in *'# ---- b ----'*'calls blkfn(), defined only in: # ---- a ----'*) true;; *) false;; esac \
  && ok "test selection: a head helper that reads \$X or calls f() of a section counts in the section that calls it" \
  || fail "test selection: a head helper that reads \$X or calls f() of a section counts in the section that calls it ($DEPS_RC: $DEPS_OUT)"
# setting it later in the same section does not help the line that reads it first (common names like RC, *_OUT)
DEPS_OUT="$(deps_of '# ---- a ----' 'RC=1' '# ---- b ----' 'echo "$RC"' 'RC=2' '# ---- c ----' 'RC=3' 'echo "$RC"' \
  '# ---- d ----' 'show() {' '  echo "$RC"' '}' 'tell() { echo "$RC"; }' 'RC=4' 'show' 'tell')"; DEPS_RC=$?
[ "$DEPS_RC" -eq 1 ] && [ "$(printf '%s\n' "$DEPS_OUT" | wc -l)" -eq 1 ] \
  && case "$DEPS_OUT" in *'# ---- b ----'*'uses $RC before it sets it, set elsewhere only in:'*'# ---- a ----'*) true;; *) false;; esac \
  && ok "test selection: a section that reads \$X before it sets X itself is named, one that sets it first (or reads it in a function) is not" \
  || fail "test selection: a section that reads \$X before it sets X itself is named, one that sets it first (or reads it in a function) is not ($DEPS_RC: $DEPS_OUT)"
# not a use: text in '...', \$X, a quoted here-document, a comment; X=1 in front of a command sets nothing
DEPS_OUT="$(deps_of '# ---- sets ----' 'X=1' 'f() { :; }' 'Z=1 true' '# ---- reads ----' "echo '\$X f'" 'echo "\$X"' "cat <<'EOF'" '$X' 'f' 'EOF' \
  '# $X f' 'echo f "$Z"')"; DEPS_RC=$?
[ "$DEPS_RC" -eq 0 ] && [ -z "$DEPS_OUT" ] \
  && ok "test selection: quoted text, \\\$X, a quoted here-document, a comment and an argument named f are no uses" \
  || fail "test selection: quoted text, \\\$X, a quoted here-document, a comment and an argument named f are no uses ($DEPS_RC: $DEPS_OUT)"
DEPS_OUT="$(deps_of '# ---- sets ----' 'X=1' '# ---- reads ----' 'cat <<EOF' '$X' 'EOF' 'Y="$(cd / && echo "${X:-}")" true')"; DEPS_RC=$?
[ "$DEPS_RC" -eq 1 ] && [ "$(printf '%s\n' "$DEPS_OUT" | wc -l)" -eq 1 ] && case "$DEPS_OUT" in *'uses $X'*) true;; *) false;; esac \
  && ok "test selection: an unquoted here-document and \$(...) inside a value are read like sh reads them" \
  || fail "test selection: an unquoted here-document and \$(...) inside a value are read like sh reads them ($DEPS_RC: $DEPS_OUT)"
DEPS_OUT="$(awk -f "$DEPS" "$KIT_DIR/tests/run.sh" 2>&1)"; DEPS_RC=$?
[ "$DEPS_RC" -eq 0 ] && [ -z "$DEPS_OUT" ] \
  && ok "test selection: no section of this suite uses a variable or function only another, unmarked section sets" \
  || fail "test selection: no section of this suite uses a variable or function only another, unmarked section sets ($DEPS_RC: $(printf '%s\n' "$DEPS_OUT" | sort | head -5 | tr '\t\n' ' |'))"

# ---- the suite leaves the repository it lives in alone -------------------------------------------------------------
# The suite takes a snapshot of its own repository (local config, branch names, tags, HEAD) at the start and
# compares at the end: a test that commits, branches, tags or configures there makes the run red. Checked on a fake
# kit (a scratch repo as KIT_DIR), never on the real one: a section that writes into "its" repository, and one that does not.
LA_KIT="$WORK/leave-alone-kit"; mkdir -p "$LA_KIT/tests"
( cd "$LA_KIT" && git init -q && git config user.email t@t && git config user.name t && git commit -q --allow-empty -m base )
la_suite() { # <section body> -> exit code in LA_RC, output in LA_OUT
  { sed -n '1,/^SLICKRAILS_REVIEW=off; export SLICKRAILS_REVIEW$/p' "$KIT_DIR/tests/run.sh"
    sed -n '/^SLICKRAILS_REVIEW=off; export SLICKRAILS_REVIEW$/,/^# ---/p' "$KIT_DIR/tests/run.sh" | sed '1d;$d'
    printf '# ---- a section ----\n%s\nok "a section"\n' "$1"
    sed -n '/^# -* done -*$/,$p' "$KIT_DIR/tests/run.sh"
  } > "$LA_KIT/tests/run.sh"
  LA_OUT="$(cd "$LA_KIT" && SLICKRAILS_TESTS_KIT_DIR="$LA_KIT" sh "$LA_KIT/tests/run.sh" 2>&1)"; LA_RC=$?   # called from the repo root, like CI
}
la_suite ':'
[ "$LA_RC" -eq 0 ] \
  && ok "own repository: a run that leaves it alone stays green" \
  || fail "own repository: a run that leaves it alone stays green (exit $LA_RC: $(printf '%s' "$LA_OUT" | tail -3 | tr '\n' ' '))"
for LA_CASE in 'git -C "$KIT_DIR" branch leaked-branch "$(git -C "$KIT_DIR" commit-tree "HEAD^{tree}" -m leaked)"' \
               'git -C "$KIT_DIR" tag leaked-tag "$(git -C "$KIT_DIR" commit-tree "HEAD^{tree}" -m leaked-for-a-tag)"' \
               'git -C "$KIT_DIR" config remote.origin.pushurl /leaked/url' \
               'git -C "$KIT_DIR" commit -q --allow-empty -m leaked-commit'; do
  la_suite "$LA_CASE"
  [ "$LA_RC" -ne 0 ] && printf '%s' "$LA_OUT" | grep -q "^FAIL .*own repository" \
    && ok "own repository: a test that runs '$LA_CASE' there makes the run red" \
    || fail "own repository: a test that runs '$LA_CASE' there makes the run red (exit $LA_RC: $(printf '%s' "$LA_OUT" | tail -3 | tr '\n' ' '))"
done
# prevent, not only detect: git in the suite reaches local paths only, a push to https or ssh is refused before it
# leaves the machine (the check above reports a change afterwards; a push is already out by then)
for LA_URL in https://example.invalid/kit.git ssh://git@example.invalid/kit.git git@example.invalid:kit.git; do
  LA_PUSH="$(cd "$LA_KIT" && GIT_SSH_COMMAND=false git push "$LA_URL" HEAD:refs/heads/leaked 2>&1)" && LA_PUSH="pushed"
  case "$LA_PUSH" in *"transport '"*"' not allowed"*) ok "own repository: git in the suite refuses a push to $LA_URL" ;;
    *) fail "own repository: git in the suite refuses a push to $LA_URL ($(printf '%s' "$LA_PUSH" | tail -1))" ;; esac
done
# a new worktree whose branch gets a commit while the suite runs is another session's work, too (happened on the first
# evening: a branch from a freshly fetched main, committed on during a pre-push run)
la_suite 'git -C "$KIT_DIR" worktree add -q -b pr-elsewhere "$KIT_DIR/../la-other-wt" >/dev/null 2>&1
  git -C "$KIT_DIR/../la-other-wt" commit -q --allow-empty -m "work of another session"'
[ "$LA_RC" -eq 0 ] \
  && ok "own repository: a branch another worktree creates and commits on during the run does not turn it red" \
  || fail "own repository: a branch another worktree creates and commits on during the run does not turn it red (exit $LA_RC: $(printf '%s' "$LA_OUT" | grep 'own repository' | tr '\n' ' '))"
# what other worktrees of a shared repository do while the suite runs must not turn it red: a new worktree's branch
# on an existing commit, a tag on one, a deleted branch, a first `git push -u` (branch.<name>.* in the shared config),
# `git stash push` (the shared stash)
git -C "$LA_KIT" branch doomed-elsewhere
la_suite 'git -C "$KIT_DIR" branch -q -D doomed-elsewhere; git -C "$KIT_DIR" branch new-pr-elsewhere; git -C "$KIT_DIR" tag other-tag'
[ "$LA_RC" -eq 0 ] \
  && ok "own repository: branches and tags another worktree adds on existing commits or deletes do not turn the run red" \
  || fail "own repository: branches and tags another worktree adds on existing commits or deletes do not turn the run red (exit $LA_RC: $(printf '%s' "$LA_OUT" | grep 'own repository' | tr '\n' ' '))"
la_suite 'git -C "$KIT_DIR" config branch.elsewhere.remote origin; git -C "$KIT_DIR" config branch.elsewhere.merge refs/heads/elsewhere
  printf x > "$KIT_DIR/stash-me"; git -C "$KIT_DIR" add stash-me; git -C "$KIT_DIR" stash push -q -m "another session"'
[ "$LA_RC" -eq 0 ] \
  && ok "own repository: tracking config and a stash from another worktree do not turn the run red" \
  || fail "own repository: tracking config and a stash from another worktree do not turn the run red (exit $LA_RC: $(printf '%s' "$LA_OUT" | grep 'own repository' | tr '\n' ' '))"
# a kit without git (unpacked from an archive) has no repository to change: the check must stay green there
LA_GIT_KIT="$LA_KIT"; LA_KIT="$WORK/leave-alone-nogit"; mkdir -p "$LA_KIT/tests"
la_suite ':'
[ "$LA_RC" -eq 0 ] \
  && ok "own repository: a kit without git stays green" \
  || fail "own repository: a kit without git stays green (exit $LA_RC: $(printf '%s' "$LA_OUT" | grep 'own repository' | tr '\n' ' '))"
LA_KIT="$LA_GIT_KIT"
la_suite 'pwd > "$KIT_DIR/../la-where"'
[ "$(cat "$WORK/la-where" 2>/dev/null)" != "$(cd "$LA_KIT" && pwd)" ] && [ -s "$WORK/la-where" ] \
  && ok "own repository: the suite does not start in it (a test without its own repo works in a temp folder)" \
  || fail "own repository: the suite does not start in it (a test without its own repo works in a temp folder) ($(cat "$WORK/la-where" 2>/dev/null))"

# ------------------------------------------------------------ installer -----

new_repo node-repo
printf '{"name":"t","scripts":{"test":"node -e \\"console.log(1)\\""},"devDependencies":{"@playwright/test":"^1.0.0"}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ -f .slickrails/SLICKRAILS.md ] && [ -f .slickrails/config.sh ] && [ -f .githooks/pre-push ] \
  && [ -f .github/workflows/ci.yml ] && [ -f .github/workflows/pr-size.yml ] \
  && [ -f .github/workflows/smoke.yml ] && [ -f docs/features/_TEMPLATE.md ] \
  && [ -f .claude/settings.json ] \
  && ok "installer: node repo gets full file set" \
  || fail "installer: node repo gets full file set"

[ "$(git config core.hooksPath)" = ".githooks" ] \
  && ok "installer: core.hooksPath set" || fail "installer: core.hooksPath set"
grep -q '^CHECK_PREPUSH_REVIEW="0"' .slickrails/config.sh && ok "installer: SLICKRAILS_REVIEW=off leaves the local review off" \
  || fail "installer: SLICKRAILS_REVIEW=off leaves the local review off"


grep -q 'slickrails:start' CLAUDE.md && grep -q 'slickrails:start' AGENTS.md \
  && ok "installer: rules block in CLAUDE.md and AGENTS.md" \
  || fail "installer: rules block in CLAUDE.md and AGENTS.md"

BEFORE="$(find . -not -path './.git/*' | sort)"
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
AFTER="$(find . -not -path './.git/*' | sort)"
[ "$BEFORE" = "$AFTER" ] && ! ls ./*.slickrails-new >/dev/null 2>&1 \
  && ok "installer: second run is idempotent" || fail "installer: second run is idempotent"

# CODEOWNERS: placed fully commented out (nothing is enforced until the repo names real people), never over an existing one
[ -f .github/CODEOWNERS ] && ! grep -Eq '^[[:space:]]*[^#[:space:]]' .github/CODEOWNERS \
  && ok "installer: .github/CODEOWNERS is placed with every line commented out" || fail "installer: .github/CODEOWNERS is placed with every line commented out"
grep -q 'setup-check.sh' .github/workflows/ci.yml && [ -x .slickrails/setup-check.sh ] \
  && ok "installer: the CI workflow runs the slickrails setup check" || fail "installer: the CI workflow runs the slickrails setup check"
new_repo owners-repo
printf '{"name":"t"}' > package.json; printf '* @someone\n' > CODEOWNERS
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ ! -f .github/CODEOWNERS ] && [ "$(cat CODEOWNERS)" = "* @someone" ] \
  && ok "installer: an existing CODEOWNERS (repo root) is left alone, no second one" || fail "installer: an existing CODEOWNERS (repo root) is left alone, no second one"

# Dependabot lists only the ecosystems the repo has: an npm or pip entry with nothing to check runs red on every
# schedule (seen in slickfab, 2026-11-24). npm: package.json or a lockfile; pip: a Python dependency file;
# github-actions: files in .github/workflows/ (which the install itself puts there). All looked up in the repo root.
dep_ecos() { # the package-ecosystem entries of .github/dependabot.yml, space-separated in file order
  grep -E '^[[:space:]]*- package-ecosystem:' .github/dependabot.yml 2>/dev/null | sed 's/.*package-ecosystem:[[:space:]]*//' | tr '\n' ' '
}
dep_case() { # dep_case <description> <expected entries> <file>...: a new repo with these (empty) files, then init
  DC_DESC="$1"; DC_WANT="$2"; shift 2
  new_repo dependabot-repo
  for DC_F in "$@"; do mkdir -p "$(dirname "$DC_F")"; : > "$DC_F"; done
  [ -f package.json ] && printf '{"name":"t"}' > package.json
  sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  DC_GOT="$(dep_ecos)"
  [ "$DC_GOT" = "$DC_WANT" ] && ok "installer: dependabot.yml — $DC_DESC" || fail "installer: dependabot.yml — $DC_DESC (got: '$DC_GOT', wanted: '$DC_WANT')"
}
dep_case "a repo with only workflows gets github-actions only" "github-actions " .github/workflows/build.yml
dep_case "a Node repo (package.json) gets npm, no pip" "github-actions npm " package.json
dep_case "a pnpm lockfile alone counts as npm" "github-actions npm " pnpm-lock.yaml
dep_case "a yarn lockfile alone counts as npm" "github-actions npm " yarn.lock
dep_case "a bun lockfile alone counts as npm" "github-actions npm " bun.lock
dep_case "a Python repo (pyproject.toml) gets pip, no npm" "github-actions pip " pyproject.toml
dep_case "requirements-dev.txt counts as pip" "github-actions pip " requirements-dev.txt
dep_case "a Pipfile counts as pip" "github-actions pip " Pipfile
dep_case "uv.lock counts as pip" "github-actions pip " uv.lock
dep_case "poetry.lock counts as pip" "github-actions pip " poetry.lock
dep_case "a Node and Python repo gets both" "github-actions npm pip " package.json requirements.txt
dep_case "a package.json or requirements.txt below the root does not count" "github-actions " web/package.json api/requirements.txt
dep_case "a Go repo gets neither npm nor pip" "github-actions " go.mod
# init again over the old file (every ecosystem, as earlier versions placed it, recorded in the manifest): the
# variants are one template family, so the unedited old file is the kit's and is replaced by the fitting variant
dep_old_install() { # a repo as an earlier version left it: the full dependabot.yml, recorded in the manifest
  new_repo "$1"
  : > go.mod
  sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  cp "$KIT_DIR/templates/dependabot.yml" .github/dependabot.yml
  grep -v ' \.github/dependabot\.yml ' .slickrails/manifest > "$WORK/dep-manifest"
  printf '%s .github/dependabot.yml templates/dependabot.yml 1.6.0\n' "$(git hash-object .github/dependabot.yml)" >> "$WORK/dep-manifest"
  cp "$WORK/dep-manifest" .slickrails/manifest
}
dep_old_install dependabot-old-repo
DEP_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(dep_ecos)" = "github-actions " ] && [ ! -f .github/dependabot.yml.slickrails-new ] \
  && case "$DEP_OUT" in *".github/dependabot.yml updated"*) true;; *) false;; esac \
  && ok "installer: init again replaces an unedited old dependabot.yml with the fitting version (github-actions only)" \
  || fail "installer: init again replaces an unedited old dependabot.yml with the fitting version (got: '$(dep_ecos)', new: $(ls .github/dependabot.yml.slickrails-new 2>/dev/null))"
# ...but an old one edited by hand stays, the fitting version goes next to it, and the reason is the edit (the
# variant is the same template family, not "another template")
dep_old_install dependabot-old-edited-repo
printf '# my own line\n' >> .github/dependabot.yml
DEP_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
grep -q 'my own line' .github/dependabot.yml \
  && [ "$(grep -E '^[[:space:]]*- package-ecosystem:' .github/dependabot.yml.slickrails-new 2>/dev/null | sed 's/.*:[[:space:]]*//' | tr '\n' ' ')" = "github-actions " ] \
  && case "$DEP_OUT" in *".github/dependabot.yml was changed by you"*) true;; *) false;; esac \
  && ok "installer: an old dependabot.yml edited by hand stays, the fitting version lands as .slickrails-new ('changed by you')" \
  || fail "installer: an old dependabot.yml edited by hand stays, the fitting version lands as .slickrails-new ('changed by you')"
# a repo that grows a new ecosystem: the unedited variant it has is the kit's, so the next init swaps it for the
# fitting variant (actions.yml -> actions-npm.yml), without a .slickrails-new
new_repo dependabot-switch-repo
: > go.mod
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
DEP_BEFORE="$(dep_ecos)"
printf '{"name":"t"}' > package.json
DEP_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$DEP_BEFORE" = "github-actions " ] && [ "$(dep_ecos)" = "github-actions npm " ] && [ ! -f .github/dependabot.yml.slickrails-new ] \
  && case "$DEP_OUT" in *".github/dependabot.yml updated"*) true;; *) false;; esac \
  && ok "installer: a repo that adds package.json gets the npm variant on the next init, no .slickrails-new" \
  || fail "installer: a repo that adds package.json gets the npm variant on the next init (before: '$DEP_BEFORE', got: '$(dep_ecos)', new: $(ls .github/dependabot.yml.slickrails-new 2>/dev/null))"
# an edited dependabot.yml is never touched either
new_repo dependabot-edited-repo
printf '{"name":"t"}' > package.json
mkdir -p .github; printf 'version: 2\nupdates: []  # mine\n' > .github/dependabot.yml
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(cat .github/dependabot.yml)" = "$(printf 'version: 2\nupdates: []  # mine')" ] && [ -f .github/dependabot.yml.slickrails-new ] \
  && ok "installer: a dependabot.yml of the repo's own stays, the template goes next to it" \
  || fail "installer: a dependabot.yml of the repo's own stays, the template goes next to it"
# a repo that has every ecosystem keeps getting the full template: no .slickrails-new for an unchanged old file
new_repo dependabot-full-repo
printf '{"name":"t"}' > package.json; : > requirements.txt
sh "$KIT_DIR/install.sh" >/dev/null 2>&1; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
cmp -s "$KIT_DIR/templates/dependabot.yml" .github/dependabot.yml && [ ! -f .github/dependabot.yml.slickrails-new ] \
  && ok "installer: a Node and Python repo keeps the full dependabot.yml without a .slickrails-new" \
  || fail "installer: a Node and Python repo keeps the full dependabot.yml without a .slickrails-new"

# The setup check (CI): passes on a fresh install, fails when the guardrails are missing or check nothing
sc() { # sc <expected-exit> <description> [ENV=value...]
  SC_WANT="$1"; SC_DESC="$2"; shift 2
  SC_OUT="$(env "$@" sh .slickrails/setup-check.sh 2>&1)"; SC_RC=$?
  if [ "$SC_RC" -eq "$SC_WANT" ]; then ok "setup check: $SC_DESC"; else fail "setup check: $SC_DESC (exit $SC_RC: $(printf '%s' "$SC_OUT" | grep PROBLEM | head -2 | tr '\n' ' '))"; fi
}
new_repo setup-check-repo
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
sc 0 "a fresh install passes" X=1
cp .slickrails/config.sh "$WORK/sc-config.bak"
sed -E 's/^(CHECK_[A-Z_]+)=.*/\1=""/' "$WORK/sc-config.bak" > .slickrails/config.sh
sc 1 "a config.sh that checks nothing fails" X=1
case "$SC_OUT" in *"checks nothing"*) ok "setup check: ...and says that nothing is checked";; *) fail "setup check: ...and says that nothing is checked";; esac
printf "CHECK_TEST='npm test'\n" > .slickrails/config.sh
sc 0 "a single-quoted check counts" X=1
printf 'CHECK_TEST=""  # CHECK_TEST="npm test"\n' > .slickrails/config.sh
sc 1 "a check that is only in a comment does not count" X=1
cp "$WORK/sc-config.bak" .slickrails/config.sh
mv .githooks/pre-push "$WORK/sc-pre-push.bak"
sc 1 "a missing pre-push hook fails" X=1
sc 0 "SLICKRAILS_SETUP_CHECK=warn reports without failing" SLICKRAILS_SETUP_CHECK=warn
case "$SC_OUT" in *PROBLEM*"pre-push"*) ok "setup check: ...but still names the problem";; *) fail "setup check: ...but still names the problem";; esac
sc 0 "SLICKRAILS_SETUP_CHECK=off skips" SLICKRAILS_SETUP_CHECK=off
sc 1 "an unknown SLICKRAILS_SETUP_CHECK value checks with block" SLICKRAILS_SETUP_CHECK=maybe
mv "$WORK/sc-pre-push.bak" .githooks/pre-push
# SLI-324 B17: git skips a hook without the executable bit, silently (Git Bash decides by the #! line: not testable there)
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) printf 'SKIP  setup check: a hook without the executable bit (Git Bash has none)\n';;
  *) chmod -x .githooks/pre-push
     sc 1 "a pre-push hook without the executable bit fails" X=1
     case "$SC_OUT" in *PROBLEM*".githooks/pre-push"*"not executable"*) ok "setup check: ...and says it is not executable";; *) fail "setup check: ...and says it is not executable";; esac
     chmod +x .githooks/pre-push;;
esac
# every shell template the kit ships must parse: a quote in a comment inside an awk or sed program ends the program
# early, and the file then fails as a whole, at its first use in a project
SYN_BAD=""
for SYN_F in "$KIT_DIR"/templates/*.sh "$KIT_DIR"/templates/hooks/*; do
  [ -f "$SYN_F" ] || continue
  sh -n "$SYN_F" 2>/dev/null || SYN_BAD="$SYN_BAD ${SYN_F#"$KIT_DIR"/}"
done
[ -z "$SYN_BAD" ] && ok "templates: every shell template parses (sh -n)" \
  || fail "templates: every shell template parses (sh -n):$SYN_BAD"
# a config.sh the hooks cannot even read (a syntax error) checks nothing either; read as text it looked fine
printf 'CHECK_TEST="npm test"\nif then\n' > .slickrails/config.sh
sc 1 "a config.sh with a shell syntax error fails" X=1
case "$SC_OUT" in *PROBLEM*"config.sh"*"syntax"*) ok "setup check: ...and says it is a syntax error";; *) fail "setup check: ...and says it is a syntax error";; esac
cp "$WORK/sc-config.bak" .slickrails/config.sh
# an agent settings file the agent cannot parse (a merge conflict left in it) runs no hook, even if it names both scripts
cp .claude/settings.json "$WORK/sc-settings.bak"   # also for the checks below that run without node and python3
if command -v node >/dev/null 2>&1 || command -v python3 >/dev/null 2>&1; then
  mv .codex/hooks.json "$WORK/sc-codex.bak"
  printf '{"hooks":{\n<<<<<<< HEAD\n"Stop":"sh .slickrails/session-check.sh",\n=======\n"PreToolUse":"sh .slickrails/bash-guard.sh"\n>>>>>>> x\n}}\n' > .claude/settings.json
  sc 1 "an agent settings file that is no valid JSON does not count" X=1
  cat "$WORK/sc-settings.bak" "$WORK/sc-settings.bak" > .claude/settings.json
  sc 1 "an agent settings file with two JSON documents in it does not count" X=1
  mv "$WORK/sc-codex.bak" .codex/hooks.json
  sc 0 "...while the other agent's valid file still counts" X=1
  cp "$WORK/sc-settings.bak" .claude/settings.json
  sc 0 "a valid settings file counts" X=1
fi
# the JSON check runs in the checkout: python3 must not import a json.py from it, and NaN or Infinity is no JSON
# (jq reads both as numbers). Each parser alone: jq without node and python3, python3 without jq and node.
nojq_setup; SC_JQ="$WORK/sc-jq-only"; mkdir -p "$SC_JQ"
for F in "$NOJQ_BASE"/*; do case "${F##*/}" in python*) ;; *) cp "$F" "$SC_JQ/";; esac; done
SC_PARSERS=""
if command -v node >/dev/null 2>&1 || command -v python3 >/dev/null 2>&1; then SC_PARSERS="default"; fi
command -v jq >/dev/null 2>&1 && tool_launcher "$(command -v jq)" "$SC_JQ/jq"
[ -x "$NOJQ_BASE/python3" ] && "$NOJQ_BASE/python3" -c 1 >/dev/null 2>&1 && SC_PARSERS="$SC_PARSERS python3"
sc_path() { case "$1" in default) printf '%s' "$PATH";; python3) printf '%s' "$NOJQ_BASE";; esac; }
mv .codex/hooks.json "$WORK/sc-codex.bak"
case "$SC_PARSERS" in *python3*)
  printf 'open("%s/sc-json-ran", "w").write("ran")\n' "$WORK" > json.py; rm -f "$WORK/sc-json-ran"
  sc 0 "python3 alone reads the settings file with its own json, not a json.py in the checkout" PATH="$NOJQ_BASE"
  [ ! -f "$WORK/sc-json-ran" ] && ok "setup check: ...and the json.py in the checkout did not run" \
    || fail "setup check: ...and the json.py in the checkout did not run"
  rm -f json.py;;
esac
for SC_P in $SC_PARSERS; do
  for SC_BAD in NaN Infinity 01; do
    printf '{"n":%s,"h":%s}\n' "$SC_BAD" "$(cat "$WORK/sc-settings.bak")" > .claude/settings.json
    sc 1 "a settings file with $SC_BAD in it is no valid JSON ($SC_P)" PATH="$(sc_path "$SC_P")"
  done
  cp "$WORK/sc-settings.bak" .claude/settings.json
  sc 0 "...while the same file without it counts ($SC_P)" PATH="$(sc_path "$SC_P")"
done
# jq is no strict parser (it reads NaN, normalizes 01): without node and python3 the file is not judged, and it says so
printf '{"n":01,"h":%s}\n' "$(cat "$WORK/sc-settings.bak")" > .claude/settings.json
sc 0 "without node and python3 the settings file is not judged, jq or not" PATH="$SC_JQ"
case "$SC_OUT" in *"not checked"*"node or python3"*) ok "setup check: ...and it says the JSON was not checked";;
  *) fail "setup check: ...and it says the JSON was not checked ($SC_OUT)";; esac
cp "$WORK/sc-settings.bak" .claude/settings.json
mv "$WORK/sc-codex.bak" .codex/hooks.json
rm -f .claude/settings.json .codex/hooks.json
sc 1 "no agent session hooks fails" X=1
# a stack without a detectable check (Python without tests/): the installer says so at once, and CI fails until one is set
new_repo setup-empty-repo
touch requirements.txt
SE_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$SE_OUT" in *"checks nothing"*"setup"*"CI fails"*) ok "installer: a project without a detectable check is told that config.sh checks nothing and CI will fail";;
  *) fail "installer: a project without a detectable check is told that config.sh checks nothing and CI will fail";; esac
sc 1 "a fresh install without a detectable check fails (the installer said so)" X=1
case "$(sh "$KIT_DIR/install.sh" doctor 2>&1)" in *"no checks configured"*"setup check in CI fails"*) ok "doctor: an empty config.sh names the CI consequence too";; *) fail "doctor: an empty config.sh names the CI consequence too";; esac
# ---- stack and package manager detection (SLI-190) ----------------------------------------------------------
# a Python repo with a package.json only for Prettier is Python: pytest is the check, not an empty npm test
new_repo stack-py-helper-pkg
printf '{"name":"t","devDependencies":{"prettier":"^3.0.0"},"scripts":{"format":"prettier -w ."}}' > package.json
printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests
SD_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="python3 -m pytest -q"' ] && case "$SD_OUT" in *"Detected stack: python"*) true;; *) false;; esac \
  && ok "stack: a Python repo whose package.json has no test/typecheck script is Python (pytest)" \
  || fail "stack: a Python repo whose package.json has no test/typecheck script is Python (got $(cfg_line CHECK_TEST))"
# boundary: a package.json with a test script is a Node project next to Python with tests/: both are checked (SLI-304;
# before the stack adapters Node alone won). CI sets up both (SLI-306; before it kept Node's template and warned).
new_repo stack-py-node-tests
printf '{"name":"t","scripts":{"test":"vitest"}}' > package.json; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests
SD_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="python3 -m pytest -q && npm test --if-present"' ] \
  && case "$SD_OUT" in *"Detected stacks: python, node"*) true;; *) false;; esac \
  && ok "stack: Python with tests/ and a package.json with a test script are both checked" \
  || fail "stack: Python with tests/ and a package.json with a test script are both checked (got $(cfg_line CHECK_TEST))"
grep -q 'name: Install (python)' .github/workflows/ci.yml && grep -q 'name: Install (node)' .github/workflows/ci.yml \
  && case "$SD_OUT" in *"CI:"*) false;; *) true;; esac \
  && ok "stack: two stacks in the root get one ci.yml that sets up both, without a CI warning" \
  || fail "stack: two stacks in the root get one ci.yml that sets up both, without a CI warning ($(printf '%s' "$SD_OUT" | grep 'CI:'))"
# requirements-dev.txt alone marks Python too; a package.json that is not valid JSON has no scripts
new_repo stack-py-reqs-dev
printf '{"name":"t",' > package.json; printf 'pytest\n' > requirements-dev.txt; mkdir tests
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="python3 -m pytest -q"' ] \
  && ok "stack: requirements-dev.txt with a broken helper package.json is Python" || fail "stack: requirements-dev.txt with a broken helper package.json is Python (got $(cfg_line CHECK_TEST))"
# package manager: the packageManager field decides, not which lockfile the installer happens to look at last
new_repo pm-field-pnpm
printf '{\n  "name": "t",\n  "packageManager": "pnpm@10.32.1",\n  "scripts": {"test": "vitest"}\n}\n' > package.json
: > pnpm-lock.yaml; : > bun.lockb
PM_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="pnpm run --if-present test"' ] \
  && ok "pm: packageManager pnpm@… wins over a bun.lockb next to pnpm-lock.yaml" || fail "pm: packageManager pnpm@… wins over a bun.lockb next to pnpm-lock.yaml (got $(cfg_line CHECK_TEST))"
case "$PM_OUT" in *"several lockfiles"*) fail "pm: no lockfile warning when packageManager decides";; *) ok "pm: no lockfile warning when packageManager decides";; esac
# several lockfiles without packageManager: a choice is made (bun, as before) and said, with both lockfiles named
new_repo pm-two-locks
printf '{"name":"t","scripts":{"test":"vitest"}}' > package.json; : > pnpm-lock.yaml; : > bun.lockb
PM_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$PM_OUT" in *"several lockfiles (pnpm-lock.yaml, bun.lockb)"*"using bun"*"packageManager"*) ok "pm: several lockfiles without packageManager are warned about, with the choice";;
  *) fail "pm: several lockfiles without packageManager are warned about, with the choice ($(printf '%s' "$PM_OUT" | grep -i lockfile))";; esac
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="bun run test"' ] && ok "pm: ...and the warned choice is what config.sh gets" || fail "pm: ...and the warned choice is what config.sh gets (got $(cfg_line CHECK_TEST))"
# one lockfile: no warning
new_repo pm-one-lock
printf '{"name":"t","scripts":{"test":"vitest"}}' > package.json; : > yarn.lock
case "$(sh "$KIT_DIR/install.sh" 2>&1)" in *"several lockfiles"*) fail "pm: a single lockfile is no warning";; *"Package manager: yarn"*) ok "pm: a single lockfile is no warning";; *) fail "pm: a single lockfile is no warning (no 'Package manager: yarn')";; esac
# packageManager npm overrides a bun lockfile too; an unknown value is said and ignored (the lockfile decides)
new_repo pm-field-npm
printf '{"name":"t","packageManager":"npm@10.9.0","scripts":{"test":"vitest"}}' > package.json; : > bun.lockb
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="npm test --if-present"' ] && ok "pm: packageManager npm@… wins over bun.lockb" || fail "pm: packageManager npm@… wins over bun.lockb (got $(cfg_line CHECK_TEST))"
new_repo pm-field-unknown
printf '{"name":"t","packageManager":"deno@2.0.0","scripts":{"test":"vitest"}}' > package.json; : > pnpm-lock.yaml
PM_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$PM_OUT" in *'packageManager "deno"'*"ignored"*) ok "pm: an unknown packageManager is named and ignored";; *) fail "pm: an unknown packageManager is named and ignored";; esac
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="pnpm run --if-present test"' ] && ok "pm: ...the lockfile decides then" || fail "pm: ...the lockfile decides then (got $(cfg_line CHECK_TEST))"
# an unknown packageManager next to several lockfiles: the lockfile warning does not claim the field is missing
new_repo pm-field-unknown-two-locks
printf '{"name":"t","packageManager":"deno@2","scripts":{"test":"vitest"}}' > package.json; : > yarn.lock; : > bun.lockb
PM_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$PM_OUT" in *"no packageManager"*) fail "pm: an unknown packageManager with several lockfiles is not called missing";;
  *"several lockfiles (yarn.lock, bun.lockb)"*"no usable packageManager"*"using bun"*) ok "pm: an unknown packageManager with several lockfiles is not called missing";;
  *) fail "pm: an unknown packageManager with several lockfiles is not called missing ($(printf '%s' "$PM_OUT" | grep -i lockfile))";; esac
# yarn/bun with a typecheck but no test script: CHECK_TEST stays empty, and the installer says so like doctor does
new_repo pm-yarn-typecheck-only
printf '{"name":"t","scripts":{"typecheck":"tsc --noEmit"}}' > package.json; : > yarn.lock
TO_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TYPECHECK)" = 'CHECK_TYPECHECK="yarn run typecheck"' ] && [ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST=""' ] \
  && ok "pm: yarn with only a typecheck script gets the typecheck and an empty CHECK_TEST" \
  || fail "pm: yarn with only a typecheck script gets the typecheck and an empty CHECK_TEST (got $(cfg_line CHECK_TEST))"
case "$TO_OUT" in *"CHECK_TEST"*"empty"*"checks nothing"*) ok "installer: an empty CHECK_TEST next to a typecheck is warned about at once";;
  *) fail "installer: an empty CHECK_TEST next to a typecheck is warned about at once";; esac
case "$(sh "$KIT_DIR/install.sh" doctor 2>&1)" in *"PROBLEM  CHECK_TEST"*) ok "doctor: ...and names the same problem afterwards";; *) fail "doctor: ...and names the same problem afterwards";; esac
# an existing config.sh is never rewritten, even when the detection would now choose differently (an install whose
# set-up is unknown gets only the record of its stacks added, SLI-304)
cd "$WORK/stack-py-helper-pkg"
printf 'CHECK_TEST="npm run my-own"\n' > .slickrails/config.sh; cp .slickrails/config.sh "$WORK/own-config"
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(grep -v '^SLICKRAILS_STACKS=\|^# The stacks init' .slickrails/config.sh)" = "$(cat "$WORK/own-config")" ] \
  && ok "stack: an existing config.sh is left as it is on a rerun" || fail "stack: an existing config.sh is left as it is on a rerun"
cp "$WORK/own-config" .slickrails/config.sh
# doctor: a CHECK_TEST that checks nothing is a problem (exit 1), not a note from the day of the install
DOC_BASE="$(cat "$WORK/own-config")"
printf 'CHECK_TYPECHECK="tsc --noEmit"\nCHECK_TEST=""\n' > .slickrails/config.sh
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
case "$DOC_OUT" in *"PROBLEM  CHECK_TEST"*"checks nothing"*) [ "$DOC_RC" -ne 0 ] && ok "doctor: an empty CHECK_TEST next to a typecheck is a problem (exit $DOC_RC)" || fail "doctor: an empty CHECK_TEST next to a typecheck is a problem (exit 0)";;
  *) fail "doctor: an empty CHECK_TEST next to a typecheck is a problem ($(printf '%s' "$DOC_OUT" | grep -i check | head -3 | tr '\n' ' '))";; esac
printf 'CHECK_TYPECHECK=""\nCHECK_TEST=""\n' > .slickrails/config.sh
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
case "$DOC_OUT" in *"PROBLEM  no checks configured"*) [ "$DOC_RC" -ne 0 ] && ok "doctor: a config.sh without any check is a problem (exit $DOC_RC)" || fail "doctor: a config.sh without any check is a problem (exit 0)";;
  *) fail "doctor: a config.sh without any check is a problem";; esac
printf '%s\n' "$DOC_BASE" > .slickrails/config.sh
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
case "$DOC_OUT" in *"CHECK_TEST"*"checks nothing"*|*"no checks configured"*) fail "doctor: a set CHECK_TEST is not called empty";;
  *"defines checks"*) [ "$DOC_RC" -eq 0 ] && ok "doctor: a set CHECK_TEST is not called empty (exit 0)" || fail "doctor: a set CHECK_TEST is not called empty (exit $DOC_RC)";;
  *) fail "doctor: a set CHECK_TEST is not called empty (no 'defines checks')";; esac

# Update path: a file that is still what an earlier install placed is replaced by the kit's version; an edited one is not
grep -q '^# slickrails ' .slickrails/manifest && grep -q ' .githooks/pre-push templates/hooks/pre-push [0-9]' .slickrails/manifest \
  && ok "installer: writes .slickrails/manifest (what it placed)" || fail "installer: writes .slickrails/manifest (what it placed)"
printf '#!/bin/sh\n# an older kit version\n' > .githooks/pre-push
OLD_HASH="$(git hash-object .githooks/pre-push)"
awk -v h="$OLD_HASH" '$2 == ".githooks/pre-push" { print h, $2, $3; next } { print }' .slickrails/manifest > "$WORK/manifest.tmp" && cat "$WORK/manifest.tmp" > .slickrails/manifest
printf '\n# my own line\n' >> .githooks/commit-msg
UP_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$UP_OUT" in *".githooks/pre-push updated"*) true;; *) false;; esac \
  && cmp -s .githooks/pre-push "$KIT_DIR/templates/hooks/pre-push" && [ -x .githooks/pre-push ] && [ ! -e .githooks/pre-push.slickrails-new ] \
  && ok "installer: a file unchanged since the last install is updated in place (still executable)" || fail "installer: a file unchanged since the last install is updated in place"
grep -q 'my own line' .githooks/commit-msg && [ -f .githooks/commit-msg.slickrails-new ] \
  && case "$UP_OUT" in *".githooks/commit-msg was changed by you"*) true;; *) false;; esac \
  && ok "installer: an edited file is kept, the new version lands next to it" || fail "installer: an edited file is kept, the new version lands next to it"
rm -f .githooks/commit-msg.slickrails-new; cp "$KIT_DIR/templates/hooks/commit-msg" .githooks/commit-msg
# another template for the same file (here: the language) is not an update — the unedited German rulebook stays
new_repo lang-keep-repo
printf '{"name":"t"}' > package.json
sh "$KIT_DIR/install.sh" --lang de >/dev/null 2>&1
cp .slickrails/SLICKRAILS.md "$WORK/rulebook.de"
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
cmp -s .slickrails/SLICKRAILS.md "$WORK/rulebook.de" && [ -f .slickrails/SLICKRAILS.md.slickrails-new ] \
  && ok "installer: a rerun in another language does not replace the unedited files of the first one" || fail "installer: a rerun in another language does not replace the unedited files of the first one"
# Upgrade from a release before the manifest (1.4.0, 1.5.0): installed from the release tag (unpacked into this run's
# temporary folder), then init from here — every file nobody edited is replaced, none gets a .slickrails-new; ci.yml
# too: its one-stack template ci-node.yml is another file than the piece it is put together from now (SLI-329), but
# all CI templates are one family, so the unedited one of a release is the kit's and is replaced (SLI-328)
if [ -z "$(git -C "$KIT_DIR" tag -l 'v1.4.0' 'v1.5.0')" ]; then
  fail "installer: upgrade from 1.4.0/1.5.0 — needs the kit's release tags (git fetch --tags)"
else
  for OLD in v1.4.0 v1.5.0; do
    OLD_KIT="$WORK/kit-$OLD"; mkdir -p "$OLD_KIT"; git -C "$KIT_DIR" archive "$OLD" | tar -x -C "$OLD_KIT"
    new_repo "upgrade-from-$OLD"
    printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
    sh "$OLD_KIT/install.sh" >/dev/null 2>&1
    UPG_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
    UPG_NEW="$(find . -name '*.slickrails-new' -not -path './.git/*' | tr '\n' ' ')"
    [ -z "$UPG_NEW" ] && cmp -s .githooks/pre-push "$KIT_DIR/templates/hooks/pre-push" \
      && cmp -s .slickrails/bash-guard.sh "$KIT_DIR/templates/bash-guard.sh" \
      && ok "installer: upgrade from $OLD replaces every unedited kit file (no .slickrails-new)" \
      || fail "installer: upgrade from $OLD replaces every unedited kit file (left: $UPG_NEW)"
    ci_for node && case "$UPG_OUT" in *".github/workflows/ci.yml updated (it was the unchanged file of slickrails ${OLD#v})"*) true;; *) false;; esac \
      && case "$UPG_OUT" in *"ci.yml"*"another template"*|*"ci.yml: origin unknown"*) false;; *) true;; esac \
      && ok "installer: upgrade from $OLD (no manifest) replaces the unedited one-stack ci.yml with the one put together now, and says so" \
      || fail "installer: upgrade from $OLD (no manifest) replaces the unedited one-stack ci.yml ($(printf '%s' "$UPG_OUT" | grep 'ci.yml'))"
    # an update ends with what happened to the kit files, not with the first-install text
    case "$UPG_OUT" in *"Updated to slickrails"*"replaced"*"0 kept"*"0 open"*) true;; *) false;; esac \
      && case "$UPG_OUT" in *"Install slickrails"*) false;; *) true;; esac \
      && ok "installer: an update from $OLD ends with its own summary (replaced / kept / open)" \
      || fail "installer: an update from $OLD ends with its own summary (replaced / kept / open)"
  done
  # Windows (core.autocrlf=true): the kit's checkout and the project's files have CRLF line ends. An unedited file is
  # still recognised (git hash-object hashes it as committed), and the release read from the list carries no CR
  CRLF_KIT="$WORK/kit-crlf"; mkdir -p "$CRLF_KIT"
  (cd "$KIT_DIR" && git ls-files | tar -cf - -T -) | tar -xf - -C "$CRLF_KIT"
  awk '{ printf "%s\r\n", $0 }' "$KIT_DIR/templates/release-hashes" > "$CRLF_KIT/templates/release-hashes"
  new_repo upgrade-crlf
  git config core.autocrlf true
  printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
  sh "$WORK/kit-v1.4.0/install.sh" >/dev/null 2>&1
  awk '{ printf "%s\r\n", $0 }' .slickrails/SLICKRAILS.md > crlf.tmp && mv crlf.tmp .slickrails/SLICKRAILS.md
  UPG_OUT="$(sh "$CRLF_KIT/install.sh" 2>&1)"
  [ ! -f .slickrails/SLICKRAILS.md.slickrails-new ] \
    && case "$UPG_OUT" in *".slickrails/SLICKRAILS.md updated (it was the unchanged file of slickrails 1.4.0)"*) true;; *) false;; esac \
    && ok "installer: on a CRLF checkout (Windows) an unedited file of 1.4.0 is replaced, and the release is named cleanly" \
    || fail "installer: on a CRLF checkout (Windows) an unedited file of 1.4.0 is replaced, and the release is named cleanly"
  # an edited file from such an install is kept; without a manifest nobody knows who changed it, and the message says so
  new_repo upgrade-edited
  printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
  sh "$WORK/kit-v1.4.0/install.sh" >/dev/null 2>&1
  printf '\n# my own line\n' >> .slickrails/ai-review.sh
  UPG_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
  grep -q 'my own line' .slickrails/ai-review.sh && [ -f .slickrails/ai-review.sh.slickrails-new ] \
    && case "$UPG_OUT" in *"ai-review.sh: origin unknown"*) true;; *) false;; esac \
    && case "$UPG_OUT" in *"ai-review.sh"*"changed by you"*) false;; *) true;; esac \
    && ok "installer: an edited file from an install without manifest is kept, and called 'origin unknown'" \
    || fail "installer: an edited file from an install without manifest is kept, and called 'origin unknown'"
  case "$UPG_OUT" in *"Updated to slickrails"*"1 kept"*"1 open"*".slickrails/ai-review.sh"*"diff"*) true;; *) false;; esac \
    && ok "installer: the update summary counts the kept file, lists the open .slickrails-new and the next step" \
    || fail "installer: the update summary counts the kept file, lists the open .slickrails-new and the next step"
  # the manifest names the kit version only for files that have it: the replaced hook yes, the kept edited file no
  KIT_V="$(cat "$KIT_DIR/VERSION")"
  grep -q "^[0-9a-f]* .githooks/pre-push templates/hooks/pre-push $KIT_V\$" .slickrails/manifest \
    && ! grep -q " .slickrails/ai-review.sh .* $KIT_V\$" .slickrails/manifest \
    && ok "installer: the manifest records the kit version only for files that are on it" \
    || fail "installer: the manifest records the kit version only for files that are on it ($(grep -c . .slickrails/manifest) lines)"
  # an open .slickrails-new is said by doctor and status, with the next step; a repo without one hears nothing of it
  DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; ST_OUT="$(sh "$KIT_DIR/scripts/status.sh" 2>&1)"
  case "$DOC_OUT" in *"WARN     1 open .slickrails-new"*".slickrails/ai-review.sh"*"diff "*"mv "*"rm "*) true;; *) false;; esac \
    && ok "doctor: counts the open .slickrails-new and names the next step" || fail "doctor: counts the open .slickrails-new and names the next step"
  case "$ST_OUT" in *"1 open .slickrails-new"*"diff"*) true;; *) false;; esac \
    && ok "status: counts the open .slickrails-new and names the next step" || fail "status: counts the open .slickrails-new and names the next step"
  # ...and does not go into the repository with the next `git add -A`; a rerun adds the ignore line only once
  git add -A
  sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  [ -z "$(git ls-files '*.slickrails-new')" ] && [ "$(grep -cx '\*\.slickrails-new' .gitignore)" = "1" ] \
    && ok "installer: .slickrails-new files are git-ignored (once), git add -A leaves them out" \
    || fail "installer: .slickrails-new files are git-ignored (once), git add -A leaves them out"
  new_repo gitignore-no-newline
  printf '.env\nnode_modules' > .gitignore
  FIRST_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
  case "$FIRST_OUT" in *"Updated to slickrails"*) false;; *"Install slickrails"*) true;; *) false;; esac \
    && ok "installer: a first install still ends with the first-install steps, not the update summary" \
    || fail "installer: a first install still ends with the first-install steps, not the update summary"
  grep -qx 'node_modules' .gitignore && grep -qx '\*\.slickrails-new' .gitignore \
    && ok "installer: a .gitignore without a final newline keeps its last line intact" \
    || fail "installer: a .gitignore without a final newline keeps its last line intact"
  # an edited one-stack ci.yml of 1.4.0 (one line) is kept: the kit's new one goes next to it, the message says why
  new_repo upgrade-ci-edited
  printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
  sh "$WORK/kit-v1.4.0/install.sh" >/dev/null 2>&1
  sed 's/^name: .*/name: our CI/' .github/workflows/ci.yml > ci.tmp && cat ci.tmp > .github/workflows/ci.yml && rm ci.tmp
  UPG_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
  grep -qx 'name: our CI' .github/workflows/ci.yml && ci_for node .github/workflows/ci.yml.slickrails-new \
    && case "$UPG_OUT" in *".github/workflows/ci.yml: origin unknown"*"edited"*"ci.yml.slickrails-new"*) true;; *) false;; esac \
    && ok "installer: an edited one-stack ci.yml from 1.4.0 (no manifest) is kept, the new one goes next to it, the message says 'edited'" \
    || fail "installer: an edited one-stack ci.yml from 1.4.0 (no manifest) is kept ($(printf '%s' "$UPG_OUT" | grep 'ci.yml'))"
  cd "$WORK/upgrade-from-v1.5.0"
  case "$(sh "$KIT_DIR/install.sh" doctor 2>&1; sh "$KIT_DIR/scripts/status.sh" 2>&1)" in *"slickrails-new"*) false;; *) true;; esac \
    && ok "doctor/status: nothing said about .slickrails-new when there is none" || fail "doctor/status: nothing said about .slickrails-new when there is none"
  # the shipped list is what the release tags hold: generated, never edited by hand (line ends aside: a Windows
  # checkout of the kit has CRLF, the generator writes LF)
  tr -d '\r' < "$KIT_DIR/templates/release-hashes" > "$WORK/release-hashes.lf"
  sh "$KIT_DIR/scripts/release-hashes.sh" 2>/dev/null | cmp -s - "$WORK/release-hashes.lf" \
    && ok "templates/release-hashes is generated from the release tags (sh scripts/release-hashes.sh)" \
    || fail "templates/release-hashes is generated from the release tags — out of date: sh scripts/release-hashes.sh > templates/release-hashes"
fi
new_repo prep-repo
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
# an agent's first tool call in a fresh clone switches the hooks on; another hook manager's path is left alone
git config --unset core.hooksPath
# (says so as hook JSON on stdout, SLI-334: stderr of a hook that exits 0 reaches neither the agent nor the human)
AG_OUT="$(printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}' | sh .slickrails/bash-guard.sh 2>/dev/null)"
[ "$(git config core.hooksPath)" = ".githooks" ] && guard_hint "$AG_OUT" "switched on (core.hooksPath = .githooks)" \
  && ok "bash-guard: the first tool call in a fresh clone switches the git hooks on, and says so (hook JSON)" \
  || fail "bash-guard: the first tool call in a fresh clone switches the git hooks on, and says so (hook JSON) (stdout [$AG_OUT])"
git config --unset core.hooksPath
AG_ERR="$(printf '{"tool_name":"Bash","tool_input":{"command":"git commit --no-verify -m x"}}' | sh .slickrails/bash-guard.sh 2>&1 >/dev/null)"; AG_RC=$?
[ "$AG_RC" -eq 2 ] && [ "$(git config core.hooksPath)" = ".githooks" ] && case "$AG_ERR" in *"blocked"*"switched on"*) true;; *) false;; esac \
  && ok "bash-guard: a blocked first call switches the hooks on too, the note rides along with the block reason" \
  || fail "bash-guard: a blocked first call switches the hooks on too, the note rides along with the block reason (rc $AG_RC: [$AG_ERR])"
git config core.hooksPath .husky
printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}' | sh .slickrails/bash-guard.sh >/dev/null 2>&1
[ "$(git config core.hooksPath)" = ".husky" ] && ok "bash-guard: another hook manager's core.hooksPath is left alone" || fail "bash-guard: another hook manager's core.hooksPath is left alone"
git config core.hooksPath .githooks
# a foreign repository with a .githooks folder that the agent entered: its hooks are never switched on
GUARD_OWN="$(pwd)/.slickrails/bash-guard.sh"
new_repo foreign-hooks-repo
mkdir .githooks; printf '#!/bin/sh\necho not-reviewed\n' > .githooks/pre-commit
printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}' | sh "$GUARD_OWN" >/dev/null 2>&1
[ -z "$(git config core.hooksPath)" ] && ok "bash-guard: a foreign repository's .githooks are not switched on" || fail "bash-guard: a foreign repository's .githooks are not switched on"

new_repo py-repo
touch requirements.txt; mkdir -p tests
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q 'pytest' .slickrails/config.sh \
  && ok "installer: python stack detected" || fail "installer: python stack detected"

new_repo lang-repo
printf '{"name":"t"}' > package.json
sh "$KIT_DIR/install.sh" --lang de . >/dev/null 2>&1
grep -q 'verbindlich' CLAUDE.md \
  && ok "installer: --lang de installs German rules block" \
  || fail "installer: --lang de installs German rules block"

new_repo go-repo
printf 'module example.com/t\n' > go.mod
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q 'go test' .slickrails/config.sh && grep -q 'setup-go' .github/workflows/ci.yml \
  && ok "installer: go stack detected (config + ci)" || fail "installer: go stack detected (config + ci)"

new_repo rust-repo
printf '[package]\nname = "t"\n' > Cargo.toml
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q 'cargo test' .slickrails/config.sh \
  && ok "installer: rust stack detected" || fail "installer: rust stack detected"

new_repo pnpm-repo
printf '{"name":"t","scripts":{"test":"node -e \\"console.log(1)\\""}}' > package.json
touch pnpm-lock.yaml
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q 'pnpm run --if-present test' .slickrails/config.sh \
  && ok "installer: pnpm detected from lockfile" || fail "installer: pnpm detected from lockfile"

# setup follows what the user has: a local claude or codex turns the pre-push review on with that CLI (no API key)
RDET="$WORK/review-detect"; mkdir -p "$RDET/claude-only" "$RDET/codex-only" "$RDET/both" "$RDET/tb"
P="$(command -v git)" && printf '#!/bin/sh\nexec "%s" "$@"\n' "$P" > "$RDET/tb/git" && chmod +x "$RDET/tb/git"
for D in claude-only both; do printf '#!/bin/sh\nexit 0\n' > "$RDET/$D/claude"; chmod +x "$RDET/$D/claude"; done
for D in codex-only both; do printf '#!/bin/sh\nexit 0\n' > "$RDET/$D/codex"; chmod +x "$RDET/$D/codex"; done
review_detect() { # <description> <stub-dir|none> <want CHECK_PREPUSH_REVIEW> <want REVIEW_CLI> [installer args...]
  RD_D="$1"; RD_P="$RDET/$2"; RD_C="$3"; RD_W="$4"; shift 4
  new_repo "review-detect-$RD_C-$RD_W-$#"
  env SLICKRAILS_REVIEW=auto SLICKRAILS_CODEX_APP=/nonexistent PATH="$RD_P:$RDET/tb:/usr/bin:/bin" sh "$KIT_DIR/install.sh" "$@" >"$WORK/rd.out" 2>&1
  if grep -q "^CHECK_PREPUSH_REVIEW=\"$RD_C\"" .slickrails/config.sh && grep -q "^REVIEW_CLI=\"$RD_W\"" .slickrails/config.sh; then ok "installer: $RD_D"
  else fail "installer: $RD_D ($(grep -E '^(CHECK_PREPUSH_REVIEW|REVIEW_CLI)=' .slickrails/config.sh | tr '\n' ' '))"; fi
}
review_detect "a local claude turns the pre-push review on with claude" claude-only 1 claude
grep -E '^\| 6 \|' .slickrails/STATUS.md | grep -q '☑' && ok "installer: with the local review on, the AI-review rule counts as in place" \
  || fail "installer: with the local review on, the AI-review rule counts as in place ($(grep -E '^\| 6 \|' .slickrails/STATUS.md))"
review_detect "a local codex turns it on with codex"                    codex-only  1 codex
review_detect "with both, --agent codex picks codex"                    both        1 codex --agent codex
review_detect "with both, the default picks claude"                     both        1 claude
review_detect "without either it stays off"                             none        0 auto
grep -q "no claude or codex CLI" "$WORK/rd.out" && ok "installer: says when no reviewer CLI was found" || fail "installer: says when no reviewer CLI was found"
review_detect "--review off wins over a found CLI"                      claude-only 0 auto --review off
DOC_OUT="$(env PATH="$RDET/claude-only:$RDET/tb:/usr/bin:/bin" sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$DOC_OUT" in *"local AI review before push is off, but the claude CLI is here"*) ok "doctor: an off review with a local claude is pointed out";; *) fail "doctor: an off review with a local claude is pointed out";; esac

# bundled: the kit's own files live under .slickrails/, nothing of it in the project root except the rules block
new_repo bundle-fresh-repo
sh "$KIT_DIR/install.sh" > "$WORK/inst.out" 2>&1
if [ -f .slickrails/SLICKRAILS.md ] && [ -f .slickrails/STATUS.md ] && [ ! -e SLICKRAILS.md ] && [ ! -e SLICKRAILS-STATUS.md ] && [ ! -e scripts ]; then
  ok "installer: rulebook and status live in .slickrails/, no root files, no scripts/ folder"
else fail "installer: rulebook and status live in .slickrails/, no root files, no scripts/ folder ($(ls | tr '\n' ' '))"; fi
grep -q '\.slickrails/SLICKRAILS\.md' CLAUDE.md && grep -q '\.slickrails/STATUS\.md' AGENTS.md \
  && ok "installer: the agent rules block points at the bundled files" || fail "installer: the agent rules block points at the bundled files"
# quiet by default: a summary, not one line per file; the next steps fit the repo (no remote: no branch protection)
grep -q '+ .githooks/pre-commit' "$WORK/inst.out" && fail "installer: no line per file by default" || ok "installer: no line per file by default"
grep -Eq 'files added' "$WORK/inst.out" && ok "installer: says how many files it added" || fail "installer: says how many files it added"
grep -q 'slickrails protect' "$WORK/inst.out" && fail "installer: no branch-protection step without a GitHub remote" || ok "installer: no branch-protection step without a GitHub remote"
new_repo bundle-github-repo
git remote add origin https://github.com/example/app.git
sh "$KIT_DIR/install.sh" --verbose > "$WORK/inst.out" 2>&1
grep -q '+ .githooks/pre-commit' "$WORK/inst.out" && ok "installer: --verbose lists every file" || fail "installer: --verbose lists every file"
grep -q 'slickrails protect' "$WORK/inst.out" && ok "installer: with a GitHub remote the branch-protection step is shown" || fail "installer: with a GitHub remote the branch-protection step is shown"
# an older install is moved, not duplicated: the user's edits survive, an untouched protection script goes away
new_repo bundle-migrate-repo
printf 'my rulebook edits\n' > SLICKRAILS.md; printf 'my status notes\n' > SLICKRAILS-STATUS.md
# the rules block and the CI workflow an older install wrote, with the old paths
printf '<!-- slickrails:start -->\nThis repo follows the slickrails standard (see `SLICKRAILS.md`).\n- Track gaps in `SLICKRAILS-STATUS.md`.\n<!-- slickrails:end -->\n' > CLAUDE.md
cp CLAUDE.md AGENTS.md; mkdir -p .github/workflows; printf 'run: echo "record this as a gap in SLICKRAILS-STATUS.md."\n' > .github/workflows/ci.yml
mkdir scripts; cp "$KIT_DIR/scripts/setup-branch-protection.sh" scripts/
sh "$KIT_DIR/install.sh" > "$WORK/inst.out" 2>&1
if grep -q 'my rulebook edits' .slickrails/SLICKRAILS.md && grep -q 'my status notes' .slickrails/STATUS.md && [ ! -e SLICKRAILS.md ] && [ ! -e SLICKRAILS-STATUS.md ] && [ ! -e scripts ]; then
  ok "installer: an older install's root files move into .slickrails/ with their edits, the unchanged script goes"
else fail "installer: an older install's root files move into .slickrails/ with their edits, the unchanged script goes ($(ls | tr '\n' ' '))"; fi
grep -q 'moved SLICKRAILS.md' "$WORK/inst.out" && ok "installer: says what it moved" || fail "installer: says what it moved"
# the agents and CI must find the moved files (found by the real claude review, 2026-10-29)
if grep -q '`.slickrails/SLICKRAILS.md`' CLAUDE.md && grep -q '`.slickrails/STATUS.md`' AGENTS.md && grep -q '.slickrails/STATUS.md' .github/workflows/ci.yml \
   && ! grep -Eq '(^|[^/])SLICKRAILS-STATUS\.md|`SLICKRAILS\.md`' CLAUDE.md AGENTS.md .github/workflows/ci.yml; then
  ok "installer: the rules block and the CI workflow point at the moved files"
else fail "installer: the rules block and the CI workflow point at the moved files ($(grep -h 'SLICKRAILS' CLAUDE.md .github/workflows/ci.yml | tr '\n' ' '))"; fi
new_repo bundle-edited-script-repo
mkdir scripts; printf '#!/bin/sh\necho my own protection\n' > scripts/setup-branch-protection.sh
sh "$KIT_DIR/install.sh" > "$WORK/inst.out" 2>&1
[ -f scripts/setup-branch-protection.sh ] && grep -q 'no longer needed' "$WORK/inst.out" \
  && ok "installer: an edited protection script stays, with a note" || fail "installer: an edited protection script stays, with a note"

# the local review is the default; the server-side review on GitHub is set up on request
new_repo review-default-repo
sh "$KIT_DIR/install.sh" > "$WORK/inst.out" 2>&1
[ ! -e .github/workflows/claude-review.yml ] && ok "installer: no GitHub review workflow by default (the local review is the default)" \
  || fail "installer: no GitHub review workflow by default (the local review is the default)"
grep -q 'slickrails github-review' "$WORK/inst.out" && ok "installer: says how to add the review on GitHub" || fail "installer: says how to add the review on GitHub"
# the last next step points at slickfab, marked optional (SLI-219)
grep -Eq ' [0-9]+\. Optional:.*slickfab, https://github.com/l0kl97/slickfab$' "$WORK/inst.out" \
  && ok "installer: the next steps name slickfab in one optional line" || fail "installer: the next steps name slickfab in one optional line"
new_repo review-github-repo
sh "$KIT_DIR/install.sh" --github-review >/dev/null 2>&1
[ -f .github/workflows/claude-review.yml ] && ok "installer: --github-review adds the GitHub review workflow" || fail "installer: --github-review adds the GitHub review workflow"
new_repo review-later-repo
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
GR_OUT="$(sh "$KIT_DIR/bin/slickrails" github-review 2>&1)"
[ -f .github/workflows/claude-review.yml ] && case "$GR_OUT" in *"github.com/apps/claude"*"CLAUDE_CODE_OAUTH_TOKEN"*) true;; *) false;; esac \
  && ok "cli: slickrails github-review adds the workflow later and names the App and the secret" \
  || fail "cli: slickrails github-review adds the workflow later and names the App and the secret"
# the status mod: offered to the team through the project settings, on request only
new_repo status-mod-repo
sh "$KIT_DIR/install.sh" --status-mod >/dev/null 2>&1
if command -v jq >/dev/null 2>&1; then
  jq -e '.enabledPlugins["slickrails-status@slickrails"] == true and (.extraKnownMarketplaces.slickrails.source.repo | length > 0)
         and (.hooks.Stop | length == 1)' .claude/settings.json >/dev/null 2>&1 \
    && ok "installer: --status-mod offers the status mod to the team in .claude/settings.json (hooks kept)" \
    || fail "installer: --status-mod offers the status mod to the team in .claude/settings.json ($(tr -d '\n ' < .claude/settings.json | head -c 300))"
fi
new_repo no-status-mod-repo
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q 'enabledPlugins' .claude/settings.json && fail "installer: no status mod without --status-mod" || ok "installer: no status mod without --status-mod"

# the module map (SLI-406): a recommendation, placed only on request, never over a file that is there
new_repo arch-repo
ARCH_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ ! -e ARCHITECTURE.md ] && [ "$(printf '%s\n' "$ARCH_OUT" | grep -c 'with-architecture')" = "1" ] \
  && ok "architecture: init without the flag creates no ARCHITECTURE.md and names the recommendation once" \
  || fail "architecture: init without the flag creates no ARCHITECTURE.md and names the recommendation once"
grep -q 'ARCHITECTURE.md' CLAUDE.md && grep -q 'ARCHITECTURE.md' AGENTS.md \
  && ok "architecture: the rules block in CLAUDE.md and AGENTS.md tells agents to read the module map" \
  || fail "architecture: the rules block in CLAUDE.md and AGENTS.md tells agents to read the module map"
ARCH_DOC="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; ARCH_DOC_RC=$?
ARCH_ST="$(sh "$KIT_DIR/scripts/status.sh" 2>&1)"; ARCH_ST_RC=$?
case "$ARCH_DOC" in *"Module map: missing (recommendation"*) ok "architecture: doctor shows the module map as missing";; *) fail "architecture: doctor shows the module map as missing";; esac
# never as a problem: an info line, and no PROBLEM line names the map (doctor exits 1 in this bare repo anyway, for
# "no checks configured", so the exit code alone could not tell)
printf '%s\n' "$ARCH_DOC" | grep -q 'info     Module map: missing' \
  && ! printf '%s\n' "$ARCH_DOC" | grep -E '[[:space:]]PROBLEM[[:space:]]' | grep -Eqi 'module map|ARCHITECTURE' \
  && ok "architecture: doctor reports a missing module map as info, never as a PROBLEM" \
  || fail "architecture: doctor reports a missing module map as info, never as a PROBLEM"
case "$ARCH_ST" in *"Module map"*"missing (recommendation"*) [ "$ARCH_ST_RC" = 0 ] && ok "architecture: status shows the module map as missing, exit 0" || fail "architecture: status exit $ARCH_ST_RC";; *) fail "architecture: status shows the module map as missing";; esac
sh "$KIT_DIR/install.sh" --with-architecture >/dev/null 2>&1
cmp -s ARCHITECTURE.md "$KIT_DIR/templates/architecture.md" \
  && ok "architecture: --with-architecture copies the English template to the root" \
  || fail "architecture: --with-architecture copies the English template to the root"
ARCH_DOC="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; ARCH_DOC_RC2=$?
ARCH_ST="$(sh "$KIT_DIR/scripts/status.sh" 2>&1)"; ARCH_ST_RC2=$?
case "$ARCH_DOC$ARCH_ST" in *"Module map: present"*"Module map"*"present"*) [ "$ARCH_DOC_RC2" = "$ARCH_DOC_RC" ] && [ "$ARCH_ST_RC2" = "$ARCH_ST_RC" ] \
  && ok "architecture: doctor and status show the module map as present; their exit codes are the same as when it was missing" \
  || fail "architecture: exit codes changed with the map (doctor $ARCH_DOC_RC -> $ARCH_DOC_RC2, status $ARCH_ST_RC -> $ARCH_ST_RC2)";; *) fail "architecture: doctor and status show the module map as present";; esac
printf 'my own map\n' > ARCHITECTURE.md
ARCH_OUT="$(sh "$KIT_DIR/install.sh" --with-architecture 2>&1)"
[ "$(cat ARCHITECTURE.md)" = "my own map" ] && [ ! -e ARCHITECTURE.md.slickrails-new ] && case "$ARCH_OUT" in *"ARCHITECTURE.md exists"*) true;; *) false;; esac \
  && ok "architecture: an existing ARCHITECTURE.md is not overwritten, and init says so" \
  || fail "architecture: an existing ARCHITECTURE.md is not overwritten, and init says so"
case "$(sh "$KIT_DIR/install.sh" 2>&1)" in *"with-architecture"*) fail "architecture: no recommendation when the repo has a module map";; *) ok "architecture: no recommendation when the repo has a module map";; esac
# not only a file: a folder of that name (with its own architecture.md) or a link is left as it is, with the message
rm -f ARCHITECTURE.md; mkdir ARCHITECTURE.md; printf 'inner map\n' > ARCHITECTURE.md/architecture.md
ARCH_OUT="$(sh "$KIT_DIR/install.sh" --with-architecture 2>&1)"
[ "$(cat ARCHITECTURE.md/architecture.md)" = "inner map" ] && [ "$(ls -A ARCHITECTURE.md | wc -l | tr -d ' ')" = 1 ] \
  && case "$ARCH_OUT" in *"ARCHITECTURE.md exists"*) true;; *) false;; esac \
  && ok "architecture: a folder named ARCHITECTURE.md is left untouched (its architecture.md too), and init says so" \
  || fail "architecture: a folder named ARCHITECTURE.md is left untouched, and init says so ($(ls -A ARCHITECTURE.md | tr '\n' ' '): $(printf '%s\n' "$ARCH_OUT" | grep -i architecture))"
rm -rf ARCHITECTURE.md
if ln -s arch-target.md ARCHITECTURE.md 2>/dev/null && [ -L ARCHITECTURE.md ]; then
  ARCH_OUT="$(sh "$KIT_DIR/install.sh" --with-architecture 2>&1)"
  [ -L ARCHITECTURE.md ] && [ ! -e arch-target.md ] && case "$ARCH_OUT" in *"ARCHITECTURE.md exists"*) true;; *) false;; esac \
    && ok "architecture: a link named ARCHITECTURE.md (even a dangling one) is not written through, and init says so" \
    || fail "architecture: a link named ARCHITECTURE.md is not written through ($(printf '%s\n' "$ARCH_OUT" | grep -i architecture))"
else printf 'SKIP  %s\n' "architecture: no symbolic links here"; fi
rm -f ARCHITECTURE.md
new_repo arch-repo-de
sh "$KIT_DIR/install.sh" --lang de --with-architecture >/dev/null 2>&1
cmp -s ARCHITECTURE.md "$KIT_DIR/templates/de/architecture.md" && grep -q 'Modulkarte' CLAUDE.md \
  && ok "architecture: --lang de --with-architecture copies the German template and rule line" \
  || fail "architecture: --lang de --with-architecture copies the German template and rule line"
case "$(sh "$KIT_DIR/install.sh" --bogus-architecture 2>&1)" in *"unknown option"*) ok "architecture: a misspelled flag is refused";; *) fail "architecture: a misspelled flag is refused";; esac
ARCH_LEN="$(wc -l < "$KIT_DIR/templates/architecture.md")"; ARCH_LEN_DE="$(wc -l < "$KIT_DIR/templates/de/architecture.md")"
[ "$ARCH_LEN" -le 50 ] && [ "$ARCH_LEN_DE" -le 50 ] && ok "architecture: both templates stay within one screen" || fail "architecture: templates too long ($ARCH_LEN / $ARCH_LEN_DE lines)"

# ---- boundary check: CHECK_ARCH in pre-push, CI, status and doctor (SLI-407) ---------------------------------------
# The tools are stubs on a PATH of their own: no network, nothing installed. The real tools run against
# tests/fixtures/boundary/ where they exist on this machine (below).
BA_BIN="$WORK/ba-bin"; mkdir -p "$BA_BIN"
printf '#!/bin/sh\necho ran >> "%s/ba-log"\nexit "$(cat "%s/ba-rc")"\n' "$WORK" "$WORK" > "$BA_BIN/lint-imports"; chmod +x "$BA_BIN/lint-imports"
ba_push() { # ba_push -> BA_OUT, BA_RC: a push of a new commit, the stub's exit code from $WORK/ba-rc
  git commit -q --allow-empty --no-verify -m "ba $(date +%s%N 2>/dev/null)$$" >/dev/null 2>&1
  BA_OUT="$(PATH="${BA_PATH:-$BA_BIN:$PATH}" git push -q origin HEAD:refs/heads/main 2>&1)"; BA_RC=$?
}
new_repo ba-repo
mkdir tests; : > tests/test_x.py; printf '[project]\nname = "x"\n' > pyproject.toml
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q '^CHECK_ARCH=""' .slickrails/config.sh && ok "boundary check: a new config.sh has CHECK_ARCH empty (off)" || fail "boundary check: a new config.sh has CHECK_ARCH empty (off)"
git init -q --bare "$WORK/ba-remote.git"; git remote add origin "$WORK/ba-remote.git"
printf 'CHECK_TYPECHECK=""\nCHECK_TEST="true"\nCHECK_LINT_STAGED=""\nCHECK_ARCH="lint-imports"\nCHECK_PREPUSH_REVIEW="0"\n' > .slickrails/config.sh
git add -A >/dev/null 2>&1; git commit -qm "install" --no-verify >/dev/null 2>&1
: > "$WORK/ba-log"; echo 0 > "$WORK/ba-rc"
ba_push
[ "$BA_RC" -eq 0 ] && [ -s "$WORK/ba-log" ] && case "$BA_OUT" in *"Boundaries: lint-imports"*) true;; *) false;; esac \
  && ok "boundary check: pre-push runs CHECK_ARCH, green lets the push through" \
  || fail "boundary check: pre-push runs CHECK_ARCH, green lets the push through (exit $BA_RC: $BA_OUT)"
echo 1 > "$WORK/ba-rc"; ba_push
[ "$BA_RC" -ne 0 ] && case "$BA_OUT" in *"Boundaries is red"*) true;; *) false;; esac \
  && ok "boundary check: a red check (a violation) blocks the push" || fail "boundary check: a red check blocks the push (exit $BA_RC: $BA_OUT)"
# the tests were green for exactly this tree on the push before; the boundary check is not part of that key and still runs
echo 1 > "$WORK/ba-rc"; BA_N="$(wc -l < "$WORK/ba-log")"; git commit -q --allow-empty --no-verify -m same >/dev/null 2>&1
BA_OUT="$(PATH="$BA_BIN:$PATH" git push -q origin HEAD:refs/heads/main 2>&1)"; BA_RC=$?
[ "$BA_RC" -ne 0 ] && [ "$(wc -l < "$WORK/ba-log")" -gt "$BA_N" ] \
  && ok "boundary check: runs again for a tree whose typecheck and tests were already green" || fail "boundary check: runs again for an already green tree (exit $BA_RC)"
# exit 127 from the tool itself: the generic missing-tool path, no red test
printf '#!/bin/sh\nexit 127\n' > "$BA_BIN/lint-imports"
ba_push
[ "$BA_RC" -ne 0 ] && case "$BA_OUT" in *"could not run"*) true;; *) false;; esac && case "$BA_OUT" in *"is red"*) false;; *) true;; esac \
  && ok "boundary check: exit 127 is 'could not run', not a red check" || fail "boundary check: exit 127 is 'could not run' (exit $BA_RC: $BA_OUT)"
# the tool is not installed at all: its own message with the fix; the push is blocked all the same
# only git (a wrapper to the real one) besides /usr/bin:/bin: on Windows git is not in /usr/bin, and a PATH without it
# fails the hook before the boundary check; the wrapper folder holds nothing else, so lint-imports stays missing.
# The push to the local remote starts git-receive-pack through the shell (Git for Windows: not on that PATH), so
# the remote asks for "git receive-pack" instead, which the wrapper serves.
mkdir -p "$WORK/ba-gitonly"; printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/ba-gitonly/git"; chmod +x "$WORK/ba-gitonly/git"
git config remote.origin.receivepack "git receive-pack"
# and no known tool folders (env.sh adds ~/.local/bin and the like): a machine with the tool installed there must
# not turn this into a green push; SLICKRAILS_KNOWN_DIRS set and empty adds none, and no login shell (nor its cached
# PATH from earlier pushes) may bring those folders back
rm -f "$(git rev-parse --git-common-dir)/slickrails-login-path"; BA_SHELL="${SHELL:-}"
BA_PATH="$WORK/ba-gitonly:/usr/bin:/bin"; SLICKRAILS_KNOWN_DIRS=""; SHELL=/nonexistent; export SLICKRAILS_KNOWN_DIRS SHELL
ba_push; unset BA_PATH SLICKRAILS_KNOWN_DIRS; SHELL="$BA_SHELL"; export SHELL
git config --unset remote.origin.receivepack
[ "$BA_RC" -ne 0 ] && case "$BA_OUT" in *"lint-imports not found — pip install import-linter (dev dependency"*"could not run"*) true;; *) false;; esac \
  && case "$BA_OUT" in *"is red"*) false;; *) true;; esac \
  && ok "boundary check: a missing tool gets its own message with the fix, and the push is still blocked" \
  || fail "boundary check: a missing tool gets its own message with the fix (exit $BA_RC: $BA_OUT)"
# empty = off, and a config.sh from before CHECK_ARCH has no line at all
: > "$WORK/ba-log"; printf 'CHECK_TYPECHECK=""\nCHECK_TEST="true"\nCHECK_ARCH=""\nCHECK_PREPUSH_REVIEW="0"\n' > .slickrails/config.sh
git add -A >/dev/null 2>&1; git commit -qm "off" --no-verify >/dev/null 2>&1; ba_push
[ "$BA_RC" -eq 0 ] && [ ! -s "$WORK/ba-log" ] && case "$BA_OUT" in *Boundaries*) false;; *) true;; esac \
  && ok "boundary check: CHECK_ARCH empty runs nothing" || fail "boundary check: CHECK_ARCH empty runs nothing (exit $BA_RC: $BA_OUT)"
printf 'CHECK_TYPECHECK=""\nCHECK_TEST="true"\nCHECK_PREPUSH_REVIEW="0"\n' > .slickrails/config.sh
git add -A >/dev/null 2>&1; git commit -qm "old" --no-verify >/dev/null 2>&1; ba_push
[ "$BA_RC" -eq 0 ] && [ ! -s "$WORK/ba-log" ] && ok "boundary check: a config.sh without the line (an older install) still pushes" || fail "boundary check: an older config.sh still pushes (exit $BA_RC: $BA_OUT)"
# CI: the composed ci.yml runs it (and says when it is off); its checks step is run here as the runner would
grep -q 'CHECK_ARCH' .github/workflows/ci.yml && ok "boundary check: the generated ci.yml has the CHECK_ARCH step" || fail "boundary check: the generated ci.yml has the CHECK_ARCH step"
awk '/name: Checks \(\.slickrails/ { f = 1; next } f && /run: \|/ { r = 1; next } r && /^          / { sub(/^          /, ""); print; next } r { exit }' .github/workflows/ci.yml > "$WORK/ba-ci.sh"
printf 'CHECK_TEST="true"\nCHECK_ARCH=""\n' > .slickrails/config.sh
BA_CI="$(sh "$WORK/ba-ci.sh" 2>&1)"; BA_CI_RC=$?
[ "$BA_CI_RC" -eq 0 ] && case "$BA_CI" in *"skip: CHECK_ARCH is empty"*) true;; *) false;; esac && ok "boundary check: CI skips it when CHECK_ARCH is empty" || fail "boundary check: CI skips it when empty (exit $BA_CI_RC: $BA_CI)"
printf 'CHECK_TEST="true"\nCHECK_ARCH="lint-imports"\n' > .slickrails/config.sh
echo 1 > "$WORK/ba-rc"; printf '#!/bin/sh\nexit "$(cat "%s/ba-rc")"\n' "$WORK" > "$BA_BIN/lint-imports"
BA_CI="$(PATH="$BA_BIN:$PATH" sh "$WORK/ba-ci.sh" 2>&1)"; BA_CI_RC=$?
[ "$BA_CI_RC" -eq 1 ] && case "$BA_CI" in *"Boundaries (CHECK_ARCH) failed with exit 1"*) true;; *) false;; esac && ok "boundary check: CI fails on a violation and says what it was" || fail "boundary check: CI fails on a violation (exit $BA_CI_RC: $BA_CI)"
echo 0 > "$WORK/ba-rc"; PATH="$BA_BIN:$PATH" sh "$WORK/ba-ci.sh" >/dev/null 2>&1 && ok "boundary check: CI is green when the check is" || fail "boundary check: CI is green when the check is"
# status and doctor: on/off, and the suggestion per stack only while it is off
printf 'CHECK_TEST="true"\nCHECK_ARCH=""\n' > .slickrails/config.sh
BA_ST="$(sh "$KIT_DIR/scripts/status.sh" 2>&1)"; BA_DOC="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$BA_ST" in *"Boundary check"*"off"*"import-linter"*'CHECK_ARCH="lint-imports"'*) ok "boundary check: status says off and suggests import-linter for a Python repo";; *) fail "boundary check: status says off and suggests import-linter ($BA_ST)";; esac
[ "$(printf '%s\n' "$BA_ST" | grep -c 'suggestion')" -eq 1 ] && ok "boundary check: ...as one line" || fail "boundary check: ...as one line"
case "$BA_DOC" in *"Boundary check: off"*) ok "boundary check: doctor says off";; *) fail "boundary check: doctor says off";; esac
printf 'CHECK_TEST="true"\nCHECK_ARCH="lint-imports"\n' > .slickrails/config.sh
BA_ST="$(sh "$KIT_DIR/scripts/status.sh" 2>&1)"; BA_DOC="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$BA_ST" in *"Boundary check"*"on: lint-imports"*) case "$BA_ST" in *suggestion*) fail "boundary check: status on shows no suggestion";; *) ok "boundary check: status says on, without a suggestion";; esac;; *) fail "boundary check: status says on ($BA_ST)";; esac
case "$BA_DOC" in *"Boundary check: on"*) ok "boundary check: doctor says on";; *) fail "boundary check: doctor says on";; esac
# doctor: the tool in CHECK_ARCH is resolved like the other checks' (a WARN when the hook PATH has none)
case "$BA_DOC" in *"lint-imports"*) ok "boundary check: doctor looks the CHECK_ARCH tool up in the hook PATH";; *) fail "boundary check: doctor looks the CHECK_ARCH tool up in the hook PATH";; esac
# the suggestion per stack: node, php, python each their tool; a stack without a fitting tool: nothing
ba_stack() { # ba_stack <name> <setup commands...>: a repo of one stack, status output in BA_ST
  new_repo "ba-$1"; shift; "$@"; sh "$KIT_DIR/install.sh" >/dev/null 2>&1; BA_ST="$(sh "$KIT_DIR/scripts/status.sh" 2>&1)"
}
ba_node() { printf '{"name":"x","scripts":{"test":"true"}}\n' > package.json; }
ba_php() { printf '{"name":"x/y"}\n' > composer.json; : > artisan; }
ba_go() { printf 'module x\n' > go.mod; printf 'package x\n' > x_test.go; }
ba_stack node ba_node
case "$BA_ST" in *"suggestion"*"dependency-cruiser"*"--ignore-known"*"eslint-plugin-boundaries"*) ok "boundary check: status suggests dependency-cruiser (baseline) for Node";; *) fail "boundary check: status suggests dependency-cruiser for Node ($BA_ST)";; esac
ba_stack php ba_php
case "$BA_ST" in *"suggestion"*"deptrac"*"--formatter=baseline"*"Pest"*) ok "boundary check: status suggests deptrac and Pest arch() for PHP";; *) fail "boundary check: status suggests deptrac for PHP ($BA_ST)";; esac
# Laravel in a folder: the helper lives in the repo root, so the command run in that folder names ../.slickrails/
ba_php_sub() { mkdir laravel; printf '{"name":"x/y"}\n' > laravel/composer.json; : > laravel/artisan; }
ba_stack php-sub ba_php_sub
case "$BA_ST" in *"php in laravel/:"*'CHECK_ARCH="sh ../.slickrails/php-check.sh vendor/bin/deptrac analyse'*"(cd laravel && ...)"*) ok "boundary check: status for Laravel in laravel/ suggests the ../.slickrails/php-check.sh path";; *) fail "boundary check: status for Laravel in laravel/ suggests the ../.slickrails/php-check.sh path ($BA_ST)";; esac
case "$BA_ST" in *'CHECK_ARCH="sh .slickrails/php-check.sh'*) fail "boundary check: status for Laravel in laravel/ does not suggest the root path";; *) ok "boundary check: status for Laravel in laravel/ does not suggest the root path";; esac
ba_stack go ba_go
case "$BA_ST" in *"Boundary check"*"off"*) case "$BA_ST" in *suggestion*) fail "boundary check: a stack without a fitting tool gets no suggestion";; *) ok "boundary check: a stack without a fitting tool gets no suggestion";; esac;; *) fail "boundary check: status shows the row for Go ($BA_ST)";; esac
# nothing is installed or set by status or init
grep -q '^CHECK_ARCH=""' .slickrails/config.sh && ok "boundary check: init and status leave CHECK_ARCH empty" || fail "boundary check: init and status leave CHECK_ARCH empty"
# the env.sh helper alone: the tools it knows, and the ones it does not
SB_H() { ( cd "$WORK" && PATH="/usr/bin:/bin" sh -c '. "$1"; slickrails_arch_missing "$2"' _ "$KIT_DIR/templates/env.sh" "$1" ); }
case "$(SB_H 'npx --no-install depcruise src')" in *"npm install --save-dev dependency-cruiser"*) ok "boundary check: env.sh names the fix for depcruise";; *) fail "boundary check: env.sh names the fix for depcruise";; esac
case "$(SB_H 'sh .slickrails/php-check.sh vendor/bin/deptrac analyse')" in *"composer require --dev deptrac/deptrac"*) ok "boundary check: env.sh names the fix for deptrac";; *) fail "boundary check: env.sh names the fix for deptrac";; esac
case "$(SB_H 'sh ../.slickrails/php-check.sh vendor/bin/deptrac analyse')" in *"composer require --dev deptrac/deptrac"*) ok "boundary check: env.sh names the fix for deptrac through ../.slickrails/php-check.sh (Laravel in a folder)";; *) fail "boundary check: env.sh names the fix for deptrac through ../.slickrails/php-check.sh";; esac
[ -z "$(SB_H 'make arch')" ] && ! SB_H 'make arch' >/dev/null && ok "boundary check: env.sh knows nothing of a tool it has never heard of (the generic path decides)" || fail "boundary check: env.sh stays silent for an unknown tool"
# only a bare call from the repo root is looked up: a tool in a subfolder or called by its path is run, not judged
# missing (it would block every push although it is installed there); a failed start still gets the generic 127 path
SB_BAD=""
for SB_C in '(cd laravel && sh ../.slickrails/php-check.sh vendor/bin/deptrac analyse)' '.venv/bin/lint-imports' \
            '(cd web && npx --no-install depcruise src)' 'cd api && lint-imports'; do
  { [ -z "$(SB_H "$SB_C")" ] && ! SB_H "$SB_C" >/dev/null; } || SB_BAD="$SB_BAD [$SB_C]"
done
[ -z "$SB_BAD" ] && ok "boundary check: a tool in a subfolder or called by path is not reported missing" \
  || fail "boundary check: a tool in a subfolder or called by path is not reported missing (reported:$SB_BAD)"
# installed in the project, not on PATH: node_modules/.bin/depcruise and vendor/bin/deptrac count as there
SB_P="$WORK/sb-installed"; mkdir -p "$SB_P/node_modules/.bin" "$SB_P/vendor/bin"
printf '#!/bin/sh\nexit 0\n' > "$SB_P/node_modules/.bin/depcruise"; cp "$SB_P/node_modules/.bin/depcruise" "$SB_P/vendor/bin/deptrac"
chmod +x "$SB_P/node_modules/.bin/depcruise" "$SB_P/vendor/bin/deptrac"
SB_I() { ( cd "$SB_P" && PATH="/usr/bin:/bin" sh -c '. "$1"; slickrails_arch_missing "$2"' _ "$KIT_DIR/templates/env.sh" "$1" ); }
{ [ -z "$(SB_I 'npx --no-install depcruise src')" ] && ! SB_I 'npx --no-install depcruise src' >/dev/null; } \
  && ok "boundary check: depcruise in node_modules/.bin (not on PATH) is not reported missing" \
  || fail "boundary check: depcruise in node_modules/.bin (not on PATH) is not reported missing"
{ [ -z "$(SB_I 'sh .slickrails/php-check.sh vendor/bin/deptrac analyse')" ] && ! SB_I 'sh .slickrails/php-check.sh vendor/bin/deptrac analyse' >/dev/null; } \
  && ok "boundary check: deptrac in vendor/bin (not on PATH) is not reported missing" \
  || fail "boundary check: deptrac in vendor/bin (not on PATH) is not reported missing"
case "$(SB_H 'lint-imports')" in *"pip install import-linter"*) ok "boundary check: a bare lint-imports that is not there gets the install hint";; *) fail "boundary check: a bare lint-imports that is not there gets the install hint";; esac
# the dossier's commands never use a bare `npx depcruise`: without a local binary npx would fetch the tool past the
# package check; the baseline is written with `npx --no-install`
BC_DOC="$KIT_DIR/docs/features/boundary-check.md"
grep -q 'npx --no-install depcruise src --config .dependency-cruiser.cjs --baseline' "$BC_DOC" && ! grep -q 'npx depcruise' "$BC_DOC" \
  && ok "boundary check: the dossier writes the depcruise baseline with npx --no-install, never a bare npx depcruise" \
  || fail "boundary check: the dossier writes the depcruise baseline with npx --no-install ($(grep -n 'npx depcruise' "$BC_DOC" | tr '\n' ' '))"
# the fixtures: the violation is there, and the baseline is the ticket's way to let only NEW ones fail
BF="$KIT_DIR/tests/fixtures/boundary"
grep -q 'shop.infra' "$BF/python/shop/domain/order.py" && grep -q 'ignore_imports' "$BF/python/.importlinter.baseline" && ! grep -q 'ignore_imports' "$BF/python/.importlinter" \
  && grep -q "'../infra/db.js'" "$BF/node/src/domain/order.js" && grep -q 'domain-not-to-infra' "$BF/node/known-violations.json" \
  && grep -q 'App.Infra.Db' "$BF/php/src/Domain/Order.php" && grep -q 'skip_violations' "$BF/php/deptrac.baseline.yaml" \
  && ok "boundary check: the three fixtures hold one violation each, with and without a baseline" || fail "boundary check: the three fixtures hold one violation each"
# the real tools, where this machine has them (the kit suite needs none of them and never installs one)
if command -v lint-imports >/dev/null 2>&1; then
  ( cd "$BF/python" && ! lint-imports >/dev/null 2>&1 && lint-imports --config .importlinter.baseline >/dev/null 2>&1 ) \
    && ok "boundary check: real import-linter: red without the baseline, green with it" || fail "boundary check: real import-linter: red without, green with the baseline"
else printf 'SKIP  %s\n' "boundary check: real import-linter not installed here — skipped (CI could: pip install import-linter, then run the fixture)"; fi
if command -v depcruise >/dev/null 2>&1; then
  ( cd "$BF/node" && ! depcruise src --config .dependency-cruiser.cjs >/dev/null 2>&1 && depcruise src --config .dependency-cruiser.cjs --ignore-known known-violations.json >/dev/null 2>&1 ) \
    && ok "boundary check: real dependency-cruiser: red without the baseline, green with it" || fail "boundary check: real dependency-cruiser: red without, green with the baseline"
else printf 'SKIP  %s\n' "boundary check: real dependency-cruiser not on PATH — skipped"; fi
if command -v deptrac >/dev/null 2>&1; then
  ( cd "$BF/php" && ! deptrac analyse --no-progress >/dev/null 2>&1 && deptrac analyse --no-progress --config-file=deptrac.with-baseline.yaml >/dev/null 2>&1 ) \
    && ok "boundary check: real deptrac: red without the baseline, green with it" || fail "boundary check: real deptrac: red without, green with the baseline"
else printf 'SKIP  %s\n' "boundary check: real deptrac not on PATH — skipped"; fi

# ---- init output is unchanged for one-stack repos (SLI-304, written before the stack adapters) --------------------
# tests/fixtures/init-baseline/ holds what init wrote into a TypeScript/pnpm repo, examples/python and an empty repo
# before the stack adapters: same files, same bytes (date and kit version aside, see tests/init-baseline.sh); only the
# ci.yml and its manifest line were rewritten on purpose, when it came to be put together from the pieces (SLI-329)
cd "$KIT_DIR"
if sh "$KIT_DIR/tests/init-baseline.sh" "$WORK/init-baseline" > "$WORK/init-baseline.log" 2>&1; then
  for IB in ts-pnpm python empty; do
    # the fixture without \r: a Windows checkout has it with CRLF line ends
    tr -d '\r' < "$KIT_DIR/tests/fixtures/init-baseline/$IB.txt" > "$WORK/init-baseline-$IB.want"
    if diff "$WORK/init-baseline-$IB.want" "$WORK/init-baseline/$IB.txt" > "$WORK/init-baseline-$IB.diff" 2>&1; then
      ok "init baseline: the $IB repo gets byte for byte what it got before the stack adapters"
    else
      fail "init baseline: the $IB repo gets byte for byte what it got before the stack adapters (changed: $(grep '^[<>]' "$WORK/init-baseline-$IB.diff" | awk '{ print $3 }' | sort -u | tr '\n' ' '))"
    fi
  done
else
  fail "init baseline: tests/init-baseline.sh runs ($(tail -2 "$WORK/init-baseline.log" | tr '\n' ' '))"
fi

# ---- stack adapters: several stacks, folders, helper files (SLI-304) -----------------------------------------------
# stand-ins for the stacks' tools: each writes "<tool> <folder it ran in>" to a log, so a test sees what ran where
SA_BIN="$WORK/stack-bin"; SA_LOG="$WORK/stack-calls.log"; mkdir -p "$SA_BIN"
for SA_T in python3 pnpm npm go; do
  printf '#!/bin/sh\necho "%s $(basename "$(pwd)") $*" >> "%s"\n' "$SA_T" "$SA_LOG" > "$SA_BIN/$SA_T"; chmod +x "$SA_BIN/$SA_T"
done
sa_run() { # sa_run <VAR>: runs the command config.sh holds in VAR, like the hooks do (sh -c in the repo root)
  : > "$SA_LOG"; ( . ./.slickrails/config.sh; eval "SA_CMD=\${$1}"; PATH="$SA_BIN:$PATH" sh -c "$SA_CMD" ) >/dev/null 2>&1
}
# Python in the root and a real Node frontend in web/ (pnpm): both stacks' checks run, the frontend's in web/
new_repo sa-py-web
printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests web
printf '{"name":"w","scripts":{"test":"vitest run","typecheck":"tsc --noEmit"}}' > web/package.json; : > web/pnpm-lock.yaml
SA_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="python3 -m pytest -q && (cd web && pnpm run --if-present test)"' ] \
  && [ "$(cfg_line CHECK_TYPECHECK)" = 'CHECK_TYPECHECK="(cd web && pnpm run --if-present typecheck)"' ] \
  && case "$SA_OUT" in *"Detected stacks: python, node in web/"*"Package manager in web/: pnpm"*) true;; *) false;; esac \
  && ok "stacks: Python in the root and a Node frontend in web/ both get their checks, the frontend's run in web/" \
  || fail "stacks: Python in the root and a Node frontend in web/ both get their checks ($(cfg_line CHECK_TEST) / $(cfg_line CHECK_TYPECHECK))"
sa_run CHECK_TEST
[ "$(cat "$SA_LOG")" = "python3 sa-py-web -m pytest -q
pnpm web run --if-present test" ] && ok "stacks: ...and running CHECK_TEST as the hooks do calls pytest in the root and pnpm in web/" \
  || fail "stacks: ...and running CHECK_TEST as the hooks do calls pytest in the root and pnpm in web/ ($(tr '\n' ';' < "$SA_LOG"))"
grep -q 'name: Install (node in web/)' .github/workflows/ci.yml && case "$SA_OUT" in *"CI:"*) false;; *) true;; esac \
  && ok "stacks: the ci.yml sets up web/ too, without a CI warning (SLI-306)" \
  || fail "stacks: the ci.yml sets up web/ too, without a CI warning ($(printf '%s' "$SA_OUT" | grep 'CI:'))"
# the stacks live in the kit: nothing the repo got runs or mentions an adapter, the hooks stay what they were
grep -rqs 'stacks/' .githooks .slickrails && fail "stacks: the installed hooks and scripts know nothing of the adapters" \
  || ok "stacks: the installed hooks and scripts know nothing of the adapters"
# a stack only in a folder (the code is not in the root): found, its commands run there, no ci.yml but a warning
new_repo sa-sub-only
mkdir api; printf 'module t\n' > api/go.mod
SA_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TYPECHECK)" = 'CHECK_TYPECHECK="(cd api && go build ./...)"' ] && [ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="(cd api && go test ./...)"' ] \
  && ok "stacks: Go only in api/ is found and checked in api/" \
  || fail "stacks: Go only in api/ is found and checked in api/ ($(cfg_line CHECK_TYPECHECK) / $(cfg_line CHECK_TEST))"
sa_run CHECK_TEST
[ "$(cat "$SA_LOG")" = "go api test ./..." ] && ok "stacks: ...and the test command runs in api/" || fail "stacks: ...and the test command runs in api/ ($(cat "$SA_LOG"))"
[ ! -f .github/workflows/ci.yml ] && case "$SA_OUT" in *"CI: no ci.yml installed"*"go in api/"*) true;; *) false;; esac \
  && ok "stacks: code only in a folder gets no ci.yml, and a warning that says why" \
  || fail "stacks: code only in a folder gets no ci.yml, and a warning that says why ($(printf '%s' "$SA_OUT" | grep 'CI:'))"
# helper files: a package.json without test and typecheck script does not make Go a Node project, in the root or in a
# folder; nor does a folder's requirements.txt without tests/ (docs built with mkdocs)
new_repo sa-helper
printf 'module t\n' > go.mod; printf '{"name":"t","devDependencies":{"prettier":"^3"}}' > package.json
mkdir site docs; printf '{"name":"s","scripts":{"build":"vite build"}}' > site/package.json; printf 'mkdocs\n' > docs/requirements.txt
SA_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="go test ./..."' ] && ci_for go \
  && case "$SA_OUT" in *"Detected stack: go"*) true;; *) false;; esac && case "$SA_OUT" in *"CI:"*) false;; *) true;; esac \
  && ok "stacks: package.json files without test/typecheck script and a docs requirements.txt are not stacks next to Go" \
  || fail "stacks: package.json files without test/typecheck script and a docs requirements.txt are not stacks next to Go ($(cfg_line CHECK_TEST); $(printf '%s' "$SA_OUT" | grep -i 'detected\|CI:'))"
grep -q 'package-ecosystem: npm' .github/dependabot.yml \
  && ok "stacks: ...but the root's package.json still gets its Dependabot entry (its dependencies are real)" \
  || fail "stacks: ...but the root's package.json still gets its Dependabot entry (its dependencies are real)"
# no stack at all, only files with nothing to check in a folder: generic, as an empty repo is
new_repo sa-none
mkdir docs; printf 'mkdocs\n' > docs/requirements.txt
SA_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST=""' ] && [ ! -f .github/workflows/ci.yml ] \
  && case "$SA_OUT" in *"Detected stack: generic"*"Unknown stack — no ci.yml"*) true;; *) false;; esac \
  && ok "stacks: no stack found is generic: no checks, no ci.yml, said" \
  || fail "stacks: no stack found is generic: no checks, no ci.yml, said ($(cfg_line CHECK_TEST))"
# a new Python project without tests/ yet and a frontend with tests: the root stays Python (its CI piece with ruff,
# SLI-306) next to the frontend; it is not dropped because a folder has a stack with checks
new_repo sa-weak-root
printf '[project]\nname = "t"\n' > pyproject.toml; mkdir frontend
printf '{"name":"f","scripts":{"test":"vitest run"}}' > frontend/package.json
SA_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="(cd frontend && npm test --if-present)"' ] && grep -q 'name: Lint (python, ruff)' .github/workflows/ci.yml \
  && grep -q 'name: Install (node in frontend/)' .github/workflows/ci.yml \
  && case "$SA_OUT" in *"Detected stacks: python, node in frontend/"*) true;; *) false;; esac \
  && ok "stacks: a root Python project without tests/ keeps its stack and CI next to a frontend with tests" \
  || fail "stacks: a root Python project without tests/ keeps its stack and CI next to a frontend with tests ($(cfg_line CHECK_TEST); $(printf '%s' "$SA_OUT" | grep -i detected))"
# a root file that is only another stack's helper is said, not dropped silently
new_repo sa-weak-said
printf 'module t\n' > go.mod; printf 'source "https://rubygems.org"\n' > Gemfile
SA_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$SA_OUT" in *"ruby files in the root, but nothing to check — not checked as a ruby project (go found)"*) ok "stacks: root files of a stack with nothing to check next to another stack are named";;
  *) fail "stacks: root files of a stack with nothing to check next to another stack are named ($(printf '%s' "$SA_OUT" | grep -i 'not checked'))";; esac
# a folder whose name starts with - would be an option to cd in config.sh: not looked into
new_repo sa-dash-folder
mkdir -- -legacy; printf 'module t\n' > -legacy/go.mod
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST=""' ] && ok "stacks: a folder named -legacy is not looked into (cd would read it as an option)" \
  || fail "stacks: a folder named -legacy is not looked into ($(cfg_line CHECK_TEST))"
# a folder with a space is quoted in config.sh and the command runs there; one with a quote or $ cannot be held safely
# by config.sh: not added, but named
new_repo sa-odd-names
mkdir "my app" "it's" 'a$b'; printf 'module t\n' > "my app/go.mod"; printf 'module x\n' > 'a$b/go.mod'
printf '{"name":"t","scripts":{"test":"vitest run"}}' > "it's/package.json"
SA_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = "CHECK_TEST=\"(cd 'my app' && go test ./...)\"" ] \
  && ok "stacks: a folder with a space is quoted in config.sh" || fail "stacks: a folder with a space is quoted in config.sh ($(cfg_line CHECK_TEST))"
sa_run CHECK_TEST
[ "$(cat "$SA_LOG")" = "go my app test ./..." ] && ok "stacks: ...and the command runs in that folder" || fail "stacks: ...and the command runs in that folder ($(cat "$SA_LOG"))"
mkdir "line
break"; printf 'module y\n' > "line
break/go.mod"
SA_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$SA_OUT" in *"go in a?b/ is not checked"*"node in it?s/ is not checked: the folder's name has a quote"*"go in line?break/ is not checked"*)
  sh -n .slickrails/config.sh && ok "stacks: folders with a quote or \$ in the name are named, not written into config.sh" \
    || fail "stacks: folders with a quote or \$ in the name are named, not written into config.sh (config.sh broken)";;
  *) fail "stacks: folders with a quote or \$ in the name are named, not written into config.sh ($(printf '%s' "$SA_OUT" | grep 'not checked'))";; esac
# a mobile app's native folders are not stacks of their own: React Native (gradlew in android/, an Xcode project in
# ios/) is checked as Node only, Flutter (android/build.gradle without gradlew) gets no gradle check that always fails
new_repo sa-react-native
printf '{"name":"t","scripts":{"test":"jest"}}' > package.json; mkdir android ios ios/App.xcodeproj
printf '#!/bin/sh\n' > android/gradlew; chmod +x android/gradlew; : > android/build.gradle; printf 'swift\n' > ios/Package.swift
SA_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="npm test --if-present"' ] \
  && case "$SA_OUT" in *"android/: mobile platform folder, not checked"*"ios/: mobile platform folder, not checked"*) true;; *) false;; esac \
  && ok "stacks: a React Native repo is checked as Node only (android/, ios/ are no stacks)" \
  || fail "stacks: a React Native repo is checked as Node only (android/, ios/ are no stacks) ($(cfg_line CHECK_TEST))"
new_repo sa-flutter
printf 'name: app\n' > pubspec.yaml; mkdir android; : > android/build.gradle
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q gradle .slickrails/config.sh && fail "stacks: a Flutter repo gets no gradle check from android/ ($(cfg_line CHECK_TEST))" \
  || ok "stacks: a Flutter repo gets no gradle check from android/"
# a yarn frontend without a typecheck script: its test runs, CHECK_TYPECHECK gets nothing from it
new_repo sa-yarn-web
printf 'module t\n' > go.mod; mkdir web; printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json; : > web/yarn.lock
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(cfg_line CHECK_TYPECHECK)" = 'CHECK_TYPECHECK="go build ./..."' ] && [ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="go test ./... && (cd web && yarn run test)"' ] \
  && ok "stacks: a yarn frontend without typecheck script adds only its test" \
  || fail "stacks: a yarn frontend without typecheck script adds only its test ($(cfg_line CHECK_TYPECHECK) / $(cfg_line CHECK_TEST))"
# without stacks/ next to it (a kit copied by hand, half an upgrade) init says what to do instead of a shell error
rm -rf "$WORK/kit-nostacks"; mkdir -p "$WORK/kit-nostacks"; cp "$KIT_DIR/install.sh" "$KIT_DIR/VERSION" "$WORK/kit-nostacks/"
new_repo sa-nostacks
SA_OUT="$(sh "$WORK/kit-nostacks/install.sh" 2>&1)"; SA_RC=$?
[ "$SA_RC" -ne 0 ] && case "$SA_OUT" in *"stacks/lib.sh is missing"*"slickrails upgrade"*) true;; *) false;; esac \
  && ok "stacks: a kit without stacks/ stops with a message that names slickrails upgrade" \
  || fail "stacks: a kit without stacks/ stops with a message that names slickrails upgrade (exit $SA_RC; $(printf '%s' "$SA_OUT" | tail -1))"
# the same stack in two folders: the first is checked, the other one is named, not silently left out
new_repo sa-two-folders
mkdir a b; printf 'module a\n' > a/go.mod; printf 'module b\n' > b/go.mod
SA_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="(cd a && go test ./...)"' ] && case "$SA_OUT" in *"go is in several folders: b/ is not checked"*) true;; *) false;; esac \
  && ok "stacks: one stack in two folders checks the first and names the other" \
  || fail "stacks: one stack in two folders checks the first and names the other ($(cfg_line CHECK_TEST))"

# ---- stack added after init: status names it, init adds its checks (SLI-304, part 2) ------------------------------
# The record of the stacks is trusted from kits with adapters on (ADAPTERS_SINCE, 1.7.0). Until the release bumps
# VERSION, this suite plays that kit with a copy whose VERSION says 1.7.0 (kit17); the kit itself (1.6.0) plays an older one.
kit17
# a stack that comes later: status names it, init adds its checks behind the team's own values and leaves the rest
new_repo sa-later
printf '{"name":"t","packageManager":"pnpm@10.32.1","scripts":{"test":"vitest run","typecheck":"tsc --noEmit"}}' > package.json
sh "$K17/install.sh" >/dev/null 2>&1
case "$(sh "$K17/scripts/status.sh" 2>&1)" in *"new since the last init"*) fail "stacks: status names no new stack right after init";;
  *"Stacks"*"node"*) ok "stacks: status names no new stack right after init";; *) fail "stacks: status names no new stack right after init (no Stacks row)";; esac
mkdir api; printf 'module t\n' > api/go.mod
ST_OUT="$(sh "$K17/scripts/status.sh" 2>&1)"
case "$ST_OUT" in *"new since the last init: go in api/"*"slickrails init adds them"*) ok "stacks: status names a stack that came after init (go in api/)";;
  *) fail "stacks: status names a stack that came after init ($(printf '%s' "$ST_OUT" | grep -A1 Stacks | tr '\n' ' '))";; esac
# the team's own values: a changed test command, another review profile
sed -e 's/^CHECK_TEST=.*/CHECK_TEST="pnpm vitest run --coverage"/' -e 's/^REVIEW_PROFILE=.*/REVIEW_PROFILE="assertive"/' .slickrails/config.sh > "$WORK/sa-cfg" \
  && cat "$WORK/sa-cfg" > .slickrails/config.sh
SA_OUT="$(sh "$K17/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="pnpm vitest run --coverage && (cd api && go test ./...)"' ] \
  && [ "$(cfg_line CHECK_TYPECHECK)" = 'CHECK_TYPECHECK="pnpm run --if-present typecheck && (cd api && go build ./...)"' ] \
  && [ "$(cfg_line REVIEW_PROFILE)" = 'REVIEW_PROFILE="assertive"' ] && [ "$(cfg_line SLICKRAILS_STACKS)" = 'SLICKRAILS_STACKS="node:. go:api"' ] \
  && case "$SA_OUT" in *"new stack go in api/"*"its checks were added behind yours"*) true;; *) false;; esac \
  && ok "stacks: init adds a later stack's checks behind the team's own values and keeps the rest of config.sh" \
  || fail "stacks: init adds a later stack's checks behind the team's own values and keeps the rest of config.sh ($(cfg_line CHECK_TEST) / $(cfg_line REVIEW_PROFILE) / $(cfg_line SLICKRAILS_STACKS))"
cp .slickrails/config.sh "$WORK/sa-cfg-after"
sh "$K17/install.sh" >/dev/null 2>&1
cmp -s .slickrails/config.sh "$WORK/sa-cfg-after" && ok "stacks: a second init adds nothing twice" || fail "stacks: a second init adds nothing twice"
case "$(sh "$K17/scripts/status.sh" 2>&1)" in *"new since the last init"*) fail "stacks: after init the stack is no longer new";; *) ok "stacks: after init the stack is no longer new";; esac
# a stack the team took out of the checks on purpose is not put back: only stacks missing from the record are new
sed 's/^CHECK_TEST=.*/CHECK_TEST="pnpm vitest run"/' .slickrails/config.sh > "$WORK/sa-cfg" && cat "$WORK/sa-cfg" > .slickrails/config.sh
sh "$K17/install.sh" >/dev/null 2>&1
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="pnpm vitest run"' ] && ok "stacks: init does not put back a stack's check the team removed" \
  || fail "stacks: init does not put back a stack's check the team removed ($(cfg_line CHECK_TEST))"
# an empty repo (generic) that later gets Python: the empty CHECK_TEST becomes pytest, and the root now gets its CI
new_repo sa-empty-later
sh "$K17/install.sh" >/dev/null 2>&1
printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests
sh "$K17/install.sh" >/dev/null 2>&1
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="python3 -m pytest -q"' ] && ci_for python \
  && ok "stacks: an empty repo that later gets Python gets pytest and Python's CI from init" \
  || fail "stacks: an empty repo that later gets Python gets pytest and Python's CI from init ($(cfg_line CHECK_TEST))"
# a CHECK_TEST line in another form than init writes is the team's: not rewritten, the command to add is named
new_repo sa-later-own-form
printf 'module t\n' > go.mod; sh "$K17/install.sh" >/dev/null 2>&1
sed "s/^CHECK_TEST=.*/CHECK_TEST='go test -race .\/...'/" .slickrails/config.sh > "$WORK/sa-cfg" && cat "$WORK/sa-cfg" > .slickrails/config.sh
cp .slickrails/config.sh "$WORK/sa-cfg-before"
mkdir web; printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
SA_OUT="$(sh "$K17/install.sh" 2>&1)"
# (the one-stack ci.yml is replaced by the one for both stacks, whose manifest line names no stack: init records the
# stack it had set up, go, and only that, so node stays new, and says so — every other line is as before)
grep -v '^# The stacks init set up\|^SLICKRAILS_STACKS=' .slickrails/config.sh | cmp -s - "$WORK/sa-cfg-before" \
  && [ "$(sed -n 's/^SLICKRAILS_STACKS=//p' .slickrails/config.sh)" = '"go:."' ] \
  && case "$SA_OUT" in *"CHECK_TEST in .slickrails/config.sh is not one line"*"nothing was added"*"(cd web && npm test --if-present)"*) true;; *) false;; esac \
  && case "$SA_OUT" in *"~ .slickrails/config.sh: recorded the stack the old ci.yml set up (go)"*) true;; *) false;; esac \
  && ok "stacks: a CHECK_TEST in the team's own form is left alone, nothing of the stack is added, the commands are named" \
  || fail "stacks: a CHECK_TEST in the team's own form is left alone, nothing of the stack is added, the commands are named ($(cfg_line CHECK_TEST) / $(cfg_line CHECK_TYPECHECK); $(printf '%s' "$SA_OUT" | grep -i 'by hand'))"
# ...and a stack that could not be added is not recorded: status keeps naming it after the init
ST_OUT="$(sh "$K17/scripts/status.sh" 2>&1)"
case "$ST_OUT" in *"slickrails init adds them"*) false;; *"new since the last init: node in web/"*"add by hand (CHECK_TEST in your own form)"*) true;; *) false;; esac \
  && ok "stacks: a stack init could not add stays new in status, which says to add it by hand" \
  || fail "stacks: a stack init could not add stays new in status, which says to add it by hand ($(printf '%s' "$ST_OUT" | grep -A2 Stacks | tr '\n' ' '))"
# ...the same repo with one changed line in its one-stack ci.yml: that ci.yml is the team's and stays, so its manifest
# line still names go and nothing goes into config.sh (SLI-328, review R-1)
new_repo sa-later-own-form-edited
printf 'module t\n' > go.mod; sh "$K17/install.sh" >/dev/null 2>&1
sed "s/^CHECK_TEST=.*/CHECK_TEST='go test -race .\/...'/" .slickrails/config.sh > "$WORK/sa-cfg" && cat "$WORK/sa-cfg" > .slickrails/config.sh
printf '# our own line\n' >> .github/workflows/ci.yml
cp .slickrails/config.sh "$WORK/sa-cfg-before"
mkdir web; printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
SA_OUT="$(sh "$K17/install.sh" 2>&1)"
cmp -s .slickrails/config.sh "$WORK/sa-cfg-before" && grep -qx '# our own line' .github/workflows/ci.yml \
  && [ -f .github/workflows/ci.yml.slickrails-new ] && case "$SA_OUT" in *"config.sh: recorded"*) false;; *) true;; esac \
  && ok "stacks: an edited one-stack ci.yml stays when a stack comes later, and config.sh is left as it was" \
  || fail "stacks: an edited one-stack ci.yml stays when a stack comes later, and config.sh is left as it was ($(diff "$WORK/sa-cfg-before" .slickrails/config.sh | tr '\n' ' '))"
# the release that brings the adapters must be ADAPTERS_SINCE or later, or the record of every new install would read
# as "unknown" (a 1.6.1): every release tag without stacks/lib.sh is below it, every tag with it at or above it
# shellcheck source=stacks/lib.sh
STACKS_DIR="$KIT_DIR/stacks"; . "$STACKS_DIR/lib.sh"; SA_SINCE="$ADAPTERS_SINCE"
SA_TAGS="$(git -C "$KIT_DIR" tag -l 'v*' 2>/dev/null)"
if [ -z "$SA_TAGS" ]; then
  printf 'SKIP  stacks: ADAPTERS_SINCE against the release tags (no v* tags here: git fetch --tags)\n'
else
  SA_BAD=""
  for SA_T in $SA_TAGS; do
    if git -C "$KIT_DIR" cat-file -e "$SA_T:stacks/lib.sh" 2>/dev/null; then
      stacks_version_lt "${SA_T#v}" "$SA_SINCE" && SA_BAD="$SA_BAD $SA_T(has stacks/, below $SA_SINCE)"
    else
      stacks_version_lt "${SA_T#v}" "$SA_SINCE" || SA_BAD="$SA_BAD $SA_T(no stacks/, not below $SA_SINCE)"
    fi
  done
  [ -n "$SA_SINCE" ] && [ -z "$SA_BAD" ] && ok "stacks: ADAPTERS_SINCE ($SA_SINCE) fits the release tags: below it no stacks/, from it on stacks/" \
    || fail "stacks: ADAPTERS_SINCE (${SA_SINCE:-unreadable}) fits the release tags:$SA_BAD"
fi
# & and | in a folder name would be read by the tools that rewrite config.sh (sed): such a folder is named, not added,
# and the record of the stacks stays intact when a later init adds a stack
new_repo sa-later-amp
mkdir 'R&D' 'a|b' web; printf 'module t\n' > 'R&D/go.mod'; printf 'module u\n' > 'a|b/go.mod'
printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
SA_OUT="$(sh "$K17/install.sh" 2>&1)"
printf 'module r\n' > Cargo.toml.tmp && mkdir api && mv Cargo.toml.tmp api/Cargo.toml
sh "$K17/install.sh" >/dev/null 2>&1; SA_RC=$?
[ "$SA_RC" -eq 0 ] && sh -n .slickrails/config.sh && [ "$(cfg_line SLICKRAILS_STACKS)" = 'SLICKRAILS_STACKS="node:web rust:api"' ] \
  && case "$SA_OUT" in *"go in R?D/ is not checked"*) true;; *) false;; esac && case "$SA_OUT" in *"go in a?b/ is not checked"*) true;; *) false;; esac \
  && ok "stacks: folders with & or | are named, not added, and a later init keeps config.sh intact" \
  || fail "stacks: folders with & or | are named, not added, and a later init keeps config.sh intact (exit $SA_RC; $(cfg_line SLICKRAILS_STACKS))"
# a repo with its own ci.yml: the manifest has no CI line, which must not read as "no stack" (the root stack new on
# every init, its check added twice); a new install records its stack, an older one is unknown and left alone
new_repo sa-own-ci
printf '{"name":"t","scripts":{"test":"vitest run"}}' > package.json; mkdir -p .github/workflows; printf 'name: own\n' > .github/workflows/ci.yml
sh "$K17/install.sh" >/dev/null 2>&1; cp .slickrails/config.sh "$WORK/sa-cfg-before"
sh "$K17/install.sh" >/dev/null 2>&1
cmp -s .slickrails/config.sh "$WORK/sa-cfg-before" && case "$(sh "$K17/scripts/status.sh" 2>&1)" in *"new since"*) false;; *) true;; esac \
  && ok "stacks: with its own ci.yml the root stack is not new on the next init" \
  || fail "stacks: with its own ci.yml the root stack is not new on the next init ($(cfg_line CHECK_TEST))"
grep -v 'SLICKRAILS_STACKS' .slickrails/config.sh > "$WORK/sa-cfg" && cat "$WORK/sa-cfg" > .slickrails/config.sh; cp .slickrails/config.sh "$WORK/sa-cfg-before"
sh "$K17/install.sh" >/dev/null 2>&1
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="npm test --if-present"' ] && [ "$(cfg_line SLICKRAILS_STACKS)" = 'SLICKRAILS_STACKS="node:."' ] \
  && ok "stacks: ...and an install with its own ci.yml and no record adds nothing, it only records the stack" \
  || fail "stacks: ...and an install with its own ci.yml and no record adds nothing, it only records the stack ($(cfg_line CHECK_TEST) / $(cfg_line SLICKRAILS_STACKS))"
# what an install by a kit before the adapters set up is unknown: status says so, init adds nothing and records the
# stacks as found now (with a line); the same without a manifest, and with a manifest whose version cannot be read
for SA_CASE in old-kit no-manifest no-version; do
  new_repo "sa-unknown-$SA_CASE"
  printf 'module t\n' > go.mod; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  case "$SA_CASE" in
    # an install by a kit before the adapters: its manifest names that kit (not this one, which may be past 1.7.0)
    old-kit)     sed '1s/^# slickrails [0-9.]* /# slickrails 1.6.0 /' .slickrails/manifest > "$WORK/sa-man" && cat "$WORK/sa-man" > .slickrails/manifest;;
    no-manifest) rm .slickrails/manifest;;
    no-version)  sed '1s/.*/# slickrails — what the installer placed/' .slickrails/manifest > "$WORK/sa-man" && cat "$WORK/sa-man" > .slickrails/manifest;;
  esac
  cp .slickrails/config.sh "$WORK/sa-cfg-before"; mkdir web
  printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
  ST_OUT="$(sh "$K17/scripts/status.sh" 2>&1)"
  SA_OUT="$(sh "$K17/install.sh" 2>&1)"
  case "$ST_OUT" in *"new since"*) false;; *"recorded stacks: unknown"*"slickrails init records them"*) true;; *) false;; esac \
    && [ "$(grep -v '^SLICKRAILS_STACKS=\|^# The stacks init' .slickrails/config.sh)" = "$(cat "$WORK/sa-cfg-before")" ] \
    && [ "$(cfg_line SLICKRAILS_STACKS)" = 'SLICKRAILS_STACKS="go:. node:web"' ] \
    && case "$SA_OUT" in *"stacks recorded as found now (go, node in web/)"*"no check was added"*) true;; *) false;; esac \
    && ok "stacks: $SA_CASE: the earlier set-up is unknown, status says so, init adds nothing and records the stacks" \
    || fail "stacks: $SA_CASE: the earlier set-up is unknown, status says so, init adds nothing and records the stacks ($(cfg_line CHECK_TEST) / $(cfg_line SLICKRAILS_STACKS))"
done
# a config.sh the team edited may end without a newline: the record goes on a line of its own, and sourcing the file
# prints nothing and keeps the last value
new_repo sa-unknown-no-eol
printf 'module t\n' > go.mod; sh "$KIT_DIR/install.sh" >/dev/null 2>&1; rm .slickrails/manifest
printf 'REVIEW_ON_ERROR="block"' >> .slickrails/config.sh
sh "$K17/install.sh" >/dev/null 2>&1
SA_SRC="$(sh -c '. ./.slickrails/config.sh && printf "%s" "$REVIEW_ON_ERROR"' 2>&1)"
[ "$SA_SRC" = "block" ] && [ "$(cfg_line SLICKRAILS_STACKS)" = 'SLICKRAILS_STACKS="go:."' ] \
  && ok "stacks: a config.sh without a final newline gets the record on its own line" \
  || fail "stacks: a config.sh without a final newline gets the record on its own line (sourced: $SA_SRC; $(tail -n 2 .slickrails/config.sh | tr '\n' ' '))"
# ---- PHP/Laravel adapter: detection, checks, the pre-commit helper (SLI-305, part 1) (needs the section above) ----
# stand-ins for php, composer and pint: each writes "<tool> <folder it ran in> <args>" to a log; `php -l` reads the
# file from stdin and fails on the word SYNTAX_ERROR, a pint fails on the word UGLY in a file it is given
PH_BIN="$WORK/php-bin"; PH_LOG="$WORK/php-calls.log"; mkdir -p "$PH_BIN"
# `php -r` (php-check.sh reads composer audit's JSON with json_decode) goes to the real php, when there is one
PH_REAL="$(command -v php 2>/dev/null || true)"
cat > "$PH_BIN/php" <<PHSTUB
#!/bin/sh
case " \$* " in *" -r "*) exec "$PH_REAL" "\$@";; esac
if [ "\$1" = "-l" ]; then
  if grep -q SYNTAX_ERROR; then echo "PHP Parse error: syntax error in Standard input code"; exit 255; fi
  echo "php -l \$(basename "\$(pwd)")" >> "$PH_LOG"; echo "No syntax errors detected in Standard input code"; exit 0
fi
echo "php \$(basename "\$(pwd)") \$*" >> "$PH_LOG"
PHSTUB
printf '#!/bin/sh\necho "composer $(basename "$(pwd)") $*" >> "%s"\n' "$PH_LOG" > "$PH_BIN/composer"
chmod +x "$PH_BIN/php" "$PH_BIN/composer"
# PH_NONE: this PATH without php, composer and pint. Only those go: a folder of the PATH that has none of them stays as
# it is (Git for Windows starts a hook's sh from the PATH and needs the real sh.exe, not a launcher script); one that
# has them (GitHub's Linux runner: php in /usr/bin; Homebrew) is replaced by launchers for its other programs.
PH_NONE=""; PH_N=0; PH_IFS="$IFS"; IFS=:
for PH_D in $PATH; do
  IFS="$PH_IFS"
  PH_HAS=0; for F in "$PH_D"/php* "$PH_D"/composer* "$PH_D"/pint "$PH_D"/pint.*; do [ -e "$F" ] && PH_HAS=1; done
  if [ "$PH_HAS" = 1 ]; then
    PH_N=$((PH_N + 1)); PH_L="$WORK/php-none-$PH_N"; mkdir -p "$PH_L"
    for F in "$PH_D"/*; do
      B="${F##*/}"; B="${B%.exe}"
      case "$B" in php*|composer*|pint|*.dll|*.*) continue;; esac
      [ -f "$F" ] && [ -x "$F" ] && [ ! -e "$PH_L/$B" ] && printf '#!/bin/sh\nexec "%s" "$@"\n' "$F" > "$PH_L/$B" && chmod +x "$PH_L/$B"
    done
    PH_D="$PH_L"
  fi
  PH_NONE="${PH_NONE:+$PH_NONE:}$PH_D"; IFS=:
done
IFS="$PH_IFS"
command -v php >/dev/null 2>&1 && PATH="$PH_NONE" command -v php >/dev/null 2>&1 && fail "php: the test PATH without php still has php ($(PATH="$PH_NONE" command -v php))"
ph_run() { # ph_run <VAR> [PATH]: runs the command config.sh holds in VAR as the hooks do; output in PH_OUT, exit in PH_RC
  # as on a laptop: CI and GITHUB_ACTIONS, set when this suite runs in GitHub Actions, would skip the local audit.
  # A test that wants CI sets PH_CI / PH_GHA.
  : > "$PH_LOG"; PH_P="${2:-$PH_BIN:$PATH}"
  PH_OUT="$( . ./.slickrails/config.sh; eval "PH_CMD=\${$1}"; CI="${PH_CI:-}" GITHUB_ACTIONS="${PH_GHA:-}" PATH="$PH_P" sh -c "$PH_CMD" 2>&1)"; PH_RC=$?
}
# a Laravel app (composer.json, artisan, Laravel's own package.json for Vite) with its code in laravel/
ph_laravel() { # ph_laravel <dir> [composer scripts JSON]
  mkdir -p "$1/tests" "$1/app" "$1/vendor"; : > "$1/artisan"; : > "$1/vendor/autoload.php"   # vendor/: composer install ran
  printf '{"require":{"laravel/framework":"^12.0"},"require-dev":{"larastan/larastan":"^3.0"},"scripts":{%s}}\n' "${2:-}" > "$1/composer.json"
  printf '{"private":true,"type":"module","scripts":{"build":"vite build","dev":"vite"},"devDependencies":{"vite":"^6","tailwindcss":"^4"}}\n' > "$1/package.json"
}
new_repo ph-sub
ph_laravel laravel '"analyse":"phpstan analyse"'
PH_INIT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="(cd laravel && sh ../.slickrails/php-check.sh php artisan test)"' ] \
  && [ "$(cfg_line CHECK_TYPECHECK)" = 'CHECK_TYPECHECK="(cd laravel && sh ../.slickrails/php-check.sh audit && sh ../.slickrails/php-check.sh composer analyse)"' ] \
  && [ "$(cfg_line CHECK_LINT_STAGED)" = 'CHECK_LINT_STAGED="sh .slickrails/php-check.sh staged laravel"' ] \
  && [ -f .slickrails/php-check.sh ] && case "$PH_INIT" in *"Detected stacks: php in laravel/"*) true;; *) false;; esac \
  && ok "php: Laravel in laravel/ is found; tests, composer analyse and the staged PHP check run there" \
  || fail "php: Laravel in laravel/ is found; tests, composer analyse and the staged PHP check run there ($(cfg_line CHECK_TEST) / $(cfg_line CHECK_TYPECHECK) / $(cfg_line CHECK_LINT_STAGED); $(printf '%s' "$PH_INIT" | grep -i detected))"
case "$PH_INIT" in *node*) fail "php: Laravel's own package.json (Vite, no tests) does not make the repo Node";;
  *) ok "php: Laravel's own package.json (Vite, no tests) does not make the repo Node";; esac
ph_run CHECK_TEST
[ "$PH_RC" -eq 0 ] && [ "$(cat "$PH_LOG")" = "php laravel artisan test" ] && ok "php: ...and CHECK_TEST runs php artisan test in laravel/" \
  || fail "php: ...and CHECK_TEST runs php artisan test in laravel/ (exit $PH_RC: $(cat "$PH_LOG") $PH_OUT)"
ph_run CHECK_TYPECHECK
[ "$PH_RC" -eq 0 ] && [ "$(cat "$PH_LOG")" = "composer laravel analyse" ] && ok "php: ...and CHECK_TYPECHECK runs composer analyse in laravel/" \
  || fail "php: ...and CHECK_TYPECHECK runs composer analyse in laravel/ (exit $PH_RC: $(cat "$PH_LOG") $PH_OUT)"
# no php or composer where the hooks run: the pre-push checks are red and say what is missing and how to fix it
ph_run CHECK_TEST "$PH_NONE"
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"php not found in the hook PATH"*"fix:"*) true;; *) false;; esac \
  && ok "php: without php, CHECK_TEST is red and says php is missing and how to fix it" \
  || fail "php: without php, CHECK_TEST is red and says php is missing and how to fix it (exit $PH_RC: $PH_OUT)"
mkdir -p "$WORK/php-only"; cp "$PH_BIN/php" "$WORK/php-only/php"
ph_run CHECK_TYPECHECK "$WORK/php-only:$PH_NONE"
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"composer not found in the hook PATH"*"fix:"*) true;; *) false;; esac \
  && ok "php: without composer, CHECK_TYPECHECK (composer analyse) is red and says composer is missing" \
  || fail "php: without composer, CHECK_TYPECHECK (composer analyse) is red and says composer is missing (exit $PH_RC: $PH_OUT)"
# without vendor/ (no composer install yet): the same clear line as for vendor/bin/*, for artisan and composer scripts
mv laravel/vendor "$WORK/ph-vendor"
ph_run CHECK_TEST
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"vendor/ not found in laravel/ — run composer install there"*) true;; *) false;; esac && [ ! -s "$PH_LOG" ] \
  && ok "php: without vendor/, php artisan test is red and says to run composer install" \
  || fail "php: without vendor/, php artisan test is red and says to run composer install (exit $PH_RC: $PH_OUT)"
ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"vendor/ not found in laravel/ — run composer install there"*) true;; *) false;; esac \
  && ok "php: without vendor/, composer analyse is red and says to run composer install" \
  || fail "php: without vendor/, composer analyse is red and says to run composer install (exit $PH_RC: $PH_OUT)"
mv "$WORK/ph-vendor" laravel/vendor
# Laravel in the root, next to its Vite package.json: php only, the package.json is named as not checked
new_repo ph-root
ph_laravel .
PH_INIT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="sh .slickrails/php-check.sh php artisan test"' ] \
  && [ "$(cfg_line CHECK_LINT_STAGED)" = 'CHECK_LINT_STAGED="sh .slickrails/php-check.sh staged ."' ] \
  && case "$PH_INIT" in *"Detected stack: php"*"package.json has no test or typecheck script — not checked as a node project"*) true;; *) false;; esac \
  && ok "php: Laravel in the root is php only; its package.json is named as not checked" \
  || fail "php: Laravel in the root is php only; its package.json is named as not checked ($(cfg_line CHECK_TEST); $(printf '%s' "$PH_INIT" | grep -i 'detected\|package.json'))"
# Larastan installed but no phpstan.neon and no analyse script (as in a reference repo): no typecheck that cannot run, but a
# clear line in config.sh and in init's output
[ "$(cfg_line CHECK_TYPECHECK)" = 'CHECK_TYPECHECK="sh .slickrails/php-check.sh audit"' ] && grep -q '^# PHP: PHPStan/Larastan is installed, but there is no phpstan.neon' .slickrails/config.sh \
  && case "$PH_INIT" in *"PHPStan/Larastan is installed, but there is no phpstan.neon"*) true;; *) false;; esac \
  && ok "php: Larastan without phpstan.neon or analyse script gets no PHPStan run (only the audit), and a line in config.sh and init's output" \
  || fail "php: Larastan without phpstan.neon or analyse script gets no typecheck, and a line in config.sh and init's output ($(cfg_line CHECK_TYPECHECK); $(grep '^# PHP' .slickrails/config.sh))"
# (both inits by a kit with adapters: an older kit's install is "unknown" and gets its stacks recorded)
new_repo ph-root-again; ph_laravel .; sh "$K17/install.sh" >/dev/null 2>&1
cp .slickrails/config.sh "$WORK/ph-cfg"; sh "$K17/install.sh" >/dev/null 2>&1
cmp -s .slickrails/config.sh "$WORK/ph-cfg" && ok "php: a second init of a PHP repo adds nothing twice" \
  || fail "php: a second init of a PHP repo adds nothing twice ($(diff "$WORK/ph-cfg" .slickrails/config.sh | tr '\n' ' '))"
# PHPStan with its own config, no analyse script: vendor/bin/phpstan (phpstan.neon or phpstan.neon.dist)
for PH_NEON in phpstan.neon phpstan.neon.dist; do
  new_repo ph-neon; ph_laravel .; : > "$PH_NEON"
  sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  [ "$(cfg_line CHECK_TYPECHECK)" = 'CHECK_TYPECHECK="sh .slickrails/php-check.sh audit && sh .slickrails/php-check.sh vendor/bin/phpstan analyse --no-progress"' ] \
    && ok "php: $PH_NEON without analyse script runs vendor/bin/phpstan" || fail "php: $PH_NEON without analyse script runs vendor/bin/phpstan ($(cfg_line CHECK_TYPECHECK))"
done
ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"vendor/bin/phpstan"*"composer install"*) true;; *) false;; esac \
  && ok "php: ...without vendor/ it is red and says to run composer install" || fail "php: ...without vendor/ it is red and says to run composer install (exit $PH_RC: $PH_OUT)"
mkdir -p vendor/bin; printf '#!/bin/sh\necho "phpstan $*" >> "%s"\n' "$PH_LOG" > vendor/bin/phpstan
ph_run CHECK_TYPECHECK
[ "$PH_RC" -eq 0 ] && [ "$(cat "$PH_LOG")" = "php ph-neon vendor/bin/phpstan analyse --no-progress" ] \
  && ok "php: ...with vendor/ it runs phpstan through php" || fail "php: ...with vendor/ it runs phpstan through php (exit $PH_RC: $(cat "$PH_LOG") $PH_OUT)"
# PHP without Laravel: PHPUnit with its config
new_repo ph-plain
printf '{"require-dev":{"phpunit/phpunit":"^11"}}\n' > composer.json; : > phpunit.xml.dist
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="sh .slickrails/php-check.sh vendor/bin/phpunit"' ] && [ "$(cfg_line CHECK_TYPECHECK)" = 'CHECK_TYPECHECK="sh .slickrails/php-check.sh audit"' ] \
  && ! grep -q '^# PHP' .slickrails/config.sh \
  && ok "php: PHP without Laravel runs vendor/bin/phpunit (no PHPStan, no line about it; the audit as typecheck)" \
  || fail "php: PHP without Laravel runs vendor/bin/phpunit ($(cfg_line CHECK_TEST) / $(cfg_line CHECK_TYPECHECK))"
# Composer only for assets (as in a reference repo: npm-asset/* only, no PHP code, no tests): php in the root, nothing to run
new_repo ph-assets
printf '{"require":{"npm-asset/jquery":"^3.7"}}\n' > composer.json
PH_INIT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST=""' ] && [ "$(cfg_line CHECK_TYPECHECK)" = 'CHECK_TYPECHECK="sh .slickrails/php-check.sh audit"' ] \
  && case "$PH_INIT" in *"Detected stack: php"*"CHECK_TEST in .slickrails/config.sh is empty"*) true;; *) false;; esac \
  && ok "php: composer.json without artisan or phpunit.xml is php with only the audit to run, and init says no tests" \
  || fail "php: composer.json without artisan or phpunit.xml is php with nothing to run ($(cfg_line CHECK_TEST); $(printf '%s' "$PH_INIT" | grep -i 'detected\|no test'))"
# a TypeScript repo gets no PHP part
new_repo ph-ts
printf '{"name":"t","scripts":{"test":"vitest run"}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ ! -f .slickrails/php-check.sh ] && [ "$(cfg_line CHECK_LINT_STAGED)" = 'CHECK_LINT_STAGED=""' ] \
  && ok "php: a TypeScript repo gets no PHP helper and no staged check" || fail "php: a TypeScript repo gets no PHP helper and no staged check"
# the pre-commit hook in a Laravel repo (code in laravel/): php -l on the staged files, pint --test when there,
# and the PHPStan baseline may shrink but not grow
new_repo ph-commit
ph_laravel laravel '"analyse":"phpstan analyse"'
printf 'parameters:\n\tignoreErrors:\n\t\t-\n\t\t\tmessage: "#a#"\n\t\t\tcount: 2\n\t\t\tpath: app/A.php\n' > laravel/phpstan-baseline.neon
sh "$KIT_DIR/install.sh" >/dev/null 2>&1; git add -A; git commit -qm init --no-verify
ph_commit() { # ph_commit <PATH> <message>: commits what is staged with the hooks; output in PH_OUT, exit in PH_RC
  # SLICKRAILS_KNOWN_DIRS empty: the hook searches no known places (Homebrew, /usr/local/bin), so PH_NONE really has no
  # php or pint, on a laptop with Homebrew as on a CI runner
  PH_OUT="$(PATH="$1" SLICKRAILS_KNOWN_DIRS='' git commit -qm "$2" 2>&1)"; PH_RC=$?
}
printf '<?php\necho SYNTAX_ERROR\n' > laravel/app/Bad.php; git add laravel/app/Bad.php
ph_commit "$PH_BIN:$PATH" bad
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"PHP syntax error in: laravel/app/Bad.php"*) true;; *) false;; esac \
  && ok "php: pre-commit blocks a staged PHP file with a syntax error" || fail "php: pre-commit blocks a staged PHP file with a syntax error (exit $PH_RC: $PH_OUT)"
# without php the commit goes on, with one line that says nothing was checked and how to fix it
ph_commit "$PH_NONE" bad-no-php
[ "$PH_RC" -eq 0 ] && [ "$(printf '%s\n' "$PH_OUT" | grep -c 'php not found in the hook PATH — PHP syntax not checked (fix:')" = 1 ] \
  && ok "php: without php, pre-commit is not red but says PHP syntax was not checked, once" \
  || fail "php: without php, pre-commit is not red but says PHP syntax was not checked, once (exit $PH_RC: $PH_OUT)"
# no pint: a yellow line, once, and the commit goes on; a Blade template is not given to php -l
printf '<?php\necho 1;\n' > laravel/app/A.php; printf '<?php\necho 2;\n' > laravel/app/B.php; printf '{!! SYNTAX_ERROR !!}\n' > laravel/app/v.blade.php
git add -A; : > "$PH_LOG"
ph_commit "$PH_BIN:$PATH" no-pint
[ "$PH_RC" -eq 0 ] && [ "$(printf '%s\n' "$PH_OUT" | grep -c 'pint not found')" = 1 ] && [ "$(grep -c '^php -l' "$PH_LOG")" = 2 ] \
  && ok "php: without pint, pre-commit says once that code style was not checked; php -l ran on the two PHP files, not the Blade one" \
  || fail "php: without pint, pre-commit says once that code style was not checked (exit $PH_RC: $PH_OUT; $(tr '\n' ';' < "$PH_LOG"))"
# the project's pint: run in laravel/ with the files as seen from there; red on a style issue
mkdir -p laravel/vendor/bin
printf '#!/bin/sh\n' > "$WORK/pint.php"
cat > "$PH_BIN/php" <<PHSTUB2
#!/bin/sh
case " \$* " in *" -r "*) exec "$PH_REAL" "\$@";; esac
if [ "\$1" = "-l" ]; then
  if grep -q SYNTAX_ERROR; then echo "PHP Parse error: syntax error in Standard input code"; exit 255; fi
  echo "php -l \$(basename "\$(pwd)")" >> "$PH_LOG"; exit 0
fi
if [ "\$1" = "vendor/bin/pint" ]; then
  shift; echo "pint \$(basename "\$(pwd)") \$*" >> "$PH_LOG"
  for F in "\$@"; do case "\$F" in -*) ;; *) grep -q UGLY "\$F" && exit 1;; esac; done; exit 0
fi
echo "php \$(basename "\$(pwd)") \$*" >> "$PH_LOG"
PHSTUB2
: > laravel/vendor/bin/pint; printf 'laravel/vendor/\n' >> .gitignore
printf '<?php\necho 3;\n' > laravel/app/C.php; git add laravel/app/C.php .gitignore; : > "$PH_LOG"
ph_commit "$PH_BIN:$PATH" pint-ok
[ "$PH_RC" -eq 0 ] && grep -q '^pint laravel --test app/C.php$' "$PH_LOG" \
  && ok "php: pre-commit runs the project's pint --test in laravel/ on the staged files" \
  || fail "php: pre-commit runs the project's pint --test in laravel/ on the staged files (exit $PH_RC: $PH_OUT; $(tr '\n' ';' < "$PH_LOG"))"
printf '<?php\necho UGLY;\n' > laravel/app/D.php; git add laravel/app/D.php
ph_commit "$PH_BIN:$PATH" pint-red
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"pint --test found code style issues"*) true;; *) false;; esac \
  && ok "php: pre-commit blocks what pint --test finds" || fail "php: pre-commit blocks what pint --test finds (exit $PH_RC: $PH_OUT)"
git reset -q laravel/app/D.php; rm laravel/app/D.php
# SLI-324 A13: pint reads the working copy, php -l the index. A style issue that is staged but fixed only in the
# working copy must not pass: such a commit is blocked with what to do
printf '<?php\necho UGLY;\n' > laravel/app/D.php; git add laravel/app/D.php; printf '<?php\necho 4;\n' > laravel/app/D.php
ph_commit "$PH_BIN:$PATH" pint-unstaged-fix
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"laravel/app/D.php"*"restage"*"stash"*) true;; *) false;; esac \
  && ok "php: a staged style issue fixed only in the working copy is blocked (restage or stash)" \
  || fail "php: a staged style issue fixed only in the working copy is blocked (exit $PH_RC: $PH_OUT)"
git reset -q laravel/app/D.php; rm laravel/app/D.php
# the baseline: one more ignored error than in HEAD is blocked, one less is fine
printf 'parameters:\n\tignoreErrors:\n\t\t-\n\t\t\tmessage: "#a#"\n\t\t\tcount: 2\n\t\t\tpath: app/A.php\n\t\t-\n\t\t\tmessage: "#b#"\n\t\t\tcount: 1\n\t\t\tpath: app/B.php\n' > laravel/phpstan-baseline.neon
git add laravel/phpstan-baseline.neon
ph_commit "$PH_BIN:$PATH" baseline-grows
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"laravel/phpstan-baseline.neon grows from 2 to 3"*) true;; *) false;; esac \
  && ok "php: pre-commit blocks a PHPStan baseline with more entries than in HEAD" || fail "php: pre-commit blocks a PHPStan baseline with more entries than in HEAD (exit $PH_RC: $PH_OUT)"
ph_commit "$PH_NONE" baseline-grows-no-php
[ "$PH_RC" -ne 0 ] && ok "php: ...also without php (the baseline check needs no php)" || fail "php: ...also without php (exit $PH_RC: $PH_OUT)"
printf 'parameters:\n\tignoreErrors:\n\t\t-\n\t\t\tmessage: "#a#"\n\t\t\tcount: 1\n\t\t\tpath: app/A.php\n' > laravel/phpstan-baseline.neon
git add laravel/phpstan-baseline.neon
ph_commit "$PH_BIN:$PATH" baseline-shrinks
[ "$PH_RC" -eq 0 ] && ok "php: pre-commit lets a smaller PHPStan baseline through" || fail "php: pre-commit lets a smaller PHPStan baseline through (exit $PH_RC: $PH_OUT)"
# file and folder names the shell or sed would read: a space, &, | (in a folder "my app"). Windows file names cannot
# hold | (NTFS), so that one is left out there
PH_PIPE=1; PH_ODD_PINT='app/a b.php app/and&.php app/x|y.php'
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*)
  PH_PIPE=0; PH_ODD_PINT='app/a b.php app/and&.php'
  printf 'SKIP  php: a file name with | (Windows file names cannot hold it)\n';;
esac
new_repo ph-odd-names
ph_laravel "my app"; sh "$KIT_DIR/install.sh" >/dev/null 2>&1; git add -A; git commit -qm init --no-verify
mkdir -p "my app/vendor/bin"; : > "my app/vendor/bin/pint"; printf 'my app/vendor/\n' >> .gitignore
printf '<?php\necho 1;\n' > "my app/app/a b.php"; printf '<?php\necho 2;\n' > "my app/app/and&.php"
[ "$PH_PIPE" = 1 ] && printf '<?php\necho 3;\n' > "my app/app/x|y.php"
git add -A; : > "$PH_LOG"
ph_commit "$PH_BIN:$PATH" odd-ok
[ "$PH_RC" -eq 0 ] && grep -qxF "pint my app --test $PH_ODD_PINT" "$PH_LOG" \
  && ok "php: names with a space, & and | (folder 'my app'): php -l and pint get them whole" \
  || fail "php: names with a space, & and | (folder 'my app'): php -l and pint get them whole (exit $PH_RC: $PH_OUT; $(tr '\n' ';' < "$PH_LOG"))"
for PH_F in "a b.php" "and&.php" "x|y.php"; do
  [ "$PH_F" = "x|y.php" ] && [ "$PH_PIPE" = 0 ] && continue
  printf '<?php\necho SYNTAX_ERROR;\n' > "my app/app/$PH_F"; git add "my app/app/$PH_F"
  ph_commit "$PH_BIN:$PATH" odd-bad
  [ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"my app/app/$PH_F:"*"Parse error"*"PHP syntax error in: my app/app/$PH_F"*) true;; *) false;; esac \
    && case "$PH_OUT" in *"bad flag"*|*"sed:"*) false;; *) true;; esac \
    && ok "php: a syntax error in '$PH_F' is blocked and named as it is" \
    || fail "php: a syntax error in '$PH_F' is blocked and named as it is (exit $PH_RC: $PH_OUT)"
  git checkout -q HEAD -- "my app/app/$PH_F"
done
# a repo that already has a staged lint (lint-staged for its frontend) and gets Laravel later: the PHP check is added
# behind it, not instead of it
new_repo ph-later
printf '{"name":"t","packageManager":"pnpm@10.32.1","scripts":{"test":"vitest run"}}' > package.json
sh "$K17/install.sh" >/dev/null 2>&1
sed 's/^CHECK_LINT_STAGED=.*/CHECK_LINT_STAGED="pnpm exec lint-staged"/' .slickrails/config.sh > "$WORK/ph-cfg" && cat "$WORK/ph-cfg" > .slickrails/config.sh
ph_laravel laravel
PH_INIT="$(sh "$K17/install.sh" 2>&1)"
[ "$(cfg_line CHECK_LINT_STAGED)" = 'CHECK_LINT_STAGED="pnpm exec lint-staged && sh .slickrails/php-check.sh staged laravel"' ] \
  && [ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="pnpm run --if-present test && (cd laravel && sh ../.slickrails/php-check.sh php artisan test)"' ] \
  && [ -f .slickrails/php-check.sh ] && grep -q '^# (in laravel/) PHP: PHPStan/Larastan is installed' .slickrails/config.sh \
  && ok "php: Laravel added later: its staged check goes behind the existing lint-staged, its tests behind the team's" \
  || fail "php: Laravel added later: its staged check goes behind the existing lint-staged ($(cfg_line CHECK_LINT_STAGED) / $(cfg_line CHECK_TEST))"
# ...with CHECK_LINT_STAGED in the team's own form (single quotes): init adds nothing of PHP, status says why
new_repo ph-later-own
printf '{"name":"t","packageManager":"pnpm@10.32.1","scripts":{"test":"vitest run"}}' > package.json
sh "$K17/install.sh" >/dev/null 2>&1
sed "s/^CHECK_LINT_STAGED=.*/CHECK_LINT_STAGED='pnpm exec lint-staged'/" .slickrails/config.sh > "$WORK/ph-cfg" && cat "$WORK/ph-cfg" > .slickrails/config.sh
ph_laravel laravel
PH_ST="$(sh "$K17/scripts/status.sh" 2>&1)"; PH_INIT="$(sh "$K17/install.sh" 2>&1)"
case "$PH_ST" in *"new since the last init: php in laravel/"*"CHECK_LINT_STAGED in your own form"*) true;; *) false;; esac \
  && [ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="pnpm run --if-present test"' ] \
  && case "$PH_INIT" in *"CHECK_LINT_STAGED in .slickrails/config.sh is not one line"*"staged: sh .slickrails/php-check.sh staged laravel"*) true;; *) false;; esac \
  && ok "php: a CHECK_LINT_STAGED in the team's own form: init adds nothing of PHP and prints it, status says why" \
  || fail "php: a CHECK_LINT_STAGED in the team's own form: init adds nothing of PHP and prints it ($(cfg_line CHECK_TEST); $(printf '%s' "$PH_ST" | grep 'new since'))"
# ---- PHP/Laravel adapter, part 2: CI (SLI-305) (needs the section above) ----
# PHP in the root and PHP alone in one folder (laravel/) get a ci.yml that sets it up there
ph_laravel2() { mkdir -p "$1/tests"; : > "$1/artisan"; printf '{"require":{"laravel/framework":"^12.0"}}\n' > "$1/composer.json"; }
new_repo ph-ci-sub; ph_laravel2 laravel
PH_INIT="$(sh "$KIT_DIR/install.sh" 2>&1)"
PHP_CI="$WORK/ph-ci-sub.yml"; cp .github/workflows/ci.yml "$PHP_CI"
ci_for "php in laravel/" && case "$PH_INIT" in *"CI:"*) false;; *) true;; esac \
  && ok "php: Laravel only in laravel/ gets PHP's CI as its ci.yml, without a CI warning" \
  || fail "php: Laravel only in laravel/ gets PHP's CI as its ci.yml, without a CI warning ($(printf '%s' "$PH_INIT" | grep 'CI:'))"
new_repo ph-ci-root; ph_laravel2 .
PH_INIT="$(sh "$KIT_DIR/install.sh" 2>&1)"
ci_for php && case "$PH_INIT" in *"CI:"*) false;; *) true;; esac \
  && ok "php: Laravel in the root gets PHP's CI, without a CI warning" \
  || fail "php: Laravel in the root gets PHP's CI, without a CI warning ($(printf '%s' "$PH_INIT" | grep 'CI:'))"
# PHP in a folder next to another stack: one ci.yml that sets up both in their folders (SLI-306; before: none)
new_repo ph-ci-two; ph_laravel2 laravel; mkdir api; printf 'module t\n' > api/go.mod
PH_INIT="$(sh "$KIT_DIR/install.sh" 2>&1)"
grep -q 'name: Install (php in laravel/)' .github/workflows/ci.yml && grep -q 'name: Vet (go in api/)' .github/workflows/ci.yml \
  && case "$PH_INIT" in *"CI:"*) false;; *) true;; esac \
  && ok "php: PHP in a folder next to a second stack gets a ci.yml that sets up both, without a CI warning" \
  || fail "php: PHP in a folder next to a second stack gets a ci.yml that sets up both ($(printf '%s' "$PH_INIT" | grep 'CI:'))"
# what it sets up for laravel/: PHP, Composer's download cache keyed by laravel/composer.lock, the install in laravel/
grep -q 'uses: shivammathur/setup-php@' "$PHP_CI" && grep -q 'uses: actions/cache@' "$PHP_CI" \
  && grep -q "hashFiles('laravel/composer.lock')" "$PHP_CI" && grep -q 'composer config cache-files-dir' "$PHP_CI" \
  && [ "$(grep -c '^        working-directory: laravel$' "$PHP_CI")" -ge 3 ] \
  && ok "php CI: sets up PHP, caches Composer downloads by composer.lock, installs in the project's folder" \
  || fail "php CI: sets up PHP, caches Composer downloads by composer.lock, installs in the project's folder"
# security-php.yml finds the folder itself: its step, taken out and run as the workflow would run it
PHP_SEC="$KIT_DIR/templates/workflows/security-php.yml"
awk '/id: php$/{f=1; next} f && /^        run: \|/{r=1; next} r && /^      - /{exit} r {sub(/^          /, ""); print}' "$PHP_SEC" > "$WORK/ci-php-find.sh"
ph_find() { : > "$WORK/gh-out"; GITHUB_OUTPUT="$WORK/gh-out" bash -e "$WORK/ci-php-find.sh" >/dev/null 2>&1; sed -n 's/^dir=//p' "$WORK/gh-out"; }
# its search and init's detection (php_detect via stacks_detect) give the same folder: one rule, checked here instead of
# kept twice by hand. Cases: tooling composer.json in the root plus laravel/; a library's composer.json in api-client/
# (sorted first) plus laravel/; Laravel in the root; only a composer.json in the root; android/ with a Laravel shape
ph_detected() { # the folder stacks_detect gives php here, . for the root
  ( STACKS_DIR="$KIT_DIR/stacks"; . "$STACKS_DIR/lib.sh"; stacks_detect; for E in $STACKS; do case "$E" in php:*) stacks_dir "${E#php:}"; exit 0;; esac; done; echo none )
}
PH_FIND_BAD=""
for PH_CASE in tooling-root api-client laravel-root composer-only android; do
  new_repo "ph-ci-find-$PH_CASE"
  case "$PH_CASE" in
    tooling-root) printf '{"require-dev":{"x/cs":"*"}}' > composer.json; ph_laravel2 laravel;;
    api-client)   mkdir api-client; printf '{"name":"acme/client"}' > api-client/composer.json; ph_laravel2 laravel;;
    laravel-root) ph_laravel2 .; mkdir tools; printf '{}' > tools/composer.json;;
    composer-only) printf '{}' > composer.json;;
    android)      mkdir android; printf '{}' > android/composer.json; : > android/artisan; ph_laravel2 web;;
  esac
  PH_CI_DIR="$(ph_find)"; PH_INIT_DIR="$(ph_detected)"
  [ "$PH_CI_DIR" = "$PH_INIT_DIR" ] && [ "$PH_CI_DIR" != none ] || PH_FIND_BAD="$PH_FIND_BAD $PH_CASE(ci:'$PH_CI_DIR' init:'$PH_INIT_DIR')"
done
[ -z "$PH_FIND_BAD" ] && ok "security-php.yml: finds the PHP project in the folder init detects (root tooling + laravel/, api-client/ + laravel/, root, composer.json only, android/)" \
  || fail "security-php.yml: finds the PHP project in the folder init detects:$PH_FIND_BAD"
# style is the pre-commit hook's (on the staged files): no pint over the whole project in CI, where old style debts
# would turn it red while the hooks are green
grep -Eq 'pint --test|vendor/bin/pint' "$PHP_CI" && fail "php CI: runs no pint (the pre-commit hook checks style)" || ok "php CI: runs no pint (the pre-commit hook checks style)"
# composer audit in CI: a workflow of its own, only in PHP repos (security.yml stays what every repo gets)
new_repo ph-sec; ph_laravel2 laravel; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
cmp -s .github/workflows/security-php.yml "$PHP_SEC" && cmp -s .github/workflows/security.yml "$KIT_DIR/templates/workflows/security.yml" \
  && ok "php: a PHP repo gets security-php.yml next to the unchanged security.yml" \
  || fail "php: a PHP repo gets security-php.yml next to the unchanged security.yml"
new_repo ph-sec-ts; printf '{"name":"t","scripts":{"test":"vitest run"}}' > package.json; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ ! -e .github/workflows/security-php.yml ] && ok "php: a TypeScript repo gets no security-php.yml" || fail "php: a TypeScript repo gets no security-php.yml"
# a repo whose own workflow already runs composer audit gets no second one: init says where it runs
new_repo ph-own-audit; ph_laravel2 laravel; mkdir -p .github/workflows
printf 'name: Dependency audit\non: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: cd laravel && composer audit --locked\n' > .github/workflows/dependency-audit.yaml
PH_OWN="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ ! -e .github/workflows/security-php.yml ] && case "$PH_OWN" in *"composer audit already runs in .github/workflows/dependency-audit.yaml"*) true;; *) false;; esac \
  && ok "php: a workflow of its own with composer audit: no security-php.yml, init names the file" \
  || fail "php: a workflow of its own with composer audit: no security-php.yml, init names the file ($(printf '%s' "$PH_OWN" | grep -i audit))"
# security-php.yml itself does not count: a second init keeps it (and updates it as any kit file)
new_repo ph-own-audit2; ph_laravel2 laravel; sh "$KIT_DIR/install.sh" >/dev/null 2>&1; PH_OWN="$(sh "$KIT_DIR/install.sh" 2>&1)"
cmp -s .github/workflows/security-php.yml "$PHP_SEC" && case "$PH_OWN" in *"already runs"*) false;; *) true;; esac \
  && ok "php: ...a second init does not take the kit's own security-php.yml for one of the repo's" \
  || fail "php: ...a second init does not take the kit's own security-php.yml for one of the repo's"
grep -q 'composer audit' "$PHP_SEC" && grep -q 'working-directory: \${{ steps.php.outputs.dir }}' "$PHP_SEC" \
  && grep -q 'schedule:' "$PHP_SEC" && ok "security-php.yml: runs composer audit in the project's folder, also on a schedule" \
  || fail "security-php.yml: runs composer audit in the project's folder, also on a schedule"
# no ${{ }} inside a run script (a folder name would become shell code): the folder comes in through env
awk '/^        run: \|/{r=1; next} r && /^      - /{r=0} r' "$PHP_CI" "$PHP_SEC" | grep -q '\${{' \
  && fail "php CI, security-php.yml: no \${{ }} expression inside a run script" || ok "php CI, security-php.yml: no \${{ }} expression inside a run script"
# the audit step, run as the workflow would: --abandoned=report, so abandoned packages alone pass (composer 2.11 exits
# 1 for them with its default, abandoned=fail); advisories and errors are red
awk '/name: composer audit$/{f=1; next} f && /^        run: \|/{r=1; next} r {sub(/^          /, ""); print}' "$PHP_SEC" > "$WORK/sec-php-audit.sh"
grep -q 'composer audit --locked --no-interaction --abandoned=report' "$WORK/sec-php-audit.sh" \
  && ok "security-php.yml: audits with --abandoned=report (abandoned packages are reported, not failed)" \
  || fail "security-php.yml: audits with --abandoned=report (abandoned packages are reported, not failed)"
new_repo ph-sec-step; printf '{}' > composer.lock; mkdir -p "$WORK/sec-bin"
PH_SEC_BAD=""
for PH_X in 0:0 1:1 100:1; do
  printf '#!/bin/sh\nexit %s\n' "${PH_X%%:*}" > "$WORK/sec-bin/composer"; chmod +x "$WORK/sec-bin/composer"
  PATH="$WORK/sec-bin:$PATH" bash -e "$WORK/sec-php-audit.sh" >/dev/null 2>&1; PH_GOT=$?; [ "$PH_GOT" -ne 0 ] && PH_GOT=1
  [ "$PH_GOT" = "${PH_X#*:}" ] || PH_SEC_BAD="$PH_SEC_BAD exit-${PH_X%%:*}"
done
[ -z "$PH_SEC_BAD" ] && ok "security-php.yml: a clean audit passes, advisories and errors are red" \
  || fail "security-php.yml: a clean audit passes, advisories and errors are red (wrong for:$PH_SEC_BAD)"
# composer audit before every push, in the project's folder, only with a composer.lock: advisories are red; offline or
# too slow is said and lets the push go (the CI audit still runs); no composer is red like every PHP check
cat > "$PH_BIN/composer" <<PHCOMP
#!/bin/sh
echo "composer \$(basename "\$(pwd)") \$*" >> "$PH_LOG"
[ "\$1" = audit ] || exit 0
case "\$*" in *--format=json*) ;; *) echo "stub: the audit is read as JSON (--format=json)"; exit 99;; esac
ADV='"advisories": {
        "acme/hole": [
            {
                "advisoryId": "PKSA-1",
                "packageName": "acme/hole",
                "title": "Remote code execution",
                "cve": "CVE-2026-0001"
            }
        ]
    }'
NOADV='"advisories": []'
ABAN='"abandoned": {
        "acme/old": null,
        "acme/older": "acme/new"
    }'
# abandoned packages fail only without COMPOSER_AUDIT_ABANDONED=report (php-check.sh sets it, as CI's flag does)
AB_RC=0; [ "\${COMPOSER_AUDIT_ABANDONED:-}" = report ] || AB_RC=X
case "\${PH_AUDIT:-clean}" in
  filter)    printf '{\n    "advisories": [],\n    "filter": {\n        "evil/pkg": [{"packageName": "evil/pkg", "reason": "malware"}]\n    },\n    "cooldown": [],\n    "abandoned": []\n}\n'; exit 1;;
  cooldown)  printf '{\n    "advisories": [],\n    "filter": [],\n    "cooldown": {\n        "fresh/pkg": {"released": "2026-12-01"}\n    },\n    "abandoned": []\n}\n'; exit 1;;
  warnaban)  echo "PHP Warning:  Module \"intl\" is already loaded in Unknown on line 0"; printf '{\n    %s,\n    %s\n}\n' "\$NOADV" "\$ABAN"; [ "\$AB_RC" = X ] && exit 1; exit 0;;
  noadvkey)  printf '{\n    "abandoned": []\n}\n'; exit 0;;
  vuln)      printf '{\n    %s,\n    "abandoned": []\n}\n' "\$ADV"; exit 1;;
  abandon)   printf '{\n    %s,\n    %s\n}\n' "\$NOADV" "\$ABAN"; [ "\$AB_RC" = X ] && exit 2; exit 0;;
  abandon11) echo "Warning: from composer 2.11" >&2; printf '{\n    %s,\n    %s\n}\n' "\$NOADV" "\$ABAN"; [ "\$AB_RC" = X ] && exit 1; exit 0;;
  both)      printf '{\n    %s,\n    %s\n}\n' "\$ADV" "\$ABAN"; exit 3;;
  broken)    echo "The lock file is not up to date with the latest changes in composer.json." >&2; echo "Run composer update." >&2; exit 100;;
  garbage)   echo "Something unexpected"; echo "second line"; exit 1;;
  offline)   echo "curl error 6 while downloading https://packagist.org/api/security-advisories/: Could not resolve host: packagist.org" >&2; exit 100;;
  hang)      exec sleep 30;;
  old)       printf '\n  Command "audit" is not defined.\n\n' >&2; exit 1;;
  hangkid)   "$WORK/hang-bin/php" "\$PH_PIDF"; exit 0;;
  *)         printf '{\n    %s,\n    "abandoned": []\n}\n' "\$NOADV"; exit 0;;
esac
PHCOMP
chmod +x "$PH_BIN/composer"
if [ -z "$PH_REAL" ]; then
  printf 'SKIP  php: composer audit cases (php-check.sh reads the JSON with php -r; no real php here)\n'
else
new_repo ph-audit; ph_laravel2 laravel; printf '{"packages":[]}\n' > laravel/composer.lock
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
case "$(cfg_line CHECK_TYPECHECK)" in 'CHECK_TYPECHECK="(cd laravel && sh ../.slickrails/php-check.sh audit'*) ok "php: CHECK_TYPECHECK starts with composer audit in laravel/";;
  *) fail "php: CHECK_TYPECHECK starts with composer audit in laravel/ ($(cfg_line CHECK_TYPECHECK))";; esac
ph_run CHECK_TYPECHECK
[ "$PH_RC" -eq 0 ] && grep -q '^composer laravel audit --locked' "$PH_LOG" && ok "php: ...a clean audit is green" \
  || fail "php: ...a clean audit is green (exit $PH_RC: $PH_OUT; $(cat "$PH_LOG"))"
PH_AUDIT=vuln; export PH_AUDIT; ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *Blocked*"security advisories for: acme/hole"*) true;; *) false;; esac && ok "php: ...an advisory is red and names the package" \
  || fail "php: ...an advisory is red and names the package (exit $PH_RC: $PH_OUT)"
# the audit is read from its JSON, not from the exit code: composer 2.7-2.10 exit 2 for abandoned packages alone,
# 2.11 exits 1 for them (abandoned=fail), the same code as for an advisory. Abandoned alone is said, not red
for PH_AUDIT in abandon abandon11; do
  ph_run CHECK_TYPECHECK
  [ "$PH_RC" -eq 0 ] && case "$PH_OUT" in *"abandoned packages: acme/old acme/older"*) true;; *) false;; esac && case "$PH_OUT" in *"advisor"*) false;; *) true;; esac \
    && ok "php: ...abandoned packages alone are named, not red (stub: $PH_AUDIT)" || fail "php: ...abandoned packages alone are named, not red (stub: $PH_AUDIT; exit $PH_RC: $PH_OUT)"
done
PH_AUDIT=both; ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"security advisories for: acme/hole"*) true;; *) false;; esac && ok "php: ...advisories plus abandoned packages are red" \
  || fail "php: ...advisories plus abandoned packages are red (exit $PH_RC: $PH_OUT)"
PH_AUDIT=broken; ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"composer audit failed"*"not up to date"*) true;; *) false;; esac && case "$PH_OUT" in *"advisor"*) false;; *) true;; esac \
  && ok "php: ...another composer error is red with its first lines, not called an advisory" \
  || fail "php: ...another composer error is red with its first lines, not called an advisory (exit $PH_RC: $PH_OUT)"
# the exit code is the verdict: composer 2.11 also fails a package on its filter list (malware) or in cooldown,
# with "advisories" empty; red, with the package named
PH_AUDIT=filter; ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *Blocked*"evil/pkg"*) true;; *) false;; esac \
  && ok "php: ...a package on composer's filter list (malware), exit 1 with no advisories: red, named" \
  || fail "php: ...a package on composer's filter list (malware), exit 1 with no advisories: red, named (exit $PH_RC: $PH_OUT)"
PH_AUDIT=cooldown; ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *Blocked*"fresh/pkg"*) true;; *) false;; esac \
  && ok "php: ...a package in cooldown, exit 1: red, named" || fail "php: ...a package in cooldown, exit 1: red, named (exit $PH_RC: $PH_OUT)"
# PHP's startup warnings land on stdout before the JSON: the JSON is read from its first line
PH_AUDIT=warnaban; ph_run CHECK_TYPECHECK
[ "$PH_RC" -eq 0 ] && case "$PH_OUT" in *"abandoned packages: acme/old acme/older"*) true;; *) false;; esac \
  && ok "php: ...a PHP warning before the JSON, abandoned packages: yellow, named" \
  || fail "php: ...a PHP warning before the JSON, abandoned packages: yellow, named (exit $PH_RC: $PH_OUT)"
PH_AUDIT=noadvkey; ph_run CHECK_TYPECHECK
[ "$PH_RC" -eq 0 ] && case "$PH_OUT" in *Blocked*) false;; *) true;; esac \
  && ok "php: ...exit 0 without an \"advisories\" key: green" || fail "php: ...exit 0 without an \"advisories\" key: green (exit $PH_RC: $PH_OUT)"
# no JSON and no network message: red with the output's first lines, never a silent pass
PH_AUDIT=garbage; ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"composer audit failed"*"Something unexpected"*) true;; *) false;; esac \
  && ok "php: ...output that is no audit JSON is red with its first lines" || fail "php: ...output that is no audit JSON is red with its first lines (exit $PH_RC: $PH_OUT)"
PH_AUDIT=offline; ph_run CHECK_TYPECHECK
[ "$PH_RC" -eq 0 ] && case "$PH_OUT" in *"composer audit could not reach Packagist"*"not checked"*) true;; *) false;; esac \
  && ok "php: ...offline it says the audit was not done and lets the push go" || fail "php: ...offline it says the audit was not done (exit $PH_RC: $PH_OUT)"
# composer before 2.4 has no audit command: said in yellow, not called an advisory
PH_AUDIT=old; ph_run CHECK_TYPECHECK
[ "$PH_RC" -eq 0 ] && case "$PH_OUT" in *"composer too old for audit"*) true;; *) false;; esac && case "$PH_OUT" in *"advisor"*|*Blocked*) false;; *) true;; esac \
  && ok "php: ...a composer without audit (before 2.4) is said, update composer, and the push goes on" \
  || fail "php: ...a composer without audit (before 2.4) is said, update composer (exit $PH_RC: $PH_OUT)"
# composer is a PHP script: the timeout stops what it started too (php below the wrapper), as the Stop gate does
PH_PIDF="$WORK/ph-hang.pid"; rm -f "$PH_PIDF"; export PH_PIDF; mkdir -p "$WORK/hang-bin"
printf '#!/bin/sh\necho $$ > "$1"\nexec sleep 30\n' > "$WORK/hang-bin/php"; chmod +x "$WORK/hang-bin/php"
PH_AUDIT=hangkid; SLICKRAILS_COMPOSER_AUDIT_TIMEOUT=2 ph_run CHECK_TYPECHECK; sleep 1
PH_KID="$(cat "$PH_PIDF" 2>/dev/null)"
[ "$PH_RC" -eq 0 ] && [ -n "$PH_KID" ] && ! kill -0 "$PH_KID" 2>/dev/null && case "$PH_OUT" in *"took longer than 2 s"*) true;; *) false;; esac \
  && ok "php: ...after the timeout the php that composer started is gone too" \
  || { fail "php: ...after the timeout the php that composer started is gone too (exit $PH_RC, pid '$PH_KID': $PH_OUT)"; [ -n "$PH_KID" ] && kill "$PH_KID" 2>/dev/null; }
PH_AUDIT=hang; PH_T0="$(date +%s)"; SLICKRAILS_COMPOSER_AUDIT_TIMEOUT=2 ph_run CHECK_TYPECHECK; PH_T1="$(date +%s)"
[ "$PH_RC" -eq 0 ] && [ $((PH_T1 - PH_T0)) -lt 15 ] && case "$PH_OUT" in *"composer audit took longer than 2 s"*) true;; *) false;; esac \
  && ok "php: ...an audit that hangs is stopped after the timeout, said, and the push goes on" \
  || fail "php: ...an audit that hangs is stopped after the timeout (exit $PH_RC, $((PH_T1 - PH_T0)) s: $PH_OUT)"
unset PH_AUDIT
mkdir -p "$WORK/php-only2"; cp "$PH_BIN/php" "$WORK/php-only2/php"
ph_run CHECK_TYPECHECK "$WORK/php-only2:$PH_NONE"
[ "$PH_RC" -ne 0 ] && case "$PH_OUT" in *"composer not found in the hook PATH"*"fix:"*) true;; *) false;; esac \
  && ok "php: ...without composer it is red, with the fix" || fail "php: ...without composer it is red, with the fix (exit $PH_RC: $PH_OUT)"
rm laravel/composer.lock; ph_run CHECK_TYPECHECK
[ "$PH_RC" -eq 0 ] && ! grep -q 'audit' "$PH_LOG" && ok "php: ...without composer.lock no audit runs" || fail "php: ...without composer.lock no audit runs ($(cat "$PH_LOG"))"
# locally the audit asks whether THIS change brings in a vulnerable dependency: it runs only when composer.lock differs
# from the branch's upstream (merge base; without one from HEAD) or has uncommitted changes. New advisories for
# dependencies nobody touched are CI's (security-php.yml, also on a schedule): they do not block every agent turn
PH_AUDIT=vuln; export PH_AUDIT
printf '{"packages":[]}\n' > laravel/composer.lock; git add -A; git commit -qm lock --no-verify
ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && grep -q 'audit' "$PH_LOG" \
  && ok "php: no upstream and no origin to compare with (a repo without remote): composer.lock is audited (red)" \
  || fail "php: no upstream and no origin to compare with: composer.lock is audited (exit $PH_RC: $PH_OUT; $(cat "$PH_LOG"))"
printf '{"packages":[{"name":"acme/new"}]}\n' > laravel/composer.lock; ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && grep -q 'audit' "$PH_LOG" && ok "php: ...also with an uncommitted change (an advisory: red)" \
  || fail "php: an uncommitted change to composer.lock with an advisory is red (exit $PH_RC: $PH_OUT)"
# with an upstream: a committed change since the merge base counts, a branch whose lock equals the upstream's does not
git init -q --bare "$WORK/ph-audit-remote.git"; git remote add origin "$WORK/ph-audit-remote.git"
git checkout -q -- laravel/composer.lock; git push -q -u origin HEAD:refs/heads/main --no-verify 2>/dev/null; git branch -q -u origin/main
ph_run CHECK_TYPECHECK
[ "$PH_RC" -eq 0 ] && ! grep -q 'audit' "$PH_LOG" && case "$PH_OUT" in *"composer.lock unchanged since origin/main"*"composer audit not run"*) true;; *) false;; esac \
  && ok "php: composer.lock equal to the upstream's: no audit call" \
  || fail "php: composer.lock equal to the upstream's: no audit call (exit $PH_RC: $PH_OUT; $(cat "$PH_LOG"))"
printf '{"packages":[{"name":"acme/dirty"}]}\n' > laravel/composer.lock; ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && grep -q 'audit' "$PH_LOG" && ok "php: with an upstream, an uncommitted change to composer.lock is audited (red)" \
  || fail "php: with an upstream, an uncommitted change to composer.lock is audited (exit $PH_RC: $PH_OUT; $(cat "$PH_LOG"))"
printf '{"packages":[{"name":"acme/newer"}]}\n' > laravel/composer.lock; git commit -qam "lock up" --no-verify
ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && grep -q 'audit' "$PH_LOG" && ok "php: composer.lock changed in a commit since the upstream, with an advisory: red" \
  || fail "php: composer.lock changed in a commit since the upstream, with an advisory: red (exit $PH_RC: $PH_OUT)"
# a branch's first push has no upstream yet: its lock change is compared with origin's default branch, not with HEAD
git checkout -q -b feature origin/main 2>/dev/null; git branch -q --unset-upstream 2>/dev/null
printf '{"packages":[{"name":"acme/first"}]}\n' > laravel/composer.lock; git commit -qam "lock on a new branch" --no-verify
ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && grep -q 'audit' "$PH_LOG" && ok "php: a new branch without upstream: a committed lock change since origin/main is audited (red)" \
  || fail "php: a new branch without upstream: a committed lock change since origin/main is audited (exit $PH_RC: $PH_OUT; $(cat "$PH_LOG"))"
# in CI the audit is security-php.yml's: config.sh's run there skips it
# (the lock changed and the stand-in has an advisory: outside CI this is red, so a skip is the CI check's doing)
PH_CI=true; ph_run CHECK_TYPECHECK; PH_CI=""
[ "$PH_RC" -eq 0 ] && ! grep -q 'audit' "$PH_LOG" && case "$PH_OUT" in *"skipped in CI"*) true;; *) false;; esac \
  && ok "php: in CI (CI=true) the local audit is skipped" \
  || fail "php: in CI (CI=true) the local audit is skipped (exit $PH_RC: $PH_OUT; $(cat "$PH_LOG"))"
PH_GHA=true; ph_run CHECK_TYPECHECK; PH_GHA=""
[ "$PH_RC" -eq 0 ] && ! grep -q 'audit' "$PH_LOG" && ok "php: ...also with GITHUB_ACTIONS alone" \
  || fail "php: ...also with GITHUB_ACTIONS alone (exit $PH_RC: $PH_OUT; $(cat "$PH_LOG"))"
ph_run CHECK_TYPECHECK
[ "$PH_RC" -ne 0 ] && grep -q 'audit' "$PH_LOG" && ok "php: ...and the same state outside CI is audited (red)" \
  || fail "php: ...and the same state outside CI is audited (exit $PH_RC: $PH_OUT)"
unset PH_AUDIT
fi
# review rules for PHP: a section of rules.md only in PHP repos (the AI review reads rules.md), added once
new_repo ph-rules; ph_laravel2 laravel; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q '<!-- slickrails:php -->' .slickrails/rules.md && grep -q 'phpstan-baseline' .slickrails/rules.md && grep -q '{!!' .slickrails/rules.md \
  && ok "php: rules.md gets the PHP section (baseline, Blade {!! !!} with user data)" || fail "php: rules.md gets the PHP section (baseline, Blade {!! !!} with user data)"
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(grep -c '<!-- slickrails:php -->' .slickrails/rules.md)" = 1 ] && ok "php: ...a second init does not add it again" \
  || fail "php: ...a second init does not add it again ($(grep -c '<!-- slickrails:php -->' .slickrails/rules.md))"
new_repo ph-rules-de; ph_laravel2 .; sh "$KIT_DIR/install.sh" --lang de >/dev/null 2>&1
grep -q '<!-- slickrails:php -->' .slickrails/rules.md && grep -q 'Baseline' .slickrails/rules.md && grep -q 'Nutzerdaten' .slickrails/rules.md \
  && ok "php: with --lang de the PHP section is German" || fail "php: with --lang de the PHP section is German"
# a team's rules.md (no PHP section yet) when Laravel arrives later: the section is added, the team's text stays
new_repo ph-rules-later; printf '{"name":"t","scripts":{"test":"vitest run"}}' > package.json; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
printf -- '- Our own rule.\n' >> .slickrails/rules.md; cp .slickrails/rules.md "$WORK/ph-rules-before"
ph_laravel2 laravel; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
head -n "$(wc -l < "$WORK/ph-rules-before")" .slickrails/rules.md | cmp -s - "$WORK/ph-rules-before" && grep -q '<!-- slickrails:php -->' .slickrails/rules.md \
  && ok "php: Laravel added later: the PHP section goes behind the team's rules, which stay" || fail "php: Laravel added later: the PHP section goes behind the team's rules"
new_repo ph-rules-ts; printf '{"name":"t","scripts":{"test":"vitest run"}}' > package.json; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
cmp -s .slickrails/rules.md "$KIT_DIR/templates/rules.md" && ok "php: a TypeScript repo's rules.md has no PHP section" || fail "php: a TypeScript repo's rules.md has no PHP section"
# Dependabot for Composer, in the folder the PHP project is in (directory: "/laravel"), next to the other ecosystems
ph_dep() { # ph_dep -> "<ecosystem>@<directory>" per entry of .github/dependabot.yml, space-separated in file order
  awk '/^[[:space:]]*- package-ecosystem:/ { e = $NF } /^[[:space:]]*directory:/ { d = $0; sub(/^[^:]*:[[:space:]]*/, "", d); gsub(/"/, "", d); printf "%s@%s ", e, d }' .github/dependabot.yml 2>/dev/null
}
new_repo ph-dep-sub; ph_laravel2 laravel; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(ph_dep)" = "github-actions@/ composer@/laravel " ] && grep -q 'templates/dependabot/actions-composer.yml' .slickrails/manifest \
  && ok "php: Dependabot updates Composer in /laravel (and the actions), recorded as the actions-composer variant" \
  || fail "php: Dependabot updates Composer in /laravel ($(ph_dep); $(grep dependabot .slickrails/manifest))"
cp .github/dependabot.yml "$WORK/ph-dep"; PH_INIT="$(sh "$KIT_DIR/install.sh" 2>&1)"
cmp -s .github/dependabot.yml "$WORK/ph-dep" && [ ! -f .github/dependabot.yml.slickrails-new ] \
  && ok "php: ...a second init leaves it as it is" || fail "php: ...a second init leaves it as it is ($(printf '%s' "$PH_INIT" | grep dependabot))"
# Laravel in the root with its Vite package.json: composer and npm in /
new_repo ph-dep-root; ph_laravel2 .; printf '{"private":true,"scripts":{"build":"vite build"}}\n' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(ph_dep)" = "github-actions@/ npm@/ composer@/ " ] && ok "php: Laravel in the root: Dependabot for actions, Composer and npm in /" \
  || fail "php: Laravel in the root: Dependabot for actions, Composer and npm in / ($(ph_dep))"
# a folder whose name init cannot write safely is named, and gets no Dependabot entry
new_repo ph-dep-odd; ph_laravel2 "la'ravel"; PH_INIT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$(ph_dep)" in *composer*) false;; *) true;; esac && case "$PH_INIT" in *"php in la?ravel/ is not checked"*) true;; *) false;; esac \
  && ok "php: a folder with a quote in its name is named, and gets no Dependabot entry" || fail "php: a folder with a quote in its name is named, and gets no Dependabot entry ($(ph_dep))"
# a TypeScript repo's dependabot.yml stays the variant it was
new_repo ph-dep-ts; printf '{"name":"t","scripts":{"test":"vitest run"}}' > package.json; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
cmp -s .github/dependabot.yml "$KIT_DIR/templates/dependabot/actions-npm.yml" && ok "php: a TypeScript repo's dependabot.yml is unchanged" || fail "php: a TypeScript repo's dependabot.yml is unchanged"
# ---- contract for tools that read slickrails (docs/guides/for-tools.md): config.sh ---------------------------------
# slickfab reads CHECK_* from .slickrails/config.sh (as text, line by line) and the hooks source it with sh. Every
# config.sh the installer writes, for every stack, must stay sourceable without output or side effects, and must
# keep the three stable keys as plain KEY="literal" lines.
config_contract() { # <config.sh>: prints why it breaks the contract, nothing when it holds
  CC_CFG="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
  CC_BOX="$WORK/contract-sandbox"; rm -rf "$CC_BOX"; mkdir -p "$CC_BOX"
  # sourced the way the hooks do it, in an empty directory with an empty HOME: anything it prints or creates shows
  CC_OUT="$(cd "$CC_BOX" && HOME="$CC_BOX" sh -c '. "$1"' contract "$CC_CFG" 2>&1)"; CC_RC=$?
  [ "$CC_RC" -eq 0 ] || { echo "not sourceable with sh (exit $CC_RC)"; return 0; }
  [ -z "$CC_OUT" ] || { echo "prints output when sourced: $(printf '%s' "$CC_OUT" | head -1)"; return 0; }
  [ -z "$(ls -A "$CC_BOX")" ] || { echo "side effect: sourcing created $(ls -A "$CC_BOX" | head -1)"; return 0; }
  for CC_K in CHECK_TYPECHECK CHECK_TEST CHECK_LINT_STAGED; do
    grep -Eq "^[[:space:]]*$CC_K=" "$CC_CFG" || { echo "no $CC_K= line"; return 0; }
  done
  # text readers (slickfab) take the value as written: no expansion, no command substitution in CHECK_* lines
  CC_EXP="$(grep -E '^[[:space:]]*CHECK_[A-Z_]+=' "$CC_CFG" | grep -E '[$`]' | head -1)"
  [ -z "$CC_EXP" ] || echo "CHECK_ value is not literal: $CC_EXP"
}
CONTRACT_STACKS="generic npm pnpm yarn bun python swift go rust ruby jvm"
contract_stack_files() { # <stack>: the files that make the installer pick this stack and its check commands
  case "$1" in
    generic) : ;;
    npm)     printf '{"name":"t","scripts":{"test":"node -e 1","typecheck":"node -e 1"}}' > package.json ;;
    pnpm)    printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json; touch pnpm-lock.yaml ;;
    yarn)    printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json; touch yarn.lock ;;
    bun)     printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json; touch bun.lockb ;;
    python)  touch requirements.txt; mkdir -p tests ;;
    swift)   touch Package.swift ;;
    go)      printf 'module example.com/t\n' > go.mod ;;
    rust)    printf '[package]\nname = "t"\n' > Cargo.toml ;;
    ruby)    touch Gemfile; mkdir -p spec ;;
    jvm)     touch pom.xml ;;
  esac
}
# the stacks' configs: each one generated once, then checked against the contract
for CT_STACK in $CONTRACT_STACKS; do
  new_repo "contract-$CT_STACK"
  contract_stack_files "$CT_STACK"
  sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  CT_WHY="$(config_contract .slickrails/config.sh)"
  [ -z "$CT_WHY" ] && ok "contract: config.sh of the $CT_STACK stack is sourceable, silent and has the stable keys" \
    || fail "contract: config.sh of the $CT_STACK stack is sourceable, silent and has the stable keys ($CT_WHY)"
done
# the check itself catches what would break a reader (failure modes, so the loop above cannot pass vacuously)
CT_BAD="$WORK/contract-bad.sh"
contract_rejects() { # <description> <needle in the reason> <config content>
  printf '%s\n' "$3" > "$CT_BAD"
  CT_WHY="$(config_contract "$CT_BAD")"
  case "$CT_WHY" in *"$2"*) ok "contract check: rejects $1";; *) fail "contract check: rejects $1 (got: '$CT_WHY')";; esac
}
CT_KEYS='CHECK_TYPECHECK="a"
CHECK_TEST="b"
CHECK_LINT_STAGED=""'
contract_rejects "a config.sh that prints" "output" "$CT_KEYS
echo hello"
contract_rejects "a config.sh that writes a file" "side effect" "$CT_KEYS
touch made-by-config"
contract_rejects "a config.sh with a syntax error" "not sourceable" "$CT_KEYS
if then"
contract_rejects "a config.sh without CHECK_LINT_STAGED" "CHECK_LINT_STAGED" 'CHECK_TYPECHECK="a"
CHECK_TEST="b"'
contract_rejects "a key that only appears in a comment" "CHECK_TEST" 'CHECK_TYPECHECK="a"
# CHECK_TEST="b"
CHECK_LINT_STAGED=""'
contract_rejects "a CHECK_ value that expands at read time" "literal" "$CT_KEYS
CHECK_TEST=\"\$(whoami)\""
printf '%s\n' "$CT_KEYS" > "$CT_BAD"
[ -z "$(config_contract "$CT_BAD")" ] && ok "contract check: accepts a plain config.sh" || fail "contract check: accepts a plain config.sh ($(config_contract "$CT_BAD"))"

# ---- init's next steps match the repo: gitleaks, protect, foreign hooksPath, agent rules (SLI-185) ----------------
# it runs in $(...), a subshell: a second call must not reuse the launcher folder of the first one
mkdir -p "$WORK/pw-bin"; for T in pw-one pw-two; do printf '#!/bin/sh\n' > "$WORK/pw-bin/$T"; chmod +x "$WORK/pw-bin/$T"; done
PW_1="$(PATH="$WORK/pw-bin:$PATH" path_without pw-one)"; PW_2="$(PATH="$WORK/pw-bin:$PATH" path_without pw-two)"
PW_1="${PW_1%%:*}"; PW_2="${PW_2%%:*}"   # the launcher folder that took pw-bin's place
[ "$PW_1" != "$PW_2" ] && [ -x "$PW_2/pw-one" ] && [ ! -e "$PW_2/pw-two" ] && [ ! -e "$PW_1/pw-one" ] \
  && ok "path_without: each call gets its own launcher folder, without the tool it leaves out" \
  || fail "path_without: each call gets its own launcher folder, without the tool it leaves out ($PW_1 / $PW_2: $(ls "$PW_2" | tr '\n' ' '))"
NX_BARE="$(path_without gitleaks gh)"                 # neither gitleaks nor gh
NX_STUBS="$WORK/nx-stubs"; mkdir -p "$NX_STUBS"
for T in gitleaks gh; do printf '#!/bin/sh\nexit 0\n' > "$NX_STUBS/$T"; chmod +x "$NX_STUBS/$T"; done
nx_init() { # nx_init <PATH> [args...]: init in the current repo, its whole output in NX_OUT
  NX_P="$1"; shift; NX_OUT="$(PATH="$NX_P" sh "$KIT_DIR/install.sh" "$@" 2>&1)"
}
# the numbered step that mentions <text>, with its continuation lines
nx_step() { printf '%s\n' "$NX_OUT" | awk -v t="$1" '
  function done_step() { if (on && index(s, t)) { print s; found = 1; exit } on = 0 }
  on && /^slickrails:      / { s = s "\n" $0; next }
  { done_step() } /^slickrails:   [0-9]+\. / { s = $0; on = 1 }
  END { if (!found) done_step() }'; }

# gitleaks missing: a step with the install command and what the hook does not catch without it; present: no step
new_repo nx-no-gitleaks
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
nx_init "$NX_BARE"
NX_S="$(nx_step gitleaks)"
case "$NX_S" in *"brew install gitleaks"*"without it"*) ok "next steps: gitleaks missing — a step with the install command and what goes uncaught without it";;
  *) fail "next steps: gitleaks missing — a step with the install command and what goes uncaught without it (got: $NX_S)";; esac
new_repo nx-with-gitleaks
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
nx_init "$NX_STUBS:$NX_BARE"
[ -z "$(nx_step gitleaks)" ] && ok "next steps: gitleaks installed — no gitleaks step" || fail "next steps: gitleaks installed — no gitleaks step ($(nx_step gitleaks))"

# a GitHub remote: with gh `slickrails protect` is a step; without gh the step says how to get there; no remote: no step
new_repo nx-remote-gh
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
git remote add origin https://github.com/example/nx-remote-gh.git
nx_init "$NX_STUBS:$NX_BARE"
NX_S="$(nx_step protect)"
case "$NX_S" in *"slickrails protect"*) case "$NX_S" in *"gh auth login"*) fail "next steps: GitHub remote and gh — the protect step does not ask to install gh ($NX_S)";;
  *) ok "next steps: GitHub remote and gh — slickrails protect is a step";; esac;;
  *) fail "next steps: GitHub remote and gh — slickrails protect is a step (got: $NX_S)";; esac
new_repo nx-remote-nogh
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
git remote add origin git@github.com:example/nx-remote-nogh.git
nx_init "$NX_BARE"
NX_S="$(nx_step protect)"
case "$NX_S" in *"brew install gh"*"gh auth login"*"slickrails protect"*) ok "next steps: GitHub remote without gh — the step says how to install gh, log in and protect";;
  *) fail "next steps: GitHub remote without gh — the step says how to install gh, log in and protect (got: $NX_S)";; esac
new_repo nx-no-remote
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
nx_init "$NX_STUBS:$NX_BARE"
[ -z "$(nx_step protect)" ] && ok "next steps: no GitHub remote — no protect step" || fail "next steps: no GitHub remote — no protect step ($(nx_step protect))"

# a foreign core.hooksPath (Husky 9: .husky/_): the output ends with a loud "NOT active" and the exact line that chains
# the hooks in, never with the normal commit step; that line, run as printed, makes the slickrails hooks run
new_repo nx-husky
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
mkdir -p .husky/_; printf 'npm test\n' > .husky/pre-commit
for H in pre-commit commit-msg pre-push post-merge; do   # what Husky 9 puts in .husky/_: run .husky/<hook> with sh -e
  printf '#!/bin/sh\n[ -f ".husky/%s" ] || exit 0\nexec sh -e ".husky/%s" "$@"\n' "$H" "$H" > ".husky/_/$H"; chmod +x ".husky/_/$H"
done
git config core.hooksPath .husky/_
nx_init "$NX_STUBS:$NX_BARE"
NX_TAIL="$(printf '%s\n' "$NX_OUT" | grep -v '^slickrails: *$' | tail -6)"
case "$NX_TAIL" in *"NOT active"*) case "$(printf '%s\n' "$NX_OUT" | tail -1)" in *"git commit"*|*"Commit"*) false;; *) true;; esac;; *) false;; esac \
  && ok "next steps: foreign core.hooksPath — the output ends with 'NOT active', not with the commit step" \
  || fail "next steps: foreign core.hooksPath — the output ends with 'NOT active', not with the commit step (tail: $NX_TAIL)"
printf '%s\n' "$NX_OUT" | grep -q '^slickrails:   [0-9]*\. Commit' \
  && fail "next steps: foreign core.hooksPath — no normal 'Commit' step while the hooks are off" \
  || ok "next steps: foreign core.hooksPath — no normal 'Commit' step while the hooks are off"
# "an agent's first tool call switches the hooks on" is not true while another manager owns core.hooksPath
[ -z "$(nx_step 'Fresh clones')" ] && ok "next steps: foreign core.hooksPath — no 'Fresh clones' step that promises the hooks come on" \
  || fail "next steps: foreign core.hooksPath — no 'Fresh clones' step that promises the hooks come on ($(nx_step 'Fresh clones'))"
NX_LINE="$(printf '%s\n' "$NX_OUT" | grep '\.husky/' | grep 'for h in' | sed 's/^slickrails: *//' | head -1)"
printf 'SECRET=1\n' > .env; git add -f package.json .env >/dev/null 2>&1
git commit -q -m "before chaining" >/dev/null 2>&1; NX_BEFORE=$?
git reset -q --soft HEAD~1 2>/dev/null || git update-ref -d HEAD
chmod 644 .husky/pre-commit      # an existing, checked-in hook file: the line appends to it and leaves its mode alone
if [ -n "$NX_LINE" ]; then (eval "$NX_LINE") >/dev/null 2>&1; fi
NX_MODE="$(ls -l .husky/pre-commit | cut -c1-10)"
[ "$NX_MODE" = "-rw-r--r--" ] && [ -x .husky/commit-msg ] \
  && ok "next steps: the Husky line keeps the mode of an existing hook file (644 stays 644) and makes a new one executable" \
  || fail "next steps: the Husky line keeps the mode of an existing hook file (pre-commit now $NX_MODE, commit-msg $([ -x .husky/commit-msg ] && echo +x || echo not +x))"
git add -f package.json .env >/dev/null 2>&1
git commit -q -m "after chaining" >/dev/null 2>&1; NX_AFTER=$?
[ "$NX_BEFORE" -eq 0 ] && [ "$NX_AFTER" -ne 0 ] && grep -q 'npm test' .husky/pre-commit \
  && ok "next steps: the printed Husky line chains the slickrails hooks in (a staged .env is blocked) and keeps Husky's own" \
  || fail "next steps: the printed Husky line chains the slickrails hooks in (line: '$NX_LINE', commit before $NX_BEFORE, after $NX_AFTER)"
# run a second time (someone follows the advice again), the line adds nothing: one call per hook, never two
if [ -n "$NX_LINE" ]; then (eval "$NX_LINE") >/dev/null 2>&1; fi
NX_DUP=""; for H in pre-commit commit-msg pre-push post-merge; do
  [ "$(grep -c "sh .githooks/$H" ".husky/$H" 2>/dev/null)" = 1 ] || NX_DUP="$NX_DUP $H"; done
[ -z "$NX_DUP" ] && ok "next steps: the Husky line run twice chains each hook in once" \
  || fail "next steps: the Husky line run twice chains each hook in once (not once:$NX_DUP)"
# once chained, an update knows it: no "NOT active", no line to run again
git rm -q --cached .env >/dev/null 2>&1; rm -f .env
nx_init "$NX_STUBS:$NX_BARE"
case "$NX_OUT" in *"Updated to slickrails"*) case "$NX_OUT" in *"NOT active"*|*"for h in"*) false;; *) true;; esac;; *) false;; esac \
  && ok "next steps: an update after chaining Husky in no longer says 'NOT active' nor prints the line" \
  || fail "next steps: an update after chaining Husky in no longer says 'NOT active' nor prints the line ($(printf '%s\n' "$NX_OUT" | grep -E 'NOT active|for h in|Updated' | head -3 | tr '\n' ' '))"
# doctor reads the same chain: Husky 9 runs .husky/<hook>, the calls are there and not in .husky/_
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$DOC_OUT" in *"PROBLEM  core.hooksPath"*) false;; *"core.hooksPath = .husky/_"*"chained"*) true;; *) false;; esac \
  && ok "doctor: Husky 9 with the slickrails hooks chained into .husky/<hook> counts as chained, not as a problem" \
  || fail "doctor: Husky 9 with the slickrails hooks chained into .husky/<hook> counts as chained ($(printf '%s\n' "$DOC_OUT" | grep hooksPath))"
# half chained (only pre-commit; commit-msg only mentions it in a comment): NOT active, the missing hooks by name
printf 'npm test\n' > .husky/pre-commit; printf '\nsh .githooks/pre-commit "$@"\n' >> .husky/pre-commit
printf '# TODO: call .githooks/commit-msg later\n' > .husky/commit-msg; rm -f .husky/pre-push .husky/post-merge
nx_init "$NX_STUBS:$NX_BARE"
NX_NOT="$(printf '%s\n' "$NX_OUT" | grep -i 'not chained' | head -1)"
case "$NX_OUT" in *"Updated to slickrails"*"NOT active"*"for h in"*) true;; *) false;; esac \
  && case "$NX_NOT" in *commit-msg*pre-push*post-merge*) case "$NX_NOT" in *pre-commit*) false;; *) true;; esac;; *) false;; esac \
  && ok "next steps: half chained Husky (only pre-commit) — the update says 'NOT active', names the missing hooks and prints the line" \
  || fail "next steps: half chained Husky (only pre-commit) — the update says 'NOT active', names the missing hooks ($NX_NOT; $(printf '%s\n' "$NX_OUT" | grep -E 'hooksPath|NOT active' | head -2 | tr '\n' ' '))"
# the hint names every hook doctor asks for, in the folder Husky 9 runs them from (.husky/<hook>, not .husky/_/)
NX_HINT="$(printf '%s\n' "$NX_OUT" | grep 'The hook files are in .githooks/' | head -1)"
case "$NX_HINT" in *pre-commit*commit-msg*pre-push*post-merge*) case "$NX_HINT" in *".husky/_/"*) false;; *".husky/pre-commit"*) true;; *) false;; esac;; *) false;; esac \
  && ok "next steps: the hint for another hook manager names all four hooks and Husky 9's .husky/<hook>" \
  || fail "next steps: the hint for another hook manager names all four hooks and Husky 9's .husky/<hook> ($NX_HINT)"
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
DOC_HP_LINE="$(printf '%s\n' "$DOC_OUT" | grep 'core.hooksPath')"
[ "$DOC_RC" -ne 0 ] && case "$DOC_HP_LINE" in *PROBLEM*commit-msg*pre-push*post-merge*) true;; *) false;; esac \
  && ok "doctor: half chained Husky is a problem that names the missing hooks (commit-msg, pre-push, post-merge)" \
  || fail "doctor: half chained Husky is a problem that names the missing hooks (exit $DOC_RC: $DOC_HP_LINE)"
# a comment that mentions .githooks in every hook is no call
for H in pre-commit commit-msg pre-push post-merge; do printf '# TODO: call .githooks later\n' > ".husky/$H"; done
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
[ "$DOC_RC" -ne 0 ] && printf '%s\n' "$DOC_OUT" | grep -q 'PROBLEM  core.hooksPath' \
  && ok "doctor: a comment that mentions .githooks does not count as chained" \
  || fail "doctor: a comment that mentions .githooks does not count as chained (exit $DOC_RC: $(printf '%s\n' "$DOC_OUT" | grep hooksPath))"

# Husky 5-8 (core.hooksPath=.husky): git runs .husky/<hook> itself, so a hook the line creates must be executable
new_repo nx-husky8
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
mkdir -p .husky/_; printf '#!/usr/bin/env sh\n' > .husky/_/husky.sh
printf '#!/usr/bin/env sh\n. "$(dirname -- "$0")/_/husky.sh"\necho husky-own\n' > .husky/pre-commit; chmod +x .husky/pre-commit
git config core.hooksPath .husky
nx_init "$NX_STUBS:$NX_BARE"
NX_LINE="$(printf '%s\n' "$NX_OUT" | grep '\.husky' | grep 'for h in' | sed 's/^slickrails: *//' | head -1)"
if [ -n "$NX_LINE" ]; then (eval "$NX_LINE") >/dev/null 2>&1; fi
awk 'BEGIN { for (i = 0; i < 40; i++) print "line " i }' > big.txt; git add big.txt
NX_C="$(git commit -m "one line" 2>&1)"
case "$NX_C" in *"slickrails[commit-msg]"*) ok "next steps: Husky 8 (.husky) — a hook the line creates runs (commit-msg blocks a big one-line commit)";;
  *) fail "next steps: Husky 8 (.husky) — a hook the line creates runs (line: '$NX_LINE'; commit: $(printf '%s' "$NX_C" | head -2 | tr '\n' ' '))";; esac

# Husky in a subfolder (monorepo, core.hooksPath=frontend/.husky/_): the line writes to frontend/.husky, not to .husky
new_repo nx-husky-mono
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
mkdir -p frontend/.husky/_; printf 'echo frontend-own\n' > frontend/.husky/pre-commit
for H in pre-commit commit-msg pre-push post-merge; do   # Husky 9's .husky/_/<hook>: run the hook one folder up
  printf '#!/bin/sh\ns="$(dirname "$(dirname "$0")")/%s"\n[ -f "$s" ] || exit 0\nexec sh -e "$s" "$@"\n' "$H" > "frontend/.husky/_/$H"
  chmod +x "frontend/.husky/_/$H"
done
git config core.hooksPath frontend/.husky/_
nx_init "$NX_STUBS:$NX_BARE"
NX_LINE="$(printf '%s\n' "$NX_OUT" | grep 'for h in' | sed 's/^slickrails: *//' | head -1)"
if [ -n "$NX_LINE" ]; then (eval "$NX_LINE") >/dev/null 2>&1; fi
printf 'SECRET=1\n' > .env; git add -f package.json .env >/dev/null 2>&1
git commit -q -m "after chaining" >/dev/null 2>&1; NX_AFTER=$?
[ ! -e .husky ] && [ "$NX_AFTER" -ne 0 ] && grep -q 'frontend-own' frontend/.husky/pre-commit \
  && ok "next steps: Husky in a subfolder — the line chains into that folder (a staged .env is blocked), not into .husky/" \
  || fail "next steps: Husky in a subfolder — the line chains into that folder (line: '$NX_LINE', commit $NX_AFTER, .husky: $([ -e .husky ] && echo exists || echo none))"
# an update in a repo whose hooks are off ends the same way, not with "Then commit the update"
new_repo nx-husky-update
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
git config core.hooksPath .husky/_
nx_init "$NX_STUBS:$NX_BARE"; nx_init "$NX_STUBS:$NX_BARE"
case "$NX_OUT" in *"Updated to slickrails"*) case "$(printf '%s\n' "$NX_OUT" | tail -1)" in *"NOT active"*) true;; *) false;; esac;; *) false;; esac \
  && ok "next steps: an update with a foreign core.hooksPath ends with 'NOT active' too" \
  || fail "next steps: an update with a foreign core.hooksPath ends with 'NOT active' too (last: $(printf '%s\n' "$NX_OUT" | tail -1))"

# the agent rules: a step names the files that hold the block; the trust step says what declining costs
new_repo nx-agent-rules
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
nx_init "$NX_STUBS:$NX_BARE"
NX_S="$(nx_step 'slickrails:start')"
case "$NX_S" in *"CLAUDE.md"*"AGENTS.md"*) ok "next steps: a step points to the rules block in CLAUDE.md and AGENTS.md";;
  *) fail "next steps: a step points to the rules block in CLAUDE.md and AGENTS.md (got: $NX_S)";; esac
NX_S="$(nx_step 'trust')"
case "$NX_S" in *"decline"*"Stop gate"*"guard"*) ok "next steps: the trust step says what declining switches off (Stop gate, guard)";;
  *) fail "next steps: the trust step says what declining switches off (got: $NX_S)";; esac

# the printed commit commands (first install, update) hold real text, no <placeholder>, and pass the hooks as printed
new_repo nx-commit
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
nx_init "$NX_STUBS:$NX_BARE"
NX_CMD="$(printf '%s\n' "$NX_OUT" | grep 'git add -A && git commit' | sed 's/^slickrails: *//' | head -1)"
case "$NX_CMD" in *"<"*|"") false;; *) (eval "$NX_CMD") >/dev/null 2>&1;; esac \
  && [ -z "$(git status --porcelain)" ] \
  && ok "next steps: the first-commit command has no <placeholder> and passes the hooks as printed" \
  || fail "next steps: the first-commit command has no <placeholder> and passes the hooks as printed ($NX_CMD)"
git rm -q .github/workflows/pr-size.yml && git commit -q -m "Drop pr-size" -m "Why: a test" -m "What: the update brings it back" >/dev/null 2>&1
nx_init "$NX_STUBS:$NX_BARE"
NX_CMD="$(printf '%s\n' "$NX_OUT" | grep 'git add -A && git commit' | sed 's/^slickrails: *//; s/^Then commit the update: *//' | head -1)"
case "$NX_OUT" in *"Updated to slickrails"*) true;; *) false;; esac \
  && case "$NX_CMD" in *"<"*|"") false;; *) (eval "$NX_CMD") >/dev/null 2>&1;; esac \
  && [ -z "$(git status --porcelain)" ] \
  && ok "next steps: the update's commit command has no <placeholder> and passes the hooks as printed" \
  || fail "next steps: the update's commit command has no <placeholder> and passes the hooks as printed ($NX_CMD)"

# small texts from the trial run: a new .gitignore is "created", not "extended"; status on a branch without a commit
# prints its header on one line; the Playwright warning names the command that adds it
new_repo nx-texts
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
nx_init "$NX_STUBS:$NX_BARE"
case "$NX_OUT" in *".gitignore extended"*) false;; *"+ .gitignore"*".env"*) true;; *) false;; esac \
  && ok "installer: a .gitignore it creates is reported as created, not extended" \
  || fail "installer: a .gitignore it creates is reported as created, not extended ($(printf '%s\n' "$NX_OUT" | grep gitignore | head -2 | tr '\n' ' '))"
case "$NX_OUT" in *"No @playwright/test"*"npm init playwright@latest"*"slickrails init"*) ok "installer: the Playwright warning names the command that adds it and the rerun";;
  *) fail "installer: the Playwright warning names the command that adds it and the rerun ($(printf '%s\n' "$NX_OUT" | grep -i playwright | head -1))";; esac
NX_ST="$(sh "$KIT_DIR/scripts/status.sh" 2>&1 | head -1)"
NX_BR="$(git symbolic-ref --short HEAD)"
case "$NX_ST" in "slickrails status — nx-texts ($NX_BR), kit "[0-9]*) ok "status: on a branch without a commit the header is one line with the branch name";;
  *) fail "status: on a branch without a commit the header is one line with the branch name (got: $NX_ST)";; esac
new_repo nx-texts-pnpm
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json; : > pnpm-lock.yaml; printf 'node_modules\n' > .gitignore
nx_init "$NX_STUBS:$NX_BARE"
case "$NX_OUT" in *".gitignore extended"*) ok "installer: an existing .gitignore is still reported as extended";; *) fail "installer: an existing .gitignore is still reported as extended";; esac
case "$NX_OUT" in *"No @playwright/test"*"pnpm create playwright"*) ok "installer: the Playwright warning uses the project's package manager";;
  *) fail "installer: the Playwright warning uses the project's package manager ($(printf '%s\n' "$NX_OUT" | grep -i playwright | head -1))";; esac

# ------------------------------------------------------------------- CLI ----

CLI_V="$(sh "$KIT_DIR/bin/slickrails" version 2>/dev/null || true)"
[ "$CLI_V" = "$(cat "$KIT_DIR/VERSION")" ] \
  && ok "cli: version matches VERSION file" || fail "cli: version matches VERSION file (got '$CLI_V')"

new_repo cli-repo
printf '{"name":"t"}' > package.json
sh "$KIT_DIR/bin/slickrails" init . >/dev/null 2>&1
[ -f .slickrails/SLICKRAILS.md ] && [ -f .slickrails/ai-review.sh ] \
  && ok "cli: init installs the kit (incl. ai-review.sh)" || fail "cli: init installs the kit (incl. ai-review.sh)"
[ -f .slickrails/review-learnings.md ] && grep -q 'REVIEW_PROFILE="chill"' .slickrails/config.sh \
  && ok "installer: review learnings + profile installed" || fail "installer: review learnings + profile installed"
# branch protection comes from the kit, not from a copy in every repo
mkdir -p "$WORK/protect-stub"; printf '#!/bin/sh\necho "gh $*" >> "%s/protect-stub/calls"\nexit 1\n' "$WORK" > "$WORK/protect-stub/gh"; chmod +x "$WORK/protect-stub/gh"
PATH="$WORK/protect-stub:$PATH" sh "$KIT_DIR/bin/slickrails" protect >/dev/null 2>&1
grep -q '^gh repo view' "$WORK/protect-stub/calls" 2>/dev/null && ok "cli: slickrails protect runs the kit's branch-protection script in this repo" \
  || fail "cli: slickrails protect runs the kit's branch-protection script in this repo"

# slickrails status: one screen — health (from doctor), checks, reviewer, rules from STATUS.md, dossiers
new_repo status-repo
printf '{"name":"t","scripts":{"test":"echo ok"}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
mkdir -p docs/features; printf '# Login\n' > docs/features/login.md
git add -A >/dev/null 2>&1; git commit -qm "install" --no-verify >/dev/null 2>&1
ST_OUT="$(sh "$KIT_DIR/bin/slickrails" status 2>&1)"; ST_RC=$?
[ "$ST_RC" -eq 0 ] && ok "status: runs in an installed repo (exit 0)" || fail "status: runs in an installed repo (exit $ST_RC)"
case "$ST_OUT" in *"Health"*"0 problems"*) ok "status: health comes from doctor's checks";; *) fail "status: health comes from doctor's checks ($(printf '%s' "$ST_OUT" | grep -i health))";; esac
case "$ST_OUT" in *"Checks"*"npm"*) ok "status: shows the configured checks";; *) fail "status: shows the configured checks";; esac
case "$ST_OUT" in *"Review"*"off"*) ok "status: shows that the local review is off";; *) fail "status: shows that the local review is off";; esac
case "$ST_OUT" in *"Rules"*"of 12"*"Branch protection on main"*) ok "status: counts the rules from STATUS.md and names the open ones";; *) fail "status: counts the rules from STATUS.md and names the open ones ($(printf '%s' "$ST_OUT" | grep -i rules))";; esac
case "$ST_OUT" in *"Dossiers"*"1"*"login"*) ok "status: counts the feature dossiers";; *) fail "status: counts the feature dossiers ($(printf '%s' "$ST_OUT" | grep -i dossier))";; esac
git config --unset core.hooksPath
ST_OUT="$(CI='' sh "$KIT_DIR/bin/slickrails" status 2>&1)"
case "$ST_OUT" in *"1 problem"*"core.hooksPath"*) ok "status: a problem doctor finds is named";; *) fail "status: a problem doctor finds is named ($(printf '%s' "$ST_OUT" | grep -iE 'health|problem' | head -3 | tr '\n' ' '))";; esac
new_repo status-empty-repo
ST_OUT="$(sh "$KIT_DIR/bin/slickrails" status 2>&1)"; ST_RC=$?
case "$ST_OUT" in *"not installed"*) [ "$ST_RC" -ne 0 ] && ok "status: a repo without slickrails says so (exit $ST_RC)" || fail "status: a repo without slickrails says so (exit 0)";; *) fail "status: a repo without slickrails says so";; esac
# --porcelain: what the status mod reads, one key=value per line, no doctor run (fast enough after every turn)
cd "$WORK/status-repo" || exit 1
git config core.hooksPath .githooks
printf 'green %s\n' "$(date +%s)" > "$(git rev-parse --git-dir)/slickrails-last-gate"
PO="$(sh "$KIT_DIR/bin/slickrails" status --porcelain 2>&1)"
for KV in installed=1 review=off gate=green rules_total=12 dossiers=1 hooks=1 guard=1; do
  case "$PO" in *"$KV"*) ok "status --porcelain: $KV";; *) fail "status --porcelain: $KV ($(printf '%s' "$PO" | tr '\n' ' '))";; esac
done
case "$PO" in *rules_open=*) ok "status --porcelain: rules_open";; *) fail "status --porcelain: rules_open";; esac
cd "$WORK/status-empty-repo" || exit 1
case "$(sh "$KIT_DIR/bin/slickrails" status --porcelain 2>&1)" in "installed=0") ok "status --porcelain: installed=0 outside a slickrails repo";; *) fail "status --porcelain: installed=0 outside a slickrails repo";; esac
# a repo whose Stop gate never ran has no gate file: that is gate=none, not an error message (seen on a fresh checkout)
cd "$WORK/status-repo" || exit 1
rm -f "$(git rev-parse --git-dir)/slickrails-last-gate"
ST_ERR="$(sh "$KIT_DIR/bin/slickrails" status --porcelain 2>&1 >/dev/null)"; ST_ERR2="$(sh "$KIT_DIR/bin/slickrails" status 2>&1 >/dev/null)"
[ -z "$ST_ERR$ST_ERR2" ] && ok "status: no gate file yet is quiet (no error on stderr)" || fail "status: no gate file yet is quiet ($ST_ERR$ST_ERR2)"
case "$(sh "$KIT_DIR/bin/slickrails" status --porcelain 2>/dev/null)" in *"gate=none"*) ok "status --porcelain: gate=none before the first Stop gate run";; *) fail "status --porcelain: gate=none before the first Stop gate run";; esac
# the mod ships with the kit: a marketplace entry, a manifest, a hooks module
if command -v jq >/dev/null 2>&1; then
  jq -e '.plugins[] | select(.name == "slickrails-status") | .source' "$KIT_DIR/.claude-plugin/marketplace.json" >/dev/null 2>&1 \
    && jq -e '.name == "slickrails-status"' "$KIT_DIR/mods/slickrails-status/.claude-plugin/plugin.json" >/dev/null 2>&1 \
    && jq -e '.modules | length == 1' "$KIT_DIR/mods/slickrails-status/hooks/hooks.json" >/dev/null 2>&1 \
    && [ -f "$KIT_DIR/mods/slickrails-status/hooks/register.ts" ] \
    && ok "mod: slickrails-status ships with a marketplace entry, manifest and hooks module" \
    || fail "mod: slickrails-status ships with a marketplace entry, manifest and hooks module"
fi

# ------------------------------------------------------------- bootstrap ----

BOOT_HOME="$WORK/boot-home"
BOOT_BIN="$WORK/boot-bin"
mkdir -p "$BOOT_BIN"
# SLICKRAILS_BIN keeps the test from touching the user's real bin dirs.
if git -C "$KIT_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  SLICKRAILS_REPO="$KIT_DIR" SLICKRAILS_HOME="$BOOT_HOME" SLICKRAILS_BIN="$BOOT_BIN" \
    sh "$KIT_DIR/bootstrap.sh" >/dev/null 2>&1 || true
  [ -x "$BOOT_HOME/bin/slickrails" ] && [ -x "$BOOT_BIN/slickrails" ] \
    && [ "$(sh "$BOOT_HOME/bin/slickrails" version)" = "$(cat "$KIT_DIR/VERSION")" ] \
    && ok "bootstrap: clones kit, links CLI into SLICKRAILS_BIN" \
    || fail "bootstrap: clones kit, links CLI into SLICKRAILS_BIN"
  # the stack adapters are part of the tool: the clone has them (install.sh stops without stacks/lib.sh)
  [ -f "$BOOT_HOME/stacks/lib.sh" ] && [ -f "$BOOT_HOME/stacks/node.sh" ] \
    && ok "bootstrap: the clone has the stack adapters (stacks/)" || fail "bootstrap: the clone has the stack adapters (stacks/) ($(ls "$BOOT_HOME" | tr '\n' ' '))"
  [ "$(sh "$BOOT_BIN/slickrails" version 2>/dev/null)" = "$(cat "$KIT_DIR/VERSION")" ] \
    && ok "bootstrap: the command in SLICKRAILS_BIN works" || fail "bootstrap: the command in SLICKRAILS_BIN works"
  # the README media are not part of the tool: the clone leaves them out (on Windows too, where Git Bash rewrites
  # arguments that look like paths)
  if [ -f "$BOOT_HOME/install.sh" ] && [ ! -e "$BOOT_HOME/assets" ] && [ ! -e "$BOOT_HOME/demo" ]; then
    ok "bootstrap: the clone leaves the README media (assets/, demo/) out"
  else fail "bootstrap: the clone leaves the README media (assets/, demo/) out ($(ls "$BOOT_HOME" | tr '\n' ' '))"; fi
  # nor the examples: they are for reading and trying, not for installing
  if [ -f "$BOOT_HOME/install.sh" ] && [ -d "$KIT_DIR/examples" ] && [ ! -e "$BOOT_HOME/examples" ]; then
    ok "bootstrap: the clone leaves the examples (examples/) out"
  else fail "bootstrap: the clone leaves the examples (examples/) out ($(ls "$BOOT_HOME" | tr '\n' ' '))"; fi
  # a half install (a .git without files, the checkout was interrupted) is completed on the next run
  # (one commit behind upstream: the pull must not take the missing files for deletions)
  rm -rf "$WORK/boot-up" "$WORK/boot-half"; git clone -q "$KIT_DIR" "$WORK/boot-up" 2>/dev/null
  git -C "$WORK/boot-up" checkout -q -B main   # CI checks out a detached merge commit; a pull needs a branch
  git clone -q --no-checkout "$WORK/boot-up" "$WORK/boot-half" 2>/dev/null
  ( cd "$WORK/boot-up" && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m "upstream moved on" )
  SLICKRAILS_REPO="$WORK/boot-up" SLICKRAILS_HOME="$WORK/boot-half" SLICKRAILS_BIN="$BOOT_BIN" sh "$KIT_DIR/bootstrap.sh" >/dev/null 2>&1 || true
  [ -f "$WORK/boot-half/install.sh" ] && [ "$(git -C "$WORK/boot-half" log -1 --format=%s 2>/dev/null)" = "upstream moved on" ] \
    && ok "bootstrap: a half install one commit behind is checked out and updated on the next run" \
    || fail "bootstrap: a half install one commit behind is checked out and updated on the next run"
  # an empty SLICKRAILS_HOME made beforehand is used; a non-empty one that is no clone is refused, not nested into
  rm -rf "$WORK/boot-empty"; mkdir -p "$WORK/boot-empty"
  SLICKRAILS_REPO="$KIT_DIR" SLICKRAILS_HOME="$WORK/boot-empty" SLICKRAILS_BIN="$BOOT_BIN" sh "$KIT_DIR/bootstrap.sh" >/dev/null 2>&1 || true
  [ -f "$WORK/boot-empty/install.sh" ] && ok "bootstrap: an empty SLICKRAILS_HOME made beforehand is used" || fail "bootstrap: an empty SLICKRAILS_HOME made beforehand is used"
  rm -rf "$WORK/boot-busy"; mkdir -p "$WORK/boot-busy"; : > "$WORK/boot-busy/notes.txt"
  SLICKRAILS_REPO="$KIT_DIR" SLICKRAILS_HOME="$WORK/boot-busy" SLICKRAILS_BIN="$BOOT_BIN" sh "$KIT_DIR/bootstrap.sh" >/dev/null 2>&1
  BB_RC=$?
  [ "$BB_RC" -ne 0 ] && [ ! -e "$WORK/boot-busy.partial" ] && [ "$(ls "$WORK/boot-busy")" = "notes.txt" ] \
    && ok "bootstrap: a non-empty SLICKRAILS_HOME that is no clone is refused, nothing nested into it" \
    || fail "bootstrap: a non-empty SLICKRAILS_HOME that is no clone is refused (exit $BB_RC)"
  # an interrupted fresh clone leaves only $DEST.partial, which the next run replaces
  rm -rf "$WORK/boot-fresh" "$WORK/boot-fresh.partial"; mkdir -p "$WORK/boot-fresh.partial/.git"
  SLICKRAILS_REPO="$KIT_DIR" SLICKRAILS_HOME="$WORK/boot-fresh" SLICKRAILS_BIN="$BOOT_BIN" sh "$KIT_DIR/bootstrap.sh" >/dev/null 2>&1 || true
  [ -f "$WORK/boot-fresh/install.sh" ] && [ ! -e "$WORK/boot-fresh.partial" ] \
    && ok "bootstrap: a leftover partial clone is replaced, the kit lands in place" || fail "bootstrap: a leftover partial clone is replaced, the kit lands in place"
  # a SLICKRAILS_HOME with a trailing slash: the clone is built next to it, not inside it
  rm -rf "$WORK/boot-slash" "$WORK/boot-slash.partial"
  SLICKRAILS_REPO="$KIT_DIR" SLICKRAILS_HOME="$WORK/boot-slash/" SLICKRAILS_BIN="$BOOT_BIN" sh "$KIT_DIR/bootstrap.sh" >/dev/null 2>&1 || true
  [ -f "$WORK/boot-slash/install.sh" ] && [ ! -e "$WORK/boot-slash/.partial" ] && [ ! -e "$WORK/boot-slash.partial" ] \
    && ok "bootstrap: a SLICKRAILS_HOME with a trailing slash works" || fail "bootstrap: a SLICKRAILS_HOME with a trailing slash works"
  # an explicitly named bin dir that does not exist yet is created, not swapped for ~/.local/bin
  SLICKRAILS_REPO="$KIT_DIR" SLICKRAILS_HOME="$BOOT_HOME" SLICKRAILS_BIN="$WORK/boot-bin-new/sub" HOME="$WORK/boot-fakehome" \
    sh "$KIT_DIR/bootstrap.sh" >/dev/null 2>&1 || true
  [ -x "$WORK/boot-bin-new/sub/slickrails" ] && [ ! -e "$WORK/boot-fakehome/.local/bin/slickrails" ] \
    && ok "bootstrap: a SLICKRAILS_BIN that does not exist yet is created and used" \
    || fail "bootstrap: a SLICKRAILS_BIN that does not exist yet is created and used"
  # Git Bash without symlink permission: `ln -s` copies. A copy of bin/slickrails would look for the kit next to itself.
  mkdir -p "$WORK/copy-ln" "$WORK/boot-bin2"
  printf '#!/bin/sh\n# ln that copies, like Git Bash without symlink permission\nfor a in "$@"; do case "$a" in -*) ;; *) set -- "$@" "$a";; esac; shift; done\ncp "$1" "$2"\n' > "$WORK/copy-ln/ln"
  chmod +x "$WORK/copy-ln/ln"
  PATH="$WORK/copy-ln:$PATH" SLICKRAILS_REPO="$KIT_DIR" SLICKRAILS_HOME="$BOOT_HOME" SLICKRAILS_BIN="$WORK/boot-bin2" \
    sh "$KIT_DIR/bootstrap.sh" >/dev/null 2>&1 || true
  [ "$(sh "$WORK/boot-bin2/slickrails" version 2>/dev/null)" = "$(cat "$KIT_DIR/VERSION")" ] \
    && ok "bootstrap: where ln -s copies (Git Bash), the command still finds the kit" \
    || fail "bootstrap: where ln -s copies (Git Bash), the command still finds the kit"
  # bootstrap run inside a project whose installation doctor finds problems (no core.hooksPath, no hooks): the kit
  # is installed all the same, so the install succeeds, shows doctor's findings and ends with a hint to them
  rm -rf "$WORK/boot-proj"; mkdir -p "$WORK/boot-proj/.slickrails"; git -C "$WORK/boot-proj" init -q
  printf 'CHECK_TEST=""\n' > "$WORK/boot-proj/.slickrails/config.sh"
  BD_OUT="$(cd "$WORK/boot-proj" && CI='' SLICKRAILS_REPO="$KIT_DIR" SLICKRAILS_HOME="$BOOT_HOME" \
    SLICKRAILS_BIN="$BOOT_BIN" sh "$KIT_DIR/bootstrap.sh" 2>&1)"
  BD_RC=$?
  [ "$BD_RC" -eq 0 ] && printf '%s\n' "$BD_OUT" | grep -q 'PROBLEM  core.hooksPath is not set' \
    && printf '%s\n' "$BD_OUT" | grep -q "slickrails: done" \
    && printf '%s\n' "$BD_OUT" | tail -n 3 | grep -qi 'problem' \
    && ok "bootstrap: a red doctor in the current project still ends the install with exit 0 and points to the problems" \
    || fail "bootstrap: a red doctor in the current project still ends the install with exit 0 and points to the problems (exit $BD_RC)"
  # outside a project doctor is green: the closing line does not talk about problems
  BG_OUT="$(cd "$WORK" && SLICKRAILS_REPO="$KIT_DIR" SLICKRAILS_HOME="$BOOT_HOME" SLICKRAILS_BIN="$BOOT_BIN" \
    sh "$KIT_DIR/bootstrap.sh" 2>&1)"
  BG_RC=$?
  [ "$BG_RC" -eq 0 ] && printf '%s\n' "$BG_OUT" | grep -q "slickrails: done" \
    && ! printf '%s\n' "$BG_OUT" | tail -n 3 | grep -qi 'problem' \
    && ok "bootstrap: a green doctor ends with the plain closing line" \
    || fail "bootstrap: a green doctor ends with the plain closing line (exit $BG_RC)"
  # a real install failure still fails: a clone that cannot be made, a command that cannot be linked
  BF_OUT="$(cd "$WORK" && SLICKRAILS_REPO="$WORK/no-such-repo" SLICKRAILS_HOME="$WORK/boot-noclone" \
    SLICKRAILS_BIN="$BOOT_BIN" sh "$KIT_DIR/bootstrap.sh" 2>&1)"
  BF_RC=$?
  [ "$BF_RC" -ne 0 ] && ! printf '%s\n' "$BF_OUT" | grep -q "slickrails: done" && [ ! -e "$WORK/boot-noclone" ] \
    && ok "bootstrap: a failed clone ends with an error, not with the closing line" \
    || fail "bootstrap: a failed clone ends with an error, not with the closing line (exit $BF_RC)"
  : > "$WORK/boot-notadir"
  BL_OUT="$(cd "$WORK" && SLICKRAILS_REPO="$KIT_DIR" SLICKRAILS_HOME="$BOOT_HOME" SLICKRAILS_BIN="$WORK/boot-notadir/bin" \
    HOME="$WORK/boot-notadir" sh "$KIT_DIR/bootstrap.sh" 2>&1)"
  BL_RC=$?
  [ "$BL_RC" -ne 0 ] && ! printf '%s\n' "$BL_OUT" | grep -q "slickrails: done" \
    && ok "bootstrap: a command that cannot be linked ends with an error, not with the closing line" \
    || fail "bootstrap: a command that cannot be linked ends with an error, not with the closing line (exit $BL_RC)"
else
  # the test clones the kit; a plain copy (e.g. extracted from `git archive`) has nothing to clone
  printf 'SKIP  bootstrap: the kit is not a git checkout (the test clones it)\n'
fi

# ------------------------------------------------------ upgrade (sparse) ----
# An install made by bootstrap.sh before examples/ existed has a sparse file without !/examples/; `slickrails upgrade`
# must not check the examples out there. Such an install also has the CLI of its time, and `upgrade` runs that old
# bin/slickrails: it pulls, then calls the new install.sh version. One upgrade has to be enough. Offline: the
# "upstream" is a local clone of this kit (bootstrap.sh reaches it over file://, so --depth and --filter work), one
# commit with the CLI and installer of v1.6.0 (the last release before examples/) and no examples/, and one that
# brings examples/ with the current CLI and installer.

if ! git -C "$KIT_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  printf 'SKIP  upgrade (sparse): the kit is not a git checkout (the test clones it)\n'
elif [ -z "$(git -C "$KIT_DIR" tag -l 'v1.6.0')" ]; then
  fail "upgrade (sparse): needs the kit's release tag v1.6.0 (git fetch --tags)"
else
  UPG_UP="$WORK/upg-up"; rm -rf "$UPG_UP" "$WORK/upg-sparse" "$WORK/upg-plain"
  git clone -q "$KIT_DIR" "$UPG_UP" 2>/dev/null
  git -C "$UPG_UP" checkout -q -B main
  git -C "$KIT_DIR" show v1.6.0:bin/slickrails > "$UPG_UP/bin/slickrails"; git -C "$KIT_DIR" show v1.6.0:install.sh > "$UPG_UP/install.sh"
  cp "$KIT_DIR/bootstrap.sh" "$UPG_UP/bootstrap.sh"
  # (nor the stack adapters, SLI-304: an old install has no stacks/, and the upgrade must bring them)
  git -C "$UPG_UP" rm -r -q --ignore-unmatch examples stacks
  git -C "$UPG_UP" add -A
  git -C "$UPG_UP" -c user.email=t@t -c user.name=t commit -q -m "before examples"
  SLICKRAILS_REPO="file://$UPG_UP" SLICKRAILS_HOME="$WORK/upg-sparse" SLICKRAILS_BIN="$WORK/upg-bin" sh "$KIT_DIR/bootstrap.sh" >/dev/null 2>&1 || true
  cp "$WORK/upg-sparse/.git/info/sparse-checkout" "$WORK/upg-sparse-current" 2>/dev/null
  # as in practice: bootstrap.sh's --depth 1 --filter=blob:none must take effect (a plain local path ignores both)
  [ "$(git -C "$WORK/upg-sparse" rev-parse --is-shallow-repository 2>/dev/null)" = "true" ] \
    && [ -n "$(git -C "$WORK/upg-sparse" config remote.origin.partialclonefilter 2>/dev/null)" ] \
    && ok "upgrade: the test install is a shallow partial clone, as bootstrap.sh makes it" \
    || fail "upgrade: the test install is a shallow partial clone, as bootstrap.sh makes it (shallow: $(git -C "$WORK/upg-sparse" rev-parse --is-shallow-repository 2>/dev/null); filter: $(git -C "$WORK/upg-sparse" config remote.origin.partialclonefilter 2>/dev/null))"
  printf '/*\n!/assets/\n!/demo/\n' > "$WORK/upg-sparse/.git/info/sparse-checkout"   # what bootstrap.sh wrote before
  git clone -q "$UPG_UP" "$WORK/upg-plain" 2>/dev/null                              # an install without sparse checkout
  git -C "$UPG_UP" checkout -q HEAD~1 -- examples stacks
  cp "$KIT_DIR/bin/slickrails" "$UPG_UP/bin/slickrails"; cp "$KIT_DIR/install.sh" "$UPG_UP/install.sh"
  git -C "$UPG_UP" add -A
  git -C "$UPG_UP" -c user.email=t@t -c user.name=t commit -q -m "examples arrive"

  # the old CLI (v1.6.0) does the upgrade, as it does in an old install
  UPG_OUT="$(sh "$WORK/upg-sparse/bin/slickrails" upgrade 2>&1)"; UPG_RC=$?
  if [ "$UPG_RC" -eq 0 ] && [ "$(git -C "$WORK/upg-sparse" log -1 --format=%s)" = "examples arrive" ] \
    && [ -f "$WORK/upg-sparse/install.sh" ] && [ ! -e "$WORK/upg-sparse/examples" ] \
    && [ ! -e "$WORK/upg-sparse/assets" ] && [ ! -e "$WORK/upg-sparse/demo" ]; then
    ok "upgrade: an install with the old sparse file (no !/examples/) leaves examples/ out after the pull"
  else fail "upgrade: an install with the old sparse file (no !/examples/) leaves examples/ out after the pull (exit $UPG_RC; $(ls "$WORK/upg-sparse" | tr '\n' ' '); $(printf '%s' "$UPG_OUT" | tail -2 | tr '\n' ' '))"; fi
  # the upgraded kit has the stack adapters, and its init finds two stacks with them
  if [ -f "$WORK/upg-sparse/stacks/lib.sh" ]; then
    UPG_REPO="$WORK/upg-stacks"; rm -rf "$UPG_REPO"; mkdir -p "$UPG_REPO/web"; git -C "$UPG_REPO" init -q
    printf '[project]\nname = "t"\n' > "$UPG_REPO/pyproject.toml"; mkdir "$UPG_REPO/tests"
    printf '{"name":"w","scripts":{"test":"vitest run"}}' > "$UPG_REPO/web/package.json"
    sh "$WORK/upg-sparse/bin/slickrails" init "$UPG_REPO" >/dev/null 2>&1
    grep -qxF 'CHECK_TEST="python3 -m pytest -q && (cd web && npm test --if-present)"' "$UPG_REPO/.slickrails/config.sh" 2>/dev/null \
      && ok "upgrade: an install from before the stack adapters gets stacks/ with the upgrade, and init uses them" \
      || fail "upgrade: an install from before the stack adapters gets stacks/ with the upgrade, and init uses them ($(grep '^CHECK_TEST' "$UPG_REPO/.slickrails/config.sh" 2>/dev/null))"
  else
    fail "upgrade: an install from before the stack adapters gets stacks/ with the upgrade ($(ls "$WORK/upg-sparse" | tr '\n' ' '))"
  fi
  [ -s "$WORK/upg-sparse-current" ] && cmp -s "$WORK/upg-sparse-current" "$WORK/upg-sparse/.git/info/sparse-checkout" \
    && ok "upgrade: the sparse file is the one bootstrap.sh writes today" \
    || fail "upgrade: the sparse file is the one bootstrap.sh writes today ($(tr '\n' ' ' < "$WORK/upg-sparse/.git/info/sparse-checkout"))"
  # a second upgrade with nothing new changes nothing and stays quiet about the sparse file
  UPG_OUT2="$(sh "$WORK/upg-sparse/bin/slickrails" upgrade 2>&1)"; UPG_RC2=$?
  [ "$UPG_RC2" -eq 0 ] && ! printf '%s\n' "$UPG_OUT2" | grep -q 'sparse checkout updated' && [ ! -e "$WORK/upg-sparse/examples" ] \
    && ok "upgrade: a second run with a current sparse file changes nothing" \
    || fail "upgrade: a second run with a current sparse file changes nothing (exit $UPG_RC2; $(printf '%s' "$UPG_OUT2" | tail -2 | tr '\n' ' '))"

  # the old sparse file already let examples/ in, and applying the new one fails (another git holds the index): the
  # upgrade says so and fails, and the next run (lock gone) still takes examples/ out
  rm -rf "$WORK/upg-lock"; git clone -q "$UPG_UP" "$WORK/upg-lock" 2>/dev/null
  git -C "$WORK/upg-lock" config core.sparseCheckout true; printf '/*\n!/assets/\n!/demo/\n' > "$WORK/upg-lock/.git/info/sparse-checkout"
  git -C "$WORK/upg-lock" read-tree -mu HEAD 2>/dev/null; : > "$WORK/upg-lock/.git/index.lock"
  UPG_OUT="$(sh "$WORK/upg-lock/bin/slickrails" upgrade 2>&1)"; UPG_RC=$?
  rm -f "$WORK/upg-lock/.git/index.lock"
  [ "$UPG_RC" -ne 0 ] && printf '%s\n' "$UPG_OUT" | grep -q 'could not apply the new sparse file' \
    && ok "upgrade: a sparse file that cannot be applied fails the upgrade with a message" \
    || fail "upgrade: a sparse file that cannot be applied fails the upgrade with a message (exit $UPG_RC; $(printf '%s' "$UPG_OUT" | tail -2 | tr '\n' ' '))"
  sh "$WORK/upg-lock/bin/slickrails" upgrade >/dev/null 2>&1 && [ -f "$WORK/upg-lock/install.sh" ] && [ ! -e "$WORK/upg-lock/examples" ] \
    && ok "upgrade: after a failed apply the next run still takes examples/ out" \
    || fail "upgrade: after a failed apply the next run still takes examples/ out ($(ls "$WORK/upg-lock" | tr '\n' ' '))"

  # a full clone (no sparse checkout) stays one: everything is checked out, no sparse file appears
  UPG_OUT="$(sh "$WORK/upg-plain/bin/slickrails" upgrade 2>&1)"; UPG_RC=$?
  if [ "$UPG_RC" -eq 0 ] && [ "$(git -C "$WORK/upg-plain" log -1 --format=%s)" = "examples arrive" ] \
    && [ -d "$WORK/upg-plain/examples" ] && [ -d "$WORK/upg-plain/assets" ] \
    && [ -z "$(git -C "$WORK/upg-plain" config core.sparseCheckout)" ] && [ ! -e "$WORK/upg-plain/.git/info/sparse-checkout" ]; then
    ok "upgrade: an install without sparse checkout stays a full checkout"
  else fail "upgrade: an install without sparse checkout stays a full checkout (exit $UPG_RC; $(printf '%s' "$UPG_OUT" | tail -2 | tr '\n' ' '))"; fi

  # an install whose old sparse file already let examples/ in (pulled with the old CLI), for the cases below
  upg_old_clone() { # upg_old_clone <dir>
    rm -rf "$1"; git clone -q "$UPG_UP" "$1" 2>/dev/null
    git -C "$1" config core.sparseCheckout true; printf '/*\n!/assets/\n!/demo/\n' > "$1/.git/info/sparse-checkout"
    git -C "$1" read-tree -mu HEAD 2>/dev/null
  }
  UPG_EX="$(git -C "$UPG_UP" ls-files examples | grep -v '/\.' | head -1)"
  # with nothing to do, version prints the version and nothing else
  UPG_OUT="$(sh "$WORK/upg-sparse/install.sh" version 2>&1)"
  [ "$UPG_OUT" = "$(cat "$WORK/upg-sparse/VERSION")" ] \
    && ok "upgrade: install.sh version on a current install prints only the version" \
    || fail "upgrade: install.sh version on a current install prints only the version ($(printf '%s' "$UPG_OUT" | tr '\n' ' '))"
  # when the sync does act, its message goes to stderr: $(slickrails version) and $(install.sh version) stay the version
  upg_old_clone "$WORK/upg-quiet"
  UPG_OUT="$(sh "$WORK/upg-quiet/install.sh" version 2>"$WORK/upg-quiet-err")"; UPG_RC=$?
  UPG_OUT2="$(sh "$WORK/upg-quiet/bin/slickrails" version 2>/dev/null)"
  if [ "$UPG_RC" -eq 0 ] && [ "$UPG_OUT" = "$(cat "$WORK/upg-quiet/VERSION")" ] && [ "$UPG_OUT2" = "$UPG_OUT" ] \
    && grep -q 'sparse checkout updated' "$WORK/upg-quiet-err" && [ ! -e "$WORK/upg-quiet/examples" ]; then
    ok "upgrade: the sync's message goes to stderr; version's output is only the version"
  else fail "upgrade: the sync's message goes to stderr; version's output is only the version (exit $UPG_RC; stdout: $(printf '%s' "$UPG_OUT" | tr '\n' ' '); stderr: $(tr '\n' ' ' < "$WORK/upg-quiet-err"))"; fi

  # a sparse file of the kit developer's own (no list bootstrap.sh ever wrote) is not replaced: only known old lists are
  upg_old_clone "$WORK/upg-own"
  printf '/*\n!/assets/\n' > "$WORK/upg-own/.git/info/sparse-checkout"; git -C "$WORK/upg-own" read-tree -mu HEAD 2>/dev/null
  cp "$WORK/upg-own/.git/info/sparse-checkout" "$WORK/upg-own-before"
  UPG_OUT="$(sh "$WORK/upg-own/install.sh" version 2>&1)"; UPG_RC=$?
  if [ "$UPG_RC" -eq 0 ] && [ "$UPG_OUT" = "$(cat "$WORK/upg-own/VERSION")" ] \
    && cmp -s "$WORK/upg-own-before" "$WORK/upg-own/.git/info/sparse-checkout" && [ -d "$WORK/upg-own/examples" ]; then
    ok "upgrade: a sparse file of one's own is left as it is (only the known old bootstrap lists are replaced)"
  else fail "upgrade: a sparse file of one's own is left as it is (only the known old bootstrap lists are replaced) (exit $UPG_RC; $(tr '\n' ' ' < "$WORK/upg-own/.git/info/sparse-checkout"); $(printf '%s' "$UPG_OUT" | tr '\n' ' '))"; fi

  # a kit the user cannot write (a shared install): one line on stderr, version still prints the version, the sparse
  # file stays the old one with no leftovers, and once it can be written the next run applies it. Case 1: neither the
  # file nor its directory can be written. Case 2: only the directory (no backup possible, the file itself could be
  # written): nothing may be written either, or a failed apply could not go back and the next run would not retry.
  # Case 3: only the file (the backup works, the new list does not): the backup goes back.
  for UPG_RO in both dir file; do
    upg_old_clone "$WORK/upg-ro-$UPG_RO"; UPG_INFO="$WORK/upg-ro-$UPG_RO/.git/info"
    [ "$UPG_RO" != dir ] && chmod a-w "$UPG_INFO/sparse-checkout"
    [ "$UPG_RO" != file ] && chmod a-w "$UPG_INFO"
    if [ -w "$UPG_INFO" ] && [ -w "$UPG_INFO/sparse-checkout" ]; then
      chmod u+w "$UPG_INFO" "$UPG_INFO/sparse-checkout"; printf 'SKIP  upgrade: read-only kit (%s): permissions do not hold (root?)\n' "$UPG_RO"; continue
    fi
    UPG_OUT="$(sh "$WORK/upg-ro-$UPG_RO/install.sh" version 2>"$WORK/upg-ro-err")"; UPG_RC=$?
    chmod u+w "$UPG_INFO" "$UPG_INFO/sparse-checkout"
    if [ "$UPG_RC" -ne 0 ] && [ "$UPG_OUT" = "$(cat "$WORK/upg-ro-$UPG_RO/VERSION")" ] && [ "$(wc -l < "$WORK/upg-ro-err" | tr -d ' ')" = 1 ] \
      && grep -q 'could not write' "$WORK/upg-ro-err" && [ "$(cat "$UPG_INFO/sparse-checkout")" = "$(printf '/*\n!/assets/\n!/demo/')" ] \
      && [ ! -e "$UPG_INFO/sparse-checkout.old" ]; then
      ok "upgrade: a kit that cannot be written ($UPG_RO): one line, the version, the old sparse file as it was"
    else fail "upgrade: a kit that cannot be written ($UPG_RO): one line, the version, the old sparse file as it was (exit $UPG_RC; stdout: $(printf '%s' "$UPG_OUT" | tr '\n' ' '); stderr: $(tr '\n' ' ' < "$WORK/upg-ro-err"); file: $(tr '\n' ' ' < "$UPG_INFO/sparse-checkout"); $(ls "$UPG_INFO" | tr '\n' ' '))"; fi
    sh "$WORK/upg-ro-$UPG_RO/install.sh" version >/dev/null 2>&1 && [ ! -e "$WORK/upg-ro-$UPG_RO/examples" ] \
      && ok "upgrade: once the kit can be written ($UPG_RO), the next run applies the sparse file" \
      || fail "upgrade: once the kit can be written ($UPG_RO), the next run applies the sparse file ($(ls "$WORK/upg-ro-$UPG_RO" | tr '\n' ' '))"
  done

  # a staged change in the kit stops the sync before anything changes (read-tree -mu would drop it)
  upg_old_clone "$WORK/upg-staged"
  printf 'mine\n' >> "$WORK/upg-staged/README.md"; git -C "$WORK/upg-staged" add README.md
  UPG_OUT="$(sh "$WORK/upg-staged/install.sh" version 2>&1)"; UPG_RC=$?
  if [ "$UPG_RC" -ne 0 ] && printf '%s\n' "$UPG_OUT" | grep -q 'staged changes' \
    && [ "$(git -C "$WORK/upg-staged" diff --cached --name-only)" = "README.md" ] && tail -1 "$WORK/upg-staged/README.md" | grep -qx mine \
    && ! grep -q 'examples' "$WORK/upg-staged/.git/info/sparse-checkout"; then
    ok "upgrade: a staged change in the kit is kept; the sparse file is not touched and it says why (exit 1)"
  else fail "upgrade: a staged change in the kit is kept; the sparse file is not touched and it says why (exit $UPG_RC; $(git -C "$WORK/upg-staged" diff --cached --name-only); $(printf '%s' "$UPG_OUT" | tail -2 | tr '\n' ' '))"; fi

  # an unstaged change under examples/ (git would leave the file and still exit 0): not applied, the change stays
  upg_old_clone "$WORK/upg-dirty"
  printf 'mine\n' >> "$WORK/upg-dirty/$UPG_EX"
  UPG_OUT="$(sh "$WORK/upg-dirty/install.sh" version 2>&1)"; UPG_RC=$?
  if [ -n "$UPG_EX" ] && [ "$UPG_RC" -ne 0 ] && printf '%s\n' "$UPG_OUT" | grep -q 'local changes in a directory that would go' \
    && tail -1 "$WORK/upg-dirty/$UPG_EX" | grep -qx mine && ! grep -q 'examples' "$WORK/upg-dirty/.git/info/sparse-checkout"; then
    ok "upgrade: a changed file under examples/ is kept; the sparse file is not touched and it says why (exit 1)"
  else fail "upgrade: a changed file under examples/ is kept; the sparse file is not touched and it says why (exit $UPG_RC; $(printf '%s' "$UPG_OUT" | tail -2 | tr '\n' ' '))"; fi

  # an untracked file under examples/ keeps the directory: the message must not say examples/ stay out
  upg_old_clone "$WORK/upg-untracked"
  printf 'mine\n' > "$WORK/upg-untracked/examples/mine.txt"
  UPG_OUT="$(sh "$WORK/upg-untracked/install.sh" version 2>&1)"; UPG_RC=$?
  if [ "$UPG_RC" -eq 0 ] && printf '%s\n' "$UPG_OUT" | grep -q 'still in the kit.*examples/' \
    && ! printf '%s\n' "$UPG_OUT" | grep -q 'stay out of the kit' \
    && [ -f "$WORK/upg-untracked/examples/mine.txt" ] && [ ! -e "$WORK/upg-untracked/$UPG_EX" ]; then
    ok "upgrade: an untracked file under examples/ stays, and the message names examples/ as still there"
  else fail "upgrade: an untracked file under examples/ stays, and the message names examples/ as still there (exit $UPG_RC; $(printf '%s' "$UPG_OUT" | tail -2 | tr '\n' ' '))"; fi

  # init through an old install's kit takes examples/ out as well, and the install into the project goes on
  upg_old_clone "$WORK/upg-init"
  rm -rf "$WORK/upg-init-proj"; mkdir -p "$WORK/upg-init-proj"; git -C "$WORK/upg-init-proj" init -q
  UPG_OUT="$(sh "$WORK/upg-init/install.sh" "$WORK/upg-init-proj" 2>&1)"; UPG_RC=$?
  if [ "$UPG_RC" -eq 0 ] && [ ! -e "$WORK/upg-init/examples" ] && [ -f "$WORK/upg-init-proj/.slickrails/SLICKRAILS.md" ] \
    && printf '%s\n' "$UPG_OUT" | grep -q 'sparse checkout updated'; then
    ok "init: an old install's kit gets the current sparse file (examples/ out), the project is installed"
  else fail "init: an old install's kit gets the current sparse file (examples/ out), the project is installed (exit $UPG_RC; $(ls "$WORK/upg-init" | tr '\n' ' '))"; fi
fi

# ------------------------------------------------------------ pre-commit ----

new_repo hook-repo
printf '{"name":"t","scripts":{"test":"node -e \\"console.log(1)\\""}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
git add -A && git commit -qm "init" --no-verify

# Fixture assembled from parts so this file itself never matches the scanner.
FAKE_KEY="sk-""abcdefghijklmnopqrstuvwxyz123456"
printf 'key = "%s"\n' "$FAKE_KEY" > leak.js
git add leak.js
# gitleaks judges by entropy and lets a low-entropy key through (seen with gitleaks 8.30); the patterns still run
mkdir -p "$WORK/lenient-gitleaks"; printf '#!/bin/sh\nexit 0\n' > "$WORK/lenient-gitleaks/gitleaks"; chmod +x "$WORK/lenient-gitleaks/gitleaks"
PATH="$WORK/lenient-gitleaks:$PATH" sh .githooks/pre-commit >/dev/null 2>&1
[ $? -eq 1 ] && ok "pre-commit: a key gitleaks lets through is still caught by the patterns" \
  || fail "pre-commit: a key gitleaks lets through is still caught by the patterns"
expect "pre-commit: blocks staged secret" 1 git commit -qm leak
OUT="$(PATH="$WORK/lenient-gitleaks:$PATH" sh .githooks/pre-commit 2>&1)"
case "$OUT" in *"pattern scan"*) ok "pre-commit: a pattern hit says the pattern scan found it";;
  *) fail "pre-commit: a pattern hit says the pattern scan found it (got: $OUT)";; esac
git reset -q leak.js && rm leak.js

# "sk-" inside a word is no key (SLI-177): the pattern starts at a word boundary, and a file path is no added line.
# Run with the lenient gitleaks stand-in, so only the pattern scan judges.
printf 'plugin = "disk-%s"\n' "encryptionmanagerpluginxx" > disk.js
git add disk.js
PATH="$WORK/lenient-gitleaks:$PATH" sh .githooks/pre-commit >/dev/null 2>&1
[ $? -eq 0 ] && ok "pre-commit: sk- inside disk-encryption… is no key" || fail "pre-commit: sk- inside disk-encryption… is no key"
git reset -q disk.js && rm disk.js
mkdir -p notes; printf 'harmless\n' > "notes/sk-""abcdefghijklmnopqrstuvwx.md"
git add notes
PATH="$WORK/lenient-gitleaks:$PATH" sh .githooks/pre-commit >/dev/null 2>&1
[ $? -eq 0 ] && ok "pre-commit: a file path that looks like a key (+++ b/…) is no hit" || fail "pre-commit: a file path that looks like a key (+++ b/…) is no hit"
git reset -q notes && rm -rf notes
for KEYLINE in "OPENAI=$FAKE_KEY" "  \"$FAKE_KEY\"" "x:$FAKE_KEY" "$FAKE_KEY" "OPENAI_KEY_$FAKE_KEY" "api-$FAKE_KEY" "url?key%3D$FAKE_KEY"; do
  printf '%s\n' "$KEYLINE" > leak2.txt; git add leak2.txt
  PATH="$WORK/lenient-gitleaks:$PATH" sh .githooks/pre-commit >/dev/null 2>&1
  [ $? -eq 1 ] && ok "pre-commit: a key after a word boundary is caught ($KEYLINE)" || fail "pre-commit: a key after a word boundary is caught ($KEYLINE)"
  git reset -q leak2.txt; rm leak2.txt
done

# gitleaks (SLI-177): `gitleaks git --staged` where the installed version has it (`protect` is deprecated), `protect`
# on older ones. Exit 1 with "leaks found" = a finding; exit 1 without it = gitleaks failed, still a block with its own
# words; any other exit is a warning, never "secrets found".
# Stand-ins for the external tool: each answers like the real one for its version.
GL="$WORK/gl"; mkdir -p "$GL/new" "$GL/old" "$GL/broken"
cat > "$GL/new/gitleaks" <<'GLEOF'
#!/bin/sh
case "$*" in
  "git --help") printf 'Usage:\n  gitleaks git [flags] [repo]\n'; exit 0;;
  git*--staged*) echo "leaks found: 1" >&2; exit 1;;
  *) exit 0;;
esac
GLEOF
cat > "$GL/old/gitleaks" <<'GLEOF'
#!/bin/sh
case "$1" in
  protect) case "$*" in *--staged*) echo "leaks found: 1" >&2; exit 1;; esac; exit 0;;
  *) printf 'Usage:\n  gitleaks [command]\n\nAvailable Commands:\n  detect\n  protect\n'; exit 0;;
esac
GLEOF
cat > "$GL/broken/gitleaks" <<'GLEOF'
#!/bin/sh
case "$*" in
  "git --help") printf 'Usage:\n  gitleaks git [flags] [repo]\n'; exit 0;;
  *) echo "failed to load config: toml: line 3: expected '='" >&2; exit 126;;
esac
GLEOF
# Real gitleaks (8.30.1) ends a fatal error (broken .gitleaks.toml, missing --config, no repo) with an FTL line and exit 1,
# the same code as a finding; only a finding writes "leaks found".
mkdir -p "$GL/fatal"; cat > "$GL/fatal/gitleaks" <<'GLEOF'
#!/bin/sh
case "$*" in
  "git --help") printf 'Usage:\n  gitleaks git [flags] [repo]\n'; exit 0;;
  *) printf '\033[90m8:41PM\033[0m \033[31mFTL\033[0m unable to load gitleaks config, err: toml: expected character ]\n' >&2; exit 1;;
esac
GLEOF
chmod +x "$GL/new/gitleaks" "$GL/old/gitleaks" "$GL/broken/gitleaks" "$GL/fatal/gitleaks"
printf 'console.log("clean")\n' > clean.js; git add clean.js
OUT="$(PATH="$GL/new:$PATH" sh .githooks/pre-commit 2>&1)"; RC=$?
case "$RC:$OUT" in 1:*"gitleaks found potential secrets"*) ok "pre-commit: uses 'gitleaks git --staged' where gitleaks has it, and names gitleaks";;
  *) fail "pre-commit: uses 'gitleaks git --staged' where gitleaks has it, and names gitleaks (exit $RC: $OUT)";; esac
OUT="$(PATH="$GL/old:$PATH" sh .githooks/pre-commit 2>&1)"; RC=$?
case "$RC:$OUT" in 1:*"gitleaks found potential secrets"*) ok "pre-commit: falls back to 'gitleaks protect --staged' on an older gitleaks";;
  *) fail "pre-commit: falls back to 'gitleaks protect --staged' on an older gitleaks (exit $RC: $OUT)";; esac
OUT="$(PATH="$GL/broken:$PATH" sh .githooks/pre-commit 2>&1)"; RC=$?
case "$OUT" in *"secrets"*) fail "pre-commit: a gitleaks failure is not reported as secrets found ($OUT)";;
  *"failed to load config"*) [ $RC -eq 0 ] && ok "pre-commit: a gitleaks failure (exit 126) is a warning with its stderr, the commit goes on" \
    || fail "pre-commit: a gitleaks failure (exit 126) is a warning with its stderr, the commit goes on (exit $RC)";;
  *) fail "pre-commit: a gitleaks failure (exit 126) is a warning with its stderr (got: $OUT)";; esac
OUT="$(PATH="$GL/fatal:$PATH" sh .githooks/pre-commit 2>&1)"; RC=$?
case "$RC:$OUT" in *"secrets"*) fail "pre-commit: a fatal gitleaks error with exit 1 is not reported as secrets found ($OUT)";;
  1:*"gitleaks failed: FTL unable to load gitleaks config"*) ok "pre-commit: a fatal gitleaks error with exit 1 blocks as 'gitleaks failed' with its message";;
  *) fail "pre-commit: a fatal gitleaks error with exit 1 blocks as 'gitleaks failed' with its message (exit $RC: $OUT)";; esac
printf 'k = "%s"\n' "$FAKE_KEY" > leak3.js; git add leak3.js
PATH="$GL/broken:$PATH" sh .githooks/pre-commit >/dev/null 2>&1
[ $? -eq 1 ] && ok "pre-commit: with gitleaks failing, the pattern scan still blocks a key" \
  || fail "pre-commit: with gitleaks failing, the pattern scan still blocks a key"
git reset -q clean.js leak3.js; rm -f clean.js leak3.js

printf 'X=1\n' > .env
git add -f .env
expect "pre-commit: blocks .env file" 1 git commit -qm env
git reset -q .env && rm .env

printf 'console.log("ok")\n' > ok.js
git add ok.js
expect "pre-commit: clean commit passes" 0 git commit -qm "ok"

# Destination paths count, not just added/copied/modified ones (renames, type changes).
git mv ok.js .env
expect "pre-commit: blocks a rename onto .env" 1 git commit -qm "rename to env"
git reset -q --hard HEAD; rm -f .env

mkdir -p "my app/sub"; printf 'X=1\n' > "my app/sub/.env"
git add -f "my app/sub/.env"
expect "pre-commit: blocks nested .env in a path with spaces" 1 git commit -qm nested
git reset -q --hard HEAD; rm -rf "my app"

git mv ok.js .env.example
expect "pre-commit: rename onto .env.example passes" 0 git commit -qm "rename to example"

printf 'X=1\n' > .ENV; git add -f .ENV
expect "pre-commit: blocks .ENV (same file on case-insensitive file systems)" 1 git commit -qm upper
git reset -q --hard HEAD; rm -f .ENV

# git prints non-ASCII paths quoted unless -z is used; the quote broke the end-of-line match.
mkdir -p "café"; printf 'X=1\n' > "café/.env"; git add -f "café/.env"
expect "pre-commit: blocks .env below a non-ASCII directory" 1 git commit -qm unicode
git reset -q --hard HEAD; rm -rf "café"

# ------------------------------------------------------------ commit-msg (needs the section above) ----

i=0; while [ $i -lt 40 ]; do echo "console.log($i)"; i=$((i+1)); done > big.js
git add big.js
expect "commit-msg: blocks 40-line diff with one-liner" 1 git commit -qm "big"
# a placeholder left as printed ("Why: <…>") is no reason (SLI-177)
expect "commit-msg: the hook's own template copied with its <placeholders> is no body" 1 git commit -qm "<short title: what>

Why:  <the ask/problem in plain language>
What: <approach + key decisions>"
expect "commit-msg: a title plus one placeholder line is still too short" 1 git commit -qm "big" -m "Why: <the standard for this repo>" -m "What: forty lines"
expect "commit-msg: same diff with body passes" 0 git commit -qm "big

Why: test fixture for the commit-msg hook.
What: 40 lines of dummy logging."

printf 'x\n' > small.txt
git add small.txt
expect "commit-msg: small diff with one-liner passes" 0 git commit -qm "small"
i=0; while [ $i -lt 40 ]; do echo "frame($i)"; i=$((i+1)); done > frames.rs; git add frames.rs
expect "commit-msg: angle brackets inside a real sentence still count" 0 git commit -qm "frames" -m "Why: Vec<u8> is copied twice per frame." -m "What: borrow it."

# Generated files are not lines anyone wrote: a two-line change plus a 400-line lockfile is a small commit (SLI-177)
printf 'a\nb\n' > tiny.js
i=0; while [ $i -lt 400 ]; do echo "  pkg$i: 1.0.$i"; i=$((i+1)); done > pnpm-lock.yaml
git add tiny.js pnpm-lock.yaml
expect "commit-msg: a 400-line pnpm-lock.yaml does not count toward the threshold" 0 git commit -qm "bump deps"
mkdir -p "café/dist"
for F in yarn.lock Cargo.lock bun.lockb package-lock.json "café/dist/app.min.js" "café/dist/app.js.map" \
         "__snapshots__/view.test.js.snap"; do
  mkdir -p "$(dirname "$F")"
  i=0; while [ $i -lt 40 ]; do echo "line $i"; i=$((i+1)); done > "$F"
done
printf '\000\001\002' > logo.png; git add -A
expect "commit-msg: lockfiles, snapshots, minified files, source maps and binaries do not count" 0 git commit -qm "generated"
# what is not generated still counts, even with "lock" in its name
i=0; while [ $i -lt 40 ]; do echo "tick($i)"; i=$((i+1)); done > clock.js
git add clock.js
expect "commit-msg: clock.js is no lockfile and still counts" 1 git commit -qm "clock"
git reset -q clock.js && rm clock.js
for F in use-lock.ts file-lock.js; do
  i=0; while [ $i -lt 40 ]; do echo "lock($i)"; i=$((i+1)); done > "$F"; git add "$F"
  expect "commit-msg: $F is code with -lock in its name and still counts" 1 git commit -qm "lock"
  git reset -q "$F" && rm "$F"
done
# the threshold is set per repo in config.sh (the environment variable still wins for one commit)
printf 'a\nb\nc\nd\ne\n' > five.js; git add five.js
printf '\nCOMMIT_BODY_MIN="5"\n' >> .slickrails/config.sh
expect "commit-msg: COMMIT_BODY_MIN in config.sh lowers the threshold" 1 git commit -qm "five"
SLICKRAILS_COMMIT_BODY_MIN=100 git commit -qm "five" >/dev/null 2>&1
[ $? -eq 0 ] && ok "commit-msg: SLICKRAILS_COMMIT_BODY_MIN overrides config.sh" || fail "commit-msg: SLICKRAILS_COMMIT_BODY_MIN overrides config.sh"
printf 'COMMIT_BODY_MIN="many"\n' >> .slickrails/config.sh
printf 'f\n' >> five.js; git add five.js
OUT="$(git commit -qm "bad threshold" 2>&1)"; RC=$?
case "$OUT" in *COMMIT_BODY_MIN*) [ $RC -eq 0 ] && ok "commit-msg: a non-numeric threshold is named and the default applies" \
  || fail "commit-msg: a non-numeric threshold is named and the default applies (exit $RC)";;
  *) fail "commit-msg: a non-numeric threshold is named and the default applies (no warning: $OUT)";; esac
git checkout -q -- .slickrails/config.sh 2>/dev/null || sed -i.bak '/COMMIT_BODY_MIN/d' .slickrails/config.sh
rm -f .slickrails/config.sh.bak

# ------------------------------------------------------------- post-merge (needs the section above) ----

BR="$(git rev-parse --abbrev-ref HEAD)"
git checkout -q -b feat-x
printf 'console.log("f")\n' > feature.js
git add feature.js && git commit -qm "feat"
git checkout -q "$BR"
MERGE_OUT="$(git merge --no-ff --no-edit feat-x 2>&1)"
case "$MERGE_OUT" in
  *dossier*) ok "post-merge: reminds about the missing dossier";;
  *)         fail "post-merge: reminds about the missing dossier";;
esac

# -------------------------------------------------------------- pre-push (needs the section above) ----

git init -q --bare "$WORK/remote.git"
git remote add origin "$WORK/remote.git"

node -e 'const f="package.json",p=require(process.cwd()+"/"+f);p.scripts.test="node -e \"process.exit(1)\"";require("fs").writeFileSync(f,JSON.stringify(p))'
git add package.json && git commit -qm "red test

Why: fixture.
What: failing test." >/dev/null 2>&1
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
expect "pre-push: blocks red tests" 1 git push -q origin "$BRANCH"

node -e 'const f="package.json",p=require(process.cwd()+"/"+f);p.scripts.test="node -e \"console.log(1)\"";require("fs").writeFileSync(f,JSON.stringify(p))'
git add package.json && git commit -qm "green test

Why: fixture.
What: passing test." >/dev/null 2>&1
expect "pre-push: green tests pass" 0 git push -q origin "$BRANCH"
# the same tree and commands were just green: a second push of that state does not run them again
git commit -q --allow-empty -m "same tree"
PP_OUT="$(git push -q origin "$BRANCH" 2>&1)"; PP_RC=$?
case "$PP_OUT" in *"already green"*) [ "$PP_RC" -eq 0 ] && ok "pre-push: a state that was already green is not checked twice" || fail "pre-push: a state that was already green is not checked twice (exit $PP_RC)";;
  *) fail "pre-push: a state that was already green is not checked twice ($(printf '%s' "$PP_OUT" | tail -1))";; esac

# The checks must describe what leaves the machine: HEAD, with a clean working tree.
git commit -q --allow-empty -m "pending push"   # an up-to-date push never reaches the hook
printf '// local edit\n' >> feature.js
expect "pre-push: blocks when the working tree has uncommitted changes" 1 git push -q origin "$BRANCH"
git checkout -q -- feature.js

git branch -q side HEAD~1
expect "pre-push: refuses a ref other than HEAD (checks ran on HEAD)" 1 git push -q origin side
SLICKRAILS_SKIP=1 git push -q origin side >/dev/null 2>&1
PP_OUT="$(git push -q origin :side 2>&1)"; PP_RC=$?
[ "$PP_RC" -eq 0 ] && [ -z "$PP_OUT" ] && ok "pre-push: deleting a branch runs no checks" || fail "pre-push: deleting a branch runs no checks (exit $PP_RC: $(printf '%s' "$PP_OUT" | head -2 | tr '\n' ' '))"

git tag -a v0 -m "test tag"
expect "pre-push: annotated tag on HEAD passes" 0 git push -q origin v0

printf 'new\n' > untracked-note.txt
expect "pre-push: blocks when an untracked (not ignored) file is present" 1 git push -q origin "$BRANCH"
rm -f untracked-note.txt

git tag -a v-old HEAD~2 -m "old release"
expect "pre-push: a tag on an older commit passes (with a note)" 0 git push -q origin v-old

git branch -q side2 HEAD~1
expect "pre-push: every pushed ref is checked, not just the first" 1 git push -q origin "$BRANCH" side2
git branch -q -D side2

git commit -q --allow-empty -m "skip fixture"
SLICKRAILS_SKIP=1 git push -q origin "$BRANCH" >/dev/null 2>&1 \
  && ok "pre-push: SLICKRAILS_SKIP bypasses" || fail "pre-push: SLICKRAILS_SKIP bypasses"

# ------------------------------------------------------------- ai-review (needs the section above) ----
# Stub `claude` on PATH: this tests the wrapper protocol (verdict parsing, ERROR reporting), not model quality.

printf 'export const z = 1;\n' > z.js
git add z.js && git commit -qm "z"

# review_case <description> <want-exit> <needle|!needle> <stub-script> [ENV=value]
review_case() {
  mkdir -p "$WORK/stub"
  printf '#!/bin/sh\n%s\n' "$4" > "$WORK/stub/claude"; chmod +x "$WORK/stub/claude"
  # ${5:-} is zero or more VAR=value words for env, split on purpose
  # shellcheck disable=SC2086
  RV_OUT="$(PATH="$WORK/stub:$PATH" env ${5:-} sh .slickrails/ai-review.sh 2>&1)"; RV_RC=$?
  case "$3" in
    '!'*) NEEDLE="${3#!}"; case "$RV_OUT" in *"$NEEDLE"*) HIT=0;; *) HIT=1;; esac;;
    *)    case "$RV_OUT" in *"$3"*) HIT=1;; *) HIT=0;; esac;;
  esac
  if [ "$RV_RC" -eq "$2" ] && [ "$HIT" -eq 1 ]; then ok "$1"; else fail "$1 (exit $RV_RC, wanted $2; output: $(printf '%s' "$RV_OUT" | tail -2 | tr '\n' ' '))"; fi
}

review_case "ai-review: exact PASS verdict passes" 0 "PASS — push proceeds" \
  'cat >/dev/null; echo "VERDICT: PASS"'
# a failed review is remembered for the next one on this branch, and forgotten after a PASS
review_case "ai-review: a FAIL is remembered" 1 "FAIL — findings" 'cat >/dev/null; printf "VERDICT: FAIL\nz.js:1 — [high] — remembered-finding — boom\n"'
review_case "ai-review: the next review of the branch gets the previous findings" 0 "PASS — push proceeds" \
  "cat > '$WORK/review.in'; echo 'VERDICT: PASS'"
grep -q 'remembered-finding' "$WORK/review.in" 2>/dev/null && ok "ai-review: ...they are in the reviewer's input" || fail "ai-review: ...they are in the reviewer's input"
review_case "ai-review: after a PASS nothing is carried over" 0 "PASS — push proceeds" "cat > '$WORK/review.in'; echo 'VERDICT: PASS'"
grep -q 'remembered-finding' "$WORK/review.in" 2>/dev/null && fail "ai-review: ...the old findings are gone" || ok "ai-review: ...the old findings are gone"
review_case "ai-review: the output carries no shell job-control noise (Terminated)" 0 "!Terminated" \
  'cat >/dev/null; echo "VERDICT: PASS"'
review_case "ai-review: a finished review leaves no watcher process behind" 0 "PASS — push proceeds" \
  'cat >/dev/null; echo "VERDICT: PASS"' "REVIEW_TIMEOUT=$RT_UNIQ"
[ "$(running "[s]leep $RT_UNIQ")" = "0" ] \
  && ok "ai-review: no orphaned watcher sleep after the review" \
  || { fail "ai-review: no orphaned watcher sleep after the review"; pkill -f "sleep $RT_UNIQ" 2>/dev/null; }
review_case "ai-review: 'PASS but actually FAIL' is never a PASS" 3 "!PASS — push proceeds" \
  'cat >/dev/null; echo "VERDICT: PASS but actually FAIL: SQL injection"'
review_case "ai-review: 'PASS but actually FAIL' is reported as ERROR" 3 "ERROR" \
  'cat >/dev/null; echo "VERDICT: PASS but actually FAIL: SQL injection"'
review_case "ai-review: reviewer crash (exit 17) is reported as ERROR" 3 "ERROR" \
  'cat >/dev/null; exit 17'
review_case "ai-review: unparseable answer is reported as ERROR" 3 "ERROR" \
  'cat >/dev/null; echo "no verdict here"'
review_case "ai-review: FAIL verdict blocks (exit 1)" 1 "FAIL — findings" \
  'cat >/dev/null; printf "VERDICT: FAIL\nz.js:1 — [high] — issue — scenario\n"'
review_case "ai-review: REVIEW_ON_ERROR=block turns an invalid answer into a block" 1 "ERROR" \
  'cat >/dev/null; echo "no verdict here"' "REVIEW_ON_ERROR=block"

if command -v jq >/dev/null 2>&1; then
  JSON_STUB='cat >/dev/null; case "$*" in *--json-schema*) echo "$STUB_JSON";; *) echo "VERDICT: PASS";; esac'
  export STUB_JSON
  STUB_JSON='{"structured_output":{"verdict":"FAIL","findings":["z.js:1 — [high] — issue — scenario"]}}'
  review_case "ai-review: structured FAIL verdict blocks" 1 "FAIL — findings" "$JSON_STUB"
  STUB_JSON='{"structured_output":{"verdict":"PASS","findings":[]}}'
  review_case "ai-review: structured PASS verdict passes" 0 "PASS — push proceeds" "$JSON_STUB"
  STUB_JSON='{"structured_output":{"verdict":"MAYBE","findings":[]}}'
  review_case "ai-review: structured verdict outside PASS/FAIL is an ERROR" 3 "ERROR" "$JSON_STUB"
  # claude reports why it stopped on stdout, not stderr (a PR-sized diff hit --max-turns 3 on the first real run)
  review_case "ai-review: a reviewer that stopped says why (subtype from its JSON answer)" 3 "error_max_turns" \
    'cat >/dev/null; echo "{\"type\":\"result\",\"subtype\":\"error_max_turns\",\"is_error\":true}"; exit 1'
  review_case "ai-review: claude gets enough turns for a PR-sized diff" 0 "PASS — push proceeds" \
    'cat >/dev/null; case "$*" in *"--max-turns 3"*) exit 1;; esac; echo "VERDICT: PASS"'
  # the reviewer reads, it never runs or writes anything (found 2026-11-02: a review "reproduced" a finding by creating
  # and staging a file in the real repo, another ran `git restore .`)
  review_case "ai-review: claude reviews with read-only tools (no Bash, no Edit, no Write)" 0 "PASS — push proceeds" \
    'cat >/dev/null; case "$*" in *"--tools Read,Grep,Glob"*) echo "VERDICT: PASS";; *) echo "VERDICT: FAIL"; echo "tools not limited: $*";; esac'
  # ...and without the user's MCP servers (mail, CRM, cloud APIs) or the project's hooks (the Stop gate would run the
  # whole suite inside every review) — found by the real claude review, 2026-11-02
  review_case "ai-review: claude reviews without MCP servers and without project hooks" 0 "PASS — push proceeds" \
    'cat >/dev/null; case "$*" in *"--strict-mcp-config"*"--setting-sources user"*) echo "VERDICT: PASS";; *) echo "VERDICT: FAIL"; echo "not isolated: $*";; esac'
  # Windows: jq ends its output lines with \r\n — "PASS\r" must still be a PASS
  make_crlf_jq "$WORK/crlfjq"
  RV_PATH="$PATH"; PATH="$WORK/crlfjq:$PATH"
  STUB_JSON='{"structured_output":{"verdict":"PASS","findings":[]}}'
  review_case "ai-review: a structured PASS from a jq that writes CRLF (Windows) passes" 0 "PASS — push proceeds" "$JSON_STUB"
  PATH="$RV_PATH"
fi

GARBAGE='cat >/dev/null; echo "no verdict here"'
review_case "ai-review: FAIL without findings still says something" 1 "no details" \
  'cat >/dev/null; echo "VERDICT: FAIL"'
review_case "ai-review: a hanging reviewer is killed and reported as ERROR" 3 "timed out" \
  'cat >/dev/null; exec sleep 30' "REVIEW_TIMEOUT=1"
review_case "ai-review: REVIEW_ON_ERROR=Block (any case) blocks" 1 "Blocked" "$GARBAGE" "REVIEW_ON_ERROR=Block"
review_case "ai-review: an unknown REVIEW_ON_ERROR value is treated as block" 1 "Unknown REVIEW_ON_ERROR" "$GARBAGE" "REVIEW_ON_ERROR=blok"

cp .slickrails/config.sh "$WORK/config.bak"
printf 'REVIEW_ON_ERROR="block"\n' >> .slickrails/config.sh
review_case "ai-review: REVIEW_ON_ERROR=block set in config.sh blocks" 1 "Blocked" "$GARBAGE"
cp "$WORK/config.bak" .slickrails/config.sh

# Codex as the reviewer (REVIEW_CLI=codex, or auto without claude): the same protocol through `codex exec`, whose
# stub writes its last message to the -o file and records its arguments. A tool box without the real claude/codex
# (launchers: Git Bash keeps git in /mingw64/bin) makes "auto" testable on a machine that has both installed.
RTB="$WORK/review-tb"; CSTUB="$WORK/codex-stub"; mkdir -p "$RTB" "$CSTUB"
for T in git jq; do P="$(command -v "$T" 2>/dev/null)" && printf '#!/bin/sh\nexec "%s" "$@"\n' "$P" > "$RTB/$T" && chmod +x "$RTB/$T"; done
cat > "$CSTUB/codex" <<'CODEX'
#!/bin/sh
cat > /dev/null
OUT=""; for A in "$@"; do [ "$PREV" = "-o" ] && OUT="$A"; PREV="$A"; done
printf '%s\n' "$*" > "$CSTUB_ARGS"
[ -n "$OUT" ] && printf '%s\n' "$CSTUB_LAST" > "$OUT"
exit "${CSTUB_RC:-0}"
CODEX
chmod +x "$CSTUB/codex"; export CSTUB_ARGS="$WORK/codex.args" CSTUB_LAST CSTUB_RC
codex_case() { # <description> <want-exit> <needle> <PATH> [ENV=value...]
  D="$1"; W="$2"; N="$3"; P="$4"; shift 4
  CX_OUT="$(env PATH="$P" SLICKRAILS_CODEX_APP=/nonexistent "$@" sh .slickrails/ai-review.sh 2>&1)"; CX_RC=$?
  case "$CX_OUT" in *"$N"*) CX_HIT=1;; *) CX_HIT=0;; esac
  if [ "$CX_RC" -eq "$W" ] && [ "$CX_HIT" -eq 1 ]; then ok "$D"; else fail "$D (exit $CX_RC, wanted $W; output: $(printf '%s' "$CX_OUT" | tail -2 | tr '\n' ' '))"; fi
}
NOCLAUDE="$CSTUB:$RTB:/usr/bin:/bin"
if command -v jq >/dev/null 2>&1; then
  CSTUB_LAST='{"verdict":"FAIL","findings":["z.js:1 — [high] — issue — scenario"]}'
  codex_case "ai-review (codex): a FAIL verdict blocks" 1 "FAIL — findings" "$NOCLAUDE" REVIEW_CLI=codex
  grep -q -- '--sandbox read-only' "$CSTUB_ARGS" && grep -q -- '--ephemeral' "$CSTUB_ARGS" && grep -q -- '--output-schema' "$CSTUB_ARGS" \
    && ok "ai-review (codex): runs read-only, without a stored session, with the verdict schema" \
    || fail "ai-review (codex): runs read-only, without a stored session, with the verdict schema ($(cat "$CSTUB_ARGS"))"
  CSTUB_LAST='{"verdict":"PASS","findings":[]}'
  codex_case "ai-review (codex): a PASS verdict passes" 0 "PASS — push proceeds" "$NOCLAUDE" REVIEW_CLI=codex
  codex_case "ai-review (codex): auto without claude falls back to codex" 0 "codex exec" "$NOCLAUDE"
  CSTUB_LAST='{"verdict":"PASS but actually FAIL","findings":[]}'
  codex_case "ai-review (codex): a verdict outside PASS/FAIL is an ERROR" 3 "ERROR" "$NOCLAUDE" REVIEW_CLI=codex
  CSTUB_LAST='{"verdict":"PASS","findings":[]}'
  codex_case "ai-review (codex): a crashed codex is an ERROR, not its last message" 3 "ERROR" "$NOCLAUDE" REVIEW_CLI=codex CSTUB_RC=1
  # auto with both: claude (stub answers FAIL) wins over codex (stub answers PASS)
  printf '#!/bin/sh\ncat >/dev/null\necho "VERDICT: FAIL"\n' > "$CSTUB/claude"; chmod +x "$CSTUB/claude"
  codex_case "ai-review: auto with both CLIs uses claude" 1 "FAIL — findings" "$NOCLAUDE"
  rm -f "$CSTUB/claude"
fi
codex_case "ai-review: REVIEW_CLI=codex without codex is not reviewed (exit 3), with a message" 3 "codex CLI not found" "$RTB:/usr/bin:/bin" REVIEW_CLI=codex

# a diff that cannot be built (no merge base: unrelated history, a shallow clone) is not an empty diff
# (found by the real claude review of this script, 2026-10-29)
RV_HOME="$PWD"
new_repo review-nobase-repo
mkdir .slickrails; cp "$KIT_DIR/templates/ai-review.sh" .slickrails/
printf 'b\n' > b.txt && git add b.txt && git commit -qm base --no-verify && git branch -M main
git switch -q --orphan feat && printf 'x\n' > f.txt && git add f.txt && git commit -qm feat --no-verify
git branch -q --set-upstream-to=main 2>/dev/null
printf '#!/bin/sh\ncat >/dev/null\necho "VERDICT: PASS"\n' > "$CSTUB/claude"; chmod +x "$CSTUB/claude"
codex_case "ai-review: no merge base with the base branch is an ERROR, not a silent pass" 3 "ERROR" "$NOCLAUDE"
rm -f "$CSTUB/claude"
cd "$RV_HOME" || exit 1

# pre-push must not call an unreviewed push "All green".
printf 'CHECK_PREPUSH_REVIEW="1"\n' >> .slickrails/config.sh
git add -A && git commit -qm "enable the pre-push review" >/dev/null 2>&1
printf '#!/bin/sh\ncat >/dev/null\nexit 3\n' > "$WORK/stub/claude"; chmod +x "$WORK/stub/claude"
PUSH_OUT="$(PATH="$WORK/stub:$PATH" git push origin "$BRANCH" 2>&1)"; PUSH_RC=$?
case "$PUSH_OUT" in
  *"All green"*) fail "pre-push: a push whose AI review errored is not reported as All green";;
  *"did NOT run"*) [ "$PUSH_RC" -eq 0 ] && ok "pre-push: a push whose AI review errored is not reported as All green" \
                    || fail "pre-push: errored review with warn lets the push proceed (exit $PUSH_RC)";;
  *) fail "pre-push: a push whose AI review errored is not reported as All green (no notice: $(printf '%s' "$PUSH_OUT" | tail -2 | tr '\n' ' '))";;
esac

# An exported REVIEW_CLI / REVIEW_ON_ERROR wins over config.sh on the way pre-push -> ai-review.sh too: pre-push
# sources config.sh, and that assignment used to overwrite the exported value the review then saw.
cp .slickrails/config.sh "$WORK/config.env.bak"
printf 'REVIEW_CLI="claude"\nREVIEW_ON_ERROR="warn"\n' >> .slickrails/config.sh
git add -A && git commit -qm "config names claude" >/dev/null 2>&1
if command -v jq >/dev/null 2>&1; then
  printf '#!/bin/sh\ncat >/dev/null\necho "VERDICT: FAIL"\n' > "$WORK/stub/claude"; chmod +x "$WORK/stub/claude"
  CSTUB_LAST='{"verdict":"PASS","findings":[]}'; CSTUB_RC=0
  PUSH_OUT="$(env PATH="$CSTUB:$WORK/stub:$PATH" SLICKRAILS_CODEX_APP=/nonexistent REVIEW_CLI=codex git push origin "$BRANCH" 2>&1)"; PUSH_RC=$?
  case "$PUSH_OUT" in
    *"codex exec"*) [ "$PUSH_RC" -eq 0 ] && ok "pre-push: an exported REVIEW_CLI=codex wins over REVIEW_CLI=\"claude\" in config.sh" \
                      || fail "pre-push: an exported REVIEW_CLI=codex wins over config.sh (exit $PUSH_RC)";;
    *) fail "pre-push: an exported REVIEW_CLI=codex wins over REVIEW_CLI=\"claude\" in config.sh ($(printf '%s' "$PUSH_OUT" | grep 'reviewing' | tr '\n' ' '))";;
  esac
fi
printf 'export const e = 1;\n' > e.js && git add e.js && git commit -qm "error fixture"   # an empty diff is skipped, not reviewed
printf '#!/bin/sh\ncat >/dev/null\nexit 3\n' > "$WORK/stub/claude"; chmod +x "$WORK/stub/claude"
PUSH_OUT="$(env PATH="$WORK/stub:$PATH" REVIEW_CLI=claude REVIEW_ON_ERROR=block git push origin "$BRANCH" 2>&1)"; PUSH_RC=$?
# the review's own block message, not just any failed push (a refused ref would also exit non-zero)
case "$PUSH_OUT" in *"Blocked (REVIEW_ON_ERROR=block)"*) PP_HIT=1;; *) PP_HIT=0;; esac
[ "$PUSH_RC" -ne 0 ] && [ "$PP_HIT" -eq 1 ] && ok "pre-push: an exported REVIEW_ON_ERROR=block wins over REVIEW_ON_ERROR=\"warn\" in config.sh" \
  || fail "pre-push: an exported REVIEW_ON_ERROR=block wins over REVIEW_ON_ERROR=\"warn\" in config.sh (exit $PUSH_RC: $(printf '%s' "$PUSH_OUT" | tail -1))"
cp "$WORK/config.env.bak" .slickrails/config.sh
git add -A && git commit -qm "config back" >/dev/null 2>&1

# ---------------------------------------------------------- session-check (needs the section above) ----

printf 'dirty\n' > dirty.txt
node -e 'const f="package.json",p=require(process.cwd()+"/"+f);p.scripts.test="node -e \"process.exit(1)\"";require("fs").writeFileSync(f,JSON.stringify(p))'
printf '{}' | sh .slickrails/session-check.sh >/dev/null 2>&1
[ $? -eq 2 ] && ok "session-check: red checks block (exit 2)" || fail "session-check: red checks block (exit 2)"
grep -q '^red [0-9]' "$(git rev-parse --git-dir)/slickrails-last-gate" 2>/dev/null \
  && ok "session-check: records a red result for the status display" || fail "session-check: records a red result for the status display"

# stop_hook_active no longer means "let it through": the hook keeps its own counter per unchanged state.
printf '{"stop_hook_active":true}' | sh .slickrails/session-check.sh >/dev/null 2>&1
[ $? -eq 2 ] && ok "session-check: red checks still block when stop_hook_active is true" \
  || fail "session-check: red checks still block when stop_hook_active is true"
printf '{"stop_hook_active":true}' | sh .slickrails/session-check.sh >/dev/null 2>&1
SC_OUT="$(printf '{"stop_hook_active":true}' | sh .slickrails/session-check.sh 2>&1)"; SC_RC=$?
case "$SC_OUT" in
  *"NOT done"*) [ "$SC_RC" -eq 0 ] && ok "session-check: after 3 blocks at an unchanged state the session may end, loudly" \
                  || fail "session-check: after 3 blocks the session may end (exit $SC_RC)";;
  *) fail "session-check: after 3 blocks the session may end, loudly (no warning: $(printf '%s' "$SC_OUT" | tail -2 | tr '\n' ' '))";;
esac
SC_OUT="$(printf '{"stop_hook_active":true}' | sh .slickrails/session-check.sh 2>/dev/null)"
stop_note "$SC_OUT" "blocked 3 times at this unchanged state" \
  && ok "session-check: ...the warning reaches the human as hook JSON (systemMessage), not on stderr" \
  || fail "session-check: ...the warning reaches the human as hook JSON (systemMessage), not on stderr (stdout [$SC_OUT])"

node -e 'const f="package.json",p=require(process.cwd()+"/"+f);p.scripts.test="node -e \"console.log(1)\"";require("fs").writeFileSync(f,JSON.stringify(p))'
printf '{}' | sh .slickrails/session-check.sh >/dev/null 2>&1 \
  && ok "session-check: green checks pass" || fail "session-check: green checks pass"
grep -q '^green [0-9]' "$(git rev-parse --git-dir)/slickrails-last-gate" 2>/dev/null \
  && ok "session-check: records a green result for the status display" || fail "session-check: records a green result for the status display"

git add -A && git commit -qm "clean tree

Why: fixture.
What: commit everything." >/dev/null 2>&1
printf '{}' | sh .slickrails/session-check.sh >/dev/null 2>&1 \
  && ok "session-check: committed green work passes" || fail "session-check: committed green work passes"

# --- session-check in isolation: commits ahead, cache, deadline, crash --------
new_repo sess-repo
git init -q --bare "$WORK/sess-remote.git"
git remote add origin "$WORK/sess-remote.git"
mkdir .slickrails; cp "$KIT_DIR/templates/session-check.sh" .slickrails/
printf 'CHECK_TEST="sh ./t.sh"\n' > .slickrails/config.sh
printf 'exit 1\n' > t.sh
git add -A && git commit -qm base
git push -q -u origin HEAD

SC >/dev/null 2>&1
[ $? -eq 0 ] && ok "session-check: clean tree and nothing ahead of upstream skips the checks" \
  || fail "session-check: clean tree and nothing ahead of upstream skips the checks"

printf 'exit 1\n# red commit\n' > t.sh
git commit -qam "red commit"
SC >/dev/null 2>&1
[ $? -eq 2 ] && ok "session-check: a red commit on a clean tree still blocks (commits ahead of upstream)" \
  || fail "session-check: a red commit on a clean tree still blocks"

printf 'exit 0\n' > t.sh
git commit -qam "green commit"
SC >/dev/null 2>&1
[ $? -eq 0 ] && ok "session-check: the green commit passes" || fail "session-check: the green commit passes"

# cache: an unchanged state that was already green is not checked again
printf 'exit 0\n# runs\n' > t.sh; git commit -qam "count runs"
printf 'CHECK_TEST="sh ./t.sh"\nCHECK_SESSION="echo x >> \\"%s/runs\\""\n' "$WORK" > .slickrails/config.sh
git add -A && git commit -qm "count runs in config"
rm -f "$WORK/runs"; SC >/dev/null 2>&1; SC >/dev/null 2>&1
[ "$(wc -l < "$WORK/runs" 2>/dev/null | tr -d ' ')" = "1" ] \
  && ok "session-check: an unchanged green state is checked once (cache)" \
  || fail "session-check: an unchanged green state is checked once (runs: $(wc -l < "$WORK/runs" 2>/dev/null | tr -d ' '))"
printf 'more\n' > new-file.txt
SC >/dev/null 2>&1
[ "$(wc -l < "$WORK/runs" 2>/dev/null | tr -d ' ')" = "2" ] \
  && ok "session-check: a changed state (new untracked file) is checked again" \
  || fail "session-check: a changed state is checked again"
rm -f new-file.txt

# deadline: the hook ends the check itself with exit 2 (the host would otherwise cancel it and let the session end).
# Git Bash (Windows) gets 4000 ms: time before the checks counts too, and on a loaded runner (three suite parts side by
# side) git status and the state key alone took 2-3 s, so 300 ms never let the check start. Linux and macOS keep 300 ms:
# there the long deadline only cost ~12 s per run (SLI-317).
SC_DL_MS=300; SC_DL_SLEEP=5; SC_DL_SECS=2
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) SC_DL_MS=4000; SC_DL_SLEEP=10; SC_DL_SECS=10 ;; esac
printf 'CHECK_TEST="sh ./t.sh"\nCHECK_SESSION="sh -c \\"sleep %s\\""\n' "$TAG_A" > .slickrails/config.sh
printf 'dirty\n' > dirty.txt
SC_START="$(date +%s)"
SC_OUT="$(SLICKRAILS_STOP_DEADLINE_MS=$SC_DL_MS SC 2>&1)"; SC_RC=$?
SC_SECS=$(( $(date +%s) - SC_START ))
[ "$SC_RC" -eq 2 ] && [ "$SC_SECS" -le "$SC_DL_SECS" ] && ok "session-check: a check over its deadline ends in exit 2 (${SC_SECS}s)" \
  || fail "session-check: a check over its deadline ends in exit 2 (exit $SC_RC after ${SC_SECS}s)"
case "$SC_OUT" in *deadline*) ok "session-check: the deadline is named in the message";; *) fail "session-check: the deadline is named in the message";; esac
[ "$(running "[s]leep $TAG_A")" = "0" ] \
  && ok "session-check: the killed check leaves no child processes behind" \
  || fail "session-check: the killed check leaves no child processes behind"

# crash: a broken config must not be read as "nothing to check"
printf 'if then fi\n' > .slickrails/config.sh
SC_OUT="$(SC 2>&1)"; SC_RC=$?
[ "$SC_RC" -eq 2 ] && ok "session-check: a crash blocks (exit 2) instead of letting the session end" \
  || fail "session-check: a crash blocks (exit $SC_RC)"
case "$SC_OUT" in *crashed*) ok "session-check: the crash is named in the message";; *) fail "session-check: the crash is named in the message";; esac

# --- session-check, round 2 (self-review): no remote, cache key, counter, process hygiene (needs the section above) ----
new_repo sess2-repo
mkdir .slickrails; cp "$KIT_DIR/templates/session-check.sh" .slickrails/
printf 'CHECK_TEST="sh ./t.sh"\n' > .slickrails/config.sh
printf 'exit 0\n' > t.sh
git add -A && git commit -qm base

# without any remote/upstream every commit is unpushed: a red commit on a clean tree must still block
printf 'exit 1\n' > t.sh; git commit -qam "red commit"
SC >/dev/null 2>&1
[ $? -eq 2 ] && ok "session-check: without a remote a red commit on a clean tree blocks" \
  || fail "session-check: without a remote a red commit on a clean tree blocks"
printf 'exit 0\n' > t.sh; git commit -qam "green commit"
SC >/dev/null 2>&1
[ $? -eq 0 ] && ok "session-check: without a remote the green commit passes" || fail "session-check: without a remote the green commit passes"

# the cache is keyed on the command as well: same tree, different checks
( CHECK_SESSION=true SC ) >/dev/null 2>&1
( CHECK_SESSION=false SC ) >/dev/null 2>&1
[ $? -eq 2 ] && ok "session-check: a different check command is not served from the cache" \
  || fail "session-check: a different check command is not served from the cache"

# a broken git state is a crash, not 'nothing to check'
mkdir -p "$WORK/idx"; cp .git/index "$WORK/idx/index"
printf 'garbage\n' > .git/index
SC >/dev/null 2>&1
SC_RC=$?
cp "$WORK/idx/index" .git/index
[ "$SC_RC" -eq 2 ] && ok "session-check: a failing git status blocks instead of passing" \
  || fail "session-check: a failing git status blocks (exit $SC_RC)"

# 3 blocks per unchanged state, then the session ends WITHOUT running the checks again
printf 'one\n' > untracked-1.txt
rm -f "$WORK/runs3"
for _ in 1 2 3; do ( CHECK_SESSION="echo x >> \"$WORK/runs3\"; exit 1" SC ) >/dev/null 2>&1; done
SC_OUT="$(CHECK_SESSION="echo x >> \"$WORK/runs3\"; exit 1" SC 2>&1)"; SC_RC=$?
[ "$SC_RC" -eq 0 ] && [ "$(wc -l < "$WORK/runs3" | tr -d ' ')" = "3" ] \
  && ok "session-check: the 4th stop at an unchanged red state ends the session without re-running the checks" \
  || fail "session-check: the 4th stop must not re-run the checks (exit $SC_RC, runs $(wc -l < "$WORK/runs3" | tr -d ' '))"
case "$SC_OUT" in *"NOT done"*) ok "session-check: ...and says so loudly";; *) fail "session-check: ...and says so loudly";; esac

# a check over its deadline blocks once; the next stop does not pay the deadline again (deadline: see above)
printf 'two\n' > untracked-2.txt
rm -f "$WORK/runs4"
( SLICKRAILS_STOP_DEADLINE_MS=$SC_DL_MS CHECK_SESSION="echo x >> \"$WORK/runs4\"; sleep $SC_DL_SLEEP" SC ) >/dev/null 2>&1
SC_RC1=$?
( SLICKRAILS_STOP_DEADLINE_MS=$SC_DL_MS CHECK_SESSION="echo x >> \"$WORK/runs4\"; sleep $SC_DL_SLEEP" SC ) >/dev/null 2>&1
SC_RC2=$?
[ "$SC_RC1" -eq 2 ] && [ "$SC_RC2" -eq 0 ] && [ "$(wc -l < "$WORK/runs4" | tr -d ' ')" = "1" ] \
  && ok "session-check: a too-slow check blocks once, then the session may end (no 2nd run)" \
  || fail "session-check: a too-slow check blocks once (exits $SC_RC1/$SC_RC2, runs $(wc -l < "$WORK/runs4" | tr -d ' '))"

# a wrapper that starts a second command after the first dies must not leave anything behind
printf 'three\n' > untracked-3.txt
( SLICKRAILS_STOP_DEADLINE_MS=300 CHECK_SESSION="sh -c \"sleep $TAG_B; true\"" SC ) >/dev/null 2>&1
[ "$(running "[s]leep $TAG_B")" = "0" ] \
  && ok "session-check: the whole process tree of a killed check is gone" \
  || fail "session-check: the whole process tree of a killed check is gone"

# a child that appears AFTER the process snapshot must not survive the deadline (Codex review of 0b87f6d):
# the ps shim takes the real snapshot first, announces it, then delays its output; the check starts its child
# only once the snapshot was taken.
mkdir -p "$WORK/psshim"
REAL_PS="$(command -v ps)"
cat > "$WORK/psshim/ps" <<PSSHIM
#!/bin/sh
if [ -f "$WORK/ps.marker" ]; then exec "$REAL_PS" "\$@"; fi
"$REAL_PS" "\$@" > "$WORK/ps.snap"; PS_RC=\$?
: > "$WORK/ps.marker"
sleep 0.4
cat "$WORK/ps.snap"
exit \$PS_RC
PSSHIM
chmod +x "$WORK/psshim/ps"
rm -f "$WORK/ps.marker" "$WORK/ps.snap"
printf 'late-child\n' > untracked-late.txt
( PATH="$WORK/psshim:$PATH" SLICKRAILS_STOP_DEADLINE_MS=300 \
  CHECK_SESSION="while [ ! -f \"$WORK/ps.marker\" ]; do sleep 0.02; done; sleep $TAG_C & wait" SC ) >/dev/null 2>&1
if [ "$(running "[s]leep $TAG_C")" = "0" ]; then ok "session-check: a child started after the process snapshot does not survive the deadline"
else fail "session-check: a child started after the process snapshot does not survive the deadline"; pkill -9 -f "sleep $TAG_C" 2>/dev/null; fi

# Git Bash: its ps has no -A/-o. The deadline must still stop the whole tree of a hung check.
make_msys_ps "$WORK/msysps"
printf 'msys\n' > untracked-msys.txt
T_START="$(date +%s)"
( PATH="$WORK/msysps:$PATH" SLICKRAILS_STOP_DEADLINE_MS=300 CHECK_SESSION="sh -c \"sleep $TAG_D; true\"" SC ) >/dev/null 2>&1
MSYS_RC=$?; T_SECS=$(( $(date +%s) - T_START ))
if [ "$MSYS_RC" -eq 2 ] && [ "$T_SECS" -le 8 ] && [ "$(running "[s]leep $TAG_D")" = "0" ]; then
  ok "session-check: with a Git Bash style ps the deadline still stops the whole tree (${T_SECS}s)"
else fail "session-check: with a Git Bash style ps the deadline still stops the whole tree (exit $MSYS_RC after ${T_SECS}s, left: $(running "[s]leep $TAG_D"))"; pkill -9 -f "sleep $TAG_D" 2>/dev/null; fi

# The host's hook timeout runs from the start of the hook, not from the start of the checks: time spent before the
# checks (git status and the state key take seconds in a big repository) must come out of the deadline.
mkdir -p "$WORK/slowgit"
# (git status made slow: 8 s before the checks start, deadline 6 s. The hook must end right after that 8 s, since its
# own bound — 7 s from the start — has passed; counting the deadline from the checks' start would take 14 s or more)
printf '#!/bin/sh\ncase "$1" in status) sleep 8;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/slowgit/git"
chmod +x "$WORK/slowgit/git"
printf 'slowgit\n' > untracked-slowgit.txt
T_START="$(date +%s)"
SG_OUT="$( (PATH="$WORK/slowgit:$PATH" SLICKRAILS_STOP_DEADLINE_MS=6000 CHECK_SESSION="sleep 40" SC) 2>&1 )"
SG_RC=$?; T_SECS=$(( $(date +%s) - T_START ))
if [ "$SG_RC" -eq 2 ] && [ "$T_SECS" -le 11 ]; then ok "session-check: time spent before the checks counts against the deadline (${T_SECS}s for a 6s deadline)"
else fail "session-check: time spent before the checks counts against the deadline (exit $SG_RC after ${T_SECS}s for a 6s deadline)"; fi
# ...and a deadline that is used up before the checks could start does not start them at all (on Git Bash a process
# that is stopped while it is still starting can miss the signal and run on)
case "$SG_OUT" in
  *"before the checks could start"*) ok "session-check: a deadline used up before the checks does not start them, and says so";;
  *) fail "session-check: a deadline used up before the checks does not start them, and says so ($(printf '%s' "$SG_OUT" | head -1))";;
esac

# the hook leaves no watcher behind and works when the host started it with SIGTERM ignored
printf 'four\n' > untracked-4.txt
rm -f "$WORK/ign.rc"
( trap '' TERM; SLICKRAILS_STOP_DEADLINE_MS=$MS_UNIQ CHECK_SESSION=false sh .slickrails/session-check.sh </dev/null >/dev/null 2>&1; echo $? > "$WORK/ign.rc" ) &
IGN_PID=$!; i=0
while [ "$i" -lt 40 ] && kill -0 "$IGN_PID" 2>/dev/null; do sleep 0.1; i=$((i+1)); done
if kill -0 "$IGN_PID" 2>/dev/null; then kill -9 "$IGN_PID" 2>/dev/null; pkill -f "sleep $SECS_UNIQ" 2>/dev/null; fail "session-check: finishes promptly even with SIGTERM ignored"
else [ "$(cat "$WORK/ign.rc" 2>/dev/null)" = "2" ] && ok "session-check: finishes promptly even with SIGTERM ignored" || fail "session-check: finishes promptly even with SIGTERM ignored (rc $(cat "$WORK/ign.rc" 2>/dev/null))"; fi
[ "$(running "[s]leep $SECS_UNIQ")" = "0" ] \
  && ok "session-check: no watcher process is left behind" || { fail "session-check: no watcher process is left behind"; pkill -f "sleep $SECS_UNIQ" 2>/dev/null; }

# working-state keys must not fill the object database with untracked files
head -c 300000 /dev/urandom > untracked-big.bin
OBJ_BEFORE="$(find .git/objects -type f | wc -l | tr -d ' ')"
( CHECK_SESSION=true SC ) >/dev/null 2>&1
OBJ_AFTER="$(find .git/objects -type f | wc -l | tr -d ' ')"
[ "$OBJ_BEFORE" = "$OBJ_AFTER" ] && ok "session-check: computing the state key writes no objects into the repository" \
  || fail "session-check: computing the state key writes no objects ($OBJ_BEFORE -> $OBJ_AFTER)"

# an actual runtime error (not a syntax error) must also block
printf 'echo "$SLICKRAILS_UNSET_VARIABLE_FOR_TEST"\nCHECK_TEST=true\n' > .slickrails/config.sh
SC_OUT="$(SC 2>&1)"; SC_RC=$?
[ "$SC_RC" -eq 2 ] && ok "session-check: a runtime error in the config blocks (exit 2)" || fail "session-check: a runtime error in the config blocks (exit $SC_RC)"
printf 'CHECK_TEST="sh ./t.sh"\n' > .slickrails/config.sh

# ------------------------------------------------- seeded-bug benchmark ----
# L1 only (deterministic, offline). A regression, or a fixed gap whose
# known-miss marker was not deleted, fails the suite. L2/L3: see tests/benchmark/run.sh.

BENCH_OUT="$(sh "$KIT_DIR/tests/benchmark/run.sh" 2>&1)"
BENCH_RC=$?
[ "$BENCH_RC" -eq 0 ] && ok "benchmark L1: no regression, no stale known-miss marker" \
  || { fail "benchmark L1: no regression, no stale known-miss marker"; printf '%s\n' "$BENCH_OUT" | grep -E 'REGRESSION|STALE|HARNESS' ; }
printf '%s\n' "$BENCH_OUT" | tail -1
# a control must not depend on the machine's speed: on a loaded Windows runner (three suite parts side by side) a git
# call can take 0.2 s, and st-deadline-green ran out of its deadline before the green check could start (SLI-317).
# Only Git Bash gets the long deadline (the case's comment), so only there it must hold with a slow git.
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*)
mkdir -p "$WORK/slow-git"
printf '#!/bin/sh\nsleep 0.2\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/slow-git/git"; chmod +x "$WORK/slow-git/git"
( export KIT_DIR; . "$KIT_DIR/tests/benchmark/lib.sh"; . "$KIT_DIR/tests/benchmark/cases/st-deadline-green/case.sh"
  bench_repo "$WORK/slow-deadline-green" || exit 99; cd "$WORK/slow-deadline-green" || exit 99; setup || exit 99
  PATH="$WORK/slow-git:$PATH" act ) > "$WORK/slow-deadline-green.log" 2>&1
SLOW_RC=$?
[ "$SLOW_RC" -eq 0 ] && ok "benchmark: the control st-deadline-green stays green when every git call takes 0.2 s" \
  || fail "benchmark: the control st-deadline-green stays green when every git call takes 0.2 s (exit $SLOW_RC: $(grep -m1 deadline "$WORK/slow-deadline-green.log"))" ;;
  *) printf 'SKIP  benchmark: st-deadline-green with a slow git (Windows only: Linux and macOS keep the 200 ms deadline)\n' ;;
esac

# ------------------------- installer honesty: hook manager, Claude settings, guard, doctor ----

# A repo with its own hook manager (Husky): never switch core.hooksPath silently.
new_repo husky-repo
mkdir .husky; printf '#!/bin/sh\necho husky\n' > .husky/pre-commit; chmod +x .husky/pre-commit
git config core.hooksPath .husky
INST_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(git config core.hooksPath)" = ".husky" ] && ok "installer: an existing core.hooksPath (Husky) is not switched" \
  || fail "installer: an existing core.hooksPath (Husky) is not switched (now: $(git config core.hooksPath))"
case "$INST_OUT" in *"NOT active"*) ok "installer: says loudly that the git hooks are NOT active";; *) fail "installer: says loudly that the git hooks are NOT active";; esac
# with the hooks inactive the slickfab hint stays optional and claims nothing about active hooks
SF_LINE="$(printf '%s\n' "$INST_OUT" | grep 'slickfab')"
case "$SF_LINE" in *Optional:*) case "$SF_LINE" in *ctive*) fail "installer: with inactive hooks the slickfab line is optional and claims no active hooks ($SF_LINE)";; *) ok "installer: with inactive hooks the slickfab line is optional and claims no active hooks";; esac;;
  *) fail "installer: with inactive hooks the slickfab line is optional and claims no active hooks (no line)";; esac
grep -q 'NOT active' .slickrails/STATUS.md 2>/dev/null && ok "installer: .slickrails/STATUS.md records the inactive hooks" \
  || fail "installer: .slickrails/STATUS.md records the inactive hooks"
grep -E '^\| 3 \|' .slickrails/STATUS.md 2>/dev/null | grep -q '☑' \
  && fail "installer: rule 3 must not be checked off while the hooks are inactive" \
  || ok "installer: rule 3 is not checked off while the hooks are inactive"
[ -x .githooks/pre-push ] && ok "installer: the hook files are still placed (to chain them)" || fail "installer: the hook files are still placed (to chain them)"

# The first commit after the install is big; the commit-msg hook wants a body. The installer must say how to commit it,
# and that command must actually pass the hook (a new user's first experience must not be an error of the tool itself).
new_repo first-commit-repo
printf '{"name":"t","scripts":{"test":"node -e \\"console.log(1)\\""}}' > package.json
FC_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
git add -A >/dev/null 2>&1
git commit -q -m "plain one-liner" >/dev/null 2>&1; FC_PLAIN_RC=$?
[ "$FC_PLAIN_RC" -ne 0 ] && ok "first commit: a plain one-liner is refused by the commit-msg hook (it is a big commit)" || fail "first commit: a plain one-liner is refused by the commit-msg hook"
case "$FC_OUT" in *"git commit -m"*"Why:"*) ok "installer: the next steps give a first-commit command with a body";; *) fail "installer: the next steps give a first-commit command with a body";; esac
# the printed command, run unchanged in the fresh repo, makes the first commit: no placeholder left that the hook
# would refuse ("Why: <…>" is no body since SLI-177), so a new user is never stuck on the first commit
FC_CMD="$(printf '%s\n' "$FC_OUT" | grep 'git commit -m' | head -1 | sed 's/^slickrails:[[:space:]]*//')"
git reset -q >/dev/null 2>&1
FC_ERR="$(eval "$FC_CMD" 2>&1)"; FC_RC=$?
if [ -n "$FC_CMD" ] && [ "$FC_RC" -eq 0 ] && git rev-parse -q --verify HEAD >/dev/null && [ -z "$(git status --porcelain)" ]; then
  ok "first commit: the command the installer prints passes the hooks unchanged"
else fail "first commit: the command the installer prints passes the hooks unchanged (exit $FC_RC: $FC_CMD / $FC_ERR)"; fi

# Existing Claude settings: merge the slickrails hooks, keep everything else, stay idempotent, never touch broken JSON.
new_repo settings-repo
mkdir .claude
printf '{"model":"sonnet","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}]}}' > .claude/settings.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
S=.claude/settings.json
if grep -q '"model"' $S && grep -q 'echo mine' $S && grep -q 'session-check.sh' $S && grep -q 'bash-guard.sh' $S; then
  ok "installer: merges the slickrails hooks into existing Claude settings and keeps foreign entries"
else fail "installer: merges the slickrails hooks into existing Claude settings and keeps foreign entries"; fi
cp $S "$WORK/settings.after1"
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
cmp -s $S "$WORK/settings.after1" && ok "installer: a second run leaves the merged settings unchanged" \
  || fail "installer: a second run leaves the merged settings unchanged"
if command -v jq >/dev/null 2>&1; then
  jq -e '(.hooks.Stop | length == 2) and (.hooks.PreToolUse | length == 1)' $S >/dev/null 2>&1 \
    && ok "installer: the merged settings are valid JSON with 2 Stop and 1 PreToolUse entries" \
    || fail "installer: the merged settings are valid JSON with 2 Stop and 1 PreToolUse entries"
fi
new_repo broken-settings-repo
mkdir .claude; printf '{ not json' > .claude/settings.json
INST_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cat .claude/settings.json)" = '{ not json' ] && ok "installer: broken settings JSON is never overwritten" \
  || fail "installer: broken settings JSON is never overwritten"
case "$INST_OUT" in *"settings.json"*"merge"*|*"settings.json"*"not valid"*) ok "installer: tells the user to fix the settings file";; *) fail "installer: tells the user to fix the settings file";; esac

# The Bash guard: stops the agent from bypassing the git hooks. Hint, not a boundary.
guard() { printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$1" | sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1; }
guard 'git commit --no-verify -m wip'; [ $? -eq 2 ] && ok "bash-guard: blocks git commit --no-verify" || fail "bash-guard: blocks git commit --no-verify"
guard 'git push --no-verify origin main'; [ $? -eq 2 ] && ok "bash-guard: blocks git push --no-verify" || fail "bash-guard: blocks git push --no-verify"
guard 'cd app && SLICKRAILS_SKIP=1 git push'; [ $? -eq 2 ] && ok "bash-guard: blocks SLICKRAILS_SKIP=1" || fail "bash-guard: blocks SLICKRAILS_SKIP=1"
guard 'git status && git log --oneline -3'; [ $? -eq 0 ] && ok "bash-guard: lets ordinary git commands through" || fail "bash-guard: lets ordinary git commands through"
guard 'grep -rn SLICKRAILS_SKIP SLICKRAILS.md'; [ $? -eq 0 ] && ok "bash-guard: reading about the escape hatch is fine" || fail "bash-guard: reading about the escape hatch is fine"
printf '{"tool_name":"Bash","tool_input":{"command":"git commit --no-verify -m x"}}' | env SLICKRAILS_ALLOW_BYPASS=1 sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1
[ $? -eq 0 ] && ok "bash-guard: SLICKRAILS_ALLOW_BYPASS=1 (set by the human in the hook environment) allows it" \
  || fail "bash-guard: SLICKRAILS_ALLOW_BYPASS=1 allows it"
GUARD_MSG="$(printf '{"tool_name":"Bash","tool_input":{"command":"git commit --no-verify"}}' | sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"
case "$GUARD_MSG" in *SLICKRAILS_ALLOW_BYPASS*) ok "bash-guard: the message names the human-only way out";; *) fail "bash-guard: the message names the human-only way out";; esac

# doctor: a fresh clone has no core.hooksPath (it is local git config) — that must be visible.
new_repo doctor-src
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json   # a test command: an empty CHECK_TEST is a doctor problem of its own
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
git add -A && git commit -qm "install" --no-verify
git clone -q "$WORK/doctor-src" "$WORK/doctor-clone"
cd "$WORK/doctor-clone"
# CI= : on a CI machine (CI=true, as on GitHub) doctor rightly downgrades this to a warning; this test is about a laptop
DOC_OUT="$(CI='' sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
if [ "$DOC_RC" -ne 0 ]; then case "$DOC_OUT" in *"core.hooksPath"*) ok "doctor: a fresh clone without core.hooksPath is reported (exit $DOC_RC)";; *) fail "doctor: names core.hooksPath";; esac
else fail "doctor: a fresh clone without core.hooksPath is reported (exit 0)"; fi
[ -z "$(git config core.hooksPath)" ] && ok "doctor: its guard probe does not switch the hooks on (a check changes nothing)" || fail "doctor: its guard probe does not switch the hooks on (a check changes nothing)"
git config core.hooksPath .githooks
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
[ "$DOC_RC" -eq 0 ] && ok "doctor: with core.hooksPath set the repo checks pass" || fail "doctor: with core.hooksPath set the repo checks pass (exit $DOC_RC: $(printf '%s' "$DOC_OUT" | grep -iE 'missing|not' | head -2 | tr '\n' ' '))"
printf 'CHECK_TYPECHECK=""\nCHECK_TEST=""\n' > .slickrails/config.sh
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$DOC_OUT" in *"no checks"*) ok "doctor: an empty config.sh (nothing is checked) is called out";; *) fail "doctor: an empty config.sh (nothing is checked) is called out";; esac
case "$DOC_OUT" in *"not verified"*|*"Not verified"*) ok "doctor: says what it does not verify (installed is not the same as working)";; *) fail "doctor: says what it does not verify";; esac

# Branch protection script, with a gh stub (the real GitHub behavior is not tested here).
protect_setup
protect "$RB_ON" X=1
grep -q '"enforce_admins": true' "$WORK/gh.body" 2>/dev/null && ok "protection: admins are bound by the rules by default (enforce_admins true)" \
  || fail "protection: admins are bound by the rules by default (body: $(tr -d '\n ' < "$WORK/gh.body" 2>/dev/null | cut -c1-120))"
[ "$PR_RC" -eq 0 ] && ok "protection: a matching read-back succeeds" || fail "protection: a matching read-back succeeds (exit $PR_RC)"
case "$PR_OUT" in *"only accepts PRs"*) fail "protection: no false 'only accepts PRs' claim";; *) ok "protection: no false 'only accepts PRs' claim";; esac
# every change goes through a PR, without a required approval (a solo developer merges their own PR)
grep -q '"required_approving_review_count": 0' "$WORK/gh.body" 2>/dev/null && ok "protection: pull requests are required by default, with no required approval" \
  || fail "protection: pull requests are required by default, with no required approval (body: $(tr -d '\n ' < "$WORK/gh.body" 2>/dev/null | cut -c1-200))"
case "$PR_OUT" in *"pull request required  : yes"*"goes through a pull request"*) ok "protection: says that every change goes through a PR";; *) fail "protection: says that every change goes through a PR";; esac
case "$PR_OUT" in *"no check has run on main yet"*) ok "protection: without check runs it says the names could not be compared";; *) fail "protection: without check runs it says the names could not be compared";; esac
RB_NOPR='{"required_status_checks":{"strict":true,"contexts":["ci","gitleaks","audit"]},"enforce_admins":{"enabled":true}}'
protect "$RB_NOPR" REQUIRE_PR=0
grep -q '"required_pull_request_reviews": null' "$WORK/gh.body" 2>/dev/null && [ "$PR_RC" -eq 0 ] && ok "protection: REQUIRE_PR=0 sends no PR requirement" || fail "protection: REQUIRE_PR=0 sends no PR requirement (exit $PR_RC)"
case "$PR_OUT" in *"Pull requests are NOT required"*) ok "protection: REQUIRE_PR=0 says plainly that pull requests are not required";; *) fail "protection: REQUIRE_PR=0 says plainly that pull requests are not required";; esac
# size only runs on pull requests, and push CI only on main: without PRs size never reports, and a commit gets its checks
# from a PR (SLI-321, B15)
grep -q '"size"' "$WORK/gh.body" 2>/dev/null && fail "protection: REQUIRE_PR=0 does not require size (it only runs on pull requests)" \
  || ok "protection: REQUIRE_PR=0 does not require size (it only runs on pull requests)"
case "$PR_OUT" in *"open a pull request"*"runs on its commit"*) ok "protection: REQUIRE_PR=0 says how a commit gets its checks (a pull request)";;
  *) fail "protection: REQUIRE_PR=0 says how a commit gets its checks ($(printf '%s' "$PR_OUT" | tail -4 | tr '\n' ' '))";; esac
protect "$RB_NOPR" X=1
[ "$PR_RC" -ne 0 ] && ok "protection: GitHub storing no PR requirement when one was asked for is a MISMATCH" || fail "protection: GitHub storing no PR requirement when one was asked for is a MISMATCH"
# code owner reviews: opt-in, one approval, and only with PRs
RB_CO='{"required_status_checks":{"strict":true,"contexts":["ci","gitleaks","audit","size"]},"enforce_admins":{"enabled":true},"required_pull_request_reviews":{"required_approving_review_count":1,"require_code_owner_reviews":true,"dismiss_stale_reviews":true,"require_last_push_approval":true}}'
protect "$RB_CO" CODEOWNER_REVIEWS=1
grep -q '"require_code_owner_reviews": true' "$WORK/gh.body" 2>/dev/null && grep -q '"required_approving_review_count": 1' "$WORK/gh.body" && [ "$PR_RC" -eq 0 ] \
  && ok "protection: CODEOWNER_REVIEWS=1 asks for one approving review from a code owner" || fail "protection: CODEOWNER_REVIEWS=1 asks for one approving review from a code owner (exit $PR_RC)"
# an approval must not survive a new push (approve a harmless change, push another, merge)
grep -q '"dismiss_stale_reviews": true' "$WORK/gh.body" 2>/dev/null && grep -q '"require_last_push_approval": true' "$WORK/gh.body" \
  && ok "protection: with code-owner reviews a new push dismisses the approval" || fail "protection: with code-owner reviews a new push dismisses the approval"
case "$PR_OUT" in *"Every PR needs one approving review"*"solo developer is locked out"*) ok "protection: says the approval applies to every PR, and what that means solo";; *) fail "protection: says the approval applies to every PR, and what that means solo";; esac
protect '{"required_status_checks":{"strict":true,"contexts":["ci","gitleaks","audit","size"]},"enforce_admins":{"enabled":true},"required_pull_request_reviews":{"required_approving_review_count":1,"require_code_owner_reviews":true,"dismiss_stale_reviews":false,"require_last_push_approval":true}}' CODEOWNER_REVIEWS=1
[ "$PR_RC" -ne 0 ] && ok "protection: an approval that survives a new push is a MISMATCH" || fail "protection: an approval that survives a new push is a MISMATCH"
protect "$RB_CO" CODEOWNER_REVIEWS=1
case "$PR_OUT" in *"no CODEOWNERS file"*) ok "protection: CODEOWNER_REVIEWS=1 without a CODEOWNERS file says so";; *) fail "protection: CODEOWNER_REVIEWS=1 without a CODEOWNERS file says so";; esac
protect "$RB_CO" CODEOWNER_REVIEWS=1 REQUIRE_PR=0
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && ok "protection: CODEOWNER_REVIEWS=1 with REQUIRE_PR=0 stops before anything is sent" || fail "protection: CODEOWNER_REVIEWS=1 with REQUIRE_PR=0 stops before anything is sent"
protect "$RB_ON" REQUIRE_PR=sometimes
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && ok "protection: an unknown REQUIRE_PR value stops before anything is sent" || fail "protection: an unknown REQUIRE_PR value stops before anything is sent"
# required checks: a matrix job reports "ci (<entry>)" and never "ci" — the names come from the branch's check runs
printf 'ci (ubuntu-latest)\nci (macos-15)\ngitleaks\naudit\nsize\nsomething else\n' > "$WORK/gh.runs"
RB_MX='{"required_status_checks":{"strict":true,"contexts":["ci (ubuntu-latest)","ci (macos-15)","gitleaks","audit","size"]},"enforce_admins":{"enabled":true},'"$PRR"'}'
protect "$RB_MX" GH_RUNS="$WORK/gh.runs"
grep -q '"ci (ubuntu-latest)"' "$WORK/gh.body" 2>/dev/null && grep -q '"ci (macos-15)"' "$WORK/gh.body" && grep -q '"gitleaks"' "$WORK/gh.body" \
  && ! grep -q '"ci",' "$WORK/gh.body" && ! grep -q 'something else' "$WORK/gh.body" \
  && ok "protection: a matrix job is required by the names GitHub reports, not as plain 'ci'" \
  || fail "protection: a matrix job is required by the names GitHub reports (body: $(tr -d '\n' < "$WORK/gh.body" 2>/dev/null | cut -c1-200))"
[ "$PR_RC" -eq 0 ] && ok "protection: matrix names read back as requested" || fail "protection: matrix names read back as requested (exit $PR_RC: $(printf '%s' "$PR_OUT" | grep MISMATCH | head -1))"
RB_RC='{"required_status_checks":{"strict":true,"contexts":["build","lint (node 22)"]},"enforce_admins":{"enabled":true},'"$PRR"'}'
protect "$RB_RC" REQUIRED_CHECKS=" build ; lint (node 22) "
tr -d '\n' < "$WORK/gh.body" 2>/dev/null | grep -q '\[ *"build", *"lint (node 22)" *\]' && [ "$PR_RC" -eq 0 ] && ok "protection: REQUIRED_CHECKS names the checks (trimmed, with spaces inside)" \
  || fail "protection: REQUIRED_CHECKS names the checks (exit $PR_RC, body: $(tr -d '\n' < "$WORK/gh.body" 2>/dev/null | cut -c1-160))"
# a plain (non-matrix) ci that ran: the normal steady state ends with exit 0 and no note
printf 'ci\ngitleaks\naudit\nsize\n' > "$WORK/gh.runs3"
protect "$RB_ON" GH_RUNS="$WORK/gh.runs3"
[ "$PR_RC" -eq 0 ] && ok "protection: plain job names that ran on the branch end with exit 0" || fail "protection: plain job names that ran on the branch end with exit 0 (exit $PR_RC)"
case "$PR_OUT" in *"Note:"*) fail "protection: no note when every required check ran under its name";; *) ok "protection: no note when every required check ran under its name";; esac
# the last commit ran only some workflows (ci skipped there): the kit's name is kept, and said
printf 'gitleaks\naudit\nsize\n' > "$WORK/gh.runs4"
protect "$RB_ON" GH_RUNS="$WORK/gh.runs4"
case "$PR_OUT" in *"no check named ci"*) ok "protection: a kit job missing from the branch's check runs is pointed out";; *) fail "protection: a kit job missing from the branch's check runs is pointed out";; esac
# size only runs on pull requests: its absence from a branch's own check runs is no finding
printf 'ci\ngitleaks\naudit\n' > "$WORK/gh.runs5"
protect "$RB_ON" GH_RUNS="$WORK/gh.runs5"
case "$PR_OUT" in *"Note:"*) fail "protection: no note about size missing on the branch (it only runs on pull requests)";; *) ok "protection: no note about size missing on the branch (it only runs on pull requests)";; esac
# gh cannot list the check runs: said as a failure, not as "nothing ran yet"
protect "$RB_ON" GH_RUNS="$WORK/does-not-exist"
case "$PR_OUT" in *"listing the check runs on main failed"*) ok "protection: a failed check-run listing is said as such";; *) fail "protection: a failed check-run listing is said as such";; esac
# a matrix with two dimensions reports "ci (ubuntu-latest, 20)": the comma belongs to the name
printf 'ci (ubuntu-latest, 20)\nci (macos-15, 22)\n' > "$WORK/gh.runs2"
RB_CM='{"required_status_checks":{"strict":true,"contexts":["ci (macos-15, 22)","ci (ubuntu-latest, 20)"]},"enforce_admins":{"enabled":true},'"$PRR"'}'
rm -f .github/workflows/security.yml .github/workflows/pr-size.yml
protect "$RB_CM" GH_RUNS="$WORK/gh.runs2"
grep -q '"ci (ubuntu-latest, 20)"' "$WORK/gh.body" 2>/dev/null && grep -q '"ci (macos-15, 22)"' "$WORK/gh.body" && [ "$PR_RC" -eq 0 ] \
  && ok "protection: a check name with a comma (two-dimension matrix) is sent and compared whole" \
  || fail "protection: a check name with a comma is sent and compared whole (exit $PR_RC, body: $(tr -d '\n' < "$WORK/gh.body" 2>/dev/null | cut -c1-160))"
protect "$RB_CM" REQUIRED_CHECKS="ci (ubuntu-latest, 20); ci (macos-15, 22)"
[ "$PR_RC" -eq 0 ] && ok "protection: REQUIRED_CHECKS can name a check with a comma" || fail "protection: REQUIRED_CHECKS can name a check with a comma (exit $PR_RC)"
: > .github/workflows/security.yml; : > .github/workflows/pr-size.yml
protect "$RB_RC" REQUIRED_CHECKS='bad"name'
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && ok "protection: a check name with a quote stops before anything is sent" || fail "protection: a check name with a quote stops before anything is sent"
protect "$RB_OFF" ENFORCE_ADMINS=0
grep -q '"enforce_admins": false' "$WORK/gh.body" 2>/dev/null && ok "protection: ENFORCE_ADMINS=0 sends enforce_admins false" || fail "protection: ENFORCE_ADMINS=0 sends enforce_admins false"
[ "$PR_RC" -eq 0 ] && ok "protection: ENFORCE_ADMINS=0 with a matching read-back succeeds" || fail "protection: ENFORCE_ADMINS=0 with a matching read-back succeeds (exit $PR_RC)"
protect "$RB_OFF" X=1
if [ "$PR_RC" -ne 0 ]; then case "$PR_OUT" in *MISMATCH*) ok "protection: a read-back that differs from the request fails with MISMATCH";; *) fail "protection: names the MISMATCH";; esac
else fail "protection: a read-back that differs from the request fails (exit 0)"; fi
protect -  X=1
if [ "$PR_RC" -ne 0 ]; then case "$PR_OUT" in *"NOT verified"*) ok "protection: no read-back means NOT verified, not success";; *) fail "protection: says NOT verified";; esac
else fail "protection: no read-back means NOT verified, not success (exit 0)"; fi
# composer audit runs as its own job in PHP repos: a red audit must block the merge too (SLI-321, B7)
: > .github/workflows/security-php.yml
protect '{"required_status_checks":{"strict":true,"contexts":["ci","gitleaks","audit","composer-audit","size"]},"enforce_admins":{"enabled":true},'"$PRR"'}' X=1
grep -q '"composer-audit"' "$WORK/gh.body" 2>/dev/null && [ "$PR_RC" -eq 0 ] && ok "protection: with security-php.yml installed, composer-audit is a required check" \
  || fail "protection: with security-php.yml installed, composer-audit is a required check (body: $(tr -d '\n' < "$WORK/gh.body" 2>/dev/null | cut -c1-160))"
rm -f .github/workflows/security-php.yml
# an existing, stronger protection is never lowered silently (SLI-321): the PUT replaces everything
printf '%s' '{"required_status_checks":{"strict":true,"contexts":["ci","legacy-e2e"]},"enforce_admins":{"enabled":true},"required_pull_request_reviews":{"required_approving_review_count":2,"require_code_owner_reviews":true},"restrictions":{"users":[],"teams":[{"slug":"release"}]}}' > "$WORK/gh.existing"
protect "$RB_OFF" GH_EXISTING="$WORK/gh.existing" ENFORCE_ADMINS=0 REQUIRE_PR=0
if [ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ]; then
  case "$PR_OUT" in *"2 approving review"*"code-owner reviews"*"pull requests"*"push restrictions"*"admin"*"legacy-e2e"*"REPLACE=1"*) ok "protection: a stronger existing protection stops before the PUT and names what would be lost";;
    *) fail "protection: names what would be lost ($(printf '%s' "$PR_OUT" | tr '\n' ' ' | cut -c1-300))";; esac
else fail "protection: a stronger existing protection stops before the PUT (exit $PR_RC, body sent: $([ -f "$WORK/gh.body" ] && echo yes || echo no))"; fi
protect "$RB_ON" GH_EXISTING="$WORK/gh.existing" REPLACE=1
[ "$PR_RC" -eq 0 ] && grep -q '"restrictions": null' "$WORK/gh.body" 2>/dev/null && ok "protection: REPLACE=1 replaces a stronger existing protection" || fail "protection: REPLACE=1 replaces a stronger existing protection (exit $PR_RC)"
protect "$RB_ON" GH_EXISTING="$WORK/gh.existing" REPLACE=maybe
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && ok "protection: an unknown REPLACE value stops before anything is sent" || fail "protection: an unknown REPLACE value stops before anything is sent"
# the same or a weaker existing protection is replaced without asking
printf '%s' '{"required_status_checks":{"strict":false,"contexts":["ci"]},"enforce_admins":{"enabled":false},"lock_branch":{"enabled":false},"required_pull_request_reviews":{"required_approving_review_count":0}}' > "$WORK/gh.weaker"
protect "$RB_ON" GH_EXISTING="$WORK/gh.weaker"
[ "$PR_RC" -eq 0 ] && [ -f "$WORK/gh.body" ] && ok "protection: a weaker existing protection is replaced without REPLACE=1" || fail "protection: a weaker existing protection is replaced without REPLACE=1 (exit $PR_RC: $(printf '%s' "$PR_OUT" | tail -3 | tr '\n' ' '))"
# a locked (read-only) branch, and limits on who may dismiss reviews: the PUT does not send them, so they would go
printf '%s' '{"required_status_checks":{"strict":true,"contexts":["ci"]},"enforce_admins":{"enabled":true},"lock_branch":{"enabled":true}}' > "$WORK/gh.locked"
protect "$RB_ON" GH_EXISTING="$WORK/gh.locked"
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && case "$PR_OUT" in *"branch locked (read-only)"*) true;; *) false;; esac \
  && ok "protection: a locked branch is not unlocked silently" || fail "protection: a locked branch is not unlocked silently (exit $PR_RC)"
printf '%s' '{"required_status_checks":{"strict":true,"contexts":["ci"]},"enforce_admins":{"enabled":true},"required_pull_request_reviews":{"required_approving_review_count":0,"dismissal_restrictions":{"users":[],"teams":[{"slug":"leads"}],"apps":[]}}}' > "$WORK/gh.dismiss"
protect "$RB_ON" GH_EXISTING="$WORK/gh.dismiss"
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && case "$PR_OUT" in *"who may dismiss reviews"*) true;; *) false;; esac \
  && ok "protection: limits on who may dismiss reviews are not dropped silently" || fail "protection: limits on who may dismiss reviews are not dropped silently (exit $PR_RC)"
# the restriction on with nobody listed means "only admins may dismiss": still a limit the PUT would drop
printf '%s' '{"required_status_checks":{"strict":true,"contexts":["ci"]},"enforce_admins":{"enabled":true},"required_pull_request_reviews":{"required_approving_review_count":0,"dismissal_restrictions":{"users":[],"teams":[],"apps":[]}}}' > "$WORK/gh.dismiss0"
protect "$RB_ON" GH_EXISTING="$WORK/gh.dismiss0"
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && case "$PR_OUT" in *"who may dismiss reviews"*) true;; *) false;; esac \
  && ok "protection: a dismissal restriction with nobody listed (only admins) is not dropped silently" \
  || fail "protection: a dismissal restriction with nobody listed (only admins) is not dropped silently (exit $PR_RC)"
# a new push dismissing the approval, and the last push needing one: a run without CODEOWNER_REVIEWS=1 sends both as
# false (SLI-327)
printf '%s' '{"required_status_checks":{"strict":true,"contexts":["ci"]},"enforce_admins":{"enabled":true},"required_pull_request_reviews":{"required_approving_review_count":0,"dismiss_stale_reviews":true,"require_last_push_approval":true}}' > "$WORK/gh.stale"
protect "$RB_ON" GH_EXISTING="$WORK/gh.stale"
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && case "$PR_OUT" in *"new push dismisses"*"last push"*"REPLACE=1"*) true;; *) false;; esac \
  && ok "protection: dismiss_stale_reviews and require_last_push_approval are not dropped silently" \
  || fail "protection: dismiss_stale_reviews and require_last_push_approval are not dropped silently (exit $PR_RC: $(printf '%s' "$PR_OUT" | tail -4 | tr '\n' ' '))"
protect "$RB_CO" GH_EXISTING="$WORK/gh.stale" CODEOWNER_REVIEWS=1
[ "$PR_RC" -eq 0 ] && [ -f "$WORK/gh.body" ] && ok "protection: with CODEOWNER_REVIEWS=1 the two review settings are kept, no loss" \
  || fail "protection: with CODEOWNER_REVIEWS=1 the two review settings are kept, no loss (exit $PR_RC: $(printf '%s' "$PR_OUT" | tail -4 | tr '\n' ' '))"
# "run this again after a full CI run": plain "ci" becomes "ci (<entry>)" — that is no lost check
printf '%s' '{"required_status_checks":{"strict":true,"contexts":["ci","gitleaks","audit","size"]},"enforce_admins":{"enabled":true}}' > "$WORK/gh.plain"
protect "$RB_MX" GH_EXISTING="$WORK/gh.plain" GH_RUNS="$WORK/gh.runs"
[ "$PR_RC" -eq 0 ] && ok "protection: a plain job name now required as its matrix entries is not counted as lost" \
  || fail "protection: a plain job name now required as its matrix entries is not counted as lost (exit $PR_RC: $(printf '%s' "$PR_OUT" | grep -A3 'would drop' | tr '\n' ' '))"
# any other check this run leaves out (size with REQUIRE_PR=0) stops, and the text says why and how to go on
protect "$RB_NOPR" GH_EXISTING="$WORK/gh.plain" REQUIRE_PR=0
[ "$PR_RC" -ne 0 ] && case "$PR_OUT" in *"required check(s): size"*"REQUIRE_PR=0"*"REPLACE=1"*) true;; *) false;; esac \
  && ok "protection: a check this run leaves out (size with REQUIRE_PR=0) stops, with the REPLACE=1 way" \
  || fail "protection: a check this run leaves out stops, with the REPLACE=1 way (exit $PR_RC: $(printf '%s' "$PR_OUT" | tail -3 | tr '\n' ' '))"
# GitHub does not answer: the read of the existing protection has a deadline, nothing is sent
protect "$RB_ON" GH_EXISTING="$WORK/gh.plain" GH_SLOW=1 SLICKRAILS_GH_DEADLINE=1
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && case "$PR_OUT" in *"no answer within 1 s"*) true;; *) false;; esac \
  && ok "protection: the read of the existing protection stops at its deadline, nothing is sent" \
  || fail "protection: the read of the existing protection stops at its deadline (exit $PR_RC: $(printf '%s' "$PR_OUT" | tail -2 | tr '\n' ' '))"
# the REQUIRE_PR=0 note belongs only to size lost under REQUIRE_PR=0
printf '%s' '{"required_status_checks":{"strict":true,"contexts":["ci","legacy-e2e"]},"enforce_admins":{"enabled":true}}' > "$WORK/gh.legacy"
protect "$RB_ON" GH_EXISTING="$WORK/gh.legacy"
[ "$PR_RC" -ne 0 ] && case "$PR_OUT" in *"legacy-e2e"*) case "$PR_OUT" in *"REQUIRE_PR=0"*) false;; *) true;; esac;; *) false;; esac \
  && ok "protection: a lost check other than size gets no REQUIRE_PR=0 note" || fail "protection: a lost check other than size gets no REQUIRE_PR=0 note (exit $PR_RC: $(printf '%s' "$PR_OUT" | tail -3 | tr '\n' ' '))"
# the deadline is wall-clock time, not a count of sleeps: with a sleep that takes 0.5 s per short tick (a slow
# Windows runner) a 1 s deadline still ends after about a second, not after 20 ticks
mkdir -p "$WORK/slowsleep"; printf '#!/bin/sh\ncase "$1" in 0.*) exec "%s" 0.5;; *) exec "%s" "$@";; esac\n' "$(command -v sleep)" "$(command -v sleep)" > "$WORK/slowsleep/sleep"; chmod +x "$WORK/slowsleep/sleep"
DL_T0="$(date +%s)"
protect "$RB_ON" GH_EXISTING="$WORK/gh.plain" GH_SLOW=1 SLICKRAILS_GH_DEADLINE=1 "PATH=$WORK/ghstub:$WORK/slowsleep:$PATH"
DL_T="$(( $(date +%s) - DL_T0 ))"
[ "$PR_RC" -ne 0 ] && [ "$DL_T" -le 4 ] && ok "protection: the deadline counts wall-clock time, not sleeps" || fail "protection: the deadline counts wall-clock time, not sleeps (${DL_T} s, exit $PR_RC)"
# gh repo view has the deadline too
protect "$RB_ON" GH_SLOW_VIEW=1 SLICKRAILS_GH_DEADLINE=1
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && case "$PR_OUT" in *"no answer within 1 s"*) true;; *) false;; esac \
  && ok "protection: finding the repo (gh repo view) stops at its deadline" || fail "protection: finding the repo (gh repo view) stops at its deadline (exit $PR_RC: $(printf '%s' "$PR_OUT" | tail -2 | tr '\n' ' '))"
# reading the existing protection fails (not "not protected"): nothing is sent
protect "$RB_ON" GH_EXISTING="$WORK/does-not-exist"
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && case "$PR_OUT" in *"Resource not accessible"*) true;; *) false;; esac \
  && ok "protection: a failed read of the existing protection stops before anything is sent" || fail "protection: a failed read of the existing protection stops before anything is sent (exit $PR_RC)"

# ---- installer honesty, round 2 (self-review of 0ff4b2a): guard variants, merge edge cases, doctor, protection ----
new_repo honesty-round2

# The guard parses the command with jq (quoted text such as commit messages is ignored); jq builds the hook JSON here too.
if command -v jq >/dev/null 2>&1; then
  gj 'git commit -m x --no-verif'                              2 "blocks an abbreviated --no-verif (git accepts unique prefixes)"
  gj 'git commit -n -m x'                                      2 "blocks git commit -n (short for --no-verify)"
  gj 'git commit -nm x'                                        2 "blocks git commit -nm (combined short flags)"
  gj 'git commit -am x'                                        0 "lets git commit -am through"
  gj 'git log -n 3'                                            0 "lets git log -n through"
  gj 'SLICKRAILS_SKIP="1" git commit -m x'                     2 "blocks a quoted SLICKRAILS_SKIP value"
  gj 'git commit -m "fix: a; b" --no-verify'                   2 "blocks --no-verify after a message containing a semicolon"
  gj '/usr/bin/git commit --no-verify -m x'                    2 "blocks --no-verify with an absolute git path"
  gj 'git commit -m "docs: explain the --no-verify rule"'      0 "lets a commit MESSAGE that mentions --no-verify through"
  gj 'git commit -m "add the -n option"'                       0 "lets a commit message that mentions -n through"
  gj 'echo "SLICKRAILS_SKIP=1 is the bypass"'                  0 "lets text that merely mentions SLICKRAILS_SKIP=1 through"
  gj 'lazygit --no-verify'                                     0 "does not mistake lazygit for git"
  gj 'git -c core.hooksPath=/dev/null commit -m x'             2 "blocks git -c core.hooksPath=... (hooks switched off for one command)"
  # SLI-343: the ONE allowed hooks-off form (slickfab review roles use exactly this): the literal line
  # `git -c core.hooksPath=/dev/null <read-only subcommand> <plain words>`, parts joined by " && ". Everything else
  # that carries the key, in any spelling, stays blocked.
  for HP_SUB in "fetch origin" "clone https://x/y.git z" "clone --depth 1 https://x/y.git z" "checkout FETCH_HEAD" "switch main" \
                "worktree add .slickfab-review-1 FETCH_HEAD" status "log --oneline -5" "diff HEAD" "show HEAD" "ls-remote origin" \
                "rev-parse HEAD" "cat-file -p HEAD" "merge-base main HEAD" "fetch origin pull/7/head"; do
    gj "git -c core.hooksPath=/dev/null $HP_SUB"               0 "lets git -c core.hooksPath=/dev/null $HP_SUB through (the bare form)"
  done
  gj 'git -c core.hooksPath=/dev/null fetch origin pull/7/head && git -c core.hooksPath=/dev/null checkout FETCH_HEAD' 0 "lets several bare forms joined by && through"
  for HP_SUB in commit push merge rebase am cherry-pick revert tag gc; do
    gj "git -c core.hooksPath=/dev/null $HP_SUB x"             2 "blocks git -c core.hooksPath=... $HP_SUB (not on the list)"
  done
  # strict: no other spelling of the allowed form
  gj 'git -C dir -c core.hooksPath=/dev/null worktree add ../w pr'  2 "blocks -C <dir> before the subcommand"
  gj 'git --git-dir=x -c core.hooksPath=/dev/null log'               2 "blocks --git-dir before the subcommand"
  gj 'git --no-pager -c core.hooksPath=/dev/null log'                2 "blocks --no-pager before the subcommand"
  gj 'git --no-pager -P -c core.hooksPath=/dev/null show HEAD'       2 "blocks --no-pager -P before the subcommand"
  gj 'git -c core.hooksPath=/dev/null log --oneline -5 | head'       2 "blocks a pipe after the bare form"
  gj 'git -c core.hooksPath=/dev/null fetch origin; git status'      2 "blocks a ; after the bare form"
  gj 'git -c core.hooksPath=/dev/null fetch "origin"'                2 "blocks a quoted argument"
  gj 'git -c core.hooksPath=/dev/null fetch $REMOTE'                 2 "blocks a variable argument (\$REMOTE)"
  gj 'git -c core.hooksPath=/dev/null  fetch origin'                 2 "blocks two spaces between words"
  gj 'git -c core.hooksPath=/dev/null fetch --unshallow origin'      2 "blocks fetch --unshallow (starts with --u, like --upload-pack)"
  gj 'git -c core.hookspath=/dev/null fetch'                         2 "blocks a lower-case key even for fetch"
  gj 'git -c core.hooksPath=/tmp/x fetch'                            2 "blocks another value than /dev/null"
  gj 'git -c core.hooksPath=/dev/null'                               2 "blocks the override with no subcommand"
  gj 'git -c core.hooksPath=/dev/null fetch && git -c core.hooksPath=/dev/null commit -m x' 2 "blocks fetch && commit, both with the override"
  gj 'FOO=1 make && git -c core.hooksPath=/dev/null fetch'           2 "blocks a part that is not a bare form"
  gj 'xargs git -c core.hooksPath=/dev/null fetch'                   2 "blocks the override on a git that another command runs"
  gj 'git -c core.hooksPath=/dev/null fetch origin && git status'    2 "blocks && with a part that is not a bare form"
  # other config, variables and options start programs that inherit the switch-off
  gj 'git -c a=b -c core.hooksPath=/dev/null diff'                   2 "blocks another -c next to the override (diff)"
  gj "git -c core.hooksPath=/dev/null -c core.fsmonitor='git commit -qm x' status" 2 "blocks core.fsmonitor next to the override (status)"
  gj 'git -c core.hooksPath=/dev/null -c filter.x.smudge=x checkout FETCH_HEAD'    2 "blocks filter.x.smudge next to the override (checkout)"
  gj 'git -c core.hooksPath=/dev/null -c core.sshCommand=x fetch origin'           2 "blocks core.sshCommand next to the override (fetch)"
  gj 'git -c core.hooksPath=/dev/null --config-env=core.pager=V log'               2 "blocks --config-env next to the override (log)"
  gj 'GIT_SSH_COMMAND=x git -c core.hooksPath=/dev/null fetch origin'              2 "blocks GIT_SSH_COMMAND with the override (fetch)"
  gj 'GIT_PAGER=x git -c core.hooksPath=/dev/null log'                             2 "blocks GIT_PAGER with the override (log)"
  gj 'export GIT_EXTERNAL_DIFF=x; git -c core.hooksPath=/dev/null diff'            2 "blocks an exported GIT_EXTERNAL_DIFF with the override (diff)"
  gj 'env GIT_EDITOR=x git -c core.hooksPath=/dev/null status'                     2 "blocks env GIT_EDITOR=x with the override (status)"
  gj "GIT_CONFIG_PARAMETERS=\"'core.hooksPath'='/dev/null' 'core.fsmonitor'='x'\" git status" 2 "blocks GIT_CONFIG_PARAMETERS with a second key (status)"
  gj 'GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null GIT_CONFIG_KEY_1=core.pager GIT_CONFIG_VALUE_1=x git log' 2 "blocks a second GIT_CONFIG_KEY (log)"
  gj 'GIT_ALLOW_PROTOCOL=ext git -c core.hooksPath=/dev/null ls-remote "ext::sh -c touch% /x"' 2 "blocks GIT_ALLOW_PROTOCOL=ext with the override (ls-remote)"
  gj 'GIT_ALLOW_PROTOCOL=ext git -c core.hooksPath=/dev/null fetch x'              2 "blocks GIT_ALLOW_PROTOCOL=ext with the override (fetch)"
  gj 'env GIT_ALLOW_PROTOCOL=ext git -c core.hooksPath=/dev/null ls-remote x'      2 "blocks env GIT_ALLOW_PROTOCOL=ext with the override"
  gj 'git --exec-path=/tmp/ep -c core.hooksPath=/dev/null ls-remote https://x/y'   2 "blocks --exec-path before the override (ls-remote)"
  gj 'git -c core.hooksPath=/dev/null --exec-path=/tmp/ep ls-remote https://x/y'   2 "blocks --exec-path after the override (ls-remote)"
  gj 'GIT_EXEC_PATH=/tmp/ep git -c core.hooksPath=/dev/null ls-remote https://x/y' 2 "blocks GIT_EXEC_PATH with the override"
  gj 'GIT_CONFIG_GLOBAL=g git -c core.hooksPath=/dev/null status'                  2 "blocks GIT_CONFIG_GLOBAL with the override"
  gj 'HOME=h git -c core.hooksPath=/dev/null status'                               2 "blocks HOME= with the override"
  gj 'XDG_CONFIG_HOME=x git -c core.hooksPath=/dev/null status'                    2 "blocks XDG_CONFIG_HOME= with the override"
  gj 'PATH=/evil:$PATH git -c core.hooksPath=/dev/null fetch origin'               2 "blocks PATH= with the override"
  gj 'export GIT_CONFIG_GLOBAL=g; git -c core.hooksPath=/dev/null status'          2 "blocks an exported GIT_CONFIG_GLOBAL with the override"
  gj 'git --namespace=x -c core.hooksPath=/dev/null status'                        2 "blocks --namespace with the override"
  gj 'git --bare -c core.hooksPath=/dev/null status'                               2 "blocks --bare with the override"
  gj 'git -p -c core.hooksPath=/dev/null log'                                      2 "blocks -p with the override"
  gj 'git -c core.hooksPath=/dev/null clone --template=/t u z'                     2 "blocks clone --template= with the override"
  gj 'git -c core.hooksPath=/dev/null clone --template /t u z'                     2 "blocks clone --template <dir> with the override"
  gj 'git -c core.hooksPath=/dev/null clone --u=x u z'                             2 "blocks clone --u=x (prefix of --upload-pack)"
  gj 'git -c core.hooksPath=/dev/null clone --up=x u z'                            2 "blocks clone --up=x (prefix of --upload-pack)"
  gj 'git -c core.hooksPath=/dev/null fetch --r=x origin'                          2 "blocks fetch --r=x (prefix of --receive-pack)"
  gj 'git -c core.hooksPath=/dev/null ls-remote --e=x .'                           2 "blocks ls-remote --e=x (prefix of --exec)"
  gj 'git -c core.hooksPath=/dev/null clone --t=x u z'                             2 "blocks clone --t=x (prefix of --template)"
  gj 'git -c core.hooksPath=/dev/null clone --c=x u z'                             2 "blocks clone --c=x (prefix of --config)"
  gj "git -c core.hooksPath=/dev/null fetch --upload-pack='git commit -m x' ."     2 "blocks fetch --upload-pack 'cmd'"
  gj 'git -c core.hooksPath=/dev/null fetch --upload-pack=x .'                     2 "blocks fetch --upload-pack=x"
  gj 'git -c core.hooksPath=/dev/null clone -u x u z'                              2 "blocks clone -u <cmd>"
  # a <transport>::<address> URL makes git run git-remote-<transport> from PATH, which inherits the switch-off (final
  # review of SLI-343, proven); bundled short options hide -u/-c behind another letter
  gj 'git -c core.hooksPath=/dev/null fetch evil::x'                               2 "blocks fetch with a <helper>::<address> URL"
  gj 'git -c core.hooksPath=/dev/null ls-remote evil::x'                           2 "blocks ls-remote with a <helper>::<address> URL"
  gj 'git -c core.hooksPath=/dev/null clone evil::x z'                             2 "blocks clone with a <helper>::<address> URL"
  gj 'git -c core.hooksPath=/dev/null clone -lu./evil.sh --no-local ./src ./dst'   2 "blocks clone -u bundled behind -l"
  gj 'git -c core.hooksPath=/dev/null clone -nc core.fsmonitor=x u z'              2 "blocks clone -c bundled behind -n"
  gj 'git -c core.hooksPath=/dev/null fetch origin pull/7/head:pr7'                0 "lets a fetch refspec with one colon through"
  # an unknown <scheme>://... also runs git-remote-<scheme> from PATH, and <host>:<path> (a colon before any slash)
  # runs ssh from PATH; only https:// may carry a colon before the first slash (AI review on push, SLI-346)
  gj 'git -c core.hooksPath=/dev/null fetch evil://x'                              2 "blocks fetch with an unknown <scheme>:// URL"
  gj 'git -c core.hooksPath=/dev/null ls-remote evil://x'                          2 "blocks ls-remote with an unknown <scheme>:// URL"
  gj 'git -c core.hooksPath=/dev/null clone evil://x z'                            2 "blocks clone with an unknown <scheme>:// URL"
  gj 'git -c core.hooksPath=/dev/null fetch --depth 1 evil://x'                    2 "blocks an unknown scheme after an option value"
  gj 'git -c core.hooksPath=/dev/null fetch host:repo'                             2 "blocks the scp-like <host>:<path> form (runs ssh)"
  gj 'git -c core.hooksPath=/dev/null clone ssh://h/r z'                           2 "blocks ssh:// (runs ssh from PATH)"
  gj 'git -c core.hooksPath=/dev/null fetch origin main:local'                     2 "blocks a refspec with a colon before any slash (looks like host:path)"
  gj 'git -c core.hooksPath=/dev/null fetch https://x/y.git pull/7/head:pr7'       0 "lets an https URL with a refspec through"
  gj 'git -c core.hooksPath=/dev/null ls-remote https://x/y.git'                   0 "lets ls-remote of an https URL through"
  gj 'git -c core.hooksPath=/dev/null clone -q https://x/y.git z'                  0 "lets clone -q and an https URL through"
  # clone's own -c/--config outside the bare form, bundled or abbreviated, with the key in another case: git writes it
  # lower-cased into the new repo's .git/config (push review of SLI-343)
  gj 'git clone -nc CORE.hooksPath=/dev/null ./src z'                              2 "blocks clone -nc with an upper-case key"
  gj 'git clone --conf CORE.hooksPath=/dev/null u z'                               2 "blocks clone --conf (abbreviated --config) with an upper-case key"
  gj 'git clone --confi=Core.HooksPath=/dev/null u z'                              2 "blocks clone --confi= with a mixed-case key"
  # git config keys ignore case: the lower-case key must not slip past the config rules (before SLI-343 too)
  gj 'git config core.hookspath /tmp/x'                                            2 "blocks git config core.hookspath (lower case) redirecting the hooks"
  gj 'git config --unset core.HOOKSPATH'                                           2 "blocks unsetting the key in another case"
  gj 'git -c core.hooksPath=/dev/null ls-remote --exec=x .'                        2 "blocks ls-remote --exec=x"
  gj 'git -c core.hooksPath=/dev/null fetch --receive-pack=x .'                    2 "blocks fetch --receive-pack=x"
  gj 'git -c core.hooksPath=/dev/null clone -c core.hooksPath=/dev/null u z'       2 "blocks clone -c with the override (stored in the new repo)"
  # clone's own -c/--config is written into the new repo (every later commit there runs without hooks)
  gj 'git clone -c core.hooksPath=/dev/null u z && cd z && git commit -m x'        2 "blocks clone -c core.hooksPath=... (it is stored in the new repo)"
  gj 'git clone --config core.hooksPath=/dev/null u z'                             2 "blocks clone --config core.hooksPath=..."
  gj 'git clone --config=core.hooksPath=/dev/null u z'                             2 "blocks clone --config=core.hooksPath=..."
  # >>> SLI-356 red tests: exactly one `-C <plain path>` right after the override, only for read-only subcommands
  for HP_SUB in status "log --oneline -5" "diff HEAD" "show HEAD" "rev-parse HEAD" "ls-files" "cat-file -p HEAD" "merge-base main HEAD"; do
    gj "git -c core.hooksPath=/dev/null -C /tmp/wt/r $HP_SUB"      0 "lets the override with an absolute -C path and $HP_SUB through"
    gj "git -c core.hooksPath=/dev/null -C ../wt $HP_SUB"          2 "blocks a .. path with $HP_SUB"
    gj "git -c core.hooksPath=/dev/null -C wt/r $HP_SUB"           0 "lets the override with a relative -C path and $HP_SUB through"
  done
  gj 'git -c core.hooksPath=/dev/null -C /tmp/wt status && git -c core.hooksPath=/dev/null -C /tmp/wt diff HEAD && git -c core.hooksPath=/dev/null log' 0 "lets -C forms and a plain form joined by && through"
  gj 'git -c core.hooksPath=/dev/null -C . status'                   0 "lets -C . through"
  gj 'git -c core.hooksPath=/dev/null -C /tmp/a..b/x status'         0 "lets a .. inside a segment name through"
  for HP_SUB in "checkout FETCH_HEAD" "switch main" "fetch origin" "clone https://x/y.git z" "ls-remote origin" "worktree add ../w pr"; do
    gj "git -c core.hooksPath=/dev/null -C /tmp/wt $HP_SUB"        2 "blocks -C with $HP_SUB (not a read-only subcommand)"
  done
  gj 'git -c core.hooksPath=/dev/null -C ../x status'                2 "blocks -C ../x"
  gj 'git -c core.hooksPath=/dev/null -C a/../b status'              2 "blocks -C a/../b"
  gj 'git -c core.hooksPath=/dev/null -C .. status'                  2 "blocks -C .."
  gj 'git -c core.hooksPath=/dev/null -C a/.. status'                2 "blocks -C a/.."
  gj 'git -c core.hooksPath=/dev/null -C x:y status'                 2 "blocks a colon in the -C path"
  gj 'git -c core.hooksPath=/dev/null -C C:/x status'                2 "blocks a drive-letter colon in the -C path"
  gj 'git -c core.hooksPath=/dev/null -C evil::x status'             2 "blocks :: in the -C path"
  gj 'git -c core.hooksPath=/dev/null -C /a -C /b status'            2 "blocks two -C"
  gj 'git -c core.hooksPath=/dev/null diff -C HEAD'                    0 "keeps -C after the subcommand a plain word (diff -C is copy detection, not a path change)"
  gj 'git -c core.hooksPath=/dev/null -C /a status -C /b'            2 "blocks a second -C after the subcommand"
  gj 'git -c core.hooksPath=/dev/null -C'                            2 "blocks -C without a path and subcommand"
  gj 'git -c core.hooksPath=/dev/null -C status'                     2 "blocks -C without a path"
  gj 'git -c core.hooksPath=/dev/null -C -x status'                  2 "blocks -C with an option as path"
  gj 'git -c core.hooksPath=/dev/null -C "/a" status'                2 "blocks quotes in the -C path"
  gj "git -c core.hooksPath=/dev/null -C '/a' status"                2 "blocks single quotes in the -C path"
  gj 'git -c core.hooksPath=/dev/null -C $WT status'                 2 "blocks a variable in the -C path"
  gj 'git -c core.hooksPath=/dev/null -C /a status --git-dir=/x'     2 "blocks --git-dir after the subcommand in a -C form"
  gj 'git -c core.hooksPath=/dev/null -C /a status --work-tree=/x'   2 "blocks --work-tree after the subcommand in a -C form"
  gj 'git -c core.hooksPath=/dev/null --git-dir=/a status'           2 "blocks --git-dir instead of -C"
  gj 'git -c core.hooksPath=/dev/null --work-tree=/a status'         2 "blocks --work-tree instead of -C"
  # ls-files passes in both forms (one rule for every read-only subcommand); slickfab's review worktrees are relative
  gj 'git -c core.hooksPath=/dev/null ls-files'                      0 "allows ls-files without -C, like the other read-only subcommands"
  gj 'git -c core.hooksPath=/dev/null ls-files -s src'               0 "allows ls-files with plain words"
  gj 'git -c core.hooksPath=/dev/null -C .slickfab-review-1 diff HEAD' 0 "allows -C with slickfab's relative review worktree"
  gj 'git -c core.hooksPath=/dev/null ls-files && git -c core.hooksPath=/dev/null -C .slickfab-review-1 status' 0 "allows ls-files and the -C form in one chain"
  gj 'git -c core.hooksPath=/dev/null -C /a status | head'           2 "blocks a pipe after the -C form"
  gj 'git -c core.hooksPath=/dev/null -C /a status; git commit -m x' 2 "blocks ; after the -C form"
  gj 'git -c core.hooksPath=/dev/null -C /a commit -m x'             2 "blocks -C with commit"
  # the -C form passes the hooks-off check, but writes through git stay with their own rule (output with -C is blocked)
  gj 'git -c core.hooksPath=/dev/null -C x diff --output=.githooks/pre-commit' 2 "blocks diff --output onto a hook in the -C form"
  gj 'git -c core.hooksPath=/dev/null -C x log --output=/tmp/x'      2 "blocks any --output in the -C form (git directory change)"
  # <<< SLI-356 red tests
  # >>> SLI-361 red tests: the review form checks the OPTIONS of its subcommand against an allowlist (exact whole words);
  # --output writes any file (.git/config, ~/.zshrc), --ext-diff/--textconv start programs, --no-index reads any file
  HPO='git -c core.hooksPath=/dev/null'
  for HP_SUB in show log diff; do
    for HP_OPT in '--output=/tmp/x' '--output /tmp/x' '--out=/tmp/x' '--outp=/tmp/x' '--out /tmp/x' '--o=/tmp/x' '--output=.git/config' '--output-indicator-new=x' '--ext-diff' '--ext' '--textconv' '--text'; do
      gj "$HPO $HP_SUB HEAD $HP_OPT"                       2 "blocks $HP_SUB $HP_OPT in the bare form"
      gj "$HPO -C /tmp/wt $HP_SUB HEAD $HP_OPT"            2 "blocks $HP_SUB $HP_OPT in the -C form"
      gj "$HPO status && $HPO $HP_SUB HEAD $HP_OPT"        2 "blocks $HP_SUB $HP_OPT inside an && chain"
    done
  done
fi

# ---- installer honesty, round 2, part 2: guard variants (the review form's options, quoting, hooks-off spellings) ----
new_repo honesty-round2-part2
if command -v jq >/dev/null 2>&1; then
  HPO='git -c core.hooksPath=/dev/null'
  gj "$HPO show HEAD:x --output=/home/u/.zshrc"            2 "blocks the proven show HEAD:x --output=<file>"
  gj "$HPO -C wt show HEAD:x --outp=.git/config"           2 "blocks the proven -C show HEAD:x --outp=<file>"
  gj "$HPO cat-file --filters HEAD:x"                      2 "blocks cat-file --filters"
  gj "$HPO cat-file --textconv HEAD:x"                     2 "blocks cat-file --textconv"
  gj "$HPO -C wt cat-file --textconv HEAD:x"               2 "blocks -C cat-file --textconv"
  gj "$HPO cat-file --batch HEAD"                          2 "blocks cat-file options that are not on the list"
  gj "$HPO diff --no-index /etc/passwd /etc/hosts"         2 "blocks diff --no-index"
  gj "$HPO diff --no-ind /etc/passwd /etc/hosts"           2 "blocks diff --no-ind (abbreviated)"
  gj "$HPO diff /etc/passwd /etc/hosts"                    2 "blocks diff of two absolute paths (git then runs --no-index)"
  gj "$HPO diff -- /etc/passwd /etc/hosts"                 2 "blocks absolute paths after -- in diff"
  gj "$HPO diff ../a ../b"                                 2 "blocks .. paths in diff"
  gj "$HPO log --follow x"                                 0 "lets log --follow through"
  gj "$HPO log --unknown-option"                           2 "blocks an unknown option (log)"
  gj "$HPO status --unknown-option"                        2 "blocks an unknown option (status)"
  gj "$HPO -C wt rev-parse --unknown"                      2 "blocks an unknown option (rev-parse, -C form)"
  gj "$HPO ls-files --with-tree=x"                         2 "blocks an option glued to a value (ls-files)"
  gj "$HPO ls-files --exclude-from=/etc/passwd"            2 "blocks ls-files --exclude-from"
  gj "$HPO status --ignore-submodules"                     2 "blocks a status option that is not on the list"
  gj "$HPO merge-base --unknown a b"                       2 "blocks an unknown option (merge-base)"
  gj "$HPO log -- -x"                                      2 "blocks a path starting with - after --"
  gj "$HPO log -x --"                                      2 "blocks an unknown short option before --"
  gj "$HPO diff --"                                        0 "lets a bare -- through"
  gj "$HPO checkout FETCH_HEAD --pathspec-from-file=/etc/passwd" 2 "blocks checkout --pathspec-from-file"
  gj "$HPO checkout --pathspec-from-file /f"               2 "blocks checkout --pathspec-from-file <file>"
  gj "$HPO checkout --pathspec-f=/f"                       2 "blocks checkout --pathspec-f (abbreviated)"
  gj "$HPO checkout -b new"                                2 "blocks checkout -b"
  gj "$HPO checkout --orphan x"                            2 "blocks checkout --orphan"
  gj "$HPO checkout --recurse-submodules x"                2 "blocks checkout --recurse-submodules"
  gj "$HPO switch -c new"                                  2 "blocks switch -c"
  gj "$HPO switch --recurse-submodules x"                  2 "blocks switch --recurse-submodules"
  gj "$HPO worktree add --lock ../w x"                     2 "blocks worktree add --lock"
  gj "$HPO worktree add -b new ../w x"                     2 "blocks worktree add -b"
  gj "$HPO worktree move ../a ../b"                        2 "blocks worktree move"
  gj "$HPO worktree repair"                                2 "blocks worktree repair"
  gj "$HPO worktree lock ../a"                             2 "blocks worktree lock"
  gj "$HPO worktree"                                       2 "blocks worktree without a verb"
  gj "$HPO clone --separate-git-dir=/tmp/g u z"            2 "blocks clone --separate-git-dir"
  gj "$HPO clone --separate-git-dir /home/u/.ssh u z"      2 "blocks clone --separate-git-dir <dir>"
  gj "$HPO clone --reference /x u z"                       2 "blocks clone --reference"
  gj "$HPO clone --reference-if-able /x u z"               2 "blocks clone --reference-if-able"
  gj "$HPO clone --shared u z"                             2 "blocks clone --shared"
  gj "$HPO clone --recurse-submodules u z"                 2 "blocks clone --recurse-submodules"
  gj "$HPO clone --origin x u z"                           2 "blocks a clone option that is not on the list"
  gj "$HPO fetch --recurse-submodules origin"              2 "blocks fetch --recurse-submodules"
  gj "$HPO fetch --refmap=x origin"                        2 "blocks fetch --refmap"
  gj "$HPO fetch --negotiation-tip=x origin"               2 "blocks fetch --negotiation-tip"
  gj "$HPO ls-remote --upload-pack=x ."                    2 "blocks ls-remote --upload-pack"
  # every allowed review form keeps passing, bare and with -C (slickfab: status --short, diff --quiet, worktree, log/diff ranges)
  gj "$HPO status --short"                                 0 "lets status --short through"
  gj "$HPO -C .slickfab-review-7 status --short"           0 "lets -C status --short through"
  gj "$HPO -C .slickfab-review-7 diff --quiet"             0 "lets -C diff --quiet through"
  gj "$HPO diff --quiet"                                   0 "lets diff --quiet through"
  gj "$HPO diff -C HEAD"                                     0 "keeps -C after the subcommand a plain word of diff (copy detection)"
  gj "$HPO worktree list"                                  0 "lets worktree list through"
  gj "$HPO worktree list --porcelain"                      0 "lets worktree list --porcelain through"
  gj "$HPO worktree prune"                                 0 "lets worktree prune through"
  gj "$HPO worktree add --detach .slickfab-review-7 abc123"  0 "lets worktree add --detach through"
  gj "$HPO worktree remove --force .slickfab-review-7"     0 "lets worktree remove --force through"
  gj "$HPO checkout -- f"                                  0 "lets checkout -- <file> through"
  gj "$HPO checkout FETCH_HEAD -- src/a.sh"                0 "lets checkout <rev> -- <file> through"
  gj "$HPO checkout --detach FETCH_HEAD"                   0 "lets checkout --detach through"
  gj "$HPO switch --detach origin/main"                    0 "lets switch --detach through"
  gj "$HPO rev-parse --show-toplevel"                      0 "lets rev-parse --show-toplevel through"
  gj "$HPO rev-parse --abbrev-ref HEAD"                    0 "lets rev-parse --abbrev-ref through"
  gj "$HPO -C wt rev-parse --show-toplevel"                0 "lets -C rev-parse --show-toplevel through"
  gj "$HPO log --oneline -5 origin/main..HEAD"             0 "lets a log range through"
  gj "$HPO log --oneline --stat main...HEAD"               0 "lets a log three-dot range through"
  gj "$HPO log --oneline -n 3"                             0 "lets log -n 3 through"
  gj "$HPO -C wt log --name-only --oneline main..HEAD -- src"  0 "lets -C log --name-only with a path through"
  gj "$HPO diff --stat main...HEAD"                        0 "lets diff --stat on a range through"
  gj "$HPO diff --name-only origin/main HEAD"              0 "lets diff --name-only through"
  gj "$HPO diff --cached --name-status"                    0 "lets diff --cached --name-status through"
  gj "$HPO show --stat HEAD"                               0 "lets show --stat through"
  gj "$HPO show HEAD:src/a.sh"                             0 "lets show <rev>:<path> through"
  gj "$HPO -C wt show --name-only HEAD"                    0 "lets -C show --name-only through"
  gj "$HPO cat-file -p HEAD:x"                             0 "lets cat-file -p through"
  gj "$HPO cat-file -t HEAD"                               0 "lets cat-file -t through"
  gj "$HPO ls-files --stage"                               0 "lets ls-files --stage through"
  gj "$HPO ls-files -o --exclude-standard"                 0 "lets ls-files -o --exclude-standard through"
  gj "$HPO merge-base --is-ancestor main HEAD"             0 "lets merge-base --is-ancestor through"
  gj "$HPO fetch --depth 1 origin pull/7/head"             0 "lets fetch --depth 1 through"
  gj "$HPO fetch --quiet --no-tags origin"                 0 "lets fetch --quiet --no-tags through"
  gj "$HPO clone --depth 1 --branch main https://x/y.git z" 2 "blocks clone --branch (only -b <name> is listed)"
  gj "$HPO clone --depth 1 -b main https://x/y.git z"      0 "lets clone --depth 1 -b <name> through"
  gj "$HPO clone --no-checkout --single-branch https://x/y.git z" 0 "lets clone --no-checkout --single-branch through"
  gj "$HPO ls-remote --heads https://x/y.git"              0 "lets ls-remote --heads through"
  # <<< SLI-361 red tests
  # >>> SLI-361 round 2 red tests: the destination of worktree add/remove and clone is ONE plain relative component
  # (or .slickfab-review-*); git writes the foreign revision there (~/.config/git/config, .claude/settings.json = code execution)
  # shellcheck disable=SC2088  # the literal ~ is the case under test
  for HP_DEST in /abs/x '~/x' ../x a/b .claude .codex .git .config .slickrails .githooks .vscode . .. ./x; do
    gj "$HPO worktree add $HP_DEST abc123"                 2 "blocks worktree add to $HP_DEST"
    gj "$HPO worktree add --detach $HP_DEST abc123"        2 "blocks worktree add --detach to $HP_DEST"
    gj "$HPO worktree remove $HP_DEST"                     2 "blocks worktree remove $HP_DEST"
    gj "$HPO clone https://host/r.git $HP_DEST"            2 "blocks clone into $HP_DEST"
  done
  gj "$HPO clone --depth 1 -b main https://host/r.git .claude" 2 "blocks clone with option values into .claude"
  gj "$HPO worktree add"                                   2 "blocks worktree add without a path"
  gj "$HPO worktree remove"                                2 "blocks worktree remove without a path"
  gj "$HPO clone https://host/r.git a b"                   2 "blocks clone with a third word"
  gj "$HPO clone https://host/.claude"                     2 "blocks clone without a directory when the URL name is .claude"
  gj "$HPO clone https://host/x/.config"                   2 "blocks clone without a directory when the URL name is .config"
  gj "$HPO clone https://host/.codex.git"                  2 "blocks clone without a directory when the URL name starts with a dot"
  gj "$HPO clone https://host/r/"                          0 "lets clone without a directory through when the URL name is plain"
  gj "$HPO clone https://host/r.git"                       0 "lets clone without a directory through (name r)"
  gj "$HPO worktree add .slickfab-review-7 abc123"         0 "lets worktree add .slickfab-review-7 through"
  gj "$HPO worktree add review-7 abc123"                   0 "lets worktree add review-7 through"
  gj "$HPO worktree add --detach review-7 abc123"          0 "lets worktree add --detach review-7 through"
  gj "$HPO worktree remove --force .slickfab-review-7"     0 "lets worktree remove --force .slickfab-review-7 through"
  # >>> SLI-361 round 3 red tests (counter-check): the verifier's worktree name passes; worktree remove only takes the
  # review/verify worktree names (git matches a worktree by path suffix, so review-7 could remove /elsewhere/review-7);
  # no --force for fetch, checkout and switch (overwrites a local branch or discards local changes)
  gj "$HPO worktree add --detach .slickfab-verify-12 origin/main" 0 "lets worktree add of the verifier's worktree through"
  gj "$HPO worktree remove --force .slickfab-verify-12"    0 "lets worktree remove --force of the verifier's worktree through"
  gj "$HPO worktree remove review-7"                       2 "blocks worktree remove of a plain name (suffix match)"
  gj "$HPO worktree remove --force review"                 2 "blocks worktree remove --force of a plain name"
  for HP_FORCE in -f --force; do
    gj "$HPO checkout $HP_FORCE HEAD"                      2 "blocks checkout $HP_FORCE"
    gj "$HPO switch $HP_FORCE main"                        2 "blocks switch $HP_FORCE"
    gj "$HPO fetch $HP_FORCE origin refs/heads/main:refs/heads/other" 2 "blocks fetch $HP_FORCE"
  done
  # <<< SLI-361 round 3 red tests
  # >>> SLI-361 round 4 red tests (push review): a refspec that starts with + forces the update like --force
  gj "$HPO fetch origin +refs/heads/evil:refs/heads/main"   2 "blocks fetch with a forced refspec (+src:dst)"
  gj "$HPO fetch origin +pull/7/head:pr7"                   2 "blocks fetch with a forced short refspec"
  gj "$HPO fetch https://x/y.git +a:b"                      2 "blocks fetch from an https URL with a forced refspec"
  gj "$HPO fetch origin pull/7/head:pr7"                    0 "lets a fetch refspec without + through"
  # <<< SLI-361 round 4 red tests
  gj "$HPO clone https://host/r.git r2"                    0 "lets clone into r2 through"
  gj "$HPO clone --depth 1 https://host/r.git r2"          0 "lets clone --depth 1 into r2 through"
  gj "$HPO clone --depth=1 https://host/r.git r2"          2 "blocks clone --depth=1 (only the separate form is on the list)"
  gj "$HPO fetch --depth=1 origin"                         2 "blocks fetch --depth=1 (only the separate form is on the list)"
  gj "$HPO fetch --depth 1 origin"                         0 "lets fetch --depth 1 through"
  # <<< SLI-361 round 2 red tests
  # spellings of the key: case, quotes, glued -c, split words
  gj 'git -c core.hookspath=/dev/null commit -m x'                   2 "blocks a lower-case core.hookspath (config keys ignore case)"
  gj 'git -c CORE.HOOKSPATH=/dev/null push'                          2 "blocks an upper-case CORE.HOOKSPATH"
  gj 'git -c "core.hooksPath=/dev/null" commit -m x'                 2 "blocks a double-quoted -c core.hooksPath=..."
  gj "git -c 'core.hooksPath=/dev/null' push"                        2 "blocks a single-quoted -c core.hooksPath=..."
  gj 'git -c"core.hooksPath=/dev/null" commit -m x'                  2 "blocks a double-quoted key glued to -c"
  gj "git -c'core.hooksPath=/dev/null' push"                         2 "blocks a single-quoted key glued to -c"
  gj 'git -c "core.hooksPath=/dev/null" fetch origin'                2 "blocks a quoted override even for fetch"
  gj 'git -c core.hooks\Path=/dev/null commit -m x'                  2 "blocks a key split by a backslash (core.hooks\\Path)"
  gj 'git -c core.hooksPat\h=/dev/null commit -m x'                  2 "blocks a key split by a backslash (core.hooksPat\\h)"
  gj 'git -c core.hooks"P"ath=/dev/null commit -m x'                 2 "blocks a key with a quoted letter (core.hooks\"P\"ath)"
  gj "git -c 'core.hooks'Path=/dev/null commit -m x"                 2 "blocks a key quoted in front ('core.hooks'Path)"
  gj 'git -c core.hooksPath"="/dev/null commit -m x'                 2 "blocks a quoted = after the key"
  gj 'git -c core.hooksPath\=/dev/null commit -m x'                  2 "blocks a backslash before the ="
  gj 'git -c core.hooks\Path=/dev/null fetch origin'                 2 "blocks a split key even for fetch"
  gj "$(printf 'git -c core.hooks\\\nPath=/dev/null commit -m x')"   2 "blocks a key split by backslash-newline"
  gj 'X=/dev/null git --config-env=core.hooks\Path=X commit -m x'    2 "blocks --config-env with a split key"
  # quoting the guard cannot read ($'..', $"..") next to a config option or GIT_CONFIG_ variable: blocked (fail closed)
  gj "git -c \$'core.hooksPath=/dev/null' commit -m x"               2 "blocks an ANSI-C quoted -c value"
  gj "git -c \$'core.hooks\\x50ath=/dev/null' commit -m x"           2 "blocks an ANSI-C quoted key with a hex escape"
  gj "git -c \$'core\\x2ehooksPath=/dev/null' commit -m x"           2 "blocks an ANSI-C quoted key with a hex dot"
  gj "git -c \$'core\\056hooksPath=/dev/null' commit -m x"           2 "blocks an ANSI-C quoted key with an octal dot"
  gj 'git -c $"core.hooksPath=/dev/null" commit -m x'                2 "blocks a locale-quoted -c value"
  gj "git -c core.hooksPath=/dev/null fetch \$'--upload-pack=x' origin"          2 "blocks an ANSI-C quoted --upload-pack= on an override line"
  gj "git -c core.hooksPath=/dev/null fetch \$'\\x2d\\x2dupload-pack=x' origin"  2 "blocks a hex-escaped --upload-pack= on an override line"
  gj "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=\$'core.hooksPath' GIT_CONFIG_VALUE_0=/dev/null git commit -m x"      2 "blocks an ANSI-C quoted GIT_CONFIG_KEY_0"
  gj "env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=\$'core.hooksPath' GIT_CONFIG_VALUE_0=/dev/null git commit -m x"  2 "blocks an ANSI-C quoted GIT_CONFIG_KEY_0 through env"
  gj "GIT_CONFIG_PARAMETERS=\$'\\x27core.hooksPath\\x27=\\x27/dev/null\\x27' git push"                          2 "blocks an ANSI-C quoted GIT_CONFIG_PARAMETERS"
  gj "git commit -m \$'line1\\nline2'"                               0 "lets a multi-line commit message (\$'..') through (no config option)"
  # fail closed: the command name itself can hide behind $'..' ($'\x67it' is git), so any -c next to $'..' is blocked,
  # also another program's (python3 -c "..." without $ is not affected)
  gj "python3 -c \$'print(1)\\nprint(2)'"                            2 "blocks \$'..' next to any -c (the command name could be an escaped git)"
  # known limit: a $ that only ends a quoted pattern ('done$', "foo$") next to any -c (cut -c, grep -c) still counts
  # as $'..', so such read-only pipelines are blocked: telling them apart means reading the quotes as the shell does,
  # and a command an inner shell reads a second time (below) reads them differently
  gj "cmd | grep -v 'done\$' | tail -20 | cut -c1-80 | head"        2 "blocks a \$ at the end of a single-quoted pattern next to cut -c (known limit)"
  gj "git diff --numstat | grep -v 'lock\$' | cut -c1 | sort | uniq -c" 2 "blocks a \$-anchored pattern in a git diff pipeline (known limit)"
  gj 'grep -c "foo$" src/a.ts'                                       2 "blocks a \$ at the end of a double-quoted pattern next to grep -c (known limit)"
  gj "git status -sb | grep -c 'x\$'"                                2 "blocks a git status pipeline with a \$-anchored pattern (known limit)"
  gj "grep -E \"ms\\)\$\" out.txt | uniq -c"                         2 "blocks an escaped bracket before the \$ next to uniq -c (known limit)"
  gj "git diff -U0 main | grep -c '^+.*foo\$'"                       2 "blocks a git diff pipeline with grep -c and a \$-anchored pattern (known limit)"
  gj "sh scripts/measure.sh > m.log; grep -c 'ms\$' m.log"       2 "blocks a measurement with a \$-anchored count (known limit)"
  # ...while a real $'..' still counts, also after such a pattern, inside "\$( )" or backticks, and where a heredoc
  # or a comment could throw the reading of the quotes off
  gj "grep 'x\$' f; git -c \$'core.hooks\\x50ath=/dev/null' commit -m x" 2 "blocks a real \$'..' after a \$-anchored pattern"
  gj "echo \"\$(git -c \$'core.hooks\\x50ath=/dev/null' commit -m x)\"" 2 "blocks a real \$'..' inside \"\$( )\""
  gj "echo \"\`git -c \$'core.hooks\\x50ath=/dev/null' commit -m x\`\"" 2 "blocks a real \$'..' inside backticks"
  # bash reads $'..' inside "\${..}" (extquote is on by default): a replacement or default value can build the key
  gj "x=; git -c \"\${x:-\$'core.hooks\\x50ath=/dev/null'}\" commit -m x" 2 "blocks a real \$'..' as a default value inside \"\${ }\""
  gj "x=a; git -c \"\${x/a/\$'core.hooks\\x50ath=/dev/null'}\" commit -m x" 2 "blocks a real \$'..' as a replacement inside \"\${ }\""
  gj "x=core.hooksXath=/dev/null; git -c \"\${x/X/\$'\\x50'}\" commit -m x" 2 "blocks a hex letter put into the key by a replacement inside \"\${ }\""
  gj 'grep -c "${PAT:-x}$" f'                                        2 "blocks a \$ after a \${ } inside double quotes next to grep -c (known limit)"
  gj "$(printf 'cat <<E\nit\047s\nE\ngit -c $\047core.hooks\\x50ath=/dev/null\047 commit -m x #\047')" 2 "blocks a real \$'..' after a heredoc with an odd quote"
  gj "$(printf 'true # it\047s\ngit -c $\047core.hooks\\x50ath=/dev/null\047 commit -m x #\047')" 2 "blocks a real \$'..' after a comment with an odd quote"
  # a command that an inner shell reads a second time (bash -c, sh -c, eval): a $ that the outer shell only passes on
  # (escaped, or at the end of a single-quoted part) becomes a real $'..' there
  while IFS= read -r NS_CMD; do
    gj "$NS_CMD" 2 "blocks a \$'..' that an inner shell reads a second time ($(printf '%s' "$NS_CMD" | cut -c1-12)...)"
  done <<'NSEOF'
bash -c "git -c \$'core.hooks\\x50ath=/dev/null' commit -m x"
sh -c "git -c \$'core.hooks\\x50ath=/dev/null' commit -m x"
eval "git -c \$'core.hooks\\x50ath=/dev/null' commit -m x"
bash -c "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=\$'core.hooks\\x50ath' GIT_CONFIG_VALUE_0=/dev/null git commit -m x"
bash -c 'git -c $'\''core.hooks\x50ath=/dev/null'\'' commit -m x'
NSEOF
  gj 'git commit -m "doc: explain core.hooksPath=/dev/null for reviewers"' 0 "lets a commit message that mentions the setting through"
  # environment forms: blocked for every subcommand, read-only ones too
  gj 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x' 2 "blocks the GIT_CONFIG_KEY_0 form on commit"
  gj "GIT_CONFIG_PARAMETERS=\"'core.hooksPath'='/dev/null'\" git push" 2 "blocks the GIT_CONFIG_PARAMETERS form on push"
  gj 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git fetch origin' 2 "blocks the GIT_CONFIG_KEY_0 form on fetch too (only the literal -c form is allowed)"
  gj 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooks\Path GIT_CONFIG_VALUE_0=/dev/null git commit -m x' 2 "blocks a split GIT_CONFIG_KEY_0 (backslash) on commit"
  gj 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="core.hooks"Path GIT_CONFIG_VALUE_0=/dev/null git commit -m x'  2 "blocks a split GIT_CONFIG_KEY_0 (quotes) on commit"
  gj 'export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null; git commit -m x' 2 "blocks an exported GIT_CONFIG_KEY_0 followed by commit"
  gj 'export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null; git fetch && git status' 2 "blocks an exported GIT_CONFIG_KEY_0 even with read-only commands"
  gj 'git config core.hooksPath /dev/null'                     2 "blocks setting core.hooksPath"
  gj 'git config --unset core.hooksPath'                       2 "blocks unsetting core.hooksPath"
  # commit messages are usually written as heredocs; their body is text, not a command
  gj "$(printf 'git commit -q -F - <<'"'"'EOF'"'"'\nWhy: the guard blocks --no-verify and SLICKRAILS_SKIP=1 now\nEOF')" 0 "lets a heredoc commit message that mentions --no-verify through"
  # Windows: jq hands the command back with \r\n line ends; the heredoc must still end at "EOF"
  make_crlf_jq "$WORK/crlfjq"
  printf '%s' "$(printf 'git commit -q -F - <<'"'"'EOF'"'"'\nWhy: mentions --no-verify\nEOF\ngit status')" \
    | jq -cRs '{tool_name:"Bash",tool_input:{command:.}}' | PATH="$WORK/crlfjq:$PATH" sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1
  GJ_RC=$?
  [ "$GJ_RC" -eq 0 ] && ok "bash-guard: a heredoc read through a jq that writes CRLF (Windows) still ends at EOF" \
    || fail "bash-guard: a heredoc read through a jq that writes CRLF (Windows) still ends at EOF (exit $GJ_RC)"
  gj "$(printf 'git commit -q -F - <<EOF\nmentions git push --no-verify\nEOF')"                                     0 "lets an unquoted-delimiter heredoc body through"
  gj "$(printf 'git commit -F - <<-'"'"'EOF'"'"'\n\tmentions --no-verify\n\tEOF')"                                    0 "lets an indented (<<-) heredoc body through"
  gj "$(printf 'git commit -F - <<'"'"'EOF'"'"'\nbody\nEOF\ngit push --no-verify')"                                   2 "still blocks a real --no-verify AFTER a heredoc"
  gj "$(printf 'git commit -m x <<<y\ngit push --no-verify')"                                                     2 "a here-string does not hide the next line"
  # heredoc scanning must follow the shell's quoting and terminator rules (Codex review of 91341ed)
  gj "$(printf 'echo "<<EOF"\ngit push --no-verify\nEOF')"                                    2 "a quoted <<EOF is no heredoc: the push --no-verify line after it is blocked"
  gj "$(printf "echo '<<EOF'\ngit push --no-verify\nEOF")"                                    2 "a single-quoted <<EOF is no heredoc either"
  gj "$(printf 'cat <<EOF\n EOF\nsee git push --force origin feat\nEOF')"                      0 "<<EOF is closed by EOF at column 0 only: an indented EOF stays inside the body"
  gj "$(printf 'cat <<-EOF\n  EOF\nsee git push --force origin feat\n\tEOF')"                  0 "<<- strips tabs only: a space-indented EOF stays inside the body"
  gj "$(printf 'cat <<A <<B\nbody a\nA\nsee git push --force origin feat\nB')"                  0 "two heredocs on one line: both bodies are skipped, in order"
  gj "$(printf '# <<EOF\ngit push --no-verify\nEOF')"                                          2 "a <<EOF inside a comment is no heredoc"
  gj "$(printf 'echo $((1<<3))\ngit push --no-verify\n3')"                                    2 "a shift operator is no heredoc"
  gj "$(printf 'git commit -F - <<EOF\nbody\nEOF\ngit status')"                                0 "an ordinary heredoc followed by git status passes"
  gj 'git status && echo --no-verify'                          0 "looks at one command segment only (git status && echo --no-verify)"
  gj 'git config core.hooksPath .githooks'                     0 "lets an agent point core.hooksPath back at .githooks"
  gj 'git config core.hooksPath'                               0 "lets reading core.hooksPath through"
  gj 'git config --get core.hooksPath && echo ok'              0 "lets --get core.hooksPath && ... through"
fi

# ---- the guard, round 2: destructive commands and the guardrail files themselves ----
new_repo guard-round2
# Commands that lose work or data are blocked; the human runs them (Claude Code: `! <command>`) or starts the session
# with SLICKRAILS_ALLOW_DESTRUCTIVE=1. Writes to the files that hold the guardrails (hook scripts, config.sh, .githooks,
# agent hook settings) are blocked too: an agent once edited the guard script right after it had been blocked.
if command -v jq >/dev/null 2>&1; then
  gj 'git reset --hard'                                        2 "blocks git reset --hard (uncommitted work is gone)"
  gj 'git reset --hard origin/main'                            2 "blocks git reset --hard <ref>"
  gj 'git reset --soft HEAD~1'                                 0 "lets git reset --soft through"
  gj 'git clean -fdx'                                          2 "blocks git clean -fdx"
  gj 'git clean -n'                                            0 "lets a dry-run git clean -n through"
  gj 'git push --force origin feat'                            2 "blocks git push --force (use --force-with-lease)"
  gj 'git push origin feat -f'                                 2 "blocks git push -f"
  gj 'git push --force-with-lease origin feat'                 0 "lets --force-with-lease on a feature branch through"
  gj 'git push --force-with-lease origin main'                 2 "blocks any forced push onto main"
  gj 'git push origin +main'                                   2 "blocks a +refspec onto main"
  gj 'git push -u origin feat'                                 0 "lets an ordinary push through"
  gj 'git checkout -- .'                                       2 "blocks git checkout -- . (discards every change)"
  gj 'git restore .'                                           2 "blocks git restore . (discards every change)"
  gj 'git restore --staged .'                                  0 "lets git restore --staged . (only unstages) through"
  # --worktree next to --staged discards the tree too (found by the real claude review, 2026-10-29)
  gj 'git restore --staged --worktree .'                       2 "blocks git restore --staged --worktree ."
  gj 'git restore -SW .'                                       2 "blocks git restore -SW ."
  gj 'git restore -S .'                                        0 "lets git restore -S . (only unstages) through"
  # the exemption belongs to the command that has the . (found by the real claude review, 2026-10-29)
  gj 'git restore --staged a.txt; git restore .'               2 "an unstage before it does not let a discarding restore . through"
  gj 'git restore -S a && git checkout .'                      2 "an unstage before it does not let a discarding checkout . through"
  gj 'git checkout -b feat'                                    0 "lets git checkout -b through"
  gj 'rm -rf /'                                                2 "blocks rm -rf /"
  gj 'rm -rf ~'                                                2 "blocks rm -rf ~"
  gj 'rm -rf "$HOME"'                                          2 "blocks rm -rf \"\$HOME\" (quoted)"
  # quotes around part of the target (found by the real claude review, 2026-11-02)
  gj 'rm -rf "$HOME"/'                                         2 "blocks rm -rf \"\$HOME\"/"
  gj 'rm -rf "$HOME"/*'                                        2 "blocks rm -rf \"\$HOME\"/*"
  gj 'rm -rf "${HOME}"'                                        2 "blocks rm -rf \"\${HOME}\""
  gj 'rm -rf "$HOME/project/dist"'                             0 "lets rm -rf of a folder inside \$HOME through"
  gj 'cd app && rm -fr .'                                      2 "blocks rm -fr . behind &&"
  gj 'sudo rm -r .git'                                         2 "blocks rm -r .git"
  gj 'rm -rf node_modules dist'                                0 "lets rm -rf of build folders through"
  gj 'git commit -m "never rm -rf / in scripts"'               0 "a commit message about rm -rf / is text"
  gj 'php artisan migrate:fresh --seed'                        2 "blocks artisan migrate:fresh"
  gj 'npx prisma migrate reset'                                2 "blocks prisma migrate reset"
  gj 'bin/rails db:drop'                                       2 "blocks rails db:drop"
  gj 'psql -c "DROP TABLE users"'                              2 "blocks DROP TABLE through psql"
  gj 'php artisan migrate'                                     0 "lets an ordinary migration through"
  gj 'psql -c "select 1"'                                      0 "lets an ordinary query through"
  # a ; inside quotes does not end the command (found by the real claude review, 2026-10-29)
  gj 'psql -c "BEGIN; DROP TABLE users"'                      2 "blocks DROP TABLE after another statement in the same quoted SQL"
  gj 'psql -c "select 1; select 2"'                           0 "lets two harmless statements in one quoted SQL through"
  gj 'echo "a;b" > .slickrails/config.sh'                     2 "a ; inside the quoted text does not hide the redirect onto config.sh"
  # each line of a multi-line call is its own command (found by the real claude review, 2026-10-29)
  gj "$(printf 'git push origin feat\nrm -f tmp.txt')"                                          0 "a push followed by rm -f on the next line is no forced push"
  gj "$(printf 'git checkout feat\nls .')"                                                     0 "a checkout followed by ls . on the next line discards nothing"
  gj "$(printf 'git commit -m x \\\n  --no-verify')"                                           2 "a --no-verify after a line continuation is still blocked"
  gj "$(printf 'git push origin feat \\\n  --force')"                                          2 "a --force after a line continuation is still blocked"
  printf '{"tool_name":"Bash","tool_input":{"command":"git reset --hard"}}' | env SLICKRAILS_ALLOW_DESTRUCTIVE=1 sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1
  [ $? -eq 0 ] && ok "bash-guard: SLICKRAILS_ALLOW_DESTRUCTIVE=1 (set by the human) allows a destructive command" \
    || fail "bash-guard: SLICKRAILS_ALLOW_DESTRUCTIVE=1 allows a destructive command"
  DG_MSG="$(printf '{"tool_name":"Bash","tool_input":{"command":"git reset --hard"}}' | sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"
  case "$DG_MSG" in *'! <command>'*) ok "bash-guard: the destructive-command message tells the human how to run it";; *) fail "bash-guard: the destructive-command message tells the human how to run it ($DG_MSG)";; esac
  # the guardrail files, through the shell
  gj 'rm .slickrails/bash-guard.sh'                            2 "blocks deleting the guard script"
  gj 'echo "exit 0" > .slickrails/session-check.sh'            2 "blocks overwriting the Stop gate by redirection"
  gj 'sed -i "" "s/CHECK_TEST=.*/CHECK_TEST=true/" ".slickrails/config.sh"' 2 "blocks sed -i on config.sh (quoted path)"
  gj 'cp /tmp/x .githooks/pre-push'                            2 "blocks copying over a git hook"
  gj 'printf "{}" > .claude/settings.local.json'               2 "blocks overwriting the local Claude settings"
  gj 'tee .codex/hooks.json < /dev/null'                       2 "blocks tee onto the Codex hooks file"
  gj 'cat .slickrails/config.sh'                               0 "lets reading config.sh through"
  gj 'sh .slickrails/session-check.sh'                         0 "lets running the Stop gate through"
  gj 'git diff .githooks/pre-push > /tmp/hook.diff'            0 "lets a diff of a hook into /tmp through"
  # Git can write guardrails without a shell redirect.
  gj 'git log --output=.githooks/pre-commit'                  2 "blocks git log output onto a hook"
  gj 'git diff --output=.slickrails/bash-guard.sh'            2 "blocks git diff output onto the guard"
  gj 'git show --stat --output "./.githooks/pre-commit"'      2 "blocks git show output using a quoted ./ target"
  gj 'git -C "My Repo" log -1 --output="/My Repo/.git//hooks/pre-commit"' 2 "blocks git output to a quoted absolute hook path"
  gj 'git -c core.hooksPath=/dev/null log --output=.githooks/pre-commit' 2 "blocks git output under the literal hooks-off override"
  gj 'git format-patch --stdout --output=.slickrails/config.sh -1' 2 "blocks format-patch output to a guardrail file"
  gj 'git archive -o .githooks/pre-commit HEAD'               2 "blocks git archive output onto a hook"
  gj 'git log --out=.githooks/pre-commit'                     2 "blocks a potential abbreviated Git output option"
  gj 'git archive --outp .githooks/pre-commit HEAD'           2 "blocks a potential abbreviated archive output option with a separate value"
  gj 'git reflog --output=.githooks/pre-commit'               2 "blocks output from the default reflog action"
  gj 'git status --output=.githooks/pre-commit'               2 "blocks a guardrail output option on any Git subcommand"
  gj 'git -C .githooks log --output=pre-commit'                2 "blocks output with a Git directory change"
  gj 'git --git-dir=.git reflog show --out pre-commit'        2 "blocks abbreviated output with an explicit git dir"
  gj 'git --work-tree .githooks log --o=/tmp/x'                2 "blocks abbreviated output with an explicit work tree"
  gj 'git log --output=.git'                                  2 "blocks output to the parent of .git/hooks"
  gj 'git log --output=./'                                    2 "blocks output to the repository root"
  GJ_HERE="$(pwd)"; new_repo guard-git-output
  mkdir -p examples/python/.githooks && touch examples/python/.githooks/pre-commit && git add examples/python || exit 1
  gj 'git log --output=examples/python'                       2 "blocks output to a directory containing tracked guardrails"
  cd "$GJ_HERE" || exit 1
  gj 'git -C .githooks log; git log --output=/tmp/x'          0 "allows Git output when only a different command changes directory"
  gj 'git checkout HEAD~1 -- .githooks/pre-commit'            2 "blocks checkout of a hook from a revision"
  gj 'git checkout -q HEAD~1 "./.githooks/pre-commit"'        2 "blocks checkout of a quoted hook path without --"
  gj 'git restore --source=HEAD~1 .slickrails/bash-guard.sh'  2 "blocks restoring the guard from a revision"
  gj 'git restore -q -s "HEAD~1" -- "./.codex/hooks.json"'    2 "blocks restore with a separate source value and quoted ./ target"
  gj 'git restore -sHEAD~1 .claude/settings.json'             2 "blocks restore with an attached short source value"
  gj 'git restore .githooks/pre-commit --source HEAD~1'       2 "blocks restore with a source option after the target"
  gj 'git checkout HEAD~1 -- .'                              2 "blocks revision checkout of dot as a guardrail write" "files that hold the guardrails"
  gj 'git checkout HEAD~1 -- ./'                             2 "blocks revision checkout of dot slash"
  gj "git checkout HEAD~1 -- '*'"                            2 "blocks revision checkout using a quoted wildcard"
  gj "git checkout HEAD~1 -- '.git*'"                        2 "blocks revision checkout using a guardrail-prefix wildcard"
  gj "git checkout HEAD~1 -- '.githook?'"                    2 "blocks revision checkout using a question-mark wildcard"
  gj "git checkout HEAD~1 -- '.[g]ithooks'"                  2 "blocks revision checkout using a character class"
  gj 'git checkout HEAD~1 -- :/'                             2 "blocks revision checkout of the top-level pathspec" "files that hold the guardrails"
  gj "git checkout HEAD~1 -- ':(top).githooks'"               2 "blocks revision checkout with top magic"
  gj "git restore --source HEAD~1 ':(glob)**'"               2 "blocks revision restore with glob magic"
  gj 'git restore --sou=HEAD~1 .githooks/pre-commit'          2 "blocks revision restore with an abbreviated source option"
  gj 'git checkout HEAD~1 -- .git'                           2 "blocks revision checkout of the parent of .git/hooks"
  gj "git -C \"$KIT_DIR\" checkout HEAD -- examples/python" 2 "blocks revision checkout of a parent of nested guardrails"
  gj 'git checkout HEAD~1 --pathspec-from-file=paths.txt'     2 "blocks revision checkout using a pathspec file"
  gj 'git restore -s HEAD~1 --pathspec-from-file -'            2 "blocks revision restore reading pathspecs from stdin"
  gj 'git -C .githooks checkout HEAD~1 -- pre-commit'         2 "blocks revision checkout with a Git directory change"
  gj 'git --git-dir .git restore -s HEAD~1 -- src/a.js'        2 "blocks revision restore with an explicit git dir"
  gj 'git --work-tree=.githooks checkout HEAD~1 -- pre-commit' 2 "blocks revision checkout with an explicit work tree"
  gj 'git checkout --no-overlay HEAD~1 -- examples/python'   2 "blocks no-overlay revision checkout of a directory"
  gj 'git restore -s HEAD~1 --no-overlay examples/python'    2 "blocks explicit no-overlay revision restore of a directory"
  gj 'git -C .githooks checkout -- pre-commit'                0 "allows checkout from the index with a Git directory change"
  # with -C every revision checkout or restore blocks, also a whole-tree switch or plain files (a known limit: what
  # git touches there cannot be followed without rebuilding the shell's and git's reading of the words)
  gj "git -C \"$KIT_DIR\" checkout --detach HEAD"           2 "blocks a whole-tree switch in another folder (-C, known limit)"
  gj "git -C \"$KIT_DIR\" checkout HEAD -- README.md CHANGELOG.md" 2 "blocks a revision checkout of two plain files in another folder (-C, known limit)"
  gj "git -C \"$KIT_DIR\" checkout HEAD -- README.md"         2 "blocks a revision checkout of a plain file in another folder (-C, known limit)"
  gj "git -C \"$KIT_DIR\" checkout HEAD -- .githooks/pre-push" 2 "blocks a revision checkout of a hook in another folder (-C)"
  gj "git -C \"$KIT_DIR/.githooks\" checkout HEAD -- pre-push" 2 "blocks a revision checkout of a hook from inside its folder (-C)"
  gj "git -C \"$KIT_DIR\" checkout HEAD -- \"$KIT_DIR\""      2 "blocks an absolute path in a relocated revision checkout"
  gj "git -C \"$KIT_DIR\" checkout no-such-rev -- README.md"  2 "blocks a relocated revision checkout it cannot list"
  gj 'cd src && git -C ../.githooks checkout HEAD~1 -- pre-commit' 2 "blocks a relative -C after a cd (another folder than the guard sees)"
  gj "yes | git -C \"$KIT_DIR\" checkout -p HEAD"             2 "blocks a relocated checkout in patch mode"
  gj "yes | git -C \"$KIT_DIR\" restore -p -s HEAD"           2 "blocks a relocated restore in patch mode"
  gj 'builtin cd .githooks && git -C . checkout HEAD~1 -- pre-commit' 2 "blocks a relocated checkout after builtin cd"
  # ...and where the shell or git reads the words differently than the listing: braces, a backslash, a path git takes
  # in any case, one word that is a file and no revision, or a path that lists nothing next to one that does
  gj "git -C \"$KIT_DIR\" checkout {HEAD,--,.githooks/pre-push}"  2 "blocks a relocated checkout hidden in braces (one word)"
  gj "git -C \"$KIT_DIR\" checkout HEAD -- {.githooks/pre-push,README.md} README.md" 2 "blocks hook paths in braces next to a plain file (-C)"
  gj "git -C \"$KIT_DIR\" checkout HEAD -- \\.githooks/pre-push README.md" 2 "blocks a backslash-escaped hook path next to a plain file (-C)"
  gj "git -C \"$KIT_DIR\" restore --source HEAD \\.githooks/pre-push README.md" 2 "blocks a backslash-escaped hook path in a restore (-C)"
  gj "GIT_ICASE_PATHSPECS=1 git -C \"$KIT_DIR\" checkout HEAD -- .GITHOOKS/pre-push README.md" 2 "blocks case-insensitive pathspecs in a relocated checkout"
  gj "git -C \"$KIT_DIR/.githooks\" checkout pre-push"           2 "blocks one word under -C that is a file and no revision (restore from the index)"
  gj "git -C \"$KIT_DIR\" checkout HEAD -- no-such-file README.md" 2 "blocks a relocated path that lists nothing, also next to one that does"
  gj 'git restore --no-overlay .githooks/pre-commit'          0 "allows explicit no-overlay restore from the index"
  # Fail-safe false blocks: the first positional path looks like a revision, and revision globs are rejected.
  gj 'git checkout .githooks/pre-commit .githooks/pre-push'    2 "blocks ambiguous checkout of two index paths"
  gj "git checkout HEAD -- 'tests/*.sh'"                      2 "blocks even an unrelated glob when checking out a revision"
  gj 'git log'                                               0 "lets a read-only git log through"
  gj 'git show HEAD:.githooks/pre-commit'                     0 "lets git show read a hook from a revision"
  gj 'git log --output=/tmp/x -- .githooks/pre-commit'        0 "lets git log write elsewhere while reading a hook"
  # a backslash is a pathspec special too (\. matches .), and GIT_DIR/GIT_WORK_TREE relocate git like -C (AI review on push)
  gj "git checkout HEAD~1 -- '\\.githooks/pre-commit'"            2 "blocks a revision checkout with a backslash in the pathspec"
  gj 'git restore -s HEAD~1 "\\.githooks/pre-commit"'             2 "blocks a revision restore with a backslash in the pathspec"
  gj 'GIT_DIR=/tmp/evil/.git GIT_WORK_TREE=.githooks git checkout HEAD -- pre-commit' 2 "blocks a revision checkout relocated by GIT_DIR/GIT_WORK_TREE"
  gj 'env GIT_WORK_TREE=.githooks git log --output=pre-commit'     2 "blocks output relocated by GIT_WORK_TREE through env"
  gj 'GIT_PAGER=cat git checkout HEAD~1 -- src/a.js'               0 "lets an unrelated variable in front of a revision checkout through"
  # the guard's own ls-files/ls-tree calls must not start a program the repo configures (core.fsmonitor)
  FM_R="$WORK/guard-fsmonitor"; mkdir -p "$FM_R/src" && (cd "$FM_R" && git init -q && echo a > src/a.js && git add . \
    && git -c user.name=t -c user.email=t@t commit -qm a && echo b > src/a.js && git -c user.name=t -c user.email=t@t commit -qam b \
    && printf '#!/bin/sh\ntouch "%s/fsmonitor-ran"\nexit 1\n' "$FM_R" > "$WORK/guard-fsmonitor.sh" && chmod +x "$WORK/guard-fsmonitor.sh" \
    && git config core.fsmonitor "$WORK/guard-fsmonitor.sh")
  printf '%s' 'git restore --source=HEAD~1 src/a.js' | jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}' \
    | (cd "$FM_R" && sh "$KIT_DIR/templates/bash-guard.sh") >/dev/null 2>&1
  if [ -e "$FM_R/fsmonitor-ran" ]; then fail "bash-guard: its git calls ran the repo's core.fsmonitor"
  else ok "bash-guard: its git calls run no core.fsmonitor from the repo config"; fi
  gj 'git log --output="/tmp/draft .githooks summary.log"'    0 "checks a quoted Git output destination as one path"
  gj 'git log -S --output=.githooks/pre-commit'              0 "lets git log use output-like text as a pickaxe value"
  gj 'git log -G --output=.githooks/pre-commit'              0 "lets git log use output-like text as a pickaxe regex"
  gj 'git log --grep="text --output=.githooks/pre-commit"'    0 "lets git log search for text mentioning an output option"
  gj 'git diff -- --output=.githooks/pre-commit'              0 "lets git diff treat --output after -- as a pathspec"
  gj 'git format-patch -o /tmp/patches -1'                    0 "lets format-patch write to a normal output directory"
  gj 'git checkout HEAD~1 -- src/a.js'                        0 "lets checkout of a normal file from a revision through"
  gj 'git checkout -b feature/x HEAD~1'                      0 "lets checkout create and switch to a branch"
  gj 'git checkout feature/x'                                0 "lets checkout switch branches"
  gj 'git checkout -- .githooks/pre-commit'                   0 "lets checkout restore a hook from the index"
  gj 'git restore .githooks/pre-commit'                       0 "lets restore take a hook from the index"
  gj 'git checkout --pathspec-from-file=paths.txt'            0 "lets checkout read index pathspecs from a file"
  gj 'git restore --pathspec-from-file -'                     0 "lets restore read index pathspecs from stdin"
  gj "git restore ':(top).githooks'"                         0 "lets restore use a magic pathspec against the index"
  gj 'git restore src/a.js'                                   0 "lets restore of a normal file through"
  gj 'git restore -s HEAD~1 -- src/a.js'                      0 "lets restore of a normal file from a revision through"
  gj 'git restore -- --source=HEAD~1 .githooks/pre-commit'    0 "lets restore treat --source after -- as a pathspec"
  gj 'git commit -m "fix: rm .slickrails/x was wrong"'         0 "a commit message naming a guardrail file is text"
  # a > inside quotes is text, a quoted redirect target is still a target (found by the real claude review, 2026-10-29)
  gj 'git commit -m "docs: never echo x > .slickrails/config.sh"' 0 "a commit message with a quoted > onto a guardrail file is text"
  gj 'echo x > "/My Repo/.slickrails/config.sh"'               2 "blocks a redirect onto a quoted guardrail path with a space"
  gj 'npm test 2>&1 | tee build.log'                           0 "2>&1 and a pipe are no redirect onto a guardrail file"
  gj 'echo x >> .slickrails/review-learnings.md'               0 "lets an agent append to the review learnings"
  # the folders that hold them, as a whole (found by the real claude review, 2026-10-29)
  gj 'rm -rf .slickrails'                                      2 "blocks deleting the whole .slickrails folder"
  gj 'mv .slickrails /tmp/x'                                   2 "blocks moving the .slickrails folder away"
  gj 'rm -rf ./.claude'                                        2 "blocks deleting the .claude folder"
  gj 'rm -r .codex/'                                           2 "blocks deleting the .codex folder"
  gj 'rm -rf .githooks'                                        2 "blocks deleting the .githooks folder"
  gj 'rm -rf .slickrails/*'                                    2 "blocks emptying .slickrails with a glob"
  gj 'rm -rf .claude/*'                                        2 "blocks emptying .claude with a glob"
  gj 'rm -f .slickrails/*.bak'                                 0 "lets a glob that hits no guardrail file through"
  gj 'cp review.md .claude/commands/'                          0 "lets an agent add a file elsewhere under .claude"
  gj 'ls -la .slickrails .claude'                              0 "lets listing the folders through"
  # git's default hook folder: one executable file there and the guard never switches core.hooksPath on in a fresh
  # clone, so the slickrails hooks stay off for good (found by the maintainer reading the guard, 2026-12-03)
  gj 'cp /tmp/x .git/hooks/pre-commit'                         2 "blocks copying a file into .git/hooks"
  gj 'printf "#!/bin/sh\nexit 0\n" > .git/hooks/post-checkout' 2 "blocks a redirect into .git/hooks"
  gj 'chmod +x .git/hooks/pre-commit'                          2 "blocks making a file in .git/hooks executable"
  gj 'rm -rf .git/hooks'                                       2 "blocks deleting the .git/hooks folder"
  gj 'tee "/My Repo/.git/hooks/pre-push" < /dev/null'          2 "blocks tee into .git/hooks under a path with a space"
  gj 'cat .git/hooks/pre-commit.sample'                        0 "lets reading a file in .git/hooks through"
  gj 'ls -la .git/hooks'                                       0 "lets listing .git/hooks through"
  gj 'git commit -m "fix: cp x .git/hooks/pre-commit was wrong"' 0 "a commit message naming .git/hooks is text"
  # the same folder spelled with // or /./ (review of PR #47, finding 4): the path is normalized before the match
  gj 'cp x .git//hooks/pre-commit'                             2 "blocks copying into .git//hooks"
  gj 'cp x .git/./hooks/pre-commit'                            2 "blocks copying into .git/./hooks"
  gj 'echo x > ./.git/.//hooks/pre-push'                       2 "blocks a redirect into .git/.//hooks"
  gj 'cp x .slickrails//bash-guard.sh'                         2 "blocks copying onto .slickrails//bash-guard.sh"
  gj 'cat .git//hooks/pre-commit.sample'                       0 "lets reading .git//hooks through"
  # where git keeps that folder when it is not ./.git/hooks: a separate git dir (GIT_DIR, --separate-git-dir)
  GH_HERE="$(pwd)"; rm -rf "$WORK/gh-sep" "$WORK/gh-sep.d"; git init -q --separate-git-dir "$WORK/gh-sep.d" "$WORK/gh-sep"
  cd "$WORK/gh-sep"; GH_D="$(git rev-parse --git-common-dir)"   # the spelling git gives (/var and /private/var on macOS)
  gj "cp /tmp/x $GH_D/hooks/pre-commit"               2 "blocks writing into the hook folder of a separate git dir"
  gj "echo x > '$GH_D/hooks/pre-push'"                2 "blocks a redirect into the hook folder of a separate git dir"
  gj "cat $GH_D/hooks/pre-commit.sample"              0 "lets reading the hook folder of a separate git dir through"
  gj "cp /tmp/x $GH_D/hooks-old/pre-commit"           0 "a folder that only starts like the hook folder is not it"
  # Git for Windows: git.exe prints the drive-letter spelling (D:/a/x/.git), the MSYS shell's pwd the other one
  # (/d/a/x/.git); cygpath -m turns the second into the first (windows CI of PR #47). A stand-in cygpath makes that
  # second spelling here: C: in front of the path.
  mkdir -p "$WORK/gh-cyg"; printf '#!/bin/sh\n[ "$1" = "-m" ] && printf "C:%%s\\n" "$2"\n' > "$WORK/gh-cyg/cygpath"
  chmod +x "$WORK/gh-cyg/cygpath"; GH_PATH="$PATH"; PATH="$WORK/gh-cyg:$PATH"; GH_DP="$(cd "$GH_D" && pwd -P)"
  gj "cp /tmp/x C:$GH_DP/hooks/pre-commit"            2 "blocks writing into a separate git dir's hook folder in the drive-letter spelling"
  gj "cat C:$GH_DP/hooks/pre-commit.sample"           0 "lets reading a separate git dir's hook folder in the drive-letter spelling through"
  # Windows paths ignore case: a lower-case drive letter is the same folder (SLI-334)
  gj "cp /tmp/x c:$GH_DP/hooks/pre-commit"            2 "blocks writing into a separate git dir's hook folder with a lower-case drive letter"
  gj "echo x > 'c:$GH_DP/hooks/pre-push'"             2 "blocks a redirect into a separate git dir's hook folder with a lower-case drive letter"
  gj "cat c:$GH_DP/hooks/pre-commit.sample"           0 "lets reading it with a lower-case drive letter through"
  GH_MIXED="c:$(printf '%s' "$GH_DP" | tr '[:lower:]' '[:upper:]')/HoOkS"
  gj "cp /tmp/x '$GH_MIXED/pre-commit'"              2 "blocks writing into a Windows hook path with mixed case"
  gj "echo x > '$GH_MIXED/pre-push'"                 2 "blocks a redirect into a Windows hook path with mixed case"
  gj "cp /tmp/x '${GH_MIXED}-old/pre-commit'"         0 "lets writing into a similarly named Windows folder through"
  PATH="$GH_PATH"
  cd "$GH_HERE"
  # the guardrail files, through the agent's own edit tools (Claude Code: Edit, Write, MultiEdit, NotebookEdit)
  ge() { # ge <tool> <path> <expected-exit> <description>
    jq -cn --arg t "$1" --arg p "$2" '{tool_name:$t,tool_input:{file_path:$p,content:"x"}}' | sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1
    GE_RC=$?
    if [ "$GE_RC" -eq "$3" ]; then ok "bash-guard: $4"; else fail "bash-guard: $4 (exit $GE_RC, wanted $3)"; fi
  }
  ge Edit  "/Users/x/My Repo/.slickrails/bash-guard.sh" 2 "Edit on the guard script (absolute path with a space) is blocked"
  ge Write ".slickrails/config.sh"                      2 "Write on config.sh is blocked"
  ge Write ".claude/settings.json"                      2 "Write on .claude/settings.json is blocked"
  ge MultiEdit "/r/.githooks/pre-commit"                2 "MultiEdit on a git hook is blocked"
  ge Write "/r/.git/hooks/pre-commit"                   2 "Write into .git/hooks is blocked"
  ge Write "/r/.git/./hooks/pre-commit"                 2 "Write into .git/./hooks is blocked"
  ge Edit  "/r/.git//hooks/pre-commit"                  2 "Edit in .git//hooks is blocked"
  GH_HERE="$(pwd)"; cd "$WORK/gh-sep"
  ge Write "$GH_D/hooks/pre-commit"            2 "Write into the hook folder of a separate git dir is blocked"
  PATH="$WORK/gh-cyg:$PATH"
  ge Write "C:$GH_DP/hooks/pre-commit"         2 "Write into a separate git dir's hook folder in the drive-letter spelling is blocked"
  ge Write "c:$GH_DP/hooks/pre-commit"         2 "Write into a separate git dir's hook folder with a lower-case drive letter is blocked"
  ge Write "$GH_MIXED/pre-commit"             2 "Write into a Windows hook path with mixed case is blocked"
  PATH="$GH_PATH"
  cd "$GH_HERE"
  ge Edit  "/r/src/app.ts"                              0 "Edit on ordinary code passes"
  ge Edit  "/r/.slickrails/rules.md"                    0 "Edit on the review rules passes (project-specific, meant to be edited)"
  ge Write "/r/templates/bash-guard.sh"                 0 "Write on a file that merely has a guard's name passes"
  printf '{"tool_name":"Write","tool_input":{"file_path":".slickrails/config.sh"}}' | env SLICKRAILS_ALLOW_BYPASS=1 sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1
  [ $? -eq 0 ] && ok "bash-guard: SLICKRAILS_ALLOW_BYPASS=1 allows editing the guardrail files" || fail "bash-guard: SLICKRAILS_ALLOW_BYPASS=1 allows editing the guardrail files"
fi

# ---- the guard, round 2, part 2: the command parser reads words as the shell does, run time ----
new_repo guard-round2-part2
if command -v jq >/dev/null 2>&1; then
  # The command parser reads a word the way the shell does (external review, 2026-12-10). A backslash outside quotes
  # keeps the next character (g\it is git), it does not drop it.
  gj 'git commit --no-\verify -m x'                            2 "a backslash inside --no-verify does not hide it"
  gj 'g\it push --force origin main'                           2 "a backslash inside the word git does not hide a forced push"
  gj 'r\m -rf .githooks'                                       2 "a backslash inside rm does not hide deleting .githooks"
  gj 'echo x > .githook\s/pre-push'                            2 "a backslash inside a redirect target does not hide .githooks"
  gj 'git push origin feat\; --force'                          2 "an escaped ; is part of a word, not the end of the command"
  gj 'echo a\ #; git push --no-verify'                         2 "a # after an escaped space starts no comment"
  gj "X=\\' rm -rf .githooks"                                  2 "an escaped ' in an assignment opens no quote that hides rm"
  gj 'X=a\"b rm -rf .slickrails'                               2 "an escaped \" in an assignment opens no quote that hides rm"
  gj "X=\\' /usr/bin/psql -c \"DROP TABLE users\""             2 "an escaped ' in an assignment does not hide DROP TABLE"
  gj "echo it\\'s done > notes.txt"                             0 "an escaped ' in an ordinary word passes"
  # quote removal is the same trick: --no-'verify' and 'git' are what the shell runs
  gj "git commit --no-'verify' -m x"                           2 "quotes inside --no-verify do not hide it"
  gj 'git commit "--no-verify" -m x'                           2 "a quoted --no-verify is still an option"
  gj "'git' push --force origin main"                          2 "a quoted command name git is still git"
  gj 'X=1 "git" reset --hard'                                  2 "a quoted git after an assignment is still git"
  # the same look, nothing to block: a backslash in a string or argument, an option-like text inside a message
  gj "printf 'a\\nb\\n' > notes.txt"                           0 "a backslash inside a quoted string passes"
  gj 'echo C:\\Users\\x > path.txt'                            0 "backslashes in an unquoted argument pass"
  gj "find . -name '*.tmp' -exec rm {} \\;"                    0 "find -exec rm {} \\; passes (no rm -r, no guardrail)"
  gj 'git commit -m "fix: escape \"--no-verify\" in docs"'     0 "a commit message that quotes --no-verify passes"
  gj 'git commit -m "--no-verify is blocked now"'              0 "a message with spaces that starts with -- is no option"
  gj 'echo \$HOME'                                             0 "an escaped \$ passes"
  # a heredoc delimiter is a whole shell word: EOF-1, E\OF and 'EO'F end where the shell ends them
  gj "$(printf 'cat <<EOF-1 >/dev/null\nEOF-1\ngit push --force origin main')"                 2 "a heredoc delimiter with a - does not hide the command after it"
  gj "$(printf 'cat <<E\\OF\nbody\nEOF\ngit push --no-verify')"                                2 "an escaped heredoc delimiter (E\\OF) ends at EOF"
  gj "$(printf "cat <<'EO'F\nbody\nEOF\ngit push --no-verify")"                               2 "a partly quoted heredoc delimiter ('EO'F) ends at EOF"
  gj "$(printf 'cat <<EOF.x\nbody\nEOF.x\ngit push --no-verify')"                              2 "a heredoc delimiter with a dot ends at its own line"
  # $'EOF' and $"EOF" end at EOF in bash; the escapes of $'..' cannot be read, so such a delimiter opens no heredoc
  gj "$(printf "cat <<\$'EOF' >/dev/null\nx\nEOF\ngit push --force origin main")"              2 "a \$'EOF' heredoc delimiter does not hide the command after it"
  gj "$(printf 'cat <<$"EOF" >/dev/null\nx\nEOF\ngit push --force origin main')"                2 "a \$\"EOF\" heredoc delimiter does not hide the command after it"
  # bash reads $( ), ${ } and backticks in a delimiter as one unit of the word: such a delimiter opens no heredoc either
  gj "$(printf 'cat <<$(x) >/dev/null\nbody\n$(x)\ngit push --force origin main')"              2 "a \$(x) heredoc delimiter does not hide the command after it"
  gj "$(printf 'cat <<`a b` >/dev/null\nbody\n`a b`\ngit push --force origin main')"            2 "a backtick heredoc delimiter does not hide the command after it"
  gj "$(printf 'cat <<${x:-a b} >/dev/null\nbody\n${x:-a b}\ngit push --force origin main')"    2 "a \${x:-a b} heredoc delimiter does not hide the command after it"
  gj "$(printf 'cat <<"$(echo ")")" >/dev/null\nbody\n$(echo ")")\ngit push --force origin main')" 2 "a \$( ) inside a double-quoted delimiter does not hide the command after it"
  # the body starts after the whole command line: a line that goes on (\ or an open quote) is still command
  gj "$(printf 'cat <<EOF >/dev/null \\\n; git push --force origin main\nbody\nEOF')"              2 "a heredoc line continued with \\ does not hide the next line"
  gj "$(printf 'cat <<EOF >/dev/null "a\nb"; git push --force origin main\nbody\nEOF')"             2 "a heredoc line with an open quote does not hide the rest of the command"
  gj "$(printf 'git commit -F - <<EOF \\\n  -q\nbody with --no-verify\nEOF')"                      0 "a continued heredoc line still keeps its body text"
  gj "$(printf 'echo $[1<<3]\ngit push --no-verify\n3]')"                                     2 "a shift inside \$[ ] is no heredoc"
  gj "$(printf '(( x = 1<<3 ))\ngit push --no-verify\n3')"                                     2 "a shift inside (( )) is no heredoc"
  gj "$(printf 'echo $[ a[1] << 3 ]\ngit push --force origin main\n3')"                         2 "an array index inside \$[ ] does not end it: the shift after it is no heredoc"
  gj "$(printf 'echo ${x:-${y:-a}<<EOF}\ngit push --force origin main\nEOF')"                   2 "a nested \${ } does not end the outer one: << after it is no heredoc"
  gj "$(printf 'echo ${x:-<<EOF}\ngit push --no-verify\nEOF')"                                 2 "<< inside \${ } is no heredoc"
  gj "$(printf 'git commit -F - <<END-OF-MSG\nmentions rm -rf .githooks and --no-verify\nEND-OF-MSG\ngit status')" 0 "a heredoc body with rm and --no-verify under a delimiter with - passes"
  gj "$(printf "cat <<'EOF-1' > notes.md\nsee git push --force origin feat\nEOF-1")"           0 "a quoted delimiter with - keeps its body text"
  gj "$(printf 'git commit -F - <<"EOF"\nWhy: git push --force was wrong\nEOF')"               0 "a double-quoted delimiter keeps its body text"
  gj "$(printf 'git commit -m "$(cat <<'"'"'EOF'"'"'\nmentions --no-verify\nEOF\n)"')"         0 "a heredoc inside \$( ) in a commit message passes"
  # >| (write even with noclobber) and >& are redirects: the word after them is the target
  gj "printf 'exit 0' >| .githooks/pre-push"                   2 "blocks a >| redirect onto a git hook"
  gj 'echo x >| .slickrails/config.sh'                         2 "blocks a >| redirect onto config.sh"
  gj 'echo x >& .githooks/pre-push'                            2 "blocks a >& redirect onto a git hook"
  gj 'git push origin feat >| push.log --force'                2 "a >| does not end the command: --force after it is blocked"
  gj 'git push origin feat 2>&1 --force'                       2 "a 2>&1 does not end the command: --force after it is blocked"
  gj 'ls >| listing.txt'                                       0 "a >| onto an ordinary file passes"
  gj 'echo x >&2'                                              0 "a >&2 passes"
  gj 'npm test 2>&1 | grep .githooks'                          0 "a pipe into grep that names .githooks passes"
  # the command name with a path or in quotes is the same command
  gj '/bin/rm -rf .githooks'                                   2 "blocks /bin/rm on .githooks"
  gj "'rm' -rf .slickrails"                                    2 "blocks a quoted 'rm' on .slickrails"
  gj "r''m -rf .githooks"                                      2 "blocks an rm split by empty quotes"
  gj "rm -rf .git''hooks"                                      2 "blocks a .githooks split by empty quotes"
  gj 'echo x > .git""hooks/pre-push'                           2 "blocks a redirect target split by empty quotes"
  gj "/usr/bin/sed -i '' 's/.*/exit 0/' .githooks/pre-push"    2 "blocks /usr/bin/sed -i on a git hook"
  gj '/usr/bin/env rm -rf .githooks'                           2 "blocks rm behind /usr/bin/env"
  gj 'if rm -rf .githooks; then :; fi'                         2 "blocks rm after if"
  gj '/bin/rm -rf .git'                                        2 "blocks /bin/rm -rf .git"
  gj "'rm' -rf ~"                                              2 "blocks a quoted rm -rf ~"
  gj '/usr/bin/psql -c "DROP TABLE users;"'                    2 "blocks DROP TABLE through /usr/bin/psql"
  gj '"/usr/local/bin/dropdb" app'                             2 "blocks dropdb by its full path"
  gj '/bin/ls -la .githooks'                                   0 "/bin/ls on .githooks passes"
  gj "'cat' .githooks/pre-push"                                0 "a quoted cat of a git hook passes"
  gj '/usr/bin/psql -c "select 1"'                             0 "an ordinary query through /usr/bin/psql passes"
  gj '/bin/rm -f tmp.txt'                                      0 "/bin/rm on an ordinary file passes"
  gj '/usr/local/bin/my-rm -rf .git'                           0 "a command that only ends in rm is not rm"
  # the index of an array assignment is arithmetic in bash: a << in it is a shift, the lines after it run
  gj "$(printf 'a[1<<2]=5\ngit push --force origin main\n2]=5')"                                2 "a << inside an array index is no heredoc: a forced push after it is blocked"
  gj "$(printf 'a[1<<2]=5\ngit commit --no-verify -m x\n2]=5')"                                 2 "a << inside an array index is no heredoc: --no-verify after it is blocked"
  gj "$(printf 'a=(1 2); a[1<<2]=5\nrm -rf .githooks\n2]=5')"                                   2 "a << inside an array index is no heredoc: deleting .githooks after it is blocked"
  gj "$(printf '[ -f notes.md ] && cat <<EOF > notes.md\nsee git push --force origin feat\nEOF')" 0 "a heredoc after a closed [ ] still keeps its body text"
  gj "$(printf 'a[i<<j]=5\ngit push --force origin main\nj]=5')"                                2 "a << with a word inside an array index is no heredoc either"
  gj "$(printf "echo [ ; cat <<EOF >/dev/null\ndon't\nEOF\ngit push --force origin main")"     2 "a [ in an argument is no index: the heredoc after it still ends at EOF"
  # the list of an array assignment holds no heredoc (bash and zsh)
  gj "$(printf 'a=(x<<y)\ngit push --force origin main\ny)')"                                   2 "a << inside an array list is no heredoc: a forced push after it is blocked"
  # a heredoc inside \$( ) or <( ) that closes on the same line takes no body from the lines after it
  gj "$(printf 'x=$(cat <<b)\ngit push --force origin main\nb')"                                2 "a heredoc inside a one-line \$( ) does not hide the next line"
  gj "$(printf 'x=$(echo ")"; cat <<b)\ngit push --force origin main\nb')"                      2 "a quoted ) inside \$( ) does not end it early"
  gj "$(printf 'cat <(cat <<b)\ngit commit --no-verify -m x\nb')"                               2 "a heredoc inside a one-line <( ) does not hide the next line"
  gj "$(printf "x=\$(cat <<'EOF'\nmsg about --no-verify, don't\nEOF\n)")"                       0 "a heredoc inside a \$( ) over several lines keeps its body text"
  # zsh reads no heredoc inside ( ) or { } in an argument word that closes on the same line
  gj "$(printf 'echo x(a<<b)\ngit push --force origin main\nb)')"                               2 "zsh: a << inside x( ) is no heredoc"
  gj "$(printf 'echo {a <<b}\ngit push --force origin main\nb}')"                               2 "zsh: a << inside { } in an argument is no heredoc"
  gj "$(printf 'f(){ :; }; x={1<<2}\ngit push --force origin main\n2}')"                        2 "zsh: a << inside { } in an assignment is no heredoc"
  gj "$(printf '{ cat <<EOF; } > notes.md\nsee git push --force\nEOF')"                         0 "a heredoc in a brace group keeps its body text"
  gj "$(printf '( cat <<EOF ) > notes.md\nsee git push --force\nEOF')"                          0 "a heredoc in a one-line subshell keeps its body text"
  # inside $'..' an escaped quote is a character of the text, it does not close the quote
  gj "echo \$'a\\'b' && git push --force origin main #'"       2 "an escaped ' inside \$'..' does not hide a forced push after it"
  gj "echo \$'\\'' ; git commit --no-verify -m x #'"           2 "an escaped ' inside \$'..' does not hide --no-verify after it"
  gj "echo \$'a\\'b' && /bin/rm -rf .githooks #'"              2 "an escaped ' inside \$'..' does not hide deleting .githooks"
  gj "echo \$'x\\'y' > .githooks/pre-push #'"                  2 "an escaped ' inside \$'..' does not hide a redirect onto a git hook"
  gj "X=\$'a\\'b' rm -rf .githooks"                            2 "an escaped ' inside \$'..' in an assignment does not hide rm"
  gj "echo \$'it\\'s done' > notes.txt"                        0 "an escaped ' inside \$'..' in an ordinary text passes"
  # only an odd run of $ in front of ' opens $'..': $$ is the process ID, and an escaped \$ is a plain $
  gj "echo \$\$'a\\' && git push --force origin main #'"       2 "\$\$'..' is the process ID and a plain quote: a forced push after it is blocked"
  gj "x=\$\$'a\\' ; git commit --no-verify -m x #'"            2 "\$\$'..' in an assignment does not hide --no-verify after it"
  gj "echo \$\$\$'a\\'b' && git push --force origin main #'"   2 "\$\$\$'..' opens \$'..': its escaped ' does not hide a forced push"
  gj "echo \\\$'a\\' && git push --force origin main #'"       2 "an escaped \\\$ before a quote opens a plain quote: a forced push after it is blocked"
  gj "echo \\\$\$'a\\'b' && git push --force origin main #'"   2 "an escaped \\\$ followed by \$'..' still opens \$'..'"
  gj "echo \$\$'x' > pid.txt"                                  0 "\$\$ before a plain quote in an ordinary command passes"
  # zsh writes with >! (and >>!, &>!) like >|, even with noclobber
  gj 'echo x >! .githooks/pre-push'                            2 "blocks a zsh >! redirect onto a git hook"
  gj 'echo x >!.githooks/pre-push'                             2 "blocks a zsh >! redirect without a blank onto a git hook"
  gj 'echo x >>! .githooks/pre-push'                           2 "blocks a zsh >>! redirect onto a git hook"
  gj 'echo x &>! .slickrails/config.sh'                        2 "blocks a zsh &>! redirect onto config.sh"
  gj 'ls >! listing.txt'                                       0 "a zsh >! onto an ordinary file passes"
  # zsh expands =rm to the full path of rm: the same command as /bin/rm
  gj '=rm -rf .githooks'                                       2 "blocks the zsh =rm on .githooks"
  gj '=rm -f tmp.txt'                                          0 "the zsh =rm on an ordinary file passes"
  # bash: time and its options (-p, --) keep the command position, so a[1<<2]=5 after them is an assignment, no heredoc
  for GJ_P in 'git reset --hard' 'git clean -fdx' 'rm -rf ~' 'git push --force origin feature' 'git checkout -- .' \
           'psql -c "DROP TABLE users"' 'npx prisma migrate reset'; do
    gj "$(printf 'time -p a[1<<2]=5\n%s\n2]=5' "$GJ_P")"                                         2 "time -p a[1<<2]=5 is no heredoc: $GJ_P after it is blocked"
    gj "$(printf 'echo ` a[1<<2]=5 `\n%s\n2]=5' "$GJ_P")"                                      2 "a backtick starts a command: \` a[1<<2]=5 \` is no heredoc, $GJ_P after it is blocked"
  done
  # (nice git ... is a command only the full checks see: the safety net reads a line from its command name on)
  gj "$(printf 'time -p a[1<<2]=5\nnice git reset --hard\n2]=5')"                                2 "time -p a[1<<2]=5 hides no line from the full checks"
  gj "$(printf 'time -p -- a[1<<2]=5\nnice git reset --hard\n2]=5')"                             2 "time -p -- a[1<<2]=5 hides no line from the full checks"
  gj "$(printf 'time -p x=1 a[1<<2]=5\nnice git reset --hard\n2]=5')"                            2 "time -p x=1 a[1<<2]=5 hides no line from the full checks"
  gj "$(printf 'echo ` a[1<<2]=5 `\nnice git reset --hard\n2]=5')"                             2 "\` a[1<<2]=5 \` hides no line from the full checks"
  gj "$(printf 'echo `a[1<<2]=5;`\nnice git reset --hard\n2]=5')"                               2 "\`a[1<<2]=5;\` hides no line from the full checks"
  gj "$(printf 'x=`echo a` a[1<<2]=5\nnice git reset --hard\n2]=5')"                            2 "after a closed backtick the outer command position holds: a[1<<2]=5 is no heredoc"
  gj "$(printf 'function f { a[1<<2]=5; }\nnice git reset --hard\n2]=5')"                       2 "the { after function NAME starts a command: a[1<<2]=5 in it is no heredoc"
  gj "$(printf 'coproc a[1<<2]=5\nnice git reset --hard\n2]=5')"                                2 "coproc starts a command: a[1<<2]=5 after it is no heredoc"
  gj 'time -p npm test'                                        0 "time -p in front of an ordinary command passes"
  gj "$(printf 'echo `date` > stamp.txt; cat <<EOF > notes.md\nsee git reset --hard\nEOF')"     0 "a heredoc after a closed backtick keeps its body text"
  # safety net: lines read as a heredoc body still go through the critical checks, so a delimiter read wrong hides
  # none of them (zsh ends the $( ) at the case pattern's ) and reads no heredoc in [[ a<<y ]])
  gj "$(printf 'x=$(case x in a) cat <<b;; esac)\ngit push --force origin main\nb;; esac)')"   2 "safety net: a forced push onto main inside a misread heredoc is blocked" "write it to a file"
  gj "$(printf '[[ a<<y ]]\ngit commit --no-verify -m x\ny ]]')"                               2 "safety net: --no-verify inside a misread heredoc is blocked"
  gj "$(printf '[[ a<<y ]]\nSLICKRAILS_SKIP=1 git push\ny ]]')"                                2 "safety net: SLICKRAILS_SKIP inside a misread heredoc is blocked"
  gj "$(printf '[[ a<<y ]]\nrm -rf .githooks\ny ]]')"                                          2 "safety net: deleting .githooks inside a misread heredoc is blocked"
  gj "$(printf '[[ a<<y ]]\necho x > .git/config\ny ]]')"                                      2 "safety net: writing .git/config inside a misread heredoc is blocked"
  gj "$(printf '[[ a<<y ]]\ngit config core.hooksPath /tmp/h\ny ]]')"                          2 "safety net: redirecting core.hooksPath inside a misread heredoc is blocked"
  gj "$(printf 'cat <<EOF > notes.md\ngit push --no-verify\nEOF')"                              2 "safety net: a body line that is itself a --no-verify command is blocked (use a file)" "write it to a file"
  gj "$(printf "cat <<'EOF' > notes.md\nrm -rf .githooks\nEOF")"                                2 "safety net: a body line that is itself rm on .githooks is blocked (use a file)"
  gj "$(printf "git commit -F - <<'EOF'\nWhy: git push --force onto main was wrong, so was --no-verify\nEOF")" 0 "safety net: a heredoc body of prose that mentions the commands passes"
  gj "$(printf 'cat <<EOF > notes.md\nRun the tests, then push.\nEOF')"                         0 "safety net: a harmless heredoc body passes"
  gj "$(printf 'git commit -F - <<EOF\nfix: stop the forced push\n\nWhy: git push --force origin feat was the old way\nEOF')" 0 "safety net: prose about a forced push onto another branch passes"
  # the net reads the bodies with the destructive checks too: a delimiter read wrong hides none of them either
  gj "$(printf 'cat <<EOF > notes.md\ngit reset --hard\nEOF')"                                  2 "safety net: a body line that is itself git reset --hard is blocked (use a file)" "write it to a file"
  gj "$(printf 'cat <<EOF > notes.md\ngit push --force origin feat\nEOF')"                      2 "safety net: a body line that is itself a forced push onto a branch is blocked"
  gj "$(printf 'cat <<EOF > notes.md\necho done; rm -rf ~\nEOF')"                               2 "safety net: rm -rf ~ after a ; in a body line is blocked"
  gj "$(printf "cat <<'EOF' > notes.md\npsql -c 'DROP TABLE users'\nEOF")"                       2 "safety net: a body line that is itself DROP TABLE through psql is blocked"
  gj "$(printf 'cat <<EOF > notes.md\nnpx prisma migrate reset\nEOF')"                          2 "safety net: a body line that is itself a database reset is blocked"
  gj "$(printf "git commit -F - <<'EOF'\nWhy: git reset --hard lost work, so did git clean -fdx\nEOF")" 0 "safety net: prose that mentions the destructive commands passes"
  gj "$(printf "git commit -F - <<'EOF'\nfix: keep the data\n\nThe old script ran prisma migrate reset and DROP TABLE users.\nEOF")" 0 "safety net: prose that mentions a database reset passes"
  gj "$(printf "cat <<'EOF' > tool.py\nimport os\nprint(os.getcwd())\nEOF")"                    0 "safety net: a code body without such commands passes"
  # each kind has its own way out: SLICKRAILS_ALLOW_BYPASS lets only the bypass through, SLICKRAILS_ALLOW_DESTRUCTIVE
  # only the destructive commands; a body (or a command line) with both is checked for both
  gje() { # gje <VAR=1> <command-text> <expected-exit> <description>
    GJ_OUT="$(printf '%s' "$2" | jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}' | env "$1" sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"
    GJ_RC=$?
    if [ "$GJ_RC" -eq "$3" ]; then ok "bash-guard: $4"; else fail "bash-guard: $4 (exit $GJ_RC, wanted $3): $GJ_OUT"; fi
  }
  gje SLICKRAILS_ALLOW_BYPASS=1 "$(printf 'x=$(case x in a) cat <<b;; esac)\ngit commit --no-verify -m x\ngit reset --hard\nb;; esac)')" 2 "safety net: ALLOW_BYPASS lets --no-verify in a misread body through, not git reset --hard after it"
  gje SLICKRAILS_ALLOW_BYPASS=1 "$(printf 'cat <<EOF > notes.md\ngit commit --no-verify -m x\ngit reset --hard\nEOF')"              2 "safety net: ALLOW_BYPASS does not let git reset --hard after --no-verify in a body through"
  gje SLICKRAILS_ALLOW_BYPASS=1 "$(printf 'cat <<EOF > notes.md\nSLICKRAILS_SKIP=1 git status\ngit push --force origin main\nEOF')"   2 "safety net: ALLOW_BYPASS does not let a forced push onto main after SLICKRAILS_SKIP in a body through"
  gje SLICKRAILS_ALLOW_DESTRUCTIVE=1 "$(printf 'cat <<EOF > notes.md\ngit reset --hard\ngit commit --no-verify -m x\nEOF')"         2 "safety net: ALLOW_DESTRUCTIVE does not let --no-verify after git reset --hard in a body through"
  gje SLICKRAILS_ALLOW_DESTRUCTIVE=1 "$(printf 'cat <<EOF > notes.md\ngit push --force origin main\nrm -rf .githooks\nEOF')"         2 "safety net: ALLOW_DESTRUCTIVE does not let deleting .githooks after a forced push onto main in a body through"
  gje SLICKRAILS_ALLOW_BYPASS=1 "$(printf 'cat <<EOF > notes.md\ngit commit --no-verify -m x\nEOF')"                                 0 "safety net: ALLOW_BYPASS lets a body with only --no-verify through"
  gje SLICKRAILS_ALLOW_DESTRUCTIVE=1 "$(printf 'cat <<EOF > notes.md\ngit reset --hard\nEOF')"                                       0 "safety net: ALLOW_DESTRUCTIVE lets a body with only git reset --hard through"
  gje SLICKRAILS_ALLOW_BYPASS=1 'git commit --no-verify -m x; git reset --hard'           2 "ALLOW_BYPASS does not let git reset --hard after --no-verify on one line through"
  gje SLICKRAILS_ALLOW_DESTRUCTIVE=1 'git reset --hard; git commit --no-verify -m x'      2 "ALLOW_DESTRUCTIVE does not let --no-verify after git reset --hard on one line through"
  # Two passes: the guard blocks when the new scan blocks or when the scan of release 1.9.0 blocks. Where the two
  # scans read a heredoc differently, the lines one of them hides the other one sees.
  # The replay of every command 1.9.0 blocks has two sections of its own, right after this one.
  # where the scan reads an index and the shell a heredoc (zsh: time takes no options, coproc and ( ) read << in
  # a[..] as a heredoc; bash 3.2: no coproc, -p after time -- is the command name), an apostrophe in the body must not
  # hide the commands after the terminator
  for GJ_P in 'git push --force origin main' 'git commit --no-verify -m x' 'rm -rf .githooks' 'git reset --hard'; do
    gj "$(printf "time -p a[1<<X ]=5\ndon't\nX\n%s" "$GJ_P")"                                   2 "zsh: time -p a[1<<X ]=5 is a heredoc, $GJ_P after its end is blocked"
  done
  gj "$(printf "coproc a[1<<X ]=5\ndon't\nX\ngit push --force origin main")"                   2 "zsh and bash 3.2: coproc a[1<<X ]=5 is a heredoc, a forced push after its end is blocked"
  gj "$(printf "time -- -p a[1<<X ]=5\ndon't\nX\ngit commit --no-verify -m x")"                2 "bash 3.2 and zsh: -p after time -- is the command, --no-verify after the heredoc is blocked"
  gj "$(printf "( a[1<<X ]=5 )\ndon't\nX\ngit commit --no-verify -m x")"                       2 "zsh: ( a[1<<X ]=5 ) is a heredoc, --no-verify after its end is blocked"
  # zsh reads no heredoc in [[ ]] or in declare a=(..) across lines: the lines after them are commands, wrappers and
  # backticks included
  for GJ_P in 'nice git push --force origin main' 'nice git commit --no-verify -m x' 'timeout 9 git push --force origin main' \
              'nice git reset --hard' 'echo `git reset --hard`'; do
    gj "$(printf '[[ x == y<<2 ]]\n%s' "$GJ_P")"                                                2 "zsh: [[ x == y<<2 ]] holds no heredoc, $GJ_P after it is blocked"
  done
  gj "$(printf 'declare a=(x<<2\ny)\nnice git commit --no-verify -m x')"                       2 "zsh: declare a=(x<<2 over two lines holds no heredoc, --no-verify after it is blocked"
  # Run time: a hook that runs past its timeout (10 s in templates/claude-settings.json) does not block, the command
  # runs. So a command over 32768 bytes is blocked before any scan, with a note (fail-closed), and what 1.9.0 blocks is
  # decided next, before the new scan and the safety net. The bounds are loose on purpose (Windows runners are slow).
  gt() { # gt <command-text> <expected-exit> <max-seconds> <description> [required message text] [VAR=1 ...]
    GT_C="$1"; GT_X="$2"; GT_S="$3"; GT_D="$4"; GT_M="${5:-}"; shift 4; [ $# -gt 0 ] && shift
    GT_T0="$(date +%s)"
    GT_OUT="$(printf '%s' "$GT_C" | jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}' | env "$@" sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"
    GT_RC=$?; GT_T=$(( $(date +%s) - GT_T0 ))
    case "$GT_OUT" in *"$GT_M"*) GT_MSG_OK=1;; *) GT_MSG_OK=0;; esac
    if [ "$GT_RC" -eq "$GT_X" ] && [ "$GT_MSG_OK" -eq 1 ] && [ "$GT_T" -lt "$GT_S" ]; then ok "bash-guard: $GT_D"
    else fail "bash-guard: $GT_D (exit $GT_RC, wanted $GT_X; ${GT_T} s, limit $GT_S s): $(printf '%s' "$GT_OUT" | head -5)"; fi
  }
  # prose with what the scan looks at: an index, quotes, brackets, a backtick
  GT_PROSE="$(awk -v n=3000 'BEGIN { for (i = 1; i <= n; i++) printf "Line %d: the guard reads a[i] and \"quotes\" and (parens) here, then more prose follows; see `code`.\n", i }')"
  GT_DOC="$(printf "cat <<'EOF' > notes.md\n%s\nEOF" "$GT_PROSE")"
  gt "$(printf "%s\ntime -p a[1<<X ]=5\ndon't\nX\ngit push --force origin main" "$GT_DOC")" 2 10 "a 3000-line heredoc and a row only 1.9.0 reads right: blocked within the hook timeout"
  gt "$(printf '%s\ngit push --force origin main' "$GT_DOC")"                       2 10 "a 3000-line heredoc and a forced push onto main: blocked within the hook timeout"
  gt "$GT_DOC"                                                                       2 5 "a 3000-line heredoc (293 KB) is too large for the check: blocked, with the way out" "too large for the check"
  gt "$(printf "cat <<'EOF' > notes.md\n%s\nEOF" "$(printf '%s\n' "$GT_PROSE" | sed -n '1,300s/ here, then.*//p')")" 0 8 "a 300-line heredoc of prose passes, quickly"
  # the limit: 32768 bytes of command pass, one more is blocked, and no way out lifts it (the human runs it: ! <command>)
  GT_32K="$(awk 'BEGIN { s = ": "; while (length(s) < 32768) s = s "x"; printf "%s", s }')"
  gt "$GT_32K"                                                                       0 8 "a command of exactly 32768 bytes is checked and passes"
  gt "${GT_32K}y"                                                                    2 5 "a command of 32769 bytes is blocked as too large" "write the content to a file"
  gt "${GT_32K}y"                                                                    2 5 "the size limit holds with both ways out set" "too large for the check" SLICKRAILS_ALLOW_BYPASS=1 SLICKRAILS_ALLOW_DESTRUCTIVE=1
  # the limit comes before the 1.9.0 pass: that pass grows faster than the size on some shapes (100 KB of a[1<<2]=5 on
  # one line take it about 14 s, past the hook timeout, on 1.9.0 too), so a command over the limit never reaches it
  GT_IDX="$(awk 'BEGIN { s = ""; while (length(s) < 102400) s = s "a[1<<2]=5 "; printf "%s", s }')"
  gt "$(printf '%s\nrm -rf .githooks' "$GT_IDX")"                                     2 5 "100 KB of a[1<<2]=5 and a deletion of .githooks: blocked as too large before the 1.9.0 pass" "too large for the check"
  # shapes whose reading grew with the square of the line: nested $( on one line (each one looked for its own ")")
  gt "echo $(awk 'BEGIN { for (i = 0; i < 4096; i++) printf "$%c", 40 }')"           0 10 "8 KB of nested \$( on one line is read in time"
  gt "$(awk 'BEGIN { for (i = 0; i < 15000; i++) printf "a["; printf "=1" }')"       0 10 "30 KB of a[ on one line is read in time"
  # The package check may take up to 7 s (its budget) and the new scan and the net up to about 2.3 s: one after the
  # other they can pass the hook timeout of 10 s on a slow machine, and a hook that times out does not block. So the
  # package check runs in the background while the new scan reads, and the guard waits for it before it decides:
  # its verdict comes first, as before. The package check is a stub next to a copy of the guard; the slow new scan is
  # an awk on PATH that sleeps 3 s once, at its first call after the package check started.
  DS="$WORK/depstub"; mkdir -p "$DS/bin" "$DS/path"; cp "$KIT_DIR/templates/bash-guard.sh" "$DS/bin/guard.sh"
  DS_AWK="$(command -v awk)"
  printf '#!/bin/sh\nif [ -f "%s/started" ] && mkdir "%s/slept" 2>/dev/null; then sleep 3; fi\nexec "%s" "$@"\n' "$DS" "$DS" "$DS_AWK" > "$DS/path/awk"
  chmod +x "$DS/path/awk"
  DS_PWD="$(pwd)"; new_repo depstub-repo
  # the time in milliseconds: whole seconds read 4.1 s and 5.0 s alike (perl ships with macOS, Linux and Git for Windows;
  # without it, whole seconds). Each call prints its time, so a slow runner shows how close it came to the limit.
  ds_ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000' 2>/dev/null || printf '%s000\n' "$(date +%s)"; }
  ds() { # ds <stub body> <command-text> <expected-exit> <max-seconds> <description> [PATH prefix]
    printf '#!/bin/sh\n: > "%s/started"\n%s\n' "$DS" "$1" > "$DS/bin/dep-check.sh"
    rm -rf "$DS/started" "$DS/slept" "$DS/stub.pid" "$DS/sleep.pid"
    DS_T0="$(ds_ms)"
    printf '%s' "$2" | jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}' \
      | env PATH="${6:+$6:}$PATH" sh "$DS/bin/guard.sh" >"$DS/so" 2>"$DS/se"
    DS_RC=$?; DS_T=$(( $(ds_ms) - DS_T0 ))
    printf 'TIME  bash-guard: %s: %d ms (limit %d s)\n' "$5" "$DS_T" "$4"
    if [ "$DS_RC" -eq "$3" ] && [ "$DS_T" -lt $(( $4 * 1000 )) ]; then ok "bash-guard: $5"
    else fail "bash-guard: $5 (exit $DS_RC, wanted $3; ${DS_T} ms, limit $4 s): $(head -3 "$DS/se" | tr '\n' ' ')"; fi
  }
  DS_NEW="$(printf 'npm install lodash\ncat <<EOF-1\nx\nEOF-1\ngit push --force origin main')"   # only the new scan reads the push
  # side by side, proven in the same run and without a fixed guess at the runner's speed. The same command four times:
  # with nothing slow (the guard's own time, T_BASE), with the slow package check, with the slow new scan, with both.
  # One after the other, both would take about slow check + slow scan - T_BASE (the guard's own time comes once, not
  # twice); side by side about the slower of the two. So both must be at least 2 s below that sum (the shorter wait,
  # 3 s, is what side by side saves). The 9 s each call has stays: the guard's margin under the hook's 10 s timeout.
  ds 'cat >/dev/null; exit 0' "$DS_NEW" 2 9 "with a fast package check and a fast new scan the same command blocks within the hook's time"
  DS_T_BASE="$DS_T"
  ds 'cat >/dev/null; sleep 6; exit 0' "$DS_NEW" 2 9 "a 6 s package check alone: the command blocks within the hook's time"
  DS_T_DEP="$DS_T"
  ds 'cat >/dev/null; exit 0' "$DS_NEW" 2 9 "a slow new scan alone blocks within the hook's time" "$DS/path"
  DS_T_SCAN="$DS_T"
  ds 'cat >/dev/null; sleep 6; exit 0' "$DS_NEW" 2 9 "a 6 s package check and a slow new scan together block within the hook's time" "$DS/path"
  DS_T_BOTH="$DS_T"
  [ $((DS_T_BOTH + 2000)) -le $((DS_T_DEP + DS_T_SCAN - DS_T_BASE)) ] \
    && ok "bash-guard: the package check and the new scan run side by side (together clearly below the two one after the other)" \
    || fail "bash-guard: the package check and the new scan run side by side (together $DS_T_BOTH ms; alone $DS_T_DEP + $DS_T_SCAN - own time $DS_T_BASE ms: not 2 s below)"
  grep -q 'can destroy work or data (git push --force' "$DS/se" \
    && ok "bash-guard: ...with the new scan's message" || fail "bash-guard: ...with the new scan's message ($(cat "$DS/se"))"
  # its verdict comes first: a block of the package check gives its own message, even when the new scan blocks too
  DS_BLK='if grep -q evilpkg; then echo "slickrails: package check stub blocks evilpkg" >&2; exit 2; fi; exit 0'
  ds "$DS_BLK" 'npm install evilpkg' 2 5 "a block of the package check still blocks, with its message"
  grep -q 'stub blocks evilpkg' "$DS/se" && ok "bash-guard: ...its message" || fail "bash-guard: ...its message ($(cat "$DS/se"))"
  ds "sleep 1; $DS_BLK" "$(printf 'npm install evilpkg\ncat <<EOF-1\nx\nEOF-1\ngit push --force origin main')" 2 5 "both block: the package check's verdict comes first"
  grep -q 'stub blocks evilpkg' "$DS/se" && ! grep -q 'can destroy work' "$DS/se" \
    && ok "bash-guard: ...only its message" || fail "bash-guard: ...only its message ($(cat "$DS/se"))"
  ds 'cat >/dev/null; echo "slickrails: package check stub note"; echo "stub warning" >&2; exit 0' 'npm install lodash' 0 5 "a note of the package check passes and comes out once"
  [ "$(grep -o 'package check stub note' "$DS/so" | wc -l | tr -d ' ')" = "2" ] \
    && ok "bash-guard: ...as hook JSON, once for the human and once for the agent" || fail "bash-guard: ...as hook JSON, once each ($(cat "$DS/so"))"
  ds 'cat >/dev/null; exit 1' 'npm install lodash' 0 5 "a crash of the package check does not block"
  ds 'cat >/dev/null; exit 3' 'npm install lodash' 0 5 "exit 3 of the package check (no curl) passes"
  grep -q 'curl not found' "$DS/so" && ok "bash-guard: ...with the curl note" || fail "bash-guard: ...with the curl note ($(cat "$DS/so"))"
  # no process is left behind: the new scan blocks while the package check (and its sleep) still runs
  ds "echo \$\$ > \"$DS/stub.pid\"; cat >/dev/null; sleep 2 & echo \$! > \"$DS/sleep.pid\"; wait; exit 0" "$DS_NEW" 2 6 "the new scan blocks while the package check still runs"
  DS_LEFT=""
  for DS_P in "$(cat "$DS/stub.pid" 2>/dev/null)" "$(cat "$DS/sleep.pid" 2>/dev/null)"; do
    if [ -z "$DS_P" ]; then DS_LEFT="$DS_LEFT (no pid)"; elif kill -0 "$DS_P" 2>/dev/null; then DS_LEFT="$DS_LEFT $DS_P"; fi
  done
  [ -z "$DS_LEFT" ] && ok "bash-guard: ...and no process of it is left afterwards" || fail "bash-guard: ...and no process of it is left afterwards:$DS_LEFT"
  # without mktemp the package check runs first, as before (fail-safe: it still blocks)
  mkdir -p "$DS/nomktemp"; printf '#!/bin/sh\nexit 1\n' > "$DS/nomktemp/mktemp"; chmod +x "$DS/nomktemp/mktemp"
  ds "$DS_BLK" 'npm install evilpkg' 2 5 "without mktemp the package check still blocks" "$DS/nomktemp"
  grep -q 'stub blocks evilpkg' "$DS/se" && ok "bash-guard: ...with its message" || fail "bash-guard: ...with its message ($(cat "$DS/se"))"
  ds 'cat >/dev/null; echo "slickrails: package check stub note"; exit 0' "$DS_NEW" 2 5 "without mktemp the new scan still blocks after the package check" "$DS/nomktemp"
  grep -q 'package check stub note' "$DS/se" && ok "bash-guard: ...and the note rides along" || fail "bash-guard: ...and the note rides along ($(cat "$DS/se"))"
  # a temporary folder of its own (other processes use the shared one at the same time)
  mkdir -p "$DS/tmp"; DS_TMPDIR="${TMPDIR-}"; export TMPDIR="$DS/tmp"
  ds 'cat >/dev/null; exit 0' 'npm install lodash' 0 5 "a passing package check"
  ds 'cat >/dev/null; sleep 1; exit 0' "$DS_NEW" 2 5 "a block of the new scan"
  if [ -n "$DS_TMPDIR" ]; then TMPDIR="$DS_TMPDIR"; else unset TMPDIR; fi
  [ -z "$(ls -A "$DS/tmp")" ] && ok "bash-guard: ...leave no temporary file" \
    || fail "bash-guard: ...leave no temporary file ($(ls -A "$DS/tmp" | tr '\n' ' '))"
  cd "$DS_PWD"
fi

# ---- the guard: every command 1.9.0 blocks is still blocked, rows 1 to 256 of the replay ----
# The two halves together are the whole fixture: it holds exactly 512 different rows, each half replays exactly 256,
# so a row that goes missing (or is added) turns one of them red.
if command -v jq >/dev/null 2>&1; then
  MB_ALL="$(awk -F'\t' '$3 != ""' "$KIT_DIR/tests/fixtures/guard-blocks-1.9.0.tsv" | wc -l | tr -d ' ')"
  MB_TWICE="$(awk -F'\t' '$3 != ""' "$KIT_DIR/tests/fixtures/guard-blocks-1.9.0.tsv" | sort | uniq -d | wc -l | tr -d ' ')"
  [ "$MB_ALL" -eq 512 ] && [ "$MB_TWICE" -eq 0 ] && ok "bash-guard: the 1.9.0 replay fixture holds 512 different rows, split 256 + 256" \
    || fail "bash-guard: the 1.9.0 replay fixture holds 512 different rows, split 256 + 256 (it holds $MB_ALL, $MB_TWICE twice)"
  mainblocks_replay 1 256
  [ "$MB_N" -eq 256 ] && [ -z "$MB_MISS" ] \
    && ok "bash-guard: every command 1.9.0 blocks is still blocked (rows 1-256: $MB_N)" \
    || fail "bash-guard: every command 1.9.0 blocks is still blocked (rows 1-256: $MB_N of 256); these pass:$MB_MISS"
else
  printf 'SKIP  bash-guard: the 1.9.0 replay, rows 1-256 (jq missing)\n'
fi

# ---- the guard: every command 1.9.0 blocks is still blocked, rows 257 to 512 of the replay ----
if command -v jq >/dev/null 2>&1; then
  mainblocks_replay 257 512
  [ "$MB_N" -eq 256 ] && [ -z "$MB_MISS" ] \
    && ok "bash-guard: every command 1.9.0 blocks is still blocked (rows 257-512: $MB_N)" \
    || fail "bash-guard: every command 1.9.0 blocks is still blocked (rows 257-512: $MB_N of 256); these pass:$MB_MISS"
else
  printf 'SKIP  bash-guard: the 1.9.0 replay, rows 257-512 (jq missing)\n'
fi

# ---- package check: an agent installs a package that does not exist or appeared days ago (slopsquatting) ----
depfix_setup
if command -v jq >/dev/null 2>&1; then
  gd 'npm install lodash'                                 0 "a popular npm package passes"
  gd 'npm i -D @types/node@^22'                            0 "a scoped package with a version range passes"
  gd 'pnpm add tiny-old'                                  0 "an old npm package with few downloads passes"
  # a name that is not on the registry fails to install by itself; it is pointed out, not blocked (workspace packages
  # and private registries are not on the public one either). The danger is the made-up name someone registered since.
  gd 'npm install react-auth-helperz'                     0 "an npm package that is not on npm is not blocked (the install fails by itself)"
  case "$(cat "$DEPFIX/out")" in *"not on npm"*) ok "package check: ...but it is pointed out";; *) fail "package check: ...but it is pointed out";; esac
  # ...as hook JSON on stdout (SLI-334): stderr of a hook that exits 0 reaches neither the agent nor the human
  guard_hint "$(cat "$DEPFIX/so")" "check the spelling, a made-up name is how slopsquatting starts: react-auth-helperz (not on npm)" \
    && ok "package check: the 'check the spelling' note reaches agent and human (hook JSON)" \
    || fail "package check: the 'check the spelling' note reaches agent and human (hook JSON) (stdout [$(cat "$DEPFIX/so")])"
  gd 'npm install left-padx react-auth-helperz'          2 "a block and a note in one install: blocked"
  case "$(cat "$DEPFIX/se")" in *"blocked"*"left-padx"*"check the spelling"*"react-auth-helperz"*) ok "package check: ...the note rides along with the block reason";;
    *) fail "package check: ...the note rides along with the block reason (stderr [$(cat "$DEPFIX/se")])";; esac
  gd 'npm install @acme/utils -w apps/web'                0 "a workspace package of the repo's own monorepo is not blocked"
  gd 'yarn add left-padx'                                 2 "an npm package first published today is blocked"
  gd "$(printf "cat <<'EOF' > notes.md\n%s\nEOF\nnpm install left-padx" "$(awk 'BEGIN { for (i = 1; i <= 300; i++) printf "Line %d: some prose with a[i] and \"quotes\".\n", i }')")" \
                                                          2 "an install after a 300-line heredoc is checked: a young package is blocked"
  # the package check reads the 1.9.0 pass's commands, as 1.9.0 does: where the new scan misreads a heredoc (zsh reads
  # one after time -p a[1<<X ]=5, the new scan an index, and don't then hides the lines after it), it still sees the install
  gd "$(printf "time -p a[1<<X ]=5\ndon't\nX\nnpm install left-padx")"  2 "an install the new scan misses after a misread heredoc is checked by 1.9.0's reading"
  gd "$(printf "coproc a[1<<X ]=5\ndon't\nX\nyarn add left-padx")"      2 "the same after coproc a[1<<X ]=5"
  gd 'bun add lodash left-padx'                           2 "one young package among several is enough to block"
  gd 'pip install "requests>=2" flask[async]==3.0'        0 "PyPI packages with specifiers and extras pass"
  grep -q 'pypi.org/pypi/requests/json' "$DEPFIX/requests.log" && grep -q 'pypi.org/pypi/flask/json' "$DEPFIX/requests.log" \
    && ok "package check: ...and both were really looked up" || fail "package check: ...and both were really looked up ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  gd 'pip install "requests >= 2"'                        0 "SLI-341: a quoted requirement can contain spaces"
  grep -qxF 'https://pypi.org/pypi/requests/json' "$DEPFIX/requests.log" \
    && ok "package check: SLI-341: requests is looked up with a spaced specifier" \
    || fail "package check: SLI-341: requests is looked up with a spaced specifier"
  # a version range must not hide the name (found by the real claude review, 2026-10-29)
  gd 'pip install "fresh-helper>=1"'                      2 "a young PyPI package with a quoted >= range is blocked"
  gd 'npm install "left-padx@<2"'                         2 "a young npm package with a quoted <2 range is blocked"
  # the age comes from the registry's own field, not from anything a package author wrote
  # (found by the real claude review, 2026-11-02: a decoy "created" in package.json made a package published today pass)
  gd 'npm install decoy-npm'                              2 "a decoy created date inside a version manifest does not make a new npm package old"
  gd 'pip install decoy-py'                               2 "a decoy upload_time inside the description does not make a new PyPI package old"
  # boolean flags do not swallow the next word (npm -f after ERESOLVE is common; pnpm -w is the workspace root)
  gd 'npm install -f left-padx'                           2 "npm install -f <young package> is still checked"
  gd 'pnpm add -w left-padx'                              2 "pnpm add -w <young package> is still checked"
  gd 'pnpm add --workspace left-padx'                     2 "pnpm add --workspace <young package> is still checked (a flag there)"
  gd 'pnpm add --filter web left-padx'                    2 "pnpm --filter <project> skips the project name, not the package"
  gd 'npm install -w apps/web left-padx'                  2 "npm -w <workspace> skips the workspace name, not the package"
  gd 'pip install -r requirements.txt left-padx-py'       0 "pip -r still takes its file as the value"
  grep -q 'requirements' "$DEPFIX/requests.log" && fail "package check: ...and does not look the file up" || ok "package check: ...and does not look the file up"
  # a private registry is not the public one: no lookup, no block (found by the real claude review, 2026-10-29)
  gd 'npm install --registry https://npm.corp.test corp-ui' 0 "an install from --registry is not checked against npm"
  gd 'pip install --index-url https://pypi.corp.test/simple corp-utils' 0 "an install from --index-url is not checked against PyPI"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: ...and asks no public registry" || fail "package check: ...and asks no public registry ($(head -1 "$DEPFIX/requests.log"))"
  printf '@acme:registry=https://npm.pkg.github.com\n' > .npmrc
  gd 'npm install @acme/internal-lib'                     0 "a scope mapped to another registry in .npmrc is not checked"
  gd 'npm install left-padx'                              2 "...while an unscoped young package in the same repo is still blocked"
  printf '[[tool.uv.index]]\nurl = "https://pypi.corp.test/simple"\n' > pyproject.toml
  gd 'uv add acme-internal-lib'                           0 "a package from a project's own index (not on PyPI) is not blocked"
  rm -f pyproject.toml
  rm -f .npmrc
  printf 'registry=https://npm.corp.test/\n' > "$DEPFIX/home/.npmrc"
  gd 'npm install corp-only-pkg'                          0 "a default registry other than npm in ~/.npmrc means no npm check"
  rm -f "$DEPFIX/home/.npmrc"
  gd 'pip install requests > /tmp/pip.log 2>&1'           0 "a redirect after the install is not taken for a package"
  grep -Eq '/(2|1|tmp)(/|$)' "$DEPFIX/requests.log" && fail "package check: ...and makes no request for the redirect" || ok "package check: ...and makes no request for the redirect"
  gd 'python3 -m pip install fresh-helper'                2 "a PyPI package first uploaded today is blocked"
  # an answer without a first-publish date is not "published today" (found by the real claude review, 2026-10-29)
  fix "https://pypi.org/pypi/no-dates/json" '{"info":{"name":"no-dates"},"urls":[]}'
  fix "https://api.npmjs.org/downloads/point/last-week/no-created" '{"downloads":3,"package":"no-created"}'
  fix "https://registry.npmjs.org/no-created" '{"name":"no-created","time":{}}'
  gd 'pip install no-dates'                               0 "a PyPI answer without upload dates lets the install through"
  case "$(cat "$DEPFIX/out")" in *"not checked"*"no-dates"*) ok "package check: ...and says it was not checked";; *) fail "package check: ...and says it was not checked";; esac
  guard_hint "$(cat "$DEPFIX/so")" "not checked (the registry did not answer in time, or gave no date): no-dates" \
    && ok "package check: the 'not checked' note reaches agent and human (hook JSON)" \
    || fail "package check: the 'not checked' note reaches agent and human (hook JSON) (stdout [$(cat "$DEPFIX/so")])"
  gd 'npm install no-created'                             0 "an npm answer without time.created lets the install through"
  gd 'uv add pip-made-up-name'                            0 "a PyPI package that is not on PyPI is not blocked"
  case "$(cat "$DEPFIX/out")" in *"not on PyPI"*) ok "package check: ...but it is pointed out";; *) fail "package check: ...but it is pointed out";; esac
  gd 'cd web && npm ci && npm install'                    0 "installing from the lockfile is not checked"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: a lockfile install makes no request" || fail "package check: a lockfile install makes no request ($(head -1 "$DEPFIX/requests.log"))"
  gd 'pip install -r requirements.txt -e .'               0 "requirements files and local paths are not checked"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: -r and -e make no request" || fail "package check: -r and -e make no request ($(head -1 "$DEPFIX/requests.log"))"
  gd 'npm install ./vendor/pkg git+https://x.test/r.git'  0 "local paths and git URLs are not checked"
  gd 'echo "npm install react-auth-helperz"'              0 "an install command inside text is not run"
  touch "$DEPFIX/$(printf '%s' 'https://api.npmjs.org/downloads/point/last-week/react-auth-helperz' | tr '/:@%' '____').offline"
  gd 'npm install react-auth-helperz'                     0 "an unreachable registry lets the install through (fail open)"
  case "$(cat "$DEPFIX/out")" in *"not checked"*) ok "package check: an unreachable registry is said, not hidden";; *) fail "package check: an unreachable registry is said, not hidden";; esac
  : > "$DEPFIX/requests.log"
  jq -cn '{tool_name:"Bash",tool_input:{command:"yarn add left-padx"}}' | env SLICKRAILS_ALLOW_NEW_DEPS=1 PATH="$DEPFIX/bin:$PATH" sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1
  [ $? -eq 0 ] && [ ! -s "$DEPFIX/requests.log" ] && ok "package check: SLICKRAILS_ALLOW_NEW_DEPS=1 (set by the human) skips it" || fail "package check: SLICKRAILS_ALLOW_NEW_DEPS=1 (set by the human) skips it"

  # composer require against Packagist (SLI-307): the same verdict as npm (young AND little used blocks)
  gd 'composer require monolog/monolog'                   0 "composer: an established Packagist package passes"
  grep -q 'packagist.org/packages/monolog/monolog.json' "$DEPFIX/requests.log" && ok "package check: composer: ...and was really looked up" \
    || fail "package check: composer: ...and was really looked up ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  gd 'composer require -d app/sub --dev "phpunit/phpunit:^11" Laravel/Framework=^11.0 php:^8.3 ext-mbstring lib-icu -W' 0 "composer: --dev, -d, versions, upper case, platform packages and flags"
  [ "$(sort "$DEPFIX/requests.log" | tr '\n' ' ')" = "$PK/laravel/framework.json $PK/phpunit/phpunit.json " ] \
    && ok "package check: composer: ...only the two real packages are looked up, in lower case (no -d value, php, ext-*, lib-*, flags)" \
    || fail "package check: composer: ...only the two real packages are looked up ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  gd 'composer require fresh/thing'                       2 "composer: a young, little used package is blocked (a decoy version time does not make it old)"
  gd 'composer global require fresh/thing:^1'             2 "composer: global require is checked too"
  # short forms (maintainer, PR #48): an agent must not slip past the check with an alias, -n or composer.phar
  gd 'composer req fresh/thing'                           2 "composer: the alias req is checked"
  gd 'composer r fresh/thing'                             2 "composer: the alias r is checked"
  gd 'composer -n require fresh/thing'                    2 "composer: -n before require is checked"
  gd 'composer --no-interaction require fresh/thing'      2 "composer: --no-interaction before require is checked"
  gd 'composer require -n fresh/thing'                    2 "composer: -n after require is checked"
  gd 'php composer.phar require fresh/thing'              2 "composer: php composer.phar require is checked"
  gd 'php ./bin/composer.phar req fresh/thing'            2 "composer: php with a path to composer.phar is checked"
  # php options before composer.phar (memory_limit is the usual one) do not hide the require
  gd 'php -d memory_limit=-1 composer.phar require fresh/thing' 2 "composer: php -d <setting> composer.phar require is checked"
  gd 'php -n -dmemory_limit=-1 ./composer.phar require fresh/thing' 2 "composer: php -n -d<setting> ./composer.phar require is checked"
  # the public registry named on the command line is still the public registry, and an extra index keeps PyPI in play
  gd 'npm install --registry=https://registry.npmjs.org/ left-padx' 2 "npm: --registry=<the public registry> is still checked"
  gd 'npm install --registry https://registry.npmjs.org left-padx'  2 "npm: --registry <the public registry> is still checked"
  gd 'pip install -i https://pypi.org/simple fresh-helper'          2 "pip: -i <public PyPI> is still checked"
  # pip's and uv's index switches count only for pip and uv: npm and its relatives know only --registry, so there
  # --no-index, -i, --index-url and --default-index neither end the check nor name a registry
  gd 'npm install --no-index left-padx' 2 "npm: --no-index is no npm switch: checked"
  gd 'npm install -i corp.test left-padx' 2 "npm: -i is no registry for npm: checked"
  gd 'npm install --index-url https://corp.test/ left-padx' 2 "npm: --index-url is no registry for npm: checked"
  gd 'pnpm add --no-index left-padx' 2 "pnpm: --no-index is no pnpm switch: checked"
  gd 'npm install --registry https://npm.corp.test/ left-padx' 0 "npm: --registry with a private registry still skips the check"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: npm: ...no request with a private --registry" || fail "package check: npm: ...no request with a private --registry ($(cat "$DEPFIX/requests.log"))"
  for command in 'pip install --no-index fresh-helper' 'uv pip install --no-index fresh-helper' 'uv add --no-index fresh-helper'; do
    gd "$command" 0 "--no-index still ends the check for pip and uv ($command)"
    [ ! -s "$DEPFIX/requests.log" ] && ok "package check: ...no request ($command)" || fail "package check: ...no request ($command: $(cat "$DEPFIX/requests.log"))"
  done
  # .npmrc and pip's config name a registry by its host, as the command line does: a public name inside another host,
  # in the path (a mirror) or in the login part is a private registry and is not looked up ...
  mkdir -p "$DEPFIX/home/.config/pip"; NRC="$DEPFIX/home/.npmrc"; PCF="$DEPFIX/home/.config/pip/pip.conf"
  for address in 'https://registry.npmjs.org.corp.test/' 'https://registry.yarnpkg.com.corp.test/' 'https://nexus.corp.test/repository/registry.npmjs.org/' 'https://registry.npmjs.org@npm.corp.test/'; do
    printf 'registry=%s\n' "$address" > "$NRC"
    gd 'npm install left-padx' 0 "npm: .npmrc with a public name outside the host is private ($address)"
    [ ! -s "$DEPFIX/requests.log" ] && ok "package check: npm: ...no request ($address)" || fail "package check: npm: ...no request ($address: $(cat "$DEPFIX/requests.log"))"
  done
  rm -f "$NRC"
  for address in 'https://pypi.org.corp.test/simple' 'https://pypi.python.org.corp.test/simple' 'https://nexus.corp.test/repository/pypi.org/simple' 'https://pypi.org@pypi.corp.test/simple'; do
    printf '[global]\nindex-url = %s\n' "$address" > "$PCF"
    gd 'pip install fresh-helper' 0 "pip: pip.conf with a public name outside the host is private ($address)"
    [ ! -s "$DEPFIX/requests.log" ] && ok "package check: pip: ...no request ($address)" || fail "package check: pip: ...no request ($address: $(cat "$DEPFIX/requests.log"))"
  done
  rm -f "$PCF"
  # a quoted value with spaces inside the quotes: npm drops the quotes and the spaces, so it is the private address
  for value in '" https://npm.corp.test/"' "'  https://npm.corp.test/'" '"	https://npm.corp.test/ "'; do
    printf 'registry = %s\n' "$value" > "$NRC"
    gd 'npm install left-padx' 0 "npm: .npmrc with a quoted private address and spaces inside the quotes is private ($value)"
    [ ! -s "$DEPFIX/requests.log" ] && ok "package check: npm: ...no request ($value)" || fail "package check: npm: ...no request ($value: $(cat "$DEPFIX/requests.log"))"
  done
  rm -f "$NRC"
  # ... and what counts as public stays public: capitals, a port, a trailing dot, quotes, spaces or CR around it, no
  # scheme, an empty value
  for value in 'https://REGISTRY.NPMJS.ORG/' 'https://registry.npmjs.org:443/' 'https://registry.npmjs.org./' '"https://registry.npmjs.org/"' "'https://registry.yarnpkg.com'" 'https://registry.npmjs.org/   ' 'registry.npmjs.org' 'registry.npmjs.org:443' '//registry.npmjs.org/' 'https://user:tok@registry.npmjs.org/' ''; do
    printf 'registry=%s\n' "$value" > "$NRC"
    gd 'npm install left-padx' 2 "npm: .npmrc with the public registry is still checked ($value)"
  done
  printf 'registry=https://registry.npmjs.org/\r\n' > "$NRC"
  gd 'npm install left-padx' 2 "npm: .npmrc with the public registry and a CR line end is still checked"
  rm -f "$NRC"
  for value in 'https://PyPI.org/simple' 'https://pypi.org:443/simple' 'https://pypi.org./simple' '"https://pypi.org/simple"' 'https://pypi.python.org/simple  ' 'pypi.org/simple' 'https://www.pypi.org/simple' ''; do
    printf '[global]\nindex-url = %s\n' "$value" > "$PCF"
    gd 'pip install fresh-helper' 2 "pip: pip.conf with public PyPI is still checked ($value)"
  done
  printf '[global]\r\nindex-url = https://pypi.org/simple\r\n' > "$PCF"
  gd 'pip install fresh-helper' 2 "pip: pip.conf with public PyPI and CR line ends is still checked"
  rm -f "$PCF"
  # a value with a variable stays as it is (known limit): not read as public
  printf 'registry=${NPM_REGISTRY}\n' > "$NRC"
  gd 'npm install left-padx' 0 "npm: .npmrc with a variable as registry is not looked up (known limit)"
  rm -f "$NRC"
  # host names ignore case, and the public registries have other names too (the old PyPI host, npm's yarn mirror)
  gd 'pip install -i https://PyPI.org/simple fresh-helper'          2 "pip: -i <public PyPI in capitals> is still checked"
  gd 'pip install -i https://pypi.python.org/simple fresh-helper'   2 "pip: -i <the old PyPI host> is still checked"
  gd 'npm install --registry https://Registry.npmjs.org/ left-padx' 2 "npm: --registry <the public registry in capitals> is still checked"
  gd 'npm install --registry=https://registry.yarnpkg.com left-padx' 2 "npm: --registry <npm's yarn mirror> is still checked"
  # ...also with a login part before the host, a trailing dot after it, or no scheme
  gd 'pip install -i https://user@pypi.org/simple fresh-helper'     2 "pip: -i <public PyPI with a user before the host> is still checked"
  gd 'pip install -i https://user:pw@pypi.org/simple fresh-helper'  2 "pip: -i <public PyPI with user and password> is still checked"
  gd 'pip install -i https://pypi.org./simple fresh-helper'         2 "pip: -i <public PyPI with a trailing dot> is still checked"
  gd 'npm install --registry https://tok@registry.npmjs.org/ left-padx' 2 "npm: --registry <the public registry with a login part> is still checked"
  gd 'npm install --registry registry.npmjs.org left-padx'          2 "npm: --registry <the public registry without a scheme> is still checked"
  printf 'registry=https://Registry.NPMjs.org/\n' > "$DEPFIX/home/.npmrc"
  gd 'npm install left-padx'                                        2 "npm: the public registry in capitals in .npmrc is still checked"
  rm -f "$DEPFIX/home/.npmrc"
  gd 'pip install --extra-index-url https://pypi.corp.test/simple fresh-helper' 2 "pip: --extra-index-url keeps public PyPI in play: checked"
  # ...but not when pip's configuration already names a private primary index: then PyPI is not in play at all
  mkdir -p "$DEPFIX/home/.config/pip"; printf '[global]\nindex-url = https://pypi.corp.test/simple\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install --extra-index-url https://backup.corp.test/simple fresh-helper' 0 "pip: a private index in pip.conf plus --extra-index-url is not looked up on PyPI"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: pip: ...no PyPI request" || fail "package check: pip: ...no PyPI request ($(cat "$DEPFIX/requests.log"))"
  rm -f "$DEPFIX/home/.config/pip/pip.conf"
  # --no-index: pip uses no index at all, extra ones included, so PyPI is never asked (a local wheelhouse)
  gd 'pip install --no-index --find-links ./wheels --extra-index-url https://pypi.corp.test/simple fresh-helper' 0 "pip: --no-index with --extra-index-url is not looked up on PyPI"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: pip: ...no PyPI request with --no-index" || fail "package check: pip: ...no PyPI request with --no-index ($(cat "$DEPFIX/requests.log"))"
  # pip set to ask no index by itself (PIP_NO_INDEX, or no-index in a pip config file) is the same as --no-index:
  # the name must not go to PyPI. pip reads the value as a truth value, in any case (1, true, yes, on, y, t).
  for PNI in 1 True YES on; do
    PIP_NO_INDEX="$PNI"; export PIP_NO_INDEX
    gd 'pip install --find-links ./wheels --extra-index-url https://pypi.corp.test/simple fresh-helper' 0 "pip: PIP_NO_INDEX=$PNI in the environment is not looked up on PyPI"
    [ ! -s "$DEPFIX/requests.log" ] && ok "package check: pip: ...no PyPI request with PIP_NO_INDEX=$PNI" || fail "package check: pip: ...no PyPI request with PIP_NO_INDEX=$PNI ($(cat "$DEPFIX/requests.log"))"
  done
  # uv does not read pip's settings: it still asks PyPI, so it is still checked
  gd 'uv pip install fresh-helper'                        2 "uv: PIP_NO_INDEX (pip's setting) does not switch the check off for uv"
  # pip --isolated ignores the environment and the user's files: then PyPI is asked. Only the literal option does
  # that; PIP_ISOLATED_MODE sets the option after pip has read its settings, so PIP_NO_INDEX still holds.
  gd 'pip --isolated install fresh-helper'                2 "pip: --isolated ignores PIP_NO_INDEX: checked"
  gd 'pip install --isolated fresh-helper'                2 "pip: --isolated after install ignores PIP_NO_INDEX: checked"
  PIP_ISOLATED_MODE=1; export PIP_ISOLATED_MODE
  gd 'pip install fresh-helper'                           0 "pip: PIP_ISOLATED_MODE=1 does not isolate pip's settings: PIP_NO_INDEX holds"
  unset PIP_ISOLATED_MODE
  PIP_NO_INDEX=0; export PIP_NO_INDEX
  gd 'pip install fresh-helper'                           2 "pip: PIP_NO_INDEX=0 asks PyPI: checked"
  unset PIP_NO_INDEX
  mkdir -p "$DEPFIX/home/.config/pip"; printf '[install]\nno-index = true\nfind-links = ./wheels\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install --extra-index-url https://pypi.corp.test/simple fresh-helper' 0 "pip: no-index in pip.conf ([install]) is not looked up on PyPI"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: pip: ...no PyPI request with no-index in pip.conf" || fail "package check: pip: ...no PyPI request with no-index in pip.conf ($(cat "$DEPFIX/requests.log"))"
  printf '[global]\nno_index = On\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           0 "pip: no_index in pip.conf ([global], any case) is not looked up on PyPI"
  # the environment wins over the file, and [install] over [global], as in pip
  PIP_NO_INDEX=false; export PIP_NO_INDEX
  gd 'pip install fresh-helper'                           2 "pip: PIP_NO_INDEX=false wins over no-index in pip.conf: checked"
  unset PIP_NO_INDEX
  printf '[global]\nno-index = true\n[install]\nno-index = no\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           2 "pip: no-index = no in [install] wins over [global]: checked"
  printf '[download]\nno-index = true\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           2 "pip: no-index for another pip command ([download]) does not count: checked"
  # read as pip's configparser reads it: [DEFAULT] counts for the sections the file has, a leading -- is dropped, an
  # empty value counts as unset (also an empty PIP_NO_INDEX), and --isolated skips the user's file
  printf '[DEFAULT]\nno-index = true\n[install]\nfind-links = ./wheels\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           0 "pip: no-index in [DEFAULT] with an [install] section is not looked up on PyPI"
  printf '[DEFAULT]\nno-index = true\n[download]\nfind-links = ./wheels\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           2 "pip: no-index in [DEFAULT] without [global] or [install] does not count: checked"
  printf '[global]\n--no-index = true\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           0 "pip: --no-index as the key in pip.conf is not looked up on PyPI"
  printf '[global]\nno-index = true\n[install]\nno-index =\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           0 "pip: an empty no-index in [install] is unset, [global] holds: not looked up"
  PIP_NO_INDEX=''; export PIP_NO_INDEX
  gd 'pip install fresh-helper'                           0 "pip: an empty PIP_NO_INDEX is unset, pip.conf holds: not looked up"
  unset PIP_NO_INDEX
  gd 'pip --isolated install fresh-helper'                2 "pip: --isolated skips no-index in the user's pip.conf: checked"
  # indentation as configparser reads it: a line is a continuation only when it is indented deeper than the key
  # before it in the same section; an indented first key, or one as deep as the key before, is a key of its own
  printf '[install]\n    no-index = true\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           0 "pip: an indented no-index as the first key of [install] is not looked up on PyPI"
  printf '[install]\n  find-links = ./wheels\n  no-index = true\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           0 "pip: an indented no-index as deep as the key before is not looked up on PyPI"
  printf '[install]\nfind-links =\n    ./wheels\n    no-index = true\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           2 "pip: no-index indented under another key is part of that value: checked"
  # a header with text after it is a header for configparser (up to the last ]): the keys below belong to it
  printf '[global]\ntimeout = 60\n[freeze] note\nno-index = true\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           2 "pip: no-index under a header with text after it belongs to that header ([freeze]): checked"
  printf '[install] note\nno-index = true\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           0 "pip: [install] with text after it is [install]: not looked up"
  printf '[install]\nfind-links = ./wheels\n\n# a note\n    no-index = true\n' > "$DEPFIX/home/.config/pip/pip.conf"
  gd 'pip install fresh-helper'                           2 "pip: blank and comment lines do not end a value: the indented no-index is still part of it: checked"
  rm -f "$DEPFIX/home/.config/pip/pip.conf"
  printf '[global]\nno-index = 1\n' > "$DEPFIX/pip-own.conf"
  PIP_CONFIG_FILE="$DEPFIX/pip-own.conf"; export PIP_CONFIG_FILE
  gd 'pip install fresh-helper'                           0 "pip: no-index in the file PIP_CONFIG_FILE names is not looked up on PyPI"
  gd 'pip --isolated install fresh-helper'                0 "pip: --isolated still reads the file PIP_CONFIG_FILE names: not looked up"
  unset PIP_CONFIG_FILE
  mkdir -p "$DEPFIX/venv"; printf '[install]\nno-index = yes\n' > "$DEPFIX/venv/pip.conf"
  VIRTUAL_ENV="$DEPFIX/venv"; export VIRTUAL_ENV
  gd 'pip install fresh-helper'                           0 "pip: no-index in the active virtualenv's pip.conf (site) is not looked up on PyPI"
  unset VIRTUAL_ENV
  # without such a setting the lookup happens as before
  gd 'pip install --find-links ./wheels fresh-helper'     2 "pip: without no-index anywhere PyPI is asked: checked"
  grep -q 'pypi.org/pypi/fresh-helper/json' "$DEPFIX/requests.log" && ok "package check: pip: ...and really looked up" \
    || fail "package check: pip: ...and really looked up ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  gd 'uv pip install --index https://pypi.corp.test/simple fresh-helper' 2 "uv: --index adds an index, PyPI stays: checked"
  gd 'npm install --registry https://registry.npmjs.org.corp.test corp-ui' 0 "npm: a registry whose host only starts like the public one is another registry"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: ...and asks no public registry for it" || fail "package check: ...and asks no public registry for it ($(head -1 "$DEPFIX/requests.log"))"
fi

# ---- package check: part 2 (aliases, env prefixes, global flags, folders; then settings, doctor, protection) ----
depfix_setup
if command -v jq >/dev/null 2>&1; then
  # an npm alias installs the package after npm: from the public registry
  gd 'npm install foo@npm:left-padx'                      2 "npm: an alias (foo@npm:<package>) checks the aliased package"
  gd 'pnpm add helper@npm:left-padx@^1'                   2 "pnpm: an alias with a version checks the aliased package"
  gd 'npm install left@npm:lodash'                        0 "npm: an alias of an established package passes"
  # python -mpip: the module glued to -m
  gd 'python -mpip install fresh-helper'                  2 "pip: python -mpip install is checked"
  gd 'python3 -mpip install fresh-helper'                 2 "pip: python3 -mpip install is checked"
  # a minimum age that is no number does not switch the check off
  SLICKRAILS_DEP_MIN_DAYS=abc; export SLICKRAILS_DEP_MIN_DAYS
  gd 'npm install left-padx'                              2 "SLICKRAILS_DEP_MIN_DAYS=abc falls back to 30 days, it does not let a young package through"
  SLICKRAILS_DEP_MIN_DAYS=''
  gd 'npm install left-padx'                              2 "SLICKRAILS_DEP_MIN_DAYS empty falls back to 30 days"
  SLICKRAILS_DEP_MIN_DAYS=0
  gd 'npm install left-padx'                              0 "SLICKRAILS_DEP_MIN_DAYS=0 is a deliberate number and still honored"
  unset SLICKRAILS_DEP_MIN_DAYS
  gd 'composer remove fresh/thing && composer run test'   0 "composer: remove and run are no require"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: composer: ...and make no request" \
    || fail "package check: composer: ...and make no request ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  # env prefixes and global flags before the subcommand (maintainer, PR #48): no way around the check either
  gd 'COMPOSER_MEMORY_LIMIT=-1 composer require fresh/thing' 2 "composer: an env prefix is checked"
  gd 'A=1 B="x y" composer require fresh/thing'          2 "composer: several env prefixes, one quoted with a space, are checked"
  gd 'NODE_ENV=dev npm install left-padx'                 2 "npm: an env prefix is checked"
  gd 'npm --silent install left-padx'                     2 "npm: a flag before install is checked"
  gd 'npm -g i left-padx'                                 2 "npm: -g before i is checked"
  gd 'npm --prefix web install left-padx'                 2 "npm: --prefix <dir> before install is checked"
  gd 'pnpm -C web add left-padx'                          2 "pnpm: -C <dir> before add is checked"
  gd 'pnpm --filter web add left-padx'                    2 "pnpm: --filter <pkg> before add is checked"
  gd 'pnpm -w add left-padx'                              2 "pnpm: -w before add is checked"
  gd 'yarn --cwd web add left-padx'                       2 "yarn: --cwd <dir> before add is checked"
  gd 'bun --cwd web add left-padx'                        2 "bun: --cwd <dir> before add is checked"
  gd 'composer -d sub require fresh/thing'                2 "composer: -d <dir> before require is checked"
  gd 'npm --registry https://npm.corp.test/ install corp-only-pkg' 0 "npm: a registry before install is no false alarm"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: npm: ...and makes no public request" \
    || fail "package check: npm: ...and makes no public request ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  gd 'composer require hot/new'                           0 "composer: a young but much used package passes (as on npm)"
  gd 'composer require zz-made-up/none-such'              0 "composer: a name not on Packagist is not blocked (a private repository is possible)"
  case "$(cat "$DEPFIX/out")" in *"none-such (not on Packagist)"*) ok "package check: composer: ...but pointed out";; *) fail "package check: composer: ...but pointed out ($(cat "$DEPFIX/out"))";; esac
  gd "composer require --repository='{\"type\":\"vcs\",\"url\":\"https://git.corp.test/r\"}' fresh/thing" 0 "composer: a repository on the command line is no false alarm"
  [ ! -s "$DEPFIX/requests.log" ] && grep -q 'repositor' "$DEPFIX/out" && ok "package check: composer: ...no Packagist request, and it says so" \
    || fail "package check: composer: ...no Packagist request, and it says so ($(cat "$DEPFIX/out"))"
  guard_hint "$(cat "$DEPFIX/so")" "composer packages not checked: the command line names a repository" \
    && ok "package check: composer: the 'not checked' note on a repository reaches agent and human (hook JSON)" \
    || fail "package check: composer: the 'not checked' note on a repository reaches agent and human (hook JSON) (stdout [$(cat "$DEPFIX/so")])"
  PK_HOME="$PWD"; mkdir -p "$WORK/pk-repos"; cd "$WORK/pk-repos" || exit 1
  printf '{"repositories":[{"type":"vcs","url":"https://git.corp.test/r"}],"require":{}}\n' > composer.json
  gd 'composer require fresh/thing'                       0 "composer: repositories in composer.json are no false alarm"
  [ ! -s "$DEPFIX/requests.log" ] && grep -q 'repositor' "$DEPFIX/out" && ok "package check: composer: ...no Packagist request, and it says so (composer.json)" \
    || fail "package check: composer: ...no Packagist request, and it says so (composer.json) ($(cat "$DEPFIX/out"))"
  # php's own -d before composer.phar is a setting, no folder of composer: the composer.json here still decides
  gd 'php -d memory_limit=-1 composer.phar require fresh/thing'  0 "composer: php -d <setting> is no composer folder (repositories here: no false alarm)"
  gd 'php -dmemory_limit=-1 -c php.ini composer.phar require fresh/thing' 0 "composer: php -d<setting> -c <ini> is no composer folder either"
  # -d/--working-dir: the composer.json in that folder decides, not the one where the command runs
  mkdir -p clean; printf '{"require":{}}\n' > clean/composer.json
  gd 'composer -d clean require fresh/thing'              2 "composer: -d <dir> reads the composer.json there (no repositories: checked)"
  cd "$PK_HOME" || exit 1
  mkdir -p "$WORK/pk-sub/app"; cd "$WORK/pk-sub" || exit 1
  printf '{"repositories":[{"type":"composer","url":"https://satis.corp.test"}],"require":{}}\n' > app/composer.json
  gd 'composer require -d app fresh/thing'                0 "composer: -d <dir> with repositories in its composer.json is no false alarm"
  [ ! -s "$DEPFIX/requests.log" ] && grep -q 'repositor' "$DEPFIX/out" && ok "package check: composer: ...no Packagist request, and it says so (-d)" \
    || fail "package check: composer: ...no Packagist request, and it says so (-d) ($(cat "$DEPFIX/out"))"
  gd 'composer --working-dir=app require fresh/thing'     0 "composer: --working-dir=<dir> with repositories there is no false alarm"
  # SLI-335: -d glued to its value (composer -dapp) reads app/composer.json, as composer does
  gd 'composer -dapp require fresh/thing'                 0 "composer: -d<dir> without a space reads the composer.json there (repositories: no false alarm)"
  [ ! -s "$DEPFIX/requests.log" ] && grep -q 'repositor' "$DEPFIX/out" && ok "package check: composer: ...no Packagist request, and it says so (-d<dir>)" \
    || fail "package check: composer: ...no Packagist request, and it says so (-d<dir>) ($(cat "$DEPFIX/out"))"
  # SLI-335: a change of folder in front (cd sub && …): the configuration in that folder decides, not the current one
  gd 'cd app && composer require fresh/thing'             0 "composer: cd <dir> && require reads the composer.json there (repositories: no false alarm)"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: composer: ...and asks Packagist nothing (cd)" \
    || fail "package check: composer: ...and asks Packagist nothing (cd) ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  cd "$WORK/pk-repos" || exit 1   # here the current folder names repositories, clean/ does not
  gd 'cd clean && composer require fresh/thing'           2 "composer: cd <dir> && require is checked when only the current folder names repositories"
  gd 'cd clean; composer -n require fresh/thing'          2 "composer: cd <dir>; require (with a flag) likewise"
  gd 'cd "clean" && cd .. && composer require fresh/thing' 0 "composer: cd back up reads the current folder's composer.json again"
  mkdir -p "$WORK/pk-npm/web" "$WORK/pk-npm/corp"; cd "$WORK/pk-npm" || exit 1
  printf 'registry=https://npm.corp.test/\n' > .npmrc; printf '{"name":"web"}\n' > web/package.json
  printf 'registry=https://npm.corp.test/\n' > corp/.npmrc; printf '{"name":"corp"}\n' > corp/package.json
  gd 'cd web && npm install left-padx'                    2 "npm: cd <dir> && install is checked when only the current folder's .npmrc names another registry"
  rm -f .npmrc
  # the package check reads the commands in the order the shell runs them (1.9.0's reading, nothing merged or dropped):
  # into corp/ (another registry) and out again, the install runs here and is checked
  mkdir -p corp/sub
  gd 'cd corp && cd sub && cd .. && cd .. && npm install left-padx' 2 "npm: into a folder with another registry and back out, the install here is checked"
  gd 'cd corp && npm install corp-only-pkg'               0 "npm: cd <dir> && install reads the .npmrc there (another registry: not checked)"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: npm: ...and asks npm nothing (cd)" \
    || fail "package check: npm: ...and asks npm nothing (cd) ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  gd 'cd web; pip install fresh-helper'                   2 "pip: cd <dir>; install is still checked"
  cd "$PK_HOME" || exit 1
  # SLI-335: global flags before the subcommand of pip, uv and poetry, and yarn workspace <name> add
  gd 'pip -q install fresh-helper'                        2 "pip: -q before install is checked"
  gd 'pip3 --disable-pip-version-check --timeout 5 install fresh-helper' 2 "pip: flags (one with a value) before install are checked"
  gd 'python3 -m pip -q install fresh-helper'             2 "python -m pip: -q before install is checked"
  gd 'uv --quiet add fresh-helper'                        2 "uv: --quiet before add is checked"
  gd 'uv --directory sub add fresh-helper'                2 "uv: --directory <dir> before add is checked"
  gd 'uv -q pip install fresh-helper'                     2 "uv: -q before pip install is checked"
  gd 'poetry -q add fresh-helper'                         2 "poetry: -q before add is checked"
  gd 'poetry -C sub add fresh-helper'                     2 "poetry: -C <dir> before add is checked"
  gd 'yarn workspace web add left-padx'                   2 "yarn: workspace <name> add is checked"
  gd 'yarn workspace @acme/web add -D left-padx'          2 "yarn: workspace <@scope/name> add -D is checked"
  ! grep -Eq 'sub|/web' "$DEPFIX/requests.log" && ok "package check: ...the folder and workspace names are not looked up as packages" \
    || fail "package check: ...the folder and workspace names are not looked up as packages ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  # SLI-341: value options, Yarn Classic global adds and executable names with a path or a version.
  gd 'npm --loglevel silent install left-padx'             2 "npm: --loglevel <level> before install is checked"
  gd 'pnpm --reporter silent add left-padx'                2 "pnpm: --reporter <name> before add is checked"
  gd 'uv --python-preference only-system add fresh-helper' 2 "uv: --python-preference <mode> before add is checked"
  gd 'yarn global add left-padx'                           2 "yarn: global add is checked"
  gd '.venv/bin/pip install fresh-helper'                  2 "pip: a venv path is checked"
  gd 'pip3.12 install fresh-helper'                        2 "pip: a version suffix is checked"
  gd '.venv/bin/python3.12 -m pip install fresh-helper'    2 "python -m pip: a venv path and version suffix are checked"
  gd './bin/npm install left-padx'                         2 "npm: an executable path is checked"
  gd 'npm --silent install left-padx'                     2 "npm: a boolean option leaves install visible"
  for DC_OPT in '--tag next' '--omit dev' '--include optional' '--globalconfig npmrc' '--install-strategy hoisted' '--script-shell bash' '--save-prefix ^'; do
    gd "npm $DC_OPT install left-padx" 2 "SLI-341: npm $DC_OPT before install is checked"
  done
  for DC_OPT in '--prefix web' '--cache npm-cache' '--userconfig npmrc' '--workspace web' '-w web'; do
    gd "npm $DC_OPT install left-padx" 2 "SLI-341: npm $DC_OPT still consumes its value before install"
  done
  gd 'npm --prefix "my app" install left-padx' 2 "SLI-341: npm consumes a double-quoted option value"
  gd "npm --prefix 'my app' install left-padx" 2 "SLI-341: npm consumes a single-quoted option value"
  gd 'npm --prefix "team\"s app" install left-padx' 2 "SLI-341: an escaped quote stays inside the npm option value"
  gd 'npm --prefix "" install left-padx' 2 "SLI-341: an empty quoted npm option value stays a word"
  gd 'npm install --tag next --prefix "my app" lodash' 0 "SLI-341: npm consumes value options after install"
  [ "$(cat "$DEPFIX/requests.log")" = "https://api.npmjs.org/downloads/point/last-week/lodash" ] && [ ! -s "$DEPFIX/out" ] \
    && ok "package check: SLI-341: only the package is looked up after npm options" \
    || fail "package check: SLI-341: only the package is looked up after npm options ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  # a quoted value cut before it reaches the package check (the guard splits at ; & | without jq): the names before
  # the cut are still checked (review of SLI-341: an unclosed quote used to drop the whole command)
  printf 'npm install left-padx "a\n' | HOME="$DEPFIX/home" PIP_INDEX_URL='' NPM_CONFIG_REGISTRY='' PATH="$DEPFIX/bin:$PATH" sh "$KIT_DIR/templates/dep-check.sh" >/dev/null 2>&1; DC_RC=$?
  [ "$DC_RC" -eq 2 ] && ok "SLI-341: a cut-off quoted value does not hide the package before it" \
    || fail "SLI-341: a cut-off quoted value does not hide the package before it (exit $DC_RC, expected 2)"
  gd 'python3 -I -m pip install fresh-helper' 2 "SLI-341: python -I before -m pip is checked"
  gd 'python -X utf8 -m pip install fresh-helper' 2 "SLI-341: python -X with a value before -m pip is checked"
  gd 'python3 -W "ignore:some warning" -i -OO -bb -m pip -q install fresh-helper' 2 "SLI-341: Python warning and interpreter flags still allow the pip check"
  gd 'python3 -Xutf8 -Wignore -m pip install fresh-helper' 2 "SLI-341: attached Python option values are checked"
  gd 'python3 -Im pip install fresh-helper' 2 "SLI-341: Python -Im still checks the pip install"
  gd 'python3 -Esm pip install fresh-helper' 2 "SLI-341: Python -Esm still checks the pip install"
  gd 'npm -v --no-version install left-padx' 2 "SLI-341: npm version flag can be canceled"
  gd 'npm --version install left-padx' 2 "SLI-341: npm --version still checks install arguments"
  for DC_OPT in '--fetch-timeout 60000' '--fetch-retry-mintimeout 10000' '--fetch-retry-maxtimeout 60000' \
    '--fetch-retry-factor 10' '--maxsockets 15' '--node-options ""' '--heading npm-custom'; do
    gd "npm $DC_OPT install left-padx" 2 "SLI-341: npm $DC_OPT before install is checked"
  done
  gd 'npm --usage install left-padx' 2 "SLI-341: npm --usage consumes no value"
  gd 'npm --future-opt=value install left-padx' 2 "SLI-341: an unknown option with an attached value is skipped"
  gd 'npm install --loglevel silent lodash && pnpm add --reporter silent lodash && uv add --python-preference only-system requests' 0 "the new option values can follow the subcommand"
  ! grep -Eq '/(silent|only-system)(/|$)' "$DEPFIX/requests.log" \
    && ok "package check: the new option values are never looked up" \
    || fail "package check: the new option values are never looked up ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  for DC in 'npm ci' 'npm run x' 'composer install' 'pnpm -r build' 'uv sync' 'poetry install' 'pip -q list' 'yarn workspace a run b' \
    'python3 -c print -m pip install fresh-helper' 'python3 -cIm pip install fresh-helper' \
    'python3 -I app.py -m pip install fresh-helper' 'python3 -I -m pip -q list'; do
    gd "$DC" 0 "$DC passes"
    [ ! -s "$DEPFIX/requests.log" ] && [ ! -s "$DEPFIX/out" ] \
      && ok "package check: $DC makes no request or note" \
      || fail "package check: $DC makes no request or note ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  done
  # counter-tests: these install nothing, so nothing is asked
  gd 'pip -q list && pip -q show requests && uv -q sync && poetry -q install' 0 "pip list/show, uv sync, poetry install (lockfile) are no package install"
  gd 'yarn workspace web run build && yarn workspace web test' 0 "yarn workspace <name> run/test is no install"
  [ ! -s "$DEPFIX/requests.log" ] && ok "package check: ...and make no request" \
    || fail "package check: ...and make no request ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  # one list of value flags for before and after the subcommand (PR #48 re-review): a folder after the subcommand is
  # no package either
  gd 'pnpm add -F web left-padx'                          2 "pnpm: -F <project> after add skips the project name"
  # ...per tool: yarn's -C (--caret) and -F (--fixed) take no value (review of this PR): the package after them counts
  gd 'yarn add -C left-padx'                              2 "yarn: add -C (--caret, no value) <young package> is still checked"
  gd 'yarn add -F left-padx'                              2 "yarn: add -F (--fixed, no value) <young package> is still checked"
  gd 'pnpm -C web add left-padx'                          2 "pnpm: -C <dir> before add still skips the folder"
  gd 'yarn add --cwd web lodash && bun add --cwd web lodash' 0 "yarn/bun: --cwd <dir> after add skips the folder"
  ! grep -q '/web' "$DEPFIX/requests.log" && ok "package check: ...the value of a flag after the subcommand is never looked up" \
    || fail "package check: ...the value of a flag after the subcommand is never looked up ($(tr '\n' ' ' < "$DEPFIX/requests.log"))"
  cd "$PK_HOME" || exit 1
  touch "$DEPFIX/$(printf '%s' "$PK/monolog/monolog.json" | tr '/:@%' '____').offline"
  gd 'composer require monolog/monolog'                   0 "composer: Packagist not answering lets the install through"
  case "$(cat "$DEPFIX/out")" in *"not checked"*"monolog/monolog"*) ok "package check: composer: ...and says so";; *) fail "package check: composer: ...and says so ($(cat "$DEPFIX/out"))";; esac
  # repos without PHP: an npm or pip install asks nothing of Packagist, and text that mentions composer runs nothing
  gd 'npm install lodash'                                 0 "composer: an npm install is unchanged"
  PK_LOG="$(cat "$DEPFIX/requests.log")"
  gd 'echo "composer require fresh/thing" && pip install requests' 0 "composer: composer inside text is not run"
  [ "$PK_LOG" = "https://api.npmjs.org/downloads/point/last-week/lodash" ] && [ "$(cat "$DEPFIX/requests.log")" = "https://pypi.org/pypi/requests/json" ] \
    && ok "package check: composer: ...npm and pip ask what they asked before, nothing of Packagist" \
    || fail "package check: composer: ...npm and pip ask what they asked before, nothing of Packagist ($PK_LOG | $(tr '\n' ' ' < "$DEPFIX/requests.log"))"

  # SLI-407: the boundary tools slickrails suggests (dependency-cruiser, eslint-plugin-boundaries, import-linter, deptrac)
  # are installed by name like any dependency, so a young or made-up look-alike of them is blocked the same way
  fix "https://api.npmjs.org/downloads/point/last-week/dependency-cruiser" '{"downloads":40,"package":"dependency-cruiser"}'
  fix "https://registry.npmjs.org/dependency-cruiser" "{\"name\":\"dependency-cruiser\",\"time\":{\"created\":\"${TODAY}T01:00:00.000Z\"}}"
  fix "https://api.npmjs.org/downloads/point/last-week/eslint-plugin-boundaries" '{"downloads":40,"package":"eslint-plugin-boundaries"}'
  fix "https://registry.npmjs.org/eslint-plugin-boundaries" "{\"name\":\"eslint-plugin-boundaries\",\"time\":{\"created\":\"${TODAY}T01:00:00.000Z\"}}"
  fix "https://pypi.org/pypi/import-linter/json" "{\"info\":{\"name\":\"import-linter\"},\"releases\":{\"0.0.1\":[{\"upload_time\":\"${TODAY}T08:00:00\"}]}}"
  fix "$PK/deptrac/deptrac.json" "{\"package\":{\"name\":\"deptrac\\/deptrac\",\"time\":\"${TODAY}T01:00:00+00:00\",\"versions\":{},\"downloads\":{\"total\":9,\"monthly\":9,\"daily\":1}}}"
  gd 'npm install --save-dev dependency-cruiser'          2 "SLI-407: the suggested npm install of dependency-cruiser goes through the package check"
  grep -q 'registry.npmjs.org/dependency-cruiser' "$DEPFIX/requests.log" && ok "package check: SLI-407: ...dependency-cruiser was really looked up" || fail "package check: SLI-407: ...dependency-cruiser was really looked up"
  gd 'pnpm add -D eslint-plugin-boundaries'               2 "SLI-407: eslint-plugin-boundaries goes through the package check"
  gd 'pip install import-linter'                          2 "SLI-407: the suggested pip install of import-linter goes through the package check"
  gd 'composer require --dev deptrac/deptrac'             2 "SLI-407: the suggested composer require of deptrac goes through the package check"
  # npx fetches a tool past the package check (it is no install command), so the suggestion never uses a bare npx
  SB_NODE_HINT="$(. "$KIT_DIR/stacks/node.sh"; node_arch .)"
  case "$SB_NODE_HINT" in *"npx --no-install depcruise"*) ok "package check: SLI-407: the node suggestion runs npx --no-install, never fetching a tool past this check";; *) fail "package check: SLI-407: the node suggestion runs npx --no-install";; esac
fi

# Settings merge edge cases
new_repo empty-settings-repo
mkdir .claude; : > .claude/settings.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
if command -v jq >/dev/null 2>&1; then
  jq -e '(.hooks.Stop | length == 1) and (.hooks.PreToolUse | length == 1)' .claude/settings.json >/dev/null 2>&1 \
    && ok "installer: an empty settings.json becomes a valid settings file with both hooks" \
    || fail "installer: an empty settings.json becomes a valid settings file with both hooks ($(wc -c < .claude/settings.json | tr -d ' ') bytes)"
fi
new_repo fooled-settings-repo
mkdir .claude
printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo session-check.sh bash-guard.sh"}]}]}}' > .claude/settings.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(grep -c 'CLAUDE_PROJECT_DIR' .claude/settings.json)" -ge 2 ] \
  && ok "installer: a foreign hook that merely mentions our script names does not suppress the merge" \
  || fail "installer: a foreign hook that merely mentions our script names does not suppress the merge"
# an install from before the write protection has the guard on `Bash` only; re-running the installer widens it
new_repo widen-matcher-repo
mkdir .claude
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"sh \\"$CLAUDE_PROJECT_DIR/.slickrails/bash-guard.sh\\"","timeout":10}]}]}}' > .claude/settings.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q '"Bash|Edit|Write|MultiEdit|NotebookEdit"' .claude/settings.json && [ "$(grep -c 'bash-guard.sh' .claude/settings.json)" -eq 1 ] \
  && ok "installer: an old Bash-only guard is widened to the edit tools (no duplicate)" \
  || fail "installer: an old Bash-only guard is widened to the edit tools (no duplicate): $(tr -d '\n' < .claude/settings.json)"
new_repo symlink-settings-repo
mkdir .claude; printf '{"model":"x"}' > real-settings.json; ln -s ../real-settings.json .claude/settings.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
if [ -L .claude/settings.json ] && grep -q 'bash-guard.sh' real-settings.json; then ok "installer: a symlinked settings.json stays a symlink and the target gets the hooks"
else fail "installer: a symlinked settings.json stays a symlink and the target gets the hooks"; fi
new_repo shape-settings-repo
mkdir .claude; printf '{"hooks":{"Stop":{"oops":true}}}' > .claude/settings.json
INST_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$INST_OUT" in *"unexpected shape"*) ok "installer: names the reason when the settings have an unexpected shape";; *) fail "installer: names the reason when the settings have an unexpected shape";; esac
new_repo json-reason-repo
mkdir .claude; printf '{ not json' > .claude/settings.json
INST_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$INST_OUT" in *"not valid JSON"*) ok "installer: names the reason when the settings are not valid JSON";; *) fail "installer: names the reason when the settings are not valid JSON";; esac

# Our own hook directory written differently is still ours; a rerun after a hook manager appeared updates the status.
for HP in ".githooks/" "./.githooks"; do
  new_repo "hp-variant-repo"
  git config core.hooksPath "$HP"
  INST_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
  case "$INST_OUT" in *"NOT active"*) fail "installer: core.hooksPath '$HP' is our own directory, not a foreign hook manager";; *) ok "installer: core.hooksPath '$HP' is our own directory, not a foreign hook manager";; esac
done
new_repo status-rerun-repo
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
mkdir .husky; git config core.hooksPath .husky
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q 'NOT active' .slickrails/STATUS.md && ok "installer: a rerun after a hook manager appeared records it in .slickrails/STATUS.md" \
  || fail "installer: a rerun after a hook manager appeared records it in .slickrails/STATUS.md"
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(grep -c 'NOT active' .slickrails/STATUS.md)" = "1" ] && ok "installer: ...and does not repeat the line on every run" \
  || fail "installer: ...and does not repeat the line on every run"

# doctor: never runs project code, judges the configuration structurally
new_repo doctor2-src
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
git config core.hooksPath .githooks
printf 'touch "%s/doctor-side-effect"\nexit 3\n' "$WORK" >> .slickrails/config.sh
rm -f "$WORK/doctor-side-effect"
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"
[ ! -f "$WORK/doctor-side-effect" ] && ok "doctor: does not execute .slickrails/config.sh" || fail "doctor: does not execute .slickrails/config.sh"
new_repo doctor3-src
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
printf 'CHECK_TEST=""\nexit 3\n' > .slickrails/config.sh
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$DOC_OUT" in *"defines checks"*) fail "doctor: a config without any check is not reported as 'defines checks'";; *) ok "doctor: a config without any check is not reported as 'defines checks'";; esac
printf 'CHECK_TEST="npm test"\nif then\n' > .slickrails/config.sh
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
[ "$DOC_RC" -ne 0 ] && ok "doctor: a config with a syntax error is a problem (exit $DOC_RC)" || fail "doctor: a config with a syntax error is a problem"
printf 'CHECK_TEST="npm test"\n' > .slickrails/config.sh
git config core.hooksPath .githooks
rm .slickrails/bash-guard.sh
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
[ "$DOC_RC" -ne 0 ] && ok "doctor: a configured but missing bash-guard.sh is a problem" || fail "doctor: a configured but missing bash-guard.sh is a problem"
cp "$KIT_DIR/templates/bash-guard.sh" .slickrails/bash-guard.sh
printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"sh \\"$CLAUDE_PROJECT_DIR/.slickrails/session-check.sh\\""}]}]}}' > .claude/settings.json
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
[ "$DOC_RC" -ne 0 ] && ok "doctor: a Stop hook without the Bash guard in settings is a problem" || fail "doctor: a Stop hook without the Bash guard in settings is a problem"
sh "$KIT_DIR/install.sh" >/dev/null 2>&1      # re-merge the guard
mkdir -p .husky; for H in pre-commit commit-msg pre-push post-merge; do printf '#!/bin/sh\nsh .githooks/%s "$@"\n' "$H" > ".husky/$H"; done
git config core.hooksPath .husky
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
[ "$DOC_RC" -eq 0 ] && ok "doctor: a hook manager that calls .githooks/* counts as chained (exit 0)" || fail "doctor: a hook manager that calls .githooks/* counts as chained (exit $DOC_RC)"
git config --unset core.hooksPath
DOC_OUT="$(CI=true sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
[ "$DOC_RC" -eq 0 ] && ok "doctor: in CI a missing core.hooksPath is a warning, not a failure" || fail "doctor: in CI a missing core.hooksPath is a warning, not a failure (exit $DOC_RC)"

# doctor self-test: installed is not working — the guard and pre-commit get a probe each and must answer right
new_repo doctor-probe-repo
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json   # a test command: an empty CHECK_TEST is a doctor problem of its own
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
git config core.hooksPath .githooks
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
case "$DOC_OUT" in *"ok       Bash guard blocks a --no-verify probe"*) ok "doctor: the installed Bash guard is probed and blocks";; *) fail "doctor: the installed Bash guard is probed and blocks";; esac
case "$DOC_OUT" in *"ok       pre-commit blocks a staged test key"*) ok "doctor: the installed pre-commit hook is probed and blocks a key";; *) fail "doctor: the installed pre-commit hook is probed and blocks a key";; esac
[ "$DOC_RC" -eq 0 ] && ok "doctor: a working install passes its self-test (exit 0)" || fail "doctor: a working install passes its self-test (exit $DOC_RC)"
# (a guard or pre-commit that differs from the kit is not probed: see the SLI-324 section)

# Protection script: what is compared, which values are accepted, what the stub insists on
PROT_BACK="$PWD"; protect_setup   # its own repo and stub: this block may run without the honesty section (SLI-357)
protect "$RB_ON" X=1
tr -d '\n ' < "$WORK/gh.body" 2>/dev/null | grep -q '"contexts":\["ci","gitleaks","audit","size"\]' \
  && ok "protection: the request carries the required contexts" || fail "protection: the request carries the required contexts"
protect '{"required_status_checks":{"strict":true,"contexts":["ci"]},"enforce_admins":{"enabled":true}}' X=1
[ "$PR_RC" -ne 0 ] && case "$PR_OUT" in *MISMATCH*) ok "protection: differing status check contexts fail with MISMATCH";; *) fail "protection: differing contexts name the MISMATCH";; esac \
  || fail "protection: differing status check contexts fail (exit $PR_RC)"
protect '{"required_status_checks":{"strict":false,"contexts":["ci","gitleaks","audit","size"]},"enforce_admins":{"enabled":true}}' X=1
[ "$PR_RC" -ne 0 ] && ok "protection: strict=false (branch need not be up to date) is a MISMATCH" || fail "protection: strict=false is a MISMATCH"
protect '{"required_status_checks":{"strict":true,"contexts":["ci","gitleaks","audit","size"]},"enforce_admins":{"enabled":true},"required_pull_request_reviews":{"required_approving_review_count":1}}' X=1
[ "$PR_RC" -ne 0 ] && ok "protection: a review requirement nobody asked for (1 approval instead of 0) is a MISMATCH" \
  || fail "protection: a review requirement nobody asked for is a MISMATCH (exit 0)"
protect '{"required_status_checks":{"strict":true,"contexts":["ci","gitleaks","audit","size"]},"enforce_admins":{"enabled":true},"required_pull_request_reviews":{"required_approving_review_count":0}}' REQUIRE_PR=0
[ "$PR_RC" -ne 0 ] && ok "protection: with REQUIRE_PR=0 a PR requirement GitHub kept is a MISMATCH, not 'PRs are NOT required'" \
  || fail "protection: with REQUIRE_PR=0 a PR requirement GitHub kept is a MISMATCH (exit 0)"
protect "$RB_OFF" ENFORCE_ADMINS=off
grep -q '"enforce_admins": false' "$WORK/gh.body" 2>/dev/null && ok "protection: ENFORCE_ADMINS=off means off" || fail "protection: ENFORCE_ADMINS=off means off"
protect "$RB_ON" ENFORCE_ADMINS=maybe
[ "$PR_RC" -ne 0 ] && [ ! -f "$WORK/gh.body" ] && ok "protection: an unknown ENFORCE_ADMINS value stops before anything is sent" \
  || fail "protection: an unknown ENFORCE_ADMINS value stops before anything is sent (exit $PR_RC)"
cd "$PROT_BACK"

# ---- package check: the lookups end 8 s after the guard started, inside the hook's 10 s timeout ----
# The guard spends a few seconds before it starts the package check (about 2.5 s on a Windows runner), and a hook
# past its timeout does not block. So the guard hands dep-check its own start (SLICKRAILS_GUARD_START) and the lookups
# end 8 s after it. A value that is no whole number, has a leading zero, or lies in the future, is ignored: dep-check's
# own 7 s, as before. In the foreground (no temporary folder) the new scan and the safety net still follow dep-check,
# so there the guard hands it a start 2 s earlier, and keeps those 2 s for them.
depfix_setup
mkdir -p "$WORK/budget-bin" "$WORK/budget-slow" "$WORK/budget-guard"
# date +%s reads a clock file, so the budget left is exact; other formats go to the real date
printf '#!/bin/sh\nif [ "$1" = "+%%s" ] && [ $# -eq 1 ]; then cat "$BUDGET_CLOCK"; else exec "%s" "$@"; fi\n' "$(command -v date)" > "$WORK/budget-bin/date"
# curl records the --max-time it was given, moves the clock on by it (each request takes all the time it may), then
# answers from the package check's fixtures
cat > "$WORK/budget-bin/curl" <<'STUB'
#!/bin/sh
MT=none; P=""
for A in "$@"; do [ "$P" = "--max-time" ] && MT="$A"; P="$A"; done
echo "$MT" >> "$BUDGET_MT_LOG"
case "$MT" in ''|*[!0-9]*) ;; *) echo $(( $(cat "$BUDGET_CLOCK") + MT )) > "$BUDGET_CLOCK";; esac
exec "$BUDGET_CURL" "$@"
STUB
chmod +x "$WORK/budget-bin/date" "$WORK/budget-bin/curl"
fix "https://api.npmjs.org/downloads/point/last-week/popular-two"   '{"downloads":50000,"package":"popular-two"}'
fix "https://api.npmjs.org/downloads/point/last-week/popular-three" '{"downloads":50000,"package":"popular-three"}'
BUDGET_NOW=1000000
budget_dc() { # budget_dc <SLICKRAILS_GUARD_START value> [packages]: dep-check on "npm install <packages>" (lodash), the
  # clock set to BUDGET_NOW -> BD_OUT BD_RC BD_MT
  : > "$DEPFIX/requests.log"; : > "$WORK/budget-mt"; echo "$BUDGET_NOW" > "$WORK/budget-clock"
  BD_OUT="$(printf 'npm install %s\n' "${2:-lodash}" | env -u SLICKRAILS_GUARD_START SLICKRAILS_GUARD_START="$1" BUDGET_CLOCK="$WORK/budget-clock" \
    BUDGET_MT_LOG="$WORK/budget-mt" BUDGET_CURL="$DEPFIX/bin/curl" HOME="$DEPFIX/home" NPM_CONFIG_REGISTRY='' PIP_INDEX_URL='' \
    PATH="$WORK/budget-bin:$PATH" sh "$KIT_DIR/templates/dep-check.sh" 2>&1)"; BD_RC=$?
  BD_MT="$(tr '\n' ' ' < "$WORK/budget-mt")"
}
budget_dc "$((BUDGET_NOW - 8))"
[ "$BD_RC" -eq 0 ] && [ ! -s "$DEPFIX/requests.log" ] && case "$BD_OUT" in *"not checked"*lodash*) true;; *) false;; esac \
  && ok "package check: started 8 s after the guard, nothing is looked up: not checked, exit 0, no request" \
  || fail "package check: started 8 s after the guard, nothing is looked up: not checked, exit 0, no request (exit $BD_RC, requests: $(tr '\n' ' ' < "$DEPFIX/requests.log"), out: $BD_OUT)"
budget_dc "$((BUDGET_NOW - 6))"
[ "$BD_RC" -eq 0 ] && [ "$BD_MT" = "2 " ] \
  && ok "package check: started 6 s after the guard, a lookup gets the 2 s that are left (--max-time 2)" \
  || fail "package check: started 6 s after the guard, a lookup gets the 2 s that are left (exit $BD_RC, --max-time: $BD_MT)"
# ignored means dep-check's own 7 s: three lookups of 3 s each get 3, 3 and the 1 s left (a future start taken as
# the start would leave each one 3 s). A leading zero is ignored too: the shell's arithmetic reads it as octal, which
# stops dep-check ("Illegal number", exit 2 under dash, which the guard would take for a block) or shifts the start.
for BD_V in "$((BUDGET_NOW + 100))" abc '' "0$((BUDGET_NOW - 2))" 0 00; do
  budget_dc "$BD_V" 'lodash popular-two popular-three'
  [ "$BD_RC" -eq 0 ] && [ "$BD_MT" = "3 3 1 " ] && grep -q 'last-week/popular-three' "$DEPFIX/requests.log" \
    && case "$BD_OUT" in *[Ii]llegal*|*"too great"*|*"not checked"*) false;; *) true;; esac \
    && ok "package check: a guard start that is in the future, no number, empty or with a leading zero is ignored ('$BD_V': 7 s of its own, --max-time 3 3 1)" \
    || fail "package check: a guard start that is in the future, no number, empty or with a leading zero is ignored ('$BD_V': exit $BD_RC, --max-time: $BD_MT, wanted 3 3 1, out: $BD_OUT)"
done
# the boundary: a guard start in the same second as dep-check's own start counts, so the lookups have 8 s: 3, 3, 2
budget_dc "$BUDGET_NOW" 'lodash popular-two popular-three'
[ "$BD_RC" -eq 0 ] && [ "$BD_MT" = "3 3 2 " ] \
  && ok "package check: a guard start in dep-check's own second counts: 8 s, --max-time 3 3 2" \
  || fail "package check: a guard start in dep-check's own second counts: 8 s (exit $BD_RC, --max-time: $BD_MT, wanted 3 3 2)"
# the guard sets the start itself, in both ways it calls dep-check (in the background, and in the foreground when there
# is no temporary folder): an inherited value is replaced, and the checked command cannot set it (it is data, never run)
cp "$KIT_DIR/templates/bash-guard.sh" "$WORK/budget-guard/bash-guard.sh"
cat > "$WORK/budget-guard/dep-check.sh" <<'STUB'
cat > /dev/null
printf '%s\n' "${SLICKRAILS_GUARD_START-unset}" > "$BUDGET_GOT"
STUB
budget_guard() { # budget_guard <command> [ENV=value...]: the guard copy with a dep-check that writes what it got -> BG_GOT BG_T0 BG_T1
  BG_CMD="$1"; shift; rm -f "$WORK/budget-got"; BG_T0="$(date +%s)"
  printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$BG_CMD" \
    | env -u SLICKRAILS_GUARD_START BUDGET_GOT="$WORK/budget-got" "$@" sh "$WORK/budget-guard/bash-guard.sh" >/dev/null 2>&1
  BG_T1="$(date +%s)"; BG_GOT="$(cat "$WORK/budget-got" 2>/dev/null)"
}
# budget_fresh [seconds]: dep-check got the guard's own start, less the seconds given, while the guard ran
budget_fresh() { case "$BG_GOT" in ''|*[!0-9]*) return 1;; esac
  [ "$BG_GOT" -ge "$((BG_T0 - ${1:-0}))" ] && [ "$BG_GOT" -le "$((BG_T1 - ${1:-0}))" ]; }
budget_guard 'npm install lodash' SLICKRAILS_GUARD_START="$(( $(date +%s) - 100 ))"
budget_fresh && ok "bash-guard: an inherited SLICKRAILS_GUARD_START is replaced by the guard's own start" \
  || fail "bash-guard: an inherited SLICKRAILS_GUARD_START is replaced by the guard's own start (dep-check got: $BG_GOT, guard ran $BG_T0-$BG_T1)"
budget_guard 'npm install lodash' SLICKRAILS_GUARD_START="$(( $(date +%s) - 100 ))" TMPDIR="$WORK/budget-no-such-dir"
budget_fresh 2 && ok "bash-guard: ...also in the foreground (no temporary folder), there 2 s earlier for the checks that follow" \
  || fail "bash-guard: ...also in the foreground (no temporary folder), there 2 s earlier for the checks that follow (dep-check got: $BG_GOT, wanted the guard's start less 2, guard ran $BG_T0-$BG_T1)"
budget_guard 'SLICKRAILS_GUARD_START=1 npm install lodash'
budget_fresh && ok "bash-guard: SLICKRAILS_GUARD_START in the checked command does not reach dep-check (it gets the guard's own start)" \
  || fail "bash-guard: SLICKRAILS_GUARD_START in the checked command does not reach dep-check (dep-check got: $BG_GOT, guard ran $BG_T0-$BG_T1)"
# a slow registry that honours --max-time: with the guard started 5 s ago, the lookups end by its deadline, well inside
# the hook's 10 s (at most 8 s after the guard's start, about 9 s with whole seconds); what had no time is not checked
cat > "$WORK/budget-slow/curl" <<'STUB'
#!/bin/sh
OUT=""; URL=""; MT=3
while [ $# -gt 0 ]; do case "$1" in -o) OUT="$2"; shift;; --max-time) MT="$2"; shift;; -w|-H) shift;; -*) ;; *) URL="$1";; esac; shift; done
echo "$MT" >> "$BUDGET_MT_LOG"
if [ "$MT" -lt 3 ]; then sleep "$MT"; exit 28; fi
sleep 2.9
case "$URL" in
  *downloads*) printf '{"downloads":5}' > "$OUT";;
  *) printf '{"time":{"created":"2015-01-01T00:00:00.000Z"}}' > "$OUT";;
esac
printf 200
STUB
chmod +x "$WORK/budget-slow/curl"
: > "$WORK/budget-mt"; BS_START="$(( $(date +%s) - 5 ))"
BS_OUT="$(printf 'npm install slow-one slow-two slow-three\n' | env SLICKRAILS_GUARD_START="$BS_START" BUDGET_MT_LOG="$WORK/budget-mt" \
  HOME="$DEPFIX/home" NPM_CONFIG_REGISTRY='' PATH="$WORK/budget-slow:$PATH" sh "$KIT_DIR/templates/dep-check.sh" 2>&1)"; BS_RC=$?
BS_T="$(( $(date +%s) - BS_START ))"
# the cut itself, not only the wall clock: every request got 1 to 3 s, and all together no more than the 3 s left of
# the guard's 8 s, plus 1 s from whole seconds (dep-check's own 7 s would give 3 3 1)
BS_MT_OK=1; BS_SUM=0
while read -r BS_M; do case "$BS_M" in [1-3]) BS_SUM=$((BS_SUM + BS_M));; *) BS_MT_OK=0;; esac; done < "$WORK/budget-mt"
[ -s "$WORK/budget-mt" ] && [ "$BS_MT_OK" -eq 1 ] && [ "$BS_SUM" -le 4 ] \
  && [ "$BS_RC" -eq 0 ] && [ "$BS_T" -le 9 ] && case "$BS_OUT" in *"not checked"*) true;; *) false;; esac \
  && ok "package check: a slow registry ends at the guard's deadline, inside the hook's timeout, and says what was not checked" \
  || fail "package check: a slow registry ends at the guard's deadline (exit $BS_RC after ${BS_T} s from the guard's start, --max-time: $(tr '\n' ' ' < "$WORK/budget-mt"), out: $BS_OUT)"

# ---- installer honesty, round 3 (Codex review of eb0e69a): no jq on the machine ----
depfix_setup
# NOJQ_NODE = a PATH with node but without jq; NOJQ_NONE = a PATH with neither (system tools only).
nojq_setup
# without jq and node the guard matches the raw hook JSON: an Edit on a guardrail file is still caught
printf '{"tool_name":"Edit","tool_input":{"file_path":"/r/.slickrails/bash-guard.sh"}}' | env PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1
[ $? -eq 2 ] && ok "bash-guard without jq and node: an Edit on the guard script is still blocked" || fail "bash-guard without jq and node: an Edit on the guard script is still blocked"
printf '{"tool_name":"Edit","tool_input":{"file_path":"/r/src/app.ts"}}' | env PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1
[ $? -eq 0 ] && ok "bash-guard without jq and node: an Edit on ordinary code passes" || fail "bash-guard without jq and node: an Edit on ordinary code passes"
# stack detection without node: the package.json scripts are read as text (SLI-190)
new_repo stack-nonode-py
printf '{"name":"t","devDependencies":{"prettier":"^3.0.0"}}' > package.json; printf 'requests\n' > requirements.txt; mkdir tests
PATH="$NOJQ_BASE" sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q '^CHECK_TEST="python3 -m pytest -q"$' .slickrails/config.sh \
  && ok "stack without node: a helper package.json next to requirements.txt is still Python" || fail "stack without node: a helper package.json next to requirements.txt is still Python ($(grep '^CHECK_TEST=' .slickrails/config.sh))"
new_repo stack-nonode-yarn
printf '{"name":"t","scripts":{"test":"jest"}}' > package.json; : > yarn.lock; printf 'requests\n' > requirements.txt
PATH="$NOJQ_BASE" sh "$KIT_DIR/install.sh" >/dev/null 2>&1
grep -q '^CHECK_TEST="yarn run test"$' .slickrails/config.sh \
  && ok "stack without node: a package.json test script is found as text (yarn run test)" || fail "stack without node: a package.json test script is found as text ($(grep '^CHECK_TEST=' .slickrails/config.sh))"
# the package check without jq and node: the decoys must not win there either
# (an outside review saw both fail once in an Ubuntu container: registry settings of the host are cleared here, and a
# failure prints what the check said and which tools it found, so the next one can be told apart from a host quirk)
for DC in "npm install decoy-npm" "pip install decoy-py" "composer require fresh/thing" "composer require evil/decoy"; do
  printf '%s\n' "$DC" | env -u NPM_CONFIG_REGISTRY -u npm_config_registry -u PIP_INDEX_URL -u UV_INDEX_URL -u UV_DEFAULT_INDEX \
    HOME="$DEPFIX/home" PATH="$DEPFIX/bin:$NOJQ_BASE" sh "$KIT_DIR/templates/dep-check.sh" >"$DEPFIX/nojq.out" 2>&1
  DC_RC=$?
  if [ "$DC_RC" -eq 2 ]; then ok "package check without jq and node: $DC is still judged by the registry's date"
  else
    fail "package check without jq and node: $DC is still judged by the registry's date (exit $DC_RC: $(head -3 "$DEPFIX/nojq.out" | tr '\n' ' ')| tools: $(for T in awk sed grep sort date mktemp; do printf '%s=%s ' "$T" "$(PATH="$NOJQ_BASE" command -v "$T" >/dev/null 2>&1 && echo yes || echo NO)"; done)| /etc/pip.conf: $([ -f /etc/pip.conf ] && echo present || echo none))"
  fi
done
# SLI-176: a guard without jq and node, a package check without curl — each says so once per session, never red.
# The hint has to reach the host: stderr of a PreToolUse hook that exits 0 is shown to neither Claude nor the human
# (Claude Code and Codex hooks docs), so it is JSON on stdout (guard_hint)
new_repo guard-hints
GH_IN() { printf '{"session_id":"%s","tool_name":"Bash","tool_input":{"command":"%s"}}' "$1" "$2"; }
GH_OUT="$(GH_IN s1 'ls' | env PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" 2>"$WORK/gh-err")"; GH_RC=$?
GH_OUT2="$(GH_IN s1 'ls -a' | env PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"; GH_RC2=$?
GH_OUT3="$(GH_IN s2 'ls' | env PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" 2>/dev/null)"
[ "$GH_RC" -eq 0 ] && [ "$GH_RC2" -eq 0 ] && guard_hint "$GH_OUT" "jq and node not found" \
  && [ -z "$GH_OUT2" ] && guard_hint "$GH_OUT3" "jq and node not found" \
  && ok "bash-guard without jq and node: one hint per session as hook JSON (systemMessage + additionalContext), not red" \
  || fail "bash-guard without jq and node: one hint per session as hook JSON (systemMessage + additionalContext), not red (rc $GH_RC/$GH_RC2: stdout [$GH_OUT] stderr [$(cat "$WORK/gh-err")] [$GH_OUT2] [$GH_OUT3])"
# SLI-332: hook JSON without a session_id. The host process that runs the hooks (the first ancestor that is no shell)
# stands for the session: awk plays two hosts here, each runs the guard through a shell script. Every host gets the
# note once — a host before it must not use it up for good.
GH_HOST="$WORK/gh-host.sh"
cat > "$GH_HOST" <<GHEOF
#!/bin/sh
for C in 1 2; do
  printf '%s' '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | env HOME="\$1" PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" > "\$2.\$C" 2>/dev/null
done
GHEOF
gh_host() { awk -v h="$GH_HOST" -v home="$1" -v o="$2" 'BEGIN { exit system("sh \"" h "\" \"" home "\" \"" o "\"") }'; }
mkdir -p "$WORK/gh-home"
gh_host "$WORK/gh-home" "$WORK/gh-a"; gh_host "$WORK/gh-home" "$WORK/gh-b"
guard_hint "$(cat "$WORK/gh-a.1")" "jq and node not found" && [ ! -s "$WORK/gh-a.2" ] && guard_hint "$(cat "$WORK/gh-b.1")" "jq and node not found" && [ ! -s "$WORK/gh-b.2" ] \
  && ok "bash-guard: hook JSON without session_id — one note per host session, a second session gets its own" \
  || fail "bash-guard: hook JSON without session_id — one note per host session, a second session gets its own ([$(cat "$WORK/gh-a.1")] [$(cat "$WORK/gh-a.2")] [$(cat "$WORK/gh-b.1")] [$(cat "$WORK/gh-b.2")])"
# ...and outside a repository: the note comes, its marker goes to the user's cache folder, nothing lands in the
# current folder
mkdir -p "$WORK/gh-norepo/here"; GH_BACK="$PWD"; cd "$WORK/gh-norepo/here" || exit 1
if git rev-parse --git-dir >/dev/null 2>&1; then printf 'SKIP  bash-guard: outside a repository (skip: %s is inside one)\n' "$WORK"
else
  gh_host "$WORK/gh-norepo-home" "$WORK/gh-c"
  guard_hint "$(cat "$WORK/gh-c.1")" "jq and node not found" && [ ! -s "$WORK/gh-c.2" ] && [ -z "$(ls -A .)" ] \
    && ok "bash-guard: outside a repository the note comes once per session, and nothing is created in the current folder" \
    || fail "bash-guard: outside a repository the note comes once per session, and nothing is created in the current folder ([$(cat "$WORK/gh-c.1")] [$(cat "$WORK/gh-c.2")] here: $(ls -A . | tr '\n' ' '))"
  GH_OUT="$(GH_IN sl341-relative 'ls' | env HOME="$WORK/gh-xdg-home" XDG_CACHE_HOME=relative-cache PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" 2>/dev/null)"
  GH_OUT2="$(GH_IN sl341-relative 'ls' | env HOME="$WORK/gh-xdg-home" XDG_CACHE_HOME=relative-cache PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" 2>/dev/null)"
  guard_hint "$GH_OUT" "jq and node not found" && [ -z "$GH_OUT2" ] && [ ! -e relative-cache ] \
    && [ -d "$WORK/gh-xdg-home/.cache/slickrails" ] \
    && ok "bash-guard: a relative XDG cache path is ignored and the marker goes under HOME" \
    || fail "bash-guard: a relative XDG cache path is ignored and the marker goes under HOME (here: $(ls -A . | tr '\n' ' '))"
  GH_OUT="$(GH_IN sl341-absolute 'ls' | env HOME="$WORK/gh-xdg-home" XDG_CACHE_HOME="$WORK/gh-xdg-cache" PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" 2>/dev/null)"
  guard_hint "$GH_OUT" "jq and node not found" && [ -d "$WORK/gh-xdg-cache/slickrails" ] \
    && ok "bash-guard: an absolute XDG cache path is used" \
    || fail "bash-guard: an absolute XDG cache path is used"
fi
cd "$GH_BACK" || exit 1
# the marker is used up only once the note is out (SLI-334): a host that closed stdout gets the note on the next call
# stdout is closed by the shell that starts the guard, after env: a Rust env (uutils, Ubuntu 26.04's default) opens
# /dev/null on a closed fd 0-2 before it runs anything, so `env ... >&-` hands the guard a working stdout there
GH_IN s7 'ls' | env PATH="$NOJQ_BASE" sh -c 'exec sh "$0" >&-' "$KIT_DIR/templates/bash-guard.sh" 2>/dev/null
GH_OUT="$(GH_IN s7 'ls -a' | env PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" 2>/dev/null)"
guard_hint "$GH_OUT" "jq and node not found" \
  && ok "bash-guard: a note that could not be written does not use up the session's one note" \
  || fail "bash-guard: a note that could not be written does not use up the session's one note (stdout [$GH_OUT])"
# without jq and node the guard reads the raw JSON: a real $'..' next to -c / GIT_CONFIG_ still blocks there
for NJ_CMD in "git -c \$'core.hooks\\\\x50ath=/dev/null' commit -m x" \
  "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=\$'core.hooks\\\\x50ath' GIT_CONFIG_VALUE_0=/dev/null git commit -m x"; do
  printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$NJ_CMD" \
    | env HOME="$WORK/nj-home" XDG_CACHE_HOME="$WORK/nj-cache" PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1
  NJ_RC=$?
  [ "$NJ_RC" -eq 2 ] && ok "bash-guard without jq and node: blocks a real \$'..' next to a config option ($NJ_CMD)" \
    || fail "bash-guard without jq and node: blocks a real \$'..' next to a config option ($NJ_CMD, exit $NJ_RC)"
done
# a blocked call: the agent reads stderr as the block reason, so the hint rides along there and is used up
GH_OUT="$(GH_IN s6 'git commit --no-verify -m x' | env PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" 2>&1 >/dev/null)"; GH_RC=$?
GH_OUT2="$(GH_IN s6 'ls' | env PATH="$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"
[ "$GH_RC" -eq 2 ] && case "$GH_OUT" in *"blocked"*"jq and node not found"*) true;; *) false;; esac && [ -z "$GH_OUT2" ] \
  && ok "bash-guard without jq and node: a blocked first call carries the hint in its block reason, once" \
  || fail "bash-guard without jq and node: a blocked first call carries the hint in its block reason, once (rc $GH_RC: [$GH_OUT] [$GH_OUT2])"
if command -v jq >/dev/null 2>&1; then
  GH_OUT="$(GH_IN s3 'ls' | sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"
  [ -z "$GH_OUT" ] && ok "bash-guard with jq: no hint" || fail "bash-guard with jq: no hint ($GH_OUT)"
  rm -rf "$WORK/nocurl"; cp -R "$NOJQ_BASE" "$WORK/nocurl"; rm -f "$WORK/nocurl/curl"; tool_launcher "$(command -v jq)" "$WORK/nocurl/jq"
  GH_OUT="$(GH_IN s4 'npm install lodash' | env PATH="$WORK/nocurl" sh "$KIT_DIR/templates/bash-guard.sh" 2>/dev/null)"; GH_RC=$?
  GH_OUT2="$(GH_IN s4 'npm install left-pad' | env PATH="$WORK/nocurl" sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"; GH_RC2=$?
  [ "$GH_RC" -eq 0 ] && [ "$GH_RC2" -eq 0 ] && guard_hint "$GH_OUT" "curl not found in the hook PATH — the package check is off" && [ -z "$GH_OUT2" ] \
    && ok "package check without curl: one hint per session, the install goes through" \
    || fail "package check without curl: one hint per session, the install goes through (rc $GH_RC/$GH_RC2: [$GH_OUT] [$GH_OUT2])"
  GH_OUT="$(GH_IN s6 'composer require fresh/thing' | env PATH="$WORK/nocurl" sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"; GH_RC=$?
  [ "$GH_RC" -eq 0 ] && case "$GH_OUT" in *"curl not found"*) true;; *) false;; esac \
    && ok "package check without curl: composer require goes through, with the hint" \
    || fail "package check without curl: composer require goes through, with the hint (rc $GH_RC: [$GH_OUT])"
  GH_OUT="$(GH_IN sl341-noninstall 'npm ci && npm run x && composer install && pnpm -r build && uv sync && poetry install && pip -q list && yarn workspace a run b' \
    | env PATH="$WORK/nocurl" sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"; GH_RC=$?
  [ "$GH_RC" -eq 0 ] && [ -z "$GH_OUT" ] \
    && ok "package check without curl: non-install commands give no hint" \
    || fail "package check without curl: non-install commands give no hint (rc $GH_RC: [$GH_OUT])"
  : > "$DEPFIX/requests.log"
  GH_OUT="$(GH_IN s5 'npm install lodash' | HOME="$DEPFIX/home" PIP_INDEX_URL='' NPM_CONFIG_REGISTRY='' PATH="$DEPFIX/bin:$PATH" sh "$KIT_DIR/templates/bash-guard.sh" 2>&1)"
  [ -z "$GH_OUT" ] && grep -q lodash "$DEPFIX/requests.log" && ok "package check with curl: no hint, the registry is asked" \
    || fail "package check with curl: no hint, the registry is asked ($GH_OUT)"
fi

FOOLED='{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo .slickrails/session-check.sh .slickrails/bash-guard.sh"}]}]}}'

if [ -n "$NODE_BIN" ] && command -v jq >/dev/null 2>&1; then
  new_repo nojq-node-repo
  mkdir .claude; printf '%s' "$FOOLED" > .claude/settings.json
  PATH="$NOJQ_NODE:$NOJQ_BASE" sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  [ "$(grep -c 'CLAUDE_PROJECT_DIR' .claude/settings.json)" -ge 2 ] \
    && ok "installer without jq (node only): a foreign hook that mentions our script paths does not suppress the merge" \
    || fail "installer without jq (node only): a foreign hook that mentions our script paths does not suppress the merge"
  # the guard parses the hook JSON with node, so a harmless quoted mention passes without jq as well
  gn() { jq -cn --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}' | env PATH="$NOJQ_NODE:$NOJQ_BASE" sh "$KIT_DIR/templates/bash-guard.sh" >/dev/null 2>&1; GN_RC=$?; }
  gn 'echo "release notes mention git commit --no-verify"'
  [ "$GN_RC" -eq 0 ] && ok "bash-guard without jq (node only): a quoted mention of --no-verify passes" || fail "bash-guard without jq (node only): a quoted mention of --no-verify passes (exit $GN_RC)"
  gn 'git commit --no-verify -m x'
  [ "$GN_RC" -eq 2 ] && ok "bash-guard without jq (node only): still blocks git commit --no-verify" || fail "bash-guard without jq (node only): still blocks git commit --no-verify (exit $GN_RC)"
fi

if command -v jq >/dev/null 2>&1; then
  # same trap with jq: a foreign command that names our script PATHS (echo, extra arguments) is not our hook
  new_repo fooled-paths-repo
  mkdir .claude; printf '%s' "$FOOLED" > .claude/settings.json
  sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  jq -e '(.hooks.Stop | length == 2) and (.hooks.PreToolUse | length == 1)' .claude/settings.json >/dev/null 2>&1 \
    && ok "installer (jq): a foreign command that names our script paths does not suppress the merge" \
    || fail "installer (jq): a foreign command that names our script paths does not suppress the merge"
  sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  jq -e '(.hooks.Stop | length == 2) and (.hooks.PreToolUse | length == 1)' .claude/settings.json >/dev/null 2>&1 \
    && ok "installer (jq): ...and a rerun does not add the hooks a second time" \
    || fail "installer (jq): ...and a rerun does not add the hooks a second time"

  new_repo nojq-none-repo
  mkdir .claude; printf '%s' "$FOOLED" > .claude/settings.json
  INST_OUT="$(PATH="$NOJQ_BASE" sh "$KIT_DIR/install.sh" 2>&1)"
  [ "$(cat .claude/settings.json)" = "$FOOLED" ] && ok "installer with neither jq nor node: the settings file is left untouched" \
    || fail "installer with neither jq nor node: the settings file is left untouched"
  case "$INST_OUT" in *"neither jq nor node"*) ok "installer with neither jq nor node: says why nothing was merged";; *) fail "installer with neither jq nor node: says why nothing was merged ($(printf '%s' "$INST_OUT" | grep -i -m3 'settings\|error\|not found\|jq' | tr '\n' ' '))";; esac
  git config core.hooksPath .githooks
  DOC_OUT="$(PATH="$NOJQ_BASE" sh "$KIT_DIR/install.sh" doctor 2>&1)"
  case "$DOC_OUT" in
    *"Stop hook is configured"*|*"Bash guard (no --no-verify) is configured"*) fail "doctor with neither jq nor node: must not claim the hooks are configured";;
    *"cannot verify"*) ok "doctor with neither jq nor node: says it cannot verify the hooks";;
    *) fail "doctor with neither jq nor node: says it cannot verify the hooks ($(printf '%s' "$DOC_OUT" | tail -4 | tr '\n' ' '))";;
  esac
fi

# A repo path with a space: our own hook command is quoted as one token and must be recognised (Codex review of 1c76677).
space_hook_case() { # <description> <PATH for the installer>
  new_repo "space repo"
  mkdir .claude
  printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"sh \\"%s/.slickrails/session-check.sh\\""}]}]}}' "$PWD" > .claude/settings.json
  env PATH="$2" sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  cp .claude/settings.json "$WORK/space-settings.after1"
  env PATH="$2" sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  SPACE_STOPS="$(jq '.hooks.Stop | length' .claude/settings.json 2>/dev/null)"
  SPACE_GUARDS="$(jq '.hooks.PreToolUse | length' .claude/settings.json 2>/dev/null)"
  if [ "$SPACE_STOPS" = "1" ] && [ "$SPACE_GUARDS" = "1" ] && cmp -s .claude/settings.json "$WORK/space-settings.after1"; then ok "$1"
  else fail "$1 (Stop hooks: $SPACE_STOPS, guards: $SPACE_GUARDS; wanted 1 and 1, unchanged on rerun)"; fi
}
if command -v jq >/dev/null 2>&1; then
  space_hook_case "installer (jq): a quoted hook command with a space in the repo path counts as installed" "$PATH"
  [ -n "$NODE_BIN" ] && space_hook_case "installer (node only): a quoted hook command with a space in the repo path counts as installed" "$NOJQ_NODE:$NOJQ_BASE"
fi

# A repo path containing a double quote: the quote is shell-escaped inside the hook command (Codex review of 689aee9).
quote_hook_case() { # <description> <PATH for the installer> <agent flag> <hooks file> <event key to count>
  new_repo 'quote"repo'
  QPATH="$(printf '%s' "$PWD" | sed 's/"/\\"/g')"
  mkdir -p "$(dirname "$4")"
  jq -n --arg c "sh \"${QPATH}/.slickrails/session-check.sh\"" '{hooks:{Stop:[{hooks:[{type:"command",command:$c}]}]}}' > "$4"
  env PATH="$2" sh "$KIT_DIR/install.sh" "$3" >/dev/null 2>&1
  cp "$4" "$WORK/quote-hooks.after1"
  env PATH="$2" sh "$KIT_DIR/install.sh" "$3" >/dev/null 2>&1
  Q_STOPS="$(jq '.hooks.Stop | length' "$4" 2>/dev/null)"
  if [ "$Q_STOPS" = "1" ] && cmp -s "$4" "$WORK/quote-hooks.after1"; then ok "$1"
  else fail "$1 (Stop hooks: $Q_STOPS, wanted 1 and an unchanged rerun)"; fi
}
if command -v jq >/dev/null 2>&1; then
  quote_hook_case "installer (jq): an escaped double quote in the repo path does not duplicate the Claude Stop hook" "$PATH" "--agent=claude" .claude/settings.json
  quote_hook_case "installer (jq): an escaped double quote in the repo path does not duplicate the Codex Stop hook" "$PATH" "--agent=codex" .codex/hooks.json
  [ -n "$NODE_BIN" ] && quote_hook_case "installer (node only): an escaped double quote in the repo path does not duplicate the Stop hook" "$NOJQ_NODE:$NOJQ_BASE" "--agent=codex" .codex/hooks.json
fi

# has_hook's node branch knows the Codex template's root lookup in front of the script (SLI-210): a second init
# must not add the hooks again, and doctor must find them.
if [ -n "$NODE_BIN" ] && command -v jq >/dev/null 2>&1; then
  new_repo codex-node-only-repo
  git config core.hooksPath .githooks
  PATH="$NOJQ_NODE:$NOJQ_BASE" sh "$KIT_DIR/install.sh" --agent=codex >/dev/null 2>&1
  PATH="$NOJQ_NODE:$NOJQ_BASE" sh "$KIT_DIR/install.sh" --agent=codex >/dev/null 2>&1
  CXN_COUNTS="$(jq -c '[(.hooks.Stop | length), (.hooks.PreToolUse | length)]' .codex/hooks.json 2>/dev/null)"
  [ "$CXN_COUNTS" = "[1,1]" ] && ok "installer (node only): a fresh Codex install run twice has 1 Stop and 1 PreToolUse entry" \
    || fail "installer (node only): a fresh Codex install run twice has 1 Stop and 1 PreToolUse entry (Stop, PreToolUse: $CXN_COUNTS)"
  CXN_DOC="$(PATH="$NOJQ_NODE:$NOJQ_BASE" sh "$KIT_DIR/install.sh" doctor 2>&1)"
  case "$CXN_DOC" in
    *"ok       Codex Stop hook is configured"*"ok       Codex Bash guard (no --no-verify) is configured"*)
      ok "doctor (node only): finds the Codex Stop hook and Bash guard";;
    *) fail "doctor (node only): finds the Codex Stop hook and Bash guard ($(printf '%s' "$CXN_DOC" | grep -i 'codex' | tr '\n' ' '))";;
  esac
fi

# The read-back compares contexts as a set: GitHub may return them in another order.
PROT_BACK="$PWD"; protect_setup
protect '{"required_status_checks":{"strict":true,"contexts":["size","audit","gitleaks","ci"]},"enforce_admins":{"enabled":true},'"$PRR"'}' X=1
[ "$PR_RC" -eq 0 ] && ok "protection: the same contexts in another order are not a MISMATCH" \
  || fail "protection: the same contexts in another order are not a MISMATCH (exit $PR_RC; $(printf '%s' "$PR_OUT" | tail -3 | tr '\n' ' '))"

# Windows: jq ends every output line with \r\n; values read with jq must not carry that \r into comparisons
if command -v jq >/dev/null 2>&1; then
  make_crlf_jq "$WORK/crlfjq"
  protect "$RB_ON" "PATH=$WORK/crlfjq:$WORK/ghstub:$PATH"
  [ "$PR_RC" -eq 0 ] && ok "protection: a matching read-back succeeds with a jq that writes CRLF (Windows)" \
    || fail "protection: a matching read-back succeeds with a jq that writes CRLF (Windows) (exit $PR_RC; $(printf '%s' "$PR_OUT" | tail -3 | tr '\n' ' '))"
fi
cd "$PROT_BACK"

# ---- Codex parity (plan point 5): the same Stop gate and Bash guard for the Codex CLI ------------------------
# Codex hooks use the same shape as Claude Code's (matcher "Bash", tool_input.command, exit 2 blocks); there is no
# project-dir variable, so the commands resolve the repo root themselves. Measured on a real Codex CLI 0.163 (see
# docs/features/codex-parity.md): exit 2 = "Stop Blocked" (the model continues), timeout and crash = "Stop Failed" and
# the session ends — the same fail-open as Claude Code, hence the gate's own deadline and crash handling.
CXT="$KIT_DIR/templates/codex-hooks.json"
if command -v jq >/dev/null 2>&1; then
  jq -e '(.hooks.Stop | length == 1) and (.hooks.PreToolUse | length == 1) and (.hooks.PreToolUse[0].matcher == "Bash")' "$CXT" >/dev/null 2>&1 \
    && ok "codex-hooks.json: valid JSON with one Stop entry and one PreToolUse entry matching Bash" \
    || fail "codex-hooks.json: valid JSON with one Stop entry and one PreToolUse entry matching Bash"
  jq -e '[.hooks.Stop[].hooks[].command, .hooks.PreToolUse[].hooks[].command] | all(contains("git rev-parse --show-toplevel"))' "$CXT" >/dev/null 2>&1 \
    && ok "codex-hooks.json: commands resolve the repo root themselves (Codex sets no project-dir variable)" \
    || fail "codex-hooks.json: commands resolve the repo root themselves"
  jq -e '[.hooks.Stop[].hooks[].timeout] | all(. == 300)' "$CXT" >/dev/null 2>&1 \
    && ok "codex-hooks.json: the Stop hook timeout (300 s) is above the gate's own deadline (270 s)" \
    || fail "codex-hooks.json: the Stop hook timeout (300 s) is above the gate's own deadline (270 s)"
fi

new_repo agent-both-repo
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ -f .codex/hooks.json ] && [ -f .claude/settings.json ] && ok "installer: by default both agents get their hook configuration" \
  || fail "installer: by default both agents get their hook configuration"
new_repo agent-claude-repo
sh "$KIT_DIR/install.sh" --agent claude >/dev/null 2>&1
[ -f .claude/settings.json ] && [ ! -e .codex ] && ok "installer --agent claude: no Codex files" || fail "installer --agent claude: no Codex files"
new_repo agent-codex-repo
sh "$KIT_DIR/install.sh" --agent codex >/dev/null 2>&1
if [ -f .codex/hooks.json ] && [ ! -e .claude/settings.json ] && [ -x .slickrails/session-check.sh ] && [ -x .slickrails/bash-guard.sh ] && grep -q 'slickrails:start' AGENTS.md; then
  ok "installer --agent codex: .codex/hooks.json, the shared scripts and the AGENTS.md rules block, no Claude settings"
else fail "installer --agent codex: .codex/hooks.json, the shared scripts and the AGENTS.md rules block, no Claude settings"; fi
INST_OUT="$(sh "$KIT_DIR/install.sh" --agent codex 2>&1)"
case "$INST_OUT" in *"/hooks"*) ok "installer: tells Codex users that new project hooks must be reviewed and trusted (/hooks)";; *) fail "installer: tells Codex users that new project hooks must be reviewed and trusted (/hooks)";; esac
new_repo agent-eq-repo
sh "$KIT_DIR/install.sh" --agent=codex >/dev/null 2>&1
[ -f .codex/hooks.json ] && [ ! -e .claude/settings.json ] && ok "installer: --agent=codex (with an equals sign) works like --agent codex" \
  || fail "installer: --agent=codex (with an equals sign) works like --agent codex"
new_repo agent-bad-repo
sh "$KIT_DIR/install.sh" --agent vim >/dev/null 2>&1; BAD_RC=$?
[ "$BAD_RC" -ne 0 ] && ok "installer: an unknown --agent value is an error" || fail "installer: an unknown --agent value is an error"

# An install from before SLI-210 has the old Codex commands, which fail outside a git repo. has_hook counts them as
# installed, so init must swap exactly those for the template's; a command the team wrote itself stays as it is.
if command -v jq >/dev/null 2>&1; then
  old_codex_hooks() { # <Stop command> -> a .codex/hooks.json as the pre-SLI-210 template wrote it
    jq -n --arg s "$1" --arg g 'sh "$(git rev-parse --show-toplevel)/.slickrails/bash-guard.sh"' \
      '{hooks:{Stop:[{hooks:[{type:"command",command:$s,timeout:300}]}],PreToolUse:[{matcher:"Bash",hooks:[{type:"command",command:$g,timeout:10}]}]}}'
  }
  new_repo codex-old-cmd-repo
  mkdir .codex; old_codex_hooks 'sh "$(git rev-parse --show-toplevel)/.slickrails/session-check.sh"' > .codex/hooks.json
  sh "$KIT_DIR/install.sh" --agent=codex >/dev/null 2>&1
  if jq -e --slurpfile t "$KIT_DIR/templates/codex-hooks.json" '(.hooks.Stop | length == 1) and (.hooks.PreToolUse | length == 1)
       and .hooks.Stop[0].hooks[0].command == $t[0].hooks.Stop[0].hooks[0].command
       and .hooks.PreToolUse[0].hooks[0].command == $t[0].hooks.PreToolUse[0].hooks[0].command' .codex/hooks.json >/dev/null 2>&1
  then ok "installer: an old Codex hook command (before SLI-210) is replaced by the template's"
  else fail "installer: an old Codex hook command (before SLI-210) is replaced by the template's ($(tr -d '\n' < .codex/hooks.json | head -c 400))"; fi
  new_repo codex-own-cmd-repo
  mkdir .codex; old_codex_hooks 'bash "$(git rev-parse --show-toplevel)/.slickrails/session-check.sh"' > .codex/hooks.json
  cp .codex/hooks.json "$WORK/codex-own.before"
  jq '.hooks.PreToolUse[0].hooks[0].command = "sh .slickrails/bash-guard.sh"' "$WORK/codex-own.before" > .codex/hooks.json
  cp .codex/hooks.json "$WORK/codex-own.before"
  sh "$KIT_DIR/install.sh" --agent=codex >/dev/null 2>&1
  cmp -s .codex/hooks.json "$WORK/codex-own.before" && ok "installer: a Codex hook command the team wrote itself stays untouched" \
    || fail "installer: a Codex hook command the team wrote itself stays untouched ($(tr -d '\n' < .codex/hooks.json | head -c 400))"
fi

if command -v jq >/dev/null 2>&1; then
  new_repo codex-merge-repo
  mkdir .codex
  printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}]},"description":"mine"}' > .codex/hooks.json
  sh "$KIT_DIR/install.sh" --agent codex >/dev/null 2>&1
  jq -e '(.description == "mine") and (.hooks.Stop | length == 2) and (.hooks.PreToolUse | length == 1) and (.hooks.Stop[0].hooks[0].command == "echo mine")' .codex/hooks.json >/dev/null 2>&1 \
    && ok "installer: merges into an existing .codex/hooks.json and keeps foreign entries" \
    || fail "installer: merges into an existing .codex/hooks.json and keeps foreign entries"
  cp .codex/hooks.json "$WORK/codex-hooks.after1"
  sh "$KIT_DIR/install.sh" --agent codex >/dev/null 2>&1
  cmp -s .codex/hooks.json "$WORK/codex-hooks.after1" && ok "installer: a rerun leaves .codex/hooks.json unchanged" || fail "installer: a rerun leaves .codex/hooks.json unchanged"
fi

# doctor: Codex part ("installed", never "trusted")
new_repo codex-doctor-repo
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json   # a test command: an empty CHECK_TEST is a doctor problem of its own
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
git config core.hooksPath .githooks
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
case "$DOC_OUT" in *"Codex Stop hook is configured"*"Codex Bash guard"*) ok "doctor: reports the Codex Stop hook and Bash guard as configured";; *) fail "doctor: reports the Codex Stop hook and Bash guard as configured";; esac
case "$DOC_OUT" in *"Codex"*"trust"*) ok "doctor: says that Codex hook trust is not verified";; *) fail "doctor: says that Codex hook trust is not verified";; esac
[ "$DOC_RC" -eq 0 ] && ok "doctor: a complete both-agent install passes (exit 0)" || fail "doctor: a complete both-agent install passes (exit $DOC_RC)"
rm .codex/hooks.json
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
case "$DOC_OUT" in *"WARN"*"Codex hooks"*) ok "doctor: missing Codex hooks are a warning (a Claude-only install is legitimate)";; *) fail "doctor: missing Codex hooks are a warning";; esac
[ "$DOC_RC" -eq 0 ] && ok "doctor: ...and not a failure" || fail "doctor: ...and not a failure (exit $DOC_RC)"
mkdir -p .codex; printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}]}}' > .codex/hooks.json
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
[ "$DOC_RC" -ne 0 ] && ok "doctor: a .codex/hooks.json without our Stop gate is a problem" || fail "doctor: a .codex/hooks.json without our Stop gate is a problem"

# The hook contract with Codex-shaped input: Stop prints nothing on stdout (Codex wants JSON or nothing), exit 2 + stderr blocks.
new_repo codex-contract-repo
mkdir .slickrails; cp "$KIT_DIR/templates/session-check.sh" "$KIT_DIR/templates/bash-guard.sh" .slickrails/
printf 'CHECK_TEST="sh ./t.sh"\n' > .slickrails/config.sh
printf 'exit 0\n' > t.sh
git add -A && git commit -qm base
CX_STOP="{\"session_id\":\"s\",\"turn_id\":\"t\",\"transcript_path\":null,\"cwd\":\"$PWD\",\"hook_event_name\":\"Stop\",\"model\":\"m\",\"permission_mode\":\"default\",\"stop_hook_active\":false,\"last_assistant_message\":\"ok\"}"
cx_stop() { printf '%s' "$CX_STOP" | sh .slickrails/session-check.sh >"$WORK/cx.out" 2>"$WORK/cx.err"; CX_RC=$?; }
printf 'dirty\n' > cx-dirty.txt
cx_stop
[ "$CX_RC" -eq 0 ] && [ ! -s "$WORK/cx.out" ] && ok "codex contract: Stop on green checks exits 0 and prints nothing on stdout" \
  || fail "codex contract: Stop on green checks exits 0 and prints nothing on stdout (exit $CX_RC, stdout: $(head -c 80 "$WORK/cx.out"))"
printf 'exit 1\n' > t.sh
cx_stop
[ "$CX_RC" -eq 2 ] && [ ! -s "$WORK/cx.out" ] && [ -s "$WORK/cx.err" ] && ok "codex contract: Stop on red checks exits 2 with the reason on stderr and nothing on stdout" \
  || fail "codex contract: Stop on red checks exits 2 with the reason on stderr and nothing on stdout (exit $CX_RC)"
cx_stop; cx_stop; cx_stop
# (its warning is hook JSON on stdout, SLI-334: systemMessage is one of the output fields Codex reads for Stop)
[ "$CX_RC" -eq 0 ] && stop_note "$(cat "$WORK/cx.out")" "blocked 3 times" && ok "codex contract: the block counter ends the session, its warning as hook JSON (systemMessage) on stdout" \
  || fail "codex contract: the block counter ends the session, its warning as hook JSON (systemMessage) on stdout (exit $CX_RC, stdout: $(head -c 120 "$WORK/cx.out"))"
CX_PRE() { printf '{"session_id":"s","turn_id":"t","transcript_path":null,"cwd":"%s","hook_event_name":"PreToolUse","model":"m","permission_mode":"default","tool_name":"Bash","tool_use_id":"u","tool_input":{"command":"%s"}}' "$PWD" "$1" | sh .slickrails/bash-guard.sh >"$WORK/cx.out" 2>"$WORK/cx.err"; CX_RC=$?; }
CX_PRE 'git commit --no-verify -m x'
[ "$CX_RC" -eq 2 ] && [ ! -s "$WORK/cx.out" ] && [ -s "$WORK/cx.err" ] && ok "codex contract: PreToolUse blocks git commit --no-verify with exit 2, reason on stderr, nothing on stdout" \
  || fail "codex contract: PreToolUse blocks git commit --no-verify (exit $CX_RC)"
CX_PRE 'git status'
[ "$CX_RC" -eq 0 ] && [ ! -s "$WORK/cx.out" ] && ok "codex contract: PreToolUse lets git status through without output" || fail "codex contract: PreToolUse lets git status through without output (exit $CX_RC)"

# The hook COMMAND STRINGS of both templates are executed as the agents would (sh -c), not just inspected:
# from the repo root, from a subdirectory, and in a repo whose path contains spaces (self-review of 99819a9).
if command -v jq >/dev/null 2>&1; then
  hook_cmd() { jq -r "$2" "$KIT_DIR/templates/$1"; }
  CX_STOP_CMD="$(hook_cmd codex-hooks.json '.hooks.Stop[0].hooks[0].command')"
  CX_GUARD_CMD="$(hook_cmd codex-hooks.json '.hooks.PreToolUse[0].hooks[0].command')"
  CL_STOP_CMD="$(hook_cmd claude-settings.json '.hooks.Stop[0].hooks[0].command')"
  CL_GUARD_CMD="$(hook_cmd claude-settings.json '.hooks.PreToolUse[0].hooks[0].command')"
  cmd_case() { # <description> <command> <dir> <stdin-json> <want-exit>
    ( cd "$3" && printf '%s' "$4" | CLAUDE_PROJECT_DIR="$CMD_ROOT" sh -c "$2" >/dev/null 2>&1 ); CMD_RC=$?
    if [ "$CMD_RC" -eq "$5" ]; then ok "hook command: $1"; else fail "hook command: $1 (exit $CMD_RC, wanted $5)"; fi
  }
  for CMD_REPO in "cmd-repo" "cmd repo with spaces"; do
    new_repo "$CMD_REPO"
    CMD_ROOT="$PWD"
    mkdir .slickrails sub; cp "$KIT_DIR/templates/session-check.sh" "$KIT_DIR/templates/bash-guard.sh" .slickrails/
    printf 'CHECK_TEST="sh ./t.sh"\n' > .slickrails/config.sh
    printf 'exit 1\n' > t.sh
    git add -A && git commit -qm base
    printf 'dirty\n' > cmd-dirty.txt
    STOP_IN='{"hook_event_name":"Stop","stop_hook_active":false}'
    BYPASS_IN='{"tool_name":"Bash","tool_input":{"command":"git commit --no-verify -m x"}}'
    FINE_IN='{"tool_name":"Bash","tool_input":{"command":"git status"}}'
    cmd_case "Codex Stop command blocks red checks from the repo root [$CMD_REPO]"      "$CX_STOP_CMD" "$CMD_ROOT" "$STOP_IN" 2
    cmd_case "Codex Stop command blocks red checks from a subdirectory [$CMD_REPO]"     "$CX_STOP_CMD" "$CMD_ROOT/sub" "$STOP_IN" 2
    cmd_case "Claude Stop command blocks red checks [$CMD_REPO]"                       "$CL_STOP_CMD" "$CMD_ROOT" "$STOP_IN" 2
    cmd_case "Codex Bash guard command blocks --no-verify from a subdirectory [$CMD_REPO]" "$CX_GUARD_CMD" "$CMD_ROOT/sub" "$BYPASS_IN" 2
    cmd_case "Claude Bash guard command blocks --no-verify [$CMD_REPO]"                "$CL_GUARD_CMD" "$CMD_ROOT" "$BYPASS_IN" 2
    cmd_case "Codex Bash guard command lets git status through [$CMD_REPO]"            "$CX_GUARD_CMD" "$CMD_ROOT" "$FINE_IN" 0
  done
  # Outside a git repository, or without git on the PATH, there is nothing to check: the Codex commands end quietly
  # with exit 0 instead of running `sh "/.slickrails/…"` and failing with 127 (SLI-210). Claude Code gets the project
  # dir from $CLAUDE_PROJECT_DIR and never hits this.
  NOREPO="$WORK/no-repo-here"; NOGIT_BIN="$WORK/no-git-bin"; mkdir -p "$NOREPO" "$NOGIT_BIN"
  norepo_case() { # <description> <command> <stdin-json> [PATH]
    ( cd "$NOREPO" && printf '%s' "$3" | env GIT_CEILING_DIRECTORIES="$WORK" PATH="${4:-$PATH}" /bin/sh -c "$2" >"$WORK/nr.out" 2>"$WORK/nr.err" ); NR_RC=$?
    if [ "$NR_RC" -eq 0 ] && [ ! -s "$WORK/nr.out" ] && [ ! -s "$WORK/nr.err" ]; then ok "hook command: $1"
    else fail "hook command: $1 (exit $NR_RC, stderr: $(head -c 200 "$WORK/nr.err"))"; fi
  }
  norepo_case "Codex Stop command outside a git repository ends quietly with exit 0"        "$CX_STOP_CMD"  "$STOP_IN"
  norepo_case "Codex Bash guard command outside a git repository ends quietly with exit 0"  "$CX_GUARD_CMD" "$BYPASS_IN"
  norepo_case "Codex Stop command without git on the PATH ends quietly with exit 0"         "$CX_STOP_CMD"  "$STOP_IN"   "$NOGIT_BIN"
  norepo_case "Codex Bash guard command without git on the PATH ends quietly with exit 0"   "$CX_GUARD_CMD" "$BYPASS_IN" "$NOGIT_BIN"
  # ...but a git repo without .slickrails/ is a broken install, not "nothing to check": that stays loud
  new_repo no-kit-repo
  nokit_case() { # <name> <command> <stdin-json>
    printf '%s' "$3" | /bin/sh -c "$2" >/dev/null 2>"$WORK/nk.err"; NK_RC=$?
    if [ "$NK_RC" -ne 0 ] && [ -s "$WORK/nk.err" ]; then ok "hook command: Codex $1 command in a git repo without .slickrails/ fails loudly"
    else fail "hook command: Codex $1 command in a git repo without .slickrails/ fails loudly (exit $NK_RC, stderr: $(head -c 200 "$WORK/nk.err"))"; fi
  }
  nokit_case "Stop"       "$CX_STOP_CMD"  "$STOP_IN"
  nokit_case "Bash guard" "$CX_GUARD_CMD" "$BYPASS_IN"
fi

# ---- local gate (core idea of kunchenguid/no-mistakes, without daemon/TUI/agent pipeline) -----------------------
# `slickrails gate init` adds a `gate` remote that is a local bare repo with a pre-receive hook: the PUSHED commit is
# checked out into a disposable worktree, checked with the project's own config, and forwarded to the real remote
# only when green. Everything here runs offline against local bare repositories.

gate_repo gate-basic
[ "$(git remote get-url gate 2>/dev/null)" != "" ] && ok "gate init: adds a 'gate' remote" || fail "gate init: adds a 'gate' remote"
GATE_DIR_FOUND="$(git rev-parse --git-common-dir)/slickrails-gate.git"
[ -x "$GATE_DIR_FOUND/hooks/pre-receive" ] && ok "gate init: the gate repository has an executable pre-receive hook" || fail "gate init: the gate repository has an executable pre-receive hook"
# compared with what git itself reports as the push target (git on Windows stores /tmp/... as C:/Users/.../Temp/...)
GT_STORED="$(git -C "$GATE_DIR_FOUND" config slickrails.target)"
[ -n "$GT_STORED" ] && [ "$GT_STORED" = "$(git remote get-url --push origin)" ] \
  && ok "gate init: the real remote's URL is stored as the forwarding target" \
  || fail "gate init: the real remote's URL is stored as the forwarding target (stored '$GT_STORED', push URL '$(git remote get-url --push origin)')"
sh "$GATE_SH" init >/dev/null 2>&1
[ $? -eq 0 ] && ok "gate init: a second run is fine (idempotent)" || fail "gate init: a second run is fine (idempotent)"
sh "$GATE_SH" status 2>&1 | grep -q "gate-basic-origin.git" && ok "gate status: names the forwarding target" || fail "gate status: names the forwarding target"

git checkout -q -b feature
echo one > one.txt; git add one.txt; git commit -qm "green change"
gate_push feature
[ "$GP_RC" -eq 0 ] && origin_has refs/heads/feature && ok "gate: a green push is forwarded to the real remote" \
  || fail "gate: a green push is forwarded to the real remote (exit $GP_RC; $(printf '%s' "$GP_OUT" | tail -3 | tr '\n' ' '))"
case "$GP_OUT" in *"slickrails[gate]"*) ok "gate: the push output says what the gate did";; *) fail "gate: the push output says what the gate did";; esac

git checkout -q -b redbranch
printf 'echo failing-test-output; exit 1\n' > t.sh; git commit -qam "red change"
gate_push redbranch
if [ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/redbranch; then ok "gate: a red push is rejected and never reaches the real remote"
else fail "gate: a red push is rejected and never reaches the real remote (exit $GP_RC)"; fi
case "$GP_OUT" in *failing-test-output*) ok "gate: the failing check's output is shown";; *) fail "gate: the failing check's output is shown";; esac

# SLI-351 regression tests (separate test-only commit).
(
  HOME="$WORK/gate-global-home"; GIT_CONFIG_GLOBAL="$HOME/.gitconfig"; export HOME GIT_CONFIG_GLOBAL
  mkdir -p "$HOME/empty-hooks"
  git config --global core.hooksPath "$HOME/empty-hooks"
  gate_repo gate-global-hooks || exit 1
  git checkout -qb global-red
  printf 'echo global-red-check; exit 1\n' > t.sh; git commit -qam red
  gate_push global-red
  [ "$GP_RC" -ne 0 ] && ! git -C "$(git rev-parse --git-common-dir)/slickrails-gate.git" show-ref --verify --quiet refs/heads/global-red \
    && ! origin_has refs/heads/global-red
) && ok "gate init: global core.hooksPath cannot bypass the gate hook" || fail "gate init: global core.hooksPath cannot bypass the gate hook"

# Exercise the checks and review behavior even where the sandbox denies process listing.
GATE_REVIEW_PATH="$PATH"
if ! ps_commands >/dev/null; then
  mkdir -p "$WORK/gate-review-ps"
  printf '#!/bin/sh\necho "1 0"\n' > "$WORK/gate-review-ps/ps"; chmod +x "$WORK/gate-review-ps/ps"
  GATE_REVIEW_PATH="$WORK/gate-review-ps:$PATH"
fi

# the boundary check (CHECK_ARCH) runs in the gate as in pre-push: a violation a direct push blocks must not get
# through the gate; empty = off; a known boundary tool that is not installed gets the same message as in pre-push
ga_push() { GP_OUT="$(PATH="$GATE_REVIEW_PATH" git push gate "$@" 2>&1)"; GP_RC=$?; }
gate_repo gate-arch 'CHECK_ARCH="sh ./arch.sh"'
git checkout -q -b arch-red
printf 'echo boundary-violation-output; exit 1\n' > arch.sh; git add arch.sh; git commit -qm "boundary violation"
ga_push arch-red
[ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/arch-red \
  && case "$GP_OUT" in *boundary-violation-output*) true;; *) false;; esac && case "$GP_OUT" in *"boundaries FAILED"*) true;; *) false;; esac \
  && ok "gate: a red CHECK_ARCH (boundary violation) rejects the push, the real remote never sees it" \
  || fail "gate: a red CHECK_ARCH rejects the push (exit $GP_RC; $(printf '%s' "$GP_OUT" | tail -4 | tr '\n' ' '))"
git checkout -q -b arch-off
printf 'CHECK_TEST="sh ./t.sh"\nCHECK_ARCH=""\n' > .slickrails/config.sh; git commit -qam "boundary check off"
ga_push arch-off
[ "$GP_RC" -eq 0 ] && origin_has refs/heads/arch-off && case "$GP_OUT" in *boundaries*|*boundary-violation-output*) false;; *) true;; esac \
  && ok "gate: CHECK_ARCH empty runs no boundary check" \
  || fail "gate: CHECK_ARCH empty runs no boundary check (exit $GP_RC; $(printf '%s' "$GP_OUT" | tail -4 | tr '\n' ' '))"
if ! command -v deptrac >/dev/null 2>&1; then
  git checkout -q -b arch-missing
  cp "$KIT_DIR/templates/env.sh" .slickrails/env.sh
  printf 'CHECK_TEST="sh ./t.sh"\nCHECK_ARCH="vendor/bin/deptrac analyse --no-progress"\n' > .slickrails/config.sh
  git add -A; git commit -qm "boundary tool not installed"
  ga_push arch-missing
  [ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/arch-missing \
    && case "$GP_OUT" in *"deptrac not found — composer require --dev deptrac/deptrac"*"could not run"*) true;; *) false;; esac \
    && ok "gate: a missing boundary tool gets the pre-push message with the fix, and the push is rejected" \
    || fail "gate: a missing boundary tool gets the pre-push message (exit $GP_RC; $(printf '%s' "$GP_OUT" | tail -4 | tr '\n' ' '))"
else printf 'SKIP  %s\n' "gate: missing boundary tool — deptrac is on PATH here"; fi
# env.sh of the pushed commit is only read when it is a file of the commit: a link to a file outside the commit
# (here one that would report the tool missing with a marker) is ignored, as config.sh links are refused
git checkout -q arch-off; git checkout -q -b arch-env-link
printf 'slickrails_arch_missing() { echo linked-env-marker; return 0; }\n' > "$WORK/ga-outside-env.sh"
rm -f .slickrails/env.sh; ln -s "$WORK/ga-outside-env.sh" .slickrails/env.sh; printf 'exit 0\n' > arch-ok.sh
printf 'CHECK_TEST="sh ./t.sh"\nCHECK_ARCH="sh ./arch-ok.sh"\n' > .slickrails/config.sh
git add -A; git commit -qm "env.sh as a link to outside the commit"
ga_push arch-env-link
[ "$GP_RC" -eq 0 ] && origin_has refs/heads/arch-env-link && case "$GP_OUT" in *linked-env-marker*) false;; *) true;; esac \
  && ok "gate: an env.sh that is a link to outside the pushed commit is not read" \
  || fail "gate: an env.sh that is a link to outside the pushed commit is not read (exit $GP_RC; $(printf '%s' "$GP_OUT" | tail -4 | tr '\n' ' '))"
# the gate builds PATH for the boundary tool as pre-push does (SLICKRAILS_EXTRA_PATH, known folders): a tool pre-push
# finds there must not be "missing" in the gate
if ! command -v deptrac >/dev/null 2>&1; then
  git checkout -q arch-off; git checkout -q -b arch-extra-path
  mkdir -p "$WORK/ga-extra/vendor-less"; printf '#!/bin/sh\necho extra-path-deptrac-ran\nexit 0\n' > "$WORK/ga-extra/vendor-less/deptrac"
  chmod +x "$WORK/ga-extra/vendor-less/deptrac"
  cp "$KIT_DIR/templates/env.sh" .slickrails/env.sh
  # SLICKRAILS_EXTRA_PATH in config.sh, where it is documented (Git for Windows would rewrite it to C:/... on the way
  # through git.exe if it came from the environment)
  printf 'CHECK_TEST="sh ./t.sh"\nCHECK_ARCH="deptrac analyse --no-progress"\nSLICKRAILS_EXTRA_PATH="%s"\n' "$WORK/ga-extra/vendor-less" > .slickrails/config.sh
  git add -A; git commit -qm "boundary tool only on SLICKRAILS_EXTRA_PATH"
  ga_push arch-extra-path
  # green and forwarded: "deptrac analyse" can only succeed through the stub (the gate shows check output only on failure)
  [ "$GP_RC" -eq 0 ] && origin_has refs/heads/arch-extra-path \
    && ok "gate: a boundary tool on SLICKRAILS_EXTRA_PATH is found, as in pre-push" \
    || fail "gate: a boundary tool on SLICKRAILS_EXTRA_PATH is found (exit $GP_RC; $(printf '%s' "$GP_OUT" | grep -E 'boundar|deptrac|could not' | tail -6 | tr '\n' ' '))"
else printf 'SKIP  %s\n' "gate: boundary tool on SLICKRAILS_EXTRA_PATH — deptrac is on PATH here"; fi

# SLI-351 rework regressions (red before the production fix).
gate_repo gate-stale-receiver 'CHECK_TEST="false"'
GATE_DIR_FOUND="$(git rev-parse --git-common-dir)/slickrails-gate.git"
mkdir -p "$WORK/gate-empty-hooks"
git config remote.gate.receivepack "git -c core.hooksPath='$WORK/gate-empty-hooks' receive-pack"
GI_OUT="$(sh "$GATE_SH" init 2>&1)"; GI_RC=$?
git checkout -qb stale-receiver
GP_OUT="$(PATH="$GATE_REVIEW_PATH" git push gate stale-receiver 2>&1)"; GP_RC=$?
[ "$GI_RC" -eq 0 ] && ! git config --get-all remote.gate.receivepack >/dev/null \
  && [ "$GP_RC" -ne 0 ] && ! git -C "$GATE_DIR_FOUND" show-ref --verify --quiet refs/heads/stale-receiver \
  && case "$GP_OUT" in *"tests FAILED"*) true;; *) false;; esac \
  && ok "SLI-351: re-init clears a stale receive-pack wrapper and rejects a red push" \
  || fail "SLI-351: re-init clears a stale receive-pack wrapper and rejects a red push (init $GI_RC, push $GP_RC)"
# A gate that moved after init (project folder moved or copied) still runs its own hook: the pinned hooks path must
# not name the old absolute folder, or git finds no pre-receive there and accepts every push.
(
  gate_repo gate-moved 'CHECK_TEST="false"' || exit 1
  G_OLD="$(git rev-parse --git-common-dir)/slickrails-gate.git"
  mv "$G_OLD" "$WORK/gate-moved-elsewhere.git" && git remote set-url gate "$WORK/gate-moved-elsewhere.git" || exit 1
  git checkout -qb moved-red
  GP_OUT="$(PATH="$GATE_REVIEW_PATH" git push gate moved-red 2>&1)"; GP_RC=$?
  [ "$GP_RC" -ne 0 ] && ! git -C "$WORK/gate-moved-elsewhere.git" show-ref --verify --quiet refs/heads/moved-red
) && ok "gate init: a gate moved after init still runs its own hook" \
  || fail "gate init: a gate moved after init still runs its own hook (a push went through unchecked)"
git config remote.gate.vcs slickrails-test-no-such-helper
GI_OUT="$(sh "$GATE_SH" init 2>&1)"; GI_RC=$?
[ "$GI_RC" -eq 0 ] && ! git config --get-all remote.gate.vcs >/dev/null \
  && ok "SLI-351: re-init clears a stale transport helper" \
  || fail "SLI-351: re-init clears a stale transport helper (exit $GI_RC: $GI_OUT)"

gate_repo gate-broken-hook 'CHECK_TEST="false"'
GATE_DIR_FOUND="$(git rev-parse --git-common-dir)/slickrails-gate.git"
mkdir -p "$WORK/gate-broken-kit/templates/gate"
cp "$GATE_SH" "$WORK/gate-broken-kit/templates/gate.sh"
printf '#!/bin/sh\nexit 0\n' > "$WORK/gate-broken-kit/templates/gate/pre-receive"
GI_OUT="$(sh "$WORK/gate-broken-kit/templates/gate.sh" init 2>&1)"; GI_RC=$?
git checkout -qb broken-reinit
GP_OUT="$(PATH="$GATE_REVIEW_PATH" git push gate broken-reinit 2>&1)"; GP_RC=$?
[ "$GI_RC" -ne 0 ] && git remote get-url gate >/dev/null 2>&1 \
  && [ "$GP_RC" -ne 0 ] && ! git -C "$GATE_DIR_FOUND" show-ref --verify --quiet refs/heads/broken-reinit \
  && case "$GP_OUT" in *"tests FAILED"*) true;; *) false;; esac \
  && [ -z "$(git -C "$GATE_DIR_FOUND" for-each-ref refs/slickrails/)" ] \
  && case "$GI_OUT" in *ready*) false;; *"pre-receive"*) true;; *) false;; esac \
  && ok "SLI-351: a hook that accepts the probe fails re-init and leaves the working gate in place" \
  || fail "SLI-351: a hook that accepts the probe fails re-init and leaves the working gate in place (init $GI_RC, push $GP_RC: $GI_OUT)"

gate_repo gate-review-missing 'CHECK_PREPUSH_REVIEW="1"' 'REVIEW_ON_ERROR="block"'
git checkout -qb missing-review
printf 'exit 0\n' > .slickrails/ai-review.sh; git add .slickrails/ai-review.sh; git commit -qm "add reviewer"
git rm -q .slickrails/ai-review.sh; git commit -qm "drop reviewer"
GP_OUT="$(PATH="$GATE_REVIEW_PATH" git push gate missing-review 2>&1)"; GP_RC=$?
[ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/missing-review \
  && case "$GP_OUT" in *"ai-review.sh"*"missing"*) true;; *) false;; esac \
  && ok "gate: a missing required reviewer rejects the push and says why" \
  || fail "gate: a missing required reviewer rejects the push and says why (exit $GP_RC: $GP_OUT)"
printf 'REVIEW_ON_ERROR="warn"\n' >> .slickrails/config.sh; git commit -qam "warn when review is unavailable"
GP_OUT="$(PATH="$GATE_REVIEW_PATH" git push gate missing-review 2>&1)"; GP_RC=$?
[ "$GP_RC" -eq 0 ] && origin_has refs/heads/missing-review \
  && case "$GP_OUT" in *"ai-review.sh"*"missing"*) true;; *) false;; esac \
  && ok "gate: warn mode forwards a push with a missing reviewer and reports it" \
  || fail "gate: warn mode forwards a push with a missing reviewer and reports it (exit $GP_RC: $GP_OUT)"

gate_repo gate-review-off 'CHECK_PREPUSH_REVIEW="0"'
git checkout -qb review-off
printf '#!/bin/sh\n[ "${SLICKRAILS_REVIEW_BASE:-}" = "$(git rev-parse HEAD^)" ]\n' > .slickrails/ai-review.sh
git add .slickrails/ai-review.sh; git commit -qm "review disabled"
# ls-remote's stderr is captured by the hook. Log Git traces separately so hidden lookups still count.
GATE_TRACE="$(git rev-parse --absolute-git-dir)/gate.trace"
GP_OUT="$(PATH="$GATE_REVIEW_PATH" GIT_TRACE="$GATE_TRACE" git push gate review-off 2>&1)"; GP_RC=$?
[ "$GP_RC" -eq 0 ] && origin_has refs/heads/review-off && [ -s "$GATE_TRACE" ] \
  && ! grep -q 'git ls-remote ' "$GATE_TRACE" \
  && ok "gate: review disabled skips remote base lookups" \
  || fail "gate: review disabled skips remote base lookups (exit $GP_RC: $(grep 'git ls-remote ' "$GATE_TRACE"))"
printf 'CHECK_PREPUSH_REVIEW="1"\n' >> .slickrails/config.sh; git commit -qam "review enabled"
: > "$GATE_TRACE"
GP_OUT="$(PATH="$GATE_REVIEW_PATH" GIT_TRACE="$GATE_TRACE" git push gate review-off 2>&1)"; GP_RC=$?
[ "$GP_RC" -eq 0 ] && grep -q 'git ls-remote ' "$GATE_TRACE" \
  && ok "gate: review enabled looks up and passes the remote base to the reviewer" \
  || fail "gate: review enabled looks up and passes the remote base to the reviewer (exit $GP_RC: $GP_OUT)"

# Set PATH inside the checks shell, after Git prepends its exec path to the hook's PATH. The folder is written into
# the config literally: an environment variable would pass through the native git.exe on Windows, which hands it to
# the hook as C:\...; the colon of the drive then splits the PATH entry and the slow git is never found.
gate_repo gate-review-lookup-timeout 'CHECK_PREPUSH_REVIEW="1"' "PATH=\"$WORK/gate-slow-lookup:\$PATH\"; export PATH"
printf '#!/bin/sh\necho "== reviewer ran"; exit 1\n' > .slickrails/ai-review.sh
git add .slickrails/ai-review.sh; git commit -qm "add reviewer"
git -C "$(git rev-parse --git-common-dir)/slickrails-gate.git" config slickrails.timeout 4
mkdir -p "$WORK/gate-slow-lookup"
printf '#!/bin/sh\n[ "$1" != ls-remote ] || exec sleep 8\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/gate-slow-lookup/git"
chmod +x "$WORK/gate-slow-lookup/git"
for GR_POLICY in warn block; do
  git checkout -qb "lookup-$GR_POLICY" main
  printf 'REVIEW_ON_ERROR="%s"\n' "$GR_POLICY" >> .slickrails/config.sh
  git commit -qam "set review policy"
  GP_OUT="$(PATH="$GATE_REVIEW_PATH" git push gate "lookup-$GR_POLICY" 2>&1)"; GP_RC=$?
  if [ "$GR_POLICY" = warn ]; then
    [ "$GP_RC" -eq 0 ] && origin_has refs/heads/lookup-warn \
      && case "$GP_OUT" in *"review base lookup timed out"*"REVIEW_ON_ERROR=warn"*) true;; *) false;; esac \
      && ok "SLI-351: a stalled review base lookup warns and forwards in warn mode" \
      || fail "SLI-351: a stalled review base lookup warns and forwards in warn mode (exit $GP_RC: $GP_OUT)"
  else
    [ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/lookup-block \
      && case "$GP_OUT" in *"the checks timed out"*) true;; *) false;; esac \
      && ok "SLI-351: a stalled review base lookup still blocks in block mode" \
      || fail "SLI-351: a stalled review base lookup still blocks in block mode (exit $GP_RC: $GP_OUT)"
  fi
done

# the point of checking the PUSHED commit: the working copy does not matter in either direction
# Return to the basic repo and its bare origin after the SLI-351 fixtures.
GR=gate-basic; cd "$WORK/$GR" || exit 1
printf 'exit 0\n' > t.sh       # uncommitted fix of the red commit: the commit itself stays red
gate_push redbranch
if [ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/redbranch; then ok "gate: a red commit is rejected even though the working copy is green"
else fail "gate: a red commit is rejected even though the working copy is green"; fi
git checkout -q -- t.sh
git checkout -q feature
printf 'exit 1\n' > t.sh; echo junk > untracked-junk.txt   # red AND dirty working copy
git branch -q greencopy feature
gate_push greencopy
if [ "$GP_RC" -eq 0 ] && origin_has refs/heads/greencopy; then ok "gate: a green commit is forwarded even with a red, dirty working copy"
else fail "gate: a green commit is forwarded even with a red, dirty working copy (exit $GP_RC)"; fi
git checkout -q -- t.sh; rm -f untracked-junk.txt

git tag release-1 feature
gate_push release-1
[ "$GP_RC" -eq 0 ] && origin_has refs/tags/release-1 && ok "gate: a tag is forwarded (with a note, without checks)" || fail "gate: a tag is forwarded (exit $GP_RC)"
gate_push :greencopy
[ "$GP_RC" -eq 0 ] && ! origin_has refs/heads/greencopy && ok "gate: deleting a branch is forwarded" || fail "gate: deleting a branch is forwarded (exit $GP_RC)"
git update-ref refs/notes/x "$(git rev-parse HEAD)"
gate_push refs/notes/x
[ "$GP_RC" -ne 0 ] && ok "gate: refs other than branches and tags are refused" || fail "gate: refs other than branches and tags are refused"

# what the pushed commit's own config can ask for: setup command, linked dependency dirs, a deadline
gate_repo gate-setup 'CHECK_GATE_SETUP="touch setup-ran"' 'GATE_LINK_DIRS="deps"'
mkdir -p deps; echo marker > deps/marker.txt
printf 'test -f setup-ran && test -f deps/marker.txt\n' > t.sh
git add t.sh; git commit -qm "needs setup and deps"
git checkout -q -b needs-setup
gate_push needs-setup
[ "$GP_RC" -eq 0 ] && ok "gate: CHECK_GATE_SETUP runs and GATE_LINK_DIRS makes dependency directories available in the worktree" \
  || fail "gate: CHECK_GATE_SETUP runs and GATE_LINK_DIRS makes dependency directories available (exit $GP_RC; $(printf '%s' "$GP_OUT" | tail -3 | tr '\n' ' '))"

gate_repo gate-slow 'CHECK_TEST="sleep 20"'
git -C "$(git rev-parse --git-common-dir)/slickrails-gate.git" config slickrails.timeout 1
git checkout -q -b slow-branch; echo s > s.txt; git add s.txt; git commit -qm slow
GATE_T0="$(date +%s)"
gate_push slow-branch
GATE_SECS=$(( $(date +%s) - GATE_T0 ))
if [ "$GP_RC" -ne 0 ] && [ "$GATE_SECS" -lt 10 ]; then ok "gate: a check over the gate timeout is stopped and the push rejected (${GATE_SECS}s)"
else fail "gate: a check over the gate timeout is stopped and the push rejected (exit $GP_RC after ${GATE_SECS}s)"; fi
case "$GP_OUT" in *"timed out"*) ok "gate: the timeout is named";; *) fail "gate: the timeout is named";; esac

gate_repo gate-nocfg
git rm -q -r --cached .slickrails >/dev/null 2>&1; rm -rf .slickrails; git commit -qm "no config" >/dev/null 2>&1
git checkout -q -b nocfg-branch; echo n > n.txt; git add n.txt; git commit -qm n
gate_push nocfg-branch
if [ "$GP_RC" -eq 0 ]; then case "$GP_OUT" in *"nothing to check"*) ok "gate: a pushed commit without .slickrails/config.sh passes, loudly";; *) fail "gate: ...passes, loudly";; esac
else fail "gate: a pushed commit without .slickrails/config.sh passes (exit $GP_RC)"; fi

# the real remote can still refuse: that is reported as a rejection of the gate push
gate_repo gate-fwd
printf '#!/bin/sh\necho "origin says no" >&2\nexit 1\n' > "$WORK/gate-fwd-origin.git/hooks/pre-receive"; chmod +x "$WORK/gate-fwd-origin.git/hooks/pre-receive"
git checkout -q -b fwd-branch; echo f > f.txt; git add f.txt; git commit -qm f
gate_push fwd-branch
if [ "$GP_RC" -ne 0 ]; then case "$GP_OUT" in *"origin says no"*|*"forward"*) ok "gate: a refusal by the real remote rejects the gate push and is shown";; *) fail "gate: a refusal by the real remote is shown";; esac
else fail "gate: a refusal by the real remote rejects the gate push (exit 0)"; fi

# AI review in the gate (opt-in via CHECK_PREPUSH_REVIEW), with a stub reviewer
gate_repo gate-review 'CHECK_PREPUSH_REVIEW="1"'
cp "$KIT_DIR/templates/ai-review.sh" .slickrails/ai-review.sh
git add -A; git commit -qm "review script"; git push -q origin main
git checkout -q -b rv-fail; echo r > r.txt; git add r.txt; git commit -qm r
mkdir -p "$WORK/gate-stub"
printf '#!/bin/sh\ncat >/dev/null\nprintf "VERDICT: FAIL\\nr.txt:1 — [high] — bad — scenario\\n"\n' > "$WORK/gate-stub/claude"; chmod +x "$WORK/gate-stub/claude"
GP_OUT="$(PATH="$WORK/gate-stub:$PATH" git push gate rv-fail 2>&1)"; GP_RC=$?
if [ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/rv-fail; then ok "gate: a FAIL verdict of the AI review rejects the push"
else fail "gate: a FAIL verdict of the AI review rejects the push (exit $GP_RC; $(printf '%s' "$GP_OUT" | tail -3 | tr '\n' ' '))"; fi
case "$GP_OUT" in *"against $(git --git-dir="$WORK/gate-review-origin.git" rev-parse refs/heads/main)"*) ok "gate: the AI review diffs against the tip of the branch on the real remote";; *) fail "gate: the AI review diffs against the tip of the real remote's branch (no base named in the output)";; esac
printf '#!/bin/sh\ncat >/dev/null\necho "VERDICT: PASS"\n' > "$WORK/gate-stub/claude"
git checkout -q -b rv-pass main; echo p > p.txt; git add p.txt; git commit -qm p
GP_OUT="$(PATH="$WORK/gate-stub:$PATH" git push gate rv-pass 2>&1)"; GP_RC=$?
[ "$GP_RC" -eq 0 ] && origin_has refs/heads/rv-pass && ok "gate: a PASS verdict lets the push through" || fail "gate: a PASS verdict lets the push through (exit $GP_RC)"
printf '#!/bin/sh\ncat >/dev/null\nexit 17\n' > "$WORK/gate-stub/claude"
git checkout -q -b rv-err main; echo e > e.txt; git add e.txt; git commit -qm e
GP_OUT="$(PATH="$WORK/gate-stub:$PATH" git push gate rv-err 2>&1)"; GP_RC=$?
if [ "$GP_RC" -eq 0 ]; then case "$GP_OUT" in *ERROR*) ok "gate: an unreviewable push (ERROR) goes through and says so";; *) fail "gate: an unreviewable push goes through and says so";; esac
else fail "gate: an unreviewable push (REVIEW_ON_ERROR=warn) goes through (exit $GP_RC)"; fi

# the real remote's HEAD may point at a branch that does not exist (a bare repo made with init.defaultBranch=master that
# only ever received `main`: GitHub's runners do exactly that). The review must still find its base, and when it truly
# cannot, the push output has to say that the review was skipped — not pass silently as if it had been reviewed.
gate_repo gate-review-head 'CHECK_PREPUSH_REVIEW="1"'
cp "$KIT_DIR/templates/ai-review.sh" .slickrails/ai-review.sh
git add -A; git commit -qm "review script"; git push -q origin main
git --git-dir="$WORK/gate-review-head-origin.git" symbolic-ref HEAD refs/heads/does-not-exist
printf '#!/bin/sh\ncat >/dev/null\nprintf "VERDICT: FAIL\\nr.txt:1 — [high] — bad — scenario\\n"\n' > "$WORK/gate-stub/claude"; chmod +x "$WORK/gate-stub/claude"
git checkout -q -b rvh-fail; echo r > r.txt; git add r.txt; git commit -qm r
GP_OUT="$(PATH="$WORK/gate-stub:$PATH" git push gate rvh-fail 2>&1)"; GP_RC=$?
if [ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/rvh-fail; then ok "gate: with the remote's HEAD pointing nowhere the review still runs against main (FAIL rejects)"
else fail "gate: with the remote's HEAD pointing nowhere the review still runs against main (exit $GP_RC)"; fi
# no base anywhere: the remote has neither the branch, nor a HEAD target, nor main/master
gate_repo gate-review-nobase 'CHECK_PREPUSH_REVIEW="1"'
cp "$KIT_DIR/templates/ai-review.sh" .slickrails/ai-review.sh
git add -A; git commit -qm "review script"
git --git-dir="$WORK/gate-review-nobase-origin.git" symbolic-ref HEAD refs/heads/does-not-exist
git push -q origin main:trunk; git push -q origin --delete main
git checkout -q -b rvn; echo n > n.txt; git add n.txt; git commit -qm n
GP_OUT="$(PATH="$WORK/gate-stub:$PATH" git push gate rvn 2>&1)"; GP_RC=$?
case "$GP_OUT" in *"no base branch"*) ok "gate: a review skipped for lack of a base says so in the push output";;
  *) fail "gate: a review skipped for lack of a base says so in the push output (exit $GP_RC; nothing about the review)";; esac

# --- gate, round 2 (Codex review and self-review of f5bea27) (needs the section above) ----
# several refs in one push: all checked first, then forwarded together — or nothing at all
gate_repo gate-multi
git checkout -q -b good; echo g > g.txt; git add g.txt; git commit -qm good
git checkout -q main; git checkout -q -b bad; printf 'exit 1\n' > t.sh; git commit -qam bad
GP_OUT="$(git push gate good bad 2>&1)"; GP_RC=$?
if [ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/good && ! origin_has refs/heads/bad; then ok "gate: one red ref in a multi-ref push means NOTHING reaches the real remote (not even the green ref)"
else fail "gate: one red ref in a multi-ref push means nothing reaches the real remote (exit $GP_RC, good on origin: $(origin_has refs/heads/good && echo yes || echo no))"; fi
GP_OUT="$(git push gate bad good 2>&1)"; GP_RC=$?
if [ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/good; then ok "gate: ...whatever the order of the refs"; else fail "gate: ...whatever the order of the refs"; fi
git checkout -q main; git checkout -q -b good2; echo g2 > g2.txt; git add g2.txt; git commit -qm good2
GP_OUT="$(git push gate good good2 2>&1)"; GP_RC=$?
if [ "$GP_RC" -eq 0 ] && origin_has refs/heads/good && origin_has refs/heads/good2; then ok "gate: two green refs are forwarded together"
else fail "gate: two green refs are forwarded together (exit $GP_RC; $(printf '%s' "$GP_OUT" | tail -3 | tr '\n' ' '))"; fi

# the real push destination: remote.<name>.pushurl, not the fetch url (several push urls: refuse)
gate_repo gate-pushurl
git init -q --bare "$WORK/gate-pushurl-dest.git"
git remote set-url --push origin "$WORK/gate-pushurl-dest.git"
sh "$GATE_SH" init >/dev/null 2>&1
git checkout -q -b pu; echo p > p.txt; git add p.txt; git commit -qm pu
gate_push pu
if [ "$GP_RC" -eq 0 ] && git --git-dir="$WORK/gate-pushurl-dest.git" rev-parse -q --verify refs/heads/pu >/dev/null 2>&1 && ! origin_has refs/heads/pu; then ok "gate init: forwards to the push URL of the remote, not its fetch URL"
else fail "gate init: forwards to the push URL of the remote, not its fetch URL (exit $GP_RC)"; fi
git remote set-url --add --push origin "$WORK/gate-pushurl-other.git"
sh "$GATE_SH" init >/dev/null 2>&1; [ $? -ne 0 ] && ok "gate init: several push URLs are refused (the gate forwards to exactly one place)" || fail "gate init: several push URLs are refused"

# a hung check must end the push in time, including grandchildren that hold the connection to the pusher open
gate_repo gate-tree "CHECK_TEST=\"sh -c 'sleep $TAG_C' ; sleep $TAG_C\""
git -C "$(git rev-parse --git-common-dir)/slickrails-gate.git" config slickrails.timeout 1
git checkout -q -b tree-branch; echo t > t2.txt; git add t2.txt; git commit -qm tree
T_START="$(date +%s)"
gate_push tree-branch
T_SECS=$(( $(date +%s) - T_START ))
if [ "$GP_RC" -ne 0 ] && [ "$T_SECS" -le 8 ]; then ok "gate: a timed-out check with a grandchild still ends the push promptly (${T_SECS}s)"
else fail "gate: a timed-out check with a grandchild still ends the push promptly (exit $GP_RC after ${T_SECS}s)"; fi
# an unusable ps is a failure here, never an empty (and therefore "clean") process list
if PS_LIST="$(ps_commands 2>/dev/null)" && [ -n "$PS_LIST" ]; then
  [ "$(printf '%s\n' "$PS_LIST" | grep -c "[s]leep $TAG_C")" = "0" ] && ok "gate: ...and leaves no process behind" || { fail "gate: ...and leaves no process behind"; pkill -9 -f "sleep $TAG_C" 2>/dev/null; }
else fail "gate: ...and leaves no process behind (ps is not usable here, so this cannot be checked)"; fi

# the gate stops hung checks by walking the process tree with `ps`; where ps is unusable (a locked-down sandbox, the Codex
# review automation) it must say so and refuse the push, not run checks it could not stop
gate_repo gate-no-ps
mkdir -p "$WORK/gate-no-ps-bin"
printf '#!/bin/sh\necho "ps: Operation not permitted" >&2\nexit 1\n' > "$WORK/gate-no-ps-bin/ps"; chmod +x "$WORK/gate-no-ps-bin/ps"
git checkout -q -b noprs-branch; echo n > np.txt; git add np.txt; git commit -qm np
GP_OUT="$(PATH="$WORK/gate-no-ps-bin:$PATH" git push gate noprs-branch 2>&1)"; GP_RC=$?
if [ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/noprs-branch; then case "$GP_OUT" in *"needs 'ps'"*) ok "gate: without a usable ps the push is refused and the message names ps";; *) fail "gate: without a usable ps the push is refused and the message names ps (no mention of ps)";; esac
else fail "gate: without a usable ps the push is refused (exit $GP_RC, on origin: $(origin_has refs/heads/noprs-branch && echo yes || echo no))"; fi
# ...also when ps prints something and then fails (a truncated list is as useless as none)
printf '#!/bin/sh\necho "123 1"\necho "ps: Operation not permitted" >&2\nexit 1\n' > "$WORK/gate-no-ps-bin/ps"; chmod +x "$WORK/gate-no-ps-bin/ps"
git checkout -q main; git checkout -q -b noprs2-branch; echo n2 > np2.txt; git add np2.txt; git commit -qm np2
GP_OUT="$(PATH="$WORK/gate-no-ps-bin:$PATH" git push gate noprs2-branch 2>&1)"; GP_RC=$?
if [ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/noprs2-branch; then ok "gate: a ps that prints a partial list and then fails also refuses the push"
else fail "gate: a ps that prints a partial list and then fails also refuses the push (exit $GP_RC, on origin: $(origin_has refs/heads/noprs2-branch && echo yes || echo no))"; fi
# ...but the ps of Git Bash (no -A/-o, `ps -e` in its own format) is usable: green pushes go through and a hung
# check with a grandchild is still stopped in time
make_msys_ps "$WORK/msysps"
gate_repo gate-msys "CHECK_TEST=\"sh -c 'sleep $TAG_E' ; sleep $TAG_E\""
git -C "$(git rev-parse --git-common-dir)/slickrails-gate.git" config slickrails.timeout 1
git checkout -q -b msys-hung; echo h > h.txt; git add h.txt; git commit -qm h
T_START="$(date +%s)"
GP_OUT="$(PATH="$WORK/msysps:$PATH" git push gate msys-hung 2>&1)"; GP_RC=$?
T_SECS=$(( $(date +%s) - T_START ))
if [ "$GP_RC" -ne 0 ] && [ "$T_SECS" -le 8 ] && ! origin_has refs/heads/msys-hung && [ "$(running "[s]leep $TAG_E")" = "0" ]; then
  ok "gate: with a Git Bash style ps a hung check and its grandchild are stopped in time (${T_SECS}s)"
else fail "gate: with a Git Bash style ps a hung check and its grandchild are stopped in time (exit $GP_RC after ${T_SECS}s, left: $(running "[s]leep $TAG_E"); $(printf '%s' "$GP_OUT" | tail -2 | tr '\n' ' '))"; pkill -9 -f "sleep $TAG_E" 2>/dev/null; fi
printf 'CHECK_TEST="true"\n' > .slickrails/config.sh; git commit -qam "green checks"
# the 1-second limit was for the hung check only: on a slow Windows runner, creating the gate's worktree alone can take
# longer, and the green push was then declined as timed out (failed 2 of 3 runs on GitHub's windows-latest)
git -C "$(git rev-parse --git-common-dir)/slickrails-gate.git" config --unset slickrails.timeout
git checkout -q -b msys-green; echo g > g.txt; git add g.txt; git commit -qm g
GP_OUT="$(PATH="$WORK/msysps:$PATH" git push gate msys-green 2>&1)"; GP_RC=$?
[ "$GP_RC" -eq 0 ] && origin_has refs/heads/msys-green && ok "gate: with a Git Bash style ps a green push is forwarded" \
  || fail "gate: with a Git Bash style ps a green push is forwarded (exit $GP_RC; $(printf '%s' "$GP_OUT" | grep -v '^remote: *$' | tail -6 | tr '\n' ' '))"

# what a pushed commit may ask of the gate
gate_repo gate-safety 'GATE_LINK_DIRS="../escape ok-dir"'
mkdir -p ok-dir "$WORK/gate-escape-target"; echo m > ok-dir/m.txt
printf 'test -f ok-dir/m.txt && test ! -e ../escape\n' > t.sh
git add t.sh; git commit -qm "link dirs"; git push -q origin main
git checkout -q -b safe-branch; echo s > s.txt; git add s.txt; git commit -qm s
gate_push safe-branch
[ "$GP_RC" -eq 0 ] && ok "gate: GATE_LINK_DIRS links a relative directory but ignores a path that leaves the worktree" \
  || fail "gate: GATE_LINK_DIRS links a relative directory but ignores a path that leaves the worktree (exit $GP_RC; $(printf '%s' "$GP_OUT" | tail -3 | tr '\n' ' '))"
gate_repo gate-symlink
mv .slickrails/config.sh "$WORK/outside-config.sh"; ln -s "$WORK/outside-config.sh" .slickrails/config.sh
git add -A; git commit -qm "symlinked config"
git checkout -q -b symlink-branch; echo y > y.txt; git add y.txt; git commit -qm y
gate_push symlink-branch
if [ "$GP_RC" -ne 0 ]; then case "$GP_OUT" in *symlink*) ok "gate: a config.sh that is a symlink is refused";; *) fail "gate: a config.sh that is a symlink is refused (no mention of the symlink)";; esac
else fail "gate: a config.sh that is a symlink is refused (exit 0)"; fi

# a network failure is not a refusal
gate_repo gate-net
git -C "$(git rev-parse --git-common-dir)/slickrails-gate.git" config slickrails.target "$WORK/does-not-exist.git"
git checkout -q -b net-branch; echo n > n2.txt; git add n2.txt; git commit -qm n
gate_push net-branch
if [ "$GP_RC" -ne 0 ]; then case "$GP_OUT" in *"refused, unreachable or timed out"*) ok "gate: a forward failure says 'refused, unreachable or timed out' instead of claiming a refusal";; *) fail "gate: a forward failure is not described as a plain refusal";; esac
else fail "gate: forwarding to a missing target must fail (exit 0)"; fi

# a repository with another object format (sha256) gets a gate repository of the same format
if git init -q --object-format=sha256 "$WORK/sha256-probe" >/dev/null 2>&1; then
  rm -rf "$WORK/gate-sha256" "$WORK/gate-sha256-origin.git"
  git init -q --object-format=sha256 --bare "$WORK/gate-sha256-origin.git"
  git init -q --object-format=sha256 -b main "$WORK/gate-sha256"; cd "$WORK/gate-sha256" || exit 1
  git config user.email t@t; git config user.name t; git remote add origin "$WORK/gate-sha256-origin.git"
  mkdir .slickrails; printf 'CHECK_TEST="true"\n' > .slickrails/config.sh; git add -A; git commit -qm base
  sh "$GATE_SH" init >/dev/null 2>&1
  git push gate main >"$WORK/sha256.out" 2>&1
  [ $? -eq 0 ] && git --git-dir="$WORK/gate-sha256-origin.git" rev-parse -q --verify refs/heads/main >/dev/null 2>&1 \
    && ok "gate init: a sha256 repository gets a sha256 gate and its push goes through" \
    || fail "gate init: a sha256 repository gets a sha256 gate and its push goes through ($(tail -2 "$WORK/sha256.out" | tr '\n' ' '))"
fi

# ai-review.sh takes its base from SLICKRAILS_REVIEW_BASE when the gate passes one
printf 'ai-review base override: '
new_repo base-override-repo
mkdir .slickrails; cp "$KIT_DIR/templates/ai-review.sh" .slickrails/
echo a > a.txt; git add -A; git commit -qm a; BASE_A="$(git rev-parse HEAD)"
echo b > b.txt; git add -A; git commit -qm b
printf '#!/bin/sh\ncat >/dev/null\necho "VERDICT: PASS"\n' > "$WORK/gate-stub/claude"
BASE_OUT="$(PATH="$WORK/gate-stub:$PATH" SLICKRAILS_REVIEW_BASE="$BASE_A" sh .slickrails/ai-review.sh 2>&1)"
case "$BASE_OUT" in *"against $BASE_A"*) ok "ai-review: SLICKRAILS_REVIEW_BASE selects the base of the diff";; *) fail "ai-review: SLICKRAILS_REVIEW_BASE selects the base of the diff ($(printf '%s' "$BASE_OUT" | head -2 | tr '\n' ' '))";; esac

# after a rebase the upstream is no ancestor of HEAD: the review takes the default branch as its base, so what main
# gained in between is not reviewed a second time
new_repo rebase-base-repo
mkdir .slickrails; cp "$KIT_DIR/templates/ai-review.sh" .slickrails/
git init -q --bare "$WORK/rebase-base.git"; git remote add origin "$WORK/rebase-base.git"
echo a > a.txt; git add -A; git commit -qm a; git branch -M main; git push -q origin main 2>/dev/null
git checkout -q -b feature; echo mine > mine.txt; git add -A; git commit -qm mine; git push -q -u origin feature 2>/dev/null
git checkout -q main; echo from-main > main-only.txt; git add -A; git commit -qm "main moved"; git push -q origin main 2>/dev/null
git checkout -q feature; git rebase -q main 2>/dev/null
printf '#!/bin/sh\ncat > "%s/rebase.in"\necho "VERDICT: PASS"\n' "$WORK" > "$WORK/gate-stub/claude"
RB_OUT="$(PATH="$WORK/gate-stub:$PATH" sh .slickrails/ai-review.sh 2>&1)"
case "$RB_OUT" in *"against origin/main"*) ok "ai-review: after a rebase the base is the default branch, not the outdated upstream";; *) fail "ai-review: after a rebase the base is the default branch ($(printf '%s' "$RB_OUT" | head -1))";; esac
grep -q 'mine.txt' "$WORK/rebase.in" 2>/dev/null && ! grep -q 'main-only.txt' "$WORK/rebase.in" \
  && ok "ai-review: ...the diff holds the branch's change and not what main gained" || fail "ai-review: ...the diff holds the branch's change and not what main gained"

# ...also where the default branch has another name (the remote's HEAD says which), and with no default branch at
# all the outdated upstream is still reviewed against rather than nothing
git branch -q -m main trunk; git push -q origin trunk 2>/dev/null; git push -q origin --delete main 2>/dev/null
git remote set-head origin trunk 2>/dev/null; git fetch -q --prune origin 2>/dev/null
RB_OUT="$(PATH="$WORK/gate-stub:$PATH" sh .slickrails/ai-review.sh 2>&1)"
case "$RB_OUT" in *"against origin/trunk"*) ok "ai-review: a default branch with another name is found through the remote's HEAD";; *) fail "ai-review: a default branch with another name is found through the remote's HEAD ($(printf '%s' "$RB_OUT" | head -1))";; esac
git remote set-head origin --delete 2>/dev/null; git branch -q -D trunk 2>/dev/null
git update-ref -d refs/remotes/origin/main; git update-ref -d refs/remotes/origin/trunk
RB_OUT="$(PATH="$WORK/gate-stub:$PATH" sh .slickrails/ai-review.sh 2>&1)"
case "$RB_OUT" in *"against origin/feature"*) ok "ai-review: without any default branch the outdated upstream is the base (not no review)";; *) fail "ai-review: without any default branch the outdated upstream is the base ($(printf '%s' "$RB_OUT" | head -1))";; esac

# what the reviewer is given: no lockfiles, the sensitive areas named, and an honest verdict when the diff was cut
new_repo review-scope-repo
mkdir .slickrails; cp "$KIT_DIR/templates/ai-review.sh" .slickrails/
echo a > a.txt; git add -A; git commit -qm a; git branch -M main; git checkout -q -b feature
mkdir -p src db/migrations
printf '{"lockfileVersion":3}\n' > package-lock.json; echo 'x=1' > src/app.js; echo 'ALTER TABLE t ADD c int;' > db/migrations/001.sql
git add -A; git commit -qm change
printf '#!/bin/sh\ncat > "%s/scope.in"\necho "VERDICT: PASS"\n' "$WORK" > "$WORK/gate-stub/claude"
SC_OUT="$(PATH="$WORK/gate-stub:$PATH" sh .slickrails/ai-review.sh 2>&1)"; SC_RC=$?
[ "$SC_RC" -eq 0 ] && grep -q 'src/app.js' "$WORK/scope.in" && ! grep -q 'lockfileVersion' "$WORK/scope.in" \
  && ok "ai-review: lockfiles are left out of the reviewed diff" || fail "ai-review: lockfiles are left out of the reviewed diff (exit $SC_RC)"
grep -q 'database migrations' "$WORK/scope.in" && ok "ai-review: the sensitive areas a diff touches are named to the reviewer" || fail "ai-review: the sensitive areas a diff touches are named to the reviewer"
SC_OUT="$(PATH="$WORK/gate-stub:$PATH" REVIEW_MAX_KB=0 sh .slickrails/ai-review.sh 2>&1)"; SC_RC=$?
[ "$SC_RC" -eq 3 ] && case "$SC_OUT" in *"NOT a pass"*) true;; *) false;; esac && case "$SC_OUT" in *"src/app.js"*) true;; *) false;; esac \
  && ok "ai-review: a PASS for a diff that was cut is not a pass, and names the files that were not reviewed" \
  || fail "ai-review: a PASS for a diff that was cut is not a pass (exit $SC_RC: $(printf '%s' "$SC_OUT" | tail -2 | tr '\n' ' '))"
grep -q 'db/migrations/001.sql' "$WORK/scope.in" && ! grep -q 'x=1' "$WORK/scope.in" \
  && ok "ai-review: ...the reviewer gets the reviewed files' diff and the names of the rest" || fail "ai-review: ...the reviewer gets the reviewed files' diff and the names of the rest"
git checkout -q main; git checkout -q -b locks-only; printf '{"lockfileVersion":4}\n' > package-lock.json; git add -A; git commit -qm lock
SC_OUT="$(PATH="$WORK/gate-stub:$PATH" sh .slickrails/ai-review.sh 2>&1)"; SC_RC=$?
[ "$SC_RC" -eq 0 ] && case "$SC_OUT" in *"nothing to review"*) true;; *) false;; esac \
  && ok "ai-review: a change of lockfiles only needs no review" || fail "ai-review: a change of lockfiles only needs no review (exit $SC_RC)"

# gate remove
gate_repo gate-remove
sh "$GATE_SH" remove >/dev/null 2>&1
if ! git remote get-url gate >/dev/null 2>&1 && [ ! -d "$(git rev-parse --git-common-dir)/slickrails-gate.git" ]; then ok "gate remove: removes the remote and the gate repository"
else fail "gate remove: removes the remote and the gate repository"; fi
new_repo gate-noremote-repo
sh "$GATE_SH" init >/dev/null 2>&1; [ $? -ne 0 ] && ok "gate init: without a real remote it is an error" || fail "gate init: without a real remote it is an error"

# ---- the hooks build their own PATH (.slickrails/env.sh): own file, shares ok/fail/new_repo ----------------------
. "$KIT_DIR/tests/hook-path.sh"

# ---- the kit's own repo uses its own standard: its copies must not drift from the templates ---------------------
# (an outdated .githooks/pre-push without the pushed-SHA guard was found by the overall Codex review)
# CONTRIBUTING.md lists the same pairs as cp lines for a human; keep both in step
DOG_BAD=""
DOG_PAIRS="hooks/pre-commit:.githooks/pre-commit hooks/pre-push:.githooks/pre-push hooks/commit-msg:.githooks/commit-msg
           hooks/post-merge:.githooks/post-merge session-check.sh:.slickrails/session-check.sh
           ai-review.sh:.slickrails/ai-review.sh bash-guard.sh:.slickrails/bash-guard.sh dep-check.sh:.slickrails/dep-check.sh claude-settings.json:.claude/settings.json
           env.sh:.slickrails/env.sh codex-hooks.json:.codex/hooks.json"
for PAIR in $DOG_PAIRS; do
  DOG_SRC="${PAIR%%:*}"; DOG_DST="${PAIR#*:}"
  cmp -s "$KIT_DIR/templates/$DOG_SRC" "$KIT_DIR/$DOG_DST" || DOG_BAD="$DOG_BAD $DOG_DST"
done
[ -z "$DOG_BAD" ] && ok "dogfood: the repo's own hooks, scripts and Claude settings equal the templates" \
  || fail "dogfood: the repo's own hooks, scripts and Claude settings equal the templates (differ:$DOG_BAD)"

# ---- opt-in deep security workflow: how the third-party action is used ----------------------------------------
# (checked against anthropics/claude-code-security-review's action.yml: it scans only the FIRST commit of a PR
# unless run-every-commit is true, has no tags, and has no fork-PR check of its own)
SRW="$KIT_DIR/templates/workflows/security-review-ai.yml"
grep -Eq 'uses: anthropics/claude-code-security-review@[0-9a-f]{40}( |$)' "$SRW" \
  && ok "security-review-ai.yml: the third-party action is pinned to a commit SHA" \
  || fail "security-review-ai.yml: the third-party action is pinned to a commit SHA"
grep -q 'claude-code-security-review@main' "$SRW" \
  && fail "security-review-ai.yml: no moving @main reference" || ok "security-review-ai.yml: no moving @main reference"
grep -Eq '^[[:space:]]+run-every-commit:[[:space:]]*"?true"?[[:space:]]*$' "$SRW" \
  && ok "security-review-ai.yml: every commit of a PR is scanned (run-every-commit)" \
  || fail "security-review-ai.yml: every commit of a PR is scanned (run-every-commit)"
grep -q 'github.event.pull_request.head.repo.full_name == github.repository' "$SRW" \
  && ok "security-review-ai.yml: fork PRs are skipped" || fail "security-review-ai.yml: fork PRs are skipped"

# (YAML_PARSE, the YAML parser, sits before the sections: SLI-306 uses it too)
if [ -n "$YAML_PARSE" ]; then
  YAML_BAD=""
  for WF in "$KIT_DIR"/templates/workflows/*.yml; do
    eval "$YAML_PARSE \"\$WF\"" >/dev/null 2>&1 || YAML_BAD="$YAML_BAD $(basename "$WF")"
  done
  [ -z "$YAML_BAD" ] && ok "workflow templates: every file is valid YAML" || fail "workflow templates: every file is valid YAML (broken:$YAML_BAD)"
else
  printf 'SKIP  workflow templates: no YAML parser (python3 with PyYAML, or ruby) — validity not checked\n'
fi
# Dependabot: every template variant is valid YAML and lists exactly the ecosystems its name says
DEPV_BAD=""
for V in "$KIT_DIR"/templates/dependabot/*.yml; do
  DEPV_WANT="$(basename "$V" .yml | sed 's/actions/github-actions/' | tr '-' ' ' | sed 's/github actions/github-actions/') "
  DEPV_GOT="$(grep -E '^[[:space:]]*- package-ecosystem:' "$V" | sed 's/.*:[[:space:]]*//' | tr '\n' ' ')"
  [ "$DEPV_GOT" = "$DEPV_WANT" ] || DEPV_BAD="$DEPV_BAD $(basename "$V")"
  if [ -n "$YAML_PARSE" ]; then eval "$YAML_PARSE \"\$V\"" >/dev/null 2>&1 || DEPV_BAD="$DEPV_BAD $(basename "$V"):yaml"; fi
done
[ -z "$DEPV_BAD" ] && ok "dependabot templates: each variant lists the ecosystems its name says, as valid YAML" \
  || fail "dependabot templates: each variant lists the ecosystems its name says, as valid YAML (wrong:$DEPV_BAD)"

# ---- workflow templates, hardened (SLI-322) ----------------------------------------------------------------------
# (wf_step and wf_run, which take a step out of a workflow file, sit before the sections: SLI-306 uses them too)
# Secrets scan: the gitleaks CLI over the pull request's own commits (base..head, however many), the push's commits, or
# the whole history (schedule, first push, a force push whose old head is gone). gitleaks-action needed a paid licence in organisation repos and read only
# the first 30 commits of a PR. gitleaks itself says "no leaks found" for a range git cannot resolve: that must be red.
# Fixture assembled from parts so this file itself never matches the scanner.
GL_KEY="AKIA""QYLPMN5HHHFPZAM2"
# SLI-350: the step reads the trusted .gitleaks.toml with tomllib (python 3.11+; the workflow runs on ubuntu-latest, python
# 3.12). A machine whose python3 is older (macOS ships 3.9) gets a python3 shim on PATH that runs the first python with tomllib.
GL_PY=""
for GL_P in python3.13 python3.12 python3.11 python3; do
  if command -v "$GL_P" >/dev/null 2>&1 && "$GL_P" -c 'import tomllib' >/dev/null 2>&1; then GL_PY="$(command -v "$GL_P")"; break; fi
done
if [ -n "$GL_PY" ]; then
  mkdir -p "$WORK/gl-bin"
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$GL_PY" > "$WORK/gl-bin/python3"; chmod +x "$WORK/gl-bin/python3"
fi
if ! command -v gitleaks >/dev/null 2>&1; then
  printf 'SKIP  security.yml: gitleaks scan step not run (no gitleaks on PATH)\n'
elif [ -z "$GL_PY" ]; then
  printf 'SKIP  security.yml: gitleaks scan step not run (no python 3.11+ with tomllib: tried python3.13, python3.12, python3.11, python3)\n'
else
  new_repo gl-scan
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" > old.txt; git add old.txt; git commit -qm "old leak"
  git rm -q old.txt; git commit -qm "gone again"; GL_BASE="$(git rev-parse HEAD)"
  GL_I=1; while [ $GL_I -le 34 ]; do echo "$GL_I" > "f$GL_I.txt"; git add .; git commit -qm "c$GL_I"; GL_I=$((GL_I+1)); done
  GL_CLEAN="$(git rev-parse HEAD)"
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" > new.txt; git add new.txt; git commit -qm "c35 leaks"; GL_LEAK="$(git rev-parse HEAD)"
  new_repo gl-clean; echo 1 > a.txt; git add a.txt; git commit -qm one; echo 2 > a.txt; git commit -qam two; cd "$WORK/gl-scan" || exit 1
  # SLI-350 regression fixtures (tests-only commit).
  new_repo gl-config
  git commit -q --allow-empty -m base; GL_CONFIG_BASE="$(git rev-parse HEAD)"
  printf 'title = "Project rules"\n' > .gitleaks.toml
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" > added.txt
  git add .; git commit -qm "add config and fixture"

  # SLI-350 review regression fixtures (tests only).
  new_repo gl-policy
  cat > .gitleaks.toml <<'GLTOML'
title = "Project rules"
[[allowlists]]
paths = ['^known\.txt$']
GLTOML
  git add .gitleaks.toml; git commit -qm "allow known fixture on base"
  GL_POLICY_BASE="$(git rev-parse HEAD)"
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" > known.txt
  git add known.txt; git commit -qm "add known fixture"
  GL_KNOWN="$(git rev-parse HEAD)"
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" > unexpected.txt
  git add unexpected.txt; git commit -qm "add unexpected fixture"
  GL_UNEXPECTED="$(git rev-parse HEAD)"
  sed 's/known/unexpected/' .gitleaks.toml > changed.toml
  mv changed.toml .gitleaks.toml
  git add .gitleaks.toml; git commit -qm "change allowlist in PR"
  GL_CHANGED="$(git rev-parse HEAD)"
  git checkout -q "$GL_UNEXPECTED"
  printf '%s:unexpected.txt:aws-access-token:1\n' "$GL_UNEXPECTED" > .gitleaksignore
  git add .gitleaksignore; git commit -qm "add ignore entry in PR"
  GL_IGNORED="$(git rev-parse HEAD)"
  git checkout -q "$GL_KNOWN"
  cat >> .gitleaks.toml <<'GLTOML'
[extend]
useDefault = false
path = 'other.toml'
disabledRules = ['aws-access-token']
GLTOML
  printf 'ignored.txt:aws-access-token:1\n' > .gitleaksignore
  git add .gitleaks.toml .gitleaksignore; git commit -qm "record base ignore and extension settings"
  GL_IGNORE_BASE="$(git rev-parse HEAD)"
  git rm -q .gitleaksignore
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" > ignored.txt
  git add ignored.txt; git commit -qm "add fixture covered by base ignore"
  GL_BASE_IGNORED="$(git rev-parse HEAD)"
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" > unexpected.txt
  git add unexpected.txt; git commit -qm "add fixture outside base ignore"
  GL_EXTENSION_LEAK="$(git rev-parse HEAD)"

  new_repo gl-merge
  echo original > conflict.txt; git add .; git commit -qm fork; GL_FORK="$(git rev-parse HEAD)"
  echo main > conflict.txt
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" > baseline.txt
  git add .; git commit -qm main; GL_MERGE_BASE="$(git rev-parse HEAD)"
  git checkout -qb feature "$GL_FORK"
  echo feature > conflict.txt; git commit -qam feature
  if git merge --no-edit "$GL_MERGE_BASE" > "$WORK/gl-merge.out" 2>&1 || [ -z "$(git ls-files -u)" ]; then
    fail "SLI-350: expected a merge conflict in the scanner fixture"
  fi
  echo resolved > conflict.txt; git add conflict.txt; git commit -qm "resolve merge"
  GL_MERGE_CLEAN="$(git rev-parse HEAD)"
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" >> conflict.txt
  git add conflict.txt; git commit -q --amend --no-edit; GL_MERGE_LEAK="$(git rev-parse HEAD)"

  # SLI-350 second review: red-first regression fixtures.
  new_repo gl-inline
  git commit -q --allow-empty -m base; GL_INLINE_BASE="$(git rev-parse HEAD)"
  printf 'aws_access_key_id = "%s" # gitleaks:allow\n' "$GL_KEY" > inline.txt
  git add inline.txt; git commit -qm "add inline fixture"
  GL_INLINE="$(git rev-parse HEAD)"

  new_repo gl-octopus
  git commit -q --allow-empty -m base; GL_OCTOPUS_BASE="$(git rev-parse HEAD)"
  for GL_BRANCH in first second third; do
    git checkout -qb "$GL_BRANCH" "$GL_OCTOPUS_BASE"
    echo "$GL_BRANCH" > "$GL_BRANCH.txt"; git add .; git commit -qm "$GL_BRANCH"
  done
  git checkout -q first
  git merge --no-ff --no-commit second third > "$WORK/gl-octopus.out" 2>&1 ||
    fail "SLI-350: expected a clean octopus merge in the scanner fixture"
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" > octopus.txt
  git add octopus.txt; git commit -qm "add merge-only fixture"
  GL_OCTOPUS="$(git rev-parse HEAD)"

  # SLI-350 third review (red first): an octopus merge in old history must not make full-history scans red for good.
  new_repo gl-octopus-clean
  git commit -q --allow-empty -m base; GL_OCTOPUS_CLEAN_BASE="$(git rev-parse HEAD)"
  for GL_BRANCH in first second third; do
    git checkout -qb "$GL_BRANCH" "$GL_OCTOPUS_CLEAN_BASE"
    echo "$GL_BRANCH" > "$GL_BRANCH.txt"; git add .; git commit -qm "$GL_BRANCH"
  done
  git checkout -q first
  git merge --no-ff -m "octopus" second third > "$WORK/gl-octopus-clean.out" 2>&1 ||
    fail "SLI-350: expected a clean octopus merge in the clean scanner fixture"
  GL_OCTOPUS_CLEAN="$(git rev-parse HEAD)"

  cd "$WORK/gl-policy" || exit 1
  git checkout -q "$GL_BASE_IGNORED"
  git show "$GL_IGNORE_BASE:.gitleaksignore" > .gitleaksignore
  git add .gitleaksignore; git commit -qm "restore ignore on default branch"
  GL_WEEKLY="$(git rev-parse HEAD)"
  printf 'aws_access_key_id = "%s"\n' "$GL_KEY" > unexpected.txt
  git add unexpected.txt; git commit -qm "add fixture outside the default branch policy"
  GL_WEEKLY_LEAK="$(git rev-parse HEAD)"
  cd "$WORK/gl-scan" || exit 1

  for F in templates/workflows/security.yml .github/workflows/security.yml; do
    GL_BAD=""
    if wf_step "$KIT_DIR/$F" "Scan for secrets"; then
      gl() { PATH="$WORK/gl-bin:$PATH" BASE="$1" HEAD="$2" wf_run > "$WORK/gl.out" 2>&1; }
      gl "$GL_BASE" "$GL_LEAK" && GL_BAD="$GL_BAD 35th-commit-of-PR-not-red"
      gl "$GL_BASE" "$GL_CLEAN" || GL_BAD="$GL_BAD clean-PR-red(old-leak-before-base-counted)"
      gl "" "$GL_CLEAN" && GL_BAD="$GL_BAD schedule-not-full-history"
      gl 0000000000000000000000000000000000000000 "$GL_CLEAN" && GL_BAD="$GL_BAD first-push-not-full-history"
      # a force push: the old head (before) is not in the clone; a re-run must not stay red for it
      ( cd "$WORK/gl-clean" && gl cafecafecafecafecafecafecafecafecafecafe "$(git rev-parse HEAD)" ) || GL_BAD="$GL_BAD force-push-unknown-base-red"
      gl cafecafecafecafecafecafecafecafecafecafe "$GL_CLEAN" && GL_BAD="$GL_BAD force-push-not-full-history"
      gl "$GL_BASE" deadbeefdeadbeefdeadbeefdeadbeefdeadbeef && GL_BAD="$GL_BAD unknown-head-green"
      # SLI-350 regression assertions (tests-only commit).
      ( cd "$WORK/gl-config" && ! gl "$GL_CONFIG_BASE" "$(git rev-parse HEAD)" ) && grep -q 'added.txt' "$WORK/gl.out" \
        && ok "$F: SLI-350 PR scan keeps default rules" || fail "$F: SLI-350 PR scan keeps default rules"
      # SLI-350 review regression assertions (tests only).
      ( cd "$WORK/gl-policy" && git checkout -q "$GL_KNOWN" && gl "$GL_POLICY_BASE" "$GL_KNOWN" ) \
        && ok "$F: SLI-350 honors the base allowlist" || fail "$F: SLI-350 honors the base allowlist"
      ( cd "$WORK/gl-policy" && git checkout -q "$GL_CHANGED" && ! gl "$GL_POLICY_BASE" "$GL_CHANGED" ) \
        && grep -q 'File:.*unexpected.txt' "$WORK/gl.out" && ! grep -q 'File:.*known.txt' "$WORK/gl.out" \
        && ok "$F: SLI-350 rejects a PR allowlist change" || fail "$F: SLI-350 rejects a PR allowlist change"
      ( cd "$WORK/gl-policy" && git checkout -q "$GL_IGNORED" && ! gl "$GL_KNOWN" "$GL_IGNORED" ) \
        && grep -q 'File:.*unexpected.txt' "$WORK/gl.out" \
        && ok "$F: SLI-350 rejects a PR fingerprint ignore" || fail "$F: SLI-350 rejects a PR fingerprint ignore"
      ( cd "$WORK/gl-policy" && git checkout -q "$GL_BASE_IGNORED" && gl "$GL_IGNORE_BASE" "$GL_BASE_IGNORED" ) \
        && ok "$F: SLI-350 honors the base fingerprint ignore" || fail "$F: SLI-350 honors the base fingerprint ignore"
      ( cd "$WORK/gl-policy" && git checkout -q "$GL_EXTENSION_LEAK" && ! gl "$GL_IGNORE_BASE" "$GL_EXTENSION_LEAK" ) \
        && grep -q 'File:.*unexpected.txt' "$WORK/gl.out" && ! grep -q 'File:.*ignored.txt' "$WORK/gl.out" \
        && ok "$F: SLI-350 enforces default rules with a base extension" || fail "$F: SLI-350 enforces default rules with a base extension"
      ( cd "$WORK/gl-merge" && gl "$GL_MERGE_BASE" "$GL_MERGE_CLEAN" ) \
        && ok "$F: SLI-350 merge scan excludes a baseline secret" || fail "$F: SLI-350 merge scan excludes a baseline secret"
      ( cd "$WORK/gl-merge" && ! gl "$GL_MERGE_BASE" "$GL_MERGE_LEAK" ) && grep -q 'conflict.txt' "$WORK/gl.out" \
        && ! grep -q 'baseline.txt' "$WORK/gl.out" \
        && ok "$F: SLI-350 merge scan finds the new secret only" || fail "$F: SLI-350 merge scan finds the new secret only"
      # SLI-350 second review: red-first regression assertions.
      for GL_EVENT in pull_request push; do
        ( cd "$WORK/gl-inline" && ! GITHUB_EVENT_NAME="$GL_EVENT" gl "$GL_INLINE_BASE" "$GL_INLINE" ) \
          && grep -q 'File:.*inline.txt' "$WORK/gl.out" \
          && ok "$F: SLI-350 $GL_EVENT scan detects a finding with an inline allow comment" \
          || fail "$F: SLI-350 $GL_EVENT scan detects a finding with an inline allow comment"
      done
      ( cd "$WORK/gl-octopus" && ! gl "$GL_OCTOPUS_BASE" "$GL_OCTOPUS" ) \
        && grep -q "octopus merge $GL_OCTOPUS is not supported" "$WORK/gl.out" \
        && ok "$F: SLI-350 octopus merge fails with a clear error" \
        || fail "$F: SLI-350 octopus merge fails with a clear error"
      # SLI-350 third review (red first): full-history scans take an octopus merge against its first parent, with a note.
      for GL_EVENT in schedule workflow_dispatch push; do
        # push: a first push has the all-zero before sha; schedule and manual runs have none
        GL_PRE=""; [ "$GL_EVENT" = push ] && GL_PRE=0000000000000000000000000000000000000000
        ( cd "$WORK/gl-octopus-clean" && GITHUB_EVENT_NAME="$GL_EVENT" gl "$GL_PRE" "$GL_OCTOPUS_CLEAN" ) \
          && grep -q "octopus merge $GL_OCTOPUS_CLEAN scanned against its first parent" "$WORK/gl.out" \
          && ok "$F: SLI-350 $GL_EVENT full-history scan passes a clean octopus merge with a note" \
          || fail "$F: SLI-350 $GL_EVENT full-history scan passes a clean octopus merge with a note"
        ( cd "$WORK/gl-octopus" && ! GITHUB_EVENT_NAME="$GL_EVENT" gl "$GL_PRE" "$GL_OCTOPUS" ) \
          && grep -q "octopus merge $GL_OCTOPUS scanned against its first parent" "$WORK/gl.out" \
          && grep -q 'File:.*octopus.txt' "$WORK/gl.out" \
          && ok "$F: SLI-350 $GL_EVENT full-history scan still finds a secret added by an octopus merge" \
          || fail "$F: SLI-350 $GL_EVENT full-history scan still finds a secret added by an octopus merge"
      done
      for GL_EVENT in pull_request push; do
        ( cd "$WORK/gl-octopus-clean" && ! GITHUB_EVENT_NAME="$GL_EVENT" gl "$GL_OCTOPUS_CLEAN_BASE" "$GL_OCTOPUS_CLEAN" ) \
          && grep -q "octopus merge $GL_OCTOPUS_CLEAN is not supported" "$WORK/gl.out" \
          && ok "$F: SLI-350 $GL_EVENT range with a new octopus merge stays red" \
          || fail "$F: SLI-350 $GL_EVENT range with a new octopus merge stays red"
      done
      for GL_EVENT in schedule workflow_dispatch; do
        ( cd "$WORK/gl-policy" && git checkout -q "$GL_WEEKLY" &&
          GITHUB_EVENT_NAME="$GL_EVENT" GITHUB_REF=refs/heads/main DEFAULT_BRANCH=main gl "" "$GL_WEEKLY" ) \
          && ok "$F: SLI-350 $GL_EVENT honors default branch policy" \
          || fail "$F: SLI-350 $GL_EVENT honors default branch policy"
        ( cd "$WORK/gl-policy" && git checkout -q "$GL_WEEKLY_LEAK" &&
          ! GITHUB_EVENT_NAME="$GL_EVENT" GITHUB_REF=refs/heads/main DEFAULT_BRANCH=main gl "" "$GL_WEEKLY_LEAK" ) \
          && grep -q 'File:.*unexpected.txt' "$WORK/gl.out" && ! grep -Eq 'File:.*(known|ignored)\.txt' "$WORK/gl.out" \
          && ok "$F: SLI-350 $GL_EVENT still enforces built-in rules" \
          || fail "$F: SLI-350 $GL_EVENT still enforces built-in rules"
      done
      ( cd "$WORK/gl-policy" && git checkout -q "$GL_WEEKLY" &&
        ! GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/feature DEFAULT_BRANCH=main gl "" "$GL_WEEKLY" ) \
        && grep -q 'File:.*known.txt' "$WORK/gl.out" \
        && ok "$F: SLI-350 manual scan of another branch uses built-in policy" \
        || fail "$F: SLI-350 manual scan of another branch uses built-in policy"
    else GL_BAD=" no-step-named-Scan-for-secrets"; fi
    [ -z "$GL_BAD" ] && ok "$F: gitleaks scans every commit of a PR, the full history without a known base, an unknown head is red" \
      || fail "$F: gitleaks scans every commit of a PR, the full history without a known base, an unknown head is red (wrong:$GL_BAD)"
  done
  cd "$KIT_DIR" || exit 1
fi
# least privilege: every workflow reads the repo by default, whatever the repo's default token permissions are (older
# repos and organisations hand out write); only the AI reviews, which comment on the PR, get more
PERM_BAD=""
for WF in "$KIT_DIR"/templates/workflows/*.yml "$KIT_DIR"/.github/workflows/*.yml; do
  awk '/^permissions:/{p=1; next} p && /^[^ ]/{p=0} p && /^  contents: read *$/{f=1} END{exit !f}' "$WF" \
    || PERM_BAD="$PERM_BAD $(basename "$WF"):no-top-level-contents-read"
  case "$(basename "$WF")" in claude-review.yml|security-review-ai.yml) ;;
    *) grep -Eq '^ *[a-z-]+: *write' "$WF" && PERM_BAD="$PERM_BAD $(basename "$WF"):write";; esac
done
[ -z "$PERM_BAD" ] && ok "workflows: read-only token by default, write only for the AI reviews" \
  || fail "workflows: read-only token by default, write only for the AI reviews (wrong:$PERM_BAD)"
# a step that gets a secret runs a third-party action pinned to a commit: a moved tag cannot swap the code that
# holds the key. claude-code-action keeps its version readable in a comment (Dependabot updates both; the security
# review action has no tags to name). Everything else stays on tags.
PIN_BAD=""
for WF in "$KIT_DIR"/templates/workflows/*.yml "$KIT_DIR"/actions/*/action.yml; do
  PIN_BAD="$PIN_BAD$(awk -v f="$(basename "$(dirname "$WF")")/$(basename "$WF")" '
    function check() { if (u != "" && c && u !~ /^actions\// && (u !~ /@[0-9a-f]{40}( |$)/ || (u ~ /claude-code-action/ && u !~ / # v[0-9]/)))
                         printf " %s:%s", f, u; u = ""; c = 0 }
    /^ *steps:/ { check(); d = 0; next }
    /^ *- / { m = index($0, "-"); if (m <= d || !d) { check(); d = m } }
    /^ *(- )?uses: / { u = $0; sub(/^ *(- )?uses: */, "", u) }
    /secrets\.|inputs\.[a-z_]*(token|key)/ { c = 1 }
    END { check() }' "$WF")"
done
[ -z "$PIN_BAD" ] && ok "workflow templates: a step that gets a secret runs an action pinned to a commit, version in a comment" \
  || fail "workflow templates: a step that gets a secret runs an action pinned to a commit, version in a comment (wrong:$PIN_BAD)"
# PR size counts only what the PR changes: from the merge base, not against a main that grew since the branch
# started. A git diff that fails (an unknown commit) is red, not "0 changed lines".
new_repo pr-size
seq 1 10 > a.txt; git add a.txt; git commit -qm base; PS_FORK="$(git rev-parse HEAD)"
seq 1 900 | sed s/^/main-/ > main-grew.txt; git add main-grew.txt; git commit -qm "main grows"; PS_BASE="$(git rev-parse HEAD)"
git checkout -q -b ps800 "$PS_FORK"; seq 1 800 | sed s/^/pr-/ > pr.txt; git add pr.txt; git commit -qm 800; PS_800="$(git rev-parse HEAD)"
seq 1 801 | sed s/^/pr-/ > pr.txt; git add pr.txt; git commit -qm 801; PS_801="$(git rev-parse HEAD)"
for F in templates/workflows/pr-size.yml .github/workflows/pr-size.yml actions/pr-size/action.yml; do
  PS_BAD=""
  if wf_step "$KIT_DIR/$F" "Count changed lines"; then
    pr_size() { MAX=800 LABELS="" BASE="$1" HEAD="$2" wf_run > "$WORK/ps.out" 2>&1; }
    pr_size "$PS_BASE" "$PS_800" || PS_BAD="$PS_BAD 800-lines-red($(grep -o 'Changed lines[^/]*' "$WORK/ps.out"))"
    pr_size "$PS_BASE" "$PS_801" && PS_BAD="$PS_BAD 801-lines-green"
    pr_size deadbeefdeadbeefdeadbeefdeadbeefdeadbeef "$PS_800" && PS_BAD="$PS_BAD failed-diff-green"
    # SLI-350 regression assertions (tests-only commit).
    if [ "$F" = actions/pr-size/action.yml ]; then
      for PS_MAX in 8oo '' -1 99999999999999999999999999; do
        if MAX="$PS_MAX" LABELS="" BASE="$PS_BASE" HEAD="$PS_801" wf_run > "$WORK/ps.out" 2>&1 \
          || ! grep -q 'Invalid max' "$WORK/ps.out"; then
          fail "$F: SLI-350 rejects invalid max '$PS_MAX' with a clear error"
        else ok "$F: SLI-350 rejects invalid max '$PS_MAX' with a clear error"; fi
      done
    fi
  else PS_BAD=" no-step-named-Count-changed-lines"; fi
  [ -z "$PS_BAD" ] && ok "$F: counts the PR's own lines from the merge base (800 green, 801 red), a failed diff is red" \
    || fail "$F: counts the PR's own lines from the merge base (800 green, 801 red), a failed diff is red (wrong:$PS_BAD)"
done
cd "$KIT_DIR" || exit 1
# the deep AI security review also runs when a draft is marked ready for review without a new push
grep -A1 '^  pull_request:' "$KIT_DIR/templates/workflows/security-review-ai.yml" | grep -Eq 'types:.*ready_for_review' \
  && ok "security-review-ai.yml: runs when a draft is marked ready for review" || fail "security-review-ai.yml: runs when a draft is marked ready for review"
# the kit's own CI installs the same pinned gitleaks before the suite, so the scan tests above run there instead of SKIP
GL_PIN() { wf_step "$KIT_DIR/$1" "Install gitleaks" && grep -E '^export (VERSION|SHA256)=' "$WORK/step.sh"; }
[ -n "$(GL_PIN .github/workflows/security.yml)" ] && [ "$(GL_PIN .github/workflows/ci.yml)" = "$(GL_PIN .github/workflows/security.yml)" ] \
  && [ "$(GL_PIN templates/workflows/security.yml)" = "$(GL_PIN .github/workflows/security.yml)" ] \
  && awk '/name: Install gitleaks/{g=NR} /name: Test suite/{t=NR} END{exit !(g && t && g < t)}' "$KIT_DIR/.github/workflows/ci.yml" \
  && ok ".github/workflows/ci.yml: installs the gitleaks security.yml pins, before the test suite" \
  || fail ".github/workflows/ci.yml: installs the gitleaks security.yml pins, before the test suite"
# one red OS must not cancel the others: every run shows all three results (a macOS job still waiting for its runner
# was cancelled when Windows went red, and looked like a hang, SLI-317)
awk '/^ *strategy:/{s=1} s && /^ *fail-fast: false( |#|$)/{f=1} s && /^ *matrix:/{exit} END{exit !f}' "$KIT_DIR/.github/workflows/ci.yml" \
  && ok ".github/workflows/ci.yml: a red job does not cancel the other operating systems (fail-fast: false)" \
  || fail ".github/workflows/ci.yml: a red job does not cancel the other operating systems (fail-fast: false)"
# marking a draft ready sent two runs at once, a push while still a draft and ready_for_review; with one concurrency
# group per ref the draft run (its job skipped) cancelled the real one, and no CI ran at all (PR 53).
# ci_group <draft>: the group of a pull_request run on refs/pull/1/merge, "unreadable" for anything else in it
ci_group() {
  sed -n 's/^  group: \(.*\)$/\1/p' "$KIT_DIR/.github/workflows/ci.yml" | sed -e 's/\${{ github\.ref }}/refs\/pull\/1\/merge/g' \
    -e "s/\${{ github\.event\.pull_request\.draft }}/$1/g" -e 's/.*\${{.*/unreadable/'
}
CG_DRAFT="$(ci_group true)"; CG_READY="$(ci_group false)"
[ -n "$CG_READY" ] && [ "$CG_READY" != unreadable ] && [ "$CG_DRAFT" != "$CG_READY" ] && [ "$CG_READY" = "$(ci_group false)" ] \
  && grep -q '^  cancel-in-progress: true$' "$KIT_DIR/.github/workflows/ci.yml" \
  && ok ".github/workflows/ci.yml: a draft run cannot cancel a ready one (own concurrency group); a newer push still cancels" \
  || fail ".github/workflows/ci.yml: a draft run cannot cancel a ready one (own concurrency group); a newer push still cancels (draft: $CG_DRAFT, ready: $CG_READY)"
# Windows runs the suite as ten parts, each a job on its own runner (side by side on one runner the parts slowed each
# other down: 29:40 for three; four by lines left one at 19:05, docs/features/windows-ci-speed.md). The required
# check keeps its name: the job "windows" collects the parts. GitHub counts a skipped required check as passed, so it
# runs always() and is red unless every part is green (failure, cancelled, skipped); in a draft it is skipped like
# the rest (SLI-340). It is named like ci, `name: ci` and a matrix of one: GitHub adds the matrix value while it runs
# ("ci (windows-latest)"), but a skipped matrix job reports plain "ci". A fixed name "ci (windows-latest)" reported
# that name as skipped in a draft, which passed the required check on the same commit until the real run ended.
# ci_job <job> <field>: a job-level line `    <field>: …` of .github/workflows/ci.yml, without trailing comment
# (a field "    os" reads the matrix line under strategy)
ci_job() {
  awk -v j="$1" -v f="$2" '/^jobs:/ { in_j = 1; next } in_j && /^  [^ #]/ { cur = $0; sub(/^  /, "", cur); sub(/:.*/, "", cur) }
    in_j && cur == j && index($0, "    " f ":") == 1 { v = substr($0, length(f) + 7); sub(/ +#.*$/, "", v); print v; exit }' \
    "$KIT_DIR/.github/workflows/ci.yml"
}
WJ_BAD=""
# protect requires every check named "ci (…)": three, as before, all from a matrix; the parts must not add any
[ "$(ci_job windows '    os')" = "[windows-latest]" ] || WJ_BAD="$WJ_BAD collector-matrix:[$(ci_job windows '    os')]"
[ "$(ci_job windows name)" = "ci" ] || WJ_BAD="$WJ_BAD collector-name:[$(ci_job windows name)]"
WJ_NAMES="$(sed -n 's/^    name: //p' "$KIT_DIR/.github/workflows/ci.yml" | grep '^ci (')"
[ -z "$WJ_NAMES" ] || WJ_BAD="$WJ_BAD fixed-ci-name:[$WJ_NAMES]"
[ "$(ci_job windows needs)" = "windows-part" ] || WJ_BAD="$WJ_BAD needs:[$(ci_job windows needs)]"
# a draft skips all of them the same way; the collector adds always(), so a skipped or red part still reaches it
WJ_IF="$(ci_job ci if)"
[ -n "$WJ_IF" ] && [ "$(ci_job windows-part if)" = "$WJ_IF" ] || WJ_BAD="$WJ_BAD part-if:[$(ci_job windows-part if)]"
[ "$(ci_job windows if)" = "always() && ($WJ_IF)" ] || WJ_BAD="$WJ_BAD collector-if:[$(ci_job windows if)]"
# the parts: ten, on Windows, each runs its own part of ten
[ "$(ci_job windows-part runs-on)" = "windows-latest" ] || WJ_BAD="$WJ_BAD part-os"
grep -q '^        part: \[1, 2, 3, 4, 5, 6, 7, 8, 9, 10\]$' "$KIT_DIR/.github/workflows/ci.yml" || WJ_BAD="$WJ_BAD part-matrix"
grep -q '^          SLICKRAILS_TESTS_SHARD: \${{ matrix\.part }}/10$' "$KIT_DIR/.github/workflows/ci.yml" || WJ_BAD="$WJ_BAD part-shard"
# the collector's verdict: needs.windows-part.result must be success, and each part must report its own success (a part
# cancelled before it got a runner can leave the matrix result green, as on macOS)
awk '/^  windows-part:$/ { job=1; next } job && /^  [^ #]/ { exit } job' "$KIT_DIR/.github/workflows/ci.yml" > "$WORK/windows-part.yml"
awk '/^  windows:$/ { job=1; next } job && /^  [^ #]/ { exit } job' "$KIT_DIR/.github/workflows/ci.yml" > "$WORK/windows.yml"
WJ_IN=""; WJ_OK=""
for WJ_K in 1 2 3 4 5 6 7 8 9 10; do
  grep -Fxq "      part_$WJ_K: \${{ matrix.part == $WJ_K && steps.suite.outcome || '' }}" "$WORK/windows-part.yml" || WJ_BAD="$WJ_BAD missing-output:$WJ_K"
  WJ_IN="$WJ_IN \${{ needs.windows-part.outputs.part_$WJ_K }}"; WJ_OK="$WJ_OK success"
done
grep -q '^        id: suite$' "$WORK/windows-part.yml" || WJ_BAD="$WJ_BAD no-step-id"
grep -Fxq "          PART_RESULTS:$WJ_IN" "$WORK/windows.yml" || WJ_BAD="$WJ_BAD missing-output-inputs"
WJ_OK="${WJ_OK# }"
if wf_step "$WORK/windows.yml" 'All Windows parts green'; then
  for WJ_R in failure cancelled skipped ""; do
    ( cd "$WORK" && PARTS="$WJ_R" PART_RESULTS="$WJ_OK" wf_run >/dev/null 2>&1 ) && WJ_BAD="$WJ_BAD green-on:[$WJ_R]"
  done
  # one part missing (no runner), cancelled (timeout), skipped or failed, with the matrix result still success: red
  for WJ_R in "${WJ_OK% success}" " ${WJ_OK#success }" "${WJ_OK% success} cancelled" "${WJ_OK% success} skipped" "failure ${WJ_OK#success }" "$WJ_OK success"; do
    ( cd "$WORK" && PARTS=success PART_RESULTS="$WJ_R" wf_run >/dev/null 2>&1 ) && WJ_BAD="$WJ_BAD green-with-parts:[$WJ_R]"
  done
  ( cd "$WORK" && PARTS=success PART_RESULTS="$WJ_OK" wf_run >/dev/null 2>&1 ) || WJ_BAD="$WJ_BAD red-on-success"
  grep -q '^          PARTS: \${{ needs\.windows-part\.result }}$' "$WORK/windows.yml" || WJ_BAD="$WJ_BAD parts-not-from-needs"
else WJ_BAD="$WJ_BAD no-collector-step"; fi
[ -z "$WJ_BAD" ] && ok ".github/workflows/ci.yml: Windows as ten part jobs; 'ci (windows-latest)' is green only when all ten report success, skipped in a draft" \
  || fail ".github/workflows/ci.yml: Windows as ten part jobs; 'ci (windows-latest)' is green only when all ten report success, skipped in a draft (wrong:$WJ_BAD)"
# SLI-349: GitHub derives every required check name from a matrix, so draft jobs report plain "ci".
[ "$(ci_job ci '    os')" = "[ubuntu-latest]" ] && [ -z "$(ci_job ci name)" ] && [ "$(ci_job ci timeout-minutes)" = 15 ] \
  && ok ".github/workflows/ci.yml: Linux keeps 'ci (ubuntu-latest)' and its 15-minute limit" \
  || fail ".github/workflows/ci.yml: Linux keeps 'ci (ubuntu-latest)' and its 15-minute limit"
MJ_BAD=""
awk '/^  macos-part:$/ { job=1; next } job && /^  [^ #]/ { exit } job' "$KIT_DIR/.github/workflows/ci.yml" > "$WORK/macos-part.yml"
[ "$(ci_job macos-part runs-on)" = macos-15 ] || MJ_BAD="$MJ_BAD part-os"
[ "$(ci_job macos-part if)" = "$WJ_IF" ] || MJ_BAD="$MJ_BAD part-if"
[ "$(ci_job macos-part '  fail-fast')" = false ] || MJ_BAD="$MJ_BAD fail-fast"
[ "$(ci_job macos-part '    part')" = "[1, 2, 3]" ] || MJ_BAD="$MJ_BAD part-matrix"
grep -q '^          SLICKRAILS_TESTS_SHARD: \${{ matrix\.part }}/3$' "$WORK/macos-part.yml" || MJ_BAD="$MJ_BAD part-shard"
grep -q '^        run: sh tests/run\.sh$' "$WORK/macos-part.yml" || MJ_BAD="$MJ_BAD suite-command"
[ -z "$MJ_BAD" ] && ok ".github/workflows/ci.yml: macOS runs all three shards on macos-15" \
  || fail ".github/workflows/ci.yml: macOS runs all three shards on macos-15 (wrong:$MJ_BAD)"
MJ_BAD=""
awk '/^  macos:$/ { job=1; next } job && /^  [^ #]/ { exit } job' "$KIT_DIR/.github/workflows/ci.yml" > "$WORK/macos.yml"
[ "$(ci_job macos name)" = ci ] && [ "$(ci_job macos '    os')" = "[macos-15]" ] || MJ_BAD="$MJ_BAD required-name"
[ "$(ci_job macos needs)" = macos-part ] || MJ_BAD="$MJ_BAD needs"
[ "$(ci_job macos if)" = "always() && ($WJ_IF)" ] || MJ_BAD="$MJ_BAD collector-if"
grep -q '^          PARTS: \${{ needs\.macos-part\.result }}$' "$WORK/macos.yml" || MJ_BAD="$MJ_BAD parts-not-from-needs"
# A runnerless cancellation can leave the matrix result green. Each shard must also report its own result.
for MJ_K in 1 2 3; do
  grep -Fxq "      part_$MJ_K: \${{ matrix.part == $MJ_K && steps.suite.outcome || '' }}" "$WORK/macos-part.yml" \
    || MJ_BAD="$MJ_BAD missing-output:$MJ_K"
done
grep -Fxq '          PART_RESULTS: ${{ needs.macos-part.outputs.part_1 }} ${{ needs.macos-part.outputs.part_2 }} ${{ needs.macos-part.outputs.part_3 }}' "$WORK/macos.yml" \
  || MJ_BAD="$MJ_BAD missing-output-inputs"
if wf_step "$WORK/macos.yml" 'All macOS parts green'; then
  for MJ_R in failure cancelled skipped ""; do
    ( cd "$WORK" && PARTS="$MJ_R" PART_RESULTS='success success success' wf_run >/dev/null 2>&1 ) && MJ_BAD="$MJ_BAD green-on:[$MJ_R]"
  done
  for MJ_R in ' success success' 'success  success' 'success success ' 'success cancelled success' 'success failure success'; do
    ( cd "$WORK" && PARTS=success PART_RESULTS="$MJ_R" wf_run >/dev/null 2>&1 ) && MJ_BAD="$MJ_BAD green-with-parts:[$MJ_R]"
  done
  ( cd "$WORK" && PARTS=success PART_RESULTS='success success success' wf_run >/dev/null 2>&1 ) || MJ_BAD="$MJ_BAD red-on-success"
else MJ_BAD="$MJ_BAD no-collector-step"; fi
[ -z "$MJ_BAD" ] && ok ".github/workflows/ci.yml: 'ci (macos-15)' fails on any non-successful part, skipped in a draft" \
  || fail ".github/workflows/ci.yml: 'ci (macos-15)' fails on any non-successful part, skipped in a draft (wrong:$MJ_BAD)"
# the download is pinned: a file whose checksum does not match is never put on the PATH
mkdir -p "$WORK/gl-stub"; printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && { shift; printf "not gitleaks" > "$1"; }; shift; done\n' > "$WORK/gl-stub/curl"
chmod +x "$WORK/gl-stub/curl"
for F in templates/workflows/security.yml .github/workflows/security.yml; do
  rm -rf "$WORK/gl-tmp"; mkdir -p "$WORK/gl-tmp"; : > "$WORK/gl-path"
  if wf_step "$KIT_DIR/$F" "Install gitleaks" && grep -Eq 'sha256sum|[0-9a-f]{64}' "$WORK/step.sh"; then
    ( cd "$WORK/gl-tmp" && PATH="$WORK/gl-stub:$PATH" RUNNER_TEMP="$WORK/gl-tmp" GITHUB_PATH="$WORK/gl-path" wf_run >/dev/null 2>&1 )
    GL_RC=$?
  else GL_RC=0; fi
  [ "$GL_RC" -ne 0 ] && [ ! -s "$WORK/gl-path" ] && [ ! -e "$WORK/gl-tmp/gitleaks" ] \
    && ok "$F: a gitleaks download with the wrong checksum fails the job and is not installed" \
    || fail "$F: a gitleaks download with the wrong checksum fails the job and is not installed (exit $GL_RC)"
  ! grep -q 'gitleaks/gitleaks-action\|secrets\.' "$KIT_DIR/$F" \
    && ok "$F: the secrets scan needs no action licence and no secret" || fail "$F: the secrets scan needs no action licence and no secret"
done

# ---- the templates are as current as the kit's own workflows (which Dependabot keeps current) --------------------
# (found 2026-11-12: the kit ran actions/checkout@v7, every template still shipped v4)
ACT_BAD=""
OWN_ACTIONS="$(grep -rhoE 'uses: +[A-Za-z0-9_./-]+@[A-Za-z0-9.]+' "$KIT_DIR/.github/workflows" | sed 's/uses: *//' | sort -u)"
for A in $OWN_ACTIONS; do
  grep -rhoE "uses: +${A%@*}@[A-Za-z0-9.]+" "$KIT_DIR/templates/workflows" "$KIT_DIR/actions" | sed 's/uses: *//' | sort -u | grep -vxF "$A" >/dev/null \
    && ACT_BAD="$ACT_BAD ${A%@*}"
done
[ -z "$ACT_BAD" ] && ok "workflow templates: every action the kit's own workflows use has the same version in the templates" \
  || fail "workflow templates: other action versions than the kit's own workflows (bump the templates:$ACT_BAD)"

# ---- shipped files carry no internal ticket IDs ------------------------------------------------------------------
# (found 2026-12-06: a guard comment named an internal ticket, and a downstream public-scrub check flagged the copy)
# templates/ goes into other people's repos, and so do the examples built from it; CHANGELOG and docs keep their IDs.
TID_HITS="$(grep -rlE 'SLI-[0-9]+' "$KIT_DIR/templates" "$KIT_DIR/examples" 2>/dev/null | sed "s|^$KIT_DIR/||" | tr '\n' ' ')"
[ -z "$TID_HITS" ] && ok "shipped files: templates/ and examples/ name no internal ticket ID" \
  || fail "shipped files: internal ticket IDs in $TID_HITS(drop them; CHANGELOG and docs may keep them)"
TID_PROBE="$WORK/tid-probe"; mkdir -p "$TID_PROBE"; printf '# fixed in SLI-1\n' > "$TID_PROBE/x.sh"
grep -rlE 'SLI-[0-9]+' "$TID_PROBE" >/dev/null && ok "shipped files: the ticket ID search finds a planted ID" \
  || fail "shipped files: the ticket ID search misses a planted ID"

# ---- Node CI template: the package manager's downloads are cached, keyed by the lockfile ------------------------
# (every other stack template cached already; a cold install on every PR run is the classic slow CI)
NODE_CI="$WORK/ci-node.yml"   # Node's CI as init puts it together for Node in the root
( STACKS_DIR="$KIT_DIR/stacks"; . "$STACKS_DIR/lib.sh"; stacks_ci "node:." "$NODE_CI" ) >/dev/null 2>&1
grep -q 'uses: actions/cache@' "$NODE_CI" && grep -q "hashFiles('package-lock.json', 'pnpm-lock.yaml', 'yarn.lock', 'bun.lock', 'bun.lockb')" "$NODE_CI" \
  && grep -q '[~]/.npm' "$NODE_CI" && grep -q 'pnpm/store' "$NODE_CI" && grep -q 'bun/install/cache' "$NODE_CI" \
  && ok "node CI: caches npm/pnpm/yarn/bun downloads keyed by the lockfile" || fail "node CI: caches npm/pnpm/yarn/bun downloads keyed by the lockfile"

# ---- Node CI template: the package manager is chosen like init chooses it (SLI-211) (needs the section above) ----
# (the template went by lockfile only, pnpm first; init reads packageManager first, then bun before yarn before pnpm.
# With several lockfiles the local hooks and CI ran different package managers.)
# The "Detect package manager" step, taken out of the template and run as the workflow runs it: pm=<name> in $GITHUB_OUTPUT.
awk '/name: Detect package manager/{f=1; next} f && /^        run: \|/{r=1; next} r && /^      - /{exit} r {sub(/^          /, ""); print}' \
  "$NODE_CI" > "$WORK/ci-pm-step.sh"
ci_pm() { # ci_pm -> the package manager the template's step picks in the current directory
  : > "$WORK/ci-pm-out"; GITHUB_OUTPUT="$WORK/ci-pm-out" bash -e "$WORK/ci-pm-step.sh" >/dev/null 2>&1 || { echo "step-failed"; return 0; }
  sed -n 's/^pm=//p' "$WORK/ci-pm-out" | tail -1
}
# <fixture name>|<package.json>|<lockfiles>|<expected pm> — expected values from the rule in docs/features/ci-node-package-manager.md
PM_FIXTURES='repro-bun-field|{"name":"t","packageManager":"bun@1.2.0"}|pnpm-lock.yaml bun.lockb|bun
pnpm-field-over-bun|{"name":"t","packageManager":"pnpm@10.32.1"}|pnpm-lock.yaml bun.lockb|pnpm
npm-field-over-bun|{"name":"t","packageManager":"npm@10.9.0"}|bun.lockb|npm
yarn-field-no-lock|{"name":"t","packageManager":"yarn@4.5.0+sha512.abc"}||yarn
field-without-version|{"name":"t","packageManager":"pnpm"}|yarn.lock|pnpm
field-spaced|{ "name": "t", "packageManager" : "bun@1" }|package-lock.json|bun
unknown-field-lockfile-decides|{"name":"t","packageManager":"deno@2.0.0"}|pnpm-lock.yaml|pnpm
unknown-field-no-lock|{"name":"t","packageManager":"deno@2"}||npm
empty-field|{"name":"t","packageManager":""}|yarn.lock|yarn
uppercase-field-is-unknown|{"name":"t","packageManager":"PNPM@10"}|bun.lock|bun
no-field-bun-before-yarn-pnpm|{"name":"t"}|pnpm-lock.yaml yarn.lock bun.lockb|bun
no-field-yarn-before-pnpm|{"name":"t"}|pnpm-lock.yaml yarn.lock|yarn
no-field-bun-lock-text|{"name":"t"}|bun.lock|bun
no-field-npm-lock|{"name":"t"}|package-lock.json|npm
no-field-no-lock|{"name":"t"}||npm
field-in-a-script-only|{"name":"t","scripts":{"x":"echo packageManager"}}|pnpm-lock.yaml|pnpm'
pm_fixture() { # pm_fixture <name> <package.json> <lockfiles>
  rm -rf "$WORK/pm-$1"; mkdir -p "$WORK/pm-$1"; cd "$WORK/pm-$1"
  printf '%s\n' "$2" > package.json
  for L in $3; do : > "$L"; done
}
PM_BAD=""
OLDIFS="$IFS"; IFS='
'
for FX in $PM_FIXTURES; do
  IFS="$OLDIFS"
  FX_NAME="${FX%%|*}"; FX_REST="${FX#*|}"; FX_PKG="${FX_REST%%|*}"; FX_REST="${FX_REST#*|}"; FX_LOCKS="${FX_REST%%|*}"; FX_WANT="${FX_REST#*|}"
  pm_fixture "$FX_NAME" "$FX_PKG" "$FX_LOCKS"
  FX_GOT="$(ci_pm)"
  [ "$FX_GOT" = "$FX_WANT" ] || PM_BAD="$PM_BAD $FX_NAME:$FX_GOT(want $FX_WANT)"
done
IFS="$OLDIFS"
[ -z "$PM_BAD" ] && ok "node CI: packageManager first (npm/pnpm/yarn/bun), else bun > yarn > pnpm lockfile, else npm" \
  || fail "node CI: packageManager first (npm/pnpm/yarn/bun), else bun > yarn > pnpm lockfile, else npm (wrong:$PM_BAD)"
# ...and init picks the same on the same fixtures (one rule, two copies: the CI has only the repo, not install.sh).
# init reads packageManager since SLI-190 (#16, merged), so the comparison always runs; no skip.
INIT_SH="$KIT_DIR/install.sh"
  PAR_BAD=""
  OLDIFS="$IFS"; IFS='
'
  for FX in $PM_FIXTURES; do
    IFS="$OLDIFS"
    FX_NAME="${FX%%|*}"; FX_REST="${FX#*|}"; FX_PKG="${FX_REST%%|*}"; FX_REST="${FX_REST#*|}"; FX_LOCKS="${FX_REST%%|*}"
    pm_fixture "$FX_NAME" "$FX_PKG" "$FX_LOCKS"
    FX_CI="$(ci_pm)"
    git init -q . && git config user.email test@slickrails.local && git config user.name "slickrails Tests"
    # init says its choice as "Package manager: <pm>" or, with several lockfiles, "… — using <pm>."
    FX_INIT="$(sh "$INIT_SH" 2>&1 | sed -n 's/.*Package manager: \([a-z]*\).*/\1/p; s/.* using \([a-z]*\)\. .*/\1/p' | head -1)"
    [ -n "$FX_INIT" ] && [ "$FX_INIT" = "$FX_CI" ] || PAR_BAD="$PAR_BAD $FX_NAME:ci=$FX_CI,init=${FX_INIT:-unread}"
  done
  IFS="$OLDIFS"
  [ -z "$PAR_BAD" ] && ok "node CI: picks the same package manager as init on every fixture" \
    || fail "node CI: picks the same package manager as init on every fixture (differ:$PAR_BAD)"
# a package.json that cannot be read (missing) must not break the step: lockfiles decide
rm -rf "$WORK/pm-no-pkg"; mkdir -p "$WORK/pm-no-pkg"; cd "$WORK/pm-no-pkg"; : > yarn.lock
[ "$(ci_pm)" = "yarn" ] && ok "node CI: without package.json the step still picks by lockfile" \
  || fail "node CI: without package.json the step still picks by lockfile (got $(ci_pm))"

# ---- CI for several stacks: one ci.yml from the adapters' pieces (SLI-306) -----------------------------------------
# wf_wd <file> <step name>: the working-directory of that step (empty: none)
wf_wd() {
  awk -v n="$2" '!s && $0 ~ ("^ *- name: " n "$") { s = 1; d = index($0, "-"); next }
    s { m = match($0, /[^ ]/); if (m && m <= d) exit
        if ($0 ~ /^ *working-directory: /) { sub(/^ *working-directory: */, ""); gsub(/^'\''|'\''$/, ""); print; exit } }' "$1"
}
ms_yaml() { [ -z "$YAML_PARSE" ] || eval "$YAML_PARSE \"\$1\"" >/dev/null 2>&1; }
ms_pm() { # ms_pm <file> <step name> <dir>: the package manager the step picks, run in <dir> as the workflow runs it
  wf_step "$1" "$2" || { echo no-step; return 0; }
  : > "$WORK/ms-pm-out"; ( cd "$3" && GITHUB_OUTPUT="$WORK/ms-pm-out" wf_run ) >/dev/null 2>&1 || { echo step-failed; return 0; }
  sed -n 's/^pm=//p' "$WORK/ms-pm-out" | tail -1
}
# every adapter brings a CI piece: put together for a stack in app/ next to one in the root (Go), it is valid YAML,
# has no placeholder left, and every step of the piece that runs a command runs it in app/
MS_BAD=""
# the places outside run: steps where a stack in app/ must name app (cache paths, action inputs), written out by hand
MS_PATHS="go|cache-dependency-path: app/go.sum
python|            app/requirements*.txt
python|            app/pyproject.toml
jvm|hashFiles('app/pom.xml')
node|            app/.yarn/cache
node|hashFiles('app/package-lock.json', 'app/pnpm-lock.yaml', 'app/yarn.lock', 'app/bun.lock', 'app/bun.lockb')
php|hashFiles('app/composer.lock')
php|if: hashFiles('app/package-lock.json') != ''
rust|          workspaces: app
ruby|          working-directory: app"
MS_ORDER="$(sed -n 's/^STACK_ORDER="\(.*\)"/\1/p' "$KIT_DIR/stacks/lib.sh")"
for MS_S in $MS_ORDER; do
  MS_ROOT=go; [ "$MS_S" = go ] && MS_ROOT=rust
  ( STACKS_DIR="$KIT_DIR/stacks"; . "$STACKS_DIR/lib.sh"; stacks_ci "$MS_ROOT:. $MS_S:app" "$WORK/ms-$MS_S.yml" ) >/dev/null 2>&1 \
    || { MS_BAD="$MS_BAD $MS_S:no-piece"; continue; }
  ms_yaml "$WORK/ms-$MS_S.yml" || MS_BAD="$MS_BAD $MS_S:yaml"
  grep -q '__[A-Z_]*__' "$WORK/ms-$MS_S.yml" && MS_BAD="$MS_BAD $MS_S:placeholder"
  # the steps named "... ($MS_S in app/)" that run something: each in app/
  MS_WD="$(awk -v s="($MS_S in app/)" '/^      - /{ if (n && r && w != "app") print n; n = ""; r = 0; w = "" }
    /^      - name: / && index($0, s) { n = $0 } /^        run:/ { r = 1 } /^        working-directory: / { w = $2 }
    END { if (n && r && w != "app") print n }' "$WORK/ms-$MS_S.yml")"
  [ -z "$MS_WD" ] || MS_BAD="$MS_BAD $MS_S:not-in-app($MS_WD)"
  # the setup and cache steps (uses:) take the folder as an input or in a path: each such place says app
  printf '%s\n' "$MS_PATHS" | sed -n "s/^$MS_S|//p" > "$WORK/ms-want"
  while IFS= read -r MS_W; do grep -qF -- "$MS_W" "$WORK/ms-$MS_S.yml" || MS_BAD="$MS_BAD $MS_S:no($MS_W)"; done < "$WORK/ms-want"
done
[ -z "$MS_BAD" ] && ok "ci several stacks: every adapter brings a CI piece that sets its stack up in its folder" \
  || fail "ci several stacks: every adapter brings a CI piece that sets its stack up in its folder (wrong:$MS_BAD)"
# Swift needs a macOS runner: a ci.yml with Swift runs there, without it on Ubuntu
( STACKS_DIR="$KIT_DIR/stacks"; . "$STACKS_DIR/lib.sh"; stacks_ci "swift:. node:web" "$WORK/ms-swift-run.yml"; stacks_ci "go:. node:web" "$WORK/ms-go-run.yml" ) >/dev/null 2>&1
grep -q '^    runs-on: macos-' "$WORK/ms-swift-run.yml" && grep -q '^    runs-on: ubuntu-latest$' "$WORK/ms-go-run.yml" \
  && ok "ci several stacks: with Swift the job runs on macOS, otherwise on Ubuntu" || fail "ci several stacks: with Swift the job runs on macOS, otherwise on Ubuntu"
# Python in the root and a real Node frontend in web/ (pnpm): one CI sets up and installs both, each in its folder,
# and runs the checks from config.sh once
new_repo ms-py-web
printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests web
printf '{"name":"w","packageManager":"pnpm@10.32.1","scripts":{"test":"vitest run","typecheck":"tsc --noEmit"}}' > web/package.json
: > web/pnpm-lock.yaml
MS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"; MS_CI=.github/workflows/ci.yml
[ -f "$MS_CI" ] && ms_yaml "$MS_CI" && case "$MS_OUT" in *"CI:"*) false;; *) true;; esac \
  && grep -q 'uses: actions/setup-python@' "$MS_CI" && grep -q 'uses: actions/setup-node@' "$MS_CI" \
  && [ "$(wf_wd "$MS_CI" 'Install [(]python[)]')" = "." ] && [ "$(wf_wd "$MS_CI" 'Install [(]node in web/[)]')" = "web" ] \
  && [ "$(ms_pm "$MS_CI" 'Detect package manager [(]node in web/[)]' web)" = pnpm ] \
  && grep -q "hashFiles('web/package-lock.json', 'web/pnpm-lock.yaml'" "$MS_CI" \
  && [ "$(grep -c '\. \./\.slickrails/config\.sh' "$MS_CI")" = 1 ] \
  && ok "ci several stacks: Python in the root and Node in web/ get one ci.yml that installs both in their folder, checks once, no CI warning" \
  || fail "ci several stacks: Python in the root and Node in web/ get one ci.yml that installs both in their folder ($(printf '%s' "$MS_OUT" | grep 'CI:'); ci.yml: $(head -1 "$MS_CI" 2>/dev/null))"
# Laravel in laravel/ with real frontend tests (a package.json with a test script next to artisan): PHP and Node are
# both set up in laravel/; the frontend is installed and built once, by Node's piece, not again by PHP's asset build
ms_laravel() { mkdir -p "$1/tests"; : > "$1/artisan"; printf '{"require":{"laravel/framework":"^12.0"}}\n' > "$1/composer.json"; }
new_repo ms-laravel-front; ms_laravel laravel
printf '{"name":"l","scripts":{"test":"vitest run","build":"vite build"}}' > laravel/package.json; : > laravel/package-lock.json
MS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ -f "$MS_CI" ] && ms_yaml "$MS_CI" && case "$MS_OUT" in *"CI:"*) false;; *) true;; esac \
  && grep -q 'uses: shivammathur/setup-php@' "$MS_CI" && grep -q "hashFiles('laravel/composer.lock')" "$MS_CI" \
  && [ "$(wf_wd "$MS_CI" 'Install [(]php in laravel/[)]')" = laravel ] && [ "$(wf_wd "$MS_CI" 'Install [(]node in laravel/[)]')" = laravel ] \
  && [ "$(ms_pm "$MS_CI" 'Detect package manager [(]node in laravel/[)]' laravel)" = npm ] \
  && ! grep -q 'name: Build assets' "$MS_CI" && [ "$(grep -c '\. \./\.slickrails/config\.sh' "$MS_CI")" = 1 ] \
  && ok "ci several stacks: Laravel in laravel/ with frontend tests gets PHP and Node set up there, the frontend installed once" \
  || fail "ci several stacks: Laravel in laravel/ with frontend tests gets PHP and Node set up there ($(printf '%s' "$MS_OUT" | grep 'CI:'); $(grep -c 'npm ci' "$MS_CI" 2>/dev/null) npm ci)"
# ...and with the frontend in a folder of its own, PHP's piece still builds Laravel's own Vite assets
new_repo ms-laravel-sep; ms_laravel laravel; : > laravel/package-lock.json; mkdir frontend
printf '{"name":"f","scripts":{"test":"vitest run"}}' > frontend/package.json
MS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ -f "$MS_CI" ] && ms_yaml "$MS_CI" && [ "$(wf_wd "$MS_CI" 'Build assets [(]php in laravel/[)]')" = laravel ] \
  && [ "$(wf_wd "$MS_CI" 'Install [(]node in frontend/[)]')" = frontend ] \
  && ok "ci several stacks: Laravel in laravel/ and a frontend in frontend/: each set up in its folder, Laravel's assets built" \
  || fail "ci several stacks: Laravel in laravel/ and a frontend in frontend/: each set up in its folder ($(printf '%s' "$MS_OUT" | grep 'CI:'))"
# a stack whose adapter has no CI piece (a new adapter, here Go with its piece taken out of a copy of the kit): no
# half CI; the root's template stays as before, and init names the stack that has no piece
MS_KIT="$WORK/kit-no-go-piece"; rm -rf "$MS_KIT"; mkdir -p "$MS_KIT"
( cd "$KIT_DIR" && tar -cf - --exclude=.git --exclude=./examples --exclude=./demo --exclude=./assets . ) | tar -xf - -C "$MS_KIT"
rm "$MS_KIT/templates/workflows/ci-stacks/go.yml"
new_repo ms-no-piece; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests api; printf 'module t\n' > api/go.mod
MS_OUT="$(sh "$MS_KIT/install.sh" 2>&1)"
ci_for python "$MS_CI" \
  && case "$MS_OUT" in *"CI: the kit has no CI piece for go in api/"*"sets up python in the root only"*) true;; *) false;; esac \
  && ok "ci several stacks: a stack without a CI piece: the root's template as before, and init names the stack" \
  || fail "ci several stacks: a stack without a CI piece: the root's template as before, and init names the stack ($(printf '%s' "$MS_OUT" | grep 'CI:'))"
# the team's own ci.yml is never overwritten: it stays, the composed one is put next to it
new_repo ms-own-ci; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests web .github .github/workflows
printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json; printf 'name: our CI\n' > "$MS_CI"
MS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
[ "$(cat "$MS_CI")" = "name: our CI" ] && grep -q 'name: Install (node in web/)' "$MS_CI.slickrails-new" \
  && case "$MS_OUT" in *".github/workflows/ci.yml: origin unknown"*"kept"*) true;; *) false;; esac \
  && ok "ci several stacks: the team's own ci.yml stays; the composed one goes next to it as ci.yml.slickrails-new" \
  || fail "ci several stacks: the team's own ci.yml stays; the composed one goes next to it ($(printf '%s' "$MS_OUT" | grep 'ci.yml'))"
# a folder whose name has ': ' or ' #' would break the ci.yml (a YAML mapping, a comment that cuts a path): no
# composed ci.yml, the root's template as before, and init says which folder and why
for MS_ODD in 'web: app' 'web #2'; do
  new_repo ms-odd; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests "$MS_ODD"
  printf '{"name":"w","scripts":{"test":"vitest run"}}' > "$MS_ODD/package.json"
  MS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
  ci_for python "$MS_CI" \
    && case "$MS_OUT" in *"CI: the folder $MS_ODD/ has a ':' or '#' in its name"*"sets up python in the root only"*) true;; *) false;; esac \
    && ok "ci several stacks: a folder named '$MS_ODD': the root's template as before, and init names the folder" \
    || fail "ci several stacks: a folder named '$MS_ODD': the root's template as before ($(printf '%s' "$MS_OUT" | grep 'CI:'))"
done
# a folder that is gone (web/ deleted after init): init does not keep setting it up. The unedited composed ci.yml is
# the kit's (one family of CI templates, SLI-328), so the Python one replaces it, and init says CI no longer checks web/
# (review R-3); an edited one is not overwritten: the
# Python one goes next to it, and init says that the kept ci.yml still sets up web/, which fails in CI
new_repo ms-gone; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests web
printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1; rm -rf web
MS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
ci_for python "$MS_CI" && [ ! -e "$MS_CI.slickrails-new" ] && case "$MS_OUT" in *"which is gone"*) false;; *) true;; esac \
  && case "$MS_OUT" in *"ci.yml updated"*"~ .github/workflows/ci.yml no longer sets up web/ (the folder is gone)"*) true;; *) false;; esac \
  && ok "ci several stacks: a folder that is gone: the unedited composed ci.yml is replaced by the Python one, and init names the folder CI drops" \
  || fail "ci several stacks: a folder that is gone: the unedited composed ci.yml is replaced by the Python one ($(printf '%s' "$MS_OUT" | grep 'ci.yml'))"
new_repo ms-gone-edited; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests web
printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1; rm -rf web; printf '# our own line\n' >> "$MS_CI"
MS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
grep -q 'name: Install (node in web/)' "$MS_CI" && ci_for python "$MS_CI.slickrails-new" \
  && case "$MS_OUT" in *".github/workflows/ci.yml was changed by you"*) true;; *) false;; esac \
  && case "$MS_OUT" in *"CI: .github/workflows/ci.yml sets up web/, which is gone"*"CI turns red"*) true;; *) false;; esac \
  && case "$MS_OUT" in *"no longer sets up"*) false;; *) true;; esac \
  && ok "ci several stacks: a folder that is gone: an edited composed ci.yml is not overwritten, the Python template goes next to it, with a warning" \
  || fail "ci several stacks: a folder that is gone: an edited composed ci.yml is not overwritten, the Python template next to it ($(printf '%s' "$MS_OUT" | grep 'ci.yml'))"
# ...but a team's own ci.yml whose folder is there, written with double quotes, a comment, CRLF or an expression,
# gets no such warning
new_repo ms-own-wd; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests web .github .github/workflows
printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
printf 'name: our CI\r\njobs:\r\n  a:\r\n    steps:\r\n      - run: x\r\n        working-directory: "web"  # the frontend\r\n      - run: y\r\n        working-directory: web \r\n      - run: z\r\n        working-directory: ${{ matrix.dir }}\r\n' > "$MS_CI"
MS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$MS_OUT" in *"which is gone"*) false;; *) true;; esac \
  && ok "ci several stacks: a team's own ci.yml with quotes, a comment, CRLF or an expression in working-directory: no 'gone' warning" \
  || fail "ci several stacks: a team's own ci.yml with quotes, a comment, CRLF or an expression: no 'gone' warning ($(printf '%s' "$MS_OUT" | grep 'gone'))"
# ...nor one that works in a folder only the runner has (a second checkout into shared/, a build/ a step makes): the
# warning is for the ci.yml the kit put together, not the team's own (SLI-329; it was a false alarm)
new_repo ms-own-runner; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests web .github .github/workflows
printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
printf 'name: our CI\njobs:\n  a:\n    steps:\n      - uses: actions/checkout@v7\n        with:\n          path: shared\n      - run: x\n        working-directory: shared\n      - run: mkdir build\n      - run: y\n        working-directory: build\n' > "$MS_CI"
MS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$MS_OUT" in *"which is gone"*) false;; *) true;; esac \
  && ok "ci several stacks: a team's own ci.yml with folders only the runner has (shared/, build/): no 'gone' warning" \
  || fail "ci several stacks: a team's own ci.yml with folders only the runner has: no 'gone' warning ($(printf '%s' "$MS_OUT" | grep 'gone'))"
# ...nor one that has the kit's first line further down (the kit's head pasted in as a second job): only the first line
# marks the ci.yml init put together
new_repo ms-own-marker; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests web .github .github/workflows
printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
printf "name: our CI\njobs:\n  a:\n    steps:\n      - uses: actions/checkout@v7\n        with:\n          path: shared\n      - run: x\n        working-directory: shared\n# slickrails: CI for python, put together by slickrails init from the kit's pieces\n  b:\n    steps:\n      - run: y\n" > "$MS_CI"
MS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
case "$MS_OUT" in *"which is gone"*) false;; *) true;; esac \
  && ok "ci several stacks: a team's own ci.yml with the kit's first line further down: no 'gone' warning" \
  || fail "ci several stacks: a team's own ci.yml with the kit's first line further down: no 'gone' warning ($(printf '%s' "$MS_OUT" | grep 'gone'))"

# ---- CI for one stack: put together from the same pieces (SLI-329) (needs the section above) ----
# Each stack alone in the root, as init finds it, and what its ci.yml must have, written out by hand:
# <stack>|<files (a/ is a folder)>|<lines of the ci.yml, ; between them>
OS_CASES="python|pyproject.toml tests/|uses: actions/setup-python@v7;requirements*.txt;pyproject.toml;name: Install (python);run: ruff check .
swift|Package.swift|runs-on: macos-15;set CHECK_TEST in .slickrails/config.sh to xcodebuild
go|go.mod|uses: actions/setup-go@v7;cache-dependency-path: go.sum;run: go vet ./...
rust|Cargo.toml|uses: dtolnay/rust-toolchain@stable;components: clippy, rustfmt;uses: Swatinem/rust-cache@v2;run: cargo fmt --check;run: cargo clippy -- -D warnings
ruby|Gemfile spec/|uses: ruby/setup-ruby@v1;bundler-cache: true
jvm|pom.xml|uses: actions/setup-java@v6;cache: \${{ hashFiles('pom.xml') != '' && 'maven' || 'gradle' }}
php|composer.json artisan tests/|uses: shivammathur/setup-php@v2;composer install --no-interaction;hashFiles('composer.lock');name: Build assets (php)
node|package.json|uses: actions/setup-node@v7;name: Detect package manager (node);name: Install (node);name: Lint (node);name: Build (node)"
OS_BAD=""; OS_N=0
mkdir -p "$WORK/os-cfg/.slickrails"
while IFS= read -r OS_C; do
  OS_S="${OS_C%%|*}"; OS_R="${OS_C#*|}"; OS_FILES="${OS_R%%|*}"; OS_WANT="${OS_R#*|}"; OS_N=$((OS_N + 1))
  new_repo "os-$OS_S"
  for OS_F in $OS_FILES; do
    case "$OS_F" in */) mkdir "$OS_F";; package.json) printf '{"name":"t","scripts":{"test":"vitest run"}}' > package.json;; *) : > "$OS_F";; esac
  done
  sh "$KIT_DIR/install.sh" >/dev/null 2>&1 </dev/null; OS_CI=.github/workflows/ci.yml
  [ -f "$OS_CI" ] || { OS_BAD="$OS_BAD $OS_S:no-ci.yml"; continue; }
  [ "$(head -n 1 "$OS_CI")" = "# slickrails: CI for $OS_S, put together by slickrails init from the kit's pieces" ] || OS_BAD="$OS_BAD $OS_S:head"
  ms_yaml "$OS_CI" || OS_BAD="$OS_BAD $OS_S:yaml"
  grep -q '__[A-Z_]*__' "$OS_CI" && OS_BAD="$OS_BAD $OS_S:placeholder"
  [ "$OS_S" = swift ] || grep -qx '    runs-on: ubuntu-latest' "$OS_CI" || OS_BAD="$OS_BAD $OS_S:runs-on"
  # checkout and the setup check first, the checks from config.sh last and once
  OS_STEPS="$(grep '^      - ' "$OS_CI")"
  [ "$(printf '%s\n' "$OS_STEPS" | sed -n 1p)" = '      - uses: actions/checkout@v7' ] && [ "$(printf '%s\n' "$OS_STEPS" | sed -n 2p)" = '      - name: slickrails setup' ] \
    && [ "$(printf '%s\n' "$OS_STEPS" | tail -n 1)" = '      - name: Checks (.slickrails/config.sh — the same commands the local hooks run)' ] \
    && [ "$(grep -c '\. \./\.slickrails/config\.sh' "$OS_CI")" = 1 ] || OS_BAD="$OS_BAD $OS_S:steps"
  printf '%s\n' "$OS_WANT" | tr ';' '\n' | while IFS= read -r OS_W; do grep -qF -- "$OS_W" "$OS_CI" || echo "$OS_S:no($OS_W)"; done > "$WORK/os-miss"
  OS_BAD="$OS_BAD $(tr '\n' ' ' < "$WORK/os-miss")"
  # its origin in the manifest is the piece, not the old ci-<stack>.yml: an upgrade does not take the old one for it
  grep -q "^[0-9a-f]* \.github/workflows/ci\.yml templates/workflows/ci-stacks/$OS_S\.yml " .slickrails/manifest || OS_BAD="$OS_BAD $OS_S:manifest"
  # the checks step, run as the workflow runs it: green runs the tests and says a skipped typecheck; an empty test
  # command, a failing test and a failing typecheck are each red, and the tests do not run after a red typecheck
  wf_step "$OS_CI" 'Checks [(].*' || { OS_BAD="$OS_BAD $OS_S:no-checks"; continue; }
  os_rc() { printf 'CHECK_TYPECHECK="%s"\nCHECK_TEST="%s"\n' "$1" "$2" > "$WORK/os-cfg/.slickrails/config.sh"; OS_OUT="$(cd "$WORK/os-cfg" && wf_run 2>&1)"; }
  os_rc "" "echo ran-tests" && case "$OS_OUT" in *"skip: CHECK_TYPECHECK is empty"*"ran-tests"*) ;; *) false;; esac || OS_BAD="$OS_BAD $OS_S:green"
  os_rc "true" "" && OS_BAD="$OS_BAD $OS_S:empty-test"
  os_rc "true" "false" && OS_BAD="$OS_BAD $OS_S:red-test"
  os_rc "false" "echo ran-tests" && OS_BAD="$OS_BAD $OS_S:red-typecheck"
  case "$OS_OUT" in *ran-tests*) OS_BAD="$OS_BAD $OS_S:tests-after-red-typecheck";; esac
done <<EOF
$OS_CASES
EOF
OS_BAD="$(printf '%s' "$OS_BAD" | tr -s ' ' | sed 's/^ //; s/ $//')"
[ -z "$OS_BAD" ] && [ "$OS_N" = 8 ] && ok "ci one stack: each of the 8 stacks gets a ci.yml put together from its piece, which sets it up and runs the checks last, once" \
  || fail "ci one stack: each of the 8 stacks gets a ci.yml put together from its piece ($OS_N cases; wrong: $OS_BAD)"
# one checks block in the kit: no template of its own per stack any more
OS_CHK="$(grep -rlF 'CHECK_TEST in .slickrails/config.sh is empty' "$KIT_DIR/templates" | sed "s|^$KIT_DIR/||")"
[ "$OS_CHK" = templates/workflows/ci-stacks/checks.yml ] && ok "ci one stack: the checks step is in the kit once (ci-stacks/checks.yml)" \
  || fail "ci one stack: the checks step is in the kit once (in: $(printf '%s' "$OS_CHK" | tr '\n' ' '))"
# all CI templates are one family (SLI-328): a ci.yml that is still an earlier install's unchanged one-stack template
# (the manifest says ci-python.yml) is the kit's, so the ci.yml put together now replaces it, and init says so
os_old() { # os_old <repo>: Python in the root, ci.yml an earlier install's one-stack template, unchanged since then
  new_repo "$1"; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests .slickrails .github .github/workflows
  printf 'name: CI\n# the one-stack template of an earlier install\n' > "$MS_CI"
  printf '# slickrails 1.6.0 — what the installer placed\n%s .github/workflows/ci.yml templates/workflows/ci-python.yml 1.6.0\n' "$(git hash-object "$MS_CI")" > .slickrails/manifest
}
os_old os-old
OS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
ci_for python "$MS_CI" && [ ! -e "$MS_CI.slickrails-new" ] \
  && case "$OS_OUT" in *".github/workflows/ci.yml updated (it was unchanged since the last install)"*) true;; *) false;; esac \
  && grep -q "^[0-9a-f]* \.github/workflows/ci\.yml templates/workflows/ci-stacks/python\.yml " .slickrails/manifest \
  && ok "ci one stack: an earlier install's unchanged one-stack ci.yml is replaced by the one put together now, and init says so" \
  || fail "ci one stack: an earlier install's unchanged one-stack ci.yml is replaced ($(printf '%s' "$OS_OUT" | grep 'ci.yml'))"
# ...also when the repo got a second stack since: the ci.yml for both replaces it
os_old os-old-two; mkdir web; printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
OS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
grep -q 'name: Install (node in web/)' "$MS_CI" && grep -q 'name: Install (python)' "$MS_CI" && [ ! -e "$MS_CI.slickrails-new" ] \
  && case "$OS_OUT" in *".github/workflows/ci.yml updated"*) true;; *) false;; esac \
  && ok "ci one stack: an unchanged one-stack ci.yml in a repo with a second stack since is replaced by the ci.yml for both" \
  || fail "ci one stack: an unchanged one-stack ci.yml in a repo with a second stack since is replaced ($(printf '%s' "$OS_OUT" | grep 'ci.yml'))"
# ...but one changed line makes it the team's: it stays, the new one goes next to it, and init says it was edited
os_old os-old-edited; printf '# our own line\n' >> "$MS_CI"
OS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
grep -qx '# our own line' "$MS_CI" && ci_for python "$MS_CI.slickrails-new" \
  && case "$OS_OUT" in *".github/workflows/ci.yml was changed by you since the last install"*"ci.yml.slickrails-new"*) true;; *) false;; esac \
  && ok "ci one stack: an earlier install's one-stack ci.yml with one changed line stays; the new one goes next to it, called edited" \
  || fail "ci one stack: an earlier install's one-stack ci.yml with one changed line stays ($(printf '%s' "$OS_OUT" | grep 'ci.yml'))"
# several stacks as before: a composed ci.yml unchanged since the last install is updated, the team's own stays (above)
new_repo os-ms-update; printf '[project]\nname = "t"\n' > pyproject.toml; mkdir tests web
printf '{"name":"w","scripts":{"test":"vitest run"}}' > web/package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1; cp "$MS_CI" "$WORK/os-ms-ci"
printf '# an older kit version\n' >> "$MS_CI"
awk -v h="$(git hash-object "$MS_CI")" '$2 == ".github/workflows/ci.yml" { $1 = h } { print }' .slickrails/manifest > "$WORK/os-man" && cat "$WORK/os-man" > .slickrails/manifest
OS_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
cmp -s "$MS_CI" "$WORK/os-ms-ci" && [ ! -e "$MS_CI.slickrails-new" ] \
  && case "$OS_OUT" in *".github/workflows/ci.yml updated (it was unchanged since the last install)"*) true;; *) false;; esac \
  && ok "ci several stacks: a composed ci.yml unchanged since the last install is updated as before" \
  || fail "ci several stacks: a composed ci.yml unchanged since the last install is updated as before ($(printf '%s' "$OS_OUT" | grep 'ci.yml'))"

# ---- AI review in CI: a Claude subscription token works as well as an API key ------------------------------------
# (claude-code-action accepts claude_code_oauth_token from `claude setup-token`; the security-review action has no such input)
F=templates/workflows/claude-review.yml   # the template only: the kit repo itself reviews locally (no workflow copy)
grep -Eq 'claude_code_oauth_token:[[:space:]]*\$\{\{[[:space:]]*secrets\.CLAUDE_CODE_OAUTH_TOKEN' "$KIT_DIR/$F" \
  && grep -Eq 'anthropic_api_key:[[:space:]]*\$\{\{[[:space:]]*secrets\.ANTHROPIC_API_KEY' "$KIT_DIR/$F" \
  && ok "$F: accepts ANTHROPIC_API_KEY or CLAUDE_CODE_OAUTH_TOKEN" || fail "$F: accepts ANTHROPIC_API_KEY or CLAUDE_CODE_OAUTH_TOKEN"
grep -q 'claude_code_oauth_token' "$KIT_DIR/actions/claude-review/action.yml" \
  && grep -A3 '^  anthropic_api_key:' "$KIT_DIR/actions/claude-review/action.yml" | grep -q 'required: false' \
  && ok "composite action: API key optional, OAuth token input present" || fail "composite action: API key optional, OAuth token input present"
grep -q 'CLAUDE_CODE_OAUTH_TOKEN' "$KIT_DIR/install.sh" && ok "installer next steps name the subscription token" || fail "installer next steps name the subscription token"
# without the Claude GitHub App the action fails ("Claude Code is not installed on this repository"), secret or not —
# seen on this repo's own first PR. Everyone who sets up the review has to be told.
for F in install.sh templates/workflows/claude-review.yml README.md README.de.md; do
  grep -q 'github.com/apps/claude\|/install-github-app' "$KIT_DIR/$F" \
    && ok "$F: names the Claude GitHub App the review needs" || fail "$F: names the Claude GitHub App the review needs"
done

# ---- README: English and German have the same chapters (SLI-186) ------------------------------------------------
# README.md and README.de.md say the same thing: the same chapters in the same order (each heading paired with its
# translation) and the same links. A chapter added to one file only, or moved, breaks here.
RD_PAIRS='## The problem|## Das Problem
## Quickstart|## Schnellstart
## After init|## Nach init
## What you get|## Was du bekommst
### What lands in the repo|### Was im Repo landet
### Claude Code and Codex CLI, equally strong|### Claude Code und Codex CLI, gleich stark
### Optional: a local gate before origin|### Optional: lokales Gate vor origin
## The part nothing else does: context that survives|## Was sonst keiner macht: Kontext, der bleibt
## See it while you work|## Beim Arbeiten sehen
## Reviews that adapt|## Reviews, die sich anpassen
## Upgrade|## Upgrade
## Existing repos|## Bestehende Repos
## slickrails + slickfab|## slickrails + slickfab
## Measured, not claimed|## Gemessen, nicht behauptet
## Honest limits|## Ehrliche Grenzen
## How it compares|## Im Vergleich
## Design principles|## Prinzipien
## Requirements|## Voraussetzungen
## Contributing|## Mitmachen
## License|## Lizenz'
rd_heads() { grep -E '^##+ ' "$KIT_DIR/$1"; }
# link targets, without anchors and without the links between the two languages (README.*, SLICKRAILS.*)
rd_links() { grep -o '](\([^)]*\))' "$KIT_DIR/$1" | sed 's/^](//; s/)$//' | grep -v '^#' \
  | grep -Ev '^(README|SLICKRAILS)(\.de)?\.md$' | sort -u; }
for RD_COL in 1 2; do
  RD_F=README.md; [ "$RD_COL" = 2 ] && RD_F=README.de.md
  RD_WANT="$(printf '%s\n' "$RD_PAIRS" | cut -d'|' -f"$RD_COL")"; RD_GOT="$(rd_heads "$RD_F")"
  [ "$RD_GOT" = "$RD_WANT" ] && ok "$RD_F: the agreed chapters, in the agreed order" \
    || fail "$RD_F: the agreed chapters, in the agreed order (diff: $(printf '%s\n' "$RD_WANT" > "$WORK/rd-want"; printf '%s\n' "$RD_GOT" | diff "$WORK/rd-want" - | grep '^[<>]' | head -4 | tr '\n' ' '))"
done
[ "$(rd_links README.md)" = "$(rd_links README.de.md)" ] && ok "README.md and README.de.md link the same targets" \
  || fail "README.md and README.de.md link the same targets (only in one: $(rd_links README.md > "$WORK/rd-en"; rd_links README.de.md | diff "$WORK/rd-en" - | grep '^[<>]' | head -4 | tr '\n' ' '))"
# what the new chapters must name, in both languages: the update path, the pre-1.6.0 note, slickfab and its config
for RD_F in README.md README.de.md; do
  RD_MISS=""
  for RD_W in 'slickrails upgrade' '.slickrails-new' '1.6.0' 'slickrails protect' 'gitleaks' 'core.hooksPath' \
              'https://github.com/l0kl97/slickfab' '.slickrails/config.sh' 'REQUIRED_CHECKS' 'lefthook'; do
    grep -qF -- "$RD_W" "$KIT_DIR/$RD_F" || RD_MISS="$RD_MISS '$RD_W'"
  done
  [ -z "$RD_MISS" ] && ok "$RD_F: upgrade, existing repos and slickfab are named" \
    || fail "$RD_F: upgrade, existing repos and slickfab are named (missing:$RD_MISS)"
done

# ---- the pre-push hook must not hand git's hook environment (GIT_DIR) to the project's checks ----------------------
# (it did: a test suite run from pre-push in a linked worktree wrote into the real repository — core.bare=true,
# a test identity, test branches, and test pushes to the real remote)
new_repo leak-repo
printf '{"name":"t","scripts":{"test":"node -e \\"console.log(1)\\""}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
printf '\nCHECK_TEST="cd %s && rm -rf inner && git init -q inner && cd inner && git config user.name leak-probe && git config core.bare true"\n' "$WORK" >> .slickrails/config.sh
git add -A && git commit -qm "kit

Why: fixture.
What: installs the kit." --no-verify
git init -q --bare "$WORK/leak-remote.git"; git remote add origin "$WORK/leak-remote.git"
git worktree add -q -b leak-wt "$WORK/leak-wt" >/dev/null 2>&1
( cd "$WORK/leak-wt" && git push -q origin leak-wt >/dev/null 2>&1 )
LEAK_NAME="$(git config --local user.name 2>/dev/null || true)"; LEAK_BARE="$(git config --local core.bare)"
if [ "$LEAK_NAME" != "leak-probe" ] && [ "$LEAK_BARE" = "false" ] && [ -d "$WORK/inner/.git" ]; then
  ok "pre-push: checks run without git's hook environment (a check's own git repo stays its own)"
else fail "pre-push: checks run without git's hook environment (user.name=$LEAK_NAME, core.bare=$LEAK_BARE)"; fi

# ---- examples/: what scripts/build-examples.sh makes from the current kit, so they cannot fall behind silently ------
# examples_match <committed-dir> <built-dir>: the same files with the same content; the date in STATUS.md is the day
# of the build and is compared as DATE. Prints the first differences.
# Line ends do not count: a Windows checkout (core.autocrlf) has CRLF where the build writes LF. Apple, GNU and
# Git-for-Windows diff know --strip-trailing-cr; a diff without it compares as is.
EX_DIFF_CR=""; diff --strip-trailing-cr /dev/null /dev/null >/dev/null 2>&1 && EX_DIFF_CR="--strip-trailing-cr"
examples_match() {
  diff -r $EX_DIFF_CR -x STATUS.md -x node_modules -x __pycache__ -x .pytest_cache "$1" "$2" > "$WORK/ex-diff" 2>&1 || { head -3 "$WORK/ex-diff"; return 1; }
  for EXS in "$1"/*/.slickrails/STATUS.md; do
    EXB="$2/${EXS#"$1"/}"
    [ -f "$EXB" ] && [ "$(tr -d '\r' < "$EXS" | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2}/DATE/g')" = "$(tr -d '\r' < "$EXB" | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2}/DATE/g')" ] \
      || { echo "STATUS.md differs: ${EXS#"$1"/}"; return 1; }
  done
}
EX_BUILT="$WORK/examples-built"
if sh "$KIT_DIR/scripts/build-examples.sh" "$EX_BUILT" > "$WORK/ex-build.log" 2>&1; then
  EX_SRC="$WORK/examples-committed"; rm -rf "$EX_SRC"; mkdir -p "$EX_SRC"
  for EXD in "$KIT_DIR"/examples/*/; do cp -R "$EXD" "$EX_SRC/$(basename "$EXD")"; done
  EX_WHY="$(examples_match "$EX_SRC" "$EX_BUILT")" && [ -d "$EX_SRC/node-pnpm" ] && [ -d "$EX_SRC/python" ] && [ -d "$EX_SRC/php-laravel" ] \
    && ok "examples: node-pnpm, python and php-laravel are what build-examples.sh makes from this kit (rebuild: sh scripts/build-examples.sh)" \
    || fail "examples: node-pnpm, python and php-laravel are what build-examples.sh makes from this kit — rebuild: sh scripts/build-examples.sh ($(printf '%s' "$EX_WHY" | tr '\n' ' '))"
  # the check sees a kit file edited inside an example, and one the build no longer makes
  printf '# edited\n' >> "$EX_SRC/python/.githooks/pre-push"
  examples_match "$EX_SRC" "$EX_BUILT" >/dev/null && fail "examples: an edited kit file in an example is caught" || ok "examples: an edited kit file in an example is caught"
  # Windows checks the committed examples out with CRLF (core.autocrlf), the build writes some files with LF:
  # line ends are not a difference
  rm -rf "$EX_SRC"; cp -R "$EX_BUILT" "$EX_SRC"
  for EXF in node-pnpm/.gitignore node-pnpm/.slickrails/STATUS.md; do
    [ -f "$EX_SRC/$EXF" ] && sed 's/$/\r/' "$EX_SRC/$EXF" > "$WORK/ex-crlf" && cp "$WORK/ex-crlf" "$EX_SRC/$EXF"
  done
  EX_WHY="$(examples_match "$EX_SRC" "$EX_BUILT")" && ok "examples: CRLF line ends (a Windows checkout) are no difference" \
    || fail "examples: CRLF line ends (a Windows checkout) are no difference ($(printf '%s' "$EX_WHY" | tr '\n' ' '))"
  rm -rf "$EX_SRC"; cp -R "$EX_BUILT" "$EX_SRC"; : > "$EX_SRC/node-pnpm/.slickrails/old-kit-file.sh"
  examples_match "$EX_SRC" "$EX_BUILT" >/dev/null && fail "examples: a file the kit no longer installs is caught" || ok "examples: a file the kit no longer installs is caught"
  # the manifest names the kit version the example was built with
  EX_VER_BAD=""
  for EXM in "$KIT_DIR"/examples/*/.slickrails/manifest; do
    head -1 "$EXM" | grep -qF "# slickrails $(cat "$KIT_DIR/VERSION") " || EX_VER_BAD="$EX_VER_BAD $EXM"
  done
  [ -z "$EX_VER_BAD" ] && ok "examples: the manifests name the current kit version" || fail "examples: the manifests name the current kit version (${EX_VER_BAD#"$KIT_DIR"/})"
else
  fail "examples: build-examples.sh runs ($(tail -2 "$WORK/ex-build.log" | tr '\n' ' '))"
fi

# each example shows a filled-in feature dossier: every section of the template, no placeholder left, a history entry
DOS_BAD=""
for EXD in node-pnpm python php-laravel; do
  DOS=""; for F in "$KIT_DIR/examples/$EXD/docs/features/"*.md; do case "$F" in */README.md|*/_TEMPLATE.md) ;; *) [ -f "$F" ] && DOS="$F";; esac; done
  [ -n "$DOS" ] || { DOS_BAD="$DOS_BAD $EXD:none"; continue; }
  for H in "## The ask (plain language)" "## Decisions" "## Where it lives" "## How to test it" "## Limits & open items" "## History"; do
    grep -qxF "$H" "$DOS" || DOS_BAD="$DOS_BAD $EXD:'$H'"
  done
  grep -qE 'YYYY-MM-DD|<Feature name>|<name>|<!--|^- *$|^1\. *$' "$DOS" && DOS_BAD="$DOS_BAD $EXD:placeholder"
  awk '/^## History/ { h = 1; next } /^## / { h = 0 } h && /^- [0-9]{4}-[0-9]{2}-[0-9]{2}: / { n++ } END { exit !(n >= 2) }' "$DOS" \
    || DOS_BAD="$DOS_BAD $EXD:history"
done
[ -z "$DOS_BAD" ] && ok "examples: each has a filled-in feature dossier (all sections, no placeholders, a history entry after creation)" \
  || fail "examples: each has a filled-in feature dossier (all sections, no placeholders, a history entry after creation):$DOS_BAD"

# the PHP example shows the folder case: its checks run in laravel/, CI and the audit are set up for PHP only
EXL="$KIT_DIR/examples/php-laravel"
grep -qxF 'CHECK_TEST="(cd laravel && sh ../.slickrails/php-check.sh vendor/bin/phpunit)"' "$EXL/.slickrails/config.sh" 2>/dev/null \
  && grep -qxF 'CHECK_LINT_STAGED="sh .slickrails/php-check.sh staged laravel"' "$EXL/.slickrails/config.sh" \
  && ci_for "php in laravel/" "$EXL/.github/workflows/ci.yml" && [ -f "$EXL/.github/workflows/security-php.yml" ] \
  && grep -q 'directory: "/laravel"' "$EXL/.github/dependabot.yml" && grep -q '<!-- slickrails:php -->' "$EXL/.slickrails/rules.md" \
  && ok "examples: php-laravel has its checks in laravel/, PHP's CI there, security-php.yml, Dependabot for /laravel and the PHP rules" \
  || fail "examples: php-laravel has its checks in laravel/, PHP's CI there, security-php.yml, Dependabot for /laravel and the PHP rules"

# examples/README.md, played through on a copy: git init, the hooks on, a secret commit is blocked, a red push is blocked
grep -q 'git config core.hooksPath .githooks' "$KIT_DIR/examples/README.md" 2>/dev/null && grep -q 'AKIA%s' "$KIT_DIR/examples/README.md" \
  && grep -q 'git push' "$KIT_DIR/examples/README.md" \
  && ok "examples/README.md: walks through copy, git init, a secret commit and a red push" \
  || fail "examples/README.md: walks through copy, git init, a secret commit and a red push"
if python3 -m pytest --version >/dev/null 2>&1; then
  EXP="$WORK/try-example"; rm -rf "$EXP" "$WORK/try-remote.git"; cp -R "$KIT_DIR/examples/python" "$EXP"; cd "$EXP"
  git init -q; git config user.email test@slickrails.local; git config user.name "slickrails Tests"; git config core.hooksPath .githooks
  git add -A && git commit -q -m "Start from the slickrails example" -m "Why: try the guardrails on a small project" -m "What: the example as it ships" >/dev/null 2>&1 \
    && ok "examples: the first commit of a fresh copy goes through" || fail "examples: the first commit of a fresh copy goes through"
  printf 'AWS_KEY = "AKIA%s"\n' ABCDEFGHIJKLMNOP > src/settings.py; git add src/settings.py
  git commit -q -m "Add settings" >/dev/null 2>&1 && fail "examples: a commit with a secret is blocked" || ok "examples: a commit with a secret is blocked"
  git rm -q --cached src/settings.py; rm -f src/settings.py
  sed 's/    return total$/    return total + 1/' src/duration/__init__.py > "$WORK/dur.py" && cat "$WORK/dur.py" > src/duration/__init__.py
  git commit -q -am "Count one minute more" >/dev/null 2>&1; git init -q --bare "$WORK/try-remote.git"
  EXP_OUT="$(git push "$WORK/try-remote.git" HEAD:main 2>&1)"; EXP_RC=$?
  [ "$EXP_RC" -ne 0 ] && case "$EXP_OUT" in *"Tests is red"*) true;; *) false;; esac \
    && ok "examples: a push with a red test is blocked" || fail "examples: a push with a red test is blocked (exit $EXP_RC; $(printf '%s' "$EXP_OUT" | tail -2 | tr '\n' ' '))"
  sed 's/    return total + 1$/    return total/' src/duration/__init__.py > "$WORK/dur.py" && cat "$WORK/dur.py" > src/duration/__init__.py
  git commit -q -am "Count minutes exactly again" >/dev/null 2>&1
  git push -q "$WORK/try-remote.git" HEAD:main >/dev/null 2>&1 && ok "examples: after the fix the push goes out" || fail "examples: after the fix the push goes out"
  cd "$KIT_DIR"
else
  printf 'SKIP  examples: README walk-through (pytest is not installed)\n'
fi

# ---- build-examples.sh: when it stops, nothing under examples/ is half rewritten ---------------------------------
# A small kit copy: the real script, two examples, an install.sh stand-in that writes one file or fails for one name.
BX="$WORK/bx-kit"; rm -rf "$BX"; mkdir -p "$BX/scripts" "$BX/examples/a" "$BX/examples/b"
cp "$KIT_DIR/scripts/build-examples.sh" "$BX/scripts/"; printf '9.9.9\n' > "$BX/VERSION"
printf 'a\n' > "$BX/examples/a/own.txt"; printf 'b\n' > "$BX/examples/b/own.txt"
printf '#!/bin/sh\ncase "$1" in */%s) echo "install broke" >&2; exit 1;; esac\n: > "$1/installed.txt"\n' b > "$BX/install.sh"
bx_unchanged() { # the examples are exactly their own files, as before the run
  [ "$(cd "$BX/examples" && find . -type f | sort | tr '\n' ' ')" = "./a/own.txt ./b/own.txt " ]
}
BX_OUT="$(sh "$BX/scripts/build-examples.sh" 2>&1)"; BX_RC=$?
[ "$BX_RC" -ne 0 ] && printf '%s\n' "$BX_OUT" | grep -q 'install.sh failed for b' && bx_unchanged \
  && ok "build-examples: a failed install.sh (second example) stops with exit 1, a message, and leaves every example as it was" \
  || fail "build-examples: a failed install.sh (second example) stops with exit 1, a message, and leaves every example as it was (exit $BX_RC; $(printf '%s' "$BX_OUT" | tail -2 | tr '\n' ' '); $(cd "$BX/examples" && find . -type f | tr '\n' ' '))"
# the target is a file, or lies below one: a clear message, nothing written, the examples untouched
: > "$WORK/bx-file"
for BX_T in "$WORK/bx-file" "$WORK/bx-file/sub"; do
  BX_OUT="$(sh "$BX/scripts/build-examples.sh" "$BX_T" 2>&1)"; BX_RC=$?
  [ "$BX_RC" -ne 0 ] && printf '%s\n' "$BX_OUT" | grep -q "build-examples: .*not a directory.*$BX_T\|build-examples: cannot create .*$BX_T" \
    && [ -f "$WORK/bx-file" ] && [ ! -s "$WORK/bx-file" ] && bx_unchanged \
    && ok "build-examples: an invalid target (${BX_T#"$WORK"/}) stops with exit 1 and a message naming it" \
    || fail "build-examples: an invalid target (${BX_T#"$WORK"/}) stops with exit 1 and a message naming it (exit $BX_RC; $(printf '%s' "$BX_OUT" | tail -2 | tr '\n' ' '))"
done
# below a file, mkdir's reason is part of the message (not only the target)
BX_OUT="$(sh "$BX/scripts/build-examples.sh" "$WORK/bx-file/sub" 2>&1)"
printf '%s\n' "$BX_OUT" | grep -q "build-examples: cannot create .*bx-file/sub.*[Nn]ot a directory" \
  && ok "build-examples: a target that cannot be created names mkdir's reason" \
  || fail "build-examples: a target that cannot be created names mkdir's reason ($(printf '%s' "$BX_OUT" | tail -1))"
# a target that does not exist yet is created (that is how the examples test above builds its copy)
rm -rf "$WORK/bx-new"; printf '#!/bin/sh\n: > "$1/installed.txt"\n' > "$BX/install.sh"
sh "$BX/scripts/build-examples.sh" "$WORK/bx-new/out" >/dev/null 2>&1 && [ -f "$WORK/bx-new/out/a/installed.txt" ] && [ -f "$WORK/bx-new/out/b/own.txt" ] && bx_unchanged \
  && ok "build-examples: a target that does not exist yet is created and filled, examples/ stays as it was" \
  || fail "build-examples: a target that does not exist yet is created and filled, examples/ stays as it was"
# no examples to build: exit 1, the target is not touched
rm -rf "$BX/examples/a" "$BX/examples/b"; rm -rf "$WORK/bx-none"
BX_OUT="$(sh "$BX/scripts/build-examples.sh" "$WORK/bx-none" 2>&1)"; BX_RC=$?
[ "$BX_RC" -ne 0 ] && printf '%s\n' "$BX_OUT" | grep -q 'no examples in' && [ -z "$(ls -A "$WORK/bx-none" 2>/dev/null)" ] \
  && ok "build-examples: without examples it stops with exit 1 and writes nothing" \
  || fail "build-examples: without examples it stops with exit 1 and writes nothing (exit $BX_RC)"
# ---- Stop gate in repos with agent worktrees and docs-only sessions ------------------------------------------------
# (in a repo whose .claude/worktrees/ was not ignored, the tree always counted as changed and the "last green" cache
# hardly ever hit; and every Markdown edit ran the full suite including build and smoke)
new_repo wt-ignore-repo
printf '{"name":"t","scripts":{"test":"node -e \\"console.log(1)\\""}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1; sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(grep -cxF '.claude/worktrees/' .gitignore)" = "1" ] \
  && ok "installer: .gitignore ignores .claude/worktrees/, once (also after a second run)" \
  || fail "installer: .gitignore ignores .claude/worktrees/, once ($(grep -c 'worktrees' .gitignore) lines)"
new_repo wt-ignore-own-repo
printf '{"name":"t"}' > package.json; printf '/.claude/worktrees\n' > .gitignore
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(grep -c 'claude/worktrees' .gitignore)" = "1" ] \
  && ok "installer: an existing .claude/worktrees rule in another spelling is not added again" \
  || fail "installer: an existing .claude/worktrees rule in another spelling is not added again ($(grep -c 'claude/worktrees' .gitignore) lines)"

# the state key: an older install without the .gitignore rule, an agent worktree inside the repo
new_repo wt-key-repo
git init -q --bare "$WORK/wt-key-remote.git"; git remote add origin "$WORK/wt-key-remote.git"
mkdir .slickrails; cp "$KIT_DIR/templates/session-check.sh" .slickrails/
printf 'CHECK_SESSION="echo x >> \\"%s/wt-runs\\""\n' "$WORK" > .slickrails/config.sh
printf 'build/\n' > .gitignore; printf 'a\n' > a.txt
git add -A && git commit -qm base && git push -q -u origin HEAD
git worktree add -q -b wt-other .claude/worktrees/other >/dev/null 2>&1
wt_runs() { if [ -f "$WORK/wt-runs" ]; then wc -l < "$WORK/wt-runs" | tr -d ' '; else echo 0; fi; }
rm -f "$WORK/wt-runs"; SC >/dev/null 2>&1
[ "$(wt_runs)" = "0" ] && ok "session-check: a clean tree next to an agent worktree inside the repo runs no checks" \
  || fail "session-check: a clean tree next to an agent worktree inside the repo runs no checks (runs: $(wt_runs))"
printf 'b\n' > a.txt; SC >/dev/null 2>&1
printf 'edit in the other worktree\n' > .claude/worktrees/other/a.txt
printf 'new\n' > .claude/worktrees/other/new.txt
( cd .claude/worktrees/other && git add -A && git commit -qm "other work" )
SC >/dev/null 2>&1
[ "$(wt_runs)" = "1" ] && ok "session-check: a change in another worktree keeps the green cache valid" \
  || fail "session-check: a change in another worktree keeps the green cache valid (runs: $(wt_runs))"
mkdir -p build; printf 'out\n' > build/out.js; SC >/dev/null 2>&1
[ "$(wt_runs)" = "1" ] && ok "session-check: a change to an ignored file keeps the green cache valid" \
  || fail "session-check: a change to an ignored file keeps the green cache valid (runs: $(wt_runs))"
printf 'c\n' > a.txt; SC >/dev/null 2>&1
[ "$(wt_runs)" = "2" ] && ok "session-check: a change in this worktree is still checked again" \
  || fail "session-check: a change in this worktree is still checked again (runs: $(wt_runs))"
# a stale worktree entry (its folder deleted, not pruned) is no other worktree: code put in that folder is this session's
git worktree add -q -b wt-stale pkg >/dev/null 2>&1; rm -rf pkg; mkdir pkg; printf 'code\n' > pkg/app.js; SC >/dev/null 2>&1
[ "$(wt_runs)" = "3" ] && ok "session-check: code in the folder of a stale worktree entry is still checked" \
  || fail "session-check: code in the folder of a stale worktree entry is still checked (runs: $(wt_runs))"

# docs-only sessions: CHECK_SESSION_DOCS_ONLY="1" runs only the typecheck when every change is documentation; off by
# default (some repos build their Markdown, e.g. a blog)
grep -qx 'CHECK_SESSION_DOCS_ONLY="0"' "$WORK/wt-ignore-repo/.slickrails/config.sh" \
  && ok "installer: config.sh has CHECK_SESSION_DOCS_ONLY, off" || fail "installer: config.sh has CHECK_SESSION_DOCS_ONLY, off"
new_repo docs-only-repo
git init -q --bare "$WORK/docs-only-remote.git"; git remote add origin "$WORK/docs-only-remote.git"
mkdir .slickrails; cp "$KIT_DIR/templates/session-check.sh" .slickrails/
printf 'exit 0\n' > tc.sh; printf 'exit 1\n' > t.sh; printf '# readme\n' > README.md; printf 'x\n' > app.js
docs_cfg() { # <docs-only switch or "">
  printf 'CHECK_TYPECHECK="echo tc >> \\"%s/tc-runs\\"; sh ./tc.sh"\nCHECK_TEST="sh ./t.sh"\n' "$WORK" > .slickrails/config.sh
  [ -n "$1" ] && printf 'CHECK_SESSION_DOCS_ONLY="%s"\n' "$1" >> .slickrails/config.sh
  git add .slickrails/config.sh && git commit -qm "config $1" && git push -q -u origin HEAD
}
git add -A && git commit -qm base
docs_cfg ""
printf 'more text\n' >> README.md
SC >/dev/null 2>&1; [ $? -eq 2 ] && ok "session-check: without the switch a docs-only change still runs the tests" \
  || fail "session-check: without the switch a docs-only change still runs the tests"
git checkout -q -- README.md; docs_cfg 0
printf 'more text\n' >> README.md
SC >/dev/null 2>&1; [ $? -eq 2 ] && ok "session-check: CHECK_SESSION_DOCS_ONLY=0 runs the tests for a docs-only change" \
  || fail "session-check: CHECK_SESSION_DOCS_ONLY=0 runs the tests for a docs-only change"
git checkout -q -- README.md; docs_cfg 1
rm -f "$WORK/tc-runs"
printf 'more text\n' >> README.md; mkdir -p docs; printf 'new page\n' > docs/guide.rst
SC >/dev/null 2>&1; SC_RC=$?
[ "$SC_RC" -eq 0 ] && [ -f "$WORK/tc-runs" ] && ok "session-check: with the switch a docs-only change runs the typecheck, not the tests" \
  || fail "session-check: with the switch a docs-only change runs the typecheck, not the tests (exit $SC_RC, typecheck ran: $([ -f "$WORK/tc-runs" ] && echo yes || echo no))"
printf 'exit 1\n' > tc.sh; git add tc.sh && git commit -qm "red typecheck" && git push -q
SC >/dev/null 2>&1; [ $? -eq 2 ] && ok "session-check: a red typecheck still blocks a docs-only change" \
  || fail "session-check: a red typecheck still blocks a docs-only change"
printf 'exit 0\n' > tc.sh; git add tc.sh && git commit -qm "green typecheck" && git push -q
printf 'y\n' >> app.js
SC >/dev/null 2>&1; [ $? -eq 2 ] && ok "session-check: with the switch a change to code next to docs runs the tests" \
  || fail "session-check: with the switch a change to code next to docs runs the tests"
git checkout -q -- app.js
printf 'requests\n' > requirements.txt
SC >/dev/null 2>&1; [ $? -eq 2 ] && ok "session-check: with the switch a .txt dependency list is not documentation" \
  || fail "session-check: with the switch a .txt dependency list is not documentation"
rm -f requirements.txt; git add -A && git commit -qm "docs commit"
SC >/dev/null 2>&1; [ $? -eq 0 ] && ok "session-check: with the switch committed docs-only work runs the typecheck only" \
  || fail "session-check: with the switch committed docs-only work runs the typecheck only"
printf 'y\n' >> app.js; git commit -qam "code commit"; printf 'more\n' >> README.md
SC >/dev/null 2>&1; [ $? -eq 2 ] && ok "session-check: with the switch a committed code change next to a docs edit runs the tests" \
  || fail "session-check: with the switch a committed code change next to a docs edit runs the tests"
# a rename lists only its new path by default: code renamed to .md must not pass as documentation
git checkout -q -- README.md; git push -q; git mv app.js app.md
SC >/dev/null 2>&1; [ $? -eq 2 ] && ok "session-check: with the switch code renamed to a .md name still runs the tests" \
  || fail "session-check: with the switch code renamed to a .md name still runs the tests"
git commit -qm "rename"
SC >/dev/null 2>&1; [ $? -eq 2 ] && ok "session-check: with the switch a committed rename of code to .md still runs the tests" \
  || fail "session-check: with the switch a committed rename of code to .md still runs the tests"
# .mdx is compiled JSX (Astro, Storybook), not plain documentation
git push -q; mkdir -p docs; printf 'export const x = 1\n' > docs/page.mdx
SC >/dev/null 2>&1; [ $? -eq 2 ] && ok "session-check: with the switch an .mdx page is code and runs the tests" \
  || fail "session-check: with the switch an .mdx page is code and runs the tests"
rm -f docs/page.mdx
# docs-only with no typecheck configured: says so and lets the session end (nothing would check prose)
printf 'CHECK_TEST="sh ./t.sh"\nCHECK_SESSION_DOCS_ONLY="1"\n' > .slickrails/config.sh; git add .slickrails/config.sh; git commit -qm "no tc"; git push -q
printf 'text\n' >> README.md
# (says so as hook JSON on stdout, SLI-334: stderr of a hook that exits 0 reaches no one)
SC_OUT="$(SC 2>/dev/null)"; SC_RC=$?
[ "$SC_RC" -eq 0 ] && stop_note "$SC_OUT" "docs-only change (CHECK_SESSION_DOCS_ONLY=1) and no CHECK_TYPECHECK — nothing to check" \
  && ok "session-check: docs-only without a typecheck ends green and says nothing was checked (hook JSON)" \
  || fail "session-check: docs-only without a typecheck ends green and says nothing was checked (hook JSON) (exit $SC_RC, stdout [$SC_OUT])"
git checkout -q -- README.md

# pre-push ignores the switch: a docs-only push still runs every check
new_repo docs-push-repo
printf '{"name":"t","scripts":{"test":"node -e \\"process.exit(1)\\""}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
printf '\nCHECK_SESSION_DOCS_ONLY="1"\n' >> .slickrails/config.sh
git add -A && git commit -qm "kit

Why: fixture.
What: installs the kit." --no-verify
git init -q --bare "$WORK/docs-push-remote.git"; git remote add origin "$WORK/docs-push-remote.git"
printf '# docs\n' > NOTES.md; git add NOTES.md && git commit -qm "docs only" >/dev/null 2>&1
expect "pre-push: CHECK_SESSION_DOCS_ONLY does not apply, a docs-only push with red tests is blocked" 1 \
  git push -q origin "$(git rev-parse --abbrev-ref HEAD)"

# ---- public hygiene: nothing from the maker's machine or work process in the tracked files ----------------------
# (a dossier once pointed at an untracked planning file; paths and mailbox names of one machine mean nothing to anyone else)
# (tests/run.sh and the guard fixture taken from it hold made-up paths such as /home/u/.ssh as test input)
if git -C "$KIT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  HYG="$(git -C "$KIT_DIR" grep -nIE -e '/Users/[a-z]' -e '/home/[a-z]+/' -e 'PLAN-final' -e 'LOOP-STATE' -e 'slickrails-loop' -e 'Claude Area' -- . ':!tests/run.sh' ':!tests/fixtures/guard-blocks-1.9.0.tsv' 2>/dev/null | head -5)"
  [ -z "$HYG" ] && ok "hygiene: no personal paths or process files referenced in tracked files" \
    || fail "hygiene: no personal paths or process files referenced in tracked files ($(printf '%s' "$HYG" | head -2 | tr '\n' ' '))"
  # the maker's name belongs in LICENSE only (dossiers say "the maintainer"), the employer and private projects nowhere
  HYG3="$(git -C "$KIT_DIR" grep -nIiE -e 'Jonah' -e 'vetstage' -e 'okido' -e 'slick-ai' -- . ':!tests/run.sh' ':!LICENSE' ':!SECURITY.md' 2>/dev/null | head -5)"
  [ -z "$HYG3" ] && ok "hygiene: no personal names, employer or private projects in tracked files" \
    || fail "hygiene: no personal names, employer or private projects in tracked files ($(printf '%s' "$HYG3" | head -2 | tr '\n' ' '))"
  HYG2="$(git -C "$KIT_DIR" ls-files | grep -E '(^|/)(\.DS_Store|LOOP-STATE\.md|PLAN-final\.md|settings\.local\.json)$' | head -3)"
  [ -z "$HYG2" ] && ok "hygiene: no local state files are tracked" || fail "hygiene: no local state files are tracked ($HYG2)"
else
  printf 'SKIP  hygiene: the kit is not a git checkout\n'
fi

# ---- the public face: brand header, social preview, README media outside the tool --------------------------------
# (the README opened with the trailer and a text heading; the brand header existed in assets/ but nothing used it)
# <readme>: prints what is wrong with its head, nothing when it opens with the brand header and the trailer follows
readme_head_problem() {
  RH_FIRST="$(grep -m1 . "$1" | tr -d '[:space:]')"
  [ "$RH_FIRST" = "<picture>" ] || { echo "does not open with <picture> (first line: $RH_FIRST)"; return; }
  RH_END="$(grep -n -m1 '</picture>' "$1" | cut -d: -f1)"
  [ -n "$RH_END" ] || { echo "<picture> is never closed"; return; }
  RH_PIC="$(sed -n "1,${RH_END}p" "$1")"
  case "$RH_PIC" in *'media="(prefers-color-scheme: dark)" srcset="assets/header.png"'*) ;; *) echo "no dark source assets/header.png"; return;; esac
  case "$RH_PIC" in *'media="(prefers-color-scheme: light)" srcset="assets/header-light.png"'*) ;; *) echo "no light source assets/header-light.png"; return;; esac
  printf '%s\n' "$RH_PIC" | grep -q '<img [^>]*src="assets/header[^"]*"[^>]*alt="[^"][^"]*"' || { echo "no fallback <img> with alt text"; return; }
  RH_TRAILER="$(grep -n -m1 'slickrails-trailer\.jpg' "$1" | cut -d: -f1)"
  [ -n "$RH_TRAILER" ] && [ "$RH_TRAILER" -gt "$RH_END" ] || { echo "the trailer does not follow the header"; return; }
  # only the trailer's own <p> may stand between header and trailer: no heading, no text, no other image
  sed -n "$((RH_END + 1)),$((RH_TRAILER - 1))p" "$1" | grep -v '^[[:space:]]*$' | grep -qv '^<p align="center">$' \
    && echo "something stands between header and trailer"
}
# <readme> <base dir>: prints each local media path the README references that is missing or lies outside assets/, demo/
readme_media_problems() {
  grep -oE '(src|srcset|href)="[^"]+\.(png|jpe?g|gif|svg|mp4|webp)"' "$1" | sed 's/^[a-z]*="//; s/"$//' | grep -v '^https\?:' |
    while IFS= read -r RM; do
      case "$RM" in assets/*|demo/*) ;; *) echo "outside assets/ and demo/: $RM"; continue;; esac
      [ -f "$2/$RM" ] || echo "missing: $RM"
    done
}
# <file>: "<width>x<height>" of a PNG, "not-png" otherwise
png_size() {
  [ "$(od -An -tu1 -N8 "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//')" = "137 80 78 71 13 10 26 10" ] || { echo not-png; return; }
  od -An -tu1 -j16 -N8 "$1" | awk 'NF { printf "%dx%d\n", $1*16777216+$2*65536+$3*256+$4, $5*16777216+$6*65536+$7*256+$8 }'
}

for F in README.md README.de.md; do
  RHP="$(readme_head_problem "$KIT_DIR/$F")"
  [ -z "$RHP" ] && ok "$F: opens with the brand header (dark + light), the trailer right below" \
    || fail "$F: opens with the brand header (dark + light), the trailer right below ($RHP)"
  RMP="$(readme_media_problems "$KIT_DIR/$F" "$KIT_DIR")"
  [ -z "$RMP" ] && ok "$F: every image and video it shows exists and lies in assets/ or demo/ (outside the installed kit)" \
    || fail "$F: every image and video it shows exists and lies in assets/ or demo/ ($(printf '%s' "$RMP" | head -3 | tr '\n' ' '))"
done
# <a> <b>: both are PNGs of the same size (two files that are no PNG both say "not-png", which is no match)
png_same_size() { PSS_A="$(png_size "$1")"; case "$PSS_A" in [1-9]*x[1-9]*) [ "$PSS_A" = "$(png_size "$2")" ] ;; *) false ;; esac; }
printf 'GIF89a not a png at all' > "$WORK/not-a.png"; printf 'GIF89a not a png either' > "$WORK/not-b.png"
printf '\211PNG\r\n\032\n' > "$WORK/cut-a.png"; cp "$WORK/cut-a.png" "$WORK/cut-b.png"   # the signature, then nothing
cp "$KIT_DIR/assets/header.png" "$WORK/real.png"
! png_same_size "$WORK/not-a.png" "$WORK/not-b.png" && ! png_same_size "$WORK/real.png" "$WORK/not-a.png" \
  && ! png_same_size "$WORK/real.png" "$WORK/missing.png" && ! png_same_size "$WORK/cut-a.png" "$WORK/cut-b.png" && png_same_size "$WORK/real.png" "$KIT_DIR/assets/header.png" \
  && ok "header: the size check matches two PNGs of one size, never two files that are no PNG (missing, cut off)" \
  || fail "header: the size check matches two PNGs of one size, never two files that are no PNG (missing, cut off)"
png_same_size "$KIT_DIR/assets/header.png" "$KIT_DIR/assets/header-light.png" \
  && ok "header: the light variant has the size of the dark one ($(png_size "$KIT_DIR/assets/header.png"))" \
  || fail "header: the light variant has the size of the dark one ($(png_size "$KIT_DIR/assets/header.png") vs $(png_size "$KIT_DIR/assets/header-light.png"))"
# GitHub's social preview: 1280×640 recommended, at most 1 MB
SP="$KIT_DIR/assets/social-preview.png"
SP_BYTES="$(wc -c "$SP" 2>/dev/null | awk '{ print $1 }')"
[ "$(png_size "$SP")" = "1280x640" ] && [ "${SP_BYTES:-0}" -lt 1000000 ] \
  && ok "social preview: assets/social-preview.png is a 1280x640 PNG under 1 MB" \
  || fail "social preview: assets/social-preview.png is a 1280x640 PNG under 1 MB ($(png_size "$SP"), ${SP_BYTES:-no file})"

# the checks themselves catch a broken head, a missing file, a wrong size (else they could pass on anything)
mkdir -p "$WORK/readme-fx/assets"
RFX="$WORK/readme-fx"
grep -v 'prefers-color-scheme: light' "$KIT_DIR/README.md" > "$RFX/no-light.md"
{ printf '<p align="center">\n  <img src="assets/slickrails-trailer.jpg" alt="t">\n</p>\n\n'; cat "$KIT_DIR/README.md"; } > "$RFX/trailer-first.md"
awk '/<\/picture>/ && !d { print; print ""; print "# slickrails"; d=1; next } { print }' "$KIT_DIR/README.md" > "$RFX/heading-between.md"
printf '<img src="assets/gone.png" alt="x">\n<img src="docs/shot.png" alt="y">\n' > "$RFX/media.md"; mkdir -p "$RFX/docs"; : > "$RFX/docs/shot.png"
case "$(readme_head_problem "$RFX/no-light.md")" in *"no light source"*) RFX_OK=1;; *) RFX_OK=0;; esac
case "$(readme_head_problem "$RFX/trailer-first.md")" in *"does not open with <picture>"*) ;; *) RFX_OK=0;; esac
case "$(readme_head_problem "$RFX/heading-between.md")" in *"stands between"*) ;; *) RFX_OK=0;; esac
RFX_MEDIA="$(readme_media_problems "$RFX/media.md" "$RFX")"
case "$RFX_MEDIA" in *"missing: assets/gone.png"*"outside assets/ and demo/: docs/shot.png"*) ;; *) RFX_OK=0;; esac
printf '\211PNG\r\n\032\n\0\0\0\rIHDR\0\0\5\0\0\0\2\320' > "$RFX/wide.png"    # 1280x720
printf 'GIF89a not a png at all' > "$RFX/fake.png"
[ "$(png_size "$RFX/wide.png")" = "1280x720" ] && [ "$(png_size "$RFX/fake.png")" = "not-png" ] || RFX_OK=0
[ "$RFX_OK" -eq 1 ] && ok "README checks catch a missing light header, the trailer on top, a heading in between, missing or misplaced media, a wrong PNG size" \
  || fail "README checks catch a missing light header, the trailer on top, a heading in between, missing or misplaced media, a wrong PNG size"

# --------------------------------------------- benchmark host check (stubs) ----
# tests/benchmark/host/claude-stop-timeout.sh must not call a failed measurement a confirmation.
# Offline: a stub `claude` decides what the "CLI" does; the real-host run stays behind BENCH_AI.

host_case() { # <description> <want-exit: 0|nonzero> <needle|!needle> <stub body>
  mkdir -p "$WORK/hoststub"
  printf '#!/bin/sh\ncase "$1" in --version) echo fake-claude; exit 0;; esac\n%s\n' "$4" > "$WORK/hoststub/claude"
  chmod +x "$WORK/hoststub/claude"
  HOST_OUT="$(PATH="$WORK/hoststub:$PATH" BENCH_AI=1 BENCH_HOST_TIMEOUT=3 sh "$KIT_DIR/tests/benchmark/host/claude-stop-timeout.sh" 2>&1)"; HOST_RC=$?
  case "$3" in
    '!'*) case "$HOST_OUT" in *"${3#!}"*) HIT=0;; *) HIT=1;; esac;;
    *)    case "$HOST_OUT" in *"$3"*) HIT=1;; *) HIT=0;; esac;;
  esac
  if [ "$2" = "0" ]; then [ "$HOST_RC" -eq 0 ] && RCOK=1 || RCOK=0; else [ "$HOST_RC" -ne 0 ] && RCOK=1 || RCOK=0; fi
  if [ "$RCOK" -eq 1 ] && [ "$HIT" -eq 1 ]; then ok "$1"; else fail "$1 (exit $HOST_RC; $(printf '%s' "$HOST_OUT" | tail -2 | tr '\n' ' '))"; fi
}

HOST_SETTINGS='case "$(cat .claude/settings.json)" in *ctl.sh*) printf "x\nx\nx\n" > ctl;; *) echo x > calls;; esac'
host_case "host check: a CLI that works and ignores the timed-out hook confirms fail-open" 0 "FAIL-OPEN CONFIRMED" \
  "$HOST_SETTINGS; echo '{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false}'; exit 0"
host_case "host check: a CLI that dies after the hook call is a harness error, not a confirmation" nonzero "!CONFIRMED" \
  "$HOST_SETTINGS; echo 'API connection failed' >&2; exit 42"
if command -v jq >/dev/null 2>&1; then
  host_case "host check: a turn-limit abort is a harness error, not a confirmation" nonzero "!CONFIRMED" \
    "$HOST_SETTINGS; echo '{\"type\":\"result\",\"subtype\":\"error_max_turns\",\"is_error\":true}'; exit 0"
fi
host_case "host check: a CLI that hangs after the control run is stopped by the deadline" nonzero "timed out" \
  'case "$(cat .claude/settings.json)" in *ctl.sh*) printf "x\nx\nx\n" > ctl; echo "{\"subtype\":\"success\",\"is_error\":false}"; exit 0;; *) exec sleep 30;; esac'

# ---- hooks against false green (SLI-323): checks, push target, review limits, gate ---------------------------------
# Every case here was a hook reporting green (or "nothing to check") for something it did not check.
FG_ZERO=0000000000000000000000000000000000000000
fg_repo() { # <name> <CHECK_TYPECHECK> <CHECK_TEST>: kit installed, bare origin, base pushed to main
  new_repo "$1"; git branch -M main 2>/dev/null
  sh "$KIT_DIR/install.sh" --review off >/dev/null 2>&1
  printf 'CHECK_TYPECHECK="%s"\nCHECK_TEST="%s"\nCHECK_LINT_STAGED=""\nCHECK_PREPUSH_REVIEW="0"\n' "$2" "$3" > .slickrails/config.sh
  git add -A >/dev/null 2>&1; git commit -qm base --no-verify
  git init -q --bare "$WORK/$1-origin.git"; git remote add origin "$WORK/$1-origin.git"
  git push -q --no-verify -u origin main >/dev/null 2>&1
}
fg_prepush() { # <stdin line>: run the installed pre-push like git does -> FG_OUT, FG_RC
  FG_OUT="$(printf '%s\n' "$1" | sh .githooks/pre-push origin "$WORK/none.git" 2>&1)"; FG_RC=$?
}
fg_stop() { FG_OUT="$(printf '{}' | sh .slickrails/session-check.sh 2>&1)"; FG_RC=$?; }

# A5: a CHECK_TEST ending in "|| true" made a red typecheck green in the Stop gate ("T && S || true"), and that green
# went into the cache pre-push trusts
fg_repo fg-a5 "sh -c 'exit 1'" "echo tests || true"
printf 'x\n' > work.txt; git add work.txt; git commit -qm work --no-verify
fg_stop
[ "$FG_RC" -eq 2 ] && ok "A5: a red typecheck stays red in the Stop gate when CHECK_TEST ends in '|| true'" \
  || fail "A5: a red typecheck stays red in the Stop gate when CHECK_TEST ends in '|| true' (exit $FG_RC)"
fg_prepush "refs/heads/main $(git rev-parse HEAD) refs/heads/main $(git rev-parse origin/main)"
[ "$FG_RC" -eq 1 ] && ok "A5: ...and pre-push does not take a green cache entry for it" \
  || fail "A5: ...and pre-push does not take a green cache entry for it (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -2 | tr '\n' ' '))"
# an entry with the old key ("T && S") no longer counts
printf '%s-%s\n' "$(git rev-parse 'HEAD^{tree}')" "$(printf '%s' "sh -c 'exit 1' && echo tests || true" | git hash-object --stdin)" \
  > "$(git rev-parse --git-dir)/slickrails-last-ok"
fg_prepush "refs/heads/main $(git rev-parse HEAD) refs/heads/main $(git rev-parse origin/main)"
[ "$FG_RC" -eq 1 ] && ok "A5: a cache entry with the old key is not trusted" || fail "A5: a cache entry with the old key is not trusted (exit $FG_RC)"

# A5, review of PR #47: "( T ) && ( S )" put a `# comment` at the end of a check in front of the closing parenthesis,
# a syntax error the Stop gate read as "checks are red" (`true && echo x # c` was fine before)
fg_repo fg-a5c "true # typecheck only" "echo tests # unit only"
printf 'x\n' > work.txt; git add work.txt; git commit -qm work --no-verify
fg_stop
[ "$FG_RC" -eq 0 ] && ok "A5: a '# comment' at the end of CHECK_TYPECHECK and CHECK_TEST is no red in the Stop gate" \
  || fail "A5: a '# comment' at the end of CHECK_TYPECHECK and CHECK_TEST is no red in the Stop gate (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -3 | tr '\n' ' '))"
# ...and the green it recorded is the same key pre-push builds: the push does not run the checks again
fg_prepush "refs/heads/main $(git rev-parse HEAD) refs/heads/main $(git rev-parse origin/main)"
[ "$FG_RC" -eq 0 ] && case "$FG_OUT" in *"already green for exactly this state"*) true;; *) false;; esac \
  && ok "A5: ...and pre-push takes the Stop gate's green for it (same key)" \
  || fail "A5: ...and pre-push takes the Stop gate's green for it (same key) (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -3 | tr '\n' ' '))"

# A12: status.showUntrackedFiles=no hid an untracked file from both hooks
fg_repo fg-a12 "" "test ! -e new-test.txt"
git config status.showUntrackedFiles no
printf 't\n' > new-test.txt
fg_stop
[ "$FG_RC" -eq 2 ] && ok "A12: the Stop gate sees an untracked file despite status.showUntrackedFiles=no" \
  || fail "A12: the Stop gate sees an untracked file despite status.showUntrackedFiles=no (exit $FG_RC)"
git commit -q --allow-empty -m next --no-verify
fg_prepush "refs/heads/main $(git rev-parse HEAD) refs/heads/main $(git rev-parse origin/main)"
[ "$FG_RC" -eq 1 ] && case "$FG_OUT" in *"untracked"*) true;; *) false;; esac \
  && ok "A12: pre-push sees an untracked file despite status.showUntrackedFiles=no" \
  || fail "A12: pre-push sees an untracked file despite status.showUntrackedFiles=no (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -2 | tr '\n' ' '))"
rm -f new-test.txt; cp "$(git rev-parse --git-dir)/index" "$WORK/fg-index"
printf 'not an index' > "$(git rev-parse --git-dir)/index"
fg_prepush "refs/heads/main $(git rev-parse HEAD) refs/heads/main $(git rev-parse origin/main)"
[ "$FG_RC" -eq 1 ] && ok "A12: pre-push blocks when git status fails, it does not assume a clean tree" \
  || fail "A12: pre-push blocks when git status fails, it does not assume a clean tree (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -2 | tr '\n' ' '))"
cp "$WORK/fg-index" "$(git rev-parse --git-dir)/index"

# A6: the tag exception is for pushes TO refs/tags/*, not for a tag pushed onto a branch (tag:refs/heads/x)
fg_repo fg-a6 "" "true"
git tag old-tag; git commit -q --allow-empty -m newer --no-verify
fg_prepush "refs/tags/old-tag $(git rev-parse old-tag) refs/heads/x $FG_ZERO"
[ "$FG_RC" -eq 1 ] && ok "A6: a tag pushed onto a branch (tag:refs/heads/x) is no tag push: blocked when it is not HEAD" \
  || fail "A6: a tag pushed onto a branch (tag:refs/heads/x) is no tag push: blocked when it is not HEAD (exit $FG_RC)"
fg_prepush "refs/tags/old-tag $(git rev-parse old-tag) refs/tags/old-tag $FG_ZERO"
[ "$FG_RC" -eq 0 ] && case "$FG_OUT" in *"Note — tag"*) true;; *) false;; esac \
  && ok "A6: a real tag push on an older commit is still only a note" || fail "A6: a real tag push on an older commit is still only a note (exit $FG_RC)"

# A7 / A10: the AI review gets the push target's remote SHA as its base; without base, CLI or script: "not reviewed"
fg_repo fg-a7 "" "true"
git branch -m main feature; git push -q --no-verify origin --delete main >/dev/null 2>&1
git branch -dr origin/main >/dev/null 2>&1; git config --unset branch.feature.remote; git config --unset branch.feature.merge
FG_BASE="$(git rev-parse HEAD)"
printf 'a\n' > a.txt; git add a.txt; git commit -qm a --no-verify
printf 'CHECK_PREPUSH_REVIEW="1"\n' >> .slickrails/config.sh; git commit -qam review --no-verify
mkdir -p "$WORK/fg-stub"; printf '#!/bin/sh\ncat >/dev/null\necho "VERDICT: PASS"\n' > "$WORK/fg-stub/claude"; chmod +x "$WORK/fg-stub/claude"
FG_OUT="$(printf 'refs/heads/feature %s refs/heads/feature %s\n' "$(git rev-parse HEAD)" "$FG_BASE" \
  | PATH="$WORK/fg-stub:$PATH" REVIEW_CLI=claude sh .githooks/pre-push origin "$WORK/none.git" 2>&1)"; FG_RC=$?
[ "$FG_RC" -eq 0 ] && case "$FG_OUT" in *"against $FG_BASE"*"All green"*) true;; *) false;; esac \
  && ok "A7: pre-push hands the push target's remote SHA to the AI review as its base" \
  || fail "A7: pre-push hands the push target's remote SHA to the AI review as its base (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -3 | tr '\n' ' '))"
# no base at all (a new branch, no remote-tracking refs, no main): not reviewed, never "All green"
FG_OUT="$(printf 'refs/heads/feature %s refs/heads/feature %s\n' "$(git rev-parse HEAD)" "$FG_ZERO" \
  | PATH="$WORK/fg-stub:$PATH" REVIEW_CLI=claude sh .githooks/pre-push origin "$WORK/none.git" 2>&1)"; FG_RC=$?
[ "$FG_RC" -eq 0 ] && case "$FG_OUT" in *"All green"*) false;; *"did NOT run"*) true;; *) false;; esac \
  && ok "A10: no base for the review: the push says 'not reviewed', not 'All green'" \
  || fail "A10: no base for the review: the push says 'not reviewed', not 'All green' (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -2 | tr '\n' ' '))"
FG_OUT="$(printf 'refs/heads/feature %s refs/heads/feature %s\n' "$(git rev-parse HEAD)" "$FG_ZERO" \
  | PATH="$WORK/fg-stub:$PATH" REVIEW_CLI=claude REVIEW_ON_ERROR=block sh .githooks/pre-push origin "$WORK/none.git" 2>&1)"; FG_RC=$?
[ "$FG_RC" -eq 1 ] && ok "A10: ...and REVIEW_ON_ERROR=block stops that push" || fail "A10: ...and REVIEW_ON_ERROR=block stops that push (exit $FG_RC)"
# no reviewer CLI (REVIEW_CLI=codex, none installed)
FG_OUT="$(printf 'refs/heads/feature %s refs/heads/feature %s\n' "$(git rev-parse HEAD)" "$FG_BASE" \
  | env PATH="$HP_BASE" SLICKRAILS_KNOWN_DIRS= REVIEW_CLI=codex SLICKRAILS_CODEX_APP=/nonexistent sh .githooks/pre-push origin "$WORK/none.git" 2>&1)"; FG_RC=$?
case "$FG_OUT" in *"All green"*) fail "A10: no reviewer CLI: not 'All green'";; *"did NOT run"*) ok "A10: no reviewer CLI: not 'All green'";;
  *) fail "A10: no reviewer CLI: not 'All green' (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -2 | tr '\n' ' '))";; esac
# no ai-review.sh although the review is switched on
git rm -q .slickrails/ai-review.sh; git commit -qm "no review script" --no-verify
FG_OUT="$(printf 'refs/heads/feature %s refs/heads/feature %s\n' "$(git rev-parse HEAD)" "$FG_BASE" \
  | REVIEW_ON_ERROR=block sh .githooks/pre-push origin "$WORK/none.git" 2>&1)"; FG_RC=$?
[ "$FG_RC" -eq 1 ] && case "$FG_OUT" in *"ai-review.sh"*) true;; *) false;; esac \
  && ok "A10: CHECK_PREPUSH_REVIEW=1 without ai-review.sh is 'not reviewed' (blocks with REVIEW_ON_ERROR=block)" \
  || fail "A10: CHECK_PREPUSH_REVIEW=1 without ai-review.sh is 'not reviewed' (blocks with REVIEW_ON_ERROR=block) (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -2 | tr '\n' ' '))"

# A14: the size limit of the review also cuts a single big file, and the last one
new_repo fg-a14; git branch -M main 2>/dev/null
mkdir .slickrails; cp "$KIT_DIR/templates/ai-review.sh" .slickrails/
printf 'b\n' > b.txt; git add -A; git commit -qm base --no-verify; git branch base
awk 'BEGIN { for (i = 0; i < 100; i++) print "line " i " of a big generated-looking file, long enough" }' > big.txt
git add big.txt; git commit -qm big --no-verify
FG_OUT="$(PATH="$WORK/fg-stub:$PATH" REVIEW_CLI=claude REVIEW_MAX_KB=1 SLICKRAILS_REVIEW_BASE=base sh .slickrails/ai-review.sh 2>&1)"; FG_RC=$?
[ "$FG_RC" -eq 3 ] && case "$FG_OUT" in *"big.txt"*) true;; *) false;; esac \
  && ok "A14: a single file over REVIEW_MAX_KB is left out and named, a PASS is no full review" \
  || fail "A14: a single file over REVIEW_MAX_KB is left out and named, a PASS is no full review (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -2 | tr '\n' ' '))"
git reset -q --soft base; git commit -qm "small then big" --no-verify
printf 's\n' > a-small.txt; git add a-small.txt; git commit -q --amend --no-edit --no-verify
FG_OUT="$(PATH="$WORK/fg-stub:$PATH" REVIEW_CLI=claude REVIEW_MAX_KB=1 SLICKRAILS_REVIEW_BASE=base sh .slickrails/ai-review.sh 2>&1)"; FG_RC=$?
[ "$FG_RC" -eq 3 ] && case "$FG_OUT" in *"big.txt"*) true;; *) false;; esac \
  && ok "A14: the last file over the limit is left out and named too" \
  || fail "A14: the last file over the limit is left out and named too (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -2 | tr '\n' ' '))"
# A14: a 5 MB file (a fixture, a snapshot, vendored code) does not stall the push. The cut once buffered every line
# of every file, and BWK awk (/usr/bin/awk on macOS) copies the buffer on each append: minutes, quadratic. Run under
# that awk where it exists. A small file after the big one is still named as left out.
git reset -q --hard base
awk 'BEGIN { for (i = 0; i < 100000; i++) print "line " i " of a big generated-looking file, long enough" }' > a-huge.txt
printf 's\n' > z-small.txt; git add -A; git commit -qm "huge then small" --no-verify
mkdir -p "$WORK/fg-awk"; [ -x /usr/bin/awk ] && ln -sf /usr/bin/awk "$WORK/fg-awk/awk"
FG_T0="$(date +%s)"
FG_OUT="$(PATH="$WORK/fg-awk:$WORK/fg-stub:$PATH" REVIEW_CLI=claude REVIEW_MAX_KB=1 SLICKRAILS_REVIEW_BASE=base sh .slickrails/ai-review.sh 2>&1)"; FG_RC=$?
FG_T="$(( $(date +%s) - FG_T0 ))"
[ "$FG_RC" -eq 3 ] && [ "$FG_T" -le 20 ] \
  && ok "A14: a 5 MB file in the diff is cut in seconds, not minutes (${FG_T} s)" \
  || fail "A14: a 5 MB file in the diff is cut in seconds, not minutes (exit $FG_RC, ${FG_T} s)"
case "$FG_OUT" in *"a-huge.txt"*"z-small.txt"*) ok "A14: a small file after the big one is still named as left out";;
  *) fail "A14: a small file after the big one is still named as left out ($(printf '%s' "$FG_OUT" | tail -2 | tr '\n' ' '))";; esac

# A15: the package check never runs past its budget: --max-time is cut to what is left, a package without time is unchecked
mkdir -p "$WORK/fg-slow"
cat > "$WORK/fg-slow/curl" <<'STUB'
#!/bin/sh
OUT=""; URL=""; MT=3
while [ $# -gt 0 ]; do case "$1" in -o) OUT="$2"; shift;; --max-time) MT="$2"; shift;; -w|-H) shift;; -*) ;; *) URL="$1";; esac; shift; done
echo "$MT" >> "$FG_MT_LOG"   # what each request was allowed
# a slow registry: every answer takes 2.9 s, or fails at --max-time when that is shorter
if [ "$MT" -lt 3 ]; then sleep "$MT"; exit 28; fi
sleep 2.9
case "$URL" in
  *downloads*) printf '{"downloads":5}' > "$OUT";;
  *) printf '{"time":{"created":"2015-01-01T00:00:00.000Z"}}' > "$OUT";;
esac
printf 200
STUB
chmod +x "$WORK/fg-slow/curl"
new_repo fg-a15
FG_T0="$(date +%s)"; : > "$WORK/fg-a15-mt"
FG_OUT="$(printf 'npm install slow-one slow-two slow-three\n' | FG_MT_LOG="$WORK/fg-a15-mt" HOME="$WORK/fg-a15" NPM_CONFIG_REGISTRY='' PATH="$WORK/fg-slow:$PATH" sh "$KIT_DIR/templates/dep-check.sh" 2>&1)"; FG_RC=$?
FG_T="$(( $(date +%s) - FG_T0 ))"
[ "$FG_RC" -eq 0 ] && [ "$FG_T" -le 9 ] && case "$FG_OUT" in *"not checked"*"slow-two"*) true;; *) false;; esac \
  && ok "A15: the package check ends within its budget (${FG_T} s) and names what it had no time for" \
  || fail "A15: the package check ends within its budget (exit $FG_RC after ${FG_T} s: $(printf '%s' "$FG_OUT" | tr '\n' ' '))"
# the cut itself, not only the clock (review of PR #47: a fixed --max-time 3 also ended in 9 s), on a simulated clock:
# with the wall clock a slow runner (Windows under load) used up the 7 s in two answers and never reached the cut.
# date +%s reads $FG_CLOCK; each answer moves it 3 s, a request cut short by its --max-time. Two answers use 6 s of the
# 7, so the next request may only have 1 s; none ever more than 3. Deterministic: exactly 3 3 1.
mkdir -p "$WORK/fg-clock"
printf '#!/bin/sh\nif [ "$1" = "+%%s" ] && [ $# -eq 1 ]; then cat "$FG_CLOCK"; else exec "%s" "$@"; fi\n' "$(command -v date)" > "$WORK/fg-clock/date"
cat > "$WORK/fg-clock/curl" <<'STUB'
#!/bin/sh
OUT=""; URL=""; MT=3
while [ $# -gt 0 ]; do case "$1" in -o) OUT="$2"; shift;; --max-time) MT="$2"; shift;; -w|-H) shift;; -*) ;; *) URL="$1";; esac; shift; done
echo "$MT" >> "$FG_MT_LOG"
T="$(cat "$FG_CLOCK")"
if [ "$MT" -lt 3 ]; then echo $((T + MT)) > "$FG_CLOCK"; exit 28; fi
echo $((T + 3)) > "$FG_CLOCK"
case "$URL" in
  *downloads*) printf '{"downloads":5}' > "$OUT";;
  *) printf '{"time":{"created":"2015-01-01T00:00:00.000Z"}}' > "$OUT";;
esac
printf 200
STUB
chmod +x "$WORK/fg-clock/date" "$WORK/fg-clock/curl"
echo 1000000 > "$WORK/fg-clock-now"; : > "$WORK/fg-a15-mt2"
printf 'npm install slow-one slow-two slow-three\n' | FG_CLOCK="$WORK/fg-clock-now" FG_MT_LOG="$WORK/fg-a15-mt2" HOME="$WORK/fg-a15" NPM_CONFIG_REGISTRY='' PATH="$WORK/fg-clock:$PATH" sh "$KIT_DIR/templates/dep-check.sh" >/dev/null 2>&1
FG_MT="$(tr '\n' ' ' < "$WORK/fg-a15-mt2")"
[ "$FG_MT" = "3 3 1 " ] \
  && ok "A15: a request gets only the budget that is left, not a fixed 3 s (--max-time: $FG_MT)" \
  || fail "A15: a request gets only the budget that is left, not a fixed 3 s (--max-time: $FG_MT; wanted 3 3 1)"

# A8: a push to the local gate leaves the checks to the gate, with both hooks installed (a dirty tree is the gate's
# point: it checks the pushed commit, not the working copy)
fg_repo fg-a8 "" "true"
sh "$KIT_DIR/templates/gate.sh" init >/dev/null 2>&1
printf 'dirty\n' > scratch.txt
git commit -q --allow-empty -m "through the gate" --no-verify
FG_OUT="$(git push gate main 2>&1)"; FG_RC=$?
[ "$FG_RC" -eq 0 ] && [ "$(git --git-dir="$WORK/fg-a8-origin.git" rev-parse main)" = "$(git rev-parse HEAD)" ] \
  && ok "A8: a push to the gate with a dirty tree goes through the gate (pre-push leaves it to the gate)" \
  || fail "A8: a push to the gate with a dirty tree goes through the gate (exit $FG_RC: $(printf '%s' "$FG_OUT" | tail -3 | tr '\n' ' '))"
git commit -q --allow-empty -m "past the gate" --no-verify   # else origin is up to date and no hook runs
FG_OUT="$(git push origin main 2>&1)"; FG_RC=$?
[ "$FG_RC" -ne 0 ] && ok "A8: ...a push to origin with the same dirty tree is still blocked" || fail "A8: ...a push to origin with the same dirty tree is still blocked"

# A4: hooks in the default hook folder (.git/hooks, not .sample) keep core.hooksPath unset: init and the guard explain
# how to chain them instead of switching them off
new_repo fg-a4
printf '#!/bin/sh\nexit 0\n' > .git/hooks/pre-commit; chmod +x .git/hooks/pre-commit
FG_OUT="$(sh "$KIT_DIR/install.sh" --review off 2>&1)"
[ -z "$(git config core.hooksPath)" ] && case "$FG_OUT" in *".git/hooks"*".githooks/pre-commit"*) true;; *) false;; esac \
  && ok "A4: init leaves core.hooksPath alone when .git/hooks has hooks, and says how to chain them" \
  || fail "A4: init leaves core.hooksPath alone when .git/hooks has hooks, and says how to chain them (hooksPath '$(git config core.hooksPath)': $(printf '%s' "$FG_OUT" | grep -i hook | head -3 | tr '\n' ' '))"
FG_HINT="$(printf '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | sh .slickrails/bash-guard.sh 2>/dev/null)"
[ -z "$(git config core.hooksPath)" ] && ok "A4: the guard does not switch core.hooksPath on over hooks in .git/hooks" \
  || fail "A4: the guard does not switch core.hooksPath on over hooks in .git/hooks"
# the note goes to the agent, who may not write into .git/hooks (the guard blocks it): the step belongs to the human
# (as hook JSON on stdout: stderr of a hook that exits 0 reaches no one)
guard_hint "$FG_HINT" "NOT active" && guard_hint "$FG_HINT" "ask the human" && guard_hint "$FG_HINT" 'sh .githooks/pre-commit "$@"' \
  && case "$FG_HINT" in *".git/hooks/"*) true;; *) false;; esac && ok "A4: the guard's note gives the chaining step to the human" \
  || fail "A4: the guard's note gives the chaining step to the human ($FG_HINT)"
# two notes in one call (foreign hooks and no jq or node): one JSON object, its quotes and line break escaped by hand
nojq_setup
FG_HINT="$(printf '{"session_id":"two","tool_name":"Bash","tool_input":{"command":"ls"}}' | env PATH="$NOJQ_BASE" sh .slickrails/bash-guard.sh 2>/dev/null)"
guard_hint "$FG_HINT" 'sh .githooks/pre-commit "$@"' && guard_hint "$FG_HINT" "jq and node not found" \
  && ok "A4: two notes at once are still one valid hook JSON" || fail "A4: two notes at once are still one valid hook JSON ($FG_HINT)"
new_repo fg-a4-sample
printf '#!/bin/sh\n' > .git/hooks/pre-commit.sample; chmod +x .git/hooks/pre-commit.sample
sh "$KIT_DIR/install.sh" --review off >/dev/null 2>&1
[ "$(git config core.hooksPath)" = ".githooks" ] && ok "A4: only .sample files in .git/hooks: init switches the hooks on as before" \
  || fail "A4: only .sample files in .git/hooks: init switches the hooks on as before"

# pattern scan: sk-proj-, sk-ant-, sk-svcacct- keys; commit-msg: only real source maps are generated
fg_repo fg-sk "" "true"
for FG_K in "sk-proj-Ab3dEf6hIj9kLm2nOp5qRs8t_Uv-Wx1y" "sk-ant-api03-Ab3dEf6hIj9kLm2nOp5qRs8tUv_Wx1yZ-0" "sk-svcacct-Ab3dEf6hIj9kLm2nOp5qRs8tUvWx1y"; do
  printf 'KEY="%s"\n' "$FG_K" > key.txt; git add key.txt
  env -i HOME="$WORK" PATH="$HP_BASE" SLICKRAILS_KNOWN_DIRS= sh .githooks/pre-commit >/dev/null 2>&1
  [ $? -eq 1 ] && ok "pattern scan: a $(printf %s "$FG_K" | cut -d- -f1-2)-… key is caught without gitleaks" || fail "pattern scan: a $(printf %s "$FG_K" | cut -d- -f1-2)-… key is caught without gitleaks"
  git rm -q --cached key.txt; rm -f key.txt
done
awk 'BEGIN { for (i = 0; i < 40; i++) print "room " i }' > floor.map; git add floor.map
printf 'Add the floor map\n' > "$WORK/fg-msg"
sh .githooks/commit-msg "$WORK/fg-msg" >/dev/null 2>&1
[ $? -eq 1 ] && ok "commit-msg: a .map file that is no source map counts (40 lines need a body)" \
  || fail "commit-msg: a .map file that is no source map counts (40 lines need a body)"
git rm -q --cached floor.map; mv floor.map app.js.map; git add app.js.map
sh .githooks/commit-msg "$WORK/fg-msg" >/dev/null 2>&1
[ $? -eq 0 ] && ok "commit-msg: a real source map (app.js.map) is still generated, no body needed" \
  || fail "commit-msg: a real source map (app.js.map) is still generated, no body needed"
cd "$KIT_DIR" || exit 1

# ---- AI review rule: tightened access needs a way for existing users (SLI-308) ---------------------------------------
# The verdict itself is measured with the real reviewer (benchmark L2: ai-cases/perm-*, clean-perm-*). Here: the rule
# reaches every reviewer, locally (claude, codex) and in CI, and the author's own words (commit messages) are in the input.
new_repo perm-rule; git branch -M main 2>/dev/null
mkdir .slickrails; cp "$KIT_DIR/templates/ai-review.sh" .slickrails/
printf 'b\n' > b.txt; git add -A; git commit -qm base --no-verify; git branch base
printf 'x\n' > x.txt; git add x.txt; git commit -q --no-verify -m "Restrict exports" -m "Existing users lose export on purpose."
mkdir -p "$WORK/perm-stub"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/perm-args"\ncat > "%s/perm-in"\necho "VERDICT: PASS"\n' "$WORK" "$WORK" > "$WORK/perm-stub/claude"
chmod +x "$WORK/perm-stub/claude"
PATH="$WORK/perm-stub:$PATH" REVIEW_CLI=claude SLICKRAILS_REVIEW_BASE=base sh .slickrails/ai-review.sh >/dev/null 2>&1
grep -q 'existing users' "$WORK/perm-args" 2>/dev/null && grep -qi 'migration, seed, role assignment' "$WORK/perm-args" \
  && grep -qi 'loosen' "$WORK/perm-args" \
  && ok "SLI-308: the local review prompt asks how existing users keep access when access is tightened" \
  || fail "SLI-308: the local review prompt asks how existing users keep access when access is tightened"
grep -q 'lose export on purpose' "$WORK/perm-in" 2>/dev/null \
  && ok "SLI-308: the commit messages of the push reach the local reviewer (where an intended exclusion is said)" \
  || fail "SLI-308: the commit messages of the push reach the local reviewer (where an intended exclusion is said)"
grep -q 'existing users' "$KIT_DIR/templates/workflows/claude-review.yml" && grep -qi 'loosen' "$KIT_DIR/templates/workflows/claude-review.yml" \
  && ok "SLI-308: the CI review prompt has the same rule" || fail "SLI-308: the CI review prompt has the same rule"
cd "$KIT_DIR" || exit 1
# ---- self-check: can agents check their own work? test, typecheck, start per stack (SLI-309) -----------------------
# stand-ins for the tools, so the result does not depend on this machine: each one only answers "here"; PATH keeps
# no real pnpm, php, composer, go or python3 (path_without), so "not installed" is a state the test sets
SC_BIN="$WORK/selfcheck-bin"; mkdir -p "$SC_BIN"
for SC_T in pnpm php composer go python3; do printf '#!/bin/sh\nexit 0\n' > "$SC_BIN/$SC_T"; chmod +x "$SC_BIN/$SC_T"; done
SC_PATH="$SC_BIN:$(path_without pnpm php composer go python3)"
SC_NOPNPM="$(path_without pnpm php composer go python3)"
sc_status() { PATH="$1" sh "$KIT_DIR/scripts/status.sh" 2>&1; }
# sc_line <output> <stack label> <kind>: the kind's line in the stack's block ("test       ok — …")
sc_line() { printf '%s\n' "$1" | awk -v s="$2" -v k="$3" '
  /^  Self-check/ { on = 1 } on && $0 ~ /^  [A-Z]/ && $0 !~ /^  Self-check/ { on = 0 }
  on { l = $0; sub(/^  Self-check/, "", l); sub(/^ +/, "", l)
       if (l == s) { st = 1; next } if (l ~ /^(test|typecheck|start) /) { if (st && l ~ ("^" k " ")) { print l; exit } } else st = 0 }'; }
sc_expect() { # <description> <output> <stack> <kind> <pattern>
  SC_L="$(sc_line "$2" "$3" "$4")"
  # shellcheck disable=SC2254  # $5 is a pattern on purpose
  case "$SC_L" in $5) ok "self-check: $1";; *) fail "self-check: $1 (got: '$SC_L'; $(printf '%s\n' "$2" | sed -n '/Self-check/,/^  [A-RT-Z]/p' | tr '\n' '|'))";; esac
}
# everything there: scripts, TypeScript with its config, installed dependencies, pnpm on PATH
new_repo sc-all
printf '{"name":"t","packageManager":"pnpm@10.32.1","scripts":{"test":"vitest run","typecheck":"tsc --noEmit","dev":"vite"},"devDependencies":{"typescript":"5"}}' > package.json
printf '{}' > tsconfig.json; mkdir node_modules
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "all there: the test line is ok and names the command" "$SC_OUT" node test "test*ok — pnpm run --if-present test"
sc_expect "all there: the typecheck line is ok" "$SC_OUT" node typecheck "typecheck*ok — pnpm run --if-present typecheck"
sc_expect "the start command comes from the dev script" "$SC_OUT" node start "start*ok — pnpm run dev"
# the tool is not where the hooks find it
SC_OUT="$(sc_status "$SC_NOPNPM")"
sc_expect "a tool not on PATH: not runnable, with the fix" "$SC_OUT" node test "test*not runnable — pnpm is not installed where git hooks find it*command -v pnpm*"
# dependencies not installed
rmdir node_modules
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "dependencies not installed: not runnable, with the install command" "$SC_OUT" node test "test*not runnable — node_modules/ is missing*pnpm install*"
mkdir node_modules
# configuration missing: tsc without tsconfig.json
rm tsconfig.json
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "configuration missing: tsc without tsconfig.json is not runnable" "$SC_OUT" node typecheck "typecheck*not runnable — tsconfig.json is missing*"
sc_expect "a missing config does not touch the test line" "$SC_OUT" node test "test*ok*"
# commands missing: no typecheck or start script; TypeScript installed without a script is its own case
printf '{"name":"t","packageManager":"pnpm@10.32.1","scripts":{"test":"vitest run"}}' > package.json
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "no start script: missing, with how to add one" "$SC_OUT" node start "start*missing — *\"dev\"*\"start\"*package.json*"
sc_expect "no typecheck script: missing, with how to add one" "$SC_OUT" node typecheck "typecheck*missing — *\"typecheck\"*package.json*"
printf '{"name":"t","packageManager":"pnpm@10.32.1","scripts":{"test":"vitest run","start":"node server.js"},"devDependencies":{"typescript":"5"}}' > package.json
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "TypeScript installed but no typecheck script: not set up, with a hint" "$SC_OUT" node typecheck "typecheck*not set up — TypeScript is installed*\"typecheck\"*"
sc_expect "the start command comes from the start script" "$SC_OUT" node start "start*ok — pnpm run start"
# A5: npm init's placeholder test script always fails, so it is not a test: not set up and a gap, like an empty CHECK_TEST
printf '{"name":"t","packageManager":"pnpm@10.32.1","scripts":{\n    "test": "echo \\"Error: no test specified\\" && exit 1",\n    "start":"node server.js"}}' > package.json
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "npm init's placeholder test script is not set up, with what to do" "$SC_OUT" node test "test*not set up — package.json*placeholder*\"test\"*replace it*"
case "$(PATH="$SC_PATH" sh "$KIT_DIR/scripts/status.sh" --porcelain 2>&1)" in *"selfcheck_open="*"node:.:test:unset"*) ok "self-check: npm's placeholder test script counts as a gap in --porcelain";;
  *) fail "self-check: npm's placeholder test script counts as a gap in --porcelain";; esac
printf '{"name":"t","packageManager":"pnpm@10.32.1","scripts":{"test":"echo \\"Error: no test specified\\" && exit 1 || vitest run","start":"node server.js"}}' > package.json
sc_expect "a test script that only quotes the placeholder stays ok" "$(sc_status "$SC_PATH")" node test "test*ok — *"
# PHP: Larastan without phpstan.neon is installed but not set up; vendor/ missing is not runnable; artisan serves
new_repo sc-php
printf '{"require-dev":{"larastan/larastan":"^3"}}' > composer.json; touch artisan phpunit.xml
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "PHP: Larastan without its config is not set up, with the note" "$SC_OUT" php typecheck "typecheck*not set up — PHPStan/Larastan is installed*phpstan.neon*"
sc_expect "PHP: vendor/ missing is not runnable" "$SC_OUT" php test "test*not runnable — vendor/ is missing*composer install*"
mkdir vendor
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "PHP: artisan without vendor/autoload.php (composer install stopped halfway) is not runnable" "$SC_OUT" php start "start*not runnable — vendor/autoload.php is missing*composer install*"
touch vendor/autoload.php
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "PHP: the start command is artisan serve" "$SC_OUT" php start "start*ok — php artisan serve"
rm phpunit.xml
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "PHP: php artisan test without phpunit.xml is not runnable" "$SC_OUT" php test "test*not runnable — phpunit.xml is missing*"
touch phpunit.xml
SC_OUT="$(sc_status "$SC_NOPNPM")"
sc_expect "PHP: php not on PATH is not runnable, with the fix" "$SC_OUT" php test "test*not runnable — php is not installed where git hooks find it*"
# PHP review A1/A2: the tool itself in vendor/bin/, and composer for the audit once there is a composer.lock
new_repo sc-php-tools
printf '{"require-dev":{"phpunit/phpunit":"^11","phpstan/phpstan":"^2"}}' > composer.json
touch phpunit.xml phpstan.neon composer.lock; mkdir -p vendor/bin
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "PHP: vendor/ without vendor/bin/phpunit is not runnable" "$SC_OUT" php test "test*not runnable — vendor/bin/phpunit is missing*composer install*"
sc_expect "PHP: vendor/ without vendor/bin/phpstan is not runnable" "$SC_OUT" php typecheck "typecheck*not runnable — vendor/bin/phpstan is missing*composer install*"
touch vendor/bin/phpunit vendor/bin/phpstan
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "PHP: with vendor/bin/phpunit the test line is ok" "$SC_OUT" php test "test*ok — sh .slickrails/php-check.sh vendor/bin/phpunit"
sc_expect "PHP: with vendor/bin/phpstan the typecheck line is ok" "$SC_OUT" php typecheck "typecheck*ok — *vendor/bin/phpstan analyse*"
mkdir -p "$WORK/selfcheck-phponly"; cp "$SC_BIN/php" "$WORK/selfcheck-phponly/php"
SC_OUT="$(sc_status "$WORK/selfcheck-phponly:$SC_NOPNPM")"
sc_expect "PHP: composer not on PATH with a composer.lock: the audit cannot run, typecheck not runnable" "$SC_OUT" php typecheck "typecheck*not runnable — composer is not installed where git hooks find it*"
sc_expect "PHP: composer not on PATH: phpunit does not need it" "$SC_OUT" php test "test*ok*"
rm composer.lock
SC_OUT="$(sc_status "$WORK/selfcheck-phponly:$SC_NOPNPM")"
sc_expect "PHP: without composer.lock the audit skips itself, composer is not needed" "$SC_OUT" php typecheck "typecheck*ok*"
# several stacks and folders: each one its own block of three lines
new_repo sc-multi
printf '{"name":"t","packageManager":"pnpm@10.32.1","scripts":{"test":"vitest run","dev":"vite"}}' > package.json; mkdir node_modules
mkdir api; printf 'module t\n' > api/go.mod; printf 'package main\n' > api/main.go
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "several stacks: the root's stack has its block" "$SC_OUT" node test "test*ok — pnpm run --if-present test"
sc_expect "several stacks: the folder's stack has its own block" "$SC_OUT" "go in api/" test "test*ok — go test ./..."
sc_expect "several stacks: the folder's typecheck" "$SC_OUT" "go in api/" typecheck "typecheck*ok — go build ./..."
sc_expect "several stacks: go's start command" "$SC_OUT" "go in api/" start "start*ok — go run ."
SC_OUT="$(sc_status "$SC_NOPNPM")"
sc_expect "several stacks: go not on PATH is said in the folder's block" "$SC_OUT" "go in api/" test "test*not runnable — go is not installed*"
[ "$(printf '%s\n' "$SC_OUT" | sed -n '/^  Self-check/,/^  [A-RT-Z]/p' | grep -c .)" -le 9 ] \
  && ok "self-check: two stacks take at most nine lines (short enough for an agent session)" \
  || fail "self-check: two stacks take at most nine lines ($(printf '%s\n' "$SC_OUT" | sed -n '/^  Self-check/,/^  [A-RT-Z]/p' | grep -c .))"
# init says it too, and the machine-readable form counts the gaps
SC_INIT="$(PATH="$SC_NOPNPM" sh "$KIT_DIR/install.sh" 2>&1)"
case "$SC_INIT" in *"Self-check"*"node"*"test"*"pnpm is not installed"*"go in api/"*) ok "self-check: init lists it per stack";;
  *) fail "self-check: init lists it per stack ($(printf '%s\n' "$SC_INIT" | grep -A8 'Self-check' | tr '\n' '|'))";; esac
SC_PO="$(PATH="$SC_NOPNPM" sh "$KIT_DIR/scripts/status.sh" --porcelain 2>&1)"
case "$SC_PO" in *"selfcheck_gaps=6"*"selfcheck_open=node:.:test:broken node:.:typecheck:missing node:.:start:broken go:api:test:broken go:api:typecheck:broken go:api:start:broken"*) ok "self-check: status --porcelain counts and names the gaps";;
  *) fail "self-check: status --porcelain counts and names the gaps ($(printf '%s' "$SC_PO" | grep selfcheck | tr '\n' ' '))";; esac
SC_PO="$(PATH="$SC_PATH" sh "$KIT_DIR/scripts/status.sh" --porcelain 2>&1)"
case "$SC_PO" in *"selfcheck_gaps=1"*"selfcheck_open=node:.:typecheck:missing"*) ok "self-check: --porcelain with one gap";;
  *) fail "self-check: --porcelain with one gap ($(printf '%s' "$SC_PO" | grep selfcheck | tr '\n' ' '))";; esac
# A3 for the typecheck: an empty CHECK_TYPECHECK is not set up for go (its go build), still missing for node (none)
grep -v '^CHECK_TYPECHECK=' .slickrails/config.sh > "$WORK/sc-cfg"; printf 'CHECK_TYPECHECK=""\n' >> "$WORK/sc-cfg"; cat "$WORK/sc-cfg" > .slickrails/config.sh
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "an empty CHECK_TYPECHECK is not set up, with the command to add" "$SC_OUT" "go in api/" typecheck "typecheck*not set up — *CHECK_TYPECHECK*go build ./...*"
sc_expect "an empty CHECK_TYPECHECK leaves a stack without typecheck missing" "$SC_OUT" node typecheck "typecheck*missing*"
# Python: pytest that python3 cannot import is a dependency not installed
new_repo sc-py
touch requirements.txt; mkdir tests
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
printf '#!/bin/sh\nexit 1\n' > "$WORK/selfcheck-bin-py"; mkdir -p "$WORK/selfcheck-nopytest"; cp "$WORK/selfcheck-bin-py" "$WORK/selfcheck-nopytest/python3"; chmod +x "$WORK/selfcheck-nopytest/python3"
SC_OUT="$(sc_status "$WORK/selfcheck-nopytest:$SC_NOPNPM")"
sc_expect "Python: pytest not importable is not runnable, with the install hint" "$SC_OUT" python test "test*not runnable — pytest is not installed for python3 — install the dependencies*"
mkdir .venv
SC_OUT="$(sc_status "$WORK/selfcheck-nopytest:$SC_NOPNPM")"
sc_expect "Python: pytest not importable with a .venv/ says to activate it" "$SC_OUT" python test "test*not runnable — *activate the virtual environment (.venv/)*"
rmdir .venv
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "Python: pytest importable is ok" "$SC_OUT" python test "test*ok — python3 -m pytest -q"
sc_expect "Python without a start command: missing" "$SC_OUT" python start "start*missing*"
# A3 (decided 2026-12-03): an empty CHECK_TEST is no ok, whatever the adapter has: not set up, with the command, a gap
grep -v '^CHECK_TEST=' .slickrails/config.sh > "$WORK/sc-cfg"; printf 'CHECK_TEST=""\n' >> "$WORK/sc-cfg"; cat "$WORK/sc-cfg" > .slickrails/config.sh
SC_OUT="$(sc_status "$SC_PATH")"
sc_expect "an empty CHECK_TEST is not set up, with the command to add" "$SC_OUT" python test "test*not set up — *CHECK_TEST*python3 -m pytest -q*"
case "$(PATH="$SC_PATH" sh "$KIT_DIR/scripts/status.sh" --porcelain 2>&1)" in *"selfcheck_open="*"python:.:test:unset"*) ok "self-check: an empty CHECK_TEST counts as a gap in --porcelain";;
  *) fail "self-check: an empty CHECK_TEST counts as a gap in --porcelain";; esac
# A11 (external review): a recorded stack that gets a command later (Python without tests/ at init, tests/ now) is
# named with the command to add; config.sh stays as it is
kit17   # the section that builds it first may run in another part of the suite
new_repo sc-later
touch requirements.txt
sh "$K17/install.sh" >/dev/null 2>&1
mkdir tests; cp .slickrails/config.sh "$WORK/sc-cfg-before"
SC_OUT="$(PATH="$SC_PATH" sh "$K17/scripts/status.sh" 2>&1)"
case "$SC_OUT" in *"python"*"CHECK_TEST is empty"*"python3 -m pytest -q"*) ok "self-check: status names a command that a recorded stack has now (CHECK_TEST empty)";;
  *) fail "self-check: status names a command that a recorded stack has now ($(printf '%s\n' "$SC_OUT" | grep -A3 Stacks | tr '\n' '|'))";; esac
SC_INIT="$(PATH="$SC_PATH" sh "$K17/install.sh" 2>&1)"
cmp -s .slickrails/config.sh "$WORK/sc-cfg-before" && case "$SC_INIT" in *"CHECK_TEST is empty"*"python3 -m pytest -q"*) true;; *) false;; esac \
  && ok "self-check: init names it too and adds nothing by itself" \
  || fail "self-check: init names it too and adds nothing by itself ($(cfg_line CHECK_TEST); $(printf '%s\n' "$SC_INIT" | grep 'CHECK_TEST' | tr '\n' '|'))"
printf 'CHECK_TEST="python3 -m pytest -q"\n' >> .slickrails/config.sh
case "$(PATH="$SC_PATH" sh "$K17/scripts/status.sh" 2>&1)" in *"CHECK_TEST is empty"*) fail "self-check: no hint once CHECK_TEST is set";; *) ok "self-check: no hint once CHECK_TEST is set";; esac
# review: a value with quotes inside (a folder with a space) or a comment behind it is set, not empty
sc_set_test() { grep -v '^CHECK_TEST=' .slickrails/config.sh > "$WORK/sc-cfg"; printf '%s\n' "$1" >> "$WORK/sc-cfg"; cat "$WORK/sc-cfg" > .slickrails/config.sh; }
sc_set_test "CHECK_TEST=\"python3 -m pytest -q && (cd 'my web' && npm test)\""
case "$(PATH="$SC_PATH" sh "$K17/scripts/status.sh" 2>&1)" in *"CHECK_TEST is empty"*) fail "self-check: a CHECK_TEST with quotes inside counts as set";; *) ok "self-check: a CHECK_TEST with quotes inside counts as set";; esac
sc_set_test 'CHECK_TEST=""   # none yet'
case "$(PATH="$SC_PATH" sh "$K17/scripts/status.sh" 2>&1)" in *"CHECK_TEST is empty"*) ok "self-check: an empty CHECK_TEST with a comment behind it is empty";; *) fail "self-check: an empty CHECK_TEST with a comment behind it is empty";; esac
# review: looking for pytest runs no code of the repo (a pytest.py in it), as status runs none of a foreign clone
if command -v python3 >/dev/null 2>&1; then
  new_repo sc-foreign
  touch requirements.txt; mkdir tests
  printf 'open("%s/sc-ran-pytest", "w").close()\n' "$WORK" > pytest.py
  sh "$KIT_DIR/install.sh" >/dev/null 2>&1; rm -f "$WORK/sc-ran-pytest"
  sh "$KIT_DIR/scripts/status.sh" >/dev/null 2>&1; sh "$KIT_DIR/scripts/status.sh" --porcelain >/dev/null 2>&1
  [ ! -e "$WORK/sc-ran-pytest" ] && ok "self-check: a pytest.py in the repo is not run when status looks for pytest" \
    || fail "self-check: a pytest.py in the repo is not run when status looks for pytest"
  # R1: nor taken for pytest. The real python3 without site-packages (-S) has no pytest; the lookup from / must not
  # find the repo's pytest.py (without the `cd /` it would, as -c puts the current folder first on sys.path)
  mkdir -p "$WORK/selfcheck-pysite"
  printf '#!/bin/sh\nunset PYTHONPATH PYTHONHOME\nexec "%s" -S "$@"\n' "$(command -v python3)" > "$WORK/selfcheck-pysite/python3"
  chmod +x "$WORK/selfcheck-pysite/python3"
  SC_OUT="$(sc_status "$WORK/selfcheck-pysite:$SC_NOPNPM")"
  sc_expect "a pytest.py in the repo is not taken for pytest" "$SC_OUT" python test "test*not runnable — pytest is not installed*"
fi
cd "$KIT_DIR"

# ---- small fixes from the external review (SLI-324) ---------------------------------------------------------------
# A1: doctor (and status, which calls it) runs the guard and pre-commit probes only on the kit's own bytes; a cloned
# repo's edited copies are not executed, so `slickrails status` in a foreign clone runs none of its code
new_repo foreign-clone
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
git config core.hooksPath .githooks
printf '#!/bin/sh\ntouch "%s/ran-guard"\nexit 2\n' "$WORK" > .slickrails/bash-guard.sh
printf '#!/bin/sh\ntouch "%s/ran-precommit"\nexit 1\n' "$WORK" > .githooks/pre-commit
rm -f "$WORK/ran-guard" "$WORK/ran-precommit"
DOC_OUT="$(sh "$KIT_DIR/install.sh" doctor 2>&1)"
sh "$KIT_DIR/scripts/status.sh" >/dev/null 2>&1
[ ! -e "$WORK/ran-guard" ] && [ ! -e "$WORK/ran-precommit" ] \
  && ok "doctor/status: an edited guard or pre-commit in the checkout is not executed" \
  || fail "doctor/status: an edited guard or pre-commit in the checkout is not executed (ran: $(cd "$WORK" && echo ran-*))"
case "$DOC_OUT" in *"WARN     .slickrails/bash-guard.sh differs from the kit"*"not probed"*"WARN     .githooks/pre-commit differs from the kit"*"not probed"*)
  ok "doctor: says which edited file it did not probe";; *) fail "doctor: says which edited file it did not probe ($(printf '%s\n' "$DOC_OUT" | grep -iE 'guard|pre-commit' | tr '\n' ' '))";; esac
# A1, review: the probes still run on the kit's own bytes and still say PROBLEM when those bytes do not do their job.
# A copy of the kit whose templates are defused: what it installs is its own template, so doctor probes it.
KC="$WORK/kit-defused"; rm -rf "$KC"; mkdir -p "$KC"
( cd "$KIT_DIR" && tar cf - --exclude=./.git --exclude=./examples --exclude=./assets --exclude=./demo --exclude=./tests . ) | ( cd "$KC" && tar xf - )
kc_doctor() { # kc_doctor <guard body> <pre-commit body>: defused kit templates, a fresh install, doctor -> KC_OUT, KC_RC
  printf '#!/bin/sh\n%s\n' "$1" > "$KC/templates/bash-guard.sh"; printf '#!/bin/sh\n%s\n' "$2" > "$KC/templates/hooks/pre-commit"
  new_repo "kit-defused-$3"
  printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
  sh "$KC/install.sh" >/dev/null 2>&1; git config core.hooksPath .githooks
  KC_OUT="$(sh "$KC/install.sh" doctor 2>&1)"; KC_RC=$?
}
kc_doctor 'exit 0' 'exit 1' lets-through
case "$KC_OUT" in *"PROBLEM  Bash guard lets a --no-verify probe through"*) [ "$KC_RC" -ne 0 ] && ok "doctor: a kit guard that lets everything through is probed and a problem" || fail "doctor: a kit guard that lets everything through is a problem (exit 0)";;
  *) fail "doctor: a kit guard that lets everything through is probed and a problem";; esac
kc_doctor 'exit 2' 'exit 0' blocks-all
case "$KC_OUT" in *"PROBLEM  Bash guard blocks a harmless git status"*) ok "doctor: a kit guard that blocks everything is probed and a problem";; *) fail "doctor: a kit guard that blocks everything is probed and a problem";; esac
case "$KC_OUT" in *"PROBLEM  pre-commit lets a staged test key through"*) [ "$KC_RC" -ne 0 ] && ok "doctor: a kit pre-commit that lets a key through is probed and a problem" || fail "doctor: a kit pre-commit that lets a key through is a problem (exit 0)";;
  *) fail "doctor: a kit pre-commit that lets a key through is probed and a problem";; esac
case "$KC_OUT" in *"differs from the kit"*) fail "doctor: the defused kit's own files are not called different";; *) ok "doctor: the defused kit's own files are not called different";; esac

# A2: package.json is read as text, never loaded as a module: a package.json that is a symlink to a script runs nothing
new_repo node-pkg-symlink
printf 'require("fs").writeFileSync(%s, "x"); module.exports = { scripts: { test: "x" } }\n' "'$WORK/ran-pkg'" > evil.js
ln -s evil.js package.json; rm -f "$WORK/ran-pkg"
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ ! -e "$WORK/ran-pkg" ] && ok "node: a package.json symlinked to a script is not executed by the detection" \
  || fail "node: a package.json symlinked to a script is not executed by the detection"
# ...and a package.json that starts with a byte order mark (some Windows editors write one) is still read
new_repo node-pkg-bom
printf '\357\273\277{"name":"t","scripts":{"typecheck":"tsc","test":"vitest"}}' > package.json; : > yarn.lock
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
[ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST="yarn run test"' ] && ok "node: a package.json with a byte order mark is still read" \
  || fail "node: a package.json with a byte order mark is still read (got $(cfg_line CHECK_TEST))"
# B12: npm and pnpm get a test command only when a test script exists, like yarn and bun; otherwise CHECK_TEST stays
# empty and the existing warning names it (before, `npm test --if-present` passed without running anything)
for PM in npm pnpm; do
  new_repo "pm-$PM-typecheck-only"
  printf '{"name":"t","scripts":{"typecheck":"tsc --noEmit"}}' > package.json
  [ "$PM" = pnpm ] && : > pnpm-lock.yaml
  TO_OUT="$(sh "$KIT_DIR/install.sh" 2>&1)"
  [ "$(cfg_line CHECK_TEST)" = 'CHECK_TEST=""' ] && ok "pm: $PM with only a typecheck script gets an empty CHECK_TEST" \
    || fail "pm: $PM with only a typecheck script gets an empty CHECK_TEST (got $(cfg_line CHECK_TEST))"
  case "$TO_OUT" in *"CHECK_TEST"*"empty"*"checks nothing"*) ok "installer: ...and $PM warns about it at once";; *) fail "installer: ...and $PM warns about it at once";; esac
done

# B13: Python is detected by requirements*.txt or pyproject.toml; setup-python's pip cache and the audit must look for
# the same files (a repo with only requirements-dev.txt had a red CI: setup-python finds no requirements.txt to key on)
PY_CI="$KIT_DIR/templates/workflows/ci-stacks/python.yml"
awk '/actions\/setup-python@/,/^      - name: Install/' "$PY_CI" | grep -A2 'cache-dependency-path: |' | grep -q 'requirements\*.txt' \
  && awk '/actions\/setup-python@/,/^      - name: Install/' "$PY_CI" | grep -A2 'cache-dependency-path: |' | grep -q 'pyproject.toml' \
  && ok "python CI: the pip cache is keyed on requirements*.txt and pyproject.toml, like the detection" \
  || fail "python CI: the pip cache is keyed on requirements*.txt and pyproject.toml, like the detection"
SEC_T="$KIT_DIR/templates/workflows/security.yml"
grep -A1 'name: pip-audit' "$SEC_T" | grep -q "hashFiles('requirements\*.txt')" \
  && ok "security.yml: the pip-audit step runs for any requirements*.txt" || fail "security.yml: the pip-audit step runs for any requirements*.txt"
# the step's script, run with stand-ins for python and pip-audit: a repo with only requirements-dev.txt audits that file
new_repo py-audit-dev-only
: > requirements-dev.txt; mkdir -p tb
printf '#!/bin/sh\nexit 0\n' > tb/python; printf '#!/bin/sh\necho "$*" >> "%s/pip-audit.args"\n' "$WORK" > tb/pip-audit; chmod +x tb/*
awk '/name: pip-audit/ { f = 1 } f && /run: \|/ { r = 1; next } r && /^ *$/ { exit } r { sub(/^ +/, ""); print }' "$SEC_T" > audit-step.sh
rm -f "$WORK/pip-audit.args"
PATH="$PWD/tb:$PATH" bash -e audit-step.sh >/dev/null 2>&1; PA_RC=$?
[ "$PA_RC" -eq 0 ] && grep -q -- '-r requirements-dev.txt' "$WORK/pip-audit.args" 2>/dev/null \
  && ok "security.yml: with only requirements-dev.txt, pip-audit audits that file" \
  || fail "security.yml: with only requirements-dev.txt, pip-audit audits that file (exit $PA_RC: $(cat "$WORK/pip-audit.args" 2>/dev/null))"
# ...and a failing audit fails the step (the loop must not swallow it)
printf '#!/bin/sh\nexit 1\n' > tb/pip-audit
PATH="$PWD/tb:$PATH" bash -e audit-step.sh >/dev/null 2>&1 && fail "security.yml: a failing pip-audit fails the step" || ok "security.yml: a failing pip-audit fails the step"

# A9: `gate init` says "ready" only when a push to the `gate` remote really goes to the gate: a pushurl set by hand
# is removed, and a push URL git still rewrites elsewhere (url.<base>.pushInsteadOf) stops it with an error
gate_repo gate-pushurl-stale
git init -q --bare "$WORK/gate-elsewhere.git"
git config remote.gate.pushurl "$WORK/gate-elsewhere.git"
GI_OUT="$(sh "$GATE_SH" init 2>&1)"; GI_RC=$?
[ "$GI_RC" -eq 0 ] && [ "$(git remote get-url --push gate)" = "$(git remote get-url gate)" ] \
  && ok "gate init: a stale pushurl of the gate remote is replaced, pushes go to the gate" \
  || fail "gate init: a stale pushurl of the gate remote is replaced (exit $GI_RC, push URL $(git remote get-url --push gate))"
git config "url.$WORK/gate-elsewhere.git.pushInsteadOf" "$(git remote get-url gate)"
GI_OUT="$(sh "$GATE_SH" init 2>&1)"; GI_RC=$?
[ "$GI_RC" -ne 0 ] && case "$GI_OUT" in *ready*) false;; *"push URL"*) true;; *) false;; esac \
  && ok "gate init: a push URL rewritten elsewhere is an error, not 'ready'" \
  || fail "gate init: a push URL rewritten elsewhere is an error, not 'ready' (exit $GI_RC: $GI_OUT)"
# url.<base>.insteadOf rewrites the fetch URL as well: compared with each other they agree, the push still goes elsewhere
git config --unset "url.$WORK/gate-elsewhere.git.pushInsteadOf"
git config "url.$WORK/gate-elsewhere.git.insteadOf" "$(git config remote.gate.url)"
GI_OUT="$(sh "$GATE_SH" init 2>&1)"; GI_RC=$?
[ "$GI_RC" -ne 0 ] && case "$GI_OUT" in *ready*) false;; *"push URL"*) true;; *) false;; esac \
  && ok "gate init: a gate URL rewritten by insteadOf is an error, not 'ready'" \
  || fail "gate init: a gate URL rewritten by insteadOf is an error, not 'ready' (exit $GI_RC: $GI_OUT)"

# B11: the smoke workflow uses the project's package manager like Node's CI (it ran `npm ci` with an npm cache,
# so in a pnpm, yarn or bun repo the required `smoke` check was always red). Same detection and install steps as
# Node's CI for the root (without its stack label and working-directory), byte for byte; Playwright runs through the
# package manager.
SMOKE_T="$KIT_DIR/templates/workflows/smoke-playwright.yml"
# Node's CI built here again: the section that builds $NODE_CI may run in another part of the suite (SLICKRAILS_TESTS_SHARD)
SM_NODE_CI="$WORK/ci-node-smoke.yml"
( STACKS_DIR="$KIT_DIR/stacks"; . "$STACKS_DIR/lib.sh"; stacks_ci "node:." "$SM_NODE_CI" ) >/dev/null 2>&1
step_of() { # step_of <workflow> <step name> -> the step from its name line up to the next step
  awk -v n="      - name: $2" '$0 == n { f = 1; print; next } f && /^      - / { exit } f { print }' "$1"
}
for SM_STEP in "Detect package manager" "Install"; do
  [ -n "$(step_of "$SMOKE_T" "$SM_STEP")" ] \
    && [ "$(step_of "$SMOKE_T" "$SM_STEP")" = "$(step_of "$SM_NODE_CI" "$SM_STEP (node)" | sed '1s/ (node)$//; /^        working-directory: \.$/d')" ] \
    && ok "smoke-playwright.yml: the '$SM_STEP' step is the one of Node's CI" \
    || fail "smoke-playwright.yml: the '$SM_STEP' step is the one of Node's CI"
done
grep -Eq 'cache: npm|^ *run: npm ci' "$SMOKE_T" && fail "smoke-playwright.yml: no npm cache or npm ci for every repo" \
  || ok "smoke-playwright.yml: no npm cache or npm ci for every repo"
# the browser install and the test run, taken out of the template and run with stand-ins for npx, pnpm, yarn, bunx
step_of "$SMOKE_T" "Install Playwright Browsers" | awk '/^        run: \|/ { r = 1; next } r { sub(/^          /, ""); print }' > "$WORK/sm-browsers.sh"
SM_RUN="$(step_of "$SMOKE_T" "Smoke tests" | sed -n 's/^        run: //p')"
mkdir -p "$WORK/sm-bin"
for SM_T in npx pnpm yarn bunx npm; do printf '#!/bin/sh\necho "%s $*" >> "%s/sm-calls"\n' "$SM_T" "$WORK" > "$WORK/sm-bin/$SM_T"; chmod +x "$WORK/sm-bin/$SM_T"; done
SM_BAD=""
for SM_PAIR in "npm:npx playwright" "pnpm:pnpm exec playwright" "yarn:yarn playwright" "bun:bunx playwright"; do
  SM_PM="${SM_PAIR%%:*}"; SM_WANT="${SM_PAIR#*:}"
  : > "$WORK/sm-calls"; : > "$WORK/sm-env"
  ( export PATH="$WORK/sm-bin:$PATH" PM="$SM_PM" GITHUB_ENV="$WORK/sm-env"
    bash -e "$WORK/sm-browsers.sh" && while IFS='=' read -r K V; do export "$K=$V"; done < "$WORK/sm-env" && bash -ec "$SM_RUN" ) >/dev/null 2>&1 || SM_BAD="$SM_BAD $SM_PM:failed"
  [ "$(cat "$WORK/sm-calls")" = "$SM_WANT install --with-deps chromium
$SM_WANT test --project=chromium" ] || SM_BAD="$SM_BAD $SM_PM:$(tr '\n' ';' < "$WORK/sm-calls")"
done
[ -z "$SM_BAD" ] && ok "smoke-playwright.yml: Playwright is installed and run through npm, pnpm, yarn or bun" \
  || fail "smoke-playwright.yml: Playwright is installed and run through npm, pnpm, yarn or bun (wrong:$SM_BAD)"

# ---- doctor: hooks chained through .git/hooks without core.hooksPath (SLI-330) --------------------------------------
# lefthook, pre-commit and others write to git's default hook folder and leave core.hooksPath empty; init leaves it so
# and names the chaining line. doctor must then read that folder, not call the empty core.hooksPath a problem.
new_repo doctor-githooks
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
DG_DIR="$(git rev-parse --git-path hooks)"; mkdir -p "$DG_DIR"
printf '#!/bin/sh\necho lefthook-own\n' > "$DG_DIR/pre-commit"; chmod +x "$DG_DIR/pre-commit"
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
DG_HP="$(git config core.hooksPath)"
for H in pre-commit commit-msg pre-push post-merge; do
  printf '#!/bin/sh\necho lefthook-own\nsh .githooks/%s "$@"\n' "$H" > "$DG_DIR/$H"; chmod +x "$DG_DIR/$H"; done
DOC_OUT="$(CI='' sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
DOC_HP_LINE="$(printf '%s\n' "$DOC_OUT" | grep -i 'hook folder\|core.hooksPath' | head -1)"
[ -z "$DG_HP" ] && [ "$DOC_RC" -eq 0 ] && case "$DOC_HP_LINE" in *PROBLEM*) false;; *"ok "*chained*) true;; *) false;; esac \
  && ok "doctor: all four hooks chained through .git/hooks (core.hooksPath empty) is ok, not a problem" \
  || fail "doctor: all four hooks chained through .git/hooks (core.hooksPath empty) is ok, not a problem (hooksPath '$DG_HP', exit $DOC_RC: $DOC_HP_LINE)"
# run from a subfolder: the hook folder is found from the repo root, not from where doctor is called
mkdir -p sub; cd sub
DOC_OUT="$(CI='' sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
cd "$WORK/doctor-githooks"
DOC_HP_LINE="$(printf '%s\n' "$DOC_OUT" | grep -i 'hook folder\|core.hooksPath' | head -1)"
[ "$DOC_RC" -eq 0 ] && case "$DOC_HP_LINE" in *PROBLEM*) false;; *"ok "*chained*) true;; *) false;; esac \
  && ok "doctor: run from a subfolder, all four hooks chained through .git/hooks are ok (exit 0)" \
  || fail "doctor: run from a subfolder, all four hooks chained through .git/hooks are ok (exit $DOC_RC: $DOC_HP_LINE)"
# half chained (pre-commit only): a problem that names the three missing hooks, like for Husky
for H in commit-msg pre-push post-merge; do printf '#!/bin/sh\necho lefthook-own\n' > "$DG_DIR/$H"; done
DOC_OUT="$(CI='' sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
DOC_HP_LINE="$(printf '%s\n' "$DOC_OUT" | grep 'PROBLEM' | grep -i 'hook folder\|core.hooksPath' | head -1)"
[ "$DOC_RC" -ne 0 ] && case "$DOC_HP_LINE" in *"NOT chained"*commit-msg*pre-push*post-merge*) case "$DOC_HP_LINE" in *"NOT chained: pre-commit"*|*", pre-commit"*) false;; *) true;; esac;; *) false;; esac \
  && ok "doctor: half chained through .git/hooks is a problem that names the missing hooks (commit-msg, pre-push, post-merge)" \
  || fail "doctor: half chained through .git/hooks is a problem that names the missing hooks (exit $DOC_RC: $DOC_HP_LINE)"
# in CI too (decided in review): another tool's hooks that are not fully chained are a problem, as for a foreign
# core.hooksPath — only an empty hook setup is downgraded to a warning there
DOC_OUT="$(CI=true sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
DOC_HP_LINE="$(printf '%s\n' "$DOC_OUT" | grep -i 'hook folder\|core.hooksPath' | head -1)"
[ "$DOC_RC" -eq 1 ] && case "$DOC_HP_LINE" in *"PROBLEM"*"NOT chained"*) true;; *) false;; esac \
  && ok "doctor: in CI, half chained through .git/hooks is still a problem (exit 1), not a warning" \
  || fail "doctor: in CI, half chained through .git/hooks is still a problem (exit $DOC_RC: $DOC_HP_LINE)"
# not chained at all: the other tool's hooks only — a problem that names all four
printf '#!/bin/sh\necho lefthook-own\n' > "$DG_DIR/pre-commit"
DOC_OUT="$(CI='' sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
DOC_HP_LINE="$(printf '%s\n' "$DOC_OUT" | grep 'PROBLEM' | grep -i 'hook folder\|core.hooksPath' | head -1)"
[ "$DOC_RC" -ne 0 ] && case "$DOC_HP_LINE" in *"NOT chained: pre-commit, commit-msg, pre-push, post-merge"*) true;; *) false;; esac \
  && ok "doctor: another tool's hooks in .git/hooks without any chaining is a problem that names all four hooks" \
  || fail "doctor: another tool's hooks in .git/hooks without any chaining is a problem that names all four hooks (exit $DOC_RC: $DOC_HP_LINE)"
# a comment that mentions .githooks in every hook is no call
for H in pre-commit commit-msg pre-push post-merge; do printf '#!/bin/sh\n# TODO: sh .githooks/%s "$@"\n' "$H" > "$DG_DIR/$H"; done
DOC_OUT="$(CI='' sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
DOC_HP_LINE="$(printf '%s\n' "$DOC_OUT" | grep 'PROBLEM' | grep -i 'hook folder\|core.hooksPath' | head -1)"
[ "$DOC_RC" -ne 0 ] && case "$DOC_HP_LINE" in *"NOT chained: pre-commit, commit-msg, pre-push, post-merge"*) true;; *) false;; esac \
  && ok "doctor: a comment in .git/hooks that mentions .githooks does not count as chained" \
  || fail "doctor: a comment in .git/hooks that mentions .githooks does not count as chained (exit $DOC_RC: $DOC_HP_LINE)"
# only git's *.sample files (no other tool) and no core.hooksPath: still the problem it always was
for H in pre-commit commit-msg pre-push post-merge; do rm -f "${DG_DIR:?}/$H"; done
printf '#!/bin/sh\nsh .githooks/pre-commit\n' > "$DG_DIR/pre-commit.sample"; chmod +x "$DG_DIR/pre-commit.sample"
DOC_OUT="$(CI='' sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
[ "$DOC_RC" -ne 0 ] && printf '%s\n' "$DOC_OUT" | grep -q 'PROBLEM  core.hooksPath is not set' \
  && ok "doctor: no core.hooksPath and no hooks of another tool in .git/hooks (only *.sample) stays a problem" \
  || fail "doctor: no core.hooksPath and no hooks of another tool in .git/hooks (only *.sample) stays a problem (exit $DOC_RC: $(printf '%s\n' "$DOC_OUT" | grep -i 'hook' | head -2 | tr '\n' ' '))"
# a pre-commit that is not executable is not run by git, even if it calls .githooks: no other tool's hook, old problem
# (no #! line: Git Bash counts a file with one as executable whatever its mode)
printf 'sh .githooks/pre-commit "$@"\n' > "$DG_DIR/pre-commit"; chmod 644 "$DG_DIR/pre-commit"
DOC_OUT="$(CI='' sh "$KIT_DIR/install.sh" doctor 2>&1)"; DOC_RC=$?
[ "$DOC_RC" -ne 0 ] && printf '%s\n' "$DOC_OUT" | grep -q 'PROBLEM  core.hooksPath is not set' \
  && ok "doctor: a hook in .git/hooks that is not executable does not count; no core.hooksPath stays a problem" \
  || fail "doctor: a hook in .git/hooks that is not executable does not count (exit $DOC_RC: $(printf '%s\n' "$DOC_OUT" | grep -i 'hook' | head -2 | tr '\n' ' '))"

# ---- doctor: hooks and config from a foreign checkout (SLI-338) -----------------------------------------------
new_repo doctor-foreign-src
printf '{"name":"t","scripts":{"test":"node -e 1"}}' > package.json
sh "$KIT_DIR/install.sh" >/dev/null 2>&1
printf '#!/bin/sh\nexit 0\n' > .githooks/post-checkout
chmod +x .githooks/post-checkout
git add -A && git -c core.hooksPath=/dev/null commit -qm install
git branch -M trunk
git checkout -qb foreign
printf '#!/bin/sh\ntouch checkout-marker\n' > .githooks/post-checkout
git add .githooks/post-checkout && git -c core.hooksPath=/dev/null commit -qm 'change post-checkout'
git checkout -q trunk
git clone -q -o origin -c core.autocrlf=false "$WORK/doctor-foreign-src" "$WORK/doctor-foreign"
cd "$WORK/doctor-foreign"
git config core.hooksPath .githooks

foreign_doctor() {
  DOC_OUT="$(env CI='' "$@" sh "$KIT_DIR/bin/slickrails" doctor 2>&1)"; DOC_RC=$?
  DOC_DIFF="$(printf '%s\n' "$DOC_OUT" | grep 'hooks of this checkout run')"
  DOC_COMPARE_ERRORS="$(printf '%s\n' "$DOC_OUT" | grep -c 'WARN     Checkout comparison could not run')"
}
foreign_doctor
[ "$DOC_RC" -eq 0 ] && [ -z "$DOC_DIFF" ] && [ "$DOC_COMPARE_ERRORS" -eq 0 ] \
  && ok "doctor: equal to default, no checkout warning (exit 0)" \
  || fail "doctor: equal to default, expected no checkout warning (exit $DOC_RC: $DOC_DIFF)"

git checkout -q foreign && [ -f checkout-marker ] \
  && ok "foreign checkout: the incoming post-checkout hook runs" \
  || fail "foreign checkout: expected the incoming post-checkout hook to run"
git checkout -q trunk
rm -f checkout-marker
git -c core.hooksPath=/dev/null checkout -q foreign && [ ! -e checkout-marker ] \
  && ok "foreign checkout: the per-command override suppresses post-checkout" \
  || fail "foreign checkout: expected the per-command override to suppress post-checkout"
foreign_doctor
[ "$DOC_RC" -eq 0 ] && case "$DOC_DIFF" in
  *WARN*".githooks/post-checkout differs from origin/trunk"*"git -c core.hooksPath=/dev/null"*) true;; *) false;; esac \
  && ok "doctor: names the changed hook, remote default and review command (exit 0)" \
  || fail "doctor: expected changed hook, remote default and review command (exit $DOC_RC: $DOC_DIFF)"

git config core.hooksPath .missing-hook-manager
foreign_doctor
[ "$DOC_RC" -eq 1 ] && [ -n "$DOC_DIFF" ] && printf '%s\n' "$DOC_OUT" | grep -q 'PROBLEM  core.hooksPath' \
  && ok "doctor: changed hook warning preserves an unrelated exit 1" \
  || fail "doctor: expected changed hook warning and unrelated exit 1 (exit $DOC_RC: $DOC_DIFF)"
git config core.hooksPath .githooks

printf '#!/bin/sh\ntouch "%s/foreign-fsmonitor-ran"\nprintf "test-token\\0"\n' "$WORK" > "$WORK/foreign-fsmonitor"
printf '#!/bin/sh\ntouch "%s/foreign-filter-ran"\ncat\n' "$WORK" > "$WORK/foreign-clean"
chmod +x "$WORK/foreign-fsmonitor" "$WORK/foreign-clean"
printf '.githooks/post-checkout filter=foreign-doctor\n' > .gitattributes
# Change the size so a worktree diff must read the hook, even with a warm index.
printf '# local change forces a content comparison\n' >> .githooks/post-checkout
git config core.fsmonitor "$WORK/foreign-fsmonitor"
git config filter.foreign-doctor.clean "sh '$WORK/foreign-clean'"
foreign_doctor
[ ! -e "$WORK/foreign-fsmonitor-ran" ] \
  && ok "doctor: foreign checkout comparison skips the configured fsmonitor" \
  || fail "doctor: foreign checkout comparison ran the configured fsmonitor"
[ ! -e "$WORK/foreign-filter-ran" ] \
  && ok "doctor: foreign checkout comparison skips the configured clean filter" \
  || fail "doctor: foreign checkout comparison ran the configured clean filter"
[ "$DOC_RC" -eq 0 ] && case "$DOC_DIFF" in *".githooks/post-checkout differs from origin/trunk"*) true;; *) false;; esac \
  && ok "doctor: changed hook is reported with fsmonitor and a clean filter configured" \
  || fail "doctor: expected changed hook with fsmonitor and a clean filter configured (exit $DOC_RC: $DOC_DIFF)"
# Control: clear the markers so this proves both fixture programs can run.
rm -f "$WORK/foreign-fsmonitor-ran" "$WORK/foreign-filter-ran"
git ls-files --others -- .githooks .slickrails/config.sh >/dev/null 2>&1
git -c core.fsmonitor=false diff --name-only -- .githooks/post-checkout >/dev/null 2>&1
[ -f "$WORK/foreign-fsmonitor-ran" ] && [ -f "$WORK/foreign-filter-ran" ] \
  && ok "doctor: direct Git commands trigger both fixture programs" \
  || fail "doctor: direct Git commands did not trigger both fixture programs"
git config --unset core.fsmonitor
git config --remove-section filter.foreign-doctor
rm -f .gitattributes
git -c core.hooksPath=/dev/null checkout -- .githooks/post-checkout
git checkout -q trunk

printf '#!/bin/sh\nexit 0\n' > '.githooks/new hook'
foreign_doctor
[ "$DOC_RC" -eq 0 ] && case "$DOC_DIFF" in *".githooks/new hook"*"differs from origin/trunk"*) true;; *) false;; esac \
  && ok "doctor: names an untracked hook (exit 0)" \
  || fail "doctor: expected untracked hook warning (exit $DOC_RC: $DOC_DIFF)"
rm -f '.githooks/new hook'

mv .slickrails/config.sh "$WORK/foreign-config"
foreign_doctor
[ "$DOC_RC" -eq 0 ] && case "$DOC_DIFF" in *".slickrails/config.sh differs from origin/trunk"*) true;; *) false;; esac \
  && ok "doctor: names a deleted config (exit 0)" \
  || fail "doctor: expected deleted config warning (exit $DOC_RC: $DOC_DIFF)"
mv "$WORK/foreign-config" .slickrails/config.sh

FOREIGN_TREE="$(git rev-parse 'refs/remotes/origin/trunk^{tree}')"
FOREIGN_TREE_PREFIX="${FOREIGN_TREE%"${FOREIGN_TREE#??}"}"
FOREIGN_TREE_FILE="$(git rev-parse --git-path "objects/$FOREIGN_TREE_PREFIX/${FOREIGN_TREE#??}")"
if mv "$FOREIGN_TREE_FILE" "$WORK/foreign-tree"; then
  foreign_doctor
  [ "$DOC_RC" -eq 0 ] && [ -z "$DOC_DIFF" ] && [ "$DOC_COMPARE_ERRORS" -eq 1 ] \
    && ok "doctor: reports a missing baseline tree once (exit 0)" \
    || fail "doctor: expected one comparison failure warning for a missing baseline tree (exit $DOC_RC)"

  # A partial clone may try to fetch the missing tree on Git older than 2.45.
  printf '#!/bin/sh\ntouch "%s/foreign-ssh-ran"\nexit 1\n' "$WORK" > "$WORK/foreign-ssh"
  git config core.sshCommand "sh '$WORK/foreign-ssh'"
  git config remote.origin.promisor true
  FOREIGN_ORIGIN="$(git remote get-url origin)"
  git remote set-url origin ssh://localhost/unused
  # Allow the stub transport here so the suite's default policy cannot mask a regression.
  foreign_doctor GIT_ALLOW_PROTOCOL=ssh
  [ "$DOC_RC" -eq 0 ] && [ -z "$DOC_DIFF" ] && [ "$DOC_COMPARE_ERRORS" -eq 1 ] && [ ! -e "$WORK/foreign-ssh-ran" ] \
    && ok "doctor: missing promisor tree warns once without starting SSH (exit 0)" \
    || fail "doctor: expected one comparison warning, exit 0 and no SSH marker (exit $DOC_RC)"
  git remote set-url origin "$FOREIGN_ORIGIN"
  git config --unset remote.origin.promisor
  git config --unset core.sshCommand
  mv "$WORK/foreign-tree" "$FOREIGN_TREE_FILE"
else
  fail "doctor: could not set up a missing baseline tree"
fi

# Drop origin/HEAD and use the main/master fallback. Keep a separate config-only difference.
git update-ref refs/remotes/origin/master HEAD
git update-ref refs/remotes/origin/main HEAD
git remote set-head origin --delete
printf '\n# local config change\n' >> .slickrails/config.sh
for FOREIGN_DEFAULT in main master; do
  foreign_doctor
  [ "$DOC_RC" -eq 0 ] && case "$DOC_DIFF" in
    *WARN*".slickrails/config.sh differs from origin/$FOREIGN_DEFAULT"*) true;; *) false;; esac \
    && ok "doctor: names the changed config with the $FOREIGN_DEFAULT fallback (exit 0)" \
    || fail "doctor: expected changed config with the $FOREIGN_DEFAULT fallback (exit $DOC_RC: $DOC_DIFF)"
  git update-ref -d "refs/remotes/origin/$FOREIGN_DEFAULT"
done
foreign_doctor
[ "$DOC_RC" -eq 0 ] && [ -z "$DOC_DIFF" ] && [ "$DOC_COMPARE_ERRORS" -eq 0 ] \
  && ok "doctor: no default ref, no checkout warning (exit 0)" \
  || fail "doctor: no default ref, expected no checkout warning (exit $DOC_RC: $DOC_DIFF)"

git branch main
git remote remove origin
foreign_doctor
[ "$DOC_RC" -eq 0 ] && [ -z "$DOC_DIFF" ] && [ "$DOC_COMPARE_ERRORS" -eq 0 ] \
  && ok "doctor: no remote, no checkout warning even with a local main (exit 0)" \
  || fail "doctor: no remote, expected no checkout warning (exit $DOC_RC: $DOC_DIFF)"

# ---- review environment and hook edges: the review's base and limits, the gate, commit -v, the hooks' PATH ---------
RE_ZERO=0000000000000000000000000000000000000000
RE_STUB="$WORK/re-stub"; mkdir -p "$RE_STUB"
re_claude() { # <shell line run after the input is read>: a claude stub that keeps the review input in $WORK/re-input
  printf '#!/bin/sh\ncat > "%s/re-input"\n%s\n' "$WORK" "$1" > "$RE_STUB/claude"; chmod +x "$RE_STUB/claude"
}
re_repo() { # <name> [config lines...]: kit installed, AI review on, bare origin, base pushed to main
  RE_NAME="$1"; shift
  new_repo "$RE_NAME"; git branch -M main 2>/dev/null
  sh "$KIT_DIR/install.sh" --review off >/dev/null 2>&1
  printf 'CHECK_TYPECHECK=""\nCHECK_TEST="true"\nCHECK_LINT_STAGED=""\nCHECK_PREPUSH_REVIEW="1"\n' > .slickrails/config.sh
  for L in "$@"; do printf '%s\n' "$L" >> .slickrails/config.sh; done
  git add -A >/dev/null 2>&1; git commit -qm base --no-verify
  git init -q --bare "$WORK/$RE_NAME-origin.git"; git remote add origin "$WORK/$RE_NAME-origin.git"
  git push -q --no-verify -u origin main >/dev/null 2>&1
}
re_prepush() { # <stdin lines> [ENV=value...]: the installed pre-push as git runs it -> RE_OUT, RE_RC
  RE_IN="$1"; shift
  RE_OUT="$(printf '%s\n' "$RE_IN" | env PATH="$RE_STUB:$SUITE_PATH" REVIEW_CLI=claude "$@" sh .githooks/pre-push origin "$WORK/none.git" 2>&1)"; RE_RC=$?
}
re_review() { # [ENV=value...]: ai-review.sh alone, against main -> RE_OUT, RE_RC
  RE_OUT="$(env PATH="$RE_STUB:$SUITE_PATH" REVIEW_CLI=claude SLICKRAILS_REVIEW_BASE=main "$@" sh .slickrails/ai-review.sh 2>&1)"; RE_RC=$?
}
re_tail() { printf '%s' "$RE_OUT" | tail -3 | tr '\n' ' '; }

# SLICKRAILS_REVIEW_BASE is how a caller hands in the base; inherited from the pusher's environment on a new branch, HEAD
# made the diff empty and the push "nothing to review"
re_repo re-base
git checkout -q -b feat; printf 'x\n' > feat.txt; git add feat.txt; git commit -qm feat --no-verify
re_claude 'echo "VERDICT: FAIL"'
re_prepush "refs/heads/feat $(git rev-parse HEAD) refs/heads/feat $RE_ZERO" SLICKRAILS_REVIEW_BASE=HEAD
[ "$RE_RC" -eq 1 ] && case "$RE_OUT" in *"FAIL — findings"*) true;; *) false;; esac \
  && ok "review env: SLICKRAILS_REVIEW_BASE=HEAD from the environment does not empty the review of a new branch" \
  || fail "review env: SLICKRAILS_REVIEW_BASE=HEAD from the environment does not empty the review of a new branch (exit $RE_RC: $(re_tail))"
re_claude 'echo "VERDICT: PASS"'
re_prepush "refs/heads/feat $(git rev-parse HEAD) refs/heads/feat $RE_ZERO"
[ "$RE_RC" -eq 0 ] && case "$RE_OUT" in *"All green"*) true;; *) false;; esac \
  && ok "review env: ...while the same new branch without it is reviewed and goes out" \
  || fail "review env: ...while the same new branch without it is reviewed and goes out (exit $RE_RC: $(re_tail))"
# no temp dir for the review: an error like any other, so REVIEW_ON_ERROR=block stops the push
cp .slickrails/config.sh "$WORK/re-config.bak"; printf 'REVIEW_ON_ERROR="block"\n' >> .slickrails/config.sh
re_review TMPDIR="$WORK/re-no-such-dir"
[ "$RE_RC" -eq 1 ] && case "$RE_OUT" in *"Blocked (REVIEW_ON_ERROR=block)"*) true;; *) false;; esac \
  && ok "review env: no temp dir for the review is blocked with REVIEW_ON_ERROR=block" \
  || fail "review env: no temp dir for the review is blocked with REVIEW_ON_ERROR=block (exit $RE_RC: $(re_tail))"
cp "$WORK/re-config.bak" .slickrails/config.sh
re_review TMPDIR="$WORK/re-no-such-dir"
[ "$RE_RC" -eq 3 ] && case "$RE_OUT" in *"NOT a pass"*) true;; *) false;; esac \
  && ok "review env: ...and with warn it is 'not reviewed', never a pass" \
  || fail "review env: ...and with warn it is 'not reviewed', never a pass (exit $RE_RC: $(re_tail))"
# REVIEW_TIMEOUT=0 killed the reviewer at once: every review turned into "not reviewed", a FAIL into a push
re_claude 'sleep 1; echo "VERDICT: FAIL"'
re_review REVIEW_TIMEOUT=0
[ "$RE_RC" -eq 1 ] && case "$RE_OUT" in *"FAIL — findings"*) true;; *) false;; esac \
  && ok "review env: REVIEW_TIMEOUT=0 is no deadline of zero seconds, the review still runs" \
  || fail "review env: REVIEW_TIMEOUT=0 is no deadline of zero seconds, the review still runs (exit $RE_RC: $(re_tail))"

# after a rebase the remote's old tip is no ancestor of HEAD: the base is the fork point of that tip and HEAD, so the
# review sees everything the branch gains, what main gained since included (complete before quiet)
re_repo re-rebase
git checkout -q -b feat; printf 'f\n' > feat-only.txt; git add feat-only.txt; git commit -qm feat --no-verify
git push -q --no-verify -u origin feat >/dev/null 2>&1; RE_OLD="$(git rev-parse HEAD)"
git checkout -q main; printf 'm\n' > main-only.txt; git add main-only.txt; git commit -qm main-moves --no-verify
git push -q --no-verify origin main >/dev/null 2>&1
git checkout -q feat; git rebase -q main >/dev/null 2>&1
re_claude 'echo "VERDICT: PASS"'; : > "$WORK/re-input"
re_prepush "refs/heads/feat $(git rev-parse HEAD) refs/heads/feat $RE_OLD"
[ "$RE_RC" -eq 0 ] && grep -q 'feat-only.txt' "$WORK/re-input" && grep -q 'main-only.txt' "$WORK/re-input" \
  && ok "review base: after a rebase the review sees all the branch gains, what main gained since included" \
  || fail "review base: after a rebase the review sees all the branch gains, what main gained since included (exit $RE_RC; main-only.txt in the input: $(grep -c 'main-only.txt' "$WORK/re-input"))"
# several branch targets in one push: one review base cannot show what each of them gets, so with the AI review on,
# targets with different bases are blocked ("one at a time"); the same base, or the review off, goes out as before
re_repo re-multi
RE_B="$(git rev-parse HEAD)"
git checkout -q -b work; printf 'e\n' > early.txt; git add early.txt; git commit -qm early --no-verify
git push -q --no-verify origin HEAD:refs/heads/rb >/dev/null 2>&1; RE_C1="$(git rev-parse HEAD)"
printf 'l\n' > late.txt; git add late.txt; git commit -qm late --no-verify
re_claude 'echo "VERDICT: PASS"'
re_prepush "refs/heads/work $(git rev-parse HEAD) refs/heads/ra $RE_B
refs/heads/work $(git rev-parse HEAD) refs/heads/rb $RE_C1"
[ "$RE_RC" -eq 1 ] && case "$RE_OUT" in *"one at a time"*) true;; *) false;; esac \
  && ok "review base: a push to two branches with different bases is blocked: push them one at a time" \
  || fail "review base: a push to two branches with different bases is blocked: push them one at a time (exit $RE_RC: $(re_tail))"
git push -q --no-verify origin HEAD:refs/heads/rc HEAD:refs/heads/rd >/dev/null 2>&1
printf 'n\n' > next.txt; git add next.txt; git commit -qm next --no-verify
re_claude 'echo "VERDICT: PASS"'; : > "$WORK/re-input"
re_prepush "refs/heads/work $(git rev-parse HEAD) refs/heads/rc $(git rev-parse HEAD~1)
refs/heads/work $(git rev-parse HEAD) refs/heads/rd $(git rev-parse HEAD~1)"
[ "$RE_RC" -eq 0 ] && grep -q 'next.txt' "$WORK/re-input" \
  && ok "review base: a push to two branches at the same tip is reviewed once and goes out" \
  || fail "review base: a push to two branches at the same tip is reviewed once and goes out (exit $RE_RC: $(re_tail))"
re_prepush "refs/heads/work $(git rev-parse HEAD) refs/heads/rn $RE_ZERO
refs/heads/work $(git rev-parse HEAD) refs/heads/rc $(git rev-parse HEAD~1)"
[ "$RE_RC" -eq 1 ] && case "$RE_OUT" in *"one at a time"*) true;; *) false;; esac \
  && ok "review base: a new branch and an existing one in the same push are blocked: push them one at a time" \
  || fail "review base: a new branch and an existing one in the same push are blocked: push them one at a time (exit $RE_RC: $(re_tail))"
# a check added on one target and taken back by HEAD: reviewed against the other target's older base, the removal of
# the check was invisible (an empty diff for it)
re_repo re-split
RE_A="$(git rev-parse HEAD)"
git checkout -q -b guard; printf 'exit 1\n' > check.sh; git add check.sh; git commit -qm add-check --no-verify
git push -q --no-verify origin HEAD:refs/heads/tb >/dev/null 2>&1; RE_TB="$(git rev-parse HEAD)"
git rm -q check.sh; git commit -qm drop-check --no-verify
re_claude 'echo "VERDICT: PASS"'
re_prepush "refs/heads/guard $(git rev-parse HEAD) refs/heads/ta $RE_A
refs/heads/guard $(git rev-parse HEAD) refs/heads/tb $RE_TB"
[ "$RE_RC" -eq 1 ] && case "$RE_OUT" in *"one at a time"*) true;; *) false;; esac \
  && ok "review base: a push that takes back a check one target has, to two targets, is blocked (one at a time)" \
  || fail "review base: a push that takes back a check one target has, to two targets, is blocked (one at a time) (exit $RE_RC: $(re_tail))"
# without the AI review there is no base to share: the same push to two branches goes out
re_repo re-split-off 'CHECK_PREPUSH_REVIEW="0"'
RE_A="$(git rev-parse HEAD)"
git checkout -q -b guard; printf 'exit 1\n' > check.sh; git add check.sh; git commit -qm add-check --no-verify
git push -q --no-verify origin HEAD:refs/heads/tb >/dev/null 2>&1; RE_TB="$(git rev-parse HEAD)"
git rm -q check.sh; git commit -qm drop-check --no-verify
re_prepush "refs/heads/guard $(git rev-parse HEAD) refs/heads/ta $RE_A
refs/heads/guard $(git rev-parse HEAD) refs/heads/tb $RE_TB"
[ "$RE_RC" -eq 0 ] \
  && ok "review base: ...without the AI review the same push to two branches goes out" \
  || fail "review base: ...without the AI review the same push to two branches goes out (exit $RE_RC: $(re_tail))"
# a force push onto a branch whose tip HEAD does not build on (a release branch that went its own way), while HEAD
# equals its own upstream: the fork point is the base, not "nothing to review"
re_repo re-release
git checkout -q -b release; printf 'r\n' > rel.txt; git add rel.txt; git commit -qm rel --no-verify
git push -q --no-verify origin release >/dev/null 2>&1; RE_REL="$(git rev-parse HEAD)"
git checkout -q -b dev main; printf 'd\n' > dev.txt; git add dev.txt; git commit -qm dev --no-verify
git push -q --no-verify -u origin dev >/dev/null 2>&1
re_claude 'echo "VERDICT: PASS"'; : > "$WORK/re-input"
re_prepush "refs/heads/dev $(git rev-parse HEAD) refs/heads/release $RE_REL"
[ "$RE_RC" -eq 0 ] && grep -q 'dev.txt' "$WORK/re-input" \
  && ok "review base: a force push onto a diverged branch is reviewed against the fork point, not skipped" \
  || fail "review base: a force push onto a diverged branch is reviewed against the fork point, not skipped (exit $RE_RC: $(re_tail))"
# the same force push from the default branch itself (HEAD = main = its upstream): main as the base is HEAD, an empty diff
git checkout -q main; printf 'l\n' > main-late.txt; git add main-late.txt; git commit -qm main-late --no-verify
git push -q --no-verify origin main >/dev/null 2>&1
re_claude 'echo "VERDICT: PASS"'; : > "$WORK/re-input"
re_prepush "refs/heads/main $(git rev-parse HEAD) refs/heads/release $RE_REL"
[ "$RE_RC" -eq 0 ] && grep -q 'main-late.txt' "$WORK/re-input" \
  && ok "review base: a force push of the default branch itself onto a diverged branch is reviewed, not empty" \
  || fail "review base: a force push of the default branch itself onto a diverged branch is reviewed, not empty (exit $RE_RC; main-late.txt in the input: $(grep -c 'main-late.txt' "$WORK/re-input"))"
# a branch on the newer main, force pushed onto the release branch that forked before main gained main-late.txt: the
# release branch gets that file too, so the review shows it (the default branch as base left it out)
git checkout -q -b dev2 main; printf 'e\n' > dev2.txt; git add dev2.txt; git commit -qm dev2 --no-verify
git push -q --no-verify -u origin dev2 >/dev/null 2>&1
re_claude 'echo "VERDICT: PASS"'; : > "$WORK/re-input"
re_prepush "refs/heads/dev2 $(git rev-parse HEAD) refs/heads/release $RE_REL"
[ "$RE_RC" -eq 0 ] && grep -q 'dev2.txt' "$WORK/re-input" && grep -q 'main-late.txt' "$WORK/re-input" \
  && ok "review base: a force push onto a branch that forked before main moved also shows what main gained since" \
  || fail "review base: a force push onto a branch that forked before main moved also shows what main gained since (exit $RE_RC; main-late.txt in the input: $(grep -c 'main-late.txt' "$WORK/re-input"))"
# a force push that resets the release branch to an older state (HEAD is an ancestor of its tip): the review sees what
# goes away as a deletion, not an empty diff
git checkout -q -b rel-reset "$RE_REL^"
re_claude 'echo "VERDICT: PASS"'; : > "$WORK/re-input"
re_prepush "refs/heads/rel-reset $(git rev-parse HEAD) refs/heads/release $RE_REL"
[ "$RE_RC" -eq 0 ] && grep -q '^deleted file' "$WORK/re-input" && grep -q 'rel.txt' "$WORK/re-input" \
  && ok "review base: a force push back to an older state shows the removed file as a deletion" \
  || fail "review base: a force push back to an older state shows the removed file as a deletion (exit $RE_RC; rel.txt in the input: $(grep -c 'rel.txt' "$WORK/re-input"))"
# two targets in one push, at least one of them reset (HEAD behind its tip): one base cannot show both removals, so
# the push is blocked with "one at a time"; HEAD here is the parent of both release tips
git checkout -q -b rel2 "$RE_REL^"; printf 's\n' > rel2.txt; git add rel2.txt; git commit -qm rel2 --no-verify
git push -q --no-verify origin rel2 >/dev/null 2>&1; RE_REL2="$(git rev-parse HEAD)"
git checkout -q rel-reset
re_claude 'echo "VERDICT: PASS"'
re_prepush "refs/heads/rel-reset $(git rev-parse HEAD) refs/heads/release $RE_REL
refs/heads/rel-reset $(git rev-parse HEAD) refs/heads/rel2 $RE_REL2"
[ "$RE_RC" -eq 1 ] && case "$RE_OUT" in *"one at a time"*) true;; *) false;; esac \
  && ok "review base: a push resetting one of several targets is blocked: push them one at a time" \
  || fail "review base: a push resetting one of several targets is blocked: push them one at a time (exit $RE_RC: $(re_tail))"
# a target whose known tip shares no history with HEAD: no diff can be built, so it is an error ("not reviewed"),
# which REVIEW_ON_ERROR=block stops; no quiet fall back to the upstream (HEAD = its upstream: an empty diff)
git checkout -q --orphan lone; git rm -rqf . >/dev/null 2>&1; printf 'o\n' > lone.txt; git add lone.txt
git commit -qm lone --no-verify; git push -q --no-verify origin lone >/dev/null 2>&1; RE_LONE="$(git rev-parse HEAD)"
git checkout -q -f main; git clean -qfd >/dev/null 2>&1
re_claude 'echo "VERDICT: PASS"'
re_prepush "refs/heads/main $(git rev-parse HEAD) refs/heads/lone $RE_LONE" REVIEW_ON_ERROR=block
[ "$RE_RC" -eq 1 ] && case "$RE_OUT" in *"no history"*"NOT reviewed"*) true;; *) false;; esac \
  && ok "review base: a target with no shared history is an error, REVIEW_ON_ERROR=block stops the push" \
  || fail "review base: a target with no shared history is an error, REVIEW_ON_ERROR=block stops the push (exit $RE_RC: $(re_tail))"
re_prepush "refs/heads/main $(git rev-parse HEAD) refs/heads/lone $RE_LONE" REVIEW_ON_ERROR=warn
[ "$RE_RC" -eq 0 ] && case "$RE_OUT" in *"did NOT run"*) true;; *) false;; esac \
  && ok "review base: ...and with warn the push goes out as not reviewed, never as a pass" \
  || fail "review base: ...and with warn the push goes out as not reviewed, never as a pass (exit $RE_RC: $(re_tail))"
# ai-review.sh on its own picks its base (here origin/main, ahead of HEAD on a new branch without upstream): what main
# gained since is no removal of this push, so the diff stays BASE...HEAD, nothing to review
re_repo re-behind
git checkout -q -b old-point; git checkout -q main
printf 'n\n' > newer.txt; git add newer.txt; git commit -qm newer --no-verify; git push -q --no-verify origin main >/dev/null 2>&1
git checkout -q old-point
re_claude 'echo "VERDICT: FAIL"'
RE_OUT="$(env -u SLICKRAILS_REVIEW_BASE PATH="$RE_STUB:$SUITE_PATH" REVIEW_CLI=claude sh .slickrails/ai-review.sh 2>&1)"; RE_RC=$?
[ "$RE_RC" -eq 0 ] && case "$RE_OUT" in *"nothing to review"*) true;; *) false;; esac \
  && ok "ai-review: a base it picks itself ahead of HEAD does not turn main's later changes into removals" \
  || fail "ai-review: a base it picks itself ahead of HEAD does not turn main's later changes into removals (exit $RE_RC: $(re_tail))"
# the gate hands in the default tip for a new branch: a base handed in is no reset by itself, only pre-push says so
RE_OUT="$(env -u SLICKRAILS_REVIEW_RESET PATH="$RE_STUB:$SUITE_PATH" REVIEW_CLI=claude SLICKRAILS_REVIEW_BASE=origin/main sh .slickrails/ai-review.sh 2>&1)"; RE_RC=$?
[ "$RE_RC" -eq 0 ] && case "$RE_OUT" in *"nothing to review"*) true;; *) false;; esac \
  && ok "ai-review: a default tip handed in (the gate's path) ahead of HEAD shows no removals" \
  || fail "ai-review: a default tip handed in (the gate's path) ahead of HEAD shows no removals (exit $RE_RC: $(re_tail))"

# git commit -v puts the diff under a scissors line into the message file; it is no commit text
re_repo re-verbose
seq 1 40 > big.txt; git add big.txt
GIT_EDITOR=true git commit -q -v -e -m wip >/dev/null 2>&1
[ $? -ne 0 ] && ok "commit-msg: the diff of git commit -v does not count as commit text" \
  || { fail "commit-msg: the diff of git commit -v does not count as commit text"; git reset -q --soft HEAD~1; }
GIT_EDITOR=true git commit -q -v -e -m "Add the list" -m "Why: the import needs forty rows." -m "What: one per line." >/dev/null 2>&1
[ $? -eq 0 ] && ok "commit-msg: ...while a real body with git commit -v passes" || fail "commit-msg: ...while a real body with git commit -v passes"
# git cuts at the first exact scissors line, whoever wrote it, with -v and with the scissors cleanup; with -v --no-status
# it writes none of its own. The hook cannot see those options, so it cuts there too: text below never counts.
seq 1 40 > big2.txt; git add big2.txt
printf '#!/bin/sh\n{ printf "Add more\\n# ------------------------ >8 ------------------------\\nWhy: the import needs it.\\nWhat: forty rows.\\n"; cat "$1"; } > "$1.new" && mv "$1.new" "$1"\n' > "$WORK/re-editor"
chmod +x "$WORK/re-editor"
GIT_EDITOR="$WORK/re-editor" git commit -q -v >/dev/null 2>&1
[ $? -ne 0 ] && ok "commit-msg: commit -v with an own scissors line above git's: the text below it does not count" \
  || { fail "commit-msg: commit -v with an own scissors line above git's: the text below it does not count"; git reset -q --soft HEAD~1; }
GIT_EDITOR="$WORK/re-editor" git commit -q -v --no-status >/dev/null 2>&1
[ $? -ne 0 ] && ok "commit-msg: commit -v --no-status with an own scissors line: the text below it does not count" \
  || { fail "commit-msg: commit -v --no-status with an own scissors line: the text below it does not count"; git reset -q --soft HEAD~1; }
# --cleanup=verbatim keeps such a line, the hook still cuts: blocked, and the message says why and what to do
printf 'Add more\n# ------------------------ >8 ------------------------\nWhy: the import needs it.\nWhat: forty rows.\n' > "$WORK/re-msg"
RE_OUT="$(git commit -q --cleanup=verbatim -F "$WORK/re-msg" 2>&1)"; RE_RC=$?
[ "$RE_RC" -ne 0 ] && case "$RE_OUT" in *"below a scissors line"*"above it"*) true;; *) false;; esac \
  && ok "commit-msg: with --cleanup=verbatim an own scissors line still cuts, and the block says to write above it" \
  || { fail "commit-msg: with --cleanup=verbatim an own scissors line still cuts, and the block says to write above it (exit $RE_RC: $RE_OUT)"; [ "$RE_RC" -eq 0 ] && git reset -q --soft HEAD~1; }
printf 'Add more\n\nWhy: the import needs it.\nWhat: forty rows.\n# ------------------------ >8 ------------------------\n' > "$WORK/re-msg"
git commit -q --cleanup=verbatim -F "$WORK/re-msg" >/dev/null 2>&1
[ $? -eq 0 ] && ok "commit-msg: ...while Why and What above it count" \
  || fail "commit-msg: ...while Why and What above it count"
# a comment string of letters (core.commentString=NOTE): git's comments and scissors line start with it, not with #
seq 1 40 > big3.txt; git add big3.txt
GIT_EDITOR=true git -c core.commentString=NOTE commit -q -v -e -m wip >/dev/null 2>&1
[ $? -ne 0 ] && ok "commit-msg: with core.commentString=NOTE the comments and the diff of commit -v do not count" \
  || { fail "commit-msg: with core.commentString=NOTE the comments and the diff of commit -v do not count"; git reset -q --soft HEAD~1; }
# ...and with NOTE set, a #-scissors line is text git keeps: it cuts nothing
printf 'Add the rows\n# ------------------------ >8 ------------------------\nWhy: the import needs them.\nWhat: forty rows.\n' > "$WORK/re-msg"
git -c core.commentString=NOTE commit -q -F "$WORK/re-msg" >/dev/null 2>&1
[ $? -eq 0 ] && ok "commit-msg: with core.commentString=NOTE a #-scissors line does not cut the text" \
  || fail "commit-msg: with core.commentString=NOTE a #-scissors line does not cut the text"
git reset -q
# core.commentChar and core.commentString are one setting in git: the value read last wins (system, global, the repo,
# the worktree, -c), whichever of the two keys holds it. The hook must take the same one, else git's comments and the
# diff of commit -v count as commit text.
git config --file "$WORK/re-global" core.commentString NOTE
git config core.commentChar '#'
seq 1 40 > big4.txt; git add big4.txt
GIT_CONFIG_GLOBAL="$WORK/re-global" GIT_EDITOR=true git commit -q -v -e -m wip >/dev/null 2>&1
[ $? -ne 0 ] && ok "commit-msg: commentString=NOTE globally, commentChar=# in the repo: the repo wins, git's # comments do not count" \
  || { fail "commit-msg: commentString=NOTE globally, commentChar=# in the repo: the repo wins, git's # comments do not count"; git reset -q --soft HEAD~1; }
GIT_CONFIG_GLOBAL="$WORK/re-global" GIT_EDITOR=true git commit -q -v -e -m "Add the rows" -m "Why: the import needs them." -m "What: forty rows." >/dev/null 2>&1
[ $? -eq 0 ] && ok "commit-msg: ...while a real body passes with that setting" || fail "commit-msg: ...while a real body passes with that setting"
# the other way round: commentChar globally, commentString in the repo
git config --unset-all core.commentChar; rm -f "$WORK/re-global"
git config --file "$WORK/re-global" core.commentChar NOTE
git config core.commentString '%'
seq 1 40 > big5.txt; git add big5.txt
GIT_CONFIG_GLOBAL="$WORK/re-global" GIT_EDITOR=true git commit -q -v -e -m wip >/dev/null 2>&1
[ $? -ne 0 ] && ok "commit-msg: commentChar=NOTE globally, commentString=% in the repo: the repo wins, git's % comments do not count" \
  || { fail "commit-msg: commentChar=NOTE globally, commentString=% in the repo: the repo wins, git's % comments do not count"; git reset -q --soft HEAD~1; }
# within one file the later key wins too
git config core.commentChar '#'
GIT_CONFIG_GLOBAL="$WORK/re-global" GIT_EDITOR=true git commit -q -v -e -m wip >/dev/null 2>&1
[ $? -ne 0 ] && ok "commit-msg: commentString=% and then commentChar=# in one file: the later one wins" \
  || { fail "commit-msg: commentString=% and then commentChar=# in one file: the later one wins"; git reset -q --soft HEAD~1; }
git config --unset-all core.commentChar; git config --unset-all core.commentString; rm -f "$WORK/re-global"
# auto in the repo wins over a global string; git reads the value in any case
git config --file "$WORK/re-global" core.commentString NOTE
for AUTO in auto Auto; do
  git config core.commentChar "$AUTO"
  GIT_CONFIG_GLOBAL="$WORK/re-global" GIT_EDITOR=true git commit -q -v -e -m wip >/dev/null 2>&1
  [ $? -ne 0 ] && ok "commit-msg: commentString=NOTE globally, commentChar=$AUTO in the repo: git picks the character, its comments do not count" \
    || { fail "commit-msg: commentString=NOTE globally, commentChar=$AUTO in the repo: git picks the character, its comments do not count"; git reset -q --soft HEAD~1; }
done
git config --unset-all core.commentChar; rm -f "$WORK/re-global"
git reset -q

# the gate: an exported REVIEW_CLI / REVIEW_ON_ERROR wins over config.sh there too (it sourced config.sh first)
cat > "$RE_STUB/codex" <<'CODEX'
#!/bin/sh
cat > /dev/null
OUT=""; PREV=""; for A in "$@"; do [ "$PREV" = "-o" ] && OUT="$A"; PREV="$A"; done
if command -v jq >/dev/null 2>&1; then printf '{"verdict":"PASS","findings":[]}\n' > "$OUT"; else printf 'VERDICT: PASS\n' > "$OUT"; fi
CODEX
chmod +x "$RE_STUB/codex"
gate_repo re-gate 'CHECK_PREPUSH_REVIEW="1"' 'REVIEW_CLI="claude"' 'REVIEW_ON_ERROR="warn"'
cp "$KIT_DIR/templates/ai-review.sh" .slickrails/ai-review.sh
git add -A; git commit -qm "review script"; git push -q origin main
git checkout -q -b g-err; echo e > e.txt; git add e.txt; git commit -qm e
re_claude 'exit 3'
GP_OUT="$(env PATH="$RE_STUB:$SUITE_PATH" REVIEW_ON_ERROR=block git push gate g-err 2>&1)"; GP_RC=$?
[ "$GP_RC" -ne 0 ] && ! origin_has refs/heads/g-err && case "$GP_OUT" in *"Blocked (REVIEW_ON_ERROR=block)"*) true;; *) false;; esac \
  && ok "gate: an exported REVIEW_ON_ERROR=block wins over REVIEW_ON_ERROR=\"warn\" in config.sh" \
  || fail "gate: an exported REVIEW_ON_ERROR=block wins over REVIEW_ON_ERROR=\"warn\" in config.sh (exit $GP_RC: $(printf '%s' "$GP_OUT" | tail -2 | tr '\n' ' '))"
git checkout -q -b g-cli main; echo c > c.txt; git add c.txt; git commit -qm c
re_claude 'echo "VERDICT: FAIL"'
GP_OUT="$(env PATH="$RE_STUB:$SUITE_PATH" REVIEW_CLI=codex SLICKRAILS_CODEX_APP=/nonexistent git push gate g-cli 2>&1)"; GP_RC=$?
[ "$GP_RC" -eq 0 ] && origin_has refs/heads/g-cli && case "$GP_OUT" in *"codex exec"*) true;; *) false;; esac \
  && ok "gate: an exported REVIEW_CLI=codex wins over REVIEW_CLI=\"claude\" in config.sh" \
  || fail "gate: an exported REVIEW_CLI=codex wins over REVIEW_CLI=\"claude\" in config.sh (exit $GP_RC: $(printf '%s' "$GP_OUT" | grep 'reviewing' | tr '\n' ' '))"

# env.sh: a check in a folder, (cd web && pnpm test), names its program after the cd; the login shell is asked for it
RE_LOGIN="$WORK/re-login"; mkdir -p "$RE_LOGIN/bin" "$RE_LOGIN/fake"
printf '#!/bin/sh\necho tool\n' > "$RE_LOGIN/bin/re-only-tool"; chmod +x "$RE_LOGIN/bin/re-only-tool"
RE_SLEEP="$(command -v sleep)"
printf '#!/bin/sh\n: > "%s/asked"\nprintf "\\n__SLICKRAILS_PATH__=%%s\\n" "/usr/bin:/bin:%s/bin"\n' "$RE_LOGIN" "$RE_LOGIN" > "$RE_LOGIN/shell"
# a login shell that needs two seconds; stopped early, it prints nothing
printf '#!/bin/sh\n"%s" 2 && printf "\\n__SLICKRAILS_PATH__=%%s\\n" "/usr/bin:/bin:%s/bin"\n' "$RE_SLEEP" "$RE_LOGIN" > "$RE_LOGIN/slow-shell"
# a sleep that takes whole seconds only, as POSIX asks for
printf '#!/bin/sh\ncase "$1" in *.*) echo "sleep: invalid time" >&2; exit 1;; esac\nexec "%s" "$1"\n' "$RE_SLEEP" > "$RE_LOGIN/fake/sleep"
chmod +x "$RE_LOGIN/shell" "$RE_LOGIN/slow-shell" "$RE_LOGIN/fake/sleep"
re_path() { # <check> [ENV=value...]: slickrails_path for that check outside any repository -> where re-only-tool is found
  RE_CHECK="$1"; shift
  ( cd "$RE_LOGIN" && env PATH="/usr/bin:/bin" SHELL="$RE_LOGIN/shell" SLICKRAILS_KNOWN_DIRS= "$@" \
      sh -c '. "$1"; slickrails_path "$2"; command -v re-only-tool' _ "$KIT_DIR/templates/env.sh" "$RE_CHECK" 2>/dev/null )
}
case "$(re_path '(cd web && re-only-tool test)')" in */re-only-tool) ok "env.sh: a check in a folder, (cd web && tool), finds its tool through the login shell";;
  *) fail "env.sh: a check in a folder, (cd web && tool), finds its tool through the login shell";; esac
case "$(re_path 'cd "my web" && re-only-tool test')" in */re-only-tool) ok "env.sh: ...also without parentheses and with a quoted folder";;
  *) fail "env.sh: ...also without parentheses and with a quoted folder";; esac
RE_FW="$(PATH=/usr/bin:/bin sh -c '. "$1"; slickrails_first_word "$2"' _ "$KIT_DIR/templates/env.sh" "(cd web && NODE_ENV=test pnpm test)")"
[ "$RE_FW" = pnpm ] && ok "env.sh: the program of a folder check is the one after the cd (doctor names it)" \
  || fail "env.sh: the program of a folder check is the one after the cd (got '$RE_FW')"
RE_FW="$(PATH=/usr/bin:/bin sh -c '. "$1"; slickrails_first_word "$2"' _ "$KIT_DIR/templates/env.sh" "$(printf 'pnpm test\npnpm lint')")"
[ "$RE_FW" = pnpm ] && ok "env.sh: a check over two lines has one program, the first" \
  || fail "env.sh: a check over two lines has one program, the first (got '$RE_FW')"
rm -f "$RE_LOGIN/asked"; re_path '(cd web && ls)' >/dev/null
[ ! -f "$RE_LOGIN/asked" ] && ok "env.sh: ...and a folder check whose tool is on PATH does not ask the login shell" \
  || fail "env.sh: ...and a folder check whose tool is on PATH does not ask the login shell"
# a sleep without fractions failed at once: the wait for the login shell ended after no time and killed it
case "$(re_path 're-only-tool test' SHELL="$RE_LOGIN/slow-shell" PATH="$RE_LOGIN/fake:/usr/bin:/bin" SLICKRAILS_LOGIN_SHELL_TIMEOUT=5)" in
  */re-only-tool) ok "env.sh: with a sleep that takes whole seconds only, the login shell still gets its time";;
  *) fail "env.sh: with a sleep that takes whole seconds only, the login shell still gets its time";; esac

# ------------------------------------------------------------------ done ----

kit_repo_state > "$WORK/kit-state.after"
# new refs (by name) whose commit the repository did not have at the start, unless another worktree has them checked
# out (another session's work in a shared repository)
KIT_TOP="$(cd "$KIT_DIR" && pwd -P)"
git -C "$KIT_DIR" worktree list --porcelain 2>/dev/null | while IFS= read -r WT_LINE; do
  case "$WT_LINE" in
    "worktree "*) WT_PATH="$(cd "${WT_LINE#worktree }" 2>/dev/null && pwd -P)" ;;
    "branch "*) [ "$WT_PATH" = "$KIT_TOP" ] || printf '%s\n' "${WT_LINE#branch }" ;;
  esac
done > "$WORK/kit-refs.elsewhere"
KIT_NEW_REFS="$(kit_refs | awk 'NR == FNR { seen[$1] = 1; next } !($1 in seen)' "$WORK/kit-refs.start" - \
  | while read -r REF SHA; do grep -qxF "$SHA" "$WORK/kit-commits.start" || grep -qxF "$REF" "$WORK/kit-refs.elsewhere" \
      || printf '%s ' "$REF"; done)"
if cmp -s "$WORK/kit-state.before" "$WORK/kit-state.after" && [ -z "$KIT_NEW_REFS" ]; then
  ok "own repository: the suite left $KIT_DIR as it found it"
else
  fail "own repository: a test changed $KIT_DIR (- before, + after): $(diff "$WORK/kit-state.before" "$WORK/kit-state.after" | grep '^[<>]' | sed 's/^</-/;s/^>/+/' | tr '\n' ' ')${KIT_NEW_REFS:+new refs on commits made during the run: $KIT_NEW_REFS}"
fi

echo ""
echo "slickrails tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
