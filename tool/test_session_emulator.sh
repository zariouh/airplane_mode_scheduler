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
    (cd android && ./gradlew --console=plain :app:assembleDebugAndroidTest -Ptarget-platform=android-x64)
    (cd android && ./gradlew --stop)
    exec timeout --kill-after=10s 540s bash "$0" --run-fixture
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
wait_for_boot
"$adb" shell settings put global device_provisioned 1
"$adb" shell settings put secure user_setup_complete 1
"$adb" shell cmd statusbar disable-for-setup false
"$adb" shell wm dismiss-keyguard
"$adb" shell input keyevent KEYCODE_WAKEUP
"$adb" install -r -g "${UPGRADE_APK:-build/app/outputs/apk/debug/app-debug.apk}"
"$adb" install -r -g build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk
# Exercise the existing integration suite with the normal manifest first.
runner=com.airplane.scheduler.test/androidx.test.runner.AndroidJUnitRunner
output="$RUNNER_TEMP/draft-assets"
mkdir -p "$output"
"$adb" shell appops set --uid com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
"$adb" shell appops set com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
run_tests() {
    local report=$1
    shift
    "$adb" shell am instrument -w "$@" "$runner" | tee "$RUNNER_TEMP/$report"
    grep -Eq '^OK \([1-9][0-9]* tests?\)' "$RUNNER_TEMP/$report"
}
fixture_process() {
    # A newly installed API 35 app can receive deferred BOOT_COMPLETED at first launch.
    # These two seeded tests specifically exercise cold service/maintenance entry.
    # Isolate their entry point on this disposable emulator before seeding its storage.
    run_tests fixture-setup.txt -e prepareFixture true -e class com.airplane.scheduler.PeriodicSessionIntegrationTest#prepareDisposableFixtureProcess
    "$adb" shell am force-stop com.airplane.scheduler
}
if [[ -n "${NOTICE_QA:-}" ]]; then
    prefix="Go-Airplane-notification-$VERSION_NAME-${SOURCE_COMMIT:0:7}-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT-api$api"
    "$adb" shell settings put system screen_off_timeout 600000
    "$adb" shell pm grant com.airplane.scheduler android.permission.POST_NOTIFICATIONS
    # A fresh API 36 image can still be initializing Pixel Launcher after boot_completed.
    # Wait for a stock foreground activity before driving SystemUI.
    readiness="$RUNNER_TEMP/notification-settings-ready-$api.txt"
    for attempt in {1..3}; do
        timeout 20s "$adb" shell am start -W -a android.settings.SETTINGS | tee "$readiness" || true
        if grep -Fq 'Status: ok' "$readiness"; then break; fi
    done
    grep -Fq 'Status: ok' "$readiness"
    # The test uses controlled scheduler snapshots. Isolate them from Android's
    # deferred first-launch BOOT_COMPLETED and the real notification migration.
    fixture_process
    "$adb" shell pm disable-user --user 0 com.google.android.apps.messaging >/dev/null 2>&1 || true
    fixture_files=/sdcard/Android/data/com.airplane.scheduler/files
    if [[ "$NOTICE_QA" == preview ]]; then
        compare=true
    else
        compare=false
        "$adb" shell screenrecord --size 540x1200 --bit-rate 2000000 --time-limit 160 /sdcard/themed-notification.mp4 &
        recording=$!
    fi
    result=0
    run_tests "notification-theme-$api.txt" -e notificationTheme true -e compareOnly "$compare" -e accentProbe "$compare" \
        -e class com.airplane.scheduler.NotificationThemeIntegrationTest || result=$?
    if [[ "$compare" == false ]]; then
        "$adb" shell pkill -INT -x screenrecord || true
        wait "$recording" || true
        "$adb" pull /sdcard/themed-notification.mp4 "$output/$prefix-theme.mp4" || true
    fi
    while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        file=${path##*/}
        "$adb" pull "$path" "$output/$prefix-${file#notification-theme-}"
    done < <("$adb" shell "ls $fixture_files/notification-theme-*" 2>/dev/null | tr -d '\r')
    cp "$RUNNER_TEMP/notification-theme-$api.txt" "$output/$prefix-instrumentation.txt"
    (( result == 0 )) || exit "$result"
    if [[ "$compare" == false ]]; then
        # A second instrumentation process receives no Flutter startup hint.
        result=0
        run_tests "notification-cold-$api.txt" -e coldNoticeAppearance true \
            -e class com.airplane.scheduler.NotificationThemeIntegrationTest#savedAppearanceStylesTheFirstColdNativeNotification || result=$?
        cat "$RUNNER_TEMP/notification-cold-$api.txt" >> "$output/$prefix-instrumentation.txt"
        (( result == 0 )) || exit "$result"
        "$adb" shell pm clear com.airplane.scheduler
        "$adb" shell pm grant com.airplane.scheduler android.permission.POST_NOTIFICATIONS
        "$adb" shell appops set --uid com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
        "$adb" shell appops set com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
        fixture_process
        result=0
        run_tests "notification-presentation-$api.txt" -e notificationPresentation true \
            -e class com.airplane.scheduler.NotificationPresentationIntegrationTest || result=$?
        cat "$RUNNER_TEMP/notification-presentation-$api.txt" >> "$output/$prefix-instrumentation.txt"
        (( result == 0 )) || exit "$result"
    fi
    exit 0
fi

source tool/test_content_emulator.sh
source tool/test_smart_follow_up_emulator.sh
source tool/test_on_demand_emulator.sh
if [[ "${ON_DEMAND_QA:-}" == 1 || "${ON_DEMAND_QA:-}" == observer ]]; then
    on_demand_observer_tests
    exit 0
fi
if [[ "${ON_DEMAND_QA:-}" == regression || "${ON_DEMAND_QA:-}" == content ]]; then
    if [[ "$ON_DEMAND_QA" == regression ]]; then on_demand_observer_tests; fi
    content_tests without-reboot
    smart_follow_up_tests first-checks
    exit 0
fi
temporary_tests() {
    prepare_content_fixture
    run_tests "temporary-$api.txt" -e temporaryFixture true \
        -e class com.airplane.scheduler.TemporarySchedulesIntegrationTest
    read_content_trace >> "$RUNNER_TEMP/temporary-$api.txt"
}
notification_tests() {
    prepare_content_fixture
    local prefix="Go-Airplane-notification-$VERSION_NAME-${SOURCE_COMMIT:0:7}-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT-api$api"
    local recording
    "$adb" shell screenrecord --size 540x1200 --bit-rate 2000000 --time-limit 100 \
        /sdcard/notification-presentation.mp4 &
    recording=$!
    run_tests "notification-presentation-$api.txt" -e notificationPresentation true \
        -e class com.airplane.scheduler.NotificationPresentationIntegrationTest
    "$adb" shell pkill -INT -x screenrecord || true
    wait "$recording" || true
    "$adb" pull /sdcard/notification-presentation.mp4 "$output/$prefix.mp4" || true
    local fixture_files=/sdcard/Android/data/com.airplane.scheduler/files
    local state
    for state in active smart recovery finished; do
        "$adb" pull "$fixture_files/notification-$state.png" "$output/$prefix-$state.png"
    done
    "$adb" pull "$fixture_files/notification-presentation.txt" "$output/$prefix.txt"
}
if [[ "$api" != 35 ]]; then
    content_tests
    smart_follow_up_tests
    temporary_tests
    notification_tests
    exit 0
fi
prefix="Session-observation-$VERSION_NAME-${SOURCE_COMMIT:0:7}-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
ime_prefix="Custom-duration-keyboard-$VERSION_NAME-${SOURCE_COMMIT:0:7}-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
"$adb" shell pm clear com.airplane.scheduler
"$adb" shell appops set --uid com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
"$adb" shell appops set com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
run_tests android-tests.txt
fixture_process
"$adb" shell cmd deviceidle tempwhitelist -d 120000 com.airplane.scheduler
run_tests session-tests.txt -e sessionFixture true -e class com.airplane.scheduler.SessionNotificationIntegrationTest
"$adb" pull /sdcard/Android/data/com.airplane.scheduler/files/native-session.png "$output/$prefix.png"
# Independently verify that the screenshot pixels show the action before delivery.
tesseract "$output/$prefix.png" stdout -l eng --psm 11 > "$RUNNER_TEMP/shade-ocr.txt"
tr '\n' ' ' < "$RUNNER_TEMP/shade-ocr.txt" | tr -s ' ' > "$RUNNER_TEMP/shade-labels.txt"
grep -Fiq 'Session paused' "$RUNNER_TEMP/shade-labels.txt"
grep -Fiq 'Resume now' "$RUNNER_TEMP/shade-labels.txt"
"$adb" pull /sdcard/Android/data/com.airplane.scheduler/files/session-evidence.txt "$output/$prefix.txt"
cat "$RUNNER_TEMP/android-tests.txt" "$RUNNER_TEMP/session-tests.txt" >> "$output/$prefix.txt"
# Run the cold-periodic fixture in a separate process with clean application storage.
"$adb" shell pm clear com.airplane.scheduler
"$adb" shell pm grant com.airplane.scheduler android.permission.POST_NOTIFICATIONS
"$adb" shell appops set --uid com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
"$adb" shell appops set com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
fixture_process
run_tests periodic-tests.txt -e periodicFixture true -e class com.airplane.scheduler.PeriodicSessionIntegrationTest#delayedMaintenanceDismissalAndExpiredWork
"$adb" shell pm revoke com.airplane.scheduler android.permission.POST_NOTIFICATIONS
run_tests denied-tests.txt -e deniedFixture true -e class com.airplane.scheduler.PeriodicSessionIntegrationTest#notificationDenialLeavesInAppPauseAvailable
cat "$RUNNER_TEMP/periodic-tests.txt" "$RUNNER_TEMP/denied-tests.txt" >> "$output/$prefix.txt"
# A fresh stock emulator exercises the real swipe keyguard and failed-root path.
"$adb" shell pm clear com.airplane.scheduler
fixture_process
run_tests smart-tests.txt -e smartFixture true -e class com.airplane.scheduler.AutomaticResumeIntegrationTest
"$adb" pull /sdcard/Android/data/com.airplane.scheduler/files/smart-evidence.txt "$RUNNER_TEMP/smart-evidence.txt"
cat "$RUNNER_TEMP/smart-tests.txt" "$RUNNER_TEMP/smart-evidence.txt" >> "$output/$prefix.txt"
content_tests
cat "$RUNNER_TEMP/content-evidence-$api.txt" >> "$output/$prefix.txt"
smart_follow_up_tests
cat "$RUNNER_TEMP/hybrid-evidence-$api.txt" >> "$output/$prefix.txt"
temporary_tests
cat "$RUNNER_TEMP/temporary-$api.txt" >> "$output/$prefix.txt"
notification_tests
# Record the keyboard regression after the scheduler scenarios. Give the dialog
# fixture fresh preferences and the stock keyboard on the warmed-up emulator.
"$adb" shell pm clear com.airplane.scheduler
"$adb" shell settings put secure show_ime_with_hard_keyboard 1
"$adb" shell screenrecord --size 540x1200 --bit-rate 2000000 --time-limit 100 \
    /sdcard/custom-duration-transition.mp4 &
recording=$!
run_tests custom-duration-keyboard.txt -e customKeyboardFixture true \
    -e class com.airplane.scheduler.CustomDurationKeyboardIntegrationTest
"$adb" shell pkill -INT -x screenrecord || true
# Stopping the recorder can return SIGINT after it finishes writing the MP4.
wait "$recording" || true
if ! "$adb" pull /sdcard/custom-duration-transition.mp4 "$output/$ime_prefix.mp4"; then
    printf 'The emulator recorder did not produce an MP4. The keyboard test and screenshot still ran.\n'
fi
"$adb" pull /sdcard/Android/data/com.airplane.scheduler/files/custom-duration-ime.png "$output/$ime_prefix.png"
"$adb" pull /sdcard/Android/data/com.airplane.scheduler/files/custom-duration-ime.txt "$RUNNER_TEMP/custom-duration-ime.txt"
cat "$RUNNER_TEMP/custom-duration-ime.txt"
cat "$RUNNER_TEMP/custom-duration-keyboard.txt" "$RUNNER_TEMP/custom-duration-ime.txt" >> "$output/$prefix.txt"
printf 'SESSION_EVIDENCE=%s\n' "$prefix" >> "$GITHUB_ENV"
printf 'IME_EVIDENCE=%s\n' "$ime_prefix" >> "$GITHUB_ENV"
