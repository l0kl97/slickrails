#!/bin/sh
# slickrails: PreToolUse hook for Claude Code and Codex — stops an agent from bypassing the guardrails or destroying
# work. A written rule ("never --no-verify") is an instruction; this makes the obvious cases fail on the spot.
# It is a hint, not a boundary: an agent can still get around it (a script that contains the command, a shell
# variable holding it, a path spelled differently). The server-side checks (CI, branch protection) are what hold.
#
# Blocks (exit 2), for a Bash call:
#   bypass       `git ... --no-verify` (also abbreviated: git accepts unique prefixes), `git commit -n`, a
#                `SLICKRAILS_SKIP=` assignment, switching git hooks off through core.hooksPath
#   guardrails   writing to the files that hold them (rm/mv/cp/tee/sed -i/... or a `>` redirect onto
#                .slickrails/*.sh, .githooks/, .git/hooks/, .claude/settings(.local).json, .codex/hooks.json)
#   destructive  git reset --hard, git clean -f, git push --force (any forced push onto main/master), git checkout/
#                restore of everything, rm -r on / ~ $HOME . .. * .git, database resets and DROP/TRUNCATE
# and for an edit tool (Edit, Write, MultiEdit, NotebookEdit): a file_path that is one of the guardrail files.
# With jq (or node) the hook JSON is parsed and quoted text (commit messages, echo strings) is not taken for a
# command; without both the raw JSON is matched, which also catches mentions inside quotes.
# The way out belongs to the human (an agent cannot set the hook's environment from inside a Bash call): start the
# agent with SLICKRAILS_ALLOW_BYPASS=1 (bypass, guardrails) or SLICKRAILS_ALLOW_DESTRUCTIVE=1, or run the
# destructive command yourself (Claude Code: `! <command>`).

set -u

IN="$(cat 2>/dev/null || true)"

# hint <lines>: a note for agent and human. Every note is collected here and handed out when the guard ends (leave):
# stderr of a hook that exits 0 reaches neither Claude nor Codex, so on exit 0 the notes are hook JSON on stdout —
# systemMessage for the human, additionalContext for the agent (both hosts read that shape); on exit 2 they join the
# block reason on stderr, which the agent reads.
HINTS=""; HINT_NAMES=""; MARK=""; SID=""
hint() { HINTS="${HINTS:+$HINTS
}$1"; }
# hint_once <name> <text>: a note at most once per session. The session is the hook JSON's session_id, else the host
# process that runs the hooks (host_key). The marker lives in the git dir, outside a repo in the user's cache folder
# (never in the current folder); with neither, the note comes every time rather than never. It is written only once
# the note is out, so a note that never left does not use up the session's one.
hint_once() {
  SID="$(printf '%s' "$IN" | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  [ -n "$SID" ] || SID="$(host_key)"
  if HD="$(git rev-parse --git-common-dir 2>/dev/null)"; then MARK="$HD/slickrails-hint"
  else
    CD="${HOME:+$HOME/.cache}"
    case "${XDG_CACHE_HOME:-}" in
      /*) CD="$XDG_CACHE_HOME";;
      [A-Za-z]:[\\/]*) command -v cygpath >/dev/null 2>&1 && CD="$XDG_CACHE_HOME";;
    esac
    MARK="${CD:+$CD/slickrails/hint}"
  fi
  [ -n "$MARK" ] && [ "$(cat "$MARK-$1" 2>/dev/null)" = "$SID" ] && return 0
  hint "slickrails: $2"; HINT_NAMES="$HINT_NAMES $1"
}
# host_key: the first ancestor of this hook that is no shell (the host may start it through sh -c, env, a launcher
# script) — its PID and start time, so a reused PID is another session. Without ps -o (Git Bash): the parent's PID.
host_key() {
  HP="$PPID"; HN=0
  while [ "$HN" -lt 10 ]; do
    HC="$(ps -o comm= -p "$HP" 2>/dev/null)" || break
    case "${HC##*/}" in
      sh|-sh|bash|-bash|dash|-dash|zsh|-zsh|ash|ksh|mksh|busybox|env) ;;
      "") break;;
      *) printf 'host-%s-%s' "$HP" "$(ps -o lstart= -p "$HP" 2>/dev/null | tr -d ' ')"; return 0;;
    esac
    HP="$(ps -o ppid= -p "$HP" 2>/dev/null | tr -d ' ')"
    case "$HP" in ""|0|1) break;; esac
    HN=$((HN + 1))
  done
  printf 'host-%s' "$PPID"
}
# mark_used: the notes are out, so each one's marker gets this session (a cache folder is made if it is not there)
mark_used() {
  [ -n "$MARK" ] || return 0
  mkdir -p "$(dirname "$MARK")" 2>/dev/null
  for N in $HINT_NAMES; do printf '%s\n' "$SID" > "$MARK-$N" 2>/dev/null; done
}
# a JSON string body from stdin, without jq or node (one of the notes is that neither is there)
json_str() {
  tr -d '\r' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/	/\\t/g' | tr -d '\001-\010\013-\037' \
    | awk '{ printf "%s%s", (NR > 1 ? "\\n" : ""), $0 }'
}
# leave <rc>: every way out of the guard, so the notes go along (no EXIT trap: bash as sh runs it in the forked side
# of a pipeline too, e.g. `printf | grep -q`)
leave() {
  if [ -n "$HINTS" ]; then
    if [ "$1" = "0" ]; then
      J="$(printf '%s\n' "$HINTS" | json_str)"
      printf '{"systemMessage":"%s","hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"%s"}}\n' "$J" "$J" \
        && mark_used
    elif printf '%s\n' "$HINTS" >&2; then
      mark_used
    fi
  fi
  exit "$1"
}

