#!/usr/bin/env bash
# Disposable GitHub runner or an equivalent hardware-accelerated Android host.
set -euo pipefail
sdk="${ANDROID_HOME:?}"
api="${ANDROID_API:?}"
out="${RUNNER_TEMP:?}/lifetime-evidence"
name="lifetime-$api"
export ANDROID_AVD_HOME="$RUNNER_TEMP/lifetime-avds"
export PATH="$sdk/platform-tools:$sdk/emulator:$PATH"
mkdir -p "$out" "$ANDROID_AVD_HOME"
manager=$(find "$sdk/cmdline-tools" -path '*/bin/sdkmanager' | sort | tail -1)
image="system-images;android-$api;google_apis;x86_64"
# Build and provision first. Bound the entire emulator experiment, including boot.
if [[ ${1:-} != --run-fixture ]]; then
    "$manager" --install 'platforms;android-36' 'build-tools;36.0.0' emulator "$image"
    echo no | "$(dirname "$manager")/avdmanager" create avd -f -n "$name" -k "$image" --device pixel_6
    sudo chmod a+rw /dev/kvm
    python3 tool/observer_e2e/prepare.py
    flutter precache --android
    flutter pub get --enforce-lockfile
    flutter build apk --debug --target-platform android-x64 --no-pub
    (cd android && ./gradlew --console=plain :app:assembleDebugAndroidTest -Ptarget-platform=android-x64)
    (cd android && ./gradlew --stop)
    exec timeout --kill-after=10s 540s bash "$0" --run-fixture
fi
"$sdk/emulator/emulator" -avd "$name" -port 5554 -no-window -no-audio -no-boot-anim \
  -no-snapshot -no-metrics -memory 2048 -cores 2 -gpu swiftshader_indirect > "$out/emulator.log" 2>&1 &
emu=$!
trap 'kill "$emu" 2>/dev/null || true' EXIT
for _ in {1..120}; do
    kill -0 "$emu"
    if [[ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then break; fi
    sleep 2
done
test "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1
adb shell settings put global device_provisioned 1
adb shell settings put secure user_setup_complete 1
adb shell cmd statusbar disable-for-setup false
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
adb install -r -g build/app/outputs/apk/debug/app-debug.apk
adb install -r -g build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk
failed=0
for variant in journey uninterrupted scheduled managed observer; do
    adb shell pm clear com.airplane.scheduler
    adb logcat -c
    adb shell am instrument -w -e variant "$variant" -e class com.airplane.scheduler.RealSession \
        com.airplane.scheduler.test/androidx.test.runner.AndroidJUnitRunner | tee "$out/$variant.txt"
    adb logcat -d -s REAL_SESSION:I > "$out/$variant-events.txt"
    adb exec-out run-as com.airplane.scheduler cat shared_prefs/native_scheduler.xml > "$out/$variant-state.xml"
    adb exec-out run-as com.airplane.scheduler cat no_backup/observer-events > "$out/$variant-observer.txt" || true
    adb shell settings get global airplane_mode_on > "$out/$variant-final-setting.txt"
    grep -q 'OK (1 test)' "$out/$variant.txt" || failed=1
done
exit "$failed"
