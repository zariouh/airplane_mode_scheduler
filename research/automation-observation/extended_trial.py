"""Measure sustained setting changes in disposable AVDs without polling during trials."""
import os
import re
import time

from trial import OUTPUT, PACKAGE, adb, device_ms, events, eventually, record, set_airplane, shell, start, state


GATES_SECONDS = (15, 30, 60, 120, 300, 600)
# Keep the normal idle state machine and maintenance path, with explicitly shorter emulator timers.
COMPRESSED = ("inactive_to=18000,idle_after_inactive_to=18000,sensing_to=12000,"
              "locating_to=8000,min_time_to_alarm=0,idle_to=120000,max_idle_to=480000,"
              "idle_factor=2.0,light_after_inactive_to=6000,light_idle_to=12000,"
              "light_idle_to_initial_flex=1000,light_max_idle_to_flex=1500")


def power_state():
    # Collect both states in one command. This is only used at trial boundaries.
    return shell("dumpsys deviceidle get deep; dumpsys deviceidle get light; dumpsys deviceidle get force")


def snapshot(label):
    (OUTPUT / f"{label}-idle.txt").write_text(shell("dumpsys", "deviceidle") + "\n")
    (OUTPUT / f"{label}-job.txt").write_text(
        shell("cmd", "jobscheduler", "get-job-state", PACKAGE, "81", check=False) + "\n"
    )


def capture_platform_log():
    (OUTPUT / "power-events.log").write_text(shell(
        "logcat -b events -d -v epoch -s device_idle device_idle_light device_idle_step "
        "device_idle_on_start device_idle_on_complete device_idle_off_start device_idle_off_complete "
        "am_proc_start am_uid_active am_uid_idle"
    ) + "\n")


def mark_change():
    before = device_ms()
    before_wall = shell("date", "+%s.%N")
    set_airplane(False)
    after = device_ms()
    after_wall = shell("date", "+%s.%N")
    return before, after, before_wall, after_wall


def collect(stage, mark, duration, start_power, pre_change_pid):
    before, after, before_wall, after_wall = mark
    # The host sends no commands during this interval, even at the intermediate milestones.
    time.sleep(duration)
    end = device_ms()
    end_power = power_state()
    observations = events("content_job", after=before)
    observed_off = [
        entry for entry in observations
        if re.search(r"\bstate=0\b", entry["detail"]) and entry["elapsed_ms"] <= end
    ]
    valid = observed_off[0] if observed_off else None
    read_at = int(re.search(r"\bread_ms=(\d+)", valid["detail"])[1]) if valid else None
    entered = int(re.search(r"\bentry_ms=(\d+)", valid["detail"])[1]) if valid else None
    bounds = [max(0, read_at - after), max(0, read_at - before + 10)] if valid else None
    gates = {
        str(seconds): ("no" if bounds is None or bounds[0] > seconds * 1000
                       else "yes" if bounds[1] <= seconds * 1000 else "straddles")
        for seconds in GATES_SECONDS if seconds <= duration
    }
    snapshot(stage)
    record(stage, quiet_s=duration, end_elapsed_ms=end, change_ms=[before, after],
           wall_clock_bracket=[before_wall, after_wall], beginning_power=start_power,
           ending_power=end_power, pid_before_change=pre_change_pid, observations=observations,
           delay_ms=bounds, callback_processing_ms=read_at - entered if valid else None,
           milestones_s=gates)
    capture_platform_log()


def prepare(kind):
    assert shell("getprop", "ro.kernel.qemu") == "1", "requires the dedicated emulator"
    (OUTPUT / "device.txt").write_text(shell("getprop", "ro.build.fingerprint") + "\n")
    shell("settings", "put", "global", "stay_on_while_plugged_in", "0")
    shell("settings", "put", "secure", "lock_screen_lock_after_timeout", "0")
    shell("locksettings", "set-disabled", "false", check=False)
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")
    set_airplane(True)
    shell("svc", "wifi", "disable")
    start(content=True, listener=False)
    assert eventually(lambda: events("arm"))
    shell("input", "keyevent", "KEYCODE_HOME")
    time.sleep(3)
    shell("am", "kill", PACKAGE)
    # Idle delivery does not require a dead process. Record any surviving or restarted PID.
    (OUTPUT / "before-idle-pid.txt").write_text(shell("pidof", PACKAGE, check=False) + "\n")
    services = shell("dumpsys", "activity", "services", PACKAGE)
    (OUTPUT / "before-idle-services.txt").write_text(services + "\n")
    assert "Probe$Listener" not in services, services
    if kind in ("natural", "maintenance"):
        shell("settings", "put", "global", "device_idle_constants", COMPRESSED)
        if kind == "maintenance":
            # DeviceIdleController consumes this setting asynchronously. Verify the
            # actual timer before entering idle, rather than only inspecting it later.
            for _ in range(20):
                if any(line.strip() == "idle_to=+2m0s0ms" for line in shell("dumpsys", "deviceidle").splitlines()):
                    break
                time.sleep(1)
            else:
                raise AssertionError("short deep-idle interval not applied")
    shell("dumpsys", "battery", "unplug")
    shell("input", "keyevent", "KEYCODE_SLEEP")
    if kind in ("forced", "maintenance"):
        result = shell("dumpsys", "deviceidle", "force-idle", "deep")
        assert "forced" in result, result
        if kind == "maintenance":
            time.sleep(8)
            snapshot("after-idle-gate")
            job_gate = shell("dumpsys jobscheduler | grep -m 1 -F 'Idle mode:'")
            (OUTPUT / "jobs-idle-gate.txt").write_text(job_gate + "\n")
            assert "Idle mode: true" in job_gate, job_gate


def main():
    kind = os.environ["OBSERVATION_SCENARIO"]
    prepare(kind)
    if kind == "natural":
        # One quiet wait allows the normal screen-off transitions to run.
        time.sleep(64)
    elif kind == "stock":
        # Stock AOSP light idle normally starts after about four minutes. Do not
        # force an idle phase or override any timeout for this run.
        time.sleep(270)
    starting = power_state()
    pre_change_pid = shell("pidof", PACKAGE, check=False)
    snapshot("before")
    if kind in ("forced", "maintenance"):
        assert starting.splitlines()[0] == "IDLE", starting
        if kind == "maintenance":
            # Observe naturally scheduled deep maintenance after forced entry.
            # The short device timer is a test condition, not an app deadline.
            quiet = 210
        else:
            quiet = 900 if os.environ.get("ANDROID_API") == "36" else 720
    else:
        quiet = 630 if kind == "stock" else 375
    mark = mark_change()
    collect(kind, mark, quiet, starting, pre_change_pid)

    # Separate positive control after the measurement, never counted as delivery during idle.
    release = device_ms()
    if kind in ("forced", "maintenance"):
        shell("dumpsys", "deviceidle", "unforce")
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")
    time.sleep(8)
    record("explicit exit control", wake_elapsed_ms=release, power=power_state(),
           observed=events("content_job", after=release))
    capture_platform_log()


if __name__ == "__main__":
    main()