# A fresh clone has no active git hooks: core.hooksPath is local git config and is never cloned. An agent's first tool
# call in such a clone switches them on. Only when nothing is set (another hook manager's path is left alone), and
# only in the repository this guard belongs to: a foreign repo the agent cloned and entered keeps its hooks off.
# Hooks of another tool in git's default folder (.git/hooks, not *.sample) would stop running: then only a note.
foreign_default_hooks() {
  FD="$(git rev-parse --git-path hooks 2>/dev/null)" || return 1
  for F in "$FD"/*; do case "$F" in *.sample) continue;; esac; [ -f "$F" ] && [ -x "$F" ] && return 0; done
  return 1
}
ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [ -n "$ROOT" ] && [ "$(cd "$ROOT" 2>/dev/null && pwd -P)" = "$(cd "$(dirname "$0")/.." 2>/dev/null && pwd -P)" ] \
   && [ -f "$ROOT/.githooks/pre-commit" ] && [ -z "$(git config core.hooksPath 2>/dev/null || true)" ]; then
  if foreign_default_hooks; then
    hint_once hookschain "the slickrails git hooks are NOT active: $(git rev-parse --git-path hooks) has another tool's hooks, which core.hooksPath would switch off. The guard does not let you write there: ask the human to add sh .githooks/<hook> \"\$@\" to each $(git rev-parse --git-path hooks)/<hook> (e.g. sh .githooks/pre-commit \"\$@\"; the same for commit-msg, pre-push, post-merge)."
  else
    git config core.hooksPath .githooks 2>/dev/null \
      && hint "slickrails: the git hooks were not active in this clone — switched on (core.hooksPath = .githooks)."
  fi
fi

# Parse tool, file path and command out of the hook JSON with jq or node (one line each for tool and path, the rest is
# the command: it may span lines); only if neither can, match the raw JSON. \r: jq on Windows ends lines with \r\n.
PARSED=0; TOOL=""; CMD=""; FPATH=""
if command -v jq >/dev/null 2>&1; then
  OUT="$(printf '%s' "$IN" | jq -r 'def s: if type == "string" then . else "" end;
    (.tool_name | s | gsub("\n"; " ")), (.tool_input.file_path // .tool_input.notebook_path | s | gsub("\n"; " ")),
    (.tool_input.command | s)' 2>/dev/null)" && PARSED=1
elif command -v node >/dev/null 2>&1; then
  OUT="$(printf '%s' "$IN" | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>{try{const o=JSON.parse(d)||{},i=o.tool_input||{},s=(v)=>typeof v==="string"?v:"";process.stdout.write([s(o.tool_name).replace(/\n/g," "),s(i.file_path||i.notebook_path).replace(/\n/g," "),s(i.command)].join("\n"))}catch(e){process.exit(1)}})' 2>/dev/null)" && PARSED=1
else
  hint_once noparser "jq and node not found in the hook PATH — the guard matches the raw hook JSON (quoted text can block too). Install jq."
fi
if [ "$PARSED" = "1" ]; then
  TOOL="$(printf '%s\n' "$OUT" | sed -n 1p | tr -d '\r')"; FPATH="$(printf '%s\n' "$OUT" | sed -n 2p | tr -d '\r')"
  CMD="$(printf '%s\n' "$OUT" | sed '1,2d')"
fi

BYPASS_OK=0; [ "${SLICKRAILS_ALLOW_BYPASS:-0}" = "1" ] && BYPASS_OK=1
DESTROY_OK=0; [ "${SLICKRAILS_ALLOW_DESTRUCTIVE:-0}" = "1" ] && DESTROY_OK=1

# the guardrail files: as a whole path (edit tools) and as a word inside a command (followed by a quote, space or end)
GUARD_PATH='(^|/)(\.slickrails/[^/]*\.sh|\.githooks(/.*)?|\.git/hooks(/.*)?|\.claude/settings(\.local)?\.json|\.codex/hooks\.json)$'
# (the folders count as a whole too: rm -rf .slickrails takes every guardrail with it)
# (a glob inside them counts as the folder, unless it ends in a foreign extension: .slickrails/* yes, .slickrails/*.bak no)
GUARD_WORD='(^|[[:space:]"'"'"'/=>])(\.(slickrails|githooks|claude|codex)/[^[:space:]"'"'"']*[*?[]([^[:space:]"'"'"'.]*|[^[:space:]"'"'"']*\.(sh|json))|\.slickrails(/([^/[:space:]"'"'"']*\.sh)?)?|\.githooks(/[^[:space:]"'"'"']*)?|\.git/hooks(/[^[:space:]"'"'"']*)?|\.claude(/settings(\.local)?\.json|/)?|\.codex(/hooks\.json|/)?)(["'"'"'[:space:]]|$)'
# git's own hook folder runs whatever lands there, and one executable file in it keeps the switch-on above from ever
# happening: .git/hooks counts as a guardrail. Where it is not ./.git/hooks (a worktree, a separate git dir) its
# absolute path counts too. Taken from --git-common-dir, not --git-path hooks: that one follows core.hooksPath.
GCD="$(git rev-parse --git-common-dir 2>/dev/null)" || GCD=""
for D0 in "$(cd "$GCD" 2>/dev/null && pwd)" "$(cd "$GCD" 2>/dev/null && pwd -P)"; do
  [ -n "$GCD" ] && [ -n "$D0" ] || continue
  # Git for Windows: the MSYS shell spells it /d/a/x/.git, git.exe and the edit tools D:/a/x/.git; both count
  DM=""; command -v cygpath >/dev/null 2>&1 && DM="$(cygpath -m "$D0" 2>/dev/null)"
  for D in "$D0" "$DM"; do
    [ -n "$D" ] || continue
    D="$(printf '%s/hooks' "$D" | sed 's/[][\.*^$+?(){}|]/\\&/g')"
    # Windows drive paths are case-insensitive throughout. Keep the POSIX path patterns case-sensitive.
    case "$D" in [A-Za-z]:/*)
      D="$(printf '%s\n' "$D" | LC_ALL=C awk '{
        for (i = 1; i <= length($0); i++) {
          c = substr($0, i, 1)
          if (c ~ /[A-Za-z]/) printf "[%s%s]", toupper(c), tolower(c)
          else printf "%s", c
        }
      }')";;
    esac
    GUARD_PATH="$GUARD_PATH|^$D(/.*)?\$"
    GUARD_WORD="$GUARD_WORD|(^|[[:space:]\"'=>])$D(/[^[:space:]\"']*)?([\"'[:space:]]|\$)"
  done
done

# normpath: the same folder has more than one spelling (.git//hooks, .git/./hooks): fold /./ and // before a match
normpath() { sed -e ':d' -e 's#/\./#/#g' -e 'td' -e 's#//*#/#g'; }

block_guardrails() {
  {
    echo "slickrails: blocked — $1 is one of the files that hold the guardrails (hooks, checks, agent hook settings)."
    echo "Changing them is the human's call: ask them to edit it, or to start the session with SLICKRAILS_ALLOW_BYPASS=1."
  } >&2
  leave 2
}

# edit tools: only the target path matters
case "$TOOL" in
  Edit|Write|MultiEdit|NotebookEdit)
    [ "$BYPASS_OK" = "1" ] && leave 0
    printf '%s' "$FPATH" | tr '\134' '/' | normpath | grep -Eq "$GUARD_PATH" && block_guardrails "$FPATH"
    leave 0;;
esac
if [ "$PARSED" = "0" ] && printf '%s' "$IN" | grep -Eq '"tool_name"[[:space:]]*:[[:space:]]*"(Edit|Write|MultiEdit|NotebookEdit)"'; then
  [ "$BYPASS_OK" = "1" ] && leave 0
  printf '%s' "$IN" | normpath | grep -Eq '(\.slickrails/[^/"]*\.sh|\.githooks/[^"]*|\.git/hooks/[^"]*|\.claude/settings(\.local)?\.json|\.codex/hooks\.json)"' \
    && block_guardrails "a guardrail file"
  leave 0
fi
# What is left of a command once everything that is not a shell word is gone: text inside '...' and "...", comments,
# and heredoc bodies (commit messages are usually written that way). One pass that follows the shell's own rules:
# quotes and backslash escapes are tracked, `<<` only opens a heredoc outside quotes and comments (`<<<` is a
# here-string and opens none), `<<WORD` ends at a line that is exactly WORD, `<<-WORD` at a line that is WORD after
# leading TABs, several heredocs on one line are consumed in order. Output: the remaining words, one line per command
# line (a line ending in \ or inside an open quote continues), so a pattern never runs from one command into the next.
# `scan_command redir` prints only the targets of > outside quotes (a quoted target is kept whole).
# `scan_command keep` keeps the quoted text (paths and SQL often sit in quotes) and puts every simple command on its
# own line: ; & | ( ) outside quotes end one, inside quotes they are text (psql -c "BEGIN; DROP TABLE x").
scan_command() {
  awk -v mode="${1:-}" '
    # put: quoted text is kept in keep mode, and in redir mode while a redirect target is being read
    function put(s) { if (keep || (rd && tgt == 2)) out = out s }
    BEGIN { SQ = "\047"; DQ = "\042"; inq = ""; out = ""; hdcount = 0; hdi = 0
            keep = (mode == "keep" || mode == "kraw"); kraw = (mode == "kraw"); rd = (mode == "redir"); tgt = 0 }
    {
      if (hdcount > 0) {                       # inside heredoc bodies: drop lines until the terminator
        t = $0
        if (hddash[hdi]) sub(/^\t+/, "", t)
        if (t == hd[hdi]) { hdi++; if (hdi > hdcount) { hdcount = 0; hdi = 0 } }
        next
      }
      line = $0; L = length(line); i = 1; cont = 0
      while (i <= L) {
        c = substr(line, i, 1)
        if (inq == SQ) { put(c); if (c == SQ) inq = ""; i++; continue }
        if (inq == DQ) {
          if (c == "\\") { put(substr(line, i, 2)); i += 2; continue }
          put(c); if (c == DQ) inq = ""; i++; continue
        }
        if (c == "\\") { if (kraw) put(substr(line, i, 2)); if (i == L) cont = 1; i += 2; continue }
        if (c == SQ || c == DQ) { if (rd && tgt == 1) tgt = 2; put(c); inq = c; i++; continue }
        if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t;&|(]/)) break
        if (c == "<" && substr(line, i, 2) == "<<") {
          if (substr(line, i, 3) == "<<<") { i += 3; continue }
          j = i + 2; dash = 0
          if (substr(line, j, 1) == "-") { dash = 1; j++ }
          while (substr(line, j, 1) ~ /[ \t]/) j++
          rest = substr(line, j); word = ""; q = substr(rest, 1, 1)
          if (q == SQ || q == DQ) {
            k = index(substr(rest, 2), q)
            if (k > 0) { word = substr(rest, 2, k - 1); j += k + 1 }
          } else if (match(rest, /^\\?[A-Za-z_][A-Za-z0-9_]*/)) {
            word = substr(rest, 1, RLENGTH); sub(/^\\/, "", word); j += RLENGTH
          }
          if (word != "") { hdcount++; hd[hdcount] = word; hddash[hdcount] = dash; i = j; continue }
          i += 2; continue
        }
        if (keep && c ~ /[;&|()]/) { out = out "\n"; i++; continue }   # a separator outside quotes ends a command
        if (rd) {   # only the word after a > outside quotes, one per line (2>&1: the & ends it)
          if (c == ">") { if (tgt == 2) out = out "\n"; tgt = 1 }
          else if (c ~ /[ \t;&|()<]/) { if (tgt == 2) out = out "\n"; if (c != " " && c != "\t") tgt = 0; else if (tgt == 2) tgt = 0 }
          else if (tgt >= 1) { tgt = 2; out = out c }
          i++; continue
        }
        out = out c; i++
      }
      if (rd && tgt == 2 && !cont && inq == "") { out = out "\n"; tgt = 0 }
      out = out ((cont || inq != "") ? " " : "\n")   # a line is a command, unless it continues (\ or an open quote)
      if (hdcount > 0 && hdi == 0) hdi = 1
    }
    END { printf "%s\n", out }'
}

