# slickrails stack adapter: Go. Parts: detect, typecheck, test, ci, audit (see stacks/lib.sh).
go_detect() { [ -f "$1/go.mod" ]; }
go_typecheck() { echo "go build ./..."; }
go_test() { echo "go test ./..."; }
go_ci() { echo ci-go.yml; }
go_ci_steps() { echo go.yml; }   # its piece of a ci.yml for several stacks (templates/workflows/ci-stacks/)
go_audit() { :; }   # security.yml runs govulncheck when go.mod is there
