#!/bin/sh
# Check whether the phone appears in this Mac's AirDrop: open Finder's AirDrop window, screenshot it,
# and print recent sharingd discovery lines. Usage: tools/inbound/mac-watch.sh [output-prefix]
set -u
OUT=${1:-/tmp/airdrop-$(date +%H%M%S)}
osascript -e 'tell application "Finder" to activate' \
          -e 'tell application "System Events" to keystroke "r" using {command down, shift down}' \
          >/dev/null 2>&1 || true
sleep 4
screencapture -x "$OUT.png" 2>/dev/null && echo "screenshot: $OUT.png"
echo "--- sharingd (last 90 s) ---"
log show --style compact --predicate 'process == "sharingd"' --last 90s 2>/dev/null |
  grep -iE "endpoint|peer|advertis|discover|SDBLENearby|AirDropNW" | tail -40
