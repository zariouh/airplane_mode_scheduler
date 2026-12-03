"""Run against a disposable, single-device emulator. Never runs on a production app."""
import json
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from pathlib import Path


PACKAGE = "com.airplane.research.observation"
ACTIVITY = f"{PACKAGE}/.Probe$Setup"
TAG = "AirplaneObservationProbe"
SCENARIOS = []
OUTPUT = Path(sys.argv[1])


def adb(*args, check=True, timeout=20):
    result = subprocess.run(
        ("adb", *args), text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout
    )
    if check:
        result.check_returncode()
    return result.stdout.strip()


def shell(*args, **kwargs):
    return adb("shell", *args, **kwargs)


def eventually(read, timeout=10):
    until = time.monotonic() + timeout
    while time.monotonic() < until:
        value = read()
        if value:
            return value
        time.sleep(0.25)
    return None


def save():
    (OUTPUT / "scenarios.json").write_text(json.dumps(SCENARIOS, indent=2) + "\n")
    (OUTPUT / "observation.log").write_text(
        shell("logcat", "-d", "-v", "brief", "-s", f"{TAG}:I") + "\n"
    )


def record(case, **details):
    row = {"case": case, **details}
    print(json.dumps(row), flush=True)
    SCENARIOS.append(row)
    save()


def start(**flags):
    args = [f"--ez {key} {str(value).lower()}" for key, value in flags.items()]
    cmd = f"am start -W --activity-clear-task -n '{ACTIVITY}' {' '.join(args)}"
    result = shell(cmd)
    if "Status: ok" not in result:
        raise RuntimeError(result)


def device_ms():
    uptime = shell("cat", "/proc/uptime").split()[0]
    return round(float(uptime) * 1000)


def events(*names, after=0):
    log = shell("logcat", "-d", "-v", "brief", "-s", f"{TAG}:I")
    pattern = r"elapsed=(\d+) pid=(\d+) event=(\w+)([^\n]*)"
    return [
        {"elapsed_ms": int(elapsed), "pid": int(pid), "event": event, "detail": detail.strip()}
        for elapsed, pid, event, detail in re.findall(pattern, log)
        if event in names and int(elapsed) >= after
    ]


def state():
    return shell("settings", "get", "global", "airplane_mode_on")


def set_airplane(enabled):
    shell("cmd", "connectivity", "airplane-mode", "enable" if enabled else "disable")
    if state() != str(int(enabled)):
        raise RuntimeError("ConnectivityService request did not change the airplane-mode setting")


def check_state(case, enabled, method=None, expect=("content_job",), timeout=8, **details):
    before = device_ms()
    if method:
        method()
    else:
        set_airplane(enabled)
    after = device_ms()
    assert state() == str(int(enabled))

    def matching():
        matches = [
            entry
            for entry in events(*expect, after=before)
            if f"state={int(enabled)} " in entry["detail"]
        ]
        if {entry["event"] for entry in matches} == set(expect):
            return matches
        return None

    observations = eventually(matching, timeout) or events(*expect, after=before)
    confirmed_observations = [
        entry for entry in observations if f"state={int(enabled)} " in entry["detail"]
    ]
    for entry in confirmed_observations:
        entry["delay_bounds_ms"] = [
            max(0, entry["elapsed_ms"] - after),
            max(0, entry["elapsed_ms"] - before + 10),
        ]
    record(case, state=int(enabled), request_ms=[before, after], timeout_s=timeout,
           observed=observations, confirmed=[e["event"] for e in confirmed_observations], **details)


