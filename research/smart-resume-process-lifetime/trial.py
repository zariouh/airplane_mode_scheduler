#!/usr/bin/env python3
"""Collect on a disposable Android emulator. No host writes a production preference."""
import contextlib
from pathlib import Path
import re
import subprocess
import sys
import time

PACKAGE = "org.goairplane.lifetime"
OUT = Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)
HOST = OUT / "host.txt"


def adb(*args):
    result = subprocess.run(["adb", *args], text=True, capture_output=True, timeout=60)
    return (result.stdout + result.stderr).strip()


def shell(*args):
    return adb("shell", *args)


def mark(message):
    line = f"{time.time():.3f} {message}"
    print(line, flush=True)
    with HOST.open("a") as stream:
        stream.write(line + "\n")


def trace():
    return adb("exec-out", "run-as", PACKAGE, "cat", "files/events.txt")


def uptime():
    return shell("cat", "/proc/uptime").split()[0]


def state(label):
    mark(f"{label} device_elapsed_s={uptime()} pid={shell('pidof', PACKAGE) or '-'} "
         f"idle={shell('dumpsys', 'deviceidle', 'get', 'deep')} "
         f"light={shell('dumpsys', 'deviceidle', 'get', 'light')}")


def screen(off):
    if off:
        mark(f"lock_begin device_elapsed_s={uptime()}")
        shell("input", "keyevent", "KEYCODE_SLEEP")
        mark(f"lock_end device_elapsed_s={uptime()}")
    else:
        shell("input", "keyevent", "KEYCODE_WAKEUP")
        shell("wm", "dismiss-keyguard")
        time.sleep(1)


def wait_for_event(text, seconds, tick=2):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if text in trace():
            return True
        time.sleep(tick)
    return text in trace()


def start(mode=None, delay=0, backup=0, expiry=900):
    intent = ["am", "start", "-W", "-n", PACKAGE + "/.Probe"]
    if mode:
        intent.extend(["--es", "mode", mode, "--el", "delay", str(delay),
                       "--el", "backup", str(backup), "--el", "expiry", str(expiry)])
    mark("start " + shell(*intent).replace("\n", " | "))
    return wait_for_event("armed mode=" if mode else "foreground_entry", 15)


def kill():
    old = shell("pidof", PACKAGE)
    for _ in range(8):
        shell("am", "kill", PACKAGE)
        time.sleep(.65)
        if not shell("pidof", PACKAGE):
            mark(f"ordinary_am_kill old_pid={old or '-'} confirmed_no_pid=true")
            return True
    mark(f"am_kill_inconclusive old_pid={old or '-'} pid={shell('pidof', PACKAGE)}")
    return False


def dump(name, step):
    content = trace()
    (OUT / f"{name}-{step}.txt").write_text(content + "\n")
    record = shell("dumpsys", "activity", "processes")
    lines = record.splitlines()
    mids = [i for i, line in enumerate(lines) if PACKAGE in line]
    excerpt = sorted({j for i in mids for j in range(max(0, i-1), min(i+18, len(lines)))})
    (OUT / f"{name}-{step}-process.txt").write_text(
        "\n".join(lines[i] for i in excerpt) + "\n")
    statuses = [f"{id}: " + shell("cmd", "jobscheduler", "get-job-state", PACKAGE, str(id))
                for id in (71, 72)]
    (OUT / f"{name}-{step}-jobs.txt").write_text("\n".join(statuses) + "\n")


def reset():
    shell("dumpsys", "deviceidle", "unforce")
    shell("cmd", "power", "set-mode", "0")
    shell("dumpsys", "battery", "reset")
    screen(False)
    shell("pm", "clear", PACKAGE)  # Between independent trials only.
    shell("pm", "grant", PACKAGE, "android.permission.POST_NOTIFICATIONS")
    shell("cmd", "connectivity", "airplane-mode", "disable")
    shell("locksettings", "set-disabled", "false")


@contextlib.contextmanager
def trial(name, mode="hybrid", delay=0, backup=0, expiry=900, prepare=None):
    reset()
    mark(f"trial={name}")
    try:
        if prepare is not None:
            prepare()
        if not start(mode, delay, backup, expiry):
            raise RuntimeError("probe did not arm")
        yield
    except Exception as err:
        mark(f"trial_error {name}: {err}")
    finally:
        dump(name, "final")
        state("finish")
        shell("dumpsys", "deviceidle", "unforce")
        shell("dumpsys", "battery", "reset")
        screen(False)


def background(secs=2):
    shell("input", "keyevent", "KEYCODE_HOME")
    time.sleep(secs)


shell("settings", "put", "system", "screen_off_timeout", "1200000")
shell("settings", "put", "global", "stay_on_while_plugged_in", "0")
(OUT / "device.txt").write_text(shell("getprop", "ro.build.fingerprint") + "\n" +
                                shell("dumpsys", "activity", "settings") + "\n")

def enable_battery_saver():
    shell("dumpsys", "battery", "unplug")
    shell("dumpsys", "battery", "set", "level", "15")
    for _ in range(12):
        if "mIsPowered=false" in shell("dumpsys", "power"):
            break
        time.sleep(.5)
    mark("enable_battery_saver " + shell("cmd", "power", "set-mode", "1"))
    for _ in range(12):
        power = shell("dumpsys", "power")
        if "Battery Saver is currently: ON" in power:
            break
        time.sleep(.5)
    (OUT / "battery-saver-policy.txt").write_text(power + "\n")
    if "Battery Saver is currently: ON" not in power:
        raise RuntimeError("Battery Saver did not activate")

