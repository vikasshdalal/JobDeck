#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -f "$tmp/screens" "$tmp/orbit" && rmdir "$tmp" 2>/dev/null || true' EXIT
mkdir -p docs/images
xcrun swiftc -D JOBDECK_TEST -D JOBDECK_SCREENSHOTS -swift-version 5 -parse-as-library macOS/App/*.swift tests/screenshots.swift -o "$tmp/screens"
HOME="$tmp" "$tmp/screens"
xcrun swiftc -D JOBDECK_SCREENSHOTS -O -swift-version 5 -parse-as-library macOS/App/{Readout,Hardware,OrbitSignals,Orbit}.swift tests/orbit_frame.swift -o "$tmp/orbit"
"$tmp/orbit" docs/images/orbit.png 1