if [ "$PARSED" = "1" ]; then
  TEXT="$(printf '%s\n' "$CMD" | scan_command)"
  KEEP="$(printf '%s\n' "$CMD" | scan_command keep)"
  REDIR="$(printf '%s\n' "$CMD" | scan_command redir)"   # the targets of > outside quotes, one per line
else
  TEXT="$IN"
  KEEP="$(printf '%s' "$IN" | sed 's/.*"command"[[:space:]]*:[[:space:]]*"//' | awk '{ gsub(/[;&|()]/, "\n"); print }')"
  REDIR="$(printf '%s\n' "$KEEP" | sed -n 's/.*>[[:space:]]*//p')"
fi
# simple commands, one per line, without leading assignments and wrappers (sudo, env, command, exec, nohup, time)
strip_leading() { sed -E -e 's/^[[:space:]]*//' \
  -e ':w' -e "s/^(([A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|'[^']*'|[^[:space:]\"'])*|sudo|env|command|exec|nohup|time)[[:space:]]+)//" -e 'tw'; }
SEGS="$(printf '%s\n' "$KEEP" | strip_leading)"

GIT='(^|[^[:alnum:]_.-])git[[:space:]]'   # the word git (not lazygit, not .github), followed by a space
match() { printf '%s' "$TEXT" | grep -Eq "$1"; }
seg()   { printf '%s\n' "$SEGS" | grep -E "$1"; }   # the simple commands that match <regex>

