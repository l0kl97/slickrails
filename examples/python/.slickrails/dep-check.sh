#!/bin/sh
# slickrails: package check before an agent installs a dependency. bash-guard.sh calls it with the simple commands of
# a Bash call on stdin (one per line, quotes kept). A model that makes up a package name opens the door to
# slopsquatting: someone registers the name and waits. Blocks (exit 2) a package that was first published less than
# SLICKRAILS_DEP_MIN_DAYS (default 30) days ago; on npm only if it also had fewer than 1000 downloads last week (that
# one small request settles most installs), on Packagist (composer require) fewer than 1000 last month. A name that is not on the public registry is only pointed out: its install
# fails by itself, and workspace packages and private registries are not there either.
# Only names on the command line are checked: installs from a lockfile, -r/-c files, local paths, URLs and git sources
# are not. Fail open: no curl, a registry that does not answer or a slow network lets the install through, with a note
# (no network is no reason to stop work). The way out belongs to the human: install it yourself, or start the agent
# with SLICKRAILS_ALLOW_NEW_DEPS=1.
# Output: notes (not checked, check the spelling) on stdout, the guard hands them on as hook JSON (stderr of a hook
# that exits 0 reaches no one); a block reason on stderr with exit 2.

set -u

[ "${SLICKRAILS_ALLOW_NEW_DEPS:-0}" = "1" ] && exit 0
MIN_DAYS="${SLICKRAILS_DEP_MIN_DAYS:-30}"
case "$MIN_DAYS" in ""|*[!0-9]*) MIN_DAYS=30;; esac   # no number: the default, not a test that errors and lets all through
BUDGET=7   # seconds for all lookups together; the guard's hook timeout is 10. 7 s count from dep-check's own start,
           # with room for guard work before it; with the guard's start (SLICKRAILS_GUARD_START, below) that work is
           # counted, so the budget is 8 s from that start instead

