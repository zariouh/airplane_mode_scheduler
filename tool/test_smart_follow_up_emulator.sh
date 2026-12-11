#!/usr/bin/env bash
# Sourced by test_session_emulator.sh after the disposable emulator is ready.

smart_follow_up_tests() {
    local fixture report idle
    local cases=(standard missing convert unsuitable opportunity settling live-cycles screen-on stay-paused cold)
    if [[ "${1:-}" == first-checks ]]; then cases=(standard missing convert unsuitable); fi
    local class=com.airplane.scheduler.SmartFollowUpIntegrationTest
    report="$RUNNER_TEMP/hybrid-evidence-$api.txt"
    printf '\nAndroid API %s Smart Resume follow-up fixtures\n' "$api" > "$report"
    for fixture in "${cases[@]}"; do
        prepare_content_fixture
        run_tests "follow-up-$api-$fixture.txt" -e smartFollowUpFixture "$fixture" -e class "$class"
        printf '\n----- %s -----\n' "$fixture" >> "$report"
        cat "$RUNNER_TEMP/follow-up-$api-$fixture.txt" >> "$report"
        read_content_trace >> "$report"
    done

    if [[ "${1:-}" == first-checks ]]; then return; fi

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
    # Separate the constraint snapshot from the delivery smoke test. Force-run
    # can acknowledge an override while Android still defers the job in Doze.
    "$adb" shell dumpsys battery reset
    "$adb" shell dumpsys deviceidle disable | tee -a "$report"
    printf '\nRequesting controlled delivery with the swipe keyguard still engaged:\n' >> "$report"
    "$adb" shell cmd jobscheduler run -f com.airplane.scheduler 711 | tee -a "$report"
    read_follow_up_delivery "$cold"
    if grep -Fq 'Auto-resume command' "$cold"; then
        grep -F 'Auto-resume check source=idle_job' "$cold" | grep -Fq 'interactive=false keyguard=true'
        grep -Fq 'decision=handed to scheduler' "$cold"
    else
        if ! grep -Fq 'Smart Resume deferred job delivered' "$cold"; then
            printf '\nDelivery still pending with the display off. Waking the display to check the cold callback.\n' >> "$report"
            "$adb" shell cmd jobscheduler get-job-state com.airplane.scheduler 711 >> "$report" || true
            "$adb" shell input keyevent KEYCODE_WAKEUP
            "$adb" shell cmd jobscheduler run -f com.airplane.scheduler 711 >> "$report" || true
            read_follow_up_delivery "$cold"
        fi
        grep -Fq 'Smart Resume deferred job delivered' "$cold"
        grep -Fq 'Auto-resume check source=idle_job' "$cold"
        grep -Eq 'decision=(phone interactive|keyguard not engaged|phone lock state unknown|handed to scheduler)' "$cold"
    fi
    if grep -Fq 'Observer service entry' "$cold"; then
        echo 'The deferred evaluation started the observation service' >&2
        return 1
    fi
    test "$(grep -Fc 'Auto-resume wakeup registered' "$cold")" = 1
    grep -F 'source=idle_job decision=' "$cold" | grep -Fq 'live=1/3'
    printf '\nOffline cold-process trial. The callback trace records actual lock and display state:\n' >> "$report"
    cat "$cold" >> "$report"
    "$adb" shell input keyevent KEYCODE_WAKEUP
    "$adb" shell wm dismiss-keyguard
    "$adb" shell svc wifi enable
    "$adb" shell svc data enable
    "$adb" shell dumpsys deviceidle enable
}

read_follow_up_delivery() {
    local report_file=$1
    for _ in {1..30}; do
        if read_content_trace > "$report_file" &&
           grep -Fq 'Auto-resume evaluated session=' "$report_file" &&
           grep -Fq 'source=idle_job decision=' "$report_file"; then break; fi
        sleep 0.5
    done
}
