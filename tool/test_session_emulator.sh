#!/usr/bin/env bash
# Runs only on a disposable Android host. Session fixtures require an empty install.
set -euo pipefail
sdk="${ANDROID_HOME:?}"
tools="$sdk/cmdline-tools/19.0/bin"
adb="$sdk/platform-tools/adb"
image='system-images;android-35;google_apis;x86_64'
"$tools/sdkmanager" --sdk_root="$sdk" --install 'emulator' "$image"
export ANDROID_AVD_HOME="$RUNNER_TEMP/session-avds"
export PATH="$sdk/platform-tools:$sdk/emulator:$PATH"
mkdir -p "$ANDROID_AVD_HOME"
echo no | "$tools/avdmanager" create avd -f -n scheduler35 -k "$image" --device 'pixel_6'
sed -i '/^disk.dataPartition.size=/d' "$ANDROID_AVD_HOME/scheduler35.avd/config.ini"
echo 'disk.dataPartition.size=2G' >> "$ANDROID_AVD_HOME/scheduler35.avd/config.ini"
sudo apt-get install -y --no-install-recommends libpulse0 libgl1 libegl1 libnss3 libxkbcommon-x11-0 libxcb-cursor0
sudo chmod a+rw /dev/kvm
"$sdk/emulator/emulator" -accel-check
"$adb" start-server
# Finish compilation before booting so the compiler and AVD do not compete for RAM.
flutter build apk --debug --target-platform android-x64 --no-pub
(cd android && ./gradlew --console=plain :app:assembleDebugAndroidTest -Ptarget-platform=android-x64)
(cd android && ./gradlew --stop)
log="$RUNNER_TEMP/emulator.log"
gpu=swiftshader_indirect
"$sdk/emulator/emulator" -help-gpu > "$RUNNER_TEMP/gpu-modes.txt" 2>&1 || true
if grep -qw software "$RUNNER_TEMP/gpu-modes.txt"; then gpu=software; fi
# Actively test for the emulator process exiting, and surface its actual startup error.
"$sdk/emulator/emulator" -avd scheduler35 -port 5554 -no-window -no-audio -no-boot-anim \
    -no-snapshot -no-metrics -memory 2048 -cores 2 -gpu "$gpu" > "$log" 2>&1 &
pid=$!
cleanup() {
    result=$?
    if (( result )); then
        "$adb" devices -l
        tail -100 "$log"
        df -h "$ANDROID_AVD_HOME"
    fi
    kill "$pid" 2>/dev/null || true
}
trap cleanup EXIT
for _ in {1..120}; do
    kill -0 "$pid"
    if [[ "$("$adb" -s emulator-5554 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then break; fi
    sleep 2
done
test "$("$adb" -s emulator-5554 shell getprop sys.boot_completed | tr -d '\r')" = 1
"$adb" shell wm dismiss-keyguard
"$adb" shell input keyevent KEYCODE_WAKEUP
"$adb" install -r -g build/app/outputs/apk/debug/app-debug.apk
"$adb" install -r -g build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk
"$adb" shell appops set com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
# Give this fixture the background-start opportunity normally supplied by the user alarm.
"$adb" shell cmd deviceidle tempwhitelist -d 120000 com.airplane.scheduler
output="$RUNNER_TEMP/draft-assets"
mkdir -p "$output"
"$adb" shell am instrument -w -e sessionFixture true com.airplane.scheduler.test/androidx.test.runner.AndroidJUnitRunner | tee "$RUNNER_TEMP/session-tests.txt"
grep -Eq '^OK \([1-9][0-9]* tests?\)' "$RUNNER_TEMP/session-tests.txt"
prefix="Session-observation-$VERSION_NAME-${SOURCE_COMMIT:0:7}-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
"$adb" pull /sdcard/Android/data/com.airplane.scheduler/files/native-session.png "$output/$prefix.png"
"$adb" pull /sdcard/Android/data/com.airplane.scheduler/files/session-evidence.txt "$output/$prefix.txt"
cat "$RUNNER_TEMP/session-tests.txt" >> "$output/$prefix.txt"
# Run the cold-periodic fixture in a separate process with clean application storage.
"$adb" shell pm clear com.airplane.scheduler
"$adb" shell pm grant com.airplane.scheduler android.permission.POST_NOTIFICATIONS
"$adb" shell appops set com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
"$adb" shell am instrument -w -e periodicFixture true -e class com.airplane.scheduler.PeriodicSessionIntegrationTest com.airplane.scheduler.test/androidx.test.runner.AndroidJUnitRunner | tee "$RUNNER_TEMP/periodic-tests.txt"
grep -Eq '^OK \(1 test\)' "$RUNNER_TEMP/periodic-tests.txt" || grep -Fq 'OK (1 tests)' "$RUNNER_TEMP/periodic-tests.txt"
cat "$RUNNER_TEMP/periodic-tests.txt" >> "$output/$prefix.txt"
printf 'SESSION_EVIDENCE=%s\n' "$prefix" >> "$GITHUB_ENV"
