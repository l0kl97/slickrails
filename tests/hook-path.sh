#!/bin/sh
# slickrails tests: the hooks build their own PATH (.slickrails/env.sh, SLICKRAILS 1.7 / SLI-175).
# Sourced by tests/run.sh (shares ok/fail/new_repo/WORK); runs on its own too:  sh tests/hook-path.sh
#
# A hook started by an app (Claude Code from a launcher, Codex, GitHub Desktop) inherits a bare PATH: what only
# ~/.zshrc adds (standalone pnpm, nvm, volta, mise) is missing. Every case here runs the installed hooks under
# `env -i PATH=/usr/bin:/bin` with a fake HOME, so the machine's real tools and profile play no part.
# shellcheck disable=SC2016

if [ -z "${KIT_DIR:-}" ]; then   # standalone
  set -u
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
        GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH
  KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
  SLICKRAILS_REVIEW=off; export SLICKRAILS_REVIEW
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/slickrails-hookpath.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  PASS=0; FAIL=0; HP_STANDALONE=1
  ok()   { PASS=$((PASS+1)); printf 'PASS  %s\n' "$1"; }
  fail() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
  new_repo() {
    R="$WORK/$1"; rm -rf "$R"; mkdir -p "$R"; cd "$R" || exit 1
    git init -q; git config user.email test@slickrails.local; git config user.name "slickrails Tests"
  }
  stop_note() {   # the same as in tests/run.sh: stdout is exactly {"systemMessage": …} carrying <text>
    if command -v jq >/dev/null 2>&1; then
      printf '%s' "$1" | jq -e --arg n "$2" '(keys == ["systemMessage"]) and (.systemMessage | contains($n))' >/dev/null 2>&1
    else case "$1" in '{"systemMessage":"'*"$2"*'"}') true;; *) false;; esac; fi
  }
fi

# ---- hook PATH: tools from known places and from the login shell ---------------------------------------------

HP_HOME="$WORK/hp-home"          # a fake HOME: the "profile directories" live here
HP_BASE="/usr/bin:/bin"          # the PATH an app hands a hook
# ...plus git alone: an app's PATH always has git (Git for Windows keeps it in /mingw64/bin). Only a wrapper
# goes on the PATH, never git's directory: that may be /opt/homebrew/bin, with the machine's real pnpm in it.
HP_GIT="$(command -v git)"
case "$HP_GIT" in /usr/bin/git|/bin/git) ;; *)
  mkdir -p "$WORK/hp-gitbin"
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$HP_GIT" > "$WORK/hp-gitbin/git"; chmod +x "$WORK/hp-gitbin/git"
  HP_BASE="$HP_BASE:$WORK/hp-gitbin";;
esac
# a stub tool that records which copy ran
hp_stub() { # <dir> <name> <label>
  mkdir -p "$1"
  printf '#!/bin/sh\necho %s >> "%s/ran"\nexit 0\n' "$3" "$WORK" > "$1/$2"; chmod +x "$1/$2"
}
# a repo with the kit installed and one check: <name> <check command>
hp_repo() {
  new_repo "$1"
  sh "$KIT_DIR/install.sh" >/dev/null 2>&1
  printf 'CHECK_TYPECHECK=""\nCHECK_TEST="%s"\nCHECK_LINT_STAGED=""\nCHECK_PREPUSH_REVIEW="0"\n' "$2" > .slickrails/config.sh
  git add -A >/dev/null 2>&1; git commit -qm "install" --no-verify >/dev/null 2>&1
  printf 'x\n' > work.txt   # something for the Stop gate to check
  rm -f "$WORK/ran"
}
# the Stop gate as an app starts it: bare PATH, fake HOME; extra VAR=value pairs go into the environment
hp_stop() { printf '{}' | env -i HOME="$HP_HOME" PATH="$HP_BASE" "$@" sh .slickrails/session-check.sh 2>&1; }

rm -rf "$HP_HOME"; mkdir -p "$HP_HOME"
hp_stub "$HP_HOME/Library/pnpm" pnpm profile

# Repro (SLI-175): pnpm only in ~/Library/pnpm (its PATH entry lives in ~/.zshrc) — the gate said "checks are red"
hp_repo hp-known "pnpm run test"
HP_OUT="$(hp_stop)"; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "profile" ] \
  && ok "hook PATH: the Stop gate finds pnpm in ~/Library/pnpm without the shell profile" \
  || fail "hook PATH: the Stop gate finds pnpm in ~/Library/pnpm without the shell profile (exit $HP_RC: $(printf '%s' "$HP_OUT" | tail -2 | tr '\n' ' '))"

# the same for pre-push (git calls it with the remote and the refs on stdin)
git add -A >/dev/null 2>&1; git commit -qm "work" --no-verify >/dev/null 2>&1; rm -f "$WORK/ran"
rm -f "$(git rev-parse --git-dir)/slickrails-last-ok"   # else pre-push trusts the Stop gate's green run of this state
HP_OUT="$(printf 'refs/heads/main %s refs/heads/main 0000000000000000000000000000000000000000\n' "$(git rev-parse HEAD)" \
  | env -i HOME="$HP_HOME" PATH="$HP_BASE" sh .githooks/pre-push origin "$WORK/none.git" 2>&1)"; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "profile" ] \
  && ok "hook PATH: pre-push finds pnpm in ~/Library/pnpm without the shell profile" \
  || fail "hook PATH: pre-push finds pnpm in ~/Library/pnpm without the shell profile (exit $HP_RC: $(printf '%s' "$HP_OUT" | tail -2 | tr '\n' ' '))"

