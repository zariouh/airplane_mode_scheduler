#!/usr/bin/env bash
set -eu
out="$1/root"
here="$(cd "$(dirname "$0")" && pwd)"
sdk="$ANDROID_HOME"
tools="$sdk/build-tools/36.0.0"
platform="$sdk/platforms/android-36/android.jar"
mkdir -p "$out"/{dex,classes,assets}
cd "$out"
for artifact in core service; do
 curl -fsSL --retry 3 "https://jitpack.io/com/github/topjohnwu/libsu/$artifact/5.2.2/$artifact-5.2.2.aar" -o "$artifact.aar"
done
sha256sum -c <<'HASH'
7fa96304656374cdd1bcffa99695a8a049b76ccbad77d6b7f6cb086a5b8aff6d  service.aar
0a2e3354654a57e039143c9820594762a5681a935480156d3457f6f029e771ad  core.aar
HASH
for artifact in core service; do unzip -p "$artifact.aar" classes.jar > "$artifact.jar"; done
unzip -p service.aar assets/main.jar > assets/main.jar
javac --release 8 -cp "$platform:service.jar:core.jar" -d classes "$here/RootLab.java" "$here/CancelAction.java"
jar cf lab.jar -C classes .
"$tools/d8" --lib "$platform" --min-api 33 --output dex core.jar service.jar lab.jar
"$tools/aapt2" link -I "$platform" --manifest "$here/AndroidManifest.xml" --min-sdk-version 33 --target-sdk-version 36 -A assets -o resources.apk
(cd dex && zip -q ../resources.apk classes.dex)
keytool -genkeypair -keystore lab.p12 -storepass disposable -alias lab -keyalg RSA -keysize 2048 -validity 2 -dname CN=RootServiceLab >/dev/null 2>&1
"$tools/zipalign" -f 4 resources.apk aligned.apk
"$tools/apksigner" sign --ks lab.p12 --ks-pass pass:disposable --out lab.apk aligned.apk

# Signed upgrade for the explicit replacement control.
"$tools/aapt2" link -I "$platform" --manifest "$here/AndroidManifest.xml" --version-code 2 --version-name 2 --min-sdk-version 33 --target-sdk-version 36 -A assets -o upgrade.apk
(cd dex && zip -q ../upgrade.apk classes.dex)
"$tools/zipalign" -f 4 upgrade.apk upgrade-aligned.apk
"$tools/apksigner" sign --ks lab.p12 --ks-pass pass:disposable --out lab-v2.apk upgrade-aligned.apk
