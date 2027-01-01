# shellcheck shell=sh
# slickrails: the PATH for the hooks. Sourced (not run) by session-check.sh, pre-push and pre-commit after config.sh.
#
# Why: a hook inherits the PATH of whoever starts it. An app (Claude Code from a launcher, Codex, GitHub Desktop, an
# IDE) never read ~/.zshrc, so pnpm, nvm's node, volta or mise are missing there and a green suite turns red with
# "command not found". So the hooks build their PATH themselves:
#   1. SLICKRAILS_EXTRA_PATH (config.sh) in front: the way out for anything else, set on purpose
#   2. known tool directories at the END, only if they exist and are missing: a tool already on PATH always wins.
#      SLICKRAILS_KNOWN_DIRS (environment), when set, replaces that list: colon-separated, empty = search none
#      (a switch for tests that simulate "not installed anywhere", and an emergency switch; not a feature)
#   3. still missing the first word of a check: the PATH of the interactive login shell ($SHELL -ilc), at most
#      SLICKRAILS_LOGIN_SHELL_TIMEOUT seconds (default 3), cached per repository; also appended at the end
# Nothing here writes to the user's shell profile. Every name is prefixed: this runs inside the hooks' own shell.

# _sr_append <dir>: add a directory at the end of PATH, if it exists and is not there yet
_sr_append() {
  [ -n "$1" ] && [ -d "$1" ] || return 0
  case ":${PATH:-}:" in *":$1:"*) return 0;; esac
  PATH="${PATH:+$PATH:}$1"
}

# _sr_newest <dir>: the newest version directory in <dir> (v20.3.0 over v9.11.2: compared as numbers)
_sr_newest() {
  [ -d "$1" ] || return 0
  for _sr_d in "$1"/*; do
    [ -d "$_sr_d" ] && printf '%s\n' "${_sr_d##*/}"
  done | sed -n 's/^v\{0,1\}\([0-9][0-9]*\)\.\([0-9][0-9]*\)\.\([0-9][0-9]*\).*$/\1 \2 \3 &/p' \
       | sort -k1,1n -k2,2n -k3,3n | tail -1 | awk '{ print $4 }'
}

_sr_known() {
  if [ -n "${SLICKRAILS_KNOWN_DIRS+set}" ]; then _sr_merge "$SLICKRAILS_KNOWN_DIRS"; return 0; fi
  _sr_append "${PNPM_HOME:-}"
  if [ -n "${HOME:-}" ]; then
    _sr_append "$HOME/Library/pnpm"
    _sr_append "$HOME/.local/share/pnpm"
    _sr_append "${VOLTA_HOME:-$HOME/.volta}/bin"
    _sr_append "${MISE_DATA_DIR:-$HOME/.local/share/mise}/shims"
    _sr_nvm="${NVM_DIR:-$HOME/.nvm}/versions/node"
    _sr_v="$(_sr_newest "$_sr_nvm")"; [ -n "$_sr_v" ] && _sr_append "$_sr_nvm/$_sr_v/bin"
    _sr_fnm="${FNM_DIR:-$HOME/.local/share/fnm}/node-versions"
    _sr_v="$(_sr_newest "$_sr_fnm")"; [ -n "$_sr_v" ] && _sr_append "$_sr_fnm/$_sr_v/installation/bin"
    _sr_append "$HOME/.bun/bin"
  fi
  _sr_append /opt/homebrew/bin
  _sr_append /usr/local/bin
  if [ -n "${HOME:-}" ]; then
    _sr_append "$HOME/.cargo/bin"
    _sr_append "$HOME/.local/bin"
    _sr_append "$HOME/.npm-global/bin"
  fi
}

