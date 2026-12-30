#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/test.aiff" "$work/test.wav" "$work/test" && rmdir "$work"' EXIT
# Synthetic speech only. Never open a microphone or play sound.
say -v Samantha -o "$work/test.aiff" 'How much WhatsApp quota do I have left?'
afconvert -f WAVE -d LEI16@48000 -c 1 "$work/test.aiff" "$work/test.wav"
xcrun swiftc -swift-version 5 -D JOBDECK_TEST -parse-as-library macOS/App/*.swift tests/voice_input.swift -o "$work/test"
"$work/test" "$work/test.wav" quota left
say -v Samantha -o "$work/test.aiff" 'How much memory do I have?'
afconvert -f WAVE -d LEI16@48000 -c 1 "$work/test.aiff" "$work/test.wav"
"$work/test" "$work/test.wav" memory have
say -v Samantha -o "$work/test.aiff" 'Hello Orbit, how much memory do I have?'
afconvert -f WAVE -d LEI16@48000 -c 1 "$work/test.aiff" "$work/test.wav"
"$work/test" "$work/test.wav" memory have wake
# Leave time for the speech recognizer to finalize short commands.
if [[ "${1:-}" == "--planning" ]]; then
  for phrase in "My task plan" "Find 30 free minutes" "What if my meeting runs over by 15 minutes" \
    "Start focus for 25 minutes" "Please pause my focus" "Resume focus" "Return briefing" \
    "Deadlines at risk" "Mac workload" "WhatsApp pace"; do
    say -v Samantha -o "$work/test.aiff" "$phrase [[slnc 2000]]"
    afconvert -f WAVE -d LEI16@48000 -c 1 "$work/test.aiff" "$work/test.wav"
    "$work/test" "$work/test.wav" --command "$phrase"
  done
fi
