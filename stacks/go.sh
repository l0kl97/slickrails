# slickrails stack adapter: Go. Parts: detect, typecheck, test, ci, audit (see stacks/lib.sh).
go_detect() { [ -f "$1/go.mod" ]; }
go_typecheck() { echo "go build ./..."; }
go_test() { echo "go test ./..."; }
go_ci() { echo ci-go.yml; }
go_audit() { :; }   # security.yml runs govulncheck when go.mod is there
go_start() { [ -f "$1/main.go" ] && echo "go run ."; return 0; }