# slickrails_first_word <command line>: the program it starts. Skipped in front: VAR=value, an opening parenthesis and
# `cd <folder> &&` (or `;`): a check in a folder reads (cd web && pnpm test), and its program is pnpm.
slickrails_first_word() {
  printf '%s\n' "$1" | awk '{
    s = $0
    while (1) {
      sub(/^[ \t(]+/, "", s)
      if (match(s, /^[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|\047[^\047]*\047|[^ \t]*)/)) { s = substr(s, RLENGTH + 1); continue }
      if (match(s, /^cd[ \t]+("[^"]*"|\047[^\047]*\047|[^ \t;&|()]+)[ \t]*(&&|;)/)) { s = substr(s, RLENGTH + 1); continue }
      break
    }
    if (match(s, /^[^ \t;&|()]+/)) { print substr(s, 1, RLENGTH); exit }
  }'
}

# _sr_missing <command line>...: true when the first word of one of them is a plain name that PATH does not resolve
# (a path like ./gradlew does not depend on PATH; something like `(` or `{` is no program)
_sr_missing() {
  for _sr_c in "$@"; do
    _sr_w="$(slickrails_first_word "$_sr_c")"
    case "$_sr_w" in ""|*[!A-Za-z0-9._+-]*) continue;; esac
    command -v "$_sr_w" >/dev/null 2>&1 || return 0
  done
  return 1
}

# _sr_merge <path list>: append its entries that PATH does not have yet
_sr_merge() {
  _sr_ifs="$IFS"; IFS=:
  for _sr_e in $1; do IFS="$_sr_ifs"; case "$_sr_e" in /*) _sr_append "$_sr_e";; esac; IFS=:; done
  IFS="$_sr_ifs"
}

# _sr_login_path: print the PATH of the interactive login shell, or nothing (no $SHELL, error, or over the timeout)
_sr_login_path() {
  _sr_sh="${SHELL:-}"
  [ -n "$_sr_sh" ] && [ -x "$_sr_sh" ] || return 0
  _sr_max="${SLICKRAILS_LOGIN_SHELL_TIMEOUT:-}"
  case "$_sr_max" in ""|*[!0-9]*) _sr_max=3;; esac
  _sr_out="$(mktemp "${TMPDIR:-/tmp}/slickrails-path.XXXXXX")" || return 0
  # a profile may print anything: only the marked line counts ($PATH is the login shell's, hence single quotes)
  # shellcheck disable=SC2016
  "$_sr_sh" -ilc 'printf "\n__SLICKRAILS_PATH__=%s\n" "$PATH"' </dev/null >"$_sr_out" 2>/dev/null &
  _sr_pid=$!
  _sr_i=0
  while kill -0 "$_sr_pid" 2>/dev/null; do
    if [ "$_sr_i" -ge $((_sr_max * 10)) ]; then
      pkill -TERM -P "$_sr_pid" 2>/dev/null; kill -TERM "$_sr_pid" 2>/dev/null; break
    fi
    # a sleep that takes whole seconds only (POSIX asks no more) fails at once: then a second, counted as ten
    if sleep 0.1 2>/dev/null; then _sr_i=$((_sr_i + 1)); else sleep 1; _sr_i=$((_sr_i + 10)); fi
  done
  sed -n 's/^__SLICKRAILS_PATH__=//p' "$_sr_out" | tail -1
  rm -f "$_sr_out"
}

# slickrails_path <command line>...: build PATH for the hook; the arguments are the checks it is about to run
slickrails_path() {
  if [ -n "${SLICKRAILS_EXTRA_PATH:-}" ]; then PATH="$SLICKRAILS_EXTRA_PATH${PATH:+:$PATH}"; fi
  _sr_known
  export PATH
  _sr_missing "$@" || return 0
  _sr_cache="$(git rev-parse --git-common-dir 2>/dev/null)/slickrails-login-path"
  [ "$_sr_cache" = "/slickrails-login-path" ] && _sr_cache=""
  if [ -n "$_sr_cache" ] && [ -f "$_sr_cache" ]; then
    _sr_merge "$(cat "$_sr_cache" 2>/dev/null)"
    export PATH
    _sr_missing "$@" || return 0
  fi
  # not cached, or the cache does not help (a tool installed since): ask the login shell once more
  _sr_lp="$(_sr_login_path)"
  [ -n "$_sr_lp" ] || return 0
  [ -n "$_sr_cache" ] && printf '%s\n' "$_sr_lp" > "$_sr_cache" 2>/dev/null
  _sr_merge "$_sr_lp"
  export PATH
  return 0
}

# slickrails_resolve <command line>: for `slickrails doctor` — "<word> <path>" or "<word>" when it is not found
slickrails_resolve() {
  slickrails_path "$1"
  _sr_w="$(slickrails_first_word "$1")"
  printf '%s %s\n' "$_sr_w" "$(command -v "$_sr_w" 2>/dev/null)"
}

# slickrails_tool_missing <exit status> <output file or ""> <command line>...: a check that ended with 126 or 127 (the
# shell's "not executable" / "not found") did not fail, it could not run. Prints what is missing, the hook's PATH and
# the fix, and returns true; any other status is a real result and returns false without a word.
# The name comes from the first word of a check when PATH does not resolve it, else from the shell's own message; it is
# also left in SLICKRAILS_MISSING_TOOL (empty when unknown), so a caller need not read it back out of the wording.
slickrails_tool_missing() {
  case "$1" in 126|127) ;; *) return 1;; esac
  _sr_rc="$1"; _sr_of="$2"; shift 2
  _sr_tool=""
  for _sr_c in "$@"; do
    _sr_w="$(slickrails_first_word "$_sr_c")"
    case "$_sr_w" in
      "") ;;
      */*) [ -e "$_sr_w" ] && [ ! -x "$_sr_w" ] && { _sr_tool="$_sr_w"; break; } ;;
      *[!A-Za-z0-9._+-]*) ;;
      *) command -v "$_sr_w" >/dev/null 2>&1 || { _sr_tool="$_sr_w"; break; } ;;
    esac
  done
  if [ -z "$_sr_tool" ] && [ -n "$_sr_of" ] && [ -f "$_sr_of" ]; then
    # bash: "x: command not found", dash: "x: not found", zsh: "command not found: x", 126: "x: Permission denied"
    _sr_tool="$(sed -n -e 's/.*command not found: *\([^ ]*\).*/\1/p' \
                       -e 's/.*[ :]\([^ :]\{1,\}\): \(command \)\{0,1\}not found.*/\1/p' \
                       -e 's/.*[ :]\([^ :]\{1,\}\): Permission denied.*/\1/p' "$_sr_of" | tail -n 1)"
  fi
  if [ "$_sr_rc" = "126" ]; then
    echo "slickrails: ${_sr_tool:-a program the check calls} is not executable (exit 126) — the check could not run, this is no test result."
    echo "Fix: chmod +x ${_sr_tool:-<the program>}, or call it through its interpreter (sh ..., node ...)."
  else
    echo "slickrails: ${_sr_tool:-a program the check calls} not found in the hook PATH ($PATH) — the check could not run, this is no test result."
    echo "Fix: put the directory that holds it (in a terminal: command -v ${_sr_tool:-<program>}) into SLICKRAILS_EXTRA_PATH in .slickrails/config.sh."
    grep -q '"packageManager"' package.json 2>/dev/null \
      && echo "     package.json names a packageManager: corepack enable installs pnpm/yarn in that version."
  fi
  # shellcheck disable=SC2034  # read by the caller (session-check.sh), which sources this file
  SLICKRAILS_MISSING_TOOL="$_sr_tool"
  return 0
}