# A core.hooksPath override for one command (-c, or GIT_CONFIG_PARAMETERS / GIT_CONFIG_KEY_<n> in the environment;
# config keys ignore case) is a bypass unless every git command it applies to cannot commit or push: review roles
# fetch, check out and add worktrees of a foreign PR with the override so that PR's hooks do not run. Judged per
# simple command (SEGS), after git's own options (-C <path>, -c <k=v>, --git-dir=..., --no-pager, ...); the
# environment forms apply to every git command of the line. Anything not on the list, or not a plain `git`, is blocked.
hookspath_override_blocked() {
  HP_ENV=0; HP_C=0
  # The shell reassembles words (core.hooks\Path, core.hooks"P"ath, 'core.hooks'Path): everything below looks at a
  # copy of the line with every backslash and quote deleted, so a split key cannot slip past a check. (A key built
  # from a variable, ${K}Path, is not seen: a pattern guard cannot evaluate the shell.)
  # (KEEP drops an escaped character, so the copy comes from a scan that keeps backslashes.)
  if [ "$PARSED" = "1" ]; then KRAW="$(printf '%s\n' "$CMD" | scan_command kraw)"; else KRAW="$KEEP"; fi
  NORM="$(printf '%s\n' "$KRAW" | sed "s/[\\\\\"']//g")"
  SEGN="$(printf '%s\n' "$NORM" | strip_leading)"
  printf '%s\n' "$NORM" | grep -Eiq 'GIT_CONFIG_(PARAMETERS=.*core\.hookspath|KEY_[0-9]+=core\.hookspath)' && HP_ENV=1
  printf '%s' "$TEXT" | grep -Eiq 'core\.hookspath=' && HP_C=1
  # the option itself, anchored, so a commit message that merely mentions the setting does not count
  printf '%s\n' "$NORM" | grep -Eiq '(^|[[:space:]])(-c[[:space:]]*|--config[[:space:]=]*)core\.hookspath=' && HP_C=1
  [ "$HP_ENV$HP_C" = "00" ] && return 1
  # Only the bare override is allowed: other config, variables and options change what git runs (core.fsmonitor,
  # filter.*.smudge, core.sshCommand, GIT_ALLOW_PROTOCOL=ext, --exec-path, GIT_CONFIG_GLOBAL, HOME, PATH, ...) and the
  # programs inherit the switch-off. So on a line with the override NO variable is assigned (an allowlist: inline,
  # export/declare/typeset/readonly, env), except the hooksPath forms: GIT_CONFIG_PARAMETERS / GIT_CONFIG_KEY_<n> /
  # GIT_CONFIG_VALUE_<n> / GIT_CONFIG_COUNT, which may name only hooksPath. Git's options are an allowlist below.
  printf '%s\n' "$NORM" | awk '
    { n = split($0, W, /[ \t]+/)
      for (i = 1; i <= n; i++) {
        w = W[i]
        if (w == "") continue
        if (w ~ /^[A-Za-z_][A-Za-z0-9_]*\+?=/) {
          name = w; sub(/\+?=.*/, "", name)
          if (name !~ /^(GIT_CONFIG_PARAMETERS|GIT_CONFIG_COUNT|GIT_CONFIG_KEY_[0-9]+|GIT_CONFIG_VALUE_[0-9]+)$/) bad = 1
          continue
        }
        if (w ~ /^(export|declare|typeset|readonly|env|sudo|command|exec|nohup|time)$/ || substr(w, 1, 1) == "-") continue
        break
      } }
    END { exit !bad }' && return 0
  # GIT_CONFIG_PARAMETERS holds 'key'='value' pairs (quotes gone now): every key up to the git command is hooksPath
  printf '%s\n' "$NORM" | awk '
    { p = index($0, "GIT_CONFIG_PARAMETERS="); if (p == 0) next
      n = split(substr($0, p + 22), W, /[ \t]+/)
      for (i = 1; i <= n; i++) {
        if (W[i] ~ /(^|\/)git(\.exe)?$/) break
        q = index(W[i], "="); if (q == 0) continue
        if (tolower(substr(W[i], 1, q - 1)) != "core.hookspath") bad = 1
      } }
    END { exit !bad }' && return 0
  printf '%s\n' "$NORM" | grep -Eio 'GIT_CONFIG_KEY_[0-9]+=[^[:space:];&|]*' | grep -Eiv "=core\\.hookspath\$" | grep -q . && return 0
  HP_N=$(( $(printf '%s\n' "$NORM" | grep -Eio 'GIT_CONFIG_KEY_[0-9]+=' | wc -l) ))
  HP_COUNT="$(printf '%s\n' "$NORM" | grep -Eo 'GIT_CONFIG_COUNT=[0-9]+' | grep -Eo '[0-9]+$' | head -n 1)"
  [ -n "$HP_COUNT" ] && [ "$HP_COUNT" -gt "$HP_N" ] && return 0
  printf '%s\n' "$SEGN" | awk -v env="$HP_ENV" -v c="$HP_C" '
    BEGIN { bad = 0; nrel = 0
            n = split("fetch clone checkout switch worktree status log diff show ls-remote rev-parse cat-file merge-base", L, " ")
            for (k = 1; k <= n; k++) ok[L[k]] = 1
          }
    {
      hasgit = ($0 ~ /(^|[^A-Za-z0-9_.-])git[ \t]/)
      rel = ((env == "1" && hasgit) || tolower($0) ~ /core\.hookspath=/)
      if (!rel) next
      nrel++
      n = split($0, W, /[ \t]+/); i = 1
      while (i <= n && W[i] == "") i++
      if (W[i] !~ /(^|\/)git(\.exe)?$/) { bad = 1; next }
      i++
      while (i <= n) {
        w = W[i]
        # git options before the subcommand: an allowlist. Another -c would start a program under the override (only
        # hooksPath values pass); --exec-path, --namespace, --config-env, --bare, -p, ... are not on it
        if (w == "-c") { v = tolower(W[i + 1]); gsub(/[\042\047]/, "", v); if (v !~ /^core\.hookspath=/) bad = 1; i += 2; continue }
        if (w ~ /^-c./) { v = tolower(substr(w, 3)); gsub(/[\042\047]/, "", v); if (v !~ /^core\.hookspath=/) bad = 1; i++; continue }
        if (w == "-C" || w == "--git-dir" || w == "--work-tree") { i += 2; continue }
        if (w ~ /^--(git-dir|work-tree)=/ || w == "--no-pager" || w == "-P") { i++; continue }
        if (substr(w, 1, 1) == "-") { bad = 1; i++; continue }
        break
      }
      if (i > n || !(W[i] in ok)) { bad = 1; next }
      sub_ = W[i]
      for (j = i + 1; j <= n; j++) {
        w = W[j]; o = w; q = index(o, "=")
        if (q > 0) o = substr(o, 1, q - 1)
        # clone stores its own -c/--config in the new repo: every later commit there runs without hooks
        if (sub_ == "clone" && tolower(w) ~ /core\.hookspath/) bad = 1
        # a template directory brings config and hooks into the new repo
        if (sub_ == "clone" && length(o) >= 5 && index("--template", o) == 1) bad = 1
        # options that run a program, which inherits the override (git takes unambiguous abbreviations)
        if (sub_ == "fetch" || sub_ == "clone" || sub_ == "ls-remote") {
          if (length(o) >= 5 && (index("--upload-pack", o) == 1 || index("--receive-pack", o) == 1 || index("--exec", o) == 1)) bad = 1
          if ((sub_ == "clone" || sub_ == "ls-remote") && o ~ /^-u/) bad = 1
        }
      }
    }
    END { if (c == "1" && nrel == 0) bad = 1; print (bad ? "bad" : "ok") }' | grep -q bad
}

