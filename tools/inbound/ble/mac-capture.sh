#!/bin/sh
# Mac-side observation for the bledrop experiment: capture what sharingd does and what Finder shows.
#
#   tools/inbound/ble/mac-capture.sh start <tag>   start `log stream` + note the AirDrop window state
#   tools/inbound/ble/mac-capture.sh shot <tag>    screenshot (Finder AirDrop window) + stop the stream
#
# Outputs land in docs/inbound/ble-captures/: <tag>.sharingd.log, <tag>.png
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
DIR=$ROOT/docs/inbound/ble-captures
mkdir -p "$DIR"
PIDF=$DIR/.logstream.pid

case "${1:-}" in
start)
    tag=${2:-run}
    [ -f "$PIDF" ] && kill "$(cat "$PIDF")" 2>/dev/null || true
    log stream --predicate 'subsystem == "com.apple.sharing" OR subsystem == "com.apple.bluetooth"' \
        --level debug --style compact > "$DIR/$tag.sharingd.log" 2>&1 &
    echo $! > "$PIDF"
    echo "streaming sharingd/Bluetooth logs to $DIR/$tag.sharingd.log"
    ;;
shot)
    tag=${2:-run}
    screencapture -x "$DIR/$tag.png"
    [ -f "$PIDF" ] && kill "$(cat "$PIDF")" 2>/dev/null || true
    rm -f "$PIDF"
    echo "wrote $DIR/$tag.png and $DIR/$tag.sharingd.log"
    ;;
*)
    echo "usage: $0 {start|shot} <tag>" >&2
    exit 2
    ;;
esac
