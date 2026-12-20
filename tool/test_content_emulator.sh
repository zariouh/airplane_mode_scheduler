#!/usr/bin/env bash
# Sourced by test_session_emulator.sh after the disposable emulator is ready.

prepare_content_fixture() {
    "$adb" shell pm clear com.airplane.scheduler
    "$adb" shell pm grant com.airplane.scheduler android.permission.POST_NOTIFICATIONS
    "$adb" shell appops set --uid com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
    "$adb" shell appops set com.airplane.scheduler SCHEDULE_EXACT_ALARM allow
    # Reproduce an app that has actually been opened and then backgrounded.
    # Force-stopping before seeding would test a stopped package, and simply
    # starting instrumentation does not count as a user opening the app.
    run_tests fixture-setup.txt -e prepareFixture true -e prepareReboot "${1:-false}" -e class com.airplane.scheduler.PeriodicSessionIntegrationTest#prepareDisposableFixtureProcess
    "$adb" shell am start -W --activity-clear-task \
        -a android.intent.action.MAIN -c android.intent.category.LAUNCHER \
        -n com.airplane.scheduler/.MainActivity
    "$adb" shell input keyevent KEYCODE_HOME
}

read_native_preferences() {
    local xml
    # A running scheduler may be between renaming SharedPreferences to its
    # backup and writing the new XML. Never treat an incomplete read as state.
    for _ in {1..12}; do
        if xml=$("$adb" exec-out run-as com.airplane.scheduler cat shared_prefs/native_scheduler.xml 2>/dev/null) &&
           printf '%s' "$xml" | python3 -c '
import sys
import xml.etree.ElementTree as ET
data = sys.stdin.read()
try:
    ET.fromstring(data)
except ET.ParseError:
    raise SystemExit(1)
sys.stdout.write(data)
'; then
            return
        fi
        sleep 0.15
    done
    echo 'Could not read a complete native_scheduler.xml snapshot' >&2
    return 1
}

read_content_trace() {
    read_native_preferences | python3 -c '
import sys
import xml.etree.ElementTree as ET
print(ET.parse(sys.stdin).findtext(".//string[@name=\"boundedDiagnosticTrace\"]", ""))
'
}

verify_content_delivery() {
    local trace_file="$RUNNER_TEMP/$1"
    for _ in {1..60}; do
        if read_content_trace > "$trace_file" && grep -Fq 'classification=ANDROID_OFF resumeCreated=true' "$trace_file"; then break; fi
        sleep 0.5
    done
    grep -Fq 'classification=ANDROID_OFF resumeCreated=true' "$trace_file"
    grep -Eq 'owned=true protectedOff=[0-9]' "$trace_file"
    ! grep -Fq 'Observer service entry' "$trace_file"
}