WHAT=""
if   match "${GIT}[^|;&]*--no-ver[a-z]*";                                           then WHAT="--no-verify"
elif match "${GIT}[^|;&]*commit[^|;&]*[[:space:]]-[a-zA-Z]*n";                      then WHAT="git commit -n (= --no-verify)"
elif match 'SLICKRAILS_SKIP=';                                                      then WHAT="SLICKRAILS_SKIP"
elif hookspath_override_blocked;                                                    then WHAT="core.hooksPath override (only fetch, clone, checkout, switch, worktree and read-only commands may carry it)"
elif match "${GIT}[^|;&]*config[^|;&]*--unset(-all)?[^|;&]*core\\.hooksPath";       then WHAT="unsetting core.hooksPath"
elif match "${GIT}[^|;&]*config[^|;&]*core\\.hooksPath[[:space:]]+[^[:space:]&|;]" \
     && ! match 'core\.hooksPath[[:space:]]+(\./)?\.githooks/?([[:space:]&|;]|$)';  then WHAT="redirecting core.hooksPath"
fi

if [ -n "$WHAT" ] && [ "$BYPASS_OK" = "0" ]; then
  {
    echo "slickrails: blocked — this command bypasses the git hooks ($WHAT)."
    echo "Fix what the hook complains about instead. If a human decided to bypass on purpose, they start the"
    echo "session with SLICKRAILS_ALLOW_BYPASS=1 in the environment and give the reason in the commit message."
  } >&2
  leave 2