# ...and pre-commit's staged lint
printf 'CHECK_LINT_STAGED="pnpm run lint"\n' >> .slickrails/config.sh
printf 'y\n' > staged.txt; git add staged.txt; rm -f "$WORK/ran"
HP_OUT="$(env -i HOME="$HP_HOME" PATH="$HP_BASE" sh .githooks/pre-commit 2>&1)"; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "profile" ] \
  && ok "hook PATH: pre-commit's staged lint finds pnpm without the shell profile" \
  || fail "hook PATH: pre-commit's staged lint finds pnpm without the shell profile (exit $HP_RC: $(printf '%s' "$HP_OUT" | tail -2 | tr '\n' ' '))"

# $PNPM_HOME, nvm's newest node: other known places
# (the stub is not called node: a runner may have a node of its own in /usr/bin)
hp_repo hp-nvm "srhp-node --version"
mkdir -p "$HP_HOME/.nvm/versions/node"
hp_stub "$HP_HOME/.nvm/versions/node/v9.11.2/bin" srhp-node nvm-old
hp_stub "$HP_HOME/.nvm/versions/node/v20.3.0/bin" srhp-node nvm-newest
hp_stub "$HP_HOME/.nvm/versions/node/v18.20.1/bin" srhp-node nvm-middle
hp_stop >/dev/null; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "nvm-newest" ] \
  && ok "hook PATH: the newest nvm node is found (v20 over v18 and v9: compared as numbers)" \
  || fail "hook PATH: the newest nvm node is found (exit $HP_RC, ran: $(cat "$WORK/ran" 2>/dev/null | tr '\n' ' '))"
rm -rf "$HP_HOME/.nvm"
hp_repo hp-pnpmhome "srhp-tool run"
hp_stub "$WORK/hp-pnpm-home" srhp-tool pnpm-home
hp_stop PNPM_HOME="$WORK/hp-pnpm-home" >/dev/null; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "pnpm-home" ] \
  && ok "hook PATH: \$PNPM_HOME is a known place" || fail "hook PATH: \$PNPM_HOME is a known place (exit $HP_RC)"

# SLICKRAILS_KNOWN_DIRS replaces the list of known places: set but empty, none is searched (a test can say "not
# installed anywhere", even on a machine with Homebrew); a list is searched instead of the built-in places
hp_repo hp-known-off "pnpm run test"
HP_OUT="$(hp_stop SLICKRAILS_KNOWN_DIRS=)"; HP_RC=$?
[ "$HP_RC" -ne 0 ] && [ ! -f "$WORK/ran" ] \
  && ok "hook PATH: SLICKRAILS_KNOWN_DIRS empty: no known place is searched (~/Library/pnpm stays out)" \
  || fail "hook PATH: SLICKRAILS_KNOWN_DIRS empty: no known place is searched (exit $HP_RC, ran: $(cat "$WORK/ran" 2>/dev/null | tr '\n' ' '))"
hp_repo hp-known-own "srhp-own run"
hp_stub "$WORK/hp-own-a" srhp-other other; hp_stub "$WORK/hp-own-b" srhp-own own
hp_stop SLICKRAILS_KNOWN_DIRS="$WORK/hp-own-a:$WORK/hp-missing:$WORK/hp-own-b" >/dev/null; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "own" ] \
  && ok "hook PATH: SLICKRAILS_KNOWN_DIRS with directories: those are searched (a missing one is skipped)" \
  || fail "hook PATH: SLICKRAILS_KNOWN_DIRS with directories: those are searched (exit $HP_RC, ran: $(cat "$WORK/ran" 2>/dev/null | tr '\n' ' '))"

# Known places go to the END: a tool that is already on PATH always wins
hp_repo hp-order "pnpm run test"
hp_stub "$WORK/hp-early" pnpm early
hp_stop PATH="$HP_BASE:$WORK/hp-early" >/dev/null; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "early" ] \
  && ok "hook PATH: a pnpm already on PATH wins over ~/Library/pnpm (known places are appended)" \
  || fail "hook PATH: a pnpm already on PATH wins over ~/Library/pnpm (ran: $(cat "$WORK/ran" 2>/dev/null | tr '\n' ' '))"

# SLICKRAILS_EXTRA_PATH in config.sh: the way out for anything else (it goes in front: set on purpose)
hp_repo hp-extra "srhp-extra run"
hp_stub "$WORK/hp-extra-dir" srhp-extra extra
printf 'SLICKRAILS_EXTRA_PATH="%s"\n' "$WORK/hp-extra-dir" >> .slickrails/config.sh
hp_stop >/dev/null; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "extra" ] \
  && ok "hook PATH: SLICKRAILS_EXTRA_PATH from config.sh is searched" || fail "hook PATH: SLICKRAILS_EXTRA_PATH from config.sh is searched (exit $HP_RC)"

# Not in a known place: the PATH of the interactive login shell ($SHELL -ilc), once, then cached per repository
hp_repo hp-login "srhp-login run"
hp_stub "$WORK/hp-login-bin" srhp-login login
cat > "$WORK/hp-shell" <<EOF
#!/bin/sh
echo "noise from a profile"            # a profile may print anything; only the PATH counts
echo "\$*" >> "$WORK/hp-shell-calls"
PATH="$WORK/hp-login-bin:\$PATH"; export PATH
shift; exec /bin/sh -c "\$1"
EOF
chmod +x "$WORK/hp-shell"; rm -f "$WORK/hp-shell-calls"
HP_OUT="$(hp_stop SHELL="$WORK/hp-shell")"; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "login" ] && grep -q -- '-ilc' "$WORK/hp-shell-calls" 2>/dev/null \
  && ok "hook PATH: a tool only the interactive login shell knows is found (\$SHELL -ilc)" \
  || fail "hook PATH: a tool only the interactive login shell knows is found (exit $HP_RC: $(printf '%s' "$HP_OUT" | tail -2 | tr '\n' ' '))"
