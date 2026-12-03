#!/usr/bin/env bash
set -euo pipefail
sdk="${ANDROID_HOME:?}"
api="${ANDROID_API:-35}"
evidence="${RUNNER_TEMP:?}/observation-evidence"
image="system-images;android-$api;google_apis;x86_64"
export ANDROID_AVD_HOME="$RUNNER_TEMP/observation-avds"
export PATH="$sdk/platform-tools:$sdk/emulator:$PATH"
mkdir -p "$ANDROID_AVD_HOME" "$evidence"
sdkmanager --install emulator "$image"
echo no | avdmanager create avd -f -n observation -k "$image" --device pixel_6
"$sdk/emulator/emulator" -avd observation -port 5554 -no-window -no-audio -no-boot-anim \
    -no-snapshot -no-metrics -memory 2048 -cores 2 -gpu swiftshader_indirect \
    > "$evidence/emulator.log" 2>&1 &
emulator_pid=$!
trap 'kill "$emulator_pid" 2>/dev/null || true' EXIT
for _ in {1..120}; do
    kill -0 "$emulator_pid"
    if [[ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then break; fi
    sleep 2
done
test "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1
adb shell settings put global device_provisioned 1
adb shell settings put secure user_setup_complete 1
adb shell cmd statusbar disable-for-setup false
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
adb install "$RUNNER_TEMP/observation-probe/probe.apk"
if [[ "${OBSERVATION_SCENARIO:-}" == awake ]]; then
    python3 research/automation-observation/awake_trial.py "$evidence"
elif [[ "${OBSERVATION_SCENARIO:-}" == interaction ]]; then
    adb install "$RUNNER_TEMP/observation-lab/probe.apk"
    python3 research/automation-observation/interaction_trial.py "$evidence"
elif [[ -n "${OBSERVATION_SCENARIO:-}" ]]; then
    python3 research/automation-observation/extended_trial.py "$evidence"
else
    python3 research/automation-observation/trial.py "$evidence"
fi
