# Stack support

`install.sh` finds every stack the repo uses, in the root and one folder
down, and writes their checks into `.slickrails/config.sh` plus a CI
workflow. Each stack is an adapter in the kit's `stacks/` (detect, checks,
audit) plus a CI piece. Several stacks are joined with `&&`; a folder's
command runs there: `python3 -m pytest -q && (cd web && pnpm run
--if-present test)`. A stack whose files bring nothing to check (a
`package.json` without `test`/`typecheck` script, Python without
`tests/`) counts only when nothing else is found; a `package.json` next to
another stack never does. The `ci.yml` is put together from each
adapter's CI piece (`templates/workflows/ci-stacks/`), for one stack or
several: every stack set up and installed in its folder, then the checks
from `config.sh` once. Code only in a folder
gets no `ci.yml` (PHP excepted), with a warning. Details:
`docs/features/stack-adapters.md`, `docs/features/multi-stack-ci.md`.

| Stack | Detected by | Local checks (pre-push / session) | CI piece (`templates/workflows/ci-stacks/`) |
|---|---|---|---|
| Node/TS | `package.json` | typecheck + test via your package manager | `node.yml` (PM-aware) |
| Python | `pyproject.toml` / `requirements*.txt` | `pytest` (if `tests/`) | `python.yml` |
| Swift | `Package.swift` / `*.xcodeproj` | `swift test` | `swift.yml` (macOS runner) |
| Go | `go.mod` | `go build ./...` + `go test ./...` | `go.yml` |
| Rust | `Cargo.toml` | `cargo check` + `cargo test` | `rust.yml` |
| Ruby | `Gemfile` | `rspec` (if `spec/`) or `rake test` | `ruby.yml` |
| JVM | `pom.xml` / `build.gradle(.kts)` | `mvn test` / `gradlew test` | `jvm.yml` |
| PHP/Laravel | `composer.json` (+ `artisan`, or `phpunit.xml`) | `composer audit` (when `composer.lock` changed) + `composer analyse` or PHPStan with a `phpstan.neon`; `php artisan test` or PHPUnit; before commit `php -l` + `pint --test` on staged files and no growing PHPStan baseline | `php.yml` (also for code only in a folder like `laravel/`) |

**Self-check:** `slickrails init` and `slickrails status` list per stack
whether its test, typecheck and start command is there and can run here
(tool on PATH, dependencies installed, configuration there; nothing is
run), and how to fix what is not. Details: `docs/features/self-check.md`.

**One set of checks:** the `ci.yml` runs the commands from
`.slickrails/config.sh` once (after each stack's CI piece set it up and
installed its dependencies), the same ones the pre-push hook and the Stop
gate run. Change a check there and CI follows. Lint, formatting and build
steps stay in the stack's CI piece.

**Dependency audit** (`security.yml`): npm, pnpm, pip, Go
(`govulncheck`), Rust (`cargo audit`), Ruby (`bundler-audit`), each only
when its lockfile is there. Not covered: yarn, bun, JVM. PHP gets its own
`security-php.yml` (`composer audit`, in the PHP folder), only where PHP is and no workflow of the repo's own
runs `composer audit` already.

**Node package managers:** the `packageManager` field in `package.json`
(`"pnpm@10.32.1"`, what Corepack reads) decides when it names npm, pnpm, yarn or bun;
otherwise the lockfile does — `bun.lockb`/`bun.lock` before `yarn.lock` before
`pnpm-lock.yaml`, else npm — and with several lockfiles the installer warns and
names its choice. Node's CI piece applies the same rule and names
its choice in the step log.

**Monorepos:** stacks one folder down are found (see above); for deeper
workspaces point `CHECK_TEST` at your workspace runner (`pnpm -r test`,
`turbo run test`, `cargo test --workspace`). Path-filtered per-package
CI is on the roadmap.

**Windows:** hooks and installer are POSIX `sh` and run under Git
Bash (Git for Windows). The full suite runs in CI on `windows-latest`
and blocks merges like Linux and macOS. Without symlink permission
`bootstrap.sh` installs a small launcher instead of a link.

**Wrong guess?** `.slickrails/config.sh` is yours — edit the commands;
`install.sh` never overwrites it. One exception, an addition: a stack that
appears after the install (`slickrails status` names it) gets its commands
added behind yours by the next `slickrails init`; every other value stays,
and a check you removed from a stack init already knew is not put back
(init records the stacks in `SLICKRAILS_STACKS`; for an install by a kit before 1.7.0 the first init only records
them and adds nothing). A `CHECK_TEST` line in
another form than `KEY="..."` is left alone, and init prints what to add. An empty `CHECK_TEST` is a problem in
`slickrails doctor` (exit 1), not only a warning on the day of the install.
