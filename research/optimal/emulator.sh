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
"$manager" --install 'platforms;android-36' 'build-tools;36.0.0' emulator "$image"
echo no | "$(dirname "$manager")/avdmanager" create avd -f -n "$name" -k "$image" --device pixel_6
sudo chmod a+rw /dev/kvm
bash "$(dirname "$0")/build-probe.sh" "$RUNNER_TEMP/lifetime-apk"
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
here="$(dirname "$0")"
if [[ "${ROOT_EXPERIMENT:-0}" == 1 ]]; then
    bash "$here/root/build.sh" "$RUNNER_TEMP/lifetime-apk"
    if [[ "${ROOT_CANCEL:-0}" == 1 ]]; then
        python3 -u "$here/root/invalidation.py" "$out" "$RUNNER_TEMP/lifetime-apk"
    elif [[ "${ROOT_LONG:-0}" == 1 ]]; then
        python3 -u "$here/root/quiet.py" "$out" "$RUNNER_TEMP/lifetime-apk"
    else
        python3 -u "$here/root/trial.py" "$out" "$RUNNER_TEMP/lifetime-apk"
    fi
elif [[ "${RESOURCE_EXPERIMENT:-0}" == 1 ]]; then
    python3 -u "$here/resources.py" "$out" "$RUNNER_TEMP/lifetime-apk"
elif [[ "${DIAGNOSTIC_EXPERIMENT:-0}" == 1 ]]; then
    python3 -u "$here/diagnostics.py" "$out" "$RUNNER_TEMP/lifetime-apk"
elif [[ "${START_EXPERIMENT:-0}" == 1 ]]; then
    if [[ "${SPLIT_LIFECYCLE:-0}" == 1 ]]; then
        python3 -u "$here/../lifecycle-cost/split.py" "$out" "$RUNNER_TEMP/lifetime-apk"
    else
        python3 -u "$here/start.py" "$out" "$RUNNER_TEMP/lifetime-apk"
    fi
elif [[ "${GATE_EXPERIMENT:-0}" == 1 ]]; then
    python3 -u "$here/gate.py" "$out" "$RUNNER_TEMP/lifetime-apk" "$GATE_CASE"
elif [[ "${STATE_EXPERIMENT:-0}" == 1 ]]; then
    python3 -u "$here/states.py" "$out" "$RUNNER_TEMP/lifetime-apk"
else
    python3 -u "$here/experiment.py" "$out" "$RUNNER_TEMP/lifetime-apk" "$WAIT_MINUTES"
fi
