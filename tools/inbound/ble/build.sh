#!/bin/sh
# Build bledrop.apk with nothing but the Android SDK build-tools (no Gradle).
#
#   tools/inbound/ble/build.sh            -> out/bledrop.apk (+ open/logcat helper scripts)
#
# Requires ANDROID_HOME (or a default homebrew commandlinetools install) with
# build-tools/*/ (aapt2, d8, zipalign, apksigner), platforms/android-34/android.jar and a JDK.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
SRC=$ROOT/src/bledrop
OUT=$ROOT/out
SDK=${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}
BT=$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1)
JAR=$(ls "$SDK"/platforms/android-*/android.jar 2>/dev/null | sort -V | tail -1)
KEYSTORE=${BLEDROP_KEYSTORE:-$HOME/.android/bledrop-debug.keystore}
KS_PASS=${BLEDROP_KSPASS:-android}

[ -n "$BT" ] || { echo "no build-tools under $SDK" >&2; exit 1; }
[ -n "$JAR" ] || { echo "no platforms/*/android.jar under $SDK" >&2; exit 1; }
echo "build-tools: $BT"
echo "android.jar: $JAR"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bledrop.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/classes" "$WORK/dex" "$OUT"

# 1. compile (Java 17 bytecode; d8 in build-tools 34+ accepts it)
find "$SRC/java" -name '*.java' | sed 's/.*/"&"/' > "$WORK/sources.txt"
javac -Xlint:-options -source 17 -target 17 \
      -classpath "$JAR" -d "$WORK/classes" @"$WORK/sources.txt"
echo "javac: $(find "$WORK/classes" -name '*.class' | wc -l | tr -d ' ') classes"

# 2. dex (d8 wants a jar/dir; a path with spaces confuses its @argfile parsing)
(cd "$WORK/classes" && jar cf "$WORK/classes.jar" .)
"$BT/d8" --release --min-api 29 --lib "$JAR" --output "$WORK/dex" "$WORK/classes.jar"
echo "d8: $(ls -l "$WORK/dex/classes.dex" | awk '{print $5}') bytes"

# 3. resources + manifest
"$BT/aapt2" link -o "$WORK/base.apk" -I "$JAR" \
      --manifest "$SRC/AndroidManifest.xml" \
      --min-sdk-version 29 --target-sdk-version 34 \
      --version-code 1 --version-name 1.0

# 4. add the dex at the archive root, align, sign
(cd "$WORK/dex" && zip -q "$WORK/base.apk" classes.dex)
"$BT/zipalign" -f -p 4 "$WORK/base.apk" "$WORK/aligned.apk"

if [ ! -f "$KEYSTORE" ]; then
    echo "generating debug keystore $KEYSTORE"
    mkdir -p "$(dirname "$KEYSTORE")"
    keytool -genkeypair -keystore "$KEYSTORE" -storepass "$KS_PASS" -keypass "$KS_PASS" \
            -alias bledrop -keyalg RSA -keysize 2048 -validity 10000 \
            -dname "CN=bledrop, O=s23tweaks, C=US" >/dev/null 2>&1
fi
"$BT/apksigner" sign --ks "$KEYSTORE" --ks-pass "pass:$KS_PASS" \
      --out "$OUT/bledrop.apk" "$WORK/aligned.apk"
"$BT/apksigner" verify --print-certs "$OUT/bledrop.apk" | head -3

cp "$HERE/run-test.sh" "$OUT/run-test.sh" 2>/dev/null || true
echo "built: $OUT/bledrop.apk ($(ls -l "$OUT/bledrop.apk" | awk '{print $5}') bytes)"
echo "sha256: $(shasum -a 256 "$OUT/bledrop.apk" | awk '{print $1}')"
