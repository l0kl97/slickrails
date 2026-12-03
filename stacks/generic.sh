# slickrails stack adapter: generic, the fallback when no other adapter recognises the repo. Nothing to detect, no
# checks, no CI template: init then says that config.sh checks nothing.
generic_detect() { return 1; }
generic_typecheck() { :; }
generic_test() { :; }
generic_ci() { :; }
generic_audit() { :; }
