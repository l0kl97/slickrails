# slickrails stack adapter: Swift. Parts: detect, typecheck, test, ci, audit (see stacks/lib.sh).
swift_detect() {
  [ -f "$1/Package.swift" ] && return 0
  ls "$1"/*.xcodeproj >/dev/null 2>&1 && return 2   # an Xcode project alone: no `swift test`
  return 1
}
swift_typecheck() { :; }
swift_test() { [ -f "$1/Package.swift" ] && echo "swift test"; return 0; }
swift_ci() { echo ci-swift.yml; }
swift_ci_steps() { echo swift.yml; }   # its piece of a ci.yml for several stacks (templates/workflows/ci-stacks/)
swift_audit() { :; }
