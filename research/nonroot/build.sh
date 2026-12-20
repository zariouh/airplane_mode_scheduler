#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
out=${LAB_OUT:?}
mkdir -p "$out/classes" "$out/dex"
tools=$ANDROID_HOME/build-tools/35.0.0
android=$ANDROID_HOME/platforms/android-36/android.jar
for module in api aidl provider shared; do
    curl -fsSL --retry 2 -o "$out/$module.aar" "https://repo.maven.apache.org/maven2/dev/rikka/shizuku/$module/13.1.5/$module-13.1.5.aar"
done
curl -fsSL --retry 2 -o "$out/manager.apk" https://github.com/RikkaApps/Shizuku/releases/download/v13.6.0/shizuku-v13.6.0.r1086.2650830c-release.apk
(cd "$out" && sha256sum --check) < SHA256SUMS
for module in api aidl provider shared; do
    unzip -p "$out/$module.aar" classes.jar > "$out/$module.jar"
done
javac --release 11 -cp "$android:$out/*" -d "$out/classes" src/*.java
"$tools/d8" --min-api 35 --lib "$android" --output "$out/dex" "$out"/*.jar "$out"/classes/lab/airprobe/*.class
"$tools/aapt2" link -I "$android" --manifest AndroidManifest.xml -o "$out/base.apk"
cd "$out"
(cd dex && zip -q ../base.apk classes.dex)
"$tools/zipalign" -f 4 base.apk aligned.apk
if [[ ! -e disposable.jks ]]; then
    keytool -genkeypair -alias lab -dname CN=Disposable -keyalg RSA -validity 2 -keystore disposable.jks -storepass disposable -keypass disposable
fi
"$tools/apksigner" sign --ks disposable.jks --ks-pass pass:disposable --out probe.apk aligned.apk