fi

# writing to a guardrail file: a writing command that names one, or a redirect onto one
if [ "$BYPASS_OK" = "0" ]; then
  if seg '^((rm|mv|cp|tee|truncate|chmod|chown|ln|install|dd|unlink)[[:space:]]|sed[[:space:]].*-i|perl[[:space:]].*-[a-zA-Z]*i)' \
       | normpath | grep -Eq "$GUARD_WORD" \
     || printf '%s\n' "$REDIR" | normpath | grep -Eq "$GUARD_WORD"; then
    block_guardrails "the target of this command"
  fi
fi

# commands that lose uncommitted work, history or data
# discards_all: a git checkout/restore of everything, judged per simple command (quoted text is already gone from
# TEXT, so its separators are real): --staged/-S alone only unstages, with --worktree/-W it discards too
discards_all() {
  printf '%s\n' "$TEXT" | awk '{ gsub(/[;&|()]/, "\n"); print }' \
    | grep -E "${GIT}.*(checkout|restore).*[[:space:]](\\.|:/|\\*)([[:space:]]|\$)" \
    | grep -Ev "[[:space:]](--staged|-[a-zA-Z]*S[a-zA-Z]*)([[:space:]]|\$)" | grep -q . && return 0
  printf '%s\n' "$TEXT" | awk '{ gsub(/[;&|()]/, "\n"); print }' \
    | grep -E "${GIT}.*restore.*[[:space:]](\\.|:/|\\*)([[:space:]]|\$)" \
    | grep -E "[[:space:]](--worktree|-[a-zA-Z]*W[a-zA-Z]*)([[:space:]]|\$)" | grep -q .
}
WHAT=""
# (matched on the rm command with its quotes taken out: "$HOME"/ and "$HOME"/* are $HOME/ and $HOME/*)
DANGER_TARGET="[[:space:]](/|/\\*|~|~/|~/\\*|\\\$HOME|\\\$\\{HOME\\}|\\\$HOME/\\*?|\\\$\\{HOME\\}/\\*?|\\.|\\./|\\./\\*|\\.\\.|\\.\\./|\\*|\\.git|\\./\\.git)/?([[:space:]]|\$)"
if   match "${GIT}[^|;&]*reset[^|;&]*--hard";                                       then WHAT="git reset --hard"
elif match "${GIT}[^|;&]*clean[^|;&]*[[:space:]](-[a-zA-Z]*f|--force)";             then WHAT="git clean -f"
elif match "${GIT}[^|;&]*push[^|;&]*[[:space:]](--force|-[a-zA-Z]*f[a-zA-Z]*)([[:space:]]|\$)"; then
  WHAT="git push --force (use --force-with-lease)"
