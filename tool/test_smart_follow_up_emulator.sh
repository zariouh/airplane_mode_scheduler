#!/usr/bin/env bash
# Sourced by test_session_emulator.sh after the disposable emulator is ready.

smart_follow_up_tests() {
    local fixture report idle
    local class=com.airplane.scheduler.SmartFollowUpIntegrationTest
    report="$RUNNER_TEMP/hybrid-evidence-$api.txt"
    printf '\nAndroid API %s Smart Resume follow-up fixtures\n' "$api" > "$report"
    for fixture in standard missing convert unsuitable opportunity cold; do
        prepare_content_fixture
        run_tests "follow-up-$api-$fixture.txt" -e smartFollowUpFixture "$fixture" -e class "$class"
        printf '\n----- %s -----\n' "$fixture" >> "$report"
        cat "$RUNNER_TEMP/follow-up-$api-$fixture.txt" >> "$report"
        read_content_trace >> "$report"
    done

    # Keep Android's actual lock checks while using controlled idle conditions.
    local task
    task=$("$adb" shell dumpsys activity recents | sed -nE '/Recent #.*com\.airplane\.scheduler/s/.*Task\{[^}]* #([0-9]+).*/\1/p' | head -1)
    if [[ -n "$task" ]]; then
        "$adb" shell am stack remove "$task"
        printf '\nRemoved application task %s from Recents\n' "$task" >> "$report"
    fi
    if "$adb" shell dumpsys activity recents | grep -E 'Recent #.*com\.airplane\.scheduler' >> "$report"; then
        echo 'The application task is still present in Recents' >&2
        return 1
    fi
    for _ in {1..8}; do
        if ! "$adb" shell pidof com.airplane.scheduler >/dev/null; then break; fi
        "$adb" shell am kill com.airplane.scheduler
        sleep 1
    done
    "$adb" shell svc wifi disable
    "$adb" shell svc data disable
    "$adb" shell locksettings set-disabled false
    "$adb" shell input keyevent KEYCODE_SLEEP
    sleep 5
    if "$adb" shell pidof com.airplane.scheduler >> "$report"; then
        echo 'The application process is still running before idle delivery' >&2
        return 1
    fi
    printf 'No app PID after locking and before any idle signal.\n' >> "$report"
    local cold="$RUNNER_TEMP/follow-up-after-process-death-$api.txt"
    "$adb" shell dumpsys battery unplug
    for idle in light deep; do
        printf '\nForced %s Doze state and pending job status:\n' "$idle" >> "$report"
        "$adb" shell dumpsys deviceidle force-idle "$idle" >> "$report"
        "$adb" shell dumpsys deviceidle get "$idle" >> "$report"
        "$adb" shell cmd jobscheduler get-job-state com.airplane.scheduler 711 >> "$report" || true
        "$adb" shell dumpsys deviceidle unforce >> "$report"
    done
    "$adb" shell cmd activity idle-maintenance >> "$report"
    for _ in {1..8}; do
        if read_content_trace > "$cold" && grep -Fq 'Smart Resume deferred job delivered' "$cold"; then break; fi
        sleep 0.5
    done
    if ! grep -Fq 'Smart Resume deferred job delivered' "$cold"; then
        printf '\nForcing the registered job to deliver after the bounded idle-maintenance check\n' >> "$report"
        if ! "$adb" shell cmd jobscheduler run -f com.airplane.scheduler 711 >> "$report"; then
            read_content_trace > "$cold"
            grep -Fq 'Smart Resume deferred job delivered' "$cold"
        fi
    fi
    for _ in {1..60}; do
        if read_content_trace > "$cold" && grep -Fq 'Auto-resume command' "$cold"; then break; fi
        sleep 0.5
    done
    grep -F 'Auto-resume check source=idle_job' "$cold" | grep -Fq 'interactive=false keyguard=true'
    grep -Fq 'decision=handed to scheduler' "$cold"
    grep -Fq 'Auto-resume command' "$cold"
    if grep -Fq 'Observer service entry' "$cold"; then
        echo 'The deferred evaluation started the observation service' >&2
        return 1
    fi
    test "$(grep -Fc 'Auto-resume wakeup registered' "$cold")" = 1
    printf '\nLocked, offline, no app PID before controlled delivery of the Android idle job:\n' >> "$report"
    cat "$cold" >> "$report"
    "$adb" shell input keyevent KEYCODE_WAKEUP
    "$adb" shell wm dismiss-keyguard
    "$adb" shell svc wifi enable
    "$adb" shell svc data enable
    "$adb" shell dumpsys battery reset
}
