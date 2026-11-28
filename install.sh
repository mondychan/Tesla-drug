#!/usr/bin/env sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PYTHON_BIN=${PYTHON:-python3}
VENV_PYTHON="$ROOT/.venv/bin/python"

if ! command -v "$PYTHON_BIN" >/dev/null 2>&1; then
    echo "$PYTHON_BIN not found, please install Python 3.10 or higher first." >&2
    exit 1
fi

if ! "$PYTHON_BIN" -c 'import sys; raise SystemExit(sys.version_info < (3, 10))'; then
    echo "Python 3.10 or higher required." >&2
    exit 1
fi

if [ ! -x "$VENV_PYTHON" ]; then
    "$PYTHON_BIN" -m venv "$ROOT/.venv"
fi

"$VENV_PYTHON" -m pip install -r "$ROOT/app/requirements.txt"

printf '\nDependencies installed. Manage services:\n'
printf '  %s start --ip <hotspot interface IPv4>\n' "$ROOT/fsd-mitm"
printf '  %s status\n' "$ROOT/fsd-mitm"
printf '  %s stop\n' "$ROOT/fsd-mitm"
