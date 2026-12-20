#!/usr/bin/env bash
set -euo pipefail
# Run only with an isolated AVD home on a fresh, ephemeral runner.
test "$GITHUB_ACTIONS" = true
export ANDROID_AVD_HOME="$RUNNER_TEMP/probe-avd"
mkdir -p "$ANDROID_AVD_HOME"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
if [[ ${1:-} != run ]]; then
    test -z "$(adb devices | tail -n +2)"
    sudo chmod a+rw /dev/kvm
    image="system-images;android-$API;google_apis;x86_64"
    sdkmanager --install "platforms;android-36" "build-tools;35.0.0" emulator "$image"
    echo no | avdmanager create avd -n trial -k "$image" --device pixel_6
    bash build.sh
    exec timeout -k 5s 155s bash "$0" run
fi
emulator -avd trial -port 5554 -no-window -no-audio -no-boot-anim -no-snapshot -no-metrics -memory 2560 -cores 2 -gpu swiftshader_indirect >"$RUNNER_TEMP/emu.log" 2>&1 &
pid=$!
trap 'kill "$pid" || true; wait "$pid" || true' EXIT
python3 -u trial_voice.py 2>&1 | tee "$RUNNER_TEMP/voice-$API.txt"