content_tests() {
    local observer=com.airplane.scheduler.ContentObservationIntegrationTest
    if [[ "${AUTOMATION_LAB:-}" == 1 ]]; then
        source tool/test_automation_lifecycle.sh
        automation_lifecycle
    fi
    "$adb" shell settings put system screen_off_timeout 600000
    prepare_content_fixture
    for reopen in false true; do
        if [[ "$reopen" == true && -n "${UPGRADE_APK:-}" ]]; then
            "$adb" install -r -g build/app/outputs/apk/debug/app-debug.apk
        fi
        run_tests "content-preferences-$api-$reopen.txt" -e preferenceFixture true -e reopen "$reopen" \
            -e class "$observer#resumePreferencesRoundTrip"
    done
    prepare_content_fixture
    run_tests "content-lifecycle-$api.txt" -e lifecycleFixture true \
        -e class com.airplane.scheduler.NotificationPresentationIntegrationTest#notificationLifetimesSurviveRefreshDismissalAndRecreation
    prepare_content_fixture
    run_tests "content-$api.txt" -e managedFixture true \
        -e class "$observer#realContentChangeRearmsAndCanPauseWithoutOwningTheOffDeadline"
    prepare_content_fixture
    run_tests "content-missing-$api.txt" -e managedFixture true -e class "$observer#seedConfirmedLossForColdRepair"
    # Confirmed loss at the end of the first test armed a real one-shot repair.
    # No app calls between process exit and delivery. ADB reads only persisted data.
    local evidence="$RUNNER_TEMP/content-recovery-$api.txt"
    "$adb" shell am kill com.airplane.scheduler
    "$adb" shell dumpsys alarm | grep -F 'com.airplane.scheduler.DETECTION_REPAIR' > "$evidence" || true
    "$adb" shell cmd connectivity airplane-mode disable
    for _ in {1..75}; do
        if read_content_trace | grep -Fq 'Detection recovery result'; then break; fi
        sleep 2
    done
    read_content_trace >> "$evidence"
    read_native_preferences > "$RUNNER_TEMP/repair-state.xml"
    python3 - "$RUNNER_TEMP/repair-state.xml" <<'RECOVERY' | tee -a "$evidence"
import json, sys, xml.etree.ElementTree as ET
p = {x.get("name"): x.get("value", x.text) for x in ET.parse(sys.argv[1]).getroot()}
w = json.loads(p["observationWindow"])
assert int(p["alarm.restore.at"]) == w["end"] and w["repairUsed"] == 1
assert w["automaticAttempts"] == 0
if "repairDue" in w:
    print("Recovery still pending at observation limit")
else:
    trace = p["boundedDiagnosticTrace"]
    assert trace.count("Detection recovery delivered") == 1
    assert trace.count("Interruption detected") == 1  # only the missed OFF
    req = w["resumeRequest"]
    assert req["earliest"] - req["detected"] == 900000
    assert req["pause"] == w["pause"]
    print("Recovered OFF, no automatic command, wait starts at detection, protected end", w["end"])
RECOVERY
    prepare_content_fixture
    run_tests "content-rejection-$api.txt" -e managedFixture true \
        -e class "$observer#registrationAndRearmRejectionAreBounded"

    prepare_content_fixture
    run_tests "content-compatibility-$api.txt" -e managedFixture true \
        -e class "$observer#savedObserverUpgradeAndCapabilityLossKeepRestorationSeparate"

    # The app must have no process before this genuine ConnectivityService change.
    prepare_content_fixture
    run_tests "content-cold-$api.txt" -e managedLifecycleFixture true -e class "$observer#seedForColdDeliveryOrReboot"
    for _ in {1..8}; do
        if ! "$adb" shell pidof com.airplane.scheduler >/dev/null; then break; fi
        "$adb" shell am kill com.airplane.scheduler
        sleep 1
    done
    ! "$adb" shell pidof com.airplane.scheduler >/dev/null
    "$adb" shell cmd connectivity airplane-mode disable
    verify_content_delivery "content-process-death-$api.txt"

    if [[ "${1:-}" == without-reboot ]]; then
        cat "$RUNNER_TEMP/content-lifecycle-$api.txt" "$RUNNER_TEMP"/content-preferences-"$api"-*.txt "$RUNNER_TEMP/content-compatibility-$api.txt" "$RUNNER_TEMP/content-$api.txt" "$RUNNER_TEMP/content-rejection-$api.txt" \
            "$RUNNER_TEMP/content-cold-$api.txt" "$RUNNER_TEMP/content-process-death-$api.txt" \
            > "$RUNNER_TEMP/content-evidence-$api.txt"
        return
    fi

    # A non-persisted content job must be rebuilt by the real boot reconciliation.
    prepare_content_fixture true
    run_tests "content-reboot-$api.txt" -e managedLifecycleFixture true -e rebootFixture true \
        -e class "$observer#seedForColdDeliveryOrReboot"
    # Preserve the fixture's recent-use state and granted alarm access across
    # the abrupt ADB reboot, as on an established installation.
    "$adb" shell am set-standby-bucket com.airplane.scheduler active
    "$adb" shell dumpsys usagestats flush
    "$adb" shell cmd appops write-settings
    local before_boot after_boot
    before_boot=$("$adb" shell settings get global boot_count | tr -d '\r')
    [[ "$before_boot" =~ ^[0-9]+$ ]]
    # Check the manifest before and after a real reboot. Flush the disposable
    # device's filesystem so the test does not model a sudden power loss.
    verify_boot_receiver() {
        "$adb" shell dumpsys package com.airplane.scheduler | grep -E 'User 0:|BootReceiver|enabledComponents|disabledComponents' | tee -a "$RUNNER_TEMP/content-boot-$api.txt"
        "$adb" shell cmd package query-receivers --components --user 0 -a android.intent.action.BOOT_COMPLETED -p com.airplane.scheduler | tee -a "$RUNNER_TEMP/content-boot-$api.txt"
    }
    verify_boot_receiver
    "$adb" shell sync
    "$adb" reboot
    timeout 90s "$adb" wait-for-device
    for _ in {1..90}; do
        after_boot=$("$adb" shell settings get global boot_count 2>/dev/null | tr -d '\r') || after_boot=""
        if [[ "$after_boot" =~ ^[0-9]+$ && "$after_boot" != "$before_boot" ]]; then break; fi
        sleep 1
    done
    [[ "$after_boot" =~ ^[0-9]+$ && "$after_boot" != "$before_boot" ]]
    wait_for_boot
    "$adb" shell input keyevent KEYCODE_WAKEUP
    "$adb" shell wm dismiss-keyguard
    verify_boot_receiver
    for _ in {1..90}; do
        if read_content_trace | grep -Fq 'Android lifecycle alarm repair source=android.intent.action.BOOT_COMPLETED' &&
           "$adb" shell cmd jobscheduler get-job-state com.airplane.scheduler 710 | grep -Fq waiting; then break; fi
        sleep 1
    done
    read_content_trace | grep -Fq 'Android lifecycle alarm repair source=android.intent.action.BOOT_COMPLETED'
    "$adb" shell cmd jobscheduler get-job-state com.airplane.scheduler 710 | grep -Fq waiting
    "$adb" shell cmd connectivity airplane-mode disable
    verify_content_delivery "content-after-reboot-$api.txt"
    cat "$RUNNER_TEMP/content-lifecycle-$api.txt" "$RUNNER_TEMP"/content-preferences-"$api"-*.txt "$RUNNER_TEMP/content-compatibility-$api.txt" "$RUNNER_TEMP/content-$api.txt" "$RUNNER_TEMP/content-rejection-$api.txt" \
        "$RUNNER_TEMP/content-cold-$api.txt" "$RUNNER_TEMP/content-process-death-$api.txt" \
        "$RUNNER_TEMP/content-reboot-$api.txt" "$RUNNER_TEMP/content-after-reboot-$api.txt" \
        > "$RUNNER_TEMP/content-evidence-$api.txt"
}