# slickrails_arch_missing <command line>: for CHECK_ARCH (the boundary check). A known boundary tool in the command
# that is not there is no red test: prints what to install (one line) and returns true; otherwise false, silently.
# Looked up, never run. `npx depcruise` would fetch the tool from the network (past the package check), so the suggested
# commands say `npx --no-install` and this finds the tool in node_modules/.bin first. Only a bare call from the repo root
# (optionally through .slickrails/php-check.sh, or ../.slickrails/php-check.sh as suggested for a PHP app in a folder) is
# judged: a command that changes into a subfolder or names the tool by its path is run as it is, and a failed start there
# still gets the generic missing-tool message (exit 126/127).
slickrails_arch_missing() {
  _sr_arch="${1#sh .slickrails/php-check.sh }"
  _sr_arch="${_sr_arch#sh ../.slickrails/php-check.sh }"
  case "$_sr_arch" in
    "npx --no-install depcruise "*|"npx --no-install depcruise"|"npx depcruise "*|"depcruise "*|"depcruise")
      { [ -x node_modules/.bin/depcruise ] || command -v depcruise >/dev/null 2>&1; } \
        || { echo "depcruise not found — npm install --save-dev dependency-cruiser (dev dependency)"; return 0; };;
    "lint-imports "*|"lint-imports")
      command -v lint-imports >/dev/null 2>&1 \
        || { echo "lint-imports not found — pip install import-linter (dev dependency; activate the virtual environment if the project has one)"; return 0; };;
    "vendor/bin/deptrac "*|"vendor/bin/deptrac"|"deptrac "*|"deptrac")
      { [ -f vendor/bin/deptrac ] || command -v deptrac >/dev/null 2>&1; } \
        || { echo "deptrac not found — composer require --dev deptrac/deptrac (dev dependency)"; return 0; };;
  esac
  return 1
}
