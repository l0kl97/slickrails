# slickrails stack adapter: PHP (Laravel and plain Composer projects). Parts: detect, typecheck, test, ci, audit (see
# stacks/lib.sh), plus staged (the pre-commit check of staged PHP files) and note (a line for config.sh and init).
# Every command goes through .slickrails/php-check.sh (templates/php-check.sh): it says clearly when php, composer
# or vendor/ is missing, instead of a bare "command not found".

# php_helper <dir>: the path of the helper as seen from <dir> (folders are one level down)
php_helper() { if [ "$1" = "." ]; then echo ".slickrails/php-check.sh"; else echo "../.slickrails/php-check.sh"; fi; }

# php_has_script <dir> <name>: does composer.json define the script? A text match (the choice lands in config.sh,
# which the user can edit).
php_has_script() {
  sed -n '/"scripts"[[:space:]]*:/,$p' "$1/composer.json" 2>/dev/null | grep -Eq "\"$2\"[[:space:]]*:"
}
php_neon() { [ -f "$1/phpstan.neon" ] || [ -f "$1/phpstan.neon.dist" ]; }
# a Laravel app (artisan) or a PHPUnit config has something to check; composer.json alone (packages, npm-asset/*) not
php_detect() {
  [ -f "$1/composer.json" ] || return 1
  { [ -f "$1/artisan" ] || [ -f "$1/phpunit.xml" ] || [ -f "$1/phpunit.xml.dist" ]; } || return 2
}
# composer audit first (it skips itself without composer.lock), then PHPStan when there is a way to run it
php_typecheck() {
  PT_A="sh $(php_helper "$1") audit"
  if php_has_script "$1" analyse; then echo "$PT_A && sh $(php_helper "$1") composer analyse"
  elif php_neon "$1"; then echo "$PT_A && sh $(php_helper "$1") vendor/bin/phpstan analyse --no-progress"
  else echo "$PT_A"; fi
}
php_test() {
  if [ -f "$1/artisan" ]; then echo "sh $(php_helper "$1") php artisan test"
  elif [ -f "$1/phpunit.xml" ] || [ -f "$1/phpunit.xml.dist" ]; then echo "sh $(php_helper "$1") vendor/bin/phpunit"; fi
  return 0
}
# run in the repo root: php -l and pint --test on the staged PHP files of <dir>, no new PHPStan baseline entries
php_staged() { echo "sh .slickrails/php-check.sh staged $1"; }   # <dir> as config.sh holds it (quoted)
# PHPStan/Larastan in composer.json but nothing to run it with: no typecheck that cannot work, but say so
php_note() {
  php_has_script "$1" analyse && return 0
  php_neon "$1" && return 0
  grep -Eq '"(larastan/larastan|nunomaduro/larastan|phpstan/phpstan)"' "$1/composer.json" 2>/dev/null || return 0
  echo "PHP: PHPStan/Larastan is installed, but there is no phpstan.neon and no \"analyse\" script in composer.json — PHPStan does not run. Add one, then add it to CHECK_TYPECHECK."
}
# PHP alone in a folder (laravel/) gets a ci.yml as well, set up there
php_ci_folder() { :; }
php_audit() { [ -f "$1/composer.json" ] && echo composer; return 0; }   # install.sh puts it in the PHP folder

# self-check (stacks/lib.sh): artisan serve; php (and composer for its scripts and the audit of a composer.lock),
# vendor/ with the tool in it (vendor/bin/…, vendor/autoload.php for artisan), phpunit.xml for artisan test.
# The typecheck counts when PHPStan runs (composer audit alone is no typecheck); Larastan without config is "not set up".
php_start() { [ -f "$1/artisan" ] && echo "php artisan serve"; return 0; }
php_selfcheck() {
  PC_C="$3"; [ "$2" = typecheck ] && ! php_has_script "$1" analyse && ! php_neon "$1" && PC_C=""
  if [ -z "$PC_C" ]; then
    case "$2" in
      test) echo "missing no PHPUnit config found — add phpunit.xml (composer require --dev phpunit/phpunit)";;
      typecheck) PC_N="$(php_note "$1")"
        if [ -n "$PC_N" ]; then echo "unset ${PC_N#PHP: }"
        else echo "missing add PHPStan (composer require --dev larastan/larastan or phpstan/phpstan) and a phpstan.neon"; fi;;
      start) echo "missing no artisan — a plain Composer package has nothing to start";;
    esac
    return 0
  fi
  PC_T="$(stacks_tool "$1" php)"
  # composer: for its scripts, and for the audit once there is a composer.lock (php-check.sh audit calls it then)
  if [ -z "$PC_T" ]; then
    case "$PC_C" in
      *" composer "*) PC_T="$(stacks_tool "$1" composer)";;
      *"php-check.sh audit"*) [ -f "$1/composer.lock" ] && PC_T="$(stacks_tool "$1" composer)";;
    esac
  fi
  [ -n "$PC_T" ] && { echo "$PC_T"; return 0; }
  [ -d "$1/vendor" ] || { echo "broken vendor/ is missing — run: composer install"; return 0; }
  # the tool itself, as php-check.sh looks for it: composer install stopped halfway, or the package is not required
  PC_B="$(printf '%s\n' "$PC_C" | grep -o 'vendor/bin/[A-Za-z0-9_.-]*' | head -n 1)"
  [ -n "$PC_B" ] && [ ! -f "$1/$PC_B" ] \
    && { echo "broken $PC_B is missing — run: composer install (composer require --dev for it, if it is not in composer.json)"; return 0; }
  case "$PC_C" in *"php artisan"*) [ -f "$1/vendor/autoload.php" ] \
    || { echo "broken vendor/autoload.php is missing — run: composer install"; return 0; };; esac
  [ "$2" = test ] && [ -f "$1/artisan" ] && [ ! -f "$1/phpunit.xml" ] && [ ! -f "$1/phpunit.xml.dist" ] \
    && echo "broken phpunit.xml is missing — php artisan test needs it"
  return 0
}

# boundary check suggestion (stacks/lib.sh): deptrac with a baseline; Pest arch() tests run with the tests, no CHECK_ARCH
# (the helper as seen from <dir>, like the other PHP commands: ../.slickrails/php-check.sh for an app in a folder)
php_arch() {
  echo "deptrac (composer require --dev deptrac/deptrac) → CHECK_ARCH=\"sh $(php_helper "$1") vendor/bin/deptrac analyse --no-progress\" (baseline: --formatter=baseline; alternative: Pest arch() tests, they run with CHECK_TEST)"
}
