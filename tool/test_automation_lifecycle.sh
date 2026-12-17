#!/usr/bin/env bash
# Disposable AVD only. Sourced after the session runner defines its helpers.
automation_lifecycle() {
    local pkg=com.airplane.scheduler case pid task
    local evidence="$RUNNER_TEMP/automation-api$api"
    local seed="$pkg.ContentObservationIntegrationTest#seedOnDemandObserver"
    mkdir -p "$evidence"
    "$adb" shell svc power stayon true
    "$adb" shell locksettings set-disabled false
    for case in upgrade loss stop force restricted; do
        "$adb" shell input keyevent KEYCODE_WAKEUP
        "$adb" shell wm dismiss-keyguard
        "$adb" shell cmd deviceidle whitelist "+$pkg"
        if [[ "$case" == upgrade ]]; then
            "$adb" uninstall "$pkg"
            "$adb" install -g "$RUNNER_TEMP/previous.apk"
            "$adb" install -r -g "$RUNNER_TEMP/previous-test.apk"
        fi
        prepare_content_fixture
        if [[ "$case" == upgrade ]]; then
            run_tests seed.txt -e onDemandFixture true -e class "$seed"
            "$adb" shell cmd connectivity airplane-mode disable
            verify_content_delivery pause.txt
            read_native_preferences > "$evidence/before.xml"
            "$adb" install -r build/app/outputs/apk/debug/app-debug.apk
            "$adb" install -r -g build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk
            "$adb" shell am start -W -n "$pkg/.MainActivity"
            "$adb" shell input keyevent KEYCODE_HOME
            sleep 3
            read_native_preferences > "$evidence/after.xml"
            python3 - "$evidence" <<'PY'
import json, sys, xml.etree.ElementTree as ET
def preserved(name):
    tree = ET.parse(sys.argv[1] + "/" + name + ".xml")
    p = {v.get('name'): v.get('value',v.text) for v in tree.getroot()}
    w = json.loads(p["observationWindow"])
    req = w["resumeRequest"]
    if name == "before":
        assert p["interruptionDetection"] == "android_managed"
    else:
        assert "interruptionDetection" not in p and "monitorAlarmId" not in p
        assert not set(w).intersection({"next", "periodic", "cutoff", "sampled", "contentFailure"})
    return (w["id"],w["pause"],w["automaticAttempts"],w["stayPaused"],req["earliest"],req["detected"],
            p["interruptionPolicy"],p["smartResumeFollowUp"],
            p["interruptionDelay"],p["owned"],p["alarm.restore.at"])
assert preserved("before") == preserved("after")
print("1.14.1 debug in-place upgrade retained request, preferences, counters and protected OFF")
PY
            continue
        fi
        run_tests seed.txt -e onDemandFixture true -e acceleratedObserver true -e class "$seed"
        if [[ "$case" == restricted ]]; then
            "$adb" shell pm revoke "$pkg" android.permission.POST_NOTIFICATIONS
            "$adb" shell dumpsys battery unplug
            "$adb" shell cmd power set-mode 1
        fi
        for _ in {1..50}; do
            if read_content_trace | grep -q 'listener registered'; then break; fi
            sleep 0.4
        done
        read_content_trace > "$evidence/$case-start.txt"
        pid=$("$adb" shell pidof "$pkg:smart_resume" | tr -d '\r' || true)
        case "$case" in
            loss)
                test -n "$pid"
                "$adb" shell run-as "$pkg" kill -9 "$pid"
                sleep 1
                "$adb" shell am start -W -n "$pkg/.MainActivity"
                sleep 3
                read_native_preferences > "$evidence/loss.xml"
                python3 - "$evidence/loss.xml" <<'PY'
import sys, json, xml.etree.ElementTree as ET
p = {v.get("name"):v.get("value",v.text) for v in ET.parse(sys.argv[1]).getroot()}
w = json.loads(p["observationWindow"])
r = w["resumeRequest"]
assert r["observerState"] not in ("active","requested")
assert p["alarm.restore.at"] == str(w["end"]) and p["resumeAlarmToken"].endswith(str(r["next"]))
print("Observer lost, fallback recorded, both alarms retained", r["observerState"])
PY
                ;;
            stop|force)
                test -n "$pid"
                if [[ "$case" == stop ]]; then
                    "$adb" shell cmd activity stop-app "$pkg"
                else
                    "$adb" shell am force-stop "$pkg"
                fi
                sleep 1
                "$adb" shell input keyevent KEYCODE_SLEEP
                sleep 3
                "$adb" shell dumpsys alarm | grep -F "$pkg" > "$evidence/$case-alarms.txt" || true
                "$adb" shell dumpsys activity services "$pkg" > "$evidence/$case-services.txt"
                ! grep -q 'isForeground=true' "$evidence/$case-services.txt" || return 1
                ;;
            restricted)
                "$adb" shell dumpsys power | grep -Ei 'lowpower|batterysaver' > "$evidence/power.txt" || true
                "$adb" shell dumpsys package "$pkg" | grep POST_NOTIFICATIONS > "$evidence/notifications.txt" || true
                "$adb" shell input keyevent KEYCODE_SLEEP
                "$adb" shell dumpsys deviceidle force-idle deep > "$evidence/idle.txt"
                sleep 3
                "$adb" shell dumpsys activity services "$pkg" > "$evidence/$case-services.txt"
                "$adb" shell dumpsys deviceidle unforce
                "$adb" shell cmd power set-mode 0
                "$adb" shell dumpsys battery reset
                ;;
        esac
        read_content_trace > "$evidence/$case-end.txt"
        "$adb" exec-out run-as "$pkg" cat no_backup/observer-events > "$evidence/$case-edges.txt" || true
    done
    "$adb" shell cmd deviceidle whitelist "-$pkg"
    "$adb" shell input keyevent KEYCODE_WAKEUP
    "$adb" shell wm dismiss-keyguard
}
