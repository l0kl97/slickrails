#!/bin/sh
# slickrails: the PHP stack's checks (installed only in repos with PHP; config.sh calls it).
#   sh .slickrails/php-check.sh <php|composer|vendor/bin/...> [args]   a pre-push check (CHECK_TEST, CHECK_TYPECHECK):
#       runs it, or stops red with what is missing and how to fix it
#   sh .slickrails/php-check.sh staged <dir>                            the pre-commit check (CHECK_LINT_STAGED), run
#       in the repo root for the PHP project in <dir> (. = root): php -l and pint --test on its staged PHP files, and no
#       new entries in its PHPStan baseline. A missing php or pint is a yellow line, not a block: nothing could be
#       checked, which is said, and the commit goes on (the pre-push checks need them and stay red without them).

set -u

say()  { printf '%s\n' "slickrails[php]: $*" >&2; }
note() { if [ -t 2 ]; then printf '\033[33m%s\033[0m\n' "slickrails[php]: $*" >&2; else say "$*"; fi; }
FIX_PHP="fix: install PHP (e.g. brew install php, apt install php-cli) where git hooks find it — check with: command -v php"
FIX_COMPOSER="fix: install Composer (e.g. brew install composer, see getcomposer.org) where git hooks find it — check with: command -v composer"

# ------------------------------------------------------------------- pre-push ---
if [ "${1:-}" != "staged" ]; then
  [ "$#" -gt 0 ] || { say "usage: php-check.sh <php|composer|vendor/bin/...> [args] | staged <dir>"; exit 2; }
  if ! command -v php >/dev/null 2>&1; then
    say "php not found in the hook PATH — '$*' cannot run ($FIX_PHP)"; exit 1
  fi
  # a project's scripts and artisan need what composer install puts in vendor/
  NO_VENDOR="vendor/ not found in $(basename "$(pwd)")/ — run composer install there"
  case "$1" in
    composer)
      command -v composer >/dev/null 2>&1 || { say "composer not found in the hook PATH — '$*' cannot run ($FIX_COMPOSER)"; exit 1; }
      case "${2:-}" in install|update|require|config|validate|audit|"") ;; *) [ -d vendor ] || { say "$NO_VENDOR"; exit 1; };; esac
      exec "$@";;
    php)
      [ "${2:-}" = artisan ] && [ ! -f vendor/autoload.php ] && { say "$NO_VENDOR"; exit 1; }
      exec "$@";;
    vendor/bin/*)
      [ -f "$1" ] || { say "$1 not found in $(basename "$(pwd)")/ — run composer install there"; exit 1; }
      exec php "$@";;   # through php: works without the executable bit (Windows, a fresh checkout)
    *) exec "$@";;
  esac
fi

# ----------------------------------------------------------------- pre-commit ---
DIR="${2:-.}"; DIR="${DIR%/}"
PREFIX=""; [ "$DIR" = "." ] || PREFIX="$DIR/"
RC=0

# the staged PHP files of the project (Blade templates are HTML for php -l and pint skips them; vendor/ is not ours)
php_files() {
  while IFS= read -r F; do
    case "$F" in "$PREFIX"*) ;; *) continue;; esac
    case "$F" in *.blade.php|vendor/*|*/vendor/*) continue;; *.php) printf '%s\n' "$F";; esac
  done
}
FILES="$(git diff --cached --name-only -z --diff-filter=ACMR | tr '\0' '\n' | php_files)"

if [ -n "$FILES" ]; then
  if ! command -v php >/dev/null 2>&1; then
    note "php not found in the hook PATH — PHP syntax not checked ($FIX_PHP)"
  else
    # the staged content, not the working copy: that is what gets committed
    BAD=""
    while IFS= read -r F; do
      # php names the file "Standard input code": the real name goes in front (no sed, a name may hold & or |)
      OUT="$(git show ":$F" | php -l 2>&1)" || { BAD="$BAD $F"; printf '%s\n' "$OUT" | grep -v '^No syntax errors' | while IFS= read -r L; do printf '%s: %s\n' "$F" "$L"; done >&2; }
    done <<EOF
$FILES
EOF
    if [ -n "$BAD" ]; then say "Blocked — PHP syntax error in:$BAD"; RC=1; fi
    # Pint, the project's own (vendor/bin/pint) or one on the PATH; style is checked, never changed
    PINT=""
    if [ -f "${PREFIX}vendor/bin/pint" ]; then PINT="php vendor/bin/pint"; elif command -v pint >/dev/null 2>&1; then PINT="pint"; fi
    if [ -z "$PINT" ]; then
      note "pint not found (vendor/bin/pint or on the PATH) — PHP code style not checked (fix: composer require laravel/pint --dev)"
    else
      # shellcheck disable=SC2086 # PINT is a command with its argument; the file names come one per line
      if ! ( cd "$DIR" && printf '%s\n' "$FILES" | while IFS= read -r F; do printf '%s\0' "${F#"$PREFIX"}"; done | xargs -0 $PINT --test >&2 ); then
        say "Blocked — pint --test found code style issues. Fix them with: (cd $DIR && $PINT) and stage the result"; RC=1
      fi
    fi
  fi
fi

# The PHPStan baseline lists errors PHPStan ignores. It may shrink (errors fixed), but more entries than in HEAD
# hide new errors. An entry ignores "count" occurrences; a baseline without counts counts its messages.
BASELINE="${PREFIX}phpstan-baseline.neon"
baseline_size() {
  awk '/^[[:space:]]*count:[[:space:]]*[0-9]+/ { sub(/^[[:space:]]*count:[[:space:]]*/, ""); c += $0 + 0; has = 1 }
       /^[[:space:]]*-?[[:space:]]*(raw)?[mM]essage:/ { m++ }
       END { print (has ? c : m + 0) }'
}
if git cat-file -e ":$BASELINE" 2>/dev/null && git cat-file -e "HEAD:$BASELINE" 2>/dev/null; then
  NEW="$(git show ":$BASELINE" | baseline_size)"; OLD="$(git show "HEAD:$BASELINE" | baseline_size)"
  if [ "$NEW" -gt "$OLD" ]; then
    say "Blocked — $BASELINE grows from $OLD to $NEW ignored errors. Fix the new PHPStan errors instead of adding them to the baseline (a smaller baseline is fine)."
    RC=1
  fi
fi

exit "$RC"
