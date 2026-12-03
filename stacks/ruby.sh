# slickrails stack adapter: Ruby. Parts: detect, typecheck, test, ci, audit (see stacks/lib.sh).
ruby_detect() {
  [ -f "$1/Gemfile" ] || return 1
  { [ -d "$1/spec" ] || [ -d "$1/test" ]; } || return 2
}
ruby_typecheck() { :; }
ruby_test() {
  if [ -d "$1/spec" ]; then echo "bundle exec rspec"
  elif [ -d "$1/test" ]; then echo "bundle exec rake test"; fi
  return 0
}
ruby_ci() { echo ci-ruby.yml; }
ruby_ci_steps() { echo ruby.yml; }   # its piece of a ci.yml for several stacks (templates/workflows/ci-stacks/)
ruby_audit() { :; }   # security.yml runs bundler-audit when Gemfile.lock is there
