"""Exercise in-place profile upgrades both with and without existing schedules."""
import json
import re
import subprocess as sp
import sys
import time
from pathlib import Path

old, new, output = sys.argv[1:]
package = "com.airplane.scheduler"
activity = package + "/.MainActivity"

def adb(*args):
    return sp.check_output(["adb", *args], text=True, stderr=sp.STDOUT)

def ready():
    for _ in range(25):
        trace = adb("logcat", "-d", "-s", "LaunchBenchmark:I")
        marker = re.search(r"rowCount=(\d+)", trace)
        if marker and "actionable=" in trace:
            return int(marker[1]), "welcome=" in trace
        time.sleep(.25)
    raise RuntimeError("Profile launch never produced authoritative data:\n" + trace[-2800:])

results = []
for schedule_count, stage in [(0, "skipped"), (24, "complete"), (0, "review")]:
    adb("install", old)
    try:
        adb("logcat", "-c")
        args = ["--es", "benchmarkStage", stage]
        if schedule_count:
            args.extend(["--ez", "benchmarkSeed", "true"])
        adb("shell", "am", "start", "-W", "-n", activity, *args)
        unfinished = stage == "review"
        assert ready() == (schedule_count, unfinished)
        adb("shell", "am", "force-stop", package)
        adb("install", "-r", new)
        adb("logcat", "-c")
        adb("shell", "am", "start", "-W", "-n", activity, "--ez", "benchmarkInspect", "true")
        rows, welcome = ready()
        trace = adb("logcat", "-d", "-s", "LaunchBenchmark:I")
        history = int(re.search(r"retainedHistory=(\d+)", trace)[1])
        notifications = "retainedNotificationPreference=true" in trace
        assert history == int(bool(schedule_count)) and notifications == bool(schedule_count), trace
        assert welcome == unfinished and rows == schedule_count, (schedule_count, rows, welcome)
        results.append({"priorStage": stage, "priorSchedules": schedule_count, "retainedSchedules": rows, "retainedHistory": history,
                        "retainedNotificationPreference": notifications, "welcome": welcome})
    finally:
        adb("uninstall", package)
Path(output).write_text(json.dumps(results, indent=2))
