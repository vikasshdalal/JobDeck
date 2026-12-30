#!/bin/bash
# Use the same standalone Python for building and optional module setup.
set -e
cd "$(dirname "$0")/.."
if [ -z "$JOBDECK_PYTHON" ]; then
  JOBDECK_PYTHON="$HOME/.local/share/uv/python/cpython-3.11-macos-aarch64-none"
  if [ ! -x "$JOBDECK_PYTHON/bin/python3.11" ]; then
    command -v uv >/dev/null || { echo "Install uv or set JOBDECK_PYTHON. See README.md." >&2; exit 1; }
    uv python install 3.11 >&2
    executable="$(uv python find --managed-python --no-project 3.11)"
    JOBDECK_PYTHON="$("$executable" -I -c 'import sys; print(sys.base_prefix)')"
  fi
fi
exec "$JOBDECK_PYTHON/bin/python3.11" -I -B "$@"