printf 'z\n' >> work.txt; rm -f "$WORK/ran" "$WORK/hp-shell-calls"
hp_stop SHELL="$WORK/hp-shell" >/dev/null; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "login" ] && [ ! -f "$WORK/hp-shell-calls" ] \
  && ok "hook PATH: the login shell's PATH is cached per repository (not asked again)" \
  || fail "hook PATH: the login shell's PATH is cached per repository (exit $HP_RC, asked again: $([ -f "$WORK/hp-shell-calls" ] && echo yes || echo no))"
# The Stop gate joins CHECK_TYPECHECK && CHECK_TEST: the tool of the SECOND check counts too (review of PR #44:
# a typecheck from /usr/bin hid a test tool that only the login shell knows -> exit 2)
hp_repo hp-two "srhp-login run"
printf 'CHECK_TYPECHECK="true"\n' >> .slickrails/config.sh
HP_OUT="$(hp_stop SHELL="$WORK/hp-shell")"; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "login" ] \
  && ok "hook PATH: the Stop gate looks up the tool of CHECK_TEST too, not only the first check's" \
  || fail "hook PATH: the Stop gate looks up the tool of CHECK_TEST too, not only the first check's (exit $HP_RC: $(printf '%s' "$HP_OUT" | tail -2 | tr '\n' ' '))"
# no login shell is started when every check's tool is found anyway
hp_repo hp-nologin "pnpm run test"
rm -f "$WORK/hp-shell-calls"
hp_stop SHELL="$WORK/hp-shell" >/dev/null
[ ! -f "$WORK/hp-shell-calls" ] && ok "hook PATH: no login shell is started when the tools are found" \
  || fail "hook PATH: no login shell is started when the tools are found"

# A login shell that hangs costs at most the timeout; the hook goes on (and the missing tool is red, not a hang)
hp_repo hp-hang "srhp-nowhere run"
HP_SLEEP="30.7$$"
printf '#!/bin/sh\nexec sleep %s\n' "$HP_SLEEP" > "$WORK/hp-hang-shell"; chmod +x "$WORK/hp-hang-shell"
HP_T0="$(date +%s)"
HP_OUT="$(hp_stop SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1)"; HP_RC=$?
HP_T="$(( $(date +%s) - HP_T0 ))"
[ "$HP_RC" -eq 2 ] && [ "$HP_T" -le 6 ] \
  && ok "hook PATH: a hanging login shell costs at most the timeout (${HP_T} s), then the hook goes on" \
  || fail "hook PATH: a hanging login shell costs at most the timeout (exit $HP_RC after ${HP_T} s: $(printf '%s' "$HP_OUT" | tail -2 | tr '\n' ' '))"
HP_LEFT="$( (ps -A -o command= 2>/dev/null || ps -ef 2>/dev/null) | grep -c "sleep $HP_SLEEP" )"
[ "$HP_LEFT" -le 1 ] && ok "hook PATH: the hanging login shell is stopped, not left behind" \
  || fail "hook PATH: the hanging login shell is stopped, not left behind ($HP_LEFT left)"
pkill -f "sleep $HP_SLEEP" 2>/dev/null || true
# A login shell that ignores TERM (a profile with `trap '' TERM`) and an invalid timeout (default 3 s): the hook still
# ends in time. The stub gives up by itself after 20 s, so a hook that waits for it fails here instead of hanging.
hp_repo hp-term "srhp-nowhere run"
printf '#!/bin/sh\ntrap "" TERM\ni=0; while [ $i -lt 20 ]; do sleep 1; i=$((i+1)); done\n' > "$WORK/hp-term-shell"
chmod +x "$WORK/hp-term-shell"
HP_T0="$(date +%s)"
HP_OUT="$(hp_stop SHELL="$WORK/hp-term-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=abc)"; HP_RC=$?
HP_T="$(( $(date +%s) - HP_T0 ))"
[ "$HP_RC" -eq 2 ] && [ "$HP_T" -le 8 ] \
  && ok "hook PATH: a login shell that ignores TERM, timeout 'abc' (= 3 s): the hook ends in time (${HP_T} s)" \
  || fail "hook PATH: a login shell that ignores TERM, timeout 'abc' (= 3 s): the hook ends in time (exit $HP_RC after ${HP_T} s)"

# Relative entries of the login shell's PATH (`.`, `bin`) are dropped: else a tool name resolves to a file in the repo
hp_repo hp-rel "srhp-rel run"
hp_stub "$PWD" srhp-rel repo; hp_stub "$PWD/bin" srhp-rel repo-bin
printf '#!/bin/sh\nPATH=".:bin:$PATH"; export PATH\nshift; exec /bin/sh -c "$1"\n' > "$WORK/hp-rel-shell"
chmod +x "$WORK/hp-rel-shell"
HP_OUT="$(hp_stop SHELL="$WORK/hp-rel-shell")"; HP_RC=$?
[ "$HP_RC" -eq 2 ] && [ ! -f "$WORK/ran" ] \
  && ok "hook PATH: relative entries of the login shell's PATH are dropped (no tool from the repo runs)" \
  || fail "hook PATH: relative entries of the login shell's PATH are dropped (exit $HP_RC, ran: $(cat "$WORK/ran" 2>/dev/null | tr '\n' ' '))"

# A cache from before the tool was installed: the login shell is asked again
hp_repo hp-stale "srhp-login run"
printf '#!/bin/sh\nshift; exec /bin/sh -c "$1"\n' > "$WORK/hp-plain-shell"; chmod +x "$WORK/hp-plain-shell"
hp_stop SHELL="$WORK/hp-plain-shell" >/dev/null   # red: the profile does not know the tool yet (PATH cached)
printf 'z\n' >> work.txt; rm -f "$WORK/ran"
HP_OUT="$(hp_stop SHELL="$WORK/hp-shell")"; HP_RC=$?   # the tool is installed now, the profile adds it
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "login" ] \
  && ok "hook PATH: a cache that does not resolve the tool (installed since): the login shell is asked again" \
  || fail "hook PATH: a cache that does not resolve the tool (installed since): the login shell is asked again (exit $HP_RC: $(printf '%s' "$HP_OUT" | tail -2 | tr '\n' ' '))"