elif match "${GIT}[^|;&]*push[^|;&]*(--force-with-lease|--force-if-includes|[[:space:]]\\+[^[:space:]])" \
     && match "${GIT}[^|;&]*push[^|;&]*[[:space:]:+](main|master)([[:space:]]|\$)"; then WHAT="a forced push onto main"
elif discards_all; then
  WHAT="discarding every uncommitted change"
elif seg '^rm[[:space:]]' | grep -E '[[:space:]](-[a-zA-Z]*[rR][a-zA-Z]*|--recursive)([[:space:]]|$)' \
     | tr -d "\"'" | grep -Eq "$DANGER_TARGET";                                                   then WHAT="rm -r on a root, home or repository folder"
elif match 'migrate:(fresh|reset|refresh)|db:(drop|reset)|prisma[[:space:]]+migrate[[:space:]]+reset|--force-reset|manage\.py[[:space:]]+(flush|reset_db)|(^|[[:space:]])dropdb[[:space:]]'; then
  WHAT="a database reset"
elif seg '^(psql|mysql|mariadb|sqlite3|mongosh|sqlcmd|clickhouse-client)[[:space:]]' \
     | grep -Eiq 'drop[[:space:]]+(database|table|schema)|truncate[[:space:]]';     then WHAT="DROP/TRUNCATE on a database"
