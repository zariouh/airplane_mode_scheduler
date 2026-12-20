#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
out=${LAB_OUT:?}
mkdir -p "$out/classes" "$out/dex"
tools=$ANDROID_HOME/build-tools/35.0.0
android=$ANDROID_HOME/platforms/android-36/android.jar
javac --release 11 -cp "$android" -d "$out/classes" ./*.java
"$tools/d8" --min-api 34 --lib "$android" --output "$out/dex" "$out"/classes/lab/voice/*.class
"$tools/aapt2" compile --dir res -o "$out/res.zip"
"$tools/aapt2" link -I "$android" --manifest AndroidManifest.xml "$out/res.zip" -o "$out/base.apk"
cd "$out"
(cd dex && zip -q ../base.apk classes.dex)
"$tools/zipalign" -f 4 base.apk aligned.apk
if [[ ! -e disposable.jks ]]; then
    keytool -genkeypair -alias lab -dname CN=Disposable -keyalg RSA -validity 2 -keystore disposable.jks -storepass disposable -keypass disposable
fi
"$tools/apksigner" sign --ks disposable.jks --ks-pass pass:disposable --out probe.apk aligned.apk
