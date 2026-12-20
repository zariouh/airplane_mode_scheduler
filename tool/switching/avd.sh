#!/usr/bin/env bash
# Runs only on a disposable Android host. Session fixtures require an empty install.
set -euo pipefail
sdk="${ANDROID_HOME:?}"
tools="$sdk/cmdline-tools/19.0/bin"
adb="$sdk/platform-tools/adb"
api="${DETECTION_EMULATOR_API:-35}"
avd="scheduler$api"
image="system-images;android-$api;google_apis;x86_64"
export ANDROID_AVD_HOME="$RUNNER_TEMP/session-avds-$api"
export PATH="$sdk/platform-tools:$sdk/emulator:$PATH"
# Build and provision first. Bound the entire emulator experiment, including boot.
if [[ ${1:-} != --run-fixture ]]; then
    "$tools/sdkmanager" --sdk_root="$sdk" --install 'emulator' "$image"
    mkdir -p "$ANDROID_AVD_HOME"
    echo no | "$tools/avdmanager" create avd -f -n "$avd" -k "$image" --device 'pixel_6'
    sed -i '/^disk.dataPartition.size=/d' "$ANDROID_AVD_HOME/$avd.avd/config.ini"
    echo 'disk.dataPartition.size=2G' >> "$ANDROID_AVD_HOME/$avd.avd/config.ini"
    sudo apt-get install -y --no-install-recommends libpulse0 libgl1 libegl1 libnss3 libxkbcommon-x11-0 libxcb-cursor0 tesseract-ocr
    sudo chmod a+rw /dev/kvm
    "$sdk/emulator/emulator" -accel-check
    "$adb" start-server
    # Finish compilation before booting so the compiler and AVD do not compete for RAM.
    flutter build apk --debug --target-platform android-x64 --no-pub
    (cd android && ./gradlew --stop)
    exec timeout --kill-after=10s 465s bash "$0" --run-fixture
fi
log="$RUNNER_TEMP/emulator.log"
gpu=swiftshader_indirect
"$sdk/emulator/emulator" -help-gpu > "$RUNNER_TEMP/gpu-modes.txt" 2>&1 || true
if grep -qw software "$RUNNER_TEMP/gpu-modes.txt"; then gpu=software; fi
# Actively test for the emulator process exiting, and surface its actual startup error.
"$sdk/emulator/emulator" -avd "$avd" -port 5554 -no-window -no-audio -no-boot-anim \
    -no-snapshot -no-metrics -memory 2048 -cores 2 -gpu "$gpu" > "$log" 2>&1 &
pid=$!
cleanup() {
    result=$?
    if (( result )); then
        "$adb" devices -l
        "$adb" logcat -d -b crash -t 60 || true
        grep -Ei 'warning|error|fatal|boot completed|disk space' "$log" | tail -30 || true
        # Only the bounded diagnostic trace from the disposable fixture, never shell or key material.
        "$adb" exec-out run-as com.airplane.scheduler cat shared_prefs/native_scheduler.xml 2>/dev/null | \
            python3 -c 'import sys, xml.etree.ElementTree as E; print(E.parse(sys.stdin).findtext(".//string[@name=\"boundedDiagnosticTrace\"]", ""))' || true
        "$adb" shell am get-standby-bucket com.airplane.scheduler || true
        "$adb" shell cmd jobscheduler get-job-state com.airplane.scheduler 710 || true
        "$adb" shell cmd jobscheduler get-job-state com.airplane.scheduler 711 || true
        if [[ -f "$RUNNER_TEMP/hybrid-evidence-$api.txt" ]]; then
            tail -45 "$RUNNER_TEMP/hybrid-evidence-$api.txt"
        fi
        "$adb" shell dumpsys jobscheduler com.airplane.scheduler | awk '/\/.*#710/ {remaining=48} remaining > 0 {print; remaining--}' | tail -100 || true
        df -h "$ANDROID_AVD_HOME"
    fi
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    rm -rf -- "$ANDROID_AVD_HOME"
}
trap cleanup EXIT
wait_for_boot() {
    for _ in {1..120}; do
        kill -0 "$pid"
        if [[ "$("$adb" -s emulator-5554 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then break; fi
        sleep 2
    done
    test "$("$adb" -s emulator-5554 shell getprop sys.boot_completed | tr -d '\r')" = 1
}
python3 -u tool/switching/run.py
