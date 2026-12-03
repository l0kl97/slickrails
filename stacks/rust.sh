# slickrails stack adapter: Rust. Parts: detect, typecheck, test, ci, audit (see stacks/lib.sh).
rust_detect() { [ -f "$1/Cargo.toml" ]; }
rust_typecheck() { echo "cargo check --quiet"; }
rust_test() { echo "cargo test --quiet"; }
rust_ci() { echo ci-rust.yml; }
rust_audit() { :; }   # security.yml runs cargo audit when Cargo.lock is there
rust_start() { [ -f "$1/src/main.rs" ] && echo "cargo run"; return 0; }