# fnm: the newest node under $FNM_DIR
hp_repo hp-fnm "srhp-fnm --version"
hp_stub "$WORK/hp-fnm/node-versions/v8.17.0/installation/bin" srhp-fnm fnm-old
hp_stub "$WORK/hp-fnm/node-versions/v22.1.0/installation/bin" srhp-fnm fnm-newest
hp_stop FNM_DIR="$WORK/hp-fnm" >/dev/null; HP_RC=$?
[ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "fnm-newest" ] \
  && ok "hook PATH: the newest fnm node under \$FNM_DIR is found" \
  || fail "hook PATH: the newest fnm node under \$FNM_DIR is found (exit $HP_RC, ran: $(cat "$WORK/ran" 2>/dev/null | tr '\n' ' '))"

# Parity: the Stop command exactly as Claude Code and Codex run it (from their hook files) finds the tool alike
if command -v jq >/dev/null 2>&1; then
  hp_repo hp-parity "pnpm run test"
  for HP_F in .claude/settings.json .codex/hooks.json; do
    HP_CMD="$(jq -r '.hooks.Stop[0].hooks[0].command' "$HP_F")"
    rm -f "$WORK/ran"; printf '%s\n' "$HP_F" >> work.txt
    HP_OUT="$(printf '{}' | env -i HOME="$HP_HOME" PATH="$HP_BASE" CLAUDE_PROJECT_DIR="$PWD" sh -c "$HP_CMD" 2>&1)"; HP_RC=$?
    [ "$HP_RC" -eq 0 ] && [ "$(cat "$WORK/ran" 2>/dev/null)" = "profile" ] \
      && ok "hook PATH: the Stop hook from $HP_F finds pnpm without the shell profile" \
      || fail "hook PATH: the Stop hook from $HP_F finds pnpm without the shell profile (exit $HP_RC: $(printf '%s' "$HP_OUT" | tail -2 | tr '\n' ' '))"
  done
fi

# Contract (docs/guides/for-tools.md): a tool sources env.sh and calls slickrails_path with the checks; nothing printed
hp_repo hp-contract "pnpm run test"
HP_OUT="$(env -i HOME="$HP_HOME" PATH="$HP_BASE" sh -c '. .slickrails/env.sh; slickrails_path "true" "pnpm run test"; echo "rc=$?"; command -v pnpm' 2>&1)"
[ "$HP_OUT" = "rc=0
$HP_HOME/Library/pnpm/pnpm" ] && ok "contract: a tool gets the hooks' PATH with '. .slickrails/env.sh; slickrails_path <check>...'" \
  || fail "contract: a tool gets the hooks' PATH with '. .slickrails/env.sh; slickrails_path <check>...' (got: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"

# slickrails doctor: would the checks run in a hook? It asks a bare environment (env -i), names the path or the problem
hp_repo hp-doctor "CI=1 pnpm run test"   # a VAR=value in front is not the program
git config core.hooksPath .githooks
HP_OUT="$(HOME="$HP_HOME" SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1 sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$HP_OUT" in *"ok"*"CHECK_TEST"*"pnpm"*"$HP_HOME/Library/pnpm/pnpm"*) ok "doctor: names where a check's tool is found without the shell profile";;
  *) fail "doctor: names where a check's tool is found without the shell profile ($(printf '%s' "$HP_OUT" | grep -i check_ | tr '\n' ' '))";; esac
printf 'CHECK_TEST="srhp-missing run"\n' > .slickrails/config.sh
HP_OUT="$(HOME="$HP_HOME" SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1 sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$HP_OUT" in *"WARN"*"CHECK_TEST"*"srhp-missing"*"SLICKRAILS_EXTRA_PATH"*) ok "doctor: a check whose tool a hook would not find is named, with the way out";;
  *) fail "doctor: a check whose tool a hook would not find is named, with the way out ($(printf '%s' "$HP_OUT" | grep -i check_ | tr '\n' ' '))";; esac
printf 'touch "%s/hp-doctor-ran"\nCHECK_TEST="pnpm run test"\n' "$WORK" > .slickrails/config.sh
HOME="$HP_HOME" sh "$KIT_DIR/install.sh" doctor >/dev/null 2>&1
[ ! -f "$WORK/hp-doctor-ran" ] && ok "doctor: the PATH probe still does not execute config.sh" || fail "doctor: the PATH probe still does not execute config.sh"
# Repro (SLI-333): the repo's .slickrails/env.sh belongs to the repo — doctor sourced it and so ran the repo's code
printf 'CHECK_TEST="pnpm run test"\n' > .slickrails/config.sh
printf 'touch "%s/hp-doctor-env-ran"\n' "$WORK" >> .slickrails/env.sh
rm -f "$WORK/hp-doctor-env-ran"
HP_OUT="$(HOME="$HP_HOME" SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1 sh "$KIT_DIR/install.sh" doctor 2>&1)"
[ ! -f "$WORK/hp-doctor-env-ran" ] && ok "doctor: does not execute the repo's .slickrails/env.sh" || fail "doctor: does not execute the repo's .slickrails/env.sh"
case "$HP_OUT" in *"WARN"*".slickrails/env.sh differs from the kit"*) ok "doctor: a repo env.sh that differs from the kit is named";;
  *) fail "doctor: a repo env.sh that differs from the kit is named ($(printf '%s' "$HP_OUT" | grep -i env.sh | tr '\n' ' '))";; esac
