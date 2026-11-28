#!/usr/bin/env sh
# install.sh - Redirect to full Linux installer
#
# This script now redirects to install-linux.sh for comprehensive
# installation with systemd integration.
#
# For simple venv setup only, see the old version in git history.

set -e

echo "=================================="
echo "FSD Intercept - Linux Installer"
echo "=================================="
echo ""
echo "This project now has a comprehensive Linux installer."
echo ""
echo "For full system installation (recommended):"
echo "  sudo ./install-linux.sh"
echo ""
echo "Or use the Makefile:"
echo "  sudo make install"
echo ""
echo "For quick start guide:"
echo "  cat QUICKSTART-LINUX.md"
echo ""

# Check if we should proceed with simple venv setup
if [ "$1" = "--venv-only" ]; then
    echo "Setting up Python venv only..."
    echo ""
    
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
    
    "$VENV_PYTHON" -m pip install -q --upgrade pip
    "$VENV_PYTHON" -m pip install -q -r "$ROOT/app/requirements.txt"
    
    echo "✓ Virtual environment ready: .venv/"
    echo ""
    echo "Development mode (run from source):"
    echo "  sudo bash app/start-hotspot.sh"
    echo "  sudo bash app/stop-hotspot.sh"
    exit 0
fi

# Default: redirect to full installer
echo "Run one of the commands above to continue."
echo ""
