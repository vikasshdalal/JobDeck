#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/history" && rmdir "$work"' EXIT
sources=(macOS/App/*.swift)

# Compile the models without the SwiftUI app's @main entry point.
xcrun swiftc -D JOBDECK_TEST -swift-version 5 -parse-as-library "$sources[@]" tests/sentinel_history.swift -o "$work/history"
"$work/history"