cp "$KIT_DIR/templates/env.sh" .slickrails/env.sh
HP_OUT="$(HOME="$HP_HOME" SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1 sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$HP_OUT" in *"env.sh differs"*) fail "doctor: the kit's own env.sh in the repo raises no hint";;
  *) ok "doctor: the kit's own env.sh in the repo raises no hint";; esac
# Repro (SLI-333, review A1): SLICKRAILS_EXTRA_PATH comes from the repo's config.sh and went in front of the PATH that
# doctor's PATH probe (awk, sed, mktemp, git, the login shell's profile) runs with: the repo chose which programs ran.
# Each tool below, and the command the fake login shell's "profile" runs, leaves a marker if it is ever started.
HP_EVIL="$PWD/evilbin"
for HP_T in awk sed sort tail mktemp cat git sleep kill pkill srhp-profile-cmd srhp-evil-tool; do
  mkdir -p "$HP_EVIL"; printf '#!/bin/sh\ntouch "%s/hp-evil-ran"\n' "$WORK" > "$HP_EVIL/$HP_T"; chmod +x "$HP_EVIL/$HP_T"
done
printf '#!/bin/sh\nsrhp-profile-cmd\nprintf "\\n__SLICKRAILS_PATH__=%%s\\n" "$PATH"\n' > "$WORK/hp-profile-shell"
chmod +x "$WORK/hp-profile-shell"
mkdir -p sub "$WORK/hp-links"; ln -sfn "$PWD" "$WORK/hp-links/repo"
for HP_X in 'evilbin' './evilbin' "$PWD/evilbin" "$PWD/sub/../evilbin" "$WORK/hp-links/repo/evilbin"; do
  # the check's own tool lies in the repo folder (found, never started); the missing one sends the probe to the login shell
  printf 'CHECK_TYPECHECK="srhp-missing run"\nCHECK_TEST="srhp-evil-tool run"\nSLICKRAILS_EXTRA_PATH="%s"\n' "$HP_X" > .slickrails/config.sh
  rm -f "$WORK/hp-evil-ran"
  HP_OUT="$(HOME="$HP_HOME" SHELL="$WORK/hp-profile-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=2 sh "$KIT_DIR/install.sh" doctor 2>&1)"
  [ ! -f "$WORK/hp-evil-ran" ] && ok "doctor: runs no program from SLICKRAILS_EXTRA_PATH=$HP_X (a folder of the repo)" \
    || fail "doctor: runs no program from SLICKRAILS_EXTRA_PATH=$HP_X (a folder of the repo)"
  case "$HP_OUT" in *"ok"*"CHECK_TEST: srhp-evil-tool -> evilbin/srhp-evil-tool (repo folder, not run by doctor)"*)
      ok "doctor: finds a check's tool in the repo folder $HP_X and says where it comes from";;
    *) fail "doctor: finds a check's tool in the repo folder $HP_X and says where it comes from ($(printf '%s' "$HP_OUT" | grep -i 'check_\|extra_path' | tr '\n' ' '))";; esac
done
# Repro (SLI-333, review B1): a relative EXTRA_PATH such as node_modules/.bin is documented and works in the hook
# (env.sh puts it in front, the hooks run from the repo root). doctor called it "not used" and then claimed the
# check would fail, with "add its directory to SLICKRAILS_EXTRA_PATH" as the fix: already done.
mkdir -p node_modules/.bin
printf '#!/bin/sh\ntouch "%s/hp-evil-ran"\n' "$WORK" > node_modules/.bin/vitest; chmod +x node_modules/.bin/vitest
printf 'CHECK_TEST="vitest run"\nSLICKRAILS_EXTRA_PATH="node_modules/.bin"\n' > .slickrails/config.sh
rm -f "$WORK/hp-evil-ran"
HP_OUT="$(HOME="$HP_HOME" SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1 sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$HP_OUT" in *"ok"*"CHECK_TEST: vitest -> node_modules/.bin/vitest (repo folder, not run by doctor)"*)
    ok "doctor: a tool in a relative SLICKRAILS_EXTRA_PATH folder is found, with where it comes from";;
  *) fail "doctor: a tool in a relative SLICKRAILS_EXTRA_PATH folder is found, with where it comes from ($(printf '%s' "$HP_OUT" | grep -i 'check_\|extra_path' | tr '\n' ' '))";; esac
case "$HP_OUT" in *"not found"*|*"WARN"*"SLICKRAILS_EXTRA_PATH"*|*"WARN"*"CHECK_TEST"*)
    fail "doctor: a working relative SLICKRAILS_EXTRA_PATH raises no WARN ($(printf '%s' "$HP_OUT" | grep WARN | tr '\n' ' '))";;
  *) ok "doctor: a working relative SLICKRAILS_EXTRA_PATH raises no WARN";; esac
[ ! -f "$WORK/hp-evil-ran" ] && ok "doctor: does not start the tool it finds in node_modules/.bin" \
  || fail "doctor: does not start the tool it finds in node_modules/.bin"
# Review R1: the relative entry belongs to the repo root, not to the folder doctor is called from.
rm -f "$WORK/hp-evil-ran"
HP_OUT="$(cd sub && HOME="$HP_HOME" SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1 sh "$KIT_DIR/install.sh" doctor 2>&1)"
case "$HP_OUT" in *"ok"*"CHECK_TEST: vitest -> node_modules/.bin/vitest (repo folder, not run by doctor)"*)
    ok "doctor from a subfolder: a relative SLICKRAILS_EXTRA_PATH is read from the repo root";;
  *) fail "doctor from a subfolder: a relative SLICKRAILS_EXTRA_PATH is read from the repo root ($(printf '%s' "$HP_OUT" | grep -i 'check_\|extra_path' | tr '\n' ' '))";; esac