fi

if [ -n "$WHAT" ] && [ "$DESTROY_OK" = "0" ]; then
  {
    echo "slickrails: blocked — this command can destroy work or data ($WHAT)."
    echo "Find a reversible way (a new commit, git stash, --force-with-lease, a migration that can be rolled back)."
    echo "If it is really meant, the human runs it themselves (Claude Code: ! <command>) or starts the session"
    echo "with SLICKRAILS_ALLOW_DESTRUCTIVE=1."
  } >&2
  leave 2
fi

# installing a package by name: does it exist, and is it older than a few weeks? (dep-check.sh, next to this script;
# it fails open, and a crash of it does not block). Its notes (not checked, check the spelling) come on its stdout and
# go out with the guard's own; a block reason comes on its stderr.
DEP_CHECK="$(dirname "$0")/dep-check.sh"
if [ -f "$DEP_CHECK" ] && seg "^['\"]?([^[:space:]'\"]*/)?(npm|pnpm|yarn|bun|(pip|python)(3(\.[0-9]+)*)?|uv|poetry|composer|php)['\"]?[[:space:]]" >/dev/null; then
  DEP_RC=0; DEP_NOTES="$(printf '%s\n' "$SEGS" | sh "$DEP_CHECK")" || DEP_RC=$?
  [ -n "$DEP_NOTES" ] && hint "$DEP_NOTES"
  [ "$DEP_RC" = "2" ] && leave 2
  [ "$DEP_RC" = "3" ] && hint_once nocurl "curl not found in the hook PATH — the package check is off, installs are not checked. Install curl."
fi

leave 0
