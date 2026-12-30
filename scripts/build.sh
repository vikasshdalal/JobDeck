#!/bin/bash
# Build in this checkout. Nothing is copied into Applications or LaunchAgents.
set -e
cd "$(dirname "$0")/.."
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || {
  echo "Use an Apple silicon Mac in a native terminal." >&2; exit 1;
}
xcrun --find swiftc >/dev/null
JOBDECK_PYTHON="$(bash scripts/python.sh -c 'import sys; print(sys.base_prefix)')"
export JOBDECK_PYTHON
for item in bin/python3.11 lib/libpython3.11.dylib include/python3.11/Python.h lib/python3.11/LICENSE.txt; do
  test -f "$JOBDECK_PYTHON/$item" || { echo "Missing $item in JOBDECK_PYTHON." >&2; exit 1; }
done
"$JOBDECK_PYTHON/bin/python3.11" -B macOS/build.py
echo "Built dist/Jobdeck.dmg. Open it and drag Jobdeck into Applications."
