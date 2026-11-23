#!/usr/bin/env bash
# Build the standalone Mosey AirDrop KernelSU module.
#   MOSEY_SRC=<dir with MoseyApp.apk, mosey_server, libmosey_daemon_ffi.so, the XMLs and moseyrun> \
#     extras/mosey-only/build.sh
# Output: out/mosey-airdrop-<version>.zip
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
SRC=${MOSEY_SRC:-$HERE/mosey}
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
command -v zip >/dev/null || die "zip not found"
for f in MoseyApp.apk mosey_server libmosey_daemon_ffi.so moseyrun \
         privapp-permissions-com.google.android.mosey.xml preinstalled-packages-com.google.android.mosey.xml \
         hiddenapi-allowlist-mosey.xml manifest_mosey.xml; do
  [ -f "$SRC/$f" ] || die "$SRC/$f missing"
done
VER=$(sed -n 's/^version=//p' "$HERE/module.prop" | head -n 1)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
S=$W/mosey_airdrop; mkdir -p "$S/mosey"
cp "$HERE/module.prop" "$HERE/customize.sh" "$HERE/post-fs-data.sh" "$HERE/service.sh" "$HERE/uninstall.sh" "$S/"
for f in MoseyApp.apk mosey_server libmosey_daemon_ffi.so privapp-permissions-com.google.android.mosey.xml \
         preinstalled-packages-com.google.android.mosey.xml hiddenapi-allowlist-mosey.xml manifest_mosey.xml; do
  cp "$SRC/$f" "$S/mosey/"
done
cp "$SRC/moseyrun" "$S/moseyrun"
find "$S" \( -name '._*' -o -name .DS_Store -o -name __MACOSX \) -prune -exec rm -rf {} +
find "$S" -type d -exec chmod 755 {} +
find "$S" -type f -exec chmod 644 {} +
for f in customize.sh post-fs-data.sh service.sh uninstall.sh moseyrun; do chmod 755 "$S/$f"; done
mkdir -p "$ROOT/out"; Z=$ROOT/out/mosey-airdrop-$VER.zip; rm -f "$Z"
(cd "$S" && find . -exec touch -h -t 202601010000 {} + && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort |
  COPYFILE_DISABLE=1 zip -q -X -9 -@ "$Z")
echo "Built $Z ($(wc -c < "$Z" | tr -d ' ') bytes)"
if command -v shasum >/dev/null; then shasum -a 256 "$Z"; fi