def quick_settings_tile():
    shell("cmd", "statusbar", "expand-settings")
    time.sleep(0.7)
    for page in range(2):
        if page:
            size = display_size()
            shell("input", "swipe", str(size[0] * 8 // 10), str(size[1] // 3),
                  str(size[0] // 5), str(size[1] // 3), "250")
            time.sleep(0.5)
        shell("uiautomator", "dump", "/sdcard/go-airplane-probe-ui.xml", check=False, timeout=12)
        raw = shell("cat", "/sdcard/go-airplane-probe-ui.xml", check=False)
        try:
            root = ET.fromstring(raw)
        except ET.ParseError:
            continue
        for node in root.iter("node"):
            label = node.get("content-desc", "") or node.get("text", "")
            bounds = [int(value) for value in re.findall(r"\d+", node.get("bounds", ""))]
            if re.search(r"^Airplane mode\b", label, re.I) and len(bounds) == 4:
                center_x = (bounds[0] + bounds[2]) // 2
                center_y = (bounds[1] + bounds[3]) // 2
                return center_x, center_y, label
    shell("cmd", "statusbar", "collapse")
    return None


def display_size():
    return tuple(map(int, re.findall(r"(\d+)x(\d+)", shell("wm", "size"))[-1]))


def dump_configuration(name):
    (OUTPUT / name).write_text(shell("dumpsys", "jobscheduler") + "\n")


def main():
    (OUTPUT / "device.txt").write_text(
        shell("getprop", "ro.build.fingerprint") + "\nadbd id: " + shell("id") + "\n"
    )
    shell("settings", "put", "global", "stay_on_while_plugged_in", "0")
    shell("locksettings", "set-disabled", "false", check=False)
    shell("settings", "put", "secure", "lock_screen_lock_after_timeout", "0")
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")
    set_airplane(False)
    start(content=True, listener=True)
    assert eventually(lambda: events("listener_start")) and events("persisted_trigger_rejected")
    dump_configuration("jobs-before.txt")
    (OUTPUT / "listener-memory.txt").write_text(shell("dumpsys", "meminfo", PACKAGE) + "\n")

    try:
        tile = quick_settings_tile()
    except subprocess.TimeoutExpired:
        tile = None
        shell("cmd", "statusbar", "collapse")
    if tile:
        x, y, label = tile

        def tap_tile():
            shell("input", "tap", str(x), str(y))
            assert eventually(lambda: state() == "1", 3), f"Quick Settings tile {label!r} did not toggle"

        try:
            check_state("native Quick Settings tile", True, tap_tile, ("content_job", "broadcast"),
                        tile_label=label)
        except AssertionError as error:
            record("native Quick Settings tile", result=str(error))
        finally:
            shell("cmd", "statusbar", "collapse")
    else:
        record("native Quick Settings tile", result="Airplane mode tile was not located")

    expected = ("content_job", "broadcast")
    for index in range(3):
        check_state(f"visible {index + 1}", state() == "0", expect=expected)
    shell("input", "keyevent", "KEYCODE_HOME")
    for index in range(3):
        check_state(f"background {index + 1}", state() == "0", expect=expected)

    before = device_ms()
    initial = state() == "1"
    # Request both writes in one adb shell to avoid host scheduling or readback between them.
    first, second = ("disable", "enable") if initial else ("enable", "disable")
    shell(f"cmd connectivity airplane-mode {first} && cmd connectivity airplane-mode {second}")
    time.sleep(4)
    record("rapid round trip", initial=int(initial), final=int(state()), observed=events(*expected, after=before))

    shell("input", "keyevent", "KEYCODE_SLEEP")
    time.sleep(4)
    check_state("screen-off with swipe keyguard", state() == "0", expect=expected)
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")

    start(content=False)
    quiet_from = device_ms()
    time.sleep(10)
    record("quiet listener-only window", duration_ms=device_ms() - quiet_from,
           observed=events("broadcast", after=quiet_from))
    for index in range(3):
        check_state(f"listener only {index + 1}", state() == "0", expect=("broadcast",))
    shell("input", "keyevent", "KEYCODE_HOME")
    shell("dumpsys", "battery", "unplug")
    shell("input", "keyevent", "KEYCODE_SLEEP")
    forced = shell("dumpsys", "deviceidle", "force-idle", "deep")
    check_state("listener-only in forced deep Doze", state() == "0", expect=("broadcast",),
                device_idle=forced, state_before_read=shell("dumpsys", "deviceidle", "get", "deep"))
    shell("dumpsys", "deviceidle", "unforce")
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")
    shell("dumpsys", "battery", "reset")
    stopped_at = device_ms()
    start(content=True, listener=False)
    assert eventually(lambda: events("listener_stop", after=stopped_at))
    shell("input", "keyevent", "KEYCODE_HOME")
    for index in range(3):
        check_state(f"content job only {index + 1}", state() == "0")
    shell("input", "keyevent", "KEYCODE_HOME")
    before_pid = shell("pidof", PACKAGE, check=False)
    shell("am", "kill", PACKAGE)
    killed = eventually(lambda: not shell("pidof", PACKAGE, check=False), 4)
    check_state("ordinary background process kill", state() == "0",
                process_before=before_pid, process_absent_before_change=bool(killed))

    (OUTPUT / "content-memory.txt").write_text(shell("dumpsys", "meminfo", PACKAGE) + "\n")
    before = device_ms()
    shell("settings", "put", "global", "airplane_probe_unrelated", "1")
    time.sleep(4)
    record("unrelated global settings change", observed=events("content_job", after=before))
    shell("settings", "delete", "global", "airplane_probe_unrelated")

    start()
    shell("input", "keyevent", "KEYCODE_HOME")

    def recent_tasks():
        return [
            line for line in shell("dumpsys", "activity", "recents").splitlines()
            if PACKAGE in line and "Recent #" in line
        ]

    before_removal = recent_tasks()
    task_id = next((re.search(r"Task\{[^}]*? #(\d+)\b", row) for row in before_removal), None)
    result = shell("am", "stack", "remove", task_id.group(1), check=False) if task_id else "ID not found"
    task_removed = eventually(lambda: not recent_tasks(), 4)
    check_state("remove from Recents", state() == "0", task_before=bool(before_removal),
                task_removed=bool(task_removed), removal_method="ActivityTaskManager.removeTask",
                removal_output=result)

    shell("svc", "wifi", "disable")
    set_airplane(False)
    time.sleep(2)
    check_state("enter airplane mode with Wi-Fi disabled", True,
                wifi_preference=shell("settings", "get", "global", "wifi_on"))
    check_state("exit airplane mode with Wi-Fi disabled", False,
                wifi_preference=shell("settings", "get", "global", "wifi_on"))

    shell("input", "keyevent", "KEYCODE_HOME")
    shell("am", "set-standby-bucket", PACKAGE, "restricted")
    bucket = shell("am", "get-standby-bucket", PACKAGE)
    check_state("restricted standby bucket", True, timeout=12, bucket=bucket)
    reactivation_ms = device_ms()
    shell("am", "set-standby-bucket", PACKAGE, "active")
    record("after restoring active standby bucket", observed=eventually(
        lambda: events("content_job", after=reactivation_ms)) or [])
    shell("dumpsys", "battery", "unplug")
    shell("input", "keyevent", "KEYCODE_SLEEP")
    forced = shell("dumpsys", "deviceidle", "force-idle", "deep")
    check_state("forced deep Doze", False, timeout=15, device_idle=forced,
                state_before_read=shell("dumpsys", "deviceidle", "get", "deep"))
    unforce_ms = device_ms()
    shell("dumpsys", "deviceidle", "unforce")
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")
    record("after Doze exit", release_ms=unforce_ms,
           observed=eventually(lambda: events("content_job", after=unforce_ms)) or [])
    shell("dumpsys", "battery", "reset")

    start(idle=True)
    idle_arm = events("idle_arm")[-1]
    time.sleep(6)
    record("idle job while interactive", arm=idle_arm, observed=events("idle_job", after=idle_arm["elapsed_ms"]))
    shell("input", "keyevent", "KEYCODE_SLEEP")
    time.sleep(4)
    dump_configuration("jobs-idle.txt")
    record("idle job soon after screen-off", observed=events("idle_job", after=idle_arm["elapsed_ms"]))
    injected = shell("cmd", "activity", "idle-maintenance", check=False)
    record("idle job after test-only idle signal", shell_result=injected,
           observed=eventually(lambda: events("idle_job", after=idle_arm["elapsed_ms"])) or [])
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")

    save()
    previous_log = (OUTPUT / "observation.log").read_text()
    (OUTPUT / "observation-before-reboot.log").write_text(previous_log)
    adb("reboot")
    adb("wait-for-device", timeout=90)
    assert eventually(lambda: shell("getprop", "sys.boot_completed", check=False) == "1", 100)
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")
    boot = eventually(lambda: [event for event in events("arm") if "reason=boot" in event["detail"]], 25)
    check_state("reboot with boot receiver rearming", state() == "0", boot_rearm=boot)

    before = device_ms()
    shell("am", "force-stop", PACKAGE)
    set_airplane(state() == "0")
    time.sleep(8)
    record("explicit Android Force stop", observed=events("content_job", after=before),
           process=shell("pidof", PACKAGE, check=False),
           app_jobs=shell("cmd", "jobscheduler", "get-job-state", PACKAGE, "81", check=False))
    start(content=True)
    check_state("explicit launch after Force stop", state() == "0")


if __name__ == "__main__":
    try:
        main()
    finally:
        save()
