#!/usr/bin/env python3
"""Delivered scheduler plus a fixture-only seed, on a disposable emulator."""
from pathlib import Path
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

OUT = Path(sys.argv[1])
MODE = sys.argv[2]
P = "com.airplane.scheduler"
TEST = P + ".test/androidx.test.runner.AndroidJUnitRunner"
OUT.mkdir(parents=True, exist_ok=True)


def adb(*args, timeout=65):
    result = subprocess.run(["adb", *args], text=True, capture_output=True, timeout=timeout)
    return (result.stdout + result.stderr).strip()


def shell(*args):
    return adb("shell", *args)


def event(msg):
    elapsed = shell("cat", "/proc/uptime").split()[0]
    line = f"{time.time():.3f} elapsed_s={elapsed} {msg}"
    print(line, flush=True)
    with (OUT / "host.txt").open("a") as log:
        log.write(line + "\n")


def prefs():
    return adb("exec-out", "run-as", P, "cat", "shared_prefs/native_scheduler.xml")


def native_trace():
    try:
        return ET.fromstring(prefs()).findtext(".//string[@name='boundedDiagnosticTrace']", "")
    except ET.ParseError:
        return ""


def snapshot(label):
    (OUT / f"{label}-prefs.xml").write_text(prefs() + "\n")
    (OUT / f"{label}-trace.txt").write_text(native_trace() + "\n")
    result = [shell("cmd", "jobscheduler", "get-job-state", P, str(id)) for id in (710, 711)]
    (OUT / f"{label}-jobs.txt").write_text("\n".join(result) + "\n")
    (OUT / f"{label}-exit.txt").write_text(shell("dumpsys", "activity", "exit-info", P) + "\n")
    event(f"{label} pid={shell('pidof', P) or '-'} radio={shell('settings','get','global','airplane_mode_on')}")


def instrument(name, *extras):
    raw = adb("shell", "am", "instrument", "-w", *extras, TEST)
    (OUT / f"{name}.txt").write_text(raw + "\n")
    if not re.search(r"^OK \(\d+ tests?\)", raw, re.M):
        raise RuntimeError(raw)


def wait_for(contains, seconds, tick=6):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if contains(native_trace()):
            return True
        time.sleep(tick)
    return contains(native_trace())


def kill():
    old = shell("pidof", P)
    for _ in range(10):
        shell("am", "kill", P)
        time.sleep(.8)
        if not shell("pidof", P):
            event(f"am_kill old_pid={old or '-'} confirmed_no_pid=true")
            return
    event(f"am_kill inconclusive old_pid={old or '-'} new_pid={shell('pidof', P)}")


def screen_lock():
    event("lock_begin")
    shell("input", "keyevent", "KEYCODE_SLEEP")
    event("lock_end")


shell("settings", "put", "system", "screen_off_timeout", "2700000")
shell("settings", "put", "global", "stay_on_while_plugged_in", "0")
shell("input", "keyevent", "KEYCODE_WAKEUP")
shell("wm", "dismiss-keyguard")
shell("locksettings", "set-disabled", "false")
shell("pm", "grant", P, "android.permission.POST_NOTIFICATIONS")
shell("appops", "set", "--uid", P, "SCHEDULE_EXACT_ALARM", "allow")
shell("appops", "set", P, "SCHEDULE_EXACT_ALARM", "allow")
instrument("isolate-initial-boot", "-e", "prepareFixture", "true", "-e", "class",
           P + ".PeriodicSessionIntegrationTest#prepareDisposableFixtureProcess")
instrument("fixture", "-e", "lifetimeResearch", MODE, "-e", "class",
           P + ".ContentObservationIntegrationTest#seedLifetimeResearch")
snapshot("seeded")
if not wait_for(lambda txt: "Auto-resume check source=alarm" in txt or
                ("decision=phone interactive" in txt and "Auto-resume evaluated" in txt), 660):
    snapshot("initial-censored")
    raise SystemExit(0)

snapshot("first-interactive-evaluation")
kill()
snapshot("before-first-lock")
screen_lock()
time.sleep(45)
snapshot("after-first-lock")
if MODE == "standard":
    # Stock Standard's next allowed-while-idle alarm is at least 15 minutes
    # after the first check. Keep the display locked and do not launch the app.
    wait_for(lambda txt: txt.count("Auto-resume check source=alarm") >= 2, 1260, 14)
    snapshot("standard-after-quiet-window")
else:
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")
    event("opening_app_after_missed_lock")
    shell("am", "start", "-W", "-n", P + "/.MainActivity")
    wait_for(lambda txt: txt.count("screen-state listener registered=true") >= 2, 20, 1)
    snapshot("reopened")
    screen_lock()
    wait_for(lambda txt: "source=opportunity decision=" in txt or "source=settling decision=" in txt, 18, 1)
    snapshot("after-second-lock")