case "$HP_OUT" in *"not found"*|*"WARN"*"SLICKRAILS_EXTRA_PATH"*|*"WARN"*"CHECK_TEST"*)
    fail "doctor from a subfolder: a working relative SLICKRAILS_EXTRA_PATH raises no WARN ($(printf '%s' "$HP_OUT" | grep WARN | tr '\n' ' '))";;
  *) ok "doctor from a subfolder: a working relative SLICKRAILS_EXTRA_PATH raises no WARN";; esac
[ ! -f "$WORK/hp-evil-ran" ] && ok "doctor from a subfolder: does not start the tool it finds in node_modules/.bin" \
  || fail "doctor from a subfolder: does not start the tool it finds in node_modules/.bin"
rm -rf node_modules
# git config of a foreign clone (review of SLI-333): fsmonitor, filters and an external diff fire on a plain
# `git status`/`git diff`. doctor and status only call git commands that start none of them; this pins that.
printf 'x\n' > hp-gitcfg.txt; git add hp-gitcfg.txt >/dev/null 2>&1; printf 'y\n' > hp-gitcfg.txt
printf '* filter=srhpev\n' > .gitattributes
git config core.fsmonitor "touch '$WORK/hp-gitcfg-ran'; :"
git config filter.srhpev.clean "touch '$WORK/hp-gitcfg-ran'; cat"
git config filter.srhpev.smudge "touch '$WORK/hp-gitcfg-ran'; cat"
git config diff.external "touch '$WORK/hp-gitcfg-ran'; :"
printf 'CHECK_TEST="pnpm run test"\n' > .slickrails/config.sh
rm -f "$WORK/hp-gitcfg-ran"
HOME="$HP_HOME" SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1 sh "$KIT_DIR/install.sh" doctor >/dev/null 2>&1
HOME="$HP_HOME" SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1 sh "$KIT_DIR/scripts/status.sh" >/dev/null 2>&1
[ ! -f "$WORK/hp-gitcfg-ran" ] && ok "doctor/status: start no fsmonitor, filter or external diff from the repo's git config" \
  || fail "doctor/status: start no fsmonitor, filter or external diff from the repo's git config"
git status >/dev/null 2>&1; git diff >/dev/null 2>&1   # control: the same fixture does fire on plain git
[ -f "$WORK/hp-gitcfg-ran" ] && ok "doctor/status: the git config fixture is armed (plain git status fires it)" \
  || fail "doctor/status: the git config fixture is armed (plain git status fires it)"
git config --unset core.fsmonitor; git config --remove-section filter.srhpev; git config --unset diff.external
rm -f .gitattributes hp-gitcfg.txt; git rm -q --cached hp-gitcfg.txt >/dev/null 2>&1
# ...while an absolute folder outside the repo still counts for the check, and cannot swap doctor's own tools either
HP_XBIN="$WORK/hp-xbin"; hp_stub "$HP_XBIN" srhp-xtool extra
printf '#!/bin/sh\ntouch "%s/hp-evil-ran"\n' "$WORK" > "$HP_XBIN/awk"; chmod +x "$HP_XBIN/awk"
printf 'CHECK_TEST="srhp-xtool run"\nSLICKRAILS_EXTRA_PATH="%s"\n' "$HP_XBIN" > .slickrails/config.sh
rm -f "$WORK/hp-evil-ran" "$WORK/ran"
HP_OUT="$(HOME="$HP_HOME" SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1 sh "$KIT_DIR/install.sh" doctor 2>&1)"
HP_XBIN_P="$(cd -P "$HP_XBIN" && pwd -P)"
case "$HP_OUT" in *"ok"*"CHECK_TEST: srhp-xtool -> $HP_XBIN_P/srhp-xtool"*) ok "doctor: a tool in an absolute SLICKRAILS_EXTRA_PATH folder outside the repo is found";;
  *) fail "doctor: a tool in an absolute SLICKRAILS_EXTRA_PATH folder outside the repo is found ($(printf '%s' "$HP_OUT" | grep -i check_ | tr '\n' ' '))";; esac
[ ! -f "$WORK/hp-evil-ran" ] && [ ! -f "$WORK/ran" ] && ok "doctor: an absolute SLICKRAILS_EXTRA_PATH folder does not replace doctor's own tools" \
  || fail "doctor: an absolute SLICKRAILS_EXTRA_PATH folder does not replace doctor's own tools"
# Repro (SLI-333, review A2): a kit without templates/env.sh (a broken copy, a half-done upgrade) said "env.sh differs
# from the kit" and dropped the PATH check without a word. It says what is missing instead.
HP_KIT="$WORK/hp-kit-broken"; rm -rf "${HP_KIT:?}"; mkdir -p "$HP_KIT"
cp "$KIT_DIR/install.sh" "$KIT_DIR/VERSION" "$HP_KIT/"; cp -R "$KIT_DIR/stacks" "$KIT_DIR/templates" "$HP_KIT/"
rm -f "$HP_KIT/templates/env.sh"
cp "$KIT_DIR/templates/env.sh" .slickrails/env.sh
printf 'CHECK_TEST="pnpm run test"\n' > .slickrails/config.sh
HP_OUT="$(HOME="$HP_HOME" SHELL="$WORK/hp-hang-shell" SLICKRAILS_LOGIN_SHELL_TIMEOUT=1 sh "$HP_KIT/install.sh" doctor 2>&1)"
case "$HP_OUT" in *"WARN"*"kit env.sh missing, PATH probe skipped"*) ok "doctor: a kit without its env.sh says the PATH probe is skipped";;
  *) fail "doctor: a kit without its env.sh says the PATH probe is skipped ($(printf '%s' "$HP_OUT" | grep -i 'env.sh\|check_' | tr '\n' ' '))";; esac