# pip_no_index: 1 when pip itself is set to ask no index, read the way pip reads its settings, else 0. Then pip works
# like --no-index and PyPI is never asked. PIP_NO_INDEX wins over the files; files are read in pip's order (global,
# user, site = the active virtualenv, PIP_CONFIG_FILE; the user files only when PIP_CONFIG_FILE names no file that
# exists, none at all when it is /dev/null), the last one wins, and [install] wins over [global] whatever file it is in.
# Like pip's configparser: keys are case-blind, _ is -, a leading -- is dropped, [DEFAULT] counts for the sections a
# file has, and an empty value counts as unset. A value counts when pip reads it as true: 1, y, yes, t, true, on in any
# case. pip_no_index isolated: as pip --isolated reads it (only the literal option: without the environment and the
# user files).
pip_true() { case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in 1|y|yes|t|true|on) return 0;; esac; return 1; }
pip_conf_files() {
  [ "${PIP_CONFIG_FILE:-}" = /dev/null ] && return 0
  if [ "$(uname -s)" = Darwin ]; then printf '%s\n' "/Library/Application Support/pip/pip.conf"
  else
    OLD_IFS="$IFS"; IFS=:
    for d in ${XDG_CONFIG_DIRS:-/etc/xdg}; do printf '%s\n' "$d/pip/pip.conf"; done
    IFS="$OLD_IFS"; printf '%s\n' /etc/pip.conf
  fi
  if [ "${1:-}" != isolated ] && { [ -z "${PIP_CONFIG_FILE:-}" ] || [ ! -e "$PIP_CONFIG_FILE" ]; }; then
    printf '%s\n' "$HOME/.pip/pip.conf"
    if [ "$(uname -s)" = Darwin ] && [ -d "$HOME/Library/Application Support/pip" ]; then printf '%s\n' "$HOME/Library/Application Support/pip/pip.conf"
    elif [ "$(uname -s)" = Darwin ]; then printf '%s\n' "$HOME/.config/pip/pip.conf"
    else printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/pip/pip.conf"; fi
  fi
  [ -n "${VIRTUAL_ENV:-}" ] && printf '%s\n' "$VIRTUAL_ENV/pip.conf"
  [ -n "${PIP_CONFIG_FILE:-}" ] && printf '%s\n' "$PIP_CONFIG_FILE"
  return 0
}
pip_no_index() {
  if [ "${1:-}" != isolated ] && [ -n "${PIP_NO_INDEX:-}" ]; then V="$PIP_NO_INDEX"
  else
    # each file starts with a line "[]" (no section header can be empty): the values of the file before are applied
    V="$(pip_conf_files "${1:-}" | while IFS= read -r f; do [ -f "$f" ] && [ -r "$f" ] && { echo '[]'; cat "$f"; echo; }; done | awk '
      function put(sec) {   # the file had section <sec>: its own value, else [DEFAULT]; an empty one unsets
        if (!has[sec]) return
        if (sec in own) val = own[sec]; else if ("DEFAULT" in own) val = own["DEFAULT"]; else return
        if (val == "") delete merged[sec]; else merged[sec] = val
      }
      function flush() { put("global"); put("install"); delete own; delete has; s = "" }
      $0 == "[]" { flush(); opt = 0; ind = 0; next }
      /^[[:space:]]*[#;]/ { next }
      /^[[:space:]]*$/ { next }   # blank and comment lines neither end a value nor start one
      {
        # as configparser: a line indented deeper than the key before it continues that value; any other line
        # (an indented first key, or one as deep as the key before) is read as a header or key of its own
        cur = match($0, /[^[:space:]]/) - 1
        line = $0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
        if (opt && cur > ind) { if (ni) own[s] = own[s] "\n" line; next }   # a no-index with more lines is no truth value
        ind = cur; ni = 0
      }
      # a header as configparser reads it: from [ to the last ], text after it is ignored ("[freeze] note" is [freeze])
      line ~ /^\[.+\]/ { s = line; sub(/^\[/, "", s); sub(/\][^]]*$/, "", s); has[s] = 1; opt = 0; next }
      match(line, /[=:]/) {
        opt = 1
        k = tolower(substr(line, 1, RSTART - 1)); gsub(/^[[:space:]]+|[[:space:]]+$/, "", k); gsub(/_/, "-", k); sub(/^--/, "", k)
        if (k != "no-index") next
        v = substr(line, RSTART + 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
        own[s] = v; ni = 1
      }
      END { flush(); if ("install" in merged) print merged["install"]; else if ("global" in merged) print merged["global"] }')"
  fi
  if pip_true "$V"; then echo 1; else echo 0; fi
}

# "<registry>	<name>	<folder>" per package named on an install command line (tab-separated; folder: where the command
# runs, after a `cd` earlier in the same call — "." for the current one; its composer.json and .npmrc decide)
targets() {
  PNI="$(pip_no_index)"; PNI_ISO="$(pip_no_index isolated)"
  awk -v home="${HOME:-}" -v pip_no_index="$PNI" -v pip_no_index_iso="$PNI_ISO" '
    # Split the simple command into literal words, preserving spaces and empty values inside quotes.
    function split_words(line, words,   p, ch, quote, word, started, count) {
      for (p in words) delete words[p]
      for (p = 1; p <= length(line); p++) {
        ch = substr(line, p, 1)
        if (quote == "") {
          if (ch ~ /[ \t]/) {
            if (started) words[++count] = word
            started = 0; word = ""; continue
          }
          started = 1
          if (ch == SQ || ch == DQ) { quote = ch; continue }
        } else {
          if (ch == quote) { quote = ""; continue }
          if (quote == DQ && ch == "\\" && substr(line, p + 1, 1) ~ /["\\$`]/) ch = substr(line, ++p, 1)
        }
        word = word ch
      }
      # an unclosed quote (a quoted value cut at ; & | or a newline before it got here): split as plain words and
      # drop the quotes, so the names before the cut are still checked
      if (quote != "") { count = split(line, words, /[ \t]+/); for (p = 1; p <= count; p++) gsub(/["\047]/, "", words[p]); return count }
      if (started) words[++count] = word
      return count
    }
    # takes_value(tool, word): an option of <tool> whose value is the next word. One list per tool, for options before
    # and after the subcommand alike (npm -f is --force and pnpm -w the workspace root: no value; npm -w names one;
    # yarn add -C is --caret and -F --fixed: no value either, yarn names a folder only with --cwd)
    function takes_value(tool, t) {
      if (tool == "yarn") return t ~ /^(--prefix|--registry|--userconfig|--cache|--dir|--filter|--cwd)$/
      if (tool ~ /^(npm|pnpm|bun)$/)
        return t ~ /^(--prefix|--registry|--userconfig|--cache|-C|--dir|--filter|-F|--cwd)$/ ||
          (tool == "npm" && t ~ /^(-w|--workspace|--loglevel|--tag|--omit|--include|--globalconfig|--install-strategy|--script-shell|--save-prefix|--location|--before|--os|--cpu|--libc|--otp|--scope|--cafile|--proxy|--https-proxy|--fetch-(retries|timeout|retry-(mintimeout|maxtimeout|factor))|--maxsockets|--node-options|--heading)$/) ||
          (tool == "pnpm" && t == "--reporter")
      if (tool == "pip")
        return t ~ /^(-r|-c|-e|-i|-f|-t|-C|--requirement|--constraint|--editable|--index-url|--extra-index-url|--find-links|--target|--prefix|--root|--src|--group|--python|--log|--proxy|--retries|--timeout|--exists-action|--trusted-host|--cert|--client-cert|--cache-dir|--platform|--python-version|--implementation|--abi|--upgrade-strategy|--progress-bar|--report|--no-binary|--only-binary|--config-settings|--keyring-provider|--use-feature|--use-deprecated)$/
      if (tool == "uv")
        return t ~ /^(-r|-c|-e|-f|-t|-p|-C|-P|-m|-G|--requirements|--constraint|--editable|--find-links|--target|--prefix|--python|--python-preference|--directory|--project|--config-file|--cache-dir|--color|--index|--default-index|--index-url|--extra-index-url|--group|--optional|--extra|--package|--script|--tag|--branch|--rev|--allow-insecure-host|--keyring-provider|--index-strategy|--resolution|--prerelease|--exclude-newer|--link-mode|--config-setting|--upgrade-package|--reinstall-package|--marker)$/
      if (tool == "poetry") return t ~ /^(-C|-P|-G|-E|--directory|--project|--group|--extras|--source|--python|--platform)$/
      if (tool == "composer") return t ~ /^(-d|--working-dir)$/
      return 0
    }
    # past the options at a[c] (and their values): the index of the next word that is no option
    function skip_opts(tool, c) {
      while (c <= n && a[c] ~ /^-/) {
        if (takes_value(tool, a[c])) c++
        c++
      }
      return c
    }
    # <dir> as seen from <base>: absolute, ~, or relative
    function dirjoin(base, d) {
      if (d ~ /^\//) return d
      if (d == "~") return home
      if (d ~ /^~\//) return home substr(d, 2)
      return (base == "." ? d : base "/" d)
    }
    BEGIN { cwd = "."; SQ = "\047"; DQ = "\042" }
    {
      n = split_words($0, a)
      if (!n) next
      # cd earlier in the same call: later commands run there (cd alone: home; cd -: not known, the current folder)
      if (a[1] == "cd") {
        k = 2; while (k <= n && a[k] ~ /^-[LPe@]+$/) k++
        if (k > n || a[k] == "") cwd = (home == "" ? "." : home); else if (a[k] == "-") cwd = "."; else cwd = dirjoin(cwd, a[k])
        next
      }
      i = 0; eco = ""; tool = ""; opt_start = 2
      exe = a[1]; sub(/^.*\//, "", exe)
      if (exe ~ /^(npm|pnpm|yarn|bun)$/) {   # options may come before the subcommand
        tool = exe; c = skip_opts(tool, 2)
        if (tool == "yarn") {
          if (a[c] == "workspace") c = skip_opts(tool, c + 2)   # yarn workspace <name> add <pkg>
          else if (a[c] == "global") c = skip_opts(tool, c + 1) # Yarn Classic: yarn global add <pkg>
        }
        if ((tool == "yarn" && a[c] == "add") || (tool != "yarn" && a[c] ~ /^(install|i|add|in)$/)) { eco = "npm"; i = c + 1 }
      } else {
        # pip, python -m pip, uv (add, pip install), poetry add; options may come before the subcommand
        c = 0
        if (exe ~ /^pip(3(\.[0-9]+)*)?$/) { tool = "pip"; c = 2 }
        else if (exe ~ /^python(3(\.[0-9]+)*)?$/) {
          c = 2
          while (c <= n) {
            if (a[c] ~ /^-[XW]$/) c += 2
            else if (a[c] ~ /^(-[XW].+|-[IEsSuBOqbvdiP]+)$/) c++
            else break
          }
          if (a[c] ~ /^-[IEsSuBOqbvdiP]*m$/ && a[c + 1] ~ /^pip3?$/) { tool = "pip"; c += 2; opt_start = c }
          else if (a[c] ~ /^-[IEsSuBOqbvdiP]*mpip3?$/) { tool = "pip"; c++; opt_start = c }   # -mpip: glued
          else c = 0
        }
        else if (exe == "uv" || exe == "poetry") { tool = exe; c = 2 }
        if (c) {
          c = skip_opts(tool, c)
          if (tool == "uv" && a[c] == "pip") { c = skip_opts(tool, c + 1); if (a[c] == "install") i = c + 1 }
          else if ((tool == "pip" && a[c] == "install") || (tool != "pip" && a[c] == "add")) i = c + 1
          if (i) eco = "pypi"
        }
      }
      # composer or php [options] [path/]composer.phar; global flags (-n, --no-interaction) may come first; req and r are
      # require. php options: -c, -d and -z take a value (the next word, or glued on), -f names the script.
      c = 0; cs = 2   # cs: the first word of composer; php options (-d memory_limit=-1) are not
      if (exe == "composer") c = 2
      else if (exe == "php") {
        k = 2; while (k <= n && a[k] ~ /^-/ && a[k] != "-f") { if (a[k] ~ /^-[cdz]$/) k++; k++ }
        if (a[k] == "-f") k++
        if (a[k] ~ /(^|\/)composer\.phar$/) { c = k + 1; cs = c }
      }
      if (eco == "" && c) {
        tool = "composer"; c = skip_opts(tool, c)
        if (a[c] == "global") c++
        if (a[c] ~ /^(require|req|r)$/) { eco = "packagist"; i = c + 1 }
      }
      if (eco == "") next
      # another registry on the command line (also before the subcommand): the public one says nothing about these
      # packages (fail open; composer gets a note, its own repositories are common). Only one that replaces the public
      # registry counts, and only when it is not the public one: an extra index (pip --extra-index-url, uv --index or
      # --extra-index-url) keeps the public registry in play. Deliberately closed: uv resolves a name from its first
      # index that has it, so a private package can be checked against PyPI and blocked by a young public namesake.
      # That namesake is exactly how dependency confusion gets in (test: "uv: --index adds an index, PyPI stays").
      if (eco == "packagist") {
        wd = ""
        for (k = cs; k <= n; k++) {
          if (a[k] ~ /^--repository(=.*)?$/) { print "packagist-own\t-\t" cwd; next }
          if (a[k] ~ /^(-d|--working-dir)$/) wd = a[k + 1]
          else if (a[k] ~ /^--working-dir=/) wd = substr(a[k], 15)
          else if (a[k] ~ /^-d./) wd = substr(a[k], 3)   # -dapp: the value glued on
        }
        # a composer.json (in -d <dir>, if given, seen from the folder of a cd before) that names its own
        # repositories: its packages need not be on Packagist (fail open, with a note)
        dir = (wd == "" ? cwd : dirjoin(cwd, wd)); f = dir "/composer.json"; own = 0
        while ((getline line < f) > 0) if (line ~ /"repositories"/) own = 1
        close(f)
        if (own) { print "packagist-repo\t-\t" cwd; next }
      }
      else {
        # pip itself set to ask no index (PIP_NO_INDEX, pip.conf); uv reads neither. --isolated: only global and site files
        if (tool == "pip") { iso = 0; for (k = 2; k <= n; k++) if (a[k] == "--isolated") iso = 1
          if (iso ? pip_no_index_iso : pip_no_index) next }
        for (k = opt_start; k <= n; k++) {
          if (eco == "npm" && a[k] !~ /^--registry(=|$)/) continue   # npm and its relatives know only --registry
          if (a[k] == "--no-index") next   # pip uses no index at all, extra ones included: PyPI is never asked
          if (a[k] ~ /^(--registry|-i|--index-url|--default-index)$/) reg = a[k + 1]
          else if (a[k] ~ /^(--registry|--index-url|--default-index)=/) { reg = a[k]; sub(/^[^=]*=/, "", reg) }
          else continue
          # the public registries by their host, in any case: npm (and its yarn mirror), PyPI (and its old host). The
          # host is what is left without scheme, path, login part (user:pw@), port and trailing dots
          h = tolower(reg); sub(/^[a-z][a-z0-9+.-]*:\/\//, "", h); sub(/[\/?#].*$/, "", h); sub(/^.*@/, "", h)
          sub(/:[0-9]*$/, "", h); sub(/\.+$/, "", h)
          if (h !~ /^(registry\.npmjs\.org|registry\.yarnpkg\.com|(www\.)?pypi\.org|pypi\.python\.org)$/) next
        }
      }
      for (; i <= n; i++) {
        t = a[i]
        if (t == "") continue
        if (takes_value(tool, t)) { i++; continue }   # an option that takes a value: skip the value too
        # a redirect (>, 2>, <, >>file) and its target are no package; a range like "pkg>=1" or "pkg@<2" is
        if (t ~ /^[0-9]*[<>]/) { if (t ~ /^[0-9]*[<>]+&?$/) i++; continue }
        if (t ~ /^-/ || t ~ /[$`]/) continue
        if (eco == "packagist") {   # vendor/name[:version|=version|@stability]; php, ext-*, lib-* have no slash
          sub(/[[:space:]:=@].*/, "", t); t = tolower(t)
          if (t !~ /^[a-z0-9][a-z0-9_.-]*\/[a-z0-9][a-z0-9_.-]*$/) continue
        } else if (eco == "npm") {
          if (match(t, /@npm:/) && RSTART > 1) t = substr(t, RSTART + 5)   # an alias: name@npm:<package>[@version]
          if (match(t, /^@[^\/@[:space:]]+\/[^\/@[:space:]]+/)) t = substr(t, 1, RLENGTH)
          else { if (t ~ /[\/:]/ || t ~ /^[.~]/ || t ~ /\.tgz$/) continue; sub(/[@[:space:]].*/, "", t) }
        } else {
          if (t ~ /[\/:]/ || t ~ /^[.~]/ || t ~ /\.(whl|zip|tar\.gz)$/) continue
          sub(/[[:space:]\[=<>!~;].*/, "", t); t = tolower(t)
        }
        if (t ~ /^[@A-Za-z0-9._\/-]+$/) print eco "\t" t "\t" cwd
      }
    }'
}

TARGETS="$(targets | sort -u)"
[ -n "$TARGETS" ] || exit 0
command -v curl >/dev/null 2>&1 || exit 3   # no curl: the guard gives one note per session when there are targets

# days since <YYYY-MM-DD...>, by calendar arithmetic (no GNU/BSD date differences)
age_days() {
  printf '%s %s\n' "$(date -u +%Y-%m-%d)" "$1" | awk '
    function d(s,   y, m, x) { y = substr(s, 1, 4) + 0; m = substr(s, 6, 2) + 0; x = substr(s, 9, 2) + 0
      if (m < 3) { y--; m += 12 }
      return 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (m - 3) + 2) / 5) + x }
    { print d($1) - d($2) }'
}

TMP="$(mktemp "${TMPDIR:-/tmp}/slickrails-dep.XXXXXX")"
trap 'rm -f "$TMP"' EXIT
# first_published <npm|pypi|packagist>: the date the registry itself recorded, never a field a package author wrote —
# npm's top-level time.created (a version manifest may carry a decoy "created"), PyPI's earliest file upload_time,
# Packagist's package.time (a version's "time" comes from its composer.json).
# Without jq and node: npm's top-level "time" object is the last one in the document (a JSON string cannot hold an
# unescaped "time":{), PyPI's upload_time keys are written by PyPI and a description cannot hold one unescaped,
# Packagist writes package.time before "versions" (and a string cannot hold an unescaped "versions":).
first_published() {
  if command -v jq >/dev/null 2>&1; then
    if [ "$1" = "npm" ]; then jq -r '.time.created // empty' "$TMP" 2>/dev/null
    elif [ "$1" = "packagist" ]; then jq -r '.package.time // empty' "$TMP" 2>/dev/null
    else jq -r '[.releases[]?[]?.upload_time, .urls[]?.upload_time] | map(select(type == "string")) | min // empty' "$TMP" 2>/dev/null; fi
  elif command -v node >/dev/null 2>&1; then
    node -e 'const [k,f]=process.argv.slice(1);let d;try{d=JSON.parse(require("fs").readFileSync(f,"utf8"))}catch(e){process.exit(0)}
      if(k==="npm"){const c=d&&d.time&&d.time.created;if(typeof c==="string")process.stdout.write(c)}
      else if(k==="packagist"){const c=d&&d.package&&d.package.time;if(typeof c==="string")process.stdout.write(c)}
      else{const t=[];for(const r of Object.values((d&&d.releases)||{}))for(const x of r||[])if(x&&typeof x.upload_time==="string")t.push(x.upload_time);
        for(const x of (d&&d.urls)||[])if(x&&typeof x.upload_time==="string")t.push(x.upload_time);if(t.length)process.stdout.write(t.sort()[0])}' "$1" "$TMP" 2>/dev/null
  elif [ "$1" = "npm" ]; then
    sed 's/.*"time":[[:space:]]*{//' "$TMP" | grep -o '"created":[[:space:]]*"[^"]*"' | head -n 1 | sed 's/.*"\([^"]*\)"$/\1/'
  elif [ "$1" = "packagist" ]; then
    sed 's/"versions":.*//' "$TMP" | grep -o '"time":[[:space:]]*"[^"]*"' | head -n 1 | sed 's/.*"\([^"]*\)"$/\1/'
  else
    grep -o '"upload_time":[[:space:]]*"[^"]*"' "$TMP" | sed 's/.*"\([^"]*\)"$/\1/' | sort | head -n 1
  fi
}

# fetch <url>: body into $TMP, prints the HTTP status ("000" when nothing answered, or no time is left). Each request
# gets at most what is left of BUDGET (and 3 s), so the lookups never run past the guard's hook timeout.
fetch() {
  LEFT=$(( BUDGET - ($(date +%s) - START) ))
  [ "$LEFT" -gt 0 ] || { printf '000'; return 0; }
  [ "$LEFT" -gt 3 ] && LEFT=3
  curl -sS --max-time "$LEFT" -o "$TMP" -w '%{http_code}' "$1" 2>/dev/null || printf '000'
}

# public_registry npm|pypi <address>: true if a configured address is the public registry (an empty one counts as
# public). Same host rule as on the command line: no CR, quotes or spaces around it, in any case, the host is what is
# left without scheme, path, login part (user:pw@), port and trailing dots, and must be a public host as a whole, so a
# public name inside another host, in a mirror's path or in the login part is a private registry
public_registry() {
  PR_KIND="$1" PR_ADDR="$2" awk 'BEGIN {
    h = ENVIRON["PR_ADDR"]; gsub(/\r/, "", h); sub(/^[[:space:]]+/, "", h); sub(/^["\047]+/, "", h)
    sub(/^[[:space:]]+/, "", h); sub(/[[:space:]].*$/, "", h); sub(/["\047]+$/, "", h); h = tolower(h)
    if (h == "") exit 0
    if (h !~ /^[a-z][a-z0-9+.-]*:[0-9]/) sub(/^[a-z][a-z0-9+.-]*:/, "", h)
    sub(/^\/+/, "", h); sub(/[\/?#].*$/, "", h); sub(/^.*@/, "", h); sub(/:[0-9]*$/, "", h); sub(/\.+$/, "", h)
    if (ENVIRON["PR_KIND"] == "npm") exit !(h ~ /^(registry\.npmjs\.org|registry\.yarnpkg\.com)$/)
    exit !(h ~ /^((www\.)?pypi\.org|pypi\.python\.org)$/)
  }'
}
# Private registries configured for this repo or user: npm (.npmrc in the folder the command runs in and in HOME,
# NPM_CONFIG_REGISTRY; a scope can have its own) and PyPI (PIP_INDEX_URL, UV_INDEX_URL, UV_DEFAULT_INDEX, pip.conf).
# Their packages are not looked up publicly. npm_config <folder>: NPMRC and NPM_PUBLIC for a command run there.
npm_config() {
  NPMRC="$(cat "$1/.npmrc" "$HOME/.npmrc" 2>/dev/null || true)"
  NPM_REG="${NPM_CONFIG_REGISTRY:-$(printf '%s\n' "$NPMRC" | sed -n 's/^[[:space:]]*registry[[:space:]]*=[[:space:]]*//p' | head -n 1)}"
  NPM_PUBLIC=1; public_registry npm "$NPM_REG" || NPM_PUBLIC=0
}
PIP_REG="${PIP_INDEX_URL:-${UV_INDEX_URL:-${UV_DEFAULT_INDEX:-$(cat "$HOME/.config/pip/pip.conf" "$HOME/.pip/pip.conf" /etc/pip.conf 2>/dev/null \
  | sed -n 's/^[[:space:]]*index-url[[:space:]]*=[[:space:]]*//p' | head -n 1)}}}"
PYPI_PUBLIC=1; public_registry pypi "$PIP_REG" || PYPI_PUBLIC=0

# packagist_monthly: last month's downloads, as Packagist counts them (package.downloads.monthly; without jq and node
# the last "monthly" key: the downloads object comes after "versions", where an author's "extra" could hold one)
packagist_monthly() {
  if command -v jq >/dev/null 2>&1; then jq -r '.package.downloads.monthly // empty' "$TMP" 2>/dev/null
  else grep -o '"monthly":[[:space:]]*[0-9]*' "$TMP" | tail -n 1 | sed 's/.*[^0-9]//'; fi
}

START="$(date +%s)"; BLOCKED=""; UNCHECKED=""; NOTFOUND=""; SKIPPED=""
# Started by the guard (SLICKRAILS_GUARD_START, its start in whole seconds): the lookups end 8 s after the guard
# started, whatever it spent before, so the guard stays inside its hook timeout of 10 s. A value that is no whole
# number, has a leading zero (the shell's arithmetic would read it as octal) or lies in the future is ignored: then
# the 7 s count from here, as when run on its own.
case "${SLICKRAILS_GUARD_START:-}" in
  ""|*[!0-9]*|0*) ;;
  *) if [ "$SLICKRAILS_GUARD_START" -le "$START" ] 2>/dev/null; then START="$SLICKRAILS_GUARD_START"; BUDGET=8; fi;;
esac
while IFS='	' read -r ECO NAME TDIR; do
  [ -n "$ECO" ] || continue
  if [ "$ECO" = "packagist-own" ]; then SKIPPED="the command line names a repository"; continue; fi
  if [ "$ECO" = "packagist-repo" ]; then SKIPPED="composer.json names its own repositories"; continue; fi
  if [ "$ECO" = "npm" ]; then
    npm_config "${TDIR:-.}"
    [ "$NPM_PUBLIC" = "1" ] || continue
    case "$NAME" in @*/*) printf '%s\n' "$NPMRC" | grep -q "^[[:space:]]*${NAME%%/*}:registry[[:space:]]*=" && continue;; esac
  elif [ "$ECO" = "pypi" ]; then
    [ "$PYPI_PUBLIC" = "1" ] || continue
  fi
  if [ $(( $(date +%s) - START )) -ge "$BUDGET" ]; then UNCHECKED="$UNCHECKED $NAME"; continue; fi
  WHY=""
  if [ "$ECO" = "npm" ]; then
    CODE="$(fetch "https://api.npmjs.org/downloads/point/last-week/$NAME")"
    case "$CODE" in 200|404) ;; *) UNCHECKED="$UNCHECKED $NAME"; continue;; esac
    DL="$(sed -n 's/.*"downloads":[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$TMP")"
    [ "${DL:-0}" -ge 1000 ] && continue
    CODE="$(fetch "https://registry.npmjs.org/$(printf '%s' "$NAME" | sed 's|/|%2F|')")"
    if [ "$CODE" = "404" ]; then NOTFOUND="$NOTFOUND $NAME (not on npm)"
    elif [ "$CODE" = "200" ]; then
      CREATED="$(first_published npm)"
      # no date to judge by (the answer changed shape, …): not checked, never "published today"
      case "$CREATED" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*) ;; *) UNCHECKED="$UNCHECKED $NAME"; continue;; esac
      AGE="$(age_days "$CREATED")"
      [ "$AGE" -lt "$MIN_DAYS" ] && WHY="was first published $AGE day(s) ago and had ${DL:-0} downloads last week"
    else UNCHECKED="$UNCHECKED $NAME"; continue
    fi
  elif [ "$ECO" = "packagist" ]; then
    CODE="$(fetch "https://packagist.org/packages/$NAME.json")"
    if [ "$CODE" = "404" ]; then NOTFOUND="$NOTFOUND $NAME (not on Packagist)"
    elif [ "$CODE" = "200" ]; then
      CREATED="$(first_published packagist)"; MONTHLY="$(packagist_monthly)"
      case "$CREATED" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*) ;; *) UNCHECKED="$UNCHECKED $NAME"; continue;; esac
      case "$MONTHLY" in ""|*[!0-9]*) UNCHECKED="$UNCHECKED $NAME"; continue;; esac
      AGE="$(age_days "$CREATED")"
      [ "$AGE" -lt "$MIN_DAYS" ] && [ "$MONTHLY" -lt 1000 ] && WHY="was first published $AGE day(s) ago and had $MONTHLY downloads last month"
    else UNCHECKED="$UNCHECKED $NAME"; continue
    fi
  else
    CODE="$(fetch "https://pypi.org/pypi/$NAME/json")"
    if [ "$CODE" = "404" ]; then NOTFOUND="$NOTFOUND $NAME (not on PyPI)"
    elif [ "$CODE" = "200" ]; then
      FIRST="$(first_published pypi)"
      case "$FIRST" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*) ;; *) UNCHECKED="$UNCHECKED $NAME"; continue;; esac
      AGE="$(age_days "$FIRST")"
      [ "$AGE" -lt "$MIN_DAYS" ] && WHY="was first uploaded $AGE day(s) ago"
    else UNCHECKED="$UNCHECKED $NAME"; continue
    fi
  fi
  [ -n "$WHY" ] && BLOCKED="$BLOCKED
  - $NAME ($ECO) $WHY"
done <<EOF
$TARGETS
EOF

[ -n "$SKIPPED" ] && echo "slickrails: package check — composer packages not checked: $SKIPPED (their packages need not be on Packagist)."
[ -n "$UNCHECKED" ] && echo "slickrails: package check — not checked (the registry did not answer in time, or gave no date):$UNCHECKED"
[ -n "$NOTFOUND" ] && echo "slickrails: package check — check the spelling, a made-up name is how slopsquatting starts:$NOTFOUND"
if [ -n "$BLOCKED" ]; then
  {
    echo "slickrails: blocked — a package in this install looks wrong:$BLOCKED"
    echo "Check the name (a made-up name is how slopsquatting gets in) or pick an established package."
    echo "If it is really meant, the human installs it themselves or starts the session with SLICKRAILS_ALLOW_NEW_DEPS=1."
  } >&2
  exit 2
fi
exit 0
