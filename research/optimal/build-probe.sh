#!/usr/bin/env bash
# Build a disposable, emulator-only fixture. No release credential is used.
set -euo pipefail
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
output="$(realpath -m -- "${1:?Provide an output directory}")"
sdk="${ANDROID_HOME:?}"
tools="$sdk/build-tools/36.0.0"
platform="$sdk/platforms/android-36/android.jar"
mkdir -p "$output/classes" "$output/dex"
javac --release 8 -cp "$platform" -d "$output/classes" "$here/Probe.java" "$here/StartContext.java" "$here/LifetimeDiagnostics.java"
jar cf "$output/classes.jar" -C "$output/classes" .
"$tools/d8" --lib "$platform" --min-api 24 --output "$output/dex" "$output/classes.jar"
manifest="$here/AndroidManifest.xml"
if [[ "${START_EXPERIMENT:-0}" == 1 ]]; then manifest="$here/StartManifest.xml"; fi
key="$(mktemp -d)"
trap 'rm -rf -- "$key"' EXIT
keytool -genkeypair -keystore "$key/fixture.p12" -storepass emulatortest -alias fixture \
    -keyalg RSA -keysize 2048 -validity 2 -dname 'CN=Disposable Emulator Fixture' >/dev/null 2>&1
for variant in ${PROBE_VARIANTS:-control standard hybrid early exempt retained split display}; do
"$tools/aapt2" link -I "$platform" --manifest "$manifest" \
    --rename-manifest-package "org.goairplane.$variant" --min-sdk-version 33 --target-sdk-version 36 -o "$output/resources.apk"
(cd "$output/dex" && zip -q "$output/resources.apk" classes.dex)
"$tools/zipalign" -f 4 "$output/resources.apk" "$output/$variant-aligned.apk"
"$tools/apksigner" sign --ks "$key/fixture.p12" --ks-pass pass:emulatortest \
    --out "$output/$variant.apk" "$output/$variant-aligned.apk"
"$tools/apksigner" verify "$output/$variant.apk"
done