case "$HP_OUT" in *"env.sh differs"*) fail "doctor: a kit without its env.sh does not call the repo's copy different";;
  *) ok "doctor: a kit without its env.sh does not call the repo's copy different";; esac

# ---- a tool that is really missing is not a red test (SLI-176) ----------------------------------------------------
# Repro: a check whose program is nowhere (exit 127 from the shell) was reported as "checks are red", like a failing
# test. Now the hook names the program, the hook's PATH and the fix; the Stop gate blocks once, then lets the session
# end with a loud warning (more blocks change nothing when the agent may not install it); pre-push stays red.
hp_repo hp-missing "srhp-missing run"
HP_OUT="$(hp_stop SLICKRAILS_KNOWN_DIRS=)"; HP_RC=$?
[ "$HP_RC" -eq 2 ] && case "$HP_OUT" in *"srhp-missing not found in the hook PATH ("*"SLICKRAILS_EXTRA_PATH"*) true;; *) false;; esac \
  && case "$HP_OUT" in *"checks are red"*) false;; *) true;; esac \
  && ok "missing tool: the Stop gate names the program, the hook PATH and the fix, not \"checks are red\"" \
  || fail "missing tool: the Stop gate names the program, the hook PATH and the fix, not \"checks are red\" (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"
HP_OUT="$(hp_stop SLICKRAILS_KNOWN_DIRS=)"; HP_RC=$?
[ "$HP_RC" -eq 0 ] && case "$HP_OUT" in *"WARNING"*"did NOT run"*"srhp-missing"*) true;; *) false;; esac \
  && ok "missing tool: the second stop at the same state lets the session end, with a loud warning" \
  || fail "missing tool: the second stop at the same state lets the session end, with a loud warning (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"
# the warning reaches the human as hook JSON (SLI-334): stderr of a Stop hook that exits 0 is shown to no one
HP_OUT="$(printf '{}' | env -i HOME="$HP_HOME" PATH="$HP_BASE" SLICKRAILS_KNOWN_DIRS= sh .slickrails/session-check.sh 2>/dev/null)"
stop_note "$HP_OUT" "the checks did NOT run: srhp-missing could not run" \
  && ok "missing tool: ...the warning is hook JSON (systemMessage) on stdout" \
  || fail "missing tool: ...the warning is hook JSON (systemMessage) on stdout ([$HP_OUT])"
# the program's name is handed on as a value, not read back from the wording of the message (review of PR #47,
# finding 5): a reworded message must not lose it
hp_repo hp-reworded "srhp-reworded run"
sed 's/not found in the hook PATH/is nowhere on the hook PATH/' .slickrails/env.sh > "$WORK/hp-env" && cat "$WORK/hp-env" > .slickrails/env.sh
hp_stop SLICKRAILS_KNOWN_DIRS= >/dev/null
HP_OUT="$(hp_stop SLICKRAILS_KNOWN_DIRS=)"; HP_RC=$?
[ "$HP_RC" -eq 0 ] && case "$HP_OUT" in *"did NOT run: srhp-reworded could not run"*) true;; *) false;; esac \
  && ok "missing tool: a reworded message does not lose the program's name at the next stop" \
  || fail "missing tool: a reworded message does not lose the program's name at the next stop (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"
# corepack is only suggested when package.json names a packageManager
case "$HP_OUT$(hp_stop SLICKRAILS_KNOWN_DIRS=)" in *corepack*) fail "missing tool: no corepack hint without packageManager";; *) ok "missing tool: no corepack hint without packageManager";; esac
printf '{"packageManager":"pnpm@9.0.0"}\n' > package.json
HP_OUT="$(hp_stop SLICKRAILS_KNOWN_DIRS=)"
case "$HP_OUT" in *"corepack enable"*) ok "missing tool: with packageManager in package.json the fix names corepack enable";;
  *) fail "missing tool: with packageManager in package.json the fix names corepack enable ($(printf '%s' "$HP_OUT" | tr '\n' ' '))";; esac
# a program that is there but not executable (exit 126)
hp_repo hp-noexec "./srhp-noexec.sh"
# (Git for Windows has no x-bit: it runs a file by its #! line, chmod -x changes nothing; asked of the file, not uname)
printf '#!/bin/sh\nexit 0\n' > srhp-noexec.sh; chmod -x srhp-noexec.sh
if [ -x srhp-noexec.sh ]; then printf 'SKIP  missing tool: a program that is not executable (exit 126) is named as such (skip: no x-bit on this filesystem)\n'
else
HP_OUT="$(hp_stop SLICKRAILS_KNOWN_DIRS=)"; HP_RC=$?
[ "$HP_RC" -eq 2 ] && case "$HP_OUT" in *"./srhp-noexec.sh"*"not executable"*) true;; *) false;; esac \
  && ok "missing tool: a program that is not executable (exit 126) is named as such" \
  || fail "missing tool: a program that is not executable (exit 126) is named as such (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"
fi
# a tool missing deeper down (the first word is found): the name comes from the shell's own message
hp_repo hp-deep "sh -c 'srhp-deeper --run'"
HP_OUT="$(hp_stop SLICKRAILS_KNOWN_DIRS=)"; HP_RC=$?
[ "$HP_RC" -eq 2 ] && case "$HP_OUT" in *"srhp-deeper not found in the hook PATH"*) true;; *) false;; esac \
  && ok "missing tool: a program missing inside the check is named from the shell's message" \
  || fail "missing tool: a program missing inside the check is named from the shell's message (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"
