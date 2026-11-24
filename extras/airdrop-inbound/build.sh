#!/usr/bin/env bash
# Build the AirDrop Inbound KernelSU module -> out/s23-airdrop-inbound-<version>.zip
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
command -v zip >/dev/null || { echo "zip not found" >&2; exit 1; }
(cd "$HERE" && shasum -a 256 -c payload.sha256 >/dev/null) || { echo "payload hash mismatch" >&2; exit 1; }
VER=$(sed -n 's/^version=//p' "$HERE/module.prop" | head -n 1)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
S=$W/s23_airdrop_inbound; mkdir -p "$S/ko"
cp "$HERE"/{module.prop,customize.sh,action.sh,service.sh,inbound-apply.sh,inbound-watch.sh,uninstall.sh,payload.sha256,nl80211tool,README.md} "$S/"
cp "$HERE"/ko/*.ko "$S/ko/"
find "$S" -type d -exec chmod 755 {} +; find "$S" -type f -exec chmod 644 {} +
chmod 755 "$S"/{customize.sh,action.sh,service.sh,inbound-apply.sh,inbound-watch.sh,uninstall.sh,nl80211tool}
mkdir -p "$ROOT/out"; Z=$ROOT/out/s23-airdrop-inbound-$VER.zip; rm -f "$Z"
(cd "$S" && find . -exec touch -h -t 202601010000 {} + && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort |
  COPYFILE_DISABLE=1 zip -q -X -9 -@ "$Z")
echo "Built $Z ($(wc -c < "$Z" | tr -d ' ') bytes)"; shasum -a 256 "$Z"
