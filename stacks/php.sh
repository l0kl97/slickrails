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
php_ci() { echo ci-php.yml; }
php_ci_steps() { echo php.yml; }   # its piece of a ci.yml for several stacks (templates/workflows/ci-stacks/)
# the template finds the project's folder itself (working-directory): it also serves PHP that lives only in a folder
php_ci_folder() { echo ci-php.yml; }
php_audit() { [ -f "$1/composer.json" ] && echo composer; return 0; }   # install.sh puts it in the PHP folder
