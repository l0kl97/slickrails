# slickrails stack adapter: Python. Parts: detect, typecheck, test, ci, audit (see stacks/lib.sh).
python_detect() { # 0 = Python with something to check, 2 = Python files but nothing to check, 1 = no Python
  { [ -f "$1/pyproject.toml" ] || ls "$1"/requirements*.txt >/dev/null 2>&1; } || return 1
  [ -d "$1/tests" ] || return 2
}
python_typecheck() { :; }
python_test() { [ -d "$1/tests" ] && echo "python3 -m pytest -q"; return 0; }
python_ci() { echo ci-python.yml; }
python_ci_steps() { echo python.yml; }   # its piece of a ci.yml for several stacks (templates/workflows/ci-stacks/)
python_audit() {
  for F in "$1"/requirements*.txt "$1"/requirements*.in "$1/pyproject.toml" "$1/Pipfile" "$1/Pipfile.lock" "$1/uv.lock" "$1/poetry.lock"; do
    [ -f "$F" ] && { echo pip; return 0; }
  done
  return 0
}
