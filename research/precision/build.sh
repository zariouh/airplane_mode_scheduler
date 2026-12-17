#!/usr/bin/env bash
set -eu
out="$1/root"
here="$(cd "$(dirname "$0")" && pwd)"
sdk="$ANDROID_HOME"
tools="$sdk/build-tools/36.0.0"
platform="$sdk/platforms/android-36/android.jar"
mkdir -p "$out"/{dex,classes,assets}
cd "$out"
javac --release 8 -cp "$platform" -d classes "$here/Probe.java"
jar cf lab.jar -C classes .
"$tools/d8" --lib "$platform" --min-api 33 --output dex lab.jar
"$tools/aapt2" link -I "$platform" --manifest "$here/AndroidManifest.xml" --min-sdk-version 33 --target-sdk-version 36 -o resources.apk
(cd dex && zip -q ../resources.apk classes.dex)
keytool -genkeypair -keystore lab.p12 -storepass disposable -alias lab -keyalg RSA -keysize 2048 -validity 2 -dname CN=PrecisionLab >/dev/null 2>&1
"$tools/zipalign" -f 4 resources.apk aligned.apk
"$tools/apksigner" sign --ks lab.p12 --ks-pass pass:disposable --out lab.apk aligned.apk
