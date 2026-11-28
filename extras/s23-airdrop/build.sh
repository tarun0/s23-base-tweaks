#!/usr/bin/env bash
# Build the S23 AirDrop KernelSU module.
#   MOSEY_SRC=<dir with MoseyApp.apk, mosey_server, libmosey_daemon_ffi.so, the 4 Mosey XMLs, moseyrun> \
#   INBOUND_KO_DIR=<dir with qca6490-inbound.ko, wonder.ko and wifikick.ko> extras/s23-airdrop/build.sh
# Output: out/s23-airdrop-<version>.zip
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
SRC=${MOSEY_SRC:?set MOSEY_SRC}; KO=${INBOUND_KO_DIR:?set INBOUND_KO_DIR}
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
command -v zip >/dev/null || die "zip not found"
MOSEY="MoseyApp.apk mosey_server libmosey_daemon_ffi.so privapp-permissions-com.google.android.mosey.xml preinstalled-packages-com.google.android.mosey.xml hiddenapi-allowlist-mosey.xml manifest_mosey.xml"
for f in $MOSEY moseyrun; do [ -f "$SRC/$f" ] || die "$SRC/$f missing"; done
for f in qca6490-inbound.ko wonder.ko wifikick.ko; do [ -f "$KO/$f" ] || die "$KO/$f missing"; done
VER=$(sed -n 's/^version=//p' "$HERE/module.prop" | head -n 1)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
S=$W/s23_airdrop; mkdir -p "$S/mosey" "$S/ko" "$S/webroot"
cp "$HERE"/{module.prop,customize.sh,post-fs-data.sh,service.sh,action.sh,doctor.sh,uninstall.sh,inbound-apply.sh,inbound-watch.sh,wifi-rescue.sh,payload.sha256,nl80211tool,README.md} "$S/"
cp "$HERE/webroot/index.html" "$S/webroot/"
for f in $MOSEY; do cp "$SRC/$f" "$S/mosey/"; done
cp "$SRC/moseyrun" "$S/moseyrun"
cp "$KO/qca6490-inbound.ko" "$KO/wonder.ko" "$KO/wifikick.ko" "$S/ko/"
(cd "$S" && shasum -a 256 -c payload.sha256) || die "inbound payload hash mismatch"
[ -f "$ROOT/tools/inbound/nl80211tool" ] && { cmp -s "$HERE/nl80211tool" "$ROOT/tools/inbound/nl80211tool" || die "nl80211tool differs from tools/inbound/nl80211tool"; }
find "$S" \( -name '._*' -o -name .DS_Store -o -name __MACOSX \) -prune -exec rm -rf {} +
find "$S" -type d -exec chmod 755 {} +; find "$S" -type f -exec chmod 644 {} +
for f in customize.sh post-fs-data.sh service.sh action.sh doctor.sh uninstall.sh inbound-apply.sh inbound-watch.sh wifi-rescue.sh nl80211tool moseyrun; do chmod 755 "$S/$f"; done
mkdir -p "$ROOT/out"; Z=$ROOT/out/s23-airdrop-$VER.zip; rm -f "$Z"
(cd "$S" && find . -exec touch -h -t 202601010000 {} + && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort |
  COPYFILE_DISABLE=1 zip -q -X -9 -@ "$Z")
echo "Built $Z ($(wc -c < "$Z" | tr -d ' ') bytes)"; shasum -a 256 "$Z"
