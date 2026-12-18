#!/usr/bin/env bash
# Sourced by the disposable Android integration runner.
on_demand_observer_tests() {
    local package=com.airplane.scheduler
    local fixture=com.airplane.scheduler.ContentObservationIntegrationTest#seedOnDemandObserver
    local output="$RUNNER_TEMP/on-demand-api$api.txt"
    local trace="$RUNNER_TEMP/on-demand-current.txt"
    local enabled observer_pid main_pid until
    observer_running() {
        "$adb" shell dumpsys activity services "$package" | awk '
            /^[[:space:]]*\* ServiceRecord\{/ {observer = /SmartResumeObserver/}
            observer && /isForeground=true/ {active = 1}
            END {exit !active}
        '
    }
    "$adb" shell svc power stayon true
    "$adb" shell locksettings set-disabled false
    for enabled in denied admitted expiry cancel accelerated; do
        prepare_content_fixture
        "$adb" shell cmd deviceidle whitelist "-$package"
        if [[ "$enabled" != denied ]]; then
            "$adb" shell cmd deviceidle whitelist "+$package"
        fi
        "$adb" shell input keyevent KEYCODE_WAKEUP
        "$adb" shell wm dismiss-keyguard
        "$adb" shell input swipe 500 1750 500 350 280
        "$adb" shell input keyevent KEYCODE_HOME
        if [[ "$enabled" == accelerated || "$enabled" == expiry || "$enabled" == cancel ]]; then
            local expiry=false cancel=false
            if [[ "$enabled" == expiry ]]; then expiry=true; fi
            if [[ "$enabled" == cancel ]]; then cancel=true; fi
            run_tests "on-demand-seed-$api-$enabled.txt" -e onDemandFixture true -e acceleratedObserver true \
                -e observerExpiry "$expiry" -e observerCancel "$cancel" -e class "$fixture"
            for _ in {1..60}; do
                read_content_trace > "$trace"
                if grep -Fq 'listener registered' "$trace"; then break; fi
                sleep 0.25
            done
            grep -F 'Smart Resume observer pid=' "$trace" | grep -F 'listener registered'
            observer_running
        else
            run_tests "on-demand-seed-$api-$enabled.txt" -e onDemandFixture true -e class "$fixture"
            if observer_running; then return 1; fi
        fi
        main_pid=$("$adb" shell pidof "$package" | tr -d '\r' || true)
        if [[ -n "$main_pid" ]]; then "$adb" shell run-as "$package" kill -9 "$main_pid"; fi
        for _ in {1..20}; do
            if ! "$adb" shell pidof "$package" >/dev/null; then break; fi
            sleep 0.15
        done
        if "$adb" shell pidof "$package"; then return 1; fi
        if [[ "$enabled" == denied ]]; then sleep 12; fi
        if [[ "$enabled" == cancel ]]; then
            for _ in {1..60}; do
                read_content_trace > "$trace"
                if grep -Fq 'observer rejected stale or ineligible lock' "$trace"; then break; fi
                sleep 0.25
            done
            if observer_running; then return 1; fi
            grep -F 'observer rejected stale or ineligible lock' "$trace"
            read_native_preferences | python3 -c '
import json, sys, xml.etree.ElementTree as ET
prefs = {element.attrib["name"]: element.get("value", element.text) for element in ET.parse(sys.stdin).getroot()}
window = json.loads(prefs["observationWindow"])
assert window["stayPaused"] and not window.get("autoAttempted", False)
assert "resumeRequest" not in window and not prefs.get("resumeAlarmToken")
assert prefs["alarm.restore.at"] == str(window["end"])
print("Stay paused revoked the observer and preserved the originally protected OFF.")
'
        elif [[ "$enabled" == expiry ]]; then
            for _ in {1..45}; do
                read_content_trace > "$trace"
                if grep -Fq 'observer fallback to Android-managed: lease expired' "$trace"; then break; fi
                sleep 0.25
            done
            if observer_running; then return 1; fi
            grep -F 'observer fallback to Android-managed: lease expired' "$trace"
            read_native_preferences | python3 -c '
import json, sys, xml.etree.ElementTree as ET
prefs = {element.attrib["name"]: element.get("value", element.text) for element in ET.parse(sys.stdin).getroot()}
window = json.loads(prefs["observationWindow"])
assert window["resumeRequest"]["observerState"] == "lease expired"
assert prefs.get("resumeAlarmToken")
assert not window.get("autoAttempted", False)
print("The service expired and the original minimum alarm remained registered.")
'
        elif [[ "$enabled" != accelerated ]]; then
            "$adb" shell cmd connectivity airplane-mode disable
            verify_content_delivery "on-demand-content-$api-$enabled.txt"
            if [[ "$enabled" == denied ]]; then
                for _ in {1..30}; do
                    read_content_trace > "$trace"
                    if grep -Fq 'observer fallback to Android-managed: start denied' "$trace"; then break; fi
                    sleep 0.25
                done
                grep -F 'observer fallback to Android-managed: start denied' "$trace"
                if "$adb" shell pidof "$package:smart_resume"; then
                    echo 'A denied start created a separate observer process' >&2
                    return 1
                fi
            else
                for _ in {1..40}; do
                    read_content_trace > "$trace"
                    if grep -Fq 'listener registered' "$trace"; then break; fi
                    sleep 0.25
                done
                grep -F 'Smart Resume observer pid=' "$trace" | grep -F 'listener registered'
                "$adb" shell pidof "$package:smart_resume"
                read_native_preferences | python3 -c '
import json, sys, xml.etree.ElementTree as ET
w = json.loads(ET.parse(sys.stdin).findtext(".//string[@name=\"observationWindow\"]"))
r = w["resumeRequest"]
reserve = max(300000, min(3600000, (w["end"] - w["sessionStart"] + 4) // 5))
expected = w["end"] - reserve - w["detected"]
actual = r["observerUntil"] - r["detected"]
assert abs(expected - actual) < 5000 and actual > 90 * 60000, (expected, actual)
print("Verified adaptive elapsed grant (ms)", actual)
' | tee -a "$output"
                "$adb" shell input keyevent KEYCODE_SLEEP
                sleep 2
                read_content_trace > "$trace"
                if grep -E 'observer lock accepted|Smart Resume screen-state listener registered=true' "$trace"; then return 1; fi
            fi
        else
            observer_pid=$("$adb" shell pidof "$package:smart_resume")
            test -n "$observer_pid"
            # Earliest is already fixed in storage. Wait for that time, with the
            # actual alarm intentionally due later in this accelerated fixture.
            until=$(read_native_preferences | python3 -c '
import json, sys, xml.etree.ElementTree as ET
print(json.loads(ET.parse(sys.stdin).findtext(".//string[@name=\"observationWindow\"]"))["resumeRequest"]["earliest"])
')
            for _ in {1..60}; do
                if "$adb" shell cat /proc/uptime | awk -v due="$until" '{exit !($1*1000>=due)}'; then break; fi
                sleep 0.4
            done
            if "$adb" shell pidof "$package"; then return 1; fi
            "$adb" shell dumpsys power | grep 'mWakefulness=Awake'
            test "$observer_pid" = "$("$adb" shell pidof "$package:smart_resume")"
            "$adb" shell input keyevent KEYCODE_SLEEP
            for _ in {1..65}; do
                read_content_trace > "$trace"
                if grep -Fq 'reservation released before dispatch' "$trace" &&
                    ! observer_running; then break; fi
                sleep 0.2
            done
            grep -F 'observer lock accepted' "$trace"
            grep -F 'decision=handed to scheduler' "$trace" | grep -Eq 'count=0 source=(opportunity|settling)'
            test "$(grep -c 'Auto-resume command' "$trace")" = 1
            if grep -F 'Smart Resume screen-state listener registered=true' "$trace" || observer_running; then return 1; fi
            read_native_preferences | python3 -c '
import json, sys, xml.etree.ElementTree as ET
prefs = ET.parse(sys.stdin)
window = json.loads(prefs.findtext(".//string[@name=\"observationWindow\"]"))
assert window["automaticAttempts"] == 1, window
trace = prefs.findtext(".//string[@name=\"boundedDiagnosticTrace\"]")
assert "attempts=2/3" in trace and "reservation released before dispatch" in trace
assert prefs.find(".//long[@name=\"alarm.restore.at\"]").get("value") == str(window["end"])
assert prefs.find(".//string[@name=\"resumeAlarmToken\"]") is None
print("One legacy attempt retained and unwritten second reservation released; original OFF is independently registered.")
'
        fi
        if [[ "$enabled" == admitted || "$enabled" == expiry ]]; then
            # Require a cold scheduler on the return edge. Leave the observer
            # alone, and never force-stop or open the app to obtain the sample.
            "$adb" shell input keyevent KEYCODE_WAKEUP
            main_pid=$("$adb" shell pidof "$package" | tr -d '\r' || true)
            if [[ -n "$main_pid" ]]; then "$adb" shell run-as "$package" kill -9 "$main_pid"; fi
            for _ in {1..20}; do
                if ! "$adb" shell pidof "$package" >/dev/null; then break; fi
                sleep 0.15
            done
            if "$adb" shell pidof "$package"; then return 1; fi
            "$adb" shell cmd connectivity airplane-mode enable
            for _ in {1..60}; do
                read_content_trace > "$trace"
                if grep -Fq 'External resume confirmed' "$trace" && ! observer_running; then break; fi
                sleep 0.5
            done
            if observer_running; then return 1; fi
            read_native_preferences | python3 -c '
import json, sys, xml.etree.ElementTree as ET
p = {e.attrib["name"]: e.get("value", e.text) for e in ET.parse(sys.stdin).getroot()}
w = json.loads(p["observationWindow"])
assert p["boundedDiagnosticTrace"].count("External resume confirmed") == 1
assert p["owned"] == "true" and p["manualUntil"] == "0"
assert not p.get("resumeAlarmToken") and "pause" not in w and "resumeRequest" not in w
assert w["automaticAttempts"] == 0 and w["contentArmed"] and p["alarm.restore.at"] == str(w["end"])
print("Cold external ON confirmed; observer stopped, no charge, original OFF retained")
' | tee -a "$output"
        fi
        printf '\n--- %s ---\n' "$enabled" >> "$output"
        read_content_trace >> "$output"
        if [[ "$enabled" != denied ]]; then
            "$adb" exec-out run-as "$package" cat no_backup/observer-events >> "$output"
        fi
        "$adb" shell input keyevent KEYCODE_WAKEUP
        "$adb" shell wm dismiss-keyguard
    done
    "$adb" shell cmd deviceidle whitelist "-$package"
}
