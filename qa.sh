#!/bin/bash
# One command for every check that needs no model and no live service. Stops at the first failure.
set -eu
cd "$(dirname "$0")"
if command -v gitleaks >/dev/null; then gitleaks git --no-banner --redact .; else echo "NOT RUN: secret scan (brew install gitleaks)"; fi
bash mac-local/tests/check.sh
PY=mac-local/.venv/bin/python
if [ -x "$PY" ]; then "$PY" mac-local/tests/router/check.py; else echo "NOT RUN: planner checks (run ./install.sh first)"; fi
