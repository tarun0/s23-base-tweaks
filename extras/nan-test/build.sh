#!/bin/sh
# Build the tiny Wi-Fi Aware test APK (no Gradle).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
SDK=${ANDROID_SDK_ROOT:-/opt/homebrew/share/android-commandlinetools}
BT=$SDK/build-tools/34.0.0
JAR=$SDK/platforms/android-37.0/android.jar
[ -f "$JAR" ] || JAR=$SDK/platforms/android-34/android.jar
W=$HERE/build; rm -rf "$W"; mkdir -p "$W/classes" "$W/dex"
"$BT/aapt2" link -o "$W/base.apk" -I "$JAR" --manifest "$HERE/AndroidManifest.xml" \
    --min-sdk-version 33 --target-sdk-version 35 --version-code 1 --version-name 1.0
javac -source 17 -target 17 -classpath "$JAR" -d "$W/classes" \
    "$HERE/src/com/s23/nantest/MainActivity.java"
(cd "$W/classes" && jar cf "$W/classes.jar" com)
d8 --lib "$JAR" --output "$W/dex" "$W/classes.jar"
(cd "$W/dex" && zip -q "$W/base.apk" classes.dex)
"$BT/zipalign" -f 4 "$W/base.apk" "$W/aligned.apk"
KS=$HERE/debug.keystore
[ -f "$KS" ] || keytool -genkeypair -keystore "$KS" -storepass android -keypass android \
    -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Android Debug,O=Android,C=US" >/dev/null 2>&1
"$BT/apksigner" sign --ks "$KS" --ks-pass pass:android --key-pass pass:android \
    --out "$HERE/nan-test.apk" "$W/aligned.apk"
echo "built $HERE/nan-test.apk"
