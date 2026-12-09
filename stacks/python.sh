# slickrails stack adapter: Python. Parts: detect, typecheck, test, ci, audit (see stacks/lib.sh).
python_detect() { # 0 = Python with something to check, 2 = Python files but nothing to check, 1 = no Python
  { [ -f "$1/pyproject.toml" ] || ls "$1"/requirements*.txt >/dev/null 2>&1; } || return 1
  [ -d "$1/tests" ] || return 2
}
python_typecheck() { :; }
python_test() { [ -d "$1/tests" ] && echo "python3 -m pytest -q"; return 0; }
python_audit() {
  for F in "$1"/requirements*.txt "$1"/requirements*.in "$1/pyproject.toml" "$1/Pipfile" "$1/Pipfile.lock" "$1/uv.lock" "$1/poetry.lock"; do
    [ -f "$F" ] && { echo pip; return 0; }
  done
  return 0
}

# self-check (stacks/lib.sh): Django's manage.py; python3, and pytest installed for it (a virtual environment not active
# is the usual reason); a typecheck named in the project files but not run is "not set up"
python_start() { [ -f "$1/manage.py" ] && echo "python3 manage.py runserver"; return 0; }
python_selfcheck() {
  if [ -z "$3" ]; then
    case "$2" in
      test) echo "missing no tests/ folder — add pytest tests in tests/";;
      typecheck)
        if grep -Eqs '(^|[^a-z])(mypy|pyright)([^a-z]|$)' "$1/pyproject.toml" "$1"/requirements*.txt; then
          echo "unset mypy or pyright is listed, but no typecheck runs — add it to CHECK_TYPECHECK (e.g. python3 -m mypy .)"
        else echo "missing none (optional: mypy or pyright, then CHECK_TYPECHECK)"; fi;;
      start) echo "missing no manage.py — name the start command in CLAUDE.md/AGENTS.md";;
    esac
    return 0
  fi
  PY_T="$(stacks_tool "$1" python3)"; [ -n "$PY_T" ] && { echo "$PY_T"; return 0; }
  # found, not imported, and from / : a pytest.py in the repo is neither run nor taken for pytest
  if [ "$2" = test ] && ! ( cd / && python3 -c "import importlib.util, sys; sys.exit(importlib.util.find_spec('pytest') is None)" ) >/dev/null 2>&1; then
    PY_V=""; for PY_D in .venv venv; do [ -d "$1/$PY_D" ] && PY_V="$PY_D"; done
    if [ -n "$PY_V" ]; then echo "broken pytest is not installed for python3 — activate the virtual environment ($PY_V/), where git hooks find it"
    else echo "broken pytest is not installed for python3 — install the dependencies (e.g. python3 -m pip install -r requirements.txt pytest)"; fi
  fi
  return 0
}

# boundary check suggestion (stacks/lib.sh): import-linter; ignore_imports in its contract is the baseline
python_arch() {
  echo 'import-linter (pip install import-linter) → CHECK_ARCH="lint-imports" (contracts in .importlinter or pyproject.toml; ignore_imports = baseline)'
}