# a real red test stays "checks are red" and blocks again (exit 1 is no missing tool)
hp_repo hp-realred "sh -c 'exit 1'"
HP_OUT="$(hp_stop SLICKRAILS_KNOWN_DIRS=)$(hp_stop SLICKRAILS_KNOWN_DIRS=)"; HP_RC=$?
[ "$HP_RC" -eq 2 ] && case "$HP_OUT" in *"checks are red"*"block 2 of 3"*) true;; *) false;; esac \
  && ok "missing tool: a real red test is still \"checks are red\" and blocks again" \
  || fail "missing tool: a real red test is still \"checks are red\" and blocks again (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"
# pre-push: a missing tool stays red there, but with its own message
hp_repo hp-missing-push "srhp-missing run"
git add -A >/dev/null 2>&1; git commit -qm "work" --no-verify >/dev/null 2>&1
HP_OUT="$(printf 'refs/heads/main %s refs/heads/main 0000000000000000000000000000000000000000\n' "$(git rev-parse HEAD)" \
  | env -i HOME="$HP_HOME" PATH="$HP_BASE" SLICKRAILS_KNOWN_DIRS= sh .githooks/pre-push origin "$WORK/none.git" 2>&1)"; HP_RC=$?
[ "$HP_RC" -eq 1 ] && case "$HP_OUT" in *"srhp-missing not found in the hook PATH ("*"SLICKRAILS_EXTRA_PATH"*) true;; *) false;; esac \
  && ok "missing tool: pre-push blocks with the program's name and the fix" \
  || fail "missing tool: pre-push blocks with the program's name and the fix (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"

# pre-commit: a staged-lint tool that is missing (127) or not executable (126) is named with the fix, not "lint is red";
# the commit is still blocked (review of PR #47, finding 3: the spec says every hook). A real red lint stays red.
hp_lint() { # <name> <CHECK_LINT_STAGED>: staged change, pre-commit as an app starts it -> HP_OUT, HP_RC
  hp_repo "$1" "true"
  sed 's/^CHECK_LINT_STAGED=.*//' .slickrails/config.sh > "$WORK/hp-cfg"; printf 'CHECK_LINT_STAGED="%s"\n' "$2" >> "$WORK/hp-cfg"
  cp "$WORK/hp-cfg" .slickrails/config.sh; git add work.txt
  HP_OUT="$(env -i HOME="$HP_HOME" PATH="$HP_BASE" SLICKRAILS_KNOWN_DIRS= sh .githooks/pre-commit 2>&1)"; HP_RC=$?
}
hp_lint hp-lint-missing "srhp-lint-missing --staged"
[ "$HP_RC" -eq 1 ] && case "$HP_OUT" in *"srhp-lint-missing not found in the hook PATH ("*"SLICKRAILS_EXTRA_PATH"*"lint could not run"*) true;; *) false;; esac \
  && case "$HP_OUT" in *"lint is red"*) false;; *) true;; esac \
  && ok "missing tool: pre-commit names a missing lint program and the fix, not \"lint is red\"" \
  || fail "missing tool: pre-commit names a missing lint program and the fix, not \"lint is red\" (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"
hp_lint hp-lint-noexec "./srhp-lint.sh"
printf '#!/bin/sh\nexit 0\n' > srhp-lint.sh; chmod -x srhp-lint.sh
if [ -x srhp-lint.sh ]; then printf 'SKIP  missing tool: pre-commit names a lint program that is not executable (126) (skip: no x-bit on this filesystem)\n'
else
HP_OUT="$(env -i HOME="$HP_HOME" PATH="$HP_BASE" SLICKRAILS_KNOWN_DIRS= sh .githooks/pre-commit 2>&1)"; HP_RC=$?
[ "$HP_RC" -eq 1 ] && case "$HP_OUT" in *"./srhp-lint.sh"*"not executable"*"lint could not run"*) true;; *) false;; esac \
  && ok "missing tool: pre-commit names a lint program that is not executable (126)" \
  || fail "missing tool: pre-commit names a lint program that is not executable (126) (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"
fi
hp_lint hp-lint-red "sh -c 'exit 1'"
[ "$HP_RC" -eq 1 ] && case "$HP_OUT" in *"lint is red"*) true;; *) false;; esac \
  && ok "missing tool: a real red lint in pre-commit is still \"lint is red\"" \
  || fail "missing tool: a real red lint in pre-commit is still \"lint is red\" (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"

# pre-commit without gitleaks: one yellow line, the pattern scan still runs; with gitleaks: no such line
hp_repo hp-nogitleaks "true"
printf 'y\n' > staged.txt; git add staged.txt
HP_OUT="$(env -i HOME="$HP_HOME" PATH="$HP_BASE" SLICKRAILS_KNOWN_DIRS= sh .githooks/pre-commit 2>&1)"; HP_RC=$?
[ "$HP_RC" -eq 0 ] && case "$HP_OUT" in *"gitleaks not found"*"pattern scan"*) true;; *) false;; esac \
  && ok "missing tool: pre-commit without gitleaks says so (only the pattern scan runs)" \
  || fail "missing tool: pre-commit without gitleaks says so (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"
mkdir -p "$WORK/hp-gl"; printf '#!/bin/sh\nexit 0\n' > "$WORK/hp-gl/gitleaks"; chmod +x "$WORK/hp-gl/gitleaks"
HP_OUT="$(env -i HOME="$HP_HOME" PATH="$HP_BASE:$WORK/hp-gl" SLICKRAILS_KNOWN_DIRS= sh .githooks/pre-commit 2>&1)"; HP_RC=$?
[ "$HP_RC" -eq 0 ] && case "$HP_OUT" in *"gitleaks not found"*) false;; *) true;; esac \
  && ok "missing tool: pre-commit with gitleaks has no such line" \
  || fail "missing tool: pre-commit with gitleaks has no such line (exit $HP_RC: $(printf '%s' "$HP_OUT" | tr '\n' ' '))"

if [ "${HP_STANDALONE:-0}" = "1" ]; then
  echo ""; echo "hook-path tests: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
fi