if len(sys.argv) > 2 and sys.argv[2].startswith("lifecycle"):
    with trial("battery-saver-cold", "backup", backup=38, prepare=enable_battery_saver):
        background()
        kill()
        dump("battery-saver-cold", "before-lock")
        screen(True)
        time.sleep(82)

    if sys.argv[2] == "lifecycle-battery":
        sys.exit(0)

    with trial("remove-from-recents"):
        dump("remove-from-recents", "before-removal")
        recents = shell("dumpsys", "activity", "recents")
        task = re.search(r"Recent #.*Task\{[^}]* #(\d+)[^}]*" + re.escape(PACKAGE), recents)
        if task is None:
            raise RuntimeError("missing recent task before removal")
        # This removes the task without stopping the package, as in the app's existing lab.
        mark("recents_remove task=" + task[1] + " " + shell("am", "stack", "remove", task[1]))
        time.sleep(2)
        recents = shell("dumpsys", "activity", "recents")
        (OUT / "remove-from-recents-after-removal.txt").write_text(recents + "\n")
        still_present = any("Recent #" in line and PACKAGE in line for line in recents.splitlines())
        mark(f"recent_task_contains_package={still_present}")
        if still_present:
            raise RuntimeError("task still present after Recents removal")
        (OUT / "remove-from-recents-exit.txt").write_text(
            shell("dumpsys", "activity", "exit-info", PACKAGE) + "\n")
        state("after_task_removal")
        dump("remove-from-recents", "before-lock")
        screen(True)
        time.sleep(12)

    if sys.argv[2] == "lifecycle":
        with trial("extended-interactive"):
            background()
            # Engage the launcher periodically over five minutes. Do not touch the probe.
            for _ in range(5):
                time.sleep(58)
                shell("input", "keyevent", "KEYCODE_HOME")
                state("interactive_control")
            dump("extended-interactive", "before-lock")
            screen(True)
            time.sleep(18)

    with trial("controlled-idle-delivery"):
        background()
        kill()
        screen(True)
        time.sleep(8)
        dump("controlled-idle-delivery", "before-forced-job")
        # Positive control after taking the stock short-window snapshot.
        mark("forced_job_delivery " + shell("cmd", "jobscheduler", "run", "-f", PACKAGE, "71"))
        wait_for_event("job_delivery id=71", 15)

    with trial("foreground-cap", "foreground"):
        background(93)
        dump("foreground-cap", "after-timeout")
        screen(True)
        time.sleep(8)
    (OUT / "battery.txt").write_text(shell("dumpsys", "batterystats", "--charged", PACKAGE) + "\n")
    sys.exit(0)

for repeat in (1, 2):
    for name, foreground, settle in [("visible", True, 0), ("background", False, 2), ("cached", False, 20)]:
        with trial(f"{name}-{repeat}"):
            if not foreground:
                background(settle)
            dump(f"{name}-{repeat}", "before-lock")
            screen(True)
            time.sleep(7)
            state("quiet")

    with trial(f"killed-{repeat}"):
        background()
        kill()
        dump(f"killed-{repeat}", "before-lock")
        screen(True)
        time.sleep(12)
        state("quiet")
        dump(f"killed-{repeat}", "after-first-lock")
        screen(False)
        start()
        screen(True)
        time.sleep(5)

with trial("control", "control"):
    background()
    kill()
    screen(True)
    time.sleep(12)

# Accelerated follow-ups exercise real AlarmManager delivery, not product delays.
for name, mode, interval, quiet in [
    ("standard-cold", "standard", 38, 80),
    ("backup-cold-early", "backup", 38, 80),
    ("backup-cold-later", "backup", 90, 120),
    ("opportunistic-entry", "entry", 38, 75),
]:
    with trial(name, mode, backup=interval):
        background()
        kill()
        dump(name, "before-lock")
        screen(True)
        time.sleep(quiet)

with trial("backup-cancel-live", "backup", backup=40):
    screen(True)
    time.sleep(47)

with trial("standard-unlocked", "standard", backup=16):
    background()
    time.sleep(62)

for kind in ("light", "deep"):
    with trial(f"doze-{kind}", "backup", backup=40):
        background()
        kill()
        screen(True)
        shell("dumpsys", "battery", "unplug")
        mark(f"force_{kind} " + shell("dumpsys", "deviceidle", "force-idle", kind))
        time.sleep(50)
        dump(f"doze-{kind}", "while-idle")
        mark("control_exit_idle")
        shell("dumpsys", "deviceidle", "unforce")
        time.sleep(8)

with trial("foreground-start-visible", "foreground"):
    background(20)
    screen(True)
    time.sleep(8)

with trial("foreground-start-inexact", "foreground", delay=15):
    background()
    mark(f"first_alarm_seen={wait_for_event('evaluate source=initial_alarm', 100, 4)}")
    screen(True)
    time.sleep(8)

with trial("lock-before-first", delay=20):
    background()
    kill()
    screen(True)
    time.sleep(65)

with trial("multiple-cycles-without-keyguard"):
    shell("locksettings", "set-disabled", "true")
    for _ in range(4):
        screen(True)
        time.sleep(1.4)
        screen(False)

with trial("near-end", expiry=299):
    screen(True)
    time.sleep(4)

with trial("force-stop", "backup", backup=30):
    background()
    mark("explicit_force_stop " + shell("am", "force-stop", PACKAGE))
    screen(True)
    time.sleep(44)

with trial("five-minute-real-alarm", delay=300, expiry=1800):
    background()
    mark(f"five_minute_callback_seen={wait_for_event('evaluate source=initial_alarm', 540, 8)}")
    dump("five-minute-real-alarm", "before-kill")
    kill()
    screen(True)
    time.sleep(14)
    state("quiet")
    dump("five-minute-real-alarm", "after-first-lock")

(OUT / "battery.txt").write_text(shell("dumpsys", "batterystats", "--charged", PACKAGE) + "\n")
